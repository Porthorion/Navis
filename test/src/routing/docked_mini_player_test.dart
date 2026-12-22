// The Docked mini player on the phone shell (#1393): a full-width strip on the
// Docked nav bar. Under the Floating bar a stored Docked choice draws Floating.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/shell_nav_bar.dart';

import '../../helpers/dock_shell_harness.dart';

const _phone = Size(390, 844);
const _homeBar = EdgeInsets.only(bottom: 34);

/// The bar under the strip: 'dockedIcons' is Docked with Icon Only labels.
const _navStyles = ['docked', 'dockedIcons'];

Finder _strip() => find
    .ancestor(
      of: find.byIcon(Icons.pause_rounded),
      matching: find.byType(InkWell),
    )
    .last;

Rect _nav(WidgetTester t) => t.getRect(find.byType(ShellNavBar));
Rect _stripRect(WidgetTester t) => t.getRect(_strip());
Rect _pageRect(WidgetTester t) => t.getRect(find.byType(Scaffold).last);

/// The tucked fill under the strip (reaches the screen edge).
Finder _fill() => find.byKey(const ValueKey<String>('dockedTuckFill'));

/// The bottom padding the pushed probe page reads: strip + bar + gesture bar.
double _pad(WidgetTester t) =>
    MediaQuery.paddingOf(t.element(find.byType(ListView).last)).bottom;

