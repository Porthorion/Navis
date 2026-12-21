import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/player/data/waveform/waveform_peaks.dart';
import 'package:navis/src/theme/caption_tint.dart';

/// Bar width over bar pitch (0.68: 4.4 dp bar, 2.1 dp gap at 312 dp, 48 bars).
const double _kBarFill = 0.68;

/// Bars on a phone row and on a tablet or desktop row: a fixed count, so the
/// shape is the same at every width and the bars simply scale.
const int kWaveformBarsPhone = 48;
const int kWaveformBarsWide = 64;

/// Appear animation: bar x starts at x * 224 ms and rises for 336 ms, 560 ms
/// in all; a cross-fade of 200 ms under reduced motion (`MotionPolicy`).
const double _kStartSpread = 0.4;

/// How far bar [xFrac] (0 left .. 1 right) has risen at [reveal] (0..1):
/// staggered left to right, ease-out cubic.
double waveformBarRise(double reveal, double xFrac) =>
    Curves.easeOutCubic.transform(
      ((reveal - xFrac * _kStartSpread) / (1 - _kStartSpread)).clamp(0, 1),
    );

/// The waveform seek bar's track: the plain line (via [line], so the buffered
/// tint stays the line phase's) until [peaks] exist, then the chosen style as
/// [bars] bars, appearing by [reveal] (0..1): staggered left to right (in
/// reading direction), or a plain cross-fade when [stagger] is off.
///
/// Only the track and thumb shapes change; [Slider] keeps gestures, keyboard
/// and semantics. The row height comes from the overlay, not from here.
@immutable
class WaveformTrackShape extends SliderTrackShape {
  const new({
    required this.line,
    required this.peaks,
    required this.style,
    this.bars = kWaveformBarsPhone,
    this.reveal = 1,
    this.stagger = true,
    this.background,
  });

  final SliderTrackShape line;
  final WaveformPeaks? peaks;

  /// `bars`, `mirrored` or `smooth`.
  final String style;
  final int bars;
  final double reveal;
  final bool stagger;

