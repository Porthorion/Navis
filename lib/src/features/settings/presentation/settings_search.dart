import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:intl/intl.dart' show Bidi;
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/settings/presentation/desktop_shortcuts_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/utils/search_text.dart';

/// What a [SettingsSearchItem] is on its page.
enum SettingsSearchKind {
  /// One control (a switch, a choice row, a slider).
  row,

  /// A section heading (or a card standing for a section); lands on it.
  section,

  /// A row that only opens another page or an external target.
  link,
}

/// Where a row exists. Rows the current layout never mounts are not listed.
enum SettingsRowAvailability {
  always,

  /// Mini Player Style, Progress and Title Alignment: touch shells except the
  /// compact-wide landscape strip.
  touchDock,

  /// Lyrics Style: the desktop runtime and touch tablets that can show lyrics
  /// mode.
  lyricsStage,

  /// Cast Devices and its options: only while casting is enabled.
  casting;

  bool isAvailable({
    required bool touchDock,
    required bool desktop,
    bool casting = true,
  }) => switch (this) {
    always => true,
    SettingsRowAvailability.touchDock => touchDock,
    lyricsStage => desktop,
    SettingsRowAvailability.casting => casting,
  };
}

/// One searchable Settings row. Each value names a widget wrapped in a
/// [SettingsSearchTarget] (or a row built with `searchItem:`) on its page, so
/// a result can scroll to it. This enum is the one registry: the page, the
/// parent chain (the breadcrumb), the gate, the kind and the platform are
/// declared here, and the exhaustive [strings] switch does not compile until
/// a new value has its title, helper and intents (or an explicit `null`).
///
/// State-dependent sub-options that are not yet entries (OLED for Auto, night
/// times, ReplayGain sub-rows) are keywords of their always-visible parent, so
/// a target is always mounted.
///
/// `?focus=<enum name>` is a deep-link contract: never rename a value.
enum SettingsSearchItem {
  serverConnection(SettingsPage.server, kind: SettingsSearchKind.section),
  onlineServices(SettingsPage.integrations, kind: SettingsSearchKind.section),
  queue(SettingsPage.playback, kind: SettingsSearchKind.section),
  albumQueue(SettingsPage.playback, parent: queue),
  likedQueue(SettingsPage.playback, parent: queue, gate: albumQueue),
  transitions(SettingsPage.playback, kind: SettingsSearchKind.section),
  crossfadeEnable(SettingsPage.playback, parent: transitions),
  crossfadeMode(
    SettingsPage.playback,
    parent: transitions,
    gate: crossfadeEnable,
  ),
  speedPitch(SettingsPage.playback),
  streamingQuality(SettingsPage.playback, kind: SettingsSearchKind.section),
  replayGain(SettingsPage.playback),
  cachedPlayback(SettingsPage.playback),
  prefetchNext(SettingsPage.playback),
  castDevices(
    SettingsPage.playback,
    parent: streamingQuality,
    kind: SettingsSearchKind.link,
    availability: SettingsRowAvailability.casting,
  ),
  castGapless(
    SettingsPage.playback,
    parent: castDevices,
    availability: SettingsRowAvailability.casting,
  ),
  castVolumeStep(
    SettingsPage.playback,
    parent: castDevices,
    availability: SettingsRowAvailability.casting,
  ),
  castStreamMode(
    SettingsPage.playback,
    parent: castDevices,
    availability: SettingsRowAvailability.casting,
  ),
  castApiKey(
    SettingsPage.playback,
    parent: castDevices,
    availability: SettingsRowAvailability.casting,
  ),
  castCompatibility(
    SettingsPage.playback,
    parent: castDevices,
    availability: SettingsRowAvailability.casting,
  ),
  castAudioProcessing(
    SettingsPage.playback,
    parent: castDevices,
    availability: SettingsRowAvailability.casting,
  ),
  lyrics(SettingsPage.playback),
  scrobbling(SettingsPage.integrations),
  syncMobileData(SettingsPage.sync),
  rollingCache(SettingsPage.cache, kind: SettingsSearchKind.section),
  coverArtCache(SettingsPage.cache, kind: SettingsSearchKind.section),
  resetCache(SettingsPage.cache, kind: SettingsSearchKind.section),
  themeMode(SettingsPage.appearance, appearancePage: AppearancePage.colors),
  colorScheme(SettingsPage.appearance, appearancePage: AppearancePage.colors),
  artworkSize(SettingsPage.appearance, appearancePage: AppearancePage.layout),
  artistView(SettingsPage.appearance, appearancePage: AppearancePage.layout),
  nowPlayingLayout(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
  ),
  nowPlayingTitleAlign(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    availability: SettingsRowAvailability.touchDock,
  ),
  lyricsModeStyle(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    availability: SettingsRowAvailability.lyricsStage,
  ),
  miniPlayerStyle(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    availability: SettingsRowAvailability.touchDock,
  ),
  miniPlayerProgress(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    availability: SettingsRowAvailability.touchDock,
  ),
  miniPlayerArtShape(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
  ),
  performanceMode(SettingsPage.appearance),
  libraryPages(SettingsPage.interface, kind: SettingsSearchKind.section),
  keepVersions(SettingsPage.interface),
  hapticsMaster(SettingsPage.haptics),
  hapticsPlayerGestures(SettingsPage.haptics),
  hapticsPlaybackButtons(SettingsPage.haptics),
  hapticsSliders(SettingsPage.haptics),
  hapticsSwitches(SettingsPage.haptics),
  hapticsLists(SettingsPage.haptics),
  hapticsLikes(SettingsPage.haptics),
  miniPlayer(SettingsPage.desktop),
  keepOnTop(SettingsPage.desktop),
  navbar(SettingsPage.desktop, kind: SettingsSearchKind.section),
  sidePanelStyle(SettingsPage.desktop, kind: SettingsSearchKind.section),
  keyboardShortcuts(SettingsPage.desktop, kind: SettingsSearchKind.link),
  shortcutPlayPause(SettingsPage.shortcuts, parent: keyboardShortcuts),
  shortcutPrevious(SettingsPage.shortcuts, parent: keyboardShortcuts),
  shortcutNext(SettingsPage.shortcuts, parent: keyboardShortcuts),
  shortcutDismiss(SettingsPage.shortcuts, parent: keyboardShortcuts),
  changelog(SettingsPage.about, kind: SettingsSearchKind.link),
  privacy(SettingsPage.about, kind: SettingsSearchKind.link),
  reportBug(SettingsPage.about, kind: SettingsSearchKind.link),
  licenses(SettingsPage.about, kind: SettingsSearchKind.link),
  saveLogs(SettingsPage.about, kind: SettingsSearchKind.link);

