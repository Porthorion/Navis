import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;

/// Which stored file a waveform belongs to: the `cached_tracks` row's song id,
/// byte size and format. A re-download at another quality is a new key.
///
/// `cached_tracks` has no server or account column (its primary key is the
/// song id alone), so neither does the key.
class WaveformKey {
  const WaveformKey({
    required this.songId,
    required this.fileSize,
    required this.format,
  });

  final String songId;
  final int fileSize;
  final String format;

  /// `<sha1 of the song id>-<size>-<format>.nwf`. Hashing keeps any song id
  /// (slashes, `*`, 300 characters) a valid name on every OS. The name is
  /// part of the stored contract: later versions must keep it.
  String get fileName =>
      '${sha1.convert(utf8.encode(songId))}-$fileSize-'
      '${format.replaceAll(RegExp(r'[^A-Za-z0-9]'), '_')}.nwf';

  @override
  bool operator ==(Object other) =>
      other is WaveformKey &&
      other.songId == songId &&
      other.fileSize == fileSize &&
      other.format == format;

  @override
  int get hashCode => Object.hash(songId, fileSize, format);
}

/// One byte on a -60..0 dB scale: 0 is silence (and anything quieter than
/// -60 dB), 255 is full scale. [v] is a linear amplitude in [-1, 1].
int waveformByte(double v) {
  final a = v.abs();
  if (a == 0) return 0;
  final scaled = (20 * math.log(a) / math.ln10 + 60) / 60;
  return (scaled.clamp(0.0, 1.0) * 255).round();
}

/// Loudness over time: one RMS byte and one peak byte per [bucketMs].
class WaveformPeaks {
  const WaveformPeaks({
    this.bucketMs = 100,
    required this.rms,
    required this.peak,
    required this.durationMs,
  });

  final int bucketMs;
  final Uint8List rms;
  final Uint8List peak;

  /// Decoded audio length, not the bucket count times [bucketMs] (the last
  /// bucket is usually partial).
  final int durationMs;

  int get count => rms.length;

  /// A decode that stopped early or ran on (a cut transcode) is not this
  /// song's waveform: it must be within max(2 s, 2 %) of the song.
  bool matchesDuration(int songDurationMs) {
    if (songDurationMs <= 0) return false;
    final tolerance = math.max(2000, songDurationMs * 0.02);
    return (durationMs - songDurationMs).abs() <= tolerance;
  }

  /// [bars] display heights in 0..1, each the loudest bucket of the buckets
  /// it spans (at least one, so more bars than buckets repeat). The bytes are
  /// dB, so each is converted to linear amplitude first; a dB scale would draw
  /// every song as a flat wall.
  ///
  /// Contrast, from the track's own spread: normally the bars are divided by
  /// the track's 95th percentile and curved (`^0.7`), so a quiet intro reads
  /// lower than a chorus. When the p10..p98 range is under 6 dB (a limited
  /// master) it is stretched to 0.15..1 instead, but a span under 3 dB counts
  /// as 3 dB so a flat track does not show fake structure. Silence (byte 0)
  /// and no buckets give zeros.
  List<double> barHeights(int bars) {
    final out = List<double>.filled(bars < 0 ? 0 : bars, 0);
    if (count == 0 || out.isEmpty) return out;
    final lin = List<double>.filled(out.length, 0);
    for (var i = 0; i < out.length; i++) {
      final start = i * count ~/ out.length;
      final end = math.min(
        math.max((i + 1) * count ~/ out.length, start + 1),
        count,
      );
      var max = 0;
      for (var j = start; j < end; j++) {
        if (rms[j] > max) max = rms[j];
      }
      // Byte 0 is "-60 dB or quieter": true silence, not a quiet note.
      lin[i] = max == 0
          ? 0
          : math.pow(10, (max / 255 * 60 - 60) / 20) as double;
    }
    final sorted = [...lin]..sort();
    double at(double q) => sorted[(q * (sorted.length - 1)).round()];
    final p10 = at(0.10);
    final p98 = at(0.98);
    if (p98 <= 0) return out;
    // A silent p10 is an infinite spread: always the plain contrast path.
    final spreadDb = p10 <= 0
        ? double.infinity
        : 20 * math.log(p98 / p10) / math.ln10;
    if (spreadDb < 6) {
      final lo = spreadDb < 3 ? p98 / math.pow(10, 3 / 20) : p10;
      for (var i = 0; i < out.length; i++) {
        final t = ((lin[i] - lo) / (p98 - lo)).clamp(0.0, 1.0);
        out[i] = math.pow(0.15 + 0.85 * t, 0.7) as double;
      }
    } else {
      // The floor keeps a near-silent track from being scaled up to full.
      final ref = math.max(at(0.95), 0.003);
      for (var i = 0; i < out.length; i++) {
        out[i] = math.pow((lin[i] / ref).clamp(0.0, 1.0), 0.7) as double;
      }
    }
    return out;
  }
}

