import 'dart:io';

import 'package:navis/src/database/daos/cache_dao.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/player/data/waveform/waveform_peaks.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Peaks files in `<applicationSupport>/waveforms/`, the one root for rolling
/// and permanent songs. Support storage, not the OS-clearable cache, so a
/// download's waveform survives cache clears and library resets.
///
/// Nothing deletes a file when the audio goes. [reconcile] drops every file
/// that no `complete` `cached_tracks` row names.
class WaveformStore {
  WaveformStore({Future<Directory> Function()? readApplicationSupportDirectory})
    : _readSupport =
          readApplicationSupportDirectory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _readSupport;

  /// Older than this, a `.tmp` is a crashed write, not one in flight.
  static const _staleTmp = Duration(hours: 1);

  Future<Directory> _root() async =>
      Directory(p.join((await _readSupport()).path, 'waveforms'));

  Future<File> _file(WaveformKey key) async =>
      File(p.join((await _root()).path, key.fileName));

  /// A cheap stat, for a lookup that must not decode.
  Future<bool> exists(WaveformKey key) async => (await _file(key)).exists();

  /// Null when absent, damaged, or written for a different song, size or
  /// format (the file name is a hash; the header is the truth).
  Future<WaveformPeaks?> read(WaveformKey key) async {
    try {
      final decoded = parseWaveform(await (await _file(key)).readAsBytes());
      return decoded?.key == key ? decoded!.peaks : null;
    } on FileSystemException {
      return null;
    }
  }

  /// Writes a `.tmp` and renames it, so a reader never sees a partial file.
  /// False when the write failed; the line simply stays.
  Future<bool> write(WaveformKey key, WaveformPeaks peaks) async {
    try {
      final target = await _file(key);
      await target.parent.create(recursive: true);
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(encodeWaveform(key, peaks), flush: true);
      await tmp.rename(target.path);
      return true;
    } on Object catch (error) {
      AppLogger.debug('Waveform write failed: ${error.runtimeType}.');
      return false;
    }
  }

  Future<void> delete(WaveformKey key) async {
    try {
      await (await _file(key)).delete();
    } on FileSystemException {
      // Already gone.
    }
  }

  /// Sign-out with a wipe: removes the whole folder.
  Future<void> deleteAll() async {
    try {
      final root = await _root();
      if (await root.exists()) await root.delete(recursive: true);
    } on FileSystemException catch (error) {
      AppLogger.debug('Waveform wipe failed: ${error.runtimeType}.');
    }
  }

  /// Deletes every peaks file with no `complete` row in `cached_tracks` (and
  /// crashed `.tmp` leftovers); returns how many files it removed.
  ///
  /// Guards: does nothing when `cached_tracks` has no rows at all (a wiped
  /// table must never delete download peaks) or while [resetRunning] (a
  /// library reset or cache upgrade is in flight; the caller passes the
  /// existing `cacheSystemUpgradeRequiredProvider != false`).
  Future<int> reconcile(CacheDao cache, {bool resetRunning = false}) async {
    if (resetRunning) return 0;
    final root = await _root();
    if (!await root.exists()) return 0;
    // Listed before the rows are read: a file written for a row that turns
    // complete during a long sweep is not in this list, so it is never judged
    // against rows older than itself.
    final List<FileSystemEntity> entities;
    try {
      entities = await root.list().toList();
    } on FileSystemException catch (error) {
      AppLogger.debug('Waveform sweep stopped: ${error.runtimeType}.');
      return 0;
    }
    final rows = await cache.getCachedTracks();
    if (rows.isEmpty) return 0;
    final live = {
      for (final row in rows)
        if (row.downloadStatus == DownloadStatus.complete)
          WaveformKey(
            songId: row.songId,
            fileSize: row.fileSize,
            format: row.format,
          ).fileName,
    };
    var removed = 0;
    Future<void> sweepFile(File file, {required bool stale}) async {
      if (!stale) return;
      await file.delete();
      removed++;
    }

    Future<bool> old(File file) async =>
        DateTime.now().difference(await file.lastModified()) > _staleTmp;

    try {
      for (final entity in entities) {
        if (entity is File) {
          final name = p.basename(entity.path);
          await sweepFile(
            entity,
            stale: name.endsWith('.tmp')
                ? await old(entity)
                : !live.contains(name),
          );
        } else if (entity is Directory && p.basename(entity.path) == 'tmp') {
          // Desktop decode WAVs (`peaks-N.wav`): leftovers of a crash or a
          // delete Windows refused.
          await for (final inner in entity.list()) {
            if (inner is File) await sweepFile(inner, stale: await old(inner));
          }
        }
      }
    } on FileSystemException catch (error) {
      AppLogger.debug('Waveform sweep stopped: ${error.runtimeType}.');
    }
    return removed;
  }
}
