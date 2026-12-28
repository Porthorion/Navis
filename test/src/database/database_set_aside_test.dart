import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/database_location.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late File db;
  final damage = DatabaseDamage(
    code: 11,
    stage: 'query',
    at: DateTime.utc(2026, 12, 18),
  );

  File live(String suffix) => File('${db.path}$suffix');
  File aside(int n, [String suffix = '']) =>
      File('${corruptSetAsidePath(db, n)}$suffix');
  const parts = ['', '-wal', '-shm', '-journal'];

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('navis-set-aside-');
    db = File(p.join(dir.path, 'navis.sqlite.sqlite'));
    for (final s in parts) {
      live(s).writeAsBytesSync([1, 2, 3, s.length]);
    }
  });
  tearDown(() => dir.delete(recursive: true));

  List<List<int>> bytesOf(int n) => [
    for (final s in parts) aside(n, s).readAsBytesSync(),
  ];

  test(
    'the set moves byte-identical under .corrupt; live names are empty',
    () async {
      final before = [for (final s in parts) live(s).readAsBytesSync()];
      final n = await setAsideCorruptDatabase(db, damage);
      expect(n, 0);
      expect(bytesOf(0), before);
      for (final s in parts) {
        expect(live(s).existsSync(), isFalse, reason: s);
      }
      expect(readoptMarkerExists(db), isTrue);
      expect(readDamageMarker(db)!.setAside, 0);
    },
  );

  test(
    'an existing .corrupt is never overwritten: the next set is .corrupt.1',
    () async {
      aside(0).writeAsBytesSync([9, 9]);
      aside(0, '-wal').writeAsBytesSync([8]);
      final n = await setAsideCorruptDatabase(db, damage);
      expect(n, 1);
      expect(aside(0).readAsBytesSync(), [9, 9]);
      expect(aside(0, '-wal').readAsBytesSync(), [8]);
      expect(aside(1).readAsBytesSync(), [1, 2, 3, 0]);
      expect(aside(1, '-wal').readAsBytesSync(), [1, 2, 3, 4]);
    },
  );

  test('a second damage later claims the next number', () async {
    expect(await setAsideCorruptDatabase(db, damage), 0);
    for (final s in parts) {
      live(s).writeAsBytesSync([4, 4, s.length]);
    }
    expect(await setAsideCorruptDatabase(db, damage), 1);
    expect(aside(0).readAsBytesSync(), [1, 2, 3, 0]);
    expect(aside(1).readAsBytesSync(), [4, 4, 0]);
  });

  test(
    '.readopt and the claimed N are on disk before the first rename',
    () async {
      var renames = 0;
      await setAsideCorruptDatabase(
        db,
        damage,
        renameFile: (source, destination) async {
          if (renames++ == 0) {
            expect(readoptMarkerExists(db), isTrue);
            expect(readDamageMarker(db)!.setAside, 0);
            expect(aside(0).existsSync(), isTrue);
          }
          await source.rename(destination);
        },
      );
      expect(renames, 4);
    },
  );

  for (final failAt in [0, 1, 2, 3]) {
    test('a failure at rename $failAt resumes into the same N', () async {
      final before = [for (final s in parts) live(s).readAsBytesSync()];
      var calls = 0;
      await expectLater(
        setAsideCorruptDatabase(
          db,
          damage,
          renameFile: (source, destination) async {
            if (calls++ == failAt) throw const FileSystemException('held');
            await source.rename(destination);
          },
        ),
        throwsA(isA<FileSystemException>()),
      );
      // Forward-only: the marker kept N and re-adoption is still owed.
      final marker = readDamageMarker(db)!;
      expect(marker.setAside, 0);
      expect(readoptMarkerExists(db), isTrue);
      expect(live('').existsSync() || aside(0).lengthSync() > 0, isTrue);
      final n = await setAsideCorruptDatabase(db, marker);
      expect(n, 0);
      expect(bytesOf(0), before);
      for (final s in parts) {
        expect(live(s).existsSync(), isFalse, reason: s);
      }
      expect(
        Directory(dir.path).listSync().map((e) => p.basename(e.path)),
        isNot(contains('navis.sqlite.sqlite.corrupt.1')),
      );
    });
  }

  test('a -wal recreated after the main rename goes to .late', () async {
    await setAsideCorruptDatabase(
      db,
      damage,
      renameFile: (source, destination) async {
        await source.rename(destination);
        if (destination == aside(0).path) live('-wal').writeAsBytesSync([7]);
      },
    );
    expect(live('-wal').existsSync(), isFalse);
    expect(aside(0, '-wal.late').readAsBytesSync(), [7]);
    expect(aside(0, '-wal').readAsBytesSync(), [1, 2, 3, 4]);
  });

  test(
    'a live main beside a moved set (a fresh database) is left alone',
    () async {
      final n = await setAsideCorruptDatabase(db, damage);
      live('').writeAsBytesSync([5, 5]);
      live('-wal').writeAsBytesSync([6]);
      expect(await setAsideCorruptDatabase(db, readDamageMarker(db)!), n);
      expect(live('').readAsBytesSync(), [5, 5]);
      expect(live('-wal').readAsBytesSync(), [6]);
      expect(bytesOf(0)[0], [1, 2, 3, 0]);
    },
  );
}
