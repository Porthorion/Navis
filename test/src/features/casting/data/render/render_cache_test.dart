// ignore_for_file: experimental_member_use, the rolling cache is the contract under test.
import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/player/data/lock_cache_follower_source.dart';

/// One call of the fake engine: the test finishes, fails or lets it be
/// cancelled, like a real render would.
class _Call {
  new(this.input, this.out, this.spec, this.duration, this.cancel);
  final String input;
  final File out;
  final RenderSpec spec;
  final Duration duration;
  final Future<void> cancel;
  final done = Completer<RenderedTrack>();
  File get part => File('${out.path}.part');

  void finish({int rate = 48000}) {
    out.writeAsBytesSync([1, 2, 3]);
    part.deleteSync();
    done.complete((file: out, duration: duration, sampleRate: rate));
  }

  void fail() => done.completeError(const RenderFailed('boom'));
}

class _Fake {
  new({this.cleansUpOnCancel = true, this.gate});
  final bool cleansUpOnCancel;

  /// The engine unwinds (stops, closes its files) only once this opens.
  final Completer<void>? gate;
  final calls = <_Call>[];

  Future<RenderedTrack> call({
    required String input,
    required File out,
    required RenderSpec spec,
    required Duration sourceDuration,
    required Future<void> cancel,
  }) {
    final c = _Call(input, out, spec, sourceDuration, cancel)
      ..part.writeAsBytesSync([9]);
    calls.add(c);
    unawaited(
      cancel.then((_) async {
        await gate?.future;
        if (c.done.isCompleted) return;
        if (cleansUpOnCancel && c.part.existsSync()) c.part.deleteSync();
        c.done.completeError(RenderCancelled());
      }),
    );
    return c.done.future;
  }
}

const _dur = Duration(seconds: 200);
const _rg = RenderSpec(rgDb: -6);

