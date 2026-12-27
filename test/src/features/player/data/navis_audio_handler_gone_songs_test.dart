import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/daos/cache_dao.dart';
import 'package:navis/src/database/navis_database.dart';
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
    RollingCacheManager Function(CacheDao dao)? rollingCache,
  }) async {
    final dir = await Directory.systemTemp.createTemp('navis-gone-');
    final (handler, player, db) = await createHandler(
      dir,
      count,
      savedQueueIndex: savedQueueIndex,
      rollingCache: rollingCache,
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
      (await db.libraryDao.getStarredIds('song', serverId: null)).toList();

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
      // Its folder is there, unlike a drive that is away (#1576).
      rollingCache: (dao) => RollingCacheManager(
        cacheDao: dao,
        readSupportDirectory: () async => Directory('/nowhere'),
        isIOS: false,
      ),
      seed: (db) async {
        await db.customStatement(
          "UPDATE songs SET starred = 1, server_deleted_at = 1 "
          "WHERE id = 'song-1'",
        );
        await db.customStatement(
          "UPDATE cached_tracks SET file_path = '/nowhere/audio/1.mp3' "
          "WHERE song_id = 'song-1'",
        );
      },
    );
    await handler.play();
    await until(() => player.isPlaying, reason: 'plays');
    expect(handler.snapshot.queueSongIds, ['song-0', 'song-2']);
    expect(await starred(db), ['song-1']);
  }, skip: !sqliteAvailable);
}
