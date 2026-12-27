import 'dart:async';
import 'dart:math';
import 'dart:ui' show PlatformDispatcher;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:convert/convert.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/database_location.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_address_probe.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/library/data/adaptive_library_sync_coordinator.dart';
import 'package:navis/src/features/library/data/android_background_sync.dart';
import 'package:navis/src/features/library/data/library_sync_execution_bootstrap.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/player/data/scrobble_service.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/providers/provider_retry.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/utils/credential_redaction.dart';
import 'package:navis/src/utils/network_cost_bridge.dart';
import 'package:navis/src/utils/network_usage_meter.dart';

const _backgroundSyncChannel = MethodChannel('com.navis.app/background_sync');

/// The worker's own connection waits this long for the writer lock (the app's
/// is [NavisDatabase.defaultBusyLimit]), so a long foreground write doesn't
/// fail the pass. Only the worker waits this long; startup and UI never do.
const _backgroundSyncBusyLimit = Duration(seconds: 30);

/// Post-sync work (scrobble delivery) must finish by this point of the run,
/// well inside Kotlin's 8-minute `withTimeout`. A row or item started just
/// before it can still wait ~100 s during the drain (run ends by ~7:40).
const _postSyncDeadline = Duration(minutes: 6);

/// A post-sync phase is skipped when less than this is left of the budget.
const _postSyncMinBudget = Duration(seconds: 30);

/// Same lease TTL and heartbeat cadence as the sync coordinator.
const _postSyncLeaseTtl = Duration(minutes: 10);
const _postSyncLeaseHeartbeat = Duration(minutes: 1);

final _backgroundSyncDatabaseOverride = navisDatabaseProvider.overrideWith((
  ref,
) {
  final database = NavisDatabase.withBusyLimit(_backgroundSyncBusyLimit);
  ref.onDispose(database.close);
  return database;
});

/// Android WorkManager's retained Dart entrypoint. It intentionally creates no
/// app shell, player, audio handler, notification bootstrap, or diagnostics
/// HTTP server.
///
/// Like `main()`, it prints through the credential-redacting zone and reports
/// uncaught errors redacted, so a debug build never logs a stream URL's token.
@pragma('vm:entry-point')
Future<void> navisBackgroundSyncEntrypoint() =>
    runWithCredentialRedactedPrint(_runBackgroundSyncWorker);

Future<void> _runBackgroundSyncWorker() async {
  WidgetsFlutterBinding.ensureInitialized();
  PlatformDispatcher.instance.onError = reportUncaughtErrorRedacted;
  final runner = _HeadlessBackgroundSyncRunner();
  final lifetime = Completer<void>();
  _backgroundSyncChannel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'runAutomaticBackgroundSync':
        final command = _BackgroundWorkerCommand.tryParse(call.arguments);
        if (command == null) {
          return const <String, Object?>{'category': 'permanentFailure'};
        }
        return await runner.run(command);
      case 'cancel':
        await runner.cancel();
        return true;
      case 'shutdown':
        await runner.cancel();
        if (!lifetime.isCompleted) {
          lifetime.complete();
        }
        return true;
      default:
        throw MissingPluginException('Unknown background sync command.');
    }
  });
  await _backgroundSyncChannel.invokeMethod<void>('ready');
  await lifetime.future;
}

@visibleForTesting
Future<Map<String, Object?>> runAndroidBackgroundSyncForTesting({
  required NavisDatabase database,
  required SecureCredentialStore credentials,
  required String profileKey,
}) => _HeadlessBackgroundSyncRunner()._run(
  _BackgroundWorkerCommand(
    profileKey: profileKey,
    workId: 'fixture',
    attemptCount: 0,
  ),
  databaseOverride: database,
  credentialsOverride: credentials,
);

@visibleForTesting
String backgroundSyncCategoryFor(
  LibrarySyncState state, {
  required bool hasActivePlayback,
}) {
  if (state.planReason == 'leaseHeld') {
    return 'leaseHeld';
  }
  // WorkManager's retry covers a silent failure, which the coordinator will
  // retry soon. The worker stops after a few attempts, so this is bounded.
  if (state.isSilentFailure) return 'transientFailure';
  return switch (state.status) {
    LibrarySyncStatus.succeeded ||
    LibrarySyncStatus.partial ||
    LibrarySyncStatus.skipped => 'succeeded',
    LibrarySyncStatus.deferred when state.scanDeferred => 'deferredScanChanged',
    LibrarySyncStatus.deferred =>
      hasActivePlayback ? 'deferredPlayback' : 'deferredPolicy',
    LibrarySyncStatus.failed => 'permanentFailure',
    LibrarySyncStatus.cancelled => 'stoppedBySystem',
    LibrarySyncStatus.idle || LibrarySyncStatus.running => 'noWorkDue',
  };
}

