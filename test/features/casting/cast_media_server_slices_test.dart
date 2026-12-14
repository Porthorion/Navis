import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/render/pcm_wav.dart';
import 'package:path/path.dart' as p;

typedef _Reply = ({int status, Map<String, String> headers, List<int> body});

Future<_Reply> _get(Uri url, {String? range}) async {
  final client = HttpClient()..autoUncompress = false;
  try {
    final req = await client.getUrl(url)
      ..followRedirects = false;
    if (range != null) req.headers.set('range', range);
    final res = await req.close();
    final body = <int>[];
    await res.forEach(body.addAll);
    final h = <String, String>{};
    res.headers.forEach((n, v) => h[n] = v.join(','));
    return (status: res.statusCode, headers: h, body: body);
  } finally {
    client.close(force: true);
  }
}

/// Starts a GET and counts the body bytes as they arrive.
class _Pull {
  new(this.url, {String? range}) {
    unawaited(_run(range));
  }
  final Uri url;
  final received = <int>[];
  final done = Completer<void>();
  Future<void> _run(String? range) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(url);
      if (range != null) req.headers.set('range', range);
      final res = await req.close();
      await res.forEach(received.addAll);
    } on HttpException {
      // The session closing at the end of the test cuts a paced socket.
    } finally {
      client.close(force: true);
      done.complete();
    }
  }
}

const _frames = 60000; // stereo 16-bit: 240 000 data bytes
const _wavLen = 44 + _frames * 4;
int _all(int _) => _wavLen;
int _none(int _) => 0;
int _fifty(int _) => 50000;

