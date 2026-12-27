import 'dart:io';

import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/sync_write_fence.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/utils/app_logger.dart';

/// Clears the recoverable, server-derived local library state while retaining
/// permanent downloads, account credentials, and device settings.
class LibraryCacheResetService {
  new({
    required this._database,
    this._clearCoverArt,
    this._clearIntegrationMatches,
  });

  final NavisDatabase _database;
  final Future<void> Function()? _clearCoverArt;
  final Future<void> Function()? _clearIntegrationMatches;

  Future<void> reset({int? renewalEpoch}) async {
    final rollingTracks = await _database.cacheDao
        .watchCachedTracksByType(CacheType.rolling)
        .first;
    for (final track in rollingTracks) {
      for (final suffix in <String>['', '.part', '.mime']) {
        try {
          final file = File('${track.filePath}$suffix');
          if (file.existsSync()) {
            await file.delete();
          }
        } on FileSystemException {
          // Cache cleanup is best-effort; remove the database entry below so
          // the source resolver never treats a missing file as usable.
        }
      }
    }
    if (rollingTracks.isNotEmpty) {
      await _database.cacheDao.deleteCachedTracksBySongIds(
        rollingTracks.map((track) => track.songId),
      );
    }
    // Only the database erase belongs to a sync lease the caller may hold.
    await _bestEffort('Cover art', _clearCoverArt);
    await _database.libraryDao.clearLibraryData(renewalEpoch: renewalEpoch);
    await _bestEffort('Integration match', _clearIntegrationMatches);
  }

  /// A clear that fails is logged: a failed reset is tried again, and that
  /// would erase the library a second time.
  static Future<void> _bestEffort(
    String what,
    Future<void> Function()? clear,
  ) async {
    try {
      await SyncWriteFence.outside(() async => await clear?.call());
    } on Object catch (error) {
      AppLogger.warning('$what clear failed: ${error.runtimeType}.');
    }
  }
}
