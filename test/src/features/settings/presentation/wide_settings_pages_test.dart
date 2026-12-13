import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/appearance_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/server_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_theme.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/matching_look.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

class _Config extends ServerConfigNotifier {
  @override
  Future<ServerConfigModel?> build() async => const ServerConfigModel(
    name: 'example.com',
    url: 'https://example.com',
    username: 'alice',
    password: 'secret',
    apiVersion: '1.16.1',
  );
}

/// F4: Appearance (root and Colors preview) and Server Information at the
/// desktop pane widths. The pane numbers are the ones the shell hands a page
/// at a 1280 and a 1920 window ([settingsPaneLayout]).
void main() {
  final database = createTestDatabase();
  tearDownAll(database.close);

  /// A page in the pane a [window] wide leaves it, or a bare phone page.
  Future<void> pump(
    WidgetTester tester,
    Size window,
    Widget page, {
    bool pane = true,
    bool flat = false,
  }) async {
    setAdaptiveTestViewport(tester, window);
    final layout = settingsPaneLayout(
      body: window.width - 240,
      desktopShell: true,
    );
    final child = !pane
        ? page
        : Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: layout.pageColumn,
              height: window.height,
              child: SettingsPaneScope(
                pageColumn: layout.pageColumn,
                previewColumn: layout.previewColumn,
                child: page,
              ),
            ),
          );
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: <Override>[
            pendingSetupHighlightsProvider.overrideWithValue(
              const <SetupHighlight>{},
            ),
            appSettingsProvider.overrideWithValue(
              AsyncData(
                withMatchingAppearanceLook(const AppSettingsModel.defaults()),
              ),
            ),
            serverConfigProvider.overrideWith(_Config.new),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(
            buildLightTheme(defaultColorSchemeSeedColor, flat: flat),
          ),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: pane,
              viewportSize: window,
              safePadding: EdgeInsets.zero,
            ),
            child: child,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  const colors = AppearanceSettingsScreen(page: AppearancePage.colors);
  const root = AppearanceSettingsScreen();
  const server = ServerSettingsScreen();
  const second = kSettingsColumnWidth + kSettingsColumnGap;

  double left(WidgetTester tester, Finder f) => tester.getTopLeft(f.first).dx;

  // The three page rows; the Performance Mode switch is a ListTile too.
  final pageRows = find.byWidgetPredicate(
    (w) => w is ListTile && w.trailing is Row,
  );

  group('Appearance root', () {
    testWidgets('1920: the three rows spread over two columns like Sync', (
      tester,
    ) async {
      await pump(tester, const Size(1920, 1080), root);
      final rows = pageRows;
      expect(rows, findsNWidgets(3));
      final x = <double>[
        for (var i = 0; i < 3; i++) tester.getTopLeft(rows.at(i)).dx,
      ];
      expect(x[1], x[0], reason: 'Colors and Layout share the first column');
      expect(x[2] - x[0], second, reason: 'Shape starts the second column');
      expect(
        tester.getTopLeft(find.byType(NavisSwitchListTile)).dx,
        x[2],
        reason: 'Performance Mode sits under Shape',
      );
      expect(
        tester.getSize(rows.first).width,
        kSettingsColumnWidth,
        reason: 'a column is the Sync column width',
      );
    });

    testWidgets('1280: one column, as before', (tester) async {
      await pump(tester, const Size(1280, 800), root);
      final rows = pageRows;
      expect(rows, findsNWidgets(3));
      for (var i = 1; i < 3; i++) {
        expect(
          tester.getTopLeft(rows.at(i)).dx,
          tester.getTopLeft(rows.first).dx,
        );
      }
      expect(
        tester.getSize(rows.first).width,
        lessThanOrEqualTo(kSettingsPageMeasure),
      );
    });

    testWidgets('phone 412: one full-width column, as before', (tester) async {
      await pump(tester, const Size(412, 800), root, pane: false);
      final rows = pageRows;
      expect(rows, findsNWidgets(3));
      expect(tester.getSize(rows.first).width, 412);
      expect(
        tester.getTopLeft(rows.at(2)).dx,
        tester.getTopLeft(rows.first).dx,
      );
    });
  });

  group('Server Information', () {
    testWidgets('1920: Account takes a second column like Sync', (
      tester,
    ) async {
      await pump(tester, const Size(1920, 1080), server);
      expect(
        left(tester, find.text('Account')) -
            left(tester, find.text('Addresses')),
        second,
      );
      expect(
        tester.getTopLeft(find.text('Account').first).dy,
        lessThan(tester.getBottomLeft(find.text('Sign Out').first).dy),
      );
    });

    testWidgets('1280: one column, as before', (tester) async {
      await pump(tester, const Size(1280, 800), server);
      expect(
        left(tester, find.text('Account')),
        left(tester, find.text('Addresses')),
      );
      expect(
        tester.getTopLeft(find.text('Account').first).dy,
        greaterThan(tester.getBottomLeft(find.text('example.com').first).dy),
      );
    });

    testWidgets('phone 412: one column, as before', (tester) async {
      await pump(tester, const Size(412, 800), server, pane: false);
      expect(
        left(tester, find.text('Account')),
        left(tester, find.text('Addresses')),
      );
    });
  });

  group('Colors preview', () {
    // The Home strip's album cards are drawn whole: inside the mini screen,
    // inside the frame, and under no clip that is smaller than they are.
    for (final (window, flat) in <(Size, bool)>[
      (const Size(1280, 800), false),
      (const Size(1920, 1080), false),
      // Flat text over artwork stacks a caption under each cover.
      (const Size(1280, 800), true),
      (const Size(1920, 1080), true),
    ]) {
      testWidgets('${window.width.toInt()} flat=$flat: the Look cards are '
          'not cropped', (tester) async {
        await pump(tester, window, colors, flat: flat);
        expect(tester.takeException(), isNull);
        final surfaceFinder = find.byKey(
          const ValueKey<String>('miniScreenSurface'),
        );
        // The frame: the band across the top, or the column's box.
        final frame = tester.getRect(
          find
              .ancestor(of: surfaceFinder, matching: find.byType(ClipRRect))
              .first,
        );
        final surface = tester.getRect(surfaceFinder);
        expect(
          frame.contains(surface.topLeft) &&
              frame.contains(surface.bottomRight),
          isTrue,
          reason: 'mini screen $surface inside frame $frame',
        );
        final cards = find.byType(AlbumCardContent);
        expect(cards, findsNWidgets(2));
        for (var i = 0; i < 2; i++) {
          final card = tester.getRect(cards.at(i));
          expect(
            surface.inflate(0.5).contains(card.topLeft) &&
                surface.inflate(0.5).contains(card.bottomRight),
            isTrue,
            reason: 'card $card inside mini screen $surface',
          );
          final clips = find.ancestor(
            of: cards.at(i),
            matching: find.byType(ClipRect),
          );
          for (final clip in clips.evaluate()) {
            final box = tester.getRect(
              find.byElementPredicate((e) => e == clip),
            );
            expect(
              box.inflate(0.5).contains(card.topLeft) &&
                  box.inflate(0.5).contains(card.bottomRight),
              isTrue,
              reason: 'a ClipRect $box crops card $card',
            );
          }
        }
      });
    }
  });
}
