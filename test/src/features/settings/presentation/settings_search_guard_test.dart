import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/downloads/presentation/download_settings_screen.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_screen.dart';
import 'package:navis/src/features/integrations/presentation/integration_service_screen.dart';
import 'package:navis/src/features/integrations/presentation/integrations_settings_screen.dart';
import 'package:navis/src/features/library/presentation/unavailable_review_screen.dart';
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
import 'package:navis/src/features/settings/presentation/privacy_screen.dart';
import 'package:navis/src/features/settings/presentation/server_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/features/settings/presentation/sync_settings_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';

import '../../../../helpers/fake_eq_controller.dart';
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

/// Interactive controls that are deliberately not searchable, per page, with
/// the reason. A control is found by its semantics (a tap, toggle, increase
/// or decrease action, or a checked state) and is covered only by a
/// [SettingsSearchTarget] around it or by a line here keyed by page and
/// label: a label equal to an entry's title is not a way out (the two "Max
/// Bitrate" rows would pass for each other). The ~135 lines of P5 go away as
/// the rows are migrated; a line the page no longer needs fails the guard.
final _unindexed = <String, Map<String, String>>{
  'server': {
    'Sign Out': 'unmigrated control, becomes an entry in SS1 P5a',
    'Technical Details': 'unmigrated control, becomes an entry in SS1 P5a',
  },
  'integrations': {
    'Artwork': 'unmigrated control, becomes an entry in SS1 P5c',
    'AutoEQ': 'unmigrated control, becomes an entry in SS1 P5c',
    'Deezer': 'unmigrated control, becomes an entry in SS1 P5c',
    'Instant Mix': 'unmigrated control, becomes an entry in SS1 P5c',
    'Internet Radio': 'unmigrated control, becomes an entry in SS1 P5c',
    'LRCLIB': 'unmigrated control, becomes an entry in SS1 P5c',
    'Last.fm': 'unmigrated control, becomes an entry in SS1 P5c',
    'ListenBrainz': 'unmigrated control, becomes an entry in SS1 P5c',
    'Updates': 'unmigrated control, becomes an entry in SS1 P5c',
    'Use Artwork': 'unmigrated control, becomes an entry in SS1 P5c',
    'Use AutoEQ': 'unmigrated control, becomes an entry in SS1 P5c',
    'Use Deezer': 'unmigrated control, becomes an entry in SS1 P5c',
    'Use Internet Radio': 'unmigrated control, becomes an entry in SS1 P5c',
    'Use LRCLIB': 'unmigrated control, becomes an entry in SS1 P5c',
    'Use Last.fm • Needs a verified Last.fm API key.':
        'unmigrated control, becomes an entry in SS1 P5c',
    'Use ListenBrainz • Needs a verified ListenBrainz token.':
        'unmigrated control, becomes an entry in SS1 P5c',
    'Use Updates': 'unmigrated control, becomes an entry in SS1 P5c',
  },
  'cache': {
    '2.0 GB': 'unmigrated control, becomes an entry in SS1 P5a',
    '5,000 images': 'unmigrated control, becomes an entry in SS1 P5a',
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5a',
    'Clear': 'unmigrated control, becomes an entry in SS1 P5a',
    'Clear Cover Art Cache': 'action or option under an indexed cache section',
    'Clear Streaming Cache': 'action or option under an indexed cache section',
    'Delete': 'unmigrated control, becomes an entry in SS1 P5a',
    'Delete All Presets': 'action or option under an indexed cache section',
    'No Limit': 'action or option under an indexed cache section',
    'Reset': 'unmigrated control, becomes an entry in SS1 P5a',
    'Reset Caches & Rebuild Library':
        'action or option under an indexed cache section',
  },
  'downloads': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5b',
    'Advanced': 'unmigrated control, becomes an entry in SS1 P5b',
    'Auto-Download Liked': 'unmigrated control, becomes an entry in SS1 P5b',
    'Download Quality': 'unmigrated control, becomes an entry in SS1 P5b',
    'Open': 'unmigrated control, becomes an entry in SS1 P5b',
    'Remove All': 'unmigrated control, becomes an entry in SS1 P5b',
    'Transcode Format': 'unmigrated control, becomes an entry in SS1 P5b',
  },
  'sync': {
    'Auto-Sync Interval':
        'sync status or detail, reached through the Sync category',
    'Repair Library':
        'sync status or detail, reached through the Sync category',
    'Sync Library Now': 'unmigrated control, becomes an entry in SS1 P5a',
    'Sync details': 'unmigrated control, becomes an entry in SS1 P5a',
  },
  'playback': {
    '0.6×': 'unmigrated control, becomes an entry in SS1 P5a',
    '0.8×': 'unmigrated control, becomes an entry in SS1 P5a',
    '1.00×': 'unmigrated control, becomes an entry in SS1 P5a',
    '1.2×': 'unmigrated control, becomes an entry in SS1 P5a',
    '1.4×': 'unmigrated control, becomes an entry in SS1 P5a',
    '1×': 'unmigrated control, becomes an entry in SS1 P5a',
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5a',
    'Automatic (-8 dB)': 'ReplayGain option, folded into the ReplayGain entry',
    'Enable Gapless Playback': 'row under the indexed Transitions section',
    'Experimental': 'unmigrated control, becomes an entry in SS1 P5a',
    'Loudness': 'value row under an indexed Playback section',
    'Max Bitrate': 'value row under an indexed Playback section',
    'Playback Speed': 'unmigrated control, becomes an entry in SS1 P5a',
    'Preferred Format': 'value row under an indexed Playback section',
    'Preset actions': 'unmigrated control, becomes an entry in SS1 P5a',
    'Preset: Normal': 'unmigrated control, becomes an entry in SS1 P5a',
    'Reset Defaults': 'unmigrated control, becomes an entry in SS1 P5a',
    'Reset Speed & Pitch': 'unmigrated control, becomes an entry in SS1 P5a',
    'Scrobbling':
        'link row to the Scrobbling entry, which now lives in Integrations',
    'When the queue ends': 'value row under an indexed Playback section',
  },
  'appearance': {
    'Colors':
        'link row to an Appearance page, found through the Appearance category',
    'Layout':
        'link row to an Appearance page, found through the Appearance category',
    'Shape':
        'link row to an Appearance page, found through the Appearance category',
  },
  'appearance-desktop': {
    'Colors':
        'link row to an Appearance page, found through the Appearance category',
    'Layout':
        'link row to an Appearance page, found through the Appearance category',
    'Shape':
        'link row to an Appearance page, found through the Appearance category',
  },
  'interface': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5c',
    'Auto-Advance Recommendations':
        'Home & Library option listed under the indexed Pages section',
    'Show and Order Sections':
        'unmigrated control, becomes an entry in SS1 P5c',
  },
  'haptics': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5c',
    'Notifications': 'heading above the indexed haptics switches',
  },
  'about': {
    'Contact Support': 'unmigrated control, becomes an entry in SS1 P5d',
    'Last 7 Days by Feature': 'unmigrated control, becomes an entry in SS1 P5d',
    'Navis': 'unmigrated control, becomes an entry in SS1 P5d',
    'Reset Usage Stats': 'unmigrated control, becomes an entry in SS1 P5d',
    'Source Code': 'unmigrated control, becomes an entry in SS1 P5d',
    'Website': 'unmigrated control, becomes an entry in SS1 P5d',
  },
  'privacy': {
    'Accounts and Credentials':
        'unmigrated control, becomes an entry in SS1 P5d',
    'Diagnostics': 'unmigrated control, becomes an entry in SS1 P5d',
    'Downloads and Cache': 'unmigrated control, becomes an entry in SS1 P5d',
    'External Scrobbling': 'unmigrated control, becomes an entry in SS1 P5d',
    'Full Privacy Policy': 'unmigrated control, becomes an entry in SS1 P5d',
    'Online Services': 'unmigrated control, becomes an entry in SS1 P5d',
    'Open Integrations': 'unmigrated control, becomes an entry in SS1 P5d',
  },
  'desktop': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5d',
    'Collapse Sidebar': 'option or heading under an indexed Desktop row',
    'Navigation Style': 'option or heading under an indexed Desktop row',
    'Panel Style': 'option or heading under an indexed Desktop row',
  },
  'shortcuts': {
    'Alt+Arrow Left': 'unmigrated control, becomes an entry in SS1 P5d',
    'Alt+Arrow Right': 'unmigrated control, becomes an entry in SS1 P5d',
    'Ctrl+,': 'unmigrated control, becomes an entry in SS1 P5d',
    'Ctrl+.': 'unmigrated control, becomes an entry in SS1 P5d',
    'Ctrl+0': 'unmigrated control, becomes an entry in SS1 P5d',
    'Ctrl+1': 'unmigrated control, becomes an entry in SS1 P5d',
    'Ctrl+2': 'unmigrated control, becomes an entry in SS1 P5d',
    'Ctrl+3': 'unmigrated control, becomes an entry in SS1 P5d',
    'Ctrl+4': 'unmigrated control, becomes an entry in SS1 P5d',
    'Ctrl+F': 'unmigrated control, becomes an entry in SS1 P5d',
    'Ctrl+J': 'unmigrated control, becomes an entry in SS1 P5d',
    'Ctrl+K': 'unmigrated control, becomes an entry in SS1 P5d',
    'Ctrl+R': 'unmigrated control, becomes an entry in SS1 P5d',
    'Ctrl+Shift+R': 'unmigrated control, becomes an entry in SS1 P5d',
    'Decrease Playback Speed':
        'unmigrated control, becomes an entry in SS1 P5d',
    'Focus Search': 'unmigrated control, becomes an entry in SS1 P5d',
    'Force Full Rescan': 'unmigrated control, becomes an entry in SS1 P5d',
    'Go Back': 'unmigrated control, becomes an entry in SS1 P5d',
    'Go Forward': 'unmigrated control, becomes an entry in SS1 P5d',
    'Go to Home': 'unmigrated control, becomes an entry in SS1 P5d',
    'Go to Library': 'unmigrated control, becomes an entry in SS1 P5d',
    'Go to Search': 'unmigrated control, becomes an entry in SS1 P5d',
    'Go to Settings': 'unmigrated control, becomes an entry in SS1 P5d',
    'Increase Playback Speed':
        'unmigrated control, becomes an entry in SS1 P5d',
    'Quick Search': 'unmigrated control, becomes an entry in SS1 P5d',
    'Refresh Library': 'unmigrated control, becomes an entry in SS1 P5d',
    'Reset Playback Speed': 'unmigrated control, becomes an entry in SS1 P5d',
    'Reset to Defaults': 'unmigrated control, becomes an entry in SS1 P5d',
    'Toggle Queue': 'unmigrated control, becomes an entry in SS1 P5d',
  },
  'colors': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5b',
    'Album Art Shade': 'colour option reached through the Appearance category or Theme Mode keywords (G2 follow-up if it needs its own entry)',
    'Amber': 'unmigrated control, becomes an entry in SS1 P5b',
    'Auto': 'Theme Mode choices; the test font (Ahem) is too wide for the segments, so the radio fallback shows them',
    'Blue': 'unmigrated control, becomes an entry in SS1 P5b',
    'Blue Grey': 'unmigrated control, becomes an entry in SS1 P5b',
    'Brown': 'unmigrated control, becomes an entry in SS1 P5b',
    'Cinema, starter Look': 'unmigrated control, becomes an entry in SS1 P5b',
    'Color Style': 'unmigrated control, becomes an entry in SS1 P5b',
    'Custom': 'ReplayGain option, folded into the ReplayGain entry',
    'Cyan': 'unmigrated control, becomes an entry in SS1 P5b',
    'Dark': 'Theme Mode choices; the test font (Ahem) is too wide for the segments, so the radio fallback shows them',
    'Deep Orange': 'unmigrated control, becomes an entry in SS1 P5b',
    'Deep Purple': 'unmigrated control, becomes an entry in SS1 P5b',
    'Default': 'unmigrated control, becomes an entry in SS1 P5b',
    'Dynamic Album Color': 'colour option reached through the Appearance category or Theme Mode keywords (G2 follow-up if it needs its own entry)',
    'Evening, starter Look': 'unmigrated control, becomes an entry in SS1 P5b',
    'Fine-Tune Colors': 'colour option reached through the Appearance category or Theme Mode keywords (G2 follow-up if it needs its own entry)',
    'Green': 'unmigrated control, becomes an entry in SS1 P5b',
    'Grey': 'unmigrated control, becomes an entry in SS1 P5b',
    'Indigo': 'unmigrated control, becomes an entry in SS1 P5b',
    'Light': 'Theme Mode choices; the test font (Ahem) is too wide for the segments, so the radio fallback shows them',
    'Light Blue': 'unmigrated control, becomes an entry in SS1 P5b',
    'Light Green': 'unmigrated control, becomes an entry in SS1 P5b',
    'Lime': 'unmigrated control, becomes an entry in SS1 P5b',
    'Looks': 'unmigrated control, becomes an entry in SS1 P5b',
    'Navis, starter Look': 'unmigrated control, becomes an entry in SS1 P5b',
    'Night Schedule': 'colour option reached through the Appearance category or Theme Mode keywords (G2 follow-up if it needs its own entry)',
    'OLED': 'Theme Mode choices; the test font (Ahem) is too wide for the segments, so the radio fallback shows them',
    'Orange': 'unmigrated control, becomes an entry in SS1 P5b',
    'Paper, starter Look': 'unmigrated control, becomes an entry in SS1 P5b',
    'Pink': 'unmigrated control, becomes an entry in SS1 P5b',
    'Purple': 'unmigrated control, becomes an entry in SS1 P5b',
    'Red': 'unmigrated control, becomes an entry in SS1 P5b',
    'Save Current as New Look':
        'unmigrated control, becomes an entry in SS1 P5b',
    'Teal': 'unmigrated control, becomes an entry in SS1 P5b',
    'Theme Mode': 'unmigrated control, becomes an entry in SS1 P5b',
    'Yellow': 'unmigrated control, becomes an entry in SS1 P5b',
  },
  'layout': {
    'Art-Tinted': 'unmigrated control, becomes an entry in SS1 P5b',
    'Artwork': 'unmigrated control, becomes an entry in SS1 P5b',
    'Auto': 'Theme Mode choices; the test font (Ahem) is too wide for the segments, so the radio fallback shows them',
    'Comfortable': 'unmigrated control, becomes an entry in SS1 P5b',
    'Compact': 'unmigrated control, becomes an entry in SS1 P5b',
    'Density': 'unmigrated control, becomes an entry in SS1 P5b',
    'Grid': 'unmigrated control, becomes an entry in SS1 P5b',
    'Large': 'unmigrated control, becomes an entry in SS1 P5b',
    'List': 'unmigrated control, becomes an entry in SS1 P5b',
    'Medium': 'unmigrated control, becomes an entry in SS1 P5b',
    'Mini Player': 'unmigrated control, becomes an entry in SS1 P5b',
    'Now Playing': 'unmigrated control, becomes an entry in SS1 P5b',
    'Plain': 'unmigrated control, becomes an entry in SS1 P5b',
    'Small': 'unmigrated control, becomes an entry in SS1 P5b',
  },
  'layout-desktop': {
    'Art-Tinted': 'unmigrated control, becomes an entry in SS1 P5b',
    'Artwork': 'unmigrated control, becomes an entry in SS1 P5b',
    'Auto': 'Theme Mode choices; the test font (Ahem) is too wide for the segments, so the radio fallback shows them',
    'Comfortable': 'unmigrated control, becomes an entry in SS1 P5b',
    'Compact': 'unmigrated control, becomes an entry in SS1 P5b',
    'Density': 'unmigrated control, becomes an entry in SS1 P5b',
    'Grid': 'unmigrated control, becomes an entry in SS1 P5b',
    'Large': 'unmigrated control, becomes an entry in SS1 P5b',
    'List': 'unmigrated control, becomes an entry in SS1 P5b',
    'Medium': 'unmigrated control, becomes an entry in SS1 P5b',
    'Mini Player': 'unmigrated control, becomes an entry in SS1 P5b',
    'Now Playing': 'unmigrated control, becomes an entry in SS1 P5b',
    'Plain': 'unmigrated control, becomes an entry in SS1 P5b',
    'Small': 'unmigrated control, becomes an entry in SS1 P5b',
  },
  'shape': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5b',
    'Artist Card Art': 'unmigrated control, becomes an entry in SS1 P5b',
    'Circle': 'unmigrated control, becomes an entry in SS1 P5b',
    'Corner Style': 'unmigrated control, becomes an entry in SS1 P5b',
    'Cover Shape': 'unmigrated control, becomes an entry in SS1 P5b',
    'Flat Surfaces': 'unmigrated control, becomes an entry in SS1 P5b',
    'Library & Carousel Art': 'unmigrated control, becomes an entry in SS1 P5b',
    'Pill': 'unmigrated control, becomes an entry in SS1 P5b',
    'Rounded': 'unmigrated control, becomes an entry in SS1 P5b',
    'Soft': 'unmigrated control, becomes an entry in SS1 P5b',
    'Square': 'unmigrated control, becomes an entry in SS1 P5b',
  },
  'integrations-deezer': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5c',
    'Artist Photos': 'unmigrated control, becomes an entry in SS1 P5c',
    'Deezer': 'unmigrated control, becomes an entry in SS1 P5c',
    'Fans Also Like': 'unmigrated control, becomes an entry in SS1 P5c',
    'Missing Albums': 'unmigrated control, becomes an entry in SS1 P5c',
    'New Releases':
        'Home & Library option listed under the indexed Pages section',
    'Personal Radio through Deezer':
        'unmigrated control, becomes an entry in SS1 P5c',
    'Rank search results by popularity':
        'unmigrated control, becomes an entry in SS1 P5c',
    'Same Vibes through Deezer':
        'unmigrated control, becomes an entry in SS1 P5c',
    'Top Songs': 'unmigrated control, becomes an entry in SS1 P5c',
    'Trending': 'unmigrated control, becomes an entry in SS1 P5c',
  },
  'integrations-last-fm': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5c',
    'API Key': 'unmigrated control, becomes an entry in SS1 P5c',
    'Get API Key': 'unmigrated control, becomes an entry in SS1 P5c',
    'Instant Radio': 'unmigrated control, becomes an entry in SS1 P5c',
    'Same Vibes through Last.fm':
        'unmigrated control, becomes an entry in SS1 P5c',
    'Save': 'unmigrated control, becomes an entry in SS1 P5c',
    'Show': 'unmigrated control, becomes an entry in SS1 P5c',
    'Top Songs': 'unmigrated control, becomes an entry in SS1 P5c',
    'Use Last.fm • Needs a verified Last.fm API key.':
        'unmigrated control, becomes an entry in SS1 P5c',
  },
  'integrations-listenbrainz': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5c',
    'Get Token': 'unmigrated control, becomes an entry in SS1 P5c',
    'Likes': 'unmigrated control, becomes an entry in SS1 P5c',
    'Scrobbling':
        'link row to the Scrobbling entry, which now lives in Integrations',
    'Show': 'unmigrated control, becomes an entry in SS1 P5c',
    'Use ListenBrainz • Needs a verified ListenBrainz token.':
        'unmigrated control, becomes an entry in SS1 P5c',
    'User Token': 'unmigrated control, becomes an entry in SS1 P5c',
    'Validate and Save': 'unmigrated control, becomes an entry in SS1 P5c',
    'Weekly Playlists': 'unmigrated control, becomes an entry in SS1 P5c',
  },
  'integrations-lrclib': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5c',
    'LRCLIB': 'unmigrated control, becomes an entry in SS1 P5c',
    'Synced Lyrics': 'unmigrated control, becomes an entry in SS1 P5c',
  },
  'integrations-radio': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5c',
    'Internet Radio': 'unmigrated control, becomes an entry in SS1 P5c',
    'Now Playing': 'unmigrated control, becomes an entry in SS1 P5c',
  },
  'integrations-linked-artwork': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5c',
    'Artwork': 'unmigrated control, becomes an entry in SS1 P5c',
    'Linked Images': 'unmigrated control, becomes an entry in SS1 P5c',
  },
  'integrations-updates': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5c',
    'Check Automatically': 'unmigrated control, becomes an entry in SS1 P5c',
    'Source': 'unmigrated control, becomes an entry in SS1 P5c',
    'Use Updates': 'unmigrated control, becomes an entry in SS1 P5c',
  },
  'equalizer': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5b',
    'Automatic Headroom': 'unmigrated control, becomes an entry in SS1 P5b',
    'Configured frequency response':
        'unmigrated control, becomes an entry in SS1 P5b',
    'Edit Preset': 'unmigrated control, becomes an entry in SS1 P5b',
    'Reset to Flat': 'unmigrated control, becomes an entry in SS1 P5b',
  },
  'integrations-autoeq': {
    '<unlabelled>': 'unmigrated control, becomes an entry in SS1 P5c',
    'AutoEQ': 'unmigrated control, becomes an entry in SS1 P5c',
    'Headphone Profiles': 'unmigrated control, becomes an entry in SS1 P5c',
  },
};

