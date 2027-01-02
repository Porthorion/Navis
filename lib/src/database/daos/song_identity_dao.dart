import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:meta/meta.dart' show visibleForTesting;
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/utils/song_id_utils.dart';
import 'package:navis/src/features/downloads/data/android_saf_storage.dart';
import 'package:navis/src/database/tables/albums_table.dart';
import 'package:navis/src/database/tables/artists_table.dart';
import 'package:navis/src/database/tables/cached_tracks_table.dart';
import 'package:navis/src/database/tables/download_queue_table.dart';
import 'package:navis/src/database/tables/entity_identity_aliases_table.dart';
import 'package:navis/src/database/tables/external_lyrics_cache_table.dart';
import 'package:navis/src/database/tables/listenbrainz_feedback_queue_table.dart';
import 'package:navis/src/database/tables/listenbrainz_weekly_cache_table.dart';
import 'package:navis/src/database/tables/match_flow_songs_table.dart';
import 'package:navis/src/database/tables/parent_moves_table.dart';
import 'package:navis/src/database/tables/play_history_table.dart';
import 'package:navis/src/database/tables/play_queue_items_table.dart';
import 'package:navis/src/database/tables/playlist_songs_table.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/database/tables/scrobble_queue_table.dart';
import 'package:navis/src/database/tables/songs_table.dart';
import 'package:navis/src/database/tables/star_sync_queue_table.dart';
import 'package:navis/src/utils/metadata_normalization.dart';
import 'package:navis/src/database/daos/download_queue_dao.dart';

part 'song_identity_dao.g.dart';

class SongIdentityAlias {
  const new({
    required this.oldSongId,
    required this.canonicalSongId,
    required this.matchReason,
    required this.matchedAt,
  });

  final String oldSongId;
  final String canonicalSongId;
  final String matchReason;
  final DateTime matchedAt;
}

class SongIdentityRemapResult {
  const new({required this.alias, this.restoredLike = false});

  final SongIdentityAlias alias;

  /// True when the replacement row lacked the old row's like and the like was
  /// carried forward with its original local timestamp plus a server star
  /// action, so other clients receive the recovered favorite.
  final bool restoredLike;
}

class ProvisionalGarbageCollectionResult {
  const new({required this.songs, required this.albums, required this.artists});

  final int songs;
  final int albums;
  final int artists;
}

/// What the server said about an album or artist id. [hasContent]: it lists
/// songs (an artist: albums). [songIds] are the songs an album lists,
/// [starredSongIds] those of them that carry a star, [starred] whether the
/// album itself does. For a song id,
/// [hasContent]: it answers for this id and is not liked.
typedef MovedParentAnswer = ({
  bool found,
  bool hasContent,
  Set<String> songIds,
  Set<String> starredSongIds,
  bool starred,
});

/// A liked or rated parent that songs moved away from (`parent_moves`).
class MovedParent {
  new({required this.type, required this.oldId});

  /// 'album' or 'artist'.
  final String type;
  final String oldId;

  /// The songs on record.
  final Set<String> songs = <String>{};

  /// Where the evidence says the songs went.
  final Set<String> recorded = <String>{};

  /// Where the recorded songs are now, with those on each.
  final Map<String, Set<String>> current = <String, Set<String>>{};
}

