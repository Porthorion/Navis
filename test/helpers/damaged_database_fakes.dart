import 'dart:async';

import 'package:drift/drift.dart' show QueryExecutor, QueryInterceptor;
import 'package:flutter/foundation.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';

/// A database whose every query throws: the repair page must never touch it.
/// Only the repair surface answers, and each call is recorded in [calls].
class DamagedDatabaseFake implements NavisDatabase {
  new({bool damaged = true, this.verdict = DamageVerdict.damaged, this.calls})
    : _damage = ValueNotifier<DatabaseDamage?>(damaged ? testDamage() : null);

  final ValueNotifier<DatabaseDamage?> _damage;
  final List<String>? calls;
  DamageVerdict verdict;

  /// Consumed one per `repairDamagedFile` call; empty means success.
  final List<Exception> repairFailures = <Exception>[];
  Future<void>? reverifyGate;
  Future<void>? repairGate;
  int repairCalls = 0;

  static DatabaseDamage testDamage() => DatabaseDamage(
    code: 11,
    stage: 'query',
    statement: 'SELECT * FROM "artists"',
    at: DateTime.utc(2026, 12, 18),
  );

  DatabaseDamage? get damageValue => _damage.value;

  set damageValue(DatabaseDamage? value) => _damage.value = value;

  @override
  ValueListenable<DatabaseDamage?> get damage => _damage;

  final newer = ValueNotifier<bool>(false);

  @override
  ValueListenable<bool> get newerFile => newer;

  @override
  Future<DamageVerdict> reverifyDamage() async {
    calls?.add('reverify');
    await reverifyGate;
    if (verdict == DamageVerdict.clean) _damage.value = null;
    return verdict;
  }

  @override
  Future<void> repairDamagedFile() async {
    calls?.add('repair');
    repairCalls++;
    await repairGate;
    if (repairFailures.isNotEmpty) throw repairFailures.removeAt(0);
    _damage.value = null;
  }

  @override
  void invalidateExternalChanges() => calls?.add('invalidate');

  @override
  Future<void> close() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError(
    'the damaged database was queried: ${invocation.memberName}',
  );
}

/// Runs [body] and returns every error that escaped to the zone unhandled:
/// the "no unhandled error" half of a background path's stand-down check.
Future<List<Object>> collectUncaught(Future<void> Function() body) {
  final errors = <Object>[];
  final done = Completer<void>();
  unawaited(
    runZonedGuarded(
      () async {
        try {
          await body();
          // Unawaited futures and stream callbacks surface on later turns.
          await Future<void>.delayed(const Duration(milliseconds: 50));
        } finally {
          if (!done.isCompleted) done.complete();
        }
      },
      (error, _) {
        errors.add(error);
        if (!done.isCompleted) done.complete();
      },
    ),
  );
  return done.future.then((_) => errors);
}

/// Counts the statements a real in-memory database receives, so a test can
/// prove a path started no database work (or that it ran again).
class StatementCounter extends QueryInterceptor {
  int count = 0;

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    count++;
    return executor.runSelect(statement, args);
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    count++;
    return executor.runInsert(statement, args);
  }

  @override
  Future<int> runUpdate(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    count++;
    return executor.runUpdate(statement, args);
  }

  @override
  Future<int> runDelete(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    count++;
    return executor.runDelete(statement, args);
  }

  @override
  Future<void> runCustom(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    count++;
    return executor.runCustom(statement, args);
  }
}
