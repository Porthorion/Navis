import 'dart:math' as math;
import 'dart:typed_data';

/// Taps per output phase (at the lower of the two rates) and the cutoff as a
/// fraction of the lower Nyquist. The plan's 64 taps / 0.91 cut 20 kHz by
/// 5.4 dB; 96 taps / 0.96 with a beta 9 Kaiser window is flat to 20 kHz
/// (< 0.01 dB) and holds every alias and image <= -95 dBFS at 44.1/48/96 kHz.
const resampleTaps = 96;
const resampleCutoff = 0.96;
const _kaiserBeta = 9.0;

/// Rational polyphase windowed-sinc resampler for the incoming fade head
/// (interleaved float samples, [channels] wide). Output frame `n` is the
/// input signal at time `n / toRate` (the filter is evaluated at the exact
/// fractional position, so there is no group delay to undo). [outFrames]
/// defaults to `ceil(frames * toRate / fromRate)`; input outside [x] is
/// silence. Equal rates return [x] itself.
Float64List resample(
  Float64List x, {
  required int channels,
  required int fromRate,
  required int toRate,
  int? outFrames,
}) {
  if (fromRate == toRate) return x;
  final frames = x.length ~/ channels;
  final g = fromRate.gcd(toRate);
  final m = fromRate ~/ g;
  final l = toRate ~/ g; // output n sits at n * m / l
  if (l > 640) {
    throw ArgumentError('unsupported ratio $fromRate -> $toRate');
  }
  final outN = outFrames ?? (frames * l + m - 1) ~/ m;
  // Cutoff in cycles per input sample; downsampling widens the kernel.
  final fc = resampleCutoff * 0.5 * math.min(1.0, l / m);
  final hw = resampleTaps / 2 * math.max(1.0, m / l);
  final half = hw.ceil(); // taps per phase = 2 * half
  final width = 2 * half;
  final table = Float64List(l * width);
  final i0Beta = _i0(_kaiserBeta);
  for (var p = 0; p < l; p++) {
    var sum = 0.0;
    for (var k = 0; k < width; k++) {
      final t = p / l + half - 1 - k; // pos - j for j = q - half + 1 + k
      final r = t / hw;
      final w = r.abs() >= 1
          ? 0.0
          : _i0(_kaiserBeta * math.sqrt(1 - r * r)) / i0Beta;
      final a = 2 * fc * t * math.pi;
      final s = t == 0 ? 1.0 : math.sin(a) / a;
      final c = 2 * fc * s * w;
      table[p * width + k] = c;
      sum += c;
    }
    for (var k = 0; k < width; k++) {
      table[p * width + k] /= sum; // exact unity gain at DC in every phase
    }
  }
  final y = Float64List(outN * channels);
  for (var n = 0; n < outN; n++) {
    final q = n * m ~/ l;
    final p = n * m % l;
    final first = q - half + 1;
    final base = p * width;
    final inside = first >= 0 && first + width <= frames;
    for (var c = 0; c < channels; c++) {
      var acc = 0.0;
      if (inside) {
        var idx = first * channels + c;
        for (var k = 0; k < width; k++, idx += channels) {
          acc += x[idx] * table[base + k];
        }
      } else {
        for (var k = 0; k < width; k++) {
          final j = first + k;
          if (j >= 0 && j < frames) {
            acc += x[j * channels + c] * table[base + k];
          }
        }
      }
      y[n * channels + c] = acc;
    }
  }
  return y;
}

double _i0(double x) {
  var sum = 1.0;
  var term = 1.0;
  final q = x * x / 4;
  for (var k = 1; k < 60; k++) {
    term *= q / (k * k);
    sum += term;
    if (term < sum * 1e-17) break;
  }
  return sum;
}
