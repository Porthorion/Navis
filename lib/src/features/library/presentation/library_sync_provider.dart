import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/utils/latest_value_throttle.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/database_repair/database_repair_provider.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/presentation/active_server_address_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/data/adaptive_library_sync_coordinator.dart';
import 'package:navis/src/features/library/data/android_background_sync.dart';
import 'package:navis/src/features/library/data/library_sync_execution_bootstrap.dart';
import 'package:navis/src/features/library/data/song_identity_cache_epoch.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/presentation/update_pull_check.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/utils/notifications/library_sync_notifier.dart';
import 'package:navis/src/utils/notifications/notification_localizations.dart';
import 'package:navis/src/utils/run_outside_widget_build.dart';
import 'package:navis/src/utils/sync_diagnostics_overrides.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild.dart';
import 'package:navis/src/features/library/presentation/required_library_rebuild_provider.dart';

export 'package:navis/src/features/library/domain/library_sync_state.dart'
    show currentLibrarySyncModelVersion;

/// Sync interval in minutes from user settings (0 = manual only).
/// The staleness window uses this interval with a small tolerance so that
/// periodic ticks actually trigger a sync rather than being skipped.
final syncIntervalMinutesProvider = Provider<int>((ref) {
  // `value`, not `asData`: a later read error keeps the last loaded interval.
  final settings =
      ref.watch(appSettingsProvider).value ?? const AppSettingsModel.defaults();
  return settings.syncIntervalMinutes;
});

final syncIntervalDurationProvider = Provider<Duration?>((ref) {
  final minutes = ref.watch(syncIntervalMinutesProvider);
  if (minutes <= 0) {
    return null;
  }
  return Duration(minutes: minutes);
});

/// One value, so that the first load is told apart from a change by the user.
final _loadedSyncIntervalProvider = Provider<({bool loaded, int minutes})>(
  (ref) => (
    loaded: ref.watch(appSettingsProvider.select((s) => s.hasValue)),
    minutes: ref.watch(syncIntervalMinutesProvider),
  ),
);

/// Durable, server-scoped mutation evidence for Sync Settings.
///
/// This deliberately reads the operation ledger directly instead of keeping a
/// second in-memory history in the controller: a successful promotion must
/// remain explainable across navigation and process restarts.
final librarySyncOperationLedgerProvider =
    StreamProvider<List<LibrarySyncOperationLedgerTableData>>((ref) {
      final serverId = ref.watch(
        serverConfigStateProvider.select((config) => config.asData?.value?.id),
      );
      if (serverId == null) {
        return Stream<List<LibrarySyncOperationLedgerTableData>>.value(
          const <LibrarySyncOperationLedgerTableData>[],
        );
      }
      return ref
          .watch(navisDatabaseProvider)
          .librarySyncDao
          .watchRecentOperationLedgerEntries(serverId);
    });

final librarySyncNotifierProvider = Provider<SystemLibrarySyncNotifier>((ref) {
  return SystemLibrarySyncNotifier(
    readLocalizations: () =>
        resolveNotificationLocalizations(ref.read(appLocaleProvider)),
  );
});

final androidBackgroundSyncAvailableProvider = Provider<bool>((ref) {
  return AndroidBackgroundSyncScheduler.isSupported;
});

final androidBackgroundSyncReconcilerProvider =
    Provider<AndroidBackgroundSyncReconciler>((ref) {
      return AndroidBackgroundSyncReconciler(
        database: ref.watch(navisDatabaseProvider),
        scheduler: AndroidBackgroundSyncScheduler(),
      );
    });

/// Durable redacted native scheduler state for Sync Settings and diagnostics.
final androidBackgroundSyncStatusProvider =
    StreamProvider<LibrarySyncStateTableData?>((ref) {
      final serverId = ref.watch(
        serverConfigStateProvider.select((config) => config.asData?.value?.id),
      );
      if (serverId == null) {
        return Stream<LibrarySyncStateTableData?>.value(null);
      }
      return ref
          .watch(navisDatabaseProvider)
          .librarySyncDao
          .watchState(serverId);
    });

/// Enabled by default for release. A build can still set this to false for an
/// immediate rollback; reconciliation then cancels native work durably.
const bool _enableAndroidBackgroundSync = bool.fromEnvironment(
  'NAVIS_ENABLE_ANDROID_BACKGROUND_SYNC',
  defaultValue: true,
);

class LibrarySyncForegroundController extends Notifier<bool> {
  @override
  bool build() => true;

  // Keep the existing method and callback call contract for callers.
  // ignore: use_setters_to_change_properties, avoid_positional_boolean_parameters
  void setForeground(bool value) {
    state = value;
  }
}

/// Whether sync counts the app as foreground in [state] (null: not yet
/// reported, so foreground). Foreground means the user can see the app: on
/// desktop `inactive` is a visible but unfocused window, so only `hidden`,
/// `paused` and `detached` background it. On mobile `inactive` is the app
/// switcher or the notification shade and backgrounds it.
bool librarySyncForegroundFor(
  AppLifecycleState? state, {
  required bool desktop,
}) =>
    state == null ||
    state == AppLifecycleState.resumed ||
    (desktop && state == AppLifecycleState.inactive);

final librarySyncForegroundProvider =
    NotifierProvider<LibrarySyncForegroundController, bool>(
      LibrarySyncForegroundController.new,
    );

/// Counts the returns to a desktop window that only lost focus: no change of
/// [librarySyncForegroundProvider], but the user was elsewhere.
final desktopWindowReturnProvider =
    NotifierProvider<DesktopWindowReturnCount, int>(
      DesktopWindowReturnCount.new,
    );

class DesktopWindowReturnCount extends Notifier<int> {
  @override
  int build() => 0;

  void count() => state++;
}

final requiredLibrarySyncModelVersionProvider = Provider<String?>((ref) {
  return currentLibrarySyncModelVersion;
});

const bool _syncDiagnosticsEnabled = bool.fromEnvironment(
  'NAVIS_SYNC_DIAGNOSTICS',
  defaultValue: false,
);

final librarySyncEngineProvider = Provider<LibrarySyncEngine?>((ref) {
  // Only the session (server, account, credentials) replaces the engine. An
  // address or network switch rebuilds the API client but must not retire a
  // running sync: the engine reads the live client at each request instead.
  final identity = ref.watch(
    subsonicApiProvider.select((api) => api?.connectionIdentity),
  );
  if (identity == null) {
    return null;
  }

  final database = ref.watch(navisDatabaseProvider);
  final repository = ref.watch(serverConfigRepositoryProvider);
  final staleAfter = syncStaleAfterForInterval(
    ref.watch(syncIntervalMinutesProvider),
  );
  // Read policy from the live root container at call time; do not watch network
  // providers here so a connectivity change cannot dispose an in-flight
  // coordinator. Reads through this provider's Ref are cached after the first
  // lookup, which can otherwise leave a long-lived engine on the old network
  // policy after reconnect.
  SyncNetworkPolicy readPolicy() {
    if (!ref.mounted) {
      return resolveSyncNetworkPolicy(
        networkType: NetworkType.other,
        nativeMetered: null,
        backgroundSyncUnmeteredOnly: true,
      );
    }
    return ref.container.read(syncNetworkPolicyProvider);
  }

  final coordinator = LibrarySyncExecutionBootstrap.createCoordinator(
    // Through the container: this provider watches the client's identity only,
    // and a retired engine (other session) must not borrow the new session's
    // client.
    readClient: () =>
        ref.mounted ? ref.container.read(subsonicApiProvider) : null,
    database: database,
    serverConfigRepository: repository,
    staleAfter: staleAfter,
    initialNetworkType: ref.read(networkTypeProvider),
    readNetworkType: () => ref.mounted
        ? ref.container.read(networkTypeProvider)
        : NetworkType.other,
    readSyncNetworkPolicy: readPolicy,
    readMeteredResponseBudgetBytes: _syncDiagnosticsEnabled
        ? () {
            if (!ref.mounted) {
              return null;
            }
            return ref
                .read(syncDiagnosticsOverridesProvider)
                .meteredBudgetBytes;
          }
        : null,
    onBeforeSongIdentityRemap: (aliases) async {
      if (!ref.mounted) {
        return;
      }
      SongIdentityCacheEpoch.invalidate();
      await ref.read(audioHandlerProvider)?.applySongIdentityAliases(aliases);
    },
    // The app's serialized relink, shared with the queue and downloads.
    relinkExternalCopies: (ids) => ref.mounted
        ? ref.read(relinkExternalCopiesProvider)(ids)
        : Future.value(const <String, String>{}),
    readActiveSongId: () {
      if (!ref.mounted) {
        return null;
      }
      return ref.read(audioHandlerProvider)?.snapshot.currentSongId;
    },
    readProtectedSongIds: () {
      if (!ref.mounted) {
        return const <String>{};
      }
      final snapshot = ref.read(audioHandlerProvider)?.snapshot;
      if (snapshot == null) {
        return const <String>{};
      }
      return <String>{
        ...snapshot.queueSongIds,
        if (snapshot.currentSongId != null) snapshot.currentSongId!,
      };
    },
    readHasActivePlayback: () {
      if (!ref.mounted) {
        return false;
      }
      return ref.read(audioHandlerProvider)?.snapshot.defersBackgroundSync ??
          false;
    },
    readIsForeground: () {
      if (!ref.mounted) {
        return true;
      }
      return ref.read(librarySyncForegroundProvider);
    },
    // Keep lease contention observable but bounded in the disposable runtime
    // diagnostic. Production retains its ten-minute, one-minute-heartbeat
    // cross-engine lease.
    executionLeaseTtl: _syncDiagnosticsEnabled
        ? Duration(
            seconds: const int.fromEnvironment(
              'NAVIS_SYNC_DIAGNOSTICS_LEASE_SECONDS',
              defaultValue: 6,
            ).clamp(1, 600),
          )
        : null,
    executionLeaseHeartbeatInterval: _syncDiagnosticsEnabled
        ? const Duration(seconds: 1)
        : null,
  );
  coordinator.onWorkerHoldsLease = () {
    if (!ref.mounted) return;
    unawaited(
      ref.container
          .read(librarySyncControllerProvider.notifier)
          .watchWorkerForPlaylistLoads(),
    );
  };
  ref.onDispose(coordinator.stopPlaylistLoads);
  return coordinator;
});

/// What a sync request reports when the controller was disposed or cancelled
/// before it could start.
LibrarySyncState _cancelledState() => LibrarySyncState(
  status: LibrarySyncStatus.cancelled,
  stage: LibrarySyncStage.completed,
  completedAt: DateTime.now(),
);

final librarySyncControllerProvider =
    NotifierProvider<LibrarySyncController, LibrarySyncState>(
      LibrarySyncController.new,
    );

/// Longest a manual sync waits for the home-address check before it starts on
/// whatever address is active.
final librarySyncHomeCheckCapProvider = Provider<Duration>(
  (_) => const Duration(seconds: 3),
);

/// After a manual-sync home check that stayed outside, further manual syncs
/// skip the check for this long (a person who taps "Sync now" repeatedly on
/// a network without home must not wait the cap every time).
final librarySyncHomeCheckCooldownProvider = Provider<Duration>(
  (_) => const Duration(seconds: 30),
);

/// Longest a pull to refresh waits for the sync to report running or failed.
@visibleForTesting
const Duration librarySyncPullStartTimeout = Duration(milliseconds: 800);

/// Starts a library sync for a pull to refresh without waiting for it to
/// finish, so the pull spinner retracts quickly while the sync ring shows
/// the progress. Returns once the controller reports running or failed, or
/// after [librarySyncPullStartTimeout]. A sync failure is logged here and
/// shown by the failed card, never thrown into the refresh indicator.
Future<void> triggerLibrarySyncFromPull(WidgetRef ref) async {
  checkForUpdatesFromPull(ref, showNotice: true);
  final started = Completer<void>();
  bool reported(LibrarySyncState state) =>
      state.isRunning || state.status == LibrarySyncStatus.failed;
  unawaited(
    ref
        .read(librarySyncControllerProvider.notifier)
        .syncNow()
        .then<void>(
          (_) {},
          onError: (Object error, StackTrace stackTrace) => AppLogger.error(
            'Pull-to-refresh library sync failed',
            error,
            stackTrace,
          ),
        )
        .whenComplete(() {
          if (!started.isCompleted) started.complete();
        }),
  );
  if (reported(ref.read(librarySyncControllerProvider))) return;
  final subscription = ref.listenManual<LibrarySyncState>(
    librarySyncControllerProvider,
    (_, next) {
      if (reported(next) && !started.isCompleted) started.complete();
    },
  );
  try {
    await started.future.timeout(librarySyncPullStartTimeout, onTimeout: () {});
  } finally {
    subscription.close();
  }
}

/// Minimum interval between count-only sync progress publications.
@visibleForTesting
const Duration librarySyncProgressPublishInterval = Duration(milliseconds: 250);

class LibrarySyncController extends Notifier<LibrarySyncState> {
  final _configGate = DeferredListenerGate();
  bool _startupSyncSuppressed = false;

  /// An automatic pass stood down for a cache renewal or a reset screen; it
  /// runs afterwards.
  bool _heldForCacheRenewal = false;

