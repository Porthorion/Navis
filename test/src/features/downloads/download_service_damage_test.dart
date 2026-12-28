import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:rxdart/rxdart.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:navis/src/api/lrclib_client.dart';
import 'package:navis/src/database/database_damage.dart';
import 'package:navis/src/database/daos/app_settings_dao.dart';
import 'package:navis/src/database/daos/download_queue_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';

import '../../../helpers/damaged_database_fakes.dart';
import '../../../helpers/only_source.dart';

class _MockCacheManager extends Mock implements BaseCacheManager;

/// A damage record that counts its live listeners, to prove the repair watch
/// is registered once and released.
class _CountingDamage extends ValueNotifier<DatabaseDamage?> {
  _CountingDamage(super.value);
  int listeners = 0;

  @override
  void addListener(VoidCallback listener) {
    listeners++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listeners--;
    super.removeListener(listener);
  }
}

class _ScriptedQueueDao extends DownloadQueueDao {
  _ScriptedQueueDao(super.attachedDatabase);
  final changes = StreamController<List<DownloadQueueTableData>>.broadcast();
  void Function()? beforeQueuedItems;

  /// How many rows each `requeueStuckDownloads` call put back.
  final requeued = <int>[];

  @override
  Future<int> requeueStuckDownloads({
    bool keepJournaled = false,
    Iterable<int> except = const <int>[],
  }) async {
    final count = await super.requeueStuckDownloads(
      keepJournaled: keepJournaled,
      except: except,
    );
    requeued.add(count);
    return count;
  }

  @override
  Stream<List<DownloadQueueTableData>> watchQueue() {
    return Rx.merge([super.watchQueue(), changes.stream]);
  }

  @override
  Future<List<DownloadQueueTableData>> getQueuedItems() {
    beforeQueuedItems?.call();
    return super.getQueuedItems();
  }
}

class _ScriptedSettingsDao extends AppSettingsDao {
  _ScriptedSettingsDao(super.attachedDatabase);
  int starts = 0;
  Object? readFailure;

  final paused = StreamController<bool>.broadcast();
  final concurrent = StreamController<int>.broadcast();
  void Function()? onGetSettings;

  @override
  Future<AppSettingsTableData?> getSettings() {
    onGetSettings?.call();
    return super.getSettings();
  }

  @override
  Stream<bool> watchDownloadsPaused() {
    if (readFailure case final failure?) throw failure;
    starts++;
    return Rx.merge([super.watchDownloadsPaused(), paused.stream]);
  }

  @override
  Stream<int> watchMaxConcurrentDownloads() =>
      Rx.merge([super.watchMaxConcurrentDownloads(), concurrent.stream]);
}

