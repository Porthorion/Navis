import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/lrclib_client.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';
import 'package:path/path.dart' as p;

import '../../../helpers/test_database.dart';
import '../../../helpers/only_source.dart';

class _MockCacheManager extends Mock implements BaseCacheManager;

/// While `<db>.readopt` exists (a repair moved the old database away), the
/// orphan sweep and the artwork prune must not delete anything: the fresh
/// database knows none of the downloads yet.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late NavisDatabase database;
  late Directory root;
  late File databaseFile;
  late PermanentArtworkStore artwork;
  late DownloadService service;
  late File stray;

  setUp(() async {
    database = createTestDatabase();
    root = await Directory.systemTemp.createTemp('navis-readopt-');
    databaseFile = File(p.join(root.path, 'navis.sqlite.sqlite'));
    artwork = PermanentArtworkStore(
      readApplicationSupportDirectory: () async => root,
    );
    stray = File(p.join(root.path, 'audio', 'permanent', 'Artist', 'Song.mp3'))
      ..createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    // A PNG signature: the store only keeps bytes that sniff as an image.
    expect(
      await artwork.storeBytes('cover-1', [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0, //
      ]),
      isTrue,
    );
    service = DownloadService(
      appSettingsDao: database.appSettingsDao,
      cacheDao: database.cacheDao,
      downloadQueueDao: database.downloadQueueDao,
      libraryDao: database.libraryDao,
      sourceFor: onlySource(() => null),
      isConnected: () => false,
      readWifiOnly: () => false,
      readIsWifi: () => true,
      readCustomDownloadFolderEnabled: () => false,
      readCustomDownloadFolderPath: () => null,
      lrclibClient: LrclibClient(),
      readCoverArtCacheManager: _MockCacheManager.new,
      artworkStore: artwork,
      readLocalizations: () => throw StateError('unexpected locale read'),
      readApplicationSupportDirectory: () async => root,
      readDatabaseFile: () async => databaseFile,
    );
  });

  tearDown(() async {
    await service.stop();
    await database.close();
    await root.delete(recursive: true);
  });

  test(
    'without .readopt a fresh database sweeps and prunes (control)',
    () async {
      await service.start();
      await service.pruneDownloadArtwork();
      expect(stray.existsSync(), isFalse);
      expect(await artwork.fileFor('cover-1'), isNull);
    },
  );

  test('with .readopt start() keeps every file and the artwork', () async {
    File('${databaseFile.path}.readopt').writeAsStringSync('');
    await service.start();
    await service.pruneDownloadArtwork();
    expect(stray.existsSync(), isTrue);
    expect(await artwork.fileFor('cover-1'), isNotNull);
  });

  test(
    'a database file that cannot be resolved also keeps everything',
    () async {
      final failing = DownloadService(
        appSettingsDao: database.appSettingsDao,
        cacheDao: database.cacheDao,
        downloadQueueDao: database.downloadQueueDao,
        libraryDao: database.libraryDao,
        sourceFor: onlySource(() => null),
        isConnected: () => false,
        readWifiOnly: () => false,
        readIsWifi: () => true,
        readCustomDownloadFolderEnabled: () => false,
        readCustomDownloadFolderPath: () => null,
        lrclibClient: LrclibClient(),
        readCoverArtCacheManager: _MockCacheManager.new,
        artworkStore: artwork,
        readLocalizations: () => throw StateError('unexpected locale read'),
        readApplicationSupportDirectory: () async => root,
        readDatabaseFile: () async => throw StateError('no path'),
      );
      addTearDown(failing.stop);
      await failing.start();
      await failing.pruneDownloadArtwork();
      expect(stray.existsSync(), isTrue);
      expect(await artwork.fileFor('cover-1'), isNotNull);
    },
  );
}
