// ignore_for_file: type_annotate_public_apis, the scripted fakes are test-local.
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/cast_media_server_host.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/data/navidrome_native_client.dart'
    show ApiKeyCheck;
import 'package:navis/src/features/casting/data/upnp/ssdp_io.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_discovery.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart';
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

import 'sonos/sonos_transcript.dart';
import 'upnp/sonos_test_support.dart';
import 'upnp_cast_controller_test.dart' show FakeSession, FakeSsdpIo;

/// One room: a transcript speaker listening on loopback, listed by discovery
/// as `127.0.0.1x:1400` (Sonos' own port and path).
class Speaker {
  new(this.rincon, this.room, this.ip)
    : t = SonosTranscript(rincon, room: room);

  final String rincon;
  final String room;
  final String ip;
  final SonosTranscript t;

  String get id => 'uuid:$rincon';
  Uri get at => Uri.parse('http://$ip:1400/xml/device_description.xml');
}

/// Discovery's and the controller's view of the household: descriptions
/// answer with the transcript's real location, topology is scripted.
class HouseIo extends FakeSsdpIo {
  new(this.speakers, this.seed);

  final List<Speaker> speakers;
  final Speaker seed;
  final zgs = <String, Object>{};
  final unlisted = <String>{};
  final forbidden = <String>{};
  final failing = <String>{};
  final fetched = <Uri>[];
  final zgsCalls = <String>[];

  /// Holds description fetches (of [gated] rooms only, all when empty).
  Completer<void>? gate;
  final gated = <String>{};

  @override
  Future<List<FoundRenderer>> search(Duration timeout) async => [
    sonosFound(seed.rincon, seed.ip, room: seed.room),
  ];

  @override
  Future<FoundRenderer?> fetchRenderer(
    Uri location, {
    InternetAddress? pinTo,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    fetched.add(location);
    final s = speakers.where((s) => s.at == location).firstOrNull;
    if (gated.isEmpty || gated.contains(s?.rincon)) await gate?.future;
    if (s == null || unlisted.contains(s.rincon)) return null;
    if (forbidden.contains(s.rincon)) {
      throw DescriptionForbiddenException(location);
    }
    if (failing.contains(s.rincon)) throw const SocketException('down');
    return foundRendererOf(s.t.root);
  }

  @override
  Future<String> zoneGroupState(
    FoundRenderer renderer, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    zgsCalls.add(renderer.udn);
    final answer = zgs[renderer.udn];
    if (answer is String) return answer;
    if (answer is Error) throw answer;
    throw StateError('no topology scripted');
  }
}

class _Session extends FakeSession {
  @override
  Future<CastSourceRegistration> registerQueueSource(
    IndexedAudioSource source, {
    MediaItem? tag,
  }) async {
    registered.add(source);
    return CastSourceRegistered(
      Uri.parse('http://192.168.1.2:9/s/tok/${registered.length}.mp3'),
    );
  }
}

RemoteEntry entry(int token, String id) => RemoteEntry(
  token: token,
  source: AudioSource.uri(
    Uri.parse('https://srv/rest/stream.view?id=$id'),
    tag: MediaItem(id: id, title: id, extras: {'resolvedFormat': 'mp3'}),
  ),
  media: RemoteMedia(
    url: Uri.parse('https://srv/rest/stream.view?id=$id'),
    mime: 'audio/mpeg',
    duration: const Duration(minutes: 3),
  ),
);

Future<void> until(bool Function() ok, {int ms = 8000}) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) throw TestFailure('condition not met');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

