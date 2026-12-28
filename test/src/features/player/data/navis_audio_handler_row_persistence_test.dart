import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' hide AudioPlayer;
import 'package:navis/src/database/daos/play_queue_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart' as schema;
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';

import 'navis_audio_handler_navigation_harness.dart';

/// Records what reaches the saved queue; saves can hang or fail.
class _RecordingQueueDao extends PlayQueueDao {
  new(super.attachedDatabase);

  /// The row of every write, songs included or not.
  final rows = <int?>[];
  Future<void>? hang;
  bool failing = false;

  /// Reads of the stored songs, full rows or ids only.
  int songReads = 0;

  @override
  Future<List<String>> getQueueSongIds() {
    songReads++;
    return super.getQueueSongIds();
  }

  Future<T> _write<T>(int? row, Future<T> Function() write) async {
    rows.add(row);
    if (hang case final hang?) await hang;
    if (failing) throw StateError('disk full');
    return await write();
  }

  @override
  Future<void> savePlaybackState({
    int? currentIndex,
    schema.ShuffleMode shuffleMode = schema.ShuffleMode.off,
    schema.RepeatMode repeatMode = schema.RepeatMode.off,
    int positionMs = 0,
  }) => _write(
    currentIndex,
    () => super.savePlaybackState(
      currentIndex: currentIndex,
      shuffleMode: shuffleMode,
      repeatMode: repeatMode,
      positionMs: positionMs,
    ),
  );

  @override
  Future<bool> saveQueue({
    int? currentIndex,
    required List<String> songIds,
    schema.ShuffleMode shuffleMode = schema.ShuffleMode.off,
    schema.RepeatMode repeatMode = schema.RepeatMode.off,
    int positionMs = 0,
    List<int>? originalOrder,
  }) => _write(
    currentIndex,
    () => super.saveQueue(
      currentIndex: currentIndex,
      songIds: songIds,
      shuffleMode: shuffleMode,
      repeatMode: repeatMode,
      positionMs: positionMs,
      originalOrder: originalOrder,
    ),
  );
}

/// Offline: every second song is not downloaded.
class _OfflineResolver extends GatedSourceResolver {
  new(super.delegate);

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) {
    if (int.parse(song.id.split('-').last).isOdd) {
      throw const PlaybackSourceTemporarilyUnavailableException('offline');
    }
    return super.resolveForSong(
      song,
      preferLockCaching: preferLockCaching,
      allowStreaming: allowStreaming,
      transcodeOffset: transcodeOffset,
      fastSeekBridge: fastSeekBridge,
    );
  }
}