  /// A keep-data sign-in asked for one immediate Check for updates. Memory
  /// only: an app restart never sets it and so keeps the saved deadline.
  bool _catchUpAfterSignIn = false;
  int _startupSyncEpoch = 0;

  /// Bumped on every session change (sign-out and every new session). A run
  /// or tail that started in an earlier session compares it before writing:
  /// sign-out abandons a slow cancel, so such work can finish after the next
  /// session began. Unlike [_startupSyncEpoch], a cancel within a session
  /// never bumps it.
  int _sessionGeneration = 0;
  int _cancellationGeneration = 0;
  Future<LibrarySyncState>? _activeCatalogSync;
  int? _activeCatalogSyncPriority;
  Future<LibrarySyncState>? _activeAutomaticCheck;
  final Map<String, Future<LibrarySyncState>> _activeTargetSyncs =
      <String, Future<LibrarySyncState>>{};
  Future<void>? _startupSyncTask;
  bool _retryStartupWhenEngineReady = false;

  /// The [_startupSyncEpoch] of the running startup pass while it has not
  /// started its check; null once it has.
  int? _waitingStartupEpoch;
  String? _startupSyncDoneFingerprint;
  String? _capabilityRecheckFingerprint;

  /// A busy retry time whose persisting failed. It stands in for the (stale)
  /// persisted deadline until a successful write or the check it schedules.
  DateTime? _busyRetryAt;

  /// Set when the last pass armed the busy retry, even if it kept an earlier
  /// failure as the visible state; read by the automatic check right after.
  bool _armedBusyRetry = false;

  String? _sessionFingerprint;
  ServerReachabilityStatus? _lastReachabilityStatus;
  bool _isForeground = true;
  DateTime? _backgroundedAt;

  /// Desktop: when the still-visible window lost focus; null while focused.
  DateTime? _unfocusedAt;
  Future<int?>? _pausedDataVersion;
  Future<void>? _resumeReconciliation;
  Timer? _workerReconciliationTimer;
  int _workerReconciliationEpoch = 0;

  ServerConfigModel? _androidScheduledConfig;
  final Queue<String> _priorityAlbumIds = Queue<String>();
  static const int _maxPriorityAlbums = 120;

  /// Artists hydrated (one `getArtist`) since the server session began. A
  /// server's artist list can count local albums only (Octo-Fiesta), so a
  /// matching count does not prove the page has every release.
  final Set<String> _sessionHydratedArtistIds = <String>{};

  /// Artists a successful hydration this server session found without
  /// albums, so their page can show them as empty when a later open needs no
  /// request.
  final Set<String> _sessionConfirmedEmptyArtistIds = <String>{};
  final Map<String, Future<LibrarySyncState?>> _artistInteractionHydrations =
      <String, Future<LibrarySyncState?>>{};
  int _artistSessionEpoch = 0;
  late final AppLifecycleListener _lifecycleListener;
  Timer? _periodicSyncTimer;

  /// The retry of a stale run when automatic sync is off.
  Timer? _staleRetryTimer;
  int _automaticScheduleEpoch = 0;

  /// A stored check time was read before the settings that limit it loaded.
  bool _checkTimeUnlimited = false;
  final Set<Future<void>> _syncStateTasks = {};
  StreamSubscription<int>? _pendingWorkCountSub;
  StreamSubscription<int>? _pendingHydrationCountSub;

  @override
  LibrarySyncState build() {
    _isForeground = librarySyncForegroundFor(
      WidgetsBinding.instance.lifecycleState,
      desktop: isDesktopRuntime,
    );
    unawaited(
      Future<void>.microtask(() {
        if (ref.mounted) {
          ref
              .read(librarySyncForegroundProvider.notifier)
              .setForeground(_isForeground);
        }
      }),
    );
    _lifecycleListener = AppLifecycleListener(
      onStateChange: (state) {
        final desktop = isDesktopRuntime;
        final foreground = librarySyncForegroundFor(state, desktop: desktop);
        if (foreground != _isForeground) {
          if (foreground) {
            _onAppResumed();
            // Restored without focus: a later focus measures from now.
            _unfocusedAt = desktop && state == AppLifecycleState.inactive
                ? ref.read(nowProvider)()
                : null;
          } else {
            _onAppBackgrounded();
          }
        } else if (desktop && foreground) {
          _onWindowFocusChanged(state);
        }
      },
    );
    ref.onDispose(() {
      _lifecycleListener.dispose();
      _cancelWorkerReconciliation();
      _cancelPeriodicSync();
      _staleRetryTimer?.cancel();
      _cancelBacklogWatchers();
    });

    final serverConfig = ref.read(serverConfigStateProvider).asData?.value;
    if (serverConfig != null) {
      _sessionFingerprint = _toSessionFingerprint(serverConfig);
      _trackSyncStateTask(_loadPersistedSyncState(serverConfig));
      _trackSyncStateTask(
        _reconcileAndroidBackgroundSchedule(config: serverConfig),
      );
    }
    _lastReachabilityStatus = ref
        .read(serverReachabilityControllerProvider)
        .status;

    // Drift notifications can arrive inside the executor's lease zone;
    // scheduling belongs to the controller's zone, outside that write fence.
    ref.listen<AsyncValue<ServerConfigModel?>>(
      serverConfigStateProvider,
      Zone.current.bindBinaryCallback(
        (_, next) => runOutsideWidgetBuild(
          ref,
          _configGate,
          () => _onServerConfigChanged(next),
        ),
      ),
    );
    ref.listen<ServerReachabilityState>(
      serverReachabilityControllerProvider,
      (_, next) => _onReachabilityChanged(next),
    );
    // A server with two addresses can be back at the other one while the
    // status never left online.
    ref.listen<ServerAddressRole>(
      activeServerAddressProvider,
      (_, _) =>
          _trackSyncStateTask(_resumeActivePlaylistLoads(serverBack: true)),
    );
    ref.listen<AsyncValue<bool>>(
      initialSyncRequiredProvider,
      Zone.current.bindBinaryCallback((previous, next) {
        if (previous?.value == true && next.asData?.value == false) {
          final epoch = _startupSyncEpoch;
          _trackSyncStateTask(() async {
            await _resetAutomaticCheckSchedule(
              ref.read(syncIntervalMinutesProvider),
            );
            if (ref.mounted &&
                !_startupSyncSuppressed &&
                epoch == _startupSyncEpoch) {
              _scheduleStartupSync();
            }
          }());
        }
      }),
    );
    ref.listen(_loadedSyncIntervalProvider, (previous, next) {
      if (previous == null) return;
      if (!previous.loaded && next.loaded) {
        // App settings hydrate asynchronously. That first value is not a user
        // changing their preference and must not erase a server's persisted
        // deadline. The timer needs it only if it was armed for another
        // interval, or for a time that could not be limited yet.
        if (_checkTimeUnlimited || previous.minutes != next.minutes) {
          _schedulePeriodicSync(next.minutes);
        }
      } else if (previous.minutes != next.minutes) {
        _onSyncIntervalChanged(next.minutes);
      }
    });
    // Do not create the app-settings-backed network-policy provider on other
    // platforms. Besides avoiding needless database work, this preserves the
    // controller's test and desktop lifecycle without a mobile scheduler.
    if (ref.read(androidBackgroundSyncAvailableProvider)) {
      ref.listen<bool>(backgroundSyncUnmeteredOnlyProvider, (previous, next) {
        if (previous != null && previous != next) {
          _trackSyncStateTask(
            _reconcileAndroidBackgroundSchedule(enqueueCatchup: true),
          );
        }
      });
    }
    ref.listen<NetworkType>(networkTypeProvider, (previous, next) {
      final becameAvailable =
          previous == NetworkType.offline && next != NetworkType.offline;
      final becameWifi =
          next == NetworkType.wifi && previous != NetworkType.wifi;
      if (becameWifi) {
        _startupSyncDoneFingerprint = null;
      }
      if (becameAvailable || becameWifi) {
        _scheduleStartupSync();
      }
    });
    // A repaired (or re-verified clean) database lets the paused startup pass
    // run; until then every automatic path stands down quietly.
    ref.listen<DatabaseDamage?>(databaseDamageProvider, (previous, next) {
      if (previous == null || next != null) return;
      // The damage deferral said "later"; the repair is that later.
      if (state.status == LibrarySyncStatus.deferred &&
          state.planReason == 'databaseDamaged') {
        state = LibrarySyncState.idle(
          lastSyncedAt: state.lastSyncedAt,
          freshness: state.freshness,
        );
      }
      final config = ref.read(serverConfigStateProvider).asData?.value;
      if (config != null) _trackSyncStateTask(_loadPersistedSyncState(config));
      _scheduleStartupSync();
    });
    ref.listen<LibrarySyncEngine?>(librarySyncEngineProvider, (previous, next) {
      // The rest of the old engine's playlists goes on with the new one.
      if (previous is AdaptiveLibrarySyncCoordinator && next != null) {
        final metered =
            previous.isLoadingPlaylists && previous.loadsMeteredAllowed;
        // It may still be refreshing the list: what it queues comes here too.
        previous.onLoadsAfterStop = (serverId, {required meteredAllowed}) =>
            _trackSyncStateTask(
              _resumeActivePlaylistLoads(
                consentedFor: meteredAllowed ? serverId : null,
              ),
            );
        final serverId = ref.read(serverConfigStateProvider).asData?.value?.id;
        _trackSyncStateTask(
          previous.playlistLoads.then(
            (_) => _resumeActivePlaylistLoads(
              consentedFor: metered ? serverId : null,
            ),
          ),
        );
      }
      // A session can become visible before its credential-backed API client
      // is ready. Do not strand the shell's startup pass in that brief gap;
      // start it once the production engine is available.
      if (next != null) {
        if (_startupSyncTask != null) {
          _retryStartupWhenEngineReady = true;
          return;
        }
        _scheduleStartupSync();
      }
    });

    // Playlists that playback held back load when it stops (#1596). Selected,
    // so that a position update does nothing.
    ref.listen<bool>(
      playbackSnapshotProvider.select(
        (snapshot) => snapshot.asData?.value.defersBackgroundSync ?? false,
      ),
      (previous, next) {
        if (previous == true && !next && _isForeground) {
          _trackSyncStateTask(_resumeActivePlaylistLoads());
        }
      },
    );

    // Kick off the periodic timer with the current interval.
    final intervalMinutes = ref.read(syncIntervalMinutesProvider);
    _schedulePeriodicSync(intervalMinutes);

    unawaited(Future<void>.microtask(_scheduleStartupSync));
    return LibrarySyncState.idle(
      lastSyncedAt: serverConfig?.lastSynced,
      freshness: _readPersistedFreshness(serverConfig?.capabilitiesJson),
    );
  }

  /// Damaged database: automatic work stands down; the repair page owns it.
  bool _standDownForDamage([Object? error]) =>
      ref.mounted &&
      databaseStandsDown(
        ref.read(navisDatabaseProvider).damage,
        'library sync',
        error,
      );

  Future<LibrarySyncState> syncIfStale() {
    if (_standDownForDamage()) return Future.value(databaseDamageDeferral);
    final active = _activeAutomaticCheck;
    if (active != null) {
      return active;
    }
    final task = _runAutomaticCheckIfDue().onError<Object>((error, stack) {
      if (_standDownForDamage(error)) return databaseDamageDeferral;
      Error.throwWithStackTrace(error, stack);
    });
    _activeAutomaticCheck = task;
    return task.whenComplete(() {
      if (identical(_activeAutomaticCheck, task)) {
        _activeAutomaticCheck = null;
      }
    });
  }

  /// A person who taps "Sync now" is usually on the network they just joined:
  /// outside is still the active address on Wi-Fi, home not yet found (or
  /// missed under load). Ask the reachability controller to look for home now
  /// (no dwell), bounded by [librarySyncHomeCheckCapProvider], and sync on
  /// whatever address is active afterwards. Automatic syncs never wait.
  bool get _shouldLookForHomeFirst =>
      ref.read(serverTransportConfigProvider)?.alternateUrl != null &&
      ref.read(activeServerAddressProvider) == ServerAddressRole.external &&
      ref.read(networkTypeProvider) == NetworkType.wifi;

  Future<void>? _homeCheck;
  DateTime? _homeMissAt;

  /// Concurrent manual syncs share one check, and a check that stayed outside
  /// is not repeated within [librarySyncHomeCheckCooldownProvider].
  Future<void> _lookForHomeBeforeManualSync() {
    final missAt = _homeMissAt;
    if (missAt != null &&
        DateTime.now().difference(missAt) <
            ref.read(librarySyncHomeCheckCooldownProvider)) {
      return Future<void>.value();
    }
    return _homeCheck ??= _checkHome().whenComplete(() => _homeCheck = null);
  }

  Future<void> _checkHome() async {
    try {
      await ref
          .read(serverReachabilityControllerProvider.notifier)
          .recheckHome(dwell: Duration.zero)
          .timeout(ref.read(librarySyncHomeCheckCapProvider));
    } on Object catch (error) {
      // Timed out or failed: the sync still runs on the active address.
      AppLogger.info('Home check before manual sync did not finish: $error');
    }
    if (!ref.mounted) return;
    _homeMissAt =
        ref.read(activeServerAddressProvider) == ServerAddressRole.external
        ? DateTime.now()
        : null;
  }

