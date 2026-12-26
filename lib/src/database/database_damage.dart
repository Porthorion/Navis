import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:navis/src/database/database_utils.dart';
import 'package:navis/src/database/navis_database.dart'
    show isDatabaseCorruption;
import 'package:navis/src/utils/app_logger.dart';
import 'package:sqlite3/sqlite3.dart';

/// What [checkDatabaseFile] proved about a database file.
enum DamageVerdict {
  /// SQLite reported corruption, or `integrity_check` found a problem.
  damaged,

  /// `integrity_check` returned `ok`.
  clean,

  /// The check could not run (missing file, busy, iOS before first unlock...).
  /// Never treated as damage.
  unknown,
}

/// Runs `PRAGMA integrity_check` on [file] in a short-lived isolate through
/// a raw, never-creating connection. `integrity_check` rather than
/// `quick_check`: only it compares index content with the tables.
/// Allowlist only: SQLITE_CORRUPT (11), and SQLITE_NOTADB (26) on a readable
/// file without the SQLite header, count as damage; every other failure is
/// [DamageVerdict.unknown].
Future<DamageVerdict> checkDatabaseFile(File file) {
  final path = file.path;
  return Isolate.run(() => _checkSync(path));
}

Future<DamageVerdict> _checkSync(String path) async {
  if (!File(path).existsSync()) return DamageVerdict.unknown;
  try {
    final db = sqlite3.open(path, mode: OpenMode.readWrite);
    try {
      // Not `(1)`: a constraint row listed first would hide real damage.
      final rows = db.select('PRAGMA integrity_check');
      return rows.every((row) => _isOkOrConstraintRow(row.values.first))
          ? DamageVerdict.clean
          : DamageVerdict.damaged;
    } finally {
      db.close();
    }
  } on SqliteException catch (error) {
    if (!isCorruptResultCode(error.resultCode)) return DamageVerdict.unknown;
    if ((error.resultCode & 0xff) == 11) return DamageVerdict.damaged;
    return await isReadableWithoutSqliteHeader(File(path))
        ? DamageVerdict.damaged
        : DamageVerdict.unknown;
  } on Object {
    return DamageVerdict.unknown;
  }
}

/// `integrity_check` also reports rows that break a CHECK or NOT NULL
/// constraint. Those say nothing about the file's structure, so they are not
/// damage.
bool _isOkOrConstraintRow(Object? message) =>
    message is String &&
    (message == 'ok' ||
        message.startsWith('CHECK constraint failed') ||
        message.startsWith('NULL value in'));

/// The library file was used by a newer Navis. Deliberately no SQLite error
/// and no [StateError]: damage, repair and lock retries never see it.
class DatabaseNewerException implements Exception {
  const new();

  @override
  String toString() =>
      'DatabaseNewerException: the library needs a newer Navis';
}

/// `PRAGMA user_version` of [file], read without changing the file, or null
/// when it is missing, busy or unreadable. [mainFileOnly] ignores and leaves
/// alone every sidecar; a version still in a `-wal` is then not seen.
int? readSchemaVersion(File file, {bool mainFileOnly = false}) {
  if (!file.existsSync()) return null;
  // A killed app leaves a `-wal`; closing must not fold it into the file.
  final keepWal = File('${file.path}-wal').existsSync();
  try {
    // readWrite never creates the file; a read-only open of a WAL database
    // can fail when its -shm is missing. Reading user_version takes no lock.
    final db = mainFileOnly
        ? sqlite3.open(
            '${Uri.file(file.path)}?immutable=1',
            uri: true,
            mode: OpenMode.readOnly,
          )
        : sqlite3.open(file.path, mode: OpenMode.readWrite);
    try {
      // SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE, which the package does not name.
      if (keepWal) db.config.setIntConfig(1006, 1);
      return db.userVersion;
    } finally {
      db.close();
    }
  } on SqliteException {
    return null;
  }
}

/// The record `<db>.damage` holds once a database was proven damaged.
class DatabaseDamage {
  const new({
    required this.code,
    required this.stage,
    required this.at,
    this.statement,
    this.appVersion,
    this.setAside,
  });

