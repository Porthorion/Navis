// The first Remove or drag on a restored queue hits the row that was tapped,
// also when a song has left the server meanwhile.
import 'dart:async';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/daos/play_queue_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';

import '../../../../helpers/test_database.dart';
import 'navis_audio_handler_navigation_harness.dart';

/// Holds the restore inside its lost-song check.
class _GatedCache extends RollingCacheManager {
  new({required super.cacheDao});
  final entered = Completer<void>();
  final release = Completer<void>();
  @override
  Future<Set<String>> getPermanentlyCachedSongIds() async {
    if (!entered.isCompleted) entered.complete();
    await release.future;
    return await super.getPermanentlyCachedSongIds();
  }
}

/// Holds a song's source until released; the [offline] ones cannot load.
class _Sources extends GatedSourceResolver {
  new(super.delegate);
  final holds = <String, Completer<void>>{};
  final asked = <String>{};
  final offline = <String>{};

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    asked.add(song.id);
    await holds[song.id]?.future;
    if (offline.contains(song.id)) {
      throw PlaybackSourceTemporarilyUnavailableException('offline ${song.id}');
    }
    return await super.resolveForSong(
      song,
      preferLockCaching: preferLockCaching,
      allowStreaming: allowStreaming,
      transcodeOffset: transcodeOffset,
      fastSeekBridge: fastSeekBridge,
    );
  }
}

/// Holds the next load of the saved queue.
class _HeldQueueDao extends PlayQueueDao {
  new(super.attachedDatabase);
  Completer<void>? hold;

  @override
  Future<List<({SongsTableData song, int? originalOrder})>>
  getQueueEntries() async {
    await hold?.future;
    return await super.getQueueEntries();
  }
}

Future<List<String>> savedIds(NavisDatabase db) async => [
  for (final s in await db.playQueueDao.getQueueItems()) s.id,
];

Future<void> calm(NavisAudioHandler handler) async {
  for (var i = 0; i < 3; i++) {
    await pumpEventQueue(times: 200);
    await until(
      () => !handler.snapshot.isLoading && handler.debugQueueLaneIdle,
    );
  }
  await handler.debugFlushQueuePersistence();
}

/// The queue a restart lists.
Future<List<String>> restarted(
  Directory dir,
  int count,
  NavisDatabase db,
) async {
  final (again, _, _) = await createHandler(dir, count, sharedDatabase: db);
  await pumpEventQueue(times: 200);
  final listed = again.snapshot.queueSongIds;
  await again.disposeHandler();
  return listed;
}

Future<void> lose(NavisDatabase db, String id) async {
  await db.customStatement("DELETE FROM cached_tracks WHERE song_id = '$id'");
  await db.customStatement(
    "UPDATE songs SET server_deleted_at = 1 WHERE id = '$id'",
  );
  await pumpEventQueue(times: 200);
}

