import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart'
    show EqConfiguration, EqPreset;
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/routing/app_routes.dart';

/// SS1 P0: the golden-query baseline for Settings search. Queries and expected
/// titles come from ops/design-spacing-1-6/oq/ss1/golden-queries.md (55 rows,
/// #21 and #54 split in two = 57). Expected values are title strings, so the
/// table runs on today's index; a row passes when any expected title is in the top 3 hits
/// (category rows count). The test reports every row and ratchets the rates:
/// later SS1 phases raise the baselines, never lower them. Owner acceptance
/// target: >= 90% top-3 and 100% of kind A.
///
/// SS1 P2 enforces the matcher: rows whose expected entry exists today must
/// reach >= 90% top-3 (100% of kind A). Rows whose entry is a P5 migration
/// are listed in [_needsP5] and stay out of the denominator until P5 adds the
/// entry; a guard test fails when a listed row's entry appears (so P5 flips
/// it) or an unlisted row's entry is missing.

final _l10n = lookupAppLocalizations(const Locale('en'));

/// The saved preset the plan names for row 24.
final _hd600 = EqPreset(
  id: 'saved:hd600',
  name: 'Sennheiser HD 600 (oratory1990)',
  configuration: EqConfiguration.flat(),
);
final _lexicon = SettingsSearchLexicon.of(_l10n);

/// Rows whose expected entry is not in the index yet (SS1 P5 adds them).
const _needsP5 = <String>{
  '28',
  '30',
  '31',
  '33',
  '34',
  '37',
  '38',
  '39',
  '52',
  '53',
};

enum _Kind { exact, function, deep, typo }

typedef _Row = ({
  String id,
  String query,
  List<String> expected,
  _Kind kind,
  bool desktop,
  bool pending,
  List<SettingsSearchItem>? items,
});

_Row _r(
  String id,
  String query,
  _Kind kind,
  List<String> expected, {
  bool desktop = false,
  bool pending = false,
  List<SettingsSearchItem>? items,
}) => (
  id: id,
  query: query,
  expected: expected,
  kind: kind,
  desktop: desktop,
  pending: pending,
  items: items,
);

const _a = _Kind.exact;
const _f = _Kind.function;
const _d = _Kind.deep;
const _t = _Kind.typo;

