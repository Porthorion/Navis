import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart' show BooleanExpressionOperators, Variable;
import 'package:navis/src/database/daos/song_identity_dao.dart';
import 'package:navis/src/database/database_utils.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/library_recovery_review_table.dart';
import 'package:navis/src/features/library/data/song_identity_reconciler.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/search_text.dart';

/// Outcome of album/artist identity reconciliation during promotion.
class EntityIdentityReconciliationSummary {
  new({
    this.albumAliases = 0,
    this.artistAliases = 0,
    this.albumRestoredLikes = 0,
    this.artistRestoredLikes = 0,
    this.reviewCount = 0,
  });

  int albumAliases;
  int artistAliases;
  int albumRestoredLikes;
  int artistRestoredLikes;
  int reviewCount;

  int get aliases => albumAliases + artistAliases;
}

/// Derives album and artist identities after a promoted catalog snapshot.
///
/// Mapping relies on the evidence classes the plan allows (D4): a unique
/// stable MusicBrainz identifier on both sides, or an unambiguous
/// relationship mapping with compatible metadata derived from how the
/// entity's songs relinked (names compare case/accent-folded). Two album-only
/// additions (#709): a name-mismatched membership target is applied when the
/// relinked songs cover the whole old album (`membershipFullCoverage`), and an
/// old album kept only by user data matches a new-this-generation candidate
/// by folded name, artist and year/song count (`foldedName`), or else by having
/// exactly the recordings its songs had (`recordings`, #1500), provided the
/// match is unique in both directions. Everything else is never silently remapped;
/// unresolved rows keep their user state as provisional rows and are routed
/// to recovery review with typed reasons.
///
/// Runs inside the promotion transaction so a crash cannot leave aliases and
/// row moves half-applied.
class EntityIdentityReconciler {
  const new(this._database, {this.owner});

  final NavisDatabase _database;

  /// Username owning the playlists that count as user-chosen references.
  final String? owner;

  /// The recording id of every song under [albumIds] (null where a song has
  /// none), by album. Read before promotion moves or removes those songs.
  Future<Map<String, List<String?>>> recordingsOf(
    Iterable<String> albumIds,
  ) async {
    final recordings = <String, List<String?>>{};
    final songs = _database.songsTable;
    for (final chunk in chunked(albumIds.toList(), 500)) {
      final query = _database.selectOnly(songs)
        ..addColumns([songs.albumId, songs.recordingMbid])
        ..where(songs.albumId.isIn(chunk));
      for (final row in await query.get()) {
        (recordings[row.read<String>(songs.albumId)!] ??= <String?>[]).add(
          normalizeMusicBrainzId(row.read(songs.recordingMbid)),
        );
      }
    }
    return recordings;
  }

  /// The albums among [albumIds] holding any of [recordings], with which ones.
  /// Read before promotion moves or removes their songs.
  Future<Map<String, Set<String>>> holdersOf(
    Iterable<String> albumIds,
    Map<String, List<String?>> recordings,
  ) async {
    final wanted = recordings.values.expand((ids) => ids).nonNulls.toSet();
    final held = <String, Set<String>>{};
    if (wanted.isEmpty) return held;
    final rows = await _database
        .customSelect(
          'SELECT album_id, lower(trim(recording_mbid)) AS id FROM songs '
          'WHERE album_id IN (SELECT value FROM json_each(?)) '
          'AND server_deleted_at IS NULL '
          'AND lower(trim(recording_mbid)) IN '
          '(SELECT value FROM json_each(?))',
          variables: [
            Variable<String>(jsonEncode(albumIds.toList())),
            Variable<String>(jsonEncode(wanted.toList())),
          ],
          readsFrom: {_database.songsTable},
        )
        .get();
    for (final row in rows) {
      (held[row.read<String>('album_id')] ??= <String>{}).add(
        row.read<String>('id'),
      );
    }
    return held;
  }

