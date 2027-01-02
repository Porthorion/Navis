import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/sync_write_fence.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/features/library/data/sync_lease_process.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/features/library/data/adaptive_library_sync_coordinator.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/initial_server_sync_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/cache/data/cache_system_upgrade_service.dart';
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../../helpers/test_database.dart';
import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/reachability_fakes.dart';
import '../../../../helpers/async_helpers.dart';
import '../../../../helpers/stub_library_sync_engine.dart';

class _ControlledSync extends LibrarySyncController {
  new(this.result, {this.beforeResult, this.activeCatalog});

  LibrarySyncState result;
  final Future<void> Function()? beforeResult;
  final Future<void>? activeCatalog;
  final List<bool> meteredGrants = <bool>[];
  int resumes = 0;
  final confirmations = <HeldDeletionConfirmation?>[];

  @override
  void resumeAfterCacheRenewal() => resumes++;

  @override
  Future<void> waitForActiveCatalogSync() async => await activeCatalog;
  final List<String> methods = <String>[];
  int get calls => methods.length;

  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncNow({bool allowMeteredBroadOverride = false}) =>
      _run('syncNow', allowMeteredBroadOverride);

  @override
  Future<LibrarySyncState> forceFullSync({
    bool allowMeteredBroadOverride = false,
  }) => _run('forceFullSync', allowMeteredBroadOverride);

  @override
  Future<LibrarySyncState> resetCachesAndRebuildLibrary({
    bool allowMeteredBroadOverride = false,
  }) => _run('resetCachesAndRebuildLibrary', allowMeteredBroadOverride);

  @override
  Future<LibrarySyncState> repairLibrary({
    bool allowMeteredBroadOverride = false,
    HeldDeletionConfirmation? confirmation,
  }) {
    confirmations.add(confirmation);
    return _run('repairLibrary', allowMeteredBroadOverride);
  }

  Future<LibrarySyncState> _run(
    String method,
    bool allowMeteredBroadOverride,
  ) async {
    methods.add(method);
    meteredGrants.add(allowMeteredBroadOverride);
    await beforeResult?.call();
    return resultFor(method);
  }

  LibrarySyncState resultFor(String method) => result;
}

/// The rebuild's runs, sent to the real coordinator as the sync controller
/// sends them.
class _EngineSync extends _ControlledSync {
  new(this.engine) : super(const LibrarySyncState.idle());

  final AdaptiveLibrarySyncCoordinator engine;
  LibrarySyncState? last;

  Future<LibrarySyncState> _send(
    String method, {
    SyncRunOrigin origin = SyncRunOrigin.settingsRepair,
    HeldDeletionConfirmation? confirmation,
  }) async {
    methods.add(method);
    return last = await engine.requestSync(
      LibrarySyncRequest(
        intent: SyncRunIntent.repairLibrary,
        origin: origin,
        confirmsHeldDeletion: confirmation,
      ),
    );
  }

  @override
  Future<LibrarySyncState> forceFullSync({
    bool allowMeteredBroadOverride = false,
  }) => _send('forceFullSync');

  @override
  Future<LibrarySyncState> resetCachesAndRebuildLibrary({
    bool allowMeteredBroadOverride = false,
  }) => _send('resetCachesAndRebuildLibrary', origin: SyncRunOrigin.cacheReset);

  @override
  Future<LibrarySyncState> repairLibrary({
    bool allowMeteredBroadOverride = false,
    HeldDeletionConfirmation? confirmation,
  }) {
    confirmations.add(confirmation);
    return _send('repairLibrary', confirmation: confirmation);
  }
}

/// A check is running while the rebuild starts, until [running] ends.
class _BusySync extends _ControlledSync {
  new(this.running) : super(_publishedIncompleteAlbum);

  final Completer<void> running;
  int cancels = 0;

  @override
  bool get hasActiveCatalogSync => !running.isCompleted;

  @override
  Future<void> waitForActiveCatalogSync() => running.future;

  @override
  void cancelSync() => cancels++;
}

/// Models the engine difference behind first setup with a committed catalog:
/// incremental discovery never publishes a catalog in its own run, while the
/// explicit full scan does.
class _PublishingFullScanSync extends _ControlledSync {
  new() : super(_publishedIncompleteAlbum);

  @override
  LibrarySyncState resultFor(String method) => method == 'forceFullSync'
      ? _publishedIncompleteAlbum
      : _publishedIncompleteAlbum.copyWith(catalogPublishedThisRun: false);
}

const _publishedIncompleteAlbum = LibrarySyncState(
  status: LibrarySyncStatus.partial,
  stage: LibrarySyncStage.completed,
  metadataReady: true,
  pendingHydrationCount: 1,
  onlyIncompleteAlbumDetails: true,
  catalogPublishedThisRun: true,
);

/// Releasing the lease fails once, after the action ran.
class _FailingRelease extends StubLibrarySyncEngine {
  new() : super.returning(const LibrarySyncState.idle());

  bool fail = true;

  @override
  Future<bool> withSyncLease(
    Future<void> Function() action, {
    bool preemptWorker = true,
  }) async {
    await action();
    if (fail) {
      fail = false;
      throw StateError('release');
    }
    return true;
  }
}

class _CountingCacheReset extends LibraryCacheResetService {
  new(
    NavisDatabase database, {
    Future<void> Function()? clearCoverArt,
    super.clearIntegrationMatches,
  }) : super(database: database, clearCoverArt: clearCoverArt ?? () async {});

  int resets = 0;

  Object? failOnce;

  @override
  Future<void> reset({int? renewalEpoch}) {
    final error = failOnce;
    if (error != null) {
      failOnce = null;
      return Future<void>.error(error);
    }
    resets++;
    return super.reset(renewalEpoch: renewalEpoch);
  }
}

class _AfterErase extends _CountingCacheReset {
  new(super.database, this.after);
  final Future<void> Function() after;

  @override
  Future<void> reset({int? renewalEpoch}) async {
    await super.reset(renewalEpoch: renewalEpoch);
    await after();
  }
}

/// The database is locked for the first [failures] stamps.
class _LockedStamp extends CacheSystemUpgradeService {
  new({
    required super.database,
    required LibraryCacheResetService cacheReset,
    required this.failures,
  }) : super(
         cacheResetService: cacheReset,
         triggerFullLibraryScan: () async => false,
         currentEpoch: () async => 1004,
         hasCommittedCatalog: () async => true,
       );

  int failures;

  @override
  Future<void> markCurrentVersionAfterSuccessfulScan() {
    if (failures-- > 0) {
      throw SqliteException(extendedResultCode: 5, message: 'locked');
    }
    return super.markCurrentVersionAfterSuccessfulScan();
  }
}

/// Loses the server while the old library is being erased.
class _DroppingCacheReset extends _CountingCacheReset {
  new(super.database, this.drop);

  final void Function() drop;

  @override
  Future<void> reset({int? renewalEpoch}) async {
    await super.reset(renewalEpoch: renewalEpoch);
    drop();
  }
}

class _FailingCacheReset extends LibraryCacheResetService {
  new(NavisDatabase database, this.error)
    : super(database: database, clearCoverArt: () async {});

  final Object error;

  @override
  Future<void> reset({int? renewalEpoch}) => Future<void>.error(error);
}

class _GatedSignOut implements SignOutService {
  @override
  Future<void> get pendingSignOut async {}

  final Completer<void> gate = Completer<void>();
  int calls = 0;
  bool? lastWipeLocalData;

  @override
  Future<void> signOut({required bool wipeLocalData}) {
    calls++;
    lastWipeLocalData = wipeLocalData;
    return gate.future;
  }
}

class _SignedOutServerConfig extends ServerConfigNotifier {
  @override
  Future<ServerConfigModel?> build() async => null;

  @override
  Future<void> refresh() async {}
}

Future<(NavisDatabase, ServerConfigModel)> _committedCatalog() async {
  final database = createTestDatabase();
  addTearDown(database.close);
  await database.serverDao.saveServer(
    ServerConfigTableCompanion.insert(
      url: 'https://example.test',
      username: 'fixture',
      apiVersion: '1.16.1',
    ),
  );
  final server = (await database.serverDao.getActiveServer())!;
  await database.librarySyncDao.writeState(
    LibrarySyncStateTableCompanion(
      serverId: Value(server.id),
      currentGeneration: const Value(2),
    ),
  );
  return (
    database,
    ServerConfigModel(
      id: server.id,
      url: server.url,
      username: server.username,
      password: 'fixture',
      apiVersion: server.apiVersion,
    ),
  );
}

Future<void> _insertIncompleteAlbum(NavisDatabase database) {
  return database.libraryDao.upsertAlbums([
    AlbumsTableCompanion.insert(
      id: 'incomplete',
      name: 'Incomplete',
      songsHydrated: const Value(false),
    ),
  ]);
}

class _MutableReachability extends ServerReachabilityController {
  new(this.initial);

  final ServerReachabilityStatus initial;

  @override
  ServerReachabilityState build() => ServerReachabilityState(status: initial);

  void set(ServerReachabilityStatus status) =>
      state = ServerReachabilityState(status: status);

  /// False: the server is still called online but no longer answers.
  bool answers = true;

  /// Runs while a check is under way.
  Future<void> Function()? duringCheck;

  @override
  Future<void> retryNow() async {
    await duringCheck?.call();
    if (answers && state.status == ServerReachabilityStatus.online) {
      state = state.copyWith(lastOnlineAt: DateTime.now());
    }
  }
}

/// A server that does not answer until [goGated], then answers with [answer].
class _RetryRig {
  new(this.sync);

  final _ControlledSync sync;
  late final ProviderContainer container;
  final statuses = <RequiredLibraryRebuildStatus>[];
  final answer = Completer<String>();
  bool _gated = false;
  int pings = 0;

  void goGated() => _gated = true;

  Future<String> ping() {
    if (!_gated) return Future.error(Exception('Away'));
    pings++;
    return answer.future;
  }
}

class _Session extends Notifier<AsyncValue<ServerConfigModel?>> {
  new(this.initial);

  final ServerConfigModel initial;

  @override
  AsyncValue<ServerConfigModel?> build() => AsyncData(initial);

  void set(ServerConfigModel? server) => state = AsyncData(server);
}

final _sessionProvider =
    NotifierProvider<_Session, AsyncValue<ServerConfigModel?>>(
      () => throw UnimplementedError('Override with the test session.'),
    );

const _wifi = SyncNetworkPolicy(
  networkType: NetworkType.wifi,
  isMetered: false,
  allowsBackgroundSync: true,
  allowsHardProbe: true,
  allowsInteractiveHydration: true,
);

ProviderContainer _setupContainer({
  required NavisDatabase database,
  required ServerConfigModel server,
  required _ControlledSync sync,
  SyncNetworkPolicy policy = _wifi,
  Override? policyOverride,
  List<Override> extra = const <Override>[],
  LibraryCacheResetService? cacheReset,
  Override? session,
  Override? reachability,
  LibrarySyncEngine? engine,
  bool realGate = false,
  Future<int?> Function()? upgradeEpoch,
  CacheSystemUpgradeService? upgradeService,
  bool noEngine = false,
}) => ProviderContainer(
  overrides: [
    // The router only shows the renewal screen while the gate holds it.
    if (!realGate) cacheUpgradeGateProvider.overrideWith(_HeldGate.new),
    librarySyncEngineProvider.overrideWithValue(
      noEngine ? null : engine ?? _freeEngine(),
    ),
    libraryCacheEpochProvider.overrideWith((ref) async => 1004),
    ...extra,
    navisDatabaseProvider.overrideWithValue(database),
    session ?? serverConfigStateProvider.overrideWithValue(AsyncData(server)),
    reachability ??
        serverReachabilityControllerProvider.overrideWith(
          OnlineReachability.new,
        ),
    policyOverride ?? syncNetworkPolicyProvider.overrideWithValue(policy),
    librarySyncControllerProvider.overrideWith(() => sync),
    libraryCacheResetServiceProvider.overrideWithValue(
      cacheReset ??
          LibraryCacheResetService(
            database: database,
            clearCoverArt: () async {},
          ),
    ),
    cacheSystemUpgradeServiceProvider.overrideWithValue(
      upgradeService ??
          CacheSystemUpgradeService(
            database: database,
            cacheResetService:
                cacheReset ??
                LibraryCacheResetService(
                  database: database,
                  clearCoverArt: () async {},
                ),
            triggerFullLibraryScan: () async => false,
            currentEpoch: upgradeEpoch ?? () async => 1004,
            hasCommittedCatalog: () async => true,
          ),
    ),
  ],
);

class _HeldGate extends CacheUpgradeGate {
  @override
  bool? build() => true;

  void open() => state = false;
}

/// Nothing scans and the sync lease is free.
StubLibrarySyncEngine _freeEngine() =>
    StubLibrarySyncEngine.returning(const LibrarySyncState.idle());

/// Keeps the rebuild's retry timers instead of running them; anything shorter
/// than a second runs as usual.
class _Timers {
  final _all = <_HeldTimer>[];

  Future<void> run(Future<void> Function() body) => runZoned(
    body,
    zoneSpecification: ZoneSpecification(
      createTimer: (self, parent, zone, duration, callback) {
        if (duration < const Duration(seconds: 1)) {
          return parent.createTimer(zone, duration, callback);
        }
        final timer = _HeldTimer(duration, self.bindCallbackGuarded(callback));
        _all.add(timer);
        return timer;
      },
    ),
  );

  List<Duration> get waiting => [
    for (final timer in _all)
      if (timer.isActive) timer.duration,
  ];

  /// Fires the one waiting timer.
  Future<void> fire() async {
    final timer = _all.singleWhere((timer) => timer.isActive);
    timer.cancel();
    timer.callback();
    await drainMicrotasks(turns: 60);
  }
}

class _HeldTimer implements Timer {
  new(this.duration, this.callback);

  final Duration duration;
  final void Function() callback;

  @override
  bool isActive = true;

  @override
  int get tick => 0;

  @override
  void cancel() => isActive = false;
}

