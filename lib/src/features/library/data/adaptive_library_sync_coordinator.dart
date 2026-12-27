import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:convert/convert.dart';
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/sync_write_fence.dart';
import 'package:navis/src/api/sync_request_scope.dart';
import 'package:navis/src/features/library/data/sync_attempt_recorder.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/data/library_sync_planner.dart';
import 'package:navis/src/features/library/data/sync_lease_process.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/domain/sync_run_contract.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/connectivity.dart';

/// `failureCategory` the engine returns when a scan-triggered promotion waits
/// because the server scanned during collection.
const _scanChangedCategory = 'scanChanged';

class AdaptiveLibrarySyncCoordinator implements LibrarySyncEngine {
  new({
    required this._executor,
    required this._database,
    required this._serverConfigRepository,
    NetworkType? networkType,
    this._readSyncNetworkPolicy,
    required this.staleAfter,
    required this._readHasActivePlayback,
    bool Function()? readIsForeground,
    DateTime Function()? now,
    this._planner = const LibrarySyncPlanner(),
    String executionOwnerKind = 'foreground',
    this._isBackgroundExecution = false,
    Duration? executionLeaseTtl,
    Duration? executionLeaseHeartbeatInterval,
    this._leaseReleaseRetryDelays = _defaultLeaseReleaseRetryDelays,
  }) : _legacyNetworkType = networkType,
       _readIsForeground = readIsForeground ?? _alwaysForeground,
       _now = now ?? DateTime.now,
       _executionOwnerKind = _validateOwnerKind(executionOwnerKind),
       _executionLeaseTtl = executionLeaseTtl ?? _defaultExecutionLeaseTtl,
       _executionLeaseHeartbeatInterval =
           executionLeaseHeartbeatInterval ??
           _defaultExecutionLeaseHeartbeatInterval {
    if (_executionLeaseTtl <= Duration.zero ||
        _executionLeaseHeartbeatInterval <= Duration.zero ||
        _executionLeaseHeartbeatInterval >= _executionLeaseTtl) {
      throw ArgumentError.value(
        _executionLeaseHeartbeatInterval,
        'executionLeaseHeartbeatInterval',
        'must be positive and shorter than executionLeaseTtl',
      );
    }
  }

  static bool _alwaysForeground() => true;

  static String _validateOwnerKind(String value) {
    return switch (value) {
      'foreground' || 'androidWorker' => value,
      _ => throw ArgumentError.value(
        value,
        'executionOwnerKind',
        'must be foreground or androidWorker',
      ),
    };
  }

  final SyncPlanExecutor _executor;
  DriftLibrarySyncEngine? get driftExecutor => switch (_executor) {
    final DriftLibrarySyncEngine drift => drift,
    _ => null,
  };
  final NavisDatabase _database;
  final ServerConfigRepository _serverConfigRepository;
  final NetworkType? _legacyNetworkType;
  final SyncNetworkPolicy Function()? _readSyncNetworkPolicy;
  final Duration staleAfter;
  final bool Function() _readHasActivePlayback;
  final bool Function() _readIsForeground;
  final DateTime Function() _now;
  final LibrarySyncPlanner _planner;
  final String _executionOwnerKind;
  final bool _isBackgroundExecution;
  final Set<int> _recoveredServers = <int>{};
  Future<LibrarySyncState>? _inFlight;
  Future<void>? _playlistLoads;
  bool _loadsStopped = false;
  bool _executingLoad = false;

  /// Set by a pass the server did not answer: until then a resume, which is
  /// no sign that anything changed, asks for nothing.
  DateTime? _unansweredUntil;
  final Set<int> _unanswered = <int>{};

  /// Whether the newest pass runs under the one-time mobile-data consent.
  bool loadsMeteredAllowed = false;

  /// The playlist contents still loading behind the last catalog request.
  Future<void> get playlistLoads => _playlistLoads ?? Future<void>.value();

  bool get isLoadingPlaylists => _playlistLoads != null;
  Future<void>? _auxiliaryDrain;
  int _cancellationGeneration = 0;

  // In-memory repair-session state. The mobile-data grant deliberately never
  // reaches persistence: a process restart, sign-out, account change, or
  // explicit cancel always starts from "no consent".
  int? _repairSessionServerId;
  bool _repairSessionMeteredGrant = false;

  /// Opens a repair session with its mobile-data grant.
  ///
  /// The session owns the mobile-data grant for all retry and reconnect
  /// attempts until [endRepairSession] clears it, so a consented repair never
  /// loses its grant to an automatic resume that re-enters without the
  /// original flag.
  void beginRepairSession({required int serverId, bool allowMetered = false}) {
    _repairSessionServerId = serverId;
    _repairSessionMeteredGrant = allowMetered;
  }

  /// Clears the session and its grant. Safe to call for any server.
  void endRepairSession({int? serverId}) {
    if (serverId != null && _repairSessionServerId != serverId) {
      return;
    }
    _repairSessionServerId = null;
    _repairSessionMeteredGrant = false;
  }

  /// Applies the in-session mobile-data grant to [request] and reports whether
  /// the repair is admitted to start or join work at all.
  ///
  /// Consent is resolved here — before planning or durable work is joined — so
  /// an automatic controller startup cannot race the user's consent action.
  (LibrarySyncRequest, bool) _admitRepairConsent(
    LibrarySyncRequest request,
    int serverId,
    SyncNetworkPolicy policy,
  ) {
    final sessionGrant =
        _repairSessionServerId == serverId && _repairSessionMeteredGrant;
    var effective = request;
    if (sessionGrant && request.grant != SyncNetworkGrant.broadMeteredOnce) {
      effective = LibrarySyncRequest(
        origin: request.origin,
        intent: request.intent,
        target: request.target,
        grant: SyncNetworkGrant.broadMeteredOnce,
        confirmsHeldDeletion: request.confirmsHeldDeletion,
      );
    }
    final consented =
        effective.grant == SyncNetworkGrant.broadMeteredOnce ||
        !policy.isMetered;
    return (effective, consented);
  }

  static const Duration _defaultExecutionLeaseTtl = Duration(minutes: 10);
  static const Duration _defaultExecutionLeaseHeartbeatInterval = Duration(
    minutes: 1,
  );
  final Duration _executionLeaseTtl;
  final Duration _executionLeaseHeartbeatInterval;

