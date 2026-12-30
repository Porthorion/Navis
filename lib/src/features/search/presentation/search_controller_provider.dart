/// @docImport 'package:navis/src/routing/app_shell.dart';
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/daos/library_dao.dart' show GenreSummary;
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/features/search/data/deezer_library_artists.dart';
import 'package:navis/src/features/search/domain/deezer_search_boost.dart';
import 'package:navis/src/features/search/domain/search_result_ranker.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/catalog_source.dart';
import 'package:navis/src/utils/sync_diagnostics_overrides.dart';

class SearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  // ignore: use_setters_to_change_properties // `submit` is a user-intent action verb, not a property setter
  void submit(String value) => state = value;

  void clear() => state = '';
}

final searchQueryProvider = NotifierProvider<SearchQueryNotifier, String>(
  SearchQueryNotifier.new,
);

/// A simple counter that increments every time the search tab is tapped.
/// The search screen watches this to re-request focus.
class SearchFocusRequestNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void increment() => state++;
}

final searchFocusRequestProvider =
    NotifierProvider<SearchFocusRequestNotifier, int>(
      SearchFocusRequestNotifier.new,
    );

final recentSearchesProvider = StreamProvider<List<RecentSearchesTableData>>((
  ref,
) {
  final dao = ref.watch(navisDatabaseProvider).historyDao;
  return dao.watchRecentSearches();
});

/// Selected search type filter. `null` means "All".
class SearchFilterNotifier extends Notifier<SearchResultType?> {
  @override
  SearchResultType? build() => null;

  // ignore: use_setters_to_change_properties — `select` is a user-intent action verb, not a property setter
  void select(SearchResultType? type) => state = type;
}

final searchFilterProvider =
    NotifierProvider<SearchFilterNotifier, SearchResultType?>(
      SearchFilterNotifier.new,
    );

/// Whether the desktop quick-search overlay is currently visible.
/// Updated by [AppShell] when the overlay opens / closes.
class QuickSearchOverlayVisibleNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  bool get visible => state;

  set visible(bool value) => state = value;
}

final quickSearchOverlayVisibleProvider =
    NotifierProvider<QuickSearchOverlayVisibleNotifier, bool>(
      QuickSearchOverlayVisibleNotifier.new,
    );

/// Whether the current search is running against the local DB (offline).
final searchIsOfflineProvider = Provider.autoDispose<bool>((ref) {
  final reachability = ref.watch(serverReachabilityControllerProvider);
  return reachability.status == ServerReachabilityStatus.offline;
});

/// Whether a search on the current server ever returned a remote-catalogue
/// item: the only time Settings offers Show Remote Results.
/// A one-off read (no stream), taken each time Settings opens.
final remoteCatalogueSeenProvider = FutureProvider.autoDispose<bool>((
  ref,
) async {
  final row = await ref
      .watch(navisDatabaseProvider)
      .serverDao
      .getActiveServer();
  return row?.remoteCatalogueSeen ?? false;
});

@immutable
class SearchResultsState {
  const new({
    required this.result,
    required this.isWaitingForApi,
    required this.isLocalOnly,
    required this.remoteSearchFailed,
    this.genres = const <GenreSummary>[],
    this.topResults = const <SearchTopResult>[],
  });

  final SearchResult3 result;

  /// Up to [kMaxTopResults] items Deezer's popularity ranking matched to the
  /// results; empty without Deezer's answer in time.
  final List<SearchTopResult> topResults;

  /// Genres matching the query from the local index, so they work offline;
  /// empty while the Genres page is hidden or a type filter is active.
  final List<GenreSummary> genres;
  final bool isWaitingForApi;
  final bool isLocalOnly;

  /// True when local search completed but the online supplement failed.
  /// Callers should preserve useful local results and offer recovery when the
  /// result would otherwise look like an authoritative empty search.
  final bool remoteSearchFailed;
}

/// How long Search waits for Deezer past the server's answer. A later answer
/// is ignored: the results never reshuffle after they show.
const Duration kSearchDeezerWait = Duration(milliseconds: 350);

/// How long the first paint waits for the server and Deezer. An answer inside
/// it is the first paint; later, the local results paint first and the first
/// artist keeps its slot (and the Top Results hero) when the answer arrives.
const Duration kSearchFirstPaintBudget = Duration(milliseconds: 400);

