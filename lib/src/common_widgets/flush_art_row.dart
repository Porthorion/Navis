import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Art flush on the start, top and bottom edges of a rounded, clipping card,
/// beside [child]: the card's clip draws the outer corners, so the art itself
/// stays square. The row is as tall as [child] (at least [minHeight]); the art
/// is square at that height up to [maxArtWidth], then keeps the cap and
/// centre-crops, so the text keeps its room at large text sizes.
class FlushArtRow extends StatelessWidget {
  const new({
    required this.art,
    required this.maxArtWidth,
    required this.child,
    this.minHeight = 0,
    this.artKey,
    super.key,
  });

  /// Fills the slot (a cover-fit image with no radius).
  final Widget art;
  final double maxArtWidth;
  final double minHeight;

  /// Keys the art slot, for its rect.
  final Key? artKey;

  /// Everything beside the art, with its own padding.
  final Widget child;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: minHeight),
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxArtWidth),
            child: _ReservesWidth(
              width: maxArtWidth,
              child: AspectRatio(key: artKey, aspectRatio: 1, child: art),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    ),
  );
}

/// Sizes like its child but answers intrinsic queries itself: no height, and
/// [width] of room. The art (it may hold a `LayoutBuilder`) cannot be asked,
/// and the row's height comes from the text, measured beside the art's width
/// at most.
class _ReservesWidth extends SingleChildRenderObjectWidget {
  const new({required this.width, super.child});

  final double width;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReservesWidth(width);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReservesWidth renderObject,
  ) => renderObject.width = width;
}

class _RenderReservesWidth extends RenderProxyBox {
  new(this._width);

  double _width;

  double get width => _width;

  set width(double value) {
    if (value == _width) return;
    _width = value;
    markNeedsLayout();
  }

  @override
  double computeMinIntrinsicWidth(double height) => _width;

  @override
  double computeMaxIntrinsicWidth(double height) => _width;

  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  double computeMaxIntrinsicHeight(double width) => 0;
}
