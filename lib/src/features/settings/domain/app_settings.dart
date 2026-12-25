import 'package:flutter/foundation.dart';
import 'package:navis/src/features/settings/domain/app_notice_category.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/features/settings/domain/auto_theme.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/features/settings/domain/night_schedule.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/features/settings/domain/now_playing_card_effect.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/theme/navis_corner_style.dart';

/// ReplayGain loudness preset; stored by [name]. An unknown stored value
/// (a profile written by a newer build) reads as [normal].
enum ReplayGainLoudness {
  quiet,
  normal,
  loud,
  custom;

  static ReplayGainLoudness parse(String? value) =>
      values.firstWhere((preset) => preset.name == value, orElse: () => normal);
}

/// Seconds between You Might Like auto-advances. Anything else stored (by
/// hand or an old diagnostics client) reads as the default.
const recommendationIntervalChoices = <int>[3, 5, 8, 12];
const defaultRecommendationIntervalSeconds = 8;

double sanitizeDesktopPlaybackVolume(double? value) {
  if (value == null || !value.isFinite) {
    return AppSettingsDao.defaultDesktopPlaybackVolume;
  }
  return value.clamp(0.0, 1.0);
}

double sanitizeDesktopLastAudibleVolume(double? value) {
  final normalized = sanitizeDesktopPlaybackVolume(value);
  if (normalized <= 0.001) {
    return AppSettingsDao.defaultDesktopPlaybackVolume;
  }
  return normalized;
}

@immutable
class AppSettingsModel {
  const new({
    required this.wifiMaxBitRate,
    required this.wifiFormat,
    required this.cellularMaxBitRate,
    required this.cellularFormat,
    this.cachedPlaybackFirst = false,
    required this.scrobbleEnabled,
    required this.gaplessEnabled,
    this.fastSeekingEnabled = true,
    this.lyricWhileSeeking = true,
    this.lyricFollowSeeking = true,
    this.largeSeekTime = true,
    this.prefetchNextOnMobileData = true,
    required this.skipSilenceEnabled,
    required this.showAlbumsPage,
    required this.showRadioPage,
    required this.showPlaylistsPage,
    this.playlistCreateOnServer = true,
    required this.showArtistsPage,
    required this.showLikedPage,
    this.showGenresPage = true,

    required this.wifiOnlyDownloads,
    required this.autoDownloadStarredOnWifi,
    required this.customDownloadFolderEnabled,
    required this.customDownloadFolderPath,
    required this.themeMode,
    this.colorStyle = 'neutral',
    this.oledForAuto = false,
    this.nightScheduleEnabled = false,
    this.nightScheduleStartMinutes = NightSchedule.defaultStartMinutes,
    this.nightScheduleEndMinutes = NightSchedule.defaultEndMinutes,
    this.autoThemeSource = AutoThemeSource.device,
    this.autoDarkStartMinutes = AutoThemeSource.defaultDarkStartMinutes,
    this.autoDarkEndMinutes = AutoThemeSource.defaultDarkEndMinutes,
    this.autoLooksEnabled = false,
    this.autoLightLookId,
    this.autoDarkLookId,
    this.autoLooksAppliedMode,
    this.flatSurfaces = false,
    this.flatAreas = const FlatAreas(),
    this.hapticsPrefs = const HapticsPrefs(),
    this.colorVividness = 0,
    this.surfaceDepthDark = 0,
    this.appearanceLooks = const [],
    this.selectedAppearanceLookId,
    this.appearanceLookBaseline,
    this.customColorPresets = const [],
    this.surfaceDepthLight = 0,
    this.surfaceTintLight = 0,
    this.surfaceTintDark = 0,
    this.controlColor = 'white',
    this.albumArtShade = false,
    this.albumArtColoredShade = false,
    required this.colorSchemeSeed,
    required this.appLocale,
    required this.crossfadeEnabled,
    required this.crossfadeDurationSeconds,
    required this.crossfadeType,
    this.nowPlayingBackground = NowPlayingBackground.artwork,
    this.keepTitleVersionVisible = true,
    this.cornerStyle = NavisCornerStyle.rounded,
    required this.dynamicAlbumColorEnabled,
    required this.updateCheckEnabled,
    required this.updateChannel,
    required this.syncIntervalMinutes,
    this.backgroundSyncUnmeteredOnly = true,
    required this.useLrclib,
    required this.legacyInstantMixEnabled,
    required this.replayGainMode,
    this.replayGainLoudness = ReplayGainLoudness.normal,
    required this.replayGainPreamp,
    this.replayGainUntaggedDb,
    required this.playbackSpeed,
    this.playbackPitchSemitones = 0,
    this.lockPitchToSpeed = false,
    this.playbackPresets = const [],
    this.selectedPlaybackPresetId,
    required this.albumGridDensity,
    this.gridArtworkSize = GridArtworkSize.auto,
    this.homeRecommendationsAutoAdvance = false,
    this.homeRecommendationsIntervalSeconds =
        defaultRecommendationIntervalSeconds,
    required this.coverArtShape,
    required this.nowPlayingArtShape,
    required this.miniPlayerArtShape,
    required this.artistCardShape,
    required this.artistViewMode,
    this.desktopFocusPlayerModeEnabled = false,
    this.desktopPlaybackVolume = AppSettingsDao.defaultDesktopPlaybackVolume,
    this.desktopLastAudibleVolume = AppSettingsDao.defaultDesktopPlaybackVolume,
    this.homeDensity = NavisDensity.comfortable,
    required this.homeSectionOrder,
    required this.homeSectionsHidden,
    required this.libraryPageOrder,
    this.androidAutoLayout,
    this.desktopNavbarStyle = 'compact',
    this.desktopNavbarAutohide = false,
    this.nowPlayingLayout = 'coverFirst',
    this.miniPlayerStyle = 'floating',
    this.navBarStyle = 'floating',
    this.playerSeparation = 'none',
    this.floatingNavLabels = 'labels',
    this.navHideOnScroll = false,
    this.showRemoteSearchResults = true,
    this.mutedNotices = const {AppNoticeCategory.downloadComplete},
    this.miniPlayerProgress = 'ring',
    this.desktopSidePanelOpen = false,
    this.desktopSidePanelTab = 'queue',
    this.desktopSidePanelStyle = 'docked',
    this.lyricsModeStyle = 'coverStays',
    this.waveformSeekBar = 'always',
    this.waveformStyle = 'bars',
    this.waveformShowHandle = false,
    this.waveformDesktopBar = false,
    this.nowPlayingTitleAlign = 'center',
    this.nowPlayingFullCover = false,
    this.nowPlayingCardEffect = NowPlayingCardEffect.shadow,
    this.nowPlayingPushStatusBar = false,
    this.queueEndStartAgain = true,
    this.albumQueueEnabled = true,
    this.matchFlowEnabled = false,
    this.likedQueueEnabled = true,
    this.lastFmApiKey,
    this.lastFmScrobblingEnabled = false,
    this.lastFmSessionConnected = false,
    this.listenBrainzScrobblingEnabled = false,
    this.listenBrainzTokenValid = false,
    this.listenBrainzUserName,
    this.externalIntegrationsEnabled = true,
    this.disabledIntegrations = '[]',
    this.integrationsNoticeDismissed = false,
    this.setupHighlightsSeen = const <String>{},
    this.setupHighlightsSeenRelease,
    this.setupCardDismissedRelease,
  });

