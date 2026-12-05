part of 'app_shell.dart';

class _DesktopPlayerBar extends ConsumerStatefulWidget {
  const new({
    required this.playback,
    required this.songTitle,
    required this.songArtist,
    required this.artistId,
    required this.albumId,
    required this.coverArtId,
    required this.coverArtUrl,
    required this.isExternalSource,
    required this.onToggleQueue,
    required this.queueToggleFocusNode,
    required this.lyricsActive,
    required this.onToggleLyrics,
  });

  final PlaybackSnapshot playback;
  final String? songTitle;
  final String? songArtist;
  final String? artistId;
  final String? albumId;
  final String? coverArtId;
  final String? coverArtUrl;
  final bool isExternalSource;
  final VoidCallback onToggleQueue;
  final FocusNode queueToggleFocusNode;
  final bool lyricsActive;
  final VoidCallback onToggleLyrics;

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
      _seekDrag.cancel();
      _dragSliderValue = null;
    }
  }

  /// The radio credit [runs] on one line below the tall band: the bar height
  /// budgets one artist line there, and further credits wrap out of view.
  Widget _radioArtistLine(
    BuildContext context,
    DesktopHeightClass heightClass,
    Widget runs,
  ) {
    if (heightClass == DesktopHeightClass.tall) return runs;
    return SizedBox(
      height: scaledLineHeight(context, Theme.of(context).textTheme.bodySmall),
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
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
    final heightClass = desktopHeightClassOf(context);
    final shortBar = heightClass == DesktopHeightClass.short;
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
            height: DesktopPlaybackProgress.playerHeight(context, heightClass),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final maxWidth = constraints.maxWidth;
                if (maxWidth < 700) {
                  return const SizedBox.expand();
                }
                final compactLayout = maxWidth < 980;
                final metadataWidth = maxWidth < 900
                    ? 220.0
                    : (compactLayout ? 292.0 : 352.0);
                final metadataTextWidth = maxWidth < 900
                    ? 154.0
                    : (compactLayout ? 156.0 : 208.0);
                final controlRailMaxWidth = math
                    .min(760, math.max(280, maxWidth * 0.58))
                    .toDouble();
                final castingEnabled = ref.watch(castingEnabledProvider);
                final castSeekOk = !ref.watch(
                  castFeatureUnavailableProvider(CastFeature.seek),
                );
                final castEqHidden = ref.watch(
                  castFeatureUnavailableProvider(CastFeature.eq),
                );
                final actionRegionWidth = (maxWidth * 0.20).clamp(228.0, 264.0);
                final useCompactVolume = maxWidth < 1008;
                // Keep transport sizes stable when text increases bar height.
                const controlButtonExtent = 36.0;
                final primaryControlExtent = shortBar
                    ? DesktopPlaybackProgress.shortTransportExtent
                    : 44.0;
                // Action buttons share the transport height in the short band.
                // Below 760 px the sixth (cast) button shrinks every action
                // button to the short extent instead of widening the region.
                final castTight = castingEnabled && maxWidth < 760;
                final actionButtonExtent = shortBar || castTight
                    ? DesktopPlaybackProgress.shortTransportExtent
                    : 44.0;
                const controlIconSize = 20.0;
                const primaryIconSize = 24.0;
                const verticalInset = 4.0;
                const sliderTrackHeight = 2.5;
                const sliderThumbRadius = 4.0;
                const sliderOverlayRadius = 8.0;
                final controlsAreaHeight = primaryControlExtent;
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
                        onPressed: onPressed,
                        icon: decorateIcon?.call(iconWidget) ?? iconWidget,
                      ),
                    ),
                  );
                }

                final resolvedAlbumId = (widget.albumId ?? '').trim();
                // Like Now Playing, the album link also works without an
                // album id: the navigator falls back to the track's album
                // name, then to an album search.
                final canOpenAlbum = hasPlayback && !playback.isRadioMode;

                Widget coverArtWidget;
                if (!hasPlayback) {
                  // The empty artwork slot takes the cover shape too.
                  coverArtWidget = Container(
                    width: compactLayout ? 42 : 48,
                    height: compactLayout ? 42 : 48,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest,
                      borderRadius: artworkBorderRadius(
                        ref.watch(coverArtShapeProvider),
                        extent: compactLayout ? 42 : 48,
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
                    size: compactLayout ? 42 : 48,
                    colorScheme: colors,
                  );
                }

                if (canOpenAlbum) {
                  coverArtWidget = MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => unawaited(
                        NormalPlaybackMetadataNavigator.goToAlbum(
                          context,
                          ref,
                          albumId: resolvedAlbumId.isEmpty
                              ? null
                              : resolvedAlbumId,
                          artistId: widget.artistId,
                          artistName: widget.songArtist,
                        ),
                      ),
                      child: coverArtWidget,
                    ),
                  );
                } else if (playback.isRadioMode &&
                    (widget.coverArtUrl ?? '').trim().isNotEmpty) {
                  coverArtWidget = MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      onTap: () => showRemoteArtViewer(
                        context,
                        artUrl: widget.coverArtUrl,
                      ),
                      child: coverArtWidget,
                    ),
                  );
                }

                final playerSurface = Padding(
                  padding: EdgeInsets.fromLTRB(
                    compactLayout ? 10 : 14,
                    verticalInset,
                    compactLayout ? 8 : 12,
                    verticalInset,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      SizedBox(
                        width: metadataWidth,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 4,
                          ),
                          child: Row(
                            children: <Widget>[
                              coverArtWidget,
                              SizedBox(width: compactLayout ? 8 : 10),
                              SizedBox(
                                width: metadataTextWidth,
                                child: _PointerHover(
                                  builder: (context, hovered) => Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      // Title — tappable for radio search and normal cached metadata navigation.
                                      if (playback.isRadioMode &&
                                          (widget.songTitle ?? '')
                                              .trim()
                                              .isNotEmpty)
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
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium!
                                                  .copyWith(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                            ),
                                          ),
                                        )
                                      else if (!playback.isRadioMode &&
                                          (widget.songTitle ?? '')
                                              .trim()
                                              .isNotEmpty)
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
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodyMedium!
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
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium!
                                              .copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      if (canOpenArtist)
                                        MouseRegion(
                                          cursor: SystemMouseCursors.click,
                                          child: TextButton(
                                            style: TextButton.styleFrom(
                                              padding: EdgeInsets.zero,
                                              minimumSize: Size.zero,
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              visualDensity:
                                                  VisualDensity.compact,
                                              alignment: Alignment.centerLeft,
                                              foregroundColor:
                                                  colors.onSurfaceVariant,
                                            ),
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
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall!
                                                  .copyWith(
                                                    color:
                                                        colors.onSurfaceVariant,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                            ),
                                          ),
                                        )
                                      else if (playback.isRadioMode &&
                                          (widget.songArtist ?? '')
                                              .trim()
                                              .isNotEmpty)
                                        _radioArtistLine(
                                          context,
                                          heightClass,
                                          Wrap(
                                            spacing: 0,
                                            runSpacing: 0,
                                            children: [
                                              for (final (i, name)
                                                  in splitArtistNames(
                                                    widget.songArtist!,
                                                  ).indexed) ...<Widget>[
                                                if (i > 0)
                                                  Text(
                                                    ', ',
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .bodySmall
                                                        ?.copyWith(
                                                          color: colors
                                                              .onSurfaceVariant,
                                                        ),
                                                  ),
                                                MouseRegion(
                                                  cursor:
                                                      SystemMouseCursors.click,
                                                  child: GestureDetector(
                                                    onTap: () {
                                                      NavService.openSearch(
                                                        context,
                                                        ref,
                                                        name,
                                                        filter: SearchResultType
                                                            .artists,
                                                      );
                                                    },
                                                    child: Text(
                                                      name,
                                                      style: Theme.of(context)
                                                          .textTheme
                                                          .bodySmall
                                                          ?.copyWith(
                                                            color:
                                                                colors.primary,
                                                          ),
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
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall!
                                              .copyWith(
                                                color: colors.onSurfaceVariant,
                                              ),
                                        ),
                                      if (widget.isExternalSource)
                                        const RemoteSourceIndicator(
                                          variant: RemoteSourceIndicatorVariant
                                              .inline,
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: controlRailMaxWidth,
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: <Widget>[
                                RepaintBoundary(
                                  child: Consumer(
                                    builder: (context, ref, _) {
                                      final position =
                                          ref
                                              .watch(playbackPositionProvider)
                                              .asData
                                              ?.value ??
                                          playback.position;
                                      final bufferState =
                                          ref
                                              .watch(
                                                playbackBufferStateProvider,
                                              )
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
                                                    playback
                                                        .pendingSeekPosition
                                                        ?.inMilliseconds
                                                        .toDouble() ??
                                                    positionMs)
                                                .clamp(0.0, sliderMax))
                                          : 0.0;
                                      final bufferedValue =
                                          resolveBufferedSeekValue(
                                            currentSongId:
                                                playback.currentSongId,
                                            bufferState: bufferState,
                                            duration: duration,
                                          );
                                      final seekPreviewPosition = Duration(
                                        milliseconds: sliderValue.round(),
                                      );
                                      final progress = durationMs > 0
                                          ? (position.inMilliseconds /
                                                    durationMs)
                                                .clamp(0.0, 1.0)
                                          : 0.0;
                                      return DesktopPlaybackProgress(
                                        elapsed: hasPlayback
                                            ? formatDuration(
                                                canSeek
                                                    ? seekPreviewPosition
                                                    : position,
                                                showHours: true,
                                              )
                                            : '--:--',
                                        total: canSeek
                                            ? formatDuration(
                                                duration,
                                                showHours: true,
                                              )
                                            : '--:--',
                                        isLive: playback.isRadioMode,
                                        liveLabel: l10n.radioLive,
                                        seekBar: canSeek
                                            ? SliderTheme(
                                                data: SliderTheme.of(context).copyWith(
                                                  padding: EdgeInsets.zero,
                                                  trackHeight:
                                                      sliderTrackHeight,
                                                  trackShape:
                                                      resolveAheadTrackShape(
                                                        context,
                                                        currentSongId: playback
                                                            .currentSongId,
                                                        bufferState:
                                                            bufferState,
                                                        duration: duration,
                                                        max: sliderMax,
                                                      ),
                                                  thumbShape:
                                                      RoundSliderThumbShape(
                                                        enabledThumbRadius:
                                                            sliderThumbRadius,
                                                      ),
                                                  overlayShape:
                                                      RoundSliderOverlayShape(
                                                        overlayRadius:
                                                            sliderOverlayRadius,
                                                      ),
                                                ),
                                                child: NavisSlider(
                                                  sliderKey: const ValueKey(
                                                    'desktopPlayerSeekSlider',
                                                  ),
                                                  value: sliderValue,
                                                  secondaryTrackValue:
                                                      bufferedValue,
                                                  secondaryActiveColor:
                                                      resolveBufferedSeekColor(
                                                        context,
                                                      ),
                                                  max: sliderMax,
                                                  onChangeStart: (value) {
                                                    setState(() {
                                                      _dragSliderValue = value;
                                                    });
                                                  },
                                                  onChanged: !castSeekOk
                                                      ? null
                                                      : (value) {
                                                          _seekDrag.changed(
                                                            value,
                                                          );
                                                          setState(() {
                                                            _dragSliderValue =
                                                                value;
                                                          });
                                                        },
                                                  onChangeEnd: (value) {
                                                    _seekDrag.finish();
                                                    setState(() {
                                                      _dragSliderValue = null;
                                                    });
                                                    unawaited(
                                                      ref
                                                          .read(
                                                            audioHandlerProvider,
                                                          )
                                                          ?.seek(
                                                            Duration(
                                                              milliseconds:
                                                                  value.round(),
                                                            ),
                                                          ),
                                                    );
                                                  },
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
                                                  backgroundColor: colors
                                                      .primary
                                                      .withValues(alpha: 0.12),
                                                ),
                                              ),
                                      );
                                    },
                                  ),
                                ),
                                const SizedBox(height: 1),
                                SizedBox(
                                  height: controlsAreaHeight,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      // EQ yields first when the rail
                                      // narrows so transport keeps its room.
                                      // Radio has only EQ, Play and Stop, so
                                      // EQ stays and Play stays centred.
                                      if (playback.isRadioMode ||
                                          !compactLayout)
                                        EqualizerQuickButton(
                                          key: const ValueKey<String>(
                                            'desktopPlayerEqualizerButton',
                                          ),
                                          // Casting without EQ keeps the
                                          // slot, as the speed button does,
                                          // so the transport stays centred.
                                          placeholderWhenUnsupported:
                                              playback.isRadioMode ||
                                              castEqHidden,
                                          enabled: hasPlayback,
                                          disabledTooltip: l10n
                                              .desktopPlaybackUnavailableTooltip,
                                          iconSize: controlIconSize,
                                          style: quickControlStyle,
                                        ),
                                      if (!playback.isRadioMode)
                                        IconButton(
                                          key: const ValueKey<String>(
                                            'desktopPlayerInstantMixButton',
                                          ),
                                          tooltip: mixSeedUnavailable
                                              ? l10n.remoteSourceInstantMixUnavailable
                                              : canToggleMix
                                              ? l10n.nowPlayingInstantMixLabel
                                              : l10n.desktopPlaybackUnavailableTooltip,
                                          iconSize: controlIconSize,
                                          style: IconButton.styleFrom(
                                            minimumSize: Size.square(
                                              controlButtonExtent,
                                            ),
                                            maximumSize: Size.square(
                                              controlButtonExtent,
                                            ),
                                            shape: const CircleBorder(),
                                            padding: EdgeInsets.zero,
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                          ),
                                          onPressed:
                                              !playback.isRadioMode &&
                                                  canToggleLegacyMix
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
                                                        : colors
                                                              .onSurfaceVariant,
                                                  ),
                                                )
                                              : Icon(
                                                  mixActive
                                                      ? Icons.explore
                                                      : Icons.explore_outlined,
                                                  color: mixActive
                                                      ? colors.primary
                                                      : null,
                                                ),
                                        ),
                                      if (!playback.isRadioMode)
                                        IconButton(
                                          key: const ValueKey<String>(
                                            'desktopPlayerPreviousButton',
                                          ),
                                          tooltip: hasPlayback
                                              ? l10n.nowPlayingPrevious
                                              : l10n.desktopPlaybackUnavailableTooltip,
                                          iconSize: controlIconSize,
                                          style: IconButton.styleFrom(
                                            minimumSize: Size.square(
                                              controlButtonExtent,
                                            ),
                                            maximumSize: Size.square(
                                              controlButtonExtent,
                                            ),
                                            shape: const CircleBorder(),
                                            padding: EdgeInsets.zero,
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                          ),
                                          onPressed: hasPlayback
                                              ? skipBackward
                                              : null,
                                          icon: const Icon(
                                            Icons.skip_previous_rounded,
                                          ),
                                        ),
                                      IconButton.filled(
                                        key: const ValueKey<String>(
                                          'desktopPlayerPlayPauseButton',
                                        ),
                                        tooltip:
                                            hasPlayback || hasResumableQueue
                                            ? (isPlaying
                                                  ? l10n.miniPlayerPause
                                                  : l10n.miniPlayerPlay)
                                            : l10n.desktopPlaybackUnavailableTooltip,
                                        style:
                                            NavisColorStyleData.playStyleOf(
                                              context,
                                            ).merge(
                                              IconButton.styleFrom(
                                                minimumSize: Size.square(
                                                  primaryControlExtent,
                                                ),
                                                maximumSize: Size.square(
                                                  primaryControlExtent,
                                                ),
                                                shape: const CircleBorder(),
                                                padding: EdgeInsets.zero,
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                              ),
                                            ),
                                        onPressed:
                                            hasPlayback || hasResumableQueue
                                            ? () => unawaited(
                                                togglePlayPause(
                                                  ref,
                                                  isPlaying: isPlaying,
                                                ),
                                              )
                                            : null,
                                        icon: _remoteLoadingPlayPauseIcon(
                                          isExternalSource:
                                              widget.isExternalSource,
                                          playback: playback,
                                          isPlaying: isPlaying,
                                          loadingColor:
                                              NavisColorStyleData.of(context)
                                                  .onPlayButtonFill(
                                                    Theme.of(context)
                                                        .colorScheme,
                                                  ),
                                          size: primaryIconSize,
                                        ),
                                      ),
                                      IconButton(
                                        key: const ValueKey<String>(
                                          'desktopPlayerNextButton',
                                        ),
                                        tooltip: !hasPlayback
                                            ? l10n.desktopPlaybackUnavailableTooltip
                                            : playback.isRadioMode
                                            ? l10n.radioStopStation
                                            : l10n.miniPlayerSkipNext,
                                        iconSize: controlIconSize,
                                        style: IconButton.styleFrom(
                                          minimumSize: Size.square(
                                            controlButtonExtent,
                                          ),
                                          maximumSize: Size.square(
                                            controlButtonExtent,
                                          ),
                                          shape: const CircleBorder(),
                                          padding: EdgeInsets.zero,
                                          tapTargetSize:
                                              MaterialTapTargetSize.shrinkWrap,
                                        ),
                                        onPressed: hasPlayback
                                            ? () => unawaited(
                                                skipForwardOrStopRadio(),
                                              )
                                            : null,
                                        icon: Icon(
                                          playback.isRadioMode
                                              ? Icons.stop_rounded
                                              : Icons.skip_next_rounded,
                                        ),
                                      ),
                                      if (!playback.isRadioMode)
                                        IconButton(
                                          key: const ValueKey<String>(
                                            'desktopPlayerRepeatButton',
                                          ),
                                          tooltip: hasPlayback
                                              ? repeatTooltip
                                              : l10n.desktopPlaybackUnavailableTooltip,
                                          iconSize: controlIconSize,
                                          style: IconButton.styleFrom(
                                            minimumSize: Size.square(
                                              controlButtonExtent,
                                            ),
                                            maximumSize: Size.square(
                                              controlButtonExtent,
                                            ),
                                            shape: const CircleBorder(),
                                            padding: EdgeInsets.zero,
                                            tapTargetSize: MaterialTapTargetSize
                                                .shrinkWrap,
                                          ),
                                          onPressed:
                                              playback.isRadioMode ||
                                                  !hasPlayback
                                              ? null
                                              : () {
                                                  final handler = ref.read(
                                                    audioHandlerProvider,
                                                  );
                                                  unawaited(
                                                    handler?.setRepeatMode(
                                                      nextRepeatMode(
                                                        repeatMode,
                                                      ),
                                                    ),
                                                  );
                                                },
                                          icon: Icon(
                                            repeatIcon,
                                            color: isRepeatActive
                                                ? colors.primary
                                                : null,
                                          ),
                                        ),
                                      if (!playback.isRadioMode)
                                        PlaybackSpeedQuickButton(
                                          key: const ValueKey<String>(
                                            'desktopPlayerSpeedButton',
                                          ),
                                          enabled: hasPlayback,
                                          disabledTooltip: l10n
                                              .desktopPlaybackUnavailableTooltip,
                                          iconSize: controlIconSize,
                                          style: quickControlStyle,
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        // One more button fits when the cast button is shown.
                        width:
                            actionRegionWidth +
                            (castingEnabled && !castTight
                                ? actionButtonExtent
                                : 0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: <Widget>[
                            SizedBox(
                              height: actionButtonExtent,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: <Widget>[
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
                                    onPressed:
                                        hasPlayback && !playback.isRadioMode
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
                                        ? colors.onSurface.withValues(
                                            alpha: 0.38,
                                          )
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
                                    iconColor: widget.lyricsActive
                                        ? colors.primary
                                        : null,
                                    onPressed:
                                        hasPlayback && !playback.isRadioMode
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
                                    onPressed: canOpenQueue
                                        ? widget.onToggleQueue
                                        : null,
                                    icon: Icons.queue_music_outlined,
                                    decorateIcon: (icon) =>
                                        QueueShuffleBadge(child: icon),
                                    semanticLabel:
                                        canOpenQueue &&
                                            ref.watch(
                                              queueShuffleEnabledProvider,
                                            )
                                        ? l10n.queueShuffleOnStatus(
                                            l10n.queueTitle,
                                          )
                                        : null,
                                  ),
                                  persistentActionButton(
                                    keyName: 'desktopPlayerMediaInfoButton',
                                    tooltip:
                                        hasPlayback && !playback.isRadioMode
                                        ? l10n.mediaInfoTrackInfoRow
                                        : l10n.desktopPlaybackUnavailableTooltip,
                                    semanticLabel: l10n.mediaInfoTrackInfoRow,
                                    icon: Icons.info_outline,
                                    onPressed:
                                        hasPlayback && !playback.isRadioMode
                                        ? () =>
                                              unawaited(showMediaInfo(context))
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
                                ],
                              ),
                            ),
                            CastAwareVolumeSlider(
                              key: const ValueKey<String>(
                                'desktopPlayerVolumeSlider',
                              ),
                              volume: playbackVolume,
                              compact: useCompactVolume,
                              dense: shortBar,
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
                              onMuteToggle: () => unawaited(
                                toggleMute(source: 'desktop_player_icon'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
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
