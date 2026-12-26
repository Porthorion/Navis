import 'package:dio/dio.dart';
import 'package:navis/src/api/album_query.dart';
import 'package:navis/src/api/models/models.dart';

enum ItemKind { song, album, artist }

enum PlaybackEvent { started, played }

/// A server or other place music comes from. A call the source cannot do throws
/// `SourceUnsupportedException`; it never answers with an empty list.
abstract interface class MusicSource {
  SourceFeatures get features;

  Future<String> ping({CancelToken? cancelToken});

  Future<List<MusicLibrary>> getLibraries({CancelToken? cancelToken});

  Future<List<Artist>> getArtists({
    CancelToken? cancelToken,
    String? libraryId,
  });

  Future<Artist> getArtist(
    String id, {
    CancelToken? cancelToken,
    int? maxResponseBytes,
  });

  Future<Album> getAlbum(
    String id, {
    CancelToken? cancelToken,
    int? maxResponseBytes,
  });

  Future<Song> getSong(String id, {CancelToken? cancelToken});

  Future<List<Album>> getAlbums(
    AlbumQuery query, {
    int size,
    int offset,
    CancelToken? cancelToken,
  });

  Future<List<Genre>> getGenres({CancelToken? cancelToken});

  Future<List<Song>> getSongsByGenre(
    String genre, {
    int size,
    int offset,
    String? libraryId,
    CancelToken? cancelToken,
  });

  Future<List<Song>> getRandomSongs({
    int size,
    CancelToken? cancelToken,
    String? genre,
    int? fromYear,
    int? toYear,
    String? libraryId,
  });

  Future<SearchResult3> search(
    String query, {
    int artistCount,
    int albumCount,
    int songCount,
    int artistOffset,
    int albumOffset,
    int songOffset,
    String? libraryId,
    CancelToken? cancelToken,
  });

  Future<List<Song>> getAllSongsPage({
    required int size,
    int offset,
    String? libraryId,
    CancelToken? cancelToken,
  });

  Future<StarredContent> getFavourites({
    String? libraryId,
    CancelToken? cancelToken,
  });

  Future<void> setFavourite(
    String id,
    ItemKind kind,
    bool on, {
    CancelToken? cancelToken,
  });

  /// [stars] is 0 (none) to 5.
  Future<void> rate(
    String id,
    ItemKind kind,
    int stars, {
    CancelToken? cancelToken,
  });

  Future<List<Song>> getSimilar(
    String id, {
    int count,
    CancelToken? cancelToken,
  });

  // Which of the two to ask, and when to fall back, is the lyrics resolver's
  // rule.
  Future<LyricsList> getLyricsBySongId(String id, {CancelToken? cancelToken});

  Future<LyricsList> getLyrics({
    String? artist,
    String? title,
    CancelToken? cancelToken,
  });

  Future<ArtistInfo> getArtistInfo(String id, {CancelToken? cancelToken});

  Future<AlbumInfo> getAlbumInfo(String id, {CancelToken? cancelToken});

  Future<List<Playlist>> getPlaylists({CancelToken? cancelToken});

  Future<Playlist> getPlaylist(
    String id, {
    CancelToken? cancelToken,
    int? maxResponseBytes,
  });

  Future<Playlist> createPlaylist(
    String name, {
    List<String> songIds,
    CancelToken? cancelToken,
  });

  Future<void> renamePlaylist(
    String id,
    String name, {
    CancelToken? cancelToken,
  });

  Future<void> addToPlaylist(
    String id,
    List<String> songIds, {
    CancelToken? cancelToken,
  });

  /// [indexes] are positions in the playlist.
  Future<void> removeFromPlaylist(
    String id,
    List<int> indexes, {
    CancelToken? cancelToken,
  });

  Future<void> replacePlaylistSongs({
    required String playlistId,
    required List<String> songIds,
    CancelToken? cancelToken,
  });

  Future<void> deletePlaylist(String id, {CancelToken? cancelToken});

  Future<void> reportPlayback(
    String id,
    PlaybackEvent event, {
    DateTime? at,
    CancelToken? cancelToken,
  });

  /// An address to play [id] from. It carries sign-in data: never store it.
  Future<Uri> streamUri(
    String id, {
    int? maxBitRate,
    String? format,
    int? offsetSeconds,
  });

  Future<Uri> originalUri(String id);

  Uri artworkUri(String artKey, {int? size});

  /// Headers a player or image loader must send with the addresses above.
  Map<String, String> get mediaHeaders;

  void close({bool force});
}