  const new defaults()
    : wifiMaxBitRate = null,
      wifiFormat = null,
      cellularMaxBitRate = AppSettingsDao.defaultCellularBitRate,
      cellularFormat = AppSettingsDao.defaultCellularFormat,
      cachedPlaybackFirst = false,
      scrobbleEnabled = true,
      gaplessEnabled = true,
      fastSeekingEnabled = true,
      lyricWhileSeeking = true,
      lyricFollowSeeking = true,
      largeSeekTime = true,
      prefetchNextOnMobileData = true,
      skipSilenceEnabled = false,
      showAlbumsPage = true,
      showRadioPage = true,
      showPlaylistsPage = true,
      playlistCreateOnServer = true,
      showArtistsPage = true,
      showLikedPage = true,
      showGenresPage = true,

      wifiOnlyDownloads = true,
      autoDownloadStarredOnWifi = false,
      customDownloadFolderEnabled = false,
      customDownloadFolderPath = null,
      themeMode = 'dark',
      colorStyle = 'neutral',
      oledForAuto = false,
      nightScheduleEnabled = false,
      nightScheduleStartMinutes = NightSchedule.defaultStartMinutes,
      nightScheduleEndMinutes = NightSchedule.defaultEndMinutes,
      autoThemeSource = AutoThemeSource.device,
      autoDarkStartMinutes = AutoThemeSource.defaultDarkStartMinutes,
      autoDarkEndMinutes = AutoThemeSource.defaultDarkEndMinutes,
      autoLooksEnabled = false,
      autoLightLookId = null,
      autoDarkLookId = null,
      autoLooksAppliedMode = null,
      flatSurfaces = false,
      flatAreas = const FlatAreas(),
      hapticsPrefs = const HapticsPrefs(),
      colorVividness = 0,
      surfaceDepthDark = 0,
      appearanceLooks = const [],
      selectedAppearanceLookId = null,
      appearanceLookBaseline = null,
      customColorPresets = const [],
      surfaceDepthLight = 0,
      surfaceTintLight = 0,
      surfaceTintDark = 0,
      controlColor = 'white',
      albumArtShade = false,
      albumArtColoredShade = false,
      colorSchemeSeed = null,
      appLocale = null,
      crossfadeEnabled = false,
      crossfadeDurationSeconds = 5,
      crossfadeType = 'normal',
      nowPlayingBackground = NowPlayingBackground.artwork,
      keepTitleVersionVisible = true,
      cornerStyle = NavisCornerStyle.rounded,
      dynamicAlbumColorEnabled = false,
      updateCheckEnabled = true,
      updateChannel = 'stable',
      syncIntervalMinutes = 60,
      backgroundSyncUnmeteredOnly = true,
      useLrclib = true,
      legacyInstantMixEnabled = false,
      replayGainMode = 'smart',
      replayGainLoudness = ReplayGainLoudness.normal,
      replayGainPreamp = 0.0,
      replayGainUntaggedDb = null,
      playbackSpeed = 1.0,
      playbackPitchSemitones = 0,
      lockPitchToSpeed = false,
      playbackPresets = const [],
      selectedPlaybackPresetId = null,
      albumGridDensity = null,
      gridArtworkSize = GridArtworkSize.auto,
      homeRecommendationsAutoAdvance = false,
      homeRecommendationsIntervalSeconds = defaultRecommendationIntervalSeconds,
      coverArtShape = 'rounded',
      nowPlayingArtShape = 'rounded',
      miniPlayerArtShape = 'rounded',
      artistCardShape = 'circle',
      artistViewMode = 'grid',
      desktopFocusPlayerModeEnabled = false,
      desktopPlaybackVolume = AppSettingsDao.defaultDesktopPlaybackVolume,
      desktopLastAudibleVolume = AppSettingsDao.defaultDesktopPlaybackVolume,
      homeDensity = NavisDensity.comfortable,
      homeSectionOrder = null,
      homeSectionsHidden = null,
      libraryPageOrder = null,
      androidAutoLayout = null,
      desktopNavbarStyle = 'compact',
      desktopNavbarAutohide = false,
      nowPlayingLayout = 'coverFirst',
      miniPlayerStyle = 'floating',
      navBarStyle = 'floating',
      playerSeparation = 'none',
      floatingNavLabels = 'labels',
      navHideOnScroll = false,
      showRemoteSearchResults = true,
      mutedNotices = const {AppNoticeCategory.downloadComplete},
      miniPlayerProgress = 'ring',
      desktopSidePanelOpen = false,
      desktopSidePanelTab = 'queue',
      desktopSidePanelStyle = 'docked',
      lyricsModeStyle = 'coverStays',
      waveformSeekBar = 'always',
      waveformStyle = 'bars',
      waveformShowHandle = false,
      waveformDesktopBar = false,
      nowPlayingTitleAlign = 'center',
      nowPlayingFullCover = false,
      nowPlayingCardEffect = NowPlayingCardEffect.shadow,
      nowPlayingPushStatusBar = false,
      queueEndStartAgain = true,
      albumQueueEnabled = true,
      matchFlowEnabled = false,
      likedQueueEnabled = true,
      lastFmApiKey = null,
      lastFmScrobblingEnabled = false,
      lastFmSessionConnected = false,
      listenBrainzScrobblingEnabled = false,
      listenBrainzTokenValid = false,
      listenBrainzUserName = null,
      externalIntegrationsEnabled = true,
      disabledIntegrations = '[]',
      integrationsNoticeDismissed = false,
      setupHighlightsSeen = const <String>{},
      setupHighlightsSeenRelease = null,
      setupCardDismissedRelease = null;

