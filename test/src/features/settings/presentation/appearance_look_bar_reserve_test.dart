import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/appearance_settings_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/theme/navis_corner_style.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/matching_look.dart';
import '../../../../helpers/test_database.dart';

/// LB1: the Appearance page decides whether it keeps the preview band as if
/// the Look bar under it were not there, whichever bar (Custom, one row;
/// Modified, taller on a phone) and text size are shown.
void main() {
  final database = createTestDatabase();
  tearDownAll(database.close);

  const base = const AppSettingsModel.defaults();
  final bars = <String, AppSettingsModel>{
    // On a saved Look: no bar.
    'none': withMatchingAppearanceLook(base),
    // Edited, on no Look: "Custom Appearance".
    'custom': base.copyWith(cornerStyle: NavisCornerStyle.square),
    // Edited from a saved Look: "Matching* Modified".
    'modified': withMatchingAppearanceLook(base)
        .copyWith(cornerStyle: NavisCornerStyle.square),
  };

  Future<bool> banded(
    WidgetTester tester,
    AppSettingsModel settings,
    Size size,
    double textScale,
  ) async {
    setAdaptiveTestViewport(tester, size);
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            pendingSetupHighlightsProvider.overrideWithValue(
              const <SetupHighlight>{},
            ),
            appSettingsProvider.overrideWithValue(AsyncData(settings)),
          ],
        ),
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const AppearanceSettingsScreen(page: AppearancePage.layout),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final found = find
        .byKey(const ValueKey<String>('sectionIndicator0'))
        .evaluate()
        .isNotEmpty;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    return found;
  }

  for (final width in <double>[390, 1280]) {
    for (final scale in <double>[1, 2]) {
      testWidgets('a bar leaves the preview band as it was @$width x$scale', (
        tester,
      ) async {
        final seen = <bool>{};
        for (var height = 560.0; height <= 1000; height += 8) {
          final size = Size(width, height);
          final without = await banded(tester, bars['none']!, size, scale);
          seen.add(without);
          for (final name in <String>['custom', 'modified']) {
            expect(
              await banded(tester, bars[name]!, size, scale),
              without,
              reason: '$name bar at $height',
            );
          }
        }
        // The sweep crosses the band's threshold.
        expect(seen, <bool>{true, false});
      });
    }
  }
}
