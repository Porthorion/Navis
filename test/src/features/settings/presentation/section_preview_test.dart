import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';

void main() {
  // Phone 390x844: headings from under the band, 536 visible, 472 to scroll.
  const phone = <double>[0, 154, 308, 446, 584];

  int at(
    double scroll, {
    List<double> headings = phone,
    double max = 472,
    double visible = 536,
    int? held,
  }) => sectionPreviewAt(
    headings: headings,
    scroll: scroll,
    maxScroll: max,
    visibleExtent: visible,
    held: held,
  );

  test('phone table: heading rule, end rule, overscroll', () {
    expect(at(0), 0);
    expect(at(153.6), 1, reason: 'eps 0.5');
    expect(at(153), 0);
    expect(at(340), 2);
    expect(at(471), 3);
    expect(at(472), 4, reason: 'the end shows the last section');
    expect(at(520), 4, reason: 'bounce past max');
    expect(at(-40), 0);
  });

  test('1280x800: end -> Flat although its heading is below the fold', () {
    const d = <double>[0, 150, 300, 430, 560];
    expect(at(486, headings: d, max: 486, visible: 404), 4);
  });

  test('end rule shows the last section that has room, never below rule 4', () {
    const d = <double>[0, 100, 200, 300, 900];
    // Flat starts 400 below the fold: not enough room, Artist is last visible.
    expect(at(100, headings: d, max: 100, visible: 400), 3);
    // The heading is on the band line, so rule 4's section is shown even
    // when too little room is left below it.
    const e = <double>[0, 100, 200, 300, 400];
    expect(at(300, headings: e, max: 300, visible: 10), 3);
  });

  test('a page that does not scroll: first, or the held one', () {
    expect(at(0, max: 0), 0);
    expect(at(0, max: 0, held: 3), 3);
  });

  test('held wins, clamped to the range', () {
    expect(at(472, held: 1), 1);
    expect(at(0, held: 9), 4);
    expect(at(0, held: -2), 0);
  });

  group('SectionPreviewScrollView', () {
    Widget host() => MaterialApp(
      localizationsDelegates: navisLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SectionPreviewScrollView(
          sections: <PreviewSection>[
            for (final (label, stage) in <(String, Widget)>[
              ('A', const _StageOne()),
              ('B', const _StageTwo()),
              ('C', const _StageTwo()),
            ])
              PreviewSection(
                label: label,
                stage: stage,
                children: const <Widget>[SizedBox(height: 400)],
              ),
          ],
        ),
      ),
    );

    ScrollPosition position(WidgetTester tester) =>
        tester.state<ScrollableState>(find.byType(Scrollable).first).position;

    testWidgets('the same stage type keeps its element, only the label moves', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(host());
      // 1200 of content under a 208 band: 568 to scroll, heading C at 800.
      position(tester).jumpTo(400);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      final stage = tester.element(find.byType(_StageTwo));
      expect(find.text('Preview · B'), findsOneWidget);
      position(tester).jumpTo(position(tester).maxScrollExtent);
      await tester.pump();
      expect(find.text('Preview · C'), findsOneWidget, reason: 'end rule');
      expect(find.text('Preview · B'), findsNothing);
      expect(tester.element(find.byType(_StageTwo)), same(stage));
      expect(find.byType(_StageTwo), findsOneWidget, reason: 'no fade');
    });
  });
}

class _StageOne extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _StageTwo extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