  final int? wifiMaxBitRate;
  final String? wifiFormat;
  final int? cellularMaxBitRate;
  final String? cellularFormat;
  final bool cachedPlaybackFirst;
  final bool scrobbleEnabled;
  final bool gaplessEnabled;
  final bool fastSeekingEnabled;

  /// Shows the synced lyric line while the seek bar is dragged (#1422).
  final bool lyricWhileSeeking;
  final bool lyricFollowSeeking;
  final bool largeSeekTime;
  final bool prefetchNextOnMobileData;
  // Compatibility-only persisted field retained to keep schema upgrades safe.
  // Runtime playback behavior intentionally does not consume this setting.
  final bool skipSilenceEnabled;
  final bool showAlbumsPage;
  final bool showRadioPage;
  final bool showPlaylistsPage;
  final bool playlistCreateOnServer;
  final bool showArtistsPage;
  final bool showLikedPage;
  final bool showGenresPage;

  final bool wifiOnlyDownloads;
  final bool autoDownloadStarredOnWifi;
  final bool customDownloadFolderEnabled;
  final String? customDownloadFolderPath;
  final String themeMode;
  final String colorStyle;
  final bool oledForAuto;
  final bool nightScheduleEnabled;
  final int nightScheduleStartMinutes;
  final int nightScheduleEndMinutes;
  final String autoThemeSource;
  final int autoDarkStartMinutes;
  final int autoDarkEndMinutes;
  final bool autoLooksEnabled;
  final String? autoLightLookId;
  final String? autoDarkLookId;
  final String? autoLooksAppliedMode;
  final bool flatSurfaces;
  final FlatAreas flatAreas;

  /// The Haptics master switch and category choices.
  final HapticsPrefs hapticsPrefs;
  final int colorVividness;
  final int surfaceDepthDark;
  final List<AppearanceLook> appearanceLooks;
  final String? selectedAppearanceLookId;
  final AppearanceLookBaseline? appearanceLookBaseline;
  final List<int> customColorPresets;
  final int surfaceDepthLight;
  final int surfaceTintLight;
  final int surfaceTintDark;
  final String controlColor;
  ColorTuning get colorTuning => ColorTuning(
    vividness: colorVividness,
    lightDepth: surfaceDepthLight,
    darkDepth: surfaceDepthDark,
    lightTint: surfaceTintLight,
    darkTint: surfaceTintDark,
    controls: NavisControlColor.parse(controlColor),
  );

  final bool albumArtShade;
  final bool albumArtColoredShade;
  final int? colorSchemeSeed;
  final String? appLocale;
  final bool crossfadeEnabled;
  final int crossfadeDurationSeconds;
  final String crossfadeType;
  final NowPlayingBackground nowPlayingBackground;

  final bool keepTitleVersionVisible;
  final NavisCornerStyle cornerStyle;

  final bool dynamicAlbumColorEnabled;
  final bool updateCheckEnabled;
  final String updateChannel;
  final int syncIntervalMinutes;

  /// When true, automatic/background library sync waits for an unmetered
  /// network. Metered connections may still run a hard probe and interactive
  /// hydration.
  final bool backgroundSyncUnmeteredOnly;
  final bool useLrclib;
  final bool legacyInstantMixEnabled;

  /// ReplayGain mode: 'off', 'track', 'album' or 'smart'.
  final String replayGainMode;

  /// ReplayGain loudness preset; Custom uses [replayGainPreamp].
  final ReplayGainLoudness replayGainLoudness;

  /// ReplayGain pre-amp adjustment in dB (-6.0 to +6.0).
  final double replayGainPreamp;

  /// Level in dB (-15 to 0) for songs without ReplayGain data; null means
  /// Automatic (the library's median tagged gain).
  final double? replayGainUntaggedDb;

  /// Playback speed multiplier.
  final double playbackSpeed;
  final double playbackPitchSemitones;
  final bool lockPitchToSpeed;
  final List<PlaybackPreset> playbackPresets;
  final String? selectedPlaybackPresetId;

  /// Album grid column count override. Null = auto-compute from screen width.
  final int? albumGridDensity;

