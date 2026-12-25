import 'dart:io';
import 'dart:math';

import 'package:navis/src/utils/app_logger.dart';

/// Tells whether the app process that holds a sync lease still runs.
///
/// A killed app leaves its lease behind, and the next start must not wait for
/// it to expire. On phones only one app process exists, so another process is
/// always gone. On desktop two Navis windows can share one library: each
/// process locks its own byte of a file next to the database, and the system
/// drops that lock when the process ends, however it ends.
class SyncLeaseProcess {
  new(this._readDatabasePath, {bool? singleProcess})
    : _singleProcess = singleProcess ?? (Platform.isAndroid || Platform.isIOS);

  final Future<String> Function() _readDatabasePath;
  final bool _singleProcess;

  /// This process (strictly: this isolate, and Android runs one app engine at
  /// a time), and its byte in the lock file.
  static final int id = 1 + Random.secure().nextInt(0x7ffffffe);

  /// One open handle per database for the life of the process: closing any
  /// handle to a file drops the process's POSIX locks on it.
  static final Map<String, Future<RandomAccessFile?>> _files = {};

  Future<RandomAccessFile?> _lockFile() async {
    final path = await _readDatabasePath();
    // An in-memory database has no other process.
    if (path.isEmpty) return null;
    return await (_files[path] ??= _lockOwnByte('$path.sync-lock'));
  }

  static Future<RandomAccessFile?> _lockOwnByte(String path) async {
    RandomAccessFile? file;
    try {
      file = await File(path).open(mode: FileMode.append);
      return await file.lock(FileLock.exclusive, id, id + 1);
    } on FileSystemException catch (error) {
      // No locks here (some network folders): leases expire as before.
      AppLogger.warning('Sync lease process lock: ${error.runtimeType}.');
      await file?.close();
      return null;
    }
  }

  /// Puts this process into [token], unless other processes could not tell
  /// that it still runs.
  Future<String> mark(String token) async =>
      _singleProcess || await _lockFile() != null ? '$id:$token' : token;

  /// Whether the process that holds the foreground lease [token] has ended.
  /// Phones always mark theirs, so an unmarked token there is left over from
  /// the older version an update replaced. On desktop it may be a window that
  /// still runs (an older version, no lock).
  Future<bool> isGone(String token) async {
    if (!token.contains(':')) return _singleProcess;
    final other = int.tryParse(token.split(':').first);
    if (other == null || other == id) return false;
    if (_singleProcess) return true;
    final file = await _lockFile();
    if (file == null) return false;
    try {
      await file.lock(FileLock.exclusive, other, other + 1);
      await file.unlock(other, other + 1);
      return true;
    } on FileSystemException {
      return false;
    }
  }
}