final _rows = <_Row>[
  _r('1', 'replaygain', _a, ['ReplayGain Mode']),
  _r('2', 'songs too quiet', _f, ['ReplayGain Mode', 'Loudness']),
  _r('3', 'volume jumps between songs', _f, ['ReplayGain Mode']),
  _r('4', 'make it louder', _f, ['Loudness']),
  _r('5', 'untagged', _a, ['Untagged songs']),
  _r('6', 'no gap between songs', _f, ['Enable Gapless Playback']),
  _r('7', 'fade songs into each other', _f, ['Enable Cross-Fade']),
  _r('8', 'crossfade length', _d, ['Cross-fade duration', 'Enable Cross-Fade']),
  _r(
    '9',
    'stop using mobile data',
    _f,
    [
      'Background Sync Only on Unmetered Networks',
      'Max Bitrate',
      'Wi-Fi Only Downloads',
    ],
    items: [SettingsSearchItem.syncMobileData],
  ),
  _r(
    '10',
    'save data',
    _f,
    ['Max Bitrate'],
    items: [SettingsSearchItem.cellularBitrate],
  ),
  _r(
    '11',
    'better sound quality',
    _f,
    ['Max Bitrate', 'Preferred Format'],
    items: [SettingsSearchItem.wifiBitrate, SettingsSearchItem.wifiFormat],
  ),
  _r('12', 'flac', _a, ['Preferred Format', 'Transcode Format']),
  _r('13', 'download quality', _a, ['Download Quality']),
  // The rows' real titles: "Download on Wi-Fi Only" and "Auto-Download Liked".
  _r('14', 'download on wifi only', _f, ['Download on Wi-Fi Only']),
  _r('15', 'where are my downloads saved', _f, [
    'Custom Folder',
    'Choose Folder',
  ]),
  _r('16', 'auto download liked songs', _f, ['Auto-Download Liked']),
  _r('17', 'free up space', _f, [
    'Clear Streaming Cache',
    'Clear Downloads',
    'Cache Budget',
  ]),
  _r('18', 'cache size', _a, ['Cache Budget']),
  _r('19', 'album art takes too much space', _f, [
    'Maximum Images',
    'Clear Cover Art Cache',
  ]),
  _r('20', 'speed up playback', _f, ['Playback Speed']),
  _r('21a', 'chipmunk', _f, ['Pitch']),
  _r('21b', 'pitch', _f, ['Pitch']),
  _r('22', 'equalizer', _a, ['Equalizer']),
  _r('23', 'more bass', _f, ['Equalizer']),
  _r('24', 'hd 600', _d, ['Sennheiser HD 600 (oratory1990)']),
  // "Find in AutoEQ" is an option of the Preset row; the AutoEQ integration
  // entry arrives with P5c.
  _r(
    '25',
    'autoeq',
    _d,
    ['AutoEQ', 'Find in AutoEQ'],
    items: [SettingsSearchItem.eqPreset],
  ),
  _r('26', 'headphone correction', _f, ['Equalizer', 'AutoEQ']),
  _r('27', 'distortion clipping', _f, ['Automatic Headroom']),
  _r('28', 'listenbrainz', _d, ['ListenBrainz']),
  _r('29', 'scrobble', _a, ['Enable Scrobbling']),
  _r('30', 'lyrics provider', _f, ['LRCLIB']),
  _r('31', 'stop sending data online', _f, ['Use online services']),
  _r('32', 'dark mode', _f, ['Theme Mode']),
  _r('33', 'pure black', _f, ['Use OLED when dark']),
  _r('34', 'colors from album cover', _f, ['Dynamic Album Color']),
  _r('35', 'rounded corners', _f, ['Corner Style']),
  // The row's own title is "Library & Carousel Art" (appearanceCoverArtShapeSubLabel).
  _r(
    '36',
    'square album art',
    _f,
    ['Cover Art Shape'],
    items: [SettingsSearchItem.coverArtShape],
  ),
  // The doc's "bigger text / compact" is two phrasings of one row; the plan
  // splits only #21 and #54, so the first one is the query.
  _r('37', 'bigger text', _f, ['Density']),
  _r('38', 'change language', _a, ['Language']),
  _r('39', 'hide home sections', _d, ['Home Sections']),
  _r('40', 'hide playlists tab', _f, ['Page Visibility']),
  _r('41', 'vibration', _f, ['Haptics']),
  // #42 and #51: the doc's "Likes and Alerts" / "Report bug / Save logs" are
  // the rows' real titles "Likes & Alerts" / "Report a Bug" / "Save Recent Logs".
  _r('42', 'stop vibrating on like', _d, ['Likes & Alerts']),
  // "Keep on Top" is the survey label; the row's own title is "Keep Mini
  // Player on Top" (desktopMiniPlayerKeepOnTop), so both count.
  _r('43', 'always on top', _a, [
    'Keep on Top',
    'Keep Mini Player on Top',
  ], desktop: true),
  _r('44', 'keyboard shortcut next track', _d, ['Next Track'], desktop: true),
  _r('45', 'sync library', _a, ['Sync Library Now']),
  _r('46', 'how often does it sync', _f, ['Auto-Sync Interval']),
  _r('47', 'library is broken missing songs', _f, ['Repair Library']),
  _r('48', 'server address', _a, ['Addresses']),
  _r('49', 'log out', _f, ['Sign Out']),
  _r('50', 'cast to tv settings', _f, ['Cast Devices']),
  _r('51', 'report a bug', _a, ['Report a Bug', 'Save Recent Logs']),
  _r('52', 'version', _a, ['Version']),
  _r('53', 'data usage', _a, ['Data usage']),
  _r('54a', 'equaliser', _t, ['Equalizer']),
  _r('54b', 'equalizr', _t, ['Equalizer']),
  _r('55', 'crosfade', _t, ['Enable Cross-Fade']),
];