  Future<LibrarySyncState> syncNow({bool allowMeteredBroadOverride = false}) {
    Future<LibrarySyncState> run() => _runSync(
      force: true,
      tolerateUnavailableEngine: false,
      allowMeteredBroadOverride: allowMeteredBroadOverride,
    );
    // Every other case starts (and registers its catalog sync) synchronously.
    if (!_shouldLookForHomeFirst) return run();
    return _lookForHomeBeforeManualSync().then(
      (_) => ref.mounted ? run() : _cancelledState(),
    );
  }

  Future<LibrarySyncState> forceFullSync({
    bool allowMeteredBroadOverride = false,
  }) {
    return _runSync(
      force: true,
      tolerateUnavailableEngine: false,
      forceFull: true,
      allowMeteredBroadOverride: allowMeteredBroadOverride,
    );
  }

  /// Starts the explicit, non-destructive server-catalog repair flow.
  ///
  /// Keep this separate from [resetCachesAndRebuildLibrary]: both collect a
  /// catalog, but only the latter has already erased local device caches.
  ///
  /// The mobile-data consent lives in a controller-owned session for the whole
  /// run, so automatic retries and reconnects keep the grant, and the grant is
  /// always cleared on completion, failure, or cancellation.
  ///
  /// [confirmation] is the explicit, one-shot confirmation of a held large
  /// deletion, built by the Apply library repair dialog from what it showed.
  /// The one other caller is the rebuild screen, for a deletion of rows the
  /// erase kept (Force rescan and the cache reset never set it).
  Future<LibrarySyncState> repairLibrary({
    bool allowMeteredBroadOverride = false,
    HeldDeletionConfirmation? confirmation,
  }) async {
    final engine = ref.read(librarySyncEngineProvider);
    final serverId = ref.read(serverConfigStateProvider).asData?.value?.id;
    final coordinator = engine is AdaptiveLibrarySyncCoordinator
        ? engine
        : null;
    if (coordinator != null && serverId != null) {
      coordinator.beginRepairSession(
        serverId: serverId,
        allowMetered: allowMeteredBroadOverride,
      );
    }
    try {
      return await _runSync(
        force: true,
        tolerateUnavailableEngine: false,
        forceFull: true,
        allowMeteredBroadOverride: allowMeteredBroadOverride,
        repairOrigin: SyncRunOrigin.settingsRepair,
        confirmation: confirmation,
      );
    } finally {
      coordinator?.endRepairSession(serverId: serverId);
    }
  }

  /// Starts a fresh catalog build after the device-storage reset flow.
  Future<LibrarySyncState> resetCachesAndRebuildLibrary({
    bool allowMeteredBroadOverride = false,
  }) {
    return _runSync(
      force: true,
      tolerateUnavailableEngine: false,
      forceFull: true,
      allowMeteredBroadOverride: allowMeteredBroadOverride,
      repairOrigin: SyncRunOrigin.cacheReset,
    );
  }

  /// Abandons an uncommitted deletion-confirmation candidate while retaining
  /// the currently committed offline catalog.
  Future<bool> discardAwaitingRepairCandidate() async {
    final config = ref.read(serverConfigStateProvider).asData?.value;
    final serverId = config?.id;
    final generation = state.candidateGeneration;
    // A run in flight owns the hold; Discard is refused until it ends.
    if (serverId == null ||
        generation == null ||
        state.isRunning ||
        state.candidateStatus != 'awaitingDeletionConfirmation') {
      return false;
    }
    final discarded = await ref
        .read(navisDatabaseProvider)
        .librarySyncDao
        .discardAwaitingRepairCandidate(
          serverId: serverId,
          generation: generation,
        );
    if (discarded && ref.mounted) {
      state = state.copyWith(
        clearCandidateGeneration: true,
        clearCandidateStatus: true,
        deletionCandidateCount: 0,
        clearDeletionCandidateFingerprint: true,
        carriedForwardEntityCount: 0,
      );
    }
    return discarded;
  }

  Future<LibrarySyncState> syncUsingMobileData() {
    return syncNow(allowMeteredBroadOverride: true);
  }

  /// Cancel a running sync while retaining its durable work for resume.
  void cancelSync() {
    _cancellationGeneration++;
    final engine = ref.read(librarySyncEngineProvider);
    if (engine is AdaptiveLibrarySyncCoordinator) {
      engine.cancelSync();
      // Cancellation always clears the in-session mobile-data grant.
      engine.endRepairSession();
    }
  }

  /// A completed check (also when deferred) ends the sign-in catch-up, as it
  /// ends a Sync Library Now. A held lease and a busy lock retry instead.
  bool _finishesCatchUp(LibrarySyncState r) =>
      r.planReason != 'leaseHeld' &&
      // The repair page ends the damage; the catch-up then still has to run.
      r.planReason != databaseDamageDeferral.planReason &&
      (r.status == LibrarySyncStatus.succeeded ||
          r.status == LibrarySyncStatus.partial ||
          r.status == LibrarySyncStatus.skipped ||
          (r.status == LibrarySyncStatus.deferred && !r.needsBusyRetry) ||
          (r.status == LibrarySyncStatus.failed && !r.isSilentFailure));

  /// Runs one normal Check for updates now, whatever the saved automatic
  /// deadline, after a sign-in that kept the retained library. The startup pass
  /// owns it, so every existing guard (offline, setup, engine, leases) applies
  /// and an unfinished attempt retries on the usual triggers.
  void catchUpAfterSignIn() {
    _catchUpAfterSignIn = true;
    if (_startupSyncSuppressed) return;
    _startupSyncDoneFingerprint = null;
    if (_startupSyncTask != null) {
      // The pass in flight may already be past its schedule check.
      _retryStartupWhenEngineReady = true;
      return;
    }
    _scheduleStartupSync();
  }

  Future<void> cancelAndWait() async {
    _cancelPeriodicSync();
    _catchUpAfterSignIn = false;
    _startupSyncSuppressed = true;
    _startupSyncEpoch++;
    final generation = _sessionGeneration;
    final engine = ref.read(librarySyncEngineProvider);
    cancelSync();
    final startupTask = _startupSyncTask;
    if (startupTask != null) {
      await startupTask;
    }
    if (engine is AdaptiveLibrarySyncCoordinator) {
      await engine.cancelAndWait();
    }
    // The automatic check owns a final schedule write after its engine returns.
    // Drain that owner as well as the engine before a caller closes Drift.
    final automaticCheck = _activeAutomaticCheck;
    if (automaticCheck != null) {
      await automaticCheck;
    }
    // A catalog sync the controller started also writes after its engine run.
    final catalogSync = _activeCatalogSync;
    if (catalogSync != null) {
      await catalogSync;
    }
    while (_syncStateTasks.isNotEmpty) {
      await Future.wait(_syncStateTasks.toList());
    }
    // Sign-out abandons a cancel that outlasts its timeout. A session change
    // meanwhile has already reset this controller (it bumps the epoch), and
    // this late tail must not clobber the next session.
    if (generation != _sessionGeneration) return;
    // The session service cancels native work before wiping the profile.
    // Its later config-null notification must not launch another status write.
    _androidScheduledConfig = null;
    _cancelPeriodicSync();
    _cancelBacklogWatchers();
    if (ref.mounted) {
      state = state.copyWith(
        status: LibrarySyncStatus.cancelled,
        stage: LibrarySyncStage.completed,
        completedAt: DateTime.now(),
      );
      await ref.read(librarySyncNotifierProvider).dismissProgress();
    }
  }

  Future<LibrarySyncState> requestTarget(
    LibrarySyncTarget target, {
    bool requireFresh = false,
  }) async {
    final engine = ref.read(librarySyncEngineProvider);
    if (engine == null) {
      return state;
    }
    // Another server's album or artist is never asked of the connected one.
    // Idle is neither a failure nor a confirmation.
    final id = target.entityId;
    if (id != null &&
        !id.startsWith('local:') &&
        ref.read(subsonicApiProvider) != null &&
        ref.read(sourceForProvider)(id) == null) {
      return const LibrarySyncState.idle();
    }
    return await _joinOrStartTargetSync(
      target,
      () => engine.requestSync(
        LibrarySyncRequest(
          intent: SyncRunIntent.manualCatalogCheck,
          target: target,
          origin: SyncRunOrigin.interaction,
          // A fresh answer is what the user just asked for.
          grant: requireFresh
              ? SyncNetworkGrant.boundedMeteredDiscovery
              : SyncNetworkGrant.none,
        ),
        priorityAlbumIds: _priorityAlbumIds,
        // Target hydration owns its page-level loading/error surfaces; keep
        // the persistent catalog status while requesting one entity.
        onProgress: null,
      ),
      requireFresh: requireFresh,
    );
  }

  void setVisibleAlbumIds(Iterable<String> albumIds) {
    albumIds.forEach(_addPriorityAlbum);
  }

  void registerAlbumInteraction(String albumId) {
    unawaited(hydrateOpenedAlbum(albumId));
  }

  /// Hydrates an opened album unless its songs are already stored, and
  /// returns the hydration's result: null when none was needed (or no server
  /// is signed in). The album page waits for it while it has no tracks.
  Future<LibrarySyncState?> hydrateOpenedAlbum(String albumId) {
    _addPriorityAlbum(albumId);
    return _requestAlbumHydrationIfNeeded(albumId);
  }

  /// Hydrates an opened artist at least once per server session, and again
  /// whenever its stored albums fall short of its album count. Concurrent
  /// opens of one artist share a single request.
  void registerArtistInteraction(String artistId) {
    unawaited(hydrateOpenedArtist(artistId));
  }

  /// [registerArtistInteraction], returning the hydration's result: null when
  /// none was needed (or no server is signed in). An open while another of
  /// the same artist is in flight shares its result. The artist page waits
  /// for it while it has nothing to show.
  Future<LibrarySyncState?> hydrateOpenedArtist(String artistId) {
    final normalizedId = artistId.trim();
    if (normalizedId.isEmpty) {
      return Future<LibrarySyncState?>.value();
    }
    final inFlight = _artistInteractionHydrations[normalizedId];
    if (inFlight != null) {
      return inFlight;
    }
    final task = _requestArtistHydrationIfNeeded(normalizedId);
    _artistInteractionHydrations[normalizedId] = task;
    unawaited(
      task.whenComplete(() {
        if (identical(_artistInteractionHydrations[normalizedId], task)) {
          unawaited(_artistInteractionHydrations.remove(normalizedId));
        }
      }),
    );
    return task;
  }

  Future<LibrarySyncState> refreshArtist(String artistId) async {
    final normalizedId = artistId.trim();
    if (normalizedId.isEmpty) {
      return state;
    }
    final epoch = _artistSessionEpoch;
    final result = await requestTarget(LibrarySyncTarget.artist(normalizedId));
    await _recordArtistAlbumsConfirmation(normalizedId, result, epoch: epoch);
    return result;
  }

  /// Whether a successful hydration this server session found [artistId]
  /// without albums. A later open that needs no request relies on it; no
  /// request alone confirms nothing.
  bool artistConfirmedWithoutAlbums(String artistId) =>
      _sessionConfirmedEmptyArtistIds.contains(artistId.trim());

  /// Remembers whether a successful hydration of [artistId] left it without
  /// albums, unless the server session changed meanwhile.
  Future<void> _recordArtistAlbumsConfirmation(
    String artistId,
    LibrarySyncState result, {
    required int epoch,
  }) async {
    if (result.status != LibrarySyncStatus.succeeded) return;
    final albums = await ref
        .read(navisDatabaseProvider)
        .libraryDao
        .watchAlbumsByArtist(artistId)
        .first;
    if (!ref.mounted || epoch != _artistSessionEpoch) return;
    if (albums.isEmpty) {
      _sessionConfirmedEmptyArtistIds.add(artistId);
    } else {
      _sessionConfirmedEmptyArtistIds.remove(artistId);
    }
  }

  Future<LibrarySyncState?> _requestAlbumHydrationIfNeeded(
    String albumId,
  ) async {
    final normalizedId = albumId.trim();
    if (normalizedId.isEmpty) {
      return null;
    }
    final dao = ref.read(navisDatabaseProvider).libraryDao;
    final album = await dao.getAlbumById(normalizedId);
    if (!ref.mounted) {
      return null;
    }
    if (album?.songsHydrated == true) {
      // A remote album marked hydrated without a stored track is fetched
      // again: its page can only show the tracks the server returns.
      final remote =
          album!.isExternal || isExternalCatalogSource(id: normalizedId);
      if (!remote || await dao.countSongsByAlbum(normalizedId) > 0) {
        return null;
      }
      if (!ref.mounted) return null;
    }
    // Without an engine requestTarget hands back the controller's own state,
    // which is no hydration.
    if (ref.read(librarySyncEngineProvider) == null) {
      return null;
    }
    return await requestTarget(LibrarySyncTarget.album(normalizedId));
  }

