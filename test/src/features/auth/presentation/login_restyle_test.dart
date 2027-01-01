import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/onboarding_backdrop.dart';
import 'package:navis/src/features/auth/presentation/login_screen.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';

void main() {
  Future<void> pump(WidgetTester tester, Size size) async {
    setAdaptiveTestViewport(tester, size);
    final database = createTestDatabase();
    addTearDown(database.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [retainedServerProvider.overrideWith((ref) async => null)],
        ),
        child: const MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: LoginScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('wide: backdrop and a card at most 560 wide', (tester) async {
    await pump(tester, const Size(1280, 800));
    expect(find.byType(OnboardingBackdrop), findsOneWidget);
    final card = tester.getRect(find.byType(Card).first);
    expect(card.width, lessThanOrEqualTo(560));
    expect(card.width, greaterThan(480));
  });

  testWidgets('phone: no backdrop', (tester) async {
    await pump(tester, const Size(390, 844));
    expect(find.byType(OnboardingBackdrop), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Tab goes server, username, password, Connect', (tester) async {
    await pump(tester, const Size(1280, 800));
    String? focusedLabel() => FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<InputDecorator>()
        ?.decoration
        .labelText;
    Future<void> tab() async {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }

    await tester.tap(find.widgetWithText(TextFormField, 'Server URL'));
    await tester.pump();
    expect(focusedLabel(), 'Server URL');
    await tab();
    expect(focusedLabel(), 'Username');
    await tab();
    expect(focusedLabel(), 'Password');
    // The password's show/hide button, then Connect.
    await tab();
    await tab();
    expect(
      FocusManager.instance.primaryFocus!.context!
          .findAncestorWidgetOfExactType<FilledButton>(),
      isNotNull,
    );
    // Then Check for Updates.
    await tab();
    var onUpdates = false;
    FocusManager.instance.primaryFocus!.context!.visitAncestorElements((e) {
      onUpdates = e.widget.key == const ValueKey<String>('checkForUpdates');
      return !onUpdates;
    });
    expect(onUpdates, isTrue);
  });

  for (final (name, flat, areas) in <(String, bool, FlatAreas)>[
    ('off', false, const FlatAreas()),
    ('surfaces off', true, const FlatAreas(surfaces: false)),
    ('all', true, const FlatAreas()),
  ]) {
    testWidgets('Flat $name: the backdrop fill', (tester) async {
      final theme = buildDarkTheme(Colors.blue, flat: flat, flatAreas: areas);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const OnboardingBackdrop(showBrand: false, child: SizedBox()),
        ),
      );
      final fill =
          tester
                  .widget<DecoratedBox>(
                    find
                        .descendant(
                          of: find.byType(OnboardingBackdrop),
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as BoxDecoration;
      final gone = flat && areas.surfaces;
      expect(fill.gradient, gone ? isNull : isNotNull);
      expect(fill.color, gone ? theme.colorScheme.surface : null);
    });
  }
}
