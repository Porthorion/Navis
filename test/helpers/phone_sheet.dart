import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/routing/desktop_layout.dart';

/// Phones whose sheets have the least room: sideways, small and average.
const tightPhones = <Size>[Size(915, 412), Size(360, 640), Size(411, 731)];

const _navigationBar = 48.0;

/// A phone screen of [size] with a status bar and a navigation bar.
void usePhone(WidgetTester tester, Size size, {double textScale = 1}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  const bars = FakeViewPadding(top: 24, bottom: _navigationBar);
  tester.view.padding = bars;
  tester.view.viewPadding = bars;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  debugDesktopRuntimeOverride = false;
  addTearDown(() => debugDesktopRuntimeOverride = null);
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Scrolls [row] into view, checks it is on screen above the navigation bar
/// and taps it.
Future<void> tapReachable(WidgetTester tester, Finder row) async {
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  expect(row.hitTestable(), findsOneWidget);
  expect(
    tester.getRect(row).bottom,
    lessThanOrEqualTo(tester.view.physicalSize.height - _navigationBar),
  );
  await tester.tap(row);
  await tester.pumpAndSettle();
}
