import 'package:navis/src/database/source_id.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/features/search/domain/deezer_search_boost.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/utils/metadata_normalization.dart';
import 'package:navis/src/utils/search_text.dart';

/// How many of Deezer's first artist hits are looked up in the library.
const int kDeezerArtistLookups = 3;

/// [result] plus the library artists that Deezer's artist [hits] name but the
/// text search missed ("rhcp" found by Deezer as Red Hot Chili Peppers). A hit
/// maps by the same loose name match [matchDeezerSearchHits] uses; one already
/// in [result] (by id) is not added again, and a hit with no library artist
/// adds nothing, except for an abbreviation [query] ("nin"): a hit whose name
/// it abbreviates ("Nine Inch Nails") is added as the server's remote artist
/// `ext-deezer-artist-<id>` when the result already holds a remote item (the
/// server has a remote catalogue) and no artist of that name is there yet.
/// Without artist hits [result] comes back unchanged.
Future<SearchResult3> addLibraryArtistsDeezerFound(
  LibraryDao dao,
  SearchResult3 result,
  DeezerSearchHits hits,
  String query, {
  String idKey = '',
}) async {
  final have = {for (final artist in result.artists) artist.id};
  final added = <Artist>[];
  final wanted = initialsQuery(query);
  final hasRemoteCatalogue =
      result.artists.any((a) => _isRemote(a.id, a.isExternal)) ||
      result.albums.any((a) => _isRemote(a.id, a.isExternal)) ||
      result.songs.any((s) => _isRemote(s.id, s.isExternal));
  for (final hit in hits.artists.take(kDeezerArtistLookups)) {
    var inLibrary = false;
    for (final row in await dao.searchArtistsLocal(hit.name, limit: 5)) {
      if (artistNamesMatchLoosely(
        row.name,
        hit.name,
        allowSpacingAndPunctuation: false,
      )) {
        inLibrary = true;
        if (have.add(row.id)) {
          added.add(
            Artist(
              id: row.id,
              name: row.name,
              albumCount: row.albumCount,
              coverArt: row.coverArt,
              starred: row.starred,
              isExternal: row.isExternal,
            ),
          );
        }
      }
    }
    final remoteId = joinSourceId(remoteDeezerArtistId(hit.id), idKey);
    if (!inLibrary &&
        wanted != null &&
        hasRemoteCatalogue &&
        artistInitials(hit.name).contains(wanted) &&
        !have.contains(remoteId) &&
        ![...result.artists, ...added].any(
          (a) => artistNamesMatchLoosely(
            a.name,
            hit.name,
            allowSpacingAndPunctuation: false,
          ),
        )) {
      have.add(remoteId);
      added.add(Artist(id: remoteId, name: hit.name, isExternal: true));
    }
  }
  if (added.isEmpty) return result;
  return SearchResult3(
    artists: [...result.artists, ...added],
    albums: result.albums,
    songs: result.songs,
  );
}

bool _isRemote(String id, bool? isExternal) =>
    isExternalCatalogSource(id: id, apiIsExternal: isExternal);
