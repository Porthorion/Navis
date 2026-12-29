part of 'app_shell.dart';

class _DesktopPlayerBar extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.playback,
    required this.songTitle,
    required this.songArtist,
    required this.songArtists,
    required this.artistId,
    required this.albumId,
    required this.coverArtId,
    required this.coverArtUrl,
    required this.isExternalSource,
    required this.onToggleQueue,
    required this.onToggleInfo,
    required this.sidePanelTab,
    required this.queueToggleFocusNode,
    required this.lyricsActive,
    required this.onToggleLyrics,
    required this.onOpenNowPlaying,
  });

  final PlaybackSnapshot playback;
  final String? songTitle;
  final String? songArtist;
  final List<ArtistRef>? songArtists;
  final String? artistId;
  final String? albumId;
  final String? coverArtId;
  final String? coverArtUrl;
  final bool isExternalSource;
  final VoidCallback onToggleQueue;
  final VoidCallback onToggleInfo;

  /// The side panel tab on screen, or null; its button reads as active.
  final String? sidePanelTab;
  final FocusNode queueToggleFocusNode;
  final bool lyricsActive;
  final VoidCallback onToggleLyrics;

  /// Opens the Now Playing stage from the cover.
  final VoidCallback onOpenNowPlaying;

  @override
  ConsumerState<_DesktopPlayerBar> createState() => _DesktopPlayerBarState();
}

class _DesktopPlayerBarState extends ConsumerState<_DesktopPlayerBar> {
  double? _dragSliderValue;
  late final _seekDrag = SeekDragPreview(() => ref.read(audioHandlerProvider));

  @override
  void dispose() {
    _seekDrag.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(_DesktopPlayerBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playback.currentSongId != oldWidget.playback.currentSongId ||
        widget.playback.currentIndex != oldWidget.playback.currentIndex) {
      _seekDrag.drop();
      _dragSliderValue = null;
    }
  }

