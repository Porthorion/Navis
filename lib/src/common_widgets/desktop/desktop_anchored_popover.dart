import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/motion_policy.dart';

/// Shows a card anchored to the widget that owns [anchorContext].
///
/// The card opens above the anchor when there is room (player controls sit at
/// the bottom of the window) and below it otherwise, always clamped inside the
/// root overlay. A small tail points at the anchor and the card grows out of
/// it. Clicking outside, including on the anchor itself, or pressing Escape
/// dismisses it; the barrier swallows that click so an anchor button behaves
/// like a toggle.
///
/// [centred] puts the card in the middle of the whole window, both ways, and
/// drops the tail; the anchor then places nothing. [fill] replaces the card colour; with an OLED palette the card has no
/// shadow and keeps its hairline. [returnFocusToAnchor] hands keyboard focus
/// to the anchor's control when the popover is closed with the keyboard, which
/// a popover opened with the mouse otherwise leaves on the route scope. Closed
/// by pointer it takes none, so Space stays play/pause. It is opt-in because a
/// focused control changes how the shell treats the next Escape.
Future<T?> showDesktopAnchoredPopover<T>({
  required BuildContext anchorContext,
  required WidgetBuilder builder,
  double width = 400,
  double maxHeight = 640,
  bool centred = false,
  Color? fill,
  bool returnFocusToAnchor = false,
}) {
  final navigator = Navigator.of(anchorContext, rootNavigator: true);
  final overlayBox = navigator.overlay?.context.findRenderObject();
  final anchorBox = anchorContext.findRenderObject();
  var anchorRect = Rect.zero;
  var overlaySize = Size.zero;
  if (overlayBox is RenderBox &&
      anchorBox is RenderBox &&
      anchorBox.attached &&
      anchorBox.hasSize) {
    final topLeft = anchorBox.localToGlobal(Offset.zero, ancestor: overlayBox);
    anchorRect = topLeft & anchorBox.size;
    overlaySize = overlayBox.size;
  }
  // Player controls live at the bottom of the window, so most popovers open
  // upwards; the entrance rises towards the card from the anchor side.
  final opensUpward =
      overlaySize.height == 0 || anchorRect.center.dy > overlaySize.height / 2;
  final growFrom = overlaySize.isEmpty
      ? Alignment.center
      : Alignment(
          (anchorRect.center.dx / overlaySize.width) * 2 - 1,
          (anchorRect.center.dy / overlaySize.height) * 2 - 1,
        );
  final motion = MotionPolicy.of(anchorContext);
  // Written by the layout once it knows which side the card landed on.
  final tailPointsDown = ValueNotifier<bool>(opensUpward);
  final result = showGeneralDialog<T>(
    context: anchorContext,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(anchorContext)
        .modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: motion.reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 200),
    pageBuilder: (context, _, _) {
      final media = MediaQuery.of(context);
      final colors = Theme.of(context).colorScheme;
      final radius = NavisShapeData.of(context).xl;
      final border = colors.outlineVariant.withValues(alpha: 0.4);
      final surface = fill ?? colors.surfaceContainerHigh;
      return _DismissOnResize(
        anchorContext: anchorContext,
        child: CustomMultiChildLayout(
          delegate: _AnchoredPopoverLayout(
            anchor: anchorRect,
            width: width,
            maxHeight: maxHeight,
            cornerRadius: radius,
            centred: centred,
            tailPointsDown: tailPointsDown,
            // The keyboard already covers the bottom gesture bar.
            insets: EdgeInsets.fromLTRB(
              media.padding.left,
              media.padding.top,
              media.padding.right,
              math.max(media.padding.bottom, media.viewInsets.bottom),
            ),
          ),
          children: [
            LayoutId(
              id: _PopoverSlot.card,
              child: Material(
                key: const ValueKey<String>('desktopAnchoredPopover'),
                color: surface,
                elevation: 12,
                // Flat and OLED drop the hand-set black shadow.
                shadowColor:
                    NavisColorStyleData.of(context).flatSurfaces ||
                        NavisColorStyleData.of(context).oled
                    ? Colors.transparent
                    : Colors.black.withValues(alpha: 0.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(radius),
                  side: BorderSide(color: border),
                ),
                clipBehavior: Clip.antiAlias,
                child: AnimatedSize(
                  duration: motion.surface,
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  // The layout keeps the card inside the insets, so the body
                  // must not apply them again (a SafeArea in a shared sheet).
                  child: MediaQuery.removePadding(
                    context: context,
                    removeLeft: true,
                    removeTop: true,
                    removeRight: true,
                    removeBottom: true,
                    child: Builder(builder: builder),
                  ),
                ),
              ),
            ),
            LayoutId(
              id: _PopoverSlot.tail,
              child: CustomPaint(
                size: _tailSize,
                painter: _TailPainter(
                  fill: surface,
                  edge: border,
                  pointsDown: tailPointsDown,
                ),
              ),
            ),
          ],
        ),
      );
    },
    transitionBuilder: (context, animation, _, child) {
      if (motion.reduceMotion) return child;
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: AnimatedBuilder(
          animation: curved,
          builder: (context, child) => Transform.translate(
            offset: Offset(0, (1 - curved.value) * (opensUpward ? 6 : -6)),
            child: child,
          ),
          child: ScaleTransition(
            alignment: growFrom,
            scale: Tween<double>(begin: 0.92, end: 1).animate(curved),
            child: child,
          ),
        ),
      );
    },
  );
  // ponytail: tailPointsDown is left to the GC, not disposed: the exit
  // animation can still relayout (and write it) after the route completes.
  if (!returnFocusToAnchor) return result;
  // The last input before the close tells how it was closed.
  var byKeyboard = false;
  bool onKey(KeyEvent event) {
    if (event is KeyDownEvent) byKeyboard = true;
    return false;
  }

  void onPointer(PointerEvent event) {
    if (event is PointerDownEvent) byKeyboard = false;
  }

  HardwareKeyboard.instance.addHandler(onKey);
  GestureBinding.instance.pointerRouter.addGlobalRoute(onPointer);
  return result.whenComplete(() {
    HardwareKeyboard.instance.removeHandler(onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(onPointer);
    if (byKeyboard && anchorContext.mounted) {
      _returnFocusToAnchor(anchorContext);
    }
  });
}

