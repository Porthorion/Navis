import 'dart:async';

import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';

import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/daos/library_dao.dart';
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

  downloadRelinkTests();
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
  String title = 'Track',
  String? mbid,
  bool liked = false,
  String? albumName,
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

/// #1833: a finished download follows its song's new id at the first sync.
void downloadRelinkTests() {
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
    folder = await Directory.systemTemp.createTemp('navis_relink_');
    // A download under `audio` is app-owned: a missing one may be forgotten.
    final original = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _SupportPath(folder.path);
    addTearDown(() => PathProviderPlatform.instance = original);
  });
  tearDown(() async {
    await database.close();
    await folder.delete(recursive: true);
  });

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
    api.fastPathPages[0] = albums;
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

  Future<File> download(String songId, {bool onDisk = true}) async {
    final file = File('${folder.path}/audio/$songId.mp3');
    if (onDisk) {
      await file.create(recursive: true);
      await file.writeAsString('audio');
    }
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
  Future<List<String>> songIds() async => [
    for (final row in await database.select(database.songsTable).get()) row.id,
  ]..sort();
  Future<List<String>> entries() async => [
    for (final row
        in await database.select(database.libraryRecoveryReviewTable).get())
      '${row.entityType} ${row.oldId} ${row.reason}',
  ];
  Future<void> reset() => database.libraryDao.clearLibraryData();

  /// The first sync after an id change only sets the old row aside, with or
  /// without a reset: its file, row and Downloads entry are all still there.
  Future<void> setAsideSync(File file, [String id = 'p']) async {
    await sync();
    expect((await downloads())[id], file.path);
    expect(file.existsSync(), isTrue);
    expect(await songIds(), contains(id));
    expect(await aliases(), isEmpty);
  }

  for (final resetFirst in [false, true]) {
    for (final liked in [false, true]) {
      test('a downloaded song follows its new id, reset=$resetFirst, '
          'liked=$liked', () async {
        serve([_song('p', liked: liked)]);
        await sync();
        final file = await download('p');
        serve([_song('n1', liked: liked)]);
        if (resetFirst) await reset();
        await setAsideSync(file);
        await sync();

        expect(await downloads(), {'n1': file.path});
        expect(file.existsSync(), isTrue);
        expect(await songIds(), ['n1']);
        expect(await entries(), isEmpty);
      }, skip: !sqliteAvailable);
    }

    test('two old downloads for one new song are both left alone, '
        'reset=$resetFirst', () async {
      serve([_song('p'), _song('p2')]);
      await sync();
      final first = await download('p');
      final second = await download('p2');
      serve([_song('n1')]);
      if (resetFirst) await reset();
      await sync();
      await sync();

      expect(await aliases(), isEmpty);
      expect(await downloads(), {'p': first.path, 'p2': second.path});
      expect(first.existsSync() && second.existsSync(), isTrue);
      expect(await entries(), isEmpty);
    }, skip: !sqliteAvailable);

    // The new id's row is what a reset before this fix left behind.
    for (final newOnDisk in [true, false]) {
      test('the new id has its own download, reset=$resetFirst, '
          'its file there=$newOnDisk', () async {
        serve([_song('p')]);
        await sync();
        final old = await download('p');
        final own = await download('n1', onDisk: newOnDisk);
        serve([_song('n1')]);
        if (resetFirst) await reset();
        await setAsideSync(old);
        await sync();

        final rows = await downloads();
        expect(rows.keys, ['n1']);
        expect(File(rows['n1']!).existsSync(), isTrue);
        expect(rows['n1'], newOnDisk ? own.path : old.path);
      }, skip: !sqliteAvailable);
    }

    test('a downloaded song that left the server keeps its file and is not '
        'listed, reset=$resetFirst', () async {
      serve([_song('p', liked: true), _song('q', title: 'Other')]);
      await sync();
      final file = await download('p');
      serve([_song('q', title: 'Other')]);
      if (resetFirst) await reset();
      await sync();

      expect(await downloads(), {'p': file.path});
      final row = await database.libraryDao.getSongById('p');
      expect(row?.serverDeletedAt, isNotNull);
      expect(file.existsSync(), isTrue);
      expect(await entries(), isEmpty);

      // A finished download is still not listed at the next comparison.
      await sync();
      expect(await entries(), isEmpty);
    }, skip: !sqliteAvailable);
  }

  test('after a reset a download with the same id is only a kept reference '
      'until the sync', () async {
    serve([_song('p'), _song('q', title: 'Other')]);
    await sync();
    final file = await download('p');
    await reset();

    final dao = database.libraryDao;
    expect(await songIds(), ['p']);
    expect(await dao.getSongsSorted(SongSortOrder.name), isEmpty);
    expect(await dao.getRandomSongs(10), isEmpty);
    expect(await dao.watchAllAlbums().first, isEmpty);
    expect(await dao.watchArtists().first, isEmpty);
    expect(await dao.watchAlbumCount().first, 0);
    expect(await dao.watchSongsByAlbum('album').first, isEmpty);
    expect(await dao.watchSongsByArtist('artist').first, isEmpty);
    expect(await dao.searchSongsLocal('Track'), isEmpty);
    expect(await dao.searchAlbumsLocal('Name'), isEmpty);
    expect(await dao.searchArtistsLocal('Artist'), isEmpty);
    expect(await entries(), isEmpty);

    await sync();

    final row = (await dao.getSongById('p'))!;
    expect(row.isProvisional, isFalse);
    expect(row.catalogAvailability, isNull);
    expect(row.serverDeletedAt, isNull);
    expect(await songIds(), ['p', 'q']);
    expect(await downloads(), {'p': file.path});
    expect(await entries(), isEmpty);
  }, skip: !sqliteAvailable);

  // The first sync after the reset has failed or not run yet, so one album or
  // playlist is loaded on its own.
  Future<void> open(String entry, Song song) async {
    final album = Album(
      id: song.albumId!,
      name: 'Name ${song.albumId}',
      artistId: 'artist',
      artist: 'Artist',
      songCount: 1,
      songs: [song],
    );
    api.albumDetails[album.id] = album;
    final LibrarySyncState state;
    if (entry == 'album') {
      state = await engine.hydrateAlbum(album.id);
    } else if (entry == 'playlist') {
      api.playlists
        ..clear()
        ..add(const Playlist(id: 'pl', name: 'Mix', songCount: 1));
      api.playlistDetails['pl'] = Playlist(
        id: 'pl',
        name: 'Mix',
        songCount: 1,
        entries: [song],
      );
      state = await engine.hydratePlaylist('pl');
    } else {
      // The incremental path: an album header still waiting for its songs.
      final server = await database.serverDao.getRetainedServer();
      await database
          .into(database.albumsTable)
          .insertOnConflictUpdate(
            AlbumsTableCompanion.insert(
              id: album.id,
              name: album.name,
              serverId: Value(server!.id),
              songCount: const Value(1),
              songsHydrated: const Value(false),
              // A header the server listed again after the reset.
              isProvisional: const Value(false),
              catalogAvailability: const Value(null),
            ),
          );
      state = await engine.executeSyncPlan(
        syncPlanForTest(LibrarySyncPlanKind.targetedHydration),
      );
    }
    expect(
      state.status,
      LibrarySyncStatus.succeeded,
      reason: state.errorMessage,
    );
    final row = await database.libraryDao.getSongById(song.id);
    expect(row?.isProvisional, isFalse);
    expect(row?.catalogAvailability, isNull);
  }

  for (final entry in ['playlist', 'album', 'pending hydration']) {
    for (final (copyDownloaded, liked) in [
      (false, false),
      (true, false),
      (true, true),
    ]) {
      test('a copy opened by $entry after a reset leaves the download, '
          'copy downloaded=$copyDownloaded, liked=$liked', () async {
        final original = _song('p', mbid: 'm', liked: liked);
        final copy = _song('c', album: 'comp', mbid: 'm');
        serve([original, copy]);
        await sync();
        final files = {'p': await download('p')};
        if (copyDownloaded) files['c'] = await download('c');
        final kept = {for (final e in files.entries) e.key: e.value.path};
        await reset();

        Future<void> expectUntouched() async {
          expect(await aliases(), isEmpty);
          expect(await downloads(), kept);
          expect(files.values.every((file) => file.existsSync()), isTrue);
          expect(await songIds(), ['c', 'p']);
        }

        await open(entry, copy);
        await expectUntouched();
        await sync();
        await expectUntouched();
      }, skip: !sqliteAvailable);
    }

    test('a downloaded song opened by $entry after a reset is a song '
        'again', () async {
      serve([_song('p', mbid: 'm')]);
      await sync();
      final file = await download('p');
      await reset();

      await open(entry, _song('p', mbid: 'm'));

      expect(await downloads(), {'p': file.path});
      expect(file.existsSync(), isTrue);
    }, skip: !sqliteAvailable);
  }

  for (final entry in ['playlist', 'album', 'pending hydration']) {
    // [starMoved]: whether the server itself stars the new id. Never assumed.
    for (final (mbid, liked, starMoved) in [
      ('m', false, false),
      ('m', true, true),
      ('m', true, false),
      (null, false, false),
    ]) {
      test('a new id opened by $entry after a reset gets the download at the '
          'sync, mbid=$mbid, liked=$liked, star moved=$starMoved', () async {
        serve([_song('p', mbid: mbid, liked: liked)]);
        await sync();
        final file = await download('p');
        final renamed = _song('n1', mbid: mbid, liked: starMoved);
        serve([renamed]);
        await reset();
        await open(entry, renamed);
        expect(await downloads(), {'p': file.path});
        expect(await songIds(), ['n1', 'p']);
        await setAsideSync(file);
        await sync();

        expect(await downloads(), {'n1': file.path});
        expect(file.existsSync(), isTrue);
        expect(await songIds(), ['n1']);
        final row = await database.libraryDao.getSongById('n1');
        expect(row?.starred, liked ? isNotNull : isNull);
      }, skip: !sqliteAvailable);
    }
  }

  // The control of the unstarred case above: nothing is opened first.
  test('a liked download keeps its like at the sync after a reset when the '
      'server did not move the star', () async {
    serve([_song('p', mbid: 'm', liked: true)]);
    await sync();
    final file = await download('p');
    serve([_song('n1', mbid: 'm')]);
    await reset();
    await setAsideSync(file);
    await sync();

    expect(await downloads(), {'n1': file.path});
    final row = await database.libraryDao.getSongById('n1');
    expect(row?.starred, isNotNull);
  }, skip: !sqliteAvailable);

  test('a liked song without a download follows its new id at the first sync '
      'after a reset', () async {
    serve([_song('p', mbid: 'm', liked: true)]);
    await sync();
    serve([_song('n1', mbid: 'm')]);
    await reset();
    await sync();

    expect(await songIds(), ['n1']);
    final row = await database.libraryDao.getSongById('n1');
    expect(row?.starred, isNotNull);
  }, skip: !sqliteAvailable);

  test('a second copy does not take the download of a live id', () async {
    serve([_song('p', mbid: 'm')]);
    await sync();
    final file = await download('p');
    serve([_song('p', mbid: 'm'), _song('n1', album: 'best', mbid: 'm')]);
    await reset();
    await sync();

    expect(await aliases(), isEmpty);
    expect(await downloads(), {'p': file.path});
    expect(await entries(), isEmpty);
  }, skip: !sqliteAvailable);

  test(
    'a download whose file is gone goes with its song after a reset',
    () async {
      serve([_song('p'), _song('q', title: 'Other')]);
      await sync();
      await download('p', onDisk: false);
      serve([_song('q', title: 'Other')]);
      await reset();
      await sync();

      expect(await songIds(), ['q']);
      expect(await downloads(), isEmpty);
      expect(await entries(), isEmpty);
    },
    skip: !sqliteAvailable,
  );

  for (final resetFirst in [false, true]) {
    test('a download whose file is gone goes with its old id, '
        'reset=$resetFirst', () async {
      serve([_song('p')]);
      await sync();
      await download('p', onDisk: false);
      serve([_song('n1')]);
      if (resetFirst) await reset();
      await sync();
      await sync();

      expect(await songIds(), ['n1']);
      expect(await downloads(), isEmpty);
    }, skip: !sqliteAvailable);
  }

  // A download's file is never deleted, and a download never moves, because
  // one run did not see its song. p has a copy c on a compilation.
  final p = _song('p', mbid: 'm');
  final c = _song('c', album: 'comp', mbid: 'm');
  final rest = [
    _song('q', title: 'Other'),
    // Keeps the large-deletion guard out of the way.
    for (var i = 0; i < 60; i++) _song('f$i', album: 'fill', title: 'F$i'),
  ];

  // getAlbum decides: the album list carries no songs.
  void serveHeaders(List<Song> songs) {
    serve(songs);
    api.fastPathPages[0] = [
      for (final album in api.fastPathPages[0]!)
        album.copyWith(songs: const <Song>[]),
    ];
  }

  void heal() {
    api.albumErrors.clear();
    api.bulkSongPages.clear();
    api.fastPathErrors.clear();
  }

  final bad = <String, (bool, void Function())>{
    'no reset, p omitted': (false, () => serveHeaders([c, ...rest])),
    'reset, p omitted': (true, () => serveHeaders([c, ...rest])),
    'reset, album timeout': (
      true,
      () => api.albumErrors['album'] = TimeoutException('t'),
    ),
    'reset, short album': (
      true,
      () => api.albumDetails['album'] = api.albumDetails['album']!.copyWith(
        songs: [rest.first],
      ),
    ),
    'reset, short album listing p': (
      true,
      () => api.albumDetails['album'] = api.albumDetails['album']!.copyWith(
        songCount: 3,
      ),
    ),
    'reset, index lists p': (
      true,
      () {
        api.albumErrors['album'] = TimeoutException('t');
        api.bulkSongPages[0] = [p, c, ...rest];
      },
    ),
    'reset, artist pages omit the album': (
      true,
      () {
        api.fastPathErrors[0] = const SubsonicNotFoundException(message: 'no');
        api.artistDetails['artist'] = api.artists.single.copyWith(
          albums: [
            for (final album in api.albumDetails.values)
              if (album.id != 'album') album,
          ],
        );
      },
    ),
  };

  for (final MapEntry(key: name, value: (resetFirst, broken)) in bad.entries) {
    for (final (copyDownloaded, liked, times) in [
      (true, false, 1),
      (false, false, 1),
      (false, true, 1),
      (true, false, 2),
      (false, false, 2),
    ]) {
      // Two omissions are a removal, with or without a reset (below).
      if (times == 2 &&
          (!resetFirst || const ['reset, p omitted'].contains(name))) {
        continue;
      }
      test('$name, $times time(s), copy downloaded=$copyDownloaded, '
          'liked=$liked: the downloads stay', () async {
        final original = p.copyWith(starred: liked ? DateTime.utc(2026) : null);
        serveHeaders([original, c, ...rest]);
        await sync();
        final files = {'p': await download('p')};
        if (copyDownloaded) files['c'] = await download('c');
        final kept = {for (final e in files.entries) e.key: e.value.path};
        if (resetFirst) await reset();

        Future<void> expectUntouched() async {
          expect(await downloads(), kept);
          expect(files.values.every((file) => file.existsSync()), isTrue);
          expect(await aliases(), isEmpty);
        }

        for (var i = 0; i < times; i++) {
          broken();
          await sync();
          await expectUntouched();
          heal();
        }
        serveHeaders([original, c, ...rest]);
        await sync();

        await expectUntouched();
        final row = (await database.libraryDao.getSongById('p'))!;
        expect(row.isProvisional, isFalse);
        expect(row.serverDeletedAt, isNull);
      }, skip: !sqliteAvailable);
    }
  }

  for (final resetFirst in [false, true]) {
    for (final copyDownloaded in [true, false]) {
      test('p gone for good, reset=$resetFirst, copy '
          'downloaded=$copyDownloaded: no file is deleted', () async {
        serve([p, c, ...rest]);
        await sync();
        final files = [await download('p')];
        if (copyDownloaded) files.add(await download('c'));
        serve([c, ...rest]);
        if (resetFirst) await reset();
        for (var i = 0; i < 3; i++) {
          await sync();
        }

        expect(files.every((file) => file.existsSync()), isTrue);
        // Only a copy without its own file takes the download.
        expect(
          (await downloads()).keys,
          unorderedEquals(copyDownloaded ? ['p', 'c'] : ['c']),
        );
      }, skip: !sqliteAvailable);
    }
  }

  // The second omission is a removal, and the copy takes over a download it
  // does not have itself. The file stays. A reset changes nothing here.
  for (final resetFirst in [false, true]) {
    for (final copyDownloaded in [true, false]) {
      test('p omitted twice, reset=$resetFirst, copy '
          'downloaded=$copyDownloaded: no file is deleted', () async {
        serve([p, c, ...rest]);
        await sync();
        final files = [await download('p')];
        if (copyDownloaded) files.add(await download('c'));
        serve([c, ...rest]);
        if (resetFirst) await reset();
        await setAsideSync(files.first);
        await sync();
        serve([p, c, ...rest]);
        await sync();

        expect(files.every((file) => file.existsSync()), isTrue);
        expect(
          (await downloads()).keys,
          unorderedEquals(copyDownloaded ? ['p', 'c'] : ['c']),
        );
      }, skip: !sqliteAvailable);
    }
  }

  for (final (name, albumName, newDownloaded) in [
    ('same album name', 'Name album', false),
    ('same album name, new id downloaded', 'Name album', true),
    ('renamed album', 'Renamed', false),
  ]) {
    test('new song and album ids after a reset, $name: linked at the second '
        'sync', () async {
      serve([p]);
      await sync();
      final old = await download('p');
      final own = newDownloaded ? await download('n1') : null;
      serve([_song('n1', album: 'a2', albumName: albumName, mbid: 'm')]);
      await reset();
      await setAsideSync(old);
      await sync();

      expect(await songIds(), ['n1']);
      expect(await downloads(), {'n1': (own ?? old).path});
      expect((own ?? old).existsSync(), isTrue);
    }, skip: !sqliteAvailable);
  }

  // Artist pages decide which albums there are, and list only [listed].
  void artistPages(List<String> listed) {
    api.fastPathErrors[0] = const SubsonicNotFoundException(message: 'no');
    api.artistDetails['artist'] = api.artists.single.copyWith(
      albums: [for (final id in listed) api.albumDetails[id]!],
    );
  }

  // The old album id is never listed again once the server changed its ids.
  test('new song and album ids after a reset, artist pages: the download goes '
      'on waiting, file and Downloads entry kept', () async {
    serve([p]);
    await sync();
    final file = await download('p');
    serve([_song('n1', album: 'a2', albumName: 'Name album', mbid: 'm')]);
    artistPages(['a2']);
    await reset();
    await setAsideSync(file);
    await setAsideSync(file);

    final row = (await database.libraryDao.getSongById('p'))!;
    expect(row.catalogAvailability, CatalogAvailability.pendingRebuild.name);
    expect(row.serverDeletedAt, isNull);
  }, skip: !sqliteAvailable);

  test('artist pages omit the album, an edition of the same name is listed, '
      'both downloaded: both files stay', () async {
    final e = _song('e', album: 'edition', albumName: 'Name album', mbid: 'm');
    serve([p, e, ...rest]);
    await sync();
    final first = await download('p');
    final second = await download('e');
    serve([p, e, ...rest]);
    artistPages(['edition', 'fill']);
    await reset();
    // At the second sync the edition is a library song that could claim p.
    await sync();
    await sync();

    expect(await downloads(), {'p': first.path, 'e': second.path});
    expect(first.existsSync() && second.existsSync(), isTrue);
    expect(await aliases(), isEmpty);
  }, skip: !sqliteAvailable);

  test('two downloads, same album name, one omission after a reset', () async {
    final e = _song('e', album: 'edition', albumName: 'Name album', mbid: 'm');
    serve([p, e, ...rest]);
    await sync();
    final first = await download('p');
    await download('e');
    await reset();
    await open('playlist', e);
    serve([e, ...rest]);
    await sync();
    expect(first.existsSync(), isTrue);

    serve([p, e, ...rest]);
    await sync();
    expect((await downloads()).keys, unorderedEquals(['p', 'e']));
    expect(await aliases(), isEmpty);
  }, skip: !sqliteAvailable);

  test('a playlist opened after one omission does not delete a download of a '
      'same-named edition', () async {
    final e = _song('e', album: 'edition', albumName: 'Name album', mbid: 'm');
    serve([p, e, ...rest]);
    await sync();
    final first = await download('p');
    final second = await download('e');
    await reset();
    serve([e, ...rest]);
    await sync();
    await open('playlist', e);

    expect(first.existsSync() && second.existsSync(), isTrue);
    expect(await downloads(), {'p': first.path, 'e': second.path});
  }, skip: !sqliteAvailable);

  test(
    'an album like stays when one list omits the album after a reset',
    () async {
      final e = _song(
        'e',
        album: 'edition',
        albumName: 'Name album',
        mbid: 'm',
      );
      final fill = rest.skip(1).toList(); // not q, which is on album A
      serve([p, e, ...fill]);
      final a = api.albumDetails['album']!.copyWith(
        starred: DateTime.utc(2026),
        userRating: 4,
      );
      api.albumDetails['album'] = a;
      api.fastPathPages[0] = [
        for (final x in api.fastPathPages[0]!)
          if (x.id == 'album') a else x,
      ];
      api.starredContent = StarredContent(albums: [a]);
      final listed = [...api.fastPathPages[0]!];
      await sync();
      await download('p');
      await reset();
      api.fastPathPages[0] = [
        for (final x in api.fastPathPages[0]!)
          if (x.id != 'album') x,
      ];
      await sync();
      expect(await database.starSyncDao.getPendingActions(), isEmpty);
      expect(
        (await database.libraryDao.getAlbumById('edition'))!.starred,
        isNull,
      );

      api.fastPathPages[0] = listed;
      await sync();
      final liked = (await database.libraryDao.getAlbumById('album'))!;
      expect(liked.starred, isNotNull);
      expect(liked.userRating, 4);
      expect(
        (await database.libraryDao.getAlbumById('edition'))!.starred,
        isNull,
      );
      expect(await database.starSyncDao.getPendingActions(), isEmpty);
    },
    skip: !sqliteAvailable,
  );

  test('signing out still removes a downloaded song', () async {
    serve([_song('p')]);
    await sync();
    await download('p');
    await reset();

    await database.serverDao.clearServer(emptyLibrary: true);

    expect(await songIds(), isEmpty);
  }, skip: !sqliteAvailable);
}
