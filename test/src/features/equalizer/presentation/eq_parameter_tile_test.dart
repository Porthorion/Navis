import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/equalizer/presentation/eq_band_inspector.dart';

import '../../../../helpers/test_theme.dart';

Future<void> _pumpTile(
  WidgetTester tester,
  double width, {
  bool fixed = true,
  VoidCallback? onPressed,
  double scale = 1,
}) => tester.pumpWidget(
  MaterialApp(
    theme: testTheme(),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: width,
          child: EqParameterTile(
            parameter: EqParameter.q,
            value: 0.667,
            fixed: fixed,
            onPressed: onPressed,
          ),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('a fixed row says Fixed, shows an info icon and does not act', (
    tester,
  ) async {
    await _pumpTile(tester, 320);
    expect(find.text('0.667 · Fixed', findRichText: true), findsOneWidget);
    expect(find.byIcon(Icons.info_outline), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    expect(tester.widget<ListTile>(find.byType(ListTile)).onTap, isNull);
  });

  testWidgets('an editable row shows a chevron and opens exact entry', (
    tester,
  ) async {
    var taps = 0;
    await _pumpTile(tester, 320, fixed: false, onPressed: () => taps++);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    await tester.tap(find.byType(ListTile));
    expect(taps, 1);
  });

  testWidgets('a row keeps its value whole when narrow and at 2.0 text', (
    tester,
  ) async {
    await _pumpTile(tester, 200, scale: 2);
    expect(find.textContaining('0.667', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
