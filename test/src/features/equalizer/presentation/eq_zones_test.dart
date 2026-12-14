import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_zones.dart';

void main() {
  test('250 Hz ends Bass, 4 kHz starts Treble, and the spans tile 20-20k', () {
    expect(eqZoneSpans[EqZone.bass], (20, 250));
    expect(eqZoneSpans[EqZone.mids], (250, 4000));
    expect(eqZoneSpans[EqZone.treble], (4000, 20000));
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
