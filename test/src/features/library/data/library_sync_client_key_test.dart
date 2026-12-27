import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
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

  test('a server replaced between two answers cancels the run', () async {
    final page = api.pageGates[0] = Completer<void>();
    final run = sync();
    while (!api.calls.any((call) => call.startsWith('getAlbumListPage'))) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    await db.customStatement('UPDATE server_config SET is_authenticated = 0');
    page.complete();

    expect((await run).status, LibrarySyncStatus.cancelled);
    expect(await db.libraryDao.getAlbumById('album-1'), isNull);
  });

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
