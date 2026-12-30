import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/active_server_address_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

const _home = 'http://192.168.1.20:4533';
const _outside = 'https://music.example.com';
const _homeMoved = 'http://192.168.1.99:4533';

const ServerFingerprint _fp = (
  type: 'navidrome',
  serverVersion: '0.53.3',
  openSubsonic: true,
  version: null,
  error: null,
);

/// Signed in on the outside address, with the home address as alternate and
/// the fingerprint the outside address showed at sign-in.
final _two = ServerConfigModel(
  id: 1,
  url: _outside,
  alternateUrl: _home,
  alternateIsInternal: true,
  username: 'alice',
  password: 'secret',
  apiVersion: '1.16.1',
  capabilitiesJson: withStoredServerFingerprint(null, _fp),
);

class _Config extends Notifier<AsyncValue<ServerConfigModel?>> {
  @override
  AsyncValue<ServerConfigModel?> build() => const AsyncData(null);
  void set(ServerConfigModel? value) => state = AsyncData(value);
}

/// Keeps what the controller saves, as the config stream would.
class _Repository extends Fake implements ServerConfigRepository {
  _Repository(this.env);
  final _Env env;

  @override
  Future<void> saveServerFingerprint(
    int serverId,
    ServerFingerprint fingerprint,
  ) async {
    env.saved.add(fingerprint);
    env.savedIds.add(serverId);
    final config = env.container.read(_configProvider).asData?.value;
    if (config == null) return;
    env.container
        .read(_configProvider.notifier)
        .set(
          config.copyWith(
            capabilitiesJson: withStoredServerFingerprint(
              config.capabilitiesJson,
              fingerprint,
            ),
          ),
        );
  }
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
  _Env(this.async, {NetworkType? network, bool derivedNetworkType = false}) {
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
        // The production provider derives the type from connectivity events.
        if (!derivedNetworkType)
          networkTypeProvider.overrideWith(
            (ref) => ref.watch(_networkProvider),
          ),
        subsonicApiProvider.overrideWith((ref) {
          final config = ref.watch(serverTransportConfigProvider);
          if (config == null) return null;
          // Like production, the client follows the network type.
          if (derivedNetworkType) ref.watch(networkTypeProvider);
          final client = SubsonicApiClient(
            idKey: '',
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
          return pingAnswer?.future ?? Future.value('1.16.1');
        }),
        serverConfigRepositoryProvider.overrideWithValue(_Repository(this)),
        serverAddressProbeProvider.overrideWithValue((
          url,
          auth, {
          required connect,
          required receive,
          expected,
        }) async {
          calls.add(url);
          expectations[url] = expected;
          // Decided when the request goes out, like a real network.
          final shown = shows[url] ?? (reachable.contains(url) ? _fp : null);
          if (hang.contains(url)) return Completer<ServerFingerprint?>().future;
          await Future<void>.delayed(delays[url] ?? Duration.zero);
          if (shown == null || (expected != null && shown != expected)) {
            return null;
          }
          // Past the envelope check: the real probe would send credentials.
          credentialed.add(url);
          return shown;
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
    container.listen(activeServerAddressProvider, (_, next) => roles.add(next));
    container.listen(subsonicApiProvider, (_, _) {});
    async.flushMicrotasks();
  }

  final FakeAsync async;
  late final ProviderContainer container;
  late final ProviderSubscription<ServerReachabilityState> statusSub;
  final connectivity = <StreamController<List<ConnectivityResult>>>[];
  final reachable = <String>{};
  // An address answering with another fingerprint than _fp.
  final shows = <String, ServerFingerprint>{};
  final expectations = <String, ServerFingerprint?>{};
  final credentialed = <String>[];
  final saved = <ServerFingerprint>[];
  final savedIds = <int>[];
  final roles = <ServerAddressRole>[];
  final hang = <String>{};
  final delays = <String, Duration>{};
  final calls = <String>[];
  var pings = 0;
  // Set to hold or fail the single-address ping.
  Completer<String>? pingAnswer;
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
    unawaited(env.controller.retryNow());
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

  group('a trigger during a check that fails for the first time', () {
    const half = Duration(milliseconds: 500);

    // Online on home, then neither address answers a check that is running.
    // The fake decides each answer as the probe is sent.
    _Env failingCheck(FakeAsync async) {
      final env = _Env(async)
        ..reachable.addAll({_home, _outside})
        ..signIn(_two);
      async.elapse(_second);
      env.reachable.clear();
      env.delays.addAll({_home: half, _outside: half});
      env.statuses.clear();
      unawaited(env.controller.retryNow());
      return env;
    }

    void waitsForTheQuickRetry(FakeAsync async, _Env env) {
      // Past the end of a check started right after the first one.
      async.elapse(_second * 1.5);
      expect(env.state.status, ServerReachabilityStatus.checking);
      env.reachable.addAll({_home, _outside});
      async.elapse(_second * 3);
      expect(env.state.status, ServerReachabilityStatus.online);
      expect(env.statuses, isNot(contains(ServerReachabilityStatus.offline)));
      // Nothing is left over to start another check.
      env.calls.clear();
      async.elapse(_second * 10);
      expect(env.calls, isEmpty);
      env.dispose();
    }

    scenario('a transport failure waits for the quick retry (#1823)', (async) {
      final env = failingCheck(async);
      env.controller.onTransportFailure();
      waitsForTheQuickRetry(async, env);
    });

    scenario('a manual retry waits for the quick retry', (async) {
      final env = failingCheck(async);
      unawaited(env.controller.retryNow());
      waitsForTheQuickRetry(async, env);
    });

    scenario('the home follow-up timer waits for the quick retry', (async) {
      final env = _Env(async)
        ..reachable.addAll({_home, _outside})
        ..signIn(_two);
      async.elapse(_second);
      env.networkChanged();
      final followUp = env.container.read(
        serverAddressHomeFollowUpDelayProvider,
      );
      async.elapse(followUp - const Duration(milliseconds: 200));
      env.reachable.clear();
      env.delays.addAll({_home: half, _outside: half});
      env.statuses.clear();
      unawaited(env.controller.retryNow());
      waitsForTheQuickRetry(async, env);
    });

    scenario('a home timer during the wait leaves it to the quick retry', (
      async,
    ) {
      final env = _Env(async)
        ..reachable.addAll({_home, _outside})
        ..signIn(_two);
      async.elapse(_second);
      env.networkChanged();
      final followUp = env.container.read(
        serverAddressHomeFollowUpDelayProvider,
      );
      // The check fails 1 s before the follow-up fires.
      async.elapse(followUp - const Duration(milliseconds: 1500));
      env.reachable.clear();
      env.delays.addAll({_home: half, _outside: half});
      env.statuses.clear();
      unawaited(env.controller.retryNow());
      async.elapse(_second);
      waitsForTheQuickRetry(async, env);
    });

    scenario('still dead at the quick retry is offline then', (async) {
      final env = failingCheck(async);
      env.controller.onTransportFailure();
      async.elapse(const Duration(milliseconds: 3400));
      expect(env.state.status, ServerReachabilityStatus.checking);
      async.elapse(const Duration(milliseconds: 700));
      expect(env.state.status, ServerReachabilityStatus.offline);
      env.dispose();
    });

    scenario('home dying still switches without waiting', (async) {
      final env = _Env(async)
        ..reachable.addAll({_home, _outside})
        ..signIn(_two);
      async.elapse(_second);
      env.reachable.remove(_home);
      env.delays.addAll({_home: half, _outside: half});
      unawaited(env.controller.retryNow());
      env.controller.onTransportFailure();
      async.elapse(const Duration(milliseconds: 600));
      expect(env.role, ServerAddressRole.external);
      expect(env.state.status, ServerReachabilityStatus.online);
      env.dispose();
    });

    // The network moves while the check is running: what it asked is gone.
    void move(_Env env, ConnectivityResult to) {
      env.container
          .read(_networkProvider.notifier)
          .set(
            to == ConnectivityResult.mobile
                ? NetworkType.cellular
                : NetworkType.wifi,
          );
      env.connectivity.last.add([to]);
      env.async.flushMicrotasks();
    }

    scenario('Wi-Fi joining during a failing check finds home at once', (
      async,
    ) {
      final env = _Env(async, network: NetworkType.cellular)
        ..reachable.add(_outside)
        ..signIn(_two);
      async.elapse(_second);
      env.reachable.clear();
      env.delays.addAll({_home: half, _outside: half});
      env.statuses.clear();
      unawaited(env.controller.retryNow());
      async.elapse(const Duration(milliseconds: 200));
      env.reachable.add(_home);
      move(env, ConnectivityResult.wifi);
      async.elapse(_second);
      expect(env.state.status, ServerReachabilityStatus.online);
      expect(env.role, ServerAddressRole.internal);
      expect(env.statuses, isNot(contains(ServerReachabilityStatus.offline)));
      env.dispose();
    });

    scenario('Wi-Fi lost during a failing check finds outside at once', (
      async,
    ) {
      final env = failingCheck(async);
      async.elapse(const Duration(milliseconds: 200));
      env.reachable.add(_outside);
      move(env, ConnectivityResult.mobile);
      async.elapse(_second);
      expect(env.state.status, ServerReachabilityStatus.online);
      expect(env.role, ServerAddressRole.external);
      expect(env.statuses, isNot(contains(ServerReachabilityStatus.offline)));
      env.dispose();
    });

    scenario('a move with everything dead still gets its quick retry', (async) {
      final env = failingCheck(async);
      env.calls.clear();
      async.elapse(const Duration(milliseconds: 200));
      move(env, ConnectivityResult.wifi);
      // The old check ends at 0.5 s, the new first try at 1 s, the quick
      // retry at 4.5 s.
      async.elapse(const Duration(seconds: 4));
      expect(env.state.status, ServerReachabilityStatus.checking);
      async.elapse(const Duration(milliseconds: 400));
      expect(env.state.status, ServerReachabilityStatus.offline);
      // Two checks since the move, no loop. The first one was sent before.
      expect(env.calls, hasLength(4));
      env.dispose();
    });

    scenario('a move during a failing check adds no ping for one address', (
      async,
    ) {
      final env = _Env(async)..signIn(_two.copyWith(alternateUrl: null));
      async.elapse(_second);
      final answer = env.pingAnswer = Completer<String>();
      env.pings = 0;
      unawaited(env.controller.retryNow());
      env.networkChanged();
      answer.completeError(const SubsonicConnectionException('gone'));
      async.elapse(const Duration(milliseconds: 2900));
      expect(env.pings, 1);
      async.elapse(const Duration(milliseconds: 200));
      expect(env.pings, 2);
      env.dispose();
    });

    scenario('an address change asks again at once', (async) {
      final env = failingCheck(async);
      async.elapse(const Duration(milliseconds: 200));
      env.reachable.add(_homeMoved);
      env.setConfig(_two.copyWith(alternateUrl: _homeMoved));
      async.elapse(_second);
      expect(env.state.status, ServerReachabilityStatus.online);
      expect(env.role, ServerAddressRole.internal);
      env.dispose();
    });

    scenario('a session change asks again at once', (async) {
      final env = failingCheck(async);
      async.elapse(const Duration(milliseconds: 200));
      env.calls.clear();
      env.setConfig(_two.copyWith(username: 'bob'));
      async.elapse(const Duration(milliseconds: 400));
      expect(env.calls, containsAll([_home, _outside]));
      env.dispose();
    });
  });

  group('server verification', () {
    const foreign = (
      type: 'gonic',
      serverVersion: '0.16.4',
      openSubsonic: true,
      version: null,
      error: null,
    );

    scenario('a foreign server at the home address gets no credentials', (
      async,
    ) {
      final env = _Env(async)
        ..reachable.add(_outside)
        ..shows[_home] = foreign
        ..signIn(_two);
      async.elapse(_second);
      unawaited(env.controller.retryNow());
      async.elapse(_second);
      expect(env.role, ServerAddressRole.external);
      expect(env.state.status, ServerReachabilityStatus.online);
      expect(env.expectations[_home], _fp, reason: 'checked against sign-in');
      expect(env.credentialed, isNot(contains(_home)));
      env.dispose();
    });

    scenario('a same-type server with another version gets no credentials', (
      async,
    ) {
      final env = _Env(async)
        ..reachable.add(_outside)
        ..shows[_home] = (
          type: _fp.type,
          serverVersion: '9.9.9',
          openSubsonic: true,
          version: null,
          error: null,
        )
        ..signIn(_two);
      async.elapse(_second);
      expect(env.role, ServerAddressRole.external);
      expect(env.credentialed, isNot(contains(_home)));
      env.dispose();
    });

    scenario('a matching fingerprint switches to home', (async) {
      final env = _Env(async)
        ..reachable.addAll({_home, _outside})
        ..signIn(_two);
      async.elapse(_second);
      expect(env.role, ServerAddressRole.internal);
      expect(env.credentialed, contains(_home));
      env.dispose();
    });

    scenario('without a stored fingerprint the home address is refused', (
      async,
    ) {
      final env = _Env(async)
        ..reachable.addAll({_home, _outside})
        ..signIn(_two.copyWith(capabilitiesJson: null));
      async.elapse(_second);
      expect(env.role, ServerAddressRole.external);
      expect(env.calls, isNot(contains(_home)));
      env.dispose();
    });

    scenario('the fingerprint is written to the signed-in server row', (async) {
      final env = _Env(async)
        ..reachable.addAll({_home, _outside})
        ..signIn(_two.copyWith(id: 7, capabilitiesJson: null));
      async.elapse(_second);
      expect(env.savedIds, [7]);
      env.dispose();
    });

    scenario('contact with the primary address stores the fingerprint, and '
        'home is then allowed', (async) {
      final env = _Env(async)
        ..reachable.addAll({_home, _outside})
        ..signIn(_two.copyWith(capabilitiesJson: null));
      async.elapse(_second);
      expect(env.saved, [_fp]);
      expect(env.role, ServerAddressRole.external);
      unawaited(env.controller.retryNow());
      async.elapse(_second);
      expect(env.role, ServerAddressRole.internal);
      env.dispose();
    });

    scenario('a changed fingerprint on the primary address is refreshed', (
      async,
    ) {
      const upgraded = (
        type: 'navidrome',
        serverVersion: '0.54.0',
        openSubsonic: true,
        version: null,
        error: null,
      );
      final env = _Env(async)
        ..reachable.addAll({_home, _outside})
        ..signIn(_two);
      async.elapse(_second);
      expect(env.role, ServerAddressRole.internal);
      env.saved.clear();
      // The server was upgraded while we were away: home still shows the old
      // version until the primary address has been seen again.
      env.shows[_outside] = upgraded;
      env.hang.add(_home);
      unawaited(env.controller.retryNow());
      async.elapse(const Duration(seconds: 5));
      expect(env.saved, [upgraded]);
      env.dispose();
    });
  });

  group('weak fingerprint (server names nothing)', () {
    const weak = (
      type: null,
      serverVersion: null,
      openSubsonic: false,
      version: '1.16.1',
      error: '40:Missing authentication parameters',
    );
    const otherWeak = (
      type: null,
      serverVersion: null,
      openSubsonic: false,
      version: '1.16.1',
      error: '40:Another message',
    );
    final stored = _two.copyWith(
      capabilitiesJson: withStoredServerFingerprint(null, weak),
    );

    _Env bothShow(
      FakeAsync async,
      ServerConfigModel config, {
      NetworkType? net,
    }) => _Env(async, network: net)
      ..shows[_home] = weak
      ..shows[_outside] = weak
      ..signIn(config);

    scenario('Wi-Fi with a stored weak fingerprint switches to home', (async) {
      final env = bothShow(async, stored);
      async.elapse(_second);
      env.networkChanged();
      async.elapse(_second);
      expect(env.role, ServerAddressRole.internal);
      expect(env.expectations[_home], weak);
      expect(env.credentialed, contains(_home));
      env.dispose();
    });

    scenario('cellular never probes home', (async) {
      final env = bothShow(async, stored, net: NetworkType.cellular);
      async.elapse(_second);
      env.networkChanged();
      async.elapse(_second);
      expect(env.role, ServerAddressRole.external);
      expect(env.calls, isNot(contains(_home)));
      env.dispose();
    });

    scenario('an install without a fingerprint stores it from the primary '
        'probe, then home is allowed', (async) {
      final env = bothShow(async, _two.copyWith(capabilitiesJson: null));
      async.elapse(_second);
      expect(env.saved, [weak]);
      expect(env.calls, isNot(contains(_home)));
      unawaited(env.controller.retryNow());
      async.elapse(_second);
      expect(env.role, ServerAddressRole.internal);
      env.dispose();
    });

    scenario('the second address never vouches for itself', (async) {
      final env = _Env(async)
        ..shows[_home] = otherWeak
        ..shows[_outside] = weak
        ..delays[_outside] = const Duration(seconds: 1)
        ..signIn(_two.copyWith(capabilitiesJson: null));
      async.elapse(const Duration(seconds: 3));
      expect(env.saved, [weak]);
      expect(env.calls, isNot(contains(_home)));
      expect(env.credentialed, isNot(contains(_home)));
      env.dispose();
    });

    scenario('weak to identifiable: row rewritten from the primary, home '
        'refused meanwhile', (async) {
      final env = _Env(async)
        ..shows[_home] = weak
        ..shows[_outside] = _fp
        ..hang.add(_home)
        ..signIn(stored);
      async.elapse(const Duration(seconds: 5));
      expect(env.saved, [_fp]);
      env.hang.remove(_home);
      unawaited(env.controller.retryNow());
      async.elapse(_second);
      expect(env.credentialed, isNot(contains(_home)));
      expect(env.role, ServerAddressRole.external);
      env.dispose();
    });

    scenario('identifiable to weak: row rewritten from the primary, home '
        'refused meanwhile', (async) {
      final env = _Env(async)
        ..shows[_home] = _fp
        ..shows[_outside] = weak
        ..hang.add(_home)
        ..signIn(_two);
      async.elapse(const Duration(seconds: 5));
      expect(env.saved, [weak]);
      env.hang.remove(_home);
      unawaited(env.controller.retryNow());
      async.elapse(_second);
      expect(env.credentialed, isNot(contains(_home)));
      expect(env.role, ServerAddressRole.external);
      env.dispose();
    });
  });

  scenario('a transport failure while offline starts no check', (async) {
    final env = _Env(async)..signIn(_two);
    async.elapse(const Duration(seconds: 4));
    expect(env.state.status, ServerReachabilityStatus.offline);
    final failures = env.state.consecutiveFailureCount;
    env.calls.clear();
    for (var i = 0; i < 3; i++) {
      env.controller.onTransportFailure();
      async.elapse(const Duration(seconds: 6));
    }
    expect(env.calls, isEmpty);
    expect(env.state.consecutiveFailureCount, failures);
    env.dispose();
  });

  scenario('a transport failure races both addresses', (async) {
    final env = _Env(async)
      ..reachable.addAll({_home, _outside})
      ..signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.internal);
    env.hang.add(_home);
    env.delays[_outside] = const Duration(milliseconds: 2500);
    env.controller.onTransportFailure();
    async.elapse(const Duration(seconds: 4));
    expect(env.role, ServerAddressRole.external);
    expect(env.state.status, ServerReachabilityStatus.online);
    env.dispose();
  });

  scenario('a transport failure inside the dwell keeps a working active '
      'address', (async) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    env.reachable.add(_home);
    unawaited(env.controller.retryNow());
    async.elapse(_second);
    expect(env.role, ServerAddressRole.internal);
    env.reachable.remove(_home);
    unawaited(env.controller.retryNow());
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    // Home is back, outside still works: a stray failure is no reason to move.
    env.reachable.add(_home);
    async.elapse(const Duration(seconds: 10));
    env.controller.onTransportFailure();
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external, reason: 'inside the dwell');
    env.dispose();
  });