/// mpv reports its position several times a second, and media_kit's player
/// repeats the current index with each report (#1556).
void main() {
  late Directory directory;
  late NavisAudioHandler handler;
  late ControllableAudioPlayer player;
  late NavisDatabase database;
  late _RecordingQueueDao dao;
  Timer? ticks;
  final decks = <ControllableAudioPlayer>[];

  Future<void> start({
    int songs = 4,
    bool crossfade = false,
    bool streams = false,
  }) async {
    decks.clear();
    (handler, player, database) = await createHandler(
      directory,
      songs,
      crossfade: crossfade,
      players: decks,
      sidecarStreams: streams,
      positionStreams: streams,
      desktopRuntimeOverride: true,
      createPlayQueueDao: (db) => dao = _RecordingQueueDao(db),
    );
  }

  void tick(List<ControllableAudioPlayer> Function() decks) =>
      ticks = Timer.periodic(const Duration(milliseconds: 100), (_) {
        for (final deck in decks()) {
          if (!deck.disposed && deck.index != null) {
            deck.emitIndexAgain();
          }
        }
      });

  /// Plays song-0 of 0..3 with everything saved, under engine ticks.
  Future<void> playing({bool crossfade = false}) async {
    await start(crossfade: crossfade);
    for (final deck in decks) {
      deck.simulateProgress = true;
    }
    await handler.replaceQueue([for (var i = 0; i < 4; i++) 'song-$i']);
    await handler.debugFlushQueuePersistence();
    tick(() => decks);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    dao.rows.clear();
  }

  Future<PlayQueueTableData> saved() async =>
      (await database.playQueueDao.getQueueState())!;

  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  Future<void> expectPlace(
    int row,
    Matcher position, {
    required List<String> songs,
  }) async {
    final state = await saved();
    expect([
      for (final song in await database.playQueueDao.getQueueItems()) song.id,
    ], songs);
    expect(state.currentIndex, row);
    expect(state.positionMs, position);
  }

  void advanceTo(int row) {
    player.index = row;
    player.emitIndexAgain();
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navis-row-');
  });

  tearDown(() async {
    ticks?.cancel();
    ticks = null;
    dao
      ..hang = null
      ..failing = false;
    await handler.disposeHandler();
    await database.close();
    await directory.delete(recursive: true);
  });

  test('a changed row is saved within a second under engine ticks', () async {
    await playing();
    advanceTo(1);
    await wait(1000);
    expect((await saved()).currentIndex, 1);
  });

  test('five seconds of ticks save the row once', () async {
    await playing();
    advanceTo(2);
    await wait(5000);
    expect(dao.rows, [2]);
  });

  test('Next is saved within a second under engine ticks', () async {
    await playing();
    await handler.skipToNext();
    await wait(1000);
    expect((await saved()).currentIndex, 1);
  });

  test('a natural advance is saved', () async {
    await playing();
    player.index = 3;
    player.emitAutoAdvance(from: 0, to: 3);
    player.emitIndexAgain();
    await wait(1000);
    expect((await saved()).currentIndex, 3);
  });

  test('a crossfade handoff is saved', () async {
    await playing(crossfade: true);
    await handler.debugStartCrossfade();
    await handler.debugCompleteCrossfade();
    expect(handler.snapshot.currentIndex, 1);
    await wait(1000);
    expect((await saved()).currentIndex, 1);
  });

  test('the playing song moved to another row is saved', () async {
    await playing();
    await handler.reorderQueue(0, 3);
    await wait(1000);
    expect((await saved()).currentIndex, 2);
    expect((await database.playQueueDao.getQueueItems()).map((s) => s.id), [
      'song-1',
      'song-2',
      'song-0',
      'song-3',
    ]);
  });

  test('the same song and row in a new queue is saved', () async {
    await playing();
    await handler.replaceQueue(['song-0', 'song-3']);
    await wait(1000);
    expect((await saved()).currentIndex, 0);
    expect((await database.playQueueDao.getQueueItems()).map((s) => s.id), [
      'song-0',
      'song-3',
    ]);
  });

  test('ticks do not starve the saves of pause and seek', () async {
    await playing();
    await handler.seek(const Duration(seconds: 42));
    await wait(1000);
    expect((await saved()).positionMs, inInclusiveRange(42000, 43500));

    dao.rows.clear();
    await handler.pause();
    await wait(1000);
    expect(dao.rows, isNotEmpty);
  });

  test('a paused song that still buffers is saved once', () async {
    await playing();
    await handler.pause();
    await wait(600);
    expect(dao.rows, hasLength(1));
    await wait(2000);
    expect(dao.rows, hasLength(1));
  });

  test('a failing database is not retried on every tick', () async {
    await playing();
    dao.failing = true;
    advanceTo(1);
    await wait(2000);
    expect(dao.rows, [1]);

    // The next save, whatever asks for it, still brings the row.
    dao.failing = false;
    await handler.pause();
    await wait(600);
    expect((await saved()).currentIndex, 1);
  });

  test(
    'a stuck database collects one waiting save, not one per tick',
    () async {
      await playing();
      final stuck = Completer<void>();
      dao.hang = stuck.future;
      advanceTo(1);
      await wait(500);
      advanceTo(2);
      await wait(1500);
      dao.hang = null;
      stuck.complete();
      await wait(500);
      expect(dao.rows, [1, 2]);
      expect((await saved()).currentIndex, 2);
    },
  );

  test('a playing station asks for no saves', () async {
    await playing();
    await handler.playRadioStream(
      stationId: 'r1',
      stationName: 'Radio',
      streamUrl: 'https://radio.example/stream',
    );
    dao.rows.clear();
    final before = _saveCount(handler);
    await wait(1500);
    expect(dao.rows, isEmpty);
    expect(_saveCount(handler), lessThanOrEqualTo(before + 1));
    await handler.savePlaybackNow();
    expect((await saved()).currentIndex, 0);
    expect(await database.playQueueDao.getQueueItems(), hasLength(4));
  });

  test('a quit behind a running save saves the newer row', () async {
    await playing();
    ticks?.cancel();
    final slow = Completer<void>();
    dao.hang = slow.future;
    final first = handler.savePlaybackNow();
    await until(() => dao.rows.length == 1, reason: 'the first save writes');
    dao.hang = null;
    advanceTo(1);
    final second = handler.savePlaybackNow();
    final third = handler.savePlaybackNow();
    slow.complete();
    await Future.wait([first, second, third]);
    expect((await saved()).currentIndex, 1);
    expect(dao.rows, [0, 1], reason: 'the third call joins the second');
  });

  test('a station started right after the song changed keeps the new row and '
      'its position', () async {
    await playing();
    advanceTo(1);
    player.simulatedPosition = const Duration(seconds: 33);
    await handler.playRadioStream(
      stationId: 'r1',
      stationName: 'Radio',
      streamUrl: 'https://radio.example/stream',
    );
    await handler.savePlaybackNow();
    expect((await saved()).currentIndex, 1);
    expect((await saved()).positionMs, inInclusiveRange(33000, 35000));
  });

  test('Clear right after an edit empties the stored queue, though that '
      'save hangs', () async {
    await playing();
    ticks?.cancel();
    advanceTo(1);
    final stuck = Completer<void>();
    dao.hang = stuck.future;
    await handler.removeAt(3);
    final clearing = handler.clearQueue();
    await wait(400);
    dao.hang = null;
    stuck.complete();
    await clearing;
    await wait(700);
    expect(await database.playQueueDao.getQueueSongIds(), isEmpty);
    await handler.savePlaybackNow();
    expect(await database.playQueueDao.getQueueSongIds(), isEmpty);
  });

  test('a stuck database does not hold a station back', () async {
    await playing();
    final stuck = Completer<void>();
    dao.hang = stuck.future;
    advanceTo(1);
    await handler
        .playRadioStream(
          stationId: 'r1',
          stationName: 'Radio',
          streamUrl: 'https://radio.example/stream',
        )
        .timeout(const Duration(seconds: 1));
    stuck.complete();
  });

  group('savePlaybackNow', () {
    test('saves row and position at once', () async {
      await playing();
      player.simulatedPosition = const Duration(seconds: 33);
      advanceTo(2);
      await handler.savePlaybackNow();
      final state = await saved();
      expect(state.currentIndex, 2);
      expect(state.positionMs, inInclusiveRange(33000, 34000));
    });

    test(
      'a hanging save is given up, and the next call does not wait',
      () async {
        await playing();
        final stuck = Completer<void>();
        dao.hang = stuck.future;
        final watch = Stopwatch()..start();
        await handler.savePlaybackNow();
        expect(watch.elapsedMilliseconds, inInclusiveRange(1500, 4000));
        watch.reset();
        await handler.savePlaybackNow();
        expect(watch.elapsedMilliseconds, lessThan(500));
        stuck.complete();
      },
    );

    test('a failing save completes', () async {
      await playing();
      dao.failing = true;
      await handler.savePlaybackNow();
    });

    test('never pairs a row with the songs of another queue', () async {
      await playing();
      final gate = Completer<void>();
      player.loadGate = gate;
      final replacing = handler.replaceQueue([
        'song-3',
        'song-2',
      ], startIndex: 1);
      await wait(700);
      await handler.savePlaybackNow();
      final songs = await database.playQueueDao.getQueueItems();
      final row = (await saved()).currentIndex;
      expect(
        (songs.length, row),
        anyOf((4, 0), (2, 1)),
        reason: 'the old queue at its row, or the new one at its row',
      );
      gate.complete();
      await replacing;
      await wait(1000);
      expect((await saved()).currentIndex, 1);
      expect(await database.playQueueDao.getQueueItems(), hasLength(2));
    });

    test('keeps the stored queue while it is still being read', () async {
      await start();
      await database.playQueueDao.saveQueue(
        currentIndex: 2,
        songIds: ['song-0', 'song-1', 'song-2'],
        positionMs: 61000,
      );
      await handler.disposeHandler();
      final db = database;
      late GatedPlayQueueDao gated;
      (handler, player, database) = await createHandler(
        directory,
        4,
        sharedDatabase: db,
        waitForReady: false,
        createPlayQueueDao: (db) => gated = GatedPlayQueueDao(db),
      );
      await gated.entered.future;
      await handler.savePlaybackNow();
      final state = await saved();
      expect(state.currentIndex, 2);
      expect(state.positionMs, 61000);
      expect(await database.playQueueDao.getQueueItems(), hasLength(3));
      gated.release.complete();
    });

    test('keeps a restored queue nobody played', () async {
      await start();
      await database.playQueueDao.saveQueue(
        currentIndex: 2,
        songIds: ['song-0', 'song-1', 'song-2'],
        positionMs: 61000,
      );
      await handler.disposeHandler();
      final db = database;
      (handler, player, database) = await createHandler(
        directory,
        4,
        sharedDatabase: db,
      );
      await handler.savePlaybackNow();
      final state = await saved();
      expect(state.currentIndex, 2);
      expect(state.positionMs, 61000);
      expect(await database.playQueueDao.getQueueItems(), hasLength(3));
    });

    test('keeps the saved place while Play is still loading it', () async {
      await start();
      await database.playQueueDao.saveQueue(
        currentIndex: 2,
        songIds: ['song-0', 'song-1', 'song-2'],
        positionMs: 61000,
      );
      await handler.disposeHandler();
      final db = database;
      (handler, player, database) = await createHandler(
        directory,
        4,
        sharedDatabase: db,
      );
      final gate = Completer<void>();
      player.loadGate = gate;
      // An idle app has saved the place already.
      await handler.savePlaybackNow();
      final play = handler.play();
      await wait(300);
      await handler.savePlaybackNow();
      final state = await saved();
      expect(state.currentIndex, 2);
      expect(state.positionMs, 61000);
      expect(await database.playQueueDao.getQueueItems(), hasLength(3));
      gate.complete();
      await play;
    });
  });

  // The player can hold another list than the stored one.
  group('a restored queue', () {
    /// Opens the app on [songs] stored songs at [row] and 61 s.
    Future<void> restore({
      int songs = 80,
      int row = 40,
      bool offline = false,
      bool desktop = true,
      List<String>? ids,
    }) async {
      await start(songs: songs);
      await database.playQueueDao.saveQueue(
        currentIndex: row,
        songIds: ids ?? [for (var i = 0; i < songs; i++) 'song-$i'],
        positionMs: 61000,
      );
      await handler.disposeHandler();
      final db = database;
      (handler, player, database) = await createHandler(
        directory,
        songs,
        sharedDatabase: db,
        desktopRuntimeOverride: desktop,
        wrapResolver: offline ? _OfflineResolver.new : null,
        createPlayQueueDao: (db) => dao = _RecordingQueueDao(db),
      );
      player.simulateProgress = true;
      tick(() => [player]);
    }

    Future<void> expectSaved(int row, Matcher position, {int songs = 80}) =>
        expectPlace(
          row,
          position,
          songs: [for (var i = 0; i < songs; i++) 'song-$i'],
        );

    /// Quits now: nothing in the saved queue may change.
    Future<void> quitChangesNothing() async {
      final before = await saved();
      await handler.savePlaybackNow();
      await expectSaved(before.currentIndex!, equals(before.positionMs));
    }

    test('survives Stop while its first song loads', () async {
      await restore();
      final gate = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final play = handler.play();
      await entered.future;
      await handler.stop();
      await quitChangesNothing();
      await wait(700);
      await quitChangesNothing();
      gate.complete();
      await play;
      await wait(700);
      await quitChangesNothing();
      await expectSaved(40, equals(61000));
    });

    test('survives a quit while its first song loads', () async {
      await restore();
      final gate = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final play = handler.play();
      await entered.future;
      await handler.savePlaybackNow();
      await expectSaved(40, equals(61000));
      gate.complete();
      await play;
      await wait(700);
      await expectSaved(40, inInclusiveRange(61000, 63000));
    });

    test('is saved with its live place while the rest loads', () async {
      await restore();
      final gate = player.appendGate = Completer<void>();
      final entered = player.appendEntered = Completer<void>();
      await handler.play();
      await entered.future;
      await wait(400);
      player.simulatedPosition = const Duration(seconds: 120);
      await handler.savePlaybackNow();
      await expectSaved(40, inInclusiveRange(120000, 121000));
      await handler.stop();
      await wait(400);
      await expectSaved(40, inInclusiveRange(120000, 122000));
      gate.complete();
      await wait(400);
      await quitChangesNothing();
    });

    test('keeps a Pause made while the rest loads', () async {
      await restore();
      final gate = player.appendGate = Completer<void>();
      final entered = player.appendEntered = Completer<void>();
      await handler.play();
      await entered.future;
      player.simulatedPosition = const Duration(seconds: 120);
      await handler.pause();
      gate.complete();
      await until(
        () => handler.queue.value.length == 80,
        reason: 'the queue loaded',
      );
      await wait(1000);
      await expectSaved(40, inInclusiveRange(120000, 121000));
    });

    test('keeps the playing song when the fill fails', () async {
      await restore();
      player.failAppendSongId = 'song-41';
      await handler.play();
      await wait(700);
      expect(handler.queue.value, hasLength(lessThan(80)));
      await expectSaved(40, inInclusiveRange(61000, 63000));
      player.simulatedPosition = const Duration(seconds: 120);
      await handler.savePlaybackNow();
      await expectSaved(40, inInclusiveRange(120000, 121000));
    });

    for (final (songs, row) in [(80, 40), (65, 64)]) {
      test('$songs songs, offline: the playing song is saved', () async {
        await restore(songs: songs, row: row, offline: true);
        await handler.play();
        await wait(1000);
        // The songs that cannot play stay queued.
        expect(handler.snapshot.queueSongIds, hasLength(songs));
        expect(handler.mediaItem.value?.id, 'song-$row');
        await expectSaved(row, inInclusiveRange(61000, 63000), songs: songs);
        await handler.pause();
        await wait(400);
        await expectSaved(row, inInclusiveRange(61000, 64000), songs: songs);
        await handler.savePlaybackNow();
        await expectSaved(row, inInclusiveRange(61000, 64000), songs: songs);
      });
    }

    test('offline, the next song is saved at its stored row', () async {
      await restore(offline: true);
      await handler.play();
      await wait(700);
      player.finishCurrentTrack();
      await wait(700);
      expect(handler.mediaItem.value?.id, 'song-42');
      await expectSaved(42, lessThan(2000));
    });

    test('offline, a station started after Play keeps the place', () async {
      await restore(offline: true);
      await handler.play();
      await wait(1500);
      await handler.playRadioStream(
        stationId: 'r1',
        stationName: 'Radio',
        streamUrl: 'https://radio.example/stream',
      );
      await wait(700);
      await handler.savePlaybackNow();
      await expectSaved(40, inInclusiveRange(61000, 64000));
    });

    test('offline, a repeat change keeps the place', () async {
      await restore(offline: true);
      await handler.play();
      await wait(700);
      await handler.setRepeatMode(AudioServiceRepeatMode.all);
      expect((await saved()).repeatMode, schema.RepeatMode.all);
      await expectSaved(40, inInclusiveRange(61000, 63000));
    });

    test('a repeat change while its first song loads is saved', () async {
      await restore();
      final gate = player.loadGate = Completer<void>();
      final entered = player.loadEntered = Completer<void>();
      final play = handler.play();
      await entered.future;
      await handler.setRepeatMode(AudioServiceRepeatMode.all);
      expect((await saved()).repeatMode, schema.RepeatMode.all);
      await expectSaved(40, equals(61000));
      gate.complete();
      await play;
    });

    test(
      'offline, a song listed twice is saved at its own row, and ticks do not '
      'read the queue again and again',
      () async {
        final ids = [for (var i = 0; i < 80; i++) 'song-$i']..[60] = 'song-40';
        await restore(offline: true, ids: ids);
        await handler.play();
        await wait(1000);
        await expectPlace(40, inInclusiveRange(61000, 63000), songs: ids);
        dao.rows.clear();
        dao.songReads = 0;
        await wait(3000);
        expect(dao.songReads, lessThanOrEqualTo(1));
        expect(dao.rows, hasLength(lessThanOrEqualTo(1)));
      },
    );

    test('is saved with its new place by a quit once loaded', () async {
      await restore();
      await handler.play();
      await until(
        () => handler.queue.value.length == 80,
        reason: 'the queue loaded',
      );
      await wait(400);
      player.simulatedPosition = const Duration(seconds: 120);
      await handler.savePlaybackNow();
      await expectSaved(40, inInclusiveRange(120000, 121000));
    });

    for (final (row, how, go) in [
      (40, 'Next', () => handler.skipToNext()),
      (40, 'a near tap', () => handler.playFromIndex(43)),
      (40, 'a far tap', () => handler.playFromIndex(75)),
    ]) {
      test('offline, before Play, $how onto a missing song keeps what is on '
          'screen', () async {
        await restore(row: row, offline: true);
        await go().catchError((Object _) {});
        await wait(1000);
        for (final quit in [false, true]) {
          if (quit) await handler.savePlaybackNow();
          final state = await saved();
          final ids = await database.playQueueDao.getQueueSongIds();
          expect(ids, hasLength(80));
          printOnFailure('${handler.mediaItem.value?.id} $state');
          expect(ids[state.currentIndex!], handler.mediaItem.value?.id);
          expect(state.positionMs, state.currentIndex == row ? 61000 : 0);
        }
      });
    }

    test('on a phone it is saved without a read of the stored songs', () async {
      await restore(offline: true, desktop: false);
      ticks!.cancel();
      await handler.play();
      await wait(700);
      await handler.pause();
      await wait(400);
      await expectSaved(40, inInclusiveRange(61000, 63000));
      expect(dao.songReads, 0);
      dao.rows.clear();
      await handler.savePlaybackNow();
      expect(dao.rows, isEmpty);
    });
  });

  for (final (songs, row) in [(9, 4), (80, 40)]) {
    test('a new album of $songs, offline, after Next onto a missing song while '
        'the rest loads: the playing song is saved', () async {
      decks.clear();
      (handler, player, database) = await createHandler(
        directory,
        songs,
        players: decks,
        desktopRuntimeOverride: true,
        wrapResolver: _OfflineResolver.new,
        createPlayQueueDao: (db) => dao = _RecordingQueueDao(db),
      );
      player.simulateProgress = true;
      tick(() => decks);
      final ids = [for (var i = 0; i < songs; i++) 'song-$i'];
      final gate = player.appendGate = Completer<void>();
      final entered = player.appendEntered = Completer<void>();
      final replacing = handler.replaceQueue(ids, startIndex: row);
      await entered.future;
      await wait(300);
      final next = handler.skipToNext().catchError((Object _) {});
      await wait(300);
      gate.complete();
      await next;
      await replacing.catchError((Object _) {});
      await wait(1000);
      expect(handler.mediaItem.value?.id, 'song-$row');
      // A new queue leaves out what cannot play now, up to the Next.
      final listed = handler.snapshot.queueSongIds;
      expect(
        listed,
        containsAll([for (var i = 0; i < songs; i += 2) 'song-$i']),
      );
      final at = listed.indexOf('song-$row');
      await expectPlace(at, lessThan(4000), songs: listed);
      await handler.savePlaybackNow();
      await expectPlace(at, lessThan(4000), songs: listed);
    });
  }

  for (final stop in [false, true]) {
    test('a seek after ${stop ? 'Stop' : 'Pause'} is saved, though a song was '
        'tapped and the next started by itself', () async {
      await playing();
      await handler.playFromIndex(1);
      await wait(600);
      player.finishCurrentTrack();
      await wait(700);
      expect((await saved()).currentIndex, 2);
      await (stop ? handler.stop() : handler.pause());
      await wait(600);
      unawaited(handler.seek(const Duration(seconds: 100)));
      await wait(1000);
      final state = await saved();
      expect(state.currentIndex, 2);
      expect(state.positionMs, 100000);
    });
  }

  test('a save still pending when another queue loads keeps place and songs '
      'together', () async {
    await playing();
    advanceTo(1);
    await wait(500);
    await handler.pause();
    final gate = player.loadGate = Completer<void>();
    final entered = player.loadEntered = Completer<void>();
    final replacing = handler.replaceQueue([
      'song-0',
      'song-3',
      'song-2',
    ], startIndex: 2);
    await entered.future;
    await wait(500);
    // The new queue is listed, and saved, before its song has loaded.
    await expectPlace(2, equals(0), songs: ['song-0', 'song-3', 'song-2']);
    gate.complete();
    await replacing;
    await wait(1000);
    await expectPlace(2, lessThan(2000), songs: ['song-0', 'song-3', 'song-2']);
  });

  test('Next on a silent player is saved as before on a phone', () async {
    (handler, player, database) = await createHandler(
      directory,
      4,
      desktopRuntimeOverride: false,
      createPlayQueueDao: (db) => dao = _RecordingQueueDao(db),
    );
    await handler.replaceQueue([for (var i = 0; i < 4; i++) 'song-$i']);
    await handler.pause();
    await handler.debugFlushQueuePersistence();
    player.state = ProcessingState.idle;
    dao.rows.clear();
    await handler.skipToNext();
    await wait(600);
    expect(player.state, ProcessingState.idle);
    expect(dao.rows, hasLength(1));
    expect(dao.songReads, 0);
  });

  for (final quit in [false, true]) {
    test('an edited queue saved by ${quit ? 'a quit' : 'its timer'} while a '
        'tapped song loads keeps the heard song with its position', () async {
      await start(songs: 9);
      player.simulateProgress = true;
      final ids = [for (var i = 0; i < 9; i++) 'song-$i'];
      await handler.replaceQueue(ids);
      await wait(600);
      player.simulatedPosition = const Duration(seconds: 42);
      await handler.savePlaybackNow();
      await expectPlace(0, inInclusiveRange(42000, 44000), songs: ids);
      await handler.removeAt(8);
      final gate = Completer<void>();
      player
        ..loadGate = gate
        ..seekGate = gate;
      final tap = handler.playFromIndex(5);
      await wait(quit ? 80 : 800);
      if (quit) await handler.savePlaybackNow();
      final edited = ids.sublist(0, 8);
      await expectPlace(0, inInclusiveRange(42000, 44000), songs: edited);
      gate.complete();
      await tap;
      await wait(1000);
      await expectPlace(5, lessThan(3000), songs: edited);
    });
  }

  test('an edited queue saved while the heard song loads again keeps its '
      'position, though the song is listed twice', () async {
    await start(songs: 9, streams: true);
    player.simulateProgress = true;
    final ids = [for (var i = 0; i < 9; i++) 'song-$i']..[6] = 'song-0';
    await handler.replaceQueue(ids);
    await handler.play();
    await wait(600);
    player.simulatedPosition = const Duration(seconds: 42);
    await handler.savePlaybackNow();
    expect((await saved()).positionMs, inInclusiveRange(42000, 44000));
    await handler.removeAt(8);
    final gate = player.loadGate = Completer<void>();
    final entered = player.loadEntered = Completer<void>();
    player
      ..state = ProcessingState.idle
      ..playbackEvents.addError(PlayerException(2002, 'Read timed out', 1));
    await entered.future.timeout(const Duration(seconds: 5));
    await wait(800);
    expect(await database.playQueueDao.getQueueSongIds(), ids.sublist(0, 8));
    final state = await saved();
    expect(state.currentIndex, 0);
    expect(state.positionMs, inInclusiveRange(42000, 44000));
    gate.complete();
  });

  test('an edited queue without the heard song starts the tapped one at 0 '
      'when it is saved while that loads', () async {
    await start(songs: 9);
    player.simulateProgress = true;
    final ids = [for (var i = 0; i < 9; i++) 'song-$i'];
    await handler.replaceQueue(ids);
    await wait(600);
    player.simulatedPosition = const Duration(seconds: 42);
    await handler.savePlaybackNow();
    final gate = player.loadGate = Completer<void>();
    final entered = player.loadEntered = Completer<void>();
    final replacing = handler.replaceQueue(['song-7', 'song-8'], startIndex: 1);
    await entered.future;
    await handler.debugFlushQueuePersistence();
    final state = await saved();
    final songs = await database.playQueueDao.getQueueSongIds();
    if (songs.length == 2) {
      expect((state.currentIndex, state.positionMs), (1, 0));
    } else {
      expect(state.currentIndex, 0);
      expect(state.positionMs, inInclusiveRange(42000, 44000));
    }
    gate.complete();
    await replacing;
  });

  test('a new row is saved although a tap follows at once, and stays when that '
      'tap fails', () async {
    await playing();
    advanceTo(1);
    await wait(50);
    final gate = player.seekGate = Completer<void>();
    final tap = handler.playFromIndex(3).catchError((Object _) {});
    await wait(500);
    expect((await saved()).currentIndex, 1);
    gate.completeError(StateError('native seek failed'));
    await tap;
    await wait(1000);
    expect(handler.mediaItem.value?.id, 'song-1');
    expect((await saved()).currentIndex, 1);
  });
}

int _saveCount(NavisAudioHandler handler) =>
    (handler.collectPlaybackDiagnostics()['persistence']!
            as Map<String, Object?>)['operations']!
        as int;