/// The Settings screen's listed categories (settings_screen.dart), then every
/// row of the production [settingsSearchEntries], then the fixture preset the
/// plan names for row 24 (saved presets are not indexed today).
List<SettingsSearchEntry> _entries({
  required bool desktop,
  bool customFolder = true,
  List<EqPreset> savedPresets = const [],
}) {
  final pages = <SettingsPage, String>{
    SettingsPage.server: _l10n.settingsServerTitle,
    SettingsPage.integrations: _l10n.integrationsTitle,
    SettingsPage.playback: _l10n.settingsPlaybackTitle,
    SettingsPage.equalizer: _l10n.eqTitle,
    SettingsPage.sync: _l10n.settingsSyncTitle,
    SettingsPage.downloads: _l10n.downloadsTitle,
    SettingsPage.cache: _l10n.settingsCacheTitle,
    SettingsPage.unavailableItems: _l10n.unavailableReviewTitle,
    SettingsPage.appearance: _l10n.settingsAppearanceTitle,
    SettingsPage.interface: _l10n.settingsInterfaceTitle,
    if (desktop)
      SettingsPage.desktop: _l10n.desktopSettingsTitle
    else
      SettingsPage.haptics: _l10n.hapticsTitle,
    SettingsPage.about: _l10n.aboutTitle,
  };
  return [
    ...settingsSearchEntries(
      [
        for (final e in pages.entries)
          SettingsSearchEntry(
            title: e.value,
            icon: Icons.circle,
            page: e.key,
            keywords: settingsCategoryKeywords(e.key, _l10n),
          ),
      ],
      _l10n,
      touchDock: !desktop,
      desktop: desktop,
      customFolder: customFolder,
      savedEqPresets: savedPresets,
    ),
  ];
}

// Baselines (SS1 P2): of the 22 rows whose entry exists, 22 pass; before the
// matcher 8 of 56 passed (kind A 4/14, dev 92c27aa70). P5 adds the other 35
// rows' entries; its end must keep 0.9 and 1.0 over all 57.
const _baselineAll = 0.9;
const _baselineExact = 1.0;

