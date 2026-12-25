import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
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
          syncNetworkPolicyProvider.overrideWith(
            (ref) => _policy(ref.watch(this.network)),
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
}
