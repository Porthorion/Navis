// Merged floating nav + mini player (#1325 part 2, P2): one surface holds the
// player row above the nav row when the phone shows the Floating nav
// and the Floating or Compact mini player (#1389).
import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';

import '../../helpers/dock_shell_harness.dart';

const _surface = ValueKey<String>('mergedDockSurface');
const _navClip = ValueKey<String>('navCollapseClip');
const _phone = Size(390, 844);
const _homeBar = EdgeInsets.only(bottom: 34);

/// The mini player's tap area (the pause button's InkWell ancestor).
Finder _strip() => find
    .ancestor(
      of: find.byIcon(Icons.pause_rounded),
      matching: find.byType(InkWell),
    )
    .last;

double _progress(WidgetTester tester) => ExpandablePlayerSheet.progressOf(
  tester.element(find.byType(NowPlayingScreen, skipOffstage: false)),
)!.value;

/// The Now Playing panel's window, in screen coordinates.
Rect _window(WidgetTester tester) {
  final clip = find.byWidgetPredicate(
    (w) => w is ClipRRect && '${w.clipper}'.contains('_PanelWindow'),
    skipOffstage: false,
  );
  final box = tester.renderObject<RenderBox>(clip);
  return tester
      .widget<ClipRRect>(clip)
      .clipper!
      .getClip(box.size)
      .outerRect
      .shift(box.localToGlobal(Offset.zero));
}

