import 'dart:async';
import 'dart:ui' show PlatformDispatcher, Size;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/features/cache/data/cache_system_upgrade_service.dart';
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/providers/app_providers.dart';

final libraryCacheResetServiceProvider = Provider<LibraryCacheResetService>((
  ref,
) {
  return LibraryCacheResetService(
    database: ref.watch(navisDatabaseProvider),
    clearCoverArt: () => ref.read(clearCoverArtCachesProvider)(),
    clearIntegrationMatches: () =>
        ref.read(clearIntegrationLibraryCacheProvider)(),
  );
});

final libraryCacheEpochProvider = FutureProvider<int?>((ref) async {
  try {
    final package = await ref
        .watch(packageInfoProvider.future)
        .timeout(const Duration(seconds: 5));
    return CacheSystemUpgradeService.epochFromVersion(package.version);
  } on Object catch (error) {
    AppLogger.warning('Library cache epoch unavailable: ${error.runtimeType}.');
    return null;
  }
});

final cacheSystemUpgradeServiceProvider = Provider<CacheSystemUpgradeService>((
  ref,
) {
  final database = ref.watch(navisDatabaseProvider);
  ref.watch(
    serverConfigStateProvider.select((state) => state.asData?.value?.id),
  );
  return CacheSystemUpgradeService(
    database: database,
    currentEpoch: () async {
      final epoch = await ref.read(libraryCacheEpochProvider.future);
      if (!ref.mounted) return null;
      // A first catalog can publish lastSynced before its readiness stamps.
      await ref
          .read(librarySyncControllerProvider.notifier)
          .waitForActiveCatalogSync();
      return epoch;
    },
    hasCommittedCatalog: () async {
      final config = ref.read(serverConfigStateProvider).asData?.value;
      if (config?.id == null) return null;
      return !await isInitialCatalogSetupPending(database, config!);
    },
    cacheResetService: ref.watch(libraryCacheResetServiceProvider),
    triggerFullLibraryScan: () async {
      final result = await ref
          .read(librarySyncControllerProvider.notifier)
          .forceFullSync();
      return result.status == LibrarySyncStatus.succeeded;
    },
  );
});

final cacheSystemUpgradeNeededProvider = FutureProvider<bool>((ref) async {
  final service = ref.watch(cacheSystemUpgradeServiceProvider);
  // Runs before Home is reachable. A failure must not force a library
  // rebuild: the marker stays unset and the next launch retries silently.
  try {
    await service.applyHomeDefaultsOnce();
  } on Object catch (error) {
    AppLogger.warning('Home defaults reset skipped: ${error.runtimeType}.');
  }
  try {
    await service.applyNowPlayingDefaultsOnce();
  } on Object catch (error) {
    AppLogger.warning(
      'Now Playing defaults move skipped: ${error.runtimeType}.',
    );
  }
  try {
    // No view or an empty size (not laid out yet): cannot tell a phone from a
    // tablet, so leave the marker unset and ask again next launch.
    final view = PlatformDispatcher.instance.views.firstOrNull;
    final size = view == null
        ? Size.zero
        : view.physicalSize / view.devicePixelRatio;
    if (!size.isEmpty) {
      await service.applyNowPlayingLayoutRetiredOnce(
        phone: phoneFormFactorFor(desktopRuntime: isDesktopRuntime, size: size),
      );
    }
  } on Object catch (error) {
    AppLogger.warning('Now Playing layout move skipped: ${error.runtimeType}.');
  }
  return await service.needsReset();
});

/// Whether an authenticated profile must complete the current cache renewal.
///
/// The nullable state deliberately keeps routing on its current screen while
/// package metadata or the persisted marker is loading. An unconfigured
/// installation never reads the marker, so Login remains independent from
/// library-cache initialization.
final cacheSystemUpgradeRequiredProvider = Provider<bool?>((ref) {
  final serverConfig = ref.watch(serverConfigStateProvider);
  if (serverConfig.isLoading && !serverConfig.hasValue) {
    return null;
  }
  if (serverConfig.asData?.value == null) {
    return false;
  }
  final needed = ref.watch(cacheSystemUpgradeNeededProvider);
  return needed.when(
    data: (value) => value,
    loading: () => null,
    error: (_, _) => true,
  );
});

/// How long a cache renewal waits for the server's first answer before the app
/// opens with the old library. A server that never answers takes the
/// reachability check over 30 seconds to confirm.
final cacheUpgradeServerWaitProvider = Provider<Duration>(
  (_) => const Duration(seconds: 5),
);

