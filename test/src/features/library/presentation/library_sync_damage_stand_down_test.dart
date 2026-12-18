import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/damaged_database_fakes.dart';
import '../../../../helpers/reachability_fakes.dart';
import '../../../../helpers/stub_library_sync_engine.dart';

const _server = ServerConfigModel(
  id: 1,
  url: 'https://example.com',
  username: 'alice',
  password: 'secret',
  apiVersion: '1.16.1',
);

/// A damaged database keeps the automatic library sync from touching it or the
/// engine, without an unhandled error; the paused startup pass resumes once the
/// damage clears.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DamagedDatabaseFake database;
  late StubLibrarySyncEngine engine;
  late ProviderContainer container;

  setUp(() {
    database = DamagedDatabaseFake();
    engine = StubLibrarySyncEngine.returning(
      LibrarySyncState(
        status: LibrarySyncStatus.succeeded,
        stage: LibrarySyncStage.completed,
        completedAt: DateTime.utc(2026, 12, 19),
      ),
    );
    container = ProviderContainer(
      overrides: [
        navisDatabaseProvider.overrideWithValue(database),
        syncIntervalMinutesProvider.overrideWithValue(60),
        syncIntervalDurationProvider.overrideWithValue(
          const Duration(hours: 1),
        ),
        serverConfigStateProvider.overrideWithValue(
          const AsyncData<ServerConfigModel?>(_server),
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
        librarySyncEngineProvider.overrideWithValue(engine),
      ],
    );
    addTearDown(container.dispose);
    container.listen(librarySyncControllerProvider, (_, _) {});
  });

  test('automatic checks stand down while damaged', () async {
    final errors = await collectUncaught(() async {
      final controller = container.read(librarySyncControllerProvider.notifier);
      await controller.syncIfStale();
      await controller.syncIfStale();
    });
    expect(errors, isEmpty);
    expect(engine.requests, isEmpty);
  });

  test('automatic checks run again once the damage clears', () async {
    final controller = container.read(librarySyncControllerProvider.notifier);
    await controller.syncIfStale();
    // The fake rejects every query: reaching it, and not being swallowed as
    // damage, proves the guard lifted. The repaired startup pass resumes on
    // its own and fails the same way, so the errors are not asserted on.
    await collectUncaught(() async {
      database.damageValue = null;
      await expectLater(controller.syncIfStale(), throwsStateError);
    });
  });
}
