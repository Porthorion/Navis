import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/upnp/ssdp_io.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_discovery.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/settings/data/battery_optimization_service.dart';
import 'package:upnp_client/upnp_client.dart' show UPnPException;

import 'sonos_test_support.dart';

class FakeSsdpIo implements SsdpIo {
  /// One entry per scan; the last one repeats.
  List<List<FoundRenderer>> scans = [[]];
  int searches = 0;
  Object? searchError;
  Object? bindError;
  final notify = StreamController<SsdpNotify>.broadcast();
  Future<Uri?> Function()? unicastBehavior;
  Object? unicastError;
  final unicastCalls = <(InternetAddress, int)>[];
  final fetched = <Uri>[];
  Map<String, FoundRenderer?> descriptions = {};

  /// Description fetches that throw, by location.
  Map<String, Object> descriptionErrors = {};

  /// `GetZoneGroupState` answers by speaker UDN: a payload or an error.
  Map<String, Object> zgs = {};
  final zgsCalls = <String>[];
  Object? fetchError;
  Map<String, List<InternetAddress>> dns = {};
  Future<List<FoundRenderer>> Function()? searchHook;
  Completer<void>? listenGate; // holds the first listenNotify call
  final staleNotify = StreamController<SsdpNotify>.broadcast();
  int listens = 0;
  Completer<void>? fetchGate;
  final fetchPins = <InternetAddress?>[];
  Duration? fetchDelay;
  int _fetchesNow = 0;
  int maxFetchesAtOnce = 0;
  final zgsLocations = <Uri>[];

  @override
  Future<List<FoundRenderer>> search(Duration timeout) async {
    final i = searches++;
    if (searchHook != null) return searchHook!();
    if (searchError != null) {
      Error.throwWithStackTrace(searchError!, StackTrace.current);
    }
    return scans[i < scans.length ? i : scans.length - 1];
  }

  @override
  Future<Stream<SsdpNotify>> listenNotify() async {
    listens++;
    if (listenGate != null && listens == 1) {
      await listenGate!.future;
      return staleNotify.stream;
    }
    if (bindError != null) {
      Error.throwWithStackTrace(bindError!, StackTrace.current);
    }
    return notify.stream;
  }

  @override
  Future<Uri?> unicastSearch(
    InternetAddress target,
    int port,
    Duration timeout,
  ) async {
    unicastCalls.add((target, port));
    if (unicastError != null) return Future.error(unicastError!);
    return unicastBehavior?.call() ?? Completer<Uri?>().future;
  }

  @override
  Future<List<InternetAddress>> resolve(String host) async =>
      dns[host] ?? (throw const SocketException('no host'));

  @override
  Future<FoundRenderer?> fetchRenderer(
    Uri location, {
    InternetAddress? pinTo,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    fetched.add(location);
    fetchPins.add(pinTo);
    maxFetchesAtOnce = max(maxFetchesAtOnce, ++_fetchesNow);
    try {
      await fetchGate?.future;
      if (fetchDelay != null) await Future<void>.delayed(fetchDelay!);
    } finally {
      _fetchesNow--;
    }
    final failure = descriptionErrors[location.toString()];
    if (failure != null) throw failure;
    if (fetchError != null) {
      Error.throwWithStackTrace(fetchError!, StackTrace.current);
    }
    return descriptions[location.toString()];
  }

  @override
  Future<String> zoneGroupState(
    FoundRenderer renderer, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    zgsCalls.add(renderer.udn);
    zgsLocations.add(renderer.location);
    final answer = zgs[renderer.udn];
    if (answer is String) return answer;
    throw answer ?? StateError('no topology scripted');
  }
}

FoundRenderer tv(String udn, {String ip = '192.168.1.20', String? name}) =>
    FoundRenderer(
      udn: udn,
      name: name ?? 'TV $udn',
      location: Uri.parse('http://$ip:49152/desc.xml'),
    );

SsdpNotify notifyOf(
  String nts,
  String udn, {
  String ip = '192.168.1.20',
  String path = 'desc.xml',
  String? sourceIp,
  String nt = 'urn:schemas-upnp-org:device:MediaRenderer:1',
}) => SsdpNotify(
  nt: nt,
  nts: nts,
  udn: udn,
  location: Uri.parse('http://$ip:49152/$path'),
  source: InternetAddress(sourceIp ?? ip),
);

Future<List<ConnectivityResult>> wifi() async => [ConnectivityResult.wifi];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeSsdpIo io;
  late List<String> locks;

