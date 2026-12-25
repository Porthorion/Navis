import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:just_audio/just_audio.dart' show IndexedAudioSource;
import 'package:meta/meta.dart' show visibleForTesting;
import 'package:navis/src/features/casting/data/googlecast/cast_media_channel.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_queue_reducer.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_receiver_channel.dart'
    show CastReceiverChannel, castInt;
import 'package:navis/src/features/casting/data/googlecast/cast_receiver_session.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart'
    show TrackMeta, UpnpPresenter;
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:navis/src/utils/app_logger.dart';

/// No acknowledgement this long after the load was sent: one GET_STATUS, then
/// [RemoteFailed] (C4a open question "superseding stall").
const _ackTimeout = Duration(seconds: 10);
const _pollEvery = Duration(seconds: 5);
const _rejoinWait = Duration(seconds: 11); // reconnectBudget + 1 s
const _statusIdCap = 32;

/// The contentType the receiver is told (decision 10): the served path's
/// extension first (a proxy URL may carry a generic mime), else [mime].
String castContentType(Uri url, String mime) {
  final name = url.pathSegments.isEmpty ? '' : url.pathSegments.last;
  final dot = name.lastIndexOf('.');
  return switch (dot < 0 ? '' : name.substring(dot + 1).toLowerCase()) {
    'flac' => 'audio/flac',
    'mp3' => 'audio/mpeg',
    'm4a' || 'mp4' => 'audio/mp4',
    'aac' => 'audio/aac',
    'wav' => 'audio/wav',
    _ => mime,
  };
}

/// What the Navis receiver shows for a live station: the phone's merged title,
/// artist and (LAN-served) art, bound to the station's `MediaItem.id`.
typedef CastNowPlaying = ({String id, String? title, String? artist, Uri? art});

class _Ack {
  new() {
    done.future.ignore(); // an error here is also thrown to the awaiting load
  }
  final done = Completer<void>();

  /// The receiver answered the load, settled it with a status, or the load is
  /// no longer wanted: media commands queued behind it may now be sent.
  final settled = Completer<void>();

  /// The load command was sent (a reducer state of an older load must not
  /// count as this one's acknowledgement).
  bool minted = false;

  /// How many times the load was sent: a timeout round of an older send must
  /// not judge a newer one.
  int sends = 0;
}

/// [RemoteTransport] over a joined [CastReceiverSession] (decisions 3, 5, 7,
/// 9, 11, 12, 14 of the phase-4 plan).
///
/// The controller owns the session: [dispose] never disposes it or stops the
/// app. Every command goes through `session.request` on the media namespace;
/// a [CastQueueReducer] decides advances, end, failure and takeover from every
/// MEDIA_STATUS and error (one feed path; replies to our GET_STATUS skip the
/// broadcast feed and reach the reducer through [CastQueueReducer.onStatusReply]).
///
/// Latest wins: [load] bumps a generation at call time, and a lane op of an
/// older generation sends nothing. A command that fails with
/// [CastConnectionLost] waits for the session's own rejoin (never forces a
/// re-dial) and retries once. After a session-terminal event the transport is
/// silent.
class CastTransport implements RemoteTransport, RemoteRateControl {
  new({
    required this._session,
    required this.nonce,
    required this._present,
    required this._unregister,
    this.supportsSetNext,
    this.persistSupportsSetNext,
    this.onBakedGap,
    this.onBakedManualAdvance,
    this.onPerTrack,
    @visibleForTesting this._now = DateTime.now,
  }) {
    _perTrack = supportsSetNext == false;
    _transportId = _session.transportId;
    _inbound = _session.mediaInbound.listen(_onInbound);
    _sessionSub = _session.events.listen(_onSession);
  }

  final CastReceiverSession _session;

  /// The controller session's random nonce (`customData.s`).
  final String nonce;
  final UpnpPresenter _present;
  final void Function(Uri) _unregister;

  /// Stored result of the QUEUE_LOAD probe: false means per-track `LOAD` from
  /// the start.
  final bool? supportsSetNext;

  /// Stores `supportsSetNext = false`, only after two refused QUEUE_LOADs.
  final FutureOr<void> Function({required bool supported})?
  persistSupportsSetNext;

  /// A baked boundary (the receiver landed on a head-trimmed T) was measured:
  /// the silence between N's last audio and T's first, from the statuses.
  final void Function(Duration gap)? onBakedGap;

  /// The receiver ignored the queued baked T and the app loaded it by hand: a
  /// miss, whatever the load's silence was (as on UPnP).
  final void Function()? onBakedManualAdvance;

  /// The queue stopped working (QUEUE_LOAD or QUEUE_INSERT refused): the
  /// controller republishes the capabilities (crossfade needs the queue).
  final void Function()? onPerTrack;
  final DateTime Function() _now;

  late final _media = CastMediaChannel(ids: _session.ids);
  late final _reducer = CastQueueReducer(nonce: nonce);
  final _events = StreamController<RemoteTransportEvent>.broadcast();
  late final StreamSubscription<Map<String, dynamic>> _inbound;
  late final StreamSubscription<CastSessionEvent> _sessionSub;
  final _held = <RemoteEntry>[];

