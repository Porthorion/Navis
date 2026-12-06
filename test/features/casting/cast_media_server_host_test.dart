import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/cast_media_server_host.dart';
import 'package:navis/src/providers/app_providers.dart';

class _Account extends Notifier<String?> {
  @override
  String? build() => 'a';
  void set(String? value) => state = value;
}

final _config = ServerConfigModel(
  url: 'https://example.test',
  username: 'u',
  password: 'p',
  apiVersion: '1.16.1',
);

class _Config extends Notifier<AsyncValue<ServerConfigModel?>> {
  @override
  AsyncValue<ServerConfigModel?> build() => AsyncData(_config);
  void set(AsyncValue<ServerConfigModel?> value) => state = value;
}

final _configProvider =
    NotifierProvider<_Config, AsyncValue<ServerConfigModel?>>(_Config.new);

/// A session whose close never completes.
class _HungSession extends Fake implements CastMediaSession {
  final _ended = Completer<CastMediaSessionEnd>();
  int closes = 0;
  @override
  Future<CastMediaSessionEnd> get ended => _ended.future;
  @override
  Future<void> close([
    CastMediaSessionEnd reason = CastMediaSessionEnd.closed,
  ]) {
    closes++;
    return Completer<void>().future;
  }

  /// The close finally finishes, long after the host gave up on it.
  void endLate() => _ended.complete(CastMediaSessionEnd.closed);
}

class _KeepAlive extends CastSessionKeepAlive {
  int opened = 0;
  int closed = 0;
  @override
  void onSessionOpened() => opened++;
  @override
  void onSessionClosed() => closed++;
}

