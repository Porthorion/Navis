import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/internet_radio_station.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/features/home/presentation/home_shelves.dart';

Future<void> _pump(WidgetTester tester, Widget section) async {
  tester.view.physicalSize = const Size(390, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ListView(
            children: <Widget>[const SizedBox(height: 700), section],
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
}

double _verticalOffset(WidgetTester tester) => tester
    .state<ScrollableState>(find.byType(Scrollable).first)
    .position
    .pixels;

void main() {
  testWidgets('decade chips reveal the selection without scrolling Home', (
    tester,
  ) async {
    var selected = 2020;
    late StateSetter set;
    await _pump(
      tester,
      StatefulBuilder(
        builder: (context, setState) {
          set = setState;
          return HomeDecadeChips(
            decades: <int>[for (var d = 1950; d <= 2020; d += 10) d],
            selected: selected,
            onSelected: (d) => set(() => selected = d),
            horizontalPadding: 16,
          );
        },
      ),
    );
    expect(_verticalOffset(tester), 0);
    // Horizontal row scrolled to show the last chip.
    final row = tester.state<ScrollableState>(find.byType(Scrollable).at(1));
    expect(row.position.pixels, greaterThan(0));
    expect(_verticalOffset(tester), 0);

    // Selecting another decade keeps Home put as well.
    set(() => selected = 1950);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(_verticalOffset(tester), 0);
    expect(row.position.axis, Axis.horizontal);
    expect(row.position.pixels, 0);
  });

  testWidgets('genre and radio tiles clip their gradient (no outer Ink)', (
    tester,
  ) async {
    await _pump(
      tester,
      const Column(
        children: <Widget>[
          HomeGenreGrid(
            genres: <GenreSummary>[
              GenreSummary(
                key: 'rock',
                name: 'Rock',
                songCount: 3,
                albumCount: 1,
              ),
            ],
            horizontalPadding: 16,
          ),
          HomeRadioRow(
            stations: <InternetRadioStation>[
              InternetRadioStation(id: 's', name: 'S', streamUrl: 'http://x'),
            ],
            horizontalPadding: 16,
          ),
        ],
      ),
    );
    expect(find.byType(Ink), findsNothing);
    // Every InkWell paints on a Material inside the tile's own clip.
    expect(
      find.ancestor(of: find.byType(InkWell), matching: find.byType(ClipRRect)),
      findsNWidgets(2),
    );
  });
}
