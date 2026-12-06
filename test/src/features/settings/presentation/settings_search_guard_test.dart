import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/onboarding/presentation/setup_highlights_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/about_screen.dart';
import 'package:navis/src/features/settings/presentation/appearance_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/cache_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/desktop_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/desktop_shortcuts_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/haptics_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/interface_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/playback_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/features/settings/presentation/sync_settings_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';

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

/// Section headings that are deliberately not searchable, with the reason.
/// Server and Integrations headings are checked by their own screen tests.
const _unindexedHeadings = <String, Set<String>>{};

/// Guard for the Settings search index: every indexed row of a page mounts a
/// [SettingsSearchTarget] when the page opens on any of its items, so a
/// result can always reveal its row. The desktop run covers the Desktop and
/// Shortcuts pages, the phone run the Haptics page.
void main() {
  final database = createTestDatabase();
  tearDownAll(database.close);

  final pages =
      <
        ({String name, bool desktop, Widget Function(SettingsSearchItem) build})
      >[
        (
          name: 'playback',
          desktop: false,
          build: (f) => PlaybackSettingsScreen(focus: f),
        ),
        (
          name: 'sync',
          desktop: false,
          build: (f) => SyncSettingsScreen(focus: f),
        ),
        (
          name: 'cache',
          desktop: false,
          build: (f) => CacheSettingsScreen(focus: f),
        ),
        (
          name: 'colors',
          desktop: false,
          build: (f) =>
              AppearanceSettingsScreen(page: AppearancePage.colors, focus: f),
        ),
        (
          name: 'layout',
          desktop: false,
          build: (f) =>
              AppearanceSettingsScreen(page: AppearancePage.layout, focus: f),
        ),
        (
          name: 'interface',
          desktop: false,
          build: (f) => InterfaceSettingsScreen(focus: f),
        ),
        (
          name: 'haptics',
          desktop: false,
          build: (f) => HapticsSettingsScreen(focus: f),
        ),
        (name: 'about', desktop: false, build: (f) => AboutScreen(focus: f)),
        (
          name: 'desktop',
          desktop: true,
          build: (f) => DesktopSettingsScreen(focus: f),
        ),
        (
          name: 'shortcuts',
          desktop: true,
          build: (f) => DesktopShortcutsSettingsScreen(focus: f),
        ),
      ];

  final l10n = lookupAppLocalizations(const Locale('en'));
  for (final page in pages) {
    final items = SettingsSearchItem.values.where(
      (i) => i.location == _locationOf(page.name),
    );
    testWidgets('${page.name}: every item mounts its target', (tester) async {
      debugDefaultTargetPlatformOverride = page.desktop
          ? TargetPlatform.linux
          : TargetPlatform.android;
      expect(items, isNotEmpty);
      final unindexed = <String>{};
      for (final item in items) {
        setAdaptiveTestViewport(
          tester,
          page.desktop ? const Size(1280, 800) : const Size(390, 844),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: _overrides(database),
            child: MaterialApp(
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: page.build(item),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          find.byWidgetPredicate(
            (w) => w is SettingsSearchTarget && w.item == item,
            skipOffstage: false,
          ),
          findsOneWidget,
          reason: '${item.name} has no target on ${page.name}',
        );
        for (final heading
            in tester
                .widgetList<NavisSectionHeader>(
                  find.byType(NavisSectionHeader, skipOffstage: false),
                )
                .map((h) => h.title)) {
          final known = items.any((i) {
            final s = i.strings(l10n);
            return s.title == heading || s.path.contains(heading);
          });
          if (!known &&
              !(_unindexedHeadings[page.name] ?? {}).contains(heading)) {
            unindexed.add(heading);
          }
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      }
      debugDefaultTargetPlatformOverride = null;
      expect(
        unindexed,
        isEmpty,
        reason:
            'headings on ${page.name} that are neither an indexed row, a path '
            'section, nor allowlisted',
      );
    });
  }

  test('every item belongs to a page the guard covers', () {
    // Server and Integrations are covered in their own screen tests, which
    // hold the fakes those pages need.
    final covered = <String>{
      SettingsPage.server.location,
      SettingsPage.integrations.location,
      ...pages.map((p) => _locationOf(p.name)),
    };
    for (final item in SettingsSearchItem.values) {
      expect(covered, contains(item.location), reason: item.name);
    }
  });
}

String _locationOf(String name) => switch (name) {
  'colors' => AppearancePage.colors.location,
  'layout' => AppearancePage.layout.location,
  _ => SettingsPage.values.byName(name).location,
};
