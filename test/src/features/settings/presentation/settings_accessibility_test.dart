import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/interface_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/appearance_settings_screen.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/features/settings/presentation/sync_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/playback_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/privacy_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/settings/presentation/settings_screen.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';

List<Override> _overrides(NavisDatabase database) => withTestDatabase(
  database,
  overrides: [
    pendingSetupHighlightsProvider.overrideWithValue(const <SetupHighlight>{}),
    appSettingsProvider.overrideWithValue(
      const AsyncData(AppSettingsModel.defaults()),
    ),
  ],
);

void main() {
  // One database for the file: a provider-created one per test is closed
  // asynchronously, so the next test's would overlap it and drift would warn.
  final database = createTestDatabase();
  tearDownAll(database.close);
  final screens = <String, Widget>{
    'Settings': const SettingsScreen(),
    'Settings searched': const SettingsScreen(),
    'Settings no results': const SettingsScreen(),
    'Playback settings': const PlaybackSettingsScreen(),
    'Appearance': const AppearanceSettingsScreen(),
    'Colors': const AppearanceSettingsScreen(page: AppearancePage.colors),
    'Layout': const AppearanceSettingsScreen(page: AppearancePage.layout),
    'Shape': const AppearanceSettingsScreen(page: AppearancePage.shape),
    'Interface': const InterfaceSettingsScreen(),
    'Sync': const SyncSettingsScreen(),
    'Privacy': const PrivacyScreen(),
  };
  // Screens opened with a query typed into their search field.
  const queries = <String, String>{
    'Settings searched': 'loudness',
    'Settings no results': 'zzqxj',
  };
  for (final entry in screens.entries) {
    for (final scale in [2.0, 3.1]) {
      testWidgets('${entry.key} at ${scale}x text is usable', (tester) async {
        final handle = tester.ensureSemantics();
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await tester.pumpWidget(
          ProviderScope(
            overrides: _overrides(database),
            child: MaterialApp(
              theme: ThemeData(platform: TargetPlatform.iOS),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: entry.value,
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (queries[entry.key] case final query?) {
          await tester.enterText(find.byType(TextField), query);
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        // The Colors band has eight dashes, which cannot all be 44 dp wide in
        // a phone's width (G1b open item: engine dash widths); 44 tall holds.
        if (entry.key != 'Colors') {
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        }
        // Unmount so the screen's database-backed providers can flush timers.
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
        handle.dispose();
      });
    }
  }

  // Two-pane Settings (index beside the page) at 1280 wide.
  for (final scale in [2.0, 3.1]) {
    testWidgets('two-pane Settings at ${scale}x text has no overflow', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      setAdaptiveTestViewport(tester, const Size(1280, 800));
      final router = GoRouter(
        initialLocation: AppRoutes.settings,
        routes: [
          GoRoute(
            path: AppRoutes.settings,
            builder: (context, state) =>
                const SettingsPaneShell(active: true, child: SettingsScreen()),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(database),
          child: MaterialApp.router(
            routerConfig: router,
            theme: ThemeData(platform: TargetPlatform.linux),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPaneScope), findsOneWidget);
      expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      handle.dispose();
    });
  }
}
