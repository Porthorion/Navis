import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/daos/cache_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/cache/data/rolling_cache_manager.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';

import 'navis_audio_handler_navigation_harness.dart';

/// Songs in [offline] cannot play for now.
class _OfflineResolver extends GatedSourceResolver {
  new(super.delegate, this.offline);
  final Set<String> offline;

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) {
    if (offline.contains(song.id)) {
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

/// What a desktop reopens on (#1556), when the queue was itself reopened: it
/// loads its current song first and keeps the songs that cannot play (#1597).
void main() {
  late Directory directory;
  late NavisAudioHandler handler;
  late NavisDatabase database;
  final decks = <ControllableAudioPlayer>[];
  final offline = <String>{};
  Timer? ticks;

  ControllableAudioPlayer deck() =>
      handler.debugActivePlayer as ControllableAudioPlayer;

  Future<void> wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  List<String> songIds(int count) => [
    for (var i = 0; i < count; i++) 'song-$i',
  ];

  Future<void> open(
    int count, {
    NavisDatabase? db,
    int row = 0,
    bool crossfade = false,
    NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
    RollingCacheManager Function(CacheDao)? rollingCache,
    Future<void> Function(NavisDatabase db)? seed,
  }) async {
    decks.clear();
    final (built, player, opened) = await createHandler(
      directory,
      count,
      sharedDatabase: db,
      desktopRuntimeOverride: true,
      positionStreams: true,
      crossfade: crossfade,
      players: decks,
      timeouts: timeouts,
      rollingCache: rollingCache,
      wrapResolver: (base) => _OfflineResolver(base, offline),
      seed: db != null
          ? null
          : (db) async {
              await db.playQueueDao.saveQueue(
                currentIndex: row,
                songIds: songIds(count),
                positionMs: 61000,
              );
              // What Play falls back to when it takes the queue for lost.
              await db.historyDao.addPlayHistory('song-0');
              await seed?.call(db);
            },
    );
    handler = built;
    database = opened;
    player.simulateProgress = true;
    for (final deck in decks) {
      deck.simulateProgress = true;
    }
    // Desktop engines repeat the index with every position report.
    ticks?.cancel();
    ticks = Timer.periodic(const Duration(milliseconds: 100), (_) {
      for (final deck in decks) {
        if (!deck.disposed && deck.index != null) deck.emitIndexAgain();
      }
    });
  }

  Future<List<String>> storedSongs() => database.playQueueDao.getQueueSongIds();

  Future<PlayQueueTableData> stored() async =>
      (await database.playQueueDao.getQueueState())!;

  Future<void> expectStored(
    List<String> songs,
    String current,
    Matcher positionMs,
  ) async {
    expect(await storedSongs(), songs);
    final state = await stored();
    expect(songs[state.currentIndex!], current);
    expect(state.positionMs, positionMs);
  }

  /// Checks what a kill now and a close now leave behind, then reopens.
  Future<void> expectReopensOn(
    List<String> songs,
    String current, {
    Matcher? positionMs,
  }) async {
    positionMs ??= lessThan(5000);
    await wait(700);
    await expectStored(songs, current, positionMs);
    await handler.savePlaybackNow();
    await expectStored(songs, current, positionMs);
    await handler.disposeHandler();
    await expectStored(songs, current, positionMs);
    await open(songs.length, db: database);
    expect(handler.snapshot.queueSongIds, songs);
    expect(handler.snapshot.currentSongId, current);
  }

  Future<void> play() async {
    await handler.play();
    await settleQueue(handler);
  }

  setUp(() async {
    offline.clear();
    directory = await Directory.systemTemp.createTemp('navis-saved-');
  });

  tearDown(() async {
    ticks?.cancel();
    await handler.disposeHandler();
    await database.close();
    await directory.delete(recursive: true);
  });

  for (final (count, row) in [(9, 4), (80, 40), (300, 150)]) {
    for (final some in ['every song', 'half offline']) {
      group('$count songs, $some: a reopened queue', () {
        final all = songIds(count);
        // Even rows can play in both cases.
        void setOffline() {
          if (some == 'half offline') {
            offline.addAll([for (var i = 1; i < count; i += 2) 'song-$i']);
          }
        }

        final next = some == 'half offline' ? row + 2 : row + 1;
        final previous = some == 'half offline' ? row - 2 : row - 1;

        Future<void> start() async {
          setOffline();
          await open(count, row: row);
          await play();
          expect(deck().audibleSongId, 'song-$row');
        }

        test('is saved after a song ends by itself', () async {
          await start();
          deck().finishCurrentTrack();
          await until(() => deck().audibleSongId == 'song-$next');
          await expectReopensOn(all, 'song-$next');
        });

        test('is saved after Next, and closed at once', () async {
          await start();
          await handler.skipToNext();
          await until(() => deck().audibleSongId == 'song-$next');
          await handler.savePlaybackNow();
          await expectStored(all, 'song-$next', lessThan(3000));
          await expectReopensOn(all, 'song-$next');
        });

        test('is saved after Previous', () async {
          await start();
          deck().simulatedPosition = Duration.zero;
          await handler.skipToPrevious();
          await settleQueue(handler);
          expect(deck().audibleSongId, 'song-$previous');
          await expectReopensOn(all, 'song-$previous');
        });

        test('is saved after a tap on its first song', () async {
          await start();
          await handler.playFromIndex(0);
          await settleQueue(handler);
          await expectReopensOn(all, 'song-0');
        });

        test('is saved after the playing song is removed', () async {
          await start();
          deck().emitQueueEditDiscontinuity = true;
          await handler.removeAt(row);
          await until(() => deck().audibleSongId == 'song-$next');
          await settleQueue(handler);
          await expectReopensOn([...all]..removeAt(row), 'song-$next');
        });

        test('is saved after Stop', () async {
          await start();
          await handler.skipToNext();
          await settleQueue(handler);
          deck().simulatedPosition = const Duration(seconds: 30);
          await handler.stop();
          await expectReopensOn(
            all,
            'song-$next',
            positionMs: inInclusiveRange(30000, 32000),
          );
        });

        test('keeps its songs through Shuffle before the first Play', () async {
          setOffline();
          await open(count, row: row);
          await handler.setShuffleMode(AudioServiceShuffleMode.all);
          await wait(700);
          expect(await storedSongs(), unorderedEquals(all));
          await play();
          await handler.skipToNext();
          await settleQueue(handler);
          await wait(700);
          final songs = await storedSongs();
          expect(songs, unorderedEquals(all));
          expect(songs[(await stored()).currentIndex!], deck().audibleSongId);
          await handler.setShuffleMode(AudioServiceShuffleMode.none);
          await expectReopensOn(all, deck().audibleSongId!);
        });

        test('keeps its order through Shuffle, Play Next and Shuffle off, and '
            'is saved after Next', () async {
          await start();
          await handler.setShuffleMode(AudioServiceShuffleMode.all);
          await handler.playNext(['song-0']);
          await handler.setShuffleMode(AudioServiceShuffleMode.none);
          final edited = [...all]..insert(row + 1, 'song-0');
          await expectStoredLater(storedSongs, edited);
          await handler.skipToNext();
          await settleQueue(handler);
          await expectReopensOn(edited, 'song-0');
        });

        test(
          'keeps the removal of an unplayed song, then Play and Next',
          () async {
            setOffline();
            await open(count, row: row);
            await handler.removeAt(row - 1);
            await play();
            await handler.skipToNext();
            await expectReopensOn([...all]..removeAt(row - 1), 'song-$next');
          },
        );

        test('keeps an edit made while its rest loads', () async {
          setOffline();
          await open(count, row: row);
          final gate = Completer<void>();
          final entered = Completer<void>();
          if (some == 'half offline') {
            // Nothing is added next to a song that waits.
            gate.complete();
            entered.complete();
          } else {
            deck()
              ..appendGate = gate
              ..appendEntered = entered;
          }
          await handler.play();
          await entered.future;
          final removing = handler.removeAt(1);
          await handler.savePlaybackNow();
          expect(await storedSongs(), containsAll([...all]..removeAt(1)));
          if (!gate.isCompleted) gate.complete();
          await removing;
          await handler.skipToNext();
          await settleQueue(handler);
          await expectReopensOn([...all]..removeAt(1), 'song-$next');
        });

        test('keeps songs and place through an output switch before the first '
            'Play', () async {
          setOffline();
          await open(count, row: row);
          await handler.switchOutput(
            () => ControllableAudioPlayer()..simulateProgress = true,
          );
          await wait(700);
          await handler.savePlaybackNow();
          await expectStored(all, 'song-$row', inInclusiveRange(61000, 63000));
          await play();
          await handler.skipToNext();
          await settleQueue(handler);
          await expectReopensOn(all, 'song-$next');
        });

        test('keeps the heard song while a tapped one loads', () async {
          await start();
          deck().simulatedPosition = const Duration(seconds: 100);
          final gate = Completer<void>();
          deck()
            ..loadGate = gate
            ..seekGate = gate;
          final far = count - 1 - (count - 1) % 2;
          final tap = handler.playFromIndex(far).catchError((Object _) {});
          await wait(400);
          await expectStored(
            all,
            'song-$row',
            inInclusiveRange(100000, 102000),
          );
          await handler.savePlaybackNow();
          await expectStored(
            all,
            'song-$row',
            inInclusiveRange(100000, 102000),
          );
          gate.complete();
          await tap;
          await settleQueue(handler);
          await expectReopensOn(all, 'song-$far');
        });

        test('stays through a station, and Clear leaves nothing', () async {
          await start();
          await handler.skipToNext();
          await until(() => deck().audibleSongId == 'song-$next');
          await handler.playRadioStream(
            stationId: 'r1',
            stationName: 'Radio',
            streamUrl: 'https://radio.example/stream',
          );
          await wait(400);
          await handler.savePlaybackNow();
          await expectStored(all, 'song-$next', lessThan(3000));
          await handler.clearQueue();
          await handler.savePlaybackNow();
          expect(await storedSongs(), isEmpty);
        });
      });
    }
  }

  test('a crossfade in a reopened queue saves the next song', () async {
    await open(80, row: 40, crossfade: true);
    await play();
    await handler.debugStartCrossfade();
    await handler.debugCompleteCrossfade();
    await expectReopensOn(songIds(80), 'song-41');
  });

  for (final station in [false, true]) {
    test('songs the player refuses while a reopened queue loads stay stored, '
        'also through Next, station: $station', () async {
      await open(80, row: 40);
      deck().failAppendSongId = 'song-41';
      await handler.play();
      await until(() => !handler.snapshot.isLoading);
      final listed = handler.snapshot.queueSongIds;
      expect(listed, isNot(contains('song-41')));
      expect(listed, contains('song-79'));
      deck().failAppendSongId = null;
      await handler.skipToNext();
      final next = listed[listed.indexOf('song-40') + 1];
      await until(() => deck().audibleSongId == next);
      if (station) {
        await handler.playRadioStream(
          stationId: 'r1',
          stationName: 'Radio',
          streamUrl: 'https://radio.example/stream',
        );
      }
      await expectReopensOn(songIds(80), next);
    });
  }

  test('closing while a song is dragged into the loaded part keeps '
      'it', () async {
    await open(300);
    await play();
    final gate = deck().insertGate = Completer<void>();
    final moving = handler.reorderQueue(250, 13);
    await until(() => deck().insertGate == null, reason: 'the insert began');
    await handler.savePlaybackNow();
    expect(await storedSongs(), songIds(300));
    gate.complete();
    await moving;
    final moved = songIds(300)..remove('song-250');
    await wait(700);
    expect(await storedSongs(), moved..insert(13, 'song-250'));
  });

  for (final playing in [true, false]) {
    for (final fails in [false, true]) {
      test('closing during an output switch keeps row and position '
          '(playing: $playing, reload fails: $fails)', () async {
        await open(4, row: 2);
        await play();
        if (!playing) await handler.pause();
        deck().simulatedPosition = const Duration(seconds: 90);
        final gate = Completer<void>();
        final entered = Completer<void>();
        final next = ControllableAudioPlayer()
          ..loadGate = gate
          ..loadEntered = entered;
        final switching = handler
            .switchOutput(() => next)
            .catchError((Object _) {});
        await entered.future;
        next.emitIndexAgain();
        await wait(400);
        await handler.savePlaybackNow();
        final place = inInclusiveRange(90000, 92000);
        await expectStored(songIds(4), 'song-2', place);
        if (fails) {
          gate.completeError(StateError('no route'));
        } else {
          gate.complete();
        }
        await switching;
        await wait(400);
        await handler.savePlaybackNow();
        await expectStored(songIds(4), 'song-2', place);
        await handler.skipToNext();
        await wait(700);
        await handler.savePlaybackNow();
        await expectStored(songIds(4), 'song-3', lessThan(5000));
      });
    }
  }

  test('Next whose player call hangs saves no old position with the new '
      'row', () async {
    await open(
      4,
      timeouts: const NavisPlaybackTimeouts(
        control: Duration(milliseconds: 100),
      ),
    );
    await play();
    deck().simulatedPosition = const Duration(seconds: 90);
    final seek = deck().seekGate = Completer<void>();
    final reload = deck().replacementLoadGate = Completer<void>();
    final next = handler.skipToNext().catchError((Object _) {});
    for (var i = 0; i < 6; i++) {
      await wait(100);
      await handler.savePlaybackNow();
      final state = await stored();
      expect((
        state.currentIndex,
        state.positionMs >= 90000,
      ), anyOf((0, true), (1, false)));
    }
    expect(decks.length, greaterThan(1), reason: 'the player was replaced');
    reload.complete();
    seek.complete();
    await next;
  });

  group('a song only downloaded, that left the server', () {
    /// song-5's file is gone; [inAppStorage] says whether it lay there.
    Future<void> reopen({required bool inAppStorage}) async {
      await open(
        9,
        row: 4,
        rollingCache: (dao) => RollingCacheManager(
          cacheDao: dao,
          readSupportDirectory: () async =>
              inAppStorage ? directory : Directory('${directory.path}/app'),
          isIOS: false,
        ),
        seed: (db) async {
          await (db.update(
            db.songsTable,
          )..where((song) => song.id.equals('song-5'))).write(
            SongsTableCompanion(serverDeletedAt: Value(DateTime.now())),
          );
          final gone = inAppStorage
              ? '${directory.path}/audio/song-5.mp3'
              : '${directory.path}/drive/song-5.mp3';
          await (db.update(db.cachedTracksTable)
                ..where((track) => track.songId.equals('song-5')))
              .write(CachedTracksTableCompanion(filePath: Value(gone)));
        },
      );
    }

    test('stays queued while its drive is away, and is passed over', () async {
      await reopen(inAppStorage: false);
      await play();
      await wait(700);
      expect(await storedSongs(), songIds(9));
      deck().finishCurrentTrack();
      await until(() => deck().audibleSongId == 'song-6');
      await expectReopensOn(songIds(9), 'song-6');
      // The drive is back: it plays again.
      final file = File('${directory.path}/drive/song-5.mp3');
      await file.create(recursive: true);
      await file.writeAsBytes([1, 2, 3]);
      await handler.playFromIndex(5);
      await until(() => deck().audibleSongId == 'song-5');
    });

    test('leaves the queue when its file is gone from app storage', () async {
      await reopen(inAppStorage: true);
      await play();
      await expectReopensOn(
        songIds(9)..remove('song-5'),
        'song-4',
        positionMs: inInclusiveRange(61000, 65000),
      );
    });
  });
}

Future<void> expectStoredLater(
  Future<List<String>> Function() read,
  List<String> songs,
) async {
  await Future<void>.delayed(const Duration(milliseconds: 700));
  expect(await read(), songs);
}
