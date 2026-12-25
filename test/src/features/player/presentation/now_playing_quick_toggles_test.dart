import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_quick_panel.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/instant_mix_notifier.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/desktop_stage_harness.dart';
import '../../../../helpers/fake_playback_handler.dart';
import '../../../../helpers/library_copy_api.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

// The quick toggles (Equalizer, Instant Mix, Repeat, Speed) lead the Now
// Playing settings sheet where the transport has no such buttons: the desktop
// stage's Immersive lyrics strip.

class _SpyInstantMixNotifier extends InstantMixNotifier {
  final activations = <String>[];

  @override
  Future<void> activate(String seedSongId, {bool automatic = false}) async {
    activations.add(seedSongId);
  }
}

/// Records the repeat mode the Repeat tile asks for.
class _RepeatSpyHandler extends InertPlaybackHandler {
  new(this.onSet);

  final void Function(AudioServiceRepeatMode) onSet;

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async =>
      onSet(repeatMode);
}

void main() {
  group('Immersive strip settings quick toggles', () {
    Finder byKey(String key) => find.byKey(ValueKey<String>(key));
    // Bounded pumps: a long title scrolls forever (#569), so no pumpAndSettle.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    final tiles = <String>[
      for (final t in const ['eq', 'mix', 'repeat', 'speed'])
        'nowPlayingQuickToggle-$t',
    ];
    Finder tile(String t) => byKey('nowPlayingQuickToggle-$t');

    Future<ProviderContainer> openSheet(
      WidgetTester tester, {
      List<Override> overrides = const <Override>[],
      bool eqSupported = true,
      bool legacyMix = false,
      PlaybackSnapshot? playback,
    }) async {
      final container = await pumpDesktopStageScreen(
        tester,
        const Size(1040, 800),
        playback: playback ?? stagePlayback,
        eqCapabilities: eqSupported
            ? EqCapabilities.available
            : EqCapabilities.unavailable,
        lyricsStyle: 'immersive',
        overrides: <Override>[
          if (legacyMix)
            preferredMixModeProvider.overrideWithValue(
              PreferredMixMode.legacyInstantMix,
            ),
          ...overrides,
        ],
        screen: const NowPlayingScreen(
          wideEmbeddedMode: true,
          desktopStage: true,
          initialShowLyrics: true,
        ),
      );
      if (legacyMix) {
        await tester.runAsync(
          () => container
              .read(settingsRepositoryProvider)
              .setPreferredMixMode(PreferredMixMode.legacyInstantMix),
        );
      }
      await tester.tap(byKey('nowPlayingSettingsAction'));
      await settle(tester);
      expect(
        byKey('nowPlayingSettingsSheet'),
        findsOneWidget,
        reason: 'sheet open',
      );
      return container;
    }

    testWidgets('(a) four tiles in order replace the Sound section', (
      tester,
    ) async {
      await openSheet(tester);
      final xs = <double>[for (final t in tiles) tester.getCenter(byKey(t)).dx];
      expect(xs, hasLength(4));
      for (var i = 1; i < xs.length; i++) {
        expect(xs[i], greaterThan(xs[i - 1]));
      }
      expect(find.text('Sound'), findsNothing);
      expect(find.byType(EqQuickCard), findsNothing);
      expect(find.text('Rating'), findsOneWidget);
      expect(find.text('Track Info'), findsOneWidget);
      expect(find.textContaining('Go to'), findsWidgets);
    }, skip: !sqliteAvailable);

    testWidgets('(b) Repeat cycles off, all, one in place; the sheet stays '
        'open', (tester) async {
      late ProviderContainer container;
      final modes = <AudioServiceRepeatMode>[];
      final handler = _RepeatSpyHandler((mode) {
        modes.add(mode);
        container.read(nowPlayingTestPlaybackProvider.notifier).state =
            stagePlayback.copyWith(repeatMode: mode);
      });
      container = await openSheet(
        tester,
        overrides: <Override>[audioHandlerProvider.overrideWithValue(handler)],
      );
      expect(
        find.descendant(of: tile('repeat'), matching: find.text('Repeat Off')),
        findsOneWidget,
      );
      await tester.tap(tile('repeat'));
      await settle(tester);
      expect(modes, [AudioServiceRepeatMode.all]);
      expect(
        find.descendant(of: tile('repeat'), matching: find.text('Repeat All')),
        findsOneWidget,
      );
      await tester.tap(tile('repeat'));
      await settle(tester);
      expect(modes.last, AudioServiceRepeatMode.one);
      expect(byKey('nowPlayingSettingsSheet'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(c) Speed closes the sheet, then Speed & Pitch opens', (
      tester,
    ) async {
      await openSheet(
        tester,
        overrides: <Override>[
          audioHandlerProvider.overrideWithValue(InertPlaybackHandler()),
        ],
      );
      await tester.tap(tile('speed'));
      await settle(tester);
      expect(byKey('nowPlayingSettingsSheet'), findsNothing);
      expect(byKey('playbackAdjustmentQuickPanel'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(c) Equalizer closes the sheet, then the EQ panel opens', (
      tester,
    ) async {
      await openSheet(tester);
      await tester.tap(tile('eq'));
      await settle(tester);
      expect(byKey('nowPlayingSettingsSheet'), findsNothing);
      expect(byKey('equalizerQuickPanel'), findsOneWidget);
    }, skip: !sqliteAvailable);

    void expectDisabled(WidgetTester tester, String t) {
      final node = tester.getSemantics(tile(t));
      expect(
        node.getSemanticsData().hint,
        contains('Not available while casting'),
      );
      expect(
        find.descendant(
          of: tile(t),
          matching: find.byTooltip('Not available while casting'),
        ),
        findsWidgets,
      );
    }

    for (final (t, feature, panel) in <(String, CastFeature, String)>[
      ('speed', CastFeature.speed, 'playbackAdjustmentQuickPanel'),
      ('eq', CastFeature.eq, 'equalizerQuickPanel'),
    ]) {
      testWidgets('(d/e) cast blocks $t: disabled, same reason, tap inert', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await openSheet(
          tester,
          overrides: <Override>[
            castFeatureUnavailableProvider(feature).overrideWithValue(true),
            audioHandlerProvider.overrideWithValue(InertPlaybackHandler()),
          ],
        );
        expectDisabled(tester, t);
        await tester.tap(tile(t), warnIfMissed: false);
        await settle(tester);
        expect(byKey('nowPlayingSettingsSheet'), findsOneWidget);
        expect(byKey(panel), findsNothing);
        handle.dispose();
      }, skip: !sqliteAvailable);
    }

    testWidgets('(f) casting, speed allowed and EQ blocked: speed enabled, '
        'EQ disabled', (tester) async {
      final handle = tester.ensureSemantics();
      await openSheet(
        tester,
        overrides: <Override>[
          castActiveProvider.overrideWithValue(true),
          castFeatureUnavailableProvider(CastFeature.speed)
              .overrideWithValue(false),
          castFeatureUnavailableProvider(CastFeature.eq)
              .overrideWithValue(true),
          audioHandlerProvider.overrideWithValue(InertPlaybackHandler()),
        ],
      );
      expectDisabled(tester, 'eq');
      await tester.tap(tile('speed'));
      await settle(tester);
      expect(byKey('playbackAdjustmentQuickPanel'), findsOneWidget);
      handle.dispose();
    }, skip: !sqliteAvailable);

    testWidgets('(f2) EQ unsupported: disabled with the unsupported reason', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await openSheet(tester, eqSupported: false);
      expect(
        tester.getSemantics(tile('eq')).getSemanticsData().hint,
        contains('unavailable'),
      );
      await tester.tap(tile('eq'), warnIfMissed: false);
      await settle(tester);
      expect(byKey('equalizerQuickPanel'), findsNothing);
      handle.dispose();
    }, skip: !sqliteAvailable);

    testWidgets('(f3) the sheet is open on a song and playback turns to '
        'radio: the tiles go, nothing throws', (tester) async {
      final container = await openSheet(tester);
      expect(tile('eq'), findsOneWidget);
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          stagePlayback.copyWith(radioStation: stageRadioStation);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      for (final t in tiles) {
        expect(byKey(t), findsNothing);
      }
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('(g) Mix tile starts the mix from the current song', (
      tester,
    ) async {
      final spy = _SpyInstantMixNotifier();
      await openSheet(
        tester,
        legacyMix: true,
        overrides: <Override>[instantMixProvider.overrideWith(() => spy)],
      );
      await tester.tap(tile('mix'));
      await tester.pump();
      expect(spy.activations, <String>['song-1']);
    }, skip: !sqliteAvailable);

    testWidgets('(g) Mix tile on a remote song shows no notice', (
      tester,
    ) async {
      final spy = _SpyInstantMixNotifier();
      await openSheet(
        tester,
        legacyMix: true,
        playback: stagePlayback.copyWith(
          queueSongIds: const <String>['ext-remote-1'],
          currentSongId: 'ext-remote-1',
        ),
        overrides: <Override>[
          instantMixProvider.overrideWith(() => spy),
          subsonicApiProvider.overrideWithValue(LibraryCopyApiClient(const {})),
        ],
      );
      // Dimmed but still focusable and tappable, with the reason as a hint.
      final mixSemantics = tester.getSemantics(tile('mix'));
      expect(mixSemantics.hasFlag(SemanticsFlag.isEnabled), isTrue);
      expect(
        mixSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
      );
      expect(
        mixSemantics.hint,
        'Instant Mix requires a locally scanned track.',
      );
      await tester.tap(tile('mix'));
      await tester.pump(const Duration(seconds: 7));
      expect(spy.activations, isEmpty);
    }, skip: !sqliteAvailable);
  });
}