  /// Waits between background retries of a lease release that hit a lock
  /// timeout, so the stuck lease does not outlive the next quick sync retry.
  static const List<Duration> _defaultLeaseReleaseRetryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
  ];
  final List<Duration> _leaseReleaseRetryDelays;

  String _newLeaseToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(24, (_) => random.nextInt(256));
    return hex.encode(bytes);
  }

  /// Marks the foreground app's lease tokens with its process.
  @visibleForTesting
  late SyncLeaseProcess leaseProcess = SyncLeaseProcess(_readDatabasePath);

  Future<String> _readDatabasePath() async {
    final row = await _database
        .customSelect(
          "SELECT file FROM pragma_database_list WHERE name = 'main'",
        )
        .getSingle();
    return row.read<String>('file');
  }

  /// Acquires the lease, also from an app process that was killed while it
  /// held it; a process that still runs keeps it.
  Future<bool> _acquireLease(
    int serverId,
    String ownerToken, {
    required bool preemptWorker,
  }) async {
    Future<bool> acquire({String? abandonedToken}) =>
        _database.librarySyncDao.acquireExecutionLease(
          serverId: serverId,
          ownerToken: ownerToken,
          ownerKind: _executionOwnerKind,
          now: _now(),
          ttl: _executionLeaseTtl,
          abandonedToken: abandonedToken,
          preemptWorker: preemptWorker,
        );
    if (await acquire()) return true;
    if (_executionOwnerKind != 'foreground') return false;
    final holder = await _database.librarySyncDao.getExecutionLease(serverId);
    return holder?.ownerKind == 'foreground' &&
        await leaseProcess.isGone(holder!.ownerToken) &&
        await acquire(abandonedToken: holder.ownerToken);
  }

  SyncNetworkPolicy get _syncPolicy {
    final reader = _readSyncNetworkPolicy;
    if (reader != null) {
      return reader();
    }
    final type = _legacyNetworkType ?? NetworkType.other;
    return resolveSyncNetworkPolicy(
      networkType: type,
      nativeMetered: type == NetworkType.cellular,
      backgroundSyncUnmeteredOnly: true,
    );
  }

  NetworkType get networkType => _syncPolicy.networkType;

  /// A lock timeout before the run started: a deferral like a lease conflict,
  /// but marked so the scheduler retries in a minute instead of waiting for a
  /// lease that may not exist.
  LibrarySyncState _busyDeferral({LibrarySyncPlanKind? planKind}) =>
      LibrarySyncState(
        status: LibrarySyncStatus.deferred,
        stage: LibrarySyncStage.completed,
        completedAt: _now(),
        planKind: planKind,
        planReason: 'leaseHeld',
        failureCategory: 'databaseBusy',
        nextRetryAt: _now().add(databaseBusyRetryDelay),
      );

  @override
  Future<LibrarySyncState> requestSync(
    LibrarySyncRequest request, {
    Iterable<String> priorityAlbumIds = const <String>[],
    LibrarySyncProgressCallback? onProgress,
  }) async {
    // Damaged database: the repair page owns it; no work, no failure record.
    if (databaseStandsDown(_database.damage, 'library sync')) {
      return databaseDamageDeferral;
    }
    final cancellationGeneration = _cancellationGeneration;
    final LibrarySyncState result;
    try {
      result = await _requestSync(
        request,
        priorityAlbumIds: priorityAlbumIds,
        onProgress: onProgress,
      );
    } on Object catch (error) {
      // Another engine's long transaction (a worker promotion) held the writer
      // lock past the busy wait on any write of this request: contention, not
      // a sync failure.
      if (databaseStandsDown(_database.damage, 'library sync', error)) {
        return databaseDamageDeferral;
      }
      if (!isDatabaseLockTimeout(error)) rethrow;
      return _busyDeferral();
    }
    // The server answered, so a hold is over, whatever the reachability status
    // said. Without one, a playlist that alone gets no answer keeps its
    // backoff. An automatic sync during playback may not ask, and only went on
    // with older work. Not awaited: a running pass is not this one's to await.
    if (_unansweredUntil != null &&
        (result.status == LibrarySyncStatus.succeeded ||
            result.status == LibrarySyncStatus.partial) &&
        _workAllowed(
          'background',
          _syncPolicy,
          request,
          planKind: LibrarySyncPlanKind.targetedHydration,
        )) {
      releaseUnanswered().ignore();
    }
    // The user's own playlist refresh (a pull or an edit) loads what it
    // queued, on mobile data only with the one-time consent.
    if (request.target.kind == LibrarySyncTargetKind.playlistHeaders &&
        !request.isAutomatic &&
        result.status == LibrarySyncStatus.succeeded) {
      final serverId = (await _serverConfigRepository.getActiveServer())?.id;
      if (serverId != null) {
        _startPlaylistLoads(
          serverId,
          cancellationGeneration,
          meteredAllowed: request.grant == SyncNetworkGrant.broadMeteredOnce,
        );
      }
    }
    if (request.target.kind != LibrarySyncTargetKind.catalog ||
        cancellationGeneration != _cancellationGeneration ||
        result.status == LibrarySyncStatus.cancelled ||
        result.planReason == 'leaseHeld' ||
        result.planReason == _erasedSinceCommit) {
      return result;
    }
    final serverId = (await _serverConfigRepository.getActiveServer())?.id;
    if (serverId == null || cancellationGeneration != _cancellationGeneration) {
      return result;
    }
    var running = _auxiliaryDrain;
    // An automatic pass may share a running refresh. An explicit one runs its
    // own afterwards: another's carries neither its grant nor its freshness.
    while (running != null && !request.isAutomatic) {
      await running;
      running = _auxiliaryDrain;
    }
    if (running != null) {
      await running;
    } else {
      final drain = _refreshAuxiliary(
        serverId,
        cancellationGeneration,
        sourceRequest: request,
      );
      _auxiliaryDrain = drain;
      try {
        await drain;
      } finally {
        _auxiliaryDrain = null;
      }
    }
    // Not awaited: a rebuild or a sync is done before the playlists are.
    _startPlaylistLoads(
      serverId,
      cancellationGeneration,
      meteredAllowed:
          request.grant == SyncNetworkGrant.broadMeteredOnce ||
          (request.intent == SyncRunIntent.repairLibrary &&
              _repairSessionServerId == serverId &&
              _repairSessionMeteredGrant),
    );
    final persisted = await _database.librarySyncDao.getOrCreateState(serverId);
    final completed = result.copyWith(
      pendingWorkCount: await _database.librarySyncDao.countPendingWork(
        serverId,
      ),
      lastAuxiliarySyncedAt: persisted.lastAuxiliarySyncedAt,
    );
    onProgress?.call(completed);
    return completed;
  }

  static const _erasedSinceCommit = 'nothingCommittedSinceErase';

  static const _auxiliaryTargets = <LibrarySyncTarget>[
    LibrarySyncTarget.starred(),
    LibrarySyncTarget.playlistHeaders(),
  ];

  Future<bool> _auxiliaryIsDue(int serverId, LibrarySyncTarget target) async {
    final work = await _database.librarySyncDao.getWork(
      serverId: serverId,
      kind: LibrarySyncPlanKind.targetedHydration.name,
      entityId: librarySyncTargetWorkKey(target),
    );
    if (work == null) return true;
    if (work.status == 'cancelled' || work.status == 'running') return false;
    if (work.notBefore?.isAfter(_now()) == true) return false;
    return work.status != 'completed' ||
        _now().difference(work.updatedAt) >= librarySyncAuxiliaryInterval;
  }

  Future<void> _refreshAuxiliary(
    int serverId,
    int cancellationGeneration, {
    required LibrarySyncRequest sourceRequest,
  }) async {
    final isExplicit =
        sourceRequest.intent != SyncRunIntent.automaticCatalogCheck;
    for (final target in _auxiliaryTargets) {
      if (cancellationGeneration != _cancellationGeneration ||
          (await _serverConfigRepository.getActiveServer())?.id != serverId) {
        return;
      }
      if (!isExplicit && !await _auxiliaryIsDue(serverId, target)) continue;
      if (cancellationGeneration != _cancellationGeneration) return;
      // Explicit catalog sync includes the user-facing companion domains.
      // Scheduled sync keeps their separate freshness interval, retry queue,
      // playback gate, and unmetered-only background policy.
      try {
        await _requestSync(
          LibrarySyncRequest(
            origin: sourceRequest.origin,
            intent: isExplicit
                ? SyncRunIntent.manualCatalogCheck
                : SyncRunIntent.automaticCatalogCheck,
            target: target,
            grant: isExplicit ? sourceRequest.grant : SyncNetworkGrant.none,
          ),
        );
      } on Object {
        // _executePlanned records the failed attempt and work backoff.
      }
    }
  }

  /// Called when the loads stop because the Android worker holds the lease.
  void Function()? onWorkerHoldsLease;

  /// Called with the loads a replaced engine can no longer start.
  void Function(int serverId, {required bool meteredAllowed})? onLoadsAfterStop;

  /// Ends this engine's playlist loads for good, leaving them queued: another
  /// engine has replaced it. Its other work runs on.
  void stopPlaylistLoads() {
    _loadsStopped = true;
    if (_executingLoad) _executor.cancelSync();
  }

  /// Loads what an earlier run left queued, with no catalog request (#1596).
  /// A running worker keeps its lease, and none is taken when nothing may load.
  Future<void> resumePlaylistLoads({bool meteredAllowed = false}) async {
    final cancellationGeneration = _cancellationGeneration;
    if (_isBackgroundExecution ||
        _damaged() ||
        _isUnanswered ||
        !_mayLoadPlaylists(meteredAllowed: meteredAllowed)) {
      return;
    }
    final serverId = (await _serverConfigRepository.getActiveServer())?.id;
    if (serverId == null ||
        !await _database.librarySyncDao.hasWaitingPlaylistLoad(
          serverId,
          now: _now(),
        )) {
      return;
    }
    // A killed load is still marked as running, so nothing would pick it up.
    if (!_recoveredServers.contains(serverId)) {
      final recovered = await _withLease<bool>(
        serverId: serverId,
        preemptWorker: false,
        unavailable: ({required busy}) async => false,
        action: () async {
          await _database.librarySyncDao.resetInterruptedWork(serverId);
          return true;
        },
      );
      if (!recovered) return await _reportWorkerHold(serverId);
    }
    _startPlaylistLoads(
      serverId,
      cancellationGeneration,
      meteredAllowed: meteredAllowed,
      resumed: true,
    );
  }

  /// A damaged database: the repair page owns it, so no load starts and no
  /// row records a failure.
  bool _damaged([Object? error]) =>
      databaseStandsDown(_database.damage, 'library sync', error);

  bool get _isUnanswered => _unansweredUntil?.isAfter(_now()) ?? false;

  /// The server is reachable again: what failed only for want of an answer
  /// loads now, not after its backoff. False when nothing waited for that.
  Future<bool> releaseUnanswered() async {
    // Read before the wait: a cancel made during it stays a cancel.
    final cancellationGeneration = _cancellationGeneration;
    await playlistLoads;
    if (_damaged() ||
        cancellationGeneration != _cancellationGeneration ||
        (_unansweredUntil == null && _unanswered.isEmpty)) {
      return false;
    }
    _unansweredUntil = null;
    await _database.librarySyncDao.requeueFailed(_unanswered, now: _now());
    _unanswered.clear();
    return true;
  }

  bool _mayLoadPlaylists({required bool meteredAllowed}) => _workAllowed(
    'background',
    _syncPolicy,
    LibrarySyncRequest(
      origin: const LibrarySyncRequest.automatic().origin,
      intent: SyncRunIntent.automaticCatalogCheck,
      grant: meteredAllowed
          ? SyncNetworkGrant.broadMeteredOnce
          : SyncNetworkGrant.none,
    ),
    planKind: LibrarySyncPlanKind.targetedHydration,
  );

  Future<void> _reportWorkerHold(int serverId) async {
    final lease = await _database.librarySyncDao.getExecutionLease(serverId);
    if (lease?.ownerKind == 'androidWorker' &&
        lease!.expiresAt.isAfter(_now())) {
      onWorkerHoldsLease?.call();
    }
  }

  /// Loads the playlist contents the header refresh queued (#1596), behind
  /// any load still running. The Android worker leaves them to the app: its
  /// run is short and still has scrobbles to deliver.
  void _startPlaylistLoads(
    int serverId,
    int cancellationGeneration, {
    required bool meteredAllowed,
    bool resumed = false,
  }) {
    if (_isBackgroundExecution) return;
    if (_loadsStopped) {
      if (cancellationGeneration == _cancellationGeneration) {
        onLoadsAfterStop?.call(serverId, meteredAllowed: meteredAllowed);
      }
      return;
    }
    loadsMeteredAllowed = meteredAllowed;
    late final Future<void> loads;
    loads = playlistLoads
        .then((_) async {
          // Asked again here: the pass before may have just ended on it.
          if (resumed && _isUnanswered) return;
          await _loadQueuedPlaylists(
            serverId,
            cancellationGeneration,
            meteredAllowed: meteredAllowed,
          );
        })
        .catchError((Object error) {
          if (_damaged(error)) return;
          AppLogger.warning(
            'Could not load the queued playlists: ${error.runtimeType}.',
          );
        })
        .whenComplete(() {
          if (identical(_playlistLoads, loads)) _playlistLoads = null;
        });
    _playlistLoads = loads;
  }

  /// One playlist at a time, each under its own execution lease, so another
  /// sync can run between two. What stops it stays queued for the next pass.
  Future<void> _loadQueuedPlaylists(
    int serverId,
    int cancellationGeneration, {
    required bool meteredAllowed,
  }) async {
    final tried = <int>{};
    final unreachable = <LibrarySyncWorkTableData>[];
    // Three in a row without an answer: the server, not the playlists.
    while (unreachable.length < 3) {
      if (_damaged()) return;
      if ((await _serverConfigRepository.getActiveServer())?.id != serverId) {
        return;
      }
      // Read again each time: rows are loaded, removed and added meanwhile.
      final queued = [
        for (final work in await _database.librarySyncDao.getRunnableWork(
          serverId: serverId,
          now: _now(),
          limit: 10000,
        ))
          if (!tried.contains(work.id) &&
              !(_syncPolicy.isMetered && _isOverBudget(work)) &&
              _requestFromWork(
                    work,
                    fallback: const LibrarySyncRequest.automatic(),
                  ).target.kind ==
                  LibrarySyncTargetKind.playlist)
            work,
      ];
      if (queued.isEmpty) return;
      // Those that never failed go first, so a broken one blocks none.
      final work = queued.firstWhere(
        (work) => work.attemptCount == 0,
        orElse: () => queued.first,
      );
      tried.add(work.id);
      // Checked last, with nothing awaited before the request takes its own
      // cancellation generation.
      if (_loadsStopped ||
          cancellationGeneration != _cancellationGeneration ||
          !_mayLoadPlaylists(meteredAllowed: meteredAllowed)) {
        return;
      }
      // A sync asks whatever the last pass met; the hold ends only here, where
      // something is really asked.
      _unansweredUntil = null;
      try {
        final result = await _requestSync(
          LibrarySyncRequest(
            // Not the origin of the request before: a user's would release
            // the cooldown of a broken playlist.
            origin: const LibrarySyncRequest.automatic().origin,
            intent: SyncRunIntent.automaticCatalogCheck,
            target: _requestFromWork(
              work,
              fallback: const LibrarySyncRequest.automatic(),
            ).target,
            grant: meteredAllowed
                ? SyncNetworkGrant.broadMeteredOnce
                : SyncNetworkGrant.none,
          ),
        );
        if (result.failureCategory == 'transport') {
          _unanswered.add(work.id);
        } else {
          _unanswered.remove(work.id);
        }
        if (result.planReason == 'leaseHeld') {
          return await _reportWorkerHold(serverId);
        }
        // A budget stop is this playlist's own; any other deferral (playback,
        // hidden, offline, metered) holds for the rest too.
        if (result.status == LibrarySyncStatus.cancelled ||
            (result.status == LibrarySyncStatus.deferred &&
                !(result.failureCategory?.endsWith('Budget') ?? false))) {
          return;
        }
        if (result.failureCategory == 'transport') {
          unreachable.add(work);
        } else {
          unreachable.clear();
        }
      } on Object catch (error) {
        if (_damaged(error)) return;
        // _executePlanned records the failed attempt and work backoff.
        unreachable.add(work);
      }
    }
    // The first of their backoffs to end is when to ask again.
    final retries = <DateTime>[];
    for (final work in unreachable) {
      final failed = await _database.librarySyncDao.getWork(
        serverId: serverId,
        kind: work.kind,
        entityId: work.entityId,
      );
      if (failed?.notBefore case final retry?) retries.add(retry);
    }
    retries.sort();
    _unansweredUntil = retries.firstOrNull;
  }

  Future<LibrarySyncState> _requestSync(
    LibrarySyncRequest requestInput, {
    Iterable<String> priorityAlbumIds = const <String>[],
    LibrarySyncProgressCallback? onProgress,
  }) async {
    final cancellationGeneration = _cancellationGeneration;
    final config = await _serverConfigRepository.getActiveServer();
    final serverId = config?.id;
    if (config == null || serverId == null) {
      final failed = LibrarySyncState(
        status: LibrarySyncStatus.failed,
        stage: LibrarySyncStage.completed,
        startedAt: _now(),
        completedAt: _now(),
        errorMessage: 'No authenticated server session.',
      );
      onProgress?.call(failed);
      return failed;
    }

    var capabilitiesJson = config.capabilitiesJson;

    // Resolve the repair-session consent before any planning, durable run, or
    // queued work is joined, so a consented request can never be satisfied by
    // a weaker deferred one and an automatic start cannot race the consent
    // dialog. A session bound to another server is stale by definition.
    if (_repairSessionServerId != null && _repairSessionServerId != serverId) {
      endRepairSession();
    }
    final policy = _syncPolicy;
    var request = requestInput;
    if (requestInput.intent == SyncRunIntent.repairLibrary) {
      final (admittedRequest, consented) = _admitRepairConsent(
        requestInput,
        serverId,
        policy,
      );
      request = admittedRequest;
      if (!consented) {
        return LibrarySyncState(
          status: LibrarySyncStatus.deferred,
          stage: LibrarySyncStage.completed,
          completedAt: _now(),
          planKind: LibrarySyncPlanKind.fullRepair,
          planReason: 'waitingForMobileConsent',
          failureCategory: 'consent',
        );
      }
    }

    var persisted = await _database.librarySyncDao.getOrCreateState(serverId);
    final providerFingerprint = '${config.url}|${config.apiVersion}';
    if (!_recoveredServers.contains(serverId) ||
        persisted.providerFingerprint != providerFingerprint) {
      var recoveryBusy = false;
      try {
        final recovered = await _withLease(
          serverId: serverId,
          preemptWorker: !_isPlaylistLoad(request),
          unavailable: ({required busy}) async {
            recoveryBusy = busy;
            return false;
          },
          action: () async {
            if (!_recoveredServers.contains(serverId)) {
              await _database.librarySyncDao.resetInterruptedWork(serverId);
              await _database.librarySyncDao.recoverInterruptedSyncRuns(
                serverId,
              );
              final recovered = await _database.librarySyncDao.getOrCreateState(
                serverId,
              );
              if (recovered.currentGeneration > 0) {
                await _database.librarySyncCandidateDao.clearThroughGeneration(
                  serverId: serverId,
                  generation: recovered.currentGeneration,
                );
              }
            }
            // Re-read under ownership: another admitted engine may have already
            // initialized or replaced the backend fingerprint before this lease.
            persisted = await _database.librarySyncDao.getOrCreateState(
              serverId,
            );
            if (persisted.providerFingerprint != providerFingerprint) {
              final backendChanged = persisted.providerFingerprint != null;
              if (backendChanged) {
                await _database.librarySyncCandidateDao.clearAll();
                await _database.librarySyncDao.clearWorkForServer(serverId);
                final backend = await (_database.select(
                  _database.serverConfigTable,
                )..where((row) => row.id.equals(serverId))).getSingleOrNull();
                String? capabilities;
                try {
                  final root = jsonDecode(backend?.capabilities ?? '');
                  if (root is Map<String, dynamic>) {
                    root.remove('navis');
                    capabilities = root.isEmpty ? null : jsonEncode(root);
                  }
                } on FormatException {
                  // Invalid legacy JSON has no capability evidence to retain.
                }
                await _database.serverDao.updateRetainedServer(
                  serverId,
                  ServerConfigTableCompanion(capabilities: Value(capabilities)),
                );
                capabilitiesJson = capabilities;
              }
              await _database.librarySyncDao.writeState(
                LibrarySyncStateTableCompanion(
                  serverId: Value(serverId),
                  providerFingerprint: Value(providerFingerprint),
                  // Never written back as read: a library reset may have
                  // dropped the candidate since (#1503).
                  candidateGeneration: backendChanged
                      ? const Value(null)
                      : const Value.absent(),
                  candidateStatus: backendChanged
                      ? const Value(null)
                      : const Value.absent(),
                  candidateStartedAt: backendChanged
                      ? const Value(null)
                      : const Value.absent(),
                ),
              );
            }
            return true;
          },
        );
        if (!recovered) {
          if (recoveryBusy) return _busyDeferral();
          return LibrarySyncState(
            status: LibrarySyncStatus.deferred,
            stage: LibrarySyncStage.completed,
            completedAt: _now(),
            planReason: 'leaseHeld',
          );
        }
        _recoveredServers.add(serverId);
      } on SyncLeaseLostException {
        return LibrarySyncState(
          status: LibrarySyncStatus.deferred,
          stage: LibrarySyncStage.completed,
          completedAt: _now(),
          planReason: 'leaseHeld',
        );
      }
      persisted = await _database.librarySyncDao.getOrCreateState(serverId);
    }
    final canProbeCircuitEarly = request.canProbeCircuitEarly;
    final circuitOpen =
        persisted.failureStreak >= 3 &&
        persisted.nextEligibleAt?.isAfter(_now()) == true;
    if (circuitOpen &&
        !canProbeCircuitEarly &&
        request.target.kind == LibrarySyncTargetKind.catalog) {
      final deferredPlan = LibrarySyncPlan(
        kind: LibrarySyncPlanKind.probe,
        reason: 'endpointCircuitOpen',
        shouldExecute: false,
        deferred: true,
      );
      final executionPlan = _executionPlanFor(
        request: request,
        plan: deferredPlan,
        policy: _syncPolicy,
        capabilitiesJson: capabilitiesJson,
      );
      final durableRun = await _database.librarySyncDao.enqueueSyncRun(
        serverId: serverId,
        plan: executionPlan,
        now: _now(),
      );
      final state = LibrarySyncState(
        status: LibrarySyncStatus.deferred,
        stage: LibrarySyncStage.completed,
        completedAt: _now(),
        lastSyncedAt: config.lastSynced,
        freshness: LibrarySyncFreshness.verificationPending,
        planKind: LibrarySyncPlanKind.probe,
        planReason: 'endpointCircuitOpen',
        pendingWorkCount: await _database.librarySyncDao.countPendingWork(
          serverId,
        ),
        failureCategory: 'transport',
        nextRetryAt: persisted.nextEligibleAt,
      );
      return await _finish(
        requestId: durableRun.id,
        outcome: const SyncRunOutcome(
          kind: SyncRunOutcomeKind.deferred,
          reason: SyncSafeReason.cooldown,
        ),
        now: _now(),
        state: state,
        onProgress: onProgress,
      );
    }
    final localPendingHydration = await _database.libraryDao
        .countPendingHydrationAlbums(serverId: serverId);
    final pendingWork = await _database.librarySyncDao.countPendingWork(
      serverId,
    );
    final timestamp = _now();
    final lastChecked = persisted.lastCheckedAt ?? config.lastSynced;
    final isDue =
        lastChecked == null || timestamp.difference(lastChecked) >= staleAfter;
    final isAuxiliary = _auxiliaryTargets.any(
      (target) => target.kind == request.target.kind,
    );
    final auxiliaryDue =
        isAuxiliary && await _auxiliaryIsDue(serverId, request.target);
    final indexesMode = _indexesModeFromCapabilities(capabilitiesJson);
    final auditInterval = indexesMode == SyncCapabilityMode.unsupported
        ? const Duration(days: 1)
        : const Duration(days: 7);
    final auditDue =
        persisted.lastAuditAt == null ||
        timestamp.difference(persisted.lastAuditAt!) >= auditInterval;
    final hasBaseline =
        persisted.currentGeneration > 0 || config.lastSynced != null;
    await _enqueueScanSnapshotIfDue(
      serverId: serverId,
      request: request,
      policy: policy,
      persisted: persisted,
      hasBaseline: hasBaseline,
      isDue: isDue,
      now: timestamp,
    );
    final runnableBeforePlanning = await _database.librarySyncDao
        .getRunnableWork(serverId: serverId, now: timestamp, limit: 8);
    final resumedWork =
        request.target.kind == LibrarySyncTargetKind.catalog &&
            request.intent != SyncRunIntent.repairLibrary
        ? _firstAllowedWork(
            runnableBeforePlanning,
            policy,
            request,
            // A manual catalog refresh is an explicit discovery request. It
            // must not be consumed by a queued page/detail hydration merely
            // because that interaction work has a higher durable priority.
            // An automatic probe cannot replace manual discovery either;
            // it stays queued for a later automatic pass.
            catalogWorkOnly:
                request.intent == SyncRunIntent.manualCatalogCheck ||
                (request.intent == SyncRunIntent.automaticCatalogCheck &&
                    isDue),
            // A held large deletion waits for the user's explicit
            // confirmation; a snapshot run must not touch it. The queued row
            // stays for after the hold is confirmed or discarded.
            deletionHeld:
                persisted.candidateStatus == 'awaitingDeletionConfirmation',
          )
        : null;
    final resumedRequest = resumedWork == null
        ? request
        : _requestFromWork(resumedWork, fallback: request);
    final resumedPlan = resumedWork == null
        ? null
        : _planFromWork(resumedWork, policy, resumedRequest);
    final plan =
        resumedPlan ??
        _planner.plan(
          LibrarySyncPlannerContext(
            request: request,
            networkPolicy: policy,
            hasAuthoritativeBaseline: hasBaseline,
            isCatalogCheckDue: isDue,
            pendingHydrationCount: localPendingHydration,
            pendingWorkCount: pendingWork,
            indexesMode: indexesMode,
            auxiliaryDue: auxiliaryDue,
            auditDue: auditDue,
            isForeground: _readIsForeground(),
            hasActivePlayback: _readHasActivePlayback(),
            isBackgroundExecutor: _isBackgroundExecution,
          ),
        );

    final targetWorkKey = librarySyncTargetWorkKey(resumedRequest.target);
    final workClass =
        resumedWork?.workClass ?? _workClassFor(resumedRequest, plan);
    final executionPlan = _executionPlanFor(
      request: resumedRequest,
      plan: plan,
      policy: policy,
      capabilitiesJson: capabilitiesJson,
      scanTriggered: _isScanSnapshotWork(resumedWork),
    );
    final durableRun = await _database.librarySyncDao.enqueueSyncRun(
      serverId: serverId,
      plan: executionPlan,
      now: timestamp,
    );
    if (resumedWork == null && (plan.shouldExecute || plan.deferred)) {
      final previousWork = await _database.librarySyncDao.getWork(
        serverId: serverId,
        kind: plan.kind.name,
        entityId: targetWorkKey,
      );
      // Cancellation suppresses immediate automatic replay. A later due
      // observation can start a new operation; explicit manual intent can
      // always resume immediately.
      final cancelledObservationIsFresh =
          previousWork?.status == 'cancelled' &&
          timestamp.difference(previousWork!.updatedAt) < staleAfter;
      if (request.intent == SyncRunIntent.automaticCatalogCheck &&
          cancelledObservationIsFresh) {
        return await _finish(
          requestId: durableRun.id,
          outcome: const SyncRunOutcome(
            kind: SyncRunOutcomeKind.cancelled,
            reason: SyncSafeReason.cancellation,
          ),
          now: timestamp,

          state: LibrarySyncState(
            status: LibrarySyncStatus.cancelled,
            stage: LibrarySyncStage.completed,
            completedAt: timestamp,
            planKind: plan.kind,
            planReason: 'cancelledObservation',
          ),
        );
      }
      await _database.librarySyncDao.enqueueWork(
        serverId: serverId,
        kind: plan.kind.name,
        entityId: targetWorkKey,
        priority: request.priority,
        workClass: workClass,
        checkpointJson: _workCheckpoint(request, previousWork),
        releaseCooldown: canProbeCircuitEarly,
        reactivateTerminal:
            request.intent != SyncRunIntent.automaticCatalogCheck ||
            ((previousWork?.status == 'completed' ||
                    previousWork?.status == 'cancelled') &&
                ((isAuxiliary && auxiliaryDue) ||
                    (resumedRequest.target.kind ==
                            LibrarySyncTargetKind.catalog &&
                        (isDue || auditDue || localPendingHydration > 0)))),
        now: timestamp,
      );
    }
    await _writePlanState(serverId: serverId, persisted: persisted, plan: plan);

    if (!plan.shouldExecute) {
      final state = LibrarySyncState(
        status: plan.deferred
            ? LibrarySyncStatus.deferred
            : LibrarySyncStatus.skipped,
        stage: LibrarySyncStage.completed,
        mode: _legacyMode(plan.kind),
        completedAt: timestamp,
        lastSyncedAt: config.lastSynced,
        lastCheckedAt: persisted.lastCheckedAt,
        lastCatalogUpdatedAt: persisted.lastCatalogSyncedAt,
        lastAuxiliarySyncedAt: persisted.lastAuxiliarySyncedAt,
        freshness: _freshnessForDeferred(plan),
        planKind: plan.kind,
        planReason: plan.reason,
        pendingHydrationCount: localPendingHydration,
        pendingWorkCount: await _database.librarySyncDao.countPendingWork(
          serverId,
        ),
        updatesAvailable:
            plan.deferred &&
            (plan.kind == LibrarySyncPlanKind.catalogSnapshot ||
                plan.kind == LibrarySyncPlanKind.fullRepair ||
                plan.kind == LibrarySyncPlanKind.deltaReconcile ||
                plan.kind == LibrarySyncPlanKind.compatibilityAudit),
      );
      return await _finish(
        requestId: durableRun.id,
        outcome: SyncRunOutcome(
          kind: plan.deferred
              ? SyncRunOutcomeKind.deferred
              : SyncRunOutcomeKind.skipped,
          reason: _safeReasonForPlan(plan, policy),
        ),
        now: timestamp,
        state: state,
        onProgress: onProgress,
      );
    }

    if (!_workAllowed(
      workClass,
      policy,
      resumedRequest,
      planKind: plan.kind,
      scanTriggered: executionPlan.scanTriggered,
    )) {
      final state = LibrarySyncState(
        status: LibrarySyncStatus.deferred,
        stage: LibrarySyncStage.completed,
        mode: _legacyMode(plan.kind),
        completedAt: timestamp,
        lastSyncedAt: config.lastSynced,
        freshness: _freshnessForDeferred(plan),
        planKind: plan.kind,
        planReason: 'networkPolicyDeferred',
        pendingHydrationCount: localPendingHydration,
        pendingWorkCount: await _database.librarySyncDao.countPendingWork(
          serverId,
        ),
        updatesAvailable: true,
      );
      return await _finish(
        requestId: durableRun.id,
        outcome: const SyncRunOutcome(
          kind: SyncRunOutcomeKind.deferred,
          reason: SyncSafeReason.meteredPolicy,
        ),
        now: timestamp,
        state: state,
        onProgress: onProgress,
      );
    }

    Future<LibrarySyncState> cancelledBeforeExecution() async {
      if (!_isMeteredPlaylistRefresh(resumedRequest, policy) &&
          !_isPlaylistLoad(resumedRequest)) {
        await _database.librarySyncDao.cancelQueuedWork(
          serverId: serverId,
          kind: plan.kind.name,
          entityId: targetWorkKey,
          now: _now(),
        );
      }
      return await _finish(
        requestId: durableRun.id,
        outcome: const SyncRunOutcome(
          kind: SyncRunOutcomeKind.cancelled,
          reason: SyncSafeReason.cancellation,
        ),
        now: _now(),
        state: LibrarySyncState(
          status: LibrarySyncStatus.cancelled,
          stage: LibrarySyncStage.completed,
          completedAt: _now(),
          planKind: plan.kind,
          planReason: 'cancelledBeforeExecution',
        ),
      );
    }

    if (cancellationGeneration != _cancellationGeneration ||
        (_loadsStopped && _isPlaylistLoad(resumedRequest))) {
      return await cancelledBeforeExecution();
    }
    final running = _inFlight;
    if (running != null) {
      int? resumedRequestId;
      try {
        await running;
        if (cancellationGeneration != _cancellationGeneration) {
          return await cancelledBeforeExecution();
        }
        final resumed = await _requestSync(
          request,
          priorityAlbumIds: priorityAlbumIds,
          onProgress: onProgress,
        );
        resumedRequestId = resumed.runRequestId;
        return resumed;
      } finally {
        if (resumedRequestId != durableRun.id) {
          await _database.librarySyncDao.completeSyncRun(
            requestId: durableRun.id,
            outcome: const SyncRunOutcome(
              kind: SyncRunOutcomeKind.skipped,
              reason: SyncSafeReason.none,
            ),
            now: _now(),
          );
        }
      }
    }
    final future = _executePlanned(
      serverId: serverId,
      request: resumedRequest,
      plan: plan,
      executionPlan: executionPlan,
      durableRunId: durableRun.id,
      targetWorkKey: targetWorkKey,
      workClass: workClass,
      priorityAlbumIds: priorityAlbumIds,
      onProgress: onProgress,
    );
    _inFlight = future;
    _executingLoad = _isPlaylistLoad(resumedRequest);
    return await future.whenComplete(() {
      _inFlight = null;
      _executingLoad = false;
    });
  }

  Future<LibrarySyncState> _executePlanned({
    required int serverId,
    required LibrarySyncRequest request,
    required LibrarySyncPlan plan,
    required SyncExecutionPlan executionPlan,
    required int durableRunId,
    required String targetWorkKey,
    required String workClass,
    required Iterable<String> priorityAlbumIds,
    LibrarySyncProgressCallback? onProgress,
  }) async {
    int? activeAttemptId;
    // True while a claimed work row may still be `running` (after markRunning,
    // before its post-run transition): an escape in between orphans the row.
    var workLeftRunning = false;
    final startedAt = _now();
    final livePolicy = _syncPolicy;
    if (!_workAllowed(
      workClass,
      livePolicy,
      request,
      planKind: plan.kind,
      scanTriggered: executionPlan.scanTriggered,
    )) {
      return await _finish(
        requestId: durableRunId,
        outcome: const SyncRunOutcome(
          kind: SyncRunOutcomeKind.deferred,
          reason: SyncSafeReason.meteredPolicy,
        ),
        now: startedAt,

        state: LibrarySyncState(
          runRequestId: durableRunId,
          runAttemptId: activeAttemptId,
          status: LibrarySyncStatus.deferred,
          stage: LibrarySyncStage.completed,
          completedAt: startedAt,
          planKind: plan.kind,
          planReason: 'networkPolicyDeferred',
          updatesAvailable: true,
        ),
      );
    }

    Future<LibrarySyncState> leaseHeld({bool busy = false}) async {
      return await _finish(
        requestId: durableRunId,
        outcome: const SyncRunOutcome(
          kind: SyncRunOutcomeKind.deferred,
          reason: SyncSafeReason.leaseHeld,
        ),
        now: _now(),

        state: LibrarySyncState(
          status: LibrarySyncStatus.deferred,
          stage: LibrarySyncStage.completed,
          completedAt: _now(),
          planKind: plan.kind,
          planReason: 'leaseHeld',
          failureCategory: busy ? 'databaseBusy' : null,
          nextRetryAt: busy ? _now().add(databaseBusyRetryDelay) : null,
          pendingWorkCount: await _database.librarySyncDao.countPendingWork(
            serverId,
          ),
        ),
      );
    }

    // Outside `_withLease` on purpose: the close must run after the lease is
    // released and outside the write-fence zone, and must not see (or mask)
    // the lease-lost path below, which closes the run as deferred itself.
    try {
      try {
        return await _withLease(
          serverId: serverId,
          heartbeat: true,
          preemptWorker: !_isPlaylistLoad(request),
          unavailable: leaseHeld,
          action: () async {
            // The worker's early check is older than its lease: an erase may
            // have come in between, and only its rebuild makes rows live again.
            if (_isBackgroundExecution &&
                await _database.cacheSystemStateDao.nothingCommittedSinceErase(
                  (await _database.librarySyncDao.getOrCreateState(serverId))
                      .currentGeneration,
                )) {
              return await _finish(
                requestId: durableRunId,
                outcome: const SyncRunOutcome(
                  kind: SyncRunOutcomeKind.skipped,
                  reason: SyncSafeReason.none,
                ),
                now: _now(),
                // Idle: the worker reports that there was no work.
                state: const LibrarySyncState(
                  status: LibrarySyncStatus.idle,
                  stage: LibrarySyncStage.idle,
                  planReason: _erasedSinceCommit,
                ),
              );
            }
            final durableAttempt = await _database.librarySyncDao
                .beginSyncRunAttempt(
                  requestId: durableRunId,
                  androidWorker: _isBackgroundExecution,
                  now: startedAt,
                );
            if (durableAttempt == null) {
              // The request is terminal, so do not run it again; the deferral
              // below is a no-op for it. A sharing engine that completed it,
              // or failed it for a real reason, gets a plain deferral. A
              // request an escaped attempt closed as a lock timeout (this
              // caller joined it before that close landed) gets the quick
              // busy retry instead of losing its run.
              final history = await _database.librarySyncDao
                  .getRecentSyncRunHistory(serverId);
              final closedAsFailed = history.any(
                (run) =>
                    run.requestId == durableRunId &&
                    run.outcome == SyncRunOutcomeKind.failed &&
                    run.reason == SyncSafeReason.databaseBusy,
              );
              return await leaseHeld(busy: closedAsFailed);
            }
            activeAttemptId = durableAttempt.id;
            final matchingWork = await _database.librarySyncDao.getWork(
              serverId: serverId,
              kind: plan.kind.name,
              entityId: targetWorkKey,
            );
            final activeWork =
                matchingWork != null &&
                    (matchingWork.status == 'queued' ||
                        matchingWork.status == 'failed') &&
                    matchingWork.notBefore?.isAfter(startedAt) != true
                ? matchingWork
                : null;
            if (activeWork != null) {
              await _database.librarySyncDao.markRunning(
                activeWork.id,
                now: startedAt,
              );
              workLeftRunning = true;
            }

            final keepsQueued = _isMeteredPlaylistRefresh(request, livePolicy);

            final scope = SyncRequestScope(
              allowedEndpoints: {
                for (final endpoint in executionPlan.budget.allowedEndpoints)
                  ...endpoint.requestNames,
              },
              maxRequests: executionPlan.budget.maxRequests,
              maxNewestPages: executionPlan.budget.maxNewestPages,
              maxAlbumHydrations: executionPlan.budget.maxAlbumHydrations,
              maxResponseBytes: executionPlan.budget.maxResponseBytes,
              maxTotalBytes: executionPlan.budget.maxTotalBytes,
              maxConcurrency: executionPlan.budget.maxConcurrency,
              maxDuration: executionPlan.budget.maxDuration,
              now: _now,
              canRequest: () =>
                  !(_loadsStopped && _isPlaylistLoad(request)) &&
                  _workAllowed(
                    workClass,
                    _syncPolicy,
                    request,
                    planKind: plan.kind,
                    scanTriggered: executionPlan.scanTriggered,
                  ),
              onStop: _executor.cancelSync,
            );
            final recorder = SyncAttemptRecorder(
              requestId: durableRunId,
              attemptId: durableAttempt.id,
              scope: scope,
              now: _now,
              write: (telemetry) => _database.librarySyncDao
                  .writeAttemptTelemetry(durableAttempt.id, telemetry),
            );
            try {
              LibrarySyncState result;
              var explicitBudgetPartial = false;
              try {
                result = await scope.run(
                  () => _executeDelegate(
                    executionPlan: executionPlan,
                    priorityAlbumIds: priorityAlbumIds,
                    onProgress: (progress) {
                      final correlated = progress.copyWith(
                        planKind: plan.kind,
                        planReason: plan.reason,
                        runRequestId: durableRunId,
                        runAttemptId: durableAttempt.id,
                      );
                      recorder.observe(correlated);
                      onProgress?.call(correlated);
                    },
                  ),
                );
                final stoppedReason = scope.stopped?.reason;
                // A user-initiated check can make useful, committed progress
                // before reaching its deliberately bounded discovery budget. Keep
                // the remaining work queued, but report that truth as a partial
                // completion instead of a policy deferral. The latter is reserved
                // for work that did not receive permission to run (offline,
                // backgrounded, metered, and so on), and was making an explicit
                // refresh look like it did nothing.
                explicitBudgetPartial =
                    request.intent == SyncRunIntent.manualCatalogCheck &&
                    _isResumableBudgetStop(stoppedReason);
                if (stoppedReason != null) {
                  result = result.copyWith(
                    status: explicitBudgetPartial
                        ? LibrarySyncStatus.partial
                        : LibrarySyncStatus.deferred,
                    failureCategory: stoppedReason,
                  );
                }
              } on Object catch (error) {
                if (activeWork != null &&
                    !(await _workIsCompleted(activeWork))) {
                  if (keepsQueued) {
                    await _database.librarySyncDao.requeue(
                      activeWork.id,
                      now: _now(),
                    );
                  } else {
                    await _markWorkFailure(
                      activeWork,
                      error.runtimeType.toString(),
                      busy: isDatabaseLockTimeout(error),
                    );
                  }
                }
                workLeftRunning = false;
                await recorder.fail();
                await _database.librarySyncDao.completeSyncRun(
                  requestId: durableRunId,
                  attemptId: durableAttempt.id,
                  outcome: SyncRunOutcome(
                    kind: SyncRunOutcomeKind.failed,
                    reason: isDatabaseLockTimeout(error)
                        ? SyncSafeReason.databaseBusy
                        : SyncSafeReason.unknownFailure,
                    requestCount: scope.transportObserved
                        ? scope.requestCount
                        : scope.logicalRequests.values.fold<int>(
                            0,
                            (sum, value) => sum + value,
                          ),
                    byteCount: scope.byteCount,
                  ),
                  now: _now(),
                );
                rethrow;
              }

              if (plan.kind == LibrarySyncPlanKind.probe &&
                  result.status == LibrarySyncStatus.succeeded) {
                await _enqueueProbeFollowUp(
                  serverId: serverId,
                  result: result,
                  now: startedAt,
                );
              }

              final runRequests = scope.transportObserved
                  ? scope.requestCount
                  : driftExecutor != null
                  ? scope.logicalRequests.values.fold<int>(
                      0,
                      (sum, count) => sum + count,
                    )
                  : result.apiRequests;
              final runBytes = scope.byteCount;
              final cancelled = result.status == LibrarySyncStatus.cancelled;
              final deferred = result.status == LibrarySyncStatus.deferred;
              // A scan-triggered promotion that waits for a quiet server did not
              // check anything: it neither succeeds nor starts the 24 h clock.
              final scanDeferred =
                  deferred && result.failureCategory == _scanChangedCategory;
              final hasPending =
                  result.hasBlockingPendingAlbums ||
                  result.remainingVerificationCount > 0;
              final status = cancelled
                  ? LibrarySyncStatus.cancelled
                  : deferred
                  ? LibrarySyncStatus.deferred
                  : result.status == LibrarySyncStatus.succeeded && hasPending
                  ? LibrarySyncStatus.partial
                  : result.status;
              final failed = status == LibrarySyncStatus.failed;

              if (activeWork != null && !(await _workIsCompleted(activeWork))) {
                if (keepsQueued && status != LibrarySyncStatus.succeeded) {
                  await _database.librarySyncDao.requeue(
                    activeWork.id,
                    now: _now(),
                  );
                  // A user's open reports the stop as partial.
                } else if ((deferred || explicitBudgetPartial) &&
                    request.target.kind == LibrarySyncTargetKind.playlist &&
                    (result.failureCategory?.endsWith('Budget') ?? false)) {
                  await _holdOverBudget(
                    activeWork,
                    metered: livePolicy.isMetered,
                  );
                } else if (cancelled && !_isPlaylistLoad(request)) {
                  await _database.librarySyncDao.markCancelled(activeWork.id);
                } else if (cancelled || deferred || explicitBudgetPartial) {
                  // Preserve checkpoints; return the row to the queue for later.
                  await _database.librarySyncDao.requeue(
                    activeWork.id,
                    now: _now(),
                    notBefore: scanDeferred
                        ? await _scanDeferralRetryAt(
                            serverId,
                            repair:
                                activeWork.kind ==
                                LibrarySyncPlanKind.fullRepair.name,
                          )
                        : null,
                  );
                } else if (failed && result.failureCategory == 'staleClient') {
                  await _database.librarySyncDao.requeue(
                    activeWork.id,
                    now: _now(),
                    notBefore: result.nextRetryAt,
                  );
                } else if (failed) {
                  await _markWorkFailure(
                    activeWork,
                    'sync',
                    retryAt: result.nextRetryAt,
                    busy: result.needsBusyRetry,
                  );
                } else if (status == LibrarySyncStatus.partial &&
                    !_didCommitCatalogCandidate(plan, result)) {
                  if (result.candidateStatus ==
                      'awaitingDeletionConfirmation') {
                    await _database.librarySyncDao.markAwaitingConfirmation(
                      activeWork.id,
                      now: _now(),
                    );
                  } else {
                    await _markWorkFailure(activeWork, 'incompleteSnapshot');
                  }
                } else {
                  await _database.librarySyncDao.markCompleted(
                    activeWork.id,
                    now: _now(),
                    preserveCheckpoint: true,
                  );
                }
              }
              workLeftRunning = false;
              final pendingCount = await _database.librarySyncDao
                  .countPendingWork(serverId);
              final persisted = await _database.librarySyncDao.getOrCreateState(
                serverId,
              );
              final completedAt = result.completedAt ?? _now();
              final catalogUpdated =
                  status == LibrarySyncStatus.succeeded &&
                  !hasPending &&
                  (plan.kind == LibrarySyncPlanKind.deltaReconcile ||
                      plan.kind == LibrarySyncPlanKind.catalogSnapshot ||
                      plan.kind == LibrarySyncPlanKind.fullRepair);
              // A rescan snapshot that stopped short of promotion is neither a
              // successful check nor evidence that the endpoint recovered.
              final incompleteScanSnapshot =
                  activeWork != null &&
                  _isScanSnapshotWork(activeWork) &&
                  status == LibrarySyncStatus.partial &&
                  !explicitBudgetPartial &&
                  !_didCommitCatalogCandidate(plan, result) &&
                  result.candidateStatus != 'awaitingDeletionConfirmation';
              final successfulCheck =
                  (status == LibrarySyncStatus.succeeded ||
                      status == LibrarySyncStatus.partial) &&
                  !incompleteScanSnapshot;
              final catalogChecked =
                  successfulCheck &&
                  request.target.kind == LibrarySyncTargetKind.catalog &&
                  (plan.kind == LibrarySyncPlanKind.probe ||
                      plan.kind == LibrarySyncPlanKind.deltaReconcile ||
                      plan.kind == LibrarySyncPlanKind.catalogSnapshot ||
                      plan.kind == LibrarySyncPlanKind.fullRepair ||
                      plan.kind == LibrarySyncPlanKind.compatibilityAudit);
              final circuitRelevant =
                  request.target.kind == LibrarySyncTargetKind.catalog &&
                  (failed || successfulCheck);
              final starredWork = await _database.librarySyncDao.getWork(
                serverId: serverId,
                kind: LibrarySyncPlanKind.targetedHydration.name,
                entityId: librarySyncTargetWorkKey(
                  const LibrarySyncTarget.starred(),
                ),
              );
              final playlistsWork = await _database.librarySyncDao.getWork(
                serverId: serverId,
                kind: LibrarySyncPlanKind.targetedHydration.name,
                entityId: librarySyncTargetWorkKey(
                  const LibrarySyncTarget.playlistHeaders(),
                ),
              );
              final auxiliaryCompletedAt =
                  starredWork?.status == 'completed' &&
                      playlistsWork?.status == 'completed'
                  ? (starredWork!.updatedAt.isBefore(playlistsWork!.updatedAt)
                        ? starredWork.updatedAt
                        : playlistsWork.updatedAt)
                  : persisted.lastAuxiliarySyncedAt;
              // Past the quick retries a lock timeout is a real failure again:
              // the state surfaces it, though the ledger keeps databaseBusy.
              // A stale client is no failure of the server or the database:
              // it counts for no streak and no cap, and is tried again soon,
              // but not before a pause that real failures have earned.
              final stale = failed && result.failureCategory == 'staleClient';
              final busy = failed && result.needsBusyRetry && !stale;
              final busyCapped =
                  busy &&
                  !_isQuickBusyRetry(
                    circuitRelevant
                        ? persisted.failureStreak + 1
                        : (activeWork?.attemptCount ?? 0) + 1,
                  );
              final nextRetryAt = circuitRelevant && failed
                  ? stale
                        ? persisted.nextEligibleAt?.isAfter(completedAt) ??
                                  false
                              ? persisted.nextEligibleAt
                              : result.nextRetryAt
                        : _failureRetryAt(
                            persisted.failureStreak + 1,
                            result.nextRetryAt,
                            busy: busy,
                          )
                  : circuitRelevant
                  ? null
                  : persisted.nextEligibleAt;
              await _database.librarySyncDao.writeState(
                LibrarySyncStateTableCompanion(
                  serverId: Value(serverId),
                  lastCheckedAt: Value(
                    catalogChecked ? completedAt : persisted.lastCheckedAt,
                  ),
                  lastCatalogSyncedAt: Value(
                    catalogUpdated
                        ? completedAt
                        : persisted.lastCatalogSyncedAt,
                  ),
                  lastAuxiliarySyncedAt: Value(auxiliaryCompletedAt),
                  failureStreak: Value(
                    circuitRelevant && !stale
                        ? failed
                              ? persisted.failureStreak + 1
                              : 0
                        : persisted.failureStreak,
                  ),
                  nextEligibleAt: Value(nextRetryAt),
                  lastPlanKind: Value(plan.kind.name),
                  lastPlanReason: Value(plan.reason),
                  lastRunBytes: Value(runBytes),
                  lastRunRequests: Value(runRequests),
                ),
              );
              await _database.librarySyncDao.pruneCompletedBefore(
                completedAt.subtract(const Duration(days: 7)),
              );
              final finalState = result.copyWith(
                runRequestId: durableRunId,
                runAttemptId: durableAttempt.id,
                status: status,
                planKind: plan.kind,
                planReason: plan.reason,
                pendingWorkCount: pendingCount,
                lastRunBytes: runBytes,
                apiRequests: runRequests,
                apiRetries: scope.transportObserved
                    ? scope.retryCount
                    : result.apiRetries,
                endpointRequests: scope.transportObserved
                    ? Map<String, int>.unmodifiable(scope.endpointRequests)
                    : driftExecutor != null
                    ? Map<String, int>.unmodifiable(scope.logicalRequests)
                    : result.endpointRequests,
                lastCheckedAt: catalogChecked
                    ? completedAt
                    : persisted.lastCheckedAt,
                lastCatalogUpdatedAt: catalogUpdated
                    ? completedAt
                    : persisted.lastCatalogSyncedAt,
                lastAuxiliarySyncedAt: auxiliaryCompletedAt,
                errorMessage: busyCapped ? librarySyncFailureMessage : null,
                failureCategory: failed
                    ? (busyCapped ? 'sync' : result.failureCategory ?? 'sync')
                    : (deferred || explicitBudgetPartial) && !scanDeferred
                    ? result.failureCategory
                    : null,
                clearFailureCategory:
                    !failed &&
                    (!deferred && !explicitBudgetPartial || scanDeferred),
                nextRetryAt: nextRetryAt,
                clearNextRetryAt: nextRetryAt == null,
                candidateGeneration:
                    result.candidateGeneration ?? persisted.candidateGeneration,
                candidateStatus:
                    result.candidateStatus ?? persisted.candidateStatus,
                deletionCandidateCount: persisted.deletionCandidateCount,
                deletionCandidateFingerprint:
                    persisted.deletionCandidateFingerprint,
                carriedForwardEntityCount: result.carriedForwardEntityCount > 0
                    ? result.carriedForwardEntityCount
                    : persisted.candidateCarriedForwardCount,
                lastApplyDurationMs: _didCommitCatalogCandidate(plan, result)
                    ? persisted.lastApplyDurationMs
                    : result.lastApplyDurationMs,
                scanDeferred: scanDeferred,
                updatesAvailable:
                    result.updatesAvailable ||
                    (deferred && !scanDeferred) ||
                    (result.probeIndexChanged == true) ||
                    result.probeIndexesUnsupported,
              );
              // Deep newest-feed discovery that keeps hitting its window cap is
              // escalated to broad catalog reconciliation so a large backlog
              // cannot stay invisible behind the bounded probe window.
              if (result.status == LibrarySyncStatus.succeeded &&
                  (result.probeDiscoveryDebtStreak ?? 0) >=
                      discoveryDebtEscalationStreak) {
                await _enqueueCatalogFollowUp(
                  serverId: serverId,
                  result: result,
                  now: startedAt,
                );
              }
              await recorder.finish(finalState);
              final finished = await _finish(
                requestId: durableRunId,
                attemptId: durableAttempt.id,
                outcome: _typedOutcomeFor(
                  status: status,
                  result: result,
                  requestCount: runRequests,
                  byteCount: runBytes,
                  deferred: deferred,
                ),
                now: completedAt,
                state: finalState,
              );
              await _database.librarySyncDao.pruneSyncRunHistoryBefore(
                completedAt.subtract(const Duration(days: 90)),
              );
              await _database.librarySyncDao.pruneAttemptTelemetryBefore(
                completedAt.subtract(const Duration(days: 7)),
              );
              onProgress?.call(finished);
              return finished;
            } finally {
              await recorder.close();
            }
          },
        );
      } on SyncLeaseLostException {
        // Capture who holds the execution lease now so certification can
        // explain the contention instead of only observing a safe rollback.
        final holder = await _database.librarySyncDao.getExecutionLease(
          serverId,
        );
        await _database.librarySyncDao.recordOperationLedgerEntry(
          serverId: serverId,
          operation: 'executionLeaseLost',
          reason: plan.kind.name,
          details: <String, Object?>{
            'holder': holder == null
                ? null
                : <String, Object?>{
                    'ownerKind': holder.ownerKind,
                    'startedAt': holder.startedAt.toUtc().toIso8601String(),
                    'heartbeatAt': holder.heartbeatAt.toUtc().toIso8601String(),
                    'expiresAt': holder.expiresAt.toUtc().toIso8601String(),
                  },
          },
        );
        AppLogger.warning(
          'Sync execution lease lost during ${plan.kind.name}: '
          '${holder == null ? 'lease row absent' : 'held by ${holder.ownerKind} '
                    'since ${holder.startedAt.toUtc().toIso8601String()} '
                    '(expires ${holder.expiresAt.toUtc().toIso8601String()})'}',
        );
        return await _finish(
          requestId: durableRunId,
          attemptId: activeAttemptId,
          outcome: const SyncRunOutcome(
            kind: SyncRunOutcomeKind.deferred,
            reason: SyncSafeReason.leaseHeld,
          ),
          state: LibrarySyncState(
            runRequestId: durableRunId,
            runAttemptId: activeAttemptId,
            status: LibrarySyncStatus.deferred,
            stage: LibrarySyncStage.completed,
            completedAt: _now(),
            planKind: plan.kind,
            planReason: 'leaseHeld',
          ),
        );
      }
    } on Object catch (error) {
      // Once an attempt began, no escaping error may leave its request or
      // attempt open (a lock timeout after the begin used to). Before that,
      // a rolled-back begin leaves the request queued for the next caller.
      final attemptId = activeAttemptId;
      if (attemptId != null) {
        await _closeEscapedRun(durableRunId, attemptId, error);
      }
      if (workLeftRunning) await _requeueEscapedWork(serverId);
      rethrow;
    }
  }

  /// Backstop for an error that escaped the attempt after the inner catch
  /// could (or could not) close it: [LibrarySyncDao.completeSyncRun] is a
  /// no-op for a run that is already terminal or superseded.
  Future<void> _closeEscapedRun(
    int requestId,
    int attemptId,
    Object error,
  ) async {
    final busy = isDatabaseLockTimeout(error);
    Future<void> close() => _database.librarySyncDao.completeSyncRun(
      requestId: requestId,
      attemptId: attemptId,
      outcome: SyncRunOutcome(
        kind: SyncRunOutcomeKind.failed,
        reason: busy
            ? SyncSafeReason.databaseBusy
            : SyncSafeReason.unknownFailure,
      ),
      now: _now(),
    );
    try {
      await close();
    } on Object catch (closeError) {
      AppLogger.warning(
        'Could not close the interrupted sync run: '
        '${closeError.runtimeType}.',
      );
      // The retry is the same close; the next process's recovery is the
      // final backstop.
      if (isDatabaseLockTimeout(closeError)) {
        unawaited(_retryBusyWrite('close the interrupted sync run', close));
      }
    }
  }

  /// Returns the work row an escaped run left `running` to the queue. Holding
  /// the lease proves no live owner runs work for this server, so every
  /// `running` row is orphaned (the startup-recovery invariant). Never throws:
  /// the original error must still reach the caller.
  // ponytail: this acquire (and its retries) may preempt a live androidWorker
  // lease (foreground-preempts-worker rule in acquireExecutionLease), wasting
  // that worker's run; restart recovery does the same. A no-preempt acquire
  // needs new DAO API; add it if worker runs are seen lost to this.
  Future<void> _requeueEscapedWork(int serverId) async {
    Future<void> requeue() async {
      final done = await _withLease<bool>(
        serverId: serverId,
        action: () async {
          await _database.librarySyncDao.resetInterruptedWork(
            serverId,
            now: _now(),
          );
          return true;
        },
        unavailable: ({required busy}) async => false,
      );
      if (!done) throw StateError('sync lease unavailable');
    }

    try {
      await requeue();
    } on Object catch (error) {
      AppLogger.warning(
        'Could not requeue the interrupted sync work: ${error.runtimeType}.',
      );
      // ponytail: delayed retries only; restart recovery is the backstop.
      unawaited(_retryBusyWrite('requeue the interrupted sync work', requeue));
    }
  }

  @override
  Future<bool> isServerScanning() async =>
      await driftExecutor?.isServerScanning() ?? false;

  @override
  Future<bool> withSyncLease(
    Future<void> Function() action, {
    bool preemptWorker = true,
  }) async {
    final serverId = (await _serverConfigRepository.getActiveServer())?.id;
    if (serverId == null) return false;
    return await _withLease<bool>(
      serverId: serverId,
      heartbeat: true,
      preemptWorker: preemptWorker,
      unavailable: ({required busy}) async => false,
      action: () async {
        await action();
        return true;
      },
    );
  }

  Future<T> _withLease<T>({
    required int serverId,
    required Future<T> Function() action,
    required Future<T> Function({required bool busy}) unavailable,
    bool heartbeat = false,
    bool preemptWorker = true,
  }) async {
    final String ownerToken;
    final bool acquired;
    try {
      ownerToken = _executionOwnerKind == 'foreground'
          ? await leaseProcess.mark(_newLeaseToken())
          : _newLeaseToken();
      acquired = await _acquireLease(
        serverId,
        ownerToken,
        preemptWorker: preemptWorker,
      );
    } on Object catch (error) {
      // Another engine's long transaction (a worker promotion) holds the
      // writer lock: that is lease contention, not a sync failure.
      if (!isDatabaseLockTimeout(error)) rethrow;
      return await unavailable(busy: true);
    }
    if (!acquired) return await unavailable(busy: false);
    var leaseActive = true;
    final timer = heartbeat
        ? Timer.periodic(_executionLeaseHeartbeatInterval, (_) {
            unawaited(
              _database.librarySyncDao
                  .heartbeatExecutionLease(
                    serverId: serverId,
                    ownerToken: ownerToken,
                    now: _now(),
                    ttl: _executionLeaseTtl,
                  )
                  // A busy writer lock says nothing about ownership: the write
                  // fence checks the lease on every write and the next beat
                  // retries. Any other error fails closed. The handler's bool
                  // return is the ownership flag (true = keep running).
                  .catchError(isDatabaseLockTimeout)
                  .then((owned) {
                    if (!owned && leaseActive) cancelSync();
                  }),
            );
          })
        : null;
    try {
      return await SyncWriteFence(
        serverId: serverId,
        ownerToken: ownerToken,
        now: _now,
        renewalTtl: _executionLeaseTtl,
      ).run(action);
    } finally {
      leaseActive = false;
      timer?.cancel();
      try {
        await _database.librarySyncDao.releaseExecutionLease(
          serverId: serverId,
          ownerToken: ownerToken,
        );
      } on Object catch (error) {
        // A busy writer lock must not replace the run's result or error. Our
        // lease would block the quick retry until its TTL: release it in the
        // background (the token match never touches another owner's lease).
        if (!isDatabaseLockTimeout(error)) rethrow;
        unawaited(
          _retryBusyWrite(
            'release the sync lease',
            () => _database.librarySyncDao.releaseExecutionLease(
              serverId: serverId,
              ownerToken: ownerToken,
            ),
          ),
        );
      }
    }
  }

  /// Repeats a write that hit a busy writer lock over the lease-release
  /// delays. Never launch it from inside the write-fence zone.
  Future<void> _retryBusyWrite(
    String what,
    Future<void> Function() write,
  ) async {
    for (final delay in _leaseReleaseRetryDelays) {
      await Future<void>.delayed(delay);
      try {
        await write();
        return;
      } on Object catch (error) {
        // Still locked, or the database closed under us: the TTL (lease) or
        // the next recovery (run rows) is the backstop.
        AppLogger.warning('Could not $what yet: ${error.runtimeType}.');
      }
    }
  }

  Future<LibrarySyncState> _finish({
    required int requestId,
    required SyncRunOutcome outcome,
    required LibrarySyncState state,
    int? attemptId,
    DateTime? now,
    LibrarySyncProgressCallback? onProgress,
  }) async {
    await _database.librarySyncDao.completeSyncRun(
      requestId: requestId,
      attemptId: attemptId,
      outcome: outcome,
      now: now ?? _now(),
    );
    onProgress?.call(state);
    return state;
  }

  SyncExecutionPlan _executionPlanFor({
    required LibrarySyncRequest request,
    required LibrarySyncPlan plan,
    required SyncNetworkPolicy policy,
    required String? capabilitiesJson,
    bool scanTriggered = false,
  }) {
    final kind = plan.kind;
    return SyncExecutionPlan(
      request: request,
      kind: kind,
      scanTriggered: scanTriggered,
      reason: _safeReasonForPlan(plan, policy),
      budget: executionBudgetFor(
        request: request,
        kind: kind,
        policy: policy,
        capabilitiesJson: capabilitiesJson,
      ),
    );
  }

  @visibleForTesting
  static SyncExecutionBudget executionBudgetFor({
    required LibrarySyncRequest request,
    required LibrarySyncPlanKind kind,
    required SyncNetworkPolicy policy,
    String? capabilitiesJson,
  }) {
    final meteredManual =
        kind == LibrarySyncPlanKind.deltaReconcile &&
        policy.isMetered &&
        request.grant == SyncNetworkGrant.boundedMeteredDiscovery;
    final endpoints = switch (kind) {
      LibrarySyncPlanKind.probe => const <SyncEndpoint>{SyncEndpoint.indexes},
      LibrarySyncPlanKind.deltaReconcile => const <SyncEndpoint>{
        SyncEndpoint.indexes,
        SyncEndpoint.newestAlbums,
        SyncEndpoint.artist,
        SyncEndpoint.album,
      },
      LibrarySyncPlanKind.fullRepair ||
      LibrarySyncPlanKind.catalogSnapshot => const <SyncEndpoint>{
        SyncEndpoint.catalogAlbums,
        SyncEndpoint.indexes,
        SyncEndpoint.newestAlbums,
        SyncEndpoint.artists,
        SyncEndpoint.artist,
        SyncEndpoint.album,
        SyncEndpoint.bulkSongs,
      },
      LibrarySyncPlanKind.compatibilityAudit => const <SyncEndpoint>{
        SyncEndpoint.newestAlbums,
        SyncEndpoint.indexes,
        SyncEndpoint.artists,
        SyncEndpoint.artist,
        SyncEndpoint.album,
      },
      LibrarySyncPlanKind.targetedHydration => switch (request.target.kind) {
        // Artist, album and song: an unlike of one is checked before it
        // clears.
        LibrarySyncTargetKind.starred => const <SyncEndpoint>{
          SyncEndpoint.starred,
          SyncEndpoint.artist,
          SyncEndpoint.album,
          SyncEndpoint.song,
        },
        LibrarySyncTargetKind.playlistHeaders => const <SyncEndpoint>{
          SyncEndpoint.playlists,
        },
        _ => const <SyncEndpoint>{
          SyncEndpoint.artist,
          SyncEndpoint.album,
          SyncEndpoint.playlists,
        },
      },
    };
    // Target and auxiliary operations retain their own execution budgets.
    final automatic =
        request.runHistoryIntent == SyncRunIntent.automaticCatalogCheck;
    var hasDiscoveryDebt = false;
    if (automatic && kind == LibrarySyncPlanKind.deltaReconcile) {
      try {
        final root = jsonDecode(capabilitiesJson ?? '');
        if (root is Map && root['navis'] is Map) {
          final debt = (root['navis'] as Map)['libraryDiscoveryDebtStreak'];
          hasDiscoveryDebt = debt is String && (int.tryParse(debt) ?? 0) > 0;
        }
      } on FormatException {
        // Missing or malformed evidence retains the ordinary page window.
      }
    }
    final boundedAlbums = automatic ? 32 : 64;
    final boundedRequests = automatic ? 96 : 200;
    final boundedBytes = automatic
        ? kMeteredSyncMaxInteractionBytes
        : 64 * 1024 * 1024;
    final boundedDuration = automatic
        ? const Duration(seconds: 30)
        : const Duration(minutes: 1);
    final limits = switch (kind) {
      LibrarySyncPlanKind.probe => (
        pages: 0,
        albums: boundedAlbums,
        responseBytes: 16 * 1024 * 1024,
        totalBytes: boundedBytes,
        requests: 1,
        duration: boundedDuration,
      ),
      LibrarySyncPlanKind.deltaReconcile => (
        pages: automatic && !hasDiscoveryDebt ? 2 : 5,
        albums: boundedAlbums,
        responseBytes: 16 * 1024 * 1024,
        totalBytes: boundedBytes,
        requests: boundedRequests,
        duration: boundedDuration,
      ),
      LibrarySyncPlanKind.catalogSnapshot || LibrarySyncPlanKind.fullRepair => (
        pages: 0,
        albums: 10000,
        responseBytes: 64 * 1024 * 1024,
        totalBytes: 512 * 1024 * 1024,
        requests: 10000,
        duration: const Duration(minutes: 10),
      ),
      LibrarySyncPlanKind.compatibilityAudit => (
        pages: 2,
        albums: boundedAlbums,
        responseBytes: 16 * 1024 * 1024,
        totalBytes: boundedBytes,
        requests: boundedRequests,
        duration: boundedDuration,
      ),
      // One unpaged answer holds every entry, over 16 MiB from about 12,000
      // songs: allow what a snapshot page may be. A small one costs the same.
      // Metered networks keep the ordinary limits.
      LibrarySyncPlanKind.targetedHydration
          when !policy.isMetered &&
              (request.target.kind == LibrarySyncTargetKind.playlist ||
                  request.target.kind == LibrarySyncTargetKind.starred) =>
        (
          pages: 0,
          albums: boundedAlbums,
          responseBytes: 64 * 1024 * 1024,
          totalBytes: 256 * 1024 * 1024,
          requests: boundedRequests,
          duration: const Duration(minutes: 3),
        ),
      LibrarySyncPlanKind.targetedHydration => (
        pages: 0,
        albums: boundedAlbums,
        responseBytes: 16 * 1024 * 1024,
        totalBytes: boundedBytes,
        requests: boundedRequests,
        duration: boundedDuration,
      ),
    };
    final broad =
        kind == LibrarySyncPlanKind.catalogSnapshot ||
        kind == LibrarySyncPlanKind.fullRepair;
    return SyncExecutionBudget(
      allowedEndpoints: endpoints,
      maxNewestPages: meteredManual ? 1 : limits.pages,
      maxAlbumHydrations: meteredManual ? 3 : limits.albums,
      maxResponseBytes: policy.isMetered
          ? kMeteredSyncMaxResponseBytes
          : limits.responseBytes,
      maxTotalBytes: policy.isMetered && !broad
          ? kMeteredSyncMaxInteractionBytes
          : limits.totalBytes,
      maxConcurrency: policy.isMetered
          ? 1
          : automatic
          ? 3
          : 6,
      maxRequests: limits.requests,
      maxDuration: limits.duration,
    );
  }

  SyncSafeReason _safeReasonForPlan(
    LibrarySyncPlan plan,
    SyncNetworkPolicy policy,
  ) {
    if (policy.isOffline) {
      return SyncSafeReason.offline;
    }
    if (plan.deferred && policy.isMetered) {
      return SyncSafeReason.meteredPolicy;
    }
    if (plan.deferred && _readHasActivePlayback()) {
      return SyncSafeReason.activePlayback;
    }
    if (plan.deferred && !_readIsForeground()) {
      return SyncSafeReason.backgrounded;
    }
    return SyncSafeReason.none;
  }

  bool _isResumableBudgetStop(String? reason) {
    return switch (reason) {
      'byteBudget' ||
      'entityBudget' ||
      'pageBudget' ||
      'requestBudget' ||
      'timeBudget' => true,
      _ => false,
    };
  }

  SyncRunOutcome _typedOutcomeFor({
    required LibrarySyncStatus status,
    required LibrarySyncState result,
    required int requestCount,
    required int byteCount,
    required bool deferred,
  }) {
    final kind = switch (status) {
      LibrarySyncStatus.succeeded => SyncRunOutcomeKind.completed,
      LibrarySyncStatus.skipped => SyncRunOutcomeKind.skipped,
      LibrarySyncStatus.deferred => SyncRunOutcomeKind.deferred,
      LibrarySyncStatus.cancelled => SyncRunOutcomeKind.cancelled,
      LibrarySyncStatus.partial =>
        result.candidateStatus == 'awaitingDeletionConfirmation'
            ? SyncRunOutcomeKind.awaitingConfirmation
            : SyncRunOutcomeKind.partial,
      LibrarySyncStatus.failed => SyncRunOutcomeKind.failed,
      LibrarySyncStatus.idle ||
      LibrarySyncStatus.running => SyncRunOutcomeKind.failed,
    };
    final reason = switch (kind) {
      SyncRunOutcomeKind.deferred
          when result.failureCategory == _scanChangedCategory =>
        SyncSafeReason.scanChanged,
      SyncRunOutcomeKind.deferred
          when result.failureCategory?.endsWith('Budget') == true =>
        SyncSafeReason.responseBudgetExceeded,
      SyncRunOutcomeKind.partial
          when result.failureCategory?.endsWith('Budget') == true =>
        SyncSafeReason.responseBudgetExceeded,
      SyncRunOutcomeKind.deferred when deferred && _syncPolicy.isOffline =>
        SyncSafeReason.offline,
      SyncRunOutcomeKind.deferred when deferred && _readHasActivePlayback() =>
        SyncSafeReason.activePlayback,
      SyncRunOutcomeKind.deferred
          when deferred && !_readIsForeground() && !_isBackgroundExecution =>
        SyncSafeReason.backgrounded,
      SyncRunOutcomeKind.deferred when deferred => SyncSafeReason.meteredPolicy,
      SyncRunOutcomeKind.cancelled => SyncSafeReason.cancellation,
      SyncRunOutcomeKind.awaitingConfirmation =>
        SyncSafeReason.confirmationRequired,
      SyncRunOutcomeKind.failed when result.failureCategory == 'transport' =>
        SyncSafeReason.networkFailure,
      SyncRunOutcomeKind.failed when result.failureCategory == 'databaseBusy' =>
        SyncSafeReason.databaseBusy,
      SyncRunOutcomeKind.failed
          when result.failureCategory == 'authentication' =>
        SyncSafeReason.authenticationFailure,
      SyncRunOutcomeKind.failed => SyncSafeReason.unknownFailure,
      _ => SyncSafeReason.none,
    };
    return SyncRunOutcome(
      kind: kind,
      reason: reason,
      requestCount: requestCount,
      byteCount: byteCount,
    );
  }

  Future<void> _enqueueCatalogFollowUp({
    required int serverId,
    required LibrarySyncState result,
    required DateTime now,
    LibrarySyncPlanKind kind = LibrarySyncPlanKind.deltaReconcile,
  }) async {
    final previous = await _database.librarySyncDao.getWork(
      serverId: serverId,
      kind: kind.name,
    );
    await _database.librarySyncDao.enqueueWork(
      serverId: serverId,
      kind: kind.name,
      entityId: '',
      evidenceVersion: result.probeEvidenceVersion,
      reactivateTerminal: previous?.status == 'completed',
      priority: kind == LibrarySyncPlanKind.deltaReconcile ? 50 : 40,
      workClass: 'background',
      releaseCooldown: true,
      now: now,
    );
  }

  /// Queues one catalog snapshot when the server has completed a scan that no
  /// promoted snapshot has covered yet.
  ///
  /// Navidrome exposes no change token below the scan itself, so a new scan is
  /// the only signal that song tags (ReplayGain, titles, genres) or membership
  /// changed, and the bulk snapshot is the cheap way to find which. The row is
  /// enqueued ahead of any queued delta so selection picks it up through the
  /// ordinary resume path. Automatic passes run it at most once per
  /// [librarySyncAutomaticSnapshotInterval] and never on a metered network
  /// without the one-time broad grant; a manual check always may.
  Future<void> _enqueueScanSnapshotIfDue({
    required int serverId,
    required LibrarySyncRequest request,
    required SyncNetworkPolicy policy,
    required LibrarySyncStateTableData persisted,
    required bool hasBaseline,
    required bool isDue,
    required DateTime now,
  }) async {
    final manual = request.intent == SyncRunIntent.manualCatalogCheck;
    if (request.target.kind != LibrarySyncTargetKind.catalog ||
        !(manual ||
            (request.intent == SyncRunIntent.automaticCatalogCheck && isDue)) ||
        !hasBaseline ||
        // A large-deletion candidate waits for the user's confirmation; a new
        // pass would only re-collect it.
        persisted.candidateStatus == 'awaitingDeletionConfirmation' ||
        !_workAllowed(
          'background',
          policy,
          request,
          planKind: LibrarySyncPlanKind.catalogSnapshot,
          scanTriggered: true,
        )) {
      return;
    }
    final existing = await _database.librarySyncDao.getWork(
      serverId: serverId,
      kind: LibrarySyncPlanKind.catalogSnapshot.name,
    );
    if (!scanSnapshotWorkDue(work: existing, now: now, manual: manual)) {
      return;
    }
    final read = await _executor.observeServerScan(serverId);
    // Servers without a scan time only.
    if (read != TokenlessScan.none) {
      // The user's retry of a failed walk stays incremental until the backoff
      // ends: a walk that keeps failing would hide new albums.
      if (existing?.status == 'failed' &&
          existing!.notBefore?.isAfter(now) == true) {
        return;
      }
      final repair = await _database.librarySyncDao.getWork(
        serverId: serverId,
        kind: LibrarySyncPlanKind.fullRepair.name,
      );
      // A Repair that a scan deferred also completes its row, but leaves its
      // candidate collecting: nothing was published, so it does not count.
      if (!manual &&
          persisted.candidateStatus != 'collecting' &&
          repair?.status == 'completed' &&
          !scanSnapshotAttemptStale(repair!, now)) {
        return;
      }
    }
    final observation = await _database.librarySyncDao.getScanObservation(
      serverId,
    );
    if (!scanSnapshotDue(
      observation: observation,
      work: existing,
      now: now,
      manual: manual,
      // Without a scan status a running scan cannot be seen, so that server
      // gets the snapshot only when the user asks.
      tokenless:
          read == TokenlessScan.idle ||
          (manual && read == TokenlessScan.unsupported),
    )) {
      return;
    }
    // Not _enqueueCatalogFollowUp: that clears the retry backoff, which an
    // automatic pass must leave alone. The scan token is the evidence version;
    // a server that stops sending it keeps the stored one, since a changed
    // value releases the backoff. Evidence merging keeps the previous
    // checkpoint, so an automatic pass overwrites a stale manual provenance instead of inheriting it.
    await _database.librarySyncDao.enqueueWork(
      serverId: serverId,
      kind: LibrarySyncPlanKind.catalogSnapshot.name,
      // Above a manual delta (60), which an older leftover row would win by
      // creation order; below repair (80) and interaction work (100).
      priority: 70,
      evidenceVersion: observation?.observedToken ?? 'tokenless',
      reactivateTerminal: true,
      releaseCooldown: manual,
      checkpointJson: _workCheckpoint(request, null) ?? '{"intent":null}',
      now: now,
    );
  }

  Future<void> _enqueueProbeFollowUp({
    required int serverId,
    required LibrarySyncState result,
    required DateTime now,
  }) async {
    if (result.probeIndexesUnsupported || result.probeIndexChanged == true) {
      await _enqueueCatalogFollowUp(
        serverId: serverId,
        result: result,
        now: now,
        kind: result.probeIndexesUnsupported
            ? LibrarySyncPlanKind.compatibilityAudit
            : LibrarySyncPlanKind.deltaReconcile,
      );
    }
  }

  Future<LibrarySyncState> _executeDelegate({
    required SyncExecutionPlan executionPlan,
    required Iterable<String> priorityAlbumIds,
    LibrarySyncProgressCallback? onProgress,
  }) {
    final priorities = <String>{
      ...priorityAlbumIds,
      if (executionPlan.request.target.kind == LibrarySyncTargetKind.album &&
          executionPlan.request.target.entityId?.isNotEmpty == true)
        executionPlan.request.target.entityId!,
    };
    return _executor.executeSyncPlan(
      executionPlan,
      priorityAlbumIds: priorities,
      onProgress: onProgress,
    );
  }

  bool _didCommitCatalogCandidate(
    LibrarySyncPlan plan,
    LibrarySyncState result,
  ) {
    final isCatalogPlan =
        plan.kind == LibrarySyncPlanKind.catalogSnapshot ||
        plan.kind == LibrarySyncPlanKind.fullRepair;
    return isCatalogPlan &&
        result.metadataReady &&
        result.candidateGeneration == null &&
        result.candidateStatus == null;
  }

  /// Whether only the user's metered grant lets this playlist refresh run now.
  /// The work row is shared with automatic sync, which waits for an unmetered
  /// link: a refresh that fails or is cancelled leaves it queued, without the
  /// backoff or cancellation that would hold up the automatic one.
  bool _isMeteredPlaylistRefresh(
    LibrarySyncRequest request,
    SyncNetworkPolicy policy,
  ) =>
      request.target.kind == LibrarySyncTargetKind.playlistHeaders &&
      request.grant == SyncNetworkGrant.boundedMeteredDiscovery &&
      policy.isMetered &&
      !policy.allowsBackgroundSync;

  /// Contents the sync loads by itself: a stopped load stays queued, since
  /// nothing would bring a cancelled row back.
  bool _isPlaylistLoad(LibrarySyncRequest request) =>
      request.target.kind == LibrarySyncTargetKind.playlist &&
      request.isAutomatic;

  Future<void> _markWorkFailure(
    LibrarySyncWorkTableData work,
    String errorType, {
    DateTime? retryAt,
    bool busy = false,
  }) {
    return _database.librarySyncDao.markFailed(
      work.id,
      errorType: errorType,
      now: _now(),
      notBefore: _failureRetryAt(work.attemptCount + 1, retryAt, busy: busy),
    );
  }

  /// A playlist over its byte or time limit is not asked for again until its
  /// backoff has run. The limits of a metered link are smaller, so one reached
  /// there holds it on such a link only: the row stays queued, with a mark the
  /// next request for it drops by rewriting the checkpoint.
  Future<void> _holdOverBudget(
    LibrarySyncWorkTableData work, {
    required bool metered,
  }) => _database.transaction(() async {
    final dao = _database.librarySyncDao;
    await _markWorkFailure(work, 'responseBudget');
    if (!metered) return;
    final failed = await dao.getWork(
      serverId: work.serverId,
      kind: work.kind,
      entityId: work.entityId,
    );
    await dao.requeue(work.id, now: _now());
    await dao.updateCheckpoint(
      work.id,
      checkpointJson: jsonEncode({
        ..._checkpointOf(failed),
        'overBudgetUntil': failed?.notBefore?.millisecondsSinceEpoch,
      }),
      now: _now(),
    );
  });

  bool _isOverBudget(LibrarySyncWorkTableData work) {
    final until = _checkpointOf(work)['overBudgetUntil'];
    return until is int && _now().millisecondsSinceEpoch < until;
  }

  Map<String, Object?> _checkpointOf(LibrarySyncWorkTableData? work) {
    try {
      final value = jsonDecode(work?.checkpointJson ?? '');
      if (value is Map<String, Object?>) return value;
    } on FormatException {
      // Legacy work has none.
    }
    return const {};
  }

  // ponytail: the work-row attempt count counts failures since the row was
  // reactivated, not strictly consecutive ones; a row with older failures gets
  // fewer quick retries. A target run with no work row counts as attempt 1.
  // Reset it in the DAO if that ever matters.
  bool _isQuickBusyRetry(int attempt) => attempt < 3;

  /// The earliest retry after the [attempt]th consecutive failure. A lock
  /// timeout ([busy]) is contention that usually clears at once, so the first
  /// two retry after [databaseBusyRetryDelay]; a database that stays locked
  /// then falls back to the normal backoff instead of looping silently.
  DateTime _failureRetryAt(
    int attempt,
    DateTime? serverRetryAt, {
    bool busy = false,
  }) => _laterRetry(
    busy && _isQuickBusyRetry(attempt)
        ? _now().add(databaseBusyRetryDelay)
        : _cooldownUntil(attempt),
    serverRetryAt,
  );

  DateTime _laterRetry(DateTime local, DateTime? server) =>
      server != null && server.isAfter(local) ? server : local;

  Future<bool> _workIsCompleted(LibrarySyncWorkTableData work) async {
    final current = await _database.librarySyncDao.getWork(
      serverId: work.serverId,
      kind: work.kind,
      entityId: work.entityId,
    );
    return current?.status == 'completed';
  }

  DateTime _cooldownUntil(int attempt) {
    final multiplier = 1 << (attempt - 1).clamp(0, 5);
    final minutes = (15 * multiplier).clamp(15, 360);
    return _now().add(Duration(minutes: minutes));
  }

  Future<void> _writePlanState({
    required int serverId,
    required LibrarySyncStateTableData persisted,
    required LibrarySyncPlan plan,
  }) {
    return _database.librarySyncDao.writeState(
      LibrarySyncStateTableCompanion(
        serverId: Value(serverId),
        lastPlanKind: Value(plan.kind.name),
        lastPlanReason: Value(plan.reason),
        // Planning a target operation must not consume a catalog failure
        // cooldown. Only the terminal catalog result may clear or advance it;
        // otherwise startup hydration can erase the user-visible retry time
        // before an eligible catalog retry has actually happened.
        nextEligibleAt: Value(persisted.nextEligibleAt),
      ),
    );
  }

  SyncCapabilityMode _indexesModeFromCapabilities(String? raw) {
    try {
      final root = jsonDecode(raw ?? '');
      if (root is Map && root['navis'] is Map) {
        final navis = root['navis'] as Map;
        if (navis['libraryIndexesUnsupportedAt'] != null) {
          return SyncCapabilityMode.unsupported;
        }
        final cursor = navis['libraryIndexesCursor'];
        if (cursor is String && DateTime.tryParse(cursor) != null) {
          return SyncCapabilityMode.reliable;
        }
      }
    } on FormatException {
      // Missing or malformed capability evidence leaves the mode unknown.
    }
    return SyncCapabilityMode.unknown;
  }

  String _workClassFor(LibrarySyncRequest request, LibrarySyncPlan plan) {
    final isInteractiveEntity =
        request.isInteraction && request.target.kind.requiresEntityId;
    if (isInteractiveEntity &&
        plan.kind == LibrarySyncPlanKind.targetedHydration) {
      return 'interactive';
    }
    return 'background';
  }

  bool _workAllowed(
    String workClass,
    SyncNetworkPolicy policy,
    LibrarySyncRequest request, {
    required LibrarySyncPlanKind planKind,
    bool scanTriggered = false,
  }) => librarySyncWorkAllowed(
    scanTriggeredSnapshot: scanTriggered,
    kind: planKind,
    workClass: workClass,
    request: request,
    policy: policy,
    isForeground: _readIsForeground(),
    hasActivePlayback: _readHasActivePlayback(),
    isBackgroundExecutor: _isBackgroundExecution,
  );

  LibrarySyncWorkTableData? _firstAllowedWork(
    List<LibrarySyncWorkTableData> runnable,
    SyncNetworkPolicy policy,
    LibrarySyncRequest request, {
    bool catalogWorkOnly = false,
    bool deletionHeld = false,
  }) {
    for (final work in runnable) {
      final kind = LibrarySyncPlanKind.values.where(
        (candidate) => candidate.name == work.kind,
      );
      if (kind.isEmpty) {
        continue;
      }
      final planKind = kind.first;
      if (deletionHeld && planKind == LibrarySyncPlanKind.catalogSnapshot) {
        continue;
      }
      if (catalogWorkOnly &&
          (planKind == LibrarySyncPlanKind.targetedHydration ||
              (request.intent == SyncRunIntent.manualCatalogCheck &&
                  planKind == LibrarySyncPlanKind.probe))) {
        continue;
      }
      if (policy.isMetered && _isOverBudget(work)) continue;
      final scanSnapshot = _isScanSnapshotWork(work);
      // A failed rescan snapshot retries automatically at most once per 24 h
      // from its attempt; only a manual check retries sooner.
      if (scanSnapshot &&
          work.status == 'failed' &&
          request.isAutomatic &&
          !scanSnapshotAttemptStale(work, _now())) {
        continue;
      }
      final workRequest = _requestFromWork(work, fallback: request);
      if (_workAllowed(
        work.workClass,
        policy,
        workRequest,
        planKind: planKind,
        scanTriggered: scanSnapshot,
      )) {
        return work;
      }
    }
    return null;
  }

  LibrarySyncMode _legacyMode(LibrarySyncPlanKind kind) {
    return switch (kind) {
      LibrarySyncPlanKind.fullRepair => LibrarySyncMode.forceFull,
      LibrarySyncPlanKind.catalogSnapshot => LibrarySyncMode.fullInitial,
      _ => LibrarySyncMode.incremental,
    };
  }

  LibrarySyncFreshness _freshnessForDeferred(LibrarySyncPlan plan) {
    return plan.kind == LibrarySyncPlanKind.fullRepair
        ? LibrarySyncFreshness.repairRecommended
        : LibrarySyncFreshness.verificationPending;
  }

  LibrarySyncPlan? _planFromWork(
    LibrarySyncWorkTableData work,
    SyncNetworkPolicy policy,
    LibrarySyncRequest request,
  ) {
    final kinds = LibrarySyncPlanKind.values.where(
      (candidate) => candidate.name == work.kind,
    );
    if (kinds.isEmpty) {
      return null;
    }
    final kind = kinds.first;
    final mustDefer = !_workAllowed(
      work.workClass,
      policy,
      request,
      planKind: kind,
      scanTriggered: _isScanSnapshotWork(work),
    );
    return LibrarySyncPlan(
      kind: kind,
      reason: 'resume${kind.name[0].toUpperCase()}${kind.name.substring(1)}',
      shouldExecute: !mustDefer,
      deferred: mustDefer,
    );
  }

  /// The server's consecutive scan-churn or waiting-for-idle deferrals (the
  /// longer streak), which the engine records next to its other verification
  /// evidence; it paces the retry backoff.
  Future<int> _scanDeferralStreak(int serverId) async {
    try {
      final config = await (_database.select(
        _database.serverConfigTable,
      )..where((row) => row.id.equals(serverId))).getSingleOrNull();
      final root = jsonDecode(config?.capabilities ?? '');
      final navis = root is Map ? root['navis'] : null;
      int streak(String key) =>
          int.tryParse('${(navis is Map ? navis[key] : null) ?? ''}') ?? 0;
      final longest = max(
        streak('libraryScanDeferralStreak'),
        streak('libraryScanNotIdleStreak'),
      );
      return longest == 0 ? 1 : longest;
    } on FormatException {
      return 1;
    }
  }

  /// The earliest retry of a scan-triggered snapshot whose promotion waited:
  /// the existing backoff (15, 30, 60 minutes) while the streak is at most the
  /// deferral cap, then, if the server still has not settled, a full
  /// [librarySyncAutomaticSnapshotInterval] so a server that never stops
  /// scanning costs at most one automatic full pass a day. A manual check
  /// releases the row at any time.
  Future<DateTime> _scanDeferralRetryAt(
    int serverId, {
    bool repair = false,
  }) async {
    final streak = await _scanDeferralStreak(serverId);
    final backoff = _cooldownUntil(
      repair ? min(streak, librarySyncScanDeferralCap) : streak,
    );
    // A deferred confirming repair is only ever retried by the user's next
    // Repair Library press (automatic runs refuse fullRepair), which releases
    // the row at once, so it never gets the daily wait.
    if (repair || streak <= librarySyncScanDeferralCap) return backoff;
    final daily = _now().add(librarySyncAutomaticSnapshotInterval);
    return daily.isAfter(backoff) ? daily : backoff;
  }

  /// Whether [work] is a catalog snapshot that a new server scan queued, as
  /// opposed to the first-setup snapshot. Only the trigger writes the scan
  /// token (`evidenceVersion`) into its checkpoint.
  bool _isScanSnapshotWork(LibrarySyncWorkTableData? work) {
    if (work == null || work.kind != LibrarySyncPlanKind.catalogSnapshot.name) {
      return false;
    }
    try {
      final decoded = jsonDecode(work.checkpointJson ?? '');
      return decoded is Map && decoded['evidenceVersion'] != null;
    } on FormatException {
      return false;
    }
  }

  String? _workCheckpoint(
    LibrarySyncRequest request,
    LibrarySyncWorkTableData? previous,
  ) {
    if (request.target.kind == LibrarySyncTargetKind.catalog &&
        request.intent != SyncRunIntent.manualCatalogCheck) {
      return null;
    }
    // The header evidence a playlist was queued with; without it the next
    // header refresh takes the playlist for changed and loads it again.
    final stored = request.target.kind == LibrarySyncTargetKind.playlist
        ? _checkpointOf(previous)
        : const <String, Object?>{};
    return jsonEncode(<String, Object?>{
      for (final key in const ['evidence', 'evidenceVersion', 'loadedCount'])
        key: ?stored[key],
      if (request.target.kind != LibrarySyncTargetKind.catalog)
        'targetKind': request.target.kind.name,
      if (request.intent == SyncRunIntent.manualCatalogCheck)
        'intent': 'checkForUpdates',
    });
  }

  LibrarySyncRequest _requestFromWork(
    LibrarySyncWorkTableData work, {
    required LibrarySyncRequest fallback,
  }) {
    Map<dynamic, dynamic>? checkpoint;
    try {
      final decoded = jsonDecode(work.checkpointJson ?? '');
      if (decoded is Map) checkpoint = decoded;
    } on FormatException {
      // Legacy work has no request provenance and retains the caller policy.
    }
    final manualDiscovery = checkpoint?['intent'] == 'checkForUpdates';
    return LibrarySyncRequest(
      origin: manualDiscovery
          ? SyncRunOrigin.libraryPullToRefresh
          : fallback.origin,
      intent: manualDiscovery
          ? SyncRunIntent.manualCatalogCheck
          : fallback.intent,
      target: _targetFromWork(work, checkpoint),
      grant: fallback.grant,
    );
  }

  LibrarySyncTarget _targetFromWork(
    LibrarySyncWorkTableData work,
    Map<dynamic, dynamic>? checkpoint,
  ) {
    final kindName = checkpoint?['targetKind'];
    if (kindName is String) {
      final kind = LibrarySyncTargetKind.values.where(
        (candidate) => candidate.name == kindName,
      );
      if (kind.isNotEmpty) {
        final targetKind = kind.first;
        return LibrarySyncTarget(
          targetKind,
          entityId: targetKind.requiresEntityId
              ? librarySyncTargetEntityIdFromWorkKey(targetKind, work.entityId)
              : null,
        );
      }
    }
    if (work.kind == LibrarySyncPlanKind.targetedHydration.name &&
        work.entityId.isNotEmpty) {
      return LibrarySyncTarget.album(
        librarySyncTargetEntityIdFromWorkKey(
          LibrarySyncTargetKind.album,
          work.entityId,
        ),
      );
    }
    return const LibrarySyncTarget.catalog();
  }

  void cancelSync() {
    _cancellationGeneration++;
    _executor.cancelSync();
  }

  Future<void> cancelAndWait() async {
    cancelSync();
    final running = _inFlight;
    final auxiliary = _auxiliaryDrain;
    if (running != null) {
      await running;
    }
    if (auxiliary != null) {
      await auxiliary;
    }
    await playlistLoads;
  }
}
