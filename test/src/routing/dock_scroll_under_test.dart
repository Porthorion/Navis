// Page content scrolls under the floating mini-player dock (S2d phase 1).
import 'dart:math' as math;

import 'package:navis/src/features/settings/domain/flat_areas.dart';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/routing/app_routes.dart';

import '../../helpers/dock_shell_harness.dart';

import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/routing/shell_nav_bar.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/features/search/presentation/search_screen.dart';

// The shared harness, under the names this file has always used.
const _playing = dockPlaying;
const _ratio = dockRatio;
const _veilKey = dockVeilKey;
const _pump = pumpDockShell;
const _setInsets = setDockInsets;
const _settle = settleDock;
const _testApp = testDockApp;

BuildContext _page(WidgetTester tester) =>
    tester.element(find.byType(HomeScreen).first);

double _padBottom(WidgetTester tester) =>
    MediaQuery.paddingOf(_page(tester)).bottom;

/// The phone capsule's slot over a [gesture] inset: the bar the page runs
/// behind, on top of the dock slot.
double _capsule(double gesture) =>
    navBarGeometry(NavBarStyle.floating, gestureInset: gesture).slotHeight;

double _slot(
  String style, {
  double floor = 0,
  double? paneWidth,
  bool merged = false,
}) => miniDockGeometry(
  MiniDockStyle.fromKey(style),
  gestureFloor: floor,
  paneWidth: paneWidth,
  merged: merged,
).slotHeight;

/// Floating + the capsule is ONE merged object (#1325): the tests about the
/// floating card on its own run it over the slim bar, the two-object split.
String _splitNav(String style) => style == 'docked' ? 'floating' : 'docked';

Matcher _near(Rect r) => isA<Rect>().having(
  (x) =>
      (x.left - r.left).abs() +
      (x.top - r.top).abs() +
      (x.right - r.right).abs() +
      (x.bottom - r.bottom).abs(),
  'distance to $r',
  lessThanOrEqualTo(0.5),
);

Rect _rectOfElement(WidgetTester tester, Object e) =>
    tester.getRect(find.byElementPredicate((x) => x == e));

Finder _card() => find
    .ancestor(
      of: find.byIcon(Icons.pause_rounded),
      matching: find.byType(InkWell),
    )
    .last;

/// Pushes a full-page list on the branch navigator, as a pushed detail page
/// does. `inList` is a context inside its null-padding `ListView`.
Future<BuildContext> _pushProbe(WidgetTester tester, {List<int>? taps}) async {
  late BuildContext inList;
  Navigator.of(_page(tester)).push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        body: ListView(
          children: <Widget>[
            Builder(
              builder: (context) {
                inList = context;
                return const SizedBox(height: 48, child: Text('probe'));
              },
            ),
            for (var i = 0; i < 30; i++)
              ListTile(title: Text('row $i'), onTap: () => taps?.add(i)),
          ],
        ),
      ),
    ),
  );
  await _settle(tester, 8);
  return inList;
}

Future<void> _openSheet(
  WidgetTester tester,
  BuildContext context, {
  bool root = false,
}) async {
  unawaited(
    showNavisModalSheet<void>(
      context: context,
      useRootNavigator: root,
      builder: (_) => const Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ListTile(title: Text('first action')),
          ListTile(title: Text('last action')),
        ],
      ),
    ),
  );
  await _settle(tester, 8);
}

/// The reveal's fade over the bar.
double _navOpacity(WidgetTester t) => t
    .widget<Opacity>(
      find
          .ancestor(
            of: find.byType(ShellNavBar),
            matching: find.byType(Opacity),
          )
          .first,
    )
    .opacity;

