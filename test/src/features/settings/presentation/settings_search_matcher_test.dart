import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/utils/search_text.dart';

/// SS1 P2: the Settings search matcher (stop words, stems, typos, concepts,
/// cross-field tokens, ties). The golden-query table is
/// settings_search_golden_test.dart.

final _l10n = lookupAppLocalizations(const Locale('en'));
final _lexicon = SettingsSearchLexicon.of(_l10n);

SettingsSearchEntry _cat(SettingsPage page, String title, {String? keywords}) =>
    SettingsSearchEntry(
      title: title,
      icon: Icons.circle,
      page: page,
      keywords: keywords,
    );

List<SettingsSearchEntry> _phone() => settingsSearchEntries([
  _cat(SettingsPage.playback, _l10n.settingsPlaybackTitle),
  _cat(SettingsPage.appearance, _l10n.settingsAppearanceTitle),
  _cat(SettingsPage.cache, _l10n.settingsCacheTitle),
  _cat(SettingsPage.equalizer, _l10n.eqTitle),
  _cat(SettingsPage.about, _l10n.aboutTitle),
  _cat(SettingsPage.interface, _l10n.settingsInterfaceTitle),
], _l10n);

List<SettingsSearchItem?> _items(String q, List<SettingsSearchEntry> es) => [
  for (final h in searchSettings(q, es, lexicon: _lexicon)) h.entry.item,
];

SettingsSearchEntry _e(String title, {SettingsSearchItem? item, String? kw}) =>
    SettingsSearchEntry(
      title: title,
      icon: Icons.circle,
      item: item,
      keywords: kw,
    );

