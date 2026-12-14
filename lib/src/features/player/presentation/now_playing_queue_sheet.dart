import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart'
    show InnerDragClaim, PlayerSheetInnerDrag;
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/playback_surface_presentation.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_sheet_drag.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/providers/app_providers.dart'
    show playerStateProvider, songByIdProvider;
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/theme/navis_theme.dart' show navisSystemBarStyle;
import 'package:navis/src/theme/navis_tokens.dart';

/// The queue sheet on the portrait phone body (QU1): Hidden at rest, a Peek of
/// upcoming songs, and Full (the whole queue).
///
/// It is a layer over the Now Playing column. One controller holds the sheet's
/// position (0 hidden, [peekTop]'s value the Peek, 1 full); the queue's open
/// state stays the shell's [PlayerOverlayRoute.queue], so full is exactly "the
/// route is in the stack":
///
/// * a drag settles by velocity or position, and opening calls [onOpenQueue]
///   once (its `_push` plays the haptic);
/// * a route change from outside (Back, Escape, the Queue button, the
///   diagnostics) animates to match, without a second animation or haptic;
/// * closing goes through [onCloseQueue], the shell's own close, so Back and
///   the sheet's own gestures play the one haptic and restore focus alike.
///
/// Hidden paints, hits and announces nothing; the Peek is Now Playing's own
/// state (never a route): the sheet remembers it while mounted, Back returns it
/// to Hidden ([collapsePeek]), and a drag settles to the nearest stop (a
/// moderate fling from Hidden stops at the Peek, a strong one goes to full).
/// A light tick marks the Peek lock, at most once per gesture.
///
/// While mounted it reports itself through [onHostedChanged], so the shell
/// leaves the queue to this sheet (and skips its 95% overlay) only while Now
/// Playing is open on a body that builds it.
class NowPlayingQueueSheet extends ConsumerStatefulWidget {
  const new({
    super.key,
    required this.peekTop,
    required this.bodyHeight,
    required this.bottomInset,
    required this.onOpenQueue,
    required this.onCloseQueue,
    this.onHostedChanged,
    this.peekProgress,
    this.topBarExtent = 0,
    this.topBarFade,
    this.innerDrag,
    this.claimRegions = const <GlobalKey>[],
    this.claimExclusions = const <GlobalKey>[],
  });

  /// The body's height: the sheet's top at full. A host that gives the sheet
  /// the screen's top edge passes the full-bleed height (the sheet's own
  /// origin is the screen's top).
  final double bodyHeight;

  /// The sheet's top at the Peek stop, in the sheet's own coordinates.
  final double peekTop;

  /// The bottom safe inset; the sheet bleeds under it like the peek.
  final double bottomInset;
  final VoidCallback onOpenQueue;
  final VoidCallback onCloseQueue;
  final ValueChanged<bool>? onHostedChanged;

  /// 0 hidden, 1 from the Peek up: how far the sheet has risen to the Peek.
  final ValueNotifier<double>? peekProgress;

  /// QU1 P2: the band at the screen's top (status bar plus the player's top
  /// bar) that the sheet covers on its way to full, 0 when it covers none.
  final double topBarExtent;

  /// 0 while the sheet is clear of that band, 1 once it reaches the screen's
  /// top; the host fades its top bar by it (the bar paints above the sheet).
  final ValueNotifier<double>? topBarFade;

  /// The expanded player's relay: while mounted the sheet takes the drags the
  /// player hands over (an upward drag that starts on [claimRegions], any drag
  /// once the sheet is above its rest).
  final PlayerSheetInnerDrag? innerDrag;

  /// The controls whose bounding box starts a pull-up (read at gesture time).
  final List<GlobalKey> claimRegions;

  /// Parts of [claimRegions] that stay the player's: the seek bar, whose own
  /// press would seek if a vertical drag took the gesture off it (A4).
  final List<GlobalKey> claimExclusions;

