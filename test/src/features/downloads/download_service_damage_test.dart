import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/lrclib_client.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';

import '../../../helpers/damaged_database_fakes.dart';

class _MockCacheManager extends Mock implements BaseCacheManager;

/// While the database is damaged the download service starts no database
/// work and raises no error; once the damage clears it starts and processes.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StatementCounter counter;
  late NavisDatabase database;
  late Directory root;
  late ValueNotifier<DatabaseDamage?> damage;
  late DownloadService service;

  setUp(() async {
    counter = StatementCounter();
    database = NavisDatabase(NativeDatabase.memory().interceptWith(counter));
    root = await Directory.systemTemp.createTemp('navis-dl-damage-');
    damage = ValueNotifier(DamagedDatabaseFake.testDamage());
    service = DownloadService(
      appSettingsDao: database.appSettingsDao,
      cacheDao: database.cacheDao,
      downloadQueueDao: database.downloadQueueDao,
      libraryDao: database.libraryDao,
      readApiClient: () => null,
      readWifiOnly: () => false,
      readIsWifi: () => true,
      readCustomDownloadFolderEnabled: () => false,
      readCustomDownloadFolderPath: () => null,
      lrclibClient: LrclibClient(),
      readCoverArtCacheManager: _MockCacheManager.new,
      artworkStore: PermanentArtworkStore(
        readApplicationSupportDirectory: () async => root,
      ),
      readLocalizations: () => throw StateError('unexpected locale read'),
      readApplicationSupportDirectory: () async => root,
      damage: damage,
    );
  });

  tearDown(() async {
    await service.stop();
    await database.close();
    await root.delete(recursive: true);
  });

  test('start and every pump stand down while damaged', () async {
    final errors = await collectUncaught(() async {
      await service.start();
      await service.processQueuedDownloads();
      await service.refreshDownloadFolder();
    });
    expect(errors, isEmpty);
    expect(counter.count, 0);
  });

  test('a start that stood down runs once the damage clears', () async {
    await service.start();
    expect(counter.count, 0);

    damage.value = null;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(counter.count, greaterThan(0));
  });

  test('a running service stands down when damage appears', () async {
    damage.value = null;
    await service.start();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    damage.value = DamagedDatabaseFake.testDamage();
    final before = counter.count;
    final errors = await collectUncaught(() async {
      await service.processQueuedDownloads();
    });
    expect(errors, isEmpty);
    expect(counter.count, before);
  });
}
