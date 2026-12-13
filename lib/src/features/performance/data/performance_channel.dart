import 'package:flutter/services.dart';
import 'package:navis/src/features/performance/domain/performance_mode.dart';

/// Performance calls on the shared `com.navis.app/device` channel. A missing
/// plugin (desktop, tests) or a platform error reads as "no signal" (null).
/// [getPowerState] is the exception: a missing plugin is rethrown so the
/// caller can tell "this platform has no signals" from a transient failure.
class PerformanceChannel {
  const new();

  static const MethodChannel _channel = MethodChannel('com.navis.app/device');

  Future<Map<Object?, Object?>?> _call(
    String method, [
    Object? arguments,
    bool rethrowMissing = false,
  ]) async {
    try {
      return await _channel.invokeMethod<Map<Object?, Object?>>(
        method,
        arguments,
      );
    } on MissingPluginException {
      if (rethrowMissing) rethrow;
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<DeviceProfile?> getPerformanceProfile() async {
    final map = await _call('getPerformanceProfile');
    return map == null ? null : DeviceProfile.fromMap(map);
  }

  /// Null on a platform error; throws [MissingPluginException] when the
  /// platform has no power signals at all (desktop, tests).
  Future<({ThermalLevel thermal, bool powerSave})?> getPowerState() async {
    final map = await _call('getPowerState', null, true);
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