  /// The opaque colour behind the bars, when it is known. The unplayed colour
  /// is then lifted or lowered (see [colorWithMinContrast]) until the bars
  /// show at [kNonTextMinContrast] against it; the played colour is as given.
  final Color? background;

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) => line.getPreferredRect(
    parentBox: parentBox,
    offset: offset,
    sliderTheme: sliderTheme,
    isEnabled: isEnabled,
    isDiscrete: isDiscrete,
  );

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    final peaks = this.peaks;
    if (peaks == null || reveal < 1) {
      // The line fades out as the bars arrive, so nothing pops at the end.
      final keep = peaks == null ? 1.0 : 1 - reveal;
      Color? fade(Color? c) => c?.withValues(alpha: c.a * keep);
      line.paint(
        context,
        offset,
        parentBox: parentBox,
        sliderTheme: sliderTheme.copyWith(
          activeTrackColor: fade(sliderTheme.activeTrackColor),
          inactiveTrackColor: fade(sliderTheme.inactiveTrackColor),
          secondaryActiveTrackColor: fade(
            sliderTheme.secondaryActiveTrackColor,
          ),
          disabledActiveTrackColor: fade(sliderTheme.disabledActiveTrackColor),
          disabledInactiveTrackColor: fade(
            sliderTheme.disabledInactiveTrackColor,
          ),
          disabledSecondaryActiveTrackColor: fade(
            sliderTheme.disabledSecondaryActiveTrackColor,
          ),
        ),
        enableAnimation: enableAnimation,
        thumbCenter: thumbCenter,
        secondaryOffset: secondaryOffset,
        isEnabled: isEnabled,
        isDiscrete: isDiscrete,
        textDirection: textDirection,
      );
    }
    if (peaks == null || reveal <= 0) return;
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final canvas = context.canvas;
    final rtl = textDirection == TextDirection.rtl;
    // Everything below is laid out left to right; RTL mirrors the canvas.
    final played = rtl
        ? rect.left + rect.right - thumbCenter.dx
        : thumbCenter.dx;
    canvas.save();
    if (rtl) {
      canvas
        ..translate(rect.left + rect.right, 0)
        ..scale(-1, 1);
    }
    final active = sliderTheme.activeTrackColor!;
    final background = this.background;
    final inactive = background == null
        ? sliderTheme.inactiveTrackColor!
        : _inactiveFor(sliderTheme.inactiveTrackColor!, background);
    final mid = rect.center.dy;
    final lineH = rect.height;
    final maxHalf = (parentBox.size.height - 6) / 2;
    final smooth = style == 'smooth';
    final mirrored = style == 'mirrored';
    final n = bars;
    final pitch = rect.width / n;
    final values = _values(peaks, n, smooth: smooth);
    // Each bar eases from the line to its height; without the stagger all
    // bars are full height and the whole waveform fades in.
    double rise(double xFrac) => stagger ? waveformBarRise(reveal, xFrac) : 1;
    final fade = stagger ? 1.0 : reveal;
    final main = Path();
    final reflection = Path();
    if (smooth) {
      final tops = <Offset>[];
      final bottoms = <Offset>[];
      for (var j = 0; j <= n + 1; j++) {
        final x = j == 0
            ? rect.left
            : j == n + 1
            ? rect.right
            : rect.left + (j - 0.5) * pitch;
        final v = values[(j - 1).clamp(0, n - 1)];
        final half = _lerp(
          lineH / 2,
          math.max(1.5, v * maxHalf),
          rise((x - rect.left) / rect.width),
        );
        tops.add(Offset(x, mid - half));
        bottoms.add(Offset(x, mid + half));
      }
      _curve(main, tops, first: true);
      _curve(main, bottoms.reversed.toList(), first: false);
      main.close();
    } else {
      final bar = pitch * _kBarFill;
      for (var i = 0; i < n; i++) {
        final e = rise(n == 1 ? 0 : i / (n - 1));
        final w = _lerp(pitch, bar, e);
        final x = rect.left + i * pitch + (pitch - w) / 2;
        final r = Radius.circular(w / 2 * e);
        if (mirrored) {
          // Rises from a baseline at 58 % of the row, a 40 % reflection below.
          final h = parentBox.size.height;
          final base = mid - h / 2 + h * 0.58;
          final up = _lerp(
            lineH / 2,
            math.max(bar / 2, values[i] * (h * 0.58 - 3)),
            e,
          );
          final down = _lerp(
            lineH / 2,
            math.max(1, values[i] * (h * 0.42 - 3) * 0.62),
            e,
          );
          main.addRRect(
            RRect.fromLTRBAndCorners(
              x,
              base - up,
              x + w,
              base,
              topLeft: r,
              topRight: r,
            ),
          );
          reflection.addRRect(
            RRect.fromLTRBAndCorners(
              x,
              base + 1.6 * e,
              x + w,
              base + 1.6 * e + down,
              bottomLeft: r,
              bottomRight: r,
            ),
          );
        } else {
          final half = _lerp(
            lineH / 2,
            math.max(bar / 2, values[i] * maxHalf),
            e,
          );
          main.addRRect(
            RRect.fromLTRBR(
              x,
              mid - half,
              x + w,
              mid + half,
              Radius.circular(math.min(w / 2, half)),
            ),
          );
        }
      }
    }
    final split = played.clamp(rect.left, rect.right);
    void fill(Path path, double alpha) {
      // The bar under the playhead is split at the exact x.
      for (final (from, to, color) in [
        (rect.left, split, active),
        (split, rect.right, inactive),
      ]) {
        canvas
          ..save()
          ..clipRect(Rect.fromLTRB(from, mid - 1000, to, mid + 1000))
          ..drawPath(
            path,
            Paint()..color = color.withValues(alpha: color.a * alpha),
          )
          ..restore();
      }
    }

    fill(main, fade);
    if (mirrored) fill(reflection, 0.4 * fade);
    canvas.restore();
  }

  @override
  bool operator ==(Object other) =>
      other is WaveformTrackShape &&
      other.line == line &&
      other.peaks == peaks &&
      other.style == style &&
      other.bars == bars &&
      other.reveal == reveal &&
      other.stagger == stagger &&
      other.background == background;

  @override
  int get hashCode =>
      Object.hash(line, peaks, style, bars, reveal, stagger, background);
}

