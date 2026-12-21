import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/utils/search_text.dart';

/// [initials] labels an abbreviation match ("ratm" for "Rage Against the
/// Machine"): an artist by its name, an album or song by its artist's. It
/// ranks right after [exact] and above every other tier, popularity ordering
/// within it (see [rankSearchResult]).
enum SearchRelevanceTier { exact, initials, prefix, substring, tokens, other }

SearchRelevanceTier searchRelevanceTier(String field, String query) {
  final normalizedField = foldSearchLetters(field.toLowerCase());
  final normalizedQuery = foldSearchLetters(query.trim().toLowerCase());
  if (normalizedQuery.isEmpty) return SearchRelevanceTier.other;
  if (normalizedField == normalizedQuery) return SearchRelevanceTier.exact;
  if (normalizedField.startsWith(normalizedQuery)) {
    return SearchRelevanceTier.prefix;
  }
  if (normalizedField.contains(normalizedQuery)) {
    return SearchRelevanceTier.substring;
  }
  final words = normalizedQuery.split(RegExp(r'\s+'));
  if (words.length > 1 && words.every(normalizedField.contains)) {
    return SearchRelevanceTier.tokens;
  }
  return SearchRelevanceTier.other;
}

/// [searchRelevanceTier] for an artist [name]: an abbreviation of the name
/// ([initialsQuery], [artistInitials]) is [SearchRelevanceTier.initials]
/// unless the name matches exactly.
SearchRelevanceTier artistRelevanceTier(String name, String query) {
  final tier = searchRelevanceTier(name, query);
  if (tier == SearchRelevanceTier.exact) return tier;
  final wanted = initialsQuery(query);
  return wanted != null && artistInitials(name).contains(wanted)
      ? SearchRelevanceTier.initials
      : tier;
}

/// The ids of the [artists] [query] abbreviates (not exact name matches).
Set<String> initialsArtistIds(List<Artist> artists, String query) => {
  for (final artist in artists)
    if (artistRelevanceTier(artist.name, query) == SearchRelevanceTier.initials)
      artist.id,
};

/// [searchRelevanceTier] for an album or song: [label] is its title,
/// [artistId] its artist's id. A title that is not an exact match but whose
/// artist is in [initialsArtists] (see [initialsArtistIds]: the abbreviated
/// artist must itself be in the results) is [SearchRelevanceTier.initials].
SearchRelevanceTier titleRelevanceTier(
  String label,
  String? artistId,
  String query,
  Set<String> initialsArtists,
) {
  final tier = searchRelevanceTier(label, query);
  if (tier == SearchRelevanceTier.exact ||
      !initialsArtists.contains(artistId)) {
    return tier;
  }
  return SearchRelevanceTier.initials;
}

/// How popular Deezer finds the items of a search, by item id and type: 0 is
/// the most popular. An item missing here is unranked.
class SearchPopularity {
  const new({
    this.artists = const <String, int>{},
    this.albums = const <String, int>{},
    this.songs = const <String, int>{},
    this.artistFans = const <String, int>{},
  });

  final Map<String, int> artists;
  final Map<String, int> albums;
  final Map<String, int> songs;

  /// Deezer's fan count (`nb_fan`) of each artist id its answer matched; an
  /// artist missing here is unknown on Deezer. See [promotedInitialsArtists].
  final Map<String, int> artistFans;
}

/// An initials artist ("Cigarettes After Sex" for "CAS") needs at least this
/// many Deezer fans, and [kPromoteFanRatio] times the exact one's, to rank
/// above an artist literally named like the query.
const int kPromoteMinFans = 10000;
const int kPromoteFanRatio = 50;

/// Without Deezer fans for the initials artist: at least this many library
/// albums, and [kPromoteAlbumRatio] times the exact artist's.
const int kPromoteMinAlbums = 3;
const int kPromoteAlbumRatio = 3;

