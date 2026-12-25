import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Whether a downward drag at [globalPosition] should move a sheet hosting a
/// queue list scrolled by [controller]: the list is at its top (the scroll
/// extent's minimum, which a pinned header sliver does not change), or the
/// pointer is outside the list (header and drag handle), since the queue
/// opens scrolled to the playing song.
///
/// A pointer on a live reorder grip ([queueGripMarker]) never moves the sheet:
/// the reorder takes that gesture, and a sheet that captured it first would
/// swap the list out from under it.
bool queueListAtTopAt(ScrollController controller, Offset globalPosition) {
  if (_onGrip(globalPosition)) return false;
  if (!controller.hasClients) return true;
  final position = controller.position;
  if (position.pixels <= position.minScrollExtent) return true;
  final box = position.context.storageContext.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return true;
  return !(Offset.zero & box.size).contains(box.globalToLocal(globalPosition));
}

/// The `MetaData.metaData` of a live reorder grip (see `queueListAtTopAt`).
const Object queueGripMarker = Object();

bool _onGrip(Offset globalPosition) {
  for (final view in WidgetsBinding.instance.renderViews) {
    final result = HitTestResult();
    view.hitTest(result, position: globalPosition);
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData && target.metaData == queueGripMarker) {
        return true;
      }
    }
  }
  return false;
}

/// Raw-pointer drag tracking for a sheet hosting `QueueSheet`, lifted unchanged
/// from the shell's queue overlay so the Now Playing queue sheet can share it.
///
/// It uses a [Listener] (not a `GestureDetector`) so it fires alongside the
/// list's scroll recognizer without competing in the gesture arena. The host
/// owns the sheet position, dismiss and settle; the tracker only decides
/// whether the pointer is moving the sheet and reports it:
///
/// * [onDragDelta] gets each downward step (negative = upward) once the
///   sheet has been captured;
/// * [onDragEnd] gets the release velocity (px/s, positive = down), only if
///   the sheet was captured and is not already dismissing;
/// * [onDragCancel] gets whether the sheet was captured when the pointer was
///   cancelled;
/// * [onPull] gets a mouse-wheel pull step (px, positive = down), with the
///   running total in [pullDistance];
/// * [onSettle] asks the host to animate back open (a reorder started, or a
///   wheel pull went quiet).
class QueueSheetDragTracker {
  new({
    required this.isListAtTop,
    required this.isDismissing,
    required this.onDragDelta,
    required this.onDragEnd,
    required this.onDragCancel,
    required this.onPull,
    required this.onSettle,
    required this.onChanged,
    this.onDragStart,
  });

  /// Release velocity (px/s) above which a drag flings the sheet.
  static const double flingVelocityThreshold = 300;

  /// Upward release velocity (px/s) at which a fling carries the Up Next sheet
  /// straight to full instead of stopping at the half stop.
  static const double strongFlingVelocityThreshold = 1200;

  /// Minimum spring speed (sheet heights per second) for settling open or
  /// closed.
  static const double minSettleVelocity = 2.5;

  /// Accumulated wheel pull (px) that dismisses the sheet.
  static const double pullDismissDistance = 96;

  /// Quiet time after the last wheel step before the sheet settles back.
  static const Duration pullSettleDelay = Duration(milliseconds: 150);

  /// Whether a downward drag at a global position should move the sheet: the
  /// list is at its top, or the pointer is outside the list (header and drag
  /// handle).
  final bool Function(Offset globalPosition) isListAtTop;
  final bool Function() isDismissing;
  final ValueChanged<double> onDragDelta;
  final ValueChanged<double> onDragEnd;
  final ValueChanged<bool> onDragCancel;
  final ValueChanged<double> onPull;
  final VoidCallback onSettle;

  /// [draggingSheet], the reorder flag or the swipe flag changed: rebuild.
  final VoidCallback onChanged;
  final VoidCallback? onDragStart;

  VelocityTracker? _velocityTracker;
  int? _activePointer;
  Offset _pointerDownPosition = Offset.zero;
  bool _draggingSheet = false;
  bool _reorderActive = false;

  /// Every finger on the sheet; a reorder's lock outlives all but the last.
  final Set<int> _pointersDown = <int>{};
  bool _itemSwiping = false;
  double _pullDistance = 0;
  Timer? _pullSettleTimer;
  bool _disposed = false;

  // Cumulative displacement tracking — distinguishes horizontal swipes
  // (e.g. Dismissible swipe-to-delete) from vertical sheet drags.
  double _cumulativeDx = 0;
  double _cumulativeDy = 0;

  /// The sheet has captured the current pointer.
  bool get draggingSheet => _draggingSheet;
  double get pullDistance => _pullDistance;

  void dispose() {
    _disposed = true;
    _pullSettleTimer?.cancel();
  }

  /// A layout switch (rotation or pane resize) rebuilds the queue list, so a
  /// reorder or swipe in flight never reports its end. Clears the gesture
  /// flags (without notifying) and returns whether the sheet was captured.
  bool resetForLayoutSwitch() {
    _reorderActive = false;
    _itemSwiping = false;
    _activePointer = null;
    final wasDragging = _draggingSheet;
    _draggingSheet = false;
    return wasDragging;
  }

