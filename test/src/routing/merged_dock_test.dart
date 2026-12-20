// Merged floating nav + mini player (#1325 part 2, P2): one surface holds the
// player row above the nav row when the phone shows the Floating Capsule nav
// and the Floating mini player.
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/routing/app_routes.dart';

import '../../helpers/dock_shell_harness.dart';

const _surface = ValueKey<String>('mergedDockSurface');
const _phone = Size(390, 844);
const _homeBar = EdgeInsets.only(bottom: 34);

/// The mini player's tap area (the pause button's InkWell ancestor).
Finder _strip() => find
    .ancestor(
      of: find.byIcon(Icons.pause_rounded),
      matching: find.byType(InkWell),
    )
    .last;

void main() {
  group('layout gate: one object only for phone + capsule + floating', () {
    for (final (label, style, nav, playing, merged)
        in <(String, String, String, bool, bool)>[
          ('floating + capsule, playing', 'floating', 'capsule', true, true),
          ('compact mini player', 'compact', 'capsule', true, false),
          ('slim nav', 'floating', 'slim', true, false),
          ('icon-only nav', 'floating', 'iconOnly', true, false),
          ('nothing playing', 'floating', 'capsule', false, false),
        ]) {
      testDockApp(label, (tester) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          navStyle: nav,
          playback: playing ? dockPlaying : null,
        );
        expect(find.byKey(_surface), merged ? findsOneWidget : findsNothing);
      });
    }

    // The merged object wins over the one-dock page card: the page keeps its
    // own field card, without the player, above the object.
    for (final (label, route) in <(String, String)>[
      ('Search', AppRoutes.search),
      ('Settings (portrait)', AppRoutes.settings),
      ('Downloads manage (portrait)', AppRoutes.downloadsManage),
    ]) {
      testDockApp('$label keeps ONE merged object, field card above it', (
        tester,
      ) async {
        await pumpDockShell(tester, _phone, padding: _homeBar);
        GoRouter.of(tester.element(find.byType(Scaffold).first)).go(route);
        await settleDock(tester, 15);
        expect(find.byKey(_surface), findsOneWidget);
        final card = find.byKey(const ValueKey<String>('dockFieldCard'));
        expect(card, findsOneWidget);
        // No player inside the page card.
        expect(
          find.descendant(of: card, matching: find.byIcon(Icons.pause_rounded)),
          findsNothing,
        );
        expect(DockFrame.maybeOf(tester.element(card))!.miniHeight, 0);
        final surface = tester.getRect(find.byKey(_surface));
        final field = tester.getRect(
          find.descendant(of: card, matching: find.byType(TextField)).first,
        );
        // The field is fully visible, above the object by the usual 8 dp gap.
        expect(field.top, greaterThanOrEqualTo(0));
        expect(tester.getRect(card).bottom, surface.top - 8);
        expect(field.bottom, lessThanOrEqualTo(surface.top - 8));
        // The player strip is the object's, below the page card.
        expect(tester.getRect(_strip()).top, greaterThanOrEqualTo(surface.top));
      });
    }

    for (final separation in <String>['none', 'divider', 'plate']) {
      testDockApp('$separation: the same single object', (tester) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          separation: separation,
        );
        expect(find.byKey(_surface), findsOneWidget);
      });
    }
  });

  group('geometry', () {
    testDockApp('the surface holds the player row over the nav row', (
      tester,
    ) async {
      await pumpDockShell(tester, _phone, padding: _homeBar);
      final surface = tester.getRect(find.byKey(_surface));
      final nav = tester.getRect(find.byType(NavigationBar));
      final strip = tester.getRect(_strip());
      // 12 dp sides, 8 dp clear + the home bar below, 64 + 64 tall.
      expect(surface.left, 12);
      expect(surface.right, 390 - 12);
      expect(surface.bottom, 844 - 34 - 8);
      expect(surface.height, 128);
      expect(nav.bottom, surface.bottom);
      expect(nav.height, 64);
      expect(strip.top, surface.top);
      expect(strip.bottom, nav.top);
      expect(strip.left, surface.left);
      expect(strip.right, surface.right);
    });

    testDockApp('the surface radius is the card rule, capped at half height', (
      tester,
    ) async {
      await pumpDockShell(tester, _phone, padding: _homeBar);
      final card = tester.widget<MiniDockCard>(
        find.descendant(
          of: find.byKey(_surface),
          matching: find.byType(MiniDockCard),
        ),
      );
      expect(card.radius, miniDockCardRadius('rounded', 48));
    });

    testDockApp('chrome-less nav and strip: only the surface paints a fill', (
      tester,
    ) async {
      await pumpDockShell(tester, _phone, padding: _homeBar);
      final fills = find.descendant(
        of: find.byType(MiniDockCard),
        matching: find.byType(Material),
      );
      // The surface's own card is the only opaque Material card.
      var opaque = 0;
      for (final m in tester.widgetList<Material>(fills)) {
        if (m.type != MaterialType.transparency && m.elevation > 0) opaque++;
      }
      expect(opaque, 1);
    });
  });

  group('insets read the merged height once', () {
    testDockApp('page padding = nav slot + the player row', (tester) async {
      await pumpDockShell(tester, _phone, padding: _homeBar);
      final page = MediaQuery.paddingOf(
        tester.element(find.byType(HomeScreen).first),
      );
      expect(
        page.bottom,
        navBarGeometry(NavBarStyle.capsule, gestureInset: 34).slotHeight + 64,
      );
    });

    testDockApp('the veil wraps the whole object, nothing hides behind it', (
      tester,
    ) async {
      await pumpDockShell(tester, _phone, padding: _homeBar);
      final veil = tester.getRect(find.byKey(dockVeilKey));
      final halo = tester.getRect(find.byKey(const ValueKey('dockHalo')));
      final surface = tester.getRect(find.byKey(_surface));
      // The halo wraps the whole object; only the player band absorbs taps,
      // so content beside the capsule stays reachable.
      expect(halo, surface);
      expect(veil.top, surface.top);
      expect(veil.height, 64);
    });

    testDockApp('toasts rest 8 dp above the object', (tester) async {
      await pumpDockShell(tester, _phone, padding: _homeBar);
      AppNoticeScope.maybeOf(tester.element(find.byType(HomeScreen).first))!
          .show(message: 'Saved', duration: const Duration(seconds: 30));
      await settleDock(tester, 6);
      expect(
        tester
            .getRect(find.byKey(const ValueKey<String>('appNoticePill')))
            .bottom,
        tester.getRect(find.byKey(_surface)).top - 8,
      );
    });
  });

  group('the player row owns the drag and the semantics order', () {
    testDockApp('an upward drag from the player row opens Now Playing', (
      tester,
    ) async {
      final container = await pumpDockShell(tester, _phone, padding: _homeBar);
      await tester.fling(_strip(), const Offset(0, -400), 1500);
      await settleDock(tester, 15);
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testDockApp('the same drag from the nav row does not', (tester) async {
      final container = await pumpDockShell(tester, _phone, padding: _homeBar);
      await tester.fling(
        find.byType(NavigationBar),
        const Offset(0, -400),
        1500,
      );
      await settleDock(tester, 15);
      expect(container.read(playerSheetExpandedProvider), isFalse);
    });

    testDockApp('TalkBack reads the player row, then the tabs', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpDockShell(tester, _phone, padding: _homeBar);
      final order = tester.semantics
          .simulatedAccessibilityTraversal()
          .map((n) => n.label)
          .toList();
      final player = order.indexWhere((l) => l.contains('Unknown track'));
      final tab = order.indexWhere((l) => l.contains('Tab 1 of 4'));
      expect(player, isNonNegative);
      expect(tab, isNonNegative);
      expect(player, lessThan(tab));
      handle.dispose();
    });
  });

  group('the sheet still slides from the object top', () {
    testDockApp('Now Playing opens and closes with the nav faded', (
      tester,
    ) async {
      final container = await pumpDockShell(tester, _phone, padding: _homeBar);
      container.read(playerOverlayStackProvider.notifier).expand();
      await settleDock(tester, 15);
      expect(container.read(playerSheetExpandedProvider), isTrue);
      container.read(playerOverlayStackProvider.notifier).collapse();
      await settleDock(tester, 15);
      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(find.byKey(_surface), findsOneWidget);
    });
  });
}