  /// Cover URL per held entry (identity: a re-held token is a new entry).
  final _art = Map<RemoteEntry, Uri>.identity();
  final _meta = Map<RemoteEntry, TrackMeta>.identity();

  /// How many held entries still carry track metadata (a drop must clear it).
  @visibleForTesting
  int get metaEntryCount => _meta.length;
  final _statusIds = <int>{};
  final _rejoinWaiters = <Completer<bool>>[];
  Future<void> _lane = Future.value();
  Timer? _poll;
  Timer? _ackTimer;
  _Ack? _ack;

  /// The newest load whose reply is outstanding (it outlives [_ack], which
  /// ends at the first BUFFERING).
  _Ack? _open;
  RemoteEntry? _cur;
  RemoteEntry? _nxt;
  String? _transportId;
  RemotePlayState _state = RemotePlayState.stopped;
  int _gen = 0;
  bool _perTrack = false;

  /// The receiver plays the queued next itself (no per-track `LOAD`): the
  /// crossfade gate's "gapless now".
  bool get queuesGapless => !_perTrack;

  /// The receiver has the queued next (its itemId is known): a lock may
  /// replace it. False before the load's reply or a status named it. After a
  /// lock's `setNext(T)` this doubles as the QUEUE_INSERT ack check: a lost
  /// reply names no itemId, so the deck falls back to a plain tail.
  bool get nextConfirmed {
    final next = _nxt;
    return next != null && _reducer.itemIdOf(next.token) != null;
  }

  void _noQueue() {
    if (_perTrack) return;
    _perTrack = true;
    onPerTrack?.call();
  }

  bool _persisted = false;

  /// Newest position of the current item and when it arrived (null after a
  /// pause, seek or load: the gap sum needs unbroken playback).
  ({Duration position, DateTime at, double rate})? _note;

  /// The rate the newest status says the receiver plays at (it may ignore or
  /// refuse what was asked, so [_wantRate] is not the truth).
  double _seenRate = 1;

  /// A baked T became current: what N still had to play when its last status
  /// came, and when that was. Closed by T's first PLAYING status.
  ({Duration remaining, DateTime at, double rate})? _bakedFrom;
  DateTime? _bakedStart;
  bool _started = false;
  bool _wantPlay = true;
  bool _livePaused = false;
  CastNowPlaying? _nowPlaying;
  String? _lastPush;

  /// The current load was acknowledged: the receiver has its item, so a
  /// NOW_PLAYING for the item's contentId can match.
  bool _acked = false;
  bool _silent = false;
  bool _disposed = false;

  /// The rate the app wants; CAF may reset it on a load, so a status that
  /// disagrees re-sends it (at most [_rateFixCap] times in a row).
  double _wantRate = 1;
  bool _rateOff = false;
  int _rateFixes = 0;
  int _ratesQueued = 0;

  /// The load generation whose current entry the receiver refused.
  int? _refusedGen;
  static const _rateFixCap = 2;

  /// Diagnostics for the controller (C6b): advances reported, loads sent and
  /// whether QUEUE_LOAD fell back to per-track `LOAD`.
  int advances = 0;
  int loads = 0;
  bool queueFallback = false;

  @override
  Stream<RemoteTransportEvent> get events => _events.stream;

  void _emit(RemoteTransportEvent event) {
    if (_silent || _disposed) return;
    switch (event) {
      case RemoteAdvanced(:final token):
        advances++;
        final held = _held.where((h) => h.token == token).firstOrNull;
        if (held != null) {
          _openGap(held);
          _setCur(held);
          _nxt = null; // the reducer and the player forget it too
          _livePaused = false;
          _prune();
        }
      case RemoteStateChanged(:final state):
        if (state == RemotePlayState.paused) _dropGap();
        _state = state;
        if (state == RemotePlayState.playing) _wantPlay = true;
        if (state == RemotePlayState.paused) _wantPlay = false;
        if (state == RemotePlayState.playing ||
            state == RemotePlayState.paused) {
          _release(_open); // the load took effect (its reply may be lost)
        }
      case RemoteFailed():
        _state = RemotePlayState.stopped;
        _failAck();
      case RemoteEnded() || RemoteExternalTakeover():
        _state = RemotePlayState.stopped;
      case RemoteLoadRefused():
        // Non-terminal: no latch, the deck's next `load` re-arms everything.
        _state = RemotePlayState.stopped;
        _refusedGen = _gen;
        _cancelAck();
      case RemoteStarted(:final token):
        if (_bakedFrom != null && _cur?.token == token) _bakedStart = _now();
      case RemotePositionChanged(:final position):
        _closeGap(position);
      case RemoteRateChanged():
        break;
    }
    _syncPoll();
    _events.add(event);
    // One terminal event, then silence (the controller hands back).
    if (event is RemoteFailed || event is RemoteExternalTakeover) {
      _silent = true;
      _reducer.stopped();
      _cancelAck();
      _releaseWaiters(rejoined: false);
    }
  }

  // ---- baked boundary gap (BE-31 E) ----------------------------------------

  void _dropGap() {
    _note = null;
    _bakedFrom = null;
    _bakedStart = null;
  }

