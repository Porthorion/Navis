import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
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
import 'package:navis/src/routing/desktop_commands.dart';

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

/// Row titles and headings that are deliberately not searchable, per page,
/// with the reason. Anything else outside a [SettingsSearchTarget] that is not
/// an entry's title fails the guard. Server and Integrations are checked by
/// their own screen tests, which hold the fakes those pages need.
final _unindexed = <String, Map<String, String>>{
  'playback': {
    ..._because('row under the indexed Queue section', [
      'Album Queue',
      'Liked Queue',
    ]),
    ..._because('row under the indexed Transitions section', [
      'Enable Gapless Playback',
      'Enable Cross-Fade',
    ]),
    ..._because('value row under an indexed Playback section', [
      'Equalizer',
      'When the queue ends',
      'Loudness',
      'Max Bitrate',
      'Preferred Format',
    ]),
    ..._because('ReplayGain option, folded into the ReplayGain entry', [
      'Quiet',
      'Normal',
      'Loud',
      'Custom',
      'Automatic (-8 dB)',
    ]),
    ..._because('match flow is not indexed (brief)', ['Match Flow']),
    ..._because("heading of the section in an indexed row's path", ['Lyrics']),
    ..._because(
      'link row to the Scrobbling entry, which now lives in Integrations',
      ['Scrobbling'],
    ),
  },
  'sync': _because('sync status or detail, reached through the Sync category', [
    'Auto-Sync Interval',
    'Repair Library',
    'Last Catalog Update',
    'Starred and Playlist Headers',
  ]),
  'cache': _because('action or option under an indexed cache section', [
    'Clear Streaming Cache',
    'No Limit',
    'Clear Cover Art Cache',
    'Delete All Presets',
    'Reset Caches & Rebuild Library',
  ]),
  for (final name in ['appearance', 'appearance-desktop'])
    name: _because(
      'link row to an Appearance page, found through the '
      'Appearance category',
      ['Colors', 'Layout', 'Shape'],
    ),
  'colors': {
    ..._because(
      'colour option reached through the Appearance category or Theme Mode '
      'keywords (G2 follow-up if it needs its own entry)',
      [
        'Dynamic Album Color',
        'Fine-Tune Colors',
        'Night Schedule',
        'Album Art Shade',
      ],
    ),
    ..._because(
      'Theme Mode choices; the test font (Ahem) is too wide for the segments, '
      'so the radio fallback shows them',
      ['Light', 'Dark', 'OLED', 'Auto'],
    ),
  },
  'interface': _because(
    'Home & Library option listed under the indexed Pages section',
    [
      'Auto-Advance Recommendations',
      'You Might Like',
      'New Releases',
      'Recently Liked Albums',
      'Liked Tracks',
      'Recently Added',
      'Random Albums',
      'Recently Played',
      'Most Played',
      'Recently Played Tracks',
      'Frequent Albums',
      'Jump Back In',
      'Quick Picks',
      'Your Artists',
      'Browse by Genre',
      'Made for You',
      'By Decade',
      'On This Day',
      'Albums',
      'Liked',
      'Artists',
      'Playlists',
      'Radio',
    ],
  ),
  'haptics': _because('heading above the indexed haptics switches', [
    'Notifications',
  ]),
  'about': _because(
    "About link, usage stat or update row outside the brief's index scope "
    '(follow-up if wanted)',
    [
      'Today',
      'Last 7 Days',
      'Last 30 Days',
      'Last 7 Days by Feature',
      'Reset Usage Stats',
      'Check for Updates',
      'Website',
      'Source Code',
      'Contact Support',
      'Privacy Policy',
      'License',
    ],
  ),
  'desktop': _because('option or heading under an indexed Desktop row', [
    'Collapse Sidebar',
    'Navigation Style',
    'Panel Style',
    'Window',
  ]),
  'shortcuts': _because(
    'configurable shortcut, found through the Keyboard shortcuts link row '
    '(its keywords are checked below)',
    [
      for (final action in configurableDesktopShortcutActions)
        desktopShortcutActionTitle(action, _l10n),
    ],
  ),
};

final _l10n = lookupAppLocalizations(const Locale('en'));

Map<String, String> _because(String reason, List<String> titles) => {
  for (final title in titles) title: reason,
};

/// The text a row title widget shows, or null for a non-text title.
String? _plain(Widget? w) =>
    w is Text ? (w.data ?? w.textSpan?.toPlainText()) : null;

