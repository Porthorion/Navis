// #1770: Android answers a seek only once the song is ready, so a skip to a song
// that cannot be loaded waited out its whole limit and held every later command.
// Real handler and just_audio on a fake platform that acts like AudioPlayer.java.
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_service_platform_interface/audio_service_platform_interface.dart'
    show AudioServicePlatform;
import 'package:audio_service_platform_interface/no_op_audio_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as p;
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/data/playback_transport_trace.dart';

import '../../../third_party/failed_load_then_clear_test.dart'
    show FailingPlatform, FailingPlayer;
import 'navis_audio_handler_navigation_harness.dart';

const cold = 'ext-deezer-song-1';
const cold2 = 'ext-deezer-song-2';
const cold3 = 'ext-deezer-song-3';
const server = 'srv-1';
const remoteLoad = Duration(seconds: 4);

class _Native extends FailingPlatform {
  /// Remote songs cannot be loaded; false once the server is back.
  bool dead = true;
  bool online = true;

  /// A local file that cannot be opened.
  String? deadFile;

  /// The failure is reported before the seek has even returned its future.
  bool failAtOnce = false;

  /// The song being left fails just as the seek is sent.
  bool oldSongFails = false;
  bool advancesOnAppend = false;
  Completer<void>? insertGate;

  /// Holds the handler's network check.
  Completer<void>? netGate;
  int netChecks = 0;
  Duration? loadedAt;

  /// Holds the load of a dead song.
  Completer<void>? loadGate;
  int deadLoads = 0;
  int loads = 0;
  int seeks = 0;

  bool isDead(String uri) =>
      deadFile != null && uri.endsWith(deadFile!) ||
      dead && !uri.startsWith('file:') && !uri.contains('.mp3');

  @override
  Future<p.AudioPlayerPlatform> init(p.InitRequest request) async {
    final player = _Player(request.id, this);
    players.add(player);
    return player;
  }
}

/// AudioPlayer.java: seek() keeps one result, answered by READY or by the next
/// seek (abortSeek); a seek while idle or loading is answered at once and does
/// nothing; sendError() and dispose() leave the result alone.
class _Player extends FailingPlayer {
  _Player(super.id, _Native super.owner);
  _Native get native => owner as _Native;
  int at = 0;
  p.ProcessingStateMessage state = p.ProcessingStateMessage.idle;
  Completer<p.SeekResponse>? pending;

  /// This deck answers no seek.
  bool hangs = false;

  @override
  void emit(p.ProcessingStateMessage s, {int? index, int? error}) {
    state = s;
    super.emit(s, index: index, error: error);
  }

  void answer() {
    if (pending case final c? when !c.isCompleted) c.complete(p.SeekResponse());
    pending = null;
  }

  /// onPlayerError -> sendError(2002).
  void fail({int? index}) =>
      emit(p.ProcessingStateMessage.idle, index: index ?? at, error: 2002);

  @override
  Future<p.ConcatenatingInsertAllResponse> concatenatingInsertAll(
    p.ConcatenatingInsertAllRequest r,
  ) async {
    await native.insertGate?.future;
    final x = await super.concatenatingInsertAll(r);
    if (r.index <= at) at += r.children.length;
    if (native.advancesOnAppend &&
        state == p.ProcessingStateMessage.completed &&
        at + 1 < songs.length) {
      // AudioPlayer.onTimelineChanged: seekToNextMediaItem.
      at++;
      emit(
        native.isDead(songs[at])
            ? p.ProcessingStateMessage.buffering
            : p.ProcessingStateMessage.ready,
        index: at,
      );
      return x;
    }
    emit(state, index: at);
    return x;
  }

  @override
  Future<p.ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
    p.ConcatenatingRemoveRangeRequest r,
  ) async {
    final x = await super.concatenatingRemoveRange(r);
    if (r.startIndex < at) {
      at -= (r.endIndex < at ? r.endIndex : at) - r.startIndex;
      // Reported while a seek waits: elsewhere the tests' hand-made end of
      // queue (position 0) would be taken for a stream that broke off.
      if (pending != null) emit(state, index: at);
    }
    return x;
  }

  @override
  Future<p.LoadResponse> load(p.LoadRequest r) async {
    native.loads++;
    native.loadedAt = r.initialPosition;
    at = r.initialIndex ?? 0;
    final next = (r.audioSourceMessage as p.ConcatenatingAudioSourceMessage)
        .children
        .elementAtOrNull(at);
    if (next is p.UriAudioSourceMessage && native.isDead(next.uri)) {
      native.deadLoads++;
      emit(p.ProcessingStateMessage.loading, index: at);
      await native.loadGate?.future;
      await Future<void>.delayed(const Duration(milliseconds: 100));
      fail();
      throw PlatformException(code: '2002', message: 'x');
    }
    return super.load(r);
  }

  @override
  Future<p.SeekResponse> seek(p.SeekRequest r) {
    native.seeks++;
    if (hangs) return (pending = Completer<p.SeekResponse>()).future;
    if (native.oldSongFails) {
      native.oldSongFails = false;
      fail();
      // The report is handled before the reply to the seek arrives.
      return Future.delayed(
        const Duration(milliseconds: 50),
        p.SeekResponse.new,
      );
    }
    if (state == p.ProcessingStateMessage.idle ||
        state == p.ProcessingStateMessage.loading) {
      return Future.value(p.SeekResponse());
    }
    answer();
    at = r.index ?? at;
    if (at < songs.length && native.isDead(songs[at])) {
      emit(p.ProcessingStateMessage.buffering, index: at);
      final result = (pending = Completer<p.SeekResponse>()).future;
      if (native.failAtOnce) fail();
      return result;
    }
    emit(p.ProcessingStateMessage.ready, index: at);
    return Future.value(p.SeekResponse());
  }
}

List<String> listed(NavisPlayer player) => [
  for (final source in player.sequence)
    // A cached stream is no UriAudioSource, but has the address too.
    if ((source as dynamic).uri as Uri case final uri)
      uri.queryParameters['id'] ?? uri.pathSegments.last.replaceAll('.mp3', ''),
];

/// What the player holds is what the queue shows, past the rows left out of
/// it at the start.
void inStep(NavisAudioHandler h, {bool paged = false}) {
  final rows = h.snapshot.queueSongIds.skip(h.debugDeferredHeadLength);
  final held = listed(h.debugActivePlayer);
  expect(
    held,
    paged ? rows.take(held.length) : rows,
    reason: 'player list = queue rows',
  );
  expect(held.isEmpty, rows.isEmpty, reason: 'player holds the queue');
}

AudioSource song(int id) =>
    AudioSource.uri(Uri.parse('https://example.com/$id'));

NavisPlayer deck() => LocalNavisPlayer(activateAudioSession: (_) async => true);