/// While the database is damaged the download service starts no database
/// work and raises no error; once the damage clears it starts and processes.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StatementCounter counter;
  late NavisDatabase database;
  late Directory root;
  late _CountingDamage damage;
  late DownloadService service;
  late _ScriptedQueueDao queueDao;
  late _ScriptedSettingsDao settingsDao;

  setUp(() async {
    counter = StatementCounter();
    database = NavisDatabase(NativeDatabase.memory().interceptWith(counter));
    root = await Directory.systemTemp.createTemp('navis-dl-damage-');
    damage = _CountingDamage(DamagedDatabaseFake.testDamage());
    queueDao = _ScriptedQueueDao(database);
    settingsDao = _ScriptedSettingsDao(database);
    service = DownloadService(
      appSettingsDao: settingsDao,
      cacheDao: database.cacheDao,
      downloadQueueDao: queueDao,
      libraryDao: database.libraryDao,
      sourceFor: onlySource(() => null),
      isConnected: () => false,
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
      unconfirmedDamageRetry: const Duration(milliseconds: 100),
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

  final damaged = StateError('connection closed');

  test('stream errors from a damaged database are not unhandled', () async {
    damage.value = null;
    final errors = await collectUncaught(() async {
      await service.start();
      damage.value = DamagedDatabaseFake.testDamage();
      queueDao.changes.addError(damaged);
      settingsDao.paused.addError(damaged);
      settingsDao.concurrent.addError(damaged);
    });
    expect(errors, isEmpty);
  });

  test('a stream error while healthy still surfaces', () async {
    damage.value = null;
    final errors = await collectUncaught(() async {
      await service.start();
      queueDao.changes.addError(damaged);
    });
    expect(errors, [damaged]);
  });

  test('the pump stands down when damage hits its query', () async {
    damage.value = null;
    await service.start();
    queueDao.beforeQueuedItems = () {
      damage.value = DamagedDatabaseFake.testDamage();
      throw damaged;
    };
    final errors = await collectUncaught(service.processQueuedDownloads);
    expect(errors, isEmpty);
  });

  test('damage in the read of the saved Pause stands the start down', () async {
    damage.value = null;
    await database.appSettingsDao.updateDownloadsPaused(paused: true);
    settingsDao.onGetSettings = () {
      settingsDao.onGetSettings = null;
      damage.value = DamagedDatabaseFake.testDamage();
      throw damaged;
    };
    final errors = await collectUncaught(service.start);
    expect(errors, isEmpty);
    expect(settingsDao.starts, 0, reason: 'nothing follows the failed read');

    damage.value = null;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(settingsDao.starts, 1);
    expect(service.isPaused, isTrue);
  });

  test('resume runs start once, however often damage comes and goes', () async {
    await service.start();
    expect(settingsDao.starts, 0);

    damage.value = null;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(settingsDao.starts, 1);
    expect(damage.listeners, 0);

    for (var cycle = 0; cycle < 2; cycle++) {
      damage.value = DamagedDatabaseFake.testDamage();
      await service.processQueuedDownloads();
      await service.processQueuedDownloads();
      expect(damage.listeners, 1, reason: 'one repair watch, however many');
      damage.value = null;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(damage.listeners, 0);
    }
    expect(settingsDao.starts, 1, reason: 'a running service is not restarted');
  });

  test('rows a worker left downloading are requeued on resume', () async {
    damage.value = null;
    await service.start();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await database.libraryDao.upsertSongs(<SongsTableCompanion>[
      SongsTableCompanion.insert(id: 'song-1', title: 'Test Song'),
    ]);
    // A worker running when the damage hit never got to write its result.
    await queueDao.enqueue(
      DownloadQueueTableCompanion.insert(
        songId: const Value('song-1'),
        status: DownloadStatus.downloading,
        addedAt: DateTime(2026, 12, 19),
      ),
    );
    queueDao.requeued.clear();
    damage.value = DamagedDatabaseFake.testDamage();
    await service.processQueuedDownloads();
    expect(queueDao.requeued, isEmpty, reason: 'nothing runs while damaged');

    damage.value = null;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(queueDao.requeued, [1]);
  });

  test(
    'an unconfirmed corruption error re-arms the pump without a repair',
    () async {
      damage.value = null;
      await service.start();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      var pumps = 0;
      queueDao.beforeQueuedItems = () => pumps++;
      // Corruption arrives with no damage record behind it (file check clean).
      queueDao.changes.addError(
        SqliteException(
          extendedResultCode: 11,
          message: 'database disk image is malformed',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(damage.listeners, 0, reason: 'no record, so no repair watch');
      expect(pumps, 0);
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(pumps, greaterThan(0), reason: 'the pump ran again by itself');
    },
  );

  test('a stopped service registers no repair watch', () async {
    await service.start();
    await service.stopAndWait();
    await service.processQueuedDownloads();
    expect(damage.listeners, 0);
  });

  test(
    'a start that fails after the repair is logged, not unhandled',
    () async {
      await service.start();
      settingsDao.readFailure = ArgumentError('unrelated failure');
      final errors = await collectUncaught(() async {
        damage.value = null;
      });
      expect(errors, isEmpty);
    },
  );
}
