import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/desktop_settings_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/settings/presentation/desktop_navbar_settings.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  testWidgets(
    'desktop settings screen shows unavailable state outside desktop',
    (tester) async {
      const nonDesktopContext = AdaptiveContext(
        desktopRuntime: false,
        desktopWide: false,
        desktopLayoutClass: DesktopLayoutClass.compactDesktop,
        adaptiveLayoutClass: AdaptiveLayoutClass.tabletExpanded,
        adaptiveShellMode: AdaptiveShellMode.standardRail,
        isPhoneFormFactor: false,
        useDesktopShell: false,
        useStandardRailNavigation: true,
        useCompactWideLandscape: false,
        useRailNavigation: true,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AdaptiveContextScope(
              adaptiveContext: nonDesktopContext,
              child: const DesktopSettingsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Desktop window controls are only available in the desktop app.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'desktop settings screen has Window and Navigation sections and a '
    'Keyboard Shortcuts row (no section header) that opens the shortcuts page',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(1280, 1000));
      final controller = DesktopWindowController.fallback(desktopRuntime: true);
      final desktopContext = resolveAdaptiveContext(
        desktopRuntime: true,
        viewportSize: const Size(1280, 1000),
        safePadding: EdgeInsets.zero,
      );
      final router = GoRouter(
        routes: <RouteBase>[
          GoRoute(
            path: '/',
            builder: (context, state) => AdaptiveContextScope(
              adaptiveContext: desktopContext,
              child: const DesktopSettingsScreen(),
            ),
          ),
          GoRoute(
            path: SettingsPage.shortcuts.location,
            builder: (context, state) => const Text('shortcuts page'),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            desktopWindowControllerProvider.overrideWith((ref) => controller),
            appSettingsProvider.overrideWithValue(
              const AsyncData(AppSettingsModel.defaults()),
            ),
          ],
          child: MaterialApp.router(
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byTooltip('Back'), findsOneWidget);
      expect(find.text(l10n.desktopSettingsTitle), findsOneWidget); // AppBar
      expect(find.text(l10n.desktopSettingsWindowSection), findsOneWidget);
      expect(find.text('Mini Player'), findsOneWidget);
      expect(find.text('Keep Mini Player on Top'), findsOneWidget);
      expect(find.text(l10n.desktopNavbarSectionLabel), findsOneWidget);
      expect(find.text(l10n.desktopNavbarStyleDefault), findsOneWidget);
      expect(find.text(l10n.desktopNavbarStyleIcons), findsOneWidget);
      expect(find.text('Large'), findsNothing);
      expect(find.text(l10n.desktopNavbarStyleSub), findsOneWidget);
      expect(find.text(l10n.desktopNavbarAutohideLabel), findsOneWidget);
      expect(controller.isMiniPlayerMode, isFalse);
      expect(tester.getSize(find.byType(ListView)).width, 1040);
      double top(String text) => tester.getTopLeft(find.text(text).first).dy;
      expect(
        top(l10n.desktopNavbarSectionLabel),
        greaterThan(top(l10n.desktopSettingsWindowSection)),
      );
      expect(find.text(l10n.settingsDesktopShortcutsTitle), findsOneWidget);
      expect(
        top(l10n.settingsDesktopShortcutsTitle),
        greaterThan(top(l10n.desktopNavbarSectionLabel)),
      );
      await expectLater(
        find.byType(DesktopSettingsScreen),
        matchesGoldenFile('goldens/desktop_settings_workspace.png'),
      );

      await tester.tap(find.text(l10n.settingsDesktopShortcutsSubtitle));
      await tester.pumpAndSettle();
      expect(find.text('shortcuts page'), findsOneWidget);
    },
  );

  group('DesktopNavbarSettings (S3a)', () {
    Future<(Color?, Color?)> pumpAndRead(
      WidgetTester tester,
      String style,
      List<String> taps,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: DesktopNavbarSettings(
              currentStyle: style,
              onStyleChanged: taps.add,
            ),
          ),
        ),
      );
      Color? fill(String label) => tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, label))
          .style
          ?.backgroundColor
          ?.resolve(<WidgetState>{});
      return (
        fill(l10n.desktopNavbarStyleDefault),
        fill(l10n.desktopNavbarStyleIcons),
      );
    }

    testWidgets('a stored Large style reads as Default and tapping Default '
        'writes compact', (tester) async {
      final taps = <String>[];
      final (defaultFill, iconsFill) = await pumpAndRead(
        tester,
        'comfortable',
        taps,
      );
      final context = tester.element(find.byType(DesktopNavbarSettings));
      final selected = NavisColorStyleData.of(context)
          .tonalControlFill(Theme.of(context).colorScheme);
      expect(defaultFill, selected);
      expect(iconsFill, isNot(selected));

      await tester.tap(find.text(l10n.desktopNavbarStyleDefault));
      await tester.tap(find.text(l10n.desktopNavbarStyleIcons));
      expect(taps, <String>['compact', 'icons']);
    });

    testWidgets('Icons selected when stored', (tester) async {
      final (defaultFill, iconsFill) = await pumpAndRead(
        tester,
        'icons',
        <String>[],
      );
      expect(iconsFill, isNot(defaultFill));
      final context = tester.element(find.byType(DesktopNavbarSettings));
      expect(
        iconsFill,
        NavisColorStyleData.of(context)
            .tonalControlFill(Theme.of(context).colorScheme),
      );
    });
  });

  group('DesktopSidePanelSettings (S4b)', () {
    Future<NavisDatabase> pumpScreen(
      WidgetTester tester, {
      required Size size,
      String? style,
      TextScaler textScaler = TextScaler.noScaling,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final database = createTestDatabase();
      addTearDown(database.close);
      await tester.runAsync(() async {
        await database.appSettingsDao.getSettings();
        if (style != null) {
          await database.appSettingsDao.updateDesktopSidePanelStyle(style);
        }
      });
      final desktopContext = resolveAdaptiveContext(
        desktopRuntime: true,
        viewportSize: size,
        safePadding: EdgeInsets.zero,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            database,
            overrides: [
              desktopWindowControllerProvider.overrideWith(
                (ref) => DesktopWindowController.fallback(desktopRuntime: true),
              ),
            ],
          ),
          child: MaterialApp(
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: textScaler),
              child: child!,
            ),
            home: AdaptiveContextScope(
              adaptiveContext: desktopContext,
              child: const DesktopSettingsScreen(),
            ),
          ),
        ),
      );
      // The settings stream lands a frame after the first build.
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      return database;
    }

    Color? fill(WidgetTester tester, String label) => tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, label))
        .style
        ?.backgroundColor
        ?.resolve(<WidgetState>{});

    Color selectedFill(WidgetTester tester) {
      final context = tester.element(find.byType(DesktopSidePanelSettings));
      return NavisColorStyleData.of(context)
          .tonalControlFill(Theme.of(context).colorScheme);
    }

    testWidgets('side panel style: Docked selected by default, tapping '
        'Floating persists it', (tester) async {
      final database = await pumpScreen(tester, size: const Size(1280, 1000));
      expect(find.text(l10n.desktopSidePanelSectionLabel), findsOneWidget);
      expect(find.text(l10n.desktopSidePanelStyleSub), findsOneWidget);
      expect(
        fill(tester, l10n.desktopSidePanelStyleDocked),
        selectedFill(tester),
      );
      expect(
        fill(tester, l10n.desktopSidePanelStyleFloating),
        isNot(selectedFill(tester)),
      );
      await tester.tap(
        find.widgetWithText(FilledButton, l10n.desktopSidePanelStyleFloating),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        (await tester.runAsync(database.appSettingsDao.getSettings))!
            .desktopSidePanelStyle,
        'floating',
      );
      expect(
        fill(tester, l10n.desktopSidePanelStyleFloating),
        selectedFill(tester),
      );
    });

    testWidgets('stored floating reads as Floating', (tester) async {
      await pumpScreen(tester, size: const Size(1280, 1000), style: 'floating');
      expect(
        fill(tester, l10n.desktopSidePanelStyleFloating),
        selectedFill(tester),
      );
      expect(
        fill(tester, l10n.desktopSidePanelStyleDocked),
        isNot(selectedFill(tester)),
      );
    });

    for (final size in const [Size(1280, 1000), Size(360, 900)]) {
      testWidgets('text 2.0 at ${size.width.toInt()}: no overflow', (
        tester,
      ) async {
        await pumpScreen(
          tester,
          size: size,
          textScaler: const TextScaler.linear(2),
        );
        await tester.scrollUntilVisible(
          find.text(l10n.desktopSidePanelStyleSub),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(tester.takeException(), isNull);
        expect(find.text(l10n.desktopSidePanelStyleSub), findsOneWidget);
      });
    }
  });
}
