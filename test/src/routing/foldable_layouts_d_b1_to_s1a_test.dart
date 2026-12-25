// Foldable and tablet layout fixes (issue #410, I27), split from one file so
// the parts run in parallel isolates. Shared harness: foldable_layouts_harness.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/library/presentation/library_toolbar.dart';
import 'package:navis/src/features/library/presentation/library_screen.dart';
import 'package:navis/src/features/search/presentation/search_screen.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import 'foldable_layouts_harness.dart';

void main() {
  group('B1 album detail hero on tablet layouts', () {
    for (final (name, viewport) in <(String, FlViewport)>[
      ('unfolded portrait 669x951', flDuoPortrait),
      ('unfolded landscape 951x669', flDuoLandscape),
    ]) {
      flTestApp('first song row is above the mini player: $name', (
        tester,
      ) async {
        await flPumpApp(tester, viewport);
        await flGo(tester, AppRoutes.album('album-1'));

        // The mini player shows the same title, so look inside the page list.
        final row = find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.text('Opening Track'),
        );
        expect(row, findsOneWidget);
        final miniTop = tester.getRect(flMiniPlayerStrip()).top;
        expect(tester.getRect(row).bottom, lessThanOrEqualTo(miniTop));
      });
    }

    for (final (name, viewport) in <(String, FlViewport)>[
      ('unfolded portrait', flDuoPortrait),
      ('iPad split view 678 pt', flIpadSplitWide),
    ]) {
      flTestApp('hero is at most 45 percent of the height: $name', (
        tester,
      ) async {
        await flPumpApp(tester, viewport);
        await flGo(tester, AppRoutes.album('album-1'));

        final hero = tester.getRect(find.byType(FlexibleSpaceBar));
        expect(hero.height, lessThanOrEqualTo(viewport.size.height * 0.45 + 1));
      });
    }

    // The 220 px rail leaves the unfolded Duo landscape a 731 px pane, over
    // the 720 threshold: the wide header replaces the collapsing hero.
    flTestApp('unfolded landscape pane gets the wide album header', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoLandscape);
      await flGo(tester, AppRoutes.album('album-1'));
      expect(find.byType(FlexibleSpaceBar), findsNothing);
    });

    flTestApp('desktop runtime keeps its own album header', (tester) async {
      await flPumpApp(tester, (
        size: const Size(1280, 800),
        padding: EdgeInsets.zero,
      ), desktopRuntime: true);
      await flGo(tester, AppRoutes.album('album-1'));

      // The capped cover hero belongs to the mobile page only.
      expect(find.byType(FlexibleSpaceBar), findsNothing);
      expect(find.text('Moon Album 1'), findsWidgets);
    });

    for (final (name, viewport, hero) in <(String, FlViewport, double)>[
      ('phone 393x852', flPhone, 393),
      ('Duo folded 466x678 (382 beside the strip)', flDuoFolded, 382),
    ]) {
      flTestApp('phones keep the square hero: $name', (tester) async {
        await flPumpApp(tester, viewport);
        await flGo(tester, AppRoutes.album('album-1'));

        // The app bar also covers the status bar inset.
        expect(
          tester.getRect(find.byType(FlexibleSpaceBar)).height,
          hero + viewport.padding.top,
        );
      });
    }
  });

  group('I472 Back closes lyrics after a layout switch', () {
    // Each pair builds NowPlayingScreen at a different shell site, so the old
    // instance disposes after the new one registered its Back handler. The
    // iPad landscape pane is split now (always shows lyrics, no inline toggle),
    // so the phone to rail pair uses a rail window under the split breakpoint
    // (N0: Now Playing is window-wide, 871 px, standard).
    const switches = <(String, FlViewport, FlViewport)>[
      ('phone to landscape rail', flPhone, flRailStandard),
      ('landscape rail to phone', flIpadLandscape, flPhone),
      ('phone to compact wide landscape', flPhone, flPhoneLandscape),
      ('compact wide landscape to phone', flPhoneLandscape, flPhone),
      ('folded to unfolded', flDuoFolded, flRailStandard),
    ];

    for (final (name, from, to) in switches) {
      flTestApp('Back closes inline lyrics, not the player: $name', (
        tester,
      ) async {
        final container = await flPumpApp(tester, from);
        await flOpenNowPlaying(tester, container);
        // Back and forth, so every handler is registered and released twice.
        await flResize(tester, to);
        await flResize(tester, from);
        await flResize(tester, to);

        await tester.tap(find.byIcon(Icons.lyrics_outlined));
        await flSettle(tester);
        expect(find.byIcon(Icons.lyrics), findsOneWidget);

        await tester.binding.handlePopRoute();
        await flSettle(tester);

        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(find.byIcon(Icons.lyrics_outlined), findsOneWidget);

        await tester.binding.handlePopRoute();
        await flSettle(tester);
        expect(container.read(playerSheetExpandedProvider), isFalse);
      });
    }
  });

  group('Now Playing backdrop behind the compact wide rail', () {
    final rail = find.byKey(const ValueKey<String>('compactWideRailSurface'));
    final backdrop = find.byKey(
      const ValueKey<String>('compactWideNowPlayingBackdrop'),
    );
    Color? railColor(WidgetTester tester) =>
        tester.widget<Material>(rail).color;

    flTestApp(
      'expanded: the rail is clear and the backdrop covers every edge',
      (tester) async {
        final container = await flPumpApp(tester, flPhoneLandscape);
        final collapsed = railColor(tester);
        expect(
          collapsed,
          Theme.of(tester.element(rail)).colorScheme.surfaceContainerLow,
        );
        expect(backdrop, findsNothing);

        await flOpenNowPlaying(tester, container);

        expect(railColor(tester)!.a, 0);
        expect(
          tester.getRect(backdrop),
          Offset.zero & flPhoneLandscape.size,
          reason: 'under the left cutout strip, the rail and the right strip',
        );

        container.read(playerOverlayStackProvider.notifier).collapse();
        await flSettle(tester, 20);

        expect(railColor(tester), collapsed);
        expect(backdrop, findsNothing);
      },
    );

    flTestApp('expanded: the pane paints no backdrop of its own', (
      tester,
    ) async {
      final container = await flPumpApp(tester, flPhoneLandscape);
      await flOpenNowPlaying(tester, container);

      // The shell layer's tint is the only one; the pane adds none.
      final tint = find.byKey(const ValueKey<String>('nowPlayingSurfaceTint'));
      expect(tint, findsOneWidget);
      expect(find.descendant(of: backdrop, matching: tint), findsOneWidget);
      final art = find.byKey(
        const ValueKey<String>('nowPlayingArtworkBackground'),
      );
      expect(
        find.descendant(of: backdrop, matching: art),
        findsNWidgets(tester.widgetList(art).length),
      );
      expect(tester.widgetList(art).length, lessThanOrEqualTo(1));
      // Only the shell layer paints the backdrop, at full opacity.
      final layer = tester.widget<Opacity>(
        find.ancestor(of: backdrop, matching: find.byType(Opacity)).first,
      );
      expect(layer.opacity, 1);
    });

    final pageOpacity = find.byKey(
      const ValueKey<String>('compactWidePageOpacity'),
    );

    flTestApp('expanded: the page behind the pane is not painted, but alive', (
      tester,
    ) async {
      final container = await flPumpApp(tester, flPhoneLandscape);
      expect(tester.widget<Opacity>(pageOpacity).opacity, 1);
      final page = find.byType(Scaffold, skipOffstage: false);
      final state = tester.state(find.byType(Navigator).first);

      await flOpenNowPlaying(tester, container);

      expect(tester.widget<Opacity>(pageOpacity).opacity, 0);
      expect(page, findsWidgets, reason: 'page state and route stay alive');
      expect(tester.state(find.byType(Navigator).first), same(state));

      container.read(playerOverlayStackProvider.notifier).collapse();
      await flSettle(tester, 20);
      expect(tester.widget<Opacity>(pageOpacity).opacity, 1);
    });

    flTestApp('mid-drag: the page still paints under the opaque pane', (
      tester,
    ) async {
      await flPumpApp(tester, flPhoneLandscape);
      final gesture = await tester.startGesture(const Offset(400, 380));
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.widget<Opacity>(pageOpacity).opacity, 1);
      await gesture.up();
      await flSettle(tester, 20);
    });

    for (final (label, left, right) in <(String, double, double)>[
      ('left cutout', 40, 0),
      ('left cutout and right bar', 40, 48),
    ]) {
      flTestApp('rail colour runs to the screen edge: $label', (tester) async {
        final viewport = (
          size: const Size(891, 411),
          padding: EdgeInsets.fromLTRB(left, 24, right, 0),
        );
        await flPumpApp(tester, viewport);

        final railRect = tester.getRect(rail);
        expect(railRect.left, 0);
        final icon = find.descendant(of: rail, matching: find.byType(Icon));
        expect(tester.getTopLeft(icon.first).dx, greaterThanOrEqualTo(left));
        // The page starts where the rail ends and still stops at the right
        // inset.
        final page = tester.getRect(pageOpacity);
        expect(page.left, railRect.right);
        expect(page.right, viewport.size.width - right);
      });
    }

    flTestApp(
      'mid-drag: rail between solid and clear, pane keeps its surface',
      (tester) async {
        final container = await flPumpApp(tester, flPhoneLandscape);
        final solid = railColor(tester)!;
        final gesture = await tester.startGesture(const Offset(400, 380));
        await gesture.moveBy(const Offset(0, -60));
        await tester.pump(const Duration(milliseconds: 16));
        await gesture.moveBy(const Offset(0, -60));
        await tester.pump(const Duration(milliseconds: 16));
        final mid = railColor(tester)!;
        expect(mid.a, lessThan(solid.a));
        expect(mid.a, greaterThan(0));
        // The pane still paints its own surface (plus the shell layer's).
        final tints = find.byKey(
          const ValueKey<String>('nowPlayingSurfaceTint'),
        );
        expect(tints, findsNWidgets(2));
        await gesture.up();
        await flSettle(tester, 20);
        expect(container, isNotNull);
      },
    );
  });

  // #758 P1: whatever owns the bottom screen edge consumes the bottom system
  // inset; nothing above it sees that inset a second time.
  group('#758 compact wide pane below the mini player strip', () {
    const cases = <(String, FlViewport)>[
      (
        'S2x gesture hint on',
        (size: Size(832, 384), padding: EdgeInsets.fromLTRB(30, 24, 0, 16)),
      ),
      (
        'S2x gesture hint off',
        (size: Size(832, 384), padding: EdgeInsets.fromLTRB(30, 24, 0, 0)),
      ),
      (
        'Pixel gesture',
        (size: Size(915, 412), padding: EdgeInsets.fromLTRB(0, 24, 0, 24)),
      ),
      (
        'three-button bar on the side, left cutout',
        (size: Size(891, 411), padding: EdgeInsets.fromLTRB(40, 24, 48, 0)),
      ),
      (
        'bottom bar 48',
        (size: Size(915, 412), padding: EdgeInsets.fromLTRB(0, 24, 0, 48)),
      ),
      (
        'iPhone landscape',
        (size: Size(852, 393), padding: EdgeInsets.fromLTRB(59, 0, 59, 21)),
      ),
      (
        'QHD smallest zoom',
        (size: Size(1040, 480), padding: EdgeInsets.fromLTRB(0, 24, 0, 24)),
      ),
      (
        '667x375 phone',
        (size: Size(667, 375), padding: EdgeInsets.fromLTRB(0, 24, 0, 16)),
      ),
    ];
    final strip = find.byKey(const ValueKey<String>('compactWideMiniPlayer'));

    void expectPaneInsetConsumed(
      WidgetTester tester,
      Type page,
      FlViewport viewport,
    ) {
      final context = tester.element(find.byType(page));
      expect(MediaQuery.paddingOf(context).bottom, 0, reason: '$page padding');
      expect(
        MediaQuery.viewPaddingOf(context).bottom,
        0,
        reason: '$page viewPadding',
      );
      // The strip is the one thing at the screen bottom: its height is its
      // base plus the inset, and the page ends at its top.
      final rect = tester.getRect(strip);
      final bottomInset = viewport.padding.bottom;
      expect(rect.bottom, viewport.size.height);
      expect(rect.height, greaterThan(bottomInset));
      expect(tester.getRect(find.byType(page)).bottom, rect.top);
      for (final button
          in find
              .descendant(of: strip, matching: find.byType(IconButton))
              .evaluate()) {
        expect(
          tester.getRect(find.byWidget(button.widget)).bottom,
          lessThanOrEqualTo(viewport.size.height - bottomInset),
        );
      }
    }

    // #758 P4: on a landscape phone the strip is the normal bar height plus
    // the bottom inset, and everything inside fits, also at large text.
    const stripCases = <(String, FlViewport)>[
      ...cases,
      (
        'car ultrawide',
        (size: Size(1280, 480), padding: EdgeInsets.only(bottom: 20)),
      ),
    ];
    for (final (name, viewport) in stripCases) {
      // The 667x375 nav rail already overflows at 2.0x text (not the strip).
      for (final scale in <double>[1, name.startsWith('667') ? 1.5 : 2]) {
        flTestApp('$name: strip is kMiniPlayerHeight + inset at text $scale', (
          tester,
        ) async {
          await flPumpApp(tester, viewport, textScale: scale);
          expect(tester.takeException(), isNull);
          expect(
            tester.getRect(strip).height,
            kMiniPlayerHeight + viewport.padding.bottom,
          );
          for (final button
              in find
                  .descendant(of: strip, matching: find.byType(IconButton))
                  .evaluate()) {
            expect(
              tester.getSize(find.byWidget(button.widget)).shortestSide,
              greaterThanOrEqualTo(48),
            );
          }
        });
      }
    }

    for (final (name, viewport) in cases) {
      flTestApp('$name: library and search see no bottom inset', (
        tester,
      ) async {
        await flPumpApp(tester, viewport, extraOverrides: flSearchOverrides());
        await flGo(tester, AppRoutes.librarySection('albums'));
        expect(tester.takeException(), isNull);
        expectPaneInsetConsumed(tester, LibraryScreen, viewport);
        expect(
          tester.getRect(find.byType(TabBarView)).bottom,
          tester.getRect(strip).top,
        );
        final page = tester.getRect(find.byType(LibraryScreen));
        expect(
          page.left,
          greaterThanOrEqualTo(
            tester
                .getRect(find.byKey(const ValueKey('compactRailNavTile-0')))
                .right,
          ),
        );
        expect(
          page.right,
          lessThanOrEqualTo(viewport.size.width - viewport.padding.right),
        );

        await flGo(tester, AppRoutes.search);
        expect(tester.takeException(), isNull);
        expectPaneInsetConsumed(tester, SearchScreen, viewport);
        // Search's own SafeArea has nothing left to pad.
        final safeArea = find
            .descendant(
              of: find.byType(SearchScreen),
              matching: find.byType(SafeArea),
            )
            .first;
        final padding = tester.widget<Padding>(
          find.descendant(of: safeArea, matching: find.byType(Padding)).first,
        );
        expect(padding.padding.resolve(TextDirection.ltr).bottom, 0);
      });
    }

    // The inset stays consumed for the whole expand and collapse, including
    // the frames of the 280 ms slide where the reserve above is already 0.
    for (final (name, viewport) in cases.where(
      (c) => c.$2.padding.bottom > 0,
    )) {
      flTestApp('$name: expanding and collapsing keeps the inset consumed', (
        tester,
      ) async {
        final container = await flPumpApp(tester, viewport);
        await flGo(tester, AppRoutes.librarySection('albums'));
        final notifier = container.read(playerOverlayStackProvider.notifier);
        double bottom() =>
            MediaQuery.paddingOf(tester.element(find.byType(LibraryScreen)))
                .bottom;
        double viewBottom() =>
            MediaQuery.viewPaddingOf(tester.element(find.byType(LibraryScreen)))
                .bottom;

        notifier.expand();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(bottom(), 0, reason: 'mid expand');
        expect(viewBottom(), 0, reason: 'mid expand');
        await flSettle(tester, 20);
        expect(bottom(), 0, reason: 'expanded');
        expect(viewBottom(), 0, reason: 'expanded');

        notifier.collapse();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(bottom(), 0, reason: 'mid collapse');
        await flSettle(tester, 20);
        expect(bottom(), 0, reason: 'collapsed');
        expect(viewBottom(), 0, reason: 'collapsed');
        expect(tester.takeException(), isNull);
        expectPaneInsetConsumed(tester, LibraryScreen, viewport);
      });
    }

    // Nothing plays: the pane's own SafeArea pads by the real bottom inset
    // only. A phone no longer borrows the status bar height as a stand-in
    // for a bottom bar it does not have.
    for (final (name, viewport) in cases) {
      flTestApp('$name: no player pads by the real inset only', (tester) async {
        await flPumpApp(tester, viewport, playback: null);
        await flGo(tester, AppRoutes.librarySection('albums'));
        expect(tester.takeException(), isNull);
        expect(strip, findsNothing);
        expect(
          tester.getRect(find.byType(TabBarView)).bottom,
          viewport.size.height - viewport.padding.bottom,
        );
      });
    }

    // #758: the shell pads the row by the side insets itself, so the pane must
    // not see them again (a horizontal shelf would add them in its scroll axis).
    for (final (name, viewport) in <(String, FlViewport)>[
      (
        'left cutout',
        (size: Size(832, 384), padding: EdgeInsets.fromLTRB(34, 24, 0, 16)),
      ),
      (
        'left cutout, three-button bar on the right',
        (size: Size(891, 411), padding: EdgeInsets.fromLTRB(40, 24, 48, 0)),
      ),
    ]) {
      flTestApp('#758 $name: Liked shelf adds no second side inset', (
        tester,
      ) async {
        await flPumpApp(tester, viewport);
        await flGo(tester, AppRoutes.librarySection('liked'));
        tester.takeException();
        final shelf = find.byWidgetPredicate(
          (w) => w is ListView && w.scrollDirection == Axis.horizontal,
        );
        final firstItem = find
            .descendant(of: shelf.first, matching: find.byType(InkWell))
            .first;
        expect(
          tester.getRect(firstItem).left,
          closeTo(tester.getRect(shelf.first).left, 1),
          reason: 'first shelf item sits at the shelf start',
        );
        final context = tester.element(find.byType(LibraryScreen));
        expect(MediaQuery.paddingOf(context).left, 0, reason: 'pane left');
        expect(MediaQuery.paddingOf(context).right, 0, reason: 'pane right');
      });
    }

    flTestApp('keyboard open over the Liked field: field stays on screen', (
      tester,
    ) async {
      const viewport = (
        size: Size(832, 384),
        padding: EdgeInsets.fromLTRB(30, 24, 0, 16),
      );
      await flPumpApp(tester, viewport);
      await flGo(tester, AppRoutes.librarySection('liked'));
      await tester.tap(
        find.descendant(
          of: find.byType(LibraryToolbar),
          matching: find.byTooltip('Search'),
        ),
      );
      await flSettle(tester, 5);
      tester.view.viewInsets = const FakeViewPadding(bottom: 200 * 3);
      await tester.pump();
      await flSettle(tester, 5);
      // The Liked header overflows by 8 dp in the ~184 dp left above the
      // keyboard; that is the same with and without this change.
      tester.takeException();
      final field = find.byType(TextField).first;
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(384));
      expect(tester.getRect(field).top, greaterThanOrEqualTo(0));
    });
  });

  group('600-839 is bottom tabs across a fold (S1a)', () {
    final region = find.byKey(const ValueKey<String>('touchRailRegion'));
    final compactTile = find.byKey(
      const ValueKey<String>('compactRailNavTile-0'),
    );

    flTestApp('unfolding past 600 swaps the side strip for the bottom bar', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoFolded);
      expect(region, findsNothing);
      expect(compactTile, findsOne);
      expect(find.byType(NavigationBar), findsNothing);

      await flResize(tester, flDuoPortrait);
      expect(tester.takeException(), isNull);
      expect(region, findsNothing);
      expect(compactTile, findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);

      await flResize(tester, flDuoFolded);
      expect(tester.takeException(), isNull);
      expect(region, findsNothing);
      expect(compactTile, findsOne);
    });
  });

  // N3 E12 (pin, untagged; Decision 11): the real unfolded Duo (951x669, split)
  // keeps Now Playing open across folded <-> unfolded.
  testWidgets('N3 Duo folded <-> landscape switch keeps Now Playing open', (
    tester,
  ) async {
    final container = await flPumpApp(tester, flDuoFolded);
    await flOpenNowPlaying(tester, container);
    for (final v in <FlViewport>[flDuoLandscape, flDuoFolded, flDuoLandscape]) {
      await flResize(tester, v);
      expect(container.read(playerSheetExpandedProvider), isTrue);
      expect(tester.takeException(), isNull);
      if (identical(v, flDuoLandscape)) {
        flExpectNowPlayingControlsFit(tester, flDuoLandscape);
      }
    }
  });
}