/// The ids of the [artists] that [query] abbreviates and that outrank every
/// artist named exactly like [query]: the one popularity rule shared by the
/// artist ordering ([rankSearchResult]) and the Top Results hero.
///
/// Nothing is promoted when no exact artist exists or one is starred (the
/// user's own favourite stays put). An initials artist beats an exact one when
/// - the initials artist has Deezer fans ([SearchPopularity.artistFans]):
///   fans >= [kPromoteMinFans] and >= [kPromoteFanRatio]x the exact artist's
///   fans. Decision: an exact artist Deezer did not match counts as 0 fans,
///   since the initials artist having fans proves Deezer answered; that
///   cannot be told apart from "Deezer failed", so a failed answer never gets
///   here (no fans for either, the album rule below applies);
/// - otherwise (offline, Deezer silent or the initials artist unknown to it,
///   which is the real "CAS" case): library [Artist.albumCount] >=
///   [kPromoteMinAlbums] and >= [kPromoteAlbumRatio]x the exact artist's.
///
/// Computed once per list, not inside the sort comparator, so the order stays
/// consistent with several exact and initials artists.
Set<String> promotedInitialsArtists(
  List<Artist> artists,
  String query, {
  SearchPopularity? popularity,
}) {
  final exact = <Artist>[];
  final initials = <Artist>[];
  for (final artist in artists) {
    final tier = artistRelevanceTier(artist.name, query);
    if (tier == SearchRelevanceTier.exact) exact.add(artist);
    if (tier == SearchRelevanceTier.initials) initials.add(artist);
  }
  if (exact.isEmpty ||
      initials.isEmpty ||
      exact.any((a) => a.starred != null)) {
    return const <String>{};
  }
  final fans = popularity?.artistFans ?? const <String, int>{};
  bool beats(Artist candidate, Artist other) {
    final candidateFans = fans[candidate.id];
    if (candidateFans != null) {
      return candidateFans >= kPromoteMinFans &&
          candidateFans >= kPromoteFanRatio * (fans[other.id] ?? 0);
    }
    final albums = candidate.albumCount ?? 0;
    return albums >= kPromoteMinAlbums &&
        albums >= kPromoteAlbumRatio * (other.albumCount ?? 0);
  }

  return {
    for (final artist in initials)
      if (exact.every((other) => beats(artist, other))) artist.id,
  };
}

/// Orders two promoted artists, the more popular first: Deezer fans, then
/// library albums. The one order for the promoted tier of [rankSearchResult]
/// and for [promotedInitialsArtist], so the list and the hero agree.
int _comparePromoted(Artist a, Artist b, SearchPopularity? popularity) {
  final byFans = (popularity?.artistFans[b.id] ?? -1).compareTo(
    popularity?.artistFans[a.id] ?? -1,
  );
  return byFans != 0
      ? byFans
      : (b.albumCount ?? 0).compareTo(a.albumCount ?? 0);
}

/// The first artist [promotedInitialsArtists] promotes in [_comparePromoted]
/// order, else null.
Artist? promotedInitialsArtist(
  List<Artist> artists,
  String query, {
  SearchPopularity? popularity,
}) {
  final ids = promotedInitialsArtists(artists, query, popularity: popularity);
  Artist? best;
  for (final artist in artists) {
    if (ids.contains(artist.id) &&
        (best == null || _comparePromoted(artist, best, popularity) < 0)) {
      best = artist;
    }
  }
  return best;
}

/// [result] with the artist [id] moved first (when present): what Search
/// showed first keeps its slot when a later pass re-ranks.
SearchResult3 pinFirstArtist(SearchResult3 result, String? id) {
  final index = result.artists.indexWhere((artist) => artist.id == id);
  if (index <= 0) return result;
  return SearchResult3(
    artists: [
      result.artists[index],
      ...result.artists.where((a) => a.id != id),
    ],
    albums: result.albums,
    songs: result.songs,
  );
}

/// Orders unranked items after every ranked one.
const int _unranked = 1 << 30;