  Future<EntityIdentityReconciliationSummary> reconcile({
    required int serverId,
    required int generation,
    required List<SongIdentityAlias> songAliases,
    required List<SongsTableData> provisionalSongs,

    /// Candidate album ids that were not live albums before this promotion.
    /// Only these may match by `foldedName`: a candidate that coexisted with
    /// the old row cannot be its re-id.
    Set<String> newAlbumIds = const <String>{},

    /// [recordingsOf] the liked or rated albums that left the catalog.
    Map<String, List<String?>> oldRecordings = const <String, List<String?>>{},

    /// [holdersOf] every album that left: one with all the recordings of a
    /// liked or rated one claims its target too.
    Map<String, Set<String>> leavingRecordings = const <String, Set<String>>{},
  }) async {
    final summary = EntityIdentityReconciliationSummary();
    final canonicalSongsById = await _loadCanonicalSongs(
      songAliases,
      provisionalSongs,
    );

    // --- Albums -----------------------------------------------------------
    final provisionalAlbums = await _database.songIdentityDao
        .getProvisionalAlbums();
    // Nothing provisional means nothing to reconcile, so skip reading every
    // candidate row.
    final candidateAlbums = provisionalAlbums.isEmpty
        ? const <LibrarySyncCandidateAlbumsTableData>[]
        : await _database.librarySyncCandidateDao.getAlbums(
            serverId: serverId,
            generation: generation,
          );
    final candidateAlbumsById = <String, LibrarySyncCandidateAlbumsTableData>{
      for (final album in candidateAlbums) album.id: album,
    };

    final mappedAlbumSongs = <String, Set<String>>{};
    final albumTargets = _relationshipEvidence(
      provisionalSongs: provisionalSongs,
      songAliases: songAliases,
      canonicalSongsById: canonicalSongsById,
      oldKey: (song) => song.albumId,
      newKey: (song) => song.albumId,
      mappedSongs: mappedAlbumSongs,
    );

    final provisionalAlbumsById = <String, AlbumsTableData>{
      for (final album in provisionalAlbums) album.id: album,
    };
    final (
      albumAliases,
      albumRestoredLikes,
      albumReviews,
    ) = await _reconcileKind(
      serverId: serverId,
      generation: generation,
      entityType: 'album',
      oldRows: provisionalAlbums,
      metadata: (row) => (row.id, row.name, row.releaseMbid, row.artistName),
      candidates: {
        for (final row in candidateAlbums) row.id: (row.name, row.releaseMbid),
      },
      relationshipTargets: albumTargets,
      fullCoverage: (oldId, targetId) {
        // Every song of the old album relinked into the target and the sizes
        // agree: strong enough to override a name difference.
        final count = provisionalAlbumsById[oldId]?.songCount;
        final target = candidateAlbumsById[targetId]?.songCount;
        if (count == null || count < 2 || target == null) return false;
        return (mappedAlbumSongs[oldId]?.length ?? 0) == count &&
            (target - count).abs() <= 2;
      },
      refine: (decisions) async {
        final sinceReset = await _albumsMarkedByReset(serverId);
        // Every candidate an old row matched or could match, by either tier.
        final claimants = <String, Set<String>>{};
        return await _recordingsTier(
          await _foldedNameTier(
            decisions,
            oldAlbums: provisionalAlbumsById,
            candidates: candidateAlbumsById,
            newAlbumIds: newAlbumIds,
            sinceReset: sinceReset,
            claimants: claimants,
          ),
          serverId: serverId,
          generation: generation,
          oldAlbums: provisionalAlbumsById,
          oldRecordings: oldRecordings,
          leavingRecordings: leavingRecordings,
          candidates: candidateAlbumsById,
          newAlbumIds: newAlbumIds,
          sinceReset: sinceReset,
          claimants: claimants,
        );
      },
      needsReview: _albumNeedsReview,
      remap: (oldId, canonicalId, reason) async {
        final restoredLike = await _database.songIdentityDao.remapAlbumIdentity(
          oldAlbumId: oldId,
          canonicalAlbumId: canonicalId,
          matchReason: reason,
          matchedAt: DateTime.now(),
        );
        // Remote copies that moved onto the library album are cleaned up by
        // the per-album identity pass of the pending hydration drain (#707).
        await _database.songIdentityDao.markAlbumPendingIfRemoteCopies(
          canonicalId,
        );
        return restoredLike;
      },
    );
    summary.albumAliases = albumAliases.length;
    summary.albumRestoredLikes = albumRestoredLikes;
    summary.reviewCount += albumReviews;

    // --- Artists ----------------------------------------------------------
    final provisionalArtists = await _database.songIdentityDao
        .getProvisionalArtists();
    if (provisionalArtists.isEmpty) return summary;
    final candidateArtists = await _database.librarySyncCandidateDao.getArtists(
      serverId: serverId,
      generation: generation,
    );
    final artistTargets = _relationshipEvidence(
      provisionalSongs: provisionalSongs,
      songAliases: songAliases,
      canonicalSongsById: canonicalSongsById,
      oldKey: (song) => song.artistId,
      newKey: (song) => song.artistId,
    );
    // Album relinks contribute artist evidence: an old album under old
    // artist A relinked to a canonical album under artist B.
    for (final entry in albumAliases.entries) {
      final oldArtistId = provisionalAlbumsById[entry.key]?.artistId;
      final newArtistId = candidateAlbumsById[entry.value]?.artistId;
      if (oldArtistId == null || newArtistId == null) {
        continue;
      }
      (artistTargets[oldArtistId] ??= <String>{}).add(newArtistId);
    }

    final (
      artistAliases,
      artistRestoredLikes,
      artistReviews,
    ) = await _reconcileKind(
      serverId: serverId,
      generation: generation,
      entityType: 'artist',
      oldRows: provisionalArtists,
      metadata: (row) => (row.id, row.name, row.artistMbid, null),
      candidates: {
        for (final row in candidateArtists) row.id: (row.name, row.artistMbid),
      },
      relationshipTargets: artistTargets,
      needsReview: _artistNeedsReview,
      remap: (oldId, canonicalId, reason) =>
          _database.songIdentityDao.remapArtistIdentity(
            oldArtistId: oldId,
            canonicalArtistId: canonicalId,
            matchReason: reason,
            matchedAt: DateTime.now(),
          ),
    );
    summary.artistAliases = artistAliases.length;
    summary.artistRestoredLikes = artistRestoredLikes;
    summary.reviewCount += artistReviews;

    return summary;
  }

