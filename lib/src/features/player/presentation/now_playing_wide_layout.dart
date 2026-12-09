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

/// The desktop stage's Side by side form (TD3Stage `split()`), also the base
/// of its folded Up Next form. [body] is the size below the 56 px top bar's row. Keeps `cover + gap + column <= w`.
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

/// The desktop stage's four forms. A stage under 860 px stacks like Backdrop.
enum DesktopStageForm { sideBySide, sideBySideUpNext, threeColumns, backdrop }

/// Width of the Up Next list column in the three-column form.
const double desktopStageUpNextWidth = 400;

/// Picks the stage form from the stored [layout] name and the stage [width]
/// (the stage body's, already minus sidebar and docked panel). Just the Music
/// never reaches it: it renders through its own quiet branch.
DesktopStageForm desktopStageForm({
  required String layout,
  required double width,
  required bool isRadio,
  required bool upNextHidden,
}) {
  if (layout == 'coverFirst' || width < 860) return DesktopStageForm.backdrop;
  if (layout == 'upNext' && !isRadio && !upNextHidden) {
    return width >= 1400
        ? DesktopStageForm.threeColumns
        : DesktopStageForm.sideBySideUpNext;
  }
  return DesktopStageForm.sideBySide;
}

/// Cover | controls 440 | Up Next 400, centred. Keeps
/// `cover + 2 gaps + column + list <= w`. [body] as in [desktopStageGeometry].
NowPlayingWideGeometry desktopStageThreeGeometry(Size body) {
  const gap = 56.0;
  const column = 440.0;
  final cover = math.max<double>(
    0,
    math.min<double>(
      math.min<double>(
        body.height - 56,
        body.width - 96 - 2 * gap - column - desktopStageUpNextWidth,
      ),
      640,
    ),
  );
  return (side: true, cover: cover, column: column, gap: gap);
}

/// Backdrop and the stacked forms: [cover] is only the cap, the real cover is
/// the height the controls leave (see the stack builders).
NowPlayingWideGeometry desktopStageStackGeometry(
  Size body, {
  required bool minimal,
}) {
  final w = body.width;
  final column = math.max<double>(
    0,
    math.min<double>(minimal ? 560 : (w < 1000 ? 480 : 520), w - 96),
  );
  return (side: false, cover: minimal ? 760 : 640, column: column, gap: 20);
}
