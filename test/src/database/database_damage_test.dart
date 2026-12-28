import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../helpers/corrupt_database_fixture.dart';

class _CountingPathProvider extends PathProviderPlatform {
  new(this.support, this.documents);

  final Directory support;
  final Directory documents;
  int documentsReads = 0;

  @override
  Future<String?> getApplicationSupportPath() async => support.path;

  @override
  Future<String?> getApplicationDocumentsPath() async {
    documentsReads++;
    return documents.path;
  }
}

void main() {
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navis-damage-');
    file = File(p.join(directory.path, 'navis.sqlite'));
  });
  tearDown(() => directory.delete(recursive: true));

  Future<void> createNavisDatabase() async {
    final database = NavisDatabase.atPath(file.path);
    await database.customSelect('SELECT 1').get();
    await database.close();
    // The migration can still sit in the WAL after close (it flaked 1 run in
    // ~70): a later truncation would then be healed by WAL recovery.
    final raw = sqlite3.open(file.path);
    raw.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    raw.close();
  }

  group('checkDatabaseFile', () {
    test('a healthy file is clean', () async {
      healthyDatabase(file);
      expect(await checkDatabaseFile(file), DamageVerdict.clean);
    });

    test('a damaged table root page is damaged', () async {
      garbagePage(healthyDatabase(file), 'items');
      expect(await checkDatabaseFile(file), DamageVerdict.damaged);
    });

    test(
      'index-only damage is damaged (integrity_check, not quick_check)',
      () async {
        indexOnly(healthyDatabase(file), 'idx_items_name');
        expect(await checkDatabaseFile(file), DamageVerdict.damaged);
      },
    );

    test('a file with a garbage header is damaged', () async {
      notADatabase(healthyDatabase(file));
      expect(await checkDatabaseFile(file), DamageVerdict.damaged);
    });

    test('a truncated file is damaged', () async {
      truncated(healthyDatabase(file));
      expect(await checkDatabaseFile(file), DamageVerdict.damaged);
    });

    test('a CHECK or NOT NULL violation alone is not damage', () async {
      final db = sqlite3.open(file.path);
      db.execute('CREATE TABLE t (a INTEGER CHECK (a > 0), b TEXT NOT NULL)');
      db.execute('PRAGMA ignore_check_constraints = ON');
      db.execute("INSERT INTO t VALUES (-1, 'x')");
      db.execute('PRAGMA ignore_check_constraints = OFF');
      db.close();
      // Proves the fixture: integrity_check does report the row.
      final probe = sqlite3.open(file.path);
      expect(
        probe.select('PRAGMA integrity_check(1)').first.values.first,
        isNot('ok'),
      );
      probe.close();

      expect(await checkDatabaseFile(file), DamageVerdict.clean);
    });

    test('a constraint row does not hide structural damage', () async {
      healthyDatabase(file);
      final db = sqlite3.open(file.path);
      db.execute('CREATE TABLE t (a INTEGER CHECK (a > 0))');
      db.execute('PRAGMA ignore_check_constraints = ON');
      db.execute('INSERT INTO t VALUES (-1)');
      db.close();
      indexOnly(file, 'idx_items_name');

      expect(await checkDatabaseFile(file), DamageVerdict.damaged);
    });

    test('a missing file is unknown and is never created', () async {
      expect(await checkDatabaseFile(file), DamageVerdict.unknown);
      expect(file.existsSync(), isFalse);
    });

    test(
      'NOTADB on a file that keeps the SQLite header is not damage',
      () async {
        // iOS before first unlock: the header reads fine, so it is unknown.
        healthyDatabase(file);
        final bytes = file.readAsBytesSync();
        final raf = file.openSync(mode: FileMode.append);
        raf.setPositionSync(16);
        raf.writeFromSync(List.filled(80, 0xFF));
        raf.closeSync();
        expect(file.readAsBytesSync().sublist(0, 16), bytes.sublist(0, 16));
        expect(await checkDatabaseFile(file), DamageVerdict.unknown);
      },
    );
  });

  group('open path', () {
    for (final entry in {
      'not a database': notADatabase,
      'truncated': truncated,
    }.entries) {
      test('${entry.key}: retried, checked, marked and blocked', () async {
        await createNavisDatabase();
        entry.value(file);

        final database = NavisDatabase.atPath(file.path);
        addTearDown(database.close);
        await expectLater(
          database.customSelect('SELECT 1').get(),
          throwsA(isA<DatabaseDamagedException>()),
        );
        expect(damageMarkerExists(file), isTrue);
        expect(database.damage.value, isNotNull);
        expect(readDamageMarker(file)!.stage, 'open');

        // A new instance on the same path is blocked by the marker alone.
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        addTearDown(
          () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false,
        );
        final second = NavisDatabase.atPath(file.path);
        addTearDown(second.close);
        await expectLater(
          second.customSelect('SELECT 1').get(),
          throwsA(isA<DatabaseDamagedException>()),
        );
        expect(second.damage.value!.code, database.damage.value!.code);
      });
    }

    test('a marker over a missing file hands over to re-adoption', () async {
      // The user renamed or deleted the damaged file: a fresh database opens,
      // and the artwork prune must stay off until downloads are re-adopted.
      await writeDamageMarker(
        file,
        DatabaseDamage(code: 11, stage: 'open', at: DateTime.now().toUtc()),
      );
      final database = NavisDatabase.atPath(file.path);
      addTearDown(database.close);

      await database.customSelect('SELECT 1').get();

      expect(readoptMarkerExists(file), isTrue);
      expect(damageMarkerExists(file), isFalse);
      expect(database.damage.value, isNull);
    });

    test(
      'the marker is read until the first open, not on every query',
      () async {
        await createNavisDatabase();
        final calls = <int>[];
        final database = NavisDatabase.atPath(
          file.path,
          checkFile: (f) async {
            calls.add(1);
            return DamageVerdict.damaged;
          },
        );
        addTearDown(database.close);
        await database.customSelect('SELECT 1').get();

        // A marker that appears later is only read once damage is confirmed.
        await writeDamageMarker(
          file,
          DatabaseDamage(code: 11, stage: 'query', at: DateTime.now().toUtc()),
        );
        await database.customSelect('SELECT 1').get();

        expect(calls, isEmpty);
        expect(database.damage.value, isNull);
      },
    );

    test('nothing is renamed or deleted', () async {
      await createNavisDatabase();
      notADatabase(file);
      final before = file.readAsBytesSync();
      final database = NavisDatabase.atPath(file.path);
      addTearDown(database.close);
      await expectLater(
        database.customSelect('SELECT 1').get(),
        throwsA(isA<DatabaseDamagedException>()),
      );
      expect(file.readAsBytesSync(), before);
      expect(
        directory.listSync().map((e) => p.basename(e.path)).toSet(),
        everyElement(startsWith('navis.sqlite')),
      );
      expect(
        directory.listSync().map((e) => p.basename(e.path)),
        isNot(contains(endsWith('.corrupt'))),
      );
    });

    test(
      'NOTADB on a readable file with the header rethrows, no marker',
      () async {
        await createNavisDatabase();
        final raf = file.openSync(mode: FileMode.append);
        raf.setPositionSync(16);
        raf.writeFromSync(List.filled(80, 0xFF));
        raf.closeSync();

        final database = NavisDatabase.atPath(file.path);
        addTearDown(database.close);
        await expectLater(
          database.customSelect('SELECT 1').get(),
          throwsA(isNot(isA<DatabaseDamagedException>())),
        );
        expect(damageMarkerExists(file), isFalse);
        expect(database.damage.value, isNull);
      },
    );

    test('a non-corruption open error is rethrown unchanged', () async {
      final blocked = Directory(file.path)..createSync();
      expect(blocked.existsSync(), isTrue);
      final database = NavisDatabase.atPath(file.path);
      addTearDown(database.close);
      final stopwatch = Stopwatch()..start();
      await expectLater(
        database.customSelect('SELECT 1').get(),
        throwsA(isNot(isA<DatabaseDamagedException>())),
      );
      expect(damageMarkerExists(file), isFalse);
      expect(
        stopwatch.elapsed,
        lessThan(const Duration(milliseconds: 900)),
        reason: 'no corruption retry delay',
      );
    });

    test('a migration bug (non 11/26 error) never marks damage', () async {
      await createNavisDatabase();
      // A schema from before 43 is reset; use one the migration cannot read.
      final raw = sqlite3.open(file.path);
      raw.execute('DROP TABLE app_settings');
      raw.execute('PRAGMA user_version = 100');
      raw.close();

      final database = NavisDatabase.atPath(file.path);
      addTearDown(database.close);
      await expectLater(
        database.customSelect('SELECT 1').get(),
        throwsA(isNot(isA<DatabaseDamagedException>())),
      );
      expect(damageMarkerExists(file), isFalse);
    });

    test(
      'the file is resolved once across a corruption-retry reopen',
      () async {
        final support = Directory(p.join(directory.path, 'support'))
          ..createSync();
        final documents = Directory(p.join(directory.path, 'docs'))
          ..createSync();
        final target = File(p.join(support.path, 'navis.sqlite.sqlite'));
        final previous = PathProviderPlatform.instance;
        final provider = _CountingPathProvider(support, documents);
        PathProviderPlatform.instance = provider;
        addTearDown(() => PathProviderPlatform.instance = previous);
        target.writeAsBytesSync(List.filled(4096, 0xAB));

        final database = NavisDatabase.withBusyLimit(
          const Duration(seconds: 1),
        );
        addTearDown(database.close);
        await expectLater(
          database.customSelect('SELECT 1').get(),
          throwsA(isA<DatabaseDamagedException>()),
        );
        expect(provider.documentsReads, 1);
      },
    );
  });
}
