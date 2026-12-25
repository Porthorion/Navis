import 'dart:io' show File;
import 'dart:typed_data' show Uint8List;

import 'package:flutter/foundation.dart' show immutable;
import 'package:just_audio/just_audio.dart' show AudioSource;

/// What a renderer needs to fetch and play one queue source.
@immutable
class RemoteMedia {
  const new({
    required this.url,
    required this.mime,
    this.duration,
    this.ranged = true,
    this.live = false,
    this.renderedFile,
    this.headTrim,
    this.tail,
  });

  final Uri url;
  final String mime;
  final Duration? duration;

  /// Whether the renderer can seek in [url] (HTTP range or a known length).
  /// A transcoded stream is not ranged, so seeking it is refused.
  final bool ranged;

  /// A radio station: no end, no duration, no position. The transport never
  /// treats a STOPPED as the end of the track or a constant position as a
  /// stall.
  final bool live;

  /// The Navis-rendered WAV of this entry (RG/EQ/speed applied), null for
  /// passthrough. [duration] is then the renderer's time (frames / rate).
  final File? renderedFile;

  /// A baked boundary's T: the first frames (of this file's own rate) the
  /// entry skips, because the previous track's mixed tail already played
  /// them. The bridge serves a head-trimmed slice; null = the whole file.
  final int? headTrim;

  /// The late-bound crossfade tail of this entry (rendered entries only).
  final RemoteTail? tail;

  RemoteMedia copyWith({
    Uri? url,
    String? mime,
    Duration? duration,
    bool? ranged,
    bool? live,
    File? renderedFile,
    bool clearRenderedFile = false,
    int? headTrim,
    RemoteTail? tail,
    bool clearTail = false,
  }) => RemoteMedia(
    url: url ?? this.url,
    mime: mime ?? this.mime,
    duration: duration ?? this.duration,
    ranged: ranged ?? this.ranged,
    live: live ?? this.live,
    renderedFile: clearRenderedFile ? null : renderedFile ?? this.renderedFile,
    headTrim: headTrim ?? this.headTrim,
    tail: clearTail ? null : tail ?? this.tail,
  );
}

/// The last frames of a rendered entry, decided late (the lock): the deck
/// mixes them with the next track's head or leaves the plain tail. All frames
/// are of the served entry's own file at [sampleRate] (after [RemoteMedia.headTrim]
/// for a trimmed entry); the bridge turns them into bytes.
@immutable
class RemoteTail {
  const new({
    required this.startFrame,
    required this.sampleRate,
    required this.lock,
    required this.allowedEndFrame,
    required this.farFromTail,
    required this.lockTimeout,
  });

  /// First frame of the slot: the fade-out length before the end.
  final int startFrame;
  final int sampleRate;

  /// The mixed bytes of the slot, or null for the plain tail. Never throws,
  /// and refuses (null) unless this entry is the renderer's current one.
  final Future<Uint8List?> Function() lock;

  /// How far (exclusive frame) a request that began at [requestFrame] may be
  /// served now: the playhead plus the lead for the current entry, at most
  /// the lead (and never the tail) for any other.
  final int Function(int requestFrame) allowedEndFrame;

  /// The playhead is more than lead + 2 s before the tail (always true off
  /// the current entry): only then may a read of the last 64 KiB be a probe.
  final bool Function() farFromTail;

  /// How long the session waits for [lock] before serving the plain tail.
  final Duration lockTimeout;
}

/// Maps a queue source to what the renderer is given: a proxy URL (B6b) or a
/// direct URL (B7a). Pure and synchronous; it throws when a source cannot be
/// played remotely.
///
/// Every queue occurrence needs its own URL: the renderer only reports URIs,
/// so the advance reducer cannot tell two occurrences with one URL apart (it
/// never advances between them). The proxy gives one URL per occurrence;
/// direct mode must add an occurrence parameter.
typedef RemoteSourceMapper = RemoteMedia Function(AudioSource source);

/// How many replaced next entries are remembered (the renderer may still flip
/// to one before it has seen the newer `setNext`): shared by RemoteNavisPlayer
/// and the advance reducer, so both agree on which flips still count.
const replacedNextCap = 2;

/// How far ahead of the playhead a crossfade entry's bytes are served (the
/// deck's lead) and how early a Cast receiver preloads the next item: one
/// value, so the receiver never buffers the tail slot ahead of the pacing.
const defaultCrossfadeLead = Duration(seconds: 10);

