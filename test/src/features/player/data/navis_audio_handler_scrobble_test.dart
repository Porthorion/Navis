// Every listen past the scrobble threshold is submitted exactly once.
//
// The mobile runs give the handler position ticks and no playback event after
// the first ones: ExoPlayer and AVQueuePlayer stay silent once a song is
// buffered, and the next event already belongs to the next song.
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';

import 'navis_audio_handler_navigation_harness.dart';

typedef _Setup = ({
  NavisAudioHandler handler,
  ControllableAudioPlayer player,
  NoopScrobbleService scrobbles,
  NavisDatabase database,
});

List<String> _ids(int count) => [for (var i = 0; i < count; i++) 'song-$i'];

Future<_Setup> _setup({
  int songs = 3,
  int startIndex = 0,
  bool desktop = false,
  bool repeatAll = false,
  bool crossfade = false,
  NavisDatabase? shared,
  ControllableAudioPlayer? initialPlayer,
  List<ControllableAudioPlayer>? players,
  NavisQueueWindow window = const NavisQueueWindow(),
  NavisPlaybackTimeouts timeouts = const NavisPlaybackTimeouts(),
  PlaybackSourceResolver Function(PlaybackSourceResolver)? wrapResolver,
}) async {
  final dir = await Directory.systemTemp.createTemp('navis-scrobble-');
  final scrobbles = NoopScrobbleService();
  final (handler, player, database) = await createHandler(
    dir,
    songs,
    positionStreams: true,
    desktopRuntimeOverride: desktop,
    queueEndStartAgain: repeatAll,
    crossfade: crossfade,
    scrobbleService: scrobbles,
    sharedDatabase: shared,
    initialPlayer: initialPlayer,
    players: players,
    queueWindow: window,
    timeouts: timeouts,
    wrapResolver: wrapResolver,
  );
  addTearDown(() async {
    await handler.disposeHandler();
    if (shared == null) await database.close();
    await dir.delete(recursive: true);
  });
  if (shared == null) {
    await handler.replaceQueue(
      _ids(songs),
      startIndex: startIndex,
      expandMatchFlows: false,
    );
    await settleQueue(handler);
    await handler.play();
    await pumpEventQueue(times: 20);
  }
  return (
    handler: handler,
    player: player,
    scrobbles: scrobbles,
    database: database,
  );
}

/// Moves the player clock and lets the position stream tick, with no event.
Future<void> _tickAt(ControllableAudioPlayer player, num seconds) async {
  player.simulatedPosition = Duration(milliseconds: (seconds * 1000).round());
  await Future<void>.delayed(const Duration(milliseconds: 420));
}

ControllableAudioPlayer _activeDeck(_Setup setup) =>
    setup.handler.debugActivePlayer as ControllableAudioPlayer;

