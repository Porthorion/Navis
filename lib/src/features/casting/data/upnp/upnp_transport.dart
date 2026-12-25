import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/render/pcm_wav.dart';
import 'package:navis/src/features/casting/data/station_stream_resolver.dart';
import 'package:navis/src/features/casting/data/upnp/advance_reducer.dart';
import 'package:navis/src/features/casting/data/upnp/didl.dart';
import 'package:navis/src/features/casting/data/upnp/format_match.dart';
import 'package:navis/src/features/casting/data/upnp/gena_subscriber.dart';
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/file_utils.dart';
import 'package:upnp_client/upnp_client.dart'
    show ProtocolInfo, TransportInfo, TransportState;

// Tunables (decision 10): gmrender-measured only, re-tuned at O63.
const _livePoll = Duration(seconds: 1);
const _idlePoll = Duration(seconds: 5);
const _readbackDelay = Duration(seconds: 1);
const _stallAfterLoad = Duration(seconds: 15);
const _stall = Duration(seconds: 10);
const _noPlayingAfter = Duration(seconds: 15);
const _playingWait = Duration(seconds: 5);

/// The 701 retry budget of a user Play or Pause, from lane entry (settle
/// included): the last resend leaves at most 0.5 s after it, under the deck's
/// 3 s call cap.
const _userRetry = Duration(seconds: 2);
const _recoveryForgiven = Duration(seconds: 30);

/// The pause after a Stop or Pause this transport sent, before the next
/// SetURI or Play: gmrender fast-fails a re-cast sent 0.17-0.33 s after a
/// Stop and takes one sent 0.69 s after (measured).
const stopSettle = Duration(seconds: 1);
const _confirmedEarly = Duration(seconds: 10);
const _maxRecoveries = 2;
const _unreachableCalls = 3;

/// A call slower than this is logged (the default cap of every other call).
const _slowCall = Duration(seconds: 3);

/// What one queue entry looks like to the renderer: the URL it fetches and the
/// DIDL metadata for `SetAVTransportURI` / `SetNextAVTransportURI`. `art` is the
/// cover URL the receiver fetches (Google Cast sends it as metadata); UPnP keeps
/// using the DIDL `albumArtURI`.
///
/// `served` is what the renderer is actually given when that differs from the
/// entry (a rendered WAV, or the passthrough after a fallback); null: the
/// entry's own media. `meta` is the library's track data Google Cast sends as
/// metadata, null for stations and songs the library does not know.
typedef UpnpPresentation = ({
  Uri url,
  String didl,
  Uri? art,
  TrackMeta? meta,
  RemoteMedia? served,
});

/// The library fields of a song a renderer shows beyond title/artist/album;
/// each null when the library has no usable value.
typedef TrackMeta = ({
  String? albumArtist,
  int? track,
  int? disc,
  int? year,
  String? genre,
});

/// Looks up [item]'s [TrackMeta]. Never throws and never holds a load for
/// long: an error or a stall past [_metaBudget] gives null (the load goes on
/// with the plain title/artist/album).
Future<TrackMeta?> resolveTrackMeta(
  Future<TrackMeta?> Function(MediaItem item)? resolver,
  MediaItem? item,
) async {
  if (resolver == null || item == null) return null;
  try {
    return await resolver(item).timeout(_metaBudget);
  } on Object {
    return null;
  }
}

const _metaBudget = Duration(seconds: 1);

/// Registers [entry] where the renderer can fetch it (the cast media proxy, or
/// a direct URL) and returns its [UpnpPresentation]. May throw when the
/// renderer cannot play the source.
typedef UpnpPresenter = Future<UpnpPresentation> Function(RemoteEntry entry);

const _seekTolerance = Duration(seconds: 2);
const _seekRetryGap = Duration(milliseconds: 300);
const _seekVerifyWindow = Duration(seconds: 3);
const _seekTries = 3;

class _Held {
  const new(this.entry, this.didl);

  /// The entry as the renderer knows it: `media.url` is the URL it fetches.
  final RemoteEntry entry;
  final String didl;

  Uri get url => entry.media.url;
}

/// [RemoteTransport] over UPnP AVTransport (decisions 3, 4, 5, 6 and 10 of the
/// phase-3 plan).
///
/// Every SOAP call (commands, polls, readbacks) runs on one serial lane, each
/// already capped by [RendererClient]. Polling always runs (1 s while playing,
/// 5 s otherwise): one poll is `GetPositionInfo` + `GetTransportInfo` merged
/// into one report for the [AdvanceReducer]. GENA only accelerates: its events
/// feed the same reducer, a resync only polls at once (its snapshot may be
/// stale), and `gaveUp`, a closed stream or the `poll_only` flag leave polling
/// alone. The reducer decides
/// advances; this class acts on its outputs (manual advance on `IgnoredNext`,
/// SetNext support on `NextRefused`, re-issue, `GetMediaInfo` reads) and owns
/// everything with a timer: polls, the readback after a SetNext, the stall
/// watchdog (10 s, 15 s after a load or advance; two recoveries, then
/// [RemoteFailed]) and the unreachable rule (three consecutive timeouts or IO
/// errors: a SOAP fault means the renderer answered).
///
/// Queue URLs: each `load`/`setNext` registers its entries fresh through the
/// [UpnpPresenter]; the current, the next and two older entries stay
/// registered (a renderer may still flip to a replaced next), the rest are
/// unregistered.
class UpnpTransport implements RemoteTransport {
  new({
    required this._client,
    required this._present,
    required this._unregister,
    this._gena,
    this.gapless = true,
    this.supportsSetNext,
    this.flags = const {},
    this.persistSupportsSetNext,
    this.servedBytes,
    this.clock,
    @visibleForTesting this.timer = Timer.new,
  });

  final RendererClient _client;
  final UpnpPresenter _present;
  final void Function(Uri) _unregister;

  /// Null in direct mode (iOS opens no server): polling only.
  final GenaSubscriber? _gena;

  /// The device's gapless setting; off means the next track is always loaded
  /// by hand when the current one ends.
  final bool gapless;

  /// The stored result of the SetNext probe: false means never try.
  final bool? supportsSetNext;

  /// The device's compatibility flags (`poll_only`, `stop_before_load`).
  final Set<String> flags;

  /// Stores `supportsSetNext = false` (401/602, an empty readback, or an
  /// end-ignore after a readback confirmed the next 10 s+ before the end).
  /// Anything softer only turns SetNext off for this session.
  final FutureOr<void> Function({required bool supported})?
  persistSupportsSetNext;

  /// Body bytes the relay served for a URL this transport holds (null:
  /// unknown, or direct mode). Judges a station that is PLAYING but never
  /// fetched.
  final int? Function(Uri url)? servedBytes;

  /// Monotonic time; one clock for the reducer, the watchdog and the seek
  /// guard. Defaults to a stopwatch.
  final Duration Function()? clock;
  final Timer Function(Duration, void Function()) timer;

  final _events = StreamController<RemoteTransportEvent>.broadcast();
  final _reducer = AdvanceReducer();
  final _stopwatch = Stopwatch()..start();
  final _held = <_Held>[];
  Future<void> _lane = Future.value();
  StreamSubscription<GenaEvent>? _genaSub;
  Timer? _pollTimer;
  Timer? _readbackTimer;

  _Held? _cur;
  _Held? _nxt;

