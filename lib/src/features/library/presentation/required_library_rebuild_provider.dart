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
import 'package:navis/src/features/library/domain/library_sync_state.dart';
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
  });

  final RequiredLibraryRebuildStatus status;
  final RequiredLibraryRebuildFailure? failure;

  /// The server's or sync engine's own explanation of a failure, when it gave
  /// one; shown under the screen's status.
  final String? errorMessage;
}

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
    if (session != null) unawaited(Future<void>.microtask(start));
    return const RequiredLibraryRebuildState();
  }

  Future<void> start() => _start(allowMeteredBroadOverride: false);

  Future<void> retry() => _start(allowMeteredBroadOverride: false);

  Future<void> startUsingMobileData() =>
      _start(allowMeteredBroadOverride: true);

  Future<void> _start({required bool allowMeteredBroadOverride}) {
    // The build microtask and network listeners can fire after the route
    // closed and the controller was disposed, or while signed out.
    if (!ref.mounted ||
        ref.read(serverConfigStateProvider).asData?.value == null) {
      return Future<void>.value();
    }
    final inFlight = _inFlight;
    if (inFlight != null && _inFlightEpoch == _epoch) return inFlight;
    final link = ref.keepAlive();
    _inFlightEpoch = _epoch;
    late final Future<void> run;
    run = _run(allowMeteredBroadOverride: allowMeteredBroadOverride)
        .whenComplete(() {
          if (identical(_inFlight, run)) _inFlight = null;
          link.close();
        });
    return _inFlight = run;
  }

  /// Whether a run may still publish state: the controller is mounted and no
  /// cancellation or session change superseded the run.
  bool _isCurrent(int runEpoch) => ref.mounted && runEpoch == _epoch;

  Future<void> _run({required bool allowMeteredBroadOverride}) async {
    final runEpoch = _epoch;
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
        if (_isCurrent(runEpoch)) {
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
      final librarySync = ref.read(librarySyncControllerProvider.notifier);
      final result = await switch (_reason) {
        RequiredLibraryRebuildReason.initialLogin => runInitialCatalogSync(
          ref,
          allowMeteredBroadOverride: allowMeteredBroadOverride,
        ),
        RequiredLibraryRebuildReason.cacheUpgrade => librarySync.forceFullSync(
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
        return;
      }
      if (!_isCurrent(runEpoch)) return;
      state = RequiredLibraryRebuildState(
        status: RequiredLibraryRebuildStatus.failed,
        failure: RequiredLibraryRebuildFailure.incomplete,
        errorMessage: result.isSilentFailure ? null : result.errorMessage,
      );
    } on Object catch (error) {
      AppLogger.warning('Library rebuild failed: ${error.runtimeType}.');
      if (_isCurrent(runEpoch) &&
          state.status != RequiredLibraryRebuildStatus.cancelling) {
        state = const RequiredLibraryRebuildState(
          status: RequiredLibraryRebuildStatus.failed,
          failure: RequiredLibraryRebuildFailure.incomplete,
        );
      }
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
    final engine = ref.read(librarySyncEngineProvider);
    // A half-erased library has nothing left that is worth a scan's end.
    if (epoch != null &&
        engine != null &&
        (marker != null || !await engine.isServerScanning())) {
      if (superseded()) return false;
      await engine.withSyncLease(() async {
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
