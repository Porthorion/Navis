import 'dart:async';
import 'dart:convert';

import 'package:navis/src/features/casting/data/googlecast/cast_media_channel.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_message.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_receiver_channel.dart';
import 'package:navis/src/features/casting/data/googlecast/castv2_channel.dart';

/// Why a [CastReceiverSession] call failed.
sealed class CastSessionError implements Exception {
  const new();
}

/// The receiver did not report the launched app (ready) within the launch
/// timeout. [listedSessionId] is set when the app was listed but never got
/// ready (a custom receiver without its namespace); null when it never showed.
class CastLaunchTimeout extends CastSessionError {
  const new({this.listedSessionId});
  final String? listedSessionId;
}

/// LAUNCH_ERROR, or a launch reply without the app.
class CastLaunchFailed extends CastSessionError {
  const new([this.reason]);
  final String? reason;
}

/// A request got no reply in time.
class CastRequestTimeout extends CastSessionError {
  const new();
}

/// The reply was not what the request asked for (e.g. no `status`).
class CastRequestFailed extends CastSessionError {
  const new([this.type]);
  final String? type;
}

/// The socket went away (or is being re-dialled) while the call was pending.
class CastConnectionLost extends CastSessionError {
  const new();
}

/// The session ended (disposed, app closed or taken over) under the call.
class CastSessionClosed extends CastSessionError {
  const new();
}

/// What a joined session reports on [CastReceiverSession.events].
sealed class CastSessionEvent {
  const new();
}

/// Our app is gone and nothing replaced it (closed by someone else or idle).
class CastAppClosed extends CastSessionEvent {
  const new();
}

/// Another app runs where ours was.
class CastTakenOver extends CastSessionEvent {
  const new();
}

/// The receiver volume changed (`controlType` `fixed` is carried through).
class CastVolumeChanged extends CastSessionEvent {
  const new(this.volume);
  final CastVolume volume;
}

/// The reconnect budget is spent; the session is over.
class CastLost extends CastSessionEvent {
  const new();
}

/// The link dropped and our app was found again, silently.
class CastRejoined extends CastSessionEvent {
  const new();
}

enum _Fate { ours, closed, taken }

class _Stale implements Exception {
  const new();
}

/// One connection to one Cast receiver and its app session: connect, launch or
/// join a receiver app (the Default Media Receiver, or a custom one named by
/// [appId]), heartbeat, silent reconnect. Media
/// semantics live above ([sendMedia] / [mediaInbound]).
///
/// Time comes from [Timer] only, so `fakeAsync` drives it.
///
/// Known limits, by design: a failed [open] sends no CLOSE (the receiver reaps
/// the virtual connection with the socket), and an app that starts after the
/// launch timeout is left running (the next session finds and joins or
/// replaces it).
class CastReceiverSession {
  /// [dial] opens a connection (prod: `CastV2Channel.connect`); a reconnect
  /// calls it again. [rememberedSessionId] is joined instead of launching when
  /// the receiver still runs it. [appId] is the app to launch; with a
  /// [requiredNamespace] the app only counts as launched once it lists it (a
  /// custom receiver is not ready before its page registered the namespace).
  new({
    required this.dial,
    this.rememberedSessionId,
    this.appId = CastReceiverChannel.defaultMediaReceiverAppId,
    this.requiredNamespace,
  });

  static const heartbeatInterval = Duration(seconds: 5);
  static const silenceLimit = Duration(seconds: 15);
  static const launchTimeout = Duration(seconds: 10);
  static const requestTimeout = Duration(seconds: 5);
  static const reconnectBudget = Duration(seconds: 10);
  static const reconnectBackoff = [
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
  ];

  static const _sender = 'sender-0';
  static const _receiver = 'receiver-0';

  final Future<CastChannel> Function() dial;
  final String? rememberedSessionId;
  final String appId;
  final String? requiredNamespace;

  final _ids = CastRequestIds();
  late final _builders = CastReceiverChannel(ids: _ids);
  final _events = StreamController<CastSessionEvent>.broadcast();
  final _media = StreamController<Map<String, dynamic>>.broadcast();
  final _pending = <int, (Completer<Map<String, dynamic>>, Timer)>{};

