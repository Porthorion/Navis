import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/api/sync_request_scope.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/data/adaptive_library_sync_coordinator.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/domain/sync_run_contract.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/test_database.dart';

final _meteredManualDiscoveryPlan = syncPlanForTest(
  LibrarySyncPlanKind.deltaReconcile,
  grant: SyncNetworkGrant.boundedMeteredDiscovery,
  networkType: NetworkType.cellular,
);

String _testIndexesFingerprint(Iterable<String> artistIds) {
  final normalized = artistIds.toList(growable: false)..sort();
  return sha1.convert(utf8.encode(normalized.join('\n'))).toString();
}

class _PlaylistRaceApi extends FakeLibrarySyncApi {
  Future<void> Function()? duringFetch;
  @override
  Future<List<Playlist>> getPlaylists() async {
    await duringFetch?.call();
    return playlists;
  }
}

class _BatchTrackingLibrarySyncApi extends FakeLibrarySyncApi {
  final batchSizes = <int>[];
  int _active = 0;
  bool retryFirstAlbum = false;

  @override
  Future<Album> getAlbum(String id, {int? maxResponseBytes}) async {
    if (_active == 0) batchSizes.add(0);
    batchSizes[batchSizes.length - 1]++;
    _active++;
    try {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      if (retryFirstAlbum && id == 'album-0') {
        final scope = SyncRequestScope.current!;
        final first = scope.beginTransport('getAlbum');
        first.finish(succeeded: false);
        scope
            .beginTransport('getAlbum', retryOf: first)
            .finish(succeeded: true);
      }
      return await super.getAlbum(id, maxResponseBytes: maxResponseBytes);
    } finally {
      _active--;
    }
  }
}

class _BulkPageLibrarySyncApi extends FakeLibrarySyncApi {
  Future<void> Function()? onBulkPage;

  @override
  Future<SearchResult3> searchSongsPage({
    required String query,
    required int size,
    required int offset,
  }) async {
    if (size > 1) await onBulkPage?.call();
    return await super.searchSongsPage(
      query: query,
      size: size,
      offset: offset,
    );
  }
}

/// Navidrome's answer for an artist who only features on songs.
class _FeaturedOnlyArtistApi extends FakeLibrarySyncApi {
  @override
  Future<Artist> getArtist(String id, {int? maxResponseBytes}) async =>
      Artist(id: id, name: 'Gamma', albumCount: 0);
}

class _FailingTargetSyncApi extends FakeLibrarySyncApi {
  new(this.error);
  final Object error;
  @override
  Future<Album> getAlbum(String id, {int? maxResponseBytes}) async =>
      Error.throwWithStackTrace(error, StackTrace.current);
  @override
  Future<Artist> getArtist(String id, {int? maxResponseBytes}) async =>
      Error.throwWithStackTrace(error, StackTrace.current);
  @override
  Future<Playlist> getPlaylist(String id, {int? maxResponseBytes}) async =>
      Error.throwWithStackTrace(error, StackTrace.current);
  @override
  Future<StarredContent> getStarredContent() async =>
      Error.throwWithStackTrace(error, StackTrace.current);
  @override
  Future<List<Playlist>> getPlaylists() async =>
      Error.throwWithStackTrace(error, StackTrace.current);
  @override
  Future<Indexes> getIndexes({
    DateTime? ifModifiedSince,
    bool disableRetry = false,
  }) async => Error.throwWithStackTrace(error, StackTrace.current);
}

/// Fails execution-lease heartbeats or releases with a configurable SQLite
/// error (SQLITE_BUSY by default), the error a writer lock held past the busy
/// handler produces.
class _LeaseLockTimeouts extends QueryInterceptor {
  bool heartbeat = false;
  bool release = false;
  int resultCode = 5;
  int heartbeatFailures = 0;
  int releaseFailures = 0;

  Never _fail() => throw SqliteException(
    extendedResultCode: resultCode,
    message: resultCode == 5 ? 'database is locked' : 'SQL logic error',
  );

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (heartbeat && statement.contains('SET heartbeat_at')) {
      heartbeatFailures++;
      _fail();
    }
    return executor.runUpdate(statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (release &&
        statement.contains('DELETE FROM "library_sync_execution_lease"')) {
      releaseFailures++;
      _fail();
    }
    return executor.runDelete(statement, args);
  }
}

/// Fails catalog writes with SQLITE_BUSY (or another code), the error a writer
/// lock held past the busy handler produces.
class _CatalogWriteTimeouts extends QueryInterceptor {
  new({this.resultCode = 5, this.table = 'artists'});

  final int resultCode;
  final String table;
  int failures = 0;

  void _maybeFail(String statement) {
    if (!statement.contains(table)) return;
    failures++;
    throw SqliteException(
      extendedResultCode: resultCode,
      message: resultCode == 5 ? 'database is locked' : 'SQL logic error',
    );
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (statement.startsWith('INSERT')) _maybeFail(statement);
    return executor.runInsert(statement, args);
  }

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    for (final statement in statements.statements) {
      if (statement.startsWith('INSERT')) _maybeFail(statement);
    }
    return executor.runBatched(statements);
  }
}

void main() {
  group('DriftLibrarySyncEngine', () {
    late NavisDatabase database;
    late ServerConfigRepository serverConfigRepository;
    late FakeSyncCredentialStore credentials;
    late FakeLibrarySyncApi api;
    late DriftLibrarySyncEngine engine;

    Future<void> saveSession({
      DateTime? lastSynced,
      DateTime? lastFullSyncedAt,
      String? capabilitiesJson,
    }) {
      return serverConfigRepository.save(
        ServerConfigModel(
          url: 'https://example.com',
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
          capabilitiesJson: capabilitiesJson,
          lastSynced: lastSynced,
          lastFullSyncedAt: lastFullSyncedAt,
        ),
      );
    }

    /// A session plus one artist with nine single-song albums on one page.
    Future<void> seedNineAlbumBulkCatalog() async {
      await saveSession();
      api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
      api.fastPathPages[0] = List<Album>.generate(
        9,
        (index) => Album(
          id: 'album-${index + 1}',
          name: 'Album ${index + 1}',
          artistId: 'artist-1',
          artist: 'Artist 1',
          songCount: 1,
        ),
      );
    }

    /// A stored album whose songs still await hydration.
    AlbumsTableCompanion unhydratedAlbum(String id, String name) =>
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: id,
          name: name,
          songsHydrated: const Value(false),
        );

    /// One bulk-search page with a song for each album of that catalog.
    List<Song> nineBulkSongs() => List<Song>.generate(
      9,
      (index) => Song(
        id: 'song-${index + 1}',
        title: 'Song ${index + 1}',
        albumId: 'album-${index + 1}',
        artistId: 'artist-1',
      ),
    );

    setUp(() {
      database = NavisDatabase(
        NativeDatabase.memory(setup: registerSearchFoldFunction),
      );
      credentials = FakeSyncCredentialStore();
      serverConfigRepository = ServerConfigRepository(
        database,
        credentials: credentials,
      );
      api = FakeLibrarySyncApi();
      engine = serialDriftEngine(
        api: api,
        database: database,
        repository: serverConfigRepository,
      );
    });

    tearDown(() async {
      await database.close();
    });

    test(
      'a real mid-run takeover stops the run cleanly as leaseHeld',
      () async {
        await saveSession();
        final serverId = (await serverConfigRepository.getActiveServer())!.id!;
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.artistsCompleter = Completer<List<Artist>>();
        final coordinator = AdaptiveLibrarySyncCoordinator(
          executor: engine,
          database: database,
          serverConfigRepository: serverConfigRepository,
          networkType: NetworkType.wifi,
          staleAfter: const Duration(hours: 1),
          readHasActivePlayback: () => false,
        );
        final run = coordinator.requestSync(
          const LibrarySyncRequest(
            origin: SyncRunOrigin.settingsRepair,
            intent: SyncRunIntent.repairLibrary,
          ),
        );
        while (!api.calls.contains('getArtists')) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        // A second runner takes the lease over (its clock is past expiry).
        expect(
          await database.librarySyncDao.acquireExecutionLease(
            serverId: serverId,
            ownerToken: 'second-runner',
            ownerKind: 'foreground',
            now: DateTime.now().toUtc().add(const Duration(days: 1)),
            ttl: const Duration(days: 2),
          ),
          isTrue,
        );
        api.artistsCompleter!.complete(api.artists);
        final result = await run;

        expect(result.status, LibrarySyncStatus.deferred);
        expect(result.planReason, 'leaseHeld');
        expect(result.failureCategory, isNull);
        final history = await database.librarySyncDao.getRecentSyncRunHistory(
          serverId,
        );
        // The takeover recovered this run's attempt, so the replaced owner
        // records no outcome of its own, and never a failure.
        expect(
          history.where(
            (entry) =>
                entry.outcome == SyncRunOutcomeKind.failed ||
                entry.reason == SyncSafeReason.unknownFailure,
          ),
          isEmpty,
        );
        final state = await database.librarySyncDao.getOrCreateState(serverId);
        expect(state.failureStreak, 0);
        // The fenced run wrote nothing after the takeover.
        expect(await database.select(database.artistsTable).get(), isEmpty);
        expect(
          (await database.librarySyncDao.getExecutionLease(serverId))
              ?.ownerToken,
          'second-runner',
        );
        final ledger = await database.librarySyncDao
            .getRecentOperationLedgerEntries(serverId);
        expect(
          ledger.where((e) => e.operation == 'executionLeaseLost'),
          hasLength(1),
        );
      },
      skip: !sqliteAvailable,
    );

    for (final (code, category) in [(5, 'databaseBusy'), (1, null)]) {
      test('a write failing with SQLite code $code reports '
          '${category ?? 'a plain failure'}', () async {
        await database.close();
        final timeouts = _CatalogWriteTimeouts(resultCode: code);
        database = NavisDatabase(
          NativeDatabase.memory().interceptWith(timeouts),
        );
        serverConfigRepository = ServerConfigRepository(
          database,
          credentials: credentials,
        );
        await saveSession();
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        final localEngine = serialDriftEngine(
          api: api,
          database: database,
          repository: serverConfigRepository,
        );
        final before = DateTime.now();

        final state = await localEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(timeouts.failures, greaterThan(0));
        expect(state.status, LibrarySyncStatus.failed);
        expect(state.failureCategory, category);
        if (category == null) {
          expect(state.errorMessage, 'Metadata sync failed.');
          expect(state.nextRetryAt, isNull);
        } else {
          // Silent self-healing: no user-facing text, retry in about a minute.
          expect(state.errorMessage, isEmpty);
          expect(
            state.nextRetryAt!.difference(before).inSeconds,
            inInclusiveRange(55, 70),
          );
        }
      }, skip: !sqliteAvailable);
    }

    test(
      'a lock timeout in targeted hydration is silent and retried soon',
      () async {
        await database.close();
        final timeouts = _CatalogWriteTimeouts(table: 'playlists');
        database = NavisDatabase(
          NativeDatabase.memory().interceptWith(timeouts),
        );
        serverConfigRepository = ServerConfigRepository(
          database,
          credentials: credentials,
        );
        await saveSession();
        api.playlists = const <Playlist>[
          Playlist(id: 'playlist-1', name: 'Favorites', songCount: 2),
        ];
        final localEngine = serialDriftEngine(
          api: api,
          database: database,
          repository: serverConfigRepository,
        );

        final state = await localEngine.executeSyncPlan(
          syncPlanForTest(
            LibrarySyncPlanKind.targetedHydration,
            target: const LibrarySyncTarget.playlistHeaders(),
          ),
        );

        expect(timeouts.failures, greaterThan(0));
        expect(state.status, LibrarySyncStatus.failed);
        expect(state.failureCategory, 'databaseBusy');
        expect(state.errorMessage, isEmpty);
        expect(state.isSilentFailure, isTrue);
        expect(state.nextRetryAt, isNotNull);
      },
      skip: !sqliteAvailable,
    );

    for (final (release, resultCode) in [(false, 5), (true, 5), (false, 1)]) {
      final lockTimeout = resultCode == 5;
      final kind = release ? 'release' : 'heartbeat';
      final outcome = lockTimeout
          ? 'that times out on the writer lock neither cancels nor fails the run'
          : 'that fails with a non-lock error cancels the run';
      test('a lease $kind $outcome', () async {
        await database.close();
        // The release is armed only once the run holds its lease: the
        // recovery lease taken before it is released too, and a lease left
        // behind would defer the run.
        final timeouts = _LeaseLockTimeouts()
          ..heartbeat = !release
          ..resultCode = resultCode;
        database = NavisDatabase(
          NativeDatabase.memory().interceptWith(timeouts),
        );
        serverConfigRepository = ServerConfigRepository(
          database,
          credentials: credentials,
        );
        await saveSession();
        final serverId = (await serverConfigRepository.getActiveServer())!.id!;
        api.artistsCompleter = Completer<List<Artist>>();
        final coordinator = AdaptiveLibrarySyncCoordinator(
          executor: serialDriftEngine(
            api: api,
            database: database,
            repository: serverConfigRepository,
          ),
          database: database,
          serverConfigRepository: serverConfigRepository,
          networkType: NetworkType.wifi,
          staleAfter: const Duration(hours: 1),
          readHasActivePlayback: () => false,
          executionLeaseTtl: const Duration(seconds: 30),
          executionLeaseHeartbeatInterval: const Duration(milliseconds: 50),
        );
        final run = coordinator.requestSync(
          const LibrarySyncRequest(
            origin: SyncRunOrigin.settingsRepair,
            intent: SyncRunIntent.repairLibrary,
          ),
        );
        while (!api.calls.contains('getArtists')) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        timeouts.release = release;
        if (release) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        } else {
          // Wait on the observed failure, not a fixed delay: the heartbeat
          // interval and the scheduler can both lag on a loaded host.
          final deadline = DateTime.now().add(const Duration(seconds: 5));
          while (timeouts.heartbeatFailures == 0 &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
        }
        api.artistsCompleter!.complete(api.artists);
        final result = await run;

        if (lockTimeout) {
          expect(timeouts.heartbeatFailures > 0, !release);
          expect(
            result.status,
            anyOf(LibrarySyncStatus.succeeded, LibrarySyncStatus.partial),
          );
          expect(result.failureCategory, isNull);
          expect(timeouts.releaseFailures > 0, release);
          if (release) {
            // The swallowed release failure leaves the lease row behind
            // until its TTL; this only asserts that it survived the run.
            // TTL takeover is covered by 'a real mid-run takeover stops the
            // run cleanly as leaseHeld'.
            expect(
              await database.librarySyncDao.getExecutionLease(serverId),
              isNotNull,
            );
          }
        } else {
          expect(result.status, LibrarySyncStatus.cancelled);
          expect(timeouts.heartbeatFailures, greaterThan(0));
        }
      }, skip: !sqliteAvailable);
    }

    for (final (name, playing, manual, expected) in [
      ('paused automatic', false, false, LibrarySyncStatus.succeeded),
      ('playing automatic', true, false, LibrarySyncStatus.deferred),
      ('playing manual', true, true, LibrarySyncStatus.succeeded),
    ]) {
      test('engine uses admitted playback policy: $name', () async {
        await saveSession(lastSynced: DateTime.utc(2026, 8, 1));
        final playbackEngine = DriftLibrarySyncEngine(
          api: api,
          database: database,
          serverConfigRepository: serverConfigRepository,
          networkType: NetworkType.wifi,
          readActiveSongId: () => 'current-song',
        );
        final coordinator = AdaptiveLibrarySyncCoordinator(
          executor: playbackEngine,
          database: database,
          serverConfigRepository: serverConfigRepository,
          networkType: NetworkType.wifi,
          staleAfter: const Duration(hours: 1),
          readHasActivePlayback: () => playing,
          now: () => DateTime.utc(2026, 8, 4),
        );

        final result = manual
            ? await coordinator.requestSync(
                const LibrarySyncRequest.checkForUpdates(),
              )
            : await coordinator.requestSync(
                const LibrarySyncRequest.automatic(),
              );

        expect(result.status, expected);
        expect(api.calls, playing && !manual ? isEmpty : isNotEmpty);
      }, skip: !sqliteAvailable);
    }

    for (final utc in [false, true]) {
      test('hydration maps every album and song field (UTC: $utc)', () async {
        await saveSession();
        final created = utc
            ? DateTime.utc(2025, 2, 3, 4, 5, 6)
            : DateTime(2025, 2, 3, 4, 5, 6);
        final starred = created.add(const Duration(days: 1));
        final song = Song(
          id: 'ext-song',
          title: 'Track',
          albumId: 'ext-album',
          album: 'Release',
          artistId: 'artist-1',
          artist: 'Artist',
          track: 7,
          discNumber: 2,
          year: 2025,
          duration: 321,
          bitRate: 320,
          sampleRate: 96000,
          contentType: 'audio/flac',
          suffix: 'flac',
          size: 123456,
          coverArt: 'song-cover',
          starred: starred,
          musicBrainzId: 'recording',
          userRating: 4,
          playCount: 12,
          created: created,
          isExternal: false,
          replayGain: const ReplayGain(
            trackGain: -4.5,
            albumGain: -3,
            trackPeak: 0.92,
            albumPeak: 0.95,
          ),
        );
        final album = Album(
          id: 'ext-album',
          name: 'Release',
          artistId: 'artist-1',
          artist: 'Artist',
          artists: const [
            ArtistRef(id: 'artist-1', name: 'Artist'),
            ArtistRef(id: 'artist-2', name: 'Guest'),
          ],
          songCount: 1,
          duration: 321,
          year: 2025,
          coverArt: 'album-cover',
          starred: starred,
          userRating: 5,
          playCount: 13,
          created: created,
          musicBrainzId: 'release',
          isExternal: false,
          songs: [song],
        );
        api.albumDetails[album.id] = album;
        final result = await engine.hydrateAlbum(album.id);
        expect(result.status, LibrarySyncStatus.succeeded);
        final storedAlbum = (await database.libraryDao.getAlbumById(album.id))!;
        final storedSong = (await database.libraryDao.getSongById(song.id))!;
        expect(
          [
            storedAlbum.id,
            storedAlbum.name,
            storedAlbum.artistId,
            storedAlbum.artistName,
            storedAlbum.artists,
            storedAlbum.songCount,
            storedAlbum.duration,
            storedAlbum.year,
            storedAlbum.coverArt,
            storedAlbum.starred,
            storedAlbum.userRating,
            storedAlbum.playCount,
            storedAlbum.serverCreatedAt,
            storedAlbum.releaseMbid,
            storedAlbum.isExternal,
            storedAlbum.songsHydrated,
          ],
          [
            album.id,
            album.name,
            album.artistId,
            album.artist,
            album.artists,
            album.songCount,
            album.duration,
            album.year,
            album.coverArt,
            starred.toLocal(),
            album.userRating,
            album.playCount,
            created.toLocal(),
            album.musicBrainzId,
            false,
            true,
          ],
        );
        expect(
          [
            storedSong.id,
            storedSong.title,
            storedSong.albumId,
            storedSong.artistId,
            storedSong.artistName,
            storedSong.albumName,
            storedSong.track,
            storedSong.discNumber,
            storedSong.duration,
            storedSong.bitRate,
            storedSong.sampleRate,
            storedSong.contentType,
            storedSong.suffix,
            storedSong.size,
            storedSong.coverArt,
            storedSong.starred,
            storedSong.recordingMbid,
            storedSong.userRating,
            storedSong.playCount,
            storedSong.createdAt,
            storedSong.isExternal,
            storedSong.replayGainTrackGain,
            storedSong.replayGainAlbumGain,
            storedSong.replayGainTrackPeak,
            storedSong.replayGainAlbumPeak,
          ],
          [
            song.id,
            song.title,
            song.albumId,
            song.artistId,
            song.artist,
            song.album,
            song.track,
            song.discNumber,
            song.duration,
            song.bitRate,
            song.sampleRate,
            song.contentType,
            song.suffix,
            song.size,
            song.coverArt,
            starred.toLocal(),
            song.musicBrainzId,
            song.userRating,
            song.playCount,
            created.toLocal(),
            false,
            -4.5,
            -3.0,
            0.92,
            0.95,
          ],
        );
      }, skip: !sqliteAvailable);
    }

    for (final invalid in <String, Album>{
      'partial count': const Album(
        id: 'a',
        name: 'A',
        songCount: 2,
        songs: [Song(id: 's1', title: 'One', albumId: 'a')],
      ),
      'duplicate identity': const Album(
        id: 'a',
        name: 'A',
        songCount: 2,
        songs: [
          Song(id: 's1', title: 'One'),
          Song(id: 's1', title: 'One'),
        ],
      ),
      'wrong parent': const Album(
        id: 'a',
        name: 'A',
        songCount: 1,
        songs: [Song(id: 's1', title: 'One', albumId: 'other')],
      ),
      'wrong album': const Album(
        id: 'other',
        name: 'A',
        songCount: 1,
        songs: [Song(id: 's1', title: 'One')],
      ),
    }.entries) {
      test('target preserves committed tracks on ${invalid.key}', () async {
        await saveSession();
        await database.libraryDao.upsertAlbums([
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'a',
            name: 'A',
            songCount: const Value(2),
          ),
        ]);
        await database.libraryDao.upsertSongs([
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 's1',
            title: 'One',
            albumId: const Value('a'),
          ),
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 's2',
            title: 'Two',
            albumId: const Value('a'),
          ),
        ]);
        api.albumDetails['a'] = invalid.value;
        final result = await engine.hydrateAlbum('a');
        expect(result.status, LibrarySyncStatus.partial);
        expect(result.pendingHydrationCount, 1);
        expect(await database.libraryDao.getSongById('s2'), isNotNull);
        expect((await database.libraryDao.getAlbumById('a'))!.songCount, 2);
      });
    }

    test(
      'target retains a successful local like newer than its response',
      () async {
        await saveSession();
        await database.libraryDao.upsertAlbums([
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'a',
            name: 'A',
          ),
        ]);
        await database.libraryDao.upsertSongs([
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 's1',
            title: 'One',
            albumId: const Value('a'),
          ),
        ]);
        api.albumCompleter = Completer<Album>();
        final run = engine.hydrateAlbum('a');
        while (api.currentAlbumRequests == 0) {
          await Future<void>.delayed(Duration.zero);
        }
        await database.libraryDao.setEntityStarred(
          'song',
          's1',
          DateTime.now(),
        );
        api.albumCompleter!.complete(
          const Album(
            id: 'a',
            name: 'A',
            songCount: 1,
            songs: [Song(id: 's1', title: 'One', albumId: 'a')],
          ),
        );
        expect((await run).status, LibrarySyncStatus.succeeded);
        expect(await database.libraryDao.getSongStarred('s1'), isNotNull);
      },
    );

    test(
      'starred snapshot materializes unseen external references only',
      () async {
        await saveSession(lastSynced: DateTime.now());
        final starredAt = DateTime.utc(2026);
        api.starredContent = StarredContent(
          artists: [
            Artist(
              id: 'remote-artist',
              name: 'Remote',
              isExternal: true,
              starred: starredAt,
            ),
          ],
          albums: [
            Album(
              id: 'remote-album',
              name: 'Remote',
              artistId: 'remote-artist',
              isExternal: true,
              starred: starredAt,
            ),
          ],
          songs: [
            Song(
              id: 'remote-song',
              title: 'Remote',
              artistId: 'remote-artist',
              albumId: 'remote-album',
              isExternal: true,
              starred: starredAt,
            ),
          ],
        );
        expect(
          (await engine.syncStarredContent()).status,
          LibrarySyncStatus.succeeded,
        );
        expect(
          await database.libraryDao.getStarredIds('song', serverId: 1),
          contains('remote-song'),
        );
        expect(
          await database.libraryDao.getStarredIds('album', serverId: 1),
          contains('remote-album'),
        );
        expect(
          await database.libraryDao.getStarredIds('artist', serverId: 1),
          contains('remote-artist'),
        );
        expect(
          (await database.libraryDao.getSongById('remote-song'))!.isExternal,
          isTrue,
        );
        expect(
          (await database.libraryDao.getSongById('remote-song'))!.isProvisional,
          isTrue,
        );
        expect(await database.libraryDao.watchAllAlbums().first, isEmpty);
        expect(
          await database.libraryDao.getSongsSorted(SongSortOrder.newest),
          isEmpty,
        );
      },
    );

    test('partial starred snapshot preserves richer known metadata', () async {
      await saveSession(lastSynced: DateTime.now());
      await database.libraryDao.upsertProvisionalSongs([
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'song-known',
          title: 'Rich Title',
          albumName: const Value('Rich Album'),
        ),
      ]);
      await (database.update(database.songsTable)
            ..where((t) => t.id.equals('song-known')))
          .write(const SongsTableCompanion(duration: Value(200)));
      final starredAt = DateTime.utc(2026);
      // The starred response supplies only an ID and the favorite stamp.
      api.starredContent = StarredContent(
        songs: <Song>[
          Song(id: 'song-known', title: 'song-known', starred: starredAt),
        ],
      );

      final result = await engine.syncStarredContent();

      expect(result.status, LibrarySyncStatus.succeeded);
      final song = await database.libraryDao.getSongById('song-known');
      expect(song!.starred, isNotNull);
      // The favorite is recorded but the richer known fields survive.
      expect(song.title, 'Rich Title');
      expect(song.albumName, 'Rich Album');
      expect(song.duration, 200);
    }, skip: !sqliteAvailable);

    group('liked remote copies (ext- ids)', () {
      const extId = 'ext-deezer-song-9';

      Future<void> seed({
        bool extQueued = false,
        bool unlikeLib = false,
      }) async {
        await saveSession(lastSynced: DateTime.now());
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'lib-1',
            title: 'Song',
          ),
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: extId,
            title: 'Remote',
          ),
        ]);
        await database.libraryDao.setEntityStarred(
          'song',
          extId,
          DateTime(2026),
        );
        if (extQueued) {
          await database.starSyncDao.queueStarAction(
            itemId: extId,
            itemType: 'song',
            action: 'star',
          );
        }
        if (unlikeLib) {
          await database.starSyncDao.setStarred(
            itemId: 'lib-1',
            itemType: 'song',
            liked: false,
          );
        }
        api.starredContent = const StarredContent();
      }

      /// A relink that matches the copy to `lib-1`, as the provider would.
      Future<Map<String, String>> matchToLib(Iterable<String> ids) async {
        for (final id in ids) {
          await database.songIdentityDao.remapSongIdentity(
            oldSongId: id,
            canonicalSongId: 'lib-1',
            matchReason: 'metadata',
          );
        }
        return {for (final id in ids) id: 'lib-1'};
      }

      DriftLibrarySyncEngine withRelink(
        Future<Map<String, String>> Function(Iterable<String>)? relink,
      ) => serialDriftEngine(
        api: api,
        database: database,
        repository: serverConfigRepository,
        relinkExternalCopies: relink,
      );

      test(
        'a sent like is only cleared: the server decides the library song',
        () async {
          await seed();
          var relinked = false;
          final result = await withRelink((ids) async {
            relinked = true;
            return matchToLib(ids);
          }).syncStarredContent();

          expect(result.status, LibrarySyncStatus.succeeded);
          expect(relinked, isFalse);
          expect(await database.libraryDao.getSongStarred(extId), isNull);
          expect(await database.libraryDao.getSongStarred('lib-1'), isNull);
          expect(await database.starSyncDao.getPendingActions(), isEmpty);
        },
        skip: !sqliteAvailable,
      );

      test('a pending unlike of the library song survives', () async {
        await seed(extQueued: true, unlikeLib: true);

        await withRelink(matchToLib).syncStarredContent();

        expect(await database.libraryDao.getSongStarred('lib-1'), isNull);
        final pending = await database.starSyncDao.getPendingActions();
        expect(pending.map((p) => (p.itemId, p.action)), [('lib-1', 'unstar')]);
        expect(await database.libraryDao.getSongStarred(extId), isNull);
      }, skip: !sqliteAvailable);

      test(
        'an unsent like moves to the matched library song and is queued',
        () async {
          await seed(extQueued: true);

          await withRelink(matchToLib).syncStarredContent();

          expect(await database.libraryDao.getSongStarred('lib-1'), isNotNull);
          final pending = await database.starSyncDao.getPendingActions();
          expect(pending.map((p) => (p.itemId, p.action)), [('lib-1', 'star')]);
        },
        skip: !sqliteAvailable,
      );

      test(
        'an unsent like with no match is dropped locally, nothing sent',
        () async {
          await seed(extQueued: true);

          await withRelink((_) async => const <String, String>{})
              .syncStarredContent();

          expect(await database.libraryDao.getSongStarred(extId), isNull);
          expect(await database.starSyncDao.getPendingActions(), isEmpty);
          expect(
            api.calls.where((c) => c.contains('star')),
            everyElement(contains('getStarred')),
          );
        },
        skip: !sqliteAvailable,
      );

      test('a throwing relink never fails the starred sync', () async {
        await seed(extQueued: true);

        final result = await withRelink((_) => throw StateError('boom'))
            .syncStarredContent();

        expect(result.status, LibrarySyncStatus.succeeded);
        // Unsent: kept, with its star, for the next sync.
        expect(await database.libraryDao.getSongStarred(extId), isNotNull);
        final pending = await database.starSyncDao.getPendingActions();
        expect(pending.map((p) => p.itemId), [extId]);
      }, skip: !sqliteAvailable);

      test('a throwing relink still clears a sent like', () async {
        await seed();

        final result = await withRelink((_) => throw StateError('boom'))
            .syncStarredContent();

        expect(result.status, LibrarySyncStatus.succeeded);
        expect(await database.libraryDao.getSongStarred(extId), isNull);
      }, skip: !sqliteAvailable);

      test(
        'without a relink an unsent like is kept for the next sync',
        () async {
          await seed(extQueued: true);

          await withRelink(null).syncStarredContent();

          expect(await database.libraryDao.getSongStarred(extId), isNotNull);
        },
        skip: !sqliteAvailable,
      );
    });

    test('incomplete favorites schedule targeted album hydration', () async {
      await saveSession(lastSynced: DateTime.now());
      final starredAt = DateTime.utc(2026);
      api.starredContent = StarredContent(
        songs: <Song>[
          Song(
            id: 'song-inc',
            title: 'Incomplete',
            albumId: 'album-inc',
            album: 'Inc Album',
            starred: starredAt,
          ),
        ],
      );
      api.albumDetails['album-inc'] = const Album(
        id: 'album-inc',
        name: 'Inc Album',
        songs: <Song>[
          Song(
            id: 'song-inc',
            title: 'Incomplete',
            albumId: 'album-inc',
            duration: 180,
          ),
        ],
      );

      final result = await engine.syncStarredContent();

      expect(result.status, LibrarySyncStatus.succeeded);
      // The album of an incomplete favorite was hydrated so the favorite
      // gains catalog-authoritative metadata.
      expect(api.calls, contains('getAlbum:album-inc'));
      final song = await database.libraryDao.getSongById('song-inc');
      expect(song, isNotNull);
      expect(song!.duration, 180);
    }, skip: !sqliteAvailable);

    test(
      'full sync writes metadata and songs using album-list fast path',
      () async {
        await saveSession();
        api.artists.addAll(const <Artist>[
          Artist(id: 'artist-1', name: 'Artist 1'),
          Artist(id: 'artist-2', name: 'Artist 2'),
        ]);
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artist: 'Artist 1',
            artistId: 'artist-1',
          ),
          Album(
            id: 'album-2',
            name: 'Album 2',
            artist: 'Artist 2',
            artistId: 'artist-2',
          ),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          songs: <Song>[
            Song(
              id: 'song-1',
              title: 'Song 1',
              albumId: 'album-1',
              artistId: 'artist-1',
            ),
          ],
        );
        api.albumDetails['album-2'] = const Album(
          id: 'album-2',
          name: 'Album 2',
          songs: <Song>[
            Song(
              id: 'song-2',
              title: 'Song 2',
              albumId: 'album-2',
              artistId: 'artist-2',
            ),
          ],
        );
        api.playlists = const <Playlist>[
          Playlist(id: 'playlist-1', name: 'Favorites', songCount: 2),
        ];

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        await engine.executeSyncPlan(
          syncPlanForTest(
            LibrarySyncPlanKind.targetedHydration,
            target: const LibrarySyncTarget.playlistHeaders(),
          ),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(state.mode, LibrarySyncMode.forceFull);
        expect(api.calls, contains('getAlbumListPage:0:500'));
        expect(
          api.calls.where((call) => call.startsWith('getArtist:')),
          isEmpty,
        );

        final artistRows = await database.select(database.artistsTable).get();
        final albumRows = await database.select(database.albumsTable).get();
        final songRows = await database.select(database.songsTable).get();
        final playlistRows = await database
            .select(database.playlistsTable)
            .get();
        final serverConfig = await serverConfigRepository.getActiveServer();

        expect(artistRows.length, 2);
        expect(albumRows.length, 2);
        expect(songRows.length, 2);
        expect(playlistRows.length, 1);
        expect(serverConfig?.lastSynced, isNotNull);
        expect(serverConfig?.lastFullSyncedAt, isNotNull);
        final ledger = await database.librarySyncDao
            .getRecentOperationLedgerEntries(serverConfig!.id!);
        expect(ledger, hasLength(1));
        expect(ledger.single.operation, 'catalogPromotion');
        expect(ledger.single.reason, 'validatedFullCandidate');
        expect(jsonDecode(ledger.single.detailsJson), <String, Object?>{
          'generation': 1,
          'before': <String, Object?>{'artists': 0, 'albums': 0, 'songs': 0},
          'after': <String, Object?>{'artists': 2, 'albums': 2, 'songs': 2},
          'changed': 6,
          'unchanged': 0,
          'removed': <String, Object?>{'artists': 0, 'albums': 0, 'songs': 0},
          'retained': <String, Object?>{'artists': 0, 'albums': 0, 'songs': 0},
          'retainedUnavailable': 0,
          'aliases': 0,
          'albumAliases': 0,
          'artistAliases': 0,
          'reviewEntries': 0,
        });
      },
      skip: !sqliteAvailable,
    );

    test(
      'full sync falls back to getIndexes when getArtists is unavailable',
      () async {
        await saveSession();
        api.getArtistsError = const SubsonicNotFoundException(
          message: 'getArtists is unavailable',
        );
        api.indexes = const Indexes(
          indexes: <IndexesIndex>[
            IndexesIndex(
              artists: <Artist>[Artist(id: 'artist-1', name: 'Artist 1')],
            ),
          ],
        );
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artist: 'Artist 1',
            artistId: 'artist-1',
          ),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          songs: <Song>[
            Song(
              id: 'song-1',
              title: 'Song 1',
              albumId: 'album-1',
              artistId: 'artist-1',
            ),
          ],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(api.calls, containsAll(<String>['getArtists', 'getIndexes']));
        expect(
          (await database.libraryDao.getArtistById('artist-1'))?.name,
          'Artist 1',
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'full promotion preserves created when changed album details omit it',
      () async {
        await saveSession();
        final created = DateTime.utc(2026, 8, 10);
        await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-1',
            name: 'Artist',
          ),
        ]);
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-1',
            name: 'Album',
            artistId: const Value('artist-1'),
            songCount: const Value(1),
            coverArt: const Value('old-cover'),
            songsHydrated: const Value(true),
            serverCreatedAt: Value(created),
          ),
        ]);
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'song-1',
            title: 'Song',
            albumId: const Value('album-1'),
            artistId: const Value('artist-1'),
          ),
        ]);
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist'));
        // Both the album-list and detail payload intentionally omit `created`.
        // The cover-art change forces the candidate through promotion.
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album',
            artistId: 'artist-1',
            artist: 'Artist',
            songCount: 1,
            coverArt: 'new-cover',
          ),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album',
          artistId: 'artist-1',
          artist: 'Artist',
          songCount: 1,
          coverArt: 'new-cover',
          songs: <Song>[
            Song(
              id: 'song-1',
              title: 'Song',
              albumId: 'album-1',
              artistId: 'artist-1',
            ),
          ],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        final album = await database.libraryDao.getAlbumById('album-1');
        expect(album?.coverArt, 'new-cover');
        expect(album?.serverCreatedAt?.toUtc(), created);
      },
      skip: !sqliteAvailable,
    );

    test(
      'full sync derives artists from album pages when artist endpoints fail',
      () async {
        await saveSession();
        api.getArtistsError = const SubsonicNotFoundException(
          message: 'getArtists is unavailable',
        );
        api.throwOnIndexes = const SubsonicNotFoundException(
          message: 'getIndexes is unavailable',
        );
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artist: 'Artist 1',
            artistId: 'artist-1',
          ),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          songs: <Song>[
            Song(
              id: 'song-1',
              title: 'Song 1',
              albumId: 'album-1',
              artistId: 'artist-1',
            ),
          ],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(
          (await database.libraryDao.getArtistById('artist-1'))?.name,
          'Artist 1',
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'full sync keeps the committed catalog visible until one promotion',
      () async {
        await saveSession();
        await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-1',
            name: 'Old Artist',
          ),
        ]);
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-1',
            name: 'Old Album',
            artistId: const Value('artist-1'),
            songsHydrated: const Value(true),
          ),
        ]);
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'song-1',
            title: 'Old Song',
            albumId: const Value('album-1'),
            artistId: const Value('artist-1'),
          ),
        ]);
        api.artists.add(const Artist(id: 'artist-1', name: 'New Artist'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'New Album',
            artistId: 'artist-1',
            songCount: 1,
          ),
        ];
        api.albumCompleter = Completer<Album>();
        api.throwOnStarred = const SubsonicNotFoundException(
          message: 'unsupported',
        );

        final emissions = <List<String>>[];
        final firstEmission = Completer<void>();
        final subscription = database.libraryDao.watchAllAlbums().listen((
          albums,
        ) {
          emissions.add(albums.map((album) => album.name).toList());
          if (!firstEmission.isCompleted) {
            firstEmission.complete();
          }
        });
        addTearDown(subscription.cancel);
        await firstEmission.future;

        final sync = engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        while (!api.calls.contains('getAlbum:album-1')) {
          await Future<void>.delayed(Duration.zero);
        }

        expect(
          (await database.libraryDao.getAlbumById('album-1'))?.name,
          'Old Album',
        );
        expect(emissions, <List<String>>[
          <String>['Old Album'],
        ]);
        expect(
          (await database.librarySyncCandidateDao.getAlbums(
            serverId: 1,
            generation: 1,
          )).single.name,
          'New Album',
        );
        await database.libraryDao.setEntityStarred(
          'song',
          'song-1',
          DateTime.utc(2026, 8, 4, 12),
        );

        api.albumCompleter!.complete(
          const Album(
            id: 'album-1',
            name: 'New Album',
            artistId: 'artist-1',
            songCount: 1,
            songs: <Song>[
              Song(
                id: 'song-1',
                title: 'Song 1',
                albumId: 'album-1',
                artistId: 'artist-1',
              ),
            ],
          ),
        );
        final result = await sync;
        await Future<void>.delayed(Duration.zero);

        expect(result.status, LibrarySyncStatus.succeeded);
        expect(
          (await database.libraryDao.getAlbumById('album-1'))?.name,
          'New Album',
        );
        expect(
          (await database.libraryDao.getSongById('song-1'))?.starred,
          isNotNull,
        );
        expect(emissions.last, <String>['New Album']);
        expect(emissions, hasLength(2));
      },
      skip: !sqliteAvailable,
    );

    test('full catalog candidates exclude injected external entries', () async {
      await saveSession();
      api.artists.addAll(const <Artist>[
        Artist(id: 'artist-1', name: 'Server Artist', albumCount: 1),
        Artist(
          id: 'ext-deezer-artist-1',
          name: 'Remote Artist',
          albumCount: 1,
          isExternal: true,
        ),
      ]);
      api.fastPathPages[0] = const <Album>[
        Album(id: 'album-1', name: 'Server Album', artistId: 'artist-1'),
        Album(
          id: 'provider-album-1',
          name: 'Remote Album',
          artistId: 'ext-deezer-artist-1',
          isExternal: true,
        ),
      ];
      api.albumDetails['album-1'] = const Album(
        id: 'album-1',
        name: 'Server Album',
        artistId: 'artist-1',
        songs: <Song>[
          Song(id: 'song-1', title: 'Server Song', albumId: 'album-1'),
          Song(
            id: 'provider-song-1',
            title: 'Injected Song',
            albumId: 'album-1',
            isExternal: true,
          ),
        ],
      );

      final state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(await database.libraryDao.getArtistById('artist-1'), isNotNull);
      expect(await database.libraryDao.getAlbumById('album-1'), isNotNull);
      expect(await database.libraryDao.getSongById('song-1'), isNotNull);
      expect(
        await database.libraryDao.getArtistById('ext-deezer-artist-1'),
        isNull,
      );
      expect(
        await database.libraryDao.getAlbumById('provider-album-1'),
        isNull,
      );
      expect(await database.libraryDao.getSongById('provider-song-1'), isNull);
    }, skip: !sqliteAvailable);

    test('targeted liked sync confirms server absence twice without overwriting pending local actions', () async {
      await saveSession(lastSynced: DateTime.now());
      final localStarredAt = DateTime(2026, 2, 1);
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'server-liked',
          title: 'Server liked',
        ),
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'pending-local',
          title: 'Pending local',
          starred: Value(localStarredAt),
        ),
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'server-unliked',
          title: 'Server unliked',
          starred: Value(DateTime(2026, 1, 1)),
        ),
      ]);
      await database.starSyncDao.queueStarAction(
        itemId: 'pending-local',
        itemType: 'song',
        action: 'star',
      );
      // No stored album: the song itself answers that it is not liked.
      api.songDetails['server-unliked'] = const Song(
        id: 'server-unliked',
        title: 'Server unliked',
      );
      final remoteStarredAt = DateTime(2026, 3, 1);
      api.starredContent = StarredContent(
        songs: <Song>[
          Song(
            id: 'server-liked',
            title: 'Server liked',
            starred: remoteStarredAt,
          ),
        ],
      );

      final state = await engine.syncStarredContent();

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(state.starredSynchronized, isTrue);
      expect(
        await database.libraryDao.getSongStarred('server-liked'),
        remoteStarredAt,
      );
      expect(
        await database.libraryDao.getSongStarred('pending-local'),
        localStarredAt,
      );
      expect(
        await database.libraryDao.getSongStarred('server-unliked'),
        DateTime(2026, 1, 1),
      );

      await engine.syncStarredContent();

      expect(
        await database.libraryDao.getSongStarred('server-unliked'),
        isNull,
      );
      final serverId = (await serverConfigRepository.getActiveServer())!.id!;
      final ledger = await database.librarySyncDao
          .getRecentOperationLedgerEntries(serverId);
      expect(ledger, hasLength(1));
      expect(ledger.single.operation, 'starredReconciliation');
      expect(ledger.single.reason, 'confirmedSecondAbsence');
      expect(jsonDecode(ledger.single.detailsJson), <String, Object?>{
        'before': <String, Object?>{'artists': 0, 'albums': 0, 'songs': 3},
        'after': <String, Object?>{'artists': 0, 'albums': 0, 'songs': 2},
        'removed': <String, Object?>{'artists': 0, 'albums': 0, 'songs': 1},
      });
    }, skip: !sqliteAvailable);

    test(
      'a liked song retained as unavailable keeps starred across 3 full syncs',
      () async {
        await saveSession(lastSynced: DateTime.now());
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'gone-liked',
            title: 'Gone liked',
            starred: Value(DateTime(2026, 1, 1)),
          ),
        ]);
        await database.customStatement(
          "UPDATE songs SET server_deleted_at = 1769904000 WHERE id = 'gone-liked'",
        );
        api.starredContent = const StarredContent();
        for (var i = 0; i < 3; i++) {
          await engine.syncStarredContent();
        }
        expect(
          await database.libraryDao.getSongStarred('gone-liked'),
          DateTime(2026, 1, 1),
        );
      },
      skip: !sqliteAvailable,
    );

    test('a liked unavailable song with a pending star_sync_queue row keeps starred across 3 syncs', () async {
      await saveSession(lastSynced: DateTime.now());
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'gone-liked',
          title: 'Gone liked',
          starred: Value(DateTime(2026, 1, 1)),
        ),
      ]);
      await database.customStatement(
        "UPDATE songs SET server_deleted_at = 1769904000 WHERE id = 'gone-liked'",
      );
      await database.starSyncDao.queueStarAction(
        itemId: 'gone-liked',
        itemType: 'song',
        action: 'star',
      );
      api.starredContent = const StarredContent();
      for (var i = 0; i < 3; i++) {
        await engine.syncStarredContent();
      }
      expect(
        await database.libraryDao.getSongStarred('gone-liked'),
        DateTime(2026, 1, 1),
      );
    }, skip: !sqliteAvailable);

    test('a like on a song that left and came back survives: absence needs two fresh observations', () async {
      await saveSession(lastSynced: DateTime.now());
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'flaky',
          title: 'Flaky',
          starred: Value(DateTime(2026, 1, 1)),
        ),
      ]);
      api.starredContent = const StarredContent();
      // Live and not listed as starred: one absence recorded.
      await engine.syncStarredContent();
      await database.customStatement(
        "UPDATE songs SET server_deleted_at = 1769904000 WHERE id = 'flaky'",
      );
      await engine.syncStarredContent();
      await database.customStatement(
        "UPDATE songs SET server_deleted_at = NULL WHERE id = 'flaky'",
      );
      // Back with the same id: this is the first absence again, not the second.
      await engine.syncStarredContent();
      expect(
        await database.libraryDao.getSongStarred('flaky'),
        DateTime(2026, 1, 1),
      );
    }, skip: !sqliteAvailable);

    test(
      'a retained song relinked by the late identity pass is never listed',
      () async {
        await saveSession();
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-old',
            name: 'Album',
            artistId: 'artist-1',
            artist: 'Artist',
            songCount: 3,
          ),
        ];
        api.albumDetails['album-old'] = const Album(
          id: 'album-old',
          name: 'Album',
          artistId: 'artist-1',
          songCount: 3,
          songs: <Song>[
            Song(
              id: 'song-old',
              title: 'Track',
              albumId: 'album-old',
              artistId: 'artist-1',
              musicBrainzId: 'rec-1',
            ),
            Song(
              id: 'song-kept',
              title: 'Kept',
              albumId: 'album-old',
              artistId: 'artist-1',
            ),
            Song(
              id: 'song-playlisted',
              title: 'Playlisted',
              albumId: 'album-old',
              artistId: 'artist-1',
            ),
          ],
        );
        await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        await database.customStatement(
          'UPDATE songs SET starred = 1767225600 '
          "WHERE id IN ('song-old', 'song-kept')",
        );
        // A playlist owned by the promoted server's user (case differs).
        await database.playlistDao.upsertPlaylists([
          PlaylistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'pl',
            name: 'Mine',
            owner: const Value('ALICE'),
          ),
        ]);
        await database.playlistDao.replacePlaylistSongs('pl', [
          PlaylistSongsTableCompanion.insert(
            playlistId: 'pl',
            songId: 'song-playlisted',
            sortOrder: 0,
          ),
        ]);
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-new',
            name: 'Album',
            artistId: 'artist-1',
            artist: 'Artist',
            songCount: 1,
          ),
        ];
        api.albumDetails['album-new'] = const Album(
          id: 'album-new',
          name: 'Album',
          artistId: 'artist-1',
          songCount: 1,
          songs: <Song>[
            Song(
              id: 'song-new',
              title: 'Track',
              albumId: 'album-new',
              artistId: 'artist-1',
              musicBrainzId: 'rec-1',
            ),
          ],
        );

        await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        final result = await engine.executeSyncPlan(
          await repairPlanAfterDialog(database),
        );

        expect(result.status, LibrarySyncStatus.succeeded);
        expect(await database.libraryDao.getSongById('song-old'), isNull);
        expect(await database.libraryDao.getSongById('song-new'), isNotNull);
        // The unrelated liked song stays retained and listed; the relinked one
        // never appears.
        expect(
          (await pendingRecoveryReviews(
            database,
            1,
          )).where((r) => r.entityType == 'song').map((r) => r.oldId),
          <String>['song-kept', 'song-playlisted'],
        );
      },
      skip: !sqliteAvailable,
    );

    test('playlist headers store readonly and preserve local rows without fetching them', () async {
      await saveSession(lastSynced: DateTime.now());
      final serverId = (await serverConfigRepository.getActiveServer())!.id!;
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'song',
          title: 'Song',
        ),
      ]);
      await database.playlistDao.upsertPlaylists([
        PlaylistsTableCompanion.insert(
          id: 'local:p',
          name: 'Device',
          isLocal: const Value(true),
        ),
      ]);
      await database.playlistDao.replacePlaylistSongs('local:p', [
        PlaylistSongsTableCompanion.insert(
          playlistId: 'local:p',
          songId: 'song',
          sortOrder: 0,
        ),
      ]);
      for (final readOnly in <bool?>[true, false, null]) {
        api.playlists = [
          Playlist(
            id: 'server',
            name: 'Server',
            songCount: 0,
            readOnly: readOnly,
          ),
        ];
        expect(
          (await engine.syncPlaylistHeaders()).status,
          LibrarySyncStatus.succeeded,
        );
        expect(
          (await database.playlistDao.watchPlaylistById('server').first)!
              .readOnly,
          readOnly,
        );
      }
      api.playlists = [];
      expect(
        (await engine.syncPlaylistHeaders()).status,
        LibrarySyncStatus.succeeded,
      );
      expect(
        (await database.playlistDao.watchPlaylistById('local:p').first)!
            .isLocal,
        isTrue,
      );
      expect(
        (await database.playlistDao.watchPlaylistSongs('local:p').first).map(
          (s) => s.id,
        ),
        ['song'],
      );
      expect(
        await database.librarySyncDao.getWork(
          serverId: serverId,
          kind: LibrarySyncPlanKind.targetedHydration.name,
          entityId: librarySyncTargetWorkKey(
            const LibrarySyncTarget.playlist('local:p'),
          ),
        ),
        isNull,
      );
      expect(
        api.calls.where((call) => call.startsWith('getPlaylist:')),
        isEmpty,
      );
    }, skip: !sqliteAvailable);

    test(
      'playlist hydration stores readonly including cleared values',
      () async {
        await saveSession(lastSynced: DateTime.now());
        for (final readOnly in <bool?>[true, false, null]) {
          api.playlistDetails['server'] = Playlist(
            id: 'server',
            name: 'Server',
            songCount: 0,
            readOnly: readOnly,
          );
          expect(
            (await engine.hydratePlaylist('server')).status,
            LibrarySyncStatus.succeeded,
          );
          expect(
            (await database.playlistDao.watchPlaylistById('server').first)!
                .readOnly,
            readOnly,
          );
        }
      },
      skip: !sqliteAvailable,
    );

    test(
      'stale playlist fetch preserves server rows written during fetch',
      () async {
        final raceApi = _PlaylistRaceApi()
          ..playlists = const [Playlist(id: 'updated', name: 'Stale')];
        await database.playlistDao.upsertPlaylists([
          PlaylistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'updated',
            name: 'Before',
          ),
          PlaylistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'deleted',
            name: 'Old',
          ),
        ]);
        await database.libraryDao.upsertSongs([
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'song',
            title: 'Song',
          ),
        ]);
        final device = await database.playlistDao.createLocalPlaylist(
          'Device',
          ['song'],
        );
        raceApi.duringFetch = () async {
          await database.playlistDao.upsertPlaylists([
            PlaylistsTableCompanion.insert(
              serverId: const Value(1),
              id: 'inserted',
              name: 'New',
            ),
            PlaylistsTableCompanion.insert(
              serverId: const Value(1),
              id: 'updated',
              name: 'After',
            ),
          ]);
          await database.playlistDao.replacePlaylistSongs('inserted', [
            PlaylistSongsTableCompanion.insert(
              playlistId: 'inserted',
              songId: 'song',
              sortOrder: 0,
            ),
          ]);
        };
        final raceEngine = DriftLibrarySyncEngine(
          api: raceApi,
          database: database,
          serverConfigRepository: serverConfigRepository,
        );
        await raceEngine.syncPlaylistHeaders();
        expect(
          await database.playlistDao.watchPlaylistById('inserted').first,
          isNotNull,
        );
        expect(
          (await database.playlistDao.watchPlaylistById('updated').first)?.name,
          'After',
        );
        expect(
          await database.playlistDao.watchPlaylistById('deleted').first,
          isNull,
        );
        expect(
          (await database.playlistDao.watchPlaylistSongs('inserted').first).map(
            (s) => s.id,
          ),
          ['song'],
        );
        expect(
          await database.playlistDao.watchPlaylistById(device).first,
          isNotNull,
        );
      },
    );

    test('playlist headers preserve membership and queue unversioned or changed content', () async {
      await saveSession(lastSynced: DateTime.now());
      final serverId = (await serverConfigRepository.getActiveServer())!.id!;
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'song-1',
          title: 'Song 1',
        ),
      ]);
      await database.playlistDao.upsertPlaylists(<PlaylistsTableCompanion>[
        PlaylistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'stable',
          name: 'Stable',
          songCount: const Value(1),
        ),
        PlaylistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'changed',
          name: 'Changed',
          songCount: const Value(1),
        ),
        PlaylistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'deleted',
          name: 'Deleted',
          songCount: const Value(1),
        ),
      ]);
      for (final playlistId in <String>['stable', 'changed', 'deleted']) {
        await database.playlistDao.replacePlaylistSongs(
          playlistId,
          <PlaylistSongsTableCompanion>[
            PlaylistSongsTableCompanion.insert(
              playlistId: playlistId,
              songId: 'song-1',
              sortOrder: 0,
            ),
          ],
        );
      }
      api.playlists = const <Playlist>[
        Playlist(id: 'stable', name: 'Stable', songCount: 1),
        Playlist(id: 'changed', name: 'Changed', songCount: 2),
        Playlist(id: 'new-empty', name: 'New empty', songCount: 0),
      ];

      final state = await engine.syncPlaylistHeaders();

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(state.playlistHeadersSynchronized, isTrue);
      expect(
        await database.playlistDao.watchPlaylistSongs('stable').first,
        hasLength(1),
      );
      expect(
        await database.playlistDao.watchPlaylistById('deleted').first,
        isNull,
      );
      expect(
        await database.librarySyncDao.getWork(
          serverId: serverId,
          kind: LibrarySyncPlanKind.targetedHydration.name,
          entityId: librarySyncTargetWorkKey(
            const LibrarySyncTarget.playlist('changed'),
          ),
        ),
        isNotNull,
      );
      expect(
        await database.librarySyncDao.getWork(
          serverId: serverId,
          kind: LibrarySyncPlanKind.targetedHydration.name,
          entityId: librarySyncTargetWorkKey(
            const LibrarySyncTarget.playlist('stable'),
          ),
        ),
        isNotNull,
      );
      expect(
        await database.librarySyncDao.getWork(
          serverId: serverId,
          kind: LibrarySyncPlanKind.targetedHydration.name,
          entityId: librarySyncTargetWorkKey(
            const LibrarySyncTarget.playlist('new-empty'),
          ),
        ),
        isNull,
      );
    }, skip: !sqliteAvailable);

    test('targeted album hydration uses one request and auto-merges a cached remote identity', () async {
      await saveSession(lastSynced: DateTime.now());
      await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
        ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-1',
          name: 'Artist 1',
        ),
      ]);
      await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-1',
          name: 'Album 1',
          artistId: const Value('artist-1'),
          songsHydrated: const Value(false),
        ),
      ]);
      await database.libraryDao.upsertProvisionalSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'remote-song',
          title: 'Track',
          albumId: const Value('album-1'),
          artistId: const Value('artist-1'),
          recordingMbid: const Value('recording-mbid'),
        ),
      ]);
      api.albumDetails['album-1'] = const Album(
        id: 'album-1',
        name: 'Album 1',
        artistId: 'artist-1',
        songs: <Song>[
          Song(
            id: 'server-song',
            title: 'Track',
            albumId: 'album-1',
            artistId: 'artist-1',
            musicBrainzId: 'recording-mbid',
          ),
        ],
      );

      final state = await engine.hydrateAlbum('album-1');
      final aliases = await database.songIdentityDao.getAliases();

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(state.apiRequests, 1);
      expect(state.dbWriteBatches, 1);
      expect(api.calls, <String>['getAlbum:album-1']);
      expect(aliases.single.oldSongId, 'remote-song');
      expect(aliases.single.canonicalSongId, 'server-song');
      expect(await database.libraryDao.getSongById('remote-song'), isNull);
    }, skip: !sqliteAvailable);

    test('targeted album hydration preserves Recently Added server dates when details omit them', () async {
      await saveSession(lastSynced: DateTime.now());
      final existingCreated = DateTime.utc(2026, 8, 10);
      await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
        ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-1',
          name: 'Artist 1',
        ),
      ]);
      await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-old',
          name: 'Old Album',
          artistId: const Value('artist-1'),
          songsHydrated: const Value(false),
          serverCreatedAt: Value(existingCreated),
        ),
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-new',
          name: 'New Album',
          artistId: const Value('artist-1'),
          songsHydrated: const Value(true),
          serverCreatedAt: Value(DateTime.utc(2026, 8, 11)),
        ),
      ]);
      // Some compatible servers omit the optional `created` field from
      // getAlbum even after a list response supplied it.
      api.albumDetails['album-old'] = const Album(
        id: 'album-old',
        name: 'Old Album',
        artistId: 'artist-1',
        songs: <Song>[
          Song(
            id: 'song-old',
            title: 'Old Song',
            albumId: 'album-old',
            artistId: 'artist-1',
          ),
        ],
      );

      final state = await engine.hydrateAlbum('album-old');
      final albums = await database.libraryDao
          .watchAlbumsSorted(sort: AlbumSortOrder.recentlyAdded)
          .first;

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(
        (await database.libraryDao.getAlbumById('album-old'))?.serverCreatedAt
            ?.toUtc(),
        existingCreated,
      );
      expect(albums.map((album) => album.id), <String>[
        'album-new',
        'album-old',
      ]);
    }, skip: !sqliteAvailable);

    test('incremental sync restores a missing Recently Added server date from the newest feed', () async {
      await saveSession(lastSynced: DateTime.now());
      final restoredCreated = DateTime.utc(2026, 8, 11);
      await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
        ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-1',
          name: 'Artist 1',
        ),
      ]);
      await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-missing-date',
          name: 'Missing Date Album',
          artistId: const Value('artist-1'),
          artistName: const Value('Artist 1'),
          songsHydrated: const Value(true),
        ),
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-older',
          name: 'Older Album',
          artistId: const Value('artist-1'),
          artistName: const Value('Artist 1'),
          songsHydrated: const Value(true),
          serverCreatedAt: Value(DateTime.utc(2026, 8, 10)),
        ),
      ]);
      api.fastPathPages[0] = <Album>[
        Album(
          id: 'album-missing-date',
          name: 'Missing Date Album',
          artistId: 'artist-1',
          artist: 'Artist 1',
          created: restoredCreated,
        ),
      ];

      final state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
      );
      final albums = await database.libraryDao
          .watchAlbumsSorted(sort: AlbumSortOrder.recentlyAdded)
          .first;

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(
        (await database.libraryDao.getAlbumById('album-missing-date'))
            ?.serverCreatedAt
            ?.toUtc(),
        restoredCreated,
      );
      expect(albums.map((album) => album.id), <String>[
        'album-missing-date',
        'album-older',
      ]);
    }, skip: !sqliteAvailable);

    test('manual 48-album newest probe preserves server order without creation dates', () async {
      await saveSession(lastSynced: DateTime.now());
      final meteredEngine = meteredDriftEngine(
        api: api,
        database: database,
        repository: serverConfigRepository,
      );
      final newest = List<Album>.generate(
        48,
        (index) => Album(
          id: 'album-$index',
          // Intentionally opposite the server's newest order. Without a
          // persisted feed rank, the current fallback is alphabetical.
          name: 'Album ${(48 - index).toString().padLeft(2, '0')}',
          artistId: 'artist-$index',
          artist: 'Artist ${(48 - index).toString().padLeft(2, '0')}',
          songCount: 1,
        ),
        growable: false,
      );
      api.fastPathPages[0] = newest;
      for (final album in newest.take(3)) {
        api.albumDetails[album.id] = Album(
          id: album.id,
          name: album.name,
          artistId: album.artistId,
          artist: album.artist,
          // Compatible getAlbum responses may omit this optional field.
          songs: <Song>[
            Song(
              id: 'song-${album.id}',
              title: 'Song ${album.id}',
              albumId: album.id,
              artistId: album.artistId,
            ),
          ],
        );
      }

      final state = await meteredEngine.executeSyncPlan(
        _meteredManualDiscoveryPlan,
      );
      final albums = await database.libraryDao
          .watchAlbumsSorted(sort: AlbumSortOrder.recentlyAdded)
          .first;

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(api.calls, contains('getAlbumListPage:0:50'));
      expect(albums.map((album) => album.id), newest.map((album) => album.id));
    }, skip: !sqliteAvailable);

    test('manual newest probe repairs an alphabetical creation-date tie without metadata changes', () async {
      await saveSession(lastSynced: DateTime.now());
      final created = DateTime.utc(2026, 8, 20);
      final newest = <Album>[
        Album(
          id: 'album-zulu',
          name: 'Zulu',
          artistId: 'artist-zulu',
          artist: 'Artist Zulu',
          created: created,
        ),
        Album(
          id: 'album-middle',
          name: 'Middle',
          artistId: 'artist-middle',
          artist: 'Artist Middle',
          created: created,
        ),
        Album(
          id: 'album-alpha',
          name: 'Alpha',
          artistId: 'artist-alpha',
          artist: 'Artist Alpha',
          created: created,
        ),
      ];
      await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
        for (final album in newest)
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: album.artistId!,
            name: album.artist!,
          ),
      ]);
      await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
        for (final album in newest)
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: album.id,
            name: album.name,
            artistId: Value(album.artistId),
            artistName: Value(album.artist),
            serverCreatedAt: Value(created),
          ),
      ]);
      api.fastPathPages[0] = newest;

      final state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
      );
      final albums = await database.libraryDao
          .watchAlbumsSorted(sort: AlbumSortOrder.recentlyAdded)
          .first;

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(albums.map((album) => album.id), newest.map((album) => album.id));
    }, skip: !sqliteAvailable);

    test('a featured-only artist without albums is stored and keeps Featured '
        'In', () async {
      await saveSession();
      await database.libraryDao.upsertArtists([
        ArtistsTableCompanion.insert(id: 'alpha', name: 'Alpha'),
      ]);
      await database.libraryDao.upsertAlbums([
        AlbumsTableCompanion.insert(
          id: 'al',
          name: 'Isolation',
          artistId: const Value('alpha'),
        ),
      ]);
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: 's',
          title: 'After the Storm',
          albumId: const Value('al'),
          artistId: const Value('alpha'),
          artists: const Value([
            ArtistRef(id: 'alpha', name: 'Alpha'),
            ArtistRef(id: 'gamma', name: 'Gamma'),
          ]),
        ),
      ]);
      final featuredEngine = DriftLibrarySyncEngine(
        api: _FeaturedOnlyArtistApi(),
        database: database,
        serverConfigRepository: serverConfigRepository,
      );

      final result = await featuredEngine.hydrateArtist('gamma');

      expect(result.status, LibrarySyncStatus.succeeded);
      expect(await database.libraryDao.getArtistById('gamma'), isNotNull);
      final buckets = await database.libraryDao
          .watchArtistAlbumBuckets('gamma')
          .first;
      expect(buckets.primaryAlbums, isEmpty);
      expect(buckets.featuredInAlbums.map((album) => album.id), <String>['al']);
    });

    test(
      'incomplete targeted album response preserves existing tracks',
      () async {
        await saveSession(lastSynced: DateTime.now());
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          unhydratedAlbum('album-1', 'Album 1'),
        ]);
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'existing-song',
            title: 'Existing',
            albumId: const Value('album-1'),
          ),
        ]);
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          songCount: 1,
        );

        final state = await engine.hydrateAlbum('album-1');

        expect(state.status, LibrarySyncStatus.partial);
        expect(
          await database.libraryDao.getSongById('existing-song'),
          isNotNull,
        );
        expect(
          (await database.libraryDao.getAlbumById('album-1'))?.songsHydrated,
          isFalse,
        );
      },
      skip: !sqliteAvailable,
    );

    for (final detail in [
      const Artist(id: 'wrong-artist', name: 'Wrong'),
      const Artist(
        id: 'artist-1',
        name: 'Partial',
        albumCount: 2,
        albums: [Album(id: 'new-album', name: 'New')],
      ),
      const Artist(
        id: 'artist-1',
        name: 'Duplicate',
        albums: [
          Album(id: 'same', name: 'A'),
          Album(id: 'same', name: 'B'),
        ],
      ),
    ]) {
      test(
        'incomplete artist detail preserves existing metadata: ${detail.name}',
        () async {
          await saveSession(lastSynced: DateTime.now());
          await database.libraryDao.upsertArtists([
            ArtistsTableCompanion.insert(
              serverId: const Value(1),
              id: 'artist-1',
              name: 'Existing',
            ),
          ]);
          api.artistDetails['artist-1'] = detail;
          final result = await engine.hydrateArtist('artist-1');
          expect(result.status, LibrarySyncStatus.partial);
          expect(
            (await database.libraryDao.getArtistById('artist-1'))!.name,
            'Existing',
          );
          expect(await database.libraryDao.getAlbumById('new-album'), isNull);
        },
        skip: !sqliteAvailable,
      );
    }

    test('external targeted artist and album hydration stays provisional and browsable by exact detail', () async {
      await saveSession(lastSynced: DateTime.now());
      api.artistDetails['ext-deezer-artist-1'] = const Artist(
        id: 'ext-deezer-artist-1',
        name: 'Remote Artist',
        albums: <Album>[
          Album(
            id: 'provider-album-1',
            name: 'Remote Album',
            artistId: 'ext-deezer-artist-1',
          ),
          Album(
            id: 'provider-album-2',
            name: 'Remote Album',
            artistId: 'ext-deezer-artist-1',
          ),
        ],
      );
      api.albumDetails['provider-album-1'] = const Album(
        id: 'provider-album-1',
        name: 'Remote Album',
        artist: 'Remote Artist',
        artistId: 'ext-deezer-artist-1',
        isExternal: true,
        songs: <Song>[
          Song(
            id: 'provider-song-1',
            title: 'Remote Song',
            albumId: 'provider-album-1',
            artistId: 'ext-deezer-artist-1',
          ),
        ],
      );

      final artistState = await engine.hydrateArtist('ext-deezer-artist-1');
      expect(api.calls, <String>['getArtist:ext-deezer-artist-1']);
      expect(
        await database.libraryDao
            .watchAlbumsByArtist('ext-deezer-artist-1')
            .first,
        hasLength(2),
      );
      expect(
        await database.libraryDao
            .watchSongsByArtist('ext-deezer-artist-1')
            .first,
        isEmpty,
      );
      final albumState = await engine.hydrateAlbum('provider-album-1');

      expect(artistState.status, LibrarySyncStatus.succeeded);
      expect(albumState.status, LibrarySyncStatus.succeeded);
      final artist = await database.libraryDao.getArtistById(
        'ext-deezer-artist-1',
      );
      final album = await database.libraryDao.getAlbumById('provider-album-1');
      final song = await database.libraryDao.getSongById('provider-song-1');
      expect(artist?.isExternal, isTrue);
      expect(artist?.isProvisional, isTrue);
      expect(album?.isExternal, isTrue);
      expect(album?.isProvisional, isTrue);
      expect(album?.songsHydrated, isTrue);
      expect(song?.isExternal, isTrue);
      expect(song?.isProvisional, isTrue);
      expect(
        await database.libraryDao.watchSongsByAlbum(album!.id).first,
        hasLength(1),
      );
      expect(
        await database.libraryDao.watchAlbumsByArtist(artist!.id).first,
        hasLength(2),
      );
      expect(await database.libraryDao.watchAllAlbums().first, isEmpty);
      await engine.hydrateArtist('ext-deezer-artist-1');
      expect(
        (await database.libraryDao.getAlbumById('provider-album-1'))!
            .songsHydrated,
        isTrue,
      );
    }, skip: !sqliteAvailable);

    test('remote album detail cannot clear persisted provenance or artist metadata', () async {
      await saveSession(lastSynced: DateTime.now());
      await database.libraryDao.upsertProvisionalArtists(
        <ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'remote-artist',
            name: 'Remote Artist',
            isExternal: const Value(true),
          ),
        ],
      );
      await database.libraryDao.upsertProvisionalAlbums(<AlbumsTableCompanion>[
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'remote-album',
          name: 'Remote Album',
          artistId: const Value('remote-artist'),
          artistName: const Value('Remote Artist'),
          isExternal: const Value(true),
        ),
      ]);
      // A partial provider response contradicts the already-persisted
      // remote membership and assigns it to a different artist. Detail is
      // content authority only, so it must not make the release disappear
      // from the artist page that originally exposed it.
      api.albumDetails['remote-album'] = const Album(
        id: 'remote-album',
        name: 'Remote Album',
        artist: 'Incorrect Detail Artist',
        artistId: 'incorrect-detail-artist',
        isExternal: false,
        songs: <Song>[Song(id: 'remote-song', title: 'Remote Song')],
      );

      final state = await engine.hydrateAlbum('remote-album');
      final album = await database.libraryDao.getAlbumById('remote-album');
      final song = await database.libraryDao.getSongById('remote-song');

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(album?.artistId, 'remote-artist');
      expect(album?.artistName, 'Remote Artist');
      expect(album?.isExternal, isTrue);
      expect(album?.isProvisional, isTrue);
      expect(album?.songsHydrated, isTrue);
      expect(song?.isExternal, isTrue);
      expect(song?.isProvisional, isTrue);
      expect(
        await database.libraryDao.watchSongsByAlbum('remote-album').first,
        hasLength(1),
      );
      expect(
        await database.libraryDao.watchAlbumsByArtist('remote-artist').first,
        hasLength(1),
      );
      final artistBuckets = await database.libraryDao
          .watchArtistAlbumBuckets('remote-artist')
          .firstWhere((buckets) => !buckets.isEmpty);
      expect(artistBuckets.primaryAlbums, hasLength(1));
      expect(await database.libraryDao.watchAllAlbums().first, isEmpty);
    }, skip: !sqliteAvailable);

    Future<void> incompleteStarredAlbums() async {
      await saveSession(lastSynced: DateTime.now());
      api.starredContent = StarredContent(
        songs: [
          Song(
            id: 'first-song',
            title: 'First',
            albumId: 'first',
            starred: DateTime.utc(2026),
          ),
          Song(
            id: 'second-song',
            title: 'Second',
            albumId: 'second',
            starred: DateTime.utc(2026),
          ),
        ],
      );
    }

    test('failed first starred hydration stops the album loop', () async {
      await incompleteStarredAlbums();
      api.albumErrors['first'] = StateError('album failed');
      final state = await engine.syncStarredContent();
      // Annotation reconciliation survives failed detail hydration.
      expect(state.status, LibrarySyncStatus.succeeded);
      expect(api.calls.where((call) => call.startsWith('getAlbum:')), [
        'getAlbum:first',
      ]);
    }, skip: !sqliteAvailable);

    test(
      'starred hydration honours cancellation without starting a new run',
      () async {
        await incompleteStarredAlbums();
        final countingApi = _RunCountingSyncApi()
          ..starredContent = api.starredContent;
        countingApi.albumCompleter = Completer<Album>();
        final starredEngine = DriftLibrarySyncEngine(
          api: countingApi,
          database: database,
          serverConfigRepository: serverConfigRepository,
          networkType: NetworkType.wifi,
        );
        final run = starredEngine.syncStarredContent();
        for (
          var turn = 0;
          turn < 5000 && countingApi.currentAlbumRequests == 0;
          turn++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        expect(countingApi.currentAlbumRequests, 1);
        starredEngine.cancelSync();
        final state = await run;
        expect(state.status, LibrarySyncStatus.cancelled);
        expect(countingApi.beginRunCalls, 1);
        expect(countingApi.activeRequestsCancelled, isTrue);
        expect(
          countingApi.calls.where((call) => call.startsWith('getAlbum:')),
          ['getAlbum:first'],
        );
      },
      skip: !sqliteAvailable,
    );

    for (final (error, entityStatus, auxiliaryStatus) in [
      (
        const SyncCancelledException(),
        LibrarySyncStatus.cancelled,
        LibrarySyncStatus.cancelled,
      ),
      (
        const SyncNetworkDeferredException(),
        LibrarySyncStatus.deferred,
        LibrarySyncStatus.deferred,
      ),
      (
        const SubsonicResponseBudgetExceededException(
          maxBytes: 1,
          observedBytes: 2,
        ),
        LibrarySyncStatus.deferred,
        LibrarySyncStatus.deferred,
      ),
      (
        const SubsonicIncompleteResponseException('Incomplete'),
        LibrarySyncStatus.partial,
        LibrarySyncStatus.failed,
      ),
      (
        StateError('Failed'),
        LibrarySyncStatus.failed,
        LibrarySyncStatus.failed,
      ),
    ]) {
      for (final target in [
        'album',
        'artist',
        'playlist',
        'starred',
        'playlistHeaders',
        'probe',
      ]) {
        test('$target terminates ${error.runtimeType} consistently', () async {
          await saveSession();
          final targetEngine = DriftLibrarySyncEngine(
            api: _FailingTargetSyncApi(error),
            database: database,
            serverConfigRepository: serverConfigRepository,
          );
          final progress = <LibrarySyncState>[];
          final state = await switch (target) {
            'album' => targetEngine.hydrateAlbum('a', onProgress: progress.add),
            'artist' => targetEngine.hydrateArtist(
              'a',
              onProgress: progress.add,
            ),
            'playlist' => targetEngine.hydratePlaylist(
              'a',
              onProgress: progress.add,
            ),
            'starred' => targetEngine.syncStarredContent(
              onProgress: progress.add,
            ),
            'playlistHeaders' => targetEngine.syncPlaylistHeaders(
              onProgress: progress.add,
            ),
            _ => targetEngine.probeCatalog(onProgress: progress.add),
          };
          final expected = target == 'probe'
              ? (error is SyncCancelledException
                    ? LibrarySyncStatus.cancelled
                    : LibrarySyncStatus.failed)
              : target == 'starred' || target == 'playlistHeaders'
              ? auxiliaryStatus
              : entityStatus;
          expect(state.status, expected);
          expect(state.stage, LibrarySyncStage.completed);
          expect(state.completedAt, isNotNull);
          expect(state.isHydrating, isFalse);
          expect(progress.first.status, LibrarySyncStatus.running);
          expect(progress.last, same(state));
          if ((target == 'album' || target == 'playlist') &&
              (error is SubsonicIncompleteResponseException ||
                  error is SubsonicResponseBudgetExceededException)) {
            expect(state.pendingHydrationCount, 1);
          }
        }, skip: !sqliteAvailable);
      }
    }

    test('network-deferred album hydration clears its active flag', () async {
      api.albumErrors['album-1'] = const SyncNetworkDeferredException();
      final state = await engine.hydrateAlbum('album-1');
      expect(state.status, LibrarySyncStatus.deferred);
      expect(state.isHydrating, isFalse);
    }, skip: !sqliteAvailable);

    test('cancellation interrupts an active targeted request', () async {
      await saveSession(lastSynced: DateTime.now());
      api.albumCompleter = Completer<Album>();

      final hydration = engine.hydrateAlbum('album-1');
      await Future<void>.delayed(Duration.zero);
      engine.cancelSync();
      final state = await hydration;

      expect(api.activeRequestsCancelled, isTrue);
      expect(state.status, LibrarySyncStatus.cancelled);
      expect(state.isHydrating, isFalse);
    }, skip: !sqliteAvailable);

    test(
      'large snapshot deletion requires a second matching fingerprint',
      () async {
        await saveSession();
        await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-keep',
            name: 'Keep',
          ),
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-stale',
            name: 'Stale',
          ),
        ]);
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-keep',
            name: 'Keep',
            artistId: const Value('artist-keep'),
          ),
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-stale',
            name: 'Stale',
            artistId: const Value('artist-stale'),
          ),
        ]);
        api.artists.add(const Artist(id: 'artist-keep', name: 'Keep'));
        api.fastPathPages[0] = const <Album>[
          Album(id: 'album-keep', name: 'Keep', artistId: 'artist-keep'),
        ];
        api.albumDetails['album-keep'] = const Album(
          id: 'album-keep',
          name: 'Keep',
          artistId: 'artist-keep',
        );

        final first = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        expect(first.freshness, LibrarySyncFreshness.repairRecommended);
        expect(
          await database.libraryDao.getAlbumById('album-stale'),
          isNotNull,
        );

        // The real like path queues delivery, which protects the star
        // regardless of how the clock second falls (#542).
        final locallyStarredAt = DateTime.now();
        await database.starSyncDao.setStarred(
          itemId: 'album-keep',
          itemType: 'album',
          liked: true,
        );

        final second = await engine.executeSyncPlan(
          await repairPlanAfterDialog(database),
        );
        expect(second.status, LibrarySyncStatus.succeeded);
        expect(await database.libraryDao.getAlbumById('album-stale'), isNull);
        expect(await database.libraryDao.getArtistById('artist-stale'), isNull);
        final preservedStarred = (await database.libraryDao.getAlbumById(
          'album-keep',
        ))?.starred;
        expect(preservedStarred, isNotNull);
        expect(
          preservedStarred!.difference(locallyStarredAt).abs(),
          lessThan(const Duration(seconds: 1)),
        );
      },
      skip: !sqliteAvailable,
    );

    test('ratings made in another client arrive with a snapshot', () async {
      await saveSession();
      final liked = DateTime.utc(2026);
      void serve(int? albumRating, int? songRating) {
        final album = Album(
          id: 'album-1',
          name: 'Album',
          artistId: 'artist-1',
          songCount: 1,
          starred: liked,
          userRating: albumRating,
          songs: [
            Song(
              id: 'song-1',
              title: 'Song',
              albumId: 'album-1',
              artistId: 'artist-1',
              starred: liked,
              userRating: songRating,
            ),
          ],
        );
        api.fastPathPages[0] = <Album>[album];
        api.albumDetails[album.id] = album;
      }

      api.artists.add(const Artist(id: 'artist-1', name: 'Artist'));
      Future<List<Object?>> snapshot(int? albumRating, int? songRating) async {
        serve(albumRating, songRating);
        final result = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.catalogSnapshot),
        );
        expect(result.status, LibrarySyncStatus.succeeded);
        final album = await database.libraryDao.getAlbumById('album-1');
        final song = await database.libraryDao.getSongById('song-1');
        expect(album?.starred, liked.toLocal());
        expect(song?.starred, liked.toLocal());
        return [album?.userRating, song?.userRating];
      }

      expect(await snapshot(null, null), [null, null]);

      // Counts the rows each promotion rewrites.
      await database.customStatement('CREATE TABLE writes (kind TEXT)');
      for (final (table, column) in [('albums', 'name'), ('songs', 'title')]) {
        await database.customStatement(
          'CREATE TRIGGER ${table}_writes AFTER UPDATE OF $column ON $table '
          "BEGIN INSERT INTO writes VALUES ('$table'); END",
        );
      }
      Future<int> writes() async {
        final rows = await database
            .customSelect('SELECT kind FROM writes')
            .get();
        await database.customStatement('DELETE FROM writes');
        return rows.length;
      }

      expect(await snapshot(4, 5), [4, 5]);
      expect(await writes(), 2);
      expect(await snapshot(2, 1), [2, 1]);
      expect(await writes(), 2);
      expect(await snapshot(0, 0), [0, 0]);
      expect(await writes(), 2);
      expect(await snapshot(0, 0), [0, 0]);
      expect(await writes(), 0);

      // A repair refetches the covers of changed rows; a rating is no reason.
      final before = await database.libraryDao.getAlbumById('album-1');
      serve(3, 3);
      final repair = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );
      expect(repair.status, LibrarySyncStatus.succeeded);
      final after = await database.libraryDao.getAlbumById('album-1');
      expect(after?.userRating, 3);
      expect(after?.coverArtRevision, before?.coverArtRevision);
    }, skip: !sqliteAvailable);

    group('annotation delivered while a sync runs (#542)', () {
      Future<void> seedAlbum({Album? server}) async {
        await saveSession();
        await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-keep',
            name: 'Keep',
          ),
        ]);
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-keep',
            name: 'Keep',
            artistId: const Value('artist-keep'),
          ),
        ]);
        final album =
            server ??
            const Album(
              id: 'album-keep',
              name: 'Keep',
              artistId: 'artist-keep',
            );
        api.artists.add(const Artist(id: 'artist-keep', name: 'Keep'));
        api.fastPathPages[0] = <Album>[album];
        api.albumDetails['album-keep'] = album;
      }

      Future<void> nextSecond() async {
        final now = DateTime.now();
        await Future<void>.delayed(
          Duration(milliseconds: 1000 - now.millisecond + 20),
        );
      }

      /// Runs a full repair held at the album read and acknowledges every
      /// queued action meanwhile, as the dispatcher does after delivery.
      Future<void> deliverDuringRepair() async {
        await nextSecond();
        final gate = Completer<void>();
        api.albumGates['album-keep'] = gate;
        final run = engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        for (
          var i = 0;
          i < 5000 && !api.calls.contains('getAlbum:album-keep');
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        expect(api.calls, contains('getAlbum:album-keep'));
        for (final action in await database.starSyncDao.getPendingActions()) {
          await database.starSyncDao.removeAction(action.id);
        }
        gate.complete();
        expect((await run).status, LibrarySyncStatus.succeeded);
      }

      test('a like delivered mid-run is kept', () async {
        await seedAlbum();
        await database.starSyncDao.setStarred(
          itemId: 'album-keep',
          itemType: 'album',
          liked: true,
        );
        await deliverDuringRepair();
        expect(
          (await database.libraryDao.getAlbumById('album-keep'))?.starred,
          isNotNull,
        );
      }, skip: !sqliteAvailable);

      test('an unlike delivered mid-run is kept', () async {
        await seedAlbum(
          server: Album(
            id: 'album-keep',
            name: 'Keep',
            artistId: 'artist-keep',
            starred: DateTime.utc(2026),
          ),
        );
        await database.libraryDao.setEntityStarred(
          'album',
          'album-keep',
          DateTime.utc(2026),
        );
        await database.starSyncDao.setStarred(
          itemId: 'album-keep',
          itemType: 'album',
          liked: false,
        );
        await deliverDuringRepair();
        expect(
          (await database.libraryDao.getAlbumById('album-keep'))?.starred,
          isNull,
        );
      }, skip: !sqliteAvailable);

      test('a rating delivered mid-run is kept', () async {
        await seedAlbum();
        await database.starSyncDao.setRating(
          itemId: 'album-keep',
          itemType: 'album',
          rating: 4,
        );
        await deliverDuringRepair();
        expect(
          (await database.libraryDao.getAlbumById('album-keep'))?.userRating,
          4,
        );
      }, skip: !sqliteAvailable);

      for (final delivered in [false, true]) {
        for (final local in [2, 0]) {
          test('a local rating of $local, '
              '${delivered ? 'delivered mid-run' : 'still queued'}, '
              'beats the rating the server still sends', () async {
            const song = Song(
              id: 'song-keep',
              title: 'Keep',
              albumId: 'album-keep',
              artistId: 'artist-keep',
              userRating: 5,
            );
            await seedAlbum(
              server: const Album(
                id: 'album-keep',
                name: 'Keep',
                artistId: 'artist-keep',
                userRating: 5,
                songs: [song],
              ),
            );
            await database.libraryDao.upsertSongs(<SongsTableCompanion>[
              SongsTableCompanion.insert(
                serverId: const Value(1),
                id: 'song-keep',
                title: 'Keep',
                albumId: const Value('album-keep'),
                userRating: const Value(3),
              ),
            ]);
            for (final type in ['album', 'song']) {
              await database.starSyncDao.setRating(
                itemId: '$type-keep',
                itemType: type,
                rating: local,
              );
            }

            if (delivered) {
              await deliverDuringRepair();
            } else {
              final run = await engine.executeSyncPlan(
                syncPlanForTest(LibrarySyncPlanKind.fullRepair),
              );
              expect(run.status, LibrarySyncStatus.succeeded);
            }

            final expected = local == 0 ? null : local;
            expect(
              (await database.libraryDao.getAlbumById('album-keep'))
                  ?.userRating,
              expected,
            );
            expect(
              (await database.libraryDao.getSongById('song-keep'))?.userRating,
              expected,
            );
          }, skip: !sqliteAvailable);
        }
      }

      test('an unlike delivered during a starred sync is kept', () async {
        await seedAlbum();
        await database.libraryDao.setEntityStarred(
          'album',
          'album-keep',
          DateTime.utc(2026),
        );
        await database.starSyncDao.setStarred(
          itemId: 'album-keep',
          itemType: 'album',
          liked: false,
        );
        await nextSecond();
        final gate = Completer<StarredContent>();
        api.starredGate = gate;
        final run = engine.syncStarredContent();
        for (
          var i = 0;
          i < 5000 && !api.calls.contains('getStarredContent');
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        for (final action in await database.starSyncDao.getPendingActions()) {
          await database.starSyncDao.removeAction(action.id);
        }
        gate.complete(
          StarredContent(
            albums: <Album>[
              Album(
                id: 'album-keep',
                name: 'Keep',
                artistId: 'artist-keep',
                starred: DateTime.utc(2026),
              ),
            ],
          ),
        );
        expect((await run).status, LibrarySyncStatus.succeeded);
        expect(
          (await database.libraryDao.getAlbumById('album-keep'))?.starred,
          isNull,
        );
      }, skip: !sqliteAvailable);
    });

    test(
      'full repair hydrates candidate songs before assessing large deletion',
      () async {
        await saveSession();
        await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-stale',
            name: 'Stale',
          ),
        ]);
        await database.batch((batch) {
          for (var index = 0; index < 501; index++) {
            batch.insert(
              database.songsTable,
              SongsTableCompanion.insert(
                serverId: const Value(1),
                id: 'stale-song-$index',
                title: 'Stale song $index',
                artistId: const Value('artist-stale'),
              ),
            );
          }
        });
        api.artists.add(const Artist(id: 'artist-keep', name: 'Keep'));
        api.fastPathPages[0] = const <Album>[
          Album(id: 'album-keep', name: 'Keep', artistId: 'artist-keep'),
        ];
        api.albumDetails['album-keep'] = const Album(
          id: 'album-keep',
          name: 'Keep',
          artistId: 'artist-keep',
          songs: <Song>[
            Song(id: 'song-keep', title: 'Keep', albumId: 'album-keep'),
          ],
        );

        final result = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        final candidateSongs =
            await (database.select(database.librarySyncCandidateSongsTable)
                  ..where(
                    (table) =>
                        table.serverId.equals(1) & table.generation.equals(1),
                  ))
                .get();

        expect(result.candidateStatus, 'awaitingDeletionConfirmation');
        expect(api.calls, contains('getAlbum:album-keep'));
        expect(candidateSongs.map((song) => song.id), contains('song-keep'));
      },
      skip: !sqliteAvailable,
    );

    test(
      'catalog promotion retains a stale song protected by playback',
      () async {
        await saveSession();
        await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-stale',
            name: 'Artist',
          ),
        ]);
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-stale',
            name: 'Album',
            artistId: const Value('artist-stale'),
            songsHydrated: const Value(true),
          ),
        ]);
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'song-playing',
            title: 'Playing',
            albumId: const Value('album-stale'),
            artistId: const Value('artist-stale'),
          ),
        ]);
        final protectedEngine = serialDriftEngine(
          api: api,
          database: database,
          repository: serverConfigRepository,
          readActiveSongId: () => 'song-playing',
          readProtectedSongIds: () => const <String>{'song-playing'},
        );

        final first = await protectedEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        expect(first.freshness, LibrarySyncFreshness.repairRecommended);
        final second = await protectedEngine.executeSyncPlan(
          await repairPlanAfterDialog(database),
        );
        expect(second.status, LibrarySyncStatus.succeeded);

        final song = await database.libraryDao.getSongById('song-playing');
        final album = await database.libraryDao.getAlbumById('album-stale');
        final artist = await database.libraryDao.getArtistById('artist-stale');
        expect(song, isNotNull);
        expect(song!.isProvisional, isTrue);
        expect(album?.isProvisional, isTrue);
        expect(artist?.isProvisional, isTrue);
        expect(await database.libraryDao.watchAllAlbums().first, isEmpty);
      },
      skip: !sqliteAvailable,
    );

    test(
      'catalog promotion never relinks a single copy by title and artist',
      () async {
        await saveSession();
        await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-1',
            name: 'Artist',
          ),
        ]);
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-1',
            name: 'Album',
            artistId: const Value('artist-1'),
            songsHydrated: const Value(true),
          ),
        ]);
        await database.libraryDao.upsertProvisionalSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'ext-deezer-song-1',
            title: 'Track',
            artistName: const Value('Artist'),
            albumName: const Value('Track - Single'),
            duration: const Value(200),
            isExternal: const Value(true),
          ),
        ]);
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album',
            artistId: 'artist-1',
            songCount: 1,
          ),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album',
          artistId: 'artist-1',
          songCount: 1,
          songs: <Song>[
            Song(
              id: 'server-song',
              title: 'Track',
              artist: 'Artist',
              album: 'Album',
              albumId: 'album-1',
              artistId: 'artist-1',
              duration: 201,
              track: 2,
            ),
          ],
        );

        final result = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(result.status, LibrarySyncStatus.succeeded);
        expect(await database.songIdentityDao.getAliases(), isEmpty);
        expect(await database.libraryDao.getSongById('server-song'), isNotNull);
      },
      skip: !sqliteAvailable,
    );

    test(
      'catalog promotion auto-merges cached identities before cleanup',
      () async {
        await saveSession();
        await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-1',
            name: 'Artist',
          ),
        ]);
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-1',
            name: 'Album',
            artistId: const Value('artist-1'),
            songsHydrated: const Value(true),
          ),
        ]);
        await database.libraryDao.upsertProvisionalSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'cached-remote-song',
            title: 'Track',
            albumId: const Value('album-1'),
            artistId: const Value('artist-1'),
            recordingMbid: const Value('recording-mbid'),
          ),
        ]);
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album',
            artistId: 'artist-1',
            songCount: 1,
          ),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album',
          artistId: 'artist-1',
          songCount: 1,
          songs: <Song>[
            Song(
              id: 'server-song',
              title: 'Track',
              albumId: 'album-1',
              artistId: 'artist-1',
              musicBrainzId: 'recording-mbid',
            ),
          ],
        );
        final appliedAliases = <Map<String, String>>[];
        final aliasEngine = serialDriftEngine(
          api: api,
          database: database,
          repository: serverConfigRepository,
          onBeforeSongIdentityRemap: (aliases) async {
            expect(
              await database.libraryDao.getSongById('cached-remote-song'),
              isNotNull,
            );
            appliedAliases.add(Map<String, String>.from(aliases));
          },
        );

        final result = await aliasEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        final aliases = await database.songIdentityDao.getAliases();

        expect(result.status, LibrarySyncStatus.succeeded);
        expect(appliedAliases, <Map<String, String>>[
          <String, String>{'cached-remote-song': 'server-song'},
        ]);
        expect(aliases.single.oldSongId, 'cached-remote-song');
        expect(aliases.single.canonicalSongId, 'server-song');
        expect(
          await database.libraryDao.getSongById('cached-remote-song'),
          isNull,
        );
        expect(await database.libraryDao.getSongById('server-song'), isNotNull);
      },
      skip: !sqliteAvailable,
    );

    test(
      'full promotion persists album and artist MusicBrainz identifiers',
      () async {
        await saveSession();
        api.artists.addAll(const <Artist>[
          Artist(
            id: 'artist-1',
            name: 'Artist 1',
            musicBrainzId: 'artist-mbid-1',
          ),
          Artist(
            id: 'artist-2',
            name: 'Artist 2',
            musicBrainzId: 'artist-mbid-2',
          ),
        ]);
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artist: 'Artist 1',
            artistId: 'artist-1',
            musicBrainzId: 'release-mbid-1',
          ),
          Album(
            id: 'album-2',
            name: 'Album 2',
            artist: 'Artist 2',
            artistId: 'artist-2',
            musicBrainzId: 'release-mbid-2',
          ),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          musicBrainzId: 'release-mbid-1',
          songs: <Song>[
            Song(id: 'song-1', title: 'Song 1', albumId: 'album-1'),
          ],
        );
        api.albumDetails['album-2'] = const Album(
          id: 'album-2',
          name: 'Album 2',
          musicBrainzId: 'release-mbid-2',
          songs: <Song>[
            Song(id: 'song-2', title: 'Song 2', albumId: 'album-2'),
          ],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        final album1 = await database.libraryDao.getAlbumById('album-1');
        expect(album1!.releaseMbid, 'release-mbid-1');
        final album2 = await database.libraryDao.getAlbumById('album-2');
        expect(album2!.releaseMbid, 'release-mbid-2');
        final artist1 = await database.libraryDao.getArtistById('artist-1');
        expect(artist1!.artistMbid, 'artist-mbid-1');
        final artist2 = await database.libraryDao.getArtistById('artist-2');
        expect(artist2!.artistMbid, 'artist-mbid-2');
      },
      skip: !sqliteAvailable,
    );

    test(
      'promotion sends contested duplicate-MBID claims to recovery review',
      () async {
        await saveSession();
        await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-1',
            name: 'Artist',
          ),
        ]);
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-1',
            name: 'Album',
            artistId: const Value('artist-1'),
            songsHydrated: const Value(true),
          ),
        ]);
        await database.libraryDao.upsertProvisionalSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'cached-remote-song',
            title: 'Track',
            albumId: const Value('album-1'),
            artistId: const Value('artist-1'),
            recordingMbid: const Value('shared-mbid'),
            starred: Value(DateTime.utc(2026, 9, 5)),
          ),
        ]);
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album',
            artistId: 'artist-1',
            songCount: 2,
          ),
        ];
        // Two server songs claim the same recording MBID: uniqueness across
        // the complete replacement set is impossible, so neither remap may
        // apply silently and the old song is listed with both.
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album',
          artistId: 'artist-1',
          songCount: 2,
          songs: <Song>[
            Song(
              id: 'server-song-a',
              title: 'Track A',
              albumId: 'album-1',
              artistId: 'artist-1',
              musicBrainzId: 'shared-mbid',
            ),
            Song(
              id: 'server-song-b',
              title: 'Track B',
              albumId: 'album-1',
              artistId: 'artist-1',
              musicBrainzId: 'shared-mbid',
            ),
          ],
        );

        final result = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(result.status, LibrarySyncStatus.succeeded);
        expect(await database.songIdentityDao.getAliases(), isEmpty);
        final review = await pendingRecoveryReviews(database, 1);
        final contested = review
            .where((entry) => entry.reason == 'ambiguousMatch')
            .toList();
        expect(contested.single.oldId, 'cached-remote-song');
        final details =
            jsonDecode(contested.single.candidateJson!) as Map<String, dynamic>;
        expect(details['candidateIds'], <String>[
          'server-song-a',
          'server-song-b',
        ]);
      },
      skip: !sqliteAvailable,
    );

    test('promotion relinks a stale album through its song alias and carries the favorite', () async {
      await saveSession();
      await database.libraryDao.upsertProvisionalAlbums([
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-stale',
          name: 'Stale Album',
          starred: Value(DateTime.utc(2026, 9, 5)),
        ),
      ]);
      await database.libraryDao.upsertProvisionalSongs([
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'song-old',
          title: 'Track',
          albumId: const Value('album-stale'),
          recordingMbid: const Value('rec-1'),
        ),
      ]);
      api.artists.add(const Artist(id: 'artist-1', name: 'Artist'));
      api.fastPathPages[0] = const <Album>[
        Album(
          id: 'album-new',
          name: 'Stale Album',
          artistId: 'artist-1',
          artist: 'Artist',
          songCount: 1,
        ),
      ];
      api.albumDetails['album-new'] = const Album(
        id: 'album-new',
        name: 'Stale Album',
        artistId: 'artist-1',
        songCount: 1,
        songs: <Song>[
          Song(
            id: 'song-new',
            title: 'Track',
            albumId: 'album-new',
            artistId: 'artist-1',
            musicBrainzId: 'rec-1',
          ),
        ],
      );

      final result = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );

      expect(result.status, LibrarySyncStatus.succeeded);
      // The old album identity is gone, replaced under the new server ID.
      expect(await database.libraryDao.getAlbumById('album-stale'), isNull);
      final album = await database.libraryDao.getAlbumById('album-new');
      expect(album, isNotNull);
      // The album favorite carries forward through the remap.
      expect(album!.starred, isNotNull);
      final aliasRows = await database
          .customSelect(
            'SELECT old_id, new_id FROM entity_identity_aliases '
            "WHERE entity_type = 'album';",
          )
          .get();
      expect(aliasRows, hasLength(1));
      expect(aliasRows.single.read<String>('old_id'), 'album-stale');
      expect(aliasRows.single.read<String>('new_id'), 'album-new');
      // The song relinked through its recording MBID.
      expect(await database.libraryDao.getSongById('song-old'), isNull);
      expect(await database.libraryDao.getSongById('song-new'), isNotNull);
      // The restored album favorite is queued so the server restores it
      // for other clients.
      final pending = await database.starSyncDao.getPendingActions();
      expect(
        pending.where(
          (action) =>
              action.itemType == 'album' &&
              action.itemId == 'album-new' &&
              action.operation == 'star',
        ),
        isNotEmpty,
      );
    }, skip: !sqliteAvailable);

    // #709 foldedName: only a candidate that was not a live album before this
    // promotion may be the re-id of an old row that survives on user data.
    Future<void> foldedNamePromotion({required bool liveBefore}) async {
      await saveSession();
      await database.libraryDao.upsertProvisionalAlbums([
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-old',
          name: 'Retagged',
          artistName: const Value('Artist'),
          year: const Value(2001),
          starred: Value(DateTime.utc(2026, 9, 5)),
        ),
      ]);
      await database.libraryDao.upsertArtists([
        ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-1',
          name: 'Artist',
        ),
      ]);
      if (liveBefore) {
        // A confirmed live album that only changes (song count) this run.
        await database.libraryDao.upsertAlbums([
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-new',
            name: 'Retagged',
            artistId: const Value('artist-1'),
            artistName: const Value('Artist'),
            year: const Value(2001),
            songCount: const Value(5),
            songsHydrated: const Value(true),
            catalogGeneration: const Value(1),
          ),
        ]);
      }
      api.artists.add(const Artist(id: 'artist-1', name: 'Artist'));
      api.fastPathPages[0] = const <Album>[
        Album(
          id: 'album-new',
          name: 'Retagged',
          artistId: 'artist-1',
          artist: 'Artist',
          year: 2001,
          songCount: 1,
        ),
      ];
      api.albumDetails['album-new'] = const Album(
        id: 'album-new',
        name: 'Retagged',
        artistId: 'artist-1',
        artist: 'Artist',
        year: 2001,
        songCount: 1,
        songs: <Song>[
          Song(
            id: 'song-new',
            title: 'Track',
            albumId: 'album-new',
            artistId: 'artist-1',
          ),
        ],
      );
      final result = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );
      expect(result.status, LibrarySyncStatus.succeeded);
    }

    test(
      'a changed album that was already live is not matched by foldedName',
      () async {
        await foldedNamePromotion(liveBefore: true);

        expect(await database.libraryDao.getAlbumById('album-old'), isNotNull);
        expect(await database.songIdentityDao.getAliases(), isEmpty);
        final review = await pendingRecoveryReviews(database, 1);
        expect(review.single.oldId, 'album-old');
        expect(review.single.reason, 'missingFromCatalog');
      },
      skip: !sqliteAvailable,
    );

    test(
      'an album first seen in this promotion is matched by foldedName',
      () async {
        await foldedNamePromotion(liveBefore: false);

        expect(await database.libraryDao.getAlbumById('album-old'), isNull);
        final alias = await database
            .customSelect(
              'SELECT new_id, match_reason FROM entity_identity_aliases '
              "WHERE entity_type = 'album' AND old_id = 'album-old';",
            )
            .getSingle();
        expect(alias.read<String>('new_id'), 'album-new');
        expect(alias.read<String>('match_reason'), 'foldedName');
        expect(await pendingRecoveryReviews(database, 1), isEmpty);
      },
      skip: !sqliteAvailable,
    );

    // #716: a liked album or artist with no downloads is a normal row, not a
    // provisional one. A server re-tag must still move its like.
    Future<void> likedParentPromotion({
      String? oldAlbumMbid,
      String oldAlbumName = 'Retagged',
      Album? newAlbum,
      String? oldArtistMbid,
      Artist? newArtist,
      bool likedArtist = false,
      bool likedAlbum = true,
      int? albumRating,
      Future<void> Function()? seedExtra,
      Future<LibrarySyncState> Function()? run,
      bool likedSong = false,
      String? songMbid,
    }) async {
      await saveSession();
      await database.libraryDao.upsertArtists([
        ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-1',
          name: 'Artist',
        ),
        for (var i = 1; i <= 8; i++)
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-fill-$i',
            name: 'A$i',
          ),
        ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-old',
          name: 'Old Artist',
          artistMbid: Value(oldArtistMbid),
          starred: likedArtist
              ? Value(DateTime.utc(2026, 9, 5))
              : const Value.absent(),
        ),
      ]);
      await database.libraryDao.upsertAlbums([
        for (var i = 1; i <= 9; i++)
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-fill-$i',
            name: 'Filler $i',
            artistId: const Value('artist-1'),
          ),
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-old',
          name: oldAlbumName,
          artistId: const Value('artist-1'),
          artistName: const Value('Artist'),
          releaseMbid: Value(oldAlbumMbid),
          year: const Value(2001),
          songCount: const Value(1),
          userRating: Value(albumRating),
          starred: likedAlbum
              ? Value(DateTime.utc(2026, 9, 5))
              : const Value.absent(),
        ),
      ]);
      await seedExtra?.call();
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'song-old',
          title: 'Track',
          albumId: const Value('album-old'),
          artistId: const Value('artist-1'),
          recordingMbid: songMbid == null
              ? const Value.absent()
              : Value(songMbid),
          starred: likedSong
              ? Value(DateTime.utc(2026, 9, 5))
              : const Value.absent(),
        ),
      ]);
      // Ten local albums and artists, so one stale row of each stays under
      // the mass-deletion guard.
      final fillers = [
        for (var i = 1; i <= 9; i++)
          Album(
            id: 'album-fill-$i',
            name: 'Filler $i',
            artistId: 'artist-1',
            artist: 'Artist',
            songCount: 1,
            songs: <Song>[
              Song(
                id: 'song-fill-$i',
                title: 'Filler $i',
                albumId: 'album-fill-$i',
                artistId: 'artist-1',
              ),
            ],
          ),
      ];
      api.artists.addAll([
        const Artist(id: 'artist-1', name: 'Artist'),
        for (var i = 1; i <= 8; i++) Artist(id: 'artist-fill-$i', name: 'A$i'),
        if (newArtist != null) newArtist,
      ]);
      final album =
          newAlbum ??
          const Album(
            id: 'album-new',
            name: 'Retagged',
            artistId: 'artist-1',
            artist: 'Artist',
            year: 2001,
            songCount: 1,
            songs: <Song>[
              Song(
                id: 'song-new',
                title: 'Track',
                albumId: 'album-new',
                artistId: 'artist-1',
              ),
            ],
          );
      api.fastPathPages[0] = [
        album.copyWith(songs: const <Song>[]),
        for (final filler in fillers) filler.copyWith(songs: const <Song>[]),
      ];
      for (final entry in [album, ...fillers]) {
        api.albumDetails[entry.id] = entry;
      }
      final result =
          await (run?.call() ??
              engine.executeSyncPlan(
                syncPlanForTest(LibrarySyncPlanKind.fullRepair),
              ));
      expect(result.status, LibrarySyncStatus.succeeded);
    }

    Future<void> expectLikeMovedToNewAlbum() async {
      expect(await database.libraryDao.getAlbumById('album-old'), isNull);
      expect(
        (await database.libraryDao.getAlbumById('album-new'))!.starred,
        isNotNull,
      );
      final pending = await database.starSyncDao.getPendingActions();
      expect(
        pending.where(
          (a) =>
              a.itemType == 'album' &&
              a.itemId == 'album-new' &&
              a.operation == 'star',
        ),
        isNotEmpty,
      );
      expect(await pendingRecoveryReviews(database, 1), isEmpty);
    }

    test('a liked album without downloads keeps its like when re-tagged with the same MBID', () async {
      await likedParentPromotion(
        oldAlbumMbid: '11111111-1111-4111-8111-111111111111',
        newAlbum: const Album(
          id: 'album-new',
          name: 'Retagged',
          artistId: 'artist-1',
          artist: 'Artist',
          year: 2001,
          songCount: 1,
          musicBrainzId: '11111111-1111-4111-8111-111111111111',
          songs: <Song>[
            Song(
              id: 'song-new',
              title: 'Track',
              albumId: 'album-new',
              artistId: 'artist-1',
            ),
          ],
        ),
      );
      await expectLikeMovedToNewAlbum();
    }, skip: !sqliteAvailable);

    test('a liked album without downloads or MBID keeps its like when only its id changes', () async {
      await likedParentPromotion();
      await expectLikeMovedToNewAlbum();
    }, skip: !sqliteAvailable);

    test('a liked album without downloads keeps its like when the name changes only by folding', () async {
      await likedParentPromotion(
        oldAlbumName: 'Café Noir',
        newAlbum: const Album(
          id: 'album-new',
          name: 'cafe noir',
          artistId: 'artist-1',
          artist: 'Artist',
          year: 2001,
          songCount: 1,
          songs: <Song>[
            Song(
              id: 'song-new',
              title: 'Track',
              albumId: 'album-new',
              artistId: 'artist-1',
            ),
          ],
        ),
      );
      await expectLikeMovedToNewAlbum();
    }, skip: !sqliteAvailable);

    test('a liked album the server dropped waits in review, hidden from the library', () async {
      await likedParentPromotion(
        newAlbum: const Album(
          id: 'album-other',
          name: 'Something Else',
          artistId: 'artist-1',
          artist: 'Artist',
          year: 1999,
          songCount: 3,
          songs: <Song>[
            Song(
              id: 'song-other',
              title: 'Other',
              albumId: 'album-other',
              artistId: 'artist-1',
            ),
          ],
        ),
      );
      final old = await database.libraryDao.getAlbumById('album-old');
      expect(old, isNotNull);
      expect(old!.isProvisional, isTrue);
      expect(old.starred, isNotNull);
      final review = await pendingRecoveryReviews(database, 1);
      expect(review.single.entityType, 'album');
      expect(review.single.oldId, 'album-old');
      // Provisional-only albums stay out of library lists, like today's
      // download-retained ones.
      final liked = await database.libraryDao.watchLikedAlbums().first;
      expect(liked.map((a) => a.id), isNot(contains('album-old')));
      final all = await database.libraryDao.watchAllAlbums().first;
      expect(all.map((a) => a.id), isNot(contains('album-old')));
    }, skip: !sqliteAvailable);

    test('a liked external album with no songs gets no review row and keeps its like', () async {
      await likedParentPromotion(
        likedAlbum: false,
        seedExtra: () => database.libraryDao.upsertProvisionalAlbums([
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-ext',
            name: 'External',
            starred: Value(DateTime.utc(2026, 9, 5)),
            isExternal: const Value(true),
          ),
        ]),
      );
      expect(await pendingRecoveryReviews(database, 1), isEmpty);
      expect(
        (await database.libraryDao.getAlbumById('album-ext'))!.starred,
        isNotNull,
      );
    }, skip: !sqliteAvailable);

    test('an unliked stale album is still deleted', () async {
      await likedParentPromotion(likedAlbum: false);
      expect(await database.libraryDao.getAlbumById('album-old'), isNull);
      expect(await pendingRecoveryReviews(database, 1), isEmpty);
    }, skip: !sqliteAvailable);

    // #1479: a rating is kept and moved like a like. 0 is what Navidrome
    // stores for an unrated album, so it is no rating.
    const renamedFolder = Album(
      id: 'album-new',
      name: 'Retagged',
      artistId: 'artist-1',
      artist: 'Artist',
      year: 2001,
      songCount: 1,
      songs: <Song>[
        Song(
          id: 'song-new',
          title: 'Track',
          albumId: 'album-new',
          artistId: 'artist-1',
        ),
      ],
    );
    const unrelated = Album(
      id: 'album-other',
      name: 'Something Else',
      artistId: 'artist-1',
      artist: 'Artist',
      year: 1999,
      songCount: 3,
      songs: <Song>[
        Song(
          id: 'song-other',
          title: 'Other',
          albumId: 'album-other',
          artistId: 'artist-1',
        ),
      ],
    );

    Future<List<String>> queuedRatings() async => [
      for (final action in await database.starSyncDao.getPendingActions())
        if (action.operation == 'rating') '${action.itemId} ${action.action}',
    ];

    for (final served in <int?>[0, null]) {
      test('a confirmed deletion moves the rating of a renamed-folder album '
          '(new album rated $served)', () async {
        await likedParentPromotion(
          likedAlbum: false,
          albumRating: 4,
          newAlbum: renamedFolder.copyWith(userRating: served),
        );

        Future<void> expectMoved() async {
          expect(await database.libraryDao.getAlbumById('album-old'), isNull);
          expect(
            (await database.libraryDao.getAlbumById('album-new'))!.userRating,
            4,
          );
          expect(await queuedRatings(), ['album-new 4']);
          expect(await pendingRecoveryReviews(database, 1), isEmpty);
        }

        await expectMoved();
        // The server still answers the same.
        await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        await expectMoved();
      }, skip: !sqliteAvailable);
    }

    test(
      'a confirmed deletion lists a rated album when nothing matches',
      () async {
        await likedParentPromotion(
          likedAlbum: false,
          albumRating: 4,
          newAlbum: unrelated,
        );

        Future<void> expectListed() async {
          final album = await database.libraryDao.getAlbumById('album-old');
          expect(album!.isProvisional, isTrue);
          expect(album.userRating, 4);
          final review = await pendingRecoveryReviews(database, 1);
          expect(review.single.oldId, 'album-old');
        }

        await expectListed();
        for (final kind in [
          LibrarySyncPlanKind.deltaReconcile,
          LibrarySyncPlanKind.fullRepair,
        ]) {
          final result = await engine.executeSyncPlan(syncPlanForTest(kind));
          expect(result.status, LibrarySyncStatus.succeeded);
          await expectListed();
        }
      },
      skip: !sqliteAvailable,
    );

    // #1479: a server whose scan status has no `lastScan`, after the user
    // renamed a folder or retagged it. Check for updates must take the
    // snapshot itself. A liked song follows only with a recording MBID.
    const mbid = '33333333-3333-4333-8333-333333333333';
    final renamedWithMbid = renamedFolder.copyWith(
      songs: [renamedFolder.songs.single.copyWith(musicBrainzId: mbid)],
    );
    for (final (label, served, songMbid, liveBefore, albumMoves, songMoves) in [
      (
        'a renamed folder moves every like and rating',
        renamedWithMbid,
        mbid,
        false,
        true,
        true,
      ),
      (
        'a renamed folder lists a song without an MBID',
        renamedFolder,
        null,
        false,
        true,
        false,
      ),
      (
        'a retagged album is kept and listed',
        unrelated,
        null,
        false,
        false,
        false,
      ),
      (
        'a new album an incremental sync added first: listed',
        renamedFolder,
        null,
        true,
        false,
        false,
      ),
    ]) {
      test('without a scan time, $label', () async {
        api.scanStatus = const ScanStatus(scanning: false);
        await likedParentPromotion(
          albumRating: 4,
          likedSong: true,
          songMbid: songMbid,
          newAlbum: served,
          seedExtra: !liveBefore
              ? null
              : () => database.libraryDao.upsertAlbums([
                  AlbumsTableCompanion.insert(
                    serverId: const Value(1),
                    id: 'album-new',
                    name: 'Retagged',
                    artistId: const Value('artist-1'),
                    catalogGeneration: const Value(1),
                  ),
                ]),
          run: () async {
            // A committed library, not a first setup.
            await database.librarySyncDao.writeState(
              LibrarySyncStateTableCompanion(
                serverId: const Value(1),
                currentGeneration: const Value(1),
                providerFingerprint: const Value('https://example.com|1.16.1'),
                lastCheckedAt: Value(DateTime.now()),
                lastAuditAt: Value(DateTime.now()),
                lastAuxiliarySyncedAt: Value(DateTime.now()),
              ),
            );
            return await AdaptiveLibrarySyncCoordinator(
              executor: engine,
              database: database,
              serverConfigRepository: serverConfigRepository,
              networkType: NetworkType.wifi,
              staleAfter: const Duration(hours: 1),
              readHasActivePlayback: () => false,
            ).requestSync(const LibrarySyncRequest.checkForUpdates());
          },
        );
        final album = await database.libraryDao.getAlbumById(
          albumMoves ? 'album-new' : 'album-old',
        );
        expect(album!.starred, isNotNull);
        expect(album.userRating, 4);
        final song = await database.libraryDao.getSongById(
          songMoves ? 'song-new' : 'song-old',
        );
        expect(song!.starred, isNotNull);
        expect(
          {
            for (final review in await pendingRecoveryReviews(database, 1))
              review.oldId,
          },
          {if (!albumMoves) 'album-old', if (!songMoves) 'song-old'},
        );
      }, skip: !sqliteAvailable);
    }

    test('an album rated 0 is removed, not listed', () async {
      await likedParentPromotion(
        likedAlbum: false,
        albumRating: 0,
        newAlbum: unrelated,
      );
      expect(await database.libraryDao.getAlbumById('album-old'), isNull);
      expect(await pendingRecoveryReviews(database, 1), isEmpty);
    }, skip: !sqliteAvailable);

    // The server lists [next] in place of the album it listed before.
    void serve(Album next) {
      api.albumDetails.remove(api.fastPathPages[0]!.first.id);
      api.fastPathPages[0] = [
        next.copyWith(songs: const <Song>[]),
        ...api.fastPathPages[0]!.skip(1),
      ];
      api.albumDetails[next.id] = next;
    }

    Future<void> sync(LibrarySyncPlanKind kind) async {
      final result = await engine.executeSyncPlan(syncPlanForTest(kind));
      expect(result.status, LibrarySyncStatus.succeeded);
    }

    const oldAgain = Album(
      id: 'album-old',
      name: 'Retagged',
      artistId: 'artist-1',
      artist: 'Artist',
      year: 2001,
      songCount: 1,
      userRating: 4,
      songs: <Song>[
        Song(
          id: 'song-old',
          title: 'Track',
          albumId: 'album-old',
          artistId: 'artist-1',
        ),
      ],
    );

    Future<void> seedReview(String disposition) => database.customStatement(
      'INSERT INTO library_recovery_review (server_id, entity_type, old_id, '
      'reason, disposition, created_at, updated_at) '
      "VALUES (1, 'album', 'album-old', 'missingFromCatalog', ?, 0, 0)",
      [disposition],
    );

    Future<List<String>> reviewRows() async => [
      for (final row
          in await database.select(database.libraryRecoveryReviewTable).get())
        if (row.entityType != 'song') '${row.oldId} ${row.disposition}',
    ];

    Future<void> expectHeld(int rating) async {
      expect(
        (await database.libraryDao.getAlbumById('album-old'))?.userRating,
        rating,
      );
      expect(await reviewRows(), ['album-old pending']);
    }

    for (final closed in ['removedFromLiked', 'relinked']) {
      test('a $closed review of a live album does not hide its next '
          'loss', () async {
        await likedParentPromotion(
          likedAlbum: false,
          albumRating: 4,
          newAlbum: unrelated,
          seedExtra: () => seedReview(closed),
        );
        await expectHeld(4);
        await sync(LibrarySyncPlanKind.deltaReconcile);
        await expectHeld(4);
      }, skip: !sqliteAvailable);
    }

    // A library reset holds every album, so the review must already be gone.
    test('an album that returns expires its closed review', () async {
      await likedParentPromotion(
        likedAlbum: false,
        newAlbum: oldAgain,
        seedExtra: () async {
          await seedReview('removedFromLiked');
          await database.customStatement(
            "UPDATE albums SET is_provisional = 1 WHERE id = 'album-old'",
          );
        },
      );
      expect(await reviewRows(), isEmpty);

      await database.customStatement(
        "UPDATE albums SET is_provisional = 1 WHERE id = 'album-old'",
      );
      serve(unrelated);
      await sync(LibrarySyncPlanKind.fullRepair);
      await sync(LibrarySyncPlanKind.deltaReconcile);
      await expectHeld(4);
    }, skip: !sqliteAvailable);

    test('a library reset drops the closed review of a live album', () async {
      await likedParentPromotion(likedAlbum: false, newAlbum: oldAgain);
      // Back through an incremental run, which leaves a closed review.
      await seedReview('removedFromLiked');
      await database.customStatement(
        "INSERT INTO play_history (song_id, played_at) VALUES ('song-old', 0)",
      );
      await database.libraryDao.clearLibraryData();
      serve(unrelated);
      await sync(LibrarySyncPlanKind.fullRepair);
      await sync(LibrarySyncPlanKind.deltaReconcile);
      await expectHeld(4);
    }, skip: !sqliteAvailable);

    test('an album kept for later stays so when it returns', () async {
      await likedParentPromotion(
        likedAlbum: false,
        newAlbum: oldAgain,
        seedExtra: () => seedReview('keptForLater'),
      );
      await sync(LibrarySyncPlanKind.fullRepair);
      expect(await reviewRows(), ['album-old keptForLater']);
    }, skip: !sqliteAvailable);

    for (final closed in ['removedFromLiked', 'keptForLater']) {
      test('a $closed album that stays gone is not listed again', () async {
        await likedParentPromotion(albumRating: 4, newAlbum: unrelated);
        final row = (await pendingRecoveryReviews(database, 1)).single;
        await database.librarySyncDao.setRecoveryReviewDisposition(
          id: row.id,
          disposition: closed,
        );
        if (closed == 'removedFromLiked') {
          await database.starSyncDao.clearSongLikesLocally([
            'album-old',
          ], itemType: 'album');
        }
        await sync(LibrarySyncPlanKind.fullRepair);
        expect(await reviewRows(), ['album-old $closed']);
      }, skip: !sqliteAvailable);
    }

    // #1479: aliases are never removed, so an id that returned still has one.
    test('a rated album whose id went A, B, A is listed when A goes', () async {
      await likedParentPromotion(
        likedAlbum: false,
        albumRating: 4,
        newAlbum: renamedFolder,
      );
      serve(oldAgain.copyWith(userRating: null));
      await sync(LibrarySyncPlanKind.fullRepair);
      serve(unrelated);
      await sync(LibrarySyncPlanKind.fullRepair);
      await expectHeld(4);
      await sync(LibrarySyncPlanKind.deltaReconcile);
      await expectHeld(4);
    }, skip: !sqliteAvailable);

    test(
      'a liked artist whose id went A, B, A is listed when A goes',
      () async {
        const mbid = '22222222-2222-4222-8222-222222222222';
        const returned = Artist(
          id: 'artist-new',
          name: 'Old Artist',
          musicBrainzId: mbid,
        );
        await likedParentPromotion(
          likedArtist: true,
          likedAlbum: false,
          oldArtistMbid: mbid,
          newArtist: returned,
        );
        api.artists.removeWhere((artist) => artist.id == 'artist-new');
        api.artists.add(
          const Artist(
            id: 'artist-old',
            name: 'Old Artist',
            musicBrainzId: mbid,
          ),
        );
        await sync(LibrarySyncPlanKind.fullRepair);
        expect(await database.libraryDao.getArtistById('artist-new'), isNull);
        api.artists.removeWhere((artist) => artist.id == 'artist-old');
        await sync(LibrarySyncPlanKind.fullRepair);
        await sync(LibrarySyncPlanKind.deltaReconcile);
        expect(
          (await database.libraryDao.getArtistById('artist-old'))?.starred,
          isNotNull,
        );
        expect(await reviewRows(), ['artist-old pending']);
      },
      skip: !sqliteAvailable,
    );

    Future<void> removeRating() => database.starSyncDao.setRating(
      itemId: 'album-old',
      itemType: 'album',
      rating: 0,
    );

    test(
      'a queued rating removal follows a gone album to its new id',
      () async {
        await likedParentPromotion(
          likedAlbum: false,
          albumRating: 4,
          newAlbum: renamedFolder.copyWith(userRating: 4),
          seedExtra: removeRating,
        );
        expect(await database.libraryDao.getAlbumById('album-old'), isNull);
        expect(
          (await database.libraryDao.getAlbumById('album-new'))!.userRating,
          isNull,
        );
        expect(await queuedRatings(), ['album-new 0']);
      },
      skip: !sqliteAvailable,
    );

    for (final matched in [true, false]) {
      test(
        'an album kept only for a queued removal is not listed and goes once '
        'it is ${matched ? 'matched' : 'sent'}',
        () async {
          await likedParentPromotion(
            likedAlbum: false,
            albumRating: 4,
            newAlbum: unrelated,
            seedExtra: removeRating,
          );

          Future<void> expectWaiting() async {
            final album = await database.libraryDao.getAlbumById('album-old');
            expect(album?.isProvisional, isTrue);
            expect(await reviewRows(), isEmpty);
            expect(await queuedRatings(), ['album-old 0']);
          }

          await expectWaiting();
          await sync(LibrarySyncPlanKind.deltaReconcile);
          await expectWaiting();

          if (matched) {
            serve(renamedFolder.copyWith(userRating: 4));
            await sync(LibrarySyncPlanKind.fullRepair);
            expect(await queuedRatings(), ['album-new 0']);
          } else {
            for (final action
                in await database.starSyncDao.getPendingActions()) {
              await database.starSyncDao.removeAction(action.id);
            }
            await sync(LibrarySyncPlanKind.deltaReconcile);
          }
          expect(await database.libraryDao.getAlbumById('album-old'), isNull);
        },
        skip: !sqliteAvailable,
      );
    }

    test('a queued song rating removal follows a gone song', () async {
      const mbid = '33333333-3333-4333-8333-333333333333';
      await likedParentPromotion(
        likedAlbum: false,
        newAlbum: renamedFolder.copyWith(
          songs: <Song>[
            renamedFolder.songs.single.copyWith(musicBrainzId: mbid),
          ],
        ),
        seedExtra: () async {
          await database.libraryDao.upsertSongs([
            SongsTableCompanion.insert(
              serverId: const Value(1),
              id: 'song-old',
              title: 'Track',
              recordingMbid: const Value(mbid),
            ),
          ]);
          await database.starSyncDao.setRating(
            itemId: 'song-old',
            itemType: 'song',
            rating: 0,
          );
        },
      );
      expect(await queuedRatings(), ['song-new 0']);
    }, skip: !sqliteAvailable);

    // An incremental run restores the album without a new generation.
    test('a held album that returned leaves Unavailable Items', () async {
      await likedParentPromotion(
        likedAlbum: false,
        albumRating: 4,
        newAlbum: unrelated,
      );
      await expectHeld(4);
      serve(oldAgain);
      await sync(LibrarySyncPlanKind.deltaReconcile);
      expect(
        (await database.libraryDao.getAlbumById('album-old'))!.isProvisional,
        isFalse,
      );
      await sync(LibrarySyncPlanKind.fullRepair);
      expect(await reviewRows(), isEmpty);
    }, skip: !sqliteAvailable);

    test('an old rating of 0 is not queued with a moved like', () async {
      await likedParentPromotion(albumRating: 0);
      await expectLikeMovedToNewAlbum();
      expect(await queuedRatings(), isEmpty);
    }, skip: !sqliteAvailable);

    test(
      'a liked artist re-tagged with the same MBID keeps its like',
      () async {
        const mbid = '22222222-2222-4222-8222-222222222222';
        await likedParentPromotion(
          likedArtist: true,
          likedAlbum: false,
          oldArtistMbid: mbid,
          newArtist: const Artist(
            id: 'artist-new',
            name: 'Old Artist',
            musicBrainzId: mbid,
          ),
        );
        expect(await database.libraryDao.getArtistById('artist-old'), isNull);
        expect(
          (await database.libraryDao.getArtistById('artist-new'))!.starred,
          isNotNull,
        );
        expect(await pendingRecoveryReviews(database, 1), isEmpty);
      },
      skip: !sqliteAvailable,
    );

    test('a liked artist re-tagged by name only waits in review', () async {
      await likedParentPromotion(
        likedArtist: true,
        likedAlbum: false,
        newArtist: const Artist(id: 'artist-new', name: 'Old Artist'),
      );
      final old = await database.libraryDao.getArtistById('artist-old');
      expect(old!.isProvisional, isTrue);
      expect(old.starred, isNotNull);
      final review = await pendingRecoveryReviews(database, 1);
      expect(review.single.entityType, 'artist');
      expect(review.single.oldId, 'artist-old');
    }, skip: !sqliteAvailable);

    test('a held artist that returned leaves Unavailable Items', () async {
      await likedParentPromotion(likedArtist: true, likedAlbum: false);
      expect(await reviewRows(), ['artist-old pending']);
      // What an incremental run writes for it: canonical again, but no new
      // generation. The server then lists it exactly as stored.
      await database.libraryDao.upsertArtists([
        ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-old',
          name: 'Old Artist',
        ),
      ]);
      api.artists.add(
        Artist(
          id: 'artist-old',
          name: 'Old Artist',
          starred: DateTime.utc(2026, 9, 5),
        ),
      );
      await sync(LibrarySyncPlanKind.fullRepair);
      expect(await reviewRows(), isEmpty);
    }, skip: !sqliteAvailable);

    // #1485: a reset must not delete what waits in Unavailable Items.
    group('a library reset', () {
      test('does not move a held like to an album that coexisted', () async {
        await foldedNamePromotion(liveBefore: true);
        await database.libraryDao.clearLibraryData();
        await sync(LibrarySyncPlanKind.fullRepair);
        final held = await database.libraryDao.getAlbumById('album-old');
        expect(held?.starred, isNotNull);
        final reviews = await pendingRecoveryReviews(database, 1);
        expect(reviews.single.oldId, 'album-old');
        expect(
          (await database.libraryDao.getAlbumById('album-new'))!.starred,
          isNull,
        );
      }, skip: !sqliteAvailable);

      final liked = DateTime.utc(2026, 9, 5);
      const songMbid = '33333333-3333-4333-8333-333333333333';
      const albumMbid = '11111111-1111-4111-8111-111111111111';
      const artistMbid = '22222222-2222-4222-8222-222222222222';

      // A song, an album and an artist all leave the server, each with the
      // user's like or rating on it.
      Future<void> vanish({
        bool likedSong = true,
        int? songRating,
        Future<void> Function()? seedMore,
      }) async {
        await likedParentPromotion(
          oldAlbumMbid: albumMbid,
          oldArtistMbid: artistMbid,
          likedArtist: true,
          albumRating: 4,
          newAlbum: unrelated,
          seedExtra: () async {
            await database.libraryDao.upsertSongs([
              SongsTableCompanion.insert(
                serverId: const Value(1),
                id: 'song-old',
                title: 'Track',
                recordingMbid: const Value(songMbid),
                starred: Value(likedSong ? liked : null),
                userRating: Value(songRating),
              ),
            ]);
            await seedMore?.call();
          },
        );
      }

      Future<List<String>> openReviews() async => [
        for (final row
            in await database.select(database.libraryRecoveryReviewTable).get())
          '${row.entityType} ${row.oldId} ${row.disposition}',
      ]..sort();

      Future<void> expectHeld([String disposition = 'pending']) async {
        final song = await database.libraryDao.getSongById('song-old');
        expect(song?.starred, isNotNull);
        expect(song?.serverDeletedAt, isNotNull);
        final album = await database.libraryDao.getAlbumById('album-old');
        expect(album?.starred, isNotNull);
        expect(album?.userRating, 4);
        expect(
          (await database.libraryDao.getArtistById('artist-old'))?.starred,
          isNotNull,
        );
        expect(await openReviews(), [
          'album album-old $disposition',
          'artist artist-old $disposition',
          'song song-old $disposition',
        ]);
      }

      // Everything a normal screen lists, counts or finds.
      Future<Map<String, Set<String>>> views() async {
        final dao = database.libraryDao;
        final counts = await dao.getCatalogCounts();
        return {
          'artists': {for (final a in await dao.watchArtists().first) a.id},
          'likedArtists': {
            for (final a in await dao.watchLikedArtists().first) a.id,
          },
          'albums': {for (final a in await dao.watchAllAlbums().first) a.id},
          'likedAlbums': {
            for (final a in await dao.watchLikedAlbums().first) a.id,
          },
          'likedSongs': {
            for (final s in await dao.watchStarredSongs(limit: 50).first) s.id,
          },
          'songSearch': {
            for (final s in await dao.searchSongsLocal('Track')) s.id,
          },
          'albumSearch': {
            for (final a in await dao.searchAlbumsLocal('Retagged')) a.id,
          },
          'artistSearch': {
            for (final a in await dao.searchArtistsLocal('Old')) a.id,
          },
          'counts': {
            'artists ${counts.artists}',
            'albums ${counts.albums}',
            'songs ${counts.songs}',
          },
        };
      }

      Future<void> expectNothingNewShown(
        Map<String, Set<String>> before,
      ) async {
        final after = await views();
        expect(after['counts'], before['counts']);
        for (final entry in after.entries) {
          expect(
            before[entry.key],
            containsAll(entry.value),
            reason: entry.key,
          );
        }
      }

      for (final disposition in ['pending', 'keptForLater']) {
        test('keeps $disposition items through the rebuild', () async {
          await vanish();
          if (disposition == 'keptForLater') {
            await database.librarySyncDao.keepAllPendingRecoveryReview(1);
          }
          await expectHeld(disposition);
          final before = await views();

          await database.libraryDao.clearLibraryData();
          await sync(LibrarySyncPlanKind.fullRepair);

          await expectHeld(disposition);
          await expectNothingNewShown(before);
        }, skip: !sqliteAvailable);
      }

      test('keeps a song held for its rating alone', () async {
        await vanish(likedSong: false, songRating: 3);
        await database.libraryDao.clearLibraryData();
        await sync(LibrarySyncPlanKind.fullRepair);
        await sync(LibrarySyncPlanKind.deltaReconcile);
        expect(
          (await database.libraryDao.getSongById('song-old'))?.userRating,
          3,
        );
        expect(await openReviews(), contains('song song-old pending'));
      }, skip: !sqliteAvailable);

      test('changes nothing more on later syncs', () async {
        await vanish();
        // An ambiguous match is listed under the live song it could not take.
        await database.librarySyncDao.recordRecoveryReview(
          serverId: 1,
          entityType: 'song',
          oldId: 'song-fill-1',
          reason: 'ambiguousMatch',
        );
        final before = await views();
        await database.libraryDao.clearLibraryData();
        await sync(LibrarySyncPlanKind.fullRepair);
        for (final kind in [
          LibrarySyncPlanKind.deltaReconcile,
          LibrarySyncPlanKind.fullRepair,
          LibrarySyncPlanKind.deltaReconcile,
        ]) {
          await sync(kind);
          final song = await database.libraryDao.getSongById('song-old');
          expect(song?.starred, isNotNull);
          expect(
            (await database.libraryDao.getAlbumById('album-old'))?.userRating,
            4,
          );
          expect(
            (await database.libraryDao.getArtistById('artist-old'))?.starred,
            isNotNull,
          );
          await expectNothingNewShown(before);
        }
        expect(
          (await database.librarySyncDao.getOrCreateState(1))
              .deletionCandidateCount,
          anyOf(isNull, 0),
        );
        final filler = await database.libraryDao.getSongById('song-fill-1');
        expect(filler?.isProvisional, isFalse);
        expect(filler?.serverDeletedAt, isNull);
        expect(await openReviews(), contains('song song-old pending'));
      }, skip: !sqliteAvailable);

      test('lets an item return under the same id', () async {
        await vanish();
        await database.libraryDao.clearLibraryData();
        serve(
          oldAgain.copyWith(
            starred: liked,
            songs: [oldAgain.songs.single.copyWith(starred: liked)],
          ),
        );
        api.artists.add(
          Artist(id: 'artist-old', name: 'Old Artist', starred: liked),
        );
        await sync(LibrarySyncPlanKind.fullRepair);

        final song = await database.libraryDao.getSongById('song-old');
        expect(song?.serverDeletedAt, isNull);
        expect(song?.isProvisional, isFalse);
        expect(song?.starred, isNotNull);
        final album = await database.libraryDao.getAlbumById('album-old');
        expect(album?.isProvisional, isFalse);
        expect(album?.starred, isNotNull);
        final artist = await database.libraryDao.getArtistById('artist-old');
        expect(artist?.isProvisional, isFalse);
        expect(artist?.starred, isNotNull);
        expect(await openReviews(), isEmpty);
        expect(
          await database.libraryDao.searchSongsLocal('Track'),
          hasLength(1),
        );
      }, skip: !sqliteAvailable);

      test('moves the like when an item returns under a new id', () async {
        await vanish();
        await database.libraryDao.clearLibraryData();
        serve(
          renamedFolder.copyWith(
            musicBrainzId: albumMbid,
            songs: [
              renamedFolder.songs.single.copyWith(musicBrainzId: songMbid),
            ],
          ),
        );
        api.artists.add(
          const Artist(
            id: 'artist-new',
            name: 'Old Artist',
            musicBrainzId: artistMbid,
          ),
        );
        await sync(LibrarySyncPlanKind.fullRepair);

        expect(await database.libraryDao.getSongById('song-old'), isNull);
        expect(await database.libraryDao.getAlbumById('album-old'), isNull);
        expect(await database.libraryDao.getArtistById('artist-old'), isNull);
        expect(
          (await database.libraryDao.getSongById('song-new'))?.starred,
          isNotNull,
        );
        expect(
          (await database.libraryDao.getAlbumById('album-new'))?.starred,
          isNotNull,
        );
        expect(
          (await database.libraryDao.getArtistById('artist-new'))?.starred,
          isNotNull,
        );
        expect(await queuedRatings(), ['album-new 4']);
        expect(await openReviews(), isEmpty);
      }, skip: !sqliteAvailable);

      // The playlist was last read with the gone song between two others.
      for (final reset in [false, true]) {
        test('an own server playlist ends up the same '
            '${reset ? 'with' : 'without'} a reset', () async {
          await vanish();
          await database.playlistDao.upsertPlaylists([
            PlaylistsTableCompanion.insert(
              serverId: const Value(1),
              id: 'pl',
              name: 'Mine',
              owner: const Value('alice'),
              songCount: const Value(3),
            ),
          ]);
          await database.playlistDao.replacePlaylistSongs('pl', [
            for (final (i, id) in [
              'song-fill-1',
              'song-old',
              'song-fill-2',
            ].indexed)
              PlaylistSongsTableCompanion.insert(
                playlistId: 'pl',
                songId: id,
                sortOrder: i,
              ),
          ]);
          Future<List<String>> entries() async => [
            for (final row in await (database.select(
              database.playlistSongsTable,
            )..orderBy([(t) => OrderingTerm.asc(t.sortOrder)])).get())
              '${row.sortOrder} ${row.songId}',
          ];

          if (reset) {
            await database.libraryDao.clearLibraryData();
            // Until the playlist is read again, the gone song keeps its place.
            expect(await entries(), ['1 song-old']);
          }

          // The server has dropped the gone song from it by now.
          final served = Playlist(
            id: 'pl',
            name: 'Mine',
            owner: 'alice',
            songCount: 2,
            entries: [
              for (final n in [1, 2])
                api.albumDetails['album-fill-$n']!.songs.single,
            ],
          );
          api.playlists = [served.copyWith(entries: const [])];
          api.playlistDetails['pl'] = served;
          await sync(LibrarySyncPlanKind.fullRepair);
          await engine.hydratePlaylist('pl');

          expect(await entries(), ['0 song-fill-1', '1 song-fill-2']);
          expect(
            (await database.libraryDao.getSongById('song-old'))?.starred,
            isNotNull,
          );
        }, skip: !sqliteAvailable);
      }

      // A playlist header with no song count is never re-read.
      test('keeps a gone song in an own server playlist', () async {
        const playlist = Playlist(id: 'pl', name: 'Mine', owner: 'alice');
        api.playlists = [playlist];
        api.playlistDetails['pl'] = playlist;
        await vanish();
        await database.playlistDao.upsertPlaylists([
          PlaylistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'pl',
            name: 'Mine',
            owner: const Value('alice'),
          ),
        ]);
        await database.playlistDao.replacePlaylistSongs('pl', [
          PlaylistSongsTableCompanion.insert(
            playlistId: 'pl',
            songId: 'song-old',
            sortOrder: 0,
          ),
        ]);
        Future<List<String>> entries() async => [
          for (final row
              in await database.select(database.playlistSongsTable).get())
            '${row.sortOrder} ${row.songId}',
        ];
        await sync(LibrarySyncPlanKind.fullRepair);
        final withoutReset = await entries();
        expect(withoutReset, ['0 song-old']);

        await database.libraryDao.clearLibraryData();
        await sync(LibrarySyncPlanKind.fullRepair);
        expect(await entries(), withoutReset);
      }, skip: !sqliteAvailable);

      // A live album the reset drops and the server lists again.
      const extra = Album(
        id: 'album-extra',
        name: 'Extra',
        artistId: 'artist-1',
        artist: 'Artist',
        songCount: 1,
        songs: <Song>[
          Song(
            id: 'song-extra',
            title: 'Extra',
            albumId: 'album-extra',
            artistId: 'artist-1',
          ),
        ],
      );
      // Same name, artist and year as the held 'album-old'.
      const later = Album(
        id: 'album-later',
        name: 'Retagged',
        artistId: 'artist-1',
        artist: 'Artist',
        year: 2001,
        songCount: 1,
        songs: <Song>[
          Song(
            id: 'song-later',
            title: 'Track',
            albumId: 'album-later',
            artistId: 'artist-1',
          ),
        ],
      );
      void list(Album album) {
        api.albumDetails[album.id] = album;
        api.fastPathPages[0] = [
          ...api.fastPathPages[0]!,
          album.copyWith(songs: const <Song>[]),
        ];
      }

      Future<void> expectLikeNotMoved(String newId) async {
        final held = await database.libraryDao.getAlbumById('album-old');
        expect(held?.starred, isNotNull);
        expect(
          (await database.libraryDao.getAlbumById(newId))!.starred,
          isNull,
        );
        expect(
          (await pendingRecoveryReviews(database, 1)).map((r) => r.oldId),
          ['album-old'],
        );
      }

      test('does not move a held like when an album was opened during '
          'the rebuild', () async {
        await foldedNamePromotion(liveBefore: true);
        await database.libraryDao.clearLibraryData();
        await database.libraryDao.upsertAlbums([
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-extra',
            name: 'Extra',
          ),
        ]);
        list(extra);
        await sync(LibrarySyncPlanKind.fullRepair);
        await expectLikeNotMoved('album-new');
      }, skip: !sqliteAvailable);

      test('does not move a held like after a delta run without the '
          'coexisting album', () async {
        await foldedNamePromotion(liveBefore: true);
        await database.libraryDao.clearLibraryData();
        final listed = api.fastPathPages[0]!;
        api.fastPathPages[0] = const <Album>[];
        list(extra);
        await sync(LibrarySyncPlanKind.deltaReconcile);
        expect(
          (await database.libraryDao.getAlbumById('album-extra'))
              ?.isProvisional,
          isFalse,
        );
        api.fastPathPages[0] = listed;
        list(extra);
        await sync(LibrarySyncPlanKind.fullRepair);
        await expectLikeNotMoved('album-new');
        await sync(LibrarySyncPlanKind.fullRepair);
        await expectLikeNotMoved('album-new');
      }, skip: !sqliteAvailable);

      test('does not move a held like after two resets in a row', () async {
        await foldedNamePromotion(liveBefore: true);
        await database.libraryDao.clearLibraryData();
        await database.libraryDao.clearLibraryData();
        await sync(LibrarySyncPlanKind.fullRepair);
        await expectLikeNotMoved('album-new');
      }, skip: !sqliteAvailable);

      for (final disposition in ['pending', 'keptForLater']) {
        test('moves a $disposition like to an album that appears after the '
            'first rebuild, not to one that coexisted', () async {
          await foldedNamePromotion(liveBefore: true);
          if (disposition == 'keptForLater') {
            await database.librarySyncDao.keepAllPendingRecoveryReview(1);
          }
          await database.libraryDao.clearLibraryData();
          await sync(LibrarySyncPlanKind.fullRepair);
          Future<DateTime?> likeOn(String id) async =>
              (await database.libraryDao.getAlbumById(id))?.starred;
          expect(await likeOn('album-old'), isNotNull);
          expect(await likeOn('album-new'), isNull);
          list(later);
          await sync(LibrarySyncPlanKind.fullRepair);
          expect(await likeOn('album-old'), isNull);
          expect(await likeOn('album-later'), isNotNull);
          expect(await likeOn('album-new'), isNull);
        }, skip: !sqliteAvailable);
      }

      // A parked candidate also ends the run as succeeded.
      Future<void> fullRebuild() async {
        final dao = database.librarySyncDao;
        final before = (await dao.getOrCreateState(1)).currentGeneration;
        await sync(LibrarySyncPlanKind.fullRepair);
        final state = await dao.getOrCreateState(1);
        expect(state.currentGeneration, greaterThan(before));
        expect(state.candidateGeneration, isNull);
        expect(state.deletionCandidateCount, anyOf(isNull, 0));
      }

      // #1485 B2: the open review is the album's, the choice is on a song.
      for (final rating in <int?>[null, 4]) {
        for (final kinds in [
          [LibrarySyncPlanKind.fullRepair, LibrarySyncPlanKind.deltaReconcile],
          [LibrarySyncPlanKind.deltaReconcile, LibrarySyncPlanKind.fullRepair],
        ]) {
          final what = rating == null ? 'liked' : 'rated';
          test('keeps a $what song of a held album through '
              '${kinds.first.name} then ${kinds.last.name}', () async {
            await likedParentPromotion(
              likedAlbum: false,
              newAlbum: unrelated,
              seedExtra: () async {
                await database.libraryDao.upsertSongs([
                  SongsTableCompanion.insert(
                    serverId: const Value(1),
                    id: 'song-mine',
                    title: 'Mine',
                    albumId: const Value('album-old'),
                    artistId: const Value('artist-1'),
                    starred: Value(rating == null ? liked : null),
                    userRating: Value(rating),
                  ),
                ]);
                await database.cacheDao.upsertCachedTrack(
                  CachedTracksTableCompanion.insert(
                    songId: 'song-old',
                    filePath: '/music/song-old.flac',
                    fileSize: 1,
                    format: 'flac',
                    downloadStatus: DownloadStatus.complete,
                    cacheType: CacheType.permanent,
                    lastAccessedAt: liked,
                  ),
                );
              },
            );
            expect(await openReviews(), ['album album-old pending']);

            await database.libraryDao.clearLibraryData();
            for (final kind in kinds) {
              await (kind == LibrarySyncPlanKind.fullRepair
                  ? fullRebuild()
                  : sync(kind));
            }

            final song = await database.libraryDao.getSongById('song-mine');
            expect(song, isNotNull);
            expect(song!.starred, rating == null ? isNotNull : isNull);
            expect(song.userRating, rating);
            expect(
              await openReviews(),
              anyOf(
                contains('song song-mine pending'),
                contains('album album-old pending'),
              ),
            );
            final filler = await database.libraryDao.getSongById('song-fill-1');
            expect(filler?.isProvisional, isFalse);
          }, skip: !sqliteAvailable);
        }
      }

      // #1485 S3: more rows than the large-deletion guard allows.
      final many = [for (var i = 0; i < 501; i++) 'song-many-$i'];
      Future<void> seedMany({String? albumId, DateTime? starred}) =>
          database.libraryDao.upsertSongs([
            for (final id in many)
              SongsTableCompanion.insert(
                serverId: const Value(1),
                id: id,
                title: id,
                albumId: Value(albumId),
                artistId: const Value('artist-1'),
                starred: Value(starred),
              ),
          ]);
      Future<List<SongsTableData>> keptMany() async => [
        for (final song in await database.libraryDao.getSongsByIds(many))
          if (song.serverDeletedAt != null) song,
      ];

      test('a rebuild keeps 501 chosen songs of a held album without '
          'asking', () async {
        await likedParentPromotion(newAlbum: unrelated);
        await seedMany(albumId: 'album-old', starred: liked);
        await database.libraryDao.clearLibraryData();
        await fullRebuild();
        final kept = await keptMany();
        expect(kept, hasLength(501));
        expect(kept.where((song) => song.starred == null), isEmpty);
      }, skip: !sqliteAvailable);

      test('a rebuild keeps 501 played songs the server dropped without '
          'asking', () async {
        await likedParentPromotion(newAlbum: unrelated);
        await seedMany();
        await database.batch(
          (batch) => batch.insertAll(database.playHistoryTable, [
            for (final id in many)
              PlayHistoryTableCompanion.insert(songId: id, playedAt: liked),
          ]),
        );
        await database.libraryDao.clearLibraryData();
        await fullRebuild();
        expect(await keptMany(), hasLength(501));
        expect(
          await database.select(database.playHistoryTable).get(),
          hasLength(501),
        );
      }, skip: !sqliteAvailable);

      test('a full check still holds the loss of 501 live songs', () async {
        await likedParentPromotion(newAlbum: unrelated);
        await seedMany();
        final result = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        expect(result.candidateStatus, 'awaitingDeletionConfirmation');
      }, skip: !sqliteAvailable);

      // #1485 S2: a listed album or artist that is still canonical.
      for (final type in ['album', 'artist']) {
        test(
          'keeps a reviewed $type whose song is in an own playlist',
          () async {
            await vanish(likedSong: false);
            await database.libraryDao.upsertAlbums([
              if (type == 'album')
                AlbumsTableCompanion.insert(
                  serverId: const Value(1),
                  id: 'moved',
                  name: 'Moved',
                ),
            ]);
            await database.libraryDao.upsertArtists([
              if (type == 'artist')
                ArtistsTableCompanion.insert(
                  serverId: const Value(1),
                  id: 'moved',
                  name: 'Moved',
                ),
            ]);
            await database.libraryDao.upsertSongs([
              SongsTableCompanion.insert(
                serverId: const Value(1),
                id: 'song-mine',
                title: 'Mine',
                albumId: Value(type == 'album' ? 'moved' : null),
                artistId: Value(type == 'artist' ? 'moved' : null),
              ),
            ]);
            await database.playlistDao.upsertPlaylists([
              PlaylistsTableCompanion.insert(
                serverId: const Value(1),
                id: 'pl',
                name: 'Mine',
                owner: const Value('alice'),
              ),
            ]);
            await database.playlistDao.replacePlaylistSongs('pl', [
              PlaylistSongsTableCompanion.insert(
                playlistId: 'pl',
                songId: 'song-mine',
                sortOrder: 0,
              ),
            ]);
            await database.librarySyncDao.recordRecoveryReview(
              serverId: 1,
              entityType: type,
              oldId: 'moved',
              reason: 'missingFromCatalog',
            );

            await database.libraryDao.clearLibraryData();
            Future<Object?> parent() => type == 'album'
                ? database.libraryDao.getAlbumById('moved')
                : database.libraryDao.getArtistById('moved');
            expect(await parent(), isNotNull);
            await fullRebuild();
            await sync(LibrarySyncPlanKind.deltaReconcile);

            expect(
              await database.libraryDao.getSongById('song-mine'),
              isNotNull,
            );
            expect(
              await openReviews(),
              anyOf(
                contains('song song-mine pending'),
                contains('$type moved pending'),
              ),
            );
          },
          skip: !sqliteAvailable,
        );
      }

      // #1485 S1: held rows are nothing a busy server scan could delete.
      test(
        'rebuilds while the server scans and only held items remain',
        () async {
          await vanish();
          await database.libraryDao.clearLibraryData();
          api.scanStatus = const ScanStatus(scanning: true, count: 10);
          await sync(LibrarySyncPlanKind.fullRepair);
          expect(
            (await database.libraryDao.getSongById('song-fill-1'))
                ?.isProvisional,
            isFalse,
          );
        },
        skip: !sqliteAvailable,
      );
    });

    // #1454: songs keep their id while their album or artist gets a new one.
    group('relinking moved parents (incremental)', () {
      const incremental = LibrarySyncPlanKind.deltaReconcile;
      const fullRepair = LibrarySyncPlanKind.fullRepair;
      final likedAt = DateTime.utc(2026, 9, 5);

      Album album(
        String id,
        String name,
        List<String> songs, {
        String artist = 'ar',
        bool liked = false,
        int? rating,
      }) => Album(
        id: id,
        name: name,
        artistId: artist,
        artist: artist,
        year: 2001,
        songCount: songs.length,
        duration: 100 * songs.length,
        starred: liked ? likedAt : null,
        userRating: rating,
        songs: [
          for (final song in songs)
            Song(
              id: song,
              title: song,
              album: name,
              albumId: id,
              artistId: artist,
              artist: artist,
              duration: 100,
            ),
        ],
      );

      final fillers = [
        for (var i = 1; i <= 30; i++)
          album('fill-$i', 'F$i', ['fs-$i'], artist: 'fa-$i'),
      ];

      /// Publishes [albums] plus the fillers as the whole server catalog.
      void server(
        List<Album> albums, {
        Set<String> gone = const {},
        List<Album> likedAlbums = const [],
        List<Artist> likedArtists = const [],
        bool withFillers = true,
      }) {
        final all = [...albums, if (withFillers) ...fillers];
        final bare = [for (final a in all) a.copyWith(songs: const <Song>[])];
        final starred = {for (final a in likedArtists) a.id: a.starred};
        final artists = [
          for (final id in {for (final a in all) a.artistId!})
            Artist(
              starred: starred[id],
              id: id,
              name: 'N $id',
              albumCount: bare.where((a) => a.artistId == id).length,
            ),
        ];
        api.fastPathPages[0] = bare;
        api.albumDetails
          ..clear()
          ..addAll({for (final a in all) a.id: a});
        api.artists
          ..clear()
          ..addAll(artists);
        api.artistDetails
          ..clear()
          ..addAll({
            for (final a in artists)
              a.id: a.copyWith(
                albums: bare.where((b) => b.artistId == a.id).toList(),
              ),
          });
        api.notFoundAlbumIds
          ..clear()
          ..addAll(gone);
        api.notFoundArtistIds
          ..clear()
          ..addAll(gone);
        api.albumErrors.clear();
        api.artistErrors.clear();
        api.indexes = Indexes(
          lastModified: DateTime.now(),
          indexes: [IndexesIndex(name: 'A', artists: artists)],
        );
        api.starredContent = StarredContent(
          albums: likedAlbums,
          artists: likedArtists,
        );
      }

      Future<LibrarySyncState> run(LibrarySyncPlanKind kind) {
        api.calls.clear();
        return engine.executeSyncPlan(syncPlanForTest(kind));
      }

      group('hidden songs are listed (#1481)', () {
        Song song(
          String id,
          String albumId, {
          bool liked = false,
          int? rating,
          String? mbid,
        }) => Song(
          id: id,
          title: mbid ?? id,
          album: 'N $albumId',
          albumId: albumId,
          artistId: 'ar',
          artist: 'ar',
          duration: 100,
          musicBrainzId: mbid,
          starred: liked ? likedAt : null,
          userRating: rating,
        );

        Album of(String id, List<Song> songs) =>
            album(id, 'N $id', const []).copyWith(
              songCount: songs.length,
              duration: 100 * songs.length,
              songs: songs,
            );

        final s1 = song('s1', 'a', liked: true);
        final s2 = song('s2', 'a');
        final other = of('b', [song('t1', 'b')]);

        Future<void> check([LibrarySyncPlanKind kind = incremental]) async {
          final state = await run(kind);
          expect(state.status, LibrarySyncStatus.succeeded);
        }

        /// [albums] become the server catalog; no check runs yet.
        void offer(List<Album> albums) {
          server(albums);
          api.starredContent = StarredContent(
            songs: [
              for (final a in albums)
                for (final s in a.songs)
                  if (s.starred != null) s,
            ],
          );
        }

        Future<void> publish(
          List<Album> albums, [
          LibrarySyncPlanKind kind = incremental,
        ]) async {
          offer(albums);
          await check(kind);
        }

        Future<void> seedSongs(List<Song> songs) async {
          await saveSession();
          await publish([of('a', songs), other], fullRepair);
        }

        /// Every song listed in Unavailable Items.
        Future<Map<String, String>> entries() async => {
          for (final row
              in await database
                  .select(database.libraryRecoveryReviewTable)
                  .get())
            if (row.entityType == 'song') row.oldId: row.disposition,
        };

        Future<SongsTableData?> row(String id) =>
            database.libraryDao.getSongById(id);

        /// What a build without the listing left behind.
        Future<void> hide(String id) => database.customStatement(
          'UPDATE songs SET album_id = NULL, artist_id = NULL, '
          "server_deleted_at = 1, catalog_availability = 'confirmedMissing' "
          'WHERE id = ?',
          [id],
        );

        Future<void> addEntry(String id, String disposition) =>
            database.customStatement(
              'INSERT INTO library_recovery_review (server_id, entity_type, '
              'old_id, reason, disposition, created_at, updated_at) '
              "SELECT id, 'song', ?, 'missingFromCatalog', ?, 0, 0 "
              'FROM server_config',
              [id, disposition],
            );

        /// Old song id to its offered replacements, for `ambiguousMatch`.
        Future<Map<String, Set<String>>> ambiguous() async => {
          for (final row
              in await database
                  .select(database.libraryRecoveryReviewTable)
                  .get())
            if (row.entityType == 'song' && row.reason == 'ambiguousMatch')
              row.oldId: {
                ...((jsonDecode(row.candidateJson!)
                            as Map<String, dynamic>)['candidateIds']
                        as List<dynamic>)
                    .cast<String>(),
              },
        };

        Song copy(String id, {bool liked = false, int? rating}) =>
            song(id, 'a', liked: liked, rating: rating).copyWith(title: 'T');

        test('two old copies of one song: each is listed, never the live song '
            '(#1527)', () async {
          await seedSongs([copy('o1', liked: true), copy('o2', rating: 4), s2]);
          final catalog = [
            of('a', [copy('n1'), s2]),
            other,
          ];
          await publish(catalog, fullRepair);
          expect(await ambiguous(), {
            'o1': {'n1'},
            'o2': {'n1'},
          });
          final first = await database
              .select(database.libraryRecoveryReviewTable)
              .get();
          expect(first.map((r) => r.savedTitle), ['T', 'T']);
          expect(first.map((r) => r.savedSubtitle), ['ar', 'ar']);
          await check(fullRepair);
          expect(await ambiguous(), {
            'o1': {'n1'},
            'o2': {'n1'},
          });
          expect(
            await database.select(database.libraryRecoveryReviewTable).get(),
            hasLength(2),
          );
        });

        test('an old copy without a like or rating has no entry', () async {
          await seedSongs([copy('o1', liked: true), copy('o2'), s2]);
          // Downloaded, so it is kept, but neither liked nor rated.
          await database.customStatement(
            "UPDATE songs SET is_provisional = 1 WHERE id IN ('o1', 'o2')",
          );
          await database.customStatement(
            'INSERT INTO cached_tracks (song_id, file_path, file_size, format, '
            'cache_type, download_status, last_accessed_at) '
            "VALUES ('o2', '/x', 1, 'mp3', 'permanent', 'complete', 0)",
          );
          await publish([
            of('a', [copy('n1'), s2]),
            other,
          ], fullRepair);
          expect(await row('o2'), isNotNull);
          expect(await ambiguous(), {
            'o1': {'n1'},
          });
        });

        test(
          'two songs contesting one old copy: one entry naming both',
          () async {
            await seedSongs([song('o1', 'a', liked: true, mbid: 'm'), s2]);
            await publish([
              of('a', [
                song('n1', 'a', mbid: 'm'),
                song('n2', 'a', mbid: 'm'),
                s2,
              ]),
              other,
            ], fullRepair);
            expect(await ambiguous(), {
              'o1': {'n1', 'n2'},
            });
          },
        );

        test('two old copies of one recording are each listed', () async {
          await seedSongs([
            song('o1', 'a', liked: true, mbid: 'm'),
            song('o2', 'a', liked: true, mbid: 'm'),
            s2,
          ]);
          await publish([
            of('a', [song('n1', 'a', mbid: 'm'), s2]),
            other,
          ], fullRepair);
          expect(await ambiguous(), {
            'o1': {'n1'},
            'o2': {'n1'},
          });
        });

        /// Two rated copies in album z (a like would be revived by the
        /// starred list), then a library reset. The server now also has a
        /// compilation copy of the same recording.
        Future<void> resetTwins(List<Song> z) async {
          final o1 = song('o1', 'z', rating: 4, mbid: 'm');
          final o2 = song('o2', 'z', rating: 4, mbid: 'm');
          await saveSession();
          await publish([
            of('z', [o1, o2]),
            of('a', [s2]),
            other,
          ], fullRepair);
          // History is what a reset keeps a row for.
          await database.customStatement(
            'INSERT INTO play_history (song_id, played_at) '
            "VALUES ('o1', 1), ('o2', 2)",
          );
          await database.libraryDao.clearLibraryData();
          offer([
            of('z', z.isEmpty ? [o1, o2] : z),
            of('a', [s2, song('comp', 'a', mbid: 'm')]),
            other,
          ]);
        }

        test('a song waiting for its rebuild has no entry', () async {
          await resetTwins(const []);
          api.albumErrors['z'] = const SubsonicConnectionException('down');
          final state = await run(fullRepair);
          expect(state.catalogPublishedThisRun, isTrue);
          expect((await row('o1'))!.isProvisional, isTrue);
          expect((await row('o1'))!.serverDeletedAt, isNull);
          expect(await ambiguous(), isEmpty);
          expect(state.ambiguousMatchCount, 0);
          api.albumErrors.clear();
          await check(fullRepair);
          expect(await ambiguous(), isEmpty);
          expect((await row('o1'))!.isProvisional, isFalse);
        });

        test('a rebuilt song that is gone has an entry with candidates, '
            'and Sync settings counts each one', () async {
          await resetTwins([song('z9', 'z')]);
          final state = await run(fullRepair);
          expect((await row('o1'))!.serverDeletedAt, isNotNull);
          expect(await ambiguous(), {
            'o1': {'comp'},
            'o2': {'comp'},
          });
          expect(state.ambiguousMatchCount, 2);
        });

        test('an ambiguous match of an unchosen copy is not counted', () async {
          await seedSongs([copy('o1'), s2]);
          // Downloaded, so it is kept and matched, but not chosen.
          await database.customStatement(
            "UPDATE songs SET is_provisional = 1 WHERE id = 'o1'",
          );
          await database.customStatement(
            'INSERT INTO cached_tracks (song_id, file_path, file_size, format, '
            'cache_type, download_status, last_accessed_at) '
            "VALUES ('o1', '/x', 1, 'mp3', 'permanent', 'complete', 0)",
          );
          offer([
            of('a', [copy('n1'), copy('n2'), s2]),
            other,
          ]);
          final state = await run(fullRepair);
          expect(await ambiguous(), isEmpty);
          expect(state.ambiguousMatchCount, 0);
        });

        test('a playlist-only old copy keeps its candidates', () async {
          await seedSongs([song('o1', 'a', mbid: 'm'), s2]);
          final owner =
              (await database.select(database.serverConfigTable).getSingle())
                  .username;
          await database
              .into(database.playlistsTable)
              .insert(
                PlaylistsTableCompanion.insert(
                  serverId: const Value(1),
                  id: 'p',
                  name: 'P',
                  owner: Value(owner),
                ),
              );
          await database.customStatement(
            'INSERT INTO playlist_songs (playlist_id, song_id, sort_order) '
            "VALUES ('p', 'o1', 0)",
          );
          await publish([
            of('a', [
              song('n1', 'a', mbid: 'm'),
              song('n2', 'a', mbid: 'm'),
              s2,
            ]),
            other,
          ], fullRepair);
          expect(await ambiguous(), {
            'o1': {'n1', 'n2'},
          });
        });

        test('the stored candidates of one entry are capped', () async {
          await seedSongs([song('o1', 'a', liked: true, mbid: 'm'), s2]);
          await publish([
            of('a', [
              for (var i = 0; i < 30; i++) song('n$i', 'a', mbid: 'm'),
              s2,
            ]),
            other,
          ], fullRepair);
          expect((await ambiguous())['o1'], hasLength(25));
        });

        test('a contested song the server still lists has no entry', () async {
          await seedSongs([s2]);
          final listed = song('x', 'zz', liked: true, mbid: 'm');
          await database.libraryDao.upsertProvisionalSongs([
            SongsTableCompanion.insert(
              serverId: const Value(1),
              id: 'x',
              title: 'm',
              recordingMbid: const Value('m'),
              starred: Value(likedAt),
            ),
          ]);
          api.bulkSongPages[0] = [listed];
          await publish([
            of('a', [song('n1', 'a', mbid: 'm'), song('n2', 'a', mbid: 'm')]),
            other,
          ], fullRepair);
          expect(api.calls, contains(startsWith('searchSongsPage')));
          expect((await row('x'))!.isProvisional, isTrue);
          expect(await ambiguous(), isEmpty);
        });

        test('a liked song without an album has no entry', () async {
          await seedSongs([s2]);
          offer([
            of('a', [song('n1', 'a', mbid: 'm'), song('n2', 'a', mbid: 'm')]),
            of('z', [song('x', 'z', liked: true, mbid: 'm')]),
            other,
          ]);
          await engine.syncStarredContent();
          await database.customStatement(
            "UPDATE songs SET album_id = NULL WHERE id = 'x'",
          );
          offer([
            of('a', [song('n1', 'a', mbid: 'm'), song('n2', 'a', mbid: 'm')]),
            other,
          ]);
          final state = await run(fullRepair);
          expect(state.catalogPublishedThisRun, isTrue);
          expect((await row('x'))!.serverDeletedAt, isNull);
          expect(await ambiguous(), isEmpty);
        });

        test('a liked song in an unread album has no entry', () async {
          await seedSongs([s2]);
          offer([
            of('a', [song('n1', 'a', mbid: 'm'), song('n2', 'a', mbid: 'm')]),
            of('z', [song('x', 'z', liked: true, mbid: 'm')]),
            other,
          ]);
          api.albumErrors['z'] = const SubsonicConnectionException('down');
          await engine.syncStarredContent();
          expect((await row('x'))!.isProvisional, isTrue);
          final state = await run(fullRepair);
          expect(state.catalogPublishedThisRun, isTrue);
          expect((await row('x'))!.isProvisional, isTrue);
          expect(await ambiguous(), isEmpty);
        });

        test('a liked-list song sharing a recording with a library song gives '
            'the library song no entry (#1502)', () async {
          await seedSongs([song('l', 'a', mbid: 'm'), s2]);
          await database.libraryDao.upsertProvisionalSongs([
            SongsTableCompanion.insert(
              serverId: const Value(1),
              id: 'x',
              title: 'm',
              recordingMbid: const Value('m'),
              starred: Value(likedAt),
            ),
          ]);
          await publish([
            of('a', [song('l', 'a', mbid: 'm'), s2]),
            of('c', [song('x', 'c', liked: true, mbid: 'm')]),
            other,
          ], fullRepair);
          expect((await row('x'))!.isProvisional, isFalse);
          expect(
            await database.select(database.libraryRecoveryReviewTable).get(),
            isEmpty,
          );
        });

        for (final disposition in ['pending', 'keptForLater']) {
          test('a $disposition entry an older build wrote for a live song is '
              'removed', () async {
            await seedSongs([s1, s2]);
            await database.customStatement(
              'INSERT INTO library_recovery_review (server_id, entity_type, '
              'old_id, reason, disposition, created_at, updated_at) '
              "SELECT id, 'song', 's1', 'ambiguousMatch', ?, 0, 0 "
              'FROM server_config',
              [disposition],
            );
            await check(fullRepair);
            expect(await ambiguous(), isEmpty);
          });
        }

        test('a held removal lists no replacements yet', () async {
          await seedSongs([copy('o1', liked: true), copy('o2'), s2]);
          final extra = [
            for (var i = 0; i < 60; i++) of('m$i', [song('ms$i', 'm$i')]),
          ];
          await publish([
            of('a', [copy('o1', liked: true), copy('o2'), s2]),
            ...extra,
          ], fullRepair);
          await publish([
            of('a', [copy('n1'), s2]),
          ], fullRepair);
          expect(
            (await database.librarySyncDao.getOrCreateState(
              (await database.select(database.serverConfigTable).getSingle())
                  .id,
            )).deletionCandidateCount,
            greaterThan(0),
          );
          expect((await row('o1'))!.serverDeletedAt, isNull);
          expect(await ambiguous(), isEmpty);
        });

        test('a liked song its album no longer lists', () async {
          await seedSongs([s1, s2]);
          await publish([
            of('a', [s2]),
            other,
          ]);
          expect((await row('s1'))!.serverDeletedAt, isNotNull);
          expect((await row('s1'))!.starred, isNotNull);
          expect(await entries(), isEmpty);
          await check(fullRepair);
          expect(await entries(), {'s1': 'pending'});
          await check();
          expect(await entries(), {'s1': 'pending'});
        });

        test(
          'rated and playlist songs, not an unowned or 0-rated one',
          () async {
            await seedSongs([
              song('s1', 'a', rating: 4),
              s2,
              song('s3', 'a', rating: 0),
              song('s4', 'a'),
              song('s5', 'a'),
            ]);
            await database
                .into(database.playlistsTable)
                .insert(
                  PlaylistsTableCompanion.insert(
                    id: 'p',
                    name: 'P',
                    isLocal: const Value(true),
                  ),
                );
            await database.customStatement(
              'INSERT INTO playlist_songs (playlist_id, song_id, sort_order) '
              "VALUES ('p', 's4', 0)",
            );
            for (final id in ['s1', 's3', 's4', 's5']) {
              await hide(id);
            }
            await publish([
              of('a', [s2]),
              other,
            ], fullRepair);
            expect((await entries()).keys, unorderedEquals(['s1', 's4']));
          },
        );

        for (final kind in [incremental, fullRepair]) {
          test('hidden by an older build, ${kind.name}', () async {
            await seedSongs([s1, s2]);
            await hide('s1');
            await publish([
              of('a', [s2]),
              other,
            ], kind);
            expect(
              await entries(),
              kind == fullRepair ? {'s1': 'pending'} : isEmpty,
            );
          });
        }

        test(
          'a rated provisional song is not swept before it is listed',
          () async {
            await seedSongs([song('s1', 'a', rating: 4), s2]);
            await hide('s1');
            await database.customStatement(
              "UPDATE songs SET is_provisional = 1 WHERE id = 's1'",
            );
            await publish([
              of('a', [s2]),
              other,
            ]);
            expect((await row('s1'))?.userRating, 4);
            expect(await entries(), isEmpty);
            await publish([
              of('a', [s2]),
              other,
            ], fullRepair);
            expect((await row('s1'))?.userRating, 4);
            expect(await entries(), {'s1': 'pending'});
          },
        );

        test('a kept row not yet reconfirmed keeps its entry', () async {
          await seedSongs([song('s1', 'a', rating: 4), s2]);
          await hide('s1');
          await addEntry('s1', 'pending');
          // Revived without being confirmed, then kept by a library reset.
          await database.customStatement(
            'UPDATE songs SET is_provisional = 1, server_deleted_at = NULL, '
            "catalog_availability = 'pendingRebuild' WHERE id = 's1'",
          );
          await publish([
            of('a', [s2]),
            other,
          ]);
          expect((await row('s1'))?.userRating, 4);
          expect(await entries(), {'s1': 'pending'});
        });

        test('a download and an external song stay out', () async {
          await seedSongs([s1, song('s3', 'a', liked: true), s2]);
          await hide('s1');
          await hide('s3');
          await database.customStatement(
            'INSERT INTO cached_tracks (song_id, file_path, file_size, format, '
            'cache_type, download_status, last_accessed_at) '
            "VALUES ('s1', '/x', 1, 'mp3', 'permanent', 'complete', 0)",
          );
          await database.customStatement(
            "UPDATE songs SET is_external = 1 WHERE id = 's3'",
          );
          await publish([
            of('a', [s2]),
            other,
          ], fullRepair);
          expect(await entries(), isEmpty);
        });

        test('a same-id move within one run has no entry', () async {
          await seedSongs([s1, s2]);
          await publish([
            of('a', [s2]),
            for (var i = 0; i < 8; i++) of('m$i', [song('ms$i', 'm$i')]),
            of('z', [song('s1', 'z', liked: true)]),
            other,
          ]);
          // The old album was applied on its own: s1 was hidden for a while.
          expect(
            await database
                .customSelect(
                  'SELECT 1 FROM library_sync_operation_ledger '
                  "WHERE operation = 'albumReconciliation'",
                )
                .get(),
            isNotEmpty,
          );
          expect((await row('s1'))!.albumId, 'z');
          expect((await row('s1'))!.serverDeletedAt, isNull);
          expect((await row('s1'))!.starred, isNotNull);
          expect(await entries(), isEmpty);
        });

        test('a same-id move seen over two runs loses its entry', () async {
          await seedSongs([s1, s2]);
          await publish([
            of('a', [s2]),
            other,
          ], fullRepair);
          expect(await entries(), {'s1': 'pending'});
          await publish([
            of('a', [s2]),
            of('c', [song('s1', 'c', liked: true)]),
            other,
          ]);
          expect((await row('s1'))!.serverDeletedAt, isNull);
          expect((await row('s1'))!.catalogAvailability, isNull);
          expect((await row('s1'))!.starred, isNotNull);
          expect(await entries(), isEmpty);
          await check();
          expect(await entries(), isEmpty);
        });

        test('an entry goes when its song is relinked by hydration', () async {
          await seedSongs([song('s1', 'a', liked: true, mbid: 'mbid'), s2]);
          await hide('s1');
          await addEntry('s1', 'pending');
          await publish([
            of('a', [s2]),
            of('c', [song('n1', 'c', mbid: 'mbid')]),
            other,
          ]);
          expect(await row('s1'), isNull);
          expect((await row('n1'))!.starred, isNotNull);
          expect(await entries(), isEmpty);
        });

        test('an entry goes when its song is back', () async {
          await seedSongs([s1, s2]);
          await hide('s1');
          await addEntry('s1', 'pending');
          await publish([
            of('a', [s1, s2, song('s3', 'a')]),
            other,
          ]);
          expect((await row('s1'))!.serverDeletedAt, isNull);
          expect(await entries(), isEmpty);
        });

        /// An app update resets the library before the first catalog run.
        Future<void> reset() =>
            LibraryCacheResetService(database: database).reset();

        test(
          'a library reset keeps hidden chosen songs to be listed',
          () async {
            await seedSongs([
              song('s1', 'a', liked: true),
              s2,
              song('s3', 'a', rating: 4),
              song('s4', 'a'),
              song('s5', 'a', rating: 0),
              song('s6', 'a'),
            ]);
            await database
                .into(database.playlistsTable)
                .insert(
                  PlaylistsTableCompanion.insert(
                    serverId: const Value(1),
                    id: 'p',
                    name: 'P',
                    owner: const Value('alice'),
                  ),
                );
            await database.customStatement(
              'INSERT INTO playlist_songs (playlist_id, song_id, sort_order) '
              "VALUES ('p', 's4', 0)",
            );
            for (final id in ['s1', 's3', 's4', 's5', 's6']) {
              await hide(id);
            }
            // As an older build's reset left one.
            await database.customStatement(
              "UPDATE songs SET is_provisional = 1 WHERE id = 's3'",
            );
            await reset();
            // Playing a stored copy before the first catalog run is no proof
            // that the server has it.
            await database.libraryDao.upsertProvisionalSongs([
              SongsTableCompanion.insert(
                serverId: const Value(1),
                id: 's3',
                title: 's3',
              ),
            ]);
            expect((await row('s3'))?.serverDeletedAt, isNotNull);
            // The rolling cache runs this clean-up whenever it trims.
            await database.songIdentityDao
                .garbageCollectUnreferencedProvisionalMetadata();
            expect((await row('s1'))?.starred, isNotNull);
            expect((await row('s3'))?.userRating, 4);
            expect(await row('s4'), isNotNull);
            expect(await row('s5'), isNull);
            expect(await row('s6'), isNull);

            await publish([
              of('a', [s2]),
              other,
            ], fullRepair);
            expect((await entries()).keys, unorderedEquals(['s1', 's3', 's4']));
            expect((await row('s3'))?.userRating, 4);
          },
        );

        for (final disposition in ['keptForLater', 'removedFromLiked']) {
          test('a $disposition entry is not reopened by a reset', () async {
            await seedSongs([s1, s2]);
            await hide('s1');
            await addEntry('s1', disposition);
            await reset();
            await publish([
              of('a', [s2]),
              other,
            ], fullRepair);
            expect((await row('s1'))?.starred, isNotNull);
            expect(await entries(), {'s1': disposition});
          });
        }

        test('a starred sync before the first catalog run', () async {
          await seedSongs([s1, s2]);
          await hide('s1');
          await reset();
          api.starredContent = const StarredContent();
          api.notFoundSongIds.add('s1');
          for (var i = 0; i < 3; i++) {
            await engine.executeSyncPlan(
              syncPlanForTest(
                LibrarySyncPlanKind.targetedHydration,
                target: const LibrarySyncTarget.starred(),
              ),
            );
          }
          server([
            of('a', [s2]),
            other,
          ]);
          await check(fullRepair);
          expect((await row('s1'))?.starred, isNotNull);
          expect(await entries(), {'s1': 'pending'});
        });

        test('a kept hidden song the server lists again is live', () async {
          await seedSongs([s1, s2]);
          await hide('s1');
          await reset();
          await publish([
            of('a', [s1, s2]),
            other,
          ], fullRepair);
          final back = (await row('s1'))!;
          expect(back.serverDeletedAt, isNull);
          expect(back.catalogAvailability, isNull);
          expect(back.isProvisional, isFalse);
          expect(back.starred, isNotNull);
          expect(await entries(), isEmpty);
        });

        test('a kept hidden song moves to its new copy', () async {
          await seedSongs([song('s1', 'a', liked: true, mbid: 'mbid'), s2]);
          await hide('s1');
          await reset();
          await publish([
            of('a', [s2]),
            of('c', [song('n1', 'c', mbid: 'mbid')]),
            other,
          ], fullRepair);
          expect(await row('s1'), isNull);
          expect((await row('n1'))!.starred, isNotNull);
          expect(await entries(), isEmpty);
        });

        /// A retag: every album is read again in one incremental check, in
        /// batches, so an old song of a later batch is hidden only after the
        /// run's first matching pass read its old songs.
        for (final (newAlbums, then) in [
          (false, null),
          (true, null),
          (false, 'a check'),
          (true, 'a check'),
          (true, 'a full check'),
          (true, 'a full check that publishes nothing'),
        ]) {
          for (final withMbid in [true, false]) {
            test(
              'new song ids${newAlbums ? ' in new albums' : ''} are not '
              'listed, recording MBID $withMbid'
              '${then == null ? '' : ', after an interrupted check and $then'}',
              () async {
                const n = 40;
                Song copy(int i, String id, String albumId) =>
                    song(id, albumId, mbid: withMbid ? 'm$i' : null).copyWith(
                      title: 'T$i',
                      // Without an MBID the album name is part of the match.
                      album: 'N q$i',
                    );
                await saveSession();
                await publish([
                  for (var i = 0; i < n; i++)
                    of('q$i', [
                      copy(i, 'o$i', 'q$i').copyWith(starred: likedAt),
                      song('x$i', 'q$i'),
                    ]),
                ], fullRepair);

                offer([
                  for (var i = 0; i < n; i++)
                    if (newAlbums) ...[
                      of('q$i', [song('x$i', 'q$i')]),
                      of('z$i', [
                        copy(i, 'n$i', 'z$i'),
                      ]).copyWith(name: 'N q$i'),
                    ] else
                      of('q$i', [
                        copy(i, 'n$i', 'q$i'),
                        song('x$i', 'q$i'),
                        song('y$i', 'q$i'),
                      ]),
                ]);
                if (then != null) {
                  final last = newAlbums ? 'z${n - 1}' : 'q${n - 1}';
                  final served = api.albumDetails[last]!;
                  api.albumErrors[last] = const SyncCancelledException();
                  expect(
                    (await run(incremental)).status,
                    isNot(LibrarySyncStatus.succeeded),
                  );
                  api.albumErrors.clear();
                  api.albumDetails[last] = served;
                }
                if (then == 'a full check that publishes nothing') {
                  api.scanStatus = const ScanStatus(scanning: true, count: 10);
                  expect(
                    (await run(fullRepair)).catalogPublishedThisRun,
                    isFalse,
                  );
                } else {
                  await check(
                    then == 'a full check' ? fullRepair : incremental,
                  );
                }

                expect(await entries(), isEmpty);
                api.scanStatus = const ScanStatus(scanning: false, count: 10);
                await check(fullRepair);
                expect(await entries(), isEmpty);
                for (var i = 0; i < n; i++) {
                  expect((await row('n$i'))?.starred, isNotNull, reason: 'n$i');
                  expect(await row('o$i'), isNull, reason: 'o$i');
                }
              },
            );
          }
        }

        test('a later batch still lists what is gone or ambiguous', () async {
          const n = 40;
          await saveSession();
          await publish([
            for (var i = 0; i < n; i++)
              of('q$i', [
                if (i == 30) song('gone', 'q$i', liked: true),
                if (i == 32) song('old', 'q$i', liked: true, mbid: 'dup'),
                song('x$i', 'q$i'),
                song('y$i', 'q$i'),
              ]),
          ], fullRepair);

          // Two songs claim `old`, in albums far apart: more new ids between
          // them than the matching reads at once.
          await publish([
            for (var i = 0; i < n; i++)
              of('q$i', [
                if (i == 20) song('n1', 'q$i', mbid: 'dup'),
                if (i == 39) song('n2', 'q$i', mbid: 'dup'),
                for (final id in ['x', 'y', 'z', 'w']) song('$id$i', 'q$i'),
              ]),
          ]);

          expect(await entries(), isEmpty);
          await check(fullRepair);
          expect(await entries(), {'gone': 'pending', 'old': 'pending'});
          expect((await row('old'))?.starred, isNotNull);
          expect((await row('n1'))?.starred, isNull);
          expect((await row('n2'))?.starred, isNull);
        });

        /// Liked `s1` in album `a`; album `b` holds two other songs. Its counts
        /// stay when one is replaced, so a check does not read `b` again.
        Future<void> seedTwoInB() async {
          await seedSongs([song('s1', 'a', liked: true, mbid: 'm'), s2]);
          await publish([
            of('a', [song('s1', 'a', liked: true, mbid: 'm'), s2]),
            of('b', [song('t1', 'b'), song('t2', 'b')]),
          ], fullRepair);
        }

        for (final (name, bring) in [
          ('a playlist', () => engine.hydratePlaylist('p')),
          ('an album hydration', () => engine.hydrateAlbum('b')),
        ]) {
          for (final kind in [incremental, fullRepair]) {
            test(
              'a copy $name brought in before ${kind.name} is matched',
              () async {
                await seedTwoInB();
                final n1 = song('n1', 'b', mbid: 'm');
                offer([
                  of('a', [s2]),
                  of('b', [song('t1', 'b'), n1]),
                ]);
                api.playlistDetails['p'] = Playlist(
                  id: 'p',
                  name: 'P',
                  songCount: 1,
                  entries: [n1],
                );
                // The old song is still live, so nothing can match yet.
                await bring();
                expect((await row('n1'))!.isProvisional, isFalse);
                expect((await row('s1'))!.serverDeletedAt, isNull);
                api.albumDetails['a'] = of('a', [s2]);

                await check(kind);
                expect(await entries(), isEmpty);
                await check(fullRepair);

                expect(await entries(), isEmpty);
                expect((await row('n1'))!.starred, isNotNull);
                expect(await row('s1'), isNull);
              },
            );
          }
        }

        // A starred sync stores an unseen favorite as reference metadata, not
        // as a library song. A full check keeps it out of the matching for a
        // song hidden before it (accepted limit): listed once, then relinked.
        for (final kind in [incremental, fullRepair]) {
          test('a copy only a starred sync brought in, ${kind.name}', () async {
            await seedTwoInB();
            final n1 = song('n1', 'b', liked: true, mbid: 'm');
            offer([
              of('a', [s2]),
              of('b', [song('t1', 'b'), n1]),
            ]);
            await engine.syncStarredContent();
            expect((await row('n1'))!.isProvisional, isTrue);

            Future<void> likesIntact() async {
              expect((await row('n1'))!.starred, isNotNull);
              expect(await database.starSyncDao.getPendingActions(), isEmpty);
            }

            await check(kind);

            expect(await entries(), isEmpty);
            await likesIntact();
            if (kind == incremental) {
              // s1 is hidden already when the first full check starts.
              await check(fullRepair);
              expect(await entries(), {'s1': 'pending'});
              expect((await row('s1'))!.starred, isNotNull);
              await likesIntact();
              await check(fullRepair);
              expect(await entries(), isEmpty);
            }
            await likesIntact();
            expect(await row('s1'), isNull);
          });
        }

        // The late identity pass must take no rival away from the first one:
        // each of these once moved a like to what may be another edition.
        Future<void> expectNotMoved(String old, String candidate) async {
          expect((await row(old))?.starred, isNotNull);
          expect((await row(candidate))!.starred, isNull);
          expect(await database.songIdentityDao.getAliases(), isEmpty);
          expect(await database.starSyncDao.getPendingActions(), isEmpty);
        }

        test('an unread liked copy does not send the like elsewhere', () async {
          final h = song('h', 'a', liked: true, mbid: 'm');
          // `g` goes missing in the checked run, so its late pass runs.
          final g = song('g', 'a', liked: true);
          await seedSongs([s2, g]);
          await publish([
            of('a', [s2, h, g]),
            other,
          ], fullRepair);
          await hide('h');
          offer([
            of('a', [s2]),
            of('b', [song('t1', 'b'), song('c1', 'b', mbid: 'm')]),
            of('z', [song('c2', 'z', liked: true, mbid: 'm')]),
          ]);
          api.albumErrors['z'] = const SubsonicConnectionException('down');
          await engine.syncStarredContent();

          expect((await run(fullRepair)).catalogPublishedThisRun, isTrue);
          await expectNotMoved('h', 'c1');
          api.albumErrors.clear();
          await check(fullRepair);
          await expectNotMoved('h', 'c1');
        });

        test('two old rows of one song stay ambiguous', () async {
          await seedSongs([
            song('s1', 'a', liked: true, mbid: 'm'),
            song('p1', 'a', mbid: 'm'),
            s2,
            // Goes missing in the checked run, so its late pass runs.
            song('g', 'a', liked: true),
          ]);
          await hide('s1');
          await database.customStatement(
            "UPDATE songs SET is_provisional = 1 WHERE id = 'p1'",
          );
          await publish([
            of('a', [s2]),
            of('b', [song('t1', 'b'), song('n1', 'b', mbid: 'm')]),
          ], fullRepair);
          await expectNotMoved('s1', 'n1');
          expect((await entries())['s1'], 'pending');
        });

        test('the late pass does not take a refused rival', () async {
          final g = song('g', 'a', liked: true);
          await seedSongs([s2, g]);
          // Two editions of one song, known from a search only.
          await database.libraryDao.upsertProvisionalSongs([
            for (final (id, mbid) in [('p1', 'm'), ('p2', 'q')])
              SongsTableCompanion.insert(
                serverId: const Value(1),
                id: id,
                title: 'T',
                albumName: const Value('N b'),
                artistName: const Value('ar'),
                duration: const Value(100),
                recordingMbid: Value(mbid),
              ),
          ]);

          // `n1` takes `p1` by its MBID; `n2` matches both, so takes neither.
          await publish([
            of('a', [s2]),
            of('b', [
              song('n1', 'b', mbid: 'm').copyWith(title: 'T'),
              song('n2', 'b').copyWith(title: 'T'),
            ]),
          ], fullRepair);

          expect(await row('p1'), isNull);
          expect(await row('p2'), isNotNull);
        });

        test('two live copies are ambiguous, never guessed', () async {
          await seedSongs([song('s1', 'a', liked: true, mbid: 'm'), s2]);
          await publish([
            of('a', [song('s1', 'a', liked: true, mbid: 'm'), s2]),
            of('b', [song('t1', 'b'), song('t2', 'b')]),
            of('c', [song('u1', 'c'), song('u2', 'c')]),
          ], fullRepair);
          offer([
            of('a', [s2]),
            of('b', [song('t1', 'b'), song('n1', 'b', mbid: 'm')]),
            of('c', [song('u1', 'c'), song('n2', 'c', mbid: 'm')]),
          ]);
          await engine.hydrateAlbum('b');
          await engine.hydrateAlbum('c');

          await check(fullRepair);

          expect(await entries(), {'s1': 'pending'});
          expect((await row('s1'))!.starred, isNotNull);
          expect((await row('n1'))!.starred, isNull);
          expect((await row('n2'))!.starred, isNull);
        });

        for (final disposition in [
          'keptForLater',
          'removedFromLiked',
          'relinked',
        ]) {
          test(
            'a song back after a $disposition entry is listed again',
            () async {
              await seedSongs([s1, s2]);
              await publish([
                of('a', [s2]),
                other,
              ], fullRepair);
              await database.customStatement(
                'UPDATE library_recovery_review SET disposition = ?',
                [disposition],
              );
              await publish([
                of('a', [s1, s2]),
                other,
              ]);
              expect(await entries(), isEmpty);
              await publish([
                of('a', [s2]),
                other,
              ], fullRepair);
              expect(await entries(), {'s1': 'pending'});
            },
          );
        }

        test('a song revived by opening its album is listed again', () async {
          await seedSongs([s1, s2]);
          await publish([
            of('a', [s2]),
            other,
          ], fullRepair);
          await database.customStatement(
            "UPDATE library_recovery_review SET disposition = 'keptForLater'",
          );
          offer([
            of('a', [s1, s2]),
            other,
          ]);
          await engine.hydrateAlbum('a');
          expect((await row('s1'))!.serverDeletedAt, isNull);
          // No run in between: this one hides the song again.
          await publish([
            of('a', [s2]),
            other,
          ], fullRepair);
          expect(await entries(), {'s1': 'pending'});
        });

        test('an unfinished download does not hide a lost song', () async {
          await seedSongs([s1, s2]);
          await hide('s1');
          await database.customStatement(
            'INSERT INTO cached_tracks (song_id, file_path, file_size, format, '
            'cache_type, download_status, last_accessed_at) '
            "VALUES ('s1', '/x', 1, 'mp3', 'permanent', 'downloading', 0)",
          );
          await publish([
            of('a', [s2]),
            other,
          ], fullRepair);
          expect(await entries(), {'s1': 'pending'});
        });

        test('a closed entry lets a rated provisional song go', () async {
          await seedSongs([song('s1', 'a', rating: 4), s2]);
          await hide('s1');
          await addEntry('s1', 'removedFromLiked');
          await database.customStatement(
            "UPDATE songs SET is_provisional = 1 WHERE id = 's1'",
          );
          await database.songIdentityDao
              .garbageCollectUnreferencedProvisionalMetadata();
          expect(await row('s1'), isNull);
        });

        test('a tombstone not confirmed missing is not listed', () async {
          await seedSongs([s1, s2]);
          await hide('s1');
          await database.customStatement(
            "UPDATE songs SET catalog_availability = NULL WHERE id = 's1'",
          );
          await publish([
            of('a', [s2]),
            other,
          ], fullRepair);
          expect(await entries(), isEmpty);
        });

        // Accepted limit: the server's playlist no longer has the song either.
        test(
          'a song only a playlist chose, dropped from it, is not listed',
          () async {
            await seedSongs([s2, song('s4', 'a')]);
            await database
                .into(database.playlistsTable)
                .insert(
                  PlaylistsTableCompanion.insert(
                    serverId: const Value(1),
                    id: 'p',
                    name: 'P',
                    owner: const Value('alice'),
                  ),
                );
            await database.customStatement(
              'INSERT INTO playlist_songs (playlist_id, song_id, sort_order) '
              "VALUES ('p', 's4', 0)",
            );
            await hide('s4');
            await database.playlistDao.replacePlaylistSongs('p', []);
            await publish([
              of('a', [s2]),
              other,
            ], fullRepair);
            expect(await entries(), isEmpty);
          },
        );

        for (final disposition in ['keptForLater', 'removedFromLiked']) {
          test('a $disposition entry is not reopened', () async {
            await seedSongs([s1, s2]);
            await hide('s1');
            await addEntry('s1', disposition);
            await publish([
              of('a', [s2]),
              other,
            ], fullRepair);
            expect(await entries(), {'s1': disposition});
          });
        }

        // A check has not read the new copy yet: another edition is no proof.
        for (final unread in ['fails', 'is incomplete', 'is not read']) {
          test('a new copy whose album $unread moves no like', () async {
            final old = song('s1', 'a', liked: true, mbid: 'm');
            final edition = of('c', [
              song('L', 'c', mbid: 'm'),
              song('u1', 'c'),
            ]);
            final b = of('b', [song('t1', 'b'), song('t2', 'b')]);
            await seedSongs([old, s2]);
            await publish([
              of('a', [old, s2]),
              b,
              edition,
            ], fullRepair);
            final inB = unread == 'is not read';
            // In a new album it carries the old album's name, as a retag does.
            final n1 = inB
                ? song('n1', 'b', mbid: 'm')
                : song('n1', 'z', mbid: 'm').copyWith(album: 'N a');
            offer([
              of('a', [s2]),
              if (inB) of('b', [song('t1', 'b'), n1]) else b,
              edition,
              if (!inB) of('z', [n1]).copyWith(name: 'N a'),
            ]);
            final served = api.albumDetails['z'];
            if (unread == 'fails') {
              api.albumErrors['z'] = const SubsonicConnectionException('down');
            }
            if (unread == 'is incomplete') {
              api.albumDetails['z'] = served!.copyWith(songCount: 2);
            }

            await check();

            expect((await row('L'))!.starred, isNull);
            expect(await database.starSyncDao.getPendingActions(), isEmpty);
            expect((await row('s1'))!.starred, isNotNull);
            expect(await entries(), isEmpty);

            api.albumErrors.clear();
            if (served != null) api.albumDetails['z'] = served;
            await check(fullRepair);

            if (inB) {
              // Two candidates on other albums: listed, never guessed.
              expect(await entries(), {'s1': 'pending'});
              expect((await row('s1'))!.starred, isNotNull);
              expect((await row('n1'))!.starred, isNull);
            } else {
              // The copy under the old album's name is the song (#1832).
              expect(await entries(), isEmpty);
              expect((await row('n1'))!.starred, isNotNull);
            }
            expect((await row('L'))!.starred, isNull);
          });
        }

        test('a song that is gone is listed by a full check only', () async {
          await seedSongs([s1, s2]);
          await publish([
            of('a', [s2]),
            other,
          ]);
          expect(await entries(), isEmpty);
          await reset();
          await check();
          expect((await row('s1'))!.starred, isNotNull);
          expect(await entries(), isEmpty);
          await check(fullRepair);
          expect(await entries(), {'s1': 'pending'});
        });

        // As the promotion does for the songs it retires itself.
        test('another unread album holds no listing back', () async {
          final s3 = song('s3', 'a', liked: true);
          await seedSongs([s1, s2, s3]);
          await hide('s3');
          offer([
            of('a', [s2]),
            other,
            of('c', [song('u1', 'c')]),
          ]);
          api.albumErrors['c'] = const SubsonicConnectionException('down');
          final state = await run(fullRepair);
          expect(state.catalogPublishedThisRun, isTrue);
          expect(state.pendingHydrationCount, 1);
          expect(await entries(), {'s1': 'pending', 's3': 'pending'});
        });

        test('a song an incomplete answer still lists is not listed', () async {
          await seedSongs([s1, s2]);
          await hide('s1');
          offer([
            of('a', [s2]),
            other,
            of('c', [song('u1', 'c')]),
          ]);
          api.albumDetails['c'] = of('c', [s1]).copyWith(songCount: 2);
          final state = await run(fullRepair);
          expect(state.catalogPublishedThisRun, isTrue);
          expect(await entries(), isEmpty);
        });
      });

      Future<void> starredSyncs([int count = 3]) async {
        for (var i = 0; i < count; i++) {
          await engine.executeSyncPlan(
            syncPlanForTest(
              LibrarySyncPlanKind.targetedHydration,
              target: const LibrarySyncTarget.starred(),
            ),
          );
        }
      }

      /// Album `old` by `ar` with two songs, synced.
      Future<void> seed({
        bool likeAlbum = true,
        bool likeArtist = false,
        int? rating,
        List<String> songs = const ['s1', 's2'],
      }) async {
        await saveSession();
        final old = album(
          'old',
          'Name',
          songs,
          liked: likeAlbum,
          rating: rating,
        );
        server(
          [old],
          likedAlbums: [if (likeAlbum) old.copyWith(songs: const [])],
          likedArtists: [
            if (likeArtist) Artist(id: 'ar', name: 'N ar', starred: likedAt),
          ],
        );
        await run(fullRepair);
      }

      /// The server replaced `old` with [albums], but the check of the old id
      /// failed: the evidence waits.
      Future<void> interrupt(List<Album> albums) async {
        server(albums);
        api.albumErrors['old'] = const SubsonicConnectionException('down');
        await run(incremental);
      }

      Future<bool> albumLiked(String id) async =>
          (await database.libraryDao.getAlbumById(id))?.starred != null;
      Future<bool> artistLiked(String id) async =>
          (await database.libraryDao.getArtistById(id))?.starred != null;
      Future<Set<String>> queued() async => {
        for (final a in await database.starSyncDao.getPendingActions())
          '${a.itemType}:${a.itemId}:${a.operation}:${a.action}',
      };
      Future<List<String>> review() async => [
        for (final row
            in await database.select(database.libraryRecoveryReviewTable).get())
          if (row.entityType != 'song') row.oldId,
      ];
      Future<Set<String>> relinks() async => {
        for (final row
            in await database.select(database.entityIdentityAliasTable).get())
          if (row.entityType != 'song') '${row.oldId}>${row.newId}',
      };
      Future<int> evidence() async =>
          (await database.select(database.parentMoveTable).get()).length;
      List<String> checks() => [
        for (final call in api.calls)
          if (call == 'getAlbum:old') call,
      ];

      test(
        'an album under a new id is carried once, the artist stays',
        () async {
          await seed(likeArtist: true);
          server(
            [
              album('new', 'Name', ['s1', 's2']),
            ],
            gone: {'old'},
            likedArtists: [Artist(id: 'ar', name: 'N ar', starred: likedAt)],
          );
          await run(incremental);
          expect(await relinks(), {'old>new'});
          expect(await albumLiked('new'), isTrue);
          expect(await database.libraryDao.getAlbumById('old'), isNull);
          expect(await queued(), {'album:new:star:star'});
          expect(await artistLiked('ar'), isTrue);
          expect(await review(), isEmpty);
          expect(await evidence(), 0);

          await run(incremental);
          expect(checks(), isEmpty);
          expect(api.calls, isNot(contains('getAlbum:new')));
        },
      );

      test('a renamed album is reviewed, never carried', () async {
        await seed(likeArtist: true);
        server(
          [
            album('new', 'Name (Deluxe)', ['s1', 's2']),
          ],
          gone: {'old'},
          likedArtists: [Artist(id: 'ar', name: 'N ar', starred: likedAt)],
        );
        await run(incremental);
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await queued(), isEmpty);
        expect(await albumLiked('old'), isTrue);
        expect(await albumLiked('new'), isFalse);
        expect(await artistLiked('ar'), isTrue);
        final row = await database
            .select(database.libraryRecoveryReviewTable)
            .getSingle();
        expect([row.oldId, row.disposition], ['old', 'pending']);
        expect(row.candidateJson, contains('"new"'));
      });

      group('a renamed album whose like already moved (#1477)', () {
        Album renamed({
          List<String> songs = const ['s1', 's2'],
          bool liked = true,
          int? rating,
        }) =>
            album('new', 'Name (Deluxe)', songs, liked: liked, rating: rating);

        /// `old` is gone and the server's catalog is [albums].
        void offer(List<Album> albums) => server(
          albums,
          gone: {'old'},
          likedAlbums: [
            for (final a in albums)
              if (a.starred != null) a.copyWith(songs: const []),
          ],
        );

        Future<String?> disposition() async =>
            (await database
                    .select(database.libraryRecoveryReviewTable)
                    .getSingleOrNull())
                ?.disposition;

        for (final kind in [incremental, fullRepair]) {
          test('no entry and nothing sent, ${kind.name}', () async {
            await seed(rating: 4);
            offer([renamed(rating: 4)]);
            await run(kind);
            expect(await review(), isEmpty);
            expect(await relinks(), {'old>new'});
            expect(await albumLiked('new'), isTrue);
            expect(await database.libraryDao.getAlbumById('old'), isNull);
            expect(await queued(), isEmpty);
            expect(await evidence(), 0);
          });
        }

        Future<void> listEntry(String disposition, {String? candidate}) async {
          await database.librarySyncDao.recordRecoveryReview(
            serverId: (await database.serverDao.getActiveServer())!.id,
            entityType: 'album',
            oldId: 'old',
            reason: 'missingFromCatalog',
            candidateJson: candidate == null
                ? null
                : '{"candidateIds":["$candidate"]}',
          );
          await database
              .update(database.libraryRecoveryReviewTable)
              .write(
                LibraryRecoveryReviewTableCompanion(
                  disposition: Value(disposition),
                ),
              );
        }

        for (final entry in ['pending', 'keptForLater']) {
          test('an existing $entry entry', () async {
            await seed();
            await interrupt([renamed()]);
            await listEntry(entry);
            offer([renamed()]);
            await run(incremental);
            expect(await relinks(), {'old>new'});
            expect(
              await disposition(),
              entry == 'pending' ? isNull : 'keptForLater',
            );
          });
        }

        /// The old like stays where it is, listed as missing.
        Future<void> expectListed() async {
          expect(await review(), ['old']);
          expect(await relinks(), isEmpty);
          expect(await albumLiked('old'), isTrue);
          expect(await queued(), isEmpty);
        }

        test('a replacement without the like keeps the entry', () async {
          await seed();
          offer([renamed(liked: false)]);
          await run(incremental);
          await expectListed();
        });

        test('a recorded song it does not list keeps the entry', () async {
          await seed();
          await interrupt([renamed()]);
          await database
              .into(database.parentMoveTable)
              .insert(
                ParentMoveTableCompanion.insert(
                  parentType: 'album',
                  oldId: 'old',
                  songId: 's9',
                  targetId: '',
                ),
              );
          offer([renamed()]);
          await run(incremental);
          await expectListed();
        });

        test('two targets keep the entry', () async {
          await seed(songs: ['s1', 's2', 's3']);
          offer([
            renamed(),
            album('x', 'Name', ['s3']),
          ]);
          await run(incremental);
          await expectListed();
        });

        test('half moved keeps the entry', () async {
          await seed();
          offer([
            renamed(songs: ['s1']),
          ]);
          await run(incremental);
          await expectListed();
        });

        for (final rating in [null, 2]) {
          test('a replacement rated $rating, not 4, keeps the entry', () async {
            await seed(rating: 4);
            offer([renamed(rating: rating)]);
            await run(incremental);
            await expectListed();
          });
        }

        test('an old id still found is left alone', () async {
          await seed();
          final old = album('old', 'Name', ['s3'], liked: true);
          server(
            [old, renamed()],
            likedAlbums: [
              old.copyWith(songs: const []),
              renamed().copyWith(songs: const []),
            ],
          );
          await run(incremental);
          expect(await relinks(), isEmpty);
          expect(await review(), isEmpty);
          expect(await albumLiked('old'), isTrue);
        });

        for (final id in ['old', 'new']) {
          test('an error for $id decides nothing', () async {
            await seed();
            await interrupt([renamed()]);
            offer([renamed()]);
            // The fake answers "not found" before it throws.
            api.notFoundAlbumIds.remove(id);
            api.albumErrors[id] = const SubsonicConnectionException('down');
            await run(incremental);
            expect(await relinks(), isEmpty);
            expect(await review(), isEmpty);
            expect(await albumLiked('old'), isTrue);
            expect(await evidence(), 2);
          });
        }

        test('it waits until the like is here too', () async {
          await seed();
          offer([renamed(liked: false)]);
          api.albumDetails['new'] = renamed();
          await run(incremental);
          expect(await review(), isEmpty);
          expect(await relinks(), isEmpty);
          expect(await albumLiked('old'), isTrue);
          expect(await evidence(), 2);
          offer([renamed()]);
          await run(incremental);
          expect(await relinks(), {'old>new'});
          expect(await review(), isEmpty);
        });

        // Closing the entry would move the action onto the new album.
        for (final (operation, action) in [
          ('star', 'star'),
          ('star', 'unstar'),
          ('rating', '4'),
          ('rating', '0'),
        ]) {
          test('a queued $operation $action on the old id stays', () async {
            await seed(rating: 4);
            await interrupt([renamed(rating: 4)]);
            if (action == 'unstar') {
              await database.starSyncDao.setStarred(
                itemId: 'old',
                itemType: 'album',
                liked: false,
              );
            } else {
              await database.starSyncDao.queueAction(
                itemId: 'old',
                itemType: 'album',
                operation: operation,
                action: action,
                queuedAt: DateTime.now(),
              );
            }
            offer([renamed(rating: 4)]);
            await run(incremental);
            expect(await relinks(), isEmpty);
            expect(
              (await queued()).where((q) => q.startsWith('album:new:')),
              isEmpty,
            );
          });
        }

        test('a snapshot does not erase the named replacement', () async {
          await seed();
          offer([renamed(liked: false)]);
          await run(incremental);
          await run(fullRepair);
          final row = await database
              .select(database.libraryRecoveryReviewTable)
              .getSingle();
          expect(row.disposition, 'pending');
          expect(row.candidateJson, contains('"new"'));
        });

        for (final (stored, kept) in [('gone', 'new'), ('fill-1', 'fill-1')]) {
          test('an entry naming $stored then names $kept', () async {
            await seed();
            await interrupt([renamed(liked: false)]);
            await listEntry('pending', candidate: stored);
            offer([renamed(liked: false)]);
            await run(incremental);
            final row = await database
                .select(database.libraryRecoveryReviewTable)
                .getSingle();
            expect(row.candidateJson, contains('"$kept"'));
          });
        }

        for (final name in ['Name', 'Name (Deluxe)']) {
          test('a relink to "$name" starts the absences over', () async {
            await seed();
            final next = album('new', name, ['s1', 's2'], liked: true);
            await interrupt([next]);
            // Only the old like is missed before the relink.
            api.starredContent = StarredContent(
              albums: [next.copyWith(songs: const [])],
            );
            await starredSyncs(1);
            offer([next]);
            await run(incremental);
            expect(await relinks(), {'old>new'});
            server(
              [
                album('new', name, ['s1', 's2']),
              ],
              gone: {'old'},
            );
            await starredSyncs(1);
            expect(await albumLiked('new'), isTrue);
            await starredSyncs(1);
            expect(await albumLiked('new'), isFalse);
          });
        }

        test('two old albums with one target both close', () async {
          await saveSession();
          final olds = [
            album('old', 'Name', ['s1', 's2'], liked: true),
            album('old2', 'Other', ['s3', 's4'], liked: true),
          ];
          server(
            olds,
            likedAlbums: [for (final a in olds) a.copyWith(songs: const [])],
          );
          await run(fullRepair);
          final next = renamed(songs: ['s1', 's2', 's3', 's4']);
          server(
            [next],
            gone: {'old', 'old2'},
            likedAlbums: [next.copyWith(songs: const [])],
          );
          await run(incremental);
          expect(await relinks(), {'old>new', 'old2>new'});
          expect(await review(), isEmpty);
          expect(await queued(), isEmpty);
        });

        test('a removal held during the relink still applies', () async {
          await seed();
          await interrupt([renamed()]);
          server(
            [renamed()],
            gone: {'old'},
            likedAlbums: [renamed().copyWith(songs: const [])],
            withFillers: false,
          );
          final held = await run(fullRepair);
          expect(held.candidateStatus, 'awaitingDeletionConfirmation');
          expect(await relinks(), {'old>new'});
          // The relink changed the held set, so the next run holds it again.
          expect(
            (await run(fullRepair)).candidateStatus,
            'awaitingDeletionConfirmation',
          );
          expect(await review(), isEmpty);
          final applied = await engine.executeSyncPlan(
            await repairPlanAfterDialog(database),
          );
          expect(applied.candidateStatus, isNull);
          expect(await review(), isEmpty);
          expect(await queued(), isEmpty);
          expect(await albumLiked('new'), isTrue);
        });

        test('one approval applies a removal the relink shrank', () async {
          await seed();
          await interrupt([renamed()]);
          server(
            [renamed()],
            gone: {'old'},
            likedAlbums: [renamed().copyWith(songs: const [])],
            withFillers: false,
          );
          final held = await run(fullRepair);
          expect(held.candidateStatus, 'awaitingDeletionConfirmation');
          final applied = await engine.executeSyncPlan(
            await repairPlanAfterDialog(database),
          );
          expect(applied.candidateStatus, isNull);
        });

        test(
          'a full check out of requests leaves the relink for later',
          () async {
            await seed();
            await interrupt([renamed()]);
            offer([renamed()]);
            SyncRequestScope scope(int maxRequests) => SyncRequestScope(
              allowedEndpoints: {
                'getScanStatus',
                'searchSongsPage',
                'getIndexes',
                'getArtists',
                'getArtist',
                'getAlbum',
                'getAlbumListPage',
                'getNewestAlbumList2',
                'getStarred2',
                'getStarred',
                'getPlaylists',
                'getPlaylist',
                'getGenres',
                'ping',
              },
              maxRequests: maxRequests,
              maxNewestPages: 1000,
              maxAlbumHydrations: 1000,
              maxResponseBytes: null,
              maxTotalBytes: null,
              maxConcurrency: 1,
              maxDuration: const Duration(seconds: 30),
              canRequest: () => true,
            );
            // Count the check itself: the failing old-id request is the last.
            api.albumErrors['old'] = const SubsonicConnectionException('down');
            api.notFoundAlbumIds.remove('old');
            final probe = scope(1000);
            await probe.run(() => run(fullRepair));
            expect(probe.stopped, isNull, reason: '${probe.logicalRequests}');
            expect(checks(), ['getAlbum:old']);
            final own =
                probe.logicalRequests.values.fold(0, (a, b) => a + b) - 1;

            offer([renamed()]);
            final limited = scope(own);
            final state = await limited.run(() => run(fullRepair));
            expect(state.status, LibrarySyncStatus.succeeded);
            expect(checks(), isEmpty);
            expect(await evidence(), 2);
            expect(await albumLiked('old'), isTrue);
          },
        );

        test('a cancel during the relink after a full check keeps the check\'s '
            'results', () async {
          await seed();
          await interrupt([renamed()]);
          offer([renamed()]);
          await database.libraryDao.upsertSongs([
            SongsTableCompanion.insert(
              serverId: const Value(1),
              id: 'hidden',
              title: 'Hidden',
              userRating: const Value(5),
            ),
          ]);
          await database.customStatement(
            'UPDATE songs SET server_deleted_at = 1, '
            "catalog_availability = 'confirmedMissing' WHERE id = 'hidden'",
          );
          await database.customStatement(
            'UPDATE server_config SET last_synced = 1',
          );
          final gate = api.albumGates['old'] = Completer<void>();
          final running = run(fullRepair);
          while (!api.calls.contains('getAlbum:old')) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
          engine.cancelSync();
          gate.complete();
          final state = await running;
          expect(state.status, LibrarySyncStatus.cancelled);
          expect(state.catalogPublishedThisRun, isTrue);
          final config = await database.serverDao.getActiveServer();
          expect(config!.lastSynced!.year, greaterThan(2000));
          expect(
            (await database.select(database.libraryRecoveryReviewTable).get())
                .map((row) => row.oldId),
            contains('hidden'),
          );
          expect(await evidence(), 2);
        });

        test('an artist rename still waits', () async {
          await seed(likeAlbum: false, likeArtist: true);
          server(
            [
              album('old', 'Name', ['s1', 's2'], artist: 'other'),
            ],
            gone: {'ar'},
            likedArtists: [
              Artist(id: 'other', name: 'N other', starred: likedAt),
            ],
          );
          await run(incremental);
          await run(fullRepair);
          expect(await review(), ['ar']);
          expect(await relinks(), isEmpty);
          expect(await artistLiked('ar'), isTrue);
        });

        test('a listed album without starred is a real unlike', () async {
          await seed();
          server([
            album('old', 'Name', ['s1', 's2']),
          ]);
          await starredSyncs(2);
          expect(await albumLiked('old'), isFalse);
        });

        test('a listed song without starred is a real unlike', () async {
          await saveSession();
          final old = album('old', 'Name', ['s1']);
          final likedSong = old.songs.single.copyWith(starred: likedAt);
          server([
            old.copyWith(songs: [likedSong]),
          ]);
          api.starredContent = StarredContent(songs: [likedSong]);
          await run(fullRepair);
          Future<DateTime?> starred() async =>
              (await database.libraryDao.getSongsByIds(['s1'])).single.starred;
          expect(await starred(), isNotNull);
          server([old]);
          await starredSyncs(2);
          expect(await starred(), isNull);
        });
      });

      test('an artist with the same folded name is carried', () async {
        await seed(likeAlbum: false, likeArtist: true);
        server(
          [
            album('old', 'Name', ['s1', 's2'], artist: 'Ar'),
          ],
          gone: {'ar'},
        );
        await run(incremental);
        expect(await artistLiked('Ar'), isTrue);
        expect(await database.libraryDao.getArtistById('ar'), isNull);
        expect(await queued(), {'artist:Ar:star:star'});
      });

      test('a rating alone is carried and queued', () async {
        await seed(likeAlbum: false, rating: 4);
        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect((await database.libraryDao.getAlbumById('new'))!.userRating, 4);
        expect(await queued(), {'album:new:rating:4'});
      });

      test('a merge into an album of about the same size carries', () async {
        await seed();
        server(
          [
            album('new', 'Name', ['s1', 's2', 'n1']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await relinks(), {'old>new'});
      });

      test('a pending unlike and rating on the old id win', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2'], liked: true),
        ]);
        await database.starSyncDao.setStarred(
          itemId: 'old',
          itemType: 'album',
          liked: false,
        );
        await database.starSyncDao.setRating(
          itemId: 'old',
          itemType: 'album',
          rating: 5,
        );
        server(
          [
            album('new', 'Name', ['s1', 's2'], liked: true),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await albumLiked('new'), isFalse);
        expect(await queued(), {'album:new:star:unstar', 'album:new:rating:5'});
      });

      test('a playlist that rewrote one song first changes nothing', () async {
        await seed();
        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old'},
        );
        api.playlistDetails['p'] = Playlist(
          id: 'p',
          name: 'P',
          songCount: 1,
          entries: [
            album('new', 'Name', ['s1']).songs.single,
          ],
        );
        await engine.hydratePlaylist('p');
        await run(incremental);
        expect(await relinks(), {'old>new'});
        expect(await albumLiked('new'), isTrue);
      });

      test('a waiting like survives starred syncs, then relinks', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        await starredSyncs();
        expect(await albumLiked('old'), isTrue);

        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await albumLiked('new'), isTrue);
        expect(await database.libraryDao.getAlbumById('old'), isNull);
      });

      test('a full sync relinks a waiting album in the same check', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old'},
        );
        await run(fullRepair);
        expect(await relinks(), {'old>new'});
        expect(await albumLiked('new'), isTrue);
        expect(await review(), isEmpty);
        expect(await evidence(), 0);
      });

      test('an unlike of the new album while it waits is kept', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        await database.starSyncDao.setStarred(
          itemId: 'new',
          itemType: 'album',
          liked: true,
        );
        await database.starSyncDao.setStarred(
          itemId: 'new',
          itemType: 'album',
          liked: false,
        );
        for (final action in await database.starSyncDao.getPendingActions()) {
          await database.starSyncDao.removeAction(action.id);
        }
        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await albumLiked('new'), isFalse);
        expect(await queued(), isEmpty);
      });

      test('a split is reviewed once and keeps the like', () async {
        await seed();
        server(
          [
            album('x', 'Name', ['s1']),
            album('y', 'Name', ['s2']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await review(), ['old']);
        expect(await evidence(), 0);
        await starredSyncs();
        expect(await albumLiked('old'), isTrue);
        await run(incremental);
        expect(checks(), isEmpty);
        expect(await review(), ['old']);
        expect(await queued(), isEmpty);
        expect(await relinks(), isEmpty);
        await run(fullRepair);
        expect(await albumLiked('old'), isTrue);
        expect(await review(), ['old']);
      });

      test('a split over two runs is reviewed', () async {
        await seed();
        await interrupt([
          album('x', 'Name', ['s1']),
        ]);
        server(
          [
            album('x', 'Name', ['s1']),
            album('y', 'Name', ['s2']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await review(), ['old']);
        expect(await albumLiked('old'), isTrue);
      });

      test('a much larger album of another name is reviewed', () async {
        await seed();
        server(
          [
            album('new', 'Other', ['s1', 's2', 'n1', 'n2', 'n3']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await review(), ['old']);
      });

      test('half moved and half deleted ends in review', () async {
        await seed();
        server(
          [
            album('x', 'Name', ['s1', 'n1']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        await run(fullRepair);
        expect(await relinks(), isEmpty);
        expect(await albumLiked('x'), isFalse);
        expect(await review(), ['old']);
      });

      test(
        'a rated split album stays listed with its rating through a full sync',
        () async {
          await seed(likeAlbum: false, rating: 4);
          server(
            [
              album('x', 'Name', ['s1']),
              album('y', 'Name', ['s2']),
            ],
            gone: {'old'},
          );
          await run(incremental);
          expect(await evidence(), 0);
          expect(await review(), ['old']);
          await run(fullRepair);
          expect(
            (await database.libraryDao.getAlbumById('old'))!.userRating,
            4,
          );
          expect(await review(), ['old']);
        },
      );

      test(
        'one song moved away: the old id answers, an unlike clears',
        () async {
          await seed();
          final old = album('old', 'Name', ['s1'], liked: true);
          server(
            [
              old,
              album('x', 'Name', ['s2']),
            ],
            likedAlbums: [old.copyWith(songs: const [])],
          );
          await run(incremental);
          expect(await relinks(), isEmpty);
          server([
            album('old', 'Name', ['s1']),
            album('x', 'Name', ['s2']),
          ]);
          await starredSyncs(2);
          expect(await albumLiked('old'), isFalse);
        },
      );

      test('an old id reused for other songs is left alone', () async {
        await seed();
        server([
          album('new', 'Name', ['s1', 's2']),
          album('old', 'Other', ['n1', 'n2']),
        ]);
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await queued(), isEmpty);
        expect(await database.libraryDao.getAlbumById('old'), isNotNull);
      });

      test('the like never lands on a target the songs left again', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old'},
        );
        final gate = api.albumGates['old'] = Completer<void>();
        final running = run(incremental);
        while (!api.calls.contains('getAlbum:old')) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        await database.libraryDao.upsertAlbums([
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'newer',
            name: 'Name',
          ),
        ]);
        await database.songIdentityDao.remapAlbumIdentity(
          oldAlbumId: 'new',
          canonicalAlbumId: 'newer',
          matchReason: 'manualReview',
        );
        gate.complete();
        await running;
        expect(await relinks(), {'new>newer'});
        expect(await albumLiked('old'), isTrue);
        expect(await evidence(), 2);
      });

      test('a bare 404 for the old id is not "gone"', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        server([
          album('new', 'Name', ['s1', 's2']),
        ]);
        // A proxy whose server is away, for the one request.
        api.albumErrors['old'] = const SubsonicEndpointNotFoundException();
        await run(incremental);
        expect(checks(), ['getAlbum:old']);
        expect(await relinks(), isEmpty);
        expect(await review(), isEmpty);
        expect(await albumLiked('old'), isTrue);
        expect(await evidence(), 2);
      });

      test('a proxy that 404s everything changes nothing', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old', 'new'},
        );
        await run(incremental);
        expect(checks(), ['getAlbum:old']);
        expect(await relinks(), isEmpty);
        expect(await review(), isEmpty);
        expect(await albumLiked('old'), isTrue);
        expect(await evidence(), 2);
      });

      for (final (left, sent) in const [(0, 0), (1, 0), (2, 0), (3, 2)]) {
        test('$left requests left send $sent checks', () async {
          await seed();
          await interrupt([
            album('new', 'Name', ['s1', 's2']),
          ]);
          SyncRequestScope scope(int maxRequests) => SyncRequestScope(
            allowedEndpoints: {
              'getIndexes',
              'getArtists',
              'getArtist',
              'getAlbum',
              'getAlbumListPage',
              'getNewestAlbumList2',
            },
            maxRequests: maxRequests,
            maxNewestPages: 0,
            maxAlbumHydrations: 0,
            maxResponseBytes: null,
            maxTotalBytes: null,
            maxConcurrency: 1,
            maxDuration: const Duration(seconds: 30),
            canRequest: () => true,
          );
          // The same run again, to count what the sync itself asks for: the
          // failing old-id check is the one request on top.
          server([
            album('new', 'Name', ['s1', 's2']),
          ]);
          api.albumErrors['old'] = const SubsonicConnectionException('down');
          final probe = scope(1000);
          await probe.run(() => run(incremental));
          expect(checks(), ['getAlbum:old']);
          final own = probe.logicalRequests.values.fold(0, (a, b) => a + b) - 1;

          server(
            [
              album('new', 'Name', ['s1', 's2']),
            ],
            gone: {'old'},
          );
          final limited = scope(own + left);
          await limited.run(() => run(incremental));
          expect(limited.stopped, isNull);
          expect(
            api.calls.where((c) => c == 'getAlbum:old' || c == 'getAlbum:new'),
            hasLength(sent),
          );
          expect(await albumLiked(sent == 2 ? 'new' : 'old'), isTrue);
        });
      }

      for (final queuedUnlike in [true, false]) {
        test('a like removed during the check '
            '(queued: $queuedUnlike) is not carried', () async {
          await seed();
          await interrupt([
            album('new', 'Name', ['s1', 's2']),
          ]);
          server(
            [
              album('new', 'Name', ['s1', 's2']),
            ],
            gone: {'old'},
          );
          final gate = api.albumGates['old'] = Completer<void>();
          final running = run(incremental);
          while (!api.calls.contains('getAlbum:old')) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
          if (queuedUnlike) {
            await database.starSyncDao.setStarred(
              itemId: 'old',
              itemType: 'album',
              liked: false,
            );
          } else {
            await database.starSyncDao.clearSongLikesLocally([
              'old',
            ], itemType: 'album');
          }
          gate.complete();
          await running;
          expect(await albumLiked('new'), isFalse);
          // With nothing left to lose, nothing is remapped either; a queued
          // unlike still follows.
          if (!queuedUnlike) expect(await relinks(), isEmpty);
          expect(
            await queued(),
            queuedUnlike ? {'album:new:star:unstar'} : isEmpty,
          );
        });
      }

      test('a cancel during the check is not swallowed', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old'},
        );
        final gate = api.albumGates['old'] = Completer<void>();
        final running = run(incremental);
        while (!api.calls.contains('getAlbum:old')) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        engine.cancelSync();
        gate.complete();
        expect((await running).status, LibrarySyncStatus.cancelled);
        expect(await evidence(), 2);
        expect(await albumLiked('old'), isTrue);
      });

      test('a time budget stop during the check is not a cancel', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old'},
        );
        api.notFoundAlbumIds.remove('old');
        api.albumErrors['old'] = const SyncCancelledException();
        final gate = api.albumGates['old'] = Completer<void>();
        final scope = SyncRequestScope(
          allowedEndpoints: {
            'getIndexes',
            'getArtists',
            'getArtist',
            'getAlbum',
            'getAlbumListPage',
            'getNewestAlbumList2',
          },
          maxRequests: 1000,
          maxNewestPages: 0,
          maxAlbumHydrations: 0,
          maxResponseBytes: null,
          maxTotalBytes: null,
          maxConcurrency: 1,
          maxDuration: const Duration(seconds: 6),
          canRequest: () => true,
          onStop: engine.cancelSync,
        );
        final running = scope.run(() => run(incremental));
        while (scope.stopped == null) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(api.calls, contains('getAlbum:old'));
        gate.complete();
        expect((await running).status, LibrarySyncStatus.succeeded);
        expect(await evidence(), 2);
        expect(await albumLiked('old'), isTrue);
      });

      test('one failing check does not hold back the others', () async {
        await seed(likeArtist: true);
        await interrupt([
          album('new', 'Name', ['s1', 's2'], artist: 'Ar'),
        ]);
        server(
          [
            album('new', 'Name', ['s1', 's2'], artist: 'Ar'),
          ],
          gone: {'old', 'ar'},
        );
        api.albumErrors['old'] = const SubsonicGenericException(
          message: 'Busy',
          code: 500,
        );
        api.notFoundAlbumIds.remove('old');
        await run(incremental);
        expect(await artistLiked('Ar'), isTrue);
        expect(await albumLiked('old'), isTrue);
      });

      // ---- fix round A ----

      Future<void> sql(String statement) => database.customStatement(statement);

      Future<void> strayArtist(String artist) async {
        await seed(
          likeAlbum: false,
          likeArtist: true,
          songs: ['s1', 's2', 's3'],
        );
        server(
          [
            album('old', 'Name', ['s1', 's2']),
            album('x', 'Else', ['s3'], artist: artist),
          ],
          likedArtists: [Artist(id: 'ar', name: 'N ar', starred: likedAt)],
        );
        await run(incremental);
      }

      test('a listed artist drops its evidence', () async {
        await strayArtist('zed');
        expect(await evidence(), 0);
        expect(await artistLiked('ar'), isTrue);
      });

      test('stray evidence does not block a later clean relink', () async {
        await strayArtist('zed');
        server(
          [
            album('old', 'Name', ['s1', 's2'], artist: 'Ar'),
            album('x', 'Else', ['s3'], artist: 'zed'),
          ],
          gone: {'ar'},
        );
        await run(incremental);
        expect(await relinks(), {'ar>Ar'});
        expect(await artistLiked('Ar'), isTrue);
      });

      const five = ['s1', 's2', 's3', 's4', 's5'];

      test('a leftover row on a dead old id does not block', () async {
        await seed(songs: five);
        server(
          [
            album('new', 'Name', ['s1', 's2', 's3', 's4', 'n5']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await relinks(), {'old>new'});
        expect(await albumLiked('new'), isTrue);
        expect(await queued(), {'album:new:star:star'});
        // The leftover row follows the remap; the next listing of the
        // target drops it like any song the server no longer has.
        expect((await database.libraryDao.getSongById('s5'))!.albumId, 'new');
      });

      test('a downloaded or liked leftover row survives the relink', () async {
        await seed(songs: five);
        await sql("UPDATE songs SET starred = 1 WHERE id = 's5'");
        final next = album('new', 'Name', ['s1', 's2', 's3', 's4']);
        server([next], gone: {'old'});
        await run(incremental);
        expect((await database.libraryDao.getSongById('s5'))!.albumId, 'new');
        // Listing the target retires it like any song the server dropped.
        await engine.hydrateAlbum('new');
        final left = (await database.libraryDao.getSongById('s5'))!;
        expect(left.serverDeletedAt, isNotNull);
        expect(left.starred, isNotNull);
      });

      test('mostly leftover rows end in one review, like kept', () async {
        await seed(songs: five);
        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        await starredSyncs();
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await review(), ['old']);
        expect(await albumLiked('old'), isTrue);
        expect(await queued(), isEmpty);
      });

      test('an old id that answers empty keeps the evidence', () async {
        await seed(songs: ['s1', 's2', 's3']);
        server([
          album('new', 'Name', ['s1', 's2']),
        ]);
        api.albumDetails['old'] = album('old', 'Name', const []);
        await run(incremental);
        expect(checks(), ['getAlbum:old']);
        expect(await evidence(), 2);
        expect(await relinks(), isEmpty);
        expect(await review(), isEmpty);
        expect(await albumLiked('old'), isTrue);
      });

      test('hydrating an empty old album keeps the evidence', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        api.albumErrors.clear();
        api.albumDetails['old'] = album('old', 'Name', const [], liked: true);
        await engine.hydrateAlbum('old');
        final rows = await database.select(database.parentMoveTable).get();
        expect([for (final row in rows) row.settled], [false, false]);
        await starredSyncs();
        expect(await albumLiked('old'), isTrue);
      });

      test('a waiting like with a leftover survives starred syncs', () async {
        await seed(songs: ['s1', 's2', 's3']);
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        await starredSyncs();
        expect(await albumLiked('old'), isTrue);
      });

      test('a lost connection ends the checks', () async {
        await saveSession();
        final both = [
          album('old', 'Name', ['s1', 's2'], liked: true),
          album('old2', 'Two', ['t1', 't2'], liked: true),
        ];
        server(
          both,
          likedAlbums: [for (final a in both) a.copyWith(songs: const [])],
        );
        await run(fullRepair);
        server([
          album('new', 'Name', ['s1', 's2']),
          album('new2', 'Two', ['t1', 't2']),
        ]);
        api.albumErrors['old'] = const SubsonicConnectionException('down');
        api.albumErrors['old2'] = const SubsonicConnectionException('down');
        await run(incremental);
        expect({
          for (final call in api.calls)
            if (call.startsWith('getAlbum:old')) call,
        }, hasLength(1));
        expect(await evidence(), 4);
      });

      for (final change in ['is_provisional = 1', 'is_external = 1']) {
        test('a target with $change is not relinked to', () async {
          await seed();
          final next = album('new', 'Name', ['s1', 's2']);
          await interrupt([next]);
          server([next], gone: {'old'});
          await sql("UPDATE albums SET $change WHERE id = 'new'");
          // Not listed again, or the sync would rewrite the flag.
          api.fastPathPages[0] = [
            for (final f in fillers) f.copyWith(songs: const <Song>[]),
          ];
          api.artistErrors['ar'] = const SubsonicGenericException(
            message: 'Busy',
            code: 500,
          );
          await run(incremental);
          expect(await relinks(), isEmpty);
          expect(await review(), isEmpty);
          expect(await evidence(), 2);
        });
      }

      test('songs partly moved on again are reviewed', () async {
        await seed(songs: ['s1', 's2', 's3']);
        final next = album('new', 'Name', ['s1', 's2', 's3']);
        await interrupt([next]);
        await sql("UPDATE songs SET album_id = 'fill-1' WHERE id = 's3'");
        server([next], gone: {'old'});
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await review(), ['old']);
      });

      test('exactly half moved under the same name is reviewed', () async {
        await seed();
        server(
          [
            album('new', 'Name', ['s1']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await review(), ['old']);
      });

      test('an artist of another name is not carried', () async {
        await seed(likeAlbum: false, likeArtist: true);
        server(
          [
            album('old', 'Name', ['s1', 's2'], artist: 'zed'),
          ],
          gone: {'ar'},
        );
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await review(), ['ar']);
        expect(await artistLiked('ar'), isTrue);
      });

      // Waiting evidence names `new`; the songs are on `fill-1` since. Neither
      // being starred vouches for the old like.
      for (final listed in ['old', 'new', 'fill-1']) {
        test('a starred $listed does not end the old like', () async {
          await seed(likeAlbum: false, rating: 4);
          await interrupt([
            album('new', 'Name', ['s1', 's2']),
          ]);
          await sql("UPDATE albums SET starred = 1 WHERE id = 'old'");
          await sql("UPDATE songs SET album_id = 'fill-1'");
          api.starredContent = StarredContent(
            albums: [Album(id: listed, name: 'Name', starred: likedAt)],
          );
          await starredSyncs(2);
          expect(await albumLiked('old'), isTrue);
        });
      }

      test('a row already listed keeps its reason', () async {
        await seed();
        await database.librarySyncDao.recordRecoveryReview(
          serverId: 1,
          entityType: 'album',
          oldId: 'old',
          reason: 'ambiguous',
        );
        server(
          [
            album('x', 'Name', ['s1']),
            album('y', 'Name', ['s2']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        final rows = await database
            .select(database.libraryRecoveryReviewTable)
            .get();
        expect([for (final r in rows) r.reason], ['ambiguous']);
        expect(await evidence(), 0);
      });

      test('a queued unlike alone is not listed for review', () async {
        await seed();
        await database.starSyncDao.setStarred(
          itemId: 'old',
          itemType: 'album',
          liked: false,
        );
        server(
          [
            album('x', 'Name', ['s1']),
            album('y', 'Name', ['s2']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await review(), isEmpty);
        expect(await evidence(), 0);
      });

      test(
        'a reviewed rated album turns provisional and keeps its rating',
        () async {
          await seed(likeAlbum: false, rating: 4);
          server(
            [
              album('x', 'Name', ['s1']),
              album('y', 'Name', ['s2']),
            ],
            gone: {'old'},
          );
          await run(incremental);
          await run(incremental);
          expect(await review(), ['old']);
          final old = await database.libraryDao.getAlbumById('old');
          expect(old!.isProvisional, isTrue);
          expect(old.userRating, 4);
        },
      );

      test('evidence with nothing left to lose is dropped unasked', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        await sql("UPDATE albums SET starred = NULL WHERE id = 'old'");
        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(checks(), isEmpty);
        expect(await evidence(), 0);
      });

      for (final id in ['ext-1', 'remote-1']) {
        test('an $id parent is never recorded', () async {
          await database.libraryDao.upsertAlbums([
            AlbumsTableCompanion.insert(
              serverId: const Value(1),
              id: 'lib',
              name: 'L',
            ),
            AlbumsTableCompanion.insert(
              serverId: const Value(1),
              id: id,
              name: 'R',
              starred: Value(likedAt),
            ),
          ]);
          // An older row not flagged as external: the id alone rules it out.
          await sql("UPDATE albums SET is_external = 0 WHERE id = '$id'");
          await database.libraryDao.upsertSongs([
            SongsTableCompanion.insert(
              serverId: const Value(1),
              id: 'r1',
              title: 'r1',
              albumId: Value(id),
            ),
          ]);
          await database.libraryDao.upsertSongs([
            SongsTableCompanion.insert(
              serverId: const Value(1),
              id: 'r1',
              title: 'r1',
              albumId: const Value('lib'),
            ),
          ]);
          expect(await evidence(), 0);
        });
      }

      SyncRequestScope budget({int hydrations = 0, bool Function()? allowed}) =>
          SyncRequestScope(
            allowedEndpoints: {
              'getIndexes',
              'getArtists',
              'getArtist',
              'getAlbum',
              'getAlbumListPage',
              'getNewestAlbumList2',
            },
            maxRequests: 1000,
            maxNewestPages: 0,
            maxAlbumHydrations: hydrations,
            maxResponseBytes: null,
            maxTotalBytes: null,
            maxConcurrency: 1,
            maxDuration: const Duration(seconds: 30),
            canRequest: allowed ?? () => true,
          );

      test('one album hydration left is not enough to start', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        server([
          album('new', 'Name', ['s1', 's2']),
        ]);
        api.albumErrors['old'] = const SubsonicConnectionException('down');
        final probe = budget();
        await probe.run(() => run(incremental));
        final own = probe.logicalRequests['getAlbum']! - 1;
        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old'},
        );
        final limited = budget(hydrations: own + 1);
        await limited.run(() => run(incremental));
        expect(limited.stopped, isNull);
        expect(checks(), isEmpty);
        expect(api.calls, isNot(contains('getAlbum:new')));
      });

      test('a network lost between the two checks stops nothing', () async {
        await seed();
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        server(
          [
            album('new', 'Name', ['s1', 's2']),
          ],
          gone: {'old'},
        );
        var allowed = true;
        final scope = budget(allowed: () => allowed);
        final gate = api.albumGates['old'] = Completer<void>();
        final running = scope.run(() => run(incremental));
        while (!api.calls.contains('getAlbum:old')) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        allowed = false;
        gate.complete();
        await running;
        expect(api.calls, isNot(contains('getAlbum:new')));
        expect(scope.stopped, isNull);
        expect(await albumLiked('old'), isTrue);
      });

      final ten = [for (var i = 1; i <= 10; i++) 's$i'];

      /// A sync lands halfway through a retag: `old` still lists the last
      /// [left] of [all], the others are already on `a`.
      Future<void> halfway(
        List<String> all,
        int left, {
        String name = 'Name',
      }) async {
        await seed(songs: all);
        final rest = album(
          'old',
          'Name',
          all.sublist(all.length - left),
          liked: true,
        );
        server(
          [rest, album('a', name, all.sublist(0, all.length - left))],
          likedAlbums: [rest.copyWith(songs: const [])],
        );
        await run(incremental);
      }

      test('a split synced halfway does not relink to the rest', () async {
        await halfway(ten, 2);
        server(
          [
            album('a', 'Name', ten.sublist(0, 8)),
            album('bonus', 'Bonus Tracks', ten.sublist(8)),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await review(), ['old']);
        expect(await albumLiked('old'), isTrue);
      });

      test('a move seen in two steps relinks', () async {
        await halfway(ten, 6);
        server([album('a', 'Name', ten)], gone: {'old'});
        await run(incremental);
        expect(await relinks(), {'old>a'});
        expect(await albumLiked('a'), isTrue);
      });

      test('a settled album costs nothing and an unlike clears', () async {
        await halfway(['s1', 's2', 's3', 's4'], 2);
        expect(await evidence(), 2);
        for (var i = 0; i < 3; i++) {
          await run(incremental);
          expect(checks(), isEmpty);
        }
        server([
          album('old', 'Name', ['s3', 's4']),
          album('a', 'Name (Remaster)', ['s1', 's2']),
        ]);
        await starredSyncs(2);
        expect(await albumLiked('old'), isFalse);
      });

      test('a stray song moved long ago counts after a retag', () async {
        final five = ['s1', 's2', 's3', 's4', 's5'];
        await halfway(five, 4, name: 'Strays');
        await run(incremental);
        server(
          [
            album('a', 'Strays', ['s1']),
            album('new', 'Name', five.sublist(1)),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await review(), ['old']);
        expect(await albumLiked('old'), isTrue);
      });

      test(
        'hydrating an old album with songs left settles the evidence',
        () async {
          await seed(songs: ['s1', 's2', 's3']);
          await interrupt([
            album('new', 'Name', ['s1', 's2']),
          ]);
          api.albumErrors.clear();
          api.albumDetails['old'] = album('old', 'Name', ['s3'], liked: true);
          await engine.hydrateAlbum('old');
          expect(await evidence(), 2);
          expect(await database.songIdentityDao.getMovedParents(), isEmpty);
        },
      );

      test('a split seen in two syncs is decided (album)', () async {
        await seed();
        await interrupt([
          album('x', 'Name', ['s2']),
        ]);
        server(
          [
            album('x', 'Name', ['s2']),
            album('y', 'Name', ['s1']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        expect(await review(), ['old']);
      });

      test('a split seen in two syncs is decided (artist)', () async {
        await seed(likeAlbum: false, likeArtist: true);
        server([
          album('x', 'Name', ['s2'], artist: 'b1'),
        ]);
        api.artistErrors['ar'] = const SubsonicConnectionException('down');
        await run(incremental);
        server(
          [
            album('x', 'Name', ['s2'], artist: 'b1'),
            album('y', 'Name', ['s1'], artist: 'b2'),
          ],
          gone: {'old', 'ar'},
        );
        await run(incremental);
        expect(await review(), ['ar']);
      });

      for (final closed in ['relinked', 'removedFromLiked']) {
        test('a $closed review reopens when the like is lost again', () async {
          await seed();
          await database.librarySyncDao.recordRecoveryReview(
            serverId: 1,
            entityType: 'album',
            oldId: 'old',
            reason: 'missingFromCatalog',
          );
          await database.customStatement(
            "UPDATE library_recovery_review SET disposition = '$closed'",
          );
          server(
            [
              album('x', 'Name', ['s1']),
              album('y', 'Name', ['s2']),
            ],
            gone: {'old'},
          );
          await run(incremental);
          await starredSyncs();
          final row =
              (await database.select(database.libraryRecoveryReviewTable).get())
                  .singleWhere((r) => r.oldId == 'old');
          expect(row.disposition, 'pending');
          expect(row.candidateJson, contains('"x"'));
          expect(await albumLiked('old'), isTrue);
        });
      }

      test('a cancel seen as a lost connection still cancels', () async {
        await seed();
        server([
          album('new', 'Name', ['s1', 's2']),
        ]);
        final gate = api.albumGates['old'] = Completer<void>();
        api.albumErrors['old'] = const SubsonicConnectionException('down');
        final running = run(incremental);
        while (!api.calls.contains('getAlbum:old')) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        engine.cancelSync();
        gate.complete();
        expect((await running).status, LibrarySyncStatus.cancelled);
      });

      test('slow checks near the deadline never stop the run', () async {
        await saveSession();
        List<Album> four(String prefix, {bool liked = false}) => [
          for (var i = 0; i < 4; i++)
            album('$prefix$i', 'Q$i', ['q$i-1', 'q$i-2'], liked: liked),
        ];
        final olds = four('o', liked: true);
        server(
          olds,
          likedAlbums: [for (final a in olds) a.copyWith(songs: const [])],
        );
        await run(fullRepair);
        server(four('n'), gone: {for (final a in olds) a.id});
        final start = DateTime.now();
        // The clock counts this run's calls only.
        api.calls.clear();
        // Every check of an old id takes six seconds of the scope's clock.
        final scope = SyncRequestScope(
          allowedEndpoints: budget().allowedEndpoints,
          maxRequests: 1000,
          maxNewestPages: 0,
          maxAlbumHydrations: 0,
          maxResponseBytes: null,
          maxTotalBytes: null,
          maxConcurrency: 1,
          maxDuration: const Duration(seconds: 20),
          canRequest: () => true,
          onStop: engine.cancelSync,
          now: () => start.add(
            Duration(
              seconds:
                  6 * api.calls.where((c) => c.startsWith('getAlbum:o')).length,
            ),
          ),
        );
        final state = await scope.run(() => run(incremental));
        expect(scope.stopped, isNull);
        expect(state.status, LibrarySyncStatus.succeeded);
        expect(await relinks(), hasLength(2));
      });

      List<Album> rest({String name = 'Name'}) => [
        album('old', 'Name', ten.sublist(8), liked: true),
        album('a', name, ten.sublist(0, 8)),
      ];

      /// One sync that lists what is left of `old` in an earlier batch than
      /// the album the other eight songs moved to, [between] albums later.
      /// -1: the album is also opened before that sync.
      Future<void> batched(int between, {String name = 'Name'}) async {
        await seed(songs: ten);
        final [old, next] = rest(name: name);
        final liked = [old.copyWith(songs: const [])];
        if (between < 0) {
          server([old], likedAlbums: liked);
          await engine.hydrateAlbum('old');
        }
        server([
          old,
          for (var i = 0; i < between; i++)
            album('m$i', 'M$i', ['ms$i'], artist: 'ma$i'),
          next,
        ], likedAlbums: liked);
        await run(incremental);
      }

      for (final between in [-1, 0, 8, 40, 120]) {
        test('a split listed $between albums apart is not relinked', () async {
          await batched(between);
          server(
            [rest().last, album('bonus', 'Bonus Tracks', ten.sublist(8))],
            gone: {'old'},
          );
          await run(incremental);
          expect(await relinks(), isEmpty);
          expect(await queued(), isEmpty);
          expect(await review(), ['old']);
          expect(await albumLiked('old'), isTrue);
        });

        test('one target listed $between albums apart relinks', () async {
          await batched(between);
          server([album('a', 'Name', ten)], gone: {'old'});
          await run(incremental);
          expect(await relinks(), {'old>a'});
          expect(await albumLiked('a'), isTrue);
        });
      }

      test('an artist split listed in two batches is not relinked', () async {
        await seed(likeAlbum: false, likeArtist: true, songs: ten);
        server(
          [
            // Its artist's name folds to the old one's.
            album('old', 'Name', ten.sublist(8), artist: 'AR'),
            for (var i = 0; i < 40; i++)
              album('m$i', 'M$i', ['ms$i'], artist: 'ma$i'),
            album('a', 'Other', ten.sublist(0, 8), artist: 'b1'),
          ],
          gone: {'ar'},
        );
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await queued(), isEmpty);
        expect(await review(), ['ar']);
      });

      /// s1 left the server while `old` was liked.
      Future<void> deleteOne() async {
        await seed(songs: ten);
        final left = album('old', 'Name', ten.sublist(1), liked: true);
        server([left], likedAlbums: [left.copyWith(songs: const [])]);
        await run(incremental);
      }

      for (final name in ['Name', 'Name (Remaster)']) {
        test('a song deleted for good counts as not moved ($name)', () async {
          await deleteOne();
          expect(await evidence(), 1);
          await run(incremental);
          expect(checks(), isEmpty);
          server([album('a', name, ten.sublist(1))], gone: {'old'});
          await run(incremental);
          if (name == 'Name') {
            expect(await relinks(), {'old>a'});
          } else {
            expect(await relinks(), isEmpty);
            expect(await review(), ['old']);
          }
        });
      }

      test('a removed song back on the old album leaves no record', () async {
        await deleteOne();
        expect(await evidence(), 1);
        final back = album('old', 'Name', ten, liked: true);
        server([back], likedAlbums: [back.copyWith(songs: const [])]);
        await run(incremental);
        expect(await evidence(), 0);
      });

      test('a retained song is recorded and wakes when it returns', () async {
        await seed(songs: ten);
        await database.customStatement(
          "UPDATE songs SET user_rating = 5 WHERE id = 's1'",
        );
        final left = album('old', 'Name', ten.sublist(8), liked: true);
        server([left], likedAlbums: [left.copyWith(songs: const [])]);
        await run(incremental);
        expect(await evidence(), 8);
        expect((await database.libraryDao.getSongById('s1'))!.albumId, isNull);
        server([album('a', 'Name', ten)], gone: {'old'});
        await run(incremental);
        expect(await relinks(), {'old>a'});
      });

      test('a full sync after a batched split queues nothing', () async {
        await batched(8);
        server(
          [rest().last, album('bonus', 'Bonus Tracks', ten.sublist(8))],
          gone: {'old'},
        );
        await run(fullRepair);
        expect(await queued(), isEmpty);
        expect(await relinks(), isEmpty);
        expect(await albumLiked('old'), isTrue);
      });

      test('an album that is not liked records nothing', () async {
        await seed(likeAlbum: false, songs: ten);
        server([album('old', 'Name', ten.sublist(8))]);
        await run(incremental);
        expect(await evidence(), 0);
      });

      /// `old` loses eight songs while not liked.
      Future<void> likedAfterwards() async {
        final left = album('old', 'Name', ten.sublist(8), liked: true);
        server([left], likedAlbums: [left.copyWith(songs: const [])]);
        await starredSyncs(1);
        expect(await albumLiked('old'), isTrue);
        server([album('b', 'Name', ten.sublist(8))], gone: {'old'});
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await queued(), isEmpty);
        expect(await review(), ['old']);
      }

      test('a like set after most songs left is not moved', () async {
        await seed(likeAlbum: false, songs: ten);
        server([album('old', 'Name', ten.sublist(8))]);
        await run(incremental);
        await likedAfterwards();
      });

      test('an unlike, a sync and a new like keep the old size', () async {
        await seed(songs: ten);
        server([album('old', 'Name', ten)]);
        await starredSyncs();
        expect(await albumLiked('old'), isFalse);
        server([album('old', 'Name', ten.sublist(8))]);
        await run(incremental);
        await likedAfterwards();
      });

      test('a provisional copy on the target does not stop the wake', () async {
        await seed(songs: ten);
        final left = album('old', 'Name', ten.sublist(8), liked: true);
        server([left], likedAlbums: [left.copyWith(songs: const [])]);
        await run(incremental);
        await database.libraryDao.upsertProvisionalAlbums([
          const AlbumsTableCompanion(id: Value('a'), name: Value('Name')),
        ]);
        await database.libraryDao.upsertProvisionalSongs([
          for (final id in ten.sublist(0, 8))
            SongsTableCompanion(
              id: Value(id),
              title: Value(id),
              albumId: const Value('a'),
            ),
        ]);
        server(
          [left, album('a', 'Name', ten.sublist(0, 8))],
          likedAlbums: [left.copyWith(songs: const [])],
        );
        // The relink check after the sync would settle the rows again.
        api.albumErrors['old'] = const SubsonicConnectionException('down');
        await run(incremental);
        final rows = await database.select(database.parentMoveTable).get();
        expect({for (final row in rows) row.targetId}, {'a'});
        expect(rows, hasLength(8));
        expect(rows.where((row) => row.settled), isEmpty);
      });

      test('evidence with no destination decides nothing', () async {
        await seed();
        await database.customStatement(
          'INSERT INTO parent_moves (parent_type, old_id, song_id, target_id) '
          "VALUES ('album', 'old', 'gone', '')",
        );
        server([], gone: {'old'});
        api.starredContent = const StarredContent();
        await run(incremental);
        expect(await review(), isEmpty);
        expect(await relinks(), isEmpty);
      });

      for (final like in ['server', 'queued']) {
        test("a full sync keeps a gone album's $like like", () async {
          await seed(likeAlbum: like == 'server');
          if (like == 'queued') {
            await database.starSyncDao.queueStarAction(
              itemId: 'old',
              itemType: 'album',
              action: 'star',
            );
          }
          server(
            [
              album('new', 'Unrelated', ['n1']),
            ],
            gone: {'old'},
          );
          await run(fullRepair);
          await run(fullRepair);
          if (like == 'server') {
            expect(await albumLiked('old'), isTrue);
          } else {
            expect(await queued(), {'album:old:star:star'});
          }
        });
      }

      for (final (label, songs) in [
        ('2 songs', ['s1', 's2']),
        ('3 songs', ['s1', 's2', 's3']),
      ]) {
        test('$label merged into an album of another name wait', () async {
          await saveSession();
          final old = album('old', 'Name', songs, liked: true);
          final other = album('other', 'Unrelated', ['o1', 'o2'], artist: 'zz');
          server([old, other], likedAlbums: [old.copyWith(songs: const [])]);
          await run(fullRepair);
          final merged = ['o1', 'o2', ...songs];
          server(
            [album('other', 'Unrelated', merged, artist: 'zz')],
            gone: {'old'},
          );
          await run(incremental);
          expect(await relinks(), isEmpty);
          expect(await queued(), isEmpty);
          expect(await review(), ['old']);
          expect(await albumLiked('old'), isTrue);
          expect(await albumLiked('other'), isFalse);
        });
      }

      for (final name in ['Name', 'Other']) {
        test('songs gone from the live "$name" target wait', () async {
          await seed();
          await interrupt([
            album('x', name, ['s1', 's2']),
          ]);
          // Listings as before; only the detail answers are current.
          server(
            [
              album('x', name, ['s1', 's2']),
            ],
            gone: {'old'},
          );
          api.albumDetails['x'] = album('x', name, ['n1', 'n2']);
          await run(incremental);
          expect(await relinks(), isEmpty);
          expect(await queued(), isEmpty);
          expect(await review(), isEmpty);
          expect(await evidence(), 2);
          expect(await albumLiked('old'), isTrue);
        });

        test('a pending "$name" album hydrated late is no target', () async {
          await seed();
          server(
            [
              album('x', name, ['s1', 's2']),
            ],
            gone: {'old'},
          );
          await engine.hydrateAlbum('x');
          server(
            [
              album('x', name, ['n1', 'n2']),
              album('z', 'Real', ['s1', 's2']),
            ],
            gone: {'old'},
          );
          await database.customStatement(
            "UPDATE albums SET songs_hydrated = 0 WHERE id = 'fill-1'",
          );
          await run(LibrarySyncPlanKind.targetedHydration);
          expect(await relinks(), isNot(contains('old>x')));
          expect(await albumLiked('x'), isFalse);
          expect(await albumLiked('old'), isTrue);
        });
      }

      test('a move on to another name is reviewed', () async {
        await seed();
        await interrupt([
          album('b', 'Name', ['s1', 's2']),
        ]);
        server(
          [
            album('c', 'Third', ['s1', 's2']),
          ],
          gone: {'old', 'b'},
        );
        await run(incremental);
        expect(await relinks(), isEmpty);
        expect(await queued(), isEmpty);
        expect(await review(), ['old']);
        final row = await database
            .select(database.libraryRecoveryReviewTable)
            .getSingle();
        expect(row.candidateJson, contains('"c"'));
        expect(await albumLiked('old'), isTrue);
      });

      test('a renamed album keeps its target after a full sync', () async {
        await seed();
        await interrupt([
          album('new', 'Other Name', ['s1', 's2', 'n1', 'n2', 'n3']),
        ]);
        server(
          [
            album('new', 'Other Name', ['s1', 's2', 'n1', 'n2', 'n3']),
          ],
          gone: {'old'},
        );
        await run(fullRepair);
        await run(incremental);
        expect(await albumLiked('old'), isTrue);
        expect(await queued(), isEmpty);
        final row = await database
            .select(database.libraryRecoveryReviewTable)
            .getSingle();
        expect([row.oldId, row.disposition], ['old', 'pending']);
        expect(row.candidateJson, contains('"new"'));
      });

      test('stale rows put off a split verdict too', () async {
        await seed(songs: ['s1', 's2', 's3']);
        final split = [
          album('x', 'Name', ['s1', 's2']),
          album('y', 'Name', ['s3']),
        ];
        await interrupt(split);
        server(split, gone: {'old'});
        // Both live answers lack the songs Navis has there.
        api.albumDetails['x'] = album('x', 'Name', ['n1']);
        api.albumDetails['y'] = album('y', 'Name', ['n2']);
        await run(incremental);
        expect(await review(), isEmpty);
        expect(await evidence(), 3);
      });

      test('replaced songs count towards the old size', () async {
        await seed();
        final replaced = album('old', 'Name', ['s3', 's4'], liked: true);
        server([replaced], likedAlbums: [replaced.copyWith(songs: const [])]);
        await engine.hydrateAlbum('old');
        server(
          [
            album('new', 'Name', ['s3', 's4']),
          ],
          gone: {'old'},
        );
        await run(incremental);
        // Two of four, though the album never held more than two.
        expect(await evidence(), 0);
        expect(await relinks(), isEmpty);
        expect(await review(), ['old']);
      });

      test('a row added during the check stays awake', () async {
        await seed(songs: ['s1', 's2', 's3']);
        await interrupt([
          album('new', 'Name', ['s1', 's2']),
        ]);
        api.albumErrors.clear();
        api.albumDetails['old'] = album('old', 'Name', ['s3'], liked: true);
        final gate = api.albumGates['old'] = Completer<void>();
        final running = run(incremental);
        while (!api.calls.contains('getAlbum:old')) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        await database.customStatement(
          'INSERT INTO parent_moves (parent_type, old_id, song_id, target_id) '
          "VALUES ('album', 'old', 'late', 'new')",
        );
        gate.complete();
        await running;
        final rows = await database.select(database.parentMoveTable).get();
        expect(
          {for (final row in rows) row.songId: row.settled},
          {'s1': true, 's2': true, 'late': false},
        );
      });

      group('before a second absence clears an album or artist like', () {
        const starredTarget = LibrarySyncTarget.starred();

        /// The budget the coordinator gives an automatic starred sync.
        SyncRequestScope budget({int? requests, int? albums, Duration? time}) {
          final real = syncPlanForTest(
            LibrarySyncPlanKind.targetedHydration,
            target: starredTarget,
            intent: SyncRunIntent.automaticCatalogCheck,
          ).budget;
          return SyncRequestScope(
            allowedEndpoints: {
              for (final endpoint in real.allowedEndpoints)
                ...endpoint.requestNames,
            },
            maxRequests: requests ?? real.maxRequests,
            maxNewestPages: 0,
            maxAlbumHydrations: albums ?? real.maxAlbumHydrations,
            maxResponseBytes: null,
            maxTotalBytes: null,
            maxConcurrency: 1,
            maxDuration: time ?? const Duration(seconds: 30),
            canRequest: () => true,
            onStop: engine.cancelSync,
          );
        }

        Future<LibrarySyncState> starred({int? requests, int? albums}) async {
          api.calls.clear();
          final scope = budget(requests: requests, albums: albums);
          final state = await scope.run(
            () => engine.executeSyncPlan(
              syncPlanForTest(
                LibrarySyncPlanKind.targetedHydration,
                target: starredTarget,
              ),
            ),
          );
          expect(scope.stopped, isNull);
          return state;
        }

        List<String> asked() => [
          for (final call in api.calls)
            if (call.startsWith('getAlbum:') ||
                call.startsWith('getArtist:') ||
                call.startsWith('getSong:'))
              call,
        ];

        for (final (label, strays) in [
          ('a stray song', true),
          ('no stray song', false),
        ]) {
          test('a retag with $label on a liked album keeps the like', () async {
            await seed(songs: ['s1', 's2', 's3']);
            final mix = album('mix', 'Mix', ['m1'], liked: true);
            final liked = mix.copyWith(songs: const []);
            server(
              [
                album('new', 'Name', ['s1', 's2', if (!strays) 's3']),
                album('mix', 'Mix', ['m1', if (strays) 's3'], liked: true),
              ],
              likedAlbums: [liked],
            );
            api.albumErrors['old'] = const SubsonicConnectionException('blip');
            await run(incremental);
            expect(await evidence(), greaterThan(0));
            api.albumErrors.clear();
            api.notFoundAlbumIds.add('old');
            api.albumDetails.remove('old');
            await starred();
            await starred();
            expect(await albumLiked('old'), isTrue);
          });
        }

        test('a stray song to a liked artist keeps the artist like', () async {
          await saveSession();
          final liked = [
            Artist(id: 'ar', name: 'N ar', starred: likedAt),
            Artist(id: 'fav', name: 'N fav', starred: likedAt),
          ];
          final fav = album('fa', 'Fav', ['f1'], artist: 'fav');
          server([
            album('old', 'Name', ['s1', 's2']),
            album('b', 'B', ['s3']),
            fav,
          ], likedArtists: liked);
          await run(fullRepair);
          server(
            [
              album('old', 'Name', ['s1', 's2'], artist: 'Ar'),
              album('b', 'B', ['s3'], artist: 'fav'),
              fav,
            ],
            likedArtists: [liked[1]],
          );
          api.artistErrors['ar'] = const SubsonicConnectionException('blip');
          await run(incremental);
          expect(await evidence(), greaterThan(0));
          api.artistErrors.clear();
          api.notFoundArtistIds.add('ar');
          api.artistDetails.remove('ar');
          await starred();
          await starred();
          expect(await artistLiked('ar'), isTrue);
        });

        test('a bare 404 for an absent liked album keeps the like', () async {
          await seed(songs: ['s1', 's2']);
          server([
            album('old', 'Name', ['s1', 's2']),
          ]);
          api.albumErrors['old'] = const SubsonicEndpointNotFoundException();
          await starred();
          await starred();
          expect(asked(), contains('getAlbum:old'));
          expect(await albumLiked('old'), isTrue);
        });

        final five = ['s1', 's2', 's3', 's4', 's5'];

        test('one song listed on a liked album is no vouching', () async {
          await seed(songs: five);
          final x = album('x', 'Else', ['s1', 'x1'], liked: true);
          final y = album('y', 'Name', ['s2', 's3', 's4', 's5']);
          server(
            [x, y],
            gone: {'old'},
            likedAlbums: [x.copyWith(songs: const [])],
          );
          // Only the liked album is opened; no catalog run yet.
          await engine.hydrateAlbum('x');
          await starred();
          await starred();
          expect(await albumLiked('old'), isTrue);
          await run(incremental);
          expect(await albumLiked('old'), isTrue);
          expect(await review(), ['old']);
        });

        test('one song listed on a liked artist is no vouching', () async {
          await seed(likeAlbum: false, likeArtist: true, songs: five);
          server(
            [
              album('x', 'Else', ['s1', 'x1'], artist: 'xa'),
              album('y', 'Name', ['s2', 's3', 's4', 's5'], artist: 'Ar'),
            ],
            gone: {'old', 'ar'},
            likedArtists: [Artist(id: 'xa', name: 'N xa', starred: likedAt)],
          );
          await engine.hydrateAlbum('x');
          await starred();
          await starred();
          await run(incremental);
          expect(await artistLiked('ar'), isTrue);
          expect(await review(), ['ar']);
        });

        test('an unlike of an album with songs clears while its evidence is '
            'awake', () async {
          await seed(songs: ['s1', 's2', 's3']);
          await interrupt([
            album('new', 'Name', ['s1', 's2']),
          ]);
          api.albumErrors.clear();
          api.albumDetails['old'] = album('old', 'Name', ['s3']);
          api.starredContent = const StarredContent();
          await starred();
          await starred();
          expect(await evidence(), 2);
          expect(await albumLiked('old'), isFalse);
        });

        test(
          'a moved artist answering with no albums keeps the like',
          () async {
            await seed(likeAlbum: false, likeArtist: true);
            server([
              album('old', 'Name', ['s1', 's2'], artist: 'Ar'),
            ]);
            // Unpurged: it still carries its star, but the list leaves it out.
            api.artistDetails['ar'] = Artist(
              id: 'ar',
              name: 'N ar',
              starred: likedAt,
            );
            await run(incremental);
            expect(await evidence(), 2);
            await starred();
            await starred();
            await starred();
            expect(await artistLiked('ar'), isTrue);
          },
        );

        test('a like survives until the catalog reaches the move', () async {
          await seed(likeArtist: true);
          server(
            [
              album('new', 'Name', ['s1', 's2'], artist: 'Ar'),
            ],
            gone: {'old', 'ar'},
          );
          await starred();
          await starred();
          await starred();
          expect(
            [await albumLiked('old'), await artistLiked('ar')],
            [true, true],
          );
          await run(incremental);
          expect(await relinks(), {'old>new', 'ar>Ar'});
          expect(
            [await albumLiked('new'), await artistLiked('Ar')],
            [true, true],
          );
        });

        test('an unlike made elsewhere still clears', () async {
          await seed(likeArtist: true);
          api.starredContent = const StarredContent();
          await starred();
          expect(asked(), isEmpty);
          await starred();
          expect(asked()..sort(), ['getAlbum:old', 'getArtist:ar']);
          expect(
            [await albumLiked('old'), await artistLiked('ar')],
            [false, false],
          );
          await starred();
          expect(asked(), isEmpty);
        });

        test('nothing is asked while every like is listed', () async {
          await seed(likeArtist: true);
          final listed = api.starredContent;
          await starred();
          // Absent once, then listed again.
          api.starredContent = const StarredContent();
          await starred();
          api.starredContent = listed;
          await starred();
          expect(asked(), isEmpty);
        });

        test('a 404 for everything keeps the likes', () async {
          await seed(likeArtist: true);
          server([], gone: {'old', 'ar'});
          for (var i = 0; i < 4; i++) {
            await starred();
          }
          expect(
            [await albumLiked('old'), await artistLiked('ar')],
            [true, true],
          );
        });

        test('an old id that answers empty keeps the like', () async {
          await seed(likeArtist: true);
          server([album('old', 'Name', [])]);
          api.artistDetails['ar'] = Artist(id: 'ar', name: 'N ar');
          for (var i = 0; i < 4; i++) {
            await starred();
          }
          expect(
            [await albumLiked('old'), await artistLiked('ar')],
            [true, true],
          );
        });

        test('a lost connection keeps the likes and asks no more', () async {
          await seed(likeArtist: true);
          // An incomplete favourite that would otherwise be fetched next.
          api.starredContent = StarredContent(
            songs: [
              Song(id: 'loose', title: 'Loose', albumId: 'x', starred: likedAt),
            ],
          );
          const lost = SubsonicConnectionException('down');
          api.albumErrors['old'] = lost;
          api.artistErrors['ar'] = lost;
          await starred();
          final state = await starred();
          expect(asked(), hasLength(1));
          expect(state.status, LibrarySyncStatus.succeeded);
          expect(
            [await albumLiked('old'), await artistLiked('ar')],
            [true, true],
          );
        });

        test('a cancel during the check is not swallowed', () async {
          await seed();
          api.starredContent = const StarredContent();
          api.albumErrors['old'] = const SyncCancelledException();
          await starred();
          final state = await starred();
          expect(state.status, LibrarySyncStatus.cancelled);
          expect(await albumLiked('old'), isTrue);
        });

        for (final (name, liked) in [('unliked', false), ('reliked', true)]) {
          test('an album $name during the check stays so', () async {
            await seed();
            api.starredContent = const StarredContent();
            await starred();
            final gate = api.albumGates['old'] = Completer<void>();
            api.calls.clear();
            final running = starred();
            while (!api.calls.contains('getAlbum:old')) {
              await Future<void>.delayed(const Duration(milliseconds: 5));
            }
            await database.starSyncDao.setStarred(
              itemId: 'old',
              itemType: 'album',
              liked: liked,
            );
            gate.complete();
            await running;
            expect(await albumLiked('old'), liked);
          });
        }

        Future<void> likeSongs(Iterable<String> ids) =>
            (database.update(database.songsTable)
                  ..where((row) => row.id.isIn(ids)))
                .write(SongsTableCompanion(starred: Value(likedAt)));

        Future<bool> songLiked(String id) async =>
            (await database.libraryDao.getSongById(id))?.starred != null;

        Future<int> likedSongCount() async =>
            (await database.libraryDao.getStarredIds(
              'song',
              serverId: 1,
            )).length;

        /// Album `old`, its song likes made here; another client's list is
        /// empty from now on. The album answers with its songs unstarred.
        Future<void> seedSongLikes([List<String> liked = const ['s1']]) async {
          await seed(likeAlbum: false);
          await likeSongs(liked);
        }

        /// Records [times] earlier absences without asking the server.
        Future<void> observed(
          String type,
          Iterable<String> ids, [
          int times = 1,
        ]) async {
          final serverId =
              (await serverConfigRepository.getActiveServer())!.id!;
          for (var i = 0; i < times; i++) {
            await database.librarySyncDao.observeStarredAbsences(
              serverId: serverId,
              entityType: type,
              ids: ids.toSet(),
              observedAt: DateTime.now(),
            );
          }
        }

        Future<List<Object>> absences() =>
            database.select(database.starredAbsenceCandidatesTable).get();
        Future<List<String>> journaled() async => [
          for (final row
              in await database
                  .select(database.librarySyncLocalMutationsTable)
                  .get())
            '${row.entityType}:${row.entityId}:${row.operation}',
        ];

        /// The journal keeps whole seconds, so a run in the same second as a
        /// write would still treat it as made while that run was going.
        Future<void> ageJournal() => database.customStatement(
          'UPDATE library_sync_local_mutations SET created_at = created_at - 60',
        );

        /// [count] albums `$prefix$i`, each with one song `${prefix}s$i`.
        Future<void> manyAlbums(int count, {String prefix = 'g'}) async {
          await saveSession();
          server([
            for (var i = 0; i < count; i++)
              album('$prefix$i', 'G$i', ['${prefix}s$i']),
          ]);
          await run(fullRepair);
          api.starredContent = const StarredContent();
        }

        test('an unlike of a song made elsewhere still clears', () async {
          await seedSongLikes();
          await starred();
          expect(asked(), isEmpty);
          await starred();
          expect(asked(), ['getAlbum:old']);
          expect(await songLiked('s1'), isFalse);
          await starred();
          expect(asked(), isEmpty);
        });

        for (final (name, arrange) in <(String, void Function())>[
          ('its album is gone', () => api.notFoundAlbumIds.add('old')),
          (
            'its album lists other ids',
            () => api.albumDetails['old'] = album('old', 'Name', ['n1', 'n2']),
          ),
          (
            'its album still lists it as liked',
            () {
              final old = album('old', 'Name', ['s1']);
              api.albumDetails['old'] = old.copyWith(
                songs: [old.songs.single.copyWith(starred: likedAt)],
              );
            },
          ),
          (
            'its album answers empty',
            () => api.albumDetails['old'] = album('old', 'Name', []),
          ),
          (
            'its album request fails',
            () => api.albumErrors['old'] = const SubsonicGenericException(
              message: 'Busy',
              code: 500,
            ),
          ),
        ]) {
          test('a gone song keeps its like when $name', () async {
            await seedSongLikes();
            arrange();
            for (var i = 0; i < 4; i++) {
              await starred();
            }
            expect(await songLiked('s1'), isTrue);
          });
        }

        test('a lost connection keeps song likes and asks no more', () async {
          await seedSongLikes(['s1', 'fs-1']);
          api.albumErrors['fill-1'] = const SubsonicConnectionException('down');
          await starred();
          final state = await starred();
          expect(asked(), ['getAlbum:fill-1']);
          expect(state.status, LibrarySyncStatus.succeeded);
          expect(await likedSongCount(), 2);
        });

        test('two songs of one album cost one request', () async {
          await seedSongLikes(['s1', 's2']);
          api.albumDetails['old'] = album('old', 'Name', ['s1']);
          await starred();
          await starred();
          expect(asked(), ['getAlbum:old']);
          expect([await songLiked('s1'), await songLiked('s2')], [false, true]);
        });

        test('a liked album and its liked songs share one answer', () async {
          await seed();
          await likeSongs(['s1']);
          api.starredContent = const StarredContent();
          await starred();
          await starred();
          expect(asked(), ['getAlbum:old']);
          expect(
            [await albumLiked('old'), await songLiked('s1')],
            [false, false],
          );
          expect(await absences(), isEmpty);
        });

        test('a like that returns needs two new absences', () async {
          await seedSongLikes();
          await starred();
          await starred();
          expect(await songLiked('s1'), isFalse);
          expect(await absences(), isEmpty);
          // A full sync can bring a like back without listing it as starred.
          await ageJournal();
          await likeSongs(['s1']);
          await starred();
          expect(await songLiked('s1'), isTrue);
        });

        // Item 3: the only request must not always go to albums and artists.
        test('the only request goes to the song that waited longer', () async {
          await seed();
          await likeSongs(['fs-1']);
          api.starredContent = const StarredContent();
          api.notFoundAlbumIds.add('old');
          await observed('album', ['old']);
          await observed('song', ['fs-1'], 2);
          await starred(requests: 3);
          expect(asked(), ['getAlbum:fill-1']);
        });

        for (final (name, answer, liked) in <(String, Song?, bool)>[
          ('unstarred', const Song(id: 's1', title: 's1'), false),
          (
            'starred',
            Song(id: 's1', title: 's1', starred: DateTime.utc(2026)),
            true,
          ),
          ('another id', const Song(id: 'zz', title: 's1'), true),
          ('not found', null, true),
        ]) {
          test('a song without an album is asked itself: $name', () async {
            await seedSongLikes();
            await (database.update(database.songsTable)
                  ..where((row) => row.id.equals('s1')))
                .write(const SongsTableCompanion(albumId: Value(null)));
            if (answer == null) {
              api.notFoundSongIds.add('s1');
            } else {
              api.songDetails['s1'] = answer;
            }
            await starred();
            await starred();
            expect(asked(), ['getSong:s1']);
            expect(await songLiked('s1'), liked);
          });
        }

        test('many gone songs do not crowd out an album', () async {
          await manyAlbums(41);
          final songs = [for (var i = 0; i < 40; i++) 'gs$i'];
          await likeSongs(songs);
          await (database.update(database.albumsTable)
                ..where((row) => row.id.equals('g40')))
              .write(AlbumsTableCompanion(starred: Value(likedAt)));
          api.notFoundAlbumIds.addAll([for (var i = 0; i < 40; i++) 'g$i']);
          await observed('song', songs, 5);
          await observed('album', ['g40']);
          await starred();
          expect(await albumLiked('g40'), isFalse);
          expect(await likedSongCount(), 40);
        });

        test('many gone albums do not crowd out a song', () async {
          await manyAlbums(41);
          final albums = [for (var i = 0; i < 40; i++) 'g$i'];
          await (database.update(database.albumsTable)
                ..where((row) => row.id.isIn(albums)))
              .write(AlbumsTableCompanion(starred: Value(likedAt)));
          await likeSongs(['gs40']);
          api.notFoundAlbumIds.addAll(albums);
          await observed('album', albums, 5);
          await observed('song', ['gs40']);
          await starred();
          expect(await songLiked('gs40'), isFalse);
          expect(
            (await database.libraryDao.getStarredIds(
              'album',
              serverId: 1,
            )).length,
            40,
          );
        });

        test('every group of gone songs gets its turn', () async {
          await manyAlbums(45);
          await likeSongs([for (var i = 0; i < 45; i++) 'gs$i']);
          api.notFoundAlbumIds.addAll([for (var i = 0; i < 45; i++) 'g$i']);
          await starred();
          final all = <String>[];
          for (var i = 0; i < 5; i++) {
            await starred();
            all.addAll(asked());
          }
          expect(all.take(45).toSet(), hasLength(45));
          expect(await likedSongCount(), 45);
        });

        test('a small album budget stays inside the scope', () async {
          await manyAlbums(8);
          await (database.update(database.albumsTable)
                ..where((row) => row.id.isIn(['g0', 'g1', 'g2', 'g3'])))
              .write(AlbumsTableCompanion(starred: Value(likedAt)));
          await likeSongs(['gs4', 'gs5', 'gs6', 'gs7']);
          await starred(albums: 3);
          await starred(albums: 3);
          expect(asked(), ['getAlbum:g0', 'getAlbum:g4', 'getAlbum:g1']);
        });

        test('a newer local like of a song is untouched', () async {
          await seedSongLikes();
          await starred();
          final gate = api.albumGates['old'] = Completer<void>();
          api.calls.clear();
          final running = starred();
          for (var i = 0; i < 200; i++) {
            if (api.calls.contains('getAlbum:old')) break;
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          expect(api.calls, contains('getAlbum:old'));
          await database.starSyncDao.setStarred(
            itemId: 's1',
            itemType: 'song',
            liked: true,
          );
          gate.complete();
          await running;
          expect(await songLiked('s1'), isTrue);
        });

        test('an external song like clears without a check', () async {
          await seed(likeAlbum: false);
          await database
              .into(database.songsTable)
              .insert(
                SongsTableCompanion.insert(
                  serverId: const Value(1),
                  id: 'ext-s',
                  title: 'Outside',
                  starred: Value(likedAt),
                  isExternal: const Value(true),
                ),
              );
          await starred();
          await starred();
          expect(asked(), isEmpty);
          expect(await songLiked('ext-s'), isFalse);
          expect(await journaled(), isEmpty);
        });

        test(
          'a song external by its flag only clears without a check',
          () async {
            await seed(likeAlbum: false);
            await database
                .into(database.songsTable)
                .insert(
                  SongsTableCompanion.insert(
                    serverId: const Value(1),
                    id: 'plain-x',
                    title: 'Outside',
                    starred: Value(likedAt),
                    isExternal: const Value(true),
                  ),
                );
            await starred();
            await starred();
            expect(asked(), isEmpty);
            expect(await songLiked('plain-x'), isFalse);
            expect(await journaled(), isEmpty);
          },
        );

        /// `old`'s songs, each with a recording id so a new copy is certain.
        Album recorded(List<String> ids) {
          final old = album('old', 'Name', ['s1', 's2']);
          return old.copyWith(
            songs: [
              for (final (i, song) in old.songs.indexed)
                song.copyWith(id: ids[i], musicBrainzId: 'rec-$i'),
            ],
          );
        }

        /// Like [seedSongLikes], with songs that can be matched again.
        Future<void> seedRecorded() async {
          await saveSession();
          server([
            recorded(['s1', 's2']),
          ]);
          await run(fullRepair);
          await likeSongs(['s1']);
          api.starredContent = const StarredContent();
        }

        test('a kept song is relinked by the next snapshot', () async {
          await seedRecorded();
          server([
            recorded(['n1', 'n2']),
          ]);
          await starred();
          await starred();
          await starred();
          expect(await songLiked('s1'), isTrue);
          await run(LibrarySyncPlanKind.catalogSnapshot);
          expect(await songLiked('n1'), isTrue);
          expect(await queued(), {'song:n1:star:star'});
          expect(await database.libraryDao.getSongById('s1'), isNull);
        });

        /// s1 became n1 and the server moved the star; the user then unliked
        /// n1 in another client, and Navis confirmed it.
        Future<void> unlikedNewIdElsewhere() async {
          await seedRecorded();
          final moved = recorded(['n1', 'n2']);
          server([moved]);
          api.starredContent = StarredContent(
            songs: [moved.songs.first.copyWith(starred: likedAt)],
          );
          await starred();
          await starred();
          api.starredContent = const StarredContent();
          await starred();
          await starred();
          expect(await songLiked('n1'), isFalse);
          expect(await songLiked('s1'), isTrue);
        }

        test('an unlike of the new id made elsewhere survives the '
            'relink', () async {
          await unlikedNewIdElsewhere();
          await run(LibrarySyncPlanKind.catalogSnapshot);
          expect(await database.libraryDao.getSongById('s1'), isNull);
          expect(await songLiked('n1'), isFalse);
          expect(await queued(), isEmpty);
        });

        test('a later like of the new id made elsewhere arrives', () async {
          await unlikedNewIdElsewhere();
          await ageJournal();
          final moved = recorded(['n1', 'n2']);
          final liked = moved.songs.first.copyWith(
            starred: DateTime.utc(2026, 9, 6),
          );
          server([
            moved.copyWith(songs: [liked, moved.songs.last]),
          ]);
          api.starredContent = StarredContent(songs: [liked]);
          await starred();
          expect(await songLiked('n1'), isTrue);
          await run(LibrarySyncPlanKind.catalogSnapshot);
          expect(await database.libraryDao.getSongById('s1'), isNull);
          expect(await songLiked('n1'), isTrue);
        });

        test('a later like of the new id in Navis stays', () async {
          await unlikedNewIdElsewhere();
          await database.starSyncDao.setStarred(
            itemId: 'n1',
            itemType: 'song',
            liked: true,
          );
          await run(LibrarySyncPlanKind.catalogSnapshot);
          expect(await songLiked('n1'), isTrue);
          expect(await queued(), {'song:n1:star:star'});
        });

        for (final (name, songCount, relinked) in <(String, int, bool)>[
          ('a matching', 2, true),
          // #1483: opening the album rejects the answer; snapshots use it.
          ('a too high', 3, false),
        ]) {
          test('opening an album with $name song count', () async {
            await seedRecorded();
            server([
              recorded(['n1', 'n2']),
            ]);
            api.albumDetails['old'] = api.albumDetails['old']!.copyWith(
              songCount: songCount,
            );
            await engine.hydrateAlbum('old');
            expect(
              await database.libraryDao.getSongById('s1'),
              relinked ? isNull : isNotNull,
            );
            expect(await songLiked(relinked ? 'n1' : 's1'), isTrue);
            if (relinked) return;
            await run(LibrarySyncPlanKind.catalogSnapshot);
            await run(LibrarySyncPlanKind.catalogSnapshot);
            expect(await database.libraryDao.getSongById('s1'), isNull);
            expect(await songLiked('n1'), isTrue);
          });
        }

        // Known limit, not to be fixed by guessing: nothing in the protocol
        // tells the second device that the user unliked the new id elsewhere.
        test('a second device still holding the old id likes the new one '
            'again', () async {
          addTearDown(database.close);
          await seedRecorded();
          final deviceA = (database, serverConfigRepository, engine);
          database = createTestDatabase();
          serverConfigRepository = ServerConfigRepository(
            database,
            credentials: FakeSyncCredentialStore(),
          );
          engine = serialDriftEngine(
            api: api,
            database: database,
            repository: serverConfigRepository,
          );
          await seedRecorded();
          final deviceB = (database, serverConfigRepository, engine);

          // s1 becomes n1. Device A relinks it; the user unlikes n1 there, so
          // the server lists n1 without a star.
          (database, serverConfigRepository, engine) = deviceA;
          server([
            recorded(['n1', 'n2']),
          ]);
          await run(LibrarySyncPlanKind.catalogSnapshot);
          expect(await songLiked('n1'), isTrue);
          await database.starSyncDao.setStarred(
            itemId: 'n1',
            itemType: 'song',
            liked: false,
          );
          expect(await songLiked('n1'), isFalse);

          // Device B stars it again at its next snapshot.
          (database, serverConfigRepository, engine) = deviceB;
          await starred();
          await starred();
          await run(LibrarySyncPlanKind.catalogSnapshot);
          expect(await songLiked('n1'), isTrue);
          expect(await queued(), {'song:n1:star:star'});
        });

        test('an external album like clears without a check', () async {
          await seed(likeAlbum: false);
          await database.libraryDao.upsertProvisionalAlbums([
            AlbumsTableCompanion.insert(
              serverId: const Value(1),
              id: 'ext-a',
              name: 'Outside',
              starred: Value(likedAt),
            ),
          ], snapshotStartedAt: DateTime.now());
          await starred();
          await starred();
          expect(asked(), isEmpty);
          expect(await albumLiked('ext-a'), isFalse);
        });

        test('a really deleted album ends in the review', () async {
          await seed(likeArtist: true);
          server([], gone: {'old', 'ar'});
          await starred();
          await starred();
          expect(await albumLiked('old'), isTrue);
          await run(fullRepair);
          expect((await review()).toSet(), {'old', 'ar'});
          await starred();
          expect(asked(), isEmpty);
          await starred();
          expect(asked(), isEmpty);
        });

        /// [count] liked albums, synced, then unliked on another client.
        Future<List<String>> unlikedElsewhere(int count) async {
          await saveSession();
          final albums = [
            for (var i = 0; i < count; i++)
              album('m$i', 'M$i', ['ms$i'], liked: true),
          ];
          server(
            albums,
            likedAlbums: [for (final a in albums) a.copyWith(songs: const [])],
          );
          await run(fullRepair);
          api.starredContent = const StarredContent();
          return [for (final a in albums) a.id];
        }

        Future<int> stillLiked() async =>
            (await database.libraryDao.getStarredIds(
              'album',
              serverId: 1,
            )).length;

        test('300 unlikes clear over several syncs, dead ids aside', () async {
          final ids = await unlikedElsewhere(300);
          // More dead ids than one run may ask about.
          final dead = ids.take(30).toSet();
          api.notFoundAlbumIds.addAll(dead);
          await starred(requests: 12);
          var state = await starred(requests: 12);
          expect(state.status, LibrarySyncStatus.succeeded);
          // One for the star list, one free for a retry.
          expect(asked(), hasLength(10));
          expect(await stillLiked(), greaterThanOrEqualTo(290));
          var syncs = 2;
          while (await stillLiked() > dead.length && syncs < 80) {
            state = await starred(requests: 12);
            expect(state.status, LibrarySyncStatus.succeeded);
            syncs++;
          }
          expect(await stillLiked(), dead.length, reason: '$syncs syncs');
          expect(
            await database.libraryDao.getStarredIds('album', serverId: 1),
            dead,
          );
        });

        test('one run asks about twenty likes at most', () async {
          await unlikedElsewhere(25);
          await starred();
          await starred();
          expect(asked(), hasLength(20));
          expect(await stillLiked(), 5);
        });

        test('failing checks do not hold back the others', () async {
          final ids = await unlikedElsewhere(8);
          for (final id in ids.take(5)) {
            api.albumErrors[id] = const SubsonicGenericException(
              message: 'Busy',
              code: 500,
            );
          }
          for (var i = 0; i < 8; i++) {
            await starred(requests: 5);
          }
          expect(await stillLiked(), 5);
        });

        test('one id that drops the connection does not block', () async {
          final ids = await unlikedElsewhere(4);
          api.albumErrors[ids.first] = const SubsonicConnectionException(
            'down',
          );
          for (var i = 0; i < 6; i++) {
            await starred();
          }
          expect(
            await database.libraryDao.getStarredIds('album', serverId: 1),
            {ids.first},
          );
        });

        test('slow checks stop early and the rest wait', () async {
          final ids = await unlikedElsewhere(3);
          await starred();
          final gate = api.albumGates[ids.first] = Completer<void>();
          api.calls.clear();
          final running = starred();
          await Future<void>.delayed(const Duration(milliseconds: 10200));
          gate.complete();
          expect((await running).status, LibrarySyncStatus.succeeded);
          expect(asked(), hasLength(1));
          expect(await stillLiked(), 2);
        });

        test('a deadline during a check keeps the answers received', () async {
          final ids = await unlikedElsewhere(3);
          await starred();
          final gate = api.albumGates[ids[1]] = Completer<void>();
          api.albumErrors[ids[1]] = const SyncCancelledException();
          final scope = budget(time: const Duration(seconds: 6));
          final running = scope.run(
            () => engine.executeSyncPlan(
              syncPlanForTest(
                LibrarySyncPlanKind.targetedHydration,
                target: starredTarget,
              ),
            ),
          );
          while (scope.stopped == null) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          gate.complete();
          await running;
          expect(
            await database.libraryDao.getStarredIds('album', serverId: 1),
            {ids[1], ids[2]},
          );
        });

        test('an empty artist clears only without a stored album', () async {
          await seed(likeAlbum: false, likeArtist: true);
          // A track-only performer: liked, no album of its own.
          await database.libraryDao.upsertProvisionalArtists([
            ArtistsTableCompanion.insert(
              serverId: const Value(1),
              id: 'solo',
              name: 'Solo',
              starred: Value(likedAt),
            ),
          ], snapshotStartedAt: DateTime.now());
          api.artistDetails['solo'] = const Artist(id: 'solo', name: 'Solo');
          api.artistDetails['ar'] = const Artist(id: 'ar', name: 'N ar');
          api.starredContent = const StarredContent();
          await starred();
          await starred();
          expect(await artistLiked('solo'), isFalse);
          expect(await artistLiked('ar'), isTrue);
        });

        test('an external like with a plain id clears unasked', () async {
          await seed(likeAlbum: false);
          await database.libraryDao.upsertProvisionalAlbums([
            AlbumsTableCompanion.insert(
              serverId: const Value(1),
              id: 'outside',
              name: 'Outside',
              starred: Value(likedAt),
              isExternal: const Value(true),
            ),
          ], snapshotStartedAt: DateTime.now());
          await starred();
          await starred();
          expect(asked(), isEmpty);
          expect(await albumLiked('outside'), isFalse);
        });

        for (final (name, error) in const [
          ('login', SubsonicAuthException(message: 'no')),
          ('permission', SubsonicForbiddenException(message: 'no')),
        ]) {
          test('a refused $name ends the checks', () async {
            await seed(likeArtist: true);
            api.starredContent = const StarredContent();
            api.albumErrors['old'] = error;
            api.artistErrors['ar'] = error;
            await starred();
            await starred();
            expect(asked(), hasLength(1));
          });
        }

        test('a starred check that starts late asks nothing', () async {
          await seed();
          api.starredContent = const StarredContent();
          await starred();
          api.calls.clear();
          final scope = budget(time: const Duration(seconds: 4));
          await scope.run(
            () => engine.executeSyncPlan(
              syncPlanForTest(
                LibrarySyncPlanKind.targetedHydration,
                target: starredTarget,
              ),
            ),
          );
          expect(scope.stopped, isNull);
          expect(asked(), isEmpty);
          expect(await albumLiked('old'), isTrue);
        });

        test('checks leave the hydration budget alone', () async {
          await unlikedElsewhere(6);
          api.starredContent = StarredContent(
            songs: [
              Song(id: 'loose', title: 'Loose', albumId: 'x', starred: likedAt),
            ],
          );
          await starred(albums: 3);
          final state = await starred(albums: 3);
          expect(state.status, LibrarySyncStatus.succeeded);
          expect(asked(), hasLength(3));
        });
      });
    });

    // Star reconciliation (#716): only rows held in Unavailable Items keep a
    // like the server cannot list; other provisional rows follow the server.
    Future<void> heldAlbum({String disposition = 'pending'}) async {
      await saveSession(lastSynced: DateTime.now());
      await database.libraryDao.upsertProvisionalAlbums([
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-held',
          name: 'Held',
          starred: Value(DateTime(2026, 1, 1)),
        ),
      ]);
      await database.librarySyncDao.recordRecoveryReview(
        serverId: 1,
        entityType: 'album',
        oldId: 'album-held',
        reason: 'missingFromCatalog',
      );
      if (disposition != 'pending') {
        final row = (await pendingRecoveryReviews(database, 1)).single;
        await database.librarySyncDao.setRecoveryReviewDisposition(
          id: row.id,
          disposition: disposition,
        );
      }
    }

    test(
      'a liked album held for review keeps its like across two star syncs',
      () async {
        await heldAlbum();
        api.starredContent = const StarredContent();
        for (var i = 0; i < 3; i++) {
          await engine.syncStarredContent();
        }
        expect(
          (await database.libraryDao.getAlbumById('album-held'))!.starred,
          isNotNull,
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'a kept-for-later album keeps its like across two star syncs',
      () async {
        await heldAlbum(disposition: 'keptForLater');
        api.starredContent = const StarredContent();
        for (var i = 0; i < 3; i++) {
          await engine.syncStarredContent();
        }
        expect(
          (await database.libraryDao.getAlbumById('album-held'))!.starred,
          isNotNull,
        );
      },
      skip: !sqliteAvailable,
    );

    test('an external liked album unliked on the server is cleared after the second absence', () async {
      await saveSession(lastSynced: DateTime.now());
      await database.libraryDao.upsertProvisionalAlbums([
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-ext',
          name: 'External',
          starred: Value(DateTime(2026, 1, 1)),
          isExternal: const Value(true),
        ),
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-placeholder',
          name: 'Placeholder',
          starred: Value(DateTime(2026, 1, 1)),
        ),
      ]);
      api.starredContent = const StarredContent();
      // The server still has the placeholder; the external id is not asked.
      api.albumDetails['album-placeholder'] = const Album(
        id: 'album-placeholder',
        name: 'Placeholder',
        songs: [Song(id: 'p1', title: 'p1')],
      );
      await engine.syncStarredContent();
      expect(
        (await database.libraryDao.getAlbumById('album-ext'))!.starred,
        isNotNull,
      );
      await engine.syncStarredContent();
      expect(
        (await database.libraryDao.getAlbumById('album-ext'))?.starred,
        isNull,
      );
      expect(
        (await database.libraryDao.getAlbumById('album-placeholder'))?.starred,
        isNull,
      );
    }, skip: !sqliteAvailable);

    test('a held album whose like is gone is collected and its review row resolved', () async {
      await heldAlbum();
      await database.libraryDao.setEntityStarred('album', 'album-held', null);
      await database.songIdentityDao
          .garbageCollectUnreferencedProvisionalMetadata();
      await database.librarySyncDao.autoResolveRecoveryReview(
        serverId: 1,
        generation: 1,
        owner: 'alice',
      );
      expect(await database.libraryDao.getAlbumById('album-held'), isNull);
      expect(await pendingRecoveryReviews(database, 1), isEmpty);
    }, skip: !sqliteAvailable);

    test('promotion clears absence evidence when the server re-lists a retained song', () async {
      await saveSession();
      // A song the previous catalog validated as absent: retained with
      // typed confirmed-missing evidence.
      await database.libraryDao.upsertProvisionalSongs([
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'song-return',
          title: 'Track',
        ),
      ]);
      await (database.update(
        database.songsTable,
      )..where((t) => t.id.equals('song-return'))).write(
        SongsTableCompanion(
          serverDeletedAt: Value(DateTime.utc(2026, 9, 6)),
          catalogAvailability: const Value('confirmedMissing'),
        ),
      );
      api.artists.add(const Artist(id: 'artist-1', name: 'Artist'));
      api.fastPathPages[0] = const <Album>[
        Album(
          id: 'album-1',
          name: 'Album',
          artistId: 'artist-1',
          artist: 'Artist',
          songCount: 1,
        ),
      ];
      api.albumDetails['album-1'] = const Album(
        id: 'album-1',
        name: 'Album',
        artistId: 'artist-1',
        songCount: 1,
        songs: <Song>[
          Song(
            id: 'song-return',
            title: 'Track',
            albumId: 'album-1',
            artistId: 'artist-1',
          ),
        ],
      );

      final result = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );

      expect(result.status, LibrarySyncStatus.succeeded);
      final song = await database.libraryDao.getSongById('song-return');
      expect(song, isNotNull);
      // Snapshot observation proves presence: absence markers clear and
      // the row rejoins its album.
      expect(song!.serverDeletedAt, isNull);
      expect(song.catalogAvailability, isNull);
      expect(song.isProvisional, isFalse);
      expect(song.albumId, 'album-1');
    }, skip: !sqliteAvailable);

    // Unmatched downloads registered by a database repair (#964): a server
    // song row in the retained shape plus a permanent cache row.
    Future<File> registerUnmatched(String id) async {
      // Its own directory: two checks on one machine must not share the file.
      final folder = Directory.systemTemp.createTempSync('navis-unmatched-');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/$id.mp3')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      await database.libraryDao.registerUnmatchedDownload(
        identityHint: id,
        fallbackId: 'local-file-$id',
        title: 'Old Title',
        artistName: 'Old Artist',
        filePath: file.path,
        fileSize: 3,
        format: 'mp3',
        suffix: 'mp3',
      );
      return file;
    }

    void serveCatalog(String songId) {
      api.artists.add(const Artist(id: 'artist-1', name: 'Artist'));
      api.fastPathPages[0] = const <Album>[
        Album(
          id: 'album-1',
          name: 'Album',
          artistId: 'artist-1',
          artist: 'Artist',
          songCount: 1,
        ),
      ];
      api.albumDetails['album-1'] = Album(
        id: 'album-1',
        name: 'Album',
        artistId: 'artist-1',
        songCount: 1,
        songs: <Song>[
          Song(
            id: songId,
            title: 'Track',
            albumId: 'album-1',
            artistId: 'artist-1',
          ),
        ],
      );
    }

    test('a full sync whose catalog lacks an unmatched download keeps its row '
        'and cache row', () async {
      await saveSession();
      final file = await registerUnmatched('old-song');
      serveCatalog('other-song');

      final result = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );

      expect(result.status, LibrarySyncStatus.succeeded);
      final song = await database.libraryDao.getSongById('old-song');
      expect(song, isNotNull);
      expect(song!.title, 'Old Title');
      expect(song.serverDeletedAt, isNotNull);
      expect(song.catalogAvailability, 'confirmedMissing');
      final cached = await database.cacheDao.getCachedTrack('old-song');
      expect(cached?.filePath, file.path);
      expect(cached?.cacheType, CacheType.permanent);
    }, skip: !sqliteAvailable);

    test('a later catalog that lists the unmatched id turns it into a normal '
        'download', () async {
      await saveSession();
      await registerUnmatched('old-song');
      serveCatalog('old-song');

      final result = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );

      expect(result.status, LibrarySyncStatus.succeeded);
      final song = (await database.libraryDao.getSongById('old-song'))!;
      expect(song.serverDeletedAt, isNull);
      expect(song.catalogAvailability, isNull);
      expect(song.albumId, 'album-1');
      expect(
        (await database.cacheDao.getCachedTrack('old-song'))?.cacheType,
        CacheType.permanent,
      );
    }, skip: !sqliteAvailable);

    test('compatibility audit rotates at most 24 artists per run', () async {
      final cursor = DateTime.utc(2026, 1, 1);
      await saveSession(
        lastSynced: DateTime.now(),
        capabilitiesJson: jsonEncode(<String, Object?>{
          'navis': <String, Object?>{
            'libraryIndexesCursor': cursor.toIso8601String(),
            'libraryHealthCheckedAt': DateTime.now().toUtc().toIso8601String(),
          },
        }),
      );
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: const Value(1),
          lastAuxiliarySyncedAt: Value(DateTime.now()),
        ),
      );
      final artists = List<Artist>.generate(
        30,
        (index) => Artist(id: 'artist-$index', name: 'Artist $index'),
      );
      api.indexes = Indexes(lastModified: cursor, shortcut: artists);
      for (final artist in artists) {
        api.artistDetails[artist.id] = artist;
      }

      final first = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.compatibilityAudit),
      );
      final firstRequests = api.calls
          .where((call) => call.startsWith('getArtist:'))
          .length;
      final firstState = await database.librarySyncDao.getOrCreateState(1);

      expect(first.status, LibrarySyncStatus.succeeded);
      expect(firstRequests, 24);
      expect(firstState.auditOffset, 24);
      expect(firstState.lastAuditAt, isNotNull);

      api.calls.clear();
      final second = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.compatibilityAudit),
      );
      final secondRequests = api.calls
          .where((call) => call.startsWith('getArtist:'))
          .length;
      final secondState = await database.librarySyncDao.getOrCreateState(1);

      expect(second.status, LibrarySyncStatus.succeeded);
      expect(secondRequests, 6);
      expect(secondState.auditOffset, 0);
    }, skip: !sqliteAvailable);

    test('album detail with conflicting parent remains unresolved', () async {
      await saveSession();
      api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
      api.artistDetails['artist-1'] = const Artist(
        id: 'artist-1',
        name: 'Artist 1',
        albums: <Album>[
          Album(id: 'album-1', name: 'Album 1', artistId: 'artist-1'),
        ],
      );
      api.fastPathPages[0] = const <Album>[
        Album(
          id: 'album-1',
          name: 'Album 1',
          artist: 'Artist 1',
          artistId: 'artist-1',
        ),
      ];
      api.albumDetails['album-1'] = const Album(
        id: 'album-1',
        name: 'Album 1',
        songs: <Song>[
          Song(
            id: 'song-1',
            title: 'Song 1',
            albumId: 'missing-album-id',
            artistId: 'artist-1',
          ),
        ],
      );

      final state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );
      final songRows = await database.select(database.songsTable).get();

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(songRows, isEmpty);
      expect(
        (await database.libraryDao.getAlbumById('album-1'))!.songsHydrated,
        isFalse,
      );
      expect(state.freshness, LibrarySyncFreshness.verificationPending);
    }, skip: !sqliteAvailable);

    test(
      'fast-path metadata sync emits incremental album discovery progress',
      () async {
        await saveSession();
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artist: 'Artist 1',
            artistId: 'artist-1',
          ),
          Album(
            id: 'album-2',
            name: 'Album 2',
            artist: 'Artist 1',
            artistId: 'artist-1',
          ),
        ];
        api.fastPathPages[2] = const <Album>[
          Album(
            id: 'album-3',
            name: 'Album 3',
            artist: 'Artist 1',
            artistId: 'artist-1',
          ),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          artist: 'Artist 1',
          artistId: 'artist-1',
          songs: <Song>[],
        );
        api.albumDetails['album-2'] = const Album(
          id: 'album-2',
          name: 'Album 2',
          artist: 'Artist 1',
          artistId: 'artist-1',
          songs: <Song>[],
        );
        api.albumDetails['album-3'] = const Album(
          id: 'album-3',
          name: 'Album 3',
          artist: 'Artist 1',
          artistId: 'artist-1',
          songs: <Song>[],
        );

        final localEngine = serialDriftEngine(
          api: api,
          database: database,
          repository: serverConfigRepository,
          fastPathPageSize: 2,
        );

        final progress = <LibrarySyncState>[];
        await localEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
          onProgress: progress.add,
        );

        final albumStageProgress = progress
            .where((state) => state.stage == LibrarySyncStage.fetchingAlbums)
            .where((state) => state.processed != null && state.total != null)
            .toList(growable: false);

        expect(albumStageProgress.length, greaterThanOrEqualTo(2));
        expect(albumStageProgress.first.processed, 2);
        expect(albumStageProgress.last.processed, 3);
        expect(albumStageProgress.last.total, 3);
      },
      skip: !sqliteAvailable,
    );

    test(
      'continues catalog pagination after a server-capped short album page',
      () async {
        await saveSession();
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        for (var index = 0; index < 5; index++) {
          final albumNumber = index + 1;
          final album = Album(
            id: 'album-$albumNumber',
            name: 'Album $albumNumber',
            artistId: 'artist-1',
          );
          api.fastPathPages
              .putIfAbsent(
                index < 2
                    ? 0
                    : index < 4
                    ? 2
                    : 4,
                () => <Album>[],
              )
              .add(album);
          api.albumDetails[album.id] = Album(
            id: album.id,
            name: album.name,
            songs: <Song>[],
          );
        }
        final cappedPageEngine = DriftLibrarySyncEngine(
          api: api,
          database: database,
          serverConfigRepository: serverConfigRepository,
          fastPathPageSize: 4,
          writeChunkSize: 8,
        );

        final state = await cappedPageEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(
          api.calls,
          containsAll(<String>[
            'getAlbumListPage:0:4',
            'getAlbumListPage:2:4',
            'getAlbumListPage:4:4',
            'getAlbumListPage:5:4',
          ]),
        );
        expect(await database.libraryDao.getAllAlbums(), hasLength(5));
      },
      skip: !sqliteAvailable,
    );

    group('album repeated across catalog pages', () {
      // A server whose album list shifts while Navis pages through it (an
      // album added mid-repair, or ties in name order) returns the album at a
      // page boundary on both pages.
      Album header(String id) => Album(id: id, name: id, artistId: 'artist-1');

      DriftLibrarySyncEngine shiftedCatalogEngine() {
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = [header('a'), header('b')];
        api.fastPathPages[2] = [header('b'), header('c')];
        api.fastPathPages[4] = [header('d')];
        api.newestPages[0] = [
          header('d'),
          header('c'),
          header('b'),
          header('a'),
        ];
        for (final id in ['a', 'b', 'c', 'd']) {
          api.albumDetails[id] = Album(
            id: id,
            name: id,
            artistId: 'artist-1',
            songs: const <Song>[],
          );
        }
        return DriftLibrarySyncEngine(
          api: api,
          database: database,
          serverConfigRepository: serverConfigRepository,
          fastPathPageSize: 2,
        );
      }

      Future<Set<String>> albumIds() async =>
          (await database.libraryDao.getAllAlbums())
              .map((album) => album.id)
              .toSet();

      test('still completes the repair', () async {
        await saveSession();
        final localEngine = shiftedCatalogEngine();

        final state = await localEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(await albumIds(), {'a', 'b', 'c', 'd'});
      }, skip: !sqliteAvailable);

      test(
        'completes when an interrupted repair resumes its saved pages',
        () async {
          await saveSession();
          final localEngine = shiftedCatalogEngine();
          api.fastPathErrors[4] = const SubsonicConnectionException('offline');
          expect(
            (await localEngine.executeSyncPlan(
              syncPlanForTest(LibrarySyncPlanKind.fullRepair),
            )).status,
            LibrarySyncStatus.failed,
          );

          api.fastPathErrors.clear();
          final resumed = await localEngine.executeSyncPlan(
            syncPlanForTest(LibrarySyncPlanKind.fullRepair),
          );

          expect(resumed.status, LibrarySyncStatus.succeeded);
          expect(await albumIds(), {'a', 'b', 'c', 'd'});
          // The middle page came from its saved checkpoint, not a new request.
          expect(
            api.calls.where((call) => call == 'getAlbumListPage:2:2'),
            hasLength(2),
          );
        },
        skip: !sqliteAvailable,
      );

      test('in the newest list keeps its first rank', () async {
        await saveSession();
        final localEngine = shiftedCatalogEngine();
        api.fastPathPages
          ..clear()
          ..[0] = [header('a'), header('b')]
          ..[2] = [header('c'), header('d')];
        // The server caps the first page at two albums, then an album added
        // during the scan shifts the list so 'c' comes back.
        api.newestPages
          ..clear()
          ..[0] = [header('d'), header('c')]
          ..[2] = [header('c'), header('b'), header('a')];

        final state = await localEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        final ranks = {
          for (final album in await database.libraryDao.getAllAlbums())
            album.id: album.recentlyAddedRank,
        };
        expect(ranks, {'d': 0, 'c': 1, 'b': 3, 'a': 4});
      }, skip: !sqliteAvailable);

      test('fails a newest list that loops without new albums', () async {
        await saveSession();
        final localEngine = shiftedCatalogEngine();
        api.fastPathPages
          ..clear()
          ..[0] = [header('a'), header('b')]
          ..[2] = [header('c'), header('d')];
        api.newestPages
          ..clear()
          ..[0] = [header('d'), header('c')]
          ..[2] = [header('c'), header('d')];

        final state = await localEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.failed);
      }, skip: !sqliteAvailable);
    });

    test('catalog snapshot revalidates its boundary before resuming committed pages', () async {
      await saveSession();
      api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
      api.fastPathPages[0] = const <Album>[
        Album(id: 'album-1', name: 'Album 1', artistId: 'artist-1'),
        Album(id: 'album-2', name: 'Album 2', artistId: 'artist-1'),
      ];
      api.fastPathErrors[2] = const SubsonicConnectionException('offline');
      for (final id in <String>['album-1', 'album-2', 'album-3']) {
        api.albumDetails[id] = Album(
          id: id,
          name: id,
          artistId: 'artist-1',
          songs: <Song>[],
        );
      }
      final localEngine = serialDriftEngine(
        api: api,
        database: database,
        repository: serverConfigRepository,
        fastPathPageSize: 2,
      );

      final interrupted = await localEngine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );
      expect(interrupted.status, LibrarySyncStatus.failed);
      expect(
        (await database.librarySyncDao.getOrCreateState(1)).currentGeneration,
        0,
      );

      api.fastPathErrors.remove(2);
      api.fastPathPages[2] = const <Album>[
        Album(id: 'album-3', name: 'Album 3', artistId: 'artist-1'),
      ];
      final resumed = await localEngine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );

      expect(resumed.status, LibrarySyncStatus.succeeded);
      expect(
        api.calls.where((call) => call == 'getAlbumListPage:0:2'),
        hasLength(2),
      );
      expect(
        api.calls.where((call) => call == 'getAlbumListPage:2:2'),
        hasLength(2),
      );
      expect(
        (await database.librarySyncDao.getOrCreateState(1)).currentGeneration,
        1,
      );
    }, skip: !sqliteAvailable);

    for (final boundary in [0, 2]) {
      test(
        'changed saved boundary $boundary rebuilds the interrupted candidate',
        () async {
          await saveSession();
          api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
          Album header(String id) =>
              Album(id: id, name: id, artistId: 'artist-1');
          api.fastPathPages[0] = [header('a'), header('b')];
          api.fastPathPages[2] = [header('c'), header('d')];
          api.fastPathErrors[4] = const SubsonicConnectionException('offline');
          for (final id in ['a', 'b', 'c', 'd', 'e', 'replacement']) {
            api.albumDetails[id] = header(id);
          }
          final localEngine = DriftLibrarySyncEngine(
            api: api,
            database: database,
            serverConfigRepository: serverConfigRepository,
            fastPathPageSize: 2,
          );
          expect(
            (await localEngine.executeSyncPlan(
              syncPlanForTest(LibrarySyncPlanKind.fullRepair),
            )).status,
            LibrarySyncStatus.failed,
          );
          final removed = api.fastPathPages[boundary]!.first.id;
          api.fastPathPages[boundary] = [
            header('replacement'),
            api.fastPathPages[boundary]!.last,
          ];
          api.fastPathErrors.clear();
          api.fastPathPages[4] = [header('e')];
          expect(
            (await localEngine.executeSyncPlan(
              syncPlanForTest(LibrarySyncPlanKind.fullRepair),
            )).status,
            LibrarySyncStatus.succeeded,
          );
          final ids = (await database.libraryDao.getAllAlbums())
              .map((row) => row.id)
              .toSet();
          expect(ids, hasLength(5));
          expect(ids, contains('replacement'));
          expect(ids, isNot(contains(removed)));
        },
        skip: !sqliteAvailable,
      );
    }

    test(
      'fresh candidate discards stale checkpoints for a reused generation',
      () async {
        await saveSession();
        await database.librarySyncDao.enqueueWork(
          serverId: 1,
          kind: 'catalogAlbumPage',
          entityId: '1:0',
          priority: 40,
        );
        final staleWork = await database.librarySyncDao.getWork(
          serverId: 1,
          kind: 'catalogAlbumPage',
          entityId: '1:0',
        );
        await database.librarySyncDao.updateCheckpoint(
          staleWork!.id,
          checkpointJson: jsonEncode(<String, Object>{
            'count': 1,
            'hasMore': false,
            'signature': 'stale',
          }),
        );
        await database.librarySyncDao.markCompleted(
          staleWork.id,
          preserveCheckpoint: true,
        );
        api.artists.add(
          const Artist(id: 'artist-1', name: 'Artist 1', albumCount: 1),
        );
        api.fastPathPages[0] = const <Album>[
          Album(id: 'album-1', name: 'Album 1', artistId: 'artist-1'),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          artistId: 'artist-1',
          songs: <Song>[],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        final albums = await database.libraryDao.getAllAlbums();

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(api.calls, contains('getAlbumListPage:0:500'));
        expect(albums.single.id, 'album-1');
      },
      skip: !sqliteAvailable,
    );

    test(
      'candidate with reported albums cannot promote an empty album catalog',
      () async {
        await saveSession();
        await database.libraryDao.replaceArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'existing-artist',
            name: 'Artist',
          ),
        ]);
        await database.batch(
          (batch) =>
              batch.insertAll(database.albumsTable, <AlbumsTableCompanion>[
                AlbumsTableCompanion.insert(
                  serverId: const Value(1),
                  id: 'existing-album',
                  name: 'Existing Album',
                  artistId: const Value('existing-artist'),
                ),
              ]),
        );
        api.artists.add(
          const Artist(id: 'artist-1', name: 'Artist 1', albumCount: 1),
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        final albums = await database.libraryDao.getAllAlbums();

        expect(state.status, LibrarySyncStatus.failed);
        expect(albums.single.id, 'existing-album');
        expect(
          (await database.librarySyncDao.getOrCreateState(1)).currentGeneration,
          0,
        );
      },
      skip: !sqliteAvailable,
    );

    test('fast-path fallback uses per-artist expansion when endpoint is unsupported', () async {
      await saveSession();
      api.throwOnFastPath = const SubsonicNotFoundException(message: 'missing');
      api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
      api.artistDetails['artist-1'] = const Artist(
        id: 'artist-1',
        name: 'Artist 1',
        albums: <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artist: 'Artist 1',
            artistId: 'artist-1',
          ),
        ],
      );
      api.albumDetails['album-1'] = const Album(
        id: 'album-1',
        name: 'Album 1',
        songs: <Song>[Song(id: 'song-1', title: 'Song 1')],
      );

      final state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(api.calls, contains('getArtist:artist-1'));
    }, skip: !sqliteAvailable);

    test('bulk song fast path hydrates songs without per-album requests when compatible', () async {
      await seedNineAlbumBulkCatalog();
      api.bulkSongPages[0] = nineBulkSongs();

      final state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );
      final songs = await database.select(database.songsTable).get();

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(api.calls, contains('searchSongsPage::0:1'));
      expect(api.calls, contains('searchSongsPage::0:1000'));
      expect(api.calls.where((call) => call.startsWith('getAlbum:')), isEmpty);
      expect(songs.length, 9);
    }, skip: !sqliteAvailable);

    test(
      'bulk song fast path continues after a server silently caps page size',
      () async {
        await saveSession();
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = List<Album>.generate(
          4,
          (index) => Album(
            id: 'album-${index + 1}',
            name: 'Album ${index + 1}',
            artistId: 'artist-1',
            artist: 'Artist 1',
            songCount: 1,
          ),
        );
        api.bulkSongPages[0] = List<Song>.generate(
          2,
          (index) => Song(
            id: 'song-${index + 1}',
            title: 'Song ${index + 1}',
            albumId: 'album-${index + 1}',
            artistId: 'artist-1',
          ),
        );
        api.bulkSongPages[2] = List<Song>.generate(
          2,
          (index) => Song(
            id: 'song-${index + 3}',
            title: 'Song ${index + 3}',
            albumId: 'album-${index + 3}',
            artistId: 'artist-1',
          ),
        );
        final cappedPageEngine = DriftLibrarySyncEngine(
          api: api,
          database: database,
          serverConfigRepository: serverConfigRepository,
          fastPathPageSize: 4,
          bulkSearchPageSize: 3,
          writeChunkSize: 2,
        );

        final state = await cappedPageEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        final songs = await database.select(database.songsTable).get();

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(api.calls, contains('searchSongsPage::0:3'));
        expect(api.calls, contains('searchSongsPage::2:3'));
        expect(
          api.calls.where((call) => call.startsWith('getAlbum:')),
          isEmpty,
        );
        expect(songs, hasLength(4));
      },
      skip: !sqliteAvailable,
    );

    test(
      'bulk song fast path emits incremental hydration progress updates',
      () async {
        await seedNineAlbumBulkCatalog();
        api.bulkSongPages[0] = List<Song>.generate(
          3,
          (index) => Song(
            id: 'song-${index + 1}',
            title: 'Song ${index + 1}',
            albumId: 'album-${index + 1}',
            artistId: 'artist-1',
          ),
        );
        api.bulkSongPages[3] = List<Song>.generate(
          3,
          (index) => Song(
            id: 'song-${index + 4}',
            title: 'Song ${index + 4}',
            albumId: 'album-${index + 4}',
            artistId: 'artist-1',
          ),
        );
        api.bulkSongPages[6] = List<Song>.generate(
          3,
          (index) => Song(
            id: 'song-${index + 7}',
            title: 'Song ${index + 7}',
            albumId: 'album-${index + 7}',
            artistId: 'artist-1',
          ),
        );

        final bulkEngine = serialDriftEngine(
          api: api,
          database: database,
          repository: serverConfigRepository,
          bulkSearchPageSize: 3,
        );

        final progress = <LibrarySyncState>[];
        await bulkEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
          onProgress: progress.add,
        );

        // The sync window lists its steps off this mode (#1846).
        expect(
          progress
              .where((s) => s.stage == LibrarySyncStage.fetchingSongs)
              .map((s) => s.mode)
              .toSet(),
          {LibrarySyncMode.forceFull},
        );

        final hydrationProgress = progress
            .where((state) => state.stage == LibrarySyncStage.fetchingSongs)
            .where((state) => state.processed != null)
            .map((state) => state.processed!)
            .toList(growable: false);

        expect(hydrationProgress, isNotEmpty);
        expect(hydrationProgress.any((count) => count > 0), isTrue);
        expect(hydrationProgress.last, greaterThanOrEqualTo(9));
        final indexedSongs = progress
            .where((state) => state.fastPathActive)
            .map((state) => state.songIndexEntriesScanned)
            .toList(growable: false);
        expect(indexedSongs, containsAllInOrder(<int>[3, 6, 9]));
      },
      skip: !sqliteAvailable,
    );

    test(
      'carries forward a stable bulk-index tail before album-detail fallback',
      () async {
        await saveSession();
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artist: 'Artist 1',
            artistId: 'artist-1',
            songCount: 1,
          ),
          Album(
            id: 'album-2',
            name: 'Album 2',
            artist: 'Artist 1',
            artistId: 'artist-1',
            songCount: 1,
          ),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          artist: 'Artist 1',
          artistId: 'artist-1',
          songs: <Song>[
            Song(id: 'song-1', title: 'Song 1', artistId: 'artist-1'),
          ],
        );
        api.albumDetails['album-2'] = const Album(
          id: 'album-2',
          name: 'Album 2',
          artist: 'Artist 1',
          artistId: 'artist-1',
          songs: <Song>[
            Song(id: 'song-2', title: 'Song 2', artistId: 'artist-1'),
          ],
        );

        // Seed the committed catalog through the authoritative fallback: the
        // completed bulk index omits both candidate albums.
        api.bulkSongPages[0] = const <Song>[
          Song(
            id: 'unrelated-song',
            title: 'Unrelated song',
            albumId: 'unrelated-album',
            artistId: 'artist-1',
          ),
        ];
        final tailEngine = serialDriftEngine(
          api: api,
          database: database,
          repository: serverConfigRepository,
          writeChunkSize: 1,
        );
        await tailEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        // The compatible bulk index now completes but omits album-1, as a
        // capped global song index does. Its unchanged hydrated local songs
        // should be reused without another getAlbum call.
        api.calls.clear();
        final result = await tailEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.catalogSnapshot),
        );

        expect(result.status, LibrarySyncStatus.succeeded);
        expect(api.calls, contains('searchSongsPage::0:1000'));
        expect(api.calls.where((call) => call == 'getAlbum:album-1'), isEmpty);
        expect(api.calls.where((call) => call == 'getAlbum:album-2'), isEmpty);
        final songs = await database.select(database.songsTable).get();
        expect(songs.map((song) => song.id), contains('song-1'));

        // Explicit repair re-fetches even an unchanged stable tail.
        api.calls.clear();
        final repair = await tailEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        expect(repair.status, LibrarySyncStatus.succeeded);
        expect(api.calls, contains('getAlbum:album-1'));
        expect(api.calls, contains('getAlbum:album-2'));
      },
      skip: !sqliteAvailable,
    );

    test(
      'bulk song hydration progress never counts observed albums as complete',
      () async {
        await saveSession();
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artist: 'Artist 1',
            artistId: 'artist-1',
            songCount: 2,
          ),
          Album(
            id: 'album-2',
            name: 'Album 2',
            artist: 'Artist 1',
            artistId: 'artist-1',
            songCount: 2,
          ),
        ];
        api.bulkSongPages[0] = const <Song>[
          Song(
            id: 'song-1',
            title: 'Song 1',
            albumId: 'album-1',
            artistId: 'artist-1',
          ),
          Song(
            id: 'song-3',
            title: 'Song 3',
            albumId: 'album-2',
            artistId: 'artist-1',
          ),
        ];
        api.bulkSongPages[2] = const <Song>[
          Song(
            id: 'song-2',
            title: 'Song 2',
            albumId: 'album-1',
            artistId: 'artist-1',
          ),
        ];
        api.albumDetails['album-2'] = const Album(
          id: 'album-2',
          name: 'Album 2',
          artist: 'Artist 1',
          artistId: 'artist-1',
          songs: <Song>[
            Song(id: 'song-3', title: 'Song 3', artistId: 'artist-1'),
            Song(id: 'song-4', title: 'Song 4', artistId: 'artist-1'),
          ],
        );

        final bulkEngine = serialDriftEngine(
          api: api,
          database: database,
          repository: serverConfigRepository,
          bulkSearchPageSize: 2,
          writeChunkSize: 1,
        );

        final progress = <LibrarySyncState>[];
        final result = await bulkEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
          onProgress: progress.add,
        );

        final hydrationProgress = progress
            .where((state) => state.stage == LibrarySyncStage.fetchingSongs)
            .where((state) => state.processed != null)
            .map((state) => state.processed!)
            .toList(growable: false);

        expect(result.status, LibrarySyncStatus.succeeded);
        expect(hydrationProgress, isNotEmpty);
        for (var index = 1; index < hydrationProgress.length; index++) {
          expect(
            hydrationProgress[index],
            greaterThanOrEqualTo(hydrationProgress[index - 1]),
            reason: 'Durable hydration progress must not move backwards.',
          );
        }
      },
      skip: !sqliteAvailable,
    );

    test(
      'bulk song fast path with replay gain keeps fast-path hydration active',
      () async {
        await seedNineAlbumBulkCatalog();
        api.bulkSongPages[0] = List<Song>.generate(
          9,
          (index) => Song(
            id: 'song-${index + 1}',
            title: 'Song ${index + 1}',
            albumId: 'album-${index + 1}',
            artistId: 'artist-1',
            replayGain: const ReplayGain(
              trackGain: -4.5,
              albumGain: -3,
              trackPeak: 0.92,
              albumPeak: 0.95,
            ),
          ),
        );

        final bulkEngine = serialDriftEngine(
          api: api,
          database: database,
          repository: serverConfigRepository,
        );

        final state = await bulkEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        final songs = await database.select(database.songsTable).get();

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(
          api.calls.where((call) => call.startsWith('getAlbum:')),
          isEmpty,
        );
        expect(songs.length, 9);
        expect(songs.first.replayGainTrackGain, -4.5);
        expect(songs.first.replayGainAlbumGain, -3.0);
        expect(songs.first.replayGainTrackPeak, 0.92);
        expect(songs.first.replayGainAlbumPeak, 0.95);
      },
      skip: !sqliteAvailable,
    );

    test(
      'bulk song fast path gracefully falls back to per-album hydration',
      () async {
        await saveSession();
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = List<Album>.generate(
          9,
          (index) => Album(
            id: 'album-${index + 1}',
            name: 'Album ${index + 1}',
            artistId: 'artist-1',
          ),
        );
        api.throwOnSongSearch = const SubsonicGenericException(
          message: 'search unavailable',
        );
        for (var index = 0; index < 9; index++) {
          final albumId = 'album-${index + 1}';
          api.albumDetails[albumId] = Album(
            id: albumId,
            name: 'Album ${index + 1}',
            songs: <Song>[Song(id: 'song-${index + 1}', title: 'Song')],
          );
        }

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(
          api.calls.where((call) => call.startsWith('getAlbum:')).length,
          greaterThan(0),
        );
      },
      skip: !sqliteAvailable,
    );

    for (final fails in [false, true]) {
      test(
        'bulk capability writes preserve fresh updates (failure: $fails)',
        () async {
          await saveSession(
            capabilitiesJson: jsonEncode({
              'navis': {'bulkSongSearchWildcardQuery': ''},
            }),
          );
          final bulkApi = _BulkPageLibrarySyncApi();
          bulkApi.artists.add(const Artist(id: 'artist-1', name: 'Artist'));
          bulkApi.fastPathPages[0] = const [
            Album(
              id: 'album-1',
              name: 'Album',
              artistId: 'artist-1',
              songCount: 1,
            ),
          ];
          const song = Song(
            id: 'song-1',
            title: 'Song',
            albumId: 'album-1',
            artistId: 'artist-1',
          );
          bulkApi.bulkSongPages[0] = const [song];
          bulkApi.albumDetails['album-1'] = const Album(
            id: 'album-1',
            name: 'Album',
            songs: [song],
          );
          bulkApi.onBulkPage = () async {
            final config = await serverConfigRepository.getActiveServer();
            final capabilities =
                jsonDecode(config!.capabilitiesJson!) as Map<String, dynamic>;
            capabilities['provider'] = {'retained': true};
            (capabilities['navis'] as Map<String, dynamic>)['duringBulk'] =
                'retained';
            await serverConfigRepository.updateCapabilitiesJson(
              (await serverConfigRepository.getRetainedServer())!.id!,
              jsonEncode(capabilities),
            );
            if (fails) {
              throw const SubsonicGenericException(message: 'Unsupported');
            }
          };
          final bulkEngine = DriftLibrarySyncEngine(
            api: bulkApi,
            database: database,
            serverConfigRepository: serverConfigRepository,
          );

          final state = await bulkEngine.executeSyncPlan(
            syncPlanForTest(LibrarySyncPlanKind.fullRepair),
          );

          expect(state.status, LibrarySyncStatus.succeeded);
          final config = await serverConfigRepository.getActiveServer();
          final capabilities =
              jsonDecode(config!.capabilitiesJson!) as Map<String, dynamic>;
          final navis = capabilities['navis'] as Map<String, dynamic>;
          expect(capabilities['provider'], {'retained': true});
          expect(navis['duringBulk'], 'retained');
          expect(navis['bulkSongSearchWildcardQuery'], fails ? isNull : '');
          expect(await database.libraryDao.getSongById('song-1'), isNotNull);
        },
        skip: !sqliteAvailable,
      );
    }

    test(
      'index traversal preserves first raw duplicate and stable fingerprint',
      () async {
        await saveSession();
        api.getArtistsError = const SubsonicNotFoundException(
          message: 'Unsupported',
        );
        api.indexes = Indexes(
          lastModified: DateTime(2026),
          indexes: const [
            IndexesIndex(
              name: 'A',
              artists: [
                Artist(id: ' artist-1 ', name: 'First'),
                Artist(id: ' artist-1 ', name: 'Last'),
              ],
            ),
          ],
          shortcut: const [Artist(id: 'artist-2', name: 'Shortcut')],
          child: const [Artist(id: 'artist-2', name: 'Child')],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        final artists = await database.libraryDao.getAllArtists();
        expect(
          {for (final artist in artists) artist.id: artist.name},
          {' artist-1 ': 'First', 'artist-2': 'Shortcut'},
        );
        final config = await serverConfigRepository.getActiveServer();
        final navis =
            (jsonDecode(config!.capabilitiesJson!)
                    as Map<String, dynamic>)['navis']
                as Map<String, dynamic>;
        expect(
          navis['libraryIndexesFingerprint'],
          _testIndexesFingerprint(['artist-1', 'artist-2']),
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'stored bulk-song query is reused for small pending hydration batches',
      () async {
        await saveSession(
          capabilitiesJson: jsonEncode(<String, Object?>{
            'navis': <String, Object?>{'bulkSongSearchWildcardQuery': ''},
          }),
        );
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artistId: 'artist-1',
            artist: 'Artist 1',
            songCount: 1,
          ),
        ];
        api.bulkSongPages[0] = const <Song>[
          Song(
            id: 'song-1',
            title: 'Song 1',
            albumId: 'album-1',
            artistId: 'artist-1',
          ),
        ];

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(api.calls, contains('searchSongsPage::0:1'));
        expect(
          api.calls.where((call) => call.startsWith('getAlbum:')),
          isEmpty,
        );
      },
      skip: !sqliteAvailable,
    );

    test('bulk song fast path hydrates complete albums and falls back for partial albums', () async {
      await saveSession();
      api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
      api.fastPathPages[0] = const <Album>[
        Album(
          id: 'album-1',
          name: 'Album 1',
          artistId: 'artist-1',
          songCount: 2,
        ),
        Album(
          id: 'album-2',
          name: 'Album 2',
          artistId: 'artist-1',
          songCount: 2,
        ),
      ];
      api.bulkSongPages[0] = const <Song>[
        Song(
          id: 'song-1a',
          title: 'Song 1a',
          albumId: 'album-1',
          artistId: 'artist-1',
        ),
        Song(
          id: 'song-2a',
          title: 'Song 2a',
          albumId: 'album-2',
          artistId: 'artist-1',
        ),
        Song(
          id: 'song-2b',
          title: 'Song 2b',
          albumId: 'album-2',
          artistId: 'artist-1',
        ),
      ];
      api.albumDetails['album-1'] = const Album(
        id: 'album-1',
        name: 'Album 1',
        songs: <Song>[
          Song(
            id: 'song-1a',
            title: 'Song 1a',
            albumId: 'album-1',
            artistId: 'artist-1',
          ),
          Song(
            id: 'song-1b',
            title: 'Song 1b',
            albumId: 'album-1',
            artistId: 'artist-1',
          ),
        ],
      );

      final bulkEnabledEngine = serialDriftEngine(
        api: api,
        database: database,
        repository: serverConfigRepository,
        writeChunkSize: 1,
      );

      final state = await bulkEnabledEngine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );
      final songs = await database.select(database.songsTable).get();

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(api.calls, contains('getAlbum:album-1'));
      expect(api.calls, isNot(contains('getAlbum:album-2')));
      expect(
        songs.map((song) => song.id).toSet(),
        containsAll(<String>{'song-1a', 'song-1b', 'song-2a', 'song-2b'}),
      );
    }, skip: !sqliteAvailable);

    test('bulk song fast path reconciles complete album song sets', () async {
      await saveSession(
        capabilitiesJson: jsonEncode(<String, Object?>{
          'navis': <String, Object?>{'bulkSongSearchWildcardQuery': ''},
        }),
      );
      api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
      await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
        ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-1',
          name: 'Artist 1',
        ),
      ]);
      await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-1',
          name: 'Album 1',
          artistId: const Value('artist-1'),
          songCount: const Value(2),
          songsHydrated: const Value(true),
        ),
        AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-empty',
          name: 'Album Empty',
          artistId: const Value('artist-1'),
          songCount: const Value(1),
          songsHydrated: const Value(true),
        ),
      ]);
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'song-old',
          title: 'Old Song',
          albumId: const Value('album-1'),
        ),
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 'song-empty-old',
          title: 'Empty Old Song',
          albumId: const Value('album-empty'),
        ),
      ]);
      api.fastPathPages[0] = const <Album>[
        Album(
          id: 'album-1',
          name: 'Album 1',
          artistId: 'artist-1',
          songCount: 1,
        ),
        Album(
          id: 'album-empty',
          name: 'Album Empty',
          artistId: 'artist-1',
          songCount: 0,
        ),
      ];
      api.bulkSongPages[0] = const <Song>[
        Song(
          id: 'song-new',
          title: 'New Song',
          albumId: 'album-1',
          artistId: 'artist-1',
        ),
      ];

      final state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );
      final songs = await database.select(database.songsTable).get();

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(api.calls, contains('searchSongsPage::0:1000'));
      expect(api.calls.where((call) => call.startsWith('getAlbum:')), isEmpty);
      expect(songs.map((song) => song.id).toSet(), <String>{'song-new'});
    }, skip: !sqliteAvailable);

    test(
      'song hydration tolerates unknown artist ids by storing null artistId',
      () async {
        await saveSession();
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artistId: 'artist-1',
            artist: 'Artist 1',
          ),
        ];
        api.bulkSongPages[0] = const <Song>[
          Song(
            id: 'song-unknown-artist',
            title: 'Song Unknown Artist',
            albumId: 'album-1',
            artistId: 'artist-missing',
            artist: 'Missing Artist',
          ),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          songs: <Song>[
            Song(
              id: 'song-unknown-artist',
              title: 'Song Unknown Artist',
              albumId: 'album-1',
              artistId: 'artist-missing',
              artist: 'Missing Artist',
            ),
          ],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        final songs = await database.select(database.songsTable).get();

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(songs, hasLength(1));
        expect(songs.single.id, 'song-unknown-artist');
        expect(songs.single.artistId, isNull);
        expect(songs.single.artistName, 'Missing Artist');
      },
      skip: !sqliteAvailable,
    );

    test('staleness gate skips sync when session is fresh', () async {
      await saveSession(
        lastSynced: DateTime.now(),
        lastFullSyncedAt: DateTime.now(),
      );

      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: const Value(1),
          currentGeneration: const Value(1),
          providerFingerprint: const Value('https://example.com|1.16.1'),
          lastCheckedAt: Value(DateTime.now()),
          lastAuditAt: Value(DateTime.now()),
          lastAuxiliarySyncedAt: Value(DateTime.now()),
        ),
      );
      for (final target in [
        const LibrarySyncTarget.starred(),
        const LibrarySyncTarget.playlistHeaders(),
      ]) {
        await database.librarySyncDao.enqueueWork(
          serverId: 1,
          kind: LibrarySyncPlanKind.targetedHydration.name,
          entityId: librarySyncTargetWorkKey(target),
          priority: 1,
        );
        final work = await database.librarySyncDao.getWork(
          serverId: 1,
          kind: LibrarySyncPlanKind.targetedHydration.name,
          entityId: librarySyncTargetWorkKey(target),
        );
        await database.librarySyncDao.markCompleted(work!.id);
      }
      final coordinator = AdaptiveLibrarySyncCoordinator(
        executor: engine,
        database: database,
        serverConfigRepository: serverConfigRepository,
        networkType: NetworkType.other,
        staleAfter: const Duration(hours: 1),
        readHasActivePlayback: () => false,
      );
      final state = await coordinator.requestSync(
        const LibrarySyncRequest.automatic(),
      );

      expect(state.status, LibrarySyncStatus.skipped);
      expect(api.calls, isEmpty);
    }, skip: !sqliteAvailable);

    test('incremental sync only requests changed artists/albums', () async {
      await saveSession(
        lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
        lastFullSyncedAt: DateTime.now(),
      );
      await database.libraryDao.replaceArtists(<ArtistsTableCompanion>[
        ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-old',
          name: 'Artist Old',
        ),
      ]);
      api.indexes = const Indexes(
        indexes: <IndexesIndex>[
          IndexesIndex(
            name: 'A',
            artists: <Artist>[Artist(id: 'artist-1', name: 'Artist 1')],
          ),
        ],
      );
      api.notFoundArtistIds.add('artist-old');
      api.artistDetails['artist-1'] = const Artist(
        id: 'artist-1',
        name: 'Artist 1',
        albums: <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artist: 'Artist 1',
            artistId: 'artist-1',
          ),
        ],
      );
      api.albumDetails['album-1'] = const Album(
        id: 'album-1',
        name: 'Album 1',
        songs: <Song>[Song(id: 'song-1', title: 'Song 1', albumId: 'album-1')],
      );

      final state = await engine.executeSyncPlan(
        syncPlanForTest(
          LibrarySyncPlanKind.deltaReconcile,
          intent: SyncRunIntent.automaticCatalogCheck,
        ),
      );

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(state.mode, LibrarySyncMode.incremental);
      expect(api.calls, contains('getIndexes'));
      expect(api.calls, contains('getArtist:artist-1'));
      expect(api.calls, contains('getArtist:artist-old'));
      expect(api.calls, contains('getAlbum:album-1'));
    }, skip: !sqliteAvailable);

    test(
      'server cursor survives clock skew and advances only after completion',
      () async {
        final serverCursor = DateTime.utc(2020, 1, 2);
        await saveSession(
          lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
          lastFullSyncedAt: DateTime.now(),
        );
        api.indexes = Indexes(lastModified: serverCursor);

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
        );
        final config = await serverConfigRepository.getActiveServer();
        final capabilities =
            jsonDecode(config!.capabilitiesJson!) as Map<String, dynamic>;
        final navis = capabilities['navis'] as Map<String, dynamic>;

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(api.requestedIndexesCursors.single, isNull);
        expect(
          DateTime.parse(navis['libraryIndexesCursor'] as String).toUtc(),
          serverCursor,
        );
        expect(config.lastSynced!.isAfter(serverCursor), isTrue);
      },
      skip: !sqliteAvailable,
    );

    test(
      'full index snapshot drains across bounded verification passes',
      () async {
        await saveSession(
          lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
          lastFullSyncedAt: DateTime.now(),
        );
        final artists = List<Artist>.generate(
          170,
          (index) =>
              Artist(id: 'artist-${index + 1}', name: 'Artist ${index + 1}'),
        );
        api.indexes = Indexes(
          lastModified: DateTime.utc(2026, 2, 1),
          indexes: <IndexesIndex>[IndexesIndex(name: 'A', artists: artists)],
        );
        for (final artist in artists) {
          api.artistDetails[artist.id] = artist;
        }

        final first = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
        );
        final firstArtistCalls = api.calls
            .where((call) => call.startsWith('getArtist:'))
            .length;

        expect(first.status, LibrarySyncStatus.succeeded);
        expect(firstArtistCalls, 48);
        expect(first.remainingVerificationCount, 122);
        expect(first.freshness, LibrarySyncFreshness.verificationPending);
        var config = await serverConfigRepository.getActiveServer();
        var navis =
            jsonDecode(config!.capabilitiesJson!)['navis']
                as Map<String, dynamic>;
        expect(navis['libraryIndexesCursor'], isNull);

        var next = first;
        final continuationCallCounts = <int>[];
        while (next.remainingVerificationCount > 0) {
          api.calls.clear();
          next = await engine.executeSyncPlan(
            syncPlanForTest(
              LibrarySyncPlanKind.deltaReconcile,
              intent: SyncRunIntent.automaticCatalogCheck,
            ),
          );
          continuationCallCounts.add(
            api.calls.where((call) => call.startsWith('getArtist:')).length,
          );
        }

        expect(continuationCallCounts, <int>[24, 24, 24, 24, 24, 2]);
        expect(next.status, LibrarySyncStatus.succeeded);
        expect(next.remainingVerificationCount, 0);
        expect(next.freshness, LibrarySyncFreshness.current);
        config = await serverConfigRepository.getActiveServer();
        navis =
            jsonDecode(config!.capabilitiesJson!)['navis']
                as Map<String, dynamic>;
        expect(navis['libraryIndexesCursor'], isNotNull);
        expect(api.requestedIndexesCursors, everyElement(isNull));
      },
      skip: !sqliteAvailable,
    );

    test(
      'new cursor preserves the unverified artist tail before restarting audit',
      () async {
        await saveSession(
          lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
          lastFullSyncedAt: DateTime.now(),
        );
        final artists = List<Artist>.generate(
          100,
          (index) => Artist(
            id: 'artist-${index.toString().padLeft(3, '0')}',
            name: 'Artist $index',
          ),
        );
        for (final artist in artists) {
          api.artistDetails[artist.id] = artist;
        }
        api.indexes = Indexes(
          lastModified: DateTime.utc(2026, 2, 1),
          indexes: <IndexesIndex>[IndexesIndex(name: 'A', artists: artists)],
        );

        final first = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
        );
        final firstIds = api.calls
            .where((call) => call.startsWith('getArtist:'))
            .map((call) => call.substring('getArtist:'.length))
            .toSet();
        expect(first.remainingVerificationCount, 52);

        const added = Artist(id: 'artist-new', name: 'Artist New');
        api.artistDetails[added.id] = added;
        api.indexes = Indexes(
          lastModified: DateTime.utc(2026, 2, 2),
          indexes: <IndexesIndex>[
            IndexesIndex(name: 'A', artists: <Artist>[added, ...artists]),
          ],
        );
        api.calls.clear();

        final second = await engine.executeSyncPlan(
          syncPlanForTest(
            LibrarySyncPlanKind.deltaReconcile,
            intent: SyncRunIntent.automaticCatalogCheck,
          ),
        );
        final secondIds = api.calls
            .where((call) => call.startsWith('getArtist:'))
            .map((call) => call.substring('getArtist:'.length))
            .toSet();

        expect(second.status, LibrarySyncStatus.succeeded);
        expect(secondIds, contains(added.id));
        expect(secondIds.intersection(firstIds), isEmpty);
        expect(second.remainingVerificationCount, 77);
      },
      skip: !sqliteAvailable,
    );

    test(
      'a newer album moves its pending artist to the front of the tail',
      () async {
        await saveSession(
          lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
          lastFullSyncedAt: DateTime.now(),
        );
        final artists = List<Artist>.generate(100, (index) {
          final id = 'artist-${index.toString().padLeft(3, '0')}';
          return Artist(id: id, name: id);
        });
        for (final artist in artists) {
          api.artistDetails[artist.id] = artist;
        }
        api.indexes = Indexes(
          lastModified: DateTime.utc(2026, 2, 1),
          indexes: <IndexesIndex>[IndexesIndex(name: 'A', artists: artists)],
        );
        List<String> requestedArtists() => api.calls
            .where((call) => call.startsWith('getArtist:'))
            .map((call) => call.substring('getArtist:'.length))
            .toList();

        final first = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
        );
        expect(first.remainingVerificationCount, 52);
        final verified = requestedArtists();

        const album = Album(
          id: 'album-late',
          name: 'Late Album',
          artistId: 'artist-099',
          artist: 'artist-099',
        );
        // This one's artist is verified already and must not block the other.
        const verifiedAlbum = Album(
          id: 'album-verified',
          name: 'Verified Album',
          artistId: 'artist-000',
          artist: 'artist-000',
        );
        api.fastPathPages[0] = const <Album>[verifiedAlbum, album];
        api.albumDetails[verifiedAlbum.id] = verifiedAlbum;
        api.artistDetails['artist-099'] = const Artist(
          id: 'artist-099',
          name: 'artist-099',
          albums: <Album>[album],
        );
        api.albumDetails[album.id] = album;

        var next = first;
        String? firstPrioritised;
        do {
          api.calls.clear();
          next = await engine.executeSyncPlan(
            syncPlanForTest(
              LibrarySyncPlanKind.deltaReconcile,
              intent: SyncRunIntent.automaticCatalogCheck,
            ),
          );
          expect(next.status, LibrarySyncStatus.succeeded);
          firstPrioritised ??= requestedArtists().first;
          verified.addAll(requestedArtists());
        } while (next.remainingVerificationCount > 0);

        expect(firstPrioritised, 'artist-099');
        expect(verified..sort(), artists.map((artist) => artist.id).toList());
      },
      skip: !sqliteAvailable,
    );

    test(
      'failed artist stays pending without advancing server cursor',
      () async {
        final previousLastSynced = DateTime.now().subtract(
          const Duration(hours: 2),
        );
        await saveSession(
          lastSynced: previousLastSynced,
          lastFullSyncedAt: DateTime.now(),
        );
        final storedLastSynced =
            (await serverConfigRepository.getActiveServer())!.lastSynced;
        api.indexes = Indexes(
          lastModified: DateTime.utc(2026, 3, 1),
          indexes: const <IndexesIndex>[
            IndexesIndex(
              artists: <Artist>[
                Artist(id: 'missing-detail', name: 'Missing Detail'),
              ],
            ),
          ],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
        );
        final config = await serverConfigRepository.getActiveServer();
        final navis =
            jsonDecode(config!.capabilitiesJson!)['navis']
                as Map<String, dynamic>;
        final diagnostics = jsonDecode(
          navis['librarySyncFailureDiagnostics'] as String,
        ) as List<dynamic>;

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(state.freshness, LibrarySyncFreshness.verificationPending);
        expect(state.remainingVerificationCount, 1);
        expect(navis['libraryIndexesCursor'], isNull);
        expect(config.lastSynced, storedLastSynced);
        expect(diagnostics.single, containsPair('entityId', 'missing-detail'));
        expect(diagnostics.single, containsPair('endpoint', 'getArtist'));
        expect(diagnostics.single, containsPair('errorType', 'StateError'));

        api.artistDetails['missing-detail'] = const Artist(
          id: 'missing-detail',
          name: 'Recovered Detail',
          albums: <Album>[
            Album(
              id: 'album-pending',
              name: 'Pending Album',
              artistId: 'missing-detail',
            ),
          ],
        );
        api.albumErrors['album-pending'] = StateError(
          'malformed album response',
        );
        api.calls.clear();

        final artistRecovered = await engine.executeSyncPlan(
          syncPlanForTest(
            LibrarySyncPlanKind.deltaReconcile,
            intent: SyncRunIntent.automaticCatalogCheck,
          ),
        );
        final artistRecoveredConfig = await serverConfigRepository
            .getActiveServer();
        final artistRecoveredNavis =
            jsonDecode(artistRecoveredConfig!.capabilitiesJson!)['navis']
                as Map<String, dynamic>;

        expect(artistRecovered.status, LibrarySyncStatus.succeeded);
        expect(
          artistRecovered.freshness,
          LibrarySyncFreshness.verificationPending,
        );
        expect(artistRecovered.remainingVerificationCount, 0);
        expect(artistRecovered.pendingHydrationCount, 1);
        expect(api.calls.where((call) => call.startsWith('getArtist:')), [
          'getArtist:missing-detail',
        ]);
        expect(artistRecoveredNavis['libraryIndexesCursor'], isNull);

        api.albumErrors.remove('album-pending');
        api.albumDetails['album-pending'] = const Album(
          id: 'album-pending',
          name: 'Pending Album',
          artistId: 'missing-detail',
          songs: <Song>[
            Song(
              id: 'recovered-song',
              title: 'Recovered Song',
              albumId: 'album-pending',
            ),
          ],
        );
        api.indexes = Indexes(lastModified: DateTime.utc(2026, 4, 1));
        api.calls.clear();

        final recovered = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.targetedHydration),
        );
        final recoveredConfig = await serverConfigRepository.getActiveServer();
        final recoveredNavis =
            jsonDecode(recoveredConfig!.capabilitiesJson!)['navis']
                as Map<String, dynamic>;

        expect(recovered.status, LibrarySyncStatus.succeeded);
        expect(recovered.freshness, LibrarySyncFreshness.current);
        expect(recovered.pendingHydrationCount, 0);
        expect(api.calls.where((call) => call.startsWith('getAlbum:')), [
          'getAlbum:album-pending',
        ]);
        expect(
          api.calls.any(
            (call) => call.startsWith('getArtist:') || call == 'getIndexes',
          ),
          isFalse,
        );
        expect(
          DateTime.parse(recoveredNavis['libraryIndexesCursor'] as String)
              .toUtc(),
          DateTime.utc(2026, 3, 1),
        );
        expect(recoveredNavis['librarySyncFailureDiagnostics'], isNull);
      },
      skip: !sqliteAvailable,
    );

    test('manual check discovers a new album under an existing artist despite a fresh unchanged index', () async {
      final cursor = FakeLibrarySyncApi.defaultIndexesCursor;
      await saveSession(
        lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
        lastFullSyncedAt: DateTime.now(),
        capabilitiesJson: jsonEncode(<String, Object?>{
          'navis': <String, Object?>{
            'libraryIndexesCursor': cursor.toIso8601String(),
            'libraryHealthCheckedAt': DateTime.now().toUtc().toIso8601String(),
          },
        }),
      );
      api.indexes = Indexes(lastModified: cursor);
      await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
        ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-existing',
          name: 'Existing Artist',
        ),
      ]);
      api.fastPathPages[0] = const <Album>[
        Album(
          id: 'album-new',
          name: 'New Album',
          artistId: 'artist-existing',
          artist: 'Existing Artist',
        ),
      ];
      api.artistDetails['artist-existing'] = const Artist(
        id: 'artist-existing',
        name: 'Existing Artist',
        albums: <Album>[
          Album(
            id: 'album-new',
            name: 'New Album',
            artistId: 'artist-existing',
            artist: 'Existing Artist',
          ),
        ],
      );
      api.albumDetails['album-new'] = const Album(
        id: 'album-new',
        name: 'New Album',
        artistId: 'artist-existing',
        artist: 'Existing Artist',
        songs: <Song>[Song(id: 'song-new', title: 'New Song')],
      );

      final state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
      );

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(api.calls, contains('getAlbumListPage:0:100'));
      expect(api.calls, contains('getArtist:artist-existing'));
      expect(await database.libraryDao.getAlbumById('album-new'), isNotNull);
    }, skip: !sqliteAvailable);

    test('manual check scans beyond the first newest-album page', () async {
      final cursor = FakeLibrarySyncApi.defaultIndexesCursor;
      await saveSession(
        lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
        lastFullSyncedAt: DateTime.now(),
        capabilitiesJson: jsonEncode(<String, Object?>{
          'navis': <String, Object?>{
            'libraryIndexesCursor': cursor.toIso8601String(),
            'libraryHealthCheckedAt': DateTime.now().toUtc().toIso8601String(),
          },
        }),
      );
      api.indexes = Indexes(lastModified: cursor);
      await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
        ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-existing',
          name: 'Existing Artist',
        ),
      ]);
      final knownAlbums = List<Album>.generate(
        100,
        (index) => Album(
          id: 'album-known-$index',
          name: 'Known Album $index',
          artistId: 'artist-existing',
          artist: 'Existing Artist',
        ),
        growable: false,
      );
      await database.libraryDao.upsertAlbums(
        knownAlbums
            .map(
              (album) => AlbumsTableCompanion.insert(
                serverId: const Value(1),
                id: album.id,
                name: album.name,
                artistId: Value(album.artistId),
                artistName: Value(album.artist),
                songsHydrated: const Value(true),
              ),
            )
            .toList(growable: false),
      );
      api.fastPathPages[0] = knownAlbums;
      api.fastPathPages[100] = const <Album>[
        Album(
          id: 'album-new-on-second-page',
          name: 'New Album',
          artistId: 'artist-existing',
          artist: 'Existing Artist',
        ),
      ];
      api.artistDetails['artist-existing'] = const Artist(
        id: 'artist-existing',
        name: 'Existing Artist',
        albums: <Album>[
          Album(
            id: 'album-new-on-second-page',
            name: 'New Album',
            artistId: 'artist-existing',
            artist: 'Existing Artist',
          ),
        ],
      );
      api.albumDetails['album-new-on-second-page'] = const Album(
        id: 'album-new-on-second-page',
        name: 'New Album',
        artistId: 'artist-existing',
        songs: <Song>[Song(id: 'song-new', title: 'New Song')],
      );

      final state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
      );

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(api.calls, contains('getAlbumListPage:100:100'));
      expect(
        await database.libraryDao.getAlbumById('album-new-on-second-page'),
        isNotNull,
      );
    }, skip: !sqliteAvailable);

    test(
      'metered manual discovery hydrates only a bounded newest-album subset',
      () async {
        await saveSession(lastSynced: DateTime.now());
        final meteredEngine = meteredDriftEngine(
          api: api,
          database: database,
          repository: serverConfigRepository,
        );
        api.fastPathPages[0] = List<Album>.generate(
          5,
          (index) => Album(
            id: 'album-metered-$index',
            name: 'Metered Album $index',
            artistId: 'artist-metered',
            artist: 'Metered Artist',
            songCount: 1,
          ),
          growable: false,
        );
        for (var index = 0; index < 5; index++) {
          api.albumDetails['album-metered-$index'] = Album(
            id: 'album-metered-$index',
            name: 'Metered Album $index',
            artistId: 'artist-metered',
            songs: <Song>[
              Song(id: 'song-metered-$index', title: 'Metered song $index'),
            ],
          );
        }

        final state = await meteredEngine.executeSyncPlan(
          _meteredManualDiscoveryPlan,
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(api.calls, contains('getAlbumListPage:0:50'));
        expect(
          api.calls.where((call) => call.startsWith('getArtist:')),
          isEmpty,
        );
        expect(
          api.calls.where((call) => call.startsWith('searchSongsPage:')),
          isEmpty,
        );
        expect(
          api.calls.where(
            (call) =>
                call.startsWith('getStarredContent') ||
                call.startsWith('getPlaylists'),
          ),
          isEmpty,
        );
        expect(
          api.calls.where((call) => call.startsWith('getAlbum:')),
          hasLength(3),
        );
        expect(
          await database.libraryDao.getSongById('song-metered-0'),
          isNotNull,
        );
        expect(await database.libraryDao.getSongById('song-metered-3'), isNull);
        expect(state.freshness, LibrarySyncFreshness.verificationPending);
      },
      skip: !sqliteAvailable,
    );

    test('capped metered discovery window records discovery debt', () async {
      await saveSession(lastSynced: DateTime.now());
      final meteredEngine = meteredDriftEngine(
        api: api,
        database: database,
        repository: serverConfigRepository,
      );
      // A full 50-album page of unknown content: the metered window caps
      // without ever reaching known content.
      api.fastPathPages[0] = List<Album>.generate(
        50,
        (index) => Album(
          id: 'album-debt-$index',
          name: 'Debt Album $index',
          artistId: 'artist-debt',
          artist: 'Debt Artist',
          songCount: 1,
        ),
        growable: false,
      );
      for (var index = 0; index < 3; index++) {
        api.albumDetails['album-debt-$index'] = Album(
          id: 'album-debt-$index',
          name: 'Debt Album $index',
          artistId: 'artist-debt',
          songs: <Song>[
            Song(id: 'song-debt-$index', title: 'Debt song $index'),
          ],
        );
      }

      final state = await meteredEngine.executeSyncPlan(
        _meteredManualDiscoveryPlan,
      );

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(state.probeDiscoveryDebtStreak, 1);
      final config = await serverConfigRepository.getActiveServer();
      final capabilities =
          jsonDecode(config!.capabilitiesJson!) as Map<String, dynamic>;
      expect((capabilities['navis'] as Map)['libraryDiscoveryDebtStreak'], '1');
    }, skip: !sqliteAvailable);

    test('reaching known content clears recorded discovery debt', () async {
      await saveSession(lastSynced: DateTime.now());
      final meteredEngine = meteredDriftEngine(
        api: api,
        database: database,
        repository: serverConfigRepository,
      );
      api.fastPathPages[0] = List<Album>.generate(
        50,
        (index) => Album(
          id: 'album-clear-$index',
          name: 'Clear Album $index',
          artistId: 'artist-clear',
          artist: 'Clear Artist',
          songCount: 1,
        ),
        growable: false,
      );
      for (var index = 0; index < 3; index++) {
        api.albumDetails['album-clear-$index'] = Album(
          id: 'album-clear-$index',
          name: 'Clear Album $index',
          artistId: 'artist-clear',
          songs: <Song>[
            Song(id: 'song-clear-$index', title: 'Clear song $index'),
          ],
        );
      }

      // First pass: everything is unknown, so debt is recorded.
      await meteredEngine.executeSyncPlan(_meteredManualDiscoveryPlan);
      // Second pass: the same window is now known and unchanged, so the
      // probe reaches known content and clears the debt.
      api.calls.clear();
      final state = await meteredEngine.executeSyncPlan(
        _meteredManualDiscoveryPlan,
      );

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(state.probeDiscoveryDebtStreak, 0);
      final config = await serverConfigRepository.getActiveServer();
      final capabilities =
          jsonDecode(config!.capabilitiesJson!) as Map<String, dynamic>;
      expect(
        (capabilities['navis'] as Map).containsKey(
          'libraryDiscoveryDebtStreak',
        ),
        isFalse,
      );
    }, skip: !sqliteAvailable);

    test(
      'a repeated capped window reaches the reconciliation escalation streak',
      () async {
        await saveSession(
          lastSynced: DateTime.now(),
          capabilitiesJson: jsonEncode(<String, Object?>{
            'navis': <String, Object?>{'libraryDiscoveryDebtStreak': '1'},
          }),
        );
        final meteredEngine = meteredDriftEngine(
          api: api,
          database: database,
          repository: serverConfigRepository,
        );
        api.fastPathPages[0] = List<Album>.generate(
          50,
          (index) => Album(
            id: 'album-escalate-$index',
            name: 'Escalate Album $index',
            artistId: 'artist-escalate',
            artist: 'Escalate Artist',
            songCount: 1,
          ),
          growable: false,
        );
        for (var index = 0; index < 3; index++) {
          api.albumDetails['album-escalate-$index'] = Album(
            id: 'album-escalate-$index',
            name: 'Escalate Album $index',
            artistId: 'artist-escalate',
            songs: <Song>[
              Song(id: 'song-escalate-$index', title: 'Escalate song $index'),
            ],
          );
        }

        final state = await meteredEngine.executeSyncPlan(
          _meteredManualDiscoveryPlan,
        );

        // The stored streak of one increments past the escalation threshold;
        // the coordinator enqueues broad reconciliation for this signal.
        expect(state.probeDiscoveryDebtStreak, 2);
      },
      skip: !sqliteAvailable,
    );

    test('manual changed-index refresh immediately hydrates newest albums in a large library', () async {
      const artistCount = 2000;
      const songsPerAlbum = 25;
      final committedCursor = DateTime.utc(2026, 8, 1);
      final changedCursor = DateTime.utc(2026, 8, 2);
      await saveSession(
        lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
        lastFullSyncedAt: DateTime.now(),
        capabilitiesJson: jsonEncode(<String, Object?>{
          'navis': <String, Object?>{
            'libraryIndexesCursor': committedCursor.toIso8601String(),
            'libraryHealthCheckedAt': DateTime.now().toUtc().toIso8601String(),
          },
        }),
      );

      final artists = List<ArtistsTableCompanion>.generate(
        artistCount,
        (index) => ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-$index',
          name: 'Artist $index',
          albumCount: const Value(1),
        ),
        growable: false,
      );
      final albums = List<AlbumsTableCompanion>.generate(
        artistCount,
        (index) => AlbumsTableCompanion.insert(
          serverId: const Value(1),
          id: 'album-$index',
          name: 'Album $index',
          artistId: Value('artist-$index'),
          artistName: Value('Artist $index'),
          songCount: const Value(songsPerAlbum),
          songsHydrated: const Value(true),
        ),
        growable: false,
      );
      final songs = List<SongsTableCompanion>.generate(
        artistCount * songsPerAlbum,
        (index) {
          final artistIndex = index ~/ songsPerAlbum;
          return SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'song-$index',
            title: 'Song $index',
            albumId: Value('album-$artistIndex'),
            artistId: Value('artist-$artistIndex'),
          );
        },
        growable: false,
      );
      await database.libraryDao.replaceArtists(artists);
      await database.batch(
        (batch) => batch.insertAll(database.albumsTable, albums),
      );
      await database.batch(
        (batch) => batch.insertAll(database.songsTable, songs),
      );

      api.indexes = Indexes(
        lastModified: changedCursor,
        indexes: <IndexesIndex>[
          IndexesIndex(
            name: 'A',
            artists: List<Artist>.generate(
              artistCount,
              (index) => Artist(
                id: 'artist-$index',
                name: 'Artist $index',
                albumCount: 1,
              ),
              growable: false,
            ),
          ),
        ],
      );
      for (var index = 0; index < artistCount; index++) {
        api.artistDetails['artist-$index'] = Artist(
          id: 'artist-$index',
          name: 'Artist $index',
          albumCount: 1,
          albums: <Album>[
            Album(
              id: 'album-$index',
              name: 'Album $index',
              artistId: 'artist-$index',
              artist: 'Artist $index',
              songCount: songsPerAlbum,
            ),
          ],
        );
      }
      api.fastPathPages[0] = const <Album>[
        Album(
          id: 'album-new',
          name: 'New Album',
          artistId: 'artist-1999',
          artist: 'Artist 1999',
          songCount: 1,
        ),
      ];
      api.albumDetails['album-new'] = const Album(
        id: 'album-new',
        name: 'New Album',
        artistId: 'artist-1999',
        artist: 'Artist 1999',
        songCount: 1,
        songs: <Song>[
          Song(
            id: 'song-new',
            title: 'New Song',
            albumId: 'album-new',
            artistId: 'artist-1999',
          ),
        ],
      );

      final state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
      );

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(await database.libraryDao.getAlbumById('album-new'), isNotNull);
      expect(
        (await database.libraryDao.watchSongsByAlbum('album-new').first)
            .single
            .id,
        'song-new',
      );
      expect(api.calls, contains('getAlbumListPage:0:100'));
      expect(api.calls, contains('getAlbum:album-new'));
      expect(api.calls, isNot(contains('getArtist:artist-1999')));
    }, skip: !sqliteAvailable);

    test(
      'incremental sync persists play-count-only album metadata changes',
      () async {
        await saveSession(
          lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
          lastFullSyncedAt: DateTime.now(),
        );
        await database.libraryDao.replaceArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-1',
            name: 'Artist 1',
          ),
        ]);
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-1',
            name: 'Album 1',
            artistId: const Value('artist-1'),
            artistName: const Value('Artist 1'),
            playCount: const Value(1),
            songsHydrated: const Value(true),
          ),
        ]);
        api.indexes = const Indexes(
          indexes: <IndexesIndex>[
            IndexesIndex(
              name: 'A',
              artists: <Artist>[Artist(id: 'artist-1', name: 'Artist 1')],
            ),
          ],
        );
        api.artistDetails['artist-1'] = const Artist(
          id: 'artist-1',
          name: 'Artist 1',
          albums: <Album>[
            Album(
              id: 'album-1',
              name: 'Album 1',
              artist: 'Artist 1',
              artistId: 'artist-1',
              playCount: 2,
            ),
          ],
        );
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          artist: 'Artist 1',
          artistId: 'artist-1',
          playCount: 2,
          songs: <Song>[],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
        );
        final albums = await database.select(database.albumsTable).get();

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(albums.single.playCount, 2);
      },
      skip: !sqliteAvailable,
    );

    test(
      'incremental mode uses bounded verification when indexes are unsupported',
      () async {
        await saveSession(
          lastSynced: DateTime.now().subtract(const Duration(hours: 3)),
          lastFullSyncedAt: DateTime.now(),
        );
        api.throwOnIndexes = const SubsonicNotFoundException(
          message: 'missing',
        );
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.artistDetails['artist-1'] = const Artist(
          id: 'artist-1',
          name: 'Artist 1',
          albums: <Album>[
            Album(id: 'album-1', name: 'Album 1', artistId: 'artist-1'),
          ],
        );
        api.fastPathPages[0] = const <Album>[
          Album(id: 'album-1', name: 'Album 1', artistId: 'artist-1'),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          songs: <Song>[Song(id: 'song-1', title: 'Song 1')],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.compatibilityAudit),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(state.mode, LibrarySyncMode.incremental);
        expect(api.calls, contains('getIndexes'));
        expect(api.calls, contains('getArtists'));
        expect(api.calls, contains('getAlbumListPage:0:100'));
        expect(api.calls, isNot(contains('getAlbumListPage:0:500')));
      },
      skip: !sqliteAvailable,
    );

    test(
      'incremental mode bounds changed artist fanout instead of rebaseline',
      () async {
        await saveSession(
          lastSynced: DateTime.now().subtract(const Duration(hours: 3)),
          lastFullSyncedAt: DateTime.now().subtract(const Duration(hours: 2)),
        );
        final noisyArtistIds = List<String>.generate(
          49,
          (index) => 'artist-${index + 1}',
        );
        api.indexes = Indexes(
          indexes: <IndexesIndex>[
            IndexesIndex(
              name: 'A',
              artists: noisyArtistIds
                  .map((id) => Artist(id: id, name: id))
                  .toList(growable: false),
            ),
          ],
        );
        for (final artistId in noisyArtistIds) {
          api.artistDetails[artistId] = Artist(id: artistId, name: artistId);
        }

        final state = await engine.executeSyncPlan(
          syncPlanForTest(
            LibrarySyncPlanKind.deltaReconcile,
            intent: SyncRunIntent.automaticCatalogCheck,
          ),
        );
        final config = await serverConfigRepository.getActiveServer();

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(state.mode, LibrarySyncMode.incremental);
        expect(api.calls, contains('getIndexes'));
        expect(
          api.calls.where((call) => call.startsWith('getArtist:')).length,
          24,
        );
        expect(state.remainingVerificationCount, 25);
        expect(api.calls, isNot(contains('getArtists')));
        expect(api.calls, isNot(contains('getAlbumListPage:0:500')));
        expect(
          config?.lastFullSyncedAt?.isBefore(
            DateTime.now().subtract(const Duration(hours: 1)),
          ),
          isTrue,
        );
      },
      skip: !sqliteAvailable,
    );

    test('incremental mode skips unchanged noisy index fingerprint', () async {
      final noisyArtistIds = List<String>.generate(
        49,
        (index) => 'artist-${index + 1}',
      );
      await saveSession(
        lastSynced: DateTime.now().subtract(const Duration(hours: 3)),
        lastFullSyncedAt: DateTime.now(),
        capabilitiesJson: jsonEncode(<String, Object?>{
          'navis': <String, Object?>{
            'libraryIndexesFingerprint': _testIndexesFingerprint(
              noisyArtistIds,
            ),
            'libraryIndexesCursor': FakeLibrarySyncApi.defaultIndexesCursor
                .toIso8601String(),
            'libraryHealthCheckedAt': DateTime.now().toUtc().toIso8601String(),
          },
        }),
      );
      api.indexes = Indexes(
        indexes: <IndexesIndex>[
          IndexesIndex(
            name: 'A',
            artists: noisyArtistIds
                .map((id) => Artist(id: id, name: id))
                .toList(growable: false),
          ),
        ],
      );

      final state = await engine.executeSyncPlan(
        syncPlanForTest(
          LibrarySyncPlanKind.deltaReconcile,
          intent: SyncRunIntent.automaticCatalogCheck,
        ),
      );

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(state.mode, LibrarySyncMode.incremental);
      expect(api.calls, contains('getIndexes'));
      expect(api.calls.where((call) => call.startsWith('getArtist:')), isEmpty);
      expect(api.calls, isNot(contains('getArtists')));
      expect(api.calls, isNot(contains('getAlbumListPage:0:500')));
    }, skip: !sqliteAvailable);

    test('incremental sync reports exhausted transient index failures for durable retry', () async {
      await saveSession(
        lastSynced: DateTime.now().subtract(const Duration(hours: 3)),
        lastFullSyncedAt: DateTime.now(),
      );
      api.throwOnIndexes = const SubsonicGenericException(
        code: 530,
        message: 'origin unavailable',
      );

      final state = await engine.executeSyncPlan(
        syncPlanForTest(
          LibrarySyncPlanKind.deltaReconcile,
          intent: SyncRunIntent.automaticCatalogCheck,
        ),
      );

      expect(state.status, LibrarySyncStatus.failed);
      expect(state.mode, LibrarySyncMode.incremental);
      expect(state.stage, LibrarySyncStage.completed);
      expect(
        state.errorMessage,
        'Server temporarily unavailable. Sync will retry later.',
      );
      expect(api.calls.where((call) => call == 'getIndexes').length, 1);
    }, skip: !sqliteAvailable);

    test('incremental sync skips fresh auxiliary endpoints', () async {
      await saveSession(
        lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
        lastFullSyncedAt: DateTime.now(),
      );
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: const Value(1),
          lastAuxiliarySyncedAt: Value(DateTime.now()),
        ),
      );

      final state = await engine.executeSyncPlan(
        syncPlanForTest(
          LibrarySyncPlanKind.deltaReconcile,
          intent: SyncRunIntent.automaticCatalogCheck,
        ),
      );

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(state.mode, LibrarySyncMode.incremental);
      expect(api.calls, contains('getIndexes'));
      expect(api.calls, isNot(contains('getStarredContent')));
      expect(api.calls, isNot(contains('getPlaylists')));
    }, skip: !sqliteAvailable);

    test(
      'automatic sync stays incremental after the old rebaseline interval',
      () async {
        await saveSession(
          lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
          lastFullSyncedAt: DateTime.now().subtract(const Duration(hours: 30)),
        );
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.artistDetails['artist-1'] = const Artist(
          id: 'artist-1',
          name: 'Artist 1',
          albums: <Album>[
            Album(id: 'album-1', name: 'Album 1', artistId: 'artist-1'),
          ],
        );
        api.fastPathPages[0] = const <Album>[
          Album(id: 'album-1', name: 'Album 1', artistId: 'artist-1'),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          songs: <Song>[Song(id: 'song-1', title: 'Song 1')],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(
            LibrarySyncPlanKind.deltaReconcile,
            intent: SyncRunIntent.automaticCatalogCheck,
          ),
        );
        final config = await serverConfigRepository.getActiveServer();

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(state.mode, LibrarySyncMode.incremental);
        expect(api.calls, contains('getIndexes'));
        expect(api.calls, isNot(contains('getArtists')));
        expect(api.calls, isNot(contains('getAlbumListPage:0:500')));
        expect(config?.lastFullSyncedAt, isNotNull);
        expect(
          config!.lastFullSyncedAt!.isBefore(
            DateTime.now().subtract(const Duration(hours: 1)),
          ),
          isTrue,
        );
      },
      skip: !sqliteAvailable,
    );

    test('incremental sync after old rebaseline interval avoids rehydrating unchanged albums', () async {
      await saveSession(
        lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
        lastFullSyncedAt: DateTime.now().subtract(const Duration(hours: 30)),
      );
      await database.libraryDao.replaceArtists(<ArtistsTableCompanion>[
        ArtistsTableCompanion.insert(
          serverId: const Value(1),
          id: 'artist-1',
          name: 'Artist 1',
        ),
      ]);
      await database.batch(
        (batch) => batch.insertAll(database.albumsTable, <AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-1',
            name: 'Album 1',
            artistId: const Value('artist-1'),
            artistName: const Value('Artist 1'),
            songsHydrated: const Value(true),
            songsVerifiedAt: Value(DateTime.now()),
          ),
        ]),
      );
      await database.batch(
        (batch) => batch.insertAll(database.songsTable, <SongsTableCompanion>[
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: 'song-1',
            title: 'Song 1',
            albumId: const Value('album-1'),
          ),
        ]),
      );

      api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
      api.artistDetails['artist-1'] = const Artist(
        id: 'artist-1',
        name: 'Artist 1',
        albums: <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artistId: 'artist-1',
            artist: 'Artist 1',
          ),
        ],
      );
      api.fastPathPages[0] = const <Album>[
        Album(
          id: 'album-1',
          name: 'Album 1',
          artistId: 'artist-1',
          artist: 'Artist 1',
        ),
      ];

      final state = await engine.executeSyncPlan(
        syncPlanForTest(
          LibrarySyncPlanKind.deltaReconcile,
          intent: SyncRunIntent.automaticCatalogCheck,
        ),
      );
      final pending = await database.libraryDao.countPendingHydrationAlbums(
        serverId: 1,
      );
      final songs = await database.select(database.songsTable).get();

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(state.mode, LibrarySyncMode.incremental);
      expect(api.calls, isNot(contains('getAlbum:album-1')));
      expect(pending, 0);
      expect(songs.map((song) => song.id), contains('song-1'));
    }, skip: !sqliteAvailable);

    test(
      'full catalog hydration starts with fast concurrent fallback',
      () async {
        await saveSession();
        api.albumDelay = const Duration(milliseconds: 2);
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = List<Album>.generate(
          18,
          (index) => Album(
            id: 'album-${index + 1}',
            name: 'Album ${index + 1}',
            artistId: 'artist-1',
          ),
        );
        for (var index = 0; index < 18; index++) {
          final albumId = 'album-${index + 1}';
          api.albumDetails[albumId] = Album(
            id: albumId,
            name: 'Album ${index + 1}',
            songs: <Song>[Song(id: 'song-${index + 1}', title: 'Song')],
          );
        }

        final adaptiveEngine = DriftLibrarySyncEngine(
          api: api,
          database: database,
          serverConfigRepository: serverConfigRepository,
          networkType: NetworkType.wifi,
          fallbackArtistConcurrency: 2,
          wifiAlbumConcurrency: 2,
          wifiMaxAlbumConcurrency: 8,
          cellularAlbumConcurrency: 1,
          cellularMaxAlbumConcurrency: 2,
          otherAlbumConcurrency: 2,
          otherMaxAlbumConcurrency: 4,
          writeChunkSize: 18,
        );

        final state = await adaptiveEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(api.maxConcurrentAlbumRequests, greaterThanOrEqualTo(8));
        expect(
          api.calls.where((call) => call.startsWith('getAlbum:')).length,
          18,
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'full catalog fallback retains bounded concurrency during playback',
      () async {
        await saveSession();
        api.albumDelay = const Duration(milliseconds: 2);
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = List<Album>.generate(
          12,
          (index) => Album(
            id: 'album-${index + 1}',
            name: 'Album ${index + 1}',
            artistId: 'artist-1',
          ),
        );
        for (var index = 0; index < 12; index++) {
          final albumId = 'album-${index + 1}';
          api.albumDetails[albumId] = Album(
            id: albumId,
            name: 'Album ${index + 1}',
            songs: <Song>[Song(id: 'song-${index + 1}', title: 'Song')],
          );
        }
        final activePlaybackEngine = DriftLibrarySyncEngine(
          api: api,
          database: database,
          serverConfigRepository: serverConfigRepository,
          networkType: NetworkType.wifi,
          readActiveSongId: () => 'song-playing',
          writeChunkSize: 12,
        );

        final state = await activePlaybackEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(api.maxConcurrentAlbumRequests, greaterThanOrEqualTo(4));
      },
      skip: !sqliteAvailable,
    );

    test(
      'adaptive hydration does not serialize a high-latency repair',
      () async {
        await saveSession();
        api.albumDelay = const Duration(milliseconds: 2600);
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = List<Album>.generate(
          12,
          (index) => Album(
            id: 'album-${index + 1}',
            name: 'Album ${index + 1}',
            artistId: 'artist-1',
          ),
        );
        for (var index = 0; index < 12; index++) {
          final albumId = 'album-${index + 1}';
          api.albumDetails[albumId] = Album(
            id: albumId,
            name: 'Album ${index + 1}',
            songs: <Song>[Song(id: 'song-${index + 1}', title: 'Song')],
          );
        }

        final adaptiveEngine = DriftLibrarySyncEngine(
          api: api,
          database: database,
          serverConfigRepository: serverConfigRepository,
          networkType: NetworkType.wifi,
          fallbackArtistConcurrency: 2,
          wifiAlbumConcurrency: 2,
          wifiMaxAlbumConcurrency: 8,
          writeChunkSize: 12,
        );

        final state = await adaptiveEngine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(api.maxConcurrentAlbumRequests, greaterThanOrEqualTo(8));
      },
      skip: !sqliteAvailable,
    );

    for (final pressure in ['clean', '503', 'transport retry', '404']) {
      test('adaptive hydration batches respond to $pressure', () async {
        await saveSession();
        final batchApi = _BatchTrackingLibrarySyncApi();
        batchApi.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        batchApi.fastPathPages[0] = List<Album>.generate(
          18,
          (index) => Album(
            id: 'album-$index',
            name: 'Album $index',
            artistId: 'artist-1',
          ),
        );
        for (var index = 0; index < 18; index++) {
          batchApi.albumDetails['album-$index'] = Album(
            id: 'album-$index',
            name: 'Album $index',
            songs: [Song(id: 'song-$index', title: 'Song')],
          );
        }
        if (pressure == '503') {
          batchApi.albumErrors['album-0'] = const SubsonicGenericException(
            message: 'Busy',
            code: 503,
          );
        } else if (pressure == '404') {
          batchApi.notFoundAlbumIds.add('album-0');
        }
        batchApi.retryFirstAlbum = pressure == 'transport retry';
        final batchEngine = DriftLibrarySyncEngine(
          api: batchApi,
          database: database,
          serverConfigRepository: serverConfigRepository,
          networkType: NetworkType.wifi,
          writeChunkSize: 18,
        );
        final scope = SyncRequestScope(
          allowedEndpoints: {
            'getIndexes',
            'getArtists',
            'getAlbumListPage',
            'getNewestAlbumList2',
            'searchSongsPage',
            'getAlbum',
            'getStarredContent',
            'getPlaylists',
          },
          maxRequests: 100,
          maxNewestPages: 0,
          maxAlbumHydrations: 0,
          maxResponseBytes: null,
          maxTotalBytes: null,
          maxConcurrency: 24,
          maxDuration: const Duration(seconds: 30),
          canRequest: () => true,
        );

        final state = await scope.run(
          () => batchEngine.executeSyncPlan(
            syncPlanForTest(LibrarySyncPlanKind.fullRepair),
          ),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(
          batchApi.batchSizes,
          pressure == '503' || pressure == 'transport retry'
              ? [8, 6, 4]
              : [8, 10],
        );
        expect(
          state.pendingHydrationCount,
          pressure == '503' || pressure == '404' ? 1 : 0,
        );
        expect(
          batchApi.calls.where((call) => call == 'getAlbum:album-0'),
          hasLength(1),
        );
      }, skip: !sqliteAvailable);
    }

    test('transient album failures are left for durable retry', () async {
      await saveSession();
      api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
      api.fastPathPages[0] = const <Album>[
        Album(id: 'album-1', name: 'Album 1', artistId: 'artist-1'),
      ];
      api.albumDetails['album-1'] = const Album(
        id: 'album-1',
        name: 'Album 1',
        songs: <Song>[Song(id: 'song-1', title: 'Song 1')],
      );
      api.transientAlbumFailures['album-1'] = 2;

      final state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(api.calls.where((call) => call == 'getAlbum:album-1').length, 1);
      expect(state.pendingHydrationCount, 1);
      expect(state.onlyIncompleteAlbumDetails, isFalse);
    }, skip: !sqliteAvailable);

    test(
      'only incomplete server albums are classified for usable sync',
      () async {
        await saveSession();
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'complete',
            name: 'Complete',
            artistId: 'artist-1',
            songCount: 1,
          ),
          Album(
            id: 'partial',
            name: 'Partial',
            artistId: 'artist-1',
            songCount: 2,
          ),
        ];
        api.albumDetails['complete'] = const Album(
          id: 'complete',
          name: 'Complete',
          songCount: 1,
          songs: [Song(id: 'one', title: 'One', albumId: 'complete')],
        );
        api.albumDetails['partial'] = const Album(
          id: 'partial',
          name: 'Partial',
          songCount: 2,
          songs: [Song(id: 'two', title: 'Two', albumId: 'partial')],
        );

        final first = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        expect(first.status, LibrarySyncStatus.succeeded);
        expect(first.pendingHydrationCount, 1);
        expect(first.onlyIncompleteAlbumDetails, isTrue);
        // The listed song is added; the album stays incomplete.
        expect((await database.libraryDao.getCatalogCounts()).songs, 2);
        expect(
          (await database.libraryDao.getAlbumById('partial'))!.songsHydrated,
          isFalse,
        );

        api.albumDetails['partial'] = const Album(
          id: 'partial',
          name: 'Partial',
          songCount: 2,
          songs: [
            Song(id: 'two', title: 'Two', albumId: 'partial'),
            Song(id: 'three', title: 'Three', albumId: 'partial'),
          ],
        );
        final recovered = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.targetedHydration),
        );
        expect(recovered.pendingHydrationCount, 0);
        expect(recovered.onlyIncompleteAlbumDetails, isFalse);
        expect((await database.libraryDao.getCatalogCounts()).songs, 3);
      },
      skip: !sqliteAvailable,
    );

    test(
      'fresh session resumes pending song hydration without metadata fetch',
      () async {
        await saveSession(
          lastSynced: DateTime.now(),
          lastFullSyncedAt: DateTime.now(),
        );
        await database.batch(
          (batch) => batch.insertAll(
            database.albumsTable,
            <AlbumsTableCompanion>[unhydratedAlbum('album-1', 'Album 1')],
          ),
        );
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          songs: <Song>[
            Song(id: 'song-1', title: 'Song 1', albumId: 'album-1'),
          ],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.targetedHydration),
        );
        final albums = await database.select(database.albumsTable).get();
        final songs = await database.select(database.songsTable).get();

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(api.calls, contains('getAlbum:album-1'));
        expect(api.calls, isNot(contains('getArtists')));
        expect(albums.single.songsHydrated, isTrue);
        expect(songs.single.id, 'song-1');
      },
      skip: !sqliteAvailable,
    );

    test(
      'full sync keeps failed album pending and preserves existing songs',
      () async {
        await saveSession();
        await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-1',
            name: 'Artist 1',
          ),
        ]);
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-1',
            name: 'Old album title',
            artistId: const Value('artist-1'),
            songsHydrated: const Value(true),
          ),
        ]);
        await database
            .into(database.songsTable)
            .insert(
              SongsTableCompanion.insert(
                serverId: const Value(1),
                id: 'existing-song',
                title: 'Existing Song',
                albumId: const Value('album-1'),
                artistId: const Value('artist-1'),
              ),
            );

        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = const <Album>[
          Album(id: 'album-1', name: 'Album 1', artistId: 'artist-1'),
        ];
        // Intentionally omit api.albumDetails['album-1'] so hydration fails.

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        final songs = await database.select(database.songsTable).get();
        final pendingAlbums = await database.libraryDao
            .getPendingHydrationAlbumIds(serverId: 1);

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(state.freshness, LibrarySyncFreshness.verificationPending);
        expect(state.pendingHydrationCount, 1);
        expect(pendingAlbums, ['album-1']);
        expect(songs.any((song) => song.id == 'existing-song'), isTrue);

        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          artistId: 'artist-1',
          songs: <Song>[
            Song(id: 'song-1', title: 'Song 1', albumId: 'album-1'),
          ],
        );
        api.calls.clear();

        final recovered = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.targetedHydration),
        );
        final recoveredSongs = await database.select(database.songsTable).get();

        expect(recovered.status, LibrarySyncStatus.succeeded);
        expect(recovered.freshness, LibrarySyncFreshness.current);
        expect(recovered.pendingHydrationCount, 0);
        expect(api.calls.where((call) => call.startsWith('getAlbum:')), [
          'getAlbum:album-1',
        ]);
        expect(recoveredSongs.map((song) => song.id), ['song-1']);
      },
      skip: !sqliteAvailable,
    );

    test('album authentication failure still fails the sync', () async {
      await saveSession(
        lastSynced: DateTime.now(),
        lastFullSyncedAt: DateTime.now(),
      );
      await database.batch(
        (batch) => batch.insertAll(database.albumsTable, <AlbumsTableCompanion>[
          unhydratedAlbum('album-1', 'Album 1'),
        ]),
      );
      api.albumErrors['album-1'] = const SubsonicAuthException(
        message: 'expired',
      );

      final state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.targetedHydration),
      );
      final pendingAlbums = await database.libraryDao
          .getPendingHydrationAlbumIds(serverId: 1);

      expect(state.status, LibrarySyncStatus.failed);
      expect(
        state.errorMessage,
        'Authentication failed while syncing metadata.',
      );
      expect(pendingAlbums, ['album-1']);
      expect(api.calls.where((call) => call == 'getAlbum:album-1').length, 1);
    }, skip: !sqliteAvailable);

    test(
      '404 on one getAlbum preserves the album as a deletion candidate',
      () async {
        await saveSession(
          lastSynced: DateTime.now(),
          lastFullSyncedAt: DateTime.now(),
        );
        await database.batch(
          (batch) =>
              batch.insertAll(database.albumsTable, <AlbumsTableCompanion>[
                unhydratedAlbum('album-1', 'Album 1'),
                unhydratedAlbum('album-stale', 'Stale Album'),
              ]),
        );
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          songs: <Song>[
            Song(id: 'song-1', title: 'Song 1', albumId: 'album-1'),
          ],
        );
        api.notFoundAlbumIds.add('album-stale');

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.targetedHydration),
        );
        final albums = await database.select(database.albumsTable).get();
        final songs = await database.select(database.songsTable).get();

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(albums.map((album) => album.id), contains('album-1'));
        expect(albums.map((album) => album.id), contains('album-stale'));
        expect(state.pendingHydrationCount, 1);
        expect(songs.single.id, 'song-1');
      },
      skip: !sqliteAvailable,
    );

    test(
      'transient album failure in batch leaves album pending but sync succeeds',
      () async {
        await saveSession(
          lastSynced: DateTime.now(),
          lastFullSyncedAt: DateTime.now(),
        );
        await database.batch(
          (batch) =>
              batch.insertAll(database.albumsTable, <AlbumsTableCompanion>[
                unhydratedAlbum('album-1', 'Album 1'),
                unhydratedAlbum('album-2', 'Album 2'),
              ]),
        );
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          songs: <Song>[
            Song(id: 'song-1', title: 'Song 1', albumId: 'album-1'),
          ],
        );
        api.permanentTransientAlbumIds.add('album-2');

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.targetedHydration),
        );
        final pending = await database.libraryDao.countPendingHydrationAlbums(
          serverId: 1,
        );
        final songs = await database.select(database.songsTable).get();

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(songs.single.id, 'song-1');
        expect(pending, 1);
      },
      skip: !sqliteAvailable,
    );

    test(
      'automatic catalog check completes and stamps the last sync',
      () async {
        await saveSession(
          lastSynced: DateTime.now().subtract(const Duration(hours: 3)),
          lastFullSyncedAt: DateTime.now(),
        );
        api.indexes = const Indexes(
          shortcut: <Artist>[Artist(id: 'artist-1', name: 'Artist 1')],
        );
        api.artistDetails['artist-1'] = const Artist(
          id: 'artist-1',
          name: 'Artist 1',
          albums: <Album>[],
        );
        final state = await engine.executeSyncPlan(
          syncPlanForTest(
            LibrarySyncPlanKind.deltaReconcile,
            intent: SyncRunIntent.automaticCatalogCheck,
          ),
        );
        final config = await serverConfigRepository.getActiveServer();

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(config?.lastSynced, isNotNull);
      },
      skip: !sqliteAvailable,
    );

    test(
      'failed full sync keeps the candidate hidden from the committed catalog',
      () async {
        await saveSession();
        api.artists.addAll(const <Artist>[
          Artist(id: 'artist-1', name: 'Artist 1'),
          Artist(id: 'artist-2', name: 'Artist 2'),
        ]);
        api.throwOnFastPath = const SubsonicNotFoundException(
          message: 'Album list unsupported',
        );
        api.notFoundArtistIds.add('artist-1');
        api.artistDetails['artist-2'] = const Artist(
          id: 'artist-2',
          name: 'Artist 2',
          albums: <Album>[
            Album(id: 'album-2', name: 'Album 2', artistId: 'artist-2'),
          ],
        );
        api.albumDetails['album-2'] = const Album(
          id: 'album-2',
          name: 'Album 2',
          songs: <Song>[
            Song(id: 'song-2', title: 'Song 2', albumId: 'album-2'),
          ],
        );
        await database.libraryDao.replaceArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-1',
            name: 'Artist 1',
          ),
        ]);

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        final artists = await database.select(database.artistsTable).get();

        expect(state.status, LibrarySyncStatus.failed);
        expect(artists.map((artist) => artist.id), contains('artist-1'));
        expect(artists.map((artist) => artist.id), isNot(contains('artist-2')));
        final candidateArtists = await database.librarySyncCandidateDao
            .getArtists(serverId: 1, generation: 1);
        expect(
          candidateArtists.map((artist) => artist.id),
          containsAll(<String>['artist-1', 'artist-2']),
        );
        expect(
          (await database.librarySyncDao.getOrCreateState(1)).candidateStatus,
          'collecting',
        );
        expect(
          (await database.librarySyncDao.getOrCreateState(1)).currentGeneration,
          0,
        );
      },
      skip: !sqliteAvailable,
    );

    test(
      'incremental artist detail 404 needs parent deletion confirmation',
      () async {
        await saveSession(
          lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
          lastFullSyncedAt: DateTime.now(),
        );
        await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-1',
            name: 'Artist 1',
          ),
        ]);
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-1',
            name: 'Album 1',
            artistId: const Value('artist-1'),
          ),
        ]);
        api.indexes = const Indexes(
          shortcut: <Artist>[Artist(id: 'artist-1', name: 'Artist 1')],
        );
        api.notFoundArtistIds.add('artist-1');

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(state.remainingVerificationCount, 1);
        expect(await database.libraryDao.getArtistById('artist-1'), isNotNull);
        expect(await database.libraryDao.getAlbumById('album-1'), isNotNull);
      },
      skip: !sqliteAvailable,
    );

    test(
      'incremental artist detail omission preserves the local album',
      () async {
        await saveSession(
          lastSynced: DateTime.now().subtract(const Duration(hours: 2)),
          lastFullSyncedAt: DateTime.now(),
        );
        await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
          ArtistsTableCompanion.insert(
            serverId: const Value(1),
            id: 'artist-1',
            name: 'Artist 1',
          ),
        ]);
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: 'album-retained',
            name: 'Retained Album',
            artistId: const Value('artist-1'),
            songsHydrated: const Value(true),
          ),
        ]);
        api.indexes = const Indexes(
          shortcut: <Artist>[Artist(id: 'artist-1', name: 'Artist 1')],
        );
        api.artistDetails['artist-1'] = const Artist(
          id: 'artist-1',
          name: 'Artist 1',
          albums: <Album>[
            Album(id: 'album-live', name: 'Live Album', artistId: 'artist-1'),
          ],
        );
        api.albumDetails['album-live'] = const Album(
          id: 'album-live',
          name: 'Live Album',
          songs: <Song>[],
        );

        final state = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.deltaReconcile),
        );

        expect(state.status, LibrarySyncStatus.succeeded);
        expect(
          await database.libraryDao.getAlbumById('album-retained'),
          isNotNull,
        );
        expect(await database.libraryDao.getAlbumById('album-live'), isNotNull);
      },
      skip: !sqliteAvailable,
    );

    test(
      'sync lock returns same in-flight future for concurrent calls',
      () async {
        await saveSession();
        final completer = Completer<List<Artist>>();
        api.artistsCompleter = completer;

        final first = engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        final second = engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );

        completer.complete(const <Artist>[]);
        final firstState = await first;
        final secondState = await second;

        expect(firstState.status, LibrarySyncStatus.succeeded);
        expect(secondState.status, LibrarySyncStatus.succeeded);
        expect(api.calls.where((call) => call == 'getArtists').length, 1);
      },
      skip: !sqliteAvailable,
    );

    test(
      'a resumed promotion reclassifies an album hydrated after classification',
      () async {
        await saveSession();
        api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artist: 'Artist 1',
            artistId: 'artist-1',
          ),
        ];
        api.albumDetails['album-1'] = const Album(
          id: 'album-1',
          name: 'Album 1',
          songs: <Song>[
            Song(id: 'song-1', title: 'Song 1', albumId: 'album-1'),
          ],
        );
        // Runs one and two leave the album unhydrated, so run two classifies
        // it unchanged against the equally unhydrated live row.
        api.transientAlbumFailures['album-1'] = 2;

        final first = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        expect(first.status, LibrarySyncStatus.succeeded);

        // A second album gives the next promotion an insert to make, and the
        // trigger fails that promotion after classification so the candidate
        // stays resumable from 'applying'.
        api.artists.add(const Artist(id: 'artist-2', name: 'Artist 2'));
        api.fastPathPages[0] = const <Album>[
          Album(
            id: 'album-1',
            name: 'Album 1',
            artist: 'Artist 1',
            artistId: 'artist-1',
          ),
          Album(
            id: 'album-2',
            name: 'Album 2',
            artist: 'Artist 2',
            artistId: 'artist-2',
          ),
        ];
        await database.customStatement(
          'CREATE TRIGGER fail_promotion_album2 BEFORE INSERT ON albums '
          "WHEN NEW.id = 'album-2' BEGIN "
          "SELECT RAISE(ABORT, 'injected promotion failure'); END;",
        );
        final failed = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        expect(failed.status, LibrarySyncStatus.failed);
        await database.customStatement('DROP TRIGGER fail_promotion_album2');

        api.calls.clear();
        final resumed = await engine.executeSyncPlan(
          syncPlanForTest(LibrarySyncPlanKind.fullRepair),
        );
        final liveAlbum = await (database.select(
          database.albumsTable,
        )..where((table) => table.id.equals('album-1'))).getSingle();

        expect(resumed.status, LibrarySyncStatus.succeeded);
        expect(liveAlbum.songsHydrated, isTrue);
        expect(
          api.calls.where((call) => call == 'getAlbum:album-1'),
          hasLength(1),
        );
      },
      skip: !sqliteAvailable,
    );

    test('an inconsistent candidate rebuilds on the next run', () async {
      await saveSession();
      final serverId = (await serverConfigRepository.getActiveServer())!.id!;
      api.artists.add(const Artist(id: 'artist-1', name: 'Artist 1'));
      api.fastPathPages[0] = const <Album>[
        Album(
          id: 'album-1',
          name: 'Album 1',
          artist: 'Artist 1',
          artistId: 'artist-1',
        ),
        Album(
          id: 'album-2',
          name: 'Album 2',
          artist: 'Artist 1',
          artistId: 'artist-1',
        ),
      ];
      api.albumDetails['album-1'] = const Album(
        id: 'album-1',
        name: 'Album 1',
        songs: <Song>[Song(id: 'song-1', title: 'Song 1', albumId: 'album-1')],
      );
      api.albumDetails['album-2'] = const Album(
        id: 'album-2',
        name: 'Album 2',
        songs: <Song>[Song(id: 'song-2', title: 'Song 2', albumId: 'album-2')],
      );

      // Fail the first promotion after the page checkpoints committed, so
      // generation 1 stays resumable from 'applying'.
      await database.customStatement(
        'CREATE TRIGGER fail_promotion_album2 BEFORE INSERT ON albums '
        "WHEN NEW.id = 'album-2' BEGIN "
        "SELECT RAISE(ABORT, 'injected promotion failure'); END;",
      );
      final seeded = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );
      expect(seeded.status, LibrarySyncStatus.failed);
      await database.customStatement('DROP TRIGGER fail_promotion_album2');

      // A checkpoint count that no longer matches the candidate rows.
      final work = await database.librarySyncDao.getWork(
        serverId: serverId,
        kind: 'catalogAlbumPage',
        entityId: '1:0',
      );
      final checkpoint =
          jsonDecode(work!.checkpointJson!) as Map<String, dynamic>;
      checkpoint['count'] = (checkpoint['count'] as int) - 1;
      await database.librarySyncDao.updateCheckpoint(
        work.id,
        checkpointJson: jsonEncode(checkpoint),
      );

      final first = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );
      expect(first.status, LibrarySyncStatus.failed);

      api.calls.clear();
      final second = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      );

      expect(second.status, LibrarySyncStatus.succeeded);
      expect(api.calls, contains('getAlbumListPage:0:500'));
      expect(await database.select(database.albumsTable).get(), hasLength(2));
    }, skip: !sqliteAvailable);
  });
}

class _RunCountingSyncApi extends FakeLibrarySyncApi {
  int beginRunCalls = 0;

  @override
  void beginRun() {
    beginRunCalls++;
    super.beginRun();
  }
}
