import 'dart:async';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service/audio_service.dart' show AudioServiceShuffleMode;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/daos/cache_dao.dart';
import 'package:navis/src/database/daos/play_queue_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/auto/data/auto_media_id.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';

import '../../../../helpers/test_database.dart';
import 'navis_audio_handler_navigation_harness.dart';

/// A saved queue or the play history may hold a song the server lost: its row
/// stays for its like and history, it can never play, and the rest must.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  Future<(NavisAudioHandler, ControllableAudioPlayer, NavisDatabase)> open(
    int count, {
    required List<String> gone,
    int savedQueueIndex = 0,
    Future<void> Function(NavisDatabase db)? seed,
  }) async {
    final dir = await Directory.systemTemp.createTemp('navis-gone-');
    final (handler, player, db) = await createHandler(
      dir,
      count,
      savedQueueIndex: savedQueueIndex,
      seed: (db) async {
        for (final id in gone) {
          await db.customStatement(
            'DELETE FROM cached_tracks WHERE song_id = ?',
            [id],
          );
          await db.customStatement(
            'UPDATE songs SET starred = 1, server_deleted_at = 1, '
            "catalog_availability = 'confirmedMissing' WHERE id = ?",
            [id],
          );
        }
        await seed?.call(db);
      },
    );
    addTearDown(() async {
      await handler.disposeHandler();
      await db.close();
      await dir.delete(recursive: true);
    });
    return (handler, player, db);
  }

  Future<List<String>> starred(NavisDatabase db) async =>
      (await db.libraryDao.getStarredIds('song')).toList();

  for (final (name, count, index, gone, current) in [
    ('the next song', 3, 0, ['song-1'], 'song-0'),
    ('a song before the current one', 4, 2, ['song-0'], 'song-2'),
    ('the current song', 3, 1, ['song-1'], 'song-2'),
    ('the last, current song', 3, 2, ['song-2'], 'song-1'),
    ('the current song of a long queue', 70, 40, ['song-40'], 'song-41'),
  ]) {
    test('Play keeps the saved queue when $name left the server', () async {
      final (handler, player, db) = await open(
        count,
        gone: gone,
        savedQueueIndex: index,
      );
      await pumpEventQueue(times: 200);
      final left = [
        for (var i = 0; i < count; i++)
          if (!gone.contains('song-$i')) 'song-$i',
      ];
      expect(handler.snapshot.currentSongId, current);
      expect(handler.snapshot.queueSongIds, left);

      await handler.play();
      await until(() => player.isPlaying, reason: 'plays');
      expect(handler.snapshot.currentSongId, current);
      expect(handler.snapshot.queueSongIds, left);
      expect(await starred(db), gone);
    }, skip: !sqliteAvailable);
  }

  test('the shorter queue is saved together with its index', () async {
    final (handler, player, db) = await open(
      4,
      gone: ['song-0'],
      savedQueueIndex: 2,
    );
    await pumpEventQueue(times: 200);
    await handler.play();
    await until(() => player.isPlaying, reason: 'plays');
    await handler.pause();
    await handler.debugFlushQueuePersistence();
    final items = await db.playQueueDao.getQueueItems();
    final state = await db.playQueueDao.getQueueState();
    expect(items.map((song) => song.id), ['song-1', 'song-2', 'song-3']);
    expect(items[state!.currentIndex!].id, 'song-2');
  }, skip: !sqliteAvailable);

  test('Play without a queue skips a recent song the server lost', () async {
    final (handler, player, db) = await open(
      2,
      gone: ['song-1'],
      savedQueueIndex: -1,
      seed: (db) => db.customStatement(
        "INSERT INTO play_history (song_id, played_at) VALUES ('song-0', 1), "
        "('song-1', 2)",
      ),
    );
    await handler.play();
    await until(() => player.isPlaying, reason: 'plays');
    expect(handler.snapshot.queueSongIds, ['song-0']);
    expect(await starred(db), ['song-1']);
    expect(await db.select(db.playHistoryTable).get(), hasLength(2));
  }, skip: !sqliteAvailable);

  test('an edit of the restored queue hits the row the user sees', () async {
    final (handler, _, _) = await open(5, gone: ['song-0'], savedQueueIndex: 1);
    await pumpEventQueue(times: 200);
    expect(handler.snapshot.queueSongIds[2], 'song-3');
    await handler.removeAt(2);
    expect(handler.snapshot.queueSongIds, ['song-1', 'song-2', 'song-4']);
  }, skip: !sqliteAvailable);

  test('adding to an empty queue starts at the first song left', () async {
    final (handler, player, db) = await open(
      3,
      gone: ['song-0'],
      savedQueueIndex: -1,
    );
    await handler.addToQueue(['song-0', 'song-1', 'song-2']);
    await until(() => player.isPlaying, reason: 'plays');
    expect(handler.snapshot.queueSongIds, ['song-1', 'song-2']);
    expect(await starred(db), ['song-0']);
  }, skip: !sqliteAvailable);

  test('Android Auto plays a playlist whose first song left', () async {
    final (handler, player, db) = await open(
      3,
      gone: ['song-0'],
      savedQueueIndex: -1,
      seed: (db) async {
        await db.customStatement(
          "INSERT INTO playlists (id, name) VALUES ('p', 'Mix')",
        );
        for (var i = 0; i < 3; i++) {
          await db.customStatement(
            'INSERT INTO playlist_songs (playlist_id, song_id, sort_order) '
            "VALUES ('p', 'song-$i', $i)",
          );
        }
      },
    );
    await handler.playFromMediaId(AutoMediaId.playlist('p'));
    await until(() => player.isPlaying, reason: 'plays');
    expect(handler.snapshot.queueSongIds, ['song-1', 'song-2']);
    expect(await starred(db), ['song-0']);
  }, skip: !sqliteAvailable);

  test('downloads this iOS launch cannot find stay in the queue', () async {
    final (handler, _, db) = await open(
      3,
      gone: [],
      seed: (db) async {
        await db.customStatement(
          "UPDATE songs SET server_deleted_at = 1 WHERE id = 'song-1'",
        );
        await db.customStatement(
          "UPDATE cached_tracks SET file_path = '/stale/1.mp3' "
          "WHERE song_id = 'song-1'",
        );
        db.containerRebaseFailed = true;
      },
    );
    await pumpEventQueue(times: 200);
    try {
      await handler.play();
    } on Object {
      // Not playable in this launch.
    }
    await handler.debugFlushQueuePersistence();
    expect(
      [for (final song in await db.playQueueDao.getQueueItems()) song.id],
      ['song-0', 'song-1', 'song-2'],
    );
  }, skip: !sqliteAvailable);

  test('a download whose file vanished is skipped by Play too', () async {
    final (handler, player, db) = await open(
      3,
      gone: [],
      seed: (db) async {
        await db.customStatement(
          "UPDATE songs SET starred = 1, server_deleted_at = 1 "
          "WHERE id = 'song-1'",
        );
        await db.customStatement(
          "UPDATE cached_tracks SET file_path = '/nowhere/1.mp3' "
          "WHERE song_id = 'song-1'",
        );
      },
    );
    // Startup only lists: the files are not judged yet.
    await pumpEventQueue(times: 200);
    const all = ['song-0', 'song-1', 'song-2'];
    expect(handler.snapshot.queueSongIds, all);
    expect(await db.playQueueDao.getQueueSongIds(), all);
    await handler.play();
    await until(() => player.isPlaying, reason: 'plays');
    expect(handler.snapshot.queueSongIds, ['song-0', 'song-2']);
    expect(await starred(db), ['song-1']);
  }, skip: !sqliteAvailable);

  Future<void> hide(
    NavisDatabase db,
    String id, {
    bool download = false,
  }) async {
    await db.customStatement(
      'UPDATE songs SET starred = 1, server_deleted_at = 1 WHERE id = ?',
      [id],
    );
    if (!download) {
      await db.customStatement('DELETE FROM cached_tracks WHERE song_id = ?', [
        id,
      ]);
    }
  }

  /// The saved rows, current index and position.
  Future<List<Object?>> saved(NavisDatabase db) async {
    final state = await db.playQueueDao.getQueueState();
    return [
      await db.playQueueDao.getQueueSongIds(),
      state?.currentIndex,
      state?.positionMs,
    ];
  }

  Future<(NavisAudioHandler, ControllableAudioPlayer, NavisDatabase)> custom(
    int count, {
    required Future<void> Function(NavisDatabase db) seed,
    bool? desktop,
    RollingCacheManager Function(CacheDao)? cache,
    PlayQueueDao Function(NavisDatabase)? queueDao,
    bool waitForReady = true,
  }) async {
    final dir = await Directory.systemTemp.createTemp('navis-gone-');
    final (handler, player, db) = await createHandler(
      dir,
      count,
      desktopRuntimeOverride: desktop,
      rollingCache: cache,
      createPlayQueueDao: queueDao,
      seed: seed,
      waitForReady: waitForReady,
    );
    addTearDown(() async {
      await handler.disposeHandler();
      await db.close();
      await dir.delete(recursive: true);
    });
    return (handler, player, db);
  }

  Future<void> Function(NavisDatabase) queueOf(
    List<String> ids, {
    required int index,
    int positionMs = 5000,
    List<String> gone = const [],
  }) => (db) async {
    await db.playQueueDao.saveQueue(
      songIds: ids,
      currentIndex: index,
      positionMs: positionMs,
    );
    for (final id in gone) {
      await hide(db, id);
    }
  };

  const four = ['song-0', 'song-1', 'song-2', 'song-3'];

  for (final desktop in [false, true]) {
    test('a position save after a shortened restore opens the same song '
        'next time (${desktop ? 'desktop' : 'phone'})', () async {
      final dir = await Directory.systemTemp.createTemp('navis-gone-');
      final (handler, player, db) = await createHandler(
        dir,
        4,
        desktopRuntimeOverride: desktop,
        seed: queueOf(four, index: 2, gone: ['song-0']),
      );
      addTearDown(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
      await pumpEventQueue(times: 200);
      // Written at once: a position save indexes the list it was made from.
      expect(await saved(db), [
        ['song-1', 'song-2', 'song-3'],
        1,
        5000,
      ]);

      await handler.play();
      await until(() => player.isPlaying, reason: 'plays');
      await handler.pause();
      await handler.seek(const Duration(seconds: 1));
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await handler.disposeHandler();
      final [ids as List<String>, index as int, position as int] = await saved(
        db,
      );
      expect(ids[index], 'song-2');
      expect(position, 1000);

      final (second, _, _) = await createHandler(
        dir,
        0,
        desktopRuntimeOverride: desktop,
        sharedDatabase: db,
      );
      addTearDown(second.disposeHandler);
      await pumpEventQueue(times: 200);
      expect(second.snapshot.currentSongId, 'song-2');
      expect(second.snapshot.queueSongIds, ['song-1', 'song-2', 'song-3']);
    }, skip: !sqliteAvailable);
  }

  test('a lost current song restores the next one from its start', () async {
    final (_, _, db) = await custom(
      4,
      seed: queueOf(four, index: 1, gone: ['song-1']),
    );
    await pumpEventQueue(times: 200);
    expect(await saved(db), [
      ['song-0', 'song-2', 'song-3'],
      1,
      0,
    ]);
  }, skip: !sqliteAvailable);

  test('unshuffle restores the original order without the lost song', () async {
    // Unshuffled: 0, 1, 2, 3, 2.
    final (handler, _, db) = await custom(
      4,
      seed: (db) async {
        await db.playQueueDao.saveQueue(
          songIds: ['song-3', 'song-0', 'song-2', 'song-1', 'song-2'],
          originalOrder: [3, 0, 2, 1, 4],
          currentIndex: 2,
          shuffleMode: ShuffleMode.all,
        );
        await hide(db, 'song-0');
      },
    );
    await pumpEventQueue(times: 200);
    expect(handler.snapshot.queueSongIds, [
      'song-3',
      'song-2',
      'song-1',
      'song-2',
    ]);
    expect(
      (await db.playQueueDao.getQueueEntries()).map((e) => e.originalOrder),
      [2, 1, 0, 3],
    );
    await handler.setShuffleMode(AudioServiceShuffleMode.none);
    expect(handler.snapshot.queueSongIds, [
      'song-1',
      'song-2',
      'song-3',
      'song-2',
    ]);
    expect(handler.snapshot.currentSongId, 'song-2');
  }, skip: !sqliteAvailable);

  test('a queue with nothing left keeps its saved rows', () async {
    const all = ['song-0', 'song-1', 'song-2'];
    final (handler, _, db) = await custom(
      3,
      seed: queueOf(all, index: 1, gone: all),
    );
    await pumpEventQueue(times: 200);
    try {
      await handler.play();
    } on Object {
      // Nothing can play.
    }
    await pumpEventQueue(times: 200);
    expect(await saved(db), [all, 1, 5000]);
  }, skip: !sqliteAvailable);

  test('a downloaded song the server lost stays and plays', () async {
    final (handler, player, db) = await custom(
      4,
      seed: (db) async {
        await queueOf(four, index: 1, gone: ['song-0'])(db);
        await hide(db, 'song-1', download: true);
      },
    );
    await pumpEventQueue(times: 200);
    await handler.play();
    await until(() => player.isPlaying, reason: 'plays');
    expect(handler.snapshot.currentSongId, 'song-1');
    expect(await db.playQueueDao.getQueueSongIds(), [
      'song-1',
      'song-2',
      'song-3',
    ]);
  }, skip: !sqliteAvailable);

  for (final startup in [true, false]) {
    test('a new queue issued during the restore wins '
        '(${startup ? 'startup' : 'Play'})', () async {
      late _GatedCache cache;
      final (handler, _, db) = await custom(
        4,
        // The startup restore is what the gate holds.
        waitForReady: !startup,
        cache: (dao) => cache = _GatedCache(dao),
        seed: startup
            ? queueOf(four, index: 1, gone: ['song-0'])
            : (db) => hide(db, 'song-0'),
      );
      Future<void>? play;
      if (!startup) {
        await pumpEventQueue(times: 200);
        await db.playQueueDao.saveQueue(songIds: four, currentIndex: 1);
        play = handler.play();
      }
      await cache.entered.future;
      final replace = handler.replaceQueue(['song-3', 'song-2']);
      await pumpEventQueue(times: 200);
      cache.release.complete();
      await replace;
      await play;
      await pumpEventQueue(times: 200);
      await handler.debugFlushQueuePersistence();
      expect(await db.playQueueDao.getQueueSongIds(), ['song-3', 'song-2']);
      expect(handler.snapshot.queueSongIds, ['song-3', 'song-2']);
    }, skip: !sqliteAvailable);
  }

  test('a failed write keeps the saved queue and its rows', () async {
    final (handler, _, db) = await custom(
      4,
      queueDao: _ReadOnlyQueueDao.new,
      seed: queueOf(four, index: 2, gone: ['song-0']),
    );
    await pumpEventQueue(times: 200);
    // The long list stays, so the index still names the same song.
    expect(handler.snapshot.queueSongIds, four);
    expect(await saved(db), [four, 2, 5000]);
  }, skip: !sqliteAvailable);

  test('a failed download lookup keeps the saved queue', () async {
    final (handler, _, db) = await custom(
      4,
      cache: _BrokenCache.new,
      seed: queueOf(four, index: 2, gone: ['song-0']),
    );
    await pumpEventQueue(times: 200);
    expect(handler.snapshot.queueSongIds, four);
    expect(await db.playQueueDao.getQueueSongIds(), four);
  }, skip: !sqliteAvailable);
}

class _GatedCache extends RollingCacheManager {
  _GatedCache(CacheDao dao) : super(cacheDao: dao);
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<Set<String>> getPermanentlyCachedSongIds() async {
    if (!entered.isCompleted) entered.complete();
    await release.future;
    return super.getPermanentlyCachedSongIds();
  }
}

class _BrokenCache extends RollingCacheManager {
  _BrokenCache(CacheDao dao) : super(cacheDao: dao);

  @override
  Future<Set<String>> getPermanentlyCachedSongIds() async =>
      throw StateError('database is locked');
}

class _ReadOnlyQueueDao extends PlayQueueDao {
  _ReadOnlyQueueDao(super.attachedDatabase);

  @override
  Future<void> saveQueue({
    int? currentIndex,
    required List<String> songIds,
    ShuffleMode shuffleMode = ShuffleMode.off,
    RepeatMode repeatMode = RepeatMode.off,
    int positionMs = 0,
    List<int>? originalOrder,
  }) async => throw StateError('disk full');
}
