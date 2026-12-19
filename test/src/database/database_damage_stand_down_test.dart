import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../helpers/damaged_database_fakes.dart';

void main() {
  final damaged = ValueNotifier<DatabaseDamage?>(
    DamagedDatabaseFake.testDamage(),
  );
  final healthy = ValueNotifier<DatabaseDamage?>(null);
  final corrupt = SqliteException(
    extendedResultCode: 11,
    message: 'database disk image is malformed',
  );

  test("the executor's own exception is always a damage error", () {
    final error = DatabaseDamagedException(DamagedDatabaseFake.testDamage());
    expect(isDatabaseDamageError(error, damaged), isTrue);
    expect(isDatabaseDamageError(error, healthy), isTrue);
  });

  test('corruption is a damage error even before the damage is confirmed', () {
    final notadb = SqliteException(extendedResultCode: 26, message: 'x');
    for (final error in <Object>[corrupt, notadb]) {
      expect(isDatabaseDamageError(error, damaged), isTrue);
      expect(isDatabaseDamageError(error, healthy), isTrue);
    }
  });

  test('a closed connection counts only while damage is set', () {
    final closed = StateError('database closed');
    expect(isDatabaseDamageError(closed, damaged), isTrue);
    expect(isDatabaseDamageError(closed, healthy), isFalse);
    expect(isDatabaseDamageError(ArgumentError('x'), damaged), isFalse);
    expect(
      isDatabaseDamageError(
        SqliteException(extendedResultCode: 5, message: 'busy'),
        damaged,
      ),
      isFalse,
    );
  });

  test('standing down follows the damage, not the error, without one', () {
    expect(databaseStandsDown(damaged, 'test'), isTrue);
    expect(databaseStandsDown(healthy, 'test'), isFalse);
    expect(databaseStandsDown(healthy, 'test', corrupt), isTrue);
    expect(databaseStandsDown(healthy, 'test', ArgumentError('x')), isFalse);
    expect(databaseStandsDown(damaged, 'test', corrupt), isTrue);
  });

  test('each subsystem logs its stand-down once per damage record', () {
    AppLogger.debugResetRecentLogs();
    final record = ValueNotifier<DatabaseDamage?>(
      DamagedDatabaseFake.testDamage(),
    );
    for (var i = 0; i < 3; i++) {
      databaseStandsDown(record, 'sync');
      databaseStandsDown(record, 'downloads');
      databaseStandsDown(record, 'queue restore');
    }
    final log = AppLogger.redactedRecentLogs(header: const []);
    for (final what in ['sync', 'downloads', 'queue restore']) {
      expect(
        'Database damaged: $what stands down'.allMatches(log),
        hasLength(1),
        reason: what,
      );
    }
  });
}
