import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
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
    TextScaler? textScaler,
  }) {
    collapsed = 0;
    return pumpDesktopStageScreen(
      tester,
      size,
      layout: layout,
      playback: playback ?? _queued,
      cast: cast,
      textScaler: textScaler,
      overrides: [queueProvider.overrideWith(() => _Queue(_ids))],
      screen: NowPlayingScreen(
        wideEmbeddedMode: true,
        desktopStage: true,
        upNextHidden: upNextHidden,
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

    testWidgets('(f5) justTheMusic at 1040x744: minimal, cast in the row, '
        'volume present', (tester) async {
      await pump(tester, const Size(1040, 744), 'justTheMusic', cast: true);
      expect(tester.takeException(), isNull);
      expect(eq, findsNothing);
      expect(_key('nowPlayingMixButton'), findsNothing);
      expect(_key('nowPlayingSpeedButton'), findsNothing);
      expect(_key('nowPlayingLikeAction'), findsOneWidget);
      expect(volume, findsOneWidget);
      // The row's cast is a bare CastButton; the top bar's carries the
      // `nowPlayingCastAction` key.
      expect(_key('nowPlayingCastAction'), findsNothing);
      final cast = find.byType(CastButton);
      expect(cast, findsOneWidget);
      expect(
        tester.getRect(cast).top,
        greaterThan(tester.getRect(cover).bottom - 1),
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
}
