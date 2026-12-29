import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/utils/genre_key.dart';
import 'package:navis/src/utils/html_entities.dart';

part 'song.freezed.dart';
part 'song.g.dart';

@freezed
abstract class Song with _$Song {
  @JsonSerializable(explicitToJson: true)
  const factory({
    required String id,
    @JsonKey(readValue: readDecodedString) required String title,
    @JsonKey(readValue: readDecodedString) String? album,
    String? albumId,
    @JsonKey(readValue: readDecodedString) String? artist,
    String? artistId,
    int? track,
    int? discNumber,
    int? year,
    int? duration,
    int? bitRate,
    @JsonKey(readValue: _readSampleRateJson) int? sampleRate,
    String? contentType,
    String? suffix,
    int? size,
    String? coverArt,
    DateTime? starred,
    String? musicBrainzId,
    int? userRating,
    int? playCount,
    DateTime? created,
    bool? isExternal,
    ReplayGain? replayGain,

    /// The song's genres, resolved from the OpenSubsonic `genres` list or,
    /// when that is missing or empty, the legacy `genre` string as one tag.
    /// Never split client-side; blank names and duplicates by merge key are
    /// dropped.
    @JsonKey(readValue: _readGenresJson)
    @Default(<String>[])
    List<String> genres,

    /// Every artist of the song, in the server's order (OpenSubsonic
    /// `artists`). Null when the server names none; never empty. Names are
    /// never split.
    @JsonKey(readValue: _readArtistsJson) List<ArtistRef>? artists,
  }) = _Song;

  factory fromJson(Map<String, dynamic> json) => _$SongFromJson(json);
}

Object? _readSampleRateJson(Map<dynamic, dynamic> json, String _) {
  return json['samplingRate'] ?? json['sampleRate'];
}

Object? _readArtistsJson(Map<dynamic, dynamic> json, String _) {
  final list = json['artists'];
  if (list is! List) return null;
  final seen = <String>{};
  final artists = <Map<String, dynamic>>[];
  for (final entry in list) {
    final (Object? id, Object? name) = switch (entry) {
      ArtistRef(:final id, :final name) => (id, name),
      Map() => (entry['id'], entry['name']),
      _ => (null, null),
    };
    if (name is! String || name.trim().isEmpty) continue;
    final artistId = id?.toString().trim() ?? '';
    if (seen.add(artistId.isEmpty ? 'n:$name' : 'i:$artistId')) {
      artists.add({'id': artistId, 'name': name});
    }
  }
  return artists.isEmpty ? null : artists;
}

Object? _readGenresJson(Map<dynamic, dynamic> json, String _) {
  final list = json['genres'];
  // Accepts the server's `{name}` objects and plain strings, so a song
  // serialized by [Song.toJson] reads back unchanged.
  final names = list is List
      ? resolveGenres(
          list.map((e) {
            final name = (e is Map ? e['name'] : e)?.toString();
            return name == null ? null : decodeHtmlEntities(name);
          }),
        )
      : const <String>[];
  if (names.isNotEmpty) return names;
  final legacy = json['genre'];
  return legacy is String
      ? resolveGenres([decodeHtmlEntities(legacy)])
      : const <String>[];
}

/// ReplayGain metadata from the OpenSubsonic API.
@freezed
abstract class ReplayGain with _$ReplayGain {
  const factory({
    double? trackGain,
    double? albumGain,
    double? trackPeak,
    double? albumPeak,
  }) = _ReplayGain;

  factory fromJson(Map<String, dynamic> json) => _$ReplayGainFromJson(json);
}
