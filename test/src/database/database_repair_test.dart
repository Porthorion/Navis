import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/database_location.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:path/path.dart' as p;

import '../../helpers/corrupt_database_fixture.dart';

void main() {
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navis-repair-');
    file = File(p.join(directory.path, 'navis.sqlite'));
  });
  tearDown(() => directory.delete(recursive: true));

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// A Navis database over damaged `items`, blocked after the first failure.
  Future<NavisDatabase> blocked({
    Future<void> Function(File, String)? renameFile,
  }) async {
    healthyDatabase(file);
    final first = NavisDatabase.atPath(file.path);
    await first.customSelect('SELECT 1').get();
    await first.close();
    garbagePage(file, 'items');
    final database = NavisDatabase.atPath(file.path, renameFile: renameFile);
    addTearDown(database.close);
    await expectLater(
      database.customSelect('SELECT * FROM items').get(),
      throwsA(anything),
    );
    await until(() => database.damage.value != null);
    expect(database.damage.value, isNotNull);
    return database;
  }

  test('repair swaps in a fresh schema on the same instance', () async {
    final database = await blocked();
    final original = file.readAsBytesSync();
    final emissions = <int>[];
    final sub = database
        .select(database.songsTable)
        .watch()
        .listen((rows) => emissions.add(rows.length), onError: (_) {});
    addTearDown(sub.cancel);

    await database.repairDamagedFile();

    expect(
      await database.customSelect('SELECT COUNT(*) c FROM songs').get(),
      hasLength(1),
    );
    expect(damageMarkerExists(file), isFalse);
    expect(database.damage.value, isNull);
    expect(readoptMarkerExists(file), isTrue);
    expect(File(corruptSetAsidePath(file, 0)).readAsBytesSync(), original);
    await until(() => emissions.isNotEmpty);
    expect(emissions, isNotEmpty);
    // An empty items table does not exist in a fresh Navis schema.
    await expectLater(
      database.customSelect('SELECT * FROM items').get(),
      throwsA(anything),
    );
  });

  test(
    'a failed rename keeps the block and the marker; a second call finishes',
    () async {
      var failing = true;
      final database = await blocked(
        renameFile: (source, destination) async {
          if (failing && destination.endsWith('.corrupt')) {
            throw const FileSystemException('held');
          }
          await source.rename(destination);
        },
      );
      await expectLater(
        database.repairDamagedFile(),
        throwsA(isA<FileSystemException>()),
      );
      expect(damageMarkerExists(file), isTrue);
      expect(readDamageMarker(file)!.setAside, 0);
      expect(database.damage.value, isNotNull);
      // No fresh database opened over the live name.
      await expectLater(
        database.customSelect('SELECT 1').get(),
        throwsA(isA<DatabaseDamagedException>()),
      );
      failing = false;
      await database.repairDamagedFile();
      expect(damageMarkerExists(file), isFalse);
      expect(File(corruptSetAsidePath(file, 1)).existsSync(), isFalse);
      expect(File(corruptSetAsidePath(file, 0)).lengthSync(), greaterThan(0));
      await database.customSelect('SELECT 1').get();
    },
  );

  test('tap-time clean: nothing is renamed and the app opens again', () async {
    healthyDatabase(file);
    final first = NavisDatabase.atPath(file.path);
    await first.customSelect('SELECT 1').get();
    await first.close();
    // A marker over a healthy file (a transient fault).
    await writeDamageMarker(
      file,
      DatabaseDamage(code: 11, stage: 'query', at: DateTime.now().toUtc()),
    );
    final database = NavisDatabase.atPath(file.path);
    addTearDown(database.close);
    // Block it in-process the way a confirmed verdict would.
    await database.customSelect('SELECT 1').get();
    expect(await database.reverifyDamage(), DamageVerdict.clean);
    expect(damageMarkerExists(file), isFalse);
    expect(readoptMarkerExists(file), isFalse);
    expect(
      directory.listSync().map((e) => p.basename(e.path)),
      everyElement(isNot(contains('corrupt'))),
    );
    await database.customSelect('SELECT 1').get();
  });

  test(
    'reverify with a started repair never checks and stays damaged',
    () async {
      final database = await blocked();
      await writeDamageMarker(file, readDamageMarker(file)!.withSetAside(0));
      expect(await database.reverifyDamage(), DamageVerdict.damaged);
      expect(damageMarkerExists(file), isTrue);
    },
  );

  test('reverify clean with the marker already gone still unblocks', () async {
    healthyDatabase(file);
    final first = NavisDatabase.atPath(file.path);
    await first.customSelect('SELECT 1').get();
    await first.close();
    final verdicts = [DamageVerdict.damaged, DamageVerdict.clean];
    final database = NavisDatabase.atPath(
      file.path,
      checkFile: (_) async => verdicts.removeAt(0),
    );
    addTearDown(database.close);
    expect(await database.confirmDamage(), DamageVerdict.damaged);
    expect(database.damage.value, isNotNull);
    damageMarkerFile(file).deleteSync();

    expect(await database.reverifyDamage(), DamageVerdict.clean);

    expect(database.damage.value, isNull);
    await database.customSelect('SELECT 1').get();
  });
}
