import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/theme/motion_policy.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';

/// How the Now Playing sheet takes a drag that starts on the expanded player.
enum InnerDragClaim {
  /// The sheet does not want this drag: the player's own rules apply.
  none,

  /// The sheet rests and the finger is on its controls: it takes the drag
  /// once the finger has travelled up [ExpandablePlayerSheet.claimSlop].
  upward,

  /// The sheet is above its rest (a half stop, or settling): every drag is its.
  any,
}

/// The relay between the expanded player's one vertical drag and the Now
/// Playing sheet it hosts. The shell owns one instance and gives it to both;
/// the sheet attaches its handlers while mounted and clears them on dispose.
/// A claimed gesture belongs to the sheet from its start to its end: the
/// player never moves in it.
class PlayerSheetInnerDrag {
  /// Whether (and how) the sheet takes a drag whose finger landed at the
  /// global point.
  InnerDragClaim Function(Offset globalStart)? probe;

  /// The sheet takes the gesture.
  VoidCallback? begin;

  /// A finger delta (negative is up), the claim's accumulated travel first.
  ValueChanged<double>? update;

  /// The release; the velocity is negative upward.
  ValueChanged<double>? end;

  /// The gesture is gone without a release.
  VoidCallback? cancel;

  /// Clears every handler (the sheet detaching).
  void detach() {
    probe = begin = cancel = null;
    update = end = null;
  }
}

/// A Symfonium-style bottom-sheet player transition.
///
/// The [fullPlayer] is always pre-built at full sheet size and stays hidden
/// while collapsed. Dragging the [miniPlayer] up moves the panel from the mini
/// player's top edge to the top of the sheet, one pixel per pixel of finger
/// travel. The panel is an opaque, repaint-isolated layer that only changes
/// position (no page layout, no opacity layer). It is painted above the page,
/// so from its first pixel of travel it covers whatever sits below its top
/// edge, such as a bottom navigation bar.
///
/// The ends are soft: over the first [edgeFade] of the travel the mini player
/// rides on top of the panel's top edge and fades out, and when collapsing it
/// fades back in on the edge as the panel lands, so nothing pops in one frame.
///
/// [onExpand] and [onCollapse] report a user gesture at drag release, while
/// the settle animation is still running, so a back press during the settle
/// already sees the player as open or closed.
class ExpandablePlayerSheet extends StatefulWidget {
  const new({
    required this.miniPlayer,
    required this.fullPlayer,
    required this.isExpanded,
    required this.onExpand,
    required this.onCollapse,
    this.onProgressChanged,
    this.onSwipeUp,
    this.onDragStart,
    this.innerDrag,
    this.dragEnabled = true,
    this.bottomInset = 0,
    this.bottomInsetGiven,
    this.collapsedInsets = EdgeInsets.zero,
    this.collapsedRadius = 0,
    this.collapsedBelow = 0,
    this.collapsedCard,
    super.key,
  });

  final Widget miniPlayer;
  final Widget fullPlayer;
  final bool isExpanded;
  final VoidCallback onExpand;
  final VoidCallback onCollapse;
  final ValueChanged<double>? onProgressChanged;

  /// Called when the user swipes up while the player is fully expanded.
  final VoidCallback? onSwipeUp;

  /// Called when the user starts dragging the sheet, before it moves.
  final VoidCallback? onDragStart;

  /// Lets the Now Playing sheet inside [fullPlayer] take an upward drag that
  /// starts on the expanded player; null (or nothing attached) keeps the
  /// player's own drag only.
  final PlayerSheetInnerDrag? innerDrag;
  final bool dragEnabled;

  /// Space kept free below the mini player, such as a bottom navigation bar
  /// the sheet is allowed to cover when expanded.
  final double bottomInset;

  /// 0..1: the share of [bottomInset] the collapsed player gives up (Hide on
  /// Scroll drops it to the gesture floor where the bar was). Only repositions
  /// the player: the sheet's own size and the page never change.
  final Animation<double>? bottomInsetGiven;

