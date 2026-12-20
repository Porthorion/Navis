import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:navis/src/features/home/presentation/cover_colour_field.dart';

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

/// Full Cover (#1380): the uncropped cover as a card in the stack band.
const double kFullCoverMargin = 16;
const double kFullCoverRadius = 14;
const double kFullCoverMinSide = 150;

/// Least air between the card and the top bar, and between it and the title.
const double kFullCoverGap = 24;

/// The card never grows past this, so a tablet band keeps room around it.
const double kFullCoverMaxSide = 520;

/// The card's side: the band's width less the margins, shrunk to the room
/// between [topReserve] (status bar and handle row) and the title
/// ([spaceAboveTitle], from the band's top). Null below
/// [kFullCoverMinSide]: the caller shows today's banner. Capped at
/// [kFullCoverMaxSide].
double? nowPlayingFullCoverSide({
  required double bandWidth,
  required double spaceAboveTitle,
  required double topReserve,
}) {
  final side = math.min(
    math.min(bandWidth - 2 * kFullCoverMargin, kFullCoverMaxSide),
    spaceAboveTitle - topReserve - 2 * kFullCoverGap,
  );
  return side < kFullCoverMinSide ? null : side;
}

/// Opacity of the Glow halo: lighter covers glow less so a white cover never
/// throws a white halo at the title.
double nowPlayingGlowAlpha(double luminance) =>
    0.55 - 0.40 * luminance.clamp(0.0, 1.0);

/// Glow blur, never more than the air between the card and the title.
double nowPlayingGlowBlur(double airBelow) => airBelow.clamp(0.0, 32.0);

/// Push Status Bar Down (#1380): the strip behind the status bar, the
/// cover's top row darkened 60 % toward black; [surface] until sampled.
Color nowPlayingStatusStripColour(CoverColourField? field, Color surface) =>
    field == null
    ? surface
    : Color.lerp(field.topRowAverage, const Color.fromARGB(255, 0, 0, 0), 0.6)!;
