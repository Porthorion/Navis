import 'package:drift/drift.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/albums_table.dart';
import 'package:navis/src/database/tables/play_history_table.dart';
import 'package:navis/src/database/tables/recent_searches_table.dart';
import 'package:navis/src/database/tables/songs_table.dart';

part 'history_dao.g.dart';

/// How many recent searches are kept.
const int kRecentSearchLimit = 20;

@DriftAccessor(
  tables: [PlayHistoryTable, RecentSearchesTable, SongsTable, AlbumsTable],
)
class HistoryDao extends DatabaseAccessor<NavisDatabase>
    with NavisDaoTransactions, _$HistoryDaoMixin {
  new(super.attachedDatabase);

  Stream<List<PlayHistoryTableData>> watchPlayHistory({int limit = 100}) {
    final query = select(playHistoryTable)
      ..orderBy([(table) => OrderingTerm.desc(table.playedAt)])
      ..limit(limit);
    return query.watch();
  }

  Future<void> addPlayHistory(String songId) async {
    await into(playHistoryTable).insert(
      PlayHistoryTableCompanion.insert(
        songId: songId,
        playedAt: DateTime.now(),
      ),
      mode: InsertMode.insertOrIgnore,
    );
  }

  /// The most recently played songs, each once. A song the server lost stays in
  /// the history but is left out here unless a complete download still plays
  /// it; a rolling cache copy does not.
  Stream<List<SongsTableData>> watchRecentlyPlayedSongs({int limit = 20}) {
    // Over-fetch to compensate for duplicate song entries, then
    // deduplicate in Dart so each song appears only once (most recent
    // play wins) and replayed songs are pushed to the front of the list.
    final query =
        select(playHistoryTable).join([
            innerJoin(
              songsTable,
              songsTable.id.equalsExp(playHistoryTable.songId),
            ),
          ])
          // selectableForBulkUse accepts any complete copy; the resolver plays
          // a song the server lost only from a download.
          ..where(
            attachedDatabase.libraryDao.selectableForBulkUse &
                (songsTable.serverDeletedAt.isNull() |
                    const CustomExpression<bool>(
                      'EXISTS (SELECT 1 FROM cached_tracks c '
                      'WHERE c.song_id = songs.id '
                      "AND c.cache_type = 'permanent' "
                      "AND c.download_status = 'complete')",
                    )),
          )
          ..orderBy([OrderingTerm.desc(playHistoryTable.playedAt)])
          ..limit(limit * 5);

    return query.watch().map((rows) {
      final seen = <String>{};
      final songs = <SongsTableData>[];
      for (final row in rows) {
        final song = row.readTable(songsTable);
        if (seen.add(song.id)) {
          songs.add(song);
          if (songs.length >= limit) break;
        }
      }
      return songs;
    });
  }

  /// Watch recently played **albums** by deriving them from play history.
  ///
  /// Joins play_history → songs → albums, deduplicates by album ID and
  /// returns distinct albums in most-recently-played order.
  Stream<List<AlbumsTableData>> watchRecentlyPlayedAlbums({int? limit = 20}) {
    final query = select(playHistoryTable).join([
      innerJoin(songsTable, songsTable.id.equalsExp(playHistoryTable.songId)),
      innerJoin(albumsTable, albumsTable.id.equalsExp(songsTable.albumId)),
    ])..orderBy([OrderingTerm.desc(playHistoryTable.playedAt)]);
    if (limit != null) {
      query.limit(limit * 5);
    }

    return query.watch().map((rows) {
      final seen = <String>{};
      final albums = <AlbumsTableData>[];
      for (final row in rows) {
        final album = row.readTable(albumsTable);
        if (seen.add(album.id)) {
          albums.add(album);
          if (limit != null && albums.length >= limit) break;
        }
      }
      return albums;
    });
  }

  /// When anything was last played (the newest play-history row), or null.
  Stream<DateTime?> watchLastPlayedAt() {
    final newest = playHistoryTable.playedAt.max();
    return (selectOnly(
      playHistoryTable,
    )..addColumns([newest])).map((row) => row.read(newest)).watchSingle();
  }

  /// When [albumId] was last played (its newest play-history row), or null.
  Stream<DateTime?> watchAlbumLastPlayedAt(String albumId) {
    final newest = playHistoryTable.playedAt.max();
    final query =
        selectOnly(playHistoryTable).join([
            innerJoin(
              songsTable,
              songsTable.id.equalsExp(playHistoryTable.songId),
            ),
          ])
          ..addColumns([newest])
          ..where(songsTable.albumId.equals(albumId));
    return query.map((row) => row.read(newest)).watchSingle();
  }

  /// Distinct songs played within [halfWindow] of [center] (edges included),
  /// newest play first, each with its newest play inside that window.
  Stream<List<({SongsTableData song, DateTime playedAt})>>
  watchSongsPlayedAround(
    DateTime center, {
    Duration halfWindow = const Duration(days: 3),
    int? limit = 5,
  }) {
    final query =
        select(playHistoryTable).join([
            innerJoin(
              songsTable,
              songsTable.id.equalsExp(playHistoryTable.songId),
            ),
          ])
          ..where(
            playHistoryTable.playedAt.isBetweenValues(
              center.subtract(halfWindow),
              center.add(halfWindow),
            ),
          )
          ..orderBy([OrderingTerm.desc(playHistoryTable.playedAt)]);
    // ponytail: deduplicated in Dart like watchRecentlyPlayedSongs; a window
    // holds a few days of plays. Group in SQL if one ever holds thousands.
    return query.watch().map((rows) {
      final seen = <String>{};
      final plays = <({SongsTableData song, DateTime playedAt})>[];
      for (final row in rows) {
        final song = row.readTable(songsTable);
        if (!seen.add(song.id)) continue;
        plays.add((song: song, playedAt: row.read(playHistoryTable.playedAt)!));
        if (plays.length == limit) break;
      }
      return plays;
    });
  }

  /// Newest first. Equal timestamps (second resolution) fall back to the row
  /// id, which grows with every save because [saveSearchQuery] re-inserts.
  Stream<List<RecentSearchesTableData>> watchRecentSearches({
    int limit = kRecentSearchLimit,
  }) {
    final query = select(recentSearchesTable)
      ..orderBy([
        (table) => OrderingTerm.desc(table.searchedAt),
        (table) => OrderingTerm.desc(const CustomExpression<int>('rowid')),
      ])
      ..limit(limit);
    return query.watch();
  }

  /// Saves [queryText] as the newest recent search. A query that differs only
  /// by case replaces the older spelling, and only the newest
  /// [kRecentSearchLimit] rows are kept.
  Future<void> saveSearchQuery(String queryText) {
    final text = queryText.trim();
    if (text.isEmpty) return Future<void>.value();
    return transaction(() async {
      await customUpdate(
        'DELETE FROM recent_searches WHERE lower(query) = lower(?)',
        variables: [Variable<String>(text)],
        updates: {recentSearchesTable},
      );
      await into(recentSearchesTable).insert(
        RecentSearchesTableCompanion(
          query: Value(text),
          searchedAt: Value(DateTime.now()),
        ),
      );
      await customUpdate(
        'DELETE FROM recent_searches WHERE rowid NOT IN ( '
        'SELECT rowid FROM recent_searches '
        'ORDER BY searched_at DESC, rowid DESC LIMIT $kRecentSearchLimit)',
        updates: {recentSearchesTable},
      );
    });
  }

  Future<void> removeRecentSearch(String queryText) {
    return (delete(
      recentSearchesTable,
    )..where((table) => table.query.equals(queryText))).go();
  }

  /// Empties the recent searches only; play history is untouched.
  Future<void> clearRecentSearches() => delete(recentSearchesTable).go();
}
