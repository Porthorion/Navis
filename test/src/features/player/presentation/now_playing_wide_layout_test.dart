import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/player/presentation/now_playing_wide_layout.dart';

// N2a: the Classic layout geometry for touch Now Playing at body width >= 760.
// `side` when w / h >= 1.25 and the cover keeps >= 380 px; otherwise `stack`.
// Each row: body, side, cover, column, gap.
const _rows = <(Size, bool, double, double, double)>[
  (Size(951, 600), true, 391, 440, 56),
  (Size(1280, 744), true, 672, 480, 64),
  (Size(1376, 976), true, 760, 480, 64),
  (Size(1600, 900), true, 760, 520, 72),
  (Size(1000, 700), true, 440, 440, 56),
  (Size(940, 740), true, 380, 440, 56),
  // cover would be 379 < 380: stack.
  (Size(939, 740), false, 800, 560, 32),
  // The aspect boundary is inclusive.
  (Size(1250, 1000), true, 642, 480, 64),
  (Size(1249, 1000), false, 800, 560, 32),
  // The S4 panel leaves 880 of 1280.
  (Size(880, 744), false, 800, 560, 32),
  (Size(1032, 1300), false, 800, 560, 32),
  (Size(834, 1100), false, 770, 560, 32),
  (Size(852, 830), false, 788, 560, 32),
];

void main() {
  for (final (body, side, cover, column, gap) in _rows) {
    test('${body.width.toInt()}x${body.height.toInt()} is '
        '${side ? 'side' : 'stack'}', () {
      final g = nowPlayingWideGeometry(body);
      expect(g.side, side);
      expect(g.cover, closeTo(cover, 0.01));
      expect(g.column, closeTo(column, 0.01));
      expect(g.gap, closeTo(gap, 0.01));
    });
  }
}