/// Records a worker deferral before network bootstrap while setup owns sync.
Future<bool> deferAndroidBackgroundSyncForSetup({
  required NavisDatabase database,
  required ServerConfigModel config,
  required DateTime startedAt,
}) async {
  if (!await isInitialCatalogSetupPending(database, config)) return false;
  final completedAt = DateTime.now();
  await database.librarySyncDao.writeAndroidBackgroundStatus(
    serverId: config.id!,
    workerCompletedAt: completedAt,
    workerDurationMs: completedAt.difference(startedAt).inMilliseconds,
    workerResult: 'deferredSetup',
  );
  return true;
}

/// Delivers due scrobble submissions and then runs [backfill] while the worker
/// holds one execution lease, within the run's budget. Runs only when every gate passes; a failed
/// gate skips everything. Uses the lease DAO directly (not the coordinator's
/// write fence): a fenced `markDelivered` failing after a sent scrobble would
/// duplicate it.
@visibleForTesting
Future<void> runBackgroundPostSyncWork({
  required NavisDatabase database,
  required int serverId,
  required DriftScrobbleService scrobbles,
  required Future<bool> Function() isProfileCurrent,
  required bool Function() appEngineAlive,
  required bool Function() playbackActive,
  required bool Function() policyAllows,
  required bool Function() cancelled,
  required Duration Function() elapsed,
  Duration deadline = _postSyncDeadline,
  Duration leaseTtl = _postSyncLeaseTtl,
  Duration heartbeatInterval = _postSyncLeaseHeartbeat,
  Stream<void>? heartbeatTicks,
  void Function()? onHeartbeat,
  Future<void> Function()? backfill,
  Future<void> Function()? stopBackfill,
  Duration backfillStopPoll = const Duration(seconds: 1),
}) async {
  if (!await isProfileCurrent()) return;
  if (appEngineAlive() || playbackActive() || !policyAllows()) return;
  if (deadline - elapsed() < _postSyncMinBudget) return;

  final dao = database.librarySyncDao;
  final token = hex.encode(
    List<int>.generate(24, (_) => Random.secure().nextInt(256)),
  );
  try {
    if (!await dao.acquireExecutionLease(
      serverId: serverId,
      ownerToken: token,
      ownerKind: 'androidWorker',
      now: DateTime.now(),
      ttl: leaseTtl,
    )) {
      return;
    }
  } on Object {
    return; // Lock timeout or failure: someone else is busy; try next run.
  }
  var leaseLost = false;
  // [heartbeatTicks] replaces the timer so tests drive heartbeats directly.
  final heartbeat = (heartbeatTicks ?? Stream.periodic(heartbeatInterval))
      .listen((_) {
        unawaited(
          dao
              .heartbeatExecutionLease(
                serverId: serverId,
                ownerToken: token,
                now: DateTime.now(),
                ttl: leaseTtl,
              )
              // A busy writer lock says nothing about ownership; keep going.
              .catchError(isDatabaseLockTimeout)
              .then((owned) {
                if (!owned) leaseLost = true;
                onHeartbeat?.call();
              }),
        );
      });
  bool shouldStop() =>
      leaseLost ||
      cancelled() ||
      elapsed() >= deadline ||
      appEngineAlive() ||
      playbackActive() ||
      !policyAllows();
  try {
    Future<Set<int>> due() async => {
      for (final row in await scrobbles.dueEntries(submissionsOnly: true))
        row.id,
    };
    // flushDue handles at most 50 rows per provider and server in a pass. Rows
    // a rate limit skips stay due, so a pass that changes nothing ends the loop.
    while (!shouldStop()) {
      final before = await due();
      if (before.isEmpty) break;
      await scrobbles.flushDue(shouldStop: shouldStop, submissionsOnly: true);
      final after = await due();
      if (after.isEmpty ||
          (after.length == before.length && after.containsAll(before))) {
        break;
      }
    }
    if (backfill != null &&
        !shouldStop() &&
        deadline - elapsed() >= _postSyncMinBudget) {
      // The service's own stopAndWait is the clean cancel; poll for the stop
      // condition because no future completes when the lease is lost.
      Future<void>? stopping;
      final watch = Timer.periodic(backfillStopPoll, (timer) {
        if (!shouldStop()) return;
        timer.cancel();
        stopping = stopBackfill?.call();
      });
      try {
        await backfill();
      } on Object {
        // Best effort; the next run retries.
      } finally {
        watch.cancel();
      }
      await stopping;
    }
  } finally {
    await heartbeat.cancel();
    try {
      await dao.releaseExecutionLease(serverId: serverId, ownerToken: token);
    } on Object {
      // The TTL expires an unreleased lease.
    }
  }
}

