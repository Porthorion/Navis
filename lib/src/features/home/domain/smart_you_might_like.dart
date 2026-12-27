import 'package:navis/src/database/source_id.dart';

import 'dart:convert';

import 'package:navis/src/api/models/deezer_models.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/utils/metadata_normalization.dart';

/// Library album the picker can match against, with its "already known"
/// signals.
typedef SmartYmlAlbum = ({
  String id,
  String name,
  String? artist,
  String? releaseMbid,
  int? songCount,
  int? playCount,
  bool starred,
  bool hasStarredSong,
});

/// One recommended track. `libraryAlbumId` is the album of the library song
/// the weekly cache already matched (recording MBID first).
typedef SmartYmlTrack = ({
  String? artist,
  String? album,
  String? releaseMbid,
  String? libraryAlbumId,
});

typedef SmartYmlPick = ({String albumId, int score});

/// A recommended album the library does not have (B2 resolves these).
typedef SmartYmlGroup = ({
  String key,
  String? artist,
  String? album,
  String? releaseMbid,
  int score,
});

/// The server's remote album a [SmartYmlGroup] resolved to.
typedef SmartYmlRemote = ({
  String id,
  String name,
  String? artist,
  int? year,
  int? songCount,
});

/// `remote` maps a group key to its Deezer album, or to null once Deezer had
/// no strict match, so a miss is not asked again.
typedef SmartYmlResult = ({
  List<SmartYmlPick> picks,
  List<SmartYmlGroup> unmatched,
  Map<String, SmartYmlRemote?> remote,
});

/// Smart You Might Like shows only with at least this many library picks.
const int smartYmlMinPicks = 6;

/// An album played this many times per song counts as already known.
const int _knownPlaysPerSong = 3;

final RegExp _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

/// Lower-cased [value] when it is a MBID. A playlist track's `image` holds
/// the release MBID only when it has no image or cover-art id, so anything
/// else (a number, a URL) is not one.
String? _mbid(String? value) {
  final lower = value?.trim().toLowerCase();
  return lower != null && _uuid.hasMatch(lower) ? lower : null;
}

/// Empty when either part is blank.
String _nameKey(String? artist, String? album) {
  final name = normalizeMetadataKeepingEdition(album ?? '');
  return name.isEmpty
      ? ''
      : normalizeMetadataKeepingEdition('${artist ?? ''} ${album ?? ''}');
}

/// Starred, with a starred song, or played [_knownPlaysPerSong] times per song.
bool smartYmlIsKnown(SmartYmlAlbum album) {
  final songs = album.songCount ?? 0;
  return album.starred ||
      album.hasStarredSong ||
      (songs > 0 && (album.playCount ?? 0) >= _knownPlaysPerSong * songs);
}

/// Ranks the library albums the weekly playlists recommend.
///
/// [tracks] are ordered weekly-exploration first, then weekly-jams, so the
/// earliest track breaks score ties. Tracks group by release MBID, else by
/// normalized artist + album; each group maps to a library album (the cached
/// song match, then release MBID, then name) and groups landing on one album
/// add up. Known albums drop out; groups with no library album come back in
/// `unmatched`, ranked the same way.
SmartYmlResult pickSmartYouMightLikeAlbums({
  required List<SmartYmlTrack> tracks,
  required List<SmartYmlAlbum> albums,
}) {
  final byId = {for (final album in albums) album.id: album};
  final byRelease = <String, SmartYmlAlbum>{};
  final byName = <String, SmartYmlAlbum>{};
  for (final album in albums) {
    final release = _mbid(album.releaseMbid);
    if (release != null) byRelease.putIfAbsent(release, () => album);
    final name = _nameKey(album.artist, album.name);
    if (name.isNotEmpty) byName.putIfAbsent(name, () => album);
  }

  final groups = <String, ({SmartYmlTrack track, int first, int score})>{};
  final cachedAlbums = <String, String>{};
  for (final (index, track) in tracks.indexed) {
    final release = _mbid(track.releaseMbid);
    final name = _nameKey(track.artist, track.album);
    final key = release ?? (name.isEmpty ? 'track:$index' : name);
    final group = groups[key];
    groups[key] = (
      track: group?.track ?? track,
      first: group?.first ?? index,
      score: (group?.score ?? 0) + 1,
    );
    final cached = track.libraryAlbumId;
    if (cached != null && byId.containsKey(cached)) {
      cachedAlbums.putIfAbsent(key, () => cached);
    }
  }

  final scores = <String, ({int first, int score})>{};
  final unmatchedByName = <String, ({int first, SmartYmlGroup group})>{};
  for (final MapEntry(:key, value: group) in groups.entries) {
    final track = group.track;
    final release = _mbid(track.releaseMbid);
    final name = _nameKey(track.artist, track.album);
    final album =
        byId[cachedAlbums[key]] ??
        (release == null ? null : byRelease[release]) ??
        (name.isEmpty ? null : byName[name]);
    if (album == null) {
      // One album, with and without a release MBID, is one group.
      final merged = unmatchedByName[name.isEmpty ? key : name];
      unmatchedByName[name.isEmpty ? key : name] = (
        first: merged == null || group.first < merged.first
            ? group.first
            : merged.first,
        group: (
          key: merged?.group.key ?? key,
          artist: track.artist,
          album: track.album,
          releaseMbid: release ?? merged?.group.releaseMbid,
          score: group.score + (merged?.group.score ?? 0),
        ),
      );
      continue;
    }
    if (smartYmlIsKnown(album)) continue;
    final merged = scores[album.id];
    scores[album.id] = (
      first: merged == null || group.first < merged.first
          ? group.first
          : merged.first,
      score: (merged?.score ?? 0) + group.score,
    );
  }

  int byStrength(({int first, int score}) a, ({int first, int score}) b) =>
      b.score != a.score ? b.score - a.score : a.first - b.first;
  final ranked = scores.entries.toList()
    ..sort((a, b) => byStrength(a.value, b.value));
  final unmatched = unmatchedByName.values.toList()
    ..sort(
      (a, b) => byStrength(
        (first: a.first, score: a.group.score),
        (first: b.first, score: b.group.score),
      ),
    );
  return (
    picks: [
      for (final entry in ranked)
        (albumId: entry.key, score: entry.value.score),
    ],
    unmatched: [for (final entry in unmatched) entry.group],
    remote: const {},
  );
}

