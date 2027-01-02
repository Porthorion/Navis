import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/cache/data/cache_system_upgrade_service.dart';
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';
import 'package:navis/src/features/library/data/adaptive_library_sync_coordinator.dart';
import 'package:navis/src/features/library/data/sync_lease_process.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/test_database.dart';

void main() {
  late NavisDatabase database;
  late FakeLibrarySyncApi api;
  late int serverId;
  late AdaptiveLibrarySyncCoordinator Function({bool phone}) launch;

  setUp(() async {
    if (!sqliteAvailable) return;
    database = createTestDatabase();
    addTearDown(database.close);
    final repository = await seedSyncSession(database);
    serverId = (await repository.getActiveServer())!.id!;
    api = FakeLibrarySyncApi();
    launch = ({bool phone = false}) => AdaptiveLibrarySyncCoordinator(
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
    )..leaseProcess = SyncLeaseProcess(() async => '', singleProcess: phone);
  });

  CacheSystemUpgradeService upgrade({Future<void> Function()? clearCoverArt}) =>
      CacheSystemUpgradeService(
        database: database,
        cacheResetService: LibraryCacheResetService(
          database: database,
          clearCoverArt: clearCoverArt,
        ),
        currentEpoch: () async => 1006,
        hasCommittedCatalog: () async => true,
        triggerFullLibraryScan: () async => true,
      );

  Future<void> album() => database.libraryDao.upsertAlbums([
    AlbumsTableCompanion.insert(id: 'old', name: 'Old'),
  ]);
  Future<bool> hasAlbum() async =>
      await database.libraryDao.getAlbumById('old') != null;

  test('a renewal erases once per epoch', () async {
    final service = upgrade();
    await album();
    await service.resetRecoverableCache(1006);
    expect(await hasAlbum(), isFalse);
    await album();
    await service.resetRecoverableCache(1006);
    expect(await hasAlbum(), isTrue, reason: 'already erased for this epoch');
    await service.resetRecoverableCache(1007);
    expect(await hasAlbum(), isFalse, reason: 'a later epoch erases again');
  }, skip: !sqliteAvailable);

  // A reset cut off, then signed out: the marker must not hold what has no
  // committed catalog, and is kept while nobody is signed in.
  for (final (committed, kept) in [(false, false), (null, true)]) {
    test(
      'a marker left over needs no rebuild, signed in: $committed',
      () async {
        final service = CacheSystemUpgradeService(
          database: database,
          cacheResetService: LibraryCacheResetService(database: database),
          currentEpoch: () async => 1006,
          hasCommittedCatalog: () async => committed,
          triggerFullLibraryScan: () async => true,
        );
        final state = database.cacheSystemStateDao;
        await state.markVersion(1006);
        await state.markVersion(1006, id: CacheSystemStateDao.renewalStartedId);
        expect(await service.needsReset(), isFalse);
        expect(await state.watchRenewalUnfinished().first, kept);
      },
      skip: !sqliteAvailable,
    );
  }

  test('the diagnostics reset always erases', () async {
    final service = upgrade();
    await service.resetRecoverableCache(1006);
    await album();
    await service.resetAndMarkCurrent();
    expect(await hasAlbum(), isFalse);
  }, skip: !sqliteAvailable);

  test('a second server sets up again after the first was renewed', () async {
    final second = await database
        .into(database.serverConfigTable)
        .insert(
          ServerConfigTableCompanion.insert(
            url: 'https://two.example.test',
            username: 'second',
            apiVersion: '1.16.1',
            idKey: const Value('bbbbbbbb'),
            isAuthenticated: const Value(false),
          ),
        );
    Future<bool> setupPending(int id) async {
      final row = await (database.select(
        database.serverConfigTable,
      )..where((server) => server.id.equals(id))).getSingle();
      return isInitialCatalogSetupPending(
        database,
        ServerConfigModel(
          id: id,
          url: row.url,
          username: row.username,
          password: 'fixture',
          apiVersion: row.apiVersion,
          lastSynced: row.lastSynced,
        ),
      );
    }

    final synced = DateTime.utc(2026, 12);
    for (final id in [serverId, second]) {
      await database.serverDao.updateLastSynced(id, synced);
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(id),
          currentGeneration: const Value(2),
          lastCatalogSyncedAt: Value(synced),
          initialCatalogUsableAt: Value(synced),
        ),
      );
    }

    await upgrade().resetRecoverableCache(1006);

    expect(await setupPending(second), isTrue);
    expect(await setupPending(serverId), isFalse, reason: 'it rebuilds itself');
  }, skip: !sqliteAvailable);

  test('a renewal killed while erasing erases again', () async {
    await database.cacheSystemStateDao.markVersion(
      1,
      id: CacheSystemStateDao.renewalStartedId,
    );
    await album();
    await upgrade().resetRecoverableCache(1006);
    expect(await hasAlbum(), isFalse);
  }, skip: !sqliteAvailable);

  test('unsent likes and queued downloads survive the renewal', () async {
    await database
        .into(database.starSyncQueueTable)
        .insert(
          StarSyncQueueTableCompanion.insert(
            itemId: 'liked',
            itemType: 'song',
            action: 'star',
            queuedAt: DateTime.utc(2026),
          ),
        );
    await database
        .into(database.downloadQueueTable)
        .insert(
          DownloadQueueTableCompanion.insert(
            songId: const Value('wanted'),
            status: DownloadStatus.queued,
            addedAt: DateTime.utc(2026),
          ),
        );
    await upgrade().resetRecoverableCache(1006);
    expect(
      await database.select(database.starSyncQueueTable).get(),
      isNotEmpty,
    );
    expect(
      await database.select(database.downloadQueueTable).get(),
      isNotEmpty,
    );
  }, skip: !sqliteAvailable);

  group('the sync lease for an erase', () {
    Future<bool> hold(
      String token, {
      Duration ttl = const Duration(hours: 1),
    }) => database.librarySyncDao.acquireExecutionLease(
      serverId: serverId,
      ownerToken: token,
      ownerKind: 'foreground',
      now: DateTime.now(),
      ttl: ttl,
    );

    Future<(bool, bool)> take({bool phone = false}) async {
      var ran = false;
      final taken = await launch(phone: phone)
          .withSyncLease(() async => ran = true);
      return (taken, ran);
    }

    test('a live holder keeps it: nothing runs', () async {
      await hold('a-window-that-may-still-run');
      expect(await take(), (false, false));
    }, skip: !sqliteAvailable);

    test('an expired one is taken', () async {
      await hold('old', ttl: const Duration(seconds: -1));
      expect(await take(), (true, true));
    }, skip: !sqliteAvailable);

    test('a dead process leaves it free at once', () async {
      await hold('${SyncLeaseProcess.id + 1}:token');
      expect(await take(phone: true), (true, true));
    }, skip: !sqliteAvailable);

    test('it is released afterwards', () async {
      expect(await take(), (true, true));
      expect(await database.librarySyncDao.getExecutionLease(serverId), isNull);
    }, skip: !sqliteAvailable);

    test('cover art written after the renewal is not fenced off', () async {
      final written = Completer<Object?>();
      final service = upgrade(
        // A cache clear that leaves a timer behind which writes later.
        clearCoverArt: () async {
          Timer(const Duration(milliseconds: 50), () async {
            try {
              await album();
              written.complete(null);
            } on Object catch (error) {
              written.complete(error);
            }
          });
        },
      );
      await launch().withSyncLease(() => service.resetRecoverableCache(1006));
      expect(await written.future, isNull);
    }, skip: !sqliteAvailable);

    test('the erase does not run once the lease was taken over', () async {
      await album();
      await expectLater(
        launch().withSyncLease(() async {
          await database.customStatement(
            "UPDATE library_sync_execution_lease SET owner_token = 'other'",
          );
          await upgrade().resetRecoverableCache(1006);
        }),
        throwsA(anything),
      );
      expect(await hasAlbum(), isTrue);
    }, skip: !sqliteAvailable);
  });

  group('the scan check', () {
    test('only a server that says it is scanning counts', () async {
      final coordinator = launch();
      api.scanStatus = const ScanStatus(scanning: true, count: 3);
      expect(await coordinator.isServerScanning(), isTrue);
      api.scanStatus = const ScanStatus(scanning: false, count: 3);
      expect(await coordinator.isServerScanning(), isFalse);
      api.scanStatus = null; // no scan status (code 70)
      expect(await coordinator.isServerScanning(), isFalse);
      api.onGetScanStatus = () async =>
          throw const SubsonicConnectionException('timeout');
      expect(await coordinator.isServerScanning(), isFalse);
    }, skip: !sqliteAvailable);

    test('a cancelled sync does not hide a running scan', () async {
      final coordinator = launch()..cancelSync();
      api.scanStatus = const ScanStatus(scanning: true, count: 3);
      expect(await coordinator.isServerScanning(), isTrue);
    }, skip: !sqliteAvailable);
  });
}
