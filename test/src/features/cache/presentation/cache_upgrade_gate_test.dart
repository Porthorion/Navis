import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild_provider.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/async_helpers.dart';
import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/stub_library_sync_engine.dart';
import '../../../../helpers/test_database.dart';

class _Value<T> extends Notifier<T> {
  new(this._initial);

  final T _initial;

  @override
  T build() => _initial;

  void set(T value) => state = value;
}

class _Reachability extends ServerReachabilityController {
  new(this._initial);

  final ServerReachabilityStatus _initial;

  @override
  ServerReachabilityState build() => ServerReachabilityState(status: _initial);

  void set(ServerReachabilityStatus status) =>
      state = ServerReachabilityState(status: status);
}

SyncNetworkPolicy _policy(NetworkType type) => resolveSyncNetworkPolicy(
  networkType: type,
  nativeMetered: null,
  backgroundSyncUnmeteredOnly: true,
);

const _online = ServerReachabilityStatus.online;
const _checking = ServerReachabilityStatus.checking;
const _offline = ServerReachabilityStatus.offline;

class _Harness {
  new(
    this.database, {
    ServerReachabilityStatus server = _checking,
    NetworkType network = NetworkType.wifi,
    bool? upgradeRequired = true,
    Duration wait = const Duration(minutes: 1),
    Duration idle = Duration.zero,
  }) : reachability = _Reachability(server) {
    container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: [
          cacheSystemUpgradeRequiredProvider.overrideWith(
            (ref) => ref.watch(required),
          ),
          serverReachabilityControllerProvider.overrideWith(() => reachability),
          // Nothing scans and the sync lease is free.
          librarySyncEngineProvider.overrideWithValue(
            StubLibrarySyncEngine.returning(const LibrarySyncState.idle()),
          ),
          syncNetworkPolicyProvider.overrideWith(
            (ref) => _policy(ref.watch(this.network)),
          ),
          networkReconciliationProvider.overrideWithValue(
            () async => (
              connected: true,
              serverReachable: reachability.state.status == _online,
            ),
          ),
          playbackSnapshotProvider.overrideWith(
            (ref) => Stream.value(
              const PlaybackSnapshot.idle().copyWith(
                playing: ref.watch(playing),
              ),
            ),
          ),
          cacheUpgradeServerWaitProvider.overrideWithValue(wait),
          cacheUpgradeIdleWaitProvider.overrideWithValue(idle),
        ],
      ),
    );
    required = NotifierProvider(() => _Value(upgradeRequired));
    this.network = NotifierProvider(() => _Value(network));
    container.listen(
      cacheUpgradeGateProvider,
      (_, next) => seen.add(next),
      fireImmediately: true,
    );
  }

  final NavisDatabase database;
  final _Reachability reachability;
  late final NotifierProvider<_Value<bool?>, bool?> required;
  late final NotifierProvider<_Value<NetworkType>, NetworkType> network;
  final playing = NotifierProvider<_Value<bool>, bool>(() => _Value(false));
  late final ProviderContainer container;
  final List<bool?> seen = [];

  bool? get gate => container.read(cacheUpgradeGateProvider);

  Future<void> set<T>(NotifierProvider<_Value<T>, T> provider, T value) async {
    container.read(provider.notifier).set(value);
    await drainMicrotasks();
  }

  Future<void> server(ServerReachabilityStatus status) async {
    reachability.set(status);
    await drainMicrotasks();
  }
}

/// An installed 1.5 library in an app of 2.0, with the real reachability,
/// sign-in, sync and rebuild controllers. The rebuild route is mounted while
/// the gate asks for it, as the router does.
class _RealApp {
  new(this.database, this.repository);

  static Future<_RealApp> start(
    NavisDatabase database, {
    Duration idle = Duration.zero,
    void Function(StubLibrarySyncEngine engine)? server,
    List<ConnectivityResult> connection = const [ConnectivityResult.wifi],
  }) async {
    final repository = await seedSyncSession(
      database,
      lastSynced: DateTime.now(),
    );
    await database.cacheSystemStateDao.markVersion(1005);
    await database.appSettingsDao.setLastFullSyncAppBuild(
      currentLibrarySyncModelVersion,
    );
    final app = _RealApp(database, repository);
    await app.insertAlbum();
    app._launch(idle, connection, server);
    await app.settle();
    return app;
  }

