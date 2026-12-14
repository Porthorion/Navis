import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/render/crossfade_mix.dart';
import 'package:navis/src/features/casting/data/render/resample.dart';

import 'dsp_test_util.dart';

PcmChunk chunk(Float64List x, int rate, {int channels = 1}) =>
    (pcm: toS16(x, channels: channels), channels: channels, sampleRate: rate);

/// Only the head survives: gain_out 0, gain_in 1 (test-only curve).
const headOnly = CrossfadeCurve(gainIn: _one, gainOut: _zero);
double _one(double p) => 1;
double _zero(double p) => 0;

void main() {
  group('frame mapping', () {
    test('F_out / F_in = round(F x rate) at 44.1/48/88.2/96', () {
      expect(crossfadeFrames(5, 44100), 220500);
      expect(crossfadeFrames(5, 48000), 240000);
      expect(crossfadeFrames(12, 44100), 529200);
      expect(crossfadeFrames(3, 88200), 264600);
      expect(crossfadeFrames(3, 96000), 288000);
      expect(crossfadeFrames(2.5, 44100), 110250);
      expect(crossfadeFrames(0.3333, 44100), 14699); // 14698.53 rounds up
    });
  });

  group('curves', () {
    test('linear sums to 1, cubic (mpv volume law) never exceeds 1', () {
      for (var i = 0; i <= 100; i++) {
        final p = i / 100;
        expect(
          CrossfadeCurve.linear.gainIn(p) + CrossfadeCurve.linear.gainOut(p),
          closeTo(1, 1e-12),
        );
        expect(
          CrossfadeCurve.cubic.gainIn(p) + CrossfadeCurve.cubic.gainOut(p),
          lessThanOrEqualTo(1 + 1e-12),
        );
      }
      // mpv `volume=50` is -18.06 dB (pinned against real mpv in the spike).
      expect(db(CrossfadeCurve.cubic.gainIn(0.5)), closeTo(-18.06, 0.01));
    });
  });

  group('mix', () {
    test('two tones equal the reference curve within 1 LSB (+ dither)', () {
      const n = 4410;
      final a = sine(440, 44100, n, amp: 0.4);
      final b = sine(1000, 44100, n, amp: 0.4);
      final aq = chunk(a, 44100);
      final bq = chunk(b, 44100);
      final ai = s16Of(aq.pcm);
      final bi = s16Of(bq.pcm);
      final plain = s16Of(
        crossfadeMix(aq, bq, curve: CrossfadeCurve.linear, dither: false)!,
      );
      final dithered = s16Of(
        crossfadeMix(
          aq,
          bq,
          curve: CrossfadeCurve.linear,
          random: math.Random(1),
        )!,
      );
      for (var i = 0; i < n; i++) {
        final p = i / (n - 1);
        final ref = ai[i] * (1 - p) + bi[i] * p;
        expect((plain[i] - ref).abs(), lessThanOrEqualTo(0.5 + 1e-9));
        expect((dithered[i] - ref).abs(), lessThan(1.5 + 1e-9));
      }
    });

    test('the sum never clips', () {
      const n = 2000;
      final full = Float64List.fromList(List.filled(n, 0.99999));
      final low = Float64List.fromList(List.filled(n, -1));
      final out = s16Of(
        crossfadeMix(
          chunk(full, 48000, channels: 2),
          chunk(full, 48000, channels: 2),
          curve: CrossfadeCurve.linear,
          random: math.Random(2),
        )!,
      );
      expect(out.every((s) => s > 32000), isTrue); // no wrap-around
      final neg = s16Of(
        crossfadeMix(
          chunk(low, 48000),
          chunk(low, 48000),
          curve: CrossfadeCurve.linear,
          random: math.Random(2),
        )!,
      );
      expect(neg.every((s) => s < -32000), isTrue);
    });

    test('dither is applied once (single TPDF + rounding variance)', () {
      const n = 100000;
      final a = Float64List.fromList(List.filled(n, 0.1234567));
      final out = s16Of(
        crossfadeMix(
          chunk(a, 48000),
          chunk(Float64List(n), 48000),
          curve: CrossfadeCurve.linear,
          random: math.Random(3),
        )!,
      );
      final src = s16Of(chunk(a, 48000).pcm);
      var sum = 0.0;
      var sq = 0.0;
      for (var i = 0; i < n; i++) {
        final p = i / (n - 1);
        final e = out[i] - src[i] * (1 - p);
        sum += e;
        sq += e * e;
      }
      final mean = sum / n;
      final variance = sq / n - mean * mean;
      // TPDF (2 x 1/12) + final rounding (1/12) = 0.25; twice would be ~0.42.
      expect(mean.abs(), lessThan(0.02));
      expect(variance, closeTo(0.25, 0.03));
    });

    test(
      'equal rates bypass the resampler; the head enters the sum exactly',
      () {
        const n = 3000;
        final head = chunk(sine(1000, 44100, n), 44100);
        final out = crossfadeMix(
          chunk(sine(300, 44100, n), 44100),
          head,
          curve: headOnly,
          dither: false,
          resampler: (_, {channels = 1, fromRate = 0, toRate = 0, outFrames}) =>
              fail('resampler must not run'),
        )!;
        expect(out, head.pcm);
      },
    );

    test('a different rate runs the resampler once on the head only', () {
      var calls = 0;
      final head = chunk(sine(1000, 48000, 5000), 48000);
      final out = crossfadeMix(
        chunk(Float64List(4000), 44100),
        head,
        curve: headOnly,
        dither: false,
        resampler:
            (
              x, {
              required channels,
              required fromRate,
              required toRate,
              outFrames,
            }) {
              calls++;
              expect(
                (channels, fromRate, toRate, outFrames),
                (1, 48000, 44100, 4000),
              );
              return resample(
                x,
                channels: channels,
                fromRate: fromRate,
                toRate: toRate,
                outFrames: outFrames,
              );
            },
      )!;
      expect(calls, 1);
      expect(out.length, 4000 * 2); // N's layout and length
    });

    test('phase at the switch: 44.1 kHz N into a 48 kHz head', () {
      // 1 kHz continues across the junction: the head (48 kHz native, resampled
      // to N's 44.1 kHz) must land on the same sine as the tone's own samples.
      const fOut = 22050;
      const fIn = 24000; // 0.5 s fade
      final head = chunk(sine(1000, 48000, fIn + 200), 48000);
      final mixed = s16Of(
        crossfadeMix(
          chunk(Float64List(fOut), 44100),
          head,
          curve: headOnly,
          dither: false,
        )!,
      );
      var worst = 0.0;
      for (var k = 100; k < fOut; k++) {
        final ideal = 0.5 * 32768 * math.sin(2 * math.pi * 1000 * k / 44100);
        worst = math.max(worst, (mixed[k] - ideal).abs());
      }
      expect(worst, lessThan(4)); // LSB: far under a sample of phase error
      // T's first native sample (frame fIn at 48 kHz = 0.5 s) continues the
      // sine one 44.1 kHz sample after the head's last frame: no step.
      final last = mixed[fOut - 1].toDouble();
      final tFirst = 0.5 * 32768 * math.sin(2 * math.pi * 1000 * fIn / 48000);
      const maxSlope = 0.5 * 32768 * 2 * math.pi * 1000 / 44100;
      expect((tFirst - last).abs(), lessThan(maxSlope * 2));
    });

    test('mono head into stereo N is upmixed, stereo into mono downmixed', () {
      const n = 500;
      final x = sine(1000, 48000, n);
      final up = s16Of(
        crossfadeMix(
          chunk(Float64List(n), 48000, channels: 2),
          chunk(x, 48000),
          curve: headOnly,
          dither: false,
        )!,
      );
      final xi = s16Of(toS16(x));
      for (var i = 0; i < n; i++) {
        expect(up[2 * i], xi[i]);
        expect(up[2 * i + 1], xi[i]);
      }
      final l = sine(1000, 48000, n);
      final r = sine(3000, 48000, n);
      final st = Uint8List(n * 4);
      final bd = ByteData.sublistView(st);
      for (var i = 0; i < n; i++) {
        bd.setInt16(4 * i, (l[i] * 32768).round(), Endian.little);
        bd.setInt16(4 * i + 2, (r[i] * 32768).round(), Endian.little);
      }
      final down = s16Of(
        crossfadeMix(
          chunk(Float64List(n), 48000),
          (pcm: st, channels: 2, sampleRate: 48000),
          curve: headOnly,
          dither: false,
        )!,
      );
      final si = s16Of(st);
      for (var i = 0; i < n; i++) {
        expect(down[i], closeTo((si[2 * i] + si[2 * i + 1]) / 2, 0.5 + 1e-9));
      }
    });

    test('unusable formats give null', () {
      final ok = chunk(Float64List(100), 48000);
      expect(
        crossfadeMix(ok, (pcm: Uint8List(3), channels: 1, sampleRate: 48000)),
        isNull,
      );
      expect(
        crossfadeMix(ok, (pcm: Uint8List(8), channels: 3, sampleRate: 48000)),
        isNull,
      );
      expect(
        crossfadeMix((pcm: Uint8List(0), channels: 1, sampleRate: 48000), ok),
        isNull,
      );
    });

    test('a head of another rate without the filter margin is refused', () {
      const n = 4000;
      final tail = chunk(Float64List(n), 44100);
      // Fade frames alone (4353) are not enough: 48 kHz needs 4354 + 53.
      expect(
        () => crossfadeMix(tail, chunk(sine(1000, 48000, 4400), 48000)),
        throwsArgumentError,
      );
      expect(
        () => crossfadeMix(tail, chunk(sine(1000, 48000, 4406), 48000)),
        throwsArgumentError,
      ); // required - 1
      expect(
        crossfadeMix(tail, chunk(sine(1000, 48000, 4407), 48000)),
        isNotNull,
      ); // required
      // 96 -> 48 reads twice the taps: 2 x 2000 + 96.
      final t48 = chunk(Float64List(2000), 48000);
      expect(
        () => crossfadeMix(t48, chunk(sine(1000, 96000, 4095), 96000)),
        throwsArgumentError,
      );
      expect(
        crossfadeMix(t48, chunk(sine(1000, 96000, 4096), 96000)),
        isNotNull,
      );
      // Same rate: a short head is still silence at the end.
      expect(
        crossfadeMix(tail, chunk(sine(1000, 44100, 100), 44100)),
        isNotNull,
      );
    });

    test('runs in an isolate with the same bytes', () async {
      final a = chunk(sine(440, 44100, 2000), 44100);
      final b = chunk(sine(1000, 44100, 2000), 44100);
      final direct = crossfadeMix(a, b, dither: false);
      expect(await crossfadeMixIsolated(a, b, dither: false), direct);
    });

    test('cost of a 12 s 44.1 -> 48 stereo transition', () {
      final out = chunk(sine(440, 44100, 529200), 44100, channels: 2);
      final head = chunk(sine(1000, 48000, 576000 + 200), 48000, channels: 2);
      final sw = Stopwatch()..start();
      final mixed = crossfadeMix(out, head)!;
      sw.stop();
      debugPrint(
        'mixer cost: 12 s 44.1->48 stereo = ${sw.elapsedMilliseconds} ms (JIT)',
      );
      expect(mixed.length, out.pcm.length);
    });
  });
}
