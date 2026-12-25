/// The level a cast volume press counts from, and the one shown: the level
/// last [written] while the renderer may still be getting there, else the one
/// it reports ([heard]).
///
/// A renderer lags, ramps, or rounds a small step back to where it was. So
/// [written] stands for 5 s [since] the write while the renderer reports a
/// louder level, and for 2 s while it reports a quieter one: also below its
/// report [before], which may be a level Navis wrote on the way. After that it
/// only stands while the report has not moved at all and is within a coarse
/// renderer's rounding.
// ponytail: 0.1 is the rounding of ten steps over the range, five when they
// are declared; a coarser renderer moves only by steps above its rounding.
double castVolumeBase({
  required double heard,
  double? before,
  double? written,
  Duration since = Duration.zero,
}) {
  if (written == null) return heard;
  final settling = since < Duration(seconds: heard > written ? 5 : 2);
  final rounded =
      heard == (before ?? heard) && (heard - written).abs() < 0.1 + 1e-9;
  return settling || rounded ? written : heard;
}