class _HeadlessBackgroundSyncRunner {
  Future<Map<String, Object?>>? _running;
  AdaptiveLibrarySyncCoordinator? _coordinator;

  Future<Map<String, Object?>> run(_BackgroundWorkerCommand command) {
    return _running ??= _run(command).whenComplete(() {
      _running = null;
    });
  }

  bool _cancelled = false;

  Future<void> cancel() async {
    _cancelled = true;
    final coordinator = _coordinator;
    if (coordinator != null) {
      await coordinator.cancelAndWait();
    }
  }

  Future<Map<String, Object?>> _run(
    _BackgroundWorkerCommand command, {
    NavisDatabase? databaseOverride,
    SecureCredentialStore? credentialsOverride,
  }) async {
    _cancelled = false;
    final budget = Stopwatch()..start();
    final container = ProviderContainer(
      retry: navisProviderRetry,
      overrides: [
        if (databaseOverride != null)
          navisDatabaseProvider.overrideWithValue(databaseOverride)
        else
          _backgroundSyncDatabaseOverride,
      ],
    );
    final database = container.read(navisDatabaseProvider);
    SubsonicApiClient? client;
    BackgroundSyncPolicyTracker? policyTracker;
    int? activeServerId;
    var startedAt = DateTime.now();
    Future<Map<String, Object?>> finish(
      String category, {
      bool retry = false,
      bool recordStartedAt = false,
      LibrarySyncState? state,
    }) async {
      final serverId = activeServerId;
      if (serverId != null) {
        final completedAt = DateTime.now();
        await database.librarySyncDao.writeAndroidBackgroundStatus(
          serverId: serverId,
          workerStartedAt: recordStartedAt ? startedAt : null,
          workerCompletedAt: completedAt,
          workerDurationMs: completedAt.difference(startedAt).inMilliseconds,
          workerResult: category,
        );
      }
      return _result(category, retry: retry, state: state);
    }

    try {
      // Opening the database migrates it, and only the app engine may. This
      // gate runs before anything reads or writes, including a status row.
      if (databaseOverride == null) {
        final file = await resolveDatabaseFile();
        // A damage marker defers too: the app engine repairs, never the worker.
        if (NavisDatabase.schemaUpgradePending(file) ||
            damageMarkerExists(file)) {
          return _result('deferredUpgrade');
        }
      }
      final repository = ServerConfigRepository(
        database,
        credentials: credentialsOverride ?? FlutterSecureCredentialStore(),
      );
      final retained = await repository.getRetainedServer();
      activeServerId = retained?.id;
      final config = await repository.getActiveServer();
      if (config == null || config.id == null) {
        return await finish('credentialUnavailable', recordStartedAt: true);
      }
      activeServerId = config.id;

      // A cancelled/replaced profile can leave a WorkManager dispatch racing
      // with reconciliation. The worker input contains only this opaque key,
      // which is enough to reject that stale request without touching the new
      // active account or making a network request.
      if (AndroidBackgroundSyncScheduler.profileKeyFor(config) !=
          command.profileKey) {
        return _result('noWorkDue');
      }

      startedAt = DateTime.now();
      await database.librarySyncDao.writeAndroidBackgroundStatus(
        serverId: config.id!,
        workId: command.workId,
        workState: 'running',
        attemptCount: command.attemptCount,
        workerStartedAt: startedAt,
        workerStopReason: 'none',
      );

      if (await deferAndroidBackgroundSyncForSetup(
        database: database,
        config: config,
        startedAt: startedAt,
      )) {
        return _result('deferredSetup');
      }

      final persisted = await database.librarySyncDao.getOrCreateState(
        config.id!,
      );
      // After a library erase only its rebuild may make rows live again.
      if (!persisted.androidBackgroundSyncEnabled ||
          persisted.currentGeneration == 0 ||
          await database.cacheSystemStateDao.nothingCommittedSinceErase(
            persisted.currentGeneration,
          )) {
        return await finish('noWorkDue');
      }

      final settings = await database.appSettingsDao.getSettings();
      final unmeteredOnly = settings?.backgroundSyncUnmeteredOnly ?? true;
      final tracker = await BackgroundSyncPolicyTracker.create(
        readConnectivity: Connectivity().checkConnectivity,
        connectivityChanges: Connectivity().onConnectivityChanged,
        readNativeMetered: () async =>
            await NetworkCostBridge().isActiveNetworkMetered() ?? true,
        backgroundSyncUnmeteredOnly: unmeteredOnly,
      );
      policyTracker = tracker;
      if (tracker.hasActivePlayback) {
        return await finish('deferredPlayback');
      }
      if (!tracker.current.allowsBackgroundSync) {
        return await finish('deferredPolicy');
      }

      final meter = NetworkUsageMeter(
        dao: database.networkUsageDao,
        readNetworkType: () => tracker.current.networkType,
      );
      final authConfig = SubsonicAuthConfig(
        username: config.username,
        password: config.password,
        apiVersion: config.apiVersion,
        authType: config.useLegacyAuth
            ? SubsonicAuthType.legacyPassword
            : SubsonicAuthType.token,
      );
      // With a second address, use the first that answers. ponytail: no
      // mid-run failover; the next WorkManager run probes again.
      final baseUrl = await resolveReachableServerUrl(
        config,
        networkType: tracker.current.networkType,
        vpn: (await Connectivity().checkConnectivity()).contains(
          ConnectivityResult.vpn,
        ),
        probe: (url, role) async {
          // Credentials go to the second address only if it looks like the
          // server the primary address showed (see probeServerAddress).
          final stored = storedServerFingerprint(config.capabilitiesJson);
          final primary = role == primaryRole(config);
          if (!primary && stored == null) return false;
          final window = probeTimeoutsFor(role);
          return await probeServerAddress(
                url,
                authConfig,
                connect: window.connect,
                receive: window.receive,
                expected: primary ? null : stored,
              ) !=
              null;
        },
      );
      if (baseUrl == null) return await finish('transientFailure', retry: true);
      client = SubsonicApiClient(
        baseUrl: baseUrl,
        identityUrl: config.url,
        idKey: database.serverDao.idKeyOf(config.id),
        readKnownIdKeys: () => database.serverDao.knownIdKeys,
        authConfig: authConfig,
        enableLogging: false,
        maxConnectionsPerHost: 4,
        reportNetworkUsage: meter.record,
      );
      final coordinator = LibrarySyncExecutionBootstrap.createCoordinator(
        readClient: () => client,
        database: database,
        serverConfigRepository: repository,
        initialNetworkType: tracker.current.networkType,
        readSyncNetworkPolicy: () => tracker.current,
        staleAfter: syncStaleAfterForInterval(
          settings?.syncIntervalMinutes ?? 60,
        ),
        readHasActivePlayback: () => tracker.hasActivePlayback,
        readIsForeground: () => false,
        executionOwnerKind: 'androidWorker',
        isBackgroundExecution: true,
      );
      _coordinator = coordinator;
      final state = await coordinator.requestSync(
        const LibrarySyncRequest.automatic(origin: SyncRunOrigin.androidWorker),
      );
      final category = backgroundSyncCategoryFor(
        state,
        hasActivePlayback: tracker.hasActivePlayback,
      );
      final result = await finish(category, state: state);
      // The sync status is already recorded; post-sync work never changes it.
      if (category == 'succeeded') {
        await _runPostSync(
          container: container,
          database: database,
          repository: repository,
          serverId: config.id!,
          profileKey: command.profileKey,
          client: client,
          tracker: tracker,
          elapsed: () => budget.elapsed,
        );
      }
      return result;
    } on SyncCancelledException {
      return await finish('stoppedBySystem');
    } on Object {
      // Bootstrap failed before the coordinator owned the pass.
      return await finish('transientFailure', retry: true);
    } finally {
      _coordinator = null;
      await policyTracker?.dispose();
      client?.close(force: true);
      container.dispose();
    }
  }

