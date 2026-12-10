import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// S2d per-page check: a page under the floating dock must keep its viewport
/// and gain exactly the dock slot of scroll extent when the shell reports the
/// slot as bottom padding (no missing inset, no nested double-pad).
///
/// [pump] pumps the page at [size] (390x844) with no bottom padding; the helper then
/// injects [inset] through the test view and compares the main vertical
/// scrollable (the one with the tallest viewport) before and after.
Future<void> expectPageScrollsUnderDock(
  WidgetTester tester,
  Future<void> Function() pump, {
  double inset = 76,
  Size size = const Size(390, 844),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetPadding();
    tester.view.resetViewPadding();
  });
  tester.view.resetPadding();
  tester.view.resetViewPadding();
  await pump();
  final before = _mainScrollable(tester);
  expect(
    before.extent,
    greaterThan(0),
    reason: 'fixture must overflow the viewport',
  );

  final padding = FakeViewPadding(bottom: inset);
  tester.view.padding = padding;
  tester.view.viewPadding = padding;
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  final after = _mainScrollable(tester);

  expect(after.viewport, before.viewport, reason: 'scroll under, not shrunk');
  expect(after.extent - before.extent, closeTo(inset, 0.01));
}

({double extent, double viewport}) _mainScrollable(WidgetTester tester) {
  ScrollPosition? main;
  for (final element in find.byType(Scrollable).evaluate()) {
    final position = (element as StatefulElement).state is ScrollableState
        ? ((element.state as ScrollableState).position)
        : null;
    if (position == null || position.axis != Axis.vertical) continue;
    // A shrink-wrapped list inside the page (Home Sections) can be taller
    // than the page's own viewport but never scrolls.
    if (position.physics is NeverScrollableScrollPhysics) continue;
    if (main == null || position.viewportDimension > main.viewportDimension) {
      main = position;
    }
  }
  expect(main, isNotNull, reason: 'no vertical scrollable on the page');
  return (extent: main!.maxScrollExtent, viewport: main.viewportDimension);
}

/// The sizes every page is probed at (S2c): phone, iPad portrait (bottom bar
/// plus floating card) and iPad landscape (rail plus floating card).
const List<Size> dockProbeSizes = <Size>[
  Size(390, 844),
  Size(834, 1194),
  Size(1194, 834),
];