  setUp(() {
    io = FakeSsdpIo();
    locks = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(powerChannel, (call) async {
          locks.add(call.method);
          return true;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(powerChannel, null),
    );
  });

  UpnpDiscovery build({
    Future<List<ConnectivityResult>> Function()? connectivity,
    bool loopback = false,
  }) => UpnpDiscovery(
    io: io,
    connectivity: connectivity ?? wifi,
    lock: MulticastLock(isAndroid: true),
    allowLoopbackSonos: loopback,
    now: () => DateTime.utc(2026, 12, 6),
  );

  void run(
    void Function(FakeAsync async, UpnpDiscovery d) body, {
    bool loopback = false,
  }) {
    fakeAsync((async) {
      final d = build(loopback: loopback);
      body(async, d);
      d.dispose();
      async.flushMicrotasks();
    });
  }

  test('three answers for one UDN make one device', () {
    io.scans = [
      [tv('uuid:a'), tv('uuid:a'), tv('uuid:a')],
    ];
    run((async, d) {
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      expect(d.state.devices.map((e) => e.id), ['uuid:a']);
      expect(d.state.scanning, isFalse);
    });
  });

  test('byebye removes the device from the list only', () {
    io.scans = [
      [tv('uuid:a'), tv('uuid:b')],
    ];
    run((async, d) {
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      io.notify.add(notifyOf('ssdp:byebye', 'uuid:a'));
      async.flushMicrotasks();
      expect(d.state.devices.map((e) => e.id), ['uuid:b']);
      expect(io.fetched, isEmpty);
    });
  });

  test('alive with a new LOCATION updates the stored location', () {
    io.scans = [
      [tv('uuid:a')],
    ];
    run((async, d) {
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      io.notify.add(notifyOf('ssdp:alive', 'uuid:a', path: 'new.xml'));
      async.flushMicrotasks();
      expect(d.locationOf('uuid:a').toString(), endsWith('/new.xml'));
      expect(d.state.devices, hasLength(1));
    });
  });

  test('alive from another host than its LOCATION is ignored', () {
    run((async, d) {
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      io.notify.add(notifyOf('ssdp:alive', 'uuid:x', sourceIp: '192.168.1.99'));
      async.flushMicrotasks();
      expect(d.state.devices, isEmpty);
      expect(io.fetched, isEmpty);
    });
  });

  test('alive from an unknown renderer fetches its description once', () {
    io.descriptions['http://192.168.1.20:49152/desc.xml'] = tv('uuid:n');
    run((async, d) {
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      io.notify.add(notifyOf('ssdp:alive', 'uuid:n'));
      async.flushMicrotasks();
      expect(d.state.devices.map((e) => e.id), ['uuid:n']);
    });
  });

  test('a rescan keeps the list; start while running does not add a timer', () {
    io.scans = [
      [tv('uuid:a')],
    ];
    run((async, d) {
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      expect(io.searches, 1);
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      expect(io.searches, 2);
      expect(d.state.devices, hasLength(1));
      // 15 s cadence: one more scan in the next period, not two.
      async.elapse(const Duration(seconds: 15));
      expect(io.searches, 3);
    });
  });

  test('a device expires after 3 missed scans, not 2', () {
    io.scans = [
      [tv('uuid:a')],
      [],
    ];
    run((async, d) {
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      async.elapse(const Duration(seconds: 15));
      async.elapse(const Duration(seconds: 15));
      expect(io.searches, 3); // two misses
      expect(d.state.devices, hasLength(1));
      async.elapse(const Duration(seconds: 15));
      expect(io.searches, 4); // third miss
      expect(d.state.devices, isEmpty);
    });
  });

  test('a failed scan does not count as a miss', () {
    io.scans = [
      [tv('uuid:a')],
    ];
    run((async, d) {
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      io.searchError = const SocketException('x');
      async.elapse(const Duration(seconds: 90));
      expect(d.state.devices, hasLength(1));
    });
  });

  test('bind failure on 1900 still searches', () {
    io.bindError = const SocketException(
      'in use',
      osError: OSError('Address already in use', 98),
    );
    io.scans = [
      [tv('uuid:a')],
    ];
    run((async, d) {
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      expect(io.searches, 1);
      expect(d.state.devices, hasLength(1));
      expect(d.state.block, CastDiscoveryBlock.none);
    });
  });

  test('no Wi-Fi or ethernet blocks with noWifi and does not scan', () {
    fakeAsync((async) {
      final d = build(connectivity: () async => [ConnectivityResult.mobile]);
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      expect(d.state.block, CastDiscoveryBlock.noWifi);
      expect(io.searches, 0);
      expect(locks, isEmpty);
      d.dispose();
    });
  });

  test('ethernet counts as a local network', () {
    fakeAsync((async) {
      final d = build(connectivity: () async => [ConnectivityResult.ethernet]);
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      expect(io.searches, 1);
      d.dispose();
    });
  });

  test('multicast lock is held only while discovering, once', () {
    run((async, d) {
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      expect(locks, ['acquireMulticastLock']);
      unawaited(d.stop());
      async.flushMicrotasks();
      expect(locks, ['acquireMulticastLock', 'releaseMulticastLock']);
      unawaited(d.stop());
      async.flushMicrotasks();
      expect(locks, hasLength(2));
    });
  });

  test('stop ends scanning and ignores a scan still in flight', () {
    io.scans = [
      [tv('uuid:a')],
    ];
    run((async, d) {
      unawaited(d.start());
      unawaited(d.stop());
      async.elapse(const Duration(seconds: 40));
      expect(d.state.devices, isEmpty);
      expect(io.searches, lessThanOrEqualTo(1));
      expect(d.state.scanning, isFalse);
    });
  });

  group('review round 1', () {
    test('start survives a throwing connectivity check and can retry', () {
      var calls = 0;
      fakeAsync((async) {
        final d = build(
          connectivity: () async {
            if (calls++ == 0) throw StateError('plugin');
            return [ConnectivityResult.wifi];
          },
        );
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        expect(io.searches, 0);
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        expect(io.searches, 1);
        async.elapse(const Duration(seconds: 15)); // the timer is armed
        expect(io.searches, 2);
        expect(locks, ['acquireMulticastLock']);
        d.dispose();
      });
    });

    test('a hung search times out and later scans still run', () {
      io.searchHook = () => Completer<List<FoundRenderer>>().future;
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        expect(d.state.scanning, isTrue);
        async.elapse(const Duration(seconds: 8));
        expect(d.state.scanning, isFalse);
        io
          ..searchHook = null
          ..scans = [
            [tv('uuid:a')],
          ];
        async.elapse(const Duration(seconds: 15));
        expect(d.state.devices.map((e) => e.id), ['uuid:a']);
      });
    });

    test('a hung scan is a failed scan, not a miss', () {
      io.scans = [
        [tv('uuid:a')],
      ];
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        io.searchHook = () => Completer<List<FoundRenderer>>().future;
        async.elapse(const Duration(seconds: 120));
        expect(d.state.devices, hasLength(1));
      });
    });

    test('start, stop, start leaves one notify subscription', () {
      io.listenGate = Completer<void>();
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        unawaited(d.stop());
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        expect(io.notify.hasListener, isTrue);
        io.listenGate!.complete();
        async.elapse(const Duration(seconds: 1));
        expect(io.staleNotify.hasListener, isFalse);
        expect(io.notify.hasListener, isTrue);
      });
    });

    test(
      'a second start while connectivity is pending does not scan early',
      () {
        fakeAsync((async) {
          final gate = Completer<List<ConnectivityResult>>();
          final d = build(connectivity: () => gate.future);
          unawaited(d.start());
          unawaited(d.start());
          async.elapse(const Duration(seconds: 1));
          expect(io.searches, 0);
          gate.complete([ConnectivityResult.mobile]);
          async.elapse(const Duration(seconds: 1));
          expect(io.searches, 0);
          expect(d.state.block, CastDiscoveryBlock.noWifi);
          d.dispose();
        });
      },
    );

    test('search results with a non-local LOCATION are dropped', () {
      io.scans = [
        [tv('uuid:ok'), tv('uuid:evil', ip: '8.8.8.8')],
      ];
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        expect(d.state.devices.map((e) => e.id), ['uuid:ok']);
      });
    });

    test('byebye from another host than the stored one is ignored', () {
      io.scans = [
        [tv('uuid:a')],
      ];
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        io.notify.add(
          notifyOf('ssdp:byebye', 'uuid:a', sourceIp: '192.168.1.99'),
        );
        async.flushMicrotasks();
        expect(d.state.devices, hasLength(1));
      });
    });

    test('byebye never removes a manual device', () {
      const url = 'http://192.168.1.5:49152/desc.xml';
      io.descriptions[url] = tv('uuid:m', ip: '192.168.1.5');
      run((async, d) {
        unawaited(d.addManual(url));
        async.flushMicrotasks();
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        io.notify.add(notifyOf('ssdp:byebye', 'uuid:m', ip: '192.168.1.5'));
        async.flushMicrotasks();
        expect(d.state.devices.map((e) => e.id), ['uuid:m']);
      });
    });

    test('alive from another host never repoints a manual device', () {
      const url = 'http://192.168.1.5:49152/desc.xml';
      io.descriptions[url] = tv('uuid:m', ip: '192.168.1.5');
      io.descriptions['http://192.168.1.30:49152/desc.xml'] = tv(
        'uuid:m',
        ip: '192.168.1.30',
      );
      run((async, d) {
        unawaited(d.addManual(url));
        async.flushMicrotasks();
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        io.notify.add(notifyOf('ssdp:alive', 'uuid:m', ip: '192.168.1.30'));
        async.flushMicrotasks();
        expect(d.locationOf('uuid:m')?.host, '192.168.1.5');
      });
    });

    test('alive from a new host re-fetches and moves only the same UDN', () {
      io.scans = [
        [tv('uuid:a')],
      ];
      io.descriptions['http://192.168.1.30:49152/desc.xml'] = tv(
        'uuid:a',
        ip: '192.168.1.30',
      );
      io.descriptions['http://192.168.1.31:49152/desc.xml'] = tv(
        'uuid:other',
        ip: '192.168.1.31',
      );
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        io.notify.add(notifyOf('ssdp:alive', 'uuid:a', ip: '192.168.1.31'));
        async.flushMicrotasks();
        expect(d.locationOf('uuid:a')?.host, '192.168.1.20');
        io.notify.add(notifyOf('ssdp:alive', 'uuid:a', ip: '192.168.1.30'));
        async.flushMicrotasks();
        expect(d.locationOf('uuid:a')?.host, '192.168.1.30');
        expect(d.state.devices, hasLength(1));
      });
    });

    test('alive that is not a MediaRenderer announcement is ignored', () {
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        io.notify.add(notifyOf('ssdp:alive', 'uuid:x', nt: 'upnp:rootdevice'));
        async.flushMicrotasks();
        expect(io.fetched, isEmpty);
      });
    });

    test('parallel alives for one UDN fetch once; failures are remembered', () {
      io.fetchGate = Completer<void>();
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        for (var i = 0; i < 3; i++) {
          io.notify.add(notifyOf('ssdp:alive', 'uuid:n'));
        }
        async.flushMicrotasks();
        expect(io.fetched, hasLength(1));
        io.fetchGate!.complete(); // description is not a renderer (null)
        async.flushMicrotasks();
        io.notify.add(notifyOf('ssdp:alive', 'uuid:n'));
        async.flushMicrotasks();
        expect(io.fetched, hasLength(1));
      });
    });

    test('description fetches from unknown UDNs are capped at 4', () {
      io.fetchGate = Completer<void>();
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        for (var i = 0; i < 8; i++) {
          io.notify.add(
            notifyOf('ssdp:alive', 'uuid:n$i', ip: '192.168.1.${40 + i}'),
          );
        }
        async.flushMicrotasks();
        expect(io.fetched, hasLength(4));
        io.fetchGate!.complete();
        async.flushMicrotasks();
      });
    });

    test('a manual hostname with any public address is notLocal', () {
      io.dns['mixed.lan'] = [
        InternetAddress('192.168.1.7'),
        InternetAddress('93.184.216.34'),
      ];
      run((async, d) {
        var out = ManualDeviceResult.ok;
        unawaited(d.addManual('mixed.lan').then((r) => out = r));
        async.flushMicrotasks();
        expect(out, ManualDeviceResult.notLocal);
        expect(io.unicastCalls, isEmpty);
      });
    });

    test('the description is fetched from the vetted address', () {
      io.dns['tv.lan'] = [InternetAddress('192.168.1.7')];
      io.unicastBehavior = () async => Uri.parse('http://tv.lan:49152/d.xml');
      io.descriptions['http://tv.lan:49152/d.xml'] = tv(
        'uuid:h',
        ip: '192.168.1.7',
      );
      run((async, d) {
        var out = ManualDeviceResult.invalidAddress;
        unawaited(d.addManual('tv.lan').then((r) => out = r));
        async.flushMicrotasks();
        expect(out, ManualDeviceResult.ok);
        expect(io.fetchPins.single?.address, '192.168.1.7');
      });
    });

    test('a subnet-broadcast-looking address is invalid for manual add', () {
      run((async, d) {
        var out = ManualDeviceResult.ok;
        unawaited(d.addManual('192.168.1.255').then((r) => out = r));
        async.flushMicrotasks();
        expect(out, ManualDeviceResult.invalidAddress);
        expect(io.unicastCalls, isEmpty);
      });
    });
  });

  group('Sonos', () {
    const a = 'RINCON_A01400';
    const b = 'RINCON_B01400';
    const c = 'RINCON_C01400';
    String loc(String ip) => 'http://$ip:1400/xml/device_description.xml';
    FoundRenderer room(String rincon, String ip, [String name = 'Room']) =>
        sonosFound(rincon, ip, room: name);

    /// One household: a + b grouped under a, c alone, an invisible sub.
    String household() => zgsPayload([
      (
        coordinator: a,
        members: [
          (a, 'Living', '192.168.1.11'),
          (b, 'Kitchen', '192.168.1.12'),
          ('RINCON_S01400', '~Sub', '192.168.1.13'),
        ],
      ),
      (coordinator: c, members: [(c, 'Office', '192.168.1.14')]),
    ]);

    void scan(
      void Function(FakeAsync async, UpnpDiscovery d) body, {
      bool loopback = false,
    }) => run((async, d) {
      unawaited(d.start());
      async.elapse(const Duration(seconds: 1));
      body(async, d);
    }, loopback: loopback);

    SsdpNotify alive(String udn, String ip, {String? from, String? url}) =>
        SsdpNotify(
          nt: 'urn:schemas-upnp-org:device:ZonePlayer:1',
          nts: 'ssdp:alive',
          udn: udn,
          location: Uri.parse(url ?? loc(ip)),
          source: InternetAddress(from ?? ip),
        );

    test('one speaker found lists every visible room with its group', () {
      io
        ..scans = [
          [room(a, '192.168.1.11', 'Living')],
        ]
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12', 'Kitchen')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14', 'Office');
      scan((async, d) {
        final devices = {for (final e in d.state.devices) e.id: e};
        expect(devices.keys, ['uuid:$a', 'uuid:$b', 'uuid:$c']);
        expect(
          devices.values.map((e) => e.kind),
          everyElement(CastDeviceKind.sonos),
        );
        expect(devices['uuid:$b']!.name, 'Kitchen');
        expect(devices['uuid:$a']!.group, devices['uuid:$b']!.group);
        expect(devices['uuid:$a']!.group!.coordinatorId, 'uuid:$a');
        expect(devices['uuid:$a']!.group!.memberIds, ['uuid:$a', 'uuid:$b']);
        expect(devices['uuid:$c']!.group!.memberIds, ['uuid:$c']);
        // Its own description was already fetched by the search.
        expect(io.fetched.map((u) => u.host), ['192.168.1.12', '192.168.1.14']);
        expect(d.locationOf('uuid:$b').toString(), loc('192.168.1.12'));
      });
    });

    test('root, renderer and server answers make one topology call', () {
      io
        ..scans = [
          [
            room(a, '192.168.1.11', 'Living'),
            room(a, '192.168.1.11', 'Living'),
            room(b, '192.168.1.12', 'Kitchen'),
          ],
        ]
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14');
      scan((async, d) {
        expect(io.zgsCalls, ['uuid:$a']);
        expect(d.state.devices, hasLength(3));
        // b was found by search: no second fetch for it.
        expect(io.fetched.map((u) => u.host), ['192.168.1.14']);
      });
    });

    test('the topology is asked once per scan', () {
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14');
      scan((async, d) {
        async.elapse(d.scanInterval);
        expect(io.zgsCalls, ['uuid:$a', 'uuid:$a']);
      });
    });

    test('manual add of one speaker lists all its rooms', () {
      io
        ..unicastBehavior = (() async => Uri.parse(loc('192.168.1.11')))
        ..descriptions[loc('192.168.1.11')] = room(a, '192.168.1.11', 'Living')
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12', 'Kitchen')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14', 'Office');
      run((async, d) {
        var out = ManualDeviceResult.invalidAddress;
        unawaited(d.addManual('192.168.1.11').then((r) => out = r));
        async.flushMicrotasks();
        expect(out, ManualDeviceResult.ok);
        expect(d.state.devices.map((e) => e.name), [
          'Living',
          'Kitchen',
          'Office',
        ]);
        // Only the speaker the user added is manual; its rooms are found
        // through it (and expire like any other when it stops listing them).
        expect(
          {for (final e in d.state.devices) e.id: e.manual},
          {'uuid:$a': true, 'uuid:$b': false, 'uuid:$c': false},
        );
      });
    });

    test('a member whose Location answers another UDN is dropped', () {
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(c, '192.168.1.12')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14');
      scan((async, d) {
        expect(d.state.devices.map((e) => e.id), ['uuid:$a', 'uuid:$c']);
        expect(d.state.devices.first.group!.memberIds, ['uuid:$a']);
      });
    });

    test(
      'a member with a public, hostname or IPv6 Location is never fetched',
      () {
        io
          ..scans = [
            [room(a, '192.168.1.11')],
          ]
          ..zgs['uuid:$a'] = zgsPayload([
            (
              coordinator: a,
              members: [
                (a, 'Living', '192.168.1.11'),
                (b, 'Public', '8.8.8.8'),
                (c, 'Host', 'sonos.example.com'),
                ('RINCON_D01400', 'V6', '[fe80::1]'),
              ],
            ),
          ]);
        scan((async, d) {
          expect(io.fetched, isEmpty);
          expect(d.state.devices.map((e) => e.id), ['uuid:$a']);
        });
      },
    );

    test('501 or any topology failure keeps the speaker as a single room', () {
      io
        ..scans = [
          [room(a, '192.168.1.11', 'Living')],
        ]
        ..zgs['uuid:$a'] = UPnPException(errorCode: 501);
      scan((async, d) {
        final only = d.state.devices.single;
        expect(only.id, 'uuid:$a');
        expect(only.kind, CastDeviceKind.sonos);
        expect(only.group, isNull);
        expect(only.issue, isNull);
      });
    });

    test('a malformed topology keeps the speaker as a single room', () {
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = '<nothing/>';
      scan((async, d) => expect(d.state.devices.single.group, isNull));
    });

    test('two households stay apart', () {
      io
        ..scans = [
          [room(a, '192.168.1.11'), room('RINCON_X01400', '192.168.1.21')],
        ]
        ..zgs['uuid:$a'] = zgsPayload([
          (coordinator: a, members: [(a, 'Mine', '192.168.1.11')]),
        ])
        ..zgs['uuid:RINCON_X01400'] = zgsPayload([
          (
            coordinator: 'RINCON_X01400',
            members: [('RINCON_X01400', 'Theirs', '192.168.1.21')],
          ),
        ]);
      scan((async, d) {
        expect(io.zgsCalls, ['uuid:$a', 'uuid:RINCON_X01400']);
        final groups = d.state.devices.map((e) => e.group!.memberIds).toList();
        expect(groups, [
          ['uuid:$a'],
          ['uuid:RINCON_X01400'],
        ]);
      });
    });

    test('a member description 403 lists the room with upnpDisabled', () {
      io
        ..scans = [
          [room(a, '192.168.1.11', 'Living')],
        ]
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14')
        ..descriptionErrors[loc('192.168.1.12')] =
            DescriptionForbiddenException(Uri.parse(loc('192.168.1.12')));
      scan((async, d) {
        final k = d.state.devices.singleWhere((e) => e.id == 'uuid:$b');
        expect(k.issue, CastDeviceIssue.upnpDisabled);
        expect(k.kind, CastDeviceKind.sonos);
        expect(k.name, 'Kitchen');
        expect(
          d.state.devices.where((e) => e.id != 'uuid:$b').map((e) => e.issue),
          everyElement(isNull),
        );
      });
    });

    test('NOTIFY: a renderer USN with _MR joins the root UDN', () {
      io.descriptions[loc('192.168.1.11')] = room(a, '192.168.1.11', 'Living');
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        io.notify.add(
          SsdpNotify(
            nt: 'urn:schemas-upnp-org:device:MediaRenderer:1',
            nts: 'ssdp:alive',
            udn: 'uuid:${a}_MR',
            location: Uri.parse(loc('192.168.1.11')),
            source: InternetAddress('192.168.1.11'),
          ),
        );
        async.flushMicrotasks();
        expect(d.state.devices.single.id, 'uuid:$a');
        expect(d.state.devices.single.kind, CastDeviceKind.sonos);
        io.notify.add(
          SsdpNotify(
            nt: 'urn:schemas-upnp-org:device:MediaRenderer:1',
            nts: 'ssdp:byebye',
            udn: 'uuid:${a}_MR',
            location: null,
            source: InternetAddress('192.168.1.11'),
          ),
        );
        async.flushMicrotasks();
        expect(d.state.devices, isEmpty);
      });
    });

    test('NOTIFY: a refresh keeps the room group', () {
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14');
      scan((async, d) {
        io.notify.add(
          SsdpNotify(
            nt: 'urn:schemas-upnp-org:device:ZonePlayer:1',
            nts: 'ssdp:alive',
            udn: 'uuid:$a',
            location: Uri.parse(loc('192.168.1.11')),
            source: InternetAddress('192.168.1.11'),
          ),
        );
        async.flushMicrotasks();
        expect(
          d.state.devices.singleWhere((e) => e.id == 'uuid:$a').group,
          isNotNull,
        );
        expect(io.fetched.where((u) => u.host == '192.168.1.11'), isEmpty);
      });
    });

    test('NOTIFY: a 403 description lists the speaker as upnpDisabled', () {
      io
        ..scans = [
          [],
          [room(a, '192.168.1.11', 'Living')],
        ]
        ..descriptionErrors[loc('192.168.1.11')] =
            DescriptionForbiddenException(Uri.parse(loc('192.168.1.11')));
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        io.notify.add(
          SsdpNotify(
            nt: 'urn:schemas-upnp-org:device:MediaRenderer:1',
            nts: 'ssdp:alive',
            udn: 'uuid:${a}_MR',
            location: Uri.parse(loc('192.168.1.11')),
            source: InternetAddress('192.168.1.11'),
          ),
        );
        async.flushMicrotasks();
        final only = d.state.devices.single;
        expect(only.id, 'uuid:$a');
        expect(only.kind, CastDeviceKind.sonos);
        expect(only.issue, CastDeviceIssue.upnpDisabled);
        // Once UPnP is on again the next scan finds it and clears the issue.
        async.elapse(d.scanInterval);
        expect(d.state.devices.single.issue, isNull);
      });
    });

    test(
      'B1: a 403 NOTIFY from another host never repoints a known speaker',
      () {
        io
          ..scans = [
            [room(a, '192.168.1.11', 'Living')],
          ]
          ..zgs['uuid:$a'] = zgsPayload([
            (coordinator: a, members: [(a, 'Living', '192.168.1.11')]),
          ])
          ..descriptionErrors[loc('192.168.1.99')] =
              DescriptionForbiddenException(Uri.parse(loc('192.168.1.99')));
        scan((async, d) {
          io.notify.add(alive('uuid:$a', '192.168.1.99'));
          async.flushMicrotasks();
          expect(d.locationOf('uuid:$a').toString(), loc('192.168.1.11'));
          expect(d.state.devices.single.issue, isNull);
        });
      },
    );

    test('B1: a 403 NOTIFY lists only a Sonos-form USN over http', () {
      for (final ip in [
        '95',
        '96',
        '97',
        '98',
        '99',
      ].map((n) => '192.168.1.$n')) {
        io.descriptionErrors[loc(ip)] = DescriptionForbiddenException(
          Uri.parse(loc(ip)),
        );
      }
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        io.notify
          ..add(alive('uuid:evil', '192.168.1.99'))
          ..add(alive('uuid:RINCON_', '192.168.1.96'))
          ..add(alive('uuid:RINCON_x/../y', '192.168.1.95'))
          ..add(
            alive(
              'uuid:$a',
              '192.168.1.98',
              url: 'https://192.168.1.98:1400/xml/device_description.xml',
            ),
          );
        async.flushMicrotasks();
        expect(d.state.devices, isEmpty);
        io.notify.add(alive('uuid:$a', '192.168.1.97'));
        async.flushMicrotasks();
        expect(d.state.devices.single.id, 'uuid:$a');
      });
    });

    test('B2: a topology that does not list the asked speaker is ignored', () {
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = zgsPayload([
          (coordinator: b, members: [(b, 'Theirs', '192.168.1.12')]),
        ])
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12');
      scan((async, d) {
        expect(d.state.devices.map((e) => e.id), ['uuid:$a']);
        expect(d.state.devices.single.group, isNull);
        expect(io.fetched, isEmpty);
      });
    });

    test(
      'B2: another household named invisible does not hide that speaker',
      () {
        io
          ..scans = [
            [room(a, '192.168.1.11'), room(b, '192.168.1.12')],
          ]
          ..zgs['uuid:$a'] = zgsPayload([
            (coordinator: a, members: [(a, 'Mine', '192.168.1.11')]),
            (coordinator: b, members: [(b, '~Theirs', '192.168.1.12')]),
          ])
          ..zgs['uuid:$b'] = zgsPayload([
            (coordinator: b, members: [(b, 'Theirs', '192.168.1.12')]),
          ]);
        scan((async, d) {
          expect(io.zgsCalls, ['uuid:$a', 'uuid:$b']);
          expect(d.state.devices.map((e) => e.id), ['uuid:$a', 'uuid:$b']);
          expect(d.state.devices.last.group!.memberIds, ['uuid:$b']);
        });
      },
    );

    test('S4: member Locations must be a plain private Sonos URL', () {
      final payload = zgsPayload([
        (
          coordinator: a,
          members: [
            (a, 'Living', '192.168.1.11'),
            (b, 'Port', '192.168.1.12'),
            (c, 'Path', '192.168.1.14'),
            ('RINCON_D01400', 'User', 'u:p@192.168.1.15'),
            ('RINCON_E01400', 'Loop', '127.0.0.1'),
          ],
        ),
      ]);
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = payload
            .replaceFirst('192.168.1.12:1400', '192.168.1.12:80')
            .replaceFirst(
              '192.168.1.14:1400/xml/device',
              '192.168.1.14:1400/x',
            );
      scan((async, d) {
        expect(io.fetched, isEmpty);
        expect(d.state.devices.map((e) => e.id), ['uuid:$a']);
      });
    });

    test('S4: a loopback member is listed only with allowLoopbackSonos', () {
      const here = 'http://127.0.0.1:1400/xml/device_description.xml';
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = zgsPayload([
          (
            coordinator: a,
            members: [(a, 'Living', '192.168.1.11'), (b, 'Loop', '127.0.0.1')],
          ),
        ])
        ..descriptions[here] = room(b, '127.0.0.1', 'Loop');
      scan((async, d) {
        expect(d.state.devices.map((e) => e.id), ['uuid:$a']);
        expect(io.fetched, isEmpty);
      });
      scan((async, d) {
        expect(d.state.devices.map((e) => e.id), ['uuid:$a', 'uuid:$b']);
      }, loopback: true);
    });

    test('nit: a plain renderer with a Sonos UDN does not become Sonos', () {
      io
        ..scans = [
          [
            room(a, '192.168.1.11'),
            tv('uuid:$b', ip: '192.168.1.77', name: 'Fake'),
          ],
        ]
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12', 'Kitchen')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14');
      scan((async, d) {
        expect(d.locationOf('uuid:$b').toString(), loc('192.168.1.12'));
      });
    });

    test('S6: NOTIFY never lists an invisible member of the household', () {
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14')
        ..descriptionErrors[loc('192.168.1.13')] =
            DescriptionForbiddenException(Uri.parse(loc('192.168.1.13')));
      scan((async, d) {
        io.notify.add(alive('uuid:RINCON_S01400', '192.168.1.13'));
        async.flushMicrotasks();
        expect(
          d.state.devices.map((e) => e.id),
          isNot(contains('uuid:RINCON_S01400')),
        );
        expect(io.fetched.where((u) => u.host == '192.168.1.13'), isEmpty);
      });
    });

    test('S6: a rescan keeps invisible members hidden while it runs', () {
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14');
      scan((async, d) {
        // Hold the next scan inside its member fetches.
        io.fetchGate = Completer<void>();
        async.elapse(d.scanInterval);
        io.notify.add(alive('uuid:RINCON_S01400', '192.168.1.13'));
        async.flushMicrotasks();
        expect(io.fetched.where((u) => u.host == '192.168.1.13'), isEmpty);
        io.fetchGate!.complete();
        async.flushMicrotasks();
      });
    });

    test('S6: a failed search keeps the invisible members hidden', () {
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14');
      scan((async, d) {
        io.searchError = const SocketException('x');
        async.elapse(d.scanInterval);
        io.notify.add(alive('uuid:RINCON_S01400', '192.168.1.13'));
        async.flushMicrotasks();
        expect(io.fetched.where((u) => u.host == '192.168.1.13'), isEmpty);
      });
    });

    test('S6: a failed topology read keeps that household hidden', () {
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14');
      scan((async, d) {
        io.zgs['uuid:$a'] = StateError('501');
        async.elapse(d.scanInterval);
        io.notify.add(alive('uuid:RINCON_S01400', '192.168.1.13'));
        async.flushMicrotasks();
        expect(io.fetched.where((u) => u.host == '192.168.1.13'), isEmpty);
      });
    });

    test('S6: a sub in another group of a read household stays hidden', () {
      final split = zgsPayload([
        (coordinator: a, members: [(a, 'Living', '192.168.1.11')]),
        (
          coordinator: c,
          members: [
            (c, 'Office', '192.168.1.14'),
            ('RINCON_S01400', '~Sub', '192.168.1.13'),
          ],
        ),
      ]);
      io
        ..scans = [
          [room(c, '192.168.1.14')],
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = split
        ..zgs['uuid:$c'] = split
        ..descriptions[loc('192.168.1.11')] = room(a, '192.168.1.11')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14');
      scan((async, d) {
        async.elapse(d.scanInterval);
        io.notify.add(alive('uuid:RINCON_S01400', '192.168.1.13'));
        async.flushMicrotasks();
        expect(io.fetched.where((u) => u.host == '192.168.1.13'), isEmpty);
      });
    });

    test('S6: a member no longer invisible is listed after a rescan', () {
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12')
        ..descriptions[loc('192.168.1.13')] = room(
          'RINCON_S01400',
          '192.168.1.13',
        )
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14');
      scan((async, d) {
        // The sub is now a room of its own.
        io.zgs['uuid:$a'] = zgsPayload([
          (coordinator: a, members: [(a, 'Living', '192.168.1.11')]),
          (
            coordinator: 'RINCON_S01400',
            members: [('RINCON_S01400', 'Den', '192.168.1.13')],
          ),
        ]);
        async.elapse(d.scanInterval);
        io.notify.add(alive('uuid:RINCON_S01400', '192.168.1.13'));
        async.flushMicrotasks();
        expect(
          d.state.devices.map((e) => e.id),
          contains('uuid:RINCON_S01400'),
        );
      });
    });

    test('P1: a NOTIFY for a new UDN never rewrites another device', () {
      io
        ..scans = [
          [tv('uuid:a', ip: '192.168.1.21')],
        ]
        ..descriptions['http://192.168.1.20:49152/desc.xml'] = tv('uuid:a');
      scan((async, d) {
        io.notify.add(notifyOf('ssdp:alive', 'uuid:n'));
        async.flushMicrotasks();
        expect(d.state.devices.map((e) => e.id), ['uuid:a']);
        expect(d.locationOf('uuid:a')?.host, '192.168.1.21');
      });
    });

    test('P2: a Sonos room is never repointed to a plain renderer', () {
      io
        ..scans = [
          [room(a, '192.168.1.11')],
        ]
        ..zgs['uuid:$a'] = zgsPayload([
          (coordinator: a, members: [(a, 'Living', '192.168.1.11')]),
        ])
        ..descriptions[loc('192.168.1.30')] = tv('uuid:$a', ip: '192.168.1.30');
      scan((async, d) {
        io.notify.add(alive('uuid:$a', '192.168.1.30'));
        async.flushMicrotasks();
        expect(d.locationOf('uuid:$a').toString(), loc('192.168.1.11'));
        expect(d.state.devices.single.kind, CastDeviceKind.sonos);
      });
    });

    test(
      'S7: a host name manual add hands the vetted IP to the topology call',
      () {
        io
          ..dns['sonos.local'] = [InternetAddress('192.168.1.11')]
          ..unicastBehavior = (() async => Uri.parse(loc('sonos.local')))
          ..descriptions[loc('sonos.local')] = room(a, 'sonos.local', 'Living')
          ..zgs['uuid:$a'] = zgsPayload([
            (coordinator: a, members: [(a, 'Living', '192.168.1.11')]),
          ]);
        run((async, d) {
          var out = ManualDeviceResult.unreachable;
          unawaited(d.addManual('sonos.local').then((r) => out = r));
          async.flushMicrotasks();
          expect(out, ManualDeviceResult.ok);
          expect(io.zgsLocations.single.host, '192.168.1.11');
          expect(d.state.devices.single.group!.memberIds, ['uuid:$a']);
        });
      },
    );

    test('S8: at most four households are asked per scan', () {
      final ips = [for (var i = 31; i < 37; i++) '192.168.1.$i'];
      io.scans = [
        [for (final (i, ip) in ips.indexed) room('RINCON_H${i}01400', ip)],
      ];
      for (final (i, ip) in ips.indexed) {
        io.zgs['uuid:RINCON_H${i}01400'] = zgsPayload([
          (
            coordinator: 'RINCON_H${i}01400',
            members: [('RINCON_H${i}01400', 'R$i', ip)],
          ),
        ]);
      }
      scan((async, d) {
        expect(io.zgsCalls, hasLength(4));
        expect(d.state.devices, hasLength(6));
      });
    });

    test('S8: 32 member fetches per scan, four at a time', () {
      String members(String prefix, String subnet) => [
        for (var i = 1; i <= 20; i++)
          '<ZoneGroupMember UUID="RINCON_$prefix${i}01400" ZoneName="m$i" '
              'Location="http://$subnet.$i:1400/xml/device_description.xml"/>',
      ].join();
      String payload(String head, String ip, String prefix, String subnet) =>
          '<ZoneGroups><ZoneGroup Coordinator="$head" ID="g$prefix">'
          '<ZoneGroupMember UUID="$head" ZoneName="h" '
          'Location="http://$ip:1400/xml/device_description.xml"/>'
          '${members(prefix, subnet)}</ZoneGroup></ZoneGroups>';
      io
        ..fetchDelay = const Duration(seconds: 1)
        ..scans = [
          [room(a, '192.168.1.11'), room(b, '192.168.1.12')],
        ]
        ..zgs['uuid:$a'] = payload(a, '192.168.1.11', 'P', '192.168.2')
        ..zgs['uuid:$b'] = payload(b, '192.168.1.12', 'Q', '192.168.3');
      scan((async, d) {
        async.elapse(const Duration(seconds: 12));
        expect(io.fetched, hasLength(32));
        expect(io.maxFetchesAtOnce, lessThanOrEqualTo(4));
      });
    });

    test('S10: a manual speaker is asked again each scan', () {
      io
        ..unicastBehavior = (() async => Uri.parse(loc('192.168.1.11')))
        ..descriptions[loc('192.168.1.11')] = room(a, '192.168.1.11', 'Living')
        ..zgs['uuid:$a'] = household()
        ..descriptions[loc('192.168.1.12')] = room(b, '192.168.1.12', 'Kitchen')
        ..descriptions[loc('192.168.1.14')] = room(c, '192.168.1.14', 'Office');
      run((async, d) {
        unawaited(d.addManual('192.168.1.11'));
        async.flushMicrotasks();
        expect(io.zgsCalls, ['uuid:$a']);
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        expect(io.zgsCalls, ['uuid:$a', 'uuid:$a']);
        expect(d.state.devices, hasLength(3));
        // The speaker stops listing b and c: they leave, the manual one stays.
        io.zgs['uuid:$a'] = zgsPayload([
          (coordinator: a, members: [(a, 'Living', '192.168.1.11')]),
        ]);
        async.elapse(d.scanInterval * 3);
        expect(d.state.devices.map((e) => e.id), ['uuid:$a']);
        expect(d.state.devices.single.manual, isTrue);
      });
    });

    test('manual add: a 403 on a Sonos description is upnpDisabled', () {
      io
        ..unicastBehavior = (() async => Uri.parse(loc('192.168.1.11')))
        ..descriptionErrors[loc('192.168.1.11')] =
            DescriptionForbiddenException(Uri.parse(loc('192.168.1.11')));
      run((async, d) {
        var out = ManualDeviceResult.ok;
        unawaited(d.addManual('192.168.1.11').then((r) => out = r));
        async.flushMicrotasks();
        expect(out, ManualDeviceResult.upnpDisabled);
      });
    });

    test('manual add: a 403 elsewhere stays unreachable', () {
      io
        ..unicastBehavior = (() async =>
            Uri.parse('http://192.168.1.20:49152/desc.xml'))
        ..descriptionErrors['http://192.168.1.20:49152/desc.xml'] =
            DescriptionForbiddenException(
              Uri.parse('http://192.168.1.20:49152/desc.xml'),
            );
      run((async, d) {
        var out = ManualDeviceResult.ok;
        unawaited(d.addManual('192.168.1.20').then((r) => out = r));
        async.flushMicrotasks();
        expect(out, ManualDeviceResult.unreachable);
      });
    });
  });

  group('manual address', () {
    Future<ManualDeviceResult> add(
      FakeAsync async,
      UpnpDiscovery d,
      String text,
    ) {
      final f = d.addManual(text);
      async.flushMicrotasks();
      return f;
    }

    test('parse table: invalid input', () {
      run((async, d) {
        for (final bad in [
          '',
          '   ',
          'ftp://192.168.1.5/x',
          'http://',
          '192.168.1.5:abc',
          '192.168.1.5:0',
          '192.168.1.5:70000',
          'a b c',
          '239.255.255.250',
          '192.168.1.5:1900:1',
          '192.168.1.',
        ]) {
          var out = ManualDeviceResult.ok;
          unawaited(add(async, d, bad).then((r) => out = r));
          async.flushMicrotasks();
          expect(out, ManualDeviceResult.invalidAddress, reason: bad);
        }
        expect(io.unicastCalls, isEmpty);
        expect(io.fetched, isEmpty);
      });
    });

    test('public literal and resolved addresses are notLocal', () {
      io.dns['example.org'] = [InternetAddress('93.184.216.34')];
      run((async, d) {
        for (final pub in [
          '8.8.8.8',
          '8.8.8.8:1900',
          '[2606:4700::1111]',
          'example.org',
          'http://8.8.8.8/desc.xml',
        ]) {
          var out = ManualDeviceResult.ok;
          unawaited(add(async, d, pub).then((r) => out = r));
          async.flushMicrotasks();
          expect(out, ManualDeviceResult.notLocal, reason: pub);
        }
        expect(io.unicastCalls, isEmpty);
        expect(io.fetched, isEmpty);
      });
    });

    test('private ranges are local', () {
      for (final ip in [
        '10.1.2.3',
        '172.16.0.1',
        '172.31.255.1',
        '192.168.0.9',
        '169.254.3.4',
        '127.0.0.1',
        '100.64.0.5',
        'fe80::1',
        'fd12::1',
        '::1',
      ]) {
        expect(isLocalAddress(InternetAddress(ip)), isTrue, reason: ip);
      }
      for (final ip in [
        '172.32.0.1',
        '11.0.0.1',
        '100.128.0.1',
        '2001:db8::1',
      ]) {
        expect(isLocalAddress(InternetAddress(ip)), isFalse, reason: ip);
      }
    });

    test('unicast reply -> LOCATION -> description -> ok and manual', () {
      io.unicastBehavior = () async =>
          Uri.parse('http://192.168.1.5:49152/desc.xml');
      io.descriptions['http://192.168.1.5:49152/desc.xml'] = tv(
        'uuid:m',
        ip: '192.168.1.5',
        name: 'Living room',
      );
      run((async, d) {
        var out = ManualDeviceResult.invalidAddress;
        unawaited(add(async, d, '192.168.1.5').then((r) => out = r));
        async.flushMicrotasks();
        expect(out, ManualDeviceResult.ok);
        expect(io.unicastCalls.single.$1.address, '192.168.1.5');
        expect(io.unicastCalls.single.$2, 1900);
        final device = d.state.devices.single;
        expect(device.id, 'uuid:m');
        expect(device.name, 'Living room');
        expect(device.manual, isTrue);
        expect(device.kind, CastDeviceKind.upnp);
        expect(d.locationOf('uuid:m'), isNotNull);
      });
    });

    test('host:port sends the M-SEARCH to that port', () {
      io.unicastBehavior = () async => null;
      run((async, d) {
        unawaited(add(async, d, '192.168.1.5:11900'));
        expect(io.unicastCalls.single.$2, 11900);
      });
    });

    test('a hostname resolves and the local address is used', () {
      io.dns['tv.lan'] = [InternetAddress('192.168.1.7')];
      io.unicastBehavior = () async => null;
      run((async, d) {
        unawaited(add(async, d, 'tv.lan'));
        async.flushMicrotasks();
        expect(io.unicastCalls.single.$1.address, '192.168.1.7');
      });
    });

    test('a description URL skips the M-SEARCH', () {
      const url = 'http://192.168.1.5:49152/desc.xml';
      io.descriptions[url] = tv('uuid:u', ip: '192.168.1.5');
      run((async, d) {
        var out = ManualDeviceResult.invalidAddress;
        unawaited(add(async, d, url).then((r) => out = r));
        async.flushMicrotasks();
        expect(out, ManualDeviceResult.ok);
        expect(io.unicastCalls, isEmpty);
      });
    });

    test('no unicast reply in 3 s is unreachable', () {
      run((async, d) {
        var out = ManualDeviceResult.ok;
        unawaited(add(async, d, '192.168.1.5').then((r) => out = r));
        async.elapse(const Duration(seconds: 2));
        expect(out, ManualDeviceResult.ok); // still waiting
        async.elapse(const Duration(seconds: 2));
        expect(out, ManualDeviceResult.unreachable);
        expect(d.state.devices, isEmpty);
      });
    });

    test('a reply that is not a renderer is notARenderer', () {
      io.unicastBehavior = () async =>
          Uri.parse('http://192.168.1.5:5000/desc.xml');
      run((async, d) {
        var out = ManualDeviceResult.ok;
        unawaited(add(async, d, '192.168.1.5').then((r) => out = r));
        async.flushMicrotasks();
        expect(out, ManualDeviceResult.notARenderer);
      });
    });

    test('a LOCATION on a public host is notLocal', () {
      io.unicastBehavior = () async => Uri.parse('http://8.8.8.8/desc.xml');
      run((async, d) {
        var out = ManualDeviceResult.ok;
        unawaited(add(async, d, '192.168.1.5').then((r) => out = r));
        async.flushMicrotasks();
        expect(out, ManualDeviceResult.notLocal);
        expect(io.fetched, isEmpty);
      });
    });

    test('description fetch failing is unreachable', () {
      io.unicastBehavior = () async =>
          Uri.parse('http://192.168.1.5:49152/desc.xml');
      io.fetchError = const SocketException('refused');
      run((async, d) {
        var out = ManualDeviceResult.ok;
        unawaited(add(async, d, '192.168.1.5').then((r) => out = r));
        async.flushMicrotasks();
        expect(out, ManualDeviceResult.unreachable);
      });
    });

    test('a denied unicast send blocks with localNetworkDenied', () {
      io.unicastError = const SocketException(
        'denied',
        osError: OSError('No route to host', 65),
      );
      run((async, d) {
        var out = ManualDeviceResult.ok;
        unawaited(add(async, d, '192.168.1.5').then((r) => out = r));
        async.flushMicrotasks();
        expect(out, ManualDeviceResult.unreachable);
        expect(d.state.block, CastDiscoveryBlock.localNetworkDenied);
      });
    });
  });

  group('errno -> block table', () {
    // Real values: Linux/Android and Darwin differ, see b4p3-notes.md.
    test('multicast', () {
      const table = <int, CastDiscoveryBlock?>{
        1: CastDiscoveryBlock.multicastUnavailable, // EPERM
        13: CastDiscoveryBlock.multicastUnavailable, // EACCES
        100: CastDiscoveryBlock.multicastUnavailable, // ENETDOWN linux
        101: CastDiscoveryBlock.multicastUnavailable, // ENETUNREACH linux
        113: CastDiscoveryBlock.multicastUnavailable, // EHOSTUNREACH linux
        50: CastDiscoveryBlock.multicastUnavailable, // ENETDOWN darwin
        51: CastDiscoveryBlock.multicastUnavailable, // ENETUNREACH darwin
        65: CastDiscoveryBlock.multicastUnavailable, // EHOSTUNREACH darwin
        98: null, // EADDRINUSE linux: not a block
        48: null, // EADDRINUSE darwin
      };
      table.forEach((errno, block) {
        expect(
          classifyDiscoveryError(
            SocketException('x', osError: OSError('e', errno)),
            unicast: false,
          ),
          block,
          reason: 'errno $errno',
        );
      });
    });

    test('unicast', () {
      for (final errno in [1, 13, 65, 113]) {
        expect(
          classifyDiscoveryError(
            SocketException('x', osError: OSError('e', errno)),
            unicast: true,
          ),
          CastDiscoveryBlock.localNetworkDenied,
          reason: 'errno $errno',
        );
      }
      expect(
        classifyDiscoveryError(
          SocketException('x', osError: OSError('e', 101)),
          unicast: true,
        ),
        isNull,
      );
      expect(classifyDiscoveryError(StateError('x'), unicast: true), isNull);
    });

    test('a failing scan sets the block and a good one clears it', () {
      io.searchError = const SocketException(
        'x',
        osError: OSError('No route', 101),
      );
      run((async, d) {
        unawaited(d.start());
        async.elapse(const Duration(seconds: 1));
        expect(d.state.block, CastDiscoveryBlock.multicastUnavailable);
        io
          ..searchError = null
          ..scans = [
            [tv('uuid:a')],
          ];
        async.elapse(const Duration(seconds: 15));
        expect(d.state.block, CastDiscoveryBlock.none);
        expect(d.state.devices, hasLength(1));
      });
    });
  });

  group('notify parsing', () {
    test('alive and byebye, UDN from USN', () {
      final n = parseSsdpNotify(
        'NOTIFY * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\n'
        'NT: upnp:rootdevice\r\nNTS: ssdp:alive\r\n'
        'USN: uuid:abc::upnp:rootdevice\r\n'
        'LOCATION: http://192.168.1.20:49152/desc.xml\r\n\r\n',
        InternetAddress('192.168.1.20'),
      );
      expect(n?.nts, 'ssdp:alive');
      expect(n?.udn, 'uuid:abc');
      expect(n?.location.toString(), 'http://192.168.1.20:49152/desc.xml');
      expect(
        parseSsdpNotify(
          'M-SEARCH * HTTP/1.1\r\nNTS: ssdp:alive\r\n\r\n',
          InternetAddress('192.168.1.20'),
        ),
        isNull,
      );
      expect(
        parseSsdpNotify('garbage', InternetAddress('192.168.1.20')),
        isNull,
      );
    });
  });

  group('real sockets on loopback', () {
    setUp(() => HttpOverrides.global = null);
    test('unicast M-SEARCH gets the LOCATION back', () async {
      final responder = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(responder.close);
      String? request;
      responder.listen((_) {
        final p = responder.receive();
        if (p == null) return;
        request = String.fromCharCodes(p.data);
        responder.send(
          'HTTP/1.1 200 OK\r\nCACHE-CONTROL: max-age=60\r\n'
                  'LOCATION: http://127.0.0.1:1/desc.xml\r\n'
                  'ST: upnp:rootdevice\r\n\r\n'
              .codeUnits,
          p.address,
          p.port,
        );
      });
      final location = await DartSsdpIo().unicastSearch(
        InternetAddress.loopbackIPv4,
        responder.port,
        const Duration(seconds: 3),
      );
      expect(location.toString(), 'http://127.0.0.1:1/desc.xml');
      expect(request, startsWith('M-SEARCH * HTTP/1.1'));
      expect(request, contains('MAN: "ssdp:discover"'));
    });

    test('two LOCATION headers complete the unicast search once', () async {
      final responder = await RawDatagramSocket.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(responder.close);
      responder.listen((_) {
        final p = responder.receive();
        if (p == null) return;
        responder.send(
          'HTTP/1.1 200 OK\r\nLOCATION: http://127.0.0.1:1/a.xml\r\n'
                  'LOCATION: http://127.0.0.1:1/b.xml\r\n\r\n'
              .codeUnits,
          p.address,
          p.port,
        );
      });
      final location = await DartSsdpIo().unicastSearch(
        InternetAddress.loopbackIPv4,
        responder.port,
        const Duration(seconds: 3),
      );
      expect(location.toString(), 'http://127.0.0.1:1/a.xml');
    });

    test('a pinned fetch refuses https (the pin cannot carry TLS)', () async {
      final r = await DartSsdpIo().fetchRenderer(
        Uri.parse('https://127.0.0.1:1/d.xml'),
        pinTo: InternetAddress.loopbackIPv4,
      );
      expect(r, isNull);
    });

    test('fetchRenderer does not follow a redirect', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var hits = 0;
      server.listen((r) {
        hits++;
        r.response
          ..statusCode = 302
          ..headers.set('location', '/elsewhere');
        unawaited(r.response.close());
      });
      await expectLater(
        DartSsdpIo().fetchRenderer(
          Uri.parse('http://127.0.0.1:${server.port}/r'),
        ),
        throwsA(isA<HttpException>()),
      );
      expect(hits, 1);
    });

    test('fetchRenderer connects to the pinned address, Host intact', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      String? host;
      server.listen((r) {
        host = r.headers.host;
        r.response.write('<root><device/></root>');
        unawaited(r.response.close());
      });
      final found = await DartSsdpIo().fetchRenderer(
        Uri.parse('http://renderer.invalid:${server.port}/r'),
        pinTo: InternetAddress.loopbackIPv4,
      );
      expect(found, isNull);
      expect(host, 'renderer.invalid');
    });

    test('fetchRenderer deadline covers a body that never ends', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((r) {
        r.response.bufferOutput = false;
        r.response.write('<root>');
        // never closed
      });
      final watch = Stopwatch()..start();
      await expectLater(
        DartSsdpIo().fetchRenderer(
          Uri.parse('http://127.0.0.1:${server.port}/r'),
          timeout: const Duration(milliseconds: 400),
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    });

    test('fetchRenderer reads a MediaRenderer and rejects other devices', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      String xml(String type) =>
          '<?xml version="1.0"?><root xmlns="urn:schemas-upnp-org:device-1-0"> '
          '<device><deviceType>urn:schemas-upnp-org:device:$type:1</deviceType>'
          '<friendlyName>Box</friendlyName><UDN>uuid:box</UDN></device></root>';
      server.listen((r) {
        r.response.write(
          xml(r.uri.path == '/r' ? 'MediaRenderer' : 'MediaServer'),
        );
        unawaited(r.response.close());
      });
      final base = 'http://127.0.0.1:${server.port}';
      final io = DartSsdpIo();
      final found = await io.fetchRenderer(Uri.parse('$base/r'));
      expect(found?.udn, 'uuid:box');
      expect(found?.name, 'Box');
      expect(await io.fetchRenderer(Uri.parse('$base/s')), isNull);
    });
  });
}
