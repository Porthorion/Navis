import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/render/resample.dart';

import 'dsp_test_util.dart';

void main() {
  test('ratio 1:1 returns the input list itself', () {
    final x = sine(1000, 48000, 1000);
    expect(
      identical(resample(x, channels: 1, fromRate: 48000, toRate: 48000), x),
      isTrue,
    );
  });

  test('output length follows the ratio', () {
    final x = Float64List(44100 * 2);
    final y = resample(x, channels: 2, fromRate: 44100, toRate: 48000);
    expect(y.length, 48000 * 2);
    expect(
      resample(
        x,
        channels: 2,
        fromRate: 44100,
        toRate: 48000,
        outFrames: 10,
      ).length,
      20,
    );
  });

  final pairs = {
    '44.1->48': (44100, 48000),
    '48->44.1': (48000, 44100),
    '96->48': (96000, 48000),
  };
  for (final e in pairs.entries) {
    final (rin, rout) = e.value;
    test('passband is flat within +-0.1 dB: ${e.key}', () {
      for (final hz in [1000.0, 10000.0, 16000.0, 20000.0]) {
        final y = resample(
          sine(hz, rin, rin, amp: 1),
          channels: 1,
          fromRate: rin,
          toRate: rout,
        );
        final level = db(binAmp(y, rout, hz, rout ~/ 10, rout * 9 ~/ 10));
        debugPrint(
          'passband ${e.key} ${hz ~/ 1000} kHz: ${level.toStringAsFixed(4)} dB',
        );
        expect(level.abs(), lessThan(0.1), reason: '$hz Hz: $level dB');
      }
    });
  }

  test('aliasing: 23 kHz at 48->44.1 and 30 kHz at 96->48 are <= -90 dBFS', () {
    final a = resample(
      sine(23000, 48000, 48000, amp: 1),
      channels: 1,
      fromRate: 48000,
      toRate: 44100,
    );
    final alias1 = db(binAmp(a, 44100, 44100 - 23000, 4410, 39690));
    debugPrint('alias 23k@48->44.1: ${alias1.toStringAsFixed(1)} dBFS');
    expect(alias1, lessThanOrEqualTo(-90));
    final b = resample(
      sine(30000, 96000, 96000, amp: 1),
      channels: 1,
      fromRate: 96000,
      toRate: 48000,
    );
    final alias2 = db(binAmp(b, 48000, 48000 - 30000, 4800, 43200));
    debugPrint('alias 30k@96->48: ${alias2.toStringAsFixed(1)} dBFS');
    expect(alias2, lessThanOrEqualTo(-90));
    // The image of a 20 kHz tone at 44.1->48 (24.1 kHz) is gone as well.
    final c = resample(
      sine(20000, 44100, 44100, amp: 1),
      channels: 1,
      fromRate: 44100,
      toRate: 48000,
    );
    expect(db(binAmp(c, 48000, 44100 - 20000, 4800, 43200)), lessThan(-90));
  });

  test(
    'the filter delay is compensated: output k is the input at k / rate',
    () {
      final y = resample(
        sine(1000, 44100, 44100),
        channels: 1,
        fromRate: 44100,
        toRate: 48000,
      );
      var worst = 0.0;
      for (var k = 2000; k < 46000; k++) {
        final ideal = 0.5 * math.sin(2 * math.pi * 1000 * k / 48000);
        worst = math.max(worst, (y[k] - ideal).abs());
      }
      // Less than 1 sample of phase error would be 0.5 * 2*pi*1000/48000.
      expect(worst, lessThan(1e-4));
    },
  );

  test('channels stay interleaved and independent', () {
    final l = sine(1000, 44100, 8000);
    final r = sine(3000, 44100, 8000);
    final x = Float64List(16000);
    for (var i = 0; i < 8000; i++) {
      x[2 * i] = l[i];
      x[2 * i + 1] = r[i];
    }
    final y = resample(x, channels: 2, fromRate: 44100, toRate: 48000);
    final n = y.length ~/ 2;
    final ly = Float64List.fromList([for (var i = 0; i < n; i++) y[2 * i]]);
    final ry = Float64List.fromList([for (var i = 0; i < n; i++) y[2 * i + 1]]);
    expect(binAmp(ly, 48000, 1000, 1000, 8000), closeTo(0.5, 0.01));
    expect(db(binAmp(ly, 48000, 3000, 1000, 8000)), lessThan(-80));
    expect(binAmp(ry, 48000, 3000, 1000, 8000), closeTo(0.5, 0.01));
  });
}