  Future<LibrarySyncState?> _requestArtistHydrationIfNeeded(
    String artistId,
  ) async {
    final epoch = _artistSessionEpoch;
    final dao = ref.read(navisDatabaseProvider).libraryDao;
    final artist = await dao.getArtistById(artistId);
    final albums = await dao.watchAlbumsByArtist(artistId).first;
    if (!ref.mounted || epoch != _artistSessionEpoch) {
      return null;
    }
    final albumsMissing =
        artist == null ||
        artist.albumCount == null ||
        albums.length < artist.albumCount!;
    if (!albumsMissing) {
      // The once-per-session check is only worth a request while the server
      // is reachable, and an offline open must not use it up.
      final firstOpenThisSession = !_sessionHydratedArtistIds.contains(
        artistId,
      );
      final offline =
          ref.read(serverReachabilityControllerProvider).status ==
          ServerReachabilityStatus.offline;
      if (!firstOpenThisSession || offline) {
        return null;
      }
    }
    // Without an engine requestTarget hands back the controller's own state,
    // which may be an earlier catalog success; that is no hydration.
    if (ref.read(librarySyncEngineProvider) == null) {
      return null;
    }
    final result = await requestTarget(LibrarySyncTarget.artist(artistId));
    if (ref.mounted &&
        epoch == _artistSessionEpoch &&
        result.status == LibrarySyncStatus.succeeded) {
      _sessionHydratedArtistIds.add(artistId);
    }
    if (ref.mounted) {
      await _recordArtistAlbumsConfirmation(artistId, result, epoch: epoch);
    }
    return result;
  }

  void _resetArtistSession() {
    _artistSessionEpoch++;
    // Old tasks will reject their epoch; they must not suppress new opens.
    _artistInteractionHydrations.clear();
    _sessionHydratedArtistIds.clear();
    _sessionConfirmedEmptyArtistIds.clear();
  }

  void _onServerConfigChanged(AsyncValue<ServerConfigModel?> next) {
    if (next.isLoading && !next.hasValue) {
      return;
    }

    final serverConfig = next.asData?.value;
    if (serverConfig == null) {
      _cancelWorkerReconciliation();
      _cancelPeriodicSync();
      _cancelBacklogWatchers();
      final scheduled = _androidScheduledConfig;
      if (scheduled != null) {
        _trackSyncStateTask(
          ref
              .read(androidBackgroundSyncReconcilerProvider)
              .cancelFor(scheduled),
        );
      }
      _androidScheduledConfig = null;
      _catchUpAfterSignIn = false;
      _startupSyncSuppressed = true;
      _startupSyncEpoch++;
      _sessionGeneration++;
      _retryStartupWhenEngineReady = false;
      _startupSyncDoneFingerprint = null;
      _capabilityRecheckFingerprint = null;
      _sessionFingerprint = null;
      state = const LibrarySyncState.idle();
      _priorityAlbumIds.clear();
      _busyRetryAt = null;
      _resetArtistSession();
      return;
    }

    final fingerprint = _toSessionFingerprint(serverConfig);
    if (_sessionFingerprint != fingerprint) {
      _cancelWorkerReconciliation();
      _startupSyncSuppressed = false;
      _startupSyncEpoch++;
      // Null to a session is no change of session (sign-out already bumped
      // it): a run started before this listener ran is still current.
      if (_sessionFingerprint != null) _sessionGeneration++;
      _retryStartupWhenEngineReady = false;
      _startupSyncDoneFingerprint = null;
      _capabilityRecheckFingerprint = null;
      _sessionFingerprint = fingerprint;
      _priorityAlbumIds.clear();
      _busyRetryAt = null;
      _resetArtistSession();
      state = LibrarySyncState.idle(
        lastSyncedAt: serverConfig.lastSynced,
        freshness: _readPersistedFreshness(serverConfig.capabilitiesJson),
      );
      _trackSyncStateTask(_loadPersistedSyncState(serverConfig));
    }
    _trackSyncStateTask(
      _reconcileAndroidBackgroundSchedule(config: serverConfig),
    );
    _scheduleStartupSync();
  }

  Future<void> _reconcileAndroidBackgroundSchedule({
    ServerConfigModel? config,
    bool enqueueCatchup = false,
  }) async {
    final generation = _sessionGeneration;
    if (_startupSyncSuppressed ||
        !ref.read(androidBackgroundSyncAvailableProvider)) {
      return;
    }
    final active = config ?? ref.read(serverConfigStateProvider).asData?.value;
    if (active == null || !ref.mounted) {
      return;
    }
    final previous = _androidScheduledConfig;
    if (previous != null &&
        AndroidBackgroundSyncScheduler.profileKeyFor(previous) !=
            AndroidBackgroundSyncScheduler.profileKeyFor(active)) {
      await ref
          .read(androidBackgroundSyncReconcilerProvider)
          .cancelFor(previous);
    }
    final serverId = active.id;
    if (serverId == null) {
      return;
    }
    final dao = ref.read(navisDatabaseProvider).librarySyncDao;
    final persisted = await dao.getOrCreateState(serverId);
    final becameEnabled =
        _enableAndroidBackgroundSync && !persisted.androidBackgroundSyncEnabled;
    if (persisted.androidBackgroundSyncEnabled !=
        _enableAndroidBackgroundSync) {
      await dao.setAndroidBackgroundSyncEnabled(
        serverId: serverId,
        enabled: _enableAndroidBackgroundSync,
      );
    }
    if (!ref.mounted ||
        _startupSyncSuppressed ||
        generation != _sessionGeneration) {
      return;
    }
    await ref
        .read(androidBackgroundSyncReconcilerProvider)
        .reconcile(
          config: active,
          intervalMinutes: ref.read(syncIntervalMinutesProvider),
          unmeteredOnly: ref.read(backgroundSyncUnmeteredOnlyProvider),
          enqueueCatchup: enqueueCatchup || becameEnabled,
        );
    _androidScheduledConfig = active;
  }

  LibrarySyncFreshness _readPersistedFreshness(String? capabilitiesJson) {
    if (capabilitiesJson == null || capabilitiesJson.trim().isEmpty) {
      return LibrarySyncFreshness.verificationPending;
    }
    try {
      final root = jsonDecode(capabilitiesJson);
      if (root is! Map<String, dynamic>) {
        return LibrarySyncFreshness.verificationPending;
      }
      final navis = root['navis'];
      if (navis is! Map<String, dynamic>) {
        return LibrarySyncFreshness.verificationPending;
      }
      final value = navis['libraryFreshness'];
      return LibrarySyncFreshness.values.firstWhere(
        (freshness) => freshness.name == value,
        orElse: () => LibrarySyncFreshness.verificationPending,
      );
    } on FormatException {
      return LibrarySyncFreshness.verificationPending;
    }
  }

  /// Keeps run-independent backlog counters live between sync runs so the
  /// UI can show queued work honestly. While a run is in flight the engine
  /// owns these state fields and the stream defers to it.
  void _watchBacklogCounts(NavisDatabase database, int serverId) {
    _cancelBacklogWatchers();
    _pendingWorkCountSub = database.librarySyncDao
        .watchPendingWork(serverId)
        .listen((count) {
          if (!ref.mounted ||
              state.isRunning ||
              state.pendingWorkCount == count) {
            return;
          }
          state = state.copyWith(pendingWorkCount: count);
        }, onError: _onBacklogError);
    _pendingHydrationCountSub = database.libraryDao
        .watchPendingHydrationAlbums(serverId: serverId)
        .listen((count) {
          if (!ref.mounted ||
              state.isRunning ||
              state.pendingHydrationCount == count) {
            return;
          }
          state = state.copyWith(pendingHydrationCount: count);
        }, onError: _onBacklogError);
  }

  void _onBacklogError(Object error, StackTrace stack) {
    if (!_standDownForDamage(error)) Error.throwWithStackTrace(error, stack);
  }

  void _cancelBacklogWatchers() {
    unawaited(_pendingWorkCountSub?.cancel());
    unawaited(_pendingHydrationCountSub?.cancel());
    _pendingWorkCountSub = null;
    _pendingHydrationCountSub = null;
  }

  Future<void> _loadPersistedSyncState(
    ServerConfigModel config, {
    bool schedule = true,
  }) async {
    final serverId = config.id;
    if (serverId == null || _standDownForDamage()) {
      return;
    }
    final generation = _sessionGeneration;
    final database = ref.read(navisDatabaseProvider);
    _watchBacklogCounts(database, serverId);
    final LibrarySyncStateTableData persisted;
    final int pending;
    try {
      persisted = await database.librarySyncDao.getOrCreateState(serverId);
      pending = await database.librarySyncDao.countPendingWork(serverId);
    } on Object catch (error) {
      if (_standDownForDamage(error)) return;
      rethrow;
    }
    if (!ref.mounted ||
        _startupSyncSuppressed ||
        generation != _sessionGeneration) {
      return;
    }
    if (state.isRunning) {
      // The run owns the rest, but the stamps must not wait for its result.
      state = _withStamps(
        state,
        checked: persisted.lastCheckedAt,
        catalog: persisted.lastCatalogSyncedAt,
        auxiliary: persisted.lastAuxiliarySyncedAt,
      );
      return;
    }
    final storedPlan = LibrarySyncPlanKind.values.where(
      (kind) => kind.name == persisted.lastPlanKind,
    );
    state = state.copyWith(
      lastCheckedAt: persisted.lastCheckedAt,
      nextAutomaticCheckAt: persisted.nextAutomaticCheckAt,
      nextRetryAt: persisted.nextEligibleAt,
      lastCatalogUpdatedAt: persisted.lastCatalogSyncedAt,
      lastAuxiliarySyncedAt: persisted.lastAuxiliarySyncedAt,
      planKind: storedPlan.isEmpty ? state.planKind : storedPlan.first,
      planReason: persisted.lastPlanReason,
      pendingWorkCount: pending,
      lastRunBytes: persisted.lastRunBytes,
      apiRequests: persisted.lastRunRequests,
      candidateGeneration: persisted.candidateGeneration,
      candidateStatus: persisted.candidateStatus,
      deletionCandidateCount: persisted.deletionCandidateCount,
      deletionCandidateFingerprint: persisted.deletionCandidateFingerprint,
    );
    if (schedule) _schedulePeriodicSync(ref.read(syncIntervalMinutesProvider));
  }

  /// Fills the settings stamps [from] lacks; a value [from] carries wins.
  /// Engine progress and deferral results never carry them.
  LibrarySyncState _withStamps(
    LibrarySyncState from, {
    required DateTime? checked,
    required DateTime? catalog,
    required DateTime? auxiliary,
  }) => from.copyWith(
    lastCheckedAt: from.lastCheckedAt ?? checked,
    lastCatalogUpdatedAt: from.lastCatalogUpdatedAt ?? catalog,
    lastAuxiliarySyncedAt: from.lastAuxiliarySyncedAt ?? auxiliary,
  );

  void _onReachabilityChanged(ServerReachabilityState next) {
    final previous = _lastReachabilityStatus;
    _lastReachabilityStatus = next.status;

    if (previous == ServerReachabilityStatus.offline &&
        next.status == ServerReachabilityStatus.online) {
      _startupSyncDoneFingerprint = null;
    }
    // Also from checking: a short outage is never published as offline.
    if (previous != ServerReachabilityStatus.online &&
        next.status == ServerReachabilityStatus.online) {
      _trackSyncStateTask(_resumeActivePlaylistLoads(serverBack: true));
    }

    _scheduleStartupSync();
  }

  void _scheduleStartupSync() {
    if (_startupSyncSuppressed || _standDownForDamage()) return;
    final epoch = _startupSyncEpoch;
    if (_startupSyncTask != null) {
      // A pass of an earlier session that still waits ends without a check:
      // run one after it.
      if (_waitingStartupEpoch != null && _waitingStartupEpoch != epoch) {
        _retryStartupWhenEngineReady = true;
      }
      return;
    }
    _waitingStartupEpoch = epoch;
    final task = _maybeRunStartupSync(epoch).onError<Object>((error, stack) {
      if (!_standDownForDamage(error)) {
        Error.throwWithStackTrace(error, stack);
      }
    });
    _startupSyncTask = task;
    unawaited(
      task.whenComplete(() {
        if (identical(_startupSyncTask, task)) {
          _startupSyncTask = null;
          if (_retryStartupWhenEngineReady) {
            _retryStartupWhenEngineReady = false;
            _scheduleStartupSync();
          }
        }
      }),
    );
  }