void main() {
  test('stop-word-only query is empty, not everything', () {
    for (final q in ['how do i', 'How do I?', 'what is the']) {
      expect(
        searchSettings(q, _phone(), lexicon: _lexicon),
        isEmpty,
        reason: q,
      );
    }
  });

  test('stop words are dropped from a longer query', () {
    final items = _items('how do i change the theme mode', _phone());
    expect(items.first, SettingsSearchItem.themeMode);
  });

  test('an exact or prefix title stays first, stop words and all', () {
    expect(
      _items('report a bug', _phone()).first,
      SettingsSearchItem.reportBug,
    );
    expect(
      _items('replaygain mode', _phone()).first,
      SettingsSearchItem.replayGain,
    );
    expect(_items('rep', _phone()).first, SettingsSearchItem.replayGain);
  });

  test('every remaining token must hit some field', () {
    // "volume" hits ReplayGain, "zebra" hits nothing.
    expect(_items('volume zebra', _phone()), isEmpty);
    // Tokens may hit different fields: title word + intent word.
    expect(_items('dark mode', _phone()).first, SettingsSearchItem.themeMode);
  });

  test('plurals and -ing forms stem to the same word', () {
    expect(_items('queues', _phone()), contains(SettingsSearchItem.queue));
    expect(
      _items('crossfading', _phone()).take(3),
      contains(SettingsSearchItem.crossfadeEnable),
    );
    expect(
      _items('haptic', _phone()),
      isNotNull,
    ); // smoke: no throw on a bare stem
  });

  test(
    'one typo (insert, delete, substitute, transpose) from 5 characters',
    () {
      expect(
        _items('bitarte', _phone()),
        contains(SettingsSearchItem.streamingQuality),
        reason: 'transposition',
      );
      expect(
        _items('equalizr', _phone()),
        isNotEmpty,
        reason: 'deletion in a category title',
      );
      final es = [_e('Equalizer'), _e('Shuffle')];
      for (final q in ['equaliser', 'equalizr', 'equalizeer', 'eqaulizer']) {
        expect(
          searchSettings(q, es).map((h) => h.entry.title),
          contains('Equalizer'),
          reason: q,
        );
      }
    },
  );

  test('no typo tolerance below 5 characters', () {
    final es = [_e('Ex Folder'), _e('Gain'), _e('Mode')];
    expect(searchSettings('eq', es), isEmpty);
    expect(searchSettings('gait', es), isEmpty);
    expect(searchSettings('mide', es), isEmpty);
    // 5 characters is where a typo starts to count.
    expect(
      searchSettings('shufle', [_e('Shuffle Mode')]).map((h) => h.entry.title),
      contains('Shuffle Mode'),
    );
  });

  test('short stems, other first letters and mid-word runs do not match', () {
    final es = [
      _e('Special Offers'),
      _e('Light Mode'),
      SettingsSearchEntry(
        title: 'Other',
        icon: Icons.circle,
        helper: 'mini player',
      ),
      _e('Ordinal Rules'),
    ];
    expect(searchSettings('speed', es), isEmpty, reason: 'speed ~ spe-');
    expect(searchSettings('right', es), isEmpty, reason: 'first letter');
    expect(searchSettings('nipla', es), isEmpty, reason: 'mid-word compound');
    expect(searchSettings('order', es), isEmpty, reason: 'order ~ ord-');
  });

  test('combining marks stay inside their word', () {
    final es = [
      SettingsSearchEntry(
        title: 'Volume',
        icon: Icons.circle,
        helper: 'संगीत की आवाज़ बदलें',
      ),
    ];
    expect(searchSettings('आवाज़', es), isNotEmpty);
    expect(searchSettings('आवाज', es), isNotEmpty);
  });

  test('diacritics fold on both sides', () {
    expect(
      searchSettings('cafe', [_e('Café Mode')]).map((h) => h.entry.title),
      ['Café Mode'],
    );
    expect(
      searchSettings('cafè mode', [_e('Cafe Mode')]).map((h) => h.entry.title),
      ['Cafe Mode'],
    );
    expect(_items('Réplay', _phone()), contains(SettingsSearchItem.replayGain));
  });

  test('concept groups reach intent words through a related word', () {
    final top3 = _items('songs too quiet', _phone()).take(3);
    expect(top3, contains(SettingsSearchItem.replayGain));
    final hit = searchSettings(
      'songs too quiet',
      _phone(),
      lexicon: _lexicon,
    ).first;
    expect(hit.entry.item, SettingsSearchItem.replayGain);
    expect(hit.why?.field, SettingsMatchField.concept);
    expect(hit.why?.text, 'volume');
    // Without the lexicon the same query has no stop words or concepts.
    expect(searchSettings('songs too quiet', _phone()), isEmpty);
  });

  test('the why-line names the field and the matched words', () {
    final hit = searchSettings('dark mode', _phone(), lexicon: _lexicon).first;
    expect(hit.entry.item, SettingsSearchItem.themeMode);
    expect(hit.why?.field, SettingsMatchField.intent);
    expect(hit.why?.text, 'dark');
    final helper = searchSettings(
      'whole list',
      _phone(),
      lexicon: _lexicon,
    ).firstWhere((h) => h.entry.item == SettingsSearchItem.albumQueue);
    expect(helper.why?.field, SettingsMatchField.helper);
    expect(helper.why?.text, contains('queues the whole list'));
    final range = helper.why!.ranges.first;
    expect(helper.why!.text.substring(range.start, range.end), 'whole');
  });

  test('the typed span keeps filler between matched words (SS1 P4b)', () {
    final quiet = searchSettings(
      'songs too quiet',
      _phone(),
      lexicon: _lexicon,
    ).first;
    expect(quiet.why?.typed, ['quiet']);
    final span = searchSettings(
      'whole and list',
      _phone(),
      lexicon: _lexicon,
    ).firstWhere((h) => h.entry.item == SettingsSearchItem.albumQueue);
    expect(span.why?.field, SettingsMatchField.helper);
    expect(span.why?.typed, ['whole', 'and', 'list']);
  });

  test('a filler-only query is told apart from a no-match one', () {
    expect(settingsQueryIsFiller('how do i', _lexicon), isTrue);
    expect(settingsQueryIsFiller('song', _lexicon), isFalse);
    expect(settingsQueryIsFiller('zzqxj', _lexicon), isFalse);
    expect(settingsQueryIsFiller('', _lexicon), isFalse);
  });

  test('shortcut keywords find the shortcuts row', () {
    final es = settingsSearchEntries(
      [_cat(SettingsPage.desktop, _l10n.desktopSettingsTitle)],
      _l10n,
      touchDock: false,
      desktop: true,
    );
    for (final q in ['quick search', 'go to library', 'shortcuts']) {
      expect(_items(q, es), contains(SettingsSearchItem.keyboardShortcuts));
    }
  });

  test('ties go to the shallower entry, then to registry order', () {
    final es = [
      _e('Same Title', item: SettingsSearchItem.albumQueue), // depth 2
      _e('Same Title', item: SettingsSearchItem.queue), // depth 1
      _e('Same Title'), // a category: depth 0
      _e('Same Title', item: SettingsSearchItem.likedQueue), // depth 2
    ];
    expect(searchSettings('same title', es).map((h) => h.entry.item), [
      null,
      SettingsSearchItem.queue,
      SettingsSearchItem.albumQueue,
      SettingsSearchItem.likedQueue,
    ]);
  });

  test('library search ranking is untouched', () {
    // The settings matcher calls searchFieldScore; it never changes it.
    expect(searchFieldScore('beyonce', 'beyonce', ['beyonce']), 0);
    expect(searchFieldScore('beyonce knowles', 'beyonce', ['beyonce']), 10);
    expect(searchFieldScore('the beyonce mix', 'beyonce', ['beyonce']), 24);
    expect(searchFieldScore('byoce', 'beyonce', ['beyonce']), isNull);
    expect(
      searchFieldScore('beyonce knowles', 'bynce', ['bynce']),
      greaterThanOrEqualTo(80),
    );
  });

  test('timing: one keystroke over the full phone index (logged only)', () {
    final es = _phone();
    final watch = Stopwatch()..start();
    const runs = 200;
    for (var i = 0; i < runs; i++) {
      searchSettings('songs too quiet', es, lexicon: _lexicon);
    }
    // ignore: avoid_print
    print(
      'settings search: ${es.length} entries, '
      '${(watch.elapsedMicroseconds / runs / 1000).toStringAsFixed(3)} ms '
      'per query',
    );
  });
}