  /// Moves likes and ratings off old albums and artists whose songs
  /// incremental sync rewrote onto a new id (`parent_moves`), once the server
  /// confirms the old id is gone. Evidence that names no single replacement
  /// puts a liked old row into Unavailable Items instead.
  ///
  /// [canStart] says whether a `type` still has budget for both requests.
  /// [ask] gives the server's answer for an id, or null when it could not be
  /// asked; it throws only on a sync cancel.
  Future<void> relinkMovedParents({
    required int serverId,
    required bool Function(String type) canStart,
    required Future<MovedParentAnswer?> Function(String type, String id) ask,
  }) async {
    final identity = _database.songIdentityDao;
    await identity.pruneParentMoves();
    // Shuffled so one parent that keeps failing cannot use up a small budget
    // on every run.
    final parents = await identity.getMovedParents()
      ..shuffle();
    for (final parent in parents) {
      if (!canStart(parent.type)) continue;
      final confirmId = _confirmId(parent);
      // No destination on record: nothing to decide.
      if (confirmId == null) continue;
      // Songs still on the old id prove nothing either way: incremental sync
      // keeps the rows of files the server deleted. Only the server knows.
      final old = await ask(parent.type, parent.oldId);
      if (old == null) continue;
      if (old.found) {
        // Listed with nothing in it: the server may still purge it.
        if (old.hasContent) {
          // An album still listing songs can be half way through a retag.
          if (parent.type == 'album') {
            await identity.settleAlbumParentMoves([
              parent.oldId,
            ], songs: parent.songs);
          } else {
            await identity.forgetParentMoves(parent.type, [parent.oldId]);
          }
        }
        continue;
      }
      // A proxy's 404 reads as "not found" too, so a live replacement has to
      // answer in the same run.
      final next = await ask(parent.type, confirmId);
      if (next == null || !next.found) continue;
      try {
        await _database.transaction(() async {
          // Likes, writes and songs can have changed during the requests.
          await identity.pruneParentMoves(only: parent);
          final now = await identity.getMovedParents(only: parent);
          if (now.isEmpty || _confirmId(now.single) != confirmId) return;
          final verdict = await _judgeMove(now.single, next);
          if (verdict == null) return;
          final target = verdict.target;
          if (target == null) {
            await _reviewMovedParent(serverId, now.single);
          } else if (parent.type == 'album') {
            await identity.remapAlbumIdentity(
              oldAlbumId: parent.oldId,
              canonicalAlbumId: target,
              matchReason: 'songsMoved',
            );
          } else {
            await identity.remapArtistIdentity(
              oldArtistId: parent.oldId,
              canonicalArtistId: target,
              matchReason: 'songsMoved',
            );
          }
        });
      } on Object catch (error) {
        AppLogger.warning(
          'Relink of moved ${parent.type} ${parent.oldId} postponed: $error',
        );
      }
    }
  }

  /// The id that must answer before anything is decided.
  String? _confirmId(MovedParent parent) =>
      parent.current.keys.firstOrNull ?? parent.recorded.firstOrNull;

  /// Null while there is nothing to decide yet. Otherwise the replacement,
  /// null when the evidence names none. [answer] is what the server just gave
  /// for the id asked about.
  Future<({String? target})?> _judgeMove(
    MovedParent parent,
    MovedParentAnswer answer,
  ) async {
    final listed = answer.songIds;
    // Songs the server no longer lists where Navis has them: our rows are out
    // of date, so wait for a sync to move them.
    if (parent.type == 'album' &&
        !listed.containsAll(
          parent.current[_confirmId(parent)] ?? const <String>{},
        )) {
      return null;
    }
    const undecidable = (target: null);
    if (parent.recorded.length != 1) return undecidable;
    final target = parent.recorded.single;
    // Some of the songs moved on again: the recorded target proves nothing.
    if (parent.current.keys.any((id) => id != target)) return undecidable;
    final moved = parent.current[target]?.length ?? 0;
    final bool proven;
    if (parent.type == 'album') {
      final old = await _database.libraryDao.getAlbumById(parent.oldId);
      final next = await _database.libraryDao.getAlbumById(target);
      if (old == null ||
          next == null ||
          next.isProvisional ||
          next.isExternal) {
        return null;
      }
      // The stored count shrinks while a retag is synced in steps; the largest
      // one seen and the rows on record remember the songs that already left.
      final stored = old.maxSongCount;
      final count = stored == null
          ? null
          : math.max(stored, parent.songs.length);
      // Rows left on the old id count as not moved.
      final mostMoved = count != null && moved * 2 > count;
      if (_namesCompatible(old.name, next.name)) {
        proven = mostMoved;
      } else {
        // Renamed: nothing may be carried, only an old row closed whose like
        // and rating the replacement already has (#1477).
        proven =
            mostMoved &&
            answer.starred &&
            listed.containsAll(parent.songs) &&
            ((old.userRating ?? 0) <= 0 || next.userRating == old.userRating) &&
            !await _hasQueuedAction(parent.oldId);
        // The next starred sync brings the like.
        if (proven && next.starred == null) return null;
      }
    } else {
      final old = await _database.libraryDao.getArtistById(parent.oldId);
      final next = await _database.libraryDao.getArtistById(target);
      if (old == null ||
          next == null ||
          next.isProvisional ||
          next.isExternal) {
        return null;
      }
      proven = moved > 0 && _namesCompatible(old.name, next.name);
    }
    return (target: proven ? target : null);
  }