Future<ProviderContainer> _pump(
  WidgetTester tester,
  String nav, {
  bool hideOnScroll = false,
  bool accessibleNavigation = false,
  double keyboard = 0,
  String navLabels = 'labels',
  EdgeInsets padding = _homeBar,
  double gestureBottom = 0,
}) => pumpDockShell(
  tester,
  _phone,
  padding: padding,
  gestureBottom: gestureBottom,
  style: 'docked',
  navStyle: 'docked',
  hideOnScroll: hideOnScroll,
  accessibleNavigation: accessibleNavigation,
  keyboard: keyboard,
  navLabels: nav == 'dockedIcons' ? 'icons' : navLabels,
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

/// The Docked strip is the only mini player as wide as the view.
void _expectDockedStrip(WidgetTester t) {
  expect(_merged(), findsNothing);
  expect(_stripRect(t).width, t.view.physicalSize.width / dockRatio);
}

Finder _merged() => find.byKey(const ValueKey<String>('mergedDockSurface'));

/// A stored Docked choice through the real repository.
Future<ProviderContainer> _pumpStored(WidgetTester tester, Size size) =>
    pumpDockShell(
      tester,
      size,
      padding: _homeBar,
      style: 'docked',
      storedSettings: true,
    );

Future<String> _storedStyle(WidgetTester t, ProviderContainer c) async =>
    (await t.runAsync(
      c.read(navisDatabaseProvider).appSettingsDao.getSettings,
    ))!.miniPlayerStyle;

Future<void> _resize(WidgetTester t, Size size) async {
  t.view.physicalSize = size * dockRatio;
  await settleDock(t, 8);
}

/// Cancels the settings watch before the pending-timer check.
Future<void> _release(WidgetTester t, ProviderContainer c) async {
  await t.pumpWidget(const SizedBox.shrink());
  c.dispose();
}

void main() {
  group('stored Docked choice', () {
    testDockApp('follows the layout and the bar and is never rewritten', (
      tester,
    ) async {
      final container = await _pumpStored(tester, _phone);
      Future<void> expectShown({required bool docked}) async {
        if (docked) {
          _expectDockedStrip(tester);
        } else {
          expect(_merged(), findsOneWidget);
        }
        expect(await _storedStyle(tester, container), 'docked');
      }

      await expectShown(docked: false);
      // Unfolded: a bottom-nav tablet has no Nav Bar Style.
      await _resize(tester, const Size(700, 1000));
      await expectShown(docked: true);
      await _resize(tester, _phone);
      await expectShown(docked: false);
      await tester.runAsync(
        () => container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateNavBarStyle('docked'),
      );
      await settleDock(tester, 8);
      await expectShown(docked: true);
      await _release(tester, container);
    });

    testDockApp('Settings offers Docked where it can draw it', (tester) async {
      const tablet = Size(700, 5000);
      final container = await _pumpStored(tester, tablet);
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go(
        '${AppRoutes.settings}/${AppRoutes.settingsAppearanceSegment}/'
        '${AppearancePage.layout.segment}',
      );
      await settleDock(tester, 20);
      SegmentedButton<String> selector() => tester.widget(
        find.byKey(const ValueKey<String>('miniPlayerStyleSelector')),
      );
      void expectOption({required bool enabled}) {
        expect(
          selector().segments.singleWhere((s) => s.value == 'docked').enabled,
          enabled,
        );
        expect(selector().selected, {enabled ? 'docked' : 'floating'});
      }

      expectOption(enabled: true);
      await _resize(tester, const Size(390, 5000));
      expectOption(enabled: false);
      await _resize(tester, tablet);
      expectOption(enabled: true);
      expect(await _storedStyle(tester, container), 'docked');
      await _release(tester, container);
    });

    testDockApp('a side strip has no bar, so Docked stays', (tester) async {
      final container = await pumpDockShell(
        tester,
        const Size(466, 678),
        padding: const EdgeInsets.fromLTRB(0, 0, 84, 34),
        style: 'docked',
        storedSettings: true,
      );
      expect(find.byType(ShellNavBar), findsNothing);
      _expectDockedStrip(tester);
      // Settings agrees: Docked is on offer and there are no Nav Bar rows.
      await _resize(tester, const Size(466, 5000));
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go(
        '${AppRoutes.settings}/${AppRoutes.settingsAppearanceSegment}/'
        '${AppearancePage.layout.segment}',
      );
      await settleDock(tester, 20);
      final selector = tester.widget<SegmentedButton<String>>(
        find.byKey(const ValueKey<String>('miniPlayerStyleSelector')),
      );
      expect(
        selector.segments.singleWhere((s) => s.value == 'docked').enabled,
        isTrue,
      );
      expect(selector.selected, {'docked'});
      expect(
        find.byKey(const ValueKey<String>('navHideOnScrollSwitch')),
        findsNothing,
      );
      await _release(tester, container);
    });
  });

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
        // The page runs behind the strip and the bar, like the cards do.
        expect(_pageRect(tester).bottom, 844);
        expect(
          MediaQuery.paddingOf(tester.element(find.byType(Scaffold).last))
              .bottom,
          844 - strip.top,
        );
      });

      testDockApp('Hide on Scroll: the strip follows the bar down onto the '
          'gesture inset, paint only for the page, and comes back', (
        tester,
      ) async {
        await _pump(tester, nav, hideOnScroll: true);
        final list = await _probe(tester);
        final navBefore = _nav(tester);
        final stripBefore = _stripRect(tester);
        final padBefore = _pad(tester);
        expect(padBefore, 844 - stripBefore.top);
        await _scrollDown(tester, list);
        expect(_nav(tester).top, greaterThanOrEqualTo(844 - 0.5));
        final strip = _stripRect(tester);
        // The controls clear the home bar; the fill runs on to the edge.
        expect(strip.bottom, closeTo(844 - 34, 0.5));
        expect(strip.height, 64);
        expect(tester.getRect(_fill()).top, closeTo(strip.bottom, 0.5));
        expect(tester.getRect(_fill()).bottom, closeTo(844, 0.5));
        expect(find.byKey(const ValueKey<String>('dockHalo')), findsNothing);
        // Paint only for the page: nothing is laid out again.
        expect(_pad(tester), padBefore);
        await tester.drag(list, const Offset(0, 120));
        await settleDock(tester, 6);
        expect(_nav(tester), navBefore);
        expect(_stripRect(tester), stripBefore);
        expect(_pad(tester), padBefore);
        expect(tester.getSize(_fill()).height, 0);
      });

      testDockApp('no view padding but a gesture strip: the tucked controls '
          'still clear it', (tester) async {
        await _pump(
          tester,
          nav,
          hideOnScroll: true,
          padding: EdgeInsets.zero,
          gestureBottom: 24,
        );
        final list = await _probe(tester);
        await _scrollDown(tester, list);
        expect(_stripRect(tester).bottom, closeTo(844 - 24, 0.5));
        expect(tester.getRect(_fill()).bottom, closeTo(844, 0.5));
      });

      testDockApp('an interrupted tuck settles where the drag leaves it', (
        tester,
      ) async {
        await _pump(tester, nav, hideOnScroll: true);
        final list = await _probe(tester);
        final stripBefore = _stripRect(tester);
        final padBefore = _pad(tester);
        await tester.drag(list, const Offset(0, -300));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        final mid = _stripRect(tester);
        expect(mid.top, greaterThan(stripBefore.top));
        expect(_pad(tester), padBefore);
        await tester.drag(list, const Offset(0, 120));
        await settleDock(tester, 8);
        expect(_stripRect(tester), stripBefore);
        expect(_pad(tester), padBefore);
        expect(tester.getSize(_fill()).height, 0);
      });

      testDockApp('leaving and re-entering the phone layout never sticks a '
          'tuck', (tester) async {
        await _pump(tester, nav, hideOnScroll: true);
        final list = await _probe(tester);
        final stripBefore = _stripRect(tester);
        await _scrollDown(tester, list);
        tester.view.physicalSize = const Size(700, 1000) * dockRatio;
        await settleDock(tester, 8);
        tester.view.physicalSize = _phone * dockRatio;
        await settleDock(tester, 8);
        expect(_stripRect(tester), stripBefore);
        expect(_nav(tester).bottom, 844);
      });

      testDockApp('switching the style while tucked leaves no gap', (
        tester,
      ) async {
        final container = await _pump(tester, nav, hideOnScroll: true);
        final list = await _probe(tester);
        await _scrollDown(tester, list);
        final db = container.read(navisDatabaseProvider);
        container.updateOverrides(
          dockOverrides(
            db,
            dockPlaying,
            miniPlayerStyle: 'floating',
            navBarStyle: nav,
            navHideOnScroll: true,
          ),
        );
        await settleDock(tester, 8);
        expect(_fill(), findsNothing);
        container.updateOverrides(
          dockOverrides(
            db,
            dockPlaying,
            miniPlayerStyle: 'docked',
            navBarStyle: nav,
            navHideOnScroll: true,
          ),
        );
        await settleDock(tester, 8);
        expect(_stripRect(tester).bottom, closeTo(844 - 34, 0.5));
        expect(tester.getRect(_fill()).bottom, closeTo(844, 0.5));
      });

      testDockApp('nothing playing while tucked: no strip, no fill, the page '
          'keeps its padding', (tester) async {
        final controller = StreamController<PlaybackSnapshot>();
        addTearDown(controller.close);
        controller.add(dockPlaying);
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: 'docked',
          navStyle: nav,
          hideOnScroll: true,
          playback: null,
          playbackStream: controller.stream,
        );
        final list = await _probe(tester);
        final padBefore = _pad(tester);
        await _scrollDown(tester, list);
        controller.add(const PlaybackSnapshot.idle());
        await settleDock(tester, 8);
        expect(find.byIcon(Icons.pause_rounded), findsNothing);
        expect(_nav(tester).top, greaterThanOrEqualTo(844 - 0.5));
        expect(_pad(tester), lessThanOrEqualTo(padBefore));
        await tester.drag(list, const Offset(0, 120));
        await settleDock(tester, 8);
        expect(_nav(tester).bottom, 844);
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
}
