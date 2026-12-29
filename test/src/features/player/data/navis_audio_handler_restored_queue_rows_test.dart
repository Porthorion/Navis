// The first Remove or drag on a restored queue hits the row that was tapped,
// also when a song has left the server meanwhile.
import 'dart:async';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';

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
      }, skip: !sqliteAvailable);
    }
  }
}