/// When the route already restored focus (opened by keyboard) this does
/// nothing; after a mouse open it focuses the anchor's own control.
void _returnFocusToAnchor(BuildContext anchorContext) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!anchorContext.mounted) return;
    final current = FocusManager.instance.primaryFocus;
    if (current != null && current is! FocusScopeNode) return;
    for (final node in FocusScope.of(anchorContext).traversalDescendants) {
      var inside = false;
      node.context?.visitAncestorElements((e) {
        inside = identical(e, anchorContext);
        return !inside;
      });
      if (inside) {
        node.requestFocus();
        return;
      }
    }
  });
}

enum _PopoverSlot { card, tail }

/// Closes the popover when the window size changes (rotation, resize, fold),
/// because the anchor rect was measured once at open, and when the anchor
/// leaves the tree (the stage that owns the button closed). The keyboard and
/// the card's own growth never change [MediaQuery.sizeOf], so they do not
/// trigger it. The pop runs after the frame, never from layout.
class _DismissOnResize extends StatefulWidget {
  const new({required this.anchorContext, required this.child});

  final BuildContext anchorContext;
  final Widget child;

  @override
  State<_DismissOnResize> createState() => _DismissOnResizeState();
}

class _DismissOnResizeState extends State<_DismissOnResize> {
  Size? _openedAt;
  var _popScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(_closeWhenAnchorGone);
  }

  // Post-frame callbacks do not schedule a frame: this re-arms for free and
  // only runs when something else paints.
  void _closeWhenAnchorGone(Duration _) {
    if (!mounted) return;
    if (widget.anchorContext.mounted) {
      WidgetsBinding.instance.addPostFrameCallback(_closeWhenAnchorGone);
      return;
    }
    final route = ModalRoute.of(context);
    if (route != null) Navigator.of(context).removeRoute(route);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final openedAt = _openedAt ??= size;
    if (size != openedAt && !_popScheduled) {
      _popScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final route = ModalRoute.of(context);
        if (route != null && route.isCurrent) {
          Navigator.of(context).pop();
        } else {
          // A route above it: try again on the next size change.
          _popScheduled = false;
        }
      });
    }
    return widget.child;
  }
}

/// Size of the tail that points from the card edge at the anchor.
const _tailSize = Size(20, 9);

class _AnchoredPopoverLayout extends MultiChildLayoutDelegate {
  new({
    required this.anchor,
    required this.width,
    required this.maxHeight,
    required this.cornerRadius,
    required this.centred,
    required this.tailPointsDown,
    required this.insets,
  });

  static const _margin = 12.0;
  static const _gap = 10.0;
  static const _minUsefulHeight = 240.0;