  new(
    this.page, {
    this.appearancePage,
    // ponytail: no row sits on a service page yet; P5c's service and feature
    // rows are the first users.
    // ignore: unused_element_parameter
    this.integrationsPage,
    this.parent,
    this.gate,
    this.kind = SettingsSearchKind.row,
    this.availability = SettingsRowAvailability.always,
  });

  final SettingsPage page;
  final AppearancePage? appearancePage;

  /// The service page under Integrations this row sits on, when it is not the
  /// Integrations list.
  final IntegrationsPage? integrationsPage;

  /// The section or row this one is listed under; the breadcrumb is the
  /// parent's breadcrumb plus its title. Always in the same [category].
  final SettingsSearchItem? parent;

  /// The row that must be on for this one to be shown. When the page has no
  /// target for this row, [SettingsFocusScope] lands on the gate instead and
  /// says why. Always on the same page (category).
  final SettingsSearchItem? gate;

  final SettingsSearchKind kind;
  final SettingsRowAvailability availability;

  String get location =>
      appearancePage?.location ?? integrationsPage?.location ?? page.location;

  /// The index-screen category this row belongs to; a row is searchable only
  /// while its category is listed there (so platform gating is shared).
  SettingsPage get category =>
      page == SettingsPage.shortcuts ? SettingsPage.desktop : page;

  /// Breadcrumb of the page levels above this row: Page › Sub-page ›
  /// parents › section. The separator is ‹ in right-to-left locales. Titles
  /// reuse the page and row strings, so a renamed row renames its path.
  String path(AppLocalizations l) {
    final sep = Bidi.isRtlLanguage(l.localeName) ? ' ‹ ' : ' › ';
    return _crumbs(l).join(sep);
  }

