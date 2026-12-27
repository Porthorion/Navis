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

  /// What lasts for one visit: the mobile-data consent and the retry ladder.
  bool _allowMetered = false;
  Timer? _retryTimer;
  int _retries = 0;
  int _quickRetries = 0;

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
    ref.onDispose(_cancelRetry);
    ref.listen<ServerReachabilityState>(serverReachabilityControllerProvider, (
      _,
      next,
    ) {
      if ((state.status == RequiredLibraryRebuildStatus.waitingForNetwork &&
              next.status == ServerReachabilityStatus.online) ||
          (state.status == RequiredLibraryRebuildStatus.checkingNetwork &&
              next.status != ServerReachabilityStatus.checking)) {
        unawaited(start());
      }
    });
    ref.listen<SyncNetworkPolicy>(syncNetworkPolicyProvider, (_, next) {
      if ((state.status == RequiredLibraryRebuildStatus.waitingForNetwork &&
              !next.isOffline) ||
          state.status == RequiredLibraryRebuildStatus.checkingNetwork) {
        unawaited(start());
      }
      if (state.status ==
              RequiredLibraryRebuildStatus.waitingForMobileConsent &&
          !next.isMetered) {
        unawaited(start());
      }
    });
    // Android delays the timers of a hidden app: coming back runs a waiting
    // retry at once.
    ref.listen<bool>(librarySyncForegroundProvider, (previous, next) {
      if (previous == false && next && (_retryTimer?.isActive ?? false)) {
        unawaited(start());
      }
    });
    if (session != null) unawaited(Future<void>.microtask(start));
    return const RequiredLibraryRebuildState();
  }

  Future<void> retry() => start();

  Future<void> startUsingMobileData() {
    _allowMetered = true;
    return start();
  }

  void _cancelRetry() => _retryTimer?.cancel();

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
    run = _run().whenComplete(() {
      if (identical(_inFlight, run)) _inFlight = null;
      link.close();
    });
    return _inFlight = run;
  }

  /// Whether a run may still publish state: the controller is mounted and no
  /// cancellation or session change superseded the run.
  bool _isCurrent(int runEpoch) => ref.mounted && runEpoch == _epoch;

  Future<void> _run() async {
    final runEpoch = _epoch;
    final allowMeteredBroadOverride = _allowMetered;
    // Nothing is erased before the server has answered and may be used.
    if (_waitsForNetwork(allowMetered: allowMeteredBroadOverride)) return;
    final renewsCache =
        _reason == RequiredLibraryRebuildReason.cacheUpgrade ||
        (_reason != RequiredLibraryRebuildReason.initialLogin &&
            ref.read(cacheSystemUpgradeRequiredProvider) == true);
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
        } else {
          // A reset the person asked for erases at once.
          state = const RequiredLibraryRebuildState(
            status: RequiredLibraryRebuildStatus.clearingCache,
          );
          if (renewsCache) {
            final service = ref.read(cacheSystemUpgradeServiceProvider);
            final epoch = await service.currentEpoch();
            // Signing out stays possible while this waits: erase nothing then.
            if (!_isCurrent(runEpoch) ||
                _waitsForNetwork(allowMetered: allowMeteredBroadOverride)) {
              return;
            }
            if (epoch == null) throw StateError('No cache epoch.');
            await service.resetRecoverableCache(epoch);
          } else {
            await ref.read(libraryCacheResetServiceProvider).reset();
          }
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
        if (_passes(error)) {
          _retryLater(runEpoch);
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
      await _fail(
        runEpoch,
        null,
        passing:
            _reason != RequiredLibraryRebuildReason.initialLogin &&
            _passes(error),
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
  /// null. [committed]: a catalog was promoted since the erase. Otherwise only
  /// the rows the erase kept are live, and [confirmation] approves the removal.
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
                  !await database.libraryDao.hasConfirmedAlbum());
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

  /// A run that committed no catalog. What time can fix keeps the screen busy;
  /// a real error offers Retry. [confirmed]: the run approved a held deletion.
  Future<void> _endUnfinished(
    int runEpoch,
    LibrarySyncState result, {
    required bool renewsCache,
    required bool confirmed,
  }) async {
    bool superseded() =>
        !_isCurrent(runEpoch) ||
        state.status == RequiredLibraryRebuildStatus.cancelling;
    final serverId = ref.read(serverConfigStateProvider).asData?.value?.id;
    if (superseded()) return;
    if (serverId == null) return await _fail(runEpoch, result.errorMessage);
    var passing = false;
    // The repair page owns a damaged database. First setup erased nothing and
    // keeps its Retry.
    if (result.planReason != databaseDamageDeferral.planReason &&
        _reason != RequiredLibraryRebuildReason.initialLogin) {
      if (_waitsForNetwork(allowMetered: _allowMetered)) return;
      // Signing out and a new session supersede the run, so a cancel that
      // gets here was not asked for on this screen (a lost lease, mostly).
      if (result.planReason == 'leaseHeld' ||
          result.needsBusyRetry ||
          result.status == LibrarySyncStatus.cancelled) {
        return _retryLater(runEpoch);
      }
      final candidate =
          (await ref
                  .read(navisDatabaseProvider)
                  .librarySyncDao
                  .getOrCreateState(serverId))
              .candidateStatus;
      if (superseded()) return;
      // The same answer would be too large again.
      final overBudget = result.failureCategory == 'responseBudget';
      if (result.status != LibrarySyncStatus.failed &&
          !overBudget &&
          candidate == 'awaitingDeletionConfirmation') {
        final held = await _heldDeletion(renewal: renewsCache);
        if (superseded()) return;
        if (held != null && held.committed) {
          // The hold stays: Settings > Sync shows it.
          return await _complete(runEpoch, renewsCache: renewsCache);
        }
        if (held?.confirmation != null) {
          // At once for a new hold. A run that approved one and still holds
          // (a scan, or more to remove) waits for the timer.
          if (!confirmed && result.status != LibrarySyncStatus.deferred) {
            return await _run();
          }
          return _retryLater(runEpoch);
        }
      } else if (result.status == LibrarySyncStatus.deferred && !overBudget) {
        return _retryLater(runEpoch);
      } else if ((result.status == LibrarySyncStatus.succeeded ||
              result.status == LibrarySyncStatus.partial) &&
          candidate == 'collecting') {
        // A running scan takes its time; a quiet server without scan status
        // only needs to be asked again.
        final scanning =
            await ref.read(librarySyncEngineProvider)?.isServerScanning() ??
            false;
        if (superseded()) return;
        return _retryLater(runEpoch, quickly: !scanning);
      }
      // Timeouts, lost connections, 429 and 5xx.
      passing =
          result.status == LibrarySyncStatus.failed &&
          result.failureCategory == 'transport';
    }
    await _fail(
      runEpoch,
      result.isSilentFailure ? null : result.errorMessage,
      passing: passing,
      notBefore: result.serverRetryAt,
    );
  }

  /// A failure without a server is not the rebuild's: its return starts again.
  /// A [passing] one with an answering server retries by itself.
  Future<void> _fail(
    int runEpoch,
    String? errorMessage, {
    bool passing = false,
    DateTime? notBefore,
  }) async {
    bool superseded() =>
        !_isCurrent(runEpoch) ||
        state.status == RequiredLibraryRebuildStatus.cancelling;
    if (superseded() || _waitsForNetwork(allowMetered: _allowMetered)) return;
    // A server with one address stays `online` until something asks it.
    final answered = await _serverAnswers();
    if (superseded()) return;
    if (answered && passing) {
      return _retryLater(runEpoch, notBefore: notBefore);
    }
    state = answered
        ? RequiredLibraryRebuildState(
            status: RequiredLibraryRebuildStatus.failed,
            failure: RequiredLibraryRebuildFailure.incomplete,
            errorMessage: errorMessage,
          )
        : const RequiredLibraryRebuildState(
            status: RequiredLibraryRebuildStatus.waitingForNetwork,
          );
  }

  /// Keeps the screen busy and starts again by itself, no earlier than
  /// [notBefore] (the server's Retry-After).
  void _retryLater(int runEpoch, {bool quickly = false, DateTime? notBefore}) {
    if (!_isCurrent(runEpoch)) return;
    Duration wait;
    if (quickly && _quickRetries < librarySyncScanDeferralCap - 1) {
      wait = _quickRetryDelay * (1 << _quickRetries++);
    } else {
      final doubled = databaseBusyRetryDelay * (1 << _retries);
      if (doubled < _maxRetryDelay) _retries++;
      wait = doubled < _maxRetryDelay ? doubled : _maxRetryDelay;
    }
    final asked = notBefore?.difference(DateTime.now());
    if (asked != null && asked > wait) wait = asked;
    state = const RequiredLibraryRebuildState(
      status: RequiredLibraryRebuildStatus.syncing,
      retryPending: true,
    );
    _cancelRetry();
    _retryTimer = Timer(wait, () => unawaited(start()));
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
      _retryLater(runEpoch);
    } else {
      state = const RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.failed,
        failure: RequiredLibraryRebuildFailure.incomplete,
      );
    }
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