/// Fades into the next play. It takes over at 12 s, as after a long fade: past
/// the window that recognises a restart.
Future<void> _crossfadeOn(_Setup setup) async {
  final outgoing = _activeDeck(setup);
  final incoming = setup.handler.debugInactiveDeck! as ControllableAudioPlayer;
  incoming.simulateProgress = true;
  outgoing.simulatedPosition = const Duration(seconds: 175);
  setup.handler.debugCheckCrossfadeTrigger(outgoing.position);
  for (var i = 0; i < 200 && !incoming.playing; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  incoming.simulatedPosition = const Duration(seconds: 12);
  await setup.handler.debugCompleteCrossfade();
  expect(setup.handler.debugActivePlayer, same(incoming));
  await pumpEventQueue(times: 20);
}

Future<void> _saveAndClose(_Setup setup) async {
  await setup.handler.debugFlushQueuePersistence();
  await setup.handler.disposeHandler();
}

const _smallWindow = NavisQueueWindow(
  deferThreshold: 64,
  ahead: 16,
  lowWater: 4,
  page: 8,
  behind: 4,
  trimSlack: 2,
  nearJump: 8,
);

int _headLength(_Setup setup) =>
    setup.handler.collectPlaybackDiagnostics()['deferredHeadLength']! as int;

/// While [late], reports the shifted index of a queue edit only after the edit
/// returned, as desktop does.
class _LateIndexPlayer extends ControllableAudioPlayer {
  bool late = false;
  Duration lag = const Duration(milliseconds: 10);

  /// Further inserts fail once this many have landed.
  int? insertsLeft;
  int? _reported;
  int _pending = 0;

  @override
  int? get currentIndex => _pending > 0 ? _reported : index;

  Future<void> _lagged(Future<void> Function() edit) async {
    if (!late) return await edit();
    if (_pending++ == 0) _reported = index;
    await edit();
    unawaited(
      Future<void>.delayed(lag, () {
        if (--_pending > 0 || indexEvents.isClosed) return;
        indexEvents.add(index);
        playbackEvents.add(playbackEvent);
      }),
    );
  }

  @override
  Future<void> removeAudioSourceRange(int start, int end) =>
      _lagged(() => super.removeAudioSourceRange(start, end));

  @override
  Future<void> insertAudioSources(int at, List<AudioSource> sources) {
    if (insertsLeft case final left?) {
      if (left == 0) throw StateError('insert refused');
      insertsLeft = left - 1;
    }
    return _lagged(() => super.insertAudioSources(at, sources));
  }
}

/// While [steps], reports the index of a range edit row by row, as media_kit
/// does: a removal during the call, an insert after it returned (measured with
/// libmpv: 49 -> 48 -> 40 for nine removals, 40 -> 48 -> 49 for nine inserts).
class _SteppingIndexPlayer extends ControllableAudioPlayer {
  bool steps = false;

  Future<void> _walk(int to) async {
    while (index != to && !indexEvents.isClosed) {
      moveTo(index! + (to - index!).sign);
      playbackEvents.add(playbackEvent);
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  @override
  Future<void> removeAudioSourceRange(int start, int end) async {
    if (!steps || end > index!) return super.removeAudioSourceRange(start, end);
    final to = index! - (end - start);
    queuedSources.removeRange(start, end);
    await _walk(to);
  }

  @override
  Future<void> insertAudioSources(int at, List<AudioSource> sources) async {
    if (!steps || at > index!) return super.insertAudioSources(at, sources);
    queuedSources.insertAll(at, sources);
    unawaited(_walk(index! + sources.length));
  }
}

void main() {
  group('queue window', () {
    test('an updated copy of the playing song deep in a queue', () async {
      final s = await _setup(songs: 80, startIndex: 60, window: _smallWindow);
      final head = _headLength(s);
      expect(head, greaterThan(0));
      await _tickAt(s.player, 60);
      // A plain swap: the open listen does not hold this copy.
      s.handler.debugSetQueueItemOffset(60 - head, Duration.zero);
      await _tickAt(s.player, 95);
      await _tickAt(s.player, 179);
      expect(s.scrobbles.submissions, ['song-60']);
      expect(s.scrobbles.nowPlaying, ['song-60']);
    });

    test('trimming the played songs keeps the listen', () async {
      final player = _LateIndexPlayer();
      final s = await _setup(
        songs: 80,
        startIndex: 10,
        window: _smallWindow,
        initialPlayer: player,
      );
      player.late = true;
      final head = _headLength(s);
      for (var i = 0; i < 3; i++) {
        await _tickAt(player, 95);
        player.finishCurrentTrack();
        await _tickAt(player, 2);
      }
      await settleQueue(s.handler);
      expect(_headLength(s), greaterThan(head));
      await _tickAt(player, 95);
      const played = ['song-10', 'song-11', 'song-12', 'song-13'];
      expect(s.scrobbles.nowPlaying, played);
      expect(s.scrobbles.submissions, played);
    });

    test('a trim reported row by row names only heard songs', () async {
      final player = _SteppingIndexPlayer();
      final s = await _setup(
        songs: 80,
        startIndex: 10,
        window: _smallWindow,
        desktop: true,
        initialPlayer: player,
      );
      player.steps = true;
      final shown = <String?>[];
      final sub = s.handler.mediaItem.listen((item) => shown.add(item?.id));
      addTearDown(sub.cancel);
      final head = _headLength(s);
      final heard = [for (var i = 10; i < 20; i++) 'song-$i'];
      for (final _ in heard) {
        await _tickAt(player, 95);
        if (s.scrobbles.submissions.length == heard.length) break;
        player.finishCurrentTrack();
        await _tickAt(player, 2);
      }
      await settleQueue(s.handler);
      expect(_headLength(s), greaterThan(head + 6), reason: 'trimmed twice');
      expect(s.scrobbles.nowPlaying, heard);
      expect(s.scrobbles.submissions, heard);
      expect(shown.toSet(), heard.toSet());
      expect(s.handler.snapshot.currentIndex, 19);
    });

    test('a played song dragged below keeps the listen', () async {
      final player = _SteppingIndexPlayer();
      final s = await _setup(
        songs: 80,
        startIndex: 40,
        window: _smallWindow,
        desktop: true,
        initialPlayer: player,
      );
      player.steps = true;
      await _tickAt(player, 95);
      expect(_headLength(s), greaterThan(20));
      final shown = <String?>[];
      final sub = s.handler.mediaItem.listen((item) => shown.add(item?.id));
      addTearDown(sub.cancel);
      await s.handler.reorderQueue(20, 43);
      await settleQueue(s.handler);
      await _tickAt(player, 100);
      await _tickAt(player, 101);
      expect(s.handler.snapshot.currentIndex, 39);
      expect(s.handler.snapshot.queueSongIds[42], 'song-20');
      expect(shown.toSet(), {'song-40'});
      expect(s.scrobbles.nowPlaying, ['song-40']);
      expect(s.scrobbles.submissions, ['song-40']);
    });

    test('a song that starts during a trim is shown', () async {
      final player = _SteppingIndexPlayer();
      final s = await _setup(
        songs: 80,
        startIndex: 10,
        window: _smallWindow,
        initialPlayer: player,
      );
      final head = _headLength(s);
      player.removeGate = Completer<void>();
      player.removeEntered = Completer<void>();
      final gate = player.removeGate!;
      for (var i = 0; i < 3; i++) {
        player.finishCurrentTrack();
        await _tickAt(player, 2);
      }
      await player.removeEntered!.future;
      await _tickAt(player, 95);
      player.index = player.index! + 1;
      player.simulatedPosition = Duration.zero;
      gate.complete();
      for (var i = 0; i < 3; i++) {
        player.moveTo(player.index!);
        player.emitPlayerEvent();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await _tickAt(player, 1);
      expect(_headLength(s), greaterThan(head));
      expect(s.handler.snapshot.currentSongId, 'song-14');
      expect(s.handler.snapshot.currentIndex, 14);
      expect(s.scrobbles.nowPlaying, [for (var i = 10; i < 15; i++) 'song-$i']);
    });

    for (final (edit, call, twin, row) in const [
      ('release', 'insertAudioSources', 38, 40),
      ('trim', 'removeAudioSourceRange', 44, 39),
    ]) {
      test('a hung $edit keeps the listen of a song queued twice', () async {
        final s = await _setup(
          songs: 80,
          window: _smallWindow,
          players: [], // the rebuilt player is a fake too
          timeouts: const NavisPlaybackTimeouts(
            load: Duration(milliseconds: 300),
            reset: Duration(milliseconds: 300),
          ),
        );
        final ids = _ids(80)..[twin] = 'song-40';
        await s.handler.replaceQueue(
          ids,
          startIndex: 40,
          expandMatchFlows: false,
        );
        await settleQueue(s.handler);
        s.scrobbles.nowPlaying.clear();
        await _tickAt(s.player, 95);
        expect(s.scrobbles.submissions, ['song-40']);
        s.player.hang.add(call);
        await s.handler.reorderQueue(20, 43).catchError((Object _) {});
        await Future<void>.delayed(const Duration(milliseconds: 700));
        await settleQueue(s.handler);
        final rebuilt = _activeDeck(s);
        expect(rebuilt, isNot(same(s.player)));
        rebuilt.emitPlayerEvent();
        await _tickAt(rebuilt, 100);
        rebuilt.emitPlayerEvent();
        await _tickAt(rebuilt, 101);
        expect(s.handler.snapshot.currentIndex, row);
        expect(s.scrobbles.nowPlaying, isEmpty);
        expect(s.scrobbles.submissions, ['song-40']);
      });
    }

    Future<(_Setup, _LateIndexPlayer, List<SongsTableData>)>
    lateAboveTwin() async {
      final player = _LateIndexPlayer();
      final s = await _setup(songs: 6, initialPlayer: player);
      await s.handler.replaceQueue(
        ['song-0', 'song-1', 'song-1'],
        startIndex: 1,
        expandMatchFlows: false,
      );
      await settleQueue(s.handler);
      s.scrobbles.nowPlaying.clear();
      player
        ..late = true
        ..lag = const Duration(milliseconds: 600);
      await _tickAt(player, 95);
      final songs = await s.database.libraryDao.getSongsByIds([
        'song-3',
        'song-4',
        'song-5',
      ]);
      return (s, player, songs);
    }

    test('a run that fails keeps the row of the run before it', () async {
      final (s, player, songs) = await lateAboveTwin();
      player.insertsLeft = 1;
      final result = await s.handler.insertQueueRuns([
        QueueInsertRun(0, [songs[0]]),
        QueueInsertRun(1, songs.sublist(1)),
      ]);
      expect(result.skippedSongIds, ['song-3']);
      expect(player.currentIndex, 1, reason: 'not reported yet');
      expect(s.handler.snapshot.currentIndex, 3);
      expect(s.handler.snapshot.currentSongId, 'song-1');
      await _tickAt(player, 100);
      await _tickAt(player, 101);
      expect(s.handler.snapshot.currentIndex, 3);
      expect(s.scrobbles.nowPlaying, isEmpty);
      expect(s.scrobbles.submissions, ['song-1']);
    });

    test('a like between two edits keeps the playing row', () async {
      final (s, player, songs) = await lateAboveTwin();
      await s.handler.insertQueueRuns([QueueInsertRun(0, songs.sublist(0, 2))]);
      await s.handler.syncSongLikedState('song-1', liked: true);
      await s.handler.insertQueueRuns([QueueInsertRun(0, songs.sublist(2))]);
      expect(player.currentIndex, 1, reason: 'not reported yet');
      expect(s.handler.snapshot.currentIndex, 4);
      expect(s.handler.snapshot.currentSongId, 'song-1');
      await _tickAt(player, 100);
      await _tickAt(player, 101);
      expect(s.handler.snapshot.currentIndex, 4);
      expect(s.scrobbles.nowPlaying, isEmpty);
      expect(s.scrobbles.submissions, ['song-1']);
    });

    test('songs put back above the playing one keep the listen', () async {
      final player = _LateIndexPlayer();
      final s = await _setup(songs: 5, initialPlayer: player);
      await s.handler.replaceQueue(
        ['song-0', 'song-1', 'song-2'],
        startIndex: 1,
        expandMatchFlows: false,
      );
      await settleQueue(s.handler);
      s.scrobbles.nowPlaying.clear();
      player.late = true;
      await _tickAt(player, 95);
      final songs = await s.database.libraryDao.getSongsByIds([
        'song-3',
        'song-4',
      ]);
      await s.handler.insertQueueRuns([QueueInsertRun(0, songs)]);
      await settleQueue(s.handler);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await _tickAt(player, 100);
      expect(s.handler.snapshot.currentIndex, 3);
      expect(s.scrobbles.nowPlaying, isEmpty);
      expect(s.scrobbles.submissions, ['song-1']);
    });

    test('shuffle off keeps the listen', () async {
      final player = _LateIndexPlayer();
      final s = await _setup(
        songs: 80,
        startIndex: 40,
        window: _smallWindow,
        initialPlayer: player,
      );
      await s.handler.setShuffleMode(AudioServiceShuffleMode.all);
      await settleQueue(s.handler);
      player.late = true;
      await _tickAt(player, 95);
      await s.handler.setShuffleMode(AudioServiceShuffleMode.none);
      await settleQueue(s.handler);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await _tickAt(player, 100);
      expect(s.handler.snapshot.currentIndex, 40);
      expect(s.scrobbles.submissions, ['song-40']);
      expect(s.scrobbles.nowPlaying, ['song-40']);
    });
  });

  test(
    'an output switch that drops an earlier song keeps the listen',
    () async {
      late GatedSourceResolver gate;
      final players = <ControllableAudioPlayer>[];
      final s = await _setup(
        players: players,
        startIndex: 1,
        wrapResolver: (base) => gate = GatedSourceResolver(base),
      );
      await _tickAt(s.player, 95);
      expect(s.scrobbles.submissions, ['song-1']);
      gate
        ..blockedSongId = 'song-0'
        ..failure = StateError('gone');
      late ControllableAudioPlayer output;
      await s.handler.switchOutput(() {
        return output = ControllableAudioPlayer()
          ..positionPlayer = null
          ..simulatedPosition = const Duration(seconds: 95);
      });
      await settleQueue(s.handler);
      expect(s.handler.snapshot.queueSongIds, ['song-1', 'song-2']);
      expect(output.playing, isTrue);
      output.simulatedPosition = const Duration(seconds: 100);
      output.playbackEvents.add(output.playbackEvent);
      await pumpEventQueue(times: 20);
      expect(s.scrobbles.submissions, ['song-1']);
      expect(s.scrobbles.nowPlaying, ['song-1']);
    },
  );

  test(
    'the playing song tapped in another list counts from its start',
    () async {
      late GatedSourceResolver gate;
      final s = await _setup(
        wrapResolver: (base) => gate = GatedSourceResolver(base),
      );
      await _tickAt(s.player, 95);
      gate
        ..blockedSongId = 'song-0'
        ..entered = Completer<void>()
        ..release = Completer<void>();
      final tap = s.handler.replaceQueue(
        ['song-1', 'song-0'],
        startIndex: 1,
        expandMatchFlows: false,
      );
      await gate.entered!.future;
      s.player.simulatedPosition = const Duration(seconds: 97);
      s.player.emitPlayerEvent();
      await pumpEventQueue(times: 20);
      expect(s.scrobbles.submissions, ['song-0']);
      gate.release!.complete();
      await tap;
      await settleQueue(s.handler);
      await _tickAt(s.player, 2);
      expect(s.scrobbles.submissions, ['song-0']);
      await _tickAt(s.player, 95);
      expect(s.scrobbles.submissions, ['song-0', 'song-0']);
      expect(s.scrobbles.nowPlaying, ['song-0', 'song-0']);
    },
  );

  test('a song liked while its queue fills past a missing song', () async {
    late GatedSourceResolver gate;
    final s = await _setup(
      songs: 80,
      wrapResolver: (base) => gate = GatedSourceResolver(base),
    );
    gate
      ..blockedSongId = 'song-0'
      ..failure = StateError('gone')
      ..entered = Completer<void>()
      ..release = Completer<void>();
    s.scrobbles.nowPlaying.clear();
    final tap = s.handler.replaceQueue(
      _ids(80),
      startIndex: 40,
      expandMatchFlows: false,
    );
    await gate.entered!.future;
    await _tickAt(s.player, 95);
    s.player.emitPlayerEvent();
    await pumpEventQueue(times: 20);
    expect(s.scrobbles.submissions, ['song-40']);
    await s.handler.syncSongLikedState('song-40', liked: true);
    s.player.emitPlayerEvent();
    await pumpEventQueue(times: 20);
    gate.release!.complete();
    await tap;
    await settleQueue(s.handler);
    // The song's row moves only when the fill ends.
    s.player.emitPlayerEvent();
    await _tickAt(s.player, 100);
    expect(s.handler.snapshot.currentIndex, 39);
    expect(s.scrobbles.submissions, ['song-40']);
    expect(s.scrobbles.nowPlaying, ['song-40']);
  });

  group('no native event after the first seconds', () {
    test('a song that runs into the next one is submitted', () async {
      final s = await _setup();
      await _tickAt(s.player, 30);
      expect(s.scrobbles.submissions, isEmpty);
      await _tickAt(s.player, 95);
      await _tickAt(s.player, 179);
      expect(s.scrobbles.submissions, ['song-0']);
      s.player.finishCurrentTrack();
      await _tickAt(s.player, 2);
      expect(s.scrobbles.nowPlaying, ['song-0', 'song-1']);
      expect(s.scrobbles.submissions, ['song-0']);
      expect(
        s.scrobbles.submissionSessions.single,
        s.scrobbles.nowPlayingSessions.first,
      );
    });

    test('a skip counts after the threshold and not before', () async {
      final s = await _setup();
      await _tickAt(s.player, 91);
      await s.handler.skipToNext();
      await settleQueue(s.handler);
      await _tickAt(s.player, 80);
      await s.handler.skipToNext();
      await settleQueue(s.handler);
      await _tickAt(s.player, 5);
      expect(s.scrobbles.nowPlaying, _ids(3));
      expect(s.scrobbles.submissions, ['song-0']);
    });

    test('the same song twice in a row is two listens', () async {
      final s = await _setup();
      await s.handler.replaceQueue([
        'song-0',
        'song-0',
        'song-1',
      ], expandMatchFlows: false);
      await settleQueue(s.handler);
      s.scrobbles.nowPlaying.clear();
      for (var play = 0; play < 2; play++) {
        await _tickAt(s.player, 2);
        await _tickAt(s.player, 95);
        s.player.finishCurrentTrack();
      }
      await _tickAt(s.player, 2);
      expect(s.scrobbles.submissions, ['song-0', 'song-0']);
      expect(s.scrobbles.submissionSessions.toSet(), hasLength(2));
    });

    for (final one in [true, false]) {
      test(
        '${one ? 'Repeat One' : 'one song on Repeat All'} counts every loop',
        () async {
          final s = await _setup(songs: one ? 3 : 1, repeatAll: true);
          if (one) await s.handler.setRepeatMode(AudioServiceRepeatMode.one);
          expect(s.player.appliedLoopMode, one ? LoopMode.one : LoopMode.all);
          for (var play = 1; play <= 3; play++) {
            await _tickAt(s.player, 2);
            await _tickAt(s.player, 95);
            // A refreshed queue entry must not hide the next loop.
            if (play == 1) {
              await s.handler.syncSongLikedState('song-0', liked: true);
            }
            await _tickAt(s.player, 179);
            expect(s.scrobbles.submissions, hasLength(play));
            s.player.finishCurrentTrack();
          }
          await _tickAt(s.player, 2);
          await _tickAt(s.player, 40);
          expect(s.scrobbles.submissions, List.filled(3, 'song-0'));
          expect(
            await s.database.select(s.database.playHistoryTable).get(),
            hasLength(4),
          );
          expect(s.scrobbles.submissionSessions.toSet(), hasLength(3));
        },
      );
    }

    test(
      'an advance carrying the old clock is not a listen (iPhone)',
      () async {
        final s = await _setup(songs: 4);
        void stamp() => s.player
          ..nativePositionFrozen = true
          ..frozenStampPosition = s.player.simulatedPosition
          ..frozenStampTime = DateTime.now()
          ..emitPlayerEvent();
        stamp();
        for (var song = 0; song < 3; song++) {
          await _tickAt(s.player, 95);
          await _tickAt(s.player, 180);
          // AVQueuePlayer: the new index with the old position and stamp, and a
          // new stamp only a moment later.
          s.player
            ..moveTo(song + 1)
            ..emitPlayerEvent();
          await _tickAt(s.player, 180);
          expect(s.scrobbles.submissions, _ids(song + 1));
          s.player.simulatedPosition = const Duration(milliseconds: 500);
          stamp();
          await _tickAt(s.player, 1.2);
        }
        await _tickAt(s.player, 5);
        expect(s.scrobbles.submissions, _ids(3));
        expect(s.scrobbles.nowPlaying, _ids(4));
      },
    );

    test('a queue edit above the song keeps its listen', () async {
      final s = await _setup();
      await s.handler.skipToNext();
      await settleQueue(s.handler);
      s.player
        ..nativePositionFrozen = true
        ..frozenStampPosition = Duration.zero
        ..frozenStampTime = DateTime.now()
        ..emitPlayerEvent();
      await _tickAt(s.player, 60);
      // The index shifts under an unchanged stamp, and nothing follows.
      await s.handler.removeQueueItemAt(0);
      await settleQueue(s.handler);
      s.player.emitPlayerEvent();
      await _tickAt(s.player, 95);
      expect(s.scrobbles.submissions, ['song-1']);
      expect(s.scrobbles.nowPlaying, ['song-0', 'song-1']);
    });

    test('a new song under an unchanged stamp still counts', () async {
      final s = await _setup();
      s.player
        ..nativePositionFrozen = true
        ..frozenStampPosition = Duration.zero
        ..frozenStampTime = DateTime.now()
        ..emitPlayerEvent();
      await _tickAt(s.player, 30);
      // The next song takes the place of the removed one, and no later event
      // tells the stamp apart from an iPhone's stale one.
      await s.handler.removeQueueItemAt(0);
      await settleQueue(s.handler);
      s.player.emitPlayerEvent();
      await _tickAt(s.player, 95);
      expect(s.scrobbles.submissions, isEmpty);
      await Future<void>.delayed(const Duration(seconds: 3));
      await _tickAt(s.player, 98);
      expect(s.scrobbles.submissions, ['song-1']);
    });

    test('a song liked before a queue edit is still one listen', () async {
      final s = await _setup();
      await s.handler.skipToNext();
      await settleQueue(s.handler);
      await _tickAt(s.player, 95);
      expect(s.scrobbles.submissions, ['song-1']);
      await s.handler.syncSongLikedState('song-1', liked: true);
      await s.handler.removeQueueItemAt(0);
      await settleQueue(s.handler);
      await _tickAt(s.player, 100);
      expect(s.scrobbles.submissions, ['song-1']);
      expect(s.scrobbles.nowPlaying, ['song-0', 'song-1']);
    });

    test('radio is never submitted', () async {
      final s = await _setup();
      await s.handler.playRadioStream(
        stationId: 's',
        stationName: 'Station',
        streamUrl: 'https://radio.example/stream',
      );
      await s.handler.play();
      s.scrobbles.nowPlaying.clear();
      await _tickAt(s.player, 2);
      await _tickAt(s.player, 170);
      expect(s.scrobbles.nowPlaying, isEmpty);
      expect(s.scrobbles.submissions, isEmpty);
    });
  });

  test('desktop events count every loop', () async {
    final s = await _setup(desktop: true, repeatAll: true, songs: 1);
    for (var play = 0; play < 4; play++) {
      for (final seconds in [1, 95, 179]) {
        s.player.simulatedPosition = Duration(seconds: seconds);
        s.player.emitPlayerEvent();
        await pumpEventQueue(times: 20);
      }
      if (play < 3) s.player.finishCurrentTrack();
      await pumpEventQueue(times: 20);
    }
    expect(s.scrobbles.nowPlaying, hasLength(4));
    expect(s.scrobbles.submissions, hasLength(4));
  });

  test('a clock running on a stuck desktop backend is not a listen', () async {
    final s = await _setup(desktop: true);
    s.player
      ..nativePositionFrozen = true
      ..frozenStampPosition = const Duration(seconds: 30)
      ..frozenStampTime = DateTime.now();
    await _tickAt(s.player, 95);
    expect(s.scrobbles.submissions, isEmpty);
  });

  test('a stream cut before the threshold is not submitted', () async {
    final s = await _setup(songs: 1);
    s.player.finishCurrentTrack(endPosition: const Duration(seconds: 30));
    await pumpEventQueue(times: 20);
    expect(s.player.state, ProcessingState.completed);
    expect(s.scrobbles.submissions, isEmpty);
  });

  test('a reload past the threshold continues the same listen', () async {
    final s = await _setup();
    await _tickAt(s.player, 95);
    // A reopened source: reported as an advance, at 0 for a moment.
    s.player
      ..simulatedPosition = Duration.zero
      ..emitDiscontinuity(PositionDiscontinuityReason.autoAdvance)
      ..emitPlayerEvent();
    await _tickAt(s.player, 0);
    await _tickAt(s.player, 96);
    s.player.emitPlayerEvent();
    await _tickAt(s.player, 170);
    expect(s.scrobbles.nowPlaying, ['song-0']);
    expect(s.scrobbles.submissions, ['song-0']);
  });

  test('without a known duration the end of the song counts, once', () async {
    final s = await _setup(songs: 1);
    s.player.simulatedDuration = Duration.zero;
    await _tickAt(s.player, 4);
    expect(s.scrobbles.submissions, isEmpty);
    s.player.finishCurrentTrack(endPosition: const Duration(seconds: 5));
    await pumpEventQueue(times: 20);
    s.player.emitPlayerEvent();
    await pumpEventQueue(times: 20);
    expect(s.scrobbles.nowPlaying, ['song-0']);
    expect(s.scrobbles.submissions, ['song-0']);
  });

  test('a two-second song counts once per loop', () async {
    final s = await _setup(songs: 1, repeatAll: true);
    s.player.simulatedDuration = const Duration(seconds: 2);
    for (var play = 1; play <= 2; play++) {
      for (final at in [0.4, 1.1, 1.9]) {
        await _tickAt(s.player, at);
      }
      expect(s.scrobbles.submissions, hasLength(play));
      s.player.finishCurrentTrack();
    }
  });

  group('seeks', () {
    test('back to the start: only a real second listen counts', () async {
      final s = await _setup();
      // A mobile seek settles only when the clock advances.
      s.player.simulateProgress = true;
      await _tickAt(s.player, 95);
      expect(s.scrobbles.submissions, hasLength(1));

      // Part of the song again: the same listen.
      await s.handler.seek(const Duration(seconds: 60));
      await _tickAt(s.player, 62);
      await _tickAt(s.player, 120);
      expect(s.scrobbles.submissions, hasLength(1));

      // The start again, then a jump past the threshold: not heard twice.
      await s.handler.seek(Duration.zero);
      await _tickAt(s.player, 3);
      await s.handler.seek(const Duration(seconds: 120));
      await _tickAt(s.player, 121);
      expect(s.scrobbles.submissions, hasLength(1));

      // Heard again, with the intro skipped.
      await s.handler.seek(Duration.zero);
      await _tickAt(s.player, 3);
      await s.handler.seek(const Duration(seconds: 23));
      await _tickAt(s.player, 100);
      expect(s.scrobbles.submissions, hasLength(1));
      await _tickAt(s.player, 111);
      expect(s.scrobbles.submissions, hasLength(2));
      await _tickAt(s.player, 170);
      expect(s.scrobbles.submissions, hasLength(2));

      // A jump near the end, then Previous: the skipped part is forgotten.
      await s.handler.seek(Duration.zero);
      await _tickAt(s.player, 3);
      await s.handler.seek(const Duration(seconds: 160));
      await _tickAt(s.player, 162);
      expect(s.scrobbles.submissions, hasLength(2));
      await s.handler.skipToPrevious();
      await settleQueue(s.handler);
      await _tickAt(s.player, 3);
      await _tickAt(s.player, 95);
      expect(s.scrobbles.submissions, hasLength(3));
    });

    test('a first listen keeps the position rule', () async {
      final s = await _setup();
      s.player.simulateProgress = true;
      await s.handler.seek(const Duration(seconds: 120));
      await _tickAt(s.player, 121);
      expect(s.scrobbles.submissions, hasLength(1));
    });

    test('Play after the only song ended counts again at half', () async {
      final s = await _setup(songs: 1);
      await _tickAt(s.player, 95);
      s.player.finishCurrentTrack();
      await pumpEventQueue(times: 20);
      await s.handler.play();
      s.player.state = ProcessingState.ready;
      await _tickAt(s.player, 3);
      expect(s.scrobbles.submissions, hasLength(1));
      await _tickAt(s.player, 91);
      expect(s.scrobbles.submissions, hasLength(2));
    });
  });

  test('the old position under a loading song is not its listen', () async {
    final s = await _setup();
    await _tickAt(s.player, 150);
    expect(s.scrobbles.submissions, ['song-0']);
    s.player
      ..staleSequenceSwap = true
      ..staleSwapPosition = const Duration(seconds: 150)
      ..staleSwapState = ProcessingState.ready;
    await s.handler.replaceQueue(['song-1', 'song-2'], expandMatchFlows: false);
    await settleQueue(s.handler);
    await _tickAt(s.player, 2);
    expect(s.scrobbles.nowPlaying, ['song-0', 'song-1']);
    expect(s.scrobbles.submissions, ['song-0']);
  });

  test(
    'a crossfading one-song queue on Repeat All counts every play',
    () async {
      final s = await _setup(songs: 1, repeatAll: true, crossfade: true);
      for (var play = 1; play <= 2; play++) {
        await _tickAt(_activeDeck(s), 95);
        expect(s.scrobbles.submissions, hasLength(play));
        await _crossfadeOn(s);
      }
      expect(s.scrobbles.nowPlaying, hasLength(3));
      expect(s.scrobbles.submissionSessions.toSet(), hasLength(2));
    },
  );

  test('a loop that reaches half while fading into itself counts', () async {
    final s = await _setup(songs: 1, repeatAll: true, crossfade: true);
    final outgoing = _activeDeck(s);
    final incoming = s.handler.debugInactiveDeck! as ControllableAudioPlayer;
    for (final deck in [outgoing, incoming]) {
      deck.simulatedDuration = const Duration(seconds: 12);
    }
    incoming.simulateProgress = true;
    await _tickAt(outgoing, 5.5);
    s.handler.debugCheckCrossfadeTrigger(outgoing.position);
    await _tickAt(outgoing, 7);
    expect(fade(s.handler)['active'], isTrue);
    expect(s.scrobbles.submissions, ['song-0']);
  });

  group('restart', () {
    for (final songs in [3, 80]) {
      test('restored twice past half is one listen ($songs songs)', () async {
        final start = songs ~/ 2;
        final first = await _setup(songs: songs, startIndex: start);
        addTearDown(first.database.close);
        await _tickAt(first.player, 100);
        expect(first.scrobbles.submissions, ['song-$start']);
        await _saveAndClose(first);

        for (final position in [130, 160]) {
          final s = await _setup(songs: songs, shared: first.database);
          expect(s.handler.snapshot.currentSongId, 'song-$start');
          await s.handler.play();
          await settleQueue(s.handler);
          expect(s.player.position.inSeconds, greaterThanOrEqualTo(100));
          s.player.emitPlayerEvent();
          await _tickAt(s.player, position);
          expect(s.scrobbles.nowPlaying, isNotEmpty);
          expect(s.scrobbles.submissions, isEmpty);
          if (position == 160) {
            // The next song, and this one from its start, are new listens.
            s.player.finishCurrentTrack();
            await _tickAt(s.player, 95);
            expect(s.scrobbles.submissions, ['song-${start + 1}']);
            await s.handler.skipToPrevious();
            await settleQueue(s.handler);
          }
          await _saveAndClose(s);
        }
      });
    }

    for (final songs in [1, 2]) {
      test('later plays through long fades count ($songs songs)', () async {
        final first = await _setup(songs: songs);
        addTearDown(first.database.close);
        await _tickAt(first.player, 100);
        await _saveAndClose(first);
        final s = await _setup(
          songs: songs,
          repeatAll: true,
          crossfade: true,
          shared: first.database,
        );
        await s.handler.setRepeatMode(AudioServiceRepeatMode.all);
        await s.handler.play();
        await settleQueue(s.handler);
        final expected = <String>[];
        for (var play = 0; play < 4; play++) {
          await _tickAt(_activeDeck(s), 120);
          if (play > 0) expected.add('song-${play % songs}');
          expect(s.scrobbles.submissions, expected);
          await _crossfadeOn(s);
        }
      });
    }

    test('a submission saves the position, for a kill right after', () async {
      final s = await _setup();
      await _tickAt(s.player, 95);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final saved = (await s.database.playQueueDao.getQueueState())!;
      expect(saved.positionMs, 95000);
    });

    test('a restored song before half is still submitted', () async {
      final first = await _setup();
      addTearDown(first.database.close);
      await _tickAt(first.player, 60);
      await _saveAndClose(first);
      final s = await _setup(shared: first.database);
      await s.handler.play();
      await settleQueue(s.handler);
      await _tickAt(s.player, 95);
      expect(s.scrobbles.submissions, ['song-0']);
    });

    test('a restored song played from its start is a new listen', () async {
      final first = await _setup();
      addTearDown(first.database.close);
      await _tickAt(first.player, 150);
      await _saveAndClose(first);
      final s = await _setup(shared: first.database);
      s.player.simulateProgress = true;
      await s.handler.seek(Duration.zero);
      await s.handler.play();
      await settleQueue(s.handler);
      await _tickAt(s.player, 3);
      await _tickAt(s.player, 95);
      expect(s.scrobbles.submissions, ['song-0']);
    });
  });
}
