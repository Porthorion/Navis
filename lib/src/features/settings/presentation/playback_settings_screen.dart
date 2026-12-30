import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_next_track_hint.dart';
import 'package:navis/src/features/casting/presentation/cast_known_devices_section.dart';
import 'package:navis/src/common_widgets/navis_slider.dart';
import 'package:navis/src/common_widgets/navis_switch.dart';
import 'package:navis/src/features/equalizer/data/eq_platform_support.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/onboarding/domain/setup_highlights.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/player/presentation/adjustment_ruler.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_panel.dart';
import 'package:navis/src/features/player/presentation/replay_gain_untagged_provider.dart';
import 'package:navis/src/common_widgets/async_body.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/confirm_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/appearance_options.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/equalizer/presentation/eq_entry.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:navis/src/features/settings/presentation/settings_option_lists.dart';
import 'package:navis/src/features/settings/presentation/settings_choice_sheet.dart';
import 'package:navis/src/features/settings/presentation/settings_collapsible_group.dart';
import 'package:navis/src/routing/offline_glyph.dart';

class PlaybackSettingsScreen extends ConsumerStatefulWidget {
  const new({this.focus, this.focusOpt, super.key});

  /// Scrolls to the ReplayGain section once the settings have loaded (the
  /// link from holding the ReplayGain line on Now Playing).
  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;
  final String? focusOpt;

  @override
  ConsumerState<PlaybackSettingsScreen> createState() =>
      _PlaybackSettingsScreenState();
}

