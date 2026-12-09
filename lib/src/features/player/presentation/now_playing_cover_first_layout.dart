import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// Cover First geometry (N2b), pure so the screen, the body and the tests
/// agree. The cover band is the art's visible area; the controls overlap its
/// bottom edge.

/// How far the controls reach up into the band (phone, tablet).
double nowPlayingCoverFirstOverlap({required bool tablet}) => tablet ? 80 : 56;

typedef NowPlayingCoverFirstGeometry = ({bool side, double column});

/// Side form (cover left half, controls right) when the page is wide and the
/// right half still fits a 400 px column; otherwise the cover stacks above.
NowPlayingCoverFirstGeometry nowPlayingCoverFirstGeometry(Size page) {
  final half = page.width / 2 - 64;
  final side = page.width >= 1.25 * page.height && half >= 400;
  return (
    side: side,
    column: side ? math.min(480, half) : math.min(page.width - 64, 560),
  );
}

/// The band height for the stack form: what the controls leave of [page],
/// never taller than [page] (phone: the art fills down to the title, cropped
/// at the sides) or 1.15x wide (tablet), never
/// shorter than the overlap plus 120.
double nowPlayingCoverFirstBand({
  required Size page,
  required double controls,
  required bool tablet,
}) {
  final overlap = nowPlayingCoverFirstOverlap(tablet: tablet);
  return (page.height - (tablet ? 24 : 0) - controls + overlap).clamp(
    overlap + 120,
    math.max(overlap + 120, tablet ? page.width * 1.15 : page.height),
  );
}