  final GridArtworkSize gridArtworkSize;
  final bool homeRecommendationsAutoAdvance;
  final int homeRecommendationsIntervalSeconds;

  /// Shape preset for cover art in library/carousel cards: 'square', 'rounded', or 'circle'.
  final String coverArtShape;

  /// Shape preset for the Now Playing album art: 'square', 'rounded', or 'circle'.
  final String nowPlayingArtShape;

  /// Shape preset for the mini player's cover and card: 'square', 'rounded', or 'circle'.
  final String miniPlayerArtShape;

  /// Shape preset for artist cards: 'square', 'rounded', or 'circle'.
  final String artistCardShape;

  /// Artist view layout: 'list' or 'grid'.
  final String artistViewMode;

  /// When true on desktop runtime, the app launches in compact focus mode.
  final bool desktopFocusPlayerModeEnabled;

  /// Navis playback volume restored by desktop clients.
  final double desktopPlaybackVolume;

  /// Last non-muted desktop volume restored by the mute toggle.
  final double desktopLastAudibleVolume;

  /// Density now covers Home and lists; the legacy storage name is retained.
  final NavisDensity homeDensity;

  NavisDensity get density => homeDensity;

  /// Ordered list of home section IDs, or null for default order.
  final List<String>? homeSectionOrder;

  /// List of hidden home section IDs, or null meaning none hidden.
  final List<String>? homeSectionsHidden;

  /// Ordered list of library page IDs, or null for default order.
  final List<String>? libraryPageOrder;

  /// JSON read by `AndroidAutoLayout.decode`; null is the default.
  final String? androidAutoLayout;

  /// Desktop navigation sidebar style: 'compact' (Default) or 'icons'; a stored
  /// 'comfortable' (the retired Large style) reads as Default.
  final String desktopNavbarStyle;

  /// When true on desktop, the navigation sidebar autohides.
  final bool desktopNavbarAutohide;

  /// Now Playing layouts, default first: Modern (stored as `coverFirst`, its
  /// name before 1.6), Classic, Cover with What's Next. Strings, not an enum,
  /// until a screen switches on them. The retired Just the Music
  /// (`justTheMusic`) is not listed, so a stored one reads as the default.
  static const nowPlayingLayouts = ['coverFirst', 'classic', 'upNext'];

  /// Mini player styles, default first. Docked Compact left the choice in
  /// 1.6; [miniPlayerStyleFromStored] maps it.
  static const miniPlayerStyles = ['floating', 'compact', 'docked'];

  /// A stored or Look mini player style: the retired `dockedCompact` reads as
  /// `compact`, an unknown key as `floating`.
  static String miniPlayerStyleFromStored(Object? key) => switch (key) {
    'dockedCompact' => 'compact',
    final String s when miniPlayerStyles.contains(s) => s,
    _ => miniPlayerStyles.first,
  };

  /// The mini player style to draw. The Docked strip looks incomplete over the
  /// Floating nav bar, so where that bar is in use ([phoneNavBar], the phone
  /// bottom-nav shell) a Docked choice draws Floating. Storage keeps the
  /// choice: tablets and desktop have no Nav Bar Style and still draw it.
  String miniPlayerStyleFor({required bool phoneNavBar}) =>
      phoneNavBar && navBarStyle == 'floating' && miniPlayerStyle == 'docked'
      ? miniPlayerStyles.first
      : miniPlayerStyle;

  /// Phone nav bar styles, default first: Floating, Docked.
  static const navBarStyles = ['floating', 'docked'];

  /// How the merged nav bar and mini player separate their two rows (only
  /// where the merge holds), default first: None, Divider, Plate.
  static const playerSeparations = ['none', 'divider', 'plate'];

  /// Phone nav bar label modes (both styles), default first: Labels, Icon
  /// Only, Classic (a label under the current page only).
  static const floatingNavLabelModes = ['labels', 'icons', 'classic'];

  /// Mini player progress displays, default first: Ring around Play, Edge
  /// Line, Fill, Cover Ring, Off.
  static const miniPlayerProgressStyles = [
    'ring',
    'edgeLine',
    'fill',
    'coverRing',
    'off',
  ];

  /// Desktop side panel tabs, default first (desktop lyrics is a mode, not a
  /// tab).
  static const desktopSidePanelTabs = ['queue', 'info'];

  /// Desktop side panel styles, default first: docked beside the page from
  /// 1200 px, or floating over it.
  static const desktopSidePanelStyles = ['docked', 'floating'];

  /// Lyrics mode styles on desktop, default first: the cover stays beside the
  /// lyrics, or the lyrics fill the stage over the artwork.
  static const lyricsModeStyles = ['coverStays', 'immersive'];
  static const waveformSeekBarModes = ['always', 'off'];
  static const waveformStyles = ['bars', 'mirrored', 'smooth'];

  /// Phone Now Playing title alignment, default first: centred, or 'start'
  /// (shown as Aligned: each line at the edge of its own script).
  static const nowPlayingTitleAligns = ['center', 'start'];

  /// One of [nowPlayingLayouts].
  final String nowPlayingLayout;

  /// One of [miniPlayerStyles].
  final String miniPlayerStyle;

  /// One of [navBarStyles].
  final String navBarStyle;

  /// One of [playerSeparations].
  final String playerSeparation;

  /// One of [floatingNavLabelModes]: the Labels mode of the phone nav bar, for
  /// both styles (the name predates Docked).
  final String floatingNavLabels;

  /// Hide the phone nav bar while scrolling down.
  final bool navHideOnScroll;

  /// Search shows the server's remote-catalogue results.
  final bool showRemoteSearchResults;

  /// Notice categories that stay silent (Settings > Notifications).
  final Set<AppNoticeCategory> mutedNotices;