  /// An action still queued for album [id] would be moved onto its replacement
  /// and sent from there, a removal included.
  Future<bool> _hasQueuedAction(String id) async =>
      (await _database.starSyncDao.getPendingActions()).any(
        (row) => row.itemType == 'album' && row.itemId == id,
      );

  /// The old id is gone and no replacement is proven. A liked or rated row is
  /// listed in Unavailable Items and turns provisional, which keeps its like or
  /// rating until the user decides. A queued action alone has nothing to
  /// review. Either way the evidence is done.
  Future<void> _reviewMovedParent(int serverId, MovedParent parent) async {
    final String? name;
    final String? subtitle;
    final bool keeps;
    final bool listable;
    if (parent.type == 'album') {
      final row = await _database.libraryDao.getAlbumById(parent.oldId);
      name = row?.name;
      subtitle = row?.artistName;
      keeps =
          row != null &&
          (row.starred != null || (row.userRating ?? 0) > 0) &&
          !row.isExternal;
      listable = row != null && await _albumNeedsReview(row);
    } else {
      final row = await _database.libraryDao.getArtistById(parent.oldId);
      name = row?.name;
      subtitle = null;
      keeps = row != null && row.starred != null && !row.isExternal;
      listable = row != null && await _artistNeedsReview(row);
    }
    final table = parent.type == 'album' ? 'albums' : 'artists';
    if (keeps) {
      await _database.customUpdate(
        'UPDATE $table SET is_provisional = 1 WHERE id = ?',
        variables: [Variable<String>(parent.oldId)],
        updates: {
          parent.type == 'album'
              ? _database.albumsTable
              : _database.artistsTable,
        },
      );
    }
    if (listable) {
      // A closed row is from an earlier loss of this id and would hide this
      // one.
      await _database.customUpdate(
        'DELETE FROM library_recovery_review WHERE server_id = ? '
        'AND entity_type = ? AND old_id = ? '
        "AND disposition NOT IN ('pending', 'keptForLater')",
        variables: [
          Variable<int>(serverId),
          Variable<String>(parent.type),
          Variable<String>(parent.oldId),
        ],
        updates: {_database.libraryRecoveryReviewTable},
      );
      final candidates = jsonEncode(<String, Object?>{
        'candidateIds': {...parent.current.keys, ...parent.recorded}.toList(),
        'matchReason': 'songsMoved',
      });
      // A row a full sync or the user already listed stays as it is, but
      // learns where the songs went if it names no live replacement.
      await _database.customUpdate(
        'UPDATE library_recovery_review SET candidate_json = ? '
        'WHERE server_id = ? AND entity_type = ? AND old_id = ? '
        'AND NOT EXISTS (SELECT 1 '
        "FROM json_each(candidate_json, '\$.candidateIds') j "
        'JOIN $table c ON c.id = j.value '
        'WHERE c.is_provisional = 0 AND c.id != old_id)',
        variables: [
          Variable<String>(candidates),
          Variable<int>(serverId),
          Variable<String>(parent.type),
          Variable<String>(parent.oldId),
        ],
        updates: {_database.libraryRecoveryReviewTable},
      );
      final listed = await _database
          .customSelect(
            'SELECT 1 FROM library_recovery_review WHERE server_id = ? '
            'AND entity_type = ? AND old_id = ?',
            variables: [
              Variable<int>(serverId),
              Variable<String>(parent.type),
              Variable<String>(parent.oldId),
            ],
          )
          .get();
      if (listed.isEmpty) {
        await _database.librarySyncDao.recordRecoveryReview(
          serverId: serverId,
          entityType: parent.type,
          oldId: parent.oldId,
          savedTitle: name,
          savedSubtitle: subtitle,
          reason: 'missingFromCatalog',
          candidateJson: candidates,
        );
      }
    }
    await _database.songIdentityDao.forgetParentMoves(parent.type, [
      parent.oldId,
    ]);
  }

