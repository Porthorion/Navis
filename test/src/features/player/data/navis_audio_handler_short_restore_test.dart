import 'dart:async';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';

import 'navis_audio_handler_navigation_harness.dart';

class _HeldResolver extends GatedSourceResolver {
  new(super.delegate);
  String? held;
  final Completer<void> release = Completer<void>();

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    if (song.id == held) await release.future;
    return super.resolveForSong(
      song,
      preferLockCaching: preferLockCaching,
      allowStreaming: allowStreaming,
      transcodeOffset: transcodeOffset,
      fastSeekBridge: fastSeekBridge,
    );
  }
}

/// A saved queue restored while some of its songs cannot play (offline, not
/// downloaded), through the real resolver.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  late Directory directory;
  late NavisDatabase db;
  late NavisAudioHandler handler;
  late _HeldResolver resolver;
  late List<String> all;

  ControllableAudioPlayer player() =>
      handler.debugActivePlayer as ControllableAudioPlayer;

  Future<void> start({
    int count = 6,
    int row = 4,
    bool desktop = false,
    List<String> away = const ['song-1'],
    bool history = false,
  }) async {
    directory = await Directory.systemTemp.createTemp('navis-short-');
    all = [for (var i = 0; i < count; i++) 'song-$i'];
    (handler, _, db) = await createHandler(
      directory,
      count,
      desktopRuntimeOverride: desktop,
      readCanStream: () => false,
      rebuiltPlayers: <ControllableAudioPlayer>[],
      wrapResolver: (base) => resolver = _HeldResolver(base),
      seed: (db) async {
        await db.playQueueDao.saveQueue(
          currentIndex: row,
          songIds: all,
          positionMs: 12000,
        );
        for (final id in away) {
          await db.cacheDao.removeCachedTrack(id);
        }
        if (history) await db.historyDao.addPlayHistory('song-2');
      },
    );
    await pumpEventQueue(times: 100);
    addTearDown(() async {
      await handler.disposeHandler();
      await db.close();
      await directory.delete(recursive: true);
    });
  }

  Future<void> idle() async {
    await until(
      () => !handler.snapshot.isLoading && handler.debugQueueLaneIdle,
    );
    await pumpEventQueue(times: 100);
    await handler.debugFlushQueuePersistence();
  }

  /// Screen and player hold the queue without [gone], on [current]; the disk
  /// and a restart hold all of it, on the same song.
  Future<void> expectQueue(
    String current, {
    List<String> gone = const ['song-1'],
  }) async {
    await idle();
    final listed = [
      for (final id in all)
        if (!gone.contains(id)) id,
    ];
    expect(handler.snapshot.queueSongIds, listed, reason: 'screen');
    expect(handler.snapshot.currentSongId, current, reason: 'screen');
    expectNativeMirrorsQueue(handler, player());
    expect(player().sourceIds[player().index!], current, reason: 'player');
    final saved = await db.playQueueDao.getQueueItems();
    expect(saved.map((song) => song.id), all, reason: 'saved queue');
    final state = await db.playQueueDao.getQueueState();
    expect(state!.currentIndex, all.indexOf(current), reason: 'saved row');
    await handler.disposeHandler();
    final (again, _, _) = await createHandler(
      directory,
      all.length,
      sharedDatabase: db,
      cacheSongs: false,
      desktopRuntimeOverride: false,
    );
    addTearDown(again.disposeHandler);
    await pumpEventQueue(times: 100);
    expect(again.snapshot.queueSongIds, all, reason: 'after restart');
    expect(again.snapshot.currentSongId, current, reason: 'after restart');
  }

  for (final desktop in [false, true]) {
    group('a song is away, desktop=$desktop:', () {
      test('Play with history keeps the queue and plays its song', () async {
        await start(desktop: desktop, history: true);
        await handler.play();
        await idle();
        expect(player().isPlaying, isTrue);
        await expectQueue('song-4');
      });

      test('seek without Play keeps its song', () async {
        await start(desktop: desktop);
        await handler.seek(const Duration(seconds: 30));
        await idle();
        expect(player().isPlaying, isFalse);
        expect(handler.snapshot.position, const Duration(seconds: 30));
        await expectQueue('song-4');
      });

      test('a row tap keeps the saved queue', () async {
        await start(desktop: desktop);
        await handler.playFromIndex(3);
        await expectQueue('song-3');
      });

      test('Next keeps the saved queue', () async {
        await start(desktop: desktop);
        await handler.skipToNext();
        await expectQueue('song-5');
      });
    });

    test('a far tap past an away song keeps the saved queue, '
        'desktop=$desktop', () async {
      await start(count: 300, desktop: desktop, away: ['song-202']);
      await handler.playFromIndex(200);
      await expectQueue('song-200', gone: ['song-202']);
    });

    for (final count in [1, 2, 64]) {
      final row = count ~/ 2;
      test(
        'all $count songs available, desktop=$desktop: restored paused on the '
        'saved song and place, Next works while the rest loads',
        () async {
          await start(count: count, row: row, desktop: desktop, away: []);
          expect(handler.snapshot.currentSongId, 'song-$row');
          expect(handler.snapshot.position, const Duration(seconds: 12));
          expect(player().isPlaying, isFalse);
          final hasNext = row + 1 < count;
          if (count > 1) resolver.held = hasNext ? 'song-${row + 1}' : 'song-0';
          await handler.play();
          expect(player().isPlaying, isTrue);
          expect(handler.snapshot.currentSongId, 'song-$row');
          expect(handler.snapshot.position, const Duration(seconds: 12));
          final next = hasNext ? handler.skipToNext() : null;
          await pumpEventQueue();
          resolver.release.complete();
          await next;
          await expectQueue('song-${hasNext ? row + 1 : row}', gone: []);
        },
      );
    }
  }
}