  Future<void> _maybeRunStartupSync(int epoch) async {
    if (!ref.mounted || _startupSyncSuppressed || epoch != _startupSyncEpoch) {
      return;
    }

    // The engine can publish lastSynced before first-setup readiness is
    // stamped. Drain the controller's catalog pass before reading those stamps.
    // A manual, setup or repair run already in flight is itself the sign-in
    // catch-up; an automatic one is not.
    final countedRun =
        _catchUpAfterSignIn && (_activeCatalogSyncPriority ?? 0) >= 1
        ? _activeCatalogSync
        : null;
    await waitForActiveCatalogSync();
    if (!ref.mounted || _startupSyncSuppressed || epoch != _startupSyncEpoch) {
      return;
    }
    if (countedRun != null) {
      try {
        if (_finishesCatchUp(await countedRun)) _catchUpAfterSignIn = false;
      } on Object {
        // A failed run does not count; the pass below still catches up.
      }
      if (!ref.mounted ||
          _startupSyncSuppressed ||
          epoch != _startupSyncEpoch) {
        return;
      }
    }
    final config = ref.read(serverConfigStateProvider).asData?.value;
    if (config == null) {
      return;
    }

    final setupPending = await _setupPending();
    if (!ref.mounted || _startupSyncSuppressed || epoch != _startupSyncEpoch) {
      return;
    }
    // Full-screen first setup owns the first catalog. An automatic run would
    // publish first and turn setup's request into discovery that cannot publish.
    // Leave the startup fingerprint unfinished so readiness can resume it.
    if (setupPending) {
      _catchUpAfterSignIn = false;
      return;
    }
    if (await _holdForCacheRenewal() ||
        !ref.mounted ||
        _startupSyncSuppressed ||
        epoch != _startupSyncEpoch) {
      return;
    }

    final reachability = ref.read(serverReachabilityControllerProvider);
    if (reachability.status == ServerReachabilityStatus.offline) {
      return;
    }

    final fingerprint = _toSessionFingerprint(config);
    if (!_catchUpAfterSignIn && _startupSyncDoneFingerprint == fingerprint) {
      return;
    }

    if (_startupSyncSuppressed || epoch != _startupSyncEpoch) {
      return;
    }
    if (_capabilityRecheckFingerprint != fingerprint) {
      _capabilityRecheckFingerprint = fingerprint;
      unawaited(_recheckCapabilities(_sessionGeneration));
    }
    final database = ref.read(navisDatabaseProvider);
    final requiredSyncModelVersion = ref.read(
      requiredLibrarySyncModelVersionProvider,
    );
    final lastSyncModelVersion = await database.appSettingsDao
        .getLastFullSyncAppBuild();
    if (!ref.mounted || _startupSyncSuppressed || epoch != _startupSyncEpoch) {
      return;
    }
    final requiresSyncModelRepair =
        requiredSyncModelVersion != null &&
        lastSyncModelVersion != requiredSyncModelVersion;

    final networkType = ref.read(networkTypeProvider);
    final deferFullResyncOnMobile =
        requiresSyncModelRepair && networkType == NetworkType.cellular;
    if (deferFullResyncOnMobile) {
      AppLogger.debug(
        'Startup library sync model repair deferred on cellular for model '
        '$requiredSyncModelVersion.',
      );
    }
    final repairing = requiresSyncModelRepair && !deferFullResyncOnMobile;
    final catchingUp = !repairing && _catchUpAfterSignIn;
    final interval = ref.read(syncIntervalDurationProvider);
    // A catch-up that finds the deadline already due stands in for that check.
    final deadlineWasDue =
        catchingUp && interval != null && await _automaticCheckIsDue(interval);
    if (!ref.mounted || _startupSyncSuppressed || epoch != _startupSyncEpoch) {
      return;
    }
    final generation = _sessionGeneration;
    _waitingStartupEpoch = null;
    final result = await (repairing
        ? _runSync(
            force: true,
            forceFull: true,
            tolerateUnavailableEngine: true,
          )
        : catchingUp
        ? _runSync(force: true, tolerateUnavailableEngine: true)
        : syncIfStale());
    if (!ref.mounted || epoch != _startupSyncEpoch) {
      return;
    }
    final catchUpFinished = _finishesCatchUp(result);
    // Only the pass that ran the catch-up (or a repair) may end it: a joined
    // automatic result from before the flag was set must not consume it.
    if ((catchingUp || repairing) && catchUpFinished) {
      _catchUpAfterSignIn = false;
    }
    if (catchingUp &&
        result.planReason == 'leaseHeld' &&
        interval != null &&
        generation == _sessionGeneration) {
      // The flag stays; retry once the lease can be taken over.
      await _scheduleAfterLeaseExpiry(interval);
      if (!ref.mounted) return;
      _schedulePeriodicSync(ref.read(syncIntervalMinutesProvider));
    }
    if (deadlineWasDue &&
        catchUpFinished &&
        result.completedAt != null &&
        generation == _sessionGeneration) {
      await _recordAutomaticCheckCompletion(interval);
      if (!ref.mounted) return;
      _schedulePeriodicSync(ref.read(syncIntervalMinutesProvider));
    }
    final completedSyncModelRepair =
        requiresSyncModelRepair &&
        !deferFullResyncOnMobile &&
        (result.status == LibrarySyncStatus.succeeded ||
            (result.status == LibrarySyncStatus.partial &&
                result.metadataReady &&
                result.candidateGeneration == null &&
                result.candidateStatus == null));
    final completedStartupPass =
        result.status == LibrarySyncStatus.succeeded ||
        result.status == LibrarySyncStatus.partial ||
        completedSyncModelRepair ||
        // A silent lock timeout leaves the pass unfinished so the next
        // trigger retries it.
        (result.status == LibrarySyncStatus.failed &&
            !result.isSilentFailure) ||
        (!deferFullResyncOnMobile &&
            result.status == LibrarySyncStatus.skipped);
    if (completedStartupPass) {
      _startupSyncDoneFingerprint = fingerprint;
    }
    if (completedSyncModelRepair) {
      unawaited(
        database.appSettingsDao.setLastFullSyncAppBuild(
          requiredSyncModelVersion,
        ),
      );
    }
  }

  /// A login that failed to read the server's extensions (or an older app)
  /// leaves stored capabilities empty for good, so ask again once a session.
  /// Best effort: any failure keeps what is stored.
  Future<void> _recheckCapabilities(int generation) async {
    try {
      final fresh = await ref
          .read(subsonicApiProvider)
          ?.getOpenSubsonicExtensions();
      if (fresh == null || !ref.mounted || generation != _sessionGeneration) {
        return;
      }
      await ref
          .read(serverConfigRepositoryProvider)
          .refreshCapabilityExtensions(fresh);
    } on Object catch (error) {
      AppLogger.debug('Capability re-check kept stored capabilities: $error');
    }
  }

  Future<bool> _automaticCheckIsDue(Duration interval) async {
    final nextCheckAt = await _ensureAutomaticCheckSchedule(interval);
    return nextCheckAt != null && !nextCheckAt.isAfter(DateTime.now().toUtc());
  }

  Future<LibrarySyncState> _runAutomaticCheckIfDue() async {
    final generation = _sessionGeneration;
    final config = ref.read(serverConfigStateProvider).asData?.value;
    final serverId = config?.id;
    // The controller can be constructed while a session is still being saved
    // (and in narrow controller tests without a persisted server). There is
    // no durable schedule to consult in that state, so retain the engine's
    // existing bootstrap semantics rather than suppressing initial sync.
    if (serverId == null) {
      return await _runSync(force: false, tolerateUnavailableEngine: true);
    }
    if (!ref.mounted || _startupSyncSuppressed || await _setupPending()) {
      return state;
    }
    if (await _holdForCacheRenewal() ||
        !ref.mounted ||
        _startupSyncSuppressed) {
      return state;
    }
    // A pending sign-in catch-up is the next sync; an automatic run started
    // now would make it queue behind that run.
    if (_catchUpAfterSignIn) {
      _scheduleStartupSync();
      return state;
    }
    final interval = ref.read(syncIntervalDurationProvider);
    if (interval == null || !ref.mounted) {
      await _resumePlaylistLoads(serverId);
      return state;
    }

    final nextCheckAt = await _ensureAutomaticCheckSchedule(interval);
    if (!ref.mounted || nextCheckAt == null) {
      return state;
    }
    final now = DateTime.now().toUtc();
    final automaticCheckIsDue = !nextCheckAt.isAfter(now);
    final hasEligibleManualCatalogWork = await _hasEligibleManualCatalogWork(
      serverId,
      now,
    );
    if (!automaticCheckIsDue && !hasEligibleManualCatalogWork) {
      _schedulePeriodicSync(ref.read(syncIntervalMinutesProvider));
      await _resumePlaylistLoads(serverId);
      return state;
    }

    if (automaticCheckIsDue) _busyRetryAt = null;
    _armedBusyRetry = false;
    final result = await _runSync(
      force: false,
      tolerateUnavailableEngine: true,
    );
    // An abandoned run from an earlier session must not schedule this one.
    if (generation != _sessionGeneration) return result;
    if (automaticCheckIsDue && result.completedAt != null) {
      if (_armedBusyRetry || result.needsBusyRetry) {
        // Armed its quick retry in _runSyncOnce; keep it.
      } else if (result.planReason == 'leaseHeld') {
        await _scheduleAfterLeaseExpiry(interval);
      } else {
        await _recordAutomaticCheckCompletion(interval);
      }
    }
    if (ref.mounted) {
      _schedulePeriodicSync(ref.read(syncIntervalMinutesProvider));
    }
    return result;
  }

  /// The mobile-data consent holds only for the server it was given for.
  Future<void> _resumeActivePlaylistLoads({
    int? consentedFor,
    bool serverBack = false,
  }) async {
    if (!ref.mounted) return;
    final id = ref.read(serverConfigStateProvider).asData?.value?.id;
    if (id == null) return;
    await _resumePlaylistLoads(
      id,
      meteredAllowed: consentedFor == id,
      serverBack: serverBack,
    );
  }

  /// Playlists still queued load at app start, also with no check due (#1596).
  Future<void> _resumePlaylistLoads(
    int serverId, {
    bool meteredAllowed = false,
    bool serverBack = false,
  }) async {
    if (!ref.mounted || _standDownForDamage()) return;
    final generation = _sessionGeneration;
    // A server known to be offline is not asked, as by the startup pass.
    if (ref.read(serverReachabilityControllerProvider).status ==
        ServerReachabilityStatus.offline) {
      return;
    }
    try {
      // Before the look for queued rows: those in backoff are not among them.
      if (serverBack) {
        final engine = ref.read(librarySyncEngineProvider);
        // With nothing held back, the startup pass does the resuming.
        if (engine is! AdaptiveLibrarySyncCoordinator ||
            !await engine.releaseUnanswered() ||
            !ref.mounted) {
          return;
        }
      }
      final dao = ref.read(navisDatabaseProvider).librarySyncDao;
      // Nothing queued: no engine is built for it.
      if (!await dao.hasWaitingPlaylistLoad(serverId, now: DateTime.now())) {
        return;
      }
      if (!ref.mounted || await _setupPending()) return;
      // Nothing loads into a library a cache renewal is about to erase.
      if (await _holdForCacheRenewal() ||
          !ref.mounted ||
          _startupSyncSuppressed ||
          generation != _sessionGeneration) {
        return;
      }
      final engine = ref.read(librarySyncEngineProvider);
      if (engine is AdaptiveLibrarySyncCoordinator) {
        await engine.resumePlaylistLoads(meteredAllowed: meteredAllowed);
      }
    } on Object catch (error) {
      if (_standDownForDamage(error)) return;
      AppLogger.warning(
        'Could not resume the queued playlists: ${error.runtimeType}.',
      );
    }
  }

  /// The loads left the lease to the Android worker: the worker watch goes on
  /// with them when it ends.
  Future<void> watchWorkerForPlaylistLoads() async {
    if (!ref.mounted || !_isForeground || _workerReconciliationTimer != null) {
      return;
    }
    final epoch = _workerReconciliationEpoch;
    final before = await _readResumeDataVersion();
    if (!ref.mounted || epoch != _workerReconciliationEpoch) return;
    await _watchResumedWorker(before, epoch, wasActive: true);
  }

  /// A deferred user action must not be held behind a future automatic
  /// deadline. In particular, an offline Check for updates preserves bounded
  /// delta discovery for the next eligible connection. Full repair remains
  /// deliberately excluded because it always requires another explicit Repair
  /// Library action.
  Future<bool> _hasEligibleManualCatalogWork(int serverId, DateTime now) async {
    final work = await ref
        .read(navisDatabaseProvider)
        .librarySyncDao
        .getRunnableWork(serverId: serverId, now: now, limit: 8);
    return work.any(
      (item) =>
          item.entityId.isEmpty &&
          item.kind != LibrarySyncPlanKind.fullRepair.name &&
          item.priority >= 60,
    );
  }

  /// A required cache renewal replaces the whole library, so no automatic sync
  /// runs on the old one, also while the app is open without a server. Waits for
  /// the decision, which itself waits for any sync started meanwhile. Reads at
  /// call time only: that decision reads this controller, so listening to it
  /// would be a circular dependency.
  Future<bool> _holdForCacheRenewal() async {
    // A reset the person asked for: only its own screen syncs while it is open.
    const resets = [
      RequiredLibraryRebuildReason.manualCacheReset,
      RequiredLibraryRebuildReason.playbackRecovery,
    ];
    if (resets.any(
      (reason) =>
          ref.read(requiredLibraryRebuildControllerProvider(reason).exists),
    )) {
      // That screen resumes it when it ends.
      _heldForCacheRenewal = true;
      return true;
    }
    if (ref.read(cacheSystemUpgradeRequiredProvider) == null) {
      try {
        await ref.read(cacheSystemUpgradeNeededProvider.future);
      } on Object {
        // The provider below turns a failed check into a required renewal.
      }
      if (!ref.mounted) return true;
    }
    final held = ref.read(cacheSystemUpgradeRequiredProvider) == true;
    // Only resumeAfterCacheRenewal clears it: a later caller must not.
    if (held) _heldForCacheRenewal = true;
    return held;
  }

  /// Runs the automatic pass that stood down for a cache renewal, now done, or
  /// for a reset screen, now closed.
  void resumeAfterCacheRenewal() {
    if (!ref.mounted || !_heldForCacheRenewal) return;
    _heldForCacheRenewal = false;
    _schedulePeriodicSync(ref.read(syncIntervalMinutesProvider));
    _scheduleStartupSync();
  }

