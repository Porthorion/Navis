import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/sync_write_fence.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/initial_server_sync_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/domain/sync_run_contract.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

enum RequiredLibraryRebuildStatus {
  idle,
  checkingNetwork,
  waitingForNetwork,
  waitingForMobileConsent,
  clearingCache,
  syncing,
  failed,
  cancelling,
  complete,
}

/// Why a rebuild ended in [RequiredLibraryRebuildStatus.failed]; the screen
/// words it.
enum RequiredLibraryRebuildFailure {
  /// The sync did not complete, or failed unexpectedly.
  incomplete,
  cacheResetFailed,
  cacheRenewalPending,
  signOutFailed,
}

class RequiredLibraryRebuildState {
  const new({
    this.status = RequiredLibraryRebuildStatus.idle,
    this.failure,
    this.errorMessage,
    this.retryPending = false,
  });

  final RequiredLibraryRebuildStatus status;
  final RequiredLibraryRebuildFailure? failure;

  /// The server's or sync engine's own explanation of a failure, when it gave
  /// one; shown under the screen's status.
  final String? errorMessage;

  /// The rebuild waits to start again by itself; Retry does it at once.
  final bool retryPending;
}

/// Retries of a rebuild that cannot finish yet double from
/// [databaseBusyRetryDelay] up to this.
const _maxRetryDelay = Duration(minutes: 15);

/// First wait for a snapshot that only needs another try: without a scan
/// status the engine accepts it on attempt [librarySyncScanDeferralCap].
const _quickRetryDelay = Duration(seconds: 5);

/// Scoped to one visit of a full-screen rebuild route. Every visit starts from
/// idle and runs its own rebuild, so a finished, failed or cancelled visit can
/// never be shown to a later session or rebuild request. A run or cancellation
/// in flight keeps the controller alive until its bookkeeping completes.
final requiredLibraryRebuildControllerProvider = NotifierProvider.autoDispose
    .family<
      RequiredLibraryRebuildController,
      RequiredLibraryRebuildState,
      RequiredLibraryRebuildReason
    >(RequiredLibraryRebuildController.new);