  /// Where the collapsed card floats: the panel is painted through a window
  /// of these insets and [collapsedRadius] corners, so it grows out of the
  /// collapsed object and closes back into it. All ease to nothing over
  /// [edgeFade], and the panel is not clipped at all once Now Playing is open.
  /// The bottom inset is the gap under the card inside [miniPlayer] (ignored
  /// with [collapsedBelow]). The window only clips paint: the panel's
  /// layout is unchanged and its whole box still takes hits. With zero insets the window stays the whole sheet.
  final EdgeInsets collapsedInsets;
  final double collapsedRadius;

  /// Height of the collapsed object's part under the mini player, inside
  /// [bottomInset] (the merged nav row); 0 when the mini player is the whole
  /// object. The window then ends on that part's bottom edge.
  final double collapsedBelow;

  /// The collapsed object's surface where the page paints it under the sheet:
  /// drawn over the panel in its window and faded with the mini player, so the
  /// object is already whole when the panel goes. No hits or semantics.
  final Widget? collapsedCard;

  /// Share of the travel over which the mini player rides the panel edge and
  /// fades. The shell eases the bottom navigation bar over the same range.
  static const double edgeFade = 0.15;

  /// Accumulated travel (dp) that decides who owns a drag that starts on the
  /// expanded player: up this far is the Now Playing sheet's, down this far
  /// is the player's.
  static const double claimSlop = 8;

  /// The sheet's own progress (0 collapsed, 1 expanded) for widgets inside
  /// [fullPlayer]; null outside a sheet and under [miniPlayer].
  static Animation<double>? progressOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_SheetProgressScope>()
      ?.progress;

  /// Velocity threshold (px / s) for a fling gesture.
  static const double _flingThreshold = 300;

  @override
  State<ExpandablePlayerSheet> createState() => _ExpandablePlayerSheetState();
}

