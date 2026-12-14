import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:navis/src/features/casting/data/render/crossfade_mix.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';

/// Mixes the last fade of [out] with the first fade of [incoming] (both
/// canonical 44-byte 16-bit WAVs from the render cache) into the bytes that
/// replace [out]'s tail slot. Formats come from the files' headers. Throws
/// when a file is unreadable, too short or in a format the mixer cannot take
/// (a short mixed-rate head is an [ArgumentError]): the deck's lock catches
/// everything and serves the plain tail.
Future<Uint8List?> mixRenderedFiles(
  RenderedTrack out,
  RenderedTrack incoming,
  Duration fade, {
  CrossfadeCurve curve = CrossfadeCurve.cubic,
}) async {
  final seconds = fade.inMicroseconds / Duration.microsecondsPerSecond;
  final a = await _format(out.file);
  final b = await _format(incoming.file);
  final fOut = crossfadeFrames(seconds, a.rate);
  if (a.frames < fOut) throw StateError('tail shorter than the fade');
  // Filter margin for a head of another rate (see crossfadeMix), rounded up.
  final ratio = b.rate / a.rate;
  final want =
      (fOut * ratio).ceil() +
      (a.rate == b.rate ? 0 : (96 * math.max(1, ratio)).ceil());
  final take = math.min(want, b.frames);
  final tail = await _read(out.file, a, a.frames - fOut, fOut);
  final head = await _read(incoming.file, b, 0, take);
  final mixed = await crossfadeMixIsolated(
    (pcm: tail, channels: a.channels, sampleRate: a.rate),
    (pcm: head, channels: b.channels, sampleRate: b.rate),
    curve: curve,
  );
  // The slot replaces N's last fOut frames byte for byte; a mix in another
  // layout or length would corrupt the served file.
  if (mixed != null && mixed.length != fOut * a.channels * 2) {
    throw StateError(
      'mixed tail ${mixed.length} B, want ${fOut * a.channels * 2}',
    );
  }
  return mixed;
}

typedef _Fmt = ({int channels, int rate, int frames});

Future<_Fmt> _format(File file) async {
  final raf = await file.open();
  try {
    final h = ByteData.sublistView(await raf.read(44));
    if (h.lengthInBytes < 44) throw const FormatException('short WAV header');
    final channels = h.getUint16(22, Endian.little);
    final rate = h.getUint32(24, Endian.little);
    final dataLen = await raf.length() - 44;
    return (channels: channels, rate: rate, frames: dataLen ~/ (channels * 2));
  } finally {
    await raf.close();
  }
}

Future<Uint8List> _read(File file, _Fmt f, int frame, int count) async {
  final raf = await file.open();
  try {
    await raf.setPosition(44 + frame * f.channels * 2);
    return await raf.read(count * f.channels * 2);
  } finally {
    await raf.close();
  }
}
