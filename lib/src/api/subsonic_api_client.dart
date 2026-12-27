import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:dio/io.dart';
import 'package:navis/src/api/album_query.dart';
import 'package:navis/src/api/http_client_factory.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/music_source.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/api/sync_request_scope.dart';
import 'package:navis/src/database/source_id.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
import 'package:navis/src/api/subsonic_logging_interceptor.dart';
import 'package:navis/src/api/subsonic_retry_interceptor.dart';
import 'package:navis/src/api/retry_after.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/credential_redaction.dart';
import 'package:navis/src/utils/network_usage_meter.dart';
import 'package:uuid/uuid.dart';

/// The id an address from [SubsonicApiClient.getCoverArtUrl] is for. A profile
/// with a key names it in the fragment, which is never sent. Only a cover
/// address does: a web picture may have an `id` and a `#fragment` too.
String? coverArtIdOf(Uri uri) {
  final id = uri.queryParameters['id'];
  return id == null ||
          uri.fragment.isEmpty ||
          !uri.path.endsWith('/getCoverArt.view')
      ? id
      : Uri.decodeComponent(uri.fragment);
}

/// An id of one server profile was given to another one's client. A bug in the
/// app, not a failure of the server or the network.
class ForeignIdError extends Error {
  @override
  String toString() => 'ForeignIdError';
}

