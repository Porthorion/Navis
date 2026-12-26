// App shell navigation tests, part: back and Esc handling, keyboard shortcuts, Now Playing Background, casting, two-pane settings. Split from one file (#1365).
// Shared harness: app_shell_navigation_harness.dart.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/app.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/l10n/app_localizations_en.dart';
import 'package:navis/src/common_widgets/desktop/desktop_context_menu.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_screen.dart';
import 'package:navis/src/features/settings/presentation/playback_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/appearance_preview_stages.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';
import 'package:navis/src/features/settings/presentation/desktop_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/features/settings/presentation/sync_settings_screen.dart';
import 'package:navis/src/routing/navigation_history.dart' show topLocationOf;
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/equalizer/presentation/eq_preset_library.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_device_settings_screen.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:drift/drift.dart' show Value;
import 'package:navis/src/common_widgets/cover_art_source.dart';
import 'package:navis/src/features/home/presentation/cover_colour_field.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_background.dart';
import 'package:navis/src/features/settings/presentation/cache_settings_screen.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/search/presentation/search_screen.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_router.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/desktop_layout.dart'
    show debugDesktopRuntimeOverride;
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../helpers/adaptive_test_harness.dart';
import '../../helpers/fake_eq_controller.dart';

import '../../helpers/test_theme.dart';

import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/features/settings/presentation/settings_screen.dart';
import 'package:navis/src/utils/connectivity.dart';

import 'app_shell_navigation_harness.dart';

