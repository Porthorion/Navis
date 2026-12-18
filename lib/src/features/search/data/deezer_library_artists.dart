import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/features/search/domain/deezer_search_boost.dart';
import 'package:navis/src/utils/metadata_normalization.dart';

/// How many of Deezer's first artist hits are looked up in the library.
const int kDeezerArtistLookups = 3;

/// [result] plus the library artists that Deezer's artist [hits] name but the
/// text search missed ("rhcp" found by Deezer as Red Hot Chili Peppers). A hit
/// maps by the same loose name match [matchDeezerSearchHits] uses; one already
/// in [result] (by id) is not added again, and a hit with no library artist
/// adds nothing. Without artist hits [result] comes back unchanged.
Future<SearchResult3> addLibraryArtistsDeezerFound(
  LibraryDao dao,
  SearchResult3 result,
  DeezerSearchHits hits,
) async {
  final have = {for (final artist in result.artists) artist.id};
  final added = <Artist>[];
  for (final hit in hits.artists.take(kDeezerArtistLookups)) {
    for (final row in await dao.searchArtistsLocal(hit.name, limit: 5)) {
      if (artistNamesMatchLoosely(
            row.name,
            hit.name,
            allowSpacingAndPunctuation: false,
          ) &&
          have.add(row.id)) {
        added.add(
          Artist(
            id: row.id,
            name: row.name,
            coverArt: row.coverArt,
            starred: row.starred,
            isExternal: row.isExternal,
          ),
        );
      }
    }
  }
  if (added.isEmpty) return result;
  return SearchResult3(
    artists: [...result.artists, ...added],
    albums: result.albums,
    songs: result.songs,
  );
}
