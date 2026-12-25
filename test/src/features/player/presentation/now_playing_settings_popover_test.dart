import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/fake_eq_controller.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

// N6 P1: the Now Playing Settings sheet opens as an anchored popover on wide
// touch (480) and desktop (320), and stays a bottom sheet on phones. The Esc
// priority through the real AppShell is covered by
// `app_shell_navigation_*_test.dart` (d)/(d2), which open this same popover.

const _playback = PlaybackSnapshot(
  queueSongIds: <String>['song-1'],
  currentSongId: 'song-1',
  currentIndex: 0,
  playing: true,
  processingState: AudioProcessingState.ready,
  position: Duration(seconds: 42),
  duration: Duration(minutes: 3, seconds: 30),
  bufferedPosition: Duration(minutes: 1),
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.none,
);
const _item = MediaItem(
  id: 'song-1',
  title: 'Midnight Drive',
  artist: 'The Night Owls',
  album: 'City Lights',
);
const _song = SongsTableData(
  id: 'song-1',
  title: 'Midnight Drive',
  artistName: 'The Night Owls',
  albumName: 'City Lights',
  suffix: 'flac',
  bitRate: 900,
  duration: 210,
  isProvisional: false,
  isExternal: false,
);

Finder _key(String key) => find.byKey(ValueKey<String>(key));
final _popover = _key('desktopAnchoredPopover');
final _list = _key('nowPlayingSettingsSheet');
final _action = _key('nowPlayingSettingsAction');

Future<void> _settle(WidgetTester tester) async {
  // A long title scrolls forever (#569): bounded pumps, no pumpAndSettle.
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<ProviderContainer> _pump(
  WidgetTester tester,
  Size size, {
  bool desktop = false,
  String layout = 'classic',
  TextScaler? textScaler,
  EdgeInsets padding = EdgeInsets.zero,
  bool casting = false,
  bool castVolume = true,
  bool immersive = false,
  ValueListenable<bool>? stageShown,
}) async {
  setAdaptiveTestViewport(tester, size);
  tester.view.padding = FakeViewPadding(
    left: padding.left,
    top: padding.top,
    right: padding.right,
    bottom: padding.bottom,
  );
  tester.view.viewPadding = tester.view.padding;
  addTearDown(tester.view.resetPadding);
  addTearDown(tester.view.resetViewPadding);
  final fake = FakeCastController();
  addTearDown(fake.dispose);
  if (casting) {
    fake.forceSession(
      CastSessionState(
        status: CastStatus.casting,
        device: CastDevice(
          id: 'lr',
          name: 'Living Room',
          kind: CastDeviceKind.upnp,
          lastSeen: DateTime(2026),
        ),
        capabilities: CastCapabilities(seek: true, volume: castVolume),
        volume: 0.4,
        volumeStep: 5,
        streamMode: CastStreamMode.proxy,
        queueOnReceiver: false,
      ),
    );
  }
  final container = createNowPlayingContainer(
    overrides: <Override>[
      currentMediaItemProvider.overrideWithValue(const AsyncData(_item)),
      songByIdProvider.overrideWith(
        (ref, id) => Stream<SongsTableData?>.value(_song),
      ),
      playbackPositionProvider.overrideWith(
        (ref) => Stream<Duration>.value(_playback.position),
      ),
      eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
      equalizerProvider.overrideWith(FakeEqController.new),
      castingEnabledProvider.overrideWithValue(casting),
      castControllerProvider.overrideWithValue(fake),
    ],
  );
  container.read(nowPlayingTestPlaybackProvider.notifier).state = _playback;
  await container
      .read(navisDatabaseProvider)
      .appSettingsDao
      .updateNowPlayingLayout(layout);
  if (immersive) {
    await container
        .read(navisDatabaseProvider)
        .appSettingsDao
        .updateLyricsModeStyle('immersive');
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData(
          platform: desktop ? TargetPlatform.linux : TargetPlatform.android,
        ),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: desktop,
              viewportSize: size,
              safePadding: EdgeInsets.zero,
            ),
            child: child!,
          ),
        ),
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: stageShown ?? ValueNotifier<bool>(true),
            builder: (_, shown, _) => !shown
                ? const SizedBox()
                : desktop
                ? NowPlayingScreen(
                    wideEmbeddedMode: true,
                    desktopStage: true,
                    initialShowLyrics: immersive,
                  )
                : const NowPlayingScreen(),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  return container;
}

