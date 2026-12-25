import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/lyrics_display_widget.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/desktop_playback_progress.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_actions.dart';
import 'package:navis/src/features/player/presentation/now_playing_backdrop.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_chip.dart';
import 'package:navis/src/features/player/presentation/now_playing_wide_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';
import 'package:navis/src/features/player/presentation/now_playing_seek_bar.dart';
import 'package:navis/src/features/player/presentation/playback_lyrics_content.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/features/player/presentation/now_playing_transport_controls.dart';

import '../../../../helpers/desktop_stage_harness.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

// N5a phase 1 (T3): the desktop Now Playing stage = `NowPlayingScreen` with
// `desktopStage: true`. A separate file from the adaptive test so that file
// stays green while `desktopStage` / `topBarTrailing` / `initialShowLyrics` do
// not exist; every test here is red until phase 2 adds them.
//
// Brief "Critique R1" override: the stage is always Side by side, the top bar
// carries the chevron at the start and cast + `topBarTrailing` at the end, and
// there is no vertical-drag collapse.

const _playback = stagePlayback;
const _radioStation = stageRadioStation;

Finder _key(String key) => find.byKey(ValueKey<String>(key));

final _quickToggle = find.byWidgetPredicate((w) {
  final key = w.key;
  return key is ValueKey<String> &&
      key.value.startsWith('nowPlayingQuickToggle-');
});

final _inlineLyrics = find.byWidgetPredicate((w) {
  final key = w.key;
  return key is ValueKey<String> && key.value.startsWith('inline-lyrics-');
});

bool get _skipN5c => !sqliteAvailable;

/// Synced lyrics: one line per 5 s, so the 42 s fixture position is line 8.
final _synced = LyricsList(
  structuredLyrics: [
    StructuredLyrics(
      synced: true,
      line: List.generate(
        60,
        (i) => LyricLine(start: i * 5000, value: 'Line $i'),
      ),
    ),
  ],
);

