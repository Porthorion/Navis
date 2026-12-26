import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/library/data/adaptive_library_sync_coordinator.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/damaged_database_fakes.dart';
import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/stub_library_sync_engine.dart';
import '../../../../helpers/test_database.dart';

/// A damaged database defers every request without touching it, executing a
/// plan or raising an error; once the damage clears the request runs again.
void main() {
  test(
    'requests stand down while damaged and run again once repaired',
    () async {
      final damaged = DamagedDatabaseFake();
      final real = createTestDatabase();
      addTearDown(real.close);
      var executed = 0;
      final coordinator = AdaptiveLibrarySyncCoordinator(
        executor: StubSyncPlanExecutor((plan, {onProgress}) async {
          executed++;
          return const LibrarySyncState.idle();
        }),
        database: damaged,
        serverConfigRepository: ServerConfigRepository(
          real,
          credentials: FakeSyncCredentialStore(),
        ),
        networkType: NetworkType.wifi,
        staleAfter: const Duration(hours: 1),
        readHasActivePlayback: () => false,
      );

      final errors = await collectUncaught(() async {
        final state = await coordinator.requestSync(
          const LibrarySyncRequest.automatic(),
        );
        expect(state.status, LibrarySyncStatus.deferred);
        expect(state.planReason, 'databaseDamaged');
        expect(state.completedAt, isNull);
        expect(executed, 0);
      });
      expect(errors, isEmpty);

      // Cleared: the request goes past the guard and reaches the database
      // (the fake rejects every query, so it ends as an ordinary failure).
      damaged.damageValue = null;
      final retried = await coordinator.requestSync(
        const LibrarySyncRequest.automatic(),
      );
      expect(retried.planReason, isNot('databaseDamaged'));
    },
    skip: !sqliteAvailable,
  );

  test('damage that lands mid-request defers it instead of failing', () async {
    final late = _LateDamage();
    final real = createTestDatabase();
    addTearDown(real.close);
    final repository = ServerConfigRepository(
      real,
      credentials: FakeSyncCredentialStore(),
    );
    await repository.save(
      const ServerConfigModel(
        url: 'https://music.example.test',
        username: 'listener',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
    );
    final coordinator = AdaptiveLibrarySyncCoordinator(
      executor: StubSyncPlanExecutor(
        (plan, {onProgress}) async => const LibrarySyncState.idle(),
      ),
      database: late,
      serverConfigRepository: repository,
      networkType: NetworkType.wifi,
      staleAfter: const Duration(hours: 1),
      readHasActivePlayback: () => false,
    );

    final errors = await collectUncaught(() async {
      final state = await coordinator.requestSync(
        const LibrarySyncRequest.automatic(),
      );
      expect(late.queried, isTrue, reason: 'the guard did not stop it');
      expect(state.status, LibrarySyncStatus.deferred);
      expect(state.planReason, 'databaseDamaged');
    });
    expect(errors, isEmpty);
  }, skip: !sqliteAvailable);

  test('queued playlists are not looked for while damaged', () async {
    final real = createTestDatabase();
    addTearDown(real.close);
    final repository = ServerConfigRepository(
      real,
      credentials: FakeSyncCredentialStore(),
    );
    await repository.save(
      const ServerConfigModel(
        url: 'https://music.example.test',
        username: 'listener',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
    );
    var executed = 0;
    // The fake rejects every query: looking for queued rows would throw.
    final coordinator = AdaptiveLibrarySyncCoordinator(
      executor: StubSyncPlanExecutor((plan, {onProgress}) async {
        executed++;
        return const LibrarySyncState.idle();
      }),
      database: DamagedDatabaseFake(),
      serverConfigRepository: repository,
      networkType: NetworkType.wifi,
      staleAfter: const Duration(hours: 1),
      readHasActivePlayback: () => false,
    );

    final errors = await collectUncaught(() async {
      await coordinator.resumePlaylistLoads();
      await coordinator.playlistLoads;
      expect(await coordinator.releaseUnanswered(), isFalse);
    });
    expect(errors, isEmpty);
    expect(executed, 0);
  }, skip: !sqliteAvailable);
}

/// Healthy until its first query, which finds the file damaged.
class _LateDamage extends DamagedDatabaseFake {
  _LateDamage() : super(damaged: false);
  bool queried = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    queried = true;
    damageValue = DamagedDatabaseFake.testDamage();
    return super.noSuchMethod(invocation);
  }
}
