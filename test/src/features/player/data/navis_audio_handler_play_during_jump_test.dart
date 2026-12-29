// #1774: one Play while a far jump closes the old player killed the player, and
// the next move took hundreds of rows out of the queue. The real handler on the
// real just_audio: the usual fake player cannot show it.
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as platform;
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';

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

  @override
  Future<platform.LoadResponse> load(platform.LoadRequest request) {
    _at = request.initialIndex ?? 0;
    return super.load(request);
  }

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
  ) {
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

class _TrackedSource extends RangeCacheSource {
  new(super.id, super.file);
  bool released = false;

  @override
  void dispose() {
    released = true;
    super.dispose();
  }
}

/// Gives [songId] a source that tells whether it was let go.
class _TrackingResolver extends GatedSourceResolver {
  new(super.delegate, this.directory);
  final Directory directory;
  String? songId;
  _TrackedSource? source;

  @override
  Future<ResolvedPlaybackSource> resolveForSong(
    SongsTableData song, {
    bool preferLockCaching = true,
    bool allowStreaming = true,
    Duration? transcodeOffset,
    bool fastSeekBridge = false,
  }) async {
    if (song.id != songId) {
      return super.resolveForSong(
        song,
        preferLockCaching: preferLockCaching,
        allowStreaming: allowStreaming,
        transcodeOffset: transcodeOffset,
        fastSeekBridge: fastSeekBridge,
      );
    }
    final tracked = source = _TrackedSource(
      song.id,
      File('${directory.path}/tracked.mp3'),
    );
    return ResolvedPlaybackSource.lockCachedStream(
      songId: song.id,
      lockCachingStreamUri: tracked.uri,
      lockCachingAudioSource: tracked,
      cachedFilePath: (await tracked.cacheFile).path,
      metadata: const ResolvedPlaybackMetadata(isTranscoded: false),
    );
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
  late Future<int?> Function() savedPositionMs;
  GatedSourceResolver? resolver;
  late _TrackingResolver tracking;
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

  /// 500 songs, playing row 400: rows 0..367 are not in the player. With
  /// [savedAt] they are the queue of the last run, restored there and played.
  Future<void> start(
    _Device device, {
    Duration? savedAt,
    bool play = true,
  }) async {
    original = platform.JustAudioPlatform.instance;
    platform.JustAudioPlatform.instance = native = _Platform();
    final directory = await Directory.systemTemp.createTemp('navis-1774-');
    final (created, _, database) = await createHandler(
      directory,
      _count,
      desktopRuntimeOverride: device.desktop,
      iosRuntimeOverride: device.ios,
      savedQueueIndex: savedAt == null ? -1 : 400,
      seed: savedAt == null
          ? null
          : (db) => db.playQueueDao.saveQueue(
              currentIndex: 400,
              songIds: ids,
              positionMs: savedAt.inMilliseconds,
            ),
      wrapResolver: (base) => resolver = GatedSourceResolver(
        tracking = _TrackingResolver(base, directory),
      ),
      deckFactory: () =>
          LocalNavisPlayer(activateAudioSession: (_) async => true),
    );
    handler = created;
    saved = () async => [
      for (final entry in await database.playQueueDao.getQueueEntries())
        entry.song.id,
    ];
    savedPositionMs = () async =>
        (await database.playQueueDao.getQueueState())?.positionMs;
    addTearDown(() async {
      native.disposeGate = null;
      await handler.disposeHandler();
      await database.close();
      await directory.delete(recursive: true);
      platform.JustAudioPlatform.instance = original;
    });
    if (savedAt == null) {
      await handler.replaceQueue(ids, startIndex: 400, expandMatchFlows: false);
    }
    await quiet();
    if (play) await handler.play();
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

  /// Another player, or an empty one, under the queue: the edit finds it before
  /// it starts.
  Future<void> loseQueue({int songs = 1, int at = 0}) async {
    await handler.debugActivePlayer.setAudioSources([
      for (var i = 0; i < songs; i++)
        AudioSource.uri(Uri.parse('https://music.example.invalid/other$i')),
    ], initialIndex: at);
    await pumpEventQueue();
  }

  final edits = <String, Future<void> Function(int head)>{
    'move into the released songs': (head) =>
        handler.reorderQueue(head + 15, 21),
    'move inside the window': (head) =>
        handler.reorderQueue(head + 15, head + 20),
    'remove in the window': (head) => handler.removeAt(head + 15),
    'add': (head) => handler.addToQueue(['song-1'], expandMatchFlows: false),
    'play next': (head) =>
        handler.playNext(['song-1'], expandMatchFlows: false),
  };
  for (final MapEntry(key: name, value: edit) in edits.entries) {
    test('$name on a player that lost the queue changes the list, and Play '
        'loads it', () async {
      await start(desktop);
      final head = diagnostic('deferredHeadLength')! as int;
      final before = [...handler.snapshot.queueSongIds];
      await loseQueue();
      // The row on screen: what the edit keeps current.
      final shown = before[handler.snapshot.currentIndex!];
      await edit(head);
      await pumpEventQueue();

      final rows = [...handler.snapshot.queueSongIds];
      expect(rows, isNot(before));
      expect(
        rows,
        hasLength(
          _count +
              switch (name) {
                'remove in the window' => -1,
                'add' || 'play next' => 1,
                _ => 0,
              },
        ),
      );
      final current = handler.snapshot.currentIndex!;
      expect(rows[current], shown);

      await handler.play();
      await quiet();
      expect(diagnostic('playerMatchesQueue'), isTrue);
      expect(handler.snapshot.queueSongIds, rows);
      expect(handler.snapshot.currentIndex, current);
      expect(handler.debugActivePlayer.playing, isTrue);
      expect(await saved(), rows);
    });
  }

  test(
    'an edit on a lost player forgets the place of the restored queue',
    () async {
      await start(desktop, savedAt: const Duration(seconds: 83));
      // Two songs on, an ordinary advance.
      final player = handler.debugActivePlayer;
      nativePlayer().emit(
        index: player.currentIndex! + 2,
        position: const Duration(seconds: 5),
      );
      await quiet();
      await loseQueue();

      await handler.addToQueue(['song-1'], expandMatchFlows: false);
      await handler.pause();
      await quiet();

      expect(handler.snapshot.position, Duration.zero);
      for (var i = 0; i < 100 && await savedPositionMs() != 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(await savedPositionMs(), 0);
    },
  );

  test('a move refused by a lost player lets its source go and keeps the '
      'playing row', () async {
    await start(desktop);
    final head = diagnostic('deferredHeadLength')! as int;
    final at = handler.debugActivePlayer.currentIndex!;
    tracking.songId = 'song-480';
    resolver!
      ..blockedSongId = 'song-480'
      ..entered = Completer<void>()
      ..release = Completer<void>();
    // From the released songs behind the window to before the playing one.
    final move = handler
        .reorderQueue(480, head + 5)
        .then<Object?>((_) => null, onError: (Object error) => error);
    await resolver!.entered!.future;
    await loseQueue(songs: 100, at: at);
    resolver!.release!.complete();

    expect(await move, isStateError);
    expect(tracking.source!.released, isTrue);
    // The next edit still takes song-400 for the playing one.
    await handler.addToQueue(['song-1'], expandMatchFlows: false);
    await pumpEventQueue();
    expect(
      handler.snapshot.queueSongIds[handler.snapshot.currentIndex!],
      'song-400',
    );
  });

  test(
    'an edit on a lost player starts at the row that player names',
    () async {
      await start(desktop);
      final head = diagnostic('deferredHeadLength')! as int;
      await loseQueue(songs: 5, at: 2);

      await handler.addToQueue(['song-1'], expandMatchFlows: false);
      await pumpEventQueue();

      expect(handler.snapshot.currentIndex, head + 2);
    },
  );

  test(
    'an edit on a restored queue that was not played keeps its place',
    () async {
      const place = Duration(seconds: 83);
      await start(desktop, savedAt: place, play: false);
      expect(handler.snapshot.position, place);

      await handler.addToQueue(['song-1'], expandMatchFlows: false);
      await quiet();

      expect(handler.snapshot.position, place);
      expect(await savedPositionMs(), place.inMilliseconds);
    },
  );

  test('a queue edit during radio leaves the station alone', () async {
    await start(desktop);
    await handler.playRadioStream(
      stationId: 'r',
      stationName: 'R',
      streamUrl: 'https://radio.example.invalid/live',
    );
    await quiet();
    // Nothing to add: the queue is empty while a station plays.
    await handler.playNext([' '], expandMatchFlows: false);
    final loads = nativePlayer().loads.length;

    await handler.pause();
    await handler.play();
    await quiet();

    expect(nativePlayer().loads, hasLength(loads));
    expect(handler.debugActivePlayer.playing, isTrue);
    expect(handler.snapshot.queueSongIds, isEmpty);
    nativePlayer().emit(index: 0, position: const Duration(seconds: 20));
    await quiet();
    expect(handler.mediaItem.value?.id, 'radio:r');
  });

  test('an edit while the first song of a jump is still being read waits for '
      'it', () async {
    await start(desktop);
    resolver!
      ..blockedSongId = 'song-0'
      ..entered = Completer<void>()
      ..release = Completer<void>();
    final jumping = handler.playFromIndex(0);
    await resolver!.entered!.future;
    final adding = handler.addToQueue(['song-1'], expandMatchFlows: false);
    await pumpEventQueue();
    resolver!.release!.complete();
    await jumping;
    await adding;
    await quiet();

    expect(handler.snapshot.currentIndex, 0);
    expect(handler.snapshot.queueSongIds, hasLength(_count + 1));
    expect(diagnostic('playerMatchesQueue'), isTrue);
    expect(handler.debugActivePlayer.playing, isTrue);
  });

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
}
