import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart' show AudioServiceShuffleMode;
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';

import 'navis_audio_handler_navigation_harness.dart';

class _HeldResolver extends GatedSourceResolver {
  new(super.delegate);
  String? held;

  /// Resolves once, then fails: a song that breaks between search and load.
  String? breaks;
  int _breakAsked = 0;
  final Completer<void> gate = Completer<void>();

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    if (song.id == held) await gate.future;
    if (song.id == breaks && _breakAsked++ > 0) throw StateError('broken');
    return await super.resolveForSong(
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
    List<String>? queued,
    NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
    Set<String>? hung,
  }) async {
    directory = await Directory.systemTemp.createTemp('navis-short-');
    all = queued ?? [for (var i = 0; i < count; i++) 'song-$i'];
    (handler, _, db) = await createHandler(
      directory,
      count,
      desktopRuntimeOverride: desktop,
      readCanStream: () => false,
      rebuiltPlayers: <ControllableAudioPlayer>[],
      timeouts: timeouts,
      hungLoadSongs: hung,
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

  Future<void> expectStored({required int row, required int positionMs}) async {
    final saved = await db.playQueueDao.getQueueItems();
    expect(saved.map((song) => song.id), all, reason: 'saved queue');
    final state = await db.playQueueDao.getQueueState();
    expect(state!.currentIndex, row, reason: 'saved row');
    expect(state.positionMs, positionMs, reason: 'saved place');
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
          resolver.gate.complete();
          await next;
          await expectQueue('song-${hasNext ? row + 1 : row}', gone: []);
        },
      );
    }
  }

  for (final desktop in [false, true]) {
    group('the current song is away, desktop=$desktop:', () {
      for (final (name, count, row, away, next) in [
        ('its neighbour', 6, 4, ['song-4'], 'song-5'),
        ('wrapping round from the last row', 6, 5, ['song-5'], 'song-0'),
        ('past several', 6, 1, ['song-1', 'song-2', 'song-3'], 'song-4'),
        ('in a long queue', 300, 200, ['song-200'], 'song-201'),
      ]) {
        test('Play goes on to $name and keeps the saved queue', () async {
          await start(
            count: count,
            row: row,
            away: away,
            desktop: desktop,
            history: true,
          );
          await handler.play();
          await idle();
          expect(player().isPlaying, isTrue);
          expect(handler.snapshot.position, Duration.zero);
          await expectQueue(next, gone: away);
        });
      }

      test('without Play the saved song and place stay, and Play resumes '
          'them once it is back', () async {
        await start(desktop: desktop, away: ['song-4'], history: true);
        await handler.prepare();
        await idle();
        expect(player().isPlaying, isFalse);
        await expectStored(row: 4, positionMs: 12000);
        await db.cacheDao.upsertCachedTrack(
          CachedTracksTableCompanion.insert(
            songId: 'song-4',
            filePath: '${directory.path}/song-4.mp3',
            fileSize: 3,
            format: 'mp3',
            cacheType: CacheType.permanent,
            downloadStatus: DownloadStatus.complete,
            lastAccessedAt: DateTime.now(),
          ),
        );
        await handler.play();
        expect(handler.snapshot.position, const Duration(seconds: 12));
        await expectQueue('song-4', gone: []);
      });

      for (final (name, command) in [
        ('Stop', () => handler.stop()),
        ('Pause', () => handler.pause()),
      ]) {
        test('$name during the search wins and keeps the saved row', () async {
          await start(desktop: desktop, away: ['song-4'], history: true);
          resolver.held = 'song-5';
          final play = handler.play();
          await pumpEventQueue(times: 100);
          final wins = command();
          await pumpEventQueue(times: 100);
          resolver.gate.complete();
          await Future.wait([play, wins]);
          await idle();
          expect(player().isPlaying, isFalse);
          await expectStored(row: 4, positionMs: 12000);
        });
      }

      test('a new queue during the search wins', () async {
        await start(desktop: desktop, away: ['song-4'], history: true);
        resolver.held = 'song-5';
        final play = handler.play();
        await pumpEventQueue(times: 100);
        final wins = handler.replaceQueue([
          'song-2',
          'song-3',
        ], expandMatchFlows: false);
        await pumpEventQueue(times: 100);
        resolver.gate.complete();
        await Future.wait([play, wins]);
        await idle();
        expect(handler.snapshot.queueSongIds, ['song-2', 'song-3']);
        expect(handler.snapshot.currentSongId, 'song-2');
        final saved = await db.playQueueDao.getQueueItems();
        expect(saved.map((song) => song.id), ['song-2', 'song-3']);
      });

      test('a next song that breaks while loading keeps the saved queue '
          'when nothing was played before', () async {
        await start(desktop: desktop, away: ['song-4']);
        resolver.breaks = 'song-5';
        await handler.play();
        await idle();
        final saved = await db.playQueueDao.getQueueItems();
        expect(saved.map((song) => song.id), all);
      });

      test('a row tap during the search wins', () async {
        await start(desktop: desktop, away: ['song-4'], history: true);
        resolver.held = 'song-5';
        final play = handler.play();
        await pumpEventQueue(times: 100);
        final wins = handler.playFromIndex(2);
        await pumpEventQueue(times: 100);
        resolver.gate.complete();
        await Future.wait([play, wins]);
        await expectQueue('song-2', gone: ['song-4']);
      });

      test('Play moves on with repeat and shuffle unchanged', () async {
        await start(desktop: desktop, away: ['song-4'], history: true);
        await db.playQueueDao.saveQueue(
          songIds: all,
          currentIndex: 4,
          positionMs: 12000,
          shuffleMode: ShuffleMode.all,
          repeatMode: RepeatMode.all,
          originalOrder: [5, 4, 3, 2, 1, 0],
        );
        await handler.play();
        await idle();
        expect(handler.snapshot.currentSongId, 'song-5');
        await expectStored(row: 5, positionMs: 0);
        final state = await db.playQueueDao.getQueueState();
        expect(state!.shuffleMode, ShuffleMode.all);
        expect(state.repeatMode, RepeatMode.all);
        final entries = await db.playQueueDao.getQueueEntries();
        expect(entries.map((e) => e.originalOrder), [5, 4, 3, 2, 1, 0]);
      });
    });
  }

  group('a refused restore ends the load:', () {
    /// Nothing is loading, the whole queue is listed and saved, and the shown
    /// song, its row and place are those from before the try.
    Future<void> expectKept({required int row, required String outcome}) async {
      await idle();
      expect(handler.snapshot.queueSongIds, all, reason: 'screen');
      expect(handler.snapshot.currentSongId, all[row], reason: 'screen');
      expect(handler.playbackState.value.queueIndex, row, reason: 'shown row');
      expect(player().isPlaying, isFalse);
      expect(handler.playbackState.value.playing, isFalse, reason: 'button');
      expect(handler.snapshot.position.inMilliseconds, closeTo(12000, 100));
      // A load that hung did fail; a song that is away did not.
      if (outcome == 'deferred_auth') {
        expect(handler.snapshot.lastFailedSongId, isNull);
      }
      final diagnostics = handler.collectPlaybackDiagnostics();
      expect(diagnostics['queueRestoreOutcome'], outcome);
      expect(
        diagnostics['queueRestoreDeferredReason'],
        outcome == 'deferred_auth' ? isNotNull : isNull,
      );
      await expectStored(row: row, positionMs: 12000);
    }

    for (final (count, row) in [(3, 1), (6, 4), (65, 40)]) {
      final everything = [for (var i = 0; i < count; i++) 'song-$i'];

      test('seek returns, $count songs', () async {
        await start(count: count, row: row, away: ['song-$row']);
        await handler
            .seek(const Duration(seconds: 30))
            .timeout(const Duration(seconds: 20));
        await idle();
        // Seek's own recovery goes on to the next song, listed as after Play.
        expect(player().isPlaying, isFalse);
        await expectQueue('song-${row + 1}', gone: ['song-$row']);
      });

      test('Play with every song away, $count songs', () async {
        await start(count: count, row: row, away: everything);
        await handler.play();
        await expectKept(row: row, outcome: 'deferred_auth');
      });

      test('Remove, $count songs', () async {
        await start(count: count, row: row, away: ['song-$row']);
        // Only the fake player throws here, having no source to remove, so
        // the queue stays as it was.
        await expectLater(handler.removeAt(0), throwsRangeError);
        await expectKept(row: row, outcome: 'deferred_auth');
      });

      test('a load that hangs, $count songs', () async {
        final hung = {'song-$row'};
        await start(
          count: count,
          row: row,
          away: [],
          hung: hung,
          timeouts: const NavisPlaybackTimeouts(
            load: Duration(milliseconds: 100),
          ),
        );
        await handler.play();
        await expectKept(row: row, outcome: 'timeout');
        hung.clear();
        await handler.play();
        expect(handler.snapshot.position.inMilliseconds, closeTo(12000, 100));
        await expectQueue(all[row], gone: []);
      });
    }

    test('a song queued twice keeps the saved row', () async {
      final queued = [
        for (final i in [0, 4, 2, 3, 4, 5]) 'song-$i',
      ];
      await start(queued: queued, away: queued);
      await handler.play();
      await expectKept(row: 4, outcome: 'deferred_auth');
    });
  });

  /// A mix keeps the current song alone while the restore's rest still waits
  /// to be filled (#1472).
  group('retain right after a restart:', () {
    Future<void> retainAndAdd(
      int count,
      int row, {
      bool play = false,
      bool shuffled = false,
      bool waitBetween = false,
    }) async {
      await start(count: count, row: row, away: []);
      if (shuffled) {
        await db.playQueueDao.saveQueue(
          songIds: all,
          currentIndex: row,
          positionMs: 12000,
          shuffleMode: ShuffleMode.all,
          originalOrder: [for (var i = count - 1; i >= 0; i--) i],
        );
      }
      if (play) await handler.play();
      final kept = 'song-$row';
      final added = 'song-${(row + 1) % count}';
      await handler.retainCurrentSongAsQueue(kept);
      await handler.debugFlushQueuePersistence();
      final saved = await db.playQueueDao.getQueueItems();
      expect(saved.map((song) => song.id), [kept], reason: 'saved by retain');
      if (waitBetween) await idle();
      await handler.addToQueue([added], expandMatchFlows: false);
      await idle();
      expect(player().isPlaying, play);
      expect(handler.snapshot.position, const Duration(seconds: 12));
      expect(handler.snapshot.shuffleMode, AudioServiceShuffleMode.none);
      all = [kept, added];
      await expectQueue(kept, gone: []);
    }

    for (final count in [2, 6, 64, 70]) {
      for (final row in {0, count ~/ 2, count - 1}) {
        test('$count saved songs, row $row', () => retainAndAdd(count, row));
      }
    }
    test('playing goes on', () => retainAndAdd(6, 2, play: true));
    test('shuffle on', () => retainAndAdd(6, 2, shuffled: true));
    test('the append waits', () => retainAndAdd(6, 2, waitBetween: true));

    for (final running in [true, false]) {
      final fill = running ? 'runs' : 'waits';
      test('a mix that starts while the fill from Play $fill', () async {
        await start(away: []);
        resolver.held = 'song-2';
        final play = handler.play();
        if (running) {
          await play;
          await pumpEventQueue(times: 100);
        }
        final retain = handler.retainCurrentSongAsQueue('song-4');
        final add = handler.addToQueue(['song-5'], expandMatchFlows: false);
        await pumpEventQueue(times: 100);
        resolver.gate.complete();
        await Future.wait([play, retain, add])
            .timeout(const Duration(seconds: 20));
        all = ['song-4', 'song-5'];
        await expectQueue('song-4', gone: []);
      });
    }
  });

  group('an edit right after a restart, before the rest is filled:', () {
    List<String> songs(List<int> n) => [for (final i in n) 'song-$i'];
    for (final (name, command, want, current) in [
      (
        'Play Next',
        () => handler.playNext(['song-0'], expandMatchFlows: false),
        [0, 1, 2, 3, 4, 0, 5],
        'song-4',
      ),
      (
        'Add to Queue',
        () => handler.addToQueue(['song-0'], expandMatchFlows: false),
        [0, 1, 2, 3, 4, 5, 0],
        'song-4',
      ),
      (
        'add many',
        () => handler.addToQueue(['song-0', 'song-1'], expandMatchFlows: false),
        [0, 1, 2, 3, 4, 5, 0, 1],
        'song-4',
      ),
      ('Clear', () => handler.clearQueue(), <int>[], null),
    ]) {
      test(name, () async {
        await start(away: []);
        await command();
        await idle();
        expect(handler.snapshot.queueSongIds, songs(want), reason: 'screen');
        expect(handler.snapshot.currentSongId, current);
        if (current != null) expectNativeMirrorsQueue(handler, player());
        final saved = await db.playQueueDao.getQueueItems();
        expect(saved.map((song) => song.id), songs(want), reason: 'saved');
      });
    }

    test('shuffle on, then off', () async {
      await start(away: []);
      await handler.setShuffleMode(AudioServiceShuffleMode.all);
      await idle();
      final shown = handler.snapshot.queueSongIds;
      expect(shown, unorderedEquals(all));
      expect(handler.snapshot.currentSongId, 'song-4');
      expectNativeMirrorsQueue(handler, player());
      final saved = await db.playQueueDao.getQueueItems();
      expect(saved.map((song) => song.id), shown);
      await handler.setShuffleMode(AudioServiceShuffleMode.none);
      await expectQueue('song-4', gone: []);
    });
  });

  group('a command while a mix restores the queue wins:', () {
    for (final (what, current) in [
      ('tap', 'song-1'),
      ('next', 'song-5'),
      ('stop', 'song-4'),
      ('station', null),
    ]) {
      test(what, () async {
        await start(away: []);
        final gate = Completer<void>();
        final entered = Completer<void>();
        player()
          ..loadEntered = entered
          ..loadGate = gate;
        final mix = handler.retainCurrentSongAsQueue('song-4');
        await entered.future.timeout(const Duration(seconds: 10));
        final command = switch (what) {
          'tap' => handler.playFromIndex(1),
          'next' => handler.skipToNext(),
          'stop' => handler.stop(),
          _ => handler.playRadioStream(
            stationId: 'r',
            stationName: 'R',
            streamUrl: 'http://example.test/r',
          ),
        };
        await pumpEventQueue(times: 100);
        gate.complete();
        await Future.wait([mix, command]).timeout(const Duration(seconds: 30));
        if (current != null) return await expectQueue(current, gone: []);
        await idle();
        expect(player().sourceIds, ['radio:r'], reason: 'the station plays');
        final saved = await db.playQueueDao.getQueueItems();
        expect(saved.map((song) => song.id), all, reason: 'saved queue');
      });
    }
  });
}
