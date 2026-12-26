import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart'
    as platform;

import 'fake_just_audio_platform.dart';

const _offset = Duration(seconds: 120);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeJustAudioPlatform native;

  setUp(() {
    native = FakeJustAudioPlatform();
    final previous = platform.JustAudioPlatform.instance;
    platform.JustAudioPlatform.instance = native;
    addTearDown(() => platform.JustAudioPlatform.instance = previous);
  });

  AudioPlayer newPlayer() {
    final player = AudioPlayer(activateAudioSession: (active) async => true);
    addTearDown(player.dispose);
    return player;
  }

  UriAudioSource offsetSource([Duration positionOffset = _offset]) =>
      AudioSource.uri(
        Uri.parse('https://music.example.invalid/rest/stream.view?id=1'),
        positionOffset: positionOffset,
      );

  UriAudioSource plainSource() =>
      AudioSource.uri(Uri.parse('https://music.example.invalid/rest/b.view'));

  UriAudioSource song(int i) => AudioSource.uri(
    Uri.parse('https://music.example.invalid/rest/$i.view'),
    tag: 'song-$i',
  );

  test('live radio can retain the default Android retry policy', () async {
    final player = newPlayer();
    await player.setAudioSource(
      AudioSource.uri(
        Uri.parse('https://radio.example.invalid/live'),
        options: const ProgressiveAudioSourceOptions(
          androidUseDefaultLoadErrorHandling: true,
        ),
      ),
    );
    final playlist =
        native.player.loads.last.audioSourceMessage
            as platform.ConcatenatingAudioSourceMessage;
    final source = playlist.children.single.toMap();
    expect(
      (source['options']
          as Map<Object?, Object?>)['androidUseDefaultLoadErrorHandling'],
      isTrue,
    );
  });

  group('header proxy routing (user agent set)', () {
    Future<Map<Object?, Object?>> loadedSource(
      Uri uri, {
      Map<String, String>? headers,
      String? userAgent,
    }) async {
      final player = AudioPlayer(
        userAgent: userAgent,
        activateAudioSession: (active) async => true,
      );
      addTearDown(player.dispose);
      await player.setAudioSource(AudioSource.uri(uri, headers: headers));
      final playlist =
          native.player.loads.last.audioSourceMessage
              as platform.ConcatenatingAudioSourceMessage;
      return playlist.children.single.toMap();
    }

    const agent = 'NavisTest/1.0';

    test('a content:// download is never routed through the proxy', () async {
      final source = await loadedSource(
        Uri.parse('content://tree/primary%3AMusic/document/a.opus'),
        userAgent: agent,
      );
      expect(source['uri'], 'content://tree/primary%3AMusic/document/a.opus');
    });

    test('file:// stays direct and http(s) is still proxied', () async {
      final file = await loadedSource(
        Uri.parse('file:///music/a.opus'),
        userAgent: agent,
      );
      expect(file['uri'], 'file:///music/a.opus');
      for (final url in [
        'https://music.example.invalid/a',
        'HTTP://x.invalid/a',
      ]) {
        final source = await loadedSource(Uri.parse(url), userAgent: agent);
        expect(source['uri'], startsWith('http://127.0.0.1:'), reason: url);
      }
    });

    test('http with headers and no user agent is still proxied', () async {
      final source = await loadedSource(
        Uri.parse('https://music.example.invalid/a'),
        headers: {'X-Test': '1'},
      );
      expect(source['uri'], startsWith('http://127.0.0.1:'));
    });

    test('content:// with headers and no user agent stays direct', () async {
      final source = await loadedSource(
        Uri.parse('content://tree/doc/a.opus'),
        headers: {'X-Test': '1'},
      );
      expect(source['uri'], 'content://tree/doc/a.opus');
    });
  });

  test('inbound position, buffered and duration gain the offset', () async {
    final player = newPlayer();
    await player.setAudioSource(offsetSource());
    native.player.emit(
      position: const Duration(seconds: 2),
      buffered: const Duration(seconds: 5),
      duration: const Duration(seconds: 60),
    );
    await pumpEventQueue();
    expect(
      player.playbackEvent.updatePosition,
      _offset + const Duration(seconds: 2),
    );
    expect(player.bufferedPosition, _offset + const Duration(seconds: 5));
    expect(player.duration, _offset + const Duration(seconds: 60));
    expect(player.position, _offset + const Duration(seconds: 2));
  });

  test('a later event without a duration keeps the translated one', () async {
    final player = newPlayer();
    await player.setAudioSource(offsetSource());
    native.player.emit(duration: const Duration(seconds: 60));
    await pumpEventQueue();
    native.player.emit(position: const Duration(seconds: 3));
    await pumpEventQueue();
    expect(player.duration, _offset + const Duration(seconds: 60));
  });

  for (final offset in [Duration.zero, const Duration(seconds: 12)]) {
    test('a zero platform duration is unknown, so the position keeps '
        'advancing: offset=$offset', () async {
      final player = newPlayer();
      await player.setAudioSource(offsetSource(offset));
      unawaited(player.play());
      await pumpEventQueue();
      // iOS reports 0 for an unknown-length (cut or chunked) transcode.
      native.player.emit(
        position: const Duration(milliseconds: 200),
        duration: Duration.zero,
        at: DateTime.now().subtract(const Duration(seconds: 2)),
      );
      await pumpEventQueue();
      expect(player.processingState, ProcessingState.ready);
      expect(player.playing, isTrue);
      expect(player.duration, isNull);
      expect(
        player.position,
        greaterThan(offset + const Duration(milliseconds: 1500)),
      );
    });
  }

  test(
    'the idle platform does not add the offset to the duration twice',
    () async {
      final player = newPlayer();
      await player.setAudioSource(offsetSource());
      native.player.emit(
        position: const Duration(seconds: 4),
        duration: const Duration(seconds: 60),
      );
      await pumpEventQueue();
      native.player.emit(
        position: const Duration(seconds: 4),
        state: platform.ProcessingStateMessage.idle,
      );
      await pumpEventQueue();
      expect(player.processingState, ProcessingState.idle);
      expect(player.duration, _offset + const Duration(seconds: 60));
      expect(
        player.playbackEvent.updatePosition,
        _offset + const Duration(seconds: 4),
      );
    },
  );

  test('seek sends the position relative to the offset stream', () async {
    final player = newPlayer();
    await player.setAudioSource(offsetSource());
    await player.seek(_offset + const Duration(seconds: 10));
    expect(native.player.seeks.single.position, const Duration(seconds: 10));
    expect(player.position, _offset + const Duration(seconds: 10));
    // Before the offset the linear stream can only restart at its own zero.
    await player.seek(const Duration(seconds: 30));
    expect(native.player.seeks.last.position, Duration.zero);
  });

  test('a null seek position still means the head of a live stream', () async {
    final player = newPlayer();
    await player.setAudioSource(offsetSource());
    await player.seek(null);
    expect(native.player.seeks.single.position, isNull);
  });

  test('the next item plays from its own zero after an auto-advance', () async {
    final player = newPlayer();
    await player.setAudioSources([offsetSource(), plainSource()]);
    native.player.emit(position: const Duration(seconds: 59), index: 0);
    await pumpEventQueue();
    expect(player.position, _offset + const Duration(seconds: 59));
    native.player.emit(
      position: const Duration(seconds: 1),
      duration: const Duration(seconds: 200),
      index: 1,
    );
    await pumpEventQueue();
    expect(player.currentIndex, 1);
    expect(player.playbackEvent.updatePosition, const Duration(seconds: 1));
    expect(player.duration, const Duration(seconds: 200));
    await player.seek(const Duration(seconds: 7), index: 1);
    expect(native.player.seeks.last.position, const Duration(seconds: 7));
  });

  test('initialPosition is sent relative to the initial offset item', () async {
    final player = newPlayer();
    await player.setAudioSources([
      offsetSource(),
    ], initialPosition: _offset + const Duration(seconds: 5));
    expect(
      native.player.loads.last.initialPosition,
      const Duration(seconds: 5),
    );
    await player.setAudioSources([offsetSource()], initialPosition: _offset);
    expect(native.player.loads.last.initialPosition, Duration.zero);
    await player.setAudioSources([
      offsetSource(),
    ], initialPosition: const Duration(seconds: 10));
    expect(native.player.loads.last.initialPosition, Duration.zero);
  });

  for (final knownDuration in [true, false]) {
    test(
      'a loop of an offset stream is an autoAdvance discontinuity from sparse '
      'events (duration known: $knownDuration)',
      () async {
        final player = newPlayer();
        await player.setAudioSource(offsetSource());
        await player.setLoopMode(LoopMode.one);
        unawaited(player.play());
        await pumpEventQueue();
        final discontinuities = <PositionDiscontinuity>[];
        final subscription = player.positionDiscontinuityStream.listen(
          discontinuities.add,
        );
        addTearDown(subscription.cancel);
        final duration = knownDuration ? const Duration(seconds: 60) : null;

        // ExoPlayer reports almost nothing during steady playback: one event
        // after the load, then one after the native loop.
        // (1 ms, not 0: an older stamp for the position play() already
        // stamped is deliberately ignored, see the I32d group.)
        native.player.emit(
          position: const Duration(milliseconds: 1),
          duration: duration,
          at: DateTime.now().subtract(const Duration(seconds: 60)),
        );
        await pumpEventQueue();
        native.player.emit(
          position: const Duration(milliseconds: 50),
          duration: duration,
        );
        await pumpEventQueue();

        expect(discontinuities.map((d) => d.reason), [
          PositionDiscontinuityReason.autoAdvance,
        ]);
      },
    );
  }

  for (final offset in [Duration.zero, _offset]) {
    for (final index in [1, 2]) {
      for (final knownDuration in [false, true]) {
        test('owned HTTP restart keeps one same-index loop event: '
            'offset=$offset, index=$index, known=$knownDuration', () async {
          final player = newPlayer();
          await player.setAudioSources([
            plainSource(),
            offsetSource(offset),
            offsetSource(offset),
          ], initialIndex: index);
          await player.setLoopMode(LoopMode.one);
          unawaited(player.play());
          await pumpEventQueue();
          final discontinuities = <PositionDiscontinuity>[];
          final subscription = player.positionDiscontinuityStream.listen(
            discontinuities.add,
          );
          addTearDown(subscription.cancel);
          final duration = knownDuration ? const Duration(seconds: 60) : null;
          // Android publishes the tail before its owned seek, without completed.
          native.player.emit(
            position: const Duration(seconds: 60),
            duration: duration,
            index: index,
          );
          await pumpEventQueue();
          native.player.emit(
            duration: duration,
            state: platform.ProcessingStateMessage.buffering,
          );
          await pumpEventQueue();
          native.player.emit(duration: duration);
          await pumpEventQueue();
          expect(player.loopMode, LoopMode.one);
          expect(player.currentIndex, index);
          expect(player.processingState, ProcessingState.ready);
          expect(discontinuities, hasLength(1));
          final event = discontinuities.single;
          expect(event.reason, PositionDiscontinuityReason.autoAdvance);
          expect(event.previousEvent.currentIndex, index);
          expect(event.event.currentIndex, index);
          expect(event.event.updatePosition, offset);
        });
      }
    }
  }

  test(
    'a position jump back on an offset stream mid-song is no loop',
    () async {
      final player = newPlayer();
      await player.setAudioSource(offsetSource());
      await player.setLoopMode(LoopMode.one);
      unawaited(player.play());
      await pumpEventQueue();
      final discontinuities = <PositionDiscontinuity>[];
      final subscription = player.positionDiscontinuityStream.listen(
        discontinuities.add,
      );
      addTearDown(subscription.cancel);
      native.player.emit(
        position: const Duration(seconds: 10),
        duration: const Duration(seconds: 60),
      );
      await pumpEventQueue();
      native.player.emit(
        position: const Duration(milliseconds: 50),
        duration: const Duration(seconds: 60),
      );
      await pumpEventQueue();
      expect(discontinuities, isEmpty);
    },
  );

  test(
    'an event with the old index during a queue edit keeps its own offset',
    () async {
      final player = newPlayer();
      await player.setAudioSource(offsetSource());
      native.player.emit(position: const Duration(seconds: 2));
      await pumpEventQueue();
      final gate = native.player.insertGate = Completer<void>();

      // The fill inserts songs before the current one at index 0: the Dart
      // sequence changes now, the platform's indices only once it applies it.
      final insert = player.insertAudioSource(0, plainSource());
      await pumpEventQueue();
      expect(
        (player.sequence.first as UriAudioSource).positionOffset,
        Duration.zero,
      );
      native.player.emit(
        position: const Duration(seconds: 3),
        buffered: const Duration(seconds: 6),
        duration: const Duration(seconds: 60),
        index: 0,
      );
      await pumpEventQueue();

      expect(
        player.playbackEvent.updatePosition,
        _offset + const Duration(seconds: 3),
      );
      expect(player.bufferedPosition, _offset + const Duration(seconds: 6));
      expect(player.duration, _offset + const Duration(seconds: 60));
      // The duration lands on the offset item, not the inserted one.
      expect(player.sequence[0].duration, isNull);
      expect(
        player.sequence[1].duration,
        _offset + const Duration(seconds: 60),
      );

      gate.complete();
      await insert;
      // After the edit the platform reports the shifted index.
      native.player.emit(position: const Duration(seconds: 4), index: 1);
      await pumpEventQueue();
      expect(
        player.playbackEvent.updatePosition,
        _offset + const Duration(seconds: 4),
      );
      expect(player.currentIndex, 1);
    },
  );

  // Android (ExoPlayer's timeline listener) and iOS (broadcastPlaybackEvent)
  // send the event of an edit before its method result, on the same thread;
  // the desktop adapter does the same. Anything sent earlier, and every local
  // play(), pause() and setSpeed(), still carries the old index.
  group('a playlist edit around the playing song', () {
    late AudioPlayer player;
    late List<String> advances;
    String? tagAt(int? index) =>
        player.sequence.elementAtOrNull(index ?? -1)?.tag as String?;

    /// Plays row [playing] of [rows] songs named by their first row.
    Future<void> start(int rows, int playing) async {
      player = newPlayer();
      await player.setAudioSources([
        for (var i = 0; i < rows; i++) song(i),
      ], initialIndex: playing);
      unawaited(player.play());
      native.player.emit(position: const Duration(seconds: 1), index: playing);
      await pumpEventQueue();
      advances = [];
      final subscription = player.positionDiscontinuityStream.listen(
        (d) => advances.add('${tagAt(d.event.currentIndex)}'),
      );
      addTearDown(subscription.cancel);
    }

    final edits = <(String, Future<void> Function(AudioPlayer), int)>[
      ('insert', (p) => p.insertAudioSources(0, [song(7), song(8)]), 4),
      ('remove', (p) => p.removeAudioSourceAt(0), 1),
      ('remove a range', (p) => p.removeAudioSourceRange(0, 2), 0),
      ('move', (p) => p.moveAudioSource(0, 3), 1),
      ('move the playing row', (p) => p.moveAudioSource(2, 0), 0),
    ];
    for (final (name, edit, row) in edits) {
      test('$name: no advance, whatever repeats the old row', () async {
        await start(4, 2);
        native.player.onEdit = (_) async {
          // Not applied yet: the platform reports the old row, and so do the
          // local events of a user who pauses, plays or changes the speed.
          native.player.emit(position: const Duration(seconds: 2));
          await pumpEventQueue();
          await player.pause();
          unawaited(player.play());
          await player.setSpeed(1.5);
          await pumpEventQueue();
          native.player.emit(position: const Duration(seconds: 3), index: row);
        };
        await edit(player);
        native.player.emit(position: const Duration(seconds: 4));
        await pumpEventQueue();
        expect(tagAt(player.currentIndex), 'song-2');
        expect(advances, isEmpty);
      });

      test('$name: a real advance during it is still one advance', () async {
        await start(4, 2);
        final next = name == 'move' ? 2 : row + 1;
        native.player.onEdit = (_) async =>
            native.player.emit(position: Duration.zero, index: next);
        await edit(player);
        final expected = tagAt(next);
        native.player.emit(position: const Duration(milliseconds: 200));
        await pumpEventQueue();
        expect(advances, [expected]);
      });
    }

    test('remove: the next song fails under the row the old one had', () async {
      await start(4, 2);
      final failed = <String?>[];
      final subscription = player.errorStream.listen(
        (error) => failed.add(tagAt(error.index)),
      );
      addTearDown(subscription.cancel);
      native.player.onEdit = (_) async => native.player.emit(
        index: 2,
        errorCode: 1,
        state: platform.ProcessingStateMessage.idle,
      );
      await player.removeAudioSourceAt(0);
      await pumpEventQueue();
      expect(failed, ['song-3']);
      expect(tagAt(player.currentIndex), 'song-3');
      expect(player.processingState, ProcessingState.idle);
    });

    test('removing the playing row is an advance at once', () async {
      await start(3, 1);
      native.player.onEdit = (_) async => native.player.emit(index: 1);
      await player.removeAudioSourceAt(1);
      await pumpEventQueue();
      expect(tagAt(player.currentIndex), 'song-2');
      expect(advances, ['song-2']);
    });
  });

  group('stale native position stamp (I32d)', () {
    final stale = DateTime.now().subtract(const Duration(seconds: 5));

    Future<AudioPlayer> playingAt(Duration position) async {
      final player = newPlayer();
      await player.setAudioSource(plainSource());
      native.player.emit(position: position, at: stale);
      await pumpEventQueue();
      unawaited(player.play());
      await player.playingStream.firstWhere((playing) => playing);
      return player;
    }

    test('an in-flight event with the same position and an older stamp '
        'does not rewind the stamp', () async {
      final player = await playingAt(Duration.zero);
      native.player.emit(
        position: Duration.zero,
        buffered: const Duration(seconds: 3),
        at: stale,
      );
      await pumpEventQueue();
      expect(player.position, lessThan(const Duration(milliseconds: 500)));
      expect(player.bufferedPosition, const Duration(seconds: 3));
    });

    test('a different position with an older stamp is taken as sent', () async {
      final player = await playingAt(Duration.zero);
      native.player.emit(position: const Duration(seconds: 3), at: stale);
      await pumpEventQueue();
      expect(player.playbackEvent.updateTime, stale);
      expect(player.position, greaterThan(const Duration(seconds: 7)));
    });

    test('an item change at the same position is taken as sent', () async {
      final player = newPlayer();
      await player.setAudioSources([plainSource(), plainSource()]);
      native.player.emit(position: Duration.zero, index: 0);
      await pumpEventQueue();
      native.player.emit(position: Duration.zero, index: 1, at: stale);
      await pumpEventQueue();
      expect(player.currentIndex, 1);
      expect(player.playbackEvent.updateTime, stale);
    });

    test('a newer stamp for the same position is taken as sent', () async {
      final player = await playingAt(Duration.zero);
      final later = DateTime.now().add(const Duration(seconds: 1));
      native.player.emit(position: Duration.zero, at: later);
      await pumpEventQueue();
      expect(player.playbackEvent.updateTime, later);
    });

    // I45 (#526): the iOS native observer re-stamps a drifted clock. The
    // event keeps the index and carries a newer stamp, so the guard above
    // must hand it over and the position must step back.
    test('a newer stamp with a lower position replaces the stamp and moves '
        'the position back', () async {
      final player = await playingAt(const Duration(seconds: 10));
      expect(
        player.position,
        greaterThanOrEqualTo(const Duration(seconds: 10)),
      );
      final restamp = DateTime.now();
      native.player.emit(position: const Duration(seconds: 4), at: restamp);
      await pumpEventQueue();
      expect(player.playbackEvent.updateTime, restamp);
      expect(player.position, lessThan(const Duration(seconds: 5)));
      expect(player.position, greaterThanOrEqualTo(const Duration(seconds: 4)));
    });
  });

  test('a zero offset leaves positions and seeks untouched', () async {
    final player = newPlayer();
    await player.setAudioSources([
      plainSource(),
    ], initialPosition: const Duration(seconds: 9));
    expect(
      native.player.loads.last.initialPosition,
      const Duration(seconds: 9),
    );
    native.player.emit(
      position: const Duration(seconds: 2),
      buffered: const Duration(seconds: 5),
      duration: const Duration(seconds: 60),
    );
    await pumpEventQueue();
    expect(player.playbackEvent.updatePosition, const Duration(seconds: 2));
    expect(player.bufferedPosition, const Duration(seconds: 5));
    expect(player.duration, const Duration(seconds: 60));
    await player.seek(const Duration(seconds: 30));
    expect(native.player.seeks.single.position, const Duration(seconds: 30));
  });
}