  /// The radio credit [runs] is always one clipped line: the bar height
  /// budgets one artist line, and further credits wrap out of view.
  Widget _radioArtistLine(BuildContext context, Widget runs) {
    return SizedBox(
      height: scaledLineHeight(context, Theme.of(context).textTheme.bodySmall),
      child: ClipRect(
        child: OverflowBox(
          alignment: AlignmentDirectional.topStart,
          maxHeight: double.infinity,
          child: runs,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = Theme.of(context).colorScheme;
    final playback = widget.playback;
    final playbackVolume = ref.watch(playbackVolumeProvider);
    final hasPlayback =
        playback.isRadioMode ||
        (playback.currentSongId ?? '').trim().isNotEmpty;
    final hasResumableQueue = playback.queueSongIds.isNotEmpty;
    final canOpenQueue = hasPlayback && hasResumableQueue;
    final isPlaying = playback.playing;
    final title = !hasPlayback
        ? l10n.desktopNothingPlaying
        : (widget.songTitle == null || widget.songTitle!.trim().isEmpty)
        ? l10n.miniPlayerUnknownTrack
        : widget.songTitle!;
    final artist = !hasPlayback
        ? l10n.desktopChooseSomething
        : (widget.songArtist == null || widget.songArtist!.trim().isEmpty)
        ? l10n.miniPlayerUnknownArtist
        : widget.songArtist!;
    final resolvedArtistId = (widget.artistId ?? '').trim();
    final canOpenArtist =
        !playback.isRadioMode &&
        (resolvedArtistId.isNotEmpty ||
            (widget.songArtist ?? '').trim().isNotEmpty);

    final artistButtonStyle = TextButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      alignment: AlignmentDirectional.centerStart,
      foregroundColor: colors.onSurfaceVariant,
    );

    // Position and buffer ticks (5-10 Hz) are watched only by the progress
    // leaf below, so the rest of the bar does not rebuild on every tick.
    final duration = playback.duration;
    final durationMs = duration.inMilliseconds;
    final canSeek = !playback.isRadioMode && durationMs > 0;
    final sliderMax = canSeek ? durationMs.toDouble() : 1.0;

    final mix = ref.watch(preferredMixViewProvider);
    final mixActive = mix.active;
    final mixLoading = mix.loading;
    final mixSeedSongId = playback.currentSongId;
    final canToggleMix =
        mixSeedSongId != null && mixSeedSongId.trim().isNotEmpty;
    final mixSeedUnavailable =
        canToggleMix &&
        mix.legacyMode &&
        !serverMixSeedAvailable(ref, mixSeedSongId);
    final canToggleLegacyMix = canToggleMix && !mixSeedUnavailable;

    final repeatMode = playback.repeatMode;
    final repeat = repeatPresentation(repeatMode, l10n);
    final repeatTooltip = repeat.tooltip;
    final repeatIcon = repeat.icon;
    final isRepeatActive = repeat.active;
    final barColor = NavisColorStyleData.of(context).oled
        ? colors.surface
        : Color.alphaBlend(
            colors.primary.withValues(alpha: 0.024),
            colors.surfaceContainerLow,
          );

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.55)),
        ),
      ),
      child: Material(
        key: const ValueKey<String>('desktopPlayerBar'),
        color: barColor,
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: DesktopPlaybackProgress.playerHeight(context),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxWidth = constraints.maxWidth;
                if (maxWidth < 700) {
                  return const SizedBox.expand();
                }
                final castingEnabled = ref.watch(castingEnabledProvider);
                final castSeekOk = !ref.watch(
                  castFeatureUnavailableProvider(CastFeature.seek),
                );
                final castEqHidden = ref.watch(
                  castFeatureUnavailableProvider(CastFeature.eq),
                );
                // Three capped clusters centred in the window (S3b); the
                // geometry is pure, see desktopPlayerBarClusters.
                final clusters = desktopPlayerBarClusters(
                  maxWidth,
                  actions: castingEnabled ? 6 : 5,
                );
                final slot = clusters.slot;
                // Keep transport sizes stable when text increases bar height.
                const controlButtonExtent = 36.0;
                const primaryControlExtent = 40.0;
                final actionButtonExtent = clusters.oneRow ? 40.0 : 32.0;
                final actionIconSize = clusters.oneRow ? 24.0 : 18.0;
                const controlIconSize = 20.0;
                const primaryIconSize = 24.0;
                const coverSize = 48.0;
                const verticalInset = 4.0;
                const sliderTrackHeight = 2.5;
                const sliderThumbRadius = 4.0;
                const sliderOverlayRadius = 8.0;
                final quickControlStyle = IconButton.styleFrom(
                  minimumSize: const Size.square(controlButtonExtent),
                  maximumSize: const Size.square(controlButtonExtent),
                  shape: const CircleBorder(),
                  padding: EdgeInsets.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                );
                Future<void> skipForwardOrStopRadio() async {
                  final handler = ref.read(audioHandlerProvider);
                  if (handler == null) {
                    return;
                  }
                  if (playback.isRadioMode) {
                    await handler.stopRadio();
                  } else {
                    await handler.skipToNext();
                  }
                }

                void skipBackward() {
                  if (playback.isRadioMode) {
                    return;
                  }
                  unawaited(ref.read(audioHandlerProvider)?.skipToPrevious());
                }

                Future<void> setPlaybackVolume(
                  double rawValue, {
                  required String source,
                  bool logChange = false,
                }) async {
                  final volumeNotifier = ref.read(
                    playbackVolumeProvider.notifier,
                  );
                  final volume = await volumeNotifier.setVolume(
                    rawValue,
                    persistImmediately: logChange,
                  );
                  if (logChange) {
                    AppLogger.debug(
                      '[ACP_INPUT] volume source=$source value=${volume.toStringAsFixed(2)}',
                    );
                  }
                }

                Future<void> toggleMute({required String source}) async {
                  final volume = await ref
                      .read(playbackVolumeProvider.notifier)
                      .toggleMute();
                  AppLogger.debug(
                    '[ACP_INPUT] volume source=$source value=${volume.toStringAsFixed(2)}',
                  );
                }

                Widget persistentActionButton({
                  required String keyName,
                  required String tooltip,
                  required IconData icon,
                  required VoidCallback? onPressed,
                  Color? iconColor,
                  FocusNode? focusNode,
                  Widget Function(Widget icon)? decorateIcon,
                  String? semanticLabel,
                  bool semanticsEnabled = true,
                }) {
                  final iconWidget = Icon(icon, color: iconColor);
                  return Semantics(
                    key: ValueKey<String>(keyName),
                    container: true,
                    button: true,
                    enabled: onPressed != null && semanticsEnabled,
                    label: semanticLabel ?? tooltip,
                    onTap: onPressed,
                    excludeSemantics: true,
                    child: NavisTooltip(
                      message: tooltip,
                      excludeFromSemantics: true,
                      child: IconButton(
                        focusNode: focusNode,
                        style: IconButton.styleFrom(
                          minimumSize: Size.square(actionButtonExtent),
                          maximumSize: Size.square(actionButtonExtent),
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        iconSize: actionIconSize,
                        onPressed: onPressed,
                        icon: decorateIcon?.call(iconWidget) ?? iconWidget,
                      ),
                    ),
                  );
                }

                Widget coverArtWidget;
                if (!hasPlayback) {
                  // The empty artwork slot takes the cover shape too.
                  coverArtWidget = Container(
                    width: coverSize,
                    height: coverSize,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest,
                      borderRadius: artworkBorderRadius(
                        ref.watch(coverArtShapeProvider),
                        extent: coverSize,
                      ),
                    ),
                    child: Icon(
                      Icons.music_note_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                  );
                } else {
                  coverArtWidget = _miniPlayerArtwork(
                    isRadio: false,
                    radioArtUrl: null,
                    coverArtId: widget.coverArtId,
                    coverArtUrl: widget.coverArtUrl,
                    isExternalSource: widget.isExternalSource,
                    size: coverSize,
                    colorScheme: colors,
                  );
                }

                // The cover opens the Now Playing stage for every source,
                // radio included; the title and artist links go to pages.
                if (hasPlayback) {
                  coverArtWidget = Tooltip(
                    message: l10n.nowPlayingTitle,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: widget.onOpenNowPlaying,
                        child: coverArtWidget,
                      ),
                    ),
                  );
                }

                // Cover, then title and artist: the start of the left cluster.
                final metadata = _PointerHover(
                  builder: (context, hovered) => Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      // Title — tappable for radio search and normal cached metadata navigation.
                      if (playback.isRadioMode &&
                          (widget.songTitle ?? '').trim().isNotEmpty)
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () {
                              NavService.openSearch(
                                context,
                                ref,
                                widget.songTitle!.trim(),
                                filter: SearchResultType.songs,
                              );
                            },
                            child: MarqueeText(
                              title,
                              passes: hovered ? null : 2,
                              style: Theme.of(context).textTheme.bodyMedium!
                                  .copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                        )
                      else if (!playback.isRadioMode &&
                          (widget.songTitle ?? '').trim().isNotEmpty)
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: () => unawaited(
                              NormalPlaybackMetadataNavigator.goToTitle(
                                context,
                                ref,
                                title: widget.songTitle,
                                albumId: widget.albumId,
                                artistId: widget.artistId,
                                artistName: widget.songArtist,
                              ),
                            ),
                            child: MarqueeText(
                              title,
                              passes: hovered ? null : 2,
                              style: Theme.of(context).textTheme.bodyMedium!
                                  .copyWith(
                                    color: colors.primary,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          ),
                        )
                      else
                        MarqueeText(
                          title,
                          passes: hovered ? null : 2,
                          style: Theme.of(context).textTheme.bodyMedium!
                              .copyWith(fontWeight: FontWeight.w700),
                        ),
                      if ((widget.songArtists?.length ?? 0) > 1)
                        ArtistLinksLine(
                          artists: widget.songArtists!,
                          style: Theme.of(context).textTheme.bodySmall!
                              .copyWith(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w500,
                              ),
                          alignment: CrossAxisAlignment.start,
                          buttonStyle: artistButtonStyle,
                          onArtistTap: (artist) => NavService.openArtistDetail(
                            context,
                            ref,
                            artist.id,
                            name: artist.name,
                          ),
                          // Anchored on the metadata column, which outlives
                          // this line when the next song has one artist.
                          onMore: () => unawaited(
                            showMediaInfo(
                              context,
                              expandArtists: true,
                              anchorContext: context,
                              openFor: trackInfoOpenFor(
                                context,
                                ref,
                                // The bar's queue toggle, only ever to open: it
                                // selects the side panel's queue tab first.
                                onOpenQueue: () {
                                  if (widget.sidePanelTab != 'queue') {
                                    widget.onToggleQueue();
                                  }
                                },
                              ),
                            ),
                          ),
                        )
                      else if (canOpenArtist)
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: TextButton(
                            style: artistButtonStyle,
                            onPressed: () => unawaited(
                              NormalPlaybackMetadataNavigator.goToArtist(
                                context,
                                ref,
                                artistId: widget.artistId,
                                artistName: widget.songArtist,
                              ),
                            ),
                            // Only the title carries the
                            // accent; the artist link stays
                            // secondary like other metadata.
                            child: MarqueeText(
                              artist,
                              active: hovered,
                              style: Theme.of(context).textTheme.bodySmall!
                                  .copyWith(
                                    color: colors.onSurfaceVariant,
                                    fontWeight: FontWeight.w500,
                                  ),
                            ),
                          ),
                        )
                      else if (playback.isRadioMode &&
                          (widget.songArtist ?? '').trim().isNotEmpty)
                        _radioArtistLine(
                          context,
                          Wrap(
                            spacing: 0,
                            runSpacing: 0,
                            children: [
                              for (final (i, name) in splitArtistNames(
                                widget.songArtist!,
                              ).indexed) ...<Widget>[
                                if (i > 0)
                                  Text(
                                    ', ',
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                  ),
                                MouseRegion(
                                  cursor: SystemMouseCursors.click,
                                  child: GestureDetector(
                                    onTap: () {
                                      NavService.openSearch(
                                        context,
                                        ref,
                                        name,
                                        filter: SearchResultType.artists,
                                      );
                                    },
                                    child: Text(
                                      name,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(color: colors.primary),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        )
                      else
                        MarqueeText(
                          artist,
                          active: hovered,
                          style: Theme.of(context).textTheme.bodySmall!
                              .copyWith(color: colors.onSurfaceVariant),
                        ),
                      if (widget.isExternalSource)
                        const RemoteSourceIndicator(
                          variant: RemoteSourceIndicatorVariant.inline,
                        ),
                    ],
                  ),
                );

                // The seek row of the centre cluster; only it watches position ticks.
                final progress = RepaintBoundary(
                  child: Consumer(
                    builder: (context, ref, _) {
                      final position =
                          ref.watch(playbackPositionProvider).asData?.value ??
                          playback.position;
                      final bufferState =
                          ref
                              .watch(playbackBufferStateProvider)
                              .asData
                              ?.value ??
                          const PlaybackBufferState.idle();
                      final positionMs = canSeek
                          ? position.inMilliseconds
                                .clamp(0, durationMs)
                                .toDouble()
                          : 0.0;
                      final sliderValue = canSeek
                          ? ((_dragSliderValue ??
                                    playback.pendingSeekPosition?.inMilliseconds
                                        .toDouble() ??
                                    positionMs)
                                .clamp(0.0, sliderMax))
                          : 0.0;
                      // The waveform paints inside the line's own height, and
                      // only when the owner turned it on for this bar.
                      final wave = ref.watch(
                        waveformGateProvider.select((g) => g.showWaveform),
                      );
                      final waveSettings = ref.watch(
                        appSettingsProvider.select(
                          (s) => (
                            on: s.asData?.value.waveformDesktopBar ?? false,
                            style: s.asData?.value.waveformStyle ?? 'bars',
                            handle: s.asData?.value.waveformShowHandle ?? false,
                          ),
                        ),
                      );
                      final showWave = wave && waveSettings.on;
                      final peaks = showWave
                          ? ref.watch(
                              currentWaveformProvider.select((s) => s.peaks),
                            )
                          : null;
                      final bufferedValue = resolveBufferedSeekValue(
                        currentSongId: playback.currentSongId,
                        bufferState: bufferState,
                        duration: duration,
                      );
                      final seekPreviewPosition = Duration(
                        milliseconds: sliderValue.round(),
                      );
                      final progress = durationMs > 0
                          ? (position.inMilliseconds / durationMs).clamp(
                              0.0,
                              1.0,
                            )
                          : 0.0;
                      return DesktopPlaybackProgress(
                        elapsed: hasPlayback
                            ? formatDuration(
                                canSeek ? seekPreviewPosition : position,
                                showHours: true,
                              )
                            : '--:--',
                        total: canSeek
                            ? formatDuration(duration, showHours: true)
                            : '--:--',
                        isLive: playback.isRadioMode,
                        liveLabel: l10n.radioLive,
                        seekBar: canSeek
                            ? SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  padding: EdgeInsets.zero,
                                  trackHeight: sliderTrackHeight,
                                  trackShape: showWave
                                      ? WaveformTrackShape(
                                          line:
                                              resolveAheadTrackShape(
                                                context,
                                                currentSongId:
                                                    playback.currentSongId,
                                                bufferState: bufferState,
                                                duration: duration,
                                                max: sliderMax,
                                              ) ??
                                              const RoundedRectSliderTrackShape(),
                                          peaks: peaks,
                                          style: waveSettings.style,
                                          bars: kWaveformBarsWide,
                                          background: barColor,
                                        )
                                      : resolveAheadTrackShape(
                                          context,
                                          currentSongId: playback.currentSongId,
                                          bufferState: bufferState,
                                          duration: duration,
                                          max: sliderMax,
                                        ),
                                  thumbShape: !showWave
                                      ? RoundSliderThumbShape(
                                          enabledThumbRadius: sliderThumbRadius,
                                        )
                                      : waveSettings.handle
                                      ? PlayheadThumbShape(
                                          height: sliderOverlayRadius * 2,
                                          outline: colors.surface,
                                        )
                                      : SliderComponentShape.noThumb,
                                  overlayShape: showWave
                                      ? const RowHeightOverlayShape(
                                          sliderOverlayRadius * 2,
                                        )
                                      : RoundSliderOverlayShape(
                                          overlayRadius: sliderOverlayRadius,
                                        ),
                                ),
                                child: ScrubBubbleAnchor(
                                  songId: playback.currentSongId,
                                  target: _dragSliderValue == null
                                      ? null
                                      : Duration(
                                          milliseconds: _dragSliderValue!
                                              .round(),
                                        ),
                                  duration: duration,
                                  child: NavisSlider(
                                    sliderKey: const ValueKey(
                                      'desktopPlayerSeekSlider',
                                    ),
                                    value: sliderValue,
                                    secondaryTrackValue: bufferedValue,
                                    secondaryActiveColor:
                                        resolveBufferedSeekColor(context),
                                    max: sliderMax,
                                    onChangeStart: (value) {
                                      _seekDrag.start();
                                      setState(() {
                                        _dragSliderValue = value;
                                      });
                                    },
                                    onChanged: !castSeekOk
                                        ? null
                                        : (value) {
                                            if (_seekDrag.dropped) return;
                                            _seekDrag.changed(value);
                                            setState(() {
                                              _dragSliderValue = value;
                                            });
                                          },
                                    onChangeEnd: (value) {
                                      if (_seekDrag.dropped) return;
                                      _seekDrag.finish();
                                      setState(() {
                                        _dragSliderValue = null;
                                      });
                                      unawaited(
                                        ref
                                            .read(audioHandlerProvider)
                                            ?.seek(
                                              Duration(
                                                milliseconds: value.round(),
                                              ),
                                            ),
                                      );
                                    },
                                  ),
                                ),
                              )
                            : Align(
                                alignment: Alignment.center,
                                child: LinearProgressIndicator(
                                  value: playback.isRadioMode
                                      ? (playback.processingState ==
                                                    AudioProcessingState
                                                        .loading ||
                                                playback.processingState ==
                                                    AudioProcessingState
                                                        .buffering
                                            ? null
                                            : 0.0)
                                      : progress,
                                  minHeight: 3,
                                  color: colors.primary,
                                  backgroundColor: colors.primary.withValues(
                                    alpha: 0.12,
                                  ),
                                ),
                              ),
                      );
                    },
                  ),
                );

                final eqButton = EqualizerQuickButton(
                  key: const ValueKey<String>('desktopPlayerEqualizerButton'),
                  // Casting without EQ keeps the
                  // slot, as the speed button does,
                  // so the transport stays centred.
                  placeholderWhenUnsupported:
                      playback.isRadioMode || castEqHidden,
                  enabled: hasPlayback,
                  disabledTooltip: l10n.desktopPlaybackUnavailableTooltip,
                  iconSize: controlIconSize,
                  style: quickControlStyle,
                );
                final mixButton = IconButton(
                  key: const ValueKey<String>('desktopPlayerInstantMixButton'),
                  tooltip: mixSeedUnavailable
                      ? l10n.remoteSourceInstantMixUnavailable
                      : canToggleMix
                      ? l10n.nowPlayingInstantMixLabel
                      : l10n.desktopPlaybackUnavailableTooltip,
                  iconSize: controlIconSize,
                  style: IconButton.styleFrom(
                    minimumSize: Size.square(controlButtonExtent),
                    maximumSize: Size.square(controlButtonExtent),
                    shape: const CircleBorder(),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: !playback.isRadioMode && canToggleLegacyMix
                      ? () => unawaited(
                          togglePreferredMixMode(
                            ref,
                            seedSongId: mixSeedSongId,
                          ),
                        )
                      : null,
                  icon: mixLoading
                      ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: mixActive
                                ? colors.primary
                                : colors.onSurfaceVariant,
                          ),
                        )
                      : Icon(
                          mixActive ? Icons.explore : Icons.explore_outlined,
                          color: mixActive ? colors.primary : null,
                        ),
                );
                final previousButton = IconButton(
                  key: const ValueKey<String>('desktopPlayerPreviousButton'),
                  tooltip: hasPlayback
                      ? l10n.nowPlayingPrevious
                      : l10n.desktopPlaybackUnavailableTooltip,
                  iconSize: controlIconSize,
                  style: IconButton.styleFrom(
                    minimumSize: Size.square(controlButtonExtent),
                    maximumSize: Size.square(controlButtonExtent),
                    shape: const CircleBorder(),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: hasPlayback ? skipBackward : null,
                  icon: const Icon(Icons.skip_previous_rounded),
                );
                final playButton = IconButton.filled(
                  key: const ValueKey<String>('desktopPlayerPlayPauseButton'),
                  tooltip: hasPlayback || hasResumableQueue
                      ? (isPlaying ? l10n.miniPlayerPause : l10n.miniPlayerPlay)
                      : l10n.desktopPlaybackUnavailableTooltip,
                  style: NavisColorStyleData.playStyleOf(context).merge(
                    IconButton.styleFrom(
                      minimumSize: Size.square(primaryControlExtent),
                      maximumSize: Size.square(primaryControlExtent),
                      shape: const CircleBorder(),
                      padding: EdgeInsets.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                  onPressed: hasPlayback || hasResumableQueue
                      ? () => unawaited(
                          togglePlayPause(ref, isPlaying: isPlaying),
                        )
                      : null,
                  icon: _remoteLoadingPlayPauseIcon(
                    isExternalSource: widget.isExternalSource,
                    playback: playback,
                    isPlaying: isPlaying,
                    loadingColor: NavisColorStyleData.of(context)
                        .onPlayButtonFill(Theme.of(context).colorScheme),
                    size: primaryIconSize,
                  ),
                );
                final nextButton = IconButton(
                  key: const ValueKey<String>('desktopPlayerNextButton'),
                  tooltip: !hasPlayback
                      ? l10n.desktopPlaybackUnavailableTooltip
                      : playback.isRadioMode
                      ? l10n.radioStopStation
                      : l10n.miniPlayerSkipNext,
                  iconSize: controlIconSize,
                  style: IconButton.styleFrom(
                    minimumSize: Size.square(controlButtonExtent),
                    maximumSize: Size.square(controlButtonExtent),
                    shape: const CircleBorder(),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: hasPlayback
                      ? () => unawaited(skipForwardOrStopRadio())
                      : null,
                  icon: Icon(
                    playback.isRadioMode
                        ? Icons.stop_rounded
                        : Icons.skip_next_rounded,
                  ),
                );
                final repeatButton = IconButton(
                  key: const ValueKey<String>('desktopPlayerRepeatButton'),
                  tooltip: hasPlayback
                      ? repeatTooltip
                      : l10n.desktopPlaybackUnavailableTooltip,
                  iconSize: controlIconSize,
                  style: IconButton.styleFrom(
                    minimumSize: Size.square(controlButtonExtent),
                    maximumSize: Size.square(controlButtonExtent),
                    shape: const CircleBorder(),
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: playback.isRadioMode || !hasPlayback
                      ? null
                      : () {
                          final handler = ref.read(audioHandlerProvider);
                          unawaited(
                            handler?.setRepeatMode(nextRepeatMode(repeatMode)),
                          );
                        },
                  icon: Icon(
                    repeatIcon,
                    color: isRepeatActive ? colors.primary : null,
                  ),
                );
                final speedButton = PlaybackSpeedQuickButton(
                  key: const ValueKey<String>('desktopPlayerSpeedButton'),
                  enabled: hasPlayback,
                  disabledTooltip: l10n.desktopPlaybackUnavailableTooltip,
                  iconSize: controlIconSize,
                  style: quickControlStyle,
                );

                Widget slotted(Widget child) => SizedBox(
                  width: slot,
                  child: Center(child: child),
                );
                const emptySlot = SizedBox.shrink();
                // Seven fixed slots: Play sits on the cluster's axis. Radio
                // keeps EQ in slot 1, Play in 4 and Stop in 7; the rest stay
                // empty.
                final transport = <Widget>[
                  slotted(eqButton),
                  if (playback.isRadioMode) ...<Widget>[
                    slotted(emptySlot),
                    slotted(emptySlot),
                    slotted(playButton),
                    slotted(emptySlot),
                    slotted(emptySlot),
                    slotted(nextButton),
                  ] else ...<Widget>[
                    slotted(mixButton),
                    slotted(previousButton),
                    slotted(playButton),
                    slotted(nextButton),
                    slotted(repeatButton),
                    slotted(speedButton),
                  ],
                ];

                final actionButtons = <Widget>[
                  if (castingEnabled)
                    CastButton(
                      builder:
                          (
                            context, {
                            required tooltip,
                            required icon,
                            required onPressed,
                          }) => persistentActionButton(
                            keyName: 'desktopPlayerCastButton',
                            tooltip: tooltip,
                            icon: Icons.cast,
                            decorateIcon: (_) => icon,
                            onPressed: onPressed,
                          ),
                    ),
                  persistentActionButton(
                    keyName: 'desktopPlayerFavoriteButton',
                    semanticsEnabled: !_isRemoteSong(
                      playback.currentSongId,
                      widget.isExternalSource,
                    ),
                    tooltip: playback.isRadioMode
                        ? l10n.desktopFavoriteUnavailableForRadio
                        : _isRemoteSong(
                            playback.currentSongId,
                            widget.isExternalSource,
                          )
                        ? l10n.actionLikeUnavailableRemote
                        : hasPlayback
                        ? (playback.isCurrentSongLiked
                              ? l10n.actionLiked
                              : l10n.actionLike)
                        : l10n.desktopPlaybackUnavailableTooltip,
                    onPressed: hasPlayback && !playback.isRadioMode
                        ? () => _miniToggleLike(
                            context,
                            ref,
                            playback.currentSongId,
                            widget.isExternalSource,
                          )
                        : null,
                    icon: playback.isCurrentSongLiked
                        ? Icons.favorite
                        : Icons.favorite_border,
                    iconColor:
                        _isRemoteSong(
                          playback.currentSongId,
                          widget.isExternalSource,
                        )
                        ? colors.onSurface.withValues(alpha: 0.38)
                        : playback.isCurrentSongLiked
                        ? colors.primary
                        : null,
                  ),
                  persistentActionButton(
                    keyName: 'desktopPlayerLyricsButton',
                    tooltip: playback.isRadioMode
                        ? l10n.desktopLyricsUnavailableForRadio
                        : hasPlayback
                        ? l10n.nowPlayingLyrics
                        : l10n.desktopPlaybackUnavailableTooltip,
                    icon: Icons.lyrics_outlined,
                    iconColor: widget.lyricsActive ? colors.primary : null,
                    onPressed: hasPlayback && !playback.isRadioMode
                        ? widget.onToggleLyrics
                        : null,
                  ),
                  persistentActionButton(
                    keyName: 'desktopQueueButton',
                    focusNode: widget.queueToggleFocusNode,
                    tooltip: playback.isRadioMode
                        ? l10n.desktopQueueUnavailableForRadio
                        : canOpenQueue
                        ? l10n.queueTitle
                        : l10n.desktopPlaybackUnavailableTooltip,
                    onPressed: canOpenQueue ? widget.onToggleQueue : null,
                    icon: Icons.queue_music_outlined,
                    iconColor: widget.sidePanelTab == 'queue'
                        ? colors.primary
                        : null,
                    decorateIcon: (icon) => QueueShuffleBadge(child: icon),
                    semanticLabel:
                        canOpenQueue && ref.watch(queueShuffleEnabledProvider)
                        ? l10n.queueShuffleOnStatus(l10n.queueTitle)
                        : null,
                  ),
                  persistentActionButton(
                    keyName: 'desktopPlayerMediaInfoButton',
                    tooltip: hasPlayback && !playback.isRadioMode
                        ? l10n.mediaInfoTrackInfoRow
                        : l10n.desktopPlaybackUnavailableTooltip,
                    semanticLabel: l10n.mediaInfoTrackInfoRow,
                    icon: Icons.info_outline,
                    iconColor: widget.sidePanelTab == 'info'
                        ? colors.primary
                        : null,
                    onPressed: hasPlayback && !playback.isRadioMode
                        ? widget.onToggleInfo
                        : null,
                  ),
                  persistentActionButton(
                    keyName: 'desktopPlayerMiniPlayerButton',
                    tooltip: l10n.desktopMiniPlayerOpen,
                    onPressed: () => unawaited(
                      ref
                          .read(desktopWindowControllerProvider)
                          .setMiniPlayerMode(true),
                    ),
                    icon: Icons.picture_in_picture_alt_rounded,
                  ),
                ];

                Widget volumeSlider({required bool dense}) =>
                    CastAwareVolumeSlider(
                      key: const ValueKey<String>('desktopPlayerVolumeSlider'),
                      volume: playbackVolume,
                      expanded: true,
                      compact: dense,
                      dense: dense,
                      semanticLabel: l10n.playbackVolumeSemanticLabel,
                      muteTooltip: l10n.playbackMuteTooltip,
                      unmuteTooltip: l10n.playbackUnmuteTooltip,
                      onChanged: (value) => unawaited(
                        setPlaybackVolume(
                          value,
                          source: 'desktop_player_bar_live',
                        ),
                      ),
                      onChangeEnd: (value) => unawaited(
                        setPlaybackVolume(
                          value,
                          source: 'desktop_player_bar_settle',
                          logChange: true,
                        ),
                      ),
                      onMuteToggle: () =>
                          unawaited(toggleMute(source: 'desktop_player_icon')),
                    );

                final rightCluster = clusters.oneRow
                    ? Row(
                        children: <Widget>[
                          ...actionButtons,
                          const SizedBox(width: 8),
                          // Mute 40, the slider's 2 px gap and 96 of slider.
                          SizedBox(
                            width: 138,
                            child: volumeSlider(dense: false),
                          ),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Row(children: actionButtons),
                          const SizedBox(height: 4),
                          volumeSlider(dense: true),
                        ],
                      );

                final playerSurface = Center(
                  child: SizedBox(
                    width: clusters.group,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        SizedBox(
                          width: clusters.side,
                          child: Padding(
                            // 12 px end gap: the text never runs flush against
                            // the first transport slot at the narrowest widths.
                            padding: const EdgeInsetsDirectional.only(
                              top: verticalInset,
                              bottom: verticalInset,
                              end: 12,
                            ),
                            child: Row(
                              children: <Widget>[
                                coverArtWidget,
                                const SizedBox(width: 12),
                                Expanded(child: metadata),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(
                          width: clusters.centre,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: verticalInset,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                Center(
                                  child: SizedBox(
                                    width: slot * 7,
                                    height: primaryControlExtent,
                                    child: Row(children: transport),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                progress,
                              ],
                            ),
                          ),
                        ),
                        // The right cluster spans the bar's full height, so the
                        // vertical inset applies to the other two only.
                        SizedBox(
                          width: clusters.side,
                          child: Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: SizedBox(
                              width: clusters.right,
                              child: rightCluster,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );

                return playerSurface;
              },
            ),
          ),
        ),
      ),
    );
  }
}
