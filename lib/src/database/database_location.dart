import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart' show NavisDatabase;
import 'package:navis/src/features/downloads/data/rename_with_retry.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/linux_runtime_app_id.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Android keeps the database in documents (its app-private files directory).
/// Everywhere else documents is user-visible or may become so: iOS exposes it
/// in the Files app, and desktop documents are the user's own folder.
@visibleForTesting
bool databaseUsesSupportDirectory(String operatingSystem) =>
    const {'linux', 'windows', 'macos', 'ios'}.contains(operatingSystem);

/// The iOS app container root (the parent of Documents), or null elsewhere.
/// The container path changes when iOS updates or reinstalls the app.
Future<String?> iosContainerHome({
  bool? isIOS,
  Future<Directory> Function()? readDocuments,
}) async {
  if (!(isIOS ?? Platform.isIOS)) return null;
  return (await (readDocuments ?? getApplicationDocumentsDirectory)())
      .parent
      .path;
}

const _stockLinuxApplicationId = 'com.navis.app.navis';

/// Resolves the database file, moving a legacy documents database to the
/// application support directory before opening (every platform but Android).
/// Directory readers use path_provider so diagnostics profile overrides apply.
Future<File> resolveDatabaseFile({
  bool? useSupportDirectory,
  Future<Directory> Function()? readApplicationSupportDirectory,
  Future<Directory> Function()? readApplicationDocumentsDirectory,
  Future<File> Function(File source, String destination)? renameFile,
  Future<File> Function(File source, String destination)? copyFile,
  Future<void> Function(File file)? deleteFile,
  String? Function()? readApplicationId,
}) async {
  final inSupport =
      useSupportDirectory ??
      databaseUsesSupportDirectory(Platform.operatingSystem);
  final readDocuments =
      readApplicationDocumentsDirectory ?? getApplicationDocumentsDirectory;
  if (!inSupport) {
    return File(p.join((await readDocuments()).path, 'navis.sqlite.sqlite'));
  }
  // A sidecar app id (Navis Dev on Linux) never adopts the stock app's legacy
  // documents database: its own support directory is the only place it opens.
  final appId = (readApplicationId ?? linuxRuntimeApplicationId)();
  if (appId != null && appId != _stockLinuxApplicationId) {
    final support =
        await (readApplicationSupportDirectory ??
            getApplicationSupportDirectory)();
    await support.create(recursive: true);
    return File(p.join(support.path, 'navis.sqlite.sqlite'));
  }
  final legacy = File(
    p.join((await readDocuments()).path, 'navis.sqlite.sqlite'),
  );
  final rename = renameFile ?? _rename;
  final copy = copyFile ?? _copy;
  final entries = <({File source, File destination})>[];
  final transferred = <({File source, File destination})>[];
  final copied = <({File source, File destination})>[];
  try {
    final support =
        await (readApplicationSupportDirectory ??
            getApplicationSupportDirectory)();
    final target = File(p.join(support.path, 'navis.sqlite.sqlite'));
    // A damaged target (set aside or about to be) never pulls the legacy set
    // in: the crash window before a fresh database must not resurrect it.
    if (damageMarkerExists(target)) return target;
    await _deleteStaleParts(legacy, target);
    if (await _exists(target)) {
      // The target main file marks a finished move. With the legacy main file
      // gone, legacy sidecars are leftovers of a build that moved the main
      // file first. Their WAL may predate changes made to the target since,
      // so they are never attached: set them aside.
      if (!await _exists(legacy)) await _orphanLegacySidecars(legacy);
      return target;
    }
    await support.create(recursive: true);
    if (!await _exists(legacy)) return target;
    // A newer Navis's library is refused where it lies, never moved.
    final version = readSchemaVersion(legacy, mainFileOnly: true);
    if (NavisDatabase.isNewerSchema(version)) return legacy;
    for (final suffix in _suffixes) {
      final source = File('${legacy.path}$suffix');
      final destination = File('${target.path}$suffix');
      final sourceExists = await _exists(source);
      if (await _exists(destination)) {
        // A sidecar whose source is gone was moved before an interrupted
        // earlier launch. With both present the destination is not ours.
        final entry = (source: source, destination: destination);
        if (!sourceExists) {
          transferred.add(entry);
        } else if (await _sameContent(source, destination)) {
          // A copy finished before a kill, its original not yet deleted.
          transferred.add(entry);
          copied.add(entry);
        } else {
          throw const FileSystemException(
            'Migration destination already exists',
          );
        }
        continue;
      }
      if (sourceExists) entries.add((source: source, destination: destination));
    }
    for (final entry in entries) {
      final copiedFile = await _moveFile(
        entry.source,
        entry.destination,
        rename,
        copy,
        onCopyStart: () => transferred.add(entry),
      );
      if (copiedFile) {
        copied.add(entry);
      } else {
        transferred.add(entry);
      }
    }
    // Sidecars first, the main file last, so a crash in between never leaves
    // a legacy WAL without its main file.
    for (final entry in copied) {
      await (deleteFile ?? _delete)(entry.source);
    }
    return target;
  } on Object catch (error) {
    // Restore renamed files and any originals already deleted before a later
    // failure. Never remove the only remaining copy if rollback itself fails.
    for (final entry in transferred.reversed) {
      if (!await _exists(entry.destination)) continue;
      // Rename back; only a cross-device failure copies (via a part file).
      if (!await _exists(entry.source)) {
        await _moveFile(entry.destination, entry.source, rename, copy);
      }
      if (await _exists(entry.destination)) await entry.destination.delete();
    }
    AppLogger.warning(
      'Database migration failed; using legacy location: '
      '${error.runtimeType}',
    );
    return legacy;
  }
}

