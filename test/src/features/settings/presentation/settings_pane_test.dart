import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/routing/app_routes.dart';

void main() {
  group('settingsTwoPane gate', () {
    bool desktop(double width) => settingsTwoPane(
      desktopShell: true,
      phoneFormFactor: false,
      windowWidth: width,
    );
    bool touch(double width, {bool phone = false}) => settingsTwoPane(
      desktopShell: false,
      phoneFormFactor: phone,
      windowWidth: width,
    );

    test('desktop windows from 950 are two-pane, monotonic to 1920', () {
      for (final width in <double>[960, 1050, 1280, 1920]) {
        expect(desktop(width), isTrue, reason: '$width');
      }
      for (final width in <double>[800, 900, 949]) {
        expect(desktop(width), isFalse, reason: '$width');
      }
      var seen = false;
      for (var width = 900.0; width <= 1920; width += 10) {
        seen = seen || desktop(width);
        expect(desktop(width), seen, reason: '$width');
      }
    });

    test('touch tablets are two-pane from 744 in either orientation', () {
      for (final width in <double>[744, 768, 834, 1024, 1194, 1280]) {
        expect(touch(width), isTrue, reason: '$width');
      }
      for (final width in <double>[678, 743]) {
        expect(touch(width), isFalse, reason: '$width');
      }
      expect(touch(844, phone: true), isFalse);
      expect(touch(1280, phone: true), isFalse);
    });
  });

  group('settingsPageAt', () {
    SettingsPage? at(String location) => settingsPageAt(Uri.parse(location));

    test('every page selects itself, shortcuts selects Desktop', () {
      for (final page in SettingsPage.values) {
        expect(at(page.location), switch (page) {
          SettingsPage.shortcuts => SettingsPage.desktop,
          SettingsPage.androidAuto => SettingsPage.interface,
          _ => page,
        }, reason: page.name);
      }
    });

    test('the root selects Playback and sub-pages select their parent', () {
      expect(at(AppRoutes.settings), SettingsPage.playback);
      expect(at('${AppRoutes.settings}/'), SettingsPage.playback);
      expect(at(AppearancePage.shape.location), SettingsPage.appearance);
      expect(at(AppRoutes.changelog), SettingsPage.about);
      expect(at(AppRoutes.privacy), SettingsPage.about);
      expect(at(AppRoutes.licenses), SettingsPage.about);
      expect(at(AppRoutes.matchFlow), SettingsPage.playback);
      expect(at(AppRoutes.downloadsManage), SettingsPage.downloads);
      expect(at('${AppRoutes.equalizer}?x=1'), SettingsPage.equalizer);
    });

    test('cast device settings highlight Playback; other places none', () {
      expect(at(AppRoutes.castDeviceSettings('dev-1')), SettingsPage.playback);
      expect(at(AppRoutes.library), isNull);
      expect(at(AppRoutes.home), isNull);
      // A shared prefix is not a page: downloads is not desktop.
      expect(at(SettingsPage.downloads.location), SettingsPage.downloads);
    });
  });

  group('settingsPaneLayout', () {
    ({double pageColumn, double? previewColumn}) layout(
      double body, {
      bool desktop = true,
    }) => settingsPaneLayout(body: body, desktopShell: desktop);

    // body, pageColumn, previewColumn (null: band)
    const desktopRows = <(double, double, double?)>[
      (887, 559, null), // 960 with the icon sidebar
      (1026, 698, null),
      (1039, 711, null), // 1280 with the full sidebar
      (1099, 771, null),
      (1100, 772, 260),
      (1199, 871, 359), // 1440 with the full sidebar
      (1207, 879, 360), // 1280 with the icon sidebar
      (1367, 1039, 360),
      (1679, 1351, 360), // 1920
      (2319, 1991, 360), // 2560
    ];
    const touchRows = <(double, double, double?)>[
      (744, 368, null),
      (768, 392, null),
      (820, 444, null),
      (834, 458, null),
      (952, 576, null), // iPad 13 portrait with the rail
      (1114, 738, null), // iPad 11 landscape: options would be 466
      (1127, 751, null),
      (1128, 752, 240),
      (1200, 824, 312), // Android tablet 1280x800
    ];

    test('desktop: panel 280 and two 24 insets leave the page column', () {
      for (final (body, page, preview) in desktopRows) {
        final l = layout(body);
        expect(
          (l.pageColumn, l.previewColumn),
          (page, preview),
          reason: '$body',
        );
      }
    });

    test('touch: floating index with two 32 gutters', () {
      for (final (body, page, preview) in touchRows) {
        final l = layout(body, desktop: false);
        expect(
          (l.pageColumn, l.previewColumn),
          (page, preview),
          reason: '$body',
        );
      }
    });

    test('options stay >= 480 beside any preview column, at every width', () {
      for (final desktop in <bool>[true, false]) {
        for (var body = 400.0; body <= 3200; body++) {
          final l = layout(body, desktop: desktop);
          final preview = l.previewColumn;
          if (preview == null) continue;
          final options = (l.pageColumn - kSettingsPaneGap - preview).clamp(
            0.0,
            kSettingsPageMeasure,
          );
          expect(options, greaterThanOrEqualTo(kSettingsOptionsMin));
          expect(
            preview,
            inInclusiveRange(
              kSettingsPreviewColumnMin,
              kSettingsPreviewColumnMax,
            ),
          );
        }
      }
    });

    test('the band replaces the column below 1100 of body', () {
      expect(layout(1099).previewColumn, isNull);
      expect(layout(1100).previewColumn, isNotNull);
    });

    test('the page column grows with the body, no cap', () {
      expect(layout(5000).pageColumn, 5000 - 328);
      expect(layout(5000, desktop: false).pageColumn, 5000 - 376);
    });
  });

  group('settingsColumnCount', () {
    /// Pumps [probe] under a pane whose page area is [area] wide (the page
    /// column minus the two 24 page paddings).
    Future<T> read<T>(
      WidgetTester tester,
      double? area,
      T Function(BuildContext) probe,
    ) async {
      late T result;
      Widget child = Builder(
        builder: (context) {
          result = probe(context);
          return const SizedBox();
        },
      );
      if (area != null) {
        child = SettingsPaneScope(
          pageColumn: area + 48,
          previewColumn: null,
          child: child,
        );
      }
      await tester.pumpWidget(child);
      return result;
    }

    testWidgets('1 below 1168, 2 from 1168, 3 from 1900, 1 outside the pane', (
      tester,
    ) async {
      for (final (area, count) in <(double, int)>[
        (1167, 1),
        (1168, 2),
        (1899, 2),
        (1900, 3),
        (3000, 3),
      ]) {
        expect(
          await read(tester, area, settingsColumnCount),
          count,
          reason: '$area',
        );
        expect(
          await read(tester, area, settingsTwoColumns),
          count >= 2,
          reason: '$area',
        );
      }
      expect(await read(tester, null, settingsColumnCount), 1);
    });

    testWidgets(
      'split uses the markers of the column count, never renders them',
      (tester) async {
        Widget item(int i) => SizedBox(key: ValueKey(i));
        List<Widget> children() => <Widget>[
          item(0),
          const SettingsColumnBreak(columns: {2, 3}),
          item(1),
          const SettingsColumnBreak(columns: {3}),
          item(2),
        ];
        // 3 columns: both markers apply.
        var out = await read(
          tester,
          2000,
          (c) => SettingsColumns.split(c, children()),
        );
        expect(out.single, isA<SettingsColumns>());
        expect((out.single as SettingsColumns).columns.map((c) => c.length), [
          1,
          1,
          1,
        ]);
        // 2 columns: only the {2} marker applies and the {3} one is dropped.
        out = await read(
          tester,
          1400,
          (c) => SettingsColumns.split(c, children()),
        );
        expect((out.single as SettingsColumns).columns.map((c) => c.length), [
          1,
          2,
        ]);
        // 1 column: markers are removed, no SettingsColumns.
        out = await read(
          tester,
          800,
          (c) => SettingsColumns.split(c, children()),
        );
        expect(out.length, 3);
        expect(out.whereType<SettingsColumnBreak>(), isEmpty);
        expect(out.whereType<SettingsColumns>(), isEmpty);
      },
    );

    testWidgets('a {2}-only marker at 3 columns falls back to 2 columns', (
      tester,
    ) async {
      final out = await read(
        tester,
        2000,
        (c) => SettingsColumns.split(c, <Widget>[
          const SizedBox(),
          const SettingsColumnBreak(),
          const SizedBox(),
        ]),
      );
      expect((out.single as SettingsColumns).columns.length, 2);
    });

    testWidgets('rendered columns never contain a marker', (tester) async {
      // Three fixed 560 columns need a wide window.
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(2200, 800);
      addTearDown(tester.view.reset);
      late List<Widget> out;
      await tester.pumpWidget(
        MaterialApp(
          home: SettingsPaneScope(
            pageColumn: 2048,
            previewColumn: null,
            child: Builder(
              builder: (context) {
                out = SettingsColumns.split(context, <Widget>[
                  const Text('a'),
                  const SettingsColumnBreak(columns: {2, 3}),
                  const Text('b'),
                  const SettingsColumnBreak(columns: {3}),
                  const Text('c'),
                ]);
                return Column(children: out);
              },
            ),
          ),
        ),
      );
      expect(find.byType(SettingsColumnBreak), findsNothing);
      expect(find.byType(FocusTraversalGroup), findsAtLeastNWidgets(3));
      expect(find.text('c'), findsOneWidget);
    });
  });
}
