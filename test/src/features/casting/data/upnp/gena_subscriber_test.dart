// ignore_for_file: missing_whitespace_between_adjacent_strings, XML fixtures are written as adjacent literals.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/upnp/gena_subscriber.dart';
import 'package:upnp_client/upnp_client.dart' show TransportState;

String fixture(String name) =>
    File('test/fixtures/casting/upnp/$name').readAsStringSync();

typedef _Seen = ({String method, Map<String, String> headers});

/// A renderer's event endpoint. [answer] decides each request; the default
/// grants a fresh `uuid:n` for a callback and echoes the SID on a renewal.
class _Renderer {
  new(this.server) {
    server.listen((request) async {
      final headers = <String, String>{};
      request.headers.forEach((n, v) => headers[n] = v.join(','));
      seen.add((method: request.method, headers: headers));
      await request.drain<void>();
      await answer(request, headers);
    });
  }

  final HttpServer server;
  final seen = <_Seen>[];
  int subscribes = 0;
  String granted = 'Second-60';
  late Future<void> Function(HttpRequest, Map<String, String>) answer =
      (request, headers) async {
        final response = request.response;
        if (request.method == 'UNSUBSCRIBE') {
          response.statusCode = 200;
        } else if (headers.containsKey('sid')) {
          response.headers.set('sid', headers['sid']!);
          response.headers.set('timeout', granted);
        } else {
          response.headers.set('sid', 'uuid:${++subscribes}');
          response.headers.set('timeout', granted);
        }
        await response.close();
      };

  Uri get url => Uri.parse('http://127.0.0.1:${server.port}/event');

  List<String> get methods => [for (final s in seen) s.method];
}

class _Clock {
  final timers =
      <({Duration after, void Function() fire, bool Function() live})>[];

  Timer make(Duration after, void Function() fire) {
    final t = _FakeTimer();
    timers.add((
      after: after,
      fire: () {
        if (t.live) {
          t.live = false;
          fire();
        }
      },
      live: () => t.live,
    ));
    return t;
  }

  /// The newest live timer of [after].
  void fire(Duration after) =>
      timers.lastWhere((t) => t.after == after && t.live()).fire();

  bool has(Duration after) => timers.any((t) => t.after == after && t.live());
}

class _FakeTimer implements Timer {
  bool live = true;
  @override
  void cancel() => live = false;
  @override
  bool get isActive => live;
  @override
  int get tick => 0;
}

String _event(String inner) =>
    '<e:propertyset xmlns:e="urn:schemas-upnp-org:event-1-0"><e:property>'
    '<LastChange>&lt;Event xmlns="urn:schemas-upnp-org:metadata-1-0/AVT/"&gt;'
    '&lt;InstanceID val="0"&gt;$inner&lt;/InstanceID&gt;&lt;/Event&gt;'
    '</LastChange></e:property></e:propertyset>';

String _state(String s) => '&lt;TransportState val="$s"/&gt;';

