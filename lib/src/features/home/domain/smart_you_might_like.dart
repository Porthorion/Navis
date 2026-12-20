import 'dart:convert';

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

typedef SmartYmlResult = ({
  List<SmartYmlPick> picks,
  List<SmartYmlGroup> unmatched,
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

bool _isKnown(SmartYmlAlbum album) {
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
  final unmatched = <({int first, SmartYmlGroup group})>[];
  for (final MapEntry(:key, value: group) in groups.entries) {
    final track = group.track;
    final release = _mbid(track.releaseMbid);
    final name = _nameKey(track.artist, track.album);
    final album =
        byId[cachedAlbums[key]] ??
        (release == null ? null : byRelease[release]) ??
        (name.isEmpty ? null : byName[name]);
    if (album == null) {
      unmatched.add((
        first: group.first,
        group: (
          key: key,
          artist: track.artist,
          album: track.album,
          releaseMbid: release,
          score: group.score,
        ),
      ));
      continue;
    }
    if (_isKnown(album)) continue;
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
  unmatched.sort(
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
    );
  } on Object {
    return null;
  }
}
