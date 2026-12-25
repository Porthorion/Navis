import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/data/remote_navis_player.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

import 'fake_remote_transport.dart';
import 'navis_player_contract_test.dart'
    show NavisPlayerScript, navisPlayerContract;

UriAudioSource _song(String name) =>
    AudioSource.uri(Uri.parse('https://music.example.invalid/$name?id=$name'));

const _tick = Duration.zero;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeRemoteTransport transport;
  late DateTime clock;
  late Set<String> nonRanged;
  late bool failMapping;

  RemoteMedia map(AudioSource source) {
    if (failMapping) {
      failMapping = false;
      throw StateError('unmappable');
    }
    final uri = (source as UriAudioSource).uri;
    return RemoteMedia(
      url: uri,
      mime: 'audio/mpeg',
      duration: const Duration(minutes: 3),
      ranged: !nonRanged.contains(uri.queryParameters['id']),
      live: uri.path == '/station',
    );
  }

  RemoteNavisPlayer build({
    CastCapabilities capabilities = const CastCapabilities(
      seek: true,
      gapless: true,
      volume: true,
    ),
    Duration callTimeout = const Duration(seconds: 3),
    Stream<String>? icyTitles,
    void Function()? onUnplayable,
  }) {
    final player = RemoteNavisPlayer(
      transport,
      map,
      onUnplayable: onUnplayable,
      icyTitles: icyTitles,
      capabilities: capabilities,
      callTimeout: callTimeout,
      loadTimeout: callTimeout,
      now: () => clock,
    );
    addTearDown(player.dispose);
    return player;
  }

  setUp(() {
    transport = FakeRemoteTransport();
    clock = DateTime(2026, 12, 6);
    nonRanged = {};
    failMapping = false;
  });

  group('contract', () {
    var lastPosition = Duration.zero;
    navisPlayerContract(
      () {
        lastPosition = Duration.zero;
        return build();
      },
      remote: true,
      script: () => NavisPlayerScript(
        emit:
            ({
              int? index,
              ProcessingState state = ProcessingState.ready,
              Duration position = Duration.zero,
              Duration? duration,
            }) {
              if (state == ProcessingState.completed) {
                transport.emit(const RemoteEnded());
                return;
              }
              final next = transport.next;
              // Reaching the entry it was given as next, or the same index
              // starting over (loop one), is the renderer moving on.
              final wrapped = position < lastPosition;
              if (next != null && (wrapped || index == _indexOf(next))) {
                transport.emit(RemoteAdvanced(next.token));
              }
              lastPosition = position;
              transport.emit(RemotePositionChanged(position));
            },
        failNextLoad: () => failMapping = true,
      ),
    );
  });

  group('window and index', () {
    test(
      'is remote, returns no duration and keeps the handler sources',
      () async {
        final player = build();
        final a = _song('a');
        expect(player.isRemote, isTrue);
        expect(await player.setAudioSources([a, _song('b')]), isNull);
        expect(identical(player.audioSources.first, a), isTrue);
        expect(player.currentIndex, 0);
        expect(player.processingState, ProcessingState.ready);
        expect(player.effectiveIndices, [0, 1]);
      },
    );

    test('a failed mapping throws and leaves the old queue', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      failMapping = true;
      await expectLater(
        player.setAudioSources([_song('b'), _song('c')], initialIndex: 1),
        throwsA(isA<StateError>()),
      );
      expect(player.audioSources, hasLength(1));
      expect(player.currentIndex, 0);
    });

    test('preload loads the renderer paused at the initial position', () async {
      final player = build();
      await player.setAudioSources(
        [_song('a'), _song('b')],
        initialIndex: 1,
        initialPosition: const Duration(seconds: 30),
      );
      await Future<void>.delayed(_tick);
      expect(transport.loads, hasLength(1));
      final load = transport.loads.single;
      expect(load.current.source, player.audioSources[1]);
      expect(load.next, isNull);
      expect(load.position, const Duration(seconds: 30));
      expect(load.play, isFalse);
    });

    test('without preload the first play loads and starts', () async {
      final player = build();
      await player.setAudioSources([_song('a'), _song('b')], preload: false);
      await player.seek(const Duration(seconds: 7));
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      expect(transport.calls, ['load']);
      expect(transport.loads.single.play, isTrue);
      expect(transport.loads.single.position, const Duration(seconds: 7));
      expect(transport.loads.single.next?.source, player.audioSources[1]);
    });

    test(
      'seek to another index loads it; a non-ranged target starts at 0',
      () async {
        nonRanged = {'c'};
        final player = build();
        await player.setAudioSources([_song('a'), _song('b'), _song('c')]);
        await player.seek(const Duration(seconds: 9), index: 1);
        await player.seek(const Duration(seconds: 9), index: 2);
        await Future<void>.delayed(_tick);
        expect(transport.loads.map((l) => l.position), [
          Duration.zero,
          const Duration(seconds: 9),
          Duration.zero,
        ]);
        expect(player.currentIndex, 2);
        expect(player.position, Duration.zero);
      },
    );
  });

  group('removing the playing item', () {
    test('the next item takes its place and is loaded', () async {
      final player = build();
      await player.setAudioSources([_song('a'), _song('b'), _song('c')]);
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      await player.removeAudioSourceAt(0);
      await Future<void>.delayed(_tick);
      expect(player.currentIndex, 0);
      expect(transport.loads.last.current.source, player.audioSources[0]);
      expect(transport.loads.last.play, isTrue);
    });

    test(
      'removing the last one ends playback and stops the renderer',
      () async {
        final player = build();
        await player.setAudioSources([_song('a'), _song('b')], initialIndex: 1);
        unawaited(player.play());
        await Future<void>.delayed(_tick);
        transport.calls.clear();
        await player.removeAudioSourceAt(1);
        await Future<void>.delayed(_tick);
        expect(player.processingState, ProcessingState.completed);
        expect(player.currentIndex, 0);
        expect(transport.calls, ['stop']);
      },
    );
  });

  group('advance', () {
    test('only a transport advance moves on; the index is set before the '
        'discontinuity fires', () async {
      final player = build();
      await player.setAudioSources([_song('a'), _song('b'), _song('c')]);
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      final seen = <String>[];
      player.positionDiscontinuityStream.listen(
        (d) => seen.add('${d.reason.name}@${player.currentIndex}'),
      );
      player.currentIndexStream.listen((i) => seen.add('index:$i'));
      clock = clock.add(const Duration(minutes: 10)); // far past the end
      await Future<void>.delayed(_tick);
      expect(player.currentIndex, 0, reason: 'time alone never advances');
      transport.emit(const RemoteAdvanced(9999)); // stale token
      await Future<void>.delayed(_tick);
      expect(player.currentIndex, 0);
      transport.emit(RemoteAdvanced(transport.next!.token));
      await Future<void>.delayed(_tick);
      expect(seen, ['autoAdvance@1', 'index:1']);
      expect(player.position, Duration.zero);
      expect(transport.setNexts.last?.source, player.audioSources[2]);
    });

    test(
      'loop one: every repeat is a new occurrence of the same source',
      () async {
        final player = build();
        await player.setAudioSources([_song('a'), _song('b')]);
        await player.setLoopMode(LoopMode.one);
        await Future<void>.delayed(_tick);
        final first = transport.loads.single.current;
        final second = transport.setNexts.last!;
        expect(second.source, same(first.source));
        expect(second.token, isNot(first.token));
        final reasons = <PositionDiscontinuityReason>[];
        player.positionDiscontinuityStream.listen((d) => reasons.add(d.reason));
        transport.emit(RemoteAdvanced(second.token));
        await Future<void>.delayed(_tick);
        expect(player.currentIndex, 0);
        expect(reasons, [PositionDiscontinuityReason.autoAdvance]);
        final third = transport.setNexts.last!;
        expect(third.source, same(first.source));
        expect({first.token, second.token, third.token}, hasLength(3));
      },
    );

    test('loop all wraps and loop off ends with no next', () async {
      final player = build();
      await player.setAudioSources([_song('a'), _song('b')], initialIndex: 1);
      await Future<void>.delayed(_tick);
      expect(transport.next, isNull);
      await player.setLoopMode(LoopMode.all);
      await Future<void>.delayed(_tick);
      expect(transport.next?.source, player.audioSources[0]);
      await player.setLoopMode(LoopMode.off);
      await Future<void>.delayed(_tick);
      expect(transport.setNexts.last, isNull);
    });

    test('ended completes the queue and keeps playing set', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      transport.emit(const RemoteEnded());
      await Future<void>.delayed(_tick);
      expect(player.processingState, ProcessingState.completed);
      expect(player.playing, isTrue);
      expect(player.position, const Duration(minutes: 3));
    });
  });

  group('a song the renderer cannot play (casting-3)', () {
    late int givenUp;

    Future<RemoteNavisPlayer> playing(
      List<String> songs, {
      int start = 0,
      Duration at = Duration.zero,
    }) async {
      givenUp = 0;
      final player = build(onUnplayable: () => givenUp++);
      await player.setAudioSources(
        [for (final song in songs) _song(song)],
        initialIndex: start,
        initialPosition: at,
      );
      unawaited(player.play());
      await pumpEventQueue();
      return player;
    }

    Future<void> refuse([RemoteEntry? entry]) async {
      transport.emit(
        RemoteLoadRefused(
          (entry ?? transport.loads.last.current).token,
          RefusalKind.neverStarted,
        ),
      );
      await pumpEventQueue();
    }

    Future<void> started() async {
      transport.emit(RemoteStarted(transport.loads.last.current.token));
      await pumpEventQueue();
    }

    test('is skipped: the next one plays from its start', () async {
      final player = await playing([
        'a',
        'b',
        'c',
      ], at: const Duration(seconds: 90));
      final jumps = <PositionDiscontinuity>[];
      player.positionDiscontinuityStream.listen(jumps.add);
      await refuse();
      expect(player.currentIndex, 1);
      expect(player.playing, isTrue);
      expect(player.position, Duration.zero);
      expect(transport.loads.last.current.source, player.audioSources[1]);
      expect(transport.loads.last.next?.source, player.audioSources[2]);
      expect(transport.loads.last.play, isTrue);
      expect(jumps.single.reason, PositionDiscontinuityReason.autoAdvance);
      expect(givenUp, 0);
    });

    test('two in a row are skipped, the third ends the cast', () async {
      const at = Duration(seconds: 150);
      final player = await playing(['a', 'b', 'c', 'd', 'e'], at: at);
      final loads = transport.loads.length;
      // A wedged renderer says 0:00, which is not the user's place.
      clock = clock.add(const Duration(seconds: 5));
      transport.emit(const RemotePositionChanged(Duration.zero));
      await refuse();
      await refuse();
      expect((player.currentIndex, givenUp), (2, 0));
      expect(player.handBackPoint.index, 2);
      clock = clock.add(const Duration(seconds: 50));
      await refuse();
      expect((player.currentIndex, givenUp), (2, 1));
      expect(transport.loads, hasLength(loads + 2));
      expect(player.position, Duration.zero, reason: 'nothing was heard');
      expect(player.handBackPoint, (index: 0, position: at));
      await player.insertAudioSources(0, [_song('x')]);
      expect(player.handBackPoint, (index: 1, position: at));
    });

    test('a song that starts resets the count, so does a tap', () async {
      final player = await playing(['a', 'b', 'c', 'd', 'e', 'f', 'g', 'h']);
      await refuse();
      await refuse();
      await started();
      transport.emit(RemoteAdvanced(transport.next!.token));
      await pumpEventQueue();
      final flipped = transport.loads.last.next;
      expect(player.currentIndex, 3);
      await refuse(flipped);
      await refuse();
      expect((player.currentIndex, givenUp), (5, 0));
      await player.seek(Duration.zero, index: 6);
      await pumpEventQueue();
      await refuse();
      expect((player.currentIndex, givenUp), (7, 0));
    });

    test('a song that did start is never skipped', () async {
      final player = await playing(['a', 'b']);
      await started();
      await refuse();
      expect((player.currentIndex, givenUp), (0, 1));
    });

    test('a refusal of another entry changes nothing', () async {
      final player = await playing(['a', 'b']);
      await refuse(transport.loads.last.next);
      expect((player.currentIndex, givenUp), (0, 0));
    });

    test('Repeat One tries it again, up to the cap', () async {
      final player = await playing(['a', 'b']);
      await player.setLoopMode(LoopMode.one);
      final loads = transport.loads.length;
      for (var i = 0; i < 3; i++) {
        await refuse();
      }
      expect((player.currentIndex, givenUp), (0, 1));
      expect(transport.loads, hasLength(loads + 2));
    });

    test('the last song: Repeat All wraps, else the cast ends', () async {
      var player = await playing(['a', 'b'], start: 1);
      await player.setLoopMode(LoopMode.all);
      await refuse();
      expect((player.currentIndex, givenUp), (0, 0));
      transport = FakeRemoteTransport();
      player = await playing(['a', 'b', 'c'], start: 1);
      await player.seek(const Duration(seconds: 40));
      await refuse();
      expect((player.currentIndex, givenUp), (2, 0));
      await refuse();
      expect((player.currentIndex, givenUp), (2, 1));
      expect(player.handBackPoint, (
        index: 1,
        position: const Duration(seconds: 40),
      ));
    });

    test('a paused deck skips and stays paused', () async {
      final player = await playing(['a', 'b']);
      await player.pause();
      await refuse();
      expect((player.currentIndex, player.playing), (1, false));
      expect(transport.loads.last.play, isFalse);
    });

    test('a station has no next song: the cast ends', () async {
      final player = await playing(['station', 'b']);
      await refuse();
      expect((player.currentIndex, givenUp), (0, 1));
    });

    test('a next song that cannot be mapped ends the cast', () async {
      final player = await playing(['a', 'b']);
      nonRanged = {'b'};
      failMapping = true;
      await refuse();
      expect((player.currentIndex, givenUp), (0, 1));
    });

    test('a renderer that races through the queue by itself ends the '
        'cast', () async {
      final player = await playing(['a', 'b', 'c', 'd', 'e', 'f']);
      for (var i = 0; i < 2; i++) {
        transport.emit(RemoteAdvanced(transport.next!.token));
        await pumpEventQueue();
      }
      expect((player.currentIndex, givenUp), (2, 0));
      transport.emit(RemoteAdvanced(transport.next!.token));
      await pumpEventQueue();
      expect((player.currentIndex, givenUp), (3, 1));
      expect(player.handBackPoint, (index: 0, position: Duration.zero));
    });
  });

  group('setNext only when the next entry changed', () {
    test('queue edits and loop changes', () async {
      final player = build();
      final a = _song('a');
      final b = _song('b');
      final c = _song('c');
      await player.setAudioSources([a, b, c]);
      await Future<void>.delayed(_tick);
      final nexts = transport.setNexts;
      Future<void> settle() => Future<void>.delayed(_tick);

      await player.addAudioSources([_song('d')]); // after next
      await player.removeAudioSourceAt(3); // after next
      await player.moveAudioSource(2, 2);
      await player.insertAudioSources(0, [_song('x')]); // before current
      await player.removeAudioSourceAt(0);
      await settle();
      expect(nexts, isEmpty, reason: 'next is still b');
      expect(player.currentIndex, 0);

      await player.insertAudioSources(1, [_song('y')]); // new next
      await settle();
      expect(nexts, hasLength(1));
      expect(nexts.last?.source, player.audioSources[1]);

      await player.removeAudioSourceAt(1); // next is b again, a fresh entry
      await settle();
      expect(nexts, hasLength(2));
      expect(nexts.last?.source, same(b));

      await player.setLoopMode(LoopMode.off); // unchanged mode
      await player.setLoopMode(LoopMode.all); // b is still next
      await settle();
      expect(nexts, hasLength(2));
    });
  });

  group('position', () {
    test(
      'reports are ignored inside the command window, truth after it',
      () async {
        final player = build();
        await player.setAudioSources([_song('a')]);
        unawaited(player.play());
        await Future<void>.delayed(_tick);
        expect(player.processingState, ProcessingState.buffering);
        transport.emit(const RemotePositionChanged(Duration(seconds: 9)));
        await Future<void>.delayed(_tick);
        expect(player.position, Duration.zero, reason: 'inside the window');
        clock = clock.add(const Duration(seconds: 3)); // startup took 3 s
        transport.emit(const RemotePositionChanged(Duration(seconds: 1)));
        await Future<void>.delayed(_tick);
        expect(
          player.position,
          const Duration(seconds: 1),
          reason: 'lead gone',
        );
        expect(player.processingState, ProcessingState.ready);
        clock = clock.add(const Duration(seconds: 2));
        expect(player.position, const Duration(seconds: 3));
        transport.emit(const RemotePositionChanged(Duration(seconds: 8)));
        transport.emit(const RemotePositionChanged(Duration(seconds: 2)));
        await Future<void>.delayed(_tick);
        expect(player.position, const Duration(seconds: 2), reason: 'back too');
      },
    );

    test('the window ends buffering without a report', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      clock = clock.add(const Duration(seconds: 4));
      expect(player.processingState, ProcessingState.ready);
      expect(player.position, Duration.zero, reason: 'counted from window end');
      clock = clock.add(const Duration(seconds: 2));
      expect(player.position, const Duration(seconds: 2));
      expect(player.bufferedPosition, player.position);
    });

    test('play after a long idle shows buffering, then ready (R1)', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      await Future<void>.delayed(_tick); // the preload call settles
      clock = clock.add(const Duration(seconds: 10));
      final states = <ProcessingState>[];
      player.playbackEventStream.listen((e) => states.add(e.processingState));
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      expect(states, [ProcessingState.buffering]);
      expect(player.processingState, ProcessingState.buffering);
      clock = clock.add(const Duration(seconds: 2));
      expect(player.processingState, ProcessingState.ready);
    });

    test('loading a playing deck after a long idle buffers (R1b)', () async {
      final player = build();
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      clock = clock.add(const Duration(seconds: 10));
      final states = <ProcessingState>[];
      player.playbackEventStream.listen((e) => states.add(e.processingState));
      await player.setAudioSources([_song('a')]);
      await Future<void>.delayed(_tick);
      expect(states, isNotEmpty);
      expect(states.last, ProcessingState.buffering);
      expect(player.processingState, ProcessingState.buffering);
      clock = clock.add(const Duration(seconds: 2));
      expect(player.processingState, ProcessingState.ready);
    });

    test('seek, transitioning, playing: back to ready (R2)', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      clock = clock.add(const Duration(seconds: 3));
      transport.emit(const RemotePositionChanged(Duration(seconds: 1)));
      await Future<void>.delayed(_tick);
      await player.seek(const Duration(seconds: 10));
      transport.emit(const RemoteStateChanged(RemotePlayState.transitioning));
      transport.emit(const RemoteStateChanged(RemotePlayState.playing));
      await Future<void>.delayed(_tick);
      expect(player.processingState, ProcessingState.ready, reason: 'window');
      clock = clock.add(const Duration(seconds: 2));
      transport.emit(const RemotePositionChanged(Duration(seconds: 11)));
      await Future<void>.delayed(_tick);
      expect(player.processingState, ProcessingState.ready);
      expect(player.position, const Duration(seconds: 11));
    });

    test(
      'outside the window transitioning buffers, a report clears it',
      () async {
        final player = build();
        await player.setAudioSources([_song('a')]);
        unawaited(player.play());
        await Future<void>.delayed(_tick);
        clock = clock.add(const Duration(seconds: 3));
        transport.emit(const RemoteStateChanged(RemotePlayState.transitioning));
        await Future<void>.delayed(_tick);
        expect(player.processingState, ProcessingState.buffering);
        transport.emit(const RemotePositionChanged(Duration(seconds: 4)));
        await Future<void>.delayed(_tick);
        expect(player.processingState, ProcessingState.ready);
      },
    );

    test('the window end emits ready without a report (R3)', () {
      fakeAsync((async) {
        final player = build();
        final states = <ProcessingState>[];
        player.playbackEventStream.listen((e) => states.add(e.processingState));
        unawaited(player.setAudioSources([_song('a')]));
        unawaited(player.play());
        async.flushMicrotasks();
        expect(states.last, ProcessingState.buffering);
        final before = states.length;
        clock = clock.add(const Duration(seconds: 2));
        async.elapse(const Duration(seconds: 2));
        expect(states.length, before + 1);
        expect(states.last, ProcessingState.ready);
      });
    });

    test('ready is emitted even if a getter settled it first (R3b)', () {
      fakeAsync((async) {
        final player = build();
        final states = <ProcessingState>[];
        player.playbackEventStream.listen((e) => states.add(e.processingState));
        unawaited(player.setAudioSources([_song('a')]));
        unawaited(player.play());
        async.flushMicrotasks();
        clock = clock.add(const Duration(seconds: 2));
        async.elapse(const Duration(milliseconds: 1400));
        expect(player.position, isNotNull); // a UI poll settles lazily
        async.elapse(const Duration(seconds: 1));
        expect(player.processingState, ProcessingState.ready);
        expect(states.last, ProcessingState.ready);
      });
    });

    test('a late playing report right after pause is ignored (S5)', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      clock = clock.add(const Duration(seconds: 3));
      await player.pause();
      transport.emit(const RemoteStateChanged(RemotePlayState.playing));
      await Future<void>.delayed(_tick);
      expect(player.playing, isFalse);
      clock = clock.add(const Duration(seconds: 2));
      transport.emit(const RemoteStateChanged(RemotePlayState.playing));
      await Future<void>.delayed(_tick);
      expect(player.playing, isTrue, reason: 'outside the window: the truth');
    });

    test('a stale high position right after an advance is ignored', () async {
      final player = build();
      await player.setAudioSources([_song('a'), _song('b')]);
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      clock = clock.add(const Duration(seconds: 3));
      transport.emit(RemoteAdvanced(transport.next!.token));
      transport.emit(const RemotePositionChanged(Duration(seconds: 178)));
      await Future<void>.delayed(_tick);
      expect(player.position, Duration.zero);
      expect(player.processingState, ProcessingState.ready);
      clock = clock.add(const Duration(seconds: 2));
      transport.emit(const RemotePositionChanged(Duration(seconds: 2)));
      await Future<void>.delayed(_tick);
      expect(player.position, const Duration(seconds: 2));
    });

    test('freezes on pause and while the renderer buffers', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      clock = clock.add(const Duration(seconds: 2));
      transport.emit(const RemotePositionChanged(Duration(seconds: 1)));
      await Future<void>.delayed(_tick);
      clock = clock.add(const Duration(seconds: 3));
      await player.pause();
      await Future<void>.delayed(_tick);
      clock = clock.add(const Duration(seconds: 4));
      expect(player.position, const Duration(seconds: 4));
      transport.emit(const RemoteStateChanged(RemotePlayState.playing));
      await Future<void>.delayed(_tick);
      expect(player.playing, isTrue);
      transport.emit(const RemoteStateChanged(RemotePlayState.transitioning));
      await Future<void>.delayed(_tick);
      expect(player.processingState, ProcessingState.buffering);
      clock = clock.add(const Duration(seconds: 4));
      expect(player.position, const Duration(seconds: 4));
      transport.emit(const RemoteStateChanged(RemotePlayState.paused));
      await Future<void>.delayed(_tick);
      expect(player.playing, isFalse);
      expect(player.processingState, ProcessingState.ready);
    });

    test('a seek moves back and is sent to a loaded renderer', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      clock = clock.add(const Duration(seconds: 50));
      final reasons = <PositionDiscontinuityReason>[];
      player.positionDiscontinuityStream.listen((d) => reasons.add(d.reason));
      await player.seek(const Duration(seconds: 10));
      await Future<void>.delayed(_tick);
      expect(player.position, const Duration(seconds: 10));
      expect(transport.seeks, [const Duration(seconds: 10)]);
      expect(reasons, [PositionDiscontinuityReason.seek]);
    });
  });

  group('capabilities', () {
    test('seek follows the current track being ranged', () async {
      nonRanged = {'b'};
      final player = build();
      expect(player.capabilities.seek, isFalse, reason: 'nothing to seek');
      await player.setAudioSources([_song('a'), _song('b')]);
      expect(player.capabilities.seek, isTrue);
      await player.seek(null, index: 1);
      expect(player.capabilities.seek, isFalse);
      await Future<void>.delayed(_tick);
      transport.calls.clear();
      await player.seek(const Duration(seconds: 5)); // refused
      await Future<void>.delayed(_tick);
      expect(player.position, Duration.zero);
      expect(transport.calls, isEmpty);
    });

    test(
      'the device decides the rest; crossfade, RG, EQ and speed are off',
      () {
        final player = build(
          capabilities: const CastCapabilities(gapless: true),
        );
        final caps = player.capabilities;
        expect(
          (
            caps.seek,
            caps.gapless,
            caps.volume,
            caps.crossfade,
            caps.replayGain,
            caps.eq,
            caps.speed,
          ),
          (false, true, false, false, false, false, false),
        );
      },
    );

    test('local players are local and not remote', () {
      final player = LocalNavisPlayer(activateAudioSession: (_) async => true);
      addTearDown(player.dispose);
      expect(player.isRemote, isFalse);
      expect(player.capabilities.eq, isTrue);
    });

    test('EQ, ReplayGain, speed and pitch are refused without I/O', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      await Future<void>.delayed(_tick);
      transport.calls.clear();
      await player.setSpeed(1.5);
      await player.setPitch(1.2);
      await player.setReplayGainLevels(bySource: {});
      await player.setReplayGainBoost(currentDb: 3);
      final state = await player.getEqualizerState();
      expect(player.speed, 1.0);
      expect(player.pitch, 1.0);
      expect(state.enabled, isFalse);
      expect(transport.calls, isEmpty);
    });
  });

  group('control never waits on the renderer', () {
    test(
      'playlist ops away from current/next and setVolume do no I/O',
      () async {
        final player = build();
        await player.setAudioSources([
          for (final n in 'abcd'.split('')) _song(n),
        ]);
        await Future<void>.delayed(_tick);
        transport.calls.clear();
        await player.addAudioSources([_song('e')]);
        await player.insertAudioSources(4, [_song('f')]);
        await player.moveAudioSource(4, 5);
        await player.removeAudioSourceRange(4, 6);
        await player.setVolume(0.3);
        await player.setShuffleModeEnabled(true);
        await Future<void>.delayed(_tick);
        expect(player.volume, 0.3);
        expect(transport.calls, isEmpty);
      },
    );

    test(
      'every control call returns in under 50 ms with a hung transport',
      () async {
        final player = build();
        transport.hung = true;
        final watch = Stopwatch()..start();
        await player.setAudioSources([
          for (final n in 'abc'.split('')) _song(n),
        ]);
        unawaited(player.play());
        await player.seek(const Duration(seconds: 3));
        await player.seek(null, index: 2);
        await player.insertAudioSources(3, [_song('d')]);
        await player.moveAudioSource(0, 1);
        await player.setLoopMode(LoopMode.all);
        await player.setVolume(0.5);
        await player.pause();
        await player.stop();
        watch.stop();
        expect(watch.elapsedMilliseconds, lessThan(50));
        expect(player.playing, isFalse);
      },
    );

    test(
      'a call that hangs is cut off after the cap and the lane moves on',
      () async {
        final player = build(callTimeout: const Duration(milliseconds: 40));
        await player.setAudioSources([_song('a')]);
        await Future<void>.delayed(_tick);
        transport.hung = true;
        unawaited(player.play());
        await Future<void>.delayed(_tick);
        transport.hung = false;
        await player.pause();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(transport.calls, [
          'load',
          'play',
        ], reason: 'pause waits its turn');
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(transport.calls, ['load', 'play', 'pause']);
      },
    );

    test('a failing call does not break the lane', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      await Future<void>.delayed(_tick);
      transport.failNext = StateError('soap fault');
      unawaited(player.play());
      await player.pause();
      await Future<void>.delayed(_tick);
      expect(transport.calls, ['load', 'play', 'pause']);
    });
  });

  group('capabilities.seek is the one rule seek() follows', () {
    test('a device that cannot seek refuses it; seek(0) reloads', () async {
      final player = build(capabilities: const CastCapabilities());
      await player.setAudioSources([_song('a')]);
      await Future<void>.delayed(_tick);
      expect(player.capabilities.seek, isFalse);
      await player.seek(const Duration(seconds: 5));
      await Future<void>.delayed(_tick);
      expect(player.position, Duration.zero);
      expect(transport.seeks, isEmpty);
      await player.seek(Duration.zero);
      await Future<void>.delayed(_tick);
      expect(transport.loads, hasLength(2));
      expect(transport.seeks, isEmpty);
    });

    test('seek(0) on a non-ranged track reloads it at 0', () async {
      nonRanged = {'a'};
      final player = build();
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      await player.seek(Duration.zero);
      await Future<void>.delayed(_tick);
      expect(transport.loads, hasLength(2));
      expect(transport.loads.last.position, Duration.zero);
      expect(transport.loads.last.play, isTrue);
      expect(transport.seeks, isEmpty);
    });
  });

  group('after the renderer ended the queue', () {
    Future<RemoteNavisPlayer> ended() async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      transport.emit(const RemoteEnded());
      await Future<void>.delayed(_tick);
      expect(player.processingState, ProcessingState.completed);
      return player;
    }

    test('seek on the same index reloads the current entry (S3)', () async {
      final player = await ended();
      await player.seek(const Duration(seconds: 10));
      await Future<void>.delayed(_tick);
      expect(transport.loads, hasLength(2));
      expect(transport.loads.last.position, const Duration(seconds: 10));
      expect(transport.loads.last.play, isTrue);
      expect(player.processingState, isNot(ProcessingState.completed));
      expect(player.position, const Duration(seconds: 10));
    });

    test('play restarts the current entry from 0 (S3)', () async {
      final player = await ended();
      await player.play();
      await Future<void>.delayed(_tick);
      expect(transport.loads, hasLength(2));
      expect(transport.loads.last.position, Duration.zero);
      expect(transport.loads.last.play, isTrue);
      expect(player.processingState, isNot(ProcessingState.completed));
      expect(player.position, Duration.zero);
    });
  });

  group('review fixes', () {
    test(
      'an abandoned deck never runs a call that was only queued (S2)',
      () async {
        final player = build(callTimeout: const Duration(milliseconds: 40));
        transport.hung = true;
        await player.setAudioSources([
          _song('a'),
        ]); // load hangs, then times out
        unawaited(player.play());
        player.abandon();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(transport.calls, ['load']);
      },
    );

    test(
      'Advanced for a just-replaced next adopts it while queued (S4)',
      () async {
        final player = build();
        final a = _song('a');
        final b = _song('b');
        await player.setAudioSources([a, b]);
        unawaited(player.play());
        await Future<void>.delayed(_tick);
        final oldB = transport.next!;
        await player.insertAudioSources(1, [_song('x')]); // next is x now
        await Future<void>.delayed(_tick);
        expect(transport.next?.source, player.audioSources[1]);
        final reasons = <PositionDiscontinuityReason>[];
        player.positionDiscontinuityStream.listen((d) => reasons.add(d.reason));
        transport.emit(RemoteAdvanced(oldB.token));
        await Future<void>.delayed(_tick);
        expect(player.currentIndex, 2, reason: 'b, wherever it is queued');
        expect(identical(player.audioSources[2], b), isTrue);
        expect(reasons, [PositionDiscontinuityReason.autoAdvance]);
        expect(transport.setNexts.last, isNull, reason: 'x is no longer next');
        transport.emit(RemoteAdvanced(oldB.token)); // once per token
        await Future<void>.delayed(_tick);
        expect(player.currentIndex, 2);
        expect(reasons, hasLength(1));
      },
    );

    test(
      'Advanced for a replaced next that left the queue is dropped (S4)',
      () async {
        final player = build();
        await player.setAudioSources([_song('a'), _song('b'), _song('c')]);
        unawaited(player.play());
        await Future<void>.delayed(_tick);
        final oldB = transport.next!;
        await player.removeAudioSourceAt(1);
        await Future<void>.delayed(_tick);
        transport.emit(RemoteAdvanced(oldB.token));
        await Future<void>.delayed(_tick);
        expect(player.currentIndex, 0);
      },
    );

    test(
      'a refused remove of the current item leaves the queue alone (S6)',
      () async {
        final player = build();
        await player.setAudioSources([_song('a'), _song('b'), _song('c')]);
        await Future<void>.delayed(_tick);
        final before = List.of(player.audioSources);
        transport.calls.clear();
        failMapping = true;
        await expectLater(
          player.removeAudioSourceAt(0),
          throwsA(isA<StateError>()),
        );
        await Future<void>.delayed(_tick);
        expect(player.audioSources, before);
        expect(player.currentIndex, 0);
        expect(player.processingState, ProcessingState.ready);
        expect(transport.calls, isEmpty);
      },
    );

    test('a refused insert into an empty queue leaves it empty (S6)', () async {
      final player = build();
      failMapping = true;
      await expectLater(
        player.insertAudioSources(0, [_song('a'), _song('b')]),
        throwsA(isA<StateError>()),
      );
      expect(player.audioSources, isEmpty);
      expect(player.sequence, isEmpty);
      expect(player.currentIndex, isNull);
      expect(player.processingState, ProcessingState.idle);
    });

    test('a move out of range throws and drops nothing (S6)', () async {
      final player = build();
      await player.setAudioSources([_song('a'), _song('b'), _song('c')]);
      final before = List.of(player.audioSources);
      await expectLater(
        player.moveAudioSource(0, 5),
        throwsA(isA<RangeError>()),
      );
      await expectLater(
        player.moveAudioSource(7, 0),
        throwsA(isA<RangeError>()),
      );
      expect(player.audioSources, before);
      expect(player.currentIndex, 0);
    });

    test(
      'events after stop() are ignored until the renderer is loaded again',
      () async {
        final player = build();
        await player.setAudioSources([_song('a'), _song('b')]);
        unawaited(player.play());
        await Future<void>.delayed(_tick);
        final next = transport.next!;
        await player.stop();
        await Future<void>.delayed(_tick);
        clock = clock.add(const Duration(seconds: 5));
        transport.emit(RemoteAdvanced(next.token));
        transport.emit(const RemotePositionChanged(Duration(seconds: 50)));
        transport.emit(const RemoteStateChanged(RemotePlayState.playing));
        await Future<void>.delayed(_tick);
        expect(player.currentIndex, 0);
        expect(player.position, Duration.zero);
        expect(player.playing, isFalse);
        expect(player.processingState, ProcessingState.idle);
      },
    );
  });

  group('decision 9: the abandoned deck only detaches', () {
    test('dispose never stops or disposes the renderer', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      transport.calls.clear();
      await player.dispose();
      await player.dispose();
      transport.emit(const RemoteEnded()); // detached: ignored, no throw
      await Future<void>.delayed(_tick);
      expect(transport.calls, isEmpty);
    });

    test('after abandon, control calls update Dart state only', () async {
      final player = build();
      await player.setAudioSources([_song('a'), _song('b')]);
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      transport.calls.clear();
      player.abandon();
      await player.pause();
      await player.setVolume(0);
      await player.seek(const Duration(seconds: 2));
      await player.stop();
      await Future<void>.delayed(_tick);
      expect(player.playing, isFalse);
      expect(transport.calls, isEmpty);
      transport.emit(RemoteAdvanced(transport.next!.token));
      await Future<void>.delayed(_tick);
      expect(player.currentIndex, 0, reason: 'a detached deck ignores events');
    });
  });

  group('speed (C7)', () {
    const rateCaps = CastCapabilities(seek: true, speed: true);

    Future<RemoteNavisPlayer> playing(FakeRateTransport t) async {
      transport = t;
      final player = build(capabilities: rateCaps);
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      await Future<void>.delayed(_tick);
      clock = clock.add(const Duration(seconds: 4)); // the window ends
      expect(player.processingState, ProcessingState.ready);
      return player;
    }

    test('1.5x sends one rate and the position runs 1.5x', () async {
      final t = FakeRateTransport();
      final player = await playing(t);
      expect(player.capabilities.speed, isTrue);
      await player.setSpeed(1.5);
      await Future<void>.delayed(_tick);
      expect(t.rates, [1.5]);
      expect(player.speed, 1.5);
      clock = clock.add(const Duration(seconds: 10));
      expect(player.position, const Duration(seconds: 15));
    });

    test('a rate change mid-play re-anchors: no jump', () async {
      final t = FakeRateTransport();
      final player = await playing(t);
      clock = clock.add(const Duration(seconds: 6));
      final before = player.position;
      await player.setSpeed(1.5);
      expect(player.position, before);
      clock = clock.add(const Duration(seconds: 2));
      expect(player.position, before + const Duration(seconds: 3));
      await player.setSpeed(1);
      expect(player.position, before + const Duration(seconds: 3));
    });

    test('paused does not drift; seek at 1.5x resets the anchor', () async {
      final t = FakeRateTransport();
      final player = await playing(t);
      await player.setSpeed(1.5);
      await player.pause();
      final at = player.position;
      clock = clock.add(const Duration(seconds: 10));
      expect(player.position, at);
      await player.seek(const Duration(seconds: 100));
      await player.play();
      await Future<void>.delayed(_tick);
      clock = clock.add(const Duration(seconds: 4));
      expect(player.position, const Duration(seconds: 100)); // window ends
      clock = clock.add(const Duration(seconds: 2));
      expect(player.position, const Duration(seconds: 103));
    });

    test('a renderer position report overrides the extrapolation', () async {
      final t = FakeRateTransport();
      final player = await playing(t);
      await player.setSpeed(1.5);
      await Future<void>.delayed(_tick);
      clock = clock.add(const Duration(seconds: 10));
      transport.emit(const RemotePositionChanged(Duration(seconds: 40)));
      await Future<void>.delayed(_tick);
      expect(player.position, const Duration(seconds: 40));
      clock = clock.add(const Duration(seconds: 2));
      expect(player.position, const Duration(seconds: 43));
    });

    test('a transport without RemoteRateControl never gets speed', () async {
      final player = build(capabilities: rateCaps);
      expect(player.capabilities.speed, isFalse);
      await player.setAudioSources([_song('a')]);
      await player.setSpeed(1.5);
      await Future<void>.delayed(_tick);
      expect(player.speed, 1);
      expect(transport.calls, isNot(contains('setSpeed')));
    });

    test('a device without the speed capability reports none', () async {
      transport = FakeRateTransport();
      final player = build();
      await player.setSpeed(1.5);
      expect(player.capabilities.speed, isFalse);
      expect((transport as FakeRateTransport).rates, isEmpty);
      expect(player.speed, 1);
    });

    test('a refusal reports 1x, drops the capability, no jump', () async {
      final t = FakeRateTransport();
      final player = await playing(t);
      await player.setSpeed(1.5);
      clock = clock.add(const Duration(seconds: 4));
      final before = player.position;
      t.emit(const RemoteRateChanged(1));
      await Future<void>.delayed(_tick);
      expect(player.speed, 1);
      expect(player.capabilities.speed, isFalse);
      expect(player.position, before);
      clock = clock.add(const Duration(seconds: 2));
      expect(player.position, before + const Duration(seconds: 2));
    });
  });

  group('speed clamp and refusal (C7 fix)', () {
    const rateCaps = CastCapabilities(seek: true, speed: true);

    test(
      '3x is clamped to 2x, 0.2x to 0.5x; position runs at the clamp',
      () async {
        final t = FakeRateTransport();
        transport = t;
        final player = build(capabilities: rateCaps);
        await player.setAudioSources([_song('a')]);
        unawaited(player.play());
        await Future<void>.delayed(_tick);
        clock = clock.add(const Duration(seconds: 4));
        await player.setSpeed(3);
        await Future<void>.delayed(_tick);
        expect(t.rates, [2.0]);
        expect(player.speed, 2.0);
        final at = player.position;
        clock = clock.add(const Duration(seconds: 10));
        expect(player.position, at + const Duration(seconds: 20));
        await player.setSpeed(0.2);
        expect(player.speed, 0.5);
        expect(t.rates, [2.0, 0.5]);
      },
    );

    test('a refusal at 1x drops the capability and emits an event', () async {
      final t = FakeRateTransport();
      transport = t;
      final player = build(capabilities: rateCaps);
      await player.setAudioSources([_song('a')]);
      final events = <PlaybackEvent>[];
      player.playbackEventStream.listen(events.add);
      t.emit(const RemoteRateChanged(1));
      await Future<void>.delayed(_tick);
      expect(player.capabilities.speed, isFalse);
      expect(events, isNotEmpty);
      await player.setSpeed(1.5);
      expect(player.speed, 1);
      expect(t.rates, isEmpty);
    });

    test(
      'a refusal before anything is loaded still drops the capability',
      () async {
        final t = FakeRateTransport();
        transport = t;
        final player = build(capabilities: rateCaps);
        t.emit(const RemoteRateChanged(1));
        await Future<void>.delayed(_tick);
        expect(player.capabilities.speed, isFalse);
      },
    );
  });

  group('icy titles', () {
    test('a relay title reaches icyMetadata and icyMetadataStream', () async {
      final titles = StreamController<String>.broadcast();
      addTearDown(titles.close);
      final player = build(icyTitles: titles.stream);
      final seen = <String?>[];
      player.icyMetadataStream.listen((m) => seen.add(m?.info?.title));
      titles.add('Song A');
      await Future<void>.delayed(_tick);
      expect(seen, ['Song A']);
      expect(player.icyMetadata?.info?.title, 'Song A');
    });

    test(
      'second station on the same remote deck starts with no title',
      () async {
        final titles = StreamController<String>.broadcast();
        addTearDown(titles.close);
        final player = build(icyTitles: titles.stream);
        await player.setAudioSources([
          AudioSource.uri(Uri.parse('https://x/a?id=a')),
          AudioSource.uri(Uri.parse('https://x/b?id=b')),
        ]);
        final seen = <String?>[];
        player.icyMetadataStream.listen((m) => seen.add(m?.info?.title));
        titles.add('Song A');
        await Future<void>.delayed(_tick);
        expect(player.icyMetadata, isNotNull);
        await player.seek(Duration.zero, index: 1);
        await Future<void>.delayed(_tick);
        expect(player.icyMetadata, isNull);
        expect(seen, ['Song A', null], reason: 'stream clears too');
      },
    );
  });
}

int _indexOf(RemoteEntry entry) =>
    // Fake sources are named by their id query; a..z map to 0..25.
    (entry.source as UriAudioSource).uri.queryParameters['id']!.codeUnitAt(0) -
    'a'.codeUnitAt(0);
