import 'dart:convert';

import 'package:freezed_annotation/freezed_annotation.dart';

part 'source_features.freezed.dart';

enum Support { yes, no, unknown }

/// Where a like or a rating is kept.
enum FieldOwner { server, device }

/// The calls a source can refuse as not supported.
enum SourceCall {
  genres,
  songsByGenre,
  libraries,
  allSongs,
  similarSongs,
  lyricsById,
  albumRating,
}

/// What a source can do. The defaults are what is true of any Subsonic server
/// before it has been asked.
///
/// Stored as `features` in the server row's capabilities JSON, only where it is
/// not the default. Anything unreadable is the default, never "no".
@freezed
abstract class SourceFeatures with _$SourceFeatures {
  const factory({
    @Default(Support.yes) Support live,
    @Default(Support.unknown) Support genres,
    @Default(Support.unknown) Support libraries,
    @Default(Support.unknown) Support allSongs,
    @Default(Support.unknown) Support albumRatings,
    @Default(Support.unknown) Support songPlayCounts,
    @Default(Support.unknown) Support albumPlayCounts,
    @Default(Support.unknown) Support similarSongs,
    @Default(Support.unknown) Support lyricsById,
    @Default(Support.yes) Support writePlaylists,
    @Default(Support.unknown) Support replacePlaylist,
    @Default(Support.yes) Support stations,
    @Default(Support.unknown) Support transcodeSeek,
    @Default(FieldOwner.server) FieldOwner likesOwner,
    @Default(FieldOwner.server) FieldOwner ratingsOwner,
    // The server version the answers were learned on.
    String? serverVersion,
  }) = _SourceFeatures;

  const new _();

  static const _key = 'features';

  /// With a [currentVersion] other than the stored one, the server is asked
  /// again.
  static SourceFeatures readFrom(
    String? capabilitiesJson, {
    String? currentVersion,
  }) {
    final stored = _decode(capabilitiesJson)[_key];
    final json = stored is Map ? stored : const <String, Object?>{};
    final version = json['serverVersion'];
    if (currentVersion != null && version != currentVersion) {
      return SourceFeatures(serverVersion: currentVersion);
    }
    Support support(String name, [Support or = Support.unknown]) =>
        Support.values.asNameMap()[json[name]] ?? or;
    FieldOwner owner(String name) =>
        FieldOwner.values.asNameMap()[json[name]] ?? FieldOwner.server;
    return SourceFeatures(
      live: support('live', Support.yes),
      genres: support('genres'),
      libraries: support('libraries'),
      allSongs: support('allSongs'),
      albumRatings: support('albumRatings'),
      songPlayCounts: support('songPlayCounts'),
      albumPlayCounts: support('albumPlayCounts'),
      similarSongs: support('similarSongs'),
      lyricsById: support('lyricsById'),
      writePlaylists: support('writePlaylists', Support.yes),
      replacePlaylist: support('replacePlaylist'),
      stations: support('stations', Support.yes),
      transcodeSeek: support('transcodeSeek'),
      likesOwner: owner('likesOwner'),
      ratingsOwner: owner('ratingsOwner'),
      serverVersion: version is String ? version : null,
    );
  }

  /// [capabilitiesJson] with these features; every other key is kept.
  String writeTo(String? capabilitiesJson) {
    final defaults = const SourceFeatures()._values;
    final changed = {
      for (final MapEntry(:key, :value) in _values.entries)
        if (value != defaults[key]) key: value,
    };
    final root = _decode(capabilitiesJson)..remove(_key);
    return jsonEncode({...root, if (changed.isNotEmpty) _key: changed});
  }

  Map<String, String?> get _values => {
    'live': live.name,
    'genres': genres.name,
    'libraries': libraries.name,
    'allSongs': allSongs.name,
    'albumRatings': albumRatings.name,
    'songPlayCounts': songPlayCounts.name,
    'albumPlayCounts': albumPlayCounts.name,
    'similarSongs': similarSongs.name,
    'lyricsById': lyricsById.name,
    'writePlaylists': writePlaylists.name,
    'replacePlaylist': replacePlaylist.name,
    'stations': stations.name,
    'transcodeSeek': transcodeSeek.name,
    'likesOwner': likesOwner.name,
    'ratingsOwner': ratingsOwner.name,
    'serverVersion': serverVersion,
  };

  static Map<String, dynamic> _decode(String? capabilitiesJson) {
    try {
      final decoded = jsonDecode(capabilitiesJson ?? '');
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // Invalid legacy text carries no capability evidence to keep.
    }
    return {};
  }
}