  /// The receiver advanced to [next]: a head-trimmed one (a baked T) starts a
  /// gap measurement from N's newest status.
  void _openGap(RemoteEntry next) {
    final from = _note;
    final duration = _cur?.media.duration;
    _bakedStart = null;
    _note = null; // a status of the track before N must never feed N's gap
    _bakedFrom = next.media.headTrim == null || from == null || duration == null
        ? null
        : (remaining: duration - from.position, at: from.at, rate: from.rate);
  }

  /// T's first PLAYING status carried [position]: the silence is the wall time
  /// since N's last status less what N still had to play and T already has.
  void _closeGap(Duration position) {
    final from = _bakedFrom;
    final start = _bakedStart;
    if (from != null && start != null) {
      _bakedFrom = _bakedStart = null;
      final played =
          from.remaining.inMicroseconds / from.rate +
          position.inMicroseconds / _seenRate;
      final gap = start.difference(from.at).inMicroseconds - played;
      onBakedGap?.call(Duration(microseconds: gap.round()));
    }
    if (_state == RemotePlayState.playing) {
      _note = (position: position, at: _now(), rate: _seenRate);
    }
  }

  // ---- lane, requests -----------------------------------------------------

  // ponytail: _serial, _bg, _prune and the manual advance mirror
  // UpnpTransport; extract a shared helper when that reviewed file is next
  // opened.
  Future<void> _serial(Future<void> Function() op) {
    final result = _lane.then((_) async {
      if (!_disposed) await op();
    });
    _lane = result.then((_) {}, onError: (Object _) {});
    return result;
  }

  void _bg(Future<void> Function() op) => unawaited(
    _serial(op).catchError((Object e) {
      AppLogger.warning('Cast transport: $e');
    }),
  );

  /// Sends one media command now. `id` is the request id it minted, null when
  /// the request failed before minting (then `ids.last` is someone else's).
  /// Null when [build] needs a media session id we do not know (logged).
  /// [session] overrides the id for this one build.
  ({Future<Map<String, dynamic>> reply, int? id})? _request(
    String Function() build, {
    int? session,
  }) {
    final keep = _media.mediaSessionId;
    if (session != null) _media.mediaSessionId = session;
    final String payload;
    try {
      payload = build();
      // ignore: avoid_catching_errors, the C2 builders signal it only so.
    } on StateError {
      // The C2 builders throw StateError while no session id is known.
      AppLogger.warning('Cast transport: no media session yet');
      return null;
    } finally {
      _media.mediaSessionId = keep;
    }
    final before = _session.ids.last;
    final reply = _session.request(
      CastMediaChannel.mediaNamespace,
      jsonDecode(payload) as Map<String, dynamic>,
    );
    final after = _session.ids.last;
    return (reply: reply, id: after == before ? null : after);
  }

  /// A media command with the rejoin rule: [CastConnectionLost] waits for the
  /// session's own rejoin and re-sends once (re-built, so it carries the
  /// newest session id) if [gen] is still current and [settled] is not true.
  /// [onSent] runs synchronously
  /// after every send that minted an id. Null: nothing came back (timeout,
  /// stale, silent, closed).
  Future<Map<String, dynamic>?> _send(
    String Function() build,
    int gen, {
    void Function(int id)? onSent,
    bool Function()? settled,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      if (_silent || _disposed || gen != _gen) return null;
      final sent = _request(build);
      if (sent == null) return null;
      if (sent.id case final id?) onSent?.call(id);
      try {
        return await sent.reply;
      } on CastConnectionLost {
        if (!await _rejoined() || (settled?.call() ?? false)) return null;
      } on CastSessionError catch (e) {
        if (e is! CastSessionClosed) AppLogger.warning('Cast transport: $e');
        return null;
      }
    }
    return null;
  }

  bool _refused(Map<String, dynamic>? reply) =>
      reply != null && reply['type'] == 'INVALID_REQUEST';

  /// [_send], and on INVALID_REQUEST (a session id that flipped): GET_STATUS,
  /// then the rebuilt command once more. The caller judges a second refusal.
  Future<Map<String, dynamic>?> _retrying(
    String Function() build,
    int gen, {
    void Function(int id)? onSent,
    bool Function()? settled,
  }) async {
    final first = await _send(build, gen, onSent: onSent, settled: settled);
    if (!_refused(first)) return first;
    await _status();
    return await _send(build, gen, onSent: onSent, settled: settled);
  }

  void _release(_Ack? ack) {
    if (ack != null && !ack.settled.isCompleted) ack.settled.complete();
    if (identical(_open, ack)) _open = null;
  }

  /// A receiver may drop or overwrite PLAY, PAUSE and SEEK sent before it has
  /// answered the load (it applies the item's autoplay at the reply), so
  /// media commands wait for the load to settle: at most the reply timeout.
  // ponytail: a receiver still BUFFERING when that timeout fires may drop the
  // command again; add a re-assert only if a device shows it. A link lost
  // after the ack keeps the gate until the next PLAYING/PAUSED status (or a
  // newer load, stop, hand-back, dispose, or one reply timeout after the
  // rejoin), and any such status releases it,
  // also another sender's pause (N3: the receiver's autoplay may then still
  // overwrite the command; the reducer filters most foreign statuses).
  Future<void> _loadSettled() => _open?.settled.future ?? Future.value();