/// Ranks [result] by text relevance, then source and server order. With
/// [popularity], Deezer's rank breaks ties inside a relevance tier, ahead of
/// source: ranked items first by rank, unranked after. An initials match
/// ("rhcp") has its own tier after exact and before prefix. Without
/// popularity, or with nothing ranked, the order is exactly the one without
/// it.
SearchResult3 rankSearchResult(
  SearchResult3 result,
  String query, {
  SearchPopularity? popularity,
}) {
  final initialsArtists = initialsArtistIds(result.artists, query);
  final promoted = promotedInitialsArtists(
    result.artists,
    query,
    popularity: popularity,
  );
  List<T> rank<T>(
    List<T> items,
    Map<String, int>? ranks, {
    required String Function(T) id,
    required int Function(T) tier,
    required bool? Function(T) isExternal,
    int Function(T, T)? withinPromoted,
  }) {
    final indexed = List<(int, T)>.generate(
      items.length,
      (index) => (index, items[index]),
    );
    indexed.sort((left, right) {
      final leftItem = left.$2;
      final rightItem = right.$2;
      final relevanceDifference = tier(leftItem).compareTo(tier(rightItem));
      if (relevanceDifference != 0) return relevanceDifference;
      if (withinPromoted != null && tier(leftItem) < 0) {
        final byPromotion = withinPromoted(leftItem, rightItem);
        if (byPromotion != 0) return byPromotion;
      }

      if (ranks != null && ranks.isNotEmpty) {
        final popularityDifference = (ranks[id(leftItem)] ?? _unranked)
            .compareTo(ranks[id(rightItem)] ?? _unranked);
        if (popularityDifference != 0) return popularityDifference;
      }

      final sourceDifference =
          classifyCatalogSource(
            id: id(leftItem),
            apiIsExternal: isExternal(leftItem),
          ).index.compareTo(
            classifyCatalogSource(
              id: id(rightItem),
              apiIsExternal: isExternal(rightItem),
            ).index,
          );
      if (sourceDifference != 0) return sourceDifference;
      return left.$1.compareTo(right.$1);
    });
    return indexed.map((item) => item.$2).toList(growable: false);
  }

  return SearchResult3(
    artists: rank(
      result.artists,
      popularity?.artists,
      id: (artist) => artist.id,
      // A promoted initials artist ranks before the exact tier (index 0).
      tier: (artist) => promoted.contains(artist.id)
          ? -1
          : artistRelevanceTier(artist.name, query).index,
      isExternal: (artist) => artist.isExternal,
      withinPromoted: (a, b) => _comparePromoted(a, b, popularity),
    ),
    albums: rank(
      result.albums,
      popularity?.albums,
      id: (album) => album.id,
      tier: (album) => titleRelevanceTier(
        album.name,
        album.artistId,
        query,
        initialsArtists,
      ).index,
      isExternal: (album) => album.isExternal,
    ),
    songs: rank(
      result.songs,
      popularity?.songs,
      id: (song) => song.id,
      tier: (song) => titleRelevanceTier(
        song.title,
        song.artistId,
        query,
        initialsArtists,
      ).index,
      isExternal: (song) => song.isExternal,
    ),
  );
}

SearchResult3 mergeAndRankSearchResults({
  required SearchResult3 local,
  required SearchResult3 api,
  required String query,
}) {
  List<T> merge<T>(
    List<T> localItems,
    List<T> apiItems,
    String Function(T) id,
    T Function(T local, T api) mergeDuplicate,
  ) {
    final apiById = <String, T>{for (final item in apiItems) id(item): item};
    final seen = <String>{};
    return <T>[
      for (final localItem in localItems)
        if (seen.add(id(localItem)))
          if (apiById[id(localItem)] == null)
            localItem
          else
            mergeDuplicate(localItem, apiById[id(localItem)] as T),
      ...apiItems.where((item) => seen.add(id(item))),
    ];
  }

  final merged = SearchResult3(
    artists: merge(
      local.artists,
      api.artists,
      (artist) => artist.id,
      (localItem, apiItem) => localItem.copyWith(
        isExternal: apiItem.isExternal ?? localItem.isExternal,
        albumCount: localItem.albumCount ?? apiItem.albumCount,
      ),
    ),
    albums: merge(
      local.albums,
      api.albums,
      (album) => album.id,
      (localItem, apiItem) => localItem.copyWith(
        isExternal: apiItem.isExternal ?? localItem.isExternal,
      ),
    ),
    songs: merge(
      local.songs,
      api.songs,
      (song) => song.id,
      (localItem, apiItem) => localItem.copyWith(
        isExternal: apiItem.isExternal ?? localItem.isExternal,
      ),
    ),
  );
  return rankSearchResult(merged, query);
}
