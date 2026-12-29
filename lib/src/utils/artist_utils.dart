/// Utilities for handling artist display strings.
library;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:navis/src/api/models/artist_ref.dart';

/// A song's artist line: every listed name when the server listed several,
/// otherwise [artistName] as it is. Names are never split.
String? songArtistLine(List<ArtistRef>? artists, String? artistName) =>
    artists != null && artists.length > 1
    ? artists.map((artist) => artist.name).join(' \u2022 ')
    : artistName;

/// What a page filter matches for a song's artists: the stored artist string
/// and the line its row shows.
List<String?> songArtistSearchFields(
  List<ArtistRef>? artists,
  String? artistName,
) => [
  artistName,
  if ((artists?.length ?? 0) > 1) songArtistLine(artists, artistName),
];

/// The artist list every one of [songArtists] carries, or empty when they
/// differ or one has none.
List<ArtistRef> agreedSongArtists(Iterable<List<ArtistRef>?> songArtists) {
  final first = songArtists.firstOrNull;
  if (first == null) return const [];
  return songArtists.every((artists) => listEquals(artists, first))
      ? first
      : const [];
}

/// Splits a combined artist string into individual artist names.
///
/// Splits on unambiguous multi-artist delimiters: `;`, `feat.`/`feat`/
/// `featuring`, `ft.`, and ` / ` (space-slash-space). Bare `/` values such
/// as `K/DA` and `AC/DC` are preserved.
List<String> splitArtistNames(String raw) {
  final patterns = [
    RegExp(r'\s*;\s*'),
    RegExp(r'\s+feat(?:uring)?\.?\s+', caseSensitive: false),
    RegExp(r'\s+ft\.\s+', caseSensitive: false),
    RegExp(r'\s+/\s+'),
  ];
  var parts = [raw.trim()];
  for (final pat in patterns) {
    parts = parts.expand((p) => p.split(pat)).toList();
  }
  return parts.map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
}
