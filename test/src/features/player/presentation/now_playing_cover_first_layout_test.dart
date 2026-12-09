import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover_first_layout.dart';

void main() {
  group('nowPlayingCoverFirstBand', () {
    const rows = <(double, double, double, bool, double)>[
      (390, 810, 476, false, 390),
      (390, 810, 520, false, 346),
      (320, 534, 520, false, 176),
      (430, 898, 476, false, 898 - 476 + 56),
      (834, 1100, 330, true, 826),
      (1024, 1366, 330, true, 1092),
      (880, 800, 330, true, 526),
      (760, 500, 330, true, 226),
      (140, 300, 200, false, 176),
    ];
    for (final (w, h, controls, tablet, band) in rows) {
      test('${w}x$h controls $controls tablet=$tablet -> $band', () {
        expect(
          nowPlayingCoverFirstBand(
            page: Size(w, h),
            controls: controls,
            tablet: tablet,
          ),
          closeTo(band, 0.5),
        );
      });
    }
  });

  group('nowPlayingCoverFirstGeometry', () {
    const side = <(double, double, double?)>[
      (1280, 800, 480),
      (1376, 976, 480),
      (951, 669, 411.5),
      (928, 600, 400),
      (1000, 800, 436),
    ];
    for (final (w, h, column) in side) {
      test('${w}x$h is side', () {
        final g = nowPlayingCoverFirstGeometry(Size(w, h));
        expect(g.side, isTrue);
        expect(g.column, closeTo(column!, 0.5));
      });
    }
    const stack = <(double, double, double)>[
      (927, 600, 560),
      (1000, 801, 560),
      (880, 800, 560),
      (834, 1100, 560),
      (390, 844, 326),
    ];
    for (final (w, h, column) in stack) {
      test('${w}x$h is stack', () {
        final g = nowPlayingCoverFirstGeometry(Size(w, h));
        expect(g.side, isFalse);
        expect(g.column, closeTo(column, 0.5));
      });
    }
  });
}
