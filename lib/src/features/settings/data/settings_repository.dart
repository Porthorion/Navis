import 'dart:convert';

import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/integrations/domain/update_source.dart';

import 'package:drift/drift.dart' show Value;

import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/features/settings/domain/now_playing_card_effect.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/features/settings/domain/appearance_presets.dart';
import 'package:navis/src/theme/navis_corner_style.dart';

class SettingsRepository {
  new(this._dao);

  final AppSettingsDao _dao;

  Stream<AppSettingsModel> watchSettings() {
    return _dao.watchSettings().asyncMap((row) async {
      return _mapOrDefault(row);
    });
  }

  Future<AppSettingsModel> getSettings() async {
    final row = await _dao.getSettings();
    return _mapOrDefault(row);
  }

  Future<void> setPlaylistCreateOnServer({required bool enabled}) =>
      _dao.updatePlaylistCreateOnServer(enabled: enabled);

  Future<void> saveSettings(AppSettingsModel settings) async {
    // skipSilenceEnabled is persisted for compatibility with older schema
    // versions but is currently not applied at runtime playback level.
    await _dao.saveSettings(
      wifiMaxBitRate: settings.wifiMaxBitRate,
      wifiFormat: settings.wifiFormat,
      cellularMaxBitRate: settings.cellularMaxBitRate,
      cellularFormat: settings.cellularFormat,
      cachedPlaybackFirst: settings.cachedPlaybackFirst,
      scrobbleEnabled: settings.scrobbleEnabled,
      gaplessEnabled: settings.gaplessEnabled,
      fastSeekingEnabled: settings.fastSeekingEnabled,
      lyricWhileSeeking: settings.lyricWhileSeeking,
      lyricFollowSeeking: settings.lyricFollowSeeking,
      largeSeekTime: settings.largeSeekTime,
      prefetchNextOnMobileData: settings.prefetchNextOnMobileData,
      skipSilenceEnabled: settings.skipSilenceEnabled,
      showAlbumsPage: settings.showAlbumsPage,
      showRadioPage: settings.showRadioPage,
      showPlaylistsPage: settings.showPlaylistsPage,
      showArtistsPage: settings.showArtistsPage,
      showLikedPage: settings.showLikedPage,
      showGenresPage: settings.showGenresPage,

      wifiOnlyDownloads: settings.wifiOnlyDownloads,
      autoDownloadStarredOnWifi: settings.autoDownloadStarredOnWifi,
      customDownloadFolderEnabled: settings.customDownloadFolderEnabled,
      customDownloadFolderPath: settings.customDownloadFolderPath,
      appLocale: settings.appLocale,
      crossfadeEnabled: settings.crossfadeEnabled,
      crossfadeDurationSeconds: settings.crossfadeDurationSeconds,
      crossfadeType: settings.crossfadeType,
      updateChannel: settings.updateChannel,
      syncIntervalMinutes: settings.syncIntervalMinutes,
      backgroundSyncUnmeteredOnly: settings.backgroundSyncUnmeteredOnly,
      replayGainMode: settings.replayGainMode,
      replayGainLoudness: settings.replayGainLoudness.name,
      replayGainPreamp: settings.replayGainPreamp,
      replayGainUntaggedDb: settings.replayGainUntaggedDb,
      // Playback adjustments have a dedicated writer; stale screen snapshots
      // must not overwrite the current sound or selected preset.
      homeRecommendationsAutoAdvance: settings.homeRecommendationsAutoAdvance,
      homeRecommendationsIntervalSeconds:
          settings.homeRecommendationsIntervalSeconds,
      desktopFocusPlayerModeEnabled: settings.desktopFocusPlayerModeEnabled,
      desktopPlaybackVolume: sanitizeDesktopPlaybackVolume(
        settings.desktopPlaybackVolume,
      ),
      desktopLastAudibleVolume: sanitizeDesktopLastAudibleVolume(
        settings.desktopLastAudibleVolume,
      ),
      libraryPageOrder: _encodeStringList(settings.libraryPageOrder),
      desktopNavbarStyle: settings.desktopNavbarStyle,
      desktopNavbarAutohide: settings.desktopNavbarAutohide,
      queueEndStartAgain: settings.queueEndStartAgain,
      albumQueueEnabled: settings.albumQueueEnabled,
      matchFlowEnabled: settings.matchFlowEnabled,
      likedQueueEnabled: settings.likedQueueEnabled,
    );
    // Appearance, layout, Looks, Home sections and setup release markers use
    // targeted writers so stale drafts cannot overwrite newer choices.
    // Integration-owned columns (the policy columns, the legacy feature
    // columns, the Last.fm key and the ListenBrainz connection) are not part
    // of the full-row save; see AppSettingsDao.saveSettings.
  }

