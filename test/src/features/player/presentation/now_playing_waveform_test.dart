import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/player/data/waveform/waveform_peaks.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_scope.dart';
import 'package:navis/src/features/player/presentation/now_playing_seek_bar.dart';
import 'package:navis/src/theme/caption_tint.dart';
import 'package:navis/src/features/player/presentation/now_playing_view_model.dart';
import 'package:navis/src/features/player/presentation/waveform_track_shape.dart';

NowPlayingViewModel _vm([String songId = 'song-1']) => NowPlayingViewModel(
  songId: songId,
  queueIndex: 0,
  isRadio: false,
  playing: true,
  loading: false,
  duration: const Duration(minutes: 3),
  repeatMode: AudioServiceRepeatMode.none,
  canSeek: true,
  isLiked: false,
  likeUnavailableRemote: false,
  shuffleOn: false,
  showCastButton: false,
);

WaveformPeaks _peaks() => WaveformPeaks(
  rms: Uint8List.fromList([for (var i = 0; i < 180; i++) 40 + (i * 37) % 200]),
  peak: Uint8List(180),
  durationMs: 18000,
);

final _slider = find.byKey(const ValueKey<String>('nowPlayingSeekSlider'));

Widget _app(
  Widget child, {
  bool reduceMotion = false,
  TextDirection dir = TextDirection.ltr,
  ThemeData? theme,
}) => MaterialApp(
  theme: theme ?? ThemeData(platform: TargetPlatform.android),
  localizationsDelegates: navisLocalizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
    child: Directionality(textDirection: dir, child: child!),
  ),
  home: Scaffold(
    body: Center(child: SizedBox(width: 320, child: child)),
  ),
);

