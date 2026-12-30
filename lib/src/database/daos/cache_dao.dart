import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/database/database_utils.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/cached_tracks_table.dart';
import 'package:navis/src/database/tables/listenbrainz_weekly_cache_table.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:path/path.dart' as p;

part 'cache_dao.g.dart';

/// Metadata for one permanent download whose library row still exists.
typedef DownloadMetadataGap = ({
  String songId,
  String title,
  String? artist,
  List<ArtistRef>? artists,
  String? album,
  String? albumId,
  String? coverArt,
  bool hasSyncedLyrics,
  bool hasPlainLyrics,
  ExternalLyricsCacheTableData? lyricsCache,
});

const _containerMarker = '/Containers/Data/Application/';
final _containerRoot = RegExp(
  r'^.*/Containers/Data/Application/[0-9A-Fa-f-]{36}$',
);
// Non-greedy: the first container segment is the app's; a folder with that
// shape nested deeper inside it is user content.
final _containerPrefix = RegExp(
  r'^.*?/Containers/Data/Application/[0-9A-Fa-f-]{36}(?=/|$)',
);

/// [path] moved to the container root [home], or null when [path] is not in an
/// iOS app container or already is in [home].
String? rebaseContainerPath(String path, String home) {
  final match = _containerPrefix.matchAsPrefix(path);
  if (match == null || match.group(0) == home) return null;
  return '$home${path.substring(match.end)}';
}

