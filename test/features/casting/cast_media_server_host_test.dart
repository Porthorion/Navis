import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/cast_media_server_host.dart';
import 'package:navis/src/providers/app_providers.dart';

class _Account extends Notifier<String?> {
  @override
  String? build() => 'a';
  void set(String? value) => state = value;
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
    'an unreachable renderer after a change ends it as sessionLost',
    () async {
      final c = container();
      final host = c.read(castMediaServerProvider);
      final session = await open(host);
      final failing = CastMediaServerHost(
        keepAlive: keepAlive,
        routeTo: (_, _) async => throw const SocketException('down'),
      );
      final other = await failing.open(
        renderer: InternetAddress.loopbackIPv4,
        rendererPort: renderer.port,
      );
      await failing.onConnectivityChanged();
      expect(await other.ended, CastMediaSessionEnd.sessionLost);
      expect(host.session, same(session));
    },
  );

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
}
