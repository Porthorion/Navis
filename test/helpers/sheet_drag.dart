import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Presses [from] and drags up in 8 px steps until [progress] reaches
/// [target]. The pointer stays down: the caller releases it.
Future<TestGesture> dragSheetTo(
  WidgetTester tester,
  Finder from,
  ValueGetter<double> progress,
  double target, {
  TestGesture? gesture,
}) async {
  final g = gesture ?? await tester.startGesture(tester.getCenter(from));
  for (var i = 0; i < 200 && progress() < target; i++) {
    await g.moveBy(const Offset(0, -8));
    await tester.pump(const Duration(milliseconds: 16));
  }
  return g;
}