  void _setDraggingSheet(bool value) {
    if (_draggingSheet == value || _disposed) {
      _draggingSheet = value;
      return;
    }
    _draggingSheet = value;
    onChanged();
  }

  /// `QueueSheet.onReorderDragChanged`.
  // ignore: avoid_positional_boolean_parameters
  void setReorderActive(bool value) {
    if (_reorderActive == value) return;
    if (_disposed) {
      _reorderActive = value;
      return;
    }
    _reorderActive = value;
    onChanged();

    // Lock sheet-dismiss gestures while list reordering is active.
    if (value) {
      _activePointer = null;
      _velocityTracker = null;
      resetPull(animateBack: true);
      _setDraggingSheet(false);
    }
  }

  /// `QueueSheet.onItemSwipeActiveChanged` (called from build, so it defers).
  // ignore: avoid_positional_boolean_parameters
  void setItemSwiping(bool value) {
    if (_itemSwiping == value) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed) {
          _itemSwiping = value;
          return;
        }
        setItemSwiping(value);
      });
      return;
    }
    // If an item swipe starts while the sheet was tracking a drag, reset it.
    final wasDragging = _draggingSheet;
    if (value) {
      _activePointer = null;
      _velocityTracker = null;
      _setDraggingSheet(false);
    }
    if (_disposed) {
      _itemSwiping = value;
      return;
    }
    _itemSwiping = value;
    onChanged();
    // The sheet was captured a few px off its stop: let the host settle it.
    if (value && wasDragging) onSettle();
  }

  void resetPull({bool animateBack = false}) {
    _pullSettleTimer?.cancel();
    _pullDistance = 0;
    if (animateBack && !isDismissing()) onSettle();
  }

  /// The [Listener] for the sheet surface.
  Widget listener({required Widget child}) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onPointerDown,
    onPointerMove: _onPointerMove,
    onPointerUp: _onPointerUp,
    onPointerCancel: _onPointerCancel,
    onPointerSignal: _onPointerSignal,
    child: child,
  );

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent ||
        isDismissing() ||
        _reorderActive ||
        _draggingSheet) {
      return;
    }
    final dy = event.scrollDelta.dy;
    if (dy >= -1) {
      if (_pullDistance > 0) {
        resetPull(animateBack: true);
      }
      return;
    }

    if (!isListAtTop(event.position)) {
      return;
    }

    _pullDistance += -dy;
    onPull(-dy);
    if (isDismissing()) return;

    _pullSettleTimer?.cancel();
    _pullSettleTimer = Timer(pullSettleDelay, () {
      if (_disposed || isDismissing() || _reorderActive || _draggingSheet) {
        return;
      }
      resetPull(animateBack: true);
    });
  }

  void _onPointerDown(PointerDownEvent event) {
    _pointersDown.add(event.pointer);
    if (isDismissing() || _reorderActive) return;
    _activePointer = event.pointer;
    _pointerDownPosition = event.position;
    _velocityTracker = VelocityTracker.withKind(event.kind);
    _velocityTracker!.addPosition(event.timeStamp, event.position);
    resetPull();
    _setDraggingSheet(false);
    // A finger that lands on a grip stays with the list for the whole gesture:
    // a flick there scrolls the grip away from the down position, so a later
    // hit test would no longer see it.
    if (_onGrip(event.position)) _activePointer = null;
    _cumulativeDx = 0.0;
    _cumulativeDy = 0.0;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (isDismissing() || _reorderActive || event.pointer != _activePointer) {
      return;
    }
    if (_itemSwiping) return; // item swipe has claimed this gesture
    _velocityTracker?.addPosition(event.timeStamp, event.position);

    final dx = event.delta.dx;
    final dy = event.delta.dy;

    _cumulativeDx += dx.abs();
    _cumulativeDy += dy.abs();

    if (!_draggingSheet) {
      // Capture the sheet only when the list is already at the top and the
      // gesture is clearly vertical. Once captured, keep control until
      // pointer-up so the user can reverse direction mid-swipe.
      if (_cumulativeDx > _cumulativeDy * 1.5 && _cumulativeDx > 10) {
        // Horizontal movement dominates — let the child handle it.
        return;
      }
      if (dy <= 0) {
        return;
      }
      if (!isListAtTop(_pointerDownPosition)) return;
      _setDraggingSheet(true);
      onDragStart?.call();
    }

    onDragDelta(dy);
  }

  /// A cancelled pointer ends a reorder without `onReorderEnd`, which would
  /// leave the sheet locked. Any finger may hold the reorder, so the lock goes
  /// only with the last one.
  void _endReorder() {
    if (_pointersDown.isEmpty) setReorderActive(false);
  }

  void _onPointerUp(PointerUpEvent event) {
    _pointersDown.remove(event.pointer);
    if (_reorderActive) return _endReorder();
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    resetPull();
    final wasDragging = _draggingSheet;
    _setDraggingSheet(false);
    if (isDismissing() || !wasDragging) return;

    onDragEnd(_velocityTracker?.getVelocity().pixelsPerSecond.dy ?? 0.0);
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _pointersDown.remove(event.pointer);
    if (_reorderActive) return _endReorder();
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    resetPull();
    final wasDragging = _draggingSheet;
    _setDraggingSheet(false);
    if (isDismissing()) return;
    onDragCancel(wasDragging);
  }
}
