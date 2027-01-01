import 'package:flutter/foundation.dart';

import 'package:navis/src/database/daos/song_identity_dao.dart';
import 'package:navis/src/database/navis_database.dart';

// ASCII punctuation plus the typographic quotes and dashes a remote catalog
// writes where the library has the straight form (or the reverse).
final _identityPunctuation = RegExp(
  r'''[!"#$%&'()*+,\-./:;<=>?@\[\\\]^_`{|}~‘’‚‛“”„‐‑‒–—―ʼ´′″−…]''',
);
final _identityWhitespace = RegExp(r'\s+');

/// Shorter tracks (intros, interludes) share titles and lengths too often for
/// the single-copy tier to tell them apart.
const _minSingleCopySeconds = 90;
final _singleSuffix = RegExp(r' (?:single|ep)$');

/// Normalizes optional MusicBrainz identifiers across songs, albums and artists.
String? normalizeMusicBrainzId(String? value) {
  final normalized = value?.trim().toLowerCase();
  return normalized == null || normalized.isEmpty ? null : normalized;
}

enum SongIdentityMatchReason {
  sameId,
  recordingMbid,
  exactMetadata,

  /// Last resort when no album-keyed match exists: a remote single or EP
  /// named after the song (its copy of an album track). Title and artist
  /// agree, the durations are within 3 s and exactly one library song fits.
  singleCopy,
}

sealed class SongIdentityMatchResult {
  const new();
}

class SongIdentityMatched extends SongIdentityMatchResult {
  const new({
    required this.provisionalSong,
    required this.reason,
    this.otherCopies = const <SongsTableData>[],
  });

  /// Old rows with the same recording id that lost to this one by album.
  final List<SongsTableData> otherCopies;

  final SongsTableData provisionalSong;
  final SongIdentityMatchReason reason;
}

class SongIdentityAmbiguous extends SongIdentityMatchResult {
  const new({
    required this.candidateCount,
    required this.reason,
    this.canonicalSongId,
    this.candidateIds = const <String>[],
  });

  final int candidateCount;
  final SongIdentityMatchReason reason;

  /// Set when ambiguity was observed while streaming canonical rows, so the
  /// caller can persist a review entry instead of only counting the case.
  final String? canonicalSongId;
  final List<String> candidateIds;
}

class SongIdentityUnmatched extends SongIdentityMatchResult {
  const new();
}

class SongIdentityReconciliationSummary {
  const new({
    this.aliases = const <SongIdentityAlias>[],
    this.canonicalizedSongCount = 0,
    this.ambiguousMatchCount = 0,
    this.retainedProvisionalCount = 0,
    this.restoredLikeCount = 0,
    this.ambiguousCases = const <SongIdentityAmbiguous>[],
  });

  final List<SongIdentityAlias> aliases;
  final int canonicalizedSongCount;
  final int ambiguousMatchCount;
  final int retainedProvisionalCount;

  /// Recovered likes that were re-queued for server dispatch.
  final int restoredLikeCount;

  /// Observed ambiguity with the involved IDs, for recovery review entries.
  final List<SongIdentityAmbiguous> ambiguousCases;
}

class SongIdentityReconciler {
  const new(
    this._identityDao, {
    this.onBeforeRemap,
    this.readActiveSongId,
    this.deferredFileDeletions,
  });

  final SongIdentityDao _identityDao;
  final Future<void> Function(Map<String, String> aliases)? onBeforeRemap;
  final String? Function()? readActiveSongId;

  /// When set, cache files that lose a remap are collected here instead of
  /// deleted: the reconciler runs inside a transaction whose owner deletes
  /// them after it commits.
  final List<String>? deferredFileDeletions;

  @visibleForTesting
  SongIdentityMatchResult matchCanonicalSong({
    required SongsTableData canonicalSong,
    required List<SongsTableData> provisionalSongs,
    bool allowSingleCopy = false,
  }) => _ProvisionalIdentityIndex(
    this,
    provisionalSongs,
    allowSingleCopy: allowSingleCopy,
  ).match(canonicalSong);

