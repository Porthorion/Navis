import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:navis/src/features/casting/data/render/pcm_wav.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart'
    show playerRequestPolicy;

const _channel = MethodChannel('com.navis.just_audio/render');

/// How long a deck waits for a render before it plays the track untouched.
// ponytail: no cold-render p95 measured yet; plan 7 says clamp(1.5 x p95, 8-20 s),
// so the ceiling until the emulator gate (BE-32 C) gives data.
const androidRenderDeadline = Duration(seconds: 20);

/// [renderTrack] on Android: the native engine (`NavisRenderAndroid`, channel
/// `com.navis.just_audio/render`) decodes [input] (`content:`, `file:`, a path
/// or http(s)) and writes a canonical 16-bit WAV to `<out>.part`; the same
/// canonical copy, frame check and rename as the desktop render follow.
/// [out] is unique per job, so its path is the engine's job id. [cancel]
/// sends `cancel` and waits for the engine's `cancelled` reply before the
/// files are removed ([RenderCancelled]); every other failure is a
/// [RenderFailed] carrying the engine's code.
Future<RenderedTrack> androidRenderTrack({
  required String input,
  required File out,
  required RenderSpec spec,
  required Duration sourceDuration,
  required Future<void> cancel,
}) async {
  final part = File('${out.path}.part');
  final tmp = File('${out.path}.tmp');
  final job = out.path;
  var cancelled = false;
  var running = false; // the engine has the job and has not answered
  unawaited(
    cancel.then((_) async {
      cancelled = true;
      if (!running) return;
      try {
        await _channel.invokeMethod<void>('cancel', {'job': job});
      } on Object catch (_) {
        // The render's own reply (or its failure) ends the job.
      }
    }),
  );
  void checkCancelled() {
    if (cancelled) throw RenderCancelled();
  }

  try {
    await out.parent.create(recursive: true);
    checkCancelled(); // a cancel that raced the dir must not start the engine
    final eq = spec.eq;
    final Map<Object?, Object?>? result;
    try {
      running = true;
      result = await _channel.invokeMapMethod<Object?, Object?>('render', {
        'job': job,
        'input': input,
        'part': part.path,
        'ua': playerRequestPolicy(desktop: false).userAgent,
        'rgDb': spec.rgDb,
        'speed': spec.speed,
        if (eq != null && eq.enabled) 'eq': eq.toMap(),
      });
    } finally {
      running = false;
    }
    checkCancelled();
    final code = result?['code'];
    if (code != 'ok') throw RenderFailed('engine: $code');
    final info = await canonicalizePcmWav(
      part,
      tmp,
      checkCancelled: checkCancelled,
    );
    if (info.channels > 2) throw const RenderFailed('channels');
    verifyFrames(
      frames: info.frames,
      sampleRate: info.sampleRate,
      sourceDuration: sourceDuration,
      speed: spec.speed,
    );
    checkCancelled();
    await tmp.rename(out.path);
    return (
      file: out,
      duration: Duration(
        microseconds: info.frames * 1000000 ~/ info.sampleRate,
      ),
      sampleRate: info.sampleRate,
    );
  } on RenderCancelled {
    rethrow;
  } on RenderFailed {
    rethrow;
  } on Object catch (e) {
    if (cancelled) throw RenderCancelled();
    throw RenderFailed(e is PlatformException ? 'engine: ${e.code}' : '$e');
  } finally {
    for (final f in [part, tmp]) {
      try {
        if (f.existsSync()) f.deleteSync();
      } on FileSystemException catch (_) {}
    }
  }
}