/// The title or heading of a row-like widget.
String? _titleOf(Widget w) => switch (w) {
  ListTile() => _plain(w.title),
  SwitchListTile() => _plain(w.title),
  NavisSwitchListTile() => _plain(w.title),
  DesktopListRow() => w.title,
  NavisSectionHeader() => w.title,
  _ => null,
};

/// Every title or heading text shown below [root].
Set<String> _shownTexts(Element root) {
  final texts = <String>{};
  void visit(Element e) {
    final w = e.widget;
    final text = _titleOf(w) ?? _plain(w);
    if (text != null) texts.add(text);
    if (w is RichText) texts.add(w.text.toPlainText());
    e.visitChildren(visit);
  }

  visit(root);
  return texts;
}

/// Rows only a touch shell mounts (the phone dock) and rows only the desktop
/// shell mounts.
const _touchOnlyItems = {
  SettingsSearchItem.miniPlayerStyle,
  SettingsSearchItem.miniPlayerProgress,
  SettingsSearchItem.nowPlayingTitleAlign,
};
const _desktopOnlyItems = {SettingsSearchItem.lyricsModeStyle};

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
          name: 'appearance',
          desktop: false,
          build: (f) => AppearanceSettingsScreen(focus: f),
        ),
        (
          name: 'appearance-desktop',
          desktop: true,
          build: (f) => AppearanceSettingsScreen(focus: f),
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
          name: 'layout-desktop',
          desktop: true,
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

  final l10n = _l10n;
  for (final page in pages) {
    // Rows that exist on one runtime only mount on that runtime.
    final items = SettingsSearchItem.values.where(
      (i) =>
          i.location == _locationOf(page.name) &&
          (page.desktop
              ? !_touchOnlyItems.contains(i)
              : !_desktopOnlyItems.contains(i)),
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
        final own = items.map((i) => i.strings(l10n).title).toSet();
        final target = tester.element(
          find.byWidgetPredicate(
            (w) => w is SettingsSearchTarget && w.item == item,
            skipOffstage: false,
          ),
        );
        // A swapped title is caught here: a target shows its own item's title.
        final strings = item.strings(l10n);
        expect(
          _shownTexts(target),
          anyOf(
            contains(strings.title),
            // Some targets wrap the section the row sits in.
            contains(strings.path.split(' › ').last),
            // The Haptics master names its state, "Haptics On" or "Haptics Off".
            contains(
              item == SettingsSearchItem.hapticsMaster
                  ? l10n.hapticsMasterOn
                  : strings.title,
            ),
            contains(
              item == SettingsSearchItem.hapticsMaster
                  ? l10n.hapticsMasterOff
                  : strings.title,
            ),
          ),
          reason: '${item.name} target on ${page.name} shows another title',
        );
        final rows = <Type>[
          ListTile,
          SwitchListTile,
          NavisSwitchListTile,
          DesktopListRow,
          NavisSectionHeader,
        ];
        for (final element in rows.expand(
          (t) => tester.elementList(
            find.byWidgetPredicate(
              (w) => w.runtimeType == t,
              skipOffstage: false,
            ),
          ),
        )) {
          final title = _titleOf(element.widget);
          if (title == null) continue;
          final searchable =
              element.findAncestorWidgetOfExactType<SettingsSearchTarget>() !=
                  null ||
              own.contains(title) ||
              (_unindexed[page.name] ?? const <String, String>{}).containsKey(
                title,
              );
          if (!searchable) unindexed.add(title);
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      }
      debugDefaultTargetPlatformOverride = null;
      expect(
        unindexed,
        isEmpty,
        reason:
            'row titles or headings on ${page.name} outside every target that '
            'are neither an entry title nor allowlisted',
      );
    });
  }

  test('the Keyboard shortcuts row carries every configurable label', () {
    final keywords = SettingsSearchItem.keyboardShortcuts
        .strings(_l10n)
        .keywords;
    for (final action in configurableDesktopShortcutActions) {
      expect(keywords, contains(desktopShortcutActionTitle(action, _l10n)));
    }
  });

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
  'appearance' || 'appearance-desktop' => SettingsPage.appearance.location,
  'colors' => AppearancePage.colors.location,
  'layout' || 'layout-desktop' => AppearancePage.layout.location,
  _ => SettingsPage.values.byName(name).location,
};