  Future<(Map<String, String>, int, int)> _reconcileKind<T>({
    required int serverId,
    required int generation,
    required String entityType,
    required List<T> oldRows,
    required (String, String, String?, String?) Function(T) metadata,
    required Map<String, (String, String?)> candidates,
    required Map<String, Set<String>> relationshipTargets,
    bool Function(String oldId, String targetId)? fullCoverage,
    Future<Map<String, _EntityDecision>> Function(
      Map<String, _EntityDecision> decisions,
    )?
    refine,
    required Future<bool> Function(T) needsReview,
    required Future<bool> Function(String, String, String) remap,
  }) async {
    // Candidate evidence stays fixed across the whole kind's reconciliation.
    final mbidIndex = _indexMbidCandidates(
      candidatesById: candidates,
      candidateMbid: (row) => row.$2,
    );
    final aliases = <String, String>{};
    var restoredLikes = 0;
    var reviews = 0;
    // Promotion already refreshed IDs that remain in the snapshot.
    final pending = [
      for (final old in oldRows)
        if (!candidates.containsKey(metadata(old).$1)) old,
    ];
    var decisions = <String, _EntityDecision>{
      for (final old in pending)
        metadata(old).$1: _resolveEntity(
          oldName: metadata(old).$2,
          oldMbid: metadata(old).$3,
          relationshipTargets:
              relationshipTargets[metadata(old).$1] ?? const <String>{},
          candidatesById: candidates,
          mbidIndex: mbidIndex,
          candidateName: (row) => row.$1,
          fullCoverage: fullCoverage == null
              ? null
              : (targetId) => fullCoverage(metadata(old).$1, targetId),
        ),
    };
    if (refine != null) decisions = await refine(decisions);
    for (final old in pending) {
      final (id, name, _, subtitle) = metadata(old);
      final decision = decisions[id]!;
      final target = decision.targetId;
      if (target == null) {
        if (await needsReview(old)) {
          await _database.librarySyncDao.recordRecoveryReview(
            serverId: serverId,
            entityType: entityType,
            oldId: id,
            savedTitle: name,
            savedSubtitle: subtitle,
            reason: decision.reviewReason!,
            evidenceGeneration: generation,
            candidateJson: decision.candidateJson,
          );
          reviews++;
        }
        continue;
      }
      aliases[id] = target;
      if (await remap(id, target, decision.matchReason!)) restoredLikes++;
      AppLogger.debug(
        'Identity reconciliation: $entityType $id -> $target '
        '(${decision.matchReason}).',
      );
    }
    return (aliases, restoredLikes, reviews);
  }

  Future<Map<String, SongsTableData>> _loadCanonicalSongs(
    List<SongIdentityAlias> songAliases,
    List<SongsTableData> provisionalSongs,
  ) async {
    final ids = <String>{
      for (final alias in songAliases) alias.canonicalSongId,
      // Same-ID songs were canonicalized in place; their promoted row carries
      // the fresh album/artist references and contributes relationship
      // evidence for the old album/artist rows they abandoned.
      ...provisionalSongs.map((song) => song.id),
    };
    if (ids.isEmpty) {
      return const <String, SongsTableData>{};
    }
    final rows = await _database.libraryDao.getSongsByIds(ids);
    return <String, SongsTableData>{for (final row in rows) row.id: row};
  }

  /// Groups the target IDs observed through song-level relinking.
  Map<String, Set<String>> _relationshipEvidence({
    required List<SongsTableData> provisionalSongs,
    required List<SongIdentityAlias> songAliases,
    required Map<String, SongsTableData> canonicalSongsById,
    required String? Function(SongsTableData) oldKey,
    required String? Function(SongsTableData) newKey,

    /// Receives, per old id, the old songs that contributed evidence.
    Map<String, Set<String>>? mappedSongs,
  }) {
    final oldRowsById = <String, SongsTableData>{
      for (final song in provisionalSongs) song.id: song,
    };
    final targets = <String, Set<String>>{};
    void addEvidence(String? oldId, String? newId, String oldSongId) {
      if (oldId == null || newId == null || oldId == newId) {
        return;
      }
      (targets[oldId] ??= <String>{}).add(newId);
      mappedSongs?.putIfAbsent(oldId, () => <String>{}).add(oldSongId);
    }

    for (final alias in songAliases) {
      final oldRow = oldRowsById[alias.oldSongId];
      final canonicalRow = canonicalSongsById[alias.canonicalSongId];
      if (oldRow == null || canonicalRow == null) {
        continue;
      }
      addEvidence(oldKey(oldRow), newKey(canonicalRow), oldRow.id);
    }
    for (final oldRow in provisionalSongs) {
      final canonicalRow = canonicalSongsById[oldRow.id];
      if (canonicalRow == null) {
        continue;
      }
      addEvidence(oldKey(oldRow), newKey(canonicalRow), oldRow.id);
    }
    return targets;
  }

  Map<String, Set<String>> _indexMbidCandidates<C>({
    required Map<String, C> candidatesById,
    required String? Function(C) candidateMbid,
  }) {
    final index = <String, Set<String>>{};
    for (final entry in candidatesById.entries) {
      final value = normalizeMusicBrainzId(candidateMbid(entry.value));
      if (value == null || value.isEmpty) {
        continue;
      }
      (index[value] ??= <String>{}).add(entry.key);
    }
    return index;
  }

