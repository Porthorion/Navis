import 'dart:async';

import 'package:connectivity_plus_platform_interface/connectivity_plus_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/providers/provider_retry.dart';

import '../../helpers/test_database.dart';

/// Linux without NetworkManager (#1645): every check throws and the change
/// stream says nothing. Set [answer] for a system that answers, [silent] for a
/// check that never returns.
class _FakePlatform extends ConnectivityPlatform {
  List<ConnectivityResult>? answer;
  bool silent = false;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async {
    if (silent) return Completer<List<ConnectivityResult>>().future;
    return answer ??
        (throw Exception('org.freedesktop.DBus.Error.ServiceUnknown'));
  }

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged =>
      const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakePlatform platform;

  setUp(() {
    final original = ConnectivityPlatform.instance;
    ConnectivityPlatform.instance = platform = _FakePlatform();
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() {
      ConnectivityPlatform.instance = original;
      debugDefaultTargetPlatformOverride = null;
    });
  });

  ProviderContainer container({
    Duration? Function(int, Object)? retry = navisProviderRetry,
  }) {
    final c = ProviderContainer(retry: retry);
    addTearDown(c.dispose);
    return c;
  }

  Future<bool> check(ProviderContainer c) =>
      c.read(deviceConnectionCheckProvider)();

  for (final serverAnswers in [true, false]) {
    test('reconciliation without NetworkManager is connected and asks the '
        'server (answers: $serverAnswers)', () async {
      final database = createTestDatabase();
      var pings = 0;
      final c = ProviderContainer(
        retry: navisProviderRetry,
        overrides: withTestDatabase(
          database,
          overrides: [
            serverConfigStateProvider.overrideWithValue(
              const AsyncData(
                ServerConfigModel(
                  id: 1,
                  url: 'https://fixture.invalid',
                  username: 'fixture',
                  password: 'synthetic',
                  apiVersion: '1.16.1',
                ),
              ),
            ),
            pingServerProvider.overrideWithValue(() async {
              pings++;
              if (!serverAnswers) throw Exception('no route');
              return 'fixture';
            }),
          ],
        ),
      );
      addTearDown(() async {
        c.dispose();
        await database.close();
      });

      expect(await c.read(networkReconciliationProvider)(), (
        connected: true,
        serverReachable: serverAnswers,
      ));
      expect(pings, isPositive);
    });
  }

  test('the device check without NetworkManager is connected', () async {
    expect(await check(container()), isTrue);
  });

  test('an error that is still being retried is connected', () async {
    final c = container(retry: (_, _) => const Duration(seconds: 10));
    expect(await check(c), isTrue);
  });

  test('a phone with no answer is not connected', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(await check(container()), isFalse);
  });

  test('an answer of none is offline', () async {
    platform.answer = [ConnectivityResult.none];
    expect(await check(container()), isFalse);
  });

  test('a slow check is not connected', () async {
    platform.silent = true;
    expect(await check(container()), isFalse);
  });

  test('a slow check after an answer is not connected', () async {
    final c = container();
    platform.answer = [ConnectivityResult.wifi];
    expect(await check(c), isTrue);
    platform.silent = true;
    expect(await check(c), isFalse);
  });

  test('a slow check after a known error is connected', () async {
    final c = container();
    expect(await check(c), isTrue);
    platform.silent = true;
    expect(await check(c), isTrue);
  });

  test('NetworkManager coming back gives its own answer', () async {
    final c = container();
    expect(await check(c), isTrue);
    platform.answer = [ConnectivityResult.none];
    expect(await check(c), isFalse);
    platform.answer = [ConnectivityResult.wifi];
    expect(await check(c), isTrue);
    // NetworkManager stopped after saying none: that old answer must not hold.
    platform.answer = [ConnectivityResult.none];
    expect(await check(c), isFalse);
    platform.answer = null;
    expect(await check(c), isTrue);
  });
}
