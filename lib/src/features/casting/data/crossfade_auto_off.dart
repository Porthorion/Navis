/// The per-session auto-off rules for crossfade on a renderer (plan A2).
/// Counted only on baked boundaries (a mixed lock happened).
class CrossfadeAutoOff {
  CrossfadeAutoOff({this.unpacedStallsPerStart = 0.05});

  /// Stalls per track start without pacing.
  // ponytail: a placeholder; P0 recorded no G9 passthrough stall rate. D's
  // counts replace it.
  final double unpacedStallsPerStart;

  static const _block = 20;
  static const _blockMisses = 12;
  var _seen = 0;
  var _misses = 0;
  var _pacedStarts = 0;
  var _pacedStalls = 0;

  /// A baked boundary resolved. True at the end of a block of 20 holding at
  /// least 12 misses (non-overlapping blocks).
  bool boundary({required bool landedOnT}) {
    if (!landedOnT) _misses++;
    if (++_seen < _block) return false;
    final trip = _misses >= _blockMisses;
    _seen = _misses = 0;
    return trip;
  }

  /// A track started on a paced entry (the stall rate's denominator).
  void start({required bool paced}) {
    if (paced) _pacedStarts++;
  }

  /// A watchdog stall. True once at least 3 paced stalls make up at least 3x
  /// the unpaced rate.
  bool stall({required bool paced}) {
    if (!paced) return false;
    _pacedStalls++;
    return _pacedStalls >= 3 &&
        _pacedStalls >= 3 * unpacedStallsPerStart * _pacedStarts;
  }
}
