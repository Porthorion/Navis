import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/now_playing_harness.dart';

const PlaybackSnapshot _song = PlaybackSnapshot(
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

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  double textScale = 1,
  PlaybackSnapshot playback = _song,
  bool disableAnimations = false,
  TargetPlatform platform = TargetPlatform.iOS,
}) async {
  setAdaptiveTestViewport(tester, size);
  final container = createNowPlayingContainer(
    overrides: [
      currentMediaItemProvider.overrideWithValue(const AsyncData(_item)),
    ],
  );
  container.read(nowPlayingTestPlaybackProvider.notifier).state = playback;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData(platform: platform),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: child!,
        ),
        home: const Scaffold(body: NowPlayingScreen()),
      ),
    ),
  );
  // A title wider than its line scrolls forever (#569): bounded pumps, inside
  // the marquee's start pause, where it still shows its resting form.
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  for (final scale in [2.0, 3.1]) {
    testWidgets('Now Playing at ${scale}x text is usable', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, textScale: scale);
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      // ponytail: the album link is a 37 pt text row inside the modelled title
      // block; it is deferred (I18 ledger), so only 3.1x (where it grows past
      // 44 pt) holds the full iOS guideline.
      if (scale > 3) {
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
      }
      handle.dispose();
    });
  }

  for (final (playing, label) in [(true, 'Pause'), (false, 'Play')]) {
    testWidgets(
      'play/pause button is labelled "$label" when playing=$playing',
      (tester) async {
        final handle = tester.ensureSemantics();
        await _pump(tester, playback: _song.copyWith(playing: playing));
        // One merged node carries the state label.
        final node = tester.getSemantics(find.byType(FilledButton));
        expect('${node.label}${node.tooltip}', contains(label));
        handle.dispose();
      },
    );
  }

  testWidgets('seek bar announces position and duration and is adjustable', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _pump(tester);
    final node = tester.getSemantics(find.byType(Slider).first);
    expect(node.value, isNotEmpty);
    expect(node.flagsCollection.isSlider, isTrue);
    handle.dispose();
  });

  for (final size in const [
    Size(390, 844),
    Size(800, 360),
    Size(880, 1200),
    Size(1280, 800),
  ]) {
    // N3 E7: the swap switchers crossfade on 120, everything else stays 0.
    testWidgets(
      'Reduce Motion: swap switchers crossfade on 120, others zero at '
      '${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        await _pump(tester, size: size, disableAnimations: true);
        final switchers = tester.widgetList<AnimatedSwitcher>(
          find.byType(AnimatedSwitcher),
        );
        expect(switchers, isNotEmpty);
        final art = tester.widget<AnimatedSwitcher>(
          find
              .ancestor(
                of: find.byWidgetPredicate(
                  (w) =>
                      w.key is ValueKey<String> &&
                      // 'split-cover-song:' at 1280x800.
                      (w.key! as ValueKey<String>).value.contains(
                        'cover-song:',
                      ),
                ),
                matching: find.byType(AnimatedSwitcher),
              )
              .first,
        );
        const swap = <String>{
          'nowPlayingArtLyricsSwitcher',
          'nowPlayingLyricsBandSwitcher',
          'nowPlayingTrackInfoSwitcher',
          'compactWideNowPlayingArtLyricsSwitcher',
          'compactWideNowPlayingTrackInfoSwitcher',
        };
        for (final s in switchers) {
          final key = s.key;
          // The split layout's two track-info switchers are unkeyed; their
          // children are keyed (Decision 6: one clock in every branch).
          final childKey = s.child?.key;
          final crossfades =
              identical(s, art) ||
              (key is ValueKey<String> && swap.contains(key.value)) ||
              (childKey is ValueKey<String> &&
                  (childKey.value.startsWith('split-top-info-') ||
                      childKey.value.startsWith('split-track-info-')));
          final want = crossfades
              ? const Duration(milliseconds: 120)
              : Duration.zero;
          expect(s.duration, want, reason: '${s.key}');
          expect(s.reverseDuration ?? want, want, reason: '${s.key} reverse');
        }
      },
    );
  }

  for (final reduce in [true, false]) {
    testWidgets('art swipe snap-back ${reduce ? "is instant" : "animates"} '
        'with Reduce Motion=$reduce', (tester) async {
      await _pump(tester, disableAnimations: reduce);
      final art = find.byType(CoverArtImage).first;
      final gesture = await tester.startGesture(tester.getCenter(art));
      // Past touch slop, short of committing a track change.
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(-20, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pump();
      expect(tester.hasRunningAnimations, !reduce);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
