/// Android Auto browsable media tree service.
///
/// Builds a hierarchical [MediaItem] tree from the local Drift database so
/// that Android Auto can browse and play the user's music library without
/// any network round-trips during navigation.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:navis/src/api/models/album.dart' as api;
import 'package:navis/src/api/models/artist.dart' as api;
import 'package:navis/src/api/models/song.dart' as api;
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/database/daos/history_dao.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/daos/play_queue_dao.dart';
import 'package:navis/src/database/daos/playlist_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auto/data/auto_media_id.dart';
import 'package:navis/src/features/auto/domain/android_auto_constants.dart';
import 'package:navis/src/features/auto/domain/android_auto_layout.dart';
import 'package:navis/src/features/auto/domain/auto_content_style.dart';
import 'package:navis/src/features/playlists/domain/playlist_ownership.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/artist_utils.dart';

/// Maximum number of items returned per browse level.
const int _kMaxBrowseItems = 500;

/// Cover-art size used for browse-tree thumbnails (smaller than playback art).
const int _kBrowseArtSize = 256;

/// Keeps car search inside the 10-second Android for Cars content-load limit.
const Duration _kRemoteSearchTimeout = Duration(seconds: 8);

bool get _shouldLogAndroidAutoCallbacks => !kIsWeb && Platform.isAndroid;

void _logAndroidAutoCallback(String message) {
  if (_shouldLogAndroidAutoCallbacks) {
    AppLogger.debug(message);
  }
}

/// Service that builds the Android Auto browse tree from the local database.
///
/// This class is intentionally stateless with respect to playback — it only
/// reads library data.  Playback actions (`playFromMediaId`, etc.) remain in
/// `NavisAudioHandler`.
class AutoMediaTreeService {
  new({
    required this._libraryDao,
    required this._playlistDao,
    required this._playQueueDao,
    required this._historyDao,
    required this._readApiClient,
    Future<Set<String>> Function()? readDownloadedSongIds,
    String? Function()? readPlaylistViewer,
    this._readLayout,
    this._remoteSearchTimeout = _kRemoteSearchTimeout,
  }) : _readDownloadedSongIds =
           readDownloadedSongIds ?? (() async => const <String>{}),
       _readPlaylistViewer = readPlaylistViewer ?? (() => null);

  final LibraryDao _libraryDao;
  final PlaylistDao _playlistDao;
  final PlayQueueDao _playQueueDao;
  final HistoryDao _historyDao;
  final SubsonicApiClient? Function() _readApiClient;
  final Duration _remoteSearchTimeout;
  final Future<Set<String>> Function() _readDownloadedSongIds;

  /// The stored Android Auto layout, read on each browse: the car can start
  /// the app cold.
  final Future<String?> Function()? _readLayout;

  /// The signed-in username, so own playlists list first as in the app.
  final String? Function() _readPlaylistViewer;

  // ── getChildren ───────────────────────────────────────────────────────────

