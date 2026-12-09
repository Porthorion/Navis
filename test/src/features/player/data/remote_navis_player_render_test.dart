import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/remote_navis_player.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

import 'fake_remote_transport.dart';

/// One call of the fake render engine; the test finishes or fails it.
class _Job {
  new(this.input, this.out, this.spec, this.sourceDuration);
  final String input;
  final File out;
  final RenderSpec spec;
  final Duration sourceDuration;
  final done = Completer<RenderedTrack>();
  bool cancelled = false;

  void finish(Duration duration) =>
      done.complete((file: out, duration: duration, sampleRate: 44100));
  void fail() => done.completeError(const RenderFailed('boom'));
}

/// A [RenderCache] that records every retain.
class _SpyCache extends RenderCache {
  new({required super.dir, required super.render, required super.freeBytes});
  final retains = <Set<String>>[];

  @override
  Future<void> retain(Set<String> keys) {
    retains.add(keys);
    return super.retain(keys);
  }
}

UriAudioSource _song(String id, {double? rg}) {
  final source = AudioSource.uri(
    Uri.parse('https://music.example.invalid/$id?id=$id'),
  );
  if (rg != null) source.replayGainDb = rg;
  return source;
}

const _min3 = Duration(minutes: 3);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeRemoteTransport transport;
  late DateTime clock;
  late Directory dir;
  late List<_Job> jobs;
  late Map<String, Duration> durations;
  late _SpyCache cache;
  Completer<void>? freeGate; // holds cache.job before it registers a job

  RemoteMedia map(AudioSource source) {
    final uri = (source as UriAudioSource).uri;
    final id = uri.queryParameters['id']!;
    return RemoteMedia(
      url: uri,
      mime: 'audio/mpeg',
      duration: id == 'radio' ? null : durations[id] ?? _min3,
      live: id == 'radio',
    );
  }

  RemoteNavisPlayer build({
    CastCapabilities capabilities = const CastCapabilities(
      seek: true,
      gapless: true,
      volume: true,
    ),
    Duration callTimeout = const Duration(milliseconds: 50),
    Duration renderDeadline = const Duration(seconds: 8),
    bool rendering = true,
  }) {
    final player = RemoteNavisPlayer(
      transport,
      map,
      capabilities: capabilities,
      callTimeout: callTimeout,
      renderDeadline: renderDeadline,
      render: rendering ? cache : null,
      now: () => clock,
    );
    addTearDown(player.dispose);
    return player;
  }

  /// Real async IO sits under the cache: wait for [ready] instead of one tick.
  Future<void> until(bool Function() ready) async {
    for (var i = 0; i < 400 && !ready(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(ready(), isTrue, reason: 'condition never held');
  }

  Future<void> settle() => Future<void>.delayed(
    const Duration(milliseconds: 30),
  ); // lets late work surface

  Future<RenderedTrack> fakeRender({
    required String input,
    required File out,
    required RenderSpec spec,
    required Duration sourceDuration,
    required Future<void> cancel,
  }) {
    final job = _Job(input, out, spec, sourceDuration);
    jobs.add(job);
    unawaited(
      cancel.then((_) {
        job.cancelled = true;
        if (!job.done.isCompleted) job.done.completeError(RenderCancelled());
      }),
    );
    return job.done.future;
  }

  setUp(() {
    transport = FakeRemoteTransport();
    clock = DateTime(2026, 12, 9);
    jobs = [];
    durations = {};
    final tmp = Platform.environment['TMPDIR'] ?? Directory.systemTemp.path;
    dir = Directory(tmp).createTempSync('deck_render_');
    freeGate = null;
    cache = _SpyCache(
      dir: dir,
      render: fakeRender,
      freeBytes: (_) async {
        await freeGate?.future;
        return null;
      },
    );
    addTearDown(() async {
      await cache.close();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
  });

  group('specs and jobs', () {
    test('an identity spec starts no job and loads at once', () async {
      final player = build();
      await player.setAudioSources([_song('a'), _song('b')]);
      await until(() => transport.loads.isNotEmpty);
      await settle();
      expect(jobs, isEmpty);
      expect(transport.loads.single.current.media.renderedFile, isNull);
      expect(player.capabilities.rendered, isFalse);
    });

    test('the spec reads source.replayGainDb with no push', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6)]);
      await until(() => jobs.isNotEmpty);
      expect(jobs.single.spec.rgDb, -6);
      expect(jobs.single.spec.eq, isNull);
      expect(jobs.single.spec.speed, 1);
    });

    test('a pushed level overrides the stamped one', () async {
      final a = _song('a', rg: -6);
      final player = build();
      await player.setReplayGainLevels(bySource: {a: -2});
      await player.setAudioSources([a]);
      await until(() => jobs.isNotEmpty);
      expect(jobs.single.spec.rgDb, -2);
    });

    test('a pushed equalizer reaches the spec', () async {
      final player = build();
      final eq = EqualizerConfigurationMessage(
        enabled: true,
        preampDb: 0,
        autoHeadroom: false,
        filters: const [],
      );
      await player.setEqualizer(eq);
      await player.setAudioSources([_song('a')]);
      await until(() => jobs.isNotEmpty);
      expect(jobs.single.spec.eq?.enabled, isTrue);
    });

    test('current and next jobs start together', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      await until(() => jobs.length == 2);
      expect(jobs.map((j) => j.spec.rgDb), [-6, -3]);
      expect(transport.loads, isEmpty, reason: 'nothing finished yet');
    });

    test('an equal-spec RG push makes no new token and no new job', () async {
      final a = _song('a', rg: -6);
      final b = _song('b', rg: -3);
      final player = build();
      await player.setAudioSources([a, b]);
      await until(() => jobs.length == 2);
      jobs[0].finish(_min3);
      await until(() => transport.loads.isNotEmpty);
      await player.setReplayGainLevels(bySource: {a: -6, b: -3});
      await settle();
      expect(jobs, hasLength(2));
      expect(transport.setNexts, isEmpty);
    });

    test(
      'a changed RG push for next re-renders it under a new token',
      () async {
        final a = _song('a', rg: -6);
        final b = _song('b', rg: -3);
        final player = build();
        await player.setAudioSources([a, b]);
        await until(() => jobs.length == 2);
        jobs[0].finish(_min3);
        await until(() => transport.loads.isNotEmpty);
        await player.setReplayGainLevels(bySource: {b: -1});
        await until(() => jobs.length == 3);
        expect(jobs[2].spec.rgDb, -1);
        await until(() => jobs[1].cancelled);
        expect(transport.loads.single.current.token, 1, reason: 'current kept');
      },
    );

    test('a track over the size cap or a station is never rendered', () async {
      durations['long'] = const Duration(hours: 5);
      final player = build();
      await player.setAudioSources([_song('long', rg: -6)]);
      await until(() => transport.loads.isNotEmpty);
      expect(jobs, isEmpty);
      expect(player.capabilities.rendered, isFalse);
      await player.setAudioSources([_song('radio', rg: -6)]);
      await until(() => transport.loads.length == 2);
      expect(jobs, isEmpty);
    });
  });

  group('wait and hand-over', () {
    test('buffers past the call cap until the rendered load lands, with no '
        'extrapolation', () async {
      final player = build(); // call cap 50 ms
      await player.setAudioSources([_song('a', rg: -6)]);
      unawaited(player.play());
      await until(() => jobs.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      clock = clock.add(const Duration(seconds: 10));
      expect(transport.loads, isEmpty);
      expect(player.processingState, ProcessingState.buffering);
      expect(player.position, Duration.zero);
      jobs.single.finish(const Duration(minutes: 3));
      await until(() => transport.loads.isNotEmpty);
      final load = transport.loads.single;
      expect(load.current.media.renderedFile, jobs.single.out);
      expect(load.current.token, 1, reason: 'swapped before hand-over');
      expect(load.play, isTrue);
      expect(player.capabilities.rendered, isTrue);
      expect(player.capabilities.replayGain, isTrue);
      expect(player.capabilities.eq, isTrue);
    });

    test('the deadline plays the passthrough and cancels the job', () async {
      final player = build(renderDeadline: const Duration(milliseconds: 60));
      await player.setAudioSources([_song('a', rg: -6)]);
      await until(() => transport.loads.isNotEmpty);
      expect(transport.loads.single.current.media.renderedFile, isNull);
      await until(() => jobs.single.cancelled);
      expect(player.capabilities.rendered, isFalse);
    });

    test(
      'next late: load without next, then setNext under a new token',
      () async {
        final player = build();
        await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
        await until(() => jobs.length == 2);
        jobs[0].finish(_min3);
        await until(() => transport.loads.isNotEmpty);
        expect(transport.loads.single.next, isNull);
        expect(transport.setNexts, isEmpty);
        jobs[1].finish(_min3);
        await until(() => transport.setNexts.isNotEmpty);
        final next = transport.setNexts.single!;
        expect(next.media.renderedFile, jobs[1].out);
        expect(next.token, isNot(2), reason: 'a new token for the upgrade');
      },
    );

    test('a next that is ready at load time goes with it', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      await until(() => jobs.length == 2);
      jobs[1].finish(_min3);
      await settle();
      jobs[0].finish(_min3);
      await until(() => transport.loads.isNotEmpty);
      expect(transport.loads.single.next?.media.renderedFile, jobs[1].out);
      expect(transport.setNexts, isEmpty);
    });

    test('next failed: it plays as passthrough', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      await until(() => jobs.length == 2);
      jobs[0].finish(_min3);
      await until(() => transport.loads.isNotEmpty);
      jobs[1].fail();
      await until(() => transport.setNexts.isNotEmpty);
      final next = transport.setNexts.single!;
      expect(next.media.renderedFile, isNull);
      expect(next.token, 2);
      expect(player.capabilities.rendered, isTrue, reason: 'current is');
    });

    test('a skip stops the old track; its Ended/Advanced during the wait '
        'change nothing', () async {
      final player = build();
      await player.setAudioSources([_song('a'), _song('b', rg: -6)]);
      unawaited(player.play());
      await until(() => transport.loads.isNotEmpty);
      final first = transport.loads.single;
      transport.calls.clear();
      await player.seek(null, index: 1);
      await until(() => jobs.isNotEmpty);
      await until(() => transport.calls.contains('stop'));
      transport.emit(const RemoteEnded());
      transport.emit(RemoteAdvanced(first.next?.token ?? 2));
      await settle();
      expect(player.currentIndex, 1);
      expect(player.processingState, ProcessingState.buffering);
      expect(transport.loads, hasLength(1), reason: 'still waiting');
    });

    test('a skip during a render cancels the old jobs; their load never '
        'reaches the transport', () async {
      final player = build();
      await player.setAudioSources([
        _song('a', rg: -6),
        _song('b', rg: -3),
        _song('c'),
      ]);
      unawaited(player.play());
      await until(() => jobs.length == 2);
      await player.seek(null, index: 2);
      await until(() => transport.loads.isNotEmpty);
      await until(() => jobs.every((j) => j.cancelled));
      await settle();
      expect(transport.loads, hasLength(1));
      expect(transport.loads.single.current.source, player.audioSources[2]);
    });

    test(
      'a hand-over queued behind a hung call is dropped by a newer skip',
      () async {
        final player = build();
        await player.setAudioSources([
          _song('a'),
          _song('b', rg: -6),
          _song('c'),
        ]);
        unawaited(player.play());
        await until(() => transport.loads.isNotEmpty);
        transport.hung = true; // the stop for the skip hangs up to the cap
        await player.seek(null, index: 1);
        await until(() => jobs.isNotEmpty);
        jobs.single.finish(_min3);
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await player.seek(null, index: 2); // before the hand-over ran
        transport.hung = false;
        await until(() => transport.loads.length >= 2);
        await settle();
        expect(transport.loads.map((l) => l.current.source), [
          player.audioSources[0],
          player.audioSources[2],
        ]);
      },
    );

    test('pause and seek during the wait apply at hand-over with the handed '
        "entry's rate", () async {
      final player = build();
      await player.setSpeed(1.25);
      await player.setAudioSources([_song('a')], preload: false);
      unawaited(player.play());
      await until(() => jobs.isNotEmpty);
      await player.seek(const Duration(seconds: 20));
      await player.pause();
      expect(transport.loads, isEmpty);
      jobs.single.finish(const Duration(seconds: 144)); // 180 s at 1.25
      await until(() => transport.loads.isNotEmpty);
      final load = transport.loads.single;
      expect(load.position, const Duration(seconds: 16));
      expect(load.play, isFalse);
      expect(player.duration, const Duration(seconds: 180));
      expect(player.speed, 1.25);
    });

    test('a seek on a rendered track is sent in renderer time', () async {
      final player = build();
      await player.setSpeed(1.25);
      await player.setAudioSources([_song('a')]);
      await until(() => jobs.isNotEmpty);
      jobs.single.finish(const Duration(seconds: 144));
      await until(() => transport.loads.isNotEmpty);
      await player.seek(const Duration(seconds: 20));
      await until(() => transport.seeks.isNotEmpty);
      expect(transport.seeks.single, const Duration(seconds: 16));
    });
  });

  group('speed routing and capabilities', () {
    test(
      'Cast: the spec speed is 1, setSpeed goes native, no re-render',
      () async {
        final t = FakeRateTransport();
        transport = t;
        final player = build(
          capabilities: const CastCapabilities(seek: true, speed: true),
        );
        await player.setAudioSources([_song('a', rg: -6)]);
        await until(() => jobs.isNotEmpty);
        await player.setSpeed(1.5);
        await settle();
        expect(t.rates, [1.5]);
        expect(jobs, hasLength(1));
        expect(jobs.single.spec.speed, 1);
      },
    );

    test('UPnP: the spec carries the speed and the capability is on while '
        'rendering', () async {
      final player = build();
      expect(player.capabilities.speed, isTrue);
      await player.setSpeed(1.25);
      await player.setAudioSources([_song('a')]);
      await until(() => jobs.isNotEmpty);
      expect(jobs.single.spec.speed, 1.25);
      expect(player.speed, 1, reason: 'published speed stays 1 until loaded');
    });

    test('without a cache nothing renders and every flag stays off', () async {
      final player = build(rendering: false);
      await player.setSpeed(1.25);
      await player.setAudioSources([_song('a', rg: -6)]);
      await until(() => transport.loads.isNotEmpty);
      final caps = player.capabilities;
      expect(
        (caps.speed, caps.replayGain, caps.eq, caps.rendered, caps.applyNow),
        (false, false, false, false, false),
      );
      expect(jobs, isEmpty);
    });

    test('rendered and applyNow follow the current track', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), _song('b')]);
      await until(() => jobs.isNotEmpty);
      jobs[0].finish(_min3);
      await until(() => transport.loads.isNotEmpty);
      expect(player.capabilities.rendered, isTrue);
      expect(player.capabilities.applyNow, isTrue);
      await player.seek(null, index: 1);
      expect(player.capabilities.rendered, isFalse);
      expect(player.capabilities.applyNow, isFalse);
    });

    test('Cast: applyNow stays off for a rendered track', () async {
      transport = FakeRateTransport();
      final player = build();
      await player.setAudioSources([_song('a', rg: -6)]);
      await until(() => jobs.isNotEmpty);
      jobs[0].finish(_min3);
      await until(() => transport.loads.isNotEmpty);
      expect(player.capabilities.rendered, isTrue);
      expect(player.capabilities.applyNow, isFalse);
    });
  });

  group('review fixes (BE-15 R1 C1)', () {
    test('a stale wait deadline never cuts the new wait short', () async {
      final player = build(renderDeadline: const Duration(milliseconds: 300));
      await player.setAudioSources([_song('a', rg: -6)]);
      unawaited(player.play());
      await until(() => jobs.isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await player.stop();
      await player.play(); // a second wait on the same render, own deadline
      // t=400: the first deadline (300) fired, the second ends at 450.
      await Future<void>.delayed(const Duration(milliseconds: 250));
      expect(jobs.single.cancelled, isFalse, reason: 'stale deadline acted');
      expect(transport.loads, isEmpty);
      await until(() => transport.loads.isNotEmpty);
      expect(transport.loads.single.current.media.renderedFile, isNull);
      await until(() => jobs.single.cancelled);
    });

    test('after abandon a render finishing makes no cache call', () async {
      final player = build();
      freeGate = Completer<void>();
      await player.setAudioSources([_song('a', rg: -6)]);
      await settle(); // cache.job is waiting on the free-space probe
      final before = cache.retains.length;
      player.abandon();
      freeGate!.complete();
      await settle();
      expect(cache.retains, hasLength(before), reason: 'retain after abandon');
    });

    test('after abandon a queue edit starts no render', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      await until(() => transport.loads.isNotEmpty);
      player.abandon();
      await player.addAudioSources([_song('b', rg: -6)]);
      await settle();
      expect(jobs, isEmpty);
    });

    test('an EQ push re-renders nothing for a station next', () async {
      final player = build();
      await player.setAudioSources([_song('a'), _song('radio')]);
      await until(() => transport.loads.isNotEmpty);
      await player.setEqualizer(
        EqualizerConfigurationMessage(
          enabled: true,
          preampDb: 0,
          autoHeadroom: false,
          filters: const [],
        ),
      );
      await settle();
      expect(transport.setNexts, isEmpty);
      expect(jobs, isEmpty);
    });

    test('stop during a wait: the finished render does not load', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6)]);
      unawaited(player.play());
      await until(() => jobs.isNotEmpty);
      await player.stop();
      jobs.single.finish(_min3);
      await settle();
      expect(transport.loads, isEmpty);
    });

    test('a pending next is withheld from the first load', () async {
      final player = build();
      await player.setAudioSources([_song('a'), _song('b', rg: -6)]);
      await until(() => transport.loads.isNotEmpty);
      expect(transport.loads.single.next, isNull);
    });

    test('a skip during the wait releases the busy window', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), _song('c')]);
      unawaited(player.play());
      await until(() => jobs.isNotEmpty);
      await player.seek(null, index: 1);
      await until(() => transport.loads.isNotEmpty);
      await settle();
      clock = clock.add(const Duration(seconds: 5));
      transport.emit(const RemotePositionChanged(Duration(seconds: 1)));
      expect(player.processingState, ProcessingState.ready);
    });

    test('renderer positions are source time; an advance takes the rate of '
        'the entry it lands on', () async {
      final player = build();
      await player.setSpeed(1.25);
      await player.setAudioSources([
        _song('a', rg: -6),
        _song('b', rg: -3),
        _song('c'),
      ]);
      await until(() => jobs.length == 2);
      jobs[0].finish(const Duration(seconds: 144));
      jobs[1].finish(const Duration(seconds: 144));
      await until(() => transport.loads.isNotEmpty);
      await settle();
      final next =
          transport.loads.single.next?.token ?? transport.setNexts.last!.token;
      await player.setSpeed(1); // the advance below must not read this
      await settle();
      transport.emit(RemoteAdvanced(next));
      await settle();
      expect(player.currentIndex, 1);
      expect(player.speed, 1.25, reason: 'b was rendered at 1.25');
      expect(player.duration, const Duration(seconds: 180));
      clock = clock.add(const Duration(seconds: 5));
      transport.emit(const RemotePositionChanged(Duration(seconds: 16)));
      await settle();
      expect(player.position, const Duration(seconds: 20));
    });

    test('an advance to a passthrough next resets the speed', () async {
      final player = build();
      await player.setSpeed(1.25);
      await player.setAudioSources([_song('a', rg: -6), _song('b')]);
      await until(() => jobs.isNotEmpty);
      await player.setSpeed(1); // next b becomes identity
      await settle();
      jobs[0].finish(const Duration(seconds: 144));
      await until(() => transport.loads.isNotEmpty);
      await settle();
      expect(player.speed, 1.25);
      final next = (transport.loads.single.next ?? transport.setNexts.last)!;
      transport.emit(RemoteAdvanced(next.token));
      await settle();
      expect(player.currentIndex, 1);
      expect(player.speed, 1);
    });

    // The upgrade of a pending next waits in the lane behind a hung call.
    Future<RemoteNavisPlayer> upgradeQueued() async {
      final player = build();
      await player.setAudioSources([_song('a'), _song('b', rg: -6)]);
      await until(() => transport.loads.isNotEmpty && jobs.isNotEmpty);
      transport.hung = true;
      await player.pause(); // holds the lane up to the call cap
      jobs.single.finish(_min3);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      return player;
    }

    test('a next upgrade queued behind a hung call dies with a skip', () async {
      final player = await upgradeQueued();
      await player.seek(null, index: 1); // gen changes before it runs
      transport.hung = false;
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(transport.setNexts, isEmpty);
    });

    test(
      'a next upgrade queued behind a hung call dies with a queue edit',
      () async {
        final player = await upgradeQueued();
        await player.insertAudioSources(1, [
          _song('c'),
        ]); // a new next, same gen
        transport.hung = false;
        await Future<void>.delayed(const Duration(milliseconds: 150));
        expect(transport.setNexts.map((e) => e?.source), [
          player.audioSources[1],
        ]);
      },
    );
  });
}
