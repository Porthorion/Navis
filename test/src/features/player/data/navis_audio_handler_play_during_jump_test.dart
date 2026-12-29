// #1774: one Play while a far jump closes the old player killed the player, and
// the next move took hundreds of rows out of the queue. The real handler on the
// real just_audio: the usual fake player cannot show it.
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart'
    show AudioServiceRepeatMode, AudioServiceShuffleMode, MediaItem;
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as platform;
import 'package:navis/src/features/player/data/navis_audio_handler.dart';

import '../../../third_party/fake_just_audio_platform.dart';
import 'navis_audio_handler_navigation_harness.dart';

const _count = 500;

/// A native player that follows its list, and can stop taking new songs.
class _Native extends FakeNativePlayer {
  new(super.id);

  int _at = 0;
  bool refusesInserts = false;

  /// Takes no insert that carries this song.
  String? refusesSong;
  int refusals = 0;

  /// The next range removal completes [removing] and waits for this.
  Completer<void>? removeGate;
  Completer<void>? removing;
  bool failsRemovals = false;

  /// Every loaded song ends shortly after its load.
  bool completesAfterLoad = false;

  @override
  Future<platform.LoadResponse> load(platform.LoadRequest request) {
    _at = request.initialIndex ?? 0;
    if (completesAfterLoad) Timer(const Duration(milliseconds: 100), complete);
    return super.load(request);
  }

  void complete() =>
      emit(state: platform.ProcessingStateMessage.completed, index: _at);

  @override
  Future<platform.ConcatenatingInsertAllResponse> concatenatingInsertAll(
    platform.ConcatenatingInsertAllRequest request,
  ) {
    if (refusesInserts ||
        request.children.any(
          (child) => child.toMap().toString().contains('/$refusesSong.mp3'),
        )) {
      refusals++;
      throw PlatformException(code: '1');
    }
    if (request.index <= _at) _at += request.children.length;
    emit(index: _at);
    return super.concatenatingInsertAll(request);
  }

  @override
  Future<platform.ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
    platform.ConcatenatingRemoveRangeRequest request,
  ) async {
    if (failsRemovals) throw PlatformException(code: '1');
    if (removeGate case final gate?) {
      removeGate = null;
      removing!.complete();
      await gate.future;
    }
    if (request.endIndex <= _at) _at -= request.endIndex - request.startIndex;
    emit(index: _at);
    return super.concatenatingRemoveRange(request);
  }

  @override
  Future<platform.ConcatenatingMoveResponse> concatenatingMove(
    platform.ConcatenatingMoveRequest request,
  ) {
    final from = request.currentIndex;
    final to = request.newIndex;
    if (from == _at) {
      _at = to;
    } else if (from < _at && to >= _at) {
      _at--;
    } else if (from > _at && to <= _at) {
      _at++;
    }
    emit(index: _at);
    return super.concatenatingMove(request);
  }

  @override
  Future<platform.SeekResponse> seek(platform.SeekRequest request) {
    _at = request.index ?? _at;
    emit(index: _at, position: request.position ?? Duration.zero);
    return super.seek(request);
  }

  @override
  Future<platform.SetPitchResponse> setPitch(
    platform.SetPitchRequest request,
  ) async => platform.SetPitchResponse();
}

class _Platform extends FakeJustAudioPlatform {
  @override
  Future<platform.AudioPlayerPlatform> init(
    platform.InitRequest request,
  ) async {
    initializations++;
    return player = _Native(request.id);
  }
}

