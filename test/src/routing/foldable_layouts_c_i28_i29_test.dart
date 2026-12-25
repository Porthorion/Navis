// Foldable and tablet layout fixes (issue #410, I27), split from one file so
// the parts run in parallel isolates. Shared harness: foldable_layouts_harness.dart.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import 'foldable_layouts_harness.dart';

void main() {
  group('I28 short landscape phones use the compact wide shell', () {
    const shortViewports = <(String, FlViewport)>[
      ('iPhone SE 667x375', flPhoneSE),
      ('iPhone 812x375 notch', flPhoneMiniNotch),
      ('Duo cover 678x466 strip at the bottom', flDuoCoverLandscapeBottomStrip),
      ('Duo cover 678x466 strip at the top', flDuoCoverLandscapeTopStrip),
    ];

    for (final (name, viewport) in shortViewports) {
      flTestApp('compact rail replaces the bottom bar: $name', (tester) async {
        await flPumpApp(tester, viewport);

        expect(tester.takeException(), isNull);
        for (var i = 0; i < 4; i++) {
          expect(
            find.byKey(ValueKey<String>('compactRailNavTile-$i')),
            findsOne,
          );
        }
        expect(find.byType(NavigationBar), findsNothing);
      });
    }

    flTestApp('the keyboard keeps the compact rail on the mode boundary', (
      tester,
    ) async {
      await flPumpApp(tester, flPhoneBoundary);
      expect(
        find.byKey(const ValueKey<String>('compactRailNavTile-0')),
        findsOne,
      );

      // The keyboard zeroes padding.bottom; viewPadding.bottom stays 34.
      tester.view.padding = FakeViewPadding.zero;
      tester.view.viewInsets = const FakeViewPadding(bottom: 200 * 3);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      await flSettle(tester, 10);

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('compactRailNavTile-0')),
        findsOne,
      );
      expect(find.byType(NavigationBar), findsNothing);
    });

    flTestApp('narrow portrait Now Playing transport fits (350x740)', (
      tester,
    ) async {
      final container = await flPumpApp(tester, flPhoneNarrowPortrait);
      await flOpenNowPlaying(tester, container);

      expect(tester.takeException(), isNull);
      flExpectNowPlayingControlsFit(
        tester,
        flPhoneNarrowPortrait,
        allActions: false,
      );
    });

    for (final (name, viewport, scale) in <(String, FlViewport, double)>[
      ('844x390', flPhoneLandscape, 1),
      ('932x430', flPhoneLandscapeLarge, 1),
      ('812x375', flPhoneMiniNotch, 1),
      ('667x375', flPhoneSE, 1),
      ('678x466 strip bottom', flDuoCoverLandscapeBottomStrip, 1),
      ('678x466 strip top', flDuoCoverLandscapeTopStrip, 1),
      ('667x375 text 1.3', flPhoneSE, 1.3),
    ]) {
      flTestApp('Now Playing fits: $name', (tester) async {
        final container = await flPumpApp(tester, viewport, textScale: scale);
        await flOpenNowPlaying(tester, container);

        expect(tester.takeException(), isNull);
        flExpectNowPlayingControlsFit(tester, viewport, allActions: false);
      });
    }

    flTestApp('car Now Playing counts the side inset once (812x375)', (
      tester,
    ) async {
      final container = await flPumpApp(tester, flPhoneMiniNotch);
      await flOpenNowPlaying(tester, container);

      // The shell pads the pane by the 44 dp notch; the page adds only 20/12.
      final page = tester.getRect(
        find.byKey(const ValueKey<String>('compact-wide-player-page')),
      );
      final row = tester.getRect(
        find
            .descendant(
              of: find.byKey(
                const ValueKey<String>('compact-wide-player-page'),
              ),
              matching: find.byType(Row),
            )
            .first,
      );
      expect(row.left - page.left, 20);
      expect(page.right - row.right, 12);
      expect(page.right, 812 - 44);
    });

    for (final (name, viewport, scale) in <(String, FlViewport, double)>[
      ('667x375', flPhoneSE, 1),
      ('812x375 notch', flPhoneMiniNotch, 1),
      ('678x466 strip bottom', flDuoCoverLandscapeBottomStrip, 1),
      ('678x466 strip top', flDuoCoverLandscapeTopStrip, 1),
      ('667x375 text 1.3', flPhoneSE, 1.3),
    ]) {
      for (final (page, location) in <(String, String)>[
        ('home', AppRoutes.home),
        ('albums', AppRoutes.librarySection('albums')),
        ('artists', AppRoutes.librarySection('artists')),
        ('search', AppRoutes.search),
        ('settings', AppRoutes.settings),
        ('album detail', AppRoutes.album('album-1')),
      ]) {
        flTestApp('$page clears the strips: $name', (tester) async {
          await flPumpApp(tester, viewport, textScale: scale);
          await flGo(tester, location);

          expect(tester.takeException(), isNull);
          // Nothing tappable sits under a status strip.
          final tappables = find.byWidgetPredicate(
            (w) => w is IconButton || w is ListTile || w is Tab,
          );
          for (final element in tappables.evaluate()) {
            final rect = tester.getRect(find.byWidget(element.widget));
            if (rect.bottom <= 0 || rect.top >= viewport.size.height) continue;
            expect(
              rect.top,
              greaterThanOrEqualTo(viewport.padding.top),
              reason: '${element.widget.runtimeType} $rect',
            );
          }
          final skip = tester.getRect(find.byIcon(Icons.pause_rounded));
          expect(
            skip.bottom,
            lessThanOrEqualTo(viewport.size.height - viewport.padding.bottom),
            reason: 'mini player play/pause $skip',
          );
        });
      }
    }

    // Rotation or a fold swaps the bottom-nav and compact-wide branches.
    for (final (name, portrait, landscape)
        in <(String, FlViewport, FlViewport)>[
          (
            'phone 375x667 and 667x375',
            (size: const Size(375, 667), padding: EdgeInsets.zero),
            flPhoneSE,
          ),
          (
            'Duo cover 466x678 and 678x466',
            flDuoFolded,
            flDuoCoverLandscapeBottomStrip,
          ),
        ]) {
      for (final queue in <bool>[false, true]) {
        flTestApp('rotating keeps state, ${queue ? 'queue' : 'player'} open: '
            '$name', (tester) async {
          final container = await flPumpApp(tester, portrait);
          await flGo(tester, AppRoutes.librarySection('playlists'));
          final location = GoRouter.of(
            tester.element(find.byType(Scaffold).first),
          ).routeInformationProvider.value.uri.toString();
          final overlay = container.read(playerOverlayStackProvider.notifier);
          queue ? overlay.showQueue() : overlay.expand();
          await flSettle(tester, 20);

          for (final viewport in <FlViewport>[landscape, portrait, landscape]) {
            await flResize(tester, viewport);
            expect(tester.takeException(), isNull, reason: '$viewport');
            final stack = container.read(playerOverlayStackProvider);
            expect(stack.isNotEmpty, true);
            if (viewport == landscape) {
              // Compact wide offers the queue as an in-pane panel instead.
              expect(stack, <PlayerOverlayRoute>[
                PlayerOverlayRoute.nowPlaying,
              ]);
            }
            expect(
              GoRouter.of(tester.element(find.byType(Scaffold).first))
                  .routeInformationProvider
                  .value
                  .uri
                  .toString(),
              location,
            );
          }
        });
      }

      flTestApp('rotating keeps the first visible album: $name', (
        tester,
      ) async {
        final container = await flPumpApp(tester, portrait);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode('grid');
        await flGo(tester, AppRoutes.librarySection('albums'));
        final position = flPageScrollable(tester).position;
        expect(position.maxScrollExtent, greaterThan(300));
        position.jumpTo(250);
        await flSettle(tester, 4);
        final before = flFirstVisibleCard(tester, AlbumCard);

        await flResize(tester, landscape);
        expect(tester.takeException(), isNull);
        flExpectInFirstRow(
          tester,
          AlbumCard,
          before,
          reason: 'landscape',
          atTop: true,
        );
        await flResize(tester, portrait);
        flExpectInFirstRow(
          tester,
          AlbumCard,
          before,
          reason: 'portrait',
          atTop: true,
        );
      });
    }
  });

  group('Search with the keyboard in the compact wide shell', () {
    // The page sits above the mini player, so the shell takes that height off
    // the keyboard inset: the page's own Scaffold must not count it twice.
    for (final (playback, scale, offline)
        in <(PlaybackSnapshot?, double, bool)>[
          (flPlaying, 1, false),
          (null, 1, false),
          (flPlaying, 1.3, false),
          (flPlaying, 1, true),
          (null, 1.3, true),
        ]) {
      flTestApp('iPhone SE landscape fits: playing=${playback != null} '
          'text x$scale offline=$offline', (tester) async {
        final container = await flPumpApp(
          tester,
          flPhoneSE,
          playback: playback,
          textScale: scale,
          extraOverrides: <Override>[
            ...flSearchOverrides(),
            if (offline) searchIsOfflineProvider.overrideWithValue(true),
          ],
        );
        await flGo(tester, AppRoutes.search);
        container.read(searchQueryProvider.notifier).submit('love');
        await flSettle(tester, 15);
        expect(find.byType(ChoiceChip), findsWidgets);

        tester.view.viewInsets = const FakeViewPadding(bottom: 205 * 3);
        addTearDown(tester.view.resetViewInsets);
        await tester.pump();
        await flSettle(tester, 10);

        expect(tester.takeException(), isNull);
        expect(find.byType(TextField), findsOne);
        expect(find.byType(ChoiceChip), findsNothing);

        // The filters make room for the results while the keyboard is up
        // and come back when it closes.
        tester.view.resetViewInsets();
        await tester.pump();
        await flSettle(tester, 10);
        expect(tester.takeException(), isNull);
        expect(find.byType(ChoiceChip), findsWidgets);
      });
    }
  });

  group('Sheets on the page navigator with the keyboard (compact wide)', () {
    // The sheet sits in the page's navigator, whose bottom edge is the mini
    // player's top. Its field must end at the keyboard's top, not above it.
    for (final keyboard in <double>[205, 120]) {
      flTestApp('a sheet field rides on the keyboard: ${keyboard.toInt()}', (
        tester,
      ) async {
        await flPumpApp(tester, flPhoneSE, extraOverrides: flSearchOverrides());
        await flGo(tester, AppRoutes.search);

        const fieldKey = Key('sheet-field');
        showModalBottomSheet<void>(
          context: tester.element(find.byType(TextField).first),
          useRootNavigator: false,
          isScrollControlled: true,
          builder: (context) => Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: const TextField(key: fieldKey),
          ),
        );
        await flSettle(tester, 8);
        expect(find.byKey(fieldKey), findsOne);

        tester.view.viewInsets = FakeViewPadding(bottom: keyboard * 3);
        addTearDown(tester.view.resetViewInsets);
        await tester.pump();
        await flSettle(tester, 10);

        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(find.byKey(fieldKey)).bottom,
          closeTo(375 - keyboard, 1),
        );
      });
    }
  });

  group('I29 navigation pill in the side status strip', () {
    const stripLeft = 466.0 - 84;
    const duoLeftStrip = (
      size: Size(466, 678),
      padding: EdgeInsets.fromLTRB(84, 0, 0, 34),
    );

    Finder tile(int i) => find.byKey(ValueKey<String>('compactRailNavTile-$i'));

    String location(WidgetTester tester) =>
        GoRouter.of(tester.element(find.byType(Scaffold).first))
            .routeInformationProvider
            .value
            .uri
            .toString();

    Rect pageRect(WidgetTester tester) => tester.getRect(
      find.byElementPredicate((e) => e == flPageScrollable(tester).context),
    );

    flTestApp('the pill replaces the bottom bar inside the strip', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoFolded);

      expect(tester.takeException(), isNull);
      expect(find.byType(NavigationBar), findsNothing);
      for (var i = 0; i < 4; i++) {
        expect(tile(i), findsOne);
        final rect = tester.getRect(tile(i));
        expect(rect.left, greaterThanOrEqualTo(stripLeft), reason: '$i $rect');
        expect(rect.right, lessThanOrEqualTo(466), reason: '$i $rect');
        expect(rect.top, greaterThanOrEqualTo(168), reason: '$i $rect');
        expect(rect.height, greaterThanOrEqualTo(44), reason: '$i $rect');
        expect(rect.width, greaterThanOrEqualTo(44), reason: '$i $rect');
      }
    });

    flTestApp('at the smallest strip (48 dp) the tiles are still 44 dp', (
      tester,
    ) async {
      await flPumpApp(tester, (
        size: const Size(466, 678),
        padding: const EdgeInsets.fromLTRB(0, 0, 48, 34),
      ));

      expect(find.byType(NavigationBar), findsNothing);
      for (var i = 0; i < 4; i++) {
        final rect = tester.getRect(tile(i));
        expect(rect.width, greaterThanOrEqualTo(44), reason: '$i $rect');
        expect(rect.height, greaterThanOrEqualTo(44), reason: '$i $rect');
        expect(rect.right, lessThanOrEqualTo(466), reason: '$i $rect');
      }
    });

    flTestApp('tapping each tile switches the tab; Home re-tap scrolls up', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoFolded);
      expect(location(tester), AppRoutes.home);

      for (final (i, expected) in <(int, String)>[
        (1, AppRoutes.library),
        (2, AppRoutes.search),
        (3, AppRoutes.settings),
        (0, AppRoutes.home),
      ]) {
        await tester.tap(tile(i));
        await flSettle(tester, 15);
        expect(location(tester), startsWith(expected), reason: 'tile $i');
      }

      final position = flPageScrollable(tester).position;
      expect(position.maxScrollExtent, greaterThan(100));
      position.jumpTo(100);
      await flSettle(tester, 2);
      await tester.tap(tile(0));
      await flSettle(tester, 8);
      expect(flPageScrollable(tester).position.pixels, 0);
    });

    flTestApp(
      'geometry: the page and the sheet stop above the home indicator',
      (tester) async {
        await flPumpApp(tester, flDuoFolded);

        // Floating card: 8 px above the home indicator, slot 76 tall.
        expect(tester.getRect(flMiniPlayerStrip()).bottom, 678 - 34 - 8);
        // S2d: the page scrolls under the card (the slot is bottom padding), so
        // it runs down to the home-indicator edge instead of stopping at the slot.
        expect(pageRect(tester).bottom, 678 - 34);
      },
    );

    flTestApp(
      'floating card clears the Android gesture area without an inset',
      (tester) async {
        await flPumpApp(tester, (
          size: const Size(466, 678),
          padding: const EdgeInsets.fromLTRB(0, 0, 84, 0),
        ));

        // No home-indicator inset and no bar under the card: 24 px floor.
        expect(
          tester.getRect(flMiniPlayerStrip()).bottom,
          lessThanOrEqualTo(678 - 24),
        );
        expect(pageRect(tester).bottom, 678);
      },
    );

    flTestApp('floating card and slot keep their size with the keyboard open', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoFolded);
      final card = tester.getRect(flMiniPlayerStrip());
      // The keyboard zeroes padding.bottom; viewPadding stays (r84, b34).
      tester.view.padding = const FakeViewPadding(right: 84 * 3);
      tester.view.viewInsets = const FakeViewPadding(bottom: 250 * 3);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      await flSettle(tester, 10);

      expect(tester.takeException(), isNull);
      final open = tester.getRect(flMiniPlayerStrip());
      expect(open.size, card.size);
      // The slot is the same 76 px: the card rides 8 px above the keyboard
      // (the Android gesture floor must not kick in once padding.bottom is 0).
      expect(open.bottom, 678 - 250 - 8);
      expect(pageRect(tester).bottom, 678 - 250);
    });

    Finder panelClip() => find
        .ancestor(
          of: find.byType(NowPlayingScreen, skipOffstage: false),
          matching: find.byType(ClipRRect, skipOffstage: false),
        )
        .first;

    Future<TestGesture> dragCardUp(WidgetTester tester, double dy) async {
      final gesture = await tester.startGesture(
        tester.getCenter(flMiniPlayerStrip()),
      );
      await gesture.moveBy(Offset(0, -dy));
      await tester.pump();
      addTearDown(gesture.up);
      return gesture;
    }

    flTestApp('docked: the panel is never clipped by the right system inset', (
      tester,
    ) async {
      await flPumpApp(
        tester,
        flDuoFolded,
        extraOverrides: [
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                miniPlayerStyle: 'docked',
              ),
            ),
          ),
        ],
      );
      await flSettle(tester, 10);

      await dragCardUp(tester, 24);
      final clip = tester.widget<ClipRRect>(panelClip());
      expect(clip.clipBehavior, Clip.none);
      expect(tester.getSize(panelClip()).width, 466);
    });

    flTestApp('floating: the panel window shrinks from the card and is gone at '
        'the edge fade', (tester) async {
      await flPumpApp(tester, flDuoFolded);
      final gesture = await dragCardUp(tester, 24);

      final clip = tester.widget<ClipRRect>(panelClip());
      expect(clip.clipBehavior, Clip.antiAlias);
      final size = tester.getSize(panelClip());
      final window = clip.clipper!.getClip(size);
      // One factor scales every inset and the radius, from the card's own.
      final f = window.left / 12;
      expect(f, inInclusiveRange(0.3, 1));
      expect(window.top, closeTo(4 * f, 0.01));
      expect(size.width - window.right, closeTo((12 + 84) * f, 0.01));
      expect(window.tlRadiusX, closeTo(16 * f, 0.01));

      // Past the 15% edge fade the window is gone: no clip at all.
      await gesture.moveBy(const Offset(0, -200));
      await tester.pump();
      expect(tester.widget<ClipRRect>(panelClip()).clipBehavior, Clip.none);
    });

    flTestApp('geometry without playback: the page runs to the inset', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoFolded, playback: null);

      expect(find.byIcon(Icons.pause_rounded), findsNothing);
      expect(pageRect(tester).bottom, 678 - 34);
    });

    flTestApp('Now Playing hides the pill and it returns on collapse', (
      tester,
    ) async {
      final container = await flPumpApp(tester, flDuoFolded);
      expect(tile(0).hitTestable(), findsOne);

      await flOpenNowPlaying(tester, container);
      expect(tester.takeException(), isNull);
      expect(tile(0).hitTestable(), findsNothing);

      container.read(playerOverlayStackProvider.notifier).collapse();
      await flSettle(tester, 20);
      expect(tile(0).hitTestable(), findsOne);
    });

    flTestApp('the queue overlay covers the pill', (tester) async {
      final container = await flPumpApp(tester, flDuoFolded);

      container.read(playerOverlayStackProvider.notifier).showQueue();
      await flSettle(tester, 20);
      expect(tester.takeException(), isNull);
      expect(tile(0).hitTestable(), findsNothing);
    });

    flTestApp('the alphabet rail keeps its gap left of the strip', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoFolded);
      await flGo(tester, AppRoutes.librarySection('artists'));

      final rail = tester.getRect(find.byKey(const Key('artistAlphabetRail')));
      expect(rail.right, stripLeft - 12);
    });

    flTestApp('a left strip puts the pill on the left', (tester) async {
      await flPumpApp(tester, duoLeftStrip);

      expect(find.byType(NavigationBar), findsNothing);
      for (var i = 0; i < 4; i++) {
        final rect = tester.getRect(tile(i));
        expect(rect.left, greaterThanOrEqualTo(0), reason: '$i $rect');
        expect(rect.right, lessThanOrEqualTo(84), reason: '$i $rect');
      }
    });

    // The full app only has an English locale: the shell's own side choice
    // (sideStripOf) is placed in a right-to-left stack, for both strips.
    for (final (name, insets, expectedLeft) in <(String, EdgeInsets, double)>[
      ('right strip', const EdgeInsets.fromLTRB(0, 0, 84, 34), 466 - 84),
      ('left strip', const EdgeInsets.fromLTRB(84, 0, 0, 34), 0),
    ]) {
      flTestApp('right to left: the strip is hardware, $name', (tester) async {
        AdaptiveContext? resolved;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.rtl,
            child: MediaQuery(
              data: MediaQueryData(
                size: const Size(466, 678),
                padding: insets,
                viewPadding: insets,
              ),
              child: Builder(
                builder: (context) {
                  resolved = resolveAdaptiveContextFor(
                    context,
                    desktopRuntimeOverride: false,
                  );
                  final (:onRight, :inset) = sideStripOf(
                    MediaQuery.viewPaddingOf(context),
                  );
                  return Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 466,
                      height: 678,
                      child: Stack(
                        children: <Widget>[
                          Positioned(
                            top: 168,
                            left: onRight ? null : 0,
                            right: onRight ? 0 : null,
                            width: inset,
                            child: const SizedBox(
                              key: Key('pill'),
                              height: 216,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );

        expect(resolved!.adaptiveShellMode, AdaptiveShellMode.sideStripNav);
        expect(
          tester.getRect(find.byKey(const Key('pill'))).left,
          expectedLeft,
        );
      });
    }

    // The keyboard shrinks the body, and the mini player rides above it. The
    // pill is part of that body, so it hides while it cannot fit beside the
    // player and returns with the bar-sized keyboard gone.
    for (final playback in <PlaybackSnapshot?>[flPlaying, null]) {
      flTestApp('the keyboard hides the pill on the Duo cover: '
          'playing=${playback != null}', (tester) async {
        final container = await flPumpApp(
          tester,
          flDuoFolded,
          playback: playback,
          extraOverrides: flSearchOverrides(),
        );
        await flGo(tester, AppRoutes.search);
        container.read(searchQueryProvider.notifier).submit('love');
        await flSettle(tester, 15);
        expect(tile(3), findsOne);

        tester.view.padding = const FakeViewPadding(right: 84 * 3);
        tester.view.viewInsets = const FakeViewPadding(bottom: 303 * 3);
        addTearDown(tester.view.resetViewInsets);
        await tester.pump();
        await flSettle(tester, 10);

        expect(tester.takeException(), isNull);
        expect(tile(3), findsNothing);
        expect(find.byType(NavigationBar), findsNothing);
        if (playback != null) {
          expect(
            tester.getRect(flMiniPlayerStrip()).bottom,
            lessThanOrEqualTo(678 - 303),
          );
        }

        tester.view.resetViewInsets();
        await tester.pump();
        await flSettle(tester, 10);
        expect(tile(3), findsOne);
      });
    }

    // Only the bottom inset differs between padding and viewPadding, and a
    // zero bottom can only make the strip fit, so the boundary is probed from
    // the bar side: 490 - 34 = 456 < 464 keeps the bar, 490 would fit.
    for (final (name, height, pill) in <(String, double, bool)>[
      ('keeps the bar just below the fit', 490, false),
      ('keeps the pill just at the fit', 498, true),
    ]) {
      flTestApp('the keyboard $name (viewPadding decides)', (tester) async {
        await flPumpApp(tester, (
          size: Size(466, height),
          padding: const EdgeInsets.fromLTRB(0, 0, 84, 34),
        ));
        await flGo(tester, AppRoutes.search);
        expect(tile(0).evaluate().length, pill ? 1 : 0);

        // The keyboard zeroes padding.bottom; viewPadding stays (r84, b34).
        tester.view.padding = const FakeViewPadding(right: 84 * 3);
        tester.view.viewPadding = const FakeViewPadding(
          right: 84 * 3,
          bottom: 34 * 3,
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 250 * 3);
        addTearDown(tester.view.resetViewInsets);
        await tester.pump();
        await flSettle(tester, 10);

        expect(tester.takeException(), isNull);
        // The mode is kept (no bar in the pill row). The pill itself hides
        // under the keyboard, which leaves no room for it.
        expect(tile(0), findsNothing);
        expect(find.byType(NavigationBar).evaluate().length, pill ? 0 : 1);

        if (pill) {
          tester.view.resetViewInsets();
          tester.view.padding = const FakeViewPadding(
            right: 84 * 3,
            bottom: 34 * 3,
          );
          await tester.pump();
          await flSettle(tester, 10);
          expect(tile(0), findsOne);
        }
      });
    }

    for (final withPlayer in <bool>[false, true]) {
      flTestApp('fold and unfold keep tab and first visible album, Now Playing '
          '${withPlayer ? 'open' : 'closed'}', (tester) async {
        final container = await flPumpApp(tester, flDuoFolded);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode('grid');
        await flGo(tester, AppRoutes.librarySection('albums'));
        final position = flPageScrollable(tester).position;
        expect(position.maxScrollExtent, greaterThan(300));
        position.jumpTo(250);
        await flSettle(tester, 4);
        final before = flFirstVisibleCard(tester, AlbumCard);
        final path = location(tester);
        if (withPlayer) {
          await flOpenNowPlaying(tester, container);
        }

        for (final viewport in <FlViewport>[
          flDuoPortrait,
          flDuoLandscapeStrip,
          flDuoFolded,
        ]) {
          await flResize(tester, viewport);
          expect(tester.takeException(), isNull, reason: '$viewport');
          expect(location(tester), path, reason: '$viewport');
          flExpectInFirstRow(
            tester,
            AlbumCard,
            before,
            reason: '$viewport',
            atTop: true,
          );
          final stack = container.read(playerOverlayStackProvider);
          expect(stack.isNotEmpty, withPlayer, reason: '$viewport');
          if (viewport == flDuoPortrait) {
            // The bottom bar appears unfolded, hidden under an open player.
            expect(find.byType(NavigationBar), findsOne);
            expect(
              find.byType(NavigationBar).hitTestable(),
              withPlayer ? findsNothing : findsOne,
            );
          }
        }
      });
    }

    for (final (name, viewport) in <(String, FlViewport)>[
      ('phone', flPhone),
      ('phone landscape', flPhoneLandscape),
      ('iPad split narrow', flIpadSplitNarrow),
    ]) {
      flTestApp('guard: $name keeps its own navigation', (tester) async {
        await flPumpApp(tester, viewport);

        expect(
          find.byType(NavigationBar).evaluate().length +
              find
                  .byKey(const ValueKey<String>('compactRailNavTile-0'))
                  .evaluate()
                  .length,
          1,
          reason: name,
        );
        // The pill starts below the status reserve only in the side strip.
        if (viewport == flPhone || viewport == flIpadSplitNarrow) {
          expect(find.byType(NavigationBar), findsOne);
        }
      });
    }
  });
}
