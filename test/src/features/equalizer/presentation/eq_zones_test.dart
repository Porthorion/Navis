import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_zones.dart';

void main() {
  test('250 Hz is Bass, 4 kHz is Treble, 1 kHz is Mids', () {
    expect(eqZoneOf(250), EqZone.bass);
    expect(eqZoneOf(63), EqZone.bass);
    expect(eqZoneOf(251), EqZone.mids);
    expect(eqZoneOf(1000), EqZone.mids);
    expect(eqZoneOf(3999), EqZone.mids);
    expect(eqZoneOf(4000), EqZone.treble);
    expect(eqZoneOf(16000), EqZone.treble);
  });

  test('a +6 dB low shelf at 100 Hz lifts Bass and leaves Treble flat', () {
    final means = eqZoneMeans(
      EqConfiguration(
        mode: EqMode.advanced,
        filters: const [
          EqFilter(
            type: EqFilterType.lowShelf,
            frequencyHz: 100,
            gainDb: 6,
            q: .7,
          ),
        ],
      ),
    )!;
    expect(means[EqZone.bass], greaterThan(3));
    expect(means[EqZone.treble]!.abs(), lessThan(.05));
    expect(means[EqZone.mids], inInclusiveRange(0, means[EqZone.bass]!));
  });

  test('a flat curve is zero everywhere', () {
    final means = eqZoneMeans(EqConfiguration.flat())!;
    for (final zone in EqZone.values) {
      expect(means[zone]!.abs(), lessThan(1e-9));
    }
  });

  test('an invalid configuration or sample rate gives null, not a throw', () {
    expect(eqZoneMeans(EqConfiguration.flat(), sampleRate: 10), isNull);
    expect(
      eqZoneMeans(
        EqConfiguration(
          mode: EqMode.advanced,
          filters: const [EqFilter(frequencyHz: -5, gainDb: 3, q: 1)],
        ),
      ),
      isNull,
    );
  });
}