  /// Delivers queued scrobbles after a successful sync. Swallows its errors.
  Future<void> _runPostSync({
    required ProviderContainer container,
    required NavisDatabase database,
    required ServerConfigRepository repository,
    required int serverId,
    required String profileKey,
    required SubsonicApiClient client,
    required BackgroundSyncPolicyTracker tracker,
    required Duration Function() elapsed,
  }) async {
    try {
      final settings = await database.appSettingsDao.getSettings();
      // Never let flushDue clear the queue because settings were unread.
      if (settings == null) return;
      final policy = IntegrationPolicy.resolve(
        masterEnabled: settings.externalIntegrationsEnabled,
        disabledJson: settings.disabledIntegrations,
        useLrclib: settings.useLrclib,
        updateCheckEnabled: settings.updateCheckEnabled,
        listenBrainzScrobblingEnabled: settings.listenBrainzScrobblingEnabled,
        lastFmVerified: false,
        listenBrainzVerified: settings.listenBrainzTokenValid,
      );
      final credentialStore = container.read(
        externalScrobbleCredentialStoreProvider,
      );
      final scrobbles = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: (id) => sourceOf(id, api: client),
        readScrobbleEnabled: () => settings.scrobbleEnabled,
        readListenBrainzCredentials: () => readListenBrainzScrobbleCredentials(
          policy: policy,
          readToken: credentialStore.readListenBrainzToken,
        ),
        createListenBrainzClient: () =>
            container.read(listenBrainzApiClientProvider),
        onListenBrainzInvalidToken: () {
          unawaited(
            database.appSettingsDao.updateListenBrainzScrobblingState(
              enabled: false,
              tokenValid: false,
            ),
          );
        },
        readReachable: () => true,
      );
      // Backfill-only service: never start()ed, so no queue and no downloads.
      // The worker's own limiters apply (LRCLIB/Deezer clients per isolate).
      // Listen first: Riverpod pauses providers nobody listens to.
      final settingsSubscription = container.listen(
        appSettingsProvider,
        (_, _) {},
      );
      try {
        await container.read(appSettingsProvider.future);
        final downloads = container.read(
          Provider<DownloadService>((ref) {
            final service = buildDownloadService(
              ref,
              sourceFor: (id) => sourceOf(id, api: client),
              isConnected: () => true,
              ownsProgressNotification: false,
              // Offline reads as "stop": the backfill ends at its next check.
              readIsOnline: () =>
                  !_cancelled &&
                  !tracker.appEngineAlive &&
                  !tracker.hasActivePlayback &&
                  tracker.current.allowsBackgroundSync,
              readIsWifi: () => tracker.current.networkType == NetworkType.wifi,
            );
            ref.onDispose(() => unawaited(service.dispose()));
            return service;
          }),
        );
        await runBackgroundPostSyncWork(
          database: database,
          serverId: serverId,
          scrobbles: scrobbles,
          isProfileCurrent: () async {
            final active = await repository.getActiveServer();
            return active != null &&
                AndroidBackgroundSyncScheduler.profileKeyFor(active) ==
                    profileKey;
          },
          appEngineAlive: () => tracker.appEngineAlive,
          playbackActive: () => tracker.hasActivePlayback,
          policyAllows: () => tracker.current.allowsBackgroundSync,
          cancelled: () => _cancelled,
          elapsed: elapsed,
          backfill: downloads.runBackgroundBackfill,
          stopBackfill: downloads.stopAndWait,
        );
        await scrobbles.dispose();
      } finally {
        settingsSubscription.close();
      }
    } on Object {
      // Post-sync work is best effort; the queue stays for the next run.
    }
  }

  Map<String, Object?> _result(
    String category, {
    bool retry = false,
    LibrarySyncState? state,
  }) {
    return <String, Object?>{
      'category': category,
      'retry': retry,
      'requests': state?.apiRequests ?? 0,
      'bytes': state?.lastRunBytes ?? 0,
    };
  }
}

