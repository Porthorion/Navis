import 'package:navis/src/features/library/domain/library_sync_request.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/library_sync_plan.dart';
import '../../../../helpers/test_database.dart';

void main() {
  test('a rebuilt album keeps its download under the new song id after the '
      'promoting sync', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    final files = await Directory.systemTemp.createTemp('navis_late_alias_');
    addTearDown(() => files.delete(recursive: true));
    final repository = await seedSyncSession(database);
    final api = FakeLibrarySyncApi();
    final engine = serialDriftEngine(
      api: api,
      database: database,
      repository: repository,
    );
    void serve(String albumId, String songId) {
      final album = Album(
        id: albumId,
        name: 'Album',
        artistId: 'artist',
        songCount: 1,
        songs: <Song>[
          Song(
            id: songId,
            title: 'Track',
            albumId: albumId,
            artistId: 'artist',
            track: 1,
            musicBrainzId: 'recording',
          ),
        ],
      );
      api.artists
        ..clear()
        ..add(const Artist(id: 'artist', name: 'Artist'));
      api.fastPathPages
        ..clear()
        ..[0] = <Album>[album];
      api.albumDetails
        ..clear()
        ..[albumId] = album;
    }

    serve('old-album', 'old-song');
    expect(
      (await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.fullRepair),
      )).status,
      LibrarySyncStatus.succeeded,
    );
    final download = File('${files.path}/old-song.mp3')
      ..writeAsBytesSync(<int>[1, 2, 3]);
    await database.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: 'old-song',
        filePath: download.path,
        fileSize: 3,
        format: 'mp3',
        cacheType: CacheType.permanent,
        downloadStatus: DownloadStatus.complete,
        lastAccessedAt: DateTime.utc(2026),
      ),
    );

    // The server rebuilds its ids. The promoting sync keeps the download
    // of the removed album as a provisional row and, in the same sync,
    // links it to the new id by its recording MBID.
    serve('new-album', 'new-song');
    var promoted = false;
    for (var run = 0; run < 3 && !promoted; run++) {
      await engine.executeSyncPlan(await repairPlanAfterDialog(database));
      promoted = await database.libraryDao.getSongById('new-song') != null;
    }
    expect(promoted, isTrue);

    final aliases = await database.songIdentityDao.getAliases();
    expect(
      aliases.map((alias) => (alias.oldSongId, alias.canonicalSongId)),
      <(String, String)>[('old-song', 'new-song')],
    );
    expect(await database.libraryDao.getSongById('old-song'), isNull);
    final cached = await database.cacheDao.getCachedTrack('new-song');
    expect(cached?.filePath, download.path);
    expect(cached?.cacheType, CacheType.permanent);
    expect(download.existsSync(), isTrue);
  }, skip: !sqliteAvailable);

  group('two downloaded copies of one recording', _copiesTests);
}

