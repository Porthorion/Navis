import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, listEquals;
import 'package:intl/intl.dart' show Bidi;
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/downloads/domain/download_preferences.dart'
    show kDownloadFormatOptions;
import 'package:navis/src/features/downloads/presentation/download_quality_sheet.dart'
    show downloadFormatLabel;
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart'
    show EqPreset;
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/desktop_shortcuts_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';
import 'package:navis/src/features/settings/presentation/settings_option_lists.dart';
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

  /// Nav Bar Style, Nav Bar Labels and Hide on Scroll: only the phone
  /// bottom-nav shell.
  phoneNav,

  /// Player Separation: only where the nav bar and mini player merge (phone,
  /// Floating nav, Floating or Compact mini player; [showsPlayerSeparationRow]).
  playerMerge,

  /// Lyrics Style: the desktop runtime and touch tablets that can show lyrics
  /// mode.
  lyricsStage,

  /// Fast Seeking: only where the audio backend supports it.
  fastSeek,

  /// Download on Wi-Fi Only and Full-Screen Lyrics: not on the desktop
  /// runtime (no mobile data; the desktop stage and Mini Player ignore the
  /// toggle). The desktop runtime also words the cellular rows as metered.
  mobileData,

  /// The custom download folder's own controls: not on iOS, where the page
  /// shows a static Files-app tile instead.
  customFolder,

  /// The waveform seek bar rows: not on iOS, which has no waveform reader.
  waveform,

  /// Cast Devices and its options: only while casting is enabled.
  casting,

  /// Update Available notification: not where the update UI is hidden
  /// (App Store and TestFlight iOS builds).
  updateUi,

  /// Android Auto: only Android outside the desktop runtime
  /// ([showsAndroidAutoRow]).
  android,

  /// Show Remote Results: only once a search on this server returned a
  /// remote item.
  remoteCatalogue;

  bool isAvailable({
    required bool touchDock,
    required bool desktop,
    bool phoneNav = true,
    bool playerMerge = true,
    bool casting = true,
    bool fastSeek = true,
    bool waveform = true,
    bool mobileData = true,
    bool customFolder = true,
    bool updateUi = true,
    bool remoteCatalogue = false,
    bool android = false,
  }) => switch (this) {
    always => true,
    SettingsRowAvailability.touchDock => touchDock,
    SettingsRowAvailability.phoneNav => phoneNav,
    SettingsRowAvailability.playerMerge => playerMerge,
    lyricsStage => desktop,
    SettingsRowAvailability.casting => casting,
    SettingsRowAvailability.fastSeek => fastSeek,
    SettingsRowAvailability.waveform => waveform,
    SettingsRowAvailability.mobileData => mobileData,
    SettingsRowAvailability.customFolder => customFolder,
    SettingsRowAvailability.updateUi => updateUi,
    SettingsRowAvailability.remoteCatalogue => remoteCatalogue,
    SettingsRowAvailability.android => android,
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
  signOut(SettingsPage.server),
  technicalDetails(SettingsPage.server, kind: SettingsSearchKind.section),
  onlineServices(SettingsPage.integrations, kind: SettingsSearchKind.section),
  queue(SettingsPage.playback, kind: SettingsSearchKind.section),
  queueEnd(SettingsPage.playback, parent: queue),
  albumQueue(SettingsPage.playback, parent: queue),
  likedQueue(SettingsPage.playback, parent: queue, gate: albumQueue),
  transitions(SettingsPage.playback, kind: SettingsSearchKind.section),
  gapless(SettingsPage.playback, parent: transitions),
  crossfadeEnable(SettingsPage.playback, parent: transitions),
  crossfadeMode(
    SettingsPage.playback,
    parent: transitions,
    gate: crossfadeEnable,
  ),
  speedPitch(SettingsPage.playback),
  speed(SettingsPage.playback, parent: speedPitch),
  pitch(SettingsPage.playback, parent: speedPitch),
  streamingQuality(SettingsPage.playback, kind: SettingsSearchKind.section),
  wifiBitrate(SettingsPage.playback, parent: streamingQuality),
  wifiFormat(SettingsPage.playback, parent: streamingQuality),
  cellularBitrate(SettingsPage.playback, parent: streamingQuality),
  cellularFormat(SettingsPage.playback, parent: streamingQuality),
  replayGain(SettingsPage.playback),
  loudness(SettingsPage.playback, parent: replayGain, gate: replayGain),
  untaggedLevel(SettingsPage.playback, parent: replayGain, gate: replayGain),
  cachedPlayback(SettingsPage.playback),
  prefetchNext(SettingsPage.playback),
  fastSeeking(
    SettingsPage.playback,
    parent: streamingQuality,
    availability: SettingsRowAvailability.fastSeek,
  ),
  lyricWhileSeeking(SettingsPage.playback),
  lyricFollowSeeking(SettingsPage.playback),
  largeSeekTime(SettingsPage.playback),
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
  lyrics(
    SettingsPage.playback,
    availability: SettingsRowAvailability.mobileData,
  ),
  experimental(SettingsPage.playback),
  resetPlayback(SettingsPage.playback),
  eqPreset(SettingsPage.equalizer),
  eqEdit(SettingsPage.equalizer),
  eqAutoHeadroom(SettingsPage.equalizer),
  eqResetFlat(SettingsPage.equalizer),
  downloadQuality(SettingsPage.downloads),
  downloadFormat(SettingsPage.downloads),
  autoDownloadLiked(SettingsPage.downloads),
  wifiOnlyDownloads(
    SettingsPage.downloads,
    availability: SettingsRowAvailability.mobileData,
  ),
  downloadsAdvanced(SettingsPage.downloads, kind: SettingsSearchKind.section),
  concurrentDownloads(SettingsPage.downloads, parent: downloadsAdvanced),
  customFolder(SettingsPage.downloads, parent: downloadsAdvanced),
  chooseFolder(
    SettingsPage.downloads,
    parent: downloadsAdvanced,
    gate: customFolder,
    availability: SettingsRowAvailability.customFolder,
  ),
  rescanDownloads(
    SettingsPage.downloads,
    parent: downloadsAdvanced,
    gate: customFolder,
    availability: SettingsRowAvailability.customFolder,
  ),
  manualMatching(
    SettingsPage.downloads,
    parent: downloadsAdvanced,
    gate: customFolder,
    availability: SettingsRowAvailability.customFolder,
  ),
  removeAllDownloads(SettingsPage.downloads),
  scrobbling(SettingsPage.integrations),
  sameVibesFromSearch(SettingsPage.integrations),
  syncMobileData(SettingsPage.sync),
  syncLibraryNow(SettingsPage.sync),
  syncInterval(SettingsPage.sync),
  repairLibrary(SettingsPage.sync),
  syncDetails(SettingsPage.sync, kind: SettingsSearchKind.section),
  rollingCache(SettingsPage.cache, kind: SettingsSearchKind.section),
  rollingBudget(SettingsPage.cache, parent: rollingCache),
  clearRolling(SettingsPage.cache, parent: rollingCache),
  coverArtCache(SettingsPage.cache, kind: SettingsSearchKind.section),
  coverArtUnlimited(SettingsPage.cache, parent: coverArtCache),
  coverArtMax(SettingsPage.cache, parent: coverArtCache),
  clearCoverArt(SettingsPage.cache, parent: coverArtCache),
  resetCache(SettingsPage.cache, kind: SettingsSearchKind.section),
  deletePresets(SettingsPage.cache, parent: resetCache),
  resetLibraryCache(SettingsPage.cache, parent: resetCache),
  themeMode(SettingsPage.appearance, appearancePage: AppearancePage.colors),
  colorScheme(SettingsPage.appearance, appearancePage: AppearancePage.colors),
  controlColor(SettingsPage.appearance, appearancePage: AppearancePage.colors),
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
  nowPlayingFullCover(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    gate: nowPlayingLayout,
    availability: SettingsRowAvailability.touchDock,
  ),
  nowPlayingCardEffect(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    gate: nowPlayingFullCover,
    availability: SettingsRowAvailability.touchDock,
  ),
  nowPlayingPushStatusBar(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    gate: nowPlayingLayout,
    availability: SettingsRowAvailability.touchDock,
  ),
  lyricsModeStyle(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    availability: SettingsRowAvailability.lyricsStage,
  ),
  waveformSeekBar(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    availability: SettingsRowAvailability.waveform,
  ),
  waveformStyle(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    availability: SettingsRowAvailability.waveform,
    gate: waveformSeekBar,
  ),
  waveformShowHandle(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    availability: SettingsRowAvailability.waveform,
    gate: waveformSeekBar,
  ),
  navBarStyle(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    availability: SettingsRowAvailability.phoneNav,
  ),
  navHideOnScroll(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    availability: SettingsRowAvailability.phoneNav,
  ),
  playerSeparation(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    availability: SettingsRowAvailability.playerMerge,
  ),
  floatingNavLabels(
    SettingsPage.appearance,
    appearancePage: AppearancePage.layout,
    availability: SettingsRowAvailability.phoneNav,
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
  cornerStyle(SettingsPage.appearance, appearancePage: AppearancePage.shape),
  nowPlayingArtShape(
    SettingsPage.appearance,
    appearancePage: AppearancePage.shape,
  ),
  coverArtShape(SettingsPage.appearance, appearancePage: AppearancePage.shape),
  artistCardShape(
    SettingsPage.appearance,
    appearancePage: AppearancePage.shape,
  ),
  flatSurfaces(SettingsPage.appearance, appearancePage: AppearancePage.shape),
  performanceMode(SettingsPage.appearance),
  libraryPages(SettingsPage.interface, kind: SettingsSearchKind.section),
  keepVersions(SettingsPage.interface),
  androidAuto(
    SettingsPage.interface,
    kind: SettingsSearchKind.link,
    availability: SettingsRowAvailability.android,
  ),
  showRemoteResults(
    SettingsPage.interface,
    availability: SettingsRowAvailability.remoteCatalogue,
  ),
  hapticsMaster(SettingsPage.haptics),
  hapticsPlayerGestures(SettingsPage.haptics),
  hapticsPlaybackButtons(SettingsPage.haptics),
  hapticsSliders(SettingsPage.haptics),
  hapticsSwitches(SettingsPage.haptics),
  hapticsLists(SettingsPage.haptics),
  hapticsLikes(SettingsPage.haptics),
  notificationsBackOnline(SettingsPage.notifications),
  notificationsAddedToQueue(SettingsPage.notifications),
  notificationsCastingTips(
    SettingsPage.notifications,
    availability: SettingsRowAvailability.casting,
  ),
  notificationsDownloadQueued(SettingsPage.notifications),
  notificationsDownloadComplete(SettingsPage.notifications),
  notificationsDownloadFailed(SettingsPage.notifications),
  notificationsPlaylistCreated(SettingsPage.notifications),
  notificationsLookApplied(SettingsPage.notifications),
  notificationsUpdateAvailable(
    SettingsPage.notifications,
    availability: SettingsRowAvailability.updateUi,
  ),
  miniPlayer(SettingsPage.desktop),
  keepOnTop(SettingsPage.desktop),
  navbar(SettingsPage.desktop, kind: SettingsSearchKind.section),
  desktopNavbarStyle(SettingsPage.desktop, parent: navbar),
  desktopNavbarAutohide(SettingsPage.desktop, parent: navbar),
  sidePanelStyle(SettingsPage.desktop, kind: SettingsSearchKind.section),
  desktopPanelStyle(SettingsPage.desktop, parent: sidePanelStyle),
  keyboardShortcuts(SettingsPage.desktop, kind: SettingsSearchKind.link),
  waveformDesktopBar(SettingsPage.desktop),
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

  /// Levels under its category: 1 for a top-level row, one more per parent.
  int get depth => 1 + (parent?.depth ?? 0);

  String get location =>
      appearancePage?.location ?? integrationsPage?.location ?? page.location;

  /// The index-screen category this row belongs to; a row is searchable only
  /// while its category is listed there (so platform gating is shared).
  SettingsPage get category => switch (page) {
    SettingsPage.shortcuts => SettingsPage.desktop,
    SettingsPage.androidAuto => SettingsPage.interface,
    _ => page,
  };

  /// Breadcrumb of the page levels above this row: Page › Sub-page ›
  /// parents › section. The separator is ‹ in right-to-left locales. Titles
  /// reuse the page and row strings, so a renamed row renames its path.
  /// [leaf] adds one more crumb (a generated entry's name).
  String path(AppLocalizations l, {String? leaf, bool desktop = false}) {
    final sep = Bidi.isRtlLanguage(l.localeName) ? ' ‹ ' : ' › ';
    return <String>[..._crumbs(l, desktop), ?leaf].join(sep);
  }

  List<String> _crumbs(AppLocalizations l, bool desktop) {
    final parent = this.parent;
    return <String>[
      if (parent != null) ...<String>[
        ...parent._crumbs(l, desktop),
        parent.strings(l, desktop: desktop).title,
      ] else ...<String>[
        settingsPageTitle(page, l),
        if (appearancePage case final sub?)
          switch (sub) {
            AppearancePage.colors => l.appearanceColorsTitle,
            AppearancePage.layout => l.appearanceLayoutTitle,
            AppearancePage.shape => l.appearanceShapeTitle,
          },
      ],
      ?strings(l, desktop: desktop).section,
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
  strings(AppLocalizations l, {bool desktop = false}) {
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
        options: [for (final (_, label) in replayGainModeOptions(l)) label],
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
        title: desktop
            ? l.playbackSettingsPrefetchNextMeteredTitle
            : l.playbackSettingsPrefetchNextTitle,
        helper: null,
        intents: l.settingsSearchKeywordsPrefetchNext,
        options: null,
        section: null,
      ),
      queueEnd => (
        title: l.playbackSettingsQueueEndLabel,
        helper: l.playbackSettingsQueueEndHint,
        intents: null,
        options: [
          l.playbackSettingsQueueEndStartAgain,
          l.playbackSettingsQueueEndStop,
        ],
        section: null,
      ),
      gapless => (
        title: l.playbackSettingsGaplessTitle,
        helper: l.playbackSettingsGaplessSubtitle,
        intents: l.settingsSearchKeywordsGapless,
        options: null,
        section: null,
      ),
      speed => (
        title: l.playbackSettingsPlaybackSpeedLabel,
        helper: null,
        intents: l.settingsSearchKeywordsSpeed,
        options: null,
        section: null,
      ),
      pitch => (
        title: l.playbackPitchLabel,
        helper: null,
        intents: l.settingsSearchKeywordsPitch,
        options: null,
        section: null,
      ),
      wifiBitrate => (
        title: l.playbackSettingsWifiQualityLabel,
        helper: null,
        intents: l.settingsSearchKeywordsWifiBitrate,
        options: playbackQualityLabels(l),
        section: l.playbackSettingsWifiSectionTitle,
      ),
      wifiFormat => (
        title: l.playbackSettingsWifiFormatLabel,
        helper: null,
        intents: l.settingsSearchKeywordsAudioFormat,
        options: playbackFormatLabels(l),
        section: l.playbackSettingsWifiSectionTitle,
      ),
      cellularBitrate => (
        title: l.playbackSettingsCellularQualityLabel,
        helper: null,
        intents: l.settingsSearchKeywordsCellularBitrate,
        options: playbackQualityLabels(l),
        section: desktop
            ? l.playbackSettingsMeteredSectionTitle
            : l.playbackSettingsCellularSectionTitle,
      ),
      cellularFormat => (
        title: l.playbackSettingsCellularFormatLabel,
        helper: null,
        intents: l.settingsSearchKeywordsAudioFormat,
        options: playbackFormatLabels(l),
        section: desktop
            ? l.playbackSettingsMeteredSectionTitle
            : l.playbackSettingsCellularSectionTitle,
      ),
      loudness => (
        title: l.playbackSettingsLoudnessLabel,
        helper: null,
        intents: l.settingsSearchKeywordsLoudness,
        options: null,
        section: null,
      ),
      untaggedLevel => (
        title: l.playbackSettingsReplayGainUntaggedLabel,
        helper: l.playbackSettingsReplayGainUntaggedSubtitle,
        intents: null,
        options: null,
        section: null,
      ),
      fastSeeking => (
        title: l.playbackSettingsFastSeekingTitle,
        helper: l.playbackSettingsFastSeekingSubtitle,
        intents: l.settingsSearchKeywordsFastSeeking,
        options: null,
        section: null,
      ),
      experimental => (
        title: l.playbackSettingsExperimentalTitle,
        helper: null,
        intents: null,
        options: null,
        section: null,
      ),
      resetPlayback => (
        title: l.playbackSettingsResetAction,
        helper: null,
        intents: l.settingsSearchKeywordsResetPlayback,
        options: null,
        section: null,
      ),
      signOut => (
        title: l.serverSettingsSignOut,
        helper: null,
        intents: l.settingsSearchKeywordsSignOut,
        options: null,
        section: l.serverSettingsAccountSection,
      ),
      technicalDetails => (
        title: l.serverSettingsTechnicalDetails,
        helper: null,
        intents: l.settingsSearchKeywordsTechnicalDetails,
        options: null,
        section: l.serverSettingsAccountSection,
      ),
      syncLibraryNow => (
        title: l.syncSettingsSyncLibraryNow,
        helper: null,
        intents: l.settingsSearchKeywordsSyncNow,
        options: null,
        section: null,
      ),
      syncInterval => (
        title: l.syncSettingsIntervalLabel,
        helper: l.syncSettingsIntervalDescription,
        intents: l.settingsSearchKeywordsSyncInterval,
        options: null,
        section: l.syncSettingsAutomaticSection,
      ),
      repairLibrary => (
        title: l.syncSettingsRepairLibraryMetadata,
        helper: l.syncSettingsRepairLibraryMetadataDescription,
        intents: l.settingsSearchKeywordsRepairLibrary,
        options: null,
        section: l.syncSettingsLibrarySection,
      ),
      syncDetails => (
        title: l.syncSettingsDetailsTitle,
        helper: null,
        intents: l.settingsSearchKeywordsSyncDetails,
        options: null,
        section: null,
      ),
      rollingBudget => (
        title: l.cacheSettingsRollingBudgetLabel,
        helper: l.cacheSettingsRollingDescription,
        intents: l.settingsSearchKeywordsRollingBudget,
        options: null,
        section: null,
      ),
      clearRolling => (
        title: l.cacheSettingsClearRolling,
        helper: null,
        intents: l.settingsSearchKeywordsClearRolling,
        options: null,
        section: null,
      ),
      coverArtUnlimited => (
        title: l.cacheSettingsCoverArtUnlimitedLabel,
        helper: l.cacheSettingsCoverArtUnlimitedSubtitle,
        intents: l.settingsSearchKeywordsCoverArtUnlimited,
        options: null,
        section: null,
      ),
      coverArtMax => (
        title: l.cacheSettingsCoverArtMaxLabel,
        helper: l.cacheSettingsCoverArtDescription,
        intents: l.settingsSearchKeywordsCoverArtMax,
        options: null,
        section: null,
      ),
      clearCoverArt => (
        title: l.cacheSettingsClearCoverArt,
        helper: null,
        intents: l.settingsSearchKeywordsClearCoverArt,
        options: null,
        section: null,
      ),
      deletePresets => (
        title: l.cacheSettingsDeleteAllPresets,
        helper: l.cacheSettingsDeleteAllPresetsDescription,
        intents: l.settingsSearchKeywordsDeletePresets,
        options: null,
        section: null,
      ),
      resetLibraryCache => (
        title: l.cacheSettingsResetLibraryCache,
        helper: l.cacheSettingsResetLibraryCacheDescription,
        intents: l.settingsSearchKeywordsResetLibraryCache,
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
      lyricWhileSeeking => (
        title: l.playbackSettingsLyricWhileSeekingTitle,
        helper: l.playbackSettingsLyricWhileSeekingSubtitle,
        intents: l.settingsSearchKeywordsLyricWhileSeeking,
        options: null,
        section: l.playbackSettingsLyricsSectionTitle,
      ),
      lyricFollowSeeking => (
        title: l.playbackSettingsLyricFollowSeekingTitle,
        helper: l.playbackSettingsLyricFollowSeekingSubtitle,
        intents: l.settingsSearchKeywordsLyricFollowSeeking,
        options: null,
        section: l.playbackSettingsLyricsSectionTitle,
      ),
      largeSeekTime => (
        title: l.playbackSettingsLargeSeekTimeTitle,
        helper: l.playbackSettingsLargeSeekTimeSubtitle,
        intents: l.settingsSearchKeywordsLargeSeekTime,
        options: null,
        section: l.playbackSettingsLyricsSectionTitle,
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
      sameVibesFromSearch => (
        title: l.integrationsSameVibesFromSearchTitle,
        helper: l.integrationsSameVibesFromSearchSubtitle,
        intents: l.settingsSearchKeywordsSameVibesFromSearch,
        options: null,
        section: l.integrationsGroupNavis,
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
        options: [for (final (_, label) in themeModeOptions(l)) label],
        section: l.appearanceSectionTheme,
      ),
      colorScheme => (
        title: l.appearanceColorSchemeLabel,
        helper: null,
        intents: l.settingsSearchKeywordsColorScheme,
        options: null,
        section: l.appearanceSectionColor,
      ),
      controlColor => (
        title: l.appearanceColorTuningControls,
        helper: null,
        intents: l.settingsSearchKeywordsControlColor,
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
        helper: desktop ? l.appearanceDesktopWideNote : null,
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
      nowPlayingFullCover => (
        title: l.appearanceNowPlayingFullCoverLabel,
        helper: l.appearanceNowPlayingFullCoverSub,
        intents: l.settingsSearchKeywordsNowPlayingFullCover,
        options: null,
        section: null,
      ),
      nowPlayingCardEffect => (
        title: l.appearanceNowPlayingCardEffect,
        helper: null,
        intents: l.settingsSearchKeywordsNowPlayingCardEffect,
        options: [
          l.appearanceNowPlayingCardEffectShadow,
          l.appearanceNowPlayingCardEffectGlow,
        ],
        section: null,
      ),
      nowPlayingPushStatusBar => (
        title: l.appearanceNowPlayingPushStatusBarLabel,
        helper: l.appearanceNowPlayingPushStatusBarSub,
        intents: l.settingsSearchKeywordsNowPlayingPushStatusBar,
        options: null,
        section: null,
      ),
      lyricsModeStyle => (
        title: l.appearanceLyricsModeStyleLabel,
        helper: desktop ? l.appearanceDesktopWideNote : null,
        intents: l.settingsSearchKeywordsLyricsModeStyle,
        options: null,
        section: null,
      ),
      waveformSeekBar => (
        title: l.appearanceWaveformSeekBarLabel,
        helper: null,
        intents: l.settingsSearchKeywordsWaveform,
        options: null,
        section: null,
      ),
      waveformStyle => (
        title: l.appearanceWaveformStyleLabel,
        helper: null,
        intents: l.settingsSearchKeywordsWaveform,
        options: null,
        section: null,
      ),
      waveformShowHandle => (
        title: l.appearanceWaveformShowHandleLabel,
        helper: null,
        intents: l.settingsSearchKeywordsWaveform,
        options: null,
        section: null,
      ),
      waveformDesktopBar => (
        title: l.desktopWaveformBarLabel,
        helper: null,
        intents: l.settingsSearchKeywordsWaveform,
        options: null,
        section: null,
      ),
      playerSeparation => (
        title: l.appearancePlayerSeparationLabel,
        helper: null,
        intents: l.settingsSearchKeywordsPlayerSeparation,
        options: null,
        section: null,
      ),
      floatingNavLabels => (
        title: l.appearanceFloatingNavLabelsLabel,
        helper: null,
        intents: l.settingsSearchKeywordsFloatingNavLabels,
        options: null,
        section: null,
      ),
      navBarStyle => (
        title: l.appearanceNavBarStyleLabel,
        helper: null,
        intents: l.settingsSearchKeywordsNavBarStyle,
        options: null,
        section: null,
      ),
      navHideOnScroll => (
        title: l.appearanceNavHideOnScrollLabel,
        helper: null,
        intents: l.settingsSearchKeywordsNavHideOnScroll,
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
        title: desktop
            ? l.appearanceMiniPlayerArtShapeDesktopLabel
            : l.appearanceMiniPlayerArtShapeLabel,
        helper: null,
        intents: l.settingsSearchKeywordsMiniPlayerArtShape,
        options: null,
        section: null,
      ),
      cornerStyle => (
        title: l.appearanceCornerStyleLabel,
        helper: null,
        intents: l.settingsSearchKeywordsCornerStyle,
        options: null,
        section: null,
      ),
      nowPlayingArtShape => (
        title: l.appearanceNpArtShapeLabel,
        helper: null,
        intents: l.settingsSearchKeywordsNowPlayingArtShape,
        options: null,
        section: null,
      ),
      coverArtShape => (
        title: l.appearanceCoverArtShapeSubLabel,
        helper: null,
        intents: l.settingsSearchKeywordsCoverArtShape,
        options: null,
        section: null,
      ),
      artistCardShape => (
        title: l.appearanceArtistCardShapeLabel,
        helper: null,
        intents: l.settingsSearchKeywordsArtistCardShape,
        options: null,
        section: null,
      ),
      flatSurfaces => (
        title: l.appearanceFlatSurfacesLabel,
        helper: null,
        intents: l.settingsSearchKeywordsFlatSurfaces,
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
      androidAuto => (
        title: l.settingsAndroidAutoTitle,
        helper: l.settingsAndroidAutoSubtitle,
        intents: l.settingsSearchKeywordsAndroidAuto,
        options: null,
        section: null,
      ),
      showRemoteResults => (
        title: l.searchShowRemoteResultsLabel,
        helper: null,
        intents: l.settingsSearchKeywordsShowRemoteResults,
        options: null,
        section: l.interfaceSearchHeading,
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
        intents: l.settingsSearchKeywordsHapticsLikes,
        options: null,
        section: null,
      ),
      notificationsBackOnline => (
        title: l.notificationsBackOnlineTitle,
        helper: l.notificationsBackOnlineSubtitle,
        intents: null,
        options: null,
        section: null,
      ),
      notificationsAddedToQueue => (
        title: l.notificationsAddedToQueueTitle,
        helper: l.notificationsAddedToQueueSubtitle,
        intents: null,
        options: null,
        section: null,
      ),
      notificationsCastingTips => (
        title: l.notificationsCastingTipsTitle,
        helper: l.notificationsCastingTipsSubtitle,
        intents: null,
        options: null,
        section: null,
      ),
      notificationsDownloadQueued => (
        title: l.notificationsDownloadQueuedTitle,
        helper: l.notificationsDownloadQueuedSubtitle,
        intents: null,
        options: null,
        section: null,
      ),
      notificationsDownloadComplete => (
        title: l.notificationsDownloadCompleteTitle,
        helper: l.notificationsDownloadCompleteSubtitle,
        intents: null,
        options: null,
        section: null,
      ),
      notificationsDownloadFailed => (
        title: l.notificationsDownloadFailedTitle,
        helper: l.notificationsDownloadFailedSubtitle,
        intents: null,
        options: null,
        section: null,
      ),
      notificationsPlaylistCreated => (
        title: l.notificationsPlaylistCreatedTitle,
        helper: l.notificationsPlaylistCreatedSubtitle,
        intents: null,
        options: null,
        section: null,
      ),
      notificationsLookApplied => (
        title: l.notificationsLookAppliedTitle,
        helper: l.notificationsLookAppliedSubtitle,
        intents: null,
        options: null,
        section: null,
      ),
      notificationsUpdateAvailable => (
        title: l.notificationsUpdateAvailableTitle,
        helper: l.notificationsUpdateAvailableSubtitle,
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
      desktopNavbarStyle => (
        title: l.desktopNavbarStyleLabel,
        helper: l.desktopNavbarStyleSub,
        intents: l.settingsSearchKeywordsNavbar,
        options: [l.desktopNavbarStyleDefault, l.desktopNavbarStyleIcons],
        section: l.desktopNavbarSectionLabel,
      ),
      desktopNavbarAutohide => (
        title: l.desktopNavbarAutohideLabel,
        helper: l.desktopNavbarAutohideSub,
        intents: l.settingsSearchKeywordsNavbarAutohide,
        options: null,
        section: l.desktopNavbarSectionLabel,
      ),
      desktopPanelStyle => (
        title: l.desktopSidePanelStyleLabel,
        helper: l.desktopSidePanelStyleSub,
        intents: l.settingsSearchKeywordsSidePanelStyle,
        options: [
          l.desktopSidePanelStyleDocked,
          l.desktopSidePanelStyleFloating,
        ],
        section: l.desktopSidePanelSectionLabel,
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
        helper: desktop
            ? l.playbackSettingsCrossfadeEnableMeteredSubtitle
            : l.playbackSettingsCrossfadeEnableSubtitle,
        intents: l.settingsSearchKeywordsCrossfadeEnable,
        options: null,
        section: null,
      ),
      crossfadeMode => (
        title: l.playbackSettingsCrossfadeTypeLabel,
        helper: null,
        intents: null,
        options: [for (final (_, label) in crossfadeTypeOptions(l)) label],
        section: null,
      ),
      eqPreset => (
        title: l.eqPresetLabel,
        helper: null,
        intents: null,
        options: [l.eqFindInAutoEq],
        section: null,
      ),
      eqEdit => (
        title: l.eqEditPreset,
        helper: null,
        intents: l.settingsSearchKeywordsEqEdit,
        options: null,
        section: null,
      ),
      eqAutoHeadroom => (
        title: l.eqAutoHeadroom,
        helper: l.eqAutoHeadroomDescription,
        intents: l.settingsSearchKeywordsAutoHeadroom,
        options: null,
        section: l.eqOutput,
      ),
      eqResetFlat => (
        title: l.eqReset,
        helper: null,
        intents: l.settingsSearchKeywordsEqReset,
        options: null,
        section: l.eqOutput,
      ),
      downloadQuality => (
        title: l.downloadsSettingsQualityLabel,
        helper: null,
        intents: l.settingsSearchKeywordsDownloadQuality,
        options: [l.downloadsSettingsQualityAsk, l.downloadQualityOriginal],
        section: l.downloadsSettingsQualitySection,
      ),
      downloadFormat => (
        title: l.downloadsSettingsFormatLabel,
        helper: null,
        intents: l.settingsSearchKeywordsAudioFormat,
        options: [
          for (final f in kDownloadFormatOptions) downloadFormatLabel(f),
        ],
        section: l.downloadsSettingsQualitySection,
      ),
      autoDownloadLiked => (
        title: l.cacheSettingsAutoDownloadStarred,
        helper: l.cacheSettingsAutoDownloadStarredSub,
        intents: l.settingsSearchKeywordsAutoDownloadLiked,
        options: null,
        section: l.downloadsSettingsAutomaticSection,
      ),
      wifiOnlyDownloads => (
        title: l.cacheSettingsWifiOnlyDownloads,
        helper: l.cacheSettingsWifiOnlyDownloadsSub,
        intents: l.settingsSearchKeywordsWifiOnlyDownloads,
        options: null,
        section: l.downloadsSettingsAutomaticSection,
      ),
      downloadsAdvanced => (
        title: l.downloadsSettingsAdvancedTitle,
        helper: null,
        intents: l.settingsSearchKeywordsDownloadsAdvanced,
        options: null,
        section: null,
      ),
      concurrentDownloads => (
        title: l.downloadsSettingsConcurrentTitle,
        helper: null,
        intents: l.settingsSearchKeywordsConcurrentDownloads,
        options: null,
        section: null,
      ),
      customFolder => (
        title: l.downloadsCustomFolderTitle,
        helper: l.downloadsCustomFolderSubtitle,
        intents: l.settingsSearchKeywordsCustomFolder,
        options: null,
        section: null,
      ),
      chooseFolder => (
        title: l.downloadsCustomFolderChooseAction,
        helper: null,
        intents: l.settingsSearchKeywordsCustomFolder,
        options: null,
        section: null,
      ),
      rescanDownloads => (
        title: l.downloadsRescanTitle,
        helper: l.downloadsRescanSubtitle,
        intents: l.settingsSearchKeywordsRescanDownloads,
        options: null,
        section: null,
      ),
      manualMatching => (
        title: l.downloadsManualMatchingTitle,
        helper: null,
        intents: l.settingsSearchKeywordsManualMatching,
        options: null,
        section: null,
      ),
      removeAllDownloads => (
        title: l.cacheSettingsClearPermanent,
        helper: null,
        intents: l.settingsSearchKeywordsRemoveAllDownloads,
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
      SettingsPage.androidAuto => l.settingsAndroidAutoTitle,
      SettingsPage.notifications => l.notificationsSettingsTitle,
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
      SettingsPage.androidAuto => l.settingsSearchKeywordsAndroidAuto,
      SettingsPage.cache => l.settingsSearchKeywordsCache,
      SettingsPage.equalizer => l.settingsSearchKeywordsEqualizer,
      SettingsPage.notifications => l.settingsSearchKeywordsNotifications,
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
  bool phoneNav = true,
  bool playerMerge = true,
  bool desktop = false,
  bool casting = true,
  bool fastSeek = true,
  bool waveform = true,
  bool mobileData = true,
  bool customFolder = true,
  bool updateUi = true,
  bool remoteCatalogue = false,
  bool android = false,
  List<EqPreset> savedEqPresets = const <EqPreset>[],
}) {
  final key = <Object?>[
    l.localeName,
    touchDock,
    phoneNav,
    playerMerge,
    desktop,
    casting,
    fastSeek,
    waveform,
    mobileData,
    customFolder,
    updateUi,
    remoteCatalogue,
    android,
    for (final p in savedEqPresets) ...<Object?>[p.id, p.name],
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
        phoneNav: phoneNav,
        playerMerge: playerMerge,
        desktop: desktop,
        casting: casting,
        fastSeek: fastSeek,
        waveform: waveform,
        mobileData: mobileData,
        customFolder: customFolder,
        updateUi: updateUi,
        remoteCatalogue: remoteCatalogue,
        android: android,
      ))
        if (categories.where((c) => c.page == item.category).firstOrNull
            case final category?)
          () {
            final strings = item.strings(l, desktop: !mobileData);
            return SettingsSearchEntry(
              title: strings.title,
              icon: category.icon,
              item: item,
              path: item.path(l, desktop: !mobileData),
              keywords: strings.intents,
              helper: strings.helper,
              options: strings.options,
            );
          }(),
    // EQ presets, built in and saved: a hit lands on the Preset row and names
    // the preset. The cache key carries the saved presets' ids and names.
    if (categories.any((c) => c.page == SettingsPage.equalizer))
      for (final preset in <EqPreset>[...EqPreset.builtIns, ...savedEqPresets])
        SettingsSearchEntry(
          title: preset.name,
          icon: categories
              .firstWhere((c) => c.page == SettingsPage.equalizer)
              .icon,
          item: SettingsSearchItem.eqPreset,
          path: SettingsSearchItem.eqPreset.path(
            l,
            leaf: SettingsSearchItem.eqPreset.strings(l).title,
          ),
          opt: preset.id,
        ),
  ];
  _entriesCache = (key: key, entries: entries);
  return entries;
}

({List<Object?> key, List<SettingsSearchEntry> entries})? _entriesCache;

/// Whether the Android Auto row and page exist.
bool showsAndroidAutoRow(BuildContext context) =>
    defaultTargetPlatform == TargetPlatform.android &&
    !resolveAdaptiveContextFor(context).desktopRuntime;

/// Whether the Mini Player Style row exists: every touch layout with a dock
/// card reads it (phone and tablet); the desktop shell and the compact-wide
/// landscape strip ignore the setting.
bool showsMiniPlayerStyleRow(BuildContext context) {
  final adaptive = resolveAdaptiveContextFor(context);
  return !adaptive.useDesktopShell && !adaptive.useCompactWideLandscape;
}

/// Whether the Nav Bar Style, Nav Bar Labels and Hide on Scroll rows exist: only the phone
/// bottom-nav shell draws the styled bar (bottom-nav tablets keep theirs).
bool showsNavBarStyleRow(BuildContext context) {
  final adaptive = resolveAdaptiveContextFor(context);
  return adaptive.isPhoneFormFactor &&
      !adaptive.useDesktopShell &&
      !adaptive.useRailNavigation &&
      // The side strip hosts the navigation there: no bottom bar.
      adaptive.adaptiveShellMode != AdaptiveShellMode.sideStripNav;
}

/// Whether the nav bar and mini player merge into one floating object
/// (#1325, #1389): phone bottom-nav shell, Floating nav and a Floating
/// or Compact mini player. Player Separation exists only then, and the merged layout reads the
/// same gate.
bool showsPlayerSeparationRow(
  BuildContext context, {
  required String navBarStyle,
  required String miniPlayerStyle,
}) =>
    showsNavBarStyleRow(context) &&
    navBarStyle == 'floating' &&
    (miniPlayerStyle == 'floating' || miniPlayerStyle == 'compact');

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

/// The current value a result shows, for rows backed by [AppSettingsModel];
/// null for everything else (generated entries, sheets with dynamic labels).
/// Results never toggle: the value is read-only and the row opens its page.
/// It is the effective state: null while the row is gated away (crossfade
/// off for the type row) or locked by the active cast receiver.
// ponytail: a short list of rows whose value is one stored field; add a row
// when its label already exists on the page.
String? settingsSearchValue(
  SettingsSearchItem item,
  AppSettingsModel s,
  AppLocalizations l, {
  bool castNoCrossfade = false,
  bool castNoReplayGain = false,
}) {
  String onOff({required bool on}) =>
      on ? l.settingsSearchValueOn : l.settingsSearchValueOff;
  String? label(List<(String, String)> options, String value) =>
      options.where((o) => o.$1 == value).map((o) => o.$2).firstOrNull;
  return switch (item) {
    SettingsSearchItem.replayGain =>
      castNoReplayGain
          ? null
          : label(replayGainModeOptions(l), s.replayGainMode),
    SettingsSearchItem.themeMode => label(themeModeOptions(l), s.themeMode),
    SettingsSearchItem.crossfadeEnable =>
      castNoCrossfade ? null : onOff(on: s.crossfadeEnabled),
    SettingsSearchItem.crossfadeMode =>
      castNoCrossfade || !s.crossfadeEnabled
          ? null
          : label(crossfadeTypeOptions(l), s.crossfadeType),
    SettingsSearchItem.cachedPlayback => onOff(on: s.cachedPlaybackFirst),
    SettingsSearchItem.lyricWhileSeeking => onOff(on: s.lyricWhileSeeking),
    SettingsSearchItem.lyricFollowSeeking => onOff(on: s.lyricFollowSeeking),
    SettingsSearchItem.largeSeekTime => onOff(on: s.largeSeekTime),
    SettingsSearchItem.prefetchNext => onOff(on: s.prefetchNextOnMobileData),
    SettingsSearchItem.waveformSeekBar => label([
      ('always', l.appearanceWaveformModeOn),
      ('off', l.appearanceWaveformModeOff),
    ], s.waveformSeekBar),
    SettingsSearchItem.waveformStyle =>
      s.waveformSeekBar == 'off'
          ? null
          : label([
              ('bars', l.appearanceWaveformStyleBars),
              ('mirrored', l.appearanceWaveformStyleMirrored),
              ('smooth', l.appearanceWaveformStyleSmooth),
            ], s.waveformStyle),
    SettingsSearchItem.waveformShowHandle =>
      s.waveformSeekBar == 'off' ? null : onOff(on: s.waveformShowHandle),
    SettingsSearchItem.waveformDesktopBar => onOff(on: s.waveformDesktopBar),
    SettingsSearchItem.nowPlayingFullCover => onOff(on: s.nowPlayingFullCover),
    SettingsSearchItem.nowPlayingPushStatusBar => onOff(
      on: s.nowPlayingPushStatusBar,
    ),
    _ => null,
  };
}

/// Which field of an entry a token matched. Declared in tier order: a lower
/// tier is a stronger hit.
enum SettingsMatchField { title, intent, concept, helper, option, path }

/// Why an entry matched, for the result's why-line (rendered in SS1 P4).
class SettingsSearchWhy {
  const new(
    this.field,
    this.text,
    this.ranges, [
    this.typed = const <String>[],
  ]);

  final SettingsMatchField field;

  /// The matched intent or concept word, or the helper, option label, title
  /// or breadcrumb that held the typed words.
  final String text;

  /// Where the typed words sit in [text] (empty for compound matches).
  final List<TextRange> ranges;

  /// The typed words (filler dropped) that landed in [field]; the why-line of
  /// an intent or concept hit quotes these, since [text] is the related word.
  final List<String> typed;
}

class SettingsSearchHit {
  const new(this.entry, this.score, {this.keyword, this.why});

  final SettingsSearchEntry entry;
  final int score;

  /// The synonym a keyword-only hit matched, shown after the path.
  final String? keyword;

  /// The weakest field the query's words matched; null for a whole-query
  /// match (exact, prefix, contains or fuzzy on title, intents or path).
  final SettingsSearchWhy? why;

  /// The `opt` to open the page with: the entry's own sub-key, or the label
  /// of the sheet option the query matched (never an intent or concept word).
  String? get opt =>
      entry.opt ?? (why?.field == SettingsMatchField.option ? why!.text : null);
}

/// Per-language words of the matcher: filler words dropped from a query and
/// groups of related words. Parsed from the ARB once per locale.
class SettingsSearchLexicon {
  const new(this.stopWords, this.concepts);

  factory of(AppLocalizations l) {
    final cached = _cache;
    if (cached != null &&
        cached.stop == l.settingsSearchStopWords &&
        cached.concepts == l.settingsSearchConcepts) {
      return cached.lexicon;
    }
    final lexicon = SettingsSearchLexicon(
      normalizeSearchText(l.settingsSearchStopWords).split(' ').toSet(),
      [
        for (final group in l.settingsSearchConcepts.split('|'))
          normalizeSearchText(group).split(' '),
      ],
    );
    _cache = (
      stop: l.settingsSearchStopWords,
      concepts: l.settingsSearchConcepts,
      lexicon: lexicon,
    );
    return lexicon;
  }

  /// Searches with no stop words and no concepts.
  static const empty = SettingsSearchLexicon(<String>{}, <List<String>>[]);

  static ({String stop, String concepts, SettingsSearchLexicon lexicon})?
  _cache;

  final Set<String> stopWords;

  /// Groups of normalised words; a query word expands into its group.
  final List<List<String>> concepts;
}

/// One word of a field: normalised, stemmed, and where it sits in the field's
/// original text.
typedef _Word = ({String text, String stem, TextRange range});

class _Field {
  new(this.source) {
    for (final m in _wordRuns.allMatches(source)) {
      final text = normalizeSearchText(m[0]!);
      if (text.isEmpty) continue;
      words.add((
        text: text,
        stem: _stem(text),
        range: TextRange(start: m.start, end: m.end),
      ));
    }
    compact = words.map((w) => w.text).join();
    var offset = 0;
    for (final w in words) {
      wordStarts.add(offset);
      offset += w.text.length;
    }
  }

  final String source;
  final words = <_Word>[];

  /// The words joined without spaces, so "crossfade" finds "Cross-Fade".
  late final String compact;

  /// Where each word begins in [compact].
  final wordStarts = <int>{};

  /// Whether [q] is [compact] read from a word start, across at least one
  /// word break ("crossfade" in "Cross-Fade", never "nipla" in "Mini Player").
  bool spans(String q) {
    for (var i = compact.indexOf(q); i >= 0; i = compact.indexOf(q, i + 1)) {
      if (wordStarts.contains(i) && !words.any((w) => w.text.contains(q))) {
        return true;
      }
    }
    return false;
  }
}

class _Fields {
  new(SettingsSearchEntry e)
    : title = normalizeSearchText(e.title),
      keywords = e.keywords == null ? null : normalizeSearchText(e.keywords!),
      path = e.path == null ? null : normalizeSearchText(e.path!),
      titleWords = _Field(e.title),
      intentWords = e.keywords == null ? null : _Field(e.keywords!),
      helperWords = e.helper == null ? null : _Field(e.helper!),
      pathWords = e.path == null ? null : _Field(e.path!),
      optionWords = [for (final o in e.options ?? const <String>[]) _Field(o)],
      depth = e.item == null ? 0 : e.item!.depth;

  // Whole-query fields, scored by [searchFieldScore] as before.
  final String title;
  final String? keywords;
  final String? path;

  // Per-word fields for the cross-field token match.
  final _Field titleWords;
  final _Field? intentWords;
  final _Field? helperWords;
  final _Field? pathWords;
  final List<_Field> optionWords;
  final int depth;
}

final _wordRuns = RegExp(r'[\p{L}\p{N}\p{M}]+', unicode: true);

/// The normalised words and stems of every entry, computed once per entry
/// (the index is memoised), not per keystroke.
final _fieldsOf = Expando<_Fields>('settingsSearchFields');

/// English suffix stemming, applied to query and field words alike so only
/// both sides agreeing matters: ies/ier → y, ing, est, ed, er, ly, es, s, then
/// a final e. A suffix is cut only while three letters remain.
String _stem(String w) {
  String cut(String s, int n) => s.substring(0, s.length - n);
  var s = w;
  if (s.length >= 6 && s.endsWith('ier')) {
    s = '${cut(s, 3)}y';
  } else if (s.length >= 6 && s.endsWith('ies')) {
    s = '${cut(s, 3)}y';
  } else if (s.length >= 6 && s.endsWith('ing')) {
    s = cut(s, 3);
  } else if (s.length >= 6 && s.endsWith('est')) {
    s = cut(s, 3);
  } else if (s.length >= 5 && s.endsWith('ed')) {
    s = cut(s, 2);
  } else if (s.length >= 5 && s.endsWith('er')) {
    s = cut(s, 2);
  } else if (s.length >= 5 && s.endsWith('ly')) {
    s = cut(s, 2);
  } else if (s.length >= 5 &&
      s.endsWith('es') &&
      'sxz'.contains(s[s.length - 3])) {
    s = cut(s, 2);
  } else if (s.length >= 4 && s.endsWith('s') && !s.endsWith('ss')) {
    s = cut(s, 1);
  }
  return s.length > 3 && s.endsWith('e') ? cut(s, 1) : s;
}

/// Whether [a] and [b] are one insertion, deletion, substitution or adjacent
/// swap apart (or equal).
bool _withinOneEdit(String a, String b) {
  final d = a.length - b.length;
  if (d.abs() > 1) return false;
  var i = 0;
  while (i < a.length && i < b.length && a[i] == b[i]) {
    i++;
  }
  if (i == a.length && i == b.length) return true;
  if (d == 0) {
    return a.substring(i + 1) == b.substring(i + 1) ||
        (i + 1 < a.length &&
            a[i] == b[i + 1] &&
            a[i + 1] == b[i] &&
            a.substring(i + 2) == b.substring(i + 2));
  }
  final (long, short) = d > 0 ? (a, b) : (b, a);
  return long.substring(i + 1) == short.substring(i);
}

/// Match quality of [q] (with stem [qs]) in [field]: 0 the word, 1 its stem,
/// 2 a prefix, 3 a compound across words or one typo (5+ characters, same first
/// letter);
/// null when nothing matches. [word] is the matched word, when one is.
({int quality, _Word? word})? _matchToken(String q, String qs, _Field field) {
  ({int quality, _Word? word})? best;
  void offer(int quality, _Word? word) {
    if (best == null || quality < best!.quality) {
      best = (quality: quality, word: word);
    }
  }

  for (final w in field.words) {
    if (w.text == q) return (quality: 0, word: w);
    if (w.stem == qs) {
      offer(1, w);
    } else if (q.length >= 2 &&
        (w.text.startsWith(q) || (qs.length >= 4 && w.stem.startsWith(qs)))) {
      offer(2, w);
    } else if (q.length >= 5 &&
        q[0] == w.text[0] &&
        _withinOneEdit(q, w.text)) {
      offer(3, w);
    }
  }
  if (best == null && q.length >= 5 && field.spans(q)) {
    offer(3, null);
  }
  return best;
}

const _tierWeight = <SettingsMatchField, int>{
  SettingsMatchField.title: 0,
  SettingsMatchField.intent: 8,
  SettingsMatchField.concept: 16,
  SettingsMatchField.helper: 20,
  SettingsMatchField.option: 22,
  SettingsMatchField.path: 24,
};

/// Where the cross-field score starts: a whole-query exact (0), prefix (10) or
/// contains-in-title (20..40) match always ranks above it.
const _tokenBase = 30;

typedef _TokenHit = ({
  int cost,
  SettingsMatchField field,
  _Field source,
  _Word? word,
  String typed,
});

/// The best way [q] matches [f], or null: a direct hit in the title, intents,
/// helper, options or path, or a hit through a word of its concept group.
_TokenHit? _bestHit(String q, _Fields f, List<String> related) {
  final qs = _stem(q);
  _TokenHit? best;
  void offer(SettingsMatchField field, _Field? source, List<String> words) {
    if (source == null) return;
    for (final word in words) {
      final m = _matchToken(word, _stem(word), source);
      if (m == null) continue;
      final cost = _tierWeight[field]! + m.quality;
      if (best == null || cost < best!.cost) {
        best = (
          cost: cost,
          field: field,
          source: source,
          word: m.word,
          typed: q,
        );
      }
    }
  }

  final direct = [q];
  offer(SettingsMatchField.title, f.titleWords, direct);
  offer(SettingsMatchField.intent, f.intentWords, direct);
  if (related.isNotEmpty) {
    for (final source in [f.titleWords, f.intentWords, f.helperWords]) {
      offer(SettingsMatchField.concept, source, related);
    }
  }
  offer(SettingsMatchField.helper, f.helperWords, direct);
  for (final o in f.optionWords) {
    offer(SettingsMatchField.option, o, direct);
  }
  offer(SettingsMatchField.path, f.pathWords, direct);
  if (qs.isEmpty) return null;
  return best;
}

/// Entries matching [query], best first.
///
/// Each entry scores the better of two views. The whole query against the
/// title (+0), intents (+8) and path (+12) by [searchFieldScore], as before,
/// so exact and prefix names stay first and one missing letter still matches.
/// And the cross-field view: filler words of [lexicon] are dropped from a
/// query of two or more words, then every remaining word must hit some field
/// of the entry (title, intents, a related word of its concept group, helper,
/// sheet options, path), summing the tier of each hit: stems, prefixes,
/// compounds and one typo (words of 5+ characters) count as the word. A query
/// of filler words only matches nothing. Equal scores go to categories, then
/// the shallower entry, then the registry order.
// ponytail: English-only stems; other languages match whole words and
// prefixes. Edit distance is one edit, never two.
List<SettingsSearchHit> searchSettings(
  String query,
  List<SettingsSearchEntry> entries, {
  SettingsSearchLexicon lexicon = SettingsSearchLexicon.empty,
}) {
  final normalized = normalizeSearchText(query);
  if (normalized.isEmpty) return const <SettingsSearchHit>[];
  var words = normalized.split(' ');
  if (words.length > 1) {
    words = [
      for (final w in words)
        if (!lexicon.stopWords.contains(w)) w,
    ];
    if (words.isEmpty) return const <SettingsSearchHit>[];
  }
  final stripped = words.join(' ');
  // Whole-query views: the typed query, and the one without filler words.
  final views = <(String, List<String>)>[
    (normalized, normalized.split(' ')),
    if (stripped != normalized) (stripped, words),
  ];
  final related = <String, List<String>>{
    for (final w in words) w: _relatedWords(w, lexicon),
  };
  final hits = <SettingsSearchHit>[];
  final order = <SettingsSearchHit, int>{};
  for (final entry in entries) {
    final f = _fieldsOf[entry] ??= _Fields(entry);
    int? whole;
    bool? keywordsOnly;
    for (final (text, tokens) in views) {
      final title = searchFieldScore(f.title, text, tokens);
      final keywords = f.keywords == null
          ? null
          : searchFieldScore(f.keywords!, text, tokens);
      final path = f.path == null
          ? null
          : searchFieldScore(f.path!, text, tokens);
      for (final s in <int>[
        ?title,
        ?keywords == null ? null : keywords + 8,
        ?path == null ? null : path + 12,
      ]) {
        if (whole == null || s < whole) {
          whole = s;
          keywordsOnly = title == null && path == null;
        }
      }
    }
    var cross = 0;
    final tokenHits = <_TokenHit>[];
    for (final w in words) {
      final hit = _bestHit(w, f, related[w]!);
      if (hit == null) {
        tokenHits.clear();
        break;
      }
      cross += hit.cost;
      tokenHits.add(hit);
    }
    final crossScore = tokenHits.isEmpty ? null : _tokenBase + cross;
    if (whole == null && crossScore == null) continue;
    final useCross =
        crossScore != null && (whole == null || crossScore < whole);
    final why = useCross ? _why(tokenHits, normalized.split(' ')) : null;
    final score = useCross ? crossScore : whole!;
    hits.add(
      SettingsSearchHit(
        entry,
        score,
        keyword: switch (why?.field) {
          SettingsMatchField.intent || SettingsMatchField.concept => why!.text,
          _ when !useCross && keywordsOnly == true =>
            entry.keywords
                ?.split(' ')
                .where((k) => normalizeSearchText(k).contains(normalized))
                .firstOrNull,
          _ => null,
        },
        why: why,
      ),
    );
    order[hits.last] = hits.length - 1;
  }
  hits.sort((a, b) {
    final byScore = a.score.compareTo(b.score);
    if (byScore != 0) return byScore;
    final byDepth = _fieldsOf[a.entry]!.depth.compareTo(
      _fieldsOf[b.entry]!.depth,
    );
    return byDepth != 0 ? byDepth : order[a]! - order[b]!;
  });
  return hits;
}

/// Whether [query] is only filler words of [lexicon] ("how do i"). Such a
/// query finds nothing by design, so the screen suggests instead of saying
/// that nothing matched.
bool settingsQueryIsFiller(String query, SettingsSearchLexicon lexicon) {
  final words = normalizeSearchText(query).split(' ');
  return words.length > 1 && words.every(lexicon.stopWords.contains);
}

/// The other words of [word]'s concept group (empty if it has none).
List<String> _relatedWords(String word, SettingsSearchLexicon lexicon) {
  final stem = _stem(word);
  for (final group in lexicon.concepts) {
    if (group.any((g) => g == word || _stem(g) == stem)) {
      return [
        for (final g in group)
          if (g != word) g,
      ];
    }
  }
  return const <String>[];
}

/// The why-line of a cross-field hit: its weakest field, with the words of
/// every token that landed in that same text. The typed words are the span of
/// [query] from the first to the last of them, so filler between two matched
/// words stays in the quote.
SettingsSearchWhy _why(List<_TokenHit> hits, List<String> query) {
  final worst = hits.reduce((a, b) => b.cost > a.cost ? b : a);
  final intent =
      worst.field == SettingsMatchField.intent ||
      worst.field == SettingsMatchField.concept;
  return SettingsSearchWhy(
    worst.field,
    intent && worst.word != null ? worst.word!.text : worst.source.source,
    intent
        ? <TextRange>[]
        : [
            for (final h in hits)
              if (h.source == worst.source && h.word != null) h.word!.range,
          ],
    _typedSpan(query, [
      for (final h in hits)
        if (h.field == worst.field) h.typed,
    ]),
  );
}

List<String> _typedSpan(List<String> query, List<String> typed) {
  final from = query.indexOf(typed.first);
  final to = query.lastIndexOf(typed.last);
  return from >= 0 && to >= from ? query.sublist(from, to + 1) : typed;
}

typedef _LandingHint = ({
  SettingsSearchItem? gate,
  SettingsSearchItem row,
  bool device,
});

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
/// ("Turn on X to change Y") that the target shows with its tint. A
/// per-device cast option lands on Cast Devices with "Choose a device to
/// change Y"; an `opt` that only a choice sheet holds lands on the row, with
/// "Tap to choose Z" when the row's [SettingsSearchTarget.chooses] knows it.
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

  /// Set while the focus sits on a gate of [SettingsFocusScope.focus]
  /// ([gate]), or on Cast Devices for one of its per-device options
  /// ([device]).
  _LandingHint? _hint;

  /// The `opt` that no target carried, for the host row's choose hint.
  String? _droppedOpt;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  void _reset() {
    _item = widget.focus;
    _opt = widget.opt;
    _droppedOpt = null;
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
        _droppedOpt = _opt;
        _opt = null;
        _generation++;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _fallBack());
      return;
    }
    final next = item.gate ?? item.parent;
    if (next == null) return;
    setState(() {
      final row = _hint?.row ?? widget.focus ?? item;
      _hint = item.gate != null
          ? (gate: next, row: row, device: false)
          : next == SettingsSearchItem.castDevices
          ? (gate: null, row: row, device: true)
          : null;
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
  const new({
    required this.item,
    this.opt,
    this.chooses,
    required this.child,
    super.key,
  });

  final SettingsSearchItem item;
  final String? opt;

  /// For a row that opens a choice sheet: the label of the sheet option the
  /// scope's dropped `opt` names, or null when the sheet has no such option.
  final String? Function(String opt)? chooses;
  final Widget child;

  @override
  State<SettingsSearchTarget> createState() => _SettingsSearchTargetState();
}

class _SettingsSearchTargetState extends State<SettingsSearchTarget> {
  Timer? _timer;
  bool _lit = false;
  int? _seenGeneration;

  /// Why the focus landed here instead of on the row that was asked for.
  _LandingHint? _hint;

  /// The sheet option label this row was asked for, for its choose hint.
  String? _chosen;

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
        _chosen = null;
      }
      return;
    }
    _lit = true;
    _hint = scope._hint;
    final dropped = scope._droppedOpt;
    _chosen = dropped == null || _hint != null
        ? null
        : widget.chooses?.call(dropped);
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
    final chosen = _chosen;
    // Localizations are read only when a hint shows: a bare row needs none.
    final l = hint == null && chosen == null
        ? null
        : AppLocalizations.of(context)!;
    final hintText = l == null
        ? null
        : switch (hint) {
            (gate: final gate?, :final row, device: _) =>
              l.settingsSearchGateHint(
                gate.strings(l).title,
                row.strings(l).title,
              ),
            (gate: null, :final row, device: true) =>
              l.settingsSearchChooseDeviceHint(row.strings(l).title),
            _ => chosen == null ? null : l.settingsSearchChooseHint(chosen),
          };
    Widget child = widget.child;
    if (hintText != null) {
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
                        hintText,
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
