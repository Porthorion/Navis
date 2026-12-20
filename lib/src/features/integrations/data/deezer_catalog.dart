import 'package:dio/dio.dart';

import 'package:navis/src/api/deezer_api_client.dart';
import 'package:navis/src/features/integrations/data/deezer_cache.dart';
import 'package:navis/src/features/integrations/data/integration_json_cache.dart';
import 'package:navis/src/utils/app_logger.dart';

/// Deezer artist and album data, read through the disk cache.
///
/// Each read returns the cached value while it is fresh and otherwise asks
/// Deezer and caches the answer for the [DeezerCache] lifetime of its kind:
/// artist details and related artists 7 days, an artist's albums 24 hours, an
/// album 7 days, the chart 6 hours, a Search query's results 10 minutes (in memory only). "Not
/// on Deezer" is cached too. Request errors propagate and
/// are not cached. Callers check the feature switch first; the client's
/// guard checks only the service. Reads for Home's warm-up pass
/// `background`, so the Deezer limiter serves what the user opened first.
class DeezerCatalog {
  new({required this._client, required this._cache, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  /// Albums requested per artist; enough for any discography Navis shows.
  static const artistAlbumLimit = 100;

  /// Related artists requested per artist.
  static const relatedArtistLimit = 20;

  /// Releases requested per artist for New releases: Deezer lists recent
  /// releases first, so a few cover the last month.
  static const recentAlbumLimit = 5;

  /// Chart tracks requested for Trending.
  static const chartTrackLimit = 100;

  /// Results requested per Search endpoint: more than Search shows from the
  /// server, so a popular match further down Deezer's list still ranks.
  static const searchLimit = 25;

  final DeezerApiClient _client;
  final IntegrationJsonCache _cache;
  final DateTime Function() _now;

  /// `/artist/{id}`: photo and fan count.
  Future<DeezerArtist?> artist(int artistId, {CancelToken? cancelToken}) =>
      _cached(
        namespace: DeezerCache.artistDetailsNamespace,
        key: '$artistId',
        ttl: DeezerCache.artistDetailsTtl,
        fetch: () => _client.getArtist(artistId, cancelToken: cancelToken),
        encode: (artist) => artist?.toJson(),
        decode: (json) => json is Map
            ? DeezerArtist.fromJson(Map<String, dynamic>.from(json))
            : null,
      );

  /// `/artist/{id}/related`, most related first.
  Future<List<DeezerArtist>> relatedArtists(
    int artistId, {
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) => _cached(
    namespace: DeezerCache.relatedArtistsNamespace,
    key: '$artistId',
    ttl: DeezerCache.relatedArtistsTtl,
    fetch: () => _client.getRelatedArtists(
      artistId,
      limit: relatedArtistLimit,
      cancelToken: cancelToken,
      background: background,
      retryQuota: retryQuota,
    ),
    encode: (artists) => [for (final artist in artists) artist.toJson()],
    decode: (json) => [
      if (json is List)
        for (final item in json.whereType<Map<Object?, Object?>>())
          DeezerArtist.fromJson(Map<String, dynamic>.from(item)),
    ],
  );

  /// `/artist/{id}/albums`: every release type, as Deezer orders them.
  Future<List<DeezerAlbum>> artistAlbums(
    int artistId, {
    CancelToken? cancelToken,
  }) => _cached(
    namespace: DeezerCache.artistAlbumsNamespace,
    key: '$artistId',
    ttl: DeezerCache.albumsTtl,
    fetch: () => _client.getArtistAlbums(
      artistId,
      limit: artistAlbumLimit,
      cancelToken: cancelToken,
    ),
    encode: (albums) => [for (final album in albums) album.toJson()],
    decode: (json) => [
      if (json is List)
        for (final item in json.whereType<Map<Object?, Object?>>())
          DeezerAlbum.fromJson(Map<String, dynamic>.from(item)),
    ],
  );

  /// The artist's first [recentAlbumLimit] releases (`/artist/{id}/albums`),
  /// cached 24 hours apart from the full list.
  Future<List<DeezerAlbum>> recentArtistAlbums(
    int artistId, {
    CancelToken? cancelToken,
    bool background = false,
  }) => _cached(
    namespace: DeezerCache.artistRecentAlbumsNamespace,
    key: '$artistId',
    ttl: DeezerCache.albumsTtl,
    fetch: () => _client.getArtistAlbums(
      artistId,
      limit: recentAlbumLimit,
      cancelToken: cancelToken,
      background: background,
    ),
    encode: (albums) => [for (final album in albums) album.toJson()],
    decode: (json) => [
      if (json is List)
        for (final item in json.whereType<Map<Object?, Object?>>())
          DeezerAlbum.fromJson(Map<String, dynamic>.from(item)),
    ],
  );

  /// `/track/{id}` with bpm, release date and the explicit flag, cached 30
  /// days. Null when Deezer has no such track.
  Future<DeezerTrack?> track(
    int id, {
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) => _cached(
    namespace: DeezerCache.trackNamespace,
    key: '$id',
    ttl: DeezerCache.trackTtl,
    fetch: () => _client.getTrack(
      id,
      cancelToken: cancelToken,
      background: background,
      retryQuota: retryQuota,
    ),
    encode: (track) => track?.toJson(),
    decode: (json) => json is Map
        ? DeezerTrack.fromJson(Map<String, dynamic>.from(json))
        : null,
  );

  /// `/artist/{id}/top?limit=5`: Deezer's own order, cached 24 hours.
  Future<List<DeezerTrack>> artistTopFive(
    int artistId, {
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) => _cached(
    namespace: DeezerCache.artistTopFiveNamespace,
    key: '$artistId',
    ttl: DeezerCache.topFiveTtl,
    fetch: () => _client.getArtistTopTracks(
      artistId,
      limit: 5,
      cancelToken: cancelToken,
      background: background,
      retryQuota: retryQuota,
    ),
    encode: (tracks) => [for (final track in tracks) track.toJson()],
    decode: (json) => [
      if (json is List)
        for (final item in json.whereType<Map<Object?, Object?>>())
          DeezerTrack.fromJson(Map<String, dynamic>.from(item)),
    ],
  );

  /// `/chart/0/tracks`: the [chartTrackLimit] most played tracks on Deezer
  /// in the caller's country, cached 6 hours.
  Future<List<DeezerTrack>> chartTracks({
    CancelToken? cancelToken,
    bool background = false,
  }) => _cached(
    namespace: DeezerCache.chartNamespace,
    key: '0',
    ttl: DeezerCache.chartTtl,
    fetch: () => _client.getChartTracks(
      limit: chartTrackLimit,
      cancelToken: cancelToken,
      background: background,
    ),
    encode: (tracks) => [for (final track in tracks) track.toJson()],
    decode: (json) => [
      if (json is List)
        for (final item in json.whereType<Map<Object?, Object?>>())
          DeezerTrack.fromJson(Map<String, dynamic>.from(item)),
    ],
  );

  /// `/search/track` for Search's popularity ranking, in Deezer's order.
  /// Kept in memory only (see [_searchCached]), per query ignoring case and
  /// spacing.
  Future<List<DeezerTrack>> searchTracks(
    String query, {
    int limit = searchLimit,
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) => _searchCached(
    'track',
    query,
    limit,
    () => _client.searchTracks(
      query,
      limit: limit,
      cancelToken: cancelToken,
      background: background,
      retryQuota: retryQuota,
    ),
  );

  /// `/search/artist`, like [searchTracks].
  Future<List<DeezerArtist>> searchArtists(
    String query, {
    int limit = searchLimit,
    CancelToken? cancelToken,
  }) => _searchCached(
    'artist',
    query,
    limit,
    () => _client.searchArtists(query, limit: limit, cancelToken: cancelToken),
  );

  /// `/search/album`, like [searchTracks].
  Future<List<DeezerAlbum>> searchAlbums(
    String query, {
    int limit = searchLimit,
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) => _searchCached(
    'album',
    query,
    limit,
    () => _client.searchAlbums(
      query,
      limit: limit,
      cancelToken: cancelToken,
      background: background,
      retryQuota: retryQuota,
    ),
  );

  /// What the user typed is kept in memory only, for [DeezerCache.searchTtl],
  /// to reuse a query typed back and forth. It never reaches the disk cache,
  /// which keeps its keys in plain text and outlives the session and the
  /// user's switches. The provider builds a new catalog on an account
  /// change, which drops it. Errors are not kept.
  final Map<String, ({DateTime expiresAt, List<Object?> value})> _searches = {};

  Future<List<T>> _searchCached<T>(
    String kind,
    String query,
    int limit,
    Future<List<T>> Function() fetch,
  ) async {
    final key =
        '$kind:$limit:${query.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ')}';
    final hit = _searches[key];
    if (hit != null && _now().isBefore(hit.expiresAt)) {
      return hit.value.cast<T>();
    }
    final value = await fetch();
    final now = _now();
    _searches.removeWhere((_, entry) => !now.isBefore(entry.expiresAt));
    _searches[key] = (
      expiresAt: now.add(DeezerCache.searchTtl),
      value: List<Object?>.of(value),
    );
    return value;
  }

  Future<T> _cached<T>({
    required String namespace,
    required String key,
    required Duration ttl,
    required Future<T> Function() fetch,
    required Object? Function(T value) encode,
    required T Function(Object? json) decode,
  }) async {
    final hit = await _cache.read(namespace, key);
    if (hit != null) {
      try {
        return decode(hit.value);
      } on Object catch (error) {
        AppLogger.debug('DeezerCatalog: unreadable $namespace entry: $error');
      }
    }
    final value = await fetch();
    await _cache.write(namespace, key, encode(value), ttl: ttl);
    return value;
  }
}