Future<void> _openSettings(WidgetTester tester) async {
  await tester.tap(_action);
  await _settle(tester);
}

/// The visible Text lines of the settings list, in order.
List<String> _rowTexts(WidgetTester tester) => <String>[
  for (final t in tester.widgetList<Text>(
    find.descendant(of: _list, matching: find.byType(Text)),
  ))
    if (t.data != null) t.data!,
];

void main() {
  setUp(() {
    debugDesktopRuntimeOverride = false;
    addTearDown(() => debugDesktopRuntimeOverride = null);
  });

  testWidgets('T1b the Rating row is one line: no hint subtitle', (
    tester,
  ) async {
    await _pump(tester, const Size(390, 844));
    await _openSettings(tester);
    final tile = find.ancestor(
      of: find.text('Rating'),
      matching: find.byType(ListTile),
    );
    expect(tile, findsOneWidget);
    expect(find.text('Tap a star to set or clear'), findsNothing);
    expect(tester.getSize(tile).height, lessThanOrEqualTo(56));
  }, skip: !sqliteAvailable);

  testWidgets('T1 phone portrait opens a bottom sheet, no popover', (
    tester,
  ) async {
    await _pump(tester, const Size(390, 844));
    await _openSettings(tester);
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(_list, findsOneWidget);
    expect(_popover, findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('T2 tablet 1024x1366: 480 popover, no sheet, same rows as the '
      'phone sheet', (tester) async {
    await _pump(tester, const Size(390, 844));
    await _openSettings(tester);
    final phone = _rowTexts(tester);

    // A fresh tree: the phone sheet's route must not outlive its screen.
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, const Size(1024, 1366));
    await _openSettings(tester);
    expect(_popover, findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(_list, findsOneWidget);
    expect(tester.getSize(_popover).width, 480);
    final tablet = _rowTexts(tester);
    expect(tablet.length, greaterThan(2));
    expect(phone.take(tablet.length).toList(), tablet);
  }, skip: !sqliteAvailable);

  testWidgets('T2b tablet landscape 1366x1024 also opens the popover', (
    tester,
  ) async {
    await _pump(tester, const Size(1366, 1024));
    await _openSettings(tester);
    expect(_popover, findsOneWidget);
    expect(tester.getSize(_popover).width, 480);
  }, skip: !sqliteAvailable);

  testWidgets('T3 desktop stage: 320 popover; the keyed button stays a '
      'zero-arg closure; tap outside closes; the button closes it without '
      'reopening', (tester) async {
    await _pump(tester, const Size(1280, 800), desktop: true);
    await _openSettings(tester);
    expect(_popover, findsOneWidget);
    expect(tester.getSize(_popover).width, 320);
    expect(_list, findsOneWidget);

    await tester.tapAt(const Offset(20, 20));
    await _settle(tester);
    expect(_popover, findsNothing);

    await _openSettings(tester);
    expect(_popover, findsOneWidget);
    await tester.tap(_action, warnIfMissed: false);
    await _settle(tester);
    expect(_popover, findsNothing);
    expect(find.byType(NowPlayingScreen), findsOneWidget);

    // Diagnostics calls the keyed IconButton's onPressed with no arguments.
    final button = tester.widget<IconButton>(_action);
    button.onPressed!();
    await _settle(tester);
    expect(_popover, findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets('T4 rotate while open closes the popover; the next open '
      're-anchors', (tester) async {
    await _pump(tester, const Size(1024, 1366));
    await _openSettings(tester);
    expect(_popover, findsOneWidget);
    tester.view.physicalSize = const Size(1366, 1024);
    await _settle(tester);
    expect(_popover, findsNothing);
    expect(tester.takeException(), isNull);
    await _openSettings(tester);
    expect(_popover, findsOneWidget);
    expect(
      tester.getRect(_popover).bottom,
      lessThan(tester.getRect(_action).top),
    );
  }, skip: !sqliteAvailable);

  testWidgets('T5 insets: the card stays inside padding + 12', (tester) async {
    const padding = EdgeInsets.fromLTRB(0, 24, 0, 48);
    await _pump(tester, const Size(1024, 1366), padding: padding);
    await _openSettings(tester);
    final card = tester.getRect(_popover);
    expect(card.top, greaterThanOrEqualTo(padding.top + 12));
    expect(card.bottom, lessThanOrEqualTo(1366 - padding.bottom - 12));
  }, skip: !sqliteAvailable);

  for (final (name, size, desktop) in <(String, Size, bool)>[
    ('tablet', const Size(1024, 1366), false),
    ('desktop', const Size(1280, 800), true),
  ]) {
    testWidgets('T6 $name at 2.0 text scale: no overflow, card inside the '
        'window, list scrolls', (tester) async {
      await _pump(
        tester,
        size,
        desktop: desktop,
        textScaler: const TextScaler.linear(2),
      );
      await _openSettings(tester);
      expect(_popover, findsOneWidget);
      final card = tester.getRect(_popover);
      expect(card.top, greaterThanOrEqualTo(12));
      expect(card.bottom, lessThanOrEqualTo(size.height - 12));
      final scrollable = find.descendant(
        of: _list,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable.first).position;
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);
  }

  testWidgets('T7 Speed & Pitch toggle: the popover closes, the quick panel '
      'opens', (tester) async {
    await _pump(tester, const Size(1280, 800), desktop: true, immersive: true);
    await _openSettings(tester);
    expect(_popover, findsOneWidget);
    await tester.tap(_key('nowPlayingQuickToggle-speed'));
    await _settle(tester);
    expect(_key('playbackAdjustmentQuickPanel'), findsOneWidget);
    expect(_list, findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('T8 casting: the speed toggle is disabled inside the popover', (
    tester,
  ) async {
    await _pump(
      tester,
      const Size(1280, 800),
      desktop: true,
      immersive: true,
      casting: true,
    );
    await _openSettings(tester);
    expect(_popover, findsOneWidget);
    await tester.tap(_key('nowPlayingQuickToggle-speed'), warnIfMissed: false);
    await _settle(tester);
    expect(_popover, findsOneWidget, reason: 'a blocked tile does nothing');
    expect(_key('playbackAdjustmentQuickPanel'), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('casting: an unread receiver level shows no percentage', (
    tester,
  ) async {
    await _pump(
      tester,
      const Size(1280, 800),
      desktop: true,
      casting: true,
      castVolume: false,
    );
    await _openSettings(tester);
    expect(_popover, findsOneWidget);
    expect(_key('nowPlayingSheetVolumeReason'), findsOneWidget);
    expect(_rowTexts(tester).where((t) => t.contains('%')), isEmpty);
  }, skip: !sqliteAvailable);

  testWidgets('T9 semantics and focus: the route is named Settings; Esc '
      'returns focus to the Settings button', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, const Size(1280, 800), desktop: true);
    // Keyboard activation: focus the keyed button, press Enter.
    Focus.of(
      tester.element(find.descendant(of: _action, matching: find.byType(Icon))),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _settle(tester);
    expect(_popover, findsOneWidget);
    expect(
      find.descendant(
        of: _popover,
        matching: find.bySemanticsLabel('Settings'),
      ),
      findsWidgets,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);
    expect(_popover, findsNothing);
    final focus = FocusManager.instance.primaryFocus;
    expect(focus, isNotNull);
    expect(
      find.ancestor(
        of: find.byElementPredicate((e) => e == focus!.context),
        matching: _action,
      ),
      findsOneWidget,
    );
    handle.dispose();
  }, skip: !sqliteAvailable);

  testWidgets('T10 Immersive lyrics strip: quick toggles lead the popover', (
    tester,
  ) async {
    await _pump(tester, const Size(1280, 800), desktop: true, immersive: true);
    await _openSettings(tester);
    expect(_popover, findsOneWidget);
    final toggle = tester.getRect(_key('nowPlayingQuickToggle-eq'));
    final firstRow = tester.getRect(
      find.descendant(of: _list, matching: find.byType(ListTile)).first,
    );
    expect(toggle.top, lessThan(firstRow.top));
  }, skip: !sqliteAvailable);

  testWidgets('T11 closing the stage dismisses its open popover; reopening '
      'shows exactly one, no exception', (tester) async {
    final shown = ValueNotifier<bool>(true);
    addTearDown(shown.dispose);
    await _pump(
      tester,
      const Size(1280, 800),
      desktop: true,
      stageShown: shown,
    );
    await _openSettings(tester);
    expect(_popover, findsOneWidget);

    shown.value = false;
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(_popover, findsNothing);

    shown.value = true;
    await _settle(tester);
    expect(_popover, findsNothing);
    await _openSettings(tester);
    expect(_popover, findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);
}