  /// Relinks external provisional rows in [songIds] (a remote catalog copy
  /// written after the library already holds the same track) to their unique
  /// library song, using the same matcher and remap as catalog promotion.
  /// Returns the relinked ids (old id to library id).
  Future<Map<String, String>> relinkExternalCopies(
    Iterable<String> songIds,
  ) async {
    final ids = songIds.toSet();
    final copies = await _identityDao.getExternalProvisionalSongs(ids);
    // A requested id with no row left was relinked before; a row handed to
    // the player again after that keeps the dead id, so tell the player its
    // alias once more (it remaps the queue).
    final haveRow = {for (final song in copies) song.id};
    final healed = await _identityDao.getAliasesFor(
      ids.where((id) => !haveRow.contains(id)),
    );
    if (healed.isNotEmpty) {
      await onBeforeRemap?.call(healed);
    }
    if (copies.isEmpty) {
      return const <String, String>{};
    }
    final candidates = await _identityDao.getLibrarySongsByMatchTitle(
      copies.map((song) => song.title),
    );
    final session = startSession(provisionalSongs: copies);
    await session.reconcile(candidates);
    await session.finalize();
    final aliases = <SongIdentityAlias>[...session.summary.aliases];
    // The single-copy tier needs every rival visible. Candidates come from the
    // async search index, so it runs only for external copies the exact tiers
    // left alone, and only when the index was current both before and after
    // the candidates for this pass were read (a row inserted meanwhile makes
    // the second check fail). Otherwise a later relink heals it; the play path
    // never waits for a refresh.
    final remaining = [
      for (final copy in copies)
        if (_isSingleCopy(copy) && !aliases.any((a) => a.oldSongId == copy.id))
          copy,
    ];
    if (remaining.isNotEmpty &&
        await _identityDao.isLibraryMatchIndexCurrent()) {
      final singleCandidates = await _identityDao.getLibrarySongsByMatchTitle(
        remaining.map((song) => song.title),
      );
      if (await _identityDao.isLibraryMatchIndexCurrent()) {
        final single = startSession(
          provisionalSongs: remaining,
          allowSingleCopy: true,
        );
        await single.reconcile(singleCandidates);
        await single.finalize();
        aliases.addAll(single.summary.aliases);
      }
    }
    return <String, String>{
      for (final alias in aliases) alias.oldSongId: alias.canonicalSongId,
    };
  }

  /// A remote catalog single or EP named after its song and long enough to be
  /// told apart from intros and interludes. Never a library row: promotion
  /// sessions also hand over server-deleted and retained library songs.
  bool _isSingleCopy(SongsTableData song) {
    final title = _normalizeIdentityMetadata(song.title);
    final album = _normalizeIdentityMetadata(song.albumName ?? '')
        .replaceFirst(_singleSuffix, '');
    return song.isExternal &&
        title.isNotEmpty &&
        title == album &&
        (song.duration ?? 0) >= _minSingleCopySeconds;
  }

  SongIdentityReconciliationSession startSession({
    required List<SongsTableData> provisionalSongs,
    bool allowSingleCopy = false,
  }) => SongIdentityReconciliationSession._(
    this,
    _ProvisionalIdentityIndex(
      this,
      provisionalSongs,
      allowSingleCopy: allowSingleCopy,
    ),
  );

  /// Two nonempty but different recording MBIDs are contradictory evidence:
  /// metadata similarity alone must never merge such rows automatically.
  bool _mbidsConflict(String? a, String? b) {
    final left = normalizeMusicBrainzId(a);
    final right = normalizeMusicBrainzId(b);
    return left != null && right != null && left != right;
  }

  /// Within 3 s, or within 2% when track and disc numbers are present and
  /// equal on both sides: remote catalogs (Deezer) often differ from the
  /// library file by a few seconds.
  bool _durationsCompatible(SongsTableData canonical, SongsTableData other) {
    final gap = (other.duration! - canonical.duration!).abs();
    final samePosition =
        canonical.track != null &&
        canonical.track == other.track &&
        canonical.discNumber != null &&
        canonical.discNumber == other.discNumber;
    return gap <= 3 || (samePosition && gap <= canonical.duration! * 0.02);
  }

  /// [other] is the copy on this very album, not merely the same recording:
  /// same album and artist name, same track number, no other disc.
  bool _isOwnCopy(SongsTableData canonical, SongsTableData other) {
    bool same(String? a, String? b) {
      final left = _normalizeIdentityMetadata(a ?? '');
      return left.isNotEmpty && left == _normalizeIdentityMetadata(b ?? '');
    }

    return same(canonical.albumName, other.albumName) &&
        same(canonical.artistName, other.artistName) &&
        canonical.track != null &&
        canonical.track == other.track &&
        _positionsCompatible(canonical.discNumber, other.discNumber);
  }

