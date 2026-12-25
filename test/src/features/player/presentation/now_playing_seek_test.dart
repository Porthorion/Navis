import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/now_playing_scrub_veil.dart';
import 'package:navis/src/features/player/presentation/now_playing_seek_bar.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/player/presentation/playback_seek_bar_style.dart';
import 'package:navis/src/features/player/presentation/waveform_track_shape.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/format_utils.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/fake_playback_handler.dart';
import '../../../../helpers/haptics_spy.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

/// Characterization of the Now Playing seek bar and transport: the behaviour
/// the parts extraction (N1a) must keep byte-for-byte.
class _Handler extends InertPlaybackHandler {
  final seeks = <Duration>[];
  final previews = <Duration>[];
  int cancels = 0;
  int stopRadioCalls = 0;
  int skipNextCalls = 0;

  @override
  Future<void> seek(Duration position) async => seeks.add(position);

  @override
  Future<void> previewSeek(Duration position) async => previews.add(position);

  @override
  void cancelSeekPreview() => cancels++;

  @override
  Future<void> stopRadio() async => stopRadioCalls++;

  @override
  Future<void> skipToNext() async => skipNextCalls++;
}

const _playback = PlaybackSnapshot(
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

final _radio = _playback.copyWith(
  radioStation: const RadioStationMetadata(
    stationId: 'radio-1',
    stationName: 'Night Drive FM',
    streamUrl: 'https://example.com/radio',
    nowPlayingTitle: 'Midnight Drive',
    nowPlayingArtist: 'The Night Owls',
  ),
);

CastSessionState _casting({required bool seek}) => CastSessionState(
  status: CastStatus.casting,
  device: CastDevice(
    id: 'tv',
    name: 'Living Room TV',
    kind: CastDeviceKind.upnp,
    lastSeen: DateTime(2026),
  ),
  capabilities: CastCapabilities(seek: seek, volume: true),
  volume: 0.4,
  volumeStep: 5,
  streamMode: CastStreamMode.proxy,
  queueOnReceiver: false,
);

final _syncedLyrics = LyricsResolution(
  source: LyricsSource.serverSynced,
  lyrics: LyricsList(
    structuredLyrics: [
      StructuredLyrics(
        synced: true,
        line: [LyricLine(start: 0, value: 'the long road home')],
      ),
    ],
  ),
);
const _plainLyrics = LyricsResolution(
  source: LyricsSource.serverPlain,
  lyrics: LyricsList(value: 'plain words'),
);
final _sliderKey = find.byKey(const ValueKey<String>('nowPlayingSeekSlider'));

Slider _slider(WidgetTester tester) => tester.widget<Slider>(_sliderKey);

/// Everything one test drives: the recording handler, the live position and
/// buffer streams and the container behind the screen.
class _Rig {
  new(this.container, this.handler, this.position, this.buffer);

  final ProviderContainer container;
  final _Handler handler;
  final StreamController<Duration> position;
  final StreamController<PlaybackBufferState> buffer;

  void emit(PlaybackSnapshot snapshot) =>
      emitNowPlayingPlayback(container, snapshot);
}

int _bars(WidgetTester tester) =>
    (SliderTheme.of(tester.element(_sliderKey)).trackShape!
            as WaveformTrackShape)
        .bars;

Future<_Rig> _pump(
  WidgetTester tester, {
  PlaybackSnapshot playback = _playback,
  Size size = const Size(390, 844),
  FakeCastController? cast,
  bool castingEnabled = false,
  bool desktop = false,
  String layout = 'classic',
  String waveform = 'off',
  LyricsResolution? lyrics,
  bool lyricWhileSeeking = true,
  bool largeSeekTime = true,
  bool showLyrics = false,
  bool compactWide = false,
  bool miniPlayer = false,
  String titleAlign = 'center',
  double textScale = 1,
}) async {
  setAdaptiveTestViewport(tester, size);
  final handler = _Handler();
  final position = StreamController<Duration>.broadcast();
  final buffer = StreamController<PlaybackBufferState>.broadcast();
  addTearDown(() async {
    await position.close();
    await buffer.close();
  });
  final fake = cast ?? FakeCastController();
  addTearDown(fake.dispose);
  final container = createNowPlayingContainer(
    plainSeekLine: false,
    overrides: [
      audioHandlerProvider.overrideWithValue(handler),
      playbackPositionProvider.overrideWith((ref) => position.stream),
      playbackBufferStateProvider.overrideWith((ref) => buffer.stream),
      songByIdProvider.overrideWith(
        (ref, id) => Stream<SongsTableData?>.value(
          SongsTableData(
            id: id,
            title: 'Midnight Drive',
            artistName: 'The Night Owls',
            albumName: 'City Lights',
            duration: 210,
            isProvisional: false,
            isExternal: false,
          ),
        ),
      ),
      // These tests predate Cover First: settle on Classic in the first frame,
      // so the seek bar does not remount (and miss the streams) when the
      // pinned database row loads.
      appSettingsProvider.overrideWithValue(
        AsyncData(
          AppSettingsModel.defaults().copyWith(
            nowPlayingLayout: layout,
            waveformSeekBar: waveform,
            lyricWhileSeeking: lyricWhileSeeking,
            largeSeekTime: largeSeekTime,
            nowPlayingTitleAlign: titleAlign,
            nowPlayingBackground: NowPlayingBackground.tinted,
          ),
        ),
      ),
      castingEnabledProvider.overrideWithValue(castingEnabled),
      castControllerProvider.overrideWithValue(fake),
      if (lyrics != null)
        lyricsProvider.overrideWith((ref, id) async => lyrics),
    ],
  );
  emitNowPlayingPlayback(container, playback);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        // N2a: touch Classic has no fullscreen lyrics page; desktop split does.
        home: desktop
            ? AdaptiveContextScope(
                adaptiveContext: resolveAdaptiveContext(
                  desktopRuntime: true,
                  viewportSize: tester.view.physicalSize,
                  safePadding: EdgeInsets.zero,
                ),
                child: Scaffold(body: NowPlayingScreen(onCollapse: () {})),
              )
            : Scaffold(
                body: NowPlayingScreen(
                  onCollapse: () {},
                  initialShowLyrics: showLyrics,
                  compactWideLandscapeMode: compactWide,
                  miniPlayerWindow: miniPlayer,
                ),
              ),
      ),
    ),
  );
  await tester.pump();
  position.add(const Duration(seconds: 42));
  await tester.pump();
  return _Rig(container, handler, position, buffer);
}