  CastChannel? _channel;
  StreamSubscription<CastMessage>? _sub;
  Timer? _heartbeat;
  Timer? _silence;
  Future<void>? _reconnecting;
  Completer<void>? _expiry;
  Completer<CastApp>? _launched;
  // The session id of our app while it is listed but not ready (see _launch).
  String? _listedSessionId;
  // Bumped whenever a link is dropped: a late dial/handshake of an older
  // attempt sees the mismatch and discards itself.
  int _gen = 0;
  bool _opened = false;
  bool _joined = false;
  bool _ended = false;
  bool _disposed = false;

  String? _sessionId;
  String? _transportId;
  CastVolume? _volume;

  /// The receiver's id of our app session (null before [open] succeeds).
  String? get sessionId => _sessionId;

  /// Destination of media commands.
  String? get transportId => _transportId;

  /// The latest volume seen (null until the receiver reported one).
  CastVolume? get volume => _volume;

  /// Shared with the media builders so request ids never collide.
  CastRequestIds get ids => _ids;

  Stream<CastSessionEvent> get events => _events.stream;

  /// JSON of every media-namespace message from our transport.
  Stream<Map<String, dynamic>> get mediaInbound => _media.stream;

  /// Dials, joins or launches the app and connects to its transport. On any
  /// failure the session is disposed and the error rethrown.
  Future<void> open() async {
    try {
      final gen = _gen;
      final channel = await dial();
      if (_disposed || gen != _gen) {
        unawaited(channel.close());
        throw const CastSessionClosed();
      }
      _connect(channel);
      final info = _statusOf(await _request(_builders.buildGetStatus));
      _setVolume(info.volume);
      final remembered = rememberedSessionId;
      var app = remembered == null
          ? null
          : info.applications
                .where((a) => a.sessionId == remembered && _isReady(a))
                .firstOrNull;
      if (app == null) {
        try {
          app = await _launch();
        } on CastLaunchTimeout catch (e) {
          // Our app runs but never got ready: end it before the caller
          // launches another app over it.
          if (e.listedSessionId case final id?) await _stopListed(id);
          rethrow;
        }
      }
      _adopt(app);
      _opened = true;
    } on Object {
      await dispose();
      rethrow;
    }
  }

  bool _isReady(CastApp a) =>
      a.appId == appId &&
      (requiredNamespace == null || a.namespaces.contains(requiredNamespace));

  /// Best-effort STOP of [sessionId] (no answer is fine).
  Future<void> _stopListed(String sessionId) async {
    try {
      await _request(() => _builders.buildStop(sessionId));
    } on CastSessionError {
      // The receiver moves on anyway when the next app launches.
    }
  }

  /// LAUNCH, then waits (reply or broadcast) for a status listing the app
  /// (ready, see [_isReady]) until [launchTimeout]; LAUNCH_ERROR fails at once.
  Future<CastApp> _launch() {
    final found = _launched = Completer<CastApp>();
    _listedSessionId = null;
    CastLaunchTimeout timeout() =>
        CastLaunchTimeout(listedSessionId: _listedSessionId);
    final timer = Timer(launchTimeout, () {
      if (!found.isCompleted) found.completeError(timeout());
    });
    unawaited(
      _request(() => _builders.buildLaunch(appId), timeout: launchTimeout).then(
        (reply) {
          if (CastMediaChannel.parseError(reply) case final error?) {
            if (!found.isCompleted) {
              found.completeError(CastLaunchFailed(error.reason ?? error.type));
            }
          }
        },
        onError: (Object e) {
          if (!found.isCompleted) {
            found.completeError(e is CastRequestTimeout ? timeout() : e);
          }
        },
      ),
    );
    return found.future.whenComplete(() {
      timer.cancel();
      _launched = null;
    });
  }

  void _adopt(CastApp app) {
    _sessionId = app.sessionId;
    _transportId = app.transportId;
    // A dead link must not count as joined: the caller retries or fails.
    if (!_send(
      CastReceiverChannel.buildConnect(),
      CastReceiverChannel.connectionNamespace,
      app.transportId,
    )) {
      throw const CastConnectionLost();
    }
    _joined = true;
  }

  /// Sends [json] on [namespace] to our transport. False when there is no
  /// transport or the socket is dead (a reconnect has then started).
  bool sendOn(String namespace, String json) {
    final transport = _transportId;
    if (!_joined || transport == null) return false;
    return _send(json, namespace, transport);
  }

  bool sendMedia(String json) => sendOn(CastMediaChannel.mediaNamespace, json);