  /// Lenient: a marker that is present but unreadable still blocks.
  factory fromJson(Map<String, Object?> json) => DatabaseDamage(
    code: json['code'] as int? ?? 0,
    stage: json['stage'] as String? ?? 'open',
    statement: json['statement'] as String?,
    at:
        DateTime.tryParse(json['at'] as String? ?? '') ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    appVersion: json['appVersion'] as String?,
    setAside: json['setAside'] as int?,
  );
  final int code;

  /// `open` or `query`.
  final String stage;
  final DateTime at;

  /// The failing statement, never its arguments.
  final String? statement;
  final String? appVersion;

  /// The `.corrupt.N` number a started repair claimed, if any.
  final int? setAside;

  /// The same record with the `.corrupt.N` number a repair claimed.
  DatabaseDamage withSetAside(int number) => DatabaseDamage(
    code: code,
    stage: stage,
    statement: statement,
    at: at,
    appVersion: appVersion,
    setAside: number,
  );

  Map<String, Object?> toJson() => {
    'code': code,
    'stage': stage,
    'statement': statement,
    'at': at.toUtc().toIso8601String(),
    'appVersion': appVersion,
    'setAside': setAside,
  };
}

/// Thrown by the database executor while a damage marker blocks it.
class DatabaseDamagedException implements Exception {
  const new(this.damage);

  final DatabaseDamage damage;

  @override
  String toString() => 'DatabaseDamagedException(code ${damage.code})';
}

/// Whether [error] comes from a damaged database: the executor's own
/// [DatabaseDamagedException]; corruption (code 11/26), which is never a normal
/// error and may arrive before the executor has confirmed the damage; or,
/// while damage is set, a closed connection from a statement already in flight
/// when the file was condemned.
bool isDatabaseDamageError(
  Object error,
  ValueListenable<DatabaseDamage?> damage,
) =>
    error is DatabaseDamagedException ||
    isDatabaseCorruption(error) ||
    (damage.value != null && error is StateError);

final _announcedUnconfirmed = <String>{};
final _announced = Expando<Set<String>>('database damage stand-down');

/// Whether a background path must stand down: [error] is a damage error, or,
/// without [error], damage is set. Silent self-healing: the repair page is the
/// only surface, so this only logs, once per damage record and [what].
bool databaseStandsDown(
  ValueListenable<DatabaseDamage?> damage,
  String what, [
  Object? error,
]) {
  final record = damage.value;
  if (error == null ? record == null : !isDatabaseDamageError(error, damage)) {
    return false;
  }
  if (record == null) {
    // Unconfirmed corruption has no record to key on: once per [what].
    if (_announcedUnconfirmed.add(what)) {
      AppLogger.info('Database corruption error: $what stands down for now.');
    }
  } else if ((_announced[record] ??= <String>{}).add(what)) {
    AppLogger.info('Database damaged: $what stands down until it is repaired.');
  }
  return true;
}

File damageMarkerFile(File database) => File('${database.path}.damage');

bool damageMarkerExists(File database) =>
    damageMarkerFile(database).existsSync();

/// `<db>.readopt`: written before a repair moves anything. While it exists the
/// downloads orphan sweep and artwork prune stay off, so a fresh database can
/// never get downloads (which it does not know yet) deleted.
File readoptMarkerFile(File database) => File('${database.path}.readopt');

bool readoptMarkerExists(File database) =>
    readoptMarkerFile(database).existsSync();

DatabaseDamage? readDamageMarker(File database) {
  final marker = damageMarkerFile(database);
  if (!marker.existsSync()) return null;
  try {
    return DatabaseDamage.fromJson(
      jsonDecode(marker.readAsStringSync()) as Map<String, Object?>,
    );
  } on Object {
    return DatabaseDamage(
      code: 0,
      stage: 'open',
      at: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

/// Atomic: a temp file renamed into place, so a kill never leaves half a marker.
Future<void> writeDamageMarker(File database, DatabaseDamage damage) async {
  final marker = damageMarkerFile(database);
  final temp = File('${marker.path}.tmp');
  await temp.writeAsString(jsonEncode(damage.toJson()), flush: true);
  await temp.rename(marker.path);
}