  _EntityDecision _resolveEntity<C>({
    required String oldName,
    required String? oldMbid,
    required Set<String> relationshipTargets,
    required Map<String, C> candidatesById,
    required Map<String, Set<String>> mbidIndex,
    required String Function(C) candidateName,
    bool Function(String targetId)? fullCoverage,
  }) {
    // 1. Unique stable MusicBrainz identifier on both sides.
    final normalizedMbid = normalizeMusicBrainzId(oldMbid);
    if (normalizedMbid != null && normalizedMbid.isNotEmpty) {
      final matchedIds = mbidIndex[normalizedMbid] ?? const <String>{};
      if (matchedIds.length == 1) {
        final targetId = matchedIds.single;
        final candidate = candidatesById[targetId];
        if (candidate != null &&
            _namesCompatible(candidateName(candidate), oldName)) {
          return _EntityDecision(targetId: targetId, matchReason: 'stableMbid');
        }
        return _EntityDecision.review('ambiguousMatch', <String>[
          targetId,
        ], 'stableMbid');
      }
      if (matchedIds.length > 1) {
        // Duplicate identifiers cannot prove one replacement.
        return _EntityDecision.review(
          'conflictingMbid',
          matchedIds.toList(),
          'stableMbid',
        );
      }
    }

    // 2. Unambiguous, complete relationship mapping with compatible metadata.
    if (relationshipTargets.length == 1) {
      final targetId = relationshipTargets.single;
      final candidate = candidatesById[targetId];
      if (candidate != null &&
          _namesCompatible(candidateName(candidate), oldName)) {
        return _EntityDecision(targetId: targetId, matchReason: 'membership');
      }
      if (candidate != null && (fullCoverage?.call(targetId) ?? false)) {
        return _EntityDecision(
          targetId: targetId,
          matchReason: 'membershipFullCoverage',
        );
      }
      return _EntityDecision.review('ambiguousMatch', <String>[
        targetId,
      ], 'membership');
    }
    if (relationshipTargets.length > 1) {
      return _EntityDecision.review(
        'ambiguousMatch',
        relationshipTargets.toList(),
        'membership',
      );
    }

    // 3. No evidence at all: the entity needs explicit review.
    return _EntityDecision(reviewReason: 'missingFromCatalog');
  }

  /// Case- and accent-folded name equality (the fold the SQL `navis_fold`
  /// wraps); an empty name matches nothing.
  bool _namesCompatible(String a, String b) {
    final folded = _fold(a);
    return folded.isNotEmpty && folded == _fold(b);
  }

  String _fold(String? value) =>
      foldSearchLetters((value ?? '').trim().toLowerCase());

  /// Album-only third tier: an old album kept only by user data (no provisional
  /// songs left) matches a candidate that is new this generation by folded
  /// name and artist plus year (or song count when a year is missing). Both
  /// sides must be unique: one qualifying candidate, claimed by no other old
  /// row (including rows already matched by MBID or membership). An old album
  /// marked by a library reset ([resetEvidenceGeneration]) is never matched.
  Future<Map<String, _EntityDecision>> _foldedNameTier(
    Map<String, _EntityDecision> decisions, {
    required Map<String, AlbumsTableData> oldAlbums,
    required Map<String, LibrarySyncCandidateAlbumsTableData> candidates,
    required Set<String> newAlbumIds,
    required Set<String> sinceReset,
    required Map<String, Set<String>> claimants,
  }) async {
    int? known(int? value) => value == null || value == 0 ? null : value;
    String? mbid(String? value) => normalizeMusicBrainzId(value);
    // Fold each new candidate once: (name, artist) -> ids.
    final byFold = <(String, String), List<String>>{};
    for (final id in newAlbumIds) {
      final candidate = candidates[id];
      if (candidate == null) continue;
      (byFold[(_fold(candidate.name), _fold(candidate.artistName))] ??=
              <String>[])
          .add(id);
    }
    final qualifying = <String, List<String>>{};
    // Matches and review decisions both claim their candidates.
    for (final entry in decisions.entries) {
      for (final id in [
        if (entry.value.targetId != null) entry.value.targetId!,
        ...entry.value.candidateIds,
      ]) {
        (claimants[id] ??= <String>{}).add(entry.key);
      }
    }
    for (final entry in decisions.entries) {
      final old = oldAlbums[entry.key];
      if (old == null || entry.value.reviewReason != 'missingFromCatalog') {
        continue;
      }
      final name = _fold(old.name);
      final artist = _fold(old.artistName);
      if (name.isEmpty || artist.isEmpty) continue;
      final matches = <String>[
        for (final id in byFold[(name, artist)] ?? const <String>[])
          if (_foldedAlbumMatch(old, candidates[id]!, known: known, mbid: mbid))
            id,
      ];
      if (matches.isEmpty) continue;
      // A row with retained songs stays in review (songs left behind that did
      // not relink are evidence against a match) but still claims its matches,
      // as does one marked by a reset.
      for (final id in matches) {
        (claimants[id] ??= <String>{}).add(entry.key);
      }
      if (sinceReset.contains(old.id) || await _hasRetainedSongs(old.id)) {
        continue;
      }
      qualifying[entry.key] = matches..sort();
    }
    return <String, _EntityDecision>{
      ...decisions,
      for (final entry in qualifying.entries)
        entry.key:
            entry.value.length == 1 &&
                claimants[entry.value.single]!.length == 1
            ? _EntityDecision(
                targetId: entry.value.single,
                matchReason: 'foldedName',
              )
            : _EntityDecision.review(
                'ambiguousMatch',
                entry.value,
                'foldedName',
              ),
    };
  }