Future<void> _delete(File file) => file.delete();

Future<bool> _exists(File file) async =>
    // Keep filesystem probing asynchronous during startup migration.
    // ignore: avoid_slow_async_io
    await FileSystemEntity.type(file.path) != FileSystemEntityType.notFound;

Future<File> _rename(File source, String destination) =>
    source.rename(destination);
Future<File> _copy(File source, String destination) => source.copy(destination);

const _suffixes = ['-wal', '-shm', '-journal', ''];
const _partSuffix = '.navis-part';

/// Renames [source] to [destination]. When the rename fails (cross-device),
/// copies it to `<destination>.navis-part`, verifies the size and renames the
/// part file into place, so the final name never holds a partial copy.
/// Calls [onCopyStart] first so a failed copy is rolled back. Returns true
/// when the original is still in place.
Future<bool> _moveFile(
  File source,
  File destination,
  Future<File> Function(File, String) rename,
  Future<File> Function(File, String) copy, {
  void Function()? onCopyStart,
}) async {
  try {
    await rename(source, destination.path);
    return false;
  } on FileSystemException {
    onCopyStart?.call();
    final part = File('${destination.path}$_partSuffix');
    try {
      await copy(source, part.path);
      if (await source.length() != await part.length()) {
        throw const FileSystemException(
          'Database migration copy size mismatch',
        );
      }
      await part.rename(destination.path);
    } on Object {
      await _deleteQuietly(part);
      rethrow;
    }
    return true;
  }
}

Future<void> _deleteQuietly(File file) async {
  try {
    if (await _exists(file)) await file.delete();
  } on Object catch (error) {
    AppLogger.warning('Could not delete ${p.basename(file.path)}: $error');
  }
}

/// Part files are never complete copies, so a kill mid-copy leaves only
/// garbage that is dropped before the next move.
Future<void> _deleteStaleParts(File legacy, File target) async {
  for (final base in [legacy, target]) {
    for (final suffix in _suffixes) {
      await _deleteQuietly(File('${base.path}$suffix$_partSuffix'));
    }
  }
}

Future<void> _orphanLegacySidecars(File legacy) async {
  var orphaned = 0;
  for (final suffix in _suffixes.where((s) => s.isNotEmpty)) {
    final source = File('${legacy.path}$suffix');
    if (!await _exists(source)) continue;
    try {
      // Never replace an earlier set-aside copy: each one may hold the only
      // bytes of transactions a shipped build stranded.
      final name = (await _freeName('${source.path}.orphaned')).name;
      await source.rename(name);
      orphaned++;
    } on Object catch (error) {
      AppLogger.warning(
        'Could not set aside legacy database sidecar $suffix: '
        '${error.runtimeType}',
      );
    }
  }
  if (orphaned > 0) {
    AppLogger.warning(
      'Legacy database sidecars without a main file were set aside as '
      '.orphaned: $orphaned',
    );
  }
}