/// Span names on `IntegrationCallRecorder`, for the diagnostics endpoint:
/// Deezer's own time, and what Search made of it (how long it waited, and
/// whether the answer was in time).
const String kSearchDeezerSpan = 'search.deezer';
const String kSearchDeezerRankSpan = 'search.deezerRank';

final debouncedSearchProvider = StreamProvider.autoDispose<SearchResultsState?>(
  (ref) async* {
    final query = ref.watch(searchQueryProvider).trim();
    if (query.isEmpty) {
      yield null;
      return;
    }

    final completer = Completer<void>();
    final timer = Timer(const Duration(milliseconds: 300), completer.complete);
    ref.onDispose(timer.cancel);
    await completer.future;

    final filter = ref.watch(searchFilterProvider);
    final isOffline = ref.watch(searchIsOfflineProvider);
    final localResult = await searchLocalLibrary(ref, query, filter);
    if (!ref.mounted) return;
    final genres = await searchLocalGenres(ref, query, filter);
    if (!ref.mounted) return;

    if (isOffline || filter?.isCollection == true) {
      // Playlists and radio are matched in memory by
      // [searchCollectionMatchesProvider]; nothing to ask the server.
      yield SearchResultsState(
        genres: genres,
        result: localResult,
        isWaitingForApi: false,
        isLocalOnly: isOffline,
        remoteSearchFailed: false,
      );
      return;
    }

    final api = ref.watch(subsonicApiProvider);
    if (api == null) {
      yield SearchResultsState(
        genres: genres,
        result: localResult,
        isWaitingForApi: false,
        isLocalOnly: true,
        remoteSearchFailed: false,
      );
      return;
    }

    final cancelToken = CancelToken();
    ref.onDispose(cancelToken.cancel);
    final forceRemoteFailure = ref.watch(
      syncDiagnosticsOverridesProvider.select(
        (overrides) => overrides.forceSearchRemoteFailure,
      ),
    );

    // Deezer starts with the server search and is waited for only briefly.
    final deezer = _startDeezerSearch(ref, query, filter, cancelToken);

    const defaultCount = 20;
    // A server that mixes in remote results leaves short pages once they are
    // hidden: ask for three times as many, then keep the first 20 per type.
    // ponytail: one bigger request, no paging loop.
    final showRemote = ref.watch(showRemoteSearchResultsProvider);
    final askCount = showRemote ? defaultCount : defaultCount * 3;
    // Pass 2 (server + Deezer) runs from here. The local results paint first
    // only when it takes past [kSearchFirstPaintBudget]; then the artist shown
    // first is pinned, so the later answer never reshuffles what the user
    // already sees. Nothing pinned when pass 1 had no artist to show.
    var painted = false;
    final second = _runSecondPass(
      ref,
      api: api,
      query: query,
      filter: filter,
      genres: genres,
      localResult: localResult,
      deezer: deezer,
      cancelToken: cancelToken,
      forceRemoteFailure: forceRemoteFailure,
      showRemote: showRemote,
      askCount: askCount,
      defaultCount: defaultCount,
      pinned: () => painted ? localResult.artists.firstOrNull : null,
    );
    final early = await second.timeout(
      kSearchFirstPaintBudget,
      onTimeout: () {
        painted = true;
        return null;
      },
    );
    if (!ref.mounted) return;
    if (early != null) {
      yield early;
      return;
    }
    yield SearchResultsState(
      genres: genres,
      result: localResult,
      isWaitingForApi: true,
      isLocalOnly: false,
      remoteSearchFailed: false,
    );
    final late = await second;
    if (!ref.mounted) return;
    if (late != null) yield late;
  },
);

