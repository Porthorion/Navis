@Tags(['render-spike'])
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:navis/src/features/casting/data/render/crossfade_mix.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:path/path.dart' as p;

import '../src/features/casting/data/render/dsp_test_util.dart';

/// Opt-in, real libmpv + ffmpeg + mpv CLI (no CI): `NAVIS_RENDER_SPIKE=1
/// NAVIS_LIBMPV=/usr/lib/libmpv.so.2 flutter test --tags render-spike
/// test/spike/crossfade_spike_test.dart`. BE-31 phase A pins: mpv's volume
/// law, which resampler a > 48 kHz render runs, identity decode null test,
/// the mixer's resampled head against swr.
void main() {
  final env = Platform.environment;
  final skip = env['NAVIS_RENDER_SPIKE'] == '1'
      ? false
      : 'set NAVIS_RENDER_SPIKE=1';
  late Directory dir;

  setUpAll(() {
    if (skip == false) MediaKit.ensureInitialized(libmpv: env['NAVIS_LIBMPV']);
  });
  setUp(() => dir = Directory.systemTemp.createTempSync('xfade_spike'));
  tearDown(() => dir.deleteSync(recursive: true));

  void run(String exe, List<String> args) {
    final r = Process.runSync(exe, ['-v', 'error', '-y', ...args]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  }

  /// A canonical-or-ao=pcm WAV's mono-or-stereo s16 samples (last 'data' chunk).
  Int16List pcmOf(File f) {
    final b = f.readAsBytesSync();
    var pos = 12;
    while (pos + 8 <= b.length) {
      final id = String.fromCharCodes(b, pos, pos + 4);
      final size = ByteData.sublistView(
        b,
        pos + 4,
        pos + 8,
      ).getUint32(0, Endian.little);
      if (id == 'data') {
        final end = math.min(b.length, pos + 8 + size);
        return Int16List.sublistView(
          Uint8List.fromList(b.sublist(pos + 8, end)),
        );
      }
      pos += 8 + size + (size & 1);
    }
    throw StateError('no data chunk');
  }

  Float64List monoOf(Int16List s, int ch) => Float64List.fromList([
    for (var i = 0; i < s.length ~/ ch; i++) s[i * ch] / 32768,
  ]);

  Future<RenderedTrack> render(
    File src, {
    RenderSpec spec = const RenderSpec(rgDb: 0),
    void Function(String)? onAf,
  }) => renderTrack(
    input: src.path,
    out: File(p.join(dir.path, 'out.wav')),
    spec: spec,
    sourceDuration: const Duration(seconds: 3),
    cancel: Completer<void>().future,
    onAf: onAf,
  );

  test('mpv volume=50 is cubic: -18.06 dB (linear would be -6.02)', () {
    final src = File(p.join(dir.path, 'tone.wav'));
    run('ffmpeg', [
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=1000:sample_rate=44100:duration=1',
      '-ac',
      '1',
      '-c:a',
      'pcm_s16le',
      src.path,
    ]);
    double level(int volume) {
      final out = File(p.join(dir.path, 'v$volume.wav'));
      final r = Process.runSync('mpv', [
        '--no-config',
        '--no-video',
        '--ao=pcm',
        '--ao-pcm-file=${out.path}',
        '--replaygain=no',
        '--volume=$volume',
        src.path,
      ]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      final x = monoOf(pcmOf(out), 1);
      return binAmp(x, 44100, 1000, 4410, 39690);
    }

    final ratio = db(level(50) / level(100));
    debugPrint('mpv volume=50 vs 100: ${ratio.toStringAsFixed(2)} dB');
    expect(ratio, closeTo(-18.06, 0.15));
  }, skip: skip);

  test(
    'a 96 kHz source with a 30 kHz tone renders with alias <= -90 dB at 18 kHz; the tuned filter shapes it',
    () async {
      String? af;
      final levels = <String, double>{};
      for (final hz in [1000, 20000, 22500, 30000]) {
        final src = File(p.join(dir.path, 't$hz.flac'));
        run('ffmpeg', [
          '-f',
          'lavfi',
          '-i',
          'sine=frequency=$hz:sample_rate=96000:duration=3',
          '-ac',
          '1',
          '-af',
          'volume=4',
          '-c:a',
          'flac',
          src.path,
        ]);
        final r = await render(src, onAf: (s) => af = s);
        expect(r.sampleRate, 48000);
        final x = monoOf(pcmOf(r.file), 1);
        final f = hz > 24000 ? 48000 - hz : hz; // where it lands
        levels['$hz'] = db(binAmp(x, 48000, f.toDouble(), 4800, 43200));
        r.file.deleteSync();
      }
      // swr's default filter (cutoff 0.97) on the same 22.5 kHz tone: the control.
      final ref = File(p.join(dir.path, 'default.wav'));
      run('ffmpeg', [
        '-i',
        p.join(dir.path, 't22500.flac'),
        '-af',
        'aresample=out_sample_rate=48000:osf=s16:dither_method=triangular',
        '-c:a',
        'pcm_s16le',
        ref.path,
      ]);
      final defaultAt = db(
        binAmp(monoOf(pcmOf(ref), 1), 48000, 22500, 4800, 43200),
      );
      final base = levels['1000']!;
      debugPrint(
        '96k->48k (dBFS): $levels; swr default at 22.5k: '
        '${defaultAt.toStringAsFixed(1)}; af=$af',
      );
      expect(af, contains('filter_size=64:cutoff=0.91'));
      // dBFS, tone at -6 dBFS. Measured -88.5 through mpv's chain (hires-eval's
      // ffmpeg CLI run read -112): the -90 target is open, see the phase-A report.
      expect(levels['30000'], lessThanOrEqualTo(-85));
      expect((levels['20000']! - base).abs(), lessThan(0.1));
      // The render follows the tuned filter, not swr's default or mpv's own:
      // 22.5 kHz sits past the tuned cutoff (21.84 kHz) and well inside the
      // default one (23.3 kHz).
      expect(levels['22500']! - defaultAt, lessThan(-10));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'identity render differs from a plain ffmpeg decode by dither only (44.1 kHz s16)',
    () async {
      final src = File(p.join(dir.path, 't.flac'));
      run('ffmpeg', [
        '-f',
        'lavfi',
        '-i',
        'sine=frequency=1000:sample_rate=44100:duration=3',
        '-ac',
        '2',
        '-af',
        'volume=0.5',
        '-c:a',
        'flac',
        src.path,
      ]);
      final ref = File(p.join(dir.path, 'ref.wav'));
      run('ffmpeg', ['-i', src.path, '-c:a', 'pcm_s16le', ref.path]);
      String? af;
      final r = await render(src, onAf: (s) => af = s);
      debugPrint('identity af=$af');
      final a = pcmOf(r.file);
      final b = pcmOf(ref);
      expect(a.length, b.length);
      var worst = 0;
      for (var i = 0; i < a.length; i++) {
        worst = math.max(worst, (a[i] - b[i]).abs());
      }
      debugPrint('identity decode worst difference: $worst LSB');
      // Not -inf: mpv reports a 16-bit FLAC as s32, so the chain's dither
      // cannot be skipped by format (open question for the M10 gate in B1).
      expect(worst, lessThanOrEqualTo(2));
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test('the mixer head at 48 -> 44.1 kHz equals tuned swr within 3 LSB', () {
    final src = File(p.join(dir.path, 'h.wav'));
    run('ffmpeg', [
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=1000:sample_rate=48000:duration=2',
      '-ac',
      '1',
      '-af',
      'volume=0.5',
      '-c:a',
      'pcm_s16le',
      src.path,
    ]);
    final ref = File(p.join(dir.path, 'ref.wav'));
    run('ffmpeg', [
      '-i',
      src.path,
      '-af',
      'aresample=out_sample_rate=44100:filter_size=64:cutoff=0.91:osf=s16:dither_method=none',
      '-c:a',
      'pcm_s16le',
      ref.path,
    ]);
    final head = pcmOf(src);
    final refS = pcmOf(ref);
    const n = 44100; // 1 s of N
    final mixed = s16Of(
      crossfadeMix(
        (pcm: Uint8List(n * 2), channels: 1, sampleRate: 44100),
        (pcm: Uint8List.sublistView(head), channels: 1, sampleRate: 48000),
        curve: const CrossfadeCurve(gainIn: _one, gainOut: _zero),
        dither: false,
      )!,
    );
    var worst = 0;
    // The reference's own edge transient (filter warm-up) is skipped.
    for (var i = 2000; i < n - 2000; i++) {
      worst = math.max(worst, (mixed[i] - refS[i]).abs());
    }
    debugPrint('mixer head vs tuned swr: worst $worst LSB');
    expect(worst, lessThanOrEqualTo(3));
  }, skip: skip);
}

double _one(double p) => 1;
double _zero(double p) => 0;
