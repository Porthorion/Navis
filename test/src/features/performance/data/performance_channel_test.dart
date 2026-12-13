import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/performance/data/performance_channel.dart';
import 'package:navis/src/features/performance/domain/performance_mode.dart';

const _channel = MethodChannel('com.navis.app/device');

void _mock(Future<Object?>? Function(MethodCall call) handler) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, handler);
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = PerformanceChannel();

  test('a missing plugin (desktop, tests) reads as null', () async {
    expect(await channel.getPerformanceProfile(), isNull);
    await expectLater(
      channel.getPowerState(),
      throwsA(isA<MissingPluginException>()),
    );
    await channel.setRefreshRateCap(capped: true);
  });

  test('a platform error reads as null', () async {
    _mock((call) async => throw PlatformException(code: 'unavailable'));
    expect(await channel.getPerformanceProfile(), isNull);
    expect(await channel.getPowerState(), isNull);
    await channel.setRefreshRateCap(capped: false);
  });

  test('parses the profile and power state maps', () async {
    _mock((call) async {
      switch (call.method) {
        case 'getPerformanceProfile':
          return <String, Object?>{
            'isLowRamDevice': true,
            'totalMemBytes': 2000000000,
            'cores': 8,
            'sdkInt': 30,
          };
        case 'getPowerState':
          return <String, Object?>{'thermal': 'moderate', 'powerSave': true};
      }
      return null;
    });
    final profile = await channel.getPerformanceProfile();
    expect(profile?.isLowRamDevice, isTrue);
    expect(classifyDevice(profile), DeviceTier.weak);
    final power = await channel.getPowerState();
    expect(power?.thermal, ThermalLevel.moderate);
    expect(power?.powerSave, isTrue);
  });

  test('a wrong-typed profile map does not throw', () async {
    _mock((call) async => <String, Object?>{'isLowRamDevice': 1});
    final profile = await channel.getPerformanceProfile();
    expect(profile?.isLowRamDevice, isNull);
  });

  test('an unknown thermal name or missing keys are tolerated', () async {
    _mock((call) async => <String, Object?>{'thermal': 'bogus'});
    final power = await channel.getPowerState();
    expect(power?.thermal, ThermalLevel.none);
    expect(power?.powerSave, isFalse);
  });

  test('setRefreshRateCap sends the flag', () async {
    MethodCall? seen;
    _mock((call) async {
      seen = call;
      return null;
    });
    await channel.setRefreshRateCap(capped: true);
    expect(seen?.method, 'setRefreshRateCap');
    expect(seen?.arguments, <String, Object?>{'capped': true});
  });
}
