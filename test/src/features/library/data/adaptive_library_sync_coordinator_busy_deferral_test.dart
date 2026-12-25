import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/library/data/adaptive_library_sync_coordinator.dart';
import 'package:navis/src/features/library/data/sync_lease_process.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/domain/sync_run_contract.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/stub_library_sync_engine.dart';
import '../../../../helpers/test_database.dart';

/// Fails chosen writes with SQLITE_BUSY, the error a writer lock held past the
/// busy handler produces. Lease acquires and releases are counted (1-based).
class _LockFaults extends QueryInterceptor {
  final failAcquires = <int>{};
  final failReleases = <int>{};
  bool failFirstRunRequestInsert = false;
  int acquires = 0;
  int releases = 0;

  /// One-shot faults that only fire once the run attempt row exists (or from
  /// the start when [armed] is set), so a test pins the failure to the
  /// bookkeeping after `beginSyncRunAttempt`. [hits] counts the faults that
  /// really fired, so a test cannot pass because its statement never ran.
  final _afterAttempt = <({bool insert, String sql, String? arg})>[];
  bool armed = false;
  int hits = 0;

  /// Fails every outcome insert while set, so an escaped run's close cannot
  /// land until the test lets it.
  bool blockOutcomeInserts = false;

  /// Runs once, just before the next lease acquire (the joiner's), and replaces
  /// the busy error with another one when [failWith] is set.
  Future<void> Function()? beforeNextAcquire;
  Object? failWith;

  void failNextInsert(String sql) =>
      _afterAttempt.add((insert: true, sql: sql, arg: null));

  void failNextUpdate(String sql, {String? arg}) =>
      _afterAttempt.add((insert: false, sql: sql, arg: arg));

  void _maybeFail(bool insert, String statement, List<Object?> args) {
    if (!armed) return;
    final index = _afterAttempt.indexWhere(
      (rule) =>
          rule.insert == insert &&
          statement.contains(rule.sql) &&
          (rule.arg == null || args.contains(rule.arg)),
    );
    if (index < 0) return;
    _afterAttempt.removeAt(index);
    hits++;
    _fail();
  }

