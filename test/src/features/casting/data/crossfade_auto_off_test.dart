import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/crossfade_auto_off.dart';

void main() {
  test('12 misses in a block of 20 trip once, 11 do not', () {
    final off = CrossfadeAutoOff();
    final trips = [
      for (var i = 0; i < 20; i++) off.boundary(landedOnT: i >= 12),
    ];
    expect(trips.where((t) => t), hasLength(1));
    expect(trips.last, isTrue, reason: 'evaluated at the end of the block');
    final calm = CrossfadeAutoOff();
    expect([
      for (var i = 0; i < 20; i++) calm.boundary(landedOnT: i >= 11),
    ], everyElement(isFalse));
  });

  test('blocks do not overlap: 11 + 11 misses over two blocks never trip', () {
    final off = CrossfadeAutoOff();
    final results = <bool>[
      for (var b = 0; b < 2; b++)
        for (var i = 0; i < 20; i++) off.boundary(landedOnT: i >= 11),
    ];
    expect(results, everyElement(isFalse));
  });

  test('stalls trip only at >= 3 paced stalls and >= 3x the unpaced rate', () {
    final off = CrossfadeAutoOff(unpacedStallsPerStart: 0.1);
    for (var i = 0; i < 20; i++) {
      off.start(paced: true);
    }
    expect(off.stall(paced: true), isFalse);
    expect(off.stall(paced: true), isFalse);
    expect(off.stall(paced: false), isFalse, reason: 'unpaced never counts');
    expect(off.stall(paced: true), isFalse, reason: '3/20 = 0.15 < 0.3');
    for (var i = 0; i < 3; i++) {
      off.stall(paced: true);
    }
    expect(off.stall(paced: true), isTrue, reason: '7/20 >= 0.3');
  });
}
