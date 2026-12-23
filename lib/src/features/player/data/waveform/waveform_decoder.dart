import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';
import 'package:navis/src/features/player/data/waveform/waveform_peaks.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const _androidChannel = MethodChannel('com.navis.just_audio/render');
const _iosChannel = MethodChannel('com.navis.app/waveform');

/// Desktop peaks decode at this rate (channels kept): a ~5 MB temp WAV per
/// 5 minutes instead of ~50 MB, and 100 ms buckets are 800 frames.
const _desktopRate = 8000;

/// [renderTrack]'s shape as far as the decoder uses it (tests inject a fake).
typedef WaveformRender = Future<RenderedTrack> Function({
  required String input,
  required File out,
  required RenderSpec spec,
  required Duration sourceDuration,
  required Future<void> cancel,
  int maxRate,
});

/// What to decode for a stored song: its file path, or the `content:` URI of
/// an Android SAF download. Null when this platform cannot read it.
String? waveformInputFor(CachedTracksTableData track) =>
    PlaybackSourceResolver.isSafLocator(track) &&
        defaultTargetPlatform != TargetPlatform.android
    ? null
    : track.filePath;

var _jobs = 0;

/// Decodes [input] (a path or `content:` URI) into 100 ms RMS/peak buckets
/// with the platform's engine: Android's native render engine and iOS's
/// `WaveformReader` (both `peaks`), desktop's headless libmpv into an 8 kHz
/// temp WAV scanned in an isolate. Null on every failure, a container the
/// platform cannot read, a cancel ([cancel] completing) and a decode whose
/// length is not [duration]'s; the caller tells a cancel from a failure
/// itself, and nothing is left on disk.
Future<WaveformPeaks?> decodeWaveform({
  required String input,
  required Duration duration,
  required Future<void> cancel,
  @visibleForTesting WaveformRender render = renderTrack,
  @visibleForTesting Future<Directory> Function()? tempDirectory,
}) async {
  try {
    final peaks = switch (defaultTargetPlatform) {
      TargetPlatform.android => await _native(_androidChannel, input, cancel),
      TargetPlatform.iOS => await _native(_iosChannel, input, cancel),
      TargetPlatform.linux ||
      TargetPlatform.windows ||
      TargetPlatform.macOS => await _desktop(
        input,
        duration,
        cancel,
        render,
        tempDirectory ?? _supportTemp,
      ),
      _ => null,
    };
    if (peaks != null && !peaks.matchesDuration(duration.inMilliseconds)) {
      return null;
    }
    return peaks;
  } on Object catch (error) {
    if (error is! RenderCancelled) {
      AppLogger.debug('Waveform decode failed: ${error.runtimeType}.');
    }
    return null;
  }
}

Future<Directory> _supportTemp() async => Directory(
  p.join((await getApplicationSupportDirectory()).path, 'waveforms', 'tmp'),
);

Future<WaveformPeaks?> _native(
  MethodChannel channel,
  String input,
  Future<void> cancel,
) async {
  final job = 'peaks-${_jobs++}';
  var running = true;
  unawaited(
    cancel.then((_) async {
      if (!running) return;
      try {
        await channel.invokeMethod<void>('cancel', {'job': job});
      } on Object catch (_) {
        // The job's own reply ends it.
      }
    }),
  );
  try {
    final reply = await channel.invokeMapMethod<Object?, Object?>('peaks', {
      'job': job,
      'input': input,
    });
    final bytes = reply?['peaks'];
    final frames = reply?['frames'];
    final rate = reply?['sampleRate'];
    if (reply?['code'] != 'ok' ||
        bytes is! Uint8List ||
        frames is! int ||
        rate is! int ||
        rate <= 0) {
      return null;
    }
    final count = bytes.length ~/ 2;
    return WaveformPeaks(
      rms: Uint8List.fromList([for (var i = 0; i < count; i++) bytes[2 * i]]),
      peak: Uint8List.fromList([
        for (var i = 0; i < count; i++) bytes[2 * i + 1],
      ]),
      durationMs: (frames * 1000 / rate).round(),
    );
  } finally {
    running = false;
  }
}

Future<WaveformPeaks?> _desktop(
  String input,
  Duration duration,
  Future<void> cancel,
  WaveformRender render,
  Future<Directory> Function() tempDirectory,
) async {
  final dir = await tempDirectory();
  final out = File(p.join(dir.path, 'peaks-${_jobs++}.wav'));
  try {
    final rendered = await render(
      input: input,
      out: out,
      spec: const RenderSpec(rgDb: 0),
      sourceDuration: duration,
      cancel: cancel,
      maxRate: _desktopRate,
    );
    final path = rendered.file.path;
    return await Isolate.run(() => scanWav(File(path)));
  } finally {
    for (final f in [out, File('${out.path}.part'), File('${out.path}.tmp')]) {
      try {
        if (f.existsSync()) f.deleteSync();
      } on FileSystemException catch (_) {}
    }
  }
}
