import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/player/data/waveform/waveform_peaks.dart';

Int16List _sine(int frames, int channels, {int rate = 8000, double amp = 1}) {
  final out = Int16List(frames * channels);
  for (var i = 0; i < frames; i++) {
    final v = (math.sin(2 * math.pi * 440 * i / rate) * amp * 32767).round();
    for (var c = 0; c < channels; c++) {
      out[i * channels + c] = v;
    }
  }
  return out;
}

/// A canonical 44-byte-header 16-bit PCM WAV.
Uint8List _wav(Int16List pcm, {required int rate, required int channels}) {
  final data = pcm.buffer.asUint8List(pcm.offsetInBytes, pcm.lengthInBytes);
  final header = ByteData(44)
    ..setUint32(4, 36 + data.length, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, channels, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * channels * 2, Endian.little)
    ..setUint16(32, channels * 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, data.length, Endian.little);
  final bytes = header.buffer.asUint8List();
  bytes.setAll(0, 'RIFF'.codeUnits);
  bytes.setAll(8, 'WAVEfmt '.codeUnits);
  bytes.setAll(36, 'data'.codeUnits);
  return Uint8List.fromList([...bytes, ...data]);
}

WaveformPeaks _peaks(int count, {int durationMs = 0}) => WaveformPeaks(
  rms: Uint8List.fromList([for (var i = 0; i < count; i++) i % 256]),
  peak: Uint8List.fromList([for (var i = 0; i < count; i++) (i + 1) % 256]),
  durationMs: durationMs == 0 ? count * 100 : durationMs,
);

