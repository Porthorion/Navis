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

/// The desktop stage is always Side by side (TD3Stage `split()`). [body] is
/// the size below the 56 px top bar's row. Keeps `cover + gap + column <= w`.
NowPlayingWideGeometry desktopStageGeometry(Size body) {
  final h = body.height - 56;
  final w = body.width;
  final narrow = w < 1000;
  final gap = narrow ? 48.0 : 64.0;
  var column = narrow
      ? 400.0
      : w >= 1300
      ? 560.0
      : 440.0;
  var cover = math.min<double>(math.min<double>(h, w - 96 - gap - column), 960);
  if (cover < 320) {
    // Trade column for cover, but never grow it past its form's width (a
    // very short wide body is height-bound, more column would not help).
    column = math.min(column, math.max<double>(360, w - 96 - gap - 320));
    cover = math.max<double>(200, math.min<double>(h, w - 96 - gap - column));
  }
  cover = math.max<double>(0, math.min<double>(cover, w - gap - column));
  return (side: true, cover: cover, column: column, gap: gap);
}
