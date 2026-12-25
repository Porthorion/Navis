import 'dart:math' as math;

/// Whether [position] counts as a played-through song: half of [duration],
/// capped at four minutes. Shared by scrobbling and Same Vibes.
bool reachedScrobbleThreshold({
  Duration? duration,
  required Duration position,
}) {
  if (duration == null || duration <= Duration.zero) {
    return false;
  }
  return position.inMilliseconds >= _thresholdMs(duration);
}

int _thresholdMs(Duration duration) => math.min(
  duration.inMilliseconds ~/ 2,
  const Duration(minutes: 4).inMilliseconds,
);

/// Whether [position] is the start of a song: its first ten seconds, or less
/// in a short song, whose threshold must stay outside. The first second does
/// not count, because a source being reopened can report 0 for a moment.
bool atScrobbleStart({Duration? duration, required Duration position}) {
  final untilMs = duration == null || duration <= Duration.zero
      ? 10000
      : math.min(10000, _thresholdMs(duration) ~/ 2);
  return position.inMilliseconds <= untilMs &&
      position.inMilliseconds >= math.min(1000, untilMs ~/ 2);
}