class SonosRig {
  new({
    this.isIOS = false,
    Duration settleCap = const Duration(seconds: 2),
    Set<String> unlisted = const {},
    bool seedKitchen = false,
  }) {
    speakers = [living, kitchen, bath];
    io = HouseIo(speakers, seedKitchen ? kitchen : living)
      ..unlisted.addAll(unlisted);
    house();
    kitchen.t.pointTo(living.rincon);
    host = CastMediaServerHost(
      keepAlive: const CastSessionKeepAlive(),
      routeTo: (_, _) async => InternetAddress.loopbackIPv4,
      isSignedIn: () => true,
      open: ({required renderer, required rendererPort, advertiseHost}) async {
        opens.add((renderer.address, rendererPort));
        if (session.closes > 0) session = _Session();
        return session;
      },
    );
    controller = UpnpCastController(
      discovery: UpnpDiscovery(
        io: io,
        connectivity: () async => [ConnectivityResult.wifi],
        lock: MulticastLock(isAndroid: false),
        allowLoopbackSonos: true,
      ),
      store: store,
      host: host,
      openRenderer: (_) async => throw StateError('Sonos opens its own client'),
      switchOutput: (remote, {position, play}) async =>
          switches.add((remote: remote != null, play: play)),
      mp3Url: (item) => Uri.parse(
        'https://srv/stream?id=${item.id}&format=mp3&t=TOKEN123&s=SALT456',
      ),
      reacquireLocks: () {},
      radioMode: () async* {
        yield false;
        yield* radio.stream;
      },
      radioNow: () => false,
      isIOS: isIOS,
      settleCap: settleCap,
      sonosIo: io,
      direct: CastDirectAccess(
        serverId: () => 'acct',
        apiKey: () async => 'nds_key',
        verifyKey: (_) async => ApiKeyCheck.ok,
        markRejected: (_) {},
        streamUrl: (item, {required mp3, apiKey}) => Uri.parse(
          'https://srv/stream?id=${item.id}&mp3=$mp3&apiKey=$apiKey',
        ),
        claimTokenNote: () async => false,
        coverArtUrl: (item, {apiKey}) => null,
      ),
      transportFactory:
          ({
            required client,
            required present,
            required unregister,
            required gena,
            required gapless,
            required supportsSetNext,
            required flags,
            required persistSupportsSetNext,
          }) {
            factoryFlags = flags;
            factoryGena = gena;
            return transport = UpnpTransport(
              client: client,
              present: present,
              unregister: unregister,
              gena: gena,
              gapless: gapless,
              supportsSetNext: supportsSetNext,
              flags: flags,
              persistSupportsSetNext: persistSupportsSetNext,
            );
          },
    );
    controller.notices.listen(notices.add);
  }

  final bool isIOS;
  final living = Speaker('RINCON_LIVING01400', 'Living', '127.0.0.11');
  final kitchen = Speaker('RINCON_KITCHEN01400', 'Kitchen', '127.0.0.12');
  final bath = Speaker('RINCON_BATH01400', 'Bath', '127.0.0.13');
  late final List<Speaker> speakers;
  late final HouseIo io;
  late final CastMediaServerHost host;
  late final UpnpCastController controller;
  final store = FakeCastController();
  final radio = StreamController<bool>.broadcast();
  var session = _Session();
  final opens = <(String, int)>[];
  final notices = <CastNotice>[];
  final switches = <({bool remote, bool? play})>[];
  late UpnpTransport transport;
  Set<String>? factoryFlags;
  Object? factoryGena;

  /// Living coordinates Living + Kitchen; Bath is alone.
  void house({String? coordinator}) {
    final c = coordinator ?? living.rincon;
    final payload = zgsPayload([
      (
        coordinator: c,
        members: [
          if (c == living.rincon) (living.rincon, 'Living', living.ip),
          (kitchen.rincon, 'Kitchen', kitchen.ip),
          if (c != living.rincon) (living.rincon, 'Living', living.ip),
        ],
      ),
      (coordinator: bath.rincon, members: [(bath.rincon, 'Bath', bath.ip)]),
    ]);
    for (final s in speakers) {
      io.zgs[s.id] = payload;
    }
  }

  Future<void> start() async {
    for (final s in speakers) {
      await s.t.start();
    }
    await controller.startDiscovery();
  }

  Future<void> dispose() async {
    controller.dispose();
    await Future.wait(speakers.map((s) => s.t.stop()));
    await radio.close();
  }

  Future<void> load() => transport.load(entry(1, 's1'), entry(2, 's2'));

  Set<String> get peers => session.peers.last.map((a) => a.address).toSet();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The binding answers every HTTP request with 400; the transcripts are real.
  HttpOverrides.global = null;

  Future<SonosRig> make({
    bool isIOS = false,
    Duration settleCap = const Duration(seconds: 2),
    Set<String> unlisted = const {},
    bool seedKitchen = false,
    int rooms = 3,
  }) async {
    final r = SonosRig(
      isIOS: isIOS,
      settleCap: settleCap,
      unlisted: unlisted,
      seedKitchen: seedKitchen,
    );
    await r.start();
    expect(r.controller.discovery.devices, hasLength(rooms));
    addTearDown(r.dispose);
    return r;
  }

  Future<void> mode(SonosRig r, CastStreamMode m) =>
      r.store.write(CastDeviceSettings(deviceId: r.kitchen.id, streamMode: m));

