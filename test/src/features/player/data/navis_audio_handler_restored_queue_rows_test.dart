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
      };

  for (final mode in ['control', 'gone', 'gone, Play restore in flight']) {
    for (final MapEntry(key: name, value: (command, want))
        in commands.entries) {
      test('$mode: $name', () async {
        final dir = await Directory.systemTemp.createTemp('navis-sweepb-');
        _GatedCache? gate;
        final (handler, _, db) = await createHandler(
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
      }, skip: !sqliteAvailable);
    }
  }
}