  /// Returns the children of [parentMediaId] as a flat list of [MediaItem]s.
  ///
  /// Browsable items have `extras['browsable'] == true`; playable leaf items
  /// do not.
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    try {
      _logAndroidAutoCallback(
        'Android Auto getChildren parent=$parentMediaId options=$options',
      );
      final items = await _getChildrenImpl(parentMediaId);
      _logAndroidAutoCallback(
        'Android Auto getChildren parent=$parentMediaId count=${items.length}',
      );
      return items;
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'AutoMediaTreeService.getChildren($parentMediaId) failed: '
        '$error\n$stackTrace',
      );
      return _errorItems('Unable to load content');
    }
  }

  Future<List<MediaItem>> _getChildrenImpl(String parentMediaId) async {
    return await (switch (parentMediaId) {
      AutoMediaRoot.root => _getRootChildren(),
      AutoMediaRoot.playlists => _getPlaylists(),
      AutoMediaRoot.artists => _getArtists(),
      AutoMediaRoot.albums => _getAlbums(),
      AutoMediaRoot.library => _getLibraryChildren(),
      AutoMediaRoot.liked => _getLikedCategories(),
      AutoMediaRoot.recent => _getRecentChildren(),
      // AudioService.recentRootId == 'recent' is the system-level
      // RECENT_ROOT_ID used for resumption when no session is active.
      AudioService.recentRootId => _getSystemRecentChildren(),
      AutoMediaRoot.likedSongs => _getLikedSongs(),
      AutoMediaRoot.likedAlbums => _getLikedAlbums(),
      AutoMediaRoot.downloads => _getDownloadedSongs(),
      _ => _getEntityChildren(parentMediaId),
    });
  }

  static const _tabTitles = <String, String>{
    AutoMediaRoot.liked: 'Liked',
    AutoMediaRoot.recent: 'Recent',
    AutoMediaRoot.playlists: 'Playlists',
    AutoMediaRoot.library: 'Library',
  };

  Future<AndroidAutoLayout> _layout() async {
    try {
      return AndroidAutoLayout.decode(await _readLayout?.call());
    } on Object catch (error) {
      AppLogger.warning('Android Auto layout unavailable: $error');
      return const AndroidAutoLayout.standard();
    }
  }

  Future<List<MediaItem>> _getRootChildren() async => [
    for (final id in (await _layout()).visibleTabs)
      _browsableItem(
        id: id,
        title: _tabTitles[id]!,
        extras: AutoContentStyle.listBrowsableListPlayable,
      ),
  ];

  Future<List<MediaItem>> _getPlaylists() async {
    final (:yours, :others) = splitPlaylistsByOwnership(
      await _playlistDao.watchPlaylists().first,
      _readPlaylistViewer(),
    );
    return _projectBrowse(
      [...yours, ...others],
      _playlistToMediaItem,
      AutoMediaRoot.playlists,
      'No playlists',
    );
  }

  Future<List<MediaItem>> _getArtists() async {
    final artists = await _libraryDao.watchArtists().first;
    return _projectBrowse(
      artists,
      _artistToMediaItem,
      AutoMediaRoot.artists,
      'No artists',
    );
  }

  Future<List<MediaItem>> _getAlbums() async {
    final albums = await _libraryDao.watchAllAlbums().first;
    return _projectBrowse(
      albums,
      _albumToMediaItem,
      AutoMediaRoot.albums,
      'No albums',
    );
  }

  Future<List<MediaItem>> _getLibraryChildren() async {
    final layout = await _layout();
    final downloadedSongIds = await _readDownloadedSongIdsSafe();
    final items = [
      if (downloadedSongIds.isNotEmpty && layout.shows(AutoMediaRoot.downloads))
        _browsableItem(
          id: AutoMediaRoot.downloads,
          title: 'Downloads',
          extras: AutoContentStyle.listBrowsableListPlayable,
        ),
      if (layout.shows(AutoMediaRoot.albums))
        _browsableItem(
          id: AutoMediaRoot.albums,
          title: 'Albums',
          extras: AutoContentStyle.gridBrowsableListPlayable,
        ),
      if (layout.shows(AutoMediaRoot.artists))
        _browsableItem(
          id: AutoMediaRoot.artists,
          title: 'Artists',
          extras: AutoContentStyle.gridBrowsableListPlayable,
        ),
    ];
    // Only Downloads left on, with nothing downloaded.
    return items.isEmpty
        ? _emptyItems(AutoMediaRoot.library, 'No downloads')
        : items;
  }

  Future<List<MediaItem>> _getLikedCategories() async {
    final layout = await _layout();
    final hasLikedSongs =
        (await _libraryDao.watchAllStarredSongs().first).isNotEmpty;
    final items = [
      if (hasLikedSongs && layout.shows(AutoMediaRoot.shuffleLiked))
        _playableItem(
          id: AutoMediaRoot.shuffleLiked,
          title: 'Shuffle Liked',
          extras: _statusExtras(groupTitle: 'Quick Play'),
        ),
      if (layout.shows(AutoMediaRoot.instantMix))
        _playableItem(
          id: AutoMediaRoot.instantMix,
          title: 'Instant Mix',
          extras: _statusExtras(groupTitle: 'Quick Play'),
        ),
      if (layout.shows(AutoMediaRoot.instantRadio))
        _playableItem(
          id: AutoMediaRoot.instantRadio,
          title: 'Instant Radio',
          extras: _statusExtras(groupTitle: 'Quick Play'),
        ),
      if (layout.shows(AutoMediaRoot.likedSongs))
        _browsableItem(
          id: AutoMediaRoot.likedSongs,
          title: 'Songs',
          extras: {
            ...AutoContentStyle.listBrowsableListPlayable,
            ..._statusExtras(groupTitle: 'Library'),
          },
        ),
      if (layout.shows(AutoMediaRoot.likedAlbums))
        _browsableItem(
          id: AutoMediaRoot.likedAlbums,
          title: 'Albums',
          extras: {
            ...AutoContentStyle.gridBrowsableListPlayable,
            ..._statusExtras(groupTitle: 'Library'),
          },
        ),
    ];
    // Only Shuffle Liked left on, with no liked songs.
    return items.isEmpty
        ? _emptyItems(AutoMediaRoot.liked, 'No liked songs')
        : items;
  }

  Future<List<MediaItem>> _getLikedSongs() async {
    final songs = await _libraryDao.watchAllStarredSongs().first;
    return await _projectSongs(
      songs.take(_kMaxBrowseItems),
      AutoMediaRoot.likedSongs,
      'No liked songs',
      contextType: AutoMediaContextType.liked,
      contextId: AutoMediaRoot.likedSongs,
    );
  }

  Future<List<MediaItem>> _getLikedAlbums() async {
    final albums = await _libraryDao.watchLikedAlbums().first;
    return _projectBrowse(
      albums,
      _albumToMediaItem,
      AutoMediaRoot.likedAlbums,
      'No liked albums',
    );
  }

  Future<List<MediaItem>> _getRecentChildren() async {
    final layout = await _layout();
    final songs = layout.shows(AndroidAutoLayout.recentlyPlayed)
        ? await _historyDao.watchRecentlyPlayedSongs(limit: 50).first
        : const <SongsTableData>[];
    final downloadedSongIds = await _readDownloadedSongIdsSafe();
    final items = <MediaItem>[];
    if (layout.shows(AutoMediaRoot.resumeQueue) &&
        (await _playQueueDao.getQueueItems()).isNotEmpty) {
      items.add(
        _playableItem(
          id: AutoMediaRoot.resumeQueue,
          title: 'Resume Queue',
          extras: _statusExtras(groupTitle: 'Continue Listening'),
        ),
      );
    }
    items.addAll(
      songs.map(
        (song) => _songToMediaItem(
          song,
          downloadedSongIds: downloadedSongIds,
          contextType: AutoMediaContextType.recent,
          contextId: AutoMediaRoot.recent,
          groupTitle: 'Recently Played',
        ),
      ),
    );
    return items.isEmpty
        ? _emptyItems(AutoMediaRoot.recent, 'No recent plays')
        : items;
  }

  Future<List<MediaItem>> _getSystemRecentChildren() async {
    final songs = await _historyDao.watchRecentlyPlayedSongs(limit: 50).first;
    final downloadedSongIds = await _readDownloadedSongIdsSafe();
    final items = songs
        .map(
          (song) =>
              _songToMediaItem(song, downloadedSongIds: downloadedSongIds),
        )
        .toList(growable: false);
    if (items.isNotEmpty) {
      return items;
    }
    final resumableItems = await _getResumableQueueFallback(
      downloadedSongIds: downloadedSongIds,
    );
    if (resumableItems.isNotEmpty) {
      return resumableItems;
    }
    return const <MediaItem>[];
  }

  Future<List<MediaItem>> _getDownloadedSongs() async {
    final downloadedSongIds = await _readDownloadedSongIdsSafe();
    if (downloadedSongIds.isEmpty) {
      return _emptyItems(AutoMediaRoot.downloads, 'No downloads');
    }
    final songs = await _libraryDao.getSongsSorted(
      SongSortOrder.newest,
      onlyIds: downloadedSongIds,
      limit: _kMaxBrowseItems,
    );
    return await _projectSongs(
      songs,
      AutoMediaRoot.downloads,
      'No downloads',
      contextType: AutoMediaContextType.downloads,
      contextId: AutoMediaRoot.downloads,
      downloadedSongIds: downloadedSongIds,
    );
  }

  Future<List<MediaItem>> _getResumableQueueFallback({
    required Set<String> downloadedSongIds,
  }) async {
    final queueState = await _playQueueDao.getQueueState();
    final queuedSongs = await _playQueueDao.getQueueItems();
    if (queuedSongs.isEmpty) {
      return const <MediaItem>[];
    }
    final queueIndex = (queueState?.currentIndex ?? 0)
        .clamp(0, math.max(0, queuedSongs.length - 1))
        .toInt();
    return <MediaItem>[
      _songToMediaItem(
        queuedSongs[queueIndex],
        downloadedSongIds: downloadedSongIds,
      ),
    ];
  }

  Future<List<MediaItem>> _getEntityChildren(String parentMediaId) async {
    final parsed = AutoMediaId.parse(parentMediaId);
    if (parsed == null || parsed.entityId == null) {
      return _emptyItems(parentMediaId, 'No content');
    }

    return await (switch (parsed.type) {
      AutoMediaIdType.artist => _getArtistAlbums(parsed.entityId!),
      AutoMediaIdType.album => _getAlbumSongs(parsed.entityId!),
      AutoMediaIdType.playlist => _getPlaylistSongs(parsed.entityId!),
      _ => _emptyItems(parentMediaId, 'No content'),
    });
  }

  Future<List<MediaItem>> _getArtistAlbums(String artistId) async {
    final albums = await _libraryDao.watchAlbumsByArtist(artistId).first;
    return _projectBrowse(
      albums,
      _albumToMediaItem,
      'artist/$artistId',
      'No albums',
    );
  }

  Future<List<MediaItem>> _getAlbumSongs(String albumId) async {
    final songs = await _libraryDao.watchSongsByAlbum(albumId).first;
    return await _projectSongs(
      songs,
      'album/$albumId',
      'No songs',
      contextType: AutoMediaContextType.album,
      contextId: albumId,
    );
  }

  Future<List<MediaItem>> _getPlaylistSongs(String playlistId) async {
    final songs = await _playlistDao.watchPlaylistSongs(playlistId).first;
    return await _projectSongs(
      songs,
      'playlist/$playlistId',
      'No songs',
      contextType: AutoMediaContextType.playlist,
      contextId: playlistId,
    );
  }

  // ── getMediaItem ──────────────────────────────────────────────────────────

  /// Resolves a single [MediaItem] by its media ID.
  Future<MediaItem?> getMediaItem(String mediaId) async {
    try {
      _logAndroidAutoCallback('Android Auto getMediaItem id=$mediaId');
      final item = await _getMediaItemImpl(mediaId);
      _logAndroidAutoCallback(
        'Android Auto getMediaItem id=$mediaId found=${item != null}',
      );
      return item;
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'AutoMediaTreeService.getMediaItem($mediaId) failed: '
        '$error\n$stackTrace',
      );
      return null;
    }
  }

  Future<MediaItem?> _getMediaItemImpl(String mediaId) async {
    final parsed = AutoMediaId.parse(mediaId);
    if (parsed == null) {
      final rawSongId = AutoMediaId.songIdFrom(mediaId);
      return await (rawSongId == null ? null : _getSongMediaItem(rawSongId));
    }

    return await (switch (parsed.type) {
      AutoMediaIdType.song => _getSongMediaItem(parsed.entityId!),
      AutoMediaIdType.album => _getAlbumMediaItem(parsed.entityId!),
      AutoMediaIdType.artist => _getArtistMediaItem(parsed.entityId!),
      AutoMediaIdType.playlist => _getPlaylistMediaItem(parsed.entityId!),
      _ => null,
    });
  }

  Future<MediaItem?> _getSongMediaItem(String songId) async {
    final songs = await _libraryDao.getSongsByIds([songId]);
    if (songs.isEmpty) return null;
    final downloadedSongIds = await _readDownloadedSongIdsSafe();
    return _songToMediaItem(songs.first, downloadedSongIds: downloadedSongIds);
  }

  Future<MediaItem?> _getAlbumMediaItem(String albumId) async {
    final album = await _libraryDao.getAlbumById(albumId);
    return album == null || album.isProvisional
        ? null
        : _albumToMediaItem(album);
  }

  Future<MediaItem?> _getArtistMediaItem(String artistId) async {
    final artist = await _libraryDao.getArtistById(artistId);
    return artist == null || artist.isProvisional
        ? null
        : _artistToMediaItem(artist);
  }

  Future<MediaItem?> _getPlaylistMediaItem(String playlistId) async {
    final playlist = await _playlistDao.watchPlaylistById(playlistId).first;
    if (playlist == null) return null;
    return _playlistToMediaItem(playlist);
  }

  // ── search ────────────────────────────────────────────────────────────────

  /// Searches for media matching [query].
  ///
  /// Uses the Subsonic API when available (richer results, server-side
  /// matching) and falls back to a local LIKE search otherwise.
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    _logAndroidAutoCallback(
      'Android Auto search queryLength=${query.length} '
      'extraKeys=${extras?.keys.toList()}',
    );
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) {
      _logAndroidAutoCallback(
        'Android Auto search query is empty; returning no items',
      );
      return const [];
    }

    try {
      final items = await _searchImpl(normalizedQuery, extras);
      _logAndroidAutoCallback(
        'Android Auto search queryLength=${query.length} count=${items.length}',
      );
      return items;
    } on Object catch (error) {
      // The error text can embed the query (SQL bound values): type only.
      AppLogger.warning(
        'AutoMediaTreeService.search(queryLength=${query.length}) failed: '
        '${error.runtimeType}',
      );
      return const [];
    }
  }

  Future<List<MediaItem>> _searchImpl(
    String query,
    Map<String, dynamic>? extras,
  ) async {
    final focus = _SearchFocus.fromExtras(extras);
    final api = _readApiClient();
    if (api != null) {
      return await _searchViaApi(api, query, focus);
    }
    return await _searchLocalDb(query, focus);
  }

  Future<List<MediaItem>> _searchViaApi(
    SubsonicApiClient api,
    String query,
    _SearchFocus focus,
  ) async {
    try {
      final result = await api
          .search3(
            query: query,
            artistCount: focus.includeArtists ? 5 : 0,
            albumCount: focus.includeAlbums ? 10 : 0,
            songCount: focus.includeSongs ? 20 : 0,
          )
          .timeout(_remoteSearchTimeout);
      final playlists = focus.includePlaylists
          ? await _matchingPlaylists(query)
          : const <PlaylistsTableData>[];
      if (result.artists.isEmpty &&
          result.albums.isEmpty &&
          result.songs.isEmpty &&
          playlists.isEmpty) {
        return await _searchLocalDb(query, focus);
      }
      final downloadedSongIds = await _readDownloadedSongIdsSafe();
      return _mapSearchResults(
        query,
        result.artists,
        result.albums,
        playlists,
        result.songs,
        downloadedSongIds,
      );
    } on Object {
      // Fall back to local search on API failure.
      AppLogger.debug(
        'Android Auto remote search unavailable; using local library.',
      );
      return await _searchLocalDb(query, focus);
    }
  }

  Future<List<MediaItem>> _searchLocalDb(
    String query,
    _SearchFocus focus,
  ) async {
    final artists = focus.includeArtists
        ? await _libraryDao.searchArtistsLocal(query, limit: 5)
        : const <ArtistsTableData>[];
    final albums = focus.includeAlbums
        ? await _libraryDao.searchAlbumsLocal(query, limit: 10)
        : const <AlbumsTableData>[];
    final playlists = focus.includePlaylists
        ? await _matchingPlaylists(query)
        : const <PlaylistsTableData>[];
    final songs = focus.includeSongs
        ? await _libraryDao.searchSongsLocal(query, limit: 20)
        : const <SongsTableData>[];
    final downloadedSongIds = await _readDownloadedSongIdsSafe();
    return _mapLocalSearchResults(
      query,
      artists,
      albums,
      playlists,
      songs,
      downloadedSongIds,
    );
  }

  List<MediaItem> _mapSearchResults(
    String query,
    List<api.Artist> artists,
    List<api.Album> albums,
    List<PlaylistsTableData> playlists,
    List<api.Song> songs,
    Set<String> downloadedSongIds,
  ) {
    final items = <MediaItem>[];

    for (final s in _exactMatchesFirst(songs, query, (song) => song.title)) {
      items.add(
        MediaItem(
          id: AutoMediaId.song(s.id),
          title: s.title,
          artist: songArtistLine(s.artists, s.artist),
          album: s.album,
          duration: s.duration != null
              ? Duration(seconds: math.max(0, s.duration!))
              : null,
          artUri: _coverArtUri(s.coverArt),
          playable: true,
          extras: _statusExtras(
            favorite: s.starred != null,
            downloaded: downloadedSongIds.contains(s.id),
            groupTitle: 'Songs',
          ),
        ),
      );
    }

    for (final playlist in _exactMatchesFirst(
      playlists,
      query,
      (item) => item.name,
    )) {
      items.add(_playlistToMediaItem(playlist, groupTitle: 'Playlists'));
    }

    for (final a in albums) {
      items.add(
        _browsableItem(
          id: AutoMediaId.album(a.id),
          title: a.name,
          artist: a.artist,
          artUri: _coverArtUri(a.coverArt),
          extras: _statusExtras(
            favorite: a.starred != null,
            groupTitle: 'Albums',
          ),
        ),
      );
    }

    for (final a in artists) {
      items.add(
        _browsableItem(
          id: AutoMediaId.artist(a.id),
          title: a.name,
          artUri: _coverArtUri(a.coverArt),
          extras: _statusExtras(
            favorite: a.starred != null,
            groupTitle: 'Artists',
          ),
        ),
      );
    }

    return items.isEmpty ? _emptyItems('search', 'No results') : items;
  }

  List<MediaItem> _mapLocalSearchResults(
    String query,
    List<ArtistsTableData> artists,
    List<AlbumsTableData> albums,
    List<PlaylistsTableData> playlists,
    List<SongsTableData> songs,
    Set<String> downloadedSongIds,
  ) {
    final items = <MediaItem>[
      for (final song in _exactMatchesFirst(songs, query, (item) => item.title))
        _songToMediaItem(
          song,
          downloadedSongIds: downloadedSongIds,
          groupTitle: 'Songs',
        ),
      for (final playlist in _exactMatchesFirst(
        playlists,
        query,
        (item) => item.name,
      ))
        _playlistToMediaItem(playlist, groupTitle: 'Playlists'),
      for (final album in albums)
        _albumToMediaItem(album, groupTitle: 'Albums'),
      for (final artist in artists)
        _artistToMediaItem(artist, groupTitle: 'Artists'),
    ];

    return items.isEmpty ? _emptyItems('search', 'No results') : items;
  }

  List<MediaItem> _projectBrowse<T>(
    Iterable<T> rows,
    MediaItem Function(T) mapper,
    String parentId,
    String emptyMessage,
  ) {
    final items = rows
        .take(_kMaxBrowseItems)
        .map(mapper)
        .toList(growable: false);
    return items.isEmpty ? _emptyItems(parentId, emptyMessage) : items;
  }

  Future<List<MediaItem>> _projectSongs(
    Iterable<SongsTableData> songs,
    String parentId,
    String emptyMessage, {
    required AutoMediaContextType contextType,
    required String contextId,
    Set<String>? downloadedSongIds,
  }) async {
    final downloads = downloadedSongIds ?? await _readDownloadedSongIdsSafe();
    final items = songs
        .map(
          (song) => _songToMediaItem(
            song,
            downloadedSongIds: downloads,
            contextType: contextType,
            contextId: contextId,
          ),
        )
        .toList(growable: false);
    return items.isEmpty ? _emptyItems(parentId, emptyMessage) : items;
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  MediaItem _songToMediaItem(
    SongsTableData song, {
    Set<String> downloadedSongIds = const <String>{},
    String? groupTitle,
    AutoMediaContextType? contextType,
    String? contextId,
  }) {
    return MediaItem(
      id: AutoMediaId.song(
        song.id,
        contextType: contextType,
        contextId: contextId,
      ),
      title: song.title,
      artist: songArtistLine(song.artists, song.artistName),
      album: song.albumName,
      duration: song.duration != null
          ? Duration(seconds: math.max(0, song.duration!))
          : null,
      artUri: _coverArtUri(song.coverArt),
      playable: true,
      extras: _statusExtras(
        favorite: song.starred != null,
        downloaded: downloadedSongIds.contains(song.id),
        groupTitle: groupTitle,
      ),
    );
  }

  MediaItem _albumToMediaItem(AlbumsTableData album, {String? groupTitle}) {
    return _browsableItem(
      id: AutoMediaId.album(album.id),
      title: album.name,
      artist: album.artistName,
      artUri: _coverArtUri(album.coverArt),
      extras: _statusExtras(
        favorite: album.starred != null,
        groupTitle: groupTitle,
      ),
    );
  }

  MediaItem _artistToMediaItem(ArtistsTableData artist, {String? groupTitle}) {
    return _browsableItem(
      id: AutoMediaId.artist(artist.id),
      title: artist.name,
      artUri: _coverArtUri(artist.coverArt),
      extras: <String, dynamic>{
        ...AutoContentStyle.gridBrowsableListPlayable,
        ..._statusExtras(
          favorite: artist.starred != null,
          groupTitle: groupTitle,
        ),
      },
    );
  }

  MediaItem _playlistToMediaItem(
    PlaylistsTableData playlist, {
    String? groupTitle,
  }) {
    return _browsableItem(
      id: AutoMediaId.playlist(playlist.id),
      title: playlist.name,
      artUri: _coverArtUri(playlist.coverArt),
      extras: <String, dynamic>{
        ...AutoContentStyle.listBrowsableListPlayable,
        ..._statusExtras(groupTitle: groupTitle),
      },
    );
  }

  MediaItem _browsableItem({
    required String id,
    required String title,
    String? artist,
    Uri? artUri,
    Map<String, dynamic>? extras,
  }) {
    return MediaItem(
      id: id,
      title: title,
      artist: artist,
      artUri: artUri,
      playable: false,
      extras: <String, dynamic>{
        ...?extras,
        AndroidAutoConstants.isBrowsableKey: true,
      },
    );
  }

  MediaItem _playableItem({
    required String id,
    required String title,
    Uri? artUri,
    Map<String, dynamic>? extras,
  }) {
    return MediaItem(
      id: id,
      title: title,
      artUri: artUri,
      playable: true,
      extras: extras,
    );
  }

  Uri? _coverArtUri(String? coverArt) {
    if (coverArt == null || coverArt.trim().isEmpty) return null;
    // Another server's cover must not end the whole browse list.
    return sourceOf(
      coverArt,
      api: _readApiClient(),
    )?.getCoverArtUrl(id: coverArt, size: _kBrowseArtSize);
  }

  Future<Set<String>> _readDownloadedSongIdsSafe() async {
    try {
      return await _readDownloadedSongIds();
    } on Object catch (error, stackTrace) {
      AppLogger.warning(
        'AutoMediaTreeService failed to read downloaded song IDs: '
        '$error\n$stackTrace',
      );
      return const <String>{};
    }
  }

  Future<List<PlaylistsTableData>> _matchingPlaylists(String query) async {
    return (await _playlistDao.watchPlaylists().first)
        .where((playlist) => _containsIgnoreCase(playlist.name, query))
        .take(5)
        .toList(growable: false);
  }

  Map<String, dynamic> _statusExtras({
    bool favorite = false,
    bool? downloaded,
    String? groupTitle,
  }) {
    final extras = <String, dynamic>{};
    if (groupTitle != null) {
      extras[AndroidAutoConstants.contentStyleGroupTitleKey] = groupTitle;
    }
    if (favorite) {
      extras[AndroidAutoConstants.isFavoriteKey] = true;
    }
    if (downloaded != null) {
      extras[AndroidAutoConstants.downloadStatusKey] = downloaded
          ? AndroidAutoConstants.downloadStatusDownloaded
          : AndroidAutoConstants.downloadStatusNotDownloaded;
    }
    return extras;
  }

  List<MediaItem> _emptyItems(String parentId, String message) {
    return [
      MediaItem(
        id: 'empty/$parentId',
        title: message,
        playable: false,
        extras: const <String, dynamic>{
          AndroidAutoConstants.isBrowsableKey: false,
        },
      ),
    ];
  }

  List<MediaItem> _errorItems(String message) {
    return [
      MediaItem(
        id: 'error/content',
        title: message,
        playable: false,
        extras: const <String, dynamic>{
          AndroidAutoConstants.isBrowsableKey: false,
        },
      ),
    ];
  }

  bool _containsIgnoreCase(String value, String query) {
    return value.toLowerCase().contains(query.toLowerCase());
  }

  Iterable<T> _exactMatchesFirst<T>(
    Iterable<T> items,
    String query,
    String Function(T item) readLabel,
  ) sync* {
    final normalizedQuery = query.trim().toLowerCase();
    final remaining = <T>[];
    for (final item in items) {
      if (readLabel(item).trim().toLowerCase() == normalizedQuery) {
        yield item;
      } else {
        remaining.add(item);
      }
    }
    yield* remaining;
  }
}

class _SearchFocus {
  const new({
    this.includeArtists = true,
    this.includeAlbums = true,
    this.includePlaylists = true,
    this.includeSongs = true,
  });

  factory fromExtras(Map<String, dynamic>? extras) {
    final focus = extras?[AndroidAutoConstants.mediaFocusKey];
    return switch (focus) {
      AndroidAutoConstants.mediaFocusArtist => const _SearchFocus(
        includeAlbums: false,
        includePlaylists: false,
        includeSongs: false,
      ),
      AndroidAutoConstants.mediaFocusAlbum => const _SearchFocus(
        includeArtists: false,
        includePlaylists: false,
        includeSongs: false,
      ),
      AndroidAutoConstants.mediaFocusPlaylist => const _SearchFocus(
        includeArtists: false,
        includeAlbums: false,
        includeSongs: false,
      ),
      AndroidAutoConstants.mediaFocusSong => const _SearchFocus(
        includeArtists: false,
        includeAlbums: false,
        includePlaylists: false,
      ),
      _ => all,
    };
  }

  final bool includeArtists;
  final bool includeAlbums;
  final bool includePlaylists;
  final bool includeSongs;

  static const all = _SearchFocus();
}