void main() {
  const phone = Size(390, 844);
  const homeBar = EdgeInsets.only(bottom: 34);

  group('inset: pages read the dock slot as padding.bottom (a)', () {
    // (name, size, padding, gesture, style, desktop, playing, expected slot)
    final cases =
        <(String, Size, EdgeInsets, double, String, bool, bool, double)>[
          (
            'floating 390x844',
            phone,
            homeBar,
            0,
            'floating',
            false,
            true,
            _capsule(34) + _slot('floating', merged: true),
          ),
          (
            'compact 390x844',
            phone,
            homeBar,
            0,
            'compact',
            false,
            true,
            _capsule(34) + _slot('compact', merged: true),
          ),
          // 14 = max(48, 24) - viewPadding.bottom 34
          (
            'side strip, gesture inset 48',
            const Size(466, 678),
            const EdgeInsets.fromLTRB(0, 0, 84, 34),
            48,
            'floating',
            false,
            true,
            _slot('floating', floor: 14),
          ),
          (
            'short window 568x320',
            const Size(568, 320),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _capsule(0) + _slot('floating', merged: true),
          ),
          (
            'docked 390x844',
            phone,
            homeBar,
            0,
            'docked',
            false,
            true,
            _capsule(34) + _slot('docked'),
          ),
          (
            'tablet 700x1000',
            const Size(700, 1000),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 700),
          ),
          (
            'ipad 834x1194',
            const Size(834, 1194),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 834),
          ),
          (
            'ipad compact 834x1194',
            const Size(834, 1194),
            EdgeInsets.zero,
            0,
            'compact',
            false,
            true,
            _slot('compact', paneWidth: 834),
          ),
          (
            'ipad docked 834x1194',
            const Size(834, 1194),
            EdgeInsets.zero,
            0,
            'docked',
            false,
            true,
            0,
          ),
          (
            'rail 1194x834',
            const Size(1194, 834),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 1194),
          ),
          (
            'rail 1376x1032',
            const Size(1376, 1032),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 1376),
          ),
          (
            'rail 1024x768',
            const Size(1024, 768),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 1024),
          ),
          (
            'rail 1032x1376',
            const Size(1032, 1376),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 1032),
          ),
          (
            'rail compact 1194x834',
            const Size(1194, 834),
            EdgeInsets.zero,
            0,
            'compact',
            false,
            true,
            _slot('compact', paneWidth: 1194),
          ),
          (
            'rail docked 1194x834',
            const Size(1194, 834),
            EdgeInsets.zero,
            0,
            'docked',
            false,
            true,
            0,
          ),
          (
            'phone-class rail 900x500',
            const Size(900, 500),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 900),
          ),
          (
            'compact-wide 844x390',
            const Size(844, 390),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            0,
          ),
          (
            'desktop 1280x800',
            const Size(1280, 800),
            EdgeInsets.zero,
            0,
            'floating',
            true,
            true,
            0,
          ),
          (
            'no playback 390x844',
            phone,
            homeBar,
            0,
            'floating',
            false,
            false,
            _capsule(34),
          ),
        ];
    for (final c in cases) {
      _testApp(c.$1, (tester) async {
        await _pump(
          tester,
          c.$2,
          padding: c.$3,
          gestureBottom: c.$4,
          style: c.$5,
          desktopRuntime: c.$6,
          playback: c.$7 ? _playing : null,
        );
        expect(tester.takeException(), isNull);
        expect(_padBottom(tester), c.$8);
        final viewPad = MediaQuery.viewPaddingOf(_page(tester)).bottom;
        expect(viewPad, c.$8, reason: 'viewPadding follows');
      });
    }

    for (final (label, size, padding, gesture)
        in <(String, Size, EdgeInsets, double)>[
          ('bottom tabs', phone, homeBar, 0),
          (
            'side strip',
            const Size(466, 678),
            const EdgeInsets.fromLTRB(0, 0, 84, 34),
            48,
          ),
        ]) {
      _testApp('keyboard open folds the inset to 0 ($label) (d)', (
        tester,
      ) async {
        await _pump(tester, size, padding: padding, gestureBottom: gesture);
        final before = _padBottom(tester);
        expect(before, greaterThan(0));
        _setInsets(tester, padding, 300);
        await tester.pump();
        await _settle(tester, 8);
        // The mini player folds with the keyboard, so its slot goes too.
        expect(_padBottom(tester), 0);
        expect(MediaQuery.viewPaddingOf(_page(tester)).bottom, 0);
        // And returns once the keyboard has been gone for a moment.
        _setInsets(tester, padding, 0);
        await tester.pump();
        await _settle(tester, 8);
        expect(_padBottom(tester), before);
      });
    }
  });

  group('layout (b)', () {
    for (final style in ['floating', 'compact']) {
      _testApp('$style: page runs behind the navigation bar', (tester) async {
        await _pump(tester, phone, padding: homeBar, style: style);
        final page = tester.getRect(find.byType(HomeScreen).first);
        expect(page.bottom, 844);
        expect(
          tester
              .getSize(find.byKey(const ValueKey('bottomNavPlayerReserve')))
              .height,
          0,
        );
      });
    }

    _testApp('docked: the page runs behind the strip and the bar', (
      tester,
    ) async {
      await _pump(tester, phone, padding: homeBar, style: 'docked');
      final page = tester.getRect(find.byType(HomeScreen).first);
      final reserve = tester.getRect(
        find.byKey(const ValueKey('bottomNavPlayerReserve')),
      );
      expect(reserve.height, 0);
      expect(page.bottom, 844);
    });
  });

  group('nav bar styles: pages run under the bar (#1325)', () {
    const gesture = 34.0;
    double navSlot(WidgetTester t) =>
        t.getSize(find.byType(ShellNavBar)).height;
    // The capsule merges the floating card into its own object (#1325).
    double dockSlot(NavBarStyle s) =>
        _slot('floating', merged: s == NavBarStyle.floating);

    for (final style in NavBarStyle.values) {
      _testApp('${style.name}: one bar of the geometry height, page reads '
          'bar + dock as its bottom padding', (tester) async {
        await _pump(tester, phone, padding: homeBar, navStyle: style.name);
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(
          navSlot(tester),
          navBarGeometry(style, gestureInset: gesture).slotHeight,
        );
        expect(_padBottom(tester), navSlot(tester) + dockSlot(style));
        // The page runs behind the bar to the screen edge.
        expect(tester.getRect(find.byType(HomeScreen).first).bottom, 844);
      });

      _testApp('${style.name}: the last list row scrolls fully clear of the '
          'bar and the dock', (tester) async {
        await _pump(tester, phone, padding: homeBar, navStyle: style.name);
        await _pushProbe(tester);
        final list = find.byType(ListView).last;
        await tester.drag(list, const Offset(0, -6000));
        await _settle(tester, 6);
        final last = tester.getRect(find.text('row 29'));
        expect(
          last.bottom,
          lessThanOrEqualTo(
            tester.getTopLeft(find.byType(ShellNavBar)).dy - dockSlot(style),
          ),
        );
      });
    }

    _testApp('capsule: content is hit-testable beside the capsule', (
      tester,
    ) async {
      await _pump(tester, phone, padding: homeBar);
      final capsule = tester.getRect(find.byType(NavigationBar));
      final probe = Offset(4, capsule.center.dy);
      final hits = tester.hitTestOnBinding(probe).path.map((e) => e.target);
      expect(capsule.left, 12);
      // A scrollable of the page is under the pointer, not the bar's ink.
      expect(
        hits.any((r) => r.runtimeType.toString() == '_RenderScrollSemantics'),
        isTrue,
      );
    });

    for (final style in NavBarStyle.values) {
      _testApp('${style.name}: Search bottom card sits above the bar', (
        tester,
      ) async {
        await _pump(tester, phone, padding: homeBar, navStyle: style.name);
        GoRouter.of(_page(tester)).go(AppRoutes.search);
        await _settle(tester, 12);
        final frame = DockFrame.maybeOf(
          tester.element(find.byType(SearchScreen).first),
        )!;
        final g = miniDockGeometry(MiniDockStyle.floating);
        // The merged capsule object wins: the card clears it plus the gap.
        expect(
          frame.bottom,
          style == NavBarStyle.floating
              ? navSlot(tester) + dockSlot(style) + 8
              : g.bottom + navSlot(tester),
        );
      });
    }

    _testApp('tablet portrait keeps the bottom bar: page ends above it', (
      tester,
    ) async {
      await _pump(tester, const Size(700, 1000), navStyle: 'docked');
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(
        bar.labelBehavior,
        NavigationDestinationLabelBehavior.onlyShowSelected,
      );
      expect(
        tester.getRect(find.byType(HomeScreen).first).bottom,
        tester.getTopLeft(find.byType(NavigationBar)).dy,
      );
    });
  });

  group('keyboard and Hide on Scroll hide the nav bar (#1325)', () {
    const screen = 844.0;
    double navTop(WidgetTester t) => t.getTopLeft(find.byType(ShellNavBar)).dy;
    // Faded out: the Docked bar also slid off, the Floating one collapsed.
    bool hidden(WidgetTester t) => _navOpacity(t) == 0;
    bool shown(WidgetTester t) =>
        _navOpacity(t) == 1 &&
        navTop(t) <=
            screen -
                navBarGeometry(NavBarStyle.docked, iconsOnly: true).slotHeight +
                0.5;
    // The nearest IgnorePointer / ExcludeSemantics above the bar is the
    // reveal's.
    bool ignored(WidgetTester t) => t
        .widget<IgnorePointer>(
          find
              .ancestor(
                of: find.byType(ShellNavBar),
                matching: find.byType(IgnorePointer),
              )
              .first,
        )
        .ignoring;
    bool excluded(WidgetTester t) => t
        .widget<ExcludeSemantics>(
          find
              .ancestor(
                of: find.byType(ShellNavBar),
                matching: find.byType(ExcludeSemantics),
              )
              .first,
        )
        .excluding;

    Future<Finder> probe(WidgetTester tester) async {
      await _pushProbe(tester);
      return find.byType(ListView).last;
    }

    // Finger up: the page scrolls down, content goes up.
    Future<void> scrollDown(WidgetTester t, Finder list) async {
      await t.drag(list, const Offset(0, -300));
      await _settle(t, 6);
    }

    Future<void> scrollUp(WidgetTester t, Finder list) async {
      await t.drag(list, const Offset(0, 120));
      await _settle(t, 6);
    }

    for (final style in NavBarStyle.values) {
      _testApp('${style.name}: keyboard up hides the bar and the pill, the '
          'Search field stays put', (tester) async {
        await _pump(
          style: 'compact',
          tester,
          phone,
          padding: homeBar,
          navStyle: style.name,
        );
        GoRouter.of(_page(tester)).go(AppRoutes.search);
        await _settle(tester, 12);
        expect(shown(tester), isTrue);
        expect(ignored(tester), isFalse);
        _setInsets(tester, homeBar, 300);
        await tester.pump();
        await _settle(tester, 8);
        final field = tester.getRect(find.byType(TextField).first);
        expect(hidden(tester), isTrue);
        expect(ignored(tester), isTrue);
        expect(excluded(tester), isTrue);
        expect(
          tester
              .widget<AnimatedOpacity>(
                find.byKey(const ValueKey('miniKeyboardFold')),
              )
              .opacity,
          0,
        );
        await _settle(tester, 8);
        expect(tester.getRect(find.byType(TextField).first), field);
        _setInsets(tester, homeBar, 0);
        await tester.pump();
        await _settle(tester, 8);
        expect(shown(tester), isTrue);
        expect(ignored(tester), isFalse);
      });

      _testApp('${style.name}: Hide on Scroll off never hides', (tester) async {
        await _pump(
          style: 'compact',
          tester,
          phone,
          padding: homeBar,
          navStyle: style.name,
        );
        final list = await probe(tester);
        await scrollDown(tester, list);
        expect(shown(tester), isTrue);
      });

      _testApp('${style.name}: Hide on Scroll on: scroll down hides, up '
          'restores, layout untouched', (tester) async {
        await _pump(
          style: 'compact',
          tester,
          phone,
          padding: homeBar,
          navStyle: style.name,
          hideOnScroll: true,
        );
        final inset = _padBottom(tester);
        final list = await probe(tester);
        final size = tester.getSize(find.byType(ShellNavBar));
        await scrollDown(tester, list);
        expect(hidden(tester), isTrue);
        expect(ignored(tester), isTrue);
        expect(excluded(tester), isTrue);
        // Paint only: nothing is laid out again.
        await _settle(tester, 2);
        expect(
          MediaQuery.paddingOf(tester.element(find.byType(ListView).last))
              .bottom,
          inset,
        );
        expect(tester.getSize(find.byType(ShellNavBar)), size);
        await scrollUp(tester, list);
        expect(shown(tester), isTrue);
        expect(ignored(tester), isFalse);
      });
    }

    _testApp('the pill drops to the system inset and stays tappable', (
      tester,
    ) async {
      final container = await _pump(
        style: 'compact',
        tester,
        phone,
        padding: homeBar,
        navStyle: 'docked',
        hideOnScroll: true,
      );
      final list = await probe(tester);
      final before = tester.getRect(_card());
      final slot = tester.getSize(find.byType(ShellNavBar)).height;
      await scrollDown(tester, list);
      final after = tester.getRect(_card());
      // The bar is given up, the home bar under it is not.
      final inset = homeBar.bottom;
      expect(after.bottom - before.bottom, closeTo(slot - inset, 0.5));
      expect(after.bottom, closeTo(screen - inset - 8, 0.5));
      await tester.tapAt(after.centerLeft + const Offset(120, 0));
      await _settle(tester, 8);
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    // #1388: the page-colour halo follows the unmerged card, not stays behind.
    for (final nav in ['docked']) {
      for (final style in ['compact', 'floating']) {
        _testApp('$style + $nav: the halo drops with the card', (tester) async {
          await _pump(
            style: style,
            tester,
            phone,
            padding: homeBar,
            navStyle: nav,
            hideOnScroll: true,
          );
          final list = await probe(tester);
          const halo = ValueKey<String>('dockHalo');
          final cardBefore = tester.getRect(_card());
          final haloBefore = tester.getRect(find.byKey(halo));
          await scrollDown(tester, list);
          final cardAfter = tester.getRect(_card());
          final dy = cardAfter.bottom - cardBefore.bottom;
          expect(dy, greaterThan(1));
          expect(
            tester.getRect(find.byKey(halo)),
            _near(haloBefore.shift(Offset(0, dy))),
          );
          await scrollUp(tester, list);
          expect(tester.getRect(find.byKey(halo)), _near(haloBefore));
        });
      }
    }

    _testApp('a horizontal shelf drag does nothing', (tester) async {
      await _pump(
        style: 'compact',
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
      );
      Navigator.of(_page(tester)).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: Column(
              children: <Widget>[
                SizedBox(
                  height: 100,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: <Widget>[
                      for (var i = 0; i < 20; i++)
                        SizedBox(width: 120, child: Text('shelf $i')),
                    ],
                  ),
                ),
                Expanded(child: ListView(children: const <Widget>[])),
              ],
            ),
          ),
        ),
      );
      await _settle(tester, 8);
      await tester.drag(find.text('shelf 1'), const Offset(-300, 0));
      await _settle(tester, 6);
      expect(shown(tester), isTrue);
    });

    _testApp('a tab switch restores the bar', (tester) async {
      await _pump(
        style: 'compact',
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
      );
      final router = GoRouter.of(_page(tester));
      final list = await probe(tester);
      await scrollDown(tester, list);
      expect(hidden(tester), isTrue);
      router.go(AppRoutes.search);
      await _settle(tester, 12);
      expect(shown(tester), isTrue);
    });

    _testApp('a route push and pop restore the bar', (tester) async {
      await _pump(
        style: 'compact',
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
      );
      final router = GoRouter.of(_page(tester));
      final list = await probe(tester);
      await scrollDown(tester, list);
      expect(hidden(tester), isTrue);
      unawaited(router.push(AppRoutes.settings));
      await _settle(tester, 12);
      expect(shown(tester), isTrue);
      // Hidden again on the pushed page, then the pop shows the bar.
      final pushed = find.byType(ListView).last;
      await scrollDown(tester, pushed);
      router.pop();
      await _settle(tester, 12);
      expect(shown(tester), isTrue);
    });

    _testApp('expanding the player restores the bar', (tester) async {
      final container = await _pump(
        style: 'compact',
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
      );
      final list = await probe(tester);
      await scrollDown(tester, list);
      expect(hidden(tester), isTrue);
      container.read(playerOverlayStackProvider.notifier).expand();
      await _settle(tester, 8);
      container.read(playerOverlayStackProvider.notifier).collapse();
      await _settle(tester, 8);
      expect(shown(tester), isTrue);
    });

    _testApp('reaching the top of the page restores the bar', (tester) async {
      await _pump(
        style: 'compact',
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
      );
      final list = await probe(tester);
      await scrollDown(tester, list);
      expect(hidden(tester), isTrue);
      await tester.drag(list, const Offset(0, 3000));
      await _settle(tester, 6);
      expect(shown(tester), isTrue);
    });

    _testApp('reduced motion hides at once, otherwise it eases', (
      tester,
    ) async {
      await _pump(
        style: 'compact',
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
        reduceMotion: true,
      );
      final list = await probe(tester);
      await tester.drag(list, const Offset(0, -300));
      await tester.pump();
      expect(hidden(tester), isTrue);
    });

    _testApp('motion on: the first frame of the hide is not hidden yet', (
      tester,
    ) async {
      await _pump(
        style: 'compact',
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
      );
      final list = await probe(tester);
      await tester.drag(list, const Offset(0, -300));
      await tester.pump();
      expect(hidden(tester), isFalse);
      await _settle(tester, 4);
      expect(hidden(tester), isTrue);
    });

    _testApp('with screen-reader navigation the bar never hides', (
      tester,
    ) async {
      await _pump(
        style: 'compact',
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
        accessibleNavigation: true,
      );
      final list = await probe(tester);
      await scrollDown(tester, list);
      expect(shown(tester), isTrue);
    });
  });

  group('a hidden bar comes back when Hide on Scroll stops applying', () {
    _testApp('TalkBack turning on shows a hidden bar', (tester) async {
      await _pump(
        style: 'compact',
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
      );
      await _pushProbe(tester);
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await _settle(tester, 6);
      expect(_navOpacity(tester), 0);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      await _settle(tester, 8);
      expect(_navOpacity(tester), 1);
    });

    _testApp('the tablet gate dropping the style shows the bar again', (
      tester,
    ) async {
      await _pump(
        style: 'compact',
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
      );
      await _pushProbe(tester);
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await _settle(tester, 6);
      expect(_navOpacity(tester), 0);
      tester.view.physicalSize = const Size(700, 1000) * _ratio;
      await _settle(tester, 8);
      tester.view.physicalSize = phone * _ratio;
      await _settle(tester, 8);
      expect(_navOpacity(tester), 1);
    });
  });

  group('reserve animation when a track arrives', () {
    double reserve(WidgetTester tester) => tester
        .getSize(find.byKey(const ValueKey('bottomNavPlayerReserve')))
        .height;

    Future<StreamController<PlaybackSnapshot>> pumpIdle(
      WidgetTester tester,
      String style, {
      bool reduceMotion = false,
      Size size = phone,
    }) async {
      final controller = StreamController<PlaybackSnapshot>();
      addTearDown(controller.close);
      controller.add(const PlaybackSnapshot.idle());
      await _pump(
        tester,
        size,
        padding: homeBar,
        style: style,
        navStyle: _splitNav(style),
        reduceMotion: reduceMotion,
        playbackStream: controller.stream,
      );
      expect(reserve(tester), 0);
      return controller;
    }

    // The phone Docked strip has no reserve (the page runs behind it); the
    // tablet bottom-nav layout keeps its own row.
    const tablet = Size(700, 1000);

    _testApp('tablet docked: the reserve grows over 260 ms', (tester) async {
      final controller = await pumpIdle(tester, 'docked', size: tablet);
      controller.add(_playing);
      // Two frames to deliver the track and start the animation.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pump(const Duration(milliseconds: 30));
      expect(reserve(tester), inExclusiveRange(0, 64));
      await tester.pump(const Duration(milliseconds: 150));
      expect(reserve(tester), inExclusiveRange(0, 64));
      await tester.pump(const Duration(milliseconds: 100));
      expect(reserve(tester), 64);
    });

    _testApp('tablet docked with reduced motion: the reserve is instant', (
      tester,
    ) async {
      final controller = await pumpIdle(
        tester,
        'docked',
        reduceMotion: true,
        size: tablet,
      );
      controller.add(_playing);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(reserve(tester), 64);
    });

    for (final style in ['floating', 'compact']) {
      _testApp('$style: the reserve stays 0', (tester) async {
        final controller = await pumpIdle(tester, style);
        controller.add(_playing);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 60));
          expect(reserve(tester), 0);
        }
        expect(
          _padBottom(tester),
          tester.getSize(find.byType(ShellNavBar)).height + _slot(style),
        );
      });
    }
  });

  group('veil (c)', () {
    _testApp(
      'floating: veil is slot tall, opaque at rest, fades with the sheet',
      (tester) async {
        final container = await _pump(
          tester,
          phone,
          padding: homeBar,
          navStyle: 'docked',
        );
        final veil = find.byKey(_veilKey);
        expect(veil, findsOneWidget);
        expect(tester.getSize(veil).height, _slot('floating'));
        double opacity() => tester
            .widget<Opacity>(
              find.descendant(of: veil, matching: find.byType(Opacity)).last,
            )
            .opacity;
        expect(opacity(), 1);
        container.read(playerOverlayStackProvider.notifier).expand();
        await _settle(tester, 15);
        expect(opacity(), 0);
      },
    );

    for (final (label, style, playing) in <(String, String, bool)>[
      ('docked', 'docked', true),
      ('no playback', 'floating', false),
    ]) {
      _testApp('$label: no veil', (tester) async {
        await _pump(
          tester,
          phone,
          padding: homeBar,
          style: style,
          navStyle: style == 'docked' ? 'docked' : 'floating',
          playback: playing ? _playing : null,
        );
        expect(find.byKey(_veilKey), findsNothing);
      });
    }

    _testApp('reduce motion: the veil arrives without a fade', (tester) async {
      await _pump(tester, phone, padding: homeBar, reduceMotion: true);
      final fade = tester.widget<TweenAnimationBuilder<double>>(
        find.descendant(
          of: find.byKey(_veilKey),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
      );
      expect(fade.duration, Duration.zero);
    });
  });

  // SM2 P2: the veil is a page-colour halo around the card, not a band.
  group('halo (SM2 P2)', () {
    const halo = ValueKey<String>('dockHalo');

    for (final style in <String>['floating', 'compact']) {
      _testApp('$style: the halo hugs the card, the gap under it is open, '
          'no gradient', (tester) async {
        await _pump(
          tester,
          phone,
          padding: homeBar,
          style: style,
          navStyle: _splitNav(style),
        );
        final card = tester.getRect(find.byType(MiniDockCard).first);
        final box = tester.widget<DecoratedBox>(find.byKey(halo));
        expect(tester.getRect(find.byKey(halo)), _near(card));
        final decoration = box.decoration as BoxDecoration;
        final shadow = decoration.boxShadow!.single;
        expect(shadow, dockHaloShadow(_page(tester)));
        expect(shadow.spreadRadius, kDockHalo.spread);
        expect(shadow.blurRadius, kDockHalo.blur);
        expect(decoration.borderRadius, isNotNull);
        // #1404: no page-colour strip in the gap; the page shows through.
        expect(
          find.descendant(
            of: find.byKey(_veilKey),
            matching: find.byType(ColoredBox),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(_veilKey),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  (w.decoration as BoxDecoration).gradient != null,
            ),
          ),
          findsNothing,
        );
      });
    }

    _testApp('the slot absorbs, the halo above the card does not', (
      tester,
    ) async {
      await _pump(tester, phone, padding: homeBar, navStyle: 'docked');
      final taps = <int>[];
      await _pushProbe(tester, taps: taps);
      final card = tester.getRect(find.byType(MiniDockCard).first);
      // A row just above the card, inside the halo's reach, stays tappable.
      await tester.tapAt(Offset(195, card.top - 24));
      await tester.tapAt(Offset(195, card.top - 8));
      expect(taps, hasLength(2));
      // The slot (4 px above the card) still absorbs.
      await tester.tapAt(Offset(195, card.top - 2));
      expect(taps, hasLength(2));
      // The 12 px side margins of the slot still absorb.
      await tester.tapAt(Offset(6, card.center.dy));
      expect(taps, hasLength(2));
    });

    _testApp('tablet floating 834x1194: the halo hugs the 72 px card', (
      tester,
    ) async {
      await _pump(tester, const Size(834, 1194));
      final card = tester.getRect(find.byType(MiniDockCard).first);
      expect(card.height, 72);
      expect(tester.getRect(find.byKey(halo)), _near(card));
    });
  });

  group('modal sheets lift above the slot (e)', () {
    _testApp(
      'floating: content ends at the slot top; the surface does not move',
      (tester) async {
        await _pump(tester, phone, padding: homeBar);
        final inList = await _pushProbe(tester);
        expect(
          MediaQuery.paddingOf(inList).bottom,
          0,
          reason: 'the null-padding ListView consumed the caller padding',
        );
        final navigator = Navigator.of(inList);
        expect(navigator, isNot(Navigator.of(inList, rootNavigator: true)));
        await _openSheet(tester, inList);
        final navBottom = _rectOfElement(
          tester,
          navigator.context as Element,
        ).bottom;
        expect(
          tester.getRect(find.text('last action')).bottom,
          lessThanOrEqualTo(navBottom - _slot('floating')),
        );
        expect(tester.getRect(find.byType(BottomSheet)).bottom, navBottom);
      },
    );

    _testApp('docked: content ends at the strip top, the surface does not '
        'move', (tester) async {
      await _pump(tester, phone, padding: homeBar, style: 'docked');
      final inList = await _pushProbe(tester);
      await _openSheet(tester, inList);
      final navBottom = _rectOfElement(
        tester,
        Navigator.of(inList).context as Element,
      ).bottom;
      expect(
        tester.getRect(find.text('last action')).bottom,
        lessThanOrEqualTo(navBottom - _capsule(34) - _slot('docked')),
      );
      expect(tester.getRect(find.byType(BottomSheet)).bottom, navBottom);
    });

    _testApp('tablet floating 834x1194: content ends at the slot top', (
      tester,
    ) async {
      await _pump(tester, const Size(834, 1194));
      final inList = await _pushProbe(tester);
      await _openSheet(tester, inList);
      final navBottom = _rectOfElement(
        tester,
        Navigator.of(inList).context as Element,
      ).bottom;
      expect(
        tester.getRect(find.text('last action')).bottom,
        lessThanOrEqualTo(navBottom - _slot('floating', paneWidth: 834)),
      );
      expect(tester.getRect(find.byType(BottomSheet)).bottom, navBottom);
    });

    for (final (label, size, style, desktop) in <(String, Size, String, bool)>[
      ('tablet docked', const Size(700, 1000), 'docked', false),
      ('desktop', const Size(1280, 800), 'floating', true),
    ]) {
      _testApp('$label: no extra padding', (tester) async {
        await _pump(tester, size, style: style, desktopRuntime: desktop);
        final inList = await _pushProbe(tester);
        await _openSheet(tester, inList);
        final navBottom = _rectOfElement(
          tester,
          Navigator.of(inList).context as Element,
        ).bottom;
        expect(
          tester.getRect(find.text('last action')).bottom,
          lessThanOrEqualTo(navBottom),
        );
        expect(
          navBottom - tester.getRect(find.text('last action')).bottom,
          lessThan(24),
          reason: 'only the tile padding, no slot',
        );
      });
    }

    _testApp('useRootNavigator: true gets none either', (tester) async {
      await _pump(tester, phone, padding: homeBar);
      final inList = await _pushProbe(tester);
      await _openSheet(tester, inList, root: true);
      expect(
        844 - tester.getRect(find.text('last action')).bottom,
        lessThan(24),
      );
    });

    _testApp('keyboard open: card folded, sheet above the keyboard', (
      tester,
    ) async {
      await _pump(tester, phone, padding: homeBar);
      final inList = await _pushProbe(tester);
      _setInsets(tester, homeBar, 300);
      await tester.pump();
      await _settle(tester, 8);
      await _openSheet(tester, inList);
      // The card is folded away: the sheet only has to clear the keyboard.
      expect(
        tester.getRect(find.text('last action')).bottom,
        lessThanOrEqualTo(844 - 300),
      );
    });
  });

  group('veil absorbs the gaps around the card (f)', () {
    _testApp(
      'a tap in the side and top gap misses the page row; a drag expands',
      (tester) async {
        final container = await _pump(
          tester,
          phone,
          padding: homeBar,
          navStyle: 'docked',
        );
        final taps = <int>[];
        await _pushProbe(tester, taps: taps);
        final card = tester.getRect(_card());
        for (final gap in <Offset>[
          Offset(card.left - 6, card.center.dy),
          Offset(card.center.dx, card.top - 2),
        ]) {
          final rowUnder = find
              .byType(ListTile)
              .evaluate()
              .any((e) => _rectOfElement(tester, e).contains(gap));
          expect(rowUnder, isTrue, reason: 'a page row sits under $gap');
          await tester.tapAt(gap);
          await tester.pump();
          expect(taps, isEmpty, reason: 'tap at $gap');
          expect(container.read(playerOverlayStackProvider), isEmpty);
        }
        await tester.flingFrom(
          Offset(card.left - 6, card.center.dy),
          const Offset(0, -120),
          1500,
        );
        await _settle(tester, 10);
        expect(container.read(playerOverlayStackProvider), isNotEmpty);
      },
    );
  });

  group('toasts rest 8 dp above the dock (NT1)', () {
    final pill = find.byKey(const ValueKey<String>('appNoticePill'));

    Future<void> notice(WidgetTester tester) async {
      AppNoticeScope.maybeOf(_page(tester))!
          .show(message: 'Saved', duration: const Duration(seconds: 30));
      await _settle(tester, 6);
    }

    for (final style in <String>['floating', 'compact', 'docked']) {
      _testApp('$style: 8 above the dock', (tester) async {
        await _pump(tester, phone, padding: homeBar, style: style);
        await notice(tester);
        expect(tester.getRect(pill).bottom, tester.getRect(_card()).top - 8);
      });
    }

    for (final size in const <Size>[Size(834, 1194), Size(1032, 1376)]) {
      _testApp('${size.width.toInt()}x${size.height.toInt()}: centred on the '
          'window', (tester) async {
        await _pump(tester, size);
        await notice(tester);
        expect(tester.getCenter(pill).dx, closeTo(size.width / 2, 1));
      });
    }

    _testApp('no song: 8 above the navigation bar', (tester) async {
      await _pump(tester, phone, padding: homeBar, playback: null);
      await notice(tester);
      expect(
        tester.getRect(pill).bottom,
        tester.getRect(find.byType(NavigationBar)).top - 8,
      );
    });

    _testApp('keyboard open: still 8 above the card, above the keyboard', (
      tester,
    ) async {
      await _pump(tester, phone, keyboard: 300);
      await notice(tester);
      final card = tester.getRect(_card());
      expect(tester.getRect(pill).bottom, card.top - 8);
      expect(tester.getRect(pill).bottom, lessThan(844 - 300));
    });

    _testApp('expanded player: the toast is anchored at the top', (
      tester,
    ) async {
      final container = await _pump(tester, phone, padding: homeBar);
      container.read(playerOverlayStackProvider.notifier).expand();
      await _settle(tester, 8);
      await notice(tester);
      expect(tester.getRect(pill).top, lessThan(100));
    });
  });

  // #1880: the halo follows the surfaces area, the mini player's lift that or
  // Now Playing. With no mini player the nav capsule only follows surfaces.
  double lift(WidgetTester tester) => tester
      .widgetList<Material>(
        find.descendant(
          of: find.byType(MiniDockCard),
          matching: find.byType(Material),
        ),
      )
      .map((m) => m.elevation)
      .reduce(math.max);
  for (final (name, flat, halo, mini, nav)
      in <(String, FlatAreas?, bool, double, double)>[
        ('off', null, true, 3, 3),
        ('surfaces off', const FlatAreas(surfaces: false), true, 0, 3),
        ('now playing off', const FlatAreas(nowPlaying: false), false, 0, 0),
        (
          'text only',
          const FlatAreas(surfaces: false, nowPlaying: false),
          true,
          3,
          3,
        ),
      ]) {
    for (final playing in <bool>[true, false]) {
      _testApp('Flat $name, playing=$playing: halo and lift', (tester) async {
        await _pump(
          tester,
          const Size(390, 844),
          padding: const EdgeInsets.only(bottom: 24),
          playback: playing ? _playing : null,
          flat: flat,
        );
        // The halo belongs to the mini player.
        if (playing) {
          final box = tester.widget<DecoratedBox>(
            find.byKey(const ValueKey<String>('dockHalo')),
          );
          final shadows = (box.decoration as BoxDecoration).boxShadow!;
          expect(shadows, halo ? hasLength(1) : isEmpty);
        }
        expect(lift(tester), playing ? mini : nav);
      });
    }
  }
}
