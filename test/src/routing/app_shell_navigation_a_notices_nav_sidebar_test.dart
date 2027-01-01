// App shell navigation tests, part: notices, phone and tablet navigation, desktop sidebar. Split from one file (#1365).
// Shared harness: app_shell_navigation_harness.dart.
import 'package:navis/src/features/settings/domain/flat_areas.dart';

import 'dart:io' show Directory;
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/src/routing/navigation_history.dart' show topLocationOf;
import 'package:navis/src/api/models/listenbrainz_playlist.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/common_widgets/navis_tooltip.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/utils/diagnostics_presentation_controller.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/presentation/downloads_screen.dart';
import 'package:navis/src/features/home/presentation/listenbrainz_playlist_artwork.dart';
import 'package:navis/src/features/playlists/presentation/playlist_cover_thumb.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/integrations/presentation/integrations_settings_screen.dart';
import 'package:navis/src/features/player/domain/instant_mix_state.dart';
import 'package:navis/src/features/player/domain/same_vibes_state.dart';
import 'package:navis/src/features/player/presentation/instant_mix_notifier.dart';
import 'package:navis/src/features/player/presentation/same_vibes_notifier.dart';
import 'package:navis/src/features/player/presentation/playback_seek_bar_style.dart'
    show AheadRangeTrackShape;
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_router.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/src/routing/offline_glyph.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../helpers/test_theme.dart';

import 'package:navis/src/routing/app_routes.dart';

import 'app_shell_navigation_harness.dart';