/// Pass 2 of a search: the server's answer merged with the local results and
/// ranked with Deezer's, as the settled state; null when the query changed
/// (the provider was disposed) meanwhile. A server failure settles as the
/// local results with [SearchResultsState.remoteSearchFailed]. [pinned] is read
/// when the answer is in: the artist Search already showed first, if any.
Future<SearchResultsState?> _runSecondPass(
  Ref ref, {
  required SubsonicApiClient api,
  required String query,
  required SearchResultType? filter,
  required List<GenreSummary> genres,
  required SearchResult3 localResult,
  required Future<DeezerSearchHits?>? deezer,
  required CancelToken cancelToken,
  required bool forceRemoteFailure,
  required bool showRemote,
  required int askCount,
  required int defaultCount,
  required Artist? Function() pinned,
}) async {
  try {
    if (forceRemoteFailure) {
      throw StateError('Remote search failure injected by diagnostics.');
    }
    // Read before the request: an answer belongs to the server it was asked of.
    final serverDao = ref.read(navisDatabaseProvider).serverDao;
    final asked = serverDao.getActiveServer().then((row) => row?.id).onError((
      error,
      _,
    ) {
      AppLogger.debug('Search: server read failed: $error');
      return null;
    });
    final raw = await api.search3(
      query: query,
      artistCount: filter == null || filter == SearchResultType.artists
          ? askCount
          : 0,
      albumCount: filter == null || filter == SearchResultType.albums
          ? askCount
          : 0,
      songCount: filter == null || filter == SearchResultType.songs
          ? askCount
          : 0,
      cancelToken: cancelToken,
    );
    // Seen from the unfiltered answer, so hiding never hides the setting.
    // The DAO only updates an unset flag, so repeats write nothing.
    if (_hasRemote(raw)) {
      unawaited(
        asked
            .then((id) async {
              if (id != null) await serverDao.markRemoteCatalogueSeen(id);
            })
            .catchError(
              (Object error) =>
                  AppLogger.debug('Search: seen flag write failed: $error'),
            ),
      );
    }
    final apiResult = _filterResultByType(
      rankSearchResult(
        showRemote ? raw : _withoutRemote(raw, keep: defaultCount),
        query,
      ),
      filter,
    );
    var merged = _filterResultByType(
      mergeAndRankSearchResults(
        local: localResult,
        api: apiResult,
        query: query,
      ),
      filter,
    );
    var topResults = const <SearchTopResult>[];
    if (deezer != null) {
      final waited = Stopwatch()..start();
      final hits = await deezer.timeout(
        kSearchDeezerWait,
        onTimeout: () => null,
      );
      // The query changed while waiting: this answer is dropped.
      if (!ref.mounted) return null;
      var ranked = 0;
      if (hits != null) {
        try {
          final idKey = ref.read(subsonicApiProvider)?.idKey ?? '';
          merged = await addLibraryArtistsDeezerFound(
            ref.read(navisDatabaseProvider).libraryDao,
            merged,
            hits,
            query,
            idKey: idKey,
          );
          // The library artist lookup can re-add cached remote rows.
          if (!showRemote) merged = _withoutRemote(merged);
          final pin = pinned();
          final boost = matchDeezerSearchHits(
            result: merged,
            hits: hits,
            query: query,
            onePerKind: filter == null,
            pinnedHero: pin,
            idKey: idKey,
          );
          merged = pinFirstArtist(
            rankSearchResult(merged, query, popularity: boost.popularity),
            pin?.id,
          );
          topResults = boost.topResults;
          ranked =
              boost.popularity.artists.length +
              boost.popularity.albums.length +
              boost.popularity.songs.length;
        } on Object catch (error) {
          // Ranking is an extra: keep today's order.
          AppLogger.debug('Search: Deezer ranking failed: $error');
        }
      }
      ref.read(integrationCallRecorderProvider).span(
        kSearchDeezerRankSpan,
        <String, int>{
          'inTime': hits == null ? 0 : 1,
          'ranked': ranked,
          'topResults': topResults.length,
        },
        waited.elapsed,
      );
    }
    // No Deezer ranking ran: the server's artists must not displace the first.
    merged = pinFirstArtist(merged, pinned()?.id);
    return SearchResultsState(
      genres: genres,
      result: merged,
      topResults: topResults,
      isWaitingForApi: false,
      isLocalOnly: false,
      remoteSearchFailed: false,
    );
  } on Object {
    return SearchResultsState(
      genres: genres,
      result: localResult,
      isWaitingForApi: false,
      isLocalOnly: false,
      remoteSearchFailed: true,
    );
  }
}

