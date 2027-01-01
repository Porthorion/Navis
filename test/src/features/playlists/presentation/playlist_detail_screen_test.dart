import 'dart:async';

import 'package:flutter/gestures.dart' show kSecondaryButton;

import '../../../../helpers/dock_inset_probe.dart';

import 'package:material_ui/material_ui.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/features/library/presentation/detail_load_states.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/common_widgets/track_list_tile.dart';
import 'package:navis/src/api/models/playlist.dart';
import 'package:navis/src/api/models/song.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/playlist_detail_screen.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/playlist_detail_pump.dart';
import '../../../../helpers/profile_keys.dart';
import '../../../../helpers/queue_replace_spy.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

const _playlistId = 'playlist-detail-test';

const _playlist = PlaylistsTableData(
  isLocal: false,
  id: _playlistId,
  name: 'A deliberately long desktop playlist title',
  owner: 'Navis',
);

class _MockPlaylistActions extends Mock implements PlaylistActions;

class _MockApi extends Mock with ProfileKeys implements SubsonicApiClient;

class _RecordingSync extends LibrarySyncController {
  final targets = <LibrarySyncTarget>[];

  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> requestTarget(
    LibrarySyncTarget target, {
    bool requireFresh = false,
  }) async {
    targets.add(target);
    return const LibrarySyncState.idle();
  }
}

/// Answers every request with [result], as a server that did not respond.
class _ResultSync extends LibrarySyncController {
  _ResultSync(this.result);

  final LibrarySyncState result;

  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> requestTarget(
    LibrarySyncTarget target, {
    bool requireFresh = false,
  }) async => result;
}

const _twoSongs = <SongsTableData>[
  SongsTableData(
    id: 'playlist-1',
    title: 'First song',
    track: 7,
    isProvisional: false,
    isExternal: false,
  ),
  SongsTableData(
    id: 'playlist-2',
    title: 'Second song',
    track: 8,
    isProvisional: false,
    isExternal: false,
  ),
];

/// Pumps the mobile detail screen for [playlist] as seen by [viewer].
Future<AppNoticeController> _pumpEditableDetail(
  WidgetTester tester,
  PlaylistsTableData playlist, {
  String? viewer,
  required PlaylistActions actions,
  bool desktop = false,
  List<SongsTableData> songs = _twoSongs,
}) => pumpPlaylistDetail(
  tester,
  playlist,
  songs,
  viewer: viewer,
  actions: actions,
  desktop: desktop,
);