  Future<bool> _setupPending() async {
    final config = ref.read(serverConfigStateProvider).asData?.value;
    return config != null &&
        await isInitialCatalogSetupPending(
          ref.read(navisDatabaseProvider),
          config,
        );
  }

  Future<void> _writeNextAutomaticCheck(
    int serverId,
    ServerConfigModel config,
    DateTime? next,
  ) async {
    await ref
        .read(navisDatabaseProvider)
        .librarySyncDao
        .setNextAutomaticCheckAt(
          serverId: serverId,
          nextAutomaticCheckAt: next,
        );
    _busyRetryAt = null;
    if (ref.mounted && _sessionFingerprint == _toSessionFingerprint(config)) {
      state = state.copyWith(
        nextAutomaticCheckAt: next,
        clearNextAutomaticCheckAt: next == null,
      );
    }
  }

  Future<DateTime?> _ensureAutomaticCheckSchedule(Duration interval) async {
    final config = ref.read(serverConfigStateProvider).asData?.value;
    final serverId = config?.id;
    if (serverId == null) {
      return null;
    }
    final busyRetryAt = _busyRetryAt;
    if (busyRetryAt != null) return busyRetryAt;
    final dao = ref.read(navisDatabaseProvider).librarySyncDao;
    final persisted = await dao.getOrCreateState(serverId);
    final existing = persisted.nextAutomaticCheckAt;
    if (!ref.mounted) return existing;
    final now = DateTime.now().toUtc();
    final anchor = persisted.lastCheckedAt ?? config?.lastSynced;
    var next = existing ?? (anchor == null ? now : anchor.add(interval));
    // A clock set back leaves a time further ahead than the interval. Not
    // before the settings load: until then [interval] is only the default.
    // Read here: [interval] may be the default from before the settings loaded.
    final latest = now.add(ref.read(syncIntervalDurationProvider) ?? interval);
    if (next.isAfter(latest)) {
      _checkTimeUnlimited = !ref.read(appSettingsProvider).hasValue;
      if (!_checkTimeUnlimited) next = latest;
    }
    if (next == existing) return next;
    await _writeNextAutomaticCheck(serverId, config!, next);
    return next;
  }

  Future<void> _recordAutomaticCheckCompletion(Duration interval) async {
    final config = ref.read(serverConfigStateProvider).asData?.value;
    final serverId = config?.id;
    if (serverId == null) {
      return;
    }
    final next = DateTime.now().toUtc().add(interval);
    await _writeNextAutomaticCheck(serverId, config!, next);
  }

  /// How soon a retry may run, so it can't spin.
  @visibleForTesting
  static Duration automaticRetryFloor = const Duration(seconds: 30);

  /// [wanted] limited to between 30 s from now (so a retry can't spin) and one
  /// normal interval from now.
  DateTime _clampNextCheck(DateTime wanted, Duration interval) {
    final now = DateTime.now().toUtc();
    final earliest = now.add(automaticRetryFloor);
    final latest = now.add(interval);
    return wanted.isBefore(earliest)
        ? earliest
        : (wanted.isAfter(latest) ? latest : wanted);
  }

  /// A lock timeout is contention that usually clears at once: persist the
  /// retry time and re-arm the periodic timer for it. Best-effort, because the
  /// write follows the same contention; the timer is re-armed either way.
  Future<void> _armBusyRetry(int serverId, DateTime at) async {
    final config = ref.read(serverConfigStateProvider).asData?.value;
    // Set before the first await: the deadline reads must see it even if the
    // write below fails; a successful write clears it.
    _busyRetryAt = at;
    try {
      if (config != null) await _writeNextAutomaticCheck(serverId, config, at);
    } on Object catch (error) {
      AppLogger.warning(
        'Could not persist the sync retry time: ${error.runtimeType}.',
      );
    }
    if (ref.mounted) {
      _schedulePeriodicSync(ref.read(syncIntervalMinutesProvider), at: at);
    }
  }

  /// Another engine's lease (possibly orphaned by a killed or frozen worker)
  /// blocked a due check. Retry once it can be taken over, never later than the
  /// normal cadence.
  Future<void> _scheduleAfterLeaseExpiry(Duration interval) async {
    final config = ref.read(serverConfigStateProvider).asData?.value;
    final serverId = config?.id;
    if (serverId == null) {
      return;
    }
    final lease = await ref
        .read(navisDatabaseProvider)
        .librarySyncDao
        .getExecutionLease(serverId);
    final now = DateTime.now().toUtc();
    final atExpiry = (lease?.expiresAt.toUtc() ?? now).add(
      const Duration(seconds: 5),
    );
    // A live worker's heartbeats keep extending its expiry, so waiting for it
    // could take the whole interval; the app preempts a worker, so retry soon.
    await _writeNextAutomaticCheck(
      serverId,
      config!,
      _clampNextCheck(
        lease?.ownerKind == 'androidWorker' ? now : atExpiry,
        interval,
      ),
    );
  }

  Future<LibrarySyncState> _runSync({
    required bool force,
    required bool tolerateUnavailableEngine,
    bool forceFull = false,
    bool allowMeteredBroadOverride = false,
    SyncRunOrigin repairOrigin = SyncRunOrigin.settingsRepair,
    HeldDeletionConfirmation? confirmation,
  }) async {
    final priority = forceFull
        ? 2
        : force
        ? 1
        : 0;
    return await _joinOrQueueCatalogSync(
      priority: priority,
      start: () {
        final session = _sessionGeneration;
        return _runSyncOnce(
          priority: priority,
          force: force,
          tolerateUnavailableEngine: tolerateUnavailableEngine,
          forceFull: forceFull,
          allowMeteredBroadOverride: allowMeteredBroadOverride,
          repairOrigin: repairOrigin,
          confirmation: confirmation,
        ).whenComplete(() {
          // However an ordinary check ends, also by throwing. Not awaited:
          // the step rechecks what it needs in one transaction.
          if (!forceFull && ref.mounted && session == _sessionGeneration) {
            unawaited(_endCutOffReset());
          }
        });
      },
    );
  }

  /// Whether catalog work is in flight, including its tail (auxiliary drain
  /// and post-processing) after the status has left running.
  bool get hasActiveCatalogSync => _activeCatalogSync != null;

  /// The engine, only if one was built: asking must not build the API client.
  AdaptiveLibrarySyncCoordinator? get _runningCoordinator {
    if (!ref.exists(librarySyncEngineProvider)) return null;
    final engine = ref.read(librarySyncEngineProvider);
    return engine is AdaptiveLibrarySyncCoordinator ? engine : null;
  }

  /// Playlist contents still loading behind a finished sync (#1596).
  bool get isLoadingPlaylists =>
      _runningCoordinator?.isLoadingPlaylists ?? false;

  Future<void> waitForPlaylistLoads() async =>
      _runningCoordinator?.playlistLoads;

  /// Waits for active catalog work and any successor queued while waiting.
  /// Failed earlier runs do not prevent setup from starting its own catalog.
  Future<void> waitForActiveCatalogSync() async {
    while (true) {
      final active = _activeCatalogSync;
      if (active == null) return;
      try {
        await active;
      } on Object {
        // Setup must select its own request from the resulting persisted state.
      }
      if (identical(_activeCatalogSync, active)) return;
    }
  }

  /// Coalesces equivalent catalog work while preserving stronger user intent.
  ///
  /// In particular, a manual refresh or repair requested while an automatic
  /// interval check is active must run after that check; returning the weaker
  /// request's result makes an explicit command appear to have succeeded
  /// without ever performing its requested work.
  Future<LibrarySyncState> _joinOrQueueCatalogSync({
    required int priority,
    required Future<LibrarySyncState> Function() start,
  }) {
    final active = _activeCatalogSync;
    final activePriority = _activeCatalogSyncPriority;
    if (active != null &&
        activePriority != null &&
        activePriority >= priority) {
      return active;
    }

    final generation = _cancellationGeneration;
    Future<LibrarySyncState> startUnlessCancelled() async {
      if (!ref.mounted || generation != _cancellationGeneration) {
        // A superseded predecessor left the status running for this run.
        if (ref.mounted && state.isRunning) {
          state = state.copyWith(
            status: LibrarySyncStatus.cancelled,
            stage: LibrarySyncStage.completed,
            completedAt: DateTime.now(),
          );
          unawaited(ref.read(librarySyncNotifierProvider).dismissProgress());
        }
        return _cancelledState();
      }
      return await start();
    }

    final task = active == null
        ? startUnlessCancelled()
        : active.then<LibrarySyncState>(
            (_) => startUnlessCancelled(),
            onError: (error, _) => startUnlessCancelled(),
          );
    _activeCatalogSync = task;
    _activeCatalogSyncPriority = priority;
    // The last run in the chain must leave a final status: runs publish
    // nothing while a successor is queued, and a throw or early return skips
    // their own terminal publish (#890).
    void finish(
      LibrarySyncStatus status, {
      bool failed = false,
      bool damaged = false,
    }) {
      if (!identical(_activeCatalogSync, task)) return;
      _activeCatalogSync = null;
      _activeCatalogSyncPriority = null;
      if (!ref.mounted || !state.isRunning) return;
      state = state.copyWith(
        status: status,
        stage: LibrarySyncStage.completed,
        completedAt: DateTime.now(),
        failureCategory: failed ? 'sync' : null,
        errorMessage: failed ? librarySyncFailureMessage : null,
        planReason: damaged ? databaseDamageDeferral.planReason : null,
        clearPlanKind: damaged,
      );
      unawaited(ref.read(librarySyncNotifierProvider).dismissProgress());
    }

    return task.then<LibrarySyncState>(
      (result) {
        finish(result.isRunning ? LibrarySyncStatus.skipped : result.status);
        return result;
      },
      onError: (Object error, StackTrace stack) {
        // The damage surfacing mid-run is a stand-down, not a failed sync.
        if (_standDownForDamage(error)) {
          finish(LibrarySyncStatus.deferred, damaged: true);
          return databaseDamageDeferral;
        }
        finish(LibrarySyncStatus.failed, failed: true);
        Error.throwWithStackTrace(error, stack);
      },
    );
  }

  /// Target hydration is page-scoped. It may share a durable executor with
  /// catalog sync, but it must not share catalog UI state or satisfy a catalog
  /// request. Dedupe only the same durable target key.
  Future<LibrarySyncState> _joinOrStartTargetSync(
    LibrarySyncTarget target,
    Future<LibrarySyncState> Function() start, {
    bool requireFresh = false,
  }) {
    final key = librarySyncTargetWorkKey(target);
    final active = _activeTargetSyncs[key];
    if (active != null && !requireFresh) {
      return active;
    }
    final generation = _cancellationGeneration;
    Future<LibrarySyncState> startUnlessCancelled() async {
      if (!ref.mounted || generation != _cancellationGeneration) {
        return _cancelledState();
      }
      return await start();
    }

    final task = active == null
        ? startUnlessCancelled()
        : active.then(
            (_) => startUnlessCancelled(),
            onError: (Object error, StackTrace stack) => startUnlessCancelled(),
          );
    _activeTargetSyncs[key] = task;
    return task.whenComplete(() {
      if (identical(_activeTargetSyncs[key], task)) {
        unawaited(_activeTargetSyncs.remove(key));
      }
    });
  }