/// Starts Deezer's search for [query] when `deezer.searchRanking` allows it
/// (switch, service and master on), asking only the endpoint a type [filter]
/// shows. The future never throws: an endpoint that fails or is cancelled
/// reads as no hits, and the span records Deezer's own time. (Nullable only
/// so the caller's timeout can answer null.) Null when nothing may be sent.
Future<DeezerSearchHits?>? _startDeezerSearch(
  Ref ref,
  String query,
  SearchResultType? filter,
  CancelToken cancelToken,
) {
  if (!ref
      .read(integrationPolicyProvider)
      .allows(IntegrationFeature.deezerSearchRanking)) {
    return null;
  }
  final catalog = ref.read(deezerCatalogProvider);
  final recorder = ref.read(integrationCallRecorderProvider);
  final timer = Stopwatch()..start();
  var failed = 0;
  Future<List<T>> ask<T>(
    SearchResultType type,
    Future<List<T>> Function() fetch,
  ) async {
    if (filter != null && filter != type) return <T>[];
    try {
      return await fetch();
    } on Object catch (error) {
      failed++;
      AppLogger.debug('Search: Deezer ${type.name} search failed: $error');
      return <T>[];
    }
  }

  Future<DeezerSearchHits?> run() async {
    final artists = ask(
      SearchResultType.artists,
      () => catalog.searchArtists(query, cancelToken: cancelToken),
    );
    final albums = ask(
      SearchResultType.albums,
      () => catalog.searchAlbums(query, cancelToken: cancelToken),
    );
    final tracks = ask(
      SearchResultType.songs,
      () => catalog.searchTracks(query, cancelToken: cancelToken),
    );
    final hits = DeezerSearchHits(
      artists: await artists,
      albums: await albums,
      tracks: await tracks,
    );
    if (!cancelToken.isCancelled) {
      recorder.span(kSearchDeezerSpan, <String, int>{
        'artists': hits.artists.length,
        'albums': hits.albums.length,
        'tracks': hits.tracks.length,
        'failed': failed,
      }, timer.elapsed);
    }
    return hits;
  }

  return run();
}

/// The local half of a search: artists, albums and songs from the Drift
/// cache, ranked for [query] and cut to the type [filter]. Shared by the
/// Search tab and the quick-search preview, so both rank the same way.
Future<SearchResult3> searchLocalLibrary(
  Ref ref,
  String query,
  SearchResultType? filter,
) async {
  final showRemote = ref.watch(showRemoteSearchResultsProvider);
  final local = await _searchLocal(ref, query, filter);
  return _filterResultByType(
    rankSearchResult(
      // The cache can hold remote rows (liked ones, say): hidden as well.
      showRemote ? local : _withoutRemote(local),
      query,
    ),
    filter,
  );
}

bool _isRemote(String id, bool? isExternal) =>
    isExternalCatalogSource(id: id, apiIsExternal: isExternal);

bool _hasRemote(SearchResult3 r) =>
    r.artists.any((a) => _isRemote(a.id, a.isExternal)) ||
    r.albums.any((a) => _isRemote(a.id, a.isExternal)) ||
    r.songs.any((s) => _isRemote(s.id, s.isExternal));

/// [r] without remote-catalogue items, at most [keep] of each type.
SearchResult3 _withoutRemote(SearchResult3 r, {int? keep}) => SearchResult3(
  artists: r.artists
      .where((a) => !_isRemote(a.id, a.isExternal))
      .take(keep ?? r.artists.length)
      .toList(),
  albums: r.albums
      .where((a) => !_isRemote(a.id, a.isExternal))
      .take(keep ?? r.albums.length)
      .toList(),
  songs: r.songs
      .where((s) => !_isRemote(s.id, s.isExternal))
      .take(keep ?? r.songs.length)
      .toList(),
);

/// Genres matching [query] from the local index, so they work offline; empty
/// while the Genres page is hidden or a type [filter] is active. Genre names
/// live only in the local index and show under All only.
Future<List<GenreSummary>> searchLocalGenres(
  Ref ref,
  String query,
  SearchResultType? filter,
) async => filter == null && ref.watch(showGenresPageProvider)
    ? await ref
          .read(navisDatabaseProvider)
          .libraryDao
          .searchGenres(query, limit: 5)
    : const <GenreSummary>[];

SearchResult3 _filterResultByType(
  SearchResult3 result,
  SearchResultType? filter,
) {
  switch (filter) {
    case null:
      return result;
    case SearchResultType.artists:
      return SearchResult3(artists: result.artists);
    case SearchResultType.albums:
      return SearchResult3(albums: result.albums);
    case SearchResultType.songs:
      return SearchResult3(songs: result.songs);
    case SearchResultType.playlists:
    case SearchResultType.radio:
      return const SearchResult3();
  }
}