/// Folds interleaved signed 16-bit PCM into [WaveformPeaks], any chunk size.
class PeakAccumulator {
  PeakAccumulator({
    required this.channels,
    required this.sampleRate,
    this.bucketMs = 100,
  }) : _framesPerBucket = math.max(1, sampleRate * bucketMs ~/ 1000);

  final int channels;
  final int sampleRate;
  final int bucketMs;
  final int _framesPerBucket;
  final _rms = BytesBuilder(copy: false);
  final _peak = BytesBuilder(copy: false);
  int _totalFrames = 0;
  int _bucketFrames = 0;
  double _sumSquares = 0;
  int _bucketPeak = 0;

  /// [pcm] holds whole frames: a multiple of [channels] samples.
  void add(Int16List pcm) {
    for (var i = 0; i + channels <= pcm.length; i += channels) {
      for (var c = 0; c < channels; c++) {
        final s = pcm[i + c];
        _sumSquares += s * s;
        final magnitude = s < 0 ? -s : s;
        if (magnitude > _bucketPeak) _bucketPeak = magnitude;
      }
      _totalFrames++;
      if (++_bucketFrames == _framesPerBucket) _closeBucket();
    }
  }

  void _closeBucket() {
    final samples = _bucketFrames * channels;
    final rms = math.sqrt(_sumSquares / samples) / 32768;
    _rms.addByte(waveformByte(rms));
    _peak.addByte(waveformByte(_bucketPeak / 32768));
    _bucketFrames = 0;
    _sumSquares = 0;
    _bucketPeak = 0;
  }

  /// Closes a partial last bucket and returns the result.
  WaveformPeaks finish() {
    if (_bucketFrames > 0) _closeBucket();
    return WaveformPeaks(
      bucketMs: bucketMs,
      rms: _rms.takeBytes(),
      peak: _peak.takeBytes(),
      durationMs: (_totalFrames * 1000 / sampleRate).round(),
    );
  }
}

WaveformPeaks bucketPcm16(
  Int16List pcm, {
  required int channels,
  required int sampleRate,
}) => (PeakAccumulator(
  channels: channels,
  sampleRate: sampleRate,
)..add(pcm)).finish();

/// Streams a 16-bit PCM WAV (what `renderTrack` writes) in chunks. Null when
/// the file is missing, not a WAV, or not 16-bit PCM. Pure Dart, safe to run
/// inside `Isolate.run`.
Future<WaveformPeaks?> scanWav(File file) async {
  RandomAccessFile? raf;
  try {
    raf = await file.open();
    final length = await raf.length();
    final head = await raf.read(12);
    if (head.length < 12 ||
        String.fromCharCodes(head.sublist(0, 4)) != 'RIFF' ||
        String.fromCharCodes(head.sublist(8, 12)) != 'WAVE') {
      return null;
    }
    int? channels;
    int? sampleRate;
    var position = 12;
    while (position + 8 <= length) {
      await raf.setPosition(position);
      final chunk = await raf.read(8);
      final id = String.fromCharCodes(chunk.sublist(0, 4));
      final size = ByteData.sublistView(chunk).getUint32(4, Endian.little);
      final body = position + 8;
      if (id == 'fmt ') {
        final fmt = ByteData.sublistView(await raf.read(16));
        final format = fmt.getUint16(0, Endian.little);
        channels = fmt.getUint16(2, Endian.little);
        sampleRate = fmt.getUint32(4, Endian.little);
        final bits = fmt.getUint16(14, Endian.little);
        if (format != 1 || bits != 16 || channels < 1 || sampleRate < 1) {
          return null;
        }
      } else if (id == 'data') {
        if (channels == null || sampleRate == null) return null;
        // A streamed WAV may leave the size 0 or 0xFFFFFFFF: read to the end.
        final remaining = length - body;
        final dataLength = size == 0 || size > remaining ? remaining : size;
        final frameBytes = channels * 2;
        final accumulator = PeakAccumulator(
          channels: channels,
          sampleRate: sampleRate,
        );
        await raf.setPosition(body);
        var left = dataLength - dataLength % frameBytes;
        final chunkBytes = frameBytes * 8192;
        while (left > 0) {
          final bytes = await raf.read(math.min(left, chunkBytes));
          if (bytes.isEmpty) break;
          final whole = bytes.length - bytes.length % frameBytes;
          // Copy so the view is 2-byte aligned whatever the read returned.
          final aligned = Uint8List.fromList(bytes.sublist(0, whole));
          accumulator.add(aligned.buffer.asInt16List(0, whole ~/ 2));
          left -= bytes.length;
        }
        return accumulator.finish();
      }
      position = body + size + (size.isOdd ? 1 : 0);
    }
    return null;
  } on FileSystemException {
    return null;
  } finally {
    await raf?.close();
  }
}

