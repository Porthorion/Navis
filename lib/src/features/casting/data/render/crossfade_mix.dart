import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:navis/src/features/casting/data/render/resample.dart';

/// 16-bit little-endian interleaved PCM and its format, as read from a
/// canonical render WAV. The mixer never assumes a format: N's layout is the
/// composite's, the head is converted to it.
typedef PcmChunk = ({Uint8List pcm, int channels, int sampleRate});

/// The gain ramps of a fade over its progress `p` in [0, 1].
class CrossfadeCurve {
  const new({required this.gainIn, required this.gainOut});

  final double Function(double p) gainIn;
  final double Function(double p) gainOut;

  /// The sum is 1 everywhere (Android's starting assumption, until R3 measures
  /// ExoPlayer's `setVolume`).
  static const linear = CrossfadeCurve(gainIn: _lin, gainOut: _linOut);

  /// mpv's soft volume is cubic (`volume=50` is -18.06 dB, pinned against
  /// real mpv in the render spike), and the local desktop fade drives it
  /// linearly, so the audible law is p^3 / (1-p)^3; the sum never exceeds 1.
  static const cubic = CrossfadeCurve(gainIn: _cube, gainOut: _cubeOut);
}

double _lin(double p) => p;
double _linOut(double p) => 1 - p;
double _cube(double p) => p * p * p;
double _cubeOut(double p) => (1 - p) * (1 - p) * (1 - p);

/// Frames of a [seconds] fade at [rate]: `F_out = round(F x rate(N))` for
/// N's tail, `F_in = round(F x rate(N+1))` for N+1's head trim.
int crossfadeFrames(num seconds, int rate) => (seconds * rate).round();

typedef Resampler = Float64List Function(
  Float64List x, {
  required int channels,
  required int fromRate,
  required int toRate,
  int? outFrames,
});

/// Mixes N's last frames ([outTail]) with N+1's first frames ([inHead]) into
/// N's format: exactly as many frames as [outTail] has, N faded out and the
/// head faded in by [curve], summed in float and TPDF-dithered to 16 bit once.
/// A head of another rate is resampled to N's and must hold the fade's frames
/// plus the filter margin (`resampleTaps / 2 x max(1, fromRate / toRate)`,
/// ~50 to ~110 frames), else [ArgumentError]; a same-rate short head is
/// silence at the end. A channel mismatch is up-/downmixed to N's layout. Null
/// for a format the mix cannot take. Pure and synchronous: callers run it in an isolate
/// ([crossfadeMixIsolated]).
Uint8List? crossfadeMix(
  PcmChunk outTail,
  PcmChunk inHead, {
  CrossfadeCurve curve = CrossfadeCurve.cubic,
  bool dither = true,
  math.Random? random,
  Resampler resampler = resample,
}) {
  final ch = outTail.channels;
  bool usable(PcmChunk c) =>
      (c.channels == 1 || c.channels == 2) &&
      c.sampleRate > 0 &&
      c.pcm.length % (c.channels * 2) == 0;
  if (!usable(outTail) || !usable(inHead) || outTail.pcm.isEmpty) return null;
  final n = outTail.pcm.length ~/ (ch * 2);
  final a = ByteData.sublistView(outTail.pcm);
  var head = _toFloat(inHead.pcm);
  // Downmix before resampling (half the work); upmix is the cheap duplicate.
  if (inHead.channels == 2 && ch == 1) head = _downmix(head);
  final headCh = inHead.channels == 2 && ch == 1 ? 1 : inHead.channels;
  if (inHead.sampleRate != outTail.sampleRate) {
    // The filter reads taps/2 input frames past the last output position;
    // without them the last ~50 output frames (gain_in ~1) click.
    final ratio = inHead.sampleRate / outTail.sampleRate;
    final margin = (resampleTaps / 2 * math.max(1, ratio)).ceil();
    final required = (n * ratio).ceil() + margin;
    if (head.length ~/ headCh < required) {
      throw ArgumentError.value(
        inHead.pcm.length ~/ (inHead.channels * 2),
        'inHead',
        'a head of another rate needs >= $required frames (fade + $margin '
            'filter margin)',
      );
    }
    head = resampler(
      head,
      channels: headCh,
      fromRate: inHead.sampleRate,
      toRate: outTail.sampleRate,
      outFrames: n,
    );
  }
  final headFrames = head.length ~/ headCh;
  final rnd = random ?? math.Random();
  final out = Uint8List(n * ch * 2);
  final o = ByteData.sublistView(out);
  for (var i = 0; i < n; i++) {
    final p = n > 1 ? i / (n - 1) : 0.5;
    final gi = curve.gainIn(p);
    final go = curve.gainOut(p);
    for (var c = 0; c < ch; c++) {
      final hs = i < headFrames
          ? head[i * headCh + (headCh == 1 ? 0 : c)]
          : 0.0;
      final v = a.getInt16((i * ch + c) * 2, Endian.little) * go + hs * gi;
      final d = dither ? rnd.nextDouble() - rnd.nextDouble() : 0.0;
      o.setInt16(
        (i * ch + c) * 2,
        (v + d).round().clamp(-32768, 32767),
        Endian.little,
      );
    }
  }
  return out;
}

/// [crossfadeMix] off the calling isolate (a 12 s transition is ~1 M
/// samples, plus the resampler when the rates differ).
Future<Uint8List?> crossfadeMixIsolated(
  PcmChunk outTail,
  PcmChunk inHead, {
  CrossfadeCurve curve = CrossfadeCurve.cubic,
  bool dither = true,
}) => Isolate.run(
  () => crossfadeMix(outTail, inHead, curve: curve, dither: dither),
);

/// Float samples in s16 units (not normalised), so a bit-exact head stays so.
Float64List _toFloat(Uint8List pcm) {
  final b = ByteData.sublistView(pcm);
  final x = Float64List(pcm.length ~/ 2);
  for (var i = 0; i < x.length; i++) {
    x[i] = b.getInt16(i * 2, Endian.little).toDouble();
  }
  return x;
}

Float64List _downmix(Float64List st) {
  final m = Float64List(st.length ~/ 2);
  for (var i = 0; i < m.length; i++) {
    m[i] = (st[2 * i] + st[2 * i + 1]) / 2;
  }
  return m;
}