void main() {
  testWidgets('download folder requests use the existing app notice', (
    tester,
  ) async {
    final notices = StreamController<DownloadFolderProblem>.broadcast();
    addTearDown(notices.close);
    final container = snCreateContainerWithDatabase(
      overrides: [
        ...snAuthenticatedShellOverrides(),
        downloadFolderNoticeProvider.overrideWith((ref) => notices.stream),
        downloadFolderProblemProvider.overrideWith(
          (ref) => Stream.value(DownloadFolderProblem.unset),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    notices.add(DownloadFolderProblem.unset);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Downloads are queued. Choose a custom folder or use app storage to continue.',
      ),
      findsOneWidget,
    );
    // The hold banner is not on screen until the action opens Settings ->
    // Downloads, where it lives.
    expect(
      find.byKey(const ValueKey<String>('downloadsFolderHoldBanner')),
      findsNothing,
    );
    await tester.tap(find.text('Open Downloads'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('downloadsFolderHoldBanner')),
      findsOneWidget,
    );
  });

  for (final muted in [true, false]) {
    testWidgets(
      'download complete notice ${muted ? 'is dropped when muted' : 'shows when unmuted'}',
      (tester) async {
        final notices = StreamController<DownloadNotice>.broadcast();
        addTearDown(notices.close);
        final container = snCreateContainerWithDatabase(
          overrides: [
            ...snAuthenticatedShellOverrides(),
            downloadNoticeProvider.overrideWith((ref) => notices.stream),
            appSettingsProvider.overrideWith(
              (ref) => Stream.value(
                const AppSettingsModel.defaults().copyWith(
                  mutedNotices: muted
                      ? {AppNoticeCategory.downloadComplete}
                      : <AppNoticeCategory>{},
                ),
              ),
            ),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        notices.add(const DownloadNotice.complete(3));
        await tester.pumpAndSettle();
        expect(
          find.text('3 Songs Downloaded'),
          muted ? findsNothing : findsOneWidget,
        );
      },
    );
  }

  testWidgets('download failed notice shows with a View action to Downloads', (
    tester,
  ) async {
    final notices = StreamController<DownloadNotice>.broadcast();
    addTearDown(notices.close);
    final container = snCreateContainerWithDatabase(
      overrides: [
        ...snAuthenticatedShellOverrides(),
        downloadNoticeProvider.overrideWith((ref) => notices.stream),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    notices.add(const DownloadNotice.failed(DownloadFailureReason.notFound));
    await tester.pumpAndSettle();
    expect(find.text('View'), findsOneWidget);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.byType(DownloadsScreen), findsOneWidget);
  });

  group('download failed notice follows the queue', () {
    const message = 'The server could not send this song. Try again later.';
    const complete = '1 Song Downloaded';
    const failure = DownloadNotice.failed(DownloadFailureReason.serverError);

    DownloadQueueTableData row(int id, DownloadStatus status) =>
        DownloadQueueTableData(
          id: id,
          status: status,
          progress: 0,
          addedAt: DateTime(2026),
          priority: 0,
          retryCount: 0,
        );
    final failed = row(1, DownloadStatus.failed);

    late StreamController<DownloadNotice> notices;
    late StreamController<List<DownloadQueueTableData>> queue;
    late StreamController<DownloadFolderProblem> folder;

    Future<void> pumpShell(
      WidgetTester tester, {
      Set<AppNoticeCategory> muted = const {},
    }) async {
      notices = StreamController.broadcast();
      queue = StreamController.broadcast();
      folder = StreamController.broadcast();
      addTearDown(notices.close);
      addTearDown(queue.close);
      addTearDown(folder.close);
      final container = snCreateContainerWithDatabase(
        overrides: [
          ...snAuthenticatedShellOverrides(),
          downloadNoticeProvider.overrideWith((ref) => notices.stream),
          downloadQueueProvider.overrideWith((ref) => queue.stream),
          downloadFolderNoticeProvider.overrideWith((ref) => folder.stream),
          appSettingsProvider.overrideWith(
            (ref) => Stream.value(
              const AppSettingsModel.defaults().copyWith(mutedNotices: muted),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
    }

    Future<void> emit<T>(
      WidgetTester tester,
      StreamController<T> stream,
      T value,
    ) async {
      stream.add(value);
      await tester.pumpAndSettle();
    }

    /// The row reaches the queue before the service reports the failure.
    Future<void> fail(WidgetTester tester) async {
      await emit(tester, queue, [failed]);
      await emit(tester, notices, failure);
      expect(find.text(message), findsOneWidget);
    }

    testWidgets('a retry closes it and the completion notice then shows', (
      tester,
    ) async {
      await pumpShell(tester);
      await fail(tester);
      await emit(tester, queue, [row(1, DownloadStatus.queued)]);
      expect(find.text(message), findsNothing);
      await emit(tester, queue, const <DownloadQueueTableData>[]);
      await emit(tester, notices, const DownloadNotice.complete(1));
      expect(find.text(complete), findsOneWidget);
    });

    testWidgets('a completion reported first never comes back later', (
      tester,
    ) async {
      await pumpShell(tester);
      await fail(tester);
      await emit(tester, notices, const DownloadNotice.complete(1));
      expect(find.text(message), findsOneWidget);
      expect(find.text(complete), findsNothing);
      await emit(tester, queue, const <DownloadQueueTableData>[]);
      expect(find.text(message), findsNothing);
      expect(find.text(complete), findsNothing);
    });

    testWidgets('removing the failed download closes it', (tester) async {
      await pumpShell(tester);
      await fail(tester);
      await emit(tester, queue, const <DownloadQueueTableData>[]);
      expect(find.text(message), findsNothing);
    });

    testWidgets('it stays while another download is still failed', (
      tester,
    ) async {
      await pumpShell(tester);
      final second = row(2, DownloadStatus.failed);
      await emit(tester, queue, [failed, second]);
      await emit(tester, notices, failure);
      await emit(tester, queue, [second]);
      await emit(tester, notices, const DownloadNotice.complete(1));
      expect(find.text(message), findsOneWidget);
    });

    testWidgets('a failure reported before its row is visible stays', (
      tester,
    ) async {
      await pumpShell(tester);
      // The queue has not reported anything yet, then reports no failed row.
      await emit(tester, notices, failure);
      await emit(tester, queue, const <DownloadQueueTableData>[]);
      expect(find.text(message), findsOneWidget);
      await emit(tester, queue, [failed]);
      expect(find.text(message), findsOneWidget);
      await emit(tester, queue, const <DownloadQueueTableData>[]);
      expect(find.text(message), findsNothing);
    });

    testWidgets('a different error stays', (tester) async {
      await pumpShell(tester);
      await fail(tester);
      await emit(tester, folder, DownloadFolderProblem.unset);
      await emit(tester, queue, const <DownloadQueueTableData>[]);
      expect(find.text('Open Downloads'), findsOneWidget);
    });

    testWidgets('muted, it still shows nothing', (tester) async {
      await pumpShell(tester, muted: {AppNoticeCategory.downloadFailed});
      await emit(tester, queue, [failed]);
      await emit(tester, notices, failure);
      expect(find.text(message), findsNothing);
      await emit(tester, queue, const <DownloadQueueTableData>[]);
      expect(find.text(message), findsNothing);
    });
  });

  testWidgets('retrying a failed row in the database closes its notice', (
    tester,
  ) async {
    final notices = StreamController<DownloadNotice>.broadcast();
    addTearDown(notices.close);
    final container = snCreateContainerWithDatabase(
      overrides: [
        ...snAuthenticatedShellOverrides(),
        downloadNoticeProvider.overrideWith((ref) => notices.stream),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final dao = container.read(navisDatabaseProvider).downloadQueueDao;
    final id = await dao.enqueue(
      DownloadQueueTableCompanion.insert(
        status: DownloadStatus.queued,
        addedAt: DateTime(2026),
      ),
    );
    await dao.recordFailure(id, DownloadFailureReason.serverError);
    await tester.pumpAndSettle();
    notices.add(const DownloadNotice.failed(DownloadFailureReason.serverError));
    await tester.pumpAndSettle();
    expect(find.text('View'), findsOneWidget);
    await dao.retry(id);
    await tester.pumpAndSettle();
    expect(find.text('View'), findsNothing);
  });

  group('Same Vibes and Instant Mix notices', () {
    Future<(SnScriptedSameVibes, SnScriptedInstantMix)> pumpShell(
      WidgetTester tester,
    ) async {
      final vibes = SnScriptedSameVibes();
      final mix = SnScriptedInstantMix();
      final container = snCreateContainerWithDatabase(
        overrides: [
          ...snAuthenticatedShellOverrides(),
          preferredMixModeProvider.overrideWithValue(
            PreferredMixMode.sameVibesLastFm,
          ),
          sameVibesProvider.overrideWith(() => vibes),
          instantMixProvider.overrideWith(() => mix),
          externalScrobbleCredentialStoreProvider.overrideWithValue(
            SnMemoryScrobbleCredentialStore(),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return (vibes, mix);
    }

    testWidgets('a rejected Last.fm key offers Open Integrations', (
      tester,
    ) async {
      final (vibes, _) = await pumpShell(tester);
      vibes.emit(const SameVibesState(error: SameVibesError.invalidKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.textContaining('Last.fm rejected the API key'),
        findsOneWidget,
      );
      await tester.tap(find.text('Open Integrations'));
      await tester.pumpAndSettle();
      expect(find.byType(IntegrationsSettingsScreen), findsOneWidget);
    });

    testWidgets('other Same Vibes errors carry no action', (tester) async {
      final (vibes, _) = await pumpShell(tester);
      vibes.emit(const SameVibesState(error: SameVibesError.rateLimited));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.textContaining('Last.fm is limiting requests'),
        findsOneWidget,
      );
      expect(find.text('Open Integrations'), findsNothing);
    });

    testWidgets('starting and stopping a mix raise no notice', (tester) async {
      final (vibes, mix) = await pumpShell(tester);
      vibes.emit(const SameVibesState(active: true, seedSongId: 's1'));
      mix.emit(const InstantMixState(active: true, seedSongId: 's1'));
      await tester.pump(const Duration(seconds: 1));
      vibes.emit(const SameVibesState.inactive());
      mix.emit(const InstantMixState.inactive());
      await tester.pump(const Duration(seconds: 8));
      expect(find.textContaining('Same Vibes'), findsNothing);
      expect(find.textContaining('Instant Mix started'), findsNothing);
      expect(find.textContaining('similar track'), findsNothing);
    });
  });

  testWidgets(
    'desktop times preview a drag and release through the existing handler',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 600);
      addTearDown(tester.view.reset);
      final handler = SnRecordingLikePlaybackHandler();
      final container = snCreateContainerWithDatabase(
        overrides: [
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          audioHandlerProvider.overrideWithValue(handler),
          playbackPositionProvider.overrideWith(
            (ref) => Stream.value(const Duration(seconds: 42)),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      expect(find.text('0:42'), findsWidgets);
      expect(find.text('3:30'), findsWidgets);
      final finder = find.byKey(const ValueKey('desktopPlayerSeekSlider'));
      final slider = tester.widget<Slider>(finder);
      slider.onChangeStart!(90000);
      slider.onChanged!(90000);
      await tester.pump();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('desktopPlayerElapsed')))
            .data,
        '1:30',
      );
      expect(handler.sought, isNull);
      tester.widget<Slider>(finder).onChangeEnd!(90000);
      await tester.pump();
      expect(handler.sought, const Duration(seconds: 90));
      expect(tester.takeException(), isNull);
    },
  );

  for (final bar in ['desktop', 'compact', 'nowPlaying']) {
    testWidgets(
      '$bar seek drag rests, moves, releases and cancels occurrences',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = bar == 'compact'
            ? const Size(560, 360)
            : const Size(800, 900);
        addTearDown(tester.view.reset);
        final handler = SnRecordingLikePlaybackHandler();
        final window = DesktopWindowController.fallback(desktopRuntime: true);
        if (bar == 'compact') await window.setMiniPlayerMode(true);
        final container = snCreateContainerWithDatabase(
          overrides: [
            ...snAuthenticatedShellOverrides(
              desktopRuntime: bar == 'desktop' || bar == 'compact',
            ),
            audioHandlerProvider.overrideWithValue(handler),
            playerStateProvider.overrideWith(
              (ref) => ref.watch(snMutablePlaybackProvider),
            ),
            desktopWindowControllerProvider.overrideWith((ref) => window),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        if (bar == 'nowPlaying') {
          container.read(playerOverlayStackProvider.notifier).expand();
          await tester.pumpAndSettle();
        }
        final slider = switch (bar) {
          'desktop' => find.byKey(const ValueKey('desktopPlayerSeekSlider')),
          'compact' => find.byKey(
            const ValueKey('desktopMiniPlayerSeekSlider'),
          ),
          _ => find.byKey(const ValueKey('nowPlayingSeekSlider')),
        };
        expect(slider, findsOneWidget);
        for (var i = 0; i < 10; i++) {
          tester.widget<Slider>(slider).onChanged!(60000 + i * 1000);
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(handler.previews, isEmpty);
        await tester.pump(const Duration(milliseconds: 149));
        expect(handler.previews, isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        expect(handler.previews, [const Duration(seconds: 69)]);
        expect(handler.seekCalls, 0);
        tester.widget<Slider>(slider).onChangeEnd!(70000);
        await tester.pump();
        expect(handler.seekCalls, 1);
        expect(handler.sought, const Duration(seconds: 70));
        for (final changed in [
          snActivePlayback.copyWith(currentIndex: 1),
          snActivePlayback.copyWith(currentSongId: 'song-2', currentIndex: 1),
        ]) {
          // A new drag each time: the last song change dropped the one before.
          tester.widget<Slider>(slider).onChangeStart!(80000);
          tester.widget<Slider>(slider).onChanged!(80000);
          await tester.pump(const Duration(milliseconds: 250));
          final before = handler.previewCancels;
          container.read(snMutablePlaybackProvider.notifier).snapshot = changed;
          await tester.pump();
          expect(handler.previewCancels, greaterThan(before));
        }
        final beforeKeyboard = handler.previews.length;
        tester.widget<Slider>(slider).onChangeStart!(90000);
        tester.widget<Slider>(slider).onChanged!(90000);
        tester.widget<Slider>(slider).onChangeEnd!(90000);
        await tester.pump(const Duration(milliseconds: 300));
        expect(handler.previews.length, beforeKeyboard);
        expect(handler.seekCalls, 2);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  // A seek past the download: the cached range 0:20 and the player's own
  // range from 1:00 to 1:30.
  const detachedBuffer = PlaybackBufferState(
    songId: 'song-1',
    bufferedPosition: Duration(seconds: 20),
    aheadStart: Duration(minutes: 1),
    aheadEnd: Duration(minutes: 1, seconds: 30),
  );

  void expectAheadRange(WidgetTester tester, Finder slider) {
    final shape = SliderTheme.of(tester.element(slider)).trackShape;
    expect(shape, isA<AheadRangeTrackShape>());
    expect((shape! as AheadRangeTrackShape).start, 60000);
    expect((shape as AheadRangeTrackShape).end, 90000);
    expect(tester.widget<Slider>(slider).secondaryTrackValue, 20000);
  }

  testWidgets('the desktop player bar draws the ahead range', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);
    final container = snCreateContainerWithDatabase(
      overrides: [
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        playbackBufferStateProvider.overrideWithValue(
          const AsyncData(detachedBuffer),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    expectAheadRange(
      tester,
      find.byKey(const ValueKey('desktopPlayerSeekSlider')),
    );
  });

  testWidgets('the shell initializes the download service at launch', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(desktopRuntime: true),
    );
    // The production provider starts recovery on creation, before any download
    // control is used. Keep this shell subscription even with an idle owner.
    expect(container.read(downloadServiceProvider.exists), isFalse);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    expect(container.read(downloadServiceProvider.exists), isTrue);
  });

  testWidgets('desktop player tooltip cycles keep semantics consistent', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 250));
    for (final key in <String>[
      'desktopPlayerFavoriteButton',
      'desktopPlayerLyricsButton',
      'desktopQueueButton',
      'desktopPlayerMiniPlayerButton',
    ]) {
      final target = find.byKey(ValueKey<String>(key));
      expect(target, findsOneWidget);
      final semanticNode = tester.getSemantics(target);
      final semanticId = semanticNode.id;
      final label = semanticNode.label;
      for (var cycle = 0; cycle < 3; cycle++) {
        await mouse.moveTo(tester.getCenter(target));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byKey(NavisTooltip.defaultBubbleKey), findsOneWidget);
        expect(tester.getSemantics(target).id, semanticId);
        expect(tester.getSemantics(target).label, label);
        await mouse.moveTo(const Offset(400, 250));
        await tester.pumpAndSettle();
        expect(find.byKey(NavisTooltip.defaultBubbleKey), findsNothing);
        expect(tester.takeException(), isNull);
      }
    }
    await mouse.removePointer();
    semantics.dispose();
  });

  // The rail estimates whether the Library sections fit under the tiles; a wrong
  // estimate overflows the column. Swept in steps of 4 px through the window
  // heights where the estimate flips, for every navbar style and for text
  // below, at and above 100%.
  for (final style in <String>['comfortable', 'compact', 'icons']) {
    for (final scale in <double>[0.8, 0.9, 1.0, 1.15, 1.3, 1.5, 1.75, 2.0]) {
      for (final withPlayer in <bool>[false, true]) {
        testWidgets(
          'desktop $style rail never overflows at ${(scale * 100).round()} percent '
          'text${withPlayer ? ' with the player' : ''}',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            addTearDown(() {
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });
            final container = snCreateContainerWithDatabase(
              overrides: <Override>[
                ...snAuthenticatedShellOverrides(
                  desktopRuntime: true,
                  playback: withPlayer
                      ? snActivePlayback
                      : const PlaybackSnapshot.idle(),
                ),
                desktopNavbarStyleProvider.overrideWithValue(style),
                showLikedPageProvider.overrideWithValue(true),
                showArtistsPageProvider.overrideWithValue(true),
                showGenresPageProvider.overrideWithValue(true),
                showPlaylistsPageProvider.overrideWithValue(true),
                showRadioPageProvider.overrideWithValue(true),
              ],
            );
            await snPinClassicNowPlaying(container);
            for (var height = 640; height <= 1100; height += 4) {
              tester.view.physicalSize = Size(1280, height.toDouble());
              await tester.pumpWidget(
                MediaQuery(
                  data: MediaQueryData.fromView(tester.view)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: UncontrolledProviderScope(
                    container: container,
                    child: testNavisApp,
                  ),
                ),
              );
              await tester.pumpAndSettle();
              expect(
                tester.takeException(),
                isNull,
                reason: 'rail overflow at 1280x$height, $style, text $scale',
              );
            }
            await tester.pump(const Duration(milliseconds: 201));
          },
        );
      }
    }
  }

  testWidgets('phone layout uses bottom navigation', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(599, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).labelBehavior,
      NavigationDestinationLabelBehavior.alwaysShow,
    );
  });

  testWidgets(
    'phone bottom navigation is the capsule: 64 tall on every platform',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(599, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = snCreateContainerWithDatabase(
        overrides: snAuthenticatedShellOverrides(),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(tester.getSize(find.byType(NavigationBar)).height, 64.0);
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('offline shows the glyph in the desktop sidebar, no banner', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(
        reachability: ServerReachabilityStatus.offline,
        desktopRuntime: true,
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.text('Offline. Retrying…'), findsNothing);
    final glyph = find.byKey(OfflineGlyph.glyphKey);
    expect(glyph, findsOneWidget);
    // The glyph sits on the Settings tile's trailing end, beside it, and
    // appearing moves no tile.
    final settingsTile = find.byKey(
      ValueKey<String>('railNavTile-${ShellBranch.settings.index}'),
    );
    final settingsRect = tester.getRect(settingsTile);
    final center = tester.getCenter(glyph);
    expect(settingsRect.contains(center), isTrue);
    expect(center.dx, greaterThan(settingsRect.center.dx));
    final tileRects = <Rect>[
      for (var i = 0; i < 4; i++)
        tester.getRect(find.byKey(ValueKey<String>('railNavTile-$i'))),
    ];
    await tester.pump(const Duration(seconds: 3));

    // The same shell online: every tile sits where it did with the glyph.
    await tester.pumpWidget(const SizedBox());
    final online = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: online, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    expect(glyph, findsNothing);
    for (var i = 0; i < tileRects.length; i++) {
      expect(
        tester.getRect(find.byKey(ValueKey<String>('railNavTile-$i'))),
        tileRects[i],
      );
    }
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('desktop offline shows exactly one glyph on every route', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(
        reachability: ServerReachabilityStatus.offline,
        desktopRuntime: true,
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final router = container.read(appRouterProvider);
    for (final route in <String>[
      '/',
      '/library',
      '/search',
      '/settings',
      '/settings/appearance',
      '/settings/notifications',
      '/settings/downloads',
    ]) {
      router.go(route);
      await tester.pumpAndSettle();
      expect(find.byKey(OfflineGlyph.glyphKey), findsOneWidget, reason: route);
    }
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('medium tablet layout keeps bottom navigation', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
  });

  testWidgets('expanded tablet layout uses side navigation at 840+ width', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(840, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets(
    'desktop-wide shell uses unified desktop sidebar and player bar',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = snCreateContainerWithDatabase(
        overrides: snAuthenticatedShellOverrides(desktopRuntime: true),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktopSidebarRegion')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('desktopPlayerBar')), findsOneWidget);
      expect(find.byKey(const ValueKey('railMiniPlayer')), findsNothing);
      expect(find.byType(ExpandablePlayerSheet), findsNothing);
      expect(find.byIcon(Icons.open_in_full), findsNothing);
      expect(container.read(playerSheetExpandedProvider), isFalse);

      await tester.tap(find.byKey(const ValueKey('desktopQueueButton')));
      await tester.pumpAndSettle();

      // S4 flip: from 1200 px the queue button docks the panel beside the
      // page instead of raising the queue route; a page tap leaves it open.
      expect(find.byKey(const ValueKey('sidePanel')), findsOneWidget);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(container.read(playerSheetExpandedProvider), isFalse);

      await tester.tapAt(const Offset(360, 40));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('sidePanel')), findsOneWidget);

      // Clicking the desktop player bar no longer opens the expanded player;
      // the whole-bar InkWell was removed. Verify the bar itself is still present.
      expect(find.byKey(const ValueKey('desktopPlayerBar')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final style in <String>['neutral', 'pastel', 'immersive', 'night']) {
    testWidgets('OLED $style desktop sidebar and player bar are pure black', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        themeMode: 'oled',
        colorStyle: style,
      );
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final sidebar = find
          .ancestor(
            of: find.byKey(const ValueKey<String>('desktopSidebarRegion')),
            matching: find.byType(Material),
          )
          .first;
      expect(tester.widget<Material>(sidebar).color, Colors.black);
      expect(
        tester
            .widget<Material>(
              find.byKey(const ValueKey<String>('desktopPlayerBar')),
            )
            .color,
        Colors.black,
      );
    });
  }

  testWidgets('desktop sidebar autohide retains an icon-only navigation rail', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final settings = const AppSettingsModel.defaults().copyWith(
      desktopNavbarAutohide: true,
    );
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        appSettingsProvider.overrideWithValue(AsyncData(settings)),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final rail = find.byKey(const ValueKey<String>('desktopAutohideRail'));
    expect(rail, findsOneWidget);
    expect(tester.getSize(rail).width, 72);
    final home = find.descendant(
      of: rail,
      matching: find.byIcon(Icons.home_rounded),
    );
    expect(home, findsOneWidget);
    // The rail is laid out expanded and clipped: its label exists but lies
    // beyond the 72 px strip.
    final label = find.descendant(of: rail, matching: find.text('Home'));
    expect(tester.getRect(label).left, greaterThanOrEqualTo(72));
    expect(tester.takeException(), isNull);
  });

  // #1880: the opened auto-hide rail drops its side shadow under Flat panels.
  for (final (name, flat, areas) in <(String, bool, FlatAreas)>[
    ('off', false, const FlatAreas()),
    ('surfaces off', true, const FlatAreas(surfaces: false)),
    ('all', true, const FlatAreas()),
  ]) {
    testWidgets('Flat $name: autohide rail shadow', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                desktopNavbarAutohide: true,
                flatSurfaces: flat,
                flatAreas: areas,
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final shadows =
          (tester
                      .widget<AnimatedContainer>(
                        find.byKey(
                          const ValueKey<String>('desktopAutohideRail'),
                        ),
                      )
                      .decoration!
                  as BoxDecoration)
              .boxShadow!;
      expect(shadows, flat && areas.surfaces ? isEmpty : hasLength(1));
    });
  }

  group('desktop sidebar sizes', () {
    test('Default is the narrow style', () {
      expect(const AppSettingsModel.defaults().desktopNavbarStyle, 'compact');
    });

    Future<void> pump(WidgetTester tester, String style) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        desktopNavbarStyle: style,
      );
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
    }

    final sidebar = find.byKey(const ValueKey<String>('desktopSidebarRegion'));
    final home = find.descendant(of: sidebar, matching: find.text('Home'));

    for (final style in <String>['compact', 'comfortable']) {
      testWidgets(
        '$style is the 240 sidebar with 14 sp labels and 40 px rows',
        (tester) async {
          await pump(tester, style);
          expect(tester.getSize(sidebar).width, 240);
          expect(tester.widget<Text>(home).style?.fontSize, 14);
          final tile = tester.getSize(
            find.byKey(const ValueKey('railNavTile-0')),
          );
          expect(tile.height, 40);
          expect(tile.width, 216, reason: '12 px inset each side');
          // Icon centre x = 12 + 12 + 12: the middle of the 72 strip.
          expect(
            tester
                .getCenter(
                  find.descendant(
                    of: sidebar,
                    matching: find.byIcon(Icons.home_rounded),
                  ),
                )
                .dx,
            36,
          );
        },
      );
    }

    testWidgets('Icons is the 72 rail with 48 x 44 tiles', (tester) async {
      await pump(tester, 'icons');
      expect(tester.getSize(sidebar).width, 72);
      final tile = tester.getSize(find.byKey(const ValueKey('railNavTile-0')));
      expect(tile, const Size(48, 44));
    });
  });

  group('desktop sidebar Playlists (S3a)', () {
    PlaylistsTableData playlist(String id, String name, {String? owner}) =>
        PlaylistsTableData(
          id: id,
          name: name,
          owner: owner ?? 'alice',
          isLocal: false,
          songCount: 3,
        );

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      List<PlaylistsTableData> playlists = const <PlaylistsTableData>[],
      bool showPlaylists = true,
      bool autohide = false,
      double textScale = 1,
      List<Override> extra = const <Override>[],
      List<ListenBrainzDiscoverPlaylist> weeklyMixes =
          const <ListenBrainzDiscoverPlaylist>[],
    }) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        desktopNavbarAutohide: autohide,
        showPlaylistsPage: showPlaylists,
      );
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            desktopRuntime: true,
            weeklyMixes: weeklyMixes,
          ),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
          playlistListProvider.overrideWith((ref) => Stream.value(playlists)),
          ...extra,
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      // Weekly mix covers animate for as long as they are shown.
      if (weeklyMixes.isEmpty) {
        await tester.pumpAndSettle();
      } else {
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      return container;
    }

    // The detail page a tapped row opens needs its streams stubbed, or the
    // test never tears down.
    List<Override> detailOverrides(PlaylistsTableData p) => <Override>[
      playlistByIdProvider(p.id).overrideWith((ref) => Stream.value(p)),
      playlistSongsProvider(p.id)
          .overrideWith((ref) => Stream.value(const <SongsTableData>[])),
      playlistDetailSyncProvider(p.id).overrideWith((ref) async {}),
    ];

    final list = find.byKey(const ValueKey<String>('desktopSidebarPlaylists'));
    final newButton = find.byKey(
      const ValueKey<String>('desktopSidebarNewPlaylist'),
    );
    Finder row(String id) =>
        find.byKey(ValueKey<String>('desktopSidebarPlaylist-$id'));
    final anyRow = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith(
            'desktopSidebarPlaylist-',
          ),
    );
    final rail = find.byKey(const ValueKey<String>('desktopAutohideRail'));

    testWidgets('lists yours then others, each by name', (tester) async {
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[
          playlist('z', 'Zed'),
          playlist('a', 'Alpha', owner: 'bob'),
          playlist('m', 'Mid'),
        ],
      );
      expect(list, findsOneWidget);
      final ys = <double>[
        for (final id in <String>['m', 'z', 'a']) tester.getTopLeft(row(id)).dy,
      ];
      expect(ys[0], lessThan(ys[1]));
      expect(ys[1], lessThan(ys[2]));
      expect(tester.getSize(row('m')).height, 40);
      expect(find.text('Playlists'), findsWidgets);
    });

    testWidgets('plus opens the create dialog', (tester) async {
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[playlist('p1', 'Road Trip')],
      );
      await tester.tap(newButton);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('server mixes list under Made for You, as in Library', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[
          playlist('z', 'Zed'),
          playlist('a', 'Alpha', owner: 'bob'),
        ],
        weeklyMixes: <ListenBrainzDiscoverPlaylist>[
          ListenBrainzDiscoverPlaylist(
            playlist: ListenBrainzPlaylist(
              identifier: 'exploration',
              title: 'Weekly Exploration',
              sourcePatch: 'weekly-exploration',
              tracks: <ListenBrainzPlaylistTrack>[],
            ),
            recommendations: <ListenBrainzResolvedRecommendation>[],
          ),
        ],
      );
      final mix = row('virtual:listenbrainz:weekly-exploration');
      expect(mix, findsOneWidget);
      // Home also has a Made for You shelf; this is the sidebar's heading.
      final heading = find.descendant(
        of: find.byKey(const ValueKey<String>('desktopSidebarPlaylists')),
        matching: find.text('Made for You'),
      );
      expect(heading, findsOneWidget);
      final ys = <double>[
        tester.getTopLeft(row('z')).dy,
        tester.getTopLeft(mix).dy,
        tester.getTopLeft(row('a')).dy,
      ];
      expect(ys[0], lessThan(ys[1]));
      expect(ys[1], lessThan(ys[2]));
      expect(
        tester.getTopLeft(heading).dy,
        allOf(greaterThan(ys[0]), lessThan(ys[1])),
      );
    });

    testWidgets('a row opens its playlist', (tester) async {
      final road = playlist('p1', 'Road Trip');
      final container = await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[road],
        extra: detailOverrides(road),
      );
      await tester.tap(row('p1'));
      await tester.pump(const Duration(milliseconds: 400));
      final router = container.read(appRouterProvider);
      expect(
        topLocationOf(router.routerDelegate.currentConfiguration).path,
        AppRoutes.playlist('p1'),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('300 playlists build lazily and never move the nav tiles', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[
          for (var i = 0; i < 300; i++)
            playlist('p$i', 'Playlist ${i.toString().padLeft(3, '0')}'),
        ],
      );
      expect(anyRow.evaluate().length, lessThan(40));
      final tile = tester.getTopLeft(
        find.byKey(const ValueKey('railNavTile-0')),
      );
      await tester.drag(list, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('railNavTile-0'))),
        tile,
      );
      expect(row('p0'), findsNothing);
    });

    testWidgets('no playlists shows one muted row and the plus', (
      tester,
    ) async {
      // Signed-in profiles also list Trending Now; none of that here.
      await pump(
        tester,
        const Size(1280, 900),
        extra: <Override>[
          playlistLibraryItemsProvider.overrideWithValue(
            const AsyncData(<PlaylistLibraryItem>[]),
          ),
        ],
      );
      expect(find.text('No Playlists Yet'), findsOneWidget);
      expect(newButton, findsOneWidget);
      expect(anyRow, findsNothing);
    });

    testWidgets('Page Visibility off hides the whole block', (tester) async {
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[playlist('p1', 'Road Trip')],
        showPlaylists: false,
      );
      expect(list, findsNothing);
      expect(newButton, findsNothing);
      expect(find.text('No Playlists Yet'), findsNothing);
    });

    // Library sections show inline only while Library is the open branch.
    Future<void> openLibrary(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    final section = find.byKey(const ValueKey('railLibrarySection-albums'));
    final many = <PlaylistsTableData>[
      for (var i = 0; i < 300; i++) playlist('p$i', 'P$i'),
    ];

    for (final (height, sectionsFit) in <(double, bool)>[
      (900, true),
      (480, false),
    ]) {
      testWidgets('300 playlists never change whether Library sections fit '
          '(${height.toInt()} high)', (tester) async {
        await pump(tester, Size(1280, height), playlists: many);
        await openLibrary(tester);
        expect(section.evaluate().isNotEmpty, sectionsFit);
      });
    }

    testWidgets('the block is omitted when not even one row fits', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1280, 300),
        playlists: <PlaylistsTableData>[playlist('p1', 'Road Trip')],
      );
      expect(list, findsNothing);
      expect(newButton, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('2.0x text at 1280x800 does not overflow', (tester) async {
      await pump(
        tester,
        const Size(1280, 800),
        playlists: <PlaylistsTableData>[
          for (var i = 0; i < 20; i++) playlist('p$i', 'Playlist number $i'),
        ],
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'the 72 icon form shows 28 px covers with tooltips and a plus',
      (tester) async {
        await pump(
          tester,
          const Size(1000, 800),
          playlists: <PlaylistsTableData>[playlist('p1', 'Road Trip')],
        );
        expect(tester.getSize(row('p1')), const Size(48, 40));
        expect(
          find.byWidgetPredicate(
            (widget) => widget is NavisTooltip && widget.message == 'Road Trip',
          ),
          findsOneWidget,
        );
        expect(newButton, findsOneWidget);
        expect(tester.getSize(newButton).width, 48);
        expect(find.text('Road Trip'), findsNothing);
      },
    );

    testWidgets('the 72 form row is a tappable button named by the playlist', (
      tester,
    ) async {
      final road = playlist('p1', 'Road Trip');
      final handle = tester.ensureSemantics();
      final container = await pump(
        tester,
        const Size(1000, 800),
        playlists: <PlaylistsTableData>[road],
        extra: detailOverrides(road),
      );
      final data = tester.getSemantics(row('p1')).getSemanticsData();
      expect(data.label, 'Road Trip');
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      tester.semantics.tap(find.semantics.byLabel('Road Trip'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        topLocationOf(
          container.read(appRouterProvider).routerDelegate.currentConfiguration,
        ).path,
        AppRoutes.playlist('p1'),
      );
      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('the 240 form row reads the name once', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[playlist('p1', 'Road Trip')],
      );
      expect(tester.getSemantics(row('p1')).label, 'Road Trip');
      handle.dispose();
    });

    testWidgets('covers: device mosaic, server cover, mix and Trending', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[
          const PlaylistsTableData(
            id: 'local:dev',
            name: 'Device Mix',
            owner: 'alice',
            isLocal: true,
            songCount: 2,
          ),
          const PlaylistsTableData(
            id: 'srv',
            name: 'Server Mix',
            owner: 'alice',
            isLocal: false,
            songCount: 3,
            coverArt: 'pl-srv',
          ),
        ],
        weeklyMixes: <ListenBrainzDiscoverPlaylist>[
          ListenBrainzDiscoverPlaylist(
            playlist: ListenBrainzPlaylist(
              identifier: 'exploration',
              title: 'Weekly Exploration',
              sourcePatch: 'weekly-exploration',
              tracks: <ListenBrainzPlaylistTrack>[],
            ),
            recommendations: <ListenBrainzResolvedRecommendation>[],
          ),
        ],
        extra: <Override>[
          devicePlaylistCoverArtIdsProvider.overrideWith(
            (ref) => Stream.value(const <String, List<String>>{
              'local:dev': <String>['art-a', 'art-b'],
            }),
          ),
        ],
      );
      // The device covers stream in after the first frames.
      await tester.pump(const Duration(seconds: 1));
      Finder inRow(String id, Type type) =>
          find.descendant(of: row(id), matching: find.byType(type));
      expect(
        tester
            .widget<PlaylistCoverMosaic>(
              inRow('local:dev', PlaylistCoverMosaic),
            )
            .coverArtIds,
        <String>['art-a', 'art-b'],
      );
      expect(inRow('srv', PlaylistCoverMosaic), findsNothing);
      expect(
        tester.widget<CoverArtImage>(inRow('srv', CoverArtImage)).coverArtId,
        'pl-srv',
      );
      expect(
        inRow(
          'virtual:listenbrainz:weekly-exploration',
          ListenBrainzPlaylistArtwork,
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<PlaylistCoverMosaic>(
              inRow(trendingVirtualPlaylistId, PlaylistCoverMosaic),
            )
            .fallbackIcon,
        Icons.trending_up_rounded,
      );
    });

    testWidgets('autohide: a closed overlay keeps rows out of focus and a tap '
        'closes the open one', (tester) async {
      await pump(
        tester,
        const Size(1280, 900),
        autohide: true,
        playlists: <PlaylistsTableData>[playlist('p1', 'Road Trip')],
        extra: detailOverrides(playlist('p1', 'Road Trip')),
      );
      expect(tester.getSize(rail).width, 72);
      bool excluded() => tester
          .widgetList<ExcludeFocus>(
            find.ancestor(of: row('p1'), matching: find.byType(ExcludeFocus)),
          )
          .any((widget) => widget.excluding);
      expect(excluded(), isTrue);
      // The cover centre sits on the strip's centre line (x 36).
      expect(
        tester
            .getCenter(
              find.descendant(
                of: row('p1'),
                matching: find.byType(PlaylistCoverThumb),
              ),
            )
            .dx,
        closeTo(36, 0.01),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 240);
      expect(excluded(), isFalse);
      await tester.tap(row('p1'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 72);
    });
  });

  group('desktop sidebar 1100 gate (S3a)', () {
    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      bool reduce = false,
      String style = 'compact',
      bool autohide = false,
    }) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduce);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        desktopNavbarStyle: style,
        desktopNavbarAutohide: autohide,
      );
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    final sidebar = find.byKey(const ValueKey<String>('desktopSidebarRegion'));
    final rail = find.byKey(const ValueKey<String>('desktopAutohideRail'));

    int branch(WidgetTester tester) => tester
        .widget<StatefulNavigationShell>(find.byType(StatefulNavigationShell))
        .currentIndex;

    Future<void> ctrl2(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    for (final (size, autohide) in <(Size, bool)>[
      (const Size(1280, 900), false),
      (const Size(1000, 800), false),
      (const Size(1280, 900), true),
    ]) {
      testWidgets('Ctrl+2 opens Library at ${size.width.toInt()}'
          '${autohide ? ' with auto-hide' : ''}', (tester) async {
        await pump(tester, size, autohide: autohide);
        expect(branch(tester), 0);
        await ctrl2(tester);
        await tester.pump(const Duration(milliseconds: 400));
        expect(branch(tester), 1);
        if (autohide) {
          // The keyboard expand request flashes the overlay open for 1.6 s.
          expect(tester.getSize(rail).width, greaterThan(72));
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();
          expect(tester.getSize(rail).width, 72);
        }
      });
    }

    testWidgets('autohide below 1100 is an inert 72 rail', (tester) async {
      await pump(tester, const Size(1000, 800), autohide: true);
      expect(tester.getSize(rail).width, 72);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 72);
    });

    testWidgets('resizing below 1100 while the overlay is open leaves an inert '
        '72 rail', (tester) async {
      await pump(tester, const Size(1280, 900), autohide: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 240);

      tester.view.physicalSize = const Size(1000, 900);
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 72);
      await mouse.moveTo(const Offset(900, 300));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 72);
      expect(tester.takeException(), isNull);
    });

    testWidgets('1099 is icons, 1100 is the full sidebar', (tester) async {
      await pump(tester, const Size(1099, 800));
      expect(tester.getSize(sidebar).width, 72);
      tester.view.physicalSize = const Size(1100, 800);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 240);
    });

    testWidgets('800x600 is always icons and the page starts at 73', (
      tester,
    ) async {
      await pump(tester, const Size(800, 600));
      expect(tester.getSize(sidebar).width, 72);
      expect(
        tester.getRect(find.byType(DesktopNavigationPresentationScope)).left,
        73,
      );
    });

    testWidgets('resizing 1280 -> 1099 -> 1280 keeps the branch and Library '
        'section', (tester) async {
      final container = await pump(tester, const Size(1280, 900));
      await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('railLibrarySection-liked')));
      await tester.pumpAndSettle();
      expect(container.read(librarySectionProvider), LibrarySection.liked);
      expect(tester.getSize(sidebar).width, 240);

      tester.view.physicalSize = const Size(1099, 900);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 72);
      expect(find.byType(TabBar), findsOneWidget);

      tester.view.physicalSize = const Size(1280, 900);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 240);
      expect(container.read(librarySectionProvider), LibrarySection.liked);
      expect(
        find.byKey(const ValueKey('railLibrarySection-liked')),
        findsOneWidget,
      );
    });

    testWidgets('Reduce Motion: crossing 1100 settles in one pump', (
      tester,
    ) async {
      await pump(tester, const Size(1280, 900), reduce: true);
      tester.view.physicalSize = const Size(1099, 900);
      await tester.pump();
      await tester.pump();
      expect(tester.getSize(sidebar).width, 72);
      tester.view.physicalSize = const Size(1280, 900);
      await tester.pump();
      await tester.pump();
      expect(tester.getSize(sidebar).width, 240);
    });
  });

  group('desktop sidebar auto-hide overlay', () {
    Future<ProviderContainer> pumpDesktop(
      WidgetTester tester, {
      required bool autohide,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        desktopNavbarAutohide: autohide,
      );
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    final sidebar = find.byKey(const ValueKey<String>('desktopSidebarRegion'));
    final rail = find.byKey(const ValueKey<String>('desktopAutohideRail'));
    final page = find.byType(DesktopNavigationPresentationScope);

    testWidgets('hovering expands the rail over a page that does not move', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: true);
      final pageBefore = tester.getRect(page);
      expect(pageBefore.left, 73, reason: '72 rail slot + 1 divider, no inset');

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();

      expect(tester.getSize(rail).width, greaterThan(72));
      expect(tester.getRect(page), pageBefore);
      expect(
        DesktopNavigationPresentationScope.iconsOnlyOf(
          tester.element(find.byType(StatefulNavigationShell)),
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('selecting a destination closes the overlay at once', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(30, 300));
      await mouse.moveTo(const Offset(31, 300));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, greaterThan(72));

      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('railNavTile-1'))),
      );
      await mouse.down(
        tester.getCenter(find.byKey(const ValueKey('railNavTile-1'))),
      );
      await mouse.up();
      await tester.pumpAndSettle();

      expect(tester.getSize(rail).width, 72);
      expect(tester.takeException(), isNull);
    });

    testWidgets('icons stay put between the collapsed and expanded rail', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: true);
      final icon = find.descendant(
        of: rail,
        matching: find.byIcon(Icons.home_rounded),
      );
      final lock = find.byKey(const ValueKey('desktopNavbarAutohideToggle'));
      final iconCollapsed = tester.getCenter(icon);
      final lockCollapsed = tester.getCenter(lock);
      expect(tester.getSize(rail).width, 72);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, greaterThan(72));

      expect(tester.getCenter(icon), iconCollapsed);
      expect(tester.getCenter(lock), lockCollapsed);
      expect(iconCollapsed.dx, 36);
    });

    testWidgets('turning auto-hide off and on leaves the rail closed', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = StreamController<AppSettingsModel>.broadcast();
      addTearDown(settings.close);
      const base = AppSettingsModel.defaults();
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          appSettingsProvider.overrideWith((ref) async* {
            yield base.copyWith(desktopNavbarAutohide: true);
            yield* settings.stream;
          }),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      final rail = find.byKey(const ValueKey<String>('desktopAutohideRail'));

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, greaterThan(72));

      // Auto-hide off while the pointer is over the rail, then away, then on.
      settings.add(base.copyWith(desktopNavbarAutohide: false));
      await tester.pumpAndSettle();
      await mouse.moveTo(const Offset(900, 300));
      await tester.pumpAndSettle();
      settings.add(base.copyWith(desktopNavbarAutohide: true));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(tester.getSize(rail).width, 72);
    });

    testWidgets('off-strip controls are out of focus and semantics closed', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: true);
      final back = find.byKey(const ValueKey('desktopHistoryBack'));
      ExcludeFocus excludeFocus() => tester.widget<ExcludeFocus>(
        find.ancestor(of: back, matching: find.byType(ExcludeFocus)).first,
      );
      ExcludeSemantics excludeSemantics() => tester.widget<ExcludeSemantics>(
        find.ancestor(of: back, matching: find.byType(ExcludeSemantics)).first,
      );
      expect(excludeFocus().excluding, isTrue);
      expect(excludeSemantics().excluding, isTrue);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(excludeFocus().excluding, isFalse);
      expect(excludeSemantics().excluding, isFalse);
    });

    testWidgets('a pointer crossing the strip does not open the rail', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 60));
      await mouse.moveTo(const Offset(900, 300));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 72);
    });

    testWidgets('the rail keeps its labels while it slides closed', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(30, 300));
      await mouse.moveTo(const Offset(31, 300));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      final tile = tester.getCenter(
        find.byKey(const ValueKey('railNavTile-1')),
      );
      await mouse.moveTo(tile);
      await mouse.down(tile);
      await mouse.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final label = find.descendant(of: rail, matching: find.text('Home'));
      // Mid-close the clip is between the strip and the full rail, and the
      // label is still laid out: it slides out instead of vanishing.
      expect(tester.getSize(rail).width, greaterThan(72));
      expect(tester.getSize(rail).width, lessThan(240));
      expect(label, findsOneWidget);

      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 72);
      expect(tester.getRect(label).left, greaterThanOrEqualTo(72));
    });

    group('diagnostics rail hover target', () {
      Future<DiagnosticsPresentationController> pumpWithController(
        WidgetTester tester, {
        required bool autohide,
        String style = 'compact',
      }) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 1000);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final root = Directory.systemTemp.createTempSync('navis_rail_hover_');
        addTearDown(() => root.deleteSync(recursive: true));
        final controller = DiagnosticsPresentationController(
          artifactRoot: root,
          frameWaiter: () => tester.pump(const Duration(milliseconds: 50)),
        );
        final settings = const AppSettingsModel.defaults().copyWith(
          desktopNavbarAutohide: autohide,
          desktopNavbarStyle: style,
        );
        final container = snCreateContainerWithDatabase(
          overrides: <Override>[
            ...snAuthenticatedShellOverrides(desktopRuntime: true),
            appSettingsProvider.overrideWithValue(AsyncData(settings)),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: controller.wrap(testNavisApp),
          ),
        );
        await tester.pumpAndSettle();
        return controller;
      }

      Future<void> hover(
        WidgetTester tester,
        DiagnosticsPresentationController controller,
        String? target,
      ) async {
        await tester.runAsync(() => controller.hoverTooltip(target: target));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
      }

      testWidgets('opens the auto-hide rail', (tester) async {
        final controller = await pumpWithController(tester, autohide: true);
        expect(tester.getSize(rail).width, 72);

        // The tile is laid out wider than the strip; the aim must still land
        // inside the visible 72 px. Rail tiles have no tooltip, so the
        // return value is not the signal: the rail opening is.
        await hover(tester, controller, 'rail');

        expect(tester.getSize(rail).width, greaterThan(72));
        await hover(tester, controller, null);
        expect(tester.takeException(), isNull);
      });

      for (final style in <String>['compact', 'icons']) {
        testWidgets('still reaches the stable $style rail tile', (
          tester,
        ) async {
          final controller = await pumpWithController(
            tester,
            autohide: false,
            style: style,
          );
          final width = tester.getSize(sidebar).width;

          await hover(tester, controller, 'rail');
          await hover(tester, controller, null);

          // Stable rails are not clipped: the hover is accepted and the
          // rail keeps its width.
          expect(tester.getSize(sidebar).width, width);
          expect(tester.takeException(), isNull);
          // Some pages hold a short timer (probes, reveal tint).
          await tester.pump(const Duration(seconds: 10));
        });
      }
    });

    testWidgets('stable rails keep their reserved width and page edge', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: false);
      final railWidth = tester.getSize(sidebar).width;
      expect(railWidth, greaterThan(72));
      expect(tester.getRect(page).left, railWidth + 1);
    });
  });

  testWidgets('compact Desktop View keeps the persistent desktop player bar', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(desktopRuntime: true),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('railMiniPlayer')), findsNothing);
    expect(find.byKey(const ValueKey('desktopPlayerBar')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final enabled in <bool>[false, true]) {
    testWidgets('desktop player bar ${enabled ? 'shows' : 'hides'} the cast '
        'button when casting is ${enabled ? 'on' : 'off'}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 600);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = snCreateContainerWithDatabase(
        overrides: [
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          castingEnabledProvider.overrideWithValue(enabled),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktopPlayerCastButton')),
        enabled ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final (width, height) in <(int, int)>[
    (700, 600),
    (700, 420),
    (760, 600),
    (759, 600),
  ]) {
    testWidgets('desktop player bar with casting on fits at ${width}x$height', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), height.toDouble());
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = snCreateContainerWithDatabase(
        overrides: [
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          castingEnabledProvider.overrideWithValue(true),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktopPlayerCastButton')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('desktop player bar: the cast button glows while casting and '
      'names no device', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final fake = FakeCastController();
    addTearDown(fake.dispose);
    final container = snCreateContainerWithDatabase(
      overrides: [
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        castingEnabledProvider.overrideWithValue(true),
        castControllerProvider.overrideWithValue(fake),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('desktopPlayerCastButton'));
    final glow = find.descendant(
      of: button,
      matching: find.byKey(const ValueKey<String>('castGlowIcon')),
    );
    expect(glow, findsNothing);
    fake.forceSession(
      CastSessionState(
        status: CastStatus.casting,
        device: CastDevice(
          id: 'tv',
          name: 'Living Room TV',
          kind: CastDeviceKind.upnp,
          lastSeen: DateTime(2026),
        ),
        capabilities: const CastCapabilities(seek: true, volume: true),
        volume: 0.3,
        volumeStep: 5,
        streamMode: CastStreamMode.proxy,
        queueOnReceiver: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(glow, findsOneWidget);
    expect(tester.widget<Icon>(glow).shadows, isNotEmpty);
    expect(find.text('Living Room TV'), findsNothing);
    expect(find.textContaining('On Living'), findsNothing);
    expect(find.bySemanticsLabel('Casting to Living Room TV'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('800x600 Desktop View keeps an operable empty player bar', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(
        desktopRuntime: true,
        playback: const PlaybackSnapshot.idle(),
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('desktopPlayerBar')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('desktopPlayerVolumeSlider')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('desktopPlayerMiniPlayerButton')),
      findsOneWidget,
    );
    for (final key in <String>[
      'desktopPlayerFavoriteButton',
      'desktopPlayerLyricsButton',
      'desktopQueueButton',
    ]) {
      final finder = find.byKey(ValueKey<String>(key));
      expect(finder, findsOneWidget);
      expect(desktopActionButton(tester, key).onPressed, isNull);
      expect(
        tester.getSize(finder),
        const Size(32, 32),
      ); // two-row action cluster (800x600)
      final semantics = tester.getSemantics(finder);
      expect(semantics.label, 'Unavailable Until Something Is Playing');
      expect(
        semantics.getSemanticsData().hasAction(SemanticsAction.tap),
        isFalse,
      );
    }
    expect(find.text('Nothing playing'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byKey(const ValueKey('railMiniPlayer')), findsNothing);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/desktop_view_empty_800x600.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets(
    'Mini Player keeps the navigation shell and ignores page shortcuts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final windowController = DesktopWindowController.fallback(
        desktopRuntime: true,
      );
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            desktopRuntime: true,
            playback: const PlaybackSnapshot.idle(),
          ),
          desktopWindowControllerProvider.overrideWith(
            (ref) => windowController,
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      final router = container.read(appRouterProvider);
      router.go(AppRoutes.settings);
      await tester.pumpAndSettle();
      unawaited(router.push<void>(SettingsPage.cache.location));
      await tester.pumpAndSettle();
      final shellState = tester.state(find.byType(StatefulNavigationShell));

      // The window shrinks with the mode, as the real window controller does.
      await windowController.setMiniPlayerMode(true);
      tester.view.physicalSize = const Size(720, 405);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktopMiniPlayerSurface')),
        findsOneWidget,
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, SettingsPage.cache.location);

      await windowController.setMiniPlayerMode(false);
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(
        tester.state(find.byType(StatefulNavigationShell)),
        same(shellState),
      );
      expect(router.state.uri.path, SettingsPage.cache.location);
      expect(router.canPop(), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a root route over the shell ignores page shortcuts but keeps transport',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final handler = SnTransportRecordingHandler();
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          audioHandlerProvider.overrideWithValue(handler),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      Future<void> ctrlF() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      final quickSearch = find.byKey(const ValueKey('desktopQuickSearchField'));
      final navigator = Navigator.of(
        tester.element(find.byType(StatefulNavigationShell)),
        rootNavigator: true,
      );
      navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('rootRouteProbe')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('rootRouteProbe'), findsOneWidget);

      await ctrlF();
      // The overlay would sit offstage under the route, so look there too.
      expect(quickSearch.hitTestable(), findsNothing);
      expect(
        find.byKey(
          const ValueKey('desktopQuickSearchField'),
          skipOffstage: false,
        ),
        findsNothing,
      );

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(handler.calls, isNotEmpty);

      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('rootRouteProbe'), findsNothing);

      await ctrlF();
      expect(quickSearch, findsOneWidget);
    },
  );

  testWidgets('720x405 Mini Player uses the dedicated desktop surface', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(720, 405);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(
          desktopRuntime: true,
          playback: const PlaybackSnapshot.idle(),
        ),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('desktopMiniPlayerSurface')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('miniPlayerExitButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('miniPlayerAlwaysOnTop')), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byKey(const ValueKey('railMiniPlayer')), findsNothing);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey('desktopMiniPlayerSurface')),
      matchesGoldenFile('goldens/mini_player_empty_720x405.png'),
    );
  });

  testWidgets('compact Mini Player previews dragging and commits once', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 360);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final handler = SnRecordingLikePlaybackHandler()
      ..playback = snActivePlayback.copyWith(
        pendingSeekPosition: const Duration(seconds: 90),
      );
    final container = snCreateContainerWithDatabase(
      overrides: [
        ...snAuthenticatedShellOverrides(
          desktopRuntime: true,
          playback: handler.playback,
        ),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
        audioHandlerProvider.overrideWith((ref) => handler),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final slider = find.byKey(const ValueKey('desktopMiniPlayerSeekSlider'));
    expect(slider, findsOneWidget);
    expect(tester.widget<Slider>(slider).value, 90000);
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await gesture.moveBy(const Offset(50, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(50, 0));
    await tester.pump();
    final intermediateCalls = handler.seekCalls;
    await gesture.up();
    await tester.pump();
    expect(
      intermediateCalls,
      0,
      reason: 'Dragging should only preview the target, without repeatedly seeking the native player.',
    );
    expect(handler.seekCalls, 1);
  });

  testWidgets(
    '720x405 Mini Player opens the richer playback composition first',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(720, 405);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final windowController = DesktopWindowController.fallback(
        desktopRuntime: true,
      );
      await windowController.setMiniPlayerMode(true);
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          desktopWindowControllerProvider.overrideWith(
            (ref) => windowController,
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final volume = find.byKey(
        const ValueKey<String>('desktopMiniPlayerVolumeSlider'),
      );
      final like = find.byTooltip('Like');
      expect(volume, findsOneWidget);
      expect(like, findsOneWidget);
      final volumeRect = tester.getRect(volume);
      expect(volumeRect.width, greaterThanOrEqualTo(120));
      expect(volumeRect.left, greaterThan(300));
      // One secondary row: the volume shares the Like button's row.
      expect(volumeRect.center.dy, closeTo(tester.getRect(like).center.dy, 4));
      expect(
        find.byKey(const ValueKey<String>('desktopMiniPlayerTightPlayback')),
        findsNothing,
      );
      // The Mini Player window keeps the total, not the time left.
      expect(find.textContaining('\u2212'), findsNothing);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('desktopMiniPlayerSurface')),
        matchesGoldenFile('goldens/mini_player_active_720x405.png'),
      );
    },
  );
}