/// The text a row title widget shows, or null for a non-text title.
String? _textOf(Widget? w) =>
    w is Text ? (w.data ?? w.textSpan?.toPlainText()) : null;

/// Every title or heading text shown below [root].
Set<String> _shownTexts(Element root) {
  final texts = <String>{};
  void visit(Element e) {
    final w = e.widget;
    final text = _textOf(w);
    if (text != null) texts.add(text);
    if (w is RichText) texts.add(w.text.toPlainText());
    e.visitChildren(visit);
  }

  visit(root);
  return texts;
}

/// The text a target of [item] may show: its own title, the section heading
/// it wraps, or (Haptics master) its on/off state.
Set<String> _acceptableTitles(SettingsSearchItem item) {
  final strings = item.strings(_l10n);
  return {
    strings.title,
    ?strings.section,
    if (item == SettingsSearchItem.hapticsMaster) ...[
      _l10n.hapticsMasterOn,
      _l10n.hapticsMasterOff,
    ],
  };
}

final _l10n = lookupAppLocalizations(const Locale('en'));

/// A signed-in server, so the Server page shows its settings.
class _SignedInConfig extends ServerConfigNotifier {
  @override
  Future<ServerConfigModel?> build() async => const ServerConfigModel(
    name: 'example.com',
    url: 'https://example.com',
    username: 'alice',
    password: 'secret',
    apiVersion: '1.16.1',
  );
}

