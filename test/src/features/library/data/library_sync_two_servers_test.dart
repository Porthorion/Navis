import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';

import '../../../../helpers/expect_owned.dart';
import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';
import '../../../../helpers/second_server.dart';
import '../../../../helpers/test_database.dart';

/// A sync of server A cannot remove, unlike or change a row of server B.
void main() {
  late NavisDatabase database;
  late ServerConfigRepository repository;
  late FakeLibrarySyncApi api;
  late DriftLibrarySyncEngine engine;

  setUp(() async {
    database = createTestDatabase();
    repository = await seedSyncSession(database);
    api = FakeLibrarySyncApi();
    engine = serialDriftEngine(
      api: api,
      database: database,
      repository: repository,
    );
  });

  tearDown(() => database.close());

  /// Artists a0..a9, each with album al$i holding song s$i; album al0 also
  /// holds `extra`. [gone] numbers lose artist, album and song.
  void serve({
    Set<int> gone = const {},
    bool extra = true,
    DateTime? starred,
    DateTime? created,
  }) {
    final albums = <Album>[
      for (var i = 0; i < 10; i++)
        if (!gone.contains(i))
          Album(
            id: 'al$i',
            name: 'Album $i',
            artistId: 'a$i',
            created: created,
            songs: [
              Song(
                id: 's$i',
                title: 's$i',
                albumId: 'al$i',
                artistId: 'a$i',
                starred: i == 0 ? starred : null,
              ),
              if (i == 0 && extra)
                Song(id: 'extra', title: 'extra', albumId: 'al0'),
            ],
          ),
    ];
    api.artists
      ..clear()
      ..addAll([
        for (var i = 0; i < 10; i++)
          if (!gone.contains(i)) Artist(id: 'a$i', name: 'Artist $i'),
      ]);
    api.artistDetails
      ..clear()
      ..addAll({
        for (final album in albums)
          album.artistId!: Artist(
            id: album.artistId!,
            name: 'Artist ${album.artistId!.substring(1)}',
            albums: [album],
          ),
      });
    api.fastPathPages[0] = albums;
    api.albumDetails
      ..clear()
      ..addAll({for (final album in albums) album.id: album});
  }

  /// A full check, confirming a large removal a former one held.
  Future<LibrarySyncState> fullCheck() async =>
      await engine.executeSyncPlan(await repairPlanAfterDialog(database));

  Future<void> syncOnly(LibrarySyncTarget target) => engine.executeSyncPlan(
    syncPlanForTest(LibrarySyncPlanKind.targetedHydration, target: target),
  );

  Future<Set<String>> ownIds(String table) async => {
    for (final row
        in await database
            .customSelect('SELECT id FROM $table WHERE server_id = 1')
            .get())
      row.read<String>('id'),
  };

  test('what A lost goes and B stays', () async {
    serve();
    await fullCheck();
    final second = await seedSecondServer(database);

    serve(gone: {9}, extra: false);
    expect((await fullCheck()).candidateStatus, isNull);

    expect(await ownIds('artists'), isNot(contains('a9')));
    expect(await ownIds('albums'), isNot(contains('al9')));
    expect(await ownIds('songs'), isNot(contains('s9')));
    expect(await ownIds('songs'), isNot(contains('extra')));
    expect(await ownIds('songs'), contains('s0'));
    await expectSecondServerUntouched(database, second);
    await expectOwned(database);
  });

  test('an emptied A removes, holds and counts only its own rows', () async {
    // The fingerprint also covers the start second of the check, so two runs
    // are compared by their count, and the held rows are searched for B.
    Future<int> holdEmpty() async {
      serve();
      await fullCheck();
      serve(gone: {for (var i = 0; i < 10; i++) i});
      final held = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );
      expect(held.candidateStatus, 'awaitingDeletionConfirmation');
      final state = await database.librarySyncDao.getOrCreateState(1);
      return state.deletionCandidateCount;
    }

    final alone = await holdEmpty();
    await database.close();
    database = createTestDatabase();
    repository = await seedSyncSession(database);
    engine = serialDriftEngine(
      api: api,
      database: database,
      repository: repository,
    );
    serve();
    await fullCheck();
    final second = await seedSecondServer(database);
    serve(gone: {for (var i = 0; i < 10; i++) i});
    await engine.executeSyncPlan(
      syncPlanForTest(LibrarySyncPlanKind.fullRepair),
    );
    final state = await database.librarySyncDao.getOrCreateState(1);

    expect(state.deletionCandidateCount, alone);
    final work = await database.select(database.librarySyncWorkTable).get();
    expect(work.where((row) => '$row'.contains(secondKey)), isEmpty);
    await fullCheck();
    expect(await ownIds('artists'), isEmpty);
    expect(await ownIds('albums'), isEmpty);
    expect(await ownIds('songs'), isEmpty);
    await expectSecondServerUntouched(database, second);
    await expectOwned(database);
  });

  test('a running scan does not hold the first setup of A beside B', () async {
    final second = await seedSecondServer(database);
    api.scanStatus = const ScanStatus(scanning: true, count: 10);
    serve();

    final result = await fullCheck();

    expect(result.candidateStatus, isNull);
    expect(await ownIds('songs'), contains('s0'));
    await expectSecondServerUntouched(database, second);
    await expectOwned(database);
  });

  test('a new, empty A beside B without artist lists syncs', () async {
    final second = await seedSecondServer(database);
    const refused = SubsonicNotFoundException(message: 'not found');
    api.getArtistsError = refused;
    api.throwOnIndexes = refused;

    final result = await fullCheck();

    expect(result.errorMessage, isNull);
    expect(result.status, LibrarySyncStatus.succeeded);
    await expectSecondServerUntouched(database, second);
  });

  test('a compatibility audit of A reads nothing of B', () async {
    serve(created: DateTime.utc(2025));
    await fullCheck();
    final second = await seedSecondServer(database);
    // Known to A, newer than all of A's albums and older than B's.
    api.newestPages[0] = [
      Album(
        id: 'al0',
        name: 'Album 0',
        artistId: 'a0',
        created: DateTime.utc(2026),
      ),
    ];
    api.calls.clear();

    await engine.executeSyncPlan(
      syncPlanForTest(LibrarySyncPlanKind.compatibilityAudit),
    );

    // The page was news to A, so the probe asked for the next one.
    expect(api.calls, contains(startsWith('getNewestAlbumListPage:1:')));
    expect(api.calls, isNot(contains('getArtist:${b('b-artist')}')));
    await expectSecondServerUntouched(database, second);
  });

  test('discovery of A without indexes checks no artist of B', () async {
    serve();
    await fullCheck();
    final second = await seedSecondServer(database);
    // A delta check may not list artists, so it works from the known ones.
    api.throwOnIndexes = const SubsonicNotFoundException(message: 'not found');
    api.calls.clear();

    await engine.executeSyncPlan(
      syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
    );

    expect(api.calls, contains('getArtist:a0'));
    expect(api.calls, isNot(contains('getArtist:${b('b-artist')}')));
    await expectSecondServerUntouched(database, second);
  });

  test('A without playlists leaves B and the device playlist', () async {
    serve();
    api.playlists = const [Playlist(id: 'mine', name: 'Mine', songCount: 0)];
    await fullCheck();
    await syncOnly(const LibrarySyncTarget.playlistHeaders());
    final second = await seedSecondServer(database);
    final device = await database.playlistDao.createLocalPlaylist('Device', []);

    api.playlists = const [];
    await syncOnly(const LibrarySyncTarget.playlistHeaders());

    final left = await database.select(database.playlistsTable).get();
    expect(
      left.map((row) => row.id),
      unorderedEquals([device, b('b-playlist')]),
    );
    await expectSecondServerUntouched(database, second);
    await expectOwned(database, tables: const {'songs'});
  });

  test("A's like goes after the usual proof and B's stays", () async {
    serve(starred: DateTime.utc(2026, 1, 2));
    await fullCheck();
    expect(await database.libraryDao.getStarredIds('song', serverId: 1), {
      's0',
    });
    final second = await seedSecondServer(database);

    // A lists no like, and says so when asked about the song.
    serve();
    await syncOnly(const LibrarySyncTarget.starred());
    await syncOnly(const LibrarySyncTarget.starred());

    final liked = await database
        .customSelect('SELECT id FROM songs WHERE starred IS NOT NULL')
        .get();
    expect(liked.map((row) => row.read<String>('id')), isNot(contains('s0')));
    // B's starred song lacks an album name: A must not fetch that album.
    expect(api.calls.where((call) => call.contains(secondKey)), isEmpty);
    await expectSecondServerUntouched(database, second);
    await expectOwned(database, tables: const {'songs'});
  });

  test("A's promotion keeps the reset marks of B", () async {
    serve();
    await fullCheck();
    final second = await seedSecondServer(database);

    serve(extra: false);
    expect((await fullCheck()).candidateStatus, isNull);

    final album = await (database.select(
      database.albumsTable,
    )..where((row) => row.id.equals(b('b-rebuild')))).getSingle();
    expect(album.catalogAvailability, 'pendingRebuild');
    await expectSecondServerUntouched(database, second);
    await expectOwned(database);
  });

  test("a hidden chosen song of B does not enter A's review", () async {
    serve();
    await fullCheck();
    final second = await seedSecondServer(database);

    expect((await fullCheck()).candidateStatus, isNull);

    final review = await pendingRecoveryReviews(database, 1);
    expect(review.map((row) => row.oldId), isNot(contains(b('b-hidden'))));
    await expectSecondServerUntouched(database, second);
    await expectOwned(database);
  });

  test("a song in a playlist of B's user stays when its file goes", () async {
    serve();
    await fullCheck();
    await seedSecondServer(database);
    await database
        .into(database.songsTable)
        .insert(
          SongsTableCompanion.insert(
            serverId: const Value(2),
            id: b('b-listed'),
            title: 'listed',
            serverDeletedAt: Value(DateTime.utc(2026)),
          ),
        );
    await database
        .into(database.playlistSongsTable)
        .insert(
          PlaylistSongsTableCompanion.insert(
            playlistId: b('b-playlist'),
            songId: b('b-listed'),
            sortOrder: 1,
          ),
        );

    await database.libraryDao.deleteLocalOnlySong(b('b-listed'));

    expect(await ownIds('songs'), isNot(contains(b('b-listed'))));
    expect(
      await database.libraryDao.getSongsByIds([b('b-listed')]),
      hasLength(1),
    );
  });

  test('a full check leaves a row without an owner', () async {
    serve();
    await fullCheck();
    final second = await seedSecondServer(database);
    await database
        .into(database.artistsTable)
        .insert(ArtistsTableCompanion.insert(id: 'orphan-ar', name: 'Orphan'));
    await database
        .into(database.albumsTable)
        .insert(
          AlbumsTableCompanion.insert(
            id: 'orphan-al',
            name: 'Orphan',
            artistId: const Value('orphan-ar'),
          ),
        );
    await database
        .into(database.songsTable)
        .insert(
          SongsTableCompanion.insert(
            id: 'orphan-s',
            title: 'Orphan',
            albumId: const Value('orphan-al'),
            artistId: const Value('orphan-ar'),
          ),
        );

    serve(extra: false);
    expect((await fullCheck()).candidateStatus, isNull);

    final song = (await database.libraryDao.getSongsByIds(['orphan-s'])).single;
    expect(song.albumId, 'orphan-al');
    expect(song.serverDeletedAt, isNull);
    expect(
      await database.libraryDao.getAlbumsByIds(['orphan-al']),
      hasLength(1),
    );
    expect(
      await database.libraryDao.getArtistsByIds(['orphan-ar']),
      hasLength(1),
    );
    await expectSecondServerUntouched(database, second);
  });

  group('each query answers for one server only', () {
    late SecondServer second;

    // No sync runs here, so the rows of the later step can be present.
    setUp(
      () async => second = await seedSecondServer(database, phase3Rows: true),
    );

    test('stale songs', () async {
      final stale = await database.librarySyncCandidateDao.getStaleSongsPage(
        serverId: 1,
        generation: 1,
        afterId: '',
        limit: 100,
      );
      expect(stale, isEmpty);
    });

    test('artists and albums a sync may call stale', () async {
      expect(await database.libraryDao.getArtistsOf(1), isEmpty);
      expect(await database.libraryDao.getAlbumsOf(1), isEmpty);
      expect(await database.libraryDao.getArtistsOf(second.id), hasLength(1));
      expect(await database.libraryDao.getAlbumsOf(second.id), hasLength(3));
    });

    test('album and artist deletes take only rows of their server', () async {
      await database.libraryDao.deleteAlbumsByIds([
        b('b-album'),
        b('b-rebuild'),
      ], serverId: 1);
      await database.libraryDao.deleteArtistsByIds([
        b('b-artist'),
      ], serverId: 1);
      await expectSecondServerUntouched(database, second);
    });

    test('an album delete leaves a song without an owner', () async {
      await database
          .into(database.songsTable)
          .insert(
            SongsTableCompanion.insert(
              id: 'orphan-s',
              title: 'Orphan',
              albumId: Value(b('b-rebuild')),
            ),
          );
      await database.libraryDao.deleteAlbumsByIds([
        b('b-rebuild'),
      ], serverId: second.id);
      expect(
        await database.libraryDao.getSongsByIds(['orphan-s']),
        hasLength(1),
      );
    });

    test('starred ids', () async {
      expect(
        await database.libraryDao.getStarredIds('song', serverId: 1),
        isEmpty,
      );
    });

    test('server playlists', () async {
      expect(
        await database.playlistDao.getServerPlaylists(serverId: 1),
        isEmpty,
      );
      await database.playlistDao.reconcileServerPlaylists(
        const [],
        const [],
        serverId: 1,
      );
      await expectSecondServerUntouched(database, second);
    });

    test('live catalog rows', () async {
      Future<bool> live() =>
          database.libraryDao.hasLiveCatalogRows(serverId: 1);
      expect(await live(), isFalse);
      // Each arm of the song test alone, so a lost bracket shows.
      await database.customStatement('DELETE FROM artists');
      await database.customStatement('DELETE FROM albums');
      await database.customStatement(
        "UPDATE songs SET catalog_availability = 'pendingRebuild', "
        'server_deleted_at = 1',
      );
      expect(await live(), isFalse);
      expect(
        await database.libraryDao.hasLiveCatalogRows(serverId: second.id),
        isTrue,
      );
    });
  });
}
