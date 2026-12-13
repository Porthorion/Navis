import 'package:flutter/services.dart';
import 'package:navis/src/features/performance/domain/performance_mode.dart';

/// Performance calls on the shared `com.navis.app/device` channel. A missing
/// plugin (desktop, tests) or a platform error reads as "no signal" (null).
class PerformanceChannel {
  const new();

  static const MethodChannel _channel = MethodChannel('com.navis.app/device');

  Future<Map<Object?, Object?>?> _call(
    String method, [
    Object? arguments,
  ]) async {
    try {
      return await _channel.invokeMethod<Map<Object?, Object?>>(
        method,
        arguments,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<DeviceProfile?> getPerformanceProfile() async {
    final map = await _call('getPerformanceProfile');
    return map == null ? null : DeviceProfile.fromMap(map);
  }

  Future<({ThermalLevel thermal, bool powerSave})?> getPowerState() async {
    final map = await _call('getPowerState');
    if (map == null) return null;
    return (
      thermal: ThermalLevel.parse(map['thermal']),
      powerSave: map['powerSave'] == true,
    );
  }

  /// Android only: caps the display at 60 Hz (a no-op elsewhere).
  Future<void> setRefreshRateCap({required bool capped}) =>
      _call('setRefreshRateCap', <String, Object?>{'capped': capped});
}
