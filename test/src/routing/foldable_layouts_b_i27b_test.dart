// Foldable and tablet layout fixes (issue #410, I27), split from one file so
// the parts run in parallel isolates. Shared harness: foldable_layouts_harness.dart.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/home/presentation/home_shelves.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/features/library/presentation/library_toolbar.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/entity_action_bar.dart';
import 'package:navis/src/common_widgets/liked_downloaded_filter_button.dart';
import 'package:navis/src/features/library/presentation/library_screen.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/app_shell.dart';

import 'foldable_layouts_harness.dart';

void main() {
  group('I27b', () {
    const stripLeft = 466.0 - 84;
    const paneRight = 951.0 - 84;

    /// The right edge of the furthest widget a finder matches.
    double maxRight(WidgetTester tester, Finder finder) {
      // Hit-testable: a TabBarView also lays out its neighbouring pages.
      final visible = finder.hitTestable();
      expect(visible, findsWidgets);
      return visible
          .evaluate()
          .map((e) => tester.getRect(find.byElementPredicate((x) => x == e)))
          .map((r) => r.right)
          .reduce((a, b) => a > b ? a : b);
    }

    void expectLeftOfStrip(WidgetTester tester, Finder finder, String name) {
      expect(
        maxRight(tester, finder),
        lessThanOrEqualTo(stripLeft),
        reason: name,
      );
    }

    final radioStations = <InternetRadioStation>[
      for (var i = 0; i < 4; i++)
        InternetRadioStation(
          id: 'st-$i',
          name: 'Late Night Station $i',
          streamUrl: 'https://radio.example.com/$i',
        ),
    ];

    // D1: the shell owns the horizontal safe area, so no page has to. Each
    // case measures a widget that ran under the strip before the fix: album
    // cards, the Liked strip, artist heart buttons and rows, playlist rows.
    for (final (name, section, mode) in <(String, String, String)>[
      ('albums', 'albums', 'grid'),
      ('liked', 'liked', 'grid'),
      ('artists grid', 'artists', 'grid'),
      ('artists list', 'artists', 'list'),
      ('playlists', 'playlists', 'grid'),
    ]) {
      flTestApp('D1 library $name clears the strip on the Duo cover', (
        tester,
      ) async {
        final container = await flPumpApp(tester, flDuoFolded);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode(mode);
        await flGo(tester, AppRoutes.librarySection(section));

        expect(tester.takeException(), isNull);
        final content = switch (name) {
          'albums' => find.byType(AlbumCard),
          // Liked leads with a strip of albums that scrolls sideways.
          'liked' => find.byWidgetPredicate(
            (w) => w is ListView && w.scrollDirection == Axis.horizontal,
          ),
          'artists grid' => find.byType(IconButton),
          'artists list' => find.byType(ListTile),
          _ => find.byType(ListTile),
        };
        expectLeftOfStrip(tester, content, name);
        if (section == 'albums') {
          // The sort lives in the toolbar's funnel on touch layouts.
          expectLeftOfStrip(
            tester,
            find.byType(LikedDownloadedFilterButton),
            'albums funnel',
          );
        }
      });
    }

    flTestApp('D1 radio clears the strip on the Duo cover', (tester) async {
      await flPumpApp(tester, flDuoFolded, radioStations: radioStations);
      await flGo(tester, AppRoutes.librarySection('radio'));

      expect(tester.takeException(), isNull);
      // The filter field opens from the toolbar's search icon.
      expectLeftOfStrip(
        tester,
        find.descendant(
          of: find.byType(LibraryToolbar),
          matching: find.byIcon(Icons.search),
        ),
        'search icon',
      );
      expectLeftOfStrip(
        tester,
        find.byKey(const ValueKey<String>('radioAddFab')),
        'add station plus',
      );
      expectLeftOfStrip(
        tester,
        find.byKey(const ValueKey<String>('radioStation-st-0')),
        'station card',
      );
      expectLeftOfStrip(
        tester,
        find.byIcon(Icons.play_arrow_rounded),
        'station play button',
      );
    });

    flTestApp('D1 search clears the strip on the Duo cover', (tester) async {
      final container = await flPumpApp(
        tester,
        flDuoFolded,
        extraOverrides: flSearchOverrides(),
      );
      await flGo(tester, AppRoutes.search);
      container.read(searchQueryProvider.notifier).submit('love');
      await flSettle(tester, 15);

      expect(tester.takeException(), isNull);
      expectLeftOfStrip(
        tester,
        find.byKey(const ValueKey<String>('search-top-result-0')),
        'top result',
      );
      expectLeftOfStrip(tester, find.byType(ChoiceChip), 'filter chips');
      expectLeftOfStrip(tester, find.byType(TextField), 'search field');
    });

    for (final (name, route) in <(String, String)>[
      ('home', AppRoutes.home),
      ('settings', AppRoutes.settings),
    ]) {
      flTestApp('D1 $name still clears the strip (regression guard)', (
        tester,
      ) async {
        await flPumpApp(tester, flDuoFolded);
        await flGo(tester, route);

        expect(tester.takeException(), isNull);
        // Quick Picks scrolls sideways, so a peeking tile's title runs past
        // the pane's clip; the grid itself is checked instead.
        final texts = find.byElementPredicate(
          (e) =>
              e.widget is Text &&
              e.findAncestorWidgetOfExactType<HomeQuickPicksGrid>() == null,
        );
        expectLeftOfStrip(tester, texts, name);
        if (name == 'home') {
          expectLeftOfStrip(
            tester,
            find.byType(HomeQuickPicksGrid),
            'quick picks',
          );
        }
      });
    }

    flTestApp('D1 library albums stay left of the strip in the rail pane', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoLandscapeStrip);
      await flGo(tester, AppRoutes.librarySection('albums'));

      expect(tester.takeException(), isNull);
      expect(
        maxRight(tester, find.byType(AlbumCard)),
        lessThanOrEqualTo(paneRight),
      );
      expect(
        maxRight(tester, find.byType(LikedDownloadedFilterButton)),
        lessThanOrEqualTo(paneRight),
      );
    });

    // D2: the rail no longer takes the right strip as its own left padding.
    flTestApp('D2 rail is 220 wide beside a right strip', (tester) async {
      await flPumpApp(tester, flDuoLandscapeStrip);

      final railColor = Theme.of(tester.element(find.byType(Scaffold).first))
          .colorScheme
          .surfaceContainerLow;
      final rail = tester.getRect(
        find
            .ancestor(
              of: find.text('Home').first,
              matching: find.byWidgetPredicate(
                (w) => w is Material && w.color == railColor,
              ),
            )
            .first,
      );
      expect(rail.left, 0);
      expect(rail.width, 80);
    });

    // D3: a collapsed Now Playing overlay paints nothing into the window.
    // N0: it is a window-level layer now, so its clip is the whole window and
    // the collapsed page sits fully below it (it used to clip to the pane).
    flTestApp('D3 collapsed Now Playing does not paint into the bottom inset', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoLandscapeStrip);

      final clip = find.ancestor(
        of: find.byType(NowPlayingScreen),
        matching: find.byType(ClipRect),
      );
      final bottoms = clip
          .evaluate()
          .map((e) => tester.getRect(find.byElementPredicate((x) => x == e)))
          .map((r) => r.bottom);
      expect(bottoms, contains(669));
      expect(tester.getRect(find.byType(NowPlayingScreen)).top, 669);
    });
  });

  group('I27b review fixes', () {
    const stripLeft = 466.0 - 84;
    // The page's side margin (the albums grid uses 12).
    const gutter = 12.0;

    Rect railBox(WidgetTester tester) {
      final railColor = Theme.of(tester.element(find.byType(Scaffold).first))
          .colorScheme
          .surfaceContainerLow;
      return tester.getRect(
        find
            .ancestor(
              of: find.text('Home').first,
              matching: find.byWidgetPredicate(
                (w) => w is Material && w.color == railColor,
              ),
            )
            .first,
      );
    }

    flTestApp(
      'rail background reaches a left notch and its content clears it',
      (tester) async {
        await flPumpApp(tester, flDuoLandscapeNotch);

        expect(tester.takeException(), isNull);
        expect(railBox(tester).left, 0);
        expect(
          tester.getRect(find.text('Home').first).left,
          greaterThanOrEqualTo(48),
        );
      },
    );

    flTestApp('a right strip does not widen the rail, and the pane clears it', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoLandscapeStrip);
      await flGo(tester, AppRoutes.librarySection('albums'));

      final rail = railBox(tester);
      expect(rail.left, 0);
      expect(rail.width, 80);
      expect(
        tester.getRect(find.byType(TabBarView)).right,
        lessThanOrEqualTo(951 - 84),
      );
    });

    // Folding to the cover mounts the pill, unfolding the bar: neither may
    // flash over an open player for the first frame.
    flTestApp('mounting the sheet already open hides the bar on frame one', (
      tester,
    ) async {
      final container = await flPumpApp(tester, flDuoLandscape);
      await flOpenNowPlaying(tester, container);
      // Unfold to portrait: exactly one frame builds the bottom-bar shell.
      flSetView(tester, flDuoPortrait);
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.byType(NavigationBar)).top,
        greaterThanOrEqualTo(951),
        reason: 'the bar must not flash over the open player',
      );
    });

    flTestApp('mounting the sheet already open hides the pill on frame one', (
      tester,
    ) async {
      final container = await flPumpApp(tester, flDuoLandscape);
      await flOpenNowPlaying(tester, container);
      // Fold: exactly one frame builds the side-strip shell.
      flSetView(tester, flDuoFolded);
      await tester.pump();

      expect(tester.takeException(), isNull);
      final tile = find.byKey(const ValueKey<String>('compactRailNavTile-0'));
      expect(tile.hitTestable(), findsNothing);
      expect(
        tester
            .widget<Opacity>(
              find.ancestor(of: tile, matching: find.byType(Opacity)).first,
            )
            .opacity,
        0,
        reason: 'the pill must not flash over the open player',
      );
    });

    for (final mode in <String>['grid', 'list']) {
      flTestApp('alphabet rail keeps a gap before the strip: artists $mode', (
        tester,
      ) async {
        final container = await flPumpApp(tester, flDuoFolded);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode(mode);
        await flGo(tester, AppRoutes.librarySection('artists'));

        final rail = tester.getRect(
          find.byKey(const Key('artistAlphabetRail')),
        );
        expect(rail.right, stripLeft - gutter);
      });
    }

    flTestApp('alphabet rail stays put on a phone without a side inset', (
      tester,
    ) async {
      await flPumpApp(tester, flPhone);
      await flGo(tester, AppRoutes.librarySection('artists'));

      expect(
        tester.getRect(find.byKey(const Key('artistAlphabetRail'))).right,
        393,
      );
    });

    flTestApp('alphabet rail keeps its gap beside the rail pane', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoLandscapeStrip);
      await flGo(tester, AppRoutes.librarySection('artists'));

      expect(
        tester.getRect(find.byKey(const Key('artistAlphabetRail'))).right,
        951 - 84 - gutter,
      );
    });

    // The rail keeps a gap before the strip, so the grid and the list must
    // reserve that gap too: no avatar or name may sit under the rail.
    for (final (name, viewport) in <(String, FlViewport)>[
      ('Duo cover', flDuoFolded),
      ('unfolded landscape with the strip', flDuoLandscapeStrip),
    ]) {
      for (final mode in <String>['grid', 'list']) {
        flTestApp('artists $mode content clears the alphabet rail: $name', (
          tester,
        ) async {
          final container = await flPumpApp(tester, viewport);
          await container
              .read(navisDatabaseProvider)
              .appSettingsDao
              .updateArtistViewMode(mode);
          await flGo(tester, AppRoutes.librarySection('artists'));

          final rail = tester.getRect(
            find.byKey(const Key('artistAlphabetRail')),
          );
          final content = <Finder>[
            find.descendant(
              of: find.byType(ArtistCard),
              matching: find.byType(CoverArtImage),
            ),
            find.descendant(
              of: find.byType(ArtistCard),
              matching: find.byType(Text),
            ),
          ];
          for (final finder in content) {
            final visible = finder.hitTestable();
            expect(visible, findsWidgets);
            for (final element in visible.evaluate()) {
              final box = tester.getRect(
                find.byElementPredicate((e) => e == element),
              );
              expect(
                box.right,
                lessThanOrEqualTo(rail.left),
                reason: '$mode content $box under the rail $rail',
              );
            }
          }
        });
      }
    }

    flTestApp('other right edge controls already leave a gap on the cover', (
      tester,
    ) async {
      await flPumpApp(
        tester,
        flDuoFolded,
        radioStations: <InternetRadioStation>[
          InternetRadioStation(
            id: 'st-0',
            name: 'Late Night Station',
            streamUrl: 'https://radio.example.com/0',
          ),
        ],
      );
      // A toolbar button's glyph sits 12 dp inside its tap box, so the glyph
      // keeps the gutter clear of the strip while the box ends at the page edge.
      double glyphRight(Finder button) => tester
          .getRect(
            find.descendant(of: button, matching: find.byType(Icon)).first,
          )
          .right;
      await flGo(tester, AppRoutes.librarySection('playlists'));
      expect(
        glyphRight(find.byKey(const ValueKey<String>('libraryPlaylistsAdd'))),
        lessThanOrEqualTo(stripLeft - gutter),
      );
      await flGo(tester, AppRoutes.librarySection('radio'));
      expect(
        glyphRight(find.byKey(const ValueKey<String>('radioAddFab'))),
        lessThanOrEqualTo(stripLeft - gutter),
      );
      await flGo(tester, AppRoutes.librarySection('albums'));
      expect(
        glyphRight(find.byType(LikedDownloadedFilterButton)),
        lessThanOrEqualTo(stripLeft - gutter),
      );
    });
  });

  // RF1-c: a touch row's selected fill is Ink; it must paint on a Material
  // inside the list viewport, not on one above the status-bar inset.
  flTestApp('two-pane Settings: the selected row fills inside its list', (
    tester,
  ) async {
    await flPumpApp(tester, (
      size: const Size(800, 1280),
      padding: const EdgeInsets.only(top: 40),
    ));
    await flGo(tester, AppRoutes.settings);

    final tile = find.byWidgetPredicate((w) => w is ListTile && w.selected);
    expect(tile, findsOneWidget);
    final list = find.ancestor(of: tile, matching: find.byType(Scrollable));
    expect(
      find.descendant(
        of: list.first,
        matching: find.ancestor(of: tile, matching: find.byType(Material)),
      ),
      findsWidgets,
    );
  });

  group('I27b pane drops the rail-side inset', () {
    for (final (name, viewport) in <(String, FlViewport)>[
      (
        'no inset',
        (size: Size(951, 669), padding: EdgeInsets.only(bottom: 34)),
      ),
      ('left notch 48', flDuoLandscapeNotch),
    ]) {
      flTestApp('page content offset from the rail: $name', (tester) async {
        await flPumpApp(tester, viewport);
        await flGo(tester, AppRoutes.settings);

        expect(tester.takeException(), isNull);
        final railColor = Theme.of(tester.element(find.byType(Scaffold).first))
            .colorScheme
            .surfaceContainerLow;
        final rail = tester.getRect(
          find
              .ancestor(
                of: find.text('Home').first,
                matching: find.byWidgetPredicate(
                  (w) => w is Material && w.color == railColor,
                ),
              )
              .first,
        );
        // The pane's leftmost text, past the rail.
        final texts = find
            .byType(Text)
            .hitTestable()
            .evaluate()
            .where(
              (e) =>
                  tester.getRect(find.byElementPredicate((x) => x == e)).left >
                  rail.right,
            );
        final first = texts.reduce(
          (a, b) =>
              tester.getRect(find.byElementPredicate((x) => x == a)).left <=
                  tester.getRect(find.byElementPredicate((x) => x == b)).left
              ? a
              : b,
        );
        final left = tester
            .getRect(find.byElementPredicate((x) => x == first))
            .left;
        // Settings is two-pane here (touch gate: non-phone, width >= 744):
        // the leftmost text is the floating index's title, the touch gutter
        // from the rail plus the index's own 4 dp title inset
        // (`_SettingsIndexPane`, touch). No notch inset is added on top.
        expect(left - rail.right, kSettingsPaneTouchGutter + 4);
        final context = first;
        expect(MediaQuery.paddingOf(context).left, 0);
        expect(MediaQuery.paddingOf(context).right, 0);
      });
    }

    // The full app only has an English locale, so the right-to-left shell
    // cannot be pumped: the same composition is built from its pieces.
    flTestApp('right to left: each side takes only its own inset', (
      tester,
    ) async {
      EdgeInsets? railPadding;
      EdgeInsets? panePadding;
      const insets = EdgeInsets.fromLTRB(0, 0, 84, 0);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(951, 669), padding: insets),
            child: Row(
              children: <Widget>[
                // RTL: the rail is on the right, the pane on the left.
                Expanded(
                  child: SafeArea(
                    left: true,
                    right: false,
                    child: SideInsetsConsumed(
                      child: Builder(
                        builder: (context) {
                          panePadding = MediaQuery.paddingOf(context);
                          return const SizedBox();
                        },
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 270,
                  child: SafeArea(
                    left: false,
                    right: true,
                    child: SideInsetsConsumed(
                      child: Builder(
                        builder: (context) {
                          railPadding = MediaQuery.paddingOf(context);
                          return const SizedBox();
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(railPadding, EdgeInsets.zero);
      expect(panePadding, EdgeInsets.zero);
    });
  });

  group('I27b tabs, search and album', () {
    void expectOneLine(RenderParagraph paragraph, String? label) {
      expect(flLineCount(paragraph), 1, reason: '$label wraps');
      expect(paragraph.didExceedMaxLines, isFalse, reason: '$label');
    }

    final pickerButton = find.byKey(
      const ValueKey<String>('libraryPagePickerButton'),
    );

    /// The Library's page title is on one line, inside the pane, with its
    /// dashes under it (touch layouts have no tab bar).
    void expectHeaderFits(WidgetTester tester) {
      expect(pickerButton, findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('libraryPageDashes')),
        findsOneWidget,
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: pickerButton, matching: find.byType(Text)).first,
      );
      expectOneLine(paragraph, 'Library page title');
      final pane = tester.getRect(find.byType(LibraryScreen));
      final button = tester.getRect(pickerButton);
      expect(button.left, greaterThanOrEqualTo(pane.left));
      expect(button.right, lessThanOrEqualTo(pane.right));
    }

    /// Touch layouts have no rail sub-links (S1a) and no tab bar (L1a): the
    /// page shows its title picker.
    void expectSectionsInline(WidgetTester tester) {
      expect(find.byType(TabBar), findsNothing);
      expectHeaderFits(tester);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'railLibrarySection-',
              ),
        ),
        findsNothing,
      );
    }

    flTestApp('D4 Library sections fit beside the rail', (tester) async {
      await flPumpApp(tester, flDuoLandscapeStrip);
      await flGo(tester, AppRoutes.librarySection('albums'));

      expect(tester.takeException(), isNull);
      expectSectionsInline(tester);
    });

    flTestApp('D4 larger text keeps the page title on one line', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoLandscapeStrip, textScale: 1.6);
      await flGo(tester, AppRoutes.librarySection('albums'));

      expect(tester.takeException(), isNull);
      expectSectionsInline(tester);
    });

    // The header fits the page's own width, so no size clips the title.
    for (final (name, viewport) in <(String, FlViewport)>[
      ('phone 393x852', flPhone),
      ('Duo folded', flDuoFolded),
      ('Duo portrait 669', flDuoPortrait),
      ('iPad landscape 1024', flIpadLandscape),
    ]) {
      flTestApp('D4 title is not clipped (regression guard): $name', (
        tester,
      ) async {
        await flPumpApp(tester, viewport);
        await flGo(tester, AppRoutes.librarySection('albums'));

        expect(tester.takeException(), isNull);
        expectSectionsInline(tester);
      });
    }

    // The Top Results section is 649 dp wide beside the 80 px rail on the Duo
    // with its right strip, 733 without it, 806 on a 1024 iPad, 507 in an iPad
    // Split View pane and 671 in the narrowest desktop window: the row layout
    // starts at 560.
    for (final (name, viewport, desktop, row)
        in <(String, FlViewport, bool, bool)>[
          ('iPad split 507', flIpadSplitNarrow, false, false),
          (
            'Duo landscape with the strip (649 dp)',
            flDuoLandscapeStrip,
            false,
            true,
          ),
          ('Duo landscape (733 dp)', flDuoLandscape, false, true),
          ('iPad landscape 1024 (806 dp)', flIpadLandscape, false, true),
          (
            'narrowest desktop window (671 dp)',
            (size: const Size(800, 600), padding: EdgeInsets.zero),
            true,
            true,
          ),
        ]) {
      flTestApp(
        row
            ? 'D5 Top Results keep the row (regression guard): $name'
            : 'D5 Top Results fit: $name',
        (tester) async {
          final container = await flPumpApp(
            tester,
            viewport,
            desktopRuntime: desktop,
            extraOverrides: flSearchOverrides(),
          );
          await flGo(tester, AppRoutes.search);
          container.read(searchQueryProvider.notifier).submit('love');
          await flSettle(tester, 15);

          expect(tester.takeException(), isNull);
          final hero = find.byKey(
            const ValueKey<String>('search-top-result-0'),
          );
          final tile = find.byKey(
            const ValueKey<String>('search-top-result-1'),
          );
          final title = tester.renderObject<RenderParagraph>(
            find.descendant(of: hero, matching: find.text('Lovely')).first,
          );
          expect(flLineCount(title), 1);
          // One row of three, or the hero over two tiles.
          expect(tester.getTopLeft(hero).dy == tester.getTopLeft(tile).dy, row);
        },
      );
    }

    flTestApp('D6 folded album title stays left of the strip', (tester) async {
      await flPumpApp(tester, flDuoFolded);
      await flGo(tester, AppRoutes.album('album-1'));

      expect(tester.takeException(), isNull);
      final title = find.descendant(
        of: find.byType(FlexibleSpaceBar),
        matching: find.text('Moon Album 1'),
      );
      expect(tester.getRect(title.first).right, lessThanOrEqualTo(382));
      expect(tester.getRect(find.byType(FlexibleSpaceBar)).width, 382);
    });

    Rect playButton(WidgetTester tester) => tester.getRect(
      find
          .descendant(
            of: find.byType(EntityActionBar),
            matching: find.byType(IconButton),
          )
          .first,
    );

    flTestApp('D6 unfolded album beside the rail uses the header row', (
      tester,
    ) async {
      await flPumpApp(tester, flDuoLandscapeStrip);
      await flGo(tester, AppRoutes.album('album-1'));

      expect(tester.takeException(), isNull);
      // The 80 px rail leaves a 787 px pane, so the wide-detail header row
      // (cover left, no hero) applies, as on desktop.
      expect(find.byType(FlexibleSpaceBar), findsNothing);
    });

    flTestApp('D6 split view album Play lines up with the text inset', (
      tester,
    ) async {
      await flPumpApp(tester, flIpadSplitWide);
      await flGo(tester, AppRoutes.album('album-1'));

      expect(tester.takeException(), isNull);
      final pane = tester.getRect(find.byType(FlexibleSpaceBar));
      expect(playButton(tester).left - pane.left, 16);
    });

    flTestApp('D6 phone album Play lines up with the text inset', (
      tester,
    ) async {
      await flPumpApp(tester, flPhone);
      await flGo(tester, AppRoutes.album('album-1'));

      expect(tester.takeException(), isNull);
      expect(playButton(tester).left, 16);
    });

    flTestApp('D7 folding with Now Playing open does not throw', (
      tester,
    ) async {
      final container = await flPumpApp(tester, flDuoLandscape);
      await flOpenNowPlaying(tester, container);
      await flResize(tester, flDuoFolded);

      expect(tester.takeException(), isNull);
      expect(container.read(playerOverlayStackProvider).isNotEmpty, isTrue);
    });
  });
}
