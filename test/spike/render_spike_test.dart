@Tags(['render-spike'])
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:path/path.dart' as p;

/// Opt-in, real libmpv + ffmpeg (no CI): `NAVIS_RENDER_SPIKE=1
/// NAVIS_LIBMPV=/path/libmpv.so.2 flutter test --tags render-spike
/// test/spike/render_spike_test.dart`, under `flock /tmp/navis-heavy.lock`.
void main() {
  final env = Platform.environment;
  final skip = env['NAVIS_RENDER_SPIKE'] == '1'
      ? false
      : 'set NAVIS_RENDER_SPIKE=1';
  late Directory dir;
  late Directory out;

  // setUpAll runs even when every test is skipped; CI has no libmpv.
  setUpAll(() {
    if (skip == false) MediaKit.ensureInitialized(libmpv: env['NAVIS_LIBMPV']);
  });
  setUp(() {
    dir = Directory(
      p.join(env['HOME']!, '.cache', 'agent-tmp', 'be15-r1-a', 'real'),
    )..createSync(recursive: true);
    out = Directory(p.join(dir.path, 'out'))..createSync();
  });
  tearDown(() => out.deleteSync(recursive: true));

  File tone(String name, {int rate = 44100, int seconds = 3, int ch = 2}) {
    final f = File(p.join(dir.path, name));
    if (f.existsSync()) return f;
    final r = Process.runSync('ffmpeg', [
      ...['-v', 'error', '-y', '-f', 'lavfi', '-i'],
      'sine=frequency=1000:sample_rate=$rate:duration=$seconds',
      ...['-ac', '$ch', '-c:a', 'flac', f.path],
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return f;
  }

  Future<RenderedTrack> render(
    File src, {
    RenderSpec spec = const RenderSpec(rgDb: -6),
    Future<void>? cancel,
    String? input,
    Duration duration = const Duration(seconds: 3),
  }) => renderTrack(
    input: input ?? src.path,
    out: File(p.join(out.path, 'a.wav')),
    spec: spec,
    sourceDuration: duration,
    cancel: cancel ?? Completer<void>().future,
    stallTimeout: const Duration(seconds: 60),
  );

  ByteData header(File f) => ByteData.sublistView(
    Uint8List.fromList(f.readAsBytesSync().sublist(0, 44)),
  );

  test(
    'renders a canonical 44-byte 16-bit WAV with the s16 dither tail',
    () async {
      String? af;
      final kicks = <String>[];
      final r = await renderTrack(
        input: tone('t44.flac').path,
        out: File(p.join(out.path, 'a.wav')),
        spec: const RenderSpec(rgDb: -6),
        sourceDuration: const Duration(seconds: 3),
        cancel: Completer<void>().future,
        onAf: (a) => af = a,
        onKick: kicks.add,
      );
      // The stall watchdog is fed by the position stream during an untimed
      // ao=pcm render, not only by the one audioParams event.
      expect(kicks, contains('position'), reason: '$kicks');
      final h = header(r.file);
      expect(af, contains('aresample=osf=s16:dither_method=triangular'));
      expect(r.sampleRate, 44100);
      expect(h.getUint16(20, Endian.little), 1);
      expect(h.getUint16(34, Endian.little), 16);
      expect(r.file.lengthSync(), 44 + h.getUint32(40, Endian.little));
      expect(
        (r.duration - const Duration(seconds: 3)).abs().inMilliseconds,
        lessThan(100),
      );
      expect(out.listSync().map((e) => p.basename(e.path)), ['a.wav']);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'a 96 kHz source comes out at 48 kHz',
    () async {
      final r = await render(tone('t96.flac', rate: 96000));
      expect(r.sampleRate, 48000);
      expect(header(r.file).getUint32(24, Endian.little), 48000);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'speed 1.25 shortens the render',
    () async {
      final r = await render(
        tone('t44.flac'),
        spec: const RenderSpec(rgDb: 0, speed: 1.25),
      );
      expect((r.duration.inMilliseconds - 2400).abs(), lessThan(150));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'more than two channels is refused',
    () async {
      await expectLater(
        render(tone('t6.flac', ch: 6)),
        throwsA(isA<RenderFailed>()),
      );
      expect(out.listSync(), isEmpty);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'an unopenable input fails fast and leaves nothing',
    () async {
      await expectLater(
        render(File('x'), input: p.join(dir.path, 'missing.flac')),
        throwsA(isA<RenderFailed>()),
      );
      expect(out.listSync(), isEmpty);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'cancel while the player is still opening (server never answers)',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final held = <Socket>[];
      server.listen(held.add); // accepts, never answers
      addTearDown(() async {
        for (final s in held) {
          s.destroy();
        }
        await server.close();
      });
      final c = Completer<void>();
      final run = render(
        File('x'),
        input: 'http://127.0.0.1:${server.port}/a.flac',
        cancel: c.future,
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      c.complete();
      await expectLater(
        run.timeout(const Duration(seconds: 10)),
        throwsA(isA<RenderCancelled>()),
      );
      expect(out.listSync(), isEmpty);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'cancel before start and mid-render throw RenderCancelled, no files',
    () async {
      final src = tone('t44.flac');
      await expectLater(
        render(src, cancel: Future.value()),
        throwsA(isA<RenderCancelled>()),
      );
      // ~2 s of work for a 30 min track: cancel once the .part grows.
      final c = Completer<void>();
      final run = render(
        tone('long.flac', seconds: 1800),
        cancel: c.future,
        duration: const Duration(minutes: 30),
      );
      final part = File(p.join(out.path, 'a.wav.part'));
      while (!part.existsSync() || part.lengthSync() < 1 << 20) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      c.complete();
      await expectLater(run, throwsA(isA<RenderCancelled>()));
      expect(out.listSync(), isEmpty);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