void main() {
  late Directory root;
  late Directory dir;
  late _Fake fake;
  late RenderCache cache;
  int? free;

  Future<int?> probe(String _) async => free;
  RenderCache make() =>
      RenderCache(dir: dir, render: fake.call, freeBytes: probe);
  List<String> files() =>
      dir.existsSync() ? dir.listSync().map((e) => e.path).toList() : [];

  Future<({String key, Future<RenderedTrack> result})> job(
    String song, {
    String input = '/m/a.flac',
    RenderSpec spec = _rg,
    Duration duration = _dur,
    bool urgent = false,
  }) async => (await cache.job(
    songId: song,
    input: input,
    spec: spec,
    duration: duration,
    urgent: urgent,
  ))!;

  var n = 0;
  // A fresh song per call: the same key would share the earlier job.
  Future<bool> admit({
    Duration? duration = _dur,
    double speed = 1,
    int? channels = 2,
    bool live = false,
  }) async =>
      await cache.job(
        songId: 'adm${n++}',
        input: '/m/a.flac',
        spec: RenderSpec(rgDb: -6, speed: speed),
        duration: duration,
        channels: channels,
        live: live,
      ) !=
      null;

  setUp(() {
    root = Directory.systemTemp.createTempSync('render_cache_test');
    dir = Directory('${root.path}/render');
    fake = _Fake();
    free = null;
    cache = make();
  });
  tearDown(() async {
    await cache.close();
    root.deleteSync(recursive: true);
  });

  group('jobs', () {
    test('one key renders once and both callers share the result', () async {
      final a = await job('s1');
      final b = await job('s1');
      expect(b.key, a.key);
      expect(fake.calls, hasLength(1));
      fake.calls.single.finish();
      expect((await a.result).file, (await b.result).file);
      expect(fake.calls.single.input, '/m/a.flac');
    });

    test('song, input, spec and output rate all change the key', () async {
      final keys = {
        (await job('s1')).key,
        (await job('s2')).key,
        (await job(
          's1',
          input: '/other/a.flac',
        )).key, // same basename, other dir
        (await job('s1', input: 'https://h/a?id=1')).key,
        (await job('s1', input: 'https://h/a?id=2')).key,
        (await job('s1', spec: const RenderSpec(rgDb: -5))).key,
        (await job('s1', spec: const RenderSpec(rgDb: -6, speed: 1.25))).key,
        RenderCache.keyOf(
          songId: 's1',
          input: '/m/a.flac',
          spec: _rg,
          sampleRate: 44100,
        ),
      };
      expect(keys, hasLength(8));
    });

    test(
      'a failed engine surfaces RenderFailed and a retry renders again',
      () async {
        final a = await job('s1');
        fake.calls.single.fail();
        await expectLater(a.result, throwsA(isA<RenderFailed>()));
        await pumpEventQueue();
        expect(files(), isEmpty);
        await job('s1');
        expect(fake.calls, hasLength(2));
      },
    );

    test('a read-only cache dir ends in RenderFailed', () async {
      if (Platform.isWindows ||
          Process.runSync('id', ['-u']).stdout.toString().trim() == '0') {
        return;
      }
      root.listSync(); // exists
      Process.runSync('chmod', ['555', root.path]);
      addTearDown(() => Process.runSync('chmod', ['755', root.path]));
      final a = await job('s1');
      await expectLater(a.result, throwsA(isA<RenderFailed>()));
      expect(fake.calls, isEmpty);
    });
  });

  group('paths', () {
    test('a leftover of an earlier session is never reused', () async {
      final key = RenderCache.keyOf(
        songId: 's1',
        input: '/m/a.flac',
        spec: _rg,
      );
      dir.createSync(recursive: true);
      final leftover = File('${dir.path}/$key-0.wav')..writeAsBytesSync([1]);
      await job('s1'); // this cache's ids restart at 0
      expect(fake.calls.single.out.path, isNot(leftover.path));
    });
  });

  group('retain and cancel', () {
    test(
      'retain cancels jobs outside the set and deletes their .part',
      () async {
        fake = _Fake(cleansUpOnCancel: false); // the cache sweeps, not the fake
        cache = make();
        final a = await job('s1');
        final b = await job('s2');
        final call = fake.calls.first;
        expect(call.part.existsSync(), isTrue);
        await cache.retain({b.key});
        await expectLater(a.result, throwsA(isA<RenderCancelled>()));
        expect(call.cancel, isNotNull);
        expect(call.part.existsSync(), isFalse);
        expect(fake.calls[1].part.existsSync(), isTrue);
        fake.calls[1].finish();
        await b.result;
      },
    );

    test('a render that finishes despite the cancel is deleted', () async {
      final a = await job('s1');
      final call = fake.calls.single;
      final retained = cache.retain({});
      call.finish(); // engine won the race
      await expectLater(a.result, throwsA(isA<RenderCancelled>()));
      await retained;
      expect(files(), isEmpty);
    });

    test('a queued (not started) job cancels without files', () async {
      await job('big', duration: const Duration(hours: 2));
      final next = await job('next');
      expect(fake.calls, hasLength(1)); // serialized behind the long one
      await cache.retain({
        (await job('big', duration: const Duration(hours: 2))).key,
      });
      await expectLater(next.result, throwsA(isA<RenderCancelled>()));
      expect(fake.calls, hasLength(1));
    });

    test('A -> B -> A: the restarted A keeps its own .part', () async {
      fake = _Fake(cleansUpOnCancel: false);
      cache = make();
      final a1 = await job('A');
      final b = await job('B');
      await cache.retain({b.key});
      await expectLater(a1.result, throwsA(isA<RenderCancelled>()));
      final a2 = await job('A');
      expect(a2.key, a1.key);
      final first = fake.calls[0];
      final second = fake.calls.last;
      expect(second.out.path, isNot(first.out.path));
      await cache.retain({a2.key, b.key});
      expect(second.part.existsSync(), isTrue);
      second.finish();
      expect((await a2.result).file.existsSync(), isTrue);
    });
  });

  group('holders', () {
    test('deck and bridge holds delete the file at the last release', () async {
      final a = await job('s1');
      fake.calls.single.finish();
      final file = (await a.result).file;
      cache
        ..hold(file) // deck
        ..hold(file); // bridge
      await cache.retain({}); // entry dropped from the queue, still held
      expect(file.existsSync(), isTrue);
      await cache.release(file);
      expect(file.existsSync(), isTrue);
      await cache.release(file);
      expect(file.existsSync(), isFalse);
      await job('s1'); // gone: renders again
      expect(fake.calls, hasLength(2));
    });

    test('a finished unheld job outside the retain set is deleted', () async {
      final a = await job('s1');
      fake.calls.single.finish();
      final file = (await a.result).file;
      await cache.retain({a.key});
      expect(file.existsSync(), isTrue);
      await cache.retain({});
      expect(file.existsSync(), isFalse);
    });

    test('a delete failure poisons the path; close retries it', () async {
      if (Platform.isWindows ||
          Process.runSync('id', ['-u']).stdout.toString().trim() == '0') {
        return;
      }
      final a = await job('s1');
      fake.calls.single.finish();
      final file = (await a.result).file;
      cache.hold(file);
      Process.runSync('chmod', ['555', dir.path]);
      await cache.release(file); // refs 0 -> delete fails
      expect(file.existsSync(), isTrue);
      Process.runSync('chmod', ['755', dir.path]);
      final again = await job('s1');
      expect(
        fake.calls,
        hasLength(2),
        reason: 'a poisoned path is never reused',
      );
      expect(fake.calls.last.out.path, isNot(file.path));
      fake.calls.last.finish();
      await again.result;
      await cache.close();
      expect(files(), isEmpty);
    });

    test(
      'close cancels, awaits the unwinding job, then the dir is empty',
      () async {
        fake = _Fake(cleansUpOnCancel: false);
        cache = make();
        final a = await job('s1');
        var closed = false;
        final closing = cache.close().then((_) => closed = true);
        await expectLater(a.result, throwsA(isA<RenderCancelled>()));
        await closing;
        expect(closed, isTrue);
        expect(files(), isEmpty);
        expect(await admit(), isFalse); // a closed cache admits nothing
      },
    );

    test('sweep clears leftovers from an earlier run', () async {
      dir.createSync(recursive: true);
      File('${dir.path}/old-1.wav').writeAsBytesSync([1]);
      File('${dir.path}/old-1.wav.part').writeAsBytesSync([1]);
      await cache.sweep();
      expect(files(), isEmpty);
    });
  });

  group('serialization', () {
    test('a long job holds the next one back until it finishes', () async {
      const long = Duration(hours: 2); // est 1.38 GB > 512 MB
      final a = await job('long', duration: long);
      final b = await job('next');
      expect(fake.calls, hasLength(1));
      fake.calls.single.finish();
      await a.result;
      await pumpEventQueue();
      expect(fake.calls, hasLength(2));
      fake.calls.last.finish();
      await b.result;
    });

    test('a long job also waits for a running short one', () async {
      await job('short');
      await job('long', duration: const Duration(hours: 2));
      expect(fake.calls, hasLength(1));
    });

    test('two short jobs run together', () async {
      await job('s1');
      await job('s2');
      expect(fake.calls, hasLength(2));
    });
  });

  group('admission', () {
    test('estimate is an upper bound at 48 kHz stereo 16-bit over speed', () {
      expect(
        RenderCache.estimateBytes(const Duration(seconds: 10), 1),
        10 * 48000 * 4 + 44,
      );
      expect(
        RenderCache.estimateBytes(const Duration(seconds: 10), 1.25),
        8 * 48000 * 4 + 44,
      );
      expect(
        RenderCache.estimateBytes(const Duration(milliseconds: 9100), 1),
        10 * 48000 * 4 + 44,
      );
    });

    test('duration, speed, channels and live gate it', () async {
      expect(await admit(), isTrue);
      expect(await admit(duration: null), isFalse);
      expect(await admit(duration: Duration.zero), isFalse);
      expect(await admit(live: true), isFalse);
      expect(await admit(channels: 6), isFalse);
      expect(await admit(channels: null), isTrue);
      expect(await admit(speed: 0), isFalse);
    });

    test('2 GiB cap on the estimate, speed shrinks it', () async {
      // 3.1 h at 48k stereo s16 is just over 2^31 - 1.
      expect(await admit(duration: const Duration(minutes: 190)), isFalse);
      expect(await admit(duration: const Duration(minutes: 170)), isTrue);
      expect(
        await admit(duration: const Duration(minutes: 190), speed: 1.25),
        isTrue,
      );
    });

    test('free space must cover 2 x est + 1 GB + running jobs', () async {
      final est = RenderCache.estimateBytes(_dur, 1);
      const gb = 1 << 30;
      free = 2 * est + gb - 1;
      expect(await admit(), isFalse);
      free = 2 * est + gb;
      expect(await admit(), isTrue); // admitted: now a running job
      free = 2 * est + gb + 2 * est - 1; // the running job's own window
      expect(await admit(), isFalse);
      free = 2 * est + gb + 2 * est;
      expect(await admit(), isTrue);
      free = null; // unknown capacity: allow
      expect(await admit(), isTrue);
    });
  });

  group('renderInputOf', () {
    late Directory src;
    setUp(() => src = Directory.systemTemp.createTempSync('render_input'));
    tearDown(() => src.deleteSync(recursive: true));

    test('file and http(s) uris', () async {
      expect(
        await RenderCache.renderInputOf(
          AudioSource.uri(Uri.file('${src.path}/a.flac')),
        ),
        '${src.path}/a.flac',
      );
      expect(
        await RenderCache.renderInputOf(
          AudioSource.uri(Uri.parse('https://h/rest/stream?id=1&u=x')),
        ),
        'https://h/rest/stream?id=1&u=x',
      );
    });

    test('a content: uri (Android SAF downloads) is returned whole, keyed '
        'apart from a file: input of the same song', () async {
      const uri = 'content://com.android.externalstorage.documents/a%20b.flac';
      final input = await RenderCache.renderInputOf(
        AudioSource.uri(Uri.parse(uri)),
      );
      expect(input, uri);
      final again = await RenderCache.renderInputOf(
        AudioSource.uri(Uri.parse(uri)),
      );
      expect(again, uri, reason: 'stable across resolutions');
      final fileInput = await RenderCache.renderInputOf(
        AudioSource.uri(Uri.file('${src.path}/a.flac')),
      );
      expect(fileInput, '${src.path}/a.flac');
      const spec = RenderSpec(rgDb: -6);
      String key(String i) =>
          RenderCache.keyOf(songId: 's', input: i, spec: spec);
      // One song, one spec: the content: input keys apart from its file: input.
      expect(key(again!), isNot(key(fileInput!)));
    });

    test(
      'live, offset, HLS/DASH, clipping and other sources never render',
      () async {
        for (final s in <IndexedAudioSource>[
          AudioSource.uri(
            Uri.parse('https://h/a'),
            positionOffset: const Duration(seconds: 30),
          ),
          AudioSource.uri(Uri.parse('https://h/a.m3u8')),
          HlsAudioSource(Uri.parse('https://h/a')),
          DashAudioSource(Uri.parse('https://h/a')),
          AudioSource.uri(Uri.parse('ftp://h/a')),
          ClippingAudioSource(child: AudioSource.uri(Uri.parse('https://h/a'))),
          SilenceAudioSource(duration: const Duration(seconds: 1)),
          AudioSource.uri(
            Uri.parse('https://h/live'),
            tag: const MediaItem(id: 'radio:1', title: 'Station'),
          ),
          AudioSource.uri(
            Uri.parse('https://h/live2'),
            tag: const MediaItem(
              id: 'x',
              title: 'Station',
              extras: {'isRadio': true},
            ),
          ),
        ]) {
          expect(await RenderCache.renderInputOf(s), isNull, reason: '$s');
        }
      },
    );

    test('rolling cache: upstream while incomplete, the file once renamed; follower uses the leader', () async {
      final cacheFile = File('${src.path}/song.flac');
      final leader = LockCachingAudioSource(
        Uri.parse('https://h/rest/stream?id=7'),
        cacheFile: cacheFile,
      );
      final follower = LockCacheFollowerSource(leader);
      expect(
        await RenderCache.renderInputOf(leader),
        'https://h/rest/stream?id=7',
      );
      expect(
        await RenderCache.renderInputOf(follower),
        'https://h/rest/stream?id=7',
      );
      cacheFile.writeAsBytesSync([1]); // the .part was renamed: complete
      expect(await RenderCache.renderInputOf(leader), cacheFile.path);
      expect(await RenderCache.renderInputOf(follower), cacheFile.path);
    });
  });

  group('verifyFrames', () {
    test('within 1 % or 1 s passes, a 3 s track with 1 s rounding passes', () {
      verifyFrames(
        frames: 48000 * 3,
        sampleRate: 48000,
        sourceDuration: const Duration(seconds: 3),
        speed: 1,
      );
      verifyFrames(
        frames: (48000 * 3.9).round(),
        sampleRate: 48000,
        sourceDuration: const Duration(seconds: 3),
        speed: 1,
      );
      verifyFrames(
        frames: 48000 * 3600 + 400000,
        sampleRate: 48000,
        sourceDuration: const Duration(hours: 1),
        speed: 1,
      );
    });

    test('a zero-frame render of a short track fails', () {
      expect(
        () => verifyFrames(
          frames: 0,
          sampleRate: 48000,
          sourceDuration: const Duration(milliseconds: 800),
          speed: 1,
        ),
        throwsA(isA<RenderFailed>()),
      );
    });

    test('truncated or too long fails', () {
      expect(
        () => verifyFrames(
          frames: 48000 * 5,
          sampleRate: 48000,
          sourceDuration: const Duration(seconds: 10),
          speed: 1,
        ),
        throwsA(isA<RenderFailed>()),
      );
      expect(
        () => verifyFrames(
          frames: 48000 * 3600 - 2000000,
          sampleRate: 48000,
          sourceDuration: const Duration(hours: 1),
          speed: 1,
        ),
        throwsA(isA<RenderFailed>()),
      );
    });

    test('speed divides the expectation', () {
      verifyFrames(
        frames: 48000 * 8,
        sampleRate: 48000,
        sourceDuration: const Duration(seconds: 10),
        speed: 1.25,
      );
      expect(
        () => verifyFrames(
          frames: 48000 * 10,
          sampleRate: 48000,
          sourceDuration: const Duration(seconds: 10),
          speed: 1.25,
        ),
        throwsA(isA<RenderFailed>()),
      );
    });
  });

  group('spec', () {
    test('identity is RG 0 dB, EQ off and speed 1', () {
      expect(const RenderSpec(rgDb: 0).isIdentity, isTrue);
      expect(const RenderSpec(rgDb: -1).isIdentity, isFalse);
      expect(const RenderSpec(rgDb: 0, speed: 1.25).isIdentity, isFalse);
    });

    test('levels inside the identity band are one spec', () {
      const a = RenderSpec(rgDb: 0.0003);
      const b = RenderSpec(rgDb: -0.0004);
      expect(a.isIdentity, isTrue);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(const RenderSpec(rgDb: 0.0006), isNot(a));
      expect(const RenderSpec(rgDb: 0.0006).isIdentity, isFalse);
    });
  });

  group('review fixes', () {
    test('close waits for a job retain() already cancelled', () async {
      final gate = Completer<void>();
      fake = _Fake(gate: gate, cleansUpOnCancel: false);
      cache = make();
      final a = await job('s1');
      a.result.ignore();
      unawaited(cache.retain({})); // A leaves _jobs, its engine still unwinds
      var closed = false;
      final closing = cache.close().then((_) => closed = true);
      await pumpEventQueue();
      expect(closed, isFalse, reason: 'engine still running');
      expect(fake.calls.single.part.existsSync(), isTrue);
      gate.complete();
      await closing;
      expect(files(), isEmpty);
    });

    test(
      'A -> B -> A while the old engine unwinds starts a new render',
      () async {
        final gate = Completer<void>();
        fake = _Fake(gate: gate, cleansUpOnCancel: false);
        cache = make();
        final a1 = await job('A');
        a1.result.ignore();
        final b = await job('B');
        final retained = cache.retain({b.key});
        final a2 = await job('A');
        expect(fake.calls, hasLength(3), reason: 'not the cancelled job again');
        final second = fake.calls.last;
        expect(second.out.path, isNot(fake.calls.first.out.path));
        gate.complete();
        await retained;
        expect(second.part.existsSync(), isTrue);
        second.finish();
        expect((await a2.result).file.existsSync(), isTrue);
      },
    );

    test('sweeping job 1 leaves job 10 of the same key alone', () async {
      final x = await job('x'); // id 0
      final a = await job('s1'); // id 1
      final stray = File('${dir.path}/${a.key}-10.wav')..writeAsBytesSync([1]);
      await cache.retain({x.key});
      await expectLater(a.result, throwsA(isA<RenderCancelled>()));
      expect(stray.existsSync(), isTrue);
    });

    test('a finished job no longer counts against free space', () async {
      final est = RenderCache.estimateBytes(_dur, 1);
      final a = await job('done');
      fake.calls.single.finish();
      await a.result;
      free = 2 * est + (1 << 30);
      expect(await admit(), isTrue);
    });

    test('the 2 GiB cap sits between 11184 s and 11185 s', () async {
      expect(await admit(duration: const Duration(seconds: 11184)), isTrue);
      expect(await admit(duration: const Duration(seconds: 11185)), isFalse);
    });

    test(
      'two concurrent jobs with room for one: exactly one is admitted',
      () async {
        final est = RenderCache.estimateBytes(_dur, 1);
        free = 2 * est + (1 << 30) + est; // one copy window, not two
        final r = await Future.wait([admit(), admit()]);
        expect(r.where((x) => x), hasLength(1));
        expect(fake.calls, hasLength(1));
      },
    );

    test('an urgent job is not queued behind a long running one', () async {
      await job('long', duration: const Duration(hours: 2));
      await job('next'); // not urgent: held back
      expect(fake.calls, hasLength(1));
      await job('now', urgent: true);
      expect(fake.calls, hasLength(2));
    });

    test('asking again urgently promotes a queued job', () async {
      await job('long', duration: const Duration(hours: 2));
      await job('next');
      expect(fake.calls, hasLength(1));
      await job('next', urgent: true);
      expect(fake.calls, hasLength(2));
    });

    test('an urgent job is still refused without disk room', () async {
      free = 0;
      expect(
        await cache.job(
          songId: 'x',
          input: '/m/a.flac',
          spec: _rg,
          duration: _dur,
          urgent: true,
        ),
        isNull,
      );
    });

    test('hold is false once the last holder released the file', () async {
      final a = await job('s1');
      fake.calls.single.finish();
      final file = (await a.result).file;
      expect(cache.hold(file), isTrue); // bridge
      final again = await job('s1'); // Back to the finished track
      expect(identical(await again.result, await a.result), isTrue);
      await cache.release(file); // bridge lets go: refs 0, deleted
      expect(cache.hold(file), isFalse); // the deck is too late
      expect(file.existsSync(), isFalse);
      expect(cache.hold(File('/never/rendered.wav')), isFalse);
    });

    test('a .tmp leftover is never reused either', () async {
      final key = RenderCache.keyOf(
        songId: 's1',
        input: '/m/a.flac',
        spec: _rg,
      );
      dir.createSync(recursive: true);
      final left = File('${dir.path}/$key-0.wav.tmp')..writeAsBytesSync([1]);
      await job('s1');
      expect(fake.calls.single.out.path, isNot(endsWith('$key-0.wav')));
      expect(left.existsSync(), isTrue);
    });
  });

  group('StallWatchdog', () {
    test('fires only after a full timeout without progress', () {
      fakeAsync((async) {
        var stalls = 0;
        final w = StallWatchdog(const Duration(seconds: 60), () => stalls++);
        // A long track on a slow link: progress every 50 s for 10 minutes.
        for (var i = 0; i < 12; i++) {
          async.elapse(const Duration(seconds: 50));
          w.kick();
        }
        expect(stalls, 0);
        async.elapse(const Duration(seconds: 59));
        expect(stalls, 0);
        async.elapse(const Duration(seconds: 1));
        expect(stalls, 1);
        w.stop();
      });
    });

    test('stop cancels it', () {
      fakeAsync((async) {
        var stalls = 0;
        StallWatchdog(const Duration(seconds: 5), () => stalls++).stop();
        async.elapse(const Duration(minutes: 1));
        expect(stalls, 0);
      });
    });

    test('stop is terminal: a late kick does not re-arm it', () {
      fakeAsync((async) {
        var stalls = 0;
        final w = StallWatchdog(const Duration(seconds: 5), () => stalls++)
          ..stop()
          ..kick();
        async.elapse(const Duration(minutes: 1));
        expect(stalls, 0);
        w.stop();
      });
    });
  });
}
