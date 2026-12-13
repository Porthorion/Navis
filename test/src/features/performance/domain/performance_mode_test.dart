import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/performance/domain/performance_mode.dart';

const _gib = 1024 * 1024 * 1024;

DeviceProfile _android({
  bool lowRam = false,
  double gib = 8,
  int cores = 8,
  int sdk = 34,
  int mpc = 0,
}) => DeviceProfile.fromMap(<Object?, Object?>{
  'isLowRamDevice': lowRam,
  'totalMemBytes': (gib * _gib).round(),
  'cores': cores,
  'sdkInt': sdk,
  'mediaPerformanceClass': mpc,
});

DeviceProfile _ios(double gib) => DeviceProfile.fromMap(<Object?, Object?>{
  'physicalMemoryBytes': (gib * _gib).round(),
  'cores': 6,
});

void main() {
  group('classifyDevice', () {
    test('null profile is capable', () {
      expect(classifyDevice(null), DeviceTier.capable);
    });

    test('Android signals', () {
      expect(classifyDevice(_android()), DeviceTier.capable);
      expect(classifyDevice(_android(lowRam: true)), DeviceTier.weak);
      expect(classifyDevice(_android(gib: 2.8)), DeviceTier.weak);
      expect(classifyDevice(_android(gib: 3.6)), DeviceTier.capable);
      expect(classifyDevice(_android(cores: 4)), DeviceTier.weak);
      expect(classifyDevice(_android(cores: 8)), DeviceTier.capable);
      expect(classifyDevice(_android(sdk: 27)), DeviceTier.weak);
      expect(classifyDevice(_android(sdk: 28)), DeviceTier.capable);
    });

    test(
      'boundaries: exactly 3.25 GiB is capable, cores 5 to 7 are capable',
      () {
        expect(classifyDevice(_android(gib: 3.25)), DeviceTier.capable);
        expect(classifyDevice(_android(gib: 3.24)), DeviceTier.weak);
        for (final cores in [5, 6, 7]) {
          expect(classifyDevice(_android(cores: cores)), DeviceTier.capable);
        }
        expect(classifyDevice(_android(cores: 4)), DeviceTier.weak);
        expect(classifyDevice(_ios(3.25)), DeviceTier.capable);
        expect(classifyDevice(_ios(3.24)), DeviceTier.weak);
      },
    );

    test('wrong-typed profile values parse to null instead of throwing', () {
      final profile = DeviceProfile.fromMap(const <Object?, Object?>{
        'isLowRamDevice': 1,
        'socModel': 7,
        'maxRefreshHz': 'fast',
        'totalMemBytes': 8589934592,
      });
      expect(profile.isLowRamDevice, isNull);
      expect(profile.model, isNull);
      expect(profile.maxRefreshHz, isNull);
      expect(classifyDevice(profile), DeviceTier.capable);
    });

    test('Android media performance class 31+ forces capable', () {
      expect(
        classifyDevice(_android(lowRam: true, gib: 2, cores: 2, mpc: 31)),
        DeviceTier.capable,
      );
      expect(classifyDevice(_android(gib: 2, mpc: 30)), DeviceTier.weak);
    });

    test('iOS is weak only under 3.25 GiB, and ProMotion is never weak', () {
      expect(classifyDevice(_ios(2.9)), DeviceTier.weak);
      expect(classifyDevice(_ios(3.8)), DeviceTier.capable);
      expect(
        classifyDevice(
          DeviceProfile.fromMap(const <Object?, Object?>{
            'physicalMemoryBytes': 2 * _gib,
            'maxRefreshHz': 120.0,
          }),
        ),
        DeviceTier.capable,
      );
    });

    test('missing keys are tolerated and judge nothing', () {
      expect(
        classifyDevice(DeviceProfile.fromMap(const <Object?, Object?>{})),
        DeviceTier.capable,
      );
      expect(
        classifyDevice(
          DeviceProfile.fromMap(const <Object?, Object?>{
            'cores': 4.0,
            'sdkInt': 'x',
          }),
        ),
        DeviceTier.weak,
      );
    });
  });

  group('tier verdict encoding', () {
    test('round-trips version and tier', () {
      expect(
        encodeTierVerdict(DeviceTier.capable),
        kPerformanceCheckVersion * 10,
      );
      expect(
        encodeTierVerdict(DeviceTier.weak),
        kPerformanceCheckVersion * 10 + 1,
      );
      expect(decodeTierVerdict(null), DeviceTier.capable);
      expect(decodeTierVerdict(11), DeviceTier.weak);
      expect(decodeTierVerdict(10), DeviceTier.capable);
      expect(decodeTierVerdict(99), DeviceTier.capable);
    });
  });

  group('PerformanceModeState', () {
    PerformanceModeState state(
      PerformanceModePreference preference, {
      DeviceTier tier = DeviceTier.capable,
      bool hot = false,
      bool powerSave = false,
    }) => PerformanceModeState(
      preference: preference,
      tier: tier,
      thermalHot: hot,
      powerSave: powerSave,
    );

    test('auto follows the signals in reason order', () {
      expect(state(PerformanceModePreference.auto).active, isFalse);
      expect(state(PerformanceModePreference.auto).reason, isNull);
      expect(
        state(PerformanceModePreference.auto, tier: DeviceTier.weak).reason,
        PerformanceModeReason.weakDevice,
      );
      expect(
        state(PerformanceModePreference.auto, hot: true).reason,
        PerformanceModeReason.thermal,
      );
      expect(
        state(PerformanceModePreference.auto, powerSave: true).reason,
        PerformanceModeReason.batterySaver,
      );
      expect(
        state(
          PerformanceModePreference.auto,
          tier: DeviceTier.weak,
          hot: true,
          powerSave: true,
        ).reason,
        PerformanceModeReason.weakDevice,
      );
    });

    test('off beats every signal, on beats a capable device', () {
      final off = state(
        PerformanceModePreference.off,
        tier: DeviceTier.weak,
        hot: true,
        powerSave: true,
      );
      expect(off.active, isFalse);
      expect(off.reason, isNull);
      final on = state(PerformanceModePreference.on);
      expect(on.active, isTrue);
      expect(on.reason, PerformanceModeReason.userOn);
    });
  });

  group('ThermalHysteresis', () {
    final t0 = DateTime(2026, 12, 13, 12);
    DateTime at(int seconds) => t0.add(Duration(seconds: seconds));

    test('goes hot at the threshold and not below it', () {
      final h = ThermalHysteresis(hotAt: ThermalLevel.moderate);
      expect(h.update(ThermalLevel.light, at(0)), isFalse);
      expect(h.update(ThermalLevel.moderate, at(1)), isTrue);
      final ios = ThermalHysteresis(hotAt: ThermalLevel.severe);
      expect(ios.update(ThermalLevel.moderate, at(0)), isFalse);
      expect(ios.update(ThermalLevel.severe, at(1)), isTrue);
    });

    test('stays hot 119 s after cooling and clears at 120 s', () {
      final h = ThermalHysteresis(hotAt: ThermalLevel.moderate)
        ..update(ThermalLevel.moderate, at(0));
      expect(h.update(ThermalLevel.none, at(10)), isTrue);
      expect(h.update(ThermalLevel.none, at(10 + 119)), isTrue);
      expect(h.update(ThermalLevel.light, at(10 + 120)), isFalse);
    });

    test('a flap restarts the window', () {
      final h = ThermalHysteresis(hotAt: ThermalLevel.moderate)
        ..update(ThermalLevel.moderate, at(0))
        ..update(ThermalLevel.none, at(10));
      expect(h.update(ThermalLevel.moderate, at(70)), isTrue);
      expect(h.update(ThermalLevel.none, at(80)), isTrue);
      expect(h.update(ThermalLevel.none, at(80 + 119)), isTrue);
      expect(h.update(ThermalLevel.none, at(80 + 120)), isFalse);
    });

    test('a status between light and the threshold does not count as cool', () {
      final h = ThermalHysteresis(hotAt: ThermalLevel.severe)
        ..update(ThermalLevel.severe, at(0))
        ..update(ThermalLevel.none, at(10));
      expect(h.update(ThermalLevel.moderate, at(100)), isTrue);
      expect(h.update(ThermalLevel.none, at(110)), isTrue);
      expect(h.update(ThermalLevel.none, at(110 + 120)), isFalse);
    });
  });
}