class _PlaybackSettingsScreenState
    extends ConsumerState<PlaybackSettingsScreen> {
  /// The loudness ReplayGain targets at a 0 dB offset (RG 2.0 reference).
  static const double _referenceLufs = -18;
  static const List<int?> _qualityOptions = playbackQualityOptions;
  static const List<String?> _formatOptions = playbackFormatOptions;

  final _formKey = GlobalKey<FormState>();

  int? _wifiBitRate;
  String? _wifiFormat;
  int? _cellularBitRate;
  String? _cellularFormat;
  bool _cachedPlaybackFirst = false;
  bool _gaplessEnabled = true;
  bool _fastSeekingEnabled = true;
  bool _lyricWhileSeeking = true;
  bool _lyricFollowSeeking = true;
  bool _largeSeekTime = true;
  bool _prefetchNextOnMobileData = true;
  bool _fullscreenModeLyrics = false;
  bool _albumQueueEnabled = false;
  bool _queueEndStartAgain = true;
  bool _likedQueueEnabled = false;
  bool _matchFlowEnabled = false;

  bool _crossfadeEnabled = false;
  int _crossfadeDurationSeconds = 5;
  String _crossfadeType = 'normal';
  String _replayGainMode = 'off';
  ReplayGainLoudness _replayGainLoudness = ReplayGainLoudness.normal;

  /// The Custom offset in dB; only meaningful while [_replayGainLoudness] is
  /// Custom (choosing Custom seeds it from the current offset).
  double _replayGainPreamp = 0;
  double? _replayGainUntaggedDb;

  /// The level under the ruler or stepper while it moves; it joins the form
  /// (and so the autosave) only when the input ends.
  double? _untaggedPreview;
  bool _didHydrateForm = false;
  bool _isSaving = false;
  bool _isAutoSaving = false;
  bool _pendingAutosave = false;

  /// Set while dispose flushes a pending autosave: the write still happens,
  /// but nothing may touch the element, the context or `ref` any more.
  bool _disposing = false;

  /// What a save needs from `ref`, captured on every build because `ref` is
  /// unusable once dispose runs and the last change must still be saved.
  SettingsRepository? _saveRepository;
  NavisPlaybackHandler? _saveHandler;
  Map<Object, Future<void> Function()>? _pendingSaves;
  String _lastSavedSignature = '';

  /// The last stored row the form showed or a save here replaced.
  AppSettingsModel? _shownSettings;
  Timer? _autosaveDebounce;
  Completer<void>? _autosaveDone;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settingsAsync = ref.watch(appSettingsProvider);
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;

    // Setup and other writers change the row behind an open page. Show it,
    // unless an edit or a save here is still on its way, which wins.
    settingsAsync.whenData((settings) {
      if (identical(settings, _shownSettings) ||
          (_didHydrateForm &&
              (_isSaving ||
                  _isAutoSaving ||
                  _untaggedPreview != null ||
                  _formSignature() != _lastSavedSignature))) {
        return;
      }
      _shownSettings = settings;
      _didHydrateForm = true;
      _hydrate(settings);
    });

    return Scaffold(
      appBar: AppBar(
        actions: const <Widget>[OfflineGlyph()],
        automaticallyImplyLeading: !desktopMode && !settingsInPane(context),
        leading: desktopMode && !settingsInPane(context)
            ? IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back),
                onPressed: () =>
                    NavService.back(context, fallback: AppRoutes.settings),
              )
            : null,
        title: Text(l10n.settingsPlaybackTitle),
      ),
      body: AsyncBody(
        value: settingsAsync,
        data: (_) => _buildForm(context, l10n),
        errorTitle: l10n.playbackSettingsLoadError,
        onRetry: () => ref.invalidate(appSettingsProvider),
      ),
    );
  }

  Widget _buildForm(BuildContext context, AppLocalizations l10n) {
    final handler = ref.watch(audioHandlerProvider);
    final boost = handler?.replayGainBoostSupported ?? false;
    final limiter = handler?.replayGainLimiterSupported ?? false;
    final castNoCrossfade = ref.watch(
      castFeatureUnavailableProvider(CastFeature.crossfade),
    );
    final castNoReplayGain = ref.watch(
      castFeatureUnavailableProvider(CastFeature.replayGain),
    );
    final castNoSpeed = ref.watch(
      castFeatureUnavailableProvider(CastFeature.speed),
    );
    _saveRepository = ref.read(settingsRepositoryProvider);
    _saveHandler = handler;
    _pendingSaves = ref.read(pendingSavesProvider);
    _scheduleAutosave();
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final columnCount = settingsColumnCount(context);
    final twoColumns = columnCount >= 2;
    final threeColumns = columnCount == 3;

    List<Widget> lyricsSection() => <Widget>[
      _heading(l10n.playbackSettingsLyricsSectionTitle),
      SettingsSearchTarget(
        item: SettingsSearchItem.lyricWhileSeeking,
        child: NavisSwitchListTile(
          contentPadding: _rowPadding,
          value: _lyricWhileSeeking,
          onChanged: _isSaving
              ? null
              : (value) => setState(() => _lyricWhileSeeking = value),
          title: Text(l10n.playbackSettingsLyricWhileSeekingTitle),
          subtitle: Text(l10n.playbackSettingsLyricWhileSeekingSubtitle),
        ),
      ),
      SettingsSearchTarget(
        item: SettingsSearchItem.lyricFollowSeeking,
        child: NavisSwitchListTile(
          contentPadding: _rowPadding,
          value: _lyricFollowSeeking,
          onChanged: _isSaving
              ? null
              : (value) => setState(() => _lyricFollowSeeking = value),
          title: Text(l10n.playbackSettingsLyricFollowSeekingTitle),
          subtitle: Text(l10n.playbackSettingsLyricFollowSeekingSubtitle),
        ),
      ),
      SettingsSearchTarget(
        item: SettingsSearchItem.largeSeekTime,
        child: NavisSwitchListTile(
          contentPadding: _rowPadding,
          value: _largeSeekTime,
          onChanged: _isSaving
              ? null
              : (value) => setState(() => _largeSeekTime = value),
          title: Text(l10n.playbackSettingsLargeSeekTimeTitle),
          subtitle: Text(l10n.playbackSettingsLargeSeekTimeSubtitle),
        ),
      ),
      // The desktop stage and Mini Player ignore the toggle.
      if (!isDesktopRuntime) ...[
        SettingsSearchTarget(
          item: SettingsSearchItem.lyrics,
          child: NavisSwitchListTile(
            contentPadding: _rowPadding,
            value: _fullscreenModeLyrics,
            onChanged: _isSaving
                ? null
                : (value) => setState(() => _fullscreenModeLyrics = value),
            title: Text(l10n.playbackSettingsFullscreenLyricsTitle),
            subtitle: Text(l10n.playbackSettingsFullscreenLyricsSubtitle),
          ),
        ),
      ],
    ];

    // The scope keeps the Loudness "New" tag up for the whole visit.
    return SettingsFocusScope(
      focus: widget.focus,
      opt: widget.focusOpt,
      child: AppearanceVisitScope(
        child: SettingsPageWidth(
          fill: twoColumns,
          child: DockInsetBuilder(
            builder: (context, dockInset) => ListView(
              // The form builds once the settings load, so a target mounts
              // after the async load.
              scrollCacheExtent: widget.focus != null
                  ? const ScrollCacheExtent.pixels(20000)
                  : null,
              padding: EdgeInsets.fromLTRB(
                desktopMode ? 8 : 0,
                8,
                desktopMode ? 8 : 0,
                16 + dockInset,
              ),
              children: <Widget>[
                Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: SettingsColumns.split(context, <Widget>[
                      _heading(
                        l10n.playbackSettingsSoundSectionTitle,
                        first: true,
                      ),
                      const EqualizerEntry(),
                      _heading(
                        l10n.playbackSettingsQueueSectionTitle,
                        item: SettingsSearchItem.queue,
                      ),
                      _locked(
                        _isSaving,
                        l10n.playbackSettingsQueueEndLabel,
                        SettingsChoiceRow<bool>(
                          searchItem: SettingsSearchItem.queueEnd,
                          key: const ValueKey('playbackSettingsQueueEnd'),
                          keyPrefix: 'playbackSettingsQueueEnd',
                          title: l10n.playbackSettingsQueueEndLabel,
                          description: l10n.playbackSettingsQueueEndHint,
                          current: _queueEndStartAgain,
                          choices: <SettingsChoice<bool>>[
                            SettingsChoice(
                              true,
                              l10n.playbackSettingsQueueEndStartAgain,
                            ),
                            SettingsChoice(
                              false,
                              l10n.playbackSettingsQueueEndStop,
                            ),
                          ],
                          onChanged: (value) =>
                              _edit(() => _queueEndStartAgain = value),
                        ),
                      ),
                      SettingsSearchTarget(
                        item: SettingsSearchItem.albumQueue,
                        child: NavisSwitchListTile(
                          contentPadding: _rowPadding,
                          value: _albumQueueEnabled,
                          onChanged: _isSaving
                              ? null
                              : (value) =>
                                    setState(() => _albumQueueEnabled = value),
                          title: Text(l10n.playbackSettingsAlbumQueueTitle),
                          subtitle: Text(
                            l10n.playbackSettingsAlbumQueueSubtitle,
                          ),
                        ),
                      ),
                      if (_albumQueueEnabled)
                        Padding(
                          padding: _indent,
                          child: SettingsSearchTarget(
                            item: SettingsSearchItem.likedQueue,
                            child: NavisSwitchListTile(
                              contentPadding: _rowPadding,
                              value: _likedQueueEnabled,
                              onChanged: _isSaving
                                  ? null
                                  : (value) => setState(
                                      () => _likedQueueEnabled = value,
                                    ),
                              title: Text(l10n.playbackSettingsLikedQueueTitle),
                              subtitle: Text(
                                l10n.playbackSettingsLikedQueueSubtitle,
                              ),
                            ),
                          ),
                        ),
                      _heading(
                        l10n.playbackSettingsTransitionsSectionTitle,
                        item: SettingsSearchItem.transitions,
                      ),
                      SettingsSearchTarget(
                        item: SettingsSearchItem.gapless,
                        child: NavisSwitchListTile(
                          contentPadding: _rowPadding,
                          value: _gaplessEnabled,
                          onChanged: _isSaving ? null : _setGaplessEnabled,
                          title: Text(l10n.playbackSettingsGaplessTitle),
                          subtitle: Text(l10n.playbackSettingsGaplessSubtitle),
                        ),
                      ),
                      if (_gaplessEnabled)
                        Padding(
                          padding: _indent,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              SettingsSearchTarget(
                                item: SettingsSearchItem.crossfadeEnable,
                                child: NavisSwitchListTile(
                                  contentPadding: _rowPadding,
                                  value: _crossfadeEnabled,
                                  onChanged: _isSaving || castNoCrossfade
                                      ? null
                                      : _setCrossfadeEnabled,
                                  title: Text(
                                    l10n.playbackSettingsCrossfadeEnableTitle,
                                  ),
                                  subtitle: Text(
                                    castNoCrossfade
                                        ? l10n.castNotAvailableWhileCasting
                                        : isDesktopRuntime
                                        ? l10n.playbackSettingsCrossfadeEnableMeteredSubtitle
                                        : l10n.playbackSettingsCrossfadeEnableSubtitle,
                                  ),
                                ),
                              ),
                              if (_crossfadeEnabled && !castNoCrossfade) ...[
                                Padding(
                                  padding: _rowPadding,
                                  child: Text(
                                    l10n.playbackSettingsCrossfadeDurationLabel(
                                      _crossfadeDurationSeconds,
                                    ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodySmall,
                                  ),
                                ),
                                Padding(
                                  padding: _rowPadding,
                                  child: NavisSlider(
                                    value: _crossfadeDurationSeconds.toDouble(),
                                    min: 1,
                                    max: 12,
                                    divisions: 11,
                                    label: '${_crossfadeDurationSeconds}s',
                                    onChanged: _isSaving
                                        ? null
                                        : (value) => setState(
                                            () => _crossfadeDurationSeconds =
                                                value.round(),
                                          ),
                                  ),
                                ),
                                _locked(
                                  _isSaving,
                                  l10n.playbackSettingsCrossfadeTypeLabel,
                                  SettingsChoiceRow<String>(
                                    keyPrefix: 'crossfade-type',
                                    searchItem:
                                        SettingsSearchItem.crossfadeMode,
                                    title:
                                        l10n.playbackSettingsCrossfadeTypeLabel,
                                    subtitle: _crossfadeType == 'smart'
                                        ? l10n.playbackSettingsCrossfadeTypeSmartDescription
                                        : l10n.playbackSettingsCrossfadeTypeNormalDescription,
                                    current: _crossfadeType,
                                    choices: <SettingsChoice<String>>[
                                      for (final (value, label)
                                          in crossfadeTypeOptions(l10n))
                                        SettingsChoice(value, label),
                                    ],
                                    onChanged: (value) =>
                                        _edit(() => _crossfadeType = value),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      // Three columns: Sound + Queue + Transitions + Lyrics |
                      // Volume + Speed | Streaming and the rest. Two columns:
                      // everything before Speed | Speed and the rest.
                      if (threeColumns) ...lyricsSection(),
                      const SettingsColumnBreak(
                        columns: <int>{3},
                        crossAxisAlignment: CrossAxisAlignment.start,
                      ),
                      // The heading, intro and mode row are one landing: a result
                      // (or the info chip's long-press) shows the Volume section.
                      SettingsSearchTarget(
                        item: SettingsSearchItem.replayGain,
                        // A locked row (casting, saving) cannot be chosen from.
                        chooses: castNoReplayGain || _isSaving
                            ? null
                            : (opt) =>
                                  replayGainModeOptions(l10n)
                                      .any((e) => e.$2 == opt)
                                  ? opt
                                  : null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            _heading(
                              l10n.playbackSettingsVolumeSectionTitle,
                              first: threeColumns,
                            ),
                            Padding(
                              padding: _rowPadding,
                              child: Text(
                                castNoReplayGain
                                    ? l10n.castNotAvailableWhileCasting
                                    : !boost
                                    ? l10n.playbackSettingsReplayGainIntro
                                    : limiter
                                    ? l10n.playbackSettingsReplayGainIntroBoost
                                    : l10n.playbackSettingsReplayGainIntroBoostNoLimiter,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .outline,
                                    ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            _locked(
                              castNoReplayGain || _isSaving,
                              l10n.playbackSettingsReplayGainModeLabel,
                              SettingsChoiceRow<String>(
                                searchItem: null,
                                keyPrefix: 'replay-gain-mode',
                                title: l10n.playbackSettingsReplayGainModeLabel,
                                subtitle: switch (_replayGainMode) {
                                  'off' =>
                                    l10n.playbackSettingsReplayGainModeOffDescription,
                                  'smart' =>
                                    l10n.playbackSettingsReplayGainModeSmartDescription,
                                  'track' =>
                                    l10n.playbackSettingsReplayGainModeTrackDescription,
                                  _ =>
                                    l10n.playbackSettingsReplayGainModeAlbumDescription,
                                },
                                current: _replayGainMode,
                                choices: <SettingsChoice<String>>[
                                  for (final (value, label)
                                      in replayGainModeOptions(l10n))
                                    SettingsChoice(value, label),
                                ],
                                onChanged: (value) => _edit(() {
                                  _replayGainMode = value;
                                  _untaggedPreview = null;
                                }),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Padding(
                        padding: _rowPadding,
                        child: CastNextTrackHint(),
                      ),
                      if (!castNoReplayGain)
                        Padding(
                          padding: _rowPadding,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: _buildReplayGainCoverage(context, l10n),
                          ),
                        ),
                      if (_replayGainMode != 'off' && !castNoReplayGain) ...[
                        const SizedBox(height: 4),
                        SettingsSearchTarget(
                          item: SettingsSearchItem.loudness,
                          child: _buildLoudness(
                            context,
                            l10n,
                            boost: boost,
                            limiter: limiter,
                          ),
                        ),
                        const SizedBox(height: 12),
                        SettingsSearchTarget(
                          item: SettingsSearchItem.untaggedLevel,
                          child: Padding(
                            padding: _rowPadding,
                            child: _buildUntaggedLevel(context, l10n),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Padding(
                          padding: _rowPadding,
                          child: Text(
                            l10n.playbackSettingsReplayGainUntaggedSubtitle,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: Theme.of(context).colorScheme.outline,
                                ),
                          ),
                        ),
                      ],
                      const SettingsColumnBreak(
                        columns: <int>{2},
                        crossAxisAlignment: CrossAxisAlignment.start,
                      ),
                      _heading(
                        l10n.playbackSpeedPitchTitle,
                        first: columnCount == 2,
                        item: SettingsSearchItem.speedPitch,
                      ),
                      Padding(
                        padding: _rowPadding,
                        child: castNoSpeed
                            ? Text(
                                l10n.castNotAvailableWhileCasting,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .outline,
                                    ),
                              )
                            : const PlaybackAdjustmentPanel(showHeader: false),
                      ),
                      const SettingsColumnBreak(
                        columns: <int>{3},
                        crossAxisAlignment: CrossAxisAlignment.start,
                      ),
                      _heading(
                        l10n.playbackSettingsStreamingSectionTitle,
                        first: threeColumns,
                        item: SettingsSearchItem.streamingQuality,
                      ),
                      _subheading(l10n.playbackSettingsWifiSectionTitle),
                      _bitrateRow(
                        l10n,
                        SettingsSearchItem.wifiBitrate,
                        l10n.playbackSettingsWifiQualityLabel,
                        'wifi-bitrate',
                        _wifiBitRate,
                        (value) => _wifiBitRate = value,
                      ),
                      _formatRow(
                        l10n,
                        SettingsSearchItem.wifiFormat,
                        l10n.playbackSettingsWifiFormatLabel,
                        'wifi-format',
                        _wifiFormat,
                        (value) => _wifiFormat = value,
                      ),
                      _subheading(
                        isDesktopRuntime
                            ? l10n.playbackSettingsMeteredSectionTitle
                            : l10n.playbackSettingsCellularSectionTitle,
                      ),
                      _bitrateRow(
                        l10n,
                        SettingsSearchItem.cellularBitrate,
                        l10n.playbackSettingsCellularQualityLabel,
                        'cellular-bitrate',
                        _cellularBitRate,
                        (value) => _cellularBitRate = value,
                      ),
                      _formatRow(
                        l10n,
                        SettingsSearchItem.cellularFormat,
                        l10n.playbackSettingsCellularFormatLabel,
                        'cellular-format',
                        _cellularFormat,
                        (value) => _cellularFormat = value,
                      ),
                      const SizedBox(height: 8),
                      SettingsSearchTarget(
                        item: SettingsSearchItem.cachedPlayback,
                        child: NavisSwitchListTile(
                          contentPadding: _rowPadding,
                          value: _cachedPlaybackFirst,
                          onChanged: _isSaving
                              ? null
                              : (value) => setState(
                                  () => _cachedPlaybackFirst = value,
                                ),
                          title: Text(l10n.playbackSettingsCachedFirstTitle),
                          subtitle: Text(
                            isDesktopRuntime
                                ? l10n.playbackSettingsCachedFirstMeteredSubtitle
                                : l10n.playbackSettingsCachedFirstSubtitle,
                          ),
                        ),
                      ),
                      SettingsSearchTarget(
                        item: SettingsSearchItem.prefetchNext,
                        child: NavisSwitchListTile(
                          contentPadding: _rowPadding,
                          value: _prefetchNextOnMobileData,
                          onChanged: _isSaving
                              ? null
                              : _setPrefetchNextOnMobileData,
                          title: Text(
                            isDesktopRuntime
                                ? l10n.playbackSettingsPrefetchNextMeteredTitle
                                : l10n.playbackSettingsPrefetchNextTitle,
                          ),
                          subtitle: Text(
                            isDesktopRuntime
                                ? l10n.playbackSettingsPrefetchNextMeteredSubtitle
                                : l10n.playbackSettingsPrefetchNextSubtitle,
                          ),
                        ),
                      ),
                      if (navisFastSeekSupported())
                        SettingsSearchTarget(
                          item: SettingsSearchItem.fastSeeking,
                          child: NavisSwitchListTile(
                            contentPadding: _rowPadding,
                            value: _fastSeekingEnabled,
                            onChanged: _isSaving
                                ? null
                                : (value) => setState(
                                    () => _fastSeekingEnabled = value,
                                  ),
                            title: Text(l10n.playbackSettingsFastSeekingTitle),
                            subtitle: Text(
                              l10n.playbackSettingsFastSeekingSubtitle,
                            ),
                          ),
                        ),
                      const Padding(
                        padding: _rowPadding,
                        child: CastKnownDevicesSection(),
                      ),
                      if (!threeColumns) ...lyricsSection(),
                      // Scrobbling lives in Integrations: Playback's autosave
                      // writes the whole row, so it must not hold the value.
                      ListTile(
                        key: const ValueKey('playbackSettingsScrobbleLink'),
                        contentPadding: _rowPadding,
                        title: Text(
                          l10n.playbackSettingsScrobblingSectionTitle,
                        ),
                        subtitle: Text(
                          l10n.playbackSettingsScrobblingManagedIn,
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => NavService.openSettingsTarget(
                          context,
                          ref,
                          SettingsSearchItem.scrobbling,
                        ),
                      ),
                      const SizedBox(height: 16),
                      SettingsSearchTarget(
                        item: SettingsSearchItem.experimental,
                        child: _buildExperimentalSection(context, l10n),
                      ),
                      const SizedBox(height: 16),
                      Padding(
                        padding: _rowPadding,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            if (_isAutoSaving) ...<Widget>[
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            Flexible(
                              child: Text(
                                _isAutoSaving
                                    ? l10n.playbackSettingsFooterSaving
                                    : l10n.playbackSettingsFooterIdle,
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onSurfaceVariant,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      SettingsSearchTarget(
                        item: SettingsSearchItem.resetPlayback,
                        child: Padding(
                          padding: _rowPadding,
                          child: SizedBox(
                            width: double.infinity,
                            child: OutlinedButton(
                              onPressed: _isSaving ? null : _resetDefaults,
                              child: Text(l10n.playbackSettingsResetAction),
                            ),
                          ),
                        ),
                      ),
                    ]),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static const _rowPadding = EdgeInsetsDirectional.symmetric(horizontal: 16);
  static const _indent = EdgeInsetsDirectional.only(start: 16);

  Widget _heading(
    String title, {
    bool first = false,
    SettingsSearchItem? item,
  }) {
    final heading = AppearanceHeading(
      title: title,
      level: AppearanceHeadingLevel.section,
      topPadding: first ? 0 : null,
    );
    return item == null
        ? heading
        : SettingsSearchTarget(item: item, child: heading);
  }

  Widget _subheading(String title) => Padding(
    padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 4),
    child: Text(title, style: Theme.of(context).textTheme.titleSmall),
  );

  /// A form value changes only through the same setters the old fields used,
  /// so the signature and the autosave see it; nothing while a reset runs.
  void _edit(VoidCallback change) {
    if (_isSaving) return;
    setState(change);
  }

  /// A value row that cannot be used now (a reset is running, or the casting
  /// receiver cannot honour it): dimmed, out of reach and announced disabled
  /// under [title] with its current value (the row's own node would still
  /// read as enabled).
  Widget _locked(bool locked, String title, SettingsChoiceRow<dynamic> child) =>
      locked
      ? Semantics(
          container: true,
          enabled: false,
          label: title,
          value: child.valueLabel,
          child: ExcludeSemantics(
            child: ExcludeFocus(
              child: IgnorePointer(child: Opacity(opacity: 0.38, child: child)),
            ),
          ),
        )
      : child;

  // The sheet's choices are non-null: tapping the current radio reports null,
  // so 0 stands for "Original Quality" and '' for "Server Default".
  Widget _bitrateRow(
    AppLocalizations l10n,
    SettingsSearchItem item,
    String title,
    String keyPrefix,
    int? value,
    void Function(int?) assign,
  ) => _locked(
    _isSaving,
    title,
    SettingsChoiceRow<int>(
      searchItem: item,
      keyPrefix: keyPrefix,
      title: title,
      current: value ?? 0,
      // A stored rate the list no longer offers still reads as a rate.
      currentLabel: _qualityOptions.contains(value)
          ? null
          : _qualityLabel(l10n, value),
      choices: <SettingsChoice<int>>[
        for (final option in _qualityOptions)
          SettingsChoice(option ?? 0, _qualityLabel(l10n, option)),
      ],
      onChanged: (picked) => _edit(() => assign(picked == 0 ? null : picked)),
    ),
  );

  Widget _formatRow(
    AppLocalizations l10n,
    SettingsSearchItem item,
    String title,
    String keyPrefix,
    String? value,
    void Function(String?) assign,
  ) => _locked(
    _isSaving,
    title,
    SettingsChoiceRow<String>(
      searchItem: item,
      keyPrefix: keyPrefix,
      title: title,
      current: value ?? '',
      currentLabel: _formatOptions.contains(value)
          ? null
          : _formatLabel(l10n, value),
      choices: <SettingsChoice<String>>[
        for (final option in _formatOptions)
          SettingsChoice(option ?? '', _formatLabel(l10n, option)),
      ],
      onChanged: (picked) =>
          _edit(() => assign(picked.isEmpty ? null : picked)),
    ),
  );

  String _qualityLabel(AppLocalizations l10n, int? value) {
    return value == null
        ? l10n.playbackSettingsQualityOriginal
        : l10n.playbackSettingsQualityKbps(value);
  }

  String _formatLabel(AppLocalizations l10n, String? value) {
    return value == null
        ? l10n.playbackSettingsFormatOriginal
        : value.toUpperCase();
  }

  Widget _buildExperimentalSection(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    return SettingsCollapsibleGroup(
      leading: const Icon(Icons.science_outlined),
      title: l10n.playbackSettingsExperimentalTitle,
      buildCollapsed: false,
      outerPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        children: <Widget>[
          NavisSwitchListTile(
            contentPadding: _rowPadding,
            value: _matchFlowEnabled,
            onChanged: _isSaving
                ? null
                : (value) => setState(() => _matchFlowEnabled = value),
            title: Text(l10n.matchFlowTitle),
            subtitle: Text(l10n.matchFlowPlaybackSettingsSubtitle),
          ),
          if (_matchFlowEnabled)
            ListTile(
              contentPadding: _rowPadding,
              leading: const Icon(Icons.account_tree_outlined),
              title: Text(l10n.matchFlowManageTitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => NavService.openMatchFlow(context, ref),
            ),
        ],
      ),
    );
  }

  /// How much of the library has ReplayGain data, what the rest plays at, and
  /// where the real fix is. Nothing while loading or for an empty library.
  List<Widget> _buildReplayGainCoverage(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    final stats = ref.watch(replayGainLibraryGainsProvider).asData?.value;
    if (stats == null || stats.total == 0) return const <Widget>[];
    final level = effectiveReplayGainUntaggedDb(
      fixed: _replayGainUntaggedDb,
      auto: ref.watch(replayGainAutoUntaggedDbProvider),
    );
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.outline);
    return <Widget>[
      const SizedBox(height: 8),
      Text(
        l10n.playbackSettingsReplayGainCoverage(
          stats.withData * 100 ~/ stats.total,
          stats.total,
          stats.withData,
        ),
        style: style,
      ),
      Text(
        _replayGainMode == 'off'
            ? l10n.playbackSettingsReplayGainCoverageOff
            : l10n.playbackSettingsReplayGainCoverageRest(
                _replayGainUntaggedDb == null ? 'automatic' : 'fixed',
                _dbText(level),
              ),
        style: style,
      ),
      if (stats.withData < stats.total)
        Text(l10n.playbackSettingsReplayGainCoverageTip, style: style),
    ];
  }

  Widget _buildUntaggedLevel(BuildContext context, AppLocalizations l10n) {
    final theme = Theme.of(context);
    final autoAsync = ref.watch(replayGainAutoUntaggedDbProvider);
    final auto = effectiveReplayGainUntaggedDb(fixed: null, auto: autoAsync);
    final automatic = _replayGainUntaggedDb == null;
    // A preview only exists while a fixed level is being dragged.
    final level = automatic
        ? auto
        : (_untaggedPreview ?? _replayGainUntaggedDb ?? auto);
    String text(double db) =>
        l10n.playbackSettingsReplayGainUntaggedFixed(_dbText(db));

    void commit() {
      // Nothing to commit also keeps this safe when a stepper reports the end
      // of a hold from didUpdateWidget, during build.
      if (_untaggedPreview == null) return;
      setState(() {
        _replayGainUntaggedDb = _untaggedPreview;
        _untaggedPreview = null;
      });
    }

    Widget stepper({required bool up}) {
      return RulerStepButton(
        key: ValueKey<String>('replayGainUntagged-${up ? 'plus' : 'minus'}'),
        icon: up ? Icons.add : Icons.remove,
        tooltip: up
            ? l10n.playbackAdjustmentIncreaseBy(text(1))
            : l10n.playbackAdjustmentDecreaseBy(text(1)),
        // Stays enabled at the limits: onStep returns false there, which ends a
        // hold through the button's normal path (disabling it mid-hold would
        // end the hold during build).
        enabled: !automatic,
        onStep: () {
          if (_isSaving) return false;
          // A whole dB from wherever the ruler sits, like the pitch stepper's
          // semitone; the ruler itself does the fine moves.
          final current = _untaggedPreview ?? level;
          final target = _normalizeUntaggedDb(current + (up ? 1 : -1))!;
          if (target == current) return false;
          setState(() => _untaggedPreview = target);
          return true;
        },
        onEnd: commit,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        NavisSwitchListTile(
          key: const ValueKey<String>('replayGainUntagged-automatic'),
          contentPadding: EdgeInsets.zero,
          value: automatic,
          // Turning it off copies the automatic level, so wait until the
          // library level is known rather than store the fallback.
          onChanged: _isSaving || (automatic && !autoAsync.hasValue)
              ? null
              : (value) => setState(() {
                  _untaggedPreview = null;
                  _replayGainUntaggedDb = value
                      ? null
                      : _normalizeUntaggedDb(auto);
                }),
          title: Text(
            l10n.playbackSettingsReplayGainUntaggedAutomatic(_dbText(auto)),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: <Widget>[
            Expanded(
              child: Text(
                l10n.playbackSettingsReplayGainUntaggedLabel,
                style: theme.textTheme.titleSmall,
              ),
            ),
            Flexible(
              child: Text(
                text(level),
                textAlign: TextAlign.end,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        // The painter puts lower values on the left in every locale, so the
        // row stays LTR like the other rulers.
        Row(
          textDirection: TextDirection.ltr,
          children: <Widget>[
            stepper(up: false),
            Expanded(
              child: AdjustmentRuler(
                key: const ValueKey<String>('replayGainUntagged-ruler'),
                // The pitch and speed ruler, counting in tens of dB: its
                // hundredth lines are 0.1 dB with a click each and its
                // labelled tenths are whole dB with a stronger tick. The value
                // is rounded to hundredths so it equals what the ruler asked
                // for: a mismatch would read as an outside change mid-drag.
                value: roundAdjustment(_normalizeUntaggedDb(level)! / 10),
                label: l10n.playbackSettingsReplayGainUntaggedLabel,
                valueLabel: text(level),
                onChanged: (value) =>
                    setState(() => _untaggedPreview = _tenthsDb(value)),
                onChangeEnd: commit,
                range: const AdjustmentRange(
                  minimum: replayGainMinUntaggedDb / 10,
                  maximum: 0,
                ),
                labelBuilder: (value) => text(_tenthsDb(value)),
                enabled: !automatic && !_isSaving,
                readOnly: automatic,
              ),
            ),
            stepper(up: true),
          ],
        ),
      ],
    );
  }

  void _hydrate(AppSettingsModel settings) {
    _wifiBitRate = settings.wifiMaxBitRate;
    _wifiFormat = settings.wifiFormat;
    _cellularBitRate = settings.cellularMaxBitRate;
    _cellularFormat = settings.cellularFormat;
    _cachedPlaybackFirst = settings.cachedPlaybackFirst;
    _gaplessEnabled = settings.gaplessEnabled || settings.crossfadeEnabled;
    _fastSeekingEnabled = settings.fastSeekingEnabled;
    _lyricWhileSeeking = settings.lyricWhileSeeking;
    _lyricFollowSeeking = settings.lyricFollowSeeking;
    _largeSeekTime = settings.largeSeekTime;
    _prefetchNextOnMobileData = settings.prefetchNextOnMobileData;
    _fullscreenModeLyrics = settings.skipSilenceEnabled;
    _albumQueueEnabled = settings.albumQueueEnabled;
    _queueEndStartAgain = settings.queueEndStartAgain;
    _likedQueueEnabled = settings.likedQueueEnabled;
    _matchFlowEnabled = settings.matchFlowEnabled;

    _crossfadeEnabled = settings.crossfadeEnabled;
    _crossfadeDurationSeconds = settings.crossfadeDurationSeconds;
    _crossfadeType = settings.crossfadeType;
    _replayGainMode = settings.replayGainMode;
    _replayGainLoudness = settings.replayGainLoudness;
    _replayGainPreamp = _normalizeReplayGainPreamp(settings.replayGainPreamp);
    _replayGainUntaggedDb = _normalizeUntaggedDb(settings.replayGainUntaggedDb);
    _untaggedPreview = null;
    _lastSavedSignature = _formSignature();
  }

  void _scheduleAutosave() {
    if (!_didHydrateForm || _isSaving) {
      return;
    }
    final signature = _formSignature();
    _autosaveDebounce?.cancel();
    // Back to what is stored (a preset switched away and back): no write.
    if (signature == _lastSavedSignature) {
      _dropPendingSave();
      return;
    }
    _autosaveDebounce = Timer(
      const Duration(milliseconds: 420),
      () => unawaited(_persistAutosave(signature)),
    );
    _pendingSaves?[this] = _saveForExit;
  }

  bool get _writeRunning => _autosaveDone?.isCompleted == false;

  void _dropPendingSave() {
    if (_autosaveDebounce?.isActive == true || _writeRunning) return;
    // Still open and differing from the row: the next build schedules it.
    if (mounted && !_disposing && _formSignature() != _lastSavedSignature) {
      return;
    }
    _pendingSaves?.remove(this);
  }

  /// The exit step's write (`pendingSavesProvider`): the row only, so the
  /// player is not reconfigured while its position is being saved.
  Future<void> _saveForExit() async {
    _autosaveDebounce?.cancel();
    while (_writeRunning) {
      await _autosaveDone!.future;
    }
    // The write that just ended may have started the timer again.
    _autosaveDebounce?.cancel();
    final signature = _formSignature();
    if (signature != _lastSavedSignature) {
      await _persistAutosave(signature, forExit: true);
      // Its own rebuild may have started a timer; with no frame to cancel it,
      // that would save again and reconfigure the player mid-exit.
      if (_formSignature() == _lastSavedSignature) {
        _autosaveDebounce?.cancel();
        _dropPendingSave();
      }
    }
  }

  String _formSignature() {
    return <Object?>[
      _wifiBitRate,
      _wifiFormat,
      _cellularBitRate,
      _cellularFormat,
      _cachedPlaybackFirst,
      _gaplessEnabled,
      _fastSeekingEnabled,
      _lyricWhileSeeking,
      _lyricFollowSeeking,
      _largeSeekTime,
      _prefetchNextOnMobileData,
      _fullscreenModeLyrics,

      _crossfadeEnabled,
      _crossfadeDurationSeconds,
      _crossfadeType,
      _replayGainMode,
      _replayGainLoudness,
      // Only Custom reads the offset, so seeding it alone is not a change.
      if (_replayGainLoudness == ReplayGainLoudness.custom) _replayGainPreamp,
      _replayGainUntaggedDb,
      _albumQueueEnabled,
      _queueEndStartAgain,
      _likedQueueEnabled,
      _matchFlowEnabled,
    ].join('|');
  }

  Future<void> _persistAutosave(
    String signature, {
    bool forExit = false,
  }) async {
    // A reset owns the settings row until it has re-hydrated the form.
    if (_isSaving) {
      return;
    }
    if (_isAutoSaving) {
      _pendingAutosave = true;
      return;
    }
    // Null when leaving the page: the form is gone by the time dispose flushes.
    if (_formKey.currentState?.validate() == false) {
      return;
    }
    final done = _autosaveDone = Completer<void>();
    _pendingSaves?[this] = _saveForExit;
    if (mounted && !_disposing) {
      setState(() => _isAutoSaving = true);
    }
    try {
      // Build on the stored row, never on defaults: the settings stream has
      // no value while it reloads, and this write replaces the whole row.
      final repository = _saveRepository!;
      final currentSettings =
          (_disposing ? null : ref.read(appSettingsProvider).asData?.value) ??
          await repository.getSettings();
      final wifiFormat = _normalizeFormat(_wifiFormat);
      final cellularFormat = _normalizeFormat(_cellularFormat);
      // Copy the stored row so fields owned by other screens (integrations,
      // ListenBrainz, sync and desktop volume) survive this general save.
      // Appearance and Home sections are protected by targeted-only writers.
      final settings = currentSettings.copyWith(
        wifiMaxBitRate: _wifiBitRate,
        clearWifiBitRate: _wifiBitRate == null,
        wifiFormat: wifiFormat,
        clearWifiFormat: wifiFormat == null,
        cellularMaxBitRate: _cellularBitRate,
        clearCellularBitRate: _cellularBitRate == null,
        cellularFormat: cellularFormat,
        clearCellularFormat: cellularFormat == null,
        cachedPlaybackFirst: _cachedPlaybackFirst,
        gaplessEnabled: _gaplessEnabled || _crossfadeEnabled,
        fastSeekingEnabled: _fastSeekingEnabled,
        lyricWhileSeeking: _lyricWhileSeeking,
        lyricFollowSeeking: _lyricFollowSeeking,
        largeSeekTime: _largeSeekTime,
        prefetchNextOnMobileData: _prefetchNextOnMobileData,
        skipSilenceEnabled: _fullscreenModeLyrics,
        crossfadeEnabled: _crossfadeEnabled,
        crossfadeDurationSeconds: _crossfadeDurationSeconds,
        crossfadeType: _crossfadeType,
        replayGainMode: _replayGainMode,
        replayGainLoudness: _replayGainLoudness,
        replayGainPreamp: _normalizeReplayGainPreamp(_replayGainPreamp),
        replayGainUntaggedDb: _replayGainUntaggedDb,
        clearReplayGainUntaggedDb: _replayGainUntaggedDb == null,
        albumQueueEnabled: _albumQueueEnabled,
        queueEndStartAgain: _queueEndStartAgain,
        matchFlowEnabled: _matchFlowEnabled,
        likedQueueEnabled: _likedQueueEnabled,
      );
      await repository.saveSettings(settings);
      // A row received before this save is older than the form.
      if (mounted && !_disposing) {
        _shownSettings = ref.read(appSettingsProvider).asData?.value;
      }
      if (!forExit) await _saveHandler?.applyRuntimeSettings();
      _lastSavedSignature = signature;
    } on Object catch (error) {
      // The row may or may not hold this write (the apply can fail after it),
      // so no form state counts as stored until a save succeeds.
      _lastSavedSignature = '';
      if (forExit || !mounted || _disposing) {
        AppLogger.warning(
          'Playback settings save on exit or after leaving failed: '
          '${error.runtimeType}.',
        );
        return;
      }
      final l10n = AppLocalizations.of(context)!;
      showAppNotice(
        context,
        message: l10n.playbackSettingsSaveFailure,
        level: AppNoticeLevel.error,
      );
    } finally {
      if (mounted && !_disposing) {
        setState(() => _isAutoSaving = false);
      } else {
        _isAutoSaving = false;
      }
      done.complete();
      if (_pendingAutosave) {
        _pendingAutosave = false;
        if (!_disposing) {
          _scheduleAutosave();
        } else if (_formSignature() != _lastSavedSignature) {
          // No debounce timer once the page is gone: write the newer choice now.
          unawaited(_persistAutosave(_formSignature()));
        }
      }
      _dropPendingSave();
    }
  }

  Future<void> _setPrefetchNextOnMobileData(bool value) async {
    if (!value) {
      final l10n = AppLocalizations.of(context)!;
      final confirmed = await showConfirmDialog(
        context,
        title: l10n.playbackSettingsPrefetchNextOffTitle,
        message: isDesktopRuntime
            ? l10n.playbackSettingsPrefetchNextOffMeteredMessage
            : l10n.playbackSettingsPrefetchNextOffMessage,
        confirmLabel: l10n.playbackSettingsPrefetchNextOffConfirm,
      );
      if (!confirmed || !mounted) return;
    }
    setState(() => _prefetchNextOnMobileData = value);
  }

  void _setGaplessEnabled(bool value) {
    setState(() {
      _gaplessEnabled = value;
      if (!value && _crossfadeEnabled) {
        _crossfadeEnabled = false;
      }
    });
  }

  void _setCrossfadeEnabled(bool value) {
    setState(() {
      _crossfadeEnabled = value;
      if (value) {
        _gaplessEnabled = true;
      }
    });
  }

  Future<void> _resetDefaults() async {
    final l10n = AppLocalizations.of(context)!;
    setState(() => _isSaving = true);
    // Drop the queued autosave and let a running one finish first, so neither
    // can write the old form values back over the defaults.
    _autosaveDebounce?.cancel();
    _pendingSaves?.remove(this);
    _pendingAutosave = false;
    // Read everything before the first await: leaving the page while a save
    // drains must not cancel the reset, and ref is unusable once disposed.
    final repository = ref.read(settingsRepositoryProvider);
    final adjustments = ref.read(playbackAdjustmentsProvider.notifier);
    final equalizer = ref.read(equalizerProvider.notifier);
    final handler = ref.read(audioHandlerProvider);
    try {
      await _autosaveDone?.future;
      await repository.resetPlaybackDefaults();
      await adjustments.selectPreset(PlaybackPreset.noneId);
      await equalizer.reset();
      final persisted = await repository.getSettings();
      if (handler != null) {
        await handler.applyRuntimeSettings();
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _shownSettings = ref.read(appSettingsProvider).asData?.value;
        _hydrate(persisted);
      });
    } on Object {
      if (!mounted) {
        return;
      }
      showAppNotice(
        context,
        message: l10n.playbackSettingsResetFailure,
        level: AppNoticeLevel.error,
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  String? _normalizeFormat(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return null;
    }
    return trimmed.toLowerCase();
  }

  /// A stored level outside the ruler (or finer than 0.1 dB) snaps to the
  /// nearest tenth of a dB on it; null stays Automatic.
  double? _normalizeUntaggedDb(double? value) => value == null
      ? null
      : (value.clamp(replayGainMinUntaggedDb, 0.0) * 10).round() / 10;

  /// dB for a ruler value in tens of dB, rounded so float noise never shows
  /// or reaches storage.
  double _tenthsDb(double tens) => (tens * 100).round() / 10;

  /// Rounds to the ruler's tenth first, so an Automatic level such as -0.04
  /// reads "0", never "-0.0".
  String _dbText(double db) {
    final tenths = (db * 10).round() / 10;
    return tenths.toStringAsFixed(tenths == tenths.roundToDouble() ? 0 : 1);
  }

  double _normalizeReplayGainPreamp(double value) {
    return value.clamp(replayGainMinOffsetDb, replayGainMaxOffsetDb);
  }

  /// A dB figure with one decimal and a true minus sign ("−11.0", "+7.0").
  String _signedDb(double db, {bool plus = false}) {
    final text = db.abs().toStringAsFixed(1);
    return db < 0 ? '\u2212$text' : (plus ? '+$text' : text);
  }

  /// Choosing Custom starts from the offset in effect now (Normal is +4 dB),
  /// so the slider opens where the song levels already are.
  void _chooseLoudness(ReplayGainLoudness next) {
    if (_isSaving || next == _replayGainLoudness) return;
    setState(() {
      if (next == ReplayGainLoudness.custom) {
        _replayGainPreamp = _normalizeReplayGainPreamp(
          replayGainOffsetDb(_replayGainLoudness, _replayGainPreamp),
        );
      }
      _replayGainLoudness = next;
    });
  }

  /// The Loudness value row (its sheet lists the four presets) and, for Custom,
  /// its slider.
  Widget _buildLoudness(
    BuildContext context,
    AppLocalizations l10n, {
    required bool boost,
    required bool limiter,
  }) {
    final theme = Theme.of(context);
    final offset = replayGainOffsetDb(_replayGainLoudness, _replayGainPreamp);
    final custom = _replayGainLoudness == ReplayGainLoudness.custom;
    final tiles = <(ReplayGainLoudness, String, String)>[
      (
        ReplayGainLoudness.quiet,
        l10n.playbackSettingsLoudnessQuiet,
        l10n.playbackSettingsLoudnessQuietSubtitle,
      ),
      (
        ReplayGainLoudness.normal,
        l10n.playbackSettingsLoudnessNormal,
        l10n.playbackSettingsLoudnessNormalSubtitle,
      ),
      (
        ReplayGainLoudness.loud,
        l10n.playbackSettingsLoudnessLoud,
        // Without boost the shared line below says what Loud can do.
        !boost
            ? l10n.playbackSettingsLoudnessLoudSubtitleNoBoost
            : limiter
            ? l10n.playbackSettingsLoudnessLoudSubtitle
            : l10n.playbackSettingsLoudnessLoudSubtitleNoLimiter,
      ),
      (
        ReplayGainLoudness.custom,
        l10n.playbackSettingsLoudnessCustom,
        l10n.playbackSettingsLoudnessCustomSubtitle(
          _signedDb(_referenceLufs + offset),
          _signedDb(offset, plus: true),
        ),
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        HighlightedAppearanceOption(
          highlight: SetupHighlight.loudnessPresets,
          builder: (context, adornment) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // Values are the enum names: the sheet keys its tiles
              // `loudness-<name>`.
              _locked(
                _isSaving,
                l10n.playbackSettingsLoudnessLabel,
                SettingsChoiceRow<String>(
                  searchItem: null,
                  key: const ValueKey('playbackSettingsLoudness'),
                  keyPrefix: 'loudness',
                  title: l10n.playbackSettingsLoudnessLabel,
                  subtitle: tiles
                      .firstWhere((t) => t.$1 == _replayGainLoudness)
                      .$3,
                  current: _replayGainLoudness.name,
                  choices: <SettingsChoice<String>>[
                    for (final (value, title, subtitle) in tiles)
                      SettingsChoice(value.name, title, subtitle: subtitle),
                  ],
                  onChanged: (name) =>
                      _chooseLoudness(ReplayGainLoudness.values.byName(name)),
                ),
              ),
              if (adornment != null)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 16),
                  child: adornment,
                ),
            ],
          ),
        ),
        if (custom)
          Padding(
            padding: _rowPadding,
            child: Semantics(
              label: l10n.playbackSettingsLoudnessLabel,
              child: NavisSlider(
                key: const ValueKey<String>('loudness-custom-slider'),
                value: _normalizeReplayGainPreamp(_replayGainPreamp),
                min: replayGainMinOffsetDb,
                max: replayGainMaxOffsetDb,
                divisions: 28,
                label: '${_signedDb(offset, plus: true)} dB',
                semanticFormatterCallback: (value) =>
                    '${_signedDb(_normalizeReplayGainPreamp(value), plus: true)} dB',
                onChanged: _isSaving
                    ? null
                    : (value) => setState(
                        () => _replayGainPreamp = _normalizeReplayGainPreamp(
                          value,
                        ),
                      ),
              ),
            ),
          ),
        if (!boost)
          Padding(
            padding: _rowPadding,
            child: Text(
              l10n.playbackSettingsLoudnessNoBoost,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _autosaveDebounce?.cancel();
    _disposing = true;
    if (_didHydrateForm) {
      final signature = _formSignature();
      // A running save has not moved _lastSavedSignature yet: a form switched
      // back matches it, so queue behind that write and compare when it ends.
      if (_isAutoSaving || signature != _lastSavedSignature) {
        unawaited(_persistAutosave(signature));
      }
    }
    _dropPendingSave();
    super.dispose();
  }
}
