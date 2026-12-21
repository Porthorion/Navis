// The Docked mini player on the phone shell (#1393): a full-width strip on the
// nav bar, never merged with it, whatever the Nav Bar Style.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/routing/shell_nav_bar.dart';

import '../../helpers/dock_shell_harness.dart';

const _phone = Size(390, 844);
const _homeBar = EdgeInsets.only(bottom: 34);
const _navStyles = ['capsule', 'slim', 'iconOnly'];

Finder _strip() => find
    .ancestor(
      of: find.byIcon(Icons.pause_rounded),
      matching: find.byType(InkWell),
    )
    .last;

Rect _nav(WidgetTester t) => t.getRect(find.byType(ShellNavBar));
Rect _stripRect(WidgetTester t) => t.getRect(_strip());
Rect _pageRect(WidgetTester t) => t.getRect(find.byType(Scaffold).last);

Future<ProviderContainer> _pump(
  WidgetTester tester,
  String nav, {
  bool hideOnScroll = false,
  bool accessibleNavigation = false,
  double keyboard = 0,
  String navLabels = 'labels',
}) => pumpDockShell(
  tester,
  _phone,
  padding: _homeBar,
  style: 'docked',
  navStyle: nav,
  hideOnScroll: hideOnScroll,
  accessibleNavigation: accessibleNavigation,
  keyboard: keyboard,
  navLabels: navLabels,
);

/// A pushed full-page list; returns its ListView.
Future<Finder> _probe(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(HomeScreen).first)).push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        body: ListView(
          children: <Widget>[
            for (var i = 0; i < 40; i++) ListTile(title: Text('row $i')),
          ],
        ),
      ),
    ),
  );
  await settleDock(tester, 8);
  return find.byType(ListView).last;
}

Future<void> _scrollDown(WidgetTester t, Finder list) async {
  await t.drag(list, const Offset(0, -300));
  await settleDock(t, 6);
}

void main() {
  for (final nav in _navStyles) {
    group('Docked + $nav', () {
      testDockApp('a flat full-width strip on the bar, never merged', (
        tester,
      ) async {
        await _pump(tester, nav);
        expect(MiniDockStyle.fromKey('docked').isDocked, isTrue);
        expect(
          find.byKey(const ValueKey<String>('mergedDockSurface')),
          findsNothing,
        );
        expect(find.byKey(dockVeilKey), findsNothing);
        expect(find.byKey(const ValueKey<String>('dockHalo')), findsNothing);
        final strip = _stripRect(tester);
        expect(strip.width, 390);
        expect(strip.height, 64);
        expect(strip.bottom, _nav(tester).top);
        expect(_nav(tester).bottom, 844);
        // The page keeps a section of its own above the strip.
        expect(_pageRect(tester).bottom, strip.top);
      });

      testDockApp('Hide on Scroll: the strip and page follow the bar down, '
          'no gap, and come back', (tester) async {
        await _pump(tester, nav, hideOnScroll: true);
        final list = await _probe(tester);
        final navBefore = _nav(tester);
        final stripBefore = _stripRect(tester);
        final pageBefore = _pageRect(tester);
        await _scrollDown(tester, list);
        expect(_nav(tester).top, greaterThanOrEqualTo(844 - 0.5));
        final strip = _stripRect(tester);
        expect(strip.bottom, closeTo(844, 0.5));
        expect(strip.height, 64);
        // No band between the page and the strip.
        expect(_pageRect(tester).bottom, closeTo(strip.top, 0.5));
        expect(find.byKey(const ValueKey<String>('dockHalo')), findsNothing);
        await tester.drag(list, const Offset(0, 120));
        await settleDock(tester, 6);
        expect(_nav(tester), navBefore);
        expect(_stripRect(tester), stripBefore);
        expect(_pageRect(tester), pageBefore);
      });

      testDockApp('Hide on Scroll off: nothing moves', (tester) async {
        await _pump(tester, nav);
        final list = await _probe(tester);
        final strip = _stripRect(tester);
        await _scrollDown(tester, list);
        expect(_stripRect(tester), strip);
      });

      testDockApp('TalkBack: Hide on Scroll stays off', (tester) async {
        await _pump(
          tester,
          nav,
          hideOnScroll: true,
          accessibleNavigation: true,
        );
        final list = await _probe(tester);
        final strip = _stripRect(tester);
        await _scrollDown(tester, list);
        expect(_stripRect(tester), strip);
        expect(_nav(tester).bottom, 844);
      });

      testDockApp('keyboard up: the bar and the strip leave, back after', (
        tester,
      ) async {
        await _pump(tester, nav);
        final strip = _stripRect(tester);
        setDockInsets(tester, _homeBar, 300);
        await tester.pump();
        await settleDock(tester, 8);
        expect(_nav(tester).top, greaterThanOrEqualTo(844 - 0.5));
        expect(
          tester
              .widget<AnimatedOpacity>(
                find.byKey(const ValueKey('miniKeyboardFold')),
              )
              .opacity,
          0,
        );
        setDockInsets(tester, _homeBar, 0);
        await tester.pump();
        await settleDock(tester, 12);
        expect(_stripRect(tester), strip);
      });

      testDockApp('a notice rests 8 above the strip, and follows its drop', (
        tester,
      ) async {
        await _pump(tester, nav, hideOnScroll: true);
        final list = await _probe(tester);
        final pill = find.byKey(const ValueKey<String>('appNoticePill'));
        AppNoticeScope.maybeOf(tester.element(find.byType(Scaffold).last))!
            .show(message: 'Saved', duration: const Duration(seconds: 30));
        await settleDock(tester, 6);
        expect(tester.getRect(pill).bottom, _stripRect(tester).top - 8);
        await _scrollDown(tester, list);
        expect(tester.getRect(pill).bottom, _stripRect(tester).top - 8);
      });
    });
  }

  testDockApp('capsule + Icons Only: a 52 dp capsule under the strip', (
    tester,
  ) async {
    await _pump(tester, 'capsule', navLabels: 'icons');
    expect(tester.getSize(find.byType(NavigationBar)).height, 52);
    expect(_stripRect(tester).bottom, _nav(tester).top);
    expect(_stripRect(tester).width, 390);
  });
}