/// Perform a local (offline) search using Drift LIKE queries.
Future<SearchResult3> _searchLocal(
  Ref ref,
  String query,
  SearchResultType? filter,
) async {
  final dao = ref.read(navisDatabaseProvider).libraryDao;

  final artistRows = filter == null || filter == SearchResultType.artists
      ? await dao.searchArtistsLocal(query, includeInitials: true)
      : <ArtistsTableData>[];

  // Albums and songs of an abbreviated artist come along only when that
  // artist is in the results; the artist scan above runs once.
  final initialsArtistIds = [
    for (final artist in artistRows)
      if (artistRelevanceTier(artist.name, query) ==
          SearchRelevanceTier.initials)
        artist.id,
  ];

  final albumRows = filter == null || filter == SearchResultType.albums
      ? await dao.searchAlbumsLocal(query, initialsArtistIds: initialsArtistIds)
      : <AlbumsTableData>[];

  final songRows = filter == null || filter == SearchResultType.songs
      ? await dao.searchSongsLocal(query, initialsArtistIds: initialsArtistIds)
      : <SongsTableData>[];

  return SearchResult3(
    artists: artistRows
        .map(
          (a) => Artist(
            id: a.id,
            name: a.name,
            albumCount: a.albumCount,
            coverArt: a.coverArt,
            starred: a.starred,
            isExternal: a.isExternal,
          ),
        )
        .toList(),
    albums: albumRows
        .map(
          (a) => Album(
            id: a.id,
            name: a.name,
            artist: a.artistName,
            artistId: a.artistId,
            songCount: a.songCount,
            year: a.year,
            coverArt: a.coverArt,
            starred: a.starred,
            isExternal: a.isExternal,
          ),
        )
        .toList(),
    songs: songRows
        .map(
          (s) => Song(
            id: s.id,
            title: s.title,
            album: s.albumName,
            albumId: s.albumId,
            artist: s.artistName,
            artistId: s.artistId,
            track: s.track,
            duration: s.duration,
            coverArt: s.coverArt,
            starred: s.starred,
            isExternal: s.isExternal,
            artists: s.artists,
          ),
        )
        .toList(),
  );
}

enum SearchResultType {
  artists,
  albums,
  songs,
  playlists,
  radio;

  /// Playlists and radio stations are matched in memory, not by `search3`.
  bool get isCollection => this == playlists || this == radio;
}

/// Saved playlists and radio stations matching the current search query.
@immutable
class SearchCollectionMatches {
  const new({
    this.playlists = const <PlaylistsTableData>[],
    this.stations = const <InternetRadioStation>[],
  });

  final List<PlaylistsTableData> playlists;
  final List<InternetRadioStation> stations;
}

/// Playlists (device and server, from the Drift cache) and radio stations
/// (device first, then server) whose name matches the query, best match first.
///
/// Matching and ranking reuse [searchRelevanceTier]. Sources are read with
/// `.value`, so a loading, reloading, failed or offline list never throws or
/// drops the rows it last had; device playlists and device stations always
/// stay searchable.
final searchCollectionMatchesProvider =
    Provider.autoDispose<SearchCollectionMatches>(
      (ref) => matchSearchCollections(ref, ref.watch(searchQueryProvider)),
    );

/// The playlists and radio stations whose name matches [rawQuery]; the body of
/// [searchCollectionMatchesProvider], shared with the quick-search preview.
SearchCollectionMatches matchSearchCollections(Ref ref, String rawQuery) {
  final query = rawQuery.trim();
  if (query.isEmpty) {
    return const SearchCollectionMatches();
  }
  return SearchCollectionMatches(
    playlists: _matchByName(
      ref.watch(playlistListProvider).value ?? const <PlaylistsTableData>[],
      (p) => p.name,
      query,
    ),
    stations: _matchByName(
      <InternetRadioStation>[
        ...?ref.watch(localRadioStationsProvider).value,
        ...?ref.watch(radioStationsProvider).value,
      ],
      (s) => s.name,
      query,
    ),
  );
}

List<T> _matchByName<T>(List<T> items, String Function(T) name, String query) {
  final tiers = <SearchRelevanceTier>[
    for (final item in items) searchRelevanceTier(name(item), query),
  ];
  final order =
      <int>[
        for (var i = 0; i < items.length; i++)
          if (tiers[i] != SearchRelevanceTier.other) i,
      ]..sort((a, b) {
        final byTier = tiers[a].index.compareTo(tiers[b].index);
        return byTier != 0 ? byTier : a.compareTo(b);
      });
  return <T>[for (final i in order) items[i]];
}
