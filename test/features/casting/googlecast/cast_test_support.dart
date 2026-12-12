// ignore_for_file: type_annotate_public_apis, the scripted fakes and fakeAsync bodies are test-local.
import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_message.dart';
import 'package:navis/src/features/casting/data/googlecast/castv2_channel.dart';

const castDmr = 'CC1AD845';
const castBeatNs = 'urn:x-cast:com.google.cast.tp.heartbeat';
const castRecvNs = 'urn:x-cast:com.google.cast.receiver';
const castMediaNs = 'urn:x-cast:com.google.cast.media';
const castNavisNs = 'urn:x-cast:com.porthorion.navis';

/// Records what the session sends; the test (through [Rig]) pushes frames.
class ScriptedCastChannel implements CastChannel {
  new(this.onSend);
  final void Function(ScriptedCastChannel, CastMessage) onSend;
  final sent = <CastMessage>[];
  final _in = StreamController<CastMessage>.broadcast();
  var sendOk = true;
  var closeCalls = 0;

  /// Frames this returns true for are refused (send() false).
  bool Function(CastMessage) refuse = (_) => false;

  @override
  Stream<CastMessage> get inbound => _in.stream;

  /// Thrown by send() while set (like frameMessage's oversize ArgumentError).
  Error? throwOnSend;

  @override
  bool send(CastMessage message) {
    if (throwOnSend case final e?) throw e;
    if (!sendOk || refuse(message)) return false;
    sent.add(message);
    onSend(this, message);
    return true;
  }

  /// While set, close() stays pending until it completes (a socket that
  /// never lets go).
  Completer<void>? closeGate;

  @override
  Future<void> close() async {
    closeCalls++;
    unawaited(_in.close());
    await closeGate?.future;
  }

  void push(
    String ns,
    Map<String, dynamic> json, {
    String from = 'receiver-0',
  }) {
    if (_in.isClosed) return;
    _in.add(
      CastMessage.json(
        sourceId: from,
        destinationId: 'sender-0',
        namespace: ns,
        payload: jsonEncode(json),
      ),
    );
  }

  void fail() => _in.addError(const FormatException('broken'));

  Iterable<String> get types => sent.map((m) => m.json!['type'] as String);
}

Map<String, Object> castApp(
  String id, [
  String app = castDmr,
  List<String>? namespaces,
]) => {
  'appId': app,
  'sessionId': id,
  'transportId': id,
  if (namespaces != null)
    'namespaces': [
      for (final n in namespaces) {'name': n},
    ],
};

/// The receiver's idle-screen app (what a real Chromecast shows after ours).
Map<String, Object> castBackdrop() => {
  ...castApp('bd', 'E8C28D3C'),
  'isIdleScreen': true,
};

/// The test's receiver: the apps it runs and how it answers.
class Rig {
  new(this.async);
  final FakeAsync async;
  final channels = <ScriptedCastChannel>[];
  final dialTimes = <Duration>[];
  var apps = <Map<String, Object>>[];
  Map<String, dynamic> volume = {'level': 0.5, 'muted': false};

  /// Every frame is dropped (the receiver is gone): no PONG, no replies.
  var blackhole = false;
  var dialFails = false;

  /// What a failing dial throws (default: a FormatException).
  Exception? dialError;

  /// While set, a dial stays pending until it completes.
  Completer<void>? dialGate;

  /// The next dialled channel's close() stays pending until this completes
  /// (a dying socket that holds its closer); consumed by that dial.
  Completer<void>? nextCloseGate;

  /// New channels refuse the CONNECT to an app transport (receiver-0 is fine).
  var refuseTransportConnect = false;

  /// GET_STATUS replies carry no `status`; SET_VOLUME is INVALID_REQUEST.
  var statusless = false;
  var volumeInvalid = false;

  /// LAUNCH is ignored (`silent`), refused (`error`) or answered with a status
  /// that does not list the app yet (`late`).
  var launch = 'ok';

  /// `launch` for one app id (a custom receiver app); the rest follow it.
  final launchModes = <String, String>{};

  /// The namespaces a launched app lists; an app not in here lists none.
  final appNamespaces = <String, List<String>>{};

  /// The app id of every LAUNCH received, in order.
  final launches = <String>[];

  /// Receiver GET_STATUS answers come this late (a slow TV).
  Duration? statusDelay;

  /// Answers media-namespace frames first (true = handled); C4b's receiver.
  bool Function(ScriptedCastChannel ch, CastMessage m)? media;

  Map<String, dynamic> status(int rid) => {
    'type': 'RECEIVER_STATUS',
    'requestId': rid,
    'status': {'applications': apps, 'volume': volume},
  };

  Future<CastChannel> dial() async {
    dialTimes.add(async.elapsed);
    if (dialFails) throw dialError ?? const FormatException('refused');
    await dialGate?.future;
    final ch = ScriptedCastChannel(respond)..closeGate = nextCloseGate;
    nextCloseGate = null;
    if (refuseTransportConnect) {
      ch.refuse = (m) =>
          m.json!['type'] == 'CONNECT' && m.destinationId != 'receiver-0';
    }
    channels.add(ch);
    return ch;
  }

  void respond(ScriptedCastChannel ch, CastMessage m) {
    if (blackhole) return;
    if (m.namespace == castMediaNs && (media?.call(ch, m) ?? false)) return;
    final j = m.json!;
    final rid = j['requestId'] as int? ?? 0;
    switch (j['type']) {
      case 'PING':
        ch.push(castBeatNs, {'type': 'PONG'});
      case 'GET_STATUS' when m.namespace == castRecvNs:
        final reply = statusless
            ? {'type': 'RECEIVER_STATUS', 'requestId': rid}
            : status(rid);
        if (statusDelay case final delay?) {
          unawaited(
            Future<void>.delayed(delay, () => ch.push(castRecvNs, reply)),
          );
        } else {
          ch.push(castRecvNs, reply);
        }
      case 'GET_STATUS' when m.namespace == castMediaNs:
        ch.push(castMediaNs, {
          'type': 'MEDIA_STATUS',
          'requestId': rid,
        }, from: m.destinationId);
      case 'LAUNCH':
        final appId = j['appId'] as String? ?? castDmr;
        launches.add(appId);
        final mode = launchModes[appId] ?? launch;
        if (mode == 'error') {
          ch.push(castRecvNs, {
            'type': 'LAUNCH_ERROR',
            'requestId': rid,
            'reason': 'NOT_FOUND',
          });
        } else if (mode == 'ok') {
          apps = [castApp('s1', appId, appNamespaces[appId])];
          ch.push(castRecvNs, status(rid));
        } else if (mode == 'late') {
          ch.push(castRecvNs, status(rid));
        }
      case 'STOP':
        apps = [];
        ch.push(castRecvNs, status(rid));
      case 'SET_VOLUME' when volumeInvalid:
        ch.push(castRecvNs, {'type': 'INVALID_REQUEST', 'requestId': rid});
      case 'SET_VOLUME':
        volume = {...volume, ...(j['volume'] as Map<String, dynamic>)};
        ch.push(castRecvNs, status(rid));
    }
  }

  /// Every channel frame of one type (namespace-agnostic) across all dials.
  int count(String type) =>
      channels.fold(0, (n, c) => n + c.types.where((t) => t == type).length);
}