  /// What the renderer was last told to queue (null: nothing).
  Uri? _pushedUri;
  var _active = false;
  var _disposed = false;
  Timer? _settleTimer;
  Completer<void>? _settling;
  var _failed = false;
  var _genaStarted = false;
  var _setNextOk = true;

  /// A Next clear timed out: no more clears this session (see [_setUri]).
  var _clearOff = false;

  /// The renderer rejected the enriched DIDL but took the lean one: lean for
  /// the rest of the session (see [_withLeanRetry]).
  var _lean = false;

  /// A lean DIDL was rejected too, so the DIDL is not the cause: no more
  /// lean retries this session.
  var _leanUseless = false;
  var _persisted = false;
  var _playingSeen = false;

  /// The token [RemoteStarted] was last emitted for (once per load token).
  int? _startedToken;

  /// A stop found right after the app slept says nothing about the song: it
  /// may have played to its end unseen. Cleared by a load, which cannot.
  Duration? _resumedAt;
  bool get _justResumed {
    final at = _resumedAt;
    return at != null && _now() - at < const Duration(seconds: 10);
  }

  /// The token a refusal was last emitted for: no second refusal and no
  /// re-armed polling for it; cleared by the next `load`.
  int? _refusedToken;

  /// Bumped by every `AdvanceReducer.load`; a queued lane item that captured
  /// an older value was overtaken by a load and does nothing.
  // ponytail: own counter, the reducer's epoch also moves on `setNext`, which
  // must not cancel a manual advance.
  var _loads = 0;

  /// Bumped at call time (outside the lane) by `load` and `stop`: a load whose
  /// value moved while its SetAVTransportURI ran was superseded, and neither
  /// plays nor fails the transport.
  var _superseding = 0;

  /// When the renderer was last told to play and has not been seen PLAYING.
  Duration? _playingDueSince;
  var _nextDirty = false;
  var _pollQueued = false;
  var _recovering = false;
  var _failures = 0;
  var _recoveries = 0;
  var _lastRecoveryAt = Duration.zero;

  /// The station's served bytes at its last SetURI (null: not a station, no
  /// signal, or bytes already flowed since). A recovery reuses the URL, so the
  /// count is relative to this.
  int? _servedBase;

  /// When PLAYING was first seen with nothing served since [_servedBase].
  Duration? _servedSince;

  /// When the last Stop or Pause this transport sent was answered.
  Duration? _stoppedAt;

  /// When a ReloadLive recovery last succeeded (null: none since the load).
  Duration? _liveReloadAt;

  /// A station was stopped by pause(): play() restarts it from SetURI.
  var _livePaused = false;
  Duration? _lastLiveAt;
  var _lastPos = Duration.zero;
  Duration? _lastDuration;

  /// How long before the end of the track the last readback confirmed the
  /// queued next (zero: not confirmed).
  var _confirmedRemaining = Duration.zero;

  // Watchdog.
  var _wdBaseline = false;
  Duration? _wdPos;
  var _changedAt = Duration.zero;
  var _moved = false;

  Duration _now() => clock?.call() ?? _stopwatch.elapsed;

  // Diagnostics counters, read through `UpnpCastController.diagnostics`.
  int advances = 0;
  int polls = 0;
  int watchdogRecoveries = 0;

  /// Whether SetNext is still in use for this session.
  bool get setNextSupported => _canSetNext;

  /// How long before the end the last readback confirmed the queued next
  /// (zero: not confirmed).
  Duration get confirmedRemaining => _confirmedRemaining;

  var _readbackBroken = false;

  /// False once GetMediaInfo answered NOT_IMPLEMENTED (or nothing) to a
  /// readback: a crossfade lock must not wait for a confirmation it never gets.
  bool get readbackWorks => !_readbackBroken;

  /// A watchdog recovery began; [paced] = the entry has a crossfade tail slot.
  void Function({required bool paced})? onStall;

  /// A track whose entry carries a crossfade tail slot started playing (the
  /// denominator of the stall rate, same definition of "paced" as [onStall]).
  void Function()? onPacedStart;

  /// SetNext was switched off for this session (the gapless gate is gone).
  void Function()? onSetNextOff;

  /// A baked boundary is being loaded by hand (the renderer ignored SetNext
  /// or stalled at the end): a miss, whatever the deck sees next.
  void Function()? onBakedManualAdvance;

  /// NOTIFYs the GENA subscription received (0 when polling only).
  int get notifies => _gena?.notifies ?? 0;

  /// Clone diagnostics only: ignores GENA NOTIFYs until cleared. False when
  /// polling only.
  bool dropNotifies({required bool enabled}) {
    final gena = _gena;
    if (gena == null) return false;
    gena.dropNotifies = enabled;
    return true;
  }

  /// Clone diagnostics only: unregisters the current and queued next entries
  /// so the renderer's next GET fails. False when nothing is loaded.
  bool revokeCurrent() {
    final cur = _cur;
    if (cur == null) return false;
    _unregister(cur.url);
    final nxt = _nxt;
    if (nxt != null) _unregister(nxt.url);
    return true;
  }

  bool get _canSetNext => gapless && supportsSetNext != false && _setNextOk;

  /// Broadcast: on an output switch the new deck subscribes before the old
  /// one cancels.
  @override
  Stream<RemoteTransportEvent> get events => _events.stream;

  void _emit(RemoteTransportEvent event) {
    if (event is RemoteAdvanced) advances++;
    if (!_events.isClosed) _events.add(event);
  }

  // ---- lane and calls -----------------------------------------------------

  Future<void> _serial(Future<void> Function() op) {
    final result = _lane.then((_) async {
      if (!_disposed) await op();
    });
    _lane = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  /// A lane item nobody awaits: errors are logged, never unhandled.
  void _bg(Future<void> Function() op) => unawaited(
    _serial(op)
        .catchError((Object e) => AppLogger.warning('UPnP transport: $e')),
  );

  /// Counts timeouts and IO errors toward the unreachable rule; a SOAP fault
  /// proves the renderer is there.
  Future<T> _c<T>(Future<T> call) async {
    try {
      final value = await call;
      _failures = 0;
      return value;
    } on RendererException catch (e) {
      if (e.kind == RendererErrorKind.timeout ||
          e.kind == RendererErrorKind.io) {
        if (++_failures >= _unreachableCalls) {
          _fail('unreachable: $_failures timeouts/io, last $e');
        }
      } else {
        _failures = 0;
      }
      rethrow;
    }
  }

  /// A best-effort command: a refusal (pause on a stopped renderer is 501) is
  /// logged and swallowed.
  Future<void> _quiet(Future<void> call) async {
    try {
      await _c(call);
    } on RendererException catch (e) {
      AppLogger.warning('UPnP transport: $e');
    }
  }

  /// [call] (Play or Pause), resent every 0.5 s while the renderer answers 701
  /// (TRANSITIONING, right after a SetAVTransportURI on a playing TV) until
  /// [budget] has passed, then the last 701 is rethrown (logged when [quiet]). Other faults (501,
  /// 714...) are not retried. Ends quietly when disposed or [stale].
  Future<void> _retry701(
    Future<void> Function() call, {
    bool Function()? stale,
    Duration budget = _playingWait,
    bool quiet = false,
  }) async {
    final end = _now() + budget;
    for (var n = 0; ; n++) {
      try {
        await _c(call());
        if (n > 0) AppLogger.warning('UPnP 701 retried $n times');
        return;
      } on RendererException catch (e) {
        if (e.code == 701 && _now() < end) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          if (_disposed || (stale?.call() ?? false)) return;
          continue;
        }
        if (!quiet) rethrow;
        AppLogger.warning('UPnP transport: $e');
        return;
      }
    }
  }