const _magic = 'NWF1';
const _version = 1;

/// The on-disk format, version 1 (little endian):
/// `NWF1`, version u8, bucketMs u16, count u32, durationMs u32, songId
/// (u16 length + UTF-8), fileSize u64, format (u8 length + UTF-8), then
/// `count` (rms, peak) byte pairs. Readers reject another magic or a newer
/// version and ignore trailing bytes, so later versions may append.
Uint8List encodeWaveform(WaveformKey key, WaveformPeaks peaks) {
  final id = utf8.encode(key.songId);
  final format = utf8.encode(key.format);
  if (id.length > 0xFFFF || format.length > 0xFF) {
    throw ArgumentError('waveform key too long');
  }
  final head = 15 + 2 + id.length + 8 + 1 + format.length;
  final out = Uint8List(head + peaks.count * 2);
  final view = ByteData.sublistView(out);
  out.setAll(0, _magic.codeUnits);
  view.setUint8(4, _version);
  view.setUint16(5, peaks.bucketMs, Endian.little);
  view.setUint32(7, peaks.count, Endian.little);
  view.setUint32(11, peaks.durationMs, Endian.little);
  var at = 15;
  view.setUint16(at, id.length, Endian.little);
  out.setAll(at += 2, id);
  at += id.length;
  view.setUint64(at, key.fileSize, Endian.little);
  view.setUint8(at += 8, format.length);
  out.setAll(at += 1, format);
  at += format.length;
  for (var i = 0; i < peaks.count; i++) {
    out[at++] = peaks.rms[i];
    out[at++] = peaks.peak[i];
  }
  return out;
}

/// A stored waveform with the identity it was written for.
typedef DecodedWaveform = ({WaveformKey key, WaveformPeaks peaks});

/// Null for anything short, corrupt, another magic or a newer version.
DecodedWaveform? parseWaveform(Uint8List bytes) {
  try {
    if (bytes.length < 15 || String.fromCharCodes(bytes, 0, 4) != _magic) {
      return null;
    }
    final view = ByteData.sublistView(bytes);
    if (view.getUint8(4) > _version) return null;
    final bucketMs = view.getUint16(5, Endian.little);
    final count = view.getUint32(7, Endian.little);
    final durationMs = view.getUint32(11, Endian.little);
    var at = 15;
    final idLength = view.getUint16(at, Endian.little);
    at += 2;
    final songId = utf8.decode(bytes.sublist(at, at + idLength));
    at += idLength;
    final fileSize = view.getUint64(at, Endian.little);
    at += 8;
    final formatLength = view.getUint8(at++);
    final format = utf8.decode(bytes.sublist(at, at + formatLength));
    at += formatLength;
    if (bucketMs == 0 || at + count * 2 > bytes.length) return null;
    final rms = Uint8List(count);
    final peak = Uint8List(count);
    for (var i = 0; i < count; i++) {
      rms[i] = bytes[at++];
      peak[i] = bytes[at++];
    }
    return (
      key: WaveformKey(songId: songId, fileSize: fileSize, format: format),
      peaks: WaveformPeaks(
        bucketMs: bucketMs,
        rms: rms,
        peak: peak,
        durationMs: durationMs,
      ),
    );
  } on Object {
    // RangeError, FormatException: a damaged file is just absent.
    return null;
  }
}
