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
  // N5c: the desktop stage's lyrics mode. Sizes are body sizes (below the
  // 56 px top bar); y values are body coordinates.
  group('desktopStageRestCoverRect', () {
    test('1040x744 is the Classic rest cover', () {
      expect(
        desktopStageRestCoverRect(const Size(1040, 744)),
        const Rect.fromLTWH(48, 132, 440, 440),
      );
    });

    test('1680x1024 is the Classic rest cover', () {
      expect(
        desktopStageRestCoverRect(const Size(1680, 1024)),
        const Rect.fromLTWH(48, 12, 960, 960),
      );
    });
  });

  group('desktopLyricsGeometry Cover Stays', () {
    DesktopLyricsGeometry cs(double w, double h, {double strip = 72}) =>
        desktopLyricsGeometry(Size(w, h), immersive: false, strip: strip);

    test('1040x744: cover 368 in place, lyrics x 472 w 520', () {
      final g = cs(1040, 744);
      expect(g.cover, isTrue);
      expect(g.coverRect, const Rect.fromLTWH(48, 132, 368, 368));
      expect(
        g.coverRect.topLeft,
        desktopStageRestCoverRect(const Size(1040, 744)).topLeft,
      );
      expect(g.lyricsLeft, 472);
      expect(g.lyricsWidth, 520);
      expect((g.lyricsTop, g.lyricsBottom), (8, 648));
      expect((g.titleLeft, g.titleTop, g.titleWidth), (48, 520, 368));
      expect(
        (g.currentSize, g.currentHeight, g.lineSize, g.lineHeight, g.gap),
        (36, 44, 24, 34, 16),
      );
      // The current line's centre sits on the cover's centre.
      expect(g.followAlignment, closeTo((316 - 8 - 22) / 640, 0.0001));
    });

    test('1680x1024: big cover 600 centred in the pane, lyrics w 860', () {
      final g = cs(1680, 1024);
      expect(g.cover, isTrue);
      // Group (cover + 122) is centred in the 8..928 pane: top 107.
      expect(g.coverRect, const Rect.fromLTWH(48, 107, 600, 600));
      expect(g.lyricsLeft, 720);
      expect(g.lyricsWidth, 860);
      expect(
        (g.currentSize, g.currentHeight, g.lineSize, g.lineHeight, g.gap),
        (44, 54, 30, 40, 20),
      );
      expect(g.followAlignment, closeTo((407 - 8 - 27) / 920, 0.0001));
    });

    test('912 keeps a 240 cover, 911 switches to header mode', () {
      final g = cs(912, 744);
      expect(g.cover, isTrue);
      expect(g.coverRect.width, 240);
      expect(g.lyricsWidth, 520);
      final h = cs(911, 744);
      expect(h.cover, isFalse);
      expect(h.showTitle, isTrue);
      expect((h.titleLeft, h.titleTop), (48, 8));
      expect(h.lyricsLeft, 48);
      expect(h.lyricsWidth, 760);
      // Header bottom (8 + 62) + 16.
      expect(h.lyricsTop, 86);
      expect(h.followAlignment, 0.4);
    });

    test('a short body falls back to header mode (cover would be < 240)', () {
      // 1280 wide fits a cover by width; 424 tall (a 1280x564 touch window)
      // leaves cs 200, too small for the Info chip under it.
      final short = cs(1280, 424);
      expect(short.cover, isFalse);
      expect(short.showTitle, isTrue);
      expect(short.lyricsWidth, 760);
      expect(short.titleWidth, 760);
      expect(cs(1280, 456).cover, isFalse); // cs 232
      expect(cs(1280, 464).cover, isTrue); // cs exactly 240
    });

    test('header mode narrows to the stage: 680 -> width 584', () {
      final g = cs(680, 744);
      expect(g.cover, isFalse);
      expect(g.lyricsWidth, 584);
      expect(g.titleWidth, 584);
    });

    test('1399 / 1400 switches the type and the cover rule', () {
      final a = cs(1399, 744);
      final b = cs(1400, 744);
      expect((a.currentSize, a.lineSize, a.gap), (36, 24, 16));
      expect((b.currentSize, b.lineSize, b.gap), (44, 30, 20));
    });

    test('sweep w 912..2600 x h 544/744/1024 keeps its invariants', () {
      var checked = 0;
      for (final h in const <double>[544, 744, 1024]) {
        for (var w = 912.0; w <= 2600; w += 8) {
          final g = cs(w, h);
          final reason = '$w x $h';
          final rest = desktopStageRestCoverRect(Size(w, h));
          expect(g.cover, isTrue, reason: reason);
          expect(g.coverRect.width % 8, 0, reason: reason);
          expect(g.coverRect.width, greaterThanOrEqualTo(240), reason: reason);
          expect(
            g.lyricsLeft + g.lyricsWidth,
            lessThanOrEqualTo(w - 48),
            reason: reason,
          );
          // Title block (20 + 62 + 8 + 32) clears the strip by 16.
          expect(
            g.coverRect.bottom + 122,
            lessThanOrEqualTo(h - 72 - 16),
            reason: reason,
          );
          expect(g.coverRect.left, rest.left, reason: reason);
          if (w < 1400) expect(g.coverRect.top, rest.top, reason: reason);
          checked++;
        }
      }
      expect(checked, 3 * 212);
    });
  });

  group('desktopLyricsGeometry Immersive', () {
    DesktopLyricsGeometry im(double w, double h) =>
        desktopLyricsGeometry(Size(w, h), immersive: true, strip: 80);

    test('1040x744: edge 48, measure 880, 44/54', () {
      final g = im(1040, 744);
      expect(g.cover, isFalse);
      expect(g.showTitle, isFalse);
      expect((g.lyricsLeft, g.lyricsWidth), (48, 880));
      expect((g.lyricsTop, g.lyricsBottom), (24, 664));
      expect(
        (g.currentSize, g.currentHeight, g.lineSize, g.lineHeight, g.gap),
        (44, 54, 28, 38, 16),
      );
      expect(g.followAlignment, 0.4);
    });

    test('1680x1024: edge 96, measure 1120, 60/70', () {
      final g = im(1680, 1024);
      expect((g.lyricsLeft, g.lyricsWidth), (96, 1120));
      expect(
        (g.currentSize, g.currentHeight, g.lineSize, g.lineHeight, g.gap),
        (60, 70, 36, 48, 24),
      );
    });

    test('760 is small: width 640, 34/44', () {
      final g = im(760, 744);
      expect(g.lyricsWidth, 640);
      expect(
        (g.currentSize, g.currentHeight, g.lineSize, g.lineHeight, g.gap),
        (34, 44, 24, 34, 16),
      );
    });

    test('799 / 800 and 1399 / 1400 are the switch points', () {
      expect(im(799, 744).lyricsWidth, 640);
      expect(im(800, 744).lyricsWidth, 704);
      final a = im(1399, 744);
      final b = im(1400, 744);
      expect((a.lyricsLeft, a.lyricsWidth, a.currentSize), (48, 880, 44));
      expect((b.lyricsLeft, b.lyricsWidth, b.currentSize), (96, 1120, 60));
    });
  });
}
