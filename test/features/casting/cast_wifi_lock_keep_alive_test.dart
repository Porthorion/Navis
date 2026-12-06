import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/cast_wifi_lock_keep_alive.dart';
import 'package:navis/src/features/settings/data/battery_optimization_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <String>[];
  Object? Function(MethodCall call) reply = (_) => true;

  setUp(() {
    calls.clear();
    reply = (_) => true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(powerChannel, (call) async {
          calls.add(call.method);
          return reply(call);
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(powerChannel, null),
    );
  });

  test('open acquires once, close releases once', () async {
    final keepAlive = CastWifiLockKeepAlive(isAndroid: true);
    keepAlive.onSessionOpened();
    await keepAlive.settled;
    expect(calls, ['acquireCastWifiLock']);
    expect(keepAlive.wifiLockHeld, isTrue);
    keepAlive.onSessionClosed();
    await keepAlive.settled;
    expect(calls, ['acquireCastWifiLock', 'releaseCastWifiLock']);
    expect(keepAlive.wifiLockHeld, isFalse);
  });

  test('a second open releases then acquires, in order', () async {
    final keepAlive = CastWifiLockKeepAlive(isAndroid: true);
    keepAlive
      ..onSessionOpened()
      ..onSessionClosed()
      ..onSessionOpened();
    await keepAlive.settled;
    expect(calls, [
      'acquireCastWifiLock',
      'releaseCastWifiLock',
      'acquireCastWifiLock',
    ]);
    expect(keepAlive.wifiLockHeld, isTrue);
  });

  test('a channel that throws never reaches the host', () async {
    for (final error in <Object>[
      PlatformException(code: 'WIFI_ERROR'),
      MissingPluginException(),
    ]) {
      reply = (_) => throw error;
      final keepAlive = CastWifiLockKeepAlive(isAndroid: true);
      keepAlive.onSessionOpened();
      await keepAlive.settled;
      expect(keepAlive.wifiLockHeld, isFalse);
      keepAlive.onSessionClosed();
      await keepAlive.settled;
    }
  });

  test('a non-Exception error does not break the call chain', () async {
    reply = (_) => throw StateError('boom');
    final keepAlive = CastWifiLockKeepAlive(isAndroid: true);
    keepAlive.onSessionOpened();
    await keepAlive.settled;
    expect(keepAlive.wifiLockHeld, isFalse);
    reply = (_) => true;
    keepAlive.onSessionOpened();
    await keepAlive.settled;
    expect(calls, ['acquireCastWifiLock', 'acquireCastWifiLock']);
    expect(keepAlive.wifiLockHeld, isTrue);
  });

  test('a refused acquire is not reported as held', () async {
    reply = (_) => false;
    final keepAlive = CastWifiLockKeepAlive(isAndroid: true);
    keepAlive.onSessionOpened();
    await keepAlive.settled;
    expect(keepAlive.wifiLockHeld, isFalse);
  });

  test('off Android nothing is called', () async {
    final keepAlive = CastWifiLockKeepAlive(isAndroid: false);
    keepAlive
      ..onSessionOpened()
      ..onSessionClosed();
    await keepAlive.settled;
    expect(calls, isEmpty);
    expect(keepAlive.wifiLockHeld, isFalse);
  });
}
