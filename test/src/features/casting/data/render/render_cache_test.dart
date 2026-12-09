// ignore_for_file: experimental_member_use, the rolling cache is the contract under test.
import 'dart:async';
import 'dart:io';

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
  new({this.cleansUpOnCancel = true});
  final bool cleansUpOnCancel;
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
      cancel.then((_) {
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

  ({String key, Future<RenderedTrack> result}) job(
    String song, {
    String input = '/m/a.flac',
    RenderSpec spec = _rg,
    Duration duration = _dur,
  }) => cache.job(songId: song, input: input, spec: spec, duration: duration);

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
      final a = job('s1');
      final b = job('s1');
      expect(b.key, a.key);
      expect(fake.calls, hasLength(1));
      fake.calls.single.finish();
      expect((await a.result).file, (await b.result).file);
      expect(fake.calls.single.input, '/m/a.flac');
    });

    test('song, input, spec and output rate all change the key', () {
      final keys = {
        job('s1').key,
        job('s2').key,
        job('s1', input: '/other/a.flac').key, // same basename, other dir
        job('s1', input: 'https://h/a?id=1').key,
        job('s1', input: 'https://h/a?id=2').key,
        job('s1', spec: const RenderSpec(rgDb: -5)).key,
        job('s1', spec: const RenderSpec(rgDb: -6, speed: 1.25)).key,
        cache
            .job(
              songId: 's1',
              input: '/m/a.flac',
              spec: _rg,
              duration: _dur,
              sampleRate: 44100,
            )
            .key,
      };
      expect(keys, hasLength(8));
    });

    test(
      'a failed engine surfaces RenderFailed and a retry renders again',
      () async {
        final a = job('s1');
        fake.calls.single.fail();
        await expectLater(a.result, throwsA(isA<RenderFailed>()));
        await pumpEventQueue();
        expect(files(), isEmpty);
        job('s1');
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
      final a = job('s1');
      await expectLater(a.result, throwsA(isA<RenderFailed>()));
      expect(fake.calls, isEmpty);
    });
  });

  group('paths', () {
    test('a leftover of an earlier session is never reused', () {
      final key = RenderCache.keyOf(
        songId: 's1',
        input: '/m/a.flac',
        spec: _rg,
      );
      dir.createSync(recursive: true);
      final leftover = File('${dir.path}/$key-0.wav')..writeAsBytesSync([1]);
      job('s1'); // this cache's ids restart at 0
      expect(fake.calls.single.out.path, isNot(leftover.path));
    });
  });

  group('retain and cancel', () {
    test(
      'retain cancels jobs outside the set and deletes their .part',
      () async {
        fake = _Fake(cleansUpOnCancel: false); // the cache sweeps, not the fake
        cache = make();
        final a = job('s1');
        final b = job('s2');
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
      final a = job('s1');
      final call = fake.calls.single;
      final retained = cache.retain({});
      call.finish(); // engine won the race
      await expectLater(a.result, throwsA(isA<RenderCancelled>()));
      await retained;
      expect(files(), isEmpty);
    });

    test('a queued (not started) job cancels without files', () async {
      job('big', duration: const Duration(hours: 2));
      final next = job('next');
      expect(fake.calls, hasLength(1)); // serialized behind the long one
      await cache.retain({job('big', duration: const Duration(hours: 2)).key});
      await expectLater(next.result, throwsA(isA<RenderCancelled>()));
      expect(fake.calls, hasLength(1));
    });

    test('A -> B -> A: the restarted A keeps its own .part', () async {
      fake = _Fake(cleansUpOnCancel: false);
      cache = make();
      final a1 = job('A');
      final b = job('B');
      await cache.retain({b.key});
      await expectLater(a1.result, throwsA(isA<RenderCancelled>()));
      final a2 = job('A');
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
      final a = job('s1');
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
      job('s1'); // gone: renders again
      expect(fake.calls, hasLength(2));
    });

    test('a finished unheld job outside the retain set is deleted', () async {
      final a = job('s1');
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
      final a = job('s1');
      fake.calls.single.finish();
      final file = (await a.result).file;
      cache.hold(file);
      Process.runSync('chmod', ['555', dir.path]);
      await cache.release(file); // refs 0 -> delete fails
      expect(file.existsSync(), isTrue);
      Process.runSync('chmod', ['755', dir.path]);
      final again = job('s1');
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
        final a = job('s1');
        var closed = false;
        final closing = cache.close().then((_) => closed = true);
        await expectLater(a.result, throwsA(isA<RenderCancelled>()));
        await closing;
        expect(closed, isTrue);
        expect(files(), isEmpty);
        await expectLater(job('s2').result, throwsA(isA<RenderCancelled>()));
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
      final a = job('long', duration: long);
      final b = job('next');
      expect(fake.calls, hasLength(1));
      fake.calls.single.finish();
      await a.result;
      await pumpEventQueue();
      expect(fake.calls, hasLength(2));
      fake.calls.last.finish();
      await b.result;
    });

    test('a long job also waits for a running short one', () async {
      job('short');
      job('long', duration: const Duration(hours: 2));
      expect(fake.calls, hasLength(1));
    });

    test('two short jobs run together', () {
      job('s1');
      job('s2');
      expect(fake.calls, hasLength(2));
    });
  });

  group('admit', () {
    Future<bool> admit({
      Duration? duration = _dur,
      double speed = 1,
      int? channels = 2,
      bool live = false,
    }) => cache.admit(
      duration: duration,
      speed: speed,
      channels: channels,
      live: live,
    );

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
      expect(await admit(), isTrue);
      job('running');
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
  });
}