/// One queue occurrence handed to the renderer. [token] is unique per
/// occurrence (loop-one gives each repeat its own), so a report from the
/// renderer names exactly which entry it advanced to.
@immutable
class RemoteEntry {
  const new({required this.token, required this.source, required this.media});

  final int token;
  final AudioSource source;
  final RemoteMedia media;
}

enum RemotePlayState { playing, paused, transitioning, stopped }

/// What the renderer reports (already reduced by the transport).
sealed class RemoteTransportEvent {
  const new();
}

/// The renderer moved on to the entry it was given as `next`.
class RemoteAdvanced extends RemoteTransportEvent {
  const new(this.token);

  final int token;
}

class RemoteStateChanged extends RemoteTransportEvent {
  const new(this.state);

  final RemotePlayState state;
}

class RemotePositionChanged extends RemoteTransportEvent {
  const new(this.position);

  final Duration position;
}

/// The renderer plays at [rate] now (1 when it refused or cannot change it).
class RemoteRateChanged extends RemoteTransportEvent {
  const new(this.rate);

  final double rate;
}

/// The last entry finished with nothing queued after it.
class RemoteEnded extends RemoteTransportEvent {
  const new();
}

/// The renderer cannot continue; the controller hands playback back.
class RemoteFailed extends RemoteTransportEvent {
  const new();
}

/// Why a renderer did not play an entry (see [RemoteLoadRefused]).
enum RefusalKind {
  /// It rejected the load (SOAP fault, Cast LOAD_FAILED or IDLE ERROR).
  refused,

  /// It accepted the load (or flipped to the entry) and never played it.
  neverStarted,
}

/// The renderer still answers but never played the entry [token]: it could not
/// fetch or decode it. Non-terminal: the transport stays usable and the next
/// `load` works. The deck plays a Navis-rendered entry again as passthrough and
/// skips any other. An entry that did start ends in [RemoteFailed] instead.
class RemoteLoadRefused extends RemoteTransportEvent {
  const new(this.token, this.kind);

  final int token;
  final RefusalKind kind;
}

/// The renderer really plays entry [token] (UPnP: PLAYING and moving, a
/// renderer that got a 404 can say PLAYING at 0:00 forever): once per load
/// token.
class RemoteStarted extends RemoteTransportEvent {
  const new(this.token);

  final int token;
}

/// Something else took the renderer over (foreign URI, unrequested stop).
class RemoteExternalTakeover extends RemoteTransportEvent {
  const new({this.ownContent = false, this.stopped = false});

  /// The renderer plays one of our own URIs (evicted or already played), not
  /// another sender's: it is still ours to stop.
  final bool ownContent;

  /// Nobody else's content was seen: the renderer stopped on our entry, away
  /// from its end, without being told to.
  final bool stopped;
}

/// Optional: a renderer that can change its playback rate (Cast only; UPnP
/// has no such control). Detected with `is`. Best-effort: a refusal reports
/// [RemoteRateChanged] with 1 and never throws.
abstract interface class RemoteRateControl {
  /// The range a renderer takes; NaN means 1.
  static double clamp(double rate) => rate.isNaN ? 1 : rate.clamp(0.5, 2.0);

  Future<void> setSpeed(double speed);
}

/// The wire to one renderer. UPnP implements it in B6b; Cast in phase 4.
/// `RemoteNavisPlayer` calls it on one serial lane with a time cap per call;
/// failures also surface as [RemoteFailed] events. A call that hit the cap is
/// abandoned, not cancelled, so the next call can start while it is still in
/// flight: implementations must tolerate overlapping calls. A superseding
/// `load` or `stop` may be called while an earlier `load` is still running
/// (the deck stops waiting for it): implementations must serialize them.
abstract interface class RemoteTransport {
  /// A broadcast stream of what the renderer reports.
  Stream<RemoteTransportEvent> get events;

  Future<void> load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  });

  /// Replaces what plays after the current entry (null clears it).
  Future<void> setNext(RemoteEntry? next);

  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);
  Future<void> stop();

  /// The app came back to the foreground (its timers may have been frozen):
  /// poll now, renew the event subscription, and let the renderer's report
  /// settle which entry plays. Never a blind advance.
  Future<void> resume();

  /// The renderer's own volume, 0..1. Only the cast controller calls this.
  Future<void> setVolume(double volume);

  Future<void> dispose();
}
