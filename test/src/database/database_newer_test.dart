import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/database_location.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../helpers/corrupt_database_fixture.dart';

/// The downgrade guard: a library a newer Navis used is refused, unchanged.
void main() {
  const newer = NavisDatabase.currentSchemaVersion + 1;
  final refused = throwsA(isA<DatabaseNewerException>());
  final stamp = DateTime.utc(2020);

  Future<Directory> tempDir() async {
    final directory = await Directory.systemTemp.createTemp('navis-newer-');
    addTearDown(() => directory.delete(recursive: true));
    return directory;
  }

  int versionOf(String path) {
    final raw = sqlite3.open(path);
    try {
      return raw.userVersion;
    } finally {
      raw.close();
    }
  }

  void setVersion(String path, int version) {
    final raw = sqlite3.open(path);
    raw.userVersion = version;
    raw.close();
  }

  /// A real library, cleanly closed, then stamped with [version].
  Future<File> library({int version = newer}) async {
    final file = File(p.join((await tempDir()).path, 'navis.sqlite'));
    final database = NavisDatabase.atPath(file.path);
    await database.customSelect('SELECT 1').get();
    await database.close();
    setVersion(file.path, version);
    return file;
  }

  /// A killed newer app: its version is still only in the `-wal`.
  Future<File> hotWalLibrary() async {
    final source = await library(version: NavisDatabase.currentSchemaVersion);
    final writer = sqlite3.open(source.path);
    writer.execute('PRAGMA wal_autocheckpoint = 0');
    writer.userVersion = newer;
    final file = File(p.join((await tempDir()).path, 'navis.sqlite'));
    source.copySync(file.path);
    File('${source.path}-wal').copySync('${file.path}-wal');
    writer.close();
    return file;
  }

  /// Name, bytes and mtime of everything beside [file]. `-shm` is SQLite's
  /// rebuildable index of the `-wal`: reading a hot `-wal` rewrites it.
  Map<String, String> snapshot(File file) => <String, String>{
    for (final entity in file.parent.listSync().whereType<File>())
      if (!entity.path.endsWith('-shm'))
        p.basename(entity.path):
            '${entity.lastModifiedSync().toUtc()} ${entity.readAsBytesSync()}',
  };

  void age(File file) {
    for (final entity in file.parent.listSync().whereType<File>()) {
      entity.setLastModifiedSync(stamp);
    }
  }

  (NavisDatabase, List<File>) open(File file) {
    final checked = <File>[];
    final database = NavisDatabase.atPath(
      file.path,
      checkFile: (file) async {
        checked.add(file);
        return DamageVerdict.damaged;
      },
    );
    addTearDown(database.close);
    return (database, checked);
  }

  Future<void> query(NavisDatabase database) =>
      database.customSelect('SELECT 1').get();

  test('a newer library is refused and left as it was', () async {
    final file = await library();
    age(file);
    final before = snapshot(file);
    final (database, checked) = open(file);

    await expectLater(query(database), refused);
    // Later queries fail the same way, without touching the file again.
    await expectLater(query(database), refused);
    await expectLater(database.appSettingsDao.getSettings(), refused);
    expect(database.newerFile.value, isTrue);
    expect(database.damage.value, isNull);
    expect(checked, isEmpty);
    await database.close();

    expect(snapshot(file), before);
    expect(file.parent.listSync().map((e) => p.basename(e.path)), [
      'navis.sqlite',
    ]);
  });

  test('a newer version that is only in the -wal is refused, and the -wal '
      'is not folded into the file', () async {
    final file = await hotWalLibrary();
    age(file);
    final before = snapshot(file);
    expect(before.keys, contains('navis.sqlite-wal'));
    final (database, _) = open(file);

    await expectLater(query(database), refused);
    await database.close();

    expect(snapshot(file), before);
    expect(versionOf(file.path), newer);
  });

  for (final claimed in <int?>[null, 1]) {
    test('a stale damage marker (set aside: $claimed) beside a newer library '
        'starts no check, repair or rename', () async {
      final file = await library();
      await writeDamageMarker(
        file,
        DatabaseDamage(
          code: 11,
          stage: 'query',
          at: DateTime.utc(2026),
          setAside: claimed,
        ),
      );
      age(file);
      final before = snapshot(file);
      final (database, checked) = open(file);

      await expectLater(query(database), refused);
      expect(await database.confirmDamage(), DamageVerdict.unknown);
      expect(await database.reverifyDamage(), DamageVerdict.unknown);
      await expectLater(database.repairDamagedFile(), refused);
      expect(checked, isEmpty);
      expect(database.damage.value, isNull);
      await database.close();

      expect(snapshot(file), before);
    });
  }

  test(
    'a library that is busy during the version read is not downgraded',
    () async {
      final file = await library();
      final raw = sqlite3.open(file.path);
      addTearDown(raw.close);
      raw
        ..execute('PRAGMA locking_mode = EXCLUSIVE')
        ..execute('BEGIN EXCLUSIVE')
        ..execute('COMMIT');
      final (database, _) = open(file);
      final opening = expectLater(query(database), refused);
      await Future<void>.delayed(const Duration(seconds: 1));
      raw.close();

      await opening;
      expect(database.newerFile.value, isTrue);
      await expectLater(query(database), refused);
      await database.close();
      expect(versionOf(file.path), newer);
    },
  );

  test('the same, an older, a missing and an empty library open', () async {
    final missing = File(p.join((await tempDir()).path, 'navis.sqlite'));
    final empty = File(p.join((await tempDir()).path, 'navis.sqlite'))
      ..createSync();
    for (final file in <File>[
      await library(version: NavisDatabase.currentSchemaVersion),
      await library(version: NavisDatabase.currentSchemaVersion - 1),
      missing,
      empty,
    ]) {
      final (database, _) = open(file);
      await query(database);
      expect(database.newerFile.value, isFalse);
      await database.close();
      expect(versionOf(file.path), NavisDatabase.currentSchemaVersion);
    }
  });

  test('an unreadable version goes on as before', () async {
    final file = File(p.join((await tempDir()).path, 'navis.sqlite'))
      ..writeAsBytesSync(List<int>.filled(4096, 7));
    final (database, checked) = open(file);

    await expectLater(
      query(database),
      throwsA(isA<DatabaseDamagedException>()),
    );
    expect(database.newerFile.value, isFalse);
    expect(checked, isNotEmpty);
  });

  // Damage can hit the version itself; the repair page must still come.
  const garbageVersion = 0x5A010203;
  DatabaseDamage marker([int? setAside]) => DatabaseDamage(
    code: 11,
    stage: 'query',
    at: DateTime.utc(2026),
    setAside: setAside,
  );
  Future<File> damagedLibrary() async {
    final file = await library(version: NavisDatabase.currentSchemaVersion);
    garbagePage(file, 'songs');
    return file;
  }

  for (final (name, mark) in <(String, DatabaseDamage?)>[
    ('without a marker', null),
    ('after a restart', marker()),
    ('with a repair begun', marker(1)),
  ]) {
    test('a damaged library with a garbage version is repaired, '
        '$name', () async {
      final file = await damagedLibrary();
      // Written as bytes: SQLite refuses to write to some damaged files.
      final raw = file.openSync(mode: FileMode.append)
        ..setPositionSync(60)
        ..writeFromSync([0x5A, 1, 2, 3]);
      raw.closeSync();
      expect(readSchemaVersion(file), garbageVersion);
      if (mark != null) await writeDamageMarker(file, mark);
      final database = NavisDatabase.atPath(file.path);
      addTearDown(database.close);

      Future<void> read() =>
          database.customSelect('SELECT count(title) FROM songs').get();
      await expectLater(read(), throwsA(anything));
      await database.confirmDamage();
      expect(database.newerFile.value, isFalse);
      expect(database.damage.value, isNotNull);

      await database.repairDamagedFile();
      await read();
      expect(versionOf(file.path), NavisDatabase.currentSchemaVersion);
    });
  }

  test('the version of a blocked library is not read again', () async {
    final file = await damagedLibrary();
    await writeDamageMarker(file, marker());
    final database = NavisDatabase.atPath(file.path);
    addTearDown(database.close);
    final blocked = throwsA(isA<DatabaseDamagedException>());
    await expectLater(database.customSelect('SELECT 1').get(), blocked);

    setVersion(file.path, newer); // Seen only by a query that opens the file.
    await expectLater(database.customSelect('SELECT 1').get(), blocked);
    expect(database.newerFile.value, isFalse);
  });

  test('the background gate does not change a newer library', () async {
    final file = await hotWalLibrary();
    age(file);
    final before = snapshot(file);

    expect(NavisDatabase.schemaUpgradePending(file), isTrue);
    expect(snapshot(file), before);
  });

  test('a newer library in the old documents location is not moved', () async {
    final legacy = await library();
    final documents = legacy.parent;
    legacy.renameSync(p.join(documents.path, 'navis.sqlite.sqlite'));
    final support = await tempDir();

    final resolved = await resolveDatabaseFile(
      useSupportDirectory: true,
      readApplicationSupportDirectory: () async => support,
      readApplicationDocumentsDirectory: () async => documents,
    );

    expect(resolved.path, p.join(documents.path, 'navis.sqlite.sqlite'));
    expect(resolved.existsSync(), isTrue);
    expect(support.listSync(), isEmpty);
  });
}
