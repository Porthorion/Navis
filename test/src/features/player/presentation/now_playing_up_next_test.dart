import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';

void main() {
  group('nowPlayingUpNextIndexes (N2c)', () {
    // (length, current, repeatAll, count) -> indexes
    final cases = <(int, int?, bool, int, List<int>)>[
      (5, 1, false, 2, [2, 3]),
      (5, 3, false, 2, [4]),
      (5, 4, false, 2, []),
      (5, 4, true, 2, [0, 1]),
      (2, 0, true, 2, [1]),
      (1, 0, true, 2, []),
      (0, null, false, 2, []),
      (5, null, false, 2, []),
      (3, 2, true, 6, [0, 1]),
      // Never the current row, never a duplicate, however large count is.
      (4, 2, true, 9, [3, 0, 1]),
      (4, 0, false, 9, [1, 2, 3]),
      // A stale current index is no current row.
      (3, 5, true, 2, []),
      (3, -1, true, 2, []),
      (5, 1, false, 0, []),
    ];
    for (final (length, current, repeatAll, count, expected) in cases) {
      test('length $length, current $current, repeatAll $repeatAll, '
          'count $count -> $expected', () {
        expect(
          nowPlayingUpNextIndexes(
            length: length,
            current: current,
            repeatAll: repeatAll,
            count: count,
          ),
          expected,
        );
      });
    }
  });
}
