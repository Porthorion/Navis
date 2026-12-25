import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/player/domain/scrobble_threshold.dart';

void main() {
  test('reached at half of the song', () {
    const d = Duration(minutes: 3);
    expect(
      reachedScrobbleThreshold(
        duration: d,
        position: const Duration(seconds: 89),
      ),
      isFalse,
    );
    expect(
      reachedScrobbleThreshold(
        duration: d,
        position: const Duration(seconds: 90),
      ),
      isTrue,
    );
  });

  test('capped at four minutes for long songs', () {
    const d = Duration(minutes: 20);
    expect(
      reachedScrobbleThreshold(
        duration: d,
        position: const Duration(minutes: 3, seconds: 59),
      ),
      isFalse,
    );
    expect(
      reachedScrobbleThreshold(
        duration: d,
        position: const Duration(minutes: 4),
      ),
      isTrue,
    );
  });

  test('never reached for an unknown or zero duration', () {
    const p = Duration(minutes: 10);
    expect(reachedScrobbleThreshold(duration: null, position: p), isFalse);
    expect(
      reachedScrobbleThreshold(duration: Duration.zero, position: p),
      isFalse,
    );
  });

  test('the start of a song ends well before its threshold', () {
    bool start(int? durationMs, int positionMs) => atScrobbleStart(
      duration: durationMs == null ? null : Duration(milliseconds: durationMs),
      position: Duration(milliseconds: positionMs),
    );
    expect([0, 999, 1000, 10000, 10001].map((ms) => start(180000, ms)), [
      false,
      false,
      true,
      true,
      false,
    ]);
    // A three-second song counts at 1.5 s, so its start ends at 0.75 s.
    expect([300, 400, 750, 751, 1500].map((ms) => start(3000, ms)), [
      false,
      true,
      true,
      false,
      false,
    ]);
    expect(start(null, 5000), isTrue);
    expect(start(null, 11000), isFalse);
  });
}
