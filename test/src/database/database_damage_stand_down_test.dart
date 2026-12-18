import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/database_damage.dart';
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

  test('corruption and closed connections count only while damage is set', () {
    for (final error in <Object>[corrupt, StateError('database closed')]) {
      expect(isDatabaseDamageError(error, damaged), isTrue);
      expect(isDatabaseDamageError(error, healthy), isFalse);
    }
    expect(isDatabaseDamageError(ArgumentError('x'), damaged), isFalse);
  });

  test('standing down follows the damage, not the error, without one', () {
    expect(databaseStandsDown(damaged, 'test'), isTrue);
    expect(databaseStandsDown(healthy, 'test'), isFalse);
    expect(databaseStandsDown(healthy, 'test', corrupt), isFalse);
    expect(databaseStandsDown(damaged, 'test', corrupt), isTrue);
  });
}
