import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_layout.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

/// One category per listed page, as the Settings screen lists them; the rows
/// come from production [settingsSearchEntries]. Which pages are listed per
/// platform is tested on the screen itself (settings_search_screen_test).
List<SettingsSearchEntry> _entries(
  Set<SettingsPage> pages, {
  bool touchDock = true,
  bool phoneNav = true,
  bool playerMerge = true,
  bool desktop = false,
  bool mobileData = true,
  bool casting = true,
  bool android = false,
}) => settingsSearchEntries(
  <SettingsSearchEntry>[
    for (final page in pages)
      SettingsSearchEntry(
        title: switch (page) {
          SettingsPage.playback => _l10n.settingsPlaybackTitle,
          SettingsPage.appearance => _l10n.settingsAppearanceTitle,
          SettingsPage.interface => _l10n.settingsInterfaceTitle,
          SettingsPage.haptics => _l10n.hapticsTitle,
          SettingsPage.notifications => _l10n.notificationsSettingsTitle,
          SettingsPage.desktop => _l10n.desktopSettingsTitle,
          _ => page.name,
        },
        icon: Icons.circle,
        page: page,
        keywords: settingsCategoryKeywords(page, _l10n),
      ),
  ],
  _l10n,
  touchDock: touchDock,
  phoneNav: phoneNav,
  playerMerge: playerMerge,
  desktop: desktop,
  mobileData: mobileData,
  casting: casting,
  android: android,
);

