// ignore_for_file: type_annotate_public_apis, discarded_futures, the scripted fakes and fakeAsync bodies are test-local.
import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_message.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_receiver_session.dart';
import 'package:navis/src/features/casting/data/googlecast/castv2_channel.dart';

const _s = Duration(seconds: 1);
const _dmr = 'CC1AD845';
const _beat = 'urn:x-cast:com.google.cast.tp.heartbeat';
const _recv = 'urn:x-cast:com.google.cast.receiver';
const _mediaNs = 'urn:x-cast:com.google.cast.media';

/// Records what the session sends; the test (through [Rig]) pushes frames.
class ScriptedCastChannel implements CastChannel {
  new(this.onSend);
  final void Function(ScriptedCastChannel, CastMessage) onSend;
  final sent = <CastMessage>[];
  final _in = StreamController<CastMessage>.broadcast();
  var sendOk = true;
  var closeCalls = 0;

  @override
  Stream<CastMessage> get inbound => _in.stream;

  @override
  bool send(CastMessage message) {
    if (!sendOk) return false;
    sent.add(message);
    onSend(this, message);
    return true;
  }

  @override
  Future<void> close() async {
    closeCalls++;
    unawaited(_in.close());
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

Map<String, String> _app(String id, [String app = _dmr]) => {
  'appId': app,
  'sessionId': id,
  'transportId': id,
};

/// The test's receiver: the apps it runs and how it answers.
class Rig {
  new(this.async);
  final FakeAsync async;
  final channels = <ScriptedCastChannel>[];
  final dialTimes = <Duration>[];
  var apps = <Map<String, String>>[];
  Map<String, dynamic> volume = {'level': 0.5, 'muted': false};

  /// Every frame is dropped (the receiver is gone): no PONG, no replies.
  var blackhole = false;
  var dialFails = false;

  /// LAUNCH is ignored (`silent`) or refused (`error`).
  var launch = 'ok';

  Map<String, dynamic> status(int rid) => {
    'type': 'RECEIVER_STATUS',
    'requestId': rid,
    'status': {'applications': apps, 'volume': volume},
  };

  Future<CastChannel> dial() async {
    dialTimes.add(async.elapsed);
    if (dialFails) throw const FormatException('refused');
    final ch = ScriptedCastChannel(_respond);
    channels.add(ch);
    return ch;
  }

  void _respond(ScriptedCastChannel ch, CastMessage m) {
    if (blackhole) return;
    final j = m.json!;
    final rid = j['requestId'] as int? ?? 0;
    switch (j['type']) {
      case 'PING':
        ch.push(_beat, {'type': 'PONG'});
      case 'GET_STATUS' when m.namespace == _recv:
        ch.push(_recv, status(rid));
      case 'LAUNCH':
        if (launch == 'error') {
          ch.push(_recv, {
            'type': 'LAUNCH_ERROR',
            'requestId': rid,
            'reason': 'NOT_FOUND',
          });
        } else if (launch == 'ok') {
          apps = [_app('s1')];
          ch.push(_recv, status(rid));
        }
      case 'STOP':
        apps = [];
        ch.push(_recv, status(rid));
      case 'SET_VOLUME':
        volume = {...volume, ...(j['volume'] as Map<String, dynamic>)};
        ch.push(_recv, status(rid));
    }
  }

  /// Every channel frame of one type (namespace-agnostic) across all dials.
  int count(String type) =>
      channels.fold(0, (n, c) => n + c.types.where((t) => t == type).length);
}

class Harness {
  new(this.async, {String? remembered}) : rig = Rig(async) {
    session = CastReceiverSession(
      dial: rig.dial,
      rememberedSessionId: remembered,
    );
    session.events.listen(events.add);
  }
  final FakeAsync async;
  final Rig rig;
  late final CastReceiverSession session;
  final events = <CastSessionEvent>[];
  Object? openError;
  var opened = false;

  void open() {
    session.open().then(
      (_) => opened = true,
      onError: (Object e) {
        openError = e;
        return false;
      },
    );
    async.flushMicrotasks();
  }

  /// Elapses [d] one second at a time so frames pushed meanwhile are handled.
  void elapse(Duration d) {
    async.elapse(d);
    async.flushMicrotasks();
  }
}

void _t(String name, void Function(Harness h) body, {String? remembered}) =>
    test(
      name,
      () => fakeAsync((async) => body(Harness(async, remembered: remembered))),
    );

void main() {
  group('open', () {
    _t('1 joins the remembered session without LAUNCH', (h) {
      h.rig.apps = [_app('s1')];
      h.open();
      expect(h.opened, isTrue);
      expect(h.session.sessionId, 's1');
      expect(h.session.transportId, 's1');
      expect(h.rig.count('LAUNCH'), 0);
      final connects = h.rig.channels.single.sent
          .where((m) => m.json!['type'] == 'CONNECT')
          .map((m) => m.destinationId);
      expect(connects, ['receiver-0', 's1']);
    }, remembered: 's1');

    _t('2 cold open: LAUNCH, status with the app, CONNECT to its transport', (
      h,
    ) {
      h.rig.apps = [];
      h.open();
      expect(h.opened, isTrue);
      expect(h.rig.count('LAUNCH'), 1);
      expect(h.session.sessionId, 's1');
      expect(h.rig.channels.single.sent.last.destinationId, 's1');
      expect(h.rig.channels.single.sent.last.json!['type'], 'CONNECT');
    });

    _t('a remembered id that is gone launches anew', (h) {
      h.rig.apps = [_app('other', 'YouTube')];
      h.open();
      expect(h.rig.count('LAUNCH'), 1);
    }, remembered: 's1');

    _t('3 LAUNCH timeout at 10 s: typed error, nothing left running', (h) {
      h.rig.launch = 'silent';
      h.open();
      h.elapse(const Duration(seconds: 9));
      expect(h.openError, isNull);
      h.elapse(_s);
      expect(h.openError, isA<CastLaunchTimeout>());
      expect(h.async.pendingTimers, isEmpty);
      expect(h.rig.channels.single.closeCalls, 1);
      final before = h.rig.channels.single.sent.length;
      h.elapse(const Duration(minutes: 1));
      expect(h.rig.channels.single.sent.length, before);
      expect(h.events, isEmpty);
    });

    _t('LAUNCH_ERROR is a typed failure', (h) {
      h.rig.launch = 'error';
      h.open();
      expect(h.openError, isA<CastLaunchFailed>());
      expect((h.openError! as CastLaunchFailed).reason, 'NOT_FOUND');
      expect(h.async.pendingTimers, isEmpty);
    });
  });

  group('heartbeat', () {
    _t('4 first PING precedes LAUNCH; PING answered; PING every 5 s', (h) {
      h.open();
      final types = h.rig.channels.single.types.toList();
      expect(
        types.indexOf('PING'),
        inInclusiveRange(0, types.indexOf('LAUNCH') - 1),
      );
      h.rig.channels.single.sent.clear();
      h.rig.channels.single.push(_beat, {'type': 'PING'});
      h.async.flushMicrotasks();
      expect(h.rig.channels.single.types, ['PONG']);
      h.rig.channels.single.sent.clear();
      h.elapse(const Duration(seconds: 5));
      h.elapse(const Duration(seconds: 5));
      expect(h.rig.channels.single.types, ['PING', 'PING']);
      expect(h.rig.dialTimes, hasLength(1)); // PONGs keep it alive
    });
  });

  group('reconnect', () {
    Harness joined(Harness h) {
      h.rig.apps = [_app('s1')];
      h.open();
      expect(h.opened, isTrue);
      return h;
    }

    _t('5 15 s of silence re-dials the same session: rejoined, never lost', (
      h,
    ) {
      joined(h);
      h.rig.blackhole = true;
      h.elapse(const Duration(seconds: 15));
      h.rig.blackhole = false;
      h.elapse(_s);
      expect(h.rig.dialTimes, hasLength(2));
      expect(h.events.whereType<CastRejoined>(), hasLength(1));
      expect(h.events.whereType<CastLost>(), isEmpty);
      expect(h.session.sessionId, 's1');
      expect(h.rig.channels[0].closeCalls, 1);
      final second = h.rig.channels[1].sent.map(
        (m) => '${m.json!['type']}>${m.destinationId}',
      );
      expect(
        second,
        containsAllInOrder([
          'CONNECT>receiver-0',
          'PING>receiver-0',
          'GET_STATUS>receiver-0',
          'CONNECT>s1',
        ]),
      );
    }, remembered: 's1');

    for (final (name, apps, event) in [
      ('no app', <Map<String, String>>[], isA<CastAppClosed>()),
      ('another app', [_app('o', 'YouTube')], isA<CastTakenOver>()),
    ]) {
      _t('6 re-dial finding $name ends the session, never LAUNCHes', (h) {
        joined(h);
        h.rig.apps = apps;
        h.rig.channels[0].fail();
        h.elapse(const Duration(seconds: 2));
        expect(h.events, [event]);
        expect(h.rig.dialTimes, hasLength(2));
        expect(h.rig.count('LAUNCH'), 0);
        expect(h.async.pendingTimers, isEmpty);
        h.elapse(const Duration(minutes: 1));
        expect(h.events, hasLength(1));
      }, remembered: 's1');
    }

    _t('a socket that closes starts the same silent re-dial', (h) {
      joined(h);
      h.rig.channels[0].close();
      h.elapse(const Duration(seconds: 1));
      expect(h.rig.dialTimes, hasLength(2));
      expect(h.events, [isA<CastRejoined>()]);
    }, remembered: 's1');

    _t('7 budget spent: lost once at 10 s, backoff 0.5/1/2 s', (h) {
      joined(h);
      h.rig.dialFails = true;
      h.rig.dialTimes.clear();
      h.rig.channels[0].fail();
      h.elapse(const Duration(seconds: 9));
      expect(h.events, isEmpty);
      h.elapse(_s);
      expect(h.events.whereType<CastLost>(), hasLength(1));
      // Failure at t = 0; waits of 0.5 s, 1 s, then 2 s each before a dial.
      expect(h.rig.dialTimes.map((t) => t.inMilliseconds), [
        500,
        1500,
        3500,
        5500,
        7500,
        9500,
      ]);
      h.elapse(const Duration(minutes: 1));
      expect(h.events.whereType<CastLost>(), hasLength(1));
      expect(h.async.pendingTimers, isEmpty);
    }, remembered: 's1');

    _t('8 an outstanding request completes with an error on reconnect', (h) {
      joined(h);
      h.rig.blackhole = true;
      Object? error;
      h.session
          .setVolume(level: 0.2)
          .then(
            (_) {},
            onError: (Object e) {
              error = e;
            },
          );
      h.async.flushMicrotasks();
      expect(error, isNull);
      h.rig.channels[0].fail(); // before the 5 s request timeout
      h.async.flushMicrotasks();
      expect(error, isA<CastConnectionLost>());
      h.rig.blackhole = false;
      h.elapse(const Duration(seconds: 2));
      expect(h.events.whereType<CastRejoined>(), hasLength(1));
    }, remembered: 's1');

    _t(
      '10 dispose mid-reconnect: no events, no timers, each channel closed once',
      (h) {
        joined(h);
        h.rig.dialFails = true;
        h.rig.channels[0].fail();
        h.elapse(const Duration(seconds: 3));
        h.session.dispose();
        h.elapse(const Duration(minutes: 1));
        expect(h.events, isEmpty);
        expect(h.async.pendingTimers, isEmpty);
        expect(h.rig.channels.map((c) => c.closeCalls), [1]);
      },
      remembered: 's1',
    );

    _t(
      '10b dispose while the re-dialled link is mid-handshake closes it once',
      (h) {
        joined(h);
        h.rig.blackhole = true; // the re-dial's GET_STATUS is never answered
        h.rig.channels[0].fail();
        h.elapse(_s);
        expect(h.rig.channels, hasLength(2));
        h.session.dispose();
        h.elapse(const Duration(minutes: 1));
        expect(h.events, isEmpty);
        expect(h.async.pendingTimers, isEmpty);
        expect(h.rig.channels.map((c) => c.closeCalls), [1, 1]);
      },
      remembered: 's1',
    );

    _t('11 overlapping reconnect, send() false and silence dial once', (h) {
      joined(h);
      h.rig.blackhole = true;
      h.elapse(const Duration(seconds: 14)); // silence is about to fire
      h.rig.blackhole = false;
      h.rig.channels[0].sendOk = false;
      expect(h.session.sendMedia('{}'), isFalse); // send false -> reconnect
      unawaited(h.session.reconnect());
      unawaited(h.session.reconnect());
      h.elapse(const Duration(seconds: 5)); // past the old silence deadline
      expect(h.rig.dialTimes, hasLength(2));
      expect(h.events.whereType<CastRejoined>(), hasLength(1));
    }, remembered: 's1');
  });

  group('events and commands', () {
    _t('9 volume broadcasts become events, fixed is carried', (h) {
      h.rig.apps = [_app('s1')];
      h.open();
      expect(h.session.volume!.level, 0.5);
      h.rig.channels.single.push(_recv, {
        'type': 'RECEIVER_STATUS',
        'requestId': 0,
        'status': {
          'applications': [_app('s1')],
          'volume': {'level': 0.3, 'muted': true, 'controlType': 'fixed'},
        },
      });
      h.async.flushMicrotasks();
      final v = h.events.whereType<CastVolumeChanged>().single.volume;
      expect((v.level, v.muted, v.controlType), (0.3, true, 'fixed'));
      expect(h.session.volume!.controlType, 'fixed');
    }, remembered: 's1');

    _t('the first volume after none is an event', (h) {
      h.rig.apps = [_app('s1')];
      h.rig.volume = {};
      h.open();
      expect(h.session.volume, isNull);
      h.rig.volume = {'level': 0.4, 'muted': false};
      h.rig.channels.single.push(_recv, h.rig.status(0));
      h.async.flushMicrotasks();
      expect(h.events.whereType<CastVolumeChanged>(), hasLength(1));
    }, remembered: 's1');

    _t('live status without our app / with another app ends the session once', (
      h,
    ) {
      h.rig.apps = [_app('s1')];
      h.open();
      h.rig.channels.single.push(
        _recv,
        h.rig.status(0)
          ..['status'] = {
            'applications': [_app('o', 'YouTube')],
          },
      );
      h.async.flushMicrotasks();
      h.rig.channels.single.push(
        _recv,
        h.rig.status(0)..['status'] = {'applications': <Object>[]},
      );
      h.async.flushMicrotasks();
      expect(h.events, [isA<CastTakenOver>()]);
    }, remembered: 's1');

    _t(
      'media namespace from our transport reaches mediaInbound; sendMedia targets it',
      (h) {
        h.rig.apps = [_app('s1')];
        h.open();
        final got = <Map<String, dynamic>>[];
        h.session.mediaInbound.listen(got.add);
        final ch = h.rig.channels.single;
        ch.push(_mediaNs, {'type': 'MEDIA_STATUS'}, from: 's1');
        ch.push(_mediaNs, {
          'type': 'MEDIA_STATUS',
          'x': 1,
        }, from: 'someone-else');
        h.async.flushMicrotasks();
        expect(got, [
          {'type': 'MEDIA_STATUS'},
        ]);
        expect(h.session.sendMedia('{"type":"PLAY"}'), isTrue);
        expect(ch.sent.last.destinationId, 's1');
        expect(ch.sent.last.namespace, _mediaNs);
      },
      remembered: 's1',
    );

    _t('12 stopApp STOPs when ours, nothing after a takeover', (h) {
      h.rig.apps = [_app('s1')];
      h.open();
      h.session.stopApp();
      h.async.flushMicrotasks();
      expect(h.rig.count('STOP'), 1);
      expect(h.events, isEmpty); // our own stop is not appClosed
    }, remembered: 's1');

    _t('12b stopApp sends nothing when another app runs', (h) {
      h.rig.apps = [_app('s1')];
      h.open();
      h.rig.apps = [_app('o', 'YouTube')];
      h.session.stopApp();
      h.async.flushMicrotasks();
      expect(h.rig.count('STOP'), 0);
      expect(h.events, [isA<CastTakenOver>()]);
      h.session.stopApp(); // ended: still nothing
      h.async.flushMicrotasks();
      expect(h.rig.count('STOP'), 0);
    }, remembered: 's1');

    _t('dispose sends CLOSE, closes once and leaves no timer', (h) {
      h.rig.apps = [_app('s1')];
      h.open();
      h.session.dispose();
      h.session.dispose();
      h.async.flushMicrotasks();
      expect(h.rig.channels.single.closeCalls, 1);
      expect(h.rig.channels.single.sent.last.json!['type'], 'CLOSE');
      expect(h.async.pendingTimers, isEmpty);
    }, remembered: 's1');
  });
}