  /// SetURI, then an empty SetNext before any Play: renderers like gmrender
  /// keep their NextURI across SetURI and controller sessions, and a stale one
  /// from an earlier session would take over at the end. Skipped with gapless
  /// off or SetNext proven unsupported (stored or this session), but not after
  /// a transient refusal (a Next pushed before it may still be queued). A
  /// clear that times out
  /// stops clears for this transport: a hung SetNext would cost the call
  /// timeout before every Play. Best effort; never touches the SetNext support
  /// flags (`_pushNext` classifies those).
  Future<void> _setUri(_Held h, [int? mine]) async {
    _servedBase = h.entry.media.live ? servedBytes?.call(h.url) : null;
    _servedSince = null;
    final sentAt = _now();
    await _withLeanRetry(
      h.didl,
      (didl) => _client.setUri(h.url.toString(), didl),
      stale: () => mine != null && mine != _superseding,
    );
    final took = _now() - sentAt;
    if (took > _slowCall) {
      AppLogger.warning(
        'UPnP SetAVTransportURI answered after ${took.inMilliseconds} ms',
      );
    }
    final unsupported = supportsSetNext == false || _persisted;
    if (!gapless || unsupported || _clearOff || _disposed) return;
    try {
      await _c(_client.setNext('', ''));
    } on RendererException catch (e) {
      AppLogger.warning('UPnP transport: $e');
      if (e.kind == RendererErrorKind.timeout) _clearOff = true;
    }
  }

  /// Sends [call] with [didl] (lean once [_lean] is latched). A `rejected`
  /// answer to enriched DIDL is retried once with [leanDidl]: it works, so
  /// the session stays lean; it is rejected too, so the DIDL was not the
  /// cause ([_leanUseless]) and the original error is rethrown for the usual
  /// paths. Timeouts and IO errors never retry, nor does a disposed transport
  /// or a [stale] (superseded) load. Silent: no notice.
  Future<void> _withLeanRetry(
    String didl,
    Future<void> Function(String didl) call, {
    bool Function()? stale,
  }) async {
    final first = _lean ? leanDidl(didl) : didl;
    try {
      await _c(call(first));
    } on RendererException catch (e, st) {
      final lean = leanDidl(first);
      if (e.kind != RendererErrorKind.rejected ||
          _disposed ||
          (stale?.call() ?? false) ||
          _lean ||
          _leanUseless ||
          lean == first) {
        rethrow;
      }
      try {
        await _c(call(lean));
      } on RendererException catch (retry) {
        if (retry.kind != RendererErrorKind.rejected) rethrow;
        _leanUseless = true;
        Error.throwWithStackTrace(e, st);
      }
      _lean = true;
      AppLogger.warning('UPnP renderer rejected enriched DIDL; using lean');
    }
  }

  /// Stop or Pause, stamped for [_settle].
  Future<void> _sendStop() => _stamped(_quiet(_client.stop()));

  /// A user Pause rides the deck's 3 s call cap, so it retries for less. A
  /// retry ended by a skip or stop leaves no settle for that load to wait out.
  Future<void> _sendPause() async {
    final mine = _superseding;
    await _retry701(
      _client.pause,
      budget: _userRetry,
      quiet: true,
      stale: () => mine != _superseding,
    );
    if (mine == _superseding) _stoppedAt = _now();
  }

  Future<void> _stamped(Future<void> call) async {
    await call;
    _stoppedAt = _now();
  }

  /// Waits out [stopSettle] after a Stop or Pause this transport sent.
  Future<void> _settle() async {
    final at = _stoppedAt;
    if (at == null) return;
    final wait = at + stopSettle - _now();
    if (wait <= Duration.zero) return;
    final done = _settling = Completer<void>();
    final t = _settleTimer = timer(wait, done.complete);
    await done.future;
    if (identical(_settleTimer, t)) _settleTimer = null;
  }

  /// A [RendererException]'s text names the action and cap (an io one carries
  /// a redacted, capped message); any other error only its type.
  String _why(Object e) => e is RendererException ? '$e' : '${e.runtimeType}';

  /// Emits [RemoteFailed] once; [why] is logged (a [RendererException]'s text
  /// holds the action and cap only, never a URL or a server reply).
  void _fail(String why) {
    if (_failed) return;
    _failed = true;
    AppLogger.warning('UPnP transport failed: $why');
    _stopActivity();
    _emit(const RemoteFailed());
  }

  /// The renderer really plays the current entry: [RemoteStarted] once per
  /// token. PLAYING alone sets only [_playingSeen].
  void _started() {
    final token = _cur?.entry.token;
    if (token == null || token == _startedToken) return;
    _startedToken = token;
    if (_cur?.entry.media.tail != null) onPacedStart?.call();
    _emit(RemoteStarted(token));
  }

  /// An entry the renderer did not play though it answers: non-terminal
  /// ([_failed] stays false, the next `load` re-arms everything), the deck
  /// retries a rendered one and skips any other.
  void _refuse(int token, RefusalKind kind) {
    if (token == _refusedToken) return;
    _refusedToken = token;
    _stopActivity();
    _emit(RemoteLoadRefused(token, kind));
  }

  /// [e] is the renderer's answer to this one song, as a refusal: a rejection,
  /// or a 501 ("action failed", never counted against rendered files). Null for
  /// everything that says nothing about the song: no answer, a 701 (busy), a
  /// missing action.
  RefusalKind? _refusalOf(Object e) => switch (e) {
    RendererException(kind: RendererErrorKind.rejected) => RefusalKind.refused,
    RendererException(code: 501) => RefusalKind.neverStarted,
    _ => null,
  };

  void _stopActivity() {
    _active = false;
    _pollTimer?.cancel();
    _readbackTimer?.cancel();
  }

  // ---- registration -------------------------------------------------------

  /// Null when the transport was disposed while the entry was registering
  /// (the registration is undone).
  Future<_Held?> _hold(RemoteEntry entry) async {
    final presented = await _present(entry);
    if (_disposed) {
      _unregister(presented.url);
      return null;
    }
    final held = _Held(
      RemoteEntry(
        token: entry.token,
        source: entry.source,
        media: (presented.served ?? entry.media).copyWith(url: presented.url),
      ),
      presented.didl,
    );
    _held.add(held);
    return held;
  }

  /// Keeps the current, the next and [replacedNextCap] older entries served.
  void _prune() {
    final others = _held.where((h) => h != _cur && h != _nxt).toList();
    for (final h in others.take(max(0, others.length - replacedNextCap))) {
      _held.remove(h);
      _unregister(h.url);
    }
  }

  // ---- RemoteTransport ----------------------------------------------------

