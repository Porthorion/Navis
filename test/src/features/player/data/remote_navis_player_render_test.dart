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
      ranged: id != 'tc', // a transcoded stream cannot be sought
    );
  }

  RemoteNavisPlayer build({
    CastCapabilities capabilities = const CastCapabilities(
      seek: true,
      gapless: true,
      volume: true,
    ),
    Duration callTimeout = const Duration(milliseconds: 50),
    Duration? loadTimeout,
    Duration renderDeadline = const Duration(seconds: 8),
    bool rendering = true,
    void Function(int, RefusalKind, int)? onRetry,
  }) {
    final player = RemoteNavisPlayer(
      transport,
      map,
      capabilities: capabilities,
      callTimeout: callTimeout,
      loadTimeout: loadTimeout ?? callTimeout,
      renderDeadline: renderDeadline,
      render: rendering ? cache : null,
      onPassthroughRetry: onRetry,
      now: () => clock,
    );
    addTearDown(player.dispose);
    return player;
  }

  /// Real async IO sits under the cache (so fake async cannot drive these
  /// tests): wait for [ready] instead of one tick, for up to ~3 s so a loaded
  /// machine does not flake it.
  Future<void> until(bool Function() ready) async {
    for (var i = 0; i < 1500 && !ready(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(ready(), isTrue, reason: 'condition never held');
  }

  Future<void> settle() => Future<void>.delayed(
    const Duration(milliseconds: 30),
  ); // lets late work surface

  void finishJob(int i, Duration d) {
    if (!jobs[i].done.isCompleted) jobs[i].finish(d);
  }

  /// Jobs register after real async work, in no fixed order: find by song.
  Future<void> finishJobOf(String id, Duration d) async {
    int find() => jobs.indexWhere((j) => j.input.contains('id=$id'));
    await until(() => find() >= 0);
    finishJob(find(), d);
  }

  _Job jobOf(String id) => jobs.firstWhere((j) => j.input.contains('id=$id'));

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
      // Both jobs start through unawaited async paths, so their order is not part of the contract.
      expect(jobs.map((j) => j.spec.rgDb), unorderedEquals([-6, -3]));
      expect(transport.loads, isEmpty, reason: 'nothing finished yet');
    });

    test('an equal-spec RG push makes no new token and no new job', () async {
      final a = _song('a', rg: -6);
      final b = _song('b', rg: -3);
      final player = build();
      await player.setAudioSources([a, b]);
      await until(() => jobs.length == 2);
      await finishJobOf('a', _min3);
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
        await finishJobOf('a', _min3);
        await until(() => transport.loads.isNotEmpty);
        await player.setReplayGainLevels(bySource: {b: -1});
        await until(() => jobs.length == 3);
        expect(jobs[2].spec.rgDb, -1);
        await until(() => jobOf('b').cancelled);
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
        await finishJobOf('a', _min3);
        await until(() => transport.loads.isNotEmpty);
        expect(transport.loads.single.next, isNull);
        expect(transport.setNexts, isEmpty);
        await finishJobOf('b', _min3);
        await until(() => transport.setNexts.isNotEmpty);
        final next = transport.setNexts.single!;
        expect(next.media.renderedFile, jobOf('b').out);
        expect(next.token, isNot(2), reason: 'a new token for the upgrade');
      },
    );

    test('a next that is ready at load time goes with it', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      await until(() => jobs.length == 2);
      await finishJobOf('b', _min3);
      await settle();
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      expect(transport.loads.single.next?.media.renderedFile, jobOf('b').out);
      expect(transport.setNexts, isEmpty);
    });

    test('next failed: it plays as passthrough', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      await until(() => jobs.length == 2);
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      jobOf('b').fail();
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
      expect(player.capabilities.applyNow, isTrue, reason: 'b is passthrough');
    });

    test(
      'renderable while rendering; a live station is not applyNow',
      () async {
        final player = build();
        expect(player.capabilities.renderable, isTrue);
        await player.setAudioSources([_song('radio')]);
        await until(() => transport.loads.isNotEmpty);
        expect(player.capabilities.renderable, isTrue);
        expect(player.capabilities.applyNow, isFalse);
        expect(build(rendering: false).capabilities.renderable, isFalse);
      },
    );

    test('applyNow on an identity passthrough current, off after '
        'stopRendering', () async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      await until(() => transport.loads.isNotEmpty);
      expect(jobs, isEmpty);
      expect(player.capabilities.rendered, isFalse);
      expect(player.capabilities.applyNow, isTrue);
      player.stopRendering();
      expect(player.capabilities.renderable, isFalse);
      expect(player.capabilities.applyNow, isFalse);
    });

    test('Cast: applyNow and renderable on a passthrough current', () async {
      transport = FakeRateTransport();
      final player = build();
      await player.setAudioSources([_song('a')]);
      await until(() => transport.loads.isNotEmpty);
      expect(player.capabilities.renderable, isTrue);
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
      await finishJobOf('a', const Duration(seconds: 144));
      await finishJobOf('b', const Duration(seconds: 144));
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
      await finishJobOf('a', const Duration(seconds: 144));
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

  // -- BE-15 R1 C2 ---------------------------------------------------------

  EqualizerConfigurationMessage eqOn() => EqualizerConfigurationMessage(
    enabled: true,
    preampDb: 0,
    autoHeadroom: false,
    filters: const [],
  );

  group('a manual skip reuses the rendered next (BE-32 r10)', () {
    final b = _song('b', rg: -3);

    /// a playing and rendered, b rendered as the next; the renderer's
    /// calls are cleared so the skip's own are all that is left.
    Future<(RemoteNavisPlayer, File)> ready() async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), b]);
      unawaited(player.play());
      await until(() => jobs.length == 2);
      await finishJobOf('a', _min3);
      await finishJobOf('b', _min3);
      await until(() => transport.loads.isNotEmpty);
      await until(() => transport.setNexts.isNotEmpty);
      transport.calls.clear();
      return (player, jobOf('b').out);
    }

    test('r10-1 skip to an already rendered next: no stop, no new job, the '
        'rendered file loads', () async {
      final (player, bFile) = await ready();
      expect(transport.setNexts.last!.media.renderedFile, bFile);
      await player.seek(null, index: 1);
      await settle();
      expect(
        transport.calls,
        isNot(contains('stop')),
        reason: 'the renderer must not be stopped for a ready next',
      );
      expect(jobs, hasLength(2), reason: 'b must not be rendered again');
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, bFile);
    });

    test('r10-2 the reused entry has a fresh token and no trim', () async {
      final (player, bFile) = await ready();
      final oldNext = transport.setNexts.last!;
      await player.seek(null, index: 1);
      await until(() => transport.loads.length == 2);
      final cur = transport.loads.last.current;
      expect(cur.token, isNot(oldNext.token));
      expect(cur.media.renderedFile, bFile);
      expect(cur.media.headTrim, isNull);
      expect(player.duration, _min3);
      expect(player.currentIndex, 1);
      expect(transport.calls, isNot(contains('stop')));
    });

    test('r10-3 skip while the next is still rendering: one shared job, '
        'then its file loads', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), b]);
      unawaited(player.play());
      await until(() => jobs.length == 2);
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      await player.seek(null, index: 1);
      await settle();
      expect(jobs, hasLength(2), reason: 'b joins its running job');
      expect(transport.loads, hasLength(1), reason: 'waiting for b');
      await finishJobOf('b', _min3);
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, jobOf('b').out);
      expect(jobs, hasLength(2));
    });

    test('r10-4 skip to a next that never finishes: the deadline still '
        'plays the passthrough', () async {
      final player = build(renderDeadline: const Duration(milliseconds: 60));
      await player.setAudioSources([_song('a', rg: -6), b]);
      unawaited(player.play());
      await until(() => jobs.length == 2);
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      await player.seek(null, index: 1);
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, isNull);
      await until(() => jobOf('b').cancelled);
      expect(jobs, hasLength(2));
    });

    test('r10-5 a DSP push after the next rendered: the skip joins the new '
        'render, not the old file', () async {
      final (player, bFile) = await ready();
      await player.setReplayGainLevels(bySource: {b: -1});
      await until(() => jobs.length == 3);
      await player.seek(null, index: 1);
      await settle();
      expect(jobs, hasLength(3), reason: 'the new render is shared');
      finishJob(2, _min3);
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, jobs[2].out);
      expect(transport.loads.last.current.media.renderedFile, isNot(bFile));
    });

    test('r10-6 Apply now pending, then a skip to the next: Apply now ends, '
        'the next is reused', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), b]);
      unawaited(player.play());
      await until(() => jobs.length == 2);
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      await settle();
      await player.setSpeed(1.25); // b re-renders at 1.25
      await until(() => jobs.length == 3);
      final newB = jobs[2];
      finishJob(2, const Duration(seconds: 144));
      await until(() => transport.setNexts.isNotEmpty);
      var done = false;
      unawaited(player.applyProcessingNow().then((_) => done = true));
      await until(() => jobs.length == 4); // a at 1.25, never finished
      await settle();
      final before = jobs.length;
      transport.calls.clear();
      await player.seek(null, index: 1);
      await until(() => done);
      await settle();
      expect(jobs.length, before, reason: 'b is reused, nothing re-rendered');
      expect(transport.calls, isNot(contains('stop')));
      expect(player.currentIndex, 1);
      expect(transport.loads.last.current.media.renderedFile, newB.out);
    });

    test('r10-7 after stopRendering a skip presents a plain entry', () async {
      final (player, _) = await ready();
      player.stopRendering();
      await player.seek(null, index: 1);
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, isNull);
      expect(jobs, hasLength(2));
    });
  });

  group('stopRendering (D12)', () {
    test('new entries play untouched and the capabilities fall', () async {
      final player = build();
      var events = 0;
      player.playbackEventStream.listen((_) => events++);
      expect(player.capabilities.eq, isTrue);
      player.stopRendering();
      player.stopRendering(); // idempotent
      await settle();
      expect(events, 1);
      final c = player.capabilities;
      expect(
        (c.replayGain, c.eq, c.speed, c.applyNow),
        (false, false, false, false),
      );
      await player.setAudioSources([_song('a', rg: -6)]);
      await until(() => transport.loads.isNotEmpty);
      expect(jobs, isEmpty);
      expect(transport.loads.single.current.media.renderedFile, isNull);
      expect((await player.setEqualizer(eqOn())).enabled, isFalse);
    });
  });

  group('rate mapping (C2)', () {
    test('at 1.25 the renderer position is source time and extrapolates at '
        '1.25x', () async {
      final player = build();
      await player.setSpeed(1.25);
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      await until(() => jobs.isNotEmpty);
      finishJob(0, const Duration(seconds: 144)); // 180 s at 1.25
      await until(() => transport.loads.isNotEmpty);
      await settle();
      clock = clock.add(const Duration(seconds: 5));
      transport.emit(const RemotePositionChanged(Duration(seconds: 16)));
      await settle();
      expect(player.duration, const Duration(seconds: 180));
      expect(player.position, const Duration(seconds: 20));
      clock = clock.add(const Duration(seconds: 4));
      expect(player.position, const Duration(seconds: 25));
    });

    test('current rate 1, next 1.5: the advance re-anchors without a jump '
        'and takes the next rate', () async {
      final player = build();
      await player.setAudioSources([
        _song('a', rg: -6),
        _song('b', rg: -3),
        _song('c'),
      ]);
      unawaited(player.play());
      await until(() => jobs.length == 2);
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      await player.setSpeed(1.5); // next b re-rendered at 1.5
      await until(() => jobs.length == 3);
      finishJob(2, const Duration(seconds: 120));
      await until(() => transport.next?.media.renderedFile != null);
      await settle();
      final next = transport.next!;
      expect(next.media.duration, const Duration(seconds: 120));
      expect(player.speed, 1, reason: 'current is a 1x entry');
      clock = clock.add(const Duration(seconds: 7));
      transport.emit(RemoteAdvanced(next.token));
      await settle();
      expect(player.currentIndex, 1);
      expect(player.speed, 1.5);
      expect(player.duration, const Duration(seconds: 180));
      expect(player.position, Duration.zero);
      clock = clock.add(const Duration(seconds: 4));
      expect(player.position, const Duration(seconds: 6));
    });

    test('Cast: an advance keeps the native speed', () async {
      transport = FakeRateTransport();
      final player = build(
        capabilities: const CastCapabilities(seek: true, speed: true),
      );
      await player.setSpeed(1.5);
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      await until(() => jobs.length == 2);
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      await finishJobOf('b', _min3);
      await until(() => transport.next != null);
      transport.emit(RemoteAdvanced(transport.next!.token));
      await settle();
      expect(player.currentIndex, 1);
      expect(player.speed, 1.5);
    });

    test('an EQ change mid-track gives next a new token and leaves current '
        'alone', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      await until(() => jobs.length == 2);
      await finishJobOf('a', _min3);
      await finishJobOf('b', _min3);
      await until(() => transport.loads.isNotEmpty);
      await settle();
      final before = transport.next!;
      await player.setEqualizer(eqOn());
      await until(() => jobs.length == 3);
      expect(jobs[2].spec.eq?.enabled, isTrue);
      finishJob(2, _min3);
      await until(() => transport.next != null && transport.next != before);
      final after = transport.next!;
      expect(after.token, isNot(before.token));
      expect(transport.loads, hasLength(1), reason: 'current untouched');
      expect(transport.seeks, isEmpty);
    });

    test('a flip to the replaced next still counts', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      await until(() => jobs.length == 2);
      await finishJobOf('a', _min3);
      await finishJobOf('b', _min3);
      await until(() => transport.loads.isNotEmpty);
      await settle();
      final old = transport.next!;
      await player.setEqualizer(eqOn()); // new next pending, old replaced
      await until(() => jobs.length == 3);
      transport.emit(RemoteAdvanced(old.token));
      await settle();
      expect(player.currentIndex, 1);
    });
  });

  group('apply now (C2)', () {
    // a rendered at 1x and playing at 40 s; speed 1.25 pushed afterwards, so
    // next b renders (jobs[1]) and Apply now renders a at 1.25 (jobs[2]).
    // [callTimeout]: tests that queue work behind a hung call need the hang to
    // outlast real-time scheduling noise (the cache does real file IO, so
    // fake async cannot drive these).
    Future<RemoteNavisPlayer> rendered({
      bool paused = false,
      Duration callTimeout = const Duration(milliseconds: 50),
      CastCapabilities capabilities = const CastCapabilities(
        seek: true,
        gapless: true,
        volume: true,
      ),
    }) async {
      final player = build(
        callTimeout: callTimeout,
        capabilities: capabilities,
      );
      await player.setAudioSources([_song('a', rg: -6), _song('b')]);
      unawaited(player.play());
      await until(() => jobs.isNotEmpty);
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      await settle();
      clock = clock.add(const Duration(seconds: 5));
      transport.emit(const RemotePositionChanged(Duration(seconds: 40)));
      await settle();
      if (paused) await player.pause();
      await player.setSpeed(1.25);
      // Jobs register after real async work: b's must come before Apply's.
      await until(() => jobs.length == 2);
      return player;
    }

    test(
      'a gapless advance ends the Apply now render of the old track',
      () async {
        final player = await rendered();
        await finishJobOf('b', const Duration(seconds: 144));
        await until(() => transport.setNexts.isNotEmpty);
        var done = false;
        unawaited(player.applyProcessingNow().then((_) => done = true));
        await until(() => jobs.length == 3);
        transport.emit(RemoteAdvanced(transport.setNexts.last!.token));
        await until(() => jobs[2].cancelled);
        await until(() => done);
        expect(player.currentIndex, 1);
        expect(
          transport.loads,
          hasLength(1),
          reason: 'no restart of old track',
        );
      },
    );

    test('restarts the current track at the mapped position and rate, '
        'keeping the next job', () async {
      final player = await rendered();
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 3);
      expect(jobs[2].spec.speed, 1.25);
      expect(transport.loads, hasLength(1), reason: 'plays on while rendering');
      await settle();
      expect(jobOf('b').cancelled, isFalse, reason: 'next job retained');
      expect(jobs[2].cancelled, isFalse);
      expect(cache.retains.last, hasLength(3));
      finishJob(2, const Duration(seconds: 144));
      await until(() => transport.loads.length == 2);
      final load = transport.loads.last;
      expect(load.current.token, isNot(transport.loads.first.current.token));
      expect(load.current.media.renderedFile, jobs[2].out);
      expect(load.position, const Duration(seconds: 32)); // 40 s / 1.25
      expect(load.play, isTrue);
      expect(player.speed, 1.25);
      expect(player.duration, _min3);
    });

    Future<RemoteNavisPlayer> passthrough({bool paused = false}) async {
      final player = build();
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      await until(() => transport.loads.isNotEmpty);
      await settle();
      clock = clock.add(const Duration(seconds: 5));
      transport.emit(const RemotePositionChanged(Duration(seconds: 40)));
      await settle();
      if (paused) await player.pause();
      await player.setSpeed(1.25);
      return player;
    }

    test('from an identity passthrough current: renders with the new spec '
        'and restarts on the rendered file', () async {
      final player = await passthrough();
      expect(jobs, isEmpty);
      unawaited(player.applyProcessingNow());
      await until(() => jobs.isNotEmpty);
      expect(jobs.single.spec.speed, 1.25);
      expect(transport.loads, hasLength(1), reason: 'plays on while rendering');
      await finishJobOf('a', const Duration(seconds: 144));
      await until(() => transport.loads.length == 2);
      final load = transport.loads.last;
      expect(load.current.media.renderedFile, jobs.single.out);
      expect(load.position, const Duration(seconds: 32)); // 40 s / 1.25
      expect(load.play, isTrue);
    });

    test('1g Apply now during a slow load, then a skip: the skip is released '
        'at once with exactly one load, the restart never goes out and '
        'nothing is left applying', () async {
      transport.hung = true; // the first load of 'a' never answers
      final player = build(loadTimeout: const Duration(seconds: 30));
      await player.setAudioSources([_song('a'), _song('b')]);
      await until(() => transport.loads.length == 1);
      await player.setSpeed(1.25);
      var done = false;
      unawaited(player.applyProcessingNow().then((_) => done = true));
      // b's job and Apply's register in no fixed order.
      await until(() => jobs.length == 2);
      final applyJob = jobOf('a');
      expect(cache.retains.last, hasLength(2), reason: 'b and the restart');
      finishJob(jobs.indexOf(applyJob), const Duration(seconds: 144));
      await until(() => done);
      await settle();
      expect(transport.loads, hasLength(1), reason: 'queued behind the load');
      unawaited(player.seek(Duration.zero, index: 1));
      await finishJobOf('b', _min3); // the skip renders b at the new speed
      await until(() => transport.loads.length == 2);
      await settle();
      expect(transport.loads, hasLength(2));
      expect(
        transport.loads.map((l) => l.current.media.renderedFile),
        isNot(contains(applyJob.out)),
        reason: 'the Apply now restart is dropped',
      );
      expect(
        cache.retains.last,
        isNot(hasLength(greaterThan(1))),
        reason: 'the restart is let go (nothing applying)',
      );
      expect(player.currentIndex, 1);
    });

    test('1g2 two Apply nows during a slow load: no bump, so no release; both '
        'wait for the load (backstop), then only the newer restarts', () async {
      transport.hung = true;
      final player = build(loadTimeout: const Duration(milliseconds: 400));
      await player.setAudioSources([_song('a')]);
      await until(() => transport.loads.length == 1);
      await player.setSpeed(1.25);
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 1);
      finishJob(0, const Duration(seconds: 144));
      await settle();
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 2);
      finishJob(1, const Duration(seconds: 144));
      await settle();
      expect(transport.loads, hasLength(1), reason: 'both queued behind it');
      transport.hung = false;
      await until(() => transport.loads.length == 2); // after the backstop
      await settle();
      expect(transport.loads, hasLength(2), reason: 'the older one is a no-op');
      expect(transport.loads.last.current.media.renderedFile, jobs[1].out);
    });

    test('from a passthrough current: a paused deck stays paused', () async {
      final player = await passthrough(paused: true);
      unawaited(player.applyProcessingNow());
      await finishJobOf('a', const Duration(seconds: 144));
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.play, isFalse);
    });

    test(
      'from a passthrough with an identity new spec: restarts untouched',
      () async {
        final player = build();
        await player.setAudioSources([_song('a')]);
        unawaited(player.play());
        await until(() => transport.loads.isNotEmpty);
        await settle();
        unawaited(player.applyProcessingNow());
        await until(() => transport.loads.length == 2);
        expect(jobs, isEmpty);
        expect(transport.loads.last.current.media.renderedFile, isNull);
      },
    );

    test(
      'from a refusal-retry current (no render entry) does not throw',
      () async {
        final player = await rendered();
        final refused = transport.loads.single.current;
        transport.emit(RemoteLoadRefused(refused.token, RefusalKind.refused));
        await until(() => transport.loads.length == 2);
        expect(player.capabilities.applyNow, isTrue);
        unawaited(player.applyProcessingNow());
        await until(() => jobs.length == 3);
        finishJob(2, const Duration(seconds: 144));
        await until(() => transport.loads.length == 3);
        expect(transport.loads.last.current.media.renderedFile, isNotNull);
      },
    );

    test('from a deadline-fallback current does not throw', () async {
      final player = build(renderDeadline: const Duration(milliseconds: 100));
      await player.setSpeed(1.25);
      await player.setAudioSources([_song('a')]);
      unawaited(player.play());
      await until(() => transport.loads.isNotEmpty);
      expect(transport.loads.single.current.media.renderedFile, isNull);
      expect(player.capabilities.applyNow, isTrue);
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 2);
      jobs[1].finish(const Duration(seconds: 144));
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, jobs[1].out);
    });

    test('a paused deck stays paused', () async {
      final player = await rendered(paused: true);
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 3);
      finishJob(2, const Duration(seconds: 144));
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.play, isFalse);
      expect(player.playing, isFalse);
    });

    test('twice: the second request wins', () async {
      final player = await rendered();
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 3);
      await player.setSpeed(1.5);
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 5);
      // b's job and the newer Apply's register in no fixed order.
      final newer = jobs.lastWhere((j) => j.input.contains('id=a'));
      expect(newer.spec.speed, 1.5);
      await until(() => jobs[2].cancelled);
      finishJob(2, const Duration(seconds: 144));
      finishJob(jobs.indexOf(newer), const Duration(seconds: 120));
      await until(() => transport.loads.length == 2);
      await settle();
      expect(transport.loads, hasLength(2), reason: 'one restart only');
      expect(transport.loads.last.current.media.renderedFile, newer.out);
      expect(player.speed, 1.5);
    });

    test('the track ending first abandons the restart', () async {
      final player = await rendered();
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 3);
      transport.emit(const RemoteEnded());
      await settle();
      finishJob(2, const Duration(seconds: 144));
      await settle();
      expect(transport.loads, hasLength(1));
    });

    test('a stop abandons the restart, cancels its job and frees the '
        'caller', () async {
      final player = await rendered();
      var done = false;
      unawaited(player.applyProcessingNow().then((_) => done = true));
      await until(() => jobs.length == 3);
      await player.stop();
      await until(() => jobs[2].cancelled);
      await until(() => done);
      expect(transport.loads, hasLength(1));
    });

    test('a skip ends the restart: its job is cancelled and the caller is '
        'freed', () async {
      final player = await rendered();
      var done = false;
      unawaited(player.applyProcessingNow().then((_) => done = true));
      await until(() => jobs.length == 3);
      await player.seek(null, index: 1);
      await until(() => jobs[2].cancelled);
      await until(() => done);
    });

    test('a passthrough retry ends the restart too', () async {
      final player = await rendered();
      var done = false;
      unawaited(player.applyProcessingNow().then((_) => done = true));
      await until(() => jobs.length == 3);
      final refused = transport.loads.single.current;
      transport.emit(RemoteLoadRefused(refused.token, RefusalKind.refused));
      await until(() => jobs[2].cancelled);
      await until(() => done);
      await until(() => transport.loads.length == 2);
      await settle();
      expect(transport.loads, hasLength(2), reason: 'the retry only');
      expect(transport.loads.last.current.media.renderedFile, isNull);
    });

    test('after a stop, Apply now does nothing', () async {
      final player = await rendered();
      await player.stop();
      unawaited(player.applyProcessingNow());
      await settle();
      expect(jobs, hasLength(2), reason: 'no render for a stopped deck');
      if (jobs.length > 2) finishJob(2, const Duration(seconds: 144));
      await settle();
      expect(transport.loads, hasLength(1), reason: 'no second load');
    });

    test('a failed restart after a queued hand-over leaves the track '
        'loaded', () async {
      final player = await rendered(
        callTimeout: const Duration(milliseconds: 400),
      );
      transport.hung = true;
      await player.pause(); // holds the lane
      transport.emit(const RemoteEnded());
      await Future<void>.delayed(Duration.zero); // the event is delivered
      await player.play(); // finished: queues a load of the same generation
      transport.hung = false;
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 3);
      jobs[2].fail();
      await until(() => transport.loads.length == 2);
      expect(
        transport.loads.last.current.token,
        transport.loads.first.current.token,
      );
    });

    test('a next upgrade queued behind a hung call survives a restart '
        'request: the renderer still advances', () async {
      final player = await rendered(
        callTimeout: const Duration(milliseconds: 400),
      );
      transport.hung = true;
      await player.pause(); // holds the lane
      await until(() => jobs.length == 2); // next b renders at 1.25
      await finishJobOf(
        'b',
        const Duration(seconds: 144),
      ); // next b: setNext queued
      await settle();
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 3);
      transport.hung = false;
      transport.emit(const RemoteEnded()); // the restart is abandoned
      await until(() => transport.setNexts.any((e) => e != null));
      expect(transport.setNexts.last?.media.renderedFile, jobOf('b').out);
      finishJob(2, const Duration(seconds: 144));
      await settle();
      expect(transport.loads, hasLength(1));
    });

    test('a seek queued behind the restart converts with the rate of the '
        'entry then held', () async {
      final player = await rendered(
        callTimeout: const Duration(milliseconds: 400),
      );
      transport.hung = true;
      await player.pause(); // holds the lane
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 3);
      finishJob(2, const Duration(seconds: 144));
      await settle(); // the restart is queued behind the hung call
      await player.seek(const Duration(seconds: 100));
      transport.hung = false;
      await until(() => transport.loads.length == 2);
      await until(() => transport.seeks.isNotEmpty);
      expect(transport.loads.last.position, const Duration(seconds: 80));
      expect(transport.seeks.single, const Duration(seconds: 80));
      expect(player.position, const Duration(seconds: 100));
    });

    test('a plain load queued behind the restart hands the restarted entry, '
        'not the stale one', () async {
      final player = await rendered(
        callTimeout: const Duration(milliseconds: 400),
        capabilities: const CastCapabilities(gapless: true, volume: true),
      );
      transport.hung = true;
      await player.pause(); // holds the lane
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 3);
      finishJob(2, const Duration(seconds: 144));
      await settle();
      await player.seek(Duration.zero); // no seek: reloads, queued after
      transport.hung = false;
      await until(() => transport.loads.length == 3);
      final applied = transport.loads[1].current;
      expect(applied.media.renderedFile, jobs[2].out);
      expect(transport.loads.last.current.token, applied.token);
      expect(player.speed, 1.25);
    });

    test('a DSP push during the render does not abort the restart', () async {
      final player = await rendered();
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 3);
      await player.setEqualizer(eqOn());
      await settle();
      expect(jobs[2].cancelled, isFalse);
      finishJob(2, const Duration(seconds: 144));
      await until(() => transport.loads.length == 2);
    });

    test('the restart hands over the upgraded next', () async {
      final player = await rendered();
      await until(() => jobs.length == 2); // next b renders at 1.25
      finishJob(1, const Duration(seconds: 144));
      await until(() => transport.next?.media.renderedFile != null);
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 3);
      finishJob(2, const Duration(seconds: 144));
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.next?.media.renderedFile, jobOf('b').out);
    });

    test('an identity restart of a non-ranged track starts at zero', () async {
      final tc = _song('tc', rg: -6);
      final player = build();
      await player.setAudioSources([tc]);
      unawaited(player.play());
      await until(() => jobs.isNotEmpty);
      finishJob(0, _min3);
      await until(() => transport.loads.isNotEmpty);
      await settle();
      await player.seek(const Duration(seconds: 20));
      await player.setReplayGainLevels(bySource: {tc: 0}); // identity now
      await player.applyProcessingNow();
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, isNull);
      expect(transport.loads.last.position, Duration.zero);
      expect(player.position, Duration.zero);
    });

    test('a failed render leaves the track playing', () async {
      final player = await rendered();
      unawaited(player.applyProcessingNow());
      await until(() => jobs.length == 3);
      jobs[2].fail();
      await settle();
      expect(transport.loads, hasLength(1));
      expect(player.capabilities.rendered, isTrue);
    });

    test('is a no-op on a transport with a native rate (Cast)', () async {
      transport = FakeRateTransport();
      final player = build();
      await player.setAudioSources([_song('a')]);
      await until(() => transport.loads.isNotEmpty);
      await player.applyProcessingNow();
      await settle();
      expect(jobs, isEmpty);
      expect(transport.loads, hasLength(1));
    });
  });

  group('passthrough retry (C2)', () {
    Future<RemoteNavisPlayer> loadedRendered(
      List<(int, RefusalKind, int)> retries,
    ) async {
      final player = build(onRetry: (a, k, b) => retries.add((a, k, b)));
      await player.setSpeed(1.25);
      await player.setAudioSources([_song('a'), _song('b', rg: -6)]);
      unawaited(player.play());
      await finishJobOf('a', const Duration(seconds: 144));
      await until(() => transport.loads.isNotEmpty);
      await settle();
      return player;
    }

    test('a refused rendered current is reloaded as passthrough at the mapped '
        'position and rate 1', () async {
      final retries = <(int, RefusalKind, int)>[];
      final player = await loadedRendered(retries);
      await player.seek(const Duration(seconds: 20));
      final refused = transport.loads.single.current;
      expect(refused.media.renderedFile, isNotNull);
      transport.emit(RemoteLoadRefused(refused.token, RefusalKind.refused));
      await until(() => transport.loads.length == 2);
      final retry = transport.loads.last;
      expect(retry.current.media.renderedFile, isNull);
      expect(retry.current.token, isNot(refused.token));
      expect(retry.current.source, refused.source);
      expect(retry.current.media.duration, _min3);
      expect(retry.position, const Duration(seconds: 20));
      expect(retry.play, isTrue);
      expect(player.speed, 1);
      expect(player.duration, _min3);
      expect(player.capabilities.rendered, isFalse);
      expect(retries, [
        (refused.token, RefusalKind.refused, retry.current.token),
      ]);
    });

    test('a never-started rendered current is retried too, and a paused '
        'deck stays paused', () async {
      final retries = <(int, RefusalKind, int)>[];
      final player = await loadedRendered(retries);
      await player.pause();
      final refused = transport.loads.single.current;
      transport.emit(
        RemoteLoadRefused(refused.token, RefusalKind.neverStarted),
      );
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.play, isFalse);
      expect(retries.single.$2, RefusalKind.neverStarted);
    });

    test('a plain non-ranged media is retried from zero', () async {
      final player = build();
      await player.setSpeed(1.25);
      await player.setAudioSources([_song('tc', rg: -6)]);
      unawaited(player.play());
      await until(() => jobs.isNotEmpty);
      finishJob(0, const Duration(seconds: 144));
      await until(() => transport.loads.isNotEmpty);
      await settle();
      await player.seek(const Duration(seconds: 20));
      final refused = transport.loads.single.current;
      transport.emit(RemoteLoadRefused(refused.token, RefusalKind.refused));
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.position, Duration.zero);
      expect(player.position, Duration.zero);
    });

    test('the retry re-anchors the clock at the retry', () async {
      final player = await loadedRendered([]);
      clock = clock.add(const Duration(seconds: 5));
      expect(player.processingState, ProcessingState.ready); // startup over
      final events = <PlaybackEvent>[];
      final sub = player.playbackEventStream.listen(events.add);
      addTearDown(sub.cancel);
      clock = clock.add(const Duration(seconds: 10));
      final refused = transport.loads.single.current;
      transport.emit(RemoteLoadRefused(refused.token, RefusalKind.refused));
      await until(() => transport.loads.length == 2);
      // The first event is the retry's own, before the hand-over re-anchors.
      expect(events.first.updateTime, clock);
    });

    test('a throwing retry callback cannot skip the retry load', () async {
      final player = build(onRetry: (a, k, b) => throw StateError('boom'));
      await player.setSpeed(1.25);
      await player.setAudioSources([_song('a'), _song('b', rg: -6)]);
      unawaited(player.play());
      await finishJobOf('a', const Duration(seconds: 144));
      await until(() => transport.loads.isNotEmpty);
      await settle();
      final refused = transport.loads.single.current;
      transport.emit(RemoteLoadRefused(refused.token, RefusalKind.refused));
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, isNull);
    });

    test(
      'a refused passthrough retry skips, a stale token is ignored',
      () async {
        final retries = <(int, RefusalKind, int)>[];
        final player = await loadedRendered(retries);
        final refused = transport.loads.single.current;
        transport.emit(const RemoteLoadRefused(999, RefusalKind.refused));
        await settle();
        expect(transport.loads, hasLength(1));
        transport.emit(RemoteLoadRefused(refused.token, RefusalKind.refused));
        await until(() => transport.loads.length == 2);
        // the passthrough retry itself is refused: the song is skipped
        transport.emit(
          RemoteLoadRefused(
            transport.loads.last.current.token,
            RefusalKind.refused,
          ),
        );
        // and the old token is stale now
        transport.emit(RemoteLoadRefused(refused.token, RefusalKind.refused));
        await settle();
        expect(retries, hasLength(1));
        expect(player.currentIndex, 1, reason: 'skipped once, not twice');
      },
    );
  });

  group('deferred review fixes (C2)', () {
    test(
      'a plain load queued behind a hung call dies with a newer skip',
      () async {
        final player = build();
        await player.setAudioSources([_song('a'), _song('b'), _song('c')]);
        unawaited(player.play());
        await until(() => transport.loads.isNotEmpty);
        transport.hung = true; // holds the lane up to the call cap
        await player.pause();
        await player.seek(null, index: 1); // its load queues behind the pause
        await player.seek(null, index: 2); // newer: the first must not run
        transport.hung = false;
        await until(() => transport.loads.length >= 2);
        await settle();
        expect(transport.loads.map((l) => l.current.source), [
          player.audioSources[0],
          player.audioSources[2],
        ]);
      },
    );

    test(
      'a seek during the wait on a non-ranged track loads the WAV at it',
      () async {
        final player = build();
        await player.setAudioSources([_song('tc', rg: -6)]);
        unawaited(player.play());
        await until(() => jobs.isNotEmpty);
        await player.seek(const Duration(seconds: 20));
        expect(player.position, const Duration(seconds: 20));
        finishJob(0, _min3);
        await until(() => transport.loads.isNotEmpty);
        expect(transport.loads.single.current.media.renderedFile, isNotNull);
        expect(transport.loads.single.position, const Duration(seconds: 20));
      },
    );

    test('a non-ranged passthrough fallback starts at zero', () async {
      final player = build(renderDeadline: const Duration(milliseconds: 60));
      await player.setAudioSources([_song('tc', rg: -6)]);
      unawaited(player.play());
      await until(() => jobs.isNotEmpty);
      await player.seek(const Duration(seconds: 20));
      await until(() => transport.loads.isNotEmpty);
      expect(transport.loads.single.current.media.renderedFile, isNull);
      expect(transport.loads.single.position, Duration.zero);
      expect(player.position, Duration.zero);
    });

    test('a seek or cast hand-off onto a pending non-ranged track keeps its '
        'start position', () async {
      final player = build();
      await player.setAudioSources([_song('x'), _song('tc', rg: -6)]);
      unawaited(player.play());
      await until(() => transport.loads.isNotEmpty);
      await player.seek(const Duration(seconds: 20), index: 1);
      expect(player.position, const Duration(seconds: 20));
      await until(() => jobs.isNotEmpty); // the cache shares the next's job
      finishJob(0, _min3);
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, isNotNull);
      expect(transport.loads.last.position, const Duration(seconds: 20));
    });

    test('...but its passthrough fallback starts at zero', () async {
      final player = build();
      await player.setAudioSources([_song('x'), _song('tc', rg: -6)]);
      unawaited(player.play());
      await until(() => transport.loads.isNotEmpty);
      await player.seek(const Duration(seconds: 20), index: 1);
      await until(() => jobs.isNotEmpty);
      jobs[0].fail();
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, isNull);
      expect(transport.loads.last.position, Duration.zero);
      expect(player.position, Duration.zero);
    });

    test('a level pushed for an unqueued source is dropped by the next '
        'push', () async {
      final x = _song('x');
      final z = _song('z', rg: -6);
      final player = build();
      await player.setAudioSources([x]);
      await player.setReplayGainLevels(bySource: {z: -2});
      await player.setReplayGainLevels(bySource: {x: 0}); // z left no queue
      await player.insertAudioSources(1, [z]);
      await until(() => jobs.isNotEmpty);
      expect(jobs.single.spec.rgDb, -6);
    });

    test(
      'a new queue forgets the levels of sources it does not hold',
      () async {
        final x = _song('x');
        final z = _song('z', rg: -6);
        final player = build();
        await player.setReplayGainLevels(bySource: {z: -2});
        await player.setAudioSources([x]);
        await player.insertAudioSources(1, [z]);
        await until(() => jobs.isNotEmpty);
        expect(jobs.single.spec.rgDb, -6);
      },
    );

    test(
      'pushed levels of sources that left the queue are forgotten',
      () async {
        final a = _song('a', rg: -6);
        final player = build();
        await player.setAudioSources([_song('x'), a]);
        await until(() => transport.loads.isNotEmpty);
        await until(() => jobs.length == 1); // next a at its stamped -6
        await player.setReplayGainLevels(bySource: {a: -2});
        await until(() => jobs.length == 2);
        expect(jobs.last.spec.rgDb, -2);
        await player.removeAudioSourceAt(1); // a leaves the queue
        await player.insertAudioSources(1, [a]); // and comes back
        await until(() => jobs.length == 3);
        expect(jobs.last.spec.rgDb, -6, reason: 'the stale push is gone');
      },
    );
  });

  group('r11d: nothing rendered is presented after stopRendering', () {
    test('r11d-1 in-flight next render that lands after stopRendering is not '
        'set as next (the gate sequence)', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      unawaited(player.play());
      await until(() => jobs.length == 2);
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      final refused = transport.loads.single.current;
      expect(refused.media.renderedFile, isNotNull);
      expect(transport.loads.single.next, isNull, reason: 'b still rendering');
      // 3rd refusal: passthrough retry, then the controller's _onStarted
      // stores no_rendered and calls stopRendering.
      transport.emit(RemoteLoadRefused(refused.token, RefusalKind.refused));
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, isNull);
      player.stopRendering();
      expect(player.capabilities.renderable, isFalse);
      await finishJobOf('b', _min3); // the next's render lands afterwards
      await settle();
      final wavNexts = transport.setNexts
          .where((e) => e?.media.renderedFile != null)
          .toList();
      expect(
        wavNexts,
        isEmpty,
        reason: 'a rendered next was presented after stopRendering',
      );
      // The finished next still reaches the renderer, untouched.
      expect(transport.setNexts.last?.media.renderedFile, isNull);
      expect(transport.setNexts.last?.source, isNotNull);
    });

    test('r11d-2 a rendered next already handed over is replaced by its '
        'passthrough on stopRendering', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      unawaited(player.play());
      await until(() => jobs.length == 2);
      await finishJobOf('b', _min3);
      await settle();
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      expect(transport.loads.single.next?.media.renderedFile, isNotNull);
      player.stopRendering();
      await settle();
      expect(
        transport.setNexts,
        isNotEmpty,
        reason: 'the renderer still holds the rendered next',
      );
      expect(transport.setNexts.last?.media.renderedFile, isNull);
    });

    test('r11d-3 a current render that lands during the wait after '
        'stopRendering plays untouched', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6)]);
      unawaited(player.play());
      await until(() => jobs.length == 1);
      player.stopRendering();
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      expect(transport.loads.single.current.media.renderedFile, isNull);
    });

    test('r11d-4 an Apply now render in flight when stopRendering lands is '
        'not presented', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6)]);
      unawaited(player.play());
      await until(() => jobs.length == 1);
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      await settle();
      await player.setSpeed(1.25); // Apply now has something to render
      var done = false;
      unawaited(player.applyProcessingNow().then((_) => done = true));
      await until(() => jobs.length == 2);
      player.stopRendering();
      finishJob(1, _min3);
      await until(() => done);
      await settle();
      expect(transport.loads, hasLength(1), reason: 'no restart as a WAV');
    });

    test("r11d-5 the passthrough next does not carry the rendered next's "
        'rate', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      unawaited(player.play());
      await until(() => jobs.length == 2);
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      await player.setSpeed(1.5); // next b re-rendered at 1.5
      await until(() => jobs.length == 3);
      finishJob(2, const Duration(seconds: 120));
      await until(() => transport.next?.media.renderedFile != null);
      await settle();
      player.stopRendering();
      await until(() => transport.next?.media.renderedFile == null);
      transport.emit(RemoteAdvanced(transport.next!.token));
      await settle();
      expect(player.currentIndex, 1);
      expect(player.speed, 1, reason: 'the passthrough plays at 1x');
    });

    test('r11d-6 a retry load queued behind a hung call hands over the next '
        'as it is when it runs, not as it was when queued', () async {
      final player = build(callTimeout: const Duration(milliseconds: 300));
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      unawaited(player.play());
      await until(() => jobs.length == 2);
      await finishJobOf('b', _min3);
      await settle();
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      final refused = transport.loads.single.current;
      expect(transport.loads.single.next?.media.renderedFile, isNotNull);
      transport.hung = true;
      unawaited(player.pause()); // the lane is busy for callTimeout
      await settle();
      transport.emit(RemoteLoadRefused(refused.token, RefusalKind.refused));
      await Future<void>.delayed(Duration.zero);
      player.stopRendering(); // lands before the queued retry load runs
      transport.hung = false;
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, isNull);
      expect(
        transport.loads.last.next?.media.renderedFile,
        isNull,
        reason: 'a rendered next was presented after stopRendering',
      );
      expect(transport.loads.last.next, isNotNull);
    });

    test('r11d-7 an Apply now render in flight is cancelled and its caller '
        'released by stopRendering', () async {
      final player = build();
      await player.setAudioSources([_song('a', rg: -6)]);
      unawaited(player.play());
      await until(() => jobs.length == 1);
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      await settle();
      await player.setSpeed(1.25);
      var done = false;
      unawaited(player.applyProcessingNow().then((_) => done = true));
      await until(() => jobs.length == 2);
      player.stopRendering(); // the Apply now job is never finished
      await until(() => done);
      await until(() => jobs[1].cancelled);
      expect(transport.loads, hasLength(1), reason: 'no restart as a WAV');
    });

    test('r11d-8 a plain next queued by stopRendering does not resurrect a '
        'next a queue edit removed meanwhile', () async {
      final player = build(callTimeout: const Duration(milliseconds: 300));
      await player.setAudioSources([_song('a', rg: -6), _song('b', rg: -3)]);
      unawaited(player.play());
      await until(() => jobs.length == 2);
      await finishJobOf('b', _min3);
      await settle();
      await finishJobOf('a', _min3);
      await until(() => transport.loads.isNotEmpty);
      expect(transport.loads.single.next?.media.renderedFile, isNotNull);
      transport.hung = true;
      unawaited(player.pause()); // the lane is busy for callTimeout
      await settle();
      player.stopRendering(); // queues the plain setNext behind the hang
      await player.removeAudioSourceAt(1); // no gen bump, next is gone
      transport.hung = false;
      await settle();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(
        transport.setNexts.where((e) => e != null),
        isEmpty,
        reason: 'the removed next was set again',
      );
      expect(transport.next, isNull);
    });
  });
}
