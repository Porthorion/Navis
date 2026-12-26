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
