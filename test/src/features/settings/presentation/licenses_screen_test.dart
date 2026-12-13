import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/settings/presentation/licenses_screen.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/navigation_service.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/fake_url_launcher.dart';

void main() {
  setUp(() {
    LicenseRegistry.reset();
    LicenseRegistry.addLicense(() async* {
      yield const LicenseEntryWithLineBreaks(<String>[
        'beta',
        'alpha',
      ], '\n  MIT License\n\nPermission is hereby granted.');
      yield const LicenseEntryWithLineBreaks(<String>[
        'gamma',
        'alpha',
      ], '\n  MIT License\n\nPermission is hereby granted.');
      yield const LicenseEntryWithLineBreaks(<String>[
        'delta',
      ], 'Apache License\n\nVersion 2.0');
    });
  });
  tearDown(LicenseRegistry.reset);

  Future<void> pump(WidgetTester tester) async {
    setAdaptiveTestViewport(tester, const Size(390, 1200));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const LicensesScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('identical licence text is one group, different text another', (
    tester,
  ) async {
    await pump(tester);

    expect(find.text('MIT License'), findsOneWidget);
    expect(find.text('Apache License'), findsOneWidget);
    // alpha appears in two entries of the same text: counted once.
    expect(find.text('3 packages'), findsOneWidget);
    expect(find.text('1 package'), findsOneWidget);
    // Packages build lazily, when their group opens.
    expect(find.text('alpha'), findsNothing);
    await tester.tap(find.text('MIT License'));
    await tester.pumpAndSettle();
    for (final name in <String>['alpha', 'beta', 'gamma']) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    expect(find.text('delta'), findsNothing);
  });

  testWidgets('tapping a package shows its licence text', (tester) async {
    await pump(tester);

    await tester.tap(find.text('MIT License'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Permission is hereby granted.'), findsNothing);
    await tester.tap(find.text('beta'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Permission is hereby granted.'),
      findsOneWidget,
    );
  });

  testWidgets('the top row opens the external Navis licence', (tester) async {
    final launcher = FakeUrlLauncher.install();
    await pump(tester);

    expect(find.textContaining('© 2026 Porthorion'), findsOneWidget);
    expect(find.text('GNU GPL v3.0 or later'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('licenses-navis')));
    await tester.pumpAndSettle();

    expect(launcher.launched, <String>[
      'https://github.com/Porthorion/Navis/blob/main/LICENSE',
    ]);
  });

  testWidgets('NavService.openLicenses pushes the licenses route', (
    tester,
  ) async {
    final router = GoRouter(
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (context, state) => Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => NavService.openLicenses(context, ref),
              child: const Text('open'),
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.licenses,
          builder: (context, state) => const Text('licenses page'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('licenses page'), findsOneWidget);
    expect(AppRoutes.licenses, '/settings/about/licenses');
  });
}
