// A queue fill that is stopped, overtaken or fails must not cut the queue
// down to the songs the player already holds (#1472).
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/auto/data/auto_media_id.dart';
import 'package:navis/src/database/daos/play_queue_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart' as schema;
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';

import '../../../../helpers/test_database.dart';
import 'navis_audio_handler_navigation_harness.dart';

/// Holds a song's source until released, or fails it as offline.
class _HoldingGate extends GatedSourceResolver {
  new(super.delegate);
  final holds = <String, Completer<void>>{};
  final entries = <String, Completer<void>>{};
  final fails = <String>{};

  Completer<void> hold(String id) {
    entries[id] = Completer<void>();
    return holds[id] = Completer<void>();
  }

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    final entered = entries[song.id];
    if (entered != null && !entered.isCompleted) entered.complete();
    await holds[song.id]?.future;
    if (fails.contains(song.id)) {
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

/// Holds the next queue save until released, or fails it.
class _FaultyQueueDao extends PlayQueueDao {
  new(super.attachedDatabase);
  Completer<void>? hold;
  Completer<void> held = Completer<void>();
  bool failNext = false;

  @override
  Future<void> saveQueue({
    int? currentIndex,
    required List<String> songIds,
    schema.ShuffleMode shuffleMode = schema.ShuffleMode.off,
    schema.RepeatMode repeatMode = schema.RepeatMode.off,
    int positionMs = 0,
    List<int>? originalOrder,
  }) async {
    if (hold case final release?) {
      hold = null;
      held.complete();
      await release.future;
    }
    if (failNext) {
      failNext = false;
      throw StateError('disk full');
    }
    await super.saveQueue(
      currentIndex: currentIndex,
      songIds: songIds,
      shuffleMode: shuffleMode,
      repeatMode: repeatMode,
      positionMs: positionMs,
      originalOrder: originalOrder,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  group('fill interrupted', skip: !sqliteAvailable, () {
    const smallWindow = NavisQueueWindow(
      deferThreshold: 3,
      ahead: 1,
      lowWater: 1,
      page: 1,
      nearJump: 1,
      behind: 1,
    );
    final six = [for (var i = 0; i < 6; i++) 'song-$i'];
    const short = NavisPlaybackTimeouts(load: Duration(seconds: 2));

    late NavisAudioHandler handler;
    late NavisDatabase db;
    late _HoldingGate gate;
    late Directory directory;

    // What the tearDown of every test compares: the handler on screen, the
    // songs last asked for, and those of them that were skipped as offline.
    late NavisAudioHandler subject;
    late List<String> asked;
    late Set<String> skipped;
    late List<NavisAudioHandler> others;

    /// The listed queue is every asked song minus the skipped ones (so none is
    /// lost or doubled), and the player holds its part of it.
    Future<void> expectWholeQueue() async {
      await until(
        () => !subject.snapshot.isLoading && subject.debugQueueLaneIdle,
        reason: 'tearDown: handler idle',
      );
      await pumpEventQueue();
      expect(subject.snapshot.queueSongIds, [
        for (final id in asked)
          if (!skipped.contains(id)) id,
      ], reason: 'tearDown: listed queue');
      expectNativeMirrorsQueue(
        subject,
        subject.debugActivePlayer as ControllableAudioPlayer,
      );
    }

    Future<void> start({
      List<String>? ids,
      int startIndex = 0,
      int count = 6,
      bool crossfade = false,
      bool paused = true,
      NavisQueueWindow window = smallWindow,
      List<String>? originalOrder,
      bool? ios,
      NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
      bool? desktop,
      PlayQueueDao Function(NavisDatabase)? queueDao,
    }) async {
      directory = await Directory.systemTemp.createTemp('navis-i1472-');
      (handler, _, db) = await createHandler(
        directory,
        count,
        crossfade: crossfade,
        queueWindow: window,
        iosRuntimeOverride: ios,
        desktopRuntimeOverride: desktop,
        timeouts: timeouts,
        createPlayQueueDao: queueDao,
        rebuiltPlayers: <ControllableAudioPlayer>[],
        wrapResolver: (base) => gate = _HoldingGate(base),
      );
      subject = handler;
      asked = ids ?? six;
      skipped = {};
      others = [];
      addTearDown(() async {
        try {
          await expectWholeQueue();
        } finally {
          for (final each in [...others, handler]) {
            await each.disposeHandler();
          }
          await db.close();
          await directory.delete(recursive: true);
        }
      });
      await handler.replaceQueue(
        asked,
        startIndex: startIndex,
        originalOrder: originalOrder,
        expandMatchFlows: false,
      );
      await settleQueue(handler);
      if (paused) await handler.pause();
    }

    ControllableAudioPlayer active() =>
        handler.debugActivePlayer as ControllableAudioPlayer;
    Future<void> calm() async {
      for (var i = 0; i < 3; i++) {
        await pumpEventQueue();
        await until(() => handler.debugQueueLaneIdle);
      }
      await pumpEventQueue();
    }

    Future<void> idle() async {
      await until(() => !handler.snapshot.isLoading);
      await calm();
    }

    Future<List<String>> saved([NavisDatabase? from]) async => [
      for (final s in await (from ?? db).playQueueDao.getQueueItems()) s.id,
    ];

    /// Far tap lands on [target], the fill is held resolving [held].
    Future<Completer<void>> landAndHoldFill(int target, String held) async {
      final release = gate.hold(held);
      await handler.playFromIndex(target);
      await gate.entries[held]!.future;
      await pumpEventQueue();
      return release;
    }

    Future<void> check(
      List<String> expected, {
      String? audible,
      int? loads,
    }) async {
      // The next save (position, edit, backgrounding) must write the full queue.
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      expect(handler.snapshot.queueSongIds, expected, reason: 'logical queue');
      expectNativeMirrorsQueue(handler, active());
      if (audible != null) {
        expect(handler.snapshot.currentSongId, audible);
        expect(active().sourceIds[active().index!], audible);
      }
      if (loads != null) {
        expect(active().sourceLoads, loads, reason: 'audible song reloaded');
      }
    }

    Future<Object?> outcome(Future<void> work) =>
        work.then((_) => null, onError: (Object error) => error);

    /// A new queue whose native load failed after it was listed: it alone is
    /// listed and saved, on [row] at 0:00 with its own modes, not playing.

    /// A failed skip or tap: the queue is whole, the song shown is the one the
    /// player is on, still playing as before, and a good row plays.
    Future<void> expectFailedTap({required int loads}) async {
      await check(six, loads: loads);
      final shown = handler.snapshot.currentSongId;
      expect(shown, active().sourceIds[active().index!]);
      expect(active().isPlaying, isTrue, reason: 'it was playing');
      await handler.playFromIndex(1);
      await idle();
      await check(six, audible: 'song-1');
    }

    for (final paused in [true, false]) {
      test('V1 paused=$paused far 4, fill held before, tap 1 fails', () async {
        await start(paused: paused);
        final release = await landAndHoldFill(4, 'song-3');
        final loads = active().sourceLoads;
        gate.fails.add('song-1');
        await handler.playFromIndex(1);
        release.complete();
        await calm();
        await check(six, audible: 'song-4', loads: loads);
        expect(await saved(), six);
      });
    }

    test('V1b far 4, tap 5 is already in the player', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      final loads = active().sourceLoads;
      gate.fails.add('song-5');
      await handler.playFromIndex(5);
      release.complete();
      await calm();
      await expectFailedTap(loads: loads);
    });

    test('V1b far 3, tap 5 fails (not in the player yet)', () async {
      await start();
      final release = await landAndHoldFill(3, 'song-2');
      gate.fails.add('song-5');
      await handler.playFromIndex(5);
      release.complete();
      await calm();
      await check(six, audible: 'song-3');
    });

    test('V1c reverse: start 5, far 1, tap 4 fails', () async {
      await start(startIndex: 5);
      final release = await landAndHoldFill(1, 'song-0');
      final loads = active().sourceLoads;
      gate.fails.add('song-4');
      await handler.playFromIndex(4);
      release.complete();
      await calm();
      await check(six, audible: 'song-1', loads: loads);
    });

    /// Play after a failed selection loads the song on screen.
    Future<void> expectPlayLoadsShown() async {
      final shown = handler.snapshot.currentSongId;
      await handler.play();
      await idle();
      await check(six, audible: shown);
      expect(active().isPlaying, isTrue);
    }

    test('V1d failed tap during the fill, Play', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await expectPlayLoadsShown();
      expect(handler.snapshot.currentSongId, 'song-4');
    });

    for (final paused in [true, false]) {
      test('V3d paused=$paused: first tap resolving, second fails in the '
          'native load, Play', () async {
        await start(paused: paused);
        final release = gate.hold('song-5');
        unawaited(outcome(handler.playFromIndex(5)));
        await gate.entries['song-5']!.future;
        active().failLoadSongId = 'song-3';
        await outcome(handler.playFromIndex(3));
        release.complete();
        await idle();
        expect(handler.snapshot.queueSongIds, six);
        active().failLoadSongId = null;
        await expectPlayLoadsShown();
      });
    }

    test('a new queue that fails to load after Stop, Play', () async {
      await start(paused: false);
      await handler.stop();
      await idle();
      asked = six.reversed.toList();
      active().failLoadSongId = 'song-5';
      await outcome(handler.replaceQueue(asked, expandMatchFlows: false));
      await idle();
      active().failLoadSongId = null;
      expect(handler.snapshot.queueSongIds, asked);
      expect(handler.snapshot.currentSongId, 'song-5');
      await handler.play();
      await idle();
      await check(asked, audible: 'song-5');
      expect(active().isPlaying, isTrue);
    });

    test('V1e edit after the failure saves the queue; restart', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      gate.fails.clear();
      asked = [...six, 'song-2'];
      await handler.addToQueue(['song-2'], expandMatchFlows: false);
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      final (again, _, _) = await createHandler(
        directory,
        6,
        queueWindow: smallWindow,
        sharedDatabase: db,
      );
      others.add(again);
      await pumpEventQueue();
      expect(again.snapshot.queueSongIds, [...six, 'song-2']);
      expect(again.snapshot.currentSongId, 'song-4');
    });

    test('V1f kill right after the failure, no edit; restart', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await handler.pause();
      await calm();
      final (again, _, _) = await createHandler(
        directory,
        6,
        queueWindow: smallWindow,
        sharedDatabase: db,
      );
      others.add(again);
      await pumpEventQueue();
      expect(again.snapshot.queueSongIds, six);
      expect(again.snapshot.currentSongId, 'song-4');
    });

    test('V2a two failing taps, one after the other', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.addAll(['song-1', 'song-2']);
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await handler.playFromIndex(
        handler.snapshot.queueSongIds.length > 2 ? 2 : 0,
      );
      await calm();
      await check(six, audible: 'song-4');
    });

    test('V2b second failing tap while the first still resolves', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      final loads = active().sourceLoads;
      gate.fails.addAll(['song-1', 'song-2']);
      final slow = gate.hold('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await gate.entries['song-1']!.future;
      await handler.playFromIndex(2);
      slow.complete();
      await calm();
      await check(six, audible: 'song-4', loads: loads);
    });

    test('V4 shuffled queue', () async {
      const order = [
        'song-3',
        'song-0',
        'song-5',
        'song-1',
        'song-4',
        'song-2',
      ];
      await start(ids: order, originalOrder: six);
      final release = await landAndHoldFill(4, 'song-1');
      gate.fails.add('song-0');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(order, audible: 'song-4');
    });

    test('V5 the same song twice', () async {
      const ids = ['song-0', 'song-4', 'song-2', 'song-3', 'song-4', 'song-5'];
      await start(ids: ids);
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.add('song-2');
      await handler.playFromIndex(2);
      release.complete();
      await calm();
      await check(ids, audible: 'song-4');
      expect(handler.snapshot.currentIndex, 4);
    });

    test('V7 the rest of the queue still plays after the failure', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await handler.skipToNext();
      await calm();
      expect(handler.snapshot.currentSongId, 'song-5');
      for (final id in ['song-4', 'song-3']) {
        await handler.skipToPrevious();
        await calm();
        expect(handler.snapshot.currentSongId, id);
      }
    });