class _ExpandablePlayerSheetState extends State<ExpandablePlayerSheet>
    with SingleTickerProviderStateMixin {
  static const double _bottomQueueSwipeGuardHeight = 120;

  late AnimationController _controller;
  final _geometry = _SheetGeometry();
  bool _dragStartedInQueueGuardZone = false;

  // The gesture in flight, for the Now Playing sheet's relay: the relay's own
  // answer for where it started, the travel so far while undecided, and
  // whether the sheet took it ([_claimed]; the player then never moves).
  InnerDragClaim _innerMode = InnerDragClaim.none;
  double _innerTravel = 0;
  bool _claimed = false;

  /// Last state reported through [ExpandablePlayerSheet.onExpand] or
  /// [ExpandablePlayerSheet.onCollapse], or received as `isExpanded`. The
  /// widget's own `isExpanded` lags a frame behind a report, so completion of
  /// an instant (reduced-motion) settle would otherwise report it twice.
  late bool _reportedExpanded = widget.isExpanded;

  @override
  void initState() {
    super.initState();
    // Durations come from didChangeDependencies (MotionPolicy).
    _controller = AnimationController(vsync: this);

    _controller.addStatusListener(_onAnimationStatusChanged);
    // Set the start value before listening: reporting it here would run
    // onProgressChanged during the parent's build, and a listener elsewhere in
    // the tree would throw markNeedsBuild during build. The post-frame
    // callback below reports it.
    if (widget.isExpanded) {
      _controller.value = 1;
    }
    _controller.addListener(_notifyProgressChanged);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _notifyProgressChanged();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final motion = MotionPolicy.of(context);
    _controller
      ..duration = motion.surfaceOpen
      ..reverseDuration = motion.surfaceClose;
  }

  void _onAnimationStatusChanged(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.completed) {
      _report(expanded: true);
    } else if (status == AnimationStatus.dismissed) {
      _report(expanded: false);
    }
  }

  void _report({required bool expanded}) {
    if (_reportedExpanded == expanded) return;
    _reportedExpanded = expanded;
    if (expanded) {
      widget.onExpand();
    } else {
      widget.onCollapse();
    }
  }

  @override
  void didUpdateWidget(ExpandablePlayerSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The recognizer is gone with its callbacks: a claimed gesture never gets
    // its end, so the sheet is told it is over.
    if (!widget.dragEnabled && oldWidget.dragEnabled) _cancelClaim();
    if (widget.isExpanded != oldWidget.isExpanded) {
      _reportedExpanded = widget.isExpanded;
      // A release already started this settle (and reported it, which is what
      // flipped `isExpanded`); restarting would cut a fast fling short.
      final status = widget.isExpanded
          ? AnimationStatus.forward
          : AnimationStatus.reverse;
      if (_controller.isAnimating && _controller.status == status) return;
      _animateTapped(widget.isExpanded);
    }
  }

  @override
  void dispose() {
    _cancelClaim();
    _controller.removeListener(_notifyProgressChanged);
    _controller.removeStatusListener(_onAnimationStatusChanged);
    _controller.dispose();
    super.dispose();
  }

  void _notifyProgressChanged() {
    widget.onProgressChanged?.call(_controller.value);
  }

  // -- Derived animations ---------------------------------------------------

  /// 0 = collapsed (mini player visible), 1 = expanded (full player visible).
  double get _progress => _controller.value;

  /// Mini player fades out over the first [ExpandablePlayerSheet.edgeFade] of
  /// the travel, riding the panel edge (see [_SheetLayout]).
  double get _miniOpacity =>
      1 - (_progress / ExpandablePlayerSheet.edgeFade).clamp(0.0, 1.0);

  // -- Gesture handling -----------------------------------------------------

  void _handleDragStart(DragStartDetails details) {
    _dragStartedInQueueGuardZone = _didDragStartInQueueGuardZone(details);
    _claimed = false;
    _innerTravel = 0;
    // Only a gesture that starts on the open player outside the system edge
    // can belong to the sheet; one that starts on the mini player (and expands
    // it) never does.
    final relay = widget.innerDrag;
    _innerMode =
        relay?.probe != null &&
            _controller.value >= 1 &&
            !_didDragStartInSystemStrip(details)
        ? relay!.probe!(details.globalPosition)
        : InnerDragClaim.none;
    if (_innerMode == InnerDragClaim.any) _claim();
    widget.onDragStart?.call();
  }

  void _claim() {
    _claimed = true;
    _innerMode = InnerDragClaim.none;
    widget.innerDrag?.begin?.call();
    if (_innerTravel != 0) widget.innerDrag?.update?.call(_innerTravel);
  }

  void _cancelClaim() {
    if (!_claimed) return;
    _claimed = false;
    widget.innerDrag?.cancel?.call();
  }

  /// The OS edge: gesture navigation's home swipe lives here.
  bool _didDragStartInSystemStrip(DragStartDetails details) {
    final view = View.of(context);
    // Both insets describe the same edge, so the strip is their max, not sum.
    final strip = math.max(
      view.viewPadding.bottom / view.devicePixelRatio,
      MediaQuery.systemGestureInsetsOf(context).bottom,
    );
    return details.globalPosition.dy >=
        MediaQuery.sizeOf(context).height - strip;
  }

  bool _didDragStartInQueueGuardZone(DragStartDetails details) {
    // The shell removes the bottom padding (and view padding) from this
    // subtree, so the system inset is read from the view itself, as Now
    // Playing does for its own bottom padding.
    final view = View.of(context);
    // Both insets describe the same edge: the larger, never the sum (as the
    // system strip above).
    final guardHeight =
        _bottomQueueSwipeGuardHeight +
        math.max(
          view.viewPadding.bottom / view.devicePixelRatio,
          MediaQuery.systemGestureInsetsOf(context).bottom,
        );
    return details.globalPosition.dy >=
        MediaQuery.sizeOf(context).height - guardHeight;
  }

  /// Distance the panel travels between collapsed and expanded; a finger delta
  /// of this many pixels moves the sheet from one edge to the other.
  // ponytail: the 1 px floor only guards a divide-by-zero; `collapsedTop` is
  // always the mini player's top (tens of px) on real layouts, so it is
  // unreachable today. Revisit if the sheet can ever be shorter than its mini
  // player.
  double get _travel => math.max(_geometry.collapsedTop, 1);

  void _handleDragUpdate(DragUpdateDetails details) {
    final delta = details.primaryDelta ?? 0;
    if (_claimed) {
      widget.innerDrag?.update?.call(delta);
      return;
    }
    if (_innerMode == InnerDragClaim.upward) {
      // Undecided: up this far is the sheet's, down this far the player's.
      // Until then the player follows only the downward part of the travel.
      _innerTravel += delta;
      if (_innerTravel <= -ExpandablePlayerSheet.claimSlop) {
        _controller.value = 1;
        _claim();
        return;
      }
      _controller.value = (1 - math.max(_innerTravel, 0) / _travel).clamp(
        0.0,
        1.0,
      );
      if (_innerTravel >= ExpandablePlayerSheet.claimSlop) {
        _innerMode = InnerDragClaim.none;
      }
      return;
    }
    _controller.value = (_controller.value - delta / _travel).clamp(0.0, 1.0);
  }

  void _handleDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    _innerMode = InnerDragClaim.none;
    if (_claimed) {
      // The sheet settles and plays its own haptic; the player never moved.
      _claimed = false;
      _dragStartedInQueueGuardZone = false;
      widget.innerDrag?.end?.call(velocity);
      return;
    }
    final absVelocity = velocity.abs();
    final opensQueue =
        absVelocity > ExpandablePlayerSheet._flingThreshold &&
        velocity < 0 &&
        _controller.value >= 0.97 &&
        widget.onSwipeUp != null &&
        !_dragStartedInQueueGuardZone;
    // A release between the edges settles the sheet, which feels like the end
    // of a gesture; one that never left an edge has nothing to settle. A
    // swipe that opens the queue plays that action's haptic instead.
    if (_controller.value > 0 && _controller.value < 1 && !opensQueue) {
      NavisHaptics.dragEnd(HapticCategory.playerGestures);
    }

    if (absVelocity > ExpandablePlayerSheet._flingThreshold) {
      if (velocity < 0) {
        // Swipe up — expand
        if (_controller.value >= 0.97 && widget.onSwipeUp != null) {
          if (!_dragStartedInQueueGuardZone) {
            widget.onSwipeUp!();
          }
        } else {
          _settleTo(1, velocity: (absVelocity / _travel).clamp(1.0, 6.0));
          _report(expanded: true);
        }
      } else {
        // Swipe down — collapse
        _settleTo(0, velocity: (absVelocity / _travel).clamp(1.0, 6.0));
        _report(expanded: false);
      }
    } else {
      // Low velocity — snap to nearest edge.
      _snapToEdge();
    }

    _dragStartedInQueueGuardZone = false;
  }

  void _handleDragCancel() {
    // Gesture was cancelled (e.g. the system gesture recognizer claimed the
    // pointer, or a competing recognizer won the arena during a slow drag).
    // Snap to the nearest edge so the sheet never stays stuck.
    _dragStartedInQueueGuardZone = false;
    _innerMode = InnerDragClaim.none;
    if (_claimed) {
      _cancelClaim();
      return;
    }
    _snapToEdge();
  }

  /// Snap the sheet to the nearest edge (expanded or collapsed).
  void _snapToEdge() {
    if (_controller.value > 0.4) {
      _settleTo(1, velocity: 2.5);
      _report(expanded: true);
    } else {
      _settleTo(0, velocity: 2.5);
      _report(expanded: false);
    }
  }

  /// Tap, Back or provider change: a timed settle on the standard curve, not
  /// the drag release's spring. No explicit duration: the controller scales
  /// [AnimationController.duration] / `reverseDuration` by the remaining
  /// distance. Closing uses `animateBack` so it ends `dismissed`; `animateTo(0)`
  /// would end `completed` and report an expand.
  void _animateTapped(bool expand) {
    if (MotionPolicy.of(context).reduceMotion) {
      _settleTo(expand ? 1 : 0, velocity: 2.5);
    } else if (expand) {
      _controller.animateTo(1, curve: Easing.standard);
    } else {
      _controller.animateBack(0, curve: Easing.standard);
    }
  }

  void _settleTo(double target, {required double velocity}) {
    if (MotionPolicy.of(context).reduceMotion) {
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _controller.value = target;
          }
        });
      } else {
        _controller.value = target;
      }
      return;
    }
    _controller.fling(velocity: target == 1 ? velocity : -velocity);
  }

  // -- Build ----------------------------------------------------------------

  /// Detector for one of the two drag surfaces (panel or mini player).
  Widget _dragSurface({
    required HitTestBehavior behavior,
    required Widget child,
  }) {
    final enabled = widget.dragEnabled;
    return GestureDetector(
      behavior: behavior,
      // Start tracking where the finger lands, so the first update carries the
      // touch slop and the panel edge stays under the finger.
      dragStartBehavior: DragStartBehavior.down,
      onVerticalDragStart: enabled ? _handleDragStart : null,
      onVerticalDragUpdate: enabled ? _handleDragUpdate : null,
      onVerticalDragEnd: enabled ? _handleDragEnd : null,
      onVerticalDragCancel: enabled ? _handleDragCancel : null,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomMultiChildLayout(
        delegate: _SheetLayout(
          progress: _controller,
          bottomInset: widget.bottomInset,
          bottomInsetGiven: widget.bottomInsetGiven,
          geometry: _geometry,
          insets: widget.collapsedInsets,
          below: widget.collapsedBelow,
        ),
        children: <Widget>[
          // ── Full player (rises from the mini player's top edge) ───────
          // Covers the page below its top edge and takes its hits. It stays mounted
          // (so opening it is instant) but hidden while collapsed, and a
          // disabled TickerMode stops its animations and pauses its provider
          // listeners, such as the 5-10 Hz position stream.
          LayoutId(
            id: _SheetSlot.panel,
            child: AnimatedBuilder(
              animation: _controller,
              child: RepaintBoundary(
                child: _SheetProgressScope(
                  progress: _controller,
                  child: widget.fullPlayer,
                ),
              ),
              builder: (context, panel) {
                final progress = _controller.value;
                final open = (progress / ExpandablePlayerSheet.edgeFade).clamp(
                  0.0,
                  1.0,
                );
                final radius = widget.collapsedRadius * (1 - open);
                final clipped =
                    open < 1 &&
                    (widget.collapsedInsets != EdgeInsets.zero || radius > 0);
                // One stable clip, never inserted or removed: that would
                // remount the pre-built Now Playing screen.
                return Offstage(
                  offstage: progress == 0,
                  child: TickerMode(
                    enabled: progress > 0,
                    // Collapsed, keep keyboard focus out of the pre-built (hidden)
                    // player; Offstage alone leaves it focusable.
                    child: ExcludeFocus(
                      excluding: progress == 0,
                      // Outside the clip: the panel's whole box keeps taking
                      // taps and drags, over the bar it has not left yet.
                      child: _dragSurface(
                        behavior: HitTestBehavior.opaque,
                        child: ClipRRect(
                          clipper: _PanelWindow(
                            _geometry,
                            radius,
                            Listenable.merge(<Listenable?>[
                              _controller,
                              widget.bottomInsetGiven,
                            ]),
                          ),
                          clipBehavior: clipped ? Clip.antiAlias : Clip.none,
                          child: panel,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (widget.collapsedCard case final card?)
            LayoutId(
              id: _SheetSlot.card,
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: AnimatedBuilder(
                    animation: _controller,
                    child: card,
                    builder: (context, card) => _progress == 0
                        ? const SizedBox.shrink()
                        : Opacity(opacity: _miniOpacity, child: card),
                  ),
                ),
              ),
            ),
          // ── Mini player (rides the panel edge, fades out) ─────────────
          // Painted above the panel, positioned on its top edge by
          // [_SheetLayout]. Only reachable while it is visible, so it cannot
          // intercept scrolls on content pages above, and the panel takes the
          // touches once it has faded.
          LayoutId(
            id: _SheetSlot.mini,
            child: AnimatedBuilder(
              animation: _controller,
              child: RepaintBoundary(child: widget.miniPlayer),
              builder: (context, mini) => IgnorePointer(
                ignoring: _progress >= ExpandablePlayerSheet.edgeFade,
                child: _dragSurface(
                  behavior: HitTestBehavior.translucent,
                  child: Opacity(opacity: _miniOpacity, child: mini),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum _SheetSlot { panel, card, mini }

class _SheetProgressScope extends InheritedWidget {
  const new({required this.progress, required super.child});

  final Animation<double> progress;

  @override
  bool updateShouldNotify(_SheetProgressScope oldWidget) =>
      !identical(progress, oldWidget.progress);
}

/// The panel's visible window while it grows out of the collapsed card.
class _PanelWindow extends CustomClipper<RRect> {
  const new(this.geometry, this.radius, Listenable moves)
    : super(reclip: moves);

  final _SheetGeometry geometry;
  final double radius;

  @override
  RRect getClip(Size size) =>
      RRect.fromRectAndRadius(geometry.window, Radius.circular(radius));

  // The window lives in [geometry], which layout changes in place.
  @override
  bool shouldReclip(_PanelWindow oldClipper) => true;
}

/// Where the sheet's collapsed edge is, measured by [_SheetLayout] so the drag
/// maths follows the real mini player height instead of a constant.
class _SheetGeometry {
  /// Distance from the sheet's top to the mini player's top.
  double collapsedTop = 0;

  /// The panel's visible window, in the panel's own coordinates.
  Rect window = Rect.zero;
}

/// Places the mini player above [bottomInset] and slides the full player from
/// the mini player's top edge to the sheet's top, with the mini player riding
/// on the panel's top edge. Relayouts on every
/// animation tick, but only repositions the panel (and sizes the collapsed
/// card to the panel's window): the panel's constraints never change, so
/// nothing inside it or the page behind the sheet is laid out again.
class _SheetLayout extends MultiChildLayoutDelegate {
  new({
    required this.progress,
    required this.bottomInset,
    required this.bottomInsetGiven,
    required this.geometry,
    required this.insets,
    required this.below,
  }) : super(
         relayout: bottomInsetGiven == null
             ? progress
             : Listenable.merge(<Listenable>[progress, bottomInsetGiven]),
       );

  final Animation<double> progress;
  final double bottomInset;
  final Animation<double>? bottomInsetGiven;
  final _SheetGeometry geometry;
  final EdgeInsets insets;
  final double below;

  @override
  void performLayout(Size size) {
    final mini = layoutChild(
      _SheetSlot.mini,
      BoxConstraints(
        minWidth: size.width,
        maxWidth: size.width,
        maxHeight: size.height,
      ),
    );
    final miniTop = math.max<double>(
      0,
      size.height -
          bottomInset * (1 - (bottomInsetGiven?.value ?? 0)) -
          mini.height,
    );

    layoutChild(_SheetSlot.panel, BoxConstraints.tight(size));
    geometry.collapsedTop = miniTop;
    final edge = Offset(0, miniTop * (1 - progress.value));
    positionChild(_SheetSlot.panel, edge);
    geometry.window = _window(size, miniTop, mini.height, edge.dy);
    if (hasChild(_SheetSlot.card)) {
      layoutChild(_SheetSlot.card, BoxConstraints.tight(geometry.window.size));
      positionChild(_SheetSlot.card, edge + geometry.window.topLeft);
    }
    positionChild(_SheetSlot.mini, edge);
  }

  /// The whole sheet once [ExpandablePlayerSheet.edgeFade] of the travel is
  /// done, closing to the collapsed object (which ends `gap` above the sheet's
  /// bottom) as the panel lands.
  Rect _window(Size size, double miniTop, double miniHeight, double panelTop) {
    if (insets == EdgeInsets.zero) return Offset.zero & size;
    final closed =
        1 - (progress.value / ExpandablePlayerSheet.edgeFade).clamp(0.0, 1.0);
    final gap = below > 0
        ? bottomInset - below
        : size.height - miniTop - miniHeight + insets.bottom;
    return Rect.fromLTRB(
      insets.left * closed,
      insets.top * closed,
      size.width - insets.right * closed,
      math.max(insets.top * closed, size.height - gap * closed - panelTop),
    );
  }

  @override
  bool shouldRelayout(_SheetLayout oldDelegate) =>
      oldDelegate.insets != insets ||
      oldDelegate.below != below ||
      oldDelegate.progress != progress ||
      oldDelegate.bottomInset != bottomInset ||
      oldDelegate.bottomInsetGiven != bottomInsetGiven;
}