void main() {
  testWidgets('seek drag previews after a rest and seeks on release', (
    tester,
  ) async {
    final rig = await _pump(tester);
    expect(find.text('0:42'), findsOneWidget);

    final drag = await tester.startGesture(tester.getCenter(_sliderKey));
    await drag.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(rig.handler.previews, isEmpty);

    await tester.pump(const Duration(milliseconds: 200));
    expect(rig.handler.previews, hasLength(1));

    final dragged = _slider(tester).value;
    expect(dragged, isNot(42000));
    expect(
      find.text(formatDuration(Duration(milliseconds: dragged.round()))),
      findsWidgets, // the elapsed label and the scrub overlay's time
      reason: 'the elapsed label follows the drag',
    );
    expect(find.text('0:42'), findsNothing);

    await drag.up();
    await tester.pump();
    expect(rig.handler.seeks, [Duration(milliseconds: dragged.round())]);
    expect(
      find.text('0:42'),
      findsOneWidget,
      reason: 'the label returns to the stream position',
    );
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('a song change mid-drag cancels the preview and drops the drag', (
    tester,
  ) async {
    final rig = await _pump(tester);
    final drag = await tester.startGesture(tester.getCenter(_sliderKey));
    await drag.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(rig.handler.previews, hasLength(1));
    expect(rig.handler.cancels, 0);
    final veilFinder = find.byKey(
      const ValueKey<String>('nowPlayingScrubVeil'),
    );
    expect(veilFinder, findsOneWidget);

    rig.emit(_playback.copyWith(currentSongId: 'song-2', currentIndex: 1));
    await tester.pumpAndSettle();

    expect(rig.handler.cancels, 1);
    expect(veilFinder, findsNothing, reason: 'the veil clears on track change');
    expect(_slider(tester).value, 42000);
    expect(find.text('0:42'), findsOneWidget);

    // The finger is still down: it moves on and lifts over the new song.
    await drag.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(veilFinder, findsNothing);
    expect(_slider(tester).value, 42000);
    await drag.up();
    await tester.pump();
    expect(rig.handler.previews, hasLength(1));
    expect(rig.handler.seeks, isEmpty);

    // The next touch is a normal one again.
    await tester.tap(_sliderKey);
    await tester.pump();
    expect(rig.handler.seeks, hasLength(1));
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('a drag cancelled after a song change does not seek, and an '
      'arrow key still does', (tester) async {
    final rig = await _pump(tester);
    final drag = await tester.startGesture(tester.getCenter(_sliderKey));
    await drag.moveBy(const Offset(40, 0));
    await tester.pump();
    rig.emit(_playback.copyWith(currentSongId: 'song-2', currentIndex: 1));
    await tester.pumpAndSettle();
    await drag.cancel();
    await tester.pump();
    expect(rig.handler.seeks, isEmpty);

    // Another song change while nothing is held, then the keyboard.
    rig.emit(_playback);
    await tester.pumpAndSettle();
    tester
        .widget<FocusableActionDetector>(
          find.descendant(
            of: _sliderKey,
            matching: find.byType(FocusableActionDetector),
          ),
        )
        .focusNode!
        .requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(rig.handler.seeks, hasLength(1));
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('the buffered range follows the buffer stream', (tester) async {
    final rig = await _pump(tester);
    expect(_slider(tester).secondaryTrackValue, isNull);

    const buffered = PlaybackBufferState(
      songId: 'song-1',
      bufferedPosition: Duration(minutes: 1),
    );
    rig.buffer.add(buffered);
    await tester.pump();
    expect(
      _slider(tester).secondaryTrackValue,
      resolveBufferedSeekValue(
        currentSongId: 'song-1',
        bufferState: buffered,
        duration: _playback.duration,
      ),
    );
    expect(_slider(tester).secondaryTrackValue, 60000);

    rig.buffer.add(const PlaybackBufferState.idle());
    await tester.pump();
    expect(_slider(tester).secondaryTrackValue, isNull);
  }, skip: !sqliteAvailable);

  testWidgets('Repeat One: a pending seek shows, then the stream moves the bar '
      'without a song change', (tester) async {
    final rig = await _pump(
      tester,
      playback: _playback.copyWith(repeatMode: AudioServiceRepeatMode.one),
    );
    expect(_slider(tester).value, 42000);

    rig.emit(
      _playback.copyWith(
        repeatMode: AudioServiceRepeatMode.one,
        pendingSeekPosition: const Duration(seconds: 10),
      ),
    );
    await tester.pump();
    expect(_slider(tester).value, 10000);
    expect(find.text('0:10'), findsOneWidget);

    rig.emit(_playback.copyWith(repeatMode: AudioServiceRepeatMode.one));
    await tester.pump();
    expect(_slider(tester).value, 42000);

    rig.position.add(const Duration(seconds: 20));
    await tester.pump();
    expect(_slider(tester).value, 20000);
    expect(find.text('0:20'), findsOneWidget);
  }, skip: !sqliteAvailable);

  group('receiver seek capability', () {
    Finder sliderSemantics() => find.ancestor(
      of: _sliderKey,
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.slider == true,
      ),
    );

    for (final (name, seek, enabled, canSeek) in <(String, bool, bool, bool)>[
      ('receiver without seek', false, true, false),
      ('receiver with seek', true, true, true),
      ('flag off ignores the receiver caps', false, false, true),
    ]) {
      testWidgets('$name: slider ${canSeek ? 'enabled' : 'disabled'}', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        final fake = FakeCastController()..forceSession(_casting(seek: seek));
        await _pump(tester, cast: fake, castingEnabled: enabled);
        expect(_slider(tester).onChanged == null, !canSeek);
        final data = tester.getSemantics(sliderSemantics());
        expect(
          data.getSemanticsData().hasAction(SemanticsAction.increase),
          canSeek,
        );
        expect(
          data.getSemanticsData().hasAction(SemanticsAction.decrease),
          canSeek,
        );
        semantics.dispose();
      }, skip: !sqliteAvailable);
    }
  });

  testWidgets('radio has no seek slider; EQ, Play and Stop; Stop stops radio', (
    tester,
  ) async {
    final rig = await _pump(tester, playback: _radio);
    expect(_sliderKey, findsNothing);
    expect(
      find.byKey(const ValueKey<String>('nowPlayingEqualizerButton')),
      findsOneWidget,
    );
    expect(find.byTooltip('Pause'), findsOneWidget);
    await tester.tap(find.byTooltip('Stop Radio'));
    await tester.pump();
    expect(rig.handler.stopRadioCalls, 1);
  }, skip: !sqliteAvailable);

  testWidgets('lyrics page transport: Next skips with a firm haptic', (
    tester,
  ) async {
    final rig = await _pump(tester, size: const Size(1000, 900), desktop: true);
    await tester.tap(find.byTooltip('Lyrics').first);
    await tester.pumpAndSettle();
    expect(find.text('Lyrics'), findsOneWidget);

    final spy = HapticsSpy.install(tester);
    await tester.tap(find.byTooltip('Next'));
    await tester.pump();
    expect(rig.handler.skipNextCalls, 1);
    expect(await spy.take(tester), ['firm']);
  }, skip: !sqliteAvailable);

  group('scrub overlay (#1323)', () {
    final veil = find.byKey(const ValueKey<String>('nowPlayingScrubVeil'));
    final time = find.byKey(const ValueKey<String>('nowPlayingScrubTime'));

    for (final layout in const <String>['classic', 'coverFirst']) {
      testWidgets('$layout: dragging shows the target time large, no delta, '
          'release fades them out', (tester) async {
        await _pump(tester, layout: layout);
        expect(veil, findsNothing);

        final drag = await tester.startGesture(tester.getCenter(_sliderKey));
        await drag.moveBy(const Offset(60, 0));
        await tester.pump();
        final target = Duration(milliseconds: _slider(tester).value.round());
        expect(target, greaterThan(const Duration(seconds: 42)));
        expect(veil, findsOneWidget);
        expect(tester.widget<Text>(time).data, formatDuration(target));
        // 112 sp (2.5x of 45), scaled to fit; the +/- pill is gone.
        expect(tester.widget<Text>(time).style?.fontSize, closeTo(112, 1));
        expect(
          find.ancestor(of: time, matching: find.byType(FittedBox)),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('nowPlayingScrubDelta')),
          findsNothing,
        );
        // The painted text (FittedBox-scaled) stays inside the veil.
        final shown =
            tester.getBottomRight(time).dx - tester.getTopLeft(time).dx;
        expect(shown, lessThanOrEqualTo(tester.getSize(veil).width));

        await drag.moveBy(const Offset(-200, 0));
        await tester.pump();
        expect(tester.widget<Text>(time).data, isNot(formatDuration(target)));

        await drag.up();
        await tester.pumpAndSettle();
        expect(veil, findsNothing);
        expect(time, findsNothing);
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    for (final layout in const <String>['classic', 'coverFirst']) {
      testWidgets('$layout: the veil shows the lyric line under the time and '
          'a gap shows a music note (#1422)', (tester) async {
        await _pump(tester, layout: layout, lyrics: _syncedLyrics);
        final drag = await tester.startGesture(tester.getCenter(_sliderKey));
        await drag.moveBy(const Offset(60, 0));
        await tester.pump();
        await tester.pump();
        final target = Duration(milliseconds: _slider(tester).value.round());
        expect(target, greaterThan(const Duration(seconds: 42)));
        // Everything in the fixture lyrics is one line from 0:00.
        final line = find.descendant(
          of: veil,
          matching: find.byKey(const ValueKey<String>('scrubLyricLine')),
        );
        expect(line, findsOneWidget);
        expect(tester.widget<Text>(line).data, 'the long road home');
        expect(
          tester.getTopLeft(line).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(time).dy - 1),
        );
        // The veil's time still fits (the 1.3 text-scale test covers h:mm:ss).
        expect(tester.takeException(), isNull);
        await drag.up();
        await tester.pumpAndSettle();
        expect(line, findsNothing);
      }, skip: !sqliteAvailable);
    }

    for (final (name, lyrics, enabled) in [
      ('the setting off', _syncedLyrics, false),
      ('plain lyrics', _plainLyrics, true),
    ]) {
      testWidgets('the veil draws no line with $name (#1422)', (tester) async {
        await _pump(tester, lyrics: lyrics, lyricWhileSeeking: enabled);
        final drag = await tester.startGesture(tester.getCenter(_sliderKey));
        await drag.moveBy(const Offset(60, 0));
        await tester.pump();
        await tester.pump();
        expect(veil, findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('scrubLyricLine')),
          findsNothing,
        );
        await drag.up();
        await tester.pumpAndSettle();
      }, skip: !sqliteAvailable);
    }

    testWidgets('the waveform row is 36 dp on a phone, from the gate alone', (
      tester,
    ) async {
      await _pump(tester, waveform: 'always');
      expect(tester.getSize(_sliderKey).height, 36);
      expect(_bars(tester), 48);
    }, skip: !sqliteAvailable);

    testWidgets('the waveform row is 44 dp on desktop', (tester) async {
      await _pump(
        tester,
        waveform: 'always',
        desktop: true,
        size: const Size(1440, 900),
      );
      expect(tester.getSize(_sliderKey).height, 44);
      expect(_bars(tester), 64);
    }, skip: !sqliteAvailable);

    testWidgets('a tablet row is 44 dp with 64 bars', (tester) async {
      await _pump(tester, waveform: 'always', size: const Size(820, 1180));
      expect(tester.getSize(_sliderKey).height, 44);
      expect(_bars(tester), 64);
    }, skip: !sqliteAvailable);

    testWidgets('the slider thickens while dragging', (tester) async {
      await _pump(tester);
      double track() => SliderTheme.of(tester.element(_sliderKey)).trackHeight!;
      expect(track(), 4);
      final drag = await tester.startGesture(tester.getCenter(_sliderKey));
      await drag.moveBy(const Offset(60, 0));
      await tester.pump();
      expect(track(), 8);
      await drag.up();
      await tester.pump();
      expect(track(), 4);
    }, skip: !sqliteAvailable);

    testWidgets('a boundary tick fires once per arrival at 0:00 and the end', (
      tester,
    ) async {
      await _pump(tester);
      final spy = HapticsSpy.install(tester);
      // No real-async wait (HapticsSpy.take): it lets the connectivity stream
      // subscribe and fail in this harness.
      Future<List<String>> takeKinds() async {
        await tester.pump();
        final taken = List<String>.of(spy.kinds);
        spy.kinds.clear();
        return taken;
      }

      final drag = await tester.startGesture(tester.getCenter(_sliderKey));
      await drag.moveBy(const Offset(-30, 0));
      await tester.pump();
      expect(await takeKinds(), isEmpty, reason: 'mid-track: no tick');

      await drag.moveBy(const Offset(-600, 0));
      await tester.pump();
      expect(_slider(tester).value, 0);
      expect(await takeKinds(), ['tick']);

      await drag.moveBy(const Offset(-20, 0));
      await tester.pump();
      expect(await takeKinds(), isEmpty, reason: 'still at 0:00');

      await drag.moveBy(const Offset(1200, 0));
      await tester.pump();
      expect(_slider(tester).value, _slider(tester).max);
      expect(await takeKinds(), ['tick']);

      await drag.up();
      await tester.pump();
    }, skip: !sqliteAvailable);
  });

  group('large seek time with lyrics open', () {
    final time = find.byKey(const ValueKey<String>('nowPlayingSeekTime'));
    final block = find.byKey(const ValueKey<String>('nowPlayingSeekTimeTitle'));
    double titleOpacity(WidgetTester tester) =>
        tester.widget<AnimatedOpacity>(block).opacity;

    Future<TestGesture> drag(WidgetTester tester) async {
      final gesture = await tester.startGesture(tester.getCenter(_sliderKey));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      return gesture;
    }

    String target(WidgetTester tester) =>
        formatDuration(Duration(milliseconds: _slider(tester).value.round()));

    for (final (name, layout, size) in <(String, String, Size)>[
      ('Classic', 'classic', const Size(390, 844)),
      ('Cover First', 'coverFirst', const Size(390, 844)),
      ('compact wide', 'classic', const Size(844, 390)),
    ]) {
      testWidgets('$name: replaces the title in place, back on release', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await _pump(
          tester,
          layout: layout,
          size: size,
          compactWide: name == 'compact wide',
          showLyrics: true,
          lyrics: _syncedLyrics,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(
          find.byKey(
            const ValueKey<String>('compactWideNowPlayingTrackInfoSwitcher'),
          ),
          name == 'compact wide' ? findsOneWidget : findsNothing,
        );
        expect(time, findsNothing);
        final titleRect = tester.getRect(block);
        final sliderRect = tester.getRect(_sliderKey);

        final gesture = await drag(tester);
        expect(tester.widget<Text>(time).data, target(tester));
        expect(titleOpacity(tester), 0);
        expect(tester.getRect(block), titleRect, reason: 'no layout shift');
        expect(tester.getRect(_sliderKey), sliderRect);
        expect(find.semantics.byLabel(RegExp('Midnight Drive')), findsWidgets);
        expect(
          find.ancestor(of: time, matching: find.byType(ExcludeSemantics)),
          findsWidgets,
        );

        await gesture.up();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(time, findsNothing);
        expect(titleOpacity(tester), 1);
        expect(tester.takeException(), isNull);
        semantics.dispose();
      }, skip: !sqliteAvailable);
    }

    testWidgets('artwork showing or setting off: unchanged', (tester) async {
      for (final (showLyrics, setting, wide) in [
        (false, true, false),
        (true, false, false),
        (false, true, true),
        (true, false, true),
      ]) {
        await _pump(
          tester,
          size: wide ? const Size(844, 390) : const Size(390, 844),
          compactWide: wide,
          showLyrics: showLyrics,
          largeSeekTime: setting,
          lyrics: _syncedLyrics,
        );
        await tester.pump(const Duration(seconds: 1));
        final gesture = await drag(tester);
        expect(time, findsNothing);
        expect(titleOpacity(tester), 1);
        await gesture.up();
        await tester.pumpWidget(const SizedBox());
      }
    }, skip: !sqliteAvailable);

    for (final (name, wide) in [('phone', false), ('mini player', true)]) {
      testWidgets('$name start-aligned title: the time starts with it', (
        tester,
      ) async {
        await _pump(
          tester,
          size: wide ? const Size(844, 390) : const Size(390, 844),
          compactWide: wide,
          miniPlayer: wide,
          titleAlign: wide ? 'center' : 'start',
          showLyrics: true,
          lyrics: _syncedLyrics,
        );
        await tester.pump(const Duration(seconds: 1));
        final gesture = await drag(tester);
        expect(
          tester.getTopLeft(time).dx,
          closeTo(tester.getTopLeft(block).dx, 0.5),
        );
        await gesture.up();
      }, skip: !sqliteAvailable);
    }

    testWidgets('lyrics closed mid-drag: time gone, title back', (
      tester,
    ) async {
      await _pump(tester, showLyrics: true, lyrics: _syncedLyrics);
      await tester.pump(const Duration(seconds: 1));
      final gesture = await drag(tester);
      expect(time, findsOneWidget);
      // A second finger: the first still holds the seek bar.
      await tester.tap(
        find.byKey(const ValueKey<String>('nowPlayingLyricsAction')),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(time, findsNothing);
      expect(titleOpacity(tester), 1);
      await gesture.up();
    }, skip: !sqliteAvailable);

    testWidgets('a cancelled drag and a song change bring the title back', (
      tester,
    ) async {
      final rig = await _pump(tester, showLyrics: true, lyrics: _syncedLyrics);
      await tester.pump(const Duration(seconds: 1));
      final cancelled = await drag(tester);
      await cancelled.cancel();
      await tester.pumpAndSettle();
      expect(time, findsNothing);
      expect(titleOpacity(tester), 1);

      await drag(tester);
      expect(time, findsOneWidget);
      rig.emit(_playback.copyWith(currentSongId: 'song-2', currentIndex: 1));
      await tester.pumpAndSettle();
      expect(time, findsNothing);
      expect(titleOpacity(tester), 1);
    }, skip: !sqliteAvailable);

    // On the widget alone: the whole screen under Reduce Motion trips the
    // info chip's zero-length AnimatedSize in this harness.
    testWidgets('reduce motion swaps without a fade', (tester) async {
      final scrub = ValueNotifier<NowPlayingScrub?>(null);
      addTearDown(scrub.dispose);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Center(
            child: NowPlayingSeekTime(
              scrub: scrub,
              enabled: true,
              child: const SizedBox(height: 80, child: Text('title')),
            ),
          ),
        ),
      );
      scrub.value = (target: const Duration(seconds: 3));
      await tester.pump();
      expect(tester.widget<AnimatedOpacity>(block).duration, Duration.zero);
      expect(time, findsOneWidget);
      scrub.value = null;
      await tester.pump();
      await tester.pump();
      expect(time, findsNothing);
    });

    testWidgets('a start-aligned block gets a start-aligned time', (
      tester,
    ) async {
      final scrub = ValueNotifier<NowPlayingScrub?>((
        target: const Duration(seconds: 3),
      ));
      addTearDown(scrub.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 300,
              child: NowPlayingSeekTime(
                scrub: scrub,
                enabled: true,
                startAligned: true,
                child: const SizedBox(height: 80),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(time).dx,
        tester.getTopLeft(find.byType(NowPlayingSeekTime)).dx,
      );
    });

    testWidgets('an hour-long time fits at large text', (tester) async {
      await _pump(
        tester,
        showLyrics: true,
        textScale: 2,
        size: const Size(360, 740),
        lyrics: _syncedLyrics,
        playback: _playback.copyWith(duration: const Duration(hours: 3)),
      );
      await tester.pump(const Duration(seconds: 1));
      final gesture = await drag(tester);
      expect(tester.widget<Text>(time).data, matches(r'^\d:\d\d:\d\d$'));
      final box = tester.getRect(block);
      final shown = tester.getRect(time);
      expect(shown.width, lessThanOrEqualTo(box.width + 0.5));
      expect(shown.height, lessThanOrEqualTo(box.height + 0.5));
      expect(tester.takeException(), isNull);
      await gesture.up();
    }, skip: !sqliteAvailable);
  });
}
