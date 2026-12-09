import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/playback_seek_bar_style.dart'
    show AheadRangeTrackShape;
import 'package:navis/src/providers/app_providers.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

const PlaybackSnapshot _song1Playback = PlaybackSnapshot(
  queueSongIds: <String>['song-1', 'song-2'],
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

const PlaybackSnapshot _song2Playback = PlaybackSnapshot(
  queueSongIds: <String>['song-1', 'song-2'],
  currentSongId: 'song-2',
  currentIndex: 1,
  playing: true,
  processingState: AudioProcessingState.ready,
  position: Duration.zero,
  duration: Duration(minutes: 4),
  bufferedPosition: Duration.zero,
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.none,
);

ProviderContainer _createContainer({
  required Stream<TransportVisualCue> cueStream,
  PlaybackBufferState bufferState = const PlaybackBufferState.idle(),
}) => createNowPlayingContainer(
  overrides: <Override>[
    transportVisualCueProvider.overrideWith((ref) => cueStream),
    playbackBufferStateProvider.overrideWithValue(AsyncData(bufferState)),
  ],
);

Finder _findValueKeyPrefix(String prefix) {
  return find.byWidgetPredicate((widget) {
    final key = widget.key;
    return key is ValueKey<String> && key.value.startsWith(prefix);
  });
}

Finder _findActiveHorizontalSlideTransitions() {
  return find.byWidgetPredicate((widget) {
    if (widget is! SlideTransition) {
      return false;
    }
    final dx = widget.position.value.dx;
    return dx.abs() > 0.0001;
  });
}

void main() {
  testWidgets('repeat one seek settlement resumes live progress and wraps', (
    tester,
  ) async {
    final positions = StreamController<Duration>.broadcast();
    addTearDown(positions.close);
    final container = createNowPlayingContainer(
      overrides: [
        playbackPositionProvider.overrideWith((ref) => positions.stream),
      ],
    );
    final repeating = _song1Playback.copyWith(
      repeatMode: AudioServiceRepeatMode.one,
    );
    emitNowPlayingPlayback(container, repeating);
    await pumpPlainNowPlayingScreen(
      tester,
      container,
      viewport: const Size(390, 844),
    );
    await tester.pumpAndSettle();
    double displayed() =>
        tester.widget<Slider>(find.byType(Slider).first).value;
    positions.add(const Duration(seconds: 43));
    await tester.pump();
    await tester.pump();
    expect(displayed(), 43000);

    emitNowPlayingPlayback(
      container,
      repeating.copyWith(pendingSeekPosition: const Duration(seconds: 196)),
    );
    await tester.pump();
    await tester.pump();
    positions.add(const Duration(seconds: 197));
    await tester.pump();
    await tester.pump();
    expect(displayed(), 196000);

    emitNowPlayingPlayback(
      container,
      repeating.copyWith(
        position: const Duration(seconds: 197),
        pendingSeekPosition: null,
      ),
    );
    await tester.pump();
    await tester.pump();
    positions.add(const Duration(seconds: 198));
    await tester.pump();
    await tester.pump();
    expect(displayed(), 198000);
    // Loop one emits timeline changes without new song metadata.
    positions.add(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump();
    expect(displayed(), 1000);
    positions.add(const Duration(seconds: 2));
    await tester.pump();
    await tester.pump();
    expect(displayed(), 2000);
  }, skip: !sqliteAvailable);

  testWidgets('seek bar shows buffered audio as a secondary track', (
    tester,
  ) async {
    final container = _createContainer(
      cueStream: const Stream<TransportVisualCue>.empty(),
      bufferState: const PlaybackBufferState(
        songId: 'song-1',
        bufferedPosition: Duration(minutes: 1, seconds: 20),
      ),
    );

    await pumpPlainNowPlayingScreen(tester, container);

    emitNowPlayingPlayback(container, _song1Playback);
    await tester.pumpAndSettle();

    final seekSlider = tester.widget<Slider>(find.byType(Slider).first);
    expect(seekSlider.max, _song1Playback.duration.inMilliseconds);
    expect(seekSlider.secondaryTrackValue, 80000);
    expect(seekSlider.secondaryActiveColor, isNotNull);
  }, skip: !sqliteAvailable);

  testWidgets('seek bar draws the ahead range apart from the cached one', (
    tester,
  ) async {
    final container = _createContainer(
      cueStream: const Stream<TransportVisualCue>.empty(),
      bufferState: const PlaybackBufferState(
        songId: 'song-1',
        bufferedPosition: Duration(seconds: 20),
        aheadStart: Duration(minutes: 1),
        aheadEnd: Duration(minutes: 1, seconds: 30),
      ),
    );

    await pumpPlainNowPlayingScreen(tester, container);

    emitNowPlayingPlayback(container, _song1Playback);
    await tester.pumpAndSettle();

    final slider = find.byType(Slider).first;
    expect(tester.widget<Slider>(slider).secondaryTrackValue, 20000);
    final shape = SliderTheme.of(tester.element(slider)).trackShape;
    expect(shape, isA<AheadRangeTrackShape>());
    expect((shape! as AheadRangeTrackShape).start, 60000);
    expect((shape as AheadRangeTrackShape).end, 90000);
  }, skip: !sqliteAvailable);

  testWidgets('manual song changes swap to the new cover-art child', (
    tester,
  ) async {
    final cueController = StreamController<TransportVisualCue>.broadcast();
    addTearDown(cueController.close);

    final container = _createContainer(cueStream: cueController.stream);

    await pumpPlainNowPlayingScreen(tester, container);

    emitNowPlayingPlayback(container, _song1Playback);
    await tester.pumpAndSettle();

    cueController.add(
      const TransportVisualCue(
        token: 1,
        intent: TransportVisualIntent.next,
        fromSongId: 'song-1',
      ),
    );
    await tester.pump();
    emitNowPlayingPlayback(container, _song2Playback);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    final incomingCover = _findValueKeyPrefix('cover-song:song-2:');
    expect(incomingCover, findsOneWidget);
    expect(find.byKey(const ValueKey<String>('art-shell')), findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets('automatic advances avoid directional artwork travel', (
    tester,
  ) async {
    final container = _createContainer(
      cueStream: const Stream<TransportVisualCue>.empty(),
    );
    await pumpPlainNowPlayingScreen(tester, container);
    emitNowPlayingPlayback(container, _song1Playback);
    await tester.pumpAndSettle();
    emitNowPlayingPlayback(container, _song2Playback);
    await tester.pump(const Duration(milliseconds: 16));

    expect(_findActiveHorizontalSlideTransitions(), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('transport outcomes use quiet rewind and edge feedback', (
    tester,
  ) async {
    final cueController = StreamController<TransportVisualCue>.broadcast();
    addTearDown(cueController.close);
    final container = _createContainer(cueStream: cueController.stream);

    await pumpPlainNowPlayingScreen(tester, container);

    emitNowPlayingPlayback(container, _song1Playback);
    await tester.pumpAndSettle();

    cueController.add(
      const TransportVisualCue(
        token: 1,
        intent: TransportVisualIntent.restartCurrent,
        fromSongId: 'song-1',
      ),
    );
    await tester.pump(const Duration(milliseconds: 48));

    expect(
      find.byKey(
        const ValueKey<String>('track-navigation-feedback-restartCurrent'),
      ),
      findsOneWidget,
    );

    await tester.pumpAndSettle();
    expect(
      find.byKey(
        const ValueKey<String>('track-navigation-feedback-restartCurrent'),
      ),
      findsNothing,
    );

    cueController.add(
      const TransportVisualCue(
        token: 2,
        intent: TransportVisualIntent.unavailablePrevious,
        fromSongId: 'song-1',
      ),
    );
    await tester.pump(const Duration(milliseconds: 48));

    expect(
      find.byKey(
        const ValueKey<String>('track-navigation-feedback-unavailablePrevious'),
      ),
      findsOneWidget,
    );

    await tester.pumpAndSettle();
    cueController.add(
      const TransportVisualCue(
        token: 3,
        intent: TransportVisualIntent.unavailableNext,
        fromSongId: 'song-1',
      ),
    );
    await tester.pump(const Duration(milliseconds: 48));

    expect(
      find.byKey(
        const ValueKey<String>('track-navigation-feedback-unavailableNext'),
      ),
      findsOneWidget,
    );

    await tester.pumpAndSettle();
    expect(
      find.byKey(
        const ValueKey<String>('track-navigation-feedback-unavailableNext'),
      ),
      findsNothing,
    );
  }, skip: !sqliteAvailable);
  // ---- N3 E6 (n3-p3): one skip clock (motion.track), every swap on it. ----
  Duration ms(int n) => Duration(milliseconds: n);
  double effOpacity(WidgetTester t, Finder f) {
    var o = 1.0;
    for (final w in t.widgetList(
      find.ancestor(
        of: f,
        matching: find.byWidgetPredicate(
          (w) => w is FadeTransition || w is Opacity,
        ),
      ),
    )) {
      o *= w is FadeTransition ? w.opacity.value : (w as Opacity).opacity;
    }
    return o;
  }

  // Scale and vertical travel of the swap wrappers only (the part of the
  // ancestor chain below [switcher]).
  Finder swapWrappers(Finder switcher, Finder child, Type type) =>
      find.descendant(
        of: switcher,
        matching: find.ancestor(of: child, matching: find.byType(type)),
      );
  double effScale(WidgetTester t, Finder switcher, Finder child) {
    var s = 1.0;
    for (final w in t.widgetList(
      swapWrappers(switcher, child, ScaleTransition),
    )) {
      s *= (w as ScaleTransition).scale.value;
    }
    for (final w in t.widgetList(swapWrappers(switcher, child, Transform))) {
      s *= (w as Transform).transform.storage[0];
    }
    return s;
  }

  double effDy(WidgetTester t, Finder switcher, Finder child) {
    var dy = 0.0;
    for (final w in t.widgetList(swapWrappers(switcher, child, Transform))) {
      dy += (w as Transform).transform.getTranslation().y;
    }
    return dy;
  }

  Finder artSwitcher() => find
      .ancestor(
        of: _findValueKeyPrefix('cover-song:').first,
        matching: find.byType(AnimatedSwitcher),
      )
      .first;
  Finder keyedSwitcher(String k) => find.byKey(ValueKey<String>(k));
  Duration swDur(WidgetTester t, Finder f) =>
      t.widget<AnimatedSwitcher>(f).duration;

  for (final manual in <bool>[true, false]) {
    for (final reduced in <bool>[false, true]) {
      testWidgets(
        'N3 skip on the track clock: manual=$manual reduced=$reduced',
        tags: 'n3-p3',
        (tester) async {
          if (reduced) {
            tester.platformDispatcher.accessibilityFeaturesTestValue =
                const FakeAccessibilityFeatures(disableAnimations: true);
            addTearDown(
              tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
            );
          }
          final cues = StreamController<TransportVisualCue>.broadcast();
          addTearDown(cues.close);
          final container = _createContainer(cueStream: cues.stream);
          await pumpPlainNowPlayingScreen(tester, container);
          emitNowPlayingPlayback(container, _song1Playback);
          await tester.pumpAndSettle();
          final clock = reduced ? 120 : 240;
          expect(swDur(tester, artSwitcher()), ms(clock));
          expect(
            swDur(tester, keyedSwitcher('nowPlayingTrackInfoSwitcher')),
            ms(clock),
          );
          expect(
            swDur(tester, keyedSwitcher('nowPlayingArtLyricsSwitcher')),
            ms(clock),
          );
          if (manual) {
            cues.add(
              const TransportVisualCue(
                token: 1,
                intent: TransportVisualIntent.next,
                fromSongId: 'song-1',
              ),
            );
            await tester.pump();
          }
          emitNowPlayingPlayback(container, _song2Playback);
          await tester.pump();
          await tester.pump();
          final out = _findValueKeyPrefix('cover-song:song-1:');
          final inn = _findValueKeyPrefix('cover-song:song-2:');
          final titles = _findValueKeyPrefix('track-info-');
          final art = artSwitcher();
          final info = keyedSwitcher('nowPlayingTrackInfoSwitcher');
          var t = 0;
          Future<void> at(int target) async {
            await tester.pump(ms(target - t));
            t = target;
            expect(
              _findActiveHorizontalSlideTransitions(),
              findsNothing,
              reason: '$t ms',
            );
          }

          if (reduced) {
            // AnimatedSwitcher's controller is AnimationBehavior.normal, which
            // Flutter runs at 0.05x under disableAnimations: the 120 ms clock
            // lasts 6 ms, so 60 ms is past the end. Observe mid-fade at 3 ms.
            await at(3);
            expect(effOpacity(tester, inn.last), inExclusiveRange(0, 1));
            for (final tick in <int>[30, 60, 90]) {
              expect(
                effScale(tester, art, inn.last),
                1.0,
                reason: 'reduced $tick',
              );
              expect(effDy(tester, info, titles.last), 0.0);
            }
            return;
          }
          await at(45);
          expect(effOpacity(tester, out.first), inExclusiveRange(0, 1));
          expect(effScale(tester, art, out.first), 1.0);
          await at(60);
          expect(effOpacity(tester, titles.last), 0.0);
          await at(90);
          expect(effOpacity(tester, out.first), lessThanOrEqualTo(0.01));
          await at(96);
          expect(effOpacity(tester, titles.first), lessThanOrEqualTo(0.01));
          await at(120);
          expect(effOpacity(tester, inn.last), inExclusiveRange(0, 1));
          expect(effScale(tester, art, inn.last), inExclusiveRange(0.98, 1));
          await at(150);
          expect(effOpacity(tester, titles.last), inExclusiveRange(0, 1));
          expect(effDy(tester, info, titles.last), greaterThan(0));
          await at(240);
          expect(effOpacity(tester, inn.last), 1.0);
          expect(effScale(tester, art, inn.last), 1.0);
          expect(effDy(tester, info, titles.last), 0.0);
          await tester.pumpAndSettle();
        },
        skip: !sqliteAvailable,
      );
    }
  }

  testWidgets(
    'N3 art and lyrics toggle crossfades in place on the track clock',
    tags: 'n3-p3',
    (tester) async {
      final container = _createContainer(
        cueStream: const Stream<TransportVisualCue>.empty(),
      );
      await pumpPlainNowPlayingScreen(tester, container);
      emitNowPlayingPlayback(container, _song1Playback);
      await tester.pumpAndSettle();
      final sw = find.byKey(
        const ValueKey<String>('nowPlayingArtLyricsSwitcher'),
      );
      expect(tester.widget<AnimatedSwitcher>(sw).duration, ms(240));
      await tester.tap(find.byIcon(Icons.lyrics_outlined));
      await tester.pump();
      await tester.pump(ms(120));
      expect(
        find.descendant(of: sw, matching: find.byType(SlideTransition)),
        findsNothing,
      );
      final moving = find.descendant(
        of: sw,
        matching: find.byWidgetPredicate(
          (w) =>
              (w is Transform && !w.transform.isIdentity()) ||
              (w is ScaleTransition && w.scale.value != 1),
        ),
      );
      expect(moving, findsNothing);
      await tester.pumpAndSettle();
    },
    skip: !sqliteAvailable,
  );

  for (final reduced in <bool>[false, true]) {
    testWidgets(
      'N3 boundary pulse is a scale pulse, never a nudge: reduced=$reduced',
      tags: 'n3-p3',
      (tester) async {
        if (reduced) {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
        }
        final cues = StreamController<TransportVisualCue>.broadcast();
        addTearDown(cues.close);
        final container = _createContainer(cueStream: cues.stream);
        await pumpPlainNowPlayingScreen(tester, container);
        emitNowPlayingPlayback(container, _song1Playback);
        await tester.pumpAndSettle();
        cues.add(
          const TransportVisualCue(
            token: 1,
            intent: TransportVisualIntent.unavailableNext,
            fromSongId: 'song-1',
          ),
        );
        await tester.pump();
        // The feedback ticker's first frame has zero elapsed time: start it,
        // then observe 48 ms into the pulse.
        await tester.pump();
        await tester.pump(ms(48));
        expect(
          find.byWidgetPredicate(
            (w) => w is FractionalTranslation && w.translation.dx.abs() > 1e-4,
          ),
          findsNothing,
        );
        final pulse = find.byWidgetPredicate(
          (w) =>
              w is Transform &&
              w.transform.storage[0] < 0.9999 &&
              w.transform.storage[0] > 0.95 &&
              w.transform.getTranslation().x == 0,
        );
        expect(pulse, reduced ? findsNothing : findsWidgets);
        await tester.pumpAndSettle();
      },
      skip: !sqliteAvailable,
    );
  }

  for (final reduced in <bool>[false, true]) {
    testWidgets(
      'N3 backdrop tint rides the track clock: reduced=$reduced',
      tags: 'n3-p3',
      (tester) async {
        if (reduced) {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
        }
        final container = _createContainer(
          cueStream: const Stream<TransportVisualCue>.empty(),
        );
        await pumpPlainNowPlayingScreen(
          tester,
          container,
          viewport: const Size(390, 844),
        );
        emitNowPlayingPlayback(container, _song1Playback);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<AnimatedContainer>(
                find.byKey(const ValueKey<String>('nowPlayingSurfaceTint')),
              )
              .duration,
          ms(reduced ? 120 : 240),
        );
      },
      skip: !sqliteAvailable,
    );
  }
}
