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

  // N5a: the desktop stage is always Side by side. `body` is the size below
  // the 56 px top bar's row: page width x (window height - 56 bar height).
  // Each row: body, cover, column, gap (the TD3Stage `split()` numbers).
  group('desktopStageGeometry', () {
    const stageRows = <(String, Size, double, double, double)>[
      ('d960x720 (72 rail)', Size(887, 664), 343, 400, 48),
      ('d1024x768', Size(951, 712), 407, 400, 48),
      ('d1280x800', Size(1039, 744), 439, 440, 64),
      ('d1280x600', Size(1039, 544), 439, 440, 64),
      ('d1920x1080', Size(1679, 1024), 959, 560, 64),
      ('d1920 docked 360', Size(1319, 1024), 599, 560, 64),
      ('d1200 docked, 240 sidebar', Size(599, 744), 191, 360, 48),
      ('d800x600', Size(727, 544), 223, 360, 48),
      ('d1100x700', Size(859, 644), 320, 395, 48),
      ('d2560x1440', Size(2319, 1384), 960, 560, 64),
      // Height-bound row: 344 tall, so the cover is the height, not the width.
      ('short wide 1600x400', Size(1600, 400), 344, 560, 64),
      // Very short wide body: the column must not balloon (stays 560).
      ('very short wide 1600x244', Size(1600, 244), 200, 560, 64),
    ];
    for (final (name, body, cover, column, gap) in stageRows) {
      test(name, () {
        final g = desktopStageGeometry(body);
        expect(g.side, isTrue);
        expect(g.cover, closeTo(cover, 0.01));
        expect(g.column, closeTo(column, 0.01));
        expect(g.gap, closeTo(gap, 0.01));
      });
    }

    test('always side and never wider than the body, 560..2600', () {
      var checked = 0;
      for (final h in const <double>[544, 744, 1024]) {
        for (var w = 560.0; w <= 2600; w += 20) {
          final g = desktopStageGeometry(Size(w, h));
          expect(g.side, isTrue, reason: '$w x $h');
          expect(g.cover, greaterThanOrEqualTo(0), reason: '$w x $h');
          expect(g.cover + g.gap + g.column, lessThanOrEqualTo(w + 0.001));
          checked++;
        }
      }
      expect(checked, 3 * 103);
    });
  });
}
