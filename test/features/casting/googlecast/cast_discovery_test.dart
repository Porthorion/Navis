// ignore_for_file: type_annotate_public_apis, discarded_futures, the scripted fakes and fakeAsync bodies are test-local.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_discovery.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_message.dart';
import 'package:navis/src/features/casting/data/googlecast/castv2_channel.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';

const _s = Duration(seconds: 1);

/// A scripted `_googlecast._tcp` browse: the test pushes found/lost events.
class FakeMdns implements CastMdnsIo {
  var browses = 0;
  var cancels = 0;
  Error? throwOnBrowse;
  late StreamController<CastMdnsEvent> events;

  @override
  Stream<CastMdnsEvent> browse() {
    browses++;
    if (throwOnBrowse case final e?) throw e;
    events = StreamController<CastMdnsEvent>(onCancel: () => cancels++);
    return events.stream;
  }

  void found(
    String name, {
    String host = '192.168.1.20',
    int port = 8009,
    Map<String, String>? txt,
  }) => events.add(
    CastMdnsFound(
      name: name,
      host: host,
      port: port,
      txt: txt ?? {'id': 'abc', 'fn': 'Kitchen', 'md': 'Chromecast Audio'},
    ),
  );

  void lost(String name) => events.add(CastMdnsLost(name));
}

/// Answers GET_STATUS with a RECEIVER_STATUS unless [silent].
class ProbeChannel implements CastChannel {
  new({this.silent = false, this.noStatus = false});
  final bool silent;

  /// Answers RECEIVER_STATUS without a `status` (not a receiver status).
  final bool noStatus;
  final sent = <CastMessage>[];
  var closes = 0;
  final _in = StreamController<CastMessage>.broadcast();

  @override
  Stream<CastMessage> get inbound => _in.stream;

  @override
  bool send(CastMessage message) {
    sent.add(message);
    if (!silent && message.json?['type'] == 'GET_STATUS') {
      scheduleMicrotask(
        () => _in.isClosed
            ? null
            : _in.add(
                CastMessage.json(
                  sourceId: 'receiver-0',
                  destinationId: 'sender-0',
                  namespace: 'urn:x-cast:com.google.cast.receiver',
                  payload: jsonEncode({
                    'type': 'RECEIVER_STATUS',
                    'requestId': message.json?['requestId'],
                    if (!noStatus)
                      'status': {
                        'applications': <Object>[],
                        'volume': {'level': 0.5, 'muted': false},
                      },
                  }),
                ),
              ),
      );
    }
    return true;
  }

  @override
  Future<void> close() async {
    closes++;
    unawaited(_in.close());
  }
}

class Rig {
  new({
    Future<CastChannel> Function(String, int)? dial,
    bool allowLoopback = false,
  }) {
    discovery = CastDiscovery(
      io: io,
      allowLoopback: allowLoopback,
      lookup: (host) async {
        await lookupGate?.future;
        return lookups[host] ?? const [];
      },
      dial: (host, port) {
        dials.add('$host:$port');
        return (dial ?? (_, _) async => channel)(host, port);
      },
    );
  }
  final io = FakeMdns();
  final channel = ProbeChannel();
  final dials = <String>[];

  /// While set, every lookup waits for it.
  Completer<void>? lookupGate;
  final lookups = <String, List<InternetAddress>>{};
  late final CastDiscovery discovery;
  final states = <CastDiscoveryState>[];

  /// Starts discovery and records every state it emits.
  void start(FakeAsync async) {
    discovery.changes.listen(states.add);
    unawaited(discovery.start());
    async.flushMicrotasks();
  }

  List<CastDevice> get devices => discovery.state.devices;
}