const _phone = <SettingsPage>{
  SettingsPage.server,
  SettingsPage.integrations,
  SettingsPage.playback,
  SettingsPage.sync,
  SettingsPage.cache,
  SettingsPage.appearance,
  SettingsPage.interface,
  SettingsPage.haptics,
  SettingsPage.notifications,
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
  test('full screen finds Now Playing Layout on every shell', () {
    for (final pages in <Set<SettingsPage>>[_phone, _desktop]) {
      final hit = searchSettings('full screen', _entries(pages)).first;
      expect(hit.entry.item, SettingsSearchItem.nowPlayingLayout);
    }
  });

  test('title alignment finds Title Alignment on touch shells only', () {
    for (final query in ['title alignment', 'left aligned']) {
      final hit = searchSettings(query, _entries(_phone)).first;
      expect(hit.entry.item, SettingsSearchItem.nowPlayingTitleAlign);
      expect(hit.entry.title, 'Title Alignment');
      expect(
        searchSettings(
          query,
          _entries(_desktop, touchDock: false),
        ).where((h) => h.entry.item == SettingsSearchItem.nowPlayingTitleAlign),
        isEmpty,
      );
    }
  });

  test('floating finds Mini Player Style on phones only', () {
    Set<SettingsSearchItem?> items(List<SettingsSearchEntry> e) => {
      for (final h in searchSettings('floating', e)) h.entry.item,
    };
    expect(
      items(_entries(_phone)),
      contains(SettingsSearchItem.miniPlayerStyle),
    );
    expect(
      items(_entries(_phone, touchDock: false)),
      isNot(contains(SettingsSearchItem.miniPlayerStyle)),
    );
  });

  test('docked finds Mini Player Style', () {
    expect({
      for (final h in searchSettings('docked', _entries(_phone))) h.entry.item,
    }, contains(SettingsSearchItem.miniPlayerStyle));
  });

  test('Player Separation is found only while the merge gate holds', () {
    expect(
      searchSettings('player separation', _entries(_phone)).first.entry.item,
      SettingsSearchItem.playerSeparation,
    );
    expect(
      searchSettings(
        'player separation',
        _entries(_phone, playerMerge: false),
      ).where((h) => h.entry.item == SettingsSearchItem.playerSeparation),
      isEmpty,
    );
  });

  test('Nav Bar Labels is found on phone navs only', () {
    expect(
      searchSettings('classic', _entries(_phone)).map((h) => h.entry.item),
      contains(SettingsSearchItem.floatingNavLabels),
    );
    expect(
      searchSettings(
        'nav bar labels',
        _entries(_phone, phoneNav: false),
      ).where((h) => h.entry.item == SettingsSearchItem.floatingNavLabels),
      isEmpty,
    );
  });

  test('capsule finds Nav Bar Style on phone navs only', () {
    expect(
      searchSettings('capsule', _entries(_phone)).first.entry.item,
      isIn(<SettingsSearchItem>[
        SettingsSearchItem.navBarStyle,
        SettingsSearchItem.miniPlayerArtShape,
        SettingsSearchItem.floatingNavLabels,
      ]),
    );
    expect(
      searchSettings('hide on scroll', _entries(_phone)).first.entry.item,
      SettingsSearchItem.navHideOnScroll,
    );
    expect(
      searchSettings('hide on scroll', _entries(_phone, phoneNav: false)),
      isEmpty,
    );
  });

  test(
    'waveform finds its rows; the player bar one only on the desktop page',
    () {
      final phone = _items('waveform', _phone);
      expect(
        phone,
        containsAll(<SettingsSearchItem>[
          SettingsSearchItem.waveformSeekBar,
          SettingsSearchItem.waveformStyle,
          SettingsSearchItem.waveformShowHandle,
        ]),
      );
      expect(phone, isNot(contains(SettingsSearchItem.waveformDesktopBar)));
      expect(
        _items('waveform', _desktop),
        contains(SettingsSearchItem.waveformDesktopBar),
      );
    },
  );

  test('mini player shape finds Floating Shape on every shell', () {
    for (final pages in <Set<SettingsPage>>[_phone, _desktop]) {
      for (final query in ['mini player circle', 'mini player art shape']) {
        final hit = searchSettings(query, _entries(pages)).first;
        expect(hit.entry.item, SettingsSearchItem.miniPlayerArtShape);
        expect(hit.entry.title, 'Floating Shape');
      }
    }
  });

  test('edge line finds Mini Player Progress on phones only', () {
    final hit = searchSettings('edge line', _entries(_phone)).first;
    expect(hit.entry.item, SettingsSearchItem.miniPlayerProgress);
    expect(hit.entry.title, 'Mini Player Progress');
    expect(
      searchSettings('edge line', _entries(_phone, touchDock: false)),
      isEmpty,
    );
  });

  test('lyrics style finds Lyrics Style on desktop only', () {
    final hit = searchSettings(
      'lyrics style',
      _entries(_desktop, touchDock: false, desktop: true),
    ).first;
    expect(hit.entry.item, SettingsSearchItem.lyricsModeStyle);
    expect(hit.entry.title, 'Lyrics Style');
    expect(
      searchSettings('immersive', _entries(_desktop, desktop: true)),
      isNotEmpty,
    );
    for (final query in ['lyrics style', 'immersive']) {
      expect([
        for (final h in searchSettings(query, _entries(_phone))) h.entry.item,
      ], isNot(contains(SettingsSearchItem.lyricsModeStyle)));
    }
  });

  for (final (size, shows) in <(Size, bool)>[
    (const Size(1280, 800), true),
    (const Size(800, 1280), true),
    (const Size(1194, 834), false),
    (const Size(390, 844), false),
  ]) {
    testWidgets('touch ${size.width.toInt()}x${size.height.toInt()}: Lyrics '
        'Style is ${shows ? 'listed' : 'not listed'}', (tester) async {
      late bool row;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(size: size),
          child: AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: false,
              viewportSize: size,
              safePadding: EdgeInsets.zero,
            ),
            child: Builder(
              builder: (context) {
                row = showsLyricsModeStyleRow(context);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      expect(row, shows);
    });
  }

  test('rep finds the ReplayGain row first', () {
    expect(_items('rep', _phone).first, SettingsSearchItem.replayGain);
  });

  test('loud finds ReplayGain by keyword and names the keyword', () {
    final hit = searchSettings('consistent', _entries(_phone)).first;
    expect(hit.entry.item, SettingsSearchItem.replayGain);
    expect(hit.keyword, 'consistent');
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

  test('settingsSearchValue reads AppSettings rows only', () {
    const defaults = AppSettingsModel.defaults();
    final on = defaults.copyWith(crossfadeEnabled: true);
    expect(
      settingsSearchValue(SettingsSearchItem.replayGain, defaults, _l10n),
      _l10n.playbackSettingsReplayGainModeSmart,
    );
    expect(
      settingsSearchValue(SettingsSearchItem.crossfadeEnable, on, _l10n),
      _l10n.settingsSearchValueOn,
    );
    expect(
      settingsSearchValue(SettingsSearchItem.crossfadeEnable, defaults, _l10n),
      _l10n.settingsSearchValueOff,
    );
    expect(
      settingsSearchValue(SettingsSearchItem.shortcutPlayPause, on, _l10n),
      isNull,
    );
    expect(
      settingsSearchValue(SettingsSearchItem.keyboardShortcuts, on, _l10n),
      isNull,
    );
  });

  test('waveform Off hides the style and handle values', () {
    final s = const AppSettingsModel.defaults().copyWith(
      waveformSeekBar: 'off',
    );
    expect(
      settingsSearchValue(SettingsSearchItem.waveformStyle, s, _l10n),
      isNull,
    );
    expect(
      settingsSearchValue(SettingsSearchItem.waveformShowHandle, s, _l10n),
      isNull,
    );
  });

  test('settingsSearchValue reads the waveform settings', () {
    final s = const AppSettingsModel.defaults().copyWith(
      waveformSeekBar: 'always',
      waveformStyle: 'smooth',
      waveformShowHandle: true,
    );
    String? v(SettingsSearchItem i) => settingsSearchValue(i, s, _l10n);
    expect(
      v(SettingsSearchItem.waveformSeekBar),
      _l10n.appearanceWaveformModeOn,
    );
    expect(
      v(SettingsSearchItem.waveformStyle),
      _l10n.appearanceWaveformStyleSmooth,
    );
    expect(
      v(SettingsSearchItem.waveformShowHandle),
      _l10n.settingsSearchValueOn,
    );
    expect(
      v(SettingsSearchItem.waveformDesktopBar),
      _l10n.settingsSearchValueOff,
    );
  });

  test('settingsSearchValue shows the effective state, not the stored one', () {
    const defaults = AppSettingsModel.defaults();
    final on = defaults.copyWith(crossfadeEnabled: true);
    // Crossfade off: the type row is gated away, so it has no value.
    expect(
      settingsSearchValue(SettingsSearchItem.crossfadeMode, defaults, _l10n),
      isNull,
    );
    expect(
      settingsSearchValue(SettingsSearchItem.crossfadeMode, on, _l10n),
      isNotNull,
    );
    // Casting locks crossfade and ReplayGain: no value to read or change.
    expect(
      settingsSearchValue(
        SettingsSearchItem.crossfadeEnable,
        on,
        _l10n,
        castNoCrossfade: true,
      ),
      isNull,
    );
    expect(
      settingsSearchValue(
        SettingsSearchItem.crossfadeMode,
        on,
        _l10n,
        castNoCrossfade: true,
      ),
      isNull,
    );
    expect(
      settingsSearchValue(
        SettingsSearchItem.replayGain,
        defaults,
        _l10n,
        castNoReplayGain: true,
      ),
      isNull,
    );
    expect(
      settingsSearchValue(SettingsSearchItem.replayGain, defaults, _l10n),
      isNotNull,
    );
  });

  test('quick search and go to library find the Keyboard shortcuts row', () {
    for (final query in ['quick search', 'go to library', 'shortcut']) {
      expect(
        _items(query, _desktop),
        contains(SettingsSearchItem.keyboardShortcuts),
        reason: query,
      );
    }
  });

  test('Notifications page and each toggle are searchable', () {
    expect(
      _items('Download Failed', _phone),
      contains(SettingsSearchItem.notificationsDownloadFailed),
    );
    expect(
      _items('Back Online', _desktop),
      contains(SettingsSearchItem.notificationsBackOnline),
    );
    expect(
      _entries(_phone).any((e) => e.item?.page == SettingsPage.notifications),
      isTrue,
    );
  });

  test('Android Auto is found on Android only', () {
    List<SettingsSearchItem?> find({required bool android}) => [
      for (final hit in searchSettings(
        'android auto',
        _entries(_phone, android: android),
      ))
        hit.entry.item,
    ];
    expect(find(android: true), contains(SettingsSearchItem.androidAuto));
    expect(
      find(android: false),
      isNot(contains(SettingsSearchItem.androidAuto)),
    );
  });

  test('rows follow the listed categories', () {
    expect(_items('', _desktop), isEmpty);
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

  group('desktop runtime wording and visibility (#1397)', () {
    // The desktop runtime: no mobile data, Lyrics Style row present.
    List<SettingsSearchEntry> desktopEntries({bool casting = true}) => _entries(
      _desktop,
      touchDock: false,
      phoneNav: false,
      desktop: true,
      mobileData: false,
      casting: casting,
    );
    SettingsSearchEntry? entry(
      List<SettingsSearchEntry> all,
      SettingsSearchItem item,
    ) => all.where((e) => e.item == item).firstOrNull;

    test('cellular rows and prefetch say metered connection on desktop', () {
      final all = desktopEntries();
      for (final item in [
        SettingsSearchItem.cellularBitrate,
        SettingsSearchItem.cellularFormat,
      ]) {
        final e = entry(all, item)!;
        expect(e.path, contains('Metered Connection'));
        expect(e.path, isNot(contains('Cellular')));
      }
      expect(
        entry(all, SettingsSearchItem.prefetchNext)!.title,
        'Prefetch the next song on a metered connection',
      );
      expect(
        [for (final h in searchSettings('metered', all)) h.entry.item],
        containsAll([
          SettingsSearchItem.cellularBitrate,
          SettingsSearchItem.cellularFormat,
          SettingsSearchItem.prefetchNext,
        ]),
      );
    });

    test('Crossfade helper says metered connection on desktop only', () {
      expect(
        entry(desktopEntries(), SettingsSearchItem.crossfadeEnable)!.helper,
        contains('On a metered connection it only'),
      );
      expect(
        entry(_entries(_phone), SettingsSearchItem.crossfadeEnable)!.helper,
        contains('On mobile data it only'),
      );
    });

    test('phones keep the cellular wording', () {
      final all = _entries(_phone);
      expect(
        entry(all, SettingsSearchItem.cellularBitrate)!.path,
        contains('Cellular Streaming'),
      );
      expect(
        entry(all, SettingsSearchItem.prefetchNext)!.title,
        'Prefetch the next song on mobile data',
      );
      expect(
        entry(all, SettingsSearchItem.miniPlayerArtShape)!.title,
        'Floating Shape',
      );
      expect(entry(all, SettingsSearchItem.nowPlayingLayout)!.helper, isNull);
    });

    test('Now Playing Layout and Lyrics Style carry the wide-window note', () {
      final all = desktopEntries();
      for (final item in [
        SettingsSearchItem.nowPlayingLayout,
        SettingsSearchItem.lyricsModeStyle,
      ]) {
        expect(
          entry(all, item)!.helper,
          'Applies to Now Playing in a wide window.',
        );
      }
    });

    test('Large Seek Time is searchable on every shell', () {
      for (final pages in <Set<SettingsPage>>[_phone, _desktop]) {
        for (final query in ['large seek time', 'big time drag']) {
          expect(
            _items(query, pages),
            contains(SettingsSearchItem.largeSeekTime),
            reason: query,
          );
        }
      }
    });

    test('Lyrics Follow Seeking is searchable on every shell', () {
      for (final pages in <Set<SettingsPage>>[_phone, _desktop]) {
        for (final query in ['lyrics follow seeking', 'lyrics drag']) {
          expect(
            _items(query, pages),
            contains(SettingsSearchItem.lyricFollowSeeking),
            reason: query,
          );
        }
      }
    });

    test('Lyric Line While Seeking is searchable on every shell (#1422)', () {
      for (final pages in <Set<SettingsPage>>[_phone, _desktop]) {
        for (final query in ['lyric while seeking', 'lyrics scrub']) {
          expect(
            _items(query, pages),
            contains(SettingsSearchItem.lyricWhileSeeking),
            reason: query,
          );
        }
      }
    });

    test('Full-Screen Lyrics is searchable on phones only', () {
      expect(entry(desktopEntries(), SettingsSearchItem.lyrics), isNull);
      expect([
        for (final h in searchSettings('fullscreen', desktopEntries()))
          h.entry.item,
      ], isNot(contains(SettingsSearchItem.lyrics)));
      expect(entry(_entries(_phone), SettingsSearchItem.lyrics), isNotNull);
    });

    test('Floating Shape is Mini Player Shape on desktop', () {
      final all = desktopEntries();
      expect(
        entry(all, SettingsSearchItem.miniPlayerArtShape)!.title,
        'Mini Player Shape',
      );
      expect(
        searchSettings('mini player shape', all).first.entry.item,
        SettingsSearchItem.miniPlayerArtShape,
      );
    });

    test('Casting Tips is searchable only while casting is enabled', () {
      expect(
        entry(
          desktopEntries(casting: false),
          SettingsSearchItem.notificationsCastingTips,
        ),
        isNull,
      );
      expect(
        entry(desktopEntries(), SettingsSearchItem.notificationsCastingTips),
        isNotNull,
      );
    });

    test('Desktop page rows are searchable on desktop only', () {
      const rows = [
        SettingsSearchItem.desktopNavbarStyle,
        SettingsSearchItem.desktopNavbarAutohide,
        SettingsSearchItem.desktopPanelStyle,
      ];
      final all = desktopEntries();
      for (final item in rows) {
        expect(entry(all, item), isNotNull, reason: item.name);
        expect(entry(_entries(_phone), item), isNull, reason: item.name);
      }
      expect(
        searchSettings('autohide', all).first.entry.item,
        SettingsSearchItem.desktopNavbarAutohide,
      );
      expect(
        searchSettings('panel style', all).first.entry.item,
        SettingsSearchItem.desktopPanelStyle,
      );
      expect(
        searchSettings('navigation style', all).first.entry.item,
        SettingsSearchItem.desktopNavbarStyle,
      );
    });

    test('the sync unmetered-only row stays searchable on desktop', () {
      expect(
        entry(desktopEntries(), SettingsSearchItem.syncMobileData),
        isNotNull,
      );
    });
  });
}