/// How long nothing may have played before a returning server brings the
/// renewal up in an opened app: a short pause or a phone call is not the end of
/// listening.
final cacheUpgradeIdleWaitProvider = Provider<Duration>(
  (_) => const Duration(minutes: 5),
);

final _cacheRenewalUnfinishedProvider = StreamProvider<bool>(
  (ref) => ref
      .watch(navisDatabaseProvider)
      .cacheSystemStateDao
      .watchRenewalUnfinished(),
);

/// Whether the router must hold the full-screen cache renewal: a required one
/// ([cacheSystemUpgradeRequiredProvider]), unless the old library is still
/// there to use and the renewal cannot start: no server answers, or
/// [CacheUpgradeGate.openOldLibraryForNow]. Null while undecided.
final cacheUpgradeGateProvider = NotifierProvider<CacheUpgradeGate, bool?>(
  CacheUpgradeGate.new,
);

class CacheUpgradeGate extends Notifier<bool?> {
  /// The app was opened with the old library. It is then left alone until the
  /// renewal can run at once: server answering and not scanning, sync lease
  /// free, no mobile-data question, nothing playing for a while. The next
  /// launch asks anew.
  bool _opened = false;

  /// The renewal cannot start yet and the old library is whole: the app opens
  /// with it, and [_waitForQuiet] brings the renewal up later.
  void openOldLibraryForNow() {
    _opened = true;
    ref.invalidateSelf();
  }

  @override
  bool? build() {
    final required = ref.watch(cacheSystemUpgradeRequiredProvider);
    if (required != true) {
      if (required == false) _opened = false;
      return required;
    }
    final unfinished = ref.watch(_cacheRenewalUnfinishedProvider);
    if (unfinished.isLoading && !unfinished.hasValue) return null;
    // The old library is gone: only the rebuild brings a usable one back.
    if (unfinished.value ?? true) return true;

    final server = ref.watch(
      serverReachabilityControllerProvider.select((state) => state.status),
    );
    final offline = ref.watch(
      syncNetworkPolicyProvider.select((policy) => policy.isOffline),
    );
    if (offline || server == ServerReachabilityStatus.offline) {
      _opened = true;
      return false;
    }
    if (server == ServerReachabilityStatus.checking) {
      if (_opened) return false;
      final wait = Timer(ref.watch(cacheUpgradeServerWaitProvider), () {
        _opened = true;
        state = false;
      });
      ref.onDispose(wait.cancel);
      return true;
    }
    if (!_opened) return true;
    if (!ref.watch(
      playbackSnapshotProvider.select(
        (snapshot) => snapshot.value?.defersBackgroundSync ?? true,
      ),
    )) {
      _waitForQuiet(ref.watch(cacheUpgradeIdleWaitProvider));
    }
    return false;
  }

  /// Brings the renewal up after [wait] without music or a server change, once
  /// the server answers again (nothing asks an online server in between, so it
  /// may be long gone) and the erase could start. Otherwise waits another
  /// round. Metering is read rather
  /// than watched: the check itself re-reads it, which can briefly count as
  /// metered and would restart the wait each time.
  void _waitForQuiet(Duration wait) {
    var disposed = false;
    Timer? idle;
    ref.onDispose(() {
      disposed = true;
      idle?.cancel();
    });
    bool metered() => ref.read(syncNetworkPolicyProvider).isMetered;
    void arm() => idle = Timer(wait, () async {
      final ready =
          !metered() &&
          (await ref.read(networkReconciliationProvider)()).serverReachable &&
          !disposed &&
          await _eraseCouldStart() &&
          !disposed &&
          !metered();
      if (disposed) return;
      if (!ready) return arm();
      _opened = false;
      state = true;
    });
    arm();
  }

  /// No library scan runs and the sync lease is free. Without this check the
  /// full screen would come up after every wait, only to open the app again.
  Future<bool> _eraseCouldStart() async {
    // As on the rebuild screen, no engine (no client) means no erase.
    final engine = ref.read(librarySyncEngineProvider);
    if (engine == null) return false;
    try {
      return !await engine.isServerScanning() &&
          await engine.withSyncLease(() async {}, preemptWorker: false);
    } on Object catch (error) {
      AppLogger.warning('Cache renewal check failed: ${error.runtimeType}.');
      return false;
    }
  }
}
