import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// The file's header does not match its length (yet): libmpv's `ao=pcm`
/// writes the final sizes only when it closes the file, so a reader that
/// got here before that can retry.
class PcmNotFinal extends FormatException {
  const new(super.message);
}

/// The canonical 44-byte header of a 16-bit PCM WAV with [dataLen] data bytes
/// (every renderer was tested with this form; slices write their own).
Uint8List pcmWavHeader({
  required int channels,
  required int sampleRate,
  required int dataLen,
}) {
  final blockAlign = channels * 2;
  return (ByteData(44)
        ..setUint32(0, 0x46464952, Endian.little) // RIFF
        ..setUint32(4, 36 + dataLen, Endian.little)
        ..setUint32(8, 0x45564157, Endian.little) // WAVE
        ..setUint32(12, 0x20746d66, Endian.little) // fmt
        ..setUint32(16, 16, Endian.little)
        ..setUint16(20, 1, Endian.little)
        ..setUint16(22, channels, Endian.little)
        ..setUint32(24, sampleRate, Endian.little)
        ..setUint32(28, sampleRate * blockAlign, Endian.little)
        ..setUint16(32, blockAlign, Endian.little)
        ..setUint16(34, 16, Endian.little)
        ..setUint32(36, 0x61746164, Endian.little) // data
        ..setUint32(40, dataLen, Endian.little))
      .buffer
      .asUint8List();
}

/// Bytes `[from, to)` of the virtual file `header ++ file[skip..]`: a
/// head-trimmed slice of a canonical WAV with its own [header].
Stream<List<int>> Function(int from, int to) wavSliceOpener(
  File file,
  Uint8List header, {
  required int skip,
}) => (from, to) async* {
  if (from < header.length) {
    yield header.sublist(from, math.min(to, header.length));
  }
  if (to > header.length) {
    final f = math.max(from, header.length) - header.length;
    yield* file.openRead(skip + f, skip + to - header.length);
  }
};

/// Copies the 16-bit PCM data chunk of a libmpv `ao=pcm` file (it writes a
/// 68-byte WAVE_FORMAT_EXTENSIBLE header) behind a canonical 44-byte header
/// into [dst], the form every renderer was tested with. The source's header
/// sizes must equal its file size: a crashed or full-disk render leaves
/// placeholders, and that is a [FormatException]. [checkCancelled] runs
/// between 1 MiB blocks and aborts the copy by throwing.
Future<({int channels, int sampleRate, int frames})> canonicalizePcmWav(
  File src,
  File dst, {
  void Function()? checkCancelled,
}) async {
  final input = await src.open();
  try {
    final fileLen = await input.length();
    final head = await input.read(math.min(fileLen, 4096));
    final h = ByteData.sublistView(head);
    if (head.length < 12) throw const PcmNotFinal('header not written yet');
    if (String.fromCharCodes(head, 0, 4) != 'RIFF' ||
        String.fromCharCodes(head, 8, 12) != 'WAVE') {
      throw const FormatException('not a RIFF/WAVE file');
    }
    if (h.getUint32(4, Endian.little) != fileLen - 8) {
      throw const PcmNotFinal('RIFF size differs from the file size');
    }
    int? channels;
    int? rate;
    int? bits;
    int? dataStart;
    int? dataLen;
    var pos = 12;
    while (pos + 8 <= head.length) {
      final id = String.fromCharCodes(head, pos, pos + 4);
      final size = h.getUint32(pos + 4, Endian.little);
      if (id == 'fmt ' && pos + 8 + 16 <= head.length) {
        final tag = h.getUint16(pos + 8, Endian.little);
        channels = h.getUint16(pos + 10, Endian.little);
        rate = h.getUint32(pos + 12, Endian.little);
        bits = h.getUint16(pos + 22, Endian.little);
        if (tag != 1 && tag != 0xfffe) throw const FormatException('not PCM');
      } else if (id == 'data') {
        dataStart = pos + 8;
        dataLen = size;
        break;
      }
      pos += 8 + size + (size & 1);
    }
    if (channels == null ||
        channels < 1 ||
        rate == null ||
        rate < 1 ||
        bits != 16 ||
        dataStart == null) {
      throw const FormatException('expected a 16-bit PCM WAV');
    }
    final blockAlign = channels * 2;
    if (dataLen! != fileLen - dataStart) {
      throw const PcmNotFinal('data size differs from the file size');
    }
    if (dataLen == 0 || dataLen % blockAlign != 0) {
      throw const FormatException('data size is not whole frames');
    }
    final header = pcmWavHeader(
      channels: channels,
      sampleRate: rate,
      dataLen: dataLen,
    );
    final out = await dst.open(mode: FileMode.write);
    try {
      await out.writeFrom(header);
      await input.setPosition(dataStart);
      var left = dataLen;
      while (left > 0) {
        checkCancelled?.call();
        final block = await input.read(math.min(left, 1 << 20));
        if (block.isEmpty) throw const FormatException('file ended early');
        await out.writeFrom(block);
        left -= block.length;
      }
    } finally {
      await out.close();
    }
    return (
      channels: channels,
      sampleRate: rate,
      frames: dataLen ~/ blockAlign,
    );
  } finally {
    await input.close();
  }
}