  /// The stored comma-separated names as categories; unknown names ignored.
  static Set<AppNoticeCategory> mutedNoticesFromStored(String stored) => {
    for (final category in AppNoticeCategory.values)
      if (stored.split(',').contains(category.name)) category,
  };

  static String mutedNoticesToStored(Set<AppNoticeCategory> muted) => [
    for (final c in AppNoticeCategory.values)
      if (muted.contains(c)) c.name,
  ].join(',');

  /// One of [miniPlayerProgressStyles].
  final String miniPlayerProgress;

  /// Whether the desktop side panel is open; independent of its tab.
  final bool desktopSidePanelOpen;

  /// One of [desktopSidePanelTabs].
  final String desktopSidePanelTab;

  /// One of [desktopSidePanelStyles].
  final String desktopSidePanelStyle;

  /// One of [lyricsModeStyles].
  final String lyricsModeStyle;

  /// One of [waveformSeekBarModes].
  final String waveformSeekBar;

  /// One of [waveformStyles]. The only waveform setting a Look carries.
  final String waveformStyle;
  final bool waveformShowHandle;

  /// The waveform in the desktop bottom player bar.
  final bool waveformDesktopBar;

  /// One of [nowPlayingTitleAligns].
  final String nowPlayingTitleAlign;

  /// Modern layout: the cover as a full square card in the band (#1380).
  final bool nowPlayingFullCover;

  /// What the Full Cover card casts behind itself.
  final NowPlayingCardEffect nowPlayingCardEffect;

  /// Modern layout: the band starts below the status bar (#1380).
  final bool nowPlayingPushStatusBar;

  /// "When the queue ends": true starts new queues on Repeat All, false on
  /// Repeat Off.
  final bool queueEndStartAgain;

  /// When true, tapping a track in an album queues the full album and starts
  /// at the selected track instead of queuing only that track.
  final bool albumQueueEnabled;

  /// When true, user queue actions expand configured Match Flows.
  final bool matchFlowEnabled;

  /// When true (and [albumQueueEnabled] is also true), tapping a track on the
  /// Liked page queues all liked songs and starts at the selected track.
  final bool likedQueueEnabled;

  /// User-provided Last.fm API key. Null when not configured.
  /// Ignored at runtime if a local development define (NAVIS_LASTFM_API_KEY) is set.
  final String? lastFmApiKey;

  /// Deprecated compatibility flag. Last.fm scrobble dispatch was removed.
  final bool lastFmScrobblingEnabled;

  /// Deprecated compatibility flag. Last.fm session auth was removed.
  final bool lastFmSessionConnected;

  /// Enables ListenBrainz scrobble dispatch.
  final bool listenBrainzScrobblingEnabled;

  /// Whether the stored ListenBrainz token has validated successfully.
  final bool listenBrainzTokenValid;

  /// MusicBrainz username returned by ListenBrainz token validation.
  final String? listenBrainzUserName;

  /// The "Online services" master switch. Read-only here: the full-row save
  /// never writes it; the integration-policy DAO writers do.
  final bool externalIntegrationsEnabled;

  /// Raw JSON list of disabled service and feature keys without a column of
  /// their own. Kept raw so selectors compare cheaply; parse it with
  /// `parseDisabledIntegrationKeys`. Read-only here, like
  /// [externalIntegrationsEnabled].
  final String disabledIntegrations;

  /// Whether the one-time Integrations notice on Home was dismissed.
  final bool integrationsNoticeDismissed;

  /// Setup highlight storage keys already shown, written only via targeted writes.
  final Set<String> setupHighlightsSeen;

  /// Latest setup highlight release acknowledged by Finish (or first-run Skip).
  ///
  /// Written only through targeted writers, never by a full settings save.
  final String? setupHighlightsSeenRelease;

  /// Latest setup highlight release whose Home card was dismissed.
  ///
  /// Dismissal does not acknowledge the setup highlights themselves.
  final String? setupCardDismissedRelease;

