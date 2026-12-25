import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:path/path.dart' as p;

import '../../helpers/corrupt_database_fixture.dart';

void main() {
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navis-detect-');
    file = File(p.join(directory.path, 'navis.sqlite'));
  });
  tearDown(() => directory.delete(recursive: true));

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// A Navis database whose scratch table `items` holds real rows, so damage
  /// to its pages fails a query without touching the schema page.
  Future<void> seedAndDamage(void Function(File) damage) async {
    healthyDatabase(file);
    final database = NavisDatabase.atPath(file.path);
    await database.customSelect('SELECT 1').get();
    await database.close();
    damage(file);
  }

  Future<DamageVerdict> Function(File) counting(
    List<int> calls,
    DamageVerdict? fixed,
  ) => (f) async {
    calls.add(1);
    return fixed ?? await checkDatabaseFile(f);
  };

  group('statement-time detection', () {
    test('a failing query rethrows the original error, then marks', () async {
      await seedAndDamage((f) => garbagePage(f, 'items'));
      final database = NavisDatabase.atPath(file.path);
      addTearDown(database.close);
      await expectLater(
        database.customSelect('SELECT * FROM items').get(),
        throwsA(isNot(isA<DatabaseDamagedException>())),
      );
      await until(() => database.damage.value != null);
      final marker = readDamageMarker(file)!;
      expect(marker.stage, 'query');
      expect(marker.statement, contains('items'));
      expect(marker.setAside, isNull);
      // Blocked from now on; the delegate was closed.
      await expectLater(
        database.customSelect('SELECT 1').get(),
        throwsA(isA<DatabaseDamagedException>()),
      );
    });

    test('a failure inside a transaction is detected', () async {
      await seedAndDamage((f) => garbagePage(f, 'items'));
      final database = NavisDatabase.atPath(file.path);
      addTearDown(database.close);
      await expectLater(
        database.transaction(
          () => database.customSelect('SELECT * FROM items').get(),
        ),
        throwsA(isNot(isA<DatabaseDamagedException>())),
      );
      await until(() => database.damage.value != null);
      expect(damageMarkerExists(file), isTrue);
    });

    test('index-only damage is detected', () async {
      await seedAndDamage((f) => indexOnly(f, 'idx_items_name'));
      final database = NavisDatabase.atPath(file.path);
      addTearDown(database.close);
      await expectLater(
        database
            .customSelect(
              "SELECT name FROM items INDEXED BY idx_items_name WHERE name > ''",
            )
            .get(),
        throwsA(anything),
      );
      await until(() => database.damage.value != null);
      expect(damageMarkerExists(file), isTrue);
    });

    test('a clean check writes no marker and cools down', () async {
      await seedAndDamage((f) => garbagePage(f, 'items'));
      final calls = <int>[];
      final database = NavisDatabase.atPath(
        file.path,
        checkFile: counting(calls, DamageVerdict.clean),
      );
      addTearDown(database.close);
      for (var i = 0; i < 3; i++) {
        await expectLater(
          database.customSelect('SELECT * FROM items').get(),
          throwsA(anything),
        );
        await until(() => calls.isNotEmpty);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(calls, hasLength(1));
      expect(damageMarkerExists(file), isFalse);
      expect(database.damage.value, isNull);
    });

    test('after the cooldown a repeat checks again', () async {
      await seedAndDamage((f) => garbagePage(f, 'items'));
      final calls = <int>[];
      final database = NavisDatabase.atPath(
        file.path,
        checkFile: counting(calls, DamageVerdict.unknown),
        damageCooldown: Duration.zero,
      );
      addTearDown(database.close);
      for (var i = 1; i <= 2; i++) {
        await expectLater(
          database.customSelect('SELECT * FROM items').get(),
          throwsA(anything),
        );
        await until(() => calls.length == i);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(calls, hasLength(2));
      expect(damageMarkerExists(file), isFalse);
    });

    test('confirmDamage() is the shared, deduplicated confirm', () async {
      await seedAndDamage((f) => garbagePage(f, 'items'));
      final calls = <int>[];
      final database = NavisDatabase.atPath(
        file.path,
        checkFile: counting(calls, null),
      );
      addTearDown(database.close);
      await database.customSelect('SELECT 1').get();
      final both = await Future.wait([
        database.confirmDamage(),
        database.confirmDamage(),
      ]);
      expect(both, everyElement(DamageVerdict.damaged));
      expect(calls, hasLength(1));
      expect(database.damage.value, isNotNull);
      expect(await database.confirmDamage(), DamageVerdict.damaged);
      expect(calls, hasLength(1));
    });

    test('concurrent failures run one check', () async {
      await seedAndDamage((f) => garbagePage(f, 'items'));
      final calls = <int>[];
      final database = NavisDatabase.atPath(
        file.path,
        checkFile: counting(calls, null),
      );
      addTearDown(database.close);
      await Future.wait([
        for (var i = 0; i < 4; i++)
          database
              .customSelect('SELECT * FROM items')
              .get()
              .then<void>((_) {}, onError: (Object _) {}),
      ]);
      await until(() => database.damage.value != null);
      expect(calls, hasLength(1));
    });
  });

  group('launch re-verify', () {
    Future<NavisDatabase> markedHealthy({int? setAside}) async {
      await seedAndDamage((_) {});
      await writeDamageMarker(
        file,
        DatabaseDamage(
          code: 11,
          stage: 'query',
          at: DateTime.now().toUtc(),
          setAside: setAside,
        ),
      );
      return NavisDatabase.atPath(file.path);
    }

    test('a marker on a now-clean file is deleted and the app opens', () async {
      final database = await markedHealthy();
      addTearDown(database.close);
      await database.customSelect('SELECT 1').get();
      expect(damageMarkerExists(file), isFalse);
      expect(database.damage.value, isNull);
    });

    test('a marker on a damaged file blocks', () async {
      await seedAndDamage((f) => garbagePage(f, 'items'));
      await writeDamageMarker(
        file,
        DatabaseDamage(code: 11, stage: 'query', at: DateTime.now().toUtc()),
      );
      final database = NavisDatabase.atPath(file.path);
      addTearDown(database.close);
      await expectLater(
        database.customSelect('SELECT 1').get(),
        throwsA(isA<DatabaseDamagedException>()),
      );
      expect(damageMarkerExists(file), isTrue);
    });

    test('a recorded setAside blocks with no check', () async {
      await seedAndDamage((_) {});
      await writeDamageMarker(
        file,
        DatabaseDamage(
          code: 11,
          stage: 'query',
          at: DateTime.now().toUtc(),
          setAside: 2,
        ),
      );
      final calls = <int>[];
      final database = NavisDatabase.atPath(
        file.path,
        checkFile: counting(calls, DamageVerdict.clean),
      );
      addTearDown(database.close);
      await expectLater(
        database.customSelect('SELECT 1').get(),
        throwsA(isA<DatabaseDamagedException>()),
      );
      expect(calls, isEmpty);
      expect(readDamageMarker(file)!.setAside, 2);
    });

    test('an unknown verdict keeps the marker and opens', () async {
      await seedAndDamage((_) {});
      await writeDamageMarker(
        file,
        DatabaseDamage(code: 11, stage: 'query', at: DateTime.now().toUtc()),
      );
      final calls = <int>[];
      final database = NavisDatabase.atPath(
        file.path,
        checkFile: counting(calls, DamageVerdict.unknown),
      );
      addTearDown(database.close);
      await database.customSelect('SELECT 1').get();
      await database.customSelect('SELECT 2').get();
      expect(calls, hasLength(1));
      expect(damageMarkerExists(file), isTrue);
      expect(database.damage.value, isNull);
    });
  });
}