/// Pumps the phone detail screen of a server playlist whose stored rows are
/// [songs] and whose server hydration is [sync]. Never settles: a loading
/// view animates forever.
///
/// With [result], the real hydration provider runs against a controller that
/// answers with it, instead of the [sync] override.
Future<ProviderContainer> _pumpWithSync(
  WidgetTester tester, {
  Future<void> Function()? sync,
  LibrarySyncState? result,
  List<SongsTableData> songs = const <SongsTableData>[],
}) async {
  setAdaptiveTestViewport(tester, const Size(390, 844));
  final database = createTestDatabase();
  addTearDown(database.close);
  await tester.pumpWidget(
    ProviderScope(
      overrides: withTestDatabase(
        database,
        overrides: [
          playlistByIdProvider(_playlistId)
              .overrideWith((ref) => Stream.value(_playlist)),
          playlistSongsProvider(_playlistId)
              .overrideWith((ref) => Stream.value(songs)),
          if (result == null)
            playlistDetailSyncProvider(_playlistId)
                .overrideWith((ref) => sync!())
          else
            librarySyncControllerProvider.overrideWith(
              () => _ResultSync(result),
            ),
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          songDownloadStateProvider.overrideWith(
            (ref, songId) => SongDownloadState.none,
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
          child: const PlaylistDetailScreen(playlistId: _playlistId),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  if (result != null) {
    // The real provider reads the database, which needs real time between
    // the fake-async steps that continue it.
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }
  return ProviderScope.containerOf(
    tester.element(find.byType(PlaylistDetailScreen)),
  );
}

/// Replaces the page while its action still runs.
Future<void> _leavePage(WidgetTester tester) async {
  unawaited(
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .pushReplacement(
          MaterialPageRoute<void>(builder: (_) => const SizedBox()),
        ),
  );
  await tester.pumpAndSettle();
  expect(find.byType(PlaylistDetailScreen), findsNothing);
}

void main() {
  for (final size in dockProbeSizes)
    testWidgets('playlist pads for the floating dock @${size.width.toInt()}', (
      tester,
    ) async {
      await expectPageScrollsUnderDock(
        tester,
        () => _pumpWithSync(
          tester,
          songs: <SongsTableData>[for (var i = 0; i < 12; i++) ..._twoSongs],
        ),
        size: size,
      );
    });

  setUpAll(() {
    registerFallbackValue(_playlist);
    registerFallbackValue(<String>[]);
  });

  group('while the server playlist hydrates', () {
    testWidgets('empty stored rows show loading, not the empty state', (
      tester,
    ) async {
      final sync = Completer<void>();
      await _pumpWithSync(tester, sync: () => sync.future);

      expect(find.text('No Tracks'), findsNothing);
      expect(find.byType(DetailTrackListOutline), findsOneWidget);

      // Hydration finishes with nothing: now it is genuinely empty.
      sync.complete();
      await tester.pumpAndSettle();
      expect(find.text('No Tracks'), findsOneWidget);
      expect(find.byType(DetailTrackListOutline), findsNothing);
    });

    testWidgets('a loaded empty playlist shows the empty state', (
      tester,
    ) async {
      await _pumpWithSync(tester, sync: () async {});
      await tester.pumpAndSettle();
      expect(find.text('No Tracks'), findsOneWidget);
    });

    testWidgets('a failed hydration with no rows shows the load error', (
      tester,
    ) async {
      await _pumpWithSync(tester, sync: () async => throw StateError('boom'));
      await tester.pumpAndSettle();
      expect(find.text('Failed to load playlist'), findsOneWidget);
      expect(find.text('No Tracks'), findsNothing);
    });

    testWidgets('a refresh keeps shown rows and the loaded empty state', (
      tester,
    ) async {
      var pending = false;
      final refresh = Completer<void>();
      final container = await _pumpWithSync(
        tester,
        sync: () => pending ? refresh.future : Future<void>.value(),
        songs: _twoSongs,
      );
      await tester.pumpAndSettle();
      pending = true;
      container.invalidate(playlistDetailSyncProvider(_playlistId));
      await tester.pump();
      expect(find.text('First song'), findsOneWidget);
      expect(find.byType(DetailTrackListOutline), findsNothing);
      refresh.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('refreshing a loaded empty playlist does not flash loading', (
      tester,
    ) async {
      var pending = false;
      final refresh = Completer<void>();
      final container = await _pumpWithSync(
        tester,
        sync: () => pending ? refresh.future : Future<void>.value(),
      );
      await tester.pumpAndSettle();
      expect(find.text('No Tracks'), findsOneWidget);
      pending = true;
      container.invalidate(playlistDetailSyncProvider(_playlistId));
      await tester.pump();
      expect(find.text('No Tracks'), findsOneWidget);
      expect(find.byType(DetailTrackListOutline), findsNothing);
      refresh.complete();
      await tester.pumpAndSettle();
    });
    for (final status in <LibrarySyncStatus>[
      LibrarySyncStatus.deferred,
      LibrarySyncStatus.cancelled,
      LibrarySyncStatus.failed,
    ]) {
      testWidgets('a $status result with no rows shows the error and Retry', (
        tester,
      ) async {
        await _pumpWithSync(
          tester,
          result: LibrarySyncState(
            status: status,
            stage: LibrarySyncStage.completed,
            // A silent lock timeout is as unanswered as the rest.
            failureCategory: status == LibrarySyncStatus.failed
                ? 'databaseBusy'
                : null,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Failed to load playlist'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
        expect(find.text('No Tracks'), findsNothing);
      });
    }

    testWidgets('a deferred result with stored rows keeps showing them', (
      tester,
    ) async {
      await _pumpWithSync(
        tester,
        result: const LibrarySyncState(
          status: LibrarySyncStatus.deferred,
          stage: LibrarySyncStage.completed,
        ),
        songs: _twoSongs,
      );
      await tester.pumpAndSettle();
      expect(find.text('First song'), findsOneWidget);
      expect(find.text('Failed to load playlist'), findsNothing);
    });

    testWidgets('a failed hydration with stored rows shows them, no error', (
      tester,
    ) async {
      await _pumpWithSync(
        tester,
        sync: () async => throw StateError('boom'),
        songs: _twoSongs,
      );
      await tester.pumpAndSettle();
      expect(find.text('First song'), findsOneWidget);
      expect(find.text('Failed to load playlist'), findsNothing);
    });

    testWidgets('Retry hydrates again and shows the answer', (tester) async {
      var serverUp = false;
      var calls = 0;
      await _pumpWithSync(
        tester,
        sync: () async {
          calls++;
          if (!serverUp) throw StateError('boom');
        },
      );
      await tester.pumpAndSettle();
      expect(find.text('Failed to load playlist'), findsOneWidget);
      final before = calls;
      serverUp = true;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(calls, before + 1);
      expect(find.text('Failed to load playlist'), findsNothing);
      expect(find.text('No Tracks'), findsOneWidget);
    });

    testWidgets('no answer within the timeout offers Retry', (tester) async {
      final sync = Completer<void>();
      await _pumpWithSync(tester, sync: () => sync.future);
      expect(find.byType(DetailTrackListOutline), findsOneWidget);

      await tester.pump(kDetailHydrationTimeout);
      expect(find.text('Failed to load playlist'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.byType(DetailTrackListOutline), findsNothing);

      // Retry waits again, with the outline.
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(DetailTrackListOutline), findsOneWidget);
      expect(find.text('Failed to load playlist'), findsNothing);
      sync.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('a late answer after the timeout fills the page', (
      tester,
    ) async {
      final sync = Completer<void>();
      await _pumpWithSync(tester, sync: () => sync.future);
      await tester.pump(kDetailHydrationTimeout);
      expect(find.text('Failed to load playlist'), findsOneWidget);
      sync.complete();
      await tester.pumpAndSettle();
      expect(find.text('Failed to load playlist'), findsNothing);
      expect(find.text('No Tracks'), findsOneWidget);
    });

    testWidgets('the loading outline is announced as a live region', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pumpWithSync(tester, sync: () => Completer<void>().future);
      final node = tester.getSemantics(find.bySemanticsLabel('Loading…'));
      expect(node.flagsCollection.isLiveRegion, isTrue);
      handle.dispose();
    });
  });

  for (final albumQueue in <bool>[true, false]) {
    for (final fromMenu in <bool>[false, true]) {
      testWidgets(
        'playlist ${fromMenu ? 'Play now menu' : 'row tap'} with Album Queue '
        '${albumQueue ? 'on' : 'off'}',
        (tester) async {
          setAdaptiveTestViewport(tester, const Size(390, 844));
          final database = createTestDatabase();
          addTearDown(database.close);
          const songs = <SongsTableData>[
            SongsTableData(
              id: 'playlist-1',
              title: 'First song',
              isProvisional: false,
              isExternal: false,
            ),
            SongsTableData(
              id: 'playlist-2',
              title: 'Second song',
              isProvisional: false,
              isExternal: false,
            ),
            SongsTableData(
              id: 'playlist-3',
              title: 'Third song',
              isProvisional: false,
              isExternal: false,
            ),
          ];
          await tester.pumpWidget(
            ProviderScope(
              overrides: withTestDatabase(
                database,
                overrides: [
                  albumQueueEnabledProvider.overrideWithValue(albumQueue),
                  queueProvider.overrideWith(QueueReplaceSpy.new),
                  playlistByIdProvider(_playlistId)
                      .overrideWith((ref) => Stream.value(_playlist)),
                  playlistSongsProvider(_playlistId)
                      .overrideWith((ref) => Stream.value(songs)),
                  playlistDetailSyncProvider(_playlistId)
                      .overrideWith((ref) async {}),
                  appSettingsProvider.overrideWithValue(
                    const AsyncData(AppSettingsModel.defaults()),
                  ),
                  songDownloadStateProvider.overrideWith(
                    (ref, songId) => SongDownloadState.none,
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
                  child: const PlaylistDetailScreen(playlistId: _playlistId),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final queue = ProviderScope.containerOf(
            tester.element(find.byType(PlaylistDetailScreen)),
          ).read(queueProvider.notifier) as QueueReplaceSpy;

          if (fromMenu) {
            await tester.longPress(find.text('Second song'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Play Now'));
          } else {
            await tester.tap(find.text('Second song'));
          }
          await tester.pumpAndSettle();

          // Song-menu playback retains its whole-playlist behavior.
          final queueAll = fromMenu || albumQueue;
          expect(
            queue.lastReplaceIds,
            queueAll
                ? <String>['playlist-1', 'playlist-2', 'playlist-3']
                : <String>['playlist-2'],
          );
          expect(queue.lastStartIndex, queueAll ? 1 : 0);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
        },
      );
    }
  }

  testWidgets(
    'phone playlist rows carry the state glyph, not a download button',
    (tester) async {
      await _pumpEditableDetail(
        tester,
        _playlist,
        actions: _MockPlaylistActions(),
      );
      expect(find.byType(SongDownloadStatusGlyph), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byType(AdaptiveTrackRow),
          matching: find.byIcon(Icons.download_outlined),
        ),
        findsNothing,
      );
    },
  );

  testWidgets('playlist rows show artwork, not album track numbers', (
    tester,
  ) async {
    await _pumpEditableDetail(
      tester,
      _playlist,
      actions: _MockPlaylistActions(),
    );
    expect(
      find.descendant(
        of: find.byType(AdaptiveTrackRow),
        matching: find.byType(CoverArtImage),
      ),
      findsNWidgets(2),
    );
    expect(find.text('7'), findsNothing);
    expect(find.text('8'), findsNothing);
    expect(find.text('#'), findsNothing);
  });

  for (final (size, cover) in const <(Size, double)>[
    (Size(1000, 640), 140),
    (Size(1000, 800), 200),
    (Size(1000, 1000), 220),
  ]) {
    testWidgets('desktop playlist header cover is ${cover.toInt()} px at '
        '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
      setAdaptiveTestViewport(tester, size);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playlistViewerProvider.overrideWithValue(null),
            playlistByIdProvider(_playlistId)
                .overrideWith((ref) => Stream.value(_playlist)),
            playlistSongsProvider(_playlistId)
                .overrideWith((ref) => Stream.value(const <SongsTableData>[])),
            playlistDetailSyncProvider(_playlistId)
                .overrideWith((ref) async {}),
            appSettingsProvider.overrideWithValue(
              const AsyncData(AppSettingsModel.defaults()),
            ),
          ],
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: true,
                viewportSize: size,
                safePadding: EdgeInsets.zero,
              ),
              child: const PlaylistDetailScreen(playlistId: _playlistId),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final header = find.byKey(
        const ValueKey<String>('playlist-detail-desktop-header'),
      );
      expect(
        tester
            .getSize(
              find.descendant(of: header, matching: find.byType(CoverArtImage)),
            )
            .height,
        cover,
      );
      expect(tester.takeException(), isNull);
    });
  }

  group('playlist header row on wide panes', () {
    const header = ValueKey<String>('playlist-detail-desktop-header');

    Future<void> pumpWide(
      WidgetTester tester,
      Size size, {
      bool desktop = false,
      TextDirection? textDirection,
      TextScaler? textScaler,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final database = createTestDatabase();
      addTearDown(database.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            database,
            overrides: [
              playlistViewerProvider.overrideWithValue(null),
              playlistByIdProvider(_playlistId)
                  .overrideWith((ref) => Stream.value(_playlist)),
              playlistSongsProvider(_playlistId)
                  .overrideWith((ref) => Stream.value(_twoSongs)),
              playlistDetailSyncProvider(_playlistId)
                  .overrideWith((ref) async {}),
              appSettingsProvider.overrideWithValue(
                const AsyncData(AppSettingsModel.defaults()),
              ),
              songDownloadStateProvider.overrideWith(
                (ref, songId) => SongDownloadState.none,
              ),
            ],
          ),
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) {
              var app = child!;
              if (textDirection != null) {
                app = Directionality(textDirection: textDirection, child: app);
              }
              if (textScaler != null) {
                app = MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: textScaler),
                  child: app,
                );
              }
              return app;
            },
            home: AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: desktop,
                viewportSize: size,
                safePadding: EdgeInsets.zero,
              ),
              child: const PlaylistDetailScreen(playlistId: _playlistId),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder inHeader(Finder f) =>
        find.descendant(of: find.byKey(header), matching: f);

    for (final (size, cover) in const <(Size, double)>[
      (Size(762, 1376), 200),
      (Size(1032, 1032), 220),
    ]) {
      testWidgets('touch ${size.width.toInt()} wide: cover left of title', (
        tester,
      ) async {
        await pumpWide(tester, size);
        expect(find.byKey(header), findsOneWidget);
        expect(find.byType(DesktopFrame), findsNothing);
        final coverRect = tester.getRect(inHeader(find.byType(CoverArtImage)));
        expect(coverRect.height, cover);
        expect(
          coverRect.right,
          lessThanOrEqualTo(
            tester.getRect(inHeader(find.text(_playlist.name))).left,
          ),
        );
        // Measured 762: under 420; 1032 (220 cover plus filter field): 438.
        expect(
          tester.getTopLeft(find.text('First song')).dy,
          lessThan(size.width < 960 ? 420 : 460),
        );
        // Touch keeps its filter field and row actions.
        expect(find.byType(ListFilterField), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('touch 700 wide keeps the centred cover', (tester) async {
      await pumpWide(tester, const Size(700, 1000));
      expect(find.byKey(header), findsNothing);
    });

    testWidgets('phone keeps the centred cover', (tester) async {
      await pumpWide(tester, const Size(390, 844));
      expect(find.byKey(header), findsNothing);
    });

    testWidgets('desktop 760 pane has the header row', (tester) async {
      await pumpWide(tester, const Size(760, 900), desktop: true);
      expect(
        tester.getRect(inHeader(find.byType(CoverArtImage))).right,
        lessThanOrEqualTo(
          tester.getRect(inHeader(find.text(_playlist.name))).left,
        ),
      );
    });

    testWidgets('RTL puts the cover on the right', (tester) async {
      await pumpWide(
        tester,
        const Size(762, 1376),
        textDirection: TextDirection.rtl,
      );
      expect(
        tester.getRect(inHeader(find.byType(CoverArtImage))).left,
        greaterThanOrEqualTo(
          tester.getRect(inHeader(find.text(_playlist.name))).right,
        ),
      );
    });

    // One test per scale: each pumpWide opens its own database.
    testWidgets('text scale 2 keeps the stacked header', (tester) async {
      await pumpWide(
        tester,
        const Size(1032, 1032),
        textScaler: const TextScaler.linear(2),
      );
      expect(find.byKey(header), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('text scale 1.2 still fits the header row', (tester) async {
      await pumpWide(
        tester,
        const Size(1032, 1032),
        textScaler: const TextScaler.linear(1.2),
      );
      expect(find.byKey(header), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('desktop playlist detail uses a continuous tonal header', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playlistViewerProvider.overrideWithValue(null),
          playlistByIdProvider(_playlistId)
              .overrideWith((ref) => Stream.value(_playlist)),
          playlistSongsProvider(_playlistId)
              .overrideWith((ref) => Stream.value(const <SongsTableData>[])),
          playlistDetailSyncProvider(_playlistId).overrideWith((ref) async {}),
          // The header cover reads the cover shape setting.
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
        ],
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: true,
              viewportSize: const Size(1000, 720),
              safePadding: EdgeInsets.zero,
            ),
            child: const PlaylistDetailScreen(playlistId: _playlistId),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final header = find.byKey(
      const ValueKey<String>('playlist-detail-desktop-header'),
    );
    expect(header, findsOneWidget);
    expect(tester.getRect(header).left, 0);
    expect(tester.getRect(header).width, 1000);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/playlist_detail_desktop_header.png'),
    );
  });

  group('phone compact header and leading handle', () {
    testWidgets('cover left of title, rows visible above the dock', (
      tester,
    ) async {
      await _pumpEditableDetail(
        tester,
        _playlist,
        viewer: 'navis',
        actions: _MockPlaylistActions(),
      );
      final cover = tester.getRect(find.byType(CoverArtImage).first);
      final title = tester.getRect(find.text(_playlist.name));
      expect(cover.right, lessThanOrEqualTo(title.left));
      expect(title.top, lessThanOrEqualTo(cover.bottom));
      expect(cover.height, 132);
      expect(tester.getTopLeft(find.text('First song')).dy, lessThan(844 - 80));
    });

    testWidgets('text scale 2 at 320 does not overflow', (tester) async {
      await pumpPlaylistDetail(
        tester,
        _playlist,
        _twoSongs,
        viewer: 'navis',
        actions: _MockPlaylistActions(),
        textScale: 2,
        phoneWidth: 320,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('reorder handle sits left of the row cover', (tester) async {
      await _pumpEditableDetail(
        tester,
        _playlist,
        viewer: 'navis',
        actions: _MockPlaylistActions(),
      );
      final handle = tester.getRect(find.byIcon(Icons.drag_handle).first);
      final firstTitle = tester.getRect(find.text('First song'));
      expect(handle.right, lessThanOrEqualTo(firstTitle.left));
    });

    testWidgets('desktop keeps the trailing handle', (tester) async {
      await _pumpEditableDetail(
        tester,
        _playlist,
        viewer: 'navis',
        actions: _MockPlaylistActions(),
        desktop: true,
      );
      final handle = tester.getRect(find.byIcon(Icons.drag_handle).first);
      expect(
        handle.left,
        greaterThan(tester.getRect(find.text('First song')).right),
      );
    });
  });

  group('playlist edit gating', () {
    for (final readOnly in <PlaylistsTableData>[
      _playlist.copyWith(readOnly: const Value(true)),
      _playlist.copyWith(owner: const Value('alice')),
    ]) {
      testWidgets(
        'hides drag handles and Remove when ${readOnly.readOnly == true ? 'read-only' : 'owned by someone else'}',
        (tester) async {
          await _pumpEditableDetail(
            tester,
            readOnly,
            viewer: 'me',
            actions: _MockPlaylistActions(),
          );

          expect(find.byIcon(Icons.drag_handle), findsNothing);
          await tester.longPress(find.text('Second song'));
          await tester.pumpAndSettle();
          expect(find.text('Play Now'), findsOneWidget);
          expect(find.text('Remove from Playlist'), findsNothing);
        },
      );
    }

    testWidgets('remove goes through PlaylistActions and reports failure', (
      tester,
    ) async {
      final actions = _MockPlaylistActions();
      when(
        () => actions.removeAt(
          any(),
          songId: any(named: 'songId'),
          occurrence: any(named: 'occurrence'),
          copies: any(named: 'copies'),
          dropUnavailable: any(named: 'dropUnavailable'),
        ),
      ).thenAnswer((_) async {});
      final notices = await _pumpEditableDetail(
        tester,
        _playlist,
        viewer: 'navis',
        actions: actions,
      );
      expect(find.byIcon(Icons.drag_handle), findsNWidgets(2));

      await tester.longPress(find.text('Second song'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from Playlist'));
      await tester.pumpAndSettle();
      verify(
        () => actions.removeAt(
          any(),
          songId: 'playlist-2',
          occurrence: 0,
          copies: 1,
          dropUnavailable: any(named: 'dropUnavailable'),
        ),
      ).called(1);
      // The row disappearing is the confirmation: no toast.
      expect(notices.notice, isNull);

      when(
        () => actions.removeAt(
          any(),
          songId: any(named: 'songId'),
          occurrence: any(named: 'occurrence'),
          copies: any(named: 'copies'),
          dropUnavailable: any(named: 'dropUnavailable'),
        ),
      ).thenThrow(StateError('boom'));
      await tester.longPress(find.text('First song'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from Playlist'));
      await tester.pumpAndSettle();
      expect(notices.notice?.message, 'Failed to remove track');
    });

    testWidgets('removal asks before dropping unavailable songs', (
      tester,
    ) async {
      final actions = _MockPlaylistActions();
      final dropped = <bool>[];
      when(
        () => actions.removeAt(
          any(),
          songId: any(named: 'songId'),
          occurrence: any(named: 'occurrence'),
          copies: any(named: 'copies'),
          dropUnavailable: any(named: 'dropUnavailable'),
        ),
      ).thenAnswer((call) async {
        final drop = call.namedArguments[#dropUnavailable] as bool;
        dropped.add(drop);
        if (!drop) throw const PlaylistUnavailableSongsException(2);
      });
      final notices = await _pumpEditableDetail(
        tester,
        _playlist,
        viewer: 'navis',
        actions: actions,
      );

      for (final answer in ['Cancel', 'Remove and Save']) {
        await tester.longPress(find.text('Second song'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove from Playlist'));
        await tester.pumpAndSettle();
        expect(find.text('Songs Are Unavailable'), findsOneWidget);
        expect(find.textContaining('2 songs in this playlist'), findsOneWidget);
        await tester.tap(find.text(answer));
        await tester.pumpAndSettle();
      }

      expect(dropped, [false, false, true]);
      expect(notices.notice, isNull);
    });

    testWidgets('save on server asks before dropping unavailable songs', (
      tester,
    ) async {
      final actions = _MockPlaylistActions();
      final dropped = <bool>[];
      when(
        () => actions.uploadToServer(
          any(),
          dropUnavailable: any(named: 'dropUnavailable'),
        ),
      ).thenAnswer((call) async {
        final drop = call.namedArguments[#dropUnavailable] as bool;
        dropped.add(drop);
        if (!drop) throw const PlaylistUnavailableSongsException(2);
        return (serverId: 'srv1', deviceCopyKept: false, kept: 2, total: 3);
      });
      final notices = await pumpPlaylistDetail(
        tester,
        const PlaylistsTableData(id: 'local:1', name: 'Mix', isLocal: true),
        _twoSongs,
        actions: actions,
        overrides: [
          playlistServerCreationAvailableProvider.overrideWithValue(true),
        ],
      );

      for (final answer in ['Cancel', 'Remove and Save']) {
        await tester.tap(
          find.byKey(const ValueKey<String>('playlist-detail-more')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit Playlist'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(SwitchListTile));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pumpAndSettle();
        expect(find.text('Songs Are Unavailable'), findsOneWidget);
        await tester.tap(find.text(answer));
        await tester.pumpAndSettle();
      }

      expect(dropped, [false, false, true]);
      expect(notices.notice?.message, 'Saved on server: 2 of 3 songs');
      notices.dismiss();
    });

    for (final (name, saved) in [
      ('a short upload', true),
      ('an upload that must ask', false),
    ]) {
      testWidgets('$name is told after the page is gone, renamed or not', (
        tester,
      ) async {
        final rename = Completer<void>();
        final actions = _MockPlaylistActions();
        when(() => actions.rename(any(), any()))
            .thenAnswer((_) => rename.future);
        when(() => actions.uploadToServer(any())).thenAnswer(
          (_) async => saved
              ? (serverId: 'srv1', deviceCopyKept: false, kept: 2, total: 3)
              : throw const PlaylistUnavailableSongsException(2),
        );
        final notices = await pumpPlaylistDetail(
          tester,
          const PlaylistsTableData(id: 'local:1', name: 'Mix', isLocal: true),
          _twoSongs,
          actions: actions,
          overrides: [
            playlistServerCreationAvailableProvider.overrideWithValue(true),
          ],
        );
        await tester.tap(
          find.byKey(const ValueKey<String>('playlist-detail-more')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit Playlist'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'New');
        await tester.tap(find.byType(SwitchListTile));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pumpAndSettle();
        await _leavePage(tester);
        rename.complete();
        await tester.pumpAndSettle();
        expect(
          notices.notice?.message,
          saved
              ? 'Saved on server: 2 of 3 songs'
              : lookupAppLocalizations(const Locale('en'))
                    .playlistsSaveOnServerFailed,
        );
        notices.dismiss();
      });
    }

    testWidgets('a reorder that fails after the page is gone is told', (
      tester,
    ) async {
      final reorder = Completer<void>();
      final actions = _MockPlaylistActions();
      when(
        () => actions.reorder(
          any(),
          any(),
          any(),
          any(),
          dropUnavailable: any(named: 'dropUnavailable'),
        ),
      ).thenAnswer((_) => reorder.future);
      final notices = await _pumpEditableDetail(
        tester,
        _playlist,
        viewer: 'navis',
        actions: actions,
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.drag_handle).first),
      );
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      await _leavePage(tester);
      reorder.completeError(StateError('boom'));
      await tester.pumpAndSettle();
      expect(notices.notice?.message, 'Failed to reorder tracks');
    });

    testWidgets('a failed reorder shows the reorder failure notice', (
      tester,
    ) async {
      final actions = _MockPlaylistActions();
      when(
        () => actions.reorder(
          any(),
          any(),
          any(),
          any(),
          dropUnavailable: any(named: 'dropUnavailable'),
        ),
      ).thenThrow(StateError('boom'));
      final notices = await _pumpEditableDetail(
        tester,
        _playlist,
        viewer: 'navis',
        actions: actions,
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.drag_handle).first),
      );
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();

      verify(
        () => actions.reorder(
          any(),
          <String>['playlist-1', 'playlist-2'],
          0,
          any(),
          dropUnavailable: any(named: 'dropUnavailable'),
        ),
      ).called(1);
      expect(notices.notice?.message, 'Failed to reorder tracks');
    });
  });

  group('a move the server has not answered yet', () {
    // Real page, actions and database; the server is silent until a gate
    // completes.
    late _MockApi api;
    late List<String> server;
    late Completer<void> gate;
    late AppNoticeController notices;

    Future<void> frames(WidgetTester tester) async {
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    Future<void> pumpPage(
      WidgetTester tester,
      List<String> ids, {
      bool desktop = false,
    }) async {
      api = _MockApi();
      server = ids.toList();
      gate = Completer<void>();
      final db = createTestDatabase();
      addTearDown(db.close);
      await db.libraryDao.upsertSongs([
        for (final id in ids.toSet())
          SongsTableCompanion.insert(id: id, title: 'Song $id'),
      ]);
      await db.into(db.playlistsTable).insert(_playlist);
      await db.playlistDao.replacePlaylistSongs(_playlistId, [
        for (final (index, id) in ids.indexed)
          PlaylistSongsTableCompanion.insert(
            playlistId: _playlistId,
            songId: id,
            sortOrder: index,
          ),
      ]);
      when(() => api.getPlaylist(_playlistId)).thenAnswer(
        (_) async => Playlist(
          id: _playlistId,
          name: 'Mix',
          songCount: server.length,
          entries: [for (final id in server) Song(id: id, title: id)],
        ),
      );
      when(() => api.getPlaylists()).thenAnswer((_) async => []);
      when(
        () => api.replacePlaylistSongs(
          playlistId: _playlistId,
          songIds: any(named: 'songIds'),
        ),
      ).thenAnswer((call) async {
        await gate.future;
        server = [...call.namedArguments[#songIds] as List<String>];
      });
      when(
        () => api.updatePlaylist(
          id: _playlistId,
          songIndexesToRemove: any(named: 'songIndexesToRemove'),
        ),
      ).thenAnswer((call) async {
        final at = call.namedArguments[#songIndexesToRemove] as List<int>;
        server.removeAt(at.single);
        return const Playlist(id: _playlistId, name: 'Mix');
      });
      notices = await pumpPlaylistDetail(
        tester,
        _playlist,
        const [],
        viewer: 'Navis',
        actions: null,
        stored: db,
        songStream: db.playlistDao.watchPlaylistSongs(_playlistId),
        desktop: desktop,
        overrides: [
          subsonicApiProvider.overrideWithValue(api),
          playlistSyncProvider.overrideWith((ref) async {}),
          librarySyncControllerProvider.overrideWith(_RecordingSync.new),
        ],
      );
    }

    /// The ids of the rows, top to bottom.
    String shown(WidgetTester tester) {
      final rows = [
        for (final element in find.byType(TrackListTile).evaluate())
          (
            y: tester.getTopLeft(find.byWidget(element.widget)).dy,
            id: (element.widget as TrackListTile).song.id,
          ),
      ]..sort((a, b) => a.y.compareTo(b.y));
      return rows.map((row) => row.id).join();
    }

    Future<void> drag(WidgetTester tester, int from, int to) async {
      final icons = find.byIcon(Icons.drag_handle);
      final handles = [
        for (var i = 0; i < icons.evaluate().length; i++)
          tester.getCenter(icons.at(i)),
      ]..sort((a, b) => a.dy.compareTo(b.dy));
      final distance = handles[to].dy - handles[from].dy + (to > from ? 8 : -8);
      final gesture = await tester.startGesture(handles[from]);
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(0, distance / 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await frames(tester);
    }

    testWidgets('the dropped row stays, before and after the answer', (
      tester,
    ) async {
      await pumpPage(tester, ['a', 'b', 'c']);
      await drag(tester, 0, 2);
      expect(shown(tester), 'bca');
      expect(server, ['a', 'b', 'c']);

      gate.complete();
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(shown(tester), 'bca', reason: 'frame $i');
      }
      expect(server, ['b', 'c', 'a']);
      expect(notices.notice, isNull);
    });

    testWidgets('a refused move goes back with one notice', (tester) async {
      await pumpPage(tester, ['a', 'b', 'c']);
      await drag(tester, 0, 2);
      expect(shown(tester), 'bca');

      gate.completeError(StateError('boom'));
      await frames(tester);
      expect(shown(tester), 'abc');
      expect(notices.notice?.message, 'Failed to reorder tracks');
    });

    testWidgets('a second move during the first also arrives', (tester) async {
      await pumpPage(tester, ['a', 'b', 'c']);
      await drag(tester, 0, 2);
      await drag(tester, 0, 1);
      expect(shown(tester), 'cba');

      gate.complete();
      await frames(tester);
      expect(server, ['c', 'b', 'a']);
      expect(shown(tester), 'cba');
      expect(notices.notice, isNull);
    });

    testWidgets('remove during a move takes the chosen copy', (tester) async {
      await pumpPage(tester, ['a', 'x', 'a', 'y']);
      await drag(tester, 0, 3);
      expect(shown(tester), 'xaya');

      await tester.longPress(find.text('Song a').first);
      await frames(tester);
      await tester.tap(find.text('Remove from Playlist'));
      await frames(tester);
      gate.complete();
      await frames(tester);
      expect(server, ['x', 'y', 'a']);
      expect(shown(tester), 'xya');
      expect(notices.notice, isNull);
    });

    /// The answers to the moves, in the order they reach the server.
    void answerMoves(List<bool> accepted) {
      var move = 0;
      when(
        () => api.replacePlaylistSongs(
          playlistId: _playlistId,
          songIds: any(named: 'songIds'),
        ),
      ).thenAnswer((call) async {
        await gate.future;
        if (!accepted[move++]) throw StateError('refused');
        server = [...call.namedArguments[#songIds] as List<String>];
      });
    }

    List<String> seenNotices() {
      final seen = <String>[];
      notices.addListener(() {
        if (notices.notice case final notice?) seen.add(notice.message);
      });
      return seen;
    }

    testWidgets('a refused move takes the next one back, one notice', (
      tester,
    ) async {
      await pumpPage(tester, ['a', 'b', 'c']);
      answerMoves([false, true]);
      final seen = seenNotices();
      await drag(tester, 0, 2);
      await drag(tester, 0, 1);
      gate.complete();
      await frames(tester);
      expect(server, ['a', 'b', 'c']);
      expect(shown(tester), 'abc');
      expect(seen, ['Failed to reorder tracks']);

      // The page is not stuck: the next move arrives.
      answerMoves([true]);
      await drag(tester, 0, 1);
      expect(server, ['b', 'a', 'c']);
      expect(shown(tester), 'bac');
    });

    testWidgets('remove behind a refused move removes nothing', (tester) async {
      await pumpPage(tester, ['a', 'x', 'a', 'y']);
      await drag(tester, 0, 3);
      await tester.longPress(find.text('Song a').first);
      await frames(tester);
      await tester.tap(find.text('Remove from Playlist'));
      await frames(tester);
      final seen = seenNotices();
      gate.completeError(StateError('refused'));
      await frames(tester);
      expect(server, ['a', 'x', 'a', 'y']);
      expect(shown(tester), 'axay');
      expect(seen, contains('Failed to remove track'));
    });

    testWidgets('a waiting move still arrives after the page closed', (
      tester,
    ) async {
      await pumpPage(tester, ['a', 'b', 'c']);
      await drag(tester, 0, 2);
      await drag(tester, 0, 1);
      final page = tester.element(find.byType(PlaylistDetailScreen));
      unawaited(
        Navigator.of(page).pushReplacement(
          MaterialPageRoute<void>(builder: (_) => const SizedBox()),
        ),
      );
      await frames(tester);
      expect(find.byType(PlaylistDetailScreen), findsNothing);
      gate.complete();
      await frames(tester);
      expect(server, ['c', 'b', 'a']);
    });

    for (final answer in ['Cancel', 'Remove and Save']) {
      testWidgets('a move behind the unavailable question: $answer', (
        tester,
      ) async {
        await pumpPage(tester, ['a', 'b', 'c']);
        answerMoves([true, true]);
        when(() => api.getPlaylists()).thenAnswer((_) async {
          await gate.future;
          return [
            Playlist(
              id: _playlistId,
              name: 'Mix',
              // One song the server does not list, until a move is saved.
              songCount: server.length + (server.first == 'a' ? 1 : 0),
            ),
          ];
        });
        final seen = seenNotices();
        await drag(tester, 0, 2);
        await drag(tester, 0, 1);
        gate.complete();
        await frames(tester);
        expect(shown(tester), 'cba');
        await tester.tap(find.text(answer));
        await frames(tester);
        final end = answer == 'Cancel' ? 'abc' : 'cba';
        expect(server.join(), end);
        expect(shown(tester), end);
        expect(seen, isEmpty);
      });
    }

    /// Opens the menu of the [nth] shown row of song [id].
    Future<void> openMenu(
      WidgetTester tester,
      String id, {
      int nth = 0,
      bool desktop = false,
    }) async {
      final row = find.text('Song $id').at(nth);
      if (desktop) {
        await tester.tap(row, buttons: kSecondaryButton);
      } else {
        await tester.longPress(row);
      }
      await frames(tester);
    }

    for (final desktop in [false, true]) {
      testWidgets(
        'remove from a menu opened before a refused move removes nothing, '
        'desktop=$desktop',
        (tester) async {
          await pumpPage(tester, ['a', 'x', 'a', 'y'], desktop: desktop);
          await drag(tester, 0, 3);
          expect(shown(tester), 'xaya');
          await openMenu(tester, 'a', desktop: desktop);
          final seen = seenNotices();
          gate.completeError(StateError('refused'));
          await frames(tester);
          await tester.tap(find.text('Remove from Playlist'));
          await frames(tester);
          expect(server.join(), 'axay');
          expect(shown(tester), 'axay');
          expect(seen, contains('Failed to remove track'));
          await tester.pump(const Duration(seconds: 10));
        },
      );
    }

    testWidgets('remove from a menu opened before a cancelled move', (
      tester,
    ) async {
      await pumpPage(tester, ['a', 'x', 'a', 'y']);
      var hidden = 1;
      when(() => api.getPlaylists()).thenAnswer((_) async {
        await gate.future;
        return [
          Playlist(
            id: _playlistId,
            name: 'Mix',
            songCount: server.length + hidden,
          ),
        ];
      });
      await drag(tester, 0, 3);
      await openMenu(tester, 'a');
      gate.complete();
      await frames(tester);
      await tester.tap(find.text('Cancel'));
      await frames(tester);
      hidden = 0;
      await tester.tap(find.text('Remove from Playlist'));
      await frames(tester);
      expect(server.join(), 'axay');
      expect(shown(tester), 'axay');
      expect(notices.notice?.message, 'Failed to remove track');
      await tester.pump(const Duration(seconds: 10));
    });
  });

  group('desktop editable playlist', () {
    testWidgets('shows a labelled drag handle per row and reorders by drag', (
      tester,
    ) async {
      final actions = _MockPlaylistActions();
      when(
        () => actions.reorder(
          any(),
          any(),
          any(),
          any(),
          dropUnavailable: any(named: 'dropUnavailable'),
        ),
      ).thenAnswer((_) async {});
      await _pumpEditableDetail(
        tester,
        _playlist,
        viewer: 'navis',
        actions: actions,
        desktop: true,
      );

      expect(find.byIcon(Icons.drag_handle), findsNWidgets(2));
      expect(find.byTooltip('Reorder'), findsNWidgets(2));

      final gesture = await tester.startGesture(
        tester.getCenter(find.byIcon(Icons.drag_handle).first),
      );
      await tester.pump(const Duration(milliseconds: 50));
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();

      verify(
        () => actions.reorder(
          any(),
          <String>['playlist-1', 'playlist-2'],
          0,
          1,
          dropUnavailable: any(named: 'dropUnavailable'),
        ),
      ).called(1);
    });

    testWidgets('reorder asks before dropping unavailable songs', (
      tester,
    ) async {
      final actions = _MockPlaylistActions();
      final dropped = <bool>[];
      when(
        () => actions.reorder(
          any(),
          any(),
          any(),
          any(),
          dropUnavailable: any(named: 'dropUnavailable'),
        ),
      ).thenAnswer((call) async {
        final drop = call.namedArguments[#dropUnavailable] as bool;
        dropped.add(drop);
        if (!drop) throw const PlaylistUnavailableSongsException(1);
      });
      await _pumpEditableDetail(
        tester,
        _playlist,
        viewer: 'navis',
        actions: actions,
        desktop: true,
      );

      double secondAt() => tester.getTopLeft(find.text('Second song')).dy;
      final before = secondAt();
      for (final answer in ['Cancel', 'Remove and Save']) {
        final gesture = await tester.startGesture(
          tester.getCenter(find.byIcon(Icons.drag_handle).first),
        );
        await tester.pump(const Duration(milliseconds: 50));
        for (var i = 0; i < 8; i++) {
          await gesture.moveBy(const Offset(0, 20));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.textContaining('1 song in this playlist'), findsOneWidget);
        // The dropped row stays while asked, and goes back on Cancel.
        expect(secondAt(), lessThan(before));
        await tester.tap(find.text(answer));
        await tester.pumpAndSettle();
        if (answer == 'Cancel') expect(secondAt(), before);
      }

      expect(dropped, [false, false, true]);
    });

    testWidgets('read-only playlists show no handle', (tester) async {
      await _pumpEditableDetail(
        tester,
        _playlist.copyWith(readOnly: const Value(true)),
        viewer: 'navis',
        actions: _MockPlaylistActions(),
        desktop: true,
      );

      expect(find.byIcon(Icons.drag_handle), findsNothing);
    });

    testWidgets('a duplicate song builds without duplicate-key errors', (
      tester,
    ) async {
      await _pumpEditableDetail(
        tester,
        _playlist,
        viewer: 'navis',
        actions: _MockPlaylistActions(),
        desktop: true,
        songs: <SongsTableData>[..._twoSongs, _twoSongs.first],
      );

      expect(tester.takeException(), isNull);
      expect(find.text('First song'), findsNWidgets(2));
      expect(find.byIcon(Icons.drag_handle), findsNWidgets(3));
    });
  });

  group('device playlist detail', () {
    testWidgets(
      'shows On this device, makes no server call and edits offline',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        final database = createTestDatabase();
        addTearDown(database.close);
        final api = _MockApi();
        final sync = _RecordingSync();
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        final id = (await tester.runAsync(() async {
          await database.libraryDao.upsertSongs([
            SongsTableCompanion.insert(id: 'a', title: 'First song'),
            SongsTableCompanion.insert(id: 'b', title: 'Second song'),
          ]);
          return await database.playlistDao.createLocalPlaylist('Device', [
            'a',
            'b',
          ]);
        }))!;
        await tester.pumpWidget(
          ProviderScope(
            overrides: withTestDatabase(
              database,
              overrides: [
                subsonicApiProvider.overrideWithValue(api),
                librarySyncControllerProvider.overrideWith(() => sync),
                playlistViewerProvider.overrideWithValue('me'),
                appSettingsProvider.overrideWithValue(
                  const AsyncData(AppSettingsModel.defaults()),
                ),
                songDownloadStateProvider.overrideWith(
                  (ref, songId) => SongDownloadState.none,
                ),
              ],
            ),
            child: MaterialApp(
              theme: testTheme(),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) =>
                  AppNoticeScope(notifier: notices, child: child!),
              home: AdaptiveContextScope(
                adaptiveContext: resolveAdaptiveContext(
                  desktopRuntime: false,
                  viewportSize: const Size(390, 844),
                  safePadding: EdgeInsets.zero,
                ),
                child: PlaylistDetailScreen(playlistId: id),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('On This Device · 2 songs'), findsOneWidget);
        expect(find.byIcon(Icons.drag_handle), findsNWidgets(2));
        expect(sync.targets, isEmpty);
        verifyZeroInteractions(api);

        await tester.longPress(find.text('Second song'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove from Playlist'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.text('On This Device · 1 song'), findsOneWidget);
        final remaining = await tester.runAsync(
          () => database.playlistDao.watchPlaylistSongs(id).first,
        );
        expect(remaining!.map((song) => song.id), ['a']);
        expect(sync.targets, isEmpty);
        verifyZeroInteractions(api);
        notices.dismiss();
      },
      skip: !sqliteAvailable,
    );
  });

  testWidgets('an open device playlist moves to its server copy after upload', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final database = createTestDatabase();
    addTearDown(database.close);
    final router = GoRouter(
      initialLocation: AppRoutes.playlist('local:1'),
      routes: [
        GoRoute(
          path: '${AppRoutes.library}/playlists/:id',
          builder: (context, state) => AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: false,
              viewportSize: const Size(390, 844),
              safePadding: EdgeInsets.zero,
            ),
            child: PlaylistDetailScreen(
              key: ValueKey(state.pathParameters['id']),
              playlistId: state.pathParameters['id']!,
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    final container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: [
          playlistDetailSyncProvider.overrideWith((ref, id) async {}),
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          songDownloadStateProvider.overrideWith(
            (ref, songId) => SongDownloadState.none,
          ),
        ],
      ),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(router.state.pathParameters['id'], 'local:1');

    container
        .read(playlistMovedToServerProvider.notifier)
        .moved('local:1', 'srv1');
    await tester.pumpAndSettle();

    expect(router.state.pathParameters['id'], 'srv1');
  });
}