class RequiredLibraryRebuildController
    extends Notifier<RequiredLibraryRebuildState> {
  new(this._reason);

  final RequiredLibraryRebuildReason _reason;
  Future<void>? _inFlight;
  int _inFlightEpoch = 0;
  int _epoch = 0;
  bool _resetPrepared = false;

  /// What lasts for one visit: the mobile-data consent and the retry ladder,
  /// which only a fired timer climbs, so a tap or a return never does.
  bool _allowMetered = false;
  Timer? _retryTimer;
  int _retries = 0;
  int _quickRetries = 0;

  /// The earliest a returning network may start a run, and the part of it the
  /// server asked for (Retry-After), which a returning person waits for too.
  DateTime? _retryAt;
  DateTime? _serverRetryAt;

  /// Which ladder the wait up to [_retryAt] belongs to.
  bool _retryQuick = false;

  @override
  RequiredLibraryRebuildState build() {
    // A visit also belongs to one signed-in session. A quick sign-out and
    // sign-in can reuse the still-mounted route during its exit transition,
    // and Riverpod keeps this notifier instance across rebuilds, so a session
    // change starts a new visit here and supersedes the previous one's runs.
    final session = ref.watch(
      serverConfigStateProvider.select((config) {
        final server = config.asData?.value;
        return server == null ? null : (server.id, server.url, server.username);
      }),
    );
    _epoch += 1;
    _resetPrepared = false;
    _allowMetered = false;
    _retries = 0;
    _quickRetries = 0;
    _retryAt = null;
    _serverRetryAt = null;
    _retryQuick = false;
    ref.onDispose(_cancelRetry);
    // Automatic syncs stand down while a reset screen is open: however it ends,
    // they go on.
    if (_reason == RequiredLibraryRebuildReason.manualCacheReset ||
        _reason == RequiredLibraryRebuildReason.playbackRecovery) {
      final librarySync = ref.read(librarySyncControllerProvider.notifier);
      // Later: the provider still counts as existing while it is disposed.
      ref.onDispose(
        () => scheduleMicrotask(librarySync.resumeAfterCacheRenewal),
      );
    }
    ref.listen<ServerReachabilityState>(serverReachabilityControllerProvider, (
      _,
      next,
    ) {
      if (state.retryPending) return _showNetworkWait();
      if ((state.status == RequiredLibraryRebuildStatus.waitingForNetwork &&
              next.status == ServerReachabilityStatus.online) ||
          (state.status == RequiredLibraryRebuildStatus.checkingNetwork &&
              next.status != ServerReachabilityStatus.checking)) {
        _resume();
      }
    });
    ref.listen<SyncNetworkPolicy>(syncNetworkPolicyProvider, (_, next) {
      if (state.retryPending) return _showNetworkWait();
      if ((state.status == RequiredLibraryRebuildStatus.waitingForNetwork &&
              !next.isOffline) ||
          state.status == RequiredLibraryRebuildStatus.checkingNetwork) {
        _resume();
      }
      if (state.status ==
              RequiredLibraryRebuildStatus.waitingForMobileConsent &&
          !next.isMetered) {
        _resume();
      }
    });
    // Coming back runs a waiting retry at once, unless the server asked to be
    // left alone. Android delays the timers of a hidden app; a desktop window
    // that only lost focus stays in the foreground.
    void personReturned() {
      if (state.retryPending &&
          !(_serverRetryAt?.isAfter(DateTime.now()) ?? false)) {
        // Or a ping of this very run would arm a timer beside it.
        _retryAt = null;
        unawaited(start());
      }
    }

    ref.listen<bool>(librarySyncForegroundProvider, (previous, next) {
      if (previous == false && next) personReturned();
    });
    ref.listen<int>(desktopWindowReturnProvider, (_, _) => personReturned());
    if (session != null) unawaited(Future<void>.microtask(start));
    return const RequiredLibraryRebuildState();
  }

  /// The person's own Retry: at once.
  Future<void> retry() {
    _retryAt = null;
    _serverRetryAt = null;
    final run = start();
    unawaited(_askOfflineServer());
    return run;
  }

  /// A server called offline is asked only by the reachability timer: ask now.
  /// Its online answer starts the run through the listener in [build].
  Future<void> _askOfflineServer() async {
    if (!ref.mounted ||
        ref.read(serverReachabilityControllerProvider).status !=
            ServerReachabilityStatus.offline) {
      return;
    }
    try {
      await ref.read(serverReachabilityControllerProvider.notifier).retryNow();
    } on Object catch (error) {
      AppLogger.warning('Server check failed: ${error.runtimeType}.');
    }
  }

  Future<void> startUsingMobileData() {
    _allowMetered = true;
    return retry();
  }

  void _cancelRetry() => _retryTimer?.cancel();

  /// A start the network brought: not before [_retryAt].
  void _resume() {
    final rest = _retryAt?.difference(DateTime.now());
    if (rest != null && rest > Duration.zero) {
      // No "waiting to try again" without a network that may be used.
      if (!_waitsForNetwork(allowMetered: _allowMetered)) {
        _waitFor(rest, quick: _retryQuick);
      }
    } else {
      unawaited(start());
    }
  }

  /// A retry that waits while no network may be used says so at once. The
  /// start cancels the timer and keeps [_retryAt] for [_resume]; a rebuild
  /// that committed already is done without a network.
  void _showNetworkWait() {
    final server = ref.read(serverReachabilityControllerProvider).status;
    final policy = ref.read(syncNetworkPolicyProvider);
    // A check alone changes nothing: its answer is heard here too.
    if (server == ServerReachabilityStatus.offline ||
        policy.isOffline ||
        (server != ServerReachabilityStatus.checking &&
            policy.isMetered &&
            !_allowMetered)) {
      unawaited(start());
    }
  }

  /// Keeps the screen waiting and starts again by itself after [wait].
  void _waitFor(Duration wait, {bool quick = false}) {
    _cancelRetry();
    _retryTimer = Timer(wait, () {
      if (quick) {
        _quickRetries++;
      } else if (databaseBusyRetryDelay * (1 << _retries) < _maxRetryDelay) {
        _retries++;
      }
      _retryAt = null;
      unawaited(start());
    });
    // Armed first: whoever hears this state finds the timer.
    state = const RequiredLibraryRebuildState(
      status: RequiredLibraryRebuildStatus.syncing,
      retryPending: true,
    );
  }

  /// Sets the earliest next automatic start: the ladder's current rung, or the
  /// server's [askedFor] when that is later.
  ({Duration wait, bool quick}) _backOff({
    bool quickly = false,
    DateTime? askedFor,
  }) {
    final quick = quickly && _quickRetries < librarySyncScanDeferralCap - 1;
    var wait = quick
        ? _quickRetryDelay * (1 << _quickRetries)
        : databaseBusyRetryDelay * (1 << _retries);
    if (wait > _maxRetryDelay) wait = _maxRetryDelay;
    if (askedFor != null) _serverRetryAt = askedFor;
    final asked = _serverRetryAt?.difference(DateTime.now());
    if (asked != null && asked > wait) wait = asked;
    _retryAt = DateTime.now().add(wait);
    _retryQuick = quick;
    return (wait: wait, quick: quick);
  }

  Future<void> start() {
    // The build microtask and network listeners can fire after the route
    // closed and the controller was disposed, or while signed out.
    if (!ref.mounted ||
        ref.read(serverConfigStateProvider).asData?.value == null) {
      return Future<void>.value();
    }
    final inFlight = _inFlight;
    if (inFlight != null && _inFlightEpoch == _epoch) return inFlight;
    // Below the join: a run that just armed its timer keeps it.
    _cancelRetry();
    final link = ref.keepAlive();
    _inFlightEpoch = _epoch;
    late final Future<void> run;
    final runEpoch = _epoch;
    run = _run()
        .onError<Object>((error, _) => _threw(runEpoch, error))
        .whenComplete(() {
          if (identical(_inFlight, run)) _inFlight = null;
          link.close();
        });
    return _inFlight = run;
  }

  /// A run that threw outside its own handling, mostly while stamping.
  void _threw(int runEpoch, Object error) {
    AppLogger.warning('Library rebuild failed: ${error.runtimeType}.');
    if (!_isCurrent(runEpoch)) return;
    if (_passes(error)) return _waitFor(_backOff().wait);
    state = const RequiredLibraryRebuildState(
      status: RequiredLibraryRebuildStatus.failed,
      failure: RequiredLibraryRebuildFailure.incomplete,
    );
  }

  /// Whether a run may still publish state: the controller is mounted and no
  /// cancellation or session change superseded the run.
  bool _isCurrent(int runEpoch) => ref.mounted && runEpoch == _epoch;

  Future<void> _run() async {
    final runEpoch = _epoch;
    final allowMeteredBroadOverride = _allowMetered;
    final renewsCache =
        _reason == RequiredLibraryRebuildReason.cacheUpgrade ||
        (_reason != RequiredLibraryRebuildReason.initialLogin &&
            ref.read(cacheSystemUpgradeRequiredProvider) == true);
    // Nothing is erased before the server has answered and may be used.
    if (_waitsForNetwork(allowMetered: allowMeteredBroadOverride)) {
      // A rebuild that committed already is done, with or without a server.
      final committed = await _committedSinceErase();
      if (!_isCurrent(runEpoch)) return;
      if (committed) return await _complete(runEpoch, renewsCache: renewsCache);
      // The answer may have come during that read, when this run could not
      // be started again.
      if (_waitsForNetwork(allowMetered: allowMeteredBroadOverride)) return;
      // Or it came with time left to wait, and [_resume] set the next start.
      if (state.retryPending) return;
    }
    if (_reason != RequiredLibraryRebuildReason.initialLogin &&
        !_resetPrepared) {
      state = const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.checkingNetwork,
      );
      try {
        // A check still running would go on with the library the reset erases,
        // and the rebuild would join it instead of starting its own (#1503).
        final librarySync = ref.read(librarySyncControllerProvider.notifier);
        if (librarySync.hasActiveCatalogSync ||
            librarySync.isLoadingPlaylists) {
          librarySync.cancelSync();
          await librarySync.waitForActiveCatalogSync();
          await librarySync.waitForPlaylistLoads();
          // Signing out stays possible while this waits: erase nothing then.
          if (!_isCurrent(runEpoch) ||
              _waitsForNetwork(allowMetered: allowMeteredBroadOverride)) {
            return;
          }
        }
        final answered = await _serverAnswers();
        if (!_isCurrent(runEpoch) ||
            _waitsForNetwork(allowMetered: allowMeteredBroadOverride)) {
          return;
        }
        if (!answered) {
          // Still called online: the check has no answer yet. The next one,
          // or Retry, starts this again.
          state = const RequiredLibraryRebuildState(
            status: RequiredLibraryRebuildStatus.waitingForNetwork,
          );
          return;
        }
        if (_reason == RequiredLibraryRebuildReason.cacheUpgrade) {
          if (!await _eraseForUpgrade(
            runEpoch,
            allowMetered: allowMeteredBroadOverride,
          )) {
            return;
          }
        } else if (!await _eraseForReset(
          runEpoch,
          renewsCache: renewsCache,
          allowMetered: allowMeteredBroadOverride,
        )) {
          return;
        }
      } on Object catch (error) {
        AppLogger.warning('Library cache reset failed: ${error.runtimeType}.');
        // A reset that hits a damaged file can never succeed: the repair page
        // takes over, so nothing is written here.
        if (isDatabaseCorruption(error) &&
            await ref.read(navisDatabaseProvider).confirmDamage(error) ==
                DamageVerdict.damaged) {
          return;
        }
        if (_passes(error) && _isCurrent(runEpoch)) {
          final next = _backOff();
          // The network may have dropped during the erase: no listener then
          // says so again.
          if (!_waitsForNetwork(allowMetered: allowMeteredBroadOverride)) {
            _waitFor(next.wait);
          }
        } else if (_isCurrent(runEpoch)) {
          state = const RequiredLibraryRebuildState(
            status: RequiredLibraryRebuildStatus.failed,
            failure: RequiredLibraryRebuildFailure.cacheResetFailed,
          );
        }
        return;
      }
      if (!_isCurrent(runEpoch)) return;
      _resetPrepared = true;
      if (_waitsForNetwork(allowMetered: allowMeteredBroadOverride)) return;
    }

    try {
      state = const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.syncing,
      );
      // A deletion held since the erase is approved first: without the
      // confirmation the run would only collect it all again and hold again.
      final confirmation = _reason == RequiredLibraryRebuildReason.initialLogin
          ? null
          : (await _heldDeletion(renewal: renewsCache))?.confirmation;
      if (!_isCurrent(runEpoch) ||
          state.status == RequiredLibraryRebuildStatus.cancelling) {
        return;
      }
      final librarySync = ref.read(librarySyncControllerProvider.notifier);
      final result = confirmation != null
          ? await librarySync.repairLibrary(
              allowMeteredBroadOverride: allowMeteredBroadOverride,
              confirmation: confirmation,
            )
          : await switch (_reason) {
              RequiredLibraryRebuildReason.initialLogin =>
                runInitialCatalogSync(
                  ref,
                  allowMeteredBroadOverride: allowMeteredBroadOverride,
                ),
              RequiredLibraryRebuildReason.cacheUpgrade =>
                librarySync.forceFullSync(
                  allowMeteredBroadOverride: allowMeteredBroadOverride,
                ),
              RequiredLibraryRebuildReason.manualCacheReset ||
              RequiredLibraryRebuildReason.playbackRecovery =>
                librarySync.resetCachesAndRebuildLibrary(
                  allowMeteredBroadOverride: allowMeteredBroadOverride,
                ),
            };
      if (!_isCurrent(runEpoch) ||
          state.status == RequiredLibraryRebuildStatus.cancelling) {
        return;
      }
      final usableIncompleteAlbums = isUsableIncompleteAlbumSyncRun(result);
      if ((_reason == RequiredLibraryRebuildReason.initialLogin
              ? isCompletedInitialSyncRun(result) || usableIncompleteAlbums
              : result.status == LibrarySyncStatus.succeeded ||
                    usableIncompleteAlbums) &&
          await _hasCommittedCatalog(result)) {
        if (!_isCurrent(runEpoch) ||
            state.status == RequiredLibraryRebuildStatus.cancelling) {
          return;
        }
        return await _complete(
          runEpoch,
          renewsCache: renewsCache,
          usableIncompleteAlbums: usableIncompleteAlbums,
        );
      }
      await _endUnfinished(
        runEpoch,
        result,
        renewsCache: renewsCache,
        confirmed: confirmation != null,
      );
    } on Object catch (error) {
      AppLogger.warning('Library rebuild failed: ${error.runtimeType}.');
      await _endUnfinished(
        runEpoch,
        null,
        renewsCache: renewsCache,
        thrown: error,
      );
    }
  }

  /// An error that goes away by waiting.
  static bool _passes(Object error) =>
      isDatabaseLockTimeout(error) || error is SyncLeaseLostException;

  /// Opens the app: stamps a renewal as done, or records the first setup.
  Future<void> _complete(
    int runEpoch, {
    required bool renewsCache,
    bool usableIncompleteAlbums = false,
  }) async {
    final librarySync = ref.read(librarySyncControllerProvider.notifier);
    if (renewsCache) {
      await ref
          .read(cacheSystemUpgradeServiceProvider)
          .markCurrentVersionAfterSuccessfulScan();
      if (!_isCurrent(runEpoch)) return;
      final cacheRenewalStillRequired = await ref.refresh(
        cacheSystemUpgradeNeededProvider.future,
      );
      if (!_isCurrent(runEpoch)) return;
      if (cacheRenewalStillRequired) {
        state = const RequiredLibraryRebuildState(
          status: RequiredLibraryRebuildStatus.failed,
          failure: RequiredLibraryRebuildFailure.cacheRenewalPending,
        );
        return;
      }
      librarySync.resumeAfterCacheRenewal();
    }
    // Nothing of this erase is left to guard, also for another server whose
    // generation could equal the recorded one.
    await ref
        .read(navisDatabaseProvider)
        .cacheSystemStateDao
        .clearVersion(id: CacheSystemStateDao.erasedGenerationId);
    if (!_isCurrent(runEpoch) ||
        state.status == RequiredLibraryRebuildStatus.cancelling) {
      return;
    }
    if (_reason == RequiredLibraryRebuildReason.initialLogin) {
      ref.invalidate(initialSyncRequiredProvider);
      // After a database repair this brings the downloads back; without
      // one it returns at once. An incomplete album sync adopts matches
      // only: a later catalog may still match the rest.
      unawaited(
        ref
            .read(downloadServiceProvider)
            .readoptAfterRepair(registerUnmatched: !usableIncompleteAlbums),
      );
    }
    if (usableIncompleteAlbums) {
      ref.read(initialSyncCompletionWarningProvider.notifier).show();
    }
    state = const RequiredLibraryRebuildState(
      status: RequiredLibraryRebuildStatus.complete,
    );
  }

  /// The deletion a sync holds back from the library this screen erased, or
  /// null. `committed`: a catalog was promoted since the erase. Otherwise only
  /// the rows the erase kept are live, and `confirmation` approves the removal.
  Future<({bool committed, HeldDeletionConfirmation? confirmation})?>
  _heldDeletion({required bool renewal}) async {
    final serverId = ref.read(serverConfigStateProvider).asData?.value?.id;
    if (serverId == null) return null;
    final database = ref.read(navisDatabaseProvider);
    final sync = await database.librarySyncDao.getOrCreateState(serverId);
    if (sync.candidateStatus != 'awaitingDeletionConfirmation') return null;
    final versions = database.cacheSystemStateDao;
    final erasedAt = await versions.getVersion(
      id: CacheSystemStateDao.erasedGenerationId,
    );
    // The current version proves a commit only for a renewal: a plain reset
    // leaves it as it was.
    final committed =
        (erasedAt != null && sync.currentGeneration > erasedAt) ||
        (renewal &&
            await versions.getVersion() ==
                await ref
                    .read(cacheSystemUpgradeServiceProvider)
                    .currentEpoch());
    final onlyKeptRows =
        !committed &&
        (erasedAt != null
            ? sync.currentGeneration == erasedAt
            // Erased by a build that did not record the generation.
            : await versions.getVersion(
                        id: CacheSystemStateDao.renewalStartedId,
                      ) !=
                      null &&
                  !await database.libraryDao.hasConfirmedAlbum(
                    serverId: serverId,
                  ));
    final generation = sync.candidateGeneration;
    final fingerprint = sync.deletionCandidateFingerprint;
    return (
      committed: committed,
      confirmation:
          onlyKeptRows &&
              generation != null &&
              fingerprint != null &&
              sync.deletionCandidateCount > 0
          ? HeldDeletionConfirmation(
              serverId: serverId,
              generation: generation,
              count: sync.deletionCandidateCount,
              fingerprint: fingerprint,
            )
          : null,
    );
  }

  /// Whether this rebuild erased the library and a catalog was committed since:
  /// it is done, whatever else the run met.
  Future<bool> _committedSinceErase() async {
    final serverId = ref.read(serverConfigStateProvider).asData?.value?.id;
    if (serverId == null) return false;
    final database = ref.read(navisDatabaseProvider);
    final versions = database.cacheSystemStateDao;
    switch (_reason) {
      case RequiredLibraryRebuildReason.initialLogin:
        return false;
      case RequiredLibraryRebuildReason.cacheUpgrade:
        final marker = await versions.getVersion(
          id: CacheSystemStateDao.renewalStartedId,
        );
        // Erased for an older version: the erase of this one is still due.
        if (marker == null || marker == 1 || !ref.mounted) return false;
        // Not the service's epoch: that one waits for a running sync.
        if (marker != await ref.read(libraryCacheEpochProvider.future)) {
          return false;
        }
      // The person asked for this erase: only one of this visit counts.
      case RequiredLibraryRebuildReason.manualCacheReset ||
          RequiredLibraryRebuildReason.playbackRecovery:
        if (!_resetPrepared) return false;
    }
    final erasedAt = await versions.getVersion(
      id: CacheSystemStateDao.erasedGenerationId,
    );
    if (erasedAt == null) return false;
    final sync = await database.librarySyncDao.getOrCreateState(serverId);
    return sync.currentGeneration > erasedAt;
  }

  /// The one place that decides what follows a run that did not complete: open
  /// the app, confirm a held deletion, wait and try again, or offer Retry.
  /// [result] is null when the run threw [thrown]. [confirmed]: the run
  /// approved a held deletion.
  Future<void> _endUnfinished(
    int runEpoch,
    LibrarySyncState? result, {
    required bool renewsCache,
    bool confirmed = false,
    Object? thrown,
  }) async {
    bool superseded() =>
        !_isCurrent(runEpoch) ||
        state.status == RequiredLibraryRebuildStatus.cancelling;
    // Before anything reads: a run that threw may outlive its screen.
    if (superseded()) return;
    final serverId = ref.read(serverConfigStateProvider).asData?.value?.id;
    // First setup erased nothing and keeps its Retry.
    final firstSetup = _reason == RequiredLibraryRebuildReason.initialLogin;
    var passing = false;
    var quickly = false;
    // The repair page owns a damaged database.
    if (!firstSetup &&
        serverId != null &&
        result?.planReason != databaseDamageDeferral.planReason) {
      // The same answer would be too large again.
      final overBudget = result?.failureCategory == 'responseBudget';
      // Lock timeouts, lost leases, lost connections, timeouts, 429, 5xx. A
      // cancel was not asked for here: signing out supersedes the run.
      passing = result == null
          ? _passes(thrown!)
          : result.planReason == 'leaseHeld' ||
                result.needsBusyRetry ||
                result.databaseLocked ||
                result.status == LibrarySyncStatus.cancelled ||
                (result.status == LibrarySyncStatus.deferred && !overBudget) ||
                (result.status == LibrarySyncStatus.failed &&
                    result.failureCategory == 'transport');
      if ((passing || result?.status == LibrarySyncStatus.partial) &&
          await _committedSinceErase()) {
        if (superseded()) return;
        // A deletion it holds stays: Settings > Sync shows it.
        return await _complete(runEpoch, renewsCache: renewsCache);
      }
      if (superseded()) return;
      if (result != null &&
          result.status != LibrarySyncStatus.failed &&
          !overBudget) {
        final candidate =
            (await ref
                    .read(navisDatabaseProvider)
                    .librarySyncDao
                    .getOrCreateState(serverId))
                .candidateStatus;
        if (superseded()) return;
        if (candidate == 'awaitingDeletionConfirmation') {
          final held = await _heldDeletion(renewal: renewsCache);
          if (superseded()) return;
          if (held != null && held.committed) {
            return await _complete(runEpoch, renewsCache: renewsCache);
          }
          if (held?.confirmation != null) {
            // At once for a new hold. A run that approved one and still holds
            // (a scan, or more to remove) waits.
            if (!confirmed && result.status != LibrarySyncStatus.deferred) {
              return await _run();
            }
            passing = true;
          }
        } else if (candidate == 'collecting' &&
            (result.status == LibrarySyncStatus.succeeded ||
                result.status == LibrarySyncStatus.partial)) {
          // A running scan takes its time; a quiet server without scan status
          // only needs to be asked again.
          final scanning =
              await ref.read(librarySyncEngineProvider)?.isServerScanning() ??
              false;
          if (superseded()) return;
          passing = true;
          quickly = !scanning;
        }
      }
    }
    // Recorded first: a server that stops answering here must not forget it.
    final next = firstSetup
        ? null
        : _backOff(quickly: quickly, askedFor: result?.serverRetryAt);
    // A failure without a server is not the rebuild's: its return starts again.
    if (_waitsForNetwork(allowMetered: _allowMetered)) return;
    // A server with one address stays `online` until something asks it.
    final answered = await _serverAnswers();
    if (superseded()) return;
    if (!answered) {
      state = const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.waitingForNetwork,
      );
    } else if (passing && next != null) {
      // The network may have changed during that check: no listener then
      // says so again.
      if (!_waitsForNetwork(allowMetered: _allowMetered)) {
        _waitFor(next.wait, quick: next.quick);
      }
    } else {
      state = RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.failed,
        failure: RequiredLibraryRebuildFailure.incomplete,
        errorMessage: result == null || result.isSilentFailure
            ? null
            : result.errorMessage,
      );
    }
  }

  /// The erase of a due cache upgrade, once per epoch. The first one needs a
  /// server that runs no library scan, and the sync lease. Without them the
  /// whole old library stays in use and the gate brings the renewal up later.
  /// Whether the rebuild goes on.
  Future<bool> _eraseForUpgrade(
    int runEpoch, {
    required bool allowMetered,
  }) async {
    bool superseded() =>
        !_isCurrent(runEpoch) || _waitsForNetwork(allowMetered: allowMetered);
    final service = ref.read(cacheSystemUpgradeServiceProvider);
    final versions = ref.read(navisDatabaseProvider).cacheSystemStateDao;
    Future<int?> erasedFor() =>
        versions.getVersion(id: CacheSystemStateDao.renewalStartedId);

    // Read before the lease: it waits for a running sync, which may want it.
    final epoch = await service.currentEpoch();
    if (!_isCurrent(runEpoch)) return false;
    var goOn = false;
    final marker = await erasedFor();
    if (epoch != null && marker == epoch) return true;
    var refused = false;
    final engine = ref.read(librarySyncEngineProvider);
    // A half-erased library has nothing left that is worth a scan's end.
    if (epoch != null &&
        engine != null &&
        (marker != null || !await engine.isServerScanning())) {
      if (superseded()) return false;
      refused = !await engine.withSyncLease(() async {
        // Another window may have finished this renewal: keep its library.
        if (await versions.getVersion() != epoch) {
          // The route may be gone (this run outlives it), or the gate may
          // have opened the app meanwhile. Unfenced: what a read or a state
          // change builds must outlive the lease.
          final erase = SyncWriteFence.outside(() {
            if (superseded() || ref.read(cacheUpgradeGateProvider) != true) {
              return false;
            }
            state = const RequiredLibraryRebuildState(
              status: RequiredLibraryRebuildStatus.clearingCache,
            );
            return true;
          });
          if (!erase) return;
          await service.resetRecoverableCache(epoch);
        }
        goOn = true;
      });
    }
    if (goOn) return true;
    if (superseded()) return false;
    // Read again: another window's erase does not reach the gate's stream.
    final nothingErased = await erasedFor() == null;
    if (!_isCurrent(runEpoch)) return false;
    if (nothingErased) {
      ref.read(cacheUpgradeGateProvider.notifier).openOldLibraryForNow();
      state = const RequiredLibraryRebuildState();
    } else if (refused) {
      // The library is already erased: only the rebuild brings one back.
      final next = _backOff();
      if (!_waitsForNetwork(allowMetered: allowMetered)) _waitFor(next.wait);
    } else {
      state = const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.failed,
        failure: RequiredLibraryRebuildFailure.incomplete,
      );
    }
    return false;
  }

  /// The erase of a reset the person asked for: at once, but under the sync
  /// lease, so a worker that passed its own check before cannot write into the
  /// empty library. Without the lease nothing is erased and it is tried again.
  /// Whether the rebuild goes on.
  Future<bool> _eraseForReset(
    int runEpoch, {
    required bool renewsCache,
    required bool allowMetered,
  }) async {
    bool superseded() =>
        !_isCurrent(runEpoch) || _waitsForNetwork(allowMetered: allowMetered);
    // All read before the lease: the epoch waits for a running sync, which may
    // want it, and a provider first built inside would keep the fence.
    final service = ref.read(cacheSystemUpgradeServiceProvider);
    final reset = ref.read(libraryCacheResetServiceProvider);
    final epoch = renewsCache ? await service.currentEpoch() : null;
    // Signing out stays possible while this waits: erase nothing then.
    if (superseded()) return false;
    if (renewsCache && epoch == null) throw StateError('No cache epoch.');
    // No engine means no client: handled like a refused lease.
    final engine = ref.read(librarySyncEngineProvider);
    var erased = false;
    await engine?.withSyncLease(() async {
      final erase = SyncWriteFence.outside(() {
        if (superseded()) return false;
        state = const RequiredLibraryRebuildState(
          status: RequiredLibraryRebuildStatus.clearingCache,
        );
        return true;
      });
      if (!erase) return;
      if (epoch != null) {
        await service.resetRecoverableCache(epoch);
      } else {
        await reset.reset();
      }
      erased = true;
      // Recorded here: releasing the lease can still throw, and the next try
      // must not erase again. A new visit starts over.
      if (_isCurrent(runEpoch)) _resetPrepared = true;
    });
    if (erased) return true;
    // Outside the lease: a timer made inside would keep its fence.
    if (!superseded()) _waitFor(_backOff().wait);
    return false;
  }

  /// Publishes what the rebuild waits for, if anything; the listeners in
  /// [build] or the screen's buttons start it again.
  bool _waitsForNetwork({required bool allowMetered}) {
    final server = ref.read(serverReachabilityControllerProvider).status;
    final policy = ref.read(syncNetworkPolicyProvider);
    final RequiredLibraryRebuildStatus wait;
    if (server == ServerReachabilityStatus.offline || policy.isOffline) {
      wait = RequiredLibraryRebuildStatus.waitingForNetwork;
    } else if (server == ServerReachabilityStatus.checking) {
      wait = RequiredLibraryRebuildStatus.checkingNetwork;
    } else if (policy.isMetered && !allowMetered) {
      wait = RequiredLibraryRebuildStatus.waitingForMobileConsent;
    } else {
      return false;
    }
    state = RequiredLibraryRebuildState(status: wait);
    return true;
  }

  /// Whether the server answers a check now. Its `online` status alone is a
  /// memory: nothing asks an online server again until something fails.
  Future<bool> _serverAnswers() async {
    // Started by the listener while an answer is being published, that check
    // still counts as running and would be joined instead of a new one.
    await Future<void>.value();
    if (!ref.mounted) return false;
    DateTime? lastAnswer() =>
        ref.read(serverReachabilityControllerProvider).lastOnlineAt;
    final before = lastAnswer();
    try {
      // Longer than the first-answer wait: a slow server still gets its
      // rebuild, a silent one does not hold the screen.
      await ref
          .read(serverReachabilityControllerProvider.notifier)
          .retryNow()
          .timeout(ref.read(cacheUpgradeServerWaitProvider) * 3);
    } on TimeoutException {
      return false;
    }
    return ref.mounted && lastAnswer() != before;
  }

  Future<bool> _hasCommittedCatalog(LibrarySyncState result) async {
    final serverId = ref.read(serverConfigStateProvider).asData?.value?.id;
    if (serverId == null) return false;
    final database = ref.read(navisDatabaseProvider);
    final persisted = await database.librarySyncDao.getOrCreateState(serverId);
    if (_reason == RequiredLibraryRebuildReason.initialLogin) {
      return await recordInitialCatalogReadiness(
        database: database,
        serverId: serverId,
        result: result,
        syncModelVersion: ref.read(requiredLibrarySyncModelVersionProvider),
        cacheEpoch: await ref.read(libraryCacheEpochProvider.future),
      );
    }
    if (persisted.currentGeneration <= 0 ||
        persisted.candidateGeneration != null ||
        persisted.candidateStatus != null) {
      return false;
    }
    return !isUsableIncompleteAlbumSyncRun(result) ||
        await database.libraryDao.countPendingHydrationAlbums(
              serverId: serverId,
            ) ==
            result.pendingHydrationCount;
  }

  Future<void> cancelAndSignOut() async {
    if (state.status == RequiredLibraryRebuildStatus.cancelling) return;
    // Signing out replaces this route while the teardown is still running.
    final link = ref.keepAlive();
    try {
      state = const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.cancelling,
      );
      _epoch += 1;
      _cancelRetry();
      await ref.read(signOutServiceProvider).signOut(wipeLocalData: false);
      if (!ref.mounted) return;
      await ref.read(serverConfigProvider.notifier).refresh();
      if (!ref.mounted) return;
      ref.invalidate(initialSyncRequiredProvider);
      // A completed sign-out has already reset this controller for the next
      // session. Sign-out steps fail softly, so a session can survive it;
      // offer retry rather than leaving the screen in `cancelling`.
      if (state.status == RequiredLibraryRebuildStatus.cancelling) {
        state = const RequiredLibraryRebuildState(
          status: RequiredLibraryRebuildStatus.failed,
          failure: RequiredLibraryRebuildFailure.signOutFailed,
        );
      }
    } finally {
      link.close();
    }
  }
}