  @override
  Future<void> load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) {
    final mine = ++_superseding;
    return _serial(() => _load(current, next, position, play, mine));
  }

  Future<void> _load(
    RemoteEntry current,
    RemoteEntry? next,
    Duration position,
    bool play,
    int mine,
  ) async {
    _failed = false;
    // Overtaken while queued: every superseder is a later load or stop that
    // carries the state, so the renderer is never told about this one.
    if (mine != _superseding) return;
    final startedAt = _now();
    try {
      final cur = await _hold(current);
      _Held? nxt;
      var nextFailed = false;
      if (next != null && cur != null) {
        try {
          nxt = await _hold(next);
        } on Object catch (e) {
          // Like setNext: an unpresentable next costs that track, not the
          // session; the current still loads, with no next.
          nextFailed = true;
          AppLogger.warning('UPnP load: next not presentable: ${_why(e)}');
        }
      }
      if (cur == null || (next != null && nxt == null && !nextFailed)) return;
      _cur = cur;
      _nxt = nxt;
      _prune();
      // A live relay never ends on its own: a replaced one is cut now, not
      // left to the replaced-next cap.
      for (final h
          in _held
              .where((h) => h.entry.media.live && h != cur && h != nxt)
              .toList()) {
        _held.remove(h);
        _unregister(h.url);
      }
      final start = cur.entry.media.ranged ? position : Duration.zero;
      _reducer.load(cur.entry, nxt?.entry, position: start, play: play);
      _loads++;
      _active = true;
      _readbackTimer?.cancel();
      _pushedUri = null;
      _playingSeen = false;
      _startedToken = null;
      _refusedToken = null;
      _resumedAt = null;
      _nextDirty = nxt != null;
      _recoveries = 0;
      _liveReloadAt = null;
      _livePaused = false;
      _lastPos = start;
      _lastDuration = null;
      _confirmedRemaining = Duration.zero;
      _startGena();
      if (flags.contains('stop_before_load')) await _sendStop();
      await _settle();
      if (_disposed) return;
      await _setUri(cur, mine);
      if (_disposed) {
        // No Stop here: the transport cannot tell a takeover or a re-cast
        // from a hand-back, and a Stop could end another sender's playback.
        // ponytail: a renderer that auto-starts on SetAVTransportURI may keep
        // playing after a disconnect during a slow load.
        AppLogger.warning('UPnP load disposed during SetAVTransportURI');
        return;
      }
      if (mine != _superseding) return; // a later load or stop owns it now
      if (start > Duration.zero) {
        // Seeking needs a playing renderer: Play, wait, Seek, then Pause.
        await _retry701(_client.play, stale: () => mine != _superseding);
        if (_disposed || mine != _superseding) return;
        if (await _waitPlaying()) {
          _playingSeen = true;
          _reducer.seek(start, now: _now());
          await _seekVerified(start);
          if (_disposed) return;
        }
        if (_disposed) return;
        // Deliberately not _sendPause(): this Pause is unstamped, so nothing
        // waits a settle after it (plan BE-17 item 3 stamps only pause(),
        // stop(), _attempt and stop_before_load).
        if (!play) await _retry701(_client.pause, quiet: true);
      } else if (play) {
        await _retry701(_client.play, stale: () => mine != _superseding);
        if (_disposed || mine != _superseding) return;
      }
      _resetWatchdog();
      _lastLiveAt = _now();
      _playingDueSince = play && !_playingSeen ? _now() : null;
      // PLAYING was seen above, so a late hand-off need not wait for a poll.
      if (play) _maybePushNext();
      _schedulePoll();
    } on Object catch (e) {
      if (mine != _superseding) {
        // A skip or stop overtook this load: its failure is no news.
        AppLogger.warning('UPnP superseded load ended: ${_why(e)}');
        return;
      }
      final refusal = _refusalOf(e);
      if (refusal != null &&
          !current.media.live &&
          _cur?.entry.token == current.token) {
        // The song was refused: the deck retries or skips, nothing to rethrow.
        AppLogger.warning('UPnP load refused: ${_why(e)}');
        return _refuse(current.token, refusal);
      }
      _fail('load ${_why(e)} after ${(_now() - startedAt).inMilliseconds} ms');
      rethrow;
    }
  }

  @override
  Future<void> setNext(RemoteEntry? next) => _serial(() async {
    _Held? held;
    try {
      held = next == null ? null : await _hold(next);
      if (next != null && held == null) return;
    } on Object {
      // Never leave a stale next queued behind a source we cannot serve.
      _queueNext(null);
      rethrow;
    }
    _queueNext(held);
  });

  void _queueNext(_Held? held) {
    _nxt = held;
    _reducer.setNext(held?.entry);
    _confirmedRemaining = Duration.zero;
    _readbackTimer?.cancel();
    _nextDirty = held != null || _pushedUri != null;
    _prune();
    _maybePushNext();
  }

  @override
  Future<void> play() => _serial(() async {
    final entered = _now();
    final mine = _superseding;
    _reducer.play();
    _resetWatchdog();
    _playingDueSince = _now();
    if (!_active &&
        _cur != null &&
        !_failed &&
        _cur?.entry.token != _refusedToken) {
      _active = true;
      _schedulePoll();
    }
    if (_livePaused && _active) {
      // pause() stopped the station: start it afresh, no recovery spent. A
      // failed attempt leaves _playingDueSince for the not-PLAYING rule.
      _livePaused = false;
      // A user resume is a fresh start: a later drop reloads, never a takeover.
      _liveReloadAt = null;
      await _attempt();
      return;
    }
    await _settle();
    if (_disposed) return;
    if (mine != _superseding) return;
    await _retry701(
      _client.play,
      budget: _userRetry - (_now() - entered),
      quiet: true,
      stale: () => mine != _superseding,
    );
  });

  @override
  Future<void> pause() => _serial(() {
    _playingDueSince = null;
    // A paused station would resume at a stale point or drop: stop it, and
    // play() starts it again.
    if (_cur?.entry.media.live ?? false) {
      _livePaused = true;
      _reducer.stop();
      _stopActivity();
      _emit(const RemoteStateChanged(RemotePlayState.paused));
      return _sendStop();
    }
    return _sendPause();
  });

  @override
  Future<void> seek(Duration position) => _serial(() async {
    _reducer.seek(position, now: _now());
    _resetWatchdog();
    await _quiet(_client.seek(position));
  });

  @override
  Future<void> stop() {
    _superseding++;
    return _serial(_stop);
  }

  Future<void> _stop() async {
    _reducer.stop();
    _playingDueSince = null;
    _stopActivity();
    await _sendStop();
  }

  @override
  Future<void> resume() async {
    if (!_active || _disposed) return;
    // The gap was the app's, not a stall of the renderer.
    _resetWatchdog();
    _resumedAt = _now();
    _schedulePoll(Duration.zero);
    final gena = _gena;
    if (gena != null && _genaStarted) {
      unawaited(
        gena.renewNow().catchError(
          (Object e) => AppLogger.warning('UPnP GENA renew: $e'),
        ),
      );
    }
  }

  /// Throws when it failed: the caller must not take [volume] for the level.
  @override
  Future<void> setVolume(double volume) =>
      _serial(() => _c(_client.setVolume(volume)));

  /// Cancels the timers and the GENA subscription and closes [events]. The
  /// renderer is left as it is: the controller alone stops it.
  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _stopActivity();
    // A pending settle wait ends now; its caller sees _disposed and returns.
    _settleTimer?.cancel();
    if (_settling case final w? when !w.isCompleted) w.complete();
    unawaited(_genaSub?.cancel());
    await _gena?.stop();
    for (final h in _held) {
      _unregister(h.url);
    }
    _held.clear();
    await _events.close();
  }

  // ---- GENA ---------------------------------------------------------------

  void _startGena() {
    final gena = _gena;
    if (gena == null || _genaStarted || flags.contains('poll_only')) return;
    _genaStarted = true;
    // A closed stream (callback revoked) or `gaveUp` just leaves polling.
    _genaSub = gena.events.listen(_onGena);
    unawaited(
      gena.start().catchError(
        (Object e) => AppLogger.warning('UPnP GENA start: $e'),
      ),
    );
  }

  void _onGena(GenaEvent event) {
    if (!_active) return;
    switch (event.kind) {
      case GenaEventKind.change:
        if (event.change case final change?) {
          _feed(RendererReport.fromChange(change, now: _now()));
        }
      case GenaEventKind.resync:
        // The snapshot is not fed: after a hand-back the renderer still holds
        // the previous session's URI and would read as a takeover. The poll
        // runs on the same serial lane, after any SetAVTransportURI.
        _schedulePoll(Duration.zero);
      case GenaEventKind.gaveUp:
        break;
    }
  }

  // ---- reducer ------------------------------------------------------------

  void _feed(RendererReport report) {
    if (_active) _apply(_reducer.report(report));
  }

  void _apply(List<AdvanceOutput> outputs) {
    for (final output in outputs) {
      switch (output) {
        case AdvanceEvent(:final event):
          _onEvent(event);
        case NextRefused():
          _disableSetNext(persist: true);
        case IgnoredNext():
          _manualAdvance();
        case ReissueNext():
          _nextDirty = true;
          _maybePushNext();
        case ReadMediaInfo():
          _bg(_readMediaInfo);
        case ReloadLive():
          _reloadLive();
      }
    }
  }

  /// A station's renderer went STOPPED on our URI: reload it through the
  /// shared recovery budget. STOPPED again soon after a reload is the user's
  /// Stop on the renderer, not another drop.
  void _reloadLive() {
    final at = _liveReloadAt;
    if (at != null && _now() - at < _recoveryForgiven) {
      return _onEvent(const RemoteExternalTakeover());
    }
    _startRecovery(reload: true);
  }

  void _onEvent(RemoteTransportEvent event) {
    switch (event) {
      case RemoteAdvanced(:final token):
        final known = _onAdvanced(token);
        _emit(event);
        // A flip is not proof of PLAYING: RemoteStarted comes from the poll
        // (PLAYING on the new URI), so a flip that never plays can still be
        // retried as neverStarted.
        if (known) _playingSeen = true;
        return;
      case RemoteExternalTakeover(stopped: true)
          when !_reducer.paused && _cur!.entry.token != _startedToken:
        // The song never played: the renderer could not fetch or decode it.
        if (!_justResumed) {
          return _refuse(_cur!.entry.token, RefusalKind.neverStarted);
        }
        _started(); // most likely heard while the app slept
        _stopActivity();
      case RemotePositionChanged(:final position):
        _lastPos = position;
      case RemoteEnded() || RemoteExternalTakeover() || RemoteFailed():
        _stopActivity();
      case RemoteStateChanged() ||
          RemoteRateChanged() ||
          RemoteLoadRefused() ||
          RemoteStarted():
        break;
    }
    _emit(event);
  }

  void _startNewTrack(_Held held) {
    _cur = held;
    if (_nxt?.entry.token == held.entry.token) _nxt = null;
    _pushedUri = null;
    _nextDirty = false;
    _recoveries = 0;
    _lastPos = Duration.zero;
    _lastDuration = null;
    _confirmedRemaining = Duration.zero;
    _resetWatchdog();
    _prune();
  }

  bool _onAdvanced(int token) {
    final held = _held.where((h) => h.entry.token == token).lastOrNull;
    if (held == null) return false;
    _loads++; // a recovery queued for the old track is stale
    _startNewTrack(held);
    return true;
  }

  /// The renderer ended the track without playing the queued next: load it
  /// and play. The renderer is told first, then the player (its `setNext`
  /// for the following track lands behind this load on the lane).
  void _manualAdvance() {
    final next = _nxt;
    if (next == null) return;
    // Only an end-ignore after a readback confirmed the next well before the
    // end proves the renderer cannot do SetNext; a late race says nothing.
    // A baked boundary's SetNext(T) is confirmed lead + F early, so its
    // ignore proves nothing about the renderer: it is a miss for the A2 rate
    // and SetNext stays on (else the rate could never fill a block).
    final baked = next.entry.media.headTrim != null;
    if (baked) {
      onBakedManualAdvance?.call();
    } else if (_confirmedRemaining >= _confirmedEarly) {
      _disableSetNext(persist: true);
    }
    _playingSeen = false;
    _resumedAt = null;
    _startNewTrack(next);
    _reducer.load(next.entry, null);
    final loads = ++_loads;
    final mine = _superseding;
    _bg(() async {
      if (loads != _loads || !_active || mine != _superseding) return;
      try {
        await _setUri(next, mine);
        // A load, stop or dispose during SetURI or the clear owns the renderer
        // now; a deck load or stop queued behind this item has not run yet.
        if (loads != _loads || !_active || mine != _superseding) return;
        await _retry701(
          _client.play,
          stale: () => loads != _loads || !_active || mine != _superseding,
        );
        if (loads != _loads || !_active || mine != _superseding) return;
        _playingDueSince = _now();
      } on RendererException catch (e) {
        final refusal = _refusalOf(e);
        if (refusal == null) return _fail('manual advance $e');
        // A newer load or stop owns the renderer: this refusal is stale.
        if (loads == _loads && _active) {
          AppLogger.warning('UPnP manual advance refused: $e');
          _refuse(next.entry.token, refusal);
        }
      }
    });
    _emit(RemoteAdvanced(next.entry.token));
  }

  // ---- SetNext ------------------------------------------------------------

  void _disableSetNext({required bool persist}) {
    final was = _setNextOk;
    _setNextOk = false;
    if (was) onSetNextOff?.call();
    if (!persist || _persisted) return;
    _persisted = true;
    final store = persistSupportsSetNext;
    if (store == null) return;
    unawaited(
      Future.sync(() => store(supported: false))
          .catchError((Object e) => AppLogger.warning('UPnP SetNext flag: $e')),
    );
  }

  /// SetNext only once the renderer plays the current track (a SetNext before
  /// PLAYING is dropped by some renderers), only when allowed.
  void _maybePushNext() {
    if (!_nextDirty || !_active || !_playingSeen) return;
    _nextDirty = false;
    if (!_canSetNext) return;
    final epoch = _reducer.epoch;
    _bg(() => _pushNext(epoch));
  }

  Future<void> _pushNext(int epoch) async {
    // Lane items queued before a load or another setNext run after it: only
    // the current state may push.
    if (!_active || !_playingSeen || !_canSetNext || epoch != _reducer.epoch) {
      // Not lost: the next PLAYING poll pushes again.
      if (_active && _canSetNext) _nextDirty = true;
      return;
    }
    final next = _nxt;
    if (next == null && _pushedUri == null) return;
    try {
      await _withLeanRetry(
        next?.didl ?? '',
        (didl) => _client.setNext(next?.url.toString() ?? '', didl),
      );
    } on RendererException catch (e) {
      if (next == null) return;
      switch (e.kind) {
        case RendererErrorKind.notImplemented:
          _disableSetNext(persist: true);
        case RendererErrorKind.transient || RendererErrorKind.rejected:
          _disableSetNext(persist: false);
        case RendererErrorKind.timeout || RendererErrorKind.io:
          _nextDirty = true; // the next poll tries again
      }
      return;
    }
    _pushedUri = next?.url;
    if (next == null) return;
    _readbackTimer?.cancel();
    _readbackTimer = timer(_readbackDelay, () => _bg(() => _readback(epoch)));
  }

  Future<RendererMedia?> _media() async {
    try {
      return await _c(_client.mediaInfo());
    } on RendererException {
      return null;
    }
  }

  /// `GetMediaInfo` after a SetNext: did the renderer keep it?
  Future<void> _readback(int epoch) async {
    final RendererMedia media;
    try {
      media = await _c(_client.mediaInfo());
    } on RendererException catch (e) {
      // Only "not implemented" proves the readback useless; a timeout or IO
      // error says nothing (the gate keeps waiting for a confirmation).
      if (e.kind == RendererErrorKind.notImplemented) _readbackBroken = true;
      return;
    }
    final next = media.nextUri?.trim() ?? 'NOT_IMPLEMENTED';
    _readbackBroken = next == 'NOT_IMPLEMENTED';
    if (_readbackBroken) return;
    if (next.isNotEmpty && next == _nxt?.url.toString()) {
      final total = _lastDuration ?? _cur?.entry.media.duration;
      _confirmedRemaining = total == null ? Duration.zero : total - _lastPos;
    }
    _feed(
      RendererReport(
        now: _now(),
        nextUri: next,
        avTransportUri: media.currentUri,
        readbackEpoch: epoch,
      ),
    );
  }

  /// The reducer asked about NextURI: answered as a plain report (never a
  /// readback, never a `NextRefused`).
  Future<void> _readMediaInfo() async {
    final media = await _media();
    final next = media?.nextUri?.trim();
    if (next == null || next == 'NOT_IMPLEMENTED') return;
    _feed(RendererReport(now: _now(), nextUri: next));
  }

  // ---- polling ------------------------------------------------------------

  Duration _pollInterval() {
    final live = _lastLiveAt;
    // Keep the 1 s cadence through the 3 s STOPPED grace.
    return live != null && _now() - live <= stoppedGrace + _livePoll
        ? _livePoll
        : _idlePoll;
  }

  void _schedulePoll([Duration? delay]) {
    if (!_active || _disposed) return;
    _pollTimer?.cancel();
    _pollTimer = timer(delay ?? _pollInterval(), () {
      if (_pollQueued) return;
      _pollQueued = true;
      _bg(_poll);
    });
  }

  Future<(RendererPosition, TransportInfo)?> _pollOnce() async {
    try {
      final position = await _c(_client.positionInfo());
      if (!_active) return null;
      return (position, await _c(_client.transportInfo()));
    } on RendererException {
      return null;
    }
  }

  Future<void> _poll() async {
    _pollQueued = false;
    if (!_active) return;
    polls++;
    try {
      final polled = await _pollOnce();
      if (polled == null || !_active) return;
      final (position, info) = polled;
      final (before, token) = (_lastPos, _cur?.entry.token);
      final now = _now();
      final state = info.currentTransportState;
      if (state == TransportState.playing ||
          state == TransportState.transitioning) {
        _lastLiveAt = now;
      }
      final duration = position.duration;
      if (duration != null && duration > Duration.zero) {
        _lastDuration = duration;
      }
      var trackUri = position.trackUri;
      if ((state == TransportState.stopped ||
              state == TransportState.noMediaPresent) &&
          !_namesCurrent(trackUri) &&
          trackUri?.trim() != _nxt?.url.toString()) {
        // gmrender moves CurrentTrackURI only on Play: between our SetURI and
        // Play it still names the previous session. Its CurrentURI is ours.
        final media = await _media();
        if (!_active) return;
        final current = media?.currentUri?.trim();
        if (current != null && current == _cur?.url.toString()) trackUri = null;
      }
      _feed(
        RendererReport(
          now: now,
          state: state,
          trackUri: trackUri,
          position: position.position,
          duration: duration,
        ),
      );
      if (!_active) return;
      if (state == TransportState.playing) _playingDueSince = null;
      final station = _cur?.entry.media.live ?? false;
      // A station has no RelTime worth judging: many renderers report 0:00:00.
      _watch(now, state, station ? null : position.position, station: station);
      if (station && state == TransportState.playing) {
        if (_namesCurrent(position.trackUri)) _watchServed(now);
        // The null-position watch never forgives; bytes moving (or no byte
        // signal) does, so a wedged station reaches the cap.
        if (_servedBase == null &&
            _recoveries > 0 &&
            now - _lastRecoveryAt >= _recoveryForgiven) {
          _recoveries = 0;
        }
      }
      if (state == TransportState.playing && _namesCurrent(position.trackUri)) {
        _playingSeen = true;
        if (station ||
            position.position == null ||
            _lastPos > (_cur?.entry.token == token ? before : Duration.zero)) {
          _started();
        }
        _maybePushNext();
      }
    } finally {
      _schedulePoll();
    }
  }

  bool _namesCurrent(String? uri) {
    final v = uri?.trim();
    return v == null || v.isEmpty || v == _cur?.url.toString();
  }

  // ---- watchdog -----------------------------------------------------------

  /// A station PLAYING with no byte fetched for [_stallAfterLoad] (the renderer
  /// wedged without ever opening the relay) is a stall. Bytes flowing once
  /// disarms the rule: a later stall is the renderer's to report.
  // ponytail: a track whose RelTime is null is not judged by bytes (the
  // position watch only covers a RelTime stuck at a value); add that if a
  // renderer that never fetches a track is seen.
  void _watchServed(Duration now) {
    final base = _servedBase;
    final url = _cur?.url;
    final served = base == null || url == null ? null : servedBytes?.call(url);
    if (base == null || served == null) return;
    if (served > base) {
      _servedBase = null;
      _servedSince = null;
      return;
    }
    final since = _servedSince ??= now;
    if (now - since >= _stallAfterLoad) _startRecovery();
  }

  void _resetWatchdog() {
    _wdBaseline = false;
    _wdPos = null;
    _changedAt = _now();
    _moved = false;
  }

  /// PLAYING/TRANSITIONING with no position change for 10 s (15 s until the
  /// position has moved once after a load or advance) is a stall, and so is a
  /// renderer that sits in any other state 15 s after we told it to play.
  void _watch(
    Duration now,
    TransportState? state,
    Duration? reported, {
    bool station = false,
  }) {
    final live =
        state == TransportState.playing ||
        state == TransportState.transitioning;
    final due = _playingDueSince;
    // A station is never judged by position, so TRANSITIONING forever (a 502
    // relay) is caught by the not-PLAYING rule too.
    final waiting = !live || (station && state == TransportState.transitioning);
    if (state != null &&
        waiting &&
        due != null &&
        now - due >= _noPlayingAfter) {
      return _startRecovery();
    }
    // No RelTime while TRANSITIONING counts as not moving; while PLAYING it
    // proves nothing.
    final position =
        reported ??
        (state == TransportState.transitioning ? Duration.zero : null);
    if (!live || position == null) return _resetWatchdog();
    if (!_wdBaseline) {
      _wdBaseline = true;
      _wdPos = position;
      return;
    }
    if (position != _wdPos) {
      _wdPos = position;
      _changedAt = now;
      _moved = true;
      // ponytail: progress for 30 s forgives earlier recoveries.
      if (_recoveries > 0 && now - _lastRecoveryAt >= _recoveryForgiven) {
        _recoveries = 0;
      }
      return;
    }
    if (now - _changedAt < (_moved ? _stall : _stallAfterLoad)) return;
    _startRecovery();
  }

  void _startRecovery({bool reload = false}) {
    if (_recovering) return;
    _recovering = true;
    final loads = _loads;
    _bg(() async {
      try {
        await _recover(loads, reload: reload);
      } finally {
        _recovering = false;
      }
    });
  }

  /// Stop, SetURI, Play, wait for PLAYING, Seek back; the third stall in a
  /// row is [RemoteFailed].
  Future<void> _recover(int queuedAt, {bool reload = false}) async {
    // A load queued before this ran owns the renderer now.
    var loads = queuedAt;
    var counted = false; // one stall per episode, not per attempt
    while (_active && loads == _loads) {
      // A stall in the last seconds of a track is its end: replaying would
      // end the same way. Not an end-ignore, so SetNext stays enabled.
      final cur = _cur;
      final total = _lastDuration ?? cur?.entry.media.duration;
      if (cur != null &&
          !cur.entry.media.live &&
          total != null &&
          // A track this short is all "near the end": recover it instead.
          total > nearEndWindow &&
          _lastPos >= total - nearEndWindow) {
        _confirmedRemaining = Duration.zero;
        if (_nxt != null) {
          _manualAdvance();
        } else {
          _onEvent(const RemoteEnded());
        }
        return;
      }
      if (!counted) {
        counted = true;
        onStall?.call(paced: cur?.entry.media.tail != null);
      }
      if (_recoveries >= _maxRecoveries) {
        // Never played (the G9 shape, a 404 wedge) though the renderer still
        // answers: the song, not the renderer.
        return cur != null &&
                !cur.entry.media.live &&
                _failures == 0 &&
                _startedToken != cur.entry.token
            ? _refuse(cur.entry.token, RefusalKind.neverStarted)
            : _fail('stalled after $_recoveries recoveries');
      }
      _recoveries++;
      watchdogRecoveries++;
      _lastRecoveryAt = _now();
      if (await _attempt()) {
        if (reload) _liveReloadAt = _now();
        return;
      }
      loads = _loads;
    }
  }

  Future<bool> _attempt() async {
    final cur = _cur;
    if (cur == null) return true;
    final at = _lastPos;
    final mine = _superseding;
    // The reload clears the renderer's NextURI (_setUri): the reducer and the
    // SetNext path start over, and our own STOPPED is not a takeover.
    _reducer.load(cur.entry, _nxt?.entry, position: at);
    _loads++;
    _readbackTimer?.cancel();
    _pushedUri = null;
    _playingSeen = false;
    _nextDirty = _nxt != null;
    _confirmedRemaining = Duration.zero;
    try {
      await _sendStop();
      await _settle();
      if (_disposed) return true;
      await _setUri(cur);
      if (_disposed) return true;
      await _retry701(_client.play, stale: () => mine != _superseding);
      if (_disposed || mine != _superseding) return true;
      if (!await _waitPlaying()) return false;
      _playingSeen = true;
      if (at > Duration.zero && cur.entry.media.ranged) {
        _reducer.seek(at, now: _now());
        await _seekVerified(at);
      }
    } on RendererException {
      // A SetURI the renderer rejects here is deliberate neverStarted (or a
      // failure once started) via the recovery budget, never a counted refusal.
      return false;
    }
    // The next PLAYING poll clears it: STOPPED after a recovery is retried.
    _playingDueSince = _now();
    _resetWatchdog();
    _lastLiveAt = _now();
    _maybePushNext();
    return true;
  }

  Future<bool> _waitPlaying() async {
    final end = _now() + _playingWait;
    while (_active) {
      try {
        final info = await _c(_client.transportInfo());
        if (info.currentTransportState == TransportState.playing) return true;
      } on RendererException {
        // Counted by _c; keep waiting out the 5 s.
      }
      if (_now() >= end || !_active) return false;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  /// Seek, retried once (701 right after Play); still refused, play on from
  /// the start. True when the renderer accepted the Seek.
  Future<bool> _seek(Duration position) async {
    for (var attempt = 0; attempt < 2 && !_disposed; attempt++) {
      try {
        await _c(_client.seek(position));
        return true;
      } on RendererException catch (e) {
        if (e.kind == RendererErrorKind.notImplemented || attempt == 1) {
          return false;
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    return false;
  }

  /// [_seek] plus a readback: some renderers (gmrender) report PLAYING before
  /// they can seek and drop a Seek sent then with a success answer. Repeats
  /// while the position is short of [target], a few tries within
  /// [_seekVerifyWindow]. No retries without a readback (Seek refused, no
  /// position) or when the position did not change since the previous try (a
  /// renderer stuck at 0:00:00 would only rebuffer). A readback naming
  /// another URI than the one just set counts as not landed.
  Future<void> _seekVerified(Duration target) async {
    final end = _now() + _seekVerifyWindow;
    Duration? previous;
    for (var tries = 1; ; tries++) {
      if (!await _seek(target) || _disposed) return;
      final RendererPosition info;
      try {
        info = await _c(_client.positionInfo());
      } on RendererException {
        return;
      }
      final landed = info.position;
      // A readback naming another track (the old pipeline right after a
      // SetURI) proves nothing: not landed, retry; no unchanged-readback stop.
      final named = _namesCurrent(info.trackUri);
      if (!named && (tries >= _seekTries || _now() >= end)) {
        // No URI in the log: stream URLs carry auth parameters.
        AppLogger.warning('UPnP seek unverified: readbacks name another track');
      }
      if (landed == null ||
          (named && landed >= target - _seekTolerance) ||
          (named && landed == previous) ||
          tries >= _seekTries ||
          _now() >= end) {
        return;
      }
      previous = named ? landed : null;
      await Future<void>.delayed(_seekRetryGap);
      if (_disposed) return;
    }
  }
}

// ---- proxy mapping --------------------------------------------------------

/// The proxy [RemoteSourceMapper]: what the renderer will be offered, without
/// registering anything (the [proxyPresenter] does that when the transport
/// loads the entry). The URL is a placeholder, never sent to a renderer.
/// A station maps to a live entry. Throws [UnsupportedError] for what the
/// proxy cannot serve (an offset transcode, adaptive streams).
// ponytail: a Subsonic `format` query on a remote URL means a transcode, so
// not ranged; B7a's direct mapper may know better.
RemoteMedia proxyRemoteSourceMapper(AudioSource source) {
  if (source is! IndexedAudioSource) {
    throw UnsupportedError('Not a queue source');
  }
  final tag = source.tag;
  final item = tag is MediaItem ? tag : null;
  if (item?.extras?['isRadio'] == true ||
      (item?.id.startsWith('radio:') ?? false)) {
    // The presenter resolves and relays the real URL; HLS is refused there
    // (a throw here would strand a start-while-casting on a silent deck).
    return RemoteMedia(
      url: Uri(
        scheme: 'navis-source',
        host: 'queue',
        path: '/${identityHashCode(source)}',
      ),
      mime: 'audio/mpeg',
      duration: null,
      ranged: false,
      live: true,
    );
  }
  if (source.positionOffset > Duration.zero) {
    throw UnsupportedError('An offset stream cannot be cast');
  }
  if (source is HlsAudioSource || source is DashAudioSource) {
    throw UnsupportedError('An adaptive stream cannot be cast');
  }
  final uri = source is UriAudioSource ? source.uri : null;
  final path = uri?.path ?? '';
  final dot = path.lastIndexOf('.');
  final format =
      item?.extras?['resolvedFormat'] as String? ??
      uri?.queryParameters['format'] ??
      (dot > path.lastIndexOf('/') && dot < path.length - 1
          ? path.substring(dot + 1)
          : 'bin');
  return RemoteMedia(
    url: Uri(
      scheme: 'navis-source',
      host: 'queue',
      path: '/${identityHashCode(source)}',
    ),
    mime: audioMimeTypeFor(format),
    duration: item?.duration,
    ranged:
        uri == null ||
        uri.scheme == 'file' ||
        !uri.queryParameters.containsKey('format'),
  );
}

/// A live station's mime from its origin `Content-Type` [type]: FLAC and Ogg
/// keep their own label; anything else (MP3, AAC, unknown) stays [fallback].
// ponytail: no `codecs=` for Ogg (needs the first pages); Opus/Vorbis alike.
String _liveMime(String type, String fallback) {
  // [type] is `probeLiveType`'s: lower-cased, no parameters.
  final sub = type.split('/').last.replaceFirst('x-', '');
  return switch (sub) {
    'flac' => 'audio/flac',
    'ogg' || 'opus' || 'vorbis' => 'audio/ogg',
    _ => fallback,
  };
}

/// The proxy [UpnpPresenter]: registers the entry on the cast media [session]
/// and describes it in DIDL for the renderer whose ConnectionManager sink list
/// is [sink]. A format the renderer does not accept is refused with an
/// [UnsupportedError] (B7a hands the transport an MP3 source for those).
UpnpPresenter proxyPresenter(
  CastMediaSession session, {
  required List<ProtocolInfo> sink,
  bool plainProtocolInfo = false,
  void Function(RemoteEntry entry, String title)? onIcyTitle,
  Future<File?> Function(MediaItem item)? artFile,
  Future<TrackMeta?> Function(MediaItem item)? trackMeta,
}) {
  final art = <String, Uri>{};
  return (entry) async {
    final source = entry.source;
    if (source is! IndexedAudioSource) {
      throw UnsupportedError('Not a queue source');
    }
    final tag = source.tag;
    final item = tag is MediaItem ? tag : null;
    if (entry.media.live) {
      if (source is! UriAudioSource) {
        throw const StationNotCastable('not a uri source');
      }
      final station = await session.resolveStation(source.uri);
      final mime = _liveMime(
        await session.probeLiveType(station),
        entry.media.mime,
      );
      final match = matchFormat(sink, mime);
      if (match.transcode) {
        throw const StationNotCastable('renderer rejects the format');
      }
      final url = session.registerLiveUpstream(
        station,
        onIcyTitle: onIcyTitle == null
            ? null
            : (title) => onIcyTitle(entry, title),
      );
      if (!plainProtocolInfo) {
        session.setDlnaFeatures(
          url,
          dlnaFeatures(match, ranged: false, duration: null),
        );
      }
      return (
        url: url,
        art: null,
        meta: null,
        served: entry.media.copyWith(mime: mime),
        didl: buildTrackDidl(
          id: item?.id ?? '${entry.token}',
          uri: url.toString(),
          title: item?.title ?? '',
          artist: item?.artist,
          album: item?.album ?? '',
          duration: null,
          artUri: null,
          format: match,
          ranged: false,
          plainProtocolInfo: plainProtocolInfo,
        ),
      );
    }
    // A rendered entry (the bridge holds its file) is served as a ranged WAV.
    final rendered = entry.media.renderedFile;
    final url = rendered != null
        ? await _registerRendered(session, entry.media, rendered)
        : switch (await session.registerQueueSource(source, tag: item)) {
            CastSourceRegistered(:final url) => url,
            CastSourceUnsupported(:final reason) => throw UnsupportedError(
              'The cast proxy cannot serve this source: $reason',
            ),
          };
    try {
      // The minted path ends in the served format.
      final match = matchFormat(sink, url.pathSegments.last.split('.').last);
      if (match.transcode) {
        throw UnsupportedError('The renderer does not accept this format');
      }
      // The cover and the library lookup run side by side, so a cold cover
      // fetch and the DB never add up inside the serialized load.
      // (The lookup never throws, so a failing cover cannot orphan an error.)
      final metaLookup = resolveTrackMeta(trackMeta, item);
      final file = await _coverFile(item, artFile);
      final meta = await metaLookup;
      Uri? artUri;
      if (file != null) {
        // ignore: avoid_slow_async_io, once per cover, off the UI path.
        if (art[file.path] == null && await file.exists()) {
          art[file.path] = session.registerArt(file);
        }
        artUri = art[file.path];
      }
      final duration = entry.media.duration ?? item?.duration ?? Duration.zero;
      final ranged = rendered != null || entry.media.ranged;
      if (!plainProtocolInfo) {
        session.setDlnaFeatures(
          url,
          dlnaFeatures(match, ranged: ranged, duration: duration),
        );
      }
      return (
        url: url,
        art: artUri,
        meta: meta,
        served: rendered == null
            ? null
            : entry.media.copyWith(url: url, mime: 'audio/wav', ranged: true),
        didl: buildTrackDidl(
          id: item?.id ?? '${entry.token}',
          uri: url.toString(),
          title: item?.title ?? '',
          artist: item?.artist,
          album: item?.album ?? '',
          duration: duration,
          artUri: artUri?.toString(),
          format: match,
          ranged: ranged,
          plainProtocolInfo: plainProtocolInfo,
          meta: meta,
        ),
      );
    } on Object {
      session.unregister(url); // never served: nobody else knows this URL
      rethrow;
    }
  };
}

/// A rendered WAV on the cast server: the whole file, or (a crossfade entry)
/// a head-trimmed slice with its late-bound tail slot and pacing. Every call
/// registers afresh, so a re-presented token gets a new, unlocked slot.
Future<Uri> _registerRendered(
  CastMediaSession session,
  RemoteMedia media,
  File file,
) async {
  final tail = media.tail;
  final trim = media.headTrim;
  if (tail == null && trim == null) {
    return session.registerFile(file, format: 'wav');
  }
  final raf = await file.open();
  final ByteData head;
  final int size;
  try {
    head = ByteData.sublistView(await raf.read(44));
    size = await raf.length();
  } finally {
    await raf.close();
  }
  final channels = head.getUint16(22, Endian.little);
  final rate = head.getUint32(24, Endian.little);
  final frame = channels * 2;
  final skip = trim ?? 0;
  final kept = (size - 44) ~/ frame - skip;
  return session.registerSlices(
    'wav',
    length: 44 + kept * frame,
    open: wavSliceOpener(
      file,
      pcmWavHeader(channels: channels, sampleRate: rate, dataLen: kept * frame),
      skip: 44 + skip * frame,
    ),
    tail: tail == null
        ? null
        : CastTail(
            start: 44 + tail.startFrame * frame,
            lock: tail.lock,
            lockTimeout: tail.lockTimeout,
          ),
    pacing: tail == null
        ? null
        : CastPacing(
            allowedEnd: (byte) =>
                44 + tail.allowedEndFrame(max(0, byte - 44) ~/ frame) * frame,
            farFromTail: tail.farFromTail,
          ),
  );
}

/// A queue's tag never carries `artCacheFile`: the resolver finds the cover.
Future<File?> _coverFile(
  MediaItem? item,
  Future<File?> Function(MediaItem item)? artFile,
) async {
  final extra = item?.extras?['artCacheFile'];
  if (extra is String && extra.isNotEmpty) return File(extra);
  return item == null ? null : await artFile?.call(item);
}