  /// Albums a library reset marked, which no tier below the first two carries.
  Future<Set<String>> _albumsMarkedByReset(int serverId) async {
    final reviews = _database.libraryRecoveryReviewTable;
    return {
      for (final row
          in await (_database.select(reviews)..where(
                (t) =>
                    t.serverId.equals(serverId) &
                    t.entityType.equals('album') &
                    t.evidenceGeneration.equals(resetEvidenceGeneration) &
                    t.disposition.isIn(const ['pending', 'keptForLater']),
              ))
              .get())
        row.oldId,
    };
  }

  /// Album-only last tier (#1500): an old album with no other evidence, or
  /// only its release id under another name, whose songs are gone, matches a
  /// candidate by the recording ids read before ([recordingsOf]). The old list
  /// must be whole, at least two songs, each with its own id. A candidate that
  /// holds all of them and is at most two songs larger is suggested. It is
  /// applied only when it is the sole one, new, claimed by no other old or
  /// leaving album, no other new album of that size is still unread, and it is
  /// the same edition: exactly those songs, the same album artist, and the same
  /// release id or, where one side has none, no other year.
  Future<Map<String, _EntityDecision>> _recordingsTier(
    Map<String, _EntityDecision> decisions, {
    required int serverId,
    required int generation,
    required Map<String, AlbumsTableData> oldAlbums,
    required Map<String, List<String?>> oldRecordings,
    required Map<String, Set<String>> leavingRecordings,
    required Map<String, LibrarySyncCandidateAlbumsTableData> candidates,
    required Set<String> newAlbumIds,
    required Set<String> sinceReset,
    required Map<String, Set<String>> claimants,
  }) async {
    bool releaseOnly(_EntityDecision decision) =>
        decision.reviewReason == 'ambiguousMatch' &&
        decision.matchReason == 'stableMbid';

    final wanted = <String, Set<String>>{};
    for (final entry in decisions.entries) {
      final songs = oldRecordings[entry.key];
      if ((entry.value.reviewReason != 'missingFromCatalog' &&
              !releaseOnly(entry.value)) ||
          songs == null ||
          songs.length < 2 ||
          songs.length != oldAlbums[entry.key]?.songCount) {
        continue;
      }
      final ids = songs.nonNulls.toSet();
      if (ids.length == songs.length) wanted[entry.key] = ids;
    }
    if (wanted.isEmpty) return decisions;

    // One query over the candidate songs, not one per album: no index covers
    // recording ids, and stored ids are not normalized.
    final allWanted = wanted.values.expand((ids) => ids).toSet();
    final held = <String, Set<String>>{};
    final albumsByRecording = <String, Set<String>>{};
    final staged = <String, int>{};
    final songs = _database.librarySyncCandidateSongsTable;
    for (final row
        in await _database
            .customSelect(
              'SELECT album_id, lower(trim(recording_mbid)) AS id '
              'FROM library_sync_candidate_songs '
              'WHERE server_id = ? AND generation = ? AND album_id IS NOT NULL '
              'AND lower(trim(recording_mbid)) IN '
              '(SELECT value FROM json_each(?))',
              variables: [
                Variable<int>(serverId),
                Variable<int>(generation),
                Variable<String>(jsonEncode(allWanted.toList())),
              ],
              readsFrom: {songs},
            )
            .get()) {
      final albumId = row.read<String>('album_id');
      final id = row.read<String>('id');
      (held[albumId] ??= <String>{}).add(id);
      (albumsByRecording[id] ??= <String>{}).add(albumId);
    }
    for (final row
        in await _database
            .customSelect(
              'SELECT album_id, COUNT(*) AS songs '
              'FROM library_sync_candidate_songs '
              'WHERE server_id = ? AND generation = ? '
              'AND album_id IN (SELECT value FROM json_each(?)) '
              'GROUP BY album_id',
              variables: [
                Variable<int>(serverId),
                Variable<int>(generation),
                Variable<String>(jsonEncode(held.keys.toList())),
              ],
              readsFrom: {songs},
            )
            .get()) {
      staged[row.read<String>('album_id')] = row.read<int>('songs');
    }
    // New albums not read whole, so one could be another full match unseen.
    final unread = [
      for (final id in newAlbumIds)
        if (candidates[id] case final album?)
          if (!album.songsHydrated ||
              (held.containsKey(id) &&
                  (staged[id] ?? 0) < (album.songCount ?? 0)))
            album,
    ];

    final leavingByRecording = <String, List<String>>{};
    for (final MapEntry(key: albumId, value: ids)
        in leavingRecordings.entries) {
      for (final id in ids) {
        (leavingByRecording[id] ??= <String>[]).add(albumId);
      }
    }
    final matches = <String, List<String>>{};
    for (final MapEntry(key: oldId, value: ids) in wanted.entries) {
      bool sameSize(int? count) =>
          count != null && (count - ids.length).abs() <= 2;
      final found = [
        for (final id in albumsByRecording[ids.first] ?? const <String>{})
          if (held[id]!.containsAll(ids) &&
              (candidates[id]?.songsHydrated ?? false) &&
              sameSize(candidates[id]!.songCount) &&
              sameSize(staged[id]))
            id,
      ]..sort();
      if (found.isEmpty) continue;
      matches[oldId] = found;
      // An album that left with all of them could be what moved just as well.
      final alsoLeft = [
        for (final id in leavingByRecording[ids.first] ?? const <String>[])
          if (leavingRecordings[id]!.containsAll(ids)) id,
      ];
      for (final id in found) {
        (claimants[id] ??= <String>{})
          ..add(oldId)
          ..addAll(alsoLeft);
      }
    }

    int? known(int? value) => value == 0 ? null : value;
    final result = {...decisions};
    for (final MapEntry(key: oldId, value: found) in matches.entries) {
      final old = oldAlbums[oldId]!;
      final target = found.first;
      final next = candidates[target]!;
      final size = wanted[oldId]!.length;
      final decision = decisions[oldId]!;
      final oldMbid = normalizeMusicBrainzId(old.releaseMbid);
      final newMbid = normalizeMusicBrainzId(next.releaseMbid);
      final oldYear = known(old.year);
      final newYear = known(next.year);
      // Never another edition: a like on the wrong album is worse than asking.
      final sameEdition =
          next.songCount == size &&
          staged[target] == size &&
          _namesCompatible(next.artistName ?? '', old.artistName ?? '') &&
          (oldMbid != null && newMbid != null
              ? oldMbid == newMbid
              : oldYear == null || newYear == null || oldYear == newYear);
      final rival = unread.any(
        (album) =>
            album.songCount == null || (album.songCount! - size).abs() <= 2,
      );
      final carry =
          sameEdition &&
          found.length == 1 &&
          (!releaseOnly(decision) || decision.candidateIds.single == target) &&
          !rival &&
          claimants[target]!.length == 1 &&
          newAlbumIds.contains(target) &&
          !sinceReset.contains(oldId) &&
          !await _hasRetainedSongs(oldId);
      if (carry) {
        result[oldId] = _EntityDecision(
          targetId: target,
          matchReason: 'recordings',
        );
      } else if (!releaseOnly(decision)) {
        result[oldId] = _EntityDecision.review(
          'ambiguousMatch',
          found,
          'recordings',
        );
      }
    }
    return result;
  }

