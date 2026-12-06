import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:navis/src/api/http_client_factory.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart'
    show CastGenaNotification;
import 'package:navis/src/features/casting/data/upnp/last_change.dart';

enum GenaEventKind {
  /// The next contiguous delta ([GenaEvent.change] is set).
  change,

  /// Poll now: a snapshot (SEQ 0), a gap, a wrap, a stale or duplicate SEQ,
  /// a missing SEQ or an unparseable `LastChange`. [GenaEvent.change] is the
  /// parsed event when there is one worth applying.
  resync,

  /// Subscribing failed (the first SUBSCRIBE once, or a renewal and the fresh
  /// SUBSCRIBE after it); nothing more will arrive.
  gaveUp,
}

class GenaEvent {
  const new(this.kind, [this.change]);

  final GenaEventKind kind;
  final AvTransportChange? change;
}

/// One AVTransport GENA subscription. `SUBSCRIBE`s the renderer's event URL
/// with a callback registered on the cast media session, renews at half the
/// granted timeout, and turns the session's raw `NOTIFY`s into [GenaEvent]s:
/// only the current SID is accepted, SEQ is tracked per SID, and any doubt
/// becomes a [GenaEventKind.resync]. Polling stays the source of truth.
class GenaSubscriber {
  new({
    required this.eventUrl,
    required this.callbackUrl,
    required this.notifications,
    this.timeout = const Duration(seconds: 3),
    @visibleForTesting this.timer = Timer.new,
  });

  /// The renderer's AVTransport event URL (`RendererClient.eventSubUrl`).
  final Uri eventUrl;

  /// The session's `registerGena().url`.
  final Uri callbackUrl;

  /// The session's `registerGena().events`.
  final Stream<CastGenaNotification> notifications;

  /// Cap on each request; UNSUBSCRIBE gets at most one second of it.
  final Duration timeout;
  final Timer Function(Duration, void Function()) timer;

  final _client = createNavisHttpClient();
  final _events = StreamController<GenaEvent>();
  StreamSubscription<CastGenaNotification>? _notes;
  final _buffer = <CastGenaNotification>[];
  String? _sid;
  int? _last;
  var _pending = false;
  var _granted = const Duration(seconds: 1800);
  var _stopped = false;
  Future<void>? _stopping;
  var _gaveUp = false;
  Timer? _renewTimer;
  Timer? _bufferTimer;
  Future<void> _busy = Future.value();

  Stream<GenaEvent> get events => _events.stream;

  /// NOTIFYs received (diagnostics), dropped ones included.
  int notifies = 0;

  /// Clone diagnostics only: ignores NOTIFYs, to prove polling still advances.
  bool dropNotifies = false;

  /// Subscribes; completes when the first answer (or the failure) is in.
  Future<void> start() {
    // A revoked callback ends the stream: stop renewing.
    _notes = notifications.listen(_onNotify, onDone: () => unawaited(stop()));
    return _busy = _fresh();
  }

  /// Renews now: the app may have been suspended past a renewal. A refused
  /// renewal (412) subscribes afresh, a moved SID triggers a resync event.
  Future<void> renewNow() {
    if (_stopped || _gaveUp || _sid == null) return Future.value();
    _renewTimer?.cancel();
    return _busy = _busy.then((_) => _renew());
  }

  /// Unsubscribes (best effort, one second) and releases everything. Every
  /// call returns the same future, so a second one waits for the UNSUBSCRIBE.
  Future<void> stop() => _stopping ??= _stop();

  Future<void> _stop() async {
    _stopped = true;
    _renewTimer?.cancel();
    _bufferTimer?.cancel();
    _bufferTimer = null;
    await _notes?.cancel();
    await _busy;
    final sid = _sid;
    _sid = null;
    if (sid != null) {
      await _send('UNSUBSCRIBE', {'sid': sid}, _min(timeout, _second));
    }
    _client.close(force: true);
    unawaited(_events.close());
  }

