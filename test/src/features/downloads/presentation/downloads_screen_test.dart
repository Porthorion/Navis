import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter/services.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/api/lrclib_client.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:path/path.dart' as p;

import 'package:audio_service/audio_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/downloads/data/permanent_download_import_service.dart';
import 'package:navis/src/features/downloads/domain/backfill_progress.dart';
import 'package:navis/src/features/downloads/domain/download_metadata_gaps.dart';
import 'package:navis/src/features/downloads/domain/download_preferences.dart';
import 'package:navis/src/features/downloads/presentation/download_settings_screen.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart';
import 'package:navis/src/features/downloads/presentation/download_missing_section.dart';
import 'package:navis/src/features/downloads/presentation/custom_download_folder_controller.dart';
import 'package:navis/src/features/downloads/presentation/manual_download_matching_provider.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/queue_replace_spy.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';
import '../../../../helpers/only_source.dart';

/// Opens the Advanced group of the Download Settings page (collapsed unless a
/// custom folder is on or the folder is held).
Future<void> openAdvanced(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.byKey(const ValueKey('downloadsAdvancedGroup')),
    200,
  );
  if (find
      .byKey(const ValueKey('downloadsConcurrentTile'))
      .evaluate()
      .isEmpty) {
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
  }
}

void main() {
  late NavisDatabase database;

  setUp(() {
    database = createTestDatabase();
  });

  tearDown(() async {
    await database.close();
  });

  for (final albumQueue in <bool>[true, false]) {
    for (final fromMenu in <bool>[false, true]) {
      testWidgets(
        'download ${fromMenu ? 'Play now menu' : 'row tap'} with Album Queue '
        '${albumQueue ? 'on' : 'off'}',
        (tester) async {
          setAdaptiveTestViewport(tester, const Size(390, 844));
          const songs = <SongsTableData>[
            SongsTableData(
              id: 'download-1',
              title: 'First download',
              isProvisional: false,
              isExternal: false,
            ),
            SongsTableData(
              id: 'download-2',
              title: 'Second download',
              isProvisional: false,
              isExternal: false,
            ),
            SongsTableData(
              id: 'download-3',
              title: 'Third download',
              isProvisional: false,
              isExternal: false,
            ),
          ];
          final tracks = songs
              .map(
                (song) => CachedTracksTableData(
                  songId: song.id,
                  filePath: '/tmp/${song.id}.mp3',
                  storageKind: 'filesystem',
                  fileSize: 1000000,
                  format: 'mp3',
                  bitRate: 320,
                  lastAccessedAt: DateTime(2026),
                  cacheType: CacheType.permanent,
                  downloadStatus: DownloadStatus.complete,
                ),
              )
              .toList(growable: false);
          await tester.pumpWidget(
            ProviderScope(
              overrides: withTestDatabase(
                database,
                overrides: [
                  downloadFolderProblemProvider.overrideWithValue(
                    const AsyncData(null),
                  ),
                  albumQueueEnabledProvider.overrideWithValue(albumQueue),
                  queueProvider.overrideWith(QueueReplaceSpy.new),
                  downloadQueueProvider.overrideWithValue(
                    const AsyncData(<DownloadQueueTableData>[]),
                  ),
                  permanentCachedTracksProvider.overrideWithValue(
                    AsyncData(tracks),
                  ),
                  downloadRelatedSongsProvider.overrideWith(
                    (ref) => Stream.value({for (final s in songs) s.id: s}),
                  ),
                  songByIdProvider.overrideWith(
                    (ref, id) =>
                        Stream.value(songs.firstWhere((s) => s.id == id)),
                  ),
                ],
              ),
              child: MaterialApp(
                theme: testTheme(),
                localizationsDelegates: navisLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: AdaptiveContextScope(
                  adaptiveContext: resolveAdaptiveContext(
                    desktopRuntime: false,
                    viewportSize: const Size(390, 844),
                    safePadding: EdgeInsets.zero,
                  ),
                  child: const DownloadsScreen(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Downloaded'));
          await tester.pumpAndSettle();
          final queue = ProviderScope.containerOf(
            tester.element(find.byType(DownloadsScreen)),
          ).read(queueProvider.notifier) as QueueReplaceSpy;

          if (fromMenu) {
            await tester.longPress(find.text('Second download'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Play Now'));
          } else {
            await tester.tap(find.text('Second download'));
          }
          await tester.pumpAndSettle();

          expect(
            queue.lastReplaceIds,
            albumQueue
                ? <String>['download-1', 'download-2', 'download-3']
                : <String>['download-2'],
          );
          expect(queue.lastStartIndex, albumQueue ? 1 : 0);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        },
      );
    }
  }

  // #964 P3b: a download whose song is no longer on the server (a retained
  // download, or a file the repair registered in place) is labelled, plays
  // from its file, and cannot be "re-downloaded at another quality" (that
  // action deletes the file first and the enqueue is then skipped).
  for (final desktop in <bool>[false, true]) {
    testWidgets(
      'not-on-server download is labelled, plays and has no Change Quality '
      '(${desktop ? 'desktop menu' : 'sheet'})',
      (tester) async {
        const size = Size(900, 700);
        setAdaptiveTestViewport(tester, size);
        final songs = <SongsTableData>[
          SongsTableData(
            id: 'local-file-1',
            title: 'Unmatched song',
            artistName: 'Alpha',
            artists: const <ArtistRef>[
              ArtistRef(id: 'a', name: 'Alpha'),
              ArtistRef(id: 'b', name: 'Beta'),
            ],
            serverDeletedAt: DateTime(2026, 12),
            isProvisional: false,
            isExternal: false,
          ),
          const SongsTableData(
            id: 'server-1',
            title: 'Server song',
            isProvisional: false,
            isExternal: false,
          ),
        ];
        final tracks = [
          for (final song in songs)
            CachedTracksTableData(
              songId: song.id,
              filePath: '/tmp/${song.id}.mp3',
              storageKind: 'filesystem',
              fileSize: 1000000,
              format: 'mp3',
              bitRate: 320,
              lastAccessedAt: DateTime(2026),
              cacheType: CacheType.permanent,
              downloadStatus: DownloadStatus.complete,
            ),
        ];
        await tester.pumpWidget(
          ProviderScope(
            overrides: withTestDatabase(
              database,
              overrides: [
                downloadFolderProblemProvider.overrideWithValue(
                  const AsyncData(null),
                ),
                albumQueueEnabledProvider.overrideWithValue(false),
                queueProvider.overrideWith(QueueReplaceSpy.new),
                downloadQueueProvider.overrideWithValue(
                  const AsyncData(<DownloadQueueTableData>[]),
                ),
                permanentCachedTracksProvider.overrideWithValue(
                  AsyncData(tracks),
                ),
                downloadRelatedSongsProvider.overrideWith(
                  (ref) => Stream.value({for (final s in songs) s.id: s}),
                ),
                songByIdProvider.overrideWith(
                  (ref, id) =>
                      Stream.value(songs.firstWhere((s) => s.id == id)),
                ),
              ],
            ),
            child: MaterialApp(
              theme: testTheme(),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: AdaptiveContextScope(
                adaptiveContext: resolveAdaptiveContext(
                  desktopRuntime: desktop,
                  viewportSize: size,
                  safePadding: EdgeInsets.zero,
                ),
                child: const DownloadsScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Downloaded'));
        await tester.pumpAndSettle();

        // The wide table has no badge line: the note rides on the artist line.
        expect(find.textContaining('Not on your server'), findsOneWidget);
        expect(find.textContaining('Alpha \u2022 Beta'), findsOneWidget);
        // The page filter finds the row by any name it shows.
        await tester.enterText(find.byType(TextField).first, 'beta');
        await tester.pumpAndSettle();
        expect(find.text('Unmatched song'), findsOneWidget);
        expect(find.text('Server song'), findsNothing);
        await tester.enterText(find.byType(TextField).first, '');
        await tester.pumpAndSettle();

        Future<void> openMenu(String title) async {
          if (desktop) {
            final gesture = await tester.startGesture(
              tester.getCenter(find.text(title)),
              kind: PointerDeviceKind.mouse,
              buttons: kSecondaryButton,
            );
            await gesture.up();
            // A mouse left hovering keeps the row's title marquee running.
            await gesture.removePointer();
          } else {
            await tester.longPress(find.text(title));
          }
          await tester.pumpAndSettle();
        }

        await openMenu('Server song');
        expect(find.text('Change Download Quality'), findsOneWidget);
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();

        await openMenu('Unmatched song');
        expect(find.text('Play Now'), findsOneWidget);
        expect(find.text('Remove Download'), findsOneWidget);
        expect(find.text('Change Download Quality'), findsNothing);
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Unmatched song'));
        await tester.pumpAndSettle();
        final queue = ProviderScope.containerOf(
          tester.element(find.byType(DownloadsScreen)),
        ).read(queueProvider.notifier) as QueueReplaceSpy;
        expect(queue.lastReplaceIds, <String>['local-file-1']);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  }

  for (final inFilesApp in [true, false]) {
    testWidgets(
      'settings ${inFilesApp ? 'show the Files app note instead of' : 'keep'} '
      'the custom folder switch',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await tester.pumpWidget(
          ProviderScope(
            overrides: withTestDatabase(
              database,
              overrides: [
                downloadServiceProvider.overrideWithValue(
                  _MockDownloadService(),
                ),
                downloadsInFilesAppProvider.overrideWithValue(inFilesApp),
                downloadQueueProvider.overrideWithValue(
                  const AsyncData(<DownloadQueueTableData>[]),
                ),
                permanentCachedTracksProvider.overrideWithValue(
                  const AsyncData(<CachedTracksTableData>[]),
                ),
              ],
            ),
            child: MaterialApp(
              theme: testTheme(),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const DownloadSettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await openAdvanced(tester);
        expect(
          find.byKey(const ValueKey('downloadsFilesAppTile')),
          inFilesApp ? findsOneWidget : findsNothing,
        );
        expect(
          find.byKey(const ValueKey('downloadsCustomFolderSwitch')),
          inFilesApp ? findsNothing : findsOneWidget,
        );
        if (inFilesApp) {
          expect(find.textContaining('On My iPhone'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final size in [
    const Size(390, 844),
    const Size(768, 1024),
    const Size(1280, 800),
  ]) {
    testWidgets('folder hold banner persists and recovers at $size', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, size);
      final service = _MockDownloadService();
      when(() => service.configureCustomDownloadFolder(enabled: false))
          .thenAnswer((_) async {});
      when(service.refreshDownloadFolder).thenAnswer((_) async {});
      final problem = StreamController<DownloadFolderProblem?>.broadcast();
      addTearDown(problem.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            database,
            overrides: [
              downloadServiceProvider.overrideWithValue(service),
              downloadFolderProblemProvider.overrideWith(
                (ref) => problem.stream,
              ),
              downloadQueueProvider.overrideWithValue(
                const AsyncData(<DownloadQueueTableData>[]),
              ),
              permanentCachedTracksProvider.overrideWithValue(
                const AsyncData(<CachedTracksTableData>[]),
              ),
            ],
          ),
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const DownloadSettingsScreen(),
          ),
        ),
      );
      problem.add(DownloadFolderProblem.unset);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('downloadsFolderHoldBanner')),
        findsOneWidget,
      );
      expect(find.text('Choose folder'), findsOneWidget);
      final previousPicker = FilePickerPlatform.instance;
      FilePickerPlatform.instance = _FakeFilePicker(null);
      addTearDown(() => FilePickerPlatform.instance = previousPicker);
      // With no folder set there is nothing to try.
      expect(find.text('Try Again'), findsNothing);
      problem.add(DownloadFolderProblem.inaccessible);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Try Again'));
      verify(service.refreshDownloadFolder).called(1);
      problem.add(DownloadFolderProblem.unset);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose folder'));
      await tester.pumpAndSettle();
      verifyNever(
        () => service.configureCustomDownloadFolder(
          enabled: true,
          path: any(named: 'path'),
        ),
      );
      expect(
        find.byKey(const ValueKey('downloadsFolderHoldBanner')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('downloadsFolderHoldBanner')),
        findsOneWidget,
      );
      await tester.tap(find.text('Use App Storage'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      verify(() => service.configureCustomDownloadFolder(enabled: false))
          .called(1);
      // A server refusal is no folder problem.
      problem.add(DownloadFolderProblem.serverRefused);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'The server refused several songs in a row. Check your account and '
          'server, then try again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Try Again'), findsOneWidget);
      expect(find.text('Choose folder'), findsNothing);
      expect(find.text('Use App Storage'), findsNothing);
      expect(tester.takeException(), isNull);
      problem.add(null);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('downloadsFolderHoldBanner')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'Use app storage with no configured folder resumes the real queue without a dialog',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('navis_folder_widget_'),
      ))!;
      addTearDown(() => root.delete(recursive: true));
      final dio = _MockDownloadDio();
      var transfers = 0;
      registerFallbackValue(Uri.parse('https://example.com/rest/stream.view'));
      registerFallbackValue(CancelToken());
      when(
        () => dio.downloadUri(
          any<Uri>(),
          any<dynamic>(),
          cancelToken: any<CancelToken?>(named: 'cancelToken'),
          onReceiveProgress: any<ProgressCallback?>(named: 'onReceiveProgress'),
        ),
      ).thenAnswer((invocation) async {
        transfers++;
        final path = invocation.positionalArguments[1] as String;
        await File(path).parent.create(recursive: true);
        await File(path).writeAsBytes([1, 2, 3, 4]);
        return Response<void>(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          headers: Headers.fromMap({
            Headers.contentTypeHeader: ['audio/mpeg'],
          }),
        );
      });
      final api = _MockDownloadApi();
      when(
        () => api.streamUrl(
          id: any(named: 'id'),
          maxBitRate: any(named: 'maxBitRate'),
          format: any(named: 'format'),
          estimateContentLength: any(named: 'estimateContentLength'),
        ),
      ).thenReturn(Uri.parse('https://example.com/rest/stream.view'));
      when(() => api.getLyricsBySongId(any()))
          .thenThrow(StateError('No lyrics in this fixture'));
      late AppSettingsTableData settings;
      final service = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(() => api),
        isConnected: () => true,
        readWifiOnly: () => false,
        readIsWifi: () => false,
        readFreeBytes: (_) async => null,
        readCustomDownloadFolderEnabled: () =>
            settings.customDownloadFolderEnabled,
        readCustomDownloadFolderPath: () => settings.customDownloadFolderPath,
        lrclibClient: LrclibClient(),
        readCoverArtCacheManager: _MockDownloadCacheManager.new,
        readApplicationSupportDirectory: () async => root,
        dio: dio,
        isAndroid: true,
      );
      final container = ProviderContainer(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadServiceProvider.overrideWithValue(service),
            customDownloadFolderEnabledProvider.overrideWithValue(true),
            customDownloadFolderPathProvider.overrideWithValue(null),
          ],
        ),
      );
      addTearDown(container.dispose);
      await tester.runAsync(() async {
        await database.appSettingsDao.getSettings();
        await database.appSettingsDao.updateCustomDownloadFolderEnabled(
          enabled: true,
        );
        settings = (await database.appSettingsDao.getSettings())!;
        // Create the controller's serialized future in the real async zone,
        // just like the filesystem service below.
        container.read(customDownloadFolderControllerProvider);
        final subscription = database.appSettingsDao.watchSettings().listen(
          (value) => settings = value!,
        );
        addTearDown(subscription.cancel);
        await database.libraryDao.upsertSongs([
          for (var i = 0; i < 2; i++)
            SongsTableCompanion.insert(
              id: 'held-$i',
              title: 'Held $i',
              suffix: const Value('mp3'),
            ),
        ]);
        await service.start();
        for (var i = 0; i < 2; i++) {
          await service.enqueueSong('held-$i', quality: '192', format: 'mp3');
        }
        await service.processQueuedDownloads();
        expect(service.folderProblem, DownloadFolderProblem.unset);
        expect(
          await database.select(database.downloadQueueTable).get(),
          hasLength(2),
        );
      });
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const DownloadsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use App Storage'));
      await tester.pump();
      expect(find.byType(AlertDialog), findsNothing);
      var queueDrained = false;
      for (var i = 0; i < 800; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        if (transfers == 2 &&
            service.activeQueueIds.isEmpty &&
            !settings.customDownloadFolderEnabled) {
          queueDrained = true;
          break;
        }
      }
      expect(queueDrained, isTrue);
      await tester.runAsync(() async {
        expect(
          await database.select(database.downloadQueueTable).get(),
          isEmpty,
        );
        final settings = (await database.appSettingsDao.getSettings())!;
        expect(settings.customDownloadFolderEnabled, isFalse);
        expect(settings.customDownloadFolderPath, isNull);
        final downloads = await database.cacheDao.getPermanentEntries();
        expect(downloads, hasLength(2));
        for (final entry in downloads) {
          expect(
            p.isWithin(p.join(root.path, 'audio', 'permanent'), entry.filePath),
            isTrue,
          );
          expect(await File(entry.filePath).length(), 4);
        }
      });
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        find.byKey(const ValueKey('downloadsFolderHoldBanner')),
        findsNothing,
      );
      expect(service.folderProblem, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(service.dispose);
    },
    skip: !sqliteAvailable,
  );

  for (final previouslyEnabled in [false, true]) {
    testWidgets(
      'cancelling custom folder selection preserves previous location enabled=$previouslyEnabled',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(800, 1800));
        await tester.runAsync(() async {
          await database.appSettingsDao.updateCustomDownloadFolderPath(
            previouslyEnabled ? '/previous' : null,
          );
          await database.appSettingsDao.updateCustomDownloadFolderEnabled(
            enabled: previouslyEnabled,
          );
        });
        final previous = FilePickerPlatform.instance;
        FilePickerPlatform.instance = _FakeFilePicker(null);
        addTearDown(() => FilePickerPlatform.instance = previous);
        await tester.pumpWidget(
          ProviderScope(
            overrides: withTestDatabase(
              database,
              overrides: [
                downloadFolderProblemProvider.overrideWithValue(
                  const AsyncData(null),
                ),
                downloadQueueProvider.overrideWithValue(
                  const AsyncData(<DownloadQueueTableData>[]),
                ),
                permanentCachedTracksProvider.overrideWithValue(
                  const AsyncData(<CachedTracksTableData>[]),
                ),
              ],
            ),
            child: MaterialApp(
              theme: testTheme(),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const DownloadSettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await openAdvanced(tester);
        if (previouslyEnabled) {
          await tester.tap(find.text('Choose Folder'));
        } else {
          await tester.tap(
            find.byKey(const ValueKey('downloadsCustomFolderSwitch')),
          );
        }
        await tester.pumpAndSettle();
        final row = (await tester.runAsync(
          database.appSettingsDao.getSettings,
        ))!;
        expect(row.customDownloadFolderEnabled, previouslyEnabled);
        expect(
          row.customDownloadFolderPath,
          previouslyEnabled ? '/previous' : null,
        );
      },
    );
  }

  testWidgets(
    'a custom folder finishes setting up when the Settings tab is left',
    (tester) async {
      // Tall enough for every folder setting below the download options.
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1800);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });
      final picker = _FakeFilePicker('/music/navis');
      final previous = FilePickerPlatform.instance;
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = previous);
      // A macOS host asks the Runner's folder panel instead of file_picker.
      const panel = MethodChannel('com.navis.app/directory_picker');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(panel, (_) async => '/music/navis');
      addTearDown(() => messenger.setMockMethodCallHandler(panel, null));
      final service = _FolderService(database);

      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            database,
            overrides: [
              downloadFolderProblemProvider.overrideWithValue(
                const AsyncData(null),
              ),
              downloadServiceProvider.overrideWithValue(service),
              downloadQueueProvider.overrideWithValue(
                const AsyncData(<DownloadQueueTableData>[]),
              ),
              permanentCachedTracksProvider.overrideWithValue(
                const AsyncData(<CachedTracksTableData>[]),
              ),
            ],
          ),
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const DownloadSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Advanced'), 200);
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();
      final customFolder = find.widgetWithText(SwitchListTile, 'Custom Folder');
      await tester.scrollUntilVisible(customFolder, 200);

      await tester.tap(customFolder);
      await tester.pump();
      await tester.pump();
      expect(find.text('Moving downloaded tracks...'), findsOneWidget);

      service.previewGate.complete();
      await tester.pumpAndSettle();

      final toggle = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Custom Folder'),
      );
      expect(toggle.value, isTrue);
      expect(find.text('/music/navis'), findsWidgets);
      final matching = tester.widget<ListTile>(
        find.widgetWithText(ListTile, 'Manual Matching'),
      );
      expect(matching.enabled, isTrue);
      expect(service.calls, <String>[
        'preview /music/navis',
        'configure true /music/navis',
        'import /music/navis',
      ]);
    },
  );

  group('Auto-Download Liked confirmation', () {
    final likedSwitch = find.byKey(
      const ValueKey('downloadsAutoDownloadLikedSwitch'),
    );
    final confirm = find.byKey(
      const ValueKey('downloadsAutoDownloadLikedConfirm'),
    );

    Future<void> openSettings(
      WidgetTester tester, {
      required List<SongsTableCompanion> liked,
      bool wifiOnly = true,
      List<CachedTracksTableCompanion> cached = const [],
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1800);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });
      await tester.runAsync(() async {
        await database.libraryDao.upsertSongs(liked);
        for (final track in cached) {
          await database.cacheDao.upsertCachedTrack(track);
        }
        await database.appSettingsDao.updateWifiOnlyDownloads(
          enabled: wifiOnly,
        );
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            database,
            overrides: [
              downloadFolderProblemProvider.overrideWithValue(
                const AsyncData(null),
              ),
              downloadQueueProvider.overrideWithValue(
                const AsyncData(<DownloadQueueTableData>[]),
              ),
              permanentCachedTracksProvider.overrideWithValue(
                const AsyncData(<CachedTracksTableData>[]),
              ),
            ],
          ),
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const DownloadSettingsScreen(),
          ),
        ),
      );
      await tester.pump();
    }

    Future<bool> enabled(WidgetTester tester) async =>
        (await tester.runAsync(database.appSettingsDao.getSettings))!
            .autoDownloadStarredOnWifi;

    // 1 MB, 2 MB and one without a size: 200 s at 320 kbps = 8,000,000 B.
    List<SongsTableCompanion> threeLiked() => <SongsTableCompanion>[
      SongsTableCompanion.insert(
        id: 'a',
        title: 'A',
        size: const Value(1000000),
        starred: Value(DateTime(2026)),
      ),
      SongsTableCompanion.insert(
        id: 'b',
        title: 'B',
        size: const Value(2000000),
        starred: Value(DateTime(2026)),
      ),
      SongsTableCompanion.insert(
        id: 'c',
        title: 'C',
        duration: const Value(200),
        bitRate: const Value(320),
        starred: Value(DateTime(2026)),
      ),
    ];

    testWidgets('shows the count and size; Cancel leaves it off', (
      tester,
    ) async {
      await openSettings(tester, liked: threeLiked());
      await tester.tap(likedSwitch);
      await tester.pumpAndSettle();
      expect(find.text('Download 3 liked songs?'), findsOneWidget);
      // 11,000,000 B = 10.5 MB.
      expect(find.textContaining('About 10.5 MB'), findsOneWidget);
      expect(find.textContaining('mobile data'), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await enabled(tester), isFalse);
    });

    testWidgets('Download turns it on', (tester) async {
      await openSettings(tester, liked: threeLiked());
      await tester.tap(likedSwitch);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(await enabled(tester), isTrue);
    });

    testWidgets('mobile-data warning shares the one dialog', (tester) async {
      await openSettings(tester, liked: threeLiked(), wifiOnly: false);
      await tester.tap(likedSwitch);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.textContaining('mobile data'), findsOneWidget);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(await enabled(tester), isTrue);
    });

    testWidgets('with nothing to download it turns on without asking', (
      tester,
    ) async {
      await openSettings(tester, liked: const <SongsTableCompanion>[]);
      await tester.tap(likedSwitch);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(await enabled(tester), isTrue);
    });

    testWidgets('one liked song uses the singular title', (tester) async {
      await openSettings(tester, liked: threeLiked().take(1).toList());
      await tester.tap(likedSwitch);
      await tester.pumpAndSettle();
      expect(find.text('Download 1 liked song?'), findsOneWidget);
    });

    testWidgets('a downloaded song does not count, whatever its quality', (
      tester,
    ) async {
      final songs = <SongsTableCompanion>[
        for (final id in ['low', 'missing'])
          SongsTableCompanion.insert(
            id: id,
            title: id,
            suffix: const Value('mp3'),
            bitRate: const Value(320),
            size: const Value(1000000),
            starred: Value(DateTime(2026)),
          ),
      ];
      await openSettings(
        tester,
        liked: songs,
        cached: [
          CachedTracksTableCompanion.insert(
            songId: 'low',
            filePath: '/fake/low.mp3',
            fileSize: 1,
            format: 'mp3',
            bitRate: const Value(128),
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime(2026),
          ),
        ],
      );
      await tester.tap(likedSwitch);
      await tester.pumpAndSettle();
      // The 128 kbps copy is kept as it is.
      expect(find.text('Download 1 liked song?'), findsOneWidget);
      expect(find.textContaining('About 976.6 KB'), findsOneWidget);
    });

    testWidgets('an unknown size drops the size line', (tester) async {
      await openSettings(
        tester,
        liked: [
          SongsTableCompanion.insert(
            id: 'nosize',
            title: 'No size',
            starred: Value(DateTime(2026)),
          ),
        ],
      );
      await tester.tap(likedSwitch);
      await tester.pumpAndSettle();
      expect(find.text('Download 1 liked song?'), findsOneWidget);
      expect(find.textContaining('About'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('0 B'),
        ),
        findsNothing,
      );
    });

    testWidgets('nothing to download still warns about mobile data', (
      tester,
    ) async {
      await openSettings(
        tester,
        liked: const <SongsTableCompanion>[],
        wifiOnly: false,
      );
      await tester.tap(likedSwitch);
      await tester.pumpAndSettle();
      expect(
        find.text('Allow Liked Downloads on Mobile Data?'),
        findsOneWidget,
      );
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(await enabled(tester), isTrue);
    });

    testWidgets('turning it off never asks', (tester) async {
      await openSettings(tester, liked: threeLiked());
      await tester.runAsync(
        () => database.appSettingsDao.updateAutoDownloadStarredOnWifi(
          enabled: true,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(likedSwitch);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(await enabled(tester), isFalse);
    });
  });

  testWidgets('failed downloads explain the reason and Retry clears it', (
    tester,
  ) async {
    final id = await tester.runAsync(
      () => database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('failed-song'),
          status: DownloadStatus.failed,
          addedAt: DateTime(2026),
          retryCount: const Value(3),
          failureReason: const Value(DownloadFailureReason.truncated),
          failureDetail: const Value('4 / 10 bytes'),
        ),
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadFolderProblemProvider.overrideWithValue(
              const AsyncData(null),
            ),
            permanentCachedTracksProvider.overrideWithValue(
              const AsyncData(<CachedTracksTableData>[]),
            ),
            downloadRelatedSongsProvider.overrideWith(
              (ref) => Stream.value(<String, SongsTableData>{}),
            ),
            songByIdProvider.overrideWith((ref, id) => Stream.value(null)),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const DownloadsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Failed · The download was cut short. Try again.'),
      findsOneWidget,
    );
    await tester.tap(find.byIcon(Icons.refresh).last);
    await tester.pumpAndSettle();
    final item = (await tester.runAsync(
      () => database.downloadQueueDao.watchQueue().first,
    ))!.single;
    expect(item.id, id);
    expect(item.status, DownloadStatus.queued);
    expect(item.failureReason, isNull);
    expect(item.failureDetail, isNull);
    expect(item.retryCount, 0);
    expect(find.text('The download was cut short. Try again.'), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('a parked finished download says why it waits', (tester) async {
    DownloadQueueTableData row(
      int id,
      String phase,
      DownloadFailureReason reason,
    ) => DownloadQueueTableData(
      id: id,
      songId: 'song-$id',
      status: DownloadStatus.queued,
      progress: 0,
      quality: '192',
      format: 'mp3',
      addedAt: DateTime(2026),
      priority: 0,
      retryCount: 0,
      failureReason: reason,
      finishJournal: '{"phase":"$phase"}',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadFolderProblemProvider.overrideWithValue(
              const AsyncData(null),
            ),
            downloadQueueProvider.overrideWithValue(
              AsyncData([
                row(1, 'published', DownloadFailureReason.unknown),
                // An interrupted transfer only waits its turn.
                row(2, 'transferring', DownloadFailureReason.network),
              ]),
            ),
            permanentCachedTracksProvider.overrideWithValue(
              const AsyncData(<CachedTracksTableData>[]),
            ),
            downloadRelatedSongsProvider.overrideWith(
              (ref) => Stream.value(<String, SongsTableData>{}),
            ),
            songByIdProvider.overrideWith((ref, id) => Stream.value(null)),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const DownloadsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('The download could not be completed. Try again.'),
      findsOneWidget,
    );
    expect(
      find.text('The connection was lost. Check your network and try again.'),
      findsNothing,
    );
    expect(find.byIcon(Icons.refresh), findsNothing);
  }, skip: !sqliteAvailable);

  for (final status in <DownloadStatus>[
    DownloadStatus.failed,
    DownloadStatus.queued,
  ])
    testWidgets(
      'long-pressing a ${status.name} download copies its error details',
      (tester) async {
        await tester.runAsync(
          () => database.downloadQueueDao.enqueue(
            DownloadQueueTableCompanion.insert(
              songId: const Value('failed-song'),
              status: status,
              addedAt: DateTime(2026),
              failureReason: const Value(DownloadFailureReason.truncated),
              failureDetail: const Value('4 / 10 bytes'),
            ),
          ),
        );
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        await tester.pumpWidget(
          ProviderScope(
            overrides: withTestDatabase(
              database,
              overrides: [
                downloadFolderProblemProvider.overrideWithValue(
                  const AsyncData(null),
                ),
                permanentCachedTracksProvider.overrideWithValue(
                  const AsyncData(<CachedTracksTableData>[]),
                ),
                downloadRelatedSongsProvider.overrideWith(
                  (ref) => Stream.value(<String, SongsTableData>{}),
                ),
                songByIdProvider.overrideWith((ref, id) => Stream.value(null)),
              ],
            ),
            child: MaterialApp(
              builder: (_, child) =>
                  AppNoticeScope(notifier: notices, child: child!),
              theme: testTheme(),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const DownloadsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.longPress(find.text('failed-song'));
        await tester.pumpAndSettle();

        expect(copied, 'truncated: 4 / 10 bytes');
        expect(notices.notice?.message, 'Error details copied');
        await tester.pump(const Duration(seconds: 7));
        // The row text stays plain language.
        expect(find.textContaining('4 / 10 bytes'), findsNothing);
      },
      skip: !sqliteAvailable,
    );

  testWidgets('download queue marks the paused current song', (tester) async {
    const song = SongsTableData(
      id: 'song-1',
      title: 'Downloaded Song',
      artistName: 'Artist',
      isProvisional: false,
      isExternal: false,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadFolderProblemProvider.overrideWithValue(
              const AsyncData(null),
            ),
            downloadQueueProvider.overrideWithValue(
              AsyncData(<DownloadQueueTableData>[
                DownloadQueueTableData(
                  id: 1,
                  songId: song.id,
                  status: DownloadStatus.queued,
                  progress: 0,
                  addedAt: DateTime(2026),
                  priority: 0,
                  retryCount: 0,
                ),
              ]),
            ),
            permanentCachedTracksProvider.overrideWithValue(
              const AsyncData(<CachedTracksTableData>[]),
            ),
            downloadRelatedSongsProvider.overrideWith(
              (ref) => Stream.value({song.id: song}),
            ),
            songByIdProvider.overrideWith((ref, songId) => Stream.value(song)),
            playerStateProvider.overrideWithValue(_pausedSnapshot(song.id)),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const DownloadsScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text(song.title), findsOneWidget);
    expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
    final selectedTiles = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .where((tile) => tile.selected);
    expect(selectedTiles, hasLength(1));
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.selected == true &&
            widget.properties.value == 'Now Playing',
      ),
      findsOneWidget,
    );
  });

  testWidgets('mobile downloaded row keeps delete beside quality metadata', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    const song = SongsTableData(
      id: 'mobile-download',
      title: 'Downloaded Song',
      artistName: 'Artist',
      albumName: 'Album',
      duration: 223,
      isProvisional: false,
      isExternal: false,
    );
    final track = CachedTracksTableData(
      songId: song.id,
      filePath: '/tmp/mobile-download.mp3',
      storageKind: 'filesystem',
      fileSize: 1000000,
      format: 'mp3',
      bitRate: 320,
      lastAccessedAt: DateTime(2026),
      cacheType: CacheType.permanent,
      downloadStatus: DownloadStatus.complete,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadFolderProblemProvider.overrideWithValue(
              const AsyncData(null),
            ),
            downloadQueueProvider.overrideWithValue(
              const AsyncData(<DownloadQueueTableData>[]),
            ),
            permanentCachedTracksProvider.overrideWithValue(AsyncData([track])),
            downloadRelatedSongsProvider.overrideWith(
              (ref) => Stream.value({song.id: song}),
            ),
            songByIdProvider.overrideWith((ref, id) => Stream.value(song)),
            playerStateProvider.overrideWithValue(_pausedSnapshot(song.id)),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: false,
              viewportSize: const Size(360, 800),
              safePadding: EdgeInsets.zero,
            ),
            child: const DownloadsScreen(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Downloaded'));
    await tester.pumpAndSettle();
    final row = find.byType(AdaptiveTrackRow);
    expect(row, findsOneWidget);
    final bounds = tester.getRect(row);
    expect(bounds.height, lessThan(96));
    expect(tester.widget<AdaptiveTrackRow>(row).actionExtent, 48);
    expect(tester.widget<AdaptiveTrackRow>(row).downloadStatus, isNull);
    expect(find.byIcon(Icons.download_for_offline), findsNothing);
    final delete = find.descendant(of: row, matching: find.byType(IconButton));
    expect(tester.getRect(delete).center.dy, bounds.center.dy);
    expect(tester.getSize(delete), const Size(48, 48));
    expect(find.text('3:43'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  // The body caps at 1200 and centres (U1; Downloads/Search measure).
  for (final (width, capped, rtl) in [
    (1376.0, true, false),
    (1376.0, true, true),
    (1040.0, false, false),
    (600.0, false, false),
  ]) {
    testWidgets('body is ${capped ? 'capped and centred' : 'full width'} at '
        '$width${rtl ? ' rtl' : ''}', (tester) async {
      final size = Size(width, 900);
      setAdaptiveTestViewport(tester, size);
      const song = SongsTableData(
        id: 'cap-song',
        title: 'Capped Song',
        artistName: 'Artist',
        albumName: 'Album',
        duration: 200,
        isProvisional: false,
        isExternal: false,
      );
      final track = CachedTracksTableData(
        songId: song.id,
        filePath: '/tmp/cap-song.mp3',
        storageKind: 'filesystem',
        fileSize: 1000000,
        format: 'mp3',
        bitRate: 320,
        lastAccessedAt: DateTime(2026),
        cacheType: CacheType.permanent,
        downloadStatus: DownloadStatus.complete,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            database,
            overrides: [
              downloadFolderProblemProvider.overrideWithValue(
                const AsyncData(null),
              ),
              downloadQueueProvider.overrideWithValue(
                AsyncData(<DownloadQueueTableData>[
                  DownloadQueueTableData(
                    id: 1,
                    songId: song.id,
                    status: DownloadStatus.downloading,
                    progress: 0.4,
                    addedAt: DateTime(2026),
                    priority: 0,
                    retryCount: 0,
                  ),
                ]),
              ),
              permanentCachedTracksProvider.overrideWithValue(
                AsyncData([track]),
              ),
              downloadRelatedSongsProvider.overrideWith(
                (ref) => Stream.value({song.id: song}),
              ),
              songByIdProvider.overrideWith((ref, id) => Stream.value(song)),
              playerStateProvider.overrideWithValue(_pausedSnapshot('other')),
            ],
          ),
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => Directionality(
              textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
              child: child!,
            ),
            home: AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: false,
                viewportSize: size,
                safePadding: EdgeInsets.zero,
              ),
              child: const DownloadsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      void expectBody(Finder finder) {
        final rect = tester.getRect(finder.first);
        expect(rect.width, capped ? 1200 : width);
        expect(rect.center.dx, closeTo(width / 2, .5));
      }

      // Rows sit inside the page margin (32, 48 from 1280), minus their own 12.
      final measure = capped ? 1200.0 : width;
      final inset = 2 * ((width >= 1280 ? 48.0 : 32.0) - 12);

      // Queue tab: the active-download row and the tab body.
      expectBody(find.byType(TabBarView));
      expect(find.text('Capped Song'), findsOneWidget);
      // From 840 wide the queue is a table whose rows are not ListTiles.
      expectBody(
        width >= 840
            ? find.ancestor(
                of: find.text('Capped Song'),
                matching: find.byType(Material),
              )
            : find.byType(ListTile),
      );
      await tester.tap(find.text('Downloaded'));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byType(AdaptiveTrackRow).first).width,
        measure - inset,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('desktop Downloads combines navigation and search in one strip', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadFolderProblemProvider.overrideWithValue(
              const AsyncData(null),
            ),
            downloadQueueProvider.overrideWithValue(
              const AsyncData(<DownloadQueueTableData>[]),
            ),
            permanentCachedTracksProvider.overrideWithValue(
              const AsyncData(<CachedTracksTableData>[]),
            ),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: true,
              viewportSize: const Size(800, 600),
              safePadding: EdgeInsets.zero,
            ),
            child: const DownloadsScreen(),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey<String>('downloadsDesktopCommandStrip')),
      findsOneWidget,
    );
    expect(find.byType(AppBar), findsNothing);
    expect(find.byType(TabBar), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('desktopDownloadsBackButton')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  // Manage is a drill-in under Download Settings, so the two-pane Settings
  // shows its back control too (the pane root has none).
  for (final desktop in <bool>[true, false]) {
    testWidgets('Manage keeps its back control inside the two-pane Settings '
        '(${desktop ? 'desktop strip' : 'touch app bar'})', (tester) async {
      tester.view.devicePixelRatio = 1;
      final size = desktop ? const Size(1280, 800) : const Size(390, 844);
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final scoped = SettingsPaneScope(
        pageColumn: 900,
        previewColumn: null,
        child: Builder(
          builder: (context) => desktop
              ? const DownloadsScreen()
              : Scaffold(
                  body: TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        // The pushed route sits outside the scope above, so it
                        // carries its own, as the pane does for its pages.
                        builder: (_) => const SettingsPaneScope(
                          pageColumn: 900,
                          previewColumn: null,
                          child: DownloadsScreen(),
                        ),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            database,
            overrides: [
              downloadFolderProblemProvider.overrideWithValue(
                const AsyncData(null),
              ),
              downloadQueueProvider.overrideWithValue(
                const AsyncData(<DownloadQueueTableData>[]),
              ),
              permanentCachedTracksProvider.overrideWithValue(
                const AsyncData(<CachedTracksTableData>[]),
              ),
            ],
          ),
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: desktop,
                viewportSize: size,
                safePadding: EdgeInsets.zero,
              ),
              child: scoped,
            ),
          ),
        ),
      );
      if (!desktop) {
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
      }
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('desktopDownloadsBackButton')),
        desktop ? findsOneWidget : findsNothing,
      );
      expect(find.byType(BackButton), desktop ? findsNothing : findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'desktop downloaded-track menu separates the destructive action',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 700);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      const song = SongsTableData(
        id: 'downloaded-song',
        title: 'Downloaded Song',
        artistName: 'Artist',
        isProvisional: false,
        isExternal: false,
      );
      final track = CachedTracksTableData(
        songId: song.id,
        filePath: '/tmp/downloaded-song.mp3',
        storageKind: 'filesystem',
        fileSize: 1000000,
        format: 'mp3',
        bitRate: 320,
        lastAccessedAt: DateTime(2026),
        cacheType: CacheType.permanent,
        downloadStatus: DownloadStatus.complete,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            database,
            overrides: [
              downloadFolderProblemProvider.overrideWithValue(
                const AsyncData(null),
              ),
              downloadQueueProvider.overrideWithValue(
                const AsyncData(<DownloadQueueTableData>[]),
              ),
              permanentCachedTracksProvider.overrideWithValue(
                AsyncData(<CachedTracksTableData>[track]),
              ),
              downloadRelatedSongsProvider.overrideWith(
                (ref) => Stream.value({song.id: song}),
              ),
              songByIdProvider.overrideWith(
                (ref, songId) => Stream.value(song),
              ),
              playerStateProvider.overrideWithValue(_pausedSnapshot(song.id)),
            ],
          ),
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: true,
                viewportSize: const Size(900, 700),
                safePadding: EdgeInsets.zero,
              ),
              child: const DownloadsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Downloaded'));
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(
        tester.getCenter(find.text(song.title)),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byType(PopupMenuDivider), findsOneWidget);
      // Flutter's menu route renders entries through an internal wrapper;
      // preserve the visible destructive action and its separated grouping
      // without asserting that implementation detail.
      expect(find.text('Remove Download'), findsOneWidget);
    },
  );

  for (final desktop in <bool>[false, true]) {
    testWidgets(
      '${desktop ? 'desktop' : 'mobile'} track menu adds the song to a playlist',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(900, 700));
        const mine = PlaylistsTableData(
          isLocal: false,
          id: 'mine',
          name: 'My Mix',
          owner: 'me',
          songCount: 0,
        );
        registerFallbackValue(mine);
        registerFallbackValue(<String>[]);
        final actions = _MockPlaylistActions();
        when(() => actions.addSongs(any(), any()))
            .thenAnswer((_) async => (added: 1, alreadyThere: 0, failed: 0));
        const song = SongsTableData(
          id: 'pl-song',
          title: 'Playlist Song',
          isProvisional: false,
          isExternal: false,
        );
        final track = CachedTracksTableData(
          songId: song.id,
          filePath: '/tmp/pl-song.mp3',
          storageKind: 'filesystem',
          fileSize: 1000000,
          format: 'mp3',
          bitRate: 320,
          lastAccessedAt: DateTime(2026),
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: withTestDatabase(
              database,
              overrides: [
                downloadFolderProblemProvider.overrideWithValue(
                  const AsyncData(null),
                ),
                downloadQueueProvider.overrideWithValue(
                  const AsyncData(<DownloadQueueTableData>[]),
                ),
                permanentCachedTracksProvider.overrideWithValue(
                  AsyncData([track]),
                ),
                downloadRelatedSongsProvider.overrideWith(
                  (ref) => Stream.value({song.id: song}),
                ),
                songByIdProvider.overrideWith((ref, id) => Stream.value(song)),
                playlistViewerProvider.overrideWithValue('me'),
                playlistActionsProvider.overrideWithValue(actions),
                playlistListProvider.overrideWithValue(
                  const AsyncData(<PlaylistsTableData>[mine]),
                ),
              ],
            ),
            child: MaterialApp(
              theme: testTheme(),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: AdaptiveContextScope(
                adaptiveContext: resolveAdaptiveContext(
                  desktopRuntime: desktop,
                  viewportSize: const Size(900, 700),
                  safePadding: EdgeInsets.zero,
                ),
                child: const DownloadsScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Downloaded'));
        await tester.pumpAndSettle();

        if (desktop) {
          final gesture = await tester.startGesture(
            tester.getCenter(find.text(song.title)),
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryButton,
          );
          await gesture.up();
        } else {
          await tester.longPress(find.text(song.title));
        }
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add to Playlist'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('My Mix'));
        await tester.pumpAndSettle();

        verify(() => actions.addSongs(mine, const <String>['pl-song']))
            .called(1);
      },
    );
  }

  testWidgets('Downloads search empty state can restore the full queue', (
    tester,
  ) async {
    const song = SongsTableData(
      id: 'queued-song',
      title: 'Queued Song',
      artistName: 'Artist',
      isProvisional: false,
      isExternal: false,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadFolderProblemProvider.overrideWithValue(
              const AsyncData(null),
            ),
            downloadQueueProvider.overrideWithValue(
              AsyncData(<DownloadQueueTableData>[
                DownloadQueueTableData(
                  id: 1,
                  songId: song.id,
                  status: DownloadStatus.queued,
                  progress: 0,
                  addedAt: DateTime(2026),
                  priority: 0,
                  retryCount: 0,
                ),
              ]),
            ),
            permanentCachedTracksProvider.overrideWithValue(
              const AsyncData(<CachedTracksTableData>[]),
            ),
            downloadRelatedSongsProvider.overrideWith(
              (ref) => Stream.value({song.id: song}),
            ),
            songByIdProvider.overrideWith((ref, songId) => Stream.value(song)),
            playerStateProvider.overrideWithValue(_pausedSnapshot(song.id)),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const DownloadsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pumpAndSettle();

    expect(find.textContaining('No results for "missing"'), findsOneWidget);
    expect(find.text('Show All'), findsOneWidget);

    await tester.tap(find.text('Show All'));
    await tester.pumpAndSettle();

    expect(find.text(song.title), findsOneWidget);
    expect(find.textContaining('No results for "missing"'), findsNothing);
  });

  group('manual import', () {
    late _FolderService service;
    late ProviderContainer container;

    // Opens Settings with one unmatched file pending, matches it to a song
    // and taps Import, leaving the gated import running.
    Future<void> startManualImport(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1800);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: 'song-1', title: 'unknown'),
      ]);
      service = _FolderService(database)..importGate = Completer<void>();
      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            database,
            overrides: [
              downloadFolderProblemProvider.overrideWithValue(
                const AsyncData(null),
              ),
              downloadServiceProvider.overrideWithValue(service),
              customDownloadFolderEnabledProvider.overrideWithValue(true),
              customDownloadFolderPathProvider.overrideWithValue(
                '/music/navis',
              ),
              downloadQueueProvider.overrideWithValue(
                const AsyncData(<DownloadQueueTableData>[]),
              ),
              permanentCachedTracksProvider.overrideWithValue(
                const AsyncData(<CachedTracksTableData>[]),
              ),
            ],
          ),
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const DownloadSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      container = ProviderScope.containerOf(
        tester.element(find.byType(DownloadSettingsScreen)),
      );
      container
          .read(manualDownloadMatchingProvider.notifier)
          .recordScan(
            const PermanentDownloadImportPreview(
              rootPath: '/music/navis',
              items: <PermanentDownloadImportItem>[
                PermanentDownloadImportItem(
                  relativePath: 'unknown.flac',
                  fileSize: 1,
                  format: 'flac',
                  disposition: PermanentDownloadImportDisposition.unmatched,
                ),
              ],
            ),
            automaticallyImported: 0,
          );
      await openAdvanced(tester);
      final matchingTile = find.widgetWithText(ListTile, 'Manual Matching');
      await tester.scrollUntilVisible(matchingTile, 200);
      await tester.ensureVisible(matchingTile);
      await tester.pumpAndSettle();
      await tester.tap(matchingTile);
      await tester.pumpAndSettle();
      await tester.tap(find.text('unknown.flac'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'unknown'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import 1'));
      await tester.pump();
      await tester.pump();
    }

    testWidgets('says "Importing downloads…" while the import runs', (
      tester,
    ) async {
      await startManualImport(tester);
      expect(find.text('Importing downloads…'), findsOneWidget);
      expect(find.text('Moving downloaded tracks...'), findsNothing);

      service.importGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Importing downloads…'), findsNothing);
      expect(container.read(manualDownloadMatchingProvider).pendingCount, 0);
    });

    testWidgets('marks files imported even if the page was left mid-import', (
      tester,
    ) async {
      await startManualImport(tester);
      // Leave the page (it is disposed) while the import is still running.
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .pushReplacement(
              MaterialPageRoute<void>(builder: (_) => const SizedBox()),
            ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DownloadSettingsScreen), findsNothing);

      service.importGate!.complete();
      await tester.pumpAndSettle();

      expect(container.read(manualDownloadMatchingProvider).pendingCount, 0);
    });
  });

  testWidgets('turning off the custom folder asks first', (tester) async {
    final service = _MockDownloadService();
    when(
      () => service.configureCustomDownloadFolder(
        enabled: any(named: 'enabled'),
        path: any(named: 'path'),
      ),
    ).thenAnswer((_) async {});
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadFolderProblemProvider.overrideWithValue(
              const AsyncData(null),
            ),
            downloadServiceProvider.overrideWithValue(service),
            customDownloadFolderEnabledProvider.overrideWithValue(true),
            customDownloadFolderPathProvider.overrideWithValue('/music/Navis'),
            downloadQueueProvider.overrideWithValue(
              const AsyncData(<DownloadQueueTableData>[]),
            ),
            permanentCachedTracksProvider.overrideWithValue(
              const AsyncData(<CachedTracksTableData>[]),
            ),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: false,
              viewportSize: const Size(800, 600),
              safePadding: EdgeInsets.zero,
            ),
            child: const DownloadSettingsScreen(),
          ),
        ),
      ),
    );
    final folderSwitch = find.widgetWithText(SwitchListTile, 'Custom Folder');
    await tester.pumpAndSettle();
    await openAdvanced(tester);
    await tester.scrollUntilVisible(folderSwitch, 200);
    await tester.ensureVisible(folderSwitch);
    await tester.pumpAndSettle();

    await tester.tap(folderSwitch);
    await tester.pumpAndSettle();
    expect(find.text('Turn Off Custom Folder?'), findsOneWidget);
    expect(
      find.textContaining('Files in this folder stay where they are'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    verifyNever(
      () => service.configureCustomDownloadFolder(
        enabled: any(named: 'enabled'),
        path: any(named: 'path'),
      ),
    );

    await tester.tap(folderSwitch);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Turn Off'));
    await tester.pumpAndSettle();
    verify(() => service.configureCustomDownloadFolder(enabled: false))
        .called(1);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }
  }

  Widget mobileDownloads(
    List<Object> overrides, {
    Widget home = const DownloadsScreen(),
    DownloadFolderProblem? folderProblem,
  }) => ProviderScope(
    overrides: withTestDatabase(
      database,
      overrides: [
        downloadFolderProblemProvider.overrideWithValue(
          AsyncData(folderProblem),
        ),
        ...overrides.cast(),
      ],
    ),
    child: MaterialApp(
      theme: testTheme(),
      localizationsDelegates: navisLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AdaptiveContextScope(
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: false,
          viewportSize: const Size(800, 1200),
          safePadding: EdgeInsets.zero,
        ),
        child: home,
      ),
    ),
  );

  // The phone's search field is the dock card (downloads_dock_search_test.dart),
  // which takes the shell's slot, so no list scrolls under it any more.

  testWidgets('download settings save the quality, format and concurrency', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1200);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });
    final service = _MockDownloadService();
    when(() => service.setMaxConcurrentDownloads(any()))
        .thenAnswer((_) async {});
    await tester.pumpWidget(
      mobileDownloads([
        downloadServiceProvider.overrideWithValue(service),
        downloadQueueProvider.overrideWithValue(
          const AsyncData(<DownloadQueueTableData>[]),
        ),
        permanentCachedTracksProvider.overrideWithValue(
          const AsyncData(<CachedTracksTableData>[]),
        ),
      ], home: const DownloadSettingsScreen()),
    );
    await settle(tester);

    expect(find.text('Quality'), findsOneWidget);
    expect(find.text('Ask Every Time'), findsOneWidget);

    Future<void> pick(String rowKey, String optionKey) async {
      await tester.tap(find.byKey(ValueKey<String>(rowKey)));
      await settle(tester);
      await tester.tap(find.byKey(ValueKey<String>(optionKey)));
      await settle(tester);
    }

    await pick('downloadQualityMode', 'download-quality-192');
    var preference = (await tester.runAsync(
      () => database.appSettingsDao.getDownloadQualityPreference(),
    ))!;
    expect(preference.mode, DownloadQualityMode.transcode);
    expect(preference.bitRate, 192);
    // Choosing here answers the one-time question.
    expect(preference.prompted, isTrue);

    await pick('downloadFormat', 'download-format-opus');
    preference = (await tester.runAsync(
      () => database.appSettingsDao.getDownloadQualityPreference(),
    ))!;
    expect(preference.format, 'opus');
    expect(find.text('192 kbps OPUS'), findsOneWidget);

    await pick('downloadQualityMode', 'download-quality-original');
    preference = (await tester.runAsync(
      () => database.appSettingsDao.getDownloadQualityPreference(),
    ))!;
    expect(preference.mode, DownloadQualityMode.original);
    // Original files are never transcoded: the format row is inert.
    expect(
      tester
          .widgetList<IgnorePointer>(
            find.descendant(
              of: find.byKey(const ValueKey<String>('downloadFormat')),
              matching: find.byType(IgnorePointer),
            ),
          )
          .any((w) => w.ignoring),
      isTrue,
    );

    // The concurrent-downloads slider lives in the Advanced group.
    await tester.scrollUntilVisible(find.text('Advanced'), 200);
    await tester.tap(find.text('Advanced'));
    await settle(tester);
    expect(find.textContaining('2 downloads at a time'), findsOneWidget);
    final slider = find.byKey(
      const ValueKey<String>('downloadsConcurrentSlider'),
    );
    await tester.scrollUntilVisible(slider, 200);
    await tester.drag(slider, const Offset(400, 0));
    await settle(tester);
    verify(() => service.setMaxConcurrentDownloads(4)).called(1);
  });

  group('Missing Artwork and Lyrics', () {
    const gaps = DownloadMetadataGaps(
      songsMissingLyrics: [
        (
          songId: 's1',
          title: 'Silent Song',
          artist: 'Quiet Artist',
          artists: [
            ArtistRef(id: '1', name: 'Quiet Artist'),
            ArtistRef(id: '2', name: 'Second'),
          ],
          album: 'Hush',
          albumId: 'al1',
          coverArt: 'c1',
          hasSyncedLyrics: false,
          hasPlainLyrics: false,
          lyricsCache: null,
        ),
        (
          songId: 's2',
          title: 'Wordless',
          artist: null,
          artists: null,
          album: null,
          albumId: null,
          coverArt: null,
          hasSyncedLyrics: false,
          hasPlainLyrics: false,
          lyricsCache: null,
        ),
      ],
      albumsMissingArtwork: [
        (albumId: 'al1', coverArt: 'c1', name: 'Hush', artist: 'Quiet Artist'),
      ],
      totalSongs: 5,
      totalAlbums: 3,
    );
    const none = DownloadMetadataGaps(
      songsMissingLyrics: [],
      albumsMissingArtwork: [],
      totalSongs: 5,
      totalAlbums: 3,
    );

    late StreamController<BackfillProgress> progress;
    late _MockDownloadService service;
    var gapBuilds = 0;

    setUp(() {
      progress = StreamController<BackfillProgress>();
      service = _MockDownloadService();
      gapBuilds = 0;
    });
    tearDown(() {
      unawaited(progress.close());
    });

    Future<void> openSettings(
      WidgetTester tester,
      Future<DownloadMetadataGaps> Function() load, {
      BackfillProgress initial = const BackfillProgress(),
      bool hasApiClient = true,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 2400);
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
      });
      progress.add(initial);
      await tester.pumpWidget(
        mobileDownloads([
          downloadServiceProvider.overrideWithValue(service),
          subsonicApiProvider.overrideWithValue(
            hasApiClient ? _MockDownloadApi() : null,
          ),
          downloadMetadataGapsProvider.overrideWith((ref) {
            gapBuilds++;
            return load();
          }),
          downloadBackfillProgressProvider.overrideWith(
            (ref) => progress.stream,
          ),
          downloadQueueProvider.overrideWithValue(
            const AsyncData(<DownloadQueueTableData>[]),
          ),
          permanentCachedTracksProvider.overrideWithValue(
            const AsyncData(<CachedTracksTableData>[]),
          ),
        ], home: const DownloadSettingsScreen()),
      );
      await settle(tester);
      await openAdvanced(tester);
      await settle(tester);
    }

    Finder backfillButton() =>
        find.widgetWithText(FilledButton, 'Backfill Now');

    testWidgets('shows counts and opens the song and album lists', (
      tester,
    ) async {
      await openSettings(tester, () async => gaps);

      expect(find.text('Missing Artwork and Lyrics'), findsOneWidget);
      expect(find.text('2 songs without lyrics'), findsOneWidget);
      expect(find.text('1 album without artwork'), findsOneWidget);

      await tester.tap(find.text('2 songs without lyrics'));
      await settle(tester);
      expect(find.text('Silent Song'), findsOneWidget);
      expect(find.text('Quiet Artist \u2022 Second'), findsOneWidget);
      expect(find.text('Wordless'), findsOneWidget);
      await tester.pageBack();
      await settle(tester);

      await tester.tap(find.text('1 album without artwork'));
      await settle(tester);
      expect(find.text('Hush'), findsOneWidget);
      expect(find.text('Quiet Artist'), findsOneWidget);
    });

    testWidgets('says nothing is missing when both counts are zero', (
      tester,
    ) async {
      await openSettings(tester, () async => none);

      expect(find.text('Nothing Missing'), findsOneWidget);
      expect(find.textContaining('without lyrics'), findsNothing);
      expect(find.textContaining('without artwork'), findsNothing);
    });

    testWidgets('a pending gaps load shows a quiet loading row', (
      tester,
    ) async {
      final load = Completer<DownloadMetadataGaps>();
      await openSettings(tester, () => load.future);
      expect(find.text('Loading…'), findsOneWidget);
      expect(find.text('Nothing Missing'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      load.complete(none);
      await settle(tester);
      expect(find.text('Nothing Missing'), findsOneWidget);
      expect(find.text('Loading…'), findsNothing);
    });

    testWidgets('signed out or no API client disables Backfill now', (
      tester,
    ) async {
      await openSettings(tester, () async => gaps, hasApiClient: false);
      expect(tester.widget<FilledButton>(backfillButton()).onPressed, isNull);
      verifyNever(() => service.runBackfillNow());
    });

    testWidgets('an offline block keeps Backfill now available for retry', (
      tester,
    ) async {
      when(() => service.runBackfillNow()).thenAnswer((_) async {});
      await openSettings(
        tester,
        () async => gaps,
        initial: const BackfillProgress(
          blockedReason: BackfillBlockedReason.offline,
        ),
      );
      expect(
        tester.widget<FilledButton>(backfillButton()).onPressed,
        isNotNull,
      );
      await tester.tap(backfillButton());
      verify(() => service.runBackfillNow()).called(1);
    });

    testWidgets('a failed gaps load stays quiet', (tester) async {
      await openSettings(tester, () async => throw StateError('disk'));

      expect(find.text('Missing Artwork and Lyrics'), findsOneWidget);
      expect(
        find.text("Couldn't check missing artwork and lyrics"),
        findsOneWidget,
      );
      expect(find.textContaining('without lyrics'), findsNothing);
      expect(find.text('Nothing Missing'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('Backfill now runs once, shows progress and refreshes', (
      tester,
    ) async {
      final run = Completer<void>();
      when(() => service.runBackfillNow()).thenAnswer((_) => run.future);
      await openSettings(tester, () async => gaps);
      expect(gapBuilds, 1);
      expect(
        tester.widget<FilledButton>(backfillButton()).onPressed,
        isNotNull,
      );

      await tester.tap(backfillButton());
      progress.add(
        const BackfillProgress(phase: BackfillPhase.lyrics, done: 3, total: 7),
      );
      await settle(tester);

      verify(() => service.runBackfillNow()).called(1);
      expect(tester.widget<FilledButton>(backfillButton()).onPressed, isNull);
      expect(find.text('Finding lyrics'), findsOneWidget);
      expect(find.text('3 of 7'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      run.complete();
      progress.add(
        const BackfillProgress(
          lastResult: (lyricsResolved: 2, artworkStored: 1),
        ),
      );
      await settle(tester);

      expect(gapBuilds, 2);
      expect(
        tester.widget<FilledButton>(backfillButton()).onPressed,
        isNotNull,
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    test('countdown scheduling belongs to progress subscription, outside build', () {
      final source = File(
        'lib/src/features/downloads/presentation/download_missing_section.dart',
      ).readAsStringSync();
      final build = source.substring(source.indexOf('Widget build('));
      expect(build, isNot(contains('_syncCountdown(')));
    });

    testWidgets('lyrics cooldown shows a live resume countdown', (
      tester,
    ) async {
      var now = DateTime.utc(2026, 10, 18);
      final deadline = now.add(const Duration(seconds: 65));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            downloadMetadataGapsProvider.overrideWith((ref) async => gaps),
            subsonicApiProvider.overrideWithValue(_MockDownloadApi()),
            downloadBackfillProgressProvider.overrideWith(
              (ref) => Stream.value(
                BackfillProgress(
                  blockedReason: BackfillBlockedReason.rateLimited,
                  resumeAt: deadline,
                ),
              ),
            ),
          ],
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: DownloadMissingSection(now: () => now)),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Lyrics paused, resuming in 1:05'), findsOneWidget);
      now = now.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Lyrics paused, resuming in 1:04'), findsOneWidget);
      now = deadline.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Lyrics paused, resuming in 0:00'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    for (final (reason, text) in [
      (BackfillBlockedReason.offline, 'Offline'),
      (BackfillBlockedReason.wifiOnly, 'Waiting for Wi-Fi'),
      (BackfillBlockedReason.rateLimited, 'Lyrics paused, resuming in'),
    ]) {
      testWidgets('shows the $reason reason', (tester) async {
        await openSettings(
          tester,
          () async => gaps,
          initial: BackfillProgress(blockedReason: reason),
        );

        expect(find.textContaining(text), findsOneWidget);
      });
    }
  });

  testWidgets('the queue pauses, resumes and cancels through the service', (
    tester,
  ) async {
    final service = _MockDownloadService();
    when(() => service.setPaused(paused: any(named: 'paused')))
        .thenAnswer((_) async {});
    when(() => service.cancelQueueItem(any())).thenAnswer((_) async {});
    const song = SongsTableData(
      id: 'song-1',
      title: 'Queued Song',
      artistName: 'Artist',
      isProvisional: false,
      isExternal: false,
    );
    Widget build({required bool paused}) => mobileDownloads([
      downloadServiceProvider.overrideWithValue(service),
      downloadsPausedProvider.overrideWithValue(AsyncData(paused)),
      downloadQueueProvider.overrideWithValue(
        AsyncData(<DownloadQueueTableData>[
          DownloadQueueTableData(
            id: 7,
            songId: song.id,
            status: DownloadStatus.downloading,
            progress: 0,
            addedAt: DateTime(2026),
            priority: 0,
            retryCount: 0,
          ),
        ]),
      ),
      permanentCachedTracksProvider.overrideWithValue(
        const AsyncData(<CachedTracksTableData>[]),
      ),
      downloadRelatedSongsProvider.overrideWith(
        (ref) => Stream.value({song.id: song}),
      ),
      songByIdProvider.overrideWith((ref, songId) => Stream.value(song)),
    ]);

    await tester.pumpWidget(build(paused: false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // A transfer without a known length shows an indeterminate bar.
    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, isNull);
    expect(
      find.byKey(const ValueKey<String>('downloadsPausedBanner')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('downloadsPauseToggle')),
    );
    await tester.pump();
    verify(() => service.setPaused(paused: true)).called(1);

    await tester.tap(find.byTooltip('Cancel Download'));
    await tester.pump();
    verify(() => service.cancelQueueItem(7)).called(1);

    await tester.pumpWidget(build(paused: true));
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('downloadsPausedBanner')),
      findsOneWidget,
    );
    // The paused card offers Resume next to the toolbar toggle.
    await tester.tap(
      find.byKey(const ValueKey<String>('downloadsPausedResume')),
    );
    await tester.pump();
    verify(() => service.setPaused(paused: false)).called(1);
    await tester.tap(
      find.byKey(const ValueKey<String>('downloadsPauseToggle')),
    );
    await tester.pump();
    verify(() => service.setPaused(paused: false)).called(1);
  });

  for (final (problem, buttons) in [
    (
      DownloadFolderProblem.inaccessible,
      ['Use App Storage', 'Choose folder', 'Try Again'],
    ),
    (DownloadFolderProblem.serverRefused, ['Try Again']),
  ]) {
    testWidgets('a held queue (${problem.name}): large text wraps', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(360, 800));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(
        mobileDownloads([
          downloadServiceProvider.overrideWithValue(_MockDownloadService()),
          downloadsPausedProvider.overrideWithValue(const AsyncData(false)),
          downloadQueueProvider.overrideWithValue(
            AsyncData(<DownloadQueueTableData>[
              DownloadQueueTableData(
                id: 7,
                songId: 'song-1',
                status: DownloadStatus.failed,
                progress: 0,
                addedAt: DateTime(2026),
                priority: 0,
                retryCount: 3,
              ),
            ]),
          ),
          permanentCachedTracksProvider.overrideWithValue(
            const AsyncData(<CachedTracksTableData>[]),
          ),
          downloadRelatedSongsProvider.overrideWith(
            (ref) => Stream.value(const <String, SongsTableData>{}),
          ),
          songByIdProvider.overrideWith((ref, songId) => Stream.value(null)),
        ], folderProblem: problem),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final label in buttons) {
        await tester.ensureVisible(find.text(label));
        await tester.pump();
        expect(find.text(label).hitTestable(), findsOneWidget);
        expect(tester.getRect(find.text(label)).right, lessThanOrEqualTo(360));
      }
      // What is below the fold is announced by a scrollbar that stays.
      expect(
        tester
            .widget<Scrollbar>(
              find.ancestor(
                of: find.byKey(const ValueKey('downloadsFolderHoldBanner')),
                matching: find.byType(Scrollbar),
              ),
            )
            .thumbVisibility,
        isTrue,
      );
      // The tabs keep their place under the banner.
      expect(
        find.byKey(const ValueKey<String>('downloadsClear')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Retry on a failed row tries a held folder again', (
    tester,
  ) async {
    final service = _MockDownloadService();
    when(service.refreshDownloadFolder).thenAnswer((_) async {});
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            downloadServiceProvider.overrideWithValue(service),
            songByIdProvider.overrideWith((ref, songId) => Stream.value(null)),
            playerStateProvider.overrideWithValue(
              const PlaybackSnapshot.idle(),
            ),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: DownloadQueueItemTile(
              item: DownloadQueueTableData(
                id: 7,
                songId: 'song-1',
                status: DownloadStatus.failed,
                progress: 0,
                addedAt: DateTime(2026),
                priority: 0,
                retryCount: 3,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Retry Failed'));
    await tester.pumpAndSettle();
    verify(service.refreshDownloadFolder).called(1);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 1));
  });

  for (final paused in <bool>[false, true]) {
    testWidgets('the queue action buttons share one height on a narrow phone '
        '(${paused ? 'paused' : 'running'})', (tester) async {
      setAdaptiveTestViewport(tester, const Size(360, 640));
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final service = _MockDownloadService();
      when(() => service.clearQueue()).thenAnswer((_) async {});
      const song = SongsTableData(
        id: 'song-1',
        title: 'Queued Song',
        artistName: 'Artist',
        isProvisional: false,
        isExternal: false,
      );
      await tester.pumpWidget(
        mobileDownloads([
          downloadServiceProvider.overrideWithValue(service),
          downloadsPausedProvider.overrideWithValue(AsyncData(paused)),
          downloadQueueProvider.overrideWithValue(
            AsyncData(<DownloadQueueTableData>[
              DownloadQueueTableData(
                id: 7,
                songId: song.id,
                status: DownloadStatus.failed,
                progress: 0,
                addedAt: DateTime(2026),
                priority: 0,
                retryCount: 3,
              ),
            ]),
          ),
          permanentCachedTracksProvider.overrideWithValue(
            const AsyncData(<CachedTracksTableData>[]),
          ),
          downloadRelatedSongsProvider.overrideWith(
            (ref) => Stream.value({song.id: song}),
          ),
          songByIdProvider.overrideWith((ref, songId) => Stream.value(song)),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final buttons = <Finder>[
        find.byKey(const ValueKey<String>('downloadsPauseToggle')),
        find.byKey(const ValueKey<String>('downloadsRetryAll')),
        find.byKey(const ValueKey<String>('downloadsClear')),
      ];
      for (final label in <String>[
        paused ? 'Resume' : 'Pause',
        'Retry',
        'Clear',
      ]) {
        // The paused card repeats Resume beside the toolbar toggle.
        expect(
          find.text(label),
          findsNWidgets(paused && label == 'Resume' ? 2 : 1),
        );
      }
      expect(find.byTooltip('Retry All Failed Downloads'), findsOneWidget);
      expect(find.byTooltip('Clear Queue'), findsOneWidget);
      final sizes = buttons.map(tester.getSize).toList();
      expect(sizes.map((s) => s.height).toSet(), hasLength(1));
      expect(sizes.map((s) => s.width).toSet(), hasLength(1));
      for (final button in buttons) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(of: button, matching: find.byType(RichText)).last,
        );
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(
            baseOffset: 0,
            extentOffset: paragraph.text.toPlainText().length,
          ),
        );
        expect(boxes, hasLength(1));
      }
      expect(tester.takeException(), isNull);

      // Retry All is the user's repair of a held folder too.
      when(service.refreshDownloadFolder).thenAnswer((_) async {});
      await tester.tap(find.byKey(const ValueKey<String>('downloadsRetryAll')));
      await tester.pump();
      verify(service.refreshDownloadFolder).called(1);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 1));
    });
  }
}

class _MockDownloadService extends Mock implements DownloadService;

PlaybackSnapshot _pausedSnapshot(String songId) {
  return PlaybackSnapshot(
    queueSongIds: <String>[songId],
    currentSongId: songId,
    currentIndex: 0,
    playing: false,
    processingState: AudioProcessingState.ready,
    position: Duration.zero,
    duration: const Duration(minutes: 3),
    bufferedPosition: Duration.zero,
    shuffleMode: AudioServiceShuffleMode.none,
    repeatMode: AudioServiceRepeatMode.none,
  );
}

class _FakeFilePicker extends FilePickerPlatform {
  new(this.path);

  final String? path;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    AndroidOptions androidOptions = const AndroidOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => path;
}

/// Stands in for the folder steps of [DownloadService], saving the folder in
/// the test database as the real service does.
class _FolderService extends Fake implements DownloadService {
  new(this.database);

  final NavisDatabase database;
  final List<String> calls = <String>[];
  final Completer<void> previewGate = Completer<void>();
  Completer<void>? importGate;

  @override
  Future<PermanentDownloadImportPreview> previewCustomDownloadFolder(
    String path,
  ) async {
    calls.add('preview $path');
    await previewGate.future;
    return PermanentDownloadImportPreview(
      rootPath: path,
      items: const <PermanentDownloadImportItem>[
        PermanentDownloadImportItem(
          relativePath: 'unknown.flac',
          fileSize: 1,
          format: 'flac',
          disposition: PermanentDownloadImportDisposition.unmatched,
        ),
      ],
    );
  }

  @override
  Future<void> configureCustomDownloadFolder({
    required bool enabled,
    String? path,
  }) async {
    calls.add('configure $enabled $path');
    await database.appSettingsDao.updateCustomDownloadFolderPath(path);
    await database.appSettingsDao.updateCustomDownloadFolderEnabled(
      enabled: enabled,
    );
  }

  @override
  Future<PermanentDownloadImportResult> importCustomDownloadFolder(
    PermanentDownloadImportPreview preview, {
    Map<String, String> manualSongIds = const <String, String>{},
    bool includeRecognized = true,
  }) async {
    calls.add('import ${preview.rootPath}');
    await importGate?.future;
    return const PermanentDownloadImportResult(
      importedCount: 0,
      skippedCount: 0,
    );
  }
}

class _MockPlaylistActions extends Mock implements PlaylistActions {}

class _MockDownloadDio extends Mock implements Dio;

class _MockDownloadCacheManager extends Mock implements BaseCacheManager;

class _MockDownloadApi extends Mock implements SubsonicApiClient;