void main() {
  late _Renderer renderer;
  late _Clock clock;
  late StreamController<CastGenaNotification> notes;
  late GenaSubscriber sub;
  late List<GenaEvent> events;
  final callback = Uri.parse('http://192.168.1.5:9/c/tok/gena/id');

  setUp(() async {
    renderer = _Renderer(await HttpServer.bind('127.0.0.1', 0));
    addTearDown(() => renderer.server.close(force: true));
    clock = _Clock();
    notes = StreamController<CastGenaNotification>();
    sub = GenaSubscriber(
      eventUrl: renderer.url,
      callbackUrl: callback,
      notifications: notes.stream,
      timeout: const Duration(milliseconds: 300),
      timer: clock.make,
    );
    events = [];
    sub.events.listen(events.add);
    addTearDown(sub.stop);
  });

  CastGenaNotification n(String sid, int seq, [String? body]) =>
      (sid: sid, seq: seq, body: body ?? _event(_state('PLAYING')));

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 30));

  test('subscribes with the callback and renews at half the grant', () async {
    await sub.start();
    expect(renderer.seen.single.method, 'SUBSCRIBE');
    expect(renderer.seen.single.headers['callback'], '<$callback>');
    expect(renderer.seen.single.headers['nt'], 'upnp:event');
    expect(renderer.seen.single.headers['timeout'], 'Second-1800');
    expect(clock.has(const Duration(seconds: 30)), isTrue);
    clock.fire(const Duration(seconds: 30));
    await settle();
    final renewal = renderer.seen.last;
    expect(renewal.headers['sid'], 'uuid:1');
    expect(renewal.headers.containsKey('callback'), isFalse);
    expect(
      clock.timers.where((t) => t.live()).length,
      1,
      reason: 'next renewal',
    );
  });

  test('SEQ 0 is a snapshot, contiguous SEQ are changes', () async {
    await sub.start();
    notes
      ..add(n('uuid:1', 0))
      ..add(n('uuid:1', 1, fixture('gmrender_notify_seq8_stopped.xml')))
      ..add(n('uuid:1', 2));
    await settle();
    expect(events.map((e) => e.kind), [
      GenaEventKind.resync,
      GenaEventKind.change,
      GenaEventKind.change,
    ]);
    expect(events[0].change?.transportState, TransportState.playing);
    expect(events[1].change?.transportState, TransportState.stopped);
  });

  test('a gap, a wrap, a stale or a missing SEQ and bad XML resync', () async {
    await sub.start();
    notes
      ..add(n('uuid:1', 0))
      ..add(n('uuid:1', 2, fixture('gmrender_notify_seq7_track_flip.xml')))
      ..add(n('uuid:1', 3))
      ..add(n('uuid:1', 3))
      ..add(n('uuid:1', 4, '<not-xml'))
      ..add(n('uuid:1', 5))
      ..add(n('uuid:1', -1))
      ..add(n('uuid:1', 4294967295))
      ..add(n('uuid:1', 1));
    await settle();
    expect(events.map((e) => e.kind), [
      GenaEventKind.resync, // snapshot
      GenaEventKind.resync, // gap 0 -> 2
      GenaEventKind.change, // 3
      GenaEventKind.resync, // duplicate 3
      GenaEventKind.resync, // malformed, SEQ 4
      GenaEventKind.change, // 5
      GenaEventKind.resync, // missing SEQ
      GenaEventKind.resync, // jump
      GenaEventKind.resync, // wrap 4294967295 -> 1
    ]);
    expect(
      events[1].change?.currentTrackUri,
      isNotNull,
      reason: 'a gap still carries a usable delta',
    );
    expect(events[3].change, isNull);
    expect(events[4].change, isNull);
    expect(events[6].change, isNull);
    expect(events[8].change, isNull);
  });

  test('a stale or duplicate SEQ never moves the cursor back', () async {
    await sub.start();
    notes
      ..add(n('uuid:1', 0))
      ..add(n('uuid:1', 5))
      ..add(n('uuid:1', 3))
      ..add(n('uuid:1', 4));
    await settle();
    expect(events.map((e) => e.kind), everyElement(GenaEventKind.resync));
    events.clear();
    notes
      ..add(n('uuid:1', 0))
      ..add(n('uuid:1', 1))
      ..add(n('uuid:1', 2))
      ..add(n('uuid:1', 1))
      ..add(n('uuid:1', 2))
      ..add(n('uuid:1', 3));
    await settle();
    expect(events.map((e) => e.kind), [
      GenaEventKind.resync,
      GenaEventKind.change,
      GenaEventKind.change,
      GenaEventKind.resync, // stale 1
      GenaEventKind.resync, // duplicate 2, not a change again
      GenaEventKind.change, // 3 follows the cursor at 2
    ]);
  });

  test('after the SEQ wrap the next contiguous SEQ is a change', () async {
    await sub.start();
    notes
      ..add(n('uuid:1', 0))
      ..add(n('uuid:1', 4294967295))
      ..add(n('uuid:1', 1))
      ..add(n('uuid:1', 2));
    await settle();
    expect(events.map((e) => e.kind), [
      GenaEventKind.resync,
      GenaEventKind.resync, // jump
      GenaEventKind.resync, // wrap
      GenaEventKind.change,
    ]);
  });

  test('unknown and foreign SIDs are dropped once subscribed', () async {
    await sub.start();
    notes
      ..add(n('uuid:other', 0))
      ..add(n('', 0));
    await settle();
    expect(events, isEmpty);
  });

  test(
    '412 on renewal: one fresh SUBSCRIBE, old SID dropped, new SEQ 0 ok',
    () async {
      await sub.start();
      renderer.answer = (request, headers) async {
        final response = request.response;
        if (headers.containsKey('sid')) {
          response.statusCode = 412;
        } else {
          response.headers.set('sid', 'uuid:fresh');
          response.headers.set('timeout', 'Second-120');
        }
        await response.close();
      };
      clock.fire(const Duration(seconds: 30));
      await settle();
      expect(renderer.methods, ['SUBSCRIBE', 'SUBSCRIBE', 'SUBSCRIBE']);
      expect(renderer.seen.last.headers.containsKey('sid'), isFalse);
      expect(renderer.seen.last.headers['callback'], '<$callback>');
      notes
        ..add(n('uuid:1', 5)) // the old subscription
        ..add(n('uuid:fresh', 0));
      await settle();
      expect(events.map((e) => e.kind), [GenaEventKind.resync]);
      expect(
        clock.has(const Duration(seconds: 60)),
        isTrue,
        reason: 'half of 120',
      );
      notes.add(n('uuid:fresh', 1));
      await settle();
      expect(events.last.kind, GenaEventKind.change);
    },
  );

  test(
    'a NOTIFY that beats the SUBSCRIBE response is held and delivered',
    () async {
      final gate = Completer<void>();
      renderer.answer = (request, headers) async {
        await gate.future;
        request.response.headers
          ..set('sid', 'uuid:early')
          ..set('timeout', 'Second-60');
        await request.response.close();
      };
      final started = sub.start();
      await settle();
      notes
        ..add(n('uuid:early', 0))
        ..add(n('uuid:stranger', 0));
      await settle();
      expect(events, isEmpty);
      gate.complete();
      await started;
      await settle();
      expect(events.map((e) => e.kind), [
        GenaEventKind.resync,
      ], reason: 'only the SID the response named');
    },
  );

  test('held NOTIFYs expire after 2 s', () async {
    final gate = Completer<void>();
    renderer.answer = (request, headers) async {
      await gate.future;
      request.response.headers
        ..set('sid', 'uuid:early')
        ..set('timeout', 'Second-60');
      await request.response.close();
    };
    final started = sub.start();
    await settle();
    notes.add(n('uuid:early', 0));
    await settle();
    clock.fire(const Duration(seconds: 2));
    gate.complete();
    await started;
    await settle();
    expect(events, isEmpty);
    notes.add(n('uuid:early', 2));
    await settle();
    expect(
      events.single.kind,
      GenaEventKind.resync,
      reason: 'the first event seen is not SEQ 0',
    );
  });

  test('the 2 s hold re-arms for a later fresh SUBSCRIBE', () async {
    final gate = Completer<void>();
    renderer.answer = (request, headers) async {
      await gate.future;
      request.response.headers
        ..set('sid', 'uuid:early')
        ..set('timeout', 'Second-60');
      await request.response.close();
    };
    final started = sub.start();
    await settle();
    notes.add(n('uuid:early', 0)); // arms the first hold
    await settle();
    gate.complete();
    await started;
    await settle();
    final second = Completer<void>();
    renderer.answer = (request, headers) async {
      if (headers.containsKey('sid')) {
        request.response.statusCode = 412;
      } else {
        await second.future;
        request.response.headers
          ..set('sid', 'uuid:second')
          ..set('timeout', 'Second-60');
      }
      await request.response.close();
    };
    clock.fire(const Duration(seconds: 30));
    await settle(); // 412, the fresh SUBSCRIBE is pending
    notes.add(n('uuid:second', 0));
    await settle();
    expect(clock.has(const Duration(seconds: 2)), isTrue);
    clock.fire(const Duration(seconds: 2));
    second.complete();
    await settle();
    expect(events.map((e) => e.kind), [GenaEventKind.resync], reason: 'first');
  });

  test('a renewal that names another SID adopts it and resyncs', () async {
    await sub.start();
    notes
      ..add(n('uuid:1', 0))
      ..add(n('uuid:1', 1));
    await settle();
    renderer.answer = (request, headers) async {
      request.response.headers
        ..set('sid', 'uuid:new')
        ..set('timeout', 'Second-120');
      await request.response.close();
    };
    clock.fire(const Duration(seconds: 30));
    await settle();
    expect(clock.has(const Duration(seconds: 60)), isTrue);
    notes
      ..add(n('uuid:1', 2)) // the old SID
      ..add(n('uuid:new', 2)); // the cursor was reset: not a change
    await settle();
    expect(events.map((e) => e.kind), [
      GenaEventKind.resync,
      GenaEventKind.change,
      GenaEventKind.resync, // adoption
      GenaEventKind.resync, // first event of the new SID
    ]);
    notes.add(n('uuid:new', 3));
    await settle();
    expect(events.last.kind, GenaEventKind.change);
  });

  test('the notifications stream ending unsubscribes and closes', () async {
    final extra = StreamController<CastGenaNotification>();
    final own = GenaSubscriber(
      eventUrl: renderer.url,
      callbackUrl: callback,
      notifications: extra.stream,
      timeout: const Duration(milliseconds: 300),
      timer: clock.make,
    );
    addTearDown(own.stop);
    final done = Completer<void>();
    own.events.listen(null, onDone: done.complete);
    await own.start();
    await extra.close();
    await done.future.timeout(const Duration(seconds: 2));
    expect(renderer.seen.last.method, 'UNSUBSCRIBE');
    expect(renderer.seen.last.headers['sid'], 'uuid:1');
    expect(clock.timers.where((t) => t.live()), isEmpty);
  });

  test('a failed renewal and a failed fresh SUBSCRIBE give up', () async {
    await sub.start();
    renderer.answer = (request, headers) async {
      request.response.statusCode = 500;
      await request.response.close();
    };
    clock.fire(const Duration(seconds: 30));
    await settle();
    expect(renderer.methods.length, 3);
    expect(events.map((e) => e.kind), [GenaEventKind.gaveUp]);
    expect(clock.timers.where((t) => t.live()), isEmpty);
    notes.add(n('uuid:1', 0));
    await settle();
    expect(events.length, 1);
  });

  test('a renderer that never answers the first SUBSCRIBE gives up', () async {
    renderer.answer = (request, headers) => Completer<void>().future;
    await sub.start();
    await settle();
    expect(events.map((e) => e.kind), [GenaEventKind.gaveUp]);
  });

  test(
    'stop sends UNSUBSCRIBE with the SID and does not wait on a hang',
    () async {
      await sub.start();
      renderer.answer = (request, headers) => Completer<void>().future;
      final watch = Stopwatch()..start();
      await sub.stop();
      expect(renderer.seen.last.method, 'UNSUBSCRIBE');
      expect(renderer.seen.last.headers['sid'], 'uuid:1');
      expect(watch.elapsed, lessThan(const Duration(milliseconds: 900)));
      expect(clock.timers.where((t) => t.live()), isEmpty);
    },
  );

  test('a second stop waits for the first UNSUBSCRIBE', () async {
    await sub.start();
    renderer.answer = (request, headers) async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await request.response.close();
    };
    unawaited(sub.stop());
    await sub.stop();
    expect(renderer.seen.last.method, 'UNSUBSCRIBE');
  });

  group('against a real session', () {
    Future<CastMediaSession> open() async {
      final listener = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(listener.close);
      final s = await CastMediaServer.openSession(
        renderer: InternetAddress.loopbackIPv4,
        rendererPort: listener.port,
      );
      addTearDown(s.close);
      return s;
    }

    Future<void> notify(Uri url, String sid, int seq, String body) async {
      final client = HttpClient();
      final request = await client.openUrl('NOTIFY', url)
        ..headers.set('sid', sid)
        ..headers.set('seq', '$seq')
        ..contentLength = body.length
        ..write(body);
      await (await request.close()).drain<void>();
      client.close(force: true);
    }

    test('a NOTIFY sent before the SUBSCRIBE answer reaches the reducer, and a '
        'reopened session subscribes with its own callback', () async {
      final seen = <Uri>[];
      for (var round = 0; round < 2; round++) {
        final session = await open();
        final gena = session.registerGena();
        renderer.answer = (request, headers) async {
          if (request.method == 'UNSUBSCRIBE') {
            return await request.response.close();
          }
          final callback = Uri.parse(
            headers['callback']!.replaceAll(RegExp('[<>]'), ''),
          );
          seen.add(callback);
          await notify(
            callback,
            'uuid:r$round',
            0,
            fixture('gmrender_notify_seq1.xml'),
          );
          request.response.headers
            ..set('sid', 'uuid:r$round')
            ..set('timeout', 'Second-60');
          await request.response.close();
        };
        final real = GenaSubscriber(
          eventUrl: renderer.url,
          callbackUrl: gena.url,
          notifications: gena.events,
          timer: clock.make,
        );
        final got = <GenaEvent>[];
        real.events.listen(got.add);
        await real.start();
        await settle();
        expect(got.map((e) => e.kind), [GenaEventKind.resync]);
        expect(
          got.single.change?.avTransportUri,
          'http://192.168.1.89:8765/a.mp3',
        );
        await real.stop();
        await session.close();
      }
      expect(seen[0], isNot(seen[1]));
    });
  });

  test('notifies counts every NOTIFY and dropNotifies ignores them', () async {
    await sub.start();
    expect(sub.notifies, 0);
    notes.add(n('uuid:1', 1));
    await settle();
    expect(sub.notifies, 1);
    expect(events, hasLength(1));
    sub.dropNotifies = true;
    notes.add(n('uuid:1', 2));
    await settle();
    expect(sub.notifies, 2);
    expect(events, hasLength(1));
    sub.dropNotifies = false;
    notes.add(n('uuid:1', 3));
    await settle();
    expect(events, hasLength(2));
  });
}
