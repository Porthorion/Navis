import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/daos/library_sync_dao.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/damaged_database_fakes.dart';
import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/reachability_fakes.dart';
import '../../../../helpers/stub_library_sync_engine.dart';
import '../../../../helpers/test_database.dart';

final _server = ServerConfigModel(
  id: 1,
  url: 'https://example.com',
  username: 'alice',
  password: 'secret',
  apiVersion: '1.16.1',
  lastSynced: DateTime.utc(2026, 12, 1),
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
          AsyncData<ServerConfigModel?>(_server),
        ),
        serverReachabilityControllerProvider.overrideWith(
          () => StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
        noCacheRenewal,
        librarySyncEngineProvider.overrideWithValue(engine),
        librarySyncControllerProvider.overrideWith(_Controller.new),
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

  group('catch paths', backlogTests);

  test(
    'a stand-down returns the damage deferral, not a leftover success',
    () async {
      final controller =
          container.read(librarySyncControllerProvider.notifier) as _Controller;
      controller.markSucceeded();
      for (final result in [
        await controller.syncIfStale(),
        await controller.syncNow(),
      ]) {
        expect(result.status, LibrarySyncStatus.deferred);
        expect(result.planReason, 'databaseDamaged');
      }
      expect(engine.requests, isEmpty);
    },
  );

  test(
    'a damage deferral is not left showing once the damage clears',
    () async {
      final controller =
          container.read(librarySyncControllerProvider.notifier) as _Controller;
      controller.deferForDamage();
      expect(
        container.read(librarySyncControllerProvider).status,
        LibrarySyncStatus.deferred,
      );
      // The repaired reload hits the fake and fails; only the status matters.
      await collectUncaught(() async => database.damageValue = null);
      final state = container.read(librarySyncControllerProvider);
      expect(state.status, isNot(LibrarySyncStatus.deferred));
      expect(state.planReason, isNull);
    },
  );
}

class _Controller extends LibrarySyncController {
  void markSucceeded() => state = LibrarySyncState(
    status: LibrarySyncStatus.succeeded,
    stage: LibrarySyncStage.completed,
    completedAt: DateTime.utc(2026, 12, 19),
  );

  void deferForDamage() => state = const LibrarySyncState(
    status: LibrarySyncStatus.deferred,
    stage: LibrarySyncStage.completed,
    planReason: 'databaseDamaged',
  );
}

/// A healthy database whose backlog counters are scripted, wearing the damage
/// record of [DamagedDatabaseFake]: every other query is rejected.
class _Backlog extends DamagedDatabaseFake {
  _Backlog(NavisDatabase real, {super.damaged})
    : appSettingsDao = real.appSettingsDao,
      libraryDao = _ScriptedLibraryDao(real),
      librarySyncDao = _ScriptedSyncDao(real);

  @override
  final AppSettingsDao appSettingsDao;
  @override
  final _ScriptedLibraryDao libraryDao;
  @override
  final _ScriptedSyncDao librarySyncDao;
}

class _ScriptedSyncDao extends LibrarySyncDao {
  _ScriptedSyncDao(super.attachedDatabase);
  final pendingWork = StreamController<int>.broadcast();

  /// Thrown by every state read once set: the damage a running sync meets.
  Object? failure;

  @override
  Future<LibrarySyncStateTableData> getOrCreateState(int serverId) async {
    if (failure case final failure?) throw failure;
    return super.getOrCreateState(serverId);
  }

  @override
  Stream<int> watchPendingWork(int serverId) => pendingWork.stream;
}

class _ScriptedLibraryDao extends LibraryDao {
  _ScriptedLibraryDao(super.attachedDatabase);
  final hydration = StreamController<int>.broadcast();

  @override
  Stream<int> watchPendingHydrationAlbums({required int? serverId}) =>
      hydration.stream;
}

ProviderContainer _containerFor(
  NavisDatabase database,
  StubLibrarySyncEngine engine, {
  bool modelUpToDate = false,
}) {
  final container = ProviderContainer(
    overrides: [
      navisDatabaseProvider.overrideWithValue(database),
      syncIntervalMinutesProvider.overrideWithValue(60),
      appSettingsProvider.overrideWith(
        (_) => Stream.value(const AppSettingsModel.defaults()),
      ),
      syncIntervalDurationProvider.overrideWithValue(const Duration(hours: 1)),
      serverConfigStateProvider.overrideWithValue(
        AsyncData<ServerConfigModel?>(_server),
      ),
      serverReachabilityControllerProvider.overrideWith(
        () => StaticReachabilityController(
          const ServerReachabilityState(
            status: ServerReachabilityStatus.online,
          ),
        ),
      ),
      noCacheRenewal,
      librarySyncEngineProvider.overrideWithValue(engine),
      if (modelUpToDate)
        requiredLibrarySyncModelVersionProvider.overrideWithValue(null),
    ],
  );
  addTearDown(container.dispose);
  container.listen(librarySyncControllerProvider, (_, _) {});
  return container;
}