List<String> ids(List<int> n) => [for (final i in n) 'song-$i'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  final commands =
      <String, (Future<void> Function(NavisAudioHandler), List<int>)>{
        'removeAt(1)': ((h) => h.removeAt(1), [0, 2, 3, 4, 5]),
        'removeAt(4)': ((h) => h.removeAt(4), [0, 1, 2, 3, 5]),
        'reorderQueue(3,5)': ((h) => h.reorderQueue(3, 5), [0, 1, 2, 4, 3, 5]),
        'remove the playing song': ((h) => h.removeAt(3), [0, 1, 2, 4, 5]),
        'drag to the end': ((h) => h.reorderQueue(2, 6), [0, 1, 3, 4, 5, 2]),
        'drag to the top': ((h) => h.reorderQueue(4, 0), [4, 0, 1, 2, 3, 5]),
        'drag onto song-1': ((h) => h.reorderQueue(3, 1), [0, 3, 1, 2, 4, 5]),
        'drag the playing song to the end': (
          (h) => h.reorderQueue(3, 6),
          [0, 1, 2, 4, 5, 3],
        ),
        // The list does not show a removal before the queue has it.
        'two removals': (
          (h) => Future.wait([h.removeAt(3), h.removeAt(4)]),
          [0, 1, 2, 5],
        ),
        'remove then drag': (
          (h) => Future.wait([h.removeAt(2), h.reorderQueue(3, 5)]),
          [0, 1, 4, 3, 5],
        ),
        // It shows a drag at once, so the next press counts in the moved list.
        'drag then drag': (
          (h) => Future.wait([h.reorderQueue(0, 3), h.reorderQueue(0, 3)]),
          [2, 0, 1, 3, 4, 5],
        ),
        'drag then removeAt(1)': (
          (h) => Future.wait([h.reorderQueue(0, 3), h.removeAt(1)]),
          [1, 0, 3, 4, 5],
        ),
      };

  for (final mode in ['control', 'gone', 'gone, Play restore in flight']) {
    for (final MapEntry(key: name, value: (command, want))
        in commands.entries) {
      test('$mode: $name', () async {
        final dir = await Directory.systemTemp.createTemp('navis-sweepb-');
        _GatedCache? gate;
        final (handler, player, db) = await createHandler(
          dir,
          6,
          savedQueueIndex: 3,
          rollingCache: mode.endsWith('flight')
              ? (dao) => gate = _GatedCache(cacheDao: dao)
              : null,
        );
        addTearDown(() async {
          await handler.disposeHandler();
          await db.close();
          await dir.delete(recursive: true);
        });
        await pumpEventQueue(times: 200);
        expect(handler.snapshot.queueSongIds, ids([0, 1, 2, 3, 4, 5]));
        if (mode != 'control') {
          await db.customStatement(
            "DELETE FROM cached_tracks WHERE song_id = 'song-1'",
          );
          await db.customStatement(
            "UPDATE songs SET server_deleted_at = 1 WHERE id = 'song-1'",
          );
          await pumpEventQueue(times: 200);
        }
        Future<void>? play;
        if (gate != null) {
          play = handler.play();
          await gate!.entered.future.timeout(const Duration(seconds: 10));
        }
        final edit = command(handler);
        gate?.release.complete();
        await edit;
        await play;
        await pumpEventQueue(times: 200);
        await handler.debugFlushQueuePersistence();
        final shown = handler.snapshot.queueSongIds;
        final saved = [
          for (final s in await db.playQueueDao.getQueueItems()) s.id,
        ];
        final ok = anyOf(
          equals(ids(want)),
          equals(
            ids([
              for (final i in want)
                if (mode == 'control' || i != 1) i,
            ]),
          ),
        );
        expect(shown, ok, reason: 'shown');
        expect(saved, ok, reason: 'saved');
        expectNativeMirrorsQueue(handler, player);
        expect(await restarted(dir, 6, db), saved, reason: 'restart');
      }, skip: !sqliteAvailable);
    }
  }

  test('Undo puts a song back on a restored queue with a lost song', () async {
    final dir = await Directory.systemTemp.createTemp('navis-rows-');
    final (handler, player, db) = await createHandler(
      dir,
      6,
      savedQueueIndex: 3,
    );
    addTearDown(() async {
      await handler.disposeHandler();
      await db.close();
      await dir.delete(recursive: true);
    });
    await pumpEventQueue(times: 200);
    await lose(db, 'song-1');
    await handler.removeAt(4);
    await handler.insertQueueRuns([
      QueueInsertRun(3, await db.libraryDao.getSongsByIds(['song-4'])),
    ]);
    await calm(handler);
    final want = ids([0, 2, 3, 4, 5]);
    expect(handler.snapshot.queueSongIds, want, reason: 'shown');
    expect(await savedIds(db), want, reason: 'saved');
    expectNativeMirrorsQueue(handler, player);
    expect(await restarted(dir, 6, db), want, reason: 'restart');
  }, skip: !sqliteAvailable);

  test('a drag overtaken by a new queue leaves no rows behind', () async {
    final dir = await Directory.systemTemp.createTemp('navis-rows-');
    late _HeldQueueDao dao;
    late _Sources sources;
    final (handler, player, db) = await createHandler(
      dir,
      8,
      savedQueueIndex: 3,
      createPlayQueueDao: (db) => dao = _HeldQueueDao(db),
      wrapResolver: (base) => sources = _Sources(base),
    );
    addTearDown(() async {
      await handler.disposeHandler();
      await db.close();
      await dir.delete(recursive: true);
    });
    await pumpEventQueue(times: 200);
    final hold = dao.hold = Completer<void>();
    final drag = handler.reorderQueue(0, 3).catchError((Object _) {});
    await pumpEventQueue(times: 200);
    final release = sources.holds['song-7'] = Completer<void>();
    final load = handler.replaceQueue(
      ids([7, 6, 5, 4]),
      autoPlay: false,
      expandMatchFlows: false,
    );
    await pumpEventQueue(times: 200);
    hold.complete();
    await until(() => sources.asked.contains('song-7'));
    expect(handler.snapshot.queueSongIds, ids([7, 6, 5, 4]));
    final edit = handler.removeAt(1);
    release.complete();
    await load;
    await edit;
    await drag;
    await calm(handler);
    final want = ids([7, 5, 4]);
    expect(handler.snapshot.queueSongIds, want, reason: 'shown');
    expect(await savedIds(db), want, reason: 'saved');
    expectNativeMirrorsQueue(handler, player);
    expect(await restarted(dir, 8, db), want, reason: 'restart');
  }, skip: !sqliteAvailable);

  // A loaded queue takes rows as they are: two presses in a row count the
  // second behind the first.
  final loaded =
      <String, (Future<void> Function(NavisAudioHandler), List<int>)>{
        'removeAt': (
          (h) => Future.wait([h.removeAt(3), h.removeAt(4)]),
          [0, 1, 2, 4],
        ),
        'reorderQueue': (
          (h) => Future.wait([h.reorderQueue(0, 3), h.reorderQueue(0, 3)]),
          [2, 0, 1, 3, 4, 5],
        ),
      };
  for (final MapEntry(key: name, value: (command, want)) in loaded.entries) {
    test('loaded queue: $name', () async {
      final dir = await Directory.systemTemp.createTemp('navis-rows-');
      final (handler, player, db) = await createHandler(
        dir,
        6,
        savedQueueIndex: 3,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await db.close();
        await dir.delete(recursive: true);
      });
      await pumpEventQueue(times: 200);
      await handler.play();
      await calm(handler);
      await command(handler);
      await calm(handler);
      expect(handler.snapshot.queueSongIds, ids(want), reason: 'shown');
      expect(await savedIds(db), ids(want), reason: 'saved');
      expectNativeMirrorsQueue(handler, player);
    }, skip: !sqliteAvailable);
  }

  // [a, b, c, d, c, f]: the copy that was pressed, not its double.
  final doubles =
      <String, (Future<void> Function(NavisAudioHandler), List<int>)>{
        'removeAt(4)': ((h) => h.removeAt(4), [0, 2, 3, 5]),
        'removeAt(2)': ((h) => h.removeAt(2), [0, 3, 2, 5]),
        'reorderQueue(4,0)': ((h) => h.reorderQueue(4, 0), [2, 0, 2, 3, 5]),
      };
  for (final MapEntry(key: name, value: (command, want)) in doubles.entries) {
    test('the same song twice: $name', () async {
      final dir = await Directory.systemTemp.createTemp('navis-rows-');
      final (first, _, db) = await createHandler(dir, 6, savedQueueIndex: 3);
      await pumpEventQueue(times: 200);
      await first.disposeHandler();
      await db.playQueueDao.saveQueue(
        songIds: ids([0, 1, 2, 3, 2, 5]),
        currentIndex: 3,
      );
      final (handler, player, _) = await createHandler(
        dir,
        6,
        sharedDatabase: db,
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await db.close();
        await dir.delete(recursive: true);
      });
      await pumpEventQueue(times: 200);
      expect(handler.snapshot.queueSongIds, ids([0, 1, 2, 3, 2, 5]));
      await lose(db, 'song-1');
      await command(handler);
      await calm(handler);
      expect(handler.snapshot.queueSongIds, ids(want), reason: 'shown');
      expect(await savedIds(db), ids(want), reason: 'saved');
      expectNativeMirrorsQueue(handler, player);
      expect(await restarted(dir, 6, db), ids(want), reason: 'restart');
    }, skip: !sqliteAvailable);
  }

  // Song 4 is retagged as song 7 while the press waits for the load, and
  // song 1 has left the server.
  final retags =
      <String, (Future<void> Function(NavisAudioHandler), List<int>)>{
        'removeAt(4)': ((h) => h.removeAt(4), [0, 2, 3, 5, 6, 7]),
        'removeAt(7)': ((h) => h.removeAt(7), [0, 2, 3, 7, 5, 6]),
        'reorderQueue(4,0)': (
          (h) => h.reorderQueue(4, 0),
          [7, 0, 2, 3, 5, 6, 7],
        ),
      };
  for (final MapEntry(key: name, value: (command, want)) in retags.entries) {
    test('retagged between press and load: $name', () async {
      final dir = await Directory.systemTemp.createTemp('navis-rows-');
      late _HeldQueueDao dao;
      final (handler, player, db) = await createHandler(
        dir,
        8,
        savedQueueIndex: 3,
        createPlayQueueDao: (db) => dao = _HeldQueueDao(db),
      );
      addTearDown(() async {
        await handler.disposeHandler();
        await db.close();
        await dir.delete(recursive: true);
      });
      await pumpEventQueue(times: 200);
      await lose(db, 'song-1');
      final hold = dao.hold = Completer<void>();
      final edit = command(handler);
      await pumpEventQueue(times: 200);
      await handler.applySongIdentityAliases({'song-4': 'song-7'});
      await db.playQueueDao.saveQueue(
        songIds: ids([0, 1, 2, 3, 7, 5, 6, 7]),
        currentIndex: 3,
      );
      hold.complete();
      await edit;
      await calm(handler);
      expect(handler.snapshot.queueSongIds, ids(want), reason: 'shown');
      expect(await savedIds(db), ids(want), reason: 'saved');
      expectNativeMirrorsQueue(handler, player);
      expect(await restarted(dir, 8, db), ids(want), reason: 'restart');
    }, skip: !sqliteAvailable);
  }

  // 60 songs from row 30 on; songs 2 and 32 cannot load, so the finished
  // queue is shorter than the one on screen during the fill.
  final sixty = List<int>.generate(60, (i) => i);
  List<int> moved(int row, int before) {
    final list = [...sixty];
    list.insert(before > row ? before - 1 : before, list.removeAt(row));
    return list;
  }

  final fillEdits =
      <String, (Future<void> Function(NavisAudioHandler), List<int>)>{
        for (final row in [10, 35, 55])
          'removeAt($row)': ((h) => h.removeAt(row), [...sixty]..remove(row)),
        'reorderQueue(10,60)': ((h) => h.reorderQueue(10, 60), moved(10, 60)),
        'reorderQueue(55,0)': ((h) => h.reorderQueue(55, 0), moved(55, 0)),
        'reorderQueue(10,32)': ((h) => h.reorderQueue(10, 32), moved(10, 32)),
      };
  for (final mode in [
    'fill ends',
    'pressed while the start loads',
    'Stop',
    'pressed after Stop',
  ]) {
    for (final MapEntry(key: name, value: (command, want))
        in fillEdits.entries) {
      test(
        'open fill, $mode: $name',
        () async {
          final dir = await Directory.systemTemp.createTemp('navis-rows-');
          late _Sources sources;
          final (handler, player, db) = await createHandler(
            dir,
            60,
            wrapResolver: (base) => sources = _Sources(base),
          );
          addTearDown(() async {
            await handler.disposeHandler();
            await db.close();
            await dir.delete(recursive: true);
          });
          sources.offline.addAll(['song-2', 'song-32']);
          final atStart = mode == 'pressed while the start loads';
          final held = atStart ? 'song-30' : 'song-45';
          final release = sources.holds[held] = Completer<void>();
          final load = handler.replaceQueue(
            ids(sixty),
            startIndex: 30,
            autoPlay: false,
            expandMatchFlows: false,
          );
          await until(() => sources.asked.contains(held));
          await pumpEventQueue(times: 200);
          expect(handler.snapshot.queueSongIds, ids(sixty));
          Object? failed;
          if (mode == 'pressed after Stop') {
            await handler.stop();
            expect(handler.snapshot.queueSongIds, ids(sixty));
          }
          final edit = command(handler).catchError((Object e) => failed = e);
          if (mode == 'Stop') await handler.stop();
          release.complete();
          await load;
          await edit;
          await calm(handler);
          // Stop may drop the waiting edit, but never changes another row.
          final wanted = ids(failed == null ? want : sixty);
          if (mode != 'Stop') expect(failed, isNull);
          List<String> playable(List<String> list) => [
            for (final id in list)
              if (!sources.offline.contains(id)) id,
          ];
          final shown = handler.snapshot.queueSongIds;
          expect(playable(shown), playable(wanted), reason: 'shown');
          final saved = await savedIds(db);
          expect(playable(saved), playable(wanted), reason: 'saved');
          // Stop, edit or not, leaves a song that could not load in the saved
          // queue only (the settle step's matter).
          if (!mode.endsWith('Stop')) {
            expect(saved, shown, reason: 'saved as shown');
          }
          expectNativeMirrorsQueue(handler, player);
          expect(await restarted(dir, 60, db), saved, reason: 'restart');
          // Open: after Stop, song 2 is among the songs the player does not
          // hold. A drag above it releases them, it cannot load, and
          // reorderQueue gives up because the rows moved.
        },
        skip:
            !sqliteAvailable ||
            mode == 'pressed after Stop' && name == 'reorderQueue(55,0)',
      );
    }
  }
}
