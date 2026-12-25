import 'dart:io';

import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/data/download_path_identity.dart';
import 'package:navis/src/features/downloads/data/permanent_download_import_service.dart';

import '../../../helpers/test_database.dart';

void main() {
  group('PermanentDownloadImportService', () {
    late NavisDatabase database;
    late Directory root;

    setUp(() async {
      database = createTestDatabase();
      root = await Directory.systemTemp.createTemp('navis_import_');
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-1',
          title: 'Hello Miss Johnson',
          artistName: const Value('Jack Harlow'),
          suffix: const Value('flac'),
        ),
      ]);
    });

    tearDown(() async {
      await database.close();
      await root.delete(recursive: true);
    });

    PermanentDownloadImportService service(String profile) {
      return PermanentDownloadImportService(
        cacheDao: database.cacheDao,
        libraryDao: database.libraryDao,
        readProfileIdentity: () => profile,
      );
    }

    test('reports inaccessible files separately from local-library misses', () {
      const preview = PermanentDownloadImportPreview(
        rootPath: 'content://example/tree/root',
        items: <PermanentDownloadImportItem>[
          PermanentDownloadImportItem(
            relativePath: 'missing.mp3',
            fileSize: 1,
            format: 'mp3',
            disposition: PermanentDownloadImportDisposition.unmatched,
          ),
          PermanentDownloadImportItem(
            relativePath: 'revoked.flac',
            fileSize: 1,
            format: 'flac',
            disposition: PermanentDownloadImportDisposition.inaccessible,
          ),
        ],
      );

      expect(preview.unmatchedCount, 1);
      expect(preview.inaccessibleCount, 1);
      expect(preview.skippedCount, 2);
    });

    test('adopting leaves files untouched and batches cache rows', () async {
      final bytes = <int>[
        ...'fLaC'.codeUnits,
        0x84,
        0,
        0,
        8,
        4,
        0,
        0,
        0,
        0x6e,
        0x61,
        0x76,
        0x69,
        0,
        0,
        0,
        0,
        1,
        2,
        3,
        4,
      ];
      final files = <File>[];
      final songs = <SongsTableCompanion>[];
      for (var i = 0; i < 30; i++) {
        songs.add(
          SongsTableCompanion.insert(
            id: 'batch-$i',
            title: 'Track $i',
            artistName: const Value('Batch Artist'),
            suffix: const Value('flac'),
          ),
        );
      }
      await database.libraryDao.upsertSongs(songs);
      final artist = Directory('${root.path}/Batch Artist')..createSync();
      for (var i = 0; i < 30; i++) {
        files.add(
          File('${artist.path}/Track $i.flac')..writeAsBytesSync(bytes),
        );
      }
      final notifications = <Set<TableUpdate>>[];
      final subscription = database
          .tableUpdates(TableUpdateQuery.onTable(database.cachedTracksTable))
          .listen(notifications.add);
      addTearDown(subscription.cancel);

      final preview = await service('https://example.test|navis').preview(root);
      expect(preview.recognizedCount, 30);
      await service('https://example.test|navis').commit(preview);
      await pumpEventQueue();

      // Adopted files are never rewritten; the folder index is the identity.
      for (final file in files) {
        expect(file.readAsBytesSync(), bytes);
      }
      expect(await database.cacheDao.getPermanentEntries(), hasLength(30));
      expect(notifications, hasLength(1));
    });

    test('matches file names in any script', () async {
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'arabic-1',
          title: 'حبيبي يا نور العين',
          artistName: const Value('عمرو دياب'),
          suffix: const Value('mp3'),
        ),
        SongsTableCompanion.insert(
          id: 'accented-1',
          title: 'Café del Mar',
          artistName: const Value('Energy 52'),
        ),
      ]);
      final arabic = Directory('${root.path}/عمرو دياب')..createSync();
      File('${arabic.path}/حبيبي يا نور العين.mp3').writeAsBytesSync(<int>[1]);
      final accented = Directory('${root.path}/Energy 52')..createSync();
      File('${accented.path}/Cafe del Mar.mp3').writeAsBytesSync(<int>[1]);

      final preview = await service('https://example.test|navis').preview(root);
      final matched = <String?>{
        for (final item in preview.items)
          if (item.disposition == PermanentDownloadImportDisposition.recognized)
            item.songId,
      };
      expect(matched, containsAll(<String>['arabic-1', 'accented-1']));
    });

    test('adopts a uniquely matched legacy artist/title file', () async {
      final artist = Directory('${root.path}/Jack Harlow')..createSync();
      final file = File('${artist.path}/Hello Miss Johnson.flac')
        ..writeAsBytesSync(<int>[1, 2, 3]);

      final preview = await service('https://example.test|navis').preview(root);

      expect(preview.recognizedCount, 1);
      expect(preview.items.single.songId, 'song-1');
      await service('https://example.test|navis').commit(preview);

      final track = await database.cacheDao.getCachedTrack('song-1');
      expect(track?.cacheType, CacheType.permanent);
      expect(track?.filePath, file.path);
      expect(track?.storageKind, 'filesystem');
      expect(
        File('${root.path}/$permanentDownloadManifestFileName').existsSync(),
        isTrue,
      );
    });

    test('preserves an unmatched file without registering it', () async {
      final file = File('${root.path}/Unknown/Elsewhere.flac')
        ..createSync(recursive: true)
        ..writeAsBytesSync(<int>[1]);

      final preview = await service('profile').preview(root);
      final result = await service('profile').commit(preview);

      expect(preview.skippedCount, 1);
      expect(preview.unmatchedCount, 1);
      expect(result.importedCount, 0);
      expect(file.existsSync(), isTrue);
      expect(await database.cacheDao.getPermanentEntries(), isEmpty);
    });

    test('ignores an interrupted identity-tag rewrite copy', () async {
      File('${root.path}/Unknown/Elsewhere.flac.navis-writing')
        ..createSync(recursive: true)
        ..writeAsBytesSync(<int>[1]);

      final preview = await service('profile').preview(root);

      expect(preview.items, isEmpty);
    });

    test(
      'an unreadable subfolder is reported without ending the scan',
      () async {
        File('${root.path}/Unknown/Elsewhere.flac')
          ..createSync(recursive: true)
          ..writeAsBytesSync(<int>[1]);
        final locked = Directory('${root.path}/Locked')..createSync();
        File('${locked.path}/hidden.flac').writeAsBytesSync(<int>[1]);
        await Process.run('chmod', <String>['000', locked.path]);
        addTearDown(() => Process.run('chmod', <String>['755', locked.path]));

        final preview = await service('profile').preview(root);

        expect(preview.unmatchedCount, 1);
        expect(preview.inaccessibleCount, 1);
      },
      skip: !Platform.isLinux || Platform.environment['USER'] == 'root',
    );

    test('bookkeeping files and folder link loops are skipped', () async {
      File('${root.path}/Unknown/Elsewhere.flac')
        ..createSync(recursive: true)
        ..writeAsBytesSync(<int>[1]);
      File('${root.path}/Unknown/Elsewhere.flac.mime').writeAsStringSync('x');
      File('${root.path}/Unknown/Next.flac.navis-part')
          .writeAsBytesSync(<int>[1]);
      File('${root.path}/.navis-saf-transfer-1.flac')
          .writeAsBytesSync(<int>[1]);
      Link('${root.path}/Unknown/loop').createSync(root.path);

      final preview = await service('profile').preview(root);

      expect(preview.items.map((item) => item.relativePath), <String>[
        'Unknown/Elsewhere.flac',
      ]);
    }, skip: Platform.isWindows);

    test('a damaged manifest does not stop the scan', () async {
      File('${root.path}/$permanentDownloadManifestFileName')
          .writeAsStringSync('not a database');
      File('${root.path}/Unknown/Elsewhere.flac')
        ..createSync(recursive: true)
        ..writeAsBytesSync(<int>[1]);

      final preview = await service('profile').preview(root);

      expect(preview.unmatchedCount, 1);
    });

    test('keeps duplicate legacy title and artist matches ambiguous', () async {
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'song-2',
          title: 'Hello Miss Johnson',
          artistName: const Value('Jack Harlow'),
          suffix: const Value('flac'),
        ),
      ]);
      final file = File('${root.path}/Jack Harlow/Hello Miss Johnson.flac')
        ..createSync(recursive: true)
        ..writeAsBytesSync(<int>[1, 2, 3]);

      final preview = await service('profile').preview(root);

      expect(
        preview.items.single.disposition,
        PermanentDownloadImportDisposition.ambiguous,
      );
      expect(
        preview.items.single.matchOrigin,
        PermanentDownloadMatchOrigin.ambiguous,
      );
      expect(file.existsSync(), isTrue);
    });

    test('manual-only commit does not re-import recognized items', () async {
      final file = File('${root.path}/Jack Harlow/Hello Miss Johnson.flac')
        ..createSync(recursive: true)
        ..writeAsBytesSync(<int>[1, 2, 3]);
      final preview = await service('profile').preview(root);

      final result = await service('profile')
          .commit(preview, includeRecognized: false);

      expect(result.importedCount, 0);
      expect(await database.cacheDao.getCachedTrack('song-1'), isNull);
      expect(file.existsSync(), isTrue);
    });

    test(
      'adopts an unmatched legacy file after an explicit local mapping',
      () async {
        final file = File('${root.path}/Unknown/Elsewhere.flac')
          ..createSync(recursive: true)
          ..writeAsBytesSync(<int>[1, 2, 3]);

        final preview = await service('profile').preview(root);
        final result = await service('profile').commit(
          preview,
          manualSongIds: const <String, String>{
            'Unknown/Elsewhere.flac': 'song-1',
          },
        );

        expect(result.importedCount, 1);
        expect(file.existsSync(), isTrue);
        expect(
          (await database.cacheDao.getCachedTrack('song-1'))?.cacheType,
          CacheType.permanent,
        );
      },
    );

    test('a tagged download is recognised by its sidecar record', () async {
      final artist = Directory('${root.path}/Jack Harlow')..createSync();
      // A FLAC with a Vorbis comment block, which the tag writer rewrites.
      final comment = <int>[5, 0, 0, 0, ...'navis'.codeUnits, 0, 0, 0, 0];
      final file = File('${artist.path}/Hello Miss Johnson.flac')
        ..writeAsBytesSync(<int>[
          ...'fLaC'.codeUnits,
          0,
          0,
          0,
          0,
          0x84,
          0,
          0,
          comment.length,
          ...comment,
          0xff,
          0xf8,
          0,
          0,
        ]);
      final before = file.lengthSync();
      await service('profile').recordDownloaded(
        root: root,
        file: file,
        songId: 'song-1',
        format: 'flac',
      );
      expect(file.lengthSync(), isNot(before));

      final preview = await service('profile').preview(root);

      expect(
        preview.items.single.matchOrigin,
        PermanentDownloadMatchOrigin.manifest,
      );
    });

    test(
      'a download stored through a linked folder is already registered',
      () async {
        final real = Directory('${root.path}/real')..createSync();
        final link = Link('${root.path}/link')..createSync(real.path);
        // A name no title matches: only the path can recognise it.
        final file = File('${link.path}/Rips/track 07.flac')
          ..createSync(recursive: true)
          ..writeAsBytesSync(<int>[1]);
        await database.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-1',
            filePath: file.path,
            fileSize: 1,
            format: 'flac',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime(2026),
          ),
        );

        final preview = await service('profile').preview(Directory(link.path));

        expect(
          preview.items.single.disposition,
          PermanentDownloadImportDisposition.alreadyRegistered,
        );
        expect(preview.items.single.relativePath, 'Rips/track 07.flac');
      },
      skip: Platform.isWindows,
    );

    test(
      'sidecar keys written with backslashes still match and are rewritten',
      () async {
        final file = File('${root.path}/Jack Harlow/Hello Miss Johnson.flac')
          ..createSync(recursive: true)
          ..writeAsBytesSync(<int>[1, 2, 3]);
        // A sidecar written on Windows by an older build.
        final manifest = sqlite3.open('${root.path}/.navis-downloads.sqlite');
        manifest.execute(
          'CREATE TABLE download_records (relative_path TEXT PRIMARY KEY, '
          'song_id TEXT NOT NULL, profile_fingerprint TEXT NOT NULL, '
          'file_size INTEGER NOT NULL, format TEXT NOT NULL, '
          'updated_at INTEGER NOT NULL)',
        );
        await service('profile').recordDownloaded(
          root: root,
          file: file,
          songId: 'song-1',
          format: 'flac',
        );
        manifest.execute(
          r"UPDATE download_records SET relative_path = replace(relative_path, '/', '\')",
        );
        manifest.close();

        final preview = await service('profile').preview(root);
        expect(
          preview.items.single.matchOrigin,
          PermanentDownloadMatchOrigin.manifest,
        );

        await service('profile').commit(preview);
        final reopened = sqlite3.open('${root.path}/.navis-downloads.sqlite');
        addTearDown(reopened.close);
        expect(
          reopened
              .select('SELECT relative_path FROM download_records')
              .map((row) => row['relative_path']),
          <String>['Jack Harlow/Hello Miss Johnson.flac'],
        );
      },
    );

    test(
      'lists only downloads that are there, and creates no folder',
      () async {
        await File('${root.path}/there.mp3').writeAsBytes([1]);
        final tracks = [
          for (final name in ['there', 'gone'])
            CachedTracksTableData(
              songId: name,
              filePath: '${root.path}/$name.mp3',
              storageKind: 'filesystem',
              fileSize: 1,
              format: 'mp3',
              cacheType: CacheType.permanent,
              downloadStatus: DownloadStatus.complete,
              lastAccessedAt: DateTime(2026),
            ),
        ];
        final folder = DownloadRootIdentity.of(root.path);
        await service('a').indexDownloads(folder, tracks);
        expect(service('a').indexedKeys(folder), {'there.mp3'});

        final away = DownloadRootIdentity.of('${root.path}/away');
        await service('a').indexDownloads(away, tracks);
        expect(Directory(away.canonicalRoot).existsSync(), isFalse);
      },
    );

    test('rejects a sidecar record from another profile', () async {
      final artist = Directory('${root.path}/Jack Harlow')..createSync();
      final file = File('${artist.path}/Hello Miss Johnson.flac')
        ..writeAsBytesSync(<int>[1, 2, 3]);
      await service('profile-a').recordDownloaded(
        root: root,
        file: file,
        songId: 'song-1',
        format: 'flac',
      );

      final preview = await service('profile-b').preview(root);

      expect(
        preview.items.single.disposition,
        PermanentDownloadImportDisposition.profileMismatch,
      );
      expect(preview.profileMismatchCount, 1);
      expect(file.existsSync(), isTrue);
    });
  });
}