void main() {
  test('every row sits on the right side of the P5 line', () {
    final titles = {
      for (final desktop in [false, true])
        desktop: {
          for (final e in _entries(desktop: desktop, savedPresets: [_hd600]))
            e.title.toLowerCase(),
        },
    };
    for (final row in _rows.where((r) => !r.pending)) {
      final exists =
          row.expected.any(
            (e) => titles[row.desktop]!.contains(e.toLowerCase()),
          ) ||
          (row.items?.any(
                (i) => _entries(desktop: row.desktop).any((e) => e.item == i),
              ) ??
              false);
      expect(
        exists,
        !_needsP5.contains(row.id),
        reason:
            '#${row.id} "${row.query}": ${exists ? 'its entry exists, drop it '
                      'from _needsP5' : 'no entry yet, add it to _needsP5'}',
      );
    }
  });

  test('built-in EQ presets are generated entries on the Preset row', () {
    final presets = _entries(desktop: false)
        .where((e) => e.item == SettingsSearchItem.eqPreset && e.opt != null);
    expect(presets.map((e) => e.opt), [
      for (final p in EqPreset.builtIns) p.id,
    ]);
    expect(presets.first.path, 'Equalizer › Preset');
  });

  test('saved EQ presets are generated entries on the Preset row', () {
    final saved = _entries(
      desktop: false,
      savedPresets: [_hd600],
    ).where((e) => e.opt == _hd600.id);
    expect(saved.map((e) => e.title), [_hd600.name]);
    expect(saved.single.item, SettingsSearchItem.eqPreset);
    expect(saved.single.path, 'Equalizer › Preset');
    expect(_entries(desktop: false).any((e) => e.opt == _hd600.id), isFalse);
    // A renamed or new saved preset must not be served from the old index.
    final renamed = _entries(
      desktop: false,
      savedPresets: [_hd600.copyWith(name: 'HD 650')],
    );
    expect(renamed.any((e) => e.title == 'HD 650'), isTrue);
    expect(renamed.any((e) => e.title == _hd600.name), isFalse);
  });

  test('iOS has no Choose Folder, Rescan or Manual Matching entries', () {
    const hidden = {
      SettingsSearchItem.chooseFolder,
      SettingsSearchItem.rescanDownloads,
      SettingsSearchItem.manualMatching,
    };
    final ios = _entries(desktop: false, customFolder: false);
    expect(ios.where((e) => hidden.contains(e.item)), isEmpty);
    // The Custom Folder row stays: it lands on the Files app tile.
    expect(ios.any((e) => e.item == SettingsSearchItem.customFolder), isTrue);
    final others = _entries(desktop: false);
    expect(others.where((e) => hidden.contains(e.item)), hasLength(3));
    for (final query in ['rescan', 'choose folder', 'manual matching']) {
      final top = searchSettings(query, ios, lexicon: _lexicon).take(3);
      expect(top.where((h) => hidden.contains(h.entry.item)), isEmpty);
    }
  });

  test('golden queries: report and ratchet', () {
    final entries = {
      false: _entries(desktop: false, savedPresets: [_hd600]),
      true: _entries(desktop: true, savedPresets: [_hd600]),
    };
    final out = StringBuffer('\nSettings search golden queries\n');
    final byKind = <_Kind?, List<bool>>{};
    final failing = <String>[];
    for (final row in _rows) {
      final top = [
        for (final hit in searchSettings(
          row.query,
          entries[row.desktop]!,
          lexicon: _lexicon,
        ).take(3))
          hit.entry.title,
      ];
      // A row with `items` compares the entry, not the title: the Wi-Fi and
      // cellular rows share their titles.
      final topItems = [
        for (final hit in searchSettings(
          row.query,
          entries[row.desktop]!,
          lexicon: _lexicon,
        ).take(3))
          hit.entry.item,
      ];
      final pass = row.items != null
          ? row.items!.any(topItems.contains)
          : row.expected.any(
              (e) => top.any((t) => t.toLowerCase() == e.toLowerCase()),
            );
      final needsP5 = _needsP5.contains(row.id);
      out.writeln(
        '${row.pending
            ? 'PEND'
            : needsP5
            ? 'P5  '
            : pass
            ? 'PASS'
            : 'FAIL'} '
        '#${row.id} [${row.kind.name}] "${row.query}" '
        'want ${row.expected} got $top',
      );
      if (row.pending || needsP5) continue;
      if (!pass) failing.add('#${row.id} "${row.query}"');
      byKind.putIfAbsent(null, () => []).add(pass);
      byKind.putIfAbsent(row.kind, () => []).add(pass);
    }
    double rate(_Kind? k) =>
        byKind[k]!.where((p) => p).length / byKind[k]!.length;
    String line(String name, _Kind? k) =>
        '$name ${byKind[k]!.where((p) => p).length}/${byKind[k]!.length} '
        '(${(rate(k) * 100).toStringAsFixed(1)}%)';
    out.writeln(
      [
        line('all', null),
        line('A', _Kind.exact),
        line('F', _Kind.function),
        line('D', _Kind.deep),
        line('T', _Kind.typo),
      ].join(' | '),
    );
    // The per-row table is the report; ratchet asserts follow.
    // ignore: avoid_print
    print(out);
    // Every enforced row must pass: the rates below only ratchet the whole.
    expect(failing, isEmpty, reason: 'enforced rows outside the top 3');
    expect(rate(null), greaterThanOrEqualTo(_baselineAll));
    expect(rate(_Kind.exact), greaterThanOrEqualTo(_baselineExact));
  });
}