  Future<LibrarySyncState> _runSyncOnce({
    required int priority,
    required bool force,
    required bool tolerateUnavailableEngine,
    required bool forceFull,
    required bool allowMeteredBroadOverride,
    required SyncRunOrigin repairOrigin,
    HeldDeletionConfirmation? confirmation,
  }) async {
    // This run stands in for a pending stale retry.
    _staleRetryTimer?.cancel();
    if (_standDownForDamage()) return databaseDamageDeferral;
    final engine = ref.read(librarySyncEngineProvider);
    final notifier = ref.read(librarySyncNotifierProvider);
    final generation = _sessionGeneration;
    final cancellationGenAtStart = _cancellationGeneration;
    if (engine == null) {
      if (tolerateUnavailableEngine) {
        // Startup/periodic work is not a user-visible failed sync merely
        // because the credential-backed API provider is still initializing.
        return state;
      }
      state = state.copyWith(
        status: LibrarySyncStatus.failed,
        stage: LibrarySyncStage.completed,
        completedAt: DateTime.now(),
        errorMessage: 'Metadata sync unavailable for current session.',
        clearRunIdentity: true,
        apiRequests: 0,
        endpointRequests: const {},
        apiRetries: 0,
        apiFailures: 0,
        lastRunBytes: 0,
        dbWriteBatches: 0,
        clearAverageLatencyMs: true,
      );
      return state;
    }

    final setupConfig = ref.read(serverConfigStateProvider).asData?.value;
    final completingSetup = setupConfig?.id != null && await _setupPending();
    if (!ref.mounted || generation != _sessionGeneration) return state;
    final stateBeforeRequest = state;
    // Planning performs durable work before its first detailed frame. Make an
    // explicit rescan visibly running immediately instead of leaving the UI
    // idle between the shortcut and catalog collection.
    state = state.copyWith(
      status: LibrarySyncStatus.running,
      stage: LibrarySyncStage.preparing,
      clearRunIdentity: true,
      apiRequests: 0,
      endpointRequests: const {},
      apiRetries: 0,
      apiFailures: 0,
      lastRunBytes: 0,
      dbWriteBatches: 0,
      clearAverageLatencyMs: true,
      mode: forceFull
          ? LibrarySyncMode.forceFull
          : force
          ? LibrarySyncMode.incremental
          : state.mode,
      metadataReady: false,
      isHydrating: false,
      fastPathActive: false,
      clearProcessed: true,
      clearTotal: true,
      clearHydratedAlbums: true,
      clearPendingHydrationCount: true,
      onlyIncompleteAlbumDetails: false,
      catalogPublishedThisRun: false,
      startedAt: DateTime.now(),
      clearCompletedAt: true,
      clearErrorMessage: true,
      clearHydrationThroughput: true,
      planKind: forceFull
          ? LibrarySyncPlanKind.fullRepair
          : force
          ? LibrarySyncPlanKind.deltaReconcile
          : state.planKind,
      clearPlanReason: true,
      clearCandidateGeneration: true,
      clearCandidateStatus: true,
    );
    unawaited(notifier.showProgress(state));

    final result = await _executeSync(
      engine: engine,
      force: force,
      forceFull: forceFull,
      allowMeteredBroadOverride: allowMeteredBroadOverride,
      repairOrigin: repairOrigin,
      confirmation: confirmation,
      generation: generation,
      onProgressExternal: (progress) {
        if (progress.status == LibrarySyncStatus.running) {
          unawaited(notifier.showProgress(progress));
        }
      },
    );
    // A session change while the engine ran (sign-out abandons a slow cancel)
    // has reset this controller for the next session: do not overwrite it.
    if (!ref.mounted || generation != _sessionGeneration) {
      return result;
    }
    // Damage landed during the run: publish the stand-down before any further
    // database read, which would throw.
    if (result.planReason == databaseDamageDeferral.planReason) {
      state = state.copyWith(
        status: LibrarySyncStatus.deferred,
        stage: LibrarySyncStage.completed,
        planReason: result.planReason,
        clearPlanKind: true,
        clearErrorMessage: true,
      );
      unawaited(notifier.dismissProgress());
      return databaseDamageDeferral;
    }
    if (completingSetup &&
        (isCompletedInitialSyncRun(result) ||
            isUsableIncompleteAlbumSyncRun(result))) {
      await recordInitialCatalogReadiness(
        database: ref.read(navisDatabaseProvider),
        serverId: setupConfig!.id!,
        result: result,
        syncModelVersion: ref.read(requiredLibrarySyncModelVersionProvider),
        cacheEpoch: await ref.read(libraryCacheEpochProvider.future),
      );
      if (!ref.mounted) return result;
    }
    if (result.status == LibrarySyncStatus.succeeded &&
        result.startedAt != null) {
      final aliases = await ref
          .read(navisDatabaseProvider)
          .songIdentityDao
          .getAliasesMatchedSince(result.startedAt!);
      if (aliases.isNotEmpty) {
        SongIdentityCacheEpoch.invalidate();
        await ref.read(audioHandlerProvider)?.applySongIdentityAliases(
          <String, String>{
            for (final alias in aliases) alias.oldSongId: alias.canonicalSongId,
          },
        );
      }
    }

    // A run that wrote songs (a promoted snapshot or hydrated albums), even
    // one that then failed, may carry new ReplayGain; queued songs take it
    // from the next song on.
    if (result.catalogPublishedThisRun || (result.hydratedAlbums ?? 0) > 0) {
      _refreshQueuedReplayGain();
    }

    // A no-op automatic pass must never erase a failure the user still needs
    // to see and retry.  This commonly happened when startup/periodic work
    // joined after a transient failure and returned `skipped`.
    final preserveFailure =
        !force &&
        stateBeforeRequest.status == LibrarySyncStatus.failed &&
        // A silent failure is not shown, so there is nothing to preserve.
        !stateBeforeRequest.isSilentFailure &&
        (result.status == LibrarySyncStatus.skipped ||
            result.status == LibrarySyncStatus.deferred ||
            result.status == LibrarySyncStatus.cancelled);
    // Only this pass's own lock timeout arms the quick retry (a joined state
    // never does). With no automatic interval nothing would ever retry: a
    // failure then shows as an ordinary one, a deferral stays a plain deferral.
    final interval = ref.read(syncIntervalDurationProvider);
    final silent = result.isSilentFailure;
    final stale = silent && result.failureCategory == 'staleClient';
    // No automatic schedule would bring a stale run back, so it gets a timer.
    if (stale && interval == null) {
      bool superseded() =>
          !ref.mounted ||
          generation != _sessionGeneration ||
          cancellationGenAtStart != _cancellationGeneration;
      void arm(Duration wait) {
        _staleRetryTimer?.cancel();
        _staleRetryTimer = Timer(wait, () async {
          if (superseded()) return;
          // A reset screen is open or a renewal is due: ask again later.
          final held = await _holdForCacheRenewal();
          if (superseded()) return;
          if (held) return arm(databaseBusyRetryDelay);
          unawaited(
            _runSync(
              force: force,
              tolerateUnavailableEngine: true,
              forceFull: forceFull,
              allowMeteredBroadOverride: allowMeteredBroadOverride,
              repairOrigin: repairOrigin,
              confirmation: confirmation,
            ),
          );
        });
      }

      final due = result.nextRetryAt?.difference(DateTime.now());
      arm(due ?? databaseBusyRetryDelay);
    }
    final shown = silent && !stale && interval == null
        ? result.copyWith(
            failureCategory: 'sync',
            errorMessage: librarySyncFailureMessage,
          )
        : result;
    final busyRetryAt = result.needsBusyRetry && interval != null
        ? _clampNextCheck(
            result.nextRetryAt?.toUtc() ?? DateTime.now().toUtc(),
            interval,
          )
        : null;
    // A stronger request queued behind this run publishes the one terminal
    // state, so the status stays running across the handoff (#890). A cancel
    // still publishes: nothing queued will run.
    bool superseded() =>
        (_activeCatalogSyncPriority ?? -1) > priority &&
        result.status != LibrarySyncStatus.cancelled &&
        cancellationGenAtStart == _cancellationGeneration;
    if (preserveFailure) {
      if (!superseded()) state = stateBeforeRequest;
      // The kept failure stays visible; the deferral still needs its retry.
      final preservedServerId = ref
          .read(serverConfigStateProvider)
          .asData
          ?.value
          ?.id;
      if (busyRetryAt != null && preservedServerId != null) {
        _armedBusyRetry = true;
        _trackSyncStateTask(_armBusyRetry(preservedServerId, busyRetryAt));
      }
      return stateBeforeRequest;
    }
    // The engine owns catalog result fields, but both deadlines are durable
    // scheduler inputs. Engine results do not carry the automatic deadline,
    // and a run can start before the persisted row has been loaded, so the
    // terminal status mirrors the row the timer and circuit will consult.
    final serverId = ref.read(serverConfigStateProvider).asData?.value?.id;
    final persisted = serverId == null
        ? null
        : await ref
              .read(navisDatabaseProvider)
              .librarySyncDao
              .getOrCreateState(serverId);
    if (!ref.mounted || generation != _sessionGeneration) {
      return shown;
    }
    // Re-evaluated after the await: a request queued meanwhile still counts.
    if (superseded()) {
      if (busyRetryAt != null && serverId != null) {
        _armedBusyRetry = true;
        _trackSyncStateTask(_armBusyRetry(serverId, busyRetryAt));
      }
      return shown;
    }
    state = persisted == null
        ? _withStamps(
            shown,
            checked: state.lastCheckedAt,
            catalog: state.lastCatalogUpdatedAt,
            auxiliary: state.lastAuxiliarySyncedAt,
          ).copyWith(
            nextAutomaticCheckAt: busyRetryAt ?? state.nextAutomaticCheckAt,
          )
        : _withStamps(
            shown,
            checked: persisted.lastCheckedAt,
            catalog: persisted.lastCatalogSyncedAt,
            auxiliary: persisted.lastAuxiliarySyncedAt,
          ).copyWith(
            nextAutomaticCheckAt: busyRetryAt ?? persisted.nextAutomaticCheckAt,
            clearNextAutomaticCheckAt:
                busyRetryAt == null && persisted.nextAutomaticCheckAt == null,
            nextRetryAt: persisted.nextEligibleAt,
            clearNextRetryAt: persisted.nextEligibleAt == null,
          );
    switch (shown.status) {
      case LibrarySyncStatus.succeeded:
      case LibrarySyncStatus.partial:
        unawaited(notifier.showComplete(shown));
      case LibrarySyncStatus.failed when !shown.isSilentFailure:
        unawaited(notifier.showFailed(shown));
      case LibrarySyncStatus.failed:
      case LibrarySyncStatus.skipped:
      case LibrarySyncStatus.deferred:
      case LibrarySyncStatus.cancelled:
      case LibrarySyncStatus.idle:
        unawaited(notifier.dismissProgress());
      case LibrarySyncStatus.running:
        break;
    }
    // After the final state is published: the write runs right after a lock
    // timeout and may fail too. The retry then only re-arms the timer.
    if (busyRetryAt != null && serverId != null) {
      _armedBusyRetry = true;
      // Not awaited: the caller already has its result.
      _trackSyncStateTask(_armBusyRetry(serverId, busyRetryAt));
    }

    return shown;
  }

  String _toSessionFingerprint(ServerConfigModel config) {
    return '${config.url}|${config.username}|${config.apiVersion}|${config.useLegacyAuth}';
  }

  void _addPriorityAlbum(String albumId) {
    final normalized = albumId.trim();
    if (normalized.isEmpty) {
      return;
    }
    _priorityAlbumIds.remove(normalized);
    _priorityAlbumIds.addFirst(normalized);
    while (_priorityAlbumIds.length > _maxPriorityAlbums) {
      _priorityAlbumIds.removeLast();
    }
  }

  /// An ordinary check ends a cut-off reset once the library holds an album:
  /// it runs only where no rebuild page holds the app. The next start then
  /// shows none, which would approve a held deletion by itself, and Settings >
  /// Sync asks (#1854). An update still due keeps its marker. A process killed
  /// during that first check keeps it too (accepted).
  Future<void> _endCutOffReset() async {
    // Never in place of the run's own result or error.
    try {
      final serverId = ref.read(serverConfigStateProvider).asData?.value?.id;
      final database = ref.read(navisDatabaseProvider);
      final versions = database.cacheSystemStateDao;
      const marker = CacheSystemStateDao.renewalStartedId;
      if (serverId == null || await versions.getVersion(id: marker) == null) {
        return;
      }
      final epoch = await ref.read(libraryCacheEpochProvider.future);
      if (!ref.mounted) return;
      await database.transaction(() async {
        // With the app version unreadable, a marker equal to the stored
        // version is a reset's own: a due update's names a newer one.
        // An erase leaves no confirmed album: one made since this run ended
        // keeps its marker.
        final due = epoch ?? await versions.getVersion(id: marker);
        if (due != null &&
            await versions.getVersion() == due &&
            await database.libraryDao.hasConfirmedAlbum(serverId: serverId)) {
          await versions.clearVersion(id: marker);
        }
      });
    } on Object catch (error) {
      AppLogger.warning('Ending a cut-off reset failed: ${error.runtimeType}.');
    }
  }

  Future<LibrarySyncState> _executeSync({
    required LibrarySyncEngine engine,
    required bool force,
    required bool forceFull,
    required bool allowMeteredBroadOverride,
    required SyncRunOrigin repairOrigin,
    required HeldDeletionConfirmation? confirmation,
    required int generation,
    required void Function(LibrarySyncState progress) onProgressExternal,
  }) {
    // Engines report progress per artist or album batch, and every published
    // state rebuilds each listener (shell, Home, Library). Status and stage
    // changes publish immediately; count-only updates at most every 250 ms.
    // A held update is dropped once the run returns, because the caller
    // publishes the final result itself.
    final throttle = LatestValueThrottle<LibrarySyncState>(
      interval: librarySyncProgressPublishInterval,
      onPublish: (progress) {
        // The trailing timer can fire after sign-out reset the controller.
        if (ref.mounted && generation == _sessionGeneration) {
          // Engine progress never carries the controller-owned automatic
          // deadline; keep it visible while the run is active.
          state = _withStamps(
            progress.copyWith(nextAutomaticCheckAt: state.nextAutomaticCheckAt),
            checked: state.lastCheckedAt,
            catalog: state.lastCatalogUpdatedAt,
            auxiliary: state.lastAuxiliarySyncedAt,
          );
        }
      },
    );

    void updateProgress(LibrarySyncState progress) {
      // A run abandoned by sign-out must not repost the notification sign-out
      // dismissed, or overwrite the next session's state.
      if (generation != _sessionGeneration) return;
      onProgressExternal(progress);
      // Terminal frames are not published: the caller publishes the result
      // once the run (and any queued successor) is done.
      if (progress.status != LibrarySyncStatus.running) return;
      final current = ref.mounted ? state : null;
      throttle.add(
        progress,
        urgent:
            current == null ||
            current.status != progress.status ||
            current.stage != progress.stage,
      );
    }

    return _runSyncEngine(
      engine: engine,
      force: force,
      forceFull: forceFull,
      allowMeteredBroadOverride: allowMeteredBroadOverride,
      repairOrigin: repairOrigin,
      confirmation: confirmation,
      updateProgress: updateProgress,
    ).whenComplete(throttle.close);
  }