  List<String> _crumbs(AppLocalizations l) {
    final parent = this.parent;
    return <String>[
      if (parent != null) ...<String>[
        ...parent._crumbs(l),
        parent.strings(l).title,
      ] else ...<String>[
        settingsPageTitle(page, l),
        if (appearancePage case final sub?)
          switch (sub) {
            AppearancePage.colors => l.appearanceColorsTitle,
            AppearancePage.layout => l.appearanceLayoutTitle,
            AppearancePage.shape => l.appearanceShapeTitle,
          },
      ],
      ?strings(l).section,
    ];
  }

  /// Title, helper, intents, options and the heading it sits under. Titles
  /// reuse the row's own strings, so a renamed row renames its result.
  /// [helper] is the row's own subtitle; [intents] are synonyms (the
  /// `settingsSearchKeywords*` keys); [options] are the labels of a choice
  /// sheet the row opens. `null` says the row has none yet.
  ({
    String title,
    String? helper,
    String? intents,
    List<String>? options,
    String? section,
  })
  strings(AppLocalizations l) {
    final shortcuts = l.settingsDesktopShortcutsTitle;
    return switch (this) {
      serverConnection => (
        title: l.serverSettingsAddressesSection,
        helper: null,
        intents: l.settingsSearchKeywordsServerConnection,
        options: null,
        section: null,
      ),
      onlineServices => (
        title: l.integrationsMasterTitle,
        helper: null,
        intents: l.settingsSearchKeywordsOnlineServices,
        options: null,
        section: null,
      ),
      queue => (
        title: l.playbackSettingsQueueSectionTitle,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      transitions => (
        title: l.playbackSettingsTransitionsSectionTitle,
        helper: null,
        intents: l.settingsSearchKeywordsTransitions,
        options: null,
        section: null,
      ),
      speedPitch => (
        title: l.playbackSpeedPitchTitle,
        helper: null,
        intents: l.settingsSearchKeywordsSpeedPitch,
        options: null,
        section: null,
      ),
      streamingQuality => (
        title: l.playbackSettingsStreamingSectionTitle,
        helper: null,
        intents: l.settingsSearchKeywordsStreamingQuality,
        options: null,
        section: null,
      ),
      replayGain => (
        title: l.playbackSettingsReplayGainModeLabel,
        helper: null,
        intents: l.settingsSearchKeywordsReplayGain,
        options: null,
        section: l.playbackSettingsVolumeSectionTitle,
      ),
      cachedPlayback => (
        title: l.playbackSettingsCachedFirstTitle,
        helper: null,
        intents: l.settingsSearchKeywordsCachedPlayback,
        options: null,
        section: null,
      ),
      prefetchNext => (
        title: l.playbackSettingsPrefetchNextTitle,
        helper: null,
        intents: l.settingsSearchKeywordsPrefetchNext,
        options: null,
        section: null,
      ),
      castDevices => (
        title: l.castKnownDevicesSectionTitle,
        helper: null,
        intents: l.settingsSearchKeywordsCastDevices,
        options: null,
        section: null,
      ),
      castGapless => (
        title: l.castGaplessTitle,
        helper: null,
        intents: l.settingsSearchKeywordsCastGapless,
        options: null,
        section: null,
      ),
      castVolumeStep => (
        title: l.castVolumeStepTitle,
        helper: null,
        intents: l.settingsSearchKeywordsCastVolumeStep,
        options: null,
        section: null,
      ),
      castStreamMode => (
        title: l.castStreamModeTitle,
        helper: null,
        intents: l.settingsSearchKeywordsCastStreamMode,
        options: null,
        section: null,
      ),
      castApiKey => (
        title: l.castApiKeyHeader,
        helper: null,
        intents: l.settingsSearchKeywordsCastApiKey,
        options: null,
        section: null,
      ),
      castCompatibility => (
        title: l.castCompatibilityHeader,
        helper: null,
        intents: l.settingsSearchKeywordsCastCompatibility,
        options: null,
        section: null,
      ),
      castAudioProcessing => (
        title: l.castAudioProcessingTitle,
        helper: null,
        intents: l.settingsSearchKeywordsCastAudioProcessing,
        options: null,
        section: null,
      ),
      lyrics => (
        title: l.playbackSettingsFullscreenLyricsTitle,
        helper: null,
        intents: null,
        options: null,
        section: l.playbackSettingsLyricsSectionTitle,
      ),
      scrobbling => (
        title: l.playbackSettingsScrobbleTitle,
        helper: null,
        intents: l.settingsSearchKeywordsScrobbling,
        options: null,
        section: l.integrationsGroupListeningHistory,
      ),
      syncMobileData => (
        title: l.syncSettingsBackgroundUnmeteredOnlyLabel,
        helper: null,
        intents: l.settingsSearchKeywordsSyncMobileData,
        options: null,
        section: null,
      ),
      rollingCache => (
        title: l.cacheSettingsRollingSection,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      coverArtCache => (
        title: l.cacheSettingsCoverArtSection,
        helper: null,
        intents: l.settingsSearchKeywordsCoverArtCache,
        options: null,
        section: null,
      ),
      resetCache => (
        title: l.cacheSettingsResetSection,
        helper: null,
        intents: l.settingsSearchKeywordsResetCache,
        options: null,
        section: null,
      ),
      themeMode => (
        title: l.appearanceThemeModeLabel,
        helper: null,
        intents: l.settingsSearchKeywordsThemeMode,
        options: null,
        section: l.appearanceSectionTheme,
      ),
      colorScheme => (
        title: l.appearanceColorSchemeLabel,
        helper: null,
        intents: l.settingsSearchKeywordsColorScheme,
        options: null,
        section: l.appearanceSectionColor,
      ),
      artworkSize => (
        title: l.appearanceArtworkSizeLabel,
        helper: null,
        intents: l.settingsSearchKeywordsArtworkSize,
        options: null,
        section: null,
      ),
      artistView => (
        title: l.appearanceArtistViewModeLabel,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      nowPlayingLayout => (
        title: l.appearanceNowPlayingLayoutLabel,
        helper: null,
        intents: l.settingsSearchKeywordsNowPlayingLayout,
        options: null,
        section: null,
      ),
      nowPlayingTitleAlign => (
        title: l.appearanceNowPlayingTitleAlign,
        helper: null,
        intents: l.settingsSearchKeywordsNowPlayingTitleAlign,
        options: null,
        section: null,
      ),
      lyricsModeStyle => (
        title: l.appearanceLyricsModeStyleLabel,
        helper: null,
        intents: l.settingsSearchKeywordsLyricsModeStyle,
        options: null,
        section: null,
      ),
      miniPlayerStyle => (
        title: l.appearanceMiniPlayerStyleLabel,
        helper: null,
        intents: l.settingsSearchKeywordsMiniPlayerStyle,
        options: null,
        section: null,
      ),
      miniPlayerProgress => (
        title: l.appearanceMiniPlayerProgressLabel,
        helper: null,
        intents: l.settingsSearchKeywordsMiniPlayerProgress,
        options: null,
        section: null,
      ),
      miniPlayerArtShape => (
        title: l.appearanceMiniPlayerArtShapeLabel,
        helper: null,
        intents: l.settingsSearchKeywordsMiniPlayerArtShape,
        options: null,
        section: null,
      ),
      performanceMode => (
        title: l.performanceModeTitle,
        helper: null,
        intents: l.settingsSearchKeywordsPerformanceMode,
        options: null,
        section: null,
      ),
      libraryPages => (
        title: l.appearancePagesSectionLabel,
        helper: null,
        intents: l.settingsSearchKeywordsLibraryPages,
        options: null,
        section: null,
      ),
      keepVersions => (
        title: l.appearanceKeepTitleVersionLabel,
        helper: null,
        intents: l.settingsSearchKeywordsKeepVersions,
        options: null,
        section: l.interfaceSongTitlesHeading,
      ),
      hapticsMaster => (
        title: l.hapticsMasterTitle,
        helper: null,
        intents: l.settingsSearchKeywordsHapticsMaster,
        options: null,
        section: null,
      ),
      hapticsPlayerGestures => (
        title: l.hapticsPlayerGesturesTitle,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      hapticsPlaybackButtons => (
        title: l.hapticsPlaybackButtonsTitle,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      hapticsSliders => (
        title: l.hapticsSlidersAndRulersTitle,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      hapticsSwitches => (
        title: l.hapticsSwitchesAndSteppersTitle,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      hapticsLists => (
        title: l.hapticsListsAndMenusTitle,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      hapticsLikes => (
        title: l.hapticsLikesAndAlertsTitle,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      miniPlayer => (
        title: l.desktopMiniPlayerTitle,
        helper: null,
        intents: l.settingsSearchKeywordsMiniPlayer,
        options: null,
        section: l.desktopSettingsWindowSection,
      ),
      keepOnTop => (
        title: l.desktopMiniPlayerKeepOnTop,
        helper: null,
        intents: l.settingsSearchKeywordsKeepOnTop,
        options: null,
        section: l.desktopSettingsWindowSection,
      ),
      navbar => (
        title: l.desktopNavbarSectionLabel,
        helper: null,
        intents: l.settingsSearchKeywordsNavbar,
        options: null,
        section: null,
      ),
      sidePanelStyle => (
        title: l.desktopSidePanelSectionLabel,
        helper: null,
        intents: l.settingsSearchKeywordsSidePanelStyle,
        options: null,
        section: null,
      ),
      keyboardShortcuts => (
        title: shortcuts,
        helper: null,
        intents: configurableDesktopShortcutActions
            .map((action) => desktopShortcutActionTitle(action, l))
            .join(' '),
        options: null,
        section: null,
      ),
      shortcutPlayPause => (
        title: l.desktopShortcutsPlayPauseTitle,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      shortcutPrevious => (
        title: l.desktopShortcutsPreviousTrackTitle,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      shortcutNext => (
        title: l.desktopShortcutsNextTrackTitle,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      shortcutDismiss => (
        title: l.desktopShortcutsDismissOverlayTitle,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      changelog => (
        title: l.aboutChangelog,
        helper: null,
        intents: l.settingsSearchKeywordsChangelog,
        options: null,
        section: null,
      ),
      privacy => (
        title: l.privacyTitle,
        helper: null,
        intents: l.settingsSearchKeywordsPrivacy,
        options: null,
        section: null,
      ),
      reportBug => (
        title: l.aboutReportBug,
        helper: null,
        intents: l.settingsSearchKeywordsReportBug,
        options: null,
        section: null,
      ),
      licenses => (
        title: l.aboutLicenses,
        helper: null,
        intents: l.settingsSearchKeywordsLicenses,
        options: null,
        section: null,
      ),
      saveLogs => (
        title: l.aboutSaveRecentLogs,
        helper: null,
        intents: l.settingsSearchKeywordsSaveLogs,
        options: null,
        section: null,
      ),
      albumQueue => (
        title: l.playbackSettingsAlbumQueueTitle,
        helper: l.playbackSettingsAlbumQueueSubtitle,
        intents: null,
        options: null,
        section: null,
      ),
      likedQueue => (
        title: l.playbackSettingsLikedQueueTitle,
        helper: l.playbackSettingsLikedQueueSubtitle,
        intents: null,
        options: null,
        section: null,
      ),
      crossfadeEnable => (
        title: l.playbackSettingsCrossfadeEnableTitle,
        helper: l.playbackSettingsCrossfadeEnableSubtitle,
        intents: null,
        options: null,
        section: null,
      ),
      crossfadeMode => (
        title: l.playbackSettingsCrossfadeTypeLabel,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
    };
  }
}

/// The index-screen title of [page].
String settingsPageTitle(SettingsPage page, AppLocalizations l) =>
    switch (page) {
      SettingsPage.server => l.settingsServerTitle,
      SettingsPage.integrations => l.integrationsTitle,
      SettingsPage.cache => l.settingsCacheTitle,
      SettingsPage.downloads => l.downloadsTitle,
      SettingsPage.sync => l.settingsSyncTitle,
      SettingsPage.playback => l.settingsPlaybackTitle,
      SettingsPage.equalizer => l.eqTitle,
      SettingsPage.appearance => l.settingsAppearanceTitle,
      SettingsPage.interface => l.settingsInterfaceTitle,
      SettingsPage.haptics => l.hapticsTitle,
      SettingsPage.about => l.aboutTitle,
      SettingsPage.desktop => l.desktopSettingsTitle,
      SettingsPage.shortcuts => l.settingsDesktopShortcutsTitle,
      SettingsPage.unavailableItems => l.unavailableReviewTitle,
    };

/// Synonyms for a category (index-screen row), which has no
/// [SettingsSearchItem].
String? settingsCategoryKeywords(SettingsPage? page, AppLocalizations l) =>
    switch (page) {
      SettingsPage.appearance => l.settingsSearchKeywordsAppearance,
      SettingsPage.interface => l.settingsSearchKeywordsInterface,
      SettingsPage.cache => l.settingsSearchKeywordsCache,
      _ => null,
    };

/// [categories] (the index screen's listed rows) plus every row whose
/// category is among them, so platform gating is shared with the list.
/// [touchDock] is whether the Mini Player Style, Progress and Title Alignment
/// rows exist (touch shells except compact-wide landscape); [desktop] is
/// whether the Lyrics Style row exists (the desktop runtime and touch tablets
/// that can show lyrics mode).
///
/// The index is built once per (locale, platform flags, categories) and
/// returned as is until one changes: a keystroke never rebuilds it.
// ponytail: one cached index. Add the identity of generated data (shortcuts,
// presets) to the key when those families are indexed (P5).
List<SettingsSearchEntry> settingsSearchEntries(
  List<SettingsSearchEntry> categories,
  AppLocalizations l, {
  bool touchDock = true,
  bool desktop = false,
  bool casting = true,
}) {
  final key = <Object?>[
    l.localeName,
    touchDock,
    desktop,
    casting,
    for (final c in categories) ...<Object?>[
      c.page,
      c.title,
      c.subtitle,
      c.keywords,
      c.icon,
    ],
  ];
  final cached = _entriesCache;
  if (cached != null && listEquals(cached.key, key)) return cached.entries;
  final entries = <SettingsSearchEntry>[
    ...categories,
    for (final item in SettingsSearchItem.values)
      if (item.availability.isAvailable(
        touchDock: touchDock,
        desktop: desktop,
        casting: casting,
      ))
        if (categories.where((c) => c.page == item.category).firstOrNull
            case final category?)
          () {
            final strings = item.strings(l);
            return SettingsSearchEntry(
              title: strings.title,
              icon: category.icon,
              item: item,
              path: item.path(l),
              keywords: strings.intents,
              helper: strings.helper,
              options: strings.options,
            );
          }(),
  ];
  _entriesCache = (key: key, entries: entries);
  return entries;
}

({List<Object?> key, List<SettingsSearchEntry> entries})? _entriesCache;

/// Whether the Mini Player Style row exists: every touch layout with a dock
/// card reads it (phone and tablet); the desktop shell and the compact-wide
/// landscape strip ignore the setting.
bool showsMiniPlayerStyleRow(BuildContext context) {
  final adaptive = resolveAdaptiveContextFor(context);
  return !adaptive.useDesktopShell && !adaptive.useCompactWideLandscape;
}

/// Whether the Lyrics Style row exists: the desktop runtime's Now Playing
/// stage and touch tablets that can turn to lyrics mode (N4) apply it. Not the
/// inverse of [showsMiniPlayerStyleRow], which is also false in the
/// compact-wide landscape layout.
bool showsLyricsModeStyleRow(BuildContext context) =>
    resolveAdaptiveContextFor(context).desktopRuntime ||
    touchLyricsModeDevice(MediaQuery.sizeOf(context));

/// A candidate result: a category ([item] null) or one row.
class SettingsSearchEntry {
  const new({
    required this.title,
    required this.icon,
    this.item,
    this.page,
    this.path,
    this.subtitle,
    this.keywords,
    this.helper,
    this.options,
    this.opt,
  });

  final String title;
  final IconData icon;
  final SettingsSearchItem? item;

  /// The page a category opens; null for rows and the onboarding review.
  final SettingsPage? page;

  /// Page › section of a row; scored. A category shows [subtitle] instead.
  final String? path;
  final String? subtitle;
  final String? keywords;

  /// The row's own subtitle; carried for the matcher (SS1 P2).
  final String? helper;

  /// Labels of the choice sheet the row opens (SS1 P2/P3).
  final List<String>? options;

  /// The sub-key of a generated entry (a shortcut action, a preset id),
  /// passed to the page as `opt`.
  final String? opt;
}

class SettingsSearchHit {
  const new(this.entry, this.score, {this.keyword, this.highlight});

  final SettingsSearchEntry entry;
  final int score;

  /// The synonym a keyword-only hit matched, shown after the path.
  final String? keyword;

  /// The typed run inside the title for a substring hit.
  final TextRange? highlight;
}

/// The normalised title, keywords and path of an entry, computed once per
/// entry (the index is memoised), not per keystroke.
final _normalizedFields =
    Expando<({String title, String? keywords, String? path})>(
      'settingsSearchFields',
    );

/// Entries matching [query], best first: title (+0), keywords (+8) and path
/// (+12) scored by [searchFieldScore]; categories before rows on equal
/// score, then the given order. Empty for a query with nothing searchable.
// ponytail: typos are the library's missing-letter fuzz only; transposed
// letters are not caught. Add edit distance if users ask.
List<SettingsSearchHit> searchSettings(
  String query,
  List<SettingsSearchEntry> entries,
) {
  final normalized = normalizeSearchText(query);
  if (normalized.isEmpty) return const <SettingsSearchHit>[];
  final tokens = normalized.split(' ');
  final hits = <SettingsSearchHit>[];
  for (final entry in entries) {
    final fields = _normalizedFields[entry] ??= (
      title: normalizeSearchText(entry.title),
      keywords: entry.keywords == null
          ? null
          : normalizeSearchText(entry.keywords!),
      path: entry.path == null ? null : normalizeSearchText(entry.path!),
    );
    final title = searchFieldScore(fields.title, normalized, tokens);
    final keywords = fields.keywords == null
        ? null
        : searchFieldScore(fields.keywords!, normalized, tokens);
    final path = fields.path == null
        ? null
        : searchFieldScore(fields.path!, normalized, tokens);
    final scores = <int>[
      ?title,
      ?keywords == null ? null : keywords + 8,
      ?path == null ? null : path + 12,
    ];
    if (scores.isEmpty) continue;
    final score = scores.reduce((a, b) => a < b ? a : b);
    final start = entry.title.toLowerCase().indexOf(query.trim().toLowerCase());
    hits.add(
      SettingsSearchHit(
        entry,
        score,
        keyword: title == null && path == null
            ? entry.keywords
                  ?.split(' ')
                  .where((k) => normalizeSearchText(k).contains(normalized))
                  .firstOrNull
            : null,
        highlight: title != null && start >= 0
            ? TextRange(start: start, end: start + query.trim().length)
            : null,
      ),
    );
  }
  final order = <SettingsSearchHit, int>{
    for (var i = 0; i < hits.length; i++) hits[i]: i,
  };
  hits.sort((a, b) {
    final byScore = a.score.compareTo(b.score);
    if (byScore != 0) return byScore;
    final aRow = a.entry.item == null ? 0 : 1;
    final bRow = b.entry.item == null ? 0 : 1;
    return aRow != bRow ? aRow - bRow : order[a]! - order[b]!;
  });
  return hits;
}

/// Hands the page's `focus` to its [SettingsSearchTarget]s, once: a row that
/// mounts again later (a lazy list, a revisit of the page) never re-fires.
///
/// A target matches `(item, opt)` exactly. When no target carries the focus's
/// `opt` (a sheet option, an unknown key) the scope retries the same item
/// without it, which lands on the host row.
///
/// When no target takes the focus by the first post-frame (the row is gated
/// off, so it is not built), the scope moves the focus to the row's `gate`,
/// then the gate's gate, and finally to the `parent` section, so the user
/// always lands on something real. Landing on a gate also carries a hint
/// ("Turn on X to change Y") that the target shows with its tint.
class SettingsFocusScope extends StatefulWidget {
  const new({required this.focus, this.opt, required this.child, super.key});

  final SettingsSearchItem? focus;
  final String? opt;
  final Widget child;

  @override
  State<SettingsFocusScope> createState() => _SettingsFocusScopeState();
}

class _SettingsFocusScopeState extends State<SettingsFocusScope> {
  bool _consumed = false;
  int _generation = 0;
  SettingsSearchItem? _item;
  String? _opt;

  /// Set while the focus sits on a gate of [SettingsFocusScope.focus].
  ({SettingsSearchItem gate, SettingsSearchItem row})? _hint;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  void _reset() {
    _item = widget.focus;
    _opt = widget.opt;
    _hint = null;
    _consumed = false;
    if (_item != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fallBack());
    }
  }

  @override
  void didUpdateWidget(SettingsFocusScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The page stays open under a new `focus` (a search result shown in the
    // two-pane page): its targets are told, and the new one reveals.
    if (widget.focus != oldWidget.focus || widget.opt != oldWidget.opt) {
      // A cleared focus clears the scope too, so a row that mounts later is
      // not lit by a stale one.
      if (widget.focus != null) _generation++;
      _reset();
    }
  }

  /// A gated-off row has no target: move to its gate, else its parent.
  void _fallBack() {
    final item = _item;
    if (!mounted || _consumed || item == null) return;
    if (_opt != null) {
      // No target carries this opt: land on the host row itself.
      setState(() {
        _opt = null;
        _generation++;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _fallBack());
      return;
    }
    final next = item.gate ?? item.parent;
    if (next == null) return;
    setState(() {
      _hint = item.gate == null
          ? null
          : (gate: next, row: _hint?.row ?? widget.focus ?? item);
      _item = next;
      _opt = null;
      _generation++;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _fallBack());
  }

  bool consume(SettingsSearchItem item, String? opt) {
    if (_consumed || _item != item) return false;
    if (opt != _opt) return false;
    return _consumed = true;
  }

  @override
  Widget build(BuildContext context) =>
      _ScopeMarker(state: this, generation: _generation, child: widget.child);
}

class _ScopeMarker extends InheritedWidget {
  const new({
    required this.state,
    required this.generation,
    required super.child,
  });

  final _SettingsFocusScopeState state;

  /// Changes when the page's `focus` does, to tell the targets under it.
  final int generation;

  @override
  bool updateShouldNotify(_ScopeMarker oldWidget) =>
      generation != oldWidget.generation;
}

/// Wraps one indexed row. When its page was opened on [item] (and [opt], when
/// the row is one of a generated family) it scrolls the row into view and
/// tints it for 2.5 s.
class SettingsSearchTarget extends StatefulWidget {
  const new({required this.item, this.opt, required this.child, super.key});

  final SettingsSearchItem item;
  final String? opt;
  final Widget child;

  @override
  State<SettingsSearchTarget> createState() => _SettingsSearchTargetState();
}

class _SettingsSearchTargetState extends State<SettingsSearchTarget> {
  Timer? _timer;
  bool _lit = false;
  int? _seenGeneration;

  /// Why the focus landed here instead of on the row that was asked for.
  ({SettingsSearchItem gate, SettingsSearchItem row})? _hint;

  // Runs on mount, whenever the page gets a new `focus`, and for theme or
  // MediaQuery changes (those must not cut a live tint short).
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final marker = context.dependOnInheritedWidgetOfExactType<_ScopeMarker>();
    final scope = marker?.state;
    final newFocus =
        _seenGeneration != null && marker?.generation != _seenGeneration;
    _seenGeneration = marker?.generation;
    if (scope == null || !scope.consume(widget.item, widget.opt)) {
      // The page's focus moved to another row: this one's tint ends now.
      if (newFocus) {
        _timer?.cancel();
        _lit = false;
        _hint = null;
      }
      return;
    }
    _lit = true;
    _hint = scope._hint;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _lit = false);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Under a pinned preview band the row lands just below it.
      final band = SectionPreviewBand.insetOf(context);
      final viewport = Scrollable.maybeOf(context)?.position.viewportDimension;
      Scrollable.ensureVisible(
        context,
        alignment: band > 0 && viewport != null && viewport > 0
            ? (band + NavisSpace.sm) / viewport
            : 0.02,
        duration: MotionPolicy.of(context).surface,
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    // The tint is a Material (a ListTile asserts under a coloured
    // DecoratedBox) and the accent is painted over the row, so neither
    // shifts the layout.
    final motion = MotionPolicy.of(context).tint;
    final hint = _hint;
    Widget child = widget.child;
    if (hint != null) {
      final l = AppLocalizations.of(context)!;
      // One line under the lit row; it fades with the tint (instantly under
      // Reduce Motion) and is announced when it appears.
      child = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          widget.child,
          AnimatedSwitcher(
            duration: motion,
            child: _lit
                ? Semantics(
                    key: const ValueKey<String>('settings-search-hint'),
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        16,
                        0,
                        16,
                        8,
                      ),
                      child: Text(
                        l.settingsSearchGateHint(
                          hint.gate.strings(l).title,
                          hint.row.strings(l).title,
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: primary,
                        ),
                      ),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      );
    }
    return AnimatedContainer(
      duration: motion,
      foregroundDecoration: BoxDecoration(
        border: BorderDirectional(
          start: BorderSide(
            color: _lit ? primary : Colors.transparent,
            width: 3,
          ),
        ),
      ),
      child: Material(
        animationDuration: motion,
        color: _lit ? primary.withValues(alpha: 0.22) : Colors.transparent,
        child: child,
      ),
    );
  }
}