void main() {
  test('TXT id/fn/md and an IPv4 host give one Cast device and a cast:// '
      'location', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found('Kitchen-abc');
      async.flushMicrotasks();
      expect(r.devices, hasLength(1));
      final d = r.devices.single;
      expect(d.id, 'abc');
      expect(d.name, 'Kitchen');
      expect(d.kind, CastDeviceKind.cast);
      expect(d.manual, isFalse);
      expect(d.group, isNull);
      expect(
        r.discovery.locationOf('abc').toString(),
        'cast://192.168.1.20:8009',
      );
      expect(r.discovery.locationOf('nope'), isNull);
    });
  });

  test('a missing fn falls back to the service name', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found('Living-room', txt: {'id': 'x'});
      async.flushMicrotasks();
      expect(r.devices.single.name, 'Living-room');
    });
  });

  test('a Google Home group (non-8009 port) is a plain device', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found(
        'Everywhere',
        port: 32187,
        txt: {'id': 'grp', 'fn': 'Everywhere', 'md': 'Google Cast Group'},
      );
      async.flushMicrotasks();
      expect(r.devices.single.group, isNull);
      expect(r.devices.single.kind, CastDeviceKind.cast);
      expect(r.discovery.isGroup('grp'), isTrue);
      expect(r.discovery.isGroup('other'), isFalse);
      expect(
        r.discovery.locationOf('grp').toString(),
        'cast://192.168.1.20:32187',
      );
    });
  });

  test('one id from two names or interfaces is one device, latest address '
      'wins', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found('Kitchen-abc');
      r.io.found('Kitchen-abc-2', host: '192.168.1.99', port: 8010);
      async.flushMicrotasks();
      expect(r.devices, hasLength(1));
      expect(
        r.discovery.locationOf('abc').toString(),
        'cast://192.168.1.99:8010',
      );
      // One name going away does not remove a device another still announces.
      r.io.lost('Kitchen-abc');
      async.flushMicrotasks();
      expect(r.devices, hasLength(1));
      r.io.lost('Kitchen-abc-2');
      async.flushMicrotasks();
      expect(r.devices, isEmpty);
      expect(r.discovery.locationOf('abc'), isNull);
    });
  });

  test('lost removes the device and emits', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found('Kitchen-abc');
      async.flushMicrotasks();
      final emitted = r.states.length;
      r.io.lost('Kitchen-abc');
      async.flushMicrotasks();
      expect(r.devices, isEmpty);
      expect(r.states.length, greaterThan(emitted));
    });
  });

  test('stop keeps the list; a restart drops what is not re-found within '
      '4 s, and no timer outlives dispose', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found('A', txt: {'id': 'a', 'fn': 'A'});
      r.io.found('B', host: '192.168.1.21', txt: {'id': 'b', 'fn': 'B'});
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 10));
      unawaited(r.discovery.stop());
      async.flushMicrotasks();
      expect(r.devices, hasLength(2));
      expect(r.io.cancels, 1);

      unawaited(r.discovery.start());
      async.flushMicrotasks();
      expect(r.io.browses, 2);
      expect(r.discovery.state.scanning, isTrue);
      r.io.found('A', txt: {'id': 'a', 'fn': 'A'}); // re-found
      async.elapse(const Duration(seconds: 3));
      expect(r.devices, hasLength(2));
      async.elapse(_s + const Duration(milliseconds: 100));
      expect(r.devices.map((d) => d.id), ['a']);
      expect(r.discovery.state.scanning, isFalse);

      unawaited(r.discovery.stop());
      unawaited(r.discovery.start());
      async.flushMicrotasks();
      expect(async.pendingTimers, isNotEmpty);
      r.discovery.dispose();
      async.flushMicrotasks();
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('stop cancels the expiry timer', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found('A', txt: {'id': 'a', 'fn': 'A'});
      async.flushMicrotasks();
      unawaited(r.discovery.stop());
      unawaited(r.discovery.start());
      async.flushMicrotasks();
      unawaited(r.discovery.stop());
      async.elapse(const Duration(seconds: 10));
      expect(r.devices, hasLength(1)); // never expired while stopped
    });
  });

  test('start twice is one browse and no duplicates', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found('Kitchen-abc');
      async.flushMicrotasks();
      unawaited(r.discovery.start());
      async.flushMicrotasks();
      expect(r.io.browses, 1);
      expect(r.devices, hasLength(1));
    });
  });

  test('no TXT id, an IPv6-only host, an unresolvable .local name and a '
      'public address are dropped', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found('noid', txt: {'fn': 'No id'});
      r.io.found('v6', host: 'fe80::1', txt: {'id': 'v6'});
      r.io.found('gone', host: 'gone.local', txt: {'id': 'gone'});
      r.io.found('pub', host: '8.8.8.8', txt: {'id': 'pub'});
      r.lookups['v6only.local'] = [InternetAddress('fe80::2')];
      r.io.found('v6named', host: 'v6only.local', txt: {'id': 'v6n'});
      async.flushMicrotasks();
      expect(r.devices, isEmpty);
      // A resolvable name is kept, at its IPv4 address.
      r.lookups['tv.local'] = [InternetAddress('192.168.1.30')];
      r.io.found('tv', host: 'tv.local', txt: {'id': 'tv'});
      async.flushMicrotasks();
      expect(
        r.discovery.locationOf('tv').toString(),
        'cast://192.168.1.30:8009',
      );
    });
  });

  test('a browse error leaves an empty list and no block', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.events.addError(StateError('no avahi'));
      async.flushMicrotasks();
      expect(r.devices, isEmpty);
      expect(r.discovery.state.block, CastDiscoveryBlock.none);

      final thrower = Rig();
      thrower.io.throwOnBrowse = StateError('permission');
      unawaited(thrower.discovery.start());
      async.flushMicrotasks();
      expect(thrower.devices, isEmpty);
      expect(thrower.discovery.state.block, CastDiscoveryBlock.none);
      // A later start tries again.
      thrower.io.throwOnBrowse = null;
      unawaited(thrower.discovery.start());
      async.flushMicrotasks();
      expect(thrower.io.browses, 2);
    });
  });

  test('a manual probe of a stale mDNS device inside the restart window keeps '
      'it', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found('Kitchen-abc');
      async.flushMicrotasks();
      unawaited(r.discovery.stop());
      unawaited(r.discovery.start());
      async.flushMicrotasks();
      r.discovery.probe('192.168.1.20:8009');
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 5));
      expect(r.devices.map((d) => d.id), ['abc']);
      expect(r.devices.single.manual, isTrue);
    });
  });

  test('a browse error after a restart clears the devices not re-found', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found('Kitchen-abc');
      async.flushMicrotasks();
      unawaited(r.discovery.stop());
      unawaited(r.discovery.start());
      async.flushMicrotasks();
      r.io.events.addError(StateError('no avahi'));
      async.flushMicrotasks();
      expect(r.devices, isEmpty);
    });
  });

  test('loopback and link-local mDNS finds are dropped unless the loopback '
      'flag is set', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found('lo', host: '127.0.0.1', txt: {'id': 'lo'});
      r.io.found('ll', host: '169.254.3.4', txt: {'id': 'll'});
      r.io.found('lan', host: '192.168.1.9', txt: {'id': 'lan'});
      async.flushMicrotasks();
      expect(r.devices.map((d) => d.id), ['lan']);

      final clone = Rig(allowLoopback: true)..start(async);
      clone.io.found('lo', host: '127.0.0.1', txt: {'id': 'lo'});
      clone.io.found('ll', host: '169.254.3.4', txt: {'id': 'll'});
      async.flushMicrotasks();
      expect(clone.devices.map((d) => d.id), ['lo', 'll']);
    });
  });

  test('a lost during the name lookup wins', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.lookups['tv.local'] = [InternetAddress('192.168.1.30')];
      r.lookupGate = Completer<void>();
      r.io.found('tv', host: 'tv.local', txt: {'id': 'tv'});
      async.flushMicrotasks();
      r.io.lost('tv');
      async.flushMicrotasks();
      r.lookupGate!.complete();
      async.flushMicrotasks();
      expect(r.devices, isEmpty);
    });
  });

  test('an empty id and ports outside 1-65535 are dropped, the edges kept', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.io.found('e', txt: {'id': ''});
      r.io.found('p0', port: 0, txt: {'id': 'p0'});
      r.io.found('p65536', port: 65536, txt: {'id': 'p65536'});
      r.io.found('p1', port: 1, txt: {'id': 'p1'});
      r.io.found('p65535', port: 65535, txt: {'id': 'p65535'});
      async.flushMicrotasks();
      expect(r.devices.map((d) => d.id), ['p1', 'p65535']);
    });
  });

  test('a manual device stays when its mDNS name is lost', () {
    fakeAsync((async) {
      final r = Rig()..start(async);
      r.discovery.probe('192.168.1.20');
      async.flushMicrotasks();
      r.io.found('Kitchen-abc');
      async.flushMicrotasks();
      r.io.lost('Kitchen-abc');
      async.flushMicrotasks();
      expect(r.devices.map((d) => d.id), ['abc']);
    });
  });

  group('probe', () {
    test('host:8009 answering RECEIVER_STATUS is a manual Cast device', () {
      fakeAsync((async) {
        final r = Rig();
        ManualDeviceResult? result;
        r.discovery.probe('192.168.1.50').then((v) => result = v);
        async.flushMicrotasks();
        expect(result, ManualDeviceResult.ok);
        expect(r.dials, ['192.168.1.50:8009']);
        final d = r.devices.single;
        expect(d.id, 'cast:192.168.1.50:8009');
        expect(d.name, '192.168.1.50');
        expect(d.manual, isTrue);
        expect(d.kind, CastDeviceKind.cast);
        expect(
          r.discovery.locationOf(d.id).toString(),
          'cast://192.168.1.50:8009',
        );
        expect(r.channel.closes, 1);
        final types = [for (final m in r.channel.sent) m.json?['type']];
        expect(types, ['CONNECT', 'GET_STATUS']);
      });
    });

    test('a port that is not a Cast receiver is notARenderer within 3 s', () {
      fakeAsync((async) {
        final silent = ProbeChannel(silent: true);
        final r = Rig(dial: (_, _) async => silent);
        ManualDeviceResult? result;
        r.discovery.probe('192.168.1.50:9999').then((v) => result = v);
        async.elapse(const Duration(seconds: 2));
        expect(result, isNull);
        async.elapse(_s + const Duration(milliseconds: 100));
        expect(result, ManualDeviceResult.notARenderer);
        expect(silent.closes, 1);
        expect(r.devices, isEmpty);
      });
    });

    test('a dial that hangs is unreachable at 3 s and its late socket is '
        'closed', () {
      fakeAsync((async) {
        final late = Completer<CastChannel>();
        final r = Rig(dial: (_, _) => late.future);
        ManualDeviceResult? result;
        r.discovery.probe('192.168.1.50').then((v) => result = v);
        async.elapse(const Duration(seconds: 3, milliseconds: 100));
        expect(result, ManualDeviceResult.unreachable);
        final c = ProbeChannel();
        late.complete(c);
        async.flushMicrotasks();
        expect(c.closes, 1);
      });
    });

    test('a refused connection is unreachable', () {
      fakeAsync((async) {
        final r = Rig(dial: (_, _) => Future.error(const SocketException('x')));
        ManualDeviceResult? result;
        r.discovery.probe('192.168.1.50').then((v) => result = v);
        async.flushMicrotasks();
        expect(result, ManualDeviceResult.unreachable);
      });
    });

    test('a non-TLS port that answers TCP is notARenderer', () {
      fakeAsync((async) {
        final r = Rig(
          dial: (_, _) => Future.error(HandshakeException('not TLS')),
        );
        ManualDeviceResult? result;
        r.discovery.probe('192.168.1.50').then((v) => result = v);
        async.flushMicrotasks();
        expect(result, ManualDeviceResult.notARenderer);
      });
    });

    test('a real port that accepts TCP and never answers is notARenderer, a '
        'closed port is unreachable', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final held = <Socket>[];
      server.listen(held.add);
      final discovery = CastDiscovery(io: FakeMdns(), allowLoopback: true);
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final closedPort = closed.port;
      await closed.close();
      try {
        expect(
          await discovery.probe('127.0.0.1:${server.port}'),
          ManualDeviceResult.notARenderer,
        );
        expect(
          await discovery.probe('127.0.0.1:$closedPort'),
          ManualDeviceResult.unreachable,
        );
      } finally {
        for (final s in held) {
          s.destroy();
        }
        await server.close();
      }
    });

    test('a public address is notLocal and nothing is dialled', () {
      fakeAsync((async) {
        final r = Rig();
        ManualDeviceResult? result;
        r.discovery.probe('8.8.8.8').then((v) => result = v);
        async.flushMicrotasks();
        expect(result, ManualDeviceResult.notLocal);
        expect(r.dials, isEmpty);
      });
    });

    test('loopback and link-local are notLocal unless the loopback flag is '
        'set', () {
      fakeAsync((async) {
        final r = Rig();
        final results = <ManualDeviceResult>[];
        r.discovery.probe('127.0.0.1:8009').then(results.add);
        r.discovery.probe('169.254.3.4').then(results.add);
        async.flushMicrotasks();
        expect(results, [
          ManualDeviceResult.notLocal,
          ManualDeviceResult.notLocal,
        ]);
        expect(r.dials, isEmpty);

        final clone = Rig(allowLoopback: true);
        clone.discovery.probe('127.0.0.1:8009');
        async.flushMicrotasks();
        expect(clone.dials, isNotEmpty);
      });
    });

    test('garbage input is invalidAddress', () {
      fakeAsync((async) {
        final r = Rig();
        final results = <ManualDeviceResult>[];
        for (final input in [
          '',
          'a b',
          '1.2.3.4:x',
          '1.2.3.4:0',
          '[::1]:8009',
        ]) {
          r.discovery.probe(input).then(results.add);
        }
        async.flushMicrotasks();
        expect(results, everyElement(ManualDeviceResult.invalidAddress));
        expect(r.dials, isEmpty);
      });
    });

    test('an mDNS find at the same address replaces the manual device, '
        'keeping the manual flag', () {
      fakeAsync((async) {
        final r = Rig()..start(async);
        r.discovery.probe('192.168.1.20');
        async.flushMicrotasks();
        expect(r.devices.single.id, 'cast:192.168.1.20:8009');
        r.io.found('Kitchen-abc');
        async.flushMicrotasks();
        expect(r.devices, hasLength(1));
        expect(r.devices.single.id, 'abc');
        expect(r.devices.single.manual, isTrue);
        expect(r.discovery.locationOf('cast:192.168.1.20:8009'), isNull);
        // And a probe of an address mDNS already found adds no second entry.
        r.discovery.probe('192.168.1.20');
        async.flushMicrotasks();
        expect(r.devices, hasLength(1));
      });
    });

    test('a trailing space is trimmed before validation', () {
      fakeAsync((async) {
        final r = Rig();
        ManualDeviceResult? result;
        r.discovery.probe('192.168.1.20 ').then((v) => result = v);
        async.flushMicrotasks();
        expect(result, ManualDeviceResult.ok);
      });
    });

    test('ports 1 and 65535 pass, 65536 is invalid', () {
      fakeAsync((async) {
        final r = Rig();
        final results = <String, ManualDeviceResult>{};
        for (final input in [
          '192.168.1.20:1',
          '192.168.1.21:65535',
          '192.168.1.22:65536',
        ]) {
          r.discovery.probe(input).then((v) => results[input] = v);
        }
        async.flushMicrotasks();
        expect(results, {
          '192.168.1.20:1': ManualDeviceResult.ok,
          '192.168.1.21:65535': ManualDeviceResult.ok,
          '192.168.1.22:65536': ManualDeviceResult.invalidAddress,
        });
      });
    });

    test('a name that never resolves is unreachable at the 2 s lookup cap', () {
      fakeAsync((async) {
        final r = Rig()..lookupGate = Completer<void>();
        ManualDeviceResult? result;
        r.discovery.probe('hung.local').then((v) => result = v);
        async.elapse(const Duration(milliseconds: 1900));
        expect(result, isNull);
        async.elapse(const Duration(milliseconds: 200));
        expect(result, ManualDeviceResult.unreachable);
      });
    });

    test('a RECEIVER_STATUS without a status is not a receiver', () {
      fakeAsync((async) {
        final r = Rig(dial: (_, _) async => ProbeChannel(noStatus: true));
        ManualDeviceResult? result;
        r.discovery.probe('192.168.1.20').then((v) => result = v);
        async.elapse(const Duration(seconds: 4));
        expect(result, ManualDeviceResult.notARenderer);
      });
    });

    test('forget removes a device and its location', () {
      fakeAsync((async) {
        final r = Rig();
        r.discovery.probe('192.168.1.20');
        async.flushMicrotasks();
        r.discovery.forget('cast:192.168.1.20:8009');
        expect(r.devices, isEmpty);
        expect(r.discovery.locationOf('cast:192.168.1.20:8009'), isNull);
      });
    });

    test('a manual device survives a restart expiry', () {
      fakeAsync((async) {
        final r = Rig();
        r.discovery.probe('192.168.1.50');
        async.flushMicrotasks();
        unawaited(r.discovery.start());
        async.elapse(const Duration(seconds: 5));
        expect(r.devices, hasLength(1));
        r.discovery.dispose();
      });
    });
  });
}