double _lerp(double a, double b, double t) => a + (b - a) * t;

void _curve(Path path, List<Offset> pts, {required bool first}) {
  if (first) {
    path.moveTo(pts.first.dx, pts.first.dy);
  } else {
    path.lineTo(pts.first.dx, pts.first.dy);
  }
  for (var j = 1; j < pts.length - 1; j++) {
    path.quadraticBezierTo(
      pts[j].dx,
      pts[j].dy,
      (pts[j].dx + pts[j + 1].dx) / 2,
      (pts[j].dy + pts[j + 1].dy) / 2,
    );
  }
  path.lineTo(pts.last.dx, pts.last.dy);
}

// ponytail: one-entry cache; the shape is rebuilt every position tick, the
// bar values only change with the peaks or the width.
WaveformPeaks? _cachedPeaks;
int _cachedBars = 0;
bool _cachedSmooth = false;
List<double> _cachedValues = const [];

List<double> _values(WaveformPeaks peaks, int bars, {required bool smooth}) {
  if (identical(peaks, _cachedPeaks) &&
      bars == _cachedBars &&
      smooth == _cachedSmooth) {
    return _cachedValues;
  }
  var v = peaks.barHeights(bars);
  if (smooth) {
    for (var pass = 0; pass < 2; pass++) {
      final src = v;
      v = [
        for (var i = 0; i < src.length; i++)
          (src[i == 0 ? 0 : i - 1]) * 0.25 +
              src[i] * 0.5 +
              src[i == src.length - 1 ? i : i + 1] * 0.25,
      ];
    }
  }
  _cachedPeaks = peaks;
  _cachedBars = bars;
  _cachedSmooth = smooth;
  return _cachedValues = v;
}

/// The thumb of a waveform bar with the handle on: a 3.5 dp playhead the
/// height of the row with a [outline] ring so it separates from the bars.
/// [appear] (0..1) morphs it in: 40 % of the height on the plain line, full
/// height as the waveform arrives.
@immutable
class PlayheadThumbShape extends SliderComponentShape {
  const new({required this.height, required this.outline, this.appear = 1});

  final double height;
  final Color outline;
  final double appear;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => Size(3.5, height);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final tall = _lerp(0.4, 1, Curves.easeOutCubic.transform(appear));
    RRect pill(double grow) => RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: center,
        width: 3.5 + grow * 2,
        height: (height - 2) * tall + grow * 2,
      ),
      Radius.circular((3.5 + grow * 2) / 2),
    );
    canvas
      ..drawRRect(pill(1.25), Paint()..color = outline)
      ..drawRRect(
        pill(0),
        Paint()
          ..color =
              sliderTheme.thumbColor ?? sliderTheme.activeTrackColor ?? outline,
      );
  }
}

/// Reserves the row's height and paints nothing: a waveform row has no touch
/// ripple, but the slider still sizes itself to its overlay.
@immutable
class RowHeightOverlayShape extends SliderComponentShape {
  const new(this.height);

  final double height;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size(height, height);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {}
}

// The shape repaints every playhead tick; the contrast search costs ~100 µs,
// so remember the last (colour, background) answer.
(Color, Color, Color)? _inactiveCache;
Color _inactiveFor(Color inactive, Color background) {
  final cached = _inactiveCache;
  if (cached != null && cached.$1 == inactive && cached.$2 == background) {
    return cached.$3;
  }
  final result = colorWithMinContrast(
    inactive,
    background,
    kNonTextMinContrast,
  );
  _inactiveCache = (inactive, background, result);
  return result;
}
