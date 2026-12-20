import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/home/presentation/cover_colour_field.dart';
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

  group('nowPlayingFullCoverSide (#1380)', () {
    test('fits the width on a tall band', () {
      // 390 wide: 16 dp margins; 503 above the title, 52 of top bar.
      expect(
        nowPlayingFullCoverSide(
          bandWidth: 390,
          spaceAboveTitle: 503,
          topReserve: 52,
        ),
        358,
      );
    });

    test('shrinks to the space above the title on a short phone', () {
      // 271 - 52 - 2 * 24 = 171.
      expect(
        nowPlayingFullCoverSide(
          bandWidth: 360,
          spaceAboveTitle: 271,
          topReserve: 52,
        ),
        171,
      );
    });

    test('caps at 520 dp on a tablet and keeps 24 dp above the title', () {
      // 834 wide, 800 of room: the cap, centred, leaves (800 - 520) / 2.
      expect(
        nowPlayingFullCoverSide(
          bandWidth: 834,
          spaceAboveTitle: 852,
          topReserve: 52,
        ),
        520,
      );
      // Uncapped, the card still ends 24 dp short of the title.
      expect(
        nowPlayingFullCoverSide(
          bandWidth: 600,
          spaceAboveTitle: 400,
          topReserve: 52,
        ),
        300,
      );
    });

    test('null (banner fallback) below 150 dp', () {
      expect(
        nowPlayingFullCoverSide(
          bandWidth: 320,
          spaceAboveTitle: 249,
          topReserve: 52,
        ),
        isNull,
      );
      expect(
        nowPlayingFullCoverSide(
          bandWidth: 320,
          spaceAboveTitle: 250,
          topReserve: 52,
        ),
        150,
      );
    });

    test('a very narrow band falls back too', () {
      expect(
        nowPlayingFullCoverSide(
          bandWidth: 160,
          spaceAboveTitle: 600,
          topReserve: 52,
        ),
        isNull,
      );
    });
  });

  group('nowPlayingGlowAlpha / Blur (#1380)', () {
    test('alpha falls monotonically as the cover gets lighter', () {
      var previous = double.infinity;
      for (var i = 0; i <= 20; i++) {
        final alpha = nowPlayingGlowAlpha(i / 20);
        expect(alpha, lessThanOrEqualTo(previous));
        previous = alpha;
      }
      expect(nowPlayingGlowAlpha(0), closeTo(0.55, 0.001));
      expect(nowPlayingGlowAlpha(1), closeTo(0.15, 0.001));
    });

    test('alpha clamps out-of-range luminance', () {
      expect(nowPlayingGlowAlpha(-1), closeTo(0.55, 0.001));
      expect(nowPlayingGlowAlpha(2), closeTo(0.15, 0.001));
    });

    test('blur never exceeds the air below the card or 32 dp', () {
      expect(nowPlayingGlowBlur(60), 32);
      expect(nowPlayingGlowBlur(12), 12);
      expect(nowPlayingGlowBlur(-5), 0);
    });
  });

  group('nowPlayingStatusStripColour (#1380)', () {
    const surface = Color(0xFF123456);

    test('the surface while the cover is unsampled', () {
      expect(nowPlayingStatusStripColour(null, surface), surface);
    });

    test('the top row darkened 60 percent toward black', () {
      final cells = <Color>[
        const Color(0xFFFF0000),
        const Color(0xFFFF0000),
        const Color(0xFFFF0000),
        for (var i = 0; i < 6; i++) const Color(0xFF00FF00),
      ];
      final strip = nowPlayingStatusStripColour(
        CoverColourField(cells),
        surface,
      );
      expect(strip.r, closeTo(0.4, 0.01));
      expect(strip.g, closeTo(0, 0.01));
      expect(strip.b, closeTo(0, 0.01));
      expect(strip.a, 1);
    });
  });
}