  /// A best-effort command: a refusal is logged and swallowed.
  Future<void> _quiet(String Function() build, int gen) async {
    await _loadSettled();
    final reply = await _retrying(build, gen);
    if (_refused(reply)) AppLogger.warning('Cast transport: command refused');
  }

  /// Completes on the next [CastRejoined] (true), a terminal event, dispose
  /// or the rejoin budget (false).
  Future<bool> _rejoined() {
    if (_silent || _disposed) return Future.value(false);
    final waiter = Completer<bool>();
    _rejoinWaiters.add(waiter);
    final timer = Timer(_rejoinWait, () => _settle(waiter, false));
    return waiter.future.whenComplete(timer.cancel);
  }

  void _settle(Completer<bool> waiter, bool rejoined) {
    _rejoinWaiters.remove(waiter);
    if (!waiter.isCompleted) waiter.complete(rejoined);
  }

  void _releaseWaiters({required bool rejoined}) {
    for (final w in _rejoinWaiters.toList()) {
      _settle(w, rejoined);
    }
  }

  // ---- the feed: statuses, errors, replies --------------------------------

  void _onInbound(Map<String, dynamic> json) {
    if (_silent || _disposed) return;
    // The reply to our GET_STATUS reaches the reducer once, as a reply.
    final id = castInt(json['requestId']);
    if (id != null && _statusIds.contains(id)) return;
    if (json['type'] == 'MEDIA_STATUS') {
      for (final status in CastMediaChannel.parseMediaStatuses(json)) {
        _seenRate = status.playbackRate > 0 ? status.playbackRate : 1;
        _act(_reducer.onStatus(status), seen: status.mediaSessionId);
        _checkRate(status);
      }
    } else if (CastMediaChannel.parseError(json) case final error?) {
      _act(_reducer.onError(error));
    }
  }

  void _act(List<CastQueueOutput> outputs, {int? seen}) {
    if (_reducer.mediaSessionId case final id?) _media.mediaSessionId = id;
    for (final output in outputs) {
      switch (output) {
        case CastQueueEvent(:final event):
          _emit(event);
        case CastRequestItems(:final itemIds):
          unawaited(_items(itemIds, seen));
        case CastRequestStatus():
          unawaited(_status());
        case CastNextIgnored():
          _manualAdvance();
      }
    }
    if (_reducer.loadAcknowledged) _completeAck();
  }

  /// Media GET_STATUS, fed to [CastQueueReducer.onStatusReply]. An empty
  /// answer only on a timeout or a refusal; a lost link waits for the rejoin
  /// (which asks again). Returns the error, null when answered.
  Future<CastSessionError?> _status() async {
    final sent = _request(_media.buildGetStatus);
    if (sent == null) return null;
    if (sent.id case final id?) {
      _statusIds.add(id);
      if (_statusIds.length > _statusIdCap) _statusIds.remove(_statusIds.first);
    }
    try {
      final reply = await sent.reply;
      if (_silent || _disposed) return null;
      final statuses = CastMediaChannel.parseMediaStatuses(reply);
      _act(
        _reducer.onStatusReply(statuses),
        seen: statuses.isEmpty
            ? null
            : statuses.map((s) => s.mediaSessionId).reduce(max),
      );
      return null;
    } on CastRequestTimeout catch (e) {
      if (!_silent && !_disposed) _act(_reducer.onStatusReply(const []));
      return e;
    } on CastSessionError catch (e) {
      return e;
    }
  }

  Future<void> _items(List<int> itemIds, int? session) async {
    final sent = _request(
      () => _media.buildQueueGetItems(itemIds),
      session: session,
    );
    if (sent == null) return;
    try {
      final reply = await sent.reply;
      if (_silent || _disposed) return;
      _act(_reducer.onItems(CastMediaChannel.parseItems(reply) ?? const []));
    } on CastRequestTimeout {
      if (!_silent && !_disposed) _act(_reducer.onItems(const []));
    } on CastSessionError {
      // Lost: the rejoin's GET_STATUS re-asks. Closed: silent.
    }
  }

  // ---- session events -----------------------------------------------------

  void _onSession(CastSessionEvent event) {
    switch (event) {
      case CastTakenOver() || CastAppClosed():
        _emit(const RemoteExternalTakeover());
      case CastLost():
        _fail('link lost');
      case CastRejoined():
        if (_session.transportId != _transportId) {
          _fail('rejoined another transport');
          return;
        }
        _releaseWaiters(rejoined: true);
        // Pushes sent while the link was down are gone: send the title again.
        unawaited(_status().then((_) => _pushNowPlaying(force: true)));
      case CastVolumeChanged():
        break; // C6b listens to the session itself
    }
  }

  // ---- timers -------------------------------------------------------------

  void _syncPoll() {
    final on =
        !_silent &&
        !_disposed &&
        (_state == RemotePlayState.playing ||
            _state == RemotePlayState.transitioning);
    if (on) {
      _poll ??= Timer.periodic(_pollEvery, (_) => unawaited(_status()));
    } else {
      _poll?.cancel();
      _poll = null;
    }
  }

