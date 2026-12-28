import 'dart:async';
import 'dart:io';

import 'package:dio/io.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/routing/desktop_layout.dart'
    show debugDesktopRuntimeOverride;
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';
import 'package:navis/src/features/downloads/domain/backfill_progress.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../../../helpers/profile_keys.dart';
import '../../../helpers/test_database.dart';

class _TrackingDio extends DioForNative {
  new(super.baseOptions);

  bool closed = false;

  @override
  void close({bool force = false}) {
    closed = true;
    super.close(force: force);
  }
}

class _Api extends Mock with ProfileKeys implements SubsonicApiClient;

class _Handler extends Mock implements NavisPlaybackHandler;

class _Sync extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  void emit(LibrarySyncStatus status) {
    state = LibrarySyncState(status: status, stage: LibrarySyncStage.completed);
  }
}

class _Network extends Notifier<NetworkType> {
  @override
  NetworkType build() => NetworkType.wifi;
  NetworkType get value => state;
  set value(NetworkType next) => state = next;
}

final _network = NotifierProvider<_Network, NetworkType>(_Network.new);

class _Artwork extends PermanentArtworkStore {
  new(Directory dir) : super(readApplicationSupportDirectory: () async => dir);
  int calls = 0;
  @override
  Future<ArtworkEnsureResult> ensureWithResult(
    String? id,
    SubsonicApiClient source,
  ) async {
    calls++;
    return ArtworkEnsureResult.failed;
  }
}

class _Folders extends PathProviderPlatform {
  new(this.support);

  final Directory support;

  @override
  Future<String?> getApplicationSupportPath() async => support.path;

