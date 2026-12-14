import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/render/crossfade_transition.dart';
import 'package:navis/src/features/casting/data/render/pcm_wav.dart';
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/data/remote_navis_player.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

import 'fake_remote_transport.dart';

/// Counts the holds on every rendered file (net of releases).
class _HoldCache extends RenderCache {
  new({required super.dir, required super.render, required super.freeBytes});
  final held = <String, int>{};

  @override
  bool hold(File file) {
    final ok = super.hold(file);
    if (ok) held[file.path] = (held[file.path] ?? 0) + 1;
    return ok;
  }

  @override
  Future<void> release(File file) {
    held[file.path] = (held[file.path] ?? 0) - 1;
    return super.release(file);
  }
}

UriAudioSource _song(String id, {String? album}) => AudioSource.uri(
  Uri.parse('https://music.example.invalid/$id?id=$id'),
  tag: album == null
      ? null
      : MediaItem(id: id, title: id, extras: {'albumId': album}),
);

Duration _ms(int n) => Duration(milliseconds: n);

const _fade = Duration(seconds: 6);
const _spec = CrossfadeSpec(duration: _fade, type: 'normal');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeRemoteTransport transport;
  late DateTime clock;
  late Directory dir;
  late _HoldCache cache;
  late Map<String, Duration> durations;
  late Map<String, int> rates;
  late Map<String, Completer<void>> gates;
  late List<({RenderedTrack out, RenderedTrack incoming, Duration fade})> mixes;
  late Future<Uint8List?> Function() mixResult;
  late bool gapless;
  late bool confirmed;

  /// How long the fake renderer's readback takes to confirm a setNext (the
  /// real UPnP transport clears it on every setNext and reads back ~1 s
  /// later). Null: a renderer without readback, always confirmed.
  late Duration? confirmDelay;
  late List<Timer> confirmTimers;
  late List<bool> baked;
  late List<String> renderedIds;
  late List<(int, RefusalKind, int)> retries;
  var base = 0; // setNext calls before the test's own action

  RemoteMedia map(AudioSource source) {
    final uri = (source as UriAudioSource).uri;
    final id = uri.queryParameters['id']!;
    return RemoteMedia(
      url: uri,
      mime: 'audio/mpeg',
      duration: durations[id] ?? const Duration(minutes: 3),
    );
  }

  Future<RenderedTrack> fakeRender({
    required String input,
    required File out,
    required RenderSpec spec,
    required Duration sourceDuration,
    required Future<void> cancel,
  }) async {
    final id = RegExp(r'id=([^&]+)').firstMatch(input)!.group(1)!;
    renderedIds.add(id);
    await gates[id]?.future;
    return (
      file: out,
      duration: sourceDuration,
      sampleRate: rates[id] ?? 44100,
    );
  }

  RemoteNavisPlayer build({
    Duration nextRenderWait = const Duration(milliseconds: 100),
    Duration? lockTimeout,
    Duration lead = const Duration(seconds: 10),
    bool applyNow = false,
    bool nativeSpeed = false,
  }) {
    final player = RemoteNavisPlayer(
      transport,
      map,
      capabilities: CastCapabilities(
        seek: true,
        gapless: true,
        volume: true,
        applyNow: applyNow,
        speed: nativeSpeed,
      ),
      lockTimeout: lockTimeout,
      crossfadeLead: lead,
      onPassthroughRetry: (refused, kind, retry) =>
          retries.add((refused, kind, retry)),
      callTimeout: const Duration(milliseconds: 50),
      loadTimeout: const Duration(milliseconds: 50),
      render: cache,
      gaplessNow: () => gapless,
      readbackConfirmed: () => confirmed,
      mixer: (out, incoming, fade) async {
        mixes.add((out: out, incoming: incoming, fade: fade));
        return mixResult();
      },
      nextRenderWait: nextRenderWait,
      onBakedBoundary: baked.add,
      now: () => clock,
    );
    addTearDown(player.dispose);
    return player;
  }

  Future<void> until(bool Function() ready) async {
    for (var i = 0; i < 1500 && !ready(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    expect(ready(), isTrue, reason: 'condition never held');
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 30));

  /// Crossfade on, queue loaded and playing, current and next rendered.
  Future<RemoteNavisPlayer> start(
    List<AudioSource> sources, {
    int index = 0,
    LoopMode loop = LoopMode.off,
    CrossfadeSpec? spec = _spec,
    double speed = 1,
    Duration? lockTimeout,
    Duration lead = const Duration(seconds: 10),
    bool applyNow = false,
    bool nativeSpeed = false,
  }) async {
    final player = build(
      lockTimeout: lockTimeout,
      lead: lead,
      applyNow: applyNow,
      nativeSpeed: nativeSpeed,
    );
    await player.setCrossfade(spec);
    if (speed != 1) await player.setSpeed(speed);
    await player.setLoopMode(loop);
    await player.setAudioSources(sources, initialIndex: index);
    unawaited(player.play());
    await until(() => transport.loads.isNotEmpty);
    if (spec != null && (sources.length > 1 || loop != LoopMode.off)) {
      await until(() => transport.next?.media.renderedFile != null);
    }
    await settle();
    await until(() => confirmed); // the readback of the first next
    base = transport.setNexts.length;
    return player;
  }

  bool nextIs(String id) =>
      (transport.next?.source as UriAudioSource?)?.uri.toString().contains(
        'id=$id',
      ) ??
      false;

  List<RemoteEntry?> newNexts() => transport.setNexts.sublist(base);
  RemoteTail tailOf(RemoteEntry? e) => e!.media.tail!;
  int frames(Duration d, int rate) => (d.inMicroseconds * rate / 1e6).round();

  setUp(() {
    transport = FakeRemoteTransport();
    clock = DateTime(2026, 12, 13);
    durations = {};
    rates = {};
    gates = {};
    mixes = [];
    renderedIds = [];
    retries = [];
    baked = [];
    gapless = true;
    confirmed = true;
    confirmDelay = _ms(100);
    confirmTimers = [];
    transport.onSetNext = (_) {
      final delay = confirmDelay;
      if (delay == null) return;
      confirmed = false;
      confirmTimers.add(Timer(delay, () => confirmed = true));
    };
    addTearDown(() {
      for (final timer in confirmTimers) {
        timer.cancel();
      }
    });
    mixResult = () async => Uint8List(16);
    final tmp = Platform.environment['TMPDIR'] ?? Directory.systemTemp.path;
    dir = Directory(tmp).createTempSync('deck_xfade_');
    cache = _HoldCache(
      dir: dir,
      render: fakeRender,
      freeBytes: (_) async => null,
    );
    addTearDown(() async {
      await cache.close();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    addTearDown(() {
      for (final gate in gates.values) {
        if (!gate.isCompleted) gate.complete();
      }
    });
  });

  group('slot and gate', () {
    test('row 27: an identity spec is rendered and gets a tail slot', () async {
      await start([_song('a'), _song('b')]);
      expect(renderedIds, containsAll(['a', 'b']));
      final current = transport.loads.single.current;
      expect(current.media.renderedFile, isNotNull);
      final tail = tailOf(current);
      final l = frames(const Duration(minutes: 3), 44100);
      expect(tail.startFrame, l - frames(_fade, 44100));
      expect(tail.sampleRate, 44100);
      expect(tail.lockTimeout, const Duration(seconds: 5)); // min(5, lead-3)
    });

    test('crossfade off: identity entries stay untouched, no slot', () async {
      await start([_song('a'), _song('b')], spec: null);
      await settle();
      expect(renderedIds, isEmpty);
      expect(transport.loads.single.current.media.tail, isNull);
    });

    test(
      'the capability follows setting, gapless and the session switch',
      () async {
        final player = await start([_song('a'), _song('b')]);
        expect(player.capabilities.crossfade, isTrue);
        gapless = false;
        expect(player.capabilities.crossfade, isFalse);
        gapless = true;
        player.stopCrossfade();
        expect(player.capabilities.crossfade, isFalse);
        expect(await tailOf(transport.loads.single.current).lock(), isNull);
      },
    );

    test('row 10: a track shorter than 2x fade has a plain tail', () async {
      durations['a'] = const Duration(seconds: 10);
      await start([_song('a'), _song('b')]);
      expect(transport.loads.single.current.media.tail, isNull);
    });

    test('row 10: a short next is never mixed', () async {
      durations['b'] = const Duration(seconds: 10);
      await start([_song('a'), _song('b')]);
      expect(await tailOf(transport.loads.single.current).lock(), isNull);
      expect(mixes, isEmpty);
      expect(newNexts(), isEmpty);
    });

    test('row 15: a renderer without a gapless next fades plain', () async {
      await start([_song('a'), _song('b')]);
      gapless = false;
      expect(await tailOf(transport.loads.single.current).lock(), isNull);
      expect(mixes, isEmpty);
    });

    test(
      'E: a queue that went per-track mid-session gives plain slots',
      () async {
        // Speed 1.25 keeps rendering on, so only the slot gate is under test.
        final player = await start([_song('a'), _song('b')], speed: 1.25);
        expect(tailOf(transport.next), isNotNull, reason: 'queueing: a slot');
        gapless = false; // the receiver refused the queue (Cast per-track)
        await player.insertAudioSources(1, [_song('x')]);
        await until(
          () => nextIs('x') && transport.next?.media.renderedFile != null,
        );
        expect(transport.next!.media.tail, isNull);
        expect(player.capabilities.crossfade, isFalse);
      },
    );

    test('M6: an unconfirmed readback fades plain', () async {
      await start([_song('a'), _song('b')]);
      confirmed = false;
      expect(await tailOf(transport.loads.single.current).lock(), isNull);
      expect(mixes, isEmpty);
    });

    test('row 11: the last track, loop off, locks plain', () async {
      final player = await start([_song('a')]);
      expect(await tailOf(transport.loads.single.current).lock(), isNull);
      // A track added before the lock is mixed (row 1 applies).
      final p2 = await start([_song('a')]);
      await p2.addAudioSources([_song('b')]);
      await until(() => transport.next?.media.renderedFile != null);
      await until(() => confirmed);
      expect(await tailOf(transport.loads.last.current).lock(), isNotNull);
      expect(player.currentIndex, 0);
    });

    test('smart: same album neighbours fade plain', () async {
      await start([
        _song('a', album: 'x'),
        _song('b', album: 'x'),
      ], spec: const CrossfadeSpec(duration: _fade, type: 'smart'));
      expect(await tailOf(transport.loads.single.current).lock(), isNull);
    });

    test('row 18: waits for the next render, then plain', () async {
      gates['b'] = Completer<void>();
      final player = build();
      await player.setCrossfade(_spec);
      await player.setAudioSources([_song('a'), _song('b')]);
      unawaited(player.play());
      await until(() => transport.loads.isNotEmpty);
      final tail = tailOf(transport.loads.single.current);
      expect(await tail.lock(), isNull);
      expect(mixes, isEmpty);
    });

    test('row 18: a render landing within the wait is mixed', () async {
      confirmDelay = null; // the render's setNext is not what is tested
      gates['b'] = Completer<void>();
      final player = build();
      await player.setCrossfade(_spec);
      await player.setAudioSources([_song('a'), _song('b')]);
      unawaited(player.play());
      await until(() => transport.loads.isNotEmpty);
      final lock = tailOf(transport.loads.single.current).lock();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      gates['b']!.complete();
      expect(await lock, isNotNull);
      expect(mixes, hasLength(1));
    });

    test('a failing mixer is a plain tail, never a throw', () async {
      await start([_song('a'), _song('b')]);
      mixResult = () => throw ArgumentError('head too short');
      expect(await tailOf(transport.loads.single.current).lock(), isNull);
      mixResult = () async => null;
      expect(await tailOf(transport.loads.single.current).lock(), isNull);
      expect(newNexts(), isEmpty);
      expect(transport.next?.media.headTrim, isNull);
    });

    test('a queue edit during the mix drops the mix', () async {
      final player = await start([_song('a'), _song('b')]);
      final gate = Completer<Uint8List?>();
      mixResult = () => gate.future;
      final lock = tailOf(transport.loads.single.current).lock();
      await until(() => mixes.isNotEmpty);
      await player.insertAudioSources(1, [_song('x')]);
      gate.complete(Uint8List(16));
      expect(await lock, isNull);
    });
  });

  group('baked boundary (T)', () {
    test(
      'row 1: lock mixes, T replaces the next and the flip anchors at F_in',
      () async {
        final player = await start([_song('a'), _song('b')]);
        final a = transport.loads.single.current;
        final bFull = transport.next!;
        expect(await tailOf(a).lock(), hasLength(16));
        expect(mixes.single.fade, _fade);
        expect(mixes.single.out.sampleRate, 44100);
        await until(() => newNexts().isNotEmpty);
        final t = newNexts().single!;
        final fIn = frames(_fade, 44100);
        expect(t.token, isNot(bFull.token));
        expect(t.source, bFull.source);
        expect(t.media.headTrim, fIn);
        final l = frames(const Duration(minutes: 3), 44100);
        expect(
          t.media.duration,
          Duration(microseconds: ((l - fIn) * 1e6 / 44100).round()),
        );
        expect(t.media.tail!.startFrame, l - fIn - frames(_fade, 44100));
        transport.emit(RemoteAdvanced(t.token));
        await settle();
        expect(player.currentIndex, 1);
        expect(player.position, _fade);
        expect(player.duration, const Duration(minutes: 3));
        expect(baked, [true]);
      },
    );

    test('item 6a: T refused by the renderer, the tail stays plain', () async {
      final player = await start([_song('a'), _song('b')]);
      final bFull = transport.next!;
      transport.failNext = StateError('present failed');
      expect(await tailOf(transport.loads.single.current).lock(), isNull);
      await until(() => newNexts().length == 2);
      final back = newNexts().last!;
      expect(back.source, bFull.source);
      expect(back.media.headTrim, isNull);
      expect(back.media.tail, isNotNull, reason: 'a full next, tail slot on');
      expect(transport.next, same(back));
      transport.emit(RemoteAdvanced(back.token));
      await settle();
      expect(player.currentIndex, 1);
      expect(
        player.position,
        Duration.zero,
        reason: 'no F lost, no double head',
      );
      expect(baked, isEmpty, reason: 'not a miss');
    });

    test('item 6b: T slower than the lock budget, plain and full', () async {
      await start([_song('a'), _song('b')], lockTimeout: _ms(40));
      transport.hung = true;
      expect(await tailOf(transport.loads.single.current).lock(), isNull);
      transport.hung = false;
      await until(() => newNexts().length == 2);
      expect(newNexts().last!.media.headTrim, isNull);
      expect(transport.next!.media.headTrim, isNull);
    });

    test("D: the lock waits for T's own readback, then mixes", () async {
      await start([_song('a'), _song('b')]);
      expect(confirmDelay, isNotNull);
      final bytes = await tailOf(transport.loads.single.current).lock();
      expect(bytes, hasLength(16));
      await settle();
      expect(newNexts(), hasLength(1), reason: 'no revert to the full next');
      expect(newNexts().single!.media.headTrim, isNotNull);
      expect(confirmed, isTrue);
    });

    test('D: a renderer without readback mixes at once', () async {
      await start([_song('a'), _song('b')]);
      confirmDelay = null;
      expect(await tailOf(transport.loads.single.current).lock(), isNotNull);
      await settle();
      expect(newNexts(), hasLength(1));
    });

    test(
      'D: the readback confirming after the budget is a plain tail',
      () async {
        await start([_song('a'), _song('b')], lockTimeout: _ms(250));
        confirmDelay = _ms(400); // budget 200 ms
        expect(await tailOf(transport.loads.single.current).lock(), isNull);
        await until(() => newNexts().length == 2);
        expect(newNexts().first!.media.headTrim, isNotNull);
        expect(newNexts().last!.media.headTrim, isNull, reason: 'full again');
        await Future<void>.delayed(_ms(450)); // the late confirmation arrives
        expect(newNexts(), hasLength(2), reason: 'a single revert');
        expect(transport.next!.media.headTrim, isNull);
      },
    );

    test('D: a disconnect during the wait sends nothing more', () async {
      final player = await start([_song('a'), _song('b')]);
      confirmDelay = _ms(300);
      final lock = tailOf(transport.loads.single.current).lock();
      await until(() => newNexts().length == 1);
      player.abandon();
      expect(await lock, isNull);
      await settle();
      expect(newNexts(), hasLength(1), reason: 'no setNext after the detach');
    });

    test('D: a second lock during the wait shares the first', () async {
      await start([_song('a'), _song('b')]);
      confirmDelay = _ms(300);
      final tail = tailOf(transport.loads.single.current);
      final first = tail.lock();
      await until(() => newNexts().length == 1);
      final second = tail.lock();
      expect(await second, hasLength(16));
      expect(await first, hasLength(16));
      expect(mixes, hasLength(1));
      expect(newNexts(), hasLength(1));
    });

    test('D: a queue edit replacing T during the wait: plain, a flip to T is a miss', () async {
      final player = await start([_song('a'), _song('b')]);
      confirmDelay = _ms(600);
      final lock = tailOf(transport.loads.single.current).lock();
      await until(() => newNexts().length == 1);
      final t = newNexts().single!;
      await player.insertAudioSources(1, [_song('x')]);
      await until(() => newNexts().length == 2);
      expect(await lock, isNull);
      await settle();
      expect(newNexts().last!.media.headTrim, isNull, reason: 'x, plain');
      // The renderer had not seen x yet and flips to the replaced T.
      transport.emit(RemoteAdvanced(t.token));
      await settle();
      expect(baked, [false]);
    });

    test('D: a queue edit replacing T during the wait: a flip to the full next is plain', () async {
      final player = await start([_song('a'), _song('b')]);
      final bFull = transport.next!;
      confirmDelay = _ms(600);
      final lock = tailOf(transport.loads.single.current).lock();
      await until(() => newNexts().length == 1);
      await player.insertAudioSources(1, [_song('x')]);
      expect(await lock, isNull);
      transport.emit(RemoteAdvanced(bFull.token));
      await settle();
      expect(baked, isEmpty, reason: 'no phantom miss for a plain landing');
    });

    test('D: crossfade switched off during the wait: one revert', () async {
      final player = await start([_song('a'), _song('b')]);
      confirmDelay = _ms(300);
      final lock = tailOf(transport.loads.single.current).lock();
      await until(() => newNexts().length == 1);
      player.stopCrossfade();
      expect(await lock, isNull);
      await until(() => newNexts().length == 2);
      expect(newNexts().last!.media.headTrim, isNull);
      await Future<void>.delayed(_ms(400)); // the late confirmation
      expect(newNexts(), hasLength(2));
    });

    test('D: a confirmation at 0.9x of the lock timeout is plain', () async {
      await start([_song('a'), _song('b')], lockTimeout: _ms(1000));
      confirmDelay = _ms(900);
      expect(await tailOf(transport.loads.single.current).lock(), isNull);
    });

    test('D: a confirmation just inside 0.8x still mixes', () async {
      await start([_song('a'), _song('b')], lockTimeout: _ms(1000));
      confirmDelay = _ms(700);
      expect(await tailOf(transport.loads.single.current).lock(), isNotNull);
    });

    test('D: the readback only gets what the mix and setNext left', () async {
      await start([_song('a'), _song('b')], lockTimeout: _ms(1000));
      confirmDelay = _ms(5000); // never
      mixResult = () async {
        await Future<void>.delayed(_ms(400));
        return Uint8List(16);
      };
      final w = Stopwatch()..start();
      expect(await tailOf(transport.loads.single.current).lock(), isNull);
      expect(w.elapsedMilliseconds, lessThan(1000), reason: 'bound is 0.8x');
    });

    test(
      'D: no confirmation past 0.8x is accepted (last poll clamped)',
      () async {
        await start([_song('a'), _song('b')], lockTimeout: _ms(300));
        confirmDelay = _ms(245); // budget 240 ms: between two 50 ms polls
        expect(await tailOf(transport.loads.single.current).lock(), isNull);
      },
    );

    test(
      'item 6b: a lane busy behind a hung call, plain; T never goes',
      () async {
        final player = await start([
          _song('a'),
          _song('b'),
        ], lockTimeout: _ms(40));
        transport.hung = true;
        unawaited(player.pause()); // holds the lane for 50 ms
        await Future<void>.delayed(Duration.zero);
        expect(await tailOf(transport.loads.single.current).lock(), isNull);
        transport.hung = false;
        await settle();
        await settle();
        expect(
          newNexts().where((e) => e?.media.headTrim != null),
          isEmpty,
          reason: 'T was dropped from the lane, not issued late',
        );
        expect(transport.next?.media.headTrim, isNull);
      },
    );

    test(
      'E: the renderer state changing while T is presented gives a plain tail',
      () async {
        // T's readback never confirms (the renderer kept the full next):
        // the lock waits out its budget, then decides plain.
        await start([_song('a'), _song('b')], lockTimeout: _ms(250));
        final bFull = transport.next!;
        transport.onSetNext = (next) {
          if (next?.media.headTrim != null) confirmed = false;
        };
        expect(await tailOf(transport.loads.single.current).lock(), isNull);
        await until(() => newNexts().length == 2);
        final back = newNexts().last!;
        expect(back.media.headTrim, isNull, reason: 'the full next again');
        expect(back.source, bFull.source);
      },
    );

    test(
      'a renderer that flips to the replaced full next is a miss (row 26)',
      () async {
        final player = await start([_song('a'), _song('b')]);
        final bFull = transport.next!;
        await tailOf(transport.loads.single.current).lock();
        transport.emit(RemoteAdvanced(bFull.token));
        await settle();
        expect(player.currentIndex, 1);
        expect(player.position, Duration.zero);
        expect(baked, [false]);
      },
    );

    test(
      'row 20: another rate converts nothing in the deck; frames are native',
      () async {
        rates['b'] = 48000;
        await start([_song('a'), _song('b')]);
        await tailOf(transport.loads.single.current).lock();
        expect(mixes.single.out.sampleRate, 44100);
        expect(mixes.single.incoming.sampleRate, 48000);
        await until(() => newNexts().isNotEmpty);
        final t = newNexts().single!;
        final fIn = frames(_fade, 48000);
        expect(t.media.headTrim, fIn);
        final l = frames(const Duration(minutes: 3), 48000);
        expect(t.media.tail!.sampleRate, 48000);
        expect(t.media.tail!.startFrame, l - fIn - frames(_fade, 48000));
      },
    );

    test('row 29: a second baked boundary mixes T and anchors again', () async {
      final player = await start([_song('a'), _song('b'), _song('c')]);
      await tailOf(transport.loads.single.current).lock();
      await until(() => newNexts().isNotEmpty);
      final t = newNexts().single!;
      transport.emit(RemoteAdvanced(t.token));
      await settle();
      await until(() => newNexts().length == 2);
      expect(newNexts()[1]!.media.headTrim, isNull); // the full c
      await until(() => confirmed);
      expect(await t.media.tail!.lock(), isNotNull);
      expect(mixes, hasLength(2));
      expect(mixes[1].out.file, mixes[0].incoming.file);
      await until(() => newNexts().length == 3);
      final t2 = newNexts()[2]!;
      expect(t2.media.headTrim, isNotNull);
      transport.emit(RemoteAdvanced(t2.token));
      await settle();
      expect(player.currentIndex, 2);
      expect(player.position, _fade);
      expect(baked, [true, true]);
    });

    test(
      'row 6/7: repeat-one mixes the track into itself; smart does not',
      () async {
        await start([_song('a')], loop: LoopMode.one);
        final a = transport.loads.single.current;
        expect(await tailOf(a).lock(), isNotNull);
        await until(() => newNexts().isNotEmpty);
        final t = newNexts().single!;
        expect(t.token, isNot(a.token));
        expect(t.source, a.source);
        expect(t.media.headTrim, isNotNull);
        await start(
          [_song('a')],
          loop: LoopMode.one,
          spec: const CrossfadeSpec(duration: _fade, type: 'smart'),
        );
        expect(await tailOf(transport.loads.last.current).lock(), isNull);
      },
    );

    test('row 7: the repeat-all wrap mixes the last into the first', () async {
      await start([_song('a'), _song('b')], index: 1, loop: LoopMode.all);
      final b = transport.loads.single.current;
      expect(await tailOf(b).lock(), isNotNull);
      await until(() => newNexts().isNotEmpty);
      expect(newNexts().single!.source, isNot(b.source));
    });

    test('row 8: an edit before the lock changes what is mixed', () async {
      final player = await start([_song('a'), _song('b')]);
      await player.insertAudioSources(1, [_song('x')]);
      await until(() => transport.next?.media.renderedFile != null);
      await until(() => confirmed);
      await tailOf(transport.loads.single.current).lock();
      expect(mixes.single.incoming.file.path, contains('-'));
      expect(renderedIds, contains('x'));
      await until(() => newNexts().isNotEmpty);
      expect(
        (newNexts().last!.source as UriAudioSource).uri.toString(),
        contains('id=x'),
      );
    });

    test(
      'row 9: an edit after the lock puts the full next back; T still honoured',
      () async {
        final player = await start([_song('a'), _song('b')]);
        await tailOf(transport.loads.single.current).lock();
        await until(() => newNexts().isNotEmpty);
        final t = newNexts().single!;
        await player.insertAudioSources(1, [_song('x')]);
        await until(
          () => nextIs('x') && transport.next!.media.renderedFile != null,
        );
        await until(
          () =>
              newNexts().length >= 2 &&
              newNexts().last?.media.renderedFile != null,
        );
        expect(newNexts().last!.media.headTrim, isNull);
        expect(
          (newNexts().last!.source as UriAudioSource).uri.toString(),
          contains('id=x'),
        );
        transport.emit(RemoteAdvanced(t.token));
        await settle();
        expect(player.currentIndex, 2);
        expect(player.position, _fade);
      },
    );

    test('row 19: a passthrough retry puts the full next back', () async {
      await start([_song('a'), _song('b')]);
      final a = transport.loads.single.current;
      await tailOf(a).lock();
      await until(() => newNexts().isNotEmpty);
      transport.emit(RemoteLoadRefused(a.token, RefusalKind.refused));
      await until(() => transport.loads.length == 2);
      expect(transport.loads.last.current.media.renderedFile, isNull);
      final next = transport.loads.last.next;
      expect(next?.media.headTrim, isNull);
      expect(next?.media.renderedFile, isNotNull);
    });

    test(
      'rows 2/3: skipping or going back plays the full entry from zero',
      () async {
        final player = await start([_song('a'), _song('b'), _song('c')]);
        await tailOf(transport.loads.single.current).lock();
        await player.seek(Duration.zero, index: 1);
        await until(() => transport.loads.length == 2);
        expect(transport.loads.last.current.media.headTrim, isNull);
        expect(transport.loads.last.position, Duration.zero);
        expect(transport.loads.last.next?.media.headTrim, isNull);
        await player.seek(Duration.zero, index: 0);
        await until(() => transport.loads.length == 3);
        expect(transport.loads.last.current.media.headTrim, isNull);
        expect(player.position, Duration.zero);
      },
    );

    test('the lock of an entry that is no longer current is plain', () async {
      final player = await start([_song('a'), _song('b'), _song('c')]);
      final tail = tailOf(transport.loads.single.current);
      await player.seek(Duration.zero, index: 1);
      expect(await tail.lock(), isNull);
      expect(mixes, isEmpty);
    });

    test(
      'row 23: a prefetched next cannot lock and is paced to its tail',
      () async {
        durations['b'] = const Duration(seconds: 14);
        await start([_song('a'), _song('b')]);
        final b = tailOf(transport.next);
        expect(await b.lock(), isNull);
        final lead = frames(const Duration(seconds: 10), 44100);
        expect(b.startFrame, frames(const Duration(seconds: 8), 44100));
        expect(b.allowedEndFrame(0), b.startFrame); // min(lead, tailStart)
        expect(b.allowedEndFrame(0), lessThan(lead));
        expect(b.farFromTail(), isTrue);
      },
    );

    test('row 25: the allowance follows the playhead or the request', () async {
      await start([_song('a'), _song('b')]);
      final a = tailOf(transport.loads.single.current);
      final lead = frames(const Duration(seconds: 10), 44100);
      expect(a.allowedEndFrame(0), lead);
      expect(a.allowedEndFrame(5000000), 5000000 + lead); // a renderer seek
      expect(a.farFromTail(), isTrue);
    });

    test('a push that changes no spec keeps T', () async {
      final b = _song('b');
      final player = await start([_song('a'), b]);
      await tailOf(transport.loads.single.current).lock();
      await until(() => newNexts().isNotEmpty);
      await player.setReplayGainLevels(bySource: {b: 0});
      await settle();
      expect(newNexts(), hasLength(1));
      expect(newNexts().single!.media.headTrim, isNotNull);
    });

    test('B1-2: an RG push that changes the next keeps T', () async {
      final b = _song('b');
      final player = await start([_song('a'), b]);
      await tailOf(transport.loads.single.current).lock();
      await until(() => newNexts().isNotEmpty);
      await player.setReplayGainLevels(bySource: {b: -6});
      await settle();
      expect(newNexts(), hasLength(1));
      expect(newNexts().single!.media.headTrim, isNotNull);
      expect(transport.next!.media.headTrim, isNotNull);
    });

    test('B1-2: an EQ push keeps T', () async {
      final player = await start([_song('a'), _song('b')]);
      await tailOf(transport.loads.single.current).lock();
      await until(() => newNexts().isNotEmpty);
      await player.setEqualizer(
        EqualizerConfigurationMessage(
          enabled: true,
          preampDb: -1,
          autoHeadroom: false,
          filters: [],
        ),
      );
      await settle();
      expect(newNexts(), hasLength(1));
      expect(transport.next!.media.headTrim, isNotNull);
    });
    test(
      'T holds the file on its own; the full entry leaving keeps it',
      () async {
        final player = await start([_song('a'), _song('b')]);
        final bFile = transport.next!.media.renderedFile!.path;
        final before = cache.held[bFile]!;
        await tailOf(transport.loads.single.current).lock();
        expect(cache.held[bFile], before + 1);
        // Two edits push the full entry out of the replaced list; T stays held.
        await player.insertAudioSources(1, [_song('x')]);
        await until(
          () => nextIs('x') && transport.next!.media.renderedFile != null,
        );
        await player.insertAudioSources(1, [_song('y')]);
        await until(
          () => nextIs('y') && transport.next!.media.renderedFile != null,
        );
        await settle();
        expect(cache.held[bFile], before);
        await player.insertAudioSources(1, [_song('z')]);
        await until(
          () => nextIs('z') && transport.next!.media.renderedFile != null,
        );
        await settle();
        expect(cache.held[bFile], before - 1);
      },
    );
  });

  group('B1 fix round', () {
    Future<RemoteEntry> lockedT(RemoteNavisPlayer player) async {
      await until(() => confirmed);
      await tailOf(transport.loads.single.current).lock();
      await until(() => newNexts().isNotEmpty);
      return newNexts().single!;
    }

    test('r10-3 a manual skip to T presents the full file: no trim, no new '
        'render, no stop, T forgotten', () async {
      final player = await start([_song('a'), _song('b')]);
      final t = await lockedT(player);
      expect(t.media.headTrim, isNotNull);
      expect(player.trimCount, 1);
      final rendersBefore = renderedIds.length;
      transport.calls.clear();
      await player.seek(null, index: 1);
      await until(() => transport.loads.length == 2);
      final cur = transport.loads.last.current;
      expect(cur.media.headTrim, anyOf(isNull, 0));
      expect(cur.media.renderedFile, isNotNull);
      expect(cur.token, isNot(t.token));
      expect(transport.loads.last.position, Duration.zero);
      expect(player.duration, const Duration(minutes: 3));
      expect(renderedIds, hasLength(rendersBefore), reason: 'no new job');
      expect(player.trimCount, 0);
      expect(transport.calls, isNot(contains('stop')));
      await settle();
      expect(baked, isEmpty, reason: 'no baked boundary was crossed');
    });

    test(
      'r10-5 a skip during the tail lock: no T is swapped in afterwards',
      () async {
        final player = await start([_song('a'), _song('b'), _song('c')]);
        final gate = Completer<Uint8List?>();
        mixResult = () => gate.future;
        final lock = tailOf(transport.loads.single.current).lock();
        await until(() => mixes.isNotEmpty);
        await player.seek(null, index: 1);
        await until(() => transport.loads.length == 2);
        gate.complete(Uint8List(16));
        await lock;
        await settle();
        expect(player.trimCount, 0);
        expect(
          transport.next?.media.headTrim,
          isNull,
          reason: 'no T of the skipped-from track survives',
        );
        expect(transport.current?.media.headTrim, anyOf(isNull, 0));
      },
    );

    test(
      'r10-6 T next, RG push, then a skip: the new spec is rendered',
      () async {
        final b = _song('b');
        final player = await start([_song('a'), b]);
        await tailOf(transport.loads.single.current).lock();
        await until(() => newNexts().isNotEmpty);
        final before = renderedIds.length;
        await player.setReplayGainLevels(bySource: {b: -6});
        await settle();
        expect(newNexts().single!.media.headTrim, isNotNull); // T kept
        await player.seek(null, index: 1);
        await settle();
        expect(
          renderedIds.length,
          before + 1,
          reason: 'the stale-spec file must not be reused',
        );
      },
    );

    test('1: a lock slower than its timeout never swaps T', () async {
      await start([_song('a'), _song('b')], lockTimeout: _ms(50));
      final full = transport.next!;
      mixResult = () async {
        await Future<void>.delayed(_ms(200));
        return Uint8List(16);
      };
      final lock = tailOf(transport.loads.single.current).lock();
      await expectLater(
        lock.timeout(_ms(50)),
        throwsA(isA<TimeoutException>()),
      );
      await Future<void>.delayed(_ms(300));
      expect(newNexts(), isEmpty);
      expect(transport.next, same(full));
      expect(transport.next!.media.headTrim, isNull);
      expect(await lock, isNull);
    });

    test('3: a short T has no tail, never the full entry\'s', () async {
      durations['b'] = const Duration(seconds: 15); // 2F <= L < 3F
      final player = await start([_song('a'), _song('b')]);
      final full = transport.next!;
      expect(full.media.tail, isNotNull);
      final t = await lockedT(player);
      expect(t.media.tail, isNull);
      expect(identical(t.media.tail, full.media.tail), isFalse);
      transport.emit(RemoteAdvanced(t.token));
      await settle();
      expect(player.currentIndex, 1);
    });

    test(
      '4: a second lock of the same current returns the same bytes',
      () async {
        final player = await start([_song('a'), _song('b')]);
        final tail = tailOf(transport.loads.single.current);
        final first = await tail.lock();
        await until(() => newNexts().isNotEmpty);
        final second = await tail.lock();
        expect(first, isNotNull);
        expect(second, same(first));
        expect(mixes, hasLength(1));
        expect(newNexts(), hasLength(1));
        // The cache dies with T: after an edit the lock mixes the new next.
        await player.insertAudioSources(1, [_song('x')]);
        await until(
          () => nextIs('x') && transport.next!.media.renderedFile != null,
        );
        await until(() => confirmed);
        final third = await tail.lock();
        expect(third, isNot(same(first)));
        expect(mixes, hasLength(2));
      },
    );

    test(
      '6: Apply now puts the full next back; a late flip to T is a miss',
      () async {
        final player = await start([_song('a'), _song('b')], applyNow: true);
        final t = await lockedT(player);
        await player.applyProcessingNow();
        await until(() => transport.loads.length == 2);
        expect(transport.loads.last.next?.media.headTrim, isNull);
        expect(transport.loads.last.next?.media.renderedFile, isNotNull);
        transport.emit(RemoteAdvanced(t.token));
        await settle();
        expect(baked, [false]);
        expect(player.position, _fade);
      },
    );

    test('row 25: the allowance moves with a nonzero playhead', () async {
      await start([_song('a'), _song('b')]);
      final a = tailOf(transport.loads.single.current);
      final lead = frames(const Duration(seconds: 10), 44100);
      clock = clock.add(const Duration(seconds: 10)); // past the stale window
      transport.emit(const RemotePositionChanged(Duration(seconds: 5)));
      await settle();
      expect(
        a.allowedEndFrame(0),
        frames(const Duration(seconds: 5), 44100) + lead,
      );
    });

    test(
      'a position event after the flip adds the trim; the playhead drops it',
      () async {
        final player = await start([_song('a'), _song('b')]);
        final t = await lockedT(player);
        transport.emit(RemoteAdvanced(t.token));
        await settle();
        clock = clock.add(const Duration(seconds: 10));
        transport.emit(const RemotePositionChanged(Duration(seconds: 3)));
        await settle();
        expect(player.position, _fade + const Duration(seconds: 3));
        final lead = frames(const Duration(seconds: 10), 44100);
        expect(
          t.media.tail!.allowedEndFrame(0),
          frames(const Duration(seconds: 3), 44100) + lead,
        );
      },
    );

    test('a skip or a lost readback during the render wait or the mix drops the lock', () async {
      gates['b'] = Completer<void>();
      var player = build();
      await player.setCrossfade(_spec);
      await player.setAudioSources([_song('a'), _song('b')]);
      unawaited(player.play());
      await until(() => transport.loads.isNotEmpty);
      var lock = tailOf(transport.loads.single.current).lock();
      await Future<void>.delayed(_ms(20));
      confirmed = false; // during the render wait
      gates['b']!.complete();
      expect(await lock, isNull);
      expect(mixes, isEmpty);
      confirmed = true;
      // During the mix.
      player = await start([_song('a'), _song('b')]);
      final gate = Completer<Uint8List?>();
      mixResult = () => gate.future;
      lock = tailOf(transport.loads.last.current).lock();
      await until(() => mixes.isNotEmpty);
      confirmed = false;
      gate.complete(Uint8List(16));
      expect(await lock, isNull);
      expect(newNexts(), isEmpty);
    });

    test(
      'the lock drops T state with the replaced entries (no trim leak)',
      () async {
        final player = await start([_song('a'), _song('b')]);
        await lockedT(player);
        expect(player.trimCount, 1);
        for (final id in ['x', 'y', 'z']) {
          await player.insertAudioSources(1, [_song(id)]);
          await until(
            () => nextIs(id) && transport.next!.media.renderedFile != null,
          );
          await settle();
        }
        expect(player.trimCount, 0);
      },
    );

    test('T at speed 1.25 anchors at the trim in source time', () async {
      final player = await start([_song('a'), _song('b')], speed: 1.25);
      final t = await lockedT(player);
      transport.emit(RemoteAdvanced(t.token));
      await settle();
      expect(player.position, const Duration(milliseconds: 7500));
    });

    test('farFromTail turns false inside lead + 2 s of the tail', () async {
      final player = await start([_song('a'), _song('b')]);
      expect(tailOf(transport.loads.single.current).farFromTail(), isTrue);
      await player.seek(const Duration(minutes: 2, seconds: 55));
      await until(() => transport.seeks.isNotEmpty);
      expect(tailOf(transport.loads.single.current).farFromTail(), isFalse);
    });

    test('the queued setNext(T) is skipped when the renderer already flipped to the full next', () async {
      final player = await start([_song('a'), _song('b'), _song('c')]);
      final full = transport.next!;
      // Hold the lane so setNext(T) is still queued when the renderer flips.
      transport.hung = true;
      unawaited(player.pause());
      final lock = tailOf(transport.loads.single.current).lock();
      await settle();
      transport.emit(RemoteAdvanced(full.token));
      await settle();
      transport.hung = false;
      expect(await lock, isNull, reason: 'the flip ended the bake');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(player.currentIndex, 1);
      expect(newNexts().where((e) => e?.media.headTrim != null), isEmpty);
    });
  });

  group('settings', () {
    test('M10: toggling crossfade never reloads the current', () async {
      final player = await start([_song('a'), _song('b')], spec: null);
      final loads = transport.loads.length;
      await player.setCrossfade(_spec);
      await settle();
      await player.setCrossfade(null);
      await settle();
      expect(transport.loads, hasLength(loads));
      expect(renderedIds, isNot(contains('a')));
    });

    test('M10: toggling on renders a passthrough next', () async {
      final player = await start([_song('a'), _song('b')], spec: null);
      expect(transport.next!.media.renderedFile, isNull);
      await player.setCrossfade(_spec);
      await until(() => transport.next?.media.renderedFile != null);
      expect(transport.next!.media.tail, isNotNull);
      expect(renderedIds, contains('b'));
      expect(renderedIds, isNot(contains('a')));
    });

    test('toggling off locks an unlocked slot plain', () async {
      final player = await start([_song('a'), _song('b')]);
      final tail = tailOf(transport.loads.single.current);
      await player.setCrossfade(null);
      expect(await tail.lock(), isNull);
      expect(mixes, isEmpty);
    });
  });

  group('B2: mapping, seeks, live changes, retries', () {
    const fade5 = CrossfadeSpec(duration: Duration(seconds: 5), type: 'normal');

    Future<RemoteEntry> lockedT() async {
      await until(() => confirmed);
      await tailOf(transport.loads.last.current).lock();
      await until(() => newNexts().isNotEmpty);
      return newNexts().last!;
    }

    Future<RemoteEntry> flipped(RemoteNavisPlayer player) async {
      final t = await lockedT();
      transport.emit(RemoteAdvanced(t.token));
      await settle();
      return t;
    }

    void report(Duration renderer) {
      clock = clock.add(const Duration(seconds: 10)); // past the stale window
      transport.emit(RemotePositionChanged(renderer));
    }

    group('position mapping', () {
      test('speed 1.25, trim 5 s: renderer 0 is source 6.25 s, seek 20 s is '
          'renderer 11 s', () async {
        final player = await start(
          [_song('a'), _song('b')],
          spec: fade5,
          speed: 1.25,
        );
        await flipped(player);
        expect(player.position, const Duration(milliseconds: 6250));
        report(Duration.zero);
        await settle();
        expect(player.position, const Duration(milliseconds: 6250));
        await player.seek(const Duration(seconds: 20));
        await until(() => transport.seeks.isNotEmpty);
        expect(transport.seeks.last, const Duration(seconds: 11));
        expect(transport.loads, hasLength(1)); // no reload: 20 s >= F
      });

      test('Cast (native rate) 1.5, trim 5 s: renderer 0 is source 5 s, seek '
          '20 s is renderer 15 s (BE-31 E)', () async {
        transport = FakeRateTransport();
        final player = await start(
          [_song('a'), _song('b')],
          spec: fade5,
          speed: 1.5,
          nativeSpeed: true,
        );
        await flipped(player);
        report(Duration.zero);
        await settle();
        expect(player.position, const Duration(seconds: 5));
        await player.seek(const Duration(seconds: 20));
        await until(() => transport.seeks.isNotEmpty);
        expect(transport.seeks.last, const Duration(seconds: 15));
      });

      test('48k N into 44.1k N+1 at F = 5 s: trim 220500 frames, the anchor '
          'shows 0:05', () async {
        rates['a'] = 48000;
        rates['b'] = 44100;
        final player = await start([_song('a'), _song('b')], spec: fade5);
        final t = await flipped(player);
        expect(mixes.single.out.sampleRate, 48000);
        expect(t.media.headTrim, 220500);
        expect(player.position, const Duration(seconds: 5));
      });

      test('T lasts the full duration in source time', () async {
        final player = await start([_song('a'), _song('b')], speed: 1.25);
        await flipped(player);
        // 3 min of rendered time at 1.25x, trim included.
        expect(player.duration, const Duration(seconds: 225));
      });

      test('the position never jumps backwards at the flip', () async {
        final player = await start([_song('a'), _song('b')]);
        final jumps = <Duration>[];
        final sub = player.positionDiscontinuityStream.listen(
          (d) => jumps.add(d.event.updatePosition),
        );
        addTearDown(sub.cancel);
        report(const Duration(minutes: 2, seconds: 58));
        await settle();
        final before = player.position;
        final t = await lockedT();
        transport.emit(RemoteAdvanced(t.token));
        await settle();
        final samples = <Duration>[player.position];
        // The renderer still reports N's end for a moment: stale news.
        transport.emit(const RemotePositionChanged(Duration(minutes: 3)));
        await settle();
        samples.add(player.position);
        for (final p in [200, 500, 1200]) {
          report(_ms(p));
          await settle();
          samples.add(player.position);
        }
        expect(jumps.last, _fade); // lands on the fade, not on 0
        expect(before, lessThan(const Duration(minutes: 3)));
        for (var i = 1; i < samples.length; i++) {
          expect(samples[i], greaterThanOrEqualTo(samples[i - 1]));
        }
        expect(samples.first, _fade);
        expect(samples.last, _fade + _ms(1200));
      });
    });

    group('seeks', () {
      test(
        'row 4: a seek into the skipped head reloads the full next',
        () async {
          final player = await start([_song('a'), _song('b')]);
          final t = await flipped(player);
          await player.seek(const Duration(seconds: 2));
          await until(() => transport.loads.length == 2);
          final load = transport.loads.last;
          expect(load.current.token, isNot(t.token));
          expect(load.current.media.headTrim, isNull);
          expect(load.current.media.renderedFile, isNotNull);
          expect(load.current.media.tail, isNotNull);
          expect(load.position, const Duration(seconds: 2));
          expect(load.next, isNull); // last track
          expect(player.position, const Duration(seconds: 2));
          expect(player.currentIndex, 1);
          expect(player.duration, const Duration(minutes: 3));
          expect(transport.seeks, isEmpty);
        },
      );

      test('row 4: seek 0 on T and play after the end both load the full '
          'entry', () async {
        final player = await start([_song('a'), _song('b'), _song('c')]);
        final t = await flipped(player);
        await player.seek(Duration.zero);
        await until(() => transport.loads.length == 2);
        expect(transport.loads.last.current.media.headTrim, isNull);
        expect(transport.loads.last.position, Duration.zero);
        // T's own next was baked for T's tail: the full one goes to the renderer.
        expect(transport.loads.last.next?.media.headTrim, isNull);
        expect(transport.loads.last.next?.media.renderedFile, isNotNull);
        expect(t.token, isNot(transport.loads.last.current.token));
      });

      test('row 4: a seek at F or later is a renderer seek on T', () async {
        final player = await start([_song('a'), _song('b')]);
        await flipped(player);
        await player.seek(_fade);
        await until(() => transport.seeks.length == 1);
        expect(transport.seeks.single, Duration.zero);
        await player.seek(const Duration(seconds: 10));
        await until(() => transport.seeks.length == 2);
        expect(transport.seeks.last, const Duration(seconds: 4));
        expect(transport.loads, hasLength(1));
      });

      test('row 4: play after the end of T starts the full entry', () async {
        final player = await start([_song('a'), _song('b')]);
        await flipped(player);
        transport.emit(const RemoteEnded());
        await settle();
        await player.play();
        await until(() => transport.loads.length == 2);
        expect(transport.loads.last.current.media.headTrim, isNull);
        expect(transport.loads.last.position, Duration.zero);
      });

      test(
        'row 5: a seek into the tail region of N is a renderer seek; the lock '
        'and T stay',
        () async {
          final player = await start([_song('a'), _song('b')]);
          final a = transport.loads.single.current;
          final t = await lockedT();
          await player.seek(const Duration(minutes: 2, seconds: 57));
          await until(() => transport.seeks.isNotEmpty);
          expect(
            transport.seeks.single,
            const Duration(minutes: 2, seconds: 57),
          );
          expect(transport.loads, hasLength(1));
          expect(transport.next, same(t));
          expect(newNexts(), hasLength(1));
          // Locked bytes replay: the same slot answers with the same bytes.
          expect(await tailOf(a).lock(), isNotNull);
          expect(mixes, hasLength(1));
        },
      );

      test('row 5: unlocked, the seek leaves the lock for the read', () async {
        final player = await start([_song('a'), _song('b')]);
        await player.seek(const Duration(minutes: 2, seconds: 57));
        await until(() => transport.seeks.isNotEmpty);
        await settle();
        expect(mixes, isEmpty);
        expect(newNexts(), isEmpty);
        expect(await tailOf(transport.loads.single.current).lock(), isNotNull);
        expect(mixes, hasLength(1));
      });

      test(
        'row 12: pause in the fade changes nothing; the allowance holds',
        () async {
          final player = await start([_song('a'), _song('b')]);
          final a = tailOf(transport.loads.single.current);
          await lockedT();
          report(const Duration(minutes: 2, seconds: 57));
          await settle();
          await player.pause();
          await settle();
          final allowed = a.allowedEndFrame(0);
          clock = clock.add(const Duration(seconds: 30));
          expect(a.allowedEndFrame(0), allowed);
          expect(transport.loads, hasLength(1));
          expect(newNexts(), hasLength(1));
          expect(transport.calls.where((c) => c == 'pause'), hasLength(1));
        },
      );

      test('row 25: a renderer seek beyond the allowance changes nothing in '
          'the deck', () async {
        await start([_song('a'), _song('b')]);
        final a = tailOf(transport.loads.single.current);
        report(const Duration(minutes: 2, seconds: 50));
        await settle();
        final lead = frames(const Duration(seconds: 10), 44100);
        expect(
          a.allowedEndFrame(0),
          frames(const Duration(minutes: 2, seconds: 50), 44100) + lead,
        );
        final far = frames(const Duration(minutes: 2, seconds: 58), 44100);
        expect(a.allowedEndFrame(far), far + lead);
        expect(transport.loads, hasLength(1));
        expect(newNexts(), isEmpty);
        expect(mixes, isEmpty);
      });
    });

    group('live changes (row 13)', () {
      test('off: unlocked slots lock plain, next stays FULL, new entries get '
          'no slot and no render', () async {
        final player = await start([_song('a'), _song('b')]);
        final full = transport.next!;
        await player.setCrossfade(null);
        await settle();
        expect(transport.next, same(full));
        expect(newNexts(), isEmpty);
        expect(await tailOf(transport.loads.single.current).lock(), isNull);
        expect(mixes, isEmpty);
        await player.insertAudioSources(1, [_song('x')]);
        await until(() => nextIs('x'));
        await settle();
        expect(transport.next!.media.tail, isNull);
        expect(transport.next!.media.renderedFile, isNull);
        expect(renderedIds, isNot(contains('x')));
      });

      test(
        'off after a mixed lock: T stays, the boundary is committed',
        () async {
          final player = await start([_song('a'), _song('b')]);
          final t = await lockedT();
          await player.setCrossfade(null);
          await settle();
          expect(transport.next, same(t));
          expect(newNexts(), hasLength(1));
        },
      );

      test('on: the current is unchanged, the next is rendered', () async {
        final player = await start([_song('a'), _song('b')], spec: null);
        final a = transport.loads.single.current;
        await player.setCrossfade(_spec);
        await until(() => transport.next?.media.renderedFile != null);
        expect(transport.loads, hasLength(1));
        expect(transport.loads.single.current, same(a));
        expect(a.media.tail, isNull);
        expect(transport.next!.media.tail, isNotNull);
      });

      test('a duration change applies to entries made after; F is fixed at '
          'presentation', () async {
        final player = await start([_song('a'), _song('b')]);
        await player.setCrossfade(
          const CrossfadeSpec(duration: Duration(seconds: 3), type: 'normal'),
        );
        await settle();
        await player.insertAudioSources(1, [_song('x')]);
        await until(
          () => nextIs('x') && transport.next!.media.renderedFile != null,
        );
        final l = frames(const Duration(minutes: 3), 44100);
        expect(
          transport.next!.media.tail!.startFrame,
          l - frames(const Duration(seconds: 3), 44100),
        );
        await until(() => confirmed);
        await tailOf(transport.loads.single.current).lock();
        expect(mixes.single.fade, _fade); // the current's own F
      });
    });

    group('retries and reloads', () {
      test(
        'row 17: a refused T retries plain at the mapped source position',
        () async {
          final player = await start([_song('a'), _song('b')], speed: 1.25);
          final t = await flipped(player);
          transport.emit(RemoteLoadRefused(t.token, RefusalKind.neverStarted));
          await until(() => transport.loads.length == 2);
          final load = transport.loads.last;
          expect(load.current.media.renderedFile, isNull);
          expect(load.current.media.headTrim, isNull);
          expect(
            load.position,
            const Duration(milliseconds: 7500),
          ); // (F) x 1.25
          expect(retries, [
            (t.token, RefusalKind.neverStarted, load.current.token),
          ]);
          expect(player.position, const Duration(milliseconds: 7500));
        },
      );

      test('row 19: Apply now after a mixed lock leaves the full next in the '
          'renderer', () async {
        final player = await start([_song('a'), _song('b')], applyNow: true);
        final t = await lockedT();
        await player.applyProcessingNow();
        await until(() => transport.loads.length == 2);
        final next = transport.loads.last.next;
        expect(next?.media.headTrim, isNull);
        expect(next?.media.renderedFile, isNotNull);
        expect(next?.media.tail, isNotNull);
        expect(next!.token, isNot(t.token));
        expect(transport.next, same(next));
        // The new current has a fresh, unlocked tail that mixes again.
        expect(
          transport.loads.last.current.token,
          isNot(transport.loads.first.current.token),
        );
        await tailOf(transport.loads.last.current).lock();
        expect(mixes, hasLength(2));
      });

      test('row 19 / S4: a reload of the same current hands the full next and '
          'locks mixed again, never plain', () async {
        final player = await start([_song('a'), _song('b')]);
        final a = transport.loads.single.current;
        final t = await lockedT();
        await player.stop();
        await player.play();
        await until(() => transport.loads.length == 2);
        final load = transport.loads.last;
        expect(load.current.token, a.token);
        expect(load.next?.media.headTrim, isNull);
        expect(load.next?.token, isNot(t.token));
        expect(await tailOf(load.current).lock(), isNotNull);
        expect(mixes, hasLength(2));
        await until(() => newNexts().length == 2);
        expect(newNexts().last!.media.headTrim, isNotNull);
        expect(newNexts().last!.token, isNot(t.token));
      });
    });

    group('hand-back (row 14, deck half)', () {
      test('before the midpoint: N at the mapped source time', () async {
        final player = await start([_song('a'), _song('b')], speed: 1.25);
        await lockedT();
        report(const Duration(minutes: 2, seconds: 55));
        await settle();
        final point = player.handBackPoint;
        expect(point.index, 0);
        expect(point.position, const Duration(minutes: 2, seconds: 55) * 1.25);
      });

      test('past the midpoint: N+1 at the elapsed fade time x speed', () async {
        final player = await start([_song('a'), _song('b')], speed: 1.25);
        await lockedT();
        report(const Duration(minutes: 2, seconds: 58)); // 4 s into the fade
        await settle();
        final point = player.handBackPoint;
        expect(point.index, 1);
        expect(point.position, const Duration(seconds: 5)); // 4 s x 1.25
      });

      test('past the midpoint of a plain tail: still N', () async {
        final player = await start([_song('a'), _song('b')]);
        report(const Duration(minutes: 2, seconds: 58));
        await settle();
        expect(player.handBackPoint.index, 0);
        expect(
          player.handBackPoint.position,
          const Duration(minutes: 2, seconds: 58),
        );
      });

      test('on T: N+1 at (renderer + F_in / rate) x speed', () async {
        final player = await start([_song('a'), _song('b')], speed: 1.25);
        await flipped(player);
        report(const Duration(seconds: 2));
        await settle();
        final point = player.handBackPoint;
        expect(point.index, 1);
        expect(point.position, const Duration(milliseconds: 10000)); // 8 x 1.25
      });
    });

    group('B1 carry-overs', () {
      test(
        '7a: a lock that finishes after stop() never sends setNext',
        () async {
          final player = await start([_song('a'), _song('b')]);
          final gate = Completer<Uint8List?>();
          mixResult = () => gate.future;
          final lock = tailOf(transport.loads.single.current).lock();
          await until(() => mixes.isNotEmpty);
          await player.stop();
          gate.complete(Uint8List(16));
          await lock;
          await settle();
          expect(newNexts(), isEmpty);
        },
      );

      test(
        '7b: a second lock during the first mix gets the same bytes',
        () async {
          await start([_song('a'), _song('b')]);
          final tail = tailOf(transport.loads.single.current);
          final gate = Completer<Uint8List?>();
          mixResult = () => gate.future;
          final first = tail.lock();
          await until(() => mixes.isNotEmpty);
          final second = tail.lock();
          gate.complete(Uint8List(16));
          final bytes = await first;
          expect(bytes, isNotNull);
          expect(await second, same(bytes));
          expect(mixes, hasLength(1));
          await until(() => newNexts().isNotEmpty);
          expect(newNexts(), hasLength(1));
        },
      );

      test('7c: the lock timeout is never below 1 s', () async {
        for (final (lead, expected) in [
          (2, 1),
          (3, 1),
          (4, 1),
          (6, 3),
          (10, 5),
        ]) {
          await start([_song('a'), _song('b')], lead: Duration(seconds: lead));
          expect(
            tailOf(transport.loads.last.current).lockTimeout,
            Duration(seconds: expected),
            reason: 'lead $lead s',
          );
        }
      });
    });

    group('B2 fix round', () {
      /// The lane is busy with a hung call: whatever is queued next waits.
      Future<void> holdLane(RemoteNavisPlayer player) async {
        transport.hung = true;
        await player.pause();
      }

      Future<void> releaseLane() async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        transport.hung = false;
        await settle();
        await settle();
      }

      test('S1: a seek queued for N never lands on T after the flip', () async {
        final player = await start([_song('a'), _song('b')]);
        final t = await lockedT();
        await holdLane(player);
        await player.seek(const Duration(minutes: 2, seconds: 57));
        transport.emit(RemoteAdvanced(t.token));
        await releaseLane();
        expect(transport.seeks, isEmpty);
        expect(player.currentIndex, 1);
        expect(player.position, _fade); // T's anchor, not the old seek
      });

      test('S1: the same source flipped to T decides head and mapping on T '
          '(a head seek reloads the full entry)', () async {
        final player = await start([_song('a')], loop: LoopMode.one);
        final t = await lockedT();
        await holdLane(player);
        await player.seek(const Duration(seconds: 2));
        transport.emit(RemoteAdvanced(t.token));
        await releaseLane();
        expect(transport.seeks, isEmpty); // not a seek to max(0, 2 s - F)
        expect(transport.loads, hasLength(2));
        final load = transport.loads.last;
        expect(load.current.media.headTrim, isNull);
        expect(load.current.token, isNot(t.token));
        expect(load.position, const Duration(seconds: 2));
        expect(player.position, const Duration(seconds: 2));
      });

      test(
        'S1: the same source flipped to T maps a later seek through T',
        () async {
          final player = await start([_song('a')], loop: LoopMode.one);
          final t = await lockedT();
          await holdLane(player);
          await player.seek(const Duration(minutes: 2, seconds: 57));
          transport.emit(RemoteAdvanced(t.token));
          await releaseLane();
          expect(transport.seeks, [const Duration(minutes: 2, seconds: 51)]);
          expect(transport.loads, hasLength(1));
        },
      );

      test('S2: a head seek after Apply now reloads with the latest '
          'settings', () async {
        final player = await start([_song('a'), _song('b')], applyNow: true);
        final t = await flipped(player);
        await player.setSpeed(1.25);
        await holdLane(player);
        await player.applyProcessingNow(); // returns, its restart is queued
        await player.seek(const Duration(seconds: 2)); // into T's head
        await releaseLane();
        await until(() => transport.loads.length == 2);
        final load = transport.loads.last;
        expect(load.current.media.headTrim, isNull);
        expect(
          load.current.media.renderedFile?.path,
          isNot(t.media.renderedFile?.path),
          reason: "T's old render came back instead of the 1.25x one",
        );
        expect(load.position, const Duration(milliseconds: 1600)); // 2 s / 1.25
      });

      test('3: _handOver on T maps the trim (play after stop re-hands T at '
          'the renderer position)', () async {
        final player = await start([_song('a'), _song('b')]);
        final t = await flipped(player);
        report(const Duration(seconds: 3));
        await settle();
        await player.stop();
        await player.play();
        await until(() => transport.loads.length == 2);
        expect(transport.loads.last.current.token, t.token);
        expect(transport.loads.last.position, const Duration(seconds: 3));
      });

      test('5: an entry made after the session switch gets no slot', () async {
        final player = await start(
          [_song('a'), _song('b'), _song('c')],
          speed: 1.25, // rendered even without crossfade
        );
        player.stopCrossfade();
        await player.seek(Duration.zero, index: 2);
        await until(() => transport.loads.length == 2);
        await until(
          () => transport.loads.last.current.media.renderedFile != null,
        );
        expect(transport.loads.last.current.media.tail, isNull);
      });

      group('hand-back boundaries', () {
        test('exactly at the midpoint it is still N', () async {
          final player = await start([_song('a'), _song('b')]);
          await lockedT();
          report(const Duration(minutes: 2, seconds: 57)); // 3 s of 6 s
          await settle();
          expect(player.handBackPoint.index, 0);
          expect(
            player.handBackPoint.position,
            const Duration(minutes: 2, seconds: 57),
          );
        });

        test('between a third and a half of the fade it is still N', () async {
          final player = await start([_song('a'), _song('b')]);
          await lockedT();
          report(const Duration(minutes: 2, seconds: 56, milliseconds: 500));
          await settle(); // 2.5 s of 6 s
          expect(player.handBackPoint.index, 0);
        });

        test('a millisecond past the midpoint it is N+1', () async {
          final player = await start([_song('a'), _song('b')]);
          await lockedT();
          report(const Duration(minutes: 2, seconds: 57, milliseconds: 1));
          await settle();
          expect(player.handBackPoint.index, 1);
          expect(
            player.handBackPoint.position.inMicroseconds,
            closeTo(3001000, 10), // frame rounding
          );
        });

        test('N+1 resumes at its own rate, not the current one', () async {
          final player = await start([_song('a'), _song('b')]);
          final old = transport.next;
          await player.setSpeed(1.25); // N stays at 1, N+1 renders at 1.25
          await until(
            () =>
                transport.next != old &&
                transport.next?.media.renderedFile != null,
          );
          await lockedT();
          await settle(); // the lane drains before the clock jumps
          report(const Duration(minutes: 2, seconds: 58)); // 4 s of the fade
          await settle();
          expect(player.handBackPoint.index, 1);
          expect(player.handBackPoint.position, const Duration(seconds: 5));
        });

        test('a playhead at the end of the fade is N+1 at F x rate', () async {
          final player = await start([_song('a'), _song('b')], speed: 1.25);
          await lockedT();
          report(const Duration(minutes: 3, seconds: 10)); // lagging flip
          await settle();
          expect(player.handBackPoint.index, 1);
          expect(
            player.handBackPoint.position,
            const Duration(milliseconds: 7500), // 6 s x 1.25
          );
        });
      });
    });
  });

  group('the file mixer', () {
    Future<RenderedTrack> wav(String name, int rate, int frames) async {
      final f = File('${dir.path}/$name.wav');
      final pcm = Uint8List(frames * 4);
      await f.writeAsBytes([
        ...pcmWavHeader(channels: 2, sampleRate: rate, dataLen: pcm.length),
        ...pcm,
      ]);
      return (
        file: f,
        duration: Duration(microseconds: frames * 1000000 ~/ rate),
        sampleRate: rate,
      );
    }

    test('mixes the tail slot to exactly the fade length', () async {
      final a = await wav('a', 44100, 44100 * 20);
      final b = await wav('b', 44100, 44100 * 20);
      final bytes = await mixRenderedFiles(a, b, _fade);
      expect(bytes, hasLength(frames(_fade, 44100) * 4));
    });

    test('a short mixed-rate head throws (the lock catches it)', () async {
      final a = await wav('a', 44100, 44100 * 20);
      final b = await wav('b', 48000, 48000 * 6); // no filter margin
      await expectLater(mixRenderedFiles(a, b, _fade), throwsArgumentError);
    });
  });
}
