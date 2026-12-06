import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:navis/src/features/casting/data/cast_media_server_host.dart';
import 'package:navis/src/features/settings/data/battery_optimization_service.dart';
import 'package:navis/src/utils/app_logger.dart';

/// Holds the Android Wi-Fi lock (`WIFI_MODE_FULL_HIGH_PERF`, tag `navis:cast`)
/// and a CPU wake lock (`navis:cast`, taken and released with it) while a cast
/// session is open, so the radio and the polls keep serving the renderer with
/// the screen off. Does nothing off Android and never throws into the host.
class CastWifiLockKeepAlive extends CastSessionKeepAlive {
  CastWifiLockKeepAlive({bool? isAndroid})
    : _isAndroid = isAndroid ?? Platform.isAndroid;

  final bool _isAndroid;
  bool _held = false;
  // Calls run one after another so the held flag follows the platform's order.
  Future<void> _tail = Future<void>.value();

  @override
  bool get wifiLockHeld => _held;

  /// Completes once every call made so far has finished.
  @visibleForTesting
  Future<void> get settled => _tail;

  @override
  void onSessionOpened() => _call('acquireCastWifiLock');

  @override
  void onSessionClosed() => _call('releaseCastWifiLock');

  void _call(String method) {
    if (!_isAndroid) return;
    final acquire = method == 'acquireCastWifiLock';
    _tail = _tail.then((_) async {
      try {
        final result = await powerChannel.invokeMethod<bool>(method);
        _held = acquire && (result ?? false);
      } on PlatformException catch (error) {
        AppLogger.debug('Cast Wi-Fi lock $method failed: $error');
      } on MissingPluginException catch (error) {
        AppLogger.debug('Cast Wi-Fi lock $method unavailable: $error');
      } on Object catch (error) {
        // Never let one unexpected error break the _tail chain.
        AppLogger.debug('Cast Wi-Fi lock $method failed unexpectedly: $error');
      }
    });
  }
}