/// Keeps a headless worker's network and playback policy current.
///
/// The coordinator and engine invoke their supplied policy reader at their
/// existing execution gates. This tracker makes those reads reflect both a
/// connectivity transition and a native metering change that occurs after the
/// worker has started. Native playback is polled on the same two-second timer;
/// live sessions, including paused playback, reach the existing admission gates.
class BackgroundSyncPolicyTracker {
  new _({
    required SyncNetworkPolicy initialPolicy,
    required this._hasActivePlayback,
    required this._appEngineAlive,
    required this._readConnectivity,
    required this._connectivityChanges,
    required this._readNativeMetered,
    required this._backgroundSyncUnmeteredOnly,
    required this._refreshInterval,
  }) : _current = initialPolicy;

  static Future<BackgroundSyncPolicyTracker> create({
    required Future<List<ConnectivityResult>> Function() readConnectivity,
    required Stream<List<ConnectivityResult>> connectivityChanges,
    required Future<bool> Function() readNativeMetered,
    required bool backgroundSyncUnmeteredOnly,
    Duration refreshInterval = const Duration(seconds: 2),
  }) async {
    final tracker = BackgroundSyncPolicyTracker._(
      hasActivePlayback: await _readPlaybackActive(),
      appEngineAlive: await _readAppEngineAlive(),
      initialPolicy: await _resolve(
        readConnectivity: readConnectivity,
        readNativeMetered: readNativeMetered,
        backgroundSyncUnmeteredOnly: backgroundSyncUnmeteredOnly,
      ),
      readConnectivity: readConnectivity,
      connectivityChanges: connectivityChanges,
      readNativeMetered: readNativeMetered,
      backgroundSyncUnmeteredOnly: backgroundSyncUnmeteredOnly,
      refreshInterval: refreshInterval,
    );
    tracker._start();
    return tracker;
  }

