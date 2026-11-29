import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/active_server_address_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

const _home = 'http://192.168.1.20:4533';
const _outside = 'https://music.example.com';
const _homeMoved = 'http://192.168.1.99:4533';

/// Signed in on the outside address, with the home address as alternate.
const _two = ServerConfigModel(
  url: _outside,
  alternateUrl: _home,
  alternateIsInternal: true,
  username: 'alice',
  password: 'secret',
  apiVersion: '1.16.1',
);

class _Config extends Notifier<AsyncValue<ServerConfigModel?>> {
  @override
  AsyncValue<ServerConfigModel?> build() => const AsyncData(null);
  void set(ServerConfigModel? value) => state = AsyncData(value);
}

class _Network extends Notifier<NetworkType> {
  @override
  NetworkType build() => NetworkType.wifi;
  void set(NetworkType value) => state = value;
}

final _configProvider =
    NotifierProvider<_Config, AsyncValue<ServerConfigModel?>>(_Config.new);
final _networkProvider = NotifierProvider<_Network, NetworkType>(_Network.new);

/// A fake network: which addresses answer, how slowly, and what was probed.
class _Env {
  _Env(this.async, {NetworkType? network}) {
    final start = DateTime(2026, 11, 29);
    container = ProviderContainer(
      overrides: [
        serverConfigStateProvider.overrideWith(
          (ref) => ref.watch(_configProvider),
        ),
        connectivityProvider.overrideWith((_) {
          final stream = StreamController<List<ConnectivityResult>>();
          connectivity.add(stream);
          return stream.stream;
        }),
        networkTypeProvider.overrideWith((ref) => ref.watch(_networkProvider)),
        subsonicApiProvider.overrideWith((ref) {
          final config = ref.watch(serverTransportConfigProvider);
          if (config == null) return null;
          final client = SubsonicApiClient(
            baseUrl: urlFor(config, ref.watch(activeServerAddressProvider)),
            identityUrl: config.url,
            authConfig: SubsonicAuthConfig(
              username: config.username,
              password: config.password,
              apiVersion: config.apiVersion,
            ),
          );
          ref.onDispose(() => client.close(force: true));
          return client;
        }),
        nativeNetworkMeteredProvider.overrideWith((_) async => false),
        pingServerProvider.overrideWithValue(() async {
          pings++;
          return '1.16.1';
        }),
        serverAddressProbeProvider.overrideWithValue((
          url,
          auth, {
          required connect,
          required receive,
        }) async {
          calls.add(url);
          if (hang.contains(url)) return Completer<bool>().future;
          await Future<void>.delayed(delays[url] ?? Duration.zero);
          return reachable.contains(url);
        }),
        serverAddressClockProvider.overrideWithValue(async.getClock(start).now),
      ],
    );
    if (network != null) container.read(_networkProvider.notifier).set(network);
    statusSub = container.listen(serverReachabilityControllerProvider, (
      _,
      next,
    ) {
      statuses.add(next.status);
      if (next.status == ServerReachabilityStatus.online) {
        onlineBaseUrls.add(_origin(container.read(subsonicApiProvider)!));
      }
    });
    container.listen(activeServerAddressProvider, (_, _) {});
    container.listen(subsonicApiProvider, (_, _) {});
    async.flushMicrotasks();
  }

  final FakeAsync async;
  late final ProviderContainer container;
  late final ProviderSubscription<ServerReachabilityState> statusSub;
  final connectivity = <StreamController<List<ConnectivityResult>>>[];
  final reachable = <String>{};
  final hang = <String>{};
  final delays = <String, Duration>{};
  final calls = <String>[];
  var pings = 0;
  final statuses = <ServerReachabilityStatus>[];
  final onlineBaseUrls = <String>[];

  ServerAddressRole get role => container.read(activeServerAddressProvider);
  ServerReachabilityState get state =>
      container.read(serverReachabilityControllerProvider);
  ServerReachabilityController get controller =>
      container.read(serverReachabilityControllerProvider.notifier);

  void signIn(ServerConfigModel? config) => setConfig(config);

  void setConfig(ServerConfigModel? config) {
    container.read(_configProvider.notifier).set(config);
    async.flushMicrotasks();
  }

  void elapse(Duration duration) => async.elapse(duration);

  void networkChanged() {
    connectivity.last.add([ConnectivityResult.wifi]);
    async.flushMicrotasks();
  }

  void dispose() {
    container.dispose();
    for (final stream in connectivity) {
      unawaited(stream.close());
    }
  }
}

void scenario(String name, void Function(FakeAsync async) body) =>
    test(name, () => fakeAsync(body));

const _second = Duration(seconds: 1);

String _origin(SubsonicApiClient client) =>
    client.getCoverArtUrl(id: '1').origin;