  Never _fail() =>
      throw failWith ??
          SqliteException(extendedResultCode: 5, message: 'database is locked');

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (statement.contains('INSERT INTO library_sync_execution_lease')) {
      final hook = beforeNextAcquire;
      beforeNextAcquire = null;
      await hook?.call();
      if (failAcquires.contains(++acquires)) _fail();
    }
    return executor.runCustom(statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (statement.contains('DELETE FROM "library_sync_execution_lease"') &&
        failReleases.contains(++releases)) {
      _fail();
    }
    return executor.runDelete(statement, args);
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (failFirstRunRequestInsert &&
        statement.contains('library_sync_run_request')) {
      failFirstRunRequestInsert = false;
      _fail();
    }
    if (blockOutcomeInserts && statement.contains('library_sync_run_outcome')) {
      _fail();
    }
    _maybeFail(true, statement, args);
    if (statement.contains('library_sync_run_attempt')) armed = true;
    return executor.runInsert(statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    _maybeFail(false, statement, args);
    return executor.runUpdate(statement, args);
  }
}

void main() {
  final now = DateTime.utc(2026, 8, 4);
  const repair = LibrarySyncRequest(
    origin: SyncRunOrigin.settingsRepair,
    intent: SyncRunIntent.repairLibrary,
  );
  late _LockFaults faults;
  late NavisDatabase database;
  late AdaptiveLibrarySyncCoordinator coordinator;

  setUp(() async {
    faults = _LockFaults();
    database = NavisDatabase(NativeDatabase.memory().interceptWith(faults));
    final repository = ServerConfigRepository(
      database,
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
    coordinator = AdaptiveLibrarySyncCoordinator(
      executor: StubSyncPlanExecutor(
        (plan, {onProgress}) async => LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
          metadataReady: true,
          completedAt: now,
        ),
      ),
      database: database,
      serverConfigRepository: repository,
      networkType: NetworkType.wifi,
      staleAfter: const Duration(hours: 1),
      readHasActivePlayback: () => false,
      now: () => now,
      leaseReleaseRetryDelays: const [
        Duration(milliseconds: 10),
        Duration(milliseconds: 20),
      ],
    );
  });

  tearDown(() => database.close());

  void expectBusyDeferral(LibrarySyncState state) {
    expect(state.status, LibrarySyncStatus.deferred);
    expect(state.planReason, 'leaseHeld');
    expect(state.failureCategory, 'databaseBusy');
    expect(state.nextRetryAt?.toUtc(), now.add(databaseBusyRetryDelay));
  }

  test(
    'a lock timeout on the first write of a request is a busy deferral',
    () async {
      faults.failFirstRunRequestInsert = true;

      expectBusyDeferral(await coordinator.requestSync(repair));
    },
    skip: !sqliteAvailable,
  );

  // Acquire 1 is the one-time recovery lease, acquire 2 the run's own.
  for (final (name, ordinal) in [('recovery', 1), ('run', 2)]) {
    test(
      'a lock timeout acquiring the $name lease is a busy deferral',
      () async {
        faults.failAcquires.add(ordinal);

        expectBusyDeferral(await coordinator.requestSync(repair));
        if (ordinal == 2) {
          // The ledger keeps its plain leaseHeld deferral.
          final history = await database.librarySyncDao.getRecentSyncRunHistory(
            1,
          );
          expect(
            history.where(
              (run) =>
                  run.outcome == SyncRunOutcomeKind.deferred &&
                  run.reason == SyncSafeReason.leaseHeld,
            ),
            isNotEmpty,
          );
        }
      },
      skip: !sqliteAvailable,
    );
  }

  Future<List<LibrarySyncRunRequestTableData>> openRequests() =>
      (database.select(
        database.librarySyncRunRequestTable,
      )..where((row) => row.status.equals(1))).get();

  Future<void> expectRunClosedAsBusyFailure() async {
    expect(await openRequests(), isEmpty);
    final attempts = await database
        .select(database.librarySyncRunAttemptTable)
        .get();
    expect(attempts, hasLength(1));
    expect(attempts.single.status, 2);
    expect(attempts.single.completedAt, isNotNull);
    final history = await database.librarySyncDao.getRecentSyncRunHistory(1);
    expect(
      history.where(
        (run) =>
            run.outcome == SyncRunOutcomeKind.failed &&
            run.reason == SyncSafeReason.databaseBusy,
      ),
      hasLength(1),
    );
  }

  test(
    'a lock timeout marking the work running closes the run as failed',
    () async {
      faults.failNextUpdate('library_sync_work', arg: 'running');

      expectBusyDeferral(await coordinator.requestSync(repair));

      expect(faults.hits, 1);
      await expectRunClosedAsBusyFailure();
    },
    skip: !sqliteAvailable,
  );

  Future<LibrarySyncWorkTableData> workRow() => (database.select(
    database.librarySyncWorkTable,
  )..where((row) => row.kind.equals('fullRepair'))).getSingle();

  test(
    'a lock timeout in the post-run state write closes the run as failed',
    () async {
      faults.failNextInsert('library_sync_state');

      expectBusyDeferral(await coordinator.requestSync(repair));

      expect(faults.hits, 1);
      await expectRunClosedAsBusyFailure();
      // The work row already completed: no requeue cleanup ran (acquire 1 is
      // recovery, 2 the run).
      expect((await workRow()).status, 'completed');
      expect(faults.acquires, 2);
    },
    skip: !sqliteAvailable,
  );

  // Acquire 1 is recovery, 2 the run, 3 the requeue cleanup.
  test('a lock timeout after markRunning requeues the work row', () async {
    faults.failNextUpdate('library_sync_work', arg: 'completed');

    expectBusyDeferral(await coordinator.requestSync(repair));

    expect(faults.hits, 1);
    await expectRunClosedAsBusyFailure();
    expect((await workRow()).status, 'queued');

    final next = await coordinator.requestSync(repair);
    expect(next.status, LibrarySyncStatus.succeeded);
    expect((await workRow()).status, 'completed');
    expect(await database.librarySyncDao.countPendingWork(1), 0);
  }, skip: !sqliteAvailable);

  test('a requeue that times out is retried in the background', () async {
    faults
      ..failNextUpdate('library_sync_work', arg: 'completed')
      ..failAcquires.add(3);

    expectBusyDeferral(await coordinator.requestSync(repair));
    expect(faults.hits, 1);

    for (var i = 0; i < 100; i++) {
      if ((await workRow()).status == 'queued') break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect((await workRow()).status, 'queued');
  }, skip: !sqliteAvailable);

  group('a lease of another app process (#1593)', () {
    Future<void> hold(String token) =>
        database.librarySyncDao.acquireExecutionLease(
          serverId: 1,
          ownerToken: token,
          ownerKind: 'foreground',
          now: now,
          ttl: const Duration(minutes: 10),
        );

    test('a sync runs at once when that process was killed', () async {
      coordinator.leaseProcess = SyncLeaseProcess(
        () async => '',
        singleProcess: true,
      );
      await hold('0:killed');
      expect(
        (await coordinator.requestSync(repair)).status,
        LibrarySyncStatus.succeeded,
      );
      expect(await database.librarySyncDao.getExecutionLease(1), isNull);
    }, skip: !sqliteAvailable);

    test('a sync waits while that process may still run', () async {
      await hold('0:another-window');
      expect((await coordinator.requestSync(repair)).planReason, 'leaseHeld');
      expect(
        (await database.librarySyncDao.getExecutionLease(1))?.ownerToken,
        '0:another-window',
      );
    }, skip: !sqliteAvailable);
  });

  test('the requeue never resets another owner running work', () async {
    faults
      ..failNextUpdate('library_sync_work', arg: 'completed')
      ..failAcquires.add(3);

    expectBusyDeferral(await coordinator.requestSync(repair));
    // The inline cleanup (acquire 3) timed out; the retry's acquire (4) finds
    // a foreign lease. Foreground on purpose: a foreground acquire preempts
    // an androidWorker lease by design, resetting that worker's rows exactly
    // as any foreground run or startup recovery does.
    faults.beforeNextAcquire = () async {
      expect(
        await database.librarySyncDao.acquireExecutionLease(
          serverId: 1,
          ownerToken: 'someone-else',
          ownerKind: 'foreground',
          now: now,
          ttl: const Duration(minutes: 10),
        ),
        isTrue,
      );
    };
    // The hook's own acquire is ordinal 4, so the retry's acquire is 5.
    for (var i = 0; i < 400 && faults.acquires < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(faults.acquires, greaterThanOrEqualTo(5), reason: 'retry never ran');
    // Let the retry's acquire settle before checking it changed nothing.
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect((await workRow()).status, 'running');
    expect(
      (await database.librarySyncDao.getExecutionLease(1))?.ownerToken,
      'someone-else',
    );
  }, skip: !sqliteAvailable);

  test(
    'an in-process joiner of an escaped run sees the requeued row',
    () async {
      faults.failNextUpdate('library_sync_work', arg: 'completed');

      final f1 = coordinator.requestSync(repair);
      // Join once f1 holds its run lease (acquire 2), so f2 waits on the in-flight
      // run (microtask yields: a timer would let f1 finish first).
      for (var i = 0; faults.acquires < 2; i++) {
        if (i >= 1000) fail('the run never acquired its lease');
        await Future<void>.value();
      }
      final f2 = coordinator.requestSync(repair);
      expectBusyDeferral(await f1);
      expectBusyDeferral(await f2);

      expect((await workRow()).status, 'queued');
      final next = await coordinator.requestSync(repair);
      expect(next.status, LibrarySyncStatus.succeeded);
      expect(await database.librarySyncDao.countPendingWork(1), 0);
    },
    skip: !sqliteAvailable,
  );

  test('a close that times out is retried in the background', () async {
    faults
      ..failNextUpdate('library_sync_work', arg: 'running')
      ..failNextInsert('library_sync_run_outcome');

    expectBusyDeferral(await coordinator.requestSync(repair));
    expect(faults.hits, 2);

    for (var i = 0; i < 100; i++) {
      if ((await openRequests()).isEmpty) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await expectRunClosedAsBusyFailure();
  }, skip: !sqliteAvailable);

  test(
    'a request joined before the escaped-run close lands gets the busy retry',
    () async {
      faults
        ..failNextUpdate('library_sync_work', arg: 'running')
        ..blockOutcomeInserts = true;
      expectBusyDeferral(await coordinator.requestSync(repair));
      final stuck = await openRequests();
      expect(stuck, hasLength(1));
      final escapedAttempt =
          (await database
                  .select(database.librarySyncRunAttemptTable)
                  .getSingle())
              .id;

      // The joiner enqueues onto the still-running request; the escaped
      // run's close lands just before the joiner begins its own attempt.
      faults.beforeNextAcquire = () async {
        faults.blockOutcomeInserts = false;
        await database.librarySyncDao.completeSyncRun(
          requestId: stuck.single.id,
          attemptId: escapedAttempt,
          outcome: const SyncRunOutcome(
            kind: SyncRunOutcomeKind.failed,
            reason: SyncSafeReason.databaseBusy,
          ),
        );
      };
      final joined = await coordinator.requestSync(repair);

      expect(joined.runRequestId, anyOf(isNull, stuck.single.id));
      expectBusyDeferral(joined);
      // The next request is a fresh one and runs normally.
      final next = await coordinator.requestSync(repair);
      expect(next.status, LibrarySyncStatus.succeeded);
      // Drain the escaped run's background close retry (two delays, 10 + 20
      // ms) so it cannot outlive the database.
      await Future<void>.delayed(const Duration(milliseconds: 150));
    },
    skip: !sqliteAvailable,
  );

  test(
    'a request joined to a run that failed for another reason is not busy',
    () async {
      faults
        ..failNextUpdate('library_sync_work', arg: 'running')
        ..blockOutcomeInserts = true;
      await coordinator.requestSync(repair);
      final stuck = await openRequests();
      final escapedAttempt =
          (await database
                  .select(database.librarySyncRunAttemptTable)
                  .getSingle())
              .id;

      faults.beforeNextAcquire = () async {
        faults.blockOutcomeInserts = false;
        await database.librarySyncDao.completeSyncRun(
          requestId: stuck.single.id,
          attemptId: escapedAttempt,
          outcome: const SyncRunOutcome(
            kind: SyncRunOutcomeKind.failed,
            reason: SyncSafeReason.unknownFailure,
          ),
        );
      };
      final joined = await coordinator.requestSync(repair);

      expect(joined.status, LibrarySyncStatus.deferred);
      expect(joined.planReason, 'leaseHeld');
      expect(joined.failureCategory, isNull);
      expect(joined.nextRetryAt, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 150));
    },
    skip: !sqliteAvailable,
  );

  test('a non-lock error escaping after the attempt began closes the run as failed', () async {
    faults
      ..failWith = StateError('boom')
      ..failNextInsert('library_sync_state');

    await expectLater(
      coordinator.requestSync(repair),
      throwsA(isA<StateError>()),
    );

    expect(faults.hits, 1);
    expect(await openRequests(), isEmpty);
    final attempts = await database
        .select(database.librarySyncRunAttemptTable)
        .get();
    expect(attempts.single.status, 2);
    final history = await database.librarySyncDao.getRecentSyncRunHistory(1);
    expect(
      history.where(
        (run) =>
            run.outcome == SyncRunOutcomeKind.failed &&
            run.reason == SyncSafeReason.unknownFailure,
      ),
      hasLength(1),
    );
  }, skip: !sqliteAvailable);

  test(
    'a lock timeout beginning the attempt stays a plain busy deferral',
    () async {
      faults
        ..armed = true
        ..failNextUpdate('library_sync_run_request');

      expectBusyDeferral(await coordinator.requestSync(repair));

      expect(faults.hits, 1);
      final history = await database.librarySyncDao.getRecentSyncRunHistory(1);
      expect(
        history.where((run) => run.outcome == SyncRunOutcomeKind.failed),
        isEmpty,
      );
      expect(
        await database.select(database.librarySyncRunAttemptTable).get(),
        isEmpty,
      );

      // The queued request survives and the next same-key request runs it.
      final next = await coordinator.requestSync(repair);
      expect(next.status, LibrarySyncStatus.succeeded);
    },
    skip: !sqliteAvailable,
  );

  test('a real lease conflict is not marked busy', () async {
    expect(
      await database.librarySyncDao.acquireExecutionLease(
        serverId: 1,
        ownerToken: 'someone-else',
        ownerKind: 'foreground',
        now: now,
        ttl: const Duration(minutes: 10),
      ),
      isTrue,
    );

    final state = await coordinator.requestSync(repair);

    expect(state.status, LibrarySyncStatus.deferred);
    expect(state.planReason, 'leaseHeld');
    expect(state.failureCategory, isNull);
    expect(state.nextRetryAt, isNull);
  }, skip: !sqliteAvailable);

  test('a lease release that times out is retried in the background', () async {
    // Release 1 is the recovery lease, release 2 the run's own.
    faults.failReleases.add(2);

    final first = await coordinator.requestSync(repair);
    expect(first.status, LibrarySyncStatus.succeeded);

    for (var i = 0; i < 100; i++) {
      if (await database.librarySyncDao.getExecutionLease(1) == null) break;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(await database.librarySyncDao.getExecutionLease(1), isNull);
    final next = await coordinator.requestSync(repair);
    expect(next.status, isNot(LibrarySyncStatus.deferred));
  }, skip: !sqliteAvailable);

  test('the release retry never deletes another owner lease', () async {
    faults.failReleases.add(2);
    await coordinator.requestSync(repair);
    // The stuck lease was taken over (e.g. after its TTL) before the retry ran.
    await database.customStatement(
      'UPDATE library_sync_execution_lease SET owner_token = ?',
      ['someone-else'],
    );

    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(
      (await database.librarySyncDao.getExecutionLease(1))?.ownerToken,
      'someone-else',
    );
  }, skip: !sqliteAvailable);
}