void main() {
  group('N5a desktop stage', () {
    // Records what the shell would read from the screen.
    var collapsed = 0;

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot playback = _playback,
      bool initialShowLyrics = false,
      bool cast = false,
      bool casting = false,
      String? layout,
      TextScaler? textScaler,
      TextDirection? direction,
      List<Widget> trailing = const <Widget>[],
      String? lyricsStyle,
      LyricsList? lyrics,
      bool lyricsFollowSeek = true,
    }) {
      collapsed = 0;
      return pumpDesktopStageScreen(
        tester,
        size,
        playback: playback,
        cast: cast,
        casting: casting,
        layout: layout,
        textScaler: textScaler,
        direction: direction,
        lyricsStyle: lyricsStyle,
        lyrics: lyrics,
        lyricsFollowSeek: lyricsFollowSeek,
        screen: NowPlayingScreen(
          wideEmbeddedMode: true,
          desktopStage: true,
          initialShowLyrics: initialShowLyrics,
          topBarTrailing: trailing,
          onCollapse: () => collapsed++,
        ),
      );
    }

    const stage = Size(1039, 800);
    final close = _key('nowPlayingCloseButton');
    final transport = find.byType(NowPlayingTransport);
    final seek = find.byType(NowPlayingSeekBar);
    final cover = find.byType(NowPlayingCover);
    final actions = find.byType(NowPlayingActionRow);
    final volume = _key('desktopMiniPlayerVolumeSlider');
    final castAction = _key('nowPlayingCastAction');
    final play = find.descendant(
      of: find.byTooltip('Pause'),
      matching: find.byType(FilledButton),
    );

    testWidgets('lyrics mode follows the drag, so no bubble repeats the line', (
      tester,
    ) async {
      await pump(tester, stage, initialShowLyrics: true, lyrics: _synced);
      int line() => tester
          .widget<LyricsDisplayWidget>(find.byType(LyricsDisplayWidget))
          .currentPosition
          .inSeconds;
      final played = line();
      final slider = _key('nowPlayingSeekSlider');
      final drag = await tester.startGesture(tester.getCenter(slider));
      await drag.moveBy(const Offset(150, 0));
      await tester.pump();
      await tester.pump();
      expect(line(), greaterThan(played));
      expect(_key('scrubLyricBubble'), findsNothing);
      expect(_key('scrubLyricLine'), findsNothing, reason: 'the cover veil');
      await drag.up();
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
    });

    testWidgets('the split panel shows the line once: the veil has the time '
        'only', (tester) async {
      await pumpDesktopStageScreen(
        tester,
        const Size(1280, 800),
        lyrics: _synced,
        screen: const NowPlayingScreen(wideEmbeddedMode: true),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(LyricsDisplayWidget), findsOneWidget);
      final drag = await tester.startGesture(
        tester.getCenter(_key('nowPlayingSeekSlider')),
      );
      await drag.moveBy(const Offset(30, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(_key('nowPlayingScrubTime'), findsOneWidget);
      expect(_key('scrubLyricLine'), findsNothing);
      await drag.up();
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
    });

    testWidgets('lyrics mode shows the lyric bubble over the seek thumb '
        'while dragging, no veil (#1422)', (tester) async {
      await pump(
        tester,
        stage,
        initialShowLyrics: true,
        lyrics: _synced,
        lyricsFollowSeek: false,
      );
      final bubble = find.byKey(const ValueKey<String>('scrubLyricBubble'));
      expect(bubble, findsNothing);
      final slider = _key('nowPlayingSeekSlider');
      final drag = await tester.startGesture(tester.getCenter(slider));
      await drag.moveBy(const Offset(30, 0));
      await tester.pump();
      await tester.pump();
      expect(bubble, findsOneWidget);
      expect(
        find.descendant(of: bubble, matching: find.textContaining('Line ')),
        findsOneWidget,
      );
      await drag.up();
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      expect(bubble, findsNothing);
    });

    // Large Seek Time: with no cover to veil, the title's place takes the
    // time, so a drag always shows exactly one.
    for (final (name, size, touch, setting, header, veil)
        in <(String, Size, bool, bool, bool, bool)>[
          ('header mode', const Size(900, 700), false, true, true, false),
          (
            'short touch tablet',
            const Size(1200, 450),
            true,
            true,
            true,
            false,
          ),
          ('cover', const Size(1280, 800), false, true, false, true),
          ('setting off', const Size(900, 700), false, false, false, false),
        ]) {
      testWidgets('one large seek time at most: $name', (tester) async {
        const screen = NowPlayingScreen(
          wideEmbeddedMode: true,
          desktopStage: true,
          initialShowLyrics: true,
        );
        await pumpDesktopStageScreen(
          tester,
          size,
          lyrics: _synced,
          largeSeekTime: setting,
          screen: touch
              ? AdaptiveContextScope(
                  adaptiveContext: resolveAdaptiveContext(
                    desktopRuntime: false,
                    viewportSize: size,
                    safePadding: EdgeInsets.zero,
                  ),
                  child: const NowPlayingScreen(
                    wideEmbeddedMode: true,
                    initialShowLyrics: true,
                  ),
                )
              : screen,
        );
        expect(_key('stageLyrics'), findsOneWidget);
        expect(cover, header || !setting ? findsNothing : findsOneWidget);
        final drag = await tester.startGesture(
          tester.getCenter(_key('nowPlayingSeekSlider')),
        );
        await drag.moveBy(const Offset(30, 0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        final large = _key('nowPlayingSeekTime');
        expect(large, header ? findsOneWidget : findsNothing);
        expect(
          _key('nowPlayingScrubTime'),
          veil ? findsOneWidget : findsNothing,
        );
        if (header) {
          final box = tester.getRect(_key('nowPlayingSeekTimeTitle'));
          expect(box.contains(tester.getCenter(large)), isTrue);
          expect(tester.getTopLeft(large).dx, closeTo(box.left, 1));
        }
        expect(tester.takeException(), isNull);
        await drag.up();
        await tester.pumpAndSettle(const Duration(milliseconds: 300));
        expect(large, findsNothing);
      }, skip: _skipN5c);
    }

    testWidgets('the lyrics-mode bubble and tail centre on the thumb at 50 % '
        '(#1422)', (tester) async {
      await pump(
        tester,
        stage,
        initialShowLyrics: true,
        lyrics: _synced,
        lyricsFollowSeek: false,
      );
      final slider = _key('nowPlayingSeekSlider');
      // Pressing the middle of the slider moves the thumb there.
      final press = await tester.startGesture(tester.getCenter(slider));
      await tester.pump();
      await tester.pump();
      final bubble = find.byKey(const ValueKey<String>('scrubLyricBubble'));
      final tail = find.byKey(const ValueKey<String>('scrubLyricBubbleTail'));
      expect(bubble, findsOneWidget);
      final centre = tester.getCenter(slider).dx;
      expect(tester.getCenter(bubble).dx, closeTo(centre, 2));
      expect(tester.getCenter(tail).dx, closeTo(centre, 2));
      await press.up();
      await tester.pumpAndSettle(const Duration(milliseconds: 300));
    });

    testWidgets('(a) chevron at the top start, no handle, cover left of the '
        'title and 439 px', (tester) async {
      await pump(tester, stage);
      expect(tester.takeException(), isNull);
      expect(close, findsOneWidget);
      final c = tester.getRect(close);
      expect(c.left, lessThan(80));
      expect(c.top, lessThan(60));
      expect(_key('nowPlayingHandle'), findsNothing);
      final art = tester.getRect(cover);
      expect(art.width, closeTo(439, 1));
      expect(art.height, closeTo(439, 1));
      expect(
        art.right,
        lessThan(tester.getRect(find.text('Midnight Drive')).left),
      );
    }, skip: !sqliteAvailable);

    testWidgets('(b) 7 transport slots span the column, Play on its axis', (
      tester,
    ) async {
      await pump(tester, stage);
      final t = tester.getRect(transport);
      final s = tester.getRect(seek);
      expect(t.left, closeTo(s.left, 1));
      expect(t.right, closeTo(s.right, 1));
      expect(t.width, closeTo(440, 1));
      expect(tester.getCenter(play).dx, closeTo((t.left + t.right) / 2, 1));
      // Slots 1..7: EQ, Mix, Previous, Play, Next, Repeat, Speed.
      final eq = tester.getRect(_key('nowPlayingEqualizerButton'));
      final speed = tester.getRect(_key('nowPlayingSpeedButton'));
      expect(eq.left, closeTo(t.left, 1));
      expect(speed.right, closeTo(t.right, 1));
      expect(find.byTooltip('Previous'), findsOneWidget);
      expect(find.byTooltip('Next'), findsOneWidget);
      expect(_key('nowPlayingMixButton'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(c) actions start at the column start, volume ends at its '
        'end', (tester) async {
      await pump(tester, stage);
      final t = tester.getRect(transport);
      expect(
        tester.getRect(_key('nowPlayingQueueAction')).left,
        closeTo(t.left, 1),
      );
      expect(volume, findsOneWidget);
      expect(tester.getRect(volume).right, closeTo(t.right, 1));
      expect(
        tester.getRect(volume).left,
        greaterThan(tester.getRect(_key('nowPlayingSettingsAction')).right),
      );
    }, skip: !sqliteAvailable);

    testWidgets('(d) casting: cast sits in the top bar, then topBarTrailing; '
        'none in the action row', (tester) async {
      await pump(
        tester,
        stage,
        casting: true,
        trailing: const <Widget>[
          SizedBox(key: ValueKey('trailA'), width: 40, height: 40),
          SizedBox(key: ValueKey('trailB'), width: 40, height: 40),
        ],
      );
      expect(castAction, findsOneWidget);
      expect(find.descendant(of: actions, matching: castAction), findsNothing);
      final cRect = tester.getRect(castAction);
      expect(cRect.top, lessThan(60));
      final a = tester.getRect(_key('trailA'));
      final b = tester.getRect(_key('trailB'));
      expect(cRect.right, lessThanOrEqualTo(a.left + 1));
      expect(a.right, lessThanOrEqualTo(b.left + 1));
      expect(b.right, closeTo(1039 - 8, 12));
      expect(a.top, lessThan(60));
    }, skip: !sqliteAvailable);

    testWidgets('(e) radio: no action row, the volume row spans the column', (
      tester,
    ) async {
      await pump(
        tester,
        stage,
        playback: _playback.copyWith(radioStation: _radioStation),
      );
      expect(tester.takeException(), isNull);
      expect(actions, findsNothing);
      expect(_key('nowPlayingCloseButton'), findsOneWidget);
      final t = tester.getRect(transport);
      final v = tester.getRect(volume);
      expect(v.left, closeTo(t.left, 1));
      expect(v.right, closeTo(t.right, 1));
    }, skip: !sqliteAvailable);

    // N5b flipped the coverFirst / upNext cases to per-form tests in
    // now_playing_desktop_stage_forms_test.dart; a value no form knows falls
    // back to the 1.6 default, Cover First (cover centred, as in (f1) there).
    testWidgets('(f) stored "garbage" renders Cover First', (tester) async {
      await pump(tester, stage, layout: 'garbage', cast: true);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(cover).center.dx, closeTo(stage.width / 2, 1));
      // One cast entry, in the top bar.
      expect(castAction, findsOneWidget);
      expect(tester.getRect(castAction).top, lessThan(60));
      expect(_key('nowPlayingCloseButton'), findsOneWidget);
    }, skip: !sqliteAvailable);

    // N5b (f10) pin: the Mini Player window (embedded, no stage) never reads
    // the stored layout on the desktop runtime: a stored coverFirst lays out
    // exactly like a stored classic.
    testWidgets('(f10) Mini Player embed with a stored coverFirst renders '
        'Classic', (tester) async {
      Future<(Rect, Rect)> rects(String layout) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 1));
        await pumpDesktopStageScreen(
          tester,
          stage,
          layout: layout,
          cast: true,
          screen: const NowPlayingScreen(wideEmbeddedMode: true),
        );
        expect(tester.takeException(), isNull);
        expect(_key('nowPlayingCoverFirstBand'), findsNothing);
        return (tester.getRect(cover), tester.getRect(transport));
      }

      expect(await rects('coverFirst'), await rects('classic'));
    }, skip: !sqliteAvailable);

    testWidgets('(h) a vertical drag never collapses the stage', (
      tester,
    ) async {
      await pump(tester, stage);
      expect(cover, findsOneWidget);
      await tester.drag(cover, const Offset(0, 200));
      await tester.pump(const Duration(seconds: 1));
      await tester.drag(find.text('Midnight Drive'), const Offset(0, 200));
      await tester.pump(const Duration(seconds: 1));
      expect(collapsed, 0);
      expect(cover, findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(i) text scale 2.0 at 727x544 renders without an exception', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(727, 544),
        textScaler: const TextScaler.linear(2),
      );
      expect(tester.takeException(), isNull);
      expect(close, findsOneWidget);
      expect(transport, findsOneWidget);
      expect(tester.getRect(cover).right, lessThanOrEqualTo(727));
      expect(tester.getRect(transport).right, lessThanOrEqualTo(727 + 1));
    }, skip: !sqliteAvailable);

    testWidgets('(i) RTL at 1039x744 mirrors the stage', (tester) async {
      await pump(
        tester,
        const Size(1039, 744),
        direction: TextDirection.rtl,
        trailing: const <Widget>[
          SizedBox(key: ValueKey('trailA'), width: 40, height: 40),
        ],
      );
      expect(tester.takeException(), isNull);
      expect(tester.getRect(close).right, greaterThan(1039 - 80));
      expect(tester.getRect(_key('trailA')).left, lessThan(80));
      expect(
        tester.getRect(cover).left,
        greaterThan(tester.getRect(transport).right),
      );
    }, skip: !sqliteAvailable);

    // The inline volume drives the cast device, mute included: the slider on
    // the Classic stage, the mute icon in the narrow lyrics strip.
    for (final iconOnly in const <bool>[false, true]) {
      testWidgets(
        '(v7) casting, ${iconOnly ? 'lyrics strip icon-only' : 'classic slider'}: '
        'the inline volume drives the device, mute included',
        (tester) async {
          final c = await pump(
            tester,
            iconOnly ? const Size(520, 800) : const Size(1280, 800),
            layout: 'classic',
            initialShowLyrics: iconOnly,
            casting: true,
          );
          await tester.pump(const Duration(milliseconds: 400));
          expect(tester.takeException(), isNull);
          final fake = c.read(castControllerProvider) as FakeCastController;
          expect(fake.session.volume, 0.4);
          expect(volume, findsOneWidget);
          expect(
            tester.widget(volume),
            iconOnly ? isA<IconButton>() : isA<SizedBox>(),
          );
          final mute = iconOnly
              ? volume
              : find
                    .descendant(of: volume, matching: find.byType(IconButton))
                    .first;
          await tester.tap(mute);
          await tester.pump();
          expect(fake.session.volume, 0);
        },
        skip: !sqliteAvailable,
      );
    }
  });
  // N5c phase 3 (T3): lyrics mode on the stage. Pump sizes are screen sizes
  // (body + the 56 px top bar). `_stageLyricsOn` is posted after the frame, so
  // `forceArtwork` and the JTM top-bar cast are read one `pump()` later.
  group('N5c lyrics mode', () {
    var collapsed = 0;
    bool Function()? interceptor;

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot playback = _playback,
      bool initialShowLyrics = false,
      bool cast = false,
      String? layout,
      String? lyricsStyle,
      LyricsList? lyrics,
      TextScaler? textScaler,
      TextDirection? direction,
      SongsTableData song = stageSong,
      List<Override> overrides = const <Override>[],
    }) {
      collapsed = 0;
      interceptor = null;
      return pumpDesktopStageScreen(
        tester,
        size,
        playback: playback,
        cast: cast,
        layout: layout,
        textScaler: textScaler,
        direction: direction,
        lyricsStyle: lyricsStyle,
        song: song,
        lyrics: lyrics ?? _synced,
        overrides: overrides,
        screen: NowPlayingScreen(
          wideEmbeddedMode: true,
          desktopStage: true,
          initialShowLyrics: initialShowLyrics,
          onCollapse: () => collapsed++,
          onBackInterceptorChanged: (handler, {release}) {
            if (handler != null) interceptor = handler;
          },
        ),
      );
    }

    // Bounded: the title marquee never settles (#569).
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> toggleLyrics(WidgetTester tester) async {
      await tester.tap(_key('nowPlayingLyricsAction'));
      await settle(tester);
    }

    final cover = find.byType(NowPlayingCover);
    final pane = _key('stageLyrics');
    final restBody = _key('stageRest');
    final strip = _key('stageLyricsStrip');
    bool forceArtwork(WidgetTester t) => t
        .widget<NowPlayingBackdrop>(find.byType(NowPlayingBackdrop))
        .forceArtwork;
    Rect restCover(Size body) => desktopStageRestCoverRect(body);

    testWidgets('(l1) Cover Stays 1040x744: cover 368 in place, lyrics x 472, '
        'one transport, strip at playerHeight', (tester) async {
      await pump(tester, const Size(1040, 800));
      final rest = tester.getRect(cover);
      await toggleLyrics(tester);
      expect(tester.takeException(), isNull);
      final c = tester.getRect(cover);
      expect(c.width, closeTo(368, 1));
      expect(c.topLeft, rest.topLeft);
      expect(
        tester.getRect(find.byType(PlaybackLyricsContent)).left,
        closeTo(472, 1),
      );
      expect(find.byType(NowPlayingTransport), findsOneWidget);
      expect(
        tester.getSize(strip).height,
        DesktopPlaybackProgress.playerHeight(tester.element(strip)),
      );
    }, skip: _skipN5c);

    testWidgets('(l2) Cover Stays 1680x1024: cover 600, lyrics width 860', (
      tester,
    ) async {
      await pump(tester, const Size(1680, 1080));
      await toggleLyrics(tester);
      expect(tester.getRect(cover).width, closeTo(600, 1));
      expect(
        tester.getSize(find.byType(PlaybackLyricsContent)).width,
        closeTo(860, 1),
      );
    }, skip: _skipN5c);

    // The title text's own box (a start-aligned title shrink-wraps), not the
    // block's.
    Rect titleText(WidgetTester t) => t.getRect(
      find.descendant(
        of: _key('nowPlayingTrackInfoSwitcher'),
        matching: find.text('Midnight Drive'),
      ),
    );

    testWidgets(
      '(l3) Cover Stays 888x720: header mode, no cover, title at 48',
      (tester) async {
        await pump(tester, const Size(888, 720));
        await toggleLyrics(tester);
        expect(cover, findsNothing);
        // C3: the title starts at the lyrics' left edge (the header at 48).
        final lyricsLeft = tester.getRect(find.byType(PlaybackLyricsContent));
        expect(titleText(tester).left, closeTo(48, 1));
        expect(titleText(tester).left, closeTo(lyricsLeft.left, 1));
        // No chip in header mode (it needs a cover).
        expect(find.byType(NowPlayingInfoChip), findsNothing);
      },
      skip: _skipN5c,
    );

    testWidgets('(l3b) Cover Stays 1040x744: title and chip start at the cover '
        'left', (tester) async {
      await pump(tester, const Size(1040, 800));
      await toggleLyrics(tester);
      final coverLeft = tester.getRect(cover).left;
      expect(titleText(tester).left, closeTo(coverLeft, 1));
      expect(
        tester.getRect(find.byType(NowPlayingInfoChip)).left,
        closeTo(coverLeft, 1),
      );
    }, skip: _skipN5c);

    testWidgets('(l3c) RTL: the title starts at the cover right', (
      tester,
    ) async {
      await pump(tester, const Size(1040, 800), direction: TextDirection.rtl);
      await toggleLyrics(tester);
      expect(titleText(tester).right, closeTo(tester.getRect(cover).right, 1));
    }, skip: _skipN5c);

    testWidgets('(l3d) a long title still scrolls start-aligned', (
      tester,
    ) async {
      final long =
          'A very long song title that cannot fit beside the cover ' * 2;
      await pump(
        tester,
        const Size(1040, 800),
        song: stageSong.copyWith(title: long),
      );
      await toggleLyrics(tester);
      // Past the start pause, mid-travel.
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
      final marquee = find.descendant(
        of: _key('nowPlayingTrackInfoSwitcher'),
        matching: find.byType(MarqueeText),
      );
      expect(
        tester.getRect(marquee.first).left,
        closeTo(tester.getRect(cover).left, 1),
      );
    }, skip: _skipN5c);

    testWidgets('(l4) Immersive 1040x744: no big cover, 48 thumb in an 80 '
        'strip, artwork backdrop, quick toggles in Settings', (tester) async {
      await pump(tester, const Size(1040, 800), lyricsStyle: 'immersive');
      await toggleLyrics(tester);
      await tester.pump();
      expect(forceArtwork(tester), isTrue);
      expect(
        tester.getSize(strip).height,
        DesktopPlaybackProgress.playerHeight(tester.element(strip)) + 8,
      );
      expect(
        tester.getSize(find.descendant(of: strip, matching: cover)).width,
        48,
      );
      await tester.tap(_key('nowPlayingSettingsAction'));
      await settle(tester);
      expect(_quickToggle, findsWidgets);
      await tester.tap(_key('nowPlayingSettingsAction'));
      await settle(tester);
      await toggleLyrics(tester);
      await tester.pump();
      expect(forceArtwork(tester), isFalse);
    }, skip: _skipN5c);

    for (final layout in const <String>['classic', 'coverFirst', 'upNext']) {
      testWidgets('(l5) stored $layout: one lyrics body, no Up Next peek, '
          'cast in the top bar', (tester) async {
        await pump(tester, const Size(1040, 800), layout: layout, cast: true);
        await toggleLyrics(tester);
        await tester.pump();
        expect(
          tester.getRect(cover).topLeft,
          restCover(const Size(1040, 744)).topLeft + const Offset(0, 56),
        );
        expect(find.byType(NowPlayingUpNextPeek), findsNothing);
        expect(_key('nowPlayingCastAction'), findsOneWidget);
      }, skip: _skipN5c);
    }

    testWidgets('(l6) the Lyrics action toggles both ways', (tester) async {
      await pump(tester, const Size(1040, 800));
      expect(pane, findsNothing);
      await toggleLyrics(tester);
      expect(pane, findsOneWidget);
      expect(restBody, findsNothing);
      await toggleLyrics(tester);
      expect(pane, findsNothing);
      expect(restBody, findsOneWidget);
    }, skip: _skipN5c);

    testWidgets('(g) initialShowLyrics shows lyrics mode, not inline lyrics; '
        'the interceptor returns to rest once, then declines', (tester) async {
      await pump(tester, const Size(1040, 800), initialShowLyrics: true);
      expect(pane, findsOneWidget);
      expect(_inlineLyrics, findsNothing);
      expect(interceptor!(), isTrue);
      await settle(tester);
      expect(pane, findsNothing);
      expect(interceptor!(), isFalse);
      expect(collapsed, 0);
    }, skip: _skipN5c);

    testWidgets('(l7) radio never shows lyrics mode', (tester) async {
      await pump(
        tester,
        const Size(1040, 800),
        initialShowLyrics: true,
        playback: _playback.copyWith(radioStation: _radioStation),
      );
      expect(pane, findsNothing);
      expect(restBody, findsOneWidget);
    }, skip: _skipN5c);

    testWidgets('(l8) reduced motion: one pump leaves one of rest or lyrics', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pump(tester, const Size(1040, 800));
      await tester.tap(_key('nowPlayingLyricsAction'));
      await tester.pump();
      await tester.pump();
      expect(pane, findsOneWidget);
      expect(restBody, findsNothing);
    }, skip: _skipN5c);

    for (final style in const <String>['coverStays', 'immersive']) {
      testWidgets('(l9) text 2.0 at 727x544 in $style: no exception', (
        tester,
      ) async {
        await pump(
          tester,
          const Size(727, 544),
          lyricsStyle: style,
          textScaler: const TextScaler.linear(2),
        );
        await toggleLyrics(tester);
        expect(tester.takeException(), isNull);
      }, skip: _skipN5c);
    }

    // Review fix 2 and 3: playback state changes while lyrics mode is on.
    void setPlayback(ProviderContainer c, PlaybackSnapshot p) =>
        c.read(nowPlayingTestPlaybackProvider.notifier).state = p;

    testWidgets('(l14) playback ends: lyrics mode drops to rest, the next '
        'song starts at rest, and Esc is not swallowed', (tester) async {
      final c = await pump(tester, const Size(1040, 800));
      await toggleLyrics(tester);
      expect(pane, findsOneWidget);
      setPlayback(c, const PlaybackSnapshot.idle());
      await settle(tester);
      expect(pane, findsNothing);
      expect(interceptor!(), isFalse);
      setPlayback(c, _playback);
      await settle(tester);
      expect(pane, findsNothing);
      expect(restBody, findsOneWidget);
    }, skip: _skipN5c);

    testWidgets('(l15) lyrics, then a radio, then a song again: rest, '
        'artwork not forced', (tester) async {
      final c = await pump(
        tester,
        const Size(1040, 800),
        lyricsStyle: 'immersive',
      );
      await toggleLyrics(tester);
      await tester.pump();
      expect(forceArtwork(tester), isTrue);
      setPlayback(c, _playback.copyWith(radioStation: _radioStation));
      await settle(tester);
      await tester.pump();
      expect(forceArtwork(tester), isFalse);
      setPlayback(c, _playback);
      await settle(tester);
      await tester.pump();
      expect(pane, findsNothing);
      expect(restBody, findsOneWidget);
      expect(forceArtwork(tester), isFalse);
    }, skip: _skipN5c);

    testWidgets('(l16) a song without lyrics: the message shows in the pane '
        'with the cover present', (tester) async {
      await pump(tester, const Size(1040, 800), lyrics: LyricsList());
      await toggleLyrics(tester);
      expect(pane, findsOneWidget);
      expect(cover, findsOneWidget);
      expect(
        find.descendant(
          of: pane,
          matching: find.text(
            AppLocalizations.of(tester.element(pane))!.lyricsNoneAvailable,
          ),
        ),
        findsOneWidget,
      );
    }, skip: _skipN5c);

    testWidgets('(l17) a song change keeps lyrics mode and the pane follows '
        'the new song', (tester) async {
      final c = await pump(tester, const Size(1040, 800));
      await toggleLyrics(tester);
      expect(_key('stage-lyrics-song:song-1'), findsOneWidget);
      setPlayback(
        c,
        _playback.copyWith(
          queueSongIds: const <String>['song-1', 'song-2'],
          currentSongId: 'song-2',
          currentIndex: 1,
        ),
      );
      await settle(tester);
      expect(pane, findsOneWidget);
      expect(_key('stage-lyrics-song:song-2'), findsOneWidget);
      expect(_key('stage-lyrics-song:song-1'), findsNothing);
    }, skip: _skipN5c);

    // Review fix 1: the strip never scales its buttons below a 40 px target;
    // narrow stages drop the volume slider to its icon and re-flow instead.
    for (final style in const <String>['coverStays', 'immersive']) {
      for (final w in const <double>[520, 680, 887, 1039]) {
        testWidgets(
          '(l13) $style stage $w: strip buttons keep their size (40 px, transport 32)',
          (tester) async {
            await pump(tester, Size(w, 800), lyricsStyle: style);
            await toggleLyrics(tester);
            expect(tester.takeException(), isNull);
            // The full volume slider keeps its 34 px mute (the player bar's);
            // the icon-only volume is a real 40 px target.
            final volume = _key('desktopMiniPlayerVolumeSlider');
            final sliderShown = tester.getSize(volume).width > 60;
            final small = <String>[];
            for (final b
                in find
                    .descendant(of: strip, matching: find.byType(IconButton))
                    .evaluate()) {
              final f = find.byWidget(b.widget);
              // The EQ and Speed quick buttons are the shared transport's own
              // 36 px ones (unscaled); not this strip's to resize.
              final shared = <Finder>[
                if (sliderShown) volume,
                _key('nowPlayingEqualizerButton'),
                _key('nowPlayingSpeedButton'),
              ];
              if (shared.any(
                (k) =>
                    find.descendant(of: k, matching: f).evaluate().isNotEmpty,
              )) {
                continue;
              }
              final r = tester.getRect(f);
              // The transport's own buttons keep their density-driven sizes
              // (down to 32 px high on a narrow row), but unscaled.
              final inTransport = find
                  .descendant(of: find.byType(NowPlayingTransport), matching: f)
                  .evaluate()
                  .isNotEmpty;
              final min = inTransport ? 32.0 : 40.0;
              // Wide strips keep their original 71/72 fit (goldens), 1.4%.
              final slack = w >= 916 ? 1.0 : 0.01;
              if (r.width < min - slack || r.height < min - slack) {
                small.add('$r');
              }
            }
            expect(small, isEmpty);
            final bounds = tester.getRect(strip);
            expect(bounds.width, w);
            for (final key in const <String>[
              'nowPlayingLyricsAction',
              'nowPlayingQueueAction',
              'nowPlayingSettingsAction',
            ]) {
              final r = tester.getRect(
                find.descendant(of: strip, matching: _key(key)),
              );
              expect(bounds.contains(r.center), isTrue, reason: key);
            }
          },
          skip: _skipN5c,
        );
      }
    }

    testWidgets('(l9) RTL 1039x744: the Cover Stays cover sits on the right', (
      tester,
    ) async {
      await pump(tester, const Size(1039, 800), direction: TextDirection.rtl);
      await toggleLyrics(tester);
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(cover).left,
        greaterThan(tester.getRect(find.byType(PlaybackLyricsContent)).right),
      );
    }, skip: _skipN5c);

    testWidgets('(l10) Fullscreen Mode Lyrics on: the stage enters lyrics '
        'mode and pushes no route', (tester) async {
      await pump(
        tester,
        const Size(1040, 800),
        overrides: <Override>[
          fullscreenModeLyricsProvider.overrideWithValue(true),
        ],
      );
      await toggleLyrics(tester);
      expect(pane, findsOneWidget);
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(find.byType(PlaybackLyricsContent), findsOneWidget);
      expect(
        Navigator.of(tester.element(find.byType(NowPlayingScreen))).canPop(),
        isFalse,
      );
    }, skip: _skipN5c);

    testWidgets('(l11) unsynced lyrics read as plain start-aligned text', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1040, 800),
        lyrics: LyricsList(value: 'plain words\nmore words'),
      );
      await toggleLyrics(tester);
      final text = tester.widget<Text>(find.textContaining('plain words'));
      expect(text.textAlign, TextAlign.start);
      expect(cover, findsOneWidget);
    }, skip: _skipN5c);

    for (final (size, body) in const <(Size, Size)>[
      (Size(1040, 800), Size(1040, 744)),
      (Size(1680, 1080), Size(1680, 1024)),
    ]) {
      testWidgets('(l12) the rendered Classic rest cover equals '
          'desktopStageRestCoverRect at ${body.width.toInt()}', (tester) async {
        await pump(tester, size);
        final want = restCover(body).shift(const Offset(0, 56));
        final got = tester.getRect(cover);
        expect(got.left, closeTo(want.left, 1));
        expect(got.top, closeTo(want.top, 1));
        expect(got.width, closeTo(want.width, 1));
      }, skip: _skipN5c);
    }
  });
}