void main() {
  scenario('cold start picks home when it answers, publishing only online', (
    async,
  ) {
    final env = _Env(async)
      ..reachable.addAll({_home, _outside})
      ..signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.internal);
    expect(env.state.status, ServerReachabilityStatus.online);
    expect(env.statuses, isNot(contains(ServerReachabilityStatus.offline)));
    env.dispose();
  });

  scenario('home down: failover to outside in one check, nothing visible', (
    async,
  ) {
    final env = _Env(async)
      ..reachable.addAll({_home, _outside})
      ..signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.internal);
    env.statuses.clear();
    env.reachable.remove(_home);
    unawaited(env.controller.retryNow());
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    expect(env.statuses, [ServerReachabilityStatus.online]);
    expect(env.state.consecutiveFailureCount, 0);
    env.dispose();
  });

  scenario('a switch publishes online only after the client moved', (async) {
    final env = _Env(async)
      ..reachable.addAll({_home, _outside})
      ..signIn(_two);
    async.elapse(_second);
    env.reachable.remove(_home);
    unawaited(env.controller.retryNow());
    async.elapse(_second);
    expect(env.onlineBaseUrls.first, _home);
    expect(env.onlineBaseUrls.last, _outside);
    env.dispose();
  });

  scenario('a black-holed home address fails over to outside within 5 s', (
    async,
  ) {
    final env = _Env(async)
      ..hang.add(_home)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(const Duration(seconds: 5));
    expect(env.role, ServerAddressRole.external);
    expect(env.state.status, ServerReachabilityStatus.online);
    expect(env.statuses, isNot(contains(ServerReachabilityStatus.offline)));
    env.dispose();
  });

  scenario('reconcile reports the server reachable after a black-holed home '
      'address', (async) {
    final env = _Env(async)
      ..hang.add(_home)
      ..reachable.add(_outside)
      ..signIn(_two);
    ({bool connected, bool serverReachable})? result;
    env.networkChanged();
    unawaited(
      env.container
          .read(networkReconciliationProvider)()
          .then((value) => result = value),
    );
    async.flushMicrotasks();
    env.connectivity.last.add([ConnectivityResult.wifi]);
    async.elapse(const Duration(seconds: 5));
    expect(result?.serverReachable, isTrue);
    expect(env.role, ServerAddressRole.external);
    env.dispose();
  });

  scenario('leaving home and resuming reconciles within 5 s, whatever the '
      'outside probe costs', (async) {
    final env = _Env(async)
      ..reachable.addAll({_home, _outside})
      ..signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.internal);
    // Online at home; then the phone leaves: home black-holes, outside
    // answers only after 2.5 s (TLS and two pings).
    env.hang.add(_home);
    env.delays[_outside] = const Duration(milliseconds: 2500);
    ({bool connected, bool serverReachable})? result;
    env.networkChanged();
    unawaited(
      env.container
          .read(networkReconciliationProvider)()
          .then((value) => result = value),
    );
    async.flushMicrotasks();
    env.connectivity.last.add([ConnectivityResult.wifi]);
    async.elapse(const Duration(seconds: 5));
    expect(result?.serverReachable, isTrue);
    expect(env.role, ServerAddressRole.external);
    env.dispose();
  });

  scenario('a cellular-only start asks outside first and never probes home '
      'when outside answers', (async) {
    final env = _Env(async, network: NetworkType.cellular)
      ..reachable.addAll({_home, _outside})
      ..signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    expect(env.calls, isNot(contains(_home)));
    env.dispose();
  });

  scenario('removing the alternate stops the home timer and its checks', (
    async,
  ) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    env.setConfig(_two.copyWith(alternateUrl: null));
    async.elapse(_second);
    final pings = env.pings;
    env.calls.clear();
    async.elapse(const Duration(minutes: 15));
    expect(env.pings, pings, reason: 'no new periodic ping');
    expect(env.calls, isEmpty);
    expect(async.pendingTimers, isEmpty);
    env.dispose();
  });

  scenario('signing in elsewhere stops the home timer', (async) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    env.setConfig(
      _two.copyWith(alternateUrl: null, url: 'https://other.example'),
    );
    async.elapse(_second);
    final pings = env.pings;
    async.elapse(const Duration(minutes: 15));
    expect(env.pings, pings);
    expect(async.pendingTimers, isEmpty);
    env.dispose();
  });

  scenario('outside failing with home up inside the dwell switches at once', (
    async,
  ) {
    final env = _Env(async)
      ..reachable.add(_home)
      ..signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.internal);
    env.reachable
      ..remove(_home)
      ..add(_outside);
    unawaited(env.controller.retryNow());
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    // Seconds after that switch the outside address dies and home returns.
    env.reachable
      ..remove(_outside)
      ..add(_home);
    unawaited(env.controller.retryNow());
    async.elapse(_second);
    expect(env.role, ServerAddressRole.internal);
    expect(env.state.status, ServerReachabilityStatus.online);
    env.dispose();
  });

  scenario('a healthy outside address is left for home only after the dwell', (
    async,
  ) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    // Switch history: home answered once, then died.
    env.reachable.add(_home);
    unawaited(env.controller.retryNow());
    async.elapse(_second);
    expect(env.role, ServerAddressRole.internal);
    env.reachable.remove(_home);
    unawaited(env.controller.retryNow());
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    env.reachable.add(_home);
    env.networkChanged();
    async.elapse(const Duration(seconds: 20));
    expect(env.role, ServerAddressRole.external, reason: 'inside the dwell');
    async.elapse(const Duration(minutes: 2));
    env.networkChanged();
    async.elapse(_second);
    expect(env.role, ServerAddressRole.internal);
    env.dispose();
  });

  scenario('a trigger that joins a running check still re-checks home', (
    async,
  ) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    env.delays[_outside] = _second;
    unawaited(env.controller.retryNow());
    async.elapse(const Duration(milliseconds: 500));
    env.reachable.add(_home);
    unawaited(env.controller.retryNow());
    async.elapse(const Duration(seconds: 3));
    expect(env.role, ServerAddressRole.internal);
    env.dispose();
  });

  scenario('a connectivity change re-checks home again after 15 s', (async) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    env.networkChanged();
    async.elapse(const Duration(seconds: 2));
    // The route to the LAN is not ready yet at the event itself.
    env.reachable.add(_home);
    async.elapse(const Duration(seconds: 14));
    expect(env.role, ServerAddressRole.internal);
    env.dispose();
  });

  scenario('both addresses down: checking, then offline, then 30 s retries '
      'that take whichever recovers', (async) {
    final env = _Env(async)..signIn(_two);
    async.elapse(Duration.zero);
    expect(env.state.status, ServerReachabilityStatus.checking);
    async.elapse(const Duration(seconds: 3));
    expect(env.state.status, ServerReachabilityStatus.offline);
    expect(env.state.consecutiveFailureCount, 1);
    async.elapse(const Duration(seconds: 30));
    expect(env.state.consecutiveFailureCount, 2);
    env.reachable.add(_outside);
    async.elapse(const Duration(seconds: 30));
    expect(env.state.status, ServerReachabilityStatus.online);
    expect(env.role, ServerAddressRole.external);
    async.elapse(Duration.zero);
    env.dispose();
  });

  scenario('a burst of transport failures is one check', (async) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    env.calls.clear();
    for (var i = 0; i < 30; i++) {
      env.controller.onTransportFailure();
    }
    async.elapse(_second);
    expect(env.calls.where((url) => url == _outside), hasLength(1));
    env.dispose();
  });

  scenario('a transport failure does nothing for a single address', (async) {
    final env = _Env(async)..signIn(_two.copyWith(alternateUrl: null));
    async.elapse(_second);
    env.calls.clear();
    env.controller.onTransportFailure();
    async.elapse(_second);
    expect(env.calls, isEmpty);
    env.dispose();
  });

  scenario('the home re-check runs on a timer with no listeners, and not on '
      'cellular', (async) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    env.statusSub.close();
    env.calls.clear();
    // Cellular without VPN: the periodic check never probes home.
    env.container.read(_networkProvider.notifier).set(NetworkType.cellular);
    env.reachable.add(_home);
    async.elapse(const Duration(minutes: 5));
    expect(env.calls, isNot(contains(_home)));
    expect(env.role, ServerAddressRole.external);
    env.container.read(_networkProvider.notifier).set(NetworkType.wifi);
    async.elapse(const Duration(minutes: 5));
    expect(env.role, ServerAddressRole.internal);
    // Home is active: the timer is gone.
    env.calls.clear();
    async.elapse(const Duration(minutes: 20));
    expect(env.calls, isEmpty);
    env.dispose();
  });

  scenario('an alternate removed mid-probe keeps the primary', (async) {
    final env = _Env(async)
      ..reachable.addAll({_home, _outside})
      ..delays[_home] = _second
      ..signIn(_two);
    async.elapse(const Duration(milliseconds: 500));
    env.setConfig(_two.copyWith(alternateUrl: null));
    async.elapse(const Duration(seconds: 5));
    expect(env.role, ServerAddressRole.external);
    expect(_origin(env.container.read(subsonicApiProvider)!), _outside);
    env.dispose();
  });

  scenario('an address edit is re-checked without a sign-in change', (async) {
    final env = _Env(async)
      ..reachable.addAll({_homeMoved, _outside})
      ..signIn(_two.copyWith(alternateUrl: null));
    async.elapse(_second);
    env.setConfig(_two.copyWith(alternateUrl: _homeMoved));
    async.elapse(_second);
    expect(env.role, ServerAddressRole.internal);
    expect(_origin(env.container.read(subsonicApiProvider)!), _homeMoved);
    env.dispose();
  });

  scenario('sign-out mid-race leaves no timers and no role write', (async) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..delays[_home] = _second
      ..signIn(_two);
    async.elapse(const Duration(milliseconds: 500));
    env.setConfig(null);
    // Signed out: the role is whatever the reseed says, not the race result.
    final reseeded = env.role;
    async.elapse(const Duration(minutes: 1));
    expect(env.role, reseeded);
    expect(async.pendingTimers, isEmpty);
    env.dispose();
  });

  scenario('sign-out cancels the home timer and the follow-up', (async) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    env.networkChanged();
    env.setConfig(null);
    async.elapse(const Duration(minutes: 1));
    expect(async.pendingTimers, isEmpty);
    env.dispose();
  });
}
