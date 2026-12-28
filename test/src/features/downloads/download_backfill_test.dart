import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:fake_async/fake_async.dart';
import 'package:path/path.dart' as p;
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/request_limiter.dart';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/deezer_api_client.dart';
import 'package:navis/src/api/lrclib_client.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/daos/cache_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';
import 'package:navis/src/features/downloads/domain/backfill_progress.dart';
import 'package:navis/src/features/downloads/domain/download_metadata_gaps.dart';
import 'package:navis/src/features/player/data/lyrics_resolver.dart';

import '../../../helpers/test_database.dart';
import '../../../helpers/only_source.dart';

class _Api extends Mock implements SubsonicApiClient;

class _Cache extends Mock implements BaseCacheManager;

class _Deezer extends Mock implements DeezerApiClient;

class _External extends LrclibClient {
  int calls = 0;
  final backgroundCalls = <bool>[];
  final titles = <String>[];
  final tokens = <CancelToken?>[];
  bool limited = false;
  bool failSearch = false;
  List<LrclibLyrics> results = [];
  @override
  bool get isRateLimited => limited;
  @override
  Future<List<LrclibLyrics>> searchLyrics({
    required String artist,
    required String title,
    bool background = false,
    CancelToken? cancelToken,
  }) async {
    calls++;
    titles.add(title);
    backgroundCalls.add(background);
    tokens.add(cancelToken);
    if (failSearch) throw StateError('transport failure');
    return results;
  }

  @override
  Future<LrclibLyrics?> getLyrics({
    required String artist,
    required String title,
    String? album,
    int? duration,
    bool background = false,
    CancelToken? cancelToken,
  }) async => null;
}

class _HookedCacheDao extends CacheDao {
  new(super.db);
  void Function()? onMetadata;
  void Function()? onPermanentIds;

  @override
  Future<List<DownloadMetadataGap>> getPermanentDownloadMetadata() async {
    final result = await super.getPermanentDownloadMetadata();
    onMetadata?.call();
    return result;
  }

  @override
  Future<Set<String>> getPermanentlyCachedSongIds() async {
    final result = await super.getPermanentlyCachedSongIds();
    onPermanentIds?.call();
    return result;
  }
}

class _Artwork extends PermanentArtworkStore {
  new(Future<Directory> Function() read)
    : super(readApplicationSupportDirectory: read);
  int calls = 0;
  int prunes = 0;
  void Function(String? id)? onEnsure;
  void Function()? onVerify;
  @override
  Future<bool> verifyPresent(String id) {
    onVerify?.call();
    return super.verifyPresent(id);
  }

  final requested = <String?>[];
  final fileChecks = <String?>[];
  @override
  Future<void> prune(Iterable<String> keepCoverArtIds) {
    prunes++;
    return super.prune(keepCoverArtIds);
  }

  @override
  Future<File?> fileFor(String? id) {
    fileChecks.add(id);
    return super.fileFor(id);
  }

  ArtworkEnsureResult result = ArtworkEnsureResult.serverMissing;
  @override
  Future<ArtworkEnsureResult> ensureWithResult(
    String? id,
    SubsonicApiClient source,
  ) async {
    calls++;
    requested.add(id);
    onEnsure?.call(id);
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NavisDatabase db;
  late Directory dir;
  late _Api api;
  late _External external;
  late _Artwork artwork;
  late _Deezer deezer;
  late Dio imageDio;
  late DownloadService service;
  var wifiOnly = false;
  var online = true;
  var signedOut = false;
  var allowed = true;
  var lyricsAllowed = true;
  final bytes = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1];
  var imageCalls = 0;
  var uriAllowed = true;
  final matches = <DeezerTrack>[];

  DownloadService makeService({
    LrclibClient? client,
    PermanentArtworkStore? store,
    SourceFor? sourceFor,
    CacheDao? cacheDao,
  }) => DownloadService(
    appSettingsDao: db.appSettingsDao,
    cacheDao: cacheDao ?? db.cacheDao,
    downloadQueueDao: db.downloadQueueDao,
    libraryDao: db.libraryDao,
    sourceFor: sourceFor ?? onlySource(() => signedOut ? null : api),
    isConnected: () => !signedOut,
    readWifiOnly: () => wifiOnly,
    readIsWifi: () => false,
    readIsOnline: () => online,
    readCustomDownloadFolderEnabled: () => false,
    readCustomDownloadFolderPath: () => null,
    lrclibClient: client ?? external,
    readLyricsAllowed: () => lyricsAllowed,
    readCoverArtCacheManager: _Cache.new,
    artworkStore: store ?? artwork,
    readApplicationSupportDirectory: () async => dir,
    readDeezerArtworkAllowed: () => allowed,
    deezerClient: deezer,
    deezerDio: imageDio,
    allowsArtworkUri: (_) => uriAllowed,
  );