/// Holds the route-scoped controller as the mounted screen does.
ProviderSubscription<RequiredLibraryRebuildState> _mount(
  ProviderContainer container,
  RequiredLibraryRebuildReason reason,
) => container.listen(
  requiredLibraryRebuildControllerProvider(reason),
  (_, _) {},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final reason in [
    RequiredLibraryRebuildReason.initialLogin,
    RequiredLibraryRebuildReason.cacheUpgrade,
  ]) {
    test('$reason pending ping resumes without reporting offline', () async {
      final (database, server) = await _committedCatalog();
      final ping = Completer<String>();
      final sync = _ControlledSync(
        _publishedIncompleteAlbum,
        beforeResult: () => _insertIncompleteAlbum(database),
      );
      final container = _setupContainer(
        database: database,
        server: server,
        sync: sync,
        reachability: serverReachabilityControllerProvider.overrideWith(
          ServerReachabilityController.new,
        ),
        extra: [
          pingServerProvider.overrideWithValue(() => ping.future),
          connectivityProvider.overrideWith((_) => const Stream.empty()),
        ],
      );
      addTearDown(container.dispose);
      final provider = requiredLibraryRebuildControllerProvider(reason);
      final statuses = <RequiredLibraryRebuildStatus>[];
      container.listen(provider, (_, next) => statuses.add(next.status));
      await drainMicrotasks(turns: 8);
      expect(sync.calls, 0);
      expect(
        container.read(provider).status,
        isNot(RequiredLibraryRebuildStatus.waitingForNetwork),
      );

      ping.complete('ready');
      await drainMicrotasks(turns: 20);
      expect(sync.calls, 1);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.complete,
      );
      expect(
        statuses,
        isNot(contains(RequiredLibraryRebuildStatus.waitingForNetwork)),
      );
    }, skip: !sqliteAvailable);
  }

  test(
    'checking waits for confirmed failure before reporting offline',
    () async {
      final (database, server) = await _committedCatalog();
      final firstPing = Completer<String>();
      final secondPing = Completer<String>();
      var probes = 0;
      final sync = _ControlledSync(const LibrarySyncState.idle());
      final container = _setupContainer(
        database: database,
        server: server,
        sync: sync,
        reachability: serverReachabilityControllerProvider.overrideWith(
          ServerReachabilityController.new,
        ),
        extra: [
          pingServerProvider.overrideWithValue(
            () => ++probes == 1 ? firstPing.future : secondPing.future,
          ),
          connectivityProvider.overrideWith((_) => const Stream.empty()),
          reachabilityQuickRetryIntervalProvider.overrideWithValue(
            Duration.zero,
          ),
        ],
      );
      addTearDown(container.dispose);
      const reason = RequiredLibraryRebuildReason.initialLogin;
      final provider = requiredLibraryRebuildControllerProvider(reason);
      _mount(container, reason);
      await drainMicrotasks();
      firstPing.completeError(Exception('First probe failed'));
      await drainMicrotasks();
      expect(probes, 2);
      expect(
        container.read(provider).status,
        isNot(RequiredLibraryRebuildStatus.waitingForNetwork),
      );

      secondPing.completeError(Exception('Confirmed failure'));
      await drainMicrotasks();
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.waitingForNetwork,
      );
      expect(sync.calls, 0);
    },
    skip: !sqliteAvailable,
  );

  test('offline policy waits immediately despite a pending ping', () async {
    final (database, server) = await _committedCatalog();
    final sync = _ControlledSync(const LibrarySyncState.idle());
    final container = _setupContainer(
      database: database,
      server: server,
      sync: sync,
      policy: resolveSyncNetworkPolicy(
        networkType: NetworkType.offline,
        nativeMetered: false,
        backgroundSyncUnmeteredOnly: true,
      ),
      reachability: serverReachabilityControllerProvider.overrideWith(
        () => StaticReachabilityController(
          const ServerReachabilityState(
            status: ServerReachabilityStatus.checking,
          ),
        ),
      ),
    );
    addTearDown(container.dispose);
    const reason = RequiredLibraryRebuildReason.initialLogin;
    _mount(container, reason);
    await drainMicrotasks();
    expect(
      container.read(requiredLibraryRebuildControllerProvider(reason)).status,
      RequiredLibraryRebuildStatus.waitingForNetwork,
    );
    expect(sync.calls, 0);
  }, skip: !sqliteAvailable);

  test(
    'policy changes during checking wait and resume automatically',
    () async {
      final (database, server) = await _committedCatalog();
      final ping = Completer<String>();
      var policy = _wifi;
      final sync = _ControlledSync(
        _publishedIncompleteAlbum,
        beforeResult: () => _insertIncompleteAlbum(database),
      );
      final container = _setupContainer(
        database: database,
        server: server,
        sync: sync,
        policyOverride: syncNetworkPolicyProvider.overrideWith((_) => policy),
        reachability: serverReachabilityControllerProvider.overrideWith(
          ServerReachabilityController.new,
        ),
        extra: [
          pingServerProvider.overrideWithValue(() => ping.future),
          connectivityProvider.overrideWith((_) => const Stream.empty()),
        ],
      );
      addTearDown(container.dispose);
      const reason = RequiredLibraryRebuildReason.initialLogin;
      final provider = requiredLibraryRebuildControllerProvider(reason);
      _mount(container, reason);
      await drainMicrotasks();
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.checkingNetwork,
      );

      policy = resolveSyncNetworkPolicy(
        networkType: NetworkType.offline,
        nativeMetered: false,
        backgroundSyncUnmeteredOnly: true,
      );
      container.invalidate(syncNetworkPolicyProvider);
      await drainMicrotasks();
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.waitingForNetwork,
      );
      expect(sync.calls, 0);

      policy = _wifi;
      container.invalidate(syncNetworkPolicyProvider);
      await drainMicrotasks();
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.checkingNetwork,
      );
      ping.complete('ready');
      await drainMicrotasks(turns: 20);
      expect(sync.calls, 1);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.complete,
      );
    },
    skip: !sqliteAvailable,
  );

  for (final cancel in [false, true]) {
    test(
      'pending ping publishes nothing after ${cancel ? 'cancellation' : 'session change'}',
      () async {
        final (database, server) = await _committedCatalog();
        final ping = Completer<String>();
        final signOut = _GatedSignOut();
        final sync = _ControlledSync(const LibrarySyncState.idle());
        final container = _setupContainer(
          database: database,
          server: server,
          sync: sync,
          session: serverConfigStateProvider.overrideWith(
            (ref) => ref.watch(_sessionProvider),
          ),
          reachability: serverReachabilityControllerProvider.overrideWith(
            ServerReachabilityController.new,
          ),
          extra: [
            _sessionProvider.overrideWith(() => _Session(server)),
            pingServerProvider.overrideWithValue(() => ping.future),
            connectivityProvider.overrideWith((_) => const Stream.empty()),
            signOutServiceProvider.overrideWithValue(signOut),
            serverConfigProvider.overrideWith(_SignedOutServerConfig.new),
          ],
        );
        addTearDown(container.dispose);
        const reason = RequiredLibraryRebuildReason.initialLogin;
        final provider = requiredLibraryRebuildControllerProvider(reason);
        final statuses = <RequiredLibraryRebuildStatus>[];
        container.listen(provider, (_, next) => statuses.add(next.status));
        await drainMicrotasks();
        final cancelling = cancel
            ? container.read(provider.notifier).cancelAndSignOut()
            : null;
        if (!cancel) container.read(_sessionProvider.notifier).set(null);
        await drainMicrotasks();
        statuses.clear();

        ping.complete('ready');
        await drainMicrotasks(turns: 8);
        expect(statuses, isEmpty);
        expect(sync.calls, 0);
        if (cancel) {
          container.read(_sessionProvider.notifier).set(null);
          signOut.gate.complete();
          await cancelling;
        }
      },
      skip: !sqliteAvailable,
    );
  }

  test('offline setup waits without starting catalog sync', () async {
    final (database, server) = await _committedCatalog();
    final sync = _ControlledSync(const LibrarySyncState.idle());
    final container = _setupContainer(
      database: database,
      server: server,
      sync: sync,
      reachability: serverReachabilityControllerProvider.overrideWith(
        () => StaticReachabilityController(
          const ServerReachabilityState(
            status: ServerReachabilityStatus.offline,
          ),
        ),
      ),
    );
    addTearDown(container.dispose);
    const reason = RequiredLibraryRebuildReason.initialLogin;
    _mount(container, reason);
    await drainMicrotasks();
    expect(sync.calls, 0);
    expect(
      container.read(requiredLibraryRebuildControllerProvider(reason)).status,
      RequiredLibraryRebuildStatus.waitingForNetwork,
    );
  }, skip: !sqliteAvailable);

  test('a first setup goes on by itself when the server returns', () async {
    final (database, server) = await _committedCatalog();
    late _MutableReachability reachability;
    final sync = _ControlledSync(const LibrarySyncState.idle());
    final container = _setupContainer(
      database: database,
      server: server,
      sync: sync,
      reachability: serverReachabilityControllerProvider.overrideWith(
        () => reachability = _MutableReachability(
          ServerReachabilityStatus.offline,
        ),
      ),
    );
    addTearDown(container.dispose);
    _mount(container, RequiredLibraryRebuildReason.initialLogin);
    await drainMicrotasks();
    expect(sync.calls, 0);

    reachability.set(ServerReachabilityStatus.online);
    await drainMicrotasks(turns: 60);
    expect(sync.calls, 1);
  }, skip: !sqliteAvailable);

  group('Retry while the server is called offline', () {
    const reason = RequiredLibraryRebuildReason.initialLogin;
    final provider = requiredLibraryRebuildControllerProvider(reason);

    /// The real reachability controller, brought to its confirmed offline
    /// state. Later pings wait for [_RetryRig.answer].
    Future<_RetryRig> offline({SyncNetworkPolicy policy = _wifi}) async {
      final (database, server) = await _committedCatalog();
      final rig = _RetryRig(
        _ControlledSync(
          _publishedIncompleteAlbum,
          beforeResult: () => _insertIncompleteAlbum(database),
        ),
      );
      rig.container = _setupContainer(
        database: database,
        server: server,
        sync: rig.sync,
        policy: policy,
        session: serverConfigStateProvider.overrideWith(
          (ref) => ref.watch(_sessionProvider),
        ),
        reachability: serverReachabilityControllerProvider.overrideWith(
          ServerReachabilityController.new,
        ),
        extra: [
          _sessionProvider.overrideWith(() => _Session(server)),
          pingServerProvider.overrideWithValue(rig.ping),
          connectivityProvider.overrideWith((_) => const Stream.empty()),
          reachabilityQuickRetryIntervalProvider.overrideWithValue(
            Duration.zero,
          ),
        ],
      );
      addTearDown(rig.container.dispose);
      rig.container.listen(
        provider,
        (_, next) => rig.statuses.add(next.status),
      );
      await drainMicrotasks(turns: 60);
      expect(
        rig.container.read(serverReachabilityControllerProvider).status,
        ServerReachabilityStatus.offline,
      );
      rig.goGated();
      return rig;
    }

    test('asks at once and rebuilds once when it is back', () async {
      final rig = await offline();
      final retry = rig.container.read(provider.notifier).retry();
      await drainMicrotasks(turns: 20);
      expect(rig.pings, 1);
      await retry;

      rig.answer.complete('ready');
      await drainMicrotasks(turns: 60);
      expect(rig.pings, 1);
      expect(rig.sync.calls, 1);
      expect(
        rig.container.read(provider).status,
        RequiredLibraryRebuildStatus.complete,
      );
    }, skip: !sqliteAvailable);

    test('pressed twice joins the check and keeps waiting', () async {
      final rig = await offline();
      final controller = rig.container.read(provider.notifier);
      unawaited(controller.retry());
      await drainMicrotasks();
      unawaited(controller.retry());
      await drainMicrotasks();
      expect(rig.pings, 1);

      rig.answer.completeError(Exception('Still away'));
      await drainMicrotasks(turns: 60);
      expect(rig.pings, 1);
      expect(rig.sync.calls, 0);
      expect(
        rig.container.read(provider).status,
        RequiredLibraryRebuildStatus.waitingForNetwork,
      );
      expect(
        rig.statuses,
        isNot(contains(RequiredLibraryRebuildStatus.failed)),
      );
      expect(rig.container.read(_sessionProvider).value, isNotNull);
    }, skip: !sqliteAvailable);

    test('stays waiting while the device has no network', () async {
      final rig = await offline(
        policy: resolveSyncNetworkPolicy(
          networkType: NetworkType.offline,
          nativeMetered: false,
          backgroundSyncUnmeteredOnly: true,
        ),
      );
      unawaited(rig.container.read(provider.notifier).retry());
      await drainMicrotasks();
      rig.answer.complete('ready');
      await drainMicrotasks(turns: 60);
      expect(rig.sync.calls, 0);
      expect(
        rig.container.read(provider).status,
        RequiredLibraryRebuildStatus.waitingForNetwork,
      );
    }, skip: !sqliteAvailable);

    test('throws nothing when signed out while the check runs', () async {
      final rig = await offline();
      unawaited(rig.container.read(provider.notifier).retry());
      await drainMicrotasks();
      rig.container.read(_sessionProvider.notifier).set(null);
      await drainMicrotasks();
      rig.answer.complete('ready');
      await drainMicrotasks(turns: 60);
      expect(rig.sync.calls, 0);
    }, skip: !sqliteAvailable);

    test('throws nothing when disposed while the check runs', () async {
      final rig = await offline();
      final controller = rig.container.read(provider.notifier);
      unawaited(controller.retry());
      await drainMicrotasks();
      rig.container.dispose();
      rig.answer.complete('ready');
      await drainMicrotasks(turns: 60);
      await controller.retry();
      expect(rig.sync.calls, 0);
    }, skip: !sqliteAvailable);
  });

  test('Retry while the server is online asks nothing', () async {
    final (database, server) = await _committedCatalog();
    var pings = 0;
    final container = _setupContainer(
      database: database,
      server: server,
      sync: _ControlledSync(const LibrarySyncState.idle()),
      // The run stops at the consent, before any ping of its own.
      policy: const SyncNetworkPolicy(
        networkType: NetworkType.cellular,
        isMetered: true,
        allowsBackgroundSync: false,
        allowsHardProbe: true,
        allowsInteractiveHydration: true,
      ),
      reachability: serverReachabilityControllerProvider.overrideWith(
        ServerReachabilityController.new,
      ),
      extra: [
        pingServerProvider.overrideWithValue(() async {
          pings++;
          return 'ready';
        }),
        connectivityProvider.overrideWith((_) => const Stream.empty()),
      ],
    );
    addTearDown(container.dispose);
    const reason = RequiredLibraryRebuildReason.initialLogin;
    _mount(container, reason);
    await drainMicrotasks(turns: 60);
    final before = pings;
    await container
        .read(requiredLibraryRebuildControllerProvider(reason).notifier)
        .retry();
    await drainMicrotasks(turns: 20);
    expect(pings, before);
  }, skip: !sqliteAvailable);

  test(
    'metered setup requires consent and forwards ephemeral override',
    () async {
      final (database, server) = await _committedCatalog();
      final sync = _ControlledSync(
        const LibrarySyncState(
          status: LibrarySyncStatus.failed,
          stage: LibrarySyncStage.collectingCandidate,
          errorMessage: 'Safe failure',
        ),
      );
      final container = _setupContainer(
        database: database,
        server: server,
        sync: sync,
        policy: const SyncNetworkPolicy(
          networkType: NetworkType.cellular,
          isMetered: true,
          allowsBackgroundSync: false,
          allowsHardProbe: true,
          allowsInteractiveHydration: true,
        ),
      );
      addTearDown(container.dispose);
      const reason = RequiredLibraryRebuildReason.initialLogin;
      final provider = requiredLibraryRebuildControllerProvider(reason);
      _mount(container, reason);
      await drainMicrotasks();
      expect(sync.calls, 0);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.waitingForMobileConsent,
      );
      await container.read(provider.notifier).startUsingMobileData();
      expect(sync.calls, 1);
      expect(sync.meteredGrants, [true]);
    },
    skip: !sqliteAvailable,
  );

  test(
    'setup waits for already-running catalog work before selecting its scan',
    () async {
      final (database, server) = await _committedCatalog();
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id!),
          currentGeneration: const Value(0),
        ),
      );
      final gate = Completer<void>();
      final sync = _ControlledSync(
        const LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
        ),
        activeCatalog: gate.future,
      );
      final container = _setupContainer(
        database: database,
        server: server,
        sync: sync,
      );
      addTearDown(container.dispose);
      const reason = RequiredLibraryRebuildReason.initialLogin;
      final provider = requiredLibraryRebuildControllerProvider(reason);
      _mount(container, reason);
      await drainMicrotasks();
      expect(sync.calls, 0);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.syncing,
      );
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id!),
          currentGeneration: const Value(2),
          lastCatalogSyncedAt: Value(DateTime.now()),
        ),
      );
      gate.complete();
      await container.read(provider.notifier).start();
      expect(sync.methods, ['forceFullSync']);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.complete,
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    'readiness stamps only validated success and skips a null model version',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      final server = (await database.serverDao.getActiveServer())!;
      await database.appSettingsDao.setLastFullSyncAppBuild('old-model');
      const completed = LibrarySyncState(
        status: LibrarySyncStatus.succeeded,
        stage: LibrarySyncStage.completed,
      );
      expect(
        await recordInitialCatalogReadiness(
          database: database,
          serverId: server.id,
          result: completed,
          syncModelVersion: currentLibrarySyncModelVersion,
          cacheEpoch: 1004,
        ),
        isFalse,
      );
      expect(
        await database.appSettingsDao.getLastFullSyncAppBuild(),
        'old-model',
      );
      expect(await database.cacheSystemStateDao.getVersion(), isNull);
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id),
          currentGeneration: const Value(1),
          lastCatalogSyncedAt: Value(DateTime.now()),
        ),
      );
      expect(
        await recordInitialCatalogReadiness(
          database: database,
          serverId: server.id,
          result: completed,
        ),
        isTrue,
      );
      expect(
        await database.appSettingsDao.getLastFullSyncAppBuild(),
        'old-model',
      );
      expect(
        await recordInitialCatalogReadiness(
          database: database,
          serverId: server.id,
          result: completed,
          syncModelVersion: currentLibrarySyncModelVersion,
          cacheEpoch: 1004,
        ),
        isTrue,
      );
      expect(
        await database.appSettingsDao.getLastFullSyncAppBuild(),
        currentLibrarySyncModelVersion,
      );
      expect(await database.cacheSystemStateDao.getVersion(), 1004);
    },
    skip: !sqliteAvailable,
  );

  test('only isolated album response gaps qualify for automatic exit', () {
    const usable = LibrarySyncState(
      status: LibrarySyncStatus.partial,
      stage: LibrarySyncStage.completed,
      metadataReady: true,
      pendingHydrationCount: 1,
      onlyIncompleteAlbumDetails: true,
      catalogPublishedThisRun: true,
    );
    expect(isUsableIncompleteAlbumSyncRun(usable), isTrue);
    for (final unsafe in <LibrarySyncState>[
      usable.copyWith(onlyIncompleteAlbumDetails: false),
      usable.copyWith(catalogPublishedThisRun: false),
      usable.copyWith(status: LibrarySyncStatus.failed),
      usable.copyWith(status: LibrarySyncStatus.deferred),
      usable.copyWith(metadataReady: false),
      usable.copyWith(isHydrating: true),
      usable.copyWith(pendingHydrationCount: 0),
      usable.copyWith(remainingVerificationCount: 1),
      usable.copyWith(candidateGeneration: 3),
      usable.copyWith(candidateStatus: 'awaitingDeletionConfirmation'),
    ]) {
      expect(isUsableIncompleteAlbumSyncRun(unsafe), isFalse);
    }
  });

  for (final incomplete in [false, true]) {
    test(
      'real first setup stamps readiness before startup ($incomplete)',
      () async {
        final database = createTestDatabase();
        addTearDown(database.close);
        final repository = await seedSyncSession(database);
        final config = (await repository.getActiveServer())!;
        final albums = [
          for (var i = 0; i < 4; i++)
            Album(id: 'album-$i', name: 'Album $i', songCount: 2),
        ];
        final api = FakeLibrarySyncApi()
          ..fastPathPages[0] = albums
          ..indexes = Indexes(
            lastModified: FakeLibrarySyncApi.defaultIndexesCursor,
          );
        for (final album in albums) {
          api.albumDetails[album.id] = album.copyWith(
            songs: [
              Song(id: '${album.id}-one', title: 'One', albumId: album.id),
              if (!incomplete)
                Song(id: '${album.id}-two', title: 'Two', albumId: album.id),
            ],
          );
        }
        final coordinator = AdaptiveLibrarySyncCoordinator(
          executor: serialDriftEngine(
            api: api,
            database: database,
            repository: repository,
          ),
          database: database,
          serverConfigRepository: repository,
          networkType: NetworkType.wifi,
          staleAfter: const Duration(hours: 1),
          readHasActivePlayback: () => false,
        );
        final engine = StubLibrarySyncEngine(coordinator.requestSync);
        // Package metadata can arrive after the engine publishes lastSynced.
        final epoch = Completer<int?>();
        final container = ProviderContainer(
          overrides: [
            navisDatabaseProvider.overrideWithValue(database),
            serverConfigRepositoryProvider.overrideWithValue(repository),
            librarySyncEngineProvider.overrideWithValue(engine),
            serverReachabilityControllerProvider.overrideWith(
              OnlineReachability.new,
            ),
            syncNetworkPolicyProvider.overrideWithValue(_wifi),
            networkTypeProvider.overrideWithValue(NetworkType.wifi),
            syncIntervalMinutesProvider.overrideWithValue(60),
            libraryCacheEpochProvider.overrideWith((ref) => epoch.future),
          ],
        );
        addTearDown(container.dispose);
        await container.read(serverConfigProvider.future);
        container.listen(initialSyncRequiredProvider, (_, _) {});
        expect(
          await container.read(initialSyncRequiredProvider.future),
          isTrue,
        );
        container.listen(librarySyncControllerProvider, (_, _) {});
        container.listen(cacheSystemUpgradeNeededProvider, (_, _) {});
        final published = Completer<void>();
        container.listen(serverConfigStateProvider, (_, next) {
          if (next.asData?.value?.lastSynced != null &&
              !published.isCompleted) {
            published.complete();
          }
        });
        const reason = RequiredLibraryRebuildReason.initialLogin;
        _mount(container, reason);
        final setup = container
            .read(requiredLibraryRebuildControllerProvider(reason).notifier)
            .start();
        await published.future;
        await drainMicrotasks(turns: 30);
        epoch.complete(1005);
        await setup;
        await drainMicrotasks(turns: 30);
        expect(
          container
              .read(requiredLibraryRebuildControllerProvider(reason))
              .status,
          RequiredLibraryRebuildStatus.complete,
        );
        expect(
          await database.appSettingsDao.getLastFullSyncAppBuild(),
          currentLibrarySyncModelVersion,
        );
        expect(await database.cacheSystemStateDao.getVersion(), 1005);
        expect(
          await container.read(cacheSystemUpgradeNeededProvider.future),
          isFalse,
        );
        expect(
          await container.read(initialSyncRequiredProvider.future),
          isFalse,
        );
        expect(engine.requests.map((request) => request.intent), [
          SyncRunIntent.manualCatalogCheck,
        ]);
        final history = await database.librarySyncDao.getRecentSyncRunHistory(
          config.id!,
        );
        expect(
          history.where((run) => run.origin == SyncRunOrigin.settingsRepair),
          isEmpty,
        );
        expect(
          container.read(librarySyncControllerProvider).pendingHydrationCount,
          incomplete ? 4 : 0,
        );
      },
      skip: !sqliteAvailable,
    );
  }

  test(
    'real successful incomplete setup keeps the completion warning',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      final repository = await seedSyncSession(database);
      final config = (await repository.getActiveServer())!;
      const album = Album(id: 'incomplete', name: 'Incomplete', songCount: 2);
      final api = FakeLibrarySyncApi()
        ..fastPathPages[0] = [album]
        ..albumDetails[album.id] = album.copyWith(
          songs: [const Song(id: 'one', title: 'One', albumId: 'incomplete')],
        )
        ..indexes = Indexes(
          lastModified: FakeLibrarySyncApi.defaultIndexesCursor,
        );
      final coordinator = AdaptiveLibrarySyncCoordinator(
        executor: serialDriftEngine(
          api: api,
          database: database,
          repository: repository,
        ),
        database: database,
        serverConfigRepository: repository,
        networkType: NetworkType.wifi,
        staleAfter: const Duration(hours: 1),
        readHasActivePlayback: () => false,
      );
      late final _ControlledSync sync;
      sync = _ControlledSync(
        const LibrarySyncState.idle(),
        beforeResult: () async {
          sync.result = await coordinator.requestSync(
            const LibrarySyncRequest(
              origin: SyncRunOrigin.settingsRepair,
              intent: SyncRunIntent.repairLibrary,
            ),
          );
        },
      );
      final container = _setupContainer(
        database: database,
        server: config,
        sync: sync,
      );
      addTearDown(container.dispose);
      expect(await container.read(initialSyncRequiredProvider.future), isTrue);
      const reason = RequiredLibraryRebuildReason.initialLogin;
      _mount(container, reason);
      await container
          .read(requiredLibraryRebuildControllerProvider(reason).notifier)
          .start();
      expect(sync.result.status, LibrarySyncStatus.succeeded);
      expect(sync.result.onlyIncompleteAlbumDetails, isTrue);
      expect(
        container.read(requiredLibraryRebuildControllerProvider(reason)).status,
        RequiredLibraryRebuildStatus.complete,
      );
      expect(container.read(initialSyncCompletionWarningProvider), isTrue);
      expect(
        await container.refresh(initialSyncRequiredProvider.future),
        isFalse,
      );
      final persisted = await database.librarySyncDao.getOrCreateState(
        config.id!,
      );
      expect(persisted.initialCatalogUsableAt, isNotNull);
      expect(persisted.lastCatalogSyncedAt, isNotNull);
    },
    skip: !sqliteAvailable,
  );

  test(
    'first setup admits only verified incomplete album details across restart',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      final server = (await database.serverDao.getActiveServer())!;
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id),
          currentGeneration: const Value(2),
        ),
      );
      await database.libraryDao.upsertAlbums([
        AlbumsTableCompanion.insert(
          id: 'incomplete',
          name: 'Incomplete',
          songsHydrated: const Value(false),
        ),
      ]);
      final config = ServerConfigModel(
        id: server.id,
        url: server.url,
        username: server.username,
        password: 'fixture',
        apiVersion: server.apiVersion,
      );
      final sync = _ControlledSync(
        const LibrarySyncState(
          status: LibrarySyncStatus.partial,
          stage: LibrarySyncStage.completed,
          metadataReady: true,
          pendingHydrationCount: 1,
          onlyIncompleteAlbumDetails: true,
          catalogPublishedThisRun: true,
        ),
      );
      final container = _setupContainer(
        database: database,
        server: config,
        sync: sync,
      );
      expect(await container.read(initialSyncRequiredProvider.future), isTrue);
      _mount(container, RequiredLibraryRebuildReason.initialLogin);
      await drainMicrotasks(turns: 8);
      expect(
        container
            .read(
              requiredLibraryRebuildControllerProvider(
                RequiredLibraryRebuildReason.initialLogin,
              ),
            )
            .status,
        RequiredLibraryRebuildStatus.complete,
      );
      expect(container.read(initialSyncCompletionWarningProvider), isTrue);
      expect(
        await container.refresh(initialSyncRequiredProvider.future),
        isFalse,
      );
      final persisted = await database.librarySyncDao.getOrCreateState(
        server.id,
      );
      expect(persisted.initialCatalogUsableAt, isNotNull);
      expect(persisted.lastCatalogSyncedAt, isNull);
      container.dispose();

      final restarted = _setupContainer(
        database: database,
        server: config,
        sync: _ControlledSync(const LibrarySyncState.idle()),
      );
      addTearDown(restarted.dispose);
      expect(await restarted.read(initialSyncRequiredProvider.future), isFalse);
    },
    skip: !sqliteAvailable,
  );

  for (final reason in <RequiredLibraryRebuildReason>[
    RequiredLibraryRebuildReason.manualCacheReset,
    RequiredLibraryRebuildReason.playbackRecovery,
    RequiredLibraryRebuildReason.cacheUpgrade,
  ]) {
    test(
      '$reason leaves full-screen after safe incomplete album response',
      () async {
        final database = createTestDatabase();
        addTearDown(database.close);
        await database.serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            url: 'https://example.test',
            username: 'fixture',
            apiVersion: '1.16.1',
          ),
        );
        final server = (await database.serverDao.getActiveServer())!;
        await database.librarySyncDao.writeState(
          LibrarySyncStateTableCompanion(
            serverId: Value(server.id),
            currentGeneration: const Value(2),
          ),
        );
        final sync = _ControlledSync(
          const LibrarySyncState(
            status: LibrarySyncStatus.partial,
            stage: LibrarySyncStage.completed,
            metadataReady: true,
            pendingHydrationCount: 1,
            onlyIncompleteAlbumDetails: true,
            catalogPublishedThisRun: true,
          ),
          beforeResult: () async {
            await database.libraryDao.upsertAlbums([
              AlbumsTableCompanion.insert(
                id: 'incomplete',
                name: 'Incomplete',
                songsHydrated: const Value(false),
              ),
            ]);
          },
        );
        final container = _setupContainer(
          database: database,
          server: ServerConfigModel(
            id: server.id,
            url: server.url,
            username: server.username,
            password: 'fixture',
            apiVersion: server.apiVersion,
          ),
          sync: sync,
        );
        addTearDown(container.dispose);
        _mount(container, reason);
        await drainMicrotasks(turns: 8);
        expect(sync.calls, 1);
        expect(
          container
              .read(requiredLibraryRebuildControllerProvider(reason))
              .status,
          RequiredLibraryRebuildStatus.complete,
        );
        expect(container.read(initialSyncCompletionWarningProvider), isTrue);
      },
      skip: !sqliteAvailable,
    );
  }

  test(
    'repair cannot use an older committed generation for partial exit',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      final server = (await database.serverDao.getActiveServer())!;
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id),
          currentGeneration: const Value(2),
        ),
      );
      await database.libraryDao.upsertAlbums([
        AlbumsTableCompanion.insert(
          id: 'incomplete',
          name: 'Incomplete',
          songsHydrated: const Value(false),
        ),
      ]);
      final container = _setupContainer(
        database: database,
        server: ServerConfigModel(
          id: server.id,
          url: server.url,
          username: server.username,
          password: 'fixture',
          apiVersion: server.apiVersion,
        ),
        sync: _ControlledSync(
          const LibrarySyncState(
            status: LibrarySyncStatus.partial,
            stage: LibrarySyncStage.completed,
            metadataReady: true,
            pendingHydrationCount: 1,
            onlyIncompleteAlbumDetails: true,
          ),
        ),
      );
      addTearDown(container.dispose);
      const reason = RequiredLibraryRebuildReason.manualCacheReset;
      _mount(container, reason);
      await drainMicrotasks(turns: 8);
      expect(
        container.read(requiredLibraryRebuildControllerProvider(reason)).status,
        RequiredLibraryRebuildStatus.failed,
      );
      expect(container.read(initialSyncCompletionWarningProvider), isFalse);
    },
    skip: !sqliteAvailable,
  );

  test(
    'first setup stays required after promotion without a complete sync',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      final server = (await database.serverDao.getActiveServer())!;
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id),
          currentGeneration: const Value(2),
        ),
      );
      final config = ServerConfigModel(
        id: server.id,
        url: server.url,
        username: server.username,
        password: 'fixture',
        apiVersion: server.apiVersion,
      );
      final sync = _ControlledSync(
        const LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
          metadataReady: true,
        ),
      );
      final container = _setupContainer(
        database: database,
        server: config,
        sync: sync,
      );
      expect(await container.read(initialSyncRequiredProvider.future), isTrue);
      _mount(container, RequiredLibraryRebuildReason.initialLogin);
      await drainMicrotasks(turns: 8);
      expect(sync.calls, 1);
      expect(
        container
            .read(
              requiredLibraryRebuildControllerProvider(
                RequiredLibraryRebuildReason.initialLogin,
              ),
            )
            .status,
        RequiredLibraryRebuildStatus.failed,
      );
      container.dispose();

      final resumed = _ControlledSync(
        const LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
          pendingHydrationCount: 3,
        ),
      );
      final restarted = _setupContainer(
        database: database,
        server: config,
        sync: resumed,
      );
      addTearDown(restarted.dispose);
      expect(await restarted.read(initialSyncRequiredProvider.future), isTrue);

      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id),
          lastCatalogSyncedAt: Value(DateTime.utc(2026, 9, 20)),
        ),
      );
      _mount(restarted, RequiredLibraryRebuildReason.initialLogin);
      await drainMicrotasks(turns: 8);
      expect(
        restarted
            .read(
              requiredLibraryRebuildControllerProvider(
                RequiredLibraryRebuildReason.initialLogin,
              ),
            )
            .status,
        RequiredLibraryRebuildStatus.failed,
      );

      resumed.result = const LibrarySyncState(
        status: LibrarySyncStatus.succeeded,
        stage: LibrarySyncStage.completed,
        pendingHydrationCount: 0,
      );
      await restarted
          .read(
            requiredLibraryRebuildControllerProvider(
              RequiredLibraryRebuildReason.initialLogin,
            ).notifier,
          )
          .retry();
      expect(
        restarted
            .read(
              requiredLibraryRebuildControllerProvider(
                RequiredLibraryRebuildReason.initialLogin,
              ),
            )
            .status,
        RequiredLibraryRebuildStatus.complete,
      );
      expect(
        await restarted.refresh(initialSyncRequiredProvider.future),
        isFalse,
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    'first setup over a committed catalog runs the full scan that publishes it',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      final server = (await database.serverDao.getActiveServer())!;
      // An interrupted setup promoted a catalog without readiness evidence.
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id),
          currentGeneration: const Value(2),
        ),
      );
      await database.libraryDao.upsertAlbums([
        AlbumsTableCompanion.insert(
          id: 'incomplete',
          name: 'Incomplete',
          songsHydrated: const Value(false),
        ),
      ]);
      final sync = _PublishingFullScanSync();
      final container = _setupContainer(
        database: database,
        server: ServerConfigModel(
          id: server.id,
          url: server.url,
          username: server.username,
          password: 'fixture',
          apiVersion: server.apiVersion,
        ),
        sync: sync,
      );
      addTearDown(container.dispose);
      container.listen(initialSyncRequiredProvider, (_, _) {});
      expect(await container.read(initialSyncRequiredProvider.future), isTrue);
      const reason = RequiredLibraryRebuildReason.initialLogin;
      _mount(container, reason);
      await drainMicrotasks(turns: 8);

      expect(sync.methods, <String>['forceFullSync']);
      expect(
        container.read(requiredLibraryRebuildControllerProvider(reason)).status,
        RequiredLibraryRebuildStatus.complete,
      );
      expect(
        await container.refresh(initialSyncRequiredProvider.future),
        isFalse,
      );
      final persisted = await database.librarySyncDao.getOrCreateState(
        server.id,
      );
      expect(persisted.initialCatalogUsableAt, isNotNull);
      expect(
        await database.appSettingsDao.getLastFullSyncAppBuild(),
        currentLibrarySyncModelVersion,
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    'first setup without a catalog keeps the planner first-catalog request',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      final server = (await database.serverDao.getActiveServer())!;
      final sync = _ControlledSync(
        const LibrarySyncState(
          status: LibrarySyncStatus.failed,
          stage: LibrarySyncStage.collectingCandidate,
        ),
      );
      final container = _setupContainer(
        database: database,
        server: ServerConfigModel(
          id: server.id,
          url: server.url,
          username: server.username,
          password: 'fixture',
          apiVersion: server.apiVersion,
        ),
        sync: sync,
      );
      addTearDown(container.dispose);
      const reason = RequiredLibraryRebuildReason.initialLogin;
      _mount(container, reason);
      await drainMicrotasks(turns: 8);

      expect(sync.methods, <String>['syncNow']);
      expect(
        container.read(requiredLibraryRebuildControllerProvider(reason)).status,
        RequiredLibraryRebuildStatus.failed,
      );
    },
    skip: !sqliteAvailable,
  );

  for (final reason in RequiredLibraryRebuildReason.values) {
    test('$reason starts a new rebuild on every visit to its route', () async {
      final (database, server) = await _committedCatalog();
      final cacheReset = _CountingCacheReset(database);
      final sync = _ControlledSync(
        _publishedIncompleteAlbum,
        beforeResult: () => _insertIncompleteAlbum(database),
      );
      final container = _setupContainer(
        database: database,
        server: server,
        sync: sync,
        cacheReset: cacheReset,
      );
      addTearDown(container.dispose);
      final provider = requiredLibraryRebuildControllerProvider(reason);

      final firstVisit = _mount(container, reason);
      await drainMicrotasks(turns: 8);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.complete,
      );
      firstVisit.close();
      await drainMicrotasks(turns: 8);
      expect(container.read(provider.exists), isFalse);

      _mount(container, reason);
      await drainMicrotasks(turns: 30);
      expect(sync.calls, 2);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.complete,
      );
      // The first visit finished the upgrade: nothing is left to erase.
      expect(cacheReset.resets, switch (reason) {
        RequiredLibraryRebuildReason.initialLogin => 0,
        RequiredLibraryRebuildReason.cacheUpgrade => 1,
        _ => 2,
      });
    }, skip: !sqliteAvailable);
  }

  group('a reset that fails on a damaged file', () {
    for (final (verdict, expectFailure) in [
      (DamageVerdict.damaged, false),
      (DamageVerdict.clean, true),
    ]) {
      test(
        'a $verdict check ${expectFailure ? "reports" : "hands over without"} '
        'cacheResetFailed',
        () async {
          final server = ServerConfigModel(
            id: 1,
            url: 'https://example.test',
            username: 'fixture',
            password: 'fixture',
            apiVersion: '1.16.1',
          );
          final directory = await Directory.systemTemp.createTemp('navis-rb-');
          addTearDown(() => directory.delete(recursive: true));
          final database = NavisDatabase.atPath(
            '${directory.path}/navis.sqlite',
            checkFile: (_) async => verdict,
          );
          addTearDown(database.close);
          final sync = _ControlledSync(
            const LibrarySyncState(
              status: LibrarySyncStatus.failed,
              stage: LibrarySyncStage.collectingCandidate,
            ),
          );
          final container = _setupContainer(
            database: database,
            server: server,
            sync: sync,
            cacheReset: _FailingCacheReset(
              database,
              SqliteException(extendedResultCode: 11, message: 'malformed'),
            ),
          );
          addTearDown(container.dispose);
          const reason = RequiredLibraryRebuildReason.manualCacheReset;
          _mount(container, reason);
          RequiredLibraryRebuildState read() =>
              container.read(requiredLibraryRebuildControllerProvider(reason));
          // The check reads a real file: wait for its outcome, not for a time.
          final waited = Stopwatch()..start();
          while (waited.elapsed < const Duration(seconds: 10) &&
              (expectFailure
                  ? read().failure == null
                  : database.damage.value == null)) {
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          // The damaged connection still closes before the controller goes on,
          // with nothing to await: give a wrong failure time to show up.
          await Future<void>.delayed(const Duration(milliseconds: 200));

          final state = read();
          expect(
            state.failure,
            expectFailure
                ? RequiredLibraryRebuildFailure.cacheResetFailed
                : isNull,
          );
          expect(
            database.damage.value != null,
            !expectFailure,
            reason: 'the repair page takes over only on proven damage',
          );
          expect(sync.calls, 0);
        },
        skip: !sqliteAvailable,
      );
    }

    test('an error that is not corruption is still cacheResetFailed', () async {
      final (database, server) = await _committedCatalog();
      final container = _setupContainer(
        database: database,
        server: server,
        sync: _ControlledSync(const LibrarySyncState.idle()),
        cacheReset: _FailingCacheReset(database, StateError('disk full')),
      );
      addTearDown(container.dispose);
      const reason = RequiredLibraryRebuildReason.manualCacheReset;
      _mount(container, reason);
      await drainMicrotasks(turns: 12);

      expect(
        container
            .read(requiredLibraryRebuildControllerProvider(reason))
            .failure,
        RequiredLibraryRebuildFailure.cacheResetFailed,
      );
    }, skip: !sqliteAvailable);
  });

  group('nothing is erased before the server may be used', () {
    const upgrade = RequiredLibraryRebuildReason.cacheUpgrade;
    final provider = requiredLibraryRebuildControllerProvider(upgrade);
    const cellular = SyncNetworkPolicy(
      networkType: NetworkType.cellular,
      isMetered: true,
      allowsBackgroundSync: false,
      allowsHardProbe: false,
      allowsInteractiveHydration: false,
    );
    final offlinePolicy = resolveSyncNetworkPolicy(
      networkType: NetworkType.offline,
      nativeMetered: false,
      backgroundSyncUnmeteredOnly: true,
    );

    for (final (name, server, policy, wait) in [
      (
        'a confirmed outage',
        ServerReachabilityStatus.offline,
        _wifi,
        RequiredLibraryRebuildStatus.waitingForNetwork,
      ),
      (
        'a device without a network',
        ServerReachabilityStatus.checking,
        offlinePolicy,
        RequiredLibraryRebuildStatus.waitingForNetwork,
      ),
      (
        'a pending first check',
        ServerReachabilityStatus.checking,
        _wifi,
        RequiredLibraryRebuildStatus.checkingNetwork,
      ),
      (
        'mobile data without consent',
        ServerReachabilityStatus.online,
        cellular,
        RequiredLibraryRebuildStatus.waitingForMobileConsent,
      ),
    ]) {
      test('$name keeps the old library, then rebuilds once', () async {
        final (database, config) = await _committedCatalog();
        await _insertIncompleteAlbum(database);
        final cacheReset = _CountingCacheReset(database);
        final reachability = _MutableReachability(server);
        var currentPolicy = policy;
        final resetsAtSync = <int>[];
        final sync = _ControlledSync(
          _publishedIncompleteAlbum,
          beforeResult: () {
            resetsAtSync.add(cacheReset.resets);
            return _insertIncompleteAlbum(database);
          },
        );
        final container = _setupContainer(
          database: database,
          server: config,
          sync: sync,
          cacheReset: cacheReset,
          policyOverride: syncNetworkPolicyProvider.overrideWith(
            (_) => currentPolicy,
          ),
          reachability: serverReachabilityControllerProvider.overrideWith(
            () => reachability,
          ),
        );
        addTearDown(container.dispose);
        _mount(container, upgrade);
        await drainMicrotasks(turns: 8);

        expect(container.read(provider).status, wait);
        expect(cacheReset.resets, 0);
        expect(sync.calls, 0);
        expect(await database.libraryDao.getAlbumById('incomplete'), isNotNull);
        expect(
          await database.cacheSystemStateDao.watchRenewalUnfinished().first,
          isFalse,
        );

        if (wait == RequiredLibraryRebuildStatus.waitingForMobileConsent) {
          await container.read(provider.notifier).startUsingMobileData();
          expect(sync.meteredGrants, [true]);
        } else {
          currentPolicy = _wifi;
          container.invalidate(syncNetworkPolicyProvider);
          reachability.set(ServerReachabilityStatus.online);
        }
        await drainMicrotasks(turns: 20);
        expect(
          container.read(provider).status,
          RequiredLibraryRebuildStatus.complete,
        );
        expect(sync.resumes, 1, reason: 'the held automatic sync goes on');
        expect(resetsAtSync, [1]);
        expect(cacheReset.resets, 1);
        expect(await database.cacheSystemStateDao.getVersion(), 1004);
        expect(
          await database.cacheSystemStateDao.watchRenewalUnfinished().first,
          isFalse,
        );
      }, skip: !sqliteAvailable);
    }

    test('a server lost while a running check stops erases nothing', () async {
      final (database, config) = await _committedCatalog();
      final reachability = _MutableReachability(
        ServerReachabilityStatus.online,
      );
      final cacheReset = _CountingCacheReset(database);
      final sync = _BusySync(Completer<void>());
      final container = _setupContainer(
        database: database,
        server: config,
        sync: sync,
        cacheReset: cacheReset,
        reachability: serverReachabilityControllerProvider.overrideWith(
          () => reachability,
        ),
      );
      addTearDown(container.dispose);
      _mount(container, upgrade);
      await drainMicrotasks(turns: 8);
      expect(sync.cancels, 1);

      reachability.set(ServerReachabilityStatus.offline);
      sync.running.complete();
      await drainMicrotasks(turns: 12);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.waitingForNetwork,
      );
      expect(cacheReset.resets, 0);
      expect(sync.calls, 0);
      expect(
        await database.cacheSystemStateDao.watchRenewalUnfinished().first,
        isFalse,
      );
    }, skip: !sqliteAvailable);

    test('a server lost during the reset resumes without another', () async {
      final (database, config) = await _committedCatalog();
      final reachability = _MutableReachability(
        ServerReachabilityStatus.online,
      );
      final cacheReset = _DroppingCacheReset(
        database,
        () => reachability.set(ServerReachabilityStatus.offline),
      );
      final sync = _ControlledSync(
        _publishedIncompleteAlbum,
        beforeResult: () => _insertIncompleteAlbum(database),
      );
      final container = _setupContainer(
        database: database,
        server: config,
        sync: sync,
        cacheReset: cacheReset,
        reachability: serverReachabilityControllerProvider.overrideWith(
          () => reachability,
        ),
      );
      addTearDown(container.dispose);
      _mount(container, upgrade);
      await drainMicrotasks(turns: 12);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.waitingForNetwork,
      );
      expect(sync.calls, 0);
      expect(
        await database.cacheSystemStateDao.watchRenewalUnfinished().first,
        isTrue,
      );

      reachability.set(ServerReachabilityStatus.online);
      await drainMicrotasks(turns: 20);
      expect(sync.calls, 1);
      expect(cacheReset.resets, 1);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.complete,
      );
    }, skip: !sqliteAvailable);
  });

  group('an old online status is not an answer', () {
    /// The real reachability controller, online since its first check.
    Future<
      ({
        ProviderContainer container,
        NavisDatabase database,
        _CountingCacheReset reset,
        _ControlledSync sync,
        int Function() pings,
        void Function(Future<String> Function()) serve,
      })
    >
    start({
      Duration retry = const Duration(milliseconds: 20),
      Future<String> Function()? first,
    }) async {
      final (database, server) = await _committedCatalog();
      await _insertIncompleteAlbum(database);
      final reset = _CountingCacheReset(database);
      final sync = _ControlledSync(
        _publishedIncompleteAlbum,
        beforeResult: () => _insertIncompleteAlbum(database),
      );
      var pings = 0;
      var answer = first ?? () async => 'ready';
      final container = _setupContainer(
        database: database,
        server: server,
        sync: sync,
        cacheReset: reset,
        reachability: serverReachabilityControllerProvider.overrideWith(
          ServerReachabilityController.new,
        ),
        extra: [
          pingServerProvider.overrideWithValue(() {
            pings++;
            return answer();
          }),
          connectivityProvider.overrideWith((_) => const Stream.empty()),
          reachabilityQuickRetryIntervalProvider.overrideWithValue(
            Duration.zero,
          ),
          reachabilityRetryIntervalProvider.overrideWithValue(retry),
          cacheUpgradeServerWaitProvider.overrideWithValue(
            const Duration(milliseconds: 10),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(serverReachabilityControllerProvider, (_, _) {});
      await drainMicrotasks();
      return (
        container: container,
        database: database,
        reset: reset,
        sync: sync,
        pings: () => pings,
        serve: (Future<String> Function() next) => answer = next,
      );
    }

    for (final reason in [
      RequiredLibraryRebuildReason.cacheUpgrade,
      RequiredLibraryRebuildReason.manualCacheReset,
      RequiredLibraryRebuildReason.playbackRecovery,
    ]) {
      final provider = requiredLibraryRebuildControllerProvider(reason);
      test('$reason asks again before it erases', () async {
        final app = await start();
        expect(app.pings(), 1);
        app.serve(() async => throw Exception('gone'));
        _mount(app.container, reason);
        await drainMicrotasks(turns: 20);
        expect(app.reset.resets, 0);
        expect(app.sync.calls, 0);
        expect(
          app.container.read(provider).status,
          RequiredLibraryRebuildStatus.waitingForNetwork,
        );
        expect(
          await app.database.libraryDao.getAlbumById('incomplete'),
          isNotNull,
        );

        app.serve(() async => 'ready');
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(app.reset.resets, 1);
        expect(app.sync.calls, 1);
        expect(
          app.container.read(provider).status,
          RequiredLibraryRebuildStatus.complete,
        );
      }, skip: !sqliteAvailable);
    }

    test('a server that never answers does not hold the screen', () async {
      final app = await start();
      final silent = Completer<String>();
      app.serve(() => silent.future);
      const reason = RequiredLibraryRebuildReason.manualCacheReset;
      final provider = requiredLibraryRebuildControllerProvider(reason);
      _mount(app.container, reason);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        app.container.read(provider).status,
        RequiredLibraryRebuildStatus.waitingForNetwork,
      );
      expect(app.reset.resets, 0);

      app.serve(() async => 'ready');
      silent.complete('late');
      await drainMicrotasks(turns: 20);
      expect(app.reset.resets, 1);
      expect(
        app.container.read(provider).status,
        RequiredLibraryRebuildStatus.complete,
      );
    }, skip: !sqliteAvailable);

    test('a known outage is not asked about again', () async {
      final app = await start(
        first: () async => throw Exception('gone'),
        retry: const Duration(minutes: 1),
      );
      final pings = app.pings();
      const reason = RequiredLibraryRebuildReason.cacheUpgrade;
      _mount(app.container, reason);
      await drainMicrotasks(turns: 20);
      expect(app.pings(), pings);
      expect(
        app.container
            .read(requiredLibraryRebuildControllerProvider(reason))
            .status,
        RequiredLibraryRebuildStatus.waitingForNetwork,
      );
    }, skip: !sqliteAvailable);
  });

  for (final reason in [
    RequiredLibraryRebuildReason.manualCacheReset,
    RequiredLibraryRebuildReason.playbackRecovery,
  ]) {
    for (final end in [
      'completed',
      'closed without a run',
      'cancelled',
      'signed out',
    ]) {
      test('$reason $end resumes the held automatic sync', () async {
        final (database, server) = await _committedCatalog();
        final sync = _ControlledSync(
          const LibrarySyncState(
            status: LibrarySyncStatus.succeeded,
            stage: LibrarySyncStage.completed,
          ),
        );
        final signOut = _GatedSignOut();
        final container = _setupContainer(
          database: database,
          server: server,
          sync: sync,
          reachability: serverReachabilityControllerProvider.overrideWith(
            () => _MutableReachability(
              end == 'completed'
                  ? ServerReachabilityStatus.online
                  : ServerReachabilityStatus.offline,
            ),
          ),
          session: serverConfigStateProvider.overrideWith(
            (ref) => ref.watch(_sessionProvider),
          ),
          extra: [
            cacheSystemUpgradeRequiredProvider.overrideWithValue(false),
            _sessionProvider.overrideWith(() => _Session(server)),
            signOutServiceProvider.overrideWithValue(signOut),
            serverConfigProvider.overrideWith(_SignedOutServerConfig.new),
          ],
        );
        addTearDown(container.dispose);
        final screen = _mount(container, reason);
        await drainMicrotasks(turns: 20);
        expect(
          screen.read().status,
          end == 'completed'
              ? RequiredLibraryRebuildStatus.complete
              : RequiredLibraryRebuildStatus.waitingForNetwork,
        );
        // A finished reset resumes what its stamp releases.
        final finished = end == 'completed' ? 1 : 0;
        expect(sync.resumes, finished);

        // A sign-out leaves the route mounted for its exit transition.
        final session = container.read(_sessionProvider.notifier);
        if (end == 'cancelled') {
          final cancelling = container
              .read(requiredLibraryRebuildControllerProvider(reason).notifier)
              .cancelAndSignOut();
          session.set(null);
          signOut.gate.complete();
          await cancelling;
        } else if (end == 'signed out') {
          session.set(null);
        } else {
          screen.close();
        }
        await drainMicrotasks(turns: 20);
        expect(sync.resumes, finished + 1);
      }, skip: !sqliteAvailable);
    }
  }

  for (final due in [true, false]) {
    test('a manual reset counts as the due renewal: $due', () async {
      final (database, server) = await _committedCatalog();
      final sync = _ControlledSync(
        const LibrarySyncState(
          status: LibrarySyncStatus.failed,
          stage: LibrarySyncStage.collectingCandidate,
        ),
      );
      final container = _setupContainer(
        database: database,
        server: server,
        sync: sync,
        extra: [cacheSystemUpgradeRequiredProvider.overrideWithValue(due)],
      );
      addTearDown(container.dispose);
      const reason = RequiredLibraryRebuildReason.manualCacheReset;
      final provider = requiredLibraryRebuildControllerProvider(reason);
      _mount(container, reason);
      await drainMicrotasks(turns: 20);
      final state = database.cacheSystemStateDao;
      expect(sync.calls, 1);
      expect(await state.watchRenewalUnfinished().first, isTrue);

      sync.result = const LibrarySyncState(
        status: LibrarySyncStatus.succeeded,
        stage: LibrarySyncStage.completed,
      );
      await container.read(provider.notifier).retry();
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.complete,
      );
      expect(await state.watchRenewalUnfinished().first, isFalse);
      expect(await state.getVersion(), 1004);
      expect(sync.resumes, 1);
    }, skip: !sqliteAvailable);
  }

  test('retry within one visit does not clear the cache again', () async {
    final (database, server) = await _committedCatalog();
    final cacheReset = _CountingCacheReset(database);
    final sync = _ControlledSync(
      const LibrarySyncState(
        status: LibrarySyncStatus.failed,
        stage: LibrarySyncStage.collectingCandidate,
      ),
    );
    final container = _setupContainer(
      database: database,
      server: server,
      sync: sync,
      cacheReset: cacheReset,
    );
    addTearDown(container.dispose);
    const reason = RequiredLibraryRebuildReason.manualCacheReset;
    _mount(container, reason);
    await drainMicrotasks(turns: 8);
    await container
        .read(requiredLibraryRebuildControllerProvider(reason).notifier)
        .retry();

    expect(sync.calls, 2);
    expect(cacheReset.resets, 1);
  }, skip: !sqliteAvailable);

  test('cancelling setup survives its route closing and never reaches the next session', () async {
    final (database, server) = await _committedCatalog();
    final signOut = _GatedSignOut();
    final sync = _ControlledSync(
      const LibrarySyncState(
        status: LibrarySyncStatus.failed,
        stage: LibrarySyncStage.collectingCandidate,
      ),
    );
    final container = _setupContainer(
      database: database,
      server: server,
      sync: sync,
      extra: [
        signOutServiceProvider.overrideWithValue(signOut),
        serverConfigProvider.overrideWith(_SignedOutServerConfig.new),
      ],
    );
    addTearDown(container.dispose);
    const reason = RequiredLibraryRebuildReason.initialLogin;
    final provider = requiredLibraryRebuildControllerProvider(reason);
    final visit = _mount(container, reason);
    await drainMicrotasks(turns: 8);
    expect(
      container.read(provider).status,
      RequiredLibraryRebuildStatus.failed,
    );

    final cancelling = container.read(provider.notifier).cancelAndSignOut();
    expect(
      container.read(provider).status,
      RequiredLibraryRebuildStatus.cancelling,
    );
    // Signing out replaces the route while the sign-out is still running.
    visit.close();
    await drainMicrotasks(turns: 8);
    expect(container.read(provider.exists), isTrue);
    signOut.gate.complete();
    await cancelling;
    await drainMicrotasks(turns: 8);
    expect(signOut.calls, 1);
    expect(signOut.lastWipeLocalData, isFalse);
    expect(container.read(provider.exists), isFalse);

    _mount(container, reason);
    await drainMicrotasks(turns: 8);
    expect(sync.calls, 2);
    expect(
      container.read(provider).status,
      RequiredLibraryRebuildStatus.failed,
    );
  }, skip: !sqliteAvailable);

  test(
    'a run finishes its readiness bookkeeping after its route closes',
    () async {
      final (database, server) = await _committedCatalog();
      await _insertIncompleteAlbum(database);
      final gate = Completer<void>();
      final sync = _ControlledSync(
        _publishedIncompleteAlbum,
        beforeResult: () => gate.future,
      );
      final container = _setupContainer(
        database: database,
        server: server,
        sync: sync,
      );
      addTearDown(container.dispose);
      const reason = RequiredLibraryRebuildReason.initialLogin;
      final provider = requiredLibraryRebuildControllerProvider(reason);
      final visit = _mount(container, reason);
      await drainMicrotasks(turns: 8);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.syncing,
      );

      visit.close();
      await drainMicrotasks(turns: 8);
      expect(container.read(provider.exists), isTrue);
      gate.complete();
      await drainMicrotasks(turns: 8);

      final persisted = await database.librarySyncDao.getOrCreateState(
        server.id!,
      );
      expect(persisted.initialCatalogUsableAt, isNotNull);
      await drainMicrotasks(turns: 8);
      expect(container.read(provider.exists), isFalse);
    },
    skip: !sqliteAvailable,
  );

  test(
    'a route kept mounted across sign-out and sign-in starts a new visit',
    () async {
      final (database, server) = await _committedCatalog();
      final signOut = _GatedSignOut();
      final sync = _ControlledSync(
        const LibrarySyncState(
          status: LibrarySyncStatus.failed,
          stage: LibrarySyncStage.collectingCandidate,
        ),
      );
      final container = _setupContainer(
        database: database,
        server: server,
        sync: sync,
        session: serverConfigStateProvider.overrideWith(
          (ref) => ref.watch(_sessionProvider),
        ),
        extra: [
          _sessionProvider.overrideWith(() => _Session(server)),
          signOutServiceProvider.overrideWithValue(signOut),
          serverConfigProvider.overrideWith(_SignedOutServerConfig.new),
        ],
      );
      addTearDown(container.dispose);
      const reason = RequiredLibraryRebuildReason.initialLogin;
      final provider = requiredLibraryRebuildControllerProvider(reason);
      // The route's exit transition is reused, so the screen never unmounts.
      _mount(container, reason);
      await drainMicrotasks(turns: 8);
      expect(sync.calls, 1);

      final cancelling = container.read(provider.notifier).cancelAndSignOut();
      container.read(_sessionProvider.notifier).set(null);
      signOut.gate.complete();
      await cancelling;
      await drainMicrotasks(turns: 8);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.idle,
      );
      expect(sync.calls, 1);

      container.read(_sessionProvider.notifier).set(server);
      await drainMicrotasks(turns: 8);
      expect(sync.calls, 2);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.failed,
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    'a cancel whose sign-out keeps the session offers retry again',
    () async {
      final (database, server) = await _committedCatalog();
      final signOut = _GatedSignOut()..gate.complete();
      final sync = _ControlledSync(
        const LibrarySyncState(
          status: LibrarySyncStatus.failed,
          stage: LibrarySyncStage.collectingCandidate,
        ),
      );
      final container = _setupContainer(
        database: database,
        server: server,
        sync: sync,
        extra: [
          signOutServiceProvider.overrideWithValue(signOut),
          serverConfigProvider.overrideWith(_SignedOutServerConfig.new),
        ],
      );
      addTearDown(container.dispose);
      const reason = RequiredLibraryRebuildReason.initialLogin;
      final provider = requiredLibraryRebuildControllerProvider(reason);
      _mount(container, reason);
      await drainMicrotasks(turns: 8);

      // Teardown steps fail softly, so credentials may survive sign-out.
      await container.read(provider.notifier).cancelAndSignOut();

      expect(signOut.calls, 1);
      expect(signOut.lastWipeLocalData, isFalse);
      expect(
        container.read(provider).status,
        RequiredLibraryRebuildStatus.failed,
      );
    },
    skip: !sqliteAvailable,
  );

  // #1503: a running check would go on with the library the reset erases, and
  // the rebuild would join it.
  for (final busy in [true, false]) {
    test('a manual reset waits for a running check (running: $busy)', () async {
      final (database, server) = await _committedCatalog();
      final running = Completer<void>();
      if (!busy) running.complete();
      final sync = _BusySync(running);
      final reset = _CountingCacheReset(database);
      final container = _setupContainer(
        database: database,
        server: server,
        sync: sync,
        cacheReset: reset,
      );
      addTearDown(container.dispose);
      const reason = RequiredLibraryRebuildReason.manualCacheReset;
      _mount(container, reason);
      final done = container
          .read(requiredLibraryRebuildControllerProvider(reason).notifier)
          .start();
      await drainMicrotasks(turns: 30);
      if (busy) {
        expect(sync.cancels, 1);
        expect(reset.resets, 0);
        expect(sync.calls, 0);
        running.complete();
      } else {
        expect(sync.cancels, 0);
      }
      await done;
      await drainMicrotasks(turns: 30);

      expect(reset.resets, 1);
      expect(sync.calls, 1);
    }, skip: !sqliteAvailable);
  }

  test('a sign-out while the running check stops erases nothing', () async {
    final (database, server) = await _committedCatalog();
    final running = Completer<void>();
    final signOut = _GatedSignOut();
    final reset = _CountingCacheReset(database);
    final container = _setupContainer(
      database: database,
      server: server,
      sync: _BusySync(running),
      cacheReset: reset,
      extra: [
        signOutServiceProvider.overrideWithValue(signOut),
        serverConfigProvider.overrideWith(_SignedOutServerConfig.new),
      ],
    );
    addTearDown(container.dispose);
    const reason = RequiredLibraryRebuildReason.manualCacheReset;
    _mount(container, reason);
    final controller = container.read(
      requiredLibraryRebuildControllerProvider(reason).notifier,
    );
    final done = controller.start();
    await drainMicrotasks(turns: 30);

    final leaving = controller.cancelAndSignOut();
    running.complete();
    await done;

    expect(reset.resets, 0);
    signOut.gate.complete();
    await leaving;
  }, skip: !sqliteAvailable);

  group('cache upgrade erase', () {
    const upgrade = RequiredLibraryRebuildReason.cacheUpgrade;
    late NavisDatabase database;
    late ServerConfigModel server;
    late _CountingCacheReset cacheReset;
    late StubLibrarySyncEngine engine;
    // One controller per start; a notifier cannot serve two containers.
    late List<_ControlledSync> syncs;
    int syncCalls() => syncs.fold(0, (sum, sync) => sum + sync.calls);
    _ControlledSync newSync() {
      final sync = _ControlledSync(
        const LibrarySyncState(
          status: LibrarySyncStatus.deferred,
          stage: LibrarySyncStage.completed,
          planReason: 'leaseHeld',
        ),
      );
      syncs.add(sync);
      return sync;
    }

    setUp(() async {
      if (!sqliteAvailable) return;
      (database, server) = await _committedCatalog();
      cacheReset = _CountingCacheReset(database);
      engine = _freeEngine();
      syncs = [];
    });

    Future<void> marker(int version, {int? id}) => database.cacheSystemStateDao
        .markVersion(version, id: id ?? CacheSystemStateDao.renewalStartedId);
    Future<int?> erased() => database.cacheSystemStateDao.getVersion(
      id: CacheSystemStateDao.renewalStartedId,
    );

    Future<ProviderContainer> visit([
      RequiredLibraryRebuildReason reason = upgrade,
      Override? session,
      Override? reachability,
      Future<int?> Function()? upgradeEpoch,
    ]) async {
      final container = _setupContainer(
        database: database,
        server: server,
        cacheReset: cacheReset,
        engine: engine,
        sync: newSync(),
        session: session,
        reachability: reachability,
        upgradeEpoch: upgradeEpoch,
        realGate: true,
      );
      addTearDown(container.dispose);
      // As in the app: the gate holds the route before the screen shows.
      container.listen(cacheUpgradeGateProvider, (_, _) {});
      await drainMicrotasks(turns: 60);
      _mount(container, reason);
      await drainMicrotasks(turns: 60);
      return container;
    }

    RequiredLibraryRebuildStatus status(ProviderContainer container) =>
        container
            .read(requiredLibraryRebuildControllerProvider(upgrade))
            .status;

    test('a failed renewal is not erased again at the next start', () async {
      for (var start = 0; start < 3; start++) {
        final container = await visit();
        expect(status(container), RequiredLibraryRebuildStatus.syncing);
        container.dispose();
      }
      expect(cacheReset.resets, 1);
      expect(syncCalls(), 3);
    }, skip: !sqliteAvailable);

    for (final (name, block) in [
      (
        'a running library scan',
        (StubLibrarySyncEngine e) => e.scanning = true,
      ),
      ('a held sync lease', (StubLibrarySyncEngine e) => e.leaseFree = false),
    ]) {
      test('$name erases nothing and opens the old library', () async {
        block(engine);
        final container = await visit();
        expect(cacheReset.resets, 0);
        expect(syncCalls(), 0);
        expect(await erased(), isNull);
        expect(container.read(cacheUpgradeGateProvider), isFalse);
        expect(status(container), RequiredLibraryRebuildStatus.idle);
      }, skip: !sqliteAvailable);
    }

    test('an erased library syncs despite a scan and a held lease', () async {
      await marker(1004);
      engine
        ..scanning = true
        ..leaseFree = false;
      await visit();
      expect(cacheReset.resets, 0);
      expect(syncCalls(), 1);
    }, skip: !sqliteAvailable);

    test('a half-erased library is erased again, scan or not', () async {
      await marker(1);
      engine.scanning = true;
      await visit();
      expect(cacheReset.resets, 1);
      expect(await erased(), 1004);
    }, skip: !sqliteAvailable);

    test(
      'a half-erased library stays on the screen without the lease',
      () async {
        await marker(1);
        engine.leaseFree = false;
        final container = await visit();
        expect(cacheReset.resets, 0);
        expect(container.read(cacheUpgradeGateProvider), isTrue);
        expect(status(container), RequiredLibraryRebuildStatus.syncing);
      },
      skip: !sqliteAvailable,
    );

    test(
      'another window erasing keeps the screen on a refused lease',
      () async {
        engine
          ..leaseFree = false
          ..beforeLease = () => marker(1004);
        final container = await visit();
        expect(container.read(cacheUpgradeGateProvider), isTrue);
        expect(status(container), RequiredLibraryRebuildStatus.syncing);
        expect(syncCalls(), 0);
      },
      skip: !sqliteAvailable,
    );

    test('a renewal another window finished is not erased', () async {
      engine.beforeLease = () =>
          marker(1004, id: CacheSystemStateDao.singletonId);
      await visit();
      expect(cacheReset.resets, 0);
      expect(await erased(), isNull);
    }, skip: !sqliteAvailable);

    test('signing out while the lease is taken erases nothing', () async {
      late ProviderContainer container;
      engine.beforeLease = () async {
        container.read(_sessionProvider.notifier).set(null);
        await drainMicrotasks();
      };
      container = _setupContainer(
        database: database,
        server: server,
        cacheReset: cacheReset,
        engine: engine,
        sync: newSync(),
        session: serverConfigStateProvider.overrideWith(
          (ref) => ref.watch(_sessionProvider),
        ),
        extra: [_sessionProvider.overrideWith(() => _Session(server))],
      );
      addTearDown(container.dispose);
      _mount(container, upgrade);
      await drainMicrotasks(turns: 60);
      expect(cacheReset.resets, 0);
      expect(await erased(), isNull);
    }, skip: !sqliteAvailable);

    test('a gate that opens while the lease is taken erases nothing', () async {
      late ProviderContainer container;
      engine.beforeLease = () async =>
          (container.read(cacheUpgradeGateProvider.notifier) as _HeldGate)
              .open();
      container = _setupContainer(
        database: database,
        server: server,
        cacheReset: cacheReset,
        engine: engine,
        sync: newSync(),
      );
      addTearDown(container.dispose);
      _mount(container, upgrade);
      await drainMicrotasks(turns: 60);
      expect(cacheReset.resets, 0);
      expect(await erased(), isNull);
    }, skip: !sqliteAvailable);

    test(
      'signing out while a manual reset reads the epoch erases nothing',
      () async {
        final epoch = Completer<int?>();
        final container = _setupContainer(
          database: database,
          server: server,
          cacheReset: cacheReset,
          engine: engine,
          sync: newSync(),
          session: serverConfigStateProvider.overrideWith(
            (ref) => ref.watch(_sessionProvider),
          ),
          extra: [
            _sessionProvider.overrideWith(() => _Session(server)),
            cacheSystemUpgradeRequiredProvider.overrideWithValue(true),
          ],
          upgradeEpoch: () => epoch.future,
        );
        addTearDown(container.dispose);
        _mount(container, RequiredLibraryRebuildReason.manualCacheReset);
        await drainMicrotasks(turns: 60);
        container.read(_sessionProvider.notifier).set(null);
        await drainMicrotasks();
        epoch.complete(1004);
        await drainMicrotasks(turns: 60);
        expect(cacheReset.resets, 0);
        expect(await erased(), isNull);
      },
      skip: !sqliteAvailable,
    );

    group('a manual reset that was cut off', () {
      const manual = RequiredLibraryRebuildReason.manualCacheReset;
      const done = LibrarySyncState(
        status: LibrarySyncStatus.succeeded,
        stage: LibrarySyncStage.completed,
      );
      // A plain reset starts with the version current.
      setUp(() async {
        if (!sqliteAvailable) return;
        await database.cacheSystemStateDao.markVersion(1004);
      });

      Future<int?> version() => database.cacheSystemStateDao.getVersion();
      Future<int?> erasedFrom() => database.cacheSystemStateDao.getVersion(
        id: CacheSystemStateDao.erasedGenerationId,
      );

      Future<void> finish(ProviderContainer container) async {
        syncs.last.result = done;
        await container
            .read(requiredLibraryRebuildControllerProvider(upgrade).notifier)
            .retry();
        await drainMicrotasks(turns: 60);
        expect(status(container), RequiredLibraryRebuildStatus.complete);
        expect(await version(), 1004);
        expect(await erased(), isNull);
        expect(await erasedFrom(), isNull);
        expect(container.read(cacheUpgradeGateProvider), isFalse);
      }

      for (final reason in [
        manual,
        RequiredLibraryRebuildReason.playbackRecovery,
      ]) {
        test('is rebuilt at the next start: ${reason.name}', () async {
          final first = await visit(reason);
          expect(cacheReset.resets, 1);
          expect(await erased(), 1004);
          first.dispose();

          final second = await visit();
          expect(second.read(cacheUpgradeGateProvider), isTrue);
          expect(syncs.last.methods, ['forceFullSync']);
          expect(cacheReset.resets, 1);
          await finish(second);
        }, skip: !sqliteAvailable);
      }

      test('before its erase erases once at the next start', () async {
        await marker(1);
        final container = await visit();
        expect(container.read(cacheUpgradeGateProvider), isTrue);
        expect(cacheReset.resets, 1);
        expect(await erased(), 1004);
        await finish(container);
      }, skip: !sqliteAvailable);

      test('after its commit needs no server', () async {
        final first = await visit(manual);
        first.dispose();
        await database.librarySyncDao.writeState(
          LibrarySyncStateTableCompanion(
            serverId: Value(server.id!),
            currentGeneration: const Value(3),
          ),
        );
        final second = await visit(
          upgrade,
          null,
          serverReachabilityControllerProvider.overrideWith(
            () => _MutableReachability(ServerReachabilityStatus.offline),
          ),
        );
        expect(status(second), RequiredLibraryRebuildStatus.complete);
        expect(syncCalls(), 1);
        expect(cacheReset.resets, 1);
        expect(await erased(), isNull);
      }, skip: !sqliteAvailable);

      test('is not made up by a finished one, which erases again', () async {
        for (var reset = 1; reset <= 2; reset++) {
          final container = await visit(manual);
          expect(cacheReset.resets, reset);
          syncs.last.result = done;
          await container
              .read(requiredLibraryRebuildControllerProvider(manual).notifier)
              .retry();
          await drainMicrotasks(turns: 60);
          expect(await erased(), isNull);
          expect(container.read(cacheUpgradeGateProvider), isFalse);
          container.dispose();
        }
      }, skip: !sqliteAvailable);

      test('and refilled by a check is erased again when asked for', () async {
        final first = await visit(manual);
        first.dispose();
        // The page was left and an ordinary check brought the library back.
        await database.librarySyncDao.writeState(
          LibrarySyncStateTableCompanion(
            serverId: Value(server.id!),
            currentGeneration: const Value(3),
          ),
        );
        final second = await visit(manual);
        expect(cacheReset.resets, 2);
        expect(status(second), isNot(RequiredLibraryRebuildStatus.complete));
      }, skip: !sqliteAvailable);

      test('leaves no marker when the lease is refused', () async {
        engine.leaseFree = false;
        await visit(manual);
        expect(cacheReset.resets, 0);
        expect(await erased(), isNull);
      }, skip: !sqliteAvailable);

      test('resets without a marker when the version is unreadable', () async {
        await visit(manual, null, null, () async => null);
        expect(cacheReset.resets, 1);
        expect(syncCalls(), 1);
        expect(await erased(), isNull);
      }, skip: !sqliteAvailable);
    });

    group('a reset the person asked for erases under the sync lease', () {
      const manual = RequiredLibraryRebuildReason.manualCacheReset;
      const minute = Duration(minutes: 1);
      late _Timers timers;
      late _MutableReachability reachability;
      late List<RequiredLibraryRebuildStatus> statuses;
      setUp(() {
        timers = _Timers();
        statuses = [];
      });

      Future<ProviderContainer> open({
        bool renewal = false,
        bool noEngine = false,
      }) async {
        final container = _setupContainer(
          database: database,
          server: server,
          cacheReset: cacheReset,
          engine: engine,
          noEngine: noEngine,
          sync: newSync(),
          session: serverConfigStateProvider.overrideWith(
            (ref) => ref.watch(_sessionProvider),
          ),
          reachability: serverReachabilityControllerProvider.overrideWith(
            () => reachability = _MutableReachability(
              ServerReachabilityStatus.online,
            ),
          ),
          extra: [
            _sessionProvider.overrideWith(() => _Session(server)),
            cacheSystemUpgradeRequiredProvider.overrideWithValue(renewal),
          ],
        );
        addTearDown(container.dispose);
        container.listen(
          requiredLibraryRebuildControllerProvider(manual),
          (_, next) => statuses.add(next.status),
        );
        await drainMicrotasks(turns: 60);
        return container;
      }

      RequiredLibraryRebuildState screen(ProviderContainer container) =>
          container.read(requiredLibraryRebuildControllerProvider(manual));

      for (final renewal in [false, true]) {
        test(
          'a refused lease waits, then erases once (renewal: $renewal)',
          () => timers.run(() async {
            engine.leaseFree = false;
            final container = await open(renewal: renewal);
            expect(cacheReset.resets, 0);
            expect(syncCalls(), 0);
            expect(screen(container).retryPending, isTrue);
            expect(
              statuses,
              isNot(contains(RequiredLibraryRebuildStatus.clearingCache)),
            );
            expect(timers.waiting, [minute]);

            engine.leaseFree = true;
            await timers.fire();
            expect(cacheReset.resets, 1);
            expect(syncCalls(), 1);
            expect(
              statuses,
              contains(RequiredLibraryRebuildStatus.clearingCache),
            );
          }),
          skip: !sqliteAvailable,
        );
      }

      test('an erase whose lease release fails is not repeated', () async {
        engine = _FailingRelease();
        final container = await open();
        expect(screen(container).status, RequiredLibraryRebuildStatus.failed);
        expect(cacheReset.resets, 1);

        await container
            .read(requiredLibraryRebuildControllerProvider(manual).notifier)
            .retry();
        await drainMicrotasks(turns: 60);
        expect(cacheReset.resets, 1);
        expect(syncCalls(), 1);
      }, skip: !sqliteAvailable);

      test(
        'without an engine nothing is erased',
        () => timers.run(() async {
          final container = await open(noEngine: true);
          expect(cacheReset.resets, 0);
          expect(syncCalls(), 0);
          expect(screen(container).retryPending, isTrue);
        }),
        skip: !sqliteAvailable,
      );

      test(
        'signing out while the lease is awaited erases nothing',
        () => timers.run(() async {
          late ProviderContainer container;
          engine.beforeLease = () async {
            container.read(_sessionProvider.notifier).set(null);
            await drainMicrotasks();
          };
          container = _setupContainer(
            database: database,
            server: server,
            cacheReset: cacheReset,
            engine: engine,
            sync: newSync(),
            session: serverConfigStateProvider.overrideWith(
              (ref) => ref.watch(_sessionProvider),
            ),
            extra: [_sessionProvider.overrideWith(() => _Session(server))],
          );
          addTearDown(container.dispose);
          _mount(container, manual);
          await drainMicrotasks(turns: 60);
          expect(cacheReset.resets, 0);
          expect(syncCalls(), 0);
          expect(timers.waiting, isEmpty);
        }),
        skip: !sqliteAvailable,
      );

      test(
        'a server lost during an erase that fails is waited for, not retried',
        () => timers.run(() async {
          var fail = true;
          cacheReset = _AfterErase(database, () async {
            if (!fail) return;
            fail = false;
            reachability.set(ServerReachabilityStatus.offline);
            throw SqliteException(extendedResultCode: 5, message: 'locked');
          });
          final container = await open();
          expect(
            screen(container).status,
            RequiredLibraryRebuildStatus.waitingForNetwork,
          );
          expect(timers.waiting, isEmpty);

          reachability.set(ServerReachabilityStatus.online);
          await drainMicrotasks(turns: 60);
          expect(screen(container).retryPending, isTrue);
          expect(timers.waiting.single, lessThan(minute));
        }),
        skip: !sqliteAvailable,
      );

      for (final leaseFree in [true, false]) {
        test(
          'a server lost while the lease is awaited erases nothing, and its '
          'return erases once (lease granted: $leaseFree)',
          () => timers.run(() async {
            engine
              ..leaseFree = leaseFree
              ..beforeLease = () async =>
                  reachability.set(ServerReachabilityStatus.offline);
            final container = await open();
            expect(cacheReset.resets, 0);
            expect(
              screen(container).status,
              RequiredLibraryRebuildStatus.waitingForNetwork,
            );
            expect(timers.waiting, isEmpty);

            engine
              ..leaseFree = true
              ..beforeLease = null;
            reachability.set(ServerReachabilityStatus.online);
            await drainMicrotasks(turns: 60);
            expect(cacheReset.resets, 1);
          }),
          skip: !sqliteAvailable,
        );
      }
    });

    group('heals by itself', () {
      late _Timers timers;
      late _ControlledSync sync;
      late _MutableReachability reachability;
      setUp(() => timers = _Timers());

      const deferred = LibrarySyncState(
        status: LibrarySyncStatus.deferred,
        stage: LibrarySyncStage.completed,
        planReason: 'leaseHeld',
      );
      const succeeded = LibrarySyncState(
        status: LibrarySyncStatus.succeeded,
        stage: LibrarySyncStage.completed,
      );
      const failed = LibrarySyncState(
        status: LibrarySyncStatus.failed,
        stage: LibrarySyncStage.completed,
      );
      const minute = Duration(minutes: 1);

      /// Each sync run leaves the server's candidate as [candidate] names it.
      String? candidate;
      Future<ProviderContainer> open(
        LibrarySyncState result, {
        SyncNetworkPolicy policy = _wifi,
        bool switchable = false,
        RequiredLibraryRebuildReason reason = upgrade,
        List<Override> extra = const <Override>[],
        Future<void> Function()? beforeResult,
        Override? policyOverride,
      }) async {
        sync = _ControlledSync(
          result,
          beforeResult:
              beforeResult ??
              () => database.librarySyncDao.writeState(
                LibrarySyncStateTableCompanion(
                  serverId: Value(server.id!),
                  candidateGeneration: Value(candidate == null ? null : 3),
                  candidateStatus: Value(candidate),
                ),
              ),
        );
        final container = _setupContainer(
          database: database,
          server: server,
          cacheReset: cacheReset,
          engine: engine,
          sync: sync,
          policy: policy,
          policyOverride: policyOverride,
          realGate: true,
          reachability: serverReachabilityControllerProvider.overrideWith(
            () => reachability = _MutableReachability(
              ServerReachabilityStatus.online,
            ),
          ),
          session: switchable
              ? serverConfigStateProvider.overrideWith(
                  (ref) => ref.watch(_sessionProvider),
                )
              : null,
          extra: [
            if (switchable)
              _sessionProvider.overrideWith(() => _Session(server)),
            ...extra,
          ],
        );
        addTearDown(container.dispose);
        container.listen(cacheUpgradeGateProvider, (_, _) {});
        await drainMicrotasks(turns: 60);
        _mount(container, reason);
        await drainMicrotasks(turns: 60);
        return container;
      }

      setUp(() => candidate = null);

      RequiredLibraryRebuildController controller(ProviderContainer c) =>
          c.read(requiredLibraryRebuildControllerProvider(upgrade).notifier);

      bool retryPending(ProviderContainer c) => c
          .read(requiredLibraryRebuildControllerProvider(upgrade))
          .retryPending;

      void healing(String name, Future<void> Function() body) =>
          test(name, () => timers.run(body), skip: !sqliteAvailable);

      healing('a deferred run retries, doubling to 15 minutes', () async {
        final container = await open(deferred);
        for (final minutes in [1, 2, 4, 8, 15, 15]) {
          expect(status(container), RequiredLibraryRebuildStatus.syncing);
          expect(timers.waiting, [minute * minutes]);
          await timers.fire();
        }
        expect(sync.calls, 7);
        expect(cacheReset.resets, 1);
        sync.result = succeeded;
        await timers.fire();
        expect(status(container), RequiredLibraryRebuildStatus.complete);
        expect(timers.waiting, isEmpty);
      });

      healing('a locked database retries too', () async {
        await open(
          const LibrarySyncState(
            status: LibrarySyncStatus.failed,
            stage: LibrarySyncStage.completed,
            failureCategory: 'databaseBusy',
          ),
        );
        expect(timers.waiting, [minute]);
      });

      healing('repeated starts leave one timer', () async {
        final container = await open(deferred);
        await controller(container).retry();
        await controller(container).start();
        expect(timers.waiting, hasLength(1));
        expect(sync.calls, 3);
      });

      healing('no retry is left after the screen closes', () async {
        final container = await open(deferred);
        container.dispose();
        expect(timers.waiting, isEmpty);
      });

      healing('signing out stops the retry', () async {
        final container = await open(deferred, switchable: true);
        container.read(_sessionProvider.notifier).set(null);
        await drainMicrotasks(turns: 60);
        expect(timers.waiting, isEmpty);
        expect(sync.calls, 1);
      });

      healing('another server starts its own retry ladder', () async {
        final container = await open(deferred, switchable: true);
        await timers.fire();
        container
            .read(_sessionProvider.notifier)
            .set(server.copyWith(username: 'other'));
        await drainMicrotasks(turns: 60);
        expect(timers.waiting, [minute]);
      });

      for (final (name, result) in [
        ('a failed sync with a collecting candidate', failed),
        (
          'a damaged database',
          const LibrarySyncState(
            status: LibrarySyncStatus.deferred,
            stage: LibrarySyncStage.completed,
            planReason: 'databaseDamaged',
          ),
        ),
        (
          'an answer over the size limit',
          const LibrarySyncState(
            status: LibrarySyncStatus.deferred,
            stage: LibrarySyncStage.completed,
            failureCategory: 'responseBudget',
          ),
        ),
      ]) {
        healing('$name fails without a retry', () async {
          candidate = 'collecting';
          final container = await open(result);
          expect(status(container), RequiredLibraryRebuildStatus.failed);
          expect(timers.waiting, isEmpty);
        });
      }

      healing('a first setup is not retried', () async {
        final container = await open(
          deferred,
          reason: RequiredLibraryRebuildReason.initialLogin,
        );
        expect(
          container
              .read(
                requiredLibraryRebuildControllerProvider(
                  RequiredLibraryRebuildReason.initialLogin,
                ),
              )
              .status,
          RequiredLibraryRebuildStatus.failed,
        );
        expect(timers.waiting, isEmpty);
      });

      healing(
        'a quiet server without scan status retries in seconds',
        () async {
          candidate = 'collecting';
          final container = await open(succeeded);
          for (final wait in [
            const Duration(seconds: 5),
            const Duration(seconds: 10),
            minute,
            minute * 2,
          ]) {
            expect(status(container), RequiredLibraryRebuildStatus.syncing);
            expect(timers.waiting, [wait]);
            await timers.fire();
          }
        },
      );

      healing('a running scan retries in minutes', () async {
        await marker(1004);
        engine.scanning = true;
        candidate = 'collecting';
        await open(succeeded);
        expect(timers.waiting, [minute]);
      });

      healing('an erased library waits for the lease, then syncs', () async {
        await marker(1);
        engine.leaseFree = false;
        final container = await open(succeeded);
        expect(sync.calls, 0);
        expect(timers.waiting, [minute]);
        engine.leaseFree = true;
        await timers.fire();
        expect(cacheReset.resets, 1);
        expect(status(container), RequiredLibraryRebuildStatus.complete);
        expect(timers.waiting, isEmpty);
      });

      healing('a failure while offline waits for the network', () async {
        final container = await open(failed, switchable: false);
        expect(status(container), RequiredLibraryRebuildStatus.failed);
        sync.result = failed;
        reachability.answers = false;
        await controller(container).retry();
        expect(
          status(container),
          RequiredLibraryRebuildStatus.waitingForNetwork,
        );
        expect(timers.waiting, isEmpty);
        sync.result = succeeded;
        reachability
          ..answers = true
          ..set(ServerReachabilityStatus.online);
        await drainMicrotasks(turns: 60);
        // That run failed: the return does not start the next one early.
        expect(sync.calls, 2);
        await timers.fire();
        expect(status(container), RequiredLibraryRebuildStatus.complete);
      });

      healing('a retry that finds the server offline waits for it', () async {
        final container = await open(deferred);
        reachability.set(ServerReachabilityStatus.offline);
        expect(
          status(container),
          RequiredLibraryRebuildStatus.waitingForNetwork,
        );
        expect(timers.waiting, isEmpty);
        expect(sync.calls, 1);
      });

      healing('mobile-data consent holds for the whole visit', () async {
        const metered = SyncNetworkPolicy(
          networkType: NetworkType.cellular,
          isMetered: true,
          allowsBackgroundSync: false,
          allowsHardProbe: false,
          allowsInteractiveHydration: true,
        );
        final container = await open(
          deferred,
          policy: metered,
          switchable: true,
        );
        expect(sync.calls, 0);
        await controller(container).startUsingMobileData();
        await timers.fire();
        reachability.set(ServerReachabilityStatus.offline);
        reachability.set(ServerReachabilityStatus.online);
        await drainMicrotasks(turns: 60);
        await timers.fire();
        expect(sync.meteredGrants, [true, true, true]);

        container
            .read(_sessionProvider.notifier)
            .set(server.copyWith(username: 'other'));
        await drainMicrotasks(turns: 60);
        expect(
          status(container),
          RequiredLibraryRebuildStatus.waitingForMobileConsent,
        );
        expect(timers.waiting, isEmpty);
      });

      const transport = LibrarySyncState(
        status: LibrarySyncStatus.failed,
        stage: LibrarySyncStage.completed,
        failureCategory: 'transport',
      );

      healing('a transport failure of an answering server retries', () async {
        final container = await open(transport);
        expect(status(container), RequiredLibraryRebuildStatus.syncing);
        expect(retryPending(container), isTrue);
        expect(timers.waiting, [minute]);
        await timers.fire();
        expect(timers.waiting, [minute * 2]);
        await timers.fire();
        sync.result = succeeded;
        await timers.fire();
        expect(status(container), RequiredLibraryRebuildStatus.complete);
        expect(cacheReset.resets, 1);
      });

      healing('a long Retry-After is waited out', () async {
        await open(
          transport.copyWith(
            serverRetryAt: DateTime.now().add(const Duration(hours: 1)),
          ),
        );
        expect(timers.waiting.single, greaterThan(minute * 59));
      });

      healing('a tap drops the Retry-After it did not wait for', () async {
        final container = await open(
          transport.copyWith(
            serverRetryAt: DateTime.now().add(const Duration(hours: 1)),
          ),
        );
        sync.result = transport;
        await controller(container).retry();
        await drainMicrotasks(turns: 60);
        expect(sync.calls, 2);
        final foreground = container.read(
          librarySyncForegroundProvider.notifier,
        );
        foreground.setForeground(false);
        foreground.setForeground(true);
        await drainMicrotasks(turns: 60);
        expect(sync.calls, 3);
      });

      healing('a check that ends offline waits for the network', () async {
        final container = await open(
          transport,
          // The ping the failed run set off has no answer yet.
          beforeResult: () async =>
              reachability.set(ServerReachabilityStatus.checking),
        );
        expect(status(container), RequiredLibraryRebuildStatus.checkingNetwork);
        reachability.set(ServerReachabilityStatus.offline);
        await drainMicrotasks(turns: 60);
        expect(
          status(container),
          RequiredLibraryRebuildStatus.waitingForNetwork,
        );
        expect(timers.waiting, isEmpty);
        // The backoff stays.
        reachability.set(ServerReachabilityStatus.online);
        await drainMicrotasks(turns: 60);
        expect(retryPending(container), isTrue);
        expect(sync.calls, 1);
        expect(timers.waiting.single, greaterThan(const Duration(seconds: 50)));
      });

      healing('a cancel nobody asked for retries', () async {
        final container = await open(
          failed.copyWith(status: LibrarySyncStatus.cancelled),
        );
        expect(status(container), RequiredLibraryRebuildStatus.syncing);
        expect(timers.waiting, [minute]);
      });

      for (final (name, result) in [
        ('a sign-in error', failed.copyWith(failureCategory: 'sync')),
        (
          'an answer over the size limit',
          deferred.copyWith(
            planReason: 'fullRepair',
            failureCategory: 'responseBudget',
          ),
        ),
      ]) {
        healing('$name fails with Retry', () async {
          final container = await open(result);
          expect(status(container), RequiredLibraryRebuildStatus.failed);
          expect(timers.waiting, isEmpty);
        });
      }

      healing('a partial run with a collecting snapshot retries', () async {
        candidate = 'collecting';
        await open(
          const LibrarySyncState(
            status: LibrarySyncStatus.partial,
            stage: LibrarySyncStage.completed,
          ),
        );
        expect(timers.waiting, [const Duration(seconds: 5)]);
      });

      for (final (name, error) in [
        (
          'a locked database',
          SqliteException(extendedResultCode: 5, message: 'locked') as Object,
        ),
        ('a lost sync lease', const SyncLeaseLostException()),
      ]) {
        healing('$name during the erase retries', () async {
          cacheReset.failOnce = error;
          final container = await open(succeeded);
          expect(status(container), RequiredLibraryRebuildStatus.syncing);
          expect(timers.waiting, [minute]);
          expect(sync.calls, 0);
          await timers.fire();
          expect(status(container), RequiredLibraryRebuildStatus.complete);
        });
      }

      RequiredLibraryRebuildState waitingScreen(ProviderContainer c) =>
          c.read(requiredLibraryRebuildControllerProvider(upgrade));

      healing('going offline during a wait shows the network wait and keeps '
          'the rest of it', () async {
        final container = await open(deferred);
        reachability.set(ServerReachabilityStatus.offline);
        expect(
          waitingScreen(container).status,
          RequiredLibraryRebuildStatus.waitingForNetwork,
        );
        expect(timers.waiting, isEmpty);

        reachability.set(ServerReachabilityStatus.online);
        await drainMicrotasks(turns: 60);
        expect(sync.calls, 1);
        expect(waitingScreen(container).retryPending, isTrue);
        expect(timers.waiting.single, greaterThan(const Duration(seconds: 55)));
        expect(timers.waiting.single, lessThan(minute));
        // The outage itself climbed nothing; the timer that fires does.
        await timers.fire();
        expect(timers.waiting, [const Duration(minutes: 2)]);
      });

      for (final during in ['the server is asked', 'the marker is read']) {
        final refused = during == 'the marker is read';
        healing('a network lost while $during arms no retry', () async {
          var policy = _wifi;
          late ProviderContainer container;
          Future<void> change(NetworkType network) async {
            policy = resolveSyncNetworkPolicy(
              networkType: network,
              nativeMetered: false,
              backgroundSyncUnmeteredOnly: true,
            );
            container.invalidate(syncNetworkPolicyProvider);
            container.read(syncNetworkPolicyProvider);
          }

          final held = Completer<void>();
          if (refused) {
            // Half erased, and the lease refused: an open transaction holds
            // the marker's read back until the network is gone.
            await marker(1);
            engine
              ..leaseFree = false
              ..beforeLease = () async {
                unawaited(database.transaction(() => held.future));
              };
          }
          container = await open(
            deferred,
            policyOverride: syncNetworkPolicyProvider.overrideWith(
              (_) => policy,
            ),
          );
          if (refused) {
            await change(NetworkType.offline);
            held.complete();
            await drainMicrotasks(turns: 60);
          } else {
            reachability.duringCheck = () => change(NetworkType.offline);
            await timers.fire();
          }
          expect(
            waitingScreen(container).status,
            RequiredLibraryRebuildStatus.waitingForNetwork,
          );
          expect(timers.waiting, isEmpty);

          reachability.duringCheck = null;
          engine.beforeLease = null;
          await change(NetworkType.wifi);
          await drainMicrotasks(turns: 60);
          // The rest of the wait that was set, not a run at once.
          expect(waitingScreen(container).retryPending, isTrue);
          expect(timers.waiting, hasLength(1));
        });
      }

      healing('a check during a wait does not change the screen', () async {
        final container = await open(deferred);
        reachability.set(ServerReachabilityStatus.checking);
        expect(waitingScreen(container).retryPending, isTrue);
        expect(timers.waiting, [minute]);
        reachability.set(ServerReachabilityStatus.offline);
        expect(
          waitingScreen(container).status,
          RequiredLibraryRebuildStatus.waitingForNetwork,
        );
      });

      healing('the device going offline or metered during a wait shows what it '
          'waits for', () async {
        var policy = _wifi;
        final container = await open(
          deferred,
          policyOverride: syncNetworkPolicyProvider.overrideWith((_) => policy),
        );
        Future<void> change(NetworkType network) async {
          policy = resolveSyncNetworkPolicy(
            networkType: network,
            nativeMetered: false,
            backgroundSyncUnmeteredOnly: true,
          );
          container.invalidate(syncNetworkPolicyProvider);
          await drainMicrotasks(turns: 60);
        }

        for (final (network, status) in [
          (NetworkType.offline, RequiredLibraryRebuildStatus.waitingForNetwork),
          // Back on mobile data, without consent.
          (
            NetworkType.cellular,
            RequiredLibraryRebuildStatus.waitingForMobileConsent,
          ),
          (NetworkType.wifi, RequiredLibraryRebuildStatus.syncing),
          // And straight from the wait.
          (
            NetworkType.cellular,
            RequiredLibraryRebuildStatus.waitingForMobileConsent,
          ),
        ]) {
          await change(network);
          expect(waitingScreen(container).status, status, reason: '$network');
          expect(
            timers.waiting,
            hasLength(status == RequiredLibraryRebuildStatus.syncing ? 1 : 0),
          );
        }
        expect(sync.calls, 1);
      });

      healing(
        'Retry pressed offline runs as soon as the server is back',
        () async {
          final container = await open(deferred);
          reachability.set(ServerReachabilityStatus.offline);
          await controller(container).retry();
          expect(
            waitingScreen(container).status,
            RequiredLibraryRebuildStatus.waitingForNetwork,
          );
          expect(timers.waiting, isEmpty);
          expect(sync.calls, 1);

          reachability.set(ServerReachabilityStatus.online);
          await drainMicrotasks(turns: 60);
          expect(sync.calls, 2);
        },
      );

      healing(
        'an outage does not move a quick retry to the slow ladder',
        () async {
          candidate = 'collecting';
          final container = await open(succeeded);
          expect(timers.waiting, [const Duration(seconds: 5)]);
          reachability.set(ServerReachabilityStatus.offline);
          reachability.set(ServerReachabilityStatus.online);
          await drainMicrotasks(turns: 60);
          expect(waitingScreen(container).retryPending, isTrue);
          await timers.fire();
          expect(timers.waiting, [const Duration(seconds: 10)]);
        },
      );

      healing(
        'an outage longer than the wait runs at once on the same rung',
        () async {
          candidate = 'collecting';
          await open(succeeded);
          reachability.set(ServerReachabilityStatus.offline);
          // Really: the time of the next start is a wall-clock time.
          await Zone.root.run(
            () => Future<void>.delayed(const Duration(milliseconds: 5100)),
          );
          reachability.set(ServerReachabilityStatus.online);
          await drainMicrotasks(turns: 60);
          expect(sync.calls, 2);
          expect(timers.waiting, [const Duration(seconds: 5)]);
        },
      );

      healing('coming back runs a waiting retry, once', () async {
        final container = await open(deferred);
        final foreground = container.read(
          librarySyncForegroundProvider.notifier,
        );
        foreground.setForeground(true);
        expect(sync.calls, 1);
        for (var turn = 2; turn <= 3; turn++) {
          foreground.setForeground(false);
          expect(sync.calls, turn - 1);
          foreground.setForeground(true);
          await drainMicrotasks(turns: 60);
          foreground.setForeground(true);
          await drainMicrotasks(turns: 60);
          expect(sync.calls, turn);
          expect(timers.waiting, hasLength(1));
        }
      });

      healing(
        'a return during a waiting erase arms no timer of its own',
        () async {
          cacheReset.failOnce = SqliteException(
            extendedResultCode: 5,
            message: 'locked',
          );
          final container = await open(
            succeeded,
            reason: RequiredLibraryRebuildReason.manualCacheReset,
          );
          expect(timers.waiting, [minute]);
          cacheReset.failOnce = StateError('broken');
          container.read(desktopWindowReturnProvider.notifier).count();
          await drainMicrotasks(turns: 60);
          expect(
            container
                .read(
                  requiredLibraryRebuildControllerProvider(
                    RequiredLibraryRebuildReason.manualCacheReset,
                  ),
                )
                .status,
            RequiredLibraryRebuildStatus.failed,
          );
          expect(timers.waiting, isEmpty);
        },
      );

      healing('a start that joins a run keeps its retry timer', () async {
        final container = await open(deferred);
        var joined = false;
        container.listen(requiredLibraryRebuildControllerProvider(upgrade), (
          _,
          next,
        ) {
          if (!next.retryPending || joined) return;
          joined = true;
          // Heard while the run is still in flight, so this joins it.
          unawaited(controller(container).retry());
        });
        await timers.fire();
        expect(joined, isTrue);
        expect(sync.calls, 2);
        expect(timers.waiting, hasLength(1));
      });

      healing('signing out drops the waiting retry', () async {
        final signOut = _GatedSignOut();
        final container = await open(
          deferred,
          extra: [signOutServiceProvider.overrideWithValue(signOut)],
        );
        expect(timers.waiting, hasLength(1));
        unawaited(controller(container).cancelAndSignOut());
        await drainMicrotasks(turns: 60);
        expect(timers.waiting, isEmpty);
      });

      group('a held deletion', () {
        String fingerprint = 'first';
        setUp(() => fingerprint = 'first');

        /// The sync that ran holds a deletion; [commits] after a catalog was
        /// promoted past the erase.
        Future<void> hold({bool commits = false}) async {
          final erasedAt = await database.cacheSystemStateDao.getVersion(
            id: CacheSystemStateDao.erasedGenerationId,
          );
          await database.librarySyncDao.writeState(
            LibrarySyncStateTableCompanion(
              serverId: Value(server.id!),
              currentGeneration: Value((erasedAt ?? 2) + (commits ? 1 : 0)),
              candidateGeneration: const Value(9),
              candidateStatus: const Value('awaitingDeletionConfirmation'),
              deletionCandidateCount: const Value(1),
              deletionCandidateFingerprint: Value(fingerprint),
            ),
          );
        }

        const partial = LibrarySyncState(
          status: LibrarySyncStatus.partial,
          stage: LibrarySyncStage.completed,
        );

        Future<ProviderContainer> openHeld({
          required Future<void> Function(int run) afterRun,
          RequiredLibraryRebuildReason reason = upgrade,
        }) {
          var run = 0;
          return open(
            partial,
            reason: reason,
            beforeResult: () => afterRun(++run),
          );
        }

        RequiredLibraryRebuildStatus of(
          ProviderContainer c,
          RequiredLibraryRebuildReason reason,
        ) => c.read(requiredLibraryRebuildControllerProvider(reason)).status;

        for (final reason in [
          upgrade,
          RequiredLibraryRebuildReason.manualCacheReset,
          RequiredLibraryRebuildReason.playbackRecovery,
        ]) {
          healing('of the erased library is applied: ${reason.name}', () async {
            // A plain reset, and its rebuild after a restart, start with the
            // current version: no sign of a commit.
            await database.cacheSystemStateDao.markVersion(1004);
            if (reason == upgrade) await marker(1);
            final container = await openHeld(
              reason: reason,
              afterRun: (run) async {
                if (run == 1) return hold();
                await database.librarySyncDao.writeState(
                  LibrarySyncStateTableCompanion(
                    serverId: Value(server.id!),
                    currentGeneration: const Value(3),
                    candidateGeneration: const Value(null),
                    candidateStatus: const Value(null),
                  ),
                );
                sync.result = succeeded;
              },
            );
            expect(sync.methods.last, 'repairLibrary');
            expect(sync.calls, 2);
            expect(sync.confirmations.single!.fingerprint, 'first');
            expect(sync.confirmations.single!.generation, 9);
            expect(
              of(container, reason),
              RequiredLibraryRebuildStatus.complete,
            );
            expect(cacheReset.resets, 1);
          });
        }

        healing('that grew is confirmed again, by timer', () async {
          final container = await openHeld(
            afterRun: (run) async {
              await hold();
              fingerprint = 'run $run';
            },
          );
          expect(sync.calls, 2);
          expect(timers.waiting, [minute]);
          await timers.fire();
          expect(sync.calls, 3);
          expect(
            [for (final c in sync.confirmations) c!.fingerprint],
            ['first', 'run 1'],
          );
          expect(timers.waiting, [minute * 2]);
          expect(cacheReset.resets, 1);
          expect(status(container), RequiredLibraryRebuildStatus.syncing);
        });

        healing('that met a scan is applied by the retry', () async {
          await openHeld(
            afterRun: (run) async {
              await hold();
              if (run == 2) {
                sync.result = deferred.copyWith(
                  planReason: 'fullRepair',
                  failureCategory: 'scanChanged',
                );
              }
            },
          );
          expect(sync.methods, ['forceFullSync', 'repairLibrary']);
          await timers.fire();
          expect(sync.methods.last, 'repairLibrary');
        });

        healing('survives a restart and is applied first', () async {
          final first = await openHeld(afterRun: (_) => hold());
          first.dispose();
          await openHeld(afterRun: (_) => hold());
          expect(sync.methods.first, 'repairLibrary');
          expect(cacheReset.resets, 1);
        });

        healing('after a commit stays, and the app opens', () async {
          final container = await openHeld(
            afterRun: (_) => hold(commits: true),
          );
          expect(status(container), RequiredLibraryRebuildStatus.complete);
          expect(sync.methods, ['forceFullSync']);
          expect(await database.cacheSystemStateDao.getVersion(), 1004);
          expect(cacheReset.resets, 1);
          expect(
            (await database.librarySyncDao.getOrCreateState(server.id!))
                .candidateStatus,
            'awaitingDeletionConfirmation',
          );
        });

        // Erased by a build that did not record the generation.
        const manual = RequiredLibraryRebuildReason.manualCacheReset;
        for (final (name, reason, committed, confirms) in [
          ('only kept rows', upgrade, false, true),
          ('a committed album', upgrade, true, false),
          ('a manual reset', manual, false, true),
        ]) {
          healing('without the erased generation, $name', () async {
            if (reason == upgrade) {
              await marker(1004);
            } else {
              await database.cacheSystemStateDao.markVersion(1004);
            }
            if (committed) await _insertIncompleteAlbum(database);
            final container = await openHeld(
              reason: reason,
              afterRun: (_) async {
                await database.cacheSystemStateDao.clearVersion(
                  id: CacheSystemStateDao.erasedGenerationId,
                );
                await hold();
              },
            );
            expect(sync.confirmations.isNotEmpty, confirms);
            if (!confirms) {
              expect(
                of(container, reason),
                RequiredLibraryRebuildStatus.failed,
              );
            }
          });
        }
      });
    });

    group('with the real coordinator', () {
      late FakeLibrarySyncApi api;
      late AdaptiveLibrarySyncCoordinator coordinator;
      late _EngineSync sync;
      late _Timers timers;
      late int serverId;

      setUp(() async {
        if (!sqliteAvailable) return;
        database = createTestDatabase();
        addTearDown(database.close);
        final repository = await seedSyncSession(database);
        server = (await repository.getActiveServer())!;
        serverId = server.id!;
        cacheReset = _CountingCacheReset(database);
        timers = _Timers();
        api = FakeLibrarySyncApi();
        api.artists.add(const Artist(id: 'a1', name: 'A1'));
        api.fastPathPages[0] = const [
          Album(id: 'al1', name: 'One', artist: 'A1', artistId: 'a1'),
          Album(id: 'al2', name: 'Two', artist: 'A1', artistId: 'a1'),
        ];
        for (final (album, song) in [('al1', 's1'), ('al2', 's2')]) {
          api.albumDetails[album] = Album(
            id: album,
            name: album,
            songs: [Song(id: song, title: song, albumId: album)],
          );
        }
        coordinator = AdaptiveLibrarySyncCoordinator(
          executor: serialDriftEngine(
            api: api,
            database: database,
            repository: repository,
            scanSettlePollInterval: const Duration(milliseconds: 1),
          ),
          database: database,
          serverConfigRepository: repository,
          networkType: NetworkType.wifi,
          staleAfter: const Duration(hours: 1),
          readHasActivePlayback: () => false,
        )..leaseProcess = SyncLeaseProcess(() async => '', singleProcess: true);
      });

      /// The library before the update: a committed catalog.
      Future<void> commit() async {
        final result = await coordinator.requestSync(
          const LibrarySyncRequest(
            intent: SyncRunIntent.repairLibrary,
            origin: SyncRunOrigin.interaction,
          ),
        );
        expect(result.status, LibrarySyncStatus.succeeded);
      }

      Future<void> settle(ProviderContainer container) async {
        for (var turn = 0; turn < 500; turn++) {
          await Future<void>.delayed(const Duration(milliseconds: 4));
          final state = container.read(
            requiredLibraryRebuildControllerProvider(upgrade),
          );
          if (state.retryPending && timers.waiting.isNotEmpty) return;
          if (state.status == RequiredLibraryRebuildStatus.complete ||
              state.status == RequiredLibraryRebuildStatus.failed) {
            return;
          }
        }
      }

      Future<ProviderContainer> open({
        Override? reachability,
        CacheSystemUpgradeService? upgradeService,
      }) async {
        sync = _EngineSync(coordinator);
        final container = _setupContainer(
          reachability: reachability,
          upgradeService: upgradeService,
          database: database,
          server: server,
          cacheReset: cacheReset,
          engine: coordinator,
          sync: sync,
          realGate: true,
        );
        addTearDown(container.dispose);
        container.listen(cacheUpgradeGateProvider, (_, _) {});
        await drainMicrotasks(turns: 60);
        _mount(container, upgrade);
        await settle(container);
        return container;
      }

      Future<void> fire(ProviderContainer container) async {
        await timers.fire();
        await settle(container);
      }

      Future<int> count(String sql) async =>
          (await database
                  .customSelect('SELECT COUNT(*) AS n FROM $sql')
                  .getSingle())
              .read<int>('n');

      void manyAlbums(int count) {
        api.fastPathPages[0] = [
          for (var i = 1; i <= count; i++)
            Album(id: 'al$i', name: 'N$i', artist: 'A1', artistId: 'a1'),
        ];
        for (var i = 1; i <= count; i++) {
          api.albumDetails['al$i'] = Album(
            id: 'al$i',
            name: 'N$i',
            artistId: 'a1',
            songs: [
              Song(id: 's$i', title: 's$i', albumId: 'al$i', artistId: 'a1'),
            ],
          );
        }
      }

      RequiredLibraryRebuildState screen(ProviderContainer container) =>
          container.read(requiredLibraryRebuildControllerProvider(upgrade));

      Future<int?> row(int id) =>
          database.cacheSystemStateDao.getVersion(id: id);

      for (final lock in [true, false]) {
        test(
          'nothing that fails after the erase commits erases again '
          '(${lock ? 'locked database' : 'cover and match clears'})',
          () => timers.run(() async {
            manyAlbums(5);
            await commit();
            int? markerAfterReset;
            var fail = true;
            cacheReset = lock
                ? _AfterErase(database, () async {
                    markerAfterReset = await row(7);
                    if (!fail) return;
                    fail = false;
                    throw SqliteException(
                      extendedResultCode: 5,
                      message: 'locked',
                    );
                  })
                : _CountingCacheReset(
                    database,
                    clearCoverArt: () async =>
                        throw const FileSystemException(),
                    clearIntegrationMatches: () async =>
                        throw StateError('after the commit'),
                  );
            final container = await open();
            if (lock) {
              // Written by the erase's own transaction.
              expect(markerAfterReset, 1004);
              await fire(container);
            }
            expect(
              screen(container).status,
              RequiredLibraryRebuildStatus.complete,
            );
            expect(cacheReset.resets, 1);
          }),
          skip: !sqliteAvailable,
        );
      }

      // A manual check raises the generation. An automatic one does not: it
      // ends the cut-off reset instead (library_sync_provider_test, #1854).
      test(
        'a deletion from a library a manual check refilled stays held',
        () => timers.run(() async {
          CacheSystemUpgradeService service() => CacheSystemUpgradeService(
            database: database,
            cacheResetService: cacheReset,
            currentEpoch: () async => 1004,
            hasCommittedCatalog: () async => true,
            triggerFullLibraryScan: () async => false,
          );
          manyAlbums(200);
          await commit();
          // A reset's erase, cut off before its rebuild.
          await service().markEraseDue();
          await service().resetRecoverableCache(1004);
          expect(await count('albums'), 0);
          // A window that did not know of the reset checks as usual.
          await coordinator.requestSync(
            const LibrarySyncRequest(
              intent: SyncRunIntent.manualCatalogCheck,
              origin: SyncRunOrigin.startup,
            ),
          );
          expect(await count('albums'), 200);

          manyAlbums(3);
          final container = await open(upgradeService: service());

          expect(sync.methods, isNot(contains('repairLibrary')));
          expect(await count('albums'), 200);
          final state = await database.librarySyncDao.getOrCreateState(
            serverId,
          );
          expect(state.candidateStatus, 'awaitingDeletionConfirmation');
          // The app opens, and Settings > Sync asks.
          expect(
            screen(container).status,
            RequiredLibraryRebuildStatus.complete,
          );
          expect(await row(CacheSystemStateDao.renewalStartedId), isNull);
          expect(container.read(cacheUpgradeGateProvider), isFalse);
        }),
        skip: !sqliteAvailable,
      );

      test(
        'a locked database heals however many failures came before',
        () => timers.run(() async {
          await commit();
          api.throwOnFastPath = const SubsonicConnectionException('down');
          final container = await open();
          await fire(container);
          api.throwOnFastPath = SqliteException(
            extendedResultCode: 5,
            message: 'locked',
          );
          for (var i = 0; i < 4; i++) {
            await fire(container);
            expect(screen(container).retryPending, isTrue, reason: 'try $i');
          }
          api.throwOnFastPath = null;
          await fire(container);
          expect(
            screen(container).status,
            RequiredLibraryRebuildStatus.complete,
          );
          expect(cacheReset.resets, 1);
        }),
        skip: !sqliteAvailable,
      );

      for (final (name, error) in [
        (
          'server error',
          const SubsonicGenericException(code: 500, message: 'x'),
        ),
        ('unreadable answer', StateError('parse')),
      ]) {
        test(
          'one album that cannot be read ($name) opens the app, and the '
          'ordinary sync brings it later',
          () => timers.run(() async {
            manyAlbums(5);
            await commit();
            api.albumErrors['al3'] = error;
            final container = await open();
            expect(
              screen(container).status,
              RequiredLibraryRebuildStatus.complete,
            );
            expect(await row(1), 1004);
            expect(await count("songs WHERE id = 's3'"), 0);
            expect(cacheReset.resets, 1);

            api.albumErrors.clear();
            final repository = ServerConfigRepository(
              database,
              credentials: FakeSyncCredentialStore()..savePassword('secret'),
            );
            final later =
                AdaptiveLibrarySyncCoordinator(
                    executor: serialDriftEngine(
                      api: api,
                      database: database,
                      repository: repository,
                      scanSettlePollInterval: const Duration(milliseconds: 1),
                    ),
                    database: database,
                    serverConfigRepository: repository,
                    networkType: NetworkType.wifi,
                    staleAfter: const Duration(hours: 1),
                    readHasActivePlayback: () => false,
                    now: () => DateTime.now().add(const Duration(hours: 9)),
                  )
                  ..leaseProcess = SyncLeaseProcess(
                    () async => '',
                    singleProcess: true,
                  );
            await later.requestSync(const LibrarySyncRequest.automatic());
            expect(await count("songs WHERE id = 's3'"), 1);
          }),
          skip: !sqliteAvailable,
        );
      }

      test(
        'a rebuild committed but not stamped opens the app without a server',
        () => timers.run(() async {
          manyAlbums(3);
          await commit();
          api.throwOnFastPath = const SubsonicConnectionException('down');
          (await open()).dispose();
          api.throwOnFastPath = null;
          await commit();
          api.calls.clear();
          final container = await open(
            reachability: serverReachabilityControllerProvider.overrideWith(
              () => _MutableReachability(ServerReachabilityStatus.offline),
            ),
          );
          expect(
            screen(container).status,
            RequiredLibraryRebuildStatus.complete,
          );
          expect(await row(1), 1004);
          expect(api.calls, isEmpty);
          expect(cacheReset.resets, 1);
        }),
        skip: !sqliteAvailable,
      );

      test(
        'a rebuild that committed and then lost the server is done',
        () => timers.run(() async {
          manyAlbums(3);
          await commit();
          api.throwOnFastPath = const SubsonicConnectionException('down');
          final container = await open();
          api.throwOnFastPath = null;
          await commit();
          api.throwOnFastPath = const SubsonicConnectionException('down');
          await fire(container);
          expect(
            screen(container).status,
            RequiredLibraryRebuildStatus.complete,
          );
          expect(cacheReset.resets, 1);
          // Another server's generation could equal it and stop the worker.
          expect(await row(8), isNull);
        }),
        skip: !sqliteAvailable,
      );

      for (final limited in [false, true]) {
        test(
          'a returning network waits out the backoff'
          '${limited ? ' and the Retry-After' : ''}; a tap does not',
          () => timers.run(() async {
            await commit();
            api.throwOnFastPath = limited
                ? SubsonicGenericException(
                    code: 429,
                    message: 'slow',
                    retryAt: DateTime.now().add(const Duration(hours: 1)),
                  )
                : const SubsonicConnectionException('down');
            late _MutableReachability server;
            final container = await open(
              reachability: serverReachabilityControllerProvider.overrideWith(
                () => server = _MutableReachability(
                  ServerReachabilityStatus.online,
                ),
              ),
            );
            // The ping after the next failed run goes unanswered.
            server.answers = false;
            await timers.fire();
            await Future<void>.delayed(const Duration(milliseconds: 500));
            expect(
              screen(container).status,
              RequiredLibraryRebuildStatus.waitingForNetwork,
            );
            expect(timers.waiting, isEmpty);
            final runs = sync.methods.length;

            server.answers = true;
            server
              ..set(ServerReachabilityStatus.offline)
              ..set(ServerReachabilityStatus.online);
            await settle(container);
            expect(sync.methods, hasLength(runs));
            expect(screen(container).retryPending, isTrue);
            final rest = limited
                ? const Duration(minutes: 59)
                : const Duration(minutes: 1);
            expect(timers.waiting.single, greaterThan(rest));

            await container
                .read(
                  requiredLibraryRebuildControllerProvider(upgrade).notifier,
                )
                .retry();
            await settle(container);
            expect(sync.methods, hasLength(runs + 1));
          }),
          skip: !sqliteAvailable,
        );
      }

      test(
        'only the timer climbs the ladder, and a return waits for Retry-After',
        () => timers.run(() async {
          await commit();
          api.throwOnFastPath = const SubsonicConnectionException('down');
          final container = await open();
          void windowReturn() =>
              container.read(desktopWindowReturnProvider.notifier).count();
          final notifier = container.read(
            requiredLibraryRebuildControllerProvider(upgrade).notifier,
          );
          expect(timers.waiting, [const Duration(minutes: 1)]);
          await notifier.retry();
          await settle(container);
          expect(timers.waiting, [const Duration(minutes: 1)]);
          var runs = sync.methods.length;
          windowReturn();
          await settle(container);
          expect(sync.methods, hasLength(++runs));
          expect(timers.waiting, [const Duration(minutes: 1)]);
          await fire(container);
          expect(timers.waiting, [const Duration(minutes: 2)]);

          api.throwOnFastPath = SubsonicGenericException(
            code: 429,
            message: 'slow',
            retryAt: DateTime.now().add(const Duration(hours: 1)),
          );
          await fire(container);
          expect(
            timers.waiting.single,
            greaterThan(const Duration(minutes: 59)),
          );
          runs = sync.methods.length;
          windowReturn();
          await settle(container);
          expect(sync.methods, hasLength(runs));
          await notifier.retry();
          await settle(container);
          expect(sync.methods, hasLength(runs + 1));
        }),
        skip: !sqliteAvailable,
      );

      test(
        'returning to a failed screen starts no run',
        () => timers.run(() async {
          await commit();
          api.throwOnFastPath = const SubsonicAuthException(message: 'refused');
          final container = await open();
          expect(screen(container).status, RequiredLibraryRebuildStatus.failed);
          final runs = sync.methods.length;
          container.read(desktopWindowReturnProvider.notifier).count();
          final foreground = container.read(
            librarySyncForegroundProvider.notifier,
          );
          foreground.setForeground(false);
          foreground.setForeground(true);
          await settle(container);
          expect(sync.methods, hasLength(runs));
          expect(timers.waiting, isEmpty);
        }),
        skip: !sqliteAvailable,
      );

      AdaptiveLibrarySyncCoordinator laterSync() {
        final repository = ServerConfigRepository(
          database,
          credentials: FakeSyncCredentialStore()..savePassword('secret'),
        );
        return AdaptiveLibrarySyncCoordinator(
          executor: serialDriftEngine(
            api: api,
            database: database,
            repository: repository,
            scanSettlePollInterval: const Duration(milliseconds: 1),
          ),
          database: database,
          serverConfigRepository: repository,
          networkType: NetworkType.wifi,
          staleAfter: const Duration(hours: 1),
          readHasActivePlayback: () => false,
          now: () => DateTime.now().add(const Duration(hours: 9)),
        )..leaseProcess = SyncLeaseProcess(() async => '', singleProcess: true);
      }

      test(
        'a server that answers while the start still looks is not missed',
        () => timers.run(() async {
          await commit();
          late _MutableReachability reach;
          final config = server;
          sync = _EngineSync(coordinator);
          final container = _setupContainer(
            database: database,
            server: config,
            cacheReset: cacheReset,
            engine: coordinator,
            sync: sync,
            realGate: true,
            reachability: serverReachabilityControllerProvider.overrideWith(
              () => reach = _MutableReachability(
                ServerReachabilityStatus.checking,
              ),
            ),
          );
          addTearDown(container.dispose);
          container.listen(cacheUpgradeGateProvider, (_, _) {});
          await drainMicrotasks(turns: 60);
          var answered = false;
          container.listen(requiredLibraryRebuildControllerProvider(upgrade), (
            _,
            next,
          ) {
            if (answered ||
                next.status != RequiredLibraryRebuildStatus.checkingNetwork) {
              return;
            }
            answered = true;
            scheduleMicrotask(() => reach.set(ServerReachabilityStatus.online));
          });
          await settle(container);
          expect(answered, isTrue);
          expect(
            screen(container).status,
            RequiredLibraryRebuildStatus.complete,
          );
        }),
        skip: !sqliteAvailable,
      );

      test(
        'a database locked while stamping waits and stamps later',
        () => timers.run(() async {
          await commit();
          final service = _LockedStamp(
            database: database,
            cacheReset: cacheReset,
            failures: 2,
          );
          final container = await open(upgradeService: service);
          expect(screen(container).retryPending, isTrue);
          await fire(container);
          expect(
            screen(container).status,
            RequiredLibraryRebuildStatus.complete,
          );
          expect(await row(1), 1004);
          expect(cacheReset.resets, 1);
        }),
        skip: !sqliteAvailable,
      );

      test(
        'a rebuild committed but not stamped opens the app when the server is '
        'lost during the wait',
        () => timers.run(() async {
          await commit();
          late _MutableReachability server;
          final container = await open(
            upgradeService: _LockedStamp(
              database: database,
              cacheReset: cacheReset,
              failures: 2,
            ),
            reachability: serverReachabilityControllerProvider.overrideWith(
              () => server = _MutableReachability(
                ServerReachabilityStatus.online,
              ),
            ),
          );
          expect(screen(container).retryPending, isTrue);
          server.set(ServerReachabilityStatus.offline);
          await settle(container);
          expect(
            screen(container).status,
            RequiredLibraryRebuildStatus.complete,
          );
        }),
        skip: !sqliteAvailable,
      );

      test(
        'a sync lease lost during a manual reset erases nothing and is tried '
        'again',
        () => timers.run(() async {
          await commit();
          var lose = true;
          cacheReset = _CountingCacheReset(
            database,
            // Runs right before the database erase, outside the lease.
            clearCoverArt: () async {
              if (!lose) return;
              lose = false;
              await database.customStatement(
                'DELETE FROM library_sync_execution_lease',
              );
            },
          );
          const manual = RequiredLibraryRebuildReason.manualCacheReset;
          sync = _EngineSync(coordinator);
          final container = _setupContainer(
            database: database,
            server: server,
            cacheReset: cacheReset,
            engine: coordinator,
            sync: sync,
          );
          addTearDown(container.dispose);
          _mount(container, manual);
          RequiredLibraryRebuildState state() =>
              container.read(requiredLibraryRebuildControllerProvider(manual));
          for (var turn = 0; turn < 500 && !state().retryPending; turn++) {
            await Future<void>.delayed(const Duration(milliseconds: 4));
          }
          expect(state().retryPending, isTrue);
          expect(sync.methods, isEmpty);
          expect(
            await database.select(database.albumsTable).get(),
            hasLength(2),
          );

          await timers.fire();
          for (
            var turn = 0;
            turn < 500 &&
                state().status != RequiredLibraryRebuildStatus.complete;
            turn++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 4));
          }
          expect(state().status, RequiredLibraryRebuildStatus.complete);
          expect(cacheReset.resets, 2);
          expect(
            await database.select(database.albumsTable).get(),
            hasLength(2),
          );
        }),
        skip: !sqliteAvailable,
      );

      test(
        'what a manual reset publishes under the lease is not fenced by it',
        () => timers.run(() async {
          await commit();
          const manual = RequiredLibraryRebuildReason.manualCacheReset;
          sync = _EngineSync(coordinator);
          final container = _setupContainer(
            database: database,
            server: server,
            cacheReset: cacheReset,
            engine: coordinator,
            sync: sync,
          );
          addTearDown(container.dispose);
          final fences = <SyncWriteFence?>[];
          container.listen(requiredLibraryRebuildControllerProvider(manual), (
            _,
            next,
          ) {
            if (next.status == RequiredLibraryRebuildStatus.clearingCache) {
              fences.add(SyncWriteFence.current);
            }
          });
          for (var turn = 0; turn < 500 && sync.methods.isEmpty; turn++) {
            await Future<void>.delayed(const Duration(milliseconds: 4));
          }
          expect(cacheReset.resets, 1);
          expect(fences, [null]);
        }),
        skip: !sqliteAvailable,
      );

      test(
        'a library erased for an older version is not stamped as renewed',
        () => timers.run(() async {
          await commit();
          await database.libraryDao.clearLibraryData(renewalEpoch: 1003);
          await commit();
          final container = await open(
            reachability: serverReachabilityControllerProvider.overrideWith(
              () => _MutableReachability(ServerReachabilityStatus.offline),
            ),
          );
          expect(
            screen(container).status,
            RequiredLibraryRebuildStatus.waitingForNetwork,
          );
          expect(await row(1), isNull);
        }),
        skip: !sqliteAvailable,
      );

      test(
        'a short list after the erase touches only what the erase kept',
        () => timers.run(() async {
          manyAlbums(12);
          await commit();
          await database.customStatement(
            "UPDATE songs SET starred = 1700000000 WHERE id = 's2'",
          );
          api.starredContent = const StarredContent(
            songs: [
              Song(id: 's2', title: 's2', albumId: 'al2', artistId: 'a1'),
            ],
          );
          final full = api.fastPathPages[0]!;
          api.throwOnFastPath = const SubsonicConnectionException('down');
          final container = await open();
          // Only the album of the like is live, by the likes pass.
          expect(await count('albums WHERE is_provisional = 0'), 1);
          api.throwOnFastPath = null;
          api.fastPathPages[0] = [full.first];
          await fire(container);
          expect(
            screen(container).status,
            RequiredLibraryRebuildStatus.complete,
          );

          api.fastPathPages[0] = full;
          await laterSync().requestSync(const LibrarySyncRequest.automatic());
          expect(await count('albums WHERE is_provisional = 0'), 12);
          expect(
            await count("songs WHERE id = 's2' AND starred IS NOT NULL"),
            1,
          );
        }),
        skip: !sqliteAvailable,
      );

      test(
        'a plain reset closed after its erase is refilled by the ordinary sync',
        () => timers.run(() async {
          manyAlbums(5);
          await commit();
          await LibraryCacheResetService(database: database).reset();
          final erasedAt = (await row(8))!;
          final later = laterSync();
          for (var i = 0; i < 3; i++) {
            await later.requestSync(const LibrarySyncRequest.automatic());
          }
          final state = await database.librarySyncDao.getOrCreateState(
            serverId,
          );
          expect(await count('albums WHERE is_provisional = 0'), 5);
          // Not a commit: the Android worker stands down until the catalog
          // next changes (open question, #1700).
          expect(state.currentGeneration, erasedAt);
        }),
        skip: !sqliteAvailable,
      );

      test(
        'applying the held deletion loses nothing the person chose',
        () => timers.run(() async {
          await commit();
          await database.customStatement(
            'UPDATE songs SET starred = 1700000000, user_rating = 4 '
            "WHERE id = 's2'",
          );
          final queue = await database
              .into(database.playQueueTable)
              .insert(
                PlayQueueTableCompanion.insert(updatedAt: DateTime.now()),
              );
          await database
              .into(database.playQueueItemsTable)
              .insert(
                PlayQueueItemsTableCompanion.insert(
                  queueId: queue,
                  songId: 's2',
                  sortOrder: 0,
                ),
              );
          await database
              .into(database.scrobbleQueueTable)
              .insert(
                ScrobbleQueueTableCompanion.insert(
                  songId: 's2',
                  submission: true,
                  createdAt: DateTime.now(),
                  nextAttemptAt: DateTime.now(),
                  expiresAt: DateTime.now().add(const Duration(days: 1)),
                  sessionKey: 'fixture',
                ),
              );
          await database
              .into(database.cachedTracksTable)
              .insert(
                CachedTracksTableCompanion.insert(
                  songId: 's2',
                  filePath: '/music/s2.mp3',
                  fileSize: 1,
                  format: 'mp3',
                  cacheType: CacheType.permanent,
                  downloadStatus: DownloadStatus.complete,
                  lastAccessedAt: DateTime.now(),
                ),
              );
          api.starredContent = const StarredContent(
            songs: [Song(id: 's2', title: 's2', albumId: 'al2')],
          );
          // The first rebuild is cut off after the likes pass brought the
          // liked song back.
          api.throwOnFastPath = const SubsonicConnectionException('down');
          final container = await open();
          // Gone from the server: only the erased library still has it.
          api.throwOnFastPath = null;
          api.fastPathPages[0] = [api.fastPathPages[0]!.first];
          await fire(container);

          expect(sync.methods, [
            'forceFullSync',
            'forceFullSync',
            'repairLibrary',
          ]);
          expect(
            container
                .read(requiredLibraryRebuildControllerProvider(upgrade))
                .status,
            RequiredLibraryRebuildStatus.complete,
          );
          expect(
            (await database.librarySyncDao.getOrCreateState(serverId))
                .candidateStatus,
            isNull,
          );
          expect(
            await count(
              "songs WHERE id = 's2' AND starred IS NOT NULL "
              'AND user_rating = 4',
            ),
            1,
          );
          for (final table in [
            'play_queue_items',
            'scrobble_queue',
            'cached_tracks',
          ]) {
            expect(
              await count("$table WHERE song_id = 's2'"),
              1,
              reason: table,
            );
          }
          // What is gone from the server waits in Unavailable Items.
          expect(
            await count("library_recovery_review WHERE old_id = 'al2'"),
            1,
          );
          expect(cacheReset.resets, 1);
        }),
        skip: !sqliteAvailable,
      );

      test(
        'a song that is only liked stays liked when the server drops both',
        () => timers.run(() async {
          api.starredContent = const StarredContent(
            songs: [Song(id: 's2', title: 's2', albumId: 'al2')],
          );
          await commit();
          api.throwOnFastPath = const SubsonicConnectionException('down');
          final container = await open();
          api.throwOnFastPath = null;
          api.starredContent = const StarredContent();
          api.fastPathPages[0] = [api.fastPathPages[0]!.first];
          await fire(container);

          expect(sync.methods.last, 'repairLibrary');
          expect(
            await count("songs WHERE id = 's2' AND starred IS NOT NULL"),
            1,
          );
          expect(await count("library_recovery_review WHERE old_id = 's2'"), 1);
        }),
        skip: !sqliteAvailable,
      );

      test(
        'an open circuit does not answer the retries of a rebuild',
        () => timers.run(() async {
          await commit();
          api.throwOnFastPath = const SubsonicConnectionException('down');
          final container = await open();
          for (var failure = 0; failure < 3; failure++) {
            await fire(container);
          }
          expect(
            (await database.librarySyncDao.getOrCreateState(serverId))
                .failureStreak,
            greaterThanOrEqualTo(3),
          );
          api.throwOnFastPath = null;
          api.calls.clear();
          await fire(container);
          expect(api.calls, isNotEmpty);
          expect(sync.last!.planReason, isNot('endpointCircuitOpen'));
          expect(
            container
                .read(requiredLibraryRebuildControllerProvider(upgrade))
                .status,
            RequiredLibraryRebuildStatus.complete,
          );
          expect(cacheReset.resets, 1);
        }),
        skip: !sqliteAvailable,
      );

      test(
        'a Retry-After of the server outlasts the ladder',
        () => timers.run(() async {
          await commit();
          api.throwOnFastPath = SubsonicGenericException(
            code: 429,
            message: 'slow down',
            retryAt: DateTime.now().add(const Duration(hours: 1)),
          );
          await open();
          expect(
            timers.waiting.single,
            greaterThan(const Duration(minutes: 59)),
          );
        }),
        skip: !sqliteAvailable,
      );

      test(
        'the quick retries reach the attempt that commits by count',
        () => timers.run(() async {
          await commit();
          // A kept like and a server whose scan status cannot be read: the
          // snapshot waits, and the third attempt is accepted by count.
          await database.customStatement(
            "UPDATE songs SET starred = 1700000000 WHERE id = 's2'",
          );
          api.starredContent = const StarredContent(
            songs: [Song(id: 's2', title: 's2', albumId: 'al2')],
          );
          api.onGetScanStatus = () async =>
              throw const SubsonicConnectionException('no scan status');
          final container = await open();
          expect(timers.waiting, [const Duration(seconds: 5)]);
          await fire(container);
          expect(timers.waiting, [const Duration(seconds: 10)]);
          await fire(container);
          expect(
            container
                .read(requiredLibraryRebuildControllerProvider(upgrade))
                .status,
            RequiredLibraryRebuildStatus.complete,
          );
          expect(cacheReset.resets, 1);
        }),
        skip: !sqliteAvailable,
      );
    });

    test(
      'a manual reset does not erase what the renewal already erased',
      () async {
        await marker(1004);
        final container = _setupContainer(
          database: database,
          server: server,
          cacheReset: cacheReset,
          engine: engine,
          sync: newSync(),
          extra: [cacheSystemUpgradeRequiredProvider.overrideWithValue(true)],
        );
        addTearDown(container.dispose);
        _mount(container, RequiredLibraryRebuildReason.manualCacheReset);
        await drainMicrotasks(turns: 60);
        expect(cacheReset.resets, 0);
      },
      skip: !sqliteAvailable,
    );

    test('a manual reset erases despite a scan', () async {
      engine.scanning = true;
      await visit(RequiredLibraryRebuildReason.manualCacheReset);
      expect(cacheReset.resets, 1);
    }, skip: !sqliteAvailable);
  });
}