void main() {
  late ValueNotifier<NowPlayingProgress> progress;
  setUp(() {
    progress = ValueNotifier((
      position: const Duration(seconds: 60),
      buffer: const PlaybackBufferState.idle(),
    ));
  });
  tearDown(() => progress.dispose());

  Widget bar({NowPlayingWaveform? waveform, String song = 'song-1'}) =>
      NowPlayingSeekBar(
        vm: _vm(song),
        progress: progress,
        readHandler: () => null,
        waveform: waveform,
      );

  WaveformTrackShape shape(WidgetTester tester) =>
      SliderTheme.of(tester.element(_slider)).trackShape! as WaveformTrackShape;

  testWidgets('the row is 28 dp as a line and 36 or 44 dp as a waveform, '
      'before and after peaks, without moving', (tester) async {
    await tester.pumpWidget(_app(bar()));
    expect(tester.getSize(_slider).height, 28);
    for (final h in [36.0, 44.0]) {
      await tester.pumpWidget(
        _app(bar(waveform: NowPlayingWaveform(height: h))),
      );
      final before = tester.getRect(_slider);
      expect(before.height, h);
      await tester.pumpWidget(
        _app(
          bar(
            waveform: NowPlayingWaveform(height: h, peaks: _peaks()),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(tester.getRect(_slider), before);
    }
  });

  testWidgets('handle off: no thumb ever, also while dragging; on: playhead', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(bar(waveform: NowPlayingWaveform(height: 36, peaks: _peaks()))),
    );
    SliderComponentShape? thumb() =>
        SliderTheme.of(tester.element(_slider)).thumbShape;
    expect(thumb(), same(SliderComponentShape.noThumb));
    final gesture = await tester.startGesture(tester.getCenter(_slider));
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(thumb(), same(SliderComponentShape.noThumb));
    await gesture.up();
    await tester.pumpWidget(
      _app(
        bar(
          waveform: NowPlayingWaveform(
            height: 36,
            peaks: _peaks(),
            showHandle: true,
          ),
        ),
      ),
    );
    expect(thumb(), isA<PlayheadThumbShape>());
  });

  testWidgets('peaks decoded mid-song appear over 560 ms; stored ones do not', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(bar(waveform: const NowPlayingWaveform(height: 36))),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(
      _app(bar(waveform: NowPlayingWaveform(height: 36, peaks: _peaks()))),
    );
    expect(shape(tester).reveal, 0);
    expect(shape(tester).stagger, isTrue);
    await tester.pump(const Duration(milliseconds: 280));
    expect(shape(tester).reveal, closeTo(0.5, 0.01));
    await tester.pump(const Duration(milliseconds: 280));
    expect(shape(tester).reveal, 1);
    // The appear runs once: more position ticks and rebuilds leave it done.
    progress.value = (
      position: const Duration(seconds: 61),
      buffer: const PlaybackBufferState.idle(),
    );
    await tester.pumpWidget(
      _app(bar(waveform: NowPlayingWaveform(height: 36, peaks: _peaks()))),
    );
    expect(shape(tester).reveal, 1);

    // A new song whose peaks are already there: shown at once.
    await tester.pumpWidget(
      _app(
        bar(
          song: 'song-2',
          waveform: NowPlayingWaveform(height: 36, peaks: _peaks()),
        ),
      ),
    );
    expect(shape(tester).reveal, 1);
    // Peaks arriving within a second of the start were stored: no appear.
    await tester.pumpWidget(
      _app(bar(song: 'song-3', waveform: const NowPlayingWaveform(height: 36))),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(
      _app(
        bar(
          song: 'song-3',
          waveform: NowPlayingWaveform(height: 36, peaks: _peaks()),
        ),
      ),
    );
    expect(shape(tester).reveal, 1);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('the plain line fades out as the bars arrive', (tester) async {
    final alphas = <double>[];
    Future<void> pumpAt(double reveal, {WaveformPeaks? peaks}) async {
      alphas.clear();
      await tester.pumpWidget(
        _app(
          SliderTheme(
            data: SliderThemeData(
              trackShape: WaveformTrackShape(
                line: _RecordingLine(alphas),
                peaks: peaks,
                style: 'bars',
                reveal: reveal,
              ),
            ),
            child: Slider(value: 0.5, onChanged: (_) {}),
          ),
        ),
      );
    }

    await pumpAt(0, peaks: _peaks());
    expect(alphas.last, closeTo(1, 0.01));
    await pumpAt(0.25, peaks: _peaks());
    expect(alphas.last, closeTo(0.75, 0.01));
    await pumpAt(1, peaks: _peaks());
    expect(alphas, isEmpty, reason: 'line gone at the end');
    await pumpAt(0);
    expect(alphas.last, closeTo(1, 0.01), reason: 'no peaks: plain line');
  });

  testWidgets('the playhead is full height on a plain line, morphs on appear', (
    tester,
  ) async {
    NowPlayingWaveform wave({WaveformPeaks? peaks}) =>
        NowPlayingWaveform(height: 36, peaks: peaks, showHandle: true);
    PlayheadThumbShape thumb() =>
        SliderTheme.of(tester.element(_slider)).thumbShape!
            as PlayheadThumbShape;
    await tester.pumpWidget(_app(bar(waveform: wave())));
    expect(thumb().appear, 1);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(_app(bar(waveform: wave(peaks: _peaks()))));
    expect(thumb().appear, 0);
    await tester.pump(const Duration(milliseconds: 100));
    expect(thumb().appear, inExclusiveRange(0, 1));
    await tester.pump(const Duration(seconds: 1));
    expect(thumb().appear, 1);
  });

  testWidgets('reduced motion cross-fades the waveform in over 200 ms', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        bar(waveform: const NowPlayingWaveform(height: 36)),
        reduceMotion: true,
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(
      _app(
        bar(waveform: NowPlayingWaveform(height: 36, peaks: _peaks())),
        reduceMotion: true,
      ),
    );
    expect(shape(tester).reveal, 0);
    expect(shape(tester).stagger, isFalse);
    await tester.pump(const Duration(milliseconds: 100));
    expect(shape(tester).reveal, closeTo(0.5, 0.01));
    await tester.pump(const Duration(milliseconds: 100));
    expect(shape(tester).reveal, 1);
  });

  testWidgets('the bar count is the row\'s, whatever its width', (
    tester,
  ) async {
    for (final bars in [kWaveformBarsPhone, kWaveformBarsWide]) {
      await tester.pumpWidget(
        _app(
          bar(
            waveform: NowPlayingWaveform(
              height: 36,
              peaks: _peaks(),
              bars: bars,
            ),
          ),
        ),
      );
      expect(shape(tester).bars, bars);
    }
    expect(kWaveformBarsPhone, 48);
    expect(kWaveformBarsWide, 64);
    expect(const NowPlayingWaveform(height: 36).bars, 48);
  });

  test('bars rise left to right: 224 ms start spread, 336 ms rise', () {
    // Of 560 ms: bar 0 starts at 0, the last bar at 224 ms (0.4).
    expect(waveformBarRise(0, 0), 0);
    expect(waveformBarRise(0.4, 1), 0);
    expect(waveformBarRise(0.4, 0), greaterThan(0.5));
    expect(waveformBarRise(0.6, 0), 1);
    expect(waveformBarRise(1, 1), 1);
    expect(waveformBarRise(0.3, 0), greaterThan(waveformBarRise(0.3, 0.5)));
    expect(waveformBarRise(0.3, 0.5), greaterThan(waveformBarRise(0.3, 1)));
    // Ease-out: past half way after a third of the rise.
    expect(waveformBarRise(0.2, 0), greaterThan(0.5));
  });

  testWidgets('RTL paints the mirror image of LTR', (tester) async {
    progress.value = (
      position: Duration.zero,
      buffer: const PlaybackBufferState.idle(),
    );
    Future<ByteData> render(TextDirection dir) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        _app(
          RepaintBoundary(
            key: key,
            child: bar(
              waveform: NowPlayingWaveform(height: 36, peaks: _peaks()),
            ),
          ),
          dir: dir,
        ),
      );
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      return (await tester.runAsync(() async {
        final image = await boundary.toImage();
        return image.toByteData();
      }))!;
    }

    final ltr = await render(TextDirection.ltr);
    final rtl = await render(TextDirection.rtl);
    // Compare the track band: columns of one image against the other
    // reversed.
    final w = 320;
    final h = ltr.lengthInBytes ~/ 4 ~/ w;
    var different = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (ltr.getUint32((y * w + x) * 4) !=
            rtl.getUint32((y * w + (w - 1 - x)) * 4)) {
          different++;
        }
      }
    }
    expect(different, lessThan(w * h ~/ 100));
    expect(different, lessThan(w * h), reason: 'sanity');
  });

  testWidgets('unplayed bars keep 3:1 over a grey Artwork backdrop; the '
      'played colour is untouched', (tester) async {
    const grey = Color(0xFF8A8A8A);
    final theme = ThemeData(platform: TargetPlatform.android);
    await tester.pumpWidget(
      _app(
        NowPlayingArtworkLayerScope(
          active: true,
          backdrop: grey,
          child: bar(waveform: NowPlayingWaveform(height: 36, peaks: _peaks())),
        ),
        theme: theme,
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    final active = theme.colorScheme.primary;
    final colors = <Color>{};
    expect(
      tester.renderObject(_slider),
      paints..everything((name, args) {
        if (name == #drawPath) colors.add((args[1] as Paint).color);
        return true;
      }),
    );
    // Paint stores 8-bit channels.
    expect(colors.map((c) => c.toARGB32()), contains(active.toARGB32()));
    final unplayed = colors.where((c) => c.toARGB32() != active.toARGB32());
    expect(unplayed, isNotEmpty);
    for (final c in unplayed) {
      expect(
        captionContrast(c, grey),
        greaterThanOrEqualTo(kNonTextMinContrast),
      );
    }
  });

  group('goldens, one per style', () {
    for (final style in ['bars', 'mirrored', 'smooth']) {
      testWidgets(style, (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 120));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          _app(
            RepaintBoundary(
              child: bar(
                waveform: NowPlayingWaveform(
                  height: 36,
                  peaks: _peaks(),
                  style: style,
                ),
              ),
            ),
            theme: ThemeData(platform: TargetPlatform.android),
          ),
        );
        await expectLater(
          find.byType(NowPlayingSeekBar),
          matchesGoldenFile('goldens/waveform_$style.png'),
        );
      });
    }
  });
}

/// A line track that records the alpha of the active colour it is painted in.
class _RecordingLine extends RoundedRectSliderTrackShape {
  const _RecordingLine(this.alphas);
  final List<double> alphas;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
    double additionalActiveTrackHeight = 2,
  }) => alphas.add(sliderTheme.activeTrackColor?.a ?? 1);
}
