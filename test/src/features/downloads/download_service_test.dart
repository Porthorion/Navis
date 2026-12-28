import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/lrclib_client.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';
import 'package:navis/src/features/downloads/data/permanent_download_import_service.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:path/path.dart' as p;

import '../../../helpers/test_database.dart';
import '../../../helpers/only_source.dart';
import '../../../helpers/profile_keys.dart';

class _MockCacheManager extends Mock implements BaseCacheManager;

class _MockSubsonicApiClient extends Mock
    with ProfileKeys
    implements SubsonicApiClient;

class _MockLrclibClient extends Mock implements LrclibClient {
  @override
  bool get isRateLimited => false;
}

class _MockDio extends Mock implements Dio;

/// Keeps download artwork off the network in tests that do not cover it.
class _OfflineArtworkStore extends PermanentArtworkStore {
  new()
    : super(readApplicationSupportDirectory: Directory.systemTemp.createTemp);

  @override
  Future<bool> ensure(String? coverArtId, SubsonicApiClient source) async =>
      false;
  @override
  Future<ArtworkEnsureResult> ensureWithResult(
    String? coverArtId,
    SubsonicApiClient source,
  ) async => await ensure(coverArtId, source)
      ? ArtworkEnsureResult.stored
      : ArtworkEnsureResult.failed;
}

/// Counts [PermanentArtworkStore.ensure] calls to observe artwork backfill.
class _CountingArtworkStore extends PermanentArtworkStore {
  new(Future<Directory> Function() read, {this.onEnsure})
    : super(readApplicationSupportDirectory: read);

  final void Function()? onEnsure;
  int ensureCalls = 0;
  final ensuredIds = <String?>[];

  @override
  Future<bool> ensure(String? coverArtId, SubsonicApiClient source) async {
    ensureCalls++;
    ensuredIds.add(coverArtId);
    onEnsure?.call();
    return false;
  }

  @override
  Future<ArtworkEnsureResult> ensureWithResult(
    String? coverArtId,
    SubsonicApiClient source,
  ) async => await ensure(coverArtId, source)
      ? ArtworkEnsureResult.stored
      : ArtworkEnsureResult.failed;
}

/// A client whose every request fails like an unreachable server; lyrics
/// tests use it only to satisfy the API-client gate while LRCLIB answers.
SubsonicApiClient _rejectingApiClient() {
  final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        handler.reject(
          DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
          ),
        );
      },
    ),
  );
  return SubsonicApiClient(
    idKey: '',
    baseUrl: 'https://example.com',
    authConfig: const SubsonicAuthConfig(
      username: 'alice',
      password: 'secret',
      apiVersion: '1.16.1',
    ),
    dio: dio,
    enableLogging: false,
  );
}