  /// Both known, and not the same.
  bool _differ(String? a, String? b) {
    final left = _normalizeIdentityMetadata(a ?? '');
    final right = _normalizeIdentityMetadata(b ?? '');
    return left.isNotEmpty && right.isNotEmpty && left != right;
  }

  /// Title, album and length are all known on both sides and all disagree: a
  /// shared recording MBID is then more likely a wrong tag than the same song.
  bool _contradicts(SongsTableData canonical, SongsTableData other) =>
      _differ(canonical.title, other.title) &&
      _differ(canonical.albumName, other.albumName) &&
      canonical.duration != null &&
      other.duration != null &&
      !_durationsCompatible(canonical, other);

  bool _positionsCompatible(int? canonical, int? provisional) {
    return canonical == null || provisional == null || canonical == provisional;
  }

  String _normalizeIdentityMetadata(String value) {
    return value
        .toLowerCase()
        .trim()
        .replaceAll(_identityPunctuation, ' ')
        .replaceAll(_identityWhitespace, ' ')
        .trim();
  }
}

/// Retains a bounded provisional-song index while canonical rows are streamed
/// in pages. This avoids rescanning every provisional row for every catalog
/// song and keeps ambiguity decisions stable across page boundaries.
///
/// Matched claims are buffered until [SongIdentityReconciliationSession.finalize]
/// so uniqueness can be established across the complete replacement set: a
/// candidate contended for by more than one canonical row resolves as
/// ambiguous for every claimant regardless of page arrival order, instead of
/// silently honoring whichever row streamed first.
class SongIdentityReconciliationSession {
  new _(this._reconciler, this._index);

  final SongIdentityReconciler _reconciler;
  final _ProvisionalIdentityIndex _index;
  final List<SongIdentityAlias> _aliases = <SongIdentityAlias>[];
  final List<SongIdentityAmbiguous> _ambiguousCases = <SongIdentityAmbiguous>[];
  final List<_ClaimDecision> _claims = <_ClaimDecision>[];
  var _canonicalized = 0;
  var _restoredLikes = 0;

  SongIdentityReconciliationSummary get summary =>
      SongIdentityReconciliationSummary(
        aliases: List<SongIdentityAlias>.unmodifiable(_aliases),
        canonicalizedSongCount: _canonicalized,
        ambiguousMatchCount: _ambiguousCases.length,
        retainedProvisionalCount: _index.remainingCount,
        restoredLikeCount: _restoredLikes,
        ambiguousCases: List<SongIdentityAmbiguous>.unmodifiable(
          _ambiguousCases,
        ),
      );

  Future<void> reconcile(Iterable<SongsTableData> canonicalSongs) async {
    for (final canonicalSong in canonicalSongs) {
      final result = _index.match(canonicalSong);
      switch (result) {
        case SongIdentityMatched():
          _claims.add(
            _ClaimDecision(
              canonical: canonicalSong,
              provisional: result.provisionalSong,
              reason: result.reason,
              otherCopies: result.otherCopies,
            ),
          );
        case SongIdentityAmbiguous():
          _ambiguousCases.add(result);
        case SongIdentityUnmatched():
          break;
      }
    }
  }

