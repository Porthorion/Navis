part of 'app_shell.dart';

Widget _remoteLoadingPlayPauseIcon({
  required bool isExternalSource,
  required PlaybackSnapshot playback,
  required bool isPlaying,
  required Color loadingColor,
  double? size,
}) {
  if (shouldShowRemotePlaybackLoading(
    playback: playback,
    currentIsExternal: isExternalSource,
  )) {
    final dimension = size ?? 22.0;
    return SizedBox.square(
      dimension: dimension,
      child: CircularProgressIndicator(color: loadingColor, strokeWidth: 2.4),
    );
  }
  return Icon(
    isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
    size: size,
  );
}

/// Cover art for the mini players: radio station art, remote/non-library
/// fallback art or the library cover.
Widget _miniPlayerArtwork({
  required bool isRadio,
  required String? radioArtUrl,
  required String? coverArtId,
  required String? coverArtUrl,
  required bool isExternalSource,
  required double size,
  required ColorScheme colorScheme,
  double? placeholderSize,
  ArtworkShapeRole shape = ArtworkShapeRole.cover,
}) {
  // The compact-wide strip draws a 64 px cover but keeps 48 px radio/remote
  // art, so the placeholder extent is separate.
  final fallbackSize = placeholderSize ?? size;
  if (isRadio) {
    return _MiniRadioArt(
      artUrl: radioArtUrl,
      colorScheme: colorScheme,
      size: fallbackSize,
      shape: shape,
    );
  }
  if (coverArtId == null || coverArtId.trim().isEmpty) {
    return _MiniRemoteArt(
      artUrl: coverArtUrl,
      colorScheme: colorScheme,
      size: fallbackSize,
      shape: shape,
    );
  }
  return CoverArtImage(
    coverArtId: coverArtId,
    size: kCoverArtStandardSize,
    width: size,
    height: size,
    shape: shape,
    loadPriority: CoverArtLoadPriority.critical,
    isExternalSource: isExternalSource,
    remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
  );
}

