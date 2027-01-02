import 'package:navis/src/features/library/domain/library_sync_request.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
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

  // Two albums with one name: only their ids tell them apart.
  final p = _song('p', albumName: 'Hits', mbid: 'm', liked: true);
  final c = _song('c', album: 'comp', albumName: 'Hits', mbid: 'm');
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
      await repairPlanAfterDialog(database),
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

  /// A rating and a local playlist place, as only this device has them.
  Future<void> choose(String songId) async {
    await database.customStatement(
      'UPDATE songs SET user_rating = 4, starred = 1767225600 '
      "WHERE id = '$songId'",
    );
    await database.customStatement(
      "INSERT INTO playlists (id, name, is_local) VALUES ('loc', 'Loc', 1)",
    );
    await database.customStatement(
      'INSERT INTO playlist_songs (playlist_id, song_id, sort_order) '
      "VALUES ('loc', '$songId', 0)",
    );
  }

  /// [newId] took over [oldId]: one row, one file, and what the user chose.
  Future<void> expectMerged(
    String oldId,
    String newId,
    File oldFile,
    File newFile, {
    Map<String, String> others = const {},
  }) async {
    expect(await aliases(), {oldId: newId});
    expect(await database.libraryDao.getSongById(oldId), isNull);
    expect(await downloads(), {newId: newFile.path, ...others});
    expect((oldFile.existsSync(), newFile.existsSync()), (false, true));
  }

  Future<void> expectChoices(String songId) async {
    final row = (await database.libraryDao.getSongById(songId))!;
    expect(row.starred, isNotNull);
    expect(row.userRating, 4);
    final places = await database
        .customSelect(
          "SELECT song_id FROM playlist_songs WHERE playlist_id = 'loc'",
        )
        .get();
    expect(
      [for (final place in places) place.read<String>('song_id')],
      [songId],
    );
  }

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

  test(
    'opening a renamed album after a reset moves a single download at once',
    () async {
      serve([p, ...rest]);
      await sync();
      final file = await download('p');
      await database.libraryDao.clearLibraryData();
      serve([
        _song('p2', album: 'album2', albumName: 'New', mbid: 'm', liked: true),
        ...rest,
      ]);

      await engine.hydrateAlbum('album2');

      expect(await aliases(), {'p': 'p2'});
      expect(await downloads(), {'p2': file.path});
      expect(file.existsSync(), isTrue);
    },
    skip: !sqliteAvailable,
  );

  // Such a playlist also takes the album id off the songs it names.
  test('playlist entries without album ids keep both files', () async {
    serve([p, c, ...rest]);
    await sync();
    final files = (await download('p'), await download('c'));
    Future<void> open(String id, List<Song> songs) async {
      final playlist = Playlist(id: id, name: id, songCount: songs.length);
      api.playlists.add(playlist);
      api.playlistDetails[id] = playlist.copyWith(
        entries: [
          for (final song in songs)
            Song(
              id: song.id,
              title: song.title,
              artist: song.artist,
              artistId: song.artistId,
              duration: song.duration,
              musicBrainzId: song.musicBrainzId,
              starred: song.starred,
            ),
        ],
      );
      final state = await engine.hydratePlaylist(id);
      expect(state.status, LibrarySyncStatus.succeeded);
    }

    await open('both', [p, c]);
    await database.libraryDao.clearLibraryData();
    await open('copy', [c]);

    await expectBoth(files);
  }, skip: !sqliteAvailable);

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

  for (final reset in [null, 'the re-issue', 'the full syncs']) {
    test('a song re-issued with its renamed album merges two downloads '
        '(reset before ${reset ?? 'nothing'})', () async {
      final old = _song('p', album: 'solo', mbid: 'm');
      serve([old, ...rest]);
      await sync();
      final oldFile = await download('p');
      await choose('p');
      if (reset == 'the re-issue') {
        await database.libraryDao.clearLibraryData();
        await sync();
      }

      serve([
        _song('n1', album: 'renamed', albumName: 'Renamed', mbid: 'm'),
        ...rest,
      ]);
      expect(
        (await engine.hydrateAlbum('renamed')).status,
        LibrarySyncStatus.succeeded,
      );
      final newFile = await download('n1');
      if (reset == 'the full syncs') {
        await database.libraryDao.clearLibraryData();
      }
      await sync();
      await sync();

      await expectMerged('p', 'n1', oldFile, newFile);
      await expectChoices('n1');
    }, skip: !sqliteAvailable);
  }

  test('opening the album merges a re-issue on it that a full sync left '
      'contested', () async {
    serve([p, c, ...rest]);
    await sync();
    final oldFile = await download('p');
    final copy = await download('c');
    await choose('p');
    serve([_song('n1', albumName: 'Hits', mbid: 'm'), c, ...rest]);
    await sync();
    await sync();
    // Contested: p and c could each be the other's new id.
    expect(await aliases(), isEmpty);
    expect(
      (await database.libraryDao.getSongById('p'))!.serverDeletedAt,
      isNotNull,
    );
    final newFile = await download('n1');

    await engine.hydrateAlbum('album');

    await expectMerged('p', 'n1', oldFile, newFile, others: {'c': copy.path});
    await expectChoices('n1');
  }, skip: !sqliteAvailable);

  test('opening the album after a reset merges a re-issue on it', () async {
    serve([_song('p', mbid: 'm', liked: true), ...rest]);
    await sync();
    final oldFile = await download('p');
    await database.libraryDao.clearLibraryData();
    serve([_song('n1', mbid: 'm'), ...rest]);
    final newFile = await download('n1');
    expect(
      (await database.libraryDao.getSongById('p'))!.serverDeletedAt,
      isNull,
    );

    await engine.hydrateAlbum('album');

    await expectMerged('p', 'n1', oldFile, newFile);
  }, skip: !sqliteAvailable);

  test('a playlist entry without an album id keeps both files after a '
      'reset', () async {
    final files = await downloadBothAndReset();
    const playlist = Playlist(id: 'pl', name: 'Mix', songCount: 1);
    api.playlists.add(playlist);
    api.playlistDetails['pl'] = playlist.copyWith(
      entries: const [
        Song(
          id: 'c',
          title: 'Track',
          artist: 'Artist',
          artistId: 'artist',
          track: 1,
          duration: 100,
          musicBrainzId: 'm',
        ),
      ],
    );

    await engine.hydratePlaylist('pl');

    await expectBoth(files);
  }, skip: !sqliteAvailable);

  test('a re-issue inside an album whose answer stays short merges two '
      'downloads', () async {
    serve([_song('p', mbid: 'm', liked: true), ...rest]);
    await sync();
    final oldFile = await download('p');
    await database.libraryDao.clearLibraryData();
    serve([_song('n1', mbid: 'm'), ...rest]);
    api.albumDetails['album'] = api.albumDetails['album']!.copyWith(
      songCount: 3,
    );
    final newFile = await download('n1');

    await engine.executeSyncPlan(await repairPlanAfterDialog(database));

    await expectMerged('p', 'n1', oldFile, newFile);
  }, skip: !sqliteAvailable);

  for (final reset in [false, true]) {
    test('a song the server still lists keeps both files while its album is '
        'not listed (${reset ? 'after a reset' : 'live row'})', () async {
      final old = _song('p', album: 'solo', mbid: 'm', liked: true);
      // Enough albums for the sync to ask the server's song list.
      final more = [
        for (var i = 0; i < 6; i++) _song('x$i', album: 'x$i', title: 'X$i'),
      ];
      serve([old, c, ...rest, ...more]);
      await sync();
      final files = (await download('p'), await download('c'));
      if (reset) await database.libraryDao.clearLibraryData();

      serve([c, ...rest, ...more]);
      api.bulkSongPages[0] = [old];
      api.calls.clear();
      await sync();

      expect(api.calls, contains(startsWith('searchSongsPage')));
      await expectBoth(files);
    }, skip: !sqliteAvailable);
  }

  test('a removed song the server lists again merges two downloads', () async {
    serve([_song('p', mbid: 'm', liked: true), ...rest]);
    await sync();
    final oldFile = await download('p');
    serve(rest);
    await sync();
    await sync();
    final gone = (await database.libraryDao.getSongById('p'))!;
    expect((gone.albumId, gone.serverDeletedAt != null), (null, true));

    // Enough albums for the sync to ask the server's song list.
    serve([
      _song('n1', mbid: 'm'),
      ...rest,
      for (var i = 0; i < 8; i++) _song('x$i', album: 'x$i', title: 'X$i'),
    ]);
    api.bulkSongPages[0] = [_song('p', mbid: 'm')];
    api.calls.clear();
    final newFile = await download('n1');
    await sync();

    expect(api.calls, contains(startsWith('searchSongsPage')));
    await expectMerged('p', 'n1', oldFile, newFile);
  }, skip: !sqliteAvailable);

  test(
    'a new album id named only with punctuation merges two downloads',
    () async {
      serve([_song('p', albumName: '+', mbid: 'm'), ...rest]);
      await sync();
      final oldFile = await download('p');
      serve([_song('n1', album: 'again', albumName: '+', mbid: 'm'), ...rest]);
      final newFile = await download('n1');

      await sync();
      await sync();

      await expectMerged('p', 'n1', oldFile, newFile);
    },
    skip: !sqliteAvailable,
  );
}
