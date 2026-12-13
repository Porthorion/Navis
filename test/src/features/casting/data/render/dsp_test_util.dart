import 'dart:math' as math;
import 'dart:typed_data';

/// A mono sine, [amp] of full scale, as float samples in [-1, 1).
Float64List sine(double hz, int rate, int frames, {double amp = 0.5}) {
  final x = Float64List(frames);
  for (var i = 0; i < frames; i++) {
    x[i] = amp * math.sin(2 * math.pi * hz * i / rate);
  }
  return x;
}

/// Amplitude (linear) of the [hz] component of [x] over `[from, to)`, Hann
/// windowed single-bin DFT.
double binAmp(Float64List x, int rate, double hz, int from, int to) {
  var re = 0.0;
  var im = 0.0;
  var wsum = 0.0;
  final n = to - from;
  for (var i = 0; i < n; i++) {
    final w = 0.5 - 0.5 * math.cos(2 * math.pi * i / (n - 1));
    final a = 2 * math.pi * hz * (from + i) / rate;
    re += x[from + i] * w * math.cos(a);
    im -= x[from + i] * w * math.sin(a);
    wsum += w;
  }
  return 2 * math.sqrt(re * re + im * im) / wsum;
}

double db(double linear) => 20 * math.log(math.max(linear, 1e-15)) / math.ln10;

/// Interleaved s16le of [x] (mono duplicated to [channels]).
Uint8List toS16(Float64List x, {int channels = 1}) {
  final b = ByteData(x.length * channels * 2);
  for (var i = 0; i < x.length; i++) {
    for (var c = 0; c < channels; c++) {
      b.setInt16(
        (i * channels + c) * 2,
        (x[i] * 32768).round().clamp(-32768, 32767),
        Endian.little,
      );
    }
  }
  return b.buffer.asUint8List();
}

Int16List s16Of(Uint8List b) => Int16List.sublistView(Uint8List.fromList(b));