void backlogTests() {
  late NavisDatabase real;
  late StubLibrarySyncEngine engine;

  setUp(() async {
    real = createTestDatabase();
    addTearDown(real.close);
    await ServerConfigRepository(
      real,
      credentials: FakeSyncCredentialStore(),
    ).save(_server);
    engine = StubLibrarySyncEngine.returning(
      LibrarySyncState(
        status: LibrarySyncStatus.succeeded,
        stage: LibrarySyncStage.completed,
        completedAt: DateTime.utc(2026, 12, 19),
      ),
    );
  });

  test('backlog watcher errors from damage are not unhandled', () async {
    final database = _Backlog(real, damaged: false);
    final errors = await collectUncaught(() async {
      _containerFor(database, engine);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(database.librarySyncDao.pendingWork.hasListener, isTrue);
      database.damageValue = DamagedDatabaseFake.testDamage();
      database.librarySyncDao.pendingWork.addError(StateError('closed'));
      database.libraryDao.hydration.addError(StateError('closed'));
    });
    expect(errors, isEmpty);
  });

  test('a backlog watcher error while healthy still surfaces', () async {
    final database = _Backlog(real, damaged: false);
    final errors = await collectUncaught(() async {
      _containerFor(database, engine);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      database.librarySyncDao.pendingWork.addError(StateError('closed'));
    });
    expect(errors, hasLength(1));
  });

  /// A sync that is running when the damage lands: its first request marks the
  /// database damaged (every state read now throws) and ends as [end]
  /// says; later requests succeed.
  Future<void> midRunDamage(Future<LibrarySyncState> Function() end) async {
    final database = _Backlog(real, damaged: false);
    var calls = 0;
    final damaging = StubLibrarySyncEngine((request, {onProgress}) async {
      if (calls++ > 0) {
        return LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
          completedAt: DateTime.utc(2026, 12, 19),
        );
      }
      database.damageValue = DamagedDatabaseFake.testDamage();
      database.librarySyncDao.failure = DatabaseDamagedException(
        DamagedDatabaseFake.testDamage(),
      );
      return end();
    });
    final errors = await collectUncaught(() async {
      final container = _containerFor(database, damaging);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final state = container.read(librarySyncControllerProvider);
      expect(damaging.requests, hasLength(1));
      expect(state.status, LibrarySyncStatus.deferred);
      expect(state.planReason, 'databaseDamaged');
      expect(state.planKind, isNull, reason: 'no "updates waiting" row');
      expect(state.errorMessage, isNull);

      database.librarySyncDao.failure = null;
      database.damageValue = null;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final repaired = container.read(librarySyncControllerProvider);
      expect(repaired.status, isNot(LibrarySyncStatus.deferred));
      expect(repaired.status, isNot(LibrarySyncStatus.failed));
      expect(
        damaging.requests.length,
        greaterThanOrEqualTo(2),
        reason: 'the next sync ran',
      );
    });
    expect(errors, isEmpty);
  }

  test(
    'damage during a running sync ends as a deferral and resumes after repair',
    () => midRunDamage(
      () async => const LibrarySyncState(
        status: LibrarySyncStatus.deferred,
        stage: LibrarySyncStage.completed,
        planKind: LibrarySyncPlanKind.fullRepair,
        planReason: 'databaseDamaged',
      ),
    ),
  );

  test(
    'a damage error thrown out of a running sync is a deferral, not a failure',
    () => midRunDamage(
      () async =>
          throw DatabaseDamagedException(DamagedDatabaseFake.testDamage()),
    ),
  );

  test(
    'a sign-in catch-up that met damage still runs after the repair',
    () async {
      final database = _Backlog(real, damaged: false);
      final damaging = StubLibrarySyncEngine((request, {onProgress}) async {
        if (database.damageValue != null) {
          return engine.requests.isEmpty
              ? databaseDamageDeferral
              : const LibrarySyncState(
                  status: LibrarySyncStatus.succeeded,
                  stage: LibrarySyncStage.completed,
                );
        }
        database.damageValue = DamagedDatabaseFake.testDamage();
        return databaseDamageDeferral;
      });
      final errors = await collectUncaught(() async {
        final container = _containerFor(
          database,
          damaging,
          modelUpToDate: true,
        );
        container
            .read(librarySyncControllerProvider.notifier)
            .catchUpAfterSignIn();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(damaging.explicitCatalogRequests, hasLength(1));
        database.damageValue = null;
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(damaging.explicitCatalogRequests, hasLength(2));
      });
      expect(errors, isEmpty);
    },
  );

  test('the startup pass resumes once per repair', () async {
    final database = _Backlog(real);
    final errors = await collectUncaught(() async {
      _containerFor(database, engine);
      expect(engine.requests, isEmpty);
      for (var cycle = 0; cycle < 2; cycle++) {
        database.damageValue = null;
        await Future<void>.delayed(const Duration(milliseconds: 200));
        // Each repair resumes the paused startup pass once, never twice.
        expect(engine.requests, hasLength(cycle + 1), reason: 'cycle $cycle');
        database.damageValue = DamagedDatabaseFake.testDamage();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    });
    expect(errors, isEmpty);
  });
}
