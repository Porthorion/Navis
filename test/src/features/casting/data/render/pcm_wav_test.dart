import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/render/pcm_wav.dart';

/// A WAV laid out like libmpv's ao=pcm: WAVE_FORMAT_EXTENSIBLE, 68-byte header.
Uint8List extensibleWav(
  List<int> data, {
  int channels = 2,
  int rate = 44100,
  int bits = 16,
  int format = 0xfffe,
  int? riffSize,
  int? dataSize,
}) {
  final b = ByteData(68 + data.length)
    ..setUint32(0, 0x46464952, Endian.little)
    ..setUint32(4, riffSize ?? 60 + data.length, Endian.little)
    ..setUint32(8, 0x45564157, Endian.little)
    ..setUint32(12, 0x20746d66, Endian.little)
    ..setUint32(16, 40, Endian.little)
    ..setUint16(20, format, Endian.little)
    ..setUint16(22, channels, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * channels * bits ~/ 8, Endian.little)
    ..setUint16(32, channels * bits ~/ 8, Endian.little)
    ..setUint16(34, bits, Endian.little)
    ..setUint16(36, 22, Endian.little)
    ..setUint16(38, bits, Endian.little)
    ..setUint32(40, 1, Endian.little)
    ..setUint32(60, 0x61746164, Endian.little)
    ..setUint32(64, dataSize ?? data.length, Endian.little);
  return b.buffer.asUint8List()..setRange(68, 68 + data.length, data);
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('pcm_wav_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<({File dst, ({int channels, int sampleRate, int frames}) info})>
  convert(Uint8List wav, {void Function()? check}) async {
    final src = File('${dir.path}/in.wav')..writeAsBytesSync(wav);
    final dst = File('${dir.path}/out.wav');
    final info = await canonicalizePcmWav(src, dst, checkCancelled: check);
    return (dst: dst, info: info);
  }

  test('copies the data chunk behind a canonical 44-byte header', () async {
    final data = List.generate(4000, (i) => i % 251);
    final r = await convert(extensibleWav(data));
    expect(r.info, (channels: 2, sampleRate: 44100, frames: 1000));
    final out = r.dst.readAsBytesSync();
    final h = ByteData.sublistView(out);
    expect(out.length, 44 + 4000);
    expect(String.fromCharCodes(out, 0, 4), 'RIFF');
    expect(h.getUint32(4, Endian.little), out.length - 8);
    expect(h.getUint16(20, Endian.little), 1); // plain PCM
    expect(h.getUint32(16, Endian.little), 16);
    expect(h.getUint32(28, Endian.little), 44100 * 4);
    expect(h.getUint16(34, Endian.little), 16);
    expect(String.fromCharCodes(out, 36, 40), 'data');
    expect(h.getUint32(40, Endian.little), 4000);
    expect(out.sublist(44), data);
  });

  test('a multi-block file streams through intact', () async {
    final data = List.generate((3 << 20) + 8, (i) => (i * 7) & 0xff);
    final r = await convert(extensibleWav(data, rate: 48000));
    expect(r.info.frames, data.length ~/ 4);
    expect(r.dst.readAsBytesSync().sublist(44), data);
  });

  test('plain 44-byte-style PCM format tag is accepted too', () async {
    final r = await convert(extensibleWav([1, 2, 3, 4], format: 1));
    expect(r.info.frames, 1);
  });

  test('header sizes must equal the file size', () {
    expect(
      convert(extensibleWav(List.filled(400, 0), dataSize: 800)),
      throwsFormatException,
    );
    expect(
      convert(extensibleWav(List.filled(400, 0), riffSize: 7)),
      throwsFormatException,
    );
  });

  test('not RIFF, 32-bit and truncated headers are rejected', () {
    expect(convert(Uint8List.fromList([1, 2, 3])), throwsFormatException);
    expect(
      convert(extensibleWav(List.filled(400, 0), bits: 32)),
      throwsFormatException,
    );
    expect(
      convert(extensibleWav(List.filled(400, 0)).sublist(0, 30)),
      throwsFormatException,
    );
  });

  test('a cancel check between blocks aborts the copy', () async {
    var blocks = 0;
    await expectLater(
      convert(
        extensibleWav(List.filled(3 << 20, 0)),
        check: () {
          if (++blocks > 1) throw StateError('cancelled');
        },
      ),
      throwsStateError,
    );
  });
}
