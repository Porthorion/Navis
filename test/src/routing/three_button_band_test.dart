// Android 3-button navigation: a page-colour band behind the system buttons
// under the Floating bar (#1406). Gesture navigation keeps no band.
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/routing/shell_nav_bar.dart';

import '../../helpers/dock_shell_harness.dart';

const _phone = Size(390, 844);
const _bandKey = ValueKey<String>('threeButtonBand');

Color _pageColor(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(HomeScreen).first))
        .scaffoldBackgroundColor;

void main() {
  group('threeButtonBandHeight', () {
    // Real readings (Android 15/16, logical px): the OS navigation bar inset
    // and Flutter's systemGestureInsets.bottom, which includes the mandatory
    // system gestures, so it is 48 in 3-button and 2-button modes alike.
    for (final (label, platform, view, expected)
        in <(String, TargetPlatform, double, double)>[
          (
            '3-button navigation (bar 48, gesture inset 48)',
            TargetPlatform.android,
            48,
            48,
          ),
          ('3-button navigation, 40 dp bar', TargetPlatform.android, 40, 40),
          (
            '2-button navigation (bar 24, gesture inset 48)',
            TargetPlatform.android,
            24,
            0,
          ),
          (
            'gesture navigation (handle 24, gesture inset 32)',
            TargetPlatform.android,
            24,
            0,
          ),
          ('no inset', TargetPlatform.android, 0, 0),
          ('iOS home bar', TargetPlatform.iOS, 48, 0),
          ('desktop', TargetPlatform.linux, 48, 0),
        ]) {
      test('$label: band $expected', () {
        expect(
          threeButtonBandHeight(platform: platform, viewPaddingBottom: view),
          expected,
        );
      });
    }
  });

  for (final dark in [true, false]) {
    final mode = dark ? 'dark' : 'light';
    for (final playing in [false, true]) {
      testDockApp(
        '3-button ($mode, ${playing ? 'player' : 'idle'}): page-colour band '
        'at the bottom, capsule above it',
        (tester) async {
          tester.platformDispatcher.platformBrightnessTestValue = dark
              ? Brightness.dark
              : Brightness.light;
          addTearDown(
            tester.platformDispatcher.clearPlatformBrightnessTestValue,
          );
          await pumpDockShell(
            tester,
            _phone,
            padding: const EdgeInsets.only(bottom: 48),
            gestureBottom: 48,
            playback: playing ? dockPlaying : null,
          );
          final band = find.byKey(_bandKey);
          expect(band, findsOneWidget);
          final rect = tester.getRect(band);
          expect(rect.bottom, _phone.height);
          expect(rect.height, 48);
          expect(rect.width, _phone.width);
          final fill = tester.widget<ColoredBox>(
            find.descendant(of: band, matching: find.byType(ColoredBox)),
          );
          expect(fill.color, _pageColor(tester));
          // The capsule floats above the band, not into it.
          expect(
            tester.getRect(find.byType(NavigationBar)).bottom,
            lessThanOrEqualTo(rect.top),
          );
        },
      );
    }
  }

  testDockApp('3-button: the page still runs behind the capsule', (
    tester,
  ) async {
    await pumpDockShell(
      tester,
      _phone,
      padding: const EdgeInsets.only(bottom: 48),
      gestureBottom: 48,
    );
    expect(tester.getRect(find.byType(HomeScreen).first).bottom, _phone.height);
  });

  testDockApp('2-button navigation: no band', (tester) async {
    await pumpDockShell(
      tester,
      _phone,
      padding: const EdgeInsets.only(bottom: 24),
      gestureBottom: 48,
    );
    expect(find.byKey(_bandKey), findsNothing);
  });

  testDockApp('gesture navigation: no band', (tester) async {
    await pumpDockShell(
      tester,
      _phone,
      padding: const EdgeInsets.only(bottom: 24),
      gestureBottom: 32,
    );
    expect(find.byKey(_bandKey), findsNothing);
  });

  for (final labels in ['labels', 'icons']) {
    testDockApp('3-button, Docked $labels bar shown: it covers the band', (
      tester,
    ) async {
      await pumpDockShell(
        tester,
        _phone,
        padding: const EdgeInsets.only(bottom: 48),
        gestureBottom: 48,
        navStyle: 'docked',
        navLabels: labels,
        playback: null,
      );
      final band = tester.getRect(find.byKey(_bandKey));
      expect(band.height, 48);
      // The opaque bar spans the inset, so nothing changes while it shows.
      final bar = tester.getRect(find.byType(NavigationBar));
      expect(bar.bottom, _phone.height);
      expect(bar.top, lessThanOrEqualTo(band.top));
    });
  }

  testDockApp('3-button: the band leaves with the keyboard', (tester) async {
    await pumpDockShell(
      tester,
      _phone,
      padding: const EdgeInsets.only(bottom: 48),
      gestureBottom: 48,
    );
    expect(find.byKey(_bandKey), findsOneWidget);
    setDockInsets(tester, const EdgeInsets.only(bottom: 48), 300);
    await tester.pump();
    await settleDock(tester, 8);
    expect(
      find.descendant(
        of: find.byKey(_bandKey),
        matching: find.byType(ColoredBox),
      ),
      findsNothing,
    );
  });

  group('Hide on Scroll tucks the bar', () {
    Future<Finder> pushList(WidgetTester tester) async {
      Navigator.of(tester.element(find.byType(HomeScreen).first)).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: ListView(
              children: <Widget>[
                for (var i = 0; i < 30; i++) ListTile(title: Text('row $i')),
              ],
            ),
          ),
        ),
      );
      await settleDock(tester, 8);
      return find.byType(ListView).last;
    }

    Future<void> tuck(WidgetTester tester) async {
      await tester.drag(await pushList(tester), const Offset(0, -300));
      await settleDock(tester, 6);
    }

    Finder fill() => find.descendant(
      of: find.byKey(_bandKey),
      matching: find.byType(ColoredBox),
    );

    for (final navStyle in ['docked', 'floating']) {
      testDockApp('$navStyle: band holds while the bar is tucked', (
        tester,
      ) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: const EdgeInsets.only(bottom: 48),
          gestureBottom: 48,
          navStyle: navStyle,
          playback: null,
          hideOnScroll: true,
        );
        await tuck(tester);
        // The bar is out of sight; the band is what the buttons sit on.
        final bar = tester.widget<Opacity>(
          find
              .ancestor(
                of: find.byType(ShellNavBar),
                matching: find.byType(Opacity),
              )
              .first,
        );
        expect(bar.opacity, 0);
        expect(tester.getRect(find.byKey(_bandKey)).bottom, _phone.height);
        expect(tester.getSize(find.byKey(_bandKey)).height, 48);
        expect(fill(), findsOneWidget);
      });
    }

    testDockApp('docked + capsule, tucked: band behind the strip', (
      tester,
    ) async {
      await pumpDockShell(
        tester,
        _phone,
        padding: const EdgeInsets.only(bottom: 48),
        gestureBottom: 48,
        style: 'docked',
        hideOnScroll: true,
      );
      await tuck(tester);
      expect(tester.getRect(find.byKey(_bandKey)).bottom, _phone.height);
      expect(fill(), findsOneWidget);
    });

    // Docked bar + floating card: the tuck gives up the bar, never the system
    // inset under it, so the card stays off the buttons.
    for (final style in ['floating', 'compact']) {
      for (final (label, inset, gesture) in <(String, double, double)>[
        ('3-button', 48, 48),
        ('gesture', 24, 32),
        ('no inset', 0, 0),
      ]) {
        testDockApp('docked bar + $style card, $label, tucked: card rests '
            'above the system inset with its halo', (tester) async {
          final container = await pumpDockShell(
            tester,
            _phone,
            padding: EdgeInsets.only(bottom: inset),
            gestureBottom: gesture,
            style: style,
            navStyle: 'docked',
            hideOnScroll: true,
          );
          Rect card() => tester.getRect(find.byType(MiniDockCard).first);
          Rect halo() =>
              tester.getRect(find.byKey(const ValueKey<String>('dockHalo')));
          void expectAligned() {
            expect(halo().bottom, moreOrLessEquals(card().bottom));
            expect(halo().top, moreOrLessEquals(card().top));
          }

          final list = await pushList(tester);
          final shown = card();
          final gap =
              tester.getRect(find.byType(NavigationBar)).top - shown.bottom;
          expectAligned();

          await tester.drag(list, const Offset(0, -300));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 80));
          expect(card().bottom, greaterThan(shown.bottom));
          expect(card().bottom, lessThan(_phone.height - inset - gap));
          expectAligned();
          await settleDock(tester, 6);
          expect(card().bottom, moreOrLessEquals(_phone.height - inset - gap));
          expectAligned();

          AppNoticeScope.maybeOf(tester.element(find.byType(Scaffold).first))!
              .show(message: 'Saved', duration: const Duration(seconds: 30));
          await settleDock(tester, 6);
          final pill = find.byKey(const ValueKey<String>('appNoticePill'));
          expect(tester.getRect(pill).bottom, moreOrLessEquals(card().top - 8));

          await tester.drag(list, const Offset(0, 300));
          await settleDock(tester, 6);
          expect(card(), shown);
          expectAligned();

          // Opening Now Playing while tucked brings the bar back.
          await tester.drag(list, const Offset(0, -300));
          await settleDock(tester, 6);
          container.read(playerOverlayStackProvider.notifier).expand();
          await settleDock(tester, 12);
          container.read(playerOverlayStackProvider.notifier).collapse();
          await settleDock(tester, 12);
          expect(card(), shown);
        });
      }
    }

    // Settings draws one card around its field and the mini player.
    testDockApp('docked bar + card, tucked: the shared page card stays around '
        'the mini player', (tester) async {
      await pumpDockShell(
        tester,
        _phone,
        padding: const EdgeInsets.only(bottom: 48),
        gestureBottom: 48,
        navStyle: 'docked',
        hideOnScroll: true,
      );
      GoRouter.of(tester.element(find.byType(Scaffold).first))
          .go(AppRoutes.settings);
      await settleDock(tester, 15);
      Rect mini() => tester.getRect(
        find.descendant(
          of: find.byType(ExpandablePlayerSheet),
          matching: find.byType(MiniDockCard),
        ),
      );
      Rect page() =>
          tester.getRect(find.byKey(const ValueKey<String>('dockFieldCard')));
      final shown = page();
      expect(shown.bottom, moreOrLessEquals(mini().bottom));

      final list = find.byType(Scrollable).first;
      await tester.drag(list, const Offset(0, -300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(page().bottom, moreOrLessEquals(mini().bottom));
      await settleDock(tester, 6);
      expect(page().bottom, greaterThan(shown.bottom));
      expect(page().bottom, moreOrLessEquals(mini().bottom));

      await tester.drag(list, const Offset(0, 300));
      await settleDock(tester, 6);
      expect(page(), shown);
    });

    testDockApp('docked bar + card, tucked, keyboard up: the notice rests '
        'where it does with the bar shown', (tester) async {
      Future<double> noticeBottom() async {
        setDockInsets(tester, const EdgeInsets.only(bottom: 48), 300);
        await settleDock(tester, 8);
        AppNoticeScope.maybeOf(tester.element(find.byType(Scaffold).first))!
            .show(message: 'Saved', duration: const Duration(seconds: 30));
        await settleDock(tester, 6);
        return tester
            .getRect(find.byKey(const ValueKey<String>('appNoticePill')))
            .bottom;
      }

      Future<Finder> pump() async {
        await pumpDockShell(
          tester,
          _phone,
          padding: const EdgeInsets.only(bottom: 48),
          gestureBottom: 48,
          navStyle: 'docked',
          hideOnScroll: true,
        );
        return pushList(tester);
      }

      await pump();
      final shown = await noticeBottom();
      await tester.pumpWidget(const SizedBox.shrink());
      setDockInsets(tester, const EdgeInsets.only(bottom: 48), 0);
      await tester.drag(await pump(), const Offset(0, -300));
      await settleDock(tester, 6);
      expect(await noticeBottom(), moreOrLessEquals(shown));
    });
  });

  testDockApp('Now Playing expanded covers the band', (tester) async {
    final container = await pumpDockShell(
      tester,
      _phone,
      padding: const EdgeInsets.only(bottom: 48),
      gestureBottom: 48,
    );
    container.read(playerOverlayStackProvider.notifier).expand();
    await settleDock(tester, 12);
    final band = tester.getRect(find.byKey(_bandKey));
    final sheet = tester.getRect(find.byType(ExpandablePlayerSheet));
    expect(sheet.contains(band.center), isTrue);
    expect(sheet.bottom, greaterThanOrEqualTo(band.bottom));
    // Painted below the sheet: the band comes first in the body stack.
    final stack = tester.widget<Stack>(
      find
          .ancestor(of: find.byKey(_bandKey), matching: find.byType(Stack))
          .first,
    );
    final order = stack.children.map((w) => w.key).toList();
    expect(order.contains(_bandKey), isTrue);
    expect(
      stack.children.indexWhere((w) => w.key == _bandKey),
      lessThan(
        stack.children.indexWhere(
          (w) => w.runtimeType.toString() == '_SlideUpPlayerTransition',
        ),
      ),
    );
  });
}
