import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/data/adaptive_library_sync_coordinator.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';

void main() {
  late NavisDatabase db;
  late ServerConfigRepository repository;
  late FakeLibrarySyncApi api;
  late DriftLibrarySyncEngine engine;

  setUp(() async {
    db = NavisDatabase(
      NativeDatabase.memory(setup: registerSearchFoldFunction),
    );
    addTearDown(db.close);
    repository = await seedSyncSession(db);
    api = FakeLibrarySyncApi()
      ..artists.add(const Artist(id: 'artist-1', name: 'Artist 1'))
      ..fastPathPages[0] = const [
        Album(id: 'album-1', name: 'Album 1', artistId: 'artist-1'),
      ];
    engine = serialDriftEngine(api: api, database: db, repository: repository);
    // A row from before rows had owners.
    await db
        .into(db.albumsTable)
        .insert(AlbumsTableCompanion.insert(id: 'old', name: 'Old'));
  });

  Future<LibrarySyncState> sync() =>
      engine.executeSyncPlan(syncPlanForTest(LibrarySyncPlanKind.fullRepair));

  /// Every row of the library and of the profile.
  Future<String> dump() async => [
    for (final table in [
      'server_config',
      'songs',
      'albums',
      'artists',
      'playlists',
      'library_sync_work',
      'library_sync_state',
      'library_scan_observation',
    ])
      for (final row in await db.customSelect('SELECT * FROM $table').get())
        '$table ${row.data}',
  ].join('\n');

  Future<void> expectStale(Future<LibrarySyncState> Function() run) async {
    final before = await dump();
    final state = await run();

    expect(state.status, LibrarySyncStatus.failed);
    expect(state.failureCategory, 'staleClient');
    expect(state.isSilentFailure, isTrue);
    expect(state.errorMessage, isEmpty);
    expect(await dump(), before);
    expect((await repository.getActiveServer())?.password, 'secret');
  }

  test('one server with a row of no owner syncs', () async {
    expect((await sync()).status, LibrarySyncStatus.succeeded);
  });

  test('a removed second profile with its own key changes nothing', () async {
    await db
        .into(db.serverConfigTable)
        .insert(
          ServerConfigTableCompanion.insert(
            url: 'https://gone.example.com',
            username: 'bob',
            apiVersion: '1.16.1',
            idKey: const Value('bbbbbbbb'),
            removedAt: Value(DateTime.utc(2026)),
          ),
        );

    expect((await sync()).status, LibrarySyncStatus.succeeded);
  });

  test(
    'a client with another key writes nothing, then the next run does',
    () async {
      api.idKey = 'bbbbbbbb';
      for (final run in <Future<LibrarySyncState> Function()>[
        sync,
        engine.probeCatalog,
        engine.syncStarredContent,
        engine.syncPlaylistHeaders,
        () => engine.hydrateAlbum('old'),
        () => engine.hydrateArtist('artist-1'),
        () => engine.hydratePlaylist('p'),
      ]) {
        await expectStale(run);
      }
      expect(api.calls, isEmpty);

      api.idKey = '';
      expect((await sync()).status, LibrarySyncStatus.succeeded);
    },
  );

  test('a client replaced between two answers ends the run', () async {
    final page = api.pageGates[0] = Completer<void>();
    final run = sync();
    while (!api.calls.any((call) => call.startsWith('getAlbumListPage'))) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    api.idKey = 'bbbbbbbb';
    page.complete();

    final state = await run;
    expect(state.failureCategory, 'staleClient');
    expect(await db.libraryDao.getAlbumById('album-1'), isNull);
  });

  /// Starts a run and holds it at the first album page.
  Future<(Future<LibrarySyncState>, Completer<void>)> heldRun() async {
    final page = api.pageGates[0] = Completer<void>();
    final run = sync();
    while (!api.calls.any((call) => call.startsWith('getAlbumListPage'))) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    return (run, page);
  }

  Future<void> signOut() =>
      db.customStatement('UPDATE server_config SET is_authenticated = 0');

  test('a server replaced between two answers ends the run silently', () async {
    final (run, page) = await heldRun();
    await signOut();
    page.complete();

    final state = await run;
    expect(state.failureCategory, 'staleClient');
    expect(state.isSilentFailure, isTrue);
    expect(await db.libraryDao.getAlbumById('album-1'), isNull);
  });

  for (final stale in ['server', 'client']) {
    test('a cancelled run with a stale $stale stays cancelled', () async {
      final (run, page) = await heldRun();
      stale == 'server' ? await signOut() : api.idKey = 'bbbbbbbb';
      engine.cancelSync();
      page.complete();

      expect((await run).status, LibrarySyncStatus.cancelled);
    });
  }

  test('a candidate dropped by a library reset is a failed run', () async {
    final (run, page) = await heldRun();
    await db.customStatement(
      'UPDATE library_sync_state '
      'SET candidate_generation = candidate_generation + 1',
    );
    page.complete();

    expect((await run).status, LibrarySyncStatus.failed);
  });

  test('an error from a client with another key is not shown', () async {
    final (run, page) = await heldRun();
    api.idKey = 'bbbbbbbb';
    page.completeError(
      const SubsonicApiException(code: 40, message: 'Wrong password.'),
    );

    final state = await run;
    expect(state.failureCategory, 'staleClient');
    expect(state.errorMessage, isEmpty);
  });

  test('a scan status from another client writes nothing', () async {
    api
      ..idKey = 'bbbbbbbb'
      ..scanStatus = ScanStatus(scanning: false, lastScan: DateTime.utc(2026));
    final before = await dump();

    await engine.observeServerScan((await repository.getActiveServer())!.id!);

    expect(await dump(), before);
  });

  test('a stale target leaves the catalog backoff alone', () async {
    final coordinator = AdaptiveLibrarySyncCoordinator(
      executor: engine,
      database: db,
      serverConfigRepository: repository,
      networkType: NetworkType.wifi,
      staleAfter: const Duration(hours: 1),
      readHasActivePlayback: () => false,
    );
    final id = (await repository.getActiveServer())!.id!;
    await db.librarySyncDao.getOrCreateState(id);
    await db.customStatement(
      'UPDATE library_sync_state SET failure_streak = 4, '
      'next_eligible_at = ?',
      [
        DateTime.now().add(const Duration(hours: 4)).millisecondsSinceEpoch ~/
            1000,
      ],
    );
    final before = await db.librarySyncDao.getOrCreateState(id);
    api.idKey = 'bbbbbbbb';

    final stale = await coordinator.requestSync(
      const LibrarySyncRequest(
        intent: SyncRunIntent.manualCatalogCheck,
        target: LibrarySyncTarget.album('old'),
        origin: SyncRunOrigin.interaction,
      ),
    );

    expect(stale.failureCategory, 'staleClient');
    final after = await db.librarySyncDao.getOrCreateState(id);
    expect(after.failureStreak, 4);
    expect(after.nextEligibleAt, before.nextEligibleAt);
  });

  test(
    'stale runs keep their quick retry, whatever the failure streak',
    () async {
      var now = DateTime.now().toUtc();
      final coordinator = AdaptiveLibrarySyncCoordinator(
        executor: engine,
        database: db,
        serverConfigRepository: repository,
        networkType: NetworkType.wifi,
        staleAfter: const Duration(hours: 1),
        readHasActivePlayback: () => false,
        now: () => now,
      );
      final id = (await repository.getActiveServer())!.id!;
      await db.librarySyncDao.getOrCreateState(id);
      await db.customStatement(
        'UPDATE library_sync_state SET failure_streak = 4',
      );
      api.idKey = 'bbbbbbbb';

      for (var run = 0; run < 4; run++) {
        final stale = await coordinator.requestSync(
          const LibrarySyncRequest.automatic(),
        );
        expect(stale.failureCategory, 'staleClient', reason: 'run $run');
        expect(stale.isSilentFailure, isTrue);
        expect(stale.errorMessage, anyOf(isNull, isEmpty));
        expect(
          stale.nextRetryAt!.difference(DateTime.now()),
          lessThan(const Duration(minutes: 2)),
        );
        expect((await db.librarySyncDao.getOrCreateState(id)).failureStreak, 4);
        now = stale.nextRetryAt!.add(const Duration(seconds: 1));
      }

      // A pause earned by real failures is not cut short.
      final pause = DateTime.now().toUtc().add(const Duration(hours: 4));
      await (db.update(db.librarySyncStateTable))
          .write(LibrarySyncStateTableCompanion(nextEligibleAt: Value(pause)));
      await coordinator.requestSync(const LibrarySyncRequest.checkForUpdates());
      expect(
        (await db.librarySyncDao.getOrCreateState(id)).nextEligibleAt!
            .difference(pause)
            .inSeconds,
        0,
      );
    },
  );

  test(
    'the coordinator stays silent and retries a stale client soon',
    () async {
      final start = DateTime.now().toUtc();
      var now = start;
      final coordinator = AdaptiveLibrarySyncCoordinator(
        executor: engine,
        database: db,
        serverConfigRepository: repository,
        networkType: NetworkType.wifi,
        staleAfter: const Duration(hours: 1),
        readHasActivePlayback: () => false,
        now: () => now,
      );
      const request = LibrarySyncRequest.automatic();
      api.idKey = 'bbbbbbbb';

      final stale = await coordinator.requestSync(request);
      expect(stale.failureCategory, 'staleClient');
      expect(stale.isSilentFailure, isTrue);
      expect(stale.needsBusyRetry, isTrue);

      api.idKey = '';
      now = stale.nextRetryAt!.add(const Duration(seconds: 1));
      // Partial: the fake has no album details.
      expect((await coordinator.requestSync(request)).failureCategory, isNull);
      expect(await db.libraryDao.getAlbumById('album-1'), isNotNull);
      expect(
        stale.nextRetryAt!.difference(start),
        lessThan(const Duration(minutes: 2)),
      );
    },
  );
}