/// Title and artist lines of the plain (non-navigating) mini player strip.
/// [large] selects the compact-wide landscape typography and spacing.
Widget _miniPlayerTrackText(
  BuildContext context, {
  required String? title,
  required String? artist,
  required bool large,
  bool titleOnly = false,
  String? castLine,
  bool castConnecting = false,
}) {
  final l10n = AppLocalizations.of(context)!;
  final textTheme = Theme.of(context).textTheme;
  final cs = Theme.of(context).colorScheme;
  final titleText = (title == null || title.trim().isEmpty)
      ? l10n.miniPlayerUnknownTrack
      : title;
  final artistText = (artist == null || artist.trim().isEmpty)
      ? l10n.miniPlayerUnknownArtist
      : artist;
  final titleLine = MarqueeText(
    titleText,
    passes: 2,
    style: (large ? textTheme.bodyLarge : textTheme.bodyMedium)!.copyWith(
      fontWeight: FontWeight.w600,
    ),
  );
  if (titleOnly) {
    // The artist line is dropped visually at large text; screen readers keep it.
    return Semantics(
      label: castLine == null
          ? '$titleText, $artistText'
          : '$titleText, $castLine',
      excludeSemantics: true,
      child: titleLine,
    );
  }
  final secondStyle = (large ? textTheme.bodyMedium : textTheme.bodySmall)!;
  // While casting the device replaces the artist, in the accent colour; the
  // cast slot beside the play button carries the spinner while connecting.
  final secondLine = castLine == null
      ? MarqueeText(
          artistText,
          active: false,
          style: secondStyle.copyWith(
            color: cs.onSurface.withValues(alpha: large ? 0.58 : 0.6),
          ),
        )
      : Row(
          key: const ValueKey<String>('miniCastLine'),
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (!castConnecting) ...<Widget>[
              Icon(Icons.cast_connected, size: 14, color: cs.primary),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                castLine,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: secondStyle.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        );
  return Column(
    mainAxisAlignment: large
        ? MainAxisAlignment.center
        : MainAxisAlignment.start,
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: large ? MainAxisSize.max : MainAxisSize.min,
    children: <Widget>[
      titleLine,
      SizedBox(height: large ? 3 : 2),
      secondLine,
    ],
  );
}

/// Line 2 of the strip while a cast session exists: "On {device}", or the
/// connecting copy; null while playback is local.
(String, bool)? _miniCastLine(BuildContext context, WidgetRef ref) {
  if (!ref.watch(castingEnabledProvider)) return null;
  final l10n = AppLocalizations.of(context)!;
  final device = ref.watch(castActiveDeviceNameProvider);
  if (device == null) return null;
  // The device name is set from the first connect step; only a live session
  // is "On {device}".
  final status = ref.watch(castSessionProvider.select((s) => s.status));
  return switch (status) {
    CastStatus.casting => (l10n.castMiniOnDevice(device), false),
    CastStatus.connecting ||
    CastStatus.reconnecting => (l10n.loginConnecting, true),
    // Handing back is the phone resuming: the normal artist line.
    _ => null,
  };
}

void _miniSkipPrevious(WidgetRef ref) {
  final handler = ref.read(audioHandlerProvider);
  if (handler == null) {
    return;
  }
  NavisHaptics.firm(HapticCategory.playbackButtons);
  unawaited(handler.skipToPrevious());
}

void _miniSkipNext(WidgetRef ref) {
  final handler = ref.read(audioHandlerProvider);
  if (handler == null) {
    return;
  }
  NavisHaptics.firm(HapticCategory.playbackButtons);
  unawaited(handler.skipToNext());
}

Future<void> _miniStopRadio(WidgetRef ref) async {
  await ref.read(audioHandlerProvider)?.stopRadio();
}

/// A remote catalog copy (`ext-`, or flagged external) cannot be liked: its
/// heart is dimmed and a tap explains why.
bool _isRemoteSong(String? songId, bool isExternal) =>
    songId != null && isRemoteSong(id: songId, isExternal: isExternal);

Widget _remoteLikeSemantics(String? songId, bool isExternal, Widget button) =>
    _isRemoteSong(songId, isExternal)
    ? RemoteLikeSemantics(child: button)
    : button;

void _miniToggleLike(
  BuildContext context,
  WidgetRef ref,
  String? songId,
  bool isExternal,
) {
  if (_isRemoteSong(songId, isExternal)) {
    showRemoteSourceActionUnavailable(context);
    return;
  }
  if (ref.read(playerStateProvider).isCurrentSongLiked) {
    NavisHaptics.tick(HapticCategory.likesAndAlerts);
  } else {
    NavisHaptics.confirm(HapticCategory.likesAndAlerts);
  }
  unawaited(ref.read(audioHandlerProvider)?.toggleLike());
}

// iOS minimum hit target for the phone strip buttons (Android's 48 dp is deferred).
const double _miniTapTarget = 44;

class _MiniPlayerStrip extends ConsumerStatefulWidget {
  const new({
    required this.playback,
    required this.onTap,
    this.flattenWideStyle = false,
    this.compactWideLandscapeMode = false,
    this.showSkipButtons = false,
    this.bottomInset = 0,
    this.shortHeight = false,
    this.enableVerticalExpandGesture = true,
    this.songTitle,
    this.songArtist,
    this.coverArtId,
    this.coverArtUrl,
    this.isExternalSource = false,
    this.isRadio = false,
    this.radioArtUrl,
    this.dockStyle = MiniDockStyle.docked,
    this.progressStyle = MiniProgressStyle.edgeLine,
    this.gestureFloor = 0,
    this.wide = false,
  });

  final PlaybackSnapshot playback;
  final VoidCallback onTap;

  /// A tablet card: 72 tall, centred up to 760 wide, with a larger cover, title
  /// and Queue button (Floating). Only the dock card styles read it.
  final bool wide;
  final bool flattenWideStyle;
  final bool compactWideLandscapeMode;

  /// Previous and Next buttons around Play. The portrait phone strip drops
  /// them for title room; it still swipes and has semantics actions.
  final bool showSkipButtons;

  /// A system inset (home indicator, status strip) below the compact wide
  /// strip; its content stays above it and the background runs through it.
  final double bottomInset;

  /// Landscape phone: the compact-wide strip is only [kMiniPlayerHeight] tall.
  final bool shortHeight;
  final bool enableVerticalExpandGesture;
  final String? songTitle;
  final String? songArtist;
  final String? coverArtId;
  final String? coverArtUrl;
  final bool isExternalSource;
  final bool isRadio;
  final String? radioArtUrl;

  /// Phone bottom-sheet strip only; every other strip stays [MiniDockStyle.docked].
  final MiniDockStyle dockStyle;

  /// Phone bottom-sheet strip only; every other strip keeps the Edge Line.
  final MiniProgressStyle progressStyle;

  /// Extra bottom clearance of a floating card (see [miniDockGeometry]).
  final double gestureFloor;

  @override
  ConsumerState<_MiniPlayerStrip> createState() => _MiniPlayerStripState();
}

/// The Cover Ring's box overshoots the cover on each side by this much.
const double _kCoverRingOvershoot = 3;

class _MiniPlayerStripState extends ConsumerState<_MiniPlayerStrip> {
  static const double _expandSwipeDistance = 56;
  // Skip on a flick (px/s) or a slow drag past this distance; the only way to
  // skip from the strip, so a slow deliberate drag has to count too.
  static const double _skipSwipeVelocity = 300;
  static const double _skipSwipeDistance = 56;
  double _horizontalDragDistance = 0;
  double _verticalDragDistance = 0;
  bool _expandedFromDrag = false;

  void _resetVerticalDragState() {
    _verticalDragDistance = 0;
    _expandedFromDrag = false;
  }

  /// Tap to expand. Not inside [_MiniPlayerStrip.onTap]: a drag-up already
  /// plays its own dragEnd (see [_triggerExpandFromDrag]) and then calls it.
  void _handleTap() {
    NavisHaptics.dragEnd(HapticCategory.playerGestures);
    widget.onTap();
  }

  void _triggerExpandFromDrag() {
    if (_expandedFromDrag) {
      return;
    }
    _expandedFromDrag = true;
    NavisHaptics.dragEnd(HapticCategory.playerGestures);
    widget.onTap();
  }

  void _handleVerticalDragStart(DragStartDetails details) {
    _resetVerticalDragState();
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (_expandedFromDrag) {
      return;
    }
    final delta = details.primaryDelta;
    if (delta == null) {
      return;
    }
    _verticalDragDistance += delta;
    if (_verticalDragDistance <= -_expandSwipeDistance) {
      _triggerExpandFromDrag();
    }
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    if (!_expandedFromDrag) {
      final velocity = details.primaryVelocity ?? 0;
      if (velocity < -220 || _verticalDragDistance <= -_expandSwipeDistance) {
        _triggerExpandFromDrag();
      }
    }
    _resetVerticalDragState();
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final distance = _horizontalDragDistance;
    _horizontalDragDistance = 0;
    final flicked = velocity.abs() >= _skipSwipeVelocity;
    if (!flicked && distance.abs() < _skipSwipeDistance) {
      return;
    }
    final handler = ref.read(audioHandlerProvider);
    if (handler == null) {
      return;
    }
    NavisHaptics.firm(HapticCategory.playerGestures);
    if ((flicked ? velocity : distance) < 0) {
      unawaited(handler.skipToNext());
    } else {
      unawaited(handler.skipToPrevious());
    }
  }

  /// The strip itself; [g] is the card geometry when it is a card, else null.
  Widget _buildStrip(BuildContext context, MiniDockGeometry? g) {
    final playback = widget.playback;
    final flattenWideStyle = widget.flattenWideStyle;
    final compactWideLandscapeMode = widget.compactWideLandscapeMode;
    final enableVerticalExpandGesture = widget.enableVerticalExpandGesture;
    final songTitle = widget.songTitle;
    final songArtist = widget.songArtist;
    final coverArtId = widget.coverArtId;
    final coverArtUrl = widget.coverArtUrl;
    final isRadio = widget.isRadio;
    final radioArtUrl = widget.radioArtUrl;

    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final oled = NavisColorStyleData.of(context).oled;
    final colorStyle = NavisColorStyleData.of(context);
    final playFill = colorStyle.playButtonFill(cs);
    final onPlayFill = colorStyle.onPlayButtonFill(cs);
    final miniPlayerColor = oled ? cs.surface : cs.surfaceContainerHigh;
    // The docked phone strip only (not the flat rail or tablet strip).
    final dockedPhoneRing =
        widget.progressStyle == MiniProgressStyle.coverRing &&
        !isRadio &&
        !widget.wide &&
        !flattenWideStyle;
    // The strip's background runs edge to edge; its buttons stay clear of a
    // right system strip. The Cover Ring's outer edge sits at the 12 page
    // margin: its box overshoots the cover by [_kCoverRingOvershoot].
    final dockedPadding =
        EdgeInsets.fromLTRB(12, 7, 4 + rightSystemInsetFor(context), 6).add(
          EdgeInsetsDirectional.only(
            start: dockedPhoneRing ? _kCoverRingOvershoot : 0,
          ),
        );
    final castLine = _miniCastLine(context, ref);
    final isPlaying = playback.playing;
    // Without Previous before it, Play sits right against the text.
    final playFollowsText = !widget.showSkipButtons || isRadio;

    final strip = Semantics(
      key: const ValueKey<String>('miniPlayerSwipeSemantics'),
      // Previous/Next stay reachable for screen readers, buttons or not.
      customSemanticsActions: isRadio
          ? const <CustomSemanticsAction, VoidCallback>{}
          : <CustomSemanticsAction, VoidCallback>{
              CustomSemanticsAction(label: l10n.nowPlayingPrevious): () =>
                  _miniSkipPrevious(ref),
              CustomSemanticsAction(label: l10n.nowPlayingNext): () =>
                  _miniSkipNext(ref),
            },
      child: GestureDetector(
        onHorizontalDragStart: isRadio
            ? null
            : (_) => _horizontalDragDistance = 0,
        onHorizontalDragUpdate: isRadio
            ? null
            : (details) => _horizontalDragDistance += details.primaryDelta ?? 0,
        onHorizontalDragCancel: isRadio
            ? null
            : () => _horizontalDragDistance = 0,
        onHorizontalDragEnd: isRadio ? null : _handleHorizontalDragEnd,
        onVerticalDragStart: enableVerticalExpandGesture
            ? _handleVerticalDragStart
            : null,
        onVerticalDragUpdate: enableVerticalExpandGesture
            ? _handleVerticalDragUpdate
            : null,
        onVerticalDragEnd: enableVerticalExpandGesture
            ? _handleVerticalDragEnd
            : null,
        onVerticalDragCancel: enableVerticalExpandGesture
            ? _resetVerticalDragState
            : null,
        child: g != null
            ? _dockCard(context, g)
            : DecoratedBox(
                decoration: BoxDecoration(
                  border:
                      (flattenWideStyle && !compactWideLandscapeMode && !oled)
                      ? null
                      : Border(
                          top: BorderSide(
                            color: cs.outlineVariant.withValues(alpha: 0.5),
                            width: 1,
                          ),
                        ),
                ),
                child: Material(
                  color: compactWideLandscapeMode
                      ? miniPlayerColor
                      : (flattenWideStyle
                            ? Colors.transparent
                            : miniPlayerColor),
                  child: InkWell(
                    onTap: _handleTap,
                    child: compactWideLandscapeMode
                        ? Padding(
                            padding: EdgeInsets.fromLTRB(
                              16,
                              widget.shortHeight ? 4 : 10,
                              10,
                              (widget.shortHeight ? 4 : 10) +
                                  widget.bottomInset,
                            ),
                            child: Row(
                              children: <Widget>[
                                _miniPlayerArtwork(
                                  isRadio: isRadio,
                                  radioArtUrl: radioArtUrl,
                                  coverArtId: coverArtId,
                                  coverArtUrl: coverArtUrl,
                                  isExternalSource: widget.isExternalSource,
                                  size: widget.shortHeight ? 48 : 64,
                                  placeholderSize: widget.shortHeight ? 36 : 48,
                                  colorScheme: cs,
                                  shape: ArtworkShapeRole.miniPlayer,
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  // ponytail: the strip holds two lines up to about
                                  // 1.5x text; above that they overflow.
                                  child: MediaQuery.withClampedTextScaling(
                                    maxScaleFactor: 1.5,
                                    child: _miniPlayerTrackText(
                                      context,
                                      title: songTitle,
                                      artist: songArtist,
                                      large: !widget.shortHeight,
                                      castLine: castLine?.$1,
                                      castConnecting: castLine?.$2 ?? false,
                                    ),
                                  ),
                                ),
                                if (playFollowsText) const SizedBox(width: 12),
                                if (widget.showSkipButtons && !isRadio)
                                  IconButton(
                                    tooltip: l10n.nowPlayingPrevious,
                                    onPressed: () => _miniSkipPrevious(ref),
                                    icon: const Icon(
                                      Icons.skip_previous_rounded,
                                      size: 28,
                                    ),
                                  ),
                                IconButton(
                                  tooltip: isPlaying
                                      ? l10n.miniPlayerPause
                                      : l10n.miniPlayerPlay,
                                  style: IconButton.styleFrom(
                                    backgroundColor: playFill,
                                    foregroundColor: onPlayFill,
                                    side: colorStyle.controlEdgeSide,
                                    shape: const CircleBorder(),
                                    minimumSize: const Size(52, 52),
                                    padding: const EdgeInsets.all(8),
                                  ),
                                  onPressed: () => togglePlayPause(
                                    ref,
                                    isPlaying: isPlaying,
                                  ),
                                  icon: _remoteLoadingPlayPauseIcon(
                                    isExternalSource: widget.isExternalSource,
                                    playback: playback,
                                    isPlaying: isPlaying,
                                    loadingColor: onPlayFill,
                                    size: 28,
                                  ),
                                ),
                                if (widget.showSkipButtons && !isRadio)
                                  IconButton(
                                    tooltip: l10n.miniPlayerSkipNext,
                                    onPressed: () => _miniSkipNext(ref),
                                    icon: const Icon(
                                      Icons.skip_next_rounded,
                                      size: 28,
                                    ),
                                  ),
                                if (isRadio)
                                  IconButton(
                                    tooltip: l10n.radioStopStation,
                                    onPressed: () => _miniStopRadio(ref),
                                    icon: const Icon(
                                      Icons.stop_rounded,
                                      size: 28,
                                    ),
                                  ),
                                CastButton(
                                  onlyWhileActive: true,
                                  builder:
                                      (
                                        context, {
                                        required tooltip,
                                        required icon,
                                        required onPressed,
                                      }) => IconButton(
                                        tooltip: tooltip,
                                        onPressed: onPressed,
                                        icon: icon,
                                      ),
                                ),
                                if (!isRadio)
                                  _remoteLikeSemantics(
                                    playback.currentSongId,
                                    widget.isExternalSource,
                                    IconButton(
                                      tooltip:
                                          _isRemoteSong(
                                            playback.currentSongId,
                                            widget.isExternalSource,
                                          )
                                          ? l10n.actionLikeUnavailableRemote
                                          : playback.isCurrentSongLiked
                                          ? l10n.actionLiked
                                          : l10n.actionLike,
                                      onPressed: () => _miniToggleLike(
                                        context,
                                        ref,
                                        playback.currentSongId,
                                        widget.isExternalSource,
                                      ),
                                      icon: _MiniLikeIcon(
                                        key: ValueKey<String?>(
                                          playback.currentSongId,
                                        ),
                                        liked: playback.isCurrentSongLiked,
                                        size: 26,
                                        color:
                                            _isRemoteSong(
                                              playback.currentSongId,
                                              widget.isExternalSource,
                                            )
                                            ? cs.onSurface.withValues(
                                                alpha: 0.38,
                                              )
                                            : playback.isCurrentSongLiked
                                            ? cs.primary
                                            : cs.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          )
                        : _fillBehind(
                            context,
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Padding(
                                  padding: dockedPadding,
                                  child: _portraitRow(context, compact: false),
                                ),
                                if (!flattenWideStyle &&
                                    widget.progressStyle ==
                                        MiniProgressStyle.edgeLine)
                                  _LivePlaybackProgressBar(
                                    playback: playback,
                                    isRadio: isRadio,
                                  ),
                                // Keeps the strip 64 tall without a bar.
                                if (!flattenWideStyle &&
                                    widget.progressStyle !=
                                        MiniProgressStyle.edgeLine)
                                  const SizedBox(height: 3),
                              ],
                            ),
                          ),
                  ),
                ),
              ),
      ),
    );
    return strip;
  }

  /// The floating and compact card styles; every other strip is a flat bar.
  bool get _isCard =>
      !widget.compactWideLandscapeMode &&
      !widget.flattenWideStyle &&
      widget.dockStyle != MiniDockStyle.docked;

  @override
  Widget build(BuildContext context) {
    if (!_isCard) {
      return _buildStrip(context, null);
    }
    // The margins sit outside the gestures: only the card taps and skips; the
    // sheet's drag surface still covers the whole slot. A tablet card measures
    // the pane it sits in (the sheet clip uses the same width).
    return LayoutBuilder(
      builder: (context, box) {
        final g = miniDockGeometry(
          widget.dockStyle,
          gestureFloor: widget.gestureFloor,
          paneWidth: widget.wide ? box.maxWidth : null,
        );
        return Padding(
          padding: EdgeInsets.fromLTRB(
            g.side,
            g.top,
            g.side + rightSystemInsetFor(context),
            g.bottom,
          ),
          child: _buildStrip(context, g),
        );
      },
    );
  }

  /// Fill and the rings draw nothing for radio (no position).
  bool get _showsFill =>
      widget.progressStyle == MiniProgressStyle.fill && !widget.isRadio;

  /// The Fill variant behind [child] (the docked strip's content).
  Widget _fillBehind(BuildContext context, Widget child) => _showsFill
      ? Stack(
          children: <Widget>[
            Positioned.fill(child: _fillPaint(context)),
            child,
          ],
        )
      : child;

  Widget _fillPaint(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final alpha = miniProgressFillAlpha(Theme.of(context).brightness);
    final direction = Directionality.of(context);
    // Only the docked dark strip needs a solid edge to stay visible.
    final opaqueEdge =
        widget.dockStyle == MiniDockStyle.docked &&
        Theme.of(context).brightness == Brightness.dark;
    return _MiniProgressPaint(
      playback: widget.playback,
      painterFor: (value) => MiniProgressFillPainter(
        value: value,
        color: cs.primary.withValues(alpha: alpha),
        edge: cs.primary.withValues(alpha: opaqueEdge ? 1 : 0.7),
        textDirection: direction,
      ),
    );
  }

  /// A progress ring painted in a [box] px square centred on its parent and
  /// overflowing it; it never takes part in layout or hit testing.
  Widget _ringOverlay(
    BuildContext context, {
    required double box,
    required double cornerRadius,
    required Color color,
  }) {
    final track = Theme.of(context).colorScheme.onSurfaceVariant
        .withValues(alpha: 0.3);
    return Positioned.fill(
      child: IgnorePointer(
        child: OverflowBox(
          minWidth: box,
          maxWidth: box,
          minHeight: box,
          maxHeight: box,
          child: _MiniProgressPaint(
            playback: widget.playback,
            painterFor: (value) => MiniProgressRingPainter(
              value: value,
              cornerRadius: cornerRadius,
              track: track,
              color: color,
            ),
          ),
        ),
      ),
    );
  }

  /// The floating and compact card around the control row.
  Widget _dockCard(BuildContext context, MiniDockGeometry g) {
    final compact = widget.dockStyle == MiniDockStyle.compact;
    // Fixed height: the slot pages and the sheet reserve never grows. Large
    // text drops the artist line instead (see [_portraitRow]).
    return SizedBox(
      height: g.cardHeight,
      child: MiniDockCard(
        radius: miniDockCardRadius(
          ref.watch(miniPlayerArtShapeProvider),
          g.coverExtent,
        ),
        child: InkWell(
          onTap: _handleTap,
          child: Stack(
            children: <Widget>[
              if (_showsFill) Positioned.fill(child: _fillPaint(context)),
              Padding(
                // Compact: 4 px above and below a 48 px row, so the 40 px
                // cover still sits 8 px from the edges and every button
                // keeps a 48 px hit target.
                padding: compact
                    ? const EdgeInsets.fromLTRB(kMiniDockInset, 4, 4, 4)
                    : const EdgeInsets.all(kMiniDockInset).copyWith(right: 4),
                child: _portraitRow(context, compact: compact, g: g),
              ),
              if (widget.progressStyle == MiniProgressStyle.edgeLine)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: _LivePlaybackProgressBar(
                    playback: widget.playback,
                    isRadio: widget.isRadio,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The phone strip's control row. [compact] is the Compact dock style: a
  /// 40 px cover, one title line and no heart.
  Widget _portraitRow(
    BuildContext context, {
    required bool compact,
    MiniDockGeometry? g,
  }) {
    final playback = widget.playback;
    final l10n = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final colorStyle = NavisColorStyleData.of(context);
    final playFill = colorStyle.playButtonFill(cs);
    final onPlayFill = colorStyle.onPlayButtonFill(cs);
    final compactControls = MediaQuery.sizeOf(context).width < 380;
    // Compact keeps 40 px visuals but 48 px hit targets (Material minimum).
    final tap = compact ? 48.0 : _miniTapTarget;
    final isPlaying = playback.playing;
    final isRadio = widget.isRadio;
    final playFollowsText = !widget.showSkipButtons || isRadio;
    final songTitle = widget.songTitle;
    final songArtist = widget.songArtist;
    final castLine = _miniCastLine(context, ref);
    final coverArtId = widget.coverArtId;
    final coverArtUrl = widget.coverArtUrl;
    final radioArtUrl = widget.radioArtUrl;
    final wide = widget.wide && g != null;
    final slot = g?.coverExtent ?? (compact ? 40.0 : 48.0);
    // A fixed-height card or phone Docked strip (its 64 px reserve) cannot
    // grow for two lines of large text: it keeps the title only (the title
    // itself still scales up to 1.6x). Rail Docked (flattenWideStyle) grows.
    final titleOnly =
        compact ||
        ((g != null || !widget.flattenWideStyle) &&
            MediaQuery.textScalerOf(context).scale(1) > 1.15);
    // Radio draws no progress, so its cover keeps the full slot (as Off).
    final coverRing =
        widget.progressStyle == MiniProgressStyle.coverRing && !isRadio;
    final art = _miniPlayerArtwork(
      isRadio: isRadio,
      radioArtUrl: radioArtUrl,
      coverArtId: coverArtId,
      coverArtUrl: coverArtUrl,
      isExternalSource: widget.isExternalSource,
      size: coverRing ? slot - 4 : slot,
      colorScheme: cs,
      shape: ArtworkShapeRole.miniPlayer,
    );
    // The play button's visual size (its IconButton lays out at a padded
    // 48 px hit box); the ring sits 2.5 px outside it.
    final playVisual = compact
        ? 40.0
        : (wide ? 48.0 : (compactControls ? tap : 46.0));
    final ringsPlay =
        widget.progressStyle == MiniProgressStyle.ring && !isRadio;
    final playButton = IconButton(
      tooltip: isPlaying ? l10n.miniPlayerPause : l10n.miniPlayerPlay,
      style: IconButton.styleFrom(
        backgroundColor: playFill,
        foregroundColor: onPlayFill,
        side: colorStyle.controlEdgeSide,
        shape: const CircleBorder(),
        minimumSize: Size(playVisual, playVisual),
        padding: const EdgeInsets.all(6),
      ),
      onPressed: () => togglePlayPause(ref, isPlaying: isPlaying),
      icon: _remoteLoadingPlayPauseIcon(
        isExternalSource: widget.isExternalSource,
        playback: playback,
        isPlaying: isPlaying,
        loadingColor: onPlayFill,
        size: 22,
      ),
    );
    final coverSlot = coverRing
        ? SizedBox.square(
            dimension: slot,
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: <Widget>[
                art,
                _ringOverlay(
                  context,
                  box: slot + 2 * _kCoverRingOvershoot,
                  cornerRadius: miniCoverRingRadius(
                    ref.watch(miniPlayerArtShapeProvider),
                    slot - 4,
                  ),
                  color: cs.primary,
                ),
              ],
            ),
          )
        : art;
    return Row(
      children: <Widget>[
        _ArrivalRise(
          name: 'cover',
          start: 30,
          rise: 0,
          scaleFrom: 0.98,
          child: coverSlot,
        ),
        const SizedBox(width: 12),
        Expanded(
          // ponytail: this strip is two lines (one above 1.15x text, so the
          // phone strip keeps its reserve); at 3x text one
          // ellipsis-only word fits, so cap at 1.6x. Wider
          // layouts and Now Playing keep full scaling.
          child: _ArrivalRise(
            name: 'title',
            start: 60,
            rise: 12,
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.6,
              child: _miniPlayerTrackText(
                context,
                title: songTitle,
                artist: songArtist,
                large: wide,
                titleOnly: titleOnly,
                castLine: castLine?.$1,
                castConnecting: castLine?.$2 ?? false,
              ),
            ),
          ),
        ),
        if (playFollowsText) const SizedBox(width: 12),
        if (widget.showSkipButtons && !isRadio)
          _ArrivalRise(
            start: 90,
            rise: 12,
            child: IconButton(
              tooltip: l10n.nowPlayingPrevious,
              constraints: BoxConstraints(minWidth: tap, minHeight: tap),
              padding: EdgeInsets.zero,
              onPressed: () => _miniSkipPrevious(ref),
              icon: const Icon(Icons.skip_previous_rounded, size: 19),
            ),
          ),
        _ArrivalRise(
          name: 'play',
          start: 90,
          rise: 12,
          child: ringsPlay
              ? Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    playButton,
                    _ringOverlay(
                      context,
                      box: playVisual + 10,
                      cornerRadius: playVisual / 2 + 3.75,
                      color: playFill,
                    ),
                  ],
                )
              : playButton,
        ),
        if (widget.showSkipButtons && !isRadio)
          _ArrivalRise(
            start: 90,
            rise: 12,
            child: IconButton(
              tooltip: l10n.miniPlayerSkipNext,
              constraints: BoxConstraints(minWidth: tap, minHeight: tap),
              padding: EdgeInsets.zero,
              onPressed: () => _miniSkipNext(ref),
              icon: const Icon(Icons.skip_next_rounded, size: 19),
            ),
          ),
        if (isRadio)
          _ArrivalRise(
            name: 'end',
            start: 120,
            rise: 12,
            child: IconButton(
              tooltip: l10n.radioStopStation,
              constraints: BoxConstraints(minWidth: tap, minHeight: tap),
              padding: const EdgeInsets.fromLTRB(4, 6, 6, 6),
              onPressed: () => _miniStopRadio(ref),
              icon: const Icon(Icons.stop_rounded, size: 20),
            ),
          ),
        _ArrivalRise(
          start: 120,
          rise: 12,
          child: CastButton(
            onlyWhileActive: true,
            builder:
                (
                  context, {
                  required tooltip,
                  required icon,
                  required onPressed,
                }) => IconButton(
                  tooltip: tooltip,
                  constraints: BoxConstraints(minWidth: tap, minHeight: tap),
                  padding: EdgeInsets.zero,
                  onPressed: onPressed,
                  icon: icon,
                ),
          ),
        ),
        if (!isRadio && !compact)
          _ArrivalRise(
            name: wide ? null : 'end',
            start: 120,
            rise: 12,
            child: _remoteLikeSemantics(
              playback.currentSongId,
              widget.isExternalSource,
              IconButton(
                tooltip:
                    _isRemoteSong(
                      playback.currentSongId,
                      widget.isExternalSource,
                    )
                    ? l10n.actionLikeUnavailableRemote
                    : playback.isCurrentSongLiked
                    ? l10n.actionLiked
                    : l10n.actionLike,
                constraints: BoxConstraints(minWidth: tap, minHeight: tap),
                padding: EdgeInsets.zero,
                onPressed: () => _miniToggleLike(
                  context,
                  ref,
                  playback.currentSongId,
                  widget.isExternalSource,
                ),
                icon: _MiniLikeIcon(
                  key: ValueKey<String?>(playback.currentSongId),
                  liked: playback.isCurrentSongLiked,
                  size: 19,
                  color:
                      _isRemoteSong(
                        playback.currentSongId,
                        widget.isExternalSource,
                      )
                      ? cs.onSurface.withValues(alpha: 0.38)
                      : playback.isCurrentSongLiked
                      ? cs.primary
                      : cs.onSurfaceVariant,
                ),
              ),
            ),
          ),
        if (wide && !isRadio && !compact)
          _ArrivalRise(
            name: 'end',
            start: 120,
            rise: 12,
            child: IconButton(
              tooltip: l10n.nowPlayingQueue,
              constraints: BoxConstraints(minWidth: tap, minHeight: tap),
              padding: EdgeInsets.zero,
              onPressed: () => NavService.showQueue(context, ref),
              icon: const Icon(Icons.queue_music_outlined, size: 20),
            ),
          ),
        SizedBox(width: compactControls || wide ? 0 : 4),
      ],
    );
  }
}

/// Hosts the bottom player sheet: playback starting fades it in with a 16 px
/// settle (the strip's parts then rise in turn, see [_ArrivalRise]); playback
/// ending fades it out with a 16 px drop, then removes it.
///
/// Only the [showPlayer] false to true edge arrives. The strip itself can be
/// remounted (style change, rotation) without replaying it, and a host built
/// with playback already active starts at rest. Reduce Motion keeps the 120 ms
/// opacity change and drops all travel; the tree is the same either way, so
/// the cover and Now Playing are never remounted.
class _SlideUpPlayerTransition extends StatefulWidget {
  const new({required this.showPlayer, required this.child});

  final bool showPlayer;
  final Widget child;

  @override
  State<_SlideUpPlayerTransition> createState() =>
      _SlideUpPlayerTransitionState();
}

class _SlideUpPlayerTransitionState extends State<_SlideUpPlayerTransition>
    with SingleTickerProviderStateMixin {
  static const double _travel = 16;
  // The host's own motion ends at 160 ms of 240; the strip's parts use the rest.
  static const double _hostEnd = 160 / 240;

  late final AnimationController _controller;
  late final CurvedAnimation _arrival;
  Widget? _presentedChild;
  bool _reduce = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 240),
      // Reduce Motion shortens it to `track` (set below); the default
      // behaviour would collapse it to ~0 and lose the crossfade.
      animationBehavior: AnimationBehavior.preserve,
      vsync: this,
    );
    _arrival = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0, _hostEnd, curve: Easing.emphasizedDecelerate),
      reverseCurve: Easing.emphasizedAccelerate,
    );
    _controller.addStatusListener(_handleAnimationStatus);
    if (widget.showPlayer) {
      _controller.value = 1.0;
      _presentedChild = widget.child;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final motion = MotionPolicy.of(context);
    _reduce = motion.reduceMotion;
    _controller.duration = _controller.reverseDuration = motion.track;
  }

  void _handleAnimationStatus(AnimationStatus status) {
    if (status != AnimationStatus.dismissed ||
        widget.showPlayer ||
        _presentedChild == null ||
        !mounted) {
      return;
    }
    setState(() {
      _presentedChild = null;
    });
  }

  @override
  void didUpdateWidget(_SlideUpPlayerTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.showPlayer) {
      _presentedChild = widget.child;
      if (!oldWidget.showPlayer) {
        // The status listener still fires, so a hide clears the child.
        _controller.forward();
      }
    } else if (oldWidget.showPlayer) {
      _presentedChild = oldWidget.child;
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleAnimationStatus);
    _arrival.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final child = _presentedChild;
        if (child == null) {
          return const SizedBox.shrink();
        }
        final arriving =
            !_reduce && _controller.status == AnimationStatus.forward;
        return Positioned.fill(
          left: 0,
          child: IgnorePointer(
            key: const ValueKey<String>('playerExitIgnorePointer'),
            ignoring: !widget.showPlayer,
            child: FadeTransition(
              opacity: _arrival,
              child: Transform.translate(
                offset: Offset(0, _reduce ? 0 : _travel * (1 - _arrival.value)),
                child: _MiniArrival(
                  animation: arriving ? _controller : kAlwaysCompleteAnimation,
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The arrival controller for the [_ArrivalRise]s below it;
/// [kAlwaysCompleteAnimation] whenever nothing is arriving.
class _MiniArrival extends InheritedWidget {
  const new({required this.animation, required super.child});

  final Animation<double> animation;

  static Animation<double>? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_MiniArrival>()?.animation;

  @override
  bool updateShouldNotify(_MiniArrival oldWidget) =>
      animation != oldWidget.animation;
}

/// One part of the strip rising in: fades over 120 ms from [start] ms of the
/// 240 ms arrival, [rise] px of travel and a scale from [scaleFrom]. Without
/// an arrival above it (compact wide, rail) the child is returned as is. The
/// tree is the same at rest, so it never remounts the child.
class _ArrivalRise extends StatelessWidget {
  const new({
    required this.start,
    required this.rise,
    required this.child,
    this.scaleFrom = 1,
    this.name,
  });

  final double start;
  final double rise;
  final double scaleFrom;
  final String? name;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animation = _MiniArrival.maybeOf(context);
    if (animation == null) {
      return child;
    }
    final curve = Interval(
      start / 240,
      (start + 120) / 240,
      curve: Easing.emphasizedDecelerate,
    );
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final t = curve.transform(animation.value);
        final scale = scaleFrom + (1 - scaleFrom) * t;
        return Opacity(
          key: name == null ? null : ValueKey<String>('miniArrivalRise-$name'),
          opacity: t,
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.diagonal3Values(scale, scale, 1)
              ..setTranslationRaw(0, rise * (1 - t), 0),
            child: child,
          ),
        );
      },
    );
  }
}

/// The mini player's heart: pulses with [likeBounce] when [liked] flips. The
/// caller keys it by song, so a skip to an already liked song mounts a fresh
/// one that stays still.
class _MiniLikeIcon extends StatefulWidget {
  const new({
    required this.liked,
    required this.size,
    required this.color,
    super.key,
  });

  final bool liked;
  final double size;
  final Color color;

  @override
  State<_MiniLikeIcon> createState() => _MiniLikeIconState();
}

class _MiniLikeIconState extends State<_MiniLikeIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: kLikeBounceDuration,
  );
  late final Animation<double> _scale = likeBounce.animate(_controller);

  @override
  void didUpdateWidget(_MiniLikeIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.liked != oldWidget.liked &&
        !MotionPolicy.of(context).reduceMotion) {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      key: const ValueKey<String>('miniHeartBounce'),
      scale: _scale,
      child: Icon(
        widget.liked ? Icons.favorite : Icons.favorite_border,
        size: widget.size,
        color: widget.color,
      ),
    );
  }
}

/// The mini players' thin progress bar. It alone watches the playback
/// position, so position ticks repaint the bar rather than the player.
class _LivePlaybackProgressBar extends ConsumerWidget {
  const new({required this.playback, required this.isRadio});

  final PlaybackSnapshot playback;
  final bool isRadio;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final double? value;
    if (isRadio) {
      value =
          playback.processingState == AudioProcessingState.loading ||
              playback.processingState == AudioProcessingState.buffering
          ? null
          : 0.0;
    } else {
      value = miniProgressFraction(
        watchDisplayedPlaybackPosition(ref, playback),
        playback.duration,
      );
    }
    return RepaintBoundary(
      child: LinearProgressIndicator(
        value: value,
        minHeight: 3,
        color: cs.primary,
        backgroundColor: cs.primary.withValues(alpha: 0.12),
      ),
    );
  }
}

/// The leaf that watches the displayed position for a ring or the Fill: a
/// tick repaints this [CustomPaint] only, never the strip around it.
class _MiniProgressPaint extends ConsumerWidget {
  const new({required this.playback, required this.painterFor});

  final PlaybackSnapshot playback;
  final CustomPainter Function(double value) painterFor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = miniProgressFraction(
      watchDisplayedPlaybackPosition(ref, playback),
      playback.duration,
    );
    return RepaintBoundary(child: CustomPaint(painter: painterFor(value)));
  }
}