  test('a: connecting to a member casts through its coordinator', () async {
    final r = await make();
    await r.controller.connect(r.kitchen.id);
    final s = r.controller.session;
    expect(s.status, CastStatus.casting);
    expect(s.device?.id, r.kitchen.id);
    expect(r.opens.single, ('127.0.0.11', 1400));
    expect(r.peers, {'127.0.0.11', '127.0.0.12', '127.0.0.13'});
    await r.load();
    expect(r.living.t.calls('SetAVTransportURI'), [
      'SetAVTransportURI:x-rincon-queue:${r.living.rincon}#0',
    ]);
    expect(r.living.t.calls('AddURIToQueue'), isNotEmpty);
    // The member is only asked for its own volume.
    expect(
      r.kitchen.t.log.where((c) => c != 'GetOutputFixed' && c != 'GetVolume'),
      isEmpty,
    );
    expect(r.bath.t.log, isEmpty);
  });

  test('b: Sonos is polled with plain protocolInfo', () async {
    final r = await make();
    await r.controller.connect(r.kitchen.id);
    expect(r.factoryFlags, containsAll(['poll_only', 'plain_protocol_info']));
    expect(r.factoryGena, isNull);
  });

  test('c: the room list, room volumes and the group volume', () async {
    final r = await make();
    r.kitchen.t.volume = 35;
    await r.controller.connect(r.kitchen.id);
    final s = r.controller.session;
    expect(
      s.members.map((m) => (m.deviceId, m.name, m.volume, m.fixedVolume)),
      [
        (r.living.id, 'Living', 0.2, false),
        (r.kitchen.id, 'Kitchen', 0.35, false),
      ],
    );
    expect(s.volume, 0.3);
    expect(s.capabilities.volume, isTrue);
    // groups and per-room volume are advertised only once S5b/S5a-2 land.
    expect(s.capabilities.groups, isFalse);
    expect(s.capabilities.memberVolume, isFalse);
    expect(
      s.device?.group,
      CastGroupInfo(
        id: '${r.living.rincon}:0',
        coordinatorId: r.living.id,
        memberIds: [r.living.id, r.kitchen.id],
      ),
    );
  });

  test('c: a fixed-output room is listed without a volume', () async {
    final r = await make();
    r.kitchen.t.outputFixed = true;
    await r.controller.connect(r.kitchen.id);
    final kitchen = r.controller.session.members.last;
    expect((kitchen.name, kitchen.fixedVolume), ('Kitchen', true));
    expect(r.controller.session.capabilities.volume, isTrue);
  });

  test('c: a fixed-output coordinator gives the group no volume', () async {
    final r = await make();
    r.living.t.outputFixed = true;
    await r.controller.connect(r.kitchen.id);
    expect(r.controller.session.status, CastStatus.casting);
    expect(r.controller.session.capabilities.volume, isFalse);
  });

  test('c: a 501 topology casts to that room alone', () async {
    final r = await make();
    r.io.zgs.updateAll((_, _) => StateError('501'));
    await r.controller.connect(r.kitchen.id);
    final s = r.controller.session;
    expect(s.status, CastStatus.casting);
    expect(s.members, isEmpty);
    expect(s.capabilities.groups, isFalse);
    expect(r.peers, {'127.0.0.12'});
    await r.load();
    expect(r.kitchen.t.calls('SetAVTransportURI'), [
      'SetAVTransportURI:x-rincon-queue:${r.kitchen.rincon}#0',
    ]);
    expect(r.living.t.calls('SetAVTransportURI'), isEmpty);
  });

  test('d: a station toggle and a volume change keep the rooms', () async {
    final r = await make();
    await r.controller.connect(r.kitchen.id);
    final rooms = r.controller.session.members;
    expect(rooms, hasLength(2));
    await Future<void>.delayed(Duration.zero);
    r.radio.add(true);
    await until(() => !r.controller.session.capabilities.seek);
    expect(r.controller.session.members, rooms);
    expect(r.controller.session.device?.group, isNotNull);
    await r.controller.setVolume(0.5);
    expect(r.living.t.groupVolume, 50);
    expect(r.controller.session.members, rooms);
    expect(r.controller.session.volume, 0.5);
    expect(r.controller.session.capabilities.seek, isFalse);
  });

  test('e: the stored device is a Sonos room', () async {
    final r = await make();
    await r.controller.connect(r.kitchen.id);
    final known = await r.store.watchKnownDevices().first;
    expect(known.single.kind, CastDeviceKind.sonos);
  });

