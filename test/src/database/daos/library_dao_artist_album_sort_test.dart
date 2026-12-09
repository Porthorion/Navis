import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/navis_database.dart';

import '../../../helpers/test_database.dart';

void main() {
  if (!sqliteAvailable) return;
  late NavisDatabase database;

  setUp(() => database = NavisDatabase(NativeDatabase.memory()));
  tearDown(() => database.close());

  Future<void> album(
    String id,
    String name, {
    required String owner,
    int? year,
    String? added,
  }) => database.libraryDao.upsertAlbums([
    AlbumsTableCompanion.insert(
      id: id,
      name: name,
      artistId: Value(owner),
      artistName: Value(owner == 'a1' ? 'Artist 1' : 'Various'),
      artists: Value(<ArtistRef>[ArtistRef(id: owner, name: owner)]),
      year: Value(year),
      serverCreatedAt: Value(added == null ? null : DateTime.parse(added)),
    ),
  ]);

  Future<void> seed() async {
    await database.libraryDao.upsertArtists([
      ArtistsTableCompanion.insert(id: 'a1', name: 'Artist 1'),
      ArtistsTableCompanion.insert(id: 'va', name: 'Various'),
    ]);
    await album('b', 'Beta', owner: 'a1', year: 2020, added: '2026-01-01');
    await album('a', 'alpha', owner: 'a1', year: 2020, added: '2026-03-01');
    await album('c', 'Gamma', owner: 'a1', year: 2019, added: '2026-05-01');
    await album('d', 'delta', owner: 'a1', added: '2026-06-01');
    await album('e', 'Epsilon', owner: 'a1', year: 2021);
    // Compilations credited to another album artist: Featured In.
    await album('f1', 'Zed Hits', owner: 'va', year: 2022, added: '2026-03-01');
    await album('f2', 'Abc Hits', owner: 'va', year: 2018, added: '2026-05-01');
    await album('f3', 'Mix', owner: 'va');
    await database.libraryDao.upsertSongs([
      for (final id in ['f1', 'f2', 'f3'])
        SongsTableCompanion.insert(
          id: '$id-song',
          title: 'Song',
          albumId: Value(id),
          artistId: const Value('a1'),
        ),
    ]);
  }

  Future<ArtistAlbumBuckets> load([AlbumSortOrder? sort]) =>
      (sort == null
              ? database.libraryDao.watchArtistAlbumBuckets('a1')
              : database.libraryDao.watchArtistAlbumBuckets('a1', sort: sort))
          .firstWhere(
            (b) =>
                b.primaryAlbums.length == 5 && b.featuredInAlbums.length == 3,
          );

  List<String> ids(List<AlbumsTableData> albums) =>
      albums.map((a) => a.id).toList();

  test('every sort key orders primary and Featured In', () async {
    await seed();
    final newest = await load(AlbumSortOrder.newest);
    // Year desc (null last), then added desc, then name.
    expect(ids(newest.primaryAlbums), ['e', 'a', 'b', 'c', 'd']);
    expect(ids(newest.featuredInAlbums), ['f1', 'f2', 'f3']);

    final name = await load(AlbumSortOrder.name);
    expect(ids(name.primaryAlbums), ['a', 'b', 'd', 'e', 'c']);
    expect(ids(name.featuredInAlbums), ['f2', 'f3', 'f1']);

    final recent = await load(AlbumSortOrder.recentlyAdded);
    // Null added date last.
    expect(ids(recent.primaryAlbums), ['d', 'c', 'a', 'b', 'e']);
    expect(ids(recent.featuredInAlbums), ['f2', 'f1', 'f3']);
  });

  test('default and artist sort equal newest and the full scan', () async {
    await seed();
    final byDefault = await load();
    final scan = await database.libraryDao.debugArtistAlbumBucketsByFullScan(
      'a1',
    );
    expect(ids(byDefault.primaryAlbums), ids(scan.primaryAlbums));
    expect(ids(byDefault.featuredInAlbums), ids(scan.featuredInAlbums));
    final artist = await load(AlbumSortOrder.artist);
    expect(ids(artist.primaryAlbums), ids(byDefault.primaryAlbums));
    expect(ids(artist.featuredInAlbums), ids(byDefault.featuredInAlbums));
    final newest = await load(AlbumSortOrder.newest);
    expect(ids(newest.primaryAlbums), ids(byDefault.primaryAlbums));
  });

  test('full scan honours the sort key', () async {
    await seed();
    for (final sort in AlbumSortOrder.values) {
      final scan = await database.libraryDao.debugArtistAlbumBucketsByFullScan(
        'a1',
        sort: sort,
      );
      final watched = await load(sort);
      expect(ids(scan.primaryAlbums), ids(watched.primaryAlbums));
      expect(ids(scan.featuredInAlbums), ids(watched.featuredInAlbums));
    }
  });

  test('ties fall through year, added date, name, id', () async {
    await database.libraryDao.upsertArtists([
      ArtistsTableCompanion.insert(id: 'a1', name: 'Artist 1'),
    ]);
    // Same lower-case name, same year and date: id decides.
    await album('t2', 'Same', owner: 'a1', year: 2000, added: '2026-01-01');
    await album('t1', 'SAME', owner: 'a1', year: 2000, added: '2026-01-01');
    // Same name, different year: name sort puts the newer year first.
    await album('t3', 'same', owner: 'a1', year: 2010, added: '2025-01-01');
    // Same year, no added date: name decides for recentlyAdded ties.
    await album('t5', 'Zulu', owner: 'a1', year: 1990);
    await album('t4', 'Yankee', owner: 'a1', year: 1990);
    Future<List<String>> run(AlbumSortOrder s) async => ids(
      (await database.libraryDao
              .watchArtistAlbumBuckets('a1', sort: s)
              .firstWhere((b) => b.primaryAlbums.length == 5))
          .primaryAlbums,
    );
    expect(await run(AlbumSortOrder.newest), ['t3', 't1', 't2', 't4', 't5']);
    expect(await run(AlbumSortOrder.name), ['t3', 't1', 't2', 't4', 't5']);
    expect(await run(AlbumSortOrder.recentlyAdded), [
      't1',
      't2',
      't3',
      't4',
      't5',
    ]);
  });
}
