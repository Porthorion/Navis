import 'package:flutter_test/flutter_test.dart';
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

  group('render contract', () {
    test('capability and settings defaults', () {
      for (final c in [
        const CastCapabilities(),
        const CastCapabilities.local(),
        const CastCapabilities.none(),
      ]) {
        expect(c.rendered, isFalse);
        expect(c.applyNow, isFalse);
      }
      expect(
        const CastDeviceSettings(deviceId: 'a').audioProcessing,
        CastAudioProcessing.auto,
      );
    });

    test('applyProcessingNow counts only while applyNow is true', () async {
      fake.addDevice(device('a'));
      await fake.connect('a');
      await fake.applyProcessingNow();
      expect(fake.applyProcessingNowCalls, 0);
      fake.connectCapabilities = const CastCapabilities(
        seek: true,
        rendered: true,
        applyNow: true,
      );
      await fake.connect('a');
      expect(fake.session.capabilities.applyNow, isTrue);
      await fake.applyProcessingNow();
      expect(fake.applyProcessingNowCalls, 1);
    });

    test('audioProcessing round-trips through the fake store', () async {
      await fake.write(
        const CastDeviceSettings(
          deviceId: 'a',
          audioProcessing: CastAudioProcessing.off,
        ),
      );
      expect((await fake.read('a')).audioProcessing, CastAudioProcessing.off);
    });
  });

  test('no_rendered: kept by unrelated writes, cleared by off', () async {
    await fake.markNoRendered('a');
    await fake.write(const CastDeviceSettings(deviceId: 'a', volumeStep: 9));
    expect((await fake.read('a')).noRendered, isTrue);
    await fake.write(
      const CastDeviceSettings(
        deviceId: 'a',
        audioProcessing: CastAudioProcessing.off,
      ),
    );
    expect((await fake.read('a')).noRendered, isFalse);
  });

  test(
    'no_rendered: a caller-passed flag is ignored, like the real store',
    () async {
      await fake.write(
        const CastDeviceSettings(deviceId: 'a', noRendered: true),
      );
      expect((await fake.read('a')).noRendered, isFalse);
    },
  );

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
    test('read clamps the volume step like the drift store', () async {
      await fake.write(const CastDeviceSettings(deviceId: 'a', volumeStep: 99));
      expect((await fake.read('a')).volumeStep, 25);
      await fake.write(const CastDeviceSettings(deviceId: 'a', volumeStep: 0));
      expect((await fake.read('a')).volumeStep, 1);
    });

    test('read(kind:) fills unscripted flags, a known kind wins', () async {
      List<String> ids(CastDeviceSettings s) => [
        for (final f in s.availableFlags) f.id,
      ];
      expect((await fake.read('a')).availableFlags, isEmpty);
      expect(ids(await fake.read('a', kind: CastDeviceKind.sonos)), [
        'always_transcode_mp3',
        'no_volume',
      ]);
      await fake.remember(device('b'));
      expect(
        ids(await fake.read('b', kind: CastDeviceKind.sonos)),
        isNot(['always_transcode_mp3', 'no_volume']),
      );
      expect(
        (await fake.read('b', kind: CastDeviceKind.sonos)).availableFlags,
        isNotEmpty,
      );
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

  group('Sonos', () {
    setUp(() => fake.addSonosFixtures());

    test('connecting to a grouped room casts to the whole group', () async {
      await fake.connect(FakeCastController.sonosKitchen);
      final s = fake.session;
      expect(s.status, CastStatus.casting);
      expect(s.capabilities.groups, isTrue);
      expect(s.capabilities.memberVolume, isTrue);
      expect(s.members.map((m) => m.deviceId), [
        FakeCastController.sonosLiving,
        FakeCastController.sonosKitchen,
      ]);
    });

    test('joinGroup and leaveGroup update group and session.members', () async {
      await fake.connect(FakeCastController.sonosLiving);
      await fake.joinGroup(FakeCastController.sonosBedroom);
      CastDevice room(String id) =>
          fake.discovery.devices.firstWhere((d) => d.id == id);
      expect(
        room(FakeCastController.sonosBedroom).group!.memberIds,
        hasLength(3),
      );
      expect(
        room(FakeCastController.sonosBedroom).group!.coordinatorId,
        FakeCastController.sonosLiving,
      );
      expect(fake.session.members, hasLength(3));

      await fake.leaveGroup(FakeCastController.sonosKitchen);
      expect(room(FakeCastController.sonosKitchen).group!.memberIds, [
        FakeCastController.sonosKitchen,
      ]);
      expect(room(FakeCastController.sonosLiving).group!.memberIds, [
        FakeCastController.sonosLiving,
        FakeCastController.sonosBedroom,
      ]);
      expect(fake.session.members.map((m) => m.deviceId), [
        FakeCastController.sonosLiving,
        FakeCastController.sonosBedroom,
      ]);
    });

    test(
      'the coordinator leaving hands the group to a remaining room',
      () async {
        await fake.connect(FakeCastController.sonosKitchen);
        await fake.leaveGroup(FakeCastController.sonosLiving);
        final kitchen = fake.discovery.devices.firstWhere(
          (d) => d.id == FakeCastController.sonosKitchen,
        );
        expect(kitchen.group!.coordinatorId, FakeCastController.sonosKitchen);
        expect(
          fake.session.members.single.deviceId,
          FakeCastController.sonosKitchen,
        );
      },
    );

    test(
      'leaving the session room moves the session to the coordinator '
      'that is left; rooms outside the group and unknown ids do nothing',
      () async {
        await fake.connect(FakeCastController.sonosLiving);
        await fake.leaveGroup(FakeCastController.sonosBedroom);
        await fake.joinGroup('uuid:RINCON_NOPE');
        expect(fake.session.members, hasLength(2));
        await fake.leaveGroup(FakeCastController.sonosLiving);
        expect(fake.session.device?.id, FakeCastController.sonosKitchen);
        expect(
          fake.session.device?.group?.coordinatorId,
          FakeCastController.sonosKitchen,
        );
        expect(fake.session.members.map((m) => m.deviceId), [
          FakeCastController.sonosKitchen,
        ]);
      },
    );

    test('leave needs the groups capability, and a room of another multi-room '
        'group is left alone', () async {
      CastDevice other(String id) => CastDevice(
        id: id,
        name: id,
        kind: CastDeviceKind.sonos,
        lastSeen: DateTime(2026),
        group: const CastGroupInfo(
          id: 'g2',
          coordinatorId: 'uuid:A',
          memberIds: ['uuid:A', 'uuid:B'],
        ),
      );
      fake
        ..addDevice(other('uuid:A'))
        ..addDevice(other('uuid:B'));
      await fake.connect(FakeCastController.sonosLiving);
      await fake.leaveGroup('uuid:B');
      expect(
        fake.discovery.devices.firstWhere((d) => d.id == 'uuid:B').group!.id,
        'g2',
      );
      expect(fake.session.members, hasLength(2));
      await fake.disconnect();
      fake.sonosCapabilities = const CastCapabilities(
        seek: true,
        gapless: true,
        volume: true,
        memberVolume: true,
      );
      await fake.connect(FakeCastController.sonosLiving);
      await fake.leaveGroup(FakeCastController.sonosKitchen);
      expect(
        fake.discovery.devices
            .firstWhere((d) => d.id == FakeCastController.sonosKitchen)
            .group!
            .memberIds,
        hasLength(2),
      );
    });

    test('leaving the session room emits the session once', () async {
      await fake.connect(FakeCastController.sonosLiving);
      final seen = <CastSessionState>[];
      final sub = fake.sessionChanges.listen(seen.add);
      await fake.leaveGroup(FakeCastController.sonosLiving);
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(seen, hasLength(1));
      expect(seen.single.device?.id, FakeCastController.sonosKitchen);
      expect(seen.single.members.map((m) => m.deviceId), [
        FakeCastController.sonosKitchen,
      ]);
    });

    test('member volume clamps to 0..1 and skips fixed-volume rooms', () async {
      fake.fixedVolumeRooms.add(FakeCastController.sonosKitchen);
      await fake.connect(FakeCastController.sonosLiving);
      double vol(String id) =>
          fake.session.members.firstWhere((m) => m.deviceId == id).volume;
      await fake.setMemberVolume(FakeCastController.sonosLiving, 1.7);
      expect(vol(FakeCastController.sonosLiving), 1.0);
      await fake.setMemberVolume(FakeCastController.sonosLiving, -3);
      expect(vol(FakeCastController.sonosLiving), 0.0);
      final before = vol(FakeCastController.sonosKitchen);
      await fake.setMemberVolume(FakeCastController.sonosKitchen, 0.9);
      expect(vol(FakeCastController.sonosKitchen), before);
      expect(
        fake.session.members
            .firstWhere((m) => m.deviceId == FakeCastController.sonosKitchen)
            .fixedVolume,
        isTrue,
      );
    });

    test(
      'a UPnP-disabled room refuses connect with SonosUpnpDisabled',
      () async {
        final notices = <CastNotice>[];
        final sub = fake.notices.listen(notices.add);
        await fake.connect(FakeCastController.sonosOffice);
        await sub.cancel();
        expect(fake.session.status, CastStatus.idle);
        expect(notices.single, isA<SonosUpnpDisabled>());
        expect(
          fake.discovery.devices
              .firstWhere((d) => d.id == FakeCastController.sonosOffice)
              .issue,
          CastDeviceIssue.upnpDisabled,
        );
      },
    );

    test(
      'token direct mode is refused on Sonos and falls back to proxy',
      () async {
        fake.connectStreamMode = CastStreamMode.directToken;
        final notices = <CastNotice>[];
        final sub = fake.notices.listen(notices.add);
        await fake.connect(FakeCastController.sonosLiving);
        await sub.cancel();
        expect(fake.session.streamMode, CastStreamMode.proxy);
        expect(notices.single, isA<SonosDirectTokenRefused>());
      },
    );

    test('member volume ignores rooms outside the group', () async {
      await fake.connect(FakeCastController.sonosLiving);
      await fake.setMemberVolume(FakeCastController.sonosBedroom, 0.9);
      await fake.joinGroup(FakeCastController.sonosBedroom);
      expect(
        fake.session.members
            .firstWhere((m) => m.deviceId == FakeCastController.sonosBedroom)
            .volume,
        isNot(0.9),
      );
    });

    test('joining a room already in the group changes nothing', () async {
      await fake.connect(FakeCastController.sonosLiving);
      await fake.joinGroup(FakeCastController.sonosKitchen);
      expect(fake.session.members.map((m) => m.deviceId), [
        FakeCastController.sonosLiving,
        FakeCastController.sonosKitchen,
      ]);
    });

    test('device equality covers group and issue', () {
      final t = DateTime(2026);
      const g = CastGroupInfo(id: 'g', coordinatorId: 'a', memberIds: ['a']);
      final a = CastDevice(
        id: 'a',
        name: 'A',
        kind: CastDeviceKind.sonos,
        lastSeen: t,
        group: g,
      );
      final b = CastDevice(
        id: 'a',
        name: 'A',
        kind: CastDeviceKind.sonos,
        lastSeen: t,
      );
      final c = CastDevice(
        id: 'a',
        name: 'A',
        kind: CastDeviceKind.sonos,
        lastSeen: t,
        group: g,
        issue: CastDeviceIssue.upnpDisabled,
      );
      final a2 = CastDevice(
        id: 'a',
        name: 'A',
        kind: CastDeviceKind.sonos,
        lastSeen: t,
        group: g,
      );
      expect(a, isNot(b));
      expect(a, isNot(c));
      expect(a, a2);
      expect(a.hashCode, a2.hashCode);
      expect({a, b, c}, hasLength(3));
    });

    test('manual add can report upnpDisabled', () async {
      fake.manualResult = ManualDeviceResult.upnpDisabled;
      expect(
        await fake.addManualDevice('10.0.0.9'),
        ManualDeviceResult.upnpDisabled,
      );
    });

    test('non-group receivers keep the group capabilities off', () {
      expect(const CastCapabilities.local().groups, isFalse);
      expect(const CastCapabilities.none().memberVolume, isFalse);
      expect(const CastSessionState.idle().members, isEmpty);
    });
  });

  group('Cast fixtures', () {
    test('addCastFixtures adds a TV and a plain group', () {
      fake.addCastFixtures();
      final byId = {for (final d in fake.discovery.devices) d.id: d};
      expect(byId[FakeCastController.castTv]!.name, 'Living Room TV');
      expect(byId[FakeCastController.castGroup]!.name, 'Home group');
      for (final d in byId.values) {
        expect(d.kind, CastDeviceKind.cast);
        expect(d.group, isNull);
      }
    });

    for (final id in [
      FakeCastController.castTv,
      FakeCastController.castGroup,
    ]) {
      test('connecting to $id reports the Cast capabilities', () async {
        fake.addCastFixtures();
        await fake.connect(id);
        final s = fake.session;
        expect(s.status, CastStatus.casting);
        expect(s.capabilities.speed, isTrue);
        expect(s.capabilities.seek, isTrue);
        expect(s.capabilities.volume, isTrue);
        expect(s.capabilities.gapless, isFalse);
        expect(s.capabilities.groups, isFalse);
        expect(s.capabilities.memberVolume, isFalse);
        expect(s.capabilities.crossfade, isFalse);
        expect(s.capabilities.replayGain, isFalse);
        expect(s.capabilities.eq, isFalse);
        expect(s.queueOnReceiver, isFalse);
      });
    }

    test('the dual fixture is one row with different Cast and UPnP ids', () {
      fake.addCastFixtures();
      final rows = fake.discovery.devices
          .where((d) => d.matches(FakeCastController.castShield))
          .toList();
      expect(rows, hasLength(1));
      expect(rows.single.id, FakeCastController.castShield);
      expect(rows.single.kind, CastDeviceKind.cast);
      expect(rows.single.alt?.id, FakeCastController.upnpShield);
      expect(rows.single.alt?.kind, CastDeviceKind.upnp);
      expect(
        FakeCastController.castShield,
        isNot(FakeCastController.upnpShield),
      );
      // The UPnP entry is not listed as a row of its own.
      expect(
        fake.discovery.devices.where(
          (d) => d.id == FakeCastController.upnpShield,
        ),
        isEmpty,
      );
    });

    test('connect resolves either id of the dual row to that entry', () async {
      fake.addCastFixtures();
      await fake.connect(FakeCastController.castShield);
      expect(fake.session.device?.kind, CastDeviceKind.cast);
      expect(fake.session.device?.alt?.id, FakeCastController.upnpShield);
      expect(fake.session.capabilities.speed, isTrue);
      await fake.connect(FakeCastController.upnpShield);
      expect(fake.session.status, CastStatus.casting);
      expect(fake.session.device?.id, FakeCastController.upnpShield);
      expect(fake.session.device?.kind, CastDeviceKind.upnp);
      expect(fake.session.device?.alt?.id, FakeCastController.castShield);
      expect(fake.session.capabilities.speed, isFalse);
    });

    test('castNoticeOnConnect is emitted on a Cast connect only', () async {
      fake.addCastFixtures();
      fake.addDevice(device('u'));
      const scripted = CastKeepAppOpen('Living Room TV');
      fake.castNoticeOnConnect = scripted;
      final seen = <CastNotice>[];
      final sub = fake.notices.listen(seen.add);
      await fake.connect('u');
      expect(seen, isEmpty);
      await fake.connect(FakeCastController.castTv);
      expect(seen, [scripted]);
      await sub.cancel();
    });

    test('a Cast connect in token mode never claims the token note', () async {
      fake.addCastFixtures();
      fake.connectStreamMode = CastStreamMode.directToken;
      final seen = <CastNotice>[];
      final sub = fake.notices.listen(seen.add);
      await fake.connect(FakeCastController.castTv);
      await Future<void>.delayed(Duration.zero);
      expect(seen.whereType<FirstDirectTokenCast>(), isEmpty);
      await sub.cancel();
    });

    test(
      'revokeCastKeys returns the scripted count and records the call',
      () async {
        expect(await fake.revokeCastKeys('s'), 0);
        fake.revokedCastKeyCount = 3;
        expect(await fake.revokeCastKeys('s'), 3);
        expect(fake.revokeCastKeysCalls, ['s', 's']);
      },
    );
  });
}