  /// Whether this session runs the Navis receiver (the Default Media Receiver
  /// takes no custom messages).
  bool get runsNavisReceiver =>
      requiredNamespace == CastReceiverChannel.navisNamespace;

  /// Sets the receiver volume ([level] is clamped to 0-1) and/or mute. False
  /// when the receiver refused it (INVALID_REQUEST) or never answered.
  Future<bool> setVolume({double? level, bool? muted}) async {
    try {
      final reply = await _request(
        () => _builders.buildSetVolume(level: level, muted: muted),
      );
      return reply['type'] != 'INVALID_REQUEST';
    } on CastRequestTimeout {
      return false;
    }
  }

  /// Request/reply on [namespace] (media commands for C4b): [payload] gets a
  /// fresh `requestId` and goes to [destination], by default our app's
  /// transport (receiver-0 for the receiver namespace). The reply is matched by
  /// id; no reply within [timeout] is a [CastRequestTimeout]; a lost link
  /// (reconnect included) fails with [CastConnectionLost].
  Future<Map<String, dynamic>> request(
    String namespace,
    Map<String, Object?> payload, {
    String? destination,
    Duration timeout = requestTimeout,
  }) {
    if (_ended || _disposed) return Future.error(const CastSessionClosed());
    final toReceiver = namespace == CastReceiverChannel.receiverNamespace;
    final to = destination ?? (toReceiver ? _receiver : _transportId);
    if (to == null || (!toReceiver && !_joined)) {
      return Future.error(const CastConnectionLost());
    }
    final id = _ids.next();
    return _requestRaw(
      id,
      jsonEncode({...payload, 'requestId': id}),
      namespace,
      to,
      timeout,
    );
  }

  /// Stops the receiver app, only when the running app is ours: after a
  /// takeover (or a failed status check) nothing is sent. During a reconnect it
  /// waits for the outcome first. True only when STOP was sent. Best effort.
  Future<bool> stopApp() async {
    final id = _sessionId;
    if (id == null || _ended || _disposed) return false;
    var sent = false;
    try {
      await _reconnecting;
      if (!_joined || _ended || _disposed) return false;
      // A reply showing another app ends the session (and fails this very
      // request), so no STOP follows then.
      final info = _statusOf(await _request(_builders.buildGetStatus));
      if (_classify(info).$1 != _Fate.ours) return false;
      _end(); // the status our own STOP triggers is not an event
      sent = true;
      await _request(() => _builders.buildStop(id));
    } on CastConnectionLost {
      return false;
    } on CastSessionError {
      // No answer: the receiver moved on (STOP may still have been sent).
    }
    return sent;
  }

  /// Silently re-dials within [reconnectBudget]: TLS, CONNECT, heartbeat,
  /// GET_STATUS and our own session only. Never sends LAUNCH. Overlapping
  /// calls share one run.
  Future<void> reconnect() {
    if (_reconnecting case final running?) return running;
    late final Future<void> run;
    // ignore: join_return_with_assignment, `run` is read by its own callback.
    run = _reconnecting = _runReconnect().whenComplete(() {
      if (identical(_reconnecting, run)) _reconnecting = null;
    });
    return run;
  }

  Future<void> _runReconnect() async {
    if (_disposed || _ended || !_opened) return;
    _joined = false;
    final expired = _expiry = Completer<void>();
    final budget = Timer(reconnectBudget, () {
      if (!expired.isCompleted) expired.complete();
    });
    try {
      for (var i = 0; ; i++) {
        unawaited(_stopLink());
        await _pause(reconnectBackoff[i < 3 ? i : 2], expired);
        if (_disposed || expired.isCompleted) break;
        final gen = _gen;
        try {
          final fate = await Future.any<_Fate?>([
            _redial(gen),
            expired.future.then<_Fate?>((_) => null),
          ]);
          if (_disposed) return;
          if (fate == null) break;
          switch (fate) {
            case _Fate.ours:
              // Cleared before the event, so a loss right after it starts a
              // fresh reconnect instead of being swallowed by this one.
              _reconnecting = null;
              _joined = true;
              _emit(const CastRejoined());
            case _Fate.closed:
              _end(const CastAppClosed());
            case _Fate.taken:
              _end(const CastTakenOver());
          }
          return;
        } catch (e) {
          if (e is! Exception) {
            // A bug, not a dead link: end visibly instead of leaving a zombie.
            unawaited(_stopLink());
            _end(const CastLost());
            rethrow;
          }
          if (_disposed) return;
        }
      }
    } finally {
      budget.cancel();
      _expiry = null;
    }
    unawaited(_stopLink());
    _end(const CastLost());
  }

