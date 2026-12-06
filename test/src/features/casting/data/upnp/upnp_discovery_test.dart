import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/upnp/ssdp_io.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_discovery.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/settings/data/battery_optimization_service.dart';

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
  Object? fetchError;
  Map<String, List<InternetAddress>> dns = {};
  Future<List<FoundRenderer>> Function()? searchHook;
  Completer<void>? listenGate; // holds the first listenNotify call
  final staleNotify = StreamController<SsdpNotify>.broadcast();
  int listens = 0;
  Completer<void>? fetchGate;
  final fetchPins = <InternetAddress?>[];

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
    await fetchGate?.future;
    if (fetchError != null) {
      Error.throwWithStackTrace(fetchError!, StackTrace.current);
    }
    return descriptions[location.toString()];
  }
}

FoundRenderer tv(String udn, {String ip = '192.168.1.20', String? name}) => (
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
  }) => UpnpDiscovery(
    io: io,
    connectivity: connectivity ?? wifi,
    lock: MulticastLock(isAndroid: true),
    now: () => DateTime.utc(2026, 12, 6),
  );

  void run(void Function(FakeAsync async, UpnpDiscovery d) body) {
    fakeAsync((async) {
      final d = build();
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