typedef _Device = ({String name, bool desktop, bool ios});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => AudioServicePlatform.instance = NoOpAudioService());

  late platform.JustAudioPlatform original;
  late _Platform native;
  late NavisAudioHandler handler;
  late Future<List<String>> Function() saved;
  GatedSourceResolver? resolver;
  final ids = [for (var i = 0; i < _count; i++) 'song-$i'];

  Future<void> quiet() async {
    var calm = 0;
    for (var i = 0; i < 300 && calm < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      calm = handler.snapshot.isLoading ? 0 : calm + 1;
    }
  }

  Object? diagnostic(String key) => handler.collectPlaybackDiagnostics()[key];
  _Native nativePlayer() => native.player as _Native;

  /// 500 songs, playing row 400: rows 0..367 are not in the player.
  Future<void> start(_Device device) async {
    original = platform.JustAudioPlatform.instance;
    platform.JustAudioPlatform.instance = native = _Platform();
    final directory = await Directory.systemTemp.createTemp('navis-1774-');
    final (created, _, database) = await createHandler(
      directory,
      _count,
      desktopRuntimeOverride: device.desktop,
      iosRuntimeOverride: device.ios,
      wrapResolver: (base) => resolver = GatedSourceResolver(base),
      deckFactory: () => AudioPlayer(activateAudioSession: (_) async => true),
    );
    handler = created;
    saved = () async => [
      for (final entry in await database.playQueueDao.getQueueEntries())
        entry.song.id,
    ];
    addTearDown(() async {
      native.disposeGate = null;
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
      platform.JustAudioPlatform.instance = original;
    });
    await handler.replaceQueue(ids, startIndex: 400, expandMatchFlows: false);
    await quiet();
    await handler.play();
  }

  /// Jumps to row 0, which rebuilds the player, and runs [during] while the
  /// old player is still closing.
  Future<void> jump(Future<void> Function() during) async {
    native
      ..disposeGate = Completer<void>()
      ..closing = Completer<void>();
    final jumping = handler.playFromIndex(0);
    await native.closing!.future;
    await during();
    await pumpEventQueue();
    native.disposeGate!.complete();
    native.disposeGate = null;
    await jumping;
    await quiet();
  }

  Future<void> expectWholeQueue() async {
    expect(handler.snapshot.queueSongIds.toSet(), ids.toSet());
    expect(handler.snapshot.queueSongIds, hasLength(_count));
    expect((await saved()).toSet(), ids.toSet());
  }

  for (final device in <_Device>[
    (name: 'desktop', desktop: true, ios: false),
    (name: 'Android', desktop: false, ios: false),
    (name: 'iOS', desktop: false, ios: true),
  ]) {
    test(
      '${device.name}: Play during a far jump keeps the player and every row',
      () async {
        await start(device);
        await jump(() async => unawaited(handler.play()));

        expect(handler.snapshot.currentIndex, 0);
        expect(diagnostic('playerMatchesQueue'), isTrue);
        expect(handler.debugActivePlayer.playing, isTrue);

        // The reported moves: a row from the window into the released songs
        // and back, and Play next.
        await handler.playFromIndex(400);
        await quiet();
        final head = diagnostic('deferredHeadLength')! as int;
        await handler.reorderQueue(head + 15, 21);
        await handler.reorderQueue(
          20,
          diagnostic('deferredHeadLength')! as int,
        );
        await handler.reorderQueue(_count - 1, 390);
        await handler.playNext(['song-1'], expandMatchFlows: false);
        await pumpEventQueue();
        expect(handler.snapshot.queueSongIds, hasLength(_count + 1));
        expect(handler.snapshot.queueSongIds.toSet(), ids.toSet());
        await handler.skipToNext();
        expect(diagnostic('playerMatchesQueue'), isTrue);
      },
    );
  }

  const desktop = (name: 'desktop', desktop: true, ios: false);

  /// Play next with one song the native player takes no insert of.
  Future<void> playNextWithOneRefused() async {
    await start(desktop);
    nativePlayer().refusesSong = 'song-2';
    await handler.playNext([
      'song-1',
      'song-2',
      'song-3',
    ], expandMatchFlows: false);
    await pumpEventQueue();
    nativePlayer().refusesSong = null;
    expect(nativePlayer().refusals, greaterThan(0));
    expect(handler.snapshot.queueSongIds, hasLength(_count + 2));
  }

  test('a refused song leaves the player in step: the app follows it, Play '
      'resumes and songs are still loaded ahead', () async {
    await playNextWithOneRefused();
    await handler.addToQueue(['song-4'], expandMatchFlows: false);
    await quiet();
    expect(diagnostic('playerMatchesQueue'), isTrue);

    final player = handler.debugActivePlayer;
    final next = player.currentIndex! + 3;
    nativePlayer().emit(index: next, position: const Duration(seconds: 20));
    await quiet();
    final rows = handler.snapshot.queueSongIds;
    final shown = handler.snapshot.currentIndex!;
    expect(rows[shown], (player.sequence[next].tag as MediaItem).id);
    final loads = nativePlayer().loads.length;
    await handler.pause();
    await handler.play();
    await quiet();
    expect(nativePlayer().loads, hasLength(loads));
    expect(handler.snapshot.currentIndex, shown);
    expect(player.position.inSeconds, 20);

    final loaded = player.sequence.length;
    nativePlayer().emit(index: loaded - 2);
    await quiet();
    expect(player.sequence.length, greaterThan(loaded));
    expect(diagnostic('playerMatchesQueue'), isTrue);
  });

  test('a move after a refused song is made in the player', () async {
    await playNextWithOneRefused();
    final moved = handler.snapshot.queueSongIds[200];
    await handler.reorderQueue(200, 5);
    await quiet();

    expect(handler.snapshot.queueSongIds[5], moved);
    expect(diagnostic('playerMatchesQueue'), isTrue);
  });

  test('Play pressed together with the jump keeps the player', () async {
    await start(desktop);
    final jumping = handler.playFromIndex(0);
    unawaited(handler.play());
    await jumping;
    await quiet();
    expect(handler.snapshot.currentIndex, 0);
    expect(diagnostic('playerMatchesQueue'), isTrue);
    await expectWholeQueue();
  });

  for (final command in ['pause', 'stop']) {
    test('$command after that Play makes no sound', () async {
      await start(desktop);
      Future<void>? ended;
      await jump(() async {
        unawaited(handler.play());
        await pumpEventQueue();
        ended = command == 'pause' ? handler.pause() : handler.stop();
      });
      await ended;
      await quiet();

      expect(handler.debugActivePlayer.playing, isFalse);
      expect(nativePlayer().transport.lastOrNull, isNot('play'));
      await expectWholeQueue();
      // And the player still works.
      await handler.play();
      await quiet();
      expect(diagnostic('playerMatchesQueue'), isTrue);
    });
  }

  test('a second jump and Play during the close lands on the second', () async {
    await start(desktop);
    Future<void>? second;
    await jump(() async {
      unawaited(handler.play());
      await pumpEventQueue();
      second = handler.playFromIndex(100);
      unawaited(handler.play());
    });
    await second;
    await quiet();

    expect(handler.snapshot.currentIndex, 100);
    expect(diagnostic('playerMatchesQueue'), isTrue);
    await expectWholeQueue();
  });

  test(
    'a player that loses the queue during a move takes no insert, and no row '
    'leaves the queue',
    () async {
      await start(desktop);
      final head = diagnostic('deferredHeadLength')! as int;
      resolver!
        ..blockedSongId = 'song-30'
        ..entered = Completer<void>()
        ..release = Completer<void>();
      // Brings rows 21..367 back into the player.
      final move = handler
          .reorderQueue(head + 15, 21)
          .then<Object?>((_) => null, onError: (Object error) => error);
      await resolver!.entered!.future;
      // What the dead player of #1774 looked like: other songs, no inserts.
      await handler.debugActivePlayer.setAudioSources([
        AudioSource.uri(Uri.parse('https://music.example.invalid/other')),
      ]);
      nativePlayer().refusesInserts = true;
      resolver!.release!.complete();
      await move;
      await pumpEventQueue();

      expect(diagnostic('deferredHeadLength'), head);
      await expectWholeQueue();
    },
  );

  test('a refusal that arrives after the player went idle leaves each song '
      'once', () async {
    await start(desktop);
    final old = nativePlayer();
    final gate = Completer<void>();
    old.insertGate = gate;
    old.onEdit = (_) async => throw PlatformException(code: 'gone');
    final edit = handler.playNext([
      'song-1',
      'song-2',
      'song-3',
    ], expandMatchFlows: false);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    old.emit(state: platform.ProcessingStateMessage.idle);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    gate.complete();
    await edit;
    await quiet();
    await handler.pause();
    await handler.play();
    await quiet();
    final player = handler.debugActivePlayer;
    nativePlayer().emit(
      index: player.currentIndex,
      position: const Duration(seconds: 42),
    );
    await quiet();
    await handler.addToQueue(['song-4'], expandMatchFlows: false);
    await quiet();
    final shownAfterAdd = handler.snapshot.position.inSeconds;
    await handler.pause();
    await handler.play();
    await quiet();
    final songs = [for (final s in player.sequence) (s.tag as MediaItem).id];

    expect(
      (shown: shownAfterAdd, resumed: player.position.inSeconds),
      (shown: 42, resumed: 42),
    );
    expect(songs.toSet(), hasLength(songs.length));
    expect(diagnostic('playerMatchesQueue'), isTrue);
  });

  /// The player is rebuilt empty while the rows are still listed.
  Future<void> losePlayer() async {
    await handler.debugRecoverPlayersFromTimeout();
    await quiet();
    expect(handler.debugActivePlayer.sequence, isEmpty);
  }

  String? shownSong() {
    final index = handler.snapshot.currentIndex;
    return index == null ? null : handler.snapshot.queueSongIds[index];
  }

  Future<void> expectPlayingWholeQueueAt(String song) async {
    await quiet();
    expect(shownSong(), song);
    expect(diagnostic('playerMatchesQueue'), isTrue);
    await expectWholeQueue();
  }

  for (final taps in [1, 2]) {
    test('a row just before the window, tapped $taps time(s) on a lost '
        'player, plays', () async {
      await start(desktop);
      final row = (diagnostic('deferredHeadLength')! as int) - 1;
      final song = handler.snapshot.queueSongIds[row];
      await losePlayer();
      final first = handler.playFromIndex(row);
      if (taps == 2) unawaited(handler.playFromIndex(row));
      await first;
      await expectPlayingWholeQueueAt(song);
    });
  }

  test('Previous at the window start of a lost player plays', () async {
    await start(desktop);
    final head = diagnostic('deferredHeadLength')! as int;
    await handler.playFromIndex(head);
    await quiet();
    final song = handler.snapshot.queueSongIds[head - 1];
    await losePlayer();
    await handler.skipToPrevious();
    await expectPlayingWholeQueueAt(song);
  });

  AudioServiceShuffleMode shownShuffle() =>
      handler.playbackState.value.shuffleMode;

  /// Shuffled, on a row far enough into both orders that switching shuffle
  /// off has to bring played songs back into the player.
  Future<({List<String> order, String song})> startShuffled() async {
    await start(desktop);
    await handler.setShuffleMode(AudioServiceShuffleMode.all);
    await quiet();
    var row = 300;
    while (ids.indexOf(handler.snapshot.queueSongIds[row]) < 40) {
      row++;
    }
    await handler.playFromIndex(row);
    await quiet();
    return (order: [...handler.snapshot.queueSongIds], song: shownSong()!);
  }

  /// Switches shuffle off and runs [during] while the played songs prepare.
  Future<Object?> unshuffle(String song, Future<void> Function() during) async {
    resolver!
      ..blockedSongId = 'song-${ids.indexOf(song) - 3}'
      ..entered = Completer<void>()
      ..release = Completer<void>();
    final off = handler
        .setShuffleMode(AudioServiceShuffleMode.none)
        .then<Object?>((_) => null, onError: (Object error) => error);
    await resolver!.entered!.future;
    await during();
    resolver!.release!.complete();
    final error = await off;
    await quiet();
    return error;
  }

  /// What the dead player of #1774 looked like to the next insert.
  Future<void> replacePlayerSources() =>
      handler.debugActivePlayer.setAudioSources([
        AudioSource.uri(Uri.parse('https://music.example.invalid/other')),
      ]);

  Future<void> expectStillShuffled(List<String> order) async {
    expect(handler.snapshot.queueSongIds, order);
    expect(await saved(), order);
    expect(shownShuffle(), AudioServiceShuffleMode.all);
    expect(diagnostic('playerMatchesQueue'), isTrue);
  }

  test(
    'unshuffle that fails midway keeps every row and stays shuffled',
    () async {
      final (:order, :song) = await startShuffled();
      final row = order.indexOf(song);
      expect(await unshuffle(song, replacePlayerSources), isNull);

      expect(handler.snapshot.currentIndex, row);
      expect(handler.debugActivePlayer.playing, isTrue);
      await expectStillShuffled(order);
    },
  );

  test(
    'unshuffle on a lost player keeps every row and the current one',
    () async {
      final (:order, song: _) = await startShuffled();
      final row = handler.snapshot.currentIndex!;
      await losePlayer();

      await handler.setShuffleMode(AudioServiceShuffleMode.none);
      await quiet();

      expect(handler.snapshot.currentIndex, row);
      expect(handler.snapshot.position, lessThan(const Duration(seconds: 1)));
      await expectStillShuffled(order);
    },
  );

  test(
    'a row tapped while the unshuffle fails is played, with every row',
    () async {
      final (:order, :song) = await startShuffled();
      String? tapped;
      Future<void>? tap;
      await unshuffle(song, () async {
        await replacePlayerSources();
        // A row of the list shown mid-edit: a later song.
        final shown = handler.snapshot.queueSongIds;
        tapped = shown[shown.length - 20];
        tap = handler.playFromIndex(shown.length - 20);
        await pumpEventQueue();
      });
      await tap;
      await quiet();

      expect(shownSong(), tapped);
      await expectStillShuffled(order);
    },
  );

  test(
    'a queue that arrives while the unshuffle prepares is left alone',
    () async {
      final (order: _, :song) = await startShuffled();
      final newer = [for (var i = 0; i < 40; i++) 'song-${450 + i}'];
      Future<void>? replacing;
      late _Native old;
      var loads = 0;
      await unshuffle(song, () async {
        await replacePlayerSources();
        old = nativePlayer();
        loads = old.loads.length;
        replacing = handler.replaceQueue(
          newer,
          startIndex: 5,
          expandMatchFlows: false,
        );
        await pumpEventQueue();
      });
      await replacing;
      await quiet();

      // One load, the newer queue's: the old one is not reloaded under it.
      expect([
        ...old.loads.skip(loads),
        if (!identical(nativePlayer(), old)) ...nativePlayer().loads,
      ], hasLength(1));
      expect(handler.snapshot.queueSongIds, newer);
      expect(await saved(), newer);
      expect(shownSong(), newer[5]);
      expect(diagnostic('playerMatchesQueue'), isTrue);
    },
  );

  for (final (:on, :command) in [
    (on: true, command: 'a tap'),
    (on: true, command: 'Next'),
    (on: false, command: 'a tap'),
    (on: false, command: 'Next'),
  ]) {
    test('$command while the removal for shuffle ${on ? 'on' : 'off'} is held '
        'keeps the change', () async {
      if (on) {
        await start(desktop);
      } else {
        await startShuffled();
      }
      final old = nativePlayer();
      final loads = old.loads.length;
      final gate = old.removeGate = Completer<void>();
      old.removing = Completer<void>();
      final mode = on
          ? AudioServiceShuffleMode.all
          : AudioServiceShuffleMode.none;
      final change = handler.setShuffleMode(mode);
      await old.removing!.future;
      final row = handler.snapshot.currentIndex! + 1;
      final target = handler.snapshot.queueSongIds[row];
      final moved = command == 'Next'
          ? handler.skipToNext()
          : handler.playFromIndex(row);
      await pumpEventQueue();
      gate.complete();
      await change;
      await moved;
      await quiet();

      expect(shownShuffle(), mode);
      expect(shownSong(), target);
      expect(nativePlayer(), same(old));
      expect(old.loads, hasLength(loads));
      expect(diagnostic('playerMatchesQueue'), isTrue);
      await expectWholeQueue();
    });
  }

  for (final command in ['a tap', 'Next']) {
    test('$command while the removal for Keep Current is held keeps the queue '
        'and plays its song', () async {
      await start(desktop);
      final old = nativePlayer();
      final gate = old.removeGate = Completer<void>();
      old.removing = Completer<void>();
      final keep = handler.retainCurrentSongAsQueue(shownSong()!);
      await old.removing!.future;
      final row = handler.snapshot.currentIndex! + 1;
      final target = handler.snapshot.queueSongIds[row];
      final moved = command == 'Next'
          ? handler.skipToNext()
          : handler.playFromIndex(row);
      await pumpEventQueue();
      gate.complete();
      await keep;
      await moved;
      await quiet();

      expect(shownSong(), target);
      expect(diagnostic('playerMatchesQueue'), isTrue);
      await expectWholeQueue();
    });
  }

  test('a next shuffle pass whose removal always fails stops', () async {
    await start(desktop);
    await handler.setRepeatMode(AudioServiceRepeatMode.all);
    await handler.setShuffleMode(AudioServiceShuffleMode.all);
    await quiet();
    await handler.playFromIndex(_count - 1);
    await quiet();
    final player = nativePlayer();
    final loads = player.loads.length;
    player
      ..failsRemovals = true
      ..completesAfterLoad = true
      ..complete();
    await Future<void>.delayed(const Duration(seconds: 1));
    await quiet();

    expect(player.loads.length - loads, lessThanOrEqualTo(1));
    expect(handler.debugActivePlayer.playing, isFalse);
    expect(handler.playbackState.value.playing, isFalse);
    expect(shownShuffle(), AudioServiceShuffleMode.all);
    await expectWholeQueue();

    player
      ..failsRemovals = false
      ..completesAfterLoad = false;
    await handler.play();
    await quiet();
    expect(handler.playbackState.value.playing, isTrue);
    await handler.playFromIndex(20);
    await quiet();
    expect(handler.snapshot.currentIndex, 20);
    expect(diagnostic('playerMatchesQueue'), isTrue);
    await expectWholeQueue();
  });
}
