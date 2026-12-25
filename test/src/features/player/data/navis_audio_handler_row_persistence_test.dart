import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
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

  Future<void> _write(int? row, Future<void> Function() write) async {
    rows.add(row);
    if (hang case final hang?) await hang;
    if (failing) throw StateError('disk full');
    await write();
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
  Future<void> saveQueue({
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

  Future<void> start({int songs = 4, bool crossfade = false}) async {
    decks.clear();
    (handler, player, database) = await createHandler(
      directory,
      songs,
      crossfade: crossfade,
      players: decks,
      desktopRuntimeOverride: true,
      createPlayQueueDao: (db) => dao = _RecordingQueueDao(db),
    );
  }

  /// Plays song-0 of 0..3 with everything saved, under engine ticks.
  Future<void> playing({bool crossfade = false}) async {
    await start(crossfade: crossfade);
    for (final deck in decks) {
      deck.simulateProgress = true;
    }
    await handler.replaceQueue([for (var i = 0; i < 4; i++) 'song-$i']);
    await handler.debugFlushQueuePersistence();
    ticks = Timer.periodic(const Duration(milliseconds: 100), (_) {
      for (final deck in decks) {
        if (!deck.disposed && deck.index != null) deck.emitIndexAgain();
      }
    });
    await Future<void>.delayed(const Duration(milliseconds: 600));
    dao.rows.clear();
  }

  Future<PlayQueueTableData> saved() async =>
      (await database.playQueueDao.getQueueState())!;

  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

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

  // More songs than one restore step loads: the first alone, then the rest.
  for (final desktop in [true, false]) {
    group('a restored queue of 80 songs, desktop: $desktop', () {
      final many = [for (var i = 0; i < 80; i++) 'song-$i'];

      Future<void> restoreMany({bool offline = false}) async {
        await start(songs: 80);
        await database.playQueueDao.saveQueue(
          currentIndex: 40,
          songIds: many,
          positionMs: 61000,
        );
        await handler.disposeHandler();
        final db = database;
        (handler, player, database) = await createHandler(
          directory,
          80,
          sharedDatabase: db,
          desktopRuntimeOverride: desktop,
          wrapResolver: offline ? _OfflineResolver.new : null,
          createPlayQueueDao: (db) => dao = _RecordingQueueDao(db),
        );
        player.simulateProgress = true;
        if (desktop) {
          ticks = Timer.periodic(const Duration(milliseconds: 100), (_) {
            if (!player.disposed && player.index != null) {
              player.emitIndexAgain();
            }
          });
        }
      }

      Future<void> expectAllSongs() async => expect([
        for (final song in await database.playQueueDao.getQueueItems()) song.id,
      ], many);

      /// Quits now: nothing in the saved queue may change.
      Future<void> quitChangesNothing() async {
        final before = await saved();
        await handler.savePlaybackNow();
        final after = await saved();
        expect(after.currentIndex, before.currentIndex);
        expect(after.positionMs, before.positionMs);
        await expectAllSongs();
      }

      test('survives Stop while its first song loads', () async {
        await restoreMany();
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
      });

      test('survives a quit while its first song loads', () async {
        await restoreMany();
        final gate = player.loadGate = Completer<void>();
        final entered = player.loadEntered = Completer<void>();
        final play = handler.play();
        await entered.future;
        await handler.savePlaybackNow();
        expect((await saved()).currentIndex, 40);
        expect((await saved()).positionMs, 61000);
        await expectAllSongs();
        gate.complete();
        await play;
        await wait(700);
        expect((await saved()).currentIndex, 40);
        await expectAllSongs();
      });

      test('survives a quit and a Stop while the rest loads', () async {
        await restoreMany();
        final gate = player.appendGate = Completer<void>();
        final entered = player.appendEntered = Completer<void>();
        await handler.play();
        await entered.future;
        await wait(400);
        player.simulatedPosition = const Duration(seconds: 120);
        await quitChangesNothing();
        await handler.stop();
        await wait(400);
        await quitChangesNothing();
        gate.complete();
        await wait(400);
        await quitChangesNothing();
      });

      test('survives a fill that fails', () async {
        await restoreMany();
        player.failAppendSongId = 'song-41';
        await handler.play();
        await wait(700);
        expect(handler.queue.value, hasLength(lessThan(80)));
        await handler.pause();
        await wait(400);
        player.simulatedPosition = const Duration(seconds: 120);
        await quitChangesNothing();
      });

      test('survives Play while offline', () async {
        await restoreMany(offline: true);
        await handler.play();
        await wait(700);
        expect(handler.queue.value, hasLength(40));
        await handler.pause();
        await wait(400);
        player.simulatedPosition = const Duration(seconds: 120);
        await quitChangesNothing();
      });

      test('is saved with its new place by a quit once loaded', () async {
        await restoreMany();
        await handler.play();
        await until(
          () => handler.queue.value.length == 80,
          reason: 'the queue loaded',
        );
        await wait(400);
        player.simulatedPosition = const Duration(seconds: 120);
        await handler.savePlaybackNow();
        expect((await saved()).currentIndex, 40);
        expect((await saved()).positionMs, inInclusiveRange(120000, 121000));
        await expectAllSongs();
      });
    });
  }
}

int _saveCount(NavisAudioHandler handler) =>
    (handler.collectPlaybackDiagnostics()['persistence']!
            as Map<String, Object?>)['operations']!
        as int;