  Future<void> _fresh() async {
    _sid = null;
    _last = null;
    _pending = true;
    _renewTimer?.cancel();
    final reply = await _send('SUBSCRIBE', {
      'callback': '<$callbackUrl>',
      'nt': 'upnp:event',
      'timeout': 'Second-1800',
    }, timeout);
    _pending = false;
    final sid = reply?.sid;
    if (reply == null || reply.status != 200 || sid == null || sid.isEmpty) {
      _buffer.clear();
      _bufferTimer?.cancel();
      _bufferTimer = null;
      if (!_stopped) _giveUp();
      return;
    }
    _sid = sid;
    _granted = reply.granted ?? _granted;
    _scheduleRenew();
    final held = _buffer.toList();
    _buffer.clear();
    _bufferTimer?.cancel();
    _bufferTimer = null;
    held.forEach(_onNotify);
  }

  void _scheduleRenew() {
    if (_stopped) return;
    _renewTimer = timer(_granted ~/ 2, () => _busy = _renew());
  }

  Future<void> _renew() async {
    final sid = _sid;
    if (_stopped || _gaveUp || sid == null) return;
    final reply = await _send('SUBSCRIBE', {
      'sid': sid,
      'timeout': 'Second-1800',
    }, timeout);
    if (_stopped) return;
    if (reply?.status == 200) {
      _granted = reply!.granted ?? _granted;
      final named = reply.sid;
      if (named != null && named.isNotEmpty && named != sid) {
        // The renderer moved us to another SID: follow it, and poll, since
        // events may have gone to the old one.
        _sid = named;
        _last = null;
        _events.add(const GenaEvent(GenaEventKind.resync));
      }
      return _scheduleRenew();
    }
    // 412 (the renderer forgot us), another status or no answer: one fresh
    // SUBSCRIBE, then give up.
    await _fresh();
  }

  void _giveUp() {
    _gaveUp = true;
    _renewTimer?.cancel();
    _events.add(const GenaEvent(GenaEventKind.gaveUp));
  }

  void _onNotify(CastGenaNotification n) {
    if (_stopped || _gaveUp) return;
    notifies++;
    if (dropNotifies) return;
    if (_sid != null && n.sid == _sid) return _deliver(n);
    // Unknown SID: the NOTIFY may beat the SUBSCRIBE response; hold it
    // briefly (an old or foreign SID is dropped when the response names
    // another one, and at once when nothing is pending).
    if (!_pending) return;
    // ponytail: 32 held at most, 2 s.
    if (_buffer.length < 32) _buffer.add(n);
    _bufferTimer ??= timer(const Duration(seconds: 2), () {
      _buffer.clear();
      _bufferTimer = null;
    });
  }

  void _deliver(CastGenaNotification n) {
    final last = _last;
    final seq = n.seq;
    AvTransportChange? change;
    try {
      change = parseAvTransportNotify(n.body);
    } on LastChangeFormatException {
      // Fall through as a resync with nothing to apply.
    }
    // Stale and duplicate SEQs must not move the cursor back.
    final ahead = seq == 0 || last == null || seq > last;
    if (seq >= 0 && (ahead || (last == _seqMax && seq == 1))) _last = seq;
    if (change != null && seq > 0 && seq == (last ?? -2) + 1) {
      _events.add(GenaEvent(GenaEventKind.change, change));
      return;
    }
    // Snapshot, first event of a SID that is not SEQ 0, gap or wrap: the
    // parsed delta is still worth applying. Stale, duplicate, wrapped and
    // missing SEQ carry nothing.
    _events.add(
      GenaEvent(GenaEventKind.resync, seq >= 0 && ahead ? change : null),
    );
  }

  Future<({int status, String? sid, Duration? granted})?> _send(
    String method,
    Map<String, String> headers,
    Duration cap,
  ) async {
    HttpClientRequest? request;
    try {
      return await (() async {
        request = await _client.openUrl(method, eventUrl);
        headers.forEach(request!.headers.set);
        request!.contentLength = 0;
        final response = await request!.close();
        await response.drain<void>();
        final seconds = RegExp(
          r'Second-(\d+)',
          caseSensitive: false,
        ).firstMatch(response.headers.value('timeout') ?? '')?[1];
        final n = int.tryParse(seconds ?? '');
        return (
          status: response.statusCode,
          sid: response.headers.value('sid'),
          granted: n == null || n < 1 ? null : Duration(seconds: n),
        );
      })().timeout(cap);
    } on Object {
      request?.abort();
      return null;
    }
  }
}

const _second = Duration(seconds: 1);

/// The largest UPnP event key; the next one is 1.
const _seqMax = 4294967295;

Duration _min(Duration a, Duration b) => a < b ? a : b;