  @override
  ConsumerState<NowPlayingQueueSheet> createState() =>
      NowPlayingQueueSheetState();
}

class NowPlayingQueueSheetState extends ConsumerState<NowPlayingQueueSheet>
    with SingleTickerProviderStateMixin {
  /// The crossfade between the peek rows and the queue runs over the last
  /// quarter of the travel.
  static const double _fadeStart = 0.75;

  late final AnimationController _controller;
  final FocusScopeNode _fullScope = FocusScopeNode();
  bool _wasFull = false;
  // The stop the current drag began from (0, the Peek or 1).
  double _startStop = 0;
  final ScrollController _scroll = ScrollController();
  late final QueueSheetDragTracker _drag;

  /// The plain drag detector (peek, mid-travel) owns a gesture in flight; its
  /// callbacks stay set until it ends: a recognizer disposed mid-gesture never
  /// reports its end.
  bool _detectorDragging = false;

  /// The expanded player handed this finger over ([PlayerSheetInnerDrag]): the
  /// detector's gesture without a detector. It ends with the relay's end or
  /// cancel, or is dropped (Back, a route change, the player closing) after
  /// which the relay's later calls do nothing.
  bool _outerClaim = false;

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

  double get _range => math.max(1, widget.bodyHeight);

  /// The controller value of the Peek stop.
  double get _peekValue => 1 - widget.peekTop / _range;

  /// The sheet's position (0 rest, 1 full), for tests.
  @visibleForTesting
  double get debugValue => _controller.value;

  @visibleForTesting
  double get debugPeekValue => _peekValue;

  /// Heading for, or resting at, the Peek stop.
  bool get _atPeek => _animTarget > 0 && _animTarget < 1;

  /// "Show Up Next": a hidden sheet rises to the Peek (the semantics action;
  /// a pull is not available to assistive tech). False when it is not hidden.
  bool showPeek() {
    if (_animTarget != 0) return false;
    _goPeekStop();
    return true;
  }

  /// Back from the Peek: to Hidden. False when the sheet is not at the Peek.
  /// Back during a pull from the player's controls drops that pull (the rest
  /// of the finger's travel is ignored) and returns the sheet to its rest.
  bool collapsePeek() {
    if (_outerClaim) {
      _dropClaim();
      _animateTo(0);
      return true;
    }
    if (!_atPeek) return false;
    _animateTo(0);
    return true;
  }

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      value: _want ? 1 : 0,
      duration: const Duration(milliseconds: 230),
    );
    _animTarget = _controller.value;
    _controller.addListener(_onTick);
    _drag = QueueSheetDragTracker(
      isListAtTop: _listAtTopAt,
      isDismissing: () =>
          _detectorDragging || (_animTarget != 1 && _controller.value < 1),
      onDragStart: () {
        _routeAtDragStart = ref.read(queueOverlayVisibleProvider);
        _startStop = _animTarget;
        _beginGesture(0.7);
      },
      onDragDelta: _dragMove,
      onDragEnd: (v) => _settle(v, threshold: 0.7),
      onDragCancel: (wasDragging) {
        if (wasDragging) _settle(0, threshold: 0.85);
      },
      onPull: (dy) {
        _move(dy);
        if (_drag.pullDistance >= QueueSheetDragTracker.pullDismissDistance ||
            _controller.value < 0.72) {
          _goHidden();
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
    _attach(widget.innerDrag);
    // The shell defers its own state change, but never learn of the sheet
    // during the build that mounts it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onHostedChanged?.call(true);
      // A stale fade from an earlier sheet (a rotation at half).
      _onTick();
    });
  }

  void _onTick() {
    final value = _controller.value;
    final fade = (value / math.max(0.01, _peekValue)).clamp(0.0, 1.0);
    final notifier = widget.peekProgress;
    if (notifier != null && notifier.value != fade) notifier.value = fade;
    _syncTopBarFade();
    // The queue takes focus once the sheet is at full, not on the first
    // frame of a drag that has not got there.
    final full = value >= 0.999;
    if (full && !_wasFull && !_gestureDragging) {
      _wasFull = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controller.value >= 0.999) _fullScope.requestFocus();
      });
    } else if (!full) {
      _wasFull = false;
    }
  }

  /// How far the sheet has risen into the top bar's band (the sheet's top is
  /// `(1 - value) * range` from the screen's top).
  void _syncTopBarFade() {
    final notifier = widget.topBarFade;
    if (notifier == null) return;
    final extent = widget.topBarExtent;
    final fade = extent <= 0
        ? 0.0
        : (1 - (1 - _controller.value) * _range / extent).clamp(0.0, 1.0);
    if (notifier.value != fade) notifier.value = fade;
  }

  void _attach(PlayerSheetInnerDrag? relay) {
    relay
      ?..probe = _probeClaim
      ..begin = _claimBegin
      ..update = _claimUpdate
      ..end = _claimEnd
      ..cancel = _claimCancel;
  }

  /// Clears the relay only while it is still ours: a successor sheet mounting
  /// in the same frame has already re-attached, and its handlers must stay.
  void _detach(PlayerSheetInnerDrag? relay) {
    if (relay?.probe == _probeClaim) relay?.detach();
  }

  /// Whether the relay may hand this drag over (the start is global): never
  /// while the queue is open or a finger already moves the sheet; from any
  /// start once the sheet is above its rest or heading there (a half stop, or
  /// settling toward one); at rest, or settling back to it, only upward from
  /// the controls.
  InnerDragClaim _probeClaim(Offset globalStart) {
    if (!mounted || _gestureDragging || ref.read(queueOverlayVisibleProvider)) {
      return InnerDragClaim.none;
    }
    // Heading above its rest: take any drag. Settling back to rest (target 0)
    // is at rest for the player: only the controls claim, upward.
    if (_animTarget > 0) return InnerDragClaim.any;
    Rect? region;
    for (final key in widget.claimRegions) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      region = region?.expandToInclude(rect) ?? rect;
    }
    if (region == null || !region.contains(globalStart)) {
      return InnerDragClaim.none;
    }
    for (final key in widget.claimExclusions) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      if ((box.localToGlobal(Offset.zero) & box.size).contains(globalStart)) {
        return InnerDragClaim.none;
      }
    }
    return InnerDragClaim.upward;
  }

  void _claimBegin() {
    dragStart();
    _outerClaim = _detectorDragging;
  }

  void _claimUpdate(double dy) {
    if (_outerClaim) dragUpdate(dy);
  }

  void _claimEnd(double velocity) {
    if (!_outerClaim) return;
    _outerClaim = false;
    dragEnd(velocity);
  }

  void _claimCancel() {
    if (!_outerClaim) return;
    _outerClaim = false;
    dragCancel();
  }

  void _dropClaim() {
    _outerClaim = false;
    _detectorDragging = false;
    _routeAtDragStart = null;
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(NowPlayingQueueSheet old) {
    super.didUpdateWidget(old);
    if (old.topBarExtent != widget.topBarExtent ||
        old.topBarFade != widget.topBarFade) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncTopBarFade();
      });
    }
    if (old.innerDrag != widget.innerDrag) {
      _detach(old.innerDrag);
      _attach(widget.innerDrag);
    }
    if (!_atPeek || _gestureDragging) return;
    if (widget.peekTop != old.peekTop && !_controller.isAnimating) {
      _animTarget = _peekValue;
      _controller.value = _peekValue;
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTick);
    _fullScope.dispose();
    _detach(widget.innerDrag);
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

  /// A finger's step (the wheel pull moves the sheet through [_move] alone).
  void _dragMove(double dy) {
    _move(dy);
    _tickPeekZone(dy);
  }

  // Peek lock (owner): one light tick per gesture, at most. A finger entering
  // the band [_settle] snaps to the Peek ticks (none on a flick, none leaving);
  // a release that settles at the Peek ticks on arrival unless it already did.
  double _zoneThreshold = 0.5;
  bool _inZone = false;
  bool _tickedThisGesture = false;
  double _travel = 0;
  double _travelAtSample = 0;
  // px/s over the last frame that had a move; unknown (so no tick) until two
  // frames have moved, which a flick to full has not given time for.
  double _speed = double.infinity;
  Duration? _sampleAt;
  int _stamps = 0;

  /// The upward position from which a release is full (see [_settle]).
  double _fullFrom(double threshold) =>
      math.max(threshold, (_peekValue + 1) / 2);

  /// A slow release above this settles at the Peek (a bit more than one row).
  double get _peekFrom =>
      nowPlayingUpNextRowHeight(context, compact: true) / _range;

  bool _inPeekZone(double v) => v > _peekFrom && v < _fullFrom(_zoneThreshold);

  void _beginGesture(double threshold) {
    _zoneThreshold = threshold;
    _inZone = _inPeekZone(_controller.value);
    _tickedThisGesture = false;
    _travel = _travelAtSample = 0;
    _speed = double.infinity;
    _sampleAt = null;
    _stamps = 0;
  }

  void _tickPeekLock() {
    if (_tickedThisGesture) return;
    _tickedThisGesture = true;
    NavisHaptics.tick(HapticCategory.playerGestures);
  }

  void _tickPeekZone(double dy) {
    _travel += dy;
    final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    final at = _sampleAt;
    if (at == null || now > at) {
      // The stamp seen at the first move may be long stale, so the speed is
      // measured from the second stamp on: two frames of moves, then known.
      if (at != null && _stamps > 1) {
        _speed =
            (_travel - _travelAtSample).abs() * 1e6 / (now - at).inMicroseconds;
      }
      _stamps++;
      _sampleAt = now;
      _travelAtSample = _travel;
    }
    final inZone = _inPeekZone(_controller.value);
    if (inZone == _inZone) return;
    _inZone = inZone;
    if (inZone && _speed < QueueSheetDragTracker.strongFlingVelocityThreshold) {
      _tickPeekLock();
    }
  }

  void _animateTo(double target, {VoidCallback? onArrive}) {
    _animTarget = target;
    final motion = MotionPolicy.of(context);
    if (motion.reduceMotion) {
      _controller.value = target;
      onArrive?.call();
      return;
    }
    final run = _controller.animateTo(
      target,
      duration: motion.surface,
      curve: Curves.easeOutCubic,
    );
    // Completion only: a cancelled animation never arrived.
    if (onArrive != null) unawaited(run.then<void>((_) => onArrive()));
  }

  void _goFull() {
    _animateTo(1);
    if (!ref.read(queueOverlayVisibleProvider)) widget.onOpenQueue();
  }

  void _goHidden() {
    _animateTo(0);
    if (ref.read(queueOverlayVisibleProvider)) widget.onCloseQueue();
  }

  /// The Peek, from Hidden or down from full (which closes the route). A
  /// release that lands here ticks once on arrival ([fromRelease]).
  void _goPeekStop({bool fromRelease = false}) {
    _animateTo(
      _peekValue,
      onArrive: fromRelease
          ? () {
              if (mounted) _tickPeekLock();
            }
          : null,
    );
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
    final value = _controller.value;
    final bool up;
    if (velocity.abs() > QueueSheetDragTracker.flingVelocityThreshold) {
      // FL1: an upward fling from Hidden rests at the Peek only when it is
      // moderate and released at or under it; a strong one, or one released
      // past it, carries on to full. Any way down is Hidden.
      if (velocity < 0 &&
          _startStop < _peekValue - 0.01 &&
          value <= _peekValue + 0.01 &&
          velocity > -QueueSheetDragTracker.strongFlingVelocityThreshold) {
        return _goPeekStop(fromRelease: true);
      }
      up = velocity < 0;
    } else {
      // Past the full threshold (halfway to full from the Peek) it is full;
      // under it the nearest of Hidden and the Peek.
      up = value >= _fullFrom(threshold);
      // A slow pull down from the Peek that took more than half of it away
      // closes it.
      if (!up &&
          _startStop > 0 &&
          _startStop < 1 &&
          value < _startStop - _peekValue / 2) {
        return _goHidden();
      }
      if (!up && value > _peekFrom) return _goPeekStop(fromRelease: true);
    }
    up ? _goFull() : _goHidden();
  }

  /// The route or Now Playing changed: follow it, unless a finger is moving
  /// the sheet (its release decides then).
  void _retarget({required bool expandedChanged}) {
    if (!ref.read(playerSheetExpandedProvider)) {
      // The player collapsed under a finger: that gesture is over for the
      // sheet, whatever the tracker or the detector still believe.
      _drag.resetForLayoutSwitch();
      _detectorDragging = false;
      _outerClaim = false;
      _routeAtDragStart = null;
      _animTarget = 0;
      _controller.value = 0;
      return;
    }
    // The queue opened or closed under a pull from the controls: the route
    // decides, the finger's remaining travel is ignored.
    if (_outerClaim) _dropClaim();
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
    // Closing the route from full is also how a drag settles at the Peek
    // ([_goPeekStop] sets the target first): the route follower keeps it.
    final target = _want
        ? 1.0
        : _atPeek
        ? _peekValue
        : 0.0;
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
    _startStop = _animTarget;
    _beginGesture(0.5);
    _controller.stop();
  }

  void _detectorUpdate(DragUpdateDetails d) {
    if (_detectorDragging) _dragMove(d.delta.dy);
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

  /// A drag the sheet does not hear itself (a hidden sheet has nothing to
  /// touch): the host relays the finger, `dragEnd` takes the release velocity
  /// (negative is up) and settles like the sheet's own detector.
  void dragStart() {
    _detectorStart(DragStartDetails());
    setState(() {});
  }

  void dragUpdate(double dy) => _detectorUpdate(
    DragUpdateDetails(
      globalPosition: Offset.zero,
      delta: Offset(0, dy),
      primaryDelta: dy,
    ),
  );

  void dragEnd(double velocity) => _detectorEnd(
    DragEndDetails(
      velocity: Velocity(pixelsPerSecond: Offset(0, velocity)),
      primaryVelocity: velocity,
    ),
  );

  void dragCancel() => _detectorCancel();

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
    final safeTop = MediaQuery.paddingOf(context).top;
    // Watched so the Peek's rows follow the queue.
    ref.watch(queueProvider);
    ref.watch(playerStateProvider.select((s) => s.currentIndex));
    final peekValue = _peekValue;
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
              // The queue fades in over the last quarter of the travel above
              // the Peek stop.
              final fadeFrom = peekValue + (1 - peekValue) * _fadeStart;
              final fade = ((progress - fadeFrom) / (1 - fadeFrom)).clamp(
                0.0,
                1.0,
              );
              final isFull = progress >= 0.999;
              final isPeek = (progress - peekValue).abs() < 0.01 && !isFull;
              // Rows join as the sheet rises, as many as fill what shows
              // (the Peek's rows exactly): a slow drag reveals them.
              // Hidden rests with the surface's top at the body's bottom, so
              // the inset strip below would show 1 dp of surface per dp of
              // travel plus the strip. Push it off-screen and let it catch up
              // to the stop, so the surface tracks the finger from the edge.
              final stripShift =
                  (1 - (progress / math.max(0.01, peekValue)).clamp(0.0, 1.0)) *
                  widget.bottomInset;
              final rows = nowPlayingQueueRevealRows(
                context,
                visibleHeight:
                    widget.bodyHeight - (1 - progress) * _range - stripShift,
                min: 1,
              );
              final panelHeight = nowPlayingUpNextPeekHeight(
                context,
                rows,
                compact: true,
              );
              // At rest the peek paints the panel itself (rounded top, bleeding
              // under the inset); the surface only joins once the sheet moves.
              // Where the sheet's top sits on the screen: content clears the
              // status bar exactly as far as the sheet overlaps it.
              final topPad = (safeTop - ((1 - progress) * _range + stripShift))
                  .clamp(0.0, safeTop);
              final surfaceColor = theme.colorScheme.surfaceContainerLow;
              final onLight =
                  ThemeData.estimateBrightnessForColor(surfaceColor) ==
                  Brightness.light;
              final surface = DecoratedBox(
                key: _surfaceKey,
                decoration: BoxDecoration(
                  color: progress > 0 ? surfaceColor : null,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(NavisRadius.xl),
                  ),
                ),
                child: Padding(
                  padding: EdgeInsets.only(top: topPad),
                  child: MediaQuery.removePadding(
                    context: context,
                    removeTop: true,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        if (fade < 1)
                          Positioned(
                            key: const ValueKey<String>(
                              'nowPlayingQueueSheetPeek',
                            ),
                            left: 0,
                            right: 0,
                            top: 0,
                            height: panelHeight,
                            child: IgnorePointer(
                              ignoring: fade > 0.5,
                              child: ExcludeSemantics(
                                excluding: fade > 0.5,
                                child: Opacity(
                                  opacity: 1 - fade,
                                  child: NowPlayingUpNextPeek(
                                    rows: rows,
                                    compactRows: true,
                                    castStatus: true,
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
                            key: const ValueKey<String>(
                              'nowPlayingQueueSheetFull',
                            ),
                            child: FocusScope(
                              node: _fullScope,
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
                                                borderRadius:
                                                    NavisRadius.pillAll,
                                              ),
                                            ),
                                          ),
                                        ),
                                        _nowPlayingRow(context),
                                        Expanded(
                                          child: QueueSheet(
                                            scrollController: _scroll,
                                            sheetDragActive:
                                                _drag.draggingSheet,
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
                  ),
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
                  // The status icons follow the surface where it covers the
                  // screen's top (a sized region: it wins only there).
                  child: AnnotatedRegion<SystemUiOverlayStyle>(
                    sized: true,
                    // The app-wide style with only the status half swapped: the
                    // region under the bottom edge also supplies the
                    // navigation bar's style, so it must stay complete.
                    value: navisSystemBarStyle(theme.brightness).copyWith(
                      statusBarIconBrightness: onLight
                          ? Brightness.dark
                          : Brightness.light,
                      statusBarBrightness: onLight
                          ? Brightness.light
                          : Brightness.dark,
                    ),
                    child: surface,
                  ),
                ),
              );
              // At exactly 0 the panel would sit in the inset strip, so it stays
              // hidden through a drag's or an animation's first frame.
              final hidden = progress == 0;
              // Hidden: nothing paints, hits or announces, and no ticker runs.
              // Wrapped here, not around the sheet: its controller ticks from
              // the State, so a Queue tap still animates it up.
              return Offstage(
                offstage: hidden,
                child: ExcludeFocus(
                  excluding: hidden,
                  child: TickerMode(
                    enabled: !hidden,
                    child: Transform.translate(
                      offset: Offset(0, (1 - progress) * _range + stripShift),
                      child: Semantics(
                        container: true,
                        label: l10n.nowPlayingUpNextTitle,
                        value: isFull
                            ? l10n.nowPlayingUpNextExpanded
                            : l10n.nowPlayingUpNextCollapsed,
                        // Only the actions that work from this stop.
                        customSemanticsActions:
                            <CustomSemanticsAction, VoidCallback>{
                              if (isFull || isPeek)
                                CustomSemanticsAction(
                                  label: l10n.nowPlayingQueueCollapse,
                                ): _goHidden,
                              if (!isFull)
                                CustomSemanticsAction(
                                  label: l10n.nowPlayingQueueExpand,
                                ): _goFull,
                            },
                        child: interactive,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
