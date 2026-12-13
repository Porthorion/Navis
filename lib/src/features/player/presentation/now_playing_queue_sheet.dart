import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/playback_surface_presentation.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/player/presentation/queue_sheet_drag.dart';
import 'package:navis/src/providers/app_providers.dart'
    show playerStateProvider, songByIdProvider;
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_tokens.dart';

/// The Cover with What's Next sheet on the portrait phone body: the Up Next
/// peek at rest, the whole queue when pulled up.
///
/// It is a layer over the Now Playing column. One controller holds the sheet's
/// position (0 peek, 1 full); the queue's open state stays the shell's
/// [PlayerOverlayRoute.queue], so full is exactly "the route is in the
/// stack":
///
/// * a drag or tap on the peek settles by velocity or position, and opening
///   calls [onOpenQueue] once (its `_push` plays the haptic);
/// * a route change from outside (Back, Escape, the Queue button, the
///   diagnostics) animates to match, without a second animation or haptic;
/// * closing goes through [onCloseQueue], the shell's own close, so Back and
///   the sheet's own gestures play the one haptic and restore focus alike.
///
/// While mounted it reports itself through [onHostedChanged], so the shell
/// leaves the queue to this sheet (and skips its 95% overlay) only while Now
/// Playing is open on a body that builds it.
class NowPlayingQueueSheet extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.peekRows,
    required this.peekHeight,
    required this.bodyHeight,
    required this.bottomInset,
    required this.onOpenQueue,
    required this.onCloseQueue,
    this.onHostedChanged,
  });

  final int peekRows;

  /// The peek panel's height ([nowPlayingUpNextPeekHeight], compact rows).
  final double peekHeight;

  /// The body's height: the sheet's top at full.
  final double bodyHeight;

  /// The bottom safe inset; the sheet bleeds under it like the peek.
  final double bottomInset;
  final VoidCallback onOpenQueue;
  final VoidCallback onCloseQueue;
  final ValueChanged<bool>? onHostedChanged;

  @override
  ConsumerState<NowPlayingQueueSheet> createState() =>
      _NowPlayingQueueSheetState();
}