  /// Applies the buffered claims once every canonical row has been streamed.
  ///
  /// Two-sided uniqueness: candidates claimed by exactly one canonical row
  /// remap through the same transaction as before; a candidate claimed by
  /// more than one canonical row is uncertain under the complete replacement
  /// set, so every claimant becomes a review case and nothing is remapped.
  /// A same-identity claim is authoritative evidence that the provisional row
  /// belongs to that canonical song and keeps precedence over contested
  /// weaker claims. Failing that, the only claim from the candidate's own copy
  /// of the album ([SongIdentityReconciler._isOwnCopy]) wins, and the other
  /// claimants are further copies of the song: no review entry. A recording-id
  /// claim from another album can still turn into one ([_unprovenClaims]), and
  /// an old row that lost its recording to a sibling by album keeps one. An
  /// ambiguity seen while streaming on a recording MBID is dropped once all its
  /// candidates are claimed.
  Future<void> finalize() async {
    final streamed = _ambiguousCases.toSet();
    final claimsByCandidate = <String, List<_ClaimDecision>>{};
    for (final claim in _claims) {
      claimsByCandidate.putIfAbsent(claim.provisional.id, () => []).add(claim);
    }
    final winners = <_ClaimDecision>[];
    final contested = <_ClaimDecision>[];
    for (final entry in claimsByCandidate.entries) {
      var claims = entry.value;
      // A title-and-artist claim never contests a stronger one: another
      // library song (a compilation) must not block an exact album match.
      final strong = claims
          .where((claim) => claim.reason != SongIdentityMatchReason.singleCopy)
          .toList(growable: false);
      if (strong.isNotEmpty) {
        claims = strong;
      } else if (claims.length > 1) {
        // Contested weak claims are a guess: dropped, never a review entry.
        continue;
      }
      if (claims.length == 1) {
        winners.add(claims.single);
        continue;
      }
      final sameIdClaims = claims
          .where((claim) => claim.reason == SongIdentityMatchReason.sameId)
          .toList(growable: false);
      final sameIdClaim = sameIdClaims.length == 1 ? sameIdClaims.single : null;
      if (sameIdClaim != null) {
        winners.add(sameIdClaim);
      } else {
        final own = claims
            .where(
              (claim) =>
                  _reconciler._isOwnCopy(claim.canonical, claim.provisional),
            )
            .toList(growable: false);
        if (own.length == 1) {
          winners.add(own.single);
          continue;
        }
      }
      contested.addAll(claims.where((claim) => !identical(claim, sameIdClaim)));
    }
    // Asked before any remap removes a row or records a link.
    final unproven = await _unprovenClaims(winners);
    for (final claim in winners) {
      if (unproven.contains(claim)) {
        contested.add(claim);
      } else {
        await _applyDecision(claim);
      }
    }
    contested.forEach(_recordContestedClaim);
    _ambiguousCases.removeWhere(
      (found) =>
          streamed.contains(found) &&
          found.reason == SongIdentityMatchReason.recordingMbid &&
          !found.candidateIds.any(_index.isUnclaimed),
    );
    for (final claim in _claims) {
      for (final copy in claim.otherCopies) {
        if (_index.isUnclaimed(copy.id)) {
          _ambiguousCases.add(
            SongIdentityAmbiguous(
              candidateCount: 1,
              reason: SongIdentityMatchReason.recordingMbid,
              canonicalSongId: claim.canonical.id,
              candidateIds: <String>[copy.id],
            ),
          );
        }
      }
    }
    _claims.clear();
  }

  /// A recording on several albums proves the song, not the copy. A
  /// recording-id claim from another album than the old row's stands only while
  /// it is the one copy the library knows: no other song row carries the id and
  /// no older song id was linked to the claimant. Remote catalog copies are
  /// not copies of a library album and keep the plain rule.
  Future<Set<_ClaimDecision>> _unprovenClaims(
    List<_ClaimDecision> claims,
  ) async {
    final elsewhere = claims
        .where(
          (claim) =>
              claim.reason == SongIdentityMatchReason.recordingMbid &&
              !claim.provisional.isExternal &&
              _reconciler._differ(
                claim.canonical.albumName,
                claim.provisional.albumName,
              ),
        )
        .toList(growable: false);
    if (elsewhere.isEmpty) {
      return const <_ClaimDecision>{};
    }
    final known = await _reconciler._identityDao.getRecordingEvidence(
      mbids: [
        for (final claim in elsewhere)
          normalizeMusicBrainzId(claim.canonical.recordingMbid)!,
      ],
      songIds: [for (final claim in elsewhere) claim.canonical.id],
    );
    return elsewhere.where((claim) {
      final server = claim.canonical.serverId;
      final copies =
          known.copies[normalizeMusicBrainzId(claim.canonical.recordingMbid)];
      return known.linked.contains(claim.canonical.id) ||
          (copies ?? const []).any(
            (copy) =>
                copy.id != claim.canonical.id &&
                copy.id != claim.provisional.id &&
                (server == null ||
                    copy.serverId == null ||
                    copy.serverId == server),
          );
    }).toSet();
  }