  final Future<List<ConnectivityResult>> Function() _readConnectivity;
  final Stream<List<ConnectivityResult>> _connectivityChanges;
  final Future<bool> Function() _readNativeMetered;
  final bool _backgroundSyncUnmeteredOnly;
  final Duration _refreshInterval;
  SyncNetworkPolicy _current;
  bool _hasActivePlayback;
  bool _appEngineAlive;
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  Timer? _refreshTimer;
  Future<void> _pendingRefresh = Future<void>.value();

  SyncNetworkPolicy get current => _current;

  bool get hasActivePlayback => _hasActivePlayback;

  /// True while the app's own engine exists (the app is open or its audio
  /// service is alive); the worker then leaves post-sync work to it.
  bool get appEngineAlive => _appEngineAlive;

  void _start() {
    _subscription = _connectivityChanges.listen((_) => _queueRefresh());
    _refreshTimer = Timer.periodic(_refreshInterval, (_) => _queueRefresh());
  }

  Future<void> refresh() async {
    _hasActivePlayback = await _readPlaybackActive();
    _appEngineAlive = await _readAppEngineAlive();
    _current = await _resolve(
      readConnectivity: _readConnectivity,
      readNativeMetered: _readNativeMetered,
      backgroundSyncUnmeteredOnly: _backgroundSyncUnmeteredOnly,
    );
  }

  void _queueRefresh() {
    _pendingRefresh = _pendingRefresh.then((_) => refresh());
  }

  Future<void> dispose() async {
    _refreshTimer?.cancel();
    await _subscription?.cancel();
    await _pendingRefresh;
  }

  static Future<bool> _readPlaybackActive() async {
    try {
      return await _backgroundSyncChannel.invokeMethod<bool>(
            'isPlaybackActive',
          ) ??
          true;
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  /// Fails safe: an unreadable probe counts as alive, so the worker skips.
  static Future<bool> _readAppEngineAlive() async {
    try {
      return await _backgroundSyncChannel.invokeMethod<bool>(
            'isAppEngineAlive',
          ) ??
          true;
    } on PlatformException {
      return true;
    } on MissingPluginException {
      return true;
    }
  }

  static Future<SyncNetworkPolicy> _resolve({
    required Future<List<ConnectivityResult>> Function() readConnectivity,
    required Future<bool> Function() readNativeMetered,
    required bool backgroundSyncUnmeteredOnly,
  }) async {
    final connectivity = await readConnectivity();
    return resolveSyncNetworkPolicy(
      networkType: resolveNetworkType(connectivity),
      nativeMetered: await readNativeMetered(),
      backgroundSyncUnmeteredOnly: backgroundSyncUnmeteredOnly,
    );
  }
}

/// Strictly validates the small Kotlin-to-Dart work protocol. No profile
/// identity or credential can cross this boundary.
class _BackgroundWorkerCommand {
  const new({
    required this.profileKey,
    required this.workId,
    required this.attemptCount,
  });

  final String profileKey;
  final String workId;
  final int attemptCount;

  static _BackgroundWorkerCommand? tryParse(Object? value) {
    if (value is! Map) {
      return null;
    }
    final profileKey = value['profileKey'];
    final workId = value['workId'];
    final attempts = value['attemptCount'];
    if (profileKey is! String ||
        !RegExp(r'^[0-9a-f]{32}$').hasMatch(profileKey) ||
        workId is! String ||
        !RegExp(r'^[0-9a-fA-F-]{1,64}$').hasMatch(workId) ||
        attempts is! int) {
      return null;
    }
    return _BackgroundWorkerCommand(
      profileKey: profileKey,
      workId: workId,
      attemptCount: attempts.clamp(0, 100),
    );
  }
}