  final NavisDatabase database;
  final ServerConfigRepository repository;
  final playing = NotifierProvider<_Value<bool>, bool>(() => _Value(false));
  late ProviderContainer container;
  int pings = 0;
  int syncs = 0;
  late final StubLibrarySyncEngine engine;

  /// What the server does with a ping and with a library sync.
  Future<String> Function() answer = down;
  Future<void> Function() syncing = () async {};

  static Future<String> down() async => throw Exception('unreachable');
  static Future<String> up() async => 'ready';

  void _launch(
    Duration idle,
    List<ConnectivityResult> connection,
    void Function(StubLibrarySyncEngine engine)? server,
  ) {
    const quick = Duration(milliseconds: 5);
    engine = StubLibrarySyncEngine((request, {onProgress}) async {
      syncs++;
      await syncing();
      await insertAlbum();
      final server = (await database.serverDao.getActiveServer())!;
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id),
          currentGeneration: const Value(2),
        ),
      );
      return LibrarySyncState(
        status: LibrarySyncStatus.succeeded,
        stage: LibrarySyncStage.completed,
        completedAt: DateTime.now(),
      );
    });
    container = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: [
          serverConfigRepositoryProvider.overrideWithValue(repository),
          libraryCacheEpochProvider.overrideWith((ref) async => 1006),
          librarySyncEngineProvider.overrideWithValue(engine),
          syncIntervalMinutesProvider.overrideWithValue(60),
          libraryCacheResetServiceProvider.overrideWithValue(
            LibraryCacheResetService(database: database),
          ),
          connectivityProvider.overrideWith((_) => Stream.value(connection)),
          nativeNetworkMeteredProvider.overrideWith((ref) async {
            ref.watch(connectivityProvider);
            await Future<void>.delayed(quick);
            return false;
          }),
          subsonicApiProvider.overrideWithValue(null),
          pingServerProvider.overrideWithValue(() {
            pings++;
            return answer();
          }),
          reachabilityQuickRetryIntervalProvider.overrideWithValue(quick),
          reachabilityRetryIntervalProvider.overrideWithValue(quick * 4),
          playbackSnapshotProvider.overrideWith(
            (ref) => Stream.value(
              const PlaybackSnapshot.idle().copyWith(
                playing: ref.watch(playing),
              ),
            ),
          ),
          cacheUpgradeServerWaitProvider.overrideWithValue(quick * 10),
          cacheUpgradeIdleWaitProvider.overrideWithValue(idle),
        ],
      ),
    );
    server?.call(engine);
    addTearDown(container.dispose);
    ProviderSubscription<Object?>? route;
    container.listen(cacheUpgradeGateProvider, (_, held) {
      route?.close();
      route = held != true
          ? null
          : container.listen(
              requiredLibraryRebuildControllerProvider(
                RequiredLibraryRebuildReason.cacheUpgrade,
              ),
              (_, _) {},
            );
    }, fireImmediately: true);
  }

  Future<void> insertAlbum() => database.libraryDao.upsertAlbums([
    AlbumsTableCompanion.insert(id: 'old', name: 'Old'),
  ]);

  Future<void> settle([int milliseconds = 150]) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  void play({required bool on}) => container.read(playing.notifier).set(on);

  bool? get gate => container.read(cacheUpgradeGateProvider);

  Future<bool> get hasLibrary async =>
      await database.libraryDao.getAlbumById('old') != null;

  Future<bool> get erased =>
      database.cacheSystemStateDao.watchRenewalUnfinished().first;

  Future<int?> get epoch => database.cacheSystemStateDao.getVersion();

  Future<void> signOutKeepingData() async {
    await repository.signOutKeepData();
    await container.read(serverConfigProvider.notifier).refresh();
    await settle();
  }

  Future<void> signIn() async {
    await repository.save(
      const ServerConfigModel(
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
    );
    await container.read(serverConfigProvider.notifier).refresh();
    await settle();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NavisDatabase database;

  Future<_Harness> start({
    ServerReachabilityStatus server = _checking,
    NetworkType network = NetworkType.wifi,
    bool? upgradeRequired = true,
    Duration wait = const Duration(minutes: 1),
    Duration idle = Duration.zero,
  }) async {
    final harness = _Harness(
      database,
      server: server,
      network: network,
      upgradeRequired: upgradeRequired,
      wait: wait,
      idle: idle,
    );
    addTearDown(harness.container.dispose);
    await drainMicrotasks();
    return harness;
  }

  Future<void> eraseLibrary() => database.cacheSystemStateDao.markVersion(
    1,
    id: CacheSystemStateDao.renewalStartedId,
  );

  setUp(() {
    database = createTestDatabase();
    addTearDown(database.close);
  });

  for (final upgradeRequired in [null, false]) {
    test('a renewal that is $upgradeRequired passes through', () async {
      final harness = await start(
        server: _offline,
        upgradeRequired: upgradeRequired,
      );
      expect(harness.gate, upgradeRequired);
    }, skip: !sqliteAvailable);
  }

  test('a reachable server holds the renewal from the start', () async {
    final harness = await start();
    expect(harness.gate, isTrue, reason: 'the first check is pending');
    await harness.server(_online);
    expect(harness.gate, isTrue);
    expect(harness.seen, isNot(contains(false)), reason: 'no app flash');
  }, skip: !sqliteAvailable);

  test('mobile data keeps the renewal up, so it can ask for consent', () async {
    final harness = await start(server: _online, network: NetworkType.cellular);
    expect(harness.gate, isTrue);
  }, skip: !sqliteAvailable);

  test('a device without a network opens the app at once', () async {
    final harness = await start(network: NetworkType.offline);
    expect(harness.gate, isFalse);
  }, skip: !sqliteAvailable);

  test(
    'a confirmed outage opens the app; the renewal returns with the server',
    () async {
      final harness = await start();
      await harness.server(_offline);
      expect(harness.gate, isFalse);
      await harness.server(_checking);
      expect(harness.gate, isFalse);
      await harness.server(_online);
      expect(harness.gate, isTrue);
    },
    skip: !sqliteAvailable,
  );

  test('a server that never answers opens the app after the wait', () async {
    final harness = await start(wait: const Duration(milliseconds: 40));
    expect(harness.gate, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(harness.gate, isFalse);
    await harness.set(harness.playing, true);
    await harness.server(_online);
    expect(harness.gate, isFalse, reason: 'a late answer waits for the music');
  }, skip: !sqliteAvailable);

  test('a short pause does not bring the renewal up', () async {
    const idle = Duration(milliseconds: 200);
    final harness = await start(server: _offline, idle: idle);
    await harness.set(harness.playing, true);
    await harness.server(_online);
    await harness.set(harness.playing, false);
    expect(harness.gate, isFalse);
    await harness.set(harness.playing, true);
    await Future<void>.delayed(idle * 2);
    expect(harness.gate, isFalse, reason: 'the music went on');
    await harness.set(harness.playing, false);
    await Future<void>.delayed(idle * 2);
    expect(harness.gate, isTrue);
  }, skip: !sqliteAvailable);

  test('signing out forgets that the app was opened', () async {
    final harness = await start(server: _offline);
    expect(harness.gate, isFalse);
    await harness.set(harness.required, false);
    await harness.server(_checking);
    await harness.set(harness.required, true);
    expect(harness.gate, isTrue, reason: 'the next account waits anew');
  }, skip: !sqliteAvailable);

  test('the returning server waits for music and mobile data', () async {
    final harness = await start(server: _offline);
    await harness.set(harness.playing, true);
    await harness.server(_online);
    expect(harness.gate, isFalse);
    await harness.set(harness.network, NetworkType.cellular);
    await harness.set(harness.playing, false);
    expect(harness.gate, isFalse);
    await harness.set(harness.network, NetworkType.wifi);
    expect(harness.gate, isTrue);
    await harness.set(harness.playing, true);
    expect(harness.gate, isTrue, reason: 'the renewal is under way');
  }, skip: !sqliteAvailable);

  test(
    'an erased library keeps the renewal up, also after a restart',
    () async {
      final harness = await start(server: _online);
      await eraseLibrary();
      await harness.server(_offline);
      expect(harness.gate, isTrue);

      final restarted = await start(network: NetworkType.offline);
      expect(restarted.gate, isTrue);
      expect(restarted.seen, isNot(contains(false)));

      await database.cacheSystemStateDao.markVersion(1006);
      await drainMicrotasks();
      // The next minor version starts with a whole library again.
      expect(restarted.gate, isFalse);
    },
    skip: !sqliteAvailable,
  );

  for (final (installed, held) in [(1005, true), (1006, false)]) {
    test(
      'a due automatic check on a library of $installed: held $held',
      () async {
        // The real renewal check and sync controller, which wait for each
        // other.
        final repository = await seedSyncSession(
          database,
          lastSynced: DateTime.now().subtract(const Duration(days: 2)),
        );
        final server = (await repository.getActiveServer())!;
        await database.cacheSystemStateDao.markVersion(installed);
        await database.appSettingsDao.setLastFullSyncAppBuild(
          currentLibrarySyncModelVersion,
        );
        final engine = StubLibrarySyncEngine(
          (request, {onProgress}) async => LibrarySyncState(
            status: LibrarySyncStatus.succeeded,
            stage: LibrarySyncStage.completed,
            completedAt: DateTime.now(),
          ),
        );
        final container = ProviderContainer(
          overrides: withTestDatabase(
            database,
            overrides: [
              serverConfigStateProvider.overrideWithValue(AsyncData(server)),
              libraryCacheEpochProvider.overrideWith((ref) async => 1006),
              librarySyncEngineProvider.overrideWithValue(engine),
              syncIntervalMinutesProvider.overrideWithValue(60),
              networkTypeProvider.overrideWithValue(NetworkType.wifi),
              syncNetworkPolicyProvider.overrideWithValue(
                _policy(NetworkType.wifi),
              ),
              serverReachabilityControllerProvider.overrideWith(
                () => _Reachability(_online),
              ),
            ],
          ),
        );
        addTearDown(container.dispose);
        final sync = container.read(librarySyncControllerProvider.notifier);
        addTearDown(sync.cancelAndWait);
        container.listen(cacheUpgradeGateProvider, (_, _) {});
        await drainMicrotasks(turns: 40);
        expect(container.read(cacheUpgradeGateProvider), held);
        expect(engine.requests, hasLength(held ? 0 : 1));
        expect(engine.automaticRequests, hasLength(held ? 0 : 1));
      },
      skip: !sqliteAvailable,
    );
  }

  group('with the real controllers', () {
    test('a server that died during the music erases nothing', () async {
      final app = await _RealApp.start(database);
      expect(app.gate, isFalse, reason: 'no server, so the app is open');

      app.play(on: true);
      app.answer = _RealApp.up;
      await app.settle();
      final container = app.container;
      expect(
        container.read(serverReachabilityControllerProvider).status,
        _online,
      );

      app.answer = _RealApp.down;
      final pings = app.pings;
      await app.settle();
      expect(app.pings, pings, reason: 'no check while music plays');
      app.play(on: false);
      await app.settle();
      expect(app.pings, greaterThan(pings));
      expect(app.gate, isFalse);
      expect(await app.erased, isFalse);
      expect(await app.hasLibrary, isTrue);
      expect(app.syncs, 0);

      app.answer = _RealApp.up;
      await app.settle(300);
      expect(app.syncs, 1);
      expect(await app.epoch, 1006);
      expect(app.gate, isFalse);
    }, skip: !sqliteAvailable);

    test('music that starts during the check keeps the app open', () async {
      final app = await _RealApp.start(database);
      app.play(on: true);
      app.answer = _RealApp.up;
      await app.settle();
      final answer = Completer<String>();
      app.answer = () => answer.future;
      final pings = app.pings;
      app.play(on: false);
      await app.settle();
      expect(app.pings, pings + 1);
      app.play(on: true);
      await app.settle(20);
      app.answer = _RealApp.up;
      answer.complete('ready');
      await app.settle();
      expect(app.gate, isFalse);
      expect(await app.hasLibrary, isTrue);
      expect(app.syncs, 0);
    }, skip: !sqliteAvailable);

    test('a check that gets no answer is repeated later', () async {
      final app = await _RealApp.start(database);
      app.play(on: true);
      app.answer = _RealApp.up;
      await app.settle();
      final answer = Completer<String>();
      app.answer = () => answer.future;
      app.play(on: false);
      // The reconciliation gives up on the server after five seconds.
      await app.settle(5300);
      expect(app.gate, isFalse);
      expect(await app.hasLibrary, isTrue);
      app.answer = _RealApp.up;
      answer.complete('ready');
      await app.settle(300);
      expect(app.syncs, 1);
      expect(await app.epoch, 1006);
    }, skip: !sqliteAvailable);

    test('the check does not cancel itself on a VPN-only link', () async {
      // While metering is read again, such a link counts as metered.
      final app = await _RealApp.start(
        database,
        idle: const Duration(milliseconds: 30),
        connection: const [ConnectivityResult.vpn],
      );
      app.answer = _RealApp.up;
      await app.settle(400);
      expect(app.syncs, 1);
      expect(await app.epoch, 1006);
    }, skip: !sqliteAvailable);

    test('signing out with kept data leaves the renewal due', () async {
      final app = await _RealApp.start(database);
      expect(app.gate, isFalse);
      await app.signOutKeepingData();
      expect(await app.epoch, 1005);

      app.answer = _RealApp.up;
      await app.signIn();
      await app.settle();
      expect(app.syncs, 1);
      expect(await app.epoch, 1006);
    }, skip: !sqliteAvailable);

    test('a rebuild left by signing out resumes with the account', () async {
      final app = await _RealApp.start(database);
      final sync = Completer<void>();
      app
        ..syncing = (() => sync.future)
        ..answer = _RealApp.up;
      await app.settle();
      expect(app.syncs, 1);
      expect(await app.erased, isTrue);
      expect(await app.hasLibrary, isFalse);

      await app.signOutKeepingData();
      sync.completeError(Exception('cancelled'));
      app.answer = _RealApp.down;
      await app.settle();
      expect(await app.epoch, 1005);
      expect(await app.erased, isTrue);

      await app.signIn();
      expect(app.gate, isTrue, reason: 'there is no library to open');
      app
        ..syncing = (() async {})
        ..answer = _RealApp.up;
      await app.settle(300);
      expect(await app.hasLibrary, isTrue);
      expect(await app.epoch, 1006);
      expect(app.gate, isFalse);
    }, skip: !sqliteAvailable);

    for (final (name, block, unblock) in [
      (
        'a running library scan',
        (StubLibrarySyncEngine e) => e.scanning = true,
        (StubLibrarySyncEngine e) => e.scanning = false,
      ),
      (
        'a held sync lease',
        (StubLibrarySyncEngine e) => e.leaseFree = false,
        (StubLibrarySyncEngine e) => e.leaseFree = true,
      ),
    ]) {
      test('$name keeps the old library, then rebuilds by itself', () async {
        final app = await _RealApp.start(
          database,
          idle: const Duration(milliseconds: 20),
          server: block,
        );
        app.answer = _RealApp.up;
        final seen = <bool?>[];
        app.container.listen(
          cacheUpgradeGateProvider,
          (_, next) => seen.add(next),
        );
        await app.settle(600);
        expect(await app.hasLibrary, isTrue);
        expect(await app.erased, isFalse);
        expect(app.gate, isFalse);
        expect(app.syncs, 0);
        seen.clear();
        await app.settle(300);
        expect(seen, isEmpty, reason: 'no full screen while it cannot start');
        unblock(app.engine);
        await app.settle(600);
        expect(app.syncs, 1);
        expect(await app.epoch, 1006);
        expect(app.gate, isFalse);
      }, skip: !sqliteAvailable);
    }

    test('a wiping sign-out leaves no renewal to the next account', () async {
      final app = await _RealApp.start(database);
      await database.cacheSystemStateDao.markVersion(
        1,
        id: CacheSystemStateDao.renewalStartedId,
      );
      await ServerDataResetService(database: database).reset();
      await app.repository.clear();
      await app.signIn();
      expect(await app.epoch, 1006);
      expect(await app.erased, isFalse);
      expect(app.gate, isFalse);
    }, skip: !sqliteAvailable);
  });
}