class _NowPlayingQueueSheetState extends ConsumerState<NowPlayingQueueSheet>
    with SingleTickerProviderStateMixin {
  /// The crossfade between the peek rows and the queue runs over the last
  /// quarter of the travel.
  static const double _fadeStart = 0.75;

  late final AnimationController _controller;
  final ScrollController _scroll = ScrollController();
  late final QueueSheetDragTracker _drag;

  /// The plain drag detector (peek, mid-travel) owns a gesture in flight; its
  /// callbacks stay set until it ends: a recognizer disposed mid-gesture never
  /// reports its end.
  bool _detectorDragging = false;

  /// A finger is moving the sheet: the detector's, or the tracker's, which
  /// clears its own flag on every way out (release, cancel, a reorder or a
  /// swipe taking the gesture, a layout switch), so this cannot stick.
  bool get _gestureDragging => _detectorDragging || _drag.draggingSheet;

  /// Whether the queue route was open when the finger went down. The route is
  /// re-read on release: Back during the drag wins over where the finger ends.
  bool? _routeAtDragStart;

  /// Keeps the surface (and the list's scroll offset) alive across the
  /// wrapper swap at rest.
  final GlobalKey _surfaceKey = GlobalKey();
  double _animTarget = 0;

  /// The route says full and Now Playing is open: the sheet's target.
  bool get _want =>
      ref.read(queueOverlayVisibleProvider) &&
      ref.read(playerSheetExpandedProvider);

  double get _range => math.max(1, widget.bodyHeight - widget.peekHeight);

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      value: _want ? 1 : 0,
      duration: const Duration(milliseconds: 230),
    );
    _animTarget = _controller.value;
    _drag = QueueSheetDragTracker(
      isListAtTop: _listAtTopAt,
      isDismissing: () =>
          _detectorDragging || (_animTarget == 0 && _controller.value < 1),
      onDragStart: () =>
          _routeAtDragStart = ref.read(queueOverlayVisibleProvider),
      onDragDelta: _move,
      onDragEnd: (v) => _settle(v, threshold: 0.7),
      onDragCancel: (wasDragging) {
        if (wasDragging) _settle(0, threshold: 0.85);
      },
      onPull: (dy) {
        _move(dy);
        if (_drag.pullDistance >= QueueSheetDragTracker.pullDismissDistance ||
            _controller.value < 0.72) {
          _goPeek();
        }
      },
      onSettle: () {
        // The tracker let go without an end (a reorder took the gesture, or a
        // wheel pull went quiet): the route says where the sheet belongs.
        _routeAtDragStart = null;
        if (mounted && !_detectorDragging) _followRoute();
      },
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
    // The shell defers its own state change, but never learn of the sheet
    // during the build that mounts it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onHostedChanged?.call(true);
    });
  }

  @override
  void dispose() {
    widget.onHostedChanged?.call(false);
    _drag.dispose();
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool _listAtTopAt(Offset globalPosition) {
    if (!_scroll.hasClients) return true;
    final position = _scroll.position;
    if (position.pixels <= 0.0) return true;
    final box = position.context.storageContext.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return true;
    return !(Offset.zero & box.size).contains(
      box.globalToLocal(globalPosition),
    );
  }

  void _move(double dy) {
    _controller.value = (_controller.value - dy / _range).clamp(0.0, 1.0);
  }

  void _animateTo(double target) {
    _animTarget = target;
    final motion = MotionPolicy.of(context);
    if (motion.reduceMotion) {
      _controller.value = target;
      return;
    }
    _controller.animateTo(
      target,
      duration: motion.surface,
      curve: Curves.easeOutCubic,
    );
  }

  void _goFull() {
    _animateTo(1);
    if (!ref.read(queueOverlayVisibleProvider)) widget.onOpenQueue();
  }

  void _goPeek() {
    _animateTo(0);
    if (ref.read(queueOverlayVisibleProvider)) widget.onCloseQueue();
  }

  void _settle(double velocity, {double threshold = 0.5}) {
    final routeAtStart = _routeAtDragStart;
    _routeAtDragStart = null;
    if (routeAtStart != null &&
        routeAtStart != ref.read(queueOverlayVisibleProvider)) {
      // Back, Escape or a tab change closed (or opened) the queue under the
      // finger: follow the route, never reopen or close it from the release.
      _followRoute();
      return;
    }
    final up = velocity.abs() > QueueSheetDragTracker.flingVelocityThreshold
        ? velocity < 0
        : _controller.value >= threshold;
    up ? _goFull() : _goPeek();
  }

  /// The route or Now Playing changed: follow it, unless a finger is moving
  /// the sheet (its release decides then).
  void _retarget({required bool expandedChanged}) {
    if (!ref.read(playerSheetExpandedProvider)) {
      // The player collapsed under a finger: that gesture is over for the
      // sheet, whatever the tracker or the detector still believe.
      _drag.resetForLayoutSwitch();
      _detectorDragging = false;
      _routeAtDragStart = null;
      _animTarget = 0;
      _controller.value = 0;
      return;
    }
    if (expandedChanged) {
      // Ownership moved to the sheet with the queue route already set (the
      // diagnostics' queue-only open): no travel, it is simply full.
      _animTarget = _want ? 1 : 0;
      _controller.value = _animTarget;
      return;
    }
    if (_gestureDragging) return;
    _followRoute();
  }

  void _followRoute() {
    final target = _want ? 1.0 : 0.0;
    if (_animTarget == target &&
        (_controller.isAnimating || _controller.value == target)) {
      return;
    }
    _animateTo(target);
  }

  void _detectorStart(DragStartDetails _) {
    // The tracker captured this finger first: it is the one moving the sheet.
    if (_drag.draggingSheet) return;
    _detectorDragging = true;
    _routeAtDragStart = ref.read(queueOverlayVisibleProvider);
    _controller.stop();
  }

  void _detectorUpdate(DragUpdateDetails d) {
    if (_detectorDragging) _move(d.delta.dy);
  }

  void _detectorEnd(DragEndDetails d) {
    if (!_detectorDragging) return;
    _detectorDragging = false;
    setState(() {});
    _settle(d.primaryVelocity ?? 0);
  }

  void _detectorCancel() {
    if (!_detectorDragging) return;
    _detectorDragging = false;
    setState(() {});
    _settle(0);
  }

  Widget _nowPlayingRow(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final playback = ref.watch(playerStateProvider);
    final id = playback.currentSongId;
    final song = id == null
        ? null
        : ref.watch(songByIdProvider(id)).asData?.value;
    return ConstrainedBox(
      key: const ValueKey<String>('nowPlayingQueueSheetRow'),
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 16, end: 8),
        child: Row(
          children: <Widget>[
            SizedBox.square(
              dimension: 48,
              child: CoverArtImage(
                coverArtId: song?.coverArt,
                revision: song?.coverArtRevision ?? 0,
                size: kCoverArtStandardSize,
                width: 48,
                height: 48,
                shape: ArtworkShapeRole.cover,
                isExternalSource: song?.isExternal ?? false,
                remoteSourceIndicatorPolicy: RemoteSourceIndicatorPolicy.hidden,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    song?.title ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    song?.artistName ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              tooltip: playback.playing
                  ? l10n.nowPlayingPause
                  : l10n.nowPlayingPlay,
              icon: Icon(playback.playing ? Icons.pause : Icons.play_arrow),
              onPressed: () =>
                  togglePlayPause(ref, isPlaying: playback.playing),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      queueOverlayVisibleProvider,
      (_, _) => _retarget(expandedChanged: false),
    );
    ref.listen(
      playerSheetExpandedProvider,
      (_, _) => _retarget(expandedChanged: true),
    );
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final fullHeight = widget.bodyHeight + widget.bottomInset;
    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Positioned(
          left: 0,
          right: 0,
          bottom: -widget.bottomInset,
          height: fullHeight,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final progress = _controller.value;
              final fade = ((progress - _fadeStart) / (1 - _fadeStart)).clamp(
                0.0,
                1.0,
              );
              final isFull = progress >= 0.999;
              // At rest the peek paints the panel itself (rounded top, bleeding
              // under the inset); the surface only joins once the sheet moves.
              final surface = DecoratedBox(
                key: _surfaceKey,
                decoration: BoxDecoration(
                  color: progress > 0
                      ? theme.colorScheme.surfaceContainerLow
                      : null,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(NavisRadius.xl),
                  ),
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    if (fade < 1)
                      Positioned(
                        key: const ValueKey<String>('nowPlayingQueueSheetPeek'),
                        left: 0,
                        right: 0,
                        top: 0,
                        height: widget.peekHeight,
                        child: IgnorePointer(
                          ignoring: fade > 0.5,
                          child: ExcludeSemantics(
                            excluding: fade > 0.5,
                            child: Opacity(
                              opacity: 1 - fade,
                              child: NowPlayingUpNextPeek(
                                rows: widget.peekRows,
                                compactRows: true,
                                swipeOpens: false,
                                bottomBleed: widget.bottomInset,
                                onOpenQueue: _goFull,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (fade > 0)
                      Positioned.fill(
                        key: const ValueKey<String>('nowPlayingQueueSheetFull'),
                        child: FocusScope(
                          autofocus: true,
                          child: IgnorePointer(
                            ignoring: fade < 0.5,
                            child: ExcludeSemantics(
                              excluding: fade < 0.5,
                              child: Opacity(
                                opacity: fade,
                                child: Column(
                                  children: <Widget>[
                                    Center(
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          top: 8,
                                          bottom: 4,
                                        ),
                                        child: Container(
                                          width: 22,
                                          height: 4,
                                          decoration: BoxDecoration(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant
                                                .withValues(alpha: 0.4),
                                            borderRadius: NavisRadius.pillAll,
                                          ),
                                        ),
                                      ),
                                    ),
                                    _nowPlayingRow(context),
                                    Expanded(
                                      child: QueueSheet(
                                        scrollController: _scroll,
                                        sheetDragActive: _drag.draggingSheet,
                                        onReorderDragChanged:
                                            _drag.setReorderActive,
                                        onItemSwipeActiveChanged:
                                            _drag.setItemSwiping,
                                        onClose: widget.onCloseQueue,
                                        embeddedMode: true,
                                        showBottomBar: true,
                                        showCloseButton: false,
                                        collapseButton: true,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
              // One stable wrapper: the tracker's Listener around the plain
              // detector, so the surface never changes parent mid-gesture. The
              // tracker owns the drag at full (a list in the way) and the
              // detector everywhere else; the other is switched off (the
              // tracker through isDismissing, the detector by null callbacks).
              final trackerOwns =
                  _drag.draggingSheet || (isFull && !_detectorDragging);
              final interactive = _drag.listener(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onVerticalDragStart: trackerOwns ? null : _detectorStart,
                  onVerticalDragUpdate: trackerOwns ? null : _detectorUpdate,
                  onVerticalDragEnd: trackerOwns ? null : _detectorEnd,
                  onVerticalDragCancel: trackerOwns ? null : _detectorCancel,
                  child: surface,
                ),
              );
              return Transform.translate(
                offset: Offset(0, (1 - progress) * _range),
                child: Semantics(
                  container: true,
                  label: l10n.nowPlayingUpNextTitle,
                  value: isFull
                      ? l10n.nowPlayingUpNextExpanded
                      : l10n.nowPlayingUpNextCollapsed,
                  // Only the action that works from this stop.
                  customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
                    if (isFull)
                      CustomSemanticsAction(
                        label: l10n.nowPlayingQueueCollapse,
                      ): _goPeek
                    else
                      CustomSemanticsAction(label: l10n.nowPlayingQueueExpand):
                          _goFull,
                  },
                  child: interactive,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
