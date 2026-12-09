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

/// The Classic rest cover exactly as `_desktopStageBody` places it for the
/// side forms: centred as a row inside the stage's (8, 48) vertical padding.
/// [body] as in [desktopStageGeometry]; the rect is in body coordinates.
Rect desktopStageRestCoverRect(Size body) {
  final g = desktopStageGeometry(body);
  final total = g.cover + g.gap + g.column;
  return Rect.fromLTWH(
    math.max<double>(0, (body.width - total) / 2),
    8 + (body.height - 56 - g.cover) / 2,
    g.cover,
    g.cover,
  );
}

/// Where lyrics mode puts things on the desktop stage (N5c). Every value is
/// in body coordinates (below the top bar). [cover] says whether the shrunk
/// cover shows at [coverRect]; [showTitle] whether the stage draws the title
/// block at ([titleLeft], [titleTop]) of [titleWidth] (Cover Stays only:
/// Immersive keeps the title in its strip). The lyrics pane spans
/// [lyricsLeft] + [lyricsWidth] by [lyricsTop]..[lyricsBottom].
typedef DesktopLyricsGeometry = ({
  bool cover,
  Rect coverRect,
  bool showTitle,
  double titleLeft,
  double titleTop,
  double titleWidth,
  double lyricsLeft,
  double lyricsWidth,
  double lyricsTop,
  double lyricsBottom,
  double currentSize,
  double currentHeight,
  double lineSize,
  double lineHeight,
  double gap,
  double followAlignment,
});

/// Lyrics mode geometry for the [body] under the top bar, with the bottom
/// [strip] height (`DesktopPlaybackProgress.playerHeight` for Cover Stays,
/// that + 8 for Immersive). Cover Stays shrinks the Classic rest cover in
/// place (a header block replaces it under 912 px); Immersive has no cover.
DesktopLyricsGeometry desktopLyricsGeometry(
  Size body, {
  required bool immersive,
  required double strip,
}) {
  final w = body.width;
  final h = body.height;
  final big = w >= 1400;
  double floor8(double v) => (v / 8).floorToDouble() * 8;
  // Type for the stage widths the boards settle on.
  final (double current, double currentH, double line, double lineH) = immersive
      ? (big
            ? (60, 70, 36, 48)
            : w < 800
            ? (34, 44, 24, 34)
            : (44, 54, 28, 38))
      : (big ? (44, 54, 30, 40) : (36, 44, 24, 34));

  if (immersive) {
    final edge = big ? 96.0 : 48.0;
    final measure = big
        ? 1120.0
        : w < 800
        ? 640.0
        : 880.0;
    return (
      cover: false,
      coverRect: Rect.zero,
      showTitle: false,
      titleLeft: 0,
      titleTop: 0,
      titleWidth: 0,
      lyricsLeft: edge,
      lyricsWidth: math.min(measure, w - 48 - edge),
      lyricsTop: 24,
      lyricsBottom: h - strip,
      currentSize: current,
      currentHeight: currentH,
      lineSize: line,
      lineHeight: lineH,
      gap: big ? 24 : 16,
      followAlignment: 0.4,
    );
  }

  const y0 = 8.0;
  const titleBlock = 62.0;
  // Title block + 8 + chip 32, under a 20 px gap from the cover.
  const below = 20 + titleBlock + 8 + 32;
  final g = big ? 72.0 : 56.0;
  final paneBottom = h - strip - 24;
  final lineGap = big ? 20.0 : 16.0;
  final rest = desktopStageRestCoverRect(body);
  final paneH = paneBottom - y0;
  final double cs;
  final double coverTop;
  if (big) {
    cs = floor8(math.min(600, math.min(w - 96 - g - 520, paneH - below)));
    coverTop = y0 + (paneH - cs - below) / 2;
  } else {
    cs = floor8(
      math.min(
        rest.width,
        math.min(w - 96 - g - 520, h - strip - 16 - below - rest.top),
      ),
    );
    coverTop = rest.top;
  }
  // Under 240 the cover (and the Info chip under it) no longer fits: a short
  // touch window as much as a narrow one.
  if (cs < 240) {
    // Header mode: no cover, the title above a narrower lyrics column.
    final width = math.min(760.0, w - 96);
    return (
      cover: false,
      coverRect: Rect.zero,
      showTitle: true,
      titleLeft: 48,
      titleTop: y0,
      titleWidth: width,
      lyricsLeft: 48,
      lyricsWidth: width,
      lyricsTop: y0 + titleBlock + 16,
      lyricsBottom: paneBottom,
      currentSize: current,
      currentHeight: currentH,
      lineSize: line,
      lineHeight: lineH,
      gap: lineGap,
      followAlignment: 0.4,
    );
  }

  final left = rest.left + cs + g;
  return (
    cover: true,
    coverRect: Rect.fromLTWH(rest.left, coverTop, cs, cs),
    showTitle: true,
    titleLeft: rest.left,
    titleTop: coverTop + cs + 20,
    titleWidth: cs,
    lyricsLeft: left,
    lyricsWidth: math.min(big ? 860.0 : 760.0, w - 48 - left),
    lyricsTop: y0,
    lyricsBottom: paneBottom,
    currentSize: current,
    currentHeight: currentH,
    lineSize: line,
    lineHeight: lineH,
    gap: lineGap,
    // The current line's centre rests at the cover's centre.
    followAlignment: ((coverTop + cs / 2 - y0 - currentH / 2) / paneH).clamp(
      0.2,
      0.6,
    ),
  );
}