void main() {
  testWidgets('expanded player takes back priority over branch detail routes', (
    tester,
  ) async {
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final router = container.read(appRouterProvider);
    router.go('/settings/cache');
    await tester.pumpAndSettle();

    expect(find.text('Storage & Cache'), findsWidgets);

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isFalse);
    expect(find.text('Storage & Cache'), findsWidgets);
  });

  testWidgets('system back dismisses queue before collapsing now playing', (
    tester,
  ) async {
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    container.read(playerOverlayStackProvider.notifier).showQueue();
    await tester.pumpAndSettle();

    expect(find.text('Queue'), findsOneWidget);
    expect(container.read(playerSheetExpandedProvider), isTrue);
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Queue'), findsNothing);
    expect(container.read(playerSheetExpandedProvider), isTrue);
    expect(container.read(queueOverlayVisibleProvider), isFalse);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isFalse);
  });

  testWidgets('system back at Home announces the localized exit prompt', (
    tester,
  ) async {
    NavService.clearExitPrompt();
    addTearDown(NavService.clearExitPrompt);
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pump();

    expect(find.text('Press back again to exit'), findsOneWidget);
  });

  testWidgets('reduced motion opens and dismisses the queue without travel', (
    tester,
  ) async {
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: UncontrolledProviderScope(
          container: container,
          child: testNavisApp,
        ),
      ),
    );
    await tester.pumpAndSettle();

    container.read(playerOverlayStackProvider.notifier).showQueue();
    await tester.pump();

    final queueTranslation = find.byKey(
      const ValueKey<String>('queueOverlayTranslation'),
    );
    expect(queueTranslation, findsOneWidget);
    expect(
      tester.widget<FractionalTranslation>(queueTranslation).translation,
      Offset.zero,
    );

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(QueueSheet), findsNothing);
    expect(container.read(queueOverlayVisibleProvider), isFalse);
  });

  // F2 (owner, 2026-11-11): dismissing the queue over Now Playing, the dim
  // "remembers it has to go, then goes". Records sheet travel and scrim alpha
  // per 16 ms frame during an animated dismiss (close button).
  // Over a song the queue is Now Playing's sheet (QP1 P2b-2), so the overlay
  // is the collapsed queue-only form; a radio has no sheet, so the overlay
  // opens over the expanded player (dismiss button + scrim).
  for (final radioPlayer in <bool>[false, true]) {
    testWidgets('F2: queue scrim fades with the sheet during dismiss'
        '${radioPlayer ? ' (expanded radio)' : ''}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 860);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = snCreateContainerWithDatabase(
        overrides: snAuthenticatedShellOverrides(
          playback: radioPlayer ? snRadioPlayback : snActivePlayback,
        ),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      if (radioPlayer) {
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        container.read(playerOverlayStackProvider.notifier).showQueue();
      } else {
        container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      }
      await tester.pumpAndSettle();

      final translation = find.byKey(
        const ValueKey<String>('queueOverlayTranslation'),
      );
      final overlayStack = find
          .ancestor(of: translation, matching: find.byType(Stack))
          .first;
      final scrim = find
          .descendant(of: overlayStack, matching: find.byType(ColoredBox))
          .first;
      double scrimAlpha() => tester.widget<ColoredBox>(scrim).color.a;
      double travel() =>
          tester.widget<FractionalTranslation>(translation).translation.dy;
      final openAlpha = scrimAlpha();
      expect(travel(), 0);

      await tester.tap(
        find.descendant(
          of: find.byType(QueueSheet),
          matching: find.byTooltip('Collapse Queue'),
        ),
      );
      var worstLag = 0.0;
      var worstStep = 0.0;
      var previous = 1.0;
      for (var ms = 0; ms <= 320; ms += 16) {
        await tester.pump(
          ms == 0 ? Duration.zero : const Duration(milliseconds: 16),
        );
        if (translation.evaluate().isEmpty) {
          break;
        }
        final t = travel();
        final f = scrimAlpha() / openAlpha;
        // Scrim fraction left vs. sheet fraction still on screen.
        worstLag = math.max(worstLag, f - (1 - t));
        worstStep = math.max(worstStep, previous - f);
        previous = f;
      }
      expect(
        worstLag,
        lessThan(0.15),
        reason: 'the scrim stays dark while the sheet has already left',
      );
      expect(
        worstStep,
        lessThan(0.2),
        reason: 'the scrim drops in a few large late steps',
      );
    });
  }

  testWidgets('F2: a swipe-down release continues the sheet without a stall', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 860);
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
    // QP1 P2b-2: with Now Playing open the queue is its sheet; the overlay
    // is the collapsed queue-only form.
    container.read(playerOverlayStackProvider.notifier).showQueueOnly();
    await tester.pumpAndSettle();

    final translation = find.byKey(
      const ValueKey<String>('queueOverlayTranslation'),
    );
    double travel() =>
        tester.widget<FractionalTranslation>(translation).translation.dy;

    final start = tester.getCenter(
      find.descendant(
        of: find.byType(QueueSheet),
        matching: find.text('Up Next'),
      ),
    );
    final gesture = await tester.startGesture(start);
    // Finger moves 24 px per 16 ms frame (1.5 px/ms), 10 frames = 240 px.
    var y = start.dy;
    final dragTravel = <double>[];
    for (var i = 1; i <= 10; i++) {
      y += 24;
      await gesture.moveTo(
        Offset(start.dx, y),
        timeStamp: Duration(milliseconds: 16 * i),
      );
      await tester.pump(const Duration(milliseconds: 16));
      dragTravel.add(travel());
    }
    await gesture.up(timeStamp: const Duration(milliseconds: 176));
    final afterTravel = <double>[];
    for (var ms = 16; ms <= 320; ms += 16) {
      await tester.pump(const Duration(milliseconds: 16));
      if (translation.evaluate().isEmpty) {
        break;
      }
      afterTravel.add(travel());
    }
    final dragSpeed = dragTravel.last - dragTravel[dragTravel.length - 2];
    // Frame 1 after release is the ticker's zero-elapsed start; use 2-4.
    final releaseSpeed = (afterTravel[3] - afterTravel[0]) / 3;
    expect(
      releaseSpeed,
      greaterThan(dragSpeed * 0.5),
      reason: 'the sheet nearly stops after release before accelerating away',
    );
  });

  // F2 edge cases: a slow short drag settles open; an upward flick re-opens.
  for (final flick in <({String name, double dy, int stepMs, bool open})>[
    (name: 'slow short drag settles open', dy: 6, stepMs: 64, open: true),
    (
      name: 'upward flick after a pull re-opens',
      dy: -24,
      stepMs: 16,
      open: true,
    ),
  ]) {
    testWidgets('F2: queue ${flick.name}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 860);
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
      // QP1 P2b-2: with Now Playing open the queue is its sheet; the overlay
      // is the collapsed queue-only form.
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await tester.pumpAndSettle();

      final translation = find.byKey(
        const ValueKey<String>('queueOverlayTranslation'),
      );
      final start = tester.getCenter(
        find.descendant(
          of: find.byType(QueueSheet),
          matching: find.text('Up Next'),
        ),
      );
      final gesture = await tester.startGesture(start);
      var y = start.dy;
      var ms = 0;
      // Pull down 150 px first (value ~0.82, above the 0.7 dismiss line) when
      // flicking up afterwards; the slow case just drags a few small steps.
      if (flick.dy < 0) {
        for (var i = 0; i < 6; i++) {
          y += 25;
          ms += 16;
          await gesture.moveTo(
            Offset(start.dx, y),
            timeStamp: Duration(milliseconds: ms),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        // Drop the pull below 0.7 so only the upward flick can save it.
        for (var i = 0; i < 12; i++) {
          y += 25;
          ms += 16;
          await gesture.moveTo(
            Offset(start.dx, y),
            timeStamp: Duration(milliseconds: ms),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
      }
      for (var i = 0; i < 4; i++) {
        y += flick.dy;
        ms += flick.stepMs;
        await gesture.moveTo(
          Offset(start.dx, y),
          timeStamp: Duration(milliseconds: ms),
        );
        await tester.pump(Duration(milliseconds: flick.stepMs));
      }
      await gesture.up(timeStamp: Duration(milliseconds: ms));
      await tester.pumpAndSettle();

      expect(translation, findsOneWidget);
      expect(
        tester.widget<FractionalTranslation>(translation).translation.dy,
        0,
      );
      expect(container.read(queueOverlayVisibleProvider), isTrue);
    });
  }

  testWidgets(
    'final queue item teardown keeps exit visual and releases back immediately',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(599, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(),
          playerStateProvider.overrideWith(
            (ref) => ref.watch(snMutablePlaybackProvider),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final router = container.read(appRouterProvider);
      router.go('/settings/cache');
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();

      container.read(snMutablePlaybackProvider.notifier).snapshot =
          const PlaybackSnapshot.idle();
      await tester.pump();

      expect(container.read(playerOverlayStackProvider), isEmpty);
      expect(find.byType(ExpandablePlayerSheet), findsOneWidget);
      expect(
        tester
            .widget<IgnorePointer>(
              find.byKey(const ValueKey<String>('playerExitIgnorePointer')),
            )
            .ignoring,
        isTrue,
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // The Settings list also has a "Storage & Cache" entry.
      expect(find.byType(CacheSettingsScreen), findsNothing);
      expect(find.byType(ExpandablePlayerSheet), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'idle playback clears queue and now-playing overlays before immediate back',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(599, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(),
          playerStateProvider.overrideWith(
            (ref) => ref.watch(snMutablePlaybackProvider),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final router = container.read(appRouterProvider);
      router.go('/settings/cache');
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();

      expect(
        container.read(playerOverlayStackProvider),
        const <PlayerOverlayRoute>[
          PlayerOverlayRoute.nowPlaying,
          PlayerOverlayRoute.queue,
        ],
      );

      container.read(snMutablePlaybackProvider.notifier).snapshot =
          const PlaybackSnapshot.idle();
      await tester.pump();

      expect(container.read(playerOverlayStackProvider), isEmpty);
      expect(find.text('Queue'), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // The Settings list also has a "Storage & Cache" entry.
      expect(find.byType(CacheSettingsScreen), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('radio teardown uses the same retained non-interactive exit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(599, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(),
        playerStateProvider.overrideWith(
          (ref) => ref.watch(snMutablePlaybackProvider),
        ),
      ],
    );
    container
        .read(snMutablePlaybackProvider.notifier)
        .snapshot = const PlaybackSnapshot(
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

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    container.read(snMutablePlaybackProvider.notifier).snapshot =
        const PlaybackSnapshot.idle();
    await tester.pump();

    expect(container.read(playerOverlayStackProvider), isEmpty);
    expect(find.byType(ExpandablePlayerSheet), findsOneWidget);
    expect(
      tester
          .widget<IgnorePointer>(
            find.byKey(const ValueKey<String>('playerExitIgnorePointer')),
          )
          .ignoring,
      isTrue,
    );

    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(ExpandablePlayerSheet), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(ExpandablePlayerSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop stage (was lyrics overlay) is Now Playing and closes on navigation and '
      'Escape', (tester) async {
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
    // N5a: the overlay is replaced by the stage (`desktopStage` key).
    final lyricsOverlay = find.byKey(const ValueKey<String>('desktopStage'));

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();
    expect(lyricsOverlay, findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(lyricsOverlay, findsNothing);
    expect(container.read(playerSheetExpandedProvider), isFalse);

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();
    expect(lyricsOverlay, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(lyricsOverlay, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('re-selecting Settings scrolls its list back to the top', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 560);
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
    Finder destination(ShellBranch branch) => find
        .descendant(
          of: find.byType(NavigationBar),
          matching: find.byType(NavigationDestination),
        )
        .at(branch.index);

    await tester.tap(destination(ShellBranch.settings));
    await tester.pumpAndSettle();
    final list = find.descendant(
      of: find.byType(SettingsScreen),
      matching: find.byType(Scrollable),
    );
    await tester.drag(list.first, const Offset(0, -300));
    await tester.pumpAndSettle();
    final position = tester.state<ScrollableState>(list.first).position;
    expect(position.pixels, greaterThan(0));

    await tester.tap(destination(ShellBranch.settings));
    await tester.pumpAndSettle();
    expect(position.pixels, 0);
  });

  testWidgets('re-selecting Search scrolls its list back to the top', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 560);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );
    final database = container.read(navisDatabaseProvider);
    final base = DateTime(2026);
    await tester.runAsync(() async {
      for (var i = 0; i < 20; i++) {
        await database
            .into(database.recentSearchesTable)
            .insert(
              RecentSearchesTableCompanion.insert(
                query: 'query $i',
                // Distinct even at drift's one-second DateTime resolution.
                searchedAt: base.add(Duration(minutes: i)),
              ),
            );
      }
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    Finder destination(ShellBranch branch) => find
        .descendant(
          of: find.byType(NavigationBar),
          matching: find.byType(NavigationDestination),
        )
        .at(branch.index);

    await tester.tap(destination(ShellBranch.search));
    await tester.pumpAndSettle();
    // Let the database stream deliver the recent searches.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    // query 19 has the newest searchedAt, so it is always the first tile.
    final list = find.text('query 19');
    expect(list, findsOneWidget);
    final scrollable = find
        .ancestor(of: list, matching: find.byType(Scrollable))
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    await tester.drag(scrollable, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));

    await tester.tap(destination(ShellBranch.search));
    await tester.pumpAndSettle();
    expect(position.pixels, 0);
  });

  testWidgets('Search focuses its field only when re-selected', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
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
    Finder searchDestination() => find
        .descendant(
          of: find.byType(NavigationBar),
          matching: find.byType(NavigationDestination),
        )
        .at(ShellBranch.search.index);
    bool searchFieldFocused() => desktopCommandBlockedByTextInput();

    await tester.tap(searchDestination());
    await tester.pumpAndSettle();
    expect(searchFieldFocused(), isFalse);

    await tester.tap(searchDestination());
    await tester.pumpAndSettle();
    expect(searchFieldFocused(), isTrue);
  });

  testWidgets('switching tabs closes a menu opened inside the tab', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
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

    final homeContext = tester.element(find.byType(HomeScreen));
    showDialog<void>(
      context: homeContext,
      useRootNavigator: false,
      builder: (_) => const AlertDialog(content: Text('Tab menu')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Tab menu'), findsOneWidget);

    // The dialog's barrier sits inside the tab, so the bar stays tappable.
    Finder destination(IconData icon) => find.descendant(
      of: find.byType(NavigationBar),
      matching: find.byIcon(icon),
    );
    await tester.tap(destination(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(destination(Icons.home_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Tab menu'), findsNothing);
  });

  testWidgets('escape closes queue before collapsing now playing', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    // S4: 1200+ docks the queue; the overlay behaviour under test is below.
    tester.view.physicalSize = const Size(1100, 1000);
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

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();
    expect(container.read(playerSheetExpandedProvider), isTrue);

    container.read(playerOverlayStackProvider.notifier).showQueue();
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(container.read(playerSheetExpandedProvider), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(playerSheetExpandedProvider), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'escape does not open now playing when nothing dismissible is open',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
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

      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(container.read(queueOverlayVisibleProvider), isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
    },
  );

  testWidgets('escape closes a desktop context menu without leaving the page', (
    tester,
  ) async {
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

    final router = container.read(appRouterProvider);
    router.go('/settings/cache');
    await tester.pumpAndSettle();
    final page = find.text('Storage & Cache');
    expect(page, findsWidgets);

    unawaited(
      showDesktopContextMenu<String>(
        context: tester.element(page.first),
        anchor: const Offset(600, 400),
        items: const [PopupMenuItem(value: 'one', child: Text('Menu item'))],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Menu item'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('Menu item'), findsNothing);
    expect(page, findsWidgets);
    expect(
      router.routerDelegate.currentConfiguration.uri.path,
      '/settings/cache',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('escape closes a dialog without leaving the page', (
    tester,
  ) async {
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

    final router = container.read(appRouterProvider);
    router.go('/settings/cache');
    await tester.pumpAndSettle();
    unawaited(
      showDialog<void>(
        context: tester.element(find.text('Storage & Cache').first),
        builder: (_) => const AlertDialog(content: Text('Dialog body')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Dialog body'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('Dialog body'), findsNothing);
    expect(
      router.routerDelegate.currentConfiguration.uri.path,
      '/settings/cache',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('escape closes collapsed queue and does not reopen now playing', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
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

    expect(container.read(playerSheetExpandedProvider), isFalse);
    container.read(playerOverlayStackProvider.notifier).showQueueOnly();
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);
    expect(container.read(playerSheetExpandedProvider), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(container.read(playerSheetExpandedProvider), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(playerSheetExpandedProvider), isFalse);
  });

  testWidgets('escape in a filled settings search clears it before the shell', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    // S4: 1200+ docks the queue; the overlay behaviour under test is below.
    tester.view.physicalSize = const Size(1100, 1000);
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
    container.read(appRouterProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();
    container.read(playerOverlayStackProvider.notifier).showQueueOnly();
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    final field = find.descendant(
      // Two-pane at this width: the field sits in the index.
      of: find.byType(ListFilterField),
      matching: find.byType(TextField),
    );
    String query() => tester.widget<TextField>(field).controller!.text;
    await tester.enterText(field, 'loud');
    await tester.pumpAndSettle();

    // The field clears itself; the queue stays until the next Esc.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(query(), isEmpty);
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
  });

  testWidgets(
    'escape closes the queue even with text in the search tab field',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      // S4: 1200+ docks the queue; the overlay behaviour under test is below.
      tester.view.physicalSize = const Size(1100, 1000);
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
      container.read(appRouterProvider).go(AppRoutes.search);
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      final field = find.descendant(
        of: find.byType(SearchScreen),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, 'loud');
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      // Dispose the tree so the search results' timers end with the test.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('escape in a filled settings search clears it on a tablet', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(
      700,
      1300,
    ); // under the 744 two-pane gate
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
    container.read(appRouterProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();
    container.read(playerOverlayStackProvider.notifier).showQueueOnly();
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    final field = find.descendant(
      of: find.byType(SettingsScreen),
      matching: find.byType(TextField),
    );
    String query() => tester.widget<TextField>(field).controller!.text;
    await tester.enterText(field, 'loud');
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(query(), isEmpty);
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
  });

  testWidgets(
    'escape in a filled settings search clears whitespace-only text on a tablet',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(
        700,
        1300,
      ); // under the 744 two-pane gate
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
      container.read(appRouterProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      final field = find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byType(TextField),
      );
      String query() => tester.widget<TextField>(field).controller!.text;
      await tester.enterText(field, '  ');
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(query(), isEmpty);
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
    },
  );

  testWidgets('Ctrl+Shift+R asks before forcing a full library resync', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    SnStaticLibrarySyncController.forceFullSyncCalls = 0;
    var network = NetworkType.wifi;

    final container = snCreateContainerWithDatabase(
      overrides: [
        ...snAuthenticatedShellOverrides(
          reachability: ServerReachabilityStatus.offline,
          desktopRuntime: true,
          network: () => network,
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    Future<void> pressForceRescan() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    await pressForceRescan();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(SnStaticLibrarySyncController.forceFullSyncCalls, 0);

    // The chord again with the dialog open does not stack a second one.
    await pressForceRescan();
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(SnStaticLibrarySyncController.forceFullSyncCalls, 0);

    await pressForceRescan();
    await tester.tap(find.widgetWithText(FilledButton, 'Repair Library'));
    await tester.pumpAndSettle();
    expect(SnStaticLibrarySyncController.forceFullSyncCalls, 1);
    expect(SnStaticLibrarySyncController.forceFullSyncAllowedMetered, isFalse);

    // On a connection that may be mobile data it asks for that as well: a
    // full resync without this consent would be refused without a word.
    network = NetworkType.other;
    container.invalidate(networkTypeProvider);
    for (final (answer, calls) in [
      ('Cancel', 1),
      ('Repair on Mobile Data', 2),
    ]) {
      await pressForceRescan();
      await tester.tap(find.widgetWithText(FilledButton, 'Repair Library'));
      await tester.pumpAndSettle();
      expect(SnStaticLibrarySyncController.forceFullSyncCalls, 1);
      await tester.tap(find.text(answer));
      await tester.pumpAndSettle();
      expect(SnStaticLibrarySyncController.forceFullSyncCalls, calls);
    }
    expect(SnStaticLibrarySyncController.forceFullSyncAllowedMetered, isTrue);
  });

  testWidgets('desktop quick-search opens via Ctrl+F and submits query', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: [
        ...snAuthenticatedShellOverrides(
          reachability: ServerReachabilityStatus.offline,
          desktopRuntime: true,
        ),
        // Search also lists radio stations; give it an empty server list.
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    final quickSearchField = find.byKey(
      const ValueKey('desktopQuickSearchField'),
    );
    expect(quickSearchField, findsOneWidget);

    await tester.enterText(quickSearchField, 'dream theater');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(container.read(searchQueryProvider), 'dream theater');
    expect(find.byType(SearchScreen), findsOneWidget);
    expect(quickSearchField, findsNothing);
  });

  testWidgets(
    'desktop quick-search resets stale expansion unless filter is explicit',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = snCreateContainerWithDatabase(
        overrides: [
          ...snAuthenticatedShellOverrides(
            reachability: ServerReachabilityStatus.offline,
            desktopRuntime: true,
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      container
          .read(searchFilterProvider.notifier)
          .select(SearchResultType.artists);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      var quickSearchField = find.byKey(
        const ValueKey('desktopQuickSearchField'),
      );
      await tester.enterText(quickSearchField, 'porcupine tree');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(container.read(searchQueryProvider), 'porcupine tree');
      expect(container.read(searchFilterProvider), isNull);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      quickSearchField = find.byKey(const ValueKey('desktopQuickSearchField'));
      await tester.enterText(quickSearchField, 'opeth');
      await tester.tap(find.widgetWithText(FilterChip, 'Songs'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();

      expect(container.read(searchQueryProvider), 'opeth');
      expect(container.read(searchFilterProvider), SearchResultType.songs);
    },
  );

  testWidgets('desktop quick-search cycles through Playlists and Radio', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: [
        ...snAuthenticatedShellOverrides(
          reachability: ServerReachabilityStatus.offline,
          desktopRuntime: true,
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    bool selected(String label) => tester
        .widget<FilterChip>(find.widgetWithText(FilterChip, label))
        .selected;

    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(selected('Playlists'), isTrue);
    expect(selected('Songs'), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(selected('Radio'), isTrue);
    expect(selected('Playlists'), isFalse);
  });

  for (final width in <double>[1280, 800]) {
    testWidgets('desktop quick-search keeps all filter chips on one line '
        'at ${width.toInt()} px', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = snCreateContainerWithDatabase(
        overrides: [
          ...snAuthenticatedShellOverrides(
            reachability: ServerReachabilityStatus.offline,
            desktopRuntime: true,
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      final chips = find.byType(FilterChip);
      expect(chips, findsNWidgets(6));
      final tops = <double>{
        for (var i = 0; i < 6; i++) tester.getTopLeft(chips.at(i)).dy,
      };
      expect(tops, hasLength(1), reason: 'chips wrapped onto several lines');
      final card = tester.getRect(
        find.ancestor(
          of: find.byKey(const ValueKey('desktopQuickSearchField')),
          matching: find.byWidgetPredicate(
            (w) => w is Material && w.elevation == 12,
          ),
        ),
      );
      // The test font (Ahem) is far wider than real UI fonts, so chips may
      // not fit; a chip outside the card is only acceptable when the row
      // can scroll to it.
      final scrollable = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.ancestor(
                of: chips.first,
                matching: find.byType(SingleChildScrollView),
              ),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      for (var i = 0; i < 6; i++) {
        final rect = tester.getRect(chips.at(i));
        final inside =
            card.contains(rect.topLeft) && card.contains(rect.bottomRight);
        expect(
          inside || scrollable.position.maxScrollExtent > 0,
          isTrue,
          reason: 'chip $i clipped and the row cannot scroll',
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('desktop quick-search scrolls the keyboard-selected chip into '
      'view at large text scale', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    final container = snCreateContainerWithDatabase(
      overrides: [
        ...snAuthenticatedShellOverrides(
          reachability: ServerReachabilityStatus.offline,
          desktopRuntime: true,
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    final radio = find.widgetWithText(FilterChip, 'Radio');
    expect(tester.widget<FilterChip>(radio).selected, isTrue);
    final viewport = tester.getRect(
      find.ancestor(of: radio, matching: find.byType(SingleChildScrollView)),
    );
    final rect = tester.getRect(radio);
    expect(rect.left, greaterThanOrEqualTo(viewport.left));
    expect(rect.right, lessThanOrEqualTo(viewport.right + 0.5));
  });

  testWidgets('queue dismissal restores focus to desktop queue toggle button', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    // S4: 1200+ docks the queue; the overlay behaviour under test is below.
    tester.view.physicalSize = const Size(1100, 1000);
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

    await focusDesktopQueueButton(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      contains('desktopQueueToggle'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'compact queue dismissal restores focus to its persistent queue button',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(887, 900);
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

      await focusDesktopQueueButton(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        contains('desktopQueueToggle'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('space activates a focused desktop control instead of playback', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    // S4: 1200+ docks the queue; the overlay behaviour under test is below.
    tester.view.physicalSize = const Size(1100, 1000);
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

    await focusDesktopQueueButton(tester);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      contains('desktopQueueToggle'),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);
  });

  group('tablet hardware keyboard shortcuts (P3.2)', () {
    Future<(SnTransportRecordingHandler, ProviderContainer)> pumpTablet(
      WidgetTester tester,
      Size size,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final handler = SnTransportRecordingHandler();
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(),
          audioHandlerProvider.overrideWithValue(handler),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return (handler, container);
    }

    Future<void> chord(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
    }

    testWidgets('Space and arrows drive playback on a tablet', (tester) async {
      final (handler, _) = await pumpTablet(tester, const Size(1032, 1376));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      // The 80 px rail tile at x 0 is a directional-focus candidate, so the
      // first arrow focuses it (S1a); the next arrow needs the bare shell.
      // Known behaviour (ops S1a-phase2b-plan.md): desktop rail tiles behave the same.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();

      expect(handler.calls, <String>['pause', 'next', 'previous']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Cmd+F opens quick search on a tablet', (tester) async {
      await pumpTablet(tester, const Size(1032, 1376));

      await chord(tester, LogicalKeyboardKey.keyF);

      expect(
        find.byKey(const ValueKey('desktopQuickSearchField')),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Cmd+3 opens Search in the bottom-nav tablet shell', (
      tester,
    ) async {
      await pumpTablet(tester, const Size(700, 1000));

      await chord(tester, LogicalKeyboardKey.digit3);

      expect(find.byType(SearchScreen), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Space in the Search field does not toggle playback', (
      tester,
    ) async {
      final (handler, _) = await pumpTablet(tester, const Size(1032, 1376));
      await chord(tester, LogicalKeyboardKey.digit3);
      final field = find.descendant(
        of: find.byType(SearchScreen),
        matching: find.byType(TextField),
      );
      await tester.tap(field.first);
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();

      expect(handler.calls, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Space does nothing on a phone', (tester) async {
      final (handler, _) = await pumpTablet(tester, const Size(390, 844));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await chord(tester, LogicalKeyboardKey.keyF);

      expect(handler.calls, isEmpty);
      expect(
        find.byKey(const ValueKey('desktopQuickSearchField')),
        findsNothing,
      );
    });
  });

  group('bare transport keys yield to focused controls', () {
    Future<(SnTransportRecordingHandler, BuildContext)> pumpShell(
      WidgetTester tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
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
      return (handler, tester.element(find.byType(Scaffold).first));
    }

    Future<FocusNode> insertFocused(
      WidgetTester tester,
      BuildContext context,
      Widget Function(FocusNode node) builder,
    ) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      final entry = OverlayEntry(
        builder: (_) => Center(child: Material(child: builder(node))),
      );
      Overlay.of(context, rootOverlay: true).insert(entry);
      addTearDown(() {
        if (entry.mounted) entry.remove();
      });
      await tester.pump();
      node.requestFocus();
      await tester.pump();
      return node;
    }

    testWidgets('Space plays/pauses after a mouse-opened queue closes', (
      tester,
    ) async {
      final (handler, _) = await pumpShell(tester);
      final queueButton = find.byKey(const ValueKey('desktopQueueButton'));
      await tester.tap(queueButton, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(
        FocusManager.instance.primaryFocus?.debugLabel ?? '',
        isNot(contains('desktopQueueToggle')),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(handler.calls, isNotEmpty);
    });

    testWidgets('Space activates a focused button, not playback', (
      tester,
    ) async {
      final (handler, context) = await pumpShell(tester);
      var pressed = 0;
      await insertFocused(
        tester,
        context,
        (node) => ElevatedButton(
          focusNode: node,
          onPressed: () => pressed++,
          child: const Text('probe'),
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();

      expect(handler.calls, isEmpty);
      expect(pressed, 1);
    });

    testWidgets('arrow keys adjust a focused slider, not the queue', (
      tester,
    ) async {
      final (handler, context) = await pumpShell(tester);
      var value = 0.5;
      await insertFocused(
        tester,
        context,
        (node) => StatefulBuilder(
          builder: (_, setState) => Slider(
            focusNode: node,
            value: value,
            onChanged: (v) => setState(() => value = v),
          ),
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();

      expect(handler.calls, isEmpty);
    });

    testWidgets('Space inside an open dialog does not toggle playback', (
      tester,
    ) async {
      final (handler, context) = await pumpShell(tester);
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => const AlertDialog(content: Text('probe dialog')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('probe dialog'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();

      expect(handler.calls, isEmpty);
    });

    testWidgets(
      'with no control focused Space and arrows still drive playback',
      (tester) async {
        final (handler, _) = await pumpShell(tester);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();

        expect(handler.calls, <String>['pause', 'next', 'previous']);
      },
    );

    testWidgets('modifier shortcuts still work with a button focused', (
      tester,
    ) async {
      final (handler, context) = await pumpShell(tester);
      await insertFocused(
        tester,
        context,
        (node) => ElevatedButton(
          focusNode: node,
          onPressed: () {},
          child: const Text('probe'),
        ),
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.period);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();

      expect(handler.calls, <String>['next']);
    });
  });

  testWidgets('mouse click clears tab-selected desktop focus', (tester) async {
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

    await focusDesktopQueueButton(tester);

    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      contains('desktopQueueToggle'),
    );

    await tester.tapAt(const Offset(420, 160));
    await tester.pumpAndSettle();

    final focusLabel = FocusManager.instance.primaryFocus?.debugLabel;
    expect(
      focusLabel == null || !focusLabel.contains('desktopQueueToggle'),
      isTrue,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
  });

  testWidgets(
    'desktop player exposes Mini Player without a duplicate now-playing toggle',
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
        find.byKey(const ValueKey('desktopPlayerMiniPlayerButton')),
        findsOneWidget,
      );

      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktopNowPlayingFocusButton')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'adaptive input interactions remain stable across tablet and desktop widths',
    (tester) async {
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

      const widths = <double>[700, 840, 1200, 1366];
      for (final width in widths) {
        tester.view.physicalSize = Size(width, 1000);
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();

        if (width >= 1200) {
          container.read(playerOverlayStackProvider.notifier).expand();
          await tester.pumpAndSettle();
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(container.read(queueOverlayVisibleProvider), isFalse);
          expect(container.read(playerSheetExpandedProvider), isFalse);
        }

        expect(tester.takeException(), isNull);
      }
    },
  );

  group('Now Playing Background beyond the Now Playing screen', () {
    const queueBackdropKey = ValueKey<String>('queueArtworkBackground');
    const desktopBackdropKey = ValueKey<String>('nowPlayingArtworkBackground');
    final coverSong = snLongMetadataSong.copyWith(coverArt: const Value('c-1'));

    // The long title on Now Playing scrolls forever (#569), so
    // `pumpAndSettle` would never return: run two seconds of frames instead.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<ImageProvider<Object>> solidCover() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 4, 4),
        Paint()..color = const Color(0xFF3F7F6F),
      );
      final image = await recorder.endRecording().toImage(4, 4);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      image.dispose();
      return MemoryImage(Uint8List.view(bytes.buffer));
    }

    Future<ProviderContainer> pumpShell(
      WidgetTester tester, {
      required NowPlayingBackground background,
      bool desktop = false,
      bool flat = false,
      bool oled = false,
      ValueNotifier<NowPlayingBackground>? backgroundSetting,
      ValueNotifier<PlaybackSnapshot>? playing,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = desktop
          ? const Size(1200, 800)
          : const Size(599, 1000);
      addTearDown(tester.view.reset);
      final cover = (await tester.runAsync(solidCover))!;
      debugSeedNowPlayingTint(
        brightness: Brightness.dark,
        coverArtId: 'c-1',
        tint: const Color(0xFFD32F2F),
      );
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            desktopRuntime: desktop,
            playing: playing,
          ),
          subsonicApiProvider.overrideWithValue(null),
          nowPlayingBackgroundProvider.overrideWith((ref) {
            if (backgroundSetting == null) return background;
            void changed() => ref.invalidateSelf();
            backgroundSetting.addListener(changed);
            ref.onDispose(() => backgroundSetting.removeListener(changed));
            return backgroundSetting.value;
          }),
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                themeMode: oled ? 'oled' : 'dark',
                colorStyle: 'pastel',
                flatSurfaces: flat,
              ),
            ),
          ),
          songByIdProvider.overrideWith(
            (ref, songId) => Stream.value(
              songId == coverSong.id
                  ? coverSong
                  : songId == 'song-2'
                  ? coverSong.copyWith(
                      id: 'song-2',
                      coverArt: const Value('c-2'),
                    )
                  : null,
            ),
          ),
          coverArtImageSourceProvider.overrideWith((ref, key) async => cover),
          coverColourFieldProvider.overrideWith(
            (ref, key) async =>
                CoverColourField.uniform(const Color(0xFF3F7F6F)),
          ),
          backgroundCoverColourFieldProvider.overrideWith(
            (ref, key) async =>
                CoverColourField.uniform(const Color(0xFF3F7F6F)),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await settle(tester);
      return container;
    }

    Future<void> settleImages(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump();
      }
      await settle(tester);
    }

    Future<void> unmountShell(
      WidgetTester tester,
      ProviderContainer container,
    ) async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump();
    }

    Color queuePanelFill(WidgetTester tester) => tester
        .widget<Material>(
          find
              .descendant(
                of: find.byType(QueueSheet),
                matching: find.byType(Material),
              )
              .first,
        )
        .color!;

    testWidgets(
      'shell prewarms setting and track changes while collapsed; body state survives toggles',
      (tester) async {
        final background = ValueNotifier(NowPlayingBackground.plain);
        final playing = ValueNotifier(snActivePlayback);
        addTearDown(background.dispose);
        addTearDown(playing.dispose);
        debugSeedNowPlayingTint(
          brightness: Brightness.dark,
          coverArtId: 'c-2',
          tint: const Color(0xFFD32F2F),
        );
        final container = await pumpShell(
          tester,
          background: background.value,
          backgroundSetting: background,
          playing: playing,
        );
        final cache = container.read(nowPlayingArtworkCacheProvider);
        expect(cache.debugRenderCount, 0);
        background.value = NowPlayingBackground.artwork;
        await settle(tester);
        await settleImages(tester);
        expect(container.read(playerSheetExpandedProvider), isFalse);
        expect(cache.debugRenderCount, 1);
        playing.value = snActivePlayback.copyWith(
          currentSongId: 'song-2',
          currentIndex: 1,
        );
        await settle(tester);
        await settleImages(tester);
        expect(container.read(playerSheetExpandedProvider), isFalse);
        expect(cache.debugRenderCount, 2);
        container.read(playerOverlayStackProvider.notifier).expand();
        await settle(tester);
        await settleImages(tester);
        final body = find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == '_NowPlayingBody',
        );
        final state = tester.state(body);
        for (final mode in [
          NowPlayingBackground.tinted,
          NowPlayingBackground.plain,
          NowPlayingBackground.artwork,
        ]) {
          background.value = mode;
          await settle(tester);
          await settleImages(tester);
          expect(tester.state(body), same(state));
          expect(cache.debugRenderCount, 2);
        }
        await unmountShell(tester, container);
      },
    );

    /// Opens Now Playing, then the queue over it, and settles.
    Future<void> openQueueOverNowPlaying(
      WidgetTester tester,
      ProviderContainer container,
    ) async {
      container.read(playerOverlayStackProvider.notifier).expand();
      await settle(tester);
      await settleImages(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await settle(tester);
      await settleImages(tester);
    }

    const queueTintKey = ValueKey<String>('queueTintBackground');

    // The queue and menus follow the theme, never the Now Playing background
    // (G4).
    for (final flat in [false, true]) {
      for (final background in NowPlayingBackground.values) {
        final label = '${background.name}${flat ? ' Flat' : ''}';

        testWidgets('phone queue over expanded $label is the theme surface', (
          tester,
        ) async {
          final container = await pumpShell(
            tester,
            background: background,
            flat: flat,
          );
          await openQueueOverNowPlaying(tester, container);
          expect(container.read(playerSheetExpandedProvider), isTrue);
          expect(find.byType(QueueSheet), findsOneWidget);
          expect(find.byKey(queueBackdropKey), findsNothing);
          expect(find.byKey(queueTintKey), findsNothing);
          final scheme = Theme.of(tester.element(find.byType(QueueSheet)))
              .colorScheme;
          expect(queuePanelFill(tester), scheme.surface);
          await unmountShell(tester, container);
        });
      }
    }

    testWidgets('phone queue from Home is the same theme surface', (
      tester,
    ) async {
      final container = await pumpShell(
        tester,
        background: NowPlayingBackground.artwork,
      );
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await settle(tester);
      await settleImages(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(find.byKey(queueBackdropKey), findsNothing);
      final scheme = Theme.of(tester.element(find.byType(QueueSheet)))
          .colorScheme;
      expect(queuePanelFill(tester), scheme.surface);
      await unmountShell(tester, container);
    });

    for (final background in [
      NowPlayingBackground.artwork,
      NowPlayingBackground.tinted,
    ]) {
      testWidgets(
        'menus and sheets over expanded ${background.name} use the theme',
        (tester) async {
          final container = await pumpShell(tester, background: background);
          container.read(playerOverlayStackProvider.notifier).expand();
          await settle(tester);
          await settleImages(tester);
          expect(container.read(playerSheetExpandedProvider), isTrue);

          final context = tester.element(find.byType(Scaffold).first);
          final theme = Theme.of(context);
          expect(PopupMenuTheme.of(context).color, theme.popupMenuTheme.color);
          expect(
            MenuTheme.of(context).style?.backgroundColor,
            theme.menuTheme.style?.backgroundColor,
          );
          unawaited(
            showNavisModalSheet<void>(
              context: context,
              builder: (_) => const SizedBox(height: 100),
            ),
          );
          await settle(tester);
          final sheet = tester.widget<Material>(
            find
                .descendant(
                  of: find.byType(BottomSheet),
                  matching: find.byType(Material),
                )
                .first,
          );
          expect(
            sheet.color,
            theme.bottomSheetTheme.backgroundColor ??
                theme.colorScheme.surfaceContainerLow,
          );
          await unmountShell(tester, container);
        },
      );
    }

    testWidgets('desktop lyrics view draws the Artwork background', (
      tester,
    ) async {
      final container = await pumpShell(
        tester,
        background: NowPlayingBackground.artwork,
        desktop: true,
      );
      await settleImages(tester);
      final cache = container.read(nowPlayingArtworkCacheProvider);
      expect(cache.debugRenderCount, 1);
      await tester.tap(
        find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
      );
      await settle(tester);
      await settleImages(tester);

      // N5a: the stage (not the lyrics overlay) draws the backdrop.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('desktopStage')),
          matching: find.byKey(desktopBackdropKey),
        ),
        findsOneWidget,
      );
      expect(cache.debugRenderCount, 1);
      expect(cache.debugHitCount, greaterThanOrEqualTo(1));
      expect(
        find.byKey(const ValueKey<String>('nowPlayingSurfaceTint')),
        findsOneWidget,
      );
      await unmountShell(tester, container);
    });

    testWidgets('desktop lyrics view is plain with Plain', (tester) async {
      final container = await pumpShell(
        tester,
        background: NowPlayingBackground.plain,
        desktop: true,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
      );
      await settle(tester);
      await settleImages(tester);

      expect(find.byKey(desktopBackdropKey), findsNothing);
      final surface = tester.widget<AnimatedContainer>(
        find.byKey(const ValueKey<String>('nowPlayingSurfaceTint')),
      );
      expect(
        (surface.decoration! as BoxDecoration).color,
        Theme.of(tester.element(find.byKey(surface.key!))).colorScheme.surface,
      );
      expect((surface.decoration! as BoxDecoration).gradient, isNull);
      await unmountShell(tester, container);
    });

    for (final background in <NowPlayingBackground>[
      NowPlayingBackground.tinted,
      NowPlayingBackground.artwork,
    ]) {
      for (final oledFlat in <bool>[false, true]) {
        testWidgets('desktop lyrics ${background.name} '
            '(OLED + Flat: $oledFlat)', (tester) async {
          final container = await pumpShell(
            tester,
            background: background,
            desktop: true,
            oled: oledFlat,
            flat: oledFlat,
          );
          await tester.tap(
            find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
          );
          await settle(tester);
          await settleImages(tester);
          final surface = tester.widget<AnimatedContainer>(
            find.byKey(const ValueKey<String>('nowPlayingSurfaceTint')),
          );
          final decoration = surface.decoration! as BoxDecoration;
          if (oledFlat) {
            expect(find.byKey(desktopBackdropKey), findsNothing);
            expect(decoration.color, Colors.black);
            expect(decoration.gradient, isNull);
          } else if (background == NowPlayingBackground.tinted) {
            expect(find.byKey(desktopBackdropKey), findsNothing);
            expect(decoration.gradient, isNotNull);
          } else {
            expect(find.byKey(desktopBackdropKey), findsOneWidget);
          }
          await unmountShell(tester, container);
        });
      }
    }
  });

  group('600-839 is bottom tabs (S1a)', () {
    final region = find.byKey(const ValueKey<String>('touchRailRegion'));

    Future<ProviderContainer> pump(WidgetTester tester, Size size) async {
      setAdaptiveTestViewport(tester, size);
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[...snAuthenticatedShellOverrides()],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    for (final size in const [Size(834, 1194), Size(678, 1032)]) {
      testWidgets('$size shows the bottom bar and no rail', (tester) async {
        await pump(tester, size);
        expect(region, findsNothing);
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('resizing across 840 keeps the selected tab', (tester) async {
      await pump(tester, const Size(1032, 1376));
      expect(region, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(834, 1194);
      await tester.pumpAndSettle();
      expect(region, findsNothing);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1,
      );
      tester.view.physicalSize = const Size(1032, 1376);
      await tester.pumpAndSettle();
      expect(region, findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('casting state on the shell', () {
    CastSessionState casting({CastCapabilities? caps}) => CastSessionState(
      status: CastStatus.casting,
      device: CastDevice(
        id: 'tv',
        name: 'Living Room TV',
        kind: CastDeviceKind.upnp,
        lastSeen: DateTime(2026),
      ),
      capabilities: caps ?? const CastCapabilities(seek: true, volume: true),
      volume: 0.3,
      volumeStep: 5,
      streamMode: CastStreamMode.proxy,
      queueOnReceiver: false,
    );

    for (final enabled in <bool>[false, true]) {
      testWidgets(
        'phone mini player has no cast button: flag ${enabled ? 'on' : 'off'}',
        (tester) async {
          final fake = FakeCastController();
          addTearDown(fake.dispose);
          final container = snCreateContainerWithDatabase(
            overrides: <Override>[
              ...snAuthenticatedShellOverrides(),
              castingEnabledProvider.overrideWithValue(enabled),
              castControllerProvider.overrideWithValue(fake),
            ],
          );
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: testNavisApp,
            ),
          );
          await tester.pumpAndSettle();
          // The strip never carries a cast button, in any state, flag on or off.
          expect(find.byTooltip('Cast to Device'), findsNothing);
          expect(find.byTooltip('Casting to Living Room TV'), findsNothing);

          fake.forceSession(casting());
          await tester.pumpAndSettle();
          expect(find.byTooltip('Casting to Living Room TV'), findsNothing);
          expect(find.byType(CastButton), findsNothing);

          fake.forceSession(const CastSessionState.idle());
          await tester.pumpAndSettle();
          expect(find.byTooltip('Casting to Living Room TV'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    // UX-26: the phone strip carries no casting content in any session state:
    // the same lines as when not casting (line 2 stays the artist), no device
    // name, no connected glyph, no spinner and no cast button at all.
    for (final (width, scale, status) in const <(double, double, CastStatus)>[
      (390.0, 1.0, CastStatus.casting),
      (320.0, 1.0, CastStatus.casting),
      (390.0, 2.0, CastStatus.casting),
      (390.0, 1.0, CastStatus.connecting),
      (390.0, 1.0, CastStatus.reconnecting),
      (390.0, 1.0, CastStatus.handingBack),
    ]) {
      testWidgets('phone strip at $width text x$scale while ${status.name} '
          'looks like not casting', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 844);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(() {
          tester.view.reset();
          tester.platformDispatcher.clearTextScaleFactorTestValue();
        });
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        final container = snCreateContainerWithDatabase(
          overrides: <Override>[
            ...snAuthenticatedShellOverrides(),
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fake),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        final strip = find.byKey(
          const ValueKey<String>('miniPlayerSwipeSemantics'),
        );
        List<String> lines() => <String>[
          for (final t in tester.widgetList<Text>(
            find.descendant(of: strip, matching: find.byType(Text)),
          ))
            t.data ?? t.textSpan?.toPlainText() ?? '',
        ];
        final idleLines = lines();
        expect(idleLines, isNotEmpty);

        final session = casting();
        fake.forceSession(
          status == CastStatus.casting
              ? session
              : CastSessionState(
                  status: status,
                  device: session.device,
                  capabilities: session.capabilities,
                  volume: session.volume,
                  volumeStep: session.volumeStep,
                  streamMode: session.streamMode,
                  queueOnReceiver: false,
                ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(lines(), idleLines, reason: 'same lines as not casting');
        expect(
          find.byKey(const ValueKey<String>('miniCastLine')),
          findsNothing,
        );
        expect(
          find.descendant(of: strip, matching: find.textContaining('Living')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: strip,
            matching: find.byIcon(Icons.cast_connected),
          ),
          findsNothing,
        );
        expect(
          find.descendant(of: strip, matching: find.byType(CastBusyIndicator)),
          findsNothing,
        );
        expect(
          find.descendant(of: strip, matching: find.byType(CastButton)),
          findsNothing,
        );
        expect(
          find.descendant(of: strip, matching: find.byIcon(Icons.cast)),
          findsNothing,
        );
        expect(find.byTooltip('Casting to Living Room TV'), findsNothing);
        expect(find.byTooltip('Cast to Device'), findsNothing);
        // The heart stays at every width.
        expect(
          find.descendant(
            of: strip,
            matching: find.byIcon(Icons.favorite_border),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }

    // Docked at 2x text: the strip stays inside its 64 px reserve while
    // casting, with no cast button.
    for (final (style, scale) in <(String, double)>[
      ('floating', 1.0),
      ('docked', 1.0),
      ('docked', 2.0),
      ('compact', 1.0),
    ]) {
      testWidgets('phone $style dock at text $scale has no cast button '
          'while casting', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(() {
          tester.view.reset();
          tester.platformDispatcher.clearTextScaleFactorTestValue();
        });
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        final container = snCreateContainerWithDatabase(
          overrides: <Override>[
            ...snAuthenticatedShellOverrides(),
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fake),
            appSettingsProvider.overrideWithValue(
              AsyncData(
                const AppSettingsModel.defaults().copyWith(
                  miniPlayerStyle: style,
                ),
              ),
            ),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        fake.forceSession(casting());
        await tester.pumpAndSettle();
        expect(find.byTooltip('Casting to Living Room TV'), findsNothing);
        final strip = find.byKey(
          const ValueKey<String>('miniPlayerSwipeSemantics'),
        );
        expect(
          find.descendant(of: strip, matching: find.byType(CastButton)),
          findsNothing,
        );
        if (style == 'docked') {
          expect(tester.getSize(strip).height, 64);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('compact radio while casting at 360 px: no overflow, '
        'title keeps 100 px', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(tester.view.reset);
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            playback: const PlaybackSnapshot(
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
            ),
          ),
          castingEnabledProvider.overrideWithValue(true),
          castControllerProvider.overrideWithValue(fake),
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                miniPlayerStyle: 'compact',
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      fake.forceSession(casting());
      await tester.pumpAndSettle();

      expect(find.byTooltip('Casting to Living Room TV'), findsNothing);
      expect(find.byTooltip('Stop Radio'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final title = find.descendant(
        of: find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics')),
        matching: find.byType(MarqueeText),
      );
      final width = tester.getSize(title.first).width;
      // The plain compact card's room: the mini carries no cast button.
      expect(width, greaterThanOrEqualTo(100));
    });

    testWidgets(
      'desktop bar volume drives the receiver, not the local player',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        fake.forceSession(casting());
        final container = snCreateContainerWithDatabase(
          overrides: <Override>[
            ...snAuthenticatedShellOverrides(desktopRuntime: true),
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fake),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        final localBefore = container.read(playbackVolumeProvider);
        final slider = find.descendant(
          of: find.byKey(const ValueKey('desktopPlayerVolumeSlider')),
          matching: find.byType(Slider),
        );
        expect(tester.widget<Slider>(slider).value, closeTo(0.3, 0.001));
        await tester.drag(slider, const Offset(40, 0));
        await tester.pumpAndSettle();
        expect(fake.session.volume, greaterThan(0.3));
        expect(container.read(playbackVolumeProvider), localBefore);

        fake.forceSession(casting(caps: const CastCapabilities(seek: true)));
        await tester.pumpAndSettle();
        expect(tester.widget<Slider>(slider).onChanged, isNull);
        expect(
          find.byTooltip('Volume is set on Living Room TV'),
          findsNWidgets(2),
        );
        expect(tester.takeException(), isNull);
      },
    );

    // Five buttons need 384 px beside the 120 px volume: the 390.6 px column at
    // 720x405 holds them in one row; the 381.2 px column at 680x360 puts the
    // buttons on the slot grid across the column with the volume under them.
    for (final (size, oneRow) in <(Size, bool)>[
      (const Size(720, 405), true),
      (const Size(680, 360), false),
    ]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()} Mini Player '
          'casting: cast-aware volume, ${oneRow ? 'one row' : 'slot grid'}', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final fake = FakeCastController();
        addTearDown(fake.dispose);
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
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fake),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        fake.forceSession(casting(caps: const CastCapabilities(seek: true)));
        await tester.pumpAndSettle();
        final volume = tester.getRect(
          find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
        );
        final seek = tester.getRect(
          find.byKey(const ValueKey<String>('nowPlayingSeekSlider')),
        );
        final queue = tester.getRect(find.byTooltip('Queue'));
        final settings = tester.getRect(find.byTooltip('Settings'));
        final like = tester.getRect(find.byTooltip('Like'));
        expect(find.byTooltip('Casting to Living Room TV'), findsOneWidget);
        expect(find.byTooltip('Volume is set on Living Room TV'), findsWidgets);
        expect(volume.right, closeTo(seek.right, 1));
        if (oneRow) {
          expect(volume.center.dy, closeTo(like.center.dy, 4));
          expect(volume.left, greaterThan(settings.right));
          expect(volume.width, greaterThanOrEqualTo(120));
        } else {
          // Cast is first (owner 2026-12-11), so it takes the left end.
          final cast = tester.getRect(
            find.byTooltip('Casting to Living Room TV'),
          );
          expect(cast.left, closeTo(seek.left, 1));
          expect(cast.right, lessThan(queue.left));
          expect(settings.right, closeTo(seek.right, 1));
          expect(volume.top, greaterThanOrEqualTo(like.bottom));
          expect(volume.left, closeTo(seek.left, 1));
        }
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 5));
      });
    }

    for (final enabled in <bool>[false, true]) {
      testWidgets('desktop mini window overflow: cast entry flag '
          '${enabled ? 'on' : 'off'}', (tester) async {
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
        final container = snCreateContainerWithDatabase(
          overrides: <Override>[
            ...snAuthenticatedShellOverrides(desktopRuntime: true),
            desktopWindowControllerProvider.overrideWith(
              (ref) => windowController,
            ),
            castingEnabledProvider.overrideWithValue(enabled),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('desktopMiniPlayerMoreButton')),
        );
        await tester.pumpAndSettle();
        final entry = find.byKey(
          const ValueKey<String>('desktopMiniPlayerMenu-cast'),
        );
        expect(entry, enabled ? findsOneWidget : findsNothing);
        if (enabled) {
          await tester.tap(entry);
          await tester.pump(const Duration(milliseconds: 600));
          expect(
            find.byKey(const ValueKey<String>('castDevicePicker')),
            findsOneWidget,
          );
          // The real controller's Cast mDNS browse ends its 4 s stale window.
          await tester.pump(const Duration(seconds: 5));
        }
        expect(tester.takeException(), isNull);
      });
    }

    Future<void> openMiniOverflow(
      WidgetTester tester,
      FakeCastController fake, {
      required PlaybackSnapshot playback,
    }) async {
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
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            desktopRuntime: true,
            playback: playback,
          ),
          desktopWindowControllerProvider.overrideWith(
            (ref) => windowController,
          ),
          castingEnabledProvider.overrideWithValue(true),
          castControllerProvider.overrideWithValue(fake),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('desktopMiniPlayerMoreButton')),
      );
      await tester.pumpAndSettle();
    }

    for (final (name, url, ios, enabled) in [
      ('castable station enables', 'https://example.com/radio', false, true),
      ('HLS station disables', 'https://example.com/a.m3u8', false, false),
      ('iOS disables', 'https://example.com/radio', true, false),
    ]) {
      testWidgets('desktop mini window overflow: radio $name Cast to Device', (
        tester,
      ) async {
        if (ios) debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        try {
          final fake = FakeCastController();
          addTearDown(fake.dispose);
          await openMiniOverflow(
            tester,
            fake,
            playback: snActivePlayback.copyWith(
              radioStation: RadioStationMetadata(
                stationId: 'radio-1',
                stationName: 'Test Radio',
                streamUrl: url,
              ),
            ),
          );
          final entry = find.byKey(
            const ValueKey<String>('desktopMiniPlayerMenu-cast'),
          );
          expect(entry, findsOneWidget);
          expect(tester.widget<PopupMenuItem<Object?>>(entry).enabled, enabled);
          expect(
            find.descendant(
              of: entry,
              matching: find.text(
                enabled ? 'Cast to Device' : "This station can't be cast",
              ),
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    testWidgets('desktop mini window overflow: Speed & Pitch says why it is '
        'off while casting', (tester) async {
      final fake = FakeCastController()..forceSession(casting());
      addTearDown(fake.dispose);
      await openMiniOverflow(tester, fake, playback: snActivePlayback);
      final entry = find.byKey(
        const ValueKey<String>('desktopMiniPlayerMenu-speedPitch'),
      );
      expect(tester.widget<PopupMenuItem<Object?>>(entry).enabled, isFalse);
      expect(
        find.descendant(
          of: entry,
          matching: find.text('Not available while casting'),
        ),
        findsOneWidget,
      );
      // Dimmed like the disabled label, not left at full contrast.
      expect(
        tester
            .widget<Text>(find.text('Not available while casting'))
            .style
            ?.color,
        Theme.of(tester.element(entry)).disabledColor,
      );
      expect(tester.takeException(), isNull);
    });

    for (final eqAndSpeed in <bool>[false, true]) {
      testWidgets('desktop bar keeps the transport centred casting '
          '${eqAndSpeed ? 'with' : 'without'} EQ and speed', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final fake = FakeCastController()
          ..forceSession(
            casting(
              caps: CastCapabilities(
                seek: true,
                volume: true,
                eq: eqAndSpeed,
                speed: eqAndSpeed,
              ),
            ),
          );
        addTearDown(fake.dispose);
        final container = snCreateContainerWithDatabase(
          overrides: <Override>[
            ...snAuthenticatedShellOverrides(desktopRuntime: true),
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fake),
            eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
            equalizerProvider.overrideWith(FakeEqController.new),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        final eq = find.byKey(const ValueKey('desktopPlayerEqualizerButton'));
        final speed = find.byKey(const ValueKey('desktopPlayerSpeedButton'));
        // The seek slider spans the rail the transport row is centred in.
        final rail = tester.getCenter(
          find.byKey(const ValueKey('desktopPlayerSeekSlider')),
        );
        final play = tester.getCenter(
          find.byKey(const ValueKey('desktopPlayerPlayPauseButton')),
        );
        expect(play.dx, closeTo(rail.dx, 0.5));
        expect(
          find.descendant(
            of: eq,
            matching: find.byKey(const ValueKey('equalizerQuickPlaceholder')),
          ),
          eqAndSpeed ? findsNothing : findsOneWidget,
        );
        expect(
          find.descendant(
            of: speed,
            matching: find.byKey(const ValueKey('playbackSpeedQuickLabel')),
          ),
          eqAndSpeed ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('cast notices', () {
    CastDevice device0(String id, String name) => CastDevice(
      id: id,
      name: name,
      kind: CastDeviceKind.upnp,
      lastSeen: DateTime(2026),
    );

    Future<(ProviderContainer, FakeCastController)> pumpShell(
      WidgetTester tester, {
      bool enabled = true,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 700);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      final container = snCreateContainerWithDatabase(
        overrides: [
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          castingEnabledProvider.overrideWithValue(enabled),
          castControllerProvider.overrideWithValue(fake),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return (container, fake);
    }

    Finder noticePills() => find.byKey(const ValueKey<String>('appNoticePill'));

    String? openedDevice(WidgetTester tester) => tester
        .widgetList<CastDeviceSettingsScreen>(
          find.byType(CastDeviceSettingsScreen),
        )
        .map((w) => w.deviceId)
        .firstOrNull;

    testWidgets('a failed hand back says where playback went, once', (
      tester,
    ) async {
      final (_, fake) = await pumpShell(tester);
      fake.emitNotice(const HandedBackAfterFailure('Living Room TV'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text(
          'Lost connection to Living Room TV. '
          'Playback moved back to this device.',
        ),
        findsOneWidget,
      );
      expect(find.text('Fix'), findsNothing);
      expect(find.text('Settings'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });

    testWidgets('a rejected key names the server and Fix opens the active '
        'device settings', (tester) async {
      final (container, fake) = await pumpShell(tester);
      fake.addDevice(device0('tv', 'Living Room TV'));
      await fake.connect('tv');
      await tester.pump();
      fake.emitNotice(
        ApiKeyNeeded(container.read(integrationAccountScopeProvider)!),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text('example.com no longer accepts the cast key.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Fix'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(openedDevice(tester), 'tv');
      await tester.pumpAndSettle();
    });

    testWidgets('a rejected key for another server does not name this one', (
      tester,
    ) async {
      final (_, fake) = await pumpShell(tester);
      fake.emitNotice(const ApiKeyNeeded('some-other-server'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text('Your server no longer accepts the cast key.'),
        findsOneWidget,
      );
      expect(find.textContaining('example.com'), findsNothing);
    });

    testWidgets('Fix reaches the most recent device after casting ended, '
        'else the picker', (tester) async {
      final (_, fake) = await pumpShell(tester);
      // The real controller emits a new instance per event.
      var serverId = 'server-1';
      fake.emitNotice(ApiKeyNeeded(serverId));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Fix'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('castDevicePicker')), findsOneWidget);
      expect(openedDevice(tester), isNull);
      Navigator.of(
        tester.element(find.byKey(const ValueKey('castDevicePicker'))),
      ).pop();
      await tester.pumpAndSettle();

      serverId = 'server-2';
      fake.addDevice(device0('tv', 'Living Room TV'));
      await fake.connect('tv');
      await tester.pump();
      await fake.disconnect();
      await tester.pump();
      fake.emitNotice(ApiKeyNeeded(serverId));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Fix'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(openedDevice(tester), 'tv');
      await tester.pumpAndSettle();
    });

    testWidgets('the first direct-token cast warns once and Settings opens '
        'the active device', (tester) async {
      final (_, fake) = await pumpShell(tester);
      fake.addDevice(device0('tv', 'Living Room TV'));
      await fake.connect('tv');
      await tester.pump();
      fake.emitNotice(const FirstDirectTokenCast());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.textContaining('Casting with a password token'),
        findsOneWidget,
      );
      await tester.tap(find.text('Settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(openedDevice(tester), 'tv');
      await tester.pumpAndSettle();
    });

    testWidgets('a Sonos room with UPnP off says how to turn it on, once', (
      tester,
    ) async {
      final (_, fake) = await pumpShell(tester);
      fake.addSonosFixtures();
      await fake.connect(FakeCastController.sonosOffice);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text(
          'Office has UPnP turned off. Turn it on in the Sonos app to cast '
          'there.',
        ),
        findsOneWidget,
      );
      expect(fake.session.status, CastStatus.idle);
    });

    testWidgets('Sonos refusing the token explains the proxy fallback', (
      tester,
    ) async {
      final (_, fake) = await pumpShell(tester);
      fake
        ..addSonosFixtures()
        ..connectStreamMode = CastStreamMode.directToken;
      await fake.connect(FakeCastController.sonosLiving);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text(
          'Sonos plays through Navis, so Living Room streams through this '
          'device instead of using your sign-in token.',
        ),
        findsOneWidget,
      );
      expect(find.text('Settings'), findsNothing);
    });

    testWidgets('on iOS the token refusal points to device settings', (
      tester,
    ) async {
      final (_, fake) = await pumpShell(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        fake
          ..addSonosFixtures()
          ..connectStreamMode = CastStreamMode.directToken;
        await fake.connect(FakeCastController.sonosLiving);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.text(
            "Sonos can't use a sign-in token. Choose Direct (API Key) for "
            'Living Room in device settings.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Settings'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(openedDevice(tester), FakeCastController.sonosLiving);
        await tester.pumpAndSettle();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('session changes alone show nothing', (tester) async {
      final (_, fake) = await pumpShell(tester);
      fake.addDevice(device0('tv', 'Living Room TV'));
      await fake.connect('tv');
      await tester.pump();
      fake.forceSession(
        CastSessionState(
          status: CastStatus.reconnecting,
          device: fake.session.device,
          capabilities: fake.session.capabilities,
          volume: 0.3,
          volumeStep: 5,
          streamMode: CastStreamMode.proxy,
          queueOnReceiver: false,
        ),
      );
      await tester.pump();
      await fake.disconnect();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Lost connection'), findsNothing);
      expect(find.textContaining('cast key'), findsNothing);
      expect(find.textContaining('direct mode'), findsNothing);
      expect(
        find.byKey(const ValueKey('appNoticeDismissAction')),
        findsNothing,
      );
      expect(noticePills(), findsNothing);
    });

    testWidgets('flag off ignores notices', (tester) async {
      final (_, fake) = await pumpShell(tester, enabled: false);
      fake.emitNotice(const HandedBackAfterFailure('Living Room TV'));
      fake.emitNotice(const ApiKeyNeeded('server-1'));
      fake.emitNotice(const FirstDirectTokenCast());
      await tester.pump(const Duration(milliseconds: 400));
      expect(noticePills(), findsNothing);
    });
  });

  group('two-pane settings (G3a)', () {
    Future<ProviderContainer> pumpSettings(
      WidgetTester tester,
      Size size, {
      bool desktop = true,
      List<Override> extra = const <Override>[],
      String location = AppRoutes.settings,
      String? from,
      double textScale = 1,
      bool autohide = false,
      String navbarStyle = 'compact',
      TextDirection? direction,
    }) async {
      // The Linux host is a desktop runtime: pin what this call simulates.
      debugDesktopRuntimeOverride = desktop;
      addTearDown(() => debugDesktopRuntimeOverride = null);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      if (textScale != 1) {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: desktop),
          if (autohide || navbarStyle != 'compact')
            appSettingsProvider.overrideWithValue(
              AsyncData(
                const AppSettingsModel.defaults().copyWith(
                  desktopNavbarStyle: navbarStyle,
                  desktopNavbarAutohide: autohide,
                ),
              ),
            ),
          ...extra,
        ],
      );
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
      await tester.pumpAndSettle();
      if (from != null) {
        container.read(appRouterProvider).go(from);
        await tester.pumpAndSettle();
      }
      container.read(appRouterProvider).go(location);
      await tester.pumpAndSettle();
      return container;
    }

    Finder target(SettingsSearchItem item) => find.byWidgetPredicate(
      (w) => w is SettingsSearchTarget && w.item == item,
    );
    final en = AppLocalizationsEn();
    // The EQ graph toolbar shows text buttons from a graph width measured with
    // Inter (620 at 1.0x, 670 at 1.3x); flutter_test's Ahem is far wider, so a
    // 1280 pane (graph 656) would overflow it. 1.3x keeps that toolbar compact.
    const ahemEqScale = 1.3;
    Finder indexField() => find.descendant(
      of: find.byType(SettingsPaneScope),
      matching: find.byType(ListFilterField),
    );
    // The index is the first list in the row; its field scrolls out of view.
    Finder indexList() => find
        .descendant(
          of: find.byType(SettingsPaneScope),
          matching: find.byType(ListView),
        )
        .first;
    // One tile per index row (a group header with the same name is not one).
    Finder row(String title) => find.descendant(
      of: indexList(),
      matching: find.byWidgetPredicate(
        (w) =>
            (w is ListTile &&
                w.title is Text &&
                (w.title as Text).data == title) ||
            (w is DesktopListRow && w.title == title),
      ),
    );
    // Rows below the fold are not built until scrolled to.
    Future<void> tapRow(WidgetTester tester, String title) async {
      final scrollable = find
          .descendant(of: indexList(), matching: find.byType(Scrollable))
          .first;
      tester.state<ScrollableState>(scrollable).position.jumpTo(0);
      await tester.pump();
      await tester.scrollUntilVisible(row(title), 120, scrollable: scrollable);
      // Built is not visible: a row just past the edge would miss the tap.
      await tester.ensureVisible(row(title));
      await tester.pump();
      await tester.tap(row(title));
      await tester.pumpAndSettle();
    }

    // The index column itself: the field scrolls out of the list.
    Rect fieldRect(WidgetTester tester) => tester.getRect(
      find
          .byWidgetPredicate(
            (w) => w is SizedBox && w.width == kSettingsIndexWidth,
          )
          .first,
    );
    Finder selectedRows() => find.descendant(
      of: indexList(),
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.selected == true,
      ),
    );
    void expectSelected(String title) {
      expect(selectedRows(), findsOneWidget);
      expect(
        find.descendant(of: selectedRows(), matching: find.text(title)),
        findsOneWidget,
      );
    }

    String location(ProviderContainer container) {
      final router = container.read(appRouterProvider);
      return topLocationOf(router.routerDelegate.currentConfiguration).path;
    }

    for (final (name, size, desktop) in <(String, Size, bool)>[
      ('touch landscape 1194x834', const Size(1194, 834), false),
      ('desktop 960x720', const Size(960, 720), true),
      ('desktop 1280x800', const Size(1280, 800), true),
      ('desktop 1920x1080', const Size(1920, 1080), true),
    ]) {
      testWidgets('index stays put while pages change at $name', (
        tester,
      ) async {
        final container = await pumpSettings(tester, size, desktop: desktop);
        expect(indexField(), findsOneWidget);
        expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
        expectSelected(en.settingsPlaybackTitle);
        final rect = fieldRect(tester);
        expect(rect.width, greaterThan(200));

        await tapRow(tester, en.settingsSyncTitle);
        expect(location(container), SettingsPage.sync.location);
        expect(fieldRect(tester), rect);
        expectSelected(en.settingsSyncTitle);

        await tapRow(tester, en.settingsPlaybackTitle);
        expect(location(container), SettingsPage.playback.location);
        expect(fieldRect(tester), rect);
        expectSelected(en.settingsPlaybackTitle);
        expect(find.byType(PlaybackSettingsScreen), findsOneWidget);

        container.read(appRouterProvider).go(AppearancePage.shape.location);
        await tester.pumpAndSettle();
        expect(fieldRect(tester), rect);
        // Appearance is below the fold on short windows.
        await tester.scrollUntilVisible(
          row(en.settingsAppearanceTitle),
          200,
          scrollable: find
              .descendant(of: indexList(), matching: find.byType(Scrollable))
              .first,
        );
        expectSelected(en.settingsAppearanceTitle);
      });
    }

    testWidgets('Playback opens once: the covered root renders nothing', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1280, 800),
        location: SettingsPage.playback.location,
      );
      expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
      expect(
        find.byType(PlaybackSettingsScreen, skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('narrow windows push full screen pages as before', (
      tester,
    ) async {
      for (final (size, desktop) in <(Size, bool)>[
        (const Size(390, 844), false),
        (const Size(678, 1032), false),
        (const Size(900, 700), true),
      ]) {
        final container = await pumpSettings(tester, size, desktop: desktop);
        expect(find.byType(SettingsPaneScope), findsNothing, reason: '$size');
        expect(find.byType(PlaybackSettingsScreen), findsNothing);
        await tester.ensureVisible(find.text(en.settingsSyncTitle));
        await tester.pump();
        await tester.tap(find.text(en.settingsSyncTitle));
        await tester.pumpAndSettle();
        expect(location(container), SettingsPage.sync.location);
        expect(
          find.descendant(
            of: find.byType(SyncSettingsScreen),
            matching: find.byTooltip('Back'),
          ),
          findsOneWidget,
          reason: '$size',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('touch Back from a page shows the root, then leaves', (
      tester,
    ) async {
      final container = await pumpSettings(tester, const Size(1194, 834));
      await tapRow(tester, en.settingsSyncTitle);
      final router = container.read(appRouterProvider);
      expect(router.canPop(), isTrue);
      router.pop();
      await tester.pumpAndSettle();
      expect(location(container), AppRoutes.settings);
      expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
      expect(router.canPop(), isFalse);
    });

    testWidgets('rotating 1194x834 <-> 834x1194 keeps the pane and the page', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1194, 834),
        desktop: false,
        location: SettingsPage.playback.location,
      );
      // A page long enough to scroll at both sizes (Sync now fits a tablet).
      expect(indexField(), findsOneWidget);
      final sync = tester.state(find.byType(PlaybackSettingsScreen));
      final scrollable = find
          .descendant(
            of: find.byType(PlaybackSettingsScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      tester.state<ScrollableState>(scrollable).position.jumpTo(40);
      await tester.pump();
      for (final size in const <Size>[Size(834, 1194), Size(1194, 834)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(indexField(), findsOneWidget, reason: '$size');
        expect(tester.state(find.byType(PlaybackSettingsScreen)), same(sync));
        expect(
          tester.state<ScrollableState>(scrollable).position.pixels,
          40,
          reason: '$size',
        );
      }
    });

    testWidgets('Split View 834 -> 678 crosses the gate with the page kept', (
      tester,
    ) async {
      final container = await pumpSettings(
        tester,
        const Size(834, 1194),
        desktop: false,
        location: SettingsPage.sync.location,
      );
      expect(indexField(), findsOneWidget);
      final sync = tester.state(find.byType(SyncSettingsScreen));
      tester.view.physicalSize = const Size(678, 1032);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPaneScope), findsNothing);
      expect(tester.state(find.byType(SyncSettingsScreen)), same(sync));
      container.read(appRouterProvider).pop();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      tester.view.physicalSize = const Size(834, 1194);
      await tester.pumpAndSettle();
      expect(indexField(), findsOneWidget);
      expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
    });

    group('iPad portrait two-pane (G3b)', () {
      for (final size in const <Size>[Size(744, 1133), Size(834, 1194)]) {
        Future<ProviderContainer> pumpIpad(
          WidgetTester tester, {
          String location = AppRoutes.settings,
          double textScale = 1,
        }) => pumpSettings(
          tester,
          size,
          desktop: false,
          location: location,
          textScale: textScale,
        );

        testWidgets('$size: index and Playback side by side, no back arrow', (
          tester,
        ) async {
          await pumpIpad(tester);
          expect(indexField(), findsOneWidget);
          expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
          expectSelected(en.settingsPlaybackTitle);
          expect(
            find.descendant(
              of: find.byType(PlaybackSettingsScreen),
              matching: find.byTooltip('Back'),
            ),
            findsNothing,
            reason: 'first-level page in the pane',
          );
          final body = tester.getRect(find.byType(SettingsPaneScope));
          expect(body.width, size.width, reason: 'no rail, no gutter');
          final scope = tester.widget<SettingsPaneScope>(
            find.byType(SettingsPaneScope),
          );
          expect(scope.pageColumn, body.width - 376);
          expect(scope.previewColumn, isNull);
          final index = fieldRect(tester);
          expect(index.left, body.left + kSettingsPaneTouchGutter);
          expect(
            tester.getTopLeft(find.byType(PlaybackSettingsScreen)).dx,
            index.right + kSettingsPaneTouchGutter,
          );
          expect(find.byType(SettingsColumns), findsNothing);
          expect(tester.takeException(), isNull);
        });

        testWidgets('$size: Shape keeps its back arrow, band and tabs', (
          tester,
        ) async {
          await pumpIpad(tester, location: AppearancePage.shape.location);
          expect(find.byType(SettingsPaneScope), findsOneWidget);
          final bar = find.descendant(
            of: find.byType(AppBar),
            matching: find.text(en.appearanceShapeTitle),
          );
          expect(bar, findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byTooltip('Back'),
            ),
            findsOneWidget,
          );
          await tester.scrollUntilVisible(
            row(en.settingsAppearanceTitle),
            200,
            scrollable: find
                .descendant(of: indexList(), matching: find.byType(Scrollable))
                .first,
          );
          expectSelected(en.settingsAppearanceTitle);
          // Band, not a column; the tabs sit above full width options.
          expect(
            find.byKey(const ValueKey('sectionPreviewFrame')),
            findsNothing,
          );
          final band = find.byType(SliverPersistentHeader);
          expect(band, findsOneWidget);
          final tabs = find.byType(TabBar);
          expect(tabs, findsOneWidget);
          final scope = tester.getRect(find.byType(SectionPreviewScrollView));
          expect(tester.getRect(tabs).width, scope.width);
          expect(tester.getRect(tabs).top, greaterThanOrEqualTo(scope.top));
          expect(
            tester.getRect(find.byType(CustomScrollView)).width,
            scope.width,
            reason: 'options use the whole pane page',
          );
          // Tapping a tab jumps to its section (the strip scrolls first).
          final scroll = tester
              .state<ScrollableState>(
                find
                    .descendant(
                      of: find.byType(SectionPreviewScrollView),
                      matching: find.byType(Scrollable),
                    )
                    .first,
              )
              .position;
          expect(scroll.pixels, 0);
          final artist = find.descendant(
            of: tabs,
            matching: find.text(en.appearanceArtistCardShapeLabel),
          );
          await tester.scrollUntilVisible(
            artist,
            100,
            scrollable: find
                .descendant(of: tabs, matching: find.byType(Scrollable))
                .first,
          );
          await tester.tap(artist);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          // A page that fits (834x1194) has nothing to scroll: the tab still
          // selects its section.
          expect(
            scroll.pixels,
            scroll.maxScrollExtent > 0 ? greaterThan(0) : 0,
          );
          expect(tester.widget<TabBar>(tabs).controller!.index, 3);
          expect(tester.takeException(), isNull);
        });

        testWidgets('$size: a search result opens in the pane', (tester) async {
          final container = await pumpIpad(tester);
          await tester.enterText(indexField(), 'replay');
          await tester.pumpAndSettle();
          await tester.tap(
            find
                .descendant(
                  of: indexList(),
                  matching: find.textContaining('ReplayGain'),
                )
                .first,
          );
          await tester.pumpAndSettle();
          expect(location(container), SettingsPage.playback.location);
          expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
          expect(indexField(), findsOneWidget);
        });

        testWidgets('$size: the last index row clears the dock', (
          tester,
        ) async {
          await pumpIpad(tester);
          final scrollable = find
              .descendant(of: indexList(), matching: find.byType(Scrollable))
              .first;
          final position = tester.state<ScrollableState>(scrollable).position;
          position.jumpTo(position.maxScrollExtent);
          await tester.pump();
          final about = tester.getRect(row(en.aboutTitle));
          final dock = find.byType(NavigationBar);
          final floor = dock.evaluate().isEmpty
              ? size.height
              : tester.getTopLeft(dock).dy;
          expect(about.bottom, lessThanOrEqualTo(floor));
          expect(about.top, greaterThan(0));
        });
      }
    });

    testWidgets('golden: Shape in the pane at 834x1194', (tester) async {
      await pumpSettings(
        tester,
        const Size(834, 1194),
        desktop: false,
        location: AppearancePage.shape.location,
      );
      await expectLater(
        find.byKey(const ValueKey<String>('appShellScaffold')),
        matchesGoldenFile('goldens/settings_ipad_portrait_834.png'),
      );
    });

    group('native desktop panel (G3b)', () {
      Rect body(WidgetTester tester) =>
          tester.getRect(find.byType(SettingsPaneScope));
      Rect bar(WidgetTester tester) =>
          tester.getRect(find.byKey(const ValueKey('desktopSidebarRegion')));
      Finder optionText() =>
          find.text(en.playbackSettingsQueueSectionTitle).first;
      Finder pageTitle() => find
          .descendant(
            of: find.byType(AppBar),
            matching: find.text(en.settingsPlaybackTitle),
          )
          .first;

      void expectFlush(WidgetTester tester) {
        final panel = fieldRect(tester);
        expect(panel.left, body(tester).left);
        expect(panel.width, kSettingsIndexWidth);
        expect(panel.top, body(tester).top);
        expect(panel.height, body(tester).height);
        expect(tester.getTopLeft(optionText()).dx, panel.right + 48);
        expect(tester.getTopLeft(pageTitle()).dx, panel.right + 48);
      }

      testWidgets('1920 native: panel flush beside the sidebar', (
        tester,
      ) async {
        await pumpSettings(tester, const Size(1920, 1080));
        final panel = fieldRect(tester);
        expect(panel.left, bar(tester).right + 1, reason: '1 px divider');
        expectFlush(tester);
        // The page keeps its place from the panel at every width: no centring.
        for (final size in const <Size>[Size(1280, 800), Size(2560, 1440)]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expectFlush(tester);
        }
      });

      testWidgets('macOS titles start at panel + 48 too (no centring)', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        try {
          await pumpSettings(tester, const Size(1920, 1080));
          expectFlush(tester);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

      testWidgets('RTL 1920: panel on the right, hairline on its end', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          direction: TextDirection.rtl,
        );
        final panel = fieldRect(tester);
        expect(panel.right, body(tester).right);
        expect(panel.width, kSettingsIndexWidth);
        expect(
          tester.getTopRight(optionText()).dx,
          panel.left - 48,
          reason: 'page text starts 48 from the panel, on its start side',
        );
        expect(tester.getTopRight(pageTitle()).dx, panel.left - 48);
        // The end side is the left edge in RTL.
        final hairline = tester
            .widgetList<DecoratedBox>(
              find.descendant(
                of: find.byType(SettingsPaneScope),
                matching: find.byType(DecoratedBox),
              ),
            )
            .map((d) => d.decoration)
            .whereType<BoxDecoration>()
            .map((d) => d.border)
            .whereType<BorderDirectional>()
            .first;
        expect(hairline.start, BorderSide.none);
        expect(hairline.end.width, 1);
        // Two columns mirror: the first is the right one.
        final queue = tester.getRect(target(SettingsSearchItem.queue));
        final speed = tester.getRect(target(SettingsSearchItem.speedPitch));
        expect(queue.right, greaterThan(speed.right));
        // Sound heads the first column.
        expect(
          speed.top,
          tester.getTopLeft(find.byType(AppearanceHeading).first).dy,
          reason: 'columns start level',
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('golden: Playback in two columns at 1920', (tester) async {
        await pumpSettings(tester, const Size(1920, 1080));
        await expectLater(
          find.byKey(const ValueKey<String>('appShellScaffold')),
          matchesGoldenFile('goldens/settings_native_1920.png'),
        );
      });

      testWidgets('golden: Playback in three columns at 2560', (tester) async {
        await pumpSettings(tester, const Size(2560, 1440));
        await expectLater(
          find.byKey(const ValueKey<String>('appShellScaffold')),
          matchesGoldenFile('goldens/settings_native_2560.png'),
        );
      });

      testWidgets('autohide: panel sits at 73 and the overlay never moves it', (
        tester,
      ) async {
        await pumpSettings(tester, const Size(1920, 1080), autohide: true);
        final closed = fieldRect(tester);
        expect(closed.left, 73);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: const Offset(900, 300));
        await mouse.moveTo(const Offset(30, 300));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        expect(
          tester
              .getSize(find.byKey(const ValueKey('desktopAutohideRail')))
              .width,
          greaterThan(72),
        );
        expect(fieldRect(tester), closed);
      });

      testWidgets('resizing keeps the page state across 950, 1100 and 2276', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1280, 800),
          location: SettingsPage.playback.location,
        );
        final playback = tester.state(find.byType(PlaybackSettingsScreen));
        for (final size in const <Size>[
          Size(2560, 1440),
          Size(1920, 1080),
          Size(1100, 800),
          Size(960, 720),
          Size(1280, 800),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(
            find.byType(SettingsPaneScope),
            findsOneWidget,
            reason: '$size',
          );
          expect(
            tester.state(find.byType(PlaybackSettingsScreen)),
            same(playback),
            reason: '$size',
          );
        }
        await tester.pump(const Duration(seconds: 10));
      });
    });

    testWidgets('a search result opens in the pane and the query stays', (
      tester,
    ) async {
      final container = await pumpSettings(tester, const Size(1280, 800));
      await tester.enterText(indexField(), 'replay');
      await tester.pumpAndSettle();
      final result = find
          .descendant(
            of: indexList(),
            matching: find.textContaining('ReplayGain'),
          )
          .first;
      await tester.tap(result);
      await tester.pumpAndSettle();
      expect(location(container), SettingsPage.playback.location);
      expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: indexField(),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        'replay',
      );
      // A second result on the page that is already open reveals again.
      await tester.tap(result);
      await tester.pumpAndSettle();
      expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
    });

    // The reveal of one settings row: where it is and whether it is tinted.
    bool isTinted(WidgetTester tester, SettingsSearchItem item) {
      final material = tester.widget<Material>(
        find
            .descendant(of: target(item), matching: find.byType(Material))
            .first,
      );
      return material.color != Colors.transparent;
    }

    void expectRevealedInPane(WidgetTester tester, SettingsSearchItem item) {
      expect(target(item), findsOneWidget);
      final rect = tester.getRect(target(item));
      expect(rect.left, greaterThanOrEqualTo(fieldRect(tester).right));
      expect(rect.top, inInclusiveRange(0, 400));
      expect(isTinted(tester, item), isTrue);
    }

    testWidgets('a focus deep link reveals and tints its row in the pane', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1280, 800),
        location: '${SettingsPage.playback.location}?focus=replayGain',
      );
      expect(indexField(), findsOneWidget);
      expectRevealedInPane(tester, SettingsSearchItem.replayGain);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(isTinted(tester, SettingsSearchItem.replayGain), isFalse);
    });

    // Offstage copies count: a pushed second page would be one.
    Finder playbacks() =>
        find.byType(PlaybackSettingsScreen, skipOffstage: false);

    // The desktop "Lyrics Style" row also matches "lyrics": skip it.
    Future<void> openResult(
      WidgetTester tester,
      String query,
      String title,
    ) async {
      await tester.enterText(indexField(), query);
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: indexList(),
              matching: find.byWidgetPredicate((w) {
                if (w is! Text) return false;
                final text = w.data ?? w.textSpan?.toPlainText() ?? '';
                return text.contains(title) && !text.contains('Style');
              }),
            )
            .first,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('two results in a row on the open page both reveal', (
      tester,
    ) async {
      await pumpSettings(tester, const Size(1280, 800));
      await openResult(tester, 'replay', 'ReplayGain');
      expect(playbacks(), findsOneWidget);
      expectRevealedInPane(tester, SettingsSearchItem.replayGain);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      // The same page is open: the second result still scrolls and tints.
      await openResult(tester, 'cached', 'Play Cached Copies');
      expect(playbacks(), findsOneWidget);
      expectRevealedInPane(tester, SettingsSearchItem.cachedPlayback);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets("a new result clears the previous row's tint at once", (
      tester,
    ) async {
      await pumpSettings(tester, const Size(1280, 800));
      await openResult(tester, 'replay', 'ReplayGain');
      expect(isTinted(tester, SettingsSearchItem.replayGain), isTrue);
      // Well inside the 2.5 s tint of the first row.
      await openResult(tester, 'cached', 'Play Cached Copies');
      expect(isTinted(tester, SettingsSearchItem.replayGain), isFalse);
      expect(isTinted(tester, SettingsSearchItem.cachedPlayback), isTrue);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('a text scale change keeps a lit row lit', (tester) async {
      await pumpSettings(tester, const Size(1280, 800));
      await openResult(tester, 'replay', 'ReplayGain');
      expect(isTinted(tester, SettingsSearchItem.replayGain), isTrue);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pump();
      expect(isTinted(tester, SettingsSearchItem.replayGain), isTrue);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    group('pane title bar when content scrolls under it', () {
      // The Playback page's own AppBar, and its page scrolled by [dy].
      Material bar(WidgetTester tester) => tester.widget<Material>(
        find
            .descendant(
              of: find.byType(AppBar),
              matching: find.byType(Material),
            )
            .first,
      );
      Future<void> scrollPlayback(WidgetTester tester) async {
        await tester.drag(
          find
              .descendant(
                of: find.byType(PlaybackSettingsScreen),
                matching: find.byType(Scrollable),
              )
              .first,
          const Offset(0, -400),
        );
        await tester.pumpAndSettle();
      }

      testWidgets('desktop pane: one colour, a hairline only when scrolled', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1280, 800),
          location: SettingsPage.playback.location,
        );
        final outline = Theme.of(tester.element(find.byType(AppBar).first))
            .colorScheme
            .outlineVariant;
        final titleX = tester
            .getTopLeft(
              find
                  .descendant(
                    of: find.byType(AppBar),
                    matching: find.byType(Text),
                  )
                  .first,
            )
            .dx;
        // The heading's own text, inside its 16 gutter.
        final optionX = tester
            .getTopLeft(
              find
                  .descendant(
                    of: target(SettingsSearchItem.replayGain),
                    matching: find.byType(Text),
                  )
                  .first,
            )
            .dx;
        final rest = bar(tester);
        expect(rest.elevation, 0, reason: 'no hairline at rest');
        await scrollPlayback(tester);
        final scrolled = bar(tester);
        expect(scrolled.color, rest.color, reason: 'no scrolled-under tint');
        expect(scrolled.elevation, greaterThan(0), reason: 'hairline');
        expect(scrolled.shadowColor, outline);
        expect(scrolled.surfaceTintColor, Colors.transparent);
        // Geometry is untouched: the title starts where the options do.
        final titleAfter = tester
            .getTopLeft(
              find
                  .descendant(
                    of: find.byType(AppBar),
                    matching: find.byType(Text),
                  )
                  .first,
            )
            .dx;
        expect(titleAfter, titleX);
        expect(titleX, optionX, reason: 'panel + 48');
        await tester.pump(const Duration(seconds: 10));
      });

      for (final (name, size, desktop) in <(String, Size, bool)>[
        ('phone 390', const Size(390, 844), false),
        ('tablet touch pane 1194', const Size(1194, 834), false),
        ('desktop single pane 900', const Size(900, 800), true),
      ]) {
        testWidgets('$name keeps the scrolled-under tint', (tester) async {
          await pumpSettings(
            tester,
            size,
            desktop: desktop,
            location: SettingsPage.playback.location,
          );
          final rest = bar(tester).color;
          await scrollPlayback(tester);
          expect(bar(tester).color, isNot(rest));
          await tester.pump(const Duration(seconds: 10));
        });
      }
    });

    group('two-column long pages (G3c)', () {
      // Each column of a split page is its own focus group.
      int groups(WidgetTester tester) => tester
          .widgetList(
            find.descendant(
              of: find.byType(SettingsColumns),
              matching: find.byWidgetPredicate(
                (w) => w is FocusTraversalGroup && w.child is Column,
              ),
            ),
          )
          .length;

      // Two pumpSettings in one test leave a timer pending: resize instead.
      Future<void> widen(WidgetTester tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        await tester.pumpAndSettle();
      }

      testWidgets('Playback is two columns from a 1100 page column', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1280, 800),
          location: SettingsPage.playback.location,
        );
        expect(find.byType(SettingsColumns), findsNothing);
        final narrowLeft = tester.getTopLeft(
          target(SettingsSearchItem.replayGain),
        );
        expect(
          tester.getTopLeft(target(SettingsSearchItem.speedPitch)).dx,
          narrowLeft.dx,
          reason: 'one column at 1280',
        );

        await widen(tester);
        expect(find.byType(SettingsColumns), findsOneWidget);
        expect(groups(tester), 2);
        final left = tester.getRect(target(SettingsSearchItem.queue));
        final right = tester.getRect(target(SettingsSearchItem.speedPitch));
        expect(right.left, greaterThan(left.right));
        // Sound heads the first column.
        expect(
          right.top,
          tester.getTopLeft(find.byType(AppearanceHeading).first).dy,
          reason: 'columns start level',
        );
        expect(
          tester.getTopLeft(target(SettingsSearchItem.replayGain)).dx,
          left.left,
          reason: 'ReplayGain stays in the left column',
        );
      });

      testWidgets('a focus reveal reaches the right column', (tester) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: '${SettingsPage.playback.location}?focus=streamingQuality',
        );
        expectRevealedInPane(tester, SettingsSearchItem.streamingQuality);
        expect(
          tester.getTopLeft(target(SettingsSearchItem.streamingQuality)).dx,
          greaterThan(tester.getTopLeft(target(SettingsSearchItem.queue)).dx),
        );
      });

      // The scrollable of the page inside its SettingsPageWidth.
      Rect pageRect(WidgetTester tester) => tester.getRect(
        find
            .descendant(
              of: find.byType(SettingsPageWidth),
              matching: find.byType(Scrollable),
            )
            .first,
      );

      for (final page in <SettingsPage>[
        SettingsPage.playback,
        SettingsPage.integrations,
        SettingsPage.sync,
        SettingsPage.cache,
      ]) {
        testWidgets('${page.name} splits at 1920 and not at 1280', (
          tester,
        ) async {
          await pumpSettings(
            tester,
            const Size(1280, 800),
            location: page.location,
          );
          expect(find.byType(SettingsColumns), findsNothing);
          await widen(tester);
          expect(find.byType(SettingsColumns), findsOneWidget);
          expect(groups(tester), 2);
          expect(tester.takeException(), isNull);
          // The split page takes the whole page column, in even halves.
          final pc = tester
              .widget<SettingsPaneScope>(find.byType(SettingsPaneScope))
              .pageColumn;
          final page0 = pageRect(tester);
          expect(page0.width, closeTo(pc, 1), reason: 'fills the column');
          final cols = tester.getRect(find.byType(SettingsColumns));
          final rects = find
              .descendant(
                of: find.byType(SettingsColumns),
                matching: find.byWidgetPredicate(
                  (w) => w is FocusTraversalGroup && w.child is Column,
                ),
              )
              .evaluate()
              .map((e) => tester.getRect(find.byWidget(e.widget)))
              .toList();
          // Fixed 560 boxes, 48 apart, start-aligned; slack on the end side.
          expect(rects.length, 2);
          expect(rects[0].width, kSettingsColumnWidth);
          expect(rects[1].width, kSettingsColumnWidth);
          expect(rects[1].left - rects[0].right, kSettingsColumnGap);
          expect(rects[0].left, cols.left);
          expect(rects[1].right, lessThanOrEqualTo(cols.right));
          // Some pages hold a short timer (probes, reveal tint).
          await tester.pump(const Duration(seconds: 10));
        });
      }

      // G3c: the page area decides the count (Integrations gets three at
      // 2560 like Playback). Heights here are Ahem, not real fonts, so the
      // 1.3 x mean gate only catches gross imbalance; the real-font balance
      // is checked in the runtime pass.
      for (final (page, size, count) in <(SettingsPage, Size, int)>[
        (SettingsPage.playback, const Size(1920, 1080), 2),
        (SettingsPage.playback, const Size(2560, 1440), 3),
        (SettingsPage.integrations, const Size(1920, 1080), 2),
        // Integrations has only two even halves, so it stays at two columns.
        (SettingsPage.integrations, const Size(2560, 1440), 2),
      ]) {
        testWidgets('${page.name} columns balance at ${size.width.toInt()}', (
          tester,
        ) async {
          await pumpSettings(tester, size, location: page.location);
          final heights = find
              .descendant(
                of: find.byType(SettingsColumns),
                matching: find.byWidgetPredicate(
                  (w) => w is FocusTraversalGroup && w.child is Column,
                ),
              )
              .evaluate()
              .map((e) => tester.getSize(find.byWidget(e.widget)).height)
              .toList();
          expect(heights.length, count, reason: '$heights');
          final mean = heights.reduce((a, b) => a + b) / heights.length;
          expect(
            heights.reduce((a, b) => a > b ? a : b),
            lessThanOrEqualTo(1.3 * mean),
            reason: '$heights',
          );
          await tester.pump(const Duration(seconds: 10));
        });
      }

      // Reset starts with a heading, not a rule, and its rows stay inside the
      // column.
      testWidgets('Storage & Cache rows stay inside the column, with no rule', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1280, 800),
          location: SettingsPage.cache.location,
        );
        await widen(tester);
        final rows = tester.getRect(
          find.byKey(const ValueKey('deleteAllPresets')),
        );
        expect(rows.width, lessThanOrEqualTo(kSettingsColumnWidth));
        expect(
          find.descendant(
            of: find.byType(SettingsColumns),
            matching: find.byType(Divider),
          ),
          findsNothing,
        );
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets('Server splits into two columns at 1920 (F4)', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: SettingsPage.server.location,
        );
        expect(find.byType(SettingsColumns), findsOneWidget);
        // The identity block (name, Test Connection, addresses) is the target.
        final card = tester.getRect(
          target(SettingsSearchItem.serverConnection),
        );
        expect(card.width, lessThanOrEqualTo(kSettingsColumnWidth));
        // Account starts the second column.
        expect(
          tester.getTopLeft(find.text(en.serverSettingsAccountSection)).dx,
          greaterThanOrEqualTo(card.left + kSettingsColumnWidth),
        );
        final button = tester.getRect(
          find.ancestor(
            of: find.text(en.serverSettingsTestConnection),
            matching: find.byType(FilledButton),
          ),
        );
        expect(button.left, greaterThanOrEqualTo(card.left));
        expect(button.right, lessThanOrEqualTo(card.right));
        expect(button.bottom, lessThan(card.bottom));
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets(
        'single-column pages keep the 720 measure at 1920 (Downloads has its own 1200)',
        (tester) async {
          await pumpSettings(
            tester,
            const Size(1920, 1080),
            location: SettingsPage.interface.location,
          );
          void expectMeasure() {
            expect(
              pageRect(tester).width,
              lessThanOrEqualTo(kSettingsPageMeasure),
            );
            expect(
              pageRect(tester).left,
              tester.getTopLeft(find.byType(SettingsPageWidth)).dx,
            );
          }

          expectMeasure();
          await tester.pump(const Duration(seconds: 10));
        },
      );

      for (final (name, size, desktop) in <(String, Size, bool)>[
        ('desktop 1000', const Size(1000, 800), true),
        ('touch 1194', const Size(1194, 834), false),
      ]) {
        for (final page in <SettingsPage>[
          SettingsPage.playback,
          SettingsPage.cache,
        ]) {
          testWidgets('${page.name} keeps the 720 measure at $name', (
            tester,
          ) async {
            await pumpSettings(
              tester,
              size,
              desktop: desktop,
              location: page.location,
            );
            expect(find.byType(SettingsColumns), findsNothing);
            final r = pageRect(tester);
            expect(r.width, lessThanOrEqualTo(kSettingsPageMeasure));
            expect(
              r.left,
              tester.getTopLeft(find.byType(SettingsPageWidth)).dx,
            );
            await tester.pump(const Duration(seconds: 10));
          });
        }
      }

      testWidgets('Playback at 1920 and 2.0x text does not overflow', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: SettingsPage.playback.location,
        );
        expect(find.byType(SettingsColumns), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Tab goes index, then the left column, then the right', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: SettingsPage.playback.location,
        );
        final index = fieldRect(tester);
        final page = tester.getRect(find.byType(PlaybackSettingsScreen));
        final middle = page.left + page.width / 2;
        String zone() {
          final focus = FocusManager.instance.primaryFocus;
          final box = focus?.context?.findRenderObject();
          if (box is! RenderBox || !box.hasSize) return 'out';
          final x = box.localToGlobal(box.size.center(Offset.zero)).dx;
          if (x >= index.left && x <= index.right) return 'index';
          if (x < page.left || x > page.right) return 'out';
          return x < middle ? 'left' : 'right';
        }

        tester
            .widget<EditableText>(
              find.descendant(
                of: indexField(),
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .requestFocus();
        await tester.pump();
        final seen = <String>[zone()];
        for (var i = 0; i < 120; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          final z = zone();
          if (z == 'out') break;
          if (z != seen.last) seen.add(z);
        }
        // The page group then wraps within itself; it never goes back.
        expect(seen.take(3), <String>['index', 'left', 'right']);
        expect(seen, isNot(contains('out')));
        expect(seen.skip(1), isNot(contains('index')));
      });

      List<Rect> columnRects(WidgetTester tester) => find
          .descendant(
            of: find.byType(SettingsColumns),
            matching: find.byWidgetPredicate(
              (w) => w is FocusTraversalGroup && w.child is Column,
            ),
          )
          .evaluate()
          .map((e) => tester.getRect(find.byWidget(e.widget)))
          .toList();

      testWidgets('Playback at 2560 is three 560 columns', (tester) async {
        await pumpSettings(
          tester,
          const Size(2560, 1440),
          location: SettingsPage.playback.location,
        );
        expect(groups(tester), 3);
        final cols = columnRects(tester);
        for (final r in cols) {
          expect(r.width, kSettingsColumnWidth);
        }
        expect(cols[1].left - cols[0].right, kSettingsColumnGap);
        expect(cols[2].left - cols[1].right, kSettingsColumnGap);
        expect(cols[0].left, tester.getRect(find.byType(SettingsColumns)).left);
        // Queue | Volume | Streaming head the three columns.
        expect(
          tester.getTopLeft(target(SettingsSearchItem.queue)).dx,
          cols[0].left,
        );
        expect(
          tester.getTopLeft(target(SettingsSearchItem.replayGain)).dx,
          cols[1].left,
        );
        expect(
          tester.getTopLeft(target(SettingsSearchItem.streamingQuality)).dx,
          cols[2].left,
        );
        await tester.pump(const Duration(seconds: 10));
      });

      // A section header drops its 24 top padding only where it starts a
      // column; one lower in a column keeps it (Speed & Pitch under Volume).
      for (final size in const <Size>[Size(1920, 1080), Size(2560, 1440)]) {
        testWidgets('Playback headers are flush only at a column head at '
            '${size.width.toInt()}', (tester) async {
          await pumpSettings(
            tester,
            size,
            location: SettingsPage.playback.location,
          );
          final cols = columnRects(tester);
          final headers = tester
              .widgetList<AppearanceHeading>(
                find.descendant(
                  of: find.byType(SettingsColumns),
                  matching: find.byType(AppearanceHeading),
                ),
              )
              .toList();
          var heads = 0;
          for (final col in cols) {
            final inCol = <(Rect, AppearanceHeading)>[
              for (final h in headers)
                if (col.contains(tester.getTopLeft(find.byWidget(h))))
                  (tester.getRect(find.byWidget(h)), h),
            ]..sort((a, b) => a.$1.top.compareTo(b.$1.top));
            // Desktop has no Lyrics section, so a column can hold one header.
            expect(inCol, isNotEmpty);
            for (final (i, (rect, h)) in inCol.indexed) {
              final top = h.topPadding ?? kAppearanceHeadingTop;
              expect(
                top,
                i == 0 ? 0 : kAppearanceHeadingTop,
                reason: '${h.title} in a column',
              );
              if (i == 0) {
                heads++;
                expect(rect.top, col.top, reason: '${h.title} heads a column');
              }
            }
          }
          expect(heads, cols.length);
          await tester.pump(const Duration(seconds: 10));
        });
      }

      testWidgets('a focus reveal reaches the third column at 2560', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(2560, 1440),
          location: '${SettingsPage.playback.location}?focus=streamingQuality',
        );
        expectRevealedInPane(tester, SettingsSearchItem.streamingQuality);
        expect(
          tester.getTopLeft(target(SettingsSearchItem.streamingQuality)).dx,
          columnRects(tester)[2].left,
        );
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      });

      testWidgets('Tab goes index, then column 1, 2 and 3 at 2560', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(2560, 1440),
          location: SettingsPage.playback.location,
        );
        final index = fieldRect(tester);
        final cols = columnRects(tester);
        String zone() {
          final focus = FocusManager.instance.primaryFocus;
          final box = focus?.context?.findRenderObject();
          if (box is! RenderBox || !box.hasSize) return 'out';
          final x = box.localToGlobal(box.size.center(Offset.zero)).dx;
          if (x >= index.left && x <= index.right) return 'index';
          for (var i = 0; i < cols.length; i++) {
            if (x >= cols[i].left && x <= cols[i].right) return 'col$i';
          }
          return 'out';
        }

        tester
            .widget<EditableText>(
              find.descendant(
                of: indexField(),
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .requestFocus();
        await tester.pump();
        final seen = <String>[zone()];
        for (var i = 0; i < 160; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          final z = zone();
          if (z == 'out') break;
          if (z != seen.last) seen.add(z);
        }
        expect(seen.take(4), <String>['index', 'col0', 'col1', 'col2']);
        expect(seen, isNot(contains('out')));
        await tester.pump(const Duration(seconds: 10));
      });
    });

    // The shell has its own Back button; only the pane's pages count.
    final backArrow = find.descendant(
      of: find.byType(SettingsPaneScope),
      matching: find.byTooltip('Back'),
    );

    testWidgets('first-level pages leave out the back arrow in the pane', (
      tester,
    ) async {
      await pumpSettings(tester, const Size(1280, 800));
      for (final title in <String>[
        en.settingsSyncTitle,
        en.settingsServerTitle,
        en.settingsPlaybackTitle,
        en.aboutTitle,
        en.settingsInterfaceTitle,
        en.settingsAppearanceTitle,
      ]) {
        await tapRow(tester, title);
        expect(backArrow, findsNothing, reason: title);
      }
      // A second-level page keeps its arrow.
      await tester.tap(find.text(en.appearanceShapeTitle));
      await tester.pumpAndSettle();
      expect(backArrow, findsOneWidget);
    });

    testWidgets('the Equalizer keeps its back arrow in the pane', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1280, 800),
        extra: <Override>[
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(FakeEqController.new),
        ],
        location: SettingsPage.equalizer.location,
        textScale: ahemEqScale,
      );
      expect(find.byType(EqualizerScreen), findsOneWidget);
      expect(backArrow, findsOneWidget);
    });

    testWidgets('a single-column page is 720 wide, left-aligned in the pane', (
      tester,
    ) async {
      // Desktop splits into two columns once the pane fits two 560 columns
      // (about 1750 wide); at 1600 it is still one column.
      await pumpSettings(
        tester,
        const Size(1600, 1000),
        location: SettingsPage.desktop.location,
      );
      final list = tester.getRect(
        find
            .descendant(
              of: find.byType(DesktopSettingsScreen),
              matching: find.byType(ListView),
            )
            .first,
      );
      expect(list.width, 720);
      expect(
        list.left,
        fieldRect(tester).right + kSettingsPaneInset,
        reason: 'starts at the navigator edge, 24 from the panel',
      );
    });

    group('Appearance > Shape preview', () {
      Finder column() => find.byKey(const ValueKey('sectionPreviewFrame'));

      testWidgets('is a 360 column beside the options at 1920', (tester) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: AppearancePage.shape.location,
        );
        expect(find.byType(SliverPersistentHeader), findsNothing);
        final frame = tester.getRect(column());
        final scroll = tester.getRect(find.byType(SectionPreviewScrollView));
        expect(frame.width, kSettingsPreviewColumnMax);
        expect(
          frame.top,
          tester.getTopLeft(find.text(en.appearanceCornerStyleLabel).first).dy,
          reason: 'top of the first option row, not of the scroll view',
        );
        expect(frame.top, scroll.top + kSectionPreviewColumnTop);
        final options = tester.getRect(find.byType(CustomScrollView));
        expect(options.width, kSettingsPageMeasure);
        // The options keep a gutter inside their box: the visible edge is the
        // rightmost control inside it.
        final controls = find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byWidgetPredicate((w) => w is RenderObjectWidget),
        );
        var visibleRight = options.left;
        for (final element in controls.evaluate()) {
          final box = element.renderObject;
          if (box is! RenderBox || !box.hasSize || box.size.isEmpty) continue;
          final right = box.localToGlobal(Offset.zero).dx + box.size.width;
          if (right < options.right) {
            visibleRight = math.max(visibleRight, right);
          }
        }
        // LTR only: visibleRight is the options' rightmost control edge.
        expect(visibleRight, greaterThan(options.right - NavisSpace.md - 1));
        expect(
          frame.left - visibleRight,
          kSettingsPaneGap,
          reason: 'the visible gap between options and preview is 32',
        );
        expect(frame.right, lessThan(scroll.right), reason: 'slack on the end');
      });

      testWidgets('column follows the scroll, headings counted from 0', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1920, 520),
          location: AppearancePage.shape.location,
        );
        Finder label(String section) => find.descendant(
          of: column(),
          matching: find.text(en.appearancePreviewLabel(section)),
        );
        expect(label(en.appearanceCornerStyleLabel), findsOneWidget);
        final position = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(SectionPreviewScrollView),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        expect(position.maxScrollExtent, greaterThan(0));
        position.jumpTo(position.maxScrollExtent);
        // The flat surfaces stage animates forever: no pumpAndSettle.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(label(en.appearanceCornerStyleLabel), findsNothing);
        expect(find.textContaining('Preview ·'), findsWidgets);
      });

      // The frame's labels at the scroll position (the frame is the column
      // or the pinned band): one, or two while a section pushes the next in.
      List<String> shownSections() {
        final sections = <String>[
          en.appearanceCornerStyleLabel,
          en.appearanceNpArtShapeLabel,
          en.appearanceCoverArtShapeSubLabel,
          en.appearanceArtistCardShapeLabel,
          en.appearanceFlatSurfacesLabel,
        ];
        return <String>[
          for (final section in sections)
            if (find
                .text(en.appearancePreviewLabel(section))
                .evaluate()
                .isNotEmpty)
              section,
        ];
      }

      ScrollPosition optionsScroll(WidgetTester tester) => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(SectionPreviewScrollView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;

      // The flat surfaces stage animates forever: no pumpAndSettle.
      Future<void> jumpTo(WidgetTester tester, double offset) async {
        optionsScroll(tester).jumpTo(offset);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      // The stage must not show over the title bar above the band.
      testWidgets('the band clips its stage to the band rect at 960', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(960, 800),
          location: AppearancePage.shape.location,
        );
        final band = tester.getRect(
          find
              .descendant(
                of: find.byType(SliverPersistentHeader),
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        final clip = find.ancestor(
          of: find.byType(ShapesPreviewStage),
          matching: find.byType(ClipRRect),
        );
        expect(clip, findsOneWidget);
        expect(tester.getRect(clip), band);
      });

      // Heading k's offset from layout. Mid-scroll, so every section is built.
      Future<List<double>> headingOffsets(WidgetTester tester) async {
        final max = optionsScroll(tester).maxScrollExtent;
        // Slivers are lazy: the first ones are built at 0, the last at max.
        final tops = List<double>.filled(5, double.nan);
        for (final at in <double>[0, max]) {
          await jumpTo(tester, at);
          final built = find
              .descendant(
                of: find.byType(SectionPreviewScrollView),
                matching: find.byType(SliverToBoxAdapter),
              )
              .evaluate()
              .map(
                (e) => tester
                    .getTopLeft(
                      find
                          .descendant(
                            of: find.byWidget(e.widget),
                            matching: find.byType(Column),
                          )
                          .first,
                    )
                    .dy,
              )
              .toList();
          final first = at == 0 ? 0 : 5 - built.length;
          for (var i = 0; i < built.length; i++) {
            tops[first + i] = built[i] + at;
          }
        }
        await jumpTo(tester, 0);
        expect(tops.any((t) => t.isNaN), isFalse);
        return <double>[for (final t in tops) t - tops.first];
      }

      testWidgets('1280x800 is the band; the end shows Flat Surfaces', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1280, 800),
          location: AppearancePage.shape.location,
        );
        expect(column(), findsNothing);
        expect(find.byType(SliverPersistentHeader), findsOneWidget);
        final max = optionsScroll(tester).maxScrollExtent;
        expect(max, greaterThan(0));
        final headings = await headingOffsets(tester);
        final sections = <String>[
          en.appearanceCornerStyleLabel,
          en.appearanceNpArtShapeLabel,
          en.appearanceCoverArtShapeSubLabel,
          en.appearanceArtistCardShapeLabel,
          en.appearanceFlatSurfacesLabel,
        ];
        // Each heading on the band line shows its section, down to the end.
        for (var i = 0; i < 4; i++) {
          if (headings[i] >= max - 1) break;
          await jumpTo(tester, headings[i]);
          expect(shownSections(), <String>[sections[i]], reason: 'heading $i');
        }
        await jumpTo(tester, max);
        expect(shownSections(), <String>[en.appearanceFlatSurfacesLabel]);
        expect(find.byType(FlatPreviewStage), findsOneWidget);
        expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 4);
      });

      testWidgets('1280x800 tabs: tapping one jumps to its section', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1280, 800),
          location: AppearancePage.shape.location,
        );
        final tabs = find.byType(TabBar);
        expect(tabs, findsOneWidget);
        expect(tester.getRect(tabs).height, greaterThanOrEqualTo(48));
        final max = optionsScroll(tester).maxScrollExtent;
        expect(max, greaterThan(0));
        final headings = await headingOffsets(tester);
        // The test font is wide: the strip scrolls to the tab first.
        final artist = find.descendant(
          of: tabs,
          matching: find.text(en.appearanceArtistCardShapeLabel),
        );
        await tester.scrollUntilVisible(
          artist,
          100,
          scrollable: find
              .descendant(of: tabs, matching: find.byType(Scrollable))
              .first,
        );
        await tester.tap(artist);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          optionsScroll(tester).pixels,
          closeTo(headings[3] < max ? headings[3] : max, 0.5),
        );
        expect(tester.widget<TabBar>(tabs).controller!.index, 3);
        expect(shownSections(), <String>[en.appearanceArtistCardShapeLabel]);
      });

      testWidgets('1920x1080: the frame has the section list under it', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: AppearancePage.shape.location,
        );
        expect(find.byType(TabBar), findsNothing);
        final frame = tester.getRect(column());
        expect(frame.height, kSettingsPreviewColumnHeight);
        Finder row(int i) => find.byKey(ValueKey<String>('sectionIndicator$i'));
        for (var i = 0; i < 5; i++) {
          final r = tester.getRect(row(i));
          expect(r.width, frame.width);
          expect(r.height, 32);
          expect(
            r.top,
            i == 0
                ? frame.bottom + 16
                : closeTo(tester.getRect(row(i - 1)).bottom, 0.5),
          );
        }
        expect(optionsScroll(tester).maxScrollExtent, 0);
        await tester.tap(row(4));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(shownSections(), <String>[en.appearanceFlatSurfacesLabel]);
        expect(optionsScroll(tester).pixels, 0);
      });

      testWidgets('1920x1080: a touch in a page that does not scroll holds', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: AppearancePage.shape.location,
        );
        expect(optionsScroll(tester).maxScrollExtent, 0);
        expect(shownSections(), <String>[en.appearanceCornerStyleLabel]);
        final gesture = await tester.startGesture(
          tester.getCenter(find.text(en.appearanceFlatSurfacesLabel).first),
        );
        await tester.pump();
        expect(shownSections(), <String>[en.appearanceFlatSurfacesLabel]);
        await gesture.cancel();
      });

      testWidgets('a scroll clears a touch hold; a touch elsewhere does not '
          'steal the stage', (tester) async {
        await pumpSettings(
          tester,
          const Size(1920, 520),
          location: AppearancePage.shape.location,
        );
        expect(optionsScroll(tester).maxScrollExtent, greaterThan(0));
        // Section 1 is not the active one on a scrolling page: no hold.
        var gesture = await tester.startGesture(
          tester.getCenter(find.text(en.appearanceNpArtShapeLabel).first),
        );
        await tester.pump();
        expect(shownSections(), <String>[en.appearanceCornerStyleLabel]);
        await gesture.cancel();
        // The active section's touch holds it through a scroll-less change...
        gesture = await tester.startGesture(
          tester.getCenter(find.text(en.appearanceCornerStyleLabel).first),
        );
        await tester.pump();
        await gesture.cancel();
        expect(shownSections(), <String>[en.appearanceCornerStyleLabel]);
        // ...and any scroll hands the choice back to the scroll rule.
        await jumpTo(tester, optionsScroll(tester).maxScrollExtent);
        expect(shownSections(), <String>[en.appearanceFlatSurfacesLabel]);
      });

      testWidgets('is the pinned band above the options at 960', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(960, 720),
          location: AppearancePage.shape.location,
        );
        expect(column(), findsNothing);
        expect(find.byType(SliverPersistentHeader), findsOneWidget);
      });
    });

    testWidgets('a choice popover open on the page closes before the index '
        'changes the page', (tester) async {
      final container = await pumpSettings(
        tester,
        const Size(1280, 800),
        location: SettingsPage.playback.location,
      );
      await tester.tap(find.byKey(const ValueKey('playbackSettingsQueueEnd')));
      await tester.pumpAndSettle();
      expect(find.byType(RadioListTile<bool>), findsWidgets);
      // The popover's barrier takes the first tap and closes it.
      await tapRow(tester, en.settingsSyncTitle);
      expect(find.byType(RadioListTile<bool>), findsNothing);
      await tapRow(tester, en.settingsSyncTitle);
      expect(location(container), SettingsPage.sync.location);
    });

    testWidgets('a choice popover opened from a page lands inside the pane', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1280, 800),
        location: SettingsPage.playback.location,
      );
      await tester.tap(find.byKey(const ValueKey('playbackSettingsQueueEnd')));
      await tester.pumpAndSettle();
      final pane = tester.getRect(find.byType(PlaybackSettingsScreen));
      final item = tester.getRect(find.byType(RadioListTile<bool>).last);
      expect(pane.contains(item.topLeft), isTrue);
      expect(pane.contains(item.bottomRight), isTrue);
    });

    testWidgets('leaving the Equalizer through the index persists its edits', (
      tester,
    ) async {
      final eq = FakeEqController();
      final container = await pumpSettings(
        tester,
        const Size(1280, 800),
        extra: <Override>[
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(() => eq),
        ],
        location: SettingsPage.equalizer.location,
        textScale: ahemEqScale,
      );
      expect(find.byType(EqualizerScreen), findsOneWidget);
      eq.calls.clear();
      await tapRow(tester, en.settingsSyncTitle);
      expect(eq.calls, contains('flush'));
      expect(location(container), SettingsPage.sync.location);
      expect(find.byType(EqualizerScreen), findsNothing);
    });

    testWidgets('cast device settings open in the pane and from another tab', (
      tester,
    ) async {
      final container = await pumpSettings(
        tester,
        const Size(1280, 800),
        extra: <Override>[castingEnabledProvider.overrideWithValue(true)],
      );
      final router = container.read(appRouterProvider);
      // From inside Settings: in the pane, the Playback row stays selected.
      unawaited(router.push<void>(AppRoutes.castDeviceSettings('dev-1')));
      await tester.pumpAndSettle();
      expect(find.byType(CastDeviceSettingsScreen), findsOneWidget);
      expectSelected(en.settingsPlaybackTitle);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(CastDeviceSettingsScreen), findsNothing);

      // From another tab, with Settings already mounted: a full-width page
      // over that tab (a second pane navigator would duplicate its key), and
      // Back returns to the tab.
      router.go(AppRoutes.home);
      await tester.pumpAndSettle();
      unawaited(router.push<void>(AppRoutes.castDeviceSettings('dev-1')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(CastDeviceSettingsScreen), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      expect(location(container), AppRoutes.home);
      expect(find.byType(CastDeviceSettingsScreen), findsNothing);
    });

    testWidgets('a result on the Playback page that is open adds no copy', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1280, 800),
        location: SettingsPage.playback.location,
      );
      expect(playbacks(), findsOneWidget);
      await tester.enterText(indexField(), 'replay');
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: indexList(),
              matching: find.textContaining('ReplayGain'),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(playbacks(), findsOneWidget);
      expectRevealedInPane(tester, SettingsSearchItem.replayGain);
    });

    testWidgets('tapping the selected row does not navigate', (tester) async {
      final container = await pumpSettings(tester, const Size(1280, 800));
      final router = container.read(appRouterProvider);
      expect(location(container), AppRoutes.settings);
      await tapRow(tester, en.settingsPlaybackTitle);
      expect(location(container), AppRoutes.settings);
      expect(router.canPop(), isFalse);

      await tapRow(tester, en.settingsSyncTitle);
      final stack = router.routerDelegate.currentConfiguration.matches.length;
      await tapRow(tester, en.settingsSyncTitle);
      expect(router.routerDelegate.currentConfiguration.matches.length, stack);
      expect(location(container), SettingsPage.sync.location);
    });

    testWidgets('the index is not built until Settings is opened', (
      tester,
    ) async {
      final container = await pumpSettings(
        tester,
        const Size(1280, 800),
        location: AppRoutes.home,
      );
      expect(find.byType(SettingsPaneScope, skipOffstage: false), findsNothing);
      expect(find.byType(ListFilterField, skipOffstage: false), findsNothing);
      container.read(appRouterProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
      expect(indexField(), findsOneWidget);
    });

    group('Appearance > Shape across the band and column modes', () {
      Future<void> resize(WidgetTester tester, Size size) async {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size');
        expect(find.byType(SectionPreviewScrollView), findsOneWidget);
      }

      testWidgets('1920 -> 1063 -> 1920 keeps one scroll view', (tester) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: AppearancePage.shape.location,
        );
        await resize(tester, const Size(1063, 800));
        await resize(tester, const Size(1920, 1080));
      });

      // 960 -> 1920 would also widen the sidebar from its icon rail, whose
      // header overflows mid-animation (not Settings): start with the full one.
      testWidgets('1100 -> 1920 keeps one scroll view', (tester) async {
        await pumpSettings(
          tester,
          const Size(1100, 720),
          location: AppearancePage.shape.location,
        );
        await resize(tester, const Size(1920, 1080));
      });
    });

    group('text at 2.0 in every Settings page', () {
      for (final (size, desktop) in <(Size, bool)>[
        (const Size(950, 800), true),
        (const Size(1100, 800), true),
        (const Size(1280, 800), true),
        (const Size(2560, 1440), true),
        (const Size(744, 1133), false),
        (const Size(834, 1194), false),
      ]) {
        testWidgets('has no overflow at $size', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final container = await pumpSettings(
            tester,
            size,
            desktop: desktop,
            extra: <Override>[
              eqCapabilitiesProvider.overrideWithValue(
                EqCapabilities.available,
              ),
              equalizerProvider.overrideWith(FakeEqController.new),
              castingEnabledProvider.overrideWithValue(true),
            ],
          );
          // The text of a layout error names the widget that overflowed.
          String? thrown() => switch (tester.takeException()) {
            null => null,
            final FlutterError e => e.toStringDeep(),
            final e => '$e',
          };
          expect(thrown(), isNull, reason: 'root');
          final router = container.read(appRouterProvider);
          for (final location in <String>[
            for (final page in SettingsPage.values) page.location,
            for (final page in AppearancePage.values) page.location,
          ]) {
            router.go(location);
            await tester.pumpAndSettle();
            expect(thrown(), isNull, reason: location);
          }
          // Some pages hold a short timer (probes, reveal tint).
          await tester.pump(const Duration(seconds: 10));
        });
      }
    });

    for (final size in const <Size>[Size(1280, 800), Size(1920, 1080)]) {
      testWidgets('the Equalizer view opens Choose a Preset at $size', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          size,
          extra: <Override>[
            eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
            equalizerProvider.overrideWith(FakeEqController.new),
          ],
          location: SettingsPage.equalizer.location,
          textScale: size.width < 1500 ? ahemEqScale : 1,
        );
        // The library lives in the Choose a Preset sheet.
        expect(find.byType(EqPresetLibrary), findsNothing);
        await tester.tap(find.byKey(const ValueKey('eq-preset-picker')));
        await tester.pumpAndSettle();
        expect(find.byType(EqPresetLibrary), findsOneWidget);
        // The popover has no visible title: the field above it says "Preset".
        expect(find.text(en.eqChoosePreset), findsNothing);
      });
    }
    testWidgets('a notice shown from the preset sheet library is visible', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1920, 1080),
        extra: <Override>[
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(FakeEqController.new),
        ],
        location: SettingsPage.equalizer.location,
      );
      await tester.tap(find.byKey(const ValueKey('eq-preset-picker')));
      await tester.pumpAndSettle();
      showAppNotice(
        tester.element(find.byType(EqPresetLibrary)),
        message: 'Import failed',
        level: AppNoticeLevel.error,
      );
      await tester.pump();
      expect(find.text('Import failed'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });
    testWidgets(
      'Escape on the inline EQ editor does nothing and keeps the draft',
      (tester) async {
        final container = await pumpSettings(
          tester,
          const Size(1280, 800),
          extra: <Override>[
            eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          ],
          location: SettingsPage.equalizer.location,
        );
        final eq = container.read(equalizerProvider.notifier);
        await container.read(equalizerProvider.future);
        await eq.discardChanges();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('eq-edit')));
        await tester.pumpAndSettle();
        expect(find.byType(EqEditorScreen), findsOneWidget);
        final config = container
            .read(equalizerProvider)
            .requireValue
            .configuration;
        final filters = [...config.filters];
        filters[0] = filters[0].copyWith(gainDb: 6);
        await eq.setConfiguration(config.copyWith(filters: filters));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        // Desktop edits inside the page: no dialog, no route to pop.
        expect(find.text(en.eqDiscardSessionTitle), findsNothing);
        expect(find.byType(EqEditorScreen), findsOneWidget);
        expect(
          container
              .read(equalizerProvider)
              .requireValue
              .hasDraft(
                container.read(equalizerProvider).requireValue.workspaceId,
              ),
          isTrue,
        );
      },
    );
  });

  group('shell Reduce Motion (S1a)', () {
    const idlePlayback = PlaybackSnapshot(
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
    const ms140 = Duration(milliseconds: 140);

    Future<ProviderContainer> pumpShell(
      WidgetTester tester,
      Size size, {
      required bool reduce,
      ValueNotifier<PlaybackSnapshot>? playing,
      bool desktop = false,
      List<Override> extra = const <Override>[],
      bool hasSettings = false,
    }) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduce);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      setAdaptiveTestViewport(tester, size);
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            playing: playing,
            desktopRuntime: desktop,
          ),
          // Two objects: the default Floating + Capsule pair merges (#1325),
          // whose player row rises behind the nav row instead of fading.
          if (!hasSettings && !desktop)
            appSettingsProvider.overrideWithValue(
              AsyncData(
                const AppSettingsModel.defaults().copyWith(
                  navBarStyle: 'docked',
                ),
              ),
            ),
          ...extra,
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    Future<void> startPlayback(
      WidgetTester tester,
      ValueNotifier<PlaybackSnapshot> playing,
    ) async {
      playing.value = snActivePlayback;
      await tester.pump();
      await tester.pump();
    }

    const arrivalParts = <String>['cover', 'title', 'play', 'end'];
    Finder rise(String part) =>
        find.byKey(ValueKey<String>('miniArrivalRise-$part'));
    double riseOpacity(WidgetTester tester, String part) =>
        tester.widget<Opacity>(rise(part).first).opacity;
    double riseDy(WidgetTester tester, String part) => tester
        .widget<Transform>(
          find
              .descendant(
                of: rise(part).first,
                matching: find.byType(Transform),
              )
              .first,
        )
        .transform
        .getTranslation()
        .y;
    double hostOpacity(WidgetTester tester, Finder host) => tester
        .widget<FadeTransition>(
          find
              .descendant(of: host, matching: find.byType(FadeTransition))
              .first,
        )
        .opacity
        .value;
    double hostDy(WidgetTester tester, Finder host) => tester
        .widget<Transform>(
          find.descendant(of: host, matching: find.byType(Transform)).first,
        )
        .transform
        .getTranslation()
        .y;

    double slideDy(WidgetTester tester, Finder host) => tester
        .widget<SlideTransition>(
          find
              .descendant(of: host, matching: find.byType(SlideTransition))
              .first,
        )
        .position
        .value
        .dy;

    for (final reduce in [true, false]) {
      final tag = reduce ? 'reduced' : 'normal';

      testWidgets('rail Now Playing slide and strip fade ($tag)', (
        tester,
      ) async {
        final container = await pumpShell(
          tester,
          const Size(1032, 1376),
          reduce: reduce,
        );
        final slide = find.byKey(const ValueKey('railNowPlayingSlide'));
        final fade = find.byKey(const ValueKey('railBottomMiniPlayerFade'));
        expect(slideDy(tester, slide), 1);
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pump();
        if (reduce) {
          expect(slideDy(tester, slide), 0);
          final fadeWidget = tester.widget<AnimatedOpacity>(fade);
          expect(fadeWidget.duration, Duration.zero);
          expect(fadeWidget.opacity, 0);
          expect(
            tester
                .widget<FadeTransition>(
                  find
                      .descendant(
                        of: fade,
                        matching: find.byType(FadeTransition),
                      )
                      .first,
                )
                .opacity
                .value,
            0,
          );
        } else {
          await tester.pump(ms140);
          expect(slideDy(tester, slide), inExclusiveRange(0, 1));
        }
        await tester.pumpAndSettle();
      });

      testWidgets('compact-wide content inset ($tag)', (tester) async {
        final container = await pumpShell(
          tester,
          const Size(844, 390),
          reduce: reduce,
        );
        final inset = find.byKey(const ValueKey('compactWideContentInset'));
        double bottom() => tester
            .widget<Positioned>(
              find
                  .descendant(of: inset, matching: find.byType(Positioned))
                  .first,
            )
            .bottom!;
        final resting = bottom();
        expect(resting, greaterThan(0));
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pump();
        if (reduce) {
          expect(bottom(), 0);
        } else {
          await tester.pump(ms140);
          expect(bottom(), inExclusiveRange(0, resting));
        }
        await tester.pumpAndSettle();
      });

      testWidgets('bottom-nav reserve and player arrival ($tag)', (
        tester,
      ) async {
        final playing = ValueNotifier<PlaybackSnapshot>(idlePlayback);
        await pumpShell(
          tester,
          const Size(390, 844),
          reduce: reduce,
          playing: playing,
        );
        final reserve = find.byKey(const ValueKey('bottomNavPlayerReserve'));
        final host = find.byKey(const ValueKey('playerExitIgnorePointer'));
        expect(tester.getSize(reserve).height, 0);
        expect(snPageInset(tester), snDockedSlot);
        expect(host, findsNothing);

        await startPlayback(tester, playing);
        await tester.pump(Duration(milliseconds: reduce ? 30 : 60));
        // Floating default: the page reads the slot as padding at once; the
        // reserve (Docked only) stays 0.
        expect(snPageInset(tester), greaterThan(0));
        expect(tester.getSize(reserve).height, 0);
        if (reduce) {
          // 30 ms of 120: a crossfade, nothing travels, nothing staggers.
          expect(hostOpacity(tester, host), inExclusiveRange(0, 1));
          expect(hostDy(tester, host), 0);
          for (final part in arrivalParts) {
            expect(riseOpacity(tester, part), 1, reason: part);
            expect(riseDy(tester, part), 0, reason: part);
          }
          await tester.pump(const Duration(milliseconds: 90));
        } else {
          expect(hostDy(tester, host), inExclusiveRange(0, 16));
          expect(hostOpacity(tester, host), inExclusiveRange(0, 1));
          // Cover 30-150 ms is under way; the heart (120-240 ms) is not.
          expect(riseOpacity(tester, 'cover'), inExclusiveRange(0, 1));
          expect(riseOpacity(tester, 'end'), 0);
          await tester.pump(const Duration(milliseconds: 180));
        }
        expect(hostDy(tester, host), 0);
        expect(hostOpacity(tester, host), 1);
        for (final part in arrivalParts) {
          expect(riseOpacity(tester, part), 1, reason: part);
          expect(riseDy(tester, part), 0, reason: part);
        }
        await tester.pumpAndSettle();
        expect(snPageInset(tester), greaterThan(0));

        playing.value = idlePlayback;
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        // The exit fades (and drops 16 px unless reduced) before it leaves.
        expect(host, findsOneWidget);
        expect(tester.widget<IgnorePointer>(host).ignoring, isTrue);
        expect(hostOpacity(tester, host), inExclusiveRange(0, 1));
        expect(hostDy(tester, host), reduce ? 0 : inExclusiveRange(0, 16));
        await tester.pump(const Duration(milliseconds: 200));
        expect(host, findsNothing);
        await tester.pumpAndSettle();
        expect(tester.getSize(reserve).height, 0);
        expect(snPageInset(tester), snDockedSlot);
      });

      testWidgets(
        'arrival: playback restored at launch starts at rest ($tag)',
        (tester) async {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              FakeAccessibilityFeatures(disableAnimations: reduce);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
          setAdaptiveTestViewport(tester, const Size(390, 844));
          final container = snCreateContainerWithDatabase(
            overrides: snAuthenticatedShellOverrides(
              playback: snActivePlayback,
            ),
          );
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: testNavisApp,
            ),
          );
          final host = find.byKey(const ValueKey('playerExitIgnorePointer'));
          for (var i = 0; i < 30 && host.evaluate().isEmpty; i++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(host, findsOneWidget);
          expect(hostOpacity(tester, host), 1);
          expect(hostDy(tester, host), 0);
          expect(riseOpacity(tester, 'end'), 1);
          await tester.pumpAndSettle();
        },
      );

      testWidgets('arrival: a style change while playing does not replay it '
          '($tag)', (tester) async {
        final styles = StreamController<AppSettingsModel>();
        addTearDown(styles.close);
        final base = const AppSettingsModel.defaults().copyWith(
          navBarStyle: 'docked',
        );
        styles.add(base.copyWith(miniPlayerStyle: 'floating'));
        await pumpShell(
          tester,
          const Size(390, 844),
          reduce: reduce,
          extra: <Override>[
            appSettingsProvider.overrideWith((ref) => styles.stream),
          ],
          hasSettings: true,
          playing: ValueNotifier<PlaybackSnapshot>(snActivePlayback),
        );
        final host = find.byKey(const ValueKey('playerExitIgnorePointer'));
        expect(host, findsOneWidget);
        styles.add(base.copyWith(miniPlayerStyle: 'docked'));
        await tester.pump();
        await tester.pump();
        expect(hostOpacity(tester, host), 1);
        expect(riseOpacity(tester, 'cover'), 1);
        expect(riseOpacity(tester, 'end'), 1);
      });

      testWidgets('arrival: cover and Now Playing are never remounted '
          '($tag)', (tester) async {
        final playing = ValueNotifier<PlaybackSnapshot>(idlePlayback);
        await pumpShell(
          tester,
          const Size(390, 844),
          reduce: reduce,
          playing: playing,
        );
        await startPlayback(tester, playing);
        await tester.pump(const Duration(milliseconds: 20));
        Finder coverArt() => find
            .descendant(
              of: rise('cover').first,
              matching: find.byType(ClipRRect),
            )
            .first;
        final cover = tester.element(coverArt());
        final nowPlaying = tester.element(
          find.byType(NowPlayingScreen, skipOffstage: false),
        );
        await tester.pump(const Duration(milliseconds: 240));
        expect(tester.element(coverArt()), same(cover));
        expect(
          tester.element(find.byType(NowPlayingScreen, skipOffstage: false)),
          same(nowPlaying),
        );
        // Toggling Reduce Motion mid-stream keeps both mounted too.
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: !reduce);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        expect(tester.element(coverArt()), same(cover));
        expect(
          tester.element(find.byType(NowPlayingScreen, skipOffstage: false)),
          same(nowPlaying),
        );
      });

      group('mini heart bounce ($tag)', () {
        final bounce = find.byKey(const ValueKey('miniHeartBounce'));
        Future<ValueNotifier<PlaybackSnapshot>> pumpPlaying(
          WidgetTester tester,
        ) async {
          final playing = ValueNotifier<PlaybackSnapshot>(snActivePlayback);
          await pumpShell(
            tester,
            const Size(390, 844),
            reduce: reduce,
            playing: playing,
          );
          return playing;
        }

        testWidgets('a like flip bounces the heart', (tester) async {
          final playing = await pumpPlaying(tester);
          expect(
            tester.widget<ScaleTransition>(bounce).scale.value,
            1,
            reason: 'at rest',
          );
          playing.value = snActivePlayback.copyWith(isCurrentSongLiked: true);
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            tester.widget<ScaleTransition>(bounce).scale.value,
            reduce ? 1 : greaterThan(1),
          );
          await tester.pumpAndSettle();
          expect(tester.widget<ScaleTransition>(bounce).scale.value, 1);
        });

        testWidgets('skipping to an already liked song does not bounce', (
          tester,
        ) async {
          final playing = await pumpPlaying(tester);
          playing.value = snActivePlayback.copyWith(
            currentSongId: 'song-2',
            currentIndex: 1,
            isCurrentSongLiked: true,
          );
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.widget<ScaleTransition>(bounce).scale.value, 1);
        });
      });

      testWidgets('NavigationBar indicator duration ($tag)', (tester) async {
        await pumpShell(tester, const Size(390, 844), reduce: reduce);
        expect(
          tester
              .widget<NavigationBar>(find.byType(NavigationBar))
              .animationDuration,
          reduce ? Duration.zero : isNull,
        );
      });

      testWidgets('desktop sidebar autohide opens ($tag)', (tester) async {
        final settings = const AppSettingsModel.defaults().copyWith(
          desktopNavbarAutohide: true,
        );
        await pumpShell(
          tester,
          const Size(1280, 1000),
          reduce: reduce,
          desktop: true,
          extra: <Override>[
            appSettingsProvider.overrideWithValue(AsyncData(settings)),
          ],
        );
        final rail = find.byKey(const ValueKey('desktopAutohideRail'));
        expect(tester.getSize(rail).width, 72);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: const Offset(900, 300));
        await mouse.moveTo(const Offset(30, 300));
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump();
        final afterOpen = tester.getSize(rail).width;
        if (reduce) {
          await tester.pumpAndSettle();
          expect(afterOpen, tester.getSize(rail).width);
          expect(afterOpen, greaterThan(72));
        } else {
          await tester.pump(const Duration(milliseconds: 60));
          final mid = tester.getSize(rail).width;
          await tester.pumpAndSettle();
          expect(mid, inExclusiveRange(72, tester.getSize(rail).width));
        }
      });

      testWidgets('desktop sidebar style switch ($tag)', (tester) async {
        final styles = StreamController<AppSettingsModel>();
        addTearDown(styles.close);
        const base = AppSettingsModel.defaults();
        styles.add(base.copyWith(desktopNavbarStyle: 'compact'));
        await pumpShell(
          tester,
          const Size(1280, 1000),
          reduce: reduce,
          desktop: true,
          extra: <Override>[
            appSettingsProvider.overrideWith((ref) => styles.stream),
          ],
        );
        final region = find.byKey(const ValueKey('desktopSidebarRegion'));
        final before = tester.getSize(region).width;
        expect(before, 240);
        // Default and the retired Large style are the same 240 sidebar.
        styles.add(base.copyWith(desktopNavbarStyle: 'comfortable'));
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle();
        expect(tester.getSize(region).width, 240);
        styles.add(base.copyWith(desktopNavbarStyle: 'icons'));
        await tester.pump();
        await tester.pump();
        final afterSwitch = tester.getSize(region).width;
        if (reduce) {
          await tester.pumpAndSettle();
          expect(afterSwitch, tester.getSize(region).width);
          expect(afterSwitch, 72);
        } else {
          await tester.pump(const Duration(milliseconds: 100));
          final mid = tester.getSize(region).width;
          await tester.pumpAndSettle();
          expect(mid, inExclusiveRange(72, before));
          expect(tester.getSize(region).width, 72);
        }
      });
    }
  });

  group('Ctrl+F in Settings', () {
    Future<ProviderContainer> pumpDesktop(
      WidgetTester tester,
      Size size,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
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
      return container;
    }

    Future<void> ctrlF(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    final quickSearch = find.byKey(const ValueKey('desktopQuickSearchField'));
    // The Settings search field, in the list or in the two-pane index.
    final settingsField = find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is ListFilterField && w.hint == 'Search settings',
        skipOffstage: false,
      ),
      matching: find.byType(EditableText, skipOffstage: false),
      skipOffstage: false,
    );
    bool fieldFocused(WidgetTester tester) =>
        tester.widget<EditableText>(settingsField).focusNode.hasFocus;

    for (final (label, size) in <(String, Size)>[
      ('two-pane', const Size(1280, 800)),
      ('single-pane', const Size(900, 800)),
    ]) {
      testWidgets('focuses the Settings search field, $label', (tester) async {
        final container = await pumpDesktop(tester, size);
        container.read(appRouterProvider).go(AppRoutes.settings);
        await tester.pumpAndSettle();
        expect(settingsField, findsOneWidget);
        expect(fieldFocused(tester), isFalse);

        await ctrlF(tester);

        expect(fieldFocused(tester), isTrue);
        expect(quickSearch, findsNothing);
      });
    }

    testWidgets('still opens quick search outside Settings', (tester) async {
      final container = await pumpDesktop(tester, const Size(1280, 800));
      container.read(appRouterProvider).go(AppRoutes.library);
      await tester.pumpAndSettle();

      await ctrlF(tester);

      expect(quickSearch, findsOneWidget);
    });

    for (final cover in <String>['Now Playing', 'quick search']) {
      testWidgets('leaves the field alone under $cover', (tester) async {
        final container = await pumpDesktop(tester, const Size(1280, 800));
        container.read(appRouterProvider).go(AppRoutes.library);
        await tester.pumpAndSettle();
        if (cover == 'quick search') await ctrlF(tester);
        container.read(appRouterProvider).go(AppRoutes.settings);
        await tester.pumpAndSettle();
        if (cover == 'Now Playing') {
          container.read(playerOverlayStackProvider.notifier).expand();
          await tester.pumpAndSettle();
        }

        await ctrlF(tester);

        expect(fieldFocused(tester), isFalse);
        expect(quickSearch, findsOneWidget);
      });
    }

    testWidgets('does nothing under a root route or a dialog', (tester) async {
      final container = await pumpDesktop(tester, const Size(1280, 800));
      container.read(appRouterProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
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
      await ctrlF(tester);
      expect(fieldFocused(tester), isFalse);
      expect(quickSearch, findsNothing);
      navigator.pop();
      await tester.pumpAndSettle();

      showDialog<void>(
        context: tester.element(find.byType(StatefulNavigationShell)),
        builder: (_) => const AlertDialog(content: Text('dialogProbe')),
      );
      await tester.pumpAndSettle();
      await ctrlF(tester);
      expect(fieldFocused(tester), isFalse);
      expect(quickSearch, findsNothing);
    });

    ScrollPosition listPosition(WidgetTester tester) => Scrollable.of(
      tester.element(find.byType(ListFilterField, skipOffstage: false).first),
    ).position;

    for (final size in const <Size>[
      Size(600, 700),
      Size(900, 400),
      Size(900, 500),
      Size(900, 800),
      Size(1280, 500),
      Size(1280, 800),
    ]) {
      testWidgets(
        'brings the scrolled-away field back, ${size.width}x${size.height}',
        (tester) async {
          final container = await pumpDesktop(tester, size);
          container.read(appRouterProvider).go(AppRoutes.settings);
          await tester.pumpAndSettle();
          await tester.enterText(settingsField, 'a');
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();
          final position = listPosition(tester);
          position.jumpTo(position.maxScrollExtent);
          await tester.pumpAndSettle();

          await ctrlF(tester);

          expect(position.pixels, 0);
          expect(fieldFocused(tester), isTrue);
          expect(
            tester.widget<EditableText>(settingsField).controller.text,
            'a',
          );
          expect(quickSearch, findsNothing);
        },
      );
    }

    // No animated scroll in between, during which a tab switch or an overlay
    // could leave a focus request waiting for a covered field.
    testWidgets('focuses a scrolled-away field within one frame', (
      tester,
    ) async {
      final container = await pumpDesktop(tester, const Size(900, 800));
      container.read(appRouterProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
      final position = listPosition(tester);
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump();

      expect(position.pixels, 0);
      expect(fieldFocused(tester), isTrue);
    });

    testWidgets('opens quick search when the queue overlays Settings', (
      tester,
    ) async {
      final container = await pumpDesktop(tester, const Size(900, 800));
      container.read(appRouterProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      await ctrlF(tester);

      expect(quickSearch, findsOneWidget);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(fieldFocused(tester), isFalse);
    });

    testWidgets('focuses the field beside the docked queue panel', (
      tester,
    ) async {
      final container = await pumpDesktop(tester, const Size(1280, 800));
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateDesktopSidePanel(open: true, tab: 'queue');
      container.read(appRouterProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('sidePanel')), findsOneWidget);

      await ctrlF(tester);

      expect(fieldFocused(tester), isTrue);
      expect(quickSearch, findsNothing);
    });
  });
}
