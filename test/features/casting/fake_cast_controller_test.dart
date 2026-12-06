import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/drift_cast_device_settings_store.dart'
    show kUpnpCompatibilityFlags;
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';

CastDevice device(String id, {CastDeviceKind kind = CastDeviceKind.upnp}) =>
    CastDevice(
      id: id,
      name: 'Device $id',
      kind: kind,
      lastSeen: DateTime(2026),
    );

void main() {
  late FakeCastController fake;
  setUp(() => fake = FakeCastController());
  tearDown(() => fake.dispose());

  test('starts idle with no devices', () {
    expect(fake.session.status, CastStatus.idle);
    expect(fake.session.device, isNull);
    expect(fake.discovery.devices, isEmpty);
    expect(fake.discovery.block, CastDiscoveryBlock.none);
  });

  test('discovery add/remove updates state and stream', () async {
    final seen = <int>[];
    final sub = fake.discoveryChanges.listen((d) => seen.add(d.devices.length));
    fake.addDevice(device('a'));
    fake.addDevice(device('b'));
    fake.removeDevice('a');
    await Future<void>.delayed(Duration.zero);
    expect(seen, [1, 2, 1]);
    expect(fake.discovery.devices.single.id, 'b');
    await sub.cancel();
  });

  test('start/stopDiscovery toggle scanning', () async {
    await fake.startDiscovery();
    expect(fake.discovery.scanning, isTrue);
    await fake.stopDiscovery();
    expect(fake.discovery.scanning, isFalse);
  });

  test(
    'connect goes idle -> connecting -> casting with capabilities',
    () async {
      fake.addDevice(device('a'));
      final statuses = <CastStatus>[];
      final sub = fake.sessionChanges.listen((s) => statuses.add(s.status));
      await fake.connect('a');
      await Future<void>.delayed(Duration.zero);
      expect(statuses, [CastStatus.connecting, CastStatus.casting]);
      expect(fake.session.device!.id, 'a');
      expect(fake.session.capabilities, fake.connectCapabilities);
      await sub.cancel();
    },
  );

  test('connect to an unknown id throws and stays idle', () async {
    await expectLater(fake.connect('nope'), throwsStateError);
    expect(fake.session.status, CastStatus.idle);
  });

  test('failed connect hands back with a notice', () async {
    fake.addDevice(device('a'));
    fake.failConnect = true;
    final notices = <CastNotice>[];
    final sub = fake.notices.listen(notices.add);
    await fake.connect('a');
    await Future<void>.delayed(Duration.zero);
    expect(fake.session.status, CastStatus.idle);
    expect(notices.single, isA<HandedBackAfterFailure>());
    expect((notices.single as HandedBackAfterFailure).deviceName, 'Device a');
    await sub.cancel();
  });

  test('disconnect goes casting -> handingBack -> idle', () async {
    fake.addDevice(device('a'));
    await fake.connect('a');
    final statuses = <CastStatus>[];
    final sub = fake.sessionChanges.listen((s) => statuses.add(s.status));
    await fake.disconnect();
    await Future<void>.delayed(Duration.zero);
    expect(statuses, [CastStatus.handingBack, CastStatus.idle]);
    expect(fake.session.device, isNull);
    await sub.cancel();
  });

  test('setVolume clamps to 0..1', () async {
    await fake.setVolume(1.7);
    expect(fake.session.volume, 1.0);
    await fake.setVolume(-1);
    expect(fake.session.volume, 0.0);
    await fake.setVolume(0.4);
    expect(fake.session.volume, 0.4);
  });

  test('stepVolume uses volumeStep and clamps', () async {
    await fake.setVolume(0.5);
    await fake.stepVolume(1);
    expect(
      fake.session.volume,
      closeTo(0.5 + fake.session.volumeStep / 100, 1e-9),
    );
    await fake.setVolume(0.99);
    await fake.stepVolume(1);
    expect(fake.session.volume, 1.0);
    await fake.setVolume(0.01);
    await fake.stepVolume(-1);
    expect(fake.session.volume, 0.0);
  });

  test('FirstDirectTokenCast is emitted at most once', () async {
    fake.addDevice(device('a'));
    fake.connectStreamMode = CastStreamMode.directToken;
    final notices = <CastNotice>[];
    final sub = fake.notices.listen(notices.add);
    await fake.connect('a');
    await fake.disconnect();
    await fake.connect('a');
    await Future<void>.delayed(Duration.zero);
    expect(notices.whereType<FirstDirectTokenCast>(), hasLength(1));
    await sub.cancel();
  });

  test('proxy casts emit no FirstDirectTokenCast', () async {
    fake.addDevice(device('a'));
    final notices = <CastNotice>[];
    final sub = fake.notices.listen(notices.add);
    await fake.connect('a');
    await Future<void>.delayed(Duration.zero);
    expect(notices, isEmpty);
    await sub.cancel();
  });

  test('addManualDevice returns each scripted result', () async {
    for (final result in ManualDeviceResult.values) {
      fake.manualResult = result;
      expect(await fake.addManualDevice('192.168.1.9'), result);
    }
    // Only ok adds a device.
    expect(fake.discovery.devices.where((d) => d.manual), hasLength(1));
  });

  test('scripted notices reach the stream', () async {
    final notices = <CastNotice>[];
    final sub = fake.notices.listen(notices.add);
    fake.emitNotice(const ApiKeyNeeded('srv'));
    await Future<void>.delayed(Duration.zero);
    expect((notices.single as ApiKeyNeeded).serverId, 'srv');
    await sub.cancel();
  });

  test('device settings store round-trips, with defaults', () async {
    final defaults = await fake.read('a');
    expect(defaults.deviceId, 'a');
    expect(defaults.supportsSetNext, isNull);
    await fake.write(CastDeviceSettings(deviceId: 'a', gapless: false));
    expect((await fake.read('a')).gapless, isFalse);
  });

  test('api key controller walks its states and streams changes', () async {
    expect(fake.stateFor('s'), CastApiKeyState.unsupported);
    final seen = <CastApiKeyState>[];
    final sub = fake.changesFor('s').listen(seen.add);
    await fake.createNavisCastKey('s');
    await fake.revokeKey('s');
    await fake.pasteKey('s', 'k');
    await Future<void>.delayed(Duration.zero);
    expect(seen, [
      CastApiKeyState.navisManaged,
      CastApiKeyState.pasteRequired,
      CastApiKeyState.navisManaged,
    ]);
    await sub.cancel();
  });

  test('a session change during connect wins; a later connect works', () async {
    final device = CastDevice(
      id: 'a',
      name: 'A',
      kind: CastDeviceKind.upnp,
      lastSeen: DateTime(2026),
    );
    fake.addDevice(device);
    final connecting = fake.connect('a');
    // The session leaves `connecting` before connect resumes.
    fake.forceSession(const CastSessionState.idle());
    await connecting;
    expect(fake.session.status, CastStatus.idle);
    expect(fake.session.device, isNull);
    await fake.connect('a');
    expect(fake.session.status, CastStatus.casting);
    expect(fake.session.device?.id, 'a');
  });

  test('scripting after dispose is a no-op', () {
    fake.dispose();
    fake.addDevice(
      CastDevice(
        id: 'a',
        name: 'A',
        kind: CastDeviceKind.cast,
        lastSeen: DateTime(2026),
      ),
    );
    fake.emitNotice(const FirstDirectTokenCast());
    fake.forceSession(const CastSessionState.idle());
    expect(fake.discovery.devices, isEmpty);
    fake.dispose();
  });

  test('the fake can always create a key', () {
    final fake = FakeCastController();
    addTearDown(fake.dispose);
    expect(fake.canCreateNavisKey('s'), isTrue);
  });

  test(
    'known devices: remember, newest first, name fallback, forget',
    () async {
      final seen = <List<String>>[];
      final sub = fake.watchKnownDevices().listen(
        (l) => seen.add([for (final d in l) d.name]),
      );
      await fake.remember(
        CastDevice(
          id: 'a',
          name: 'Old',
          kind: CastDeviceKind.upnp,
          lastSeen: DateTime(2026),
        ),
      );
      await fake.remember(
        CastDevice(
          id: 'b',
          name: '',
          kind: CastDeviceKind.upnp,
          lastSeen: DateTime(2027),
        ),
        location: 'http://10.0.0.4:80/d.xml',
      );
      await fake.forget('a');
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(seen, [
        <String>[],
        ['Old'],
        ['10.0.0.4', 'Old'],
        ['10.0.0.4'],
      ]);
    },
  );
  group('settings store parity with the real store', () {
    test('read normalises like the drift store', () async {
      final unknown = await fake.read('x');
      expect(unknown.availableFlags, kUpnpCompatibilityFlags);
      await fake.write(
        const CastDeviceSettings(
          deviceId: 'a',
          volumeStep: 99,
          enabledFlagIds: {'gone', 'no_volume'},
        ),
      );
      final s = await fake.read('a');
      expect(s.volumeStep, 25);
      expect(s.enabledFlagIds, {'no_volume'});
      expect(s.availableFlags, kUpnpCompatibilityFlags);
      await fake.write(const CastDeviceSettings(deviceId: 'a', volumeStep: 0));
      expect((await fake.read('a')).volumeStep, 1);
    });

    test('remember merges like the drift store', () async {
      CastDevice d(String id, String name, int seen, {bool manual = false}) =>
          CastDevice(
            id: id,
            name: name,
            kind: CastDeviceKind.upnp,
            manual: manual,
            lastSeen: DateTime.fromMillisecondsSinceEpoch(seen),
          );
      await fake.remember(d('b', 'B', 4, manual: true));
      await fake.remember(d('a', 'A', 4));
      await fake.remember(d('b', ' ', 2));
      final known = await fake.watchKnownDevices().first;
      expect(known.map((x) => x.id), ['a', 'b']);
      expect(known.last.name, 'B');
      expect(known.last.manual, isTrue);
      expect(known.last.lastSeen, DateTime.fromMillisecondsSinceEpoch(4));
    });

    test('identical known lists are not re-emitted', () async {
      final seen = <int>[];
      final sub = fake.watchKnownDevices().listen((l) => seen.add(l.length));
      final d = device('a');
      await fake.remember(d);
      await fake.remember(d);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(seen, [0, 1]);
    });
  });
}