/// Typed Subsonic/OpenSubsonic API wrapper.
///
/// Raw ids exist only on the wire: every id in an answer gets [idKey], and
/// every id parameter loses it. An id of another profile is never sent: it
/// throws [ForeignIdError].
class SubsonicApiClient implements MusicSource {
  new({
    required String baseUrl,
    // The stable server address for [connectionIdentity]; a host switch
    // changes [baseUrl] only.
    String? identityUrl,
    // Every address of this server, for rebasing cover URLs minted on the
    // other one. Defaults to the transport's own base.
    this.serverUrls,
    // Called when a request fails to reach the server at all (connect error,
    // connect timeout, TLS handshake), never for HTTP statuses or slow bodies.
    this.onTransportFailure,
    required this.authConfig,
    Dio? dio,
    this.enableLogging = true,
    this.maxConnectionsPerHost,
    this._reportNetworkUsage,
    // Read per request: the stored OpenSubsonic capabilities may arrive after
    // the client is built.
    this.readSupportsSonicSimilarity,
    this.readSupportsFormPost,
    required this.idKey,
    this._readKnownIdKeys,
    this.readFeatures,
    // Told when a call turns out not to exist on this server; two calls at
    // once can both report it.
    this.onUnsupported,
  }) : connectionIdentity = sha256
           .convert(
             utf8.encode(
               jsonEncode(<String>[
                 _normalizeBaseUrl(identityUrl ?? baseUrl),
                 authConfig.username,
                 authConfig.password,
                 authConfig.authType.name,
               ]),
             ),
           )
           .toString(),
       _uuid = const Uuid(),
       _dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: _normalizeBaseUrl(baseUrl),
               connectTimeout: const Duration(seconds: 15),
               receiveTimeout: const Duration(seconds: 30),
               sendTimeout: const Duration(seconds: 15),
               headers: <String, Object>{'User-Agent': AppConstants.userAgent},
             ),
           ) {
    _configureTransport();
    _dio.options.headers['User-Agent'] = AppConstants.userAgent;
    _dio.interceptors.add(SubsonicAuthInterceptor(config: authConfig));
    if (enableLogging) {
      _dio.interceptors.add(SubsonicLoggingInterceptor());
    }
    _dio.interceptors.add(SubsonicRetryInterceptor(dio: _dio));
  }

  final Dio _dio;
  final Uuid _uuid;
  final SubsonicAuthConfig authConfig;
  final List<String>? serverUrls;
  final void Function()? onTransportFailure;

  /// Internal session key for comparing transports across connectivity-only
  /// rebuilds. Never expose it in logs or diagnostics.
  final Object? connectionIdentity;
  final bool enableLogging;
  final int? maxConnectionsPerHost;
  final NetworkUsageReporter? _reportNetworkUsage;
  final bool Function()? readSupportsSonicSimilarity;
  final bool Function()? readSupportsFormPost;

  /// The `id_key` of the profile this client talks for: empty for the first.
  final String idKey;
  final Set<String> Function()? _readKnownIdKeys;

  /// The `id_key` of every profile, removed ones too. Read at each use: a
  /// profile may be added after the client is built.
  Set<String> get knownIdKeys => _readKnownIdKeys?.call() ?? const {};

  /// [raw], an id as this server knows it, as the app holds it.
  String fullId(String raw) => joinSourceId(raw, idKey);

  /// [id] as this server knows it: without this profile's own key.
  String rawId(String id) =>
      idKey.isEmpty ? id : parseSourceId(id, {idKey}).rawId;

  final SourceFeatures Function()? readFeatures;
  final void Function(SourceCall call)? onUnsupported;

  @override
  SourceFeatures get features => readFeatures?.call() ?? const SourceFeatures();

  @override
  void close({bool force = true}) {
    _dio.close(force: force);
  }

  static String _normalizeBaseUrl(String baseUrl) => baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;

  void _configureTransport() {
    final maxConnections = maxConnectionsPerHost;
    if (maxConnections == null || maxConnections < 1) {
      return;
    }
    _dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        return createNavisHttpClient()..maxConnectionsPerHost = maxConnections;
      },
    );
  }

  @override
  Future<String> ping({CancelToken? cancelToken}) async {
    final root = await _readRoot('/rest/ping.view', cancelToken: cancelToken);
    final version = root['version'] as String?;
    if (version == null || version.isEmpty) {
      return authConfig.apiVersion;
    }
    return version;
  }

  /// What the server says it is now; the copy saved at sign-in can be old.
  Future<ServerFingerprint> serverFingerprint() async =>
      serverFingerprintFromEnvelope(await _readRoot('/rest/ping.view'));

  Future<ServerCapabilities> getOpenSubsonicExtensions({
    CancelToken? cancelToken,
  }) async {
    final root = await _readRoot(
      '/rest/getOpenSubsonicExtensions.view',
      cancelToken: cancelToken,
    );

    final extensionsRoot = root['openSubsonicExtensions'];
    // An "ok" without a list says nothing; it is not an empty list.
    if (extensionsRoot is! List && extensionsRoot is! Map) {
      throw const SubsonicUnreadableResponseException(
        'The server sent no list of extensions.',
      );
    }
    final rawExtensions = extensionsRoot is List
        ? extensionsRoot
        : _asMap(extensionsRoot)['openSubsonicExtension'];
    final extensions = _asMapList(rawExtensions)
        .map((raw) {
          final versions = raw['versions'];
          return OpenSubsonicExtension.fromJson({
            ...raw,
            'versions': versions is List
                ? versions.map((version) => version.toString()).toList()
                : <String>[],
          });
        })
        .toList(growable: false);

    return ServerCapabilities(extensions: extensions);
  }

  /// The libraries this account may see. A broken entry fails the whole call:
  /// a shorter list would read as a library that was hidden from the account.
  Future<List<MusicLibrary>> getMusicFolders({CancelToken? cancelToken}) =>
      _strictList(() async {
        final root = await _readRoot(
          '/rest/getMusicFolders.view',
          cancelToken: cancelToken,
        );
        return _snapshotList(_snapshotNode(root, 'musicFolders')['musicFolder'])
            .map((folder) {
              // A number on Navidrome, gonic and Airsonic, where 0 is a real
              // id.
              final rawId = folder['id'];
              final id = rawId is int || rawId is String ? '$rawId'.trim() : '';
              if (id.isEmpty) {
                throw const SubsonicIncompleteResponseException(
                  'A music folder has no id.',
                );
              }
              final name = '${folder['name'] ?? ''}'.trim();
              return MusicLibrary(id: id, name: name.isEmpty ? id : name);
            })
            .toList(growable: false);
      });

  /// With [libraryId] a failure is strict; see [_strictList]. Without it a
  /// "not found" stays one: the sync engine reads that as a missing method and
  /// takes `getIndexes` instead. Airsonic ignores [libraryId] here and answers
  /// with every artist.
  @override
  Future<List<Artist>> getArtists({
    CancelToken? cancelToken,
    String? libraryId,
  }) async {
    Future<List<Artist>> read() async {
      final root = await _readRoot(
        '/rest/getArtists.view',
        query: libraryId == null ? null : {'musicFolderId': libraryId},
        cancelToken: cancelToken,
      );
      final artistsNode = _snapshotNode(root, 'artists');
      final indexEntries = _snapshotList(artistsNode['index']);

      final artists = <Artist>[];
      for (final indexEntry in indexEntries) {
        artists.addAll(
          _snapshotList(indexEntry['artist']).map(Artist.fromJson),
        );
      }

      if (artists.isEmpty) {
        artists.addAll(
          _snapshotList(artistsNode['artist']).map(Artist.fromJson),
        );
      }

      return artists;
    }

    return await (libraryId == null ? read() : _strictList(read));
  }

  @override
  Future<Artist> getArtist(
    String id, {
    CancelToken? cancelToken,
    int? maxResponseBytes,
  }) async {
    final root = await _readRoot(
      '/rest/getArtist.view',
      query: {'id': id},
      cancelToken: cancelToken,
      maxResponseBytes: maxResponseBytes,
    );
    final artist = _snapshotNode(root, 'artist');
    // Standard Subsonic payloads use `album`, while Navis's model follows the
    // plural Dart field name. Normalizing here preserves artist-detail albums
    // for incremental discovery and hydration.
    return Artist.fromJson(<String, dynamic>{
      ...artist,
      'albums': _snapshotList(artist['album']),
    });
  }

  @override
  Future<Album> getAlbum(
    String id, {
    CancelToken? cancelToken,
    int? maxResponseBytes,
  }) async {
    final root = await _readRoot(
      '/rest/getAlbum.view',
      query: {'id': id},
      cancelToken: cancelToken,
      maxResponseBytes: maxResponseBytes,
    );
    final album = _snapshotNode(root, 'album');
    _requireDetailEntries(album, 'song', 'songCount');
    return Album.fromJson(<String, dynamic>{
      ...album,
      // Subsonic uses `song` for album track payloads. Normalize it so
      // Album.fromJson always receives the expected `songs` list key.
      'songs': _snapshotList(album['song']),
    });
  }

  @override
  Future<Song> getSong(String id, {CancelToken? cancelToken}) async {
    return Song.fromJson(await getSongPayload(id, cancelToken: cancelToken));
  }

  /// The raw getSong `song` object, for fields [Song] does not keep (path,
  /// bit depth, channels, BPM, comment).
  Future<Map<String, dynamic>> getSongPayload(
    String id, {
    CancelToken? cancelToken,
  }) async {
    final root = await _readRoot(
      '/rest/getSong.view',
      query: {'id': id},
      cancelToken: cancelToken,
    );
    return _asMap(root['song']);
  }

  /// The songs and folders inside [id], as the server describes them.
  Future<List<Map<String, dynamic>>> getMusicDirectoryPayload(
    String id, {
    CancelToken? cancelToken,
  }) async {
    final root = await _readRoot(
      '/rest/getMusicDirectory.view',
      query: {'id': id},
      cancelToken: cancelToken,
    );
    return _asMapList(_asMap(root['directory'])['child']);
  }

  Future<ArtistInfo> getArtistInfo2(
    String id, {
    CancelToken? cancelToken,
  }) async {
    final root = await _readRoot(
      '/rest/getArtistInfo2.view',
      query: {'id': id},
      cancelToken: cancelToken,
    );
    final json = _asMap(root['artistInfo2']);

    return ArtistInfo(
      biography: json['biography'] as String?,
      musicBrainzId: json['musicBrainzId'] as String?,
      lastFmUrl: json['lastFmUrl'] as String?,
      smallImageUrl: json['smallImageUrl'] as String?,
      mediumImageUrl: json['mediumImageUrl'] as String?,
      largeImageUrl: json['largeImageUrl'] as String?,
      similarArtists: _extractArtists(json['similarArtist']),
    );
  }

  Future<AlbumInfo> getAlbumInfo2(String id, {CancelToken? cancelToken}) async {
    final root = await _readRoot(
      '/rest/getAlbumInfo2.view',
      query: {'id': id},
      cancelToken: cancelToken,
    );
    return AlbumInfo.fromJson(_asMap(root['albumInfo2']));
  }

  /// Keeps a "not found" on the first page as one: the sync engine reads it as
  /// a missing method and takes another way to the catalog. Later pages are
  /// strict, as the method has answered by then. So is all of [getAlbums].
  Future<List<Album>> getAlbumList2({
    required String type,
    int size = 20,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    Future<List<Album>> read() => _readAlbumList({
      'type': type,
      'size': size,
      'offset': offset,
    }, cancelToken);
    return await (offset == 0 ? read() : _strictList(read));
  }

  /// For a library id it does not know, gonic and Airsonic answer with an empty
  /// list, not an error; the other calls that take one do the same, except
  /// [getArtists] on Airsonic, which ignores it.
  @override
  Future<List<Album>> getAlbums(
    AlbumQuery query, {
    int size = 20,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    _checkPageSize(size);
    final libraryId = query.libraryId;
    return await _strictList(
      () => _readAlbumList({
        ...switch (query) {
          AlbumsByName() => {'type': 'alphabeticalByName'},
          AlbumsByArtist() => {'type': 'alphabeticalByArtist'},
          NewestAlbums() => {'type': 'newest'},
          // A from-year above the to-year asks for the newest first.
          AlbumsByYearDescending() => {
            'type': 'byYear',
            'fromYear': 9999,
            'toYear': 0,
          },
          FrequentAlbums() => {'type': 'frequent'},
          RandomAlbums() => {'type': 'random'},
          AlbumsByGenre(:final genre) => {'type': 'byGenre', 'genre': genre},
          AlbumsByYears(:final from, :final to) => {
            'type': 'byYear',
            'fromYear': from,
            'toYear': to,
          },
        },
        'size': size,
        'offset': offset,
        'musicFolderId': ?libraryId,
      }, cancelToken),
    );
  }

  Future<List<Album>> _readAlbumList(
    Map<String, dynamic> query,
    CancelToken? cancelToken,
  ) async {
    final root = await _readRoot(
      '/rest/getAlbumList2.view',
      query: query,
      cancelToken: cancelToken,
    );
    return _snapshotList(_snapshotNode(root, 'albumList2')['album'])
        .map(Album.fromJson)
        .toList(growable: false);
  }

  /// A genre with a blank name is left out: nothing could open it.
  @override
  Future<List<Genre>> getGenres({CancelToken? cancelToken}) async {
    _checkSupport(features.genres, SourceCall.genres);
    return await _learningUnsupported(
      SourceCall.genres,
      cancelToken,
      () => _strictList(() async {
        final root = await _readRoot(
          '/rest/getGenres.view',
          cancelToken: cancelToken,
        );
        final genres = _snapshotList(_snapshotNode(root, 'genres')['genre']);
        if (genres.any((genre) => genre['value'] == null)) {
          throw const SubsonicIncompleteResponseException(
            'A genre has no name field.',
          );
        }
        return [
          for (final genre in genres)
            if ('${genre['value']}'.trim().isNotEmpty)
              Genre(
                name: '${genre['value']}',
                songCount: _toInt(genre['songCount']),
                albumCount: _toInt(genre['albumCount']),
              ),
        ];
      }),
    );
  }

  @override
  Future<List<Song>> getSongsByGenre(
    String genre, {
    int size = 20,
    int offset = 0,
    String? libraryId,
    CancelToken? cancelToken,
  }) async {
    _checkSupport(features.genres, SourceCall.songsByGenre);
    _checkPageSize(size);
    return await _strictList(() async {
      final root = await _readRoot(
        '/rest/getSongsByGenre.view',
        query: {
          'genre': genre,
          'count': size,
          'offset': offset,
          'musicFolderId': ?libraryId,
        },
        cancelToken: cancelToken,
      );
      return _snapshotList(_snapshotNode(root, 'songsByGenre')['song'])
          .map(Song.fromJson)
          .toList(growable: false);
    });
  }

  Future<Indexes> getIndexes({
    DateTime? ifModifiedSince,
    CancelToken? cancelToken,
    bool disableRetry = false,
  }) async {
    final query = <String, dynamic>{
      if (ifModifiedSince != null)
        'ifModifiedSince': ifModifiedSince.toUtc().millisecondsSinceEpoch,
    };
    final root = await _readRoot(
      '/rest/getIndexes.view',
      query: query.isEmpty ? null : query,
      cancelToken: cancelToken,
      disableRetry: disableRetry,
    );
    final indexesRoot = _asMap(root['indexes']);
    final normalized = <String, dynamic>{
      ...indexesRoot,
      'index': _asMapList(indexesRoot['index']),
      'shortcut': _asMapList(indexesRoot['shortcut']),
      'child': _asMapList(indexesRoot['child']),
    };
    return Indexes.fromJson(normalized);
  }

  @override
  Future<List<Song>> getRandomSongs({
    int size = 20,
    CancelToken? cancelToken,
    String? genre,
    int? fromYear,
    int? toYear,
    String? libraryId,
  }) async {
    _checkPageSize(size);
    return await _strictList(() async {
      final root = await _readRoot(
        '/rest/getRandomSongs.view',
        query: {
          'size': size,
          'genre': ?genre,
          'fromYear': ?fromYear,
          'toYear': ?toYear,
          'musicFolderId': ?libraryId,
        },
        cancelToken: cancelToken,
      );
      return _snapshotList(_snapshotNode(root, 'randomSongs')['song'])
          .map(Song.fromJson)
          .toList(growable: false);
    });
  }

  Future<StarredContent> getStarred2({
    CancelToken? cancelToken,
    String? libraryId,
  }) => _strictList(() async {
    final root = await _readRoot(
      '/rest/getStarred2.view',
      query: libraryId == null ? null : {'musicFolderId': libraryId},
      cancelToken: cancelToken,
    );
    final starred = _snapshotNode(root, 'starred2');
    return StarredContent(
      albums: _snapshotList(starred['album'])
          .map(Album.fromJson)
          .toList(growable: false),
      artists: _snapshotList(starred['artist'])
          .map(Artist.fromJson)
          .toList(growable: false),
      songs: _snapshotList(starred['song'])
          .map(Song.fromJson)
          .toList(growable: false),
    );
  });

  /// OpenSubsonic scan status. Servers without the endpoint report it through
  /// the typed [SubsonicApiException] path, so callers can treat unsupported
  /// scan status as a capability result rather than a sync failure.
  Future<ScanStatus> getScanStatus({CancelToken? cancelToken}) async {
    final root = await _readRoot(
      '/rest/getScanStatus.view',
      cancelToken: cancelToken,
    );
    final node = _asMap(root['scanStatus']);
    return ScanStatus.fromJson(node);
  }

  /// Returns songs from Navidrome's optional `getInstantMix` endpoint.
  Future<List<Song>> getInstantMix(
    String seedSongId, {
    int count = 50,
    CancelToken? cancelToken,
  }) async {
    final root = await _readRoot(
      '/rest/getInstantMix.view',
      query: {'id': seedSongId, 'count': count},
      cancelToken: cancelToken,
    );
    return _asMapList(_asMap(root['instantMix'])['song'])
        .map(Song.fromJson)
        .toList(growable: false);
  }

  /// OpenSubsonic `sonicSimilarity` (AudioMuse plugin): audio-analysis matches
  /// for [seedSongId], in server order. 404 when no plugin is loaded.
  Future<List<Song>> getSonicSimilarTracks(
    String seedSongId, {
    int count = 50,
    CancelToken? cancelToken,
  }) async {
    final root = await _readRoot(
      '/rest/getSonicSimilarTracks.view',
      query: {'id': seedSongId, 'count': count},
      cancelToken: cancelToken,
    );
    // A malformed match is skipped, not fatal, and the seed itself is never
    // returned as its own neighbour.
    final songs = <Song>[];
    for (final match in _asMapList(root['sonicMatch'])) {
      try {
        final song = Song.fromJson(_asMap(match['entry']));
        if (song.id != seedSongId) songs.add(song);
      } on Object catch (error) {
        AppLogger.debug('sonicSimilarity: skipped a malformed match: $error');
      }
    }
    return songs;
  }

  /// Generic server similarity without endpoint fallback. A caller can
  /// distinguish an unsupported endpoint from an empty or unindexed seed.
  ///
  /// When the server advertises `sonicSimilarity` it asks that first and falls
  /// back silently here on any error or an empty result. Every song-seeded
  /// similar call routes through this method.
  Future<List<Song>> getSimilarSongs2(
    String seedSongId, {
    int count = 50,
    CancelToken? cancelToken,
  }) async {
    if (readSupportsSonicSimilarity?.call() ?? false) {
      try {
        final sonic = await getSonicSimilarTracks(
          seedSongId,
          count: count,
          cancelToken: cancelToken,
        );
        if (sonic.isNotEmpty) return sonic;
      } on Object catch (error) {
        if (cancelToken?.isCancelled ?? false) rethrow;
        AppLogger.debug('sonicSimilarity unavailable, using generic: $error');
      }
    }
    final root = await _readRoot(
      '/rest/getSimilarSongs2.view',
      query: {'id': seedSongId, 'count': count},
      cancelToken: cancelToken,
    );
    return _asMapList(_asMap(root['similarSongs2'])['song'])
        .map(Song.fromJson)
        .toList(growable: false);
  }

  /// The original Subsonic similarity endpoint. Some compatible servers
  /// implement this endpoint but do not implement `getSimilarSongs2`.
  Future<List<Song>> getLegacySimilarSongs(
    String seedSongId, {
    int count = 50,
    CancelToken? cancelToken,
  }) async {
    final root = await _readRoot(
      '/rest/getSimilarSongs.view',
      query: {'id': seedSongId, 'count': count},
      cancelToken: cancelToken,
    );
    return _asMapList(_asMap(root['similarSongs'])['song'])
        .map(Song.fromJson)
        .toList(growable: false);
  }

  /// Returns songs similar to [seedSongId] using `getSimilarSongs2`.
  ///
  /// Falls back to the original standard endpoint before Navidrome's
  /// `getInstantMix` when an endpoint is unsupported.
  Future<List<Song>> getSimilarSongs(
    String seedSongId, {
    int count = 50,
    CancelToken? cancelToken,
  }) async {
    try {
      return await getSimilarSongs2(
        seedSongId,
        count: count,
        cancelToken: cancelToken,
      );
    } on SubsonicNotFoundException {
      try {
        return await getLegacySimilarSongs(
          seedSongId,
          count: count,
          cancelToken: cancelToken,
        );
      } on SubsonicNotFoundException {
        return await getInstantMix(
          seedSongId,
          count: count,
          cancelToken: cancelToken,
        );
      }
    }
  }

  Future<SearchResult3> search3({
    required String query,
    int artistCount = 20,
    int albumCount = 20,
    int songCount = 20,
    int artistOffset = 0,
    int albumOffset = 0,
    int songOffset = 0,
    CancelToken? cancelToken,
  }) => _strictList(() async {
    final root = await _readSearch3({
      'query': query,
      'artistCount': artistCount,
      'albumCount': albumCount,
      'songCount': songCount,
      'artistOffset': artistOffset,
      'albumOffset': albumOffset,
      'songOffset': songOffset,
    }, cancelToken);

    final result = _asMap(root['searchResult3']);
    return SearchResult3(
      artists: _asMapList(result['artist'])
          .map(Artist.fromJson)
          .toList(growable: false),
      albums: _asMapList(result['album'])
          .map(Album.fromJson)
          .toList(growable: false),
      songs: _asMapList(result['song'])
          .map(Song.fromJson)
          .toList(growable: false),
    );
  });

  /// [search3] read strictly: a broken answer fails instead of reading as no
  /// matches.
  @override
  Future<SearchResult3> search(
    String query, {
    int artistCount = 20,
    int albumCount = 20,
    int songCount = 20,
    int artistOffset = 0,
    int albumOffset = 0,
    int songOffset = 0,
    String? libraryId,
    CancelToken? cancelToken,
  }) => _strictList(() async {
    final root = await _readSearch3({
      'query': query,
      'artistCount': artistCount,
      'albumCount': albumCount,
      'songCount': songCount,
      'artistOffset': artistOffset,
      'albumOffset': albumOffset,
      'songOffset': songOffset,
      'musicFolderId': ?libraryId,
    }, cancelToken);
    final result = _snapshotNode(root, 'searchResult3');
    return SearchResult3(
      artists: _snapshotList(result['artist'])
          .map(Artist.fromJson)
          .toList(growable: false),
      albums: _snapshotList(result['album'])
          .map(Album.fromJson)
          .toList(growable: false),
      songs: _snapshotList(result['song'])
          .map(Song.fromJson)
          .toList(growable: false),
    );
  });

  /// One page of all songs. Some servers (Airsonic-Advanced) answer an empty
  /// query with nothing, so an empty first page does not mean "no music".
  @override
  Future<List<Song>> getAllSongsPage({
    required int size,
    int offset = 0,
    String? libraryId,
    CancelToken? cancelToken,
  }) async {
    _checkSupport(features.allSongs, SourceCall.allSongs);
    final result = await search(
      '',
      artistCount: 0,
      albumCount: 0,
      songCount: size,
      songOffset: offset,
      libraryId: libraryId,
      cancelToken: cancelToken,
    );
    return result.songs;
  }

  Future<Map<String, dynamic>> _readSearch3(
    Map<String, dynamic> query,
    CancelToken? cancelToken,
  ) => _readRoot('/rest/search3.view', query: query, cancelToken: cancelToken);

  @override
  Future<List<Playlist>> getPlaylists({CancelToken? cancelToken}) =>
      _strictList(() async {
        final root = await _readRoot(
          '/rest/getPlaylists.view',
          cancelToken: cancelToken,
        );
        return _snapshotList(_snapshotNode(root, 'playlists')['playlist'])
            .map(Playlist.fromJson)
            .toList(growable: false);
      });

  @override
  Future<Playlist> getPlaylist(
    String id, {
    CancelToken? cancelToken,
    int? maxResponseBytes,
  }) async {
    final root = await _readRoot(
      '/rest/getPlaylist.view',
      query: {'id': id},
      cancelToken: cancelToken,
      maxResponseBytes: maxResponseBytes,
    );
    final playlist = _snapshotNode(root, 'playlist');
    _requireDetailEntries(playlist, 'entry', 'songCount');
    return Playlist.fromJson(<String, dynamic>{
      ...playlist,
      'entries': _snapshotList(playlist['entry']),
    });
  }

  /// Sends a whole song list with `createPlaylist`. A list that makes the URL
  /// long goes in a POST body when the server takes one: proxies refuse long
  /// request lines (nginx and Apache by default above 8 KB, IIS above 2 KB).
  /// A refused POST (a redirect, a proxy that only passes GET) is tried once
  /// as the GET. Throws [SubsonicRequestTooLongException] when that is refused.
  Future<Map<String, dynamic>> _sendPlaylistSongs(
    Map<String, dynamic> params, {
    CancelToken? cancelToken,
  }) async {
    // Measured as sent: without the keys.
    final long = Uri(queryParameters: _rawIds(params)).query.length > 1800;
    Future<Map<String, dynamic>> send({required bool formPost}) => _readRoot(
      '/rest/createPlaylist.view',
      query: params,
      cancelToken: cancelToken,
      disableRetry: true,
      formPost: formPost,
      refusalMeansTooLong: long,
    );
    if (long && (readSupportsFormPost?.call() ?? false)) {
      try {
        return await send(formPost: true);
      } on SubsonicRequestTooLongException {
        // Nothing was applied.
      }
    }
    return await send(formPost: false);
  }

  @override
  Future<Playlist> createPlaylist(
    String name, {
    List<String> songIds = const <String>[],
    CancelToken? cancelToken,
  }) async {
    final root = await _sendPlaylistSongs({
      'name': name,
      if (songIds.isNotEmpty) 'songId': songIds,
    }, cancelToken: cancelToken);

    final playlist = _asMap(root['playlist']);
    if (playlist.isNotEmpty) {
      return Playlist.fromJson(<String, dynamic>{
        ...playlist,
        'entries': _asMapList(playlist['entry']),
      });
    }

    return Playlist(id: 'created', name: name, entries: const <Song>[]);
  }

  Future<Playlist> updatePlaylist({
    required String id,
    String? name,
    String? comment,
    bool? isPublic,
    List<String> songIdsToAdd = const <String>[],
    List<int> songIndexesToRemove = const <int>[],
    CancelToken? cancelToken,
  }) async {
    final root = await _readRoot(
      '/rest/updatePlaylist.view',
      query: {
        'playlistId': id,
        'name': ?name,
        'comment': ?comment,
        'public': ?isPublic,
        if (songIdsToAdd.isNotEmpty) 'songIdToAdd': songIdsToAdd,
        if (songIndexesToRemove.isNotEmpty)
          'songIndexToRemove': songIndexesToRemove,
      },
      cancelToken: cancelToken,
    );

    final playlist = _asMap(root['playlist']);
    if (playlist.isNotEmpty) {
      return Playlist.fromJson(<String, dynamic>{
        ...playlist,
        'entries': _asMapList(playlist['entry']),
      });
    }

    return Playlist(id: id, name: name ?? 'playlist', entries: const <Song>[]);
  }

  /// Atomically replace all songs in an existing playlist via
  /// `createPlaylist.view?playlistId=…&songId=…`.
  ///
  /// Unlike the two-step remove-all + re-add through `updatePlaylist`,
  /// this is a single API call, so the playlist is never left empty on
  /// the server if the network drops.
  @override
  Future<void> replacePlaylistSongs({
    required String playlistId,
    required List<String> songIds,
    CancelToken? cancelToken,
  }) async {
    await _sendPlaylistSongs({
      'playlistId': playlistId,
      if (songIds.isNotEmpty) 'songId': songIds,
    }, cancelToken: cancelToken);
  }

  @override
  Future<void> deletePlaylist(String id, {CancelToken? cancelToken}) async {
    await _readRoot(
      '/rest/deletePlaylist.view',
      query: {'id': id},
      cancelToken: cancelToken,
    );
  }

  /// [estimateContentLength] asks the server to send an estimated
  /// Content-Length for a transcoded stream. The estimate is larger than what
  /// the server delivers, so a strict HTTP client fails the transfer: never use
  /// it for downloads (only the diagnostics finite-stream fixture does).
  /// [timeOffsetSeconds] starts a transcode at that second (Navidrome
  /// `timeOffset`); the stream then reports time from 0 and has no length, so
  /// it is never combined with [estimateContentLength].
  /// [apiKey] signs the URL with the OpenSubsonic API key alone (no `u`/`t`/`s`).
  Uri streamUrl({
    required String id,
    int? maxBitRate,
    String? format,
    bool estimateContentLength = false,
    int? timeOffsetSeconds,
    String? apiKey,
  }) {
    final query = _mediaAuthQuery(apiKey)
      ..['id'] = id
      ..addAll({
        if (maxBitRate != null) 'maxBitRate': '$maxBitRate',
        'format': ?format,
        if (estimateContentLength) 'estimateContentLength': 'true',
        if (timeOffsetSeconds != null && timeOffsetSeconds > 0)
          'timeOffset': '$timeOffsetSeconds',
      });
    return _buildMediaUri('/rest/stream.view', query);
  }

  // An empty key would sign nothing; fall back to token auth.
  Map<String, String> _mediaAuthQuery(String? apiKey) =>
      apiKey == null || apiKey.isEmpty
      ? buildSubsonicAuthQuery(authConfig, _uuid)
      : buildSubsonicApiKeyQuery(apiKey, authConfig.apiVersion);

  Uri downloadUrl({required String id}) {
    final query = buildSubsonicAuthQuery(authConfig, _uuid)..['id'] = id;
    return _buildMediaUri('/rest/download.view', query);
  }

  Uri getCoverArtUrl({required String id, int? size, String? apiKey}) {
    final query = _mediaAuthQuery(apiKey)
      ..['id'] = id
      ..addAll({if (size != null) 'size': '$size'});
    final uri = _buildMediaUri('/rest/getCoverArt.view', query);
    return idKey.isEmpty ? uri : uri.replace(fragment: Uri.encodeComponent(id));
  }

  /// Signs only this server's cover endpoint with the current credentials. A
  /// URI minted on any of the server's addresses is rebased onto the active
  /// one.
  Uri authenticateCoverArtUri(Uri uri) {
    // Every cover address has one; `origin` throws for a file or data URI.
    if ((uri.queryParameters['id'] ?? '').isEmpty) return uri;
    final isOwn = (serverUrls ?? [_dio.options.baseUrl]).any((url) {
      final base = Uri.parse(_normalizeBaseUrl(url));
      return uri.origin == base.origin &&
          uri.path ==
              '${base.path}/rest/getCoverArt.view'.replaceAll('//', '/');
    });
    if (!isOwn) return uri;
    final id = coverArtIdOf(uri);
    if (id == null || id.isEmpty) return uri;
    // Two accounts on one server share origin and path.
    if (parseSourceId(id, {...knownIdKeys, idKey}).idKey != idKey) return uri;
    final signed = getCoverArtUrl(
      id: id,
      size: int.tryParse(uri.queryParameters['size'] ?? ''),
    );
    return signed.replace(
      queryParameters: {
        ...credentialFreeUri(uri).queryParametersAll,
        ...signed.queryParametersAll,
      },
    );
  }

  @override
  Future<LyricsList> getLyricsBySongId(
    String id, {
    CancelToken? cancelToken,
  }) async {
    _checkSupport(features.lyricsById, SourceCall.lyricsById);
    final root = await _readRoot(
      '/rest/getLyricsBySongId.view',
      query: {'id': id},
      cancelToken: cancelToken,
    );
    return LyricsList.fromJson(_asMap(root['lyricsList']));
  }

  @override
  Future<LyricsList> getLyrics({
    String? artist,
    String? title,
    CancelToken? cancelToken,
  }) async {
    final root = await _readRoot(
      '/rest/getLyrics.view',
      query: {'artist': ?artist, 'title': ?title},
      cancelToken: cancelToken,
    );

    final lyricsRoot = _asMap(root['lyrics']);
    if (lyricsRoot.isNotEmpty) {
      return LyricsList(
        value: lyricsRoot['value'] as String?,
        structuredLyrics: const <StructuredLyrics>[],
      );
    }

    return LyricsList.fromJson(_asMap(root['lyricsList']));
  }

  static String _starIdParameter(String itemType) => switch (itemType) {
    'song' => 'id',
    'album' => 'albumId',
    'artist' => 'artistId',
    _ => throw ArgumentError.value(itemType, 'itemType'),
  };

  Future<void> star(
    String id, {
    String itemType = 'song',
    CancelToken? cancelToken,
  }) async {
    await _readRoot(
      '/rest/star.view',
      query: {_starIdParameter(itemType): id},
      cancelToken: cancelToken,
    );
  }

  Future<void> unstar(
    String id, {
    String itemType = 'song',
    CancelToken? cancelToken,
  }) async {
    await _readRoot(
      '/rest/unstar.view',
      query: {_starIdParameter(itemType): id},
      cancelToken: cancelToken,
    );
  }

  /// Creates a public URL for sharing a media item.
  ///
  Future<void> setRating(
    String id,
    int rating, {
    CancelToken? cancelToken,
  }) async {
    await _readRoot(
      '/rest/setRating.view',
      query: {'id': id, 'rating': rating},
      cancelToken: cancelToken,
    );
  }

  Future<void> scrobble(
    String id, {
    bool submission = false,
    DateTime? time,
    CancelToken? cancelToken,
  }) async {
    await _readRoot(
      '/rest/scrobble.view',
      query: {
        'id': id,
        'submission': submission,
        if (time != null) 'time': time.millisecondsSinceEpoch,
      },
      cancelToken: cancelToken,
    );
  }

  Future<bool> getUserIsAdmin(String username) async {
    final root = await _readRoot(
      '/rest/getUser.view',
      query: {'username': username},
    );
    return _asMap(root['user'])['adminRole'] == true;
  }

  Future<void> createInternetRadioStation({
    required String name,
    required String streamUrl,
    String? homepageUrl,
  }) async {
    await _readRoot(
      '/rest/createInternetRadioStation.view',
      query: {
        'name': name,
        'streamUrl': streamUrl,
        'homepageUrl': ?homepageUrl,
      },
      disableRetry: true,
    );
  }

  Future<void> updateInternetRadioStation({
    required String id,
    required String name,
    required String streamUrl,
    String? homepageUrl,
  }) async {
    await _readRoot(
      '/rest/updateInternetRadioStation.view',
      query: {
        'id': id,
        'name': name,
        'streamUrl': streamUrl,
        'homepageUrl': homepageUrl ?? '',
      },
    );
  }

  Future<void> deleteInternetRadioStation(String id) async {
    await _readRoot('/rest/deleteInternetRadioStation.view', query: {'id': id});
  }

  Future<List<InternetRadioStation>> getInternetRadioStations({
    CancelToken? cancelToken,
  }) async {
    final root = await _readRoot(
      '/rest/getInternetRadioStations.view',
      cancelToken: cancelToken,
    );
    return _asMapList(
          _asMap(root['internetRadioStations'])['internetRadioStation'],
        )
        .map((json) {
          final id = (json['id'] as String?)?.trim();
          final name = (json['name'] as String?)?.trim();
          final streamUrl =
              (json['streamUrl'] as String?)?.trim() ??
              (json['url'] as String?)?.trim();
          if (id == null ||
              id.isEmpty ||
              name == null ||
              name.isEmpty ||
              streamUrl == null ||
              streamUrl.isEmpty) {
            return null;
          }
          return InternetRadioStation(
            id: id,
            name: name,
            streamUrl: streamUrl,
            homePageUrl: (json['homePageUrl'] as String?)?.trim(),
          );
        })
        .whereType<InternetRadioStation>()
        .toList(growable: false);
  }

  // The [MusicSource] names for calls above.

  @override
  Future<List<MusicLibrary>> getLibraries({CancelToken? cancelToken}) async {
    _checkSupport(features.libraries, SourceCall.libraries);
    return await _learningUnsupported(
      SourceCall.libraries,
      cancelToken,
      () => getMusicFolders(cancelToken: cancelToken),
    );
  }

  @override
  Future<StarredContent> getFavourites({
    String? libraryId,
    CancelToken? cancelToken,
  }) => getStarred2(libraryId: libraryId, cancelToken: cancelToken);

  @override
  Future<void> setFavourite(
    String id,
    ItemKind kind,
    bool on, {
    CancelToken? cancelToken,
  }) => on
      ? star(id, itemType: kind.name, cancelToken: cancelToken)
      : unstar(id, itemType: kind.name, cancelToken: cancelToken);

  @override
  Future<void> rate(
    String id,
    ItemKind kind,
    int stars, {
    CancelToken? cancelToken,
  }) async {
    RangeError.checkValueInInterval(stars, 0, 5, 'stars');
    // Airsonic-Advanced rates an unrelated song when given an album id, so
    // here "unknown" is not asked.
    if (kind == ItemKind.album && features.albumRatings != Support.yes) {
      throw const SourceUnsupportedException(SourceCall.albumRating);
    }
    await setRating(id, stars, cancelToken: cancelToken);
  }

  @override
  Future<List<Song>> getSimilar(
    String id, {
    int count = 50,
    CancelToken? cancelToken,
  }) async {
    _checkSupport(features.similarSongs, SourceCall.similarSongs);
    return await getSimilarSongs(id, count: count, cancelToken: cancelToken);
  }

  @override
  Future<ArtistInfo> getArtistInfo(String id, {CancelToken? cancelToken}) =>
      getArtistInfo2(id, cancelToken: cancelToken);

  @override
  Future<AlbumInfo> getAlbumInfo(String id, {CancelToken? cancelToken}) =>
      getAlbumInfo2(id, cancelToken: cancelToken);

  @override
  Future<void> renamePlaylist(
    String id,
    String name, {
    CancelToken? cancelToken,
  }) => updatePlaylist(id: id, name: name, cancelToken: cancelToken);

  @override
  Future<void> addToPlaylist(
    String id,
    List<String> songIds, {
    CancelToken? cancelToken,
  }) => updatePlaylist(id: id, songIdsToAdd: songIds, cancelToken: cancelToken);

  @override
  Future<void> removeFromPlaylist(
    String id,
    List<int> indexes, {
    CancelToken? cancelToken,
  }) => updatePlaylist(
    id: id,
    songIndexesToRemove: indexes,
    cancelToken: cancelToken,
  );

  @override
  Future<void> reportPlayback(
    String id,
    PlaybackEvent event, {
    DateTime? at,
    CancelToken? cancelToken,
  }) => scrobble(
    id,
    submission: event == PlaybackEvent.played,
    time: at,
    cancelToken: cancelToken,
  );

  @override
  Future<Uri> streamUri(
    String id, {
    int? maxBitRate,
    String? format,
    int? offsetSeconds,
  }) async => streamUrl(
    id: id,
    maxBitRate: maxBitRate,
    format: format,
    timeOffsetSeconds: offsetSeconds,
  );

  @override
  Future<Uri> originalUri(String id) async => downloadUrl(id: id);

  @override
  Uri artworkUri(String artKey, {int? size}) =>
      getCoverArtUrl(id: artKey, size: size);

  @override
  Map<String, String> get mediaHeaders => const {};

  static void _checkSupport(Support support, SourceCall call) {
    if (support == Support.no) throw SourceUnsupportedException(call);
  }

  /// For a call that names no id or library, a refusal can mean that the
  /// server does not have the method: a bare 404, a 501, or code 70 (gonic's
  /// "view not found"). A server that is away answers alike, so it is believed
  /// only when a ping works and the same call is then refused again. Inside a
  /// sync nothing is asked: the run's request limits would stop it.
  Future<T> _learningUnsupported<T>(
    SourceCall call,
    CancelToken? cancelToken,
    Future<T> Function() read,
  ) async {
    bool refused(SubsonicApiException error) =>
        const {70, 404, 501}.contains(error.code);
    try {
      return await read();
    } on SubsonicApiException catch (error, stackTrace) {
      if (!refused(error) ||
          SyncRequestScope.current != null ||
          (cancelToken?.isCancelled ?? false)) {
        rethrow;
      }
      try {
        await ping(cancelToken: cancelToken);
      } on Object {
        Error.throwWithStackTrace(error, stackTrace);
      }
    }
    try {
      return await read();
    } on SubsonicApiException catch (error) {
      if (!refused(error)) rethrow;
      onUnsupported?.call(call);
      throw SourceUnsupportedException(call);
    }
  }

  /// With [formPost] the whole [query] goes in the body, so a server that does
  /// not read it misses a required parameter instead of getting an empty list;
  /// the auth interceptor still signs the URL.
  Future<Map<String, dynamic>> _readRoot(
    String path, {
    Map<String, dynamic>? query,
    CancelToken? cancelToken,
    bool disableRetry = false,
    bool formPost = false,
    bool refusalMeansTooLong = false,
    int? maxResponseBytes,
  }) async {
    final sent = query == null ? null : _rawIds(query);
    final scope = SyncRequestScope.current;
    final endpoint = syncEndpointForPath(path, query);
    var attempt = scope?.beginTransport(endpoint);
    // Decoded bytes as they arrive. Navidrome gzips JSON without a
    // Content-Length, and re-encoding the parsed body to count it cost two
    // full JSON encodes of every large page on the UI isolate.
    var receivedBytes = 0;
    // A byte limit needs a token to stop the download with.
    final token =
        cancelToken ??
        (maxResponseBytes == null && scope == null ? null : CancelToken());
    try {
      final response = await _dio.request<Map<String, dynamic>>(
        path,
        data: formPost ? sent : null,
        queryParameters: formPost ? null : sent,
        cancelToken: token,
        options: Options(
          method: formPost ? 'POST' : 'GET',
          contentType: formPost ? Headers.formUrlEncodedContentType : null,
          // dart:io repeats a redirected POST as a GET without its body.
          followRedirects: !formPost,
          extra: <String, Object?>{
            if (disableRetry) 'navisDisableRetry': true,
            if (scope != null)
              'navisBeforeSyncRetry': (int previousBytes) {
                attempt?.observe(previousBytes);
                attempt?.finish(succeeded: false);
                attempt = scope.beginTransport(endpoint, retryOf: attempt);
              },
          },
        ),
        onReceiveProgress: (received, total) {
          receivedBytes = received;
          if (maxResponseBytes == null && scope == null) return;
          try {
            attempt?.observe(received);
          } on SubsonicSyncLimitException catch (stop) {
            token?.cancel(stop);
            return;
          }
          // Dio calls this outside the request's future, so a throw here is
          // uncaught: the cancel reason is what fails the request.
          final observed = total > received ? total : received;
          if (maxResponseBytes != null && observed > maxResponseBytes) {
            token?.cancel(
              SubsonicResponseBudgetExceededException(
                maxBytes: maxResponseBytes,
                observedBytes: observed,
              ),
            );
          }
        },
      );
      final bytes = _responseBodyBytes(response, receivedBytes: receivedBytes);
      attempt?.observe(bytes);
      if (maxResponseBytes != null && bytes > maxResponseBytes) {
        throw SubsonicResponseBudgetExceededException(
          maxBytes: maxResponseBytes,
          observedBytes: bytes,
        );
      }
      _recordUsageForResponse(path, bytes);
      final payload = _asMap(response.data);
      final root = _extractRoot(payload);
      if (idKey.isNotEmpty) _addIdKey(root);
      attempt?.finish(succeeded: true);
      return root;
    } on SubsonicResponseBudgetExceededException {
      rethrow;
    } on DioException catch (err) {
      final nested = err.error;
      final failedData = err.response?.data;
      if (failedData != null) {
        attempt?.observe(utf8.encode(jsonEncode(failedData)).length);
      }
      if (err.type == DioExceptionType.connectionError ||
          err.type == DioExceptionType.connectionTimeout ||
          err.error is HandshakeException) {
        onTransportFailure?.call();
      }
      if (nested is SubsonicSyncLimitException) throw nested;
      if (scope?.stopped case final SubsonicSyncLimitException stopped) {
        throw stopped;
      }
      if (nested is SubsonicResponseBudgetExceededException) {
        throw nested;
      }
      if (err.type == DioExceptionType.cancel &&
          err.error is SubsonicResponseBudgetExceededException) {
        throw err.error! as SubsonicResponseBudgetExceededException;
      }
      // Which 4xx a long URL gets depends on the proxy (414, 400, 404, 431). A
      // Subsonic answer means the request did arrive.
      // 501 to the form POST: the method is not taken, so nothing was applied.
      final status = err.response?.statusCode ?? 0;
      if (refusalMeansTooLong &&
          (status >= 300 && status < 500 ||
              formPost && status == HttpStatus.notImplemented) &&
          status != HttpStatus.unauthorized &&
          status != HttpStatus.tooManyRequests &&
          !(failedData is Map && failedData.containsKey('subsonic-response'))) {
        throw const SubsonicRequestTooLongException();
      }
      throw _mapDioException(err);
    } finally {
      // Idempotent: a successful envelope or earlier retry is already closed.
      attempt?.finish(succeeded: false);
    }
  }

  static const _answerIdFields = [
    'id',
    'parent',
    'albumId',
    'artistId',
    'coverArt',
  ];

  static const _idParameters = {
    'id',
    'albumId',
    'artistId',
    'playlistId',
    'songId',
    'songIdToAdd',
  };

  /// Changes [node], a freshly decoded answer, in place.
  void _addIdKey(Object? node) {
    if (node is List) return node.forEach(_addIdKey);
    if (node is! Map) return;
    for (final field in _answerIdFields) {
      final value = node[field];
      if (value is int || value is String && value.isNotEmpty) {
        node[field] = fullId('$value');
      }
    }
    for (final MapEntry(:key, :value) in node.entries) {
      // Library ids go back as `musicFolderId`, which is sent as it is.
      if (key != 'musicFolders') _addIdKey(value);
    }
  }

  /// [query] as this server reads it. A new map for a profile with a key.
  /// Sent to the wrong server, `12` of another one is this one's song 12.
  Map<String, T> _rawIds<T>(Map<String, T> query) {
    final keys = {...knownIdKeys, idKey};
    String own(String id) {
      final parsed = parseSourceId(id, keys);
      if (parsed.idKey != idKey) throw ForeignIdError();
      return parsed.rawId;
    }

    final sent = {
      for (final MapEntry(:key, :value) in query.entries)
        key: !_idParameters.contains(key)
            ? value
            : switch (value) {
                final String id => own(id) as T,
                final List<String> ids => ids.map(own).toList() as T,
                _ => value,
              },
    };
    return idKey.isEmpty ? query : sent;
  }

  void _recordUsageForResponse(String path, int bytes) {
    final reporter = _reportNetworkUsage;
    if (reporter == null) {
      return;
    }
    if (bytes <= 0) {
      return;
    }
    AppLogger.debug(
      'Subsonic API response bytes path=$path '
      'category=${networkUsageCategoryForSubsonicPath(path).key} '
      'estimatedDecodedBytes=$bytes',
    );
    reporter(
      category: networkUsageCategoryForSubsonicPath(path),
      bytes: bytes,
      operation: path,
    );
  }

  int _responseBodyBytes(
    Response<Map<String, dynamic>> response, {
    int receivedBytes = 0,
  }) {
    final contentLength = int.tryParse(
      response.headers.value(HttpHeaders.contentLengthHeader) ?? '',
    );
    if (contentLength != null && contentLength > 0) {
      return contentLength;
    }
    if (receivedBytes > 0) {
      return receivedBytes;
    }
    final data = response.data;
    if (data == null) {
      return 0;
    }
    try {
      return utf8.encode(jsonEncode(data)).length;
    } on Object {
      return utf8.encode(data.toString()).length;
    }
  }

  Map<String, dynamic> _extractRoot(Map<String, dynamic> payload) {
    final root = _asMap(payload['subsonic-response']);
    final status = root['status'] as String?;

    if (status == 'failed') {
      final error = _asMap(root['error']);
      throw mapSubsonicApiError(
        code: (error['code'] as num?)?.toInt(),
        message: error['message'] as String?,
      );
    }

    if (status != 'ok') {
      throw const SubsonicGenericException(
        message: 'Subsonic response did not include a valid status.',
      );
    }

    return root;
  }

  SubsonicException _mapDioException(DioException err) {
    final statusCode = err.response?.statusCode;
    if (statusCode == HttpStatus.notFound) {
      final body = err.response?.data;
      final answer = body is Map<String, dynamic>
          ? _asMap(_asMap(body['subsonic-response'])['error'])
          : const <String, dynamic>{};
      return answer['code'] == 70
          ? mapSubsonicApiError(code: 70, message: answer['message'] as String?)
          : const SubsonicEndpointNotFoundException();
    }

    final error = err.error;
    if (error is TimeoutException || error is SocketException) {
      return const SubsonicConnectionException(
        'Could not reach server. Check your connection and server URL.',
      );
    }

    if (err.type == DioExceptionType.connectionTimeout ||
        err.type == DioExceptionType.sendTimeout ||
        err.type == DioExceptionType.receiveTimeout ||
        err.type == DioExceptionType.connectionError) {
      return const SubsonicConnectionException(
        'Connection to server timed out.',
      );
    }

    final data = err.response?.data;
    if (data is Map<String, dynamic>) {
      final root = _asMap(data['subsonic-response']);
      if (root['status'] == 'failed') {
        final apiError = _asMap(root['error']);
        return mapSubsonicApiError(
          code: (apiError['code'] as num?)?.toInt(),
          message: apiError['message'] as String?,
        );
      }
    }

    if (statusCode != null) {
      final statusMessage = err.response?.statusMessage;
      final message = statusMessage == null || statusMessage.isEmpty
          ? 'Subsonic server returned HTTP $statusCode.'
          : 'Subsonic server returned HTTP $statusCode: $statusMessage';
      return SubsonicGenericException(
        code: statusCode,
        message: message,
        retryAt: parseRetryAfter(err.response?.headers.value('retry-after')),
      );
    }

    final message =
        err.message ??
        'Unexpected network error while talking to Subsonic server.';
    // Dio could not turn the body into JSON.
    if (error is FormatException || error is TypeError) {
      return SubsonicUnreadableResponseException(message);
    }
    return SubsonicConnectionException(message);
  }

  Uri _buildMediaUri(String path, Map<String, String> query) {
    final base = Uri.parse(_dio.options.baseUrl);
    return base.replace(
      path: '${base.path}$path'.replaceAll('//', '/'),
      queryParameters: _rawIds(query),
    );
  }

  List<Artist> _extractArtists(Object? raw) {
    if (raw == null) {
      return const <Artist>[];
    }

    if (raw is List) {
      return _dedupeArtists(_asMapList(raw).map(Artist.fromJson));
    }

    if (raw is Map<String, dynamic>) {
      final nested = _asMapList(raw['artist']);
      if (nested.isNotEmpty) {
        return _dedupeArtists(nested.map(Artist.fromJson));
      }
      return _dedupeArtists(<Artist>[Artist.fromJson(raw)]);
    }

    return const <Artist>[];
  }

  List<Artist> _dedupeArtists(Iterable<Artist> artists) {
    final seenIds = <String>{};
    final deduped = <Artist>[];
    for (final artist in artists) {
      final idKey = artist.id.trim().toLowerCase();
      if (idKey.isEmpty || !seenIds.add(idKey)) {
        continue;
      }
      deduped.add(artist);
    }
    return deduped;
  }

  /// Navidrome answers code 70 on a list when a library is hidden from the
  /// account. Passed on as "not found" it would read as "the music is gone" and
  /// could delete it, so on a list it is a failure. A bare 404 stays as it is.
  Future<T> _strictList<T>(Future<T> Function() read) async {
    try {
      return await read();
    } on SubsonicEndpointNotFoundException {
      rethrow;
    } on SubsonicNotFoundException catch (error) {
      throw SubsonicGenericException(code: 70, message: error.message);
    }
  }

  // Navidrome and Airsonic-Advanced cap a page at 500, so a larger request
  // would look like a short last page and cut the list.
  static void _checkPageSize(int size) {
    if (size > 500) {
      throw ArgumentError.value(size, 'size', 'must be at most 500');
    }
  }

  Map<String, dynamic> _snapshotNode(Map<String, dynamic> root, String key) {
    final value = root[key];
    if (value is! Map) {
      throw SubsonicIncompleteResponseException(
        'Missing or invalid $key snapshot.',
      );
    }
    return _asMap(value);
  }

  List<Map<String, dynamic>> _snapshotList(Object? value) {
    // Subsonic represents an empty collection by omitting its child field.
    if (value == null) return const [];
    final values = value is List ? value : [value];
    if (values.any((entry) => entry is! Map || entry.isEmpty)) {
      throw const SubsonicIncompleteResponseException(
        'Snapshot contains invalid entries.',
      );
    }
    return values.map(_asMap).toList(growable: false);
  }

  void _requireDetailEntries(
    Map<String, dynamic> detail,
    String key,
    String countKey,
  ) {
    if (detail[key] == null && _toInt(detail[countKey]) != 0) {
      throw SubsonicIncompleteResponseException(
        'Detail omitted $key entries without an explicit zero count.',
      );
    }
  }

  Map<String, dynamic> _asMap(Object? value) {
    if (value is Map<String, dynamic>) {
      return value;
    }

    if (value is Map) {
      return value.map(
        (key, dynamic mapValue) => MapEntry(key.toString(), mapValue),
      );
    }

    return const <String, dynamic>{};
  }

  List<Map<String, dynamic>> _asMapList(Object? value) {
    if (value is List) {
      return value.map(_asMap).where((element) => element.isNotEmpty).toList();
    }

    final map = _asMap(value);
    if (map.isNotEmpty) {
      return <Map<String, dynamic>>[map];
    }

    return const <Map<String, dynamic>>[];
  }

  int? _toInt(Object? value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    if (value is String) {
      final direct = int.tryParse(value);
      if (direct != null) {
        return direct;
      }
      final decimal = double.tryParse(value);
      return decimal?.toInt();
    }
    return null;
  }
}
