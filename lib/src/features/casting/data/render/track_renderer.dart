import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
// ignore_for_file: implementation_imports, the vendored player's own helpers
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:just_audio_media_kit/src/equalizer_chain.dart';
import 'package:just_audio_media_kit/src/set_property.dart';
import 'package:just_audio_media_kit/src/tls_options.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:media_kit/media_kit.dart';
import 'package:navis/src/features/casting/data/render/pcm_wav.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart'
    show playerRequestPolicy;

/// What a render does to the samples: ReplayGain level, equalizer and speed
/// (pitch is never rendered). Equal specs render the same bytes.
@immutable
class RenderSpec {
  const new({required this.rgDb, this.eq, this.speed = 1});

  final double rgDb;
  final EqualizerConfigurationMessage? eq;
  final double speed;

  /// Nothing to apply: the track is cast untouched (bit-perfect).
  bool get isIdentity =>
      _level == 0 && (eq == null || !eq!.enabled) && speed == 1;

  /// Levels inside the identity band are one level (also in [cacheKey]).
  double get _level => rgDb.abs() < 0.0005 ? 0 : rgDb;

  /// Stable across runs and isolates; part of the cache key.
  String get cacheKey =>
      '${_level.toStringAsFixed(4)}|$speed|${eq == null ? '' : jsonEncode(eq!.toMap())}';

  @override
  bool operator ==(Object other) =>
      other is RenderSpec && other.cacheKey == cacheKey;

  @override
  int get hashCode => cacheKey.hashCode;
}

/// A finished render: a canonical 44-byte-header 16-bit WAV; its duration is
/// renderer time (measured frames / sample rate, speed included).
typedef RenderedTrack = ({File file, Duration duration, int sampleRate});

class RenderCancelled implements Exception {
  @override
  String toString() => 'RenderCancelled';
}

/// The engine, disk, frame count or timeout made the render unusable.
class RenderFailed implements Exception {
  const new(this.reason);
  final String reason;
  @override
  String toString() => 'RenderFailed($reason)';
}

final _noEq = EqualizerConfigurationMessage(
  enabled: false,
  preampDb: 0,
  autoHeadroom: false,
  filters: const [],
);

final _tempoStage = RegExp('^@navis_tempo:scaletempo:scale=[^,]*,?');

/// The `af` string and `speed` property MediaKitPlayer writes for the same
/// inputs (`_compile` + `_withGain`); the parity test pins them together.
({String af, String speed}) renderAf({
  required double rgDb,
  required double speed,
  required double pitch,
  required double sampleRate,
  EqualizerConfigurationMessage? eq,
  required bool limiterSupported,
}) {
  final local = EqualizerChain.compile(
    eq ?? _noEq,
    speed: speed,
    pitch: pitch,
    sampleRate: sampleRate,
  );
  // mpv's scaletempo:scale=1 is not an identity (~99 frames delay, -54.8 dB
  // residual), so the render drops it at unity.
  final chain = speed == 1 && pitch == 1
      ? EqualizerChain(
          filters: local.filters.replaceFirst(_tempoStage, ''),
          state: local.state,
        )
      : local;
  return (
    // Without alimiter the local player never boosts (it would clip).
    af: chain.withReplayGain(
      limiterSupported ? rgDb : math.min(rgDb, 0),
      limiterSupported: limiterSupported,
    ),
    speed: pitch.toString(),
  );
}

/// The render is cast at <= 48 kHz, 16-bit stereo.
const renderMaxRate = 48000;

/// The render's last `af` stage: swresample to s16 with TPDF dither. Above 48
/// kHz it also converts the rate with the tuned filter (64 taps, cutoff 0.91:
/// -112 dB alias at 18 kHz for a 30 kHz tone at 96 kHz, hires-eval §5.4); at
/// or below, the rate is untouched. `audio-samplerate` is set to [outRate] as
/// well, but the chain already outputs it, so mpv inserts no resampler of its
/// own (render spike: the tuned cutoff, not swr's default, shapes the output).
@visibleForTesting
String renderTailFilter({required int inRate, required int outRate}) =>
    'aresample=${inRate > outRate ? 'out_sample_rate=$outRate:filter_size=64:cutoff=0.91:' : ''}'
    'osf=s16:dither_method=triangular';

