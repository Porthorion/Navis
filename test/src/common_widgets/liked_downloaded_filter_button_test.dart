import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/liked_downloaded_filter_button.dart';
import 'package:navis/src/theme/navis_shape_data.dart';

import '../../helpers/adaptive_test_harness.dart';

void main() {
  testWidgets('popover at the bottom-right edge stays on screen, lg shape', (
    tester,
  ) async {
    const size = Size(390, 844);
    setAdaptiveTestViewport(tester, size);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: LikedDownloadedFilterButton(
              buttonKey: const ValueKey('filter'),
              toolbar: true,
              likedOnly: false,
              downloadedOnly: false,
              onLikedOnlyChanged: (_) {},
              onDownloadedOnlyChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('filter')));
    await tester.pumpAndSettle();

    final label = find.text('Downloaded');
    expect(label, findsOneWidget);
    final panel = find.ancestor(
      of: label,
      matching: find.byWidgetPredicate(
        (w) => w is Material && w.shape == NavisShapeData.rounded.lgShape,
      ),
    );
    expect(panel, findsOneWidget);
    final rect = tester.getRect(panel);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(size.width));
    expect(rect.bottom, lessThanOrEqualTo(size.height));
    expect(rect.shortestSide, greaterThan(0));
  });
}