  Future<void> _applyDecision(_ClaimDecision decision) async {
    final canonicalSong = decision.canonical;
    if (decision.reason == SongIdentityMatchReason.sameId) {
      await _reconciler._identityDao.markCanonical(canonicalSong.id);
    } else {
      final oldSongId = decision.provisional.id;
      final wasActive = _reconciler.readActiveSongId?.call() == oldSongId;
      await _reconciler.onBeforeRemap?.call(<String, String>{
        oldSongId: canonicalSong.id,
      });
      final remap = await _reconciler._identityDao.remapSongIdentity(
        oldSongId: oldSongId,
        canonicalSongId: canonicalSong.id,
        matchReason: decision.reason.name,
        retainOldCacheFile: wasActive,
        deferredFileDeletions: _reconciler.deferredFileDeletions,
      );
      _aliases.add(remap.alias);
      if (remap.restoredLike) {
        _restoredLikes++;
      }
    }
    _index.remove(decision.provisional);
    _canonicalized++;
  }

  void _recordContestedClaim(_ClaimDecision claim) {
    _ambiguousCases.add(
      SongIdentityAmbiguous(
        candidateCount: 1,
        reason: claim.reason,
        canonicalSongId: claim.canonical.id,
        candidateIds: <String>[claim.provisional.id],
      ),
    );
  }
}

class _ClaimDecision {
  const new({
    required this.canonical,
    required this.provisional,
    required this.reason,
    this.otherCopies = const <SongsTableData>[],
  });

  final SongsTableData canonical;
  final SongsTableData provisional;
  final SongIdentityMatchReason reason;
  final List<SongsTableData> otherCopies;
}

class _ProvisionalIdentityIndex {
  new(
    this._reconciler,
    Iterable<SongsTableData> songs, {
    this.allowSingleCopy = false,
  }) {
    for (final song in songs) {
      _remaining[song.id] = song;
      final mbid = normalizeMusicBrainzId(song.recordingMbid);
      if (mbid != null) {
        (_byMbid[mbid] ??= <SongsTableData>[]).add(song);
      }
      final metadata = _metadataKey(song);
      if (metadata != null) {
        (_byMetadata[metadata] ??= <SongsTableData>[]).add(song);
      }
      final titleArtist = _metadataKey(song, withAlbum: false);
      if (titleArtist != null) {
        (_byTitleArtist[titleArtist] ??= <SongsTableData>[]).add(song);
      }
    }
  }

  final SongIdentityReconciler _reconciler;
  final bool allowSingleCopy;
  final Map<String, SongsTableData> _remaining = <String, SongsTableData>{};
  final Map<String, List<SongsTableData>> _byMbid =
      <String, List<SongsTableData>>{};
  final Map<String, List<SongsTableData>> _byMetadata =
      <String, List<SongsTableData>>{};
  final Map<String, List<SongsTableData>> _byTitleArtist =
      <String, List<SongsTableData>>{};

  int get remainingCount => _remaining.length;

  SongIdentityMatchResult match(SongsTableData canonicalSong) {
    final sameId = _remaining[canonicalSong.id];
    if (sameId != null) {
      return SongIdentityMatched(
        provisionalSong: sameId,
        reason: SongIdentityMatchReason.sameId,
      );
    }
    SongIdentityAmbiguous? contradicted;
    final mbid = normalizeMusicBrainzId(canonicalSong.recordingMbid);
    if (mbid != null) {
      final candidates = _active(_byMbid[mbid], canonicalSong);
      final matches = candidates
          .where((song) => !_reconciler._contradicts(canonicalSong, song))
          .toList(growable: false);
      final own = _onOwnAlbum(canonicalSong, matches);
      if (own.length == 1) {
        return SongIdentityMatched(
          provisionalSong: own.single,
          reason: SongIdentityMatchReason.recordingMbid,
          otherCopies: [
            for (final song in matches)
              if (song.id != own.single.id) song,
          ],
        );
      }
      if (matches.length > 1) {
        return _ambiguousAmong(
          canonicalSong,
          matches,
          SongIdentityMatchReason.recordingMbid,
        );
      }
      if (matches.isEmpty && candidates.isNotEmpty) {
        contradicted = _ambiguousAmong(
          canonicalSong,
          candidates,
          SongIdentityMatchReason.recordingMbid,
        );
      }
    }
    // A wrongly tagged song may still have its own old row by metadata.
    final result = _matchMetadata(canonicalSong);
    return result is SongIdentityUnmatched ? contradicted ?? result : result;
  }