  AppSettingsModel copyWith({
    int? wifiMaxBitRate,
    String? wifiFormat,
    int? cellularMaxBitRate,
    String? cellularFormat,
    bool? cachedPlaybackFirst,
    bool? scrobbleEnabled,
    bool? gaplessEnabled,
    bool? fastSeekingEnabled,
    bool? lyricWhileSeeking,
    bool? lyricFollowSeeking,
    bool? largeSeekTime,
    bool? prefetchNextOnMobileData,
    bool? skipSilenceEnabled,
    bool? showAlbumsPage,
    bool? showRadioPage,
    bool? showPlaylistsPage,
    bool? playlistCreateOnServer,
    bool? showArtistsPage,
    bool? showLikedPage,
    bool? showGenresPage,

    bool? wifiOnlyDownloads,
    bool? autoDownloadStarredOnWifi,
    bool? customDownloadFolderEnabled,
    String? customDownloadFolderPath,
    String? themeMode,
    String? colorStyle,
    bool? oledForAuto,
    bool? nightScheduleEnabled,
    int? nightScheduleStartMinutes,
    int? nightScheduleEndMinutes,
    String? autoThemeSource,
    bool? autoLooksEnabled,
    String? autoLightLookId,
    String? autoDarkLookId,
    String? autoLooksAppliedMode,
    int? autoDarkStartMinutes,
    int? autoDarkEndMinutes,
    bool? flatSurfaces,
    FlatAreas? flatAreas,
    HapticsPrefs? hapticsPrefs,
    int? colorVividness,
    int? surfaceDepthDark,
    List<AppearanceLook>? appearanceLooks,
    String? selectedAppearanceLookId,
    bool clearSelectedAppearanceLookId = false,
    AppearanceLookBaseline? appearanceLookBaseline,
    List<int>? customColorPresets,
    int? surfaceDepthLight,
    int? surfaceTintLight,
    int? surfaceTintDark,
    String? controlColor,
    bool? albumArtShade,
    bool? albumArtColoredShade,
    int? colorSchemeSeed,
    String? appLocale,
    bool? crossfadeEnabled,
    int? crossfadeDurationSeconds,
    String? crossfadeType,
    NowPlayingBackground? nowPlayingBackground,
    bool? keepTitleVersionVisible,
    NavisCornerStyle? cornerStyle,
    bool? dynamicAlbumColorEnabled,
    bool? updateCheckEnabled,
    String? updateChannel,
    int? syncIntervalMinutes,
    bool? backgroundSyncUnmeteredOnly,
    bool? useLrclib,
    bool? legacyInstantMixEnabled,
    String? replayGainMode,
    ReplayGainLoudness? replayGainLoudness,
    double? replayGainPreamp,
    double? replayGainUntaggedDb,
    bool clearReplayGainUntaggedDb = false,
    double? playbackSpeed,
    double? playbackPitchSemitones,
    bool? lockPitchToSpeed,
    List<PlaybackPreset>? playbackPresets,
    String? selectedPlaybackPresetId,
    bool clearSelectedPlaybackPresetId = false,
    int? albumGridDensity,
    GridArtworkSize? gridArtworkSize,
    bool? homeRecommendationsAutoAdvance,
    int? homeRecommendationsIntervalSeconds,
    String? coverArtShape,
    String? nowPlayingArtShape,
    String? miniPlayerArtShape,
    String? artistCardShape,
    String? artistViewMode,
    bool? desktopFocusPlayerModeEnabled,
    double? desktopPlaybackVolume,
    double? desktopLastAudibleVolume,
    NavisDensity? homeDensity,
    NavisDensity? density,
    List<String>? homeSectionOrder,
    List<String>? homeSectionsHidden,
    List<String>? libraryPageOrder,
    String? androidAutoLayout,
    bool clearAndroidAutoLayout = false,
    String? desktopNavbarStyle,
    bool? desktopNavbarAutohide,
    String? nowPlayingLayout,
    String? miniPlayerStyle,
    String? navBarStyle,
    String? playerSeparation,
    String? floatingNavLabels,
    bool? navHideOnScroll,
    bool? showRemoteSearchResults,
    Set<AppNoticeCategory>? mutedNotices,
    String? miniPlayerProgress,
    bool? desktopSidePanelOpen,
    String? desktopSidePanelTab,
    String? desktopSidePanelStyle,
    String? lyricsModeStyle,
    String? waveformSeekBar,
    String? waveformStyle,
    bool? waveformShowHandle,
    bool? waveformDesktopBar,
    String? nowPlayingTitleAlign,
    bool? nowPlayingFullCover,
    NowPlayingCardEffect? nowPlayingCardEffect,
    bool? nowPlayingPushStatusBar,
    bool? queueEndStartAgain,
    bool? albumQueueEnabled,
    bool? matchFlowEnabled,
    bool? likedQueueEnabled,
    String? lastFmApiKey,
    bool? lastFmScrobblingEnabled,
    bool? lastFmSessionConnected,
    bool? listenBrainzScrobblingEnabled,
    bool? listenBrainzTokenValid,
    String? listenBrainzUserName,
    bool? externalIntegrationsEnabled,
    String? disabledIntegrations,
    bool? integrationsNoticeDismissed,
    Set<String>? setupHighlightsSeen,
    String? setupHighlightsSeenRelease,
    String? setupCardDismissedRelease,
    bool clearSetupHighlightsSeenRelease = false,
    bool clearSetupCardDismissedRelease = false,
    bool clearWifiBitRate = false,
    bool clearWifiFormat = false,
    bool clearCellularBitRate = false,
    bool clearCellularFormat = false,
    bool clearColorSchemeSeed = false,
    bool clearAppLocale = false,
    bool clearCustomDownloadFolderPath = false,
    bool clearAlbumGridDensity = false,
    bool clearHomeSectionOrder = false,
    bool clearHomeSectionsHidden = false,
    bool clearLibraryPageOrder = false,
    bool clearLastFmApiKey = false,
    bool clearListenBrainzUserName = false,
  }) {
    return AppSettingsModel(
      wifiMaxBitRate: clearWifiBitRate
          ? null
          : wifiMaxBitRate ?? this.wifiMaxBitRate,
      wifiFormat: clearWifiFormat ? null : wifiFormat ?? this.wifiFormat,
      cellularMaxBitRate: clearCellularBitRate
          ? null
          : cellularMaxBitRate ?? this.cellularMaxBitRate,
      cellularFormat: clearCellularFormat
          ? null
          : cellularFormat ?? this.cellularFormat,
      cachedPlaybackFirst: cachedPlaybackFirst ?? this.cachedPlaybackFirst,
      scrobbleEnabled: scrobbleEnabled ?? this.scrobbleEnabled,
      gaplessEnabled: gaplessEnabled ?? this.gaplessEnabled,
      fastSeekingEnabled: fastSeekingEnabled ?? this.fastSeekingEnabled,
      lyricWhileSeeking: lyricWhileSeeking ?? this.lyricWhileSeeking,
      lyricFollowSeeking: lyricFollowSeeking ?? this.lyricFollowSeeking,
      largeSeekTime: largeSeekTime ?? this.largeSeekTime,
      prefetchNextOnMobileData:
          prefetchNextOnMobileData ?? this.prefetchNextOnMobileData,
      skipSilenceEnabled: skipSilenceEnabled ?? this.skipSilenceEnabled,
      showAlbumsPage: showAlbumsPage ?? this.showAlbumsPage,
      showRadioPage: showRadioPage ?? this.showRadioPage,
      showPlaylistsPage: showPlaylistsPage ?? this.showPlaylistsPage,
      playlistCreateOnServer:
          playlistCreateOnServer ?? this.playlistCreateOnServer,
      showArtistsPage: showArtistsPage ?? this.showArtistsPage,
      showLikedPage: showLikedPage ?? this.showLikedPage,
      showGenresPage: showGenresPage ?? this.showGenresPage,

      wifiOnlyDownloads: wifiOnlyDownloads ?? this.wifiOnlyDownloads,
      autoDownloadStarredOnWifi:
          autoDownloadStarredOnWifi ?? this.autoDownloadStarredOnWifi,
      customDownloadFolderEnabled:
          customDownloadFolderEnabled ?? this.customDownloadFolderEnabled,
      customDownloadFolderPath: clearCustomDownloadFolderPath
          ? null
          : customDownloadFolderPath ?? this.customDownloadFolderPath,
      themeMode: themeMode ?? this.themeMode,
      colorStyle: colorStyle ?? this.colorStyle,
      oledForAuto: oledForAuto ?? this.oledForAuto,
      nightScheduleEnabled: nightScheduleEnabled ?? this.nightScheduleEnabled,
      nightScheduleStartMinutes:
          nightScheduleStartMinutes ?? this.nightScheduleStartMinutes,
      nightScheduleEndMinutes:
          nightScheduleEndMinutes ?? this.nightScheduleEndMinutes,
      autoThemeSource: autoThemeSource ?? this.autoThemeSource,
      autoDarkStartMinutes: autoDarkStartMinutes ?? this.autoDarkStartMinutes,
      autoDarkEndMinutes: autoDarkEndMinutes ?? this.autoDarkEndMinutes,
      autoLooksEnabled: autoLooksEnabled ?? this.autoLooksEnabled,
      autoLightLookId: autoLightLookId ?? this.autoLightLookId,
      autoDarkLookId: autoDarkLookId ?? this.autoDarkLookId,
      autoLooksAppliedMode: autoLooksAppliedMode ?? this.autoLooksAppliedMode,
      flatSurfaces: flatSurfaces ?? this.flatSurfaces,
      flatAreas: flatAreas ?? this.flatAreas,
      hapticsPrefs: hapticsPrefs ?? this.hapticsPrefs,
      colorVividness: colorVividness ?? this.colorVividness,
      surfaceDepthDark: surfaceDepthDark ?? this.surfaceDepthDark,
      appearanceLooks: appearanceLooks ?? this.appearanceLooks,
      selectedAppearanceLookId: clearSelectedAppearanceLookId
          ? null
          : selectedAppearanceLookId ?? this.selectedAppearanceLookId,
      appearanceLookBaseline:
          appearanceLookBaseline ?? this.appearanceLookBaseline,
      customColorPresets: customColorPresets ?? this.customColorPresets,
      surfaceDepthLight: surfaceDepthLight ?? this.surfaceDepthLight,
      surfaceTintLight: surfaceTintLight ?? this.surfaceTintLight,
      surfaceTintDark: surfaceTintDark ?? this.surfaceTintDark,
      controlColor: controlColor ?? this.controlColor,
      albumArtShade: albumArtShade ?? this.albumArtShade,
      albumArtColoredShade: albumArtColoredShade ?? this.albumArtColoredShade,
      colorSchemeSeed: clearColorSchemeSeed
          ? null
          : colorSchemeSeed ?? this.colorSchemeSeed,
      appLocale: clearAppLocale ? null : appLocale ?? this.appLocale,
      crossfadeEnabled: crossfadeEnabled ?? this.crossfadeEnabled,
      crossfadeDurationSeconds:
          crossfadeDurationSeconds ?? this.crossfadeDurationSeconds,
      crossfadeType: crossfadeType ?? this.crossfadeType,
      nowPlayingBackground: nowPlayingBackground ?? this.nowPlayingBackground,
      keepTitleVersionVisible:
          keepTitleVersionVisible ?? this.keepTitleVersionVisible,
      cornerStyle: cornerStyle ?? this.cornerStyle,
      dynamicAlbumColorEnabled:
          dynamicAlbumColorEnabled ?? this.dynamicAlbumColorEnabled,
      updateCheckEnabled: updateCheckEnabled ?? this.updateCheckEnabled,
      updateChannel: updateChannel ?? this.updateChannel,
      syncIntervalMinutes: syncIntervalMinutes ?? this.syncIntervalMinutes,
      backgroundSyncUnmeteredOnly:
          backgroundSyncUnmeteredOnly ?? this.backgroundSyncUnmeteredOnly,
      useLrclib: useLrclib ?? this.useLrclib,
      legacyInstantMixEnabled:
          legacyInstantMixEnabled ?? this.legacyInstantMixEnabled,
      replayGainMode: replayGainMode ?? this.replayGainMode,
      replayGainLoudness: replayGainLoudness ?? this.replayGainLoudness,
      replayGainPreamp: replayGainPreamp ?? this.replayGainPreamp,
      replayGainUntaggedDb: clearReplayGainUntaggedDb
          ? null
          : replayGainUntaggedDb ?? this.replayGainUntaggedDb,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      playbackPitchSemitones:
          playbackPitchSemitones ?? this.playbackPitchSemitones,
      lockPitchToSpeed: lockPitchToSpeed ?? this.lockPitchToSpeed,
      playbackPresets: playbackPresets ?? this.playbackPresets,
      selectedPlaybackPresetId: clearSelectedPlaybackPresetId
          ? null
          : selectedPlaybackPresetId ?? this.selectedPlaybackPresetId,
      albumGridDensity: clearAlbumGridDensity
          ? null
          : albumGridDensity ?? this.albumGridDensity,
      gridArtworkSize: gridArtworkSize ?? this.gridArtworkSize,
      homeRecommendationsAutoAdvance:
          homeRecommendationsAutoAdvance ?? this.homeRecommendationsAutoAdvance,
      homeRecommendationsIntervalSeconds:
          homeRecommendationsIntervalSeconds ??
          this.homeRecommendationsIntervalSeconds,
      coverArtShape: coverArtShape ?? this.coverArtShape,
      nowPlayingArtShape: nowPlayingArtShape ?? this.nowPlayingArtShape,
      miniPlayerArtShape: miniPlayerArtShape ?? this.miniPlayerArtShape,
      artistCardShape: artistCardShape ?? this.artistCardShape,
      artistViewMode: artistViewMode ?? this.artistViewMode,
      desktopFocusPlayerModeEnabled:
          desktopFocusPlayerModeEnabled ?? this.desktopFocusPlayerModeEnabled,
      desktopPlaybackVolume:
          desktopPlaybackVolume ?? this.desktopPlaybackVolume,
      desktopLastAudibleVolume:
          desktopLastAudibleVolume ?? this.desktopLastAudibleVolume,
      homeDensity: density ?? homeDensity ?? this.homeDensity,
      homeSectionOrder: clearHomeSectionOrder
          ? null
          : homeSectionOrder ?? this.homeSectionOrder,
      homeSectionsHidden: clearHomeSectionsHidden
          ? null
          : homeSectionsHidden ?? this.homeSectionsHidden,
      libraryPageOrder: clearLibraryPageOrder
          ? null
          : libraryPageOrder ?? this.libraryPageOrder,
      androidAutoLayout: clearAndroidAutoLayout
          ? null
          : androidAutoLayout ?? this.androidAutoLayout,
      desktopNavbarStyle: desktopNavbarStyle ?? this.desktopNavbarStyle,
      desktopNavbarAutohide:
          desktopNavbarAutohide ?? this.desktopNavbarAutohide,
      nowPlayingLayout: nowPlayingLayout ?? this.nowPlayingLayout,
      miniPlayerStyle: miniPlayerStyle ?? this.miniPlayerStyle,
      navBarStyle: navBarStyle ?? this.navBarStyle,
      playerSeparation: playerSeparation ?? this.playerSeparation,
      floatingNavLabels: floatingNavLabels ?? this.floatingNavLabels,
      navHideOnScroll: navHideOnScroll ?? this.navHideOnScroll,
      showRemoteSearchResults:
          showRemoteSearchResults ?? this.showRemoteSearchResults,
      mutedNotices: mutedNotices ?? this.mutedNotices,
      miniPlayerProgress: miniPlayerProgress ?? this.miniPlayerProgress,
      desktopSidePanelOpen: desktopSidePanelOpen ?? this.desktopSidePanelOpen,
      desktopSidePanelTab: desktopSidePanelTab ?? this.desktopSidePanelTab,
      desktopSidePanelStyle:
          desktopSidePanelStyle ?? this.desktopSidePanelStyle,
      lyricsModeStyle: lyricsModeStyle ?? this.lyricsModeStyle,
      waveformSeekBar: waveformSeekBar ?? this.waveformSeekBar,
      waveformStyle: waveformStyle ?? this.waveformStyle,
      waveformShowHandle: waveformShowHandle ?? this.waveformShowHandle,
      waveformDesktopBar: waveformDesktopBar ?? this.waveformDesktopBar,
      nowPlayingTitleAlign: nowPlayingTitleAlign ?? this.nowPlayingTitleAlign,
      nowPlayingFullCover: nowPlayingFullCover ?? this.nowPlayingFullCover,
      nowPlayingCardEffect: nowPlayingCardEffect ?? this.nowPlayingCardEffect,
      nowPlayingPushStatusBar:
          nowPlayingPushStatusBar ?? this.nowPlayingPushStatusBar,
      queueEndStartAgain: queueEndStartAgain ?? this.queueEndStartAgain,
      albumQueueEnabled: albumQueueEnabled ?? this.albumQueueEnabled,
      matchFlowEnabled: matchFlowEnabled ?? this.matchFlowEnabled,
      likedQueueEnabled: likedQueueEnabled ?? this.likedQueueEnabled,
      lastFmApiKey: clearLastFmApiKey
          ? null
          : lastFmApiKey ?? this.lastFmApiKey,
      lastFmScrobblingEnabled:
          lastFmScrobblingEnabled ?? this.lastFmScrobblingEnabled,
      lastFmSessionConnected:
          lastFmSessionConnected ?? this.lastFmSessionConnected,
      listenBrainzScrobblingEnabled:
          listenBrainzScrobblingEnabled ?? this.listenBrainzScrobblingEnabled,
      listenBrainzTokenValid:
          listenBrainzTokenValid ?? this.listenBrainzTokenValid,
      listenBrainzUserName: clearListenBrainzUserName
          ? null
          : listenBrainzUserName ?? this.listenBrainzUserName,
      externalIntegrationsEnabled:
          externalIntegrationsEnabled ?? this.externalIntegrationsEnabled,
      disabledIntegrations: disabledIntegrations ?? this.disabledIntegrations,
      integrationsNoticeDismissed:
          integrationsNoticeDismissed ?? this.integrationsNoticeDismissed,
      setupHighlightsSeen: setupHighlightsSeen ?? this.setupHighlightsSeen,
      setupHighlightsSeenRelease: clearSetupHighlightsSeenRelease
          ? null
          : setupHighlightsSeenRelease ?? this.setupHighlightsSeenRelease,
      setupCardDismissedRelease: clearSetupCardDismissedRelease
          ? null
          : setupCardDismissedRelease ?? this.setupCardDismissedRelease,
    );
  }
}