String smartYmlToJson(SmartYmlResult result) => jsonEncode({
  'picks': [
    for (final pick in result.picks) {'id': pick.albumId, 'score': pick.score},
  ],
  'unmatched': [
    for (final group in result.unmatched)
      {
        'key': group.key,
        'artist': group.artist,
        'album': group.album,
        'releaseMbid': group.releaseMbid,
        'score': group.score,
      },
  ],
  'remote': {
    for (final MapEntry(:key, value: album) in result.remote.entries)
      key: album == null
          ? null
          : {
              'id': album.id,
              'name': album.name,
              'artist': album.artist,
              'year': album.year,
              'songCount': album.songCount,
            },
  },
});

/// Null when [json] is not what [smartYmlToJson] wrote.
SmartYmlResult? smartYmlFromJson(String json) {
  try {
    final decoded = jsonDecode(json);
    if (decoded is! Map) return null;
    return (
      picks: [
        for (final pick in decoded['picks'] as List)
          (albumId: (pick as Map)['id'] as String, score: pick['score'] as int),
      ],
      unmatched: [
        for (final group in decoded['unmatched'] as List)
          (
            key: (group as Map)['key'] as String,
            artist: group['artist'] as String?,
            album: group['album'] as String?,
            releaseMbid: group['releaseMbid'] as String?,
            score: group['score'] as int,
          ),
      ],
      remote: {
        for (final MapEntry(:key, :value)
            in ((decoded['remote'] ?? const <String, Object?>{}) as Map)
                .entries)
          key as String: value == null
              ? null
              : (
                  id: value['id'] as String,
                  name: value['name'] as String,
                  artist: value['artist'] as String?,
                  year: value['year'] as int?,
                  songCount: value['songCount'] as int?,
                ),
      },
    );
  } on Object {
    return null;
  }
}

/// The Deezer album that is [group]'s album: normalized artist and album both
/// equal (editions kept apart), else null. Never a fuzzy guess: a wrong remote
/// card is worse than a missing one.
SmartYmlRemote? matchDeezerAlbum(
  SmartYmlGroup group,
  Iterable<DeezerAlbum> candidates, {
  String idKey = '',
}) {
  final artist = normalizeMetadataKeepingEdition(group.artist ?? '');
  final album = normalizeMetadataKeepingEdition(group.album ?? '');
  if (artist.isEmpty || album.isEmpty) return null;
  for (final candidate in candidates) {
    if (normalizeMetadataKeepingEdition(candidate.title) == album &&
        normalizeMetadataKeepingEdition(candidate.artist?.name ?? '') ==
            artist) {
      return (
        id: joinSourceId(remoteDeezerAlbumId(candidate.id), idKey),
        name: candidate.title,
        artist: candidate.artist?.name,
        year: int.tryParse((candidate.releaseDate ?? '').split('-').first),
        songCount: candidate.trackCount,
      );
    }
  }
  return null;
}

/// A library album (`albumId`) or a resolved remote album, in Home order.
typedef SmartYmlRanked = ({String? albumId, SmartYmlRemote? remote});

/// Library and (resolved) remote picks by recommendation strength together;
/// a library pick goes first on a tie. ponytail: ties ignore list position
/// across the two lists; carry `first` in both if that ever matters.
List<SmartYmlRanked> rankSmartYmlPicks(
  SmartYmlResult result, {
  bool includeRemote = true,
}) {
  // Two groups can resolve to one Deezer album; the stronger one stays.
  final seenRemoteIds = <String>{};
  final remotes = <({SmartYmlRemote remote, int score})>[
    if (includeRemote)
      for (final group in result.unmatched)
        if (result.remote[group.key] case final remote?
            when seenRemoteIds.add(remote.id))
          (remote: remote, score: group.score),
  ];
  final ranked = <SmartYmlRanked>[];
  var next = 0;
  for (final pick in result.picks) {
    while (next < remotes.length && remotes[next].score > pick.score) {
      ranked.add((albumId: null, remote: remotes[next++].remote));
    }
    ranked.add((albumId: pick.albumId, remote: null));
  }
  for (final entry in remotes.skip(next)) {
    ranked.add((albumId: null, remote: entry.remote));
  }
  return ranked;
}
