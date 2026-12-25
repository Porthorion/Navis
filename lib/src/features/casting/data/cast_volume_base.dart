/// The level a cast volume press counts from, and the one shown: the level
/// last [written] while the renderer may still be getting there, else the one
/// it reports ([heard]).
///
/// A renderer lags, ramps, or rounds a small step back to where it was. So
/// [written] stands for 5 s [since] the write while the renderer reports a
/// louder level, and for 2 s while it reports a quieter one, unless that is
/// below its report [before] (its remote turned it down). After that it only
/// stands while the report has not moved at all and is within a coarse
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
  final from = before ?? heard;
  final settling = heard > written
      ? since < const Duration(seconds: 5)
      : heard >= from && since < const Duration(seconds: 2);
  final rounded = heard == from && (heard - written).abs() < 0.1 + 1e-9;
  return settling || rounded ? written : heard;
}