class _SupportPath extends PathProviderPlatform {
  new(this.path);

  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

Song _song(
  String id, {
  String album = 'album',
  String? albumName,
  String title = 'Track',
  String? mbid,
  bool liked = false,
}) => Song(
  id: id,
  title: title,
  album: albumName ?? 'Name $album',
  albumId: album,
  artist: 'Artist',
  artistId: 'artist',
  track: 1,
  duration: 100,
  musicBrainzId: mbid,
  starred: liked ? DateTime.utc(2026) : null,
);

/// #1887: p and its copy c on a compilation share a recording MBID.
void _copiesTests() {
  late NavisDatabase database;
  late FakeLibrarySyncApi api;
  late DriftLibrarySyncEngine engine;
  late Directory folder;

  setUp(() async {
    database = createTestDatabase();
    api = FakeLibrarySyncApi();
    engine = serialDriftEngine(
      api: api,
      database: database,
      repository: await seedSyncSession(database),
    );
    folder = await Directory.systemTemp.createTemp('navis_copies_');
    // A download under `audio` is app-owned, so a merge may delete it.
    final original = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SupportPath(folder.path);
    addTearDown(() => PathProviderPlatform.instance = original);
  });
  tearDown(() async {
    await database.close();
    await folder.delete(recursive: true);
  });

  final p = _song('p', mbid: 'm', liked: true);
  final c = _song('c', album: 'comp', mbid: 'm');
  final rest = [
    _song('q', title: 'Other'),
    // Keeps the large-deletion guard out of the way.
    for (var i = 0; i < 60; i++) _song('f$i', album: 'fill', title: 'F$i'),
  ];

  void serve(List<Song> songs) {
    final albums = <Album>[
      for (final id in {for (final song in songs) song.albumId!})
        Album(
          id: id,
          name: songs.firstWhere((song) => song.albumId == id).album!,
          artistId: 'artist',
          artist: 'Artist',
          songCount: songs.where((song) => song.albumId == id).length,
          songs: songs.where((song) => song.albumId == id).toList(),
        ),
    ];
    api.artists
      ..clear()
      ..add(Artist(id: 'artist', name: 'Artist', albumCount: albums.length));
    // The album list carries no songs, so getAlbum decides.
    api.fastPathPages[0] = [
      for (final album in albums) album.copyWith(songs: const <Song>[]),
    ];
    api.albumDetails
      ..clear()
      ..addAll({for (final album in albums) album.id: album});
    api.starredContent = StarredContent(
      songs: [
        for (final song in songs)
          if (song.starred != null) song,
      ],
    );
  }

  Future<void> sync() async {
    final state = await engine.executeSyncPlan(
      syncPlanForTest(LibrarySyncPlanKind.fullRepair),
    );
    expect(
      state.status,
      LibrarySyncStatus.succeeded,
      reason: state.errorMessage,
    );
  }

  Future<File> download(String songId) async {
    final file = File('${folder.path}/audio/$songId.mp3');
    await file.create(recursive: true);
    await file.writeAsString('audio');
    await database.cacheDao.upsertCachedTrack(
      CachedTracksTableCompanion.insert(
        songId: songId,
        filePath: file.path,
        fileSize: 5,
        format: 'mp3',
        cacheType: CacheType.permanent,
        downloadStatus: DownloadStatus.complete,
        lastAccessedAt: DateTime.utc(2026),
      ),
    );
    return file;
  }

  Future<Map<String, String>> downloads() async => {
    for (final row in await database.select(database.cachedTracksTable).get())
      row.songId: row.filePath,
  };
  Future<Map<String, String>> aliases() async => {
    for (final alias in await database.songIdentityDao.getAliases())
      alias.oldSongId: alias.canonicalSongId,
  };

  /// p and c are synced and downloaded, then the library is reset.
  Future<(File, File)> downloadBothAndReset() async {
    serve([p, c, ...rest]);
    await sync();
    final files = (await download('p'), await download('c'));
    await database.libraryDao.clearLibraryData();
    return files;
  }

  Future<void> expectBoth((File, File) files) async {
    final (first, second) = files;
    expect((first.existsSync(), second.existsSync()), (true, true));
    expect(await downloads(), {'p': first.path, 'c': second.path});
    expect(await aliases(), isEmpty);
  }

  for (final entry in ['album', 'playlist']) {
    test("opening the copy's $entry after a reset keeps both files", () async {
      final files = await downloadBothAndReset();

      final LibrarySyncState state;
      if (entry == 'album') {
        state = await engine.hydrateAlbum('comp');
      } else {
        const playlist = Playlist(id: 'pl', name: 'Mix', songCount: 1);
        api.playlists.add(playlist);
        api.playlistDetails['pl'] = playlist.copyWith(entries: [c]);
        state = await engine.hydratePlaylist('pl');
      }

      expect(state.status, LibrarySyncStatus.succeeded);
      expect(await database.libraryDao.getSongById('c'), isNotNull);
      await expectBoth(files);
    }, skip: !sqliteAvailable);
  }

  test('a full sync that times out on the album keeps both files, and the '
      'next one brings the song back', () async {
    final files = await downloadBothAndReset();
    api.albumErrors['album'] = TimeoutException('t');

    await sync();
    await expectBoth(files);

    api.albumErrors.clear();
    await sync();
    await expectBoth(files);
    final row = (await database.libraryDao.getSongById('p'))!;
    expect(row.isProvisional, isFalse);
    expect(row.serverDeletedAt, isNull);
    expect(row.starred, isNotNull);
  }, skip: !sqliteAvailable);

  test('a full sync over artist pages that omit the album keeps both '
      'files', () async {
    final files = await downloadBothAndReset();
    api.fastPathErrors[0] = const SubsonicNotFoundException(message: 'no');
    api.artistDetails['artist'] = api.artists.single.copyWith(
      albums: [api.albumDetails['comp']!, api.albumDetails['fill']!],
    );

    await sync();

    await expectBoth(files);
  }, skip: !sqliteAvailable);

  test(
    'a new server id on the same album still merges two downloads',
    () async {
      serve([_song('p', mbid: 'm'), ...rest]);
      await sync();
      final old = await download('p');
      final fresh = await download('n1');
      serve([_song('n1', mbid: 'm'), ...rest]);

      await sync();
      await sync();

      expect(await aliases(), {'p': 'n1'});
      expect(await database.libraryDao.getSongById('p'), isNull);
      expect(await downloads(), {'n1': fresh.path});
      expect((old.existsSync(), fresh.existsSync()), (false, true));
    },
    skip: !sqliteAvailable,
  );

  test('a single download follows its new id to a renamed album', () async {
    serve([_song('p', mbid: 'm'), ...rest]);
    await sync();
    final file = await download('p');
    serve([
      _song('n1', album: 'renamed', albumName: 'Renamed', mbid: 'm'),
      ...rest,
    ]);

    await sync();
    await sync();

    expect(await aliases(), {'p': 'n1'});
    expect(await downloads(), {'n1': file.path});
    expect(file.existsSync(), isTrue);
  }, skip: !sqliteAvailable);
}
