import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/active_server_address_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/test_database.dart';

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

const _home = 'http://192.168.1.20:4533';
const _outside = 'https://music.example.com/navidrome';
const _two = ServerConfigModel(
  id: 1,
  url: _outside,
  alternateUrl: _home,
  alternateIsInternal: true,
  username: 'alice',
  password: 'secret',
  apiVersion: '1.16.1',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final config = NotifierProvider<_Config, AsyncValue<ServerConfigModel?>>(
    _Config.new,
  );
  final network = NotifierProvider<_Network, NetworkType>(_Network.new);

  ProviderContainer containerFor(ServerConfigModel? initial) {
    final database = createTestDatabase();
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [
        navisDatabaseProvider.overrideWithValue(database),
        networkTypeProvider.overrideWith((ref) => ref.watch(network)),
        serverConfigStateProvider.overrideWith((ref) => ref.watch(config)),
      ],
    );
    addTearDown(container.dispose);
    container.read(config.notifier).set(initial);
    return container;
  }

  String origin(SubsonicApiClient client) =>
      client.getCoverArtUrl(id: '1').origin;

  test('the client follows the active role while its identity stays', () {
    final container = containerFor(_two);
    container.listen(subsonicApiProvider, (_, _) {});
    final signedIn = container.read(subsonicApiProvider)!;
    expect(
      container.read(activeServerAddressProvider),
      ServerAddressRole.external,
    );
    expect(origin(signedIn), 'https://music.example.com');

    container
        .read(activeServerAddressProvider.notifier)
        .use(ServerAddressRole.internal);
    final atHome = container.read(subsonicApiProvider)!;
    expect(atHome, isNot(same(signedIn)));
    expect(origin(atHome), 'http://192.168.1.20:4533');
    expect(
      signedIn.getCoverArtUrl(id: '1').path,
      '/navidrome/rest/getCoverArt.view',
    );
    expect(atHome.connectionIdentity, signedIn.connectionIdentity);
  });

  test('the graph builds without a provider cycle', () {
    final container = containerFor(_two);
    container.listen(subsonicApiProvider, (_, _) {});
    expect(container.read(pingServerProvider), isNotNull);
    expect(container.read(activeServerAddressProvider), isNotNull);
  });

  test('a two-address config starts on the primary, whatever the network', () {
    final container = containerFor(_two);
    container.listen(subsonicApiProvider, (_, _) {});
    for (final type in [NetworkType.wifi, NetworkType.cellular]) {
      container.read(network.notifier).set(type);
      expect(
        container.read(activeServerAddressProvider),
        ServerAddressRole.external,
      );
      expect(
        origin(container.read(subsonicApiProvider)!),
        'https://music.example.com',
      );
    }
    container
        .read(activeServerAddressProvider.notifier)
        .use(ServerAddressRole.internal);
    container.read(network.notifier).set(NetworkType.wifi);
    expect(
      container.read(activeServerAddressProvider),
      ServerAddressRole.internal,
    );
  });

  test(
    'removing the alternate while it is active falls back to the primary',
    () {
      final container = containerFor(_two);
      container.listen(subsonicApiProvider, (_, _) {});
      container
          .read(activeServerAddressProvider.notifier)
          .use(ServerAddressRole.internal);
      expect(
        origin(container.read(subsonicApiProvider)!),
        'http://192.168.1.20:4533',
      );

      container.read(config.notifier).set(_two.copyWith(alternateUrl: null));
      expect(
        origin(container.read(subsonicApiProvider)!),
        'https://music.example.com',
      );
    },
  );

  test(
    'sync metadata updates keep the client; an address edit rebuilds it',
    () {
      final container = containerFor(_two);
      container.listen(subsonicApiProvider, (_, _) {});
      final original = container.read(subsonicApiProvider)!;
      container
          .read(config.notifier)
          .set(
            _two.copyWith(capabilitiesJson: '{}', lastSynced: DateTime(2026)),
          );
      expect(container.read(subsonicApiProvider), same(original));
      container
          .read(config.notifier)
          .set(_two.copyWith(alternateUrl: 'http://192.168.1.21:4533'));
      expect(container.read(subsonicApiProvider), isNot(same(original)));
    },
  );

  test('a verified address survives network flips and credential edits', () {
    final container = containerFor(_two);
    container.listen(subsonicApiProvider, (_, _) {});
    container
        .read(activeServerAddressProvider.notifier)
        .use(ServerAddressRole.internal);
    container.read(network.notifier).set(NetworkType.cellular);
    container.read(network.notifier).set(NetworkType.wifi);
    container
        .read(config.notifier)
        .set(_two.copyWith(password: 'changed', apiVersion: '1.15.0'));
    expect(
      container.read(activeServerAddressProvider),
      ServerAddressRole.internal,
    );
    expect(
      origin(container.read(subsonicApiProvider)!),
      'http://192.168.1.20:4533',
    );
    // Another account does start over on the signed-in address.
    container.read(config.notifier).set(_two.copyWith(username: 'bob'));
    expect(
      container.read(activeServerAddressProvider),
      ServerAddressRole.external,
    );
  });

  test(
    'the client reports connection failures to the reachability check',
    () async {
      final probed = <String>[];
      final database = createTestDatabase();
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          networkTypeProvider.overrideWith((ref) => ref.watch(network)),
          serverConfigStateProvider.overrideWith((ref) => ref.watch(config)),
          serverAddressProbeProvider.overrideWithValue((
            url,
            auth, {
            required connect,
            required receive,
            expected,
          }) async {
            probed.add(url);
            return (
              type: 'navidrome',
              serverVersion: '1',
              openSubsonic: true,
              version: null,
              error: null,
            );
          }),
        ],
      );
      addTearDown(container.dispose);
      container.read(config.notifier).set(_two);
      container.listen(serverReachabilityControllerProvider, (_, _) {});
      final client = container.read(subsonicApiProvider)!;
      expect(client.onTransportFailure, isNotNull);
      // Failures only start a check once the server counted as online.
      while (container.read(serverReachabilityControllerProvider).status !=
          ServerReachabilityStatus.online) {
        await Future<void>.delayed(Duration.zero);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      probed.clear();
      container.read(subsonicApiProvider)!.onTransportFailure!();
      expect(probed, isNotEmpty);
    },
  );

  test('legacy auth is refused on an active remote http address', () {
    final container = containerFor(_two.copyWith(useLegacyAuth: true));
    container.listen(subsonicApiProvider, (_, _) {});
    expect(
      container.read(activeServerAddressProvider),
      ServerAddressRole.external,
    );
    expect(container.read(subsonicApiProvider), isNotNull);
    container
        .read(activeServerAddressProvider.notifier)
        .use(ServerAddressRole.internal);
    expect(container.read(subsonicApiProvider), isNull);
  });

  test('serverHostsProvider holds the host of each address', () {
    final container = containerFor(_two);
    expect(container.read(serverHostsProvider), {
      'music.example.com',
      '192.168.1.20',
    });
    container.read(config.notifier).set(_two.copyWith(alternateUrl: null));
    expect(container.read(serverHostsProvider), {'music.example.com'});
    container.read(config.notifier).set(null);
    expect(container.read(serverHostsProvider), isEmpty);
  });
}
