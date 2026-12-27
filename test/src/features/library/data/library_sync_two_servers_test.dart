import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/data/song_identity_reconciler.dart';
import 'package:navis/src/features/library/data/entity_identity_reconciler.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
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

  group('work lists and matching', () {
    /// One of A's songs is the recording B holds too.
    Song twin(String id, {DateTime? starred}) => Song(
      id: id,
      title: twinTitle,
      artist: twinArtist,
      duration: twinDuration,
      musicBrainzId: twinRecording,
      albumId: 'al1',
      artistId: 'a1',
      starred: starred,
    );

    void serveAlbum1(List<Song> songs) {
      serve();
      api.albumDetails['al1'] = Album(
        id: 'al1',
        name: 'Album 1',
        artistId: 'a1',
        songs: songs,
      );
      api.fastPathPages[0] = api.albumDetails.values.toList();
      api.artistDetails['a1'] = Artist(
        id: 'a1',
        name: 'Artist 1',
        albums: [api.albumDetails['al1']!],
      );
    }

    void serveTwin() => serveAlbum1([
      Song(id: 's1', title: 's1', albumId: 'al1', artistId: 'a1'),
      twin('mine'),
    ]);

    test('an incremental run of A asks for no album of B', () async {
      serve();
      await fullCheck();
      final second = await seedSecondServer(database);
      api.calls.clear();

      final result = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
      );

      expect(api.calls.where((call) => call.contains(secondKey)), isEmpty);
      expect(result.pendingHydrationCount, 0);
      await expectSecondServerUntouched(database, second);
    });

    test('a hydration-only run of A loads its own waiting album', () async {
      serve();
      await fullCheck();
      final second = await seedSecondServer(database);
      await database.libraryDao.markAlbumsPendingHydrationByIds(['al2']);
      api.calls.clear();

      await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.targetedHydration),
      );

      expect(api.calls, contains('getAlbum:al2'));
      expect(api.calls.where((call) => call.contains(secondKey)), isEmpty);
      await expectSecondServerUntouched(database, second);
    });

    Future<void> insertOwnCopy() => database
        .into(database.songsTable)
        .insert(
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'ext-own',
            title: twinTitle,
            artistName: const Value(twinArtist),
            recordingMbid: const Value(twinRecording),
            starred: Value(DateTime.utc(2026)),
            isProvisional: const Value(true),
            isExternal: const Value(true),
          ),
        );

    Future<Map<String, String>> aliases() async => {
      for (final alias in await database.songIdentityDao.getAliases())
        alias.oldSongId: alias.canonicalSongId,
    };

    test("loading one album of A matches against A's own copies", () async {
      serve();
      await fullCheck();
      final second = await seedSecondServer(database);
      await insertOwnCopy();

      serveTwin();
      await syncOnly(const LibrarySyncTarget.album('al1'));

      final aliases = await database.songIdentityDao.getAliases();
      expect(aliases.map((alias) => alias.oldSongId), ['ext-own']);
      await expectSecondServerUntouched(database, second);
    });

    test('a probe of A counts no waiting album of B', () async {
      serve();
      await fullCheck();
      await seedSecondServer(database);

      final result = await engine.probeCatalog();

      expect(result.pendingHydrationCount, 0);
    });

    test("a full check of A matches A's own copy", () async {
      serve();
      await fullCheck();
      final second = await seedSecondServer(database);
      await insertOwnCopy();

      serveTwin();
      expect((await fullCheck()).candidateStatus, isNull);

      expect(await aliases(), {'ext-own': 'mine'});
      await expectSecondServerUntouched(database, second);
    });

    test("A's promotion relinks a liked song it had to keep", () async {
      serveAlbum1([twin('old', starred: DateTime.utc(2026))]);
      await fullCheck();
      final second = await seedSecondServer(database);

      // `old` is kept as unavailable by this check itself, so only the pass
      // that runs after the removals can match it.
      serveAlbum1([twin('mine')]);
      expect((await fullCheck()).candidateStatus, isNull);

      expect(await aliases(), {'old': 'mine'});
      await expectSecondServerUntouched(database, second);
    });

    test('a new recording on A leaves the copy B holds', () async {
      serve();
      await fullCheck();
      final second = await seedSecondServer(database);

      serveTwin();
      expect((await fullCheck()).candidateStatus, isNull);

      expect(await ownIds('songs'), contains('mine'));
      expect(await database.songIdentityDao.getAliases(), isEmpty);
      await expectSecondServerUntouched(database, second);
    });

    test('an unheld preview row of B goes and the held rows stay', () async {
      serve();
      await fullCheck();
      final second = await seedSecondServer(database);
      await database
          .into(database.songsTable)
          .insert(
            SongsTableCompanion.insert(
              serverId: Value(second.id),
              id: b('b-preview'),
              title: 'preview',
              isProvisional: const Value(true),
              isExternal: const Value(true),
            ),
          );

      // The clean-up of a run that publishes no catalog.
      await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
      );

      expect(
        await database.libraryDao.getSongsByIds([b('b-preview')]),
        isEmpty,
      );
      await expectSecondServerUntouched(database, second);
    });
  });

  group('each query answers for one server only', () {
    late SecondServer second;

    // No sync runs here, so the rows of the later step can be present.
    setUp(() async => second = await seedSecondServer(database));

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
      expect(await database.libraryDao.getAlbumsOf(second.id), hasLength(4));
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

    test('waiting albums: the list, the count and the watch', () async {
      final dao = database.libraryDao;
      final waiting = [b('b-waiting')];
      expect(await dao.getPendingHydrationAlbumIds(serverId: 1), isEmpty);
      expect(
        await dao.getPendingHydrationAlbumIds(serverId: second.id),
        waiting,
      );
      expect(await dao.countPendingHydrationAlbums(serverId: 1), 0);
      expect(await dao.countPendingHydrationAlbums(serverId: second.id), 1);
      expect(await dao.watchPendingHydrationAlbums(serverId: 1).first, 0);
    });

    test("the setup gate counts A's waiting albums only", () async {
      await database.librarySyncDao.getOrCreateState(1);
      await database.librarySyncDao.writeState(
        const LibrarySyncStateTableCompanion(
          serverId: Value(1),
          currentGeneration: Value(1),
        ),
      );
      final ready = await recordInitialCatalogReadiness(
        database: database,
        serverId: 1,
        result: LibrarySyncState(
          status: LibrarySyncStatus.partial,
          stage: LibrarySyncStage.completed,
          metadataReady: true,
          onlyIncompleteAlbumDetails: true,
          catalogPublishedThisRun: true,
          pendingHydrationCount: 1,
        ),
      );
      // The run reports one of A's and A has none: B's must not make it up.
      expect(ready, isFalse);
    });

    test('songs due for verification', () async {
      final due = await database.libraryDao.getAlbumsDueForSongVerification(
        serverId: 1,
        before: DateTime.utc(2026),
        limit: 100,
      );
      expect(due, isEmpty);
    });

    test('recently added ranks, complete and partial feed', () async {
      for (final complete in [true, false]) {
        await database.libraryDao.replaceRecentlyAddedRanksFromNewestFeed(
          const {'al0': 0},
          serverId: 1,
          complete: complete,
        );
      }
      await expectSecondServerUntouched(database, second);
    });

    test('provisional candidates', () async {
      final identity = database.songIdentityDao;
      expect(await identity.getProvisionalSongs(serverId: 1), isEmpty);
      expect(await identity.getProvisionalAlbums(serverId: 1), isEmpty);
      expect(await identity.getProvisionalArtists(serverId: 1), isEmpty);
      // The gone song counts too.
      expect(
        await identity.getProvisionalSongs(serverId: second.id),
        hasLength(2),
      );
    });

    /// A library song of A: the recording B's copy holds.
    Future<SongsTableData> ownTwin() async {
      await database
          .into(database.songsTable)
          .insert(
            SongsTableCompanion.insert(
              serverId: const Value(1),
              id: 'mine',
              title: twinTitle,
              artistName: const Value(twinArtist),
              duration: const Value(twinDuration),
              recordingMbid: const Value(twinRecording),
            ),
          );
      return (await database.libraryDao.getSongById('mine'))!;
    }

    test('the matcher never takes a row of another server', () async {
      final mine = await ownTwin();
      final copy = (await database.libraryDao.getSongById(b('b-copy')))!;
      final reconciler = SongIdentityReconciler(database.songIdentityDao);
      SongIdentityMatchResult match(SongsTableData candidate) =>
          reconciler.matchCanonicalSong(
            canonicalSong: mine,
            provisionalSongs: [candidate],
          );
      expect(match(copy), isA<SongIdentityUnmatched>());
      expect(
        match(copy.copyWith(serverId: const Value(1))),
        isA<SongIdentityMatched>(),
      );
    });

    test('a remote copy relinks within its server only', () async {
      await ownTwin();
      await database
          .into(database.songsTable)
          .insert(
            SongsTableCompanion.insert(
              serverId: const Value(1),
              id: 'ext-own',
              title: twinTitle,
              artistName: const Value(twinArtist),
              recordingMbid: const Value(twinRecording),
              isProvisional: const Value(true),
              isExternal: const Value(true),
            ),
          );
      await database.libraryDao.scheduleSongSearchIndexRefresh();

      final aliases = await SongIdentityReconciler(database.songIdentityDao)
          .relinkExternalCopies([b('b-copy'), 'ext-own']);

      // B's copy may meet B's own song; A's recording is no rival of it.
      expect(aliases, {b('b-copy'): b('b-twin'), 'ext-own': 'mine'});
    });

    test('a remap across servers throws and changes nothing', () async {
      await ownTwin();
      Future<List<String>> dump() async => [
        for (final table in [
          'songs',
          'albums',
          'artists',
          'cached_tracks',
          'entity_identity_aliases',
          'star_sync_queue',
        ])
          for (final row
              in await database.customSelect('SELECT * FROM $table').get())
            '${row.data}',
      ];
      await database
          .into(database.albumsTable)
          .insert(
            AlbumsTableCompanion.insert(
              serverId: const Value(1),
              id: 'my-al',
              name: 'Mine',
            ),
          );
      await database
          .into(database.artistsTable)
          .insert(
            ArtistsTableCompanion.insert(
              serverId: const Value(1),
              id: 'my-ar',
              name: 'Mine',
            ),
          );
      final before = await dump();
      final identity = database.songIdentityDao;

      await expectLater(
        identity.remapSongIdentity(
          oldSongId: b('b-copy'),
          canonicalSongId: 'mine',
          matchReason: 'test',
        ),
        throwsStateError,
      );
      await expectLater(
        identity.remapAlbumIdentity(
          oldAlbumId: b('b-provisional'),
          canonicalAlbumId: 'my-al',
          matchReason: 'test',
        ),
        throwsStateError,
      );
      await expectLater(
        identity.remapArtistIdentity(
          oldArtistId: b('b-old-artist'),
          canonicalArtistId: 'my-ar',
          matchReason: 'test',
        ),
        throwsStateError,
      );

      expect(await dump(), before);
    });

    test("moved parents of B are not asked about by A's run", () async {
      final asked = <String>[];
      await EntityIdentityReconciler(database).relinkMovedParents(
        serverId: 1,
        canStart: (_) => true,
        ask: (type, id) async {
          asked.add(id);
          return (
            found: true,
            hasContent: true,
            songIds: const <String>{},
            starredSongIds: const <String>{},
            starred: false,
          );
        },
      );
      expect(asked, isEmpty);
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