@DriftAccessor(tables: [CachedTracksTable, ListenBrainzWeeklyCacheTable])
class CacheDao extends DatabaseAccessor<NavisDatabase>
    with NavisDaoTransactions, _$CacheDaoMixin {
  new(super.attachedDatabase);

  Stream<List<CachedTracksTableData>> watchCachedTracks() {
    final query = select(cachedTracksTable)
      ..orderBy([(table) => OrderingTerm.desc(table.lastAccessedAt)]);
    return query.watch();
  }

  /// Watch only tracks of a given [cacheType] (rolling or permanent).
  Stream<List<CachedTracksTableData>> watchCachedTracksByType(
    CacheType cacheType,
  ) {
    final query = select(cachedTracksTable)
      ..where((t) => t.cacheType.equalsValue(cacheType))
      ..orderBy([(t) => OrderingTerm.desc(t.lastAccessedAt)]);
    return query.watch();
  }

  Future<void> upsertCachedTrack(CachedTracksTableCompanion companion) {
    return into(cachedTracksTable).insertOnConflictUpdate(companion);
  }

  /// Upserts [companions] in transactions of [chunkSize] rows, so every
  /// cache-derived query re-runs once per chunk instead of once per row.
  Future<void> upsertCachedTracks(
    List<CachedTracksTableCompanion> companions, {
    int chunkSize = 250,
  }) async {
    for (var offset = 0; offset < companions.length; offset += chunkSize) {
      final end = offset + chunkSize < companions.length
          ? offset + chunkSize
          : companions.length;
      await batch(
        (batch) => batch.insertAllOnConflictUpdate(
          cachedTracksTable,
          companions.sublist(offset, end),
        ),
      );
    }
  }

  /// Like [upsertCachedTrack] but never downgrades a [CacheType.permanent]
  /// entry to [CacheType.rolling]. Use this when the rolling cache registers a
  /// playback write so that already-downloaded tracks keep their status.
  Future<void> upsertRollingCachedTrack(CachedTracksTableCompanion companion) =>
      transaction(() async {
        // Keep the eligibility read and write under the same writer lock.
        final existing = await getCachedTrack(companion.songId.value);
        if (existing != null && existing.cacheType == CacheType.permanent) {
          // Already permanently downloaded — just update the access time.
          await touchTrack(companion.songId.value);
          return;
        }
        await into(cachedTracksTable).insertOnConflictUpdate(companion);
      });

  Future<List<CachedTracksTableData>> getCachedTracks() {
    final query = select(cachedTracksTable);
    return query.get();
  }

  Future<CachedTracksTableData?> getCachedTrack(String songId) {
    final query = select(cachedTracksTable)
      ..where((table) => table.songId.equals(songId))
      ..limit(1);
    return query.getSingleOrNull();
  }

  /// One row, live: the waveform controller follows the playing song's row
  /// (a rolling download completing mid-song) without the whole-list streams.
  Stream<CachedTracksTableData?> watchCachedTrack(String songId) =>
      (select(cachedTracksTable)
            ..where((table) => table.songId.equals(songId))
            ..limit(1))
          .watchSingleOrNull();

  Future<int> getRollingTotalBytes() async {
    final aggregate = cachedTracksTable.fileSize.sum();
    final query = selectOnly(cachedTracksTable)
      ..where(cachedTracksTable.cacheType.equals(CacheType.rolling.name))
      ..addColumns(<Expression<Object>>[aggregate]);
    final row = await query.getSingleOrNull();
    final resolvedCount = row?.read(aggregate) ?? 0;
    return resolvedCount;
  }

  Future<List<CachedTracksTableData>> getRollingEntriesOrderedByLastAccessed({
    int? limit,
  }) {
    final query = select(cachedTracksTable)
      ..where((table) => table.cacheType.equals(CacheType.rolling.name))
      ..orderBy([(table) => OrderingTerm.asc(table.lastAccessedAt)]);
    if (limit != null) {
      query.limit(limit);
    }
    return query.get();
  }

  /// With [rollingOnly] a permanent row is never deleted, even if it was
  /// written between the caller's read and this delete.
  Future<void> deleteCachedTracksBySongIds(
    Iterable<String> songIds, {
    bool rollingOnly = false,
  }) async {
    final ids = songIds.where((id) => id.trim().isNotEmpty).toList();
    if (ids.isEmpty) {
      return;
    }
    // In batches: a download folder can name more songs than SQLite binds
    // in one statement.
    await transaction(() async {
      for (var start = 0; start < ids.length; start += 500) {
        final batch = ids.sublist(
          start,
          start + 500 < ids.length ? start + 500 : ids.length,
        );
        await (delete(cachedTracksTable)..where(
              (table) =>
                  table.songId.isIn(batch) &
                  (rollingOnly
                      ? table.cacheType.equals(CacheType.rolling.name)
                      : const Constant(true)),
            ))
            .go();
      }
    });
  }

  Future<void> touchTrack(String songId) async {
    await (update(
      cachedTracksTable,
    )..where((table) => table.songId.equals(songId))).write(
      CachedTracksTableCompanion(lastAccessedAt: Value(DateTime.now())),
    );
  }

  Future<void> removeCachedTrack(String songId) {
    return (delete(
      cachedTracksTable,
    )..where((table) => table.songId.equals(songId))).go();
  }

  /// Get all song IDs that are permanently cached.
  Future<Set<String>> getPermanentlyCachedSongIds() async {
    final query = selectOnly(cachedTracksTable)
      ..where(cachedTracksTable.cacheType.equals(CacheType.permanent.name))
      ..addColumns([cachedTracksTable.songId]);
    final rows = await query.get();
    return rows.map((r) => r.read(cachedTracksTable.songId)!).toSet();
  }

  /// Reads download metadata and non-empty lyrics presence in one query.
  Future<List<DownloadMetadataGap>> getPermanentDownloadMetadata() async {
    // The inner song join intentionally skips orphans with no lookup metadata.
    final songs = attachedDatabase.songsTable;
    final lyrics = attachedDatabase.externalLyricsCacheTable;
    final query = selectOnly(cachedTracksTable)
      ..join([
        innerJoin(
          songs,
          songs.id.equalsExp(cachedTracksTable.songId),
          useColumns: false,
        ),
        leftOuterJoin(
          lyrics,
          lyrics.songId.equalsExp(songs.id),
          useColumns: true,
        ),
      ])
      ..addColumns([
        songs.id,
        songs.title,
        songs.artistName,
        songs.artists,
        songs.albumName,
        songs.albumId,
        songs.coverArt,
      ])
      ..where(cachedTracksTable.cacheType.equalsValue(CacheType.permanent));
    return (await query.get())
        .map((row) {
          final cache = row.readTableOrNull(lyrics);
          return (
            songId: row.read(songs.id)!,
            title: row.read(songs.title)!,
            artist: row.read(songs.artistName),
            artists: row.readWithConverter(songs.artists),
            album: row.read(songs.albumName),
            albumId: row.read(songs.albumId),
            coverArt: row.read(songs.coverArt),
            hasSyncedLyrics: cache?.syncedLyrics?.trim().isNotEmpty ?? false,
            hasPlainLyrics: cache?.plainLyrics?.trim().isNotEmpty ?? false,
            lyricsCache: cache,
          );
        })
        .toList(growable: false);
  }

  /// Get all permanent cache entries (for stale-file pruning).
  /// Forgets every cached or downloaded track whose file lies outside
  /// [root], returning how many were forgotten. Android `content://` grants
  /// are kept.
  ///
  /// A clone diagnostics profile is a copy of a real profile, so these rows
  /// can name the user's own downloads and cache files; the clone's download
  /// normalization, cache eviction or catalog deletions would then move or
  /// delete them. Gates that need media copy it inside [root] first.
  Future<int> forgetEntriesOutside(String root) async {
    final normalizedRoot = p.normalize(p.absolute(root));
    final rows = await select(cachedTracksTable).get();
    final outside = <String>[
      for (final row in rows)
        if (!row.filePath.startsWith('content://') &&
            !p.isWithin(normalizedRoot, p.normalize(p.absolute(row.filePath))))
          row.songId,
    ];
    if (outside.isEmpty) return 0;
    await deleteCachedTracksBySongIds(outside);
    return outside.length;
  }

  /// iOS can give the app a new container (a new UUID in every absolute path)
  /// when it is updated or reinstalled, while Navis stores absolute paths.
  /// Rewrites the container prefix of every stored path, the cache rows and the
  /// finish journal of queued downloads, to [home] (the current container
  /// root). Does nothing when [home] is not an app container or when no path
  /// differs. Returns the number of rewritten cache rows.
  Future<int> rebaseContainerPaths(String home) async {
    if (!_containerRoot.hasMatch(home)) return 0;
    return transaction(() async {
      var rewritten = 0;
      // Rows already under [home] are the normal case: leave them to SQLite.
      final own = '${_escapeLike(home)}/%';
      final rows =
          await (select(cachedTracksTable)..where(
                (t) =>
                    t.filePath.like('%$_containerMarker%') &
                    t.filePath.like(own, escapeChar: r'\').not(),
              ))
              .get();
      for (final row in rows) {
        final path = rebaseContainerPath(row.filePath, home);
        if (path == null) continue;
        await (update(cachedTracksTable)
              ..where((t) => t.songId.equals(row.songId)))
            .write(CachedTracksTableCompanion(filePath: Value(path)));
        rewritten++;
      }
      final queue = attachedDatabase.downloadQueueTable;
      final items = await (attachedDatabase.select(
        queue,
      )..where((t) => t.finishJournal.like('%$_containerMarker%'))).get();
      for (final item in items) {
        final journal = _rebaseJournal(item.finishJournal!, home);
        if (journal == null) continue;
        await (attachedDatabase.update(queue)
              ..where((t) => t.id.equals(item.id)))
            .write(DownloadQueueTableCompanion(finishJournal: Value(journal)));
      }
      return rewritten;
    });
  }

  static String _escapeLike(String value) => value
      .replaceAll(r'\', r'\\')
      .replaceAll('%', r'\%')
      .replaceAll('_', r'\_');

  static String? _rebaseJournal(String journal, String home) {
    try {
      final decoded = jsonDecode(journal);
      if (decoded is! Map<String, dynamic>) return null;
      var changed = false;
      for (final entry in decoded.entries.toList()) {
        final value = entry.value;
        if (value is! String) continue;
        final path = rebaseContainerPath(value, home);
        if (path == null) continue;
        decoded[entry.key] = path;
        changed = true;
      }
      return changed ? jsonEncode(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  Future<List<CachedTracksTableData>> getPermanentEntries() {
    final query = select(cachedTracksTable)
      ..where((t) => t.cacheType.equals(CacheType.permanent.name));
    return query.get();
  }

  /// Return full cache rows keyed by songId.
  ///
  /// Used by download enqueue paths that need format/bitrate compatibility
  /// checks without issuing one lookup per song.
  Future<Map<String, CachedTracksTableData>> getCachedTracksForSongIds(
    Iterable<String> songIds,
  ) async {
    final ids = songIds.where((id) => id.trim().isNotEmpty).toList();
    if (ids.isEmpty) return {};
    final result = <String, CachedTracksTableData>{};
    for (final chunk in chunked(ids, 500)) {
      final rows = await (select(
        cachedTracksTable,
      )..where((t) => t.songId.isIn(chunk))).get();
      for (final r in rows) {
        result[r.songId] = r;
      }
    }
    return result;
  }

  Future<List<ListenBrainzWeeklyCacheTableData>>
  getListenBrainzWeeklyCacheForUser(String userName) {
    final query = select(listenBrainzWeeklyCacheTable)
      ..where((table) => table.listenBrainzUserName.equals(userName))
      ..orderBy([(table) => OrderingTerm.asc(table.sourcePatch)]);
    return query.get();
  }

  Future<String?> getLatestListenBrainzWeeklyCacheUserName() async {
    final query = selectOnly(listenBrainzWeeklyCacheTable)
      ..addColumns(<Expression<Object>>[
        listenBrainzWeeklyCacheTable.listenBrainzUserName,
      ])
      ..orderBy([OrderingTerm.desc(listenBrainzWeeklyCacheTable.fetchedAt)])
      ..limit(1);
    final row = await query.getSingleOrNull();
    return row?.read(listenBrainzWeeklyCacheTable.listenBrainzUserName);
  }

  Future<void> upsertListenBrainzWeeklyCache(
    ListenBrainzWeeklyCacheTableCompanion companion,
  ) {
    return into(listenBrainzWeeklyCacheTable).insertOnConflictUpdate(companion);
  }

  Future<void> deleteListenBrainzWeeklyCacheForUserSources(
    String userName,
    Iterable<String> sourcePatches,
  ) async {
    final sources = sourcePatches
        .map((sourcePatch) => sourcePatch.trim())
        .where((sourcePatch) => sourcePatch.isNotEmpty)
        .toList(growable: false);
    if (sources.isEmpty) {
      return;
    }
    await (delete(listenBrainzWeeklyCacheTable)..where(
          (table) =>
              table.listenBrainzUserName.equals(userName) &
              table.sourcePatch.isIn(sources),
        ))
        .go();
  }
}