  Future<_Fate> _redial(int gen) async {
    final channel = await dial();
    if (gen != _gen) {
      unawaited(channel.close());
      throw const _Stale();
    }
    _connect(channel);
    final reply = await _request(_builders.buildGetStatus);
    if (gen != _gen) throw const _Stale();
    final info = _statusOf(reply);
    _setVolume(info.volume);
    final (fate, app) = _classify(info);
    if (app != null) _adopt(app);
    return fate;
  }

  (_Fate, CastApp?) _classify(ReceiverStatusInfo info) {
    final ours = info.applications
        .where((a) => a.sessionId == _sessionId)
        .firstOrNull;
    if (ours != null) return (_Fate.ours, ours);
    // The idle screen (Backdrop) is what a receiver shows when nothing runs.
    final other = info.applications.any((a) => !a.isIdleScreen);
    return (other ? _Fate.taken : _Fate.closed, null);
  }

  Future<void> _pause(Duration delay, Completer<void> until) {
    final done = Completer<void>();
    final timer = Timer(delay, done.complete);
    unawaited(
      until.future.then((_) {
        timer.cancel();
        if (!done.isCompleted) done.complete();
      }),
    );
    return done.future;
  }

  /// Installs [channel] as the link: listener, CONNECT, the first PING, the
  /// heartbeat and the silence watchdog.
  void _connect(CastChannel channel) {
    _channel = channel;
    _sub = channel.inbound.listen(
      (m) => _onMessage(channel, m),
      onError: (Object _) => _onLinkLost(channel),
      onDone: () => _onLinkLost(channel),
    );
    _send(
      CastReceiverChannel.buildConnect(),
      CastReceiverChannel.connectionNamespace,
      _receiver,
    );
    _ping();
    _heartbeat = Timer.periodic(heartbeatInterval, (_) => _ping());
    _armSilence();
  }

  void _ping() => _send(
    CastReceiverChannel.buildPing(),
    CastReceiverChannel.heartbeatNamespace,
    _receiver,
  );

  void _armSilence() {
    _silence?.cancel();
    final channel = _channel;
    if (_ended || _disposed || channel == null) return;
    _silence = Timer(silenceLimit, () => _onLinkLost(channel));
  }

  bool _send(String payload, String namespace, String destination) {
    final channel = _channel;
    if (channel == null) return false;
    final ok = channel.send(
      CastMessage.json(
        sourceId: _sender,
        destinationId: destination,
        namespace: namespace,
        payload: payload,
      ),
    );
    if (!ok) _onLinkLost(channel);
    return ok;
  }

  /// Socket error/done, a failed send or silence. After [open] it starts the
  /// shared reconnect; before it (or inside one) it fails what is pending.
  void _onLinkLost(CastChannel channel) {
    if (_disposed || _ended || channel != _channel) return;
    if (_reconnecting != null || !_opened) {
      _failPending(const CastConnectionLost());
    } else {
      unawaited(reconnect());
    }
  }

  void _onMessage(CastChannel from, CastMessage m) {
    if (from != _channel || _disposed) return;
    _armSilence(); // any frame is life
    final json = m.json;
    if (json == null) return;
    switch (m.namespace) {
      case CastReceiverChannel.heartbeatNamespace:
        if (json['type'] == 'PING') {
          _send(
            CastReceiverChannel.buildPong(),
            CastReceiverChannel.heartbeatNamespace,
            m.sourceId,
          );
        }
      case CastReceiverChannel.receiverNamespace:
        if (json['type'] == 'RECEIVER_STATUS') _onStatus(json);
      case CastMediaChannel.mediaNamespace when m.sourceId == _transportId:
        if (!_media.isClosed) _media.add(json);
    }
    final id = castInt(json['requestId']);
    if (id != null && id != 0) _complete(id)?.complete(json);
  }

