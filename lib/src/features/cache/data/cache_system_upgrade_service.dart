import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';

/// Renews committed libraries when the app major/minor cache epoch changes,
/// and finishes a renewal or reset that was cut off after its erase.
class CacheSystemUpgradeService {
  new({
    required this.database,
    required this.cacheResetService,
    required this.triggerFullLibraryScan,
    required this.currentEpoch,
    required this.hasCommittedCatalog,
  });

  static int epochFromVersion(String version) {
    final parts = version.split('+').first.split('.');
    if (parts.length != 3) throw FormatException('Invalid app version');
    final major = int.parse(parts[0]);
    final minor = int.parse(parts[1]);
    if (major < 0 || minor < 0 || minor >= 1000) {
      throw FormatException('Invalid app version');
    }
    return major * 1000 + minor;
  }

  final NavisDatabase database;
  final LibraryCacheResetService cacheResetService;
  final Future<bool> Function() triggerFullLibraryScan;

  final Future<int?> Function() currentEpoch;

  /// Null while nobody is signed in: the kept library may still belong to an
  /// older epoch, so it must not be stamped as current then.
  final Future<bool?> Function() hasCommittedCatalog;

  Future<bool> needsReset() async {
    final epoch = await currentEpoch();
    if (epoch == null) return false;
    final state = database.cacheSystemStateDao;
    if (await state.getVersion() == epoch &&
        await state.getVersion(id: CacheSystemStateDao.renewalStartedId) ==
            null) {
      return false;
    }
    final committed = await hasCommittedCatalog();
    if (committed == null) return false;
    if (!committed) {
      await database.cacheSystemStateDao.markVersion(epoch);
      return false;
    }
    return true;
  }

  /// Once per installation, puts Home sections back to the 2.0 defaults on an
  /// install whose user could have customised them (completed onboarding).
  /// Fresh installs only record the marker. Reset and marker commit together.
  /// Independent of the cache epoch, so 1.6 dev installs reset once too.
  Future<void> applyHomeDefaultsOnce() => database.transaction(() async {
    final state = database.cacheSystemStateDao;
    if (await state.getVersion(id: CacheSystemStateDao.homeDefaultsId) !=
        null) {
      return;
    }
    final settings = await database.appSettingsDao.getSettings();
    if ((settings?.onboardingVersion ?? 0) > 0) {
      await database.appSettingsDao.updateHomeSectionOrder(null);
      await database.appSettingsDao.updateHomeSectionsHidden(null);
    }
    await state.markVersion(1006, id: CacheSystemStateDao.homeDefaultsId);
  });

  /// Once per installation, moves an unchanged old Now Playing pair (Classic
  /// layout + Tinted background, no Look selected) to the 2.0 defaults, Cover
  /// First + Artwork. Anyone who changed either value, or has a Look
  /// selected, keeps theirs. Fresh installs already hold the new defaults, so
  /// the value check makes this a no-op that only records the marker. Move
  /// and marker commit together.
  Future<void> applyNowPlayingDefaultsOnce() => database.transaction(() async {
    final state = database.cacheSystemStateDao;
    if (await state.getVersion(id: CacheSystemStateDao.npDefaultsId) != null) {
      return;
    }
    final settings = await database.appSettingsDao.getSettings();
    if (settings != null &&
        settings.nowPlayingLayout == 'classic' &&
        settings.nowPlayingBackground == 'tinted' &&
        settings.selectedAppearanceLookId == null) {
      await database.appSettingsDao.updateNowPlayingLayout('coverFirst');
      await database.appSettingsDao.updateNowPlayingBackground('artwork');
    }
    await state.markVersion(1006, id: CacheSystemStateDao.npDefaultsId);
  });

  /// Once per installation, moves a stored Cover with What's Next to Cover
  /// First when the device is a phone form factor ([phone]): the layout is
  /// retired there, while tablets and desktop keep it, so they only record the
  /// marker. A selected Look keeps its own layout (the render parse already
  /// draws it as Cover First, and moving it would show the Look as changed).
  /// Move and marker commit together.
  Future<void> applyNowPlayingLayoutRetiredOnce({required bool phone}) =>
      database.transaction(() async {
        final state = database.cacheSystemStateDao;
        const id = CacheSystemStateDao.nowPlayingLayoutRetiredId;
        if (await state.getVersion(id: id) != null) return;
        final settings = await database.appSettingsDao.getSettings();
        if (phone &&
            settings?.nowPlayingLayout == 'upNext' &&
            settings?.selectedAppearanceLookId == null) {
          await database.appSettingsDao.updateNowPlayingLayout('coverFirst');
        }
        await state.markVersion(1006, id: id);
      });

  /// Erases for the renewal or reset to [epoch], once: a start that finds it already
  /// done only rebuilds, so a rebuild that fails erases nothing again.
  ///
  /// The marker is written before anything is erased (from then on only a
  /// finished rebuild gives a usable library, also after a restart) and names
  /// [epoch] in the erase's own transaction. One killed before that erases
  /// again.
  /// [epoch] comes from [currentEpoch], which waits for a running sync: read
  /// it before taking the sync lease.
  Future<void> resetRecoverableCache(int epoch) async {
    final state = database.cacheSystemStateDao;
    const id = CacheSystemStateDao.renewalStartedId;
    if (await state.getVersion(id: id) == epoch) return;
    await state.markVersion(1, id: id);
    await cacheResetService.reset(renewalEpoch: epoch);
  }

  /// The next [resetRecoverableCache] erases again, and until a rebuild
  /// finishes the old library counts as gone.
  Future<void> markEraseDue() => database.cacheSystemStateDao.markVersion(
    1,
    id: CacheSystemStateDao.renewalStartedId,
  );

  Future<void> markCurrentVersionAfterSuccessfulScan() async {
    final epoch = await currentEpoch();
    if (epoch != null) await database.cacheSystemStateDao.markVersion(epoch);
  }

  /// Clears recoverable cache and library state, preserving permanent
  /// downloads, then completes a full server scan before acknowledging the
  /// one-time upgrade. A failed scan intentionally leaves the upgrade pending
  /// so a profile is never left with an empty library without a retry path.
  Future<void> resetAndMarkCurrent() async {
    final epoch = await currentEpoch();
    if (epoch == null) throw StateError('The app version is unreadable.');
    await markEraseDue();
    await resetRecoverableCache(epoch);
    if (!await triggerFullLibraryScan()) {
      throw StateError('The library scan did not complete after cache reset.');
    }
    await markCurrentVersionAfterSuccessfulScan();
  }
}