  test('f: UPnP switched off is one notice and no session', () async {
    final r = await make();
    r.io.forbidden.add(r.kitchen.rincon);
    await r.controller.connect(r.kitchen.id);
    expect(r.notices.map((n) => n.runtimeType), [SonosUpnpDisabled]);
    expect((r.notices.single as SonosUpnpDisabled).deviceName, 'Kitchen');
    expect(r.controller.session.status, CastStatus.idle);
    expect(r.switches, isEmpty);
    expect(r.opens, isEmpty);
    expect(r.living.t.log, isEmpty);
  });

  test('g: the token is refused once per device; the proxy is used', () async {
    final r = await make();
    await mode(r, CastStreamMode.directToken);
    await r.controller.connect(r.kitchen.id);
    expect(r.controller.session.streamMode, CastStreamMode.proxy);
    expect(r.opens, hasLength(1));
    await r.controller.disconnect();
    await r.controller.connect(r.kitchen.id);
    expect(r.controller.session.status, CastStatus.casting);
    expect(r.notices.map((n) => n.runtimeType), [SonosDirectTokenRefused]);
  });

  test('g: iOS has no proxy: the cast is refused every attempt', () async {
    final r = await make(isIOS: true);
    await mode(r, CastStreamMode.directToken);
    await r.controller.connect(r.kitchen.id);
    await r.controller.connect(r.kitchen.id);
    expect(r.notices.map((n) => n.runtimeType), [
      SonosDirectTokenRefused,
      SonosDirectTokenRefused,
    ]);
    expect(r.controller.session.status, CastStatus.idle);
    expect(r.switches, isEmpty);
    expect(r.opens, isEmpty);
    expect(r.living.t.log, isEmpty, reason: 'no speaker was touched');
  });

  test('g: an API key plays from the server with no host', () async {
    final r = await make();
    await mode(r, CastStreamMode.directApiKey);
    await r.controller.connect(r.kitchen.id);
    expect(r.controller.session.streamMode, CastStreamMode.directApiKey);
    expect(r.opens, isEmpty);
    expect(r.session.peers, isEmpty);
    await r.load();
    expect(
      r.living.t.calls('AddURIToQueue').first,
      contains('https://srv/stream?id=s1&mp3=false&apiKey=nds_key'),
    );
  });

  test('h: no credential reaches a speaker in proxy mode', () async {
    final r = await make();
    await mode(r, CastStreamMode.directToken);
    await r.controller.connect(r.kitchen.id);
    await r.load();
    final wire = [
      for (final s in r.speakers) ...[
        ...s.t.log,
        for (final b in s.t.bodies.values) ...b.values,
      ],
    ].join('\n');
    expect(wire, contains('/s/tok/'));
    expect(wire, isNot(matches(RegExp('nds_key|apiKey|TOKEN123|SALT456'))));
  });

  test('i: play mode and crossfade are set first and given back', () async {
    final r = await make();
    r.living.t
      ..playMode = 'SHUFFLE'
      ..crossfade = true;
    await r.controller.connect(r.kitchen.id);
    await r.load();
    final log = r.living.t.log;
    final firstQueueOp = log.indexWhere((c) => c.startsWith('AddURIToQueue'));
    expect(log.indexOf('SetPlayMode:NORMAL'), lessThan(firstQueueOp));
    expect(log.indexOf('SetCrossfadeMode:0'), lessThan(firstQueueOp));
    await r.controller.disconnect();
    expect(
      log.indexOf('SetPlayMode:SHUFFLE'),
      greaterThan(log.lastIndexOf('Stop')),
    );
    expect(r.living.t.playMode, 'SHUFFLE');
    expect(r.living.t.crossfade, isTrue);
  });

  test('i: a disconnect during the settings read gives both back', () async {
    final r = await make();
    r.living.t
      ..playMode = 'SHUFFLE'
      ..crossfade = true
      ..holds['GetCrossfadeMode'] = const Duration(milliseconds: 400);
    final connecting = r.controller.connect(r.kitchen.id);
    await until(() => r.living.t.log.contains('GetCrossfadeMode'));
    await r.controller.disconnect();
    await connecting;
    expect(r.controller.session.status, CastStatus.idle);
    expect(r.switches, isEmpty);
    expect(r.living.t.playMode, 'SHUFFLE');
    expect(r.living.t.crossfade, isTrue);
  });