/// A page the guard mounts: its [name] (the allowlist key), whether it needs
/// the desktop runtime, the [location] of its rows, and how to mount it.
typedef _PageCase = ({
  String name,
  bool desktop,
  String location,
  Future<void> Function(
    WidgetTester tester,
    NavisDatabase database,
    SettingsSearchItem? focus,
  )
  mount,
});

/// Mounts [page] under the app providers at [desktop]'s viewport. The page is
/// tall enough to build every row of the lazy list.
Future<void> Function(WidgetTester, NavisDatabase, SettingsSearchItem?) _plain(
  bool desktop,
  Widget Function(SettingsSearchItem?) page, [
  List<Override> extra = const <Override>[],
]) => (tester, database, focus) async {
  setAdaptiveTestViewport(
    tester,
    desktop ? const Size(1280, 6000) : const Size(390, 6000),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [..._overrides(database), ...extra],
      child: MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: page(focus),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
};

_PageCase _case(
  String name,
  String location,
  Widget Function(SettingsSearchItem?) page, {
  bool desktop = false,
  List<Override> extra = const <Override>[],
}) => (
  name: name,
  desktop: desktop,
  location: location,
  mount: _plain(desktop, page, extra),
);

/// Every Settings page, from exhaustive switches: a new [SettingsPage],
/// [AppearancePage] or [IntegrationsPage] value does not compile here until
/// the guard knows how to mount it.
List<_PageCase> _settingsCases(SettingsPage page) => switch (page) {
  SettingsPage.server => [
    _case(
      page.name,
      page.location,
      (f) => ServerSettingsScreen(focus: f),
      extra: [serverConfigProvider.overrideWith(_SignedInConfig.new)],
    ),
  ],
  SettingsPage.integrations => [
    _case(
      page.name,
      page.location,
      (f) => IntegrationsSettingsScreen(focus: f),
    ),
  ],
  SettingsPage.cache => [
    _case(page.name, page.location, (f) => CacheSettingsScreen(focus: f)),
  ],
  SettingsPage.downloads => [
    _case(page.name, page.location, (f) => DownloadSettingsScreen(focus: f)),
  ],
  SettingsPage.sync => [
    _case(page.name, page.location, (f) => SyncSettingsScreen(focus: f)),
  ],
  SettingsPage.playback => [
    _case(
      page.name,
      page.location,
      (f) => PlaybackSettingsScreen(focus: f),
      extra: [castingEnabledProvider.overrideWithValue(true)],
    ),
  ],
  SettingsPage.equalizer => [
    _case(
      page.name,
      page.location,
      (f) => EqualizerScreen(focus: f),
      extra: [
        audioHandlerProvider.overrideWithValue(null),
        eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
        equalizerProvider.overrideWith(FakeEqController.new),
      ],
    ),
  ],
  SettingsPage.appearance => [
    _case(page.name, page.location, (f) => AppearanceSettingsScreen(focus: f)),
    _case(
      '${page.name}-desktop',
      page.location,
      (f) => AppearanceSettingsScreen(focus: f),
      desktop: true,
    ),
  ],
  SettingsPage.interface => [
    _case(page.name, page.location, (f) => InterfaceSettingsScreen(focus: f)),
  ],
  SettingsPage.haptics => [
    _case(page.name, page.location, (f) => HapticsSettingsScreen(focus: f)),
  ],
  SettingsPage.about => [
    _case(page.name, page.location, (f) => AboutScreen(focus: f)),
    _case('privacy', AppRoutes.settings, (f) => PrivacyScreen(focus: f)),
  ],
  SettingsPage.desktop => [
    _case(
      page.name,
      page.location,
      (f) => DesktopSettingsScreen(focus: f),
      desktop: true,
    ),
  ],
  SettingsPage.shortcuts => [
    _case(
      page.name,
      page.location,
      (f) => DesktopShortcutsSettingsScreen(focus: f),
      desktop: true,
    ),
  ],
  SettingsPage.unavailableItems => [
    _case(page.name, page.location, (f) => UnavailableReviewScreen(focus: f)),
  ],
};

List<_PageCase> _appearanceCases(AppearancePage page) => switch (page) {
  AppearancePage.colors || AppearancePage.layout || AppearancePage.shape => [
    _case(
      page.name,
      page.location,
      (f) => AppearanceSettingsScreen(page: page, focus: f),
    ),
    if (page == AppearancePage.layout)
      _case(
        '${page.name}-desktop',
        page.location,
        (f) => AppearanceSettingsScreen(page: page, focus: f),
        desktop: true,
      ),
  ],
};

List<_PageCase> _integrationsCases(IntegrationsPage page) => switch (page) {
  IntegrationsPage.deezer ||
  IntegrationsPage.lastFm ||
  IntegrationsPage.listenBrainz ||
  IntegrationsPage.lrclib ||
  IntegrationsPage.radio ||
  IntegrationsPage.linkedArtwork ||
  IntegrationsPage.updates ||
  IntegrationsPage.autoEq => [
    _case(
      'integrations-${page.segment}',
      page.location,
      (f) => IntegrationServiceScreen(page: page, focus: f),
    ),
  ],
};

final _cases = <_PageCase>[
  for (final page in SettingsPage.values) ..._settingsCases(page),
  for (final page in AppearancePage.values) ..._appearanceCases(page),
  for (final page in IntegrationsPage.values) ..._integrationsCases(page),
];

/// The label of a control: its first semantics line.
String _labelOf(SemanticsData data) {
  final text = data.label.isNotEmpty
      ? data.label
      : data.value.isNotEmpty
      ? data.value
      : data.tooltip;
  final line = text.split('\n').first.trim();
  return line.isEmpty ? '<unlabelled>' : line;
}

/// The labels of the interactive controls below the app bar that sit outside
/// every [SettingsSearchTarget], one entry per control (duplicates kept).
List<String> uncoveredControls(WidgetTester tester) {
  final targets = [
    for (final e
        in find.byType(SettingsSearchTarget, skipOffstage: false).evaluate())
      tester.getRect(find.byElementPredicate((x) => x == e)),
  ];
  final appBars = find.byType(AppBar).evaluate().isEmpty
      ? const <Rect>[]
      : [tester.getRect(find.byType(AppBar).first)];
  final dpr = tester.view.devicePixelRatio;
  final found = <String>[];
  void visit(SemanticsNode node, Matrix4 parent) {
    final toRoot = parent.multiplied(node.transform ?? Matrix4.identity());
    final data = node.getSemanticsData();
    final interactive =
        data.hasAction(SemanticsAction.tap) ||
        data.hasAction(SemanticsAction.increase) ||
        data.hasAction(SemanticsAction.decrease) ||
        data.hasFlag(SemanticsFlag.hasCheckedState) ||
        data.hasFlag(SemanticsFlag.hasToggledState);
    final raw = MatrixUtils.transformRect(toRoot, node.rect);
    // Semantics are in physical pixels; widget rects are logical.
    final rect = Rect.fromLTRB(
      raw.left / dpr,
      raw.top / dpr,
      raw.right / dpr,
      raw.bottom / dpr,
    );
    final hidden =
        data.hasFlag(SemanticsFlag.isHidden) ||
        node.isInvisible ||
        rect.isEmpty;
    if (interactive &&
        !hidden &&
        !appBars.any((b) => b.overlaps(rect) && b.contains(rect.center)) &&
        !targets.any((t) => t.contains(rect.center))) {
      found.add(_labelOf(data));
    }
    node.visitChildren((child) {
      visit(child, toRoot);
      return true;
    });
  }

  final root = tester.binding.pipelineOwner.semanticsOwner?.rootSemanticsNode;
  if (root != null) visit(root, Matrix4.identity());
  return found;
}

/// Guard for the Settings search index. Every page is mounted; every
/// interactive control on it (found by its semantics, so a new row widget is
/// caught without a type list) must sit under a [SettingsSearchTarget] or be
/// allowlisted by page and label, with a reason.
void main() {
  final database = createTestDatabase();
  tearDownAll(database.close);
  final dump = <String, List<String>>{};
  tearDownAll(() {
    final path = Platform.environment['GUARD_DUMP'];
    if (path != null) File(path).writeAsStringSync(jsonEncode(dump));
  });

  for (final page in _cases) {
    final items = SettingsSearchItem.values.where(
      (i) =>
          i.location == page.location &&
          i.availability.isAvailable(
            touchDock: !page.desktop,
            desktop: page.desktop,
          ),
    );
    testWidgets('${page.name}: items mount and controls are covered', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = page.desktop
          ? TargetPlatform.linux
          : TargetPlatform.android;
      final semantics = tester.ensureSemantics();
      try {
        await page.mount(tester, database, items.firstOrNull);
        // A gated row is built only while its gate is on: it has no target to
        // find here, and its landing falls back to the gate (registry test).
        // Cast device options live on a routed page this guard does not mount;
        // a result lands on their parent, the Cast Devices row.
        for (final item in items.where(
          (i) => i.gate == null && i.parent != SettingsSearchItem.castDevices,
        )) {
          final targets = find.byWidgetPredicate(
            (w) => w is SettingsSearchTarget && w.item == item,
            skipOffstage: false,
          );
          expect(
            targets,
            findsAtLeastNWidgets(1),
            reason: '${item.name} has no target on ${page.name}',
          );
          // An item that lists options must name them on landing: otherwise
          // an option result opens the row with no "Tap to choose" hint.
          if (item.strings(_l10n).options != null) {
            expect(
              targets.evaluate().any(
                (e) => (e.widget as SettingsSearchTarget).chooses != null,
              ),
              isTrue,
              reason: '${item.name} lists options but no target has `chooses`',
            );
          }
          // A swapped item is caught here: a target shows its own row.
          expect(
            targets.evaluate().any(
              (e) => _shownTexts(e).any(_acceptableTitles(item).contains),
            ),
            isTrue,
            reason: '${item.name} target on ${page.name} shows another row',
          );
        }
        final uncovered = uncoveredControls(tester);
        dump[page.name] = uncovered;
        final allowed = _unindexed[page.name] ?? const <String, String>{};
        final missing = {
          for (final label in uncovered)
            if (!allowed.containsKey(label)) label,
        };
        expect(
          missing,
          isEmpty,
          reason:
              'controls on ${page.name} outside every SettingsSearchTarget and '
              'not allowlisted: register the row or add a reasoned line',
        );
        expect(
          allowed.keys.toSet().difference(uncovered.toSet()),
          isEmpty,
          reason: 'allowlist lines for ${page.name} that no control needs',
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(minutes: 1));
      } finally {
        semantics.dispose();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  test('the Keyboard shortcuts row carries every configurable label', () {
    final intents = SettingsSearchItem.keyboardShortcuts.strings(_l10n).intents;
    for (final action in configurableDesktopShortcutActions) {
      expect(intents, contains(desktopShortcutActionTitle(action, _l10n)));
    }
  });

  test('every Settings page value is mounted by the guard', () {
    for (final page in SettingsPage.values) {
      expect(_settingsCases(page), isNotEmpty, reason: page.name);
    }
    expect(
      _cases.map((c) => c.name).toSet().length,
      _cases.length,
      reason: 'case names are the allowlist keys: they must be unique',
    );
  });

  test('every item belongs to a page the guard mounts', () {
    final covered = {for (final c in _cases) c.location};
    for (final item in SettingsSearchItem.values) {
      expect(covered, contains(item.location), reason: item.name);
    }
  });

  testWidgets('an unwrapped row is caught even when its label is an entry '
      'title elsewhere', (tester) async {
    final semantics = tester.ensureSemantics();
    final max = SettingsSearchItem.streamingQuality;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              SettingsSearchTarget(
                item: max,
                child: ListTile(title: const Text('Max Bitrate'), onTap: () {}),
              ),
              // Same label, no target: must not pass for the one above.
              ListTile(title: const Text('Max Bitrate'), onTap: () {}),
            ],
          ),
        ),
      ),
    );
    expect(uncoveredControls(tester), ['Max Bitrate']);
    semantics.dispose();
  });
}