  void _onStatus(Map<String, dynamic> json) {
    final info = CastReceiverChannel.parseReceiverStatus(json);
    if (info == null) return;
    if (_launched case final waiting? when !waiting.isCompleted) {
      final launched = info.app(appId);
      if (launched != null) {
        if (_isReady(launched)) {
          waiting.complete(launched);
        } else {
          _listedSessionId = launched.sessionId;
        }
      }
    }
    _setVolume(info.volume);
    if (!_joined || _ended) return;
    final (fate, app) = _classify(info);
    switch (fate) {
      case _Fate.ours:
        if (app!.transportId != _transportId) {
          _transportId = app.transportId;
          _send(
            CastReceiverChannel.buildConnect(),
            CastReceiverChannel.connectionNamespace,
            app.transportId,
          );
        }
      case _Fate.closed:
        _end(const CastAppClosed());
      case _Fate.taken:
        _end(const CastTakenOver());
    }
  }

  void _setVolume(CastVolume? next) {
    final previous = _volume;
    if (next == null) return;
    _volume = next;
    if (_opened &&
        !_ended &&
        (previous == null ||
            previous.level != next.level ||
            previous.muted != next.muted)) {
      _emit(CastVolumeChanged(next));
    }
  }

  ReceiverStatusInfo _statusOf(Map<String, dynamic> reply) =>
      CastReceiverChannel.parseReceiverStatus(reply) ??
      (throw CastRequestFailed(castString(reply['type'])));

  /// The session is over: stop the watchdogs and tell the owner once (no
  /// event for our own STOP).
  void _end([CastSessionEvent? event]) {
    if (_ended || _disposed) return;
    _ended = true;
    _joined = false;
    _heartbeat?.cancel();
    _silence?.cancel();
    _failPending(const CastSessionClosed());
    if (event != null) _emit(event);
  }

  void _emit(CastSessionEvent event) {
    if (!_disposed && !_events.isClosed) _events.add(event);
  }

  /// A request to the receiver namespace; [build] makes the payload and
  /// takes the next id from [_ids].
  Future<Map<String, dynamic>> _request(
    String Function() build, {
    Duration timeout = requestTimeout,
  }) {
    final payload = build();
    return _requestRaw(
      _ids.last,
      payload,
      CastReceiverChannel.receiverNamespace,
      _receiver,
      timeout,
    );
  }

  Future<Map<String, dynamic>> _requestRaw(
    int id,
    String payload,
    String namespace,
    String destination,
    Duration timeout,
  ) {
    if (_channel == null) return Future.error(const CastConnectionLost());
    final reply = Completer<Map<String, dynamic>>();
    _pending[id] = (
      reply,
      Timer(
        timeout,
        () => _complete(id)?.completeError(const CastRequestTimeout()),
      ),
    );
    final bool sent;
    try {
      sent = _send(payload, namespace, destination);
    } catch (e, stack) {
      // e.g. frameMessage's ArgumentError for a body over 64 KiB.
      _complete(id);
      return Future.error(e, stack);
    }
    if (!sent) _complete(id)?.completeError(const CastConnectionLost());
    return reply.future;
  }

  /// Removes request [id] (and its timer) from the pending map.
  Completer<Map<String, dynamic>>? _complete(int id) {
    final entry = _pending.remove(id);
    entry?.$2.cancel();
    return entry?.$1;
  }

  void _failPending(CastSessionError error) {
    for (final id in _pending.keys.toList()) {
      _complete(id)?.completeError(error);
    }
    // A LAUNCH whose reply came without the app waits outside the map.
    if (_launched case final waiting? when !waiting.isCompleted) {
      waiting.completeError(error);
    }
  }

  /// Drops the current link without any event: watchdogs, listener, pending
  /// requests (they fail), then the socket.
  Future<void> _stopLink() {
    _gen++;
    _heartbeat?.cancel();
    _silence?.cancel();
    unawaited(_sub?.cancel());
    _sub = null;
    final channel = _channel;
    _channel = null;
    _failPending(const CastConnectionLost());
    return channel?.close() ?? Future.value();
  }

  /// Ends everything: no event after this, no timer left, the socket closed
  /// once. Idempotent.
  Future<void> dispose() async {
    if (_disposed) return;
    if (_joined) {
      _send(
        CastReceiverChannel.buildClose(),
        CastReceiverChannel.connectionNamespace,
        _transportId!,
      );
    }
    _disposed = true;
    _joined = false;
    if (_expiry case final expiry? when !expiry.isCompleted) expiry.complete();
    _failPending(const CastSessionClosed());
    await _stopLink();
    await Future.wait([_events.close(), _media.close()]);
  }
}
