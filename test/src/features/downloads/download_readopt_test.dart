import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/lrclib_client.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';
import 'package:navis/src/features/downloads/data/permanent_download_import_service.dart';
import 'package:path/path.dart' as p;

import '../../../helpers/expect_owned.dart';
import '../../../helpers/test_database.dart';
import '../../../helpers/only_source.dart';

class _MockCacheManager extends Mock implements BaseCacheManager;

/// Re-adoption after a database repair (#964 P3a): the fresh database does not
/// know the files under the default download folder. Matches are adopted, every
/// other file is registered in place as a "Not on your server" download, and
/// only then does `<db>.readopt` go away so the orphan sweep may run again.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NavisDatabase database;
  late Directory root;
  late File databaseFile;
  late Directory permanent;
  final services = <DownloadService>[];

  DownloadService buildService({
    String profile = 'https://h|u',
    bool customEnabled = false,
    String? customPath,
  }) {
    final service = DownloadService(
      appSettingsDao: database.appSettingsDao,
      cacheDao: database.cacheDao,
      downloadQueueDao: database.downloadQueueDao,
      libraryDao: database.libraryDao,
      sourceFor: onlySource(() => null),
      isConnected: () => false,
      readWifiOnly: () => false,
      readIsWifi: () => true,
      readCustomDownloadFolderEnabled: () => customEnabled,
      readCustomDownloadFolderPath: () => customPath,
      lrclibClient: LrclibClient(),
      readCoverArtCacheManager: _MockCacheManager.new,
      artworkStore: PermanentArtworkStore(
        readApplicationSupportDirectory: () async => root,
      ),
      readLocalizations: () => throw StateError('unexpected locale read'),
      readApplicationSupportDirectory: () async => root,
      readDatabaseFile: () async => databaseFile,
      readProfileIdentity: () => profile,
    );
    services.add(service);
    return service;
  }

  PermanentDownloadImportService importer(String profile) =>
      PermanentDownloadImportService(
        cacheDao: database.cacheDao,
        libraryDao: database.libraryDao,
        readProfileIdentity: () => profile,
      );

  File put(String relative, [List<int> bytes = const <int>[1, 2, 3, 4]]) =>
      File(p.joinAll([permanent.path, ...relative.split('/')]))
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);

  /// A FLAC with only a Vorbis comment block.
  List<int> flac(Map<String, String> comments) {
    final body = BytesBuilder();
    void le32(int v) =>
        body.add([v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >> 24) & 255]);
    final vendor = utf8.encode('navis');
    le32(vendor.length);
    body.add(vendor);
    le32(comments.length);
    for (final entry in comments.entries) {
      final bytes = utf8.encode('${entry.key}=${entry.value}');
      le32(bytes.length);
      body.add(bytes);
    }
    final block = body.toBytes();
    return [
      ...'fLaC'.codeUnits,
      0x84,
      (block.length >> 16) & 255,
      (block.length >> 8) & 255,
      block.length & 255,
      ...block,
    ];
  }

  Future<void> record(String profile, File file, String id, String format) =>
      importer(profile).recordDownloaded(
        root: permanent,
        file: file,
        songId: id,
        format: format,
      );

  Future<List<SongsTableData>> unmatchedRows() async => (await (database.select(
    database.songsTable,
  )..where((t) => t.serverDeletedAt.isNotNull())).get()).toList();

  Future<SongsTableData> songByPath(String relative) async {
    final path = p.joinAll([permanent.path, ...relative.split('/')]);
    final track = (await database.cacheDao.getPermanentEntries()).firstWhere(
      (e) => e.filePath == path,
    );
    return (await database.libraryDao.getSongById(track.songId))!;
  }

  String localId(String relative) =>
      'local-file-${sha256.convert(utf8.encode(relative)).toString().substring(0, 16)}';

  File marker() => File('${databaseFile.path}.readopt');

  setUp(() async {
    database = createTestDatabase();
    root = await Directory.systemTemp.createTemp('navis-readopt-p3a-');
    databaseFile = File(p.join(root.path, 'navis.sqlite.sqlite'));
    permanent = Directory(p.join(root.path, 'audio', 'permanent'))
      ..createSync(recursive: true);
    marker().writeAsStringSync('');
    // Downloads are adopted only after a sign-in. Not id 1, on purpose.
    await database.customStatement(
      'INSERT INTO server_config (id, url, username, api_version) '
      "VALUES (7, 'https://h', 'u', '1.16.1')",
    );
    await database.libraryDao.upsertSongs(<SongsTableCompanion>[
      SongsTableCompanion.insert(
        id: 'song-1',
        title: 'Hello Miss Johnson',
        artistName: const Value('Jack Harlow'),
        suffix: const Value('mp3'),
      ),
      SongsTableCompanion.insert(
        id: 'song-2',
        title: 'Flac Song',
        artistName: const Value('Tagger'),
        suffix: const Value('flac'),
      ),
    ]);
  });

  tearDown(() async {
    for (final service in services) {
      await service.stop();
    }
    services.clear();
    // A test may leave a folder unreadable.
    for (final dir
        in permanent.existsSync()
            ? permanent.listSync().whereType<Directory>()
            : const <Directory>[]) {
      Process.runSync('chmod', ['755', dir.path]);
    }
    await database.close();
    await root.delete(recursive: true);
  });

  test(
    'proof B: a differently spelled profile still adopts everything',
    () async {
      final mp3 = put('Jack Harlow/Hello Miss Johnson.mp3');
      final tagged = put('Tagger/Flac Song.flac', flac({'TITLE': 'Flac Song'}));
      await record('https://h|u', mp3, 'song-1', 'mp3');
      await record('https://h|u', tagged, 'song-2', 'flac');

      await buildService(profile: 'http://h|u')
          .readoptAfterRepair(registerUnmatched: true);

      final entries = {
        for (final e in await database.cacheDao.getPermanentEntries())
          e.songId: e.filePath,
      };
      expect(entries, {'song-1': mp3.path, 'song-2': tagged.path});
      expect(await unmatchedRows(), isEmpty);
      expect(marker().existsSync(), isFalse);
    },
  );

  test('proof C: duplicates and hash-suffixed files are kept as unmatched, '
      'and the sweep only removes partials', () async {
    await database.libraryDao.upsertSongs(<SongsTableCompanion>[
      SongsTableCompanion.insert(
        id: 'intro-1',
        title: 'Intro',
        artistName: const Value('Band'),
        suffix: const Value('mp3'),
      ),
      SongsTableCompanion.insert(
        id: 'intro-2',
        title: 'Intro',
        artistName: const Value('Band'),
        suffix: const Value('mp3'),
      ),
    ]);
    final good = put('Jack Harlow/Hello Miss Johnson.mp3');
    final dup = put('Band/Intro.mp3');
    final suffixed = put('Band/Intro [cf02869b].mp3', [9, 9, 9]);
    final partial = put('Band/Other.mp3.navis-part');

    await buildService().readoptAfterRepair(registerUnmatched: true);

    expect(marker().existsSync(), isFalse);
    final entries = await database.cacheDao.getPermanentEntries();
    expect(entries.map((e) => e.filePath), containsAll([good.path, dup.path]));
    expect(entries, hasLength(3));
    for (final path in [dup.path, suffixed.path]) {
      final row = entries.firstWhere((e) => e.filePath == path);
      expect(row.cacheType, CacheType.permanent);
      expect(row.downloadStatus, DownloadStatus.complete);
      expect(row.fileSize, File(path).lengthSync());
      expect(row.format, 'mp3');
    }
    final unmatched = await songByPath('Band/Intro [cf02869b].mp3');
    expect(unmatched.serverDeletedAt, isNotNull);
    expect(
      unmatched.catalogAvailability,
      CatalogAvailability.confirmedMissing.name,
    );
    expect(unmatched.albumId, isNull);
    expect(unmatched.artistId, isNull);
    expect(unmatched.isProvisional, isFalse);
    expect(unmatched.isExternal, isFalse);
    // The ambiguous file did not get either candidate.
    expect((await songByPath('Band/Intro.mp3')).id, startsWith('local-file-'));
    expect(await database.libraryDao.getSongById('intro-1'), isNotNull);
    // The unmatched rows the import registered too.
    await expectOwned(database, tables: {'songs'});

    await buildService().start();
    expect(
      [good, dup, suffixed].map((f) => f.existsSync()),
      everyElement(isTrue),
    );
    expect(partial.existsSync(), isFalse);
  });

  test('a filename-only match is registered, not committed', () async {
    final loose = put('Hello Miss Johnson.mp3');

    await buildService().readoptAfterRepair(registerUnmatched: true);

    final entries = await database.cacheDao.getPermanentEntries();
    expect(entries, hasLength(1));
    expect(entries.single.songId, isNot('song-1'));
    expect(entries.single.filePath, loose.path);
    final row = await songByPath('Hello Miss Johnson.mp3');
    expect(row.title, 'Hello Miss Johnson');
    expect(row.artistName, isNull);
    expect(
      (await database.libraryDao.getSongById('song-1'))!.serverDeletedAt,
      isNull,
    );
  });

  test('ids: a free manifest id is kept, a duplicate or a catalog collision '
      'gets a stable local id', () async {
    await database.libraryDao.upsertSongs(<SongsTableCompanion>[
      SongsTableCompanion.insert(
        id: 'taken-1',
        title: 'Taken',
        artistName: const Value('Other'),
        suffix: const Value('mp3'),
      ),
    ]);
    final first = put('Foo/Bar.mp3');
    final second = put('Foo/Bar [aaaaaaaa].mp3');
    final collide = put('Zed/Zip.mp3');
    await record('https://h|u', first, 'old-id-1', 'mp3');
    await record('https://h|u', second, 'old-id-1', 'mp3');
    await record('https://h|u', collide, 'taken-1', 'mp3');
    // The size no longer matches the manifest record: no match for taken-1.
    collide.writeAsBytesSync([1, 2, 3, 4, 5, 6]);

    await buildService().readoptAfterRepair(registerUnmatched: true);

    // Files are visited in path order: the first one takes the old id.
    expect((await songByPath('Foo/Bar [aaaaaaaa].mp3')).id, 'old-id-1');
    expect((await songByPath('Foo/Bar.mp3')).id, localId('Foo/Bar.mp3'));
    expect((await songByPath('Zed/Zip.mp3')).id, localId('Zed/Zip.mp3'));
    final taken = (await database.libraryDao.getSongById('taken-1'))!;
    expect(taken.title, 'Taken');
    expect(taken.serverDeletedAt, isNull);
    expect(marker().existsSync(), isFalse);
  });

  test(
    'a file whose song is already downloaded elsewhere is kept too',
    () async {
      final already = put('Jack Harlow/Hello Miss Johnson.mp3');
      final stale = put('Old/Hello Miss Johnson copy.mp3');
      await database.cacheDao.upsertCachedTracks([
        CachedTracksTableCompanion.insert(
          songId: 'song-1',
          filePath: already.path,
          fileSize: 4,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      ]);
      await record('https://h|u', stale, 'song-1', 'mp3');

      await buildService().readoptAfterRepair(registerUnmatched: true);

      final paths = (await database.cacheDao.getPermanentEntries()).map(
        (e) => e.filePath,
      );
      expect(paths, containsAll([already.path, stale.path]));
      expect(
        (await songByPath('Old/Hello Miss Johnson copy.mp3')).id,
        localId('Old/Hello Miss Johnson copy.mp3'),
      );
      expect(marker().existsSync(), isFalse);
    },
  );

  test(
    'two files recognized as the same song: one adopted, one kept',
    () async {
      final a = put('Jack Harlow/Hello Miss Johnson.mp3');
      final b = put('Jack Harlow/Hello Miss Johnson [bbbbbbbb].mp3');
      await record('https://h|u', a, 'song-1', 'mp3');
      await record('https://h|u', b, 'song-1', 'mp3');

      await buildService().readoptAfterRepair(registerUnmatched: true);

      final entries = await database.cacheDao.getPermanentEntries();
      expect(entries.map((e) => e.filePath), containsAll([a.path, b.path]));
      expect(entries.where((e) => e.songId == 'song-1'), hasLength(1));
      expect(marker().existsSync(), isFalse);
    },
  );

  test('metadata: FLAC tags, file name and folder', () async {
    final tagged = put(
      'Somewhere/x.flac',
      flac({
        'TITLE': 'Real Title',
        'ARTIST': 'Real Artist',
        'ALBUM': 'Real Album',
        'TRACKNUMBER': '3/12',
        'DISCNUMBER': '1',
        'MUSICBRAINZ_TRACKID': 'mbid-1',
      }),
    );
    put('Band/Intro [cf02869b].mp3', List<int>.filled(7, 1));
    put('Root Song.mp3');

    await buildService().readoptAfterRepair(registerUnmatched: true);

    final flacRow = await songByPath('Somewhere/x.flac');
    expect(flacRow.title, 'Real Title');
    expect(flacRow.artistName, 'Real Artist');
    expect(flacRow.albumName, 'Real Album');
    expect(flacRow.track, 3);
    expect(flacRow.discNumber, 1);
    expect(flacRow.recordingMbid, 'mbid-1');
    expect(flacRow.suffix, 'flac');
    expect(flacRow.contentType, 'audio/flac');
    expect(flacRow.size, tagged.lengthSync());
    expect(flacRow.duration, isNull);
    final mp3 = await songByPath('Band/Intro [cf02869b].mp3');
    expect(mp3.title, 'Intro');
    expect(mp3.artistName, 'Band');
    expect(mp3.contentType, 'audio/mpeg');
    final rootRow = await songByPath('Root Song.mp3');
    expect(rootRow.title, 'Root Song');
    expect(rootRow.artistName, isNull);
  });

  test(
    'an inaccessible file keeps .readopt; the re-run registers nothing twice',
    () async {
      put('Fine/One.mp3');
      put('Locked/Two.mp3');
      final locked = Directory(p.join(permanent.path, 'Locked'));
      Process.runSync('chmod', ['000', locked.path]);

      final service = buildService();
      await service.readoptAfterRepair(registerUnmatched: true);
      expect(marker().existsSync(), isTrue);
      expect(await database.cacheDao.getPermanentEntries(), hasLength(1));

      await service.readoptAfterRepair(registerUnmatched: true);
      expect(await database.cacheDao.getPermanentEntries(), hasLength(1));
      expect(await unmatchedRows(), hasLength(1));

      Process.runSync('chmod', ['755', locked.path]);
      await service.readoptAfterRepair(registerUnmatched: true);
      expect(await database.cacheDao.getPermanentEntries(), hasLength(2));
      expect(await unmatchedRows(), hasLength(2));
      expect(marker().existsSync(), isFalse);
    },
    skip: Platform.isWindows,
  );

  test(
    'an incomplete sync commits matches, registers nothing, keeps the marker',
    () async {
      final good = put('Jack Harlow/Hello Miss Johnson.mp3');
      put('Mystery/Unknown.mp3');

      final service = buildService();
      await service.readoptAfterRepair(registerUnmatched: false);

      final entries = await database.cacheDao.getPermanentEntries();
      expect(entries.map((e) => e.filePath), [good.path]);
      expect(await unmatchedRows(), isEmpty);
      expect(marker().existsSync(), isTrue);

      await service.readoptAfterRepair(registerUnmatched: true);
      expect(await database.cacheDao.getPermanentEntries(), hasLength(2));
      expect(marker().existsSync(), isFalse);
    },
  );

  test(
    'the default root is used even with a stale custom-folder flag',
    () async {
      final custom = Directory(p.join(root.path, 'custom'))..createSync();
      final foreign = File(p.join(custom.path, 'Foreign.mp3'))
        ..writeAsBytesSync([1]);
      final good = put('Jack Harlow/Hello Miss Johnson.mp3');

      await buildService(
        customEnabled: true,
        customPath: custom.path,
      ).readoptAfterRepair(registerUnmatched: true);

      final entries = await database.cacheDao.getPermanentEntries();
      expect(entries.map((e) => e.filePath), [good.path]);
      expect(foreign.existsSync(), isTrue);
      expect(marker().existsSync(), isFalse);
    },
  );

  test('only audio files are registered; other files are left alone', () async {
    final document = put('Documents/taxes.pdf');
    final audio = put('Mystery/Unknown.flac');

    await buildService().readoptAfterRepair(registerUnmatched: true);

    final entries = await database.cacheDao.getPermanentEntries();
    expect(entries.map((e) => e.filePath), [audio.path]);
    expect(document.existsSync(), isTrue);
    // A file that is not registered must not hold the sweep off forever.
    expect(marker().existsSync(), isFalse);
  });

  test('every audio format the server may serve is registered', () async {
    final audio = [
      for (final ext in ['wma', 'mpc', 'oga', 'webm', 'ape'])
        put('Mystery/Track.$ext'),
    ];
    final pdf = put('Documents/taxes.pdf');
    final jpg = put('Documents/photo.jpg');

    await buildService().readoptAfterRepair(registerUnmatched: true);

    final entries = await database.cacheDao.getPermanentEntries();
    expect(
      entries.map((e) => e.filePath).toSet(),
      audio.map((f) => f.path).toSet(),
    );
    expect(pdf.existsSync() && jpg.existsSync(), isTrue);
    expect(marker().existsSync(), isFalse);
  });

  test('a name match never registers cover art or lyrics', () async {
    await database.libraryDao.upsertSongs(<SongsTableCompanion>[
      SongsTableCompanion.insert(
        id: 'song-3',
        title: 'Cover',
        artistName: const Value('Tagger'),
      ),
    ]);
    final jpg = put('Tagger/Cover.jpg');
    final lrc = put('Tagger/Cover.lrc');

    await buildService().readoptAfterRepair(registerUnmatched: true);

    expect(await database.cacheDao.getPermanentEntries(), isEmpty);
    expect(jpg.existsSync() && lrc.existsSync(), isTrue);
  });

  test('.bin and upper-case suffixes are registered', () async {
    final files = [put('Mystery/T.bin'), put('Mystery/A.FLAC')];

    await buildService().readoptAfterRepair(registerUnmatched: true);

    final entries = await database.cacheDao.getPermanentEntries();
    expect(
      entries.map((e) => e.filePath).toSet(),
      files.map((f) => f.path).toSet(),
    );
    expect(marker().existsSync(), isFalse);
  });

  test('without .readopt it does nothing', () async {
    marker().deleteSync();
    put('Mystery/Unknown.mp3');
    await buildService().readoptAfterRepair(registerUnmatched: true);
    expect(await database.cacheDao.getPermanentEntries(), isEmpty);
  });
}
