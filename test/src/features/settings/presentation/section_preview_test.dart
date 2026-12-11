import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';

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

  test('no headings: section 0, whatever is held', () {
    expect(at(0, headings: const <double>[], held: 3), 0);
    expect(at(0, headings: const <double>[]), 0);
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

  group('indicator', () {
    Widget app({
      int count = 5,
      bool reduce = false,
      double? column,
      FocusNode? option,
      List<Type>? probes,
      TextDirection? direction,
      double textScale = 1,
      ThemeData? theme,
    }) {
      Widget body = SectionPreviewScrollView(
        sections: <PreviewSection>[
          for (var i = 0; i < count; i++)
            PreviewSection(
              label: String.fromCharCode(65 + i),
              stage: probes == null
                  ? const _StageOne()
                  : switch (i) {
                      0 => _Probe<int>(probes),
                      1 => _Probe<String>(probes),
                      2 => _Probe<bool>(probes),
                      3 => _Probe<double>(probes),
                      _ => _Probe<num>(probes),
                    },
              children: <Widget>[
                if (i == 0)
                  TextButton(
                    focusNode: option,
                    onPressed: () {},
                    child: const Text('option'),
                  ),
                const SizedBox(height: 400),
              ],
            ),
        ],
      );
      if (column != null) {
        body = SettingsPaneScope(
          pageColumn: 500,
          previewColumn: column,
          child: body,
        );
      }
      return MaterialApp(
        theme: theme,
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => Directionality(
          textDirection: direction ?? Directionality.of(context),
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: reduce,
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!,
          ),
        ),
        home: Scaffold(body: Material(child: body)),
      );
    }

    void wide(WidgetTester tester) {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    TabController tabs(WidgetTester tester) =>
        tester.widget<TabBar>(find.byType(TabBar)).controller!;

    testWidgets('a tab tap animates only while motion is allowed', (
      tester,
    ) async {
      wide(tester);
      await tester.pumpWidget(app());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('sectionIndicator2')));
      await tester.pump();
      expect(tabs(tester).indexIsChanging, isTrue, reason: 'motion on');
      await tester.pumpAndSettle();

      await tester.pumpWidget(app(reduce: true));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('sectionIndicator3')));
      await tester.pump();
      expect(tabs(tester).indexIsChanging, isFalse, reason: 'reduced motion');
      expect(tabs(tester).index, 3);
    });

    testWidgets(
      'a phone band shows dashes up to kMaxSectionDashes, tabs above',
      (tester) async {
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        Finder dash(int i) =>
            find.byKey(ValueKey<String>('sectionIndicator$i'));
        await tester.pumpWidget(app(count: kMaxSectionDashes));
        await tester.pump();
        expect(find.byType(TabBar), findsNothing);
        expect(dash(kMaxSectionDashes - 1), findsOneWidget);
        // Growing past the cap re-evaluates the band: tabs, no dashes.
        await tester.pumpWidget(app(count: kMaxSectionDashes + 1));
        await tester.pumpAndSettle();
        expect(find.byType(TabBar), findsOneWidget);
        expect(find.text('1 / ${kMaxSectionDashes + 1}'), findsNothing);
        await tester.pumpWidget(app(count: kMaxSectionDashes));
        await tester.pumpAndSettle();
        expect(find.byType(TabBar), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    group('phone dash ink', () {
      Finder dash(int i) => find.byKey(ValueKey<String>('sectionIndicator$i'));

      void phone(WidgetTester tester, {Size size = const Size(390, 844)}) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
      }

      testWidgets('the ink rect hugs the dash, not the 48 dp hit box', (
        tester,
      ) async {
        phone(tester);
        await tester.pumpWidget(app());
        await tester.pump();
        for (var i = 0; i < 5; i++) {
          final ink = tester.widget<InkResponse>(dash(i));
          final box = tester.renderObject<RenderBox>(dash(i));
          // The 4 dp dash sits 8 dp above the bottom, inflated 4 dp each way.
          expect(
            ink.getRectCallback(box)!(),
            Rect.fromLTWH(0, box.size.height - 16, box.size.width, 12),
          );
        }
      });

      testWidgets('hover paints a pill on the dash only', (tester) async {
        phone(tester);
        await tester.pumpWidget(app());
        await tester.pump();
        final box = tester.renderObject<RenderBox>(dash(2));
        final bottom = box.localToGlobal(box.size.bottomCenter(Offset.zero));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: tester.getCenter(dash(2)));
        addTearDown(mouse.removePointer);
        await mouse.moveTo(bottom - const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 200));
        final material = Material.of(tester.element(dash(2))) as RenderBox;
        Offset local(Offset global) => material.globalToLocal(global);
        expect(
          material,
          paints..clipPath(
            pathMatcher: isPathThat(
              includes: <Offset>[local(bottom - const Offset(0, 10))],
              excludes: <Offset>[
                local(bottom - const Offset(0, 24)),
                local(box.localToGlobal(box.size.topCenter(Offset.zero))),
              ],
            ),
          ),
        );
      });

      testWidgets('the tap target stays 48 high and 44+ wide', (tester) async {
        phone(tester, size: const Size(320, 640));
        await tester.pumpWidget(app());
        await tester.pump();
        for (var i = 0; i < 5; i++) {
          final size = tester.getSize(dash(i));
          expect(size.height, greaterThanOrEqualTo(kMinInteractiveDimension));
          expect(size.width, greaterThanOrEqualTo(44));
        }
        // A tap well above the pill, inside the hit box, still jumps.
        final top = tester.getTopLeft(dash(3)) + const Offset(10, 4);
        await tester.tapAt(top);
        await tester.pumpAndSettle();
        expect(
          tester.getSize(dash(3)).width,
          greaterThan(tester.getSize(dash(0)).width),
          reason: 'section 3 became the active, double-width dash',
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('RTL, text scale 2 and dark keep the same rect', (
        tester,
      ) async {
        phone(tester);
        await tester.pumpWidget(
          app(
            direction: TextDirection.rtl,
            textScale: 2,
            theme: ThemeData.dark(),
          ),
        );
        await tester.pump();
        final a = tester.getTopLeft(dash(0));
        final b = tester.getTopLeft(dash(4));
        expect(a.dx, greaterThan(b.dx), reason: 'dash order mirrors in RTL');
        final ink = tester.widget<InkResponse>(dash(1));
        final box = tester.renderObject<RenderBox>(dash(1));
        expect(
          ink.getRectCallback(box)!(),
          Rect.fromLTWH(0, box.size.height - 16, box.size.width, 12),
        );
      });
    });

    testWidgets('fewer sections re-pump without an exception', (tester) async {
      wide(tester);
      await tester.pumpWidget(app());
      await tester.pump();
      await tester.pumpWidget(app(count: 4));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tabs(tester).length, 4);
      expect(
        find.byKey(const ValueKey<String>('sectionIndicator4')),
        findsNothing,
      );
    });

    testWidgets('a held section beyond a smaller count is clamped', (
      tester,
    ) async {
      wide(tester);
      await tester.pumpWidget(app());
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey<String>('sectionIndicator4')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(app(count: 3));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tabs(tester).length, 3);
    });

    testWidgets('unreadable headings never show the last section', (
      tester,
    ) async {
      wide(tester);
      final mounted = <Type>[];
      await tester.pumpWidget(app(probes: mounted));
      await tester.pumpAndSettle();
      mounted.clear();
      // New keys: the frame after the count changes has no readable headings
      // while the scroll range is still the old one. No other section than
      // the first may be shown, even for a frame.
      await tester.pumpWidget(app(count: 4, probes: mounted));
      await tester.pumpAndSettle();
      expect(mounted, isNot(contains(double)));
      expect(find.text('Preview · A'), findsOneWidget);
    });

    testWidgets('column: the first Tab lands on the section list', (
      tester,
    ) async {
      wide(tester);
      final option = FocusNode();
      addTearDown(option.dispose);
      await tester.pumpWidget(app(column: 300, option: option));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus!.context!;
      expect(option.hasFocus, isFalse);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('sectionIndicator0')),
          matching: find.byElementPredicate((e) => e == focused),
        ),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(option.hasFocus, isFalse, reason: 'list rows come first');
    });
  });
}

class _StageOne extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _Probe<T> extends StatefulWidget {
  const new(this.log);

  final List<Type> log;

  @override
  State<_Probe<T>> createState() => _ProbeState<T>();
}

class _ProbeState<T> extends State<_Probe<T>> {
  @override
  void initState() {
    super.initState();
    widget.log.add(T);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _StageTwo extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