/// The converted frame count must match the source: metadata is whole seconds
/// and the speed shortens it, so the tolerance is max(1 %, 1 s).
void verifyFrames({
  required int frames,
  required int sampleRate,
  required Duration sourceDuration,
  required double speed,
}) {
  final expected = sourceDuration.inMicroseconds / 1e6 * sampleRate / speed;
  if (frames <= 0 ||
      (frames - expected).abs() > math.max(expected * 0.01, sampleRate)) {
    throw RenderFailed('$frames frames, expected about ${expected.round()}');
  }
}

/// Calls [onStall] once when [kick] was not called for [timeout]: a render
/// fails on no progress, not on total time (a 3 h track over a slow link is
/// fine while it moves).
class StallWatchdog {
  new(this.timeout, this.onStall) {
    kick();
  }
  final Duration timeout;
  final void Function() onStall;
  Timer? _timer;
  var _stopped = false;

  void kick() {
    if (_stopped) return;
    _timer?.cancel();
    _timer = Timer(timeout, onStall);
  }

  /// Terminal: later kicks (a position event after the dispose) do not re-arm.
  void stop() {
    _stopped = true;
    _timer?.cancel();
  }
}

/// [canonicalizePcmWav], retried every [poll] while the header still holds
/// libmpv's placeholder sizes: `Player.dispose()` returns before mpv's core
/// thread has uninitialised the ao (header rewrite + fclose), so the file is
/// final only once its header sizes equal its length (the rewrite flushes all
/// PCM first). [checkCancelled] runs each round; no final header within
/// [bound] is a [RenderFailed]. Other format errors are not retried.
Future<({int channels, int sampleRate, int frames})> canonicalizeWhenFinal(
  File src,
  File dst, {
  required void Function() checkCancelled,
  Duration poll = const Duration(milliseconds: 50),
  Duration bound = const Duration(seconds: 10),
}) async {
  final end = DateTime.now().add(bound);
  while (true) {
    checkCancelled();
    try {
      return await canonicalizePcmWav(src, dst, checkCancelled: checkCancelled);
    } on PcmNotFinal {
      if (DateTime.now().isAfter(end)) {
        throw const RenderFailed('ao not finalised');
      }
    }
    await Future<void>.delayed(poll);
  }
}