void main() {
  group(
    'layout gate: one object only for phone + Floating nav + floating/compact',
    () {
      for (final (label, style, nav, playing, merged)
          in <(String, String, String, bool, bool)>[
            ('floating + capsule, playing', 'floating', 'floating', true, true),
            ('compact + capsule, playing', 'compact', 'floating', true, true),
            ('stored docked draws floating', 'docked', 'floating', true, true),
            ('docked nav', 'floating', 'docked', true, false),
            // The surface draws the nav-only capsule the player row arrives in.
            ('nothing playing', 'floating', 'floating', false, true),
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
            find.descendant(
              of: card,
              matching: find.byIcon(Icons.pause_rounded),
            ),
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
          expect(
            tester.getRect(_strip()).top,
            greaterThanOrEqualTo(surface.top),
          );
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
    },
  );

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

    testDockApp('Compact: the surface holds the 56 dp row over the nav row', (
      tester,
    ) async {
      await pumpDockShell(tester, _phone, padding: _homeBar, style: 'compact');
      final surface = tester.getRect(find.byKey(_surface));
      final nav = tester.getRect(find.byType(NavigationBar));
      final strip = tester.getRect(_strip());
      expect(surface.bottom, 844 - 34 - 8);
      expect(surface.height, 120);
      expect(nav.bottom, surface.bottom);
      expect(nav.height, 64);
      expect(strip.top, surface.top);
      expect(strip.bottom, nav.top);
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
        navBarGeometry(NavBarStyle.floating, gestureInset: 34).slotHeight + 64,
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
    testDockApp('the nav row stays put and only fades as the panel lands', (
      tester,
    ) async {
      final container = await pumpDockShell(tester, _phone, padding: _homeBar);
      final bar = find.byType(NavigationBar);
      final rest = tester.getRect(bar);
      final notifier = container.read(playerOverlayStackProvider.notifier)
        ..expand();
      await settleDock(tester, 15);
      notifier.collapse();
      await tester.pump();
      var tail = 0;
      for (var i = 0; i < 60 && _progress(tester) > 0; i++) {
        if (_progress(tester) < 0.15) {
          tail++;
          expect(tester.getRect(bar), rest);
        }
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tail, greaterThan(0));
    });

    testDockApp('the Docked bar still slides up as the panel lands', (
      tester,
    ) async {
      final container = await pumpDockShell(
        tester,
        _phone,
        padding: _homeBar,
        navStyle: 'docked',
      );
      final bar = find.byType(NavigationBar);
      final rest = tester.getRect(bar);
      final notifier = container.read(playerOverlayStackProvider.notifier)
        ..expand();
      await settleDock(tester, 15);
      expect(tester.getRect(bar).top, greaterThan(rest.top));
      final hidden = tester.getRect(bar).top;
      notifier.collapse();
      final between = <double>[];
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final top = tester.getRect(bar).top;
        if (top > rest.top && top < hidden) between.add(top);
      }
      expect(between, isNotEmpty, reason: 'it is not a cut');
      expect(tester.getRect(bar), rest);
    });

    testDockApp('a covered bar cannot take focus', (tester) async {
      final container = await pumpDockShell(tester, _phone, padding: _homeBar);
      final node = Focus.of(
        tester.element(
          find
              .descendant(
                of: find.byType(NavigationBar),
                matching: find.byType(Icon),
              )
              .first,
        ),
      );
      expect(node.canRequestFocus, isTrue);
      container.read(playerOverlayStackProvider.notifier).expand();
      await settleDock(tester, 15);
      expect(node.canRequestFocus, isFalse);
    });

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

  group(
    'motion: the player row arrives and leaves behind the nav row (P3)',
    () {
      double padBottom(WidgetTester t) =>
          MediaQuery.paddingOf(t.element(find.byType(HomeScreen).first)).bottom;
      double objectHeight(WidgetTester t) =>
          t.getSize(find.byKey(_surface)).height;

      Future<StreamController<PlaybackSnapshot>> pumpIdle(
        WidgetTester tester, {
        bool reduceMotion = false,
      }) async {
        final controller = StreamController<PlaybackSnapshot>();
        addTearDown(controller.close);
        controller.add(const PlaybackSnapshot.idle());
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          playback: null,
          playbackStream: controller.stream,
          reduceMotion: reduceMotion,
        );
        return controller;
      }

      testDockApp('idle is the nav-only capsule, 64 dp', (tester) async {
        await pumpIdle(tester);
        expect(objectHeight(tester), 64);
        expect(padBottom(tester), 64 + 8 + 34);
      });

      testDockApp('arrival grows the object and the page slot over the track', (
        tester,
      ) async {
        final controller = await pumpIdle(tester);
        controller.add(dockPlaying);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 60));
        final bottom = tester.getRect(find.byKey(_surface)).bottom;
        expect(objectHeight(tester), inExclusiveRange(64, 128));
        expect(padBottom(tester), inExclusiveRange(64 + 8 + 34, 128 + 8 + 34));
        // The bar and the object's bottom edge never move.
        expect(tester.getRect(find.byKey(_surface)).bottom, bottom);
        await tester.pump(const Duration(milliseconds: 300));
        expect(objectHeight(tester), 128);
        expect(padBottom(tester), 128 + 8 + 34);
        expect(tester.getRect(find.byKey(_surface)).bottom, bottom);
      });

      testDockApp('the strip rises from behind the nav row, clipped there', (
        tester,
      ) async {
        final controller = await pumpIdle(tester);
        controller.add(dockPlaying);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 60));
        final nav = tester.getRect(find.byType(NavigationBar));
        final clip = tester.widget<ClipRect>(
          find.ancestor(of: _strip(), matching: find.byType(ClipRect)).first,
        );
        expect(clip.clipBehavior, Clip.hardEdge);
        // The strip is still partly below the nav row's top edge.
        expect(tester.getRect(_strip()).bottom, greaterThan(nav.top));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.getRect(_strip()).bottom, nav.top);
        expect(
          tester
              .widget<ClipRect>(
                find
                    .ancestor(of: _strip(), matching: find.byType(ClipRect))
                    .first,
              )
              .clipBehavior,
          Clip.none,
        );
      });

      testDockApp('departure shrinks back to the nav-only capsule', (
        tester,
      ) async {
        final controller = await pumpIdle(tester);
        controller.add(dockPlaying);
        await settleDock(tester, 6);
        expect(objectHeight(tester), 128);
        controller.add(const PlaybackSnapshot.idle());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 60));
        expect(objectHeight(tester), inExclusiveRange(64, 128));
        await settleDock(tester, 6);
        expect(objectHeight(tester), 64);
        expect(padBottom(tester), 64 + 8 + 34);
        expect(find.byIcon(Icons.pause_rounded), findsNothing);
      });

      testDockApp('reduced motion: the object changes at once', (tester) async {
        final controller = await pumpIdle(tester, reduceMotion: true);
        controller.add(dockPlaying);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(objectHeight(tester), 128);
        expect(padBottom(tester), 128 + 8 + 34);
        controller.add(const PlaybackSnapshot.idle());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
        expect(objectHeight(tester), 64);
      });
    },
  );

  for (final (style, row) in <(String, double)>[
    ('floating', 64),
    ('compact', 56),
  ]) {
    group('Hide on Scroll tucks the nav row (P3) [$style]', () {
      const screen = 844.0;

      Future<Finder> probe(WidgetTester tester) async {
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
        await settleDock(tester, 6);
        return find.byType(ListView).last;
      }

      Future<void> scrollDown(WidgetTester t, Finder list) async {
        await t.drag(list, const Offset(0, -300));
        await settleDock(t, 6);
      }

      testDockApp('scrolling down folds the nav row, the player row stays '
          'and sits at the object bottom', (tester) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          hideOnScroll: true,
        );
        final before = tester.getRect(find.byKey(_surface));
        final list = await probe(tester);
        final padding = MediaQuery.paddingOf(
          tester.element(find.byType(ListView).last),
        ).bottom;
        await scrollDown(tester, list);
        final after = tester.getRect(find.byKey(_surface));
        expect(after.height, row);
        expect(after.bottom, before.bottom);
        expect(after.left, before.left);
        // The player row rests where the bar was, tappable.
        expect(tester.getRect(_strip()).bottom, after.bottom);
        expect(tester.getRect(_strip()).top, after.top);
        // Paint only for the page: nothing is laid out again.
        expect(
          MediaQuery.paddingOf(tester.element(find.byType(ListView).last))
              .bottom,
          padding,
        );
        // Corners follow the height (circle: 32).
        expect(
          tester
              .widget<MiniDockCard>(
                find.descendant(
                  of: find.byKey(_surface),
                  matching: find.byType(MiniDockCard),
                ),
              )
              .radius,
          lessThanOrEqualTo(32),
        );
        // The nav row is out of reach.
        expect(
          tester
              .widget<IgnorePointer>(
                find
                    .ancestor(
                      of: find.byType(NavigationBar),
                      matching: find.byType(IgnorePointer),
                    )
                    .first,
              )
              .ignoring,
          isTrue,
        );
        // Scrolling up restores the whole object.
        await tester.drag(list, const Offset(0, 120));
        await settleDock(tester, 6);
        expect(tester.getRect(find.byKey(_surface)), before);
      });

      testDockApp('the notice and the veil follow the tucked height', (
        tester,
      ) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          hideOnScroll: true,
        );
        final list = await probe(tester);
        await scrollDown(tester, list);
        AppNoticeScope.maybeOf(tester.element(find.byType(Scaffold).first))!
            .show(message: 'Saved', duration: const Duration(seconds: 30));
        await settleDock(tester, 6);
        final surface = tester.getRect(find.byKey(_surface));
        expect(
          tester
              .getRect(find.byKey(const ValueKey<String>('appNoticePill')))
              .bottom,
          surface.top - 8,
        );
        expect(tester.getRect(find.byKey(const ValueKey('dockHalo'))), surface);
        // Only the player band absorbs taps.
        expect(tester.getRect(find.byKey(dockVeilKey)).height, row);
      });

      testDockApp('nothing playing: the whole capsule leaves and returns', (
        tester,
      ) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          playback: null,
          hideOnScroll: true,
        );
        final list = await probe(tester);
        await scrollDown(tester, list);
        // It collapses into its own bottom edge instead of leaving the screen.
        expect(tester.getRect(find.byKey(_surface)).height, 0);
        expect(tester.getRect(find.byKey(_surface)).bottom, screen - 34 - 8);
        await tester.drag(list, const Offset(0, 120));
        await settleDock(tester, 6);
        expect(tester.getRect(find.byKey(_surface)).height, 64);
        expect(tester.getRect(find.byKey(_surface)).bottom, screen - 34 - 8);
      });

      for (final (name, playback) in <(String, PlaybackSnapshot?)>[
        ('playing', dockPlaying),
        ('nothing playing', null),
      ]) {
        testDockApp('$name: the icons hide and return inside the capsule', (
          tester,
        ) async {
          await pumpDockShell(
            tester,
            _phone,
            padding: _homeBar,
            style: style,
            playback: playback,
            hideOnScroll: true,
          );
          final list = await probe(tester);
          final icons = find.descendant(
            of: find.byType(NavigationBar),
            matching: find.byType(Icon),
          );
          List<Rect> iconRects() => <Rect>[
            for (var i = 0; i < icons.evaluate().length; i++)
              tester.getRect(icons.at(i)),
          ];
          final rest = iconRects();
          expect(rest, hasLength(4));

          for (final drag in <double>[-300, 120]) {
            await tester.drag(list, Offset(0, drag));
            await tester.pump();
            for (var frame = 0; frame < 3; frame++) {
              await tester.pump(const Duration(milliseconds: 50));
              final surface = tester.getRect(find.byKey(_surface));
              // Nothing slides: the capsule's edge passes over still icons.
              expect(iconRects(), rest, reason: 'drag $drag frame $frame');
              final box = tester.renderObject<RenderClipRRect>(
                find.byKey(_navClip),
              );
              final shape = box.clipper!.getClip(box.size);
              // The capsule's own corners, square only under a player row.
              if (shape.height > 1) {
                expect(shape.blRadiusX, greaterThan(0));
                expect(shape.brRadiusX, greaterThan(0));
                expect(shape.tlRadiusX, playback == null ? greaterThan(0) : 0);
              }
              final clip = shape.outerRect.shift(
                box.localToGlobal(Offset.zero),
              );
              expect(clip.left, greaterThanOrEqualTo(surface.left - 0.01));
              expect(clip.right, lessThanOrEqualTo(surface.right + 0.01));
              expect(clip.top, greaterThanOrEqualTo(surface.top - 0.01));
              expect(clip.bottom, lessThanOrEqualTo(surface.bottom + 0.01));
              if (playback != null) {
                expect(
                  clip.top,
                  greaterThanOrEqualTo(tester.getRect(_strip()).bottom - 0.01),
                );
              }
              expect(
                find.descendant(of: find.byKey(_navClip), matching: icons),
                findsNWidgets(4),
              );
            }
            await settleDock(tester, 6);
          }
        });
      }

      testDockApp('reduced motion: hidden at once, nothing slides', (
        tester,
      ) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          hideOnScroll: true,
          reduceMotion: true,
        );
        final list = await probe(tester);
        final icon = find
            .descendant(
              of: find.byType(NavigationBar),
              matching: find.byType(Icon),
            )
            .first;
        final rest = tester.getRect(icon);
        await tester.drag(list, const Offset(0, -300));
        await tester.pump();
        expect(tester.getRect(find.byKey(_surface)).height, row);
        expect(tester.getRect(icon), rest);
      });

      for (final navStyle in <String>['floating', 'docked']) {
        testDockApp('$navStyle nav: opening with the bar tucked starts on the '
            'mini player', (tester) async {
          final container = await pumpDockShell(
            tester,
            _phone,
            padding: _homeBar,
            style: style,
            navStyle: navStyle,
            hideOnScroll: true,
          );
          final list = await probe(tester);
          await tester.drag(list, const Offset(0, -300));
          await settleDock(tester, 6);
          container.read(playerOverlayStackProvider.notifier).expand();
          await tester.pump();
          for (var i = 0; i < 5 && _progress(tester) == 0; i++) {
            await tester.pump(const Duration(milliseconds: 1));
          }
          expect(_progress(tester), inExclusiveRange(0, 0.02));
          final card = tester.getRect(
            find
                .ancestor(of: _strip(), matching: find.byType(MiniDockCard))
                .first,
          );
          final bottom = navStyle == 'floating'
              ? tester.getRect(find.byKey(_surface)).bottom
              : card.bottom;
          expect(_window(tester).bottom, closeTo(bottom, 8));
        });
      }

      testDockApp('the Docked bar still slides down', (tester) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          navStyle: 'docked',
          hideOnScroll: true,
        );
        final list = await probe(tester);
        final icon = find
            .descendant(
              of: find.byType(NavigationBar),
              matching: find.byType(Icon),
            )
            .first;
        final rest = tester.getRect(icon);
        await tester.drag(list, const Offset(0, -300));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.getRect(icon).top, greaterThan(rest.top));
        expect(find.byKey(_navClip), findsNothing);
      });

      testDockApp('TalkBack keeps Hide on Scroll off', (tester) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          hideOnScroll: true,
          accessibleNavigation: true,
        );
        final list = await probe(tester);
        await scrollDown(tester, list);
        expect(tester.getRect(find.byKey(_surface)).height, row + 64);
      });

      testDockApp('Now Playing opened while tucked restores the object', (
        tester,
      ) async {
        final container = await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          hideOnScroll: true,
        );
        final list = await probe(tester);
        await scrollDown(tester, list);
        expect(tester.getRect(find.byKey(_surface)).height, row);
        await tester.tapAt(tester.getRect(_strip()).center);
        await settleDock(tester, 15);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        container.read(playerOverlayStackProvider.notifier).collapse();
        await settleDock(tester, 15);
        expect(tester.getRect(find.byKey(_surface)).height, row + 64);
      });

      testDockApp('the keyboard hides the whole object, and it comes back', (
        tester,
      ) async {
        await pumpDockShell(tester, _phone, padding: _homeBar, style: style);
        GoRouter.of(tester.element(find.byType(Scaffold).first))
            .go(AppRoutes.search);
        await settleDock(tester, 12);
        setDockInsets(tester, _homeBar, 300);
        await tester.pump();
        await settleDock(tester, 8);
        expect(
          tester
              .widget<AnimatedOpacity>(
                find.descendant(
                  of: find.byKey(_surface),
                  matching: find.byType(AnimatedOpacity),
                ),
              )
              .opacity,
          0,
        );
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
        await settleDock(tester, 8);
        expect(tester.getRect(find.byKey(_surface)).height, row + 64);
      });

      testDockApp('leaving and re-entering the phone layout never sticks a '
          'tuck', (tester) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          hideOnScroll: true,
        );
        final list = await probe(tester);
        await scrollDown(tester, list);
        tester.view.physicalSize = const Size(700, 1000) * dockRatio;
        await settleDock(tester, 8);
        tester.view.physicalSize = _phone * dockRatio;
        await settleDock(tester, 8);
        expect(tester.getRect(find.byKey(_surface)).height, row + 64);
        expect(
          MediaQuery.paddingOf(tester.element(find.byType(ListView).last))
              .bottom,
          row + 64 + 8 + 34,
        );
      });
    });
  }

  for (final (style, row) in <(String, double)>[
    ('floating', 64),
    ('compact', 56),
  ]) {
    group('Nav Bar Labels: Icon Only (P3b) [$style]', () {
      testDockApp('merged: player row + 48 nav row, 48 dp targets', (
        tester,
      ) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          navLabels: 'icons',
        );
        final surface = tester.getRect(find.byKey(_surface));
        final nav = tester.getRect(find.byType(NavigationBar));
        expect(surface.height, row + 48);
        expect(surface.bottom, 844 - 34 - 8);
        expect(nav.height, 48);
        expect(nav.bottom, surface.bottom);
        expect(tester.getRect(_strip()).bottom, nav.top);
        expect(tester.getRect(_strip()).height, row);
        // The very top edge of the nav row still selects a tab (48 dp target).
        final bottomNav = find.byType(NavigationBar);
        await tester.tapAt(Offset(nav.left + nav.width * 0.9, nav.top + 1));
        await settleDock(tester, 6);
        expect(tester.widget<NavigationBar>(bottomNav).selectedIndex, isNot(0));
      });

      testDockApp(
        'merged: insets, veil, halo and toast read the merged height',
        (tester) async {
          await pumpDockShell(
            tester,
            _phone,
            padding: _homeBar,
            style: style,
            navLabels: 'icons',
          );
          final surface = tester.getRect(find.byKey(_surface));
          final page = MediaQuery.paddingOf(
            tester.element(find.byType(HomeScreen).first),
          );
          expect(
            page.bottom,
            navBarGeometry(
                  NavBarStyle.floating,
                  gestureInset: 34,
                  iconsOnly: true,
                  merged: true,
                ).slotHeight +
                row,
          );
          expect(
            tester.getRect(find.byKey(const ValueKey('dockHalo'))),
            surface,
          );
          expect(tester.getRect(find.byKey(dockVeilKey)).height, row);
          AppNoticeScope.maybeOf(tester.element(find.byType(HomeScreen).first))!
              .show(message: 'Saved', duration: const Duration(seconds: 30));
          await settleDock(tester, 6);
          expect(
            tester
                .getRect(find.byKey(const ValueKey<String>('appNoticePill')))
                .bottom,
            surface.top - 8,
          );
        },
      );

      testDockApp('merged, nothing playing: the nav-only capsule is 48 dp', (
        tester,
      ) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          playback: null,
          navLabels: 'icons',
        );
        expect(tester.getRect(find.byKey(_surface)).height, 48);
      });

      testDockApp('Hide on Scroll tucks to the player row in Icons Only', (
        tester,
      ) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          navLabels: 'icons',
          hideOnScroll: true,
        );
        final before = tester.getRect(find.byKey(_surface));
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
        await settleDock(tester, 6);
        await tester.drag(find.byType(ListView).last, const Offset(0, -300));
        await settleDock(tester, 6);
        final after = tester.getRect(find.byKey(_surface));
        expect(before.height, row + 48);
        expect(after.height, row);
        expect(after.bottom, before.bottom);
        await tester.drag(find.byType(ListView).last, const Offset(0, 120));
        await settleDock(tester, 6);
        expect(tester.getRect(find.byKey(_surface)), before);
      });

      testDockApp('semantics: tab labels survive without drawn labels', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          style: style,
          navLabels: 'icons',
        );
        // Scoped to the bar: the Home page itself also says "Home".
        expect(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.bySemanticsLabel(RegExp('Home')),
          ),
          findsWidgets,
        );
        handle.dispose();
      });
    });
  }
  group('review fixes (#1325 fix round)', () {
    double padBottom(WidgetTester t) =>
        MediaQuery.paddingOf(t.element(find.byType(HomeScreen).first)).bottom;
    double objectHeight(WidgetTester t) =>
        t.getSize(find.byKey(_surface)).height;

    Future<StreamController<PlaybackSnapshot>> pumpStream(
      WidgetTester tester,
      PlaybackSnapshot first, {
      bool reduceMotion = false,
      bool hideOnScroll = false,
    }) async {
      final controller = StreamController<PlaybackSnapshot>();
      addTearDown(controller.close);
      controller.add(first);
      await pumpDockShell(
        tester,
        _phone,
        padding: _homeBar,
        playback: null,
        playbackStream: controller.stream,
        reduceMotion: reduceMotion,
        hideOnScroll: hideOnScroll,
      );
      return controller;
    }

    testDockApp('B1: playback stopping while the rail layout holds leaves no '
        'phantom player row', (tester) async {
      final controller = await pumpStream(tester, dockPlaying);
      expect(objectHeight(tester), 128);
      // A phone in landscape resolves to the rail: the host is unmounted.
      tester.view.physicalSize = const Size(780, 360) * dockRatio;
      await settleDock(tester, 8);
      controller.add(const PlaybackSnapshot.idle());
      await settleDock(tester, 8);
      tester.view.physicalSize = _phone * dockRatio;
      await settleDock(tester, 8);
      expect(objectHeight(tester), 64);
      expect(padBottom(tester), 64 + 8 + 34);
    });

    testDockApp('B1: playback starting while the rail layout holds arrives '
        'complete', (tester) async {
      final controller = await pumpStream(
        tester,
        const PlaybackSnapshot.idle(),
      );
      expect(objectHeight(tester), 64);
      tester.view.physicalSize = const Size(780, 360) * dockRatio;
      await settleDock(tester, 8);
      controller.add(dockPlaying);
      await settleDock(tester, 8);
      tester.view.physicalSize = _phone * dockRatio;
      await settleDock(tester, 8);
      expect(objectHeight(tester), 128);
      expect(padBottom(tester), 128 + 8 + 34);
    });

    testDockApp('N3: the object follows Reduce Motion after the layout flips '
        'to the merged one', (tester) async {
      final controller = StreamController<PlaybackSnapshot>.broadcast();
      addTearDown(controller.close);
      // Starts split (the host slides): the reduced duration is the short
      // crossfade there.
      final container = await pumpDockShell(
        tester,
        _phone,
        padding: _homeBar,
        playback: dockPlaying,
        playbackStream: controller.stream,
        navStyle: 'docked',
        reduceMotion: true,
      );
      container.updateOverrides(
        dockOverrides(
          container.read(navisDatabaseProvider),
          dockPlaying,
          playbackStream: controller.stream,
        ),
      );
      await settleDock(tester, 8);
      controller.add(dockPlaying);
      await settleDock(tester, 8);
      expect(objectHeight(tester), 128);
      controller.add(const PlaybackSnapshot.idle());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      // Merged + Reduce Motion: the height changes at once.
      expect(objectHeight(tester), 64);
    });

    group('N4: the one-dock page card follows the object', () {
      double frameBottom(WidgetTester t, [Finder? at]) => DockFrame.maybeOf(
        t.element(at ?? find.byKey(const ValueKey<String>('dockFieldCard'))),
      )!.bottom;

      testDockApp('arrival and departure move it with the object', (
        tester,
      ) async {
        final controller = await pumpStream(
          tester,
          const PlaybackSnapshot.idle(),
        );
        GoRouter.of(tester.element(find.byType(Scaffold).first))
            .go(AppRoutes.search);
        await settleDock(tester, 15);
        final idle = frameBottom(tester);
        controller.add(dockPlaying);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 60));
        // Mid-arrival: neither popped to 72 nor still at rest.
        expect(frameBottom(tester), inExclusiveRange(idle, idle + 72));
        await settleDock(tester, 6);
        expect(frameBottom(tester), idle + 72);
        controller.add(const PlaybackSnapshot.idle());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump(const Duration(milliseconds: 60));
        expect(frameBottom(tester), inExclusiveRange(idle, idle + 72));
        await settleDock(tester, 6);
        expect(frameBottom(tester), idle);
      });

      testDockApp('the Hide on Scroll tuck lowers it by the folded nav row', (
        tester,
      ) async {
        await pumpDockShell(
          tester,
          _phone,
          padding: _homeBar,
          hideOnScroll: true,
        );
        GoRouter.of(tester.element(find.byType(Scaffold).first))
            .go(AppRoutes.search);
        await settleDock(tester, 15);
        final rest = frameBottom(tester);
        Navigator.of(
          tester.element(find.byKey(const ValueKey<String>('dockFieldCard'))),
        ).push(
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
        await settleDock(tester, 6);
        await tester.drag(find.byType(ListView).last, const Offset(0, -300));
        await settleDock(tester, 6);
        final surface = tester.getRect(find.byKey(_surface));
        expect(surface.height, 64);
        // 64 nav row folded away: the card rests 8 above the tucked object.
        final tucked = frameBottom(tester, find.byType(ListView).last);
        expect(tucked, rest - 64);
        expect(844 - tucked, surface.top - 8);
      });
    });
  });

  // #1418: Style x Labels through the shell, with a Docked mini player so
  // the bar stands alone (the Docked bar never merges with a player).
  for (final (nav, labels, behavior, height)
      in <(String, String, NavigationDestinationLabelBehavior, double)>[
        ('docked', 'labels', NavigationDestinationLabelBehavior.alwaysShow, 56),
        (
          'docked',
          'classic',
          NavigationDestinationLabelBehavior.onlyShowSelected,
          56,
        ),
        ('docked', 'icons', NavigationDestinationLabelBehavior.alwaysHide, 48),
      ]) {
    testDockApp('$nav + $labels: ${height.toInt()} dp bar, never merged '
        'with a Docked player', (tester) async {
      await pumpDockShell(
        tester,
        _phone,
        padding: _homeBar,
        style: 'docked',
        navStyle: nav,
        navLabels: labels,
      );
      expect(find.byKey(_surface), findsNothing);
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.labelBehavior, behavior);
      expect(bar.height, height);
    });
  }

  testDockApp('Docked nav with a Floating player: two objects, no merge', (
    tester,
  ) async {
    await pumpDockShell(
      tester,
      _phone,
      padding: _homeBar,
      navStyle: 'docked',
      navLabels: 'classic',
    );
    expect(find.byKey(_surface), findsNothing);
    expect(
      tester.getRect(find.byType(NavigationBar)).bottom,
      844,
      reason: 'the Docked bar runs to the edge',
    );
    expect(tester.getSize(find.byType(NavigationBar)).height, 56 + 34);
  });
}