  /// Emits [RemoteFailed] and says why (no URL, no receiver text).
  void _fail(String why) {
    AppLogger.warning('Cast transport failed: $why');
    _emit(const RemoteFailed());
  }

  void _armAck(_Ack ack) {
    _ackTimer?.cancel();
    _ackTimer = Timer(_ackTimeout, () => unawaited(_ackTimedOut(ack)));
  }

  Future<void> _ackTimedOut(_Ack ack) async {
    final sends = ack.sends;
    bool stale() =>
        !identical(_ack, ack) || ack.sends != sends || _silent || _disposed;
    if (stale()) return;
    final first = await _status();
    if (first is CastConnectionLost && await _rejoined()) await _status();
    if (stale()) return;
    if (_reducer.loadAcknowledged) {
      _completeAck();
      return;
    }
    _fail(
      'no LOAD ack in ${_ackTimeout.inSeconds} s '
      '(sends ${ack.sends}, last state ${_state.name})',
    );
  }

  /// The load is acknowledged (or no longer wanted): the waiting load returns.
  void _completeAck() {
    final ack = _ack;
    if (ack == null || !ack.minted) return;
    _ack = null;
    _ackTimer?.cancel();
    _ackTimer = null;
    if (!ack.done.isCompleted) ack.done.complete();
    // A title that came in while the receiver still loaded was held back.
    _acked = true;
    _pushNowPlaying(force: true);
  }

  static String? _tagId(RemoteEntry? e) => switch (e?.source) {
    IndexedAudioSource(tag: MediaItem(:final id)) => id,
    _ => null,
  };

  /// A new current entry drops a held title that describes another station.
  /// (The dedupe needs no reset: its JSON carries the contentId, and the ack
  /// forces a push.)
  void _setCur(RemoteEntry e) {
    if (_nowPlaying?.id != _tagId(e)) _nowPlaying = null;
    _cur = e;
  }

  /// Sets what the Navis receiver shows for the live station (null clears).
  /// Sent only for a held live entry on a Navis receiver session, once its
  /// load is acknowledged, using the exact contentId that was loaded and only
  /// when [meta] is for that entry (`MediaItem.id`); identical repeats are
  /// dropped. Tracks and the Default Media Receiver never get one.
  void updateNowPlaying(CastNowPlaying? meta) {
    _nowPlaying = meta;
    _pushNowPlaying();
  }

  void _pushNowPlaying({bool force = false}) {
    final meta = _nowPlaying;
    final cur = _cur;
    if (meta == null ||
        cur == null ||
        !cur.media.live ||
        meta.id != _tagId(cur) ||
        !_acked ||
        _silent ||
        _disposed ||
        !_session.runsNavisReceiver) {
      return;
    }
    final json = CastMediaChannel.buildNowPlaying(
      contentId: cur.media.url.toString(),
      title: meta.title,
      artist: meta.artist,
      imageUrl: meta.art?.toString(),
    );
    if (!force && json == _lastPush) return;
    // A failed send (link lost) stays unsent: the rejoin sends it again.
    if (_session.sendOn(CastReceiverChannel.navisNamespace, json)) {
      _lastPush = json;
    }
  }

  void _cancelAck() {
    _release(_open);
    final ack = _ack;
    _ack = null;
    _ackTimer?.cancel();
    _ackTimer = null;
    if (ack != null && !ack.done.isCompleted) ack.done.complete();
  }

  void _failAck() {
    final ack = _ack;
    _ack = null;
    _ackTimer?.cancel();
    _ackTimer = null;
    if (ack != null && !ack.done.isCompleted) {
      ack.done.completeError(StateError('Cast load failed'));
    }
  }

  // ---- registration -------------------------------------------------------

  /// Null when disposed while registering (the registration is undone).
  Future<RemoteEntry?> _hold(RemoteEntry entry) async {
    final presented = await _present(entry);
    if (_disposed) {
      _unregister(presented.url);
      return null;
    }
    final held = RemoteEntry(
      token: entry.token,
      source: entry.source,
      media: (presented.served ?? entry.media).copyWith(url: presented.url),
    );
    _held.add(held);
    if (presented.art case final art?) _art[held] = art;
    if (presented.meta case final meta?) _meta[held] = meta;
    return held;
  }

  void _drop(RemoteEntry h) {
    _held.remove(h);
    _art.remove(h);
    _meta.remove(h);
    _unregister(h.media.url);
  }

  /// Keeps the current, the next and [replacedNextCap] older entries served.
  void _prune() {
    final others = _held.where((h) => h != _cur && h != _nxt).toList();
    others.take(max(0, others.length - replacedNextCap)).forEach(_drop);
  }

  CastQueueEntry _queueEntry(RemoteEntry e) =>
      CastQueueEntry(token: e.token, contentId: e.media.url.toString());