  @override
  Future<String?> getApplicationDocumentsPath() async => support.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the readopt gate follows the database the service was built over, '
      'not the real profile', () async {
    final root = await Directory.systemTemp.createTemp('navis-readopt-path-');
    final profile = Directory(p.join(root.path, 'profile'))..createSync();
    final previous = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Folders(profile);
    // The real profile is mid-repair; the clone database next to it is not.
    File(p.join(profile.path, 'navis.sqlite.sqlite.readopt'))
        .writeAsStringSync('');
    final artwork = PermanentArtworkStore(
      readApplicationSupportDirectory: () async => profile,
    );
    // A PNG signature: the store only keeps bytes that sniff as an image.
    await artwork.storeBytes('cover-1', [
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0, //
    ]);
    expect(await artwork.fileFor('cover-1'), isNotNull);
    final db = NavisDatabase.atPath(p.join(root.path, 'clone.sqlite'));
    final container = ProviderContainer(
      overrides: [
        navisDatabaseProvider.overrideWithValue(db),
        permanentArtworkStoreProvider.overrideWithValue(artwork),
        librarySyncControllerProvider.overrideWith(_Sync.new),
        networkTypeProvider.overrideWith((ref) => ref.watch(_network)),
        subsonicApiProvider.overrideWithValue(_Api()),
        useLrclibProvider.overrideWithValue(false),
        customDownloadFolderEnabledProvider.overrideWithValue(false),
        appSettingsProvider.overrideWith(
          (ref) => Stream.value(const AppSettingsModel.defaults()),
        ),
        playerStateProvider.overrideWithValue(const PlaybackSnapshot.idle()),
        externalDioFactoryProvider.overrideWithValue(
          (service, {options}) => _TrackingDio(options),
        ),
      ],
    );
    final subscription = container.listen(downloadServiceProvider, (_, _) {});
    final service = subscription.read();
    addTearDown(() async {
      await service.stopAndWait();
      subscription.close();
      container.dispose();
      await service.dispose();
      await db.close();
      PathProviderPlatform.instance = previous;
      await root.delete(recursive: true);
    });

    await service.start();
    await service.pruneDownloadArtwork();

    // No record names the cover, so only the gate could have kept it.
    expect(await artwork.fileFor('cover-1'), isNull);
  }, skip: !sqliteAvailable);

  for (final trigger in [
    'launch',
    'resume',
    'sync',
    'reconnect',
    'reconciliation',
  ]) {
    for (final missing in [true, false]) {
      test(
        '$trigger re-arms one pass only when metadata is missing: $missing',
        () async {
          final db = createTestDatabase();
          final dir = await Directory.systemTemp.createTemp(
            'navis-backfill-trigger-',
          );
          final artwork = _Artwork(dir);
          final api = _Api();
          when(() => api.getLyricsBySongId(any())).thenAnswer(
            (_) async => const LyricsList(
              structuredLyrics: [
                StructuredLyrics(
                  synced: true,
                  line: [LyricLine(start: 1000, value: 'words')],
                ),
              ],
            ),
          );
          final container = ProviderContainer(
            overrides: [
              navisDatabaseProvider.overrideWithValue(db),
              permanentArtworkStoreProvider.overrideWithValue(artwork),
              librarySyncControllerProvider.overrideWith(_Sync.new),
              networkTypeProvider.overrideWith((ref) => ref.watch(_network)),
              subsonicApiProvider.overrideWithValue(api),
              useLrclibProvider.overrideWithValue(false),
              customDownloadFolderEnabledProvider.overrideWithValue(true),
              customDownloadFolderPathProvider.overrideWithValue(dir.path),
              appSettingsProvider.overrideWith(
                (ref) => Stream.value(const AppSettingsModel.defaults()),
              ),
              playerStateProvider.overrideWithValue(
                const PlaybackSnapshot.idle(),
              ),
              externalDioFactoryProvider.overrideWithValue(
                (service, {options}) => _TrackingDio(options),
              ),
            ],
          );
          DownloadService? ownedService;
          addTearDown(() async {
            await ownedService?.stopAndWait();
            container.dispose();
            await ownedService?.dispose();
            await db.close();
            await dir.delete(recursive: true);
          });
          Future<void> seed() async {
            final file = File(p.join(dir.path, 'one.mp3'));
            await file.writeAsBytes([1]);
            await db.libraryDao.upsertSongs([
              SongsTableCompanion.insert(
                id: 'one',
                title: 'Track',
                coverArt: const Value('cover'),
              ),
            ]);
            await db.cacheDao.upsertCachedTrack(
              CachedTracksTableCompanion.insert(
                songId: 'one',
                filePath: file.path,
                fileSize: 1,
                format: 'mp3',
                cacheType: CacheType.permanent,
                downloadStatus: DownloadStatus.complete,
                lastAccessedAt: DateTime.now(),
              ),
            );
            if (!missing) {
              await db.libraryDao.upsertExternalLyricsCache(
                songId: 'one',
                source: 'server',
                syncedLyrics: '[00:01.00]words',
              );
              await artwork.storeBytes('cover', [
                0x89,
                0x50,
                0x4e,
                0x47,
                0x0d,
                0x0a,
                0x1a,
                0x0a,
                1,
              ]);
            }
          }

          if (trigger == 'launch') await seed();
          // The shell keeps this owner listened to, including derived network state.
          final serviceSubscription = container.listen(
            downloadServiceProvider,
            (_, _) {},
          );
          addTearDown(serviceSubscription.close);
          final service = serviceSubscription.read();
          ownedService = service;
          if (trigger != 'launch') {
            await service.start();
            await service.runBackfillNow();
            await Future<void>.delayed(const Duration(milliseconds: 50));
            await seed();
          }
          final phases = <BackfillPhase>[];
          final sub = service.backfillProgress
              .skip(1)
              .map((p) => p.phase)
              .distinct()
              .listen(phases.add);
          addTearDown(sub.cancel);
          final finished = missing
              ? service.backfillProgress.firstWhere(
                  (p) => p.phase == BackfillPhase.artwork && p.done == 1,
                )
              : null;
          if (trigger == 'resume') {
            final foreground = container.read(
              librarySyncForegroundProvider.notifier,
            );
            foreground.setForeground(false);
            foreground.setForeground(true);
            foreground.setForeground(true);
          } else if (trigger == 'sync') {
            final sync =
                container.read(librarySyncControllerProvider.notifier) as _Sync;
            sync.emit(LibrarySyncStatus.running);
            sync.emit(LibrarySyncStatus.succeeded);
            sync.emit(LibrarySyncStatus.succeeded);
          } else if (trigger == 'reconnect') {
            final network = container.read(_network.notifier);
            final connected = network.value;
            network.value = NetworkType.offline;
            await container.pump();
            network.value = connected;
            await container.pump();
            network.value = connected;
          } else if (trigger == 'reconciliation') {
            container.read(networkReconcilingProvider.notifier).begin();
            await container.pump();
            await Future<void>.delayed(const Duration(milliseconds: 100));
            expect(
              phases,
              isEmpty,
              reason: 'reconciliation start must not kick',
            );
            expect(artwork.calls, 0);
            container.read(networkReconcilingProvider.notifier).end();
            container.read(networkReconcilingProvider.notifier).end();
          }
          if (missing) {
            await finished!.timeout(const Duration(seconds: 3));
          } else {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          await service.stopAndWait();
          await sub.cancel();
          expect(
            phases.where((p) => p == BackfillPhase.lyrics),
            hasLength(missing ? 1 : 0),
          );
          expect(artwork.calls, missing ? 1 : 0);
          if (missing) {
            verify(() => api.getLyricsBySongId('one')).called(1);
          } else {
            verifyNever(() => api.getLyricsBySongId(any()));
          }
          await service.dispose();
        },
        skip: !sqliteAvailable,
      );
    }
  }

  test(
    'provider disposal closes artwork Dio before service teardown awaits',
    () async {
      final db = createTestDatabase();
      final clients = <_TrackingDio>[];
      final container = ProviderContainer(
        overrides: withTestDatabase(
          db,
          overrides: [
            networkTypeProvider.overrideWith((_) => NetworkType.offline),
            subsonicApiProvider.overrideWithValue(null),
            playerStateProvider.overrideWithValue(
              const PlaybackSnapshot.idle(),
            ),
            externalDioFactoryProvider.overrideWithValue((service, {options}) {
              final dio = _TrackingDio(options);
              clients.add(dio);
              return dio;
            }),
          ],
        ),
      );
      final service = container.read(downloadServiceProvider);
      // The artwork transport is created before the shared Deezer API client.
      final artworkDio = clients.first;
      await service.stopAndWait();
      addTearDown(() async {
        for (final dio in clients) {
          dio.close(force: true);
        }
        await service.dispose();
        await db.close();
      });
      container.dispose();
      expect(artworkDio.closed, isTrue);
    },
    skip: !sqliteAvailable,
  );

  for (final focusOnly in [false, true]) {
    final what = focusOnly
        ? 'focusing the window again'
        : 'returning to the app';
    for (final refused in [false, true]) {
      final effect = refused
          ? focusOnly
                ? 'leaves a server refusal hold alone'
                : 'tries a server refusal hold once'
          : 'tries a permission hold once';
      test('$what $effect', () async {
        debugDesktopRuntimeOverride = true;
        addTearDown(() => debugDesktopRuntimeOverride = null);
        TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        // The binding answers every request itself; this test needs a server.
        final overrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = overrides);
        final dir = await Directory.systemTemp.createTemp('navis-return-');
        var transfers = 0;
        final songs = refused ? 8 : 1;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((request) async {
          final id = request.uri.queryParameters['id'] ?? '';
          if (id.startsWith('song-')) transfers++;
          if (refused) {
            request.response.statusCode = HttpStatus.forbidden;
          } else {
            // The folders for this download exist by now: no file can be made.
            await Process.run('chmod', ['-R', 'a-w', dir.path]);
            request.response.headers.contentType = ContentType('audio', 'mpeg');
            request.response.add([1, 2, 3]);
          }
          await request.response.close();
        });
        final db = createTestDatabase();
        final previousPaths = PathProviderPlatform.instance;
        PathProviderPlatform.instance = _Folders(dir);
        final api = SubsonicApiClient(
          idKey: '',
          baseUrl: 'http://127.0.0.1:${server.port}',
          authConfig: const SubsonicAuthConfig(
            username: 'alice',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
          enableLogging: false,
        );
        final container = ProviderContainer(
          overrides: withTestDatabase(
            db,
            overrides: [
              // The focus return is the real controller's to report.
              if (!focusOnly)
                librarySyncControllerProvider.overrideWith(_Sync.new),
              networkTypeProvider.overrideWith((_) => NetworkType.wifi),
              subsonicApiProvider.overrideWithValue(api),
              useLrclibProvider.overrideWithValue(false),
              customDownloadFolderEnabledProvider.overrideWithValue(false),
              customDownloadFolderPathProvider.overrideWithValue(null),
              playerStateProvider.overrideWithValue(
                const PlaybackSnapshot.idle(),
              ),
              permanentArtworkStoreProvider.overrideWithValue(_Artwork(dir)),
              externalDioFactoryProvider.overrideWithValue(
                (service, {options}) => _TrackingDio(options),
              ),
            ],
          ),
        );
        final subscription = container.listen(
          downloadServiceProvider,
          (_, _) {},
        );
        final service = subscription.read();
        addTearDown(() async {
          await service.stopAndWait();
          container.dispose();
          await service.dispose();
          await db.close();
          await server.close(force: true);
          PathProviderPlatform.instance = previousPaths;
          if (!refused) await Process.run('chmod', ['-R', 'u+w', dir.path]);
          await dir.delete(recursive: true);
        });
        Future<void> until(bool Function() done) async {
          for (var i = 0; i < 400 && !done(); i++) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          expect(done(), isTrue);
        }

        await db.libraryDao.upsertSongs([
          for (var i = 0; i < songs; i++)
            SongsTableCompanion.insert(id: 'song-$i', title: 'Track $i'),
        ]);
        // Either hold waits for the user; the refusals take three in a row.
        await service.enqueueSongs(
          [for (var i = 0; i < songs; i++) 'song-$i'],
          quality: '192',
          format: 'mp3',
        );
        await until(() => service.folderProblem != null);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        final held = transfers;
        expect(held, refused ? inInclusiveRange(3, 5) : 1);

        if (focusOnly) {
          // Desktop: the window stays foreground while unfocused.
          for (final state in [
            AppLifecycleState.inactive,
            AppLifecycleState.resumed,
          ]) {
            TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
              state,
            );
          }
        } else {
          final foreground = container.read(
            librarySyncForegroundProvider.notifier,
          )..setForeground(false);
          await Future<void>.delayed(Duration.zero);
          foreground.setForeground(true);
        }
        // A server refusal is not worth a look on focus: each one would fail
        // one more song.
        final asked = refused && focusOnly ? held : held + 1;
        await until(() => transfers == asked);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(transfers, asked);
        expect(
          service.folderProblem,
          refused
              ? DownloadFolderProblem.serverRefused
              : DownloadFolderProblem.inaccessible,
        );
      }, skip: !sqliteAvailable || (!refused && Platform.isWindows));
    }
  }

  test('remote catalog copies download as the library song they relink to', () async {
    final db = createTestDatabase();
    final dir = await Directory.systemTemp.createTemp('navis-resolve-ids-');
    final handler = _Handler();
    when(() => handler.applySongIdentityAliases(any()))
        .thenAnswer((_) async {});
    when(() => handler.snapshot).thenReturn(const PlaybackSnapshot.idle());
    when(() => handler.snapshotStream)
        .thenAnswer((_) => const Stream<PlaybackSnapshot>.empty());
    final container = ProviderContainer(
      overrides: withTestDatabase(
        db,
        overrides: [
          networkTypeProvider.overrideWith((_) => NetworkType.offline),
          subsonicApiProvider.overrideWithValue(null),
          customDownloadFolderEnabledProvider.overrideWithValue(true),
          customDownloadFolderPathProvider.overrideWithValue(dir.path),
          playerStateProvider.overrideWithValue(const PlaybackSnapshot.idle()),
          audioHandlerProvider.overrideWithValue(handler),
          externalDioFactoryProvider.overrideWithValue(
            (service, {options}) => _TrackingDio(options),
          ),
        ],
      ),
    );
    final service = container.read(downloadServiceProvider);
    addTearDown(() async {
      await service.stopAndWait();
      container.dispose();
      await service.dispose();
      await db.close();
      await dir.delete(recursive: true);
    });
    Future<void> insertSong(String id, {required bool remote}) => db
        .into(db.songsTable)
        .insert(
          SongsTableData(
            id: id,
            title: 'Set Fire to the Rain',
            artistName: 'Adele',
            albumName: '21',
            duration: 238,
            track: 5,
            discNumber: 1,
            isProvisional: remote,
            isExternal: remote,
          ),
        );
    await insertSong('lib', remote: false);
    await insertSong('ext-deezer-song-1', remote: true);
    // Relink candidates come from the search index.
    await db.libraryDao.scheduleSongSearchIndexRefresh();

    await service.enqueueSong('ext-deezer-song-1');

    // The provider relinked the copy (recording the alias), then looked it up.
    expect(await db.songIdentityDao.getAliasesFor(['ext-deezer-song-1']), {
      'ext-deezer-song-1': 'lib',
    });
    expect(await db.downloadQueueDao.findBySongId('lib'), isNotNull);
    expect(await db.downloadQueueDao.findBySongId('ext-deezer-song-1'), isNull);
  }, skip: !sqliteAvailable);
}