void main() {
  late Directory tmp;
  late CastMediaSession session;
  late File wav;
  late Uint8List wavBytes;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('cast_slices_test');
    final listener = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(listener.close);
    session = await CastMediaServer.openSession(
      renderer: InternetAddress.loopbackIPv4,
      rendererPort: listener.port,
    );
    addTearDown(session.close);
    final data = Uint8List(_frames * 4);
    for (var i = 0; i < data.length; i++) {
      data[i] = (i * 7 + i ~/ 251) & 0xff;
    }
    wavBytes = Uint8List.fromList([
      ...pcmWavHeader(channels: 2, sampleRate: 44100, dataLen: data.length),
      ...data,
    ]);
    wav = File(p.join(tmp.path, 'n.wav'))..writeAsBytesSync(wavBytes);
  });
  tearDown(() => tmp.delete(recursive: true));

  Stream<List<int>> Function(int, int) whole() =>
      (from, to) => wav.openRead(from, to);

  group('slices', () {
    test(
      'a head-trimmed slice serves its own header and the file tail',
      () async {
        const trim = 10000; // frames
        const data = _frames - trim;
        final header = pcmWavHeader(
          channels: 2,
          sampleRate: 44100,
          dataLen: data * 4,
        );
        final url = session.registerSlices(
          'wav',
          length: 44 + data * 4,
          open: wavSliceOpener(wav, header, skip: 44 + trim * 4),
        );
        final r = await _get(url);
        expect(r.status, 200);
        expect(r.body.length, 44 + data * 4);
        expect(r.headers['content-length'], '${44 + data * 4}');
        final h = ByteData.sublistView(
          Uint8List.fromList(r.body.sublist(0, 44)),
        );
        expect(h.getUint32(40, Endian.little), data * 4); // data size
        expect(h.getUint32(4, Endian.little), r.body.length - 8); // RIFF size
        expect(r.body.sublist(44), wavBytes.sublist(44 + trim * 4));
      },
    );

    test(
      'Range: inside the header, at the slice start, in the tail, 416',
      () async {
        const trim = 100;
        const data = _frames - trim;
        final header = pcmWavHeader(
          channels: 2,
          sampleRate: 44100,
          dataLen: data * 4,
        );
        const total = 44 + data * 4;
        final url = session.registerSlices(
          'wav',
          length: total,
          open: wavSliceOpener(wav, header, skip: 44 + trim * 4),
        );
        final virtual = Uint8List.fromList([
          ...header,
          ...wavBytes.sublist(44 + trim * 4),
        ]);
        var r = await _get(url, range: 'bytes=10-30');
        expect(r.status, 206);
        expect(r.body, virtual.sublist(10, 31));
        r = await _get(url, range: 'bytes=40-60'); // header into data
        expect(r.body, virtual.sublist(40, 61));
        r = await _get(url, range: 'bytes=44-99');
        expect(r.body, virtual.sublist(44, 100));
        r = await _get(url, range: 'bytes=${total - 100}-');
        expect(r.body, virtual.sublist(total - 100));
        expect(
          r.headers['content-range'],
          'bytes ${total - 100}-${total - 1}/$total',
        );
        r = await _get(url, range: 'bytes=$total-');
        expect(r.status, 416);
      },
    );

    group('tail slot', () {
      const tailStart = 150000;
      final mixed = Uint8List.fromList(
        List.generate(_wavLen - tailStart, (i) => 255 - (i & 0xff)),
      );

      test('composite = file[0, tailStart) + the locked bytes', () async {
        final url = session.registerSlices(
          'wav',
          length: _wavLen,
          open: whole(),
          tail: CastTail(start: tailStart, lock: () async => mixed),
        );
        final r = await _get(url);
        expect(r.body.sublist(0, tailStart), wavBytes.sublist(0, tailStart));
        expect(r.body.sublist(tailStart), mixed);
        expect(r.headers['content-length'], '$_wavLen');
      });

      test('a plain lock (null) serves the own tail of the file', () async {
        final url = session.registerSlices(
          'wav',
          length: _wavLen,
          open: whole(),
          tail: CastTail(start: tailStart, lock: () async => null),
        );
        expect((await _get(url)).body, wavBytes);
      });

      test('a failing or wrong-sized lock falls back to plain, once', () async {
        var calls = 0;
        final url = session.registerSlices(
          'wav',
          length: _wavLen,
          open: whole(),
          tail: CastTail(
            start: tailStart,
            lock: () async {
              calls++;
              throw StateError('mixer failed');
            },
          ),
        );
        expect((await _get(url)).body, wavBytes);
        expect(
          (await _get(url, range: 'bytes=$tailStart-')).body,
          wavBytes.sublist(tailStart),
        );
        expect(calls, 1);
      });

      test(
        'the lock fires once for concurrent tail reads and is memoized',
        () async {
          var calls = 0;
          final gate = Completer<void>();
          final url = session.registerSlices(
            'wav',
            length: _wavLen,
            open: whole(),
            tail: CastTail(
              start: tailStart,
              lock: () async {
                calls++;
                await gate.future;
                return mixed;
              },
            ),
          );
          final replies = [
            for (var i = 0; i < 3; i++)
              _get(url, range: 'bytes=${tailStart + i}-'),
          ];
          await Future<void>.delayed(const Duration(milliseconds: 100));
          gate.complete();
          for (final (i, r) in (await Future.wait(replies)).indexed) {
            expect(r.body, mixed.sublist(i));
          }
          expect((await _get(url)).body.sublist(tailStart), mixed);
          expect(calls, 1);
        },
      );

      test('a lock is not fired by reads before the tail', () async {
        var calls = 0;
        final url = session.registerSlices(
          'wav',
          length: _wavLen,
          open: whole(),
          tail: CastTail(
            start: tailStart,
            lock: () async {
              calls++;
              return mixed;
            },
          ),
        );
        await _get(url, range: 'bytes=0-${tailStart - 1}');
        expect(calls, 0);
      });

      test(
        're-opening in the last 64 KiB after the lock serves the locked bytes',
        () async {
          var far = true;
          final url = session.registerSlices(
            'wav',
            length: _wavLen,
            open: whole(),
            tail: CastTail(start: tailStart, lock: () async => mixed),
            pacing: CastPacing(
              allowedEnd: (_) => _wavLen,
              farFromTail: () => far,
            ),
          );
          const reopen = _wavLen - 40000; // inside the last 64 KiB
          // Unlocked and far: a probe, plain, no lock.
          var r = await _get(url, range: 'bytes=$reopen-');
          expect(r.body, wavBytes.sublist(reopen));
          // The playhead arrives: the first tail read locks.
          far = false;
          r = await _get(url, range: 'bytes=$reopen-');
          expect(r.body, mixed.sublist(reopen - tailStart));
          // Locked: the same re-open is mixed whatever the playhead says.
          far = true;
          r = await _get(url, range: 'bytes=$reopen-');
          expect(r.body, mixed.sublist(reopen - tailStart));
        },
      );

      test('a probe never locks (unlocked and far from the tail)', () async {
        var calls = 0;
        final url = session.registerSlices(
          'wav',
          length: _wavLen,
          open: whole(),
          tail: CastTail(
            start: tailStart,
            lock: () async {
              calls++;
              return mixed;
            },
          ),
          pacing: CastPacing(allowedEnd: (_) => 0, farFromTail: () => true),
        );
        // Not even waited for: allowedEnd is 0 and the answer is immediate.
        final r = await _get(
          url,
          range: 'bytes=${_wavLen - 100}-',
        ).timeout(const Duration(seconds: 2));
        expect(r.body, wavBytes.sublist(_wavLen - 100));
        expect(calls, 0);
      });

      test(
        'a wrong-sized lock (short or long) is plain, length intact',
        () async {
          for (final size in [mixed.length - 1, mixed.length + 1]) {
            var calls = 0;
            final url = session.registerSlices(
              'wav',
              length: _wavLen,
              open: whole(),
              tail: CastTail(
                start: tailStart,
                lock: () async {
                  calls++;
                  return Uint8List(size);
                },
              ),
            );
            final r = await _get(url);
            expect(r.headers['content-length'], '$_wavLen');
            expect(r.body, wavBytes);
            expect(calls, 1);
          }
        },
      );

      test(
        'a lock that never completes times out to plain, slot freed',
        () async {
          var calls = 0;
          final url = session.registerSlices(
            'wav',
            length: _wavLen,
            open: whole(),
            tail: CastTail(
              start: tailStart,
              lock: () {
                calls++;
                return Completer<Uint8List?>().future;
              },
              lockTimeout: const Duration(milliseconds: 200),
            ),
            pacing: const CastPacing(
              allowedEnd: _all,
              maxWait: Duration(milliseconds: 200),
            ),
          );
          final r = await _get(url).timeout(const Duration(seconds: 5));
          expect(r.body, wavBytes);
          expect(
            (await _get(url, range: 'bytes=$tailStart-')).body,
            wavBytes.sublist(tailStart),
          ); // memoized: no second wait
          expect(calls, 1);
        },
      );

      test(
        'a lock slower than pacing.maxWait still mixes (lockTimeout)',
        () async {
          final url = session.registerSlices(
            'wav',
            length: _wavLen,
            open: whole(),
            tail: CastTail(
              start: tailStart,
              lock: () async {
                await Future<void>.delayed(const Duration(milliseconds: 500));
                return mixed;
              },
              lockTimeout: const Duration(seconds: 3),
            ),
            pacing: const CastPacing(
              allowedEnd: _all,
              maxWait: Duration(milliseconds: 100),
            ),
          );
          final r = await _get(url);
          expect(r.body.sublist(tailStart), mixed);
        },
      );

      test(
        'a non-current token (always far) probes the tail, no lock',
        () async {
          var calls = 0;
          final url = session.registerSlices(
            'wav',
            length: _wavLen,
            open: whole(),
            tail: CastTail(
              start: tailStart,
              lock: () async {
                calls++;
                return mixed;
              },
            ),
            pacing: CastPacing(
              allowedEnd: (_) =>
                  tailStart, // a prefetched next: held at the tail
              farFromTail: () => true,
            ),
          );
          final r = await _get(
            url,
            range: 'bytes=${_wavLen - 1000}-',
          ).timeout(const Duration(seconds: 2));
          expect(r.body, wavBytes.sublist(_wavLen - 1000));
          expect(calls, 0);
        },
      );

      test(
        'a client that hangs up in a pacing wait never fires the lock',
        () async {
          var calls = 0;
          final url = session.registerSlices(
            'wav',
            length: _wavLen,
            open: whole(),
            tail: CastTail(
              start: tailStart,
              lock: () async {
                calls++;
                return mixed;
              },
            ),
            pacing: const CastPacing(
              allowedEnd: _none,
              poll: Duration(milliseconds: 20),
              maxWait: Duration(milliseconds: 800),
            ),
          );
          final client = HttpClient();
          final req = await client.getUrl(url)
            ..headers.set('range', 'bytes=$tailStart-');
          unawaited(req.close().then<void>((_) {}, onError: (Object _) {}));
          await Future<void>.delayed(const Duration(milliseconds: 200));
          client.close(force: true);
          await Future<void>.delayed(const Duration(milliseconds: 1300));
          expect(calls, 0);
        },
      );

      test('a slice carries its own tail slot (row 29)', () async {
        const trim = 12000;
        const fOut = 8000;
        const data = _frames - trim;
        final header = pcmWavHeader(
          channels: 2,
          sampleRate: 44100,
          dataLen: data * 4,
        );
        const length = 44 + data * 4;
        const start = 44 + (data - fOut) * 4; // tailStart in the slice's frames
        final slotBytes = Uint8List.fromList(List.filled(length - start, 0x5a));
        final url = session.registerSlices(
          'wav',
          length: length,
          open: wavSliceOpener(wav, header, skip: 44 + trim * 4),
          tail: CastTail(start: start, lock: () async => slotBytes),
        );
        final r = await _get(url);
        expect(r.body.length, length);
        expect(r.body.sublist(0, 44), header);
        expect(
          r.body.sublist(44, start),
          wavBytes.sublist(44 + trim * 4, 44 + trim * 4 + (start - 44)),
        );
        expect(r.body.sublist(start), slotBytes);
        expect(
          ByteData.sublistView(Uint8List.fromList(r.body.sublist(0, 44)))
              .getUint32(40, Endian.little),
          length - 44,
        );
      });
    });

    group('pacing', () {
      Future<void> settle([int ms = 150]) =>
          Future<void>.delayed(Duration(milliseconds: ms));

      test('holds past the allowance and releases as it grows', () async {
        var allowed = 50000;
        final url = session.registerSlices(
          'wav',
          length: _wavLen,
          open: whole(),
          pacing: CastPacing(
            allowedEnd: (_) => allowed,
            poll: const Duration(milliseconds: 5),
            maxWait: const Duration(seconds: 30),
          ),
        );
        final pull = _Pull(url);
        await settle();
        expect(pull.received.length, 50000);
        allowed = 120000;
        await settle();
        expect(pull.received.length, 120000);
        allowed = _wavLen;
        await pull.done.future.timeout(const Duration(seconds: 5));
        expect(pull.received, wavBytes);
      });

      test(
        'requestStart beyond the playhead gets its own lead (row 25)',
        () async {
          const playhead = 1000;
          const lead = 30000;
          final url = session.registerSlices(
            'wav',
            length: _wavLen,
            open: whole(),
            pacing: CastPacing(
              allowedEnd: (start) => math.max(playhead, start) + lead,
              poll: const Duration(milliseconds: 5),
              maxWait: const Duration(seconds: 30),
            ),
          );
          final pull = _Pull(url, range: 'bytes=100000-');
          await settle();
          expect(pull.received.length, lead);
          expect(pull.received, wavBytes.sublist(100000, 100000 + lead));
        },
      );

      test('a client that hangs up mid-body closes the file at once', () async {
        int openFds() => Directory('/proc/self/fd').listSync().where((e) {
          try {
            return Link(e.path).resolveSymbolicLinksSync() == wav.path;
          } on Object {
            return false;
          }
        }).length;
        final url = session.registerSlices(
          'wav',
          length: _wavLen,
          open: whole(),
          pacing: const CastPacing(
            allowedEnd: _fifty,
            poll: Duration(milliseconds: 20),
            maxWait: Duration(seconds: 5),
          ),
        );
        final client = HttpClient();
        final res = await (await client.getUrl(url)).close();
        var got = 0;
        final sub = res.listen((b) => got += b.length, onError: (Object _) {});
        await settle();
        expect(got, 50000);
        expect(openFds(), 1);
        client.close(force: true);
        await sub.cancel();
        await settle(300);
        expect(openFds(), 0); // well before maxWait
      }, skip: !Platform.isLinux);

      test('a hard cap per wait serves, a chunk at a time', () async {
        final url = session.registerSlices(
          'wav',
          length: _wavLen,
          open: whole(),
          pacing: CastPacing(
            allowedEnd: (_) => 0, // a playhead that never moves (paused)
            poll: const Duration(milliseconds: 5),
            maxWait: const Duration(milliseconds: 120),
          ),
        );
        final pull = _Pull(url);
        await settle(60);
        expect(pull.received, isEmpty);
        await settle(120);
        expect(pull.received, isNotEmpty);
        expect(pull.received.length, lessThan(_wavLen)); // still paced
        final first = pull.received.length;
        await settle(150);
        expect(pull.received.length, greaterThan(first));
        expect(pull.received, wavBytes.sublist(0, pull.received.length));
      });

      test('a non-current allowance stops at tailStart; the capped read locks plain (row 23)', () async {
        const tailStart = 150000;
        var calls = 0;
        final url = session.registerSlices(
          'wav',
          length: _wavLen,
          open: whole(),
          tail: CastTail(
            start: tailStart,
            lock: () async {
              calls++;
              return null; // not current: plain
            },
          ),
          pacing: CastPacing(
            allowedEnd: (_) => tailStart,
            poll: const Duration(milliseconds: 5),
            maxWait: const Duration(milliseconds: 250),
          ),
        );
        final pull = _Pull(url);
        await settle(150);
        expect(pull.received.length, tailStart);
        expect(calls, 0);
        await settle(250);
        expect(calls, 1);
        expect(pull.received.length, greaterThan(tailStart));
        expect(
          pull.received.sublist(tailStart),
          wavBytes.sublist(tailStart, pull.received.length),
        );
      });
    });
  });
}