/// An LRCLIB mock whose search answers with one exact-match synced result
/// for whatever title was asked, so lookups succeed without the network.
/// Songs must use artist `Artist` and duration 200 to match.
_MockLrclibClient _answeringLrclib() {
  final lrclib = _MockLrclibClient();
  when(
    () => lrclib.searchLyrics(
      artist: any(named: 'artist'),
      title: any(named: 'title'),
      background: any(named: 'background'),
      cancelToken: any(named: 'cancelToken'),
    ),
  ).thenAnswer(
    (invocation) async => <LrclibLyrics>[
      LrclibLyrics(
        artistName: 'Artist',
        trackName: invocation.namedArguments[#title] as String,
        duration: 200,
        syncedLyrics: '[00:01.00]line',
      ),
    ],
  );
  when(
    () => lrclib.getLyrics(
      artist: any(named: 'artist'),
      title: any(named: 'title'),
      album: any(named: 'album'),
      duration: any(named: 'duration'),
      background: any(named: 'background'),
      cancelToken: any(named: 'cancelToken'),
    ),
  ).thenAnswer((_) async => null);
  return lrclib;
}

/// A client whose server definitively has no lyrics for any song.
SubsonicApiClient _lyriclessApiClient() {
  final api = _MockSubsonicApiClient();
  when(() => api.getLyricsBySongId(any()))
      .thenAnswer((_) async => LyricsList());
  when(
    () => api.getLyrics(
      artist: any(named: 'artist'),
      title: any(named: 'title'),
    ),
  ).thenAnswer((_) async => LyricsList());
  return api;
}

/// Seeds a permanently-downloaded song for backfill tests.
Future<void> _seedPermanentSong(
  NavisDatabase database, {
  required String id,
  required String title,
  String? coverArt,
}) async {
  await database.libraryDao.upsertSongs(<SongsTableCompanion>[
    SongsTableCompanion.insert(
      id: id,
      title: title,
      artistName: const Value('Artist'),
      duration: const Value(200),
      coverArt: coverArt == null ? const Value.absent() : Value(coverArt),
    ),
  ]);
  await database.cacheDao.upsertCachedTrack(
    CachedTracksTableCompanion.insert(
      songId: id,
      filePath: '/fake/$id.mp3',
      fileSize: 500,
      format: 'mp3',
      cacheType: CacheType.permanent,
      downloadStatus: DownloadStatus.complete,
      lastAccessedAt: DateTime.now(),
    ),
  );
}

/// Polls until [songId] has a cached lyrics entry (or the budget runs out).
Future<ExternalLyricsCacheTableData?> _pollLyrics(
  NavisDatabase database,
  String songId,
) async {
  ExternalLyricsCacheTableData? cached;
  for (var i = 0; i < 40 && cached == null; i++) {
    cached = await database.libraryDao.getExternalLyricsCache(songId);
    if (cached == null) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
  return cached;
}

/// Hands each custom folder setting write to [_follow], as the app's settings
/// providers see it once the settings stream re-reads the row.
class _FollowedSettingsDao extends AppSettingsDao {
  new(super.attachedDatabase, this._follow);

  final void Function(AppSettingsTableData settings) _follow;

  @override
  Future<void> updateCustomDownloadFolderEnabled({
    required bool enabled,
  }) async {
    await super.updateCustomDownloadFolderEnabled(enabled: enabled);
    _follow((await getSettings())!);
  }

  @override
  Future<void> updateCustomDownloadFolderPath(String? path) async {
    await super.updateCustomDownloadFolderPath(path);
    _follow((await getSettings())!);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('DownloadService', () {
    late NavisDatabase database;
    late DownloadService service;
    late Directory serviceSupportDir;

    setUpAll(() {
      registerFallbackValue(
        Uri.parse('https://example.com/rest/download.view'),
      );
      registerFallbackValue(CancelToken());
      registerFallbackValue(Options());
    });

    setUp(() async {
      database = createTestDatabase();
      serviceSupportDir = await Directory.systemTemp.createTemp(
        'navis_service_test_',
      );
      service = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(() => null),
        isConnected: () => false,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => false,
        readCustomDownloadFolderPath: () => null,
        lrclibClient: LrclibClient(),
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: _OfflineArtworkStore(),
        readLocalizations: () => throw StateError('unexpected locale read'),
        readApplicationSupportDirectory: () async => serviceSupportDir,
      );
    });

    tearDown(() async {
      await service.stop();
      await database.close();
      await serviceSupportDir.delete(recursive: true);
    });

    Future<String> audioFile(String name) async =>
        (await File(p.join(serviceSupportDir.path, name)).writeAsBytes([1]))
            .path;

    // -----------------------------------------------------------------------
    // Dedup: enqueueSong should not insert duplicates
    // -----------------------------------------------------------------------

    test('enqueueSong skips if song is already queued', () async {
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(id: 'song-1', title: 'Test Song'),
      ]);

      await service.enqueueSong('song-1');
      await service.enqueueSong('song-1'); // Should be deduped.

      final items = await database.downloadQueueDao.watchQueue().first;
      expect(items, hasLength(1));
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    test('enqueueSong skips if song is already permanently cached', () async {
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(id: 'song-1', title: 'Test Song'),
      ]);

      // Insert a permanent cache entry.
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-1',
          filePath: await audioFile('song-1.mp3'),
          fileSize: 1000,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );

      await service.enqueueSong('song-1');

      final items = await database.downloadQueueDao.watchQueue().first;
      expect(items, isEmpty);
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    test(
      'enqueueSong queues when permanent cache is lower quality than requested',
      () async {
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(id: 'song-1', title: 'Test Song'),
        ]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-1',
            filePath: '/fake/path/song-1.mp3',
            fileSize: 1000,
            format: 'mp3',
            bitRate: const Value(128),
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );

        await service.enqueueSong('song-1', quality: '320', format: 'mp3');

        final items = await database.downloadQueueDao.watchQueue().first;
        expect(items, hasLength(1));
        expect(items.first.quality, '320');
        expect(items.first.format, 'mp3');
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test('enqueueSong replaces a previously failed item', () async {
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(id: 'song-1', title: 'Test Song'),
      ]);

      // Insert a failed queue entry manually.
      final id = await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('song-1'),
          status: DownloadStatus.failed,
          addedAt: DateTime(2025, 1, 1),
        ),
      );
      expect(id, greaterThan(0));

      // enqueueSong should remove the failed entry and add a new one.
      await service.enqueueSong('song-1');

      final items = await database.downloadQueueDao.watchQueue().first;
      expect(items, hasLength(1));
      expect(items.first.status, DownloadStatus.queued);
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    // -----------------------------------------------------------------------
    // enqueueAlbum
    // -----------------------------------------------------------------------

    test('enqueueAlbum queues all songs for an album', () async {
      await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
        AlbumsTableCompanion.insert(id: 'album-1', name: 'Test Album'),
      ]);
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'Song 1',
          albumId: const Value('album-1'),
        ),
        SongsTableCompanion.insert(
          id: 'song-2',
          title: 'Song 2',
          albumId: const Value('album-1'),
        ),
      ]);

      final count = await service.enqueueAlbum('album-1');
      expect(count, 2);

      final items = await database.downloadQueueDao.watchQueue().first;
      expect(items, hasLength(2));
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    test('enqueueAlbum skips already-permanently-cached songs', () async {
      await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
        AlbumsTableCompanion.insert(id: 'album-1', name: 'Test Album'),
      ]);
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'Song 1',
          albumId: const Value('album-1'),
        ),
        SongsTableCompanion.insert(
          id: 'song-2',
          title: 'Song 2',
          albumId: const Value('album-1'),
        ),
      ]);

      // Permanently cache song-1.
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-1',
          filePath: await audioFile('song-1.mp3'),
          fileSize: 1000,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );

      final count = await service.enqueueAlbum('album-1');
      expect(count, 1); // Only song-2 should be queued.
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    // -----------------------------------------------------------------------
    // enqueuePlaylist
    // -----------------------------------------------------------------------

    test(
      'device playlist songs enqueue offline with local ownership',
      () async {
        await database.libraryDao.upsertSongs([
          SongsTableCompanion.insert(id: 'a', title: 'A'),
          SongsTableCompanion.insert(id: 'b', title: 'B'),
        ]);
        final id = await database.playlistDao.createLocalPlaylist('Device', [
          'a',
          'b',
        ]);
        final songs = await database.playlistDao.watchPlaylistSongs(id).first;
        expect(
          await service.enqueuePlaylist(id, songs.map((s) => s.id).toList()),
          songs.length,
        );
        final queued = await database.downloadQueueDao.watchQueue().first;
        expect(queued.map((q) => q.songId), unorderedEquals(['a', 'b']));
        expect(queued.map((q) => q.playlistId), everyElement(id));
      },
      skip: !sqliteAvailable,
    );

    test('enqueuePlaylist queues specified songs', () async {
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(id: 'song-a', title: 'Song A'),
        SongsTableCompanion.insert(id: 'song-b', title: 'Song B'),
      ]);

      final count = await service.enqueuePlaylist('playlist-1', [
        'song-a',
        'song-b',
      ]);
      expect(count, 2);

      final items = await database.downloadQueueDao.watchQueue().first;
      expect(items, hasLength(2));
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    // -----------------------------------------------------------------------
    // enqueueSongs
    // -----------------------------------------------------------------------

    test('enqueueSongs queues 300 songs in one queue emission', () async {
      final ids = [for (var i = 0; i < 300; i++) 'song-$i'];
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        for (final id in ids) SongsTableCompanion.insert(id: id, title: id),
      ]);
      var emissions = 0;
      final sub = database.downloadQueueDao.watchQueue().listen(
        (_) => emissions++,
      );
      addTearDown(sub.cancel);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(emissions, 1); // The empty queue.

      expect(await service.enqueueSongs(ids), 300);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(emissions, lessThanOrEqualTo(2));
      final items = await database.downloadQueueDao.watchQueue().first;
      expect(items, hasLength(300));
      expect(items.map((i) => i.songId).toSet(), hasLength(300));
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    for (final batchFirst in <bool>[true, false]) {
      test('concurrent enqueueSongs and enqueueSong leave one row '
          '(${batchFirst ? 'batch' : 'single'} first)', () async {
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          for (final id in ['x', 'y'])
            SongsTableCompanion.insert(id: id, title: id),
        ]);
        await Future.wait<Object?>([
          if (batchFirst) service.enqueueSongs(['x', 'y']),
          service.enqueueSong('x'),
          if (!batchFirst) service.enqueueSongs(['x', 'y']),
        ]);
        final items = await database.downloadQueueDao.watchQueue().first;
        expect(items.map((i) => i.songId), unorderedEquals(['x', 'y']));
      }, skip: sqliteAvailable ? null : 'sqlite3 not available');
    }

    test('batch enqueue applies the single-song rules', () async {
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        for (final id in ['fresh', 'cached', 'deleted', 'failed', 'active'])
          SongsTableCompanion.insert(id: id, title: id),
      ]);
      await (database.update(database.songsTable)
            ..where((t) => t.id.equals('deleted')))
          .write(SongsTableCompanion(serverDeletedAt: Value(DateTime(2026))));
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'cached',
          filePath: await audioFile('cached.mp3'),
          fileSize: 1000,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );
      for (final (id, status) in <(String, DownloadStatus)>[
        ('failed', DownloadStatus.failed),
        ('active', DownloadStatus.queued),
      ]) {
        await database.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: Value(id),
            status: status,
            addedAt: DateTime(2026),
          ),
        );
      }

      // 'fresh' twice: one row. Same rules for the playlist path.
      final queued = await service.enqueueSongs([
        'fresh',
        'cached',
        'deleted',
        'failed',
        'active',
        'fresh',
      ]);
      expect(queued, 2);
      expect(await service.enqueuePlaylist('pl', ['deleted', 'failed']), 0);

      final items = await database.downloadQueueDao.watchQueue().first;
      expect(
        items.map((i) => (i.songId, i.status)),
        unorderedEquals(<(String?, DownloadStatus)>[
          ('active', DownloadStatus.queued),
          ('fresh', DownloadStatus.queued),
          ('failed', DownloadStatus.queued),
        ]),
      );
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    // -----------------------------------------------------------------------
    // Lyrics backfill on start()
    // -----------------------------------------------------------------------

    test(
      'start() backfill skips songs that already have synced lyrics',
      () async {
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(id: 'song-1', title: 'Lyric Song'),
        ]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-1',
            filePath: '/fake/song-1.mp3',
            fileSize: 1000,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );
        // Pre-seed synced lyrics — the backfill must not touch this song.
        await database.libraryDao.upsertExternalLyricsCache(
          songId: 'song-1',
          source: 'test',
          syncedLyrics: '[00:01.00] la la la',
          ttlSeconds: 3600,
        );

        await expectLater(service.start(), completes);

        // Synced lyrics must be intact.
        final cached = await database.libraryDao.getExternalLyricsCache(
          'song-1',
        );
        expect(cached?.syncedLyrics, '[00:01.00] la la la');
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test(
      'start() backfill processes songs with only plain lyrics (upgrade path)',
      () async {
        // When a song has only plain lyrics and the API client is null, the
        // backfill must still attempt the song (pass the lyrics gate) but exit
        // gracefully at the API check. Plain lyrics must be preserved.
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(id: 'song-plain', title: 'Plain Song'),
        ]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-plain',
            filePath: '/fake/song-plain.mp3',
            fileSize: 500,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );
        await database.libraryDao.upsertExternalLyricsCache(
          songId: 'song-plain',
          source: 'serverPlain',
          plainLyrics: 'verse one',
          ttlSeconds: 3600,
        );

        // start() with null API exits before any fetch — plain lyrics survive.
        await expectLater(service.start(), completes);

        final cached = await database.libraryDao.getExternalLyricsCache(
          'song-plain',
        );
        expect(cached?.plainLyrics, 'verse one');
        expect(cached?.syncedLyrics, isNull); // No upgrade happened (no API).
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test(
      'start() backfill caches LRCLIB search results for downloaded songs',
      () async {
        final lrclib = _MockLrclibClient();
        final serverCalls = <String>[];
        when(
          () => lrclib.searchLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
            background: any(named: 'background'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer(
          (_) async => const <LrclibLyrics>[
            LrclibLyrics(
              artistName: 'Evanescence',
              trackName: 'Bring Me To Life',
              duration: 235,
              syncedLyrics: '[00:01.00]wake me up',
            ),
          ],
        );
        when(
          () => lrclib.getLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
            album: any(named: 'album'),
            duration: any(named: 'duration'),
            background: any(named: 'background'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer((_) async => null);
        final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              serverCalls.add(options.path);
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.badResponse,
                ),
              );
            },
          ),
        );
        final apiClient = SubsonicApiClient(
          idKey: '',
          baseUrl: 'https://example.com',
          authConfig: const SubsonicAuthConfig(
            username: 'alice',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
          dio: dio,
          enableLogging: false,
        );
        final downloadedRoot = await Directory.systemTemp.createTemp(
          'navis-backfill-',
        );
        addTearDown(() => downloadedRoot.delete(recursive: true));
        final downloadedFile = File(
          p.join(downloadedRoot.path, 'audio', 'permanent', 'track.mp3'),
        );
        await downloadedFile.parent.create(recursive: true);
        await downloadedFile.writeAsBytes(List.filled(500, 1));
        final lrclibFirstService = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => apiClient),
          isConnected: () => true,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => false,
          readCustomDownloadFolderPath: () => null,
          readApplicationSupportDirectory: () async => downloadedRoot,
          lrclibClient: lrclib,
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
        );
        addTearDown(lrclibFirstService.stop);

        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            id: 'song-lrclib',
            title: 'Bring Me To Life',
            artistName: const Value('Evanescence'),
            duration: const Value(235),
          ),
        ]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-lrclib',
            filePath: downloadedFile.path,
            fileSize: 500,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );

        await expectLater(lrclibFirstService.start(), completes);

        ExternalLyricsCacheTableData? cached;
        for (var i = 0; i < 20; i++) {
          cached = await database.libraryDao.getExternalLyricsCache(
            'song-lrclib',
          );
          if (cached != null) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }

        expect(cached, isNotNull);
        expect(cached!.source, LyricsSource.lrclibSynced.name);
        expect(cached.syncedLyrics, '[00:01.00]wake me up');
        expect(cached.ttlSeconds, 31536000);
        expect(serverCalls, hasLength(2));
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test('lyrics backfill stops its pass after LRCLIB rate limiting', () async {
      final root = await Directory.systemTemp.createTemp('lyrics-backfill-');
      addTearDown(() async {
        await root.delete(recursive: true);
      });
      var externalRequests = 0;
      final external = Dio();
      addTearDown(external.close);
      external.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            externalRequests++;
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response<dynamic>(
                  requestOptions: options,
                  statusCode: 429,
                ),
              ),
            );
          },
        ),
      );
      final lrclib = LrclibClient(dio: external);
      var serverRequests = 0;
      final firstServerRequest = Completer<void>();
      final server = Dio();
      server.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            serverRequests++;
            if (!firstServerRequest.isCompleted) firstServerRequest.complete();
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'subsonic-response': {'status': 'ok'},
                },
              ),
            );
          },
        ),
      );
      final api = SubsonicApiClient(
        idKey: '',
        baseUrl: 'https://server.example',
        authConfig: const SubsonicAuthConfig(
          username: 'fixture',
          password: 'fixture',
          apiVersion: '1.16.1',
        ),
        dio: server,
        enableLogging: false,
      );
      addTearDown(() => api.close(force: true));
      final songs = ['one', 'two', 'three'];
      for (final id in songs) {
        await database.libraryDao.upsertSongs([
          SongsTableCompanion.insert(
            id: id,
            title: id,
            artistName: const Value('Fixture'),
          ),
        ]);
        final file = await File(p.join(root.path, '$id.mp3'))
            .writeAsString('audio');
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: id,
            filePath: file.path,
            fileSize: 5,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );
      }
      final backfill = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(() => api),
        isConnected: () => true,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => true,
        readCustomDownloadFolderPath: () => root.path,
        readApplicationSupportDirectory: () async => root,
        lrclibClient: lrclib,
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: _OfflineArtworkStore(),
      );
      addTearDown(backfill.stopAndWait);
      await backfill.start();
      await firstServerRequest.future;
      await Future<void>.delayed(const Duration(milliseconds: 750));
      expect(lrclib.isRateLimited, isTrue);
      expect(externalRequests, 1);
      expect(
        serverRequests,
        2,
        reason:
            'only the first song may use structured and legacy server fallback',
      );
    }, skip: !sqliteAvailable);

    test('start() backfill never contacts LRCLIB when lyrics lookups are not allowed', () async {
      final lrclib = _MockLrclibClient();
      final serverCalls = <String>[];
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            serverCalls.add(options.path);
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
              ),
            );
          },
        ),
      );
      final apiClient = SubsonicApiClient(
        idKey: '',
        baseUrl: 'https://example.com',
        authConfig: const SubsonicAuthConfig(
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
        dio: dio,
        enableLogging: false,
      );
      final downloadedRoot = await Directory.systemTemp.createTemp(
        'navis-backfill-',
      );
      addTearDown(() => downloadedRoot.delete(recursive: true));
      final downloadedFile = File(
        p.join(downloadedRoot.path, 'audio', 'permanent', 'track.mp3'),
      );
      await downloadedFile.parent.create(recursive: true);
      await downloadedFile.writeAsBytes(List.filled(500, 1));
      final gatedService = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(() => apiClient),
        isConnected: () => true,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => false,
        readCustomDownloadFolderPath: () => null,
        readApplicationSupportDirectory: () async => downloadedRoot,
        lrclibClient: lrclib,
        // The stored useLrclib column stays on: the callback decides.
        readLyricsAllowed: () => false,
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: _OfflineArtworkStore(),
      );
      addTearDown(gatedService.stop);

      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-gated',
          title: 'Bring Me To Life',
          artistName: const Value('Evanescence'),
          duration: const Value(235),
        ),
      ]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-gated',
          filePath: downloadedFile.path,
          fileSize: 500,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );

      await expectLater(gatedService.start(), completes);
      // The prefetch reached the server, so the lookup order was exercised.
      for (var i = 0; i < 40 && serverCalls.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      expect(serverCalls, isNotEmpty);
      verifyNever(
        () => lrclib.searchLyrics(
          artist: any(named: 'artist'),
          title: any(named: 'title'),
          background: any(named: 'background'),
          cancelToken: any(named: 'cancelToken'),
        ),
      );
      verifyNever(
        () => lrclib.getLyrics(
          artist: any(named: 'artist'),
          title: any(named: 'title'),
          album: any(named: 'album'),
          duration: any(named: 'duration'),
          background: any(named: 'background'),
          cancelToken: any(named: 'cancelToken'),
        ),
      );
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    test(
      'start() backfill skips when wifi-only is set and device is not on wifi',
      () async {
        final lrclib = _answeringLrclib();
        // Build a service that claims wifi-only + cellular.
        final wifiOnlyOfflineService = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(_rejectingApiClient),
          isConnected: () => true,
          readWifiOnly: () => true,
          readIsWifi: () => false,
          readCustomDownloadFolderEnabled: () => false,
          readCustomDownloadFolderPath: () => null,
          readApplicationSupportDirectory: () async => serviceSupportDir,
          lrclibClient: lrclib,
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
        );
        addTearDown(wifiOnlyOfflineService.stop);

        await _seedPermanentSong(database, id: 'song-2', title: 'Gated Song');

        // No lyrics seeded — if the backfill ran it would try to fetch.
        // Because wifi-only + cellular it must not attempt any fetch.
        await expectLater(wifiOnlyOfflineService.start(), completes);
        await Future<void>.delayed(const Duration(milliseconds: 300));

        // Nothing should be cached because the backfill was gated out.
        final cached = await database.libraryDao.getExternalLyricsCache(
          'song-2',
        );
        expect(cached, isNull);
        verifyNever(
          () => lrclib.searchLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
            background: any(named: 'background'),
            cancelToken: any(named: 'cancelToken'),
          ),
        );
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test('start() lyrics backfill runs on cellular when downloads are not wifi-only', () async {
      final cellularService = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(_rejectingApiClient),
        isConnected: () => true,
        readWifiOnly: () => false,
        readIsWifi: () => false,
        readCustomDownloadFolderEnabled: () => false,
        readCustomDownloadFolderPath: () => null,
        readApplicationSupportDirectory: () async => serviceSupportDir,
        lrclibClient: _answeringLrclib(),
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: _OfflineArtworkStore(),
      );
      addTearDown(cellularService.stop);

      await _seedPermanentSong(database, id: 'song-cell', title: 'Cellular');

      await expectLater(cellularService.start(), completes);

      final cached = await _pollLyrics(database, 'song-cell');
      expect(cached?.syncedLyrics, '[00:01.00]line');
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    test('start() artwork backfill runs on cellular when downloads are not wifi-only', () async {
      final artworkStore = _CountingArtworkStore(() async => serviceSupportDir);
      final cellularService = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(_rejectingApiClient),
        isConnected: () => true,
        readWifiOnly: () => false,
        readIsWifi: () => false,
        readCustomDownloadFolderEnabled: () => false,
        readCustomDownloadFolderPath: () => null,
        readApplicationSupportDirectory: () async => serviceSupportDir,
        lrclibClient: _answeringLrclib(),
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: artworkStore,
      );
      addTearDown(cellularService.stop);

      await _seedPermanentSong(
        database,
        id: 'song-art',
        title: 'Artwork',
        coverArt: 'cover-art-1',
      );

      await expectLater(cellularService.start(), completes);
      for (var i = 0; i < 40 && artworkStore.ensureCalls == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      expect(artworkStore.ensureCalls, greaterThan(0));
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    test('lyrics backfill skipped without an API client re-arms from processQueuedDownloads', () async {
      var apiReady = false;
      final client = _rejectingApiClient();
      final lrclib = _answeringLrclib();
      final service = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(() => apiReady ? client : null),
        isConnected: () => apiReady,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => false,
        readCustomDownloadFolderPath: () => null,
        readApplicationSupportDirectory: () async => serviceSupportDir,
        lrclibClient: lrclib,
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: _OfflineArtworkStore(),
      );
      addTearDown(service.stopAndWait);

      await _seedPermanentSong(database, id: 'song-rearm', title: 'Re-arm');
      await service.start();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(
        await database.libraryDao.getExternalLyricsCache('song-rearm'),
        isNull,
        reason: 'the pass must be gated out while no API client exists',
      );

      // The client appears and the existing pump fires; the app calls this
      // from its network and download-policy listeners.
      apiReady = true;
      await service.processQueuedDownloads();

      final cached = await _pollLyrics(database, 'song-rearm');
      expect(cached?.syncedLyrics, '[00:01.00]line');

      // A completed pass is not re-run in the same session.
      await service.processQueuedDownloads();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      verify(
        () => lrclib.searchLyrics(
          artist: any(named: 'artist'),
          title: any(named: 'title'),
          background: any(named: 'background'),
          cancelToken: any(named: 'cancelToken'),
        ),
      ).called(1);
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    for (final failure in [
      'LRCLIB transport',
      'server connection',
      'server API',
      'legacy connection',
      'none',
    ]) {
      test('lyrics backfill confirms misses after $failure result', () async {
        final lrclib = _MockLrclibClient();
        when(
          () => lrclib.searchLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
            background: any(named: 'background'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer((_) async {
          if (failure == 'LRCLIB transport') {
            throw DioException(
              requestOptions: RequestOptions(),
              type: DioExceptionType.connectionError,
            );
          }
          return <LrclibLyrics>[];
        });
        when(
          () => lrclib.getLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
            album: any(named: 'album'),
            duration: any(named: 'duration'),
            background: any(named: 'background'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer((_) async => null);
        final api = _MockSubsonicApiClient();
        when(() => api.getLyricsBySongId(any())).thenAnswer((_) async {
          if (failure == 'server connection') {
            throw const SubsonicConnectionException('offline');
          }
          if (failure == 'server API') {
            throw const SubsonicGenericException(
              code: 0,
              message: 'server unavailable',
            );
          }
          return const LyricsList();
        });
        final legacyReached = Completer<void>();
        when(
          () => api.getLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
          ),
        ).thenAnswer((_) async {
          legacyReached.complete();
          if (failure == 'legacy connection') {
            throw const SubsonicConnectionException('offline');
          }
          return const LyricsList();
        });
        final backfill = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => api),
          isConnected: () => true,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => false,
          readCustomDownloadFolderPath: () => null,
          readApplicationSupportDirectory: () async => serviceSupportDir,
          lrclibClient: lrclib,
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
        );
        addTearDown(backfill.stopAndWait);
        await _seedPermanentSong(database, id: 'song-miss', title: 'No Lyrics');
        await backfill.start();
        await legacyReached.future.timeout(const Duration(seconds: 3));
        await backfill.stopAndWait();
        final marker = await database.libraryDao.getExternalLyricsCache(
          'song-miss',
        );
        if (failure == 'none') {
          expect(marker?.failureCount, 1);
          expect(marker?.lastFailedAt, isNotNull);
        } else {
          expect(
            marker,
            isNull,
            reason: 'a failed lookup is not a confirmed miss',
          );
        }
      }, skip: !sqliteAvailable);
    }

    test(
      'interactive server success makes a negative song eligible for backfill',
      () async {
        await _seedPermanentSong(database, id: 'song-healed', title: 'Healed');
        await database.libraryDao.upsertExternalLyricsCache(
          songId: 'song-healed',
          source: 'lrclibPlain',
          failureCount: 1,
          lastFailedAt: DateTime.now(),
        );
        final api = _MockSubsonicApiClient();
        when(() => api.getLyricsBySongId('song-healed'))
            .thenAnswer((_) async => const LyricsList(value: 'server words'));
        final lrclib = _answeringLrclib();
        final container = ProviderContainer(
          overrides: [
            navisDatabaseProvider.overrideWithValue(database),
            lrclibClientProvider.overrideWithValue(lrclib),
            subsonicApiProvider.overrideWithValue(api),
            useLrclibProvider.overrideWithValue(false),
            currentMediaItemProvider.overrideWithValue(const AsyncData(null)),
          ],
        );
        addTearDown(container.dispose);
        expect(
          (await container.read(lyricsProvider('song-healed').future))
              .lyrics
              .value,
          'server words',
        );
        final backfill = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => api),
          isConnected: () => true,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => false,
          readCustomDownloadFolderPath: () => null,
          readApplicationSupportDirectory: () async => serviceSupportDir,
          lrclibClient: lrclib,
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
        );
        addTearDown(backfill.stopAndWait);
        await backfill.start();
        ExternalLyricsCacheTableData? cached;
        for (var i = 0; i < 40; i++) {
          cached = await database.libraryDao.getExternalLyricsCache(
            'song-healed',
          );
          if (cached?.syncedLyrics != null) break;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(
          cached?.syncedLyrics,
          '[00:01.00]line',
          reason: 'the old negative marker must not suppress an upgrade',
        );
        expect(cached?.failureCount, 0);
        expect(cached?.lastFailedAt, isNull);
      },
      skip: !sqliteAvailable,
    );

    test(
      'an empty lyrics lookup is negatively cached and backed off',
      () async {
        // Other permanently-cached songs from earlier tests share the
        // database, so only this song's lookups are counted.
        var searches = 0;
        final lrclib = _MockLrclibClient();
        when(
          () => lrclib.searchLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
            background: any(named: 'background'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer((invocation) async {
          if (invocation.namedArguments[#title] == 'No Lyrics') searches++;
          return <LrclibLyrics>[];
        });
        when(
          () => lrclib.getLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
            album: any(named: 'album'),
            duration: any(named: 'duration'),
            background: any(named: 'background'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer((_) async => null);
        final api = _lyriclessApiClient();
        DownloadService serviceWith() => DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => api),
          isConnected: () => true,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => false,
          readCustomDownloadFolderPath: () => null,
          readApplicationSupportDirectory: () async => serviceSupportDir,
          lrclibClient: lrclib,
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
        );
        await _seedPermanentSong(
          database,
          id: 'song-empty',
          title: 'No Lyrics',
        );

        final service = serviceWith();
        addTearDown(service.stopAndWait);
        await service.start();
        final marker = await _pollLyrics(database, 'song-empty');
        expect(marker, isNotNull, reason: 'the empty lookup must be recorded');
        expect(marker!.syncedLyrics, isNull);
        expect(marker.plainLyrics, isNull);
        expect(marker.failureCount, 1);
        expect(marker.lastFailedAt, isNotNull);

        // The next start skips the song: a fresh negative marker is not
        // re-queried, so starts stop burning the LRCLIB rate budget.
        final skipService = serviceWith();
        addTearDown(skipService.stopAndWait);
        await skipService.start();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(searches, 1);

        // Once the backoff window has passed, the song is queried again.
        await database.libraryDao.upsertExternalLyricsCache(
          songId: 'song-empty',
          source: marker.source,
          failureCount: marker.failureCount,
          lastFailedAt: DateTime.now().subtract(const Duration(days: 8)),
        );
        final retryService = serviceWith();
        addTearDown(retryService.stopAndWait);
        await retryService.start();
        for (var i = 0; i < 40 && searches < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(searches, 2);
        // Drift stores timestamps at second granularity, so the re-armed
        // marker is detected through its incremented failure count.
        ExternalLyricsCacheTableData? refreshed;
        for (var i = 0; i < 40; i++) {
          refreshed = await database.libraryDao.getExternalLyricsCache(
            'song-empty',
          );
          if ((refreshed?.failureCount ?? 0) >= 2) break;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(
          refreshed!.failureCount,
          2,
          reason: 'the retried miss must refresh the marker',
        );
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test(
      'a running lyrics backfill pass is not started twice concurrently',
      () async {
        final firstLookup = Completer<void>();
        var searches = 0;
        final lrclib = _MockLrclibClient();
        when(
          () => lrclib.searchLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
            background: any(named: 'background'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer((invocation) async {
          searches++;
          if (searches == 1) await firstLookup.future;
          return <LrclibLyrics>[
            LrclibLyrics(
              artistName: 'Artist',
              trackName: invocation.namedArguments[#title] as String,
              duration: 200,
              syncedLyrics: '[00:01.00]line',
            ),
          ];
        });
        when(
          () => lrclib.getLyrics(
            artist: any(named: 'artist'),
            title: any(named: 'title'),
            album: any(named: 'album'),
            duration: any(named: 'duration'),
            background: any(named: 'background'),
            cancelToken: any(named: 'cancelToken'),
          ),
        ).thenAnswer((_) async => null);
        final service = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(_rejectingApiClient),
          isConnected: () => true,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => false,
          readCustomDownloadFolderPath: () => null,
          readApplicationSupportDirectory: () async => serviceSupportDir,
          lrclibClient: lrclib,
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
        );
        addTearDown(service.stopAndWait);
        await _seedPermanentSong(database, id: 'song-a', title: 'Duo A');
        await _seedPermanentSong(database, id: 'song-b', title: 'Duo B');

        await service.start();
        for (var i = 0; i < 40 && searches == 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(searches, 1, reason: 'the first pass is hanging on its lookup');

        try {
          // Pumping twice while the pass runs must not start a second pass.
          unawaited(service.processQueuedDownloads());
          unawaited(service.processQueuedDownloads());
          await Future<void>.delayed(const Duration(milliseconds: 300));
          expect(searches, 1);

          firstLookup.complete();
          expect(await _pollLyrics(database, 'song-a'), isNotNull);
          expect(await _pollLyrics(database, 'song-b'), isNotNull);
          expect(searches, 2, reason: 'exactly one lookup per song');
        } finally {
          if (!firstLookup.isCompleted) firstLookup.complete();
        }
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    for (final artwork in [false, true]) {
      final kind = artwork ? 'artwork' : 'lyrics';
      test(
        'stopAndWait drains held $kind backfill without network work',
        () async {
          final lrclib = _answeringLrclib();
          final artworkStore = _CountingArtworkStore(
            () async => serviceSupportDir,
          );
          final backfill = DownloadService(
            appSettingsDao: database.appSettingsDao,
            cacheDao: database.cacheDao,
            downloadQueueDao: database.downloadQueueDao,
            libraryDao: database.libraryDao,
            sourceFor: onlySource(_lyriclessApiClient),
            isConnected: () => true,
            readWifiOnly: () => false,
            readIsWifi: () => true,
            readCustomDownloadFolderEnabled: () => false,
            readCustomDownloadFolderPath: () => null,
            readApplicationSupportDirectory: () async => serviceSupportDir,
            lrclibClient: lrclib,
            readCoverArtCacheManager: _MockCacheManager.new,
            artworkStore: artworkStore,
            playbackHoldLimit: const Duration(minutes: 10),
          );
          addTearDown(backfill.stopAndWait);
          await _seedPermanentSong(
            database,
            id: 'song-held',
            title: 'Held',
            coverArt: artwork ? 'held-cover' : null,
          );
          backfill.yieldToPlayback(loading: true, songId: 'playing');
          await backfill.start();
          await Future<void>.delayed(const Duration(milliseconds: 300));
          expect(backfill.holdingForPlayback, isTrue);
          await expectLater(
            backfill.stopAndWait().timeout(const Duration(seconds: 3)),
            completes,
          );
          if (artwork) {
            expect(artworkStore.ensureCalls, 0);
          } else {
            verifyNever(
              () => lrclib.searchLyrics(
                artist: any(named: 'artist'),
                title: any(named: 'title'),
                background: any(named: 'background'),
                cancelToken: any(named: 'cancelToken'),
              ),
            );
          }
          expect(
            await database.libraryDao.getExternalLyricsCache('song-held'),
            isNull,
          );
        },
        skip: !sqliteAvailable,
      );

      test(
        '$kind backfill pauses on cellular mid-pass and resumes on wifi',
        () async {
          var wifi = true;
          var requests = 0;
          final firstRequest = Completer<void>();
          late DownloadService backfill;
          void requested() {
            requests++;
            if (requests == 1) {
              wifi = false;
              backfill.yieldToPlayback(loading: true, songId: 'playing');
              firstRequest.complete();
            }
          }

          final artworkStore = _CountingArtworkStore(
            () async => serviceSupportDir,
            onEnsure: artwork ? requested : null,
          );
          final lrclib = _answeringLrclib();
          if (!artwork) {
            when(
              () => lrclib.searchLyrics(
                artist: any(named: 'artist'),
                title: any(named: 'title'),
                background: any(named: 'background'),
                cancelToken: any(named: 'cancelToken'),
              ),
            ).thenAnswer((invocation) async {
              requested();
              return [
                LrclibLyrics(
                  artistName: 'Artist',
                  trackName: invocation.namedArguments[#title] as String,
                  duration: 200,
                  syncedLyrics: '[00:01.00]line',
                ),
              ];
            });
          }
          backfill = DownloadService(
            appSettingsDao: database.appSettingsDao,
            cacheDao: database.cacheDao,
            downloadQueueDao: database.downloadQueueDao,
            libraryDao: database.libraryDao,
            sourceFor: onlySource(_lyriclessApiClient),
            isConnected: () => true,
            readWifiOnly: () => true,
            readIsWifi: () => wifi,
            readCustomDownloadFolderEnabled: () => false,
            readCustomDownloadFolderPath: () => null,
            readApplicationSupportDirectory: () async => serviceSupportDir,
            lrclibClient: lrclib,
            readCoverArtCacheManager: _MockCacheManager.new,
            artworkStore: artworkStore,
            playbackHoldLimit: const Duration(minutes: 10),
          );
          addTearDown(backfill.stopAndWait);
          for (final id in ['one', 'two']) {
            await _seedPermanentSong(
              database,
              id: id,
              title: id,
              coverArt: artwork ? 'cover-$id' : null,
            );
            if (artwork) {
              await database.libraryDao.upsertExternalLyricsCache(
                songId: id,
                source: 'serverSynced',
                syncedLyrics: '[00:01.00]cached',
              );
            }
          }
          await backfill.start();
          await firstRequest.future.timeout(const Duration(seconds: 3));
          await Future<void>.delayed(const Duration(milliseconds: 350));
          backfill.yieldToPlayback(loading: false);
          await Future<void>.delayed(const Duration(milliseconds: 400));
          expect(
            requests,
            1,
            reason: 'the second item must not start on cellular after the hold',
          );
          wifi = true;
          await backfill.processQueuedDownloads();
          if (artwork) {
            for (
              var i = 0;
              i < 60 && artworkStore.ensuredIds.toSet().length < 2;
              i++
            ) {
              await Future<void>.delayed(const Duration(milliseconds: 50));
            }
            expect(artworkStore.ensuredIds.toSet(), {'cover-one', 'cover-two'});
          } else {
            expect(
              (await _pollLyrics(database, 'one'))?.syncedLyrics,
              isNotNull,
            );
            expect(
              (await _pollLyrics(database, 'two'))?.syncedLyrics,
              isNotNull,
            );
            expect(requests, 2);
          }
        },
        skip: !sqliteAvailable,
      );
    }

    test('lyrics backfill waits while the playback hold is active', () async {
      final lrclib = _answeringLrclib();
      final service = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(_rejectingApiClient),
        isConnected: () => true,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => false,
        readCustomDownloadFolderPath: () => null,
        readApplicationSupportDirectory: () async => serviceSupportDir,
        lrclibClient: lrclib,
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: _OfflineArtworkStore(),
        playbackHoldLimit: const Duration(minutes: 10),
      );
      addTearDown(service.stopAndWait);

      await _seedPermanentSong(database, id: 'song-hold', title: 'Held');

      // A stream load holds new work before the backfill can fetch.
      service.yieldToPlayback(loading: true, songId: 'now-playing');
      await service.start();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      verifyNever(
        () => lrclib.searchLyrics(
          artist: any(named: 'artist'),
          title: any(named: 'title'),
          background: any(named: 'background'),
          cancelToken: any(named: 'cancelToken'),
        ),
      );
      expect(
        await database.libraryDao.getExternalLyricsCache('song-hold'),
        isNull,
      );

      service.yieldToPlayback(loading: false);
      final cached = await _pollLyrics(database, 'song-hold');
      expect(cached?.syncedLyrics, '[00:01.00]line');
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    test(
      'start() backfill is a no-op when there are no permanent downloads',
      () async {
        // No cached_tracks entries — backfill should exit early without error.
        await expectLater(service.start(), completes);
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    // -----------------------------------------------------------------------
    // start() recovers stuck downloads
    // -----------------------------------------------------------------------

    test('start recovers items stuck in downloading status', () async {
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(id: 'song-1', title: 'Song 1'),
      ]);

      // Simulate an item stuck in downloading (app was killed).
      final id = await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('song-1'),
          status: DownloadStatus.downloading,
          addedAt: DateTime(2025, 1, 1),
        ),
      );
      await database.downloadQueueDao.updateProgress(id, 0.5);

      // Start the service — should requeue the stuck item.
      await service.start();

      // Give the stream subscription a tick to fire.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final items = await database.downloadQueueDao.watchQueue().first;
      expect(items, hasLength(1));
      // The item should now be failed (because there's no API client)
      // or queued (if requeue happened and no processing cycle ran
      // successfully). Since our readApiClient returns null, the service
      // will mark it as failed after attempted processing.
      expect(
        items.first.status,
        anyOf(DownloadStatus.queued, DownloadStatus.failed),
      );
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    test(
      'queued item promotes compatible rolling cache during processing',
      () async {
        final supportDir = await Directory.systemTemp.createTemp(
          'navis_support_',
        );
        final rollingDir = await Directory.systemTemp.createTemp(
          'navis_rolling_',
        );
        addTearDown(() => supportDir.delete(recursive: true));
        addTearDown(() => rollingDir.delete(recursive: true));

        final rollingFile = File('${rollingDir.path}/song-1.mp3')
          ..writeAsBytesSync(<int>[1, 2, 3]);
        final rollingService = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => null),
          isConnected: () => false,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => false,
          readCustomDownloadFolderPath: () => null,
          lrclibClient: LrclibClient(),
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
          readApplicationSupportDirectory: () async => supportDir,
        );
        addTearDown(rollingService.stop);

        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            id: 'song-1',
            title: 'Cached Song',
            artistName: const Value('Cached Artist'),
          ),
        ]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-1',
            filePath: rollingFile.path,
            fileSize: 3,
            format: 'mp3',
            bitRate: const Value(320),
            cacheType: CacheType.rolling,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );
        await database.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: const Value('song-1'),
            quality: const Value('128'),
            format: const Value('mp3'),
            status: DownloadStatus.queued,
            addedAt: DateTime(2025, 1, 1),
          ),
        );

        await rollingService.processQueuedDownloads();

        expect(await database.downloadQueueDao.watchQueue().first, isEmpty);
        final cached = await database.cacheDao.getCachedTrack('song-1');
        expect(cached?.cacheType, CacheType.permanent);
        expect(File(cached!.filePath).existsSync(), isTrue);
        expect(rollingFile.existsSync(), isFalse);
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test('rolling promotion pre-caches standard-size cover art', () async {
      final supportDir = await Directory.systemTemp.createTemp(
        'navis_support_',
      );
      final rollingDir = await Directory.systemTemp.createTemp(
        'navis_rolling_',
      );
      addTearDown(() => supportDir.delete(recursive: true));
      addTearDown(() => rollingDir.delete(recursive: true));

      final cacheManager = _MockCacheManager();
      final artFile = MemoryFileSystem.test().file('art.jpg')
        ..writeAsBytesSync(<int>[9, 9, 9]);
      when(() => cacheManager.downloadFile(any(), key: any(named: 'key')))
          .thenAnswer(
            (invocation) async => FileInfo(
              artFile,
              FileSource.Online,
              DateTime.now().add(const Duration(days: 1)),
              invocation.positionalArguments.first as String,
            ),
          );
      final apiClient = SubsonicApiClient(
        idKey: '',
        baseUrl: 'https://example.com',
        authConfig: const SubsonicAuthConfig(
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
      );
      final rollingFile = File('${rollingDir.path}/song-1.mp3')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      final rollingService = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(() => apiClient),
        isConnected: () => true,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => false,
        readCustomDownloadFolderPath: () => null,
        lrclibClient: LrclibClient(),
        readCoverArtCacheManager: () => cacheManager,
        artworkStore: _OfflineArtworkStore(),
        readApplicationSupportDirectory: () async => supportDir,
      );
      addTearDown(rollingService.stop);

      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'Cached Song',
          artistName: const Value('Cached Artist'),
          coverArt: const Value('cover-1'),
        ),
      ]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-1',
          filePath: rollingFile.path,
          fileSize: 3,
          format: 'mp3',
          bitRate: const Value(320),
          cacheType: CacheType.rolling,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );
      await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('song-1'),
          quality: const Value('128'),
          format: const Value('mp3'),
          status: DownloadStatus.queued,
          addedAt: DateTime(2025, 1, 1),
        ),
      );

      await rollingService.processQueuedDownloads();

      verify(
        () => cacheManager.downloadFile(
          any(that: contains('size=600')),
          key: coverArtImageCacheKey('cover-1', kCoverArtStandardSize),
        ),
      ).called(1);
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    test('rolling promotion prefetches lyrics for offline use', () async {
      final supportDir = await Directory.systemTemp.createTemp(
        'navis_support_',
      );
      final rollingDir = await Directory.systemTemp.createTemp(
        'navis_rolling_',
      );
      addTearDown(() => supportDir.delete(recursive: true));
      addTearDown(() => rollingDir.delete(recursive: true));

      final rollingFile = File('${rollingDir.path}/song-1.mp3')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      final rollingService = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(_rejectingApiClient),
        isConnected: () => true,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => false,
        readCustomDownloadFolderPath: () => null,
        lrclibClient: _answeringLrclib(),
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: _OfflineArtworkStore(),
        readApplicationSupportDirectory: () async => supportDir,
      );
      addTearDown(rollingService.stopAndWait);

      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'Promoted Song',
          artistName: const Value('Artist'),
          duration: const Value(200),
          coverArt: const Value('cover-1'),
        ),
      ]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-1',
          filePath: rollingFile.path,
          fileSize: 3,
          format: 'mp3',
          bitRate: const Value(320),
          cacheType: CacheType.rolling,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );

      expect(await rollingService.promoteToPermanent('song-1'), isTrue);

      final cached = await _pollLyrics(database, 'song-1');
      expect(cached?.syncedLyrics, '[00:01.00]line');
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    for (final metadataWriteFails in <bool>[false, true]) {
      test(
        metadataWriteFails
            ? 'artwork metadata failure does not fail the completed audio download'
            : 'completed download pre-caches standard-size cover art',
        () async {
          final supportDir = await Directory.systemTemp.createTemp(
            'navis_support_',
          );
          addTearDown(() => supportDir.delete(recursive: true));

          final dio = _MockDio();
          when(
            () => dio.downloadUri(
              any<Uri>(),
              any<dynamic>(),
              cancelToken: any<CancelToken?>(named: 'cancelToken'),
              onReceiveProgress: any<ProgressCallback?>(
                named: 'onReceiveProgress',
              ),
            ),
          ).thenAnswer((invocation) async {
            final savePath = invocation.positionalArguments[1] as String;
            await File(savePath).parent.create(recursive: true);
            await File(savePath).writeAsBytes(<int>[1, 2, 3, 4]);
            return Response<void>(
              requestOptions: RequestOptions(path: 'download'),
              statusCode: 200,
            );
          });

          final cacheManager = _MockCacheManager();
          final artFile = MemoryFileSystem.test().file('art.jpg')
            ..writeAsBytesSync(<int>[8, 8, 8]);
          when(
            () => cacheManager.downloadFile(any(), key: any(named: 'key')),
          ).thenAnswer((invocation) async {
            if (metadataWriteFails) throw StateError('Metadata write failed');
            return FileInfo(
              artFile,
              FileSource.Online,
              DateTime.now().add(const Duration(days: 1)),
              invocation.positionalArguments.first as String,
            );
          });
          final apiClient = SubsonicApiClient(
            idKey: '',
            baseUrl: 'https://example.com',
            authConfig: const SubsonicAuthConfig(
              username: 'alice',
              password: 'secret',
              apiVersion: '1.16.1',
            ),
            enableLogging: false,
          );
          final downloadService = DownloadService(
            appSettingsDao: database.appSettingsDao,
            cacheDao: database.cacheDao,
            downloadQueueDao: database.downloadQueueDao,
            libraryDao: database.libraryDao,
            sourceFor: onlySource(() => apiClient),
            isConnected: () => true,
            readWifiOnly: () => false,
            readIsWifi: () => true,
            readCustomDownloadFolderEnabled: () => false,
            readCustomDownloadFolderPath: () => null,
            lrclibClient: LrclibClient(),
            readCoverArtCacheManager: () => cacheManager,
            artworkStore: _OfflineArtworkStore(),
            readApplicationSupportDirectory: () async => supportDir,
            dio: dio,
          );
          addTearDown(downloadService.stop);

          await database.libraryDao.upsertSongs(<SongsTableCompanion>[
            SongsTableCompanion.insert(
              id: 'song-1',
              title: 'Downloaded Song',
              artistName: const Value('Downloaded Artist'),
              suffix: const Value('mp3'),
              coverArt: const Value('cover-1'),
            ),
          ]);
          await database.downloadQueueDao.enqueue(
            DownloadQueueTableCompanion.insert(
              songId: const Value('song-1'),
              status: DownloadStatus.queued,
              addedAt: DateTime(2025, 1, 1),
            ),
          );

          await downloadService.processQueuedDownloads();

          expect(await database.downloadQueueDao.watchQueue().first, isEmpty);
          final cached = await database.cacheDao.getCachedTrack('song-1');
          expect(cached?.downloadStatus, DownloadStatus.complete);
          expect(cached?.cacheType, CacheType.permanent);

          verify(
            () => cacheManager.downloadFile(
              any(that: contains('size=600')),
              key: coverArtImageCacheKey('cover-1', kCoverArtStandardSize),
            ),
          ).called(1);
        },
        skip: sqliteAvailable ? null : 'sqlite3 not available',
      );
    }

    test('a sidecar manifest failure keeps the finished download', () async {
      final supportDir = await Directory.systemTemp.createTemp(
        'navis_support_',
      );
      addTearDown(() => supportDir.delete(recursive: true));
      // A locked or unusable sidecar: a directory where the file belongs.
      Directory('${supportDir.path}/audio/permanent/.navis-downloads.sqlite')
          .createSync(recursive: true);

      final dio = _MockDio();
      when(
        () => dio.downloadUri(
          any<Uri>(),
          any<dynamic>(),
          cancelToken: any<CancelToken?>(named: 'cancelToken'),
          onReceiveProgress: any<ProgressCallback?>(named: 'onReceiveProgress'),
        ),
      ).thenAnswer((invocation) async {
        final savePath = invocation.positionalArguments[1] as String;
        await File(savePath).parent.create(recursive: true);
        await File(savePath).writeAsBytes(<int>[1, 2, 3, 4]);
        return Response<void>(
          requestOptions: RequestOptions(path: 'download'),
          statusCode: 200,
        );
      });
      final apiClient = SubsonicApiClient(
        idKey: '',
        baseUrl: 'https://example.com',
        authConfig: const SubsonicAuthConfig(
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
      );
      final downloadService = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(() => apiClient),
        isConnected: () => true,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => false,
        readCustomDownloadFolderPath: () => null,
        lrclibClient: LrclibClient(),
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: _OfflineArtworkStore(),
        readApplicationSupportDirectory: () async => supportDir,
        dio: dio,
      );
      addTearDown(downloadService.stop);

      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'Downloaded Song',
          artistName: const Value('Downloaded Artist'),
          suffix: const Value('mp3'),
        ),
      ]);
      await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('song-1'),
          status: DownloadStatus.queued,
          addedAt: DateTime(2025, 1, 1),
        ),
      );

      await downloadService.processQueuedDownloads();

      final track = await database.cacheDao.getCachedTrack('song-1');
      expect(track, isNotNull);
      expect(File(track!.filePath).existsSync(), isTrue);
      expect(await database.downloadQueueDao.getQueuedItems(), isEmpty);
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    test(
      'queued item completes from compatible permanent cache during processing',
      () async {
        final cacheDir = await Directory.systemTemp.createTemp(
          'navis_permanent_cache_',
        );
        addTearDown(() => cacheDir.delete(recursive: true));
        final cachedFile = File('${cacheDir.path}/song-1.mp3')
          ..writeAsBytesSync(<int>[1, 2, 3]);

        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-1',
            filePath: cachedFile.path,
            fileSize: 3,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );
        await database.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: const Value('song-1'),
            status: DownloadStatus.queued,
            addedAt: DateTime(2025, 1, 1),
          ),
        );

        await service.processQueuedDownloads();

        expect(await database.downloadQueueDao.watchQueue().first, isEmpty);
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test(
      'stopAndWait prevents a cancelled transfer from recreating queue state',
      () async {
        final supportDir = await Directory.systemTemp.createTemp(
          'navis_cancelled_download_',
        );
        addTearDown(() => supportDir.delete(recursive: true));
        final dio = _MockDio();
        final downloadStarted = Completer<void>();
        when(
          () => dio.downloadUri(
            any<Uri>(),
            any<dynamic>(),
            cancelToken: any<CancelToken?>(named: 'cancelToken'),
            onReceiveProgress: any<ProgressCallback?>(
              named: 'onReceiveProgress',
            ),
          ),
        ).thenAnswer((invocation) async {
          final token = invocation.namedArguments[#cancelToken] as CancelToken;
          final progress =
              invocation.namedArguments[#onReceiveProgress]
                  as ProgressCallback?;
          progress?.call(1, 10);
          if (!downloadStarted.isCompleted) {
            downloadStarted.complete();
          }
          await token.whenCancel;
          throw DioException(
            requestOptions: RequestOptions(path: 'download'),
            type: DioExceptionType.cancel,
          );
        });
        final apiClient = SubsonicApiClient(
          idKey: '',
          baseUrl: 'https://example.com',
          authConfig: const SubsonicAuthConfig(
            username: 'alice',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
          enableLogging: false,
        );
        final cancellingService = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => apiClient),
          isConnected: () => true,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => false,
          readCustomDownloadFolderPath: () => null,
          lrclibClient: LrclibClient(),
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
          readApplicationSupportDirectory: () async => supportDir,
          dio: dio,
        );
        addTearDown(cancellingService.stop);
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(id: 'song-1', title: 'Song 1'),
        ]);
        await database.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: const Value('song-1'),
            status: DownloadStatus.queued,
            addedAt: DateTime.now(),
          ),
        );

        await cancellingService.start();
        await downloadStarted.future;
        await cancellingService.stopAndWait();
        await database.downloadQueueDao.clearQueue();
        await Future<void>.delayed(Duration.zero);

        expect(await database.downloadQueueDao.watchQueue().first, isEmpty);
        expect(await database.cacheDao.getCachedTrack('song-1'), isNull);
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test(
      'queued item remains blocked by wifi-only then processes after trigger',
      () async {
        final cacheDir = await Directory.systemTemp.createTemp(
          'navis_permanent_cache_',
        );
        addTearDown(() => cacheDir.delete(recursive: true));
        final cachedFile = File('${cacheDir.path}/song-1.mp3')
          ..writeAsBytesSync(<int>[1, 2, 3]);
        var wifiOnly = true;
        var isWifi = false;
        final gatedService = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => null),
          isConnected: () => false,
          readWifiOnly: () => wifiOnly,
          readIsWifi: () => isWifi,
          readCustomDownloadFolderEnabled: () => false,
          readCustomDownloadFolderPath: () => null,
          lrclibClient: LrclibClient(),
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
        );
        addTearDown(gatedService.stop);

        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-1',
            filePath: cachedFile.path,
            fileSize: 3,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );
        await database.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: const Value('song-1'),
            status: DownloadStatus.queued,
            addedAt: DateTime(2025, 1, 1),
          ),
        );

        await gatedService.processQueuedDownloads();
        expect(
          await database.downloadQueueDao.watchQueue().first,
          hasLength(1),
        );

        wifiOnly = false;
        isWifi = false;
        await gatedService.processQueuedDownloads();

        expect(await database.downloadQueueDao.watchQueue().first, isEmpty);
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test(
      'stale queued song missing from library is removed instead of retried',
      () async {
        final apiClient = SubsonicApiClient(
          idKey: '',
          baseUrl: 'https://example.com',
          authConfig: const SubsonicAuthConfig(
            username: 'alice',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
          enableLogging: false,
        );
        final staleService = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => apiClient),
          isConnected: () => true,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => false,
          readCustomDownloadFolderPath: () => null,
          lrclibClient: LrclibClient(),
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
        );
        addTearDown(staleService.stop);

        await database.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: const Value('missing-song'),
            status: DownloadStatus.queued,
            addedAt: DateTime(2025, 1, 1),
          ),
        );

        await staleService.start();
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(await database.downloadQueueDao.watchQueue().first, isEmpty);
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test(
      'start normalizes hashed permanent downloads into artist folders',
      () async {
        final supportDir = await Directory.systemTemp.createTemp(
          'navis_support_',
        );
        addTearDown(() => supportDir.delete(recursive: true));
        final legacyDir = Directory('${supportDir.path}/audio/permanent')
          ..createSync(recursive: true);
        final legacyFile = File('${legacyDir.path}/song-1_legacy.mp3')
          ..writeAsBytesSync(<int>[1, 2, 3]);

        final normalizingService = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => null),
          isConnected: () => false,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => false,
          readCustomDownloadFolderPath: () => null,
          lrclibClient: LrclibClient(),
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
          readApplicationSupportDirectory: () async => supportDir,
        );
        addTearDown(normalizingService.stop);

        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            id: 'song-1',
            title: 'Duality',
            artistName: const Value('Slipknot'),
          ),
        ]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-1',
            filePath: legacyFile.path,
            fileSize: 3,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );

        await normalizingService.start();

        final track = await database.cacheDao.getCachedTrack('song-1');
        expect(track?.filePath, '${legacyDir.path}/Slipknot/Duality.mp3');
        expect(File(track!.filePath).existsSync(), isTrue);
        expect(legacyFile.existsSync(), isFalse);
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test(
      'configureCustomDownloadFolder moves permanent downloads to custom root',
      () async {
        final supportDir = await Directory.systemTemp.createTemp(
          'navis_default_support_',
        );
        final customDir = await Directory.systemTemp.createTemp(
          'navis_custom_downloads_',
        );
        addTearDown(() => supportDir.delete(recursive: true));
        addTearDown(() => customDir.delete(recursive: true));

        var customEnabled = false;
        String? customPath;
        final legacyDir = Directory('${supportDir.path}/audio/permanent')
          ..createSync(recursive: true);
        final legacyFile = File('${legacyDir.path}/song-1_legacy.mp3')
          ..writeAsBytesSync(<int>[7, 8, 9]);

        final movingService = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => null),
          isConnected: () => false,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => customEnabled,
          readCustomDownloadFolderPath: () => customPath,
          lrclibClient: LrclibClient(),
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
          readApplicationSupportDirectory: () async => supportDir,
        );
        addTearDown(movingService.stop);

        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            id: 'song-1',
            title: 'Duality',
            artistName: const Value('Slipknot'),
          ),
        ]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-1',
            filePath: legacyFile.path,
            fileSize: 3,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );

        await movingService.configureCustomDownloadFolder(
          enabled: true,
          path: customDir.path,
        );
        customEnabled = true;
        customPath = customDir.path;

        final track = await database.cacheDao.getCachedTrack('song-1');
        expect(track?.filePath, '${customDir.path}/Slipknot/Duality.mp3');
        expect(File(track!.filePath).existsSync(), isTrue);
        expect(legacyFile.existsSync(), isFalse);

        final settings = await database.appSettingsDao.getSettings();
        expect(settings?.customDownloadFolderEnabled, isTrue);
        expect(settings?.customDownloadFolderPath, customDir.path);
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test(
      'a folder the clone guard rejects is neither scanned nor configured',
      () async {
        final supportDir = await Directory.systemTemp.createTemp(
          'navis_default_support_',
        );
        final userDir = await Directory.systemTemp.createTemp(
          'navis_user_downloads_',
        );
        addTearDown(() => supportDir.delete(recursive: true));
        addTearDown(() => userDir.delete(recursive: true));
        final userFile = File('${userDir.path}/Artist/Song.mp3')
          ..createSync(recursive: true)
          ..writeAsBytesSync(<int>[1, 2, 3]);
        final legacyDir = Directory('${supportDir.path}/audio/permanent')
          ..createSync(recursive: true);
        final legacyFile = File('${legacyDir.path}/song-1_legacy.mp3')
          ..writeAsBytesSync(<int>[7, 8, 9]);
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(id: 'song-1', title: 'Duality'),
        ]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-1',
            filePath: legacyFile.path,
            fileSize: 3,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );
        final guardedService = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => null),
          isConnected: () => false,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => false,
          readCustomDownloadFolderPath: () => null,
          lrclibClient: LrclibClient(),
          readCoverArtCacheManager: _MockCacheManager.new,
          readApplicationSupportDirectory: () async => supportDir,
          rejectsCustomFolder: (path) => path == userDir.path,
        );
        addTearDown(guardedService.stop);

        await expectLater(
          guardedService.previewCustomDownloadFolder(userDir.path),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          guardedService.configureCustomDownloadFolder(
            enabled: true,
            path: userDir.path,
          ),
          throwsA(isA<FileSystemException>()),
        );

        expect(legacyFile.existsSync(), isTrue);
        expect(userFile.existsSync(), isTrue);
        expect(userDir.listSync(recursive: true), hasLength(2));
        final settings = await database.appSettingsDao.getSettings();
        expect(settings?.customDownloadFolderEnabled, isFalse);
        expect(settings?.customDownloadFolderPath, isNull);
        // Turning the folder off is never blocked.
        await guardedService.configureCustomDownloadFolder(enabled: false);
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test('configureCustomDownloadFolder rolls back moved files when relocation fails', () async {
      final supportDir = await Directory.systemTemp.createTemp(
        'navis_default_support_',
      );
      final customDir = await Directory.systemTemp.createTemp(
        'navis_custom_downloads_',
      );
      addTearDown(() => supportDir.delete(recursive: true));
      addTearDown(() => customDir.delete(recursive: true));

      final blockingFile = File('${customDir.path}/Slipknot')
        ..writeAsStringSync('not a directory');

      const customEnabled = false;
      String? customPath;
      final legacyDir = Directory('${supportDir.path}/audio/permanent')
        ..createSync(recursive: true);
      final legacyFile = File('${legacyDir.path}/song-1_legacy.mp3')
        ..writeAsBytesSync(<int>[4, 5, 6]);

      final movingService = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(() => null),
        isConnected: () => false,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => customEnabled,
        readCustomDownloadFolderPath: () => customPath,
        lrclibClient: LrclibClient(),
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: _OfflineArtworkStore(),
        readApplicationSupportDirectory: () async => supportDir,
      );
      addTearDown(movingService.stop);

      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'Duality',
          artistName: const Value('Slipknot'),
        ),
      ]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-1',
          filePath: legacyFile.path,
          fileSize: 3,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );

      await expectLater(
        () => movingService.configureCustomDownloadFolder(
          enabled: true,
          path: customDir.path,
        ),
        throwsA(isA<FileSystemException>()),
      );

      final track = await database.cacheDao.getCachedTrack('song-1');
      expect(track?.filePath, legacyFile.path);
      expect(legacyFile.existsSync(), isTrue);
      expect(blockingFile.existsSync(), isTrue);

      final settings = await database.appSettingsDao.getSettings();
      expect(settings?.customDownloadFolderEnabled, isFalse);
      expect(settings?.customDownloadFolderPath, isNull);
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    for (final mode in ['fails', 'lands', 'occupied']) {
      final copyFails = mode == 'fails';
      test(
        'cross-volume relocation copy ${switch (mode) {
          'fails' => 'leaves no truncated file at the final path',
          'lands' => 'lands whole through a part file',
          _ => 'refuses an occupied part name and leaves it alone',
        }}',
        () async {
          final supportDir = await Directory.systemTemp.createTemp(
            'navis_default_support_',
          );
          final customDir = await Directory.systemTemp.createTemp(
            'navis_custom_downloads_',
          );
          addTearDown(() => supportDir.delete(recursive: true));
          addTearDown(() => customDir.delete(recursive: true));
          final legacyDir = Directory('${supportDir.path}/audio/permanent')
            ..createSync(recursive: true);
          final legacyFile = File('${legacyDir.path}/song-1_legacy.mp3')
            ..writeAsBytesSync(<int>[4, 5, 6]);
          final movingService = DownloadService(
            appSettingsDao: database.appSettingsDao,
            cacheDao: database.cacheDao,
            downloadQueueDao: database.downloadQueueDao,
            libraryDao: database.libraryDao,
            sourceFor: onlySource(() => null),
            isConnected: () => false,
            readWifiOnly: () => false,
            readIsWifi: () => true,
            readCustomDownloadFolderEnabled: () => false,
            readCustomDownloadFolderPath: () => null,
            lrclibClient: LrclibClient(),
            readCoverArtCacheManager: _MockCacheManager.new,
            artworkStore: _OfflineArtworkStore(),
            readApplicationSupportDirectory: () async => supportDir,
          );
          addTearDown(movingService.stop);
          await database.libraryDao.upsertSongs(<SongsTableCompanion>[
            SongsTableCompanion.insert(
              id: 'song-1',
              title: 'Duality',
              artistName: const Value('Slipknot'),
            ),
          ]);
          await database.cacheDao.upsertCachedTrack(
            CachedTracksTableCompanion.insert(
              songId: 'song-1',
              filePath: legacyFile.path,
              fileSize: 3,
              format: 'mp3',
              cacheType: CacheType.permanent,
              downloadStatus: DownloadStatus.complete,
              lastAccessedAt: DateTime.now(),
            ),
          );

          final foreignPart = File(
            '${customDir.path}/Slipknot/Duality.mp3.navis-part',
          );
          if (mode == 'occupied') {
            foreignPart.createSync(recursive: true);
            foreignPart.writeAsBytesSync(<int>[9, 9]);
          }
          // The source cannot be renamed (another volume); its copy either
          // dies after writing some bytes or succeeds.
          final relocation = IOOverrides.runZoned(
            () => movingService.configureCustomDownloadFolder(
              enabled: true,
              path: customDir.path,
            ),
            createFile: (path) {
              final file = Zone.root.run(() => File(path));
              return path == legacyFile.path
                  ? _CrossVolumeFile(file, copyFails: copyFails)
                  : file;
            },
          );
          List<File> moved() => customDir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => !f.path.endsWith('.sqlite'))
              .toList();
          if (mode == 'occupied') {
            await expectLater(relocation, throwsA(isA<FileSystemException>()));
            expect(moved().single.path, foreignPart.path);
            expect(foreignPart.readAsBytesSync(), <int>[9, 9]);
            expect(legacyFile.existsSync(), isTrue);
          } else if (copyFails) {
            await expectLater(relocation, throwsA(isA<FileSystemException>()));
            expect(moved(), isEmpty);
            expect(legacyFile.existsSync(), isTrue);
          } else {
            await relocation;
            expect(moved().single.readAsBytesSync(), <int>[4, 5, 6]);
            expect(moved().single.path, isNot(endsWith('.navis-part')));
            expect(legacyFile.existsSync(), isFalse);
          }
        },
        skip: sqliteAvailable ? null : 'sqlite3 not available',
      );
    }

    group('leaving a custom folder', () {
      late Directory supportDir;
      late Directory customDir;
      late File adopted;
      var customEnabled = true;
      String? customPath;
      late DownloadService folderService;

      setUp(() async {
        supportDir = await Directory.systemTemp.createTemp(
          'navis_default_support_',
        );
        customDir = await Directory.systemTemp.createTemp(
          'navis_custom_adopted_',
        );
        addTearDown(() => supportDir.delete(recursive: true));
        addTearDown(() => customDir.delete(recursive: true));
        adopted = File('${customDir.path}/Album X/01 Duality.mp3')
          ..createSync(recursive: true)
          ..writeAsBytesSync(<int>[4, 5, 6]);
        customEnabled = true;
        customPath = customDir.path;
        folderService = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => null),
          isConnected: () => false,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => customEnabled,
          readCustomDownloadFolderPath: () => customPath,
          lrclibClient: LrclibClient(),
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
          readApplicationSupportDirectory: () async => supportDir,
        );
        addTearDown(folderService.stop);
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            id: 'song-1',
            title: 'Duality',
            artistName: const Value('Slipknot'),
          ),
          SongsTableCompanion.insert(
            id: 'song-2',
            title: 'Psychosocial',
            artistName: const Value('Slipknot'),
          ),
        ]);
      });

      /// The Downloads settings sequence: scan, switch, adopt.
      Future<int> chooseFolder(
        String path, {
        Map<String, String> manualSongIds = const <String, String>{},
      }) async {
        final preview = await folderService.previewCustomDownloadFolder(path);
        await folderService.configureCustomDownloadFolder(
          enabled: true,
          path: path,
        );
        customEnabled = true;
        customPath = path;
        final result = await folderService.importCustomDownloadFolder(
          preview,
          manualSongIds: manualSongIds,
        );
        return result.importedCount;
      }

      Future<void> adoptFile() async {
        final preview = await folderService.previewCustomDownloadFolder(
          customDir.path,
        );
        final result = await folderService.importCustomDownloadFolder(
          preview,
          manualSongIds: <String, String>{'Album X/01 Duality.mp3': 'song-1'},
        );
        expect(result.importedCount, 1);
        expect(
          (await database.cacheDao.getCachedTrack('song-1'))?.filePath,
          adopted.path,
        );
      }

      Future<File> addPermanentDownload(String path, String songId) async {
        final file = File(path)
          ..createSync(recursive: true)
          ..writeAsBytesSync(<int>[7, 8, 9]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: songId,
            filePath: file.path,
            fileSize: 3,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );
        return file;
      }

      test('turning it off leaves every file there and forgets it', () async {
        await adoptFile();
        final downloaded = await addPermanentDownload(
          '${customDir.path}/Slipknot/Psychosocial.mp3',
          'song-2',
        );

        await folderService.configureCustomDownloadFolder(enabled: false);
        customEnabled = false;
        customPath = null;

        expect(adopted.existsSync(), isTrue);
        expect(downloaded.existsSync(), isTrue);
        expect(
          File(p.join(customDir.path, permanentDownloadManifestFileName))
              .existsSync(),
          isTrue,
        );
        expect(await database.cacheDao.getPermanentEntries(), isEmpty);
        expect(
          Directory('${supportDir.path}/audio/permanent').existsSync() &&
              Directory('${supportDir.path}/audio/permanent')
                  .listSync(recursive: true)
                  .whereType<File>()
                  .isNotEmpty,
          isFalse,
        );
        final settings = await database.appSettingsDao.getSettings();
        expect(settings?.customDownloadFolderEnabled, isFalse);
        expect(settings?.customDownloadFolderPath, isNull);

        // A later start must not move anything out of the folder either.
        await folderService.start();
        expect(adopted.existsSync(), isTrue);
        expect(downloaded.existsSync(), isTrue);

        // Choosing the folder again adopts the file back from its index.
        expect(await chooseFolder(customDir.path), greaterThanOrEqualTo(1));
        expect(
          (await database.cacheDao.getCachedTrack('song-1'))?.filePath,
          adopted.path,
        );
      }, skip: sqliteAvailable ? null : 'sqlite3 not available');

      test('switching folders leaves the old folder alone and moves app-stored '
          'downloads', () async {
        await adoptFile();
        final appStored = await addPermanentDownload(
          '${supportDir.path}/audio/permanent/song-2_legacy.mp3',
          'song-2',
        );
        final otherDir = await Directory.systemTemp.createTemp(
          'navis_custom_other_',
        );
        addTearDown(() => otherDir.delete(recursive: true));

        await chooseFolder(otherDir.path);

        expect(adopted.existsSync(), isTrue);
        expect(await database.cacheDao.getCachedTrack('song-1'), isNull);
        expect(appStored.existsSync(), isFalse);
        final moved = await database.cacheDao.getCachedTrack('song-2');
        expect(moved?.filePath, '${otherDir.path}/Slipknot/Psychosocial.mp3');
        expect(File(moved!.filePath).existsSync(), isTrue);
        expect(Directory('${otherDir.path}/Slipknot').listSync(), hasLength(1));
      }, skip: sqliteAvailable ? null : 'sqlite3 not available');

      test(
        'switching to a folder that holds copies of its songs adopts them',
        () async {
          await adoptFile();
          final otherDir = await Directory.systemTemp.createTemp(
            'navis_custom_copy_',
          );
          addTearDown(() => otherDir.delete(recursive: true));
          final copy = File('${otherDir.path}/Slipknot/Duality.mp3')
            ..createSync(recursive: true)
            ..writeAsBytesSync(<int>[4, 5, 6]);

          // The scan runs before the switch, while song-1 is still a
          // download in the first folder.
          expect(await chooseFolder(otherDir.path), 1);

          expect(
            (await database.cacheDao.getCachedTrack('song-1'))?.filePath,
            copy.path,
          );
          expect(adopted.existsSync(), isTrue);
        },
        skip: sqliteAvailable ? null : 'sqlite3 not available',
      );

      test('choosing the same folder through another spelling keeps its '
          'downloads', () async {
        await adoptFile();
        final linkRoot = await Directory.systemTemp.createTemp(
          'navis_custom_link_',
        );
        addTearDown(() => linkRoot.delete(recursive: true));
        final link = Link('${linkRoot.path}/Music')..createSync(customDir.path);
        // The folder was first chosen through the link.
        customPath = link.path;
        final downloaded = await addPermanentDownload(
          '${link.path}/Slipknot/Psychosocial.mp3',
          'song-2',
        );
        final before = customDir
            .listSync(recursive: true)
            .map((entity) => entity.path)
            .toSet();

        await chooseFolder(customDir.path);

        expect(
          (await database.cacheDao.getCachedTrack('song-1'))?.filePath,
          adopted.path,
        );
        expect(
          (await database.cacheDao.getCachedTrack('song-2'))?.filePath,
          downloaded.path,
        );
        expect(
          customDir
              .listSync(recursive: true)
              .map((entity) => entity.path)
              .toSet(),
          before,
        );
      }, skip: !sqliteAvailable || Platform.isWindows);

      test('a failed switch keeps the old folder and its downloads', () async {
        await adoptFile();
        final appStored = await addPermanentDownload(
          '${supportDir.path}/audio/permanent/song-2_legacy.mp3',
          'song-2',
        );
        final otherDir = await Directory.systemTemp.createTemp(
          'navis_custom_blocked_',
        );
        addTearDown(() => otherDir.delete(recursive: true));
        // A file where the artist folder must go makes the move fail.
        File('${otherDir.path}/Slipknot').writeAsStringSync('blocking');

        await expectLater(
          folderService.configureCustomDownloadFolder(
            enabled: true,
            path: otherDir.path,
          ),
          throwsA(isA<FileSystemException>()),
        );

        expect(
          (await database.cacheDao.getCachedTrack('song-1'))?.filePath,
          adopted.path,
        );
        expect(adopted.existsSync(), isTrue);
        expect(
          (await database.cacheDao.getCachedTrack('song-2'))?.filePath,
          appStored.path,
        );
        expect(appStored.existsSync(), isTrue);
        final settings = await database.appSettingsDao.getSettings();
        expect(settings?.customDownloadFolderPath, isNot(otherDir.path));
      }, skip: sqliteAvailable ? null : 'sqlite3 not available');

      test(
        'choosing the same folder again keeps adopted files where they are',
        () async {
          await adoptFile();

          await chooseFolder(customDir.path);

          expect(
            (await database.cacheDao.getCachedTrack('song-1'))?.filePath,
            adopted.path,
          );
          expect(adopted.existsSync(), isTrue);
          expect(Directory('${customDir.path}/Slipknot').existsSync(), isFalse);
        },
        skip: sqliteAvailable ? null : 'sqlite3 not available',
      );

      test('start forgets a pre-1.2.8 Android folder path and leaves its '
          'files there', () async {
        // Before 1.2.8 the Android folder picker stored a plain path, not a
        // persisted SAF tree.
        await database.appSettingsDao.updateCustomDownloadFolderPath(
          customDir.path,
        );
        await database.appSettingsDao.updateCustomDownloadFolderEnabled(
          enabled: true,
        );
        expect(
          (await database.appSettingsDao.getSettings())
              ?.customDownloadFolderEnabled,
          isTrue,
        );
        await addPermanentDownload(
          '${customDir.path}/Slipknot/Duality.mp3',
          'song-1',
        );
        final appStored = await addPermanentDownload(
          '${supportDir.path}/audio/permanent/Slipknot/Psychosocial.mp3',
          'song-2',
        );
        Set<String> folderContents() => customDir
            .listSync(recursive: true)
            .map((entity) => entity.path)
            .toSet();
        final before = folderContents();
        final androidService = DownloadService(
          appSettingsDao: _FollowedSettingsDao(database, (settings) {
            customEnabled = settings.customDownloadFolderEnabled;
            customPath = settings.customDownloadFolderPath;
          }),
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => null),
          isConnected: () => false,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => customEnabled,
          readCustomDownloadFolderPath: () => customPath,
          lrclibClient: LrclibClient(),
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
          readApplicationSupportDirectory: () async => supportDir,
          isAndroid: true,
        );
        addTearDown(androidService.stop);

        await androidService.start();

        final settings = await database.appSettingsDao.getSettings();
        expect(settings?.customDownloadFolderEnabled, isFalse);
        expect(settings?.customDownloadFolderPath, isNull);
        expect(folderContents(), before);
        expect(await database.cacheDao.getCachedTrack('song-1'), isNull);
        expect(
          (await database.cacheDao.getCachedTrack('song-2'))?.filePath,
          appStored.path,
        );
        expect(appStored.existsSync(), isTrue);

        // A later start must not move anything out of the folder either.
        await androidService.stop();
        await androidService.start();
        expect(folderContents(), before);
      }, skip: sqliteAvailable ? null : 'sqlite3 not available');
    });

    test(
      'start leaves files inside a custom download folder where they are',
      () async {
        final customDir = await Directory.systemTemp.createTemp(
          'navis_custom_adopted_',
        );
        addTearDown(() => customDir.delete(recursive: true));
        final adopted = File('${customDir.path}/Album X/01 Duality.mp3')
          ..createSync(recursive: true)
          ..writeAsBytesSync(<int>[4, 5, 6]);

        final customService = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => null),
          isConnected: () => false,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => true,
          readCustomDownloadFolderPath: () => customDir.path,
          lrclibClient: LrclibClient(),
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
        );
        addTearDown(customService.stop);

        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            id: 'song-1',
            title: 'Duality',
            artistName: const Value('Slipknot'),
          ),
        ]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-1',
            filePath: adopted.path,
            fileSize: 3,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );

        await customService.start();

        final track = await database.cacheDao.getCachedTrack('song-1');
        expect(track?.filePath, adopted.path);
        expect(adopted.existsSync(), isTrue);
        expect(Directory('${customDir.path}/Slipknot').existsSync(), isFalse);
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );

    test('startup recovery keeps downloads stored through the other folder spelling', () async {
      final sandbox = await Directory.systemTemp.createTemp('navis_support_');
      addTearDown(() => sandbox.delete(recursive: true));
      final real = Directory('${sandbox.path}/real')..createSync();
      final link = Link('${sandbox.path}/link')..createSync(real.path);
      final file = File('${real.path}/audio/permanent/Artist/Song.mp3')
        ..createSync(recursive: true)
        ..writeAsBytesSync(<int>[1, 2, 3]);
      // Removed by startup recovery, which shows that it ran.
      final part = File('${file.path}.navis-part')..writeAsBytesSync(<int>[4]);
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-1',
          filePath: file.path,
          fileSize: 3,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'Song',
          artistName: const Value('Artist'),
        ),
      ]);
      final linkedService = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(() => null),
        isConnected: () => false,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => false,
        readCustomDownloadFolderPath: () => null,
        lrclibClient: LrclibClient(),
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: _OfflineArtworkStore(),
        // The app data folder reached through a link.
        readApplicationSupportDirectory: () async => Directory(link.path),
      );
      addTearDown(linkedService.stop);

      await linkedService.start();

      expect(file.existsSync(), isTrue);
      expect(await database.cacheDao.getCachedTrack('song-1'), isNotNull);
      expect(part.existsSync(), isFalse);
    }, skip: !sqliteAvailable || Platform.isWindows);

    test('a library a newer Navis used keeps every download on disk', () async {
      final sandbox = await Directory.systemTemp.createTemp('navis_support_');
      addTearDown(() => sandbox.delete(recursive: true));
      final unknown = File('${sandbox.path}/audio/permanent/Artist/Newer.mp3')
        ..createSync(recursive: true)
        ..writeAsBytesSync(<int>[4]);
      final part = File('${unknown.path}.part')..writeAsBytesSync(<int>[5]);
      final path = '${sandbox.path}/navis.sqlite';
      await database.close();
      final created = NavisDatabase.atPath(path);
      await created.customSelect('SELECT 1').get();
      await created.customStatement(
        'PRAGMA user_version = ${NavisDatabase.currentSchemaVersion + 1}',
      );
      await created.close();
      final newer = NavisDatabase.atPath(path);
      addTearDown(newer.close);
      final guarded = DownloadService(
        appSettingsDao: newer.appSettingsDao,
        cacheDao: newer.cacheDao,
        downloadQueueDao: newer.downloadQueueDao,
        libraryDao: newer.libraryDao,
        sourceFor: onlySource(() => null),
        isConnected: () => false,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => false,
        readCustomDownloadFolderPath: () => null,
        lrclibClient: LrclibClient(),
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: _OfflineArtworkStore(),
        readApplicationSupportDirectory: () async => sandbox,
      );
      addTearDown(guarded.stop);

      await expectLater(
        guarded.start(),
        throwsA(isA<DatabaseNewerException>()),
      );

      expect(unknown.existsSync(), isTrue);
      expect(part.existsSync(), isTrue);
    }, skip: !sqliteAvailable);

    group('partial files', () {
      late Directory supportDir;
      late _MockDio dio;
      final savePaths = <String>[];

      DownloadService serviceWith({String? customFolder}) {
        final downloadService = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(
            () => SubsonicApiClient(
              idKey: '',
              baseUrl: 'https://example.com',
              authConfig: const SubsonicAuthConfig(
                username: 'alice',
                password: 'secret',
                apiVersion: '1.16.1',
              ),
              enableLogging: false,
            ),
          ),
          isConnected: () => true,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => customFolder != null,
          readCustomDownloadFolderPath: () => customFolder,
          lrclibClient: LrclibClient(),
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
          readApplicationSupportDirectory: () async => supportDir,
          dio: dio,
        );
        addTearDown(downloadService.stop);
        return downloadService;
      }

      void answerDownload({required bool fail}) {
        when(
          () => dio.downloadUri(
            any<Uri>(),
            any<dynamic>(),
            cancelToken: any<CancelToken?>(named: 'cancelToken'),
            onReceiveProgress: any<ProgressCallback?>(
              named: 'onReceiveProgress',
            ),
          ),
        ).thenAnswer((invocation) async {
          final savePath = invocation.positionalArguments[1] as String;
          savePaths.add(savePath);
          await File(savePath).parent.create(recursive: true);
          await File(savePath).writeAsBytes(<int>[1, 2, 3, 4]);
          final options = RequestOptions(path: 'download');
          if (fail) {
            throw DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError,
            );
          }
          return Response<void>(requestOptions: options, statusCode: 200);
        });
      }

      Future<void> enqueueSong() async {
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            id: 'song-1',
            title: 'Song',
            artistName: const Value('Artist'),
            suffix: const Value('mp3'),
          ),
        ]);
        await database.downloadQueueDao.enqueue(
          DownloadQueueTableCompanion.insert(
            songId: const Value('song-1'),
            status: DownloadStatus.queued,
            addedAt: DateTime(2025, 1, 1),
          ),
        );
      }

      List<String> audioFilesIn(Directory root) => root
          .listSync(recursive: true)
          .whereType<File>()
          .map((file) => p.relative(file.path, from: root.path))
          .where((path) => !path.contains('.navis-downloads'))
          .toList();

      setUp(() async {
        supportDir = await Directory.systemTemp.createTemp('navis_part_');
        dio = _MockDio();
        savePaths.clear();
      });

      tearDown(() async {
        if (supportDir.existsSync()) await supportDir.delete(recursive: true);
      });

      test(
        'a download is written under a part name and renamed when complete',
        () async {
          answerDownload(fail: false);
          await enqueueSong();

          await serviceWith().processQueuedDownloads();

          final track = await database.cacheDao.getCachedTrack('song-1');
          expect(savePaths.single, '${track!.filePath}.navis-part');
          expect(File(track.filePath).existsSync(), isTrue);
          expect(File(savePaths.single).existsSync(), isFalse);
        },
        skip: sqliteAvailable ? null : 'sqlite3 not available',
      );

      test(
        'a failed transfer never leaves a file under the song name',
        () async {
          answerDownload(fail: true);
          await enqueueSong();

          await serviceWith().processQueuedDownloads();

          expect(savePaths, isNotEmpty);
          expect(
            audioFilesIn(Directory('${supportDir.path}/audio/permanent')),
            isEmpty,
          );
          expect(await database.cacheDao.getCachedTrack('song-1'), isNull);
        },
        skip: sqliteAvailable ? null : 'sqlite3 not available',
      );

      test('startup keeps unowned part files despite interrupted downloads in a custom '
          'folder and keeps the user files there', () async {
        final custom = Directory('${supportDir.path}/custom')..createSync();
        final part = File('${custom.path}/Other/Old Song.flac.navis-part')
          ..createSync(recursive: true)
          ..writeAsBytesSync(<int>[1]);
        final mine = File('${custom.path}/Artist/Mine.mp3')
          ..createSync(recursive: true)
          ..writeAsBytesSync(<int>[2]);
        final mineLookalike = File('${custom.path}/Artist/notes.navis-partial')
          ..writeAsBytesSync(<int>[3]);
        await enqueueSong();
        final item = (await database.downloadQueueDao.getQueuedItems()).single;
        await database.downloadQueueDao.updateStatus(
          item.id,
          DownloadStatus.downloading,
        );
        // Startup resumes the queue; keep that transfer from finishing.
        answerDownload(fail: true);

        await serviceWith(customFolder: custom.path).start();

        expect(part.readAsBytesSync(), [1]);
        expect(mine.existsSync(), isTrue);
        expect(mineLookalike.existsSync(), isTrue);
      }, skip: sqliteAvailable ? null : 'sqlite3 not available');
    });

    test('removeDownloadedTracks prunes empty artist folders but keeps root folder', () async {
      final customDir = await Directory.systemTemp.createTemp(
        'navis_custom_downloads_',
      );
      addTearDown(() => customDir.delete(recursive: true));

      final artistDir = Directory('${customDir.path}/Slipknot')
        ..createSync(recursive: true);
      final trackFile = File('${artistDir.path}/Duality.mp3')
        ..writeAsBytesSync(<int>[1, 2, 3]);

      final pruningService = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(() => null),
        isConnected: () => false,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => true,
        readCustomDownloadFolderPath: () => customDir.path,
        lrclibClient: LrclibClient(),
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: _OfflineArtworkStore(),
      );
      addTearDown(pruningService.stop);

      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'song-1',
          filePath: trackFile.path,
          fileSize: 3,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );

      await pruningService.removeDownloadedTracks(
        ['song-1'],
        confirmed: {'song-1': trackFile.path},
      );

      expect(trackFile.existsSync(), isFalse);
      expect(artistDir.existsSync(), isFalse);
      expect(customDir.existsSync(), isTrue);
      expect(await database.cacheDao.getCachedTrack('song-1'), isNull);
    }, skip: sqliteAvailable ? null : 'sqlite3 not available');

    test(
      'removeDownloadedTracks removes the row of a local-only song only, and '
      'not one the user liked, rated or played',
      () async {
        final dir = await Directory.systemTemp.createTemp('navis_remove_rows_');
        addTearDown(() => dir.delete(recursive: true));
        final service = DownloadService(
          appSettingsDao: database.appSettingsDao,
          cacheDao: database.cacheDao,
          downloadQueueDao: database.downloadQueueDao,
          libraryDao: database.libraryDao,
          sourceFor: onlySource(() => null),
          isConnected: () => false,
          readWifiOnly: () => false,
          readIsWifi: () => true,
          readCustomDownloadFolderEnabled: () => true,
          readCustomDownloadFolderPath: () => dir.path,
          lrclibClient: LrclibClient(),
          readCoverArtCacheManager: _MockCacheManager.new,
          artworkStore: _OfflineArtworkStore(),
        );
        addTearDown(service.stop);
        await database.customStatement(
          'INSERT INTO server_config (id, name, url, username, api_version) '
          "VALUES (1, 's', 'https://x', 'alice', '1.16.1')",
        );
        final files = <String, File>{};
        for (final id in ['local-only', 'on-server', 'liked', 'played']) {
          files[id] = File('${dir.path}/$id.mp3')..writeAsBytesSync([1, 2, 3]);
          await database
              .into(database.songsTable)
              .insert(
                SongsTableCompanion.insert(
                  serverId: const Value(1),
                  id: id,
                  title: id,
                  serverDeletedAt: Value(
                    id == 'on-server' ? null : DateTime(2026),
                  ),
                  catalogAvailability: Value(
                    id == 'on-server' ? null : 'confirmedMissing',
                  ),
                  starred: Value(id == 'liked' ? DateTime(2026) : null),
                  userRating: Value(id == 'liked' ? 5 : null),
                ),
              );
          await database.cacheDao.upsertCachedTrack(
            CachedTracksTableCompanion.insert(
              songId: id,
              filePath: files[id]!.path,
              fileSize: 3,
              format: 'mp3',
              cacheType: CacheType.permanent,
              downloadStatus: DownloadStatus.complete,
              lastAccessedAt: DateTime.now(),
            ),
          );
        }

        await database.historyDao.addPlayHistory('played');

        await service.removeDownloadedTracks(
          files.keys,
          confirmed: await service.ownDownloads(files.keys),
        );

        expect(files.values.any((file) => file.existsSync()), isFalse);
        expect(await database.cacheDao.getCachedTracks(), isEmpty);
        expect(
          (await database.select(database.songsTable).get()).map((s) => s.id),
          unorderedEquals(['on-server', 'liked', 'played']),
        );
        // What the user chose stays, and the next check can list it.
        expect((await database.libraryDao.getSongById('liked'))?.userRating, 5);
        await database.librarySyncDao.listHiddenChosenSongs(
          serverId: 1,
          owner: 'alice',
          published: true,
          listedByServer: const {},
        );
        expect(
          (await database.select(database.libraryRecoveryReviewTable).get())
              .map((row) => row.oldId),
          ['liked'],
        );
      },
      skip: sqliteAvailable ? null : 'sqlite3 not available',
    );
  });

  test('progress persistence is limited to whole-percent steps', () {
    expect(shouldPersistDownloadProgress(previous: -1, next: 0), isTrue);
    expect(shouldPersistDownloadProgress(previous: 0, next: 0.004), isFalse);
    expect(shouldPersistDownloadProgress(previous: 0, next: 0.01), isTrue);
    expect(shouldPersistDownloadProgress(previous: 0.5, next: 0.509), isFalse);
    expect(shouldPersistDownloadProgress(previous: 0.995, next: 1), isTrue);
  });
}

/// A file on another volume: renaming it fails, and its copy either writes a
/// truncated target before failing or succeeds.
class _CrossVolumeFile extends Fake implements File {
  new(this.inner, {required this.copyFails});
  final File inner;
  final bool copyFails;
  @override
  String get path => inner.path;
  @override
  Directory get parent => inner.parent;
  @override
  Future<bool> exists() async => inner.existsSync();
  @override
  Future<int> length() => inner.length();
  @override
  Future<String> resolveSymbolicLinks() => inner.resolveSymbolicLinks();
  @override
  Future<File> rename(String newPath) =>
      throw FileSystemException('cross-device link', path);
  @override
  Future<File> copy(String newPath) async {
    if (!copyFails) return await inner.copy(newPath);
    File(newPath).writeAsBytesSync(<int>[4]);
    throw FileSystemException('disk full', newPath);
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      inner.delete(recursive: recursive);
}