    test('V8 short queue, normal window: Play, then a failing tap', () async {
      await start(paused: false, window: const NavisQueueWindow());
      final release = gate.hold('song-3');
      unawaited(
        handler
            .replaceQueue(six, startIndex: 4, expandMatchFlows: false)
            .catchError((Object _) {}),
      );
      await gate.entries['song-3']!.future;
      await pumpEventQueue();
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(six, audible: 'song-4');
    });

    test('V9 a failing NEW queue during the fill', () async {
      await start();
      final release = await landAndHoldFill(4, 'song-3');
      gate.fails.add('song-1');
      unawaited(
        handler
            .replaceQueue(['song-1'], expandMatchFlows: false)
            .catchError((Object _) {}),
      );
      release.complete();
      await calm();
      await check(six, audible: 'song-4');
    });

    test('V10 control: the second tap loads', () async {
      await start(window: const NavisQueueWindow());
      final release = gate.hold('song-3');
      unawaited(
        handler
            .replaceQueue(six, startIndex: 4, expandMatchFlows: false)
            .catchError((Object _) {}),
      );
      await gate.entries['song-3']!.future;
      await pumpEventQueue();
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(six, audible: 'song-1');
    });

    test('V11 the player advanced during the fill', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      final loads = active().sourceLoads;
      active().moveTo(1);
      await pumpEventQueue();
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(six, audible: 'song-5', loads: loads);
    });

    test(
      'V12 a hole: only the first batch before the song was added',
      () async {
        final ids = [for (var i = 0; i < 20; i++) 'song-$i'];
        await start(
          ids: ids,
          count: 20,
          paused: false,
          window: const NavisQueueWindow(),
        );
        final release = gate.hold('song-9');
        unawaited(
          handler
              .replaceQueue(ids, startIndex: 15, expandMatchFlows: false)
              .catchError((Object _) {}),
        );
        await gate.entries['song-9']!.future;
        await pumpEventQueue();
        final loads = active().sourceLoads;
        gate.fails.add('song-2');
        await handler.playFromIndex(2);
        release.complete();
        await calm();
        await check(ids, audible: 'song-15', loads: loads);
      },
    );

    test(
      'V13 a remote selection that cannot be saved during the fill',
      () async {
        await start();
        final release = await landAndHoldFill(4, 'song-3');
        final song = (await db.libraryDao.getSongsByIds(['song-1'])).single;
        final attempt = handler.beginPlaybackSelection(
          'song-1',
          isExternal: true,
          song: song,
        );
        handler.notePlaybackSelectionStage(
          attempt,
          'provisionalPersistenceFailed',
        );
        release.complete();
        await calm();
        await check(six, audible: 'song-4');
      },
    );

    test('V14 crossfade on: V1', () async {
      await start(crossfade: true, paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      final loads = active().sourceLoads;
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(six, audible: 'song-4', loads: loads);
    });

    test('V17 Stop during the fill (nothing fails)', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      final loads = active().sourceLoads;
      await handler.stop();
      release.complete();
      await calm();
      await check(six, audible: 'song-4', loads: loads);
      expect(active().isPlaying, isFalse);
    });

    test('Stop after the player advanced during the fill', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      active().moveTo(1);
      await pumpEventQueue();
      final shown = <String?>[];
      final sub = handler.mediaItem.listen((item) => shown.add(item?.id));
      await pumpEventQueue();
      shown.clear(); // the replayed value, from before Stop
      await handler.stop();
      release.complete();
      await calm();
      await check(six, audible: 'song-5');
      await sub.cancel();
      expect(shown, everyElement('song-5'));
      expect(await saved(), six);
    });

    for (final fails in [false, true]) {
      test('a third tap while a batch insert is held, fails=$fails', () async {
        await start();
        final player = active();
        final insert = player.insertGate = Completer<void>();
        final entered = player.insertEntered = Completer<void>();
        await handler.playFromIndex(4);
        await entered.future;
        final loads = player.sourceLoads;
        if (fails) gate.fails.addAll(['song-1', 'song-0']);
        await handler.playFromIndex(1);
        await handler.playFromIndex(0);
        insert.complete();
        await calm();
        // Failing: the held batch is listed, so the audible song is not
        // loaded again.
        await check(
          six,
          audible: fails ? 'song-4' : 'song-0',
          loads: fails ? loads : null,
        );
      });
    }

    test('iOS, a tap lands while the next song still resolves', () async {
      await start(ios: true);
      final next = gate.hold('song-5');
      await handler.playFromIndex(4);
      await gate.entries['song-5']!.future;
      // Phase 1 now waits for the next song.
      await pumpEventQueue();
      gate.fails.add('song-1');
      await handler.playFromIndex(1);
      next.complete();
      await calm();
      await check(six, audible: 'song-0');
    });

    for (final previous in [false, true]) {
      test('a failing skip during the fill, previous=$previous', () async {
        await start();
        await handler.setRepeatMode(AudioServiceRepeatMode.all);
        final release = await landAndHoldFill(4, 'song-3');
        final loads = active().sourceLoads;
        gate.fails.add(previous ? 'song-3' : 'song-5');
        previous ? await handler.skipToPrevious() : await handler.skipToNext();
        release.complete();
        await calm();
        await expectFailedTap(loads: loads);
      });
    }

    for (final (row, window) in [
      (1, smallWindow),
      (5, smallWindow),
      (1, const NavisQueueWindow()),
      (5, const NavisQueueWindow()),
    ]) {
      test('a new queue at $row whose fill hangs keeps every song, '
          'behind=${window.behind}', () async {
        await start(window: window, timeouts: short);
        active().hang.add(row == 1 ? 'addAudioSources' : 'insertAudioSources');
        await handler
            .replaceQueue(six, startIndex: row, expandMatchFlows: false)
            .catchError((Object _) {});
        await idle();
        // A hung append at row 1 is blamed on song-2, and recovery plays that.
        await check(six, audible: row == 1 ? 'song-2' : 'song-$row');
      });
    }

    test('a saved queue whose startup fill hangs keeps every song', () async {
      final ids = [for (var i = 0; i < 70; i++) 'song-$i'];
      await start(ids: ids, count: 70, window: const NavisQueueWindow());
      await handler.disposeHandler();
      final player = ControllableAudioPlayer()..hang.add('addAudioSources');
      final rebuilt = <ControllableAudioPlayer>[];
      final (again, _, _) = await createHandler(
        directory,
        70,
        sharedDatabase: db,
        initialPlayer: player,
        rebuiltPlayers: rebuilt,
        timeouts: const NavisPlaybackTimeouts(load: Duration(seconds: 2)),
      );
      others.add(again);
      subject = again;
      await pumpEventQueue();
      await again.play();
      await pumpEventQueue();
      await until(() => rebuilt.isNotEmpty);
      await until(() => !again.snapshot.isLoading && again.debugQueueLaneIdle);
      await pumpEventQueue();
      expect(again.snapshot.queueSongIds, ids);
    });

    test('a tap right after Stop keeps the queue', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      await handler.stop();
      expect(handler.snapshot.currentSongId, 'song-4');
      expect(handler.snapshot.currentIndex, 4);
      await handler.playFromIndex(1);
      release.complete();
      await calm();
      await check(six, audible: 'song-1');
    });

    for (final play in [true, false]) {
      test('Stop during the native load of a tap, play=$play', () async {
        await start(paused: false);
        final player = active();
        final load = player.loadGate = Completer<void>();
        final entered = player.loadEntered = Completer<void>();
        await handler.playFromIndex(4);
        await entered.future;
        await handler.stop();
        if (play) unawaited(handler.play());
        load.complete();
        await idle();
        expect(handler.snapshot.queueSongIds, six);
        expect(active().isPlaying, play);
      });
    }

    test('Stop before a new queue lands, then Play loads it', () async {
      await start(paused: false);
      asked = six.reversed.toList();
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final work = outcome(
        handler.replaceQueue(asked, startIndex: 2, expandMatchFlows: false),
      );
      await entered.future;
      await handler.stop();
      load.complete();
      await work;
      await idle();
      await handler.play();
      await idle();
      await check(asked, audible: 'song-3');
      expect(active().isPlaying, isTrue);
    });

    for (final url in ['mms://radio.example.invalid/live', 'not a url']) {
      test('a station with a bad URL during the fill: $url', () async {
        await start(paused: false);
        final release = await landAndHoldFill(4, 'song-3');
        final radio = outcome(
          handler.playRadioStream(
            stationId: 'f',
            stationName: 'F',
            streamUrl: url,
          ),
        );
        release.complete();
        await radio;
        await idle();
        await check(six, audible: 'song-4');
      });
    }

    for (final station in [true, false]) {
      test('stopRadio during the fill, station=$station', () async {
        await start(paused: false);
        final release = await landAndHoldFill(4, 'song-3');
        final radio = station
            ? outcome(
                handler.playRadioStream(
                  stationId: 'f',
                  stationName: 'F',
                  streamUrl: 'https://radio.example.invalid/live',
                ),
              )
            : Future<void>.value();
        final stop = handler.stopRadio();
        release.complete();
        await Future.wait([radio, stop]);
        await idle();
        expect(handler.snapshot.queueSongIds, six);
      });
    }

    Future<void> expectSaved(List<String> ids) async {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      expect(handler.snapshot.queueSongIds, ids, reason: 'logical queue');
      expect(await saved(), ids, reason: 'saved queue');
      final current = handler.snapshot.currentSongId;
      expect(
        (await db.playQueueDao.getQueueState())!.currentIndex,
        handler.snapshot.currentIndex,
        reason: 'saved row',
      );
      final (again, _, _) = await createHandler(
        directory,
        12,
        queueWindow: smallWindow,
        sharedDatabase: db,
      );
      others.add(again);
      await pumpEventQueue();
      expect(again.snapshot.queueSongIds, ids, reason: 'after restart');
      expect(again.snapshot.currentSongId, current, reason: 'after restart');
    }

    Future<void> failSelection([String id = 'song-11']) async {
      final song = (await db.libraryDao.getSongsByIds([id])).single;
      final attempt = handler.beginPlaybackSelection(
        id,
        isExternal: true,
        song: song,
      );
      handler.notePlaybackSelectionStage(
        attempt,
        'provisionalPersistenceFailed',
      );
    }

    const before = ['song-9', 'song-10', 'song-11'];

    // The save of a new queue is lost when its load is overtaken or fails to
    // be recorded before the queue was written.
    test('a failed save during a new queue load saves the new queue', () async {
      await start(ids: before, count: 12);
      asked = six;
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final work = outcome(
        handler.replaceQueue(six, startIndex: 2, expandMatchFlows: false),
      );
      await entered.future;
      await failSelection();
      load.complete();
      await work;
      await idle();
      await expectSaved(six);
    });

    test('an edit just before a failed save is saved', () async {
      await start(count: 12);
      asked = [...six, 'song-7'];
      await handler.addToQueue(['song-7'], expandMatchFlows: false);
      await failSelection();
      await idle();
      await expectSaved([...six, 'song-7']);
    });

    test('a failing tap during a new queue load saves the new queue', () async {
      await start(ids: before, count: 12);
      asked = six;
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final work = outcome(handler.replaceQueue(six, expandMatchFlows: false));
      await entered.future;
      player.rejectNextSeek = true;
      final tap = outcome(handler.playFromIndex(0));
      await pumpEventQueue();
      load.complete();
      await tap;
      await work;
      await idle();
      await expectSaved(six);
    });

    /// The saved row and position, and what a restart on a phone shows.
    Future<NavisAudioHandler> restartOnPhone(int count) async {
      final (again, _, _) = await createHandler(
        directory,
        count,
        sharedDatabase: db,
        desktopRuntimeOverride: false,
      );
      others.add(again);
      await pumpEventQueue(times: 200);
      return again;
    }

    /// Restarted and played, so the tearDown can compare the player's part.
    Future<void> expectRestart(String current) async {
      final again = await restartOnPhone(6);
      subject = again;
      expect(again.snapshot.queueSongIds, six, reason: 'after restart');
      expect(again.snapshot.currentSongId, current, reason: 'after restart');
      await again.play();
      await until(() => !again.snapshot.isLoading && again.debugQueueLaneIdle);
    }

    Future<(int?, int)> savedPlace() async {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      final state = (await db.playQueueDao.getQueueState())!;
      return (state.currentIndex, state.positionMs);
    }

    test(
      'phone: Stop before a new queue lands keeps the old row and position',
      () async {
        await start(ids: before, count: 12, desktop: false);
        await handler.playFromIndex(1);
        await idle();
        await handler.seek(const Duration(seconds: 30));
        await handler.pause();
        final place = await savedPlace();
        expect(place, (1, 30000), reason: 'precondition');
        asked = six;
        final player = active();
        final load = player.loadGate = Completer<void>();
        final entered = player.loadEntered = Completer<void>();
        final work = outcome(
          handler.replaceQueue(six, startIndex: 4, expandMatchFlows: false),
        );
        await entered.future;
        await handler.stop();
        await Future<void>.delayed(const Duration(milliseconds: 450));
        final atStop = (await db.playQueueDao.getQueueState())!;
        expect((atStop.currentIndex, atStop.positionMs), place);
        // The load then fails: the new queue never lands.
        player.state = ProcessingState.idle;
        player.blockedLoadError = StateError('interrupted');
        load.complete();
        await work;
        await idle();
        expect(await savedPlace(), place);
        expect(await saved(), before);
        final again = await restartOnPhone(12);
        expect(again.snapshot.queueSongIds, before);
        expect(again.snapshot.currentSongId, 'song-10');
        // The failed load left a fresh, empty player: load the queue again
        // for the tearDown (Play alone does not, with or without the fill).
        await handler.playFromIndex(4);
        await idle();
      },
    );

    test('phone: a cut fill with a skipped song before the current one saves '
        'the place of the song that plays', () async {
      final ids = [for (var i = 0; i < 30; i++) 'song-$i'];
      await start(
        ids: ids,
        count: 30,
        window: const NavisQueueWindow(),
        desktop: false,
      );
      gate.fails.add('song-24');
      final release = gate.hold('song-12');
      unawaited(
        handler
            .replaceQueue(ids, startIndex: 25, expandMatchFlows: false)
            .catchError((Object _) {}),
      );
      await gate.entries['song-12']!.future;
      await pumpEventQueue();
      await handler.stop();
      release.complete();
      await calm();
      skipped = {'song-24'};
      await handler.play();
      await idle();
      await handler.seek(const Duration(seconds: 30));
      await handler.pause();
      await savedPlace();
      expect(await saved(), ids, reason: 'disk keeps every song');
      final again = await restartOnPhone(30);
      expect(again.snapshot.currentSongId, 'song-25');
    });

    test('phone: a new queue saves its row and position', () async {
      await start(desktop: false);
      await handler.playFromIndex(3);
      await idle();
      await handler.seek(const Duration(seconds: 30));
      await handler.pause();
      expect(await savedPlace(), (3, 30000));
      final again = await restartOnPhone(6);
      expect(again.snapshot.queueSongIds, six);
      expect(again.snapshot.currentSongId, 'song-3');
    });

    test('Clear while a new queue is being saved', () async {
      late _FaultyQueueDao dao;
      await start(count: 12, queueDao: (db) => dao = _FaultyQueueDao(db));
      asked = [];
      final release = dao.hold = Completer<void>();
      final work = outcome(
        handler.replaceQueue(six, startIndex: 2, expandMatchFlows: false),
      );
      await dao.held.future;
      final published = <int>[];
      final sub = handler.queue.listen((items) => published.add(items.length));
      await pumpEventQueue();
      published.clear();
      final clear = handler.clearQueue();
      release.complete();
      await Future.wait([work, clear]);
      await idle();
      await sub.cancel();
      expect(published, everyElement(0), reason: 'the old queue came back');
      expect(await saved(), isEmpty);
      final again = await restartOnPhone(12);
      expect(again.snapshot.queueSongIds, isEmpty);
    });

    test('phone: the place saved after a failed queue save', () async {
      late _FaultyQueueDao dao;
      await start(desktop: false, queueDao: (db) => dao = _FaultyQueueDao(db));
      await handler.playFromIndex(3);
      await idle();
      asked = six.sublist(1);
      dao.failNext = true;
      await handler.removeAt(0);
      await until(() => !dao.failNext);
      await handler.seek(const Duration(seconds: 30));
      await handler.pause();
      await savedPlace();
      expect(await saved(), six, reason: 'the save of the removal failed');
      final again = await restartOnPhone(6);
      expect(again.snapshot.currentSongId, 'song-3');
    });

    test('phone: a restore that skips an offline song saves the place of the '
        'song that played', () async {
      final ids = [for (var i = 0; i < 70; i++) 'song-$i'];
      await start(ids: ids, count: 70, window: const NavisQueueWindow());
      await handler.playFromIndex(30);
      await idle();
      await handler.pause();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await handler.disposeHandler();
      final (again, _, _) = await createHandler(
        directory,
        70,
        sharedDatabase: db,
        desktopRuntimeOverride: false,
        rebuiltPlayers: <ControllableAudioPlayer>[],
        wrapResolver: (base) => _HoldingGate(base)..fails.add('song-28'),
      );
      others.add(again);
      subject = again;
      skipped = {'song-28'};
      await pumpEventQueue();
      await again.play();
      await until(() => !again.snapshot.isLoading && again.debugQueueLaneIdle);
      await again.pause();
      await again.seek(const Duration(seconds: 30));
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(again.snapshot.queueSongIds, hasLength(69));
      expect(again.snapshot.currentSongId, 'song-30');
      expect(await saved(), ids, reason: 'the offline song stays on disk');
      final third = await restartOnPhone(70);
      expect(third.snapshot.currentSongId, 'song-30');
    });

    // A failed seek reloads the queue around the song, a fill of its own.
    for (final stop in [true, false]) {
      test('recovery fill cut by ${stop ? 'Stop' : 'a failing tap'}', () async {
        await start(paused: false);
        await handler.playFromIndex(4);
        await idle();
        final release = gate.hold('song-3');
        final loads = active().sourceLoads;
        active().rejectNextSeek = true;
        final seek = outcome(handler.seek(const Duration(seconds: 30)));
        await gate.entries['song-3']!.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () => fail('no recovery fill, loads=$loads'),
        );
        if (stop) {
          await handler.stop();
        } else {
          gate.fails.add('song-1');
          await handler.playFromIndex(1);
        }
        release.complete();
        await seek;
        await idle();
        await check(six);
        expect(handler.snapshot.currentSongId, 'song-4');
        expect(await saved(), six, reason: 'saved queue');
        await handler.disposeHandler();
        final again = await restartOnPhone(6);
        expect(again.snapshot.queueSongIds, six, reason: 'after restart');
        expect(again.snapshot.currentSongId, 'song-4', reason: 'after restart');
      });
    }

    test('recovery fill keeps a skipped song in the saved queue', () async {
      await start(paused: false, window: const NavisQueueWindow());
      await handler.playFromIndex(4);
      await idle();
      gate.fails.add('song-1');
      skipped.add('song-1');
      active().rejectNextSeek = true;
      await handler.seek(const Duration(seconds: 30));
      await idle();
      expect(await saved(), six, reason: 'saved queue');
    });

    /// Screen, player and restart all hold [ids], on [current].
    Future<void> expectCut(List<String> ids, String current) async {
      await check(ids, audible: current);
      expect(await saved(), ids, reason: 'saved queue');
      final again = await restartOnPhone(ids.length);
      expect(again.snapshot.queueSongIds, ids, reason: 'after restart');
      expect(again.snapshot.currentSongId, current, reason: 'after restart');
    }

    for (final count in [9, 60, 300]) {
      for (final row in [0, count ~/ 2, count - 1]) {
        for (final byStop in [true, false]) {
          final by = byStop ? 'Stop' : 'a failing tap';
          test('$count songs, start $row, fill cut by $by', () async {
            final ids = [for (var i = 0; i < count; i++) 'song-$i'];
            await start(
              ids: ids,
              count: count,
              window: const NavisQueueWindow(),
            );
            final next = ids[row == count - 1 ? row - 1 : row + 1];
            final release = gate.hold(next);
            final work = outcome(
              handler.replaceQueue(
                ids,
                startIndex: row,
                expandMatchFlows: false,
              ),
            );
            await gate.entries[next]!.future;
            await pumpEventQueue();
            if (byStop) {
              await handler.stop();
            } else {
              final target = ids.firstWhere(
                (id) => id != next && !active().sourceIds.contains(id),
              );
              gate.fails.add(target);
              await handler.playFromIndex(ids.indexOf(target));
            }
            release.complete();
            await work;
            await idle();
            await expectCut(ids, 'song-$row');
          });
        }
      }
    }

    test('a station during the fill, then Stop Radio', () async {
      await start(paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      final radio = handler.playRadioStream(
        stationId: 'f',
        stationName: 'F',
        streamUrl: 'https://radio.example.invalid/live',
      );
      release.complete();
      await radio;
      await idle();
      await handler.stopRadio();
      await idle();
      await expectCut(six, 'song-4');
    });

    for (final desktop in [true, false]) {
      for (final newQueue in [false, true]) {
        final fill = newQueue ? 'a new queue' : 'a far tap';
        test('quit during the fill of $fill, desktop=$desktop', () async {
          await start(desktop: desktop, paused: false);
          final ids = newQueue ? six.reversed.toList() : six;
          final current = newQueue ? 'song-1' : 'song-4';
          final Completer<void> release;
          if (newQueue) {
            release = gate.hold('song-0');
            unawaited(
              outcome(
                handler.replaceQueue(
                  ids,
                  startIndex: 4,
                  expandMatchFlows: false,
                ),
              ),
            );
            await gate.entries['song-0']!.future;
            await pumpEventQueue();
          } else {
            release = await landAndHoldFill(4, 'song-3');
          }
          // The process ends with the fill's song still resolving.
          await handler.disposeHandler();
          expect(await saved(), ids, reason: 'saved queue');
          final again = await restartOnPhone(6);
          subject = again;
          asked = ids;
          expect(again.snapshot.queueSongIds, ids, reason: 'after restart');
          expect(again.snapshot.currentSongId, current);
          await again.play();
          await until(
            () => !again.snapshot.isLoading && again.debugQueueLaneIdle,
          );
          release.complete();
        });
      }
    }

    // The fill's song can also resolve while the app is closing, when the
    // player no longer takes it.
    for (final desktop in [true, false]) {
      for (final saveFirst in [false, true]) {
        test('a song resolved during quit is kept, desktop=$desktop, '
            'saveFirst=$saveFirst', () async {
          await start(desktop: desktop, paused: false);
          final release = await landAndHoldFill(4, 'song-3');
          final saving = saveFirst
              ? handler.savePlaybackNow()
              : Future<void>.value();
          final quit = handler.disposeHandler();
          release.complete();
          await saving;
          await quit;
          await pumpEventQueue(times: 200);
          expect(await saved(), six, reason: 'saved queue');
          await expectRestart('song-4');
        });
      }

      // The edit runs on the lane while the app is closing, behind the fill.
      test(
        'an edit waiting at quit keeps every song, desktop=$desktop',
        () async {
          await start(desktop: desktop, paused: false);
          final release = await landAndHoldFill(4, 'song-3');
          final edit = outcome(
            handler.addToQueue(['song-2'], expandMatchFlows: false),
          );
          await pumpEventQueue();
          final quit = handler.disposeHandler();
          release.complete();
          await quit;
          await edit;
          await pumpEventQueue(times: 200);
          final stored = await saved();
          expect(stored, containsAllInOrder(six), reason: 'saved queue');
          final again = await restartOnPhone(6);
          subject = again;
          asked = stored;
          expect(
            again.snapshot.currentSongId,
            'song-4',
            reason: 'after restart',
          );
          await again.play();
          await until(
            () => !again.snapshot.isLoading && again.debugQueueLaneIdle,
          );
        },
      );

      test('quit with nothing loading, desktop=$desktop', () async {
        await start(desktop: desktop, paused: false);
        await handler.playFromIndex(4);
        await idle();
        await handler.disposeHandler();
        expect(await saved(), six, reason: 'saved queue');
        await expectRestart('song-4');
      });
    }

    // A retag is the one change to a song that reaches the queue's items; a
    // like or a rename stays in the library, where the screen reads it.
    test('songs retagged during the fill, then Stop', () async {
      await start(count: 8);
      final release = await landAndHoldFill(4, 'song-3');
      await handler.applySongIdentityAliases({
        'song-4': 'song-6',
        'song-0': 'song-7',
      });
      await handler.stop();
      release.complete();
      await calm();
      asked = ['song-7', 'song-1', 'song-2', 'song-3', 'song-6', 'song-5'];
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      expect(handler.snapshot.queueSongIds, asked);
      expect(handler.snapshot.currentSongId, 'song-6');
      expect(await saved(), asked);
      final again = await restartOnPhone(8);
      expect(again.snapshot.queueSongIds, asked);
      expect(again.snapshot.currentSongId, 'song-6');
      // The playing sources keep their old ids; a restart loads the new ones.
      await again.play();
      await until(() => !again.snapshot.isLoading && again.debugQueueLaneIdle);
      subject = again;
    });

    test('the playing song retagged during the fill, then Stop', () async {
      await start(count: 8, paused: false);
      final release = await landAndHoldFill(4, 'song-3');
      active().moveTo(1);
      await pumpEventQueue();
      await handler.applySongIdentityAliases({'song-5': 'song-6'});
      await handler.stop();
      release.complete();
      await calm();
      asked = ['song-0', 'song-1', 'song-2', 'song-3', 'song-4', 'song-6'];
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await calm();
      expect(handler.snapshot.queueSongIds, asked);
      expect(handler.snapshot.currentSongId, 'song-6');
      expect(await saved(), asked);
      final again = await restartOnPhone(8);
      expect(again.snapshot.queueSongIds, asked);
      expect(again.snapshot.currentSongId, 'song-6');
      await again.play();
      await until(() => !again.snapshot.isLoading && again.debugQueueLaneIdle);
      subject = again;
    });

    test('iOS: a new queue cut to two rows, then skips', () async {
      await start(ios: true, paused: false, count: 12);
      // Fresh songs: the fill has to resolve the one before the two.
      asked = [for (var i = 6; i < 12; i++) 'song-$i'];
      final release = gate.hold('song-6');
      final work = outcome(
        handler.replaceQueue(asked, startIndex: 1, expandMatchFlows: false),
      );
      await gate.entries['song-6']!.future;
      expect(active().sourceIds, ['song-7', 'song-8']);
      await pumpEventQueue();
      await handler.stop();
      release.complete();
      await work;
      await idle();
      await check(asked, audible: 'song-7');
      await handler.skipToNext();
      await idle();
      await handler.skipToNext();
      await idle();
      await expectCut(asked, 'song-9');
    });

    test('Keep Current during the fill, then a failing tap', () async {
      await start(paused: false, count: 9);
      final release = await landAndHoldFill(4, 'song-3');
      final keep = handler.retainCurrentSongAsQueue('song-4');
      release.complete();
      await keep;
      await idle();
      // The tap that fails is on a new queue (#1754): the kept song stays
      // alone, and none of the six comes back.
      gate.fails.add('song-6');
      await outcome(
        handler.replaceQueue([
          'song-6',
          'song-7',
          'song-8',
        ], expandMatchFlows: false),
      );
      await idle();
      asked = ['song-4'];
      await expectCut(asked, 'song-4');
    });

    test('Clear during the fill, then a queue that fails', () async {
      await start(paused: false, count: 9);
      final release = await landAndHoldFill(4, 'song-3');
      final clear = handler.clearQueue();
      release.complete();
      await clear;
      await idle();
      gate.fails.add('song-6');
      asked = ['song-6', 'song-7', 'song-8'];
      await outcome(handler.replaceQueue(asked, expandMatchFlows: false));
      await idle();
      expect(handler.snapshot.queueSongIds, isNot(contains('song-4')));
      asked = handler.snapshot.queueSongIds;
      expect(await saved(), asked);
      final again = await restartOnPhone(9);
      expect(again.snapshot.queueSongIds, asked);
    });

    test('an edit that waits behind a cut fill', () async {
      await start(paused: false, count: 7);
      final release = await landAndHoldFill(4, 'song-3');
      asked = [...six, 'song-6'];
      final edit = handler.addToQueue(['song-6'], expandMatchFlows: false);
      gate.fails.add('song-1');
      final tap = handler.playFromIndex(1);
      release.complete();
      await Future.wait([edit, tap]);
      await idle();
      await expectCut(asked, 'song-4');
    });

    // Android Auto resume restores outside the queue lane: the lane is idle
    // while its first song loads.
    test('a lane job ending during a restore outside the lane', () async {
      final ids = [for (var i = 0; i < 70; i++) 'song-$i'];
      await start(ids: ids, count: 70, window: const NavisQueueWindow());
      await Future<void>.delayed(const Duration(milliseconds: 450));
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final work = outcome(handler.playFromMediaId(AutoMediaRoot.resumeQueue));
      await entered.future;
      final published = <int>[];
      final sub = handler.queue.listen((items) => published.add(items.length));
      await handler.retainCurrentSongAsQueue('  ');
      await pumpEventQueue();
      expect(published, [70], reason: 'the running load was settled');
      await sub.cancel();
      load.complete();
      await work;
      await idle();
      await check(ids, audible: 'song-0');
    });

    // A restored queue's fill that is cancelled while it waits for the lane
    // never runs, and its own token is never cancelled.
    test('a restore fill cancelled while it waits for the lane', () async {
      final ids = [for (var i = 0; i < 70; i++) 'song-$i'];
      await start(ids: ids, count: 71, window: const NavisQueueWindow());
      await Future<void>.delayed(const Duration(milliseconds: 450));
      final player = active();
      final load = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final work = outcome(handler.playFromMediaId(AutoMediaRoot.resumeQueue));
      await entered.future;
      // An edit holds the lane, so the fill queues up behind it.
      final held = gate.hold('song-70');
      // The retain below cancels the edit too.
      final edit = outcome(
        handler.addToQueue(['song-70'], expandMatchFlows: false),
      );
      await gate.entries['song-70']!.future;
      load.complete();
      await work;
      final retain = handler.retainCurrentSongAsQueue('  ');
      held.complete();
      await Future.wait([edit, retain]);
      await calm();
      expect(handler.snapshot.isLoading, isFalse, reason: 'still loading');
      await check(ids, audible: 'song-0');
    });

    // Returns early after the lane has cancelled the fill: no new load
    // generation tells the handler that the fill is dead.
    test(
      'a blank retain-current cancels the fill without a new load',
      () async {
        await start(paused: false);
        final release = await landAndHoldFill(4, 'song-3');
        final retain = handler.retainCurrentSongAsQueue('  ');
        release.complete();
        await retain;
        await calm();
        expect(handler.snapshot.queueSongIds, six);
        // The screen still lists the pending queue: the loading flag and the
        // player's own rows show whether it was kept.
        expect(handler.snapshot.isLoading, isFalse, reason: 'still loading');
        expectNativeMirrorsQueue(handler, active());
      },
    );

    // Failed tap during the fill of a NEW queue: it is on screen whole, so it
    // must be the queue on disk too, with nothing else prompting a save.
    for (final two in [false, true]) {
      final taps = two ? 'two failing taps (V2b)' : 'a failing tap (V1)';
      test('a new queue after $taps is saved and survives a restart', () async {
        const window = NavisQueueWindow();
        await start(window: window);
        final other = six.reversed.toList();
        asked = other;
        final release = gate.hold('song-3');
        unawaited(
          handler
              .replaceQueue(other, startIndex: 4, expandMatchFlows: false)
              .catchError((Object _) {}),
        );
        await gate.entries['song-3']!.future;
        await pumpEventQueue();
        gate.fails.addAll(['song-4', if (two) 'song-5']);
        if (two) {
          final slow = gate.hold('song-4');
          await handler.playFromIndex(1);
          release.complete();
          await gate.entries['song-4']!.future;
          await handler.playFromIndex(0);
          slow.complete();
        } else {
          await handler.playFromIndex(1);
          release.complete();
        }
        await calm();
        await Future<void>.delayed(const Duration(milliseconds: 450));
        await calm();
        expect(handler.snapshot.queueSongIds, other, reason: 'screen');
        expect(await saved(), other, reason: 'disk');
        // A later position save must land on this queue, not an older one.
        await handler.pause();
        await calm();
        final (again, _, _) = await createHandler(
          directory,
          6,
          queueWindow: window,
          sharedDatabase: db,
        );
        others.add(again);
        await pumpEventQueue(times: 200);
        expect(again.snapshot.queueSongIds, other, reason: 'restart');
        expect(again.snapshot.currentSongId, 'song-1', reason: 'restart');
      });
    }

    // Only the loaded window is in the player, so native Repeat All would loop
    // over those songs alone.
    for (final (name, byStop, pressedAfter) in [
      ('Stop', true, false),
      ('a failing tap', false, false),
      ('Stop, then Repeat All pressed', true, true),
    ]) {
      test('Repeat All, 300 songs, the fill ended by $name', () async {
        final ids = [for (var i = 0; i < 300; i++) 'song-$i'];
        await start(ids: ids, count: 300, window: const NavisQueueWindow());
        const repeat = AudioServiceRepeatMode.all;
        if (!pressedAfter) await handler.setRepeatMode(repeat);
        final release = await landAndHoldFill(150, 'song-151');
        if (byStop) {
          await handler.stop();
          if (pressedAfter) await handler.setRepeatMode(repeat);
        } else {
          gate.fails.add('song-10');
          await handler.playFromIndex(10);
        }
        release.complete();
        await calm();
        expect(
          handler.playbackState.value.repeatMode,
          AudioServiceRepeatMode.all,
        );
        expect(
          (
            handler.snapshot.queueSongIds.length,
            active().loopMode == LoopMode.all,
          ),
          (300, false),
          reason: '(listed songs, native loop over the loaded songs)',
        );
      });
    }

    // One skipped row before the start song moves it up by one. The two offline
    // songs sit in the first batch of either insert order (farthest or nearest
    // first), and song-12 holds the second one.
    for (final byStop in [true, false]) {
      test(
        'a song skipped before the start row, then '
        '${byStop ? 'Stop' : 'a failing tap'}: the start song stays current',
        () async {
          final ids = [for (var i = 0; i < 30; i++) 'song-$i'];
          await start(ids: ids, count: 30, window: const NavisQueueWindow());
          gate.fails.addAll(['song-2', 'song-24']);
          final release = gate.hold('song-12');
          unawaited(
            handler
                .replaceQueue(ids, startIndex: 25, expandMatchFlows: false)
                .catchError((Object _) {}),
          );
          await gate.entries['song-12']!.future;
          await pumpEventQueue();
          expect(
            active().sourceIds.length,
            greaterThan(5),
            reason: 'the first batch before the start song is in the player',
          );
          if (byStop) {
            await handler.stop();
          } else {
            gate.fails.add('song-10');
            await handler.playFromIndex(10);
          }
          release.complete();
          await calm();
          final listed = handler.snapshot.queueSongIds;
          skipped = {if (listed.contains('song-2')) 'song-24' else 'song-2'};
          expect(listed, [
            for (final id in ids)
              if (!skipped.contains(id)) id,
          ]);
          expect(handler.snapshot.currentSongId, 'song-25');
          expect(handler.snapshot.currentIndex, listed.indexOf('song-25'));
          expect(active().sourceIds[active().index!], 'song-25');
        },
      );
    }
  });
}
