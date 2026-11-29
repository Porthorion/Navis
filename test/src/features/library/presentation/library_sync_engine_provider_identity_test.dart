import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/active_server_address_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/library/data/adaptive_library_sync_coordinator.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/utils/network_usage_meter.dart';

import '../../../../helpers/test_database.dart';

// #872: an address or network switch rebuilds the API client, but the running
// sync engine must survive it; only a different session replaces the engine.

class _Meter extends Mock implements NetworkUsageMeter {}

class _Repository extends Fake implements ServerConfigRepository {}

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

ServerConfigModel _config({
  String url = 'https://music.example.com',
  String username = 'alice',
}) => ServerConfigModel(
  url: url,
  alternateUrl: 'http://192.168.1.20:4533',
  alternateIsInternal: true,
  username: username,
  password: 'secret',
  apiVersion: '1.16.1',
);

Future<HttpServer> _serve([List<String>? hits]) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) {
    hits?.add(request.uri.path);
    request.response.headers.contentType = ContentType.json;
    request.response.write(
      jsonEncode({
        'subsonic-response': {
          'status': 'ok',
          'version': '1.16.1',
          'artists': {'index': <Object>[]},
        },
      }),
    );
    unawaited(request.response.close());
  });
  return server;
}

void main() {
  late ProviderContainer container;
  late _Config config;

  setUp(() {
    final database = createTestDatabase();
    addTearDown(database.close);
    container = ProviderContainer(
      overrides: [
        navisDatabaseProvider.overrideWithValue(database),
        serverConfigStateProvider.overrideWith(
          (ref) => ref.watch(_configProvider),
        ),
        networkTypeProvider.overrideWith((ref) => ref.watch(_networkProvider)),
        networkUsageMeterProvider.overrideWithValue(_Meter()),
        syncIntervalMinutesProvider.overrideWithValue(0),
      ],
    );
    addTearDown(container.dispose);
    config = container.read(_configProvider.notifier)..set(_config());
    container.listen(subsonicApiProvider, (_, _) {});
    container.listen(librarySyncEngineProvider, (_, _) {});
  });

  test('stays the same engine across an address switch', () {
    final engine = container.read(librarySyncEngineProvider);
    final client = container.read(subsonicApiProvider);
    expect(engine, isNotNull);

    container
        .read(activeServerAddressProvider.notifier)
        .use(ServerAddressRole.internal);

    expect(identical(container.read(subsonicApiProvider), client), isFalse);
    expect(
      identical(container.read(librarySyncEngineProvider), engine),
      isTrue,
    );
  });

  test('stays the same engine across a network type change', () {
    final engine = container.read(librarySyncEngineProvider);
    final client = container.read(subsonicApiProvider);

    container.read(_networkProvider.notifier).set(NetworkType.cellular);

    expect(identical(container.read(subsonicApiProvider), client), isFalse);
    expect(
      identical(container.read(librarySyncEngineProvider), engine),
      isTrue,
    );
  });

  test('a different user gets a new engine', () {
    final engine = container.read(librarySyncEngineProvider);
    config.set(_config(username: 'bob'));
    expect(container.read(librarySyncEngineProvider), isNot(same(engine)));
  });

  test('a different server gets a new engine', () {
    final engine = container.read(librarySyncEngineProvider);
    config.set(_config(url: 'https://other.example.com'));
    expect(container.read(librarySyncEngineProvider), isNot(same(engine)));
  });

  test('signing out removes the engine', () {
    expect(container.read(librarySyncEngineProvider), isNotNull);
    config.set(null);
    expect(container.read(librarySyncEngineProvider), isNull);
  });

  // The real chain: the provider disposes the old client (adapter closed) on
  // a switch, and the sync API in flight must carry on with the new one.
  for (final entry in {
    'address switch': (ProviderContainer c) => c
        .read(activeServerAddressProvider.notifier)
        .use(ServerAddressRole.internal),
    'network type change': (ProviderContainer c) =>
        c.read(_networkProvider.notifier).set(NetworkType.cellular),
  }.entries) {
    test('a running sync request survives a ${entry.key}', () async {
      final outside = await _serve();
      final home = await _serve();
      addTearDown(() => outside.close(force: true));
      addTearDown(() => home.close(force: true));
      config.set(
        _config(url: 'http://127.0.0.1:${outside.port}')
            .copyWith(alternateUrl: 'http://127.0.0.1:${home.port}'),
      );
      final api = SubsonicLibrarySyncApi(
        () => container.read(subsonicApiProvider),
      )..beginRun();
      expect(await api.getArtists(), isEmpty);
      entry.value(container);
      expect(await api.getArtists(), isEmpty);
    });
  }

  // Through the provider's own readers (the production wiring): the engine
  // is built once, and each request must read the live client and network type
  // from the container, not a value captured when the engine was created.
  group('provider wiring (#872)', () {
    late List<String> outsideHits;
    late List<String> homeHits;

    Future<void> serveBoth() async {
      outsideHits = [];
      homeHits = [];
      final outside = await _serve(outsideHits);
      final home = await _serve(homeHits);
      addTearDown(() => outside.close(force: true));
      addTearDown(() => home.close(force: true));
      config.set(
        _config(url: 'http://127.0.0.1:${outside.port}')
            .copyWith(alternateUrl: 'http://127.0.0.1:${home.port}'),
      );
    }

    DriftLibrarySyncEngine executorOf(LibrarySyncEngine? engine) =>
        (engine! as AdaptiveLibrarySyncCoordinator).driftExecutor!;

    test(
      'the next request goes to the new address, not the first client',
      () async {
        await serveBoth();
        final engine = container.read(librarySyncEngineProvider);
        await executorOf(engine).observeServerScan(1);
        expect(outsideHits, isNotEmpty);
        expect(homeHits, isEmpty);

        container
            .read(activeServerAddressProvider.notifier)
            .use(ServerAddressRole.internal);
        expect(container.read(librarySyncEngineProvider), same(engine));
        final outsideBefore = outsideHits.length;
        await executorOf(engine).observeServerScan(1);

        expect(homeHits, isNotEmpty);
        expect(outsideHits.length, outsideBefore);
      },
    );

    test('the engine reads the container network type at each use', () async {
      final engine = container.read(librarySyncEngineProvider);
      expect(executorOf(engine).networkType, NetworkType.wifi);
      container.read(_networkProvider.notifier).set(NetworkType.cellular);
      expect(container.read(librarySyncEngineProvider), same(engine));
      expect(executorOf(engine).networkType, NetworkType.cellular);
    });

    test('an engine retired by an account change never uses the new '
        "account's client or network", () async {
      await serveBoth();
      final retired = container.read(librarySyncEngineProvider);
      config.set(
        container.read(_configProvider).requireValue!.copyWith(username: 'bob'),
      );
      final current = container.read(librarySyncEngineProvider);
      expect(current, isNot(same(retired)));
      final hitsBefore = outsideHits.length;

      await executorOf(retired).observeServerScan(1);

      expect(outsideHits.length, hitsBefore);
      expect(homeHits, isEmpty);
      expect(executorOf(retired).networkType, NetworkType.other);
      // The new engine, same server, does reach it.
      await executorOf(current).observeServerScan(1);
      expect(outsideHits.length, greaterThan(hitsBefore));
    });
  });

  test('the engine follows the live network type without a rebuild', () {
    // The engine now outlives network changes, so its hydration and metering
    // choices must read the current type, not the one at creation.
    var live = NetworkType.wifi;
    final engine = DriftLibrarySyncEngine(
      api: SubsonicLibrarySyncApi(() => null),
      database: container.read(navisDatabaseProvider),
      serverConfigRepository: _Repository(),
      networkType: NetworkType.wifi,
      readNetworkType: () => live,
    );
    expect(engine.networkType, NetworkType.wifi);
    live = NetworkType.cellular;
    expect(engine.networkType, NetworkType.cellular);
  });
}