/// The first of `base`, `base.1`, `base.2`... for which neither the name nor
/// any `name + extra` exists. [from] skips the lower numbers.
Future<({String name, int n})> _freeName(
  String base, {
  List<String> extras = const [],
  int from = 0,
}) async {
  for (var n = from; ; n++) {
    final name = n == 0 ? base : '$base.$n';
    var free = !await _exists(File(name));
    for (final extra in extras) {
      free = free && !await _exists(File('$name$extra'));
    }
    if (free) return (name: name, n: n);
  }
}

/// The path of set-aside number [number] of [database]: `.corrupt`, then
/// `.corrupt.1`, `.corrupt.2`...
String corruptSetAsidePath(File database, int number) => number == 0
    ? '${database.path}.corrupt'
    : '${database.path}.corrupt.$number';

/// Moves a damaged database set (main file, -wal, -shm, -journal) to
/// `<db>.corrupt[.N]` so a fresh database can take the live name. Returns N.
///
/// Forward-only and resumable, never overwrites and never deletes: `.readopt`
/// is written first, N is claimed with an exclusive create and recorded in
/// `.damage` before the first rename, and a call after a failure continues
/// into the same N. Sidecars that appear after the main file moved go to
/// `.late`. A set whose main file already moved while a live main file exists
/// is a fresh database: nothing is touched. [renameFile] is a test seam.
Future<int> setAsideCorruptDatabase(
  File database,
  DatabaseDamage damage, {
  Future<void> Function(File source, String destination)? renameFile,
}) async {
  final rename = renameFile ?? renameWithRetry;
  final readopt = readoptMarkerFile(database);
  if (!await _exists(readopt)) await readopt.writeAsString('', flush: true);
  var number = damage.setAside;
  if (number == null) {
    number = await _claimSetAside(database);
    await writeDamageMarker(database, damage.withSetAside(number));
  }
  final target = File(corruptSetAsidePath(database, number));
  final movedMain = await _exists(target) && await target.length() > 0;
  if (movedMain && await _exists(database)) return number;
  const sidecars = ['-wal', '-shm', '-journal'];
  if (!movedMain) {
    for (final suffix in sidecars) {
      final source = File('${database.path}$suffix');
      if (!await _exists(source)) continue;
      final destination = '${target.path}$suffix';
      await rename(
        source,
        await _exists(File(destination))
            ? (await _freeName('$destination.late')).name
            : destination,
      );
    }
    if (await _exists(database)) await rename(database, target.path);
  }
  // Anything a second process recreated meanwhile must not meet a fresh file.
  for (final suffix in sidecars) {
    final source = File('${database.path}$suffix');
    if (!await _exists(source)) continue;
    await rename(source, (await _freeName('${target.path}$suffix.late')).name);
  }
  return number;
}

Future<int> _claimSetAside(File database) async {
  final base = '${database.path}.corrupt';
  for (var from = 0; ;) {
    final free = await _freeName(
      base,
      extras: const ['-wal', '-shm', '-journal'],
      from: from,
    );
    try {
      await File(free.name).create(exclusive: true);
      return free.n;
    } on FileSystemException {
      if (!await _exists(File(free.name))) rethrow;
      from = free.n + 1;
    }
  }
}

/// Compares in chunks so a large WAL is never held in memory twice.
Future<bool> _sameContent(File a, File b) async {
  if (await a.length() != await b.length()) return false;
  final ra = await a.open();
  final rb = await b.open();
  try {
    const chunk = 1 << 20;
    while (true) {
      final x = await ra.read(chunk);
      final y = await rb.read(chunk);
      if (!const ListEquality<int>().equals(x, y)) return false;
      if (x.isEmpty) return true;
    }
  } finally {
    await ra.close();
    await rb.close();
  }
}
