import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/snapshot_write_guard.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';
import '../../../../helpers/test_database.dart';

/// A field a server answer leaves out says nothing about a like or a rating
/// (#1487).
void main() {
  late NavisDatabase database;
  late FakeLibrarySyncApi api;
  late DriftLibrarySyncEngine engine;

  setUp(() async {
    database = createTestDatabase();
    api = FakeLibrarySyncApi();
    engine = serialDriftEngine(
      api: api,
      database: database,
      repository: await seedSyncSession(database),
    );
  });
  tearDown(() => database.close());

  final likedAt = DateTime.utc(2026, 9, 5);

  Song song(String id, {bool liked = false, int? rating, String? title}) =>
      Song(
        id: id,
        title: title ?? id,
        album: 'Album',
        albumId: 'a',
        artistId: 'ar',
        artist: 'Artist',
        duration: 100,
        genres: const [],
        starred: liked ? likedAt : null,
        userRating: rating,
      );

  Album album(
    List<Song> songs, {
    String name = 'Album',
    bool liked = false,
    int? rating,
    int? plays,
  }) => Album(
    id: 'a',
    name: name,
    artistId: 'ar',
    artist: 'Artist',
    songCount: songs.length,
    duration: 100 * songs.length,
    playCount: plays,
    starred: liked ? likedAt : null,
    userRating: rating,
    songs: songs,
  );

  /// [listRatings]/[detailRatings]/[stars] false: those answers leave the field
  /// out. `getStarred2` always says what is liked.
  void serve(
    Album full, {
    bool listRatings = true,
    bool detailRatings = true,
    bool stars = true,
  }) {
    final listed = full.copyWith(
      songs: const <Song>[],
      userRating: listRatings ? full.userRating : null,
      starred: stars ? full.starred : null,
    );
    final artist = Artist(id: 'ar', name: 'Artist', albumCount: 1);
    api.fastPathPages[0] = [listed];
    api.albumDetails['a'] = full.copyWith(
      userRating: detailRatings ? full.userRating : null,
      starred: stars ? full.starred : null,
      songs: [
        for (final s in full.songs)
          s.copyWith(
            userRating: detailRatings ? s.userRating : null,
            starred: stars ? s.starred : null,
          ),
      ],
    );
    api.artists
      ..clear()
      ..add(artist);
    api.artistDetails['ar'] = artist.copyWith(albums: [listed]);
    api.indexes = Indexes(
      lastModified: DateTime.now(),
      indexes: [
        IndexesIndex(name: 'A', artists: [artist]),
      ],
    );
    api.starredContent = StarredContent(
      albums: [if (full.starred != null) full],
      songs: [
        for (final s in full.songs)
          if (s.starred != null) s,
      ],
    );
  }

  Future<void> run(
    LibrarySyncPlanKind kind, {
    LibrarySyncTarget target = const LibrarySyncTarget.catalog(),
  }) async {
    final state = await engine.executeSyncPlan(
      syncPlanForTest(kind, target: target),
    );
    expect(state.status, LibrarySyncStatus.succeeded);
  }

  Future<AlbumsTableData> albumRow() async =>
      (await database.libraryDao.getAlbumById('a'))!;
  Future<SongsTableData> songRow(String id) async =>
      (await database.libraryDao.getSongById(id))!;

  for (final kind in [
    LibrarySyncPlanKind.deltaReconcile,
    LibrarySyncPlanKind.fullRepair,
  ]) {
    test('${kind.name} keeps likes and ratings left out', () async {
      serve(
        album(
          [song('s1', liked: true, rating: 5), song('s2')],
          liked: true,
          rating: 4,
        ),
      );
      await run(LibrarySyncPlanKind.fullRepair);
      // Another server build: nothing but getStarred2 says anything.
      await database.customStatement(
        'UPDATE server_config SET capabilities = NULL',
      );
      serve(
        album(
          [song('s1', liked: true, rating: 5, title: 'x'), song('s2')],
          name: 'Renamed',
          plays: 3,
          liked: true,
          rating: 4,
        ),
        listRatings: false,
        detailRatings: false,
        stars: false,
      );
      await run(kind);

      final a = await albumRow();
      final s = await songRow('s1');
      expect([a.name, s.title], ['Renamed', 'x']);
      expect([a.userRating, s.userRating], [4, 5]);
      expect([a.starred, s.starred], [isNotNull, isNotNull]);
    });
  }

  test(
    'a rating removed elsewhere goes where the server sends ratings',
    () async {
      serve(album([song('s1', rating: 5), song('s2', rating: 2)], rating: 4));
      await run(LibrarySyncPlanKind.fullRepair);
      serve(album([song('s1'), song('s2', rating: 2)]));

      await run(LibrarySyncPlanKind.deltaReconcile);
      expect((await albumRow()).userRating, 0);
      await run(LibrarySyncPlanKind.fullRepair);
      expect(
        [(await songRow('s1')).userRating, (await songRow('s2')).userRating],
        [0, 2],
      );
    },
  );

  test('a rating only album details carry survives a quick check', () async {
    serve(album([song('s1', rating: 5)]), listRatings: false);
    await run(LibrarySyncPlanKind.fullRepair);
    await database.starSyncDao.setRating(
      itemId: 'a',
      itemType: 'album',
      rating: 4,
    );
    for (final action in await database.starSyncDao.getPendingActions()) {
      await database.starSyncDao.removeAction(action.id);
    }
    await database.delete(database.librarySyncLocalMutationsTable).go();

    await run(LibrarySyncPlanKind.deltaReconcile);
    expect((await albumRow()).userRating, 4);
  });

  // Since 2.0 the app can be used offline between an update and its rebuild.
  test('likes and ratings set offline survive a reset and rebuild', () async {
    serve(
      album([
        song('kept', liked: true, rating: 2),
        song('gone', liked: true, rating: 3),
        song('new'),
      ]),
    );
    await run(LibrarySyncPlanKind.fullRepair);
    final stars = database.starSyncDao;
    await stars.setStarred(itemId: 'gone', itemType: 'song', liked: false);
    await stars.setRating(itemId: 'gone', itemType: 'song', rating: 0);
    await stars.setStarred(itemId: 'new', itemType: 'song', liked: true);
    await stars.setRating(itemId: 'new', itemType: 'song', rating: 4);
    final queued = (await stars.getPendingActions())
        .map((row) => (row.id, row.itemId, row.operation, row.action))
        .toList();
    expect(queued, hasLength(4));

    await database.libraryDao.clearLibraryData();
    // The server still answers with what it knew before.
    await run(LibrarySyncPlanKind.fullRepair);

    expect(
      (await stars.getPendingActions()).map(
        (row) => (row.id, row.itemId, row.operation, row.action),
      ),
      queued,
    );
    Future<(bool, int)> choice(String id) async {
      final row = await songRow(id);
      return (row.starred != null, row.userRating ?? 0);
    }

    expect(await choice('kept'), (true, 2));
    expect(await choice('gone'), (false, 0));
    expect(await choice('new'), (true, 4));
  });

  test('a like left out is no change to write on every check', () async {
    serve(album([song('s1')], liked: true));
    final artist = Artist(
      id: 'ar',
      name: 'Artist',
      albumCount: 1,
      starred: likedAt,
    );
    api.starredContent = StarredContent(
      albums: api.starredContent.albums,
      artists: [artist],
    );
    await run(LibrarySyncPlanKind.fullRepair);
    await run(
      LibrarySyncPlanKind.targetedHydration,
      target: const LibrarySyncTarget.starred(),
    );
    expect((await albumRow()).starred, isNotNull);
    expect((await database.libraryDao.getArtistById('ar'))?.starred, isNotNull);
    await database.customStatement('CREATE TABLE writes (row TEXT)');
    for (final table in ['albums', 'artists']) {
      await database.customStatement(
        'CREATE TRIGGER count_$table AFTER UPDATE OF name ON $table '
        "BEGIN INSERT INTO writes VALUES ('$table'); END",
      );
    }
    Future<Set<String>> writes() async => {
      for (final row
          in await database.customSelect('SELECT row FROM writes').get())
        row.read<String>('row'),
    };

    serve(album([song('s1')], liked: true), stars: false);
    await run(LibrarySyncPlanKind.deltaReconcile);
    expect(await writes(), isEmpty);

    // The check did compare both rows.
    serve(album([song('s1')], name: 'New', liked: true), stars: false);
    api.artistDetails['ar'] = api.artistDetails['ar']!.copyWith(name: 'New');
    api.artists[0] = api.artists[0].copyWith(name: 'New');
    await run(LibrarySyncPlanKind.deltaReconcile);
    expect(await writes(), {'albums', 'artists'});
  });

  test('only the starred list removes a like', () async {
    serve(album([song('s1', liked: true)], liked: true));
    await run(LibrarySyncPlanKind.fullRepair);
    serve(album([song('s1')]));

    await run(LibrarySyncPlanKind.deltaReconcile);
    await run(LibrarySyncPlanKind.fullRepair);
    expect((await albumRow()).starred, isNotNull);
    expect((await songRow('s1')).starred, isNotNull);

    const starred = LibrarySyncTarget.starred();
    await run(LibrarySyncPlanKind.targetedHydration, target: starred);
    await run(LibrarySyncPlanKind.targetedHydration, target: starred);
    expect((await albumRow()).starred, isNull);
    expect((await songRow('s1')).starred, isNull);
  });

  test('a queued unlike wins over an answer without the field', () async {
    await database.starSyncDao.queueStarAction(
      itemId: 's1',
      itemType: 'song',
      action: 'unstar',
    );
    final row = (await SnapshotWriteGuard.read(database, null)).song(
      SongsTableCompanion.insert(
        serverId: const Value(1),
        id: 's1',
        title: 's1',
        starred: const Value(null),
        userRating: const Value(null),
      ),
    );
    expect(row.starred, const Value<DateTime?>(null));
    expect(row.userRating.present, isFalse);
  });
}