void main() {
  late ServerSocket renderer;
  late StreamController<List<ConnectivityResult>> network;
  late _KeepAlive keepAlive;
  late InternetAddress routed;

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        connectivityProvider.overrideWith((ref) => network.stream),
        castSessionKeepAliveProvider.overrideWithValue(keepAlive),
        castRouteResolverProvider.overrideWithValue((_, _) async => routed),
        integrationAccountScopeProvider.overrideWith((ref) => 'account'),
        serverConfigStateProvider.overrideWith(
          (ref) => ref.watch(_configProvider),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() async {
    renderer = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(renderer.close);
    network = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(network.close);
    keepAlive = _KeepAlive();
    routed = InternetAddress.loopbackIPv4;
  });

  Future<CastMediaSession> open(CastMediaServerHost host) => host.open(
    renderer: InternetAddress.loopbackIPv4,
    rendererPort: renderer.port,
  );

  test('a second open closes the first', () async {
    final host = container().read(castMediaServerProvider);
    final first = await open(host);
    final second = await open(host);
    expect(await first.ended, CastMediaSessionEnd.closed);
    expect(host.session, same(second));
    await Future<void>.delayed(Duration.zero);
    expect(keepAlive.opened, 2);
    expect(keepAlive.closed, 1);
  });

  test('disposing the provider closes the session', () async {
    final c = container();
    final session = await open(c.read(castMediaServerProvider));
    c.dispose();
    expect(await session.ended, CastMediaSessionEnd.closed);
  });

  ({ProviderContainer c, NotifierProvider<_Account, String?> account})
  accountContainer() {
    final account = NotifierProvider<_Account, String?>(_Account.new);
    final c = ProviderContainer(
      overrides: [
        connectivityProvider.overrideWith((ref) => network.stream),
        integrationAccountScopeProvider.overrideWith(
          (ref) => ref.watch(account),
        ),
        serverConfigStateProvider.overrideWith(
          (ref) => ref.watch(_configProvider),
        ),
      ],
    );
    addTearDown(c.dispose);
    return (c: c, account: account);
  }

  test('a switched account closes the session', () async {
    final (:c, :account) = accountContainer();
    final session = await open(c.read(castMediaServerProvider));
    c.read(account.notifier).set('b');
    // Riverpod rebuilds on the next frame or read; a read flushes it.
    c.read(integrationAccountScopeProvider);
    expect(await session.ended, CastMediaSessionEnd.closed);
  });

  test(
    'a null scope (config reload) keeps the session for the same account',
    () async {
      final (:c, :account) = accountContainer();
      final host = c.read(castMediaServerProvider);
      final session = await open(host);
      c.read(account.notifier).set(null);
      c.read(integrationAccountScopeProvider);
      c.read(account.notifier).set('a');
      c.read(integrationAccountScopeProvider);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(host.session, same(session));
    },
  );

  test('a null scope then a different account closes the session', () async {
    final (:c, :account) = accountContainer();
    final session = await open(c.read(castMediaServerProvider));
    c.read(account.notifier).set(null);
    c.read(integrationAccountScopeProvider);
    c.read(account.notifier).set('b');
    c.read(integrationAccountScopeProvider);
    expect(await session.ended, CastMediaSessionEnd.closed);
  });

  test('a connectivity change keeps the session on the same address', () async {
    final c = container();
    final host = c.read(castMediaServerProvider);
    final session = await open(host);
    c.listen(connectivityProvider, (_, _) {});
    network.add([ConnectivityResult.wifi]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(host.session, same(session));
    expect(keepAlive.closed, 0);
  });

  test(
    'a connectivity change to a new address ends it as sessionLost',
    () async {
      final c = container();
      final host = c.read(castMediaServerProvider);
      final session = await open(host);
      c.listen(connectivityProvider, (_, _) {});
      routed = InternetAddress('127.0.0.2');
      network.add([ConnectivityResult.mobile]);
      expect(await session.ended, CastMediaSessionEnd.sessionLost);
      await Future<void>.delayed(Duration.zero);
      expect(host.session, isNull);
      expect(keepAlive.closed, 1);
    },
  );

  test(
    'a probe that times out or is refused after a change keeps the session',
    () async {
      for (final error in <Object>[
        const SocketException('refused'),
        TimeoutException('probe'),
      ]) {
        final failing = CastMediaServerHost(
          keepAlive: keepAlive,
          isSignedIn: () => true,
          routeTo: (_, _) async => throw error,
        );
        final other = await failing.open(
          renderer: InternetAddress.loopbackIPv4,
          rendererPort: renderer.port,
        );
        await failing.onConnectivityChanged();
        await Future<void>.delayed(Duration.zero);
        expect(failing.session, same(other), reason: '$error');
        await failing.close();
      }
    },
  );

  test('no private address left to bind ends it as sessionLost', () async {
    final failing = CastMediaServerHost(
      keepAlive: keepAlive,
      isSignedIn: () => true,
      routeTo: (_, _) async =>
          throw const CastServerException(CastServerFailure.publicBindAddress),
    );
    final other = await failing.open(
      renderer: InternetAddress.loopbackIPv4,
      rendererPort: renderer.port,
    );
    await failing.onConnectivityChanged();
    expect(await other.ended, CastMediaSessionEnd.sessionLost);
  });

  test('close while a session is opening discards the new session', () async {
    final host = container().read(castMediaServerProvider);
    final opening = host.open(
      renderer: InternetAddress.loopbackIPv4,
      rendererPort: renderer.port,
    );
    final result = expectLater(opening, throwsA(isA<CastSessionCancelled>()));
    await host.close();
    await result;
    expect(host.session, isNull);
    expect(keepAlive.opened, 0);
  });

  test('an open cancelled before binding never binds', () async {
    var binds = 0;
    final host = CastMediaServerHost(
      keepAlive: keepAlive,
      isSignedIn: () => true,
      routeTo: (_, _) async => routed,
      open: ({required renderer, required rendererPort, advertiseHost}) {
        binds++;
        return CastMediaServer.openSession(
          renderer: renderer,
          rendererPort: rendererPort,
        );
      },
    );
    final opening = host.open(
      renderer: InternetAddress.loopbackIPv4,
      rendererPort: renderer.port,
    );
    final result = expectLater(opening, throwsA(isA<CastSessionCancelled>()));
    await host.close();
    await result;
    expect(binds, 0);
    expect(host.session, isNull);
  });

  test('open is refused while signed out, and binds nothing', () async {
    var binds = 0;
    var signedIn = false;
    final host = CastMediaServerHost(
      keepAlive: keepAlive,
      isSignedIn: () => signedIn,
      routeTo: (_, _) async => routed,
      open: ({required renderer, required rendererPort, advertiseHost}) {
        binds++;
        return CastMediaServer.openSession(
          renderer: renderer,
          rendererPort: rendererPort,
        );
      },
    );
    await expectLater(open(host), throwsA(isA<CastSignedOut>()));
    expect(binds, 0);
    expect(keepAlive.opened, 0);
    expect(host.session, isNull);
    signedIn = true;
    expect(await open(host), isNotNull);
  });

  test('the provider refuses open once the server config is null', () async {
    final (:c, :account) = accountContainer();
    final host = c.read(castMediaServerProvider);
    c.read(_configProvider.notifier).set(const AsyncData(null));
    c.read(account.notifier).set(null);
    c.read(integrationAccountScopeProvider);
    await expectLater(open(host), throwsA(isA<CastSignedOut>()));
  });

  test('the provider allows open while the signed-in config reloads', () async {
    final (:c, :account) = accountContainer();
    final host = c.read(castMediaServerProvider);
    // A config reload: the scope is null, the config keeps its previous value.
    c
        .read(_configProvider.notifier)
        .set(
          // ignore: invalid_use_of_internal_member, the only way to build a reload state.
          const AsyncLoading<ServerConfigModel?>().copyWithPrevious(
            AsyncData(_config),
          ),
        );
    c.read(account.notifier).set(null);
    c.read(integrationAccountScopeProvider);
    expect(await open(host), isNotNull);
  });

  test(
    'a hung close times out, the next open binds, release fires once',
    () async {
      final hung = _HungSession();
      var opens = 0;
      final host = CastMediaServerHost(
        keepAlive: keepAlive,
        isSignedIn: () => true,
        routeTo: (_, _) async => routed,
        closeTimeout: const Duration(milliseconds: 50),
        open: ({required renderer, required rendererPort, advertiseHost}) =>
            opens++ == 0
            ? Future.value(hung)
            : CastMediaServer.openSession(
                renderer: renderer,
                rendererPort: rendererPort,
              ),
      );
      await open(host);
      expect(host.session, same(hung));
      final second = await open(host);
      expect(hung.closes, 1);
      expect(host.session, same(second));
      expect(keepAlive.opened, 2);
      expect(keepAlive.closed, 1);
      // The hung close finishes later: no second release.
      hung.endLate();
      await Future<void>.delayed(Duration.zero);
      expect(keepAlive.closed, 1);
      expect(host.session, same(second));
      await host.close();
      await second.ended;
      await Future<void>.delayed(Duration.zero);
      expect(keepAlive.closed, 2);
    },
  );

  test('close() on a hung session returns and releases once', () async {
    final hung = _HungSession();
    final host = CastMediaServerHost(
      keepAlive: keepAlive,
      isSignedIn: () => true,
      routeTo: (_, _) async => routed,
      closeTimeout: const Duration(milliseconds: 50),
      open: ({required renderer, required rendererPort, advertiseHost}) =>
          Future.value(hung),
    );
    await open(host);
    await host.close();
    expect(host.session, isNull);
    expect(host.keepAliveHeld, isFalse);
    expect(keepAlive.closed, 1);
    hung.endLate();
    await Future<void>.delayed(Duration.zero);
    expect(keepAlive.closed, 1);
  });
}