void main() {
  group('byte mapping', () {
    test('silence is 0, full scale 255, a full-scale sine RMS is 242', () {
      expect(waveformByte(0), 0);
      expect(waveformByte(1), 255);
      expect(waveformByte(math.sqrt1_2), 242);
      expect(waveformByte(0.0000001), 0);
      expect(waveformByte(2), 255);
    });
  });

  group('bucketPcm16', () {
    test('mono sine: 100 ms buckets, partial last bucket', () {
      // 8 kHz: 800 frames per bucket; 2.5 buckets of audio.
      final peaks = bucketPcm16(_sine(2000, 1), channels: 1, sampleRate: 8000);
      expect(peaks.count, 3);
      expect(peaks.bucketMs, 100);
      expect(peaks.durationMs, 250);
      expect(peaks.rms.first, closeTo(242, 1));
      expect(peaks.peak.first, 255);
      expect(peaks.rms.last, closeTo(242, 12));
    });

    test('stereo interleaved reads all channels, silent right is -6 dB', () {
      final mono = _sine(800, 1);
      final stereo = Int16List(1600);
      for (var i = 0; i < 800; i++) {
        stereo[i * 2] = mono[i];
      }
      final peaks = bucketPcm16(stereo, channels: 2, sampleRate: 8000);
      expect(peaks.count, 1);
      // RMS over both channels is 1/sqrt(2) of one channel: -3 dB more.
      expect(peaks.rms.single, closeTo(waveformByte(0.5), 2));
      expect(peaks.peak.single, 255);
    });

    test('silence and empty input', () {
      final silent = bucketPcm16(
        Int16List(1600),
        channels: 1,
        sampleRate: 8000,
      );
      expect(silent.rms, [0, 0]);
      expect(silent.peak, [0, 0]);
      final none = bucketPcm16(Int16List(0), channels: 1, sampleRate: 8000);
      expect(none.count, 0);
      expect(none.durationMs, 0);
    });

    test('chunked accumulation equals one pass', () {
      final pcm = _sine(2345, 2);
      final whole = bucketPcm16(pcm, channels: 2, sampleRate: 8000);
      final acc = PeakAccumulator(channels: 2, sampleRate: 8000)
        ..add(Int16List.sublistView(pcm, 0, 1001 * 2))
        ..add(Int16List.sublistView(pcm, 1001 * 2));
      final chunked = acc.finish();
      expect(chunked.rms, whole.rms);
      expect(chunked.peak, whole.peak);
      expect(chunked.durationMs, whole.durationMs);
    });
  });

  group('scanWav', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('navis_wf_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('equals the bucketer over the same samples', () async {
      final pcm = _sine(45000, 2, rate: 22050);
      final file = File('${dir.path}/a.wav')
        ..writeAsBytesSync(_wav(pcm, rate: 22050, channels: 2));
      final scanned = await scanWav(file);
      final expected = bucketPcm16(pcm, channels: 2, sampleRate: 22050);
      expect(scanned, isNotNull);
      expect(scanned!.rms, expected.rms);
      expect(scanned.peak, expected.peak);
      expect(scanned.durationMs, expected.durationMs);
    });

    test('skips extra chunks and tolerates an unset data size', () async {
      final pcm = _sine(1600, 1);
      final plain = _wav(pcm, rate: 8000, channels: 1);
      final list = Uint8List.fromList([
        ...plain.sublist(0, 36),
        ...'LIST'.codeUnits,
        4,
        0,
        0,
        0,
        1,
        2,
        3,
        4,
        ...plain.sublist(36),
      ]);
      ByteData.sublistView(list).setUint32(52, 0, Endian.little);
      final file = File('${dir.path}/b.wav')..writeAsBytesSync(list);
      final scanned = await scanWav(file);
      expect(scanned?.count, 2);
    });

    test('not a WAV, or not 16-bit PCM, is null', () async {
      final junk = File('${dir.path}/c.wav')..writeAsBytesSync([1, 2, 3]);
      expect(await scanWav(junk), isNull);
      expect(await scanWav(File('${dir.path}/missing.wav')), isNull);
      final float = _wav(_sine(800, 1), rate: 8000, channels: 1);
      ByteData.sublistView(float).setUint16(34, 32, Endian.little);
      final f32 = File('${dir.path}/d.wav')..writeAsBytesSync(float);
      expect(await scanWav(f32), isNull);
    });
  });

  group('encode / decode', () {
    const key = WaveformKey(
      songId: 'a/b c',
      fileSize: 5000000000,
      format: 'flac',
    );

    test('round trip keeps the identity and every byte', () {
      final source = _peaks(3000);
      final decoded = parseWaveform(encodeWaveform(key, source));
      expect(decoded, isNotNull);
      expect(decoded!.key, key);
      expect(decoded.peaks.rms, source.rms);
      expect(decoded.peaks.peak, source.peak);
      expect(decoded.peaks.durationMs, 300000);
      expect(decoded.peaks.bucketMs, 100);
    });

    test('header is NWF1, version 1, then the fixed fields', () {
      final bytes = encodeWaveform(key, _peaks(2, durationMs: 250));
      expect(String.fromCharCodes(bytes.sublist(0, 4)), 'NWF1');
      final view = ByteData.sublistView(bytes);
      expect(view.getUint8(4), 1);
      expect(view.getUint16(5, Endian.little), 100);
      expect(view.getUint32(7, Endian.little), 2);
      expect(view.getUint32(11, Endian.little), 250);
    });

    test('corrupt, short, wrong magic or newer version is null', () {
      final good = encodeWaveform(key, _peaks(10));
      expect(parseWaveform(Uint8List(0)), isNull);
      expect(parseWaveform(good.sublist(0, 10)), isNull);
      expect(parseWaveform(good.sublist(0, good.length - 1)), isNull);
      final magic = Uint8List.fromList(good)..[0] = 0x58;
      expect(parseWaveform(magic), isNull);
      final newer = Uint8List.fromList(good)..[4] = 2;
      expect(parseWaveform(newer), isNull);
    });

    test('trailing bytes are ignored', () {
      final good = encodeWaveform(key, _peaks(4));
      final padded = Uint8List.fromList([...good, 9, 9, 9]);
      expect(parseWaveform(padded)?.peaks.count, 4);
    });
  });

  group('barHeights', () {
    WaveformPeaks peaksOf(List<int> rms) => WaveformPeaks(
      rms: Uint8List.fromList(rms),
      peak: Uint8List(rms.length),
      durationMs: rms.length * 100,
    );
    // dB below full scale as a stored byte (0 dB = 255, -60 dB = 0).
    int db(double d) => ((d + 60) / 60 * 255).round();

    test('a bar takes the loudest bucket of its span', () {
      final p = peaksOf([
        for (var i = 0; i < 40; i++) i == 5 ? db(-6) : db(-30),
        // A few louder buckets so the p95 is not this one spike.
        for (var i = 0; i < 40; i++) db(-6),
      ]);
      final bars = p.barHeights(2);
      // Bar 0 spans the spike and the quiet run; it equals the loud bar.
      expect(bars[0], closeTo(bars[1], 0.001));
    });

    test('a quiet intro reads lower than the chorus, wide spread', () {
      final p = peaksOf([
        for (var i = 0; i < 100; i++) i < 30 ? db(-36) : db(-8),
      ]);
      final bars = p.barHeights(32);
      expect(bars.first, lessThan(0.4));
      expect(bars.last, closeTo(1.0, 0.001));
      expect(bars.every((b) => b >= 0 && b <= 1), isTrue);
    });

    test('a small spread is stretched (J) but a tiny one is capped', () {
      // 4 dB between the quiet and loud half: stretched to the full range.
      final small = peaksOf([
        for (var i = 0; i < 100; i++) i.isEven ? db(-10) : db(-14),
      ]).barHeights(100);
      expect(small.reduce(math.min), lessThan(0.3));
      expect(small.reduce(math.max), closeTo(1.0, 0.001));
      // Wide spread (I): 20 dB apart keeps its true ratio (0.1 linear).
      final wide = peaksOf([
        for (var i = 0; i < 100; i++) i.isEven ? db(-10) : db(-30),
      ]).barHeights(100);
      expect(wide[1], closeTo(math.pow(0.1, 0.7), 0.02));
      // A near-flat master (0.5 dB) stays near the top, not a stretched comb.
      final flat = peaksOf([
        for (var i = 0; i < 100; i++) i.isEven ? db(-6) : db(-6.5),
      ]).barHeights(100);
      expect(flat.reduce(math.min), greaterThan(0.6));
      expect(flat.reduce(math.max), closeTo(1.0, 0.001));
    });

    test('more bars than buckets repeats, zero bars and zero buckets', () {
      final p = peaksOf([db(-20), db(-20)]);
      expect(p.barHeights(4).length, 4);
      expect(p.barHeights(0), isEmpty);
      expect(peaksOf([]).barHeights(5), [0, 0, 0, 0, 0]);
    });

    test('all silence is zeros, no NaN', () {
      expect(peaksOf(List.filled(50, 0)).barHeights(8), everyElement(0.0));
    });
  });

  group('duration sanity', () {
    test('within max(2 s, 2 %) of the song passes', () {
      final p = _peaks(3000);
      expect(p.matchesDuration(300000), isTrue);
      expect(p.matchesDuration(305900), isTrue);
      expect(p.matchesDuration(306300), isFalse);
      expect(p.matchesDuration(240000), isFalse);
      final short = _peaks(100);
      expect(short.matchesDuration(11900), isTrue);
      expect(short.matchesDuration(12100), isFalse);
      expect(short.matchesDuration(0), isFalse);
    });
  });
}