  /// Saves only setup choices changed from the snapshot captured at entry.
  Future<void> saveOnboardingChanges(
    AppSettingsModel initial,
    AppSettingsModel draft,
  ) async {
    if (draft.themeMode != initial.themeMode) {
      await _dao.updateThemeMode(draft.themeMode);
    }
    if (draft.colorStyle != initial.colorStyle) {
      await _dao.updateColorStyle(draft.colorStyle);
    }
    if (draft.oledForAuto != initial.oledForAuto) {
      await _dao.updateOledForAuto(enabled: draft.oledForAuto);
    }
    if (draft.flatSurfaces != initial.flatSurfaces) {
      await _dao.updateFlatSurfaces(enabled: draft.flatSurfaces);
    }
    if (draft.colorVividness != initial.colorVividness ||
        draft.surfaceDepthLight != initial.surfaceDepthLight ||
        draft.surfaceDepthDark != initial.surfaceDepthDark ||
        draft.surfaceTintLight != initial.surfaceTintLight ||
        draft.surfaceTintDark != initial.surfaceTintDark ||
        draft.controlColor != initial.controlColor) {
      final current = await getSettings();
      await _dao.updateColorTuning(
        ColorTuning(
          lightTint: draft.surfaceTintLight != initial.surfaceTintLight
              ? draft.surfaceTintLight
              : current.surfaceTintLight,
          darkTint: draft.surfaceTintDark != initial.surfaceTintDark
              ? draft.surfaceTintDark
              : current.surfaceTintDark,
          controls: NavisControlColor.parse(
            draft.controlColor != initial.controlColor
                ? draft.controlColor
                : current.controlColor,
          ),
          vividness: draft.colorVividness != initial.colorVividness
              ? draft.colorVividness
              : current.colorVividness,
          lightDepth: draft.surfaceDepthLight != initial.surfaceDepthLight
              ? draft.surfaceDepthLight
              : current.surfaceDepthLight,
          darkDepth: draft.surfaceDepthDark != initial.surfaceDepthDark
              ? draft.surfaceDepthDark
              : current.surfaceDepthDark,
        ),
      );
    }
    if (draft.flatAreas != initial.flatAreas) {
      await _dao.updateFlatAreas(draft.flatAreas.bits);
    }
    if (draft.albumArtShade != initial.albumArtShade) {
      await _dao.updateAlbumArtShade(enabled: draft.albumArtShade);
    }
    if (draft.albumArtColoredShade != initial.albumArtColoredShade) {
      await _dao.updateAlbumArtColoredShade(
        enabled: draft.albumArtColoredShade,
      );
    }
    if (draft.cornerStyle != initial.cornerStyle) {
      await _dao.updateCornerStyle(draft.cornerStyle.name);
    }
    if (draft.nowPlayingBackground != initial.nowPlayingBackground) {
      await _dao.updateNowPlayingBackground(
        draft.nowPlayingBackground.storageKey,
      );
    }
    if (draft.colorSchemeSeed != initial.colorSchemeSeed) {
      await _dao.updateColorSchemeSeed(draft.colorSchemeSeed);
    }
    if (draft.wifiOnlyDownloads != initial.wifiOnlyDownloads) {
      await _dao.updateWifiOnlyDownloads(enabled: draft.wifiOnlyDownloads);
    }
    if (draft.density != initial.density) {
      await _dao.updateDensity(draft.density);
    }
    if (draft.nightScheduleEnabled != initial.nightScheduleEnabled ||
        draft.nightScheduleStartMinutes != initial.nightScheduleStartMinutes ||
        draft.nightScheduleEndMinutes != initial.nightScheduleEndMinutes) {
      await _dao.updateNightSchedule(
        enabled: draft.nightScheduleEnabled != initial.nightScheduleEnabled
            ? draft.nightScheduleEnabled
            : null,
        startMinutes:
            draft.nightScheduleStartMinutes != initial.nightScheduleStartMinutes
            ? draft.nightScheduleStartMinutes
            : null,
        endMinutes:
            draft.nightScheduleEndMinutes != initial.nightScheduleEndMinutes
            ? draft.nightScheduleEndMinutes
            : null,
      );
    }
    await _dao.updateSetupListeningPreferences(
      wifiMaxBitRate: draft.wifiMaxBitRate == initial.wifiMaxBitRate
          ? const Value.absent()
          : Value(draft.wifiMaxBitRate),
      wifiFormat: draft.wifiFormat == initial.wifiFormat
          ? const Value.absent()
          : Value(draft.wifiFormat),
      cellularMaxBitRate: draft.cellularMaxBitRate == initial.cellularMaxBitRate
          ? const Value.absent()
          : Value(draft.cellularMaxBitRate),
      cellularFormat: draft.cellularFormat == initial.cellularFormat
          ? const Value.absent()
          : Value(draft.cellularFormat),
      cachedPlaybackFirst:
          draft.cachedPlaybackFirst == initial.cachedPlaybackFirst
          ? const Value.absent()
          : Value(draft.cachedPlaybackFirst),
      scrobbleEnabled: draft.scrobbleEnabled == initial.scrobbleEnabled
          ? const Value.absent()
          : Value(draft.scrobbleEnabled),
      gaplessEnabled: draft.gaplessEnabled == initial.gaplessEnabled
          ? const Value.absent()
          : Value(draft.gaplessEnabled),
      crossfadeEnabled: draft.crossfadeEnabled == initial.crossfadeEnabled
          ? const Value.absent()
          : Value(draft.crossfadeEnabled),
      crossfadeDurationSeconds:
          draft.crossfadeDurationSeconds == initial.crossfadeDurationSeconds
          ? const Value.absent()
          : Value(draft.crossfadeDurationSeconds),
      crossfadeType: draft.crossfadeType == initial.crossfadeType
          ? const Value.absent()
          : Value(draft.crossfadeType),
      albumQueueEnabled: draft.albumQueueEnabled == initial.albumQueueEnabled
          ? const Value.absent()
          : Value(draft.albumQueueEnabled),
      likedQueueEnabled: draft.likedQueueEnabled == initial.likedQueueEnabled
          ? const Value.absent()
          : Value(draft.likedQueueEnabled),
    );
  }