/// Renders [input] (a path or http(s) URL) through a second, headless libmpv
/// (`ao=pcm`, untimed) with the local player's own `af` chain, to [out]: a
/// canonical 16-bit WAV, dithered (TPDF) in the chain itself, no float file.
/// [cancel] completing at ANY await stops the job and removes its files
/// ([RenderCancelled]); every other failure is a [RenderFailed]. Temp names
/// derive from [out], which is unique per job, so a cancelled job never
/// touches a restarted one's files. No open, rate or position progress for
/// [stallTimeout] is a [RenderFailed].
Future<RenderedTrack> renderTrack({
  required String input,
  required File out,
  required RenderSpec spec,
  required Duration sourceDuration,
  required Future<void> cancel,
  // Test hooks: the exact `af` string set; each watchdog kick by its source.
  @visibleForTesting void Function(String af)? onAf,
  @visibleForTesting void Function(String source)? onKick,
  Duration stallTimeout = const Duration(seconds: 60),
  // Output rate cap. Waveform peaks (#1359) pass 8000: a ~5 MB temp WAV, channels kept.
  int maxRate = renderMaxRate,
}) async {
  final part = File('${out.path}.part'); // ao=pcm output, 68-byte header
  final tmp = File('${out.path}.tmp'); // canonical copy, renamed to [out]
  final ready = Completer<void>();
  Player? player;
  Future<void>? disposal;
  var cancelled = false;
  // Completes with the first cancel or engine error; raced at every await.
  final abort = Completer<Never>();
  Future<void> dispose() => disposal ??= player!.dispose();
  void checkCancelled() {
    if (cancelled) throw RenderCancelled();
  }

  unawaited(
    cancel.then((_) {
      cancelled = true;
      if (!abort.isCompleted) abort.completeError(RenderCancelled());
    }),
  );
  abort.future.ignore();
  final watchdog = StallWatchdog(stallTimeout, () {
    if (!abort.isCompleted) abort.completeError(const RenderFailed('stalled'));
  });
  Future<T> raced<T>(Future<T> f) => Future.any([f, abort.future]);

  Future<void> set(String k, String v) => raced(setProperty(player!, k, v));

  try {
    await raced(out.parent.create(recursive: true));
    player = Player(configuration: PlayerConfiguration(ready: ready.complete));
    final errors = player.stream.error.listen((e) {
      if (!abort.isCompleted) abort.completeError(RenderFailed('engine: $e'));
    });
    final progress = player.stream.position.listen((_) {
      onKick?.call('position');
      watchdog.kick();
    });
    try {
      await raced(ready.future); // nativeSetPropertySync segfaults before
      // Pinned so the render is neutral: media_kit's init defaults keep-open=yes,
      // pause=yes and cache-on-disk=yes would stall or fill the disk. ytdl off,
      // TLS verified and the request identity as the local desktop player
      // (stream URLs carry the account token).
      for (final (k, v) in [
        ('ao', 'pcm'),
        ('ao-pcm-file', part.path),
        ('ao-pcm-waveheader', 'yes'),
        ('audio-format', 's16'),
        ('replaygain', 'no'),
        ('volume', '100'),
        ('keep-open', 'yes'),
        ('cache-on-disk', 'no'),
        ('vid', 'no'),
        ('pause', 'yes'),
        ('ytdl', 'no'),
        ('network-timeout', '60'),
        ('user-agent', playerRequestPolicy(desktop: true).userAgent),
        ...tlsProperties(verify: JustAudioMediaKit.tlsVerify).entries
            .map((e) => (e.key, e.value)),
      ]) {
        await set(k, v);
      }
      final limiterOk = EqualizerChain.probeLimiter(
        (k, v) => nativeSetPropertySync(player!, k, v),
      );
      final params = Completer<AudioParams>();
      final sub = player.stream.audioParams.listen((a) {
        onKick?.call('audioParams');
        watchdog.kick();
        if (!params.isCompleted && (a.sampleRate ?? 0) > 0) params.complete(a);
      });
      // Subscribed before open: a sub-second track must not finish unseen.
      // keep-open=yes holds a sub-second track at EOF (fully decoded into the
      // AO pre-roll before the flush); `completed` needs an eof-reached edge
      // that never comes when EOF was already true, so position == duration
      // also ends the job.
      final done = Future.any([
        player.stream.completed.firstWhere((c) => c),
        player.stream.position.firstWhere(
          (p) =>
              player!.state.duration > Duration.zero &&
              p >= player.state.duration,
        ),
      ]);
      done.ignore(); // closes unseen on an early abort
      await raced(player.open(Media(input), play: false));
      final audio = await raced(params.future);
      await sub.cancel();
      if ((audio.channelCount ?? 0) > 2) throw const RenderFailed('channels');
      final inRate = audio.sampleRate!;
      final outRate = math.min(inRate, maxRate);
      final chain = renderAf(
        rgDb: spec.rgDb,
        speed: spec.speed,
        pitch: 1,
        sampleRate: inRate.toDouble(),
        eq: spec.eq,
        limiterSupported: limiterOk,
      );
      // The dither is the chain's last stage (swresample's TPDF, bit-exact with
      // ffmpeg, P0): no float tap, mpv inserts no undithered conversion after.
      final tail = renderTailFilter(inRate: inRate, outRate: outRate);
      final af = [
        if (chain.af.isNotEmpty) chain.af,
        '@navis_s16:lavfi=[$tail]',
      ].join(',');
      onAf?.call(af);
      // Verified for 96 kHz (header says 48 kHz); whether it is needed beyond
      // the chain's own aresample is unproven (open: drop and re-run).
      if (inRate > outRate) await set('audio-samplerate', '$outRate');
      await set('audio-pitch-correction', 'no');
      await set('speed', chain.speed);
      await set('af', af);
      // af set after audio init leaves the AO pre-roll unfiltered; seeking to 0
      // flushes it (bit-exact vs af before load).
      await raced(
        (player.platform! as NativePlayer).command([
          'seek',
          '0',
          'absolute+exact',
        ]),
      );
      await raced(player.play());
      await raced(done);
      watchdog.stop(); // the dispose and the copy are not progress-driven
      // Returns before mpv's core thread closes the ao; the wait below does.
      await raced(dispose());
    } finally {
      await progress.cancel();
      await errors.cancel();
    }
    final info = await canonicalizeWhenFinal(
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
    throw RenderFailed('$e');
  } finally {
    watchdog.stop();
    if (player != null) {
      try {
        await dispose();
      } on Object catch (_) {}
    }
    for (final f in [part, tmp]) {
      try {
        if (f.existsSync()) f.deleteSync();
      } on FileSystemException catch (_) {}
    }
  }
}
