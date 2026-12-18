import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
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
}
