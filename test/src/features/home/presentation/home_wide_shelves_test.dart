import 'package:navis/src/api/models/internet_radio_station.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/home/presentation/home_shelves.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/content_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_theme.dart';

/// F3: Quick Picks and Browse by Genre fill the content width (right edge at
/// the heading's "See All") instead of bunching left on wide panes.
Future<void> _pump(
  WidgetTester tester,
  Widget child,
  double width, {
  ThemeData? theme,
}) async {
  setAdaptiveTestViewport(tester, Size(width, 900));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [subsonicApiProvider.overrideWith((_) => null)],
      child: MaterialApp(
        theme: testTheme(theme),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(alignment: Alignment.topLeft, child: child),
        ),
      ),
    ),
  );
  await tester.pump();
}

List<GenreSummary> _genres(int n) => <GenreSummary>[
  for (var i = 0; i < n; i++)
    GenreSummary(key: 'g$i', name: 'Genre $i', songCount: 10, albumCount: 1),
];

List<HomeQuickPick> _picks(int n) => <HomeQuickPick>[
  for (var i = 0; i < n; i++)
    HomeQuickPick(kind: HomeQuickPickKind.album, id: 'a$i', title: 'Album $i'),
];

/// The union of every laid-out tile with [prefix] in its key.
Rect _tiles(WidgetTester tester, String prefix) {
  final rects = <Rect>[
    for (final e
        in find
            .byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith(prefix),
            )
            .evaluate())
      tester.getRect(find.byWidget(e.widget)),
  ];
  return rects.reduce((a, b) => a.expandToInclude(b));
}

void main() {
  for (final width in <double>[1176, 1632]) {
    // 1176 / 1632: the content pane at 1280 / 1920 wide windows.
    testWidgets('genre tiles reach the right edge at $width', (tester) async {
      await _pump(
        tester,
        HomeGenreGrid(genres: _genres(12), horizontalPadding: 0),
        width,
      );
      expect(tester.takeException(), isNull);
      final tiles = _tiles(tester, 'homeGenre-');
      expect(tiles.left, 0);
      expect(tiles.right, moreOrLessEquals(width));
    });

    testWidgets('Quick Picks reach the right edge at $width', (tester) async {
      for (final n in <int>[4, 8]) {
        await _pump(
          tester,
          HomeQuickPicksGrid(picks: _picks(n), horizontalPadding: 0),
          width,
        );
        expect(tester.takeException(), isNull);
        final tiles = _tiles(tester, 'homeQuickPick-album');
        expect(tiles.left, 0);
        expect(tiles.right, moreOrLessEquals(width), reason: '$n picks');
      }
    });
  }

  testWidgets('phone 412: genres keep 150 wide tiles, picks stay as before', (
    tester,
  ) async {
    await _pump(
      tester,
      HomeGenreGrid(
        genres: _genres(12),
        horizontalPadding: 16,
        fillWidth: false,
      ),
      412,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('homeGenre-g0'))).width,
      150,
    );
    await _pump(
      tester,
      HomeQuickPicksGrid(picks: _picks(8), horizontalPadding: 16),
      412,
    );
    expect(
      tester.getSize(
        find.byKey(const ValueKey<String>('homeQuickPick-album-a0')),
      ),
      const Size(164, 56),
    );
    // Four picks fit and fill the 16 gutters, two rows tall.
    await _pump(
      tester,
      HomeQuickPicksGrid(picks: _picks(4), horizontalPadding: 16),
      412,
    );
    final tiles = _tiles(tester, 'homeQuickPick-album');
    expect(tiles.left, 16);
    expect(tiles.right, moreOrLessEquals(412 - 16));
    expect(tiles.height, 56 * 2 + 8);
  });

  testWidgets('phone genres (fillWidth false) keep 150 even when few', (
    tester,
  ) async {
    await _pump(
      tester,
      HomeGenreGrid(
        genres: _genres(3),
        horizontalPadding: 16,
        fillWidth: false,
      ),
      412,
    );
    expect(
      tester.getSize(find.byKey(const ValueKey<String>('homeGenre-g0'))).width,
      150,
    );
  });

  testWidgets('a pane too narrow for one row never scrolls a 1-row grid', (
    tester,
  ) async {
    // 8 picks at 1330: two rows would stretch past 320 but one row (8 x 164
    // plus gaps) does not fit, so the grid stays two rows with no scroll.
    await _pump(
      tester,
      HomeQuickPicksGrid(picks: _picks(8), horizontalPadding: 0),
      1330,
    );
    final tiles = _tiles(tester, 'homeQuickPick-album');
    expect(tiles.height, 56 * 2 + 8);
    expect(tiles.right, lessThanOrEqualTo(1330));
    expect(tiles.right, moreOrLessEquals(1330));
  });

  testWidgets('a single genre is one capped tile, not a pane-wide slab', (
    tester,
  ) async {
    await _pump(
      tester,
      HomeGenreGrid(genres: _genres(1), horizontalPadding: 0),
      1920,
    );
    final tile = tester.getSize(
      find.byKey(const ValueKey<String>('homeGenre-g0')),
    );
    expect(tile.width, 420);
    expect(tester.getSize(find.byType(HomeGenreGrid)).height, tile.height);
  });

  test('mixCardWidth stretches a few mixes to fill wide panes, capped', () {
    expect(ContentLayout.mixCardWidth(1176), 296);
    expect(ContentLayout.mixCardWidth(1176, count: 3), moreOrLessEquals(384));
    expect(ContentLayout.mixCardWidth(1176, count: 1), 440);
    expect(ContentLayout.mixCardWidth(1176, count: 4), 296);
    // Phones are unchanged.
    expect(ContentLayout.mixCardWidth(412, count: 3), 328);
  });

  // #1880: Genre and Radio tiles are one solid colour under Flat panels, the
  // darker one of their own pair, for the white text on them.
  for (final (name, flat, areas) in <(String, bool, FlatAreas)>[
    ('off', false, const FlatAreas()),
    ('surfaces off', true, const FlatAreas(surfaces: false)),
    ('all', true, const FlatAreas()),
  ]) {
    testWidgets('Flat $name: genre and radio tile fill', (tester) async {
      await _pump(
        tester,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            HomeGenreGrid(genres: _genres(1), horizontalPadding: 0),
            const HomeRadioRow(
              stations: <InternetRadioStation>[
                InternetRadioStation(
                  id: 'r',
                  name: 'R',
                  streamUrl: 'https://example.com/r',
                ),
              ],
              horizontalPadding: 0,
            ),
          ],
        ),
        1200,
        theme: buildDarkTheme(Colors.blue, flat: flat, flatAreas: areas),
      );
      for (final (key, seed) in [
        ('homeGenre-g0', 'g0'),
        ('homeRadioStation-r', 'rR'),
      ]) {
        final fill =
            tester
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: find.byKey(ValueKey<String>(key)),
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration;
        final gone = flat && areas.surfaces;
        expect(fill.gradient, gone ? isNull : homeTileGradient(seed));
        expect(fill.color, gone ? homeTileGradient(seed).colors.last : null);
      }
    });
  }
}