  Map<String, dynamic> _mediaInfo(RemoteEntry e) {
    final source = e.source;
    final tag = source is IndexedAudioSource ? source.tag : null;
    final item = tag is MediaItem ? tag : null;
    final media = e.media;
    final meta = _meta[e];
    return CastMediaChannel.buildMediaInformation(
      contentId: media.url.toString(),
      contentType: castContentType(media.url, media.mime),
      title: item?.title,
      artist: item?.artist,
      albumName: item?.album,
      albumArtist: meta?.albumArtist,
      trackNumber: meta?.track,
      discNumber: meta?.disc,
      releaseDate: meta?.year?.toString(),
      imageUrl: _art[e]?.toString(),
      duration: media.live || media.duration == null
          ? null
          : media.duration!.inMilliseconds / 1000,
      streamType: media.live ? 'LIVE' : 'BUFFERED',
    );
  }

  Map<String, dynamic> _queueItem(
    RemoteEntry e, {
    required bool autoplay,
    double? startTime,
  }) => CastMediaChannel.buildQueueItem(
    media: _mediaInfo(e),
    autoplay: autoplay,
    startTime: startTime,
    customData: {'navis': e.token, 's': nonce},
    preloadTime: defaultCrossfadeLead.inSeconds.toDouble(),
  );

  // ---- RemoteTransport ----------------------------------------------------