typedef _Stuck = ({
  NavisAudioHandler h,
  _Native native,
  PlaybackTransportTrace trace,
  List<PlaybackLoadFailure> messages,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => AudioServicePlatform.instance = NoOpAudioService());

  Future<_Stuck> playing({
    List<String> queue = const ['song-0', 'song-1', cold, 'song-2', 'song-3'],
    int start = 1,
    bool dead = true,
    bool crossfade = false,
    int page = 500,
  }) async {
    final original = p.JustAudioPlatform.instance;
    final native = _Native()..dead = dead;
    p.JustAudioPlatform.instance = native;
    addTearDown(() => p.JustAudioPlatform.instance = original);
    final dir = await Directory.systemTemp.createTemp('navis-stuck-');
    final trace = PlaybackTransportTrace(enabled: true);
    final (h, _, db) = await createHandler(
      dir,
      6,
      crossfade: crossfade,
      desktopRuntimeOverride: false,
      transportTrace: trace,
      // The test binding answers 400, a server error; here the connection
      // dropped.
      lockCacheFailureCooldown: Duration.zero,
      reconcileNetwork: () async {
        native.netChecks++;
        await native.netGate?.future;
        return (connected: native.online, serverReachable: native.online);
      },
      queueWindow: NavisQueueWindow(page: page),
      seed: (db) => db.libraryDao.upsertSongs([
        for (final id in const [cold, cold2, cold3])
          SongsTableCompanion.insert(
            id: id,
            title: id,
            isExternal: const Value(true),
          ),
        // A server song with no file: it gets the short seek limit.
        SongsTableCompanion.insert(id: server, title: server),
      ]),
      readApiClient: () => SubsonicApiClient(
        idKey: '',
        baseUrl: 'https://example.com',
        authConfig: const SubsonicAuthConfig(
          username: 'a',
          password: 'b',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
      ),
      timeouts: const NavisPlaybackTimeouts(
        remoteLoad: remoteLoad,
        remoteStall: Duration(milliseconds: 700),
        userSelectionStall: Duration(milliseconds: 800),
      ),
      deckFactory: deck,
      crossfadeDeckFactory: deck,
    );
    final messages = <PlaybackLoadFailure>[];
    final failures = h.loadFailureStream.listen(messages.add);
    addTearDown(() async {
      native.dead = false;
      for (final player in native.players) {
        (player as _Player).answer();
      }
      await failures.cancel();
      await h.disposeHandler();
      await db.close();
      await dir.delete(recursive: true);
    });
    await h.replaceQueue(queue, startIndex: start, expandMatchFlows: false);
    await until(
      () =>
          !h.snapshot.isLoading &&
          h.debugActivePlayer.sequence.length == queue.length &&
          h.snapshot.playing,
      reason: 'queue plays',
    );
    return (h: h, native: native, trace: trace, messages: messages);
  }

  Future<void> seekInFlight(_Native native) => until(
    () => native.players.any((x) => (x as _Player).pending != null),
    reason: 'the seek to the dead song is in flight',
  );

  Future<_Stuck> stuck({
    List<String> queue = const ['song-0', 'song-1', cold, 'song-2', 'song-3'],
    bool crossfade = false,
  }) async {
    final s = await playing(queue: queue, crossfade: crossfade);
    unawaited(s.h.skipToNext());
    await seekInFlight(s.native);
    return s;
  }

  _Player deckOf(_Native n) =>
      n.players.cast<_Player>().firstWhere((x) => x.pending != null);

  /// The deck that holds the queue now.
  _Player live(_Native n) =>
      n.players.cast<_Player>().lastWhere((x) => x.songs.isNotEmpty);

  void endQueue(_Native n, int lastIndex) =>
      live(n).emit(p.ProcessingStateMessage.completed, index: lastIndex);

  Future<void> pass([int ms = 100]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  /// Milliseconds until [id] is loaded and ready.
  Future<int> landed(NavisAudioHandler h, String id) async {
    final w = Stopwatch()..start();
    while (w.elapsed < remoteLoad + const Duration(seconds: 2) &&
        (h.snapshot.isLoading ||
            h.mediaItem.value?.id != id ||
            h.debugActivePlayer.processingState != ProcessingState.ready)) {
      await pass(10);
    }
    expect(h.mediaItem.value?.id, id);
    expect(h.debugActivePlayer.processingState, ProcessingState.ready);
    return w.elapsedMilliseconds;
  }

  Future<int> loadingEnded(NavisAudioHandler h) async {
    final w = Stopwatch()..start();
    while (h.snapshot.isLoading && w.elapsed < remoteLoad ~/ 2) {
      await pass(10);
    }
    return w.elapsedMilliseconds;
  }

  List<Object?> decisions(PlaybackTransportTrace trace) => [
    for (final e in trace.entries)
      if (e['kind'] == 'recovery') e['decision'],
  ];

  final commands = <String, (Future<void> Function(NavisAudioHandler), String)>{
    'tap': (
      (h) => h.replaceQueue(['song-4', 'song-5'], expandMatchFlows: false),
      'song-4',
    ),
    'next': ((h) => h.skipToNext(), 'song-2'),
    'previous': ((h) => h.skipToPrevious(), 'song-1'),
    'row': ((h) => h.skipToQueueItem(4), 'song-3'),
  };

  group('a song that fails', () {
    test('ends the navigation and goes on to the next', () async {
      final (:h, :native, trace: _, messages: _) = await stuck();
      deckOf(native).fail();
      expect(await loadingEnded(h), lessThan(1500));
      // The player's one retry of the dead song fails too: on to the next.
      expect(await landed(h, 'song-2'), lessThan(3000));
      expect(native.deadLoads, 1);
    });

    for (final MapEntry(:key, value: (run, target)) in commands.entries) {
      test('then $key takes over', () async {
        final (:h, :native, trace: _, messages: _) = await stuck();
        deckOf(native).fail();
        unawaited(run(h));
        expect(await landed(h, target), lessThan(1500));
      });
      test('$key takes over while it still buffers', () async {
        final (:h, native: _, trace: _, messages: _) = await stuck();
        unawaited(run(h));
        expect(await landed(h, target), lessThan(1500));
      });
    }

    test('tap then Pause ends paused on the tapped song', () async {
      final (:h, :native, trace: _, messages: _) = await stuck();
      deckOf(native).fail();
      unawaited(commands['tap']!.$1(h));
      await pass();
      await h.pause();
      expect(await landed(h, 'song-4'), lessThan(1500));
      expect(h.snapshot.playing, isFalse);
    });

    test('plays when the server is back and it is tapped again', () async {
      final (:h, :native, trace: _, messages: _) = await stuck();
      deckOf(native).fail();
      await pass();
      native.dead = false;
      unawaited(h.skipToQueueItem(2));
      expect(await landed(h, cold), lessThan(1500));
    });

    test('offline then online plays the song asked for', () async {
      final (:h, :native, trace: _, messages: _) = await stuck();
      native.online = false;
      deckOf(native).fail();
      await pass(500);
      expect(h.mediaItem.value?.id, cold);
      native
        ..online = true
        ..dead = false;
      // The 3 s network retry.
      expect(await landed(h, cold), lessThan(3500));
    });

    test('offline, Next still moves on', () async {
      final (:h, :native, trace: _, messages: _) = await stuck();
      native.online = false;
      deckOf(native).fail();
      await pass(500);
      // The player is idle and its last event carries the old failure.
      unawaited(h.skipToNext());
      expect(await landed(h, 'song-2'), lessThan(1500));
    });

    test('with Pause pressed during the load stays paused', () async {
      final (:h, :native, trace: _, messages: _) = await stuck();
      await h.pause();
      deckOf(native).fail();
      expect(await loadingEnded(h), lessThan(1500));
      await pass(500);
      expect(h.snapshot.playing, isFalse);
    });

    test('reported before the seek returns ends the wait too', () async {
      final s = await playing();
      s.native.failAtOnce = true;
      unawaited(s.h.skipToNext());
      expect(await landed(s.h, 'song-2'), lessThan(1500));
      expect(s.native.deadLoads, 1);
    });

    test('Pause then Play after the failure is not stuck', () async {
      final (:h, :native, trace: _, messages: _) = await stuck();
      deckOf(native).fail();
      await h.pause();
      unawaited(h.play());
      expect(await landed(h, 'song-2'), lessThan(3000));
      expect(h.snapshot.playing, isTrue);
    });

    test('Pause then Play while buffering, then it fails', () async {
      final (:h, :native, trace: _, messages: _) = await stuck();
      await h.pause();
      unawaited(h.play());
      await pass();
      deckOf(native).fail();
      expect(await landed(h, 'song-2'), lessThan(3000));
      expect(h.snapshot.playing, isTrue);
    });

    test('a local file shows the failure message at once', () async {
      final s = await playing(queue: ['song-0', 'song-1', 'song-2']);
      s.native.deadFile = '/song-2.mp3';
      unawaited(s.h.skipToNext());
      await seekInFlight(s.native);
      deckOf(s.native).fail();
      expect(await loadingEnded(s.h), lessThan(1500));
      await pass();
      expect(s.messages.map((m) => m.songId), ['song-2']);
    });
  });

  group('an abandoned seek', () {
    test('answered or failed late changes nothing', () async {
      for (final lateError in [false, true]) {
        final (:h, :native, :trace, messages: _) = await stuck();
        final abandoned = deckOf(native).pending!;
        deckOf(native).pending = null;
        unawaited(commands['tap']!.$1(h));
        await landed(h, 'song-4');
        final before = '${decisions(trace)} ${native.loads} ${native.seeks}';
        lateError
            ? abandoned.completeError(PlatformException(code: '2002'))
            : abandoned.complete(p.SeekResponse());
        await pass(500);
        expect('${decisions(trace)} ${native.loads} ${native.seeks}', before);
        expect(h.mediaItem.value?.id, 'song-4');
        expect(h.snapshot.playing, isTrue);
      }
    });

    test('failing just after a newer command counts for nothing', () async {
      final s = await stuck();
      unawaited(s.h.skipToNext());
      await pass();
      deckOf(s.native).fail();
      await landed(s.h, 'song-2');
      await pass(500);
      expect(decisions(s.trace), isEmpty);
      expect(s.native.deadLoads, 0);
      expect(s.messages, isEmpty);
    });

    test('getting ready just after a newer command changes nothing', () async {
      final s = await stuck();
      unawaited(s.h.skipToNext());
      await pass();
      deckOf(s.native)
        ..emit(p.ProcessingStateMessage.ready, index: 2)
        ..answer();
      await landed(s.h, 'song-2');
      await pass(500);
      expect(s.h.mediaItem.value?.id, 'song-2');
      expect(decisions(s.trace), isEmpty);
    });

    test('after a failure, a gapless advance is still reported', () async {
      final (:h, :native, trace: _, messages: _) = await stuck();
      native.dead = false;
      deckOf(native).fail();
      // The one retry reloads and plays: nothing answers the old seek.
      await landed(h, cold);
      final seen = <PositionDiscontinuityReason>[];
      final sub = h.debugActivePlayer.positionDiscontinuityStream.listen(
        (d) => seen.add(d.reason),
      );
      addTearDown(sub.cancel);
      live(native).emit(p.ProcessingStateMessage.ready, index: 3);
      await pass();
      expect(seen, contains(PositionDiscontinuityReason.autoAdvance));
    });

    test('answered by the next seek is not taken for an advance', () async {
      final (:h, native: _, trace: _, messages: _) = await stuck();
      final seen = <PositionDiscontinuityReason>[];
      final sub = h.debugActivePlayer.positionDiscontinuityStream.listen(
        (d) => seen.add(d.reason),
      );
      addTearDown(sub.cancel);
      unawaited(h.skipToNext());
      await landed(h, 'song-2');
      expect(seen, isNot(contains(PositionDiscontinuityReason.autoAdvance)));
    });

    test('the old song failing does not count against the new one', () async {
      final s = await playing(queue: ['song-0', 'song-1', 'song-2']);
      s.native.oldSongFails = true;
      unawaited(s.h.skipToNext());
      expect(await landed(s.h, 'song-2'), lessThan(1500));
      await pass(500);
      expect(s.h.mediaItem.value?.id, 'song-2');
      expect(decisions(s.trace), isEmpty);
    });
  });

  group('during the wait', () {
    Future<void> nothingMore(_Stuck s) async {
      final before = '${decisions(s.trace)} ${s.native.deadLoads}';
      await pass(600);
      expect('${decisions(s.trace)} ${s.native.deadLoads}', before);
      expect(s.h.snapshot.isLoading, isFalse);
    }

    test('Stop ends it', () async {
      final s = await stuck();
      await s.h.stop().timeout(const Duration(milliseconds: 1500));
      await nothingMore(s);
      expect(s.h.snapshot.playing, isFalse);
      unawaited(s.h.skipToQueueItem(3));
      expect(await landed(s.h, 'song-2'), lessThan(1500));
    });

    test('Clear ends it', () async {
      final s = await stuck();
      await s.h.clearQueue().timeout(const Duration(milliseconds: 1500));
      await nothingMore(s);
      expect(s.h.queue.value, isEmpty);
    });

    test('a radio station starts', () async {
      final s = await stuck();
      unawaited(
        s.h.playRadioStream(
          stationId: 'radio',
          stationName: 'Station',
          streamUrl: 'https://radio.example/live.mp3',
        ),
      );
      await until(
        () =>
            s.h.mediaItem.value?.title == 'Station' &&
            s.h.debugActivePlayer.processingState == ProcessingState.ready &&
            !s.h.snapshot.isLoading,
        cap: const Duration(milliseconds: 1500),
        reason: 'the station plays',
      );
      await nothingMore(s);
    });

    test('with cross-fade on, the next pick takes over', () async {
      final s = await stuck(crossfade: true);
      unawaited(s.h.skipToNext());
      expect(await landed(s.h, 'song-2'), lessThan(1500));
      expect(s.h.snapshot.playing, isTrue);
    });

    test('with cross-fade on, the failure goes on to the next', () async {
      final s = await stuck(crossfade: true);
      deckOf(s.native).fail();
      expect(await landed(s.h, 'song-2'), lessThan(3000));
    });
  });

  group('nothing to go on to', () {
    Future<void> settled(_Stuck s) async {
      await until(() => !s.h.snapshot.isLoading, reason: 'loading ends');
      await pass(1000);
      final before = (s.native.loads, s.native.seeks);
      await pass(1000);
      expect(
        (s.native.loads, s.native.seeks),
        before,
        reason: 'no endless run',
      );
      expect(s.h.snapshot.isLoading, isFalse);
    }

    test('the last song fails', () async {
      final s = await stuck(queue: ['song-0', 'song-1', cold]);
      deckOf(s.native).fail();
      await settled(s);
      expect(s.h.snapshot.playing, isFalse);
      expect(s.native.deadLoads, 1);
    });

    for (final mode in [
      AudioServiceRepeatMode.one,
      AudioServiceRepeatMode.all,
    ]) {
      test('the last song fails with repeat ${mode.name}', () async {
        final s = await playing(queue: ['song-0', 'song-1', cold]);
        await s.h.setRepeatMode(mode);
        unawaited(s.h.skipToNext());
        await seekInFlight(s.native);
        deckOf(s.native).fail();
        expect(await loadingEnded(s.h), lessThan(1500));
        await settled(s);
        expect(s.native.deadLoads, 1);
        expect(s.h.playbackState.value.repeatMode, mode);
      });
    }

    test('a later failure, after the skip landed, ends quietly', () async {
      final s = await stuck(queue: ['song-0', 'song-1', cold, 'song-2', cold2]);
      deckOf(s.native).fail();
      await landed(s.h, 'song-2');
      // The player goes on by itself, into another dead song.
      final player = live(s.native);
      player.emit(p.ProcessingStateMessage.buffering, index: 4);
      await pass();
      player.fail(index: 4);
      await settled(s);
      expect(s.h.mediaItem.value?.id, cold2);
      expect(s.messages, isEmpty);
    });

    test('every following song fails: it ends stopped', () async {
      final s = await stuck(queue: ['song-0', 'song-1', cold, cold2, cold3]);
      deckOf(s.native).fail();
      await settled(s);
      expect(s.h.snapshot.playing, isFalse);
      // At most the reach and the one retry of each dead song.
      expect(s.native.deadLoads, lessThanOrEqualTo(6));
    });

    test('Play on an ended queue of one dead song', () async {
      final s = await playing(queue: [cold], start: 0, dead: false);
      endQueue(s.native, 0);
      await pass();
      s.native.dead = true;
      Object? thrown;
      final play = s.h.play().catchError((Object e) => thrown = e);
      await seekInFlight(s.native);
      deckOf(s.native).fail();
      await play.timeout(const Duration(milliseconds: 1500));
      await settled(s);
      expect(thrown, isNull);
      expect(
        decisions(s.trace).where((d) => d == 'recoverRemoteSong'),
        hasLength(1),
      );
    });
  });

  group('a song added to an ended queue', () {
    Future<_Stuck> ended({bool dead = true}) async {
      final s = await playing(queue: ['song-0', 'song-1'], dead: dead);
      endQueue(s.native, 1);
      await pass(50);
      addTearDown(() => inStep(s.h));
      return s;
    }

    Future<void> add(NavisAudioHandler h, String id) =>
        h.addToQueue([id], expandMatchFlows: false);

    for (final fails in [true, false]) {
      test('that ${fails ? 'fails' : 'buffers'} gives way to a tap', () async {
        final s = await ended();
        unawaited(add(s.h, cold));
        await seekInFlight(s.native);
        if (fails) deckOf(s.native).fail();
        unawaited(commands['tap']!.$1(s.h));
        expect(await landed(s.h, 'song-4'), lessThan(1500));
      });
    }

    test('starts, with shuffle and repeat kept', () async {
      final s = await ended();
      await s.h.setShuffleMode(AudioServiceShuffleMode.all);
      await s.h.setRepeatMode(AudioServiceRepeatMode.one);
      // Shuffling an ended queue may move it on: end it on its last row again.
      await pass(200);
      endQueue(s.native, 1);
      await pass(50);
      await add(s.h, 'song-2').timeout(const Duration(seconds: 1));
      await landed(s.h, 'song-2');
      expect(s.h.snapshot.playing, isTrue);
      expect(s.h.playbackState.value.shuffleMode, AudioServiceShuffleMode.all);
      expect(s.h.playbackState.value.repeatMode, AudioServiceRepeatMode.one);
    });

    test('stays paused when Pause is pressed while it loads', () async {
      final s = await ended();
      unawaited(add(s.h, cold));
      await seekInFlight(s.native);
      await s.h.pause();
      deckOf(s.native).fail();
      expect(await loadingEnded(s.h), lessThan(1500));
      await pass(1500);
      expect(s.h.snapshot.playing, isFalse);
    });

    /// Runs [command] while the insert is still on its way to the player.
    Future<_Stuck> duringInsert(
      Future<void> Function(NavisAudioHandler h) command, {
      bool next = false,
    }) async {
      final s = await ended();
      final gate = s.native.insertGate = Completer<void>();
      final added = next ? s.h.playNext(['song-2']) : add(s.h, 'song-2');
      await pass();
      unawaited(command(s.h));
      await pass();
      gate.complete();
      await added.timeout(const Duration(seconds: 1));
      return s;
    }

    test('does not replace a queue row tapped during the insert', () async {
      final s = await duringInsert((h) => h.skipToQueueItem(0));
      await landed(s.h, 'song-0');
      await pass(500);
      expect(s.h.mediaItem.value?.id, 'song-0');
    });

    test('is where a Next made during the insert goes', () async {
      final s = await duringInsert((h) => h.skipToNext());
      await landed(s.h, 'song-2');
    });

    test('is not started after a Pause during the insert', () async {
      final s = await duringInsert((h) => h.pause());
      await pass(500);
      expect(s.h.snapshot.playing, isFalse);
      expect(s.h.mediaItem.value?.id, 'song-1');
    });

    test('by Play next does not replace a row tapped during it', () async {
      final s = await duringInsert((h) => h.skipToQueueItem(0), next: true);
      await landed(s.h, 'song-0');
      await pass(500);
      expect(s.h.mediaItem.value?.id, 'song-0');
    });

    test('by Play next starts', () async {
      final s = await ended();
      await s.h.playNext(['song-2']).timeout(const Duration(seconds: 1));
      await landed(s.h, 'song-2');
      expect(s.h.snapshot.playing, isTrue);
    });
  });

  void failPending(_Native n) {
    for (final x in n.players.cast<_Player>()) {
      if (x.pending != null) x.fail();
    }
  }

  /// A failed skip ends with another song playing, or shown stopped.
  Future<void> movedOn(_Stuck s, String id) async {
    await until(
      () =>
          !s.h.snapshot.isLoading &&
          s.h.mediaItem.value?.id == id &&
          s.h.debugActivePlayer.processingState == ProcessingState.ready,
      reason: 'goes on to $id',
    );
    expect(s.h.snapshot.playing, isTrue);
  }

  group('a failure while another recovery or a seek is busy', () {
    const queue = [cold, cold2, 'song-2', 'song-3'];

    /// [queue] playing its first song, the second one dead.
    Future<_Stuck> recovering({required bool stall}) async {
      final s = await playing(queue: queue, start: 0, dead: false);
      await pass(200);
      s.native.netGate = Completer<void>();
      if (stall) {
        live(s.native).emit(p.ProcessingStateMessage.buffering, index: 0);
      } else {
        s.native.dead = true;
        live(s.native).fail(index: 0);
      }
      await until(
        () => decisions(s.trace).contains('recoverRemoteSong'),
        reason: 'recovery runs',
      );
      s.native.dead = true;
      return s;
    }

    Future<void> release(_Stuck s) async {
      s.native.netGate!.complete();
      s.native.netGate = null;
    }

    for (final stall in [false, true]) {
      test('a skip that fails while a ${stall ? 'stalled' : 'failed'} song '
          'is looked at goes on', () async {
        final s = await recovering(stall: stall);
        unawaited(s.h.skipToNext());
        await pass(400);
        failPending(s.native);
        await pass(400);
        await release(s);
        await movedOn(s, 'song-2');
      });
    }

    test('two skips that fail meanwhile go on from the second', () async {
      final s = await playing(
        queue: ['song-0', 'song-1', cold, cold2, 'song-3'],
      );
      s.native.netGate = Completer<void>();
      unawaited(s.h.skipToNext());
      await seekInFlight(s.native);
      deckOf(s.native).fail();
      await pass(300);
      unawaited(s.h.skipToNext());
      await pass(300);
      failPending(s.native);
      await pass(500);
      await release(s);
      await movedOn(s, 'song-3');
    });

    test('offline meanwhile, it waits without spinning', () async {
      final s = await recovering(stall: false);
      unawaited(s.h.skipToNext());
      await pass(400);
      failPending(s.native);
      await pass(400);
      s.native.online = false;
      await release(s);
      await pass(500);
      final checks = s.native.netChecks;
      await pass(1500);
      expect(s.native.netChecks - checks, lessThanOrEqualTo(2));
      expect(s.h.mediaItem.value?.id, cold2);
    });

    for (final MapEntry(:key, value: command)
        in <String, Future<void> Function(NavisAudioHandler)>{
          'Pause': (h) => h.pause(),
          'Clear': (h) => h.clearQueue(),
        }.entries) {
      test('$key drops the held failure', () async {
        final s = await recovering(stall: false);
        unawaited(s.h.skipToNext());
        await pass(400);
        failPending(s.native);
        await pass(400);
        await command(s.h);
        final before = s.native.loads;
        await release(s);
        await pass(1500);
        expect(s.h.snapshot.playing, isFalse);
        expect(s.native.loads, before);
      });
    }

    for (final scrubs in [1, 2]) {
      test('$scrubs seek(s) during the wait, then the song fails', () async {
        final s = await stuck();
        for (var i = 1; i <= scrubs; i++) {
          unawaited(
            s.h.seek(Duration(seconds: 30 * i)).catchError((Object _) {}),
          );
          await pass(200);
        }
        failPending(s.native);
        await movedOn(s, 'song-2');
        await pass(1500);
        expect(s.h.mediaItem.value?.id, 'song-2');
      });
    }
  });

  test('a second seek keeps a failure the first one held back', () async {
    final s = await playing(queue: [cold, 'song-2'], start: 0, dead: false);
    await pass(200);
    void seek(int seconds) => unawaited(
      s.h.seek(Duration(seconds: seconds)).catchError((Object _) {}),
    );
    // Past what is downloaded: the seek waits.
    seek(30);
    await pass(300);
    s.native.dead = true;
    live(s.native).fail(index: 0);
    await pass(200);
    seek(60);
    await movedOn(s, 'song-2');
  });

  test(
    'a failure reported again during its retry gets no second one',
    () async {
      final s = await playing(queue: ['song-0', cold], dead: false);
      s.native.dead = true;
      final gate = s.native.loadGate = Completer<void>();
      live(s.native).fail(index: 1);
      await until(() => s.native.deadLoads == 1, reason: 'the retry loads');
      // Reported again, under another code: the same report is not repeated.
      live(s.native).emit(p.ProcessingStateMessage.ready, index: 1);
      live(s.native).emit(p.ProcessingStateMessage.idle, index: 1, error: 2001);
      await pass(200);
      s.native.loadGate = null;
      gate.complete();
      await pass(2000);
      expect(
        decisions(s.trace).where((d) => d == 'recoverRemoteSong'),
        hasLength(1),
      );
      expect(s.h.snapshot.playing, isFalse);
    },
  );

  test(
    'a newer pick does not wait for the old one to move the player',
    () async {
      final s = await playing();
      live(s.native).hangs = true;
      unawaited(s.h.skipToNext());
      await seekInFlight(s.native);
      live(s.native).hangs = false;
      unawaited(s.h.skipToQueueItem(4));
      expect(await landed(s.h, 'song-3'), lessThan(900));
    },
  );

  test('a seek on a failed song during its check keeps the target', () async {
    final s = await playing(queue: [cold, 'song-2'], start: 0, dead: false);
    await pass(200);
    s.native
      ..netGate = Completer<void>()
      ..dead = true;
    live(s.native).fail(index: 0);
    await until(
      () => decisions(s.trace).contains('recoverRemoteSong'),
      reason: 'recovery runs',
    );
    unawaited(s.h.seek(const Duration(seconds: 90)));
    await pass(200);
    s.native.dead = false;
    s.native.netGate!.complete();
    await until(
      () => s.native.loadedAt == const Duration(seconds: 90),
      reason: 'reloads at the target',
    );
  });

  test('a local file failing during another recovery stays stopped', () async {
    final s = await playing(
      queue: [cold, 'song-1', 'song-2'],
      start: 0,
      dead: false,
    );
    await pass(200);
    s.native.netGate = Completer<void>();
    live(s.native).emit(p.ProcessingStateMessage.buffering, index: 0);
    await until(
      () => decisions(s.trace).contains('recoverRemoteSong'),
      reason: 'recovery runs',
    );
    s.native.deadFile = '/song-1.mp3';
    unawaited(s.h.skipToNext());
    await seekInFlight(s.native);
    deckOf(s.native).fail();
    await pass(400);
    s.native.netGate!.complete();
    await pass(1000);
    expect(s.h.snapshot.playing, isFalse);
  });

  /// A seek whose native answer is still out when the song fails.
  Future<_Stuck> failedUnderSeek(String first, {String? gone}) async {
    final s = await playing(queue: [first, 'song-2'], start: 0, dead: false);
    await pass(200);
    final deck = live(s.native)..hangs = true;
    unawaited(
      s.h.seek(const Duration(milliseconds: 1)).catchError((Object _) {}),
    );
    await seekInFlight(s.native);
    deck.hangs = false;
    s.native.deadFile = gone;
    deck.fail(index: 0);
    await pass(300);
    // The seek goes on and reloads the song.
    deck.answer();
    await pass(8000);
    return s;
  }

  int seekRequests(_Stuck s) =>
      s.trace.entries.where((e) => e['kind'] == 'seekRequest').length;

  test('a seek that brings the failed song back is not made twice', () async {
    final s = await failedUnderSeek(server);
    expect(seekRequests(s), 1);
  });

  test('a file that fails under a seek is not sought again', () async {
    final s = await failedUnderSeek('song-0', gone: '/song-0.mp3');
    expect(seekRequests(s), 1);
  });

  group('a local file that fails', () {
    Future<void> stopped(_Stuck s) async {
      await pass(800);
      expect(s.h.snapshot.isLoading, isFalse);
      expect(s.h.snapshot.playing, isFalse);
    }

    Future<_Stuck> failedSkip() async {
      final s = await playing(dead: false);
      s.native.deadFile = '/song-3.mp3';
      unawaited(s.h.skipToQueueItem(4));
      await seekInFlight(s.native);
      deckOf(s.native).fail();
      await stopped(s);
      return s;
    }

    test('on a skip is shown stopped, and Play loads it again', () async {
      final s = await failedSkip();
      s.native.deadFile = null;
      unawaited(s.h.play());
      await movedOn(s, 'song-3');
    });

    test('tapped again as soon as it is readable loads', () async {
      final s = await playing(dead: false);
      s.native.deadFile = '/song-3.mp3';
      unawaited(s.h.skipToQueueItem(4));
      await seekInFlight(s.native);
      deckOf(s.native).fail();
      await until(() => !s.h.snapshot.isLoading, reason: 'loading ends');
      s.native.deadFile = null;
      unawaited(s.h.skipToQueueItem(4));
      await movedOn(s, 'song-3');
    });

    test('tapped again while still gone is shown stopped', () async {
      final s = await failedSkip();
      unawaited(s.h.skipToQueueItem(4));
      await stopped(s);
    });

    test('is shown stopped with Play pressed while it loads', () async {
      final s = await playing(dead: false);
      s.native.deadFile = '/song-3.mp3';
      unawaited(s.h.skipToQueueItem(4));
      await seekInFlight(s.native);
      unawaited(s.h.play());
      await pass();
      deckOf(s.native).fail();
      await stopped(s);
    });

    test('on a skip is shown stopped, and a tap loads it again', () async {
      final s = await failedSkip();
      s.native.deadFile = null;
      unawaited(s.h.skipToQueueItem(4));
      await movedOn(s, 'song-3');
    });

    test('on Play of an ended queue is shown stopped', () async {
      final s = await playing(queue: ['song-1'], start: 0, dead: false);
      endQueue(s.native, 0);
      await pass();
      s.native.deadFile = '/song-1.mp3';
      unawaited(s.h.play());
      await seekInFlight(s.native);
      deckOf(s.native).fail();
      await stopped(s);
      s.native.deadFile = null;
      unawaited(s.h.play());
      await movedOn(s, 'song-1');
    });
  });

  group('adds to an ended queue', () {
    Future<_Stuck> ended({
      bool dead = false,
      int page = 500,
      bool crossfade = false,
    }) async {
      final s = await playing(
        queue: ['song-0', 'song-1'],
        dead: dead,
        page: page,
        crossfade: crossfade,
      );
      endQueue(s.native, 1);
      await pass(50);
      addTearDown(() => inStep(s.h, paged: page != 500));
      return s;
    }

    List<String> ids(_Stuck s) => s.h.snapshot.queueSongIds;

    for (final next in [false, true]) {
      final name = next ? 'Play next' : 'adds';
      Future<void> add(NavisAudioHandler h, String id) =>
          next ? h.playNext([id]) : h.addToQueue([id], expandMatchFlows: false);

      test('two quick $name start the first, in order', () async {
        final s = await ended();
        final a = add(s.h, 'song-2');
        final b = add(s.h, 'song-3');
        await a;
        await b;
        await pass(800);
        expect(s.h.mediaItem.value?.id, 'song-2');
        expect(ids(s), ['song-0', 'song-1', 'song-2', 'song-3']);
        expect(s.h.snapshot.playing, isTrue);
      });

      test('two quick $name keep every row when the first is slow', () async {
        final s = await ended(dead: true);
        unawaited(add(s.h, server));
        unawaited(add(s.h, 'song-3'));
        await seekInFlight(s.native);
        await pass(7000); // past the 4 s limit of a server song
        s.native.dead = false;
        for (final x in s.native.players.cast<_Player>()) {
          x.answer();
        }
        await pass(2000);
        expect(ids(s), ['song-0', 'song-1', server, 'song-3']);
      });
    }

    for (final next in [false, true]) {
      test('${next ? 'Play next' : 'an add'} while the start seeks keeps every '
          'row when it is slow', () async {
        final s = await ended(dead: true);
        unawaited(s.h.addToQueue([server], expandMatchFlows: false));
        await seekInFlight(s.native);
        unawaited(
          next
              ? s.h.playNext(['song-3'])
              : s.h.addToQueue(['song-3'], expandMatchFlows: false),
        );
        await pass(7000);
        s.native.dead = false;
        for (final x in s.native.players.cast<_Player>()) {
          x.answer();
        }
        await pass(2000);
        expect(ids(s), unorderedEquals(['song-0', 'song-1', server, 'song-3']));
      });
    }

    test('more than a page keeps every row when the first is slow', () async {
      final s = await ended(dead: true, page: 2);
      final added = [server, 'song-2', 'song-3', 'song-4', 'song-5'];
      unawaited(s.h.addToQueue(added, expandMatchFlows: false));
      await seekInFlight(s.native);
      await pass(7000);
      s.native.dead = false;
      for (final x in s.native.players.cast<_Player>()) {
        x.answer();
      }
      await pass(2000);
      expect(ids(s), ['song-0', 'song-1', ...added]);
    });

    /// The server is back: every seek still waiting is answered.
    Future<void> revive(_Stuck s) async {
      s.native.dead = false;
      for (final x in s.native.players.cast<_Player>()) {
        if (x.pending == null) continue;
        x.emit(p.ProcessingStateMessage.ready, index: x.at);
        x.answer();
      }
      await pass(2000);
    }

    const slow = <String, List<String>>{
      'add': ['song-0', 'song-1', server, 'song-3'],
      'remove,add': ['song-1', server, 'song-3'],
      'add,remove': ['song-1', server, 'song-3'],
      'add,add': ['song-0', 'song-1', server, 'song-3', 'song-3'],
      'playNext,remove': ['song-1', server, 'song-4'],
    };
    for (final MapEntry(key: edits, value: rows) in slow.entries) {
      test(
        '$edits while the first cannot be delivered stays in step',
        () async {
          final s = await ended(dead: true);
          unawaited(s.h.addToQueue([server], expandMatchFlows: false));
          await seekInFlight(s.native);
          for (final edit in edits.split(',')) {
            unawaited(switch (edit) {
              'remove' => s.h.removeAt(0),
              'playNext' => s.h.playNext(['song-4']),
              _ => s.h.addToQueue(['song-3'], expandMatchFlows: false),
            });
            await pass(20);
          }
          await pass(6000);
          expect(ids(s), rows);
          inStep(s.h);
          await revive(s);
          expect(ids(s), rows);
          inStep(s.h);
          await s.h.playFromIndex(0);
          await landed(s.h, rows.first);
        },
      );
    }

    test('a page of adds behind a dead first song stays in step', () async {
      final s = await ended(dead: true, page: 2);
      final added = [server, 'song-2', 'song-3', 'song-4'];
      unawaited(s.h.addToQueue(added, expandMatchFlows: false));
      await seekInFlight(s.native);
      unawaited(s.h.addToQueue(['song-5'], expandMatchFlows: false));
      await pass(13000);
      await revive(s);
      expect(ids(s), ['song-0', 'song-1', ...added, 'song-5']);
    });

    for (final second in [false, true]) {
      test(
        'Pause stays when the start is answered, second add $second',
        () async {
          final s = await ended(dead: true);
          unawaited(s.h.addToQueue([server], expandMatchFlows: false));
          await seekInFlight(s.native);
          if (second) {
            unawaited(s.h.addToQueue(['song-3'], expandMatchFlows: false));
          }
          await pass(100);
          await s.h.pause();
          await pass(2500);
        // Reachable again, only too late for this seek's answer: past a limit.
        s.native.dead = false;
        await pass(4000);
          await revive(s);
          await pass(3000);
          expect(s.h.snapshot.playing, isFalse);
        },
      );
    }

    test('Remove before the start does not move the start', () async {
      final s = await ended();
      final gate = s.native.insertGate = Completer<void>();
      final a = s.h.addToQueue(['song-2'], expandMatchFlows: false);
      final r = s.h.removeAt(0);
      final b = s.h.addToQueue(['song-3'], expandMatchFlows: false);
      await pass();
      s.native.insertGate = null;
      gate.complete();
      await a;
      await r;
      await b;
      await pass(1000);
      expect(s.h.mediaItem.value?.id, 'song-2');
    });

    /// The deck answers no seek, and the state stays `completed`.
    Future<_Stuck> unanswered() async {
      final s = await ended();
      live(s.native).hangs = true;
      return s;
    }

    test('a second add while the player still says completed starts '
        'nothing else', () async {
      final s = await unanswered();
      final seeks = s.native.seeks;
      await s.h.addToQueue(['song-2'], expandMatchFlows: false);
      await s.h.addToQueue(['song-3'], expandMatchFlows: false);
      live(s.native).emit(p.ProcessingStateMessage.completed, index: 1);
      await pass(300);
      expect(s.native.seeks, seeks + 1);
      expect(s.h.mediaItem.value?.id, 'song-2');
      expect(s.h.snapshot.playing, isTrue);
    });

    test('Play next while the start waits goes behind it', () async {
      final s = await unanswered();
      await s.h.addToQueue(['song-2'], expandMatchFlows: false);
      await s.h.removeAt(0);
      await s.h.playNext(['song-3']);
      expect(ids(s), ['song-1', 'song-2', 'song-3']);
    });

    test('a stalling song is watched, and a tap is obeyed at once', () async {
      final s = await ended(dead: true);
      unawaited(s.h.addToQueue([server], expandMatchFlows: false));
      await seekInFlight(s.native);
      await pass(100);
      expect(s.h.snapshot.isLoading, isFalse);
      expect(s.h.mediaItem.value?.id, server);
      expect(s.h.debugRemoteStallTimerArmed, isTrue);
      final w = Stopwatch()..start();
      await s.h.skipToQueueItem(0);
      await landed(s.h, 'song-0');
      expect(w.elapsedMilliseconds, lessThan(1500));
    });

    for (final fails in [false, true]) {
      test(
        'a song that ${fails ? 'errors' : 'stalls'} is followed by the next',
        () async {
          final s = await ended(dead: true);
          await s.h.addToQueue([server, 'song-2'], expandMatchFlows: false);
          await seekInFlight(s.native);
          if (fails) deckOf(s.native).fail();
          await until(
            () =>
                s.h.mediaItem.value?.id == 'song-2' &&
                s.h.debugActivePlayer.processingState == ProcessingState.ready,
            reason: 'goes on: ${decisions(s.trace)}',
          );
          expect(s.h.snapshot.playing, isTrue);
          expect(
            decisions(s.trace).where((d) => d == 'recoverRemoteSong'),
            hasLength(1),
          );
          // Nothing of that start is left to hold back the next one.
          await pass(300);
          endQueue(s.native, live(s.native).songs.length - 1);
          await pass(100);
          await s.h.addToQueue(['song-3'], expandMatchFlows: false);
          await landed(s.h, 'song-3');
        },
      );
    }

    for (final remove in [false, true]) {
      test(
        'a missing file is shown stopped${remove ? ' after a Remove' : ''}',
        () async {
          final s = await ended(dead: true);
          s.native.deadFile = 'song-2.mp3';
          await s.h.addToQueue(['song-2'], expandMatchFlows: false);
          await seekInFlight(s.native);
          if (remove) await s.h.removeAt(0);
          deckOf(s.native).fail();
          await until(() => !s.h.snapshot.playing, reason: 'stopped');
          expect(s.h.mediaItem.value?.id, 'song-2');
        },
      );
    }

    for (final command in ['pause', 'stop', 'clear', 'next', 'previous']) {
      test('$command while the start waits is obeyed', () async {
        final s = await ended(dead: true);
        await s.h.addToQueue([server, 'song-2'], expandMatchFlows: false);
        await seekInFlight(s.native);
        await switch (command) {
          'pause' => s.h.pause(),
          'stop' => s.h.stop(),
          'clear' => s.h.clearQueue(),
          'next' => s.h.skipToNext(),
          _ => s.h.skipToPrevious(),
        }.timeout(const Duration(milliseconds: 1500));
        await revive(s);
        if (command == 'next') await landed(s.h, 'song-2');
        if (command == 'previous') await landed(s.h, 'song-1');
        if (command == 'pause' || command == 'stop') {
          expect(s.h.snapshot.playing, isFalse);
        }
        if (command == 'clear') expect(ids(s), isEmpty);
      });
    }

    for (final repeat in [false, true]) {
      final name = repeat ? 'Repeat All' : 'cross-fade';
      test('a stalling song with $name on gives way to a tap', () async {
        final s = await ended(dead: true, crossfade: !repeat);
        if (repeat) {
          await s.h.setRepeatMode(AudioServiceRepeatMode.all);
          // Repeat All wraps an ended queue: end it again on its last row.
          await pass(200);
          endQueue(s.native, 1);
          await pass(50);
        }
        await s.h.addToQueue([server], expandMatchFlows: false);
        await seekInFlight(s.native);
        await pass(100);
        expect(s.h.mediaItem.value?.id, server);
        expect(s.h.debugRemoteStallTimerArmed, isTrue);
        await s.h.skipToQueueItem(0);
        await landed(s.h, 'song-0');
      });
    }

    test('a tap on the row the queue ended on, before the player reports the '
        'new one, is shown', () async {
      final s = await ended();
      live(s.native).hangs = true;
      await s.h.addToQueue(['song-2'], expandMatchFlows: false);
      live(s.native).hangs = false;
      await s.h.skipToQueueItem(1);
      await landed(s.h, 'song-1');
      await pass(500);
      expect(s.h.mediaItem.value?.id, 'song-1');
    });

    test('a stalling song the player went to by itself gives way', () async {
      final s = await ended(dead: true);
      s.native.advancesOnAppend = true;
      await s.h.addToQueue([server], expandMatchFlows: false);
      await seekInFlight(s.native);
      expect(s.h.mediaItem.value?.id, server);
      expect(s.h.debugRemoteStallTimerArmed, isTrue);
      await s.h.skipToQueueItem(0);
      await landed(s.h, 'song-0');
    });

    test('a row tapped while an add waits its turn wins', () async {
      final s = await ended();
      final gate = s.native.insertGate = Completer<void>();
      // The first add holds the queue: the second one waits behind it.
      final a = s.h.addToQueue(['song-2'], expandMatchFlows: false);
      final b = s.h.addToQueue(['song-3'], expandMatchFlows: false);
      await pass();
      unawaited(s.h.skipToQueueItem(0));
      await pass();
      gate.complete();
      await a;
      await b;
      await landed(s.h, 'song-0');
      await pass(500);
      expect(s.h.mediaItem.value?.id, 'song-0');
    });
  });

  for (final fails in [false, true]) {
    test('Play on an ended queue does not wait for the second deck, which '
        '${fails ? 'fails' : 'hangs'}', () async {
      final s = await playing(
        queue: ['song-0', 'song-1'],
        dead: false,
        start: 0,
        crossfade: true,
      );
      await s.h.debugStartCrossfade();
      await s.h.debugCompleteCrossfade();
      await pass(200);
      final players = s.native.players
          .cast<_Player>()
          .where((x) => x.songs.length == 2)
          .toList();
      final active = players.first, old = players.last;
      expect(identical(active, old), isFalse);
      active.emit(p.ProcessingStateMessage.completed, index: 1);
      await pass();
      await s.h.pause();
      old.hangs = true;
      var done = false;
      unawaited(s.h.play().then((_) => done = true));
      await pass(500);
      if (fails) old.fail();
      await pass(1500);
      expect(done, isTrue);
      expect(s.h.debugActivePlayer.playing, isTrue);
    });
  }

  group('just_audio with a seek nobody answers', () {
    Future<(AudioPlayer, _Native, List<PositionDiscontinuity>)> player() async {
      final original = p.JustAudioPlatform.instance;
      final native = _Native()..dead = false;
      p.JustAudioPlatform.instance = native;
      final player = AudioPlayer(activateAudioSession: (_) async => true);
      addTearDown(() async {
        for (final x in native.players) {
          (x as _Player).answer();
        }
        await player.dispose();
        p.JustAudioPlatform.instance = original;
      });
      await player.setAudioSources([for (var i = 0; i < 3; i++) song(i)]);
      unawaited(player.play());
      await pass();
      final moves = <PositionDiscontinuity>[];
      player.positionDiscontinuityStream.listen(moves.add);
      return (player, native, moves);
    }

    Iterable<Object> advances(List<PositionDiscontinuity> moves) =>
        moves.where((m) => m.reason == PositionDiscontinuityReason.autoAdvance);

    /// A seek to the second song that stays open.
    Future<_Player> openSeek(AudioPlayer player, _Native native) async {
      final deck = live(native)..hangs = true;
      unawaited(player.seek(Duration.zero, index: 1).catchError((Object _) {}));
      await pass();
      deck.hangs = false;
      return deck;
    }

    Future<void> gapless(AudioPlayer player, _Native native) async {
      live(native).emit(p.ProcessingStateMessage.ready, index: 0);
      await pass();
      live(native).emit(p.ProcessingStateMessage.ready, index: 1);
      await pass();
    }

    test('a new source list gives it up', () async {
      final (audio, native, moves) = await player();
      await openSeek(audio, native);
      await audio.setAudioSources([song(3), song(4)]);
      moves.clear();
      await gapless(audio, native);
      expect(advances(moves), isNotEmpty);
    });

    test('a platform switch gives it up', () async {
      final (audio, native, moves) = await player();
      await openSeek(audio, native);
      await audio.stop();
      unawaited(audio.play());
      await pass();
      moves.clear();
      await gapless(audio, native);
      expect(advances(moves), isNotEmpty);
    });

    test(
      'Play during a seek of the stopped player counts no advance',
      () async {
        final (audio, _, moves) = await player();
        await audio.stop();
        moves.clear();
        unawaited(audio.seek(Duration.zero, index: 1));
        unawaited(audio.play());
        await pass(300);
        expect(audio.currentIndex, 1);
        expect(advances(moves), isEmpty);
      },
    );

    test('its late answer does not end a newer seek', () async {
      final (audio, native, moves) = await player();
      final deck = await openSeek(audio, native);
      final first = deck.pending!;
      deck.hangs = true;
      unawaited(audio.seek(Duration.zero, index: 2).catchError((Object _) {}));
      await pass();
      first.complete(p.SeekResponse());
      await pass();
      moves.clear();
      await gapless(audio, native);
      expect(advances(moves), isEmpty);
    });

    test('a failure that moves the index counts no advance', () async {
      final (audio, native, moves) = await player();
      final deck = await openSeek(audio, native);
      moves.clear();
      deck.fail(index: 1);
      await pass();
      expect(advances(moves), isEmpty);
    });

    test('its late answer does not wake a failed player', () async {
      final (audio, native, _) = await player();
      final deck = await openSeek(audio, native);
      deck.fail();
      await pass();
      final players = native.players.length;
      deck.answer();
      await pass();
      expect(native.players.length, players);
    });
  });

  test(
    'an error that leaves the song buffering does not end the wait',
    () async {
      final s = await stuck();
      deckOf(s.native)
          .emit(p.ProcessingStateMessage.buffering, index: 2, error: 2002);
      await pass(300);
      expect(s.h.snapshot.isLoading, isTrue);
    },
  );

  test('Play on an ended queue of one dead song retries it', () async {
    final s = await playing(queue: [cold], start: 0, dead: false);
    endQueue(s.native, 0);
    await pass();
    s.native.dead = true;
    unawaited(s.h.play());
    await seekInFlight(s.native);
    // Back before the retry.
    s.native.dead = false;
    deckOf(s.native).fail();
    await movedOn(s, cold);
  });
}
