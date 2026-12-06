import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/routing/app_routes.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

/// The index as the Settings screen builds it: one category per page in
/// [pages], plus every row whose category is listed.
List<SettingsSearchEntry> _entries(Set<SettingsPage> pages) {
  final categories = <SettingsSearchEntry>[
    for (final page in pages)
      SettingsSearchEntry(
        title: switch (page) {
          SettingsPage.playback => _l10n.settingsPlaybackTitle,
          SettingsPage.appearance => _l10n.settingsAppearanceTitle,
          SettingsPage.interface => _l10n.settingsInterfaceTitle,
          SettingsPage.haptics => _l10n.hapticsTitle,
          SettingsPage.desktop => _l10n.desktopSettingsTitle,
          _ => page.name,
        },
        icon: Icons.circle,
        page: page,
        keywords: settingsCategoryKeywords(page, _l10n),
      ),
  ];
  return <SettingsSearchEntry>[
    ...categories,
    for (final item in SettingsSearchItem.values)
      if (pages.contains(item.category))
        SettingsSearchEntry(
          title: item.strings(_l10n).title,
          icon: Icons.circle,
          item: item,
          path: item.strings(_l10n).path,
          keywords: item.strings(_l10n).keywords,
        ),
  ];
}

const _phone = <SettingsPage>{
  SettingsPage.server,
  SettingsPage.integrations,
  SettingsPage.playback,
  SettingsPage.sync,
  SettingsPage.cache,
  SettingsPage.appearance,
  SettingsPage.interface,
  SettingsPage.haptics,
  SettingsPage.about,
};
final _desktop = <SettingsPage>{
  ..._phone.difference(const <SettingsPage>{SettingsPage.haptics}),
  SettingsPage.desktop,
};

List<SettingsSearchItem?> _items(String query, Set<SettingsPage> pages) => [
  for (final hit in searchSettings(query, _entries(pages))) hit.entry.item,
];

void main() {
  test('rep finds the ReplayGain row first', () {
    expect(_items('rep', _phone).first, SettingsSearchItem.replayGain);
  });

  test('loud finds ReplayGain by keyword and names the keyword', () {
    final hit = searchSettings('loud', _entries(_phone)).first;
    expect(hit.entry.item, SettingsSearchItem.replayGain);
    expect(hit.keyword, 'loudness');
  });

  test('volume finds ReplayGain', () {
    expect(_items('volume', _phone), contains(SettingsSearchItem.replayGain));
  });

  test('play lists the Playback category, then its rows', () {
    final hits = searchSettings('play', _entries(_phone));
    expect(hits.first.entry.page, SettingsPage.playback);
    expect(hits.first.entry.item, isNull);
    expect(hits[1].entry.item?.page, SettingsPage.playback);
  });

  test('dark finds Theme Mode and themes finds Appearance', () {
    expect(_items('dark', _phone).first, SettingsSearchItem.themeMode);
    final themes = searchSettings('themes', _entries(_phone)).first;
    expect(themes.entry.page, SettingsPage.appearance);
  });

  test('diacritics fold in the query', () {
    expect(_items('Réplay', _phone), contains(SettingsSearchItem.replayGain));
  });

  test('nothing searchable or nothing matching is empty', () {
    expect(searchSettings('zzq', _entries(_phone)), isEmpty);
    expect(searchSettings('...', _entries(_phone)), isEmpty);
  });

  test('a substring hit highlights the typed run', () {
    final hit = searchSettings(
      'gain',
      _entries(_phone),
    ).firstWhere((h) => h.entry.item == SettingsSearchItem.replayGain);
    expect(hit.highlight, const TextRange(start: 6, end: 10));
  });

  test('platform rows follow the listed categories', () {
    final onDesktop = _items('', _desktop);
    expect(onDesktop, isEmpty);
    bool has(Set<SettingsPage> pages, SettingsPage page) =>
        _entries(pages).any((e) => e.item?.page == page);
    expect(has(_desktop, SettingsPage.haptics), isFalse);
    expect(has(_desktop, SettingsPage.shortcuts), isTrue);
    expect(has(_phone, SettingsPage.shortcuts), isFalse);
    expect(has(_phone, SettingsPage.desktop), isFalse);
    expect(has(_phone, SettingsPage.haptics), isTrue);
  });

  test('every item opens an Appearance sub-page or its own page', () {
    for (final item in SettingsSearchItem.values) {
      expect(item.location, startsWith(item.page.location));
      expect(AppRoutes.settingsFocus(item), contains('focus=${item.name}'));
    }
  });
}