  /// Several copies of one recording: only the one on this very album.
  List<SongsTableData> _onOwnAlbum(
    SongsTableData canonical,
    List<SongsTableData> copies,
  ) => copies.length < 2
      ? copies
      : copies
            .where((song) => _reconciler._isOwnCopy(canonical, song))
            .toList(growable: false);

  SongIdentityAmbiguous _ambiguousAmong(
    SongsTableData canonical,
    List<SongsTableData> candidates,
    SongIdentityMatchReason reason,
  ) => SongIdentityAmbiguous(
    candidateCount: candidates.length,
    reason: reason,
    canonicalSongId: canonical.id,
    candidateIds: candidates.map((song) => song.id).toList(growable: false),
  );

  SongIdentityMatchResult _matchMetadata(SongsTableData canonicalSong) {
    if (canonicalSong.duration == null) {
      return const SongIdentityUnmatched();
    }
    final key = _metadataKey(canonicalSong);
    if (key == null) {
      return _matchSingleCopy(canonicalSong);
    }
    final matches = _active(_byMetadata[key], canonicalSong)
        .where(
          (candidate) =>
              !_reconciler._mbidsConflict(
                canonicalSong.recordingMbid,
                candidate.recordingMbid,
              ) &&
              candidate.duration != null &&
              _reconciler._durationsCompatible(canonicalSong, candidate) &&
              _reconciler._positionsCompatible(
                canonicalSong.track,
                candidate.track,
              ) &&
              _reconciler._positionsCompatible(
                canonicalSong.discNumber,
                candidate.discNumber,
              ),
        )
        .toList(growable: false);
    if (matches.length == 1) {
      return SongIdentityMatched(
        provisionalSong: matches.single,
        reason: SongIdentityMatchReason.exactMetadata,
      );
    }
    if (matches.length > 1) {
      return _ambiguousAmong(
        canonicalSong,
        matches,
        SongIdentityMatchReason.exactMetadata,
      );
    }
    return _matchSingleCopy(canonicalSong);
  }

  /// The last tier, tried only when the exact metadata tier found nothing:
  /// title and artist without album or positions (a single's copy of an
  /// album track), durations both present within 3 s, no MBID conflict and
  /// exactly one candidate (several are left unmatched, not reviewed: this tier
  /// is a guess, so it adds no review entries).
  SongIdentityMatchResult _matchSingleCopy(SongsTableData canonicalSong) {
    final key = _metadataKey(canonicalSong, withAlbum: false);
    if (!allowSingleCopy ||
        key == null ||
        canonicalSong.duration! < _minSingleCopySeconds) {
      return const SongIdentityUnmatched();
    }
    final matches = _active(_byTitleArtist[key], canonicalSong)
        .where(
          (candidate) =>
              _reconciler._isSingleCopy(candidate) &&
              (candidate.duration! - canonicalSong.duration!).abs() <= 3 &&
              !_reconciler._mbidsConflict(
                canonicalSong.recordingMbid,
                candidate.recordingMbid,
              ),
        )
        .toList(growable: false);
    if (matches.length == 1) {
      return SongIdentityMatched(
        provisionalSong: matches.single,
        reason: SongIdentityMatchReason.singleCopy,
      );
    }
    return const SongIdentityUnmatched();
  }

  bool isUnclaimed(String id) => _remaining.containsKey(id);

  void remove(SongsTableData song) {
    _remaining.remove(song.id);
  }

  /// The candidates still unclaimed, never one of another server.
  List<SongsTableData> _active(
    List<SongsTableData>? candidates,
    SongsTableData canonical,
  ) {
    if (candidates == null || candidates.isEmpty) {
      return const <SongsTableData>[];
    }
    final owner = canonical.serverId;
    return candidates
        .where(
          (song) =>
              _remaining.containsKey(song.id) &&
              (owner == null ||
                  song.serverId == null ||
                  song.serverId == owner),
        )
        .toList(growable: false);
  }

  String? _metadataKey(SongsTableData song, {bool withAlbum = true}) {
    final title = _reconciler._normalizeIdentityMetadata(song.title);
    final artist = _reconciler._normalizeIdentityMetadata(
      song.artistName ?? '',
    );
    if (title.isEmpty || artist.isEmpty) {
      return null;
    }
    if (!withAlbum) {
      return '$title\u0000$artist';
    }
    final album = _reconciler._normalizeIdentityMetadata(song.albumName ?? '');
    return album.isEmpty ? null : '$title\u0000$artist\u0000$album';
  }
}
