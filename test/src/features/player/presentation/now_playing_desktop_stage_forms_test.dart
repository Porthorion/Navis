import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/player/presentation/now_playing_actions.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/now_playing_transport_controls.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';

import '../../../../helpers/desktop_stage_harness.dart';
import '../../../../helpers/test_database.dart';

// N5b T3: the desktop stage renders the stored `nowPlayingLayout` as Side by
// side, Backdrop, three columns or minimal. Red until phase 2 adds
// `NowPlayingScreen.upNextHidden` and the forms (this file does not compile
// before that, hence the library-level tag). The N5a Side by side tests stay in
// now_playing_desktop_stage_test.dart.

class _Queue extends QueueController {
  _Queue(this.ids);

  final List<String> ids;

  @override
  List<String> build() => ids;
}

final _ids = <String>[for (var i = 1; i <= 12; i++) 'song-$i'];
final _queued = stagePlayback.copyWith(queueSongIds: _ids);

Finder _key(String key) => find.byKey(ValueKey<String>(key));

final _rows = find.byWidgetPredicate((w) {
  final key = w.key;
  return key is ValueKey<String> &&
      key.value.startsWith('nowPlayingUpNextRow-');
});

void main() {
  var collapsed = 0;

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Size size,
    String layout, {
    PlaybackSnapshot? playback,
    bool upNextHidden = false,
    bool cast = false,
    bool casting = false,
    bool eqSupported = true,
    TextDirection? direction,
    List<Widget> topBarTrailing = const <Widget>[],
    TextScaler? textScaler,
  }) {
    collapsed = 0;
    return pumpDesktopStageScreen(
      tester,
      size,
      layout: layout,
      playback: playback ?? _queued,
      cast: cast,
      casting: casting,
      direction: direction,
      textScaler: textScaler,
      eqCapabilities: eqSupported
          ? EqCapabilities.available
          : EqCapabilities.unavailable,
      overrides: [queueProvider.overrideWith(() => _Queue(_ids))],
      screen: NowPlayingScreen(
        wideEmbeddedMode: true,
        desktopStage: true,
        upNextHidden: upNextHidden,
        topBarTrailing: topBarTrailing,
        onCollapse: () => collapsed++,
      ),
    );
  }

  final cover = find.byType(NowPlayingCover);
  final transport = find.byType(NowPlayingTransport);
  final peek = find.byType(NowPlayingUpNextPeek);
  final title = find.text('Midnight Drive');
  final eq = _key('nowPlayingEqualizerButton');
  final volume = _key('desktopMiniPlayerVolumeSlider');

  group('N5b desktop stage forms', () {
    testWidgets('(f1) coverFirst at 1040x744: Backdrop, cover centred, title '
        'below it', (tester) async {
      const size = Size(1040, 744);
      await pump(tester, size, 'coverFirst');
      expect(tester.takeException(), isNull);
      final art = tester.getRect(cover);
      expect(art.center.dx, closeTo(size.width / 2, 1));
      expect(tester.getRect(title).top, greaterThanOrEqualTo(art.bottom - 1));
      expect(tester.getRect(transport).center.dx, closeTo(size.width / 2, 1));
      expect(volume, findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(f2) upNext at 1680x1024: three columns, the list on the '
        'right', (tester) async {
      const size = Size(1680, 1024);
      await pump(tester, size, 'upNext');
      expect(tester.takeException(), isNull);
      expect(peek, findsOneWidget);
      final art = tester.getRect(cover);
      final t = tester.getRect(transport);
      final list = tester.getRect(peek);
      expect(art.right, lessThan(t.left));
      expect(t.left - art.right, closeTo(56, 1));
      expect(t.width, closeTo(440, 1));
      expect(list.left, greaterThanOrEqualTo(t.right + 56 - 1));
      expect(list.width, closeTo(400, 1));
      expect(
        art.width + 56 + 440 + 56 + 400,
        lessThanOrEqualTo(size.width + 0.001),
      );
    }, skip: !sqliteAvailable);

    testWidgets('(f3) upNext at 1040x744: Side by side, the list folded '
        'under the controls, 6 rows at most', (tester) async {
      await pump(tester, const Size(1040, 744), 'upNext');
      expect(tester.takeException(), isNull);
      expect(peek, findsOneWidget);
      expect(
        tester.getRect(cover).right,
        lessThan(tester.getRect(transport).left),
      );
      expect(
        tester.getRect(peek).top,
        greaterThanOrEqualTo(tester.getRect(transport).bottom - 1),
      );
      expect(_rows.evaluate().length, inInclusiveRange(1, 6));
    }, skip: !sqliteAvailable);

    testWidgets('(f4) upNext at 1680x1024 with upNextHidden: no list, Side '
        'by side', (tester) async {
      await pump(tester, const Size(1680, 1024), 'upNext', upNextHidden: true);
      expect(tester.takeException(), isNull);
      expect(peek, findsNothing);
      expect(
        tester.getRect(cover).right,
        lessThan(tester.getRect(transport).left),
      );
    }, skip: !sqliteAvailable);

    testWidgets('(f5) justTheMusic at 1040x744: minimal, cast in the top bar '
        '(NP-o2), the volume ends the action row', (tester) async {
      await pump(tester, const Size(1040, 744), 'justTheMusic', cast: true);
      expect(tester.takeException(), isNull);
      expect(eq, findsNothing);
      expect(_key('nowPlayingMixButton'), findsNothing);
      expect(_key('nowPlayingSpeedButton'), findsNothing);
      expect(_key('nowPlayingLikeAction'), findsOneWidget);
      expect(volume, findsOneWidget);
      // Q9: the top bar's cast (keyed) is the only one; none in the row.
      expect(_key('nowPlayingCastAction'), findsOneWidget);
      expect(find.byType(CastButton), findsOneWidget);
      expect(tester.getRect(_key('nowPlayingCastAction')).top, lessThan(60));
      expect(
        tester.getRect(volume).center.dy,
        closeTo(tester.getRect(_key('nowPlayingLyricsAction')).center.dy, 1),
      );
    }, skip: !sqliteAvailable);

    testWidgets('(f6) justTheMusic: a vertical drag does not collapse', (
      tester,
    ) async {
      await pump(tester, const Size(1040, 744), 'justTheMusic');
      expect(eq, findsNothing);
      await tester.drag(cover, const Offset(0, 200));
      await tester.pump(const Duration(seconds: 1));
      expect(collapsed, 0);
    }, skip: !sqliteAvailable);

    testWidgets('(f7) radio + upNext at 1680: no list, Side by side', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1680, 1024),
        'upNext',
        playback: _queued.copyWith(radioStation: stageRadioStation),
      );
      expect(tester.takeException(), isNull);
      expect(peek, findsNothing);
      expect(
        tester.getRect(cover).right,
        lessThan(tester.getRect(transport).left),
      );
    }, skip: !sqliteAvailable);

    testWidgets('(f8) classic at 680x744: stacked, cover above the title', (
      tester,
    ) async {
      await pump(tester, const Size(680, 744), 'classic');
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(title).top,
        greaterThanOrEqualTo(tester.getRect(cover).bottom - 1),
      );
    }, skip: !sqliteAvailable);

    // The radio quiet row (EQ + cast) once overflowed by 4 px at the end.
    for (final cast in const <bool>[false, true]) {
      testWidgets('(f10) justTheMusic radio, EQ supported, cast $cast at '
          '1280x800: the quiet row fits', (tester) async {
        await pump(
          tester,
          const Size(1280, 800),
          'justTheMusic',
          cast: cast,
          playback: _queued.copyWith(radioStation: stageRadioStation),
        );
        expect(tester.takeException(), isNull);
        expect(eq, findsOneWidget);
      }, skip: !sqliteAvailable);
    }

    // 727 < 860: Classic, Backdrop and upNext all stack; minimal has no EQ.
    for (final layout in const <String>[
      'classic',
      'coverFirst',
      'upNext',
      'justTheMusic',
    ]) {
      testWidgets('(f9) $layout at text scale 2.0, 727x544: no exception', (
        tester,
      ) async {
        await pump(
          tester,
          const Size(727, 544),
          layout,
          textScaler: const TextScaler.linear(2),
        );
        expect(tester.takeException(), isNull);
        expect(transport, findsOneWidget);
        if (layout == 'justTheMusic') {
          expect(eq, findsNothing);
        } else {
          expect(
            tester.getRect(title).top,
            greaterThanOrEqualTo(tester.getRect(cover).bottom - 1),
          );
        }
      }, skip: !sqliteAvailable);
    }
  });
  // NP-o2 (Q9, Q10): the minimal stage keeps cast in the top bar, leftmost of
  // [Cast, panel, mini], and the volume ends the centred quiet cluster.
  group('NP-o2 minimal stage cast and inline volume', () {
    const trailing = <Widget>[
      IconButton(
        key: ValueKey<String>('desktopStageSidePanelButton'),
        onPressed: null,
        icon: Icon(Icons.view_sidebar_outlined),
      ),
      IconButton(
        key: ValueKey<String>('desktopStageMiniPlayerButton'),
        onPressed: null,
        icon: Icon(Icons.picture_in_picture_alt_rounded),
      ),
    ];
    final castAction = find.byType(NowPlayingCastAction);
    final panel = _key('desktopStageSidePanelButton');
    final mini = _key('desktopStageMiniPlayerButton');
    final lyrics = _key('nowPlayingLyricsAction');
    final queue = _key('nowPlayingQueueAction');
    final settings = _key('nowPlayingSettingsAction');
    final castInRow = find.descendant(
      of: find.byType(NowPlayingActionRow),
      matching: find.byType(CastButton),
    );

    for (final layout in const <String>['justTheMusic', 'coverFirst']) {
      testWidgets('(c1) $layout: Cast, panel, mini in one top-right row, '
          'none in the action row', (tester) async {
        await pump(
          tester,
          const Size(1280, 800),
          layout,
          cast: true,
          topBarTrailing: trailing,
        );
        expect(tester.takeException(), isNull);
        expect(castAction, findsOneWidget);
        expect(castInRow, findsNothing);
        final c = tester.getRect(castAction);
        final p = tester.getRect(panel);
        final m = tester.getRect(mini);
        expect(c.right, lessThanOrEqualTo(p.left + 1));
        expect(p.right, lessThanOrEqualTo(m.left + 1));
        expect(c.center.dy, closeTo(p.center.dy, 1));
        expect(p.center.dy, closeTo(m.center.dy, 1));
        expect(c.top, lessThan(60));
      }, skip: !sqliteAvailable);

      testWidgets('(c2) $layout, casting off: no cast anywhere, the panel '
          'button is leftmost', (tester) async {
        await pump(
          tester,
          const Size(1280, 800),
          layout,
          topBarTrailing: trailing,
        );
        expect(castAction, findsNothing);
        expect(castInRow, findsNothing);
        expect(
          tester.getRect(panel).right,
          lessThanOrEqualTo(tester.getRect(mini).left + 1),
        );
        // Flush with the end edge (8 dp inset, mini after the panel).
        expect(tester.getRect(mini).right, closeTo(1280 - 8, 12));
      }, skip: !sqliteAvailable);
    }

    testWidgets('(c3) the top bar comes first in the tab order: Cast before '
        'the panel and mini buttons before the body', (tester) async {
      await pump(
        tester,
        const Size(1280, 800),
        'justTheMusic',
        cast: true,
        topBarTrailing: trailing,
      );
      final order = <Finder>[castAction, panel, mini, queue];
      // Reading order: the same y then increasing x, then the body below.
      final tops = [for (final f in order) tester.getRect(f).center];
      expect(tops[0].dx, lessThan(tops[1].dx));
      expect(tops[1].dx, lessThan(tops[2].dx));
      expect(tops[2].dy, lessThan(tops[3].dy));
    }, skip: !sqliteAvailable);

    testWidgets('(v1) 1280x800: the volume ends the row of Lyrics, 156 wide, '
        'the cluster centred, no full-width volume row', (tester) async {
      await pump(tester, const Size(1280, 800), 'justTheMusic', cast: true);
      expect(tester.takeException(), isNull);
      final v = tester.getRect(volume);
      expect(v.width, closeTo(156, 0.5));
      expect(v.height, closeTo(44, 0.5));
      expect(v.center.dy, closeTo(tester.getRect(lyrics).center.dy, 1));
      expect(v.left, greaterThan(tester.getRect(settings).right));
      final cluster = tester.getRect(queue).left;
      expect((cluster + v.right) / 2, closeTo(1280 / 2, 1));
      // Not the old full-width row under the actions.
      expect(v.width, lessThan(200));
    }, skip: !sqliteAvailable);

    // 800 wide, and 560 (an 800 window less a 240 sidebar): the column is
    // min(560, stage - 96), still wide enough for the whole cluster.
    for (final w in const <double>[800, 560]) {
      testWidgets('(v2) ${w.toInt()}x600 stage: no overflow, the cluster '
          'centred', (tester) async {
        await pump(tester, Size(w, 600), 'justTheMusic');
        expect(tester.takeException(), isNull);
        final v = tester.getRect(volume);
        expect(v.width, closeTo(156, 0.5));
        expect(tester.widget(volume), isNot(isA<IconButton>()));
        expect((tester.getRect(queue).left + v.right) / 2, closeTo(w / 2, 1));
        expect(v.center.dy, closeTo(tester.getRect(lyrics).center.dy, 1));
      }, skip: !sqliteAvailable);
    }

    // 470 gives a 374 px column: the transport fits (it needs ~360) but the
    // three buttons, two gaps and the 156 px volume (396) do not.
    testWidgets('(v3) a narrow column (stage 470): the icon-only mute '
        'button, no slider', (tester) async {
      await pump(tester, const Size(470, 700), 'justTheMusic');
      expect(tester.takeException(), isNull);
      expect(volume, findsOneWidget);
      expect(tester.widget(volume), isA<IconButton>());
      expect(
        find.descendant(of: volume, matching: find.byType(Slider)),
        findsNothing,
      );
      expect(
        tester.getRect(volume).center.dy,
        closeTo(tester.getRect(lyrics).center.dy, 1),
      );
    }, skip: !sqliteAvailable);

    testWidgets('(v4) RTL: the cluster mirrors, the volume at the end', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1280, 800),
        'justTheMusic',
        direction: TextDirection.rtl,
      );
      expect(tester.takeException(), isNull);
      final v = tester.getRect(volume);
      expect(v.right, lessThan(tester.getRect(settings).left));
      expect(v.center.dy, closeTo(tester.getRect(lyrics).center.dy, 1));
    }, skip: !sqliteAvailable);

    testWidgets('(v5) radio minimal: EQ then volume in one row, no overflow', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1280, 800),
        'justTheMusic',
        playback: _queued.copyWith(radioStation: stageRadioStation),
      );
      expect(tester.takeException(), isNull);
      expect(eq, findsOneWidget);
      expect(volume, findsOneWidget);
      expect(
        tester.getRect(volume).center.dy,
        closeTo(tester.getRect(eq).center.dy, 1),
      );
      expect(
        tester.getRect(volume).left,
        greaterThan(tester.getRect(eq).right),
      );
    }, skip: !sqliteAvailable);

    testWidgets('(v6) radio minimal with EQ unsupported: the volume still '
        'shows, centred', (tester) async {
      await pump(
        tester,
        const Size(1280, 800),
        'justTheMusic',
        eqSupported: false,
        playback: _queued.copyWith(radioStation: stageRadioStation),
      );
      expect(tester.takeException(), isNull);
      expect(eq, findsNothing);
      expect(volume, findsOneWidget);
      expect(tester.getRect(volume).center.dx, closeTo(640, 1));
    }, skip: !sqliteAvailable);

    for (final iconOnly in const <bool>[false, true]) {
      testWidgets('(v7) casting, ${iconOnly ? 'icon-only' : 'slider'}: the '
          'inline volume drives the device, mute included', (tester) async {
        final c = await pump(
          tester,
          iconOnly ? const Size(470, 700) : const Size(1280, 800),
          'justTheMusic',
          casting: true,
        );
        expect(tester.takeException(), isNull);
        final fake = c.read(castControllerProvider) as FakeCastController;
        expect(fake.session.volume, 0.4);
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
        // The top bar's cast icon glows and names no device; the row has none.
        expect(castInRow, findsNothing);
        expect(
          find.descendant(of: castAction, matching: find.byType(Text)),
          findsNothing,
        );
        expect(
          find.descendant(
            of: castAction,
            matching: find.byKey(const ValueKey<String>('castGlowIcon')),
          ),
          findsOneWidget,
        );
      }, skip: !sqliteAvailable);
    }
  });
}
