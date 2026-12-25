// App shell navigation tests, part: full-window Now Playing, Up Next, side panel, focus, sync row. Split from one file (#1365).
// Shared harness: app_shell_navigation_harness.dart.
import 'dart:async';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/app.dart';
import 'package:flutter/rendering.dart' show RenderBox, RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, SemanticsAction, SemanticsNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations_en.dart';
import 'package:navis/src/routing/navigation_history.dart' show topLocationOf;
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/navis_tooltip.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/casting/presentation/cast_status_line.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/utils/sync_diagnostics_overrides.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_sidebar_row.dart';
import 'package:navis/src/features/library/presentation/library_sync_status.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover.dart';
import 'package:navis/src/features/player/presentation/now_playing_actions.dart'
    show NowPlayingActionRow;
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/now_playing_queue_sheet.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/player/presentation/queue_track_row.dart'
    show QueueTrackRow;
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_router.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../helpers/adaptive_test_harness.dart';
import '../../helpers/fake_eq_controller.dart';
import '../../helpers/haptics_spy.dart';

import '../../helpers/test_theme.dart';

import 'package:navis/src/routing/app_routes.dart';

import 'app_shell_navigation_harness.dart';

void main() {
  group('full-window Now Playing (N0)', () {
    const railTile = ValueKey<String>('railNavTile-0');
    const region = ValueKey<String>('touchRailRegion');
    const radioPlayback = PlaybackSnapshot(
      queueSongIds: <String>[],
      currentSongId: null,
      currentIndex: null,
      playing: true,
      processingState: AudioProcessingState.ready,
      position: Duration.zero,
      duration: Duration.zero,
      bufferedPosition: Duration.zero,
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
      radioStation: RadioStationMetadata(
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );
    final nowPlaying = find.byType(NowPlayingScreen);

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot playback = snActivePlayback,
      double bottomInset = 0,
      bool expand = true,
      List<Override> extra = const <Override>[],
    }) async {
      setAdaptiveTestViewport(tester, size);
      if (bottomInset > 0) {
        tester.view.padding = FakeViewPadding(bottom: bottomInset);
        tester.view.viewPadding = FakeViewPadding(bottom: bottomInset);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
      }
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(playback: playback),
          ...extra,
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      if (expand) {
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
      }
      return container;
    }

    void expectFullWindow(WidgetTester tester, Size size) {
      expect(nowPlaying, findsOneWidget);
      expect(tester.getRect(nowPlaying), Offset.zero & size);
      expect(tester.takeException(), isNull);
    }

    String location(ProviderContainer c) => topLocationOf(
      c.read(appRouterProvider).routerDelegate.currentConfiguration,
    ).path;

    bool inSemantics(WidgetTester tester, String label) => tester
        .binding
        .renderViews
        .first
        .owner!
        .semanticsOwner!
        .rootSemanticsNode!
        .toStringDeep()
        .contains(label);

    bool focusInRail() {
      final context = FocusManager.instance.primaryFocus?.context;
      var inside = false;
      context?.visitAncestorElements((e) {
        inside = inside || e.widget.key == region;
        return !inside;
      });
      return inside;
    }

    // 390x844 and 834x1194 are the bottom-nav sheet: pins that stay green.
    for (final size in const <Size>[
      Size(390, 844),
      Size(834, 1194),
      Size(1194, 834),
      Size(1032, 1376),
      Size(841, 701),
    ]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: Now Playing '
          'fills the window', (tester) async {
        await pump(tester, size);
        expectFullWindow(tester, size);
      });
    }

    for (final size in const <Size>[Size(390, 844), Size(834, 1194)]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: the '
          'navigation bar is not reachable while open', (tester) async {
        await pump(tester, size);
        expect(find.byType(NavigationBar).hitTestable(), findsNothing);
      });
    }

    for (final size in const <Size>[
      Size(1194, 834),
      Size(1032, 1376),
      Size(841, 701),
    ]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: the rail is '
          'covered, inert, out of focus and out of semantics', (tester) async {
        final handle = tester.ensureSemantics();
        final container = await pump(tester, size, expand: false);
        expect(find.byKey(railTile).hitTestable(), findsOneWidget);
        expect(inSemantics(tester, 'Home'), isTrue);
        final before = location(container);
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        expect(find.byKey(railTile).hitTestable(), findsNothing);
        await tester.tapAt(tester.getCenter(find.byKey(railTile)));
        await tester.pumpAndSettle();
        expect(location(container), before);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(inSemantics(tester, 'Home'), isFalse);
        for (var i = 0; i < 12; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(focusInRail(), isFalse, reason: 'tab $i');
        }
        container.read(playerOverlayStackProvider.notifier).collapse();
        await tester.pumpAndSettle();
        expect(find.byKey(railTile).hitTestable(), findsOneWidget);
        expect(inSemantics(tester, 'Home'), isTrue);
        handle.dispose();
      });
    }

    testWidgets('1194x834 with a 20 px system inset: the page is window-wide '
        'and its controls stay above the inset', (tester) async {
      await pump(tester, const Size(1194, 834), bottomInset: 20);
      expect(tester.getRect(nowPlaying).bottom, 834);
      final controls = find.descendant(
        of: nowPlaying,
        matching: find.byType(IconButton),
      );
      final bottoms = [
        for (final e in controls.hitTestable().evaluate())
          tester.getRect(find.byWidget(e.widget)).bottom,
      ];
      expect(bottoms, isNotEmpty);
      expect(bottoms.reduce(math.max), lessThanOrEqualTo(814));
    });

    // N2a: Classic never scrolls or hides Pause under the inset. It is the
    // side form while the cover can keep 380 px beside a 440 px column, and
    // stacks otherwise (920 wide leaves a 360 px cover).
    for (final (size, inset, side) in const <(Size, double, bool)>[
      (Size(951, 600), 20.0, true),
      (Size(920, 640), 20.0, false),
      (Size(1032, 560), 20.0, true),
      (Size(951, 669), 21.0, true),
    ]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()} with a '
          '${inset.toInt()} px inset: Pause is above the inset, '
          '${side ? 'side' : 'stack'} layout', (tester) async {
        await pump(tester, size, bottomInset: inset);
        final pause = tester.getRect(
          find.descendant(of: nowPlaying, matching: find.byIcon(Icons.pause)),
        );
        expect(pause.bottom, lessThanOrEqualTo(size.height - inset));
        // The side form keeps the transport in its right column.
        expect(pause.center.dx > size.width * 0.6, side);
      });
    }

    group('dismissal at 1194x834', () {
      const size = Size(1194, 834);

      testWidgets('system back collapses and keeps the location', (
        tester,
      ) async {
        final container = await pump(tester, size);
        final before = location(container);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(container.read(playerSheetExpandedProvider), isFalse);
        expect(location(container), before);
      });

      testWidgets('Escape collapses', (tester) async {
        final container = await pump(tester, size);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(container.read(playerSheetExpandedProvider), isFalse);
      });

      testWidgets('the collapse button collapses', (tester) async {
        final container = await pump(tester, size);
        await tester.tap(find.byKey(const Key('nowPlayingCloseButton')));
        await tester.pumpAndSettle();
        expect(container.read(playerSheetExpandedProvider), isFalse);
        expect(find.byKey(railTile).hitTestable(), findsOneWidget);
      });

      testWidgets('a downward fling on the page collapses', (tester) async {
        final container = await pump(tester, size);
        await tester.fling(nowPlaying, const Offset(0, 400), 1000);
        await tester.pumpAndSettle();
        expect(container.read(playerSheetExpandedProvider), isFalse);
      });

      testWidgets('with the queue open, back closes the queue first', (
        tester,
      ) async {
        final container = await pump(tester, size);
        container.read(playerOverlayStackProvider.notifier).showQueue();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(nowPlaying, findsOneWidget);
      });
    });

    testWidgets('1194x834: a radio artist link collapses Now Playing, opens '
        'search and brings the rail back', (tester) async {
      final container = await pump(
        tester,
        const Size(1194, 834),
        playback: radioPlayback.copyWith(
          radioStation: const RadioStationMetadata(
            stationId: 'radio-1',
            stationName: 'Test Radio',
            streamUrl: 'https://example.com/radio',
            nowPlayingArtist: 'Short Artist',
          ),
        ),
      );
      await tester.tap(
        find.descendant(of: nowPlaying, matching: find.text('Short Artist')),
      );
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(location(container), AppRoutes.search);
      expect(find.byKey(railTile).hitTestable(), findsOneWidget);
      // The search page leaves provider retry timers; drop them with the tree.
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    });

    testWidgets('rotating while open keeps one full-window page', (
      tester,
    ) async {
      final container = await pump(tester, const Size(1194, 834));
      for (final size in const <Size>[Size(834, 1194), Size(1194, 834)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expectFullWindow(tester, size);
      }
    });

    testWidgets('1194x834 radio: full window, no seek slider, Stop stays '
        'reachable', (tester) async {
      await pump(tester, const Size(1194, 834), playback: radioPlayback);
      expectFullWindow(tester, const Size(1194, 834));
      expect(find.byKey(const ValueKey('nowPlayingSeekSlider')), findsNothing);
      expect(find.byTooltip('Stop Radio').hitTestable(), findsOneWidget);
    });

    testWidgets('1194x834 with casting on: the cast button is reachable', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      await pump(
        tester,
        const Size(1194, 834),
        extra: <Override>[
          castingEnabledProvider.overrideWithValue(true),
          castControllerProvider.overrideWithValue(fake),
        ],
      );
      expect(
        find
            .descendant(of: nowPlaying, matching: find.byType(CastButton))
            .hitTestable(),
        findsOneWidget,
      );
    });

    for (final reduce in [true, false]) {
      testWidgets('rail Now Playing slide duration (reduce motion $reduce)', (
        tester,
      ) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduce);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await pump(tester, const Size(1194, 834), expand: false);
        final slide = tester.widget<AnimatedSlide>(
          find.byKey(const ValueKey('railNowPlayingSlide')),
        );
        expect(
          slide.duration,
          reduce ? Duration.zero : const Duration(milliseconds: 280),
        );
      });
    }
  });

  // QP1 P2a: an upward drag that starts on the controls pulls the Up Next
  // sheet; the cover, band and title keep today's behaviour.
  group('QP1 P2b-1 the Up Next sheet on Classic', () {
    const playback = PlaybackSnapshot(
      queueSongIds: <String>['song-1', 'song-2', 'song-3', 'song-4', 'song-5'],
      currentSongId: 'song-2',
      currentIndex: 1,
      playing: true,
      processingState: AudioProcessingState.ready,
      position: Duration(seconds: 42),
      duration: Duration(minutes: 3, seconds: 30),
      bufferedPosition: Duration(minutes: 1),
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
    );
    const radio = PlaybackSnapshot(
      queueSongIds: <String>[],
      currentSongId: null,
      currentIndex: null,
      playing: true,
      processingState: AudioProcessingState.ready,
      position: Duration.zero,
      duration: Duration.zero,
      bufferedPosition: Duration.zero,
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
      radioStation: RadioStationMetadata(
        stationId: 'r1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );
    final header = find.text('Up Next');
    final overlay = find.byKey(
      const ValueKey<String>('queueOverlayTranslation'),
    );
    // The full layer is mounted (its bar is the marker: the playing song's
    // mini strip is gone, the pinned row replaced it).
    final sheetRow = find.descendant(
      of: find.byType(NowPlayingQueueSheet),
      matching: find.byKey(const ValueKey<String>('queueBottomBar')),
    );
    // The sheet's queue rows that fit on the screen (QU1 D: the list is always
    // mounted, so rows below the screen edge exist but are not "shown").
    final peekRows = find.byElementPredicate((e) {
      final w = e.widget;
      if (w is! QueueTrackRow || w.key is! ValueKey<(String, int)>) {
        return false;
      }
      final box = e.renderObject;
      if (box is! RenderBox || !box.hasSize) return false;
      final view = WidgetsBinding.instance.platformDispatcher.views.first;
      final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
      return bottom <= view.physicalSize.height / view.devicePixelRatio + 1;
    });
    final seek = find.byKey(const ValueKey('nowPlayingSeekSlider'));
    final actionRow = find.byType(NowPlayingActionRow);
    final pause = find.byTooltip('Pause');
    final queueAction = find.byKey(
      const ValueKey<String>('nowPlayingQueueAction'),
    );
    final castStatus = find.byKey(const ValueKey<String>('castStatusLine'));

    Future<ProviderContainer> open(
      WidgetTester tester, {
      PlaybackSnapshot snapshot = playback,
      Size size = const Size(390, 844),
      double textScale = 1,
      NavisPlaybackHandler? handler,
      bool casting = false,
      String castDeviceName = 'Living Room TV',
      bool expand = true,
      String layout = 'classic',
      LyricsList lyrics = const LyricsList(),
    }) async {
      final fakeCast = FakeCastController();
      addTearDown(fakeCast.dispose);
      if (casting) {
        fakeCast.forceSession(
          CastSessionState(
            status: CastStatus.casting,
            device: CastDevice(
              id: 'tv',
              name: castDeviceName,
              kind: CastDeviceKind.upnp,
              lastSeen: DateTime(2026),
            ),
            capabilities: const CastCapabilities(seek: true, volume: true),
            volume: 0.4,
            volumeStep: 5,
            streamMode: CastStreamMode.proxy,
            queueOnReceiver: false,
          ),
        );
      }
      setAdaptiveTestViewport(tester, size);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(playback: snapshot, lyrics: lyrics),
          if (handler != null) audioHandlerProvider.overrideWithValue(handler),
          if (casting) ...<Override>[
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fakeCast),
          ],
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                nowPlayingLayout: layout,
              ),
            ),
          ),
          songByIdProvider.overrideWith(
            (ref, id) => Stream.value(
              SongsTableData(
                id: id,
                title: 'Track $id',
                artistName: 'Row Artist',
                albumName: 'Row Album',
                duration: 180,
                isProvisional: false,
                isExternal: false,
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      Future<void> settle() => textScale == 1
          ? tester.pumpAndSettle()
          : tester.pump(const Duration(seconds: 2));
      await settle();
      if (expand) {
        container.read(playerOverlayStackProvider.notifier).expand();
        await settle();
        await settle();
      }
      return container;
    }

    bool queueOpen(ProviderContainer c) =>
        c.read(playerOverlayStackProvider).contains(PlayerOverlayRoute.queue);
    bool expanded(ProviderContainer c) => c.read(playerSheetExpandedProvider);

    Offset onActions(WidgetTester tester) => tester.getCenter(actionRow.first);
    Offset onCover(WidgetTester tester) =>
        tester.getCenter(find.byType(NowPlayingCover).first);

    Future<TestGesture> hold(
      WidgetTester tester,
      Offset from,
      double dy, {
      int steps = 10,
    }) async {
      final g = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 150));
      for (var i = 0; i < steps; i++) {
        await g.moveBy(Offset(0, dy / steps));
        await tester.pump(const Duration(milliseconds: 16));
      }
      return g;
    }

    Future<void> bounded(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
    }

    /// A slow pull from [from], released: the sheet rests at its peek.
    Future<void> peekFrom(WidgetTester tester, Offset from) async {
      final g = await hold(tester, from, -150);
      await g.up();
      await bounded(tester);
    }

    // Whether the Pause button / seek slider are in the semantics tree.
    bool pauseInTree(WidgetTester tester) =>
        snSemanticsNodesWith(tester, 'Pause') > 0;
    bool seekInTree() =>
        find.semantics.byAction(SemanticsAction.increase).evaluate().isNotEmpty;

    testWidgets('at rest the sheet is mounted but shows no header or rows', (
      tester,
    ) async {
      await open(tester);
      expect(header, findsNothing);
      expect(peekRows, findsNothing);
      expect(find.byType(NowPlayingQueueSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final (name, where) in <(String, Finder Function())>[
      ('action row', () => actionRow),
      ('transport', () => pause),
    ]) {
      testWidgets('a slow drag up from the $name rests at the peek: three '
          'rows, the player stays open, the seek position is untouched', (
        tester,
      ) async {
        final handler = SnRecordingLikePlaybackHandler();
        final container = await open(tester, handler: handler);
        final g = await hold(tester, tester.getCenter(where().first), -120);
        expect(header, findsOneWidget, reason: 'the sheet tracks the finger');
        await g.up();
        await bounded(tester);
        expect(header, findsOneWidget);
        expect(peekRows, findsNWidgets(3));
        expect(queueOpen(container), isFalse);
        expect(expanded(container), isTrue);
        expect(tester.getTopLeft(find.byType(NowPlayingScreen)).dy, 0);
        expect(handler.seekCalls, 0);
        expect(handler.previews, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('A2: a second finger tapping Pause during a held pull '
        'neither throws nor moves the player; the sheet ends at a stop', (
      tester,
    ) async {
      final container = await open(tester);
      final g = await hold(tester, onActions(tester), -100);
      expect(header, findsOneWidget, reason: 'the sheet is rising');
      final g2 = await tester.startGesture(tester.getCenter(pause.first));
      await g2.up();
      await tester.pump(const Duration(milliseconds: 16));
      await g.up();
      await bounded(tester);
      expect(tester.takeException(), isNull);
      expect(expanded(container), isTrue);
      expect(tester.getTopLeft(find.byType(NowPlayingScreen)).dy, 0);
      // At a stop, never mid-travel: Hidden (no header), Peek (three rows
      // under it) or Full (the full layer is mounted).
      final atFull = sheetRow.evaluate().isNotEmpty;
      final atPeek = header.evaluate().isNotEmpty && !atFull;
      expect(
        !atPeek || peekRows.evaluate().length == 3,
        isTrue,
        reason: 'a Peek shows exactly three rows',
      );
    });

    testWidgets('A2: the sheet unmounting mid-claim (rotate away and back) '
        'drops the claim: the next down fling on the cover collapses', (
      tester,
    ) async {
      final container = await open(tester);
      final g = await hold(tester, onActions(tester), -120);
      setAdaptiveTestViewport(tester, const Size(844, 390));
      await tester.pump(const Duration(milliseconds: 100));
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await tester.pump(const Duration(milliseconds: 100));
      await g.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(expanded(container), isTrue);
      // The sheet is back at Hidden (a rotation rebuilds the screen), so a down
      // fling on the cover is the player's own collapse again.
      await tester.flingFrom(onCover(tester), const Offset(0, 400), 1500);
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a plain tap on the action row cast button opens the picker '
        'with the relay attached', (tester) async {
      await open(tester, casting: true);
      await tester.tap(find.byTooltip('Casting to Living Room TV'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey<String>('castDevicePicker')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a plain tap on the transport Pause toggles with the relay '
        'attached', (tester) async {
      final handler = SnTransportRecordingHandler();
      await open(tester, handler: handler);
      await tester.tap(pause.first);
      await tester.pump(const Duration(milliseconds: 100));
      expect(handler.calls, <String>['pause']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Back during a pull returns the sheet and the next pull '
        'starts clean', (tester) async {
      final container = await open(tester);
      final g = await hold(tester, onActions(tester), -150);
      expect(header, findsOneWidget, reason: 'the sheet is rising');
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 16));
      await g.moveBy(const Offset(0, -200));
      await g.up();
      await bounded(tester);
      expect(expanded(container), isTrue);
      expect(header, findsNothing, reason: 'Back returned the sheet to Hidden');
      final g2 = await hold(tester, onActions(tester), -120);
      expect(header, findsOneWidget, reason: 'the next pull starts clean');
      await g2.up();
      await bounded(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a slow drag that starts on the seek bar never pulls the sheet '
        '(A4)', (tester) async {
      final container = await open(tester);
      final g = await hold(tester, tester.getCenter(seek), -150);
      expect(header, findsNothing);
      await g.up();
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(expanded(container), isTrue);
    });

    testWidgets('a horizontal drag on the seek bar seeks and the sheet stays '
        'hidden', (tester) async {
      final handler = SnRecordingLikePlaybackHandler();
      await open(tester, handler: handler);
      final g = await tester.startGesture(tester.getCenter(seek));
      await tester.pump(const Duration(milliseconds: 150));
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(15, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(handler.seekCalls, greaterThan(0));
      expect(header, findsNothing);
    });

    testWidgets('a horizontal swipe on the cover skips and the sheet stays '
        'hidden', (tester) async {
      final handler = SnTransportRecordingHandler();
      await open(tester, handler: handler);
      await tester.flingFrom(onCover(tester), const Offset(-250, 0), 1800);
      await tester.pumpAndSettle();
      expect(handler.calls, contains('next'));
      expect(header, findsNothing);
    });

    testWidgets('a slow drag on the cover does nothing', (tester) async {
      final container = await open(tester);
      final g = await hold(tester, onCover(tester), -150);
      expect(header, findsNothing);
      await g.up();
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(expanded(container), isTrue);
    });

    testWidgets('lyrics on: a drag on the lyrics band never pulls the sheet, '
        'one on the controls does', (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('Lyrics'));
      await tester.pumpAndSettle();
      final g = await hold(tester, const Offset(195, 250), -150);
      await g.up();
      await tester.pumpAndSettle();
      expect(header, findsNothing, reason: 'the band keeps its drag');
      await peekFrom(tester, onActions(tester));
      expect(header, findsOneWidget);
      expect(peekRows, findsNWidgets(3));
    });

    testWidgets('a strong fling up from the controls goes straight to the '
        'full queue (FL1), a moderate one stops at the peek', (tester) async {
      final container = await open(tester);
      await tester.flingFrom(onActions(tester), const Offset(0, -150), 800);
      await bounded(tester);
      expect(queueOpen(container), isFalse);
      expect(peekRows, findsNWidgets(3));
      container.read(playerOverlayStackProvider.notifier).hideQueue();
      await tester.binding.handlePopRoute();
      await bounded(tester);
      expect(header, findsNothing);
      await tester.flingFrom(onActions(tester), const Offset(0, -300), 2400);
      await bounded(tester);
      expect(queueOpen(container), isTrue);
      expect(sheetRow, findsOneWidget);
      expect(overlay, findsNothing);
    });

    testWidgets('the Queue button raises the sheet to full, with no overlay', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.tap(queueAction);
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
      expect(sheetRow, findsOneWidget);
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(overlay, findsNothing, reason: 'the sheet hosts the queue');
      expect(tester.takeException(), isNull);
    });

    testWidgets('showQueue on the open phone player lands in the '
        'sheet, not the overlay', (tester) async {
      final container = await open(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(overlay, findsNothing);
      expect(sheetRow, findsOneWidget);
      container.read(playerOverlayStackProvider.notifier).hideQueue();
      await tester.pumpAndSettle();
      expect(sheetRow, findsNothing);
    });

    // QU1 P2: at full the sheet owns the screen's top edge; its pill sits where
    // the player's own handle was, so a pull from it moves the sheet and the
    // player (whose drag is off at full) stays open.
    testWidgets('QU1 P2: a drag down from the sheet pill at full goes back to '
        'the peek and never collapses the player', (tester) async {
      final container = await open(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(sheetRow, findsOneWidget);
      final pill = find.byWidgetPredicate((w) {
        final c = w is Container ? w.constraints : null;
        return c != null && c.maxWidth == 22 && c.maxHeight == 4;
      });
      final g = await tester.startGesture(tester.getCenter(pill));
      for (var i = 0; i < 12; i++) {
        await g.moveBy(const Offset(0, 40));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await bounded(tester);
      expect(queueOpen(container), isFalse);
      expect(expanded(container), isTrue, reason: 'the player stays open');
      // Always mounted now; the bar is just invisible and inert below full.
      expect(
        tester
            .widget<Opacity>(
              find.ancestor(of: sheetRow, matching: find.byType(Opacity)).first,
            )
            .opacity,
        0,
      );
    });

    testWidgets('queue-only with Now Playing collapsed keeps the overlay, '
        'expanding hands the queue to the sheet', (tester) async {
      final container = await open(tester, expand: false);
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await tester.pumpAndSettle();
      expect(overlay, findsOneWidget);
      expect(sheetRow, findsNothing);
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      expect(overlay, findsNothing);
      expect(sheetRow, findsOneWidget);
    });

    testWidgets('a radio has no sheet: the overlay opens as before', (
      tester,
    ) async {
      final container = await open(tester, snapshot: radio);
      expect(find.byType(NowPlayingQueueSheet), findsNothing);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(overlay, findsOneWidget);
      expect(sheetRow, findsNothing);
    });

    testWidgets('Back: peek, hidden, then the player collapses', (
      tester,
    ) async {
      final container = await open(tester);
      await peekFrom(tester, onActions(tester));
      expect(header, findsOneWidget);
      await tester.binding.handlePopRoute();
      await bounded(tester);
      expect(header, findsNothing);
      expect(expanded(container), isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse);
    });

    testWidgets('one haptic per open and per close: pull, button, Back', (
      tester,
    ) async {
      final container = await open(tester);
      final spy = HapticsSpy.install(tester);
      await tester.flingFrom(onActions(tester), const Offset(0, -300), 2400);
      await bounded(tester);
      expect(queueOpen(container), isTrue);
      expect(await spy.take(tester), ['dragEnd'], reason: 'pull open');
      await tester.binding.handlePopRoute();
      await bounded(tester);
      expect(await spy.take(tester), ['dragEnd'], reason: 'Back close');
      await tester.tap(queueAction);
      await tester.pumpAndSettle();
      expect(await spy.take(tester), ['dragEnd'], reason: 'button open');
    });

    testWidgets('an up-drag on the action row just above the system strip '
        'is claimed', (tester) async {
      const inset = 34.0;
      tester.view
        ..padding = const FakeViewPadding(bottom: inset)
        ..viewPadding = const FakeViewPadding(bottom: inset)
        ..systemGestureInsets = const FakeViewPadding(bottom: inset);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetSystemGestureInsets);
      await open(tester);
      final rect = tester.getRect(actionRow.first);
      // Both insets describe one edge: the strip is the larger, not the sum.
      final stripTop = 844 - inset;
      final y = math.min(rect.bottom - 2, stripTop - 2);
      expect(y, greaterThan(844 - 2 * inset), reason: 'the old double count');
      expect(y, greaterThan(rect.top), reason: 'the row reaches the strip');
      final g = await hold(tester, Offset(rect.center.dx, y), -120);
      expect(header, findsOneWidget, reason: 'claimed: the sheet tracks it');
      await g.up();
      await bounded(tester);
      expect(peekRows, findsNWidgets(3));
    });

    testWidgets('text 2.0 at 320x568: the body cannot pay a row, so the peek '
        'is the header only', (tester) async {
      await open(tester, size: const Size(320, 568), textScale: 2);
      final g = await hold(tester, onActions(tester), -100);
      await g.up();
      await bounded(tester);
      expect(header, findsOneWidget);
      expect(peekRows, findsNothing);
    });

    for (final layout in <String>['classic', 'coverFirst']) {
      testWidgets('$layout casting: the peek shows the cast status and the '
          'action row stays in semantics; full keeps the cast header', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final container = await open(tester, casting: true, layout: layout);
        bool excluded(Finder f) => tester
            .widgetList<ExcludeSemantics>(
              find.ancestor(
                of: f.first,
                matching: find.byType(ExcludeSemantics),
              ),
            )
            .any((w) => w.excluding);
        bool actionRowExcluded() => excluded(actionRow);
        expect(actionRowExcluded(), isFalse);
        expect(excluded(pause), isFalse);
        expect(seekInTree(), isTrue, reason: 'at rest');
        await peekFrom(tester, onActions(tester));
        expect(castStatus, findsOneWidget);
        expect(
          tester.widget<Text>(castStatus).data,
          'Playing on Living Room TV',
        );
        expect(actionRowExcluded(), isFalse);
        expect(excluded(pause), isFalse, reason: 'never covered at the peek');
        expect(seekInTree(), isTrue, reason: 'never covered at the peek');
        container.read(playerOverlayStackProvider.notifier).showQueue();
        await tester.pumpAndSettle();
        expect(sheetRow, findsOneWidget);
        expect(find.byKey(const ValueKey('castStatusLine')), findsOneWidget);
        expect(overlay, findsNothing);
        handle.dispose();
      });
    }

    for (final (size, scale, rows) in <(Size, double, int)>[
      (const Size(390, 844), 1.0, 3),
      (const Size(390, 480), 1.0, 0),
      (const Size(390, 380), 1.0, 0),
      (const Size(390, 480), 2.0, 0),
    ]) {
      testWidgets('peek at ${size.width.toInt()}x${size.height.toInt()} text '
          '$scale ($rows row${rows == 1 ? '' : 's'}): the body re-flows, so '
          'the controls stay in the semantics tree', (tester) async {
        final handle = tester.ensureSemantics();
        await open(tester, size: size, textScale: scale);
        expect(pauseInTree(tester), isTrue, reason: 'at rest');
        expect(seekInTree(), isTrue, reason: 'at rest');
        await peekFrom(tester, onActions(tester));
        expect(peekRows, findsNWidgets(rows));
        expect(pauseInTree(tester), isTrue, reason: 'never covered');
        expect(seekInTree(), isTrue, reason: 'never covered');
        handle.dispose();
      });
    }

    for (final (vp, gi) in <(double, double)>[
      (24, 24),
      (24, 32),
      (34, 34),
      (48, 48),
      (0, 0),
    ]) {
      testWidgets('system edge $vp/$gi: the action row centre claims, a start '
          'inside the real strip does not', (tester) async {
        tester.view
          ..padding = FakeViewPadding(bottom: vp)
          ..viewPadding = FakeViewPadding(bottom: vp)
          ..systemGestureInsets = FakeViewPadding(bottom: gi);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        addTearDown(tester.view.resetSystemGestureInsets);
        await open(tester);
        final strip = math.max(vp, gi);
        final centre = onActions(tester);
        expect(
          centre.dy,
          lessThan(844 - strip),
          reason: 'above the real strip',
        );
        var g = await hold(tester, centre, -120);
        expect(header, findsOneWidget, reason: 'claimed: the sheet tracks it');
        await g.up();
        await bounded(tester);
        expect(peekRows, findsNWidgets(3));
        if (strip == 0) return;
        // A fresh start inside the strip (gesture navigation's home swipe).
        await tester.binding.handlePopRoute();
        await bounded(tester);
        expect(header, findsNothing);
        g = await hold(tester, Offset(195, 844 - strip / 2), -120);
        expect(header, findsNothing, reason: 'the strip belongs to the OS');
        await g.up();
        await bounded(tester);
        expect(header, findsNothing);
      });
    }

    testWidgets('Escape at full closes the sheet, not the player', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.tap(queueAction);
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await bounded(tester);
      expect(queueOpen(container), isFalse);
      expect(expanded(container), isTrue, reason: 'one Escape, one step');
    });

    testWidgets('a slow pull down from the peek that takes away more than '
        'half of it closes the sheet', (tester) async {
      await open(tester);
      await peekFrom(tester, onActions(tester));
      final g = await hold(tester, tester.getCenter(header), 150, steps: 30);
      await g.up();
      await bounded(tester);
      expect(header, findsNothing);
      expect(peekRows, findsNothing);
    });

    testWidgets('a small wobble on the peek leaves it open', (tester) async {
      await open(tester);
      await peekFrom(tester, onActions(tester));
      final g = await hold(tester, tester.getCenter(header), 10, steps: 5);
      await g.up();
      await bounded(tester);
      expect(header, findsOneWidget);
      expect(peekRows, findsNWidgets(3));
    });

    testWidgets('the peek header keeps "Up Next" whole: the cast line sits '
        'under it, never beside', (tester) async {
      await open(tester, casting: true);
      await peekFrom(tester, onActions(tester));
      expect(
        tester.renderObject<RenderParagraph>(header).didExceedMaxLines,
        isFalse,
      );
      expect(
        tester.getRect(header).bottom,
        lessThanOrEqualTo(tester.getRect(castStatus).top + 1),
        reason: 'the cast line sits under the title',
      );
    });

    testWidgets('without casting the peek shows no cast status', (
      tester,
    ) async {
      await open(tester);
      await peekFrom(tester, onActions(tester));
      expect(header, findsOneWidget);
      expect(castStatus, findsNothing);
    });

    // QP1 P2b-2 + A5: the "Show Up Next" semantics action, on the hosted
    // layouts while the sheet is hidden.
    List<(SemanticsNode, int)> showUpNextActions(WidgetTester tester) {
      final found = <(SemanticsNode, int)>[];
      void visit(SemanticsNode node) {
        for (final id
            in node.getSemanticsData().customSemanticsActionIds ?? <int>[]) {
          if (CustomSemanticsAction.getAction(id)!.label == 'Show Up Next') {
            found.add((node, id));
          }
        }
        node.visitChildren((c) {
          visit(c);
          return true;
        });
      }

      visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
      return found;
    }

    for (final layout in <String>['classic', 'coverFirst']) {
      testWidgets('$layout: the "Show Up Next" action sits on the track title '
          'node, raises the peek, and is gone once the sheet is up', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await open(tester, layout: layout);
        final actions = showUpNextActions(tester);
        expect(actions, hasLength(1), reason: 'hidden: offered, once');
        final (node, id) = actions.single;
        expect(
          node.getSemanticsData().label,
          contains('Track song-'),
          reason: 'announced with the track title',
        );
        expect(
          node.rect.height,
          lessThan(400),
          reason: 'not on the screen-wide node',
        );
        tester.semantics.performAction(
          find.semantics.byPredicate((n) => n.id == node.id),
          SemanticsAction.customAction,
          args: id,
        );
        await bounded(tester);
        expect(header, findsOneWidget);
        expect(peekRows, findsNWidgets(3));
        expect(
          showUpNextActions(tester),
          isEmpty,
          reason: 'the sheet has Expand',
        );
        handle.dispose();
      });

      testWidgets('$layout: the "Show Up Next" action is hidden mid-drag', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await open(tester, layout: layout);
        final g = await hold(tester, onActions(tester), -60);
        expect(header, findsOneWidget);
        expect(showUpNextActions(tester), isEmpty);
        await g.up();
        await bounded(tester);
        handle.dispose();
      });
    }

    testWidgets('a radio offers no "Show Up Next" action', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, snapshot: radio, layout: 'coverFirst');
      expect(showUpNextActions(tester), isEmpty);
      handle.dispose();
    });

    testWidgets('the Up Next layout on a narrow tablet renders Cover First '
        'and offers "Show Up Next" (QU1 A2)', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, layout: 'upNext', size: const Size(744, 1133));
      expect(showUpNextActions(tester), isNotEmpty);
      expect(find.byType(NowPlayingUpNextPeek), findsNothing);
      handle.dispose();
    });

    // QU1 A2: Hidden on open, and Back walks Full -> Hidden, Peek -> Hidden,
    // then the player itself.
    for (final layout in <String>['classic', 'coverFirst']) {
      group('QU1 A2 stops ($layout)', () {
        NowPlayingQueueSheetState sheetState(WidgetTester tester) =>
            tester.state<NowPlayingQueueSheetState>(
              find.byType(NowPlayingQueueSheet),
            );

        testWidgets('opening Now Playing starts Hidden, also after leaving it '
            'at the Peek or at Full', (tester) async {
          final container = await open(tester, layout: layout);
          expect(header, findsNothing);
          for (final stop in <String>['peek', 'full']) {
            if (stop == 'peek') {
              expect(sheetState(tester).showPeek(), isTrue);
            } else {
              container.read(playerOverlayStackProvider.notifier).showQueue();
            }
            await bounded(tester);
            if (stop == 'peek') {
              expect(header, findsOneWidget, reason: stop);
            } else {
              expect(queueOpen(container), isTrue, reason: stop);
            }
            container.read(playerOverlayStackProvider.notifier).collapse();
            await bounded(tester);
            container.read(playerOverlayStackProvider.notifier).expand();
            await bounded(tester);
            expect(header, findsNothing, reason: 'Hidden after $stop');
            expect(queueOpen(container), isFalse);
            expect(sheetState(tester).debugValue, 0);
          }
        });

        testWidgets('Back: Full -> Hidden, Peek -> Hidden, Hidden -> the '
            'player collapses', (tester) async {
          final container = await open(tester, layout: layout);
          container.read(playerOverlayStackProvider.notifier).showQueue();
          await bounded(tester);
          expect(sheetState(tester).debugValue, 1);
          await tester.binding.handlePopRoute();
          await bounded(tester);
          expect(queueOpen(container), isFalse);
          expect(expanded(container), isTrue);
          expect(header, findsNothing, reason: 'Full goes to Hidden');
          expect(sheetState(tester).showPeek(), isTrue);
          await bounded(tester);
          await tester.binding.handlePopRoute();
          await bounded(tester);
          expect(header, findsNothing, reason: 'Peek goes to Hidden');
          expect(expanded(container), isTrue);
          await tester.binding.handlePopRoute();
          await bounded(tester);
          expect(expanded(container), isFalse);
        });
      });
    }

    testWidgets('QU1 D one haptic per open and per close at Full: button, '
        'fling down, pull, Back', (tester) async {
      final container = await open(tester);
      final spy = HapticsSpy.install(tester);
      await tester.tap(queueAction);
      await bounded(tester);
      expect(queueOpen(container), isTrue);
      expect(await spy.take(tester), ['dragEnd'], reason: 'button open');
      await tester.flingFrom(
        tester.getCenter(header),
        const Offset(0, 500),
        1200,
      );
      await bounded(tester);
      expect(queueOpen(container), isFalse);
      expect(await spy.take(tester), ['dragEnd'], reason: 'fling-down close');
      await tester.flingFrom(onActions(tester), const Offset(0, -300), 2400);
      await bounded(tester);
      expect(queueOpen(container), isTrue);
      expect(await spy.take(tester), ['dragEnd'], reason: 'pull open');
      await tester.binding.handlePopRoute();
      await bounded(tester);
      expect(queueOpen(container), isFalse);
      expect(await spy.take(tester), ['dragEnd'], reason: 'Back close');
    });

    testWidgets('QU1 D C1: at Full the Now Playing controls are out of '
        'semantics and focus traversal', (tester) async {
      final container = await open(tester);
      final handle = tester.ensureSemantics();
      // The column's own play button, not the sheet's.
      Element columnPause() {
        final inSheet = find
            .descendant(
              of: find.byType(NowPlayingQueueSheet),
              matching: find.byTooltip('Pause'),
            )
            .evaluate()
            .toSet();
        return find
            .byTooltip('Pause')
            .evaluate()
            .firstWhere((e) => !inSheet.contains(e));
      }

      (int, int) excluding(Element e) {
        var focus = 0;
        var semantics = 0;
        e.visitAncestorElements((a) {
          final w = a.widget;
          if (w is ExcludeFocus && w.excluding) focus++;
          if (w is ExcludeSemantics && w.excluding) semantics++;
          return true;
        });
        return (focus, semantics);
      }

      final hidden = excluding(columnPause());
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await bounded(tester);
      final full = excluding(columnPause());
      expect(full.$1, hidden.$1 + 1, reason: 'ExcludeFocus at full');
      expect(full.$2, hidden.$2 + 1, reason: 'ExcludeSemantics at full');
      handle.dispose();
    });

    testWidgets('QU1 D casting: the Full header is CastTitleWithStatus with '
        'the device line', (tester) async {
      final container = await open(tester, casting: true);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await bounded(tester);
      final inSheet = find.descendant(
        of: find.byType(NowPlayingQueueSheet),
        matching: find.byType(CastTitleWithStatus),
      );
      expect(inSheet, findsOneWidget);
      expect(tester.widget<Text>(castStatus).data, 'Playing on Living Room TV');
    });

    testWidgets('a tablet offers no "Show Up Next" action', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, layout: 'coverFirst', size: const Size(900, 1280));
      expect(showUpNextActions(tester), isEmpty);
      handle.dispose();
    });

    for (final layout in <String>['coverFirst']) {
      group('QP1 P2b-2 $layout', () {
        Future<ProviderContainer> openL(
          WidgetTester tester, {
          PlaybackSnapshot snapshot = playback,
          Size size = const Size(390, 844),
          double textScale = 1,
          NavisPlaybackHandler? handler,
          bool expand = true,
          LyricsList lyrics = const LyricsList(),
        }) => open(
          tester,
          layout: layout,
          lyrics: lyrics,
          snapshot: snapshot,
          size: size,
          textScale: textScale,
          handler: handler,
          expand: expand,
        );

        testWidgets('at rest the sheet is mounted but shows nothing', (
          tester,
        ) async {
          await openL(tester);
          expect(header, findsNothing);
          expect(peekRows, findsNothing);
          expect(find.byType(NowPlayingQueueSheet), findsOneWidget);
        });

        for (final (name, where) in <(String, Finder Function())>[
          ('action row', () => actionRow),
          ('transport', () => pause),
        ]) {
          testWidgets('a slow drag up from the $name rests at the peek, the '
              'seek position is untouched', (tester) async {
            final handler = SnRecordingLikePlaybackHandler();
            final container = await openL(tester, handler: handler);
            final g = await hold(tester, tester.getCenter(where().first), -120);
            expect(header, findsOneWidget, reason: 'the sheet tracks it');
            await g.up();
            await bounded(tester);
            expect(header, findsOneWidget);
            expect(peekRows, findsNWidgets(3));
            expect(queueOpen(container), isFalse);
            expect(expanded(container), isTrue);
            expect(tester.getTopLeft(find.byType(NowPlayingScreen)).dy, 0);
            expect(handler.seekCalls, 0);
            expect(handler.previews, isEmpty);
          });
        }

        testWidgets('a slow drag that starts on the seek bar never pulls the '
            'sheet (A4)', (tester) async {
          final container = await openL(tester);
          final g = await hold(tester, tester.getCenter(seek), -150);
          expect(header, findsNothing);
          await g.up();
          await tester.pumpAndSettle();
          expect(header, findsNothing);
          expect(expanded(container), isTrue);
        });

        testWidgets('a horizontal drag on the seek bar seeks, sheet hidden', (
          tester,
        ) async {
          final handler = SnRecordingLikePlaybackHandler();
          await openL(tester, handler: handler);
          final g = await tester.startGesture(tester.getCenter(seek));
          await tester.pump(const Duration(milliseconds: 150));
          for (var i = 0; i < 6; i++) {
            await g.moveBy(const Offset(15, 0));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await g.up();
          await tester.pumpAndSettle();
          expect(handler.seekCalls, greaterThan(0));
          expect(header, findsNothing);
        });

        testWidgets('a horizontal swipe on the cover skips, sheet hidden', (
          tester,
        ) async {
          final handler = SnTransportRecordingHandler();
          await openL(tester, handler: handler);
          await tester.flingFrom(onCover(tester), const Offset(-250, 0), 1800);
          await tester.pumpAndSettle();
          expect(handler.calls, contains('next'));
          expect(header, findsNothing);
        });

        testWidgets('a slow drag on the cover does nothing', (tester) async {
          final container = await openL(tester);
          final g = await hold(tester, onCover(tester), -150);
          expect(header, findsNothing);
          await g.up();
          await tester.pumpAndSettle();
          expect(header, findsNothing);
          expect(expanded(container), isTrue);
        });

        testWidgets('lyrics on: the band keeps its drag, the controls peek', (
          tester,
        ) async {
          await openL(
            tester,
            lyrics: LyricsList(
              structuredLyrics: <StructuredLyrics>[
                StructuredLyrics(
                  synced: false,
                  line: <LyricLine>[
                    for (var i = 0; i < 60; i++) LyricLine(value: 'Line $i'),
                  ],
                ),
              ],
            ),
          );
          await tester.tap(find.byTooltip('Lyrics'));
          await tester.pumpAndSettle();
          final scrollable = find.descendant(
            of: find.byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith(
                    'inline-lyrics-',
                  ),
            ),
            matching: find.byType(Scrollable),
          );
          double offset() =>
              tester.state<ScrollableState>(scrollable.first).position.pixels;
          expect(offset(), 0);
          final g = await hold(tester, const Offset(195, 250), -150);
          await g.up();
          await tester.pumpAndSettle();
          expect(offset(), greaterThan(0), reason: 'the lyrics scrolled');
          expect(header, findsNothing, reason: 'the band keeps its drag');
          await peekFrom(tester, onActions(tester));
          expect(header, findsOneWidget);
          expect(peekRows, findsNWidgets(3));
        });

        testWidgets('a strong fling up from the controls goes to the full '
            'queue (FL1), a moderate one stops at the peek', (tester) async {
          final container = await openL(tester);
          await tester.flingFrom(onActions(tester), const Offset(0, -150), 800);
          await bounded(tester);
          expect(queueOpen(container), isFalse);
          expect(peekRows, findsNWidgets(3));
          container.read(playerOverlayStackProvider.notifier).hideQueue();
          await tester.binding.handlePopRoute();
          await bounded(tester);
          expect(header, findsNothing);
          final spy = HapticsSpy.install(tester);
          await tester.flingFrom(
            onActions(tester),
            const Offset(0, -300),
            2400,
          );
          await bounded(tester);
          expect(queueOpen(container), isTrue);
          expect(sheetRow, findsOneWidget);
          expect(overlay, findsNothing);
          expect(await spy.take(tester), ['dragEnd']);
        });

        testWidgets('the Queue button raises the sheet to full, no overlay', (
          tester,
        ) async {
          final container = await openL(tester);
          await tester.tap(queueAction);
          await tester.pumpAndSettle();
          expect(queueOpen(container), isTrue);
          expect(sheetRow, findsOneWidget);
          expect(find.byType(QueueSheet), findsOneWidget);
          expect(overlay, findsNothing, reason: 'the sheet hosts the queue');
          expect(tester.takeException(), isNull);
        });

        testWidgets('showQueue on the open phone player lands in the sheet', (
          tester,
        ) async {
          final container = await openL(tester);
          container.read(playerOverlayStackProvider.notifier).showQueue();
          await tester.pumpAndSettle();
          expect(overlay, findsNothing);
          expect(sheetRow, findsOneWidget);
          container.read(playerOverlayStackProvider.notifier).hideQueue();
          await tester.pumpAndSettle();
          expect(sheetRow, findsNothing);
        });

        testWidgets('queue-only with Now Playing collapsed keeps the overlay', (
          tester,
        ) async {
          final container = await openL(tester, expand: false);
          container.read(playerOverlayStackProvider.notifier).showQueueOnly();
          await tester.pumpAndSettle();
          expect(overlay, findsOneWidget);
          container.read(playerOverlayStackProvider.notifier).expand();
          await tester.pumpAndSettle();
          expect(overlay, findsNothing);
          expect(sheetRow, findsOneWidget);
        });

        testWidgets('a radio has no sheet: the overlay opens as before', (
          tester,
        ) async {
          final container = await openL(tester, snapshot: radio);
          expect(find.byType(NowPlayingQueueSheet), findsNothing);
          container.read(playerOverlayStackProvider.notifier).showQueue();
          await tester.pumpAndSettle();
          expect(overlay, findsOneWidget);
        });

        testWidgets('Back: peek, hidden, then the player collapses', (
          tester,
        ) async {
          final container = await openL(tester);
          await peekFrom(tester, onActions(tester));
          expect(header, findsOneWidget);
          await tester.binding.handlePopRoute();
          await bounded(tester);
          expect(header, findsNothing);
          expect(expanded(container), isTrue);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(expanded(container), isFalse);
        });

        testWidgets('Escape at the peek closes the peek, then the player', (
          tester,
        ) async {
          final container = await openL(tester, size: const Size(390, 380));
          await peekFrom(tester, onActions(tester));
          expect(header, findsOneWidget);
          // Focus inside Now Playing (the controls are never covered).
          FocusManager.instance.rootScope.descendants
              .firstWhere(
                (n) =>
                    n.canRequestFocus &&
                    n.context
                            ?.findAncestorWidgetOfExactType<
                              NowPlayingScreen
                            >() !=
                        null,
              )
              .requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await bounded(tester);
          expect(header, findsNothing);
          expect(expanded(container), isTrue, reason: 'one Escape, one step');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(expanded(container), isFalse);
        });

        testWidgets('text 2.0 at 320x568: the thresholds reach a peek', (
          tester,
        ) async {
          await openL(tester, size: const Size(320, 568), textScale: 2);
          final g = await hold(tester, onActions(tester), -100);
          await g.up();
          await bounded(tester);
          expect(header, findsOneWidget);
        });

        testWidgets('the controls stay in the semantics tree at the peek', (
          tester,
        ) async {
          final handle = tester.ensureSemantics();
          await openL(tester);
          expect(pauseInTree(tester), isTrue, reason: 'at rest');
          expect(seekInTree(), isTrue, reason: 'at rest');
          await peekFrom(tester, onActions(tester));
          expect(pauseInTree(tester), isTrue, reason: 'never covered');
          expect(seekInTree(), isTrue, reason: 'never covered');
          handle.dispose();
        });
      });
    }
  });

  group('N2a Classic in the shell', () {
    final nowPlaying = find.byType(NowPlayingScreen);
    final pause = find.descendant(
      of: nowPlaying,
      matching: find.byTooltip('Pause'),
    );
    final cover = find.byType(NowPlayingCover);
    final floating = find.byKey(
      const ValueKey<String>('queueOverlayTranslation'),
    );
    final sidePanel = find.byKey(const ValueKey<String>('sidePanel'));

    Future<ProviderContainer> open(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot playback = snActivePlayback,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = snCreateContainerWithDatabase(
        overrides: snAuthenticatedShellOverrides(playback: playback),
      );
      await snPinClassicNowPlaying(container);
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await snPinClassicNowPlaying(container);
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      return container;
    }

    Future<void> flingOnControls(WidgetTester tester, double dy) async {
      // An empty queue shows no transport: use the right-hand column then.
      final from = pause.evaluate().isEmpty
          ? tester.getRect(nowPlaying).centerRight - const Offset(200, 0)
          : tester.getCenter(pause);
      await tester.flingFrom(from, Offset(0, dy), 1000);
      await tester.pumpAndSettle();
    }

    testWidgets('1194x834: a fling up on the controls shows the floating '
        'queue and keeps Now Playing open', (tester) async {
      final container = await open(tester, const Size(1194, 834));
      await flingOnControls(tester, -400);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      expect(floating, findsOneWidget);
      expect(container.read(playerSheetExpandedProvider), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('1376x1032: a fling up on the controls docks the side '
        'panel', (tester) async {
      final container = await open(tester, const Size(1376, 1032));
      await flingOnControls(tester, -400);
      expect(sidePanel, findsOneWidget);
      expect(container.read(playerSheetExpandedProvider), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('1194x834 radio (empty queue): a fling up does not throw', (
      tester,
    ) async {
      final container = await open(
        tester,
        const Size(1194, 834),
        playback: snActivePlayback.copyWith(
          queueSongIds: const <String>[],
          currentSongId: null,
          currentIndex: null,
          radioStation: const RadioStationMetadata(
            stationId: 'radio-1',
            stationName: 'Test Radio',
            streamUrl: 'https://example.com/radio',
          ),
        ),
      );
      await flingOnControls(tester, -400);
      expect(tester.takeException(), isNull);
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    for (final size in const <Size>[Size(1194, 834), Size(951, 669)]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: a fling '
          'down on the controls collapses Now Playing', (tester) async {
        final container = await open(tester, size);
        await flingOnControls(tester, 400);
        expect(container.read(playerSheetExpandedProvider), isFalse);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('1280x800: the side panel restacks Now Playing and closing '
        'it restores the side form, one screen throughout', (tester) async {
      final container = await open(tester, const Size(1280, 800));
      final state = tester.state(nowPlaying);
      expect(tester.getRect(cover).right, lessThan(tester.getRect(pause).left));
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(sidePanel, findsOneWidget);
      expect(tester.getRect(nowPlaying).width, 880);
      expect(tester.getRect(cover).bottom, lessThan(tester.getRect(pause).top));
      container.read(playerOverlayStackProvider.notifier).hideQueue();
      await tester.pumpAndSettle();
      expect(tester.getRect(nowPlaying).width, 1280);
      expect(tester.getRect(cover).right, lessThan(tester.getRect(pause).left));
      expect(tester.state(nowPlaying), same(state));
      expect(tester.takeException(), isNull);
    });
  });

  group('side panel (S4) desktop', () {
    const radio = PlaybackSnapshot(
      queueSongIds: <String>[],
      currentSongId: null,
      currentIndex: null,
      playing: true,
      processingState: AudioProcessingState.ready,
      position: Duration.zero,
      duration: Duration.zero,
      bufferedPosition: Duration.zero,
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
      radioStation: RadioStationMetadata(
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );
    final panel = find.byKey(const ValueKey<String>('sidePanel'));
    Finder byKey(String key) => find.byKey(ValueKey<String>(key));
    Rect pageRect(WidgetTester tester) =>
        tester.getRect(find.byType(DesktopNavigationPresentationScope));
    double barTop(WidgetTester tester) =>
        tester.getTopLeft(byKey('desktopPlayerBar')).dy;
    AppSettingsModel settings(ProviderContainer c) =>
        c.read(appSettingsProvider).requireValue;

    Future<ProviderContainer> pumpPanel(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot playback = snActivePlayback,
      bool? open,
      String? tab,
      String? style,
      DesktopWindowController? window,
      bool casting = false,
      bool reduce = false,
      double? textScale,
      TextDirection? direction,
      bool settle = true,
      List<Override> extra = const <Override>[],
      ValueNotifier<PlaybackSnapshot>? playing,
      LyricsList lyrics = const LyricsList(),
    }) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduce);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      if (textScale != null) {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            desktopRuntime: true,
            playback: playback,
            playing: playing,
            lyrics: lyrics,
          ),
          ...extra,
          songByIdProvider.overrideWith(
            (ref, songId) => Stream.value(snLongMetadataSong),
          ),
          if (window != null)
            desktopWindowControllerProvider.overrideWith((ref) => window),
          if (casting) ...<Override>[
            castingEnabledProvider.overrideWithValue(true),
            connectivityProvider.overrideWith((_) => const Stream.empty()),
            eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
            equalizerProvider.overrideWith(FakeEqController.new),
          ],
        ],
      );
      await snPinClassicNowPlaying(container);
      if (open != null || tab != null) {
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateDesktopSidePanel(open: open, tab: tab);
      }
      if (style != null) {
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateDesktopSidePanelStyle(style);
      }
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: direction == null
              ? testNavisApp
              : NavisApp(
                  splashFactory: NoSplash.splashFactory,
                  debugTextDirection: direction,
                ),
        ),
      );
      if (settle) {
        await tester.pumpAndSettle();
      }
      return container;
    }

    Future<void> resize(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
    }

    // NT1: a toast centres on the whole window, never on the page beside
    // the sidebar or the docked panel.
    for (final open in <bool>[true, false]) {
      testWidgets('1440x900: a toast centres on the window, panel '
          '${open ? 'open' : 'closed'}', (tester) async {
        await pumpPanel(tester, const Size(1440, 900), open: open);
        expect(panel, open ? findsOneWidget : findsNothing);
        AppNoticeScope.maybeOf(
          tester.element(find.byType(DesktopNavigationPresentationScope)),
        )!.show(message: 'Centred', duration: const Duration(seconds: 30));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final pill = find.byKey(const ValueKey<String>('appNoticePill'));
        expect(tester.getCenter(pill).dx, closeTo(720, 1));
        await tester.pump(const Duration(seconds: 31));
        await tester.pumpAndSettle();
      });
    }

    testWidgets('1280x800: the buttons dock the panel beside the page', (
      tester,
    ) async {
      final container = await pumpPanel(tester, const Size(1280, 800));
      expect(panel, findsNothing);

      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      final rect = tester.getRect(panel);
      expect(rect.width, 360);
      expect(rect.right, 1280);
      expect(rect.bottom, closeTo(barTop(tester), 0.5));
      expect(pageRect(tester).right, closeTo(920, 1));
      // Docked, so never the queue route: no overlay, no back/Esc handling.
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(settings(container).desktopSidePanelOpen, isTrue);
      expect(settings(container).desktopSidePanelTab, 'queue');

      await tester.tapAt(const Offset(500, 300));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget, reason: 'a page tap leaves it docked');

      // The Info button switches tab while open, then closes on a repeat.
      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
      expect(settings(container).desktopSidePanelTab, 'info');
      expect(settings(container).desktopSidePanelOpen, isTrue);
      await tester.tap(byKey('sidePanelTab-queue'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingInfoSidePanel), findsNothing);
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(settings(container).desktopSidePanelTab, 'queue');

      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(settings(container).desktopSidePanelOpen, isFalse);
      expect(pageRect(tester).right, closeTo(1280, 1));

      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing, reason: 'the same tab closes it');

      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('sidePanelClose'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(settings(container).desktopSidePanelOpen, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('persisted Info docks on the first settled frame', (
      tester,
    ) async {
      await pumpPanel(tester, const Size(1920, 1080), open: true, tab: 'info');
      expect(panel, findsOneWidget);
      expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
      expect(tester.getRect(panel).right, 1920);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no playback shows no panel, the persisted choice stays', (
      tester,
    ) async {
      final none = snActivePlayback.copyWith(
        queueSongIds: const <String>[],
        currentSongId: null,
      );
      final container = await pumpPanel(
        tester,
        const Size(1920, 1080),
        playback: none,
        open: true,
        tab: 'info',
      );
      expect(panel, findsNothing);
      expect(settings(container).desktopSidePanelOpen, isTrue);
    });

    testWidgets('1024x768: the queue is an overlay; scrim and Esc close it, '
        'the persisted flag stays', (tester) async {
      final container = await pumpPanel(tester, const Size(1024, 768));
      final before = pageRect(tester);
      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      expect(tester.getRect(panel).right, 1024);
      expect(tester.getRect(panel).width, 360);
      expect(pageRect(tester), before, reason: 'the page does not move');
      expect(settings(container).desktopSidePanelOpen, isFalse);

      await tester.tapAt(const Offset(300, 300));
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(panel, findsNothing);

      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(settings(container).desktopSidePanelOpen, isFalse);
      expect(settings(container).desktopSidePanelTab, 'info');
      expect(tester.takeException(), isNull);
    });

    testWidgets('docks from 1200; resizing across it hides, restores and '
        'converts an open overlay', (tester) async {
      final container = await pumpPanel(tester, const Size(1199, 800));
      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      // Widening with the overlay open: the guard docks it, route gone.
      await resize(tester, const Size(1200, 800));
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(tester.getRect(panel).right, 1200);
      expect(settings(container).desktopSidePanelOpen, isTrue);

      // Shrinking hides it but keeps the persisted choice; no overlay.
      await resize(tester, const Size(1100, 800));
      expect(panel, findsNothing);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(settings(container).desktopSidePanelOpen, isTrue);

      // R3: out and back across 1200 never leaves a stray overlay.
      await resize(tester, const Size(1280, 800));
      expect(tester.getRect(panel).right, 1280);
      await resize(tester, const Size(1024, 768));
      expect(panel, findsNothing);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      await resize(tester, const Size(1280, 800));
      expect(panel, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the diagnostics player-overlay queue call at 1280 docks the '
        'panel instead (R3)', (tester) async {
      final container = await pumpPanel(tester, const Size(1280, 800));
      final controller = container.read(playerOverlayStackProvider.notifier);
      // The endpoint's exact sequence (sync_diagnostics_server.dart,
      // /v1/presentation/player-overlay): hide, one frame, show silently.
      controller.hideQueue();
      await tester.pump();
      controller.showQueueOnly(haptic: false);
      await tester.pumpAndSettle();
      // Pinned: the response reads the stack after the frame, so it reports
      // the queue route as already gone and the panel docked.
      expect(container.read(playerOverlayStackProvider), isEmpty);
      expect(tester.getRect(panel).right, 1280);
      expect(settings(container).desktopSidePanelOpen, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a queue route raised at 1280 docks the Queue tab even when '
        'Info was saved (R3)', (tester) async {
      final container = await pumpPanel(
        tester,
        const Size(1280, 800),
        tab: 'info',
      );
      container
          .read(playerOverlayStackProvider.notifier)
          .showQueueOnly(haptic: false);
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(find.byType(NowPlayingInfoSidePanel), findsNothing);
      expect(settings(container).desktopSidePanelTab, 'queue');
    });

    testWidgets('widening past 1200 with the overlay open shows the docked '
        'panel in the same frame', (tester) async {
      await pumpPanel(tester, const Size(1199, 800));
      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);

      tester.view.physicalSize = const Size(1280, 800);
      await tester.pump();
      expect(panel, findsOneWidget, reason: 'no frame without a panel');
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
    });

    testWidgets('a queue route after an Info overlay was widened and closed '
        'docks the Queue tab', (tester) async {
      final container = await pumpPanel(tester, const Size(1199, 800));
      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);

      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);

      container
          .read(playerOverlayStackProvider.notifier)
          .showQueueOnly(haptic: false);
      await tester.pumpAndSettle();
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(find.byType(NowPlayingInfoSidePanel), findsNothing);
      expect(settings(container).desktopSidePanelTab, 'queue');
    });

    testWidgets('two quick toggles at 1280 both count: the second sees the '
        'first', (tester) async {
      final container = await pumpPanel(tester, const Size(1280, 800));
      // No pump between the taps: the settings stream has not re-emitted.
      await tester.tap(byKey('desktopQueueButton'));
      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      expect(settings(container).desktopSidePanelOpen, isFalse);
      expect(panel, findsNothing);

      await tester.tap(byKey('desktopQueueButton'));
      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(settings(container).desktopSidePanelOpen, isTrue);
      expect(settings(container).desktopSidePanelTab, 'info');
      expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    Future<void> ctrlJ(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    testWidgets('Ctrl+J toggles the docked panel at 1280', (tester) async {
      final container = await pumpPanel(tester, const Size(1280, 800));
      await ctrlJ(tester);
      expect(panel, findsOneWidget);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      await ctrlJ(tester);
      expect(panel, findsNothing);
      expect(settings(container).desktopSidePanelOpen, isFalse);
    });

    testWidgets('Ctrl+J toggles the overlay at 1024', (tester) async {
      final container = await pumpPanel(tester, const Size(1024, 768));
      await ctrlJ(tester);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      await ctrlJ(tester);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
    });

    testWidgets('the button of the tab on screen is primary; the count of '
        'actions is unchanged', (tester) async {
      await pumpPanel(tester, const Size(1280, 800), open: true);
      final primary = Theme.of(tester.element(byKey('desktopPlayerBar')))
          .colorScheme
          .primary;
      Color? colorOf(String key) => tester
          .widget<Icon>(
            find.descendant(of: byKey(key), matching: find.byType(Icon)).first,
          )
          .color;
      expect(colorOf('desktopQueueButton'), primary);
      expect(colorOf('desktopPlayerMediaInfoButton'), isNot(primary));
      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(colorOf('desktopPlayerMediaInfoButton'), primary);
      expect(colorOf('desktopQueueButton'), isNot(primary));
      expect(byKey('desktopPlayerCastButton'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('casting on at 1280 docks beside a one-row bar', (
      tester,
    ) async {
      await pumpPanel(tester, const Size(1280, 800), casting: true, open: true);
      expect(panel, findsOneWidget);
      expect(byKey('desktopPlayerCastButton'), findsOneWidget);
      expect(tester.getSize(byKey('desktopPlayerBar')), const Size(1280, 72));
      expect(tester.takeException(), isNull);
    });

    testWidgets('radio shows the radio line and disables Queue and Info', (
      tester,
    ) async {
      await pumpPanel(
        tester,
        const Size(1280, 800),
        playback: radio,
        open: true,
      );
      expect(panel, findsOneWidget);
      expect(find.text('Queue is unavailable for radio'), findsWidgets);
      expect(
        desktopActionButton(tester, 'desktopQueueButton').onPressed,
        isNull,
      );
      expect(
        desktopActionButton(tester, 'desktopPlayerMediaInfoButton').onPressed,
        isNull,
      );
      await tester.tap(byKey('sidePanelTab-info'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('RTL docks the panel at the left edge', (tester) async {
      await pumpPanel(
        tester,
        const Size(1280, 800),
        open: true,
        direction: TextDirection.rtl,
      );
      final rect = tester.getRect(panel);
      expect(rect.left, 0);
      expect(rect.width, 360);
      expect(tester.takeException(), isNull);
    });

    for (final tab in const <String>['queue', 'info']) {
      testWidgets('text 2.0 at 1280 ($tab): the header grows, no overflow', (
        tester,
      ) async {
        await pumpPanel(
          tester,
          const Size(1280, 800),
          open: true,
          tab: tab,
          textScale: 2,
        );
        expect(panel, findsOneWidget);
        expect(tester.getSize(panel).width, 360);
        expectSidePanelLabelsUnclipped(tester);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Reduced Motion: the docked panel and the overlay are in '
        'place after one pump', (tester) async {
      await pumpPanel(
        tester,
        const Size(1280, 800),
        open: true,
        reduce: true,
        settle: false,
      );
      // The settings stream lands on a later frame than the first build.
      for (var i = 0; i < 100 && panel.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(panel, findsOneWidget);
      // Measured against the page: the whole shell may still be settling.
      expect(
        tester.getRect(panel).left,
        closeTo(pageRect(tester).right, 0.01),
        reason: 'the panel itself travels nothing',
      );
      await tester.pumpAndSettle();

      await resize(tester, const Size(1024, 768));
      await tester.tap(byKey('desktopQueueButton'));
      await tester.pump();
      expect(tester.getRect(panel).right, 1024, reason: 'nothing travels');
      expect(tester.takeException(), isNull);
    });

    testWidgets('tab order runs page, panel, then the player bar', (
      tester,
    ) async {
      await pumpPanel(tester, const Size(1280, 800), open: true);
      NumericFocusOrder orderOf(Finder child) =>
          tester
                  .widget<FocusTraversalOrder>(
                    find
                        .ancestor(
                          of: child,
                          matching: find.byType(FocusTraversalOrder),
                        )
                        .first,
                  )
                  .order
              as NumericFocusOrder;
      expect(orderOf(panel).order, 25);
      expect(
        orderOf(find.byType(DesktopNavigationPresentationScope)).order,
        20,
      );
      expect(orderOf(byKey('desktopPlayerBar')).order, 30);
    });

    testWidgets('1200x800 with the panel docked: every tab lays out in '
        'the 599 px page', (tester) async {
      final container = await pumpPanel(
        tester,
        const Size(1200, 800),
        open: true,
      );
      expect(pageRect(tester).width, closeTo(599, 1));
      final router = container.read(appRouterProvider);
      for (final route in <String>[
        AppRoutes.library,
        AppRoutes.search,
        AppRoutes.settings,
        AppRoutes.home,
      ]) {
        router.go(route);
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget, reason: route);
        expect(tester.takeException(), isNull, reason: route);
      }
    });

    group('S4b floating', () {
      Future<void> setStyle(
        WidgetTester tester,
        ProviderContainer container,
        String style,
      ) async {
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateDesktopSidePanelStyle(style);
        await tester.pumpAndSettle();
      }

      testWidgets('floating 1280x800: the queue is an overlay over the page', (
        tester,
      ) async {
        final container = await pumpPanel(
          tester,
          const Size(1280, 800),
          style: 'floating',
        );
        final before = pageRect(tester);
        await tester.tap(byKey('desktopQueueButton'));
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        expect(tester.getRect(panel).width, 360);
        expect(tester.getRect(panel).right, 1280);
        expect(pageRect(tester), before, reason: 'the page does not move');
        expect(settings(container).desktopSidePanelOpen, isFalse);

        await tester.tapAt(const Offset(300, 300));
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(panel, findsNothing);

        await tester.tap(byKey('desktopPlayerMediaInfoButton'));
        await tester.pumpAndSettle();
        expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(settings(container).desktopSidePanelTab, 'info');
        expect(settings(container).desktopSidePanelOpen, isFalse);
        expect(tester.takeException(), isNull);
      });

      testWidgets('floating 1920x1080 with persisted open: true shows no '
          'panel', (tester) async {
        final container = await pumpPanel(
          tester,
          const Size(1920, 1080),
          open: true,
          tab: 'info',
          style: 'floating',
        );
        expect(panel, findsNothing);
        expect(settings(container).desktopSidePanelOpen, isTrue);
      });

      testWidgets('floating: resizing across 1200 keeps the overlay and '
          'never docks', (tester) async {
        final container = await pumpPanel(
          tester,
          const Size(1024, 768),
          style: 'floating',
        );
        await tester.tap(byKey('desktopQueueButton'));
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isTrue);

        await resize(tester, const Size(1280, 800));
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        expect(tester.getRect(panel).right, 1280);
        expect(settings(container).desktopSidePanelOpen, isFalse);

        await resize(tester, const Size(1100, 800));
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        expect(tester.getRect(panel).right, 1100);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Ctrl+J toggles the overlay at 1280 in floating', (
        tester,
      ) async {
        final container = await pumpPanel(
          tester,
          const Size(1280, 800),
          style: 'floating',
        );
        await ctrlJ(tester);
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        await ctrlJ(tester);
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(settings(container).desktopSidePanelOpen, isFalse);
      });

      testWidgets('docked -> floating while docked hides the panel and '
          'keeps open; back to docked restores it', (tester) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        await tester.tap(byKey('desktopPlayerMediaInfoButton'));
        await tester.pumpAndSettle();
        expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);

        await setStyle(tester, container, 'floating');
        expect(panel, findsNothing);
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(settings(container).desktopSidePanelOpen, isTrue);
        expect(pageRect(tester).right, closeTo(1280, 1));

        await setStyle(tester, container, 'docked');
        expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
        expect(tester.getRect(panel).right, 1280);
        expect(tester.takeException(), isNull);
      });

      testWidgets('floating -> docked with the overlay open hands over to '
          'the docked panel on the overlay tab', (tester) async {
        final container = await pumpPanel(
          tester,
          const Size(1280, 800),
          style: 'floating',
        );
        await tester.tap(byKey('desktopPlayerMediaInfoButton'));
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isTrue);

        await setStyle(tester, container, 'docked');
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(tester.getRect(panel).right, 1280);
        expect(pageRect(tester).right, closeTo(920, 1));
        expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
        expect(settings(container).desktopSidePanelTab, 'info');
        expect(settings(container).desktopSidePanelOpen, isTrue);
        expect(tester.takeException(), isNull);
      });

      // The post-frame guard re-reads the style through the same helper; the
      // same-frame race is not widget-testable (pump runs the callback), so
      // this pins the settled path: a queue route raised in Floating at 1280
      // stays an overlay and never persists open.
      testWidgets('a queue route raised at 1280 in floating stays an '
          'overlay after settling', (tester) async {
        final container = await pumpPanel(
          tester,
          const Size(1280, 800),
          style: 'floating',
        );
        container
            .read(playerOverlayStackProvider.notifier)
            .showQueueOnly(haptic: false);
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        expect(panel, findsOneWidget);
        expect(tester.getRect(panel).right, 1280);
        expect(settings(container).desktopSidePanelOpen, isFalse);
        expect(tester.takeException(), isNull);
      });

      testWidgets('RTL floating at 1280: panel at left 0', (tester) async {
        await pumpPanel(
          tester,
          const Size(1280, 800),
          style: 'floating',
          direction: TextDirection.rtl,
        );
        await tester.tap(byKey('desktopQueueButton'));
        await tester.pumpAndSettle();
        final rect = tester.getRect(panel);
        expect(rect.left, 0);
        expect(rect.width, 360);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Reduced Motion floating at 1280: one pump reaches the '
          'final rect', (tester) async {
        await pumpPanel(
          tester,
          const Size(1280, 800),
          style: 'floating',
          reduce: true,
        );
        await tester.tap(byKey('desktopQueueButton'));
        await tester.pump();
        expect(tester.getRect(panel).right, 1280, reason: 'nothing travels');
        expect(tester.takeException(), isNull);
      });

      for (final tab in const <String>['queue', 'info']) {
        testWidgets('text 2.0 floating 1280 ($tab): no exception', (
          tester,
        ) async {
          await pumpPanel(
            tester,
            const Size(1280, 800),
            style: 'floating',
            textScale: 2,
          );
          await tester.tap(
            byKey(
              tab == 'queue'
                  ? 'desktopQueueButton'
                  : 'desktopPlayerMediaInfoButton',
            ),
          );
          await tester.pumpAndSettle();
          expect(panel, findsOneWidget);
          expect(tester.getSize(panel).width, 360);
          expectSidePanelLabelsUnclipped(tester);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('the queue button is primary while the floating overlay '
          'shows', (tester) async {
        await pumpPanel(tester, const Size(1280, 800), style: 'floating');
        final primary = Theme.of(tester.element(byKey('desktopPlayerBar')))
            .colorScheme
            .primary;
        Color? colorOf(String key) => tester
            .widget<Icon>(
              find
                  .descendant(of: byKey(key), matching: find.byType(Icon))
                  .first,
            )
            .color;
        expect(colorOf('desktopQueueButton'), isNot(primary));
        await tester.tap(byKey('desktopQueueButton'));
        await tester.pumpAndSettle();
        expect(colorOf('desktopQueueButton'), primary);
        expect(colorOf('desktopPlayerMediaInfoButton'), isNot(primary));
      });

      testWidgets('Mini Player mode ignores the style', (tester) async {
        final window = DesktopWindowController.fallback(desktopRuntime: true);
        final container = await pumpPanel(
          tester,
          const Size(1280, 800),
          open: true,
          style: 'floating',
          window: window,
        );
        expect(panel, findsNothing);
        await window.setMiniPlayerMode(true);
        tester.view.physicalSize = const Size(720, 405);
        // The playing Mini Player never settles; a few frames are enough.
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          find.byKey(const ValueKey('desktopMiniPlayerSurface')),
          findsOneWidget,
        );
        expect(panel, findsNothing);
        expect(container.read(queueOverlayVisibleProvider), isFalse);

        await window.setMiniPlayerMode(false);
        tester.view.physicalSize = const Size(1280, 800);
        await tester.pumpAndSettle();
        expect(panel, findsNothing, reason: 'floating: persisted open is idle');
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(tester.takeException(), isNull);
      });
    });

    Future<void> goldenAfterRest(WidgetTester tester, String name) async {
      await expectLater(
        find.byKey(const ValueKey<String>('appShellScaffold')),
        matchesGoldenFile('goldens/$name.png'),
      );
      await tester.pump(const Duration(milliseconds: 201));
    }

    testWidgets('golden: docked Queue tab 1280x800', (tester) async {
      await pumpPanel(tester, const Size(1280, 800), open: true, tab: 'queue');
      expect(panel, findsOneWidget);
      await goldenAfterRest(tester, 'desktop_side_panel_queue_1280x800');
    });

    testWidgets('golden: docked Info tab 1920x1080', (tester) async {
      await pumpPanel(tester, const Size(1920, 1080), open: true, tab: 'info');
      expect(panel, findsOneWidget);
      await goldenAfterRest(tester, 'desktop_side_panel_info_1920x1080');
    });

    // The overlay scrim is a static black 0.32 (the retired overlay faded to
    // 0.45); the golden pins the panel above it with the bar left uncovered.
    testWidgets('golden: overlay Queue 1024x768', (tester) async {
      await pumpPanel(tester, const Size(1024, 768));
      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      await goldenAfterRest(tester, 'desktop_side_panel_overlay_1024x768');
    });
    // ---- N5a: desktop Now Playing stage (T4). Every test is red until the
    // stage host exists; Critique R1 overrides the brief body where it differs.
    group('desktop stage (N5a)', () {
      // The stage's title marquee repeats for as long as it shows (#569) and
      // the long fixture title overflows, so pumpAndSettle would never end.
      Future<void> settle(WidgetTester tester) async {
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      final stage = byKey('desktopStage');
      final bar = byKey('desktopPlayerBar');
      final barCover = find.descendant(
        of: bar,
        matching: find.byTooltip('Now Playing'),
      );
      final stageLyricsPane = byKey('stageLyrics');
      final inlineLyrics = find.byWidgetPredicate((w) {
        final key = w.key;
        return key is ValueKey<String> &&
            key.value.startsWith('inline-lyrics-');
      });

      Future<void> esc(WidgetTester tester) async {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
      }

      Future<void> openStage(WidgetTester tester) async {
        await tester.tap(barCover);
        await settle(tester);
        expect(stage, findsOneWidget);
      }

      Future<void> chord(WidgetTester tester, LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await settle(tester);
      }

      testWidgets('(a) cover opens the stage, the bar slides away, the '
          'chevron closes it', (tester) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        expect(stage, findsNothing);
        await openStage(tester);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(bar, findsNothing);
        final r = tester.getRect(stage);
        expect(r.bottom, 800);
        expect(r.left, closeTo(241, 1));
        await tester.tap(byKey('nowPlayingCloseButton'));
        await settle(tester);
        expect(stage, findsNothing);
        expect(bar, findsOneWidget);
        expect(container.read(playerSheetExpandedProvider), isFalse);
        expect(tester.takeException(), isNull);
      });

      testWidgets('(b) bar Lyrics opens the stage on lyrics; Esc returns to '
          'the cover, the next Esc closes', (tester) async {
        await pumpPanel(tester, const Size(1280, 800));
        await tester.tap(byKey('desktopPlayerLyricsButton'));
        await settle(tester);
        expect(stage, findsOneWidget);
        expect(stageLyricsPane, findsOneWidget);
        await esc(tester);
        expect(stage, findsOneWidget);
        expect(stageLyricsPane, findsNothing);
        await esc(tester);
        expect(stage, findsNothing);
        expect(bar, findsOneWidget);
      });

      testWidgets('(c) quick search over the stage: Esc closes only it', (
        tester,
      ) async {
        await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        await chord(tester, LogicalKeyboardKey.keyF);
        final field = byKey('desktopQuickSearchField');
        expect(field, findsOneWidget);
        await esc(tester);
        expect(field, findsNothing);
        expect(stage, findsOneWidget);
        await esc(tester);
        expect(stage, findsNothing);
      });

      testWidgets('(c) 1024x768: Esc closes the overlay panel, then the '
          'stage', (tester) async {
        final container = await pumpPanel(tester, const Size(1024, 768));
        await openStage(tester);
        await tester.tap(byKey('nowPlayingQueueAction'));
        await settle(tester);
        expect(panel, findsOneWidget);
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        await esc(tester);
        expect(panel, findsNothing);
        expect(stage, findsOneWidget);
        await esc(tester);
        expect(stage, findsNothing);
      });

      testWidgets('(c) 1280x800 docked panel: Esc closes the stage, the '
          'panel stays', (tester) async {
        final container = await pumpPanel(
          tester,
          const Size(1280, 800),
          open: true,
          tab: 'queue',
        );
        expect(panel, findsOneWidget);
        await openStage(tester);
        await esc(tester);
        expect(stage, findsNothing);
        expect(panel, findsOneWidget);
        expect(settings(container).desktopSidePanelOpen, isTrue);
      });

      testWidgets('(d) NP settings sheet over the stage: Esc closes only '
          'the sheet', (tester) async {
        await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        await tester.tap(byKey('nowPlayingSettingsAction'));
        await settle(tester);
        expect(byKey('nowPlayingSettingsSheet'), findsOneWidget);
        await esc(tester);
        expect(byKey('nowPlayingSettingsSheet'), findsNothing);
        expect(stage, findsOneWidget);
      });

      testWidgets('(d2) lyrics + NP settings sheet: Esc closes the sheet, '
          'then lyrics, then the stage', (tester) async {
        await pumpPanel(tester, const Size(1280, 800));
        await tester.tap(byKey('desktopPlayerLyricsButton'));
        await settle(tester);
        expect(stageLyricsPane, findsOneWidget);
        await tester.tap(byKey('nowPlayingSettingsAction'));
        await settle(tester);
        expect(byKey('nowPlayingSettingsSheet'), findsOneWidget);
        await esc(tester);
        expect(byKey('nowPlayingSettingsSheet'), findsNothing);
        expect(stageLyricsPane, findsOneWidget, reason: 'sheet took the Esc');
        expect(stage, findsOneWidget);
        await esc(tester);
        expect(stageLyricsPane, findsNothing);
        expect(stage, findsOneWidget);
        await esc(tester);
        expect(stage, findsNothing);
      });

      // N5c: the bar's Lyrics button opens the stage in lyrics mode, never
      // the inline swap.

      testWidgets('(n5c-a) the bar Lyrics button opens the stage in lyrics '
          'mode; Esc returns to rest, Esc closes', (tester) async {
        await pumpPanel(tester, const Size(1280, 800));
        await tester.tap(byKey('desktopPlayerLyricsButton'));
        await settle(tester);
        expect(stage, findsOneWidget);
        expect(stageLyricsPane, findsOneWidget);
        expect(inlineLyrics, findsNothing);
        await esc(tester);
        expect(stageLyricsPane, findsNothing);
        expect(stage, findsOneWidget);
        await esc(tester);
        expect(stage, findsNothing);
      });

      testWidgets('(n5c-b) 1280 + docked Queue + lyrics mode is header mode: '
          'no cover in the body', (tester) async {
        await pumpPanel(
          tester,
          const Size(1280, 800),
          open: true,
          tab: 'queue',
        );
        await tester.tap(byKey('desktopPlayerLyricsButton'));
        await settle(tester);
        expect(stageLyricsPane, findsOneWidget);
        expect(
          find.descendant(of: stage, matching: find.byType(NowPlayingCover)),
          findsNothing,
        );
      });

      testWidgets('(d3) a lyrics open does not leak into a later open', (
        tester,
      ) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        await tester.tap(byKey('desktopPlayerLyricsButton'));
        await settle(tester);
        expect(stageLyricsPane, findsOneWidget);
        await esc(tester);
        await esc(tester);
        expect(stage, findsNothing);
        container.read(playerOverlayStackProvider.notifier).expand();
        await settle(tester);
        expect(stage, findsOneWidget);
        expect(stageLyricsPane, findsNothing);
      });

      testWidgets('(d4) the bar keeps its State across the slide back in', (
        tester,
      ) async {
        await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        await tester.tap(byKey('nowPlayingCloseButton'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        final barState = find.ancestor(
          of: bar,
          matching: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_DesktopPlayerBar',
          ),
        );
        expect(barState, findsOneWidget, reason: 'bar is mid-slide');
        final during = tester.state(barState);
        await settle(tester);
        expect(identical(tester.state(barState), during), isTrue);
      });

      testWidgets('(d5) the outgoing stage ignores pointers while it fades', (
        tester,
      ) async {
        await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        await tester.tap(byKey('nowPlayingCloseButton'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(stage, findsOneWidget, reason: 'still fading out');
        final ignoring = tester
            .widgetList<IgnorePointer>(
              find.ancestor(of: stage, matching: find.byType(IgnorePointer)),
            )
            .any((w) => w.ignoring);
        expect(ignoring, isTrue);
        await settle(tester);
      });

      testWidgets('(e) one Esc closes once and the stage stays closed', (
        tester,
      ) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        final changes = <bool>[];
        final sub = container.listen<bool>(
          playerSheetExpandedProvider,
          (_, next) => changes.add(next),
        );
        addTearDown(sub.close);
        await esc(tester);
        // R1: never a toggle(): a single true -> false, no reopen.
        expect(changes, <bool>[false]);
        await settle(tester);
        expect(stage, findsNothing);
        expect(container.read(playerSheetExpandedProvider), isFalse);
      });

      group('Mini Player (f)', () {
        Future<(ProviderContainer, DesktopWindowController)> pumpMini(
          WidgetTester tester,
          Size size,
        ) async {
          final window = DesktopWindowController.fallback(desktopRuntime: true);
          final container = await pumpPanel(tester, size, window: window);
          return (container, window);
        }

        testWidgets('the stage button enters mini mode and closes the stage; '
            'leaving restores the bar', (tester) async {
          final (container, window) = await pumpMini(
            tester,
            const Size(1280, 800),
          );
          await openStage(tester);
          await tester.tap(byKey('desktopStageMiniPlayerButton'));
          await settle(tester);
          expect(window.isMiniPlayerMode, isTrue);
          tester.view.physicalSize = const Size(720, 405);
          await settle(tester);
          expect(byKey('desktopMiniPlayerSurface'), findsOneWidget);
          expect(container.read(playerSheetExpandedProvider), isFalse);
          expect(tester.takeException(), isNull);
          await window.setMiniPlayerMode(false);
          tester.view.physicalSize = const Size(1280, 800);
          await settle(tester);
          expect(bar, findsOneWidget);
          expect(stage, findsNothing);
        });

        testWidgets('shrinking below 800x600 then Switch to Mini Player '
            'closes the stage at once', (tester) async {
          final (container, window) = await pumpMini(
            tester,
            const Size(1280, 800),
          );
          await openStage(tester);
          tester.view.physicalSize = const Size(799, 599);
          await tester.pump();
          await tester.pump(
            DesktopWindowController.resizeSettleInterval +
                const Duration(milliseconds: 1),
          );
          await tester.pump();
          expect(find.text('Switch to Mini Player'), findsOneWidget);
          await tester.tap(find.text('Switch to Mini Player'));
          await tester.pump();
          // R1: the transition request itself closes it, before the resize.
          expect(container.read(playerSheetExpandedProvider), isFalse);
          tester.view.physicalSize = const Size(720, 405);
          await settle(tester);
          expect(window.isMiniPlayerMode, isTrue);
          await window.setMiniPlayerMode(false);
          tester.view.physicalSize = const Size(1280, 800);
          await settle(tester);
          expect(bar, findsOneWidget);
          expect(stage, findsNothing);
          expect(tester.takeException(), isNull);
        });

        testWidgets('cancelling the resize gate keeps the stage up', (
          tester,
        ) async {
          final (container, _) = await pumpMini(tester, const Size(1280, 800));
          await openStage(tester);
          tester.view.physicalSize = const Size(799, 599);
          await tester.pump();
          await tester.pump(
            DesktopWindowController.resizeSettleInterval +
                const Duration(milliseconds: 1),
          );
          await tester.pump();
          expect(find.text('Restore Desktop Size'), findsOneWidget);
          tester.view.physicalSize = const Size(1280, 800);
          await settle(tester);
          expect(stage, findsOneWidget);
          expect(container.read(playerSheetExpandedProvider), isTrue);
        });

        testWidgets('with the diagnostics override set, mini mode clears '
            'it', (tester) async {
          final (container, window) = await pumpMini(
            tester,
            const Size(1280, 800),
          );
          container
              .read(desktopNowPlayingDiagnosticsProvider.notifier)
              .setVisible(true);
          await settle(tester);
          expect(stage, findsOneWidget);
          await tester.tap(byKey('desktopStageMiniPlayerButton'));
          await settle(tester);
          expect(container.read(desktopNowPlayingDiagnosticsProvider), isNull);
          tester.view.physicalSize = const Size(720, 405);
          await settle(tester);
          await window.setMiniPlayerMode(false);
          tester.view.physicalSize = const Size(1280, 800);
          await settle(tester);
          expect(stage, findsNothing);
          expect(bar, findsOneWidget);
        });
      });

      testWidgets('(g) panel toggle docks beside the stage without a '
          'remount', (tester) async {
        await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        final before = tester.state(find.byType(NowPlayingScreen));
        await tester.tap(byKey('desktopStageSidePanelButton'));
        await settle(tester);
        expect(panel, findsOneWidget);
        expect(tester.getRect(stage).right, closeTo(1280 - 360, 1));
        // New expectation (no existing "panel bottom == bar top" test for the
        // stage): the bar is gone, so the panel runs to the window bottom.
        expect(tester.getRect(panel).bottom, closeTo(800, 0.5));
        expect(tester.state(find.byType(NowPlayingScreen)), same(before));
        await tester.tap(byKey('desktopStageSidePanelButton'));
        await settle(tester);
        expect(panel, findsNothing);
      });

      testWidgets('(g) 1024: the panel toggle opens the overlay over the '
          'stage', (tester) async {
        await pumpPanel(tester, const Size(1024, 768));
        await openStage(tester);
        await tester.tap(byKey('desktopStageSidePanelButton'));
        await settle(tester);
        expect(panel, findsOneWidget);
        expect(tester.getRect(panel).right, 1024);
        expect(stage, findsOneWidget);
      });

      testWidgets('(h) the stage Queue action docks, never the overlay', (
        tester,
      ) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        var overlayShown = false;
        final sub = container.listen<bool>(
          queueOverlayVisibleProvider,
          (_, next) => overlayShown |= next,
        );
        addTearDown(sub.close);
        await tester.tap(byKey('nowPlayingQueueAction'));
        await settle(tester);
        expect(panel, findsOneWidget);
        expect(overlayShown, isFalse);
      });

      testWidgets('(i) resizing while open keeps the same screen state and '
          'its lyrics flag', (tester) async {
        await pumpPanel(tester, const Size(1280, 800));
        await tester.tap(byKey('desktopPlayerLyricsButton'));
        await settle(tester);
        final before = tester.state(find.byType(NowPlayingScreen));
        expect(stageLyricsPane, findsOneWidget);
        // The shared resize() settles, which the marquee never allows here.
        tester.view.physicalSize = const Size(1100, 800);
        await settle(tester);
        tester.view.physicalSize = const Size(1280, 800);
        await settle(tester);
        expect(tester.state(find.byType(NowPlayingScreen)), same(before));
        expect(stageLyricsPane, findsOneWidget);
        tester.view.physicalSize = const Size(800, 600);
        await settle(tester);
        expect(stage, findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('(i) text scale 2.0 at 800x600 does not overflow', (
        tester,
      ) async {
        await pumpPanel(tester, const Size(800, 600), textScale: 2);
        await openStage(tester);
        expect(tester.takeException(), isNull);
      });

      testWidgets('(j) Cmd+4 closes the stage and shows the page', (
        tester,
      ) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        await chord(tester, LogicalKeyboardKey.digit4);
        expect(stage, findsNothing);
        expect(bar, findsOneWidget);
        expect(container.read(playerSheetExpandedProvider), isFalse);
      });

      testWidgets('(j) the album link in the title block closes the stage', (
        tester,
      ) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        await tester.tap(
          find.descendant(
            of: stage,
            matching: find.textContaining(snLongMetadataSong.albumName!),
          ),
        );
        await settle(tester);
        expect(stage, findsNothing);
        expect(bar, findsOneWidget);
        // The album page's failed fetch keeps a Riverpod retry timer alive;
        // dropping the tree and the container ends it.
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      });

      testWidgets('(k) reduced motion: one pump swaps bar for stage at full '
          'opacity', (tester) async {
        await pumpPanel(tester, const Size(1280, 800), reduce: true);
        await tester.tap(barCover);
        await tester.pump();
        expect(stage, findsOneWidget);
        expect(bar, findsNothing);
        final fades = tester
            .widgetList<FadeTransition>(
              find.ancestor(of: stage, matching: find.byType(FadeTransition)),
            )
            .toList();
        expect(fades, isNotEmpty);
        for (final f in fades) {
          expect(f.opacity.value, 1);
        }
      });

      testWidgets('(l) after Esc focus is not lost: Space toggles play', (
        tester,
      ) async {
        final handler = SnTransportRecordingHandler();
        await pumpPanel(
          tester,
          const Size(1280, 800),
          extra: <Override>[audioHandlerProvider.overrideWithValue(handler)],
        );
        await openStage(tester);
        await esc(tester);
        expect(stage, findsNothing);
        final focus = FocusManager.instance.primaryFocus;
        expect(focus, isNotNull);
        expect(focus!.context, isNotNull, reason: 'a focused widget exists');
        // The shell route's own modal scope: past the stage, below the root.
        expect(focus, isNot(FocusManager.instance.rootScope));
        expect(
          focus.context!.findAncestorStateOfType<NavigatorState>(),
          isNotNull,
          reason: 'focus sits inside the shell navigator',
        );
        expect(focus.ancestors, contains(FocusManager.instance.rootScope));
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(handler.calls, contains('pause'));
      });

      testWidgets('(m) no playback: no cover entry, and the stage closes '
          'when playback ends', (tester) async {
        final playing = ValueNotifier<PlaybackSnapshot>(snActivePlayback);
        addTearDown(playing.dispose);
        await pumpPanel(tester, const Size(1280, 800), playing: playing);
        expect(barCover, findsOneWidget);
        await openStage(tester);
        // copyWith cannot clear the current song id.
        playing.value = const PlaybackSnapshot(
          queueSongIds: <String>[],
          currentSongId: null,
          currentIndex: null,
          playing: false,
          processingState: AudioProcessingState.idle,
          position: Duration.zero,
          duration: Duration.zero,
          bufferedPosition: Duration.zero,
          shuffleMode: AudioServiceShuffleMode.none,
          repeatMode: AudioServiceRepeatMode.none,
        );
        await settle(tester);
        expect(stage, findsNothing);
        expect(barCover, findsNothing);
      });

      const radioStage = PlaybackSnapshot(
        queueSongIds: <String>[],
        currentSongId: null,
        currentIndex: null,
        playing: true,
        processingState: AudioProcessingState.ready,
        position: Duration.zero,
        duration: Duration.zero,
        bufferedPosition: Duration.zero,
        shuffleMode: AudioServiceShuffleMode.none,
        repeatMode: AudioServiceRepeatMode.none,
        radioStation: RadioStationMetadata(
          stationId: 'radio-1',
          stationName: 'Test Radio',
          streamUrl: 'https://example.com/radio',
          nowPlayingTitle: 'A Very Long Radio Track Title',
          nowPlayingArtist: 'First Credited Artist; Second Credited Artist',
        ),
      );

      const w1280 = Size(1280, 800);
      for (final (name, size, playback, casting, tab, layout)
          in <(String, Size, PlaybackSnapshot, bool, String?, String?)>[
            ('classic_1280x800', w1280, snActivePlayback, false, null, null),
            (
              'classic_960x720',
              const Size(960, 720),
              snActivePlayback,
              false,
              null,
              null,
            ),
            (
              'docked_queue_1920x1080',
              const Size(1920, 1080),
              snActivePlayback,
              false,
              'queue',
              null,
            ),
            ('radio_1280x800', w1280, radioStage, false, null, null),
            ('casting_1280x800', w1280, snActivePlayback, true, null, null),
            // N5b: the other forms.
            (
              'backdrop_1280x800',
              w1280,
              snActivePlayback,
              false,
              null,
              'coverFirst',
            ),
            (
              'upnext_folded_1280x800',
              w1280,
              snActivePlayback,
              false,
              null,
              'upNext',
            ),
            (
              'three_columns_1920x1080',
              const Size(1920, 1080),
              snActivePlayback,
              false,
              null,
              'upNext',
            ),
            // Stage 680 wide: Classic stacks like Backdrop.
            (
              'classic_docked_queue_1280x800',
              w1280,
              snActivePlayback,
              false,
              'queue',
              null,
            ),
            (
              'backdrop_radio_1280x800',
              w1280,
              radioStage,
              false,
              null,
              'coverFirst',
            ),
          ]) {
        testWidgets('golden: stage $name', (tester) async {
          final container = await pumpPanel(
            tester,
            size,
            playback: playback,
            casting: casting,
            open: tab == null ? null : true,
            tab: tab,
          );
          if (layout != null) {
            await container
                .read(navisDatabaseProvider)
                .appSettingsDao
                .updateNowPlayingLayout(layout);
          }
          await openStage(tester);
          expect(bar, findsNothing);
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byKey(const ValueKey<String>('appShellScaffold')),
            matchesGoldenFile('goldens/desktop_stage_$name.png'),
          );
        });
      }

      // N5c: lyrics mode, opened through the bar's Lyrics button (the cover tap
      // of `openStage` never shows it). C3-960 is not the 960x720 reference:
      // the board has a 240 nav, the app a 72 rail (stage 888, header mode).
      final syncedLyrics = LyricsList(
        structuredLyrics: <StructuredLyrics>[
          StructuredLyrics(
            synced: true,
            line: <LyricLine>[
              for (final (i, text) in const <String>[
                'Harbour lights, hold me where the tide begins',
                'Say the name of the boat you came on',
                'Count the boats as they turn for home',
                'Count the hours that we left alone',
                'Hold the line when the signal goes',
                'Hold me where the tide begins',
                'Gulls over the breakwater, grey and slow',
                'The ferry bell answers the fog',
                'Nothing out here is in a hurry',
                'Let the current take the long way round',
                'Harbour lights, hold me where the tide begins',
                'Say the name of the boat you came on',
              ].indexed)
                LyricLine(start: i * 4000, value: text),
            ],
          ),
        ],
      );
      for (final (name, size, tab, style)
          in const <(String, Size, String?, String)>[
            ('lyrics_cover_1280x800', Size(1280, 800), null, 'coverStays'),
            ('lyrics_cover_1920x1080', Size(1920, 1080), null, 'coverStays'),
            ('lyrics_cover_960x720', Size(960, 720), null, 'coverStays'),
            (
              'lyrics_cover_docked_queue_1280x800',
              Size(1280, 800),
              'queue',
              'coverStays',
            ),
            ('lyrics_immersive_1280x800', Size(1280, 800), null, 'immersive'),
            ('lyrics_immersive_1920x1080', Size(1920, 1080), null, 'immersive'),
          ]) {
        testWidgets('golden: stage $name', (tester) async {
          final container = await pumpPanel(
            tester,
            size,
            playback: snActivePlayback.copyWith(
              position: const Duration(seconds: 17),
            ),
            lyrics: syncedLyrics,
            open: tab == null ? null : true,
            tab: tab,
          );
          await container
              .read(navisDatabaseProvider)
              .appSettingsDao
              .updateLyricsModeStyle(style);
          await tester.tap(byKey('desktopPlayerLyricsButton'));
          await settle(tester);
          expect(stage, findsOneWidget);
          expect(stageLyricsPane, findsOneWidget);
          expect(bar, findsNothing);
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byKey(const ValueKey<String>('appShellScaffold')),
            matchesGoldenFile('goldens/desktop_stage_$name.png'),
          );
        });
      }

      // N5b: the Up Next list hides while the Queue panel is shown (docked or
      // overlay), and its header's Queue button opens that panel.
      final upNextPeek = find.byType(NowPlayingUpNextPeek);

      testWidgets(
        '(n5b-a) upNext: the list hides while the docked Queue panel shows',
        (tester) async {
          final container = await pumpPanel(tester, const Size(1920, 1080));
          await container
              .read(navisDatabaseProvider)
              .appSettingsDao
              .updateNowPlayingLayout('upNext');
          await openStage(tester);
          expect(upNextPeek, findsOneWidget);
          await tester.tap(byKey('nowPlayingQueueAction'));
          await settle(tester);
          expect(settings(container).desktopSidePanelTab, 'queue');
          expect(panel, findsOneWidget);
          expect(upNextPeek, findsNothing);
          await tester.tap(byKey('nowPlayingQueueAction'));
          await settle(tester);
          expect(panel, findsNothing);
          expect(upNextPeek, findsOneWidget);
        },
      );

      testWidgets(
        '(n5b-b) the Up Next header Queue button opens the side panel on '
        'Queue',
        (tester) async {
          final container = await pumpPanel(tester, const Size(1920, 1080));
          await container
              .read(navisDatabaseProvider)
              .appSettingsDao
              .updateNowPlayingLayout('upNext');
          await openStage(tester);
          await tester.tap(byKey('nowPlayingUpNextQueueButton'));
          await settle(tester);
          expect(panel, findsOneWidget);
          expect(settings(container).desktopSidePanelOpen, isTrue);
          expect(settings(container).desktopSidePanelTab, 'queue');
        },
      );

      testWidgets('(n) a notice over the stage rests at the window bottom', (
        tester,
      ) async {
        await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        AppNoticeScope.maybeOf(tester.element(stage))!
            .show(message: 'N5a stage notice', level: AppNoticeLevel.info);
        await settle(tester);
        final gap = 800 - tester.getRect(find.text('N5a stage notice')).bottom;
        expect(gap, greaterThanOrEqualTo(16));
        expect(gap, lessThan(72), reason: 'not above a missing bar');
      });
    });
  });

  // ---- N3 E4b / E5 / E11 ----
  const entranceKeys = <String>['cover', 'meta', 'transport', 'actions'];
  Finder entranceKey(String g) =>
      find.byKey(ValueKey<String>('nowPlayingEntrance.$g'));
  FocusNode nodeOf(WidgetTester t, Finder f) => Focus.of(t.element(f.first));
  bool insideNowPlaying(FocusNode? n) =>
      n?.context?.findAncestorWidgetOfExactType<NowPlayingScreen>() != null;
  Future<void> tabs12(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(
        insideNowPlaying(FocusManager.instance.primaryFocus),
        isFalse,
        reason: 'Tab $i entered the collapsed Now Playing',
      );
    }
  }

  testWidgets('N3 E4b phone shell sheet wraps NP groups; rail does not', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    var container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(snMiniPlayerPoint(tester));
    for (var i = 0; i < 70; i++) {
      await drag.moveBy(const Offset(0, -8));
      await tester.pump(const Duration(milliseconds: 16));
    }
    for (final g in entranceKeys) {
      expect(entranceKey(g), findsWidgets, reason: 'phone sheet, $g');
    }
    await drag.up();
    await tester.pumpAndSettle();
    // Fallback guard (green by design): the rail host has no sheet progress.
    setAdaptiveTestViewport(tester, const Size(1194, 834));
    container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();
    for (final g in entranceKeys) {
      expect(entranceKey(g), findsNothing, reason: 'rail, $g');
    }
    // Let riverpod's dispose timers run before the binding checks for them.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  group('N3 focus', () {
    Future<ProviderContainer> pumpAt(WidgetTester tester, Size size) async {
      setAdaptiveTestViewport(tester, size);
      final container = snCreateContainerWithDatabase(
        overrides: snAuthenticatedShellOverrides(),
      );
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateMiniPlayerStyle('docked');
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    void keyboardHighlight(bool keyboard) {
      FocusManager.instance.highlightStrategy = keyboard
          ? FocusHighlightStrategy.alwaysTraditional
          : FocusHighlightStrategy.alwaysTouch;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
    }

    // E5: red at baseline (focus stays inside the collapsed sheet's NP), so
    // Decision 10 applies: phase 2 adds ExcludeFocus(excluding: progress == 0).
    testWidgets('N3 E5 phone sheet: collapsed NP never holds focus', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final container = snCreateContainerWithDatabase(
        overrides: snAuthenticatedShellOverrides(),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      keyboardHighlight(true);
      // The mini player's buttons: the icons just above the bottom bar.
      final navTop = tester.getTopLeft(find.byType(NavigationBar)).dy;
      final opener = find.descendant(
        of: find.byType(IconButton),
        matching: find.byWidgetPredicate((w) {
          if (w is! Icon) return false;
          final y = tester.getCenter(find.byWidget(w)).dy;
          return y < navTop && y > navTop - 100;
        }),
      );
      nodeOf(tester, opener).requestFocus();
      await tester.pump();
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      expect(insideNowPlaying(FocusManager.instance.primaryFocus), isFalse);
      await tabs12(tester);
    });

    Future<(ProviderContainer, FocusNode)> railOpener(
      WidgetTester tester,
    ) async {
      final container = await pumpAt(tester, const Size(1194, 834));
      final strip = find.byKey(const ValueKey<String>('railBottomMiniPlayer'));
      final opener = nodeOf(
        tester,
        find.descendant(of: strip, matching: find.byType(Icon)),
      );
      opener.requestFocus();
      await tester.pump();
      return (container, opener);
    }

    Future<void> intoNowPlaying(WidgetTester tester) async {
      nodeOf(
        tester,
        find.descendant(
          of: find.descendant(
            of: find.byType(NowPlayingScreen),
            matching: find.byType(IconButton),
          ),
          matching: find.byType(Icon),
        ),
      ).requestFocus();
      await tester.pump();
      expect(insideNowPlaying(FocusManager.instance.primaryFocus), isTrue);
    }

    testWidgets(
      'N3 E11 rail: collapse keeps focus out of NP, returns to opener',
      (tester) async {
        keyboardHighlight(true);
        final (container, opener) = await railOpener(tester);
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        await intoNowPlaying(tester);
        container.read(playerOverlayStackProvider.notifier).collapse();
        await tester.pumpAndSettle();
        expect(insideNowPlaying(FocusManager.instance.primaryFocus), isFalse);
        expect(FocusManager.instance.primaryFocus, same(opener));
        await tabs12(tester);
      },
    );

    testWidgets('N3 E11 rail Esc path returns to the opener', (tester) async {
      keyboardHighlight(true);
      final (container, opener) = await railOpener(tester);
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      await intoNowPlaying(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(FocusManager.instance.primaryFocus, same(opener));
    });

    testWidgets('N3 E11 a focused text field is never restored; opener is', (
      tester,
    ) async {
      keyboardHighlight(true);
      final (container, opener) = await railOpener(tester);
      // Home has no text field at this size; Search does.
      container.read(appRouterProvider).go(AppRoutes.search);
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      expect(field, findsWidgets, reason: 'needs a text field on the page');
      // The TextField owns its node; Focus.of on its element has no Focus.
      tester.widget<TextField>(field.first).focusNode!.requestFocus();
      await tester.pump();
      final fieldNode = FocusManager.instance.primaryFocus;
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, isNot(same(fieldNode)));
      opener.requestFocus();
      await tester.pump();
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, same(opener));
    });

    // Pin: touch users get no restore (green at baseline, stays green).
    testWidgets('N3 E11 touch: no focus restore after collapse', (
      tester,
    ) async {
      keyboardHighlight(false);
      final (container, opener) = await railOpener(tester);
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      await intoNowPlaying(tester);
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, isNot(same(opener)));
    });
  });

  // NT1 PR2 B: the desktop sidebar's sync status row.
  group('sidebar sync status row (NT1)', () {
    const hydrating = LibrarySyncState(
      status: LibrarySyncStatus.running,
      stage: LibrarySyncStage.fetchingSongs,
      metadataReady: true,
      processed: 62,
      total: 100,
    );
    const failed = LibrarySyncState(
      status: LibrarySyncStatus.failed,
      stage: LibrarySyncStage.completed,
      errorMessage: 'Metadata sync failed.',
    );
    final en = AppLocalizationsEn();
    final rowFinder = find.byKey(LibrarySyncSidebarRow.rowKey);

    Future<void> pumpSidebar(
      WidgetTester tester,
      LibrarySyncState sync, {
      String style = 'compact',
      bool desktop = true,
      Size size = const Size(1280, 800),
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: desktop, sync: sync),
          if (style != 'compact')
            appSettingsProvider.overrideWithValue(
              AsyncData(
                const AppSettingsModel.defaults().copyWith(
                  desktopNavbarStyle: style,
                ),
              ),
            ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
    }

    for (final (name, idle) in <(String, LibrarySyncState)>[
      ('idle', const LibrarySyncState.idle()),
      (
        'succeeded',
        const LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
        ),
      ),
      (
        'cancelled',
        const LibrarySyncState(
          status: LibrarySyncStatus.cancelled,
          stage: LibrarySyncStage.completed,
        ),
      ),
      (
        'silently failed',
        const LibrarySyncState(
          status: LibrarySyncStatus.failed,
          stage: LibrarySyncStage.completed,
          failureCategory: 'databaseBusy',
        ),
      ),
    ]) {
      testWidgets('hidden when $name', (tester) async {
        await pumpSidebar(tester, idle);
        expect(rowFinder, findsNothing);
      });
    }

    testWidgets('running: a 48 dp row with the label and a tabular percent', (
      tester,
    ) async {
      await pumpSidebar(tester, hydrating);
      expect(tester.getSize(rowFinder), const Size(216, 48));
      expect(find.text(librarySyncLabel(en, hydrating)), findsOneWidget);
      expect(find.text('62%'), findsOneWidget);
      expect(
        find.descendant(
          of: rowFinder,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
    });

    testWidgets('failed: the failed label with a warning glyph', (
      tester,
    ) async {
      await pumpSidebar(tester, failed);
      expect(
        find.descendant(
          of: rowFinder,
          matching: find.text(en.syncSettingsStatusFailed),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: rowFinder,
          matching: find.byIcon(Icons.error_outline_rounded),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('a click opens the details popover centred on the window', (
      tester,
    ) async {
      await pumpSidebar(tester, hydrating);
      await tester.tap(rowFinder);
      await tester.pumpAndSettle();
      expect(find.byType(LibrarySyncDetails), findsOneWidget);
      final popover = find.byKey(
        const ValueKey<String>('desktopAnchoredPopover'),
      );
      expect(tester.getCenter(popover).dx, closeTo(640, 1));
    });

    testWidgets('icons-only: the ring alone, with a tooltip', (tester) async {
      await pumpSidebar(tester, hydrating, style: 'icons');
      expect(tester.getSize(rowFinder).height, 48);
      expect(find.text('62%'), findsNothing);
      expect(find.text(librarySyncLabel(en, hydrating)), findsNothing);
      expect(
        find.ancestor(
          of: rowFinder,
          matching: find.byWidgetPredicate(
            (w) =>
                w is NavisTooltip &&
                w.message == librarySyncLabel(en, hydrating),
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a short window keeps every nav tile and the row', (
      tester,
    ) async {
      await pumpSidebar(tester, hydrating, size: const Size(1280, 480));
      expect(rowFinder, findsOneWidget);
      expect(find.byKey(const ValueKey('railNavTile-0')), findsOneWidget);
    });

    testWidgets('the tablet rail has no row', (tester) async {
      await pumpSidebar(tester, hydrating, desktop: false);
      expect(rowFinder, findsNothing);
    });
  });
}