  scenario('failures inside the window are one check, later ones another', (
    async,
  ) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    env.calls.clear();
    env.controller.onTransportFailure();
    async.elapse(_second);
    env.controller.onTransportFailure();
    async.elapse(_second);
    expect(env.calls.where((url) => url == _outside), hasLength(1));
    async.elapse(const Duration(seconds: 4));
    env.controller.onTransportFailure();
    async.elapse(_second);
    expect(env.calls.where((url) => url == _outside), hasLength(2));
    env.dispose();
  });

  scenario('a home return blocked by the dwell happens when the dwell ends', (
    async,
  ) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    env.reachable.add(_home);
    unawaited(env.controller.retryNow());
    async.elapse(_second);
    env.reachable.remove(_home);
    unawaited(env.controller.retryNow());
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    env.reachable.add(_home);
    unawaited(env.controller.retryNow());
    async.elapse(const Duration(seconds: 30));
    expect(env.role, ServerAddressRole.external, reason: 'inside the dwell');
    // No further trigger: the dwell's end re-arms the check.
    async.elapse(const Duration(minutes: 2));
    expect(env.role, ServerAddressRole.internal);
    env.dispose();
  });

  scenario('an address edit forgets the last switch', (async) {
    final env = _Env(async)
      ..reachable.addAll({_home, _outside})
      ..signIn(_two);
    async.elapse(_second);
    env.reachable.remove(_home);
    unawaited(env.controller.retryNow());
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    env.reachable.add(_homeMoved);
    env.setConfig(_two.copyWith(alternateUrl: _homeMoved));
    async.elapse(_second);
    expect(
      env.role,
      ServerAddressRole.internal,
      reason:
          'no dwell for a new '
          'address',
    );
    env.dispose();
  });

  scenario('a cellular-only check never probes home, even when outside '
      'fails', (async) {
    final env = _Env(async, network: NetworkType.cellular)
      ..reachable.add(_home)
      ..signIn(_two);
    async.elapse(const Duration(seconds: 40));
    expect(env.calls, isNot(contains(_home)));
    expect(env.state.status, ServerReachabilityStatus.offline);
    env.dispose();
  });

  scenario('online is stamped with the injected clock', (async) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..delays[_outside] = _second
      ..signIn(_two);
    async.elapse(const Duration(seconds: 2));
    expect(env.state.lastOnlineAt, DateTime(2026, 11, 29, 0, 0, 1));
    env.dispose();
  });

  scenario('a username change mid-probe writes no role for the old session', (
    async,
  ) {
    final env = _Env(async)
      ..reachable.addAll({_home, _outside})
      ..delays[_home] = _second
      ..signIn(_two);
    async.elapse(const Duration(milliseconds: 500));
    env.roles.clear();
    env.reachable.remove(_home);
    env.setConfig(_two.copyWith(username: 'bob'));
    async.elapse(const Duration(seconds: 5));
    expect(env.roles, isNot(contains(ServerAddressRole.internal)));
    expect(env.role, ServerAddressRole.external);
    env.dispose();
  });

  scenario('the periodic home check waits for a visible or playing app', (
    async,
  ) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    env.container
        .read(librarySyncForegroundProvider.notifier)
        .setForeground(false);
    env.reachable.add(_home);
    env.calls.clear();
    async.elapse(const Duration(minutes: 5));
    expect(env.calls, isNot(contains(_home)));
    expect(env.role, ServerAddressRole.external);
    env.container
        .read(librarySyncForegroundProvider.notifier)
        .setForeground(true);
    async.elapse(const Duration(minutes: 5));
    expect(env.role, ServerAddressRole.internal);
    env.dispose();
  });

  scenario('a recheck that joins a running check answers after its own', (
    async,
  ) {
    final env = _Env(async)
      ..reachable.add(_outside)
      ..signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    env.delays[_outside] = _second;
    unawaited(env.controller.retryNow());
    async.elapse(const Duration(milliseconds: 200));
    env.reachable.add(_home);
    ServerAddressRole? roleWhenAnswered;
    unawaited(
      env.controller.recheckHome().then((_) => roleWhenAnswered = env.role),
    );
    async.elapse(const Duration(seconds: 5));
    expect(roleWhenAnswered, ServerAddressRole.internal);
    env.dispose();
  });

  scenario('5G then Wi-Fi: the first check at the Wi-Fi event probes home '
      '(#872)', (async) {
    final env = _Env(async, derivedNetworkType: true)
      ..reachable.addAll({_home, _outside});
    env.connectivity.last.add([ConnectivityResult.mobile]);
    async.flushMicrotasks();
    env.signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    expect(env.calls, isNot(contains(_home)));

    env.calls.clear();
    env.connectivity.last.add([ConnectivityResult.wifi]);
    async.flushMicrotasks();
    // Well inside the 15 s follow-up: only the event's own check counts.
    async.elapse(_second);
    expect(env.calls, contains(_home));
    expect(env.role, ServerAddressRole.internal);
    env.dispose();
  });

  // A new network starts fresh: the dwell guards against flapping on one.
  void joinWifiAfterCellularSwitch(_Env env, FakeAsync async) {
    env.connectivity.last.add([ConnectivityResult.wifi]);
    async.flushMicrotasks();
    env.signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.internal);
    env.connectivity.last.add([ConnectivityResult.mobile]);
    async.flushMicrotasks();
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    async.elapse(const Duration(seconds: 10));
    env.calls.clear();
  }

  scenario('back on Wi-Fi 10 s after leaving it: home at the event, no dwell '
      '(#875)', (async) {
    final env = _Env(async, derivedNetworkType: true)
      ..reachable.addAll({_home, _outside});
    joinWifiAfterCellularSwitch(env, async);
    env.connectivity.last.add([ConnectivityResult.wifi]);
    async.flushMicrotasks();
    async.elapse(_second);
    expect(env.calls, contains(_home));
    expect(env.role, ServerAddressRole.internal);
    env.dispose();
  });

  scenario('back on Wi-Fi before its LAN route is ready: home at the 15 s '
      'follow-up, no dwell (#875)', (async) {
    final env = _Env(async, derivedNetworkType: true)
      ..reachable.addAll({_home, _outside});
    joinWifiAfterCellularSwitch(env, async);
    env.reachable.remove(_home);
    env.connectivity.last.add([ConnectivityResult.wifi]);
    async.flushMicrotasks();
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    env.reachable.add(_home);
    async.elapse(const Duration(seconds: 14));
    expect(env.role, ServerAddressRole.internal);
    env.dispose();
  });

  // Same network, other interfaces: no new network, the dwell stays.
  void stayOutsideInsideDwell(
    List<ConnectivityResult> first,
    List<ConnectivityResult> second,
  ) => scenario('$first then $second inside the dwell keeps the dwell (#875)', (
    async,
  ) {
    final env = _Env(async, derivedNetworkType: true)
      ..reachable.addAll({_home, _outside});
    env.connectivity.last.add([ConnectivityResult.wifi]);
    async.flushMicrotasks();
    env.signIn(_two);
    async.elapse(_second);
    expect(env.role, ServerAddressRole.internal);
    env.reachable.remove(_home);
    unawaited(env.controller.retryNow());
    async.elapse(_second);
    expect(env.role, ServerAddressRole.external);
    env.reachable.add(_home);
    env.connectivity.last.add(first);
    async.flushMicrotasks();
    env.connectivity.last.add(second);
    async.flushMicrotasks();
    async.elapse(const Duration(seconds: 20));
    expect(env.role, ServerAddressRole.external, reason: 'inside the dwell');
    env.dispose();
  });

  stayOutsideInsideDwell(
    [ConnectivityResult.wifi, ConnectivityResult.mobile],
    [ConnectivityResult.wifi],
  );
  stayOutsideInsideDwell(
    [ConnectivityResult.wifi],
    [ConnectivityResult.wifi, ConnectivityResult.vpn],
  );

  // Same network, no event: 'a transport failure inside the dwell keeps a
  // working active address' and 'a healthy outside address is left for home
  // only after the dwell'. Cellular never probes home: 'a cellular-only check
  // never probes home, even when outside fails' and 'cellular never probes
  // home'.
}
