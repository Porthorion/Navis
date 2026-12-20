import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/presentation/unavailable_review_screen.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/theme/navis_corner_style.dart';
import 'package:navis/src/features/settings/presentation/about_screen.dart';
import 'package:navis/src/features/settings/presentation/appearance_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/haptics_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/interface_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/playback_settings_screen.dart';
import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/features/settings/presentation/privacy_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/settings/presentation/settings_screen.dart';
import 'package:navis/src/features/settings/presentation/sync_settings_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/dock_inset_probe.dart';
import '../../../../helpers/matching_look.dart';
import '../../../../helpers/test_database.dart';

/// S2d: Settings pages run under the floating dock. The shell reports the
/// slot as bottom padding; each page must keep its viewport and add exactly
/// that much scroll extent, and phone Settings keeps its pinned search field
/// above the card.
/// [custom]: an edited default appearance, which is on no Look (the Look
/// status bar shows); otherwise it is on a saved Look and no bar shows.
List<Override> _overrides(NavisDatabase database, {bool custom = false}) =>
    withTestDatabase(
      database,
      overrides: [
        pendingUnavailableCountProvider.overrideWith((ref) => Stream.value(0)),
        pendingSetupHighlightsProvider.overrideWithValue(
          const <SetupHighlight>{},
        ),
        appSettingsProvider.overrideWithValue(
          AsyncData(
            custom
                ? const AppSettingsModel.defaults().copyWith(
                    cornerStyle: NavisCornerStyle.square,
                  )
                : withMatchingAppearanceLook(const AppSettingsModel.defaults()),
          ),
        ),
      ],
    );

void _padBottom(WidgetTester tester, double inset) {
  final padding = FakeViewPadding(bottom: inset);
  tester.view.padding = padding;
  tester.view.viewPadding = padding;
  addTearDown(() {
    tester.view.resetPadding();
    tester.view.resetViewPadding();
  });
}

/// Windows short enough that the page overflows.
const _heights = <String, double>{'Appearance index': 120, 'Interface': 200};

void main() {
  final database = createTestDatabase();
  tearDownAll(database.close);

  Future<void> pump(WidgetTester tester, Widget home) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(database),
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  final pages = <String, Widget>{
    'Playback': const PlaybackSettingsScreen(),
    'Interface': const InterfaceSettingsScreen(),
    'Sync': const SyncSettingsScreen(),
    'Privacy': const PrivacyScreen(),
    'Haptics': const HapticsSettingsScreen(),
    'About': const AboutScreen(),
    'Appearance index': const AppearanceSettingsScreen(),
    'Appearance colors': const AppearanceSettingsScreen(
      page: AppearancePage.colors,
    ),
    'Appearance layout': const AppearanceSettingsScreen(
      page: AppearancePage.layout,
    ),
    'Appearance shape': const AppearanceSettingsScreen(
      page: AppearancePage.shape,
    ),
  };
  for (final entry in pages.entries) {
    for (final width in <double>[390, 834, 1194]) {
      testWidgets('${entry.key} pads for the floating dock @${width.toInt()}', (
        tester,
      ) async {
        await expectPageScrollsUnderDock(
          tester,
          () => pump(tester, entry.value),
          // A short window so every page overflows.
          size: Size(width, _heights[entry.key] ?? 420),
        );
        await unmount(tester);
      });
    }
  }

  testWidgets('the Look status bar sits above the floating dock', (
    tester,
  ) async {
    // An edited appearance is Custom, so the bar shows.
    setAdaptiveTestViewport(tester, const Size(390, 844));
    _padBottom(tester, 76);
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(database, custom: true),
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const AppearanceSettingsScreen(page: AppearancePage.layout),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bar = find.byKey(const ValueKey<String>('appearanceLookPill'));
    expect(bar, findsOneWidget);
    // Floats 8 dp above the dock slot.
    expect(tester.getRect(bar).bottom, closeTo(844 - 76 - 8, 1));
    await unmount(tester);
  });

  testWidgets('tablet Settings list ends above the card', (tester) async {
    // A lazy list: its extent is an estimate, so measure the end gap.
    setAdaptiveTestViewport(tester, const Size(700, 500));
    _padBottom(tester, 76);
    await pump(tester, const SettingsScreen());
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (var i = 0; i < 3; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    final gap = 500 - tester.getRect(find.text('About').first).bottom;
    expect(gap, greaterThanOrEqualTo(76));
    await unmount(tester);
  });

  testWidgets('desktop Settings list pads for the floating dock', (
    tester,
  ) async {
    await expectPageScrollsUnderDock(
      tester,
      () => pump(tester, const SettingsScreen()),
      size: const Size(1200, 500),
    );
    await unmount(tester);
  });

  testWidgets('phone Settings keeps the pinned field above the card', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    await pump(
      tester,
      const DockFrame(
        side: 12,
        bottom: 8,
        radius: 24,
        miniHeight: 64,
        child: SettingsScreen(),
      ),
    );
    // One card: the field on top, the shell's mini card in the band below.
    final card = tester.getRect(find.byKey(const ValueKey('dockFieldCard')));
    final field = tester.getRect(find.byType(TextField));
    final list = tester.getRect(find.byType(ListView));
    expect(card.bottom, 844 - 8);
    expect(field.bottom, lessThanOrEqualTo(card.bottom - 64));
    expect(list.bottom, lessThanOrEqualTo(card.top));
    await unmount(tester);
  });

  testWidgets('iPad-portrait index pane ends above the card', (tester) async {
    setAdaptiveTestViewport(tester, const Size(834, 640));
    _padBottom(tester, 76);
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
          theme: ThemeData(platform: TargetPlatform.iOS),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPaneScope), findsOneWidget);
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    for (var i = 0; i < 3; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    // The last row is About: it scrolls clear of the card, not under it.
    expect(
      tester.getRect(find.text('About').first).bottom,
      lessThanOrEqualTo(640 - 76),
    );
    await unmount(tester);
  });
}
