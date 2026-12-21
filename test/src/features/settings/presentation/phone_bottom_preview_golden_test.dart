import 'dart:io';

import 'package:flutter/services.dart' show ByteData, FontLoader, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/appearance_preview_stages.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

/// #1405: the Navigation / Mini Player stage in the pinned preview band, one
/// cell per main combination of Nav Bar Style, Nav Bar Labels, Player
/// Separation and Mini Player Style (all six Style x Labels pairs). The bundled
/// Inter and the SDK's icon font are loaded, so the labels and icons read (the
/// default test font is Ahem blocks); shadows are drawn.
const _combos =
    <({String name, String nav, String labels, String sep, String mini})>[
      (
        name: 'floating-labels-divider-floating',
        nav: 'floating',
        labels: 'labels',
        sep: 'divider',
        mini: 'floating',
      ),
      (
        name: 'floating-icons-plate-compact',
        nav: 'floating',
        labels: 'icons',
        sep: 'plate',
        mini: 'compact',
      ),
      (
        name: 'floating-classic-none-floating',
        nav: 'floating',
        labels: 'classic',
        sep: 'none',
        mini: 'floating',
      ),
      (
        name: 'docked-labels-floating',
        nav: 'docked',
        labels: 'labels',
        sep: 'none',
        mini: 'floating',
      ),
      (
        name: 'docked-icons-compact',
        nav: 'docked',
        labels: 'icons',
        sep: 'none',
        mini: 'compact',
      ),
      (
        name: 'docked-classic-docked',
        nav: 'docked',
        labels: 'classic',
        sep: 'none',
        mini: 'docked',
      ),
      (
        name: 'docked-labels-docked',
        nav: 'docked',
        labels: 'labels',
        sep: 'none',
        mini: 'docked',
      ),
      (
        name: 'floating-labels-docked',
        nav: 'floating',
        labels: 'labels',
        sep: 'none',
        mini: 'docked',
      ),
    ];

void main() {
  late NavisDatabase database;
  setUp(() => database = createTestDatabase());
  tearDown(() => database.close());

  Future<void> pumpGrid(WidgetTester tester, ThemeData theme) async {
    await tester.runAsync(() async {
      await (FontLoader(
        navisFontFamily,
      )..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'))).load();
      final icons = File(
        '${Platform.environment['FLUTTER_ROOT']}'
        '/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      );
      if (icons.existsSync()) {
        final bytes = await icons.readAsBytes();
        await (FontLoader(
          'MaterialIcons',
        )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      }
    });
    setAdaptiveTestViewport(tester, const Size(1500, 416));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: testTheme(theme),
        home: Scaffold(
          body: Wrap(
            key: const ValueKey<String>('grid'),
            children: <Widget>[
              for (final c in _combos)
                ProviderScope(
                  overrides: [
                    ...withTestDatabase(database),
                    appSettingsProvider.overrideWithValue(
                      AsyncData(
                        const AppSettingsModel.defaults().copyWith(
                          navBarStyle: c.nav,
                          floatingNavLabels: c.labels,
                          playerSeparation: c.sep,
                          miniPlayerStyle: c.mini,
                          miniPlayerProgress: 'ring',
                        ),
                      ),
                    ),
                  ],
                  child: Container(
                    width: 358,
                    height: kSectionPreviewBandHeight,
                    margin: const EdgeInsets.all(8),
                    color: theme.colorScheme.surfaceContainerLow,
                    // The stage reads the viewport: a phone.
                    child: Builder(
                      builder: (context) => MediaQuery(
                        data: MediaQuery.of(context)
                            .copyWith(size: const Size(390, 844)),
                        child: const MiniPlayerPreviewStage(),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }

  // Draw the real blurred shadow, not the harness's solid stand-in.
  Future<void> golden(WidgetTester tester, ThemeData theme, String file) async {
    debugDisableShadows = false;
    try {
      await pumpGrid(tester, theme);
      await expectLater(
        find.byKey(const ValueKey<String>('grid')),
        matchesGoldenFile('goldens/$file'),
      );
    } finally {
      debugDisableShadows = true;
    }
  }

  testWidgets('phone bottom combinations, light', (tester) async {
    await golden(
      tester,
      buildLightTheme(defaultColorSchemeSeedColor),
      'appearance_phone_bottom_light.png',
    );
  });

  testWidgets('phone bottom combinations, dark', (tester) async {
    await golden(
      tester,
      buildDarkTheme(defaultColorSchemeSeedColor),
      'appearance_phone_bottom_dark.png',
    );
  });
}