  @override
  Future<void> load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) {
    final gen = ++_gen;
    _cancelAck(); // an older load still waiting returns
    _dropGap();
    return _serial(() => _load(gen, current, next, position, play));
  }

  Future<void> _load(
    int gen,
    RemoteEntry current,
    RemoteEntry? next,
    Duration position,
    bool play,
  ) async {
    if (gen != _gen) return;
    final RemoteEntry? cur;
    final RemoteEntry? nxt;
    try {
      cur = await _hold(current);
      nxt = next == null || cur == null ? null : await _hold(next);
    } on Object catch (e) {
      // The presenter refused the source.
      _fail('presenter refused source (${e.runtimeType})');
      rethrow;
    }
    if (cur == null || (next != null && nxt == null) || gen != _gen) return;
    _setCur(cur);
    _nxt = nxt;
    _acked = false;
    _prune();
    // A live relay never ends on its own: a replaced one is cut now.
    _held
        .where((h) => h.media.live && h != cur && h != nxt)
        .toList()
        .forEach(_drop);
    loads++;
    _wantPlay = play;
    _livePaused = false;
    _state = play ? RemotePlayState.transitioning : RemotePlayState.paused;
    _syncPoll();
    if (!_started) {
      // The old media's ids become stale (C4a contract).
      _started = true;
      await _status();
      if (gen != _gen) return;
    }
    await _sendLoad(
      gen,
      cur,
      nxt,
      cur.media.ranged ? position : Duration.zero,
      play,
    );
  }

  /// QUEUE_LOAD `[cur, next]` (per-track `LOAD` of [cur] in fallback mode),
  /// then waits for the load to be acknowledged.
  Future<void> _sendLoad(
    int gen,
    RemoteEntry cur,
    RemoteEntry? nxt,
    Duration start,
    bool play,
  ) async {
    final ack = _ack = _open = _Ack();
    final sentAt = Stopwatch()..start();
    final seconds = start > Duration.zero && !cur.media.live
        ? start.inMilliseconds / 1000
        : null;
    void minted(int id) {
      // Every send is its own load: its LOAD_FAILED must carry this id.
      ack.minted = true;
      ack.sends++;
      _media.mediaSessionId = null; // the old media's id is stale
      _reducer.loaded(
        _queueEntry(cur),
        nxt == null ? null : _queueEntry(nxt),
        requestId: id,
      );
      _armAck(ack);
    }

    String single() => _media.buildLoad(
      media: _mediaInfo(cur),
      autoplay: play,
      startPosition: seconds,
      customData: {'navis': cur.token, 's': nonce},
    );
    String queue() => _media.buildQueueLoad(
      items: [
        _queueItem(cur, autoplay: play, startTime: seconds),
        if (nxt != null) _queueItem(nxt, autoplay: true),
      ],
      currentTime: seconds,
    );

    // A load the receiver acknowledged is never re-sent after a link drop;
    // its reply is gone, so the gate then waits for a status (see below).
    var lostAfterAck = false;
    bool acked() => lostAfterAck = ack.done.isCompleted;

    // True when the receiver refused the load for good.
    Future<bool> wire() async {
      Map<String, dynamic>? reply;
      if (_perTrack) {
        reply = await _retrying(single, gen, onSent: minted, settled: acked);
      } else {
        reply = await _retrying(queue, gen, onSent: minted, settled: acked);
        if (_refused(reply)) {
          // Refused twice (a GET_STATUS between): no queue support.
          _noQueue();
          queueFallback = true;
          _persistUnsupported();
          reply = await _send(single, gen, onSent: minted, settled: acked);
        }
      }
      if (!_refused(reply) || gen != _gen) return false;
      _fail('LOAD refused twice');
      return true;
    }

    // The first BUFFERING acknowledges the load, usually before the reply.
    // After a rejoin a receiver may never report PLAYING/PAUSED: the gate
    // then opens after one more reply timeout, so no command waits forever.
    final sent = wire().whenComplete(() {
      if (!lostAfterAck) return _release(ack);
      Timer(CastReceiverSession.requestTimeout, () => _release(ack));
    })..ignore();
    await Future.any<void>([ack.done.future, sent]);
    if (ack.done.isCompleted && sentAt.elapsed > const Duration(seconds: 3)) {
      AppLogger.warning(
        'Cast LOAD acknowledged after ${sentAt.elapsedMilliseconds} ms',
      );
    }
    if (ack.done.isCompleted) {
      await ack.done.future; // rethrows a failure
      return;
    }
    if (await sent) throw StateError('Cast load refused');
    if (ack.minted) await ack.done.future;
  }

  void _persistUnsupported() {
    if (_persisted) return;
    _persisted = true;
    final store = persistSupportsSetNext;
    if (store == null) return;
    unawaited(
      Future.sync(() => store(supported: false))
          .catchError((Object e) => AppLogger.warning('Cast SetNext flag: $e')),
    );
  }

  /// The receiver ended the track without playing the queued next: tell the
  /// player first, then load it in the background (a failure is
  /// [RemoteFailed]).
  void _manualAdvance() {
    final next = _nxt;
    if (next == null) return;
    if (next.media.headTrim != null) onBakedManualAdvance?.call();
    final gen = ++_gen;
    _cancelAck();
    _wantPlay = true;
    _livePaused = false;
    loads++;
    _emit(RemoteAdvanced(next.token));
    _dropGap(); // a manual load is a miss already: no gap for the next landing
    _state = RemotePlayState.transitioning;
    _syncPoll();
    _bg(() async {
      if (gen != _gen) return;
      await _sendLoad(gen, next, null, Duration.zero, true);
    });
  }

  @override
  Future<void> setNext(RemoteEntry? next) {
    final gen = _gen;
    return _serial(() => _setNext(next, gen));
  }

  Future<void> _setNext(RemoteEntry? next, int gen) async {
    // After a refusal the receiver holds no session to insert into: two
    // INVALID_REQUESTs would switch its queue off.
    bool stale() => gen != _gen || gen == _refusedGen;
    if (stale()) return;
    if (next == null && _nxt == null) return;
    final held = next == null ? null : await _hold(next);
    if (_disposed || stale() || (next != null && held == null)) return;
    await _loadSettled(); // the reply's items name the old next's itemId
    if (_disposed || stale()) return;
    final old = _nxt; // after the await: a flip during it cleared it
    // The old next's itemId (null when the QUEUE_LOAD or INSERT reply was
    // lost). Then the INSERT appends and the reply's surplus removal takes the
    // old next off; with no reply at all it may still be played, which the
    // reducer counts as a replaced-next flip.
    final oldId = old == null ? null : _reducer.itemIdOf(old.token);
    _nxt = held;
    _prune();
    if (held == null) {
      _reducer.nextRemoved();
    } else {
      _reducer.nextInserted(_queueEntry(held));
    }
    if (_perTrack) return; // intents only, no wire
    if (held != null) {
      final reply = await _retrying(
        () => _media.buildQueueInsert(
          items: [_queueItem(held, autoplay: true)],
          insertBefore: oldId,
        ),
        gen,
      );
      if (_refused(reply)) {
        _noQueue();
        // The old next would still flip on the receiver: take it off once.
        // ponytail: a receiver that also refuses REMOVE keeps playing it (the
        // reducer still counts that flip); known limit, no further attempt.
        // Never the playing item: a flip during the refusals made it current.
        if (old != null && oldId != null && old.token != _cur?.token) {
          final removed = await _retrying(
            () => _media.buildQueueRemove([oldId]),
            gen,
          );
          if (removed != null && !_refused(removed)) {
            _reducer.replacedGone(old.token);
          }
        }
        return;
      }
      // The reply names the new next's itemId: a lock after this one may
      // replace it again (nextConfirmed).
      _reducer.learnItems(_newest(reply ?? const {})?.items);
      // No reply: no REMOVE (nothing names the surplus). A reply that lists
      // the queue also covers an old next of unknown itemId: the surplus
      // removal keeps only the playing item and the new next.
      if (reply == null) return;
      await _removeSurplus(reply, held, gen);
    } else if (oldId != null) {
      final reply = await _retrying(
        () => _media.buildQueueRemove([oldId]),
        gen,
      );
      if (_refused(reply)) _noQueue();
    }
  }

  /// The newest status of a MEDIA_STATUS reply, or null.
  MediaStatusInfo? _newest(Map<String, dynamic> reply) {
    final statuses = CastMediaChannel.parseMediaStatuses(reply);
    return statuses.isEmpty
        ? null
        : statuses.reduce(
            (a, b) => b.mediaSessionId > a.mediaSessionId ? b : a,
          );
  }

  /// The newest copy of [entry] in [items] (ours by `customData`, else by its
  /// contentId).
  CastQueueItemInfo? _copyOf(List<CastQueueItemInfo> items, RemoteEntry entry) {
    final url = entry.media.url.toString();
    return items.where((i) {
      final data = i.customData;
      return data != null && data['s'] != null
          ? data['s'] == nonce && data['navis'] == entry.token
          : i.contentId == url;
    }).lastOrNull;
  }

  /// From the INSERT reply: REMOVE every item except the current one (removing
  /// the playing item skips it) and the new next, so the queue converges to 2.
  Future<void> _removeSurplus(
    Map<String, dynamic> reply,
    RemoteEntry inserted,
    int gen,
  ) async {
    final status = _newest(reply);
    final items = status?.items;
    final current = status?.currentItemId;
    final mine = items == null ? null : _copyOf(items, inserted);
    if (items == null || current == null || mine == null) return;
    final surplus = [
      for (final i in items)
        if (i.itemId != current && i.itemId != mine.itemId) i.itemId,
    ];
    if (surplus.isEmpty) return;
    final removed = await _retrying(
      () => _media.buildQueueRemove(surplus),
      gen,
    );
    if (_refused(removed)) _noQueue();
  }

  @override
  Future<void> play() {
    final gen = _gen;
    return _serial(() async {
      if (gen != _gen) return;
      _wantPlay = true;
      final cur = _cur;
      if (cur != null && cur.media.live && _livePaused) {
        // A stopped live stream is reloaded at the live edge.
        _livePaused = false;
        loads++;
        _state = RemotePlayState.transitioning;
        _syncPoll();
        await _sendLoad(gen, cur, null, Duration.zero, true);
        return;
      }
      await _quiet(_media.buildPlay, gen);
    });
  }

  @override
  Future<void> pause() {
    final gen = _gen;
    return _serial(() async {
      if (gen != _gen) return;
      _wantPlay = false;
      final cur = _cur;
      if (cur != null && cur.media.live) {
        _livePaused = true;
        _reducer.stopSent();
        _emit(const RemoteStateChanged(RemotePlayState.paused));
        await _quiet(_media.buildStop, gen);
        return;
      }
      await _quiet(_media.buildPause, gen);
    });
  }

  @override
  Future<void> seek(Duration position) {
    final gen = _gen;
    return _serial(() async {
      final cur = _cur;
      if (gen != _gen || cur == null || !cur.media.ranged || cur.media.live) {
        return;
      }
      _dropGap();
      await _quiet(
        () => _media.buildSeek(
          position.inMilliseconds / 1000,
          resumeState: _wantPlay ? 'PLAYBACK_START' : 'PLAYBACK_PAUSE',
        ),
        gen,
      );
    });
  }

  @override
  Future<void> stop() {
    final gen = ++_gen; // supersedes any load still running
    _cancelAck();
    final ours = _reducer.stillOurs;
    _reducer.stopped();
    _state = RemotePlayState.stopped;
    _syncPoll();
    return _serial(() async {
      // After a takeover the session belongs to someone else: no STOP.
      if (!ours || _silent || _media.mediaSessionId == null) return;
      await _quiet(_media.buildStop, gen);
    });
  }

  @override
  Future<void> setSpeed(double speed) {
    _wantRate = RemoteRateControl.clamp(speed);
    _rateFixes = 0;
    return _queueRate();
  }

  Future<void> _queueRate() {
    final gen = _gen;
    _ratesQueued++;
    return _serial(() => _sendRate(gen)).whenComplete(() => _ratesQueued--);
  }

  /// Best-effort, behind the load gate. A refusal means this receiver plays
  /// at 1x: reported once, never shown to the user.
  Future<void> _sendRate(int gen) async {
    await _loadSettled();
    if (_rateOff || gen != _gen || _media.mediaSessionId == null) return;
    final rate = _wantRate;
    final reply = await _retrying(() => _media.buildSetPlaybackRate(rate), gen);
    if (_refused(reply)) _rateUnsupported();
  }

  void _rateUnsupported() {
    if (_rateOff) return;
    _rateOff = true;
    _emit(const RemoteRateChanged(1));
  }

  /// A status that lacks the PLAYBACK_RATE command, or reports another rate
  /// than wanted (a load or advance reset it), is acted on.
  void _checkRate(MediaStatusInfo status) {
    // A stale or foreign session's status says nothing about our rate.
    if (_rateOff || status.mediaSessionId != _reducer.mediaSessionId) return;
    if (!status.canSetRate) return _rateUnsupported();
    if (_wantRate == 1 && status.playbackRate == 1) return;
    if (status.playbackRate == _wantRate) {
      _rateFixes = 0;
    } else if (_open == null && _ratesQueued == 0 && _rateFixes < _rateFixCap) {
      _rateFixes++;
      unawaited(_queueRate().catchError((Object _) {}));
    }
  }

  @override
  Future<void> resume() async {
    if (_cur == null) return;
    final first = await _status();
    if (first is CastConnectionLost && await _rejoined()) {
      await _status();
    }
  }

  @override
  // Receiver namespace, independent of the media lane: never waits behind a
  // media command deferred by the load gate.
  // Throws when the receiver refused it or did not answer.
  Future<void> setVolume(double volume) async {
    if (!_disposed && !await _session.setVolume(level: volume)) {
      throw const CastRequestFailed('SET_VOLUME');
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _gen++;
    _cancelAck();
    _poll?.cancel();
    _poll = null;
    _releaseWaiters(rejoined: false);
    _held.toList().forEach(_drop);
    await Future.wait([
      _inbound.cancel(),
      _sessionSub.cancel(),
      _events.close(),
    ]);
  }
}