/// Small square cover art for a radio station in the mini player.
class _MiniRadioArt extends ConsumerWidget {
  const new({
    required this.artUrl,
    required this.colorScheme,
    this.size = 48,
    this.shape = ArtworkShapeRole.cover,
  });

  final String? artUrl;
  final ColorScheme colorScheme;
  final double size;
  final ArtworkShapeRole shape;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = artUrl;
    return ClipRRect(
      borderRadius: artworkBorderRadius(
        ref.watch(artworkShapeProvider(shape)),
        extent: size,
      ),
      child: url != null && url.isNotEmpty
          ? ExternalArtworkImage(
              url: url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              feature: IntegrationFeature.radioNowPlaying,
              fallbackBuilder: (_) => _placeholder(),
            )
          : _placeholder(),
    );
  }

  Widget _placeholder() {
    return Container(
      width: size,
      height: size,
      color: colorScheme.primaryContainer,
      alignment: Alignment.center,
      child: Icon(
        Icons.radio,
        size: size * 0.5,
        color: colorScheme.onPrimaryContainer,
      ),
    );
  }
}

/// Remote/non-library fallback cover art in the mini player.
class _MiniRemoteArt extends ConsumerWidget {
  const new({
    required this.artUrl,
    required this.colorScheme,
    this.size = 48,
    this.shape = ArtworkShapeRole.cover,
  });

  final String? artUrl;
  final ColorScheme colorScheme;
  final double size;
  final ArtworkShapeRole shape;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = artUrl;
    return ClipRRect(
      borderRadius: artworkBorderRadius(
        ref.watch(artworkShapeProvider(shape)),
        extent: size,
      ),
      child: url != null && url.isNotEmpty
          ? ExternalArtworkImage(
              url: url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              fallbackBuilder: (_) => _placeholder(),
            )
          : _placeholder(),
    );
  }

  Widget _placeholder() {
    return Container(
      width: size,
      height: size,
      color: colorScheme.secondaryContainer,
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note,
        size: size * 0.5,
        color: colorScheme.onSecondaryContainer,
      ),
    );
  }
}