@DriftAccessor(
  tables: [
    ArtistsTable,
    AlbumsTable,
    SongsTable,
    EntityIdentityAliasTable,
    CachedTracksTable,
    DownloadQueueTable,
    PlayHistoryTable,
    PlayQueueItemsTable,
    PlaylistSongsTable,
    MatchFlowSongsTable,
    ExternalLyricsCacheTable,
    ScrobbleQueueTable,
    ListenBrainzFeedbackQueueTable,
    StarSyncQueueTable,
    ListenBrainzWeeklyCacheTable,
    ParentMoveTable,
  ],
)
class SongIdentityDao extends DatabaseAccessor<NavisDatabase>
    with NavisDaoTransactions, _$SongIdentityDaoMixin {
  new(super.attachedDatabase);

  @visibleForTesting
  bool isIOS = Platform.isIOS;

  /// Keeps the old-to-new parent link of [incoming] server songs before their
  /// rows are rewritten; call it in the same transaction as that write. Only
  /// parents with something to lose are recorded: liked, a rated album, or one
  /// with a queued like or rating. Remote catalog parents never are.
  Future<void> recordParentMoves(Iterable<SongsTableCompanion> incoming) async {
    final rows = [
      for (final song in incoming)
        [
          song.id.value,
          song.albumId.present ? song.albumId.value : null,
          song.artistId.present ? song.artistId.value : null,
        ],
    ];
    if (rows.isEmpty) return;
    final variables = [Variable<String>(jsonEncode(rows))];
    final updates = {parentMoveTable};
    for (final (kind, column) in const [('album', 1), ('artist', 2)]) {
      final moves =
          "(SELECT json_extract(value, '\$[0]') AS song_id, "
          "json_extract(value, '\$[$column]') AS target_id "
          'FROM json_each(?)) AS m';
      final old = 's.${kind}_id';
      // A song already on record moved again, whatever it is leaving now.
      // CROSS JOIN and the unary + keep the plan on the song_id index; a scan
      // of the evidence per page takes minutes on a large retag.
      await customUpdate(
        'INSERT INTO parent_moves (parent_type, old_id, song_id, target_id) '
        'SELECT e.parent_type, e.old_id, e.song_id, m.target_id '
        'FROM $moves CROSS JOIN parent_moves e ON e.song_id = m.song_id '
        "WHERE +e.parent_type = '$kind' AND m.target_id <> '' "
        'AND e.target_id <> m.target_id '
        'ON CONFLICT (parent_type, old_id, song_id) '
        'DO UPDATE SET target_id = excluded.target_id, '
        // A song row already on the new target was re-pointed by a remap of
        // the target; any other song moved on.
        // A row with no destination yet always wakes.
        "settled = settled AND parent_moves.target_id <> '' "
        'AND EXISTS (SELECT 1 FROM songs s '
        'WHERE s.id = excluded.song_id '
        'AND s.${kind}_id = excluded.target_id)',
        variables: variables,
        updates: updates,
      );
      await customUpdate(
        'INSERT INTO parent_moves (parent_type, old_id, song_id, target_id) '
        "SELECT '$kind', $old, s.id, m.target_id "
        'FROM $moves CROSS JOIN songs s ON s.id = m.song_id '
        "WHERE m.target_id <> '' AND $old <> m.target_id "
        'AND ${_hasSomethingToLose(kind)} '
        'ON CONFLICT (parent_type, old_id, song_id) '
        'DO UPDATE SET target_id = excluded.target_id, settled = 0',
        variables: variables,
        updates: updates,
      );
      // Back on its old parent: nothing moved.
      await customUpdate(
        "DELETE FROM parent_moves WHERE +parent_type = '$kind' "
        'AND old_id = target_id AND song_id IN '
        "(SELECT json_extract(value, '\$[0]') FROM json_each(?))",
        variables: variables,
        updates: updates,
      );
    }
  }

  /// Whether the `album_id` or `artist_id` of song `s` is a library parent
  /// that is liked, a rated album, or has a like or rating queued.
  String _hasSomethingToLose(String kind) {
    final id = 's.${kind}_id';
    final rated = kind == 'album' ? ' OR p.user_rating > 0' : '';
    return "$id NOT LIKE 'ext-%' AND $id NOT LIKE 'remote-%' "
        'AND NOT EXISTS (SELECT 1 FROM ${kind}s p '
        'WHERE p.id = $id AND p.is_external = 1) '
        'AND (EXISTS (SELECT 1 FROM ${kind}s p '
        'WHERE p.id = $id AND (p.starred IS NOT NULL$rated)) '
        'OR $id IN (SELECT q.item_id FROM star_sync_queue q '
        "WHERE q.item_type = '$kind'))";
  }

  /// Keeps which parents [songIds] belonged to before they leave the library;
  /// call it in the same transaction, before the rows are deleted or detached.
  /// Where they went is not known yet (`target_id` empty): such a row sleeps,
  /// and only counts towards the old album's size until the song turns up.
  Future<void> recordLeavingSongs(Iterable<String> songIds) async {
    final variables = [
      Variable<String>(jsonEncode(songIds.toList(growable: false))),
    ];
    for (final kind in const ['album', 'artist']) {
      await customUpdate(
        'INSERT INTO parent_moves '
        '(parent_type, old_id, song_id, target_id, settled) '
        "SELECT '$kind', s.${kind}_id, s.id, '', 1 "
        'FROM json_each(?) AS j CROSS JOIN songs s ON s.id = j.value '
        'WHERE s.${kind}_id IS NOT NULL AND ${_hasSomethingToLose(kind)} '
        'ON CONFLICT (parent_type, old_id, song_id) DO NOTHING',
        variables: variables,
        updates: {parentMoveTable},
      );
    }
  }

  /// Drops the evidence about the old parents [oldIds] of one [parentType].
  Future<void> forgetParentMoves(
    String parentType,
    Iterable<String> oldIds,
  ) async {
    await customUpdate(
      'DELETE FROM parent_moves WHERE parent_type = ? '
      'AND old_id IN (SELECT value FROM json_each(?))',
      variables: [
        Variable<String>(parentType),
        Variable<String>(jsonEncode(oldIds.toList(growable: false))),
      ],
      updates: {parentMoveTable},
    );
  }

  /// Puts the evidence about the albums [oldIds] to sleep: they still list
  /// songs, which may be the rest of a retag not seen whole yet. With [songs],
  /// only those rows: one added since the server was asked stays awake.
  Future<void> settleAlbumParentMoves(
    Iterable<String> oldIds, {
    Iterable<String>? songs,
  }) async {
    await customUpdate(
      "UPDATE parent_moves SET settled = 1 WHERE parent_type = 'album' "
      'AND old_id IN (SELECT value FROM json_each(?))'
      '${songs == null ? '' : ' AND song_id IN (SELECT value FROM json_each(?))'}',
      variables: [
        Variable<String>(jsonEncode(oldIds.toList(growable: false))),
        if (songs != null)
          Variable<String>(jsonEncode(songs.toList(growable: false))),
      ],
      updates: {parentMoveTable},
    );
  }

  Future<void> clearParentMoves() => delete(parentMoveTable).go();

  /// Drops evidence whose old parent has nothing left to lose: not liked, not
  /// a rated album, and no like or rating still queued for it. With [only],
  /// that parent's alone, without reading the rest of the table.
  Future<void> pruneParentMoves({MovedParent? only}) async {
    await customUpdate(
      'DELETE FROM parent_moves WHERE '
      '${only == null ? '' : 'parent_type = ? AND old_id = ? AND '}'
      // One plain list per type: a lookup of both columns at once scans the
      // whole queue for every row.
      "NOT (parent_type = 'album' AND old_id IN "
      "(SELECT item_id FROM star_sync_queue WHERE item_type = 'album')) "
      "AND NOT (parent_type = 'artist' AND old_id IN "
      "(SELECT item_id FROM star_sync_queue WHERE item_type = 'artist')) "
      "AND NOT EXISTS (SELECT 1 FROM albums a WHERE parent_type = 'album' "
      'AND a.id = old_id '
      'AND (a.starred IS NOT NULL OR a.user_rating > 0)) '
      "AND NOT EXISTS (SELECT 1 FROM artists r WHERE parent_type = 'artist' "
      'AND r.id = old_id AND r.starred IS NOT NULL)',
      variables: [
        if (only != null) ...[
          Variable<String>(only.type),
          Variable<String>(only.oldId),
        ],
      ],
      updates: {parentMoveTable},
    );
  }

  /// The evidence grouped per old parent (or only for [only]), read against
  /// the `songs` rows as they are now. Parents whose rows are all settled are
  /// not read: nothing to ask.
  Future<List<MovedParent>> getMovedParents({MovedParent? only}) async {
    final rows = await customSelect(
      'SELECT m.parent_type, m.old_id, m.song_id, m.target_id, '
      "CASE m.parent_type WHEN 'album' THEN s.album_id "
      'ELSE s.artist_id END AS parent_id '
      'FROM parent_moves m LEFT JOIN songs s ON s.id = m.song_id '
      'WHERE (m.parent_type, m.old_id) IN (SELECT parent_type, old_id '
      'FROM parent_moves WHERE settled = 0)'
      '${only == null ? '' : ' AND m.parent_type = ? AND m.old_id = ?'}'
      // A fixed order: the same parent must read the same way twice.
      ' ORDER BY m.song_id',
      variables: [
        if (only != null) ...[
          Variable<String>(only.type),
          Variable<String>(only.oldId),
        ],
      ],
      readsFrom: {parentMoveTable, songsTable},
    ).get();
    final parents = <(String, String), MovedParent>{};
    for (final row in rows) {
      final type = row.read<String>('parent_type');
      final oldId = row.read<String>('old_id');
      final parent = parents[(type, oldId)] ??= MovedParent(
        type: type,
        oldId: oldId,
      );
      final songId = row.read<String>('song_id');
      parent.songs.add(songId);
      final target = row.read<String>('target_id');
      // No destination: the song counts as not moved.
      if (target.isEmpty) continue;
      parent.recorded.add(target);
      final now = row.readNullable<String>('parent_id');
      if (now != null && now != oldId) {
        (parent.current[now] ??= <String>{}).add(songId);
      }
    }
    return parents.values.toList();
  }

  /// Provisional candidates for identity reconciliation.
  ///
  /// Includes rows retained after disappearing from the server
  /// (`serverDeletedAt` set, typically because a permanent download or local
  /// references survived) so a later server scan that re-issues their content
  /// under a new ID can still relink them.
  Future<List<SongsTableData>> getProvisionalSongs({required int? serverId}) {
    final query = select(songsTable)
      ..where(
        (table) =>
            table.serverId.equalsNullable(serverId) &
            ((table.isProvisional.equals(true) &
                    table.serverDeletedAt.isNull()) |
                table.serverDeletedAt.isNotNull()),
      );
    return query.get();
  }

  /// Whether both songs own a finished permanent download.
  Future<bool> bothDownloaded(String first, String second) async {
    for (final id in [first, second]) {
      final row = await _cacheRow(id);
      if (row?.cacheType != CacheType.permanent ||
          row?.downloadStatus != DownloadStatus.complete) {
        return false;
      }
    }
    return true;
  }

  /// External provisional rows among [ids] (remote catalog copies).
  Future<List<SongsTableData>> getExternalProvisionalSongs(
    Iterable<String> ids,
  ) async {
    final rows = await customSelect(
      'SELECT * FROM songs WHERE id IN (SELECT value FROM json_each(?)) '
      'AND is_external = 1 AND is_provisional = 1',
      variables: [Variable<String>(jsonEncode(ids.toSet().toList()))],
      readsFrom: {songsTable},
    ).get();
    return [for (final row in rows) songsTable.map(row.data)];
  }

  /// The library id for each of [oldIds] that has a recorded song alias.
  ///
  /// The end of a chain of renames: the player takes each answer as the newest
  /// rename, so a half-way id would undo the later one. The same answers as
  /// [resolveCanonicalId], in two queries however many ids.
  Future<Map<String, String>> getAliasesFor(Iterable<String> oldIds) async {
    final ids = oldIds.toSet();
    // UNION drops an edge already seen, so a stored cycle ends the recursion.
    final rows = await customSelect(
      'WITH RECURSIVE chain(old_id, new_id) AS ('
      'SELECT old_id, new_id FROM entity_identity_aliases '
      "WHERE entity_type = 'song' "
      'AND old_id IN (SELECT value FROM json_each(?)) '
      'UNION '
      'SELECT a.old_id, a.new_id FROM chain c '
      'CROSS JOIN entity_identity_aliases a '
      "ON a.entity_type = 'song' AND a.old_id = c.new_id"
      ') SELECT old_id, new_id FROM chain',
      variables: [Variable<String>(jsonEncode(ids.toList()))],
      readsFrom: {entityIdentityAliasTable},
    ).get();
    final next = {
      for (final row in rows)
        row.read<String>('old_id'): row.read<String>('new_id'),
    };
    final liveIn = <String, String?>{
      for (final (cycle, live) in await _cycles(next))
        for (final id in cycle) id: live,
    };
    final aliases = <String, String>{};
    for (final oldId in ids) {
      var songId = oldId;
      final visited = <String>{};
      while (visited.add(songId)) {
        songId = next[songId] ?? songId;
      }
      songId = liveIn[songId] ?? songId;
      if (songId != oldId) aliases[oldId] = songId;
    }
    return aliases;
  }

  /// Present library rows whose indexed match title (`normalizeMetadata`
  /// form: case, accent and punctuation folded) equals one of [titles]'s, the
  /// candidates for relinking remote copies of the same track. One indexed
  /// lookup on `song_search_text.match_title`; the reconciler's own key still
  /// decides.
  // ponytail: rows the search index has not covered yet are not candidates
  // (a miss until the index refresh or the next full promotion), and
  // match_title drops round-bracket qualifiers but keeps square ones, so
  // "Song (Live)" never meets "Song [Live]". A missing candidate is a miss
  // for the exact tiers but could hide a rival from the title-and-artist
  // tier, which therefore runs only while
  // `LibraryDao.isSongSearchIndexCurrent` holds. Upgrade:
  // LibraryDao.getTrackMatchCandidates (full scans).
  Future<List<SongsTableData>> getLibrarySongsByMatchTitle(
    Iterable<String> titles,
  ) async {
    final keys = {for (final title in titles) normalizeMetadata(title)}
      ..remove('');
    if (keys.isEmpty) return const <SongsTableData>[];
    final rows = await customSelect(
      'SELECT * FROM songs WHERE id IN (SELECT song_id FROM song_search_text '
      'WHERE match_title IN (SELECT value FROM json_each(?))) '
      'AND is_external = 0 AND is_provisional = 0 '
      'AND server_deleted_at IS NULL',
      variables: [Variable<String>(jsonEncode(keys.toList()))],
      readsFrom: {songsTable, attachedDatabase.songSearchTextTable},
    ).get();
    return [for (final row in rows) songsTable.map(row.data)];
  }

  /// Whether the match index behind [getLibrarySongsByMatchTitle] covers
  /// every song, so its candidate list is complete.
  Future<bool> isLibraryMatchIndexCurrent() =>
      attachedDatabase.libraryDao.isSongSearchIndexCurrent();

  /// Every song alias, without cycles: an older version kept A to B when B
  /// was later renamed back to A (see [_cycles]).
  Future<List<SongIdentityAlias>> getAliases() async {
    final aliases = await _songAliases().get();
    final dropped = <String>{};
    for (final (cycle, live) in await _cycles({
      for (final alias in aliases) alias.oldSongId: alias.canonicalSongId,
    })) {
      dropped.addAll(live == null ? cycle : [live]);
    }
    return [
      for (final alias in aliases)
        if (!dropped.contains(alias.oldSongId)) alias,
    ];
  }

  /// The cycles of [next] (old id to new id), each with the one id of it that
  /// the library still has: the others lead to it. Null when none or several
  /// do, and then the cycle renames nothing. One query for all of them.
  Future<List<(List<String>, String?)>> _cycles(
    Map<String, String> next,
  ) async {
    final cycles = <List<String>>[];
    final seen = <String>{};
    for (final start in next.keys) {
      final path = <String>[];
      String? current = start;
      while (current != null && seen.add(current)) {
        path.add(current);
        current = next[current];
      }
      final from = current == null ? -1 : path.indexOf(current);
      if (from >= 0) cycles.add(path.sublist(from));
    }
    if (cycles.isEmpty) return const [];
    final live = await _liveSongIds(cycles.expand((cycle) => cycle));
    return [
      for (final cycle in cycles)
        (cycle, cycle.where(live.contains).singleOrNull),
    ];
  }

  Future<Set<String>> _liveSongIds(Iterable<String> ids) async {
    final rows = await customSelect(
      'SELECT id FROM songs WHERE id IN (SELECT value FROM json_each(?)) '
      'AND server_deleted_at IS NULL',
      variables: [Variable<String>(jsonEncode(ids.toList()))],
      readsFrom: {songsTable},
    ).get();
    return {for (final row in rows) row.read<String>('id')};
  }

  Selectable<SongIdentityAlias> _songAliases({
    DateTime? matchedSince,
    String? oldId,
  }) =>
      customSelect(
        "SELECT a.* FROM entity_identity_aliases a WHERE a.entity_type = 'song' "
        'AND a.id = (SELECT MAX(latest.id) FROM entity_identity_aliases latest '
        'WHERE latest.entity_type = a.entity_type AND latest.old_id = a.old_id) '
        '${matchedSince == null ? '' : 'AND a.matched_at >= ? '}'
        '${oldId == null ? '' : 'AND a.old_id = ? '}',
        variables: [
          if (matchedSince != null) Variable<DateTime>(matchedSince),
          if (oldId != null) Variable<String>(oldId),
        ],
        readsFrom: {entityIdentityAliasTable},
      ).map(
        (row) => SongIdentityAlias(
          oldSongId: row.read<String>('old_id'),
          canonicalSongId: row.read<String>('new_id'),
          matchReason: row.read<String>('match_reason'),
          matchedAt: row.read<DateTime>('matched_at'),
        ),
      );

  /// Provisional album rows awaiting identity reconciliation.
  ///
  /// Includes rows retained after disappearing from the server snapshot so a
  /// later promotion that re-issues the album under a new ID can relink it.
  Future<List<AlbumsTableData>> getProvisionalAlbums({required int? serverId}) {
    return (select(albumsTable)..where(
          (table) =>
              table.serverId.equalsNullable(serverId) &
              table.isProvisional.equals(true),
        ))
        .get();
  }

  /// Provisional artist rows awaiting identity reconciliation.
  Future<List<ArtistsTableData>> getProvisionalArtists({
    required int? serverId,
  }) {
    return (select(artistsTable)..where(
          (table) =>
              table.serverId.equalsNullable(serverId) &
              table.isProvisional.equals(true),
        ))
        .get();
  }

  Future<List<SongIdentityAlias>> getAliasesMatchedSince(
    DateTime matchedSince,
  ) => _songAliases(matchedSince: matchedSince).get();

  Future<String> resolveCanonicalId(String songId) async {
    var current = songId;
    final visited = <String>[];
    while (!visited.contains(current)) {
      visited.add(current);
      final row = await _songAliases(oldId: current).getSingleOrNull();
      if (row == null || row.canonicalSongId == current) return current;
      current = row.canonicalSongId;
    }
    final cycle = visited.sublist(visited.indexOf(current));
    final live = await _liveSongIds(cycle);
    return live.length == 1 ? live.single : current;
  }

  Future<void> markCanonical(String songId) async {
    await (update(songsTable)..where((table) => table.id.equals(songId))).write(
      const SongsTableCompanion(isProvisional: Value(false)),
    );
  }

  /// Moves [oldSongId]'s references, user state and cache onto
  /// [canonicalSongId] and records the alias.
  ///
  /// The losing cache file is deleted once the remap commits, through
  /// `LibraryDao.cleanupRemovedCacheFiles`, which keeps what another row
  /// names. A losing permanent file is never deleted outside app storage
  /// ([mayForgetMissingDownload]) or on iOS. When the remap
  /// runs inside a caller's transaction (catalog promotion), pass
  /// [deferredFileDeletions]: the paths are added to it instead, for the
  /// caller to delete after its own commit, so a rollback never leaves the
  /// restored rows pointing at deleted files.
  Future<SongIdentityRemapResult> remapSongIdentity({
    required String oldSongId,
    required String canonicalSongId,
    required String matchReason,
    DateTime? matchedAt,
    String? playingSongId,
    List<String>? deferredFileDeletions,
  }) async {
    final oldId = oldSongId.trim();
    final canonicalId = canonicalSongId.trim();
    _validateIds(_IdentityKind.song, oldId, canonicalId);

    final timestamp = matchedAt ?? DateTime.now();
    final alias = SongIdentityAlias(
      oldSongId: oldId,
      canonicalSongId: canonicalId,
      matchReason: matchReason,
      matchedAt: timestamp,
    );

    // Read and chosen inside the transaction so a concurrent cache write
    // cannot slip between the choice and the remap.
    CachedTracksTableData? oldCache;
    CachedTracksTableData? canonicalCache;
    var cacheChoice = const _CacheChoice(winner: null, losingFilePaths: []);
    // The player moves its current item later, so it may still name an id
    // renamed before (or be ahead, after a sync that rolled back). Resolved
    // before this rename is stored.
    final playsEither =
        playingSongId != null &&
        <String>[
          playingSongId,
          await resolveCanonicalId(playingSongId),
        ].any((id) => id == oldId || id == canonicalId);
    final restoredLike = await _remapIdentity(
      _IdentityKind.song,
      oldId,
      canonicalId,
      matchReason,
      timestamp,
      beforeReferences: () async {
        oldCache = await _cacheRow(oldId);
        canonicalCache = await _cacheRow(canonicalId);
        cacheChoice = await _chooseCacheWinner(
          oldCache: oldCache,
          canonicalCache: canonicalCache,
        );
        await _remapCache(
          oldSongId: oldId,
          canonicalSongId: canonicalId,
          oldCache: oldCache,
          canonicalCache: canonicalCache,
          winner: cacheChoice.winner,
        );
        // A canonical download job keeps its progress intact, except a failed
        // one while the old id's job still waits or runs: its worker follows
        // the row to the new id. A failed quality change stays.
        await customUpdate(
          "DELETE FROM download_queue WHERE song_id = ? AND status = 'failed' "
          'AND priority < ? '
          'AND EXISTS (SELECT 1 FROM download_queue WHERE song_id = ? '
          "AND status IN ('queued', 'paused', 'downloading'))",
          variables: [
            Variable<String>(canonicalId),
            const Variable<int>(replacesDownloadPriority),
            Variable<String>(oldId),
          ],
          updates: {downloadQueueTable},
        );
        await customUpdate(
          'DELETE FROM download_queue WHERE song_id = ? AND EXISTS ( '
          'SELECT 1 FROM download_queue WHERE song_id = ?)',
          variables: [Variable<String>(oldId), Variable<String>(canonicalId)],
          updates: {downloadQueueTable},
        );
      },
      afterAlias: () async {
        await delete(listenBrainzWeeklyCacheTable).go();
        await markCanonical(canonicalId);
      },
    );

    // Under either id every losing rolling copy stays for the sweep to remove.
    // A download stays only for the old id itself: nothing would ever remove
    // one left without its row.
    final retainedPaths = <String>{
      if (playingSongId == oldId) ?oldCache?.filePath,
      if (playsEither)
        for (final row in [oldCache, canonicalCache])
          if (row != null && row.cacheType == CacheType.rolling) row.filePath,
    };
    final losingPaths = <String>[
      for (final path in cacheChoice.losingFilePaths)
        if (!retainedPaths.contains(path)) path,
    ];
    if (deferredFileDeletions != null) {
      deferredFileDeletions.addAll(losingPaths);
    } else {
      await attachedDatabase.libraryDao.cleanupRemovedCacheFiles(losingPaths);
    }
    return SongIdentityRemapResult(alias: alias, restoredLike: restoredLike);
  }

  /// Moves an old album identity onto its canonical replacement.
  ///
  /// Songs still referencing the old album follow it so album detail stays
  /// coherent, album-level user state merges with local precedence, pending
  /// star actions transfer (absence evidence is dropped), and the alias is
  /// recorded in the typed identity table. Safe to call inside the promotion transaction;
  /// a missing old row (already resolved) is a no-op.
  Future<bool> remapAlbumIdentity({
    required String oldAlbumId,
    required String canonicalAlbumId,
    required String matchReason,
    DateTime? matchedAt,
  }) async {
    return await _remapIdentity(
      _IdentityKind.album,
      oldAlbumId,
      canonicalAlbumId,
      matchReason,
      matchedAt ?? DateTime.now(),
    );
  }

  /// Queues a library album for the existing targeted hydration when remote
  /// copies (external provisional songs) were moved onto it.
  Future<void> markAlbumPendingIfRemoteCopies(String albumId) {
    return customUpdate(
      '''
      UPDATE albums SET songs_hydrated = 0
      WHERE id = ? AND is_external = 0 AND is_provisional = 0
        AND EXISTS (
          SELECT 1 FROM songs s
          WHERE s.album_id = albums.id AND s.is_external = 1
            AND s.is_provisional = 1
        );
      ''',
      variables: [Variable<String>(albumId)],
      updates: <TableInfo<Table, Object?>>{albumsTable},
    );
  }

  /// Moves an old artist identity onto its canonical replacement.
  ///
  /// Songs and albums still referencing the old artist follow it, artist-level
  /// user state merges with local precedence, pending star actions transfer
  /// (absence evidence is dropped), and the alias is recorded in the typed
  /// identity table. Safe to call inside the promotion transaction.
  Future<bool> remapArtistIdentity({
    required String oldArtistId,
    required String canonicalArtistId,
    required String matchReason,
    DateTime? matchedAt,
  }) async {
    return await _remapIdentity(
      _IdentityKind.artist,
      oldArtistId,
      canonicalArtistId,
      matchReason,
      matchedAt ?? DateTime.now(),
    );
  }

  void _validateIds(_IdentityKind kind, String oldId, String canonicalId) {
    if (oldId.isEmpty || canonicalId.isEmpty || oldId == canonicalId) {
      throw ArgumentError(
        '${kind.label} identity remapping requires two distinct IDs.',
      );
    }
  }

  TableInfo<Table, Object?> _identityTable(_IdentityKind kind) =>
      switch (kind) {
        _IdentityKind.song => songsTable,
        _IdentityKind.album => albumsTable,
        _IdentityKind.artist => artistsTable,
      };

  List<(TableInfo<Table, Object?>, String)> _plainReferences(
    _IdentityKind kind,
  ) => switch (kind) {
    _IdentityKind.song => [
      (downloadQueueTable, 'song_id'),
      (playQueueItemsTable, 'song_id'),
      (playlistSongsTable, 'song_id'),
    ],
    _IdentityKind.album => [(songsTable, 'album_id')],
    _IdentityKind.artist => [
      (songsTable, 'artist_id'),
      (albumsTable, 'artist_id'),
    ],
  };

  /// Which side's local star and rating writes survive a remap. The canonical
  /// id's write wins while it is still queued, unless the old id queued a later
  /// one (on a same-second tie the higher row id is later), or when its journal
  /// row is newer than anything the old id has. Journal rows are restamped at
  /// delivery, so a delivered write counts as of its delivery.
  Future<_AnnotationWrites> _annotationWrites(
    _IdentityKind kind,
    String oldId,
    String canonicalId, {
    required DateTime? oldStarred,
    required int? canonicalRating,
  }) async {
    final ids = [oldId, canonicalId];
    final queued = await (select(
      starSyncQueueTable,
    )..where((t) => t.itemType.equals(kind.name) & t.itemId.isIn(ids))).get();
    final journal =
        await (attachedDatabase.select(
              attachedDatabase.librarySyncLocalMutationsTable,
            )..where(
              (t) => t.entityType.equals(kind.name) & t.entityId.isIn(ids),
            ))
            .get();
    DateTime? latest(Iterable<DateTime?> times) => times.nonNulls.fold(
      null,
      (max, time) => max == null || time.isAfter(max) ? time : max,
    );
    final keepNew = <String>{};
    final oldPending = <String, StarSyncQueueTableData>{};
    for (final operation in const ['star', 'rating']) {
      StarSyncQueueTableData? queuedFor(String id) => queued
          .where((row) => row.operation == operation && row.itemId == id)
          .fold(null, (max, row) {
            return max == null || _queuedLater(row, max) ? row : max;
          });
      final newRow = queuedFor(canonicalId);
      final oldRow = queuedFor(oldId);
      final newJournal = latest([
        for (final row in journal)
          if (row.operation == operation && row.entityId == canonicalId)
            row.createdAt,
      ]);
      final oldWrite = latest([
        if (operation == 'star') oldStarred,
        for (final row in journal)
          if (row.operation == operation && row.entityId == oldId)
            row.createdAt,
        oldRow?.queuedAt,
      ]);
      // A carried rating is no more a write than the value it was copied
      // from, so it does not replace one already on the canonical row.
      final keepValue =
          operation == 'rating' &&
          canonicalRating != null &&
          oldRow != null &&
          oldRow.id < 0;
      final keep =
          keepValue ||
          (newRow != null
              ? oldRow == null || !_queuedLater(oldRow, newRow)
              : newJournal != null &&
                    (oldWrite == null || newJournal.isAfter(oldWrite)));
      if (keep) {
        keepNew.add(operation);
      } else if (oldRow != null) {
        oldPending[operation] = oldRow;
      }
    }
    return _AnnotationWrites(
      keepNew: keepNew,
      oldPending: oldPending,
      oldRatingTime: latest([
        for (final row in journal)
          if (row.operation == 'rating' && row.entityId == oldId) row.createdAt,
      ]),
    );
  }

  bool _queuedLater(StarSyncQueueTableData a, StarSyncQueueTableData b) =>
      a.queuedAt.isAfter(b.queuedAt) ||
      (a.queuedAt == b.queuedAt && a.id > b.id);

  Future<bool> _remapIdentity(
    _IdentityKind kind,
    String oldIdentity,
    String canonicalIdentity,
    String matchReason,
    DateTime matchedAt, {
    Future<void> Function()? beforeReferences,
    Future<void> Function()? afterAlias,
  }) async {
    final oldId = oldIdentity.trim();
    final canonicalId = canonicalIdentity.trim();
    _validateIds(kind, oldId, canonicalId);
    final table = _identityTable(kind);
    return await transaction(() async {
      Future<QueryRow?> read(String id) => customSelect(
        'SELECT * FROM ${table.actualTableName} WHERE id = ?',
        variables: [Variable<String>(id)],
        readsFrom: {table},
      ).getSingleOrNull();
      final canonical = await read(canonicalId);
      if (canonical == null) {
        throw StateError('Canonical ${kind.name} $canonicalId does not exist.');
      }
      final old = await read(oldId);
      if (old == null && kind.requireOld) return false;
      // Two servers' rows are never one identity. Throws, not false: false
      // means "no like restored", and the caller would report the alias done.
      final owner = canonical.data['server_id'];
      final oldOwner = old?.data['server_id'];
      if (owner != null && oldOwner != null && owner != oldOwner) {
        throw StateError('${kind.name} $oldId belongs to another server.');
      }

      await beforeReferences?.call();
      for (final (reference, column) in _plainReferences(kind)) {
        await customUpdate(
          'UPDATE ${reference.actualTableName} SET $column = ? WHERE $column = ?',
          variables: [Variable<String>(canonicalId), Variable<String>(oldId)],
          updates: {reference},
          updateKind: UpdateKind.update,
        );
      }
      if (kind == _IdentityKind.song) {
        // One ListenBrainz feedback waits per song: the later choice stays
        // (see [_queuedLater]), so the loop below can move it.
        await customUpdate(
          'DELETE FROM listenbrainz_feedback_queue AS n WHERE n.song_id = ? '
          'AND EXISTS (SELECT 1 FROM listenbrainz_feedback_queue o '
          'WHERE o.song_id = ? AND (o.queued_at > n.queued_at '
          'OR (o.queued_at = n.queued_at AND o.id > n.id)))',
          variables: [Variable<String>(canonicalId), Variable<String>(oldId)],
          updates: {listenBrainzFeedbackQueueTable},
        );
        // History, matches and lyrics have no surrogate IDs to regenerate;
        // their keys ignore the same collisions as the former insert/select.
        // Outbox rows retain the existing update/ignore semantics.
        for (final reference in <TableInfo<Table, Object?>>[
          playHistoryTable,
          matchFlowSongsTable,
          externalLyricsCacheTable,
          scrobbleQueueTable,
          listenBrainzFeedbackQueueTable,
        ]) {
          await customUpdate(
            'UPDATE OR IGNORE ${reference.actualTableName} SET song_id = ? WHERE song_id = ?',
            variables: [Variable<String>(canonicalId), Variable<String>(oldId)],
            updates: {reference},
            updateKind: UpdateKind.update,
          );
          await customUpdate(
            'DELETE FROM ${reference.actualTableName} WHERE song_id = ?',
            variables: [Variable<String>(oldId)],
            updates: {reference},
          );
        }
      }
      // A remote copy's annotations are never delivered for it (the server
      // would resolve its id to the library song), so its queue rows are
      // dropped, not moved. Its like survives only when it was never sent and
      // the library song has no pending unlike (see the carry below).
      final remoteCopy =
          kind == _IdentityKind.song && !isServerAddressableSongId(oldId);
      // A stored 0 is "unrated" (Navidrome albums), the same as null.
      int? storedRating(QueryRow? row) {
        final value = kind.hasRating
            ? row?.readNullable<int>('user_rating')
            : null;
        return value == 0 ? null : value;
      }

      final canonicalRating = storedRating(canonical);
      // Read before the rows move, while the two sides can still be told apart.
      final writes = remoteCopy
          ? const _AnnotationWrites()
          : await _annotationWrites(
              kind,
              oldId,
              canonicalId,
              oldStarred: old?.readNullable<DateTime>('starred'),
              canonicalRating: canonicalRating,
            );
      final starSync = attachedDatabase.starSyncDao;
      DateTime? remoteLikedAt;
      if (remoteCopy) {
        final pending = await starSync.getPendingActions(operation: 'star');
        StarSyncQueueTableData? find(String id, String action) => pending
            .where(
              (row) =>
                  row.itemType == 'song' &&
                  row.itemId == id &&
                  row.action == action,
            )
            .firstOrNull;
        if (find(canonicalId, 'unstar') == null) {
          remoteLikedAt = find(oldId, 'star')?.queuedAt;
        }
      } else {
        // Re-inserted, not renamed: a send still in flight for the old id
        // acknowledges the old row id and must not delete the moved action.
        // The winner replaces the canonical row, so one stays per field.
        for (final row in writes.oldPending.values) {
          await starSync.queueAction(
            itemId: canonicalId,
            itemType: kind.name,
            operation: row.operation,
            action: row.action,
            queuedAt: row.queuedAt,
            carried: row.id < 0,
          );
        }
      }
      await (delete(starSyncQueueTable)..where(
            (t) => t.itemType.equals(kind.name) & t.itemId.equals(oldId),
          ))
          .go();
      // Dropped, not moved: the old id is absent because it was replaced, and
      // the new one has to be missed twice itself before its like is cleared.
      await customUpdate(
        'DELETE FROM starred_absence_candidates WHERE entity_type = ? AND entity_id = ?',
        variables: [Variable<String>(kind.name), Variable<String>(oldId)],
        updates: {attachedDatabase.starredAbsenceCandidatesTable},
      );
      await customUpdate(
        'UPDATE library_sync_local_mutations SET entity_id = ? WHERE entity_type = ? AND entity_id = ?',
        variables: [
          Variable<String>(canonicalId),
          Variable<String>(kind.name),
          Variable<String>(oldId),
        ],
        updates: {attachedDatabase.librarySyncLocalMutationsTable},
        updateKind: UpdateKind.update,
      );

      // A newer local write on the canonical id wins, then a pending one on the
      // old id (removals included). Otherwise an explicit canonical annotation
      // wins over the old local value.
      final pendingStar = writes.oldPending['star'];
      final unlike = pendingStar?.action == 'unstar';
      final starred =
          !unlike &&
              !writes.keepNew.contains('star') &&
              canonical.readNullable<DateTime>('starred') == null &&
              (!remoteCopy || remoteLikedAt != null)
          ? old?.readNullable<DateTime>('starred') ?? pendingStar?.queuedAt
          : null;
      // '0' is a pending removal; the column stores it as NULL.
      final pendingRating = int.tryParse(
        writes.oldPending['rating']?.action ?? '',
      );
      final carriedRating =
          pendingRating == null &&
              !writes.keepNew.contains('rating') &&
              canonicalRating == null
          ? storedRating(old)
          : null;
      final rating = pendingRating == null
          ? carriedRating
          : (pendingRating == 0 ? null : pendingRating);
      final setStarred = starred != null || unlike;
      final setRating = rating != null || pendingRating != null;
      if (setStarred || setRating) {
        await customUpdate(
          'UPDATE ${table.actualTableName} SET '
          '${[if (setStarred) 'starred = ?', if (setRating) 'user_rating = ?'].join(', ')} WHERE id = ?',
          variables: [
            if (setStarred) Variable<DateTime>(starred),
            if (setRating) Variable<int>(rating),
            Variable<String>(canonicalId),
          ],
          updates: {table},
          updateKind: UpdateKind.update,
        );
      }
      // Queued so a later server value cannot overwrite it, at the old side's
      // own time: the epoch marks a rating no user write is known for.
      if (carriedRating != null && !remoteCopy) {
        await starSync.queueAction(
          itemId: canonicalId,
          itemType: kind.name,
          operation: 'rating',
          action: '$carriedRating',
          queuedAt:
              writes.oldRatingTime ?? DateTime.fromMillisecondsSinceEpoch(0),
          carried: true,
        );
      }
      // An unsent remote like is a user write: it is queued for the library
      // song even when the copy's own flag was already cleared.
      final likedAt = starred ?? remoteLikedAt;
      if (likedAt != null &&
          (remoteCopy
              ? canonical.readNullable<DateTime>('starred') == null
              : pendingStar == null)) {
        await starSync.queueAction(
          itemId: canonicalId,
          itemType: kind.name,
          operation: 'star',
          action: 'star',
          queuedAt: likedAt,
          carried: !remoteCopy,
        );
      }
      await into(entityIdentityAliasTable).insert(
        EntityIdentityAliasTableCompanion.insert(
          entityType: kind.name,
          oldId: oldId,
          newId: canonicalId,
          matchReason: matchReason,
          matchedAt: matchedAt,
          serverId: const Value(null),
        ),
        onConflict: DoUpdate(
          (_) => EntityIdentityAliasTableCompanion(
            serverId: const Value(null),
            newId: Value(canonicalId),
            matchReason: Value(matchReason),
            matchedAt: Value(matchedAt),
          ),
          target: [
            entityIdentityAliasTable.entityType,
            entityIdentityAliasTable.oldId,
          ],
        ),
      );
      // The song renamed to is current again: its own older rename is void.
      // Older ids that meant it (A to B, B to C, and now B is renamed to) are
      // pointed at C first, or they would lead to the song that took B.
      if (kind == _IdentityKind.song) {
        final own = await _songAliases(oldId: canonicalId).getSingleOrNull();
        if (own != null) {
          // A plain rename back (A to B, B to A) needs no update: rows that
          // meant A already name it.
          if (own.canonicalSongId != oldId) {
            // ponytail: no index on new_id, so a scan of the aliases for each
            // reused id. Index it if that is ever many in one sync.
            await (update(entityIdentityAliasTable)..where(
                  (row) =>
                      row.entityType.equals(kind.name) &
                      row.newId.equals(canonicalId) &
                      row.oldId.isNotIn([oldId, own.canonicalSongId]),
                ))
                .write(
                  EntityIdentityAliasTableCompanion(
                    newId: Value(own.canonicalSongId),
                  ),
                );
          }
          await (delete(entityIdentityAliasTable)..where(
                (row) =>
                    row.entityType.equals(kind.name) &
                    row.oldId.equals(canonicalId),
              ))
              .go();
        }
      }
      await afterAlias?.call();
      await forgetParentMoves(kind.name, [oldId]);
      // The item resolved: its pending review row has nothing left to decide.
      await customUpdate(
        "DELETE FROM library_recovery_review WHERE entity_type = ? "
        "AND old_id = ? AND disposition = 'pending'",
        variables: [Variable<String>(kind.name), Variable<String>(oldId)],
        updates: {attachedDatabase.libraryRecoveryReviewTable},
      );
      await customUpdate(
        'DELETE FROM ${table.actualTableName} WHERE id = ?',
        variables: [Variable<String>(oldId)],
        updates: {table},
      );
      return starred != null;
    });
  }

  Future<ProvisionalGarbageCollectionResult>
  garbageCollectUnreferencedProvisionalMetadata() async {
    return await transaction(() async {
      final songs = await customUpdate(
        '''
        DELETE FROM songs
        WHERE is_provisional = 1
          AND starred IS NULL
          -- A song waiting in Unavailable Items stays while the user may still
          -- decide: kept for later, or rated. After a library reset, a rated
          -- song of a held album or artist, or a hidden one, has no review of
          -- its own until the next full check. The lists are not correlated: a
          -- correlated look-up costs songs x reviews.
          AND id NOT IN (
            SELECT old_id FROM library_recovery_review
            WHERE entity_type = 'song' AND disposition = 'keptForLater'
          )
          AND NOT (
            COALESCE(user_rating, 0) > 0 AND is_external = 0 AND (
              id IN (
                SELECT old_id FROM library_recovery_review
                WHERE entity_type = 'song' AND disposition = 'pending'
              )
              OR (server_deleted_at IS NOT NULL AND id NOT IN (
                SELECT old_id FROM library_recovery_review
                WHERE entity_type = 'song'
              ))
              OR COALESCE(catalog_availability, '') = 'pendingRebuild'
              -- COALESCE: a NULL parent would make NOT (...) NULL.
              OR COALESCE(album_id, '') IN (
                SELECT old_id FROM library_recovery_review
                WHERE entity_type = 'album'
                  AND disposition IN ('pending', 'keptForLater')
              )
              OR COALESCE(artist_id, '') IN (
                SELECT old_id FROM library_recovery_review
                WHERE entity_type = 'artist'
                  AND disposition IN ('pending', 'keptForLater')
              )
            )
          )
          AND NOT EXISTS (
            SELECT 1 FROM cached_tracks c WHERE c.song_id = songs.id
          )
          -- Not NOT EXISTS: song_id has no index, slow for a long queue.
          AND id NOT IN (
            SELECT song_id FROM download_queue WHERE song_id IS NOT NULL
          )
          AND NOT EXISTS (
            SELECT 1 FROM play_queue_items q WHERE q.song_id = songs.id
          )
          AND NOT EXISTS (
            SELECT 1 FROM playlist_songs p WHERE p.song_id = songs.id
          )
          AND NOT EXISTS (
            SELECT 1 FROM play_history h WHERE h.song_id = songs.id
          )
          AND NOT EXISTS (
            SELECT 1 FROM match_flow_songs m WHERE m.song_id = songs.id
          )
          AND NOT EXISTS (
            SELECT 1 FROM scrobble_queue s WHERE s.song_id = songs.id
          )
          AND NOT EXISTS (
            SELECT 1
            FROM listenbrainz_feedback_queue f
            WHERE f.song_id = songs.id
          )
          AND NOT EXISTS (
            SELECT 1
            FROM star_sync_queue st
            WHERE st.item_type = 'song' AND st.item_id = songs.id
          );
        ''',
        updates: <TableInfo<Table, Object?>>{songsTable},
      );
      // A permanent download keeps its lyrics while the library is being
      // rebuilt: clearLibraryData removes the songs row until the catalog
      // re-inserts it, and cached_tracks still references the download.
      await customUpdate(
        '''
        DELETE FROM external_lyrics_cache
        WHERE NOT EXISTS (
          SELECT 1
          FROM songs s
          WHERE s.id = external_lyrics_cache.song_id
        )
        AND NOT EXISTS (
          SELECT 1
          FROM cached_tracks c
          WHERE c.song_id = external_lyrics_cache.song_id
            AND c.cache_type = 'permanent'
        );
        ''',
        updates: <TableInfo<Table, Object?>>{externalLyricsCacheTable},
      );
      final albums = await customUpdate(
        '''
        DELETE FROM albums
        WHERE is_provisional = 1
          AND starred IS NULL
          AND NOT EXISTS (
            SELECT 1 FROM songs s WHERE s.album_id = albums.id
          )
          -- A rated album waiting in Unavailable Items keeps its rating.
          AND NOT EXISTS (
            SELECT 1 FROM library_recovery_review r
            WHERE r.entity_type = 'album' AND r.old_id = albums.id
              AND r.disposition IN ('pending', 'keptForLater')
              AND albums.user_rating > 0 AND albums.is_external = 0
          )
          -- Nor does one a library reset kept lose it before the rebuild.
          AND NOT (COALESCE(catalog_availability, '') = 'pendingRebuild'
            AND COALESCE(user_rating, 0) > 0)
          -- A queued action waits here to follow the album to a new id.
          AND NOT (
            albums.is_external = 0 AND albums.id IN (
              SELECT item_id FROM star_sync_queue WHERE item_type = 'album'
            )
          );
        ''',
        updates: <TableInfo<Table, Object?>>{albumsTable},
      );
      final artists = await customUpdate(
        '''
        DELETE FROM artists
        WHERE is_provisional = 1
          AND starred IS NULL
          AND NOT EXISTS (
            SELECT 1 FROM albums a WHERE a.artist_id = artists.id
          )
          AND NOT EXISTS (
            SELECT 1 FROM songs s WHERE s.artist_id = artists.id
          );
        ''',
        updates: <TableInfo<Table, Object?>>{artistsTable},
      );
      return ProvisionalGarbageCollectionResult(
        songs: songs,
        albums: albums,
        artists: artists,
      );
    });
  }

  Future<CachedTracksTableData?> _cacheRow(String songId) {
    return (select(cachedTracksTable)
          ..where((table) => table.songId.equals(songId))
          ..limit(1))
        .getSingleOrNull();
  }

  Future<_CacheChoice> _chooseCacheWinner({
    required CachedTracksTableData? oldCache,
    required CachedTracksTableData? canonicalCache,
  }) async {
    // A finished permanent download always beats a rolling copy, readable or
    // not: an unmounted volume must not cost the user the download (the
    // download integrity path handles a file that is really gone), while a
    // rolling copy can be streamed again. Validity only breaks ties.
    bool permanent(CachedTracksTableData? row) =>
        row != null &&
        row.cacheType == CacheType.permanent &&
        row.downloadStatus == DownloadStatus.complete;
    final CachedTracksTableData? winner;
    if (permanent(oldCache) != permanent(canonicalCache)) {
      winner = permanent(oldCache) ? oldCache : canonicalCache;
    } else if (await _isValidCache(canonicalCache)) {
      winner = canonicalCache;
    } else if (await _isValidCache(oldCache)) {
      winner = oldCache;
    } else {
      winner = canonicalCache ?? oldCache;
    }

    final losingPaths = <String>{
      for (final row in [oldCache, canonicalCache])
        if (row != null &&
            row != winner &&
            // A download in a folder of the user's may be their own file
            // (adopted music has the same kind of row): only its row goes.
            // Files shows the iOS app folder, so there nobody can tell.
            (row.cacheType != CacheType.permanent ||
                (!isIOS && await mayForgetMissingDownload(row.filePath))) &&
            // A missing file leaves its name free for the next download.
            // Keep metadata access asynchronous so storage latency cannot
            // stall UI.
            // ignore: avoid_slow_async_io
            await File(row.filePath).exists())
          row.filePath,
    };
    return _CacheChoice(
      winner: winner,
      losingFilePaths: losingPaths.toList(growable: false),
    );
  }

  Future<bool> _isValidCache(CachedTracksTableData? row) async {
    if (row == null ||
        row.downloadStatus != DownloadStatus.complete ||
        row.fileSize <= 0) {
      return false;
    }
    // SAF document URIs must be validated through the platform bridge;
    // File.exists() cannot see them.
    return await storedAudioExists(
      locator: row.filePath,
      storageKind: row.storageKind,
    );
  }

  Future<void> _remapCache({
    required String oldSongId,
    required String canonicalSongId,
    required CachedTracksTableData? oldCache,
    required CachedTracksTableData? canonicalCache,
    required CachedTracksTableData? winner,
  }) async {
    if (oldCache == null && canonicalCache == null) {
      return;
    }
    await (delete(cachedTracksTable)..where(
          (table) => table.songId.isIn(<String>[oldSongId, canonicalSongId]),
        ))
        .go();
    if (winner == null) {
      return;
    }
    await into(cachedTracksTable).insert(
      winner.toCompanion(false).copyWith(songId: Value(canonicalSongId)),
    );
  }
}

class _AnnotationWrites {
  const new({
    this.keepNew = const {},
    this.oldPending = const {},
    this.oldRatingTime,
  });

  /// Operations (`star`, `rating`) where the canonical id's write wins.
  final Set<String> keepNew;

  /// Queued actions of the old id that still have to apply, by operation.
  final Map<String, StarSyncQueueTableData> oldPending;

  /// When the old id's rating was last written by the user, if known.
  final DateTime? oldRatingTime;
}

class _CacheChoice {
  const new({required this.winner, required this.losingFilePaths});

  final CachedTracksTableData? winner;
  final List<String> losingFilePaths;
}

enum _IdentityKind {
  song('Song', hasRating: true, requireOld: false),
  album('Album', hasRating: true, requireOld: true),
  artist('Artist', hasRating: false, requireOld: true);

  new(this.label, {required this.hasRating, required this.requireOld});
  final String label;
  final bool hasRating;
  final bool requireOld;
}