  /// Writes only the custom Last.fm API key; null clears it. The full-row
  /// [saveSettings] leaves the key alone.
  Future<void> updateLastFmApiKey(String? key) => _dao.updateLastFmApiKey(key);

  Future<void> savePlaybackAdjustments({
    required PlaybackAdjustments values,
    required String? selectedPresetId,
    List<PlaybackPreset>? presets,
  }) => _dao.updatePlaybackAdjustments(
    speed: values.speed,
    pitchSemitones: values.pitchSemitones,
    lockPitchToSpeed: values.lockPitchToSpeed,
    selectedPresetId: selectedPresetId,
    presetsJson: presets == null
        ? null
        : jsonEncode(presets.map((p) => p.toJson()).toList()),
  );

  List<PlaybackPreset> _decodePlaybackPresets(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final presets = <PlaybackPreset>[];
      for (final item in decoded) {
        final preset = PlaybackPreset.fromJson(item);
        if (preset != null &&
            !presets.any(
              (p) =>
                  p.id == preset.id ||
                  p.name.toLowerCase() == preset.name.toLowerCase(),
            )) {
          presets.add(preset);
        }
      }
      return List.unmodifiable(presets);
    } on FormatException {
      return const [];
    }
  }

  /// Resets only the fields the Playback settings page shows; see
  /// [AppSettingsDao.resetPlaybackDefaults].
  Future<void> resetPlaybackDefaults() => _dao.resetPlaybackDefaults();

  /// Switches one integration service or feature; see
  /// [AppSettingsDao.setIntegrationEnabled].
  Future<void> setIntegrationEnabled(String key, {required bool enabled}) =>
      _dao.setIntegrationEnabled(key, enabled: enabled);

  /// Persists the source atomically beside the integration switches.
  Future<void> setUpdateSource(UpdateSource source) => _setReservedKey(
    UpdateSource.githubSettingsKey,
    present: source == UpdateSource.github,
  );

  /// Persists the Instant Mix choice atomically: the mode column and the
  /// reserved Last.fm source entry. Choosing Server Mix writes only the column
  /// and keeps the remembered Same Vibes source.
  Future<void> setPreferredMixMode(PreferredMixMode mode) =>
      _dao.transaction(() async {
        await _dao.updateLegacyInstantMixEnabled(
          enabled: mode == PreferredMixMode.legacyInstantMix,
        );
        if (mode == PreferredMixMode.legacyInstantMix) return;
        await _setReservedKey(
          sameVibesLastFmSettingsKey,
          present: mode == PreferredMixMode.sameVibesLastFm,
        );
      });

  /// Whether similar songs follow a song tapped in Search (stored as "off").
  Future<void> setSameVibesFromSearch({required bool enabled}) =>
      _setReservedKey(sameVibesFromSearchOffSettingsKey, present: !enabled);

  /// Adds or removes one reserved entry of the integration JSON, keeping the
  /// others.
  Future<void> _setReservedKey(String key, {required bool present}) =>
      _dao.transaction(() async {
        final row = await _dao.getSettings();
        final entries = {
          ...parseDisabledIntegrationKeys(row?.disabledIntegrations),
        };
        if (present) {
          entries.add(key);
        } else {
          entries.remove(key);
        }
        await _dao.updateIntegrationPolicy(
          disabledJson: encodeDisabledIntegrationKeys(entries),
        );
      });

  /// The server scrobbling switch, written alone so no other screen's
  /// full-row save can bring back a stale value.
  Future<void> setScrobbleEnabled({required bool enabled}) =>
      _dao.updateSetupListeningPreferences(scrobbleEnabled: Value(enabled));

  /// Writes the "Online services" master switch.
  Future<void> setExternalIntegrationsEnabled({required bool enabled}) =>
      _dao.setExternalIntegrationsEnabled(enabled: enabled);

  /// Writes the Haptics master switch; the category choices are kept.
  Future<void> setHapticsEnabled({required bool enabled}) =>
      _dao.setHapticsEnabled(enabled: enabled);

  /// Mutes or unmutes one notice category without touching the others.
  Future<void> setNoticeMuted(
    AppNoticeCategory category, {
    required bool muted,
  }) => _dao.setNoticeMuted(category.name, muted: muted);

  /// Switches one haptic category on or off.
  Future<void> setHapticCategoryEnabled(
    HapticCategory category, {
    required bool enabled,
  }) => _dao.setHapticCategoryEnabled(category, enabled: enabled);

  /// Records whether the one-time 1.5.0 Integrations note on Home was seen.
  Future<void> updateIntegrationsNoticeDismissed({required bool dismissed}) =>
      _dao.updateIntegrationsNoticeDismissed(dismissed: dismissed);

  /// Acknowledges one setup option through an atomic, targeted write.
  Future<void> markSetupHighlightSeen(String key) =>
      _dao.markSetupHighlightSeen(key);

  /// Records the acknowledged setup release; null clears it.
  Future<void> updateSetupHighlightsSeenRelease(String? release) =>
      _dao.updateSetupHighlightsSeenRelease(release);

  /// Records the dismissed setup invitation release; null clears it.
  Future<void> updateSetupCardDismissedRelease(String? release) =>
      _dao.updateSetupCardDismissedRelease(release);

  /// Records the outcome of a ListenBrainz token check without a full-row
  /// save, so a slow validation cannot overwrite switches changed meanwhile.
  /// A null [scrobblingEnabled] leaves the scrobbling switch as it is.
  /// [keepUserName] is for a rejected token: the name says whose unsent
  /// listens and likes are still waiting. A valid token without a name clears
  /// it, so they are not taken for the old account's.
  Future<void> updateListenBrainzConnection({
    required bool tokenValid,
    bool? scrobblingEnabled,
    String? userName,
    bool keepUserName = false,
  }) => _dao.updateListenBrainzScrobblingState(
    enabled: scrobblingEnabled,
    tokenValid: tokenValid,
    userName: userName,
    clearUserName: tokenValid ? userName == null : !keepUserName,
  );

  /// Deletes unsent listens and likes unless they belong to [userName]. Call
  /// before a token is stored, and with null on disconnect: they must never
  /// reach another ListenBrainz account.
  Future<void> dropListenBrainzQueuesUnlessFor(String? userName) async {
    if (userName != null &&
        (await _dao.getSettings())?.listenBrainzUserName == userName) {
      return;
    }
    await _dao.attachedDatabase.scrobbleDao.clearProvider('listenbrainz');
    await _dao.attachedDatabase.listenBrainzFeedbackDao.clearAll();
  }

  Future<void> saveDesktopPlaybackVolume({
    required double volume,
    required double lastAudibleVolume,
  }) {
    return _dao.updateDesktopPlaybackVolume(
      volume: sanitizeDesktopPlaybackVolume(volume),
      lastAudibleVolume: sanitizeDesktopLastAudibleVolume(lastAudibleVolume),
    );
  }

  AppSettingsModel _mapOrDefault(AppSettingsTableData? row) {
    if (row == null) {
      return const AppSettingsModel.defaults();
    }
    return AppSettingsModel(
      wifiMaxBitRate: row.wifiMaxBitRate,
      wifiFormat: row.wifiFormat,
      cellularMaxBitRate: row.cellularMaxBitRate,
      cellularFormat: row.cellularFormat,
      cachedPlaybackFirst: row.cachedPlaybackFirst,
      scrobbleEnabled: row.scrobbleEnabled,
      gaplessEnabled: row.gaplessEnabled,
      fastSeekingEnabled: row.fastSeekingEnabled,
      lyricWhileSeeking: row.lyricWhileSeeking,
      lyricFollowSeeking: row.lyricFollowSeeking,
      largeSeekTime: row.largeSeekTime,
      prefetchNextOnMobileData: row.prefetchNextOnMobileData,
      skipSilenceEnabled: row.skipSilenceEnabled,
      showAlbumsPage: row.showAlbumsPage,
      showRadioPage: row.showRadioPage,
      showPlaylistsPage: row.showPlaylistsPage,
      playlistCreateOnServer: row.playlistCreateOnServer,
      showArtistsPage: row.showArtistsPage,
      showLikedPage: row.showLikedPage,
      showGenresPage: row.showGenresPage,

      wifiOnlyDownloads: row.wifiOnlyDownloads,
      autoDownloadStarredOnWifi: row.autoDownloadStarredOnWifi,
      customDownloadFolderEnabled: row.customDownloadFolderEnabled,
      customDownloadFolderPath: row.customDownloadFolderPath,
      themeMode: row.themeMode,
      colorStyle: row.colorStyle,
      oledForAuto: row.oledForAuto,
      nightScheduleEnabled: row.nightScheduleEnabled,
      nightScheduleStartMinutes: row.nightScheduleStartMinutes,
      nightScheduleEndMinutes: row.nightScheduleEndMinutes,
      autoThemeSource: row.autoThemeSource,
      autoDarkStartMinutes: row.autoDarkStartMinutes,
      autoDarkEndMinutes: row.autoDarkEndMinutes,
      autoLooksEnabled: row.autoLooksEnabled,
      autoLightLookId: row.autoLightLookId,
      autoDarkLookId: row.autoDarkLookId,
      autoLooksAppliedMode: row.autoLooksAppliedMode,
      flatSurfaces: row.flatSurfaces,
      flatAreas: FlatAreas.fromBits(row.flatAreas),
      hapticsPrefs: HapticsPrefs.fromColumns(
        row.hapticsEnabled,
        row.hapticsDisabled,
      ),
      colorVividness: row.colorVividness,
      surfaceDepthLight: row.surfaceDepthLight,
      surfaceDepthDark: row.surfaceDepthDark,
      surfaceTintLight: row.surfaceTintLight,
      surfaceTintDark: row.surfaceTintDark,
      controlColor: row.controlColor,
      appearanceLooks: decodeAppearanceLooks(row.appearanceLooks),
      selectedAppearanceLookId: row.selectedAppearanceLookId,
      appearanceLookBaseline: decodeAppearanceLookBaseline(row.appearanceLooks),
      customColorPresets: decodeAccentSeeds(row.customColorPresets),
      albumArtShade: row.albumArtShade,
      albumArtColoredShade: row.albumArtColoredShade,
      colorSchemeSeed: row.colorSchemeSeed,
      appLocale: row.appLocale,
      crossfadeEnabled: row.crossfadeEnabled,
      crossfadeDurationSeconds: row.crossfadeDurationSeconds,
      crossfadeType: row.crossfadeType,
      nowPlayingBackground: NowPlayingBackground.parse(
        row.nowPlayingBackground,
      ),
      keepTitleVersionVisible: row.keepTitleVersionVisible,
      cornerStyle: NavisCornerStyle.parse(row.cornerStyle),
      dynamicAlbumColorEnabled: row.dynamicAlbumColorEnabled,
      updateCheckEnabled: row.updateCheckEnabled,
      updateChannel: row.updateChannel,
      syncIntervalMinutes: row.syncIntervalMinutes,
      backgroundSyncUnmeteredOnly: row.backgroundSyncUnmeteredOnly,
      useLrclib: row.useLrclib,
      legacyInstantMixEnabled: row.legacyInstantMixEnabled,
      replayGainMode: row.replayGainMode,
      replayGainLoudness: ReplayGainLoudness.parse(row.replayGainLoudness),
      replayGainPreamp: row.replayGainPreamp,
      replayGainUntaggedDb: row.replayGainUntaggedDb,
      playbackSpeed: row.playbackSpeed,
      playbackPitchSemitones: row.playbackPitchSemitones,
      lockPitchToSpeed: row.lockPitchToSpeed,
      playbackPresets: _decodePlaybackPresets(row.playbackPresets),
      selectedPlaybackPresetId: row.selectedPlaybackPresetId,
      albumGridDensity: row.albumGridDensity,
      gridArtworkSize: GridArtworkSize.parse(row.gridArtworkSize),
      homeRecommendationsAutoAdvance: row.homeRecommendationsAutoAdvance,
      homeRecommendationsIntervalSeconds:
          row.homeRecommendationsIntervalSeconds,
      coverArtShape: row.coverArtShape,
      nowPlayingArtShape: row.nowPlayingArtShape,
      miniPlayerArtShape: row.miniPlayerArtShape,
      artistCardShape: row.artistCardShape,
      artistViewMode: row.artistViewMode,
      desktopFocusPlayerModeEnabled: row.desktopFocusPlayerModeEnabled,
      desktopPlaybackVolume: sanitizeDesktopPlaybackVolume(
        row.desktopPlaybackVolume,
      ),
      desktopLastAudibleVolume: sanitizeDesktopLastAudibleVolume(
        row.desktopLastAudibleVolume,
      ),
      homeDensity: NavisDensity.parse(row.homeDensity),
      homeSectionOrder: _decodeStringList(row.homeSectionOrder),
      homeSectionsHidden: _decodeStringList(row.homeSectionsHidden),
      libraryPageOrder: _decodeStringList(row.libraryPageOrder),
      androidAutoLayout: row.androidAutoLayout,
      desktopNavbarStyle: row.desktopNavbarStyle,
      desktopNavbarAutohide: row.desktopNavbarAutohide,
      nowPlayingLayout: _choice(
        row.nowPlayingLayout,
        AppSettingsModel.nowPlayingLayouts,
      ),
      miniPlayerStyle: AppSettingsModel.miniPlayerStyleFromStored(
        row.miniPlayerStyle,
      ),
      navBarStyle: _choice(row.navBarStyle, AppSettingsModel.navBarStyles),
      playerSeparation: _choice(
        row.playerSeparation,
        AppSettingsModel.playerSeparations,
      ),
      floatingNavLabels: _choice(
        row.floatingNavLabels,
        AppSettingsModel.floatingNavLabelModes,
      ),
      navHideOnScroll: row.navHideOnScroll,
      showRemoteSearchResults: row.showRemoteSearchResults,
      mutedNotices: AppSettingsModel.mutedNoticesFromStored(row.mutedNotices),
      miniPlayerProgress: _choice(
        row.miniPlayerProgress,
        AppSettingsModel.miniPlayerProgressStyles,
      ),
      desktopSidePanelOpen: row.desktopSidePanelOpen,
      desktopSidePanelTab: _choice(
        row.desktopSidePanelTab,
        AppSettingsModel.desktopSidePanelTabs,
      ),
      desktopSidePanelStyle: _choice(
        row.desktopSidePanelStyle,
        AppSettingsModel.desktopSidePanelStyles,
      ),
      waveformSeekBar: _choice(
        row.waveformSeekBar,
        AppSettingsModel.waveformSeekBarModes,
      ),
      waveformStyle: _choice(
        row.waveformStyle,
        AppSettingsModel.waveformStyles,
      ),
      waveformShowHandle: row.waveformShowHandle,
      waveformDesktopBar: row.waveformDesktopBar,
      lyricsModeStyle: _choice(
        row.lyricsModeStyle,
        AppSettingsModel.lyricsModeStyles,
      ),
      nowPlayingTitleAlign: _choice(
        row.nowPlayingTitleAlign,
        AppSettingsModel.nowPlayingTitleAligns,
      ),
      nowPlayingFullCover: row.nowPlayingFullCover,
      nowPlayingCardEffect: NowPlayingCardEffect.parse(
        row.nowPlayingCardEffect,
      ),
      nowPlayingPushStatusBar: row.nowPlayingPushStatusBar,
      queueEndStartAgain: row.queueEndStartAgain,
      albumQueueEnabled: row.albumQueueEnabled,
      matchFlowEnabled: row.matchFlowEnabled,
      likedQueueEnabled: row.likedQueueEnabled,
      lastFmApiKey: row.lastFmApiKey,
      lastFmScrobblingEnabled: row.lastFmScrobblingEnabled,
      lastFmSessionConnected: row.lastFmSessionConnected,
      listenBrainzScrobblingEnabled: row.listenBrainzScrobblingEnabled,
      listenBrainzTokenValid: row.listenBrainzTokenValid,
      listenBrainzUserName: row.listenBrainzUserName,
      externalIntegrationsEnabled: row.externalIntegrationsEnabled,
      disabledIntegrations: row.disabledIntegrations,
      integrationsNoticeDismissed: row.integrationsNoticeDismissed,
      setupHighlightsSeen: _decodeStringSet(row.setupHighlightsSeen),
      setupHighlightsSeenRelease: row.setupHighlightsSeenRelease,
      setupCardDismissedRelease: row.setupCardDismissedRelease,
    );
  }

  Set<String> _decodeStringSet(String? raw) {
    try {
      final decoded = jsonDecode(raw ?? '[]');
      return decoded is List
          ? Set.unmodifiable(decoded.whereType<String>())
          : const <String>{};
    } on FormatException {
      return const <String>{};
    }
  }

  String? _encodeStringList(List<String>? values) {
    if (values == null || values.isEmpty) {
      return null;
    }
    return jsonEncode(values);
  }

  /// A stored choice from a newer build reads as the default (first) value.
  String _choice(String value, List<String> choices) =>
      choices.contains(value) ? value : choices.first;

  List<String>? _decodeStringList(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return null;
      }
      return decoded.cast<String>().toList(growable: false);
    } on FormatException {
      return null;
    }
  }
}
