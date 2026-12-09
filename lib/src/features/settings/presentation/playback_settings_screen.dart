import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_next_track_hint.dart';
import 'package:navis/src/features/casting/presentation/cast_known_devices_section.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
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
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';

class PlaybackSettingsScreen extends ConsumerStatefulWidget {
  const new({this.focus, super.key});

  /// Scrolls to the ReplayGain section once the settings have loaded (the
  /// link from holding the ReplayGain line on Now Playing).
  /// The row to scroll to and highlight, from a search result.
  final SettingsSearchItem? focus;

  @override
  ConsumerState<PlaybackSettingsScreen> createState() =>
      _PlaybackSettingsScreenState();
}

class _PlaybackSettingsScreenState
    extends ConsumerState<PlaybackSettingsScreen> {
  /// The loudness ReplayGain targets at a 0 dB offset (RG 2.0 reference).
  static const double _referenceLufs = -18;
  static const List<int?> _qualityOptions = <int?>[
    null,
    320,
    256,
    192,
    128,
    96,
  ];
  static const List<String?> _formatOptions = <String?>[
    null,
    'mp3',
    'aac',
    'opus',
    'vorbis',
  ];

  final _formKey = GlobalKey<FormState>();

  int? _wifiBitRate;
  String? _wifiFormat;
  int? _cellularBitRate;
  String? _cellularFormat;
  bool _cachedPlaybackFirst = false;
  bool _scrobbleEnabled = true;
  bool _gaplessEnabled = true;
  bool _fastSeekingEnabled = true;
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
  bool _experimentalExpanded = false;
  String _lastSavedSignature = '';
  Timer? _autosaveDebounce;
  Completer<void>? _autosaveDone;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final settingsAsync = ref.watch(appSettingsProvider);
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;

    settingsAsync.whenData((settings) {
      if (_didHydrateForm) {
        return;
      }
      _didHydrateForm = true;
      _hydrate(settings);
    });

    return Scaffold(
      appBar: AppBar(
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
    _scheduleAutosave();
    final desktopMode = resolveAdaptiveContextFor(context).useDesktopShell;
    final columnCount = settingsColumnCount(context);
    final twoColumns = columnCount >= 2;
    final threeColumns = columnCount == 3;

    // The scope keeps the Loudness "New" tag up for the whole visit.
    return SettingsFocusScope(
      focus: widget.focus,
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
                desktopMode ? 24 : 16,
                desktopMode ? 24 : 16,
                desktopMode ? 24 : 16,
                16 + dockInset,
              ),
              children: <Widget>[
                Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: SettingsColumns.split(context, <Widget>[
                      _sectionHeader(
                        l10n.playbackSettingsQueueSectionTitle,
                        first: true,
                        item: SettingsSearchItem.queue,
                      ),
                      // A form field keeps its first value, so a reset must rebuild it.
                      KeyedSubtree(
                        key: ValueKey<bool>(_queueEndStartAgain),
                        child: DropdownButtonFormField<bool>(
                          key: const ValueKey('playbackSettingsQueueEnd'),
                          isExpanded: true,
                          initialValue: _queueEndStartAgain,
                          decoration: InputDecoration(
                            labelText: l10n.playbackSettingsQueueEndLabel,
                            helperText: l10n.playbackSettingsQueueEndHint,
                            helperMaxLines: 3,
                          ),
                          items: <DropdownMenuItem<bool>>[
                            DropdownMenuItem(
                              value: true,
                              child: Text(
                                l10n.playbackSettingsQueueEndStartAgain,
                              ),
                            ),
                            DropdownMenuItem(
                              value: false,
                              child: Text(l10n.playbackSettingsQueueEndStop),
                            ),
                          ],
                          onChanged: _isSaving
                              ? null
                              : (value) {
                                  if (value != null) {
                                    setState(() => _queueEndStartAgain = value);
                                  }
                                },
                        ),
                      ),
                      const SizedBox(height: 12),
                      NavisSwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _albumQueueEnabled,
                        onChanged: _isSaving
                            ? null
                            : (value) =>
                                  setState(() => _albumQueueEnabled = value),
                        title: Text(l10n.playbackSettingsAlbumQueueTitle),
                        subtitle: Text(l10n.playbackSettingsAlbumQueueSubtitle),
                      ),
                      if (_albumQueueEnabled)
                        Padding(
                          padding: const EdgeInsets.only(left: 16),
                          child: NavisSwitchListTile(
                            contentPadding: EdgeInsets.zero,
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
                      _sectionHeader(
                        l10n.playbackSettingsTransitionsSectionTitle,
                        item: SettingsSearchItem.transitions,
                      ),
                      NavisSwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        value: _gaplessEnabled,
                        onChanged: _isSaving ? null : _setGaplessEnabled,
                        title: Text(l10n.playbackSettingsGaplessTitle),
                        subtitle: Text(l10n.playbackSettingsGaplessSubtitle),
                      ),
                      if (_gaplessEnabled) ...<Widget>[
                        Padding(
                          padding: const EdgeInsets.only(left: 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              NavisSwitchListTile(
                                contentPadding: EdgeInsets.zero,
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
                                      : l10n.playbackSettingsCrossfadeEnableSubtitle,
                                ),
                              ),
                              if (_crossfadeEnabled && !castNoCrossfade) ...[
                                Text(
                                  l10n.playbackSettingsCrossfadeDurationLabel(
                                    _crossfadeDurationSeconds,
                                  ),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                NavisSlider(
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
                                const SizedBox(height: 8),
                                DropdownButtonFormField<String>(
                                  isExpanded: true,
                                  initialValue: _crossfadeType,
                                  decoration: InputDecoration(
                                    labelText:
                                        l10n.playbackSettingsCrossfadeTypeLabel,
                                  ),
                                  items: [
                                    DropdownMenuItem(
                                      value: 'normal',
                                      child: Text(
                                        l10n.playbackSettingsCrossfadeTypeNormal,
                                      ),
                                    ),
                                    DropdownMenuItem(
                                      value: 'smart',
                                      child: Text(
                                        l10n.playbackSettingsCrossfadeTypeSmart,
                                      ),
                                    ),
                                  ],
                                  onChanged: _isSaving
                                      ? null
                                      : (value) {
                                          if (value != null) {
                                            setState(
                                              () => _crossfadeType = value,
                                            );
                                          }
                                        },
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _crossfadeType == 'smart'
                                      ? l10n.playbackSettingsCrossfadeTypeSmartDescription
                                      : l10n.playbackSettingsCrossfadeTypeNormalDescription,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .outline,
                                      ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                      // Three columns: Queue + Transitions | Volume + Speed |
                      // Streaming + Lyrics + Scrobbling (design heights
                      // 614/998/1020).
                      const SettingsColumnBreak(
                        columns: <int>{3},
                        crossAxisAlignment: CrossAxisAlignment.start,
                      ),
                      _sectionHeader(
                        l10n.playbackSettingsVolumeSectionTitle,
                        first: threeColumns,
                        item: SettingsSearchItem.replayGain,
                      ),
                      Text(
                        castNoReplayGain
                            ? l10n.castNotAvailableWhileCasting
                            : !boost
                            ? l10n.playbackSettingsReplayGainIntro
                            : limiter
                            ? l10n.playbackSettingsReplayGainIntroBoost
                            : l10n.playbackSettingsReplayGainIntroBoostNoLimiter,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: _replayGainMode,
                        decoration: InputDecoration(
                          labelText: l10n.playbackSettingsReplayGainModeLabel,
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'off',
                            child: Text(l10n.playbackSettingsReplayGainModeOff),
                          ),
                          DropdownMenuItem(
                            value: 'smart',
                            child: Text(
                              l10n.playbackSettingsReplayGainModeSmart,
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'track',
                            child: Text(
                              l10n.playbackSettingsReplayGainModeTrack,
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'album',
                            child: Text(
                              l10n.playbackSettingsReplayGainModeAlbum,
                            ),
                          ),
                        ],
                        onChanged: _isSaving || castNoReplayGain
                            ? null
                            : (value) {
                                if (value != null) {
                                  setState(() {
                                    _replayGainMode = value;
                                    _untaggedPreview = null;
                                  });
                                }
                              },
                      ),
                      const SizedBox(height: 4),
                      Text(
                        switch (_replayGainMode) {
                          'off' =>
                            l10n.playbackSettingsReplayGainModeOffDescription,
                          'smart' =>
                            l10n.playbackSettingsReplayGainModeSmartDescription,
                          'track' =>
                            l10n.playbackSettingsReplayGainModeTrackDescription,
                          _ =>
                            l10n.playbackSettingsReplayGainModeAlbumDescription,
                        },
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ),
                      const CastNextTrackHint(),
                      if (!castNoReplayGain)
                        ..._buildReplayGainCoverage(context, l10n),
                      if (_replayGainMode != 'off' && !castNoReplayGain) ...[
                        const SizedBox(height: 12),
                        ..._buildLoudness(
                          context,
                          l10n,
                          boost: boost,
                          limiter: limiter,
                        ),
                        const SizedBox(height: 12),
                        _buildUntaggedLevel(context, l10n),
                        const SizedBox(height: 4),
                        Text(
                          l10n.playbackSettingsReplayGainUntaggedSubtitle,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.outline,
                              ),
                        ),
                      ],
                      _sectionHeader(
                        l10n.playbackSpeedPitchTitle,
                        item: SettingsSearchItem.speedPitch,
                      ),
                      if (castNoSpeed)
                        Text(
                          l10n.castNotAvailableWhileCasting,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                color: Theme.of(context).colorScheme.outline,
                              ),
                        )
                      else
                        const PlaybackAdjustmentPanel(showHeader: false),
                      // Two columns: everything before Streaming | the rest
                      // (about 1035/760 against 660/1135 when the break sat
                      // before Speed).
                      const SettingsColumnBreak(
                        columns: <int>{2, 3},
                        crossAxisAlignment: CrossAxisAlignment.start,
                      ),
                      _sectionHeader(
                        l10n.playbackSettingsStreamingSectionTitle,
                        first: twoColumns,
                        item: SettingsSearchItem.streamingQuality,
                      ),
                      Text(
                        l10n.playbackSettingsWifiSectionTitle,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<int?>(
                        isExpanded: true,
                        initialValue: _wifiBitRate,
                        decoration: InputDecoration(
                          labelText: l10n.playbackSettingsWifiQualityLabel,
                        ),
                        items: _qualityOptions
                            .map(
                              (value) => DropdownMenuItem<int?>(
                                value: value,
                                child: Text(_qualityLabel(l10n, value)),
                              ),
                            )
                            .toList(growable: false),
                        onChanged: _isSaving
                            ? null
                            : (value) => setState(() => _wifiBitRate = value),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String?>(
                        isExpanded: true,
                        initialValue: _wifiFormat,
                        decoration: InputDecoration(
                          labelText: l10n.playbackSettingsWifiFormatLabel,
                        ),
                        items: _formatOptions
                            .map(
                              (value) => DropdownMenuItem<String?>(
                                value: value,
                                child: Text(_formatLabel(l10n, value)),
                              ),
                            )
                            .toList(growable: false),
                        onChanged: _isSaving
                            ? null
                            : (value) => setState(() => _wifiFormat = value),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        l10n.playbackSettingsCellularSectionTitle,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<int?>(
                        isExpanded: true,
                        initialValue: _cellularBitRate,
                        decoration: InputDecoration(
                          labelText: l10n.playbackSettingsCellularQualityLabel,
                        ),
                        items: _qualityOptions
                            .map(
                              (value) => DropdownMenuItem<int?>(
                                value: value,
                                child: Text(_qualityLabel(l10n, value)),
                              ),
                            )
                            .toList(growable: false),
                        onChanged: _isSaving
                            ? null
                            : (value) =>
                                  setState(() => _cellularBitRate = value),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String?>(
                        isExpanded: true,
                        initialValue: _cellularFormat,
                        decoration: InputDecoration(
                          labelText: l10n.playbackSettingsCellularFormatLabel,
                        ),
                        items: _formatOptions
                            .map(
                              (value) => DropdownMenuItem<String?>(
                                value: value,
                                child: Text(_formatLabel(l10n, value)),
                              ),
                            )
                            .toList(growable: false),
                        onChanged: _isSaving
                            ? null
                            : (value) =>
                                  setState(() => _cellularFormat = value),
                      ),
                      const SizedBox(height: 12),
                      SettingsSearchTarget(
                        item: SettingsSearchItem.cachedPlayback,
                        child: NavisSwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _cachedPlaybackFirst,
                          onChanged: _isSaving
                              ? null
                              : (value) => setState(
                                  () => _cachedPlaybackFirst = value,
                                ),
                          title: Text(l10n.playbackSettingsCachedFirstTitle),
                          subtitle: Text(
                            l10n.playbackSettingsCachedFirstSubtitle,
                          ),
                        ),
                      ),
                      SettingsSearchTarget(
                        item: SettingsSearchItem.prefetchNext,
                        child: NavisSwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _prefetchNextOnMobileData,
                          onChanged: _isSaving
                              ? null
                              : _setPrefetchNextOnMobileData,
                          title: Text(l10n.playbackSettingsPrefetchNextTitle),
                          subtitle: Text(
                            l10n.playbackSettingsPrefetchNextSubtitle,
                          ),
                        ),
                      ),
                      if (navisFastSeekSupported())
                        NavisSwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _fastSeekingEnabled,
                          onChanged: _isSaving
                              ? null
                              : (value) =>
                                    setState(() => _fastSeekingEnabled = value),
                          title: Text(l10n.playbackSettingsFastSeekingTitle),
                          subtitle: Text(
                            l10n.playbackSettingsFastSeekingSubtitle,
                          ),
                        ),
                      const CastKnownDevicesSection(),
                      _sectionHeader(l10n.playbackSettingsLyricsSectionTitle),
                      SettingsSearchTarget(
                        item: SettingsSearchItem.lyrics,
                        child: NavisSwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _fullscreenModeLyrics,
                          onChanged: _isSaving
                              ? null
                              : (value) => setState(
                                  () => _fullscreenModeLyrics = value,
                                ),
                          title: Text(
                            l10n.playbackSettingsFullscreenLyricsTitle,
                          ),
                          subtitle: Text(
                            l10n.playbackSettingsFullscreenLyricsSubtitle,
                          ),
                        ),
                      ),
                      _sectionHeader(
                        l10n.playbackSettingsScrobblingSectionTitle,
                      ),
                      SettingsSearchTarget(
                        item: SettingsSearchItem.scrobbling,
                        child: NavisSwitchListTile(
                          key: const ValueKey('playbackSettingsScrobbleToggle'),
                          contentPadding: EdgeInsets.zero,
                          value: _scrobbleEnabled,
                          onChanged: _isSaving
                              ? null
                              : (value) =>
                                    setState(() => _scrobbleEnabled = value),
                          title: Text(l10n.playbackSettingsScrobbleTitle),
                          subtitle: Text(l10n.playbackSettingsScrobbleSubtitle),
                        ),
                      ),
                      const SizedBox(height: 24),
                      _buildExperimentalSection(context, l10n),
                      const SizedBox(height: 20),
                      Row(
                        children: <Widget>[
                          if (_isAutoSaving)
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          if (_isAutoSaving) const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              _isAutoSaving
                                  ? l10n.playbackSettingsFooterSaving
                                  : l10n.playbackSettingsFooterIdle,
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
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: _isSaving ? null : _resetDefaults,
                        child: Text(l10n.playbackSettingsResetAction),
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

  Widget _sectionHeader(
    String title, {
    bool first = false,
    SettingsSearchItem? item,
  }) {
    final header = NavisSectionHeader(
      title: title,
      compact: true,
      maxLines: null,
      padding: EdgeInsetsDirectional.only(top: first ? 0 : 24, bottom: 8),
    );
    return item == null
        ? header
        : SettingsSearchTarget(item: item, child: header);
  }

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
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: NavisShapeData.of(context).mdAll,
      child: Column(
        children: <Widget>[
          InkWell(
            borderRadius: NavisShapeData.of(context).mdAll,
            onTap: () {
              setState(() {
                _experimentalExpanded = !_experimentalExpanded;
              });
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.science_outlined,
                    size: 22,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      l10n.playbackSettingsExperimentalTitle,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  AnimatedRotation(
                    turns: _experimentalExpanded ? 0.5 : 0,
                    duration: MotionPolicy.of(context).surface,
                    curve: Curves.easeOutCubic,
                    child: const Icon(Icons.keyboard_arrow_down_rounded),
                  ),
                ],
              ),
            ),
          ),
          ClipRect(
            child: AnimatedAlign(
              alignment: Alignment.topCenter,
              heightFactor: _experimentalExpanded ? 1 : 0,
              duration: MotionPolicy.of(context).surface,
              curve: Curves.easeOutCubic,
              child: AnimatedOpacity(
                opacity: _experimentalExpanded ? 1 : 0,
                duration: MotionPolicy.of(context).surface,
                curve: Curves.easeOutCubic,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                  child: Column(
                    children: _buildExperimentalControls(context, l10n),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildExperimentalControls(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    return <Widget>[
      NavisSwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _matchFlowEnabled,
        onChanged: _isSaving
            ? null
            : (value) => setState(() => _matchFlowEnabled = value),
        title: Text(l10n.matchFlowTitle),
        subtitle: Text(l10n.matchFlowPlaybackSettingsSubtitle),
      ),
      if (_matchFlowEnabled)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.account_tree_outlined),
          title: Text(l10n.matchFlowManageTitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => NavService.openMatchFlow(context, ref),
        ),
    ];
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
    _scrobbleEnabled = settings.scrobbleEnabled;
    _gaplessEnabled = settings.gaplessEnabled || settings.crossfadeEnabled;
    _fastSeekingEnabled = settings.fastSeekingEnabled;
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
      return;
    }
    _autosaveDebounce = Timer(
      const Duration(milliseconds: 420),
      () => unawaited(_persistAutosave(signature)),
    );
  }

  String _formSignature() {
    return <Object?>[
      _wifiBitRate,
      _wifiFormat,
      _cellularBitRate,
      _cellularFormat,
      _cachedPlaybackFirst,
      _scrobbleEnabled,
      _gaplessEnabled,
      _fastSeekingEnabled,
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

  Future<void> _persistAutosave(String signature) async {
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
        scrobbleEnabled: _scrobbleEnabled,
        gaplessEnabled: _gaplessEnabled || _crossfadeEnabled,
        fastSeekingEnabled: _fastSeekingEnabled,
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
      await _saveHandler?.applyRuntimeSettings();
      _lastSavedSignature = signature;
    } on Object catch (error) {
      if (!mounted || _disposing) {
        AppLogger.warning(
          'Playback settings save after leaving the page failed: '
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
        if (_disposing) {
          // No debounce timer once the page is gone: write the newer choice now.
          unawaited(_persistAutosave(_formSignature()));
        } else {
          _scheduleAutosave();
        }
      }
    }
  }

  Future<void> _setPrefetchNextOnMobileData(bool value) async {
    if (!value) {
      final l10n = AppLocalizations.of(context)!;
      final confirmed = await showConfirmDialog(
        context,
        title: l10n.playbackSettingsPrefetchNextOffTitle,
        message: l10n.playbackSettingsPrefetchNextOffMessage,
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
        _hydrate(persisted);
      });
      showAppNotice(
        context,
        message: l10n.playbackSettingsResetSuccess,
        level: AppNoticeLevel.success,
      );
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

  /// The Loudness label, the four preset tiles and, for Custom, its slider.
  List<Widget> _buildLoudness(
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
    return <Widget>[
      HighlightedAppearanceOption(
        highlight: SetupHighlight.loudnessPresets,
        builder: (context, adornment) => titleWithAdornment(
          l10n.playbackSettingsLoudnessLabel,
          adornment,
          style: theme.textTheme.titleSmall,
        ),
      ),
      RadioGroup<ReplayGainLoudness>(
        groupValue: _replayGainLoudness,
        onChanged: (value) {
          if (value != null) _chooseLoudness(value);
        },
        child: Column(
          children: <Widget>[
            for (final (value, title, subtitle) in tiles)
              RadioListTile<ReplayGainLoudness>(
                key: ValueKey<String>('loudness-${value.name}'),
                contentPadding: EdgeInsets.zero,
                value: value,
                title: Text(title),
                subtitle: Text(subtitle),
              ),
          ],
        ),
      ),
      if (custom)
        Semantics(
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
                    () => _replayGainPreamp = _normalizeReplayGainPreamp(value),
                  ),
          ),
        ),
      if (!boost)
        Text(
          l10n.playbackSettingsLoudnessNoBoost,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.outline,
          ),
        ),
    ];
  }

  @override
  void dispose() {
    _autosaveDebounce?.cancel();
    _disposing = true;
    if (_didHydrateForm) {
      final signature = _formSignature();
      if (signature != _lastSavedSignature) {
        unawaited(_persistAutosave(signature));
      }
    }
    super.dispose();
  }
}
