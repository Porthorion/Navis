import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';

void main() {
  test('above 48 kHz the render converts the rate with the tuned swr line', () {
    expect(
      renderTailFilter(inRate: 96000, outRate: 48000),
      'aresample=out_sample_rate=48000:filter_size=64:cutoff=0.91:'
      'osf=s16:dither_method=triangular',
    );
    expect(
      renderTailFilter(inRate: 192000, outRate: 48000),
      contains('filter_size=64:cutoff=0.91'),
    );
  });

  test('at or below 48 kHz the rate is left alone', () {
    for (final r in [44100, 48000]) {
      expect(
        renderTailFilter(inRate: r, outRate: r),
        'aresample=osf=s16:dither_method=triangular',
      );
    }
  });
}