  test('i: an immediate reconnect waits for the restore in flight', () async {
    final r = await make(settleCap: const Duration(milliseconds: 100));
    r.living.t
      ..playMode = 'SHUFFLE'
      ..crossfade = true
      ..holds['GetCrossfadeMode'] = const Duration(milliseconds: 500);
    final first = r.controller.connect(r.kitchen.id);
    await until(() => r.living.t.log.contains('GetCrossfadeMode'));
    await r.controller.disconnect();
    final second = r.controller.connect(r.kitchen.id);
    await first;
    await second;
    expect(r.controller.session.status, CastStatus.casting);
    expect(r.living.t.playMode, 'NORMAL');
    expect(r.living.t.crossfade, isFalse);
    await r.controller.disconnect();
    expect(r.living.t.playMode, 'SHUFFLE');
    expect(r.living.t.crossfade, isTrue);
  });

  test('j: a dead coordinator hands back with one notice', () async {
    final r = await make();
    await r.controller.connect(r.kitchen.id);
    await r.load();
    await r.living.t.stop();
    await until(
      () => r.controller.session.status == CastStatus.idle,
      ms: 20000,
    );
    expect(r.notices.map((n) => n.runtimeType), [HandedBackAfterFailure]);
  });

  test('k: another app taking over is left alone', () async {
    final r = await make();
    r.living.t.playMode = 'SHUFFLE';
    await r.controller.connect(r.kitchen.id);
    await r.load();
    r.living.t.foreignQueue('http://spotify.example/track');
    await until(() => r.controller.session.status == CastStatus.idle);
    expect(r.notices, isEmpty);
    expect(r.living.t.calls('Stop'), isEmpty, reason: 'their playback runs on');
    expect(r.living.t.playMode, 'SHUFFLE', reason: 'the restore still ran');
    expect(r.switches.last.remote, isFalse);
  });

  test('l: a handover before any poll is followed', () async {
    final r = await make();
    await r.controller.connect(r.kitchen.id);
    await r.load();
    expect(r.peers, contains('127.0.0.12'), reason: 'already a peer');
    r.kitchen.t.takeOver(r.living.t);
    r.living.t.leaveEmpty();
    r.house(coordinator: r.kitchen.rincon);
    await until(
      () => r.kitchen.t.calls('GetPositionInfo').length >= 2,
      ms: 15000,
    );
    expect(r.controller.session.status, CastStatus.casting);
    expect(r.notices, isEmpty);
  });

  test('m: a room discovery does not list is no peer', () async {
    final r = await make(unlisted: {'RINCON_BATH01400'}, rooms: 2);
    await r.controller.connect(r.kitchen.id);
    expect(r.controller.session.status, CastStatus.casting);
    expect(r.peers, {'127.0.0.11', '127.0.0.12'});
  });

  test('m: a room that fails its own check is absent, silently', () async {
    final r = await make();
    r.io.forbidden.add(r.bath.rincon);
    await r.controller.connect(r.kitchen.id);
    expect(r.controller.session.status, CastStatus.casting);
    expect(r.peers, {'127.0.0.11', '127.0.0.12'});
    expect(r.notices, isEmpty, reason: 'only the chosen room raises it');
  });

  test('m: a coordinator that cannot be verified fails the connect', () async {
    final r = await make(
      seedKitchen: true,
      unlisted: {'RINCON_LIVING01400'},
      rooms: 2,
    );
    await r.controller.connect(r.kitchen.id);
    expect(r.controller.session.status, CastStatus.idle);
    expect(r.notices.map((n) => n.runtimeType), [HandedBackAfterFailure]);
    expect(r.opens, isEmpty);
  });

  test(
    'overtaken: a disconnect during the pre-flight stops the connect',
    () async {
      final r = await make();
      final before = r.io.fetched.length;
      final asked = r.io.zgsCalls.length;
      r.io.gate = Completer<void>();
      final connecting = r.controller.connect(r.kitchen.id);
      await until(() => r.io.fetched.length > before);
      await r.controller.disconnect();
      r.io.gate!.complete();
      await connecting;
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.io.zgsCalls.length, asked, reason: 'no topology read');
      expect(r.opens, isEmpty);
      expect(r.living.t.log, isEmpty);
      expect(r.kitchen.t.log, isEmpty);
    },
  );

  test(
    'overtaken: a disconnect during the room checks sends nothing',
    () async {
      final r = await make();
      final before = r.io.fetched.length;
      r.io.gate = Completer<void>();
      r.io.gated.add(r.bath.rincon);
      final connecting = r.controller.connect(r.kitchen.id);
      await until(() => r.io.fetched.skip(before).contains(r.bath.at));
      await r.controller.disconnect();
      r.io.gate!.complete();
      await connecting;
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.opens, isEmpty);
      expect(r.living.t.log, isEmpty, reason: 'no sink read, no prepare');
    },
  );
}
