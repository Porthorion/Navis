import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';

import '../../../helpers/test_database.dart';

void main() {
  late NavisDatabase database;

  setUp(() => database = createTestDatabase());
  tearDown(() => database.close());

  Future<void> album(
    String id, {
    int? year,
    int? plays,
    String? name,
    DateTime? starred,
    bool external = false,
    bool provisional = false,
  }) => database
      .into(database.albumsTable)
      .insert(
        AlbumsTableCompanion.insert(
          id: id,
          name: name ?? id,
          year: Value(year),
          playCount: Value(plays),
          starred: Value(starred),
          isExternal: Value(external),
          isProvisional: Value(provisional),
        ),
      );

  group('watchAlbumDecades', () {
    test('groups by decade, oldest first, and skips unknown years', () async {
      await album('a', year: 1999);
      await album('b', year: 2000);
      await album('c', year: 2009);
      await album('d', year: 2010);
      await album('unknown');
      await album('zero', year: 0);
      await album('old', year: 1899);
      await album('ext', year: 2012, external: true);
      await album('prov', year: 2013, provisional: true);

      final decades = await database.libraryDao.watchAlbumDecades().first;

      expect(decades, <({int decade, int count})>[
        (decade: 1990, count: 1),
        (decade: 2000, count: 2),
        (decade: 2010, count: 1),
      ]);
    });

    test('likedOnly counts only starred albums', () async {
      final star = DateTime.utc(2026, 1, 1);
      await album('a', year: 2001, starred: star);
      await album('b', year: 2002);
      await album('c', year: 1985, starred: star);

      final decades = await database.libraryDao
          .watchAlbumDecades(likedOnly: true)
          .first;

      expect(decades, <({int decade, int count})>[
        (decade: 1980, count: 1),
        (decade: 2000, count: 1),
      ]);
    });

    test('is empty when no album has a year', () async {
      await album('a');
      expect(await database.libraryDao.watchAlbumDecades().first, isEmpty);
    });
  });

  group('watchAlbumsInDecade', () {
    test('bounds are 2010..2019, ordered by plays then name', () async {
      await album('before', year: 2009, plays: 99);
      await album('first', year: 2010, plays: 1, name: 'Zed');
      await album('last', year: 2019, plays: 5, name: 'Yak');
      await album('after', year: 2020, plays: 99);
      await album('tieB', year: 2015, plays: 5, name: 'Xi');
      await album('tieA', year: 2016, plays: 5, name: 'Aardvark');
      await album('none1', year: 2011, name: 'Bee');
      await album('none2', year: 2012, name: 'Ant');

      final albums = await database.libraryDao.watchAlbumsInDecade(2010).first;

      expect(albums.map((a) => a.id), <String>[
        'tieA', // 5 plays, Aardvark
        'tieB', // 5 plays, Xi
        'last', // 5 plays, Yak
        'first',
        'none2', // null plays last, then by name
        'none1',
      ]);
    });

    test('limit caps the list and likedOnly filters', () async {
      final star = DateTime.utc(2026, 1, 1);
      for (var i = 0; i < 5; i++) {
        await album(
          'a$i',
          year: 2003,
          plays: i,
          starred: i.isEven ? star : null,
        );
      }

      final limited = await database.libraryDao
          .watchAlbumsInDecade(2000, limit: 2)
          .first;
      expect(limited.map((a) => a.id), <String>['a4', 'a3']);

      final liked = await database.libraryDao
          .watchAlbumsInDecade(2000, likedOnly: true)
          .first;
      expect(liked.map((a) => a.id), <String>['a4', 'a2', 'a0']);
    });
  });
}