  final Rect anchor;
  final double width;
  final double maxHeight;
  final double cornerRadius;
  final bool centred;
  final ValueNotifier<bool> tailPointsDown;

  /// System padding per side (status bar, gesture bar, keyboard), on top of
  /// [_margin].
  final EdgeInsets insets;

  @override
  void performLayout(Size size) {
    final left = _margin + insets.left;
    final top = _margin + insets.top;
    final right = _margin + insets.right;
    final bottom = _margin + insets.bottom;
    final spaceAbove = anchor.top - top - _gap;
    final spaceBelow = size.height - anchor.bottom - bottom - _gap;
    final resolvedWidth = math.max<double>(
      0,
      math.min(width, size.width - left - right),
    );
    final fullHeight = math.max<double>(0, size.height - top - bottom);
    var resolvedHeight = math.min(maxHeight, math.max(spaceAbove, spaceBelow));
    if (centred || resolvedHeight < _minUsefulHeight) {
      resolvedHeight = math.min(maxHeight, fullHeight);
    }
    final card = layoutChild(
      _PopoverSlot.card,
      BoxConstraints(
        minWidth: resolvedWidth,
        maxWidth: resolvedWidth,
        maxHeight: math.min(resolvedHeight, fullHeight),
      ),
    );
    final maxX = math.max(left, size.width - card.width - right);
    final x = centred
        ? (size.width - card.width) / 2
        : (anchor.center.dx - card.width / 2).clamp(left, maxX);
    final fitsAbove = card.height <= spaceAbove;
    final fitsBelow = card.height <= spaceBelow;
    final above = fitsAbove || (!fitsBelow && spaceAbove >= spaceBelow);
    final rawY = above ? anchor.top - _gap - card.height : anchor.bottom + _gap;
    final maxY = math.max(top, size.height - card.height - bottom);
    final y = centred
        ? ((size.height - card.height) / 2).clamp(top, maxY)
        : rawY.clamp(top, maxY);
    positionChild(_PopoverSlot.card, Offset(x, y));

    layoutChild(_PopoverSlot.tail, BoxConstraints.tight(_tailSize));
    // Only draw the tail when the card really sits beside the anchor.
    final adjacent = above
        ? (y + card.height - (anchor.top - _gap)).abs() < 0.5
        : (y - (anchor.bottom + _gap)).abs() < 0.5;
    final minTailX = x + cornerRadius;
    final maxTailX = x + card.width - cornerRadius - _tailSize.width;
    if (centred || anchor.isEmpty || !adjacent || maxTailX < minTailX) {
      positionChild(_PopoverSlot.tail, const Offset(-1000, -1000));
      return;
    }
    final tailX = (anchor.center.dx - _tailSize.width / 2).clamp(
      minTailX,
      maxTailX,
    );
    positionChild(
      _PopoverSlot.tail,
      above
          ? Offset(tailX, y + card.height - 1)
          : Offset(tailX, y - _tailSize.height + 1),
    );
    tailPointsDown.value = above;
  }

  @override
  bool shouldRelayout(_AnchoredPopoverLayout oldDelegate) =>
      anchor != oldDelegate.anchor ||
      width != oldDelegate.width ||
      maxHeight != oldDelegate.maxHeight ||
      cornerRadius != oldDelegate.cornerRadius ||
      centred != oldDelegate.centred ||
      insets != oldDelegate.insets;
}

/// The small triangle joining the card to its anchor.
class _TailPainter extends CustomPainter {
  new({required this.fill, required this.edge, required this.pointsDown})
    : super(repaint: pointsDown);

  final Color fill;
  final Color edge;
  final ValueNotifier<bool> pointsDown;

  @override
  void paint(Canvas canvas, Size size) {
    final down = pointsDown.value;
    final baseY = down ? 0.0 : size.height;
    final tipY = down ? size.height : 0.0;
    final path = Path()
      ..moveTo(0, baseY)
      ..lineTo(size.width / 2, tipY)
      ..lineTo(size.width, baseY)
      ..close();
    canvas.drawPath(path, Paint()..color = fill);
    canvas.drawPath(
      Path()
        ..moveTo(0, baseY)
        ..lineTo(size.width / 2, tipY)
        ..lineTo(size.width, baseY),
      Paint()
        ..color = edge
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_TailPainter oldDelegate) =>
      fill != oldDelegate.fill ||
      edge != oldDelegate.edge ||
      pointsDown != oldDelegate.pointsDown;
}