  /// Name and artist already matched via the fold index; checks MBID veto
  /// and year/song count.
  bool _foldedAlbumMatch(
    AlbumsTableData old,
    LibrarySyncCandidateAlbumsTableData candidate, {
    required int? Function(int?) known,
    required String? Function(String?) mbid,
  }) {
    final oldMbid = mbid(old.releaseMbid);
    final newMbid = mbid(candidate.releaseMbid);
    if (oldMbid != null && newMbid != null && oldMbid != newMbid) return false;
    final oldYear = known(old.year);
    final newYear = known(candidate.year);
    if (oldYear != null && newYear != null) return oldYear == newYear;
    final count = known(old.songCount);
    return count != null && count == known(candidate.songCount);
  }

  Future<bool> _hasRetainedSongs(String albumId) async {
    final row =
        await (_database.select(_database.songsTable)
              ..where((t) => t.albumId.equals(albumId))
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  /// A review entry is only worth showing when the user chose something on
  /// the row (starred, rated, or a song in a local or own playlist);
  /// ephemeral provisional parents are garbage collected instead, and
  /// retention itself is unchanged. External (remote) rows are never listed:
  /// the library has no server copy of them to recover.
  Future<bool> _albumNeedsReview(AlbumsTableData album) async =>
      !album.isExternal &&
      await _database.librarySyncDao.hasUserChosenReference(
        'album',
        album.id,
        owner: owner,
      );

  Future<bool> _artistNeedsReview(ArtistsTableData artist) async =>
      !artist.isExternal &&
      await _database.librarySyncDao.hasUserChosenReference(
        'artist',
        artist.id,
        owner: owner,
      );
}

class _EntityDecision {
  const new({
    this.targetId,
    this.matchReason,
    this.reviewReason,
    this.candidateJson,
    this.candidateIds = const <String>[],
  });

  /// A review decision that names [ids]; those candidates stay claimed.
  factory _EntityDecision.review(
    String reason,
    List<String> ids,
    String matchReason,
  ) => _EntityDecision(
    matchReason: matchReason,
    reviewReason: reason,
    candidateJson: jsonEncode(<String, Object?>{
      'candidateIds': ids,
      'matchReason': matchReason,
    }),
    candidateIds: ids,
  );

  final String? targetId;
  final String? matchReason;
  final String? reviewReason;
  final String? candidateJson;

  /// Candidate ids a review decision names (empty for matches and
  /// missingFromCatalog).
  final List<String> candidateIds;
}