  setUp(() async {
    db = createTestDatabase();
    await db.libraryDao.upsertAlbums([
      AlbumsTableCompanion.insert(id: 'album', name: 'Album'),
    ]);
    dir = await Directory.systemTemp.createTemp('navis-backfill39-');
    api = _Api();
    external = _External();
    artwork = _Artwork(() async => dir);
    deezer = _Deezer();
    wifiOnly = false;
    online = true;
    signedOut = false;
    allowed = true;
    uriAllowed = true;
    imageCalls = 0;
    matches.clear();
    when(() => api.getLyricsBySongId(any()))
        .thenAnswer((_) async => const LyricsList(value: 'server words'));
    when(() => deezer.searchTracks(any())).thenAnswer((_) async => matches);
    imageDio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) {
            imageCalls++;
            h.resolve(
              Response<List<int>>(
                requestOptions: o,
                data: bytes,
                statusCode: 200,
              ),
            );
          },
        ),
      );
    lyricsAllowed = true;
    service = makeService();
  });
  tearDown(() async {
    await service.dispose();
    imageDio.close();
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> seed(
    String id, {
    CacheType type = CacheType.permanent,
    String? cover = 'cover',
    String title = 'Track',
  }) async {
    await db.libraryDao.upsertSongs([
      SongsTableCompanion.insert(
        id: id,
        title: title,
        artistName: const Value('Artist'),
        albumName: const Value('Album'),
        albumId: const Value('album'),
        duration: const Value(200),
        coverArt: Value(cover),
      ),
    ]);
    await db.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: id,
        filePath: p.join(dir.path, '$id.mp3'),
        fileSize: 1,
        format: 'mp3',
        cacheType: type,
        downloadStatus: DownloadStatus.complete,
        lastAccessedAt: DateTime.now(),
      ),
    );
  }

  DeezerTrack match(int id, {String album = 'Album', String title = 'Track'}) =>
      DeezerTrack(
        id: id,
        title: title,
        artist: const DeezerArtist(id: 1, name: 'Artist'),
        durationSeconds: 200,
        album: DeezerAlbum(
          id: id,
          title: album,
          coverXl: 'https://cdn.dzcdn.net/cover.png',
        ),
      );

  test(
    'UI providers expose gaps and seeded progress without a server request',
    () async {
      await seed('song');
      final container = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(db),
          permanentArtworkStoreProvider.overrideWithValue(artwork),
          downloadServiceProvider.overrideWithValue(service),
        ],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(
        downloadBackfillProgressProvider,
        (_, _) {},
      );
      addTearDown(subscription.close);
      final gaps = await container.read(downloadMetadataGapsProvider.future);
      expect(gaps.songsMissingLyrics, hasLength(1));
      expect(gaps.albumsMissingArtwork, hasLength(1));
      expect(
        (await container.read(downloadBackfillProgressProvider.future)).phase,
        BackfillPhase.idle,
      );
      expect(external.calls, 0);
    },
  );
  test(
    'manual run shares a run, ignores upgrade backoff, emits counts',
    () async {
      await seed('song');
      await db.libraryDao.upsertExternalLyricsCache(
        songId: 'song',
        source: 'serverPlain',
        plainLyrics: 'retained',
        failureCount: 1,
        lastFailedAt: DateTime.now(),
      );
      final progress = <BackfillProgress>[];
      final subscription = service.backfillProgress.listen(progress.add);
      final first = service.runBackfillNow();
      await Future.wait([first, service.runBackfillNow()]);
      expect(external.calls, 1);
      expect(external.backgroundCalls, [true]);
      expect(external.tokens.single, isNotNull);
      expect(service.currentBackfillProgress.phase, BackfillPhase.idle);
      expect(service.currentBackfillProgress.lastResult.lyricsResolved, 1);
      expect(
        progress.any(
          (p) => p.phase == BackfillPhase.lyrics && p.done == 1 && p.total == 1,
        ),
        isTrue,
      );
      final cached = (await db.libraryDao.getExternalLyricsCache('song'))!;
      expect(cached.failureCount, 2);
      expect(
        lyricsResolutionFromExternalCache(cached)!.lyrics.value,
        'server words',
      );
      await subscription.cancel();
      await service.processQueuedDownloads();
      await service.stopAndWait();
      expect(external.tokens.single!.isCancelled, isTrue);
      expect(external.calls, 1);
    },
  );
  test('background backfill resolves lyrics without start(), honours the miss '
      'backoff, and ends after stopAndWait', () async {
    await seed('song');
    await seed('backoff');
    await db.libraryDao.upsertExternalLyricsCache(
      songId: 'backoff',
      source: 'serverPlain',
      plainLyrics: 'retained',
      failureCount: 1,
      lastFailedAt: DateTime.now(),
    );
    await service.runBackgroundBackfill();
    // Only the song outside the miss backoff is looked up.
    expect(external.calls, 1);
    expect(external.titles, ['Track']);
    expect(service.currentBackfillProgress.lastResult.lyricsResolved, 1);
    await service.stopAndWait();
    final calls = external.calls;
    await service.runBackgroundBackfill();
    expect(external.calls, calls);
  });
  test(
    'artwork backfill prunes nothing while the backfill is not ready',
    () async {
      await seed('song');
      online = false;
      await service.runBackfillNow();
      expect(artwork.prunes, 0);
    },
  );
  for (final block in ['offline', 'wifi', 'stop']) {
    test('automatic lyrics retry visited failures after $block', () async {
      await seed('one');
      await seed('two');
      when(() => api.getLyricsBySongId(any())).thenThrow(StateError('offline'));
      // Transport failures must remain eligible, unlike confirmed empty lookups.
      final checked = service.backfillProgress.firstWhere(
        (p) => p.phase == BackfillPhase.lyrics && p.done == 1,
      );
      await service.processQueuedDownloads();
      await checked;
      if (block == 'offline') online = false;
      if (block == 'wifi') wifiOnly = true;
      if (block == 'stop') {
        await service.stopAndWait();
      } else {
        await service.backfillProgress.firstWhere(
          (p) => p.phase == BackfillPhase.idle,
        );
      }
      verify(() => api.getLyricsBySongId(any())).called(1);
      online = true;
      wifiOnly = false;
      final idle = service.backfillProgress.firstWhere(
        (p) => p.phase == BackfillPhase.idle && p.total == 1,
      );
      if (block == 'stop') {
        // Keep recovery from treating the fixture's audio as a missing file.
        for (final id in ['one', 'two']) {
          final file = File(p.join(dir.path, '$id.mp3'));
          await file.writeAsBytes([1]);
          await db.cacheDao.upsertCachedTrack(
            CachedTracksTableCompanion.insert(
              songId: id,
              filePath: file.path,
              fileSize: 1,
              format: 'mp3',
              cacheType: CacheType.permanent,
              downloadStatus: DownloadStatus.complete,
              lastAccessedAt: DateTime.now(),
            ),
          );
        }
        await service.start();
      } else {
        await service.processQueuedDownloads();
      }
      await idle;
      verify(() => api.getLyricsBySongId(any())).called(2);
    });
  }

  for (final force in [false, true]) {
    test(
      'instrumental skips backfill and automatic remaining count: force=$force',
      () async {
        await seed('instrumental');
        await db.libraryDao.upsertExternalLyricsCache(
          songId: 'instrumental',
          source: 'lrclibPlain',
          instrumental: true,
        );
        await artwork.storeBytes('cover', bytes);
        final phases = <BackfillPhase>[];
        final sub = service.backfillProgress.listen((p) => phases.add(p.phase));
        if (force) {
          await service.runBackfillNow();
        } else {
          await service.processQueuedDownloads();
        }
        await service.stopAndWait();
        await sub.cancel();
        if (!force) {
          expect(phases, everyElement(BackfillPhase.idle));
        }
        expect(external.calls, 0);
        verifyNever(() => api.getLyricsBySongId(any()));
        final gaps = await DownloadMetadataGaps.load(db.cacheDao, artwork);
        expect(gaps.songsMissingLyrics, isEmpty);
        expect(gaps.totalSongs, 1);
      },
    );
  }
  test(
    'backfill caches instrumental success without recording a miss',
    () async {
      await seed('instrumental');
      when(() => api.getLyricsBySongId(any()))
          .thenAnswer((_) async => const LyricsList());
      when(
        () => api.getLyrics(
          artist: any(named: 'artist'),
          title: any(named: 'title'),
        ),
      ).thenAnswer((_) async => const LyricsList());
      external.results = [
        const LrclibLyrics(
          artistName: 'Artist',
          trackName: 'Track',
          albumName: 'Album',
          duration: 200,
          instrumental: true,
        ),
      ];
      await service.runBackfillNow();
      final cache = (await db.libraryDao.getExternalLyricsCache(
        'instrumental',
      ))!;
      expect(cache.instrumental, isTrue);
      expect(cache.failureCount, 0);
      expect(cache.lastFailedAt, isNull);
      await service.runBackfillNow();
      expect(external.calls, 1);
    },
  );

  test('plain-only instrumental is never retried by forced backfill', () async {
    await seed('instrumental');
    await db.libraryDao.upsertExternalLyricsCache(
      songId: 'instrumental',
      source: 'serverPlain',
      plainLyrics: 'plain words',
    );
    external.results = [
      const LrclibLyrics(
        artistName: 'Artist',
        trackName: 'Track',
        albumName: 'Album',
        duration: 200,
        instrumental: true,
      ),
    ];
    await service.runBackfillNow();
    final cache = (await db.libraryDao.getExternalLyricsCache('instrumental'))!;
    expect(cache.instrumental, isTrue);
    expect(cache.plainLyrics, isNotEmpty);
    clearInteractions(api);
    await service.runBackfillNow();
    expect(external.calls, 1);
    verifyNever(() => api.getLyricsBySongId(any()));
  });

  test(
    'automatic trigger reopens completed gates once when metadata is missing',
    () async {
      await seed('one');
      await service.runBackfillNow();
      await seed('two');
      final started = service.backfillProgress.firstWhere(
        (p) => p.phase == BackfillPhase.lyrics,
      );
      await Future.wait([
        service.processQueuedDownloads(),
        service.processQueuedDownloads(),
      ]);
      // Bound the wait so a missing trigger fails instead of hanging the suite.
      await started.timeout(const Duration(seconds: 2));
      await service.backfillProgress.firstWhere(
        (p) => p.phase == BackfillPhase.idle,
      );
      expect(external.calls, 2);
      expect(artwork.calls, 2);
    },
  );

  test(
    'a stalled cover times out so stopAndWait drains without a second request',
    () async {
      final previousHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousHttp);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <Uri>[];
      final firstRequest = Completer<void>();
      final subscription = server.listen((request) {
        requests.add(request.uri);
        if (!firstRequest.isCompleted) firstRequest.complete();
        // Accept the request and never respond.
      });
      addTearDown(() async {
        await subscription.cancel();
        await server.close(force: true);
      });
      Uri stalledUrl(String id) => Uri.parse(
        'http://127.0.0.1:${server.port}/rest/getCoverArt.view?id=$id',
      );
      when(
        () => api.getCoverArtUrl(
          id: 'cover-a',
          size: any(named: 'size'),
        ),
      ).thenAnswer((_) => stalledUrl('cover-a'));
      when(
        () => api.getCoverArtUrl(
          id: 'cover-b',
          size: any(named: 'size'),
        ),
      ).thenAnswer((_) => stalledUrl('cover-b'));
      await service.dispose();
      final stalled = PermanentArtworkStore(
        readApplicationSupportDirectory: () async => dir,
        connectTimeout: const Duration(milliseconds: 300),
        receiveTimeout: const Duration(milliseconds: 300),
      );
      addTearDown(() => stalled.dio.close(force: true));
      service = makeService(store: stalled);
      await seed('one', cover: 'cover-a');
      await seed('two', cover: 'cover-b');
      final run = service.runBackgroundBackfill();
      await firstRequest.future.timeout(const Duration(seconds: 5));
      expect(requests, hasLength(1));
      await service.stopAndWait().timeout(const Duration(seconds: 5));
      await run;
      expect(requests, hasLength(1));
    },
  );

  test(
    'automatic trigger does not start a pass when metadata is complete',
    () async {
      await seed('one');
      await db.libraryDao.upsertExternalLyricsCache(
        songId: 'one',
        source: 'server',
        syncedLyrics: '[00:01.00]words',
      );
      await artwork.storeBytes('cover', bytes);
      final phases = <BackfillPhase>[];
      final sub = service.backfillProgress.listen((p) => phases.add(p.phase));
      await service.processQueuedDownloads();
      await service.stopAndWait();
      await sub.cancel();
      expect(phases, everyElement(BackfillPhase.idle));
      verifyNever(() => api.getLyricsBySongId(any()));
      expect(external.calls, 0);
      expect(artwork.calls, 0);
    },
  );

  test(
    'repeat complete triggers reuse verified covers and prune invalidates them',
    () async {
      await seed('one');
      await db.libraryDao.upsertExternalLyricsCache(
        songId: 'one',
        source: 'server',
        syncedLyrics: '[00:01.00]words',
      );
      await artwork.storeBytes('cover', bytes);
      artwork.fileChecks.clear();
      Future<void> trigger() async {
        final idle = service.backfillProgress
            .skip(1)
            .firstWhere((p) => p.phase == BackfillPhase.idle);
        await service.processQueuedDownloads();
        await idle.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(Duration.zero);
      }

      await trigger();
      expect(artwork.fileChecks, ['cover']);
      artwork.fileChecks.clear();
      await trigger();
      expect(artwork.fileChecks, isEmpty);
      await service.removeDownloadedTracks([
        'one',
      ], confirmed: await service.ownDownloads(['one']));
      await seed('one');
      await trigger();
      await service.stopAndWait();
      expect(artwork.fileChecks, contains('cover'));
      expect(artwork.calls, 1);
    },
  );

  for (final plain in [true, false]) {
    test(
      'automatic trigger starts no pass for recent lyrics misses: plain=$plain',
      () async {
        await seed('one', cover: null);
        await db.libraryDao.upsertExternalLyricsCache(
          songId: 'one',
          source: plain ? 'serverPlain' : 'miss',
          plainLyrics: plain ? 'words' : null,
          failureCount: 1,
          lastFailedAt: DateTime.now(),
        );
        final phases = <BackfillPhase>[];
        final sub = service.backfillProgress.listen((p) => phases.add(p.phase));
        await service.processQueuedDownloads();
        await service.stopAndWait();
        await sub.cancel();
        expect(phases, everyElement(BackfillPhase.idle));
        expect(external.calls, 0);
      },
    );
  }

  Future<void> triggerAutomaticBackfill() async {
    final idle = service.backfillProgress
        .skip(1)
        .firstWhere((p) => p.phase == BackfillPhase.idle);
    await service.processQueuedDownloads();
    await idle.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(Duration.zero);
  }

  Future<int> plainTriggers(int times) async {
    final progress = <BackfillProgress>[];
    final sub = service.backfillProgress.listen(progress.add);
    for (var i = 0; i < times; i++) {
      await service.processQueuedDownloads();
      await Future<void>.delayed(const Duration(milliseconds: 800));
    }
    await sub.cancel();
    return progress
        .where(
          (p) => p.phase == BackfillPhase.lyrics && p.total == 1 && p.done == 1,
        )
        .length;
  }

  test('progress total counts only songs the lyrics pass works on', () async {
    await seed('synced1');
    await seed('synced2');
    await seed('missing');
    for (final id in ['synced1', 'synced2']) {
      await db.libraryDao.upsertExternalLyricsCache(
        songId: id,
        source: 'serverSynced',
        syncedLyrics: '[00:01.00]hi',
      );
    }
    final totals = <int>[];
    final sub = service.backfillProgress
        .where((p) => p.phase == BackfillPhase.lyrics)
        .listen((p) => totals.add(p.total));
    await service.runBackfillNow();
    await sub.cancel();
    verify(() => api.getLyricsBySongId('missing')).called(1);
    verifyNever(() => api.getLyricsBySongId('synced1'));
    verifyNever(() => api.getLyricsBySongId('synced2'));
    expect(totals.reduce((a, b) => a > b ? a : b), 1);
  });

  test('LRCLIB off: cached server plain lyrics are checked once', () async {
    lyricsAllowed = false;
    await seed('plain');
    await db.libraryDao.upsertExternalLyricsCache(
      songId: 'plain',
      source: 'serverPlain',
      plainLyrics: 'words',
    );
    expect(await plainTriggers(3), 1);
    final row = (await db.libraryDao.getExternalLyricsCache('plain'))!;
    expect(row.failureCount, greaterThan(0));
    expect(row.plainLyrics, 'words');
    expect(service.currentBackfillProgress.lastResult.lyricsResolved, 0);
  });

  test('LRCLIB off: cached LRCLIB plain lyrics hit the server once', () async {
    lyricsAllowed = false;
    await seed('plain');
    await db.libraryDao.upsertExternalLyricsCache(
      songId: 'plain',
      source: 'lrclibPlain',
      plainLyrics: 'words',
    );
    await plainTriggers(3);
    verify(() => api.getLyricsBySongId('plain')).called(1);
  });

  test(
    'song without artist metadata and plain lyrics is checked once',
    () async {
      await db.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: 'plain',
          title: 'Track',
          albumId: const Value('album'),
        ),
      ]);
      await db.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: 'plain',
          filePath: p.join(dir.path, 'plain.mp3'),
          fileSize: 1,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );
      await db.libraryDao.upsertExternalLyricsCache(
        songId: 'plain',
        source: 'serverPlain',
        plainLyrics: 'words',
      );
      expect(await plainTriggers(3), 1);
      expect(external.calls, 0);
    },
  );

  test(
    'LRCLIB re-enable clears plain-only backoff so it can upgrade',
    () async {
      await seed('plain', cover: null);
      await db.libraryDao.upsertExternalLyricsCache(
        songId: 'plain',
        source: 'serverPlain',
        plainLyrics: 'words',
        failureCount: 1,
        lastFailedAt: DateTime.now(),
      );
      lyricsAllowed = false;
      await service.processQueuedDownloads();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(external.calls, 0);
      lyricsAllowed = true;
      await triggerAutomaticBackfill();
      expect(external.calls, 1);
    },
  );

  void failServer() {
    when(() => api.getLyricsBySongId(any()))
        .thenThrow(const SubsonicConnectionException('offline'));
    when(
      () => api.getLyrics(
        artist: any(named: 'artist'),
        title: any(named: 'title'),
      ),
    ).thenThrow(const SubsonicConnectionException('offline'));
  }

  for (final cachedPlain in [false, true]) {
    test(
      'LRCLIB off: server transport failure sets no backoff: cachedPlain=$cachedPlain',
      () async {
        lyricsAllowed = false;
        await seed('plain', cover: null);
        if (cachedPlain) {
          await db.libraryDao.upsertExternalLyricsCache(
            songId: 'plain',
            source: 'lrclibPlain',
            plainLyrics: 'words',
          );
        }
        failServer();
        await service.runBackfillNow();
        final row = await db.libraryDao.getExternalLyricsCache('plain');
        expect(row?.failureCount ?? 0, 0);
        expect(row?.lastFailedAt, isNull);
      },
    );
  }

  test('LRCLIB off: successful server plain result gets the backoff', () async {
    lyricsAllowed = false;
    await seed('plain', cover: null);
    await service.runBackfillNow();
    final row = (await db.libraryDao.getExternalLyricsCache('plain'))!;
    expect(row.failureCount, 1);
    expect(row.plainLyrics, 'server words');
  });

  test(
    'LRCLIB off: a cooldown does not suppress the plain-only backoff',
    () async {
      lyricsAllowed = false;
      external.limited = true;
      await seed('plain', cover: null);
      await db.libraryDao.upsertExternalLyricsCache(
        songId: 'plain',
        source: 'serverPlain',
        plainLyrics: 'words',
      );
      await service.runBackfillNow();
      final row = (await db.libraryDao.getExternalLyricsCache('plain'))!;
      expect(row.failureCount, 1);
    },
  );

  test('LRCLIB re-enable retries server-only misses without force', () async {
    await seed('song', cover: null);
    lyricsAllowed = false;
    when(() => api.getLyricsBySongId(any()))
        .thenAnswer((_) async => const LyricsList());

    when(
      () => api.getLyrics(
        artist: any(named: 'artist'),
        title: any(named: 'title'),
      ),
    ).thenAnswer((_) async => const LyricsList());

    await triggerAutomaticBackfill();
    final miss = (await db.libraryDao.getExternalLyricsCache('song'))!;
    expect(miss.failureCount, 1);
    expect(miss.lastFailedAt, isNotNull);
    expect(external.calls, 0);
    verify(() => api.getLyricsBySongId('song')).called(1);
    final gaps = await DownloadMetadataGaps.load(db.cacheDao, artwork);
    expect(gaps.songsMissingLyrics.map((song) => song.songId), ['song']);

    await triggerAutomaticBackfill();
    expect(await db.libraryDao.getExternalLyricsCache('song'), miss);
    verifyNever(() => api.getLyricsBySongId(any()));

    lyricsAllowed = true;
    await triggerAutomaticBackfill();
    expect(external.calls, 1);
    verify(() => api.getLyricsBySongId('song')).called(1);
    final retried = (await db.libraryDao.getExternalLyricsCache('song'))!;
    expect(retried.failureCount, 1);
    expect(retried.lastFailedAt, isNotNull);

    await triggerAutomaticBackfill();
    expect(external.calls, 1);
    expect(await db.libraryDao.getExternalLyricsCache('song'), retried);
    verifyNever(() => api.getLyricsBySongId(any()));
  });

  for (final manual in [false, true]) {
    test('LRCLIB re-enable drains an active pass: manual=$manual', () async {
      await seed('song', cover: null);
      lyricsAllowed = false;
      if (manual) {
        await db.libraryDao.upsertExternalLyricsCache(
          songId: 'song',
          source: 'miss',
          failureCount: 1,
          lastFailedAt: DateTime.now(),
        );
        await triggerAutomaticBackfill();
      }
      final requested = Completer<void>();
      final response = Completer<LyricsList>();
      when(() => api.getLyricsBySongId(any())).thenAnswer((_) {
        if (!requested.isCompleted) {
          requested.complete();
          return response.future;
        }
        return Future.value(const LyricsList());
      });
      when(
        () => api.getLyrics(
          artist: any(named: 'artist'),
          title: any(named: 'title'),
        ),
      ).thenAnswer((_) async => const LyricsList());
      final active = manual
          ? service.runBackfillNow()
          : service.processQueuedDownloads();
      await requested.future.timeout(const Duration(seconds: 2));
      lyricsAllowed = true;
      await service.processQueuedDownloads();
      final retried = service.backfillProgress.firstWhere(
        (p) => p.phase == BackfillPhase.idle && external.calls == 1,
      );
      response.complete(const LyricsList());
      await active;
      await retried.timeout(const Duration(seconds: 2));
      await service.stopAndWait();
      expect(external.calls, 1);
      verify(() => api.getLyricsBySongId('song')).called(2);
    });
  }

  test('initial enabled permission preserves recent miss backoff', () async {
    await seed('song', cover: null);
    await File(p.join(dir.path, 'song.mp3')).writeAsBytes([1]);
    await db.libraryDao.upsertExternalLyricsCache(
      songId: 'song',
      source: 'miss',
      failureCount: 3,
      lastFailedAt: DateTime.now(),
    );
    final miss = await db.libraryDao.getExternalLyricsCache('song');
    await service.start();
    await service.stopAndWait();
    expect(await db.libraryDao.getExternalLyricsCache('song'), miss);
    expect(external.calls, 0);
    verifyNever(() => api.getLyricsBySongId(any()));
  });

  test('LRCLIB re-enable clears misses even while offline', () async {
    await seed('song', cover: null);
    lyricsAllowed = false;
    await db.libraryDao.upsertExternalLyricsCache(
      songId: 'song',
      source: 'miss',
      failureCount: 2,
      lastFailedAt: DateTime.now(),
    );
    await triggerAutomaticBackfill();
    online = false;
    lyricsAllowed = true;
    await service.processQueuedDownloads();
    await service.stopAndWait();
    final cache = (await db.libraryDao.getExternalLyricsCache('song'))!;
    expect(cache.failureCount, 0);
    expect(cache.lastFailedAt, isNull);
    expect(external.calls, 0);
    verifyNever(() => api.getLyricsBySongId(any()));
  });

  test(
    'offline interrupted two-song pass retries LRCLIB for both songs',
    () async {
      await seed('one', cover: null, title: 'One');
      await seed('two', cover: null, title: 'Two');
      external.failSearch = true;
      final checked = service.backfillProgress.firstWhere(
        (p) => p.phase == BackfillPhase.lyrics && p.done == 1,
      );
      await service.processQueuedDownloads();
      await checked.timeout(const Duration(seconds: 2));
      online = false;
      await service.backfillProgress.firstWhere(
        (p) => p.phase == BackfillPhase.idle,
      );
      expect(external.calls, 1);
      online = true;
      final finished = service.backfillProgress.firstWhere(
        (p) => p.phase == BackfillPhase.lyrics && p.done == 2,
      );
      await service.processQueuedDownloads();
      await finished.timeout(const Duration(seconds: 2));
      await service.stopAndWait();
      expect(external.calls, 3);
      expect(external.titles, ['One', 'One', 'Two']);
      verify(() => api.getLyricsBySongId('one')).called(2);
      verify(() => api.getLyricsBySongId('two')).called(1);
    },
  );

  test('automatic pass skips a recent plain failed upgrade', () async {
    await seed('song');
    await db.libraryDao.upsertExternalLyricsCache(
      songId: 'song',
      source: 'serverPlain',
      plainLyrics: 'retained',
      failureCount: 1,
      lastFailedAt: DateTime.now(),
    );
    await service.processQueuedDownloads();
    await service.stopAndWait();
    expect(external.calls, 0);
    expect(
      lyricsResolutionFromExternalCache(
        (await db.libraryDao.getExternalLyricsCache('song'))!,
      )!.lyrics.value,
      'retained',
    );
  });
  test('manual run repeats a completed automatic pass', () async {
    await seed('song');
    await service.processQueuedDownloads();
    for (
      var i = 0;
      i < 100 && service.currentBackfillProgress.phase != BackfillPhase.idle;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await service.runBackfillNow();
    expect(external.calls, 2);
  });
  test(
    'Wi-Fi-only and offline report blocked reasons without requests',
    () async {
      await seed('song');
      wifiOnly = true;
      await service.runBackfillNow();
      expect(
        service.currentBackfillProgress.blockedReason,
        BackfillBlockedReason.wifiOnly,
      );
      online = false;
      await service.runBackfillNow();
      expect(
        service.currentBackfillProgress.blockedReason,
        BackfillBlockedReason.offline,
      );
      expect(external.calls, 0);
      expect(artwork.calls, 0);
    },
  );
  test(
    'signed-out manual work is blocked while gaps remain readable',
    () async {
      await seed('song');
      signedOut = true;
      await service.runBackfillNow();
      expect(
        service.currentBackfillProgress.blockedReason,
        BackfillBlockedReason.offline,
      );
      expect(
        (await DownloadMetadataGaps.load(db.cacheDao, artwork)).totalSongs,
        1,
      );
      expect(external.calls, 0);
    },
  );

  test('a download removed during the playback hold is skipped', () async {
    await seed('song');
    service.yieldToPlayback(loading: true, songId: 'playing');
    final started = service.backfillProgress.firstWhere(
      (p) => p.phase == BackfillPhase.lyrics && p.total == 1,
    );
    final run = service.runBackfillNow();
    await started;
    await db.cacheDao.removeCachedTrack('song');
    service.yieldToPlayback(loading: false);
    await run;
    expect(external.calls, 0);
    expect(artwork.calls, 0);
  });

  test(
    'integration disabled during search prevents the image request',
    () async {
      await seed('song');
      matches.add(match(1));
      when(() => deezer.searchTracks(any())).thenAnswer((_) async {
        allowed = false;
        return matches;
      });
      await service.runBackfillNow();
      expect(imageCalls, 0);
    },
  );

  for (final stop in [
    'resume',
    'trigger',
    'manual',
    'dispose',
    'integration',
    'wifi',
    'offline',
  ]) {
    test('429 pauses only lyrics and $stop handles the resume timer', () async {
      await seed('one');
      await seed('two');
      await seed('three');
      await service.dispose();
      final clock = FakeAsync();
      final now = clock.getClock(DateTime.utc(2026, 10, 18)).now;
      var calls = 0;
      final dio = Dio();
      addTearDown(dio.close);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) {
            calls++;
            h.resolve(
              Response<dynamic>(
                requestOptions: o,
                statusCode: calls == 2 ? 429 : 200,
                headers: Headers.fromMap({
                  'retry-after': ['2'],
                }),
                data: [
                  <String, dynamic>{
                    'artistName': 'Artist',
                    'trackName': 'Track',
                    'albumName': 'Album',
                    'duration': 200,
                    'syncedLyrics': calls == 2 ? null : '[00:01.00]words',
                    'instrumental': calls == 2,
                  },
                ],
              ),
            );
          },
        ),
      );
      final client = LrclibClient(
        dio: dio,
        now: now,
        limiter: RequestLimiter(
          maxPerWindow: 2,
          maxBackgroundPerWindow: 1,
          maxInFlight: 2,
          elapsed: () => clock.elapsed,
        ),
      );
      service = makeService(client: client);
      artwork.result = ArtworkEnsureResult.stored;
      final snapshots = <BackfillProgress>[];
      final subscription = service.backfillProgress.listen(snapshots.add);
      addTearDown(subscription.cancel);
      var finished = false;
      clock.run((_) {
        unawaited(
          service.runBackfillNow().then((_) {
            finished = true;
          }),
        );
      });
      Future<void> drain() async {
        for (var i = 0; i < 30; i++) {
          clock.flushMicrotasks();
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
      }

      for (var i = 0; i < 20 && !finished; i++) {
        await drain();
        clock.elapse(const Duration(milliseconds: 100));
      }
      await drain();
      expect(finished, isTrue);
      expect(calls, 2);
      expect(artwork.calls, 1);
      expect(service.currentBackfillProgress.lastResult.artworkStored, 1);
      expect(
        service.currentBackfillProgress.blockedReason,
        BackfillBlockedReason.rateLimited,
      );
      // The rate-limited track is eligible again, including its server plain row.
      final rows = await db.cacheDao.getPermanentDownloadMetadata();
      for (final row in rows) {
        final cache = await db.libraryDao.getExternalLyricsCache(row.songId);
        expect(cache?.failureCount ?? 0, 0);
        expect(cache?.instrumental ?? false, isFalse);
      }
      expect(service.currentBackfillProgress.resumeAt, client.retryAt);
      expect(
        snapshots.any(
          (p) =>
              p.phase == BackfillPhase.lyrics &&
              p.blockedReason == BackfillBlockedReason.rateLimited &&
              p.resumeAt == client.retryAt,
        ),
        isTrue,
      );
      expect(clock.nonPeriodicTimerCount, 1);
      if (stop == 'dispose') {
        await service.dispose();
      } else if (stop != 'resume' && stop != 'trigger' && stop != 'manual') {
        if (stop == 'integration') lyricsAllowed = false;
        if (stop == 'wifi') wifiOnly = true;
        if (stop == 'offline') online = false;
        unawaited(clock.run((_) => service.processQueuedDownloads()));
        for (var i = 0; i < 10; i++) {
          await drain();
          clock.elapse(const Duration(milliseconds: 100));
        }
        await drain();
      }
      if (stop == 'resume' || stop == 'trigger' || stop == 'manual') {
        // A pending recent miss must still receive the manual forced upgrade.
        for (final row in rows) {
          if (await db.libraryDao.getExternalLyricsCache(row.songId) == null) {
            await db.libraryDao.upsertExternalLyricsCache(
              songId: row.songId,
              source: 'serverPlain',
              plainLyrics: 'retained',
              failureCount: 2,
              lastFailedAt: DateTime.now(),
            );
          }
        }
        if (stop == 'trigger') {
          final deadline = client.retryAt;
          final before = snapshots.length;
          unawaited(clock.run((_) => service.processQueuedDownloads()));
          await drain();
          expect(client.retryAt, deadline);
          expect(calls, 2);
          expect(
            snapshots.skip(before).map((p) => p.phase),
            everyElement(BackfillPhase.idle),
          );
          expect(clock.nonPeriodicTimerCount, 1);
        }
        if (stop == 'manual') {
          var manualFinished = false;
          unawaited(
            clock.run(
              (_) => service.runBackfillNow().then((_) {
                manualFinished = true;
              }),
            ),
          );
          for (var i = 0; i < 5; i++) {
            await drain();
            clock.elapse(const Duration(milliseconds: 100));
          }
          expect(manualFinished, isTrue);
          expect(
            snapshots.where(
              (p) =>
                  p.resumeAt == null &&
                  p.blockedReason == BackfillBlockedReason.none &&
                  p.lastResult.artworkStored == 1,
            ),
            isEmpty,
            reason: 'cooldown must stay visible throughout the new pass',
          );
          expect(calls, 2);
          expect(
            service.currentBackfillProgress.blockedReason,
            BackfillBlockedReason.rateLimited,
          );
          expect(service.currentBackfillProgress.resumeAt, client.retryAt);
        }
        clock.elapse(const Duration(seconds: 2));
        for (var i = 0; i < 40; i++) {
          await drain();
          clock.elapse(const Duration(milliseconds: 100));
        }
        expect(calls, 4);
        for (final row in rows) {
          expect(
            (await db.libraryDao.getExternalLyricsCache(row.songId))
                ?.syncedLyrics,
            isNotEmpty,
          );
        }
        expect(
          service.currentBackfillProgress.blockedReason,
          BackfillBlockedReason.none,
        );
      } else {
        expect(clock.nonPeriodicTimerCount, 0);
        if (stop == 'wifi' || stop == 'offline') {
          expect(
            service.currentBackfillProgress.blockedReason,
            stop == 'wifi'
                ? BackfillBlockedReason.wifiOnly
                : BackfillBlockedReason.offline,
          );
          expect(service.currentBackfillProgress.resumeAt, isNull);
        }
        final before = calls;
        clock.elapse(const Duration(minutes: 20));
        await drain();
        expect(calls, before);
      }
    });
  }

  test('cooldown does not arm a run without eligible songs', () async {
    external.limited = true;
    await service.runBackfillNow();
    expect(
      service.currentBackfillProgress.blockedReason,
      BackfillBlockedReason.none,
    );
    expect(service.currentBackfillProgress.resumeAt, isNull);
    expect(external.calls, 0);
    expect(artwork.calls, 0);
  });

  test('cooldown remains visible after artwork phase', () async {
    await seed('song');
    external.limited = true;
    await service.runBackfillNow();
    expect(
      service.currentBackfillProgress.blockedReason,
      BackfillBlockedReason.rateLimited,
    );
    expect(external.calls, 0);
  });
  test(
    'confident fallback persists under server key and survives prune',
    () async {
      await seed('song');
      matches.add(match(1));
      await service.runBackfillNow();
      expect(await artwork.fileFor('cover'), isNotNull);
      expect(imageCalls, 1);
      expect(service.currentBackfillProgress.lastResult.artworkStored, 1);
      await service.runBackfillNow();
      expect(await artwork.fileFor('cover'), isNotNull);
      expect(imageCalls, 1);
      expect(artwork.calls, 1);
    },
  );
  for (final reason in [
    'off',
    'uri',
    'mismatch',
    'ambiguous',
    'server',
    'failed',
    'empty key',
  ]) {
    test('fallback refuses $reason', () async {
      await seed('song', cover: reason == 'empty key' ? '' : 'cover');
      matches.add(match(1));
      if (reason == 'off') allowed = false;
      if (reason == 'uri') uriAllowed = false;
      if (reason == 'mismatch') {
        matches
          ..clear()
          ..add(match(1, album: 'Unrelated'));
      }
      // Fuzzy equal scores without exact-title equivalence must remain ambiguous.
      if (reason == 'ambiguous') {
        matches
          ..clear()
          ..add(match(1, title: 'Track live'))
          ..add(match(2, title: 'Track remix'));
      }
      if (reason == 'server') artwork.result = ArtworkEnsureResult.stored;
      if (reason == 'failed') artwork.result = ArtworkEnsureResult.failed;
      await service.runBackfillNow();
      expect(imageCalls, 0);
      if (const {'off', 'server', 'failed', 'empty key'}.contains(reason)) {
        verifyNever(() => deezer.searchTracks(any()));
      }
    });
  }
  test('one joined metadata query excludes rolling and orphan rows, keeps plain lyrics', () async {
    await seed('plain');
    await seed('missing');
    await seed('rolling', type: CacheType.rolling);
    await seed('empty', cover: '');
    await db.libraryDao.upsertExternalLyricsCache(
      songId: 'plain',
      source: 'serverPlain',
      plainLyrics: 'words',
      failureCount: 2,
    );
    await db.libraryDao.upsertExternalLyricsCache(
      songId: 'missing',
      source: 'lrclibPlain',
      plainLyrics: ' \n\t ',
      syncedLyrics: '',
    );
    await db.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: 'orphan',
        filePath: '/fixture/orphan.mp3',
        fileSize: 1,
        format: 'mp3',
        cacheType: CacheType.permanent,
        downloadStatus: DownloadStatus.complete,
        lastAccessedAt: DateTime.now(),
      ),
    );
    final rows = await db.cacheDao.getPermanentDownloadMetadata();
    expect(
      rows.map((s) => s.songId),
      unorderedEquals(['plain', 'missing', 'empty']),
    );
    expect(rows.singleWhere((s) => s.songId == 'plain').hasPlainLyrics, isTrue);
    await artwork.storeBytes('cover', bytes);
    final gaps = await DownloadMetadataGaps.load(db.cacheDao, artwork);
    expect(
      gaps.songsMissingLyrics.map((s) => s.songId),
      unorderedEquals(['missing', 'empty']),
    );
    expect(gaps.albumsMissingArtwork, hasLength(1));
    expect(gaps.totalSongs, 3);
    // An externally removed file must be missing even with a warm store index.
    await (await artwork.fileFor('cover'))!.delete();
    expect(
      (await DownloadMetadataGaps.load(
        db.cacheDao,
        artwork,
      )).albumsMissingArtwork,
      hasLength(2),
    );
  });

  group('owning server', () {
    final foreign = <String>{};
    setUp(foreign.clear);
    SubsonicApiClient? owned(String id) => foreign.contains(id) ? null : api;

    Future<void> seedPair() async {
      await service.dispose();
      service = makeService(sourceFor: owned);
      await seed('a', cover: 'cover-a', title: 'A');
      await seed('b', cover: 'cover-b', title: 'B');
      foreign.addAll(['a', 'cover-a']);
    }

    test(
      'a skipped song stays open and is fetched once its owner connects',
      () async {
        await seedPair();
        await service.runBackgroundBackfill();

        verify(() => api.getLyricsBySongId('b')).called(1);
        verifyNever(() => api.getLyricsBySongId('a'));
        expect(await db.libraryDao.getExternalLyricsCache('a'), isNull);
        expect(artwork.requested, ['cover-b']);

        foreign.clear();
        await service.runBackgroundBackfill();
        verify(() => api.getLyricsBySongId('a')).called(1);
        expect(artwork.requested, contains('cover-a'));
      },
    );

    test('an owner that connects during a pass is not missed', () async {
      await seedPair();
      when(() => api.getLyricsBySongId('b')).thenAnswer((_) async {
        foreign.clear();
        // Dropped, because a pass is running.
        unawaited(service.processQueuedDownloads());
        return const LyricsList(value: 'server words');
      });
      await service.processQueuedDownloads();
      await Future<void>.delayed(const Duration(seconds: 1));

      verify(() => api.getLyricsBySongId('a')).called(1);
      expect(artwork.requested, contains('cover-a'));
    });

    test("a cover follows its own id's owner, not the song's", () async {
      await seedPair();
      foreign
        ..clear()
        ..addAll(['a', 'cover-b']);
      await service.runBackgroundBackfill();

      verify(() => api.getLyricsBySongId('b')).called(1);
      verifyNever(() => api.getLyricsBySongId('a'));
      expect(artwork.requested, ['cover-a']);
    });

    Future<void> addSynced(String id) =>
        db.libraryDao.upsertExternalLyricsCache(
          songId: id,
          source: 'serverSynced',
          syncedLyrics: '[00:01.00]hi',
        );

    for (final covers in [false, true]) {
      final what = covers ? 'covers' : 'lyrics';
      test('$what of an unconnected server start no pass', () async {
        await service.dispose();
        service = makeService(sourceFor: owned);
        Future<void> add(String id) async {
          await seed(id, cover: covers ? 'cover-$id' : null, title: id);
          if (covers) await addSynced(id);
        }

        for (var i = 0; i < 30; i++) {
          foreign.addAll(['s$i', 'cover-s$i']);
          await add('s$i');
        }
        final progress = <BackfillProgress>[];
        final sub = service.backfillProgress.listen(progress.add);
        addTearDown(sub.cancel);
        for (var i = 0; i < 3; i++) {
          await service.processQueuedDownloads();
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(
          progress.where((p) => p.phase != BackfillPhase.idle || p.total > 0),
          isEmpty,
        );

        // Only the connected server's gap is counted.
        await add('mine');
        await triggerAutomaticBackfill();
        expect(progress.map((p) => p.total).reduce(max), 1);

        foreign.clear();
        progress.clear();
        final idle = service.backfillProgress.firstWhere(
          (p) => p.phase == BackfillPhase.idle && p.total > 1,
        );
        await service.processQueuedDownloads();
        await idle.timeout(const Duration(seconds: 20));
        if (covers) {
          expect(artwork.requested, containsAll(['cover-s0', 'cover-s29']));
        } else {
          verify(() => api.getLyricsBySongId('s0')).called(1);
          verify(() => api.getLyricsBySongId('s29')).called(1);
        }
      });
    }

    for (final manual in [false, true]) {
      final run = manual ? 'manual' : 'automatic';
      test('an $run artwork pass sees an owner connect during it', () async {
        await service.dispose();
        service = makeService(sourceFor: owned);
        for (final id in ['a', 'b']) {
          await seed(id, cover: 'cover-$id', title: id);
          await addSynced(id);
        }
        foreign.add('cover-a');
        artwork.onEnsure = (_) => foreign.clear();
        if (manual) {
          await service.runBackfillNow();
        } else {
          await service.processQueuedDownloads();
        }
        await Future<void>.delayed(const Duration(seconds: 1));

        expect(artwork.requested, contains('cover-a'));
      });
    }

    for (final read in ['gap check', 'cover check', 'lyrics list', 'covers']) {
      test('a server gone during the $read read is not asked about', () async {
        final asked = <String>[];
        final dao = _HookedCacheDao(db);
        await service.dispose();
        service = makeService(
          cacheDao: dao,
          sourceFor: (id) {
            if (!signedOut) return api;
            asked.add(id);
            return null;
          },
        );
        await seed('a', cover: 'cover-a');
        var reads = 0;
        void leave() => signedOut = true;
        switch (read) {
          case 'gap check':
            dao.onMetadata = leave;
          case 'cover check':
            artwork.onVerify = leave;
          case 'lyrics list':
            dao.onMetadata = () {
              if (++reads == 2) leave();
            };
          case 'covers':
            dao.onPermanentIds = leave;
        }
        await service.runBackgroundBackfill();

        expect(signedOut, isTrue);
        expect(asked, isEmpty);
      });
    }
  });
}