  Future<LibrarySyncState> _runSyncEngine({
    required LibrarySyncEngine engine,
    required bool force,
    required bool forceFull,
    required bool allowMeteredBroadOverride,
    required SyncRunOrigin repairOrigin,
    required HeldDeletionConfirmation? confirmation,
    required void Function(LibrarySyncState progress) updateProgress,
  }) {
    final request = forceFull
        ? LibrarySyncRequest(
            origin: repairOrigin,
            intent: SyncRunIntent.repairLibrary,
            grant: allowMeteredBroadOverride
                ? SyncNetworkGrant.broadMeteredOnce
                : SyncNetworkGrant.none,
            confirmsHeldDeletion: confirmation,
          )
        : force
        ? LibrarySyncRequest.checkForUpdates(
            grant: allowMeteredBroadOverride
                ? SyncNetworkGrant.broadMeteredOnce
                : SyncNetworkGrant.boundedMeteredDiscovery,
          )
        : const LibrarySyncRequest.automatic();
    return engine.requestSync(
      request,
      priorityAlbumIds: _priorityAlbumIds,
      onProgress: updateProgress,
    );
  }

  void _onAppBackgrounded() {
    if (_isForeground) {
      // Desktop: time away counts from losing focus, not from hiding.
      _backgroundedAt = _unfocusedAt ?? ref.read(nowProvider)();
      _pausedDataVersion =
          ref.read(serverConfigStateProvider).asData?.value == null
          ? null
          : _readResumeDataVersion();
    }
    _isForeground = false;
    _unfocusedAt = null;
    _cancelWorkerReconciliation();
    ref.read(librarySyncForegroundProvider.notifier).setForeground(false);
    _cancelPeriodicSync();
  }

  Future<int?> _readResumeDataVersion() async {
    try {
      return await ref
          .read(navisDatabaseProvider)
          .readDataVersion()
          .timeout(const Duration(seconds: 1));
    } on Object catch (error) {
      AppLogger.warning(
        'Resume database check unavailable: ${error.runtimeType}',
      );
      return null;
    }
  }

  void _onAppResumed() {
    final wasForeground = _isForeground;
    _isForeground = true;
    ref.read(librarySyncForegroundProvider.notifier).setForeground(true);
    if (wasForeground) return;
    final pausedVersion = _pausedDataVersion;
    _pausedDataVersion = null;
    _cancelWorkerReconciliation();
    unawaited(
      _reconcileDatabaseOnResume(pausedVersion, _workerReconciliationEpoch),
    );
    _startResumeReconciliation();
  }

  /// Desktop focus flip of a visible window: foreground stays true, so only
  /// the time-based refresh (update check, network) and the one-shot periodic
  /// timer, which can fire late after a lock or sleep, are redone. Its 30 s
  /// threshold measures from the focus loss.
  void _onWindowFocusChanged(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      _unfocusedAt ??= ref.read(nowProvider)();
    } else if (state == AppLifecycleState.resumed && _unfocusedAt != null) {
      _backgroundedAt = _unfocusedAt;
      _unfocusedAt = null;
      ref.read(desktopWindowReturnProvider.notifier).count();
      _startResumeReconciliation();
    }
  }

  void _startResumeReconciliation() {
    _resumeReconciliation ??= _reconcileOnResume().whenComplete(() {
      _resumeReconciliation = null;
      if (ref.mounted && _isForeground) {
        _schedulePeriodicSync(ref.read(syncIntervalMinutesProvider));
      }
    });
    unawaited(_resumeReconciliation);
  }

  void _cancelWorkerReconciliation() {
    _workerReconciliationEpoch++;
    _workerReconciliationTimer?.cancel();
    _workerReconciliationTimer = null;
  }

  Future<bool> _workerMayCommit(ServerConfigModel config) async {
    final serverId = config.id;
    if (serverId == null) return false;
    final database = ref.read(navisDatabaseProvider);
    final lease = await database.librarySyncDao.getExecutionLease(serverId);
    final persisted = await (database.select(
      database.librarySyncStateTable,
    )..where((row) => row.serverId.equals(serverId))).getSingleOrNull();
    final now = ref.read(nowProvider)();
    if (lease?.ownerKind == 'androidWorker' && lease!.expiresAt.isAfter(now)) {
      return true;
    }
    final started = persisted?.androidWorkerStartedAt;
    final completed = persisted?.androidWorkerCompletedAt;
    // The worker writes its start before acquiring the lease. Bound stale
    // starts by the native eight-minute run budget plus shutdown grace.
    return started != null &&
        (completed == null || completed.isBefore(started)) &&
        now.difference(started) < const Duration(minutes: 9);
  }

  /// Not awaited, like the alias remap: it runs as a queue edit, and nothing
  /// here depends on it.
  void _refreshQueuedReplayGain() {
    unawaited(
      ref
          .read(audioHandlerProvider)
          ?.refreshQueuedSongReplayGain()
          .catchError(
            (Object error) =>
                AppLogger.debug('Queued ReplayGain refresh skipped: $error'),
          ),
    );
  }

  Future<int?> _reconcileExternalDatabaseChanges(int? before) async {
    final fingerprint = _sessionFingerprint;
    final after = await _readResumeDataVersion();
    if (!ref.mounted || !_isForeground || fingerprint != _sessionFingerprint) {
      return after;
    }
    // Unknown baseline is conservative: don't retain potentially stale views.
    final changed = before == null || after == null || before != after;
    if (changed) {
      final database = ref.read(navisDatabaseProvider);
      database.invalidateExternalChanges();
      SongIdentityCacheEpoch.invalidate();
      final aliases = await database.songIdentityDao.getAliases().timeout(
        const Duration(seconds: 1),
      );
      if (!ref.mounted ||
          !_isForeground ||
          fingerprint != _sessionFingerprint) {
        return after;
      }
      await ref.read(audioHandlerProvider)?.applySongIdentityAliases({
        for (final alias in aliases) alias.oldSongId: alias.canonicalSongId,
      });
      // The background worker may have synced new ReplayGain.
      _refreshQueuedReplayGain();
      final config = ref.read(serverConfigStateProvider).asData?.value;
      if (config != null) {
        await _loadPersistedSyncState(
          config,
          schedule: false,
        ).timeout(const Duration(seconds: 1));
      }
    }
    return after;
  }

  Future<void> _watchResumedWorker(
    int? before,
    int epoch, {
    bool wasActive = false,
    DateTime? retryUntil,
  }) async {
    if (!ref.mounted || !_isForeground || epoch != _workerReconciliationEpoch) {
      return;
    }
    final config = ref.read(serverConfigStateProvider).asData?.value;
    if (config == null) return;
    final retryDeadline =
        retryUntil ?? ref.read(nowProvider)().add(const Duration(minutes: 9));
    var keepWatching = wasActive;
    var after = before;
    try {
      // Read completion first, then data_version: even a worker that releases
      // its lease between these reads gets one final database reconciliation.
      final active = await _workerMayCommit(config)
          .timeout(const Duration(seconds: 1));
      keepWatching = keepWatching || active;
      if (!ref.mounted ||
          !_isForeground ||
          epoch != _workerReconciliationEpoch) {
        return;
      }
      after = await _reconcileExternalDatabaseChanges(before);
      keepWatching = active && ref.read(nowProvider)().isBefore(retryDeadline);
    } on Object catch (error) {
      AppLogger.warning(
        'Worker reconciliation unavailable: ${error.runtimeType}',
      );
      // Retain the old baseline so a transient alias/read failure retries the
      // same committed change, even if the worker has just finished.
      keepWatching =
          keepWatching &&
          ref.mounted &&
          ref.read(nowProvider)().isBefore(retryDeadline);
    }
    if (!ref.mounted || !_isForeground || epoch != _workerReconciliationEpoch) {
      return;
    }
    if (keepWatching) {
      _workerReconciliationTimer = Timer(const Duration(seconds: 1), () {
        _workerReconciliationTimer = null;
        unawaited(
          _watchResumedWorker(
            after,
            epoch,
            wasActive: true,
            retryUntil: retryDeadline,
          ),
        );
      });
    } else if (config.id case final serverId?) {
      // No worker (any longer): what it left queued, or a hidden app
      // stopped, goes on.
      await _resumePlaylistLoads(serverId);
    }
  }

  Future<void> _reconcileDatabaseOnResume(
    Future<int?>? pausedVersion,
    int epoch,
  ) async {
    AppLogger.startup(StartupEvent.lifecycle, outcome: StartupOutcome.warm);
    // No authenticated profile can have a catalog worker to reconcile. Avoid
    // opening unused persistence merely because Login/teardown resumed.
    if (ref.read(serverConfigStateProvider).asData?.value == null) return;
    int? baseline;
    try {
      final before = await pausedVersion;
      baseline = before;
      if (!ref.mounted ||
          !_isForeground ||
          epoch != _workerReconciliationEpoch) {
        return;
      }
      final after = await _reconcileExternalDatabaseChanges(before);
      if (!ref.mounted ||
          !_isForeground ||
          epoch != _workerReconciliationEpoch) {
        return;
      }
      final changed = before == null || after == null || before != after;
      baseline = after;
      AppLogger.startup(
        StartupEvent.resumeDatabase,
        outcome: changed ? StartupOutcome.changed : StartupOutcome.unchanged,
      );
    } on Object catch (error) {
      AppLogger.startup(
        StartupEvent.resumeDatabase,
        outcome: StartupOutcome.failure,
      );
      AppLogger.warning(
        'Resume library reconciliation failed: ${error.runtimeType}',
      );
    } finally {
      // Worker observation has its own lifecycle, even when this resume joins
      // a pending connection refresh or the first database check failed.
      unawaited(_watchResumedWorker(baseline, epoch));
    }
  }

  Future<void> _reconcileOnResume() async {
    final now = ref.read(nowProvider)();
    final away = now.difference(_backgroundedAt ?? now);
    if (!ref.mounted || away < const Duration(seconds: 30)) {
      return;
    }
    // Coming back to the app re-runs the automatic update check watched by
    // Home and About; the store's throttle decides whether it fetches.
    ref.invalidate(updateProvider);
    if (ref.read(serverConfigStateProvider).asData?.value == null) {
      return;
    }
    await ref.read(networkReconciliationProvider)();
  }

  // ---------------------------------------------------------------------------
  // Periodic background sync
  // ---------------------------------------------------------------------------

  void _onSyncIntervalChanged(int minutes) {
    _trackSyncStateTask(_resetAutomaticCheckSchedule(minutes));
    _trackSyncStateTask(
      _reconcileAndroidBackgroundSchedule(enqueueCatchup: true),
    );
  }

  void _schedulePeriodicSync(int minutes, {DateTime? at}) {
    _cancelPeriodicSync();
    // A damaged database re-arms from the repair's clear (see build).
    if (_startupSyncSuppressed || _standDownForDamage()) return;
    final epoch = _automaticScheduleEpoch;
    _trackSyncStateTask(_armAutomaticCheckTimer(minutes, epoch, at: at));
  }

  void _trackSyncStateTask(Future<void> action) {
    late final Future<void> task;
    task = action.whenComplete(() {
      _syncStateTasks.remove(task);
    });
    _syncStateTasks.add(task);
    unawaited(task);
  }

  /// Arms the timer for the persisted deadline, or for [at] when given.
  Future<void> _armAutomaticCheckTimer(
    int minutes,
    int epoch, {
    DateTime? at,
  }) async {
    final interval = ref.read(syncIntervalDurationProvider);
    if (interval == null || !_isForeground) {
      return; // Manual-only mode or a backgrounded app — no timer.
    }
    if (await _setupPending()) {
      return;
    }
    if (!ref.mounted ||
        _startupSyncSuppressed ||
        epoch != _automaticScheduleEpoch) {
      return;
    }
    final nextCheckAt = at ?? await _ensureAutomaticCheckSchedule(interval);
    if (!ref.mounted || !_isForeground || epoch != _automaticScheduleEpoch) {
      return;
    }
    if (nextCheckAt == null) {
      return;
    }
    final delay = nextCheckAt.difference(DateTime.now().toUtc());
    _periodicSyncTimer = Timer(delay.isNegative ? Duration.zero : delay, () {
      if (epoch != _automaticScheduleEpoch) {
        return;
      }
      AppLogger.debug(
        'Automatic sync deadline reached (interval: ${minutes}m, '
        'foreground=$_isForeground).',
      );
      if (!_isForeground) {
        return;
      }
      unawaited(syncIfStale());
    });
  }

  Future<void> _resetAutomaticCheckSchedule(int minutes) async {
    _cancelPeriodicSync();
    final config = ref.read(serverConfigStateProvider).asData?.value;
    final serverId = config?.id;
    if (serverId == null) {
      _schedulePeriodicSync(minutes);
      return;
    }
    if (_standDownForDamage()) return;
    if (!ref.mounted || _startupSyncSuppressed || await _setupPending()) {
      return;
    }
    // Not syncIntervalDurationProvider: it can still hold the old interval here.
    final next = minutes <= 0
        ? null
        : DateTime.now().toUtc().add(Duration(minutes: minutes));
    await _writeNextAutomaticCheck(serverId, config!, next);
    if (ref.mounted) {
      _schedulePeriodicSync(minutes);
    }
  }

  void _cancelPeriodicSync() {
    _automaticScheduleEpoch++;
    _periodicSyncTimer?.cancel();
    _periodicSyncTimer = null;
  }
}
