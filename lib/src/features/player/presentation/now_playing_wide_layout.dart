import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// Classic Now Playing on touch at body width >= 760: [side] puts the cover
/// beside the controls column, otherwise (stack) the cover sits above it.
/// [cover] is the cover's side (a stack shrinks it to the height left),
/// [column] the controls column's width and [gap] the space between them.
typedef NowPlayingWideGeometry = ({
  bool side,
  double cover,
  double column,
  double gap,
});

/// Page gutter and vertical padding around the Classic body.
const double nowPlayingWideMargin = 32;
const double nowPlayingWideVerticalPad = 24;

/// Picks the form from the body [Size] (what is left after the top bar and
/// insets). Text scale never picks it: the controls column shrinks instead.
NowPlayingWideGeometry nowPlayingWideGeometry(Size body) {
  const m = nowPlayingWideMargin;
  final w = body.width;
  final h = body.height;
  if (w >= 1.25 * h) {
    final (double column, double gap) = w < 1100
        ? (440, 56)
        : w >= 1600
        ? (520, 72)
        : (480, 64);
    final cover = math.min<double>(
      math.min<double>(
        h - 2 * nowPlayingWideVerticalPad,
        w - 2 * m - gap - column,
      ),
      760,
    );
    if (cover >= 380) {
      return (side: true, cover: cover, column: column, gap: gap);
    }
  }
  return (
    side: false,
    cover: math.min<double>(w - 2 * m, 800),
    column: math.min<double>(w - 2 * m, 560),
    gap: 32,
  );
}
