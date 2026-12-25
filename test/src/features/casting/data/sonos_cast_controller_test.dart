// ignore_for_file: type_annotate_public_apis, the scripted fakes are test-local.
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/cast_proxy_diagnostics.dart';
import 'package:navis/src/features/casting/data/cast_media_server_host.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/casting/data/navidrome_native_client.dart'
    show ApiKeyCheck;
import 'package:navis/src/features/casting/data/station_stream_resolver.dart'
    show StationNotCastable;
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart'
    show RendererErrorKind, RendererException;
import 'package:navis/src/features/casting/data/upnp/ssdp_io.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_discovery.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart';
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:upnp_client/upnp_client.dart' show ProtocolInfo;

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

  /// Holds topology replies (computed first, delivered when it completes).
  Completer<void>? zgsGate;

  /// Answers topology reads instead of [zgs] while set.
  Object? Function()? zgsHook;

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
    final answer = zgsHook?.call() ?? zgs[renderer.udn];
    await zgsGate?.future;
    if (answer is String) return answer;
    if (answer is Error) throw answer;
    throw StateError('no topology scripted');
  }
}

class _Session extends FakeSession {
  var liveRegistrations = 0;

  @override
  Uri registerLiveUpstream(Uri uri, {void Function(String title)? onIcyTitle}) {
    liveRegistrations++;
    return super.registerLiveUpstream(uri, onIcyTitle: onIcyTitle);
  }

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
    Duration poll = const Duration(hours: 1),
    Duration groupSettle = const Duration(milliseconds: 20),
    Duration handOverCap = const Duration(seconds: 4),
    this.makeRender,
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
      makeRender: makeRender,
      renderOs: () => true,
      switchOutput: (remote, {position, play}) async {
        switches.add((remote: remote != null, play: play));
        if (remote != null) decks.add(remote());
      },
      mp3Url: (item) => Uri.parse(
        'https://srv/stream?id=${item.id}&format=mp3&t=TOKEN123&s=SALT456',
      ),
      reacquireLocks: () {},
      releaseLocks: () {},
      radioMode: () async* {
        yield false;
        yield* radio.stream;
      },
      radioNow: () => false,
      isIOS: isIOS,
      settleCap: settleCap,
      sonosIo: io,
      sonosPoll: poll,
      groupSettle: groupSettle,
      handOverCap: handOverCap,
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
            required servedBytes,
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
              servedBytes: servedBytes,
            );
          },
    );
    controller.notices.listen(notices.add);
  }

  final bool isIOS;
  final Future<RenderCache> Function()? makeRender;
  final decks = <NavisPlayer>[];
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

  /// Rooms that answer the first Sonos generation.
  final s1 = <String>{};

  /// The household as [groups] (coordinator first), answered by every room.
  void topo(List<List<Speaker>> groups) {
    final payload = zgsPayload([
      for (final g in groups)
        (
          coordinator: g.first.rincon,
          members: [for (final x in g) (x.rincon, x.room, x.ip)],
        ),
    ], s1: s1);
    for (final x in speakers) {
      io.zgs[x.id] = payload;
    }
  }

  /// Living coordinates Living + Kitchen; Bath is alone (or joins them).
  void house({String? coordinator, bool bathJoins = false}) {
    final c = coordinator ?? living.rincon;
    final payload = zgsPayload([
      (
        coordinator: c,
        members: [
          if (c == living.rincon) (living.rincon, 'Living', living.ip),
          (kitchen.rincon, 'Kitchen', kitchen.ip),
          if (c != living.rincon) (living.rincon, 'Living', living.ip),
          if (bathJoins) (bath.rincon, 'Bath', bath.ip),
        ],
      ),
      if (!bathJoins)
        (coordinator: bath.rincon, members: [(bath.rincon, 'Bath', bath.ip)]),
    ], s1: s1);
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
    Duration poll = const Duration(hours: 1),
    Duration handOverCap = const Duration(seconds: 4),
    Future<RenderCache> Function()? makeRender,
  }) async {
    final r = SonosRig(
      isIOS: isIOS,
      settleCap: settleCap,
      unlisted: unlisted,
      seedKitchen: seedKitchen,
      poll: poll,
      handOverCap: handOverCap,
      makeRender: makeRender,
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
    expect(s.capabilities.groups, isTrue);
    expect(s.capabilities.memberVolume, isTrue);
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
    // Not even once the app resumes and reads the level it reports.
    r.living.t.log.clear();
    r.controller
      ..onLifecycle(AppLifecycleState.paused)
      ..onLifecycle(AppLifecycleState.resumed);
    await until(() => r.living.t.calls('GetGroupVolume').isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 100));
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

  test('c: a room cast alone follows its own volume buttons', () async {
    final r = await make(poll: const Duration(milliseconds: 100));
    r.io.zgs.updateAll((_, _) => StateError('501'));
    await r.controller.connect(r.kitchen.id);
    r.kitchen.t.groupVolume = 10;
    await until(() => r.controller.session.volume == 0.1);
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

  test('f: the diagnostics state lists the UPnP-off notice', () async {
    final r = await make();
    r.io.forbidden.add(r.kitchen.rincon);
    await r.controller.connect(r.kitchen.id);
    expect(castStateJson(r.controller)['notices'], ['SonosUpnpDisabled']);
  });

  test('f: the diagnostics notice list keeps the last 50', () async {
    final r = await make();
    r.io.forbidden.add(r.kitchen.rincon);
    for (var i = 0; i < 55; i++) {
      await r.controller.connect(r.kitchen.id);
    }
    expect(r.controller.debugNotices, hasLength(50));
  });

  test('f: UPnP switched off is one notice and no session', () async {
    final r = await make();
    r.io.forbidden.add(r.kitchen.rincon);
    await r.controller.connect(r.kitchen.id);
    expect(r.notices.map((n) => n.runtimeType), [SonosUpnpDisabled]);
    expect((r.notices.single as SonosUpnpDisabled).deviceName, 'Kitchen');
    expect(r.controller.debugNotices, ['SonosUpnpDisabled']);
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

  group('render path needs a WAV-accepting sink (BE-35)', () {
    late Directory dir;
    setUp(() {
      final tmp = Platform.environment['TMPDIR'] ?? Directory.systemTemp.path;
      dir = Directory(tmp).createTempSync('sonos_render_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
    });

    // Never finishes a render until cancelled: only the caps matter here.
    Future<RenderedTrack> hang({
      required String input,
      required File out,
      required RenderSpec spec,
      required Duration sourceDuration,
      required Future<void> cancel,
    }) {
      final done = Completer<RenderedTrack>();
      unawaited(
        cancel.then((_) {
          if (!done.isCompleted) done.completeError(RenderCancelled());
        }),
      );
      return done.future;
    }

    Future<SonosRig> rig(String sink) async {
      final r = await make(
        makeRender: () async => RenderCache.session(
          dir,
          render: hang,
          freeBytes: (_) async => null,
        ),
      );
      r.living.t.sink = sink;
      return r;
    }

    test('a sink without WAV: not renderable, no crossfade', () async {
      final r = await rig(
        'http-get:*:audio/mpeg:*,http-get:*:audio/flac:*,'
        'http-get:*:audio/mp4:*',
      );
      await r.controller.connect(r.kitchen.id);
      await pumpEventQueue();
      final c = r.controller.session.capabilities;
      expect((c.renderable, c.crossfade), (false, false));
      await r.controller.disconnect();
    });

    test('a sink listing audio/x-wav stays renderable', () async {
      final r = await rig('http-get:*:audio/mpeg:*,http-get:*:audio/x-wav:*');
      await r.controller.connect(r.kitchen.id);
      await pumpEventQueue();
      final c = r.controller.session.capabilities;
      expect((c.renderable, c.crossfade), (true, true));
      await r.controller.disconnect();
    });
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
    expect(r.controller.debugNotices, ['HandedBackAfterFailure']);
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

  test(
    'overtaken: a stale 403 ends no newer session and says nothing',
    () async {
      final r = await make();
      r.io.forbidden.add(r.kitchen.rincon);
      r.io.gate = Completer<void>();
      r.io.gated.add(r.kitchen.rincon);
      final before = r.io.fetched.length;
      final stale = r.controller.connect(r.kitchen.id);
      await until(() => r.io.fetched.length > before);
      // Living's own connect checks Kitchen too: both held on the same gate.
      final fresh = r.controller.connect(r.living.id);
      await until(
        () =>
            r.io.fetched.skip(before).where((u) => u == r.kitchen.at).length >=
            2,
      );
      r.io.gate!.complete();
      await stale;
      await fresh;
      expect(r.controller.session.status, CastStatus.casting);
      expect(r.controller.session.device?.id, r.living.id);
      expect(r.notices, isEmpty);
    },
  );

  test(
    'overtaken: a disconnect during the sink read never opens a host',
    () async {
      final r = await make();
      r.living.t.holds['GetProtocolInfo'] = const Duration(milliseconds: 300);
      final connecting = r.controller.connect(r.kitchen.id);
      await until(() => r.living.t.log.contains('GetProtocolInfo'));
      await r.controller.disconnect();
      await connecting;
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.opens, isEmpty);
      expect(r.switches, isEmpty);
    },
  );

  group('topology poll and member volume', () {
    const fast = Duration(milliseconds: 100);
    const slow = Duration(milliseconds: 700);

    /// The session states from now on (after the station listener's first
    /// event, which re-emits the connect state).
    Future<List<CastSessionState>> record(SonosRig r) async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final seen = <CastSessionState>[];
      r.controller.sessionChanges.listen(seen.add);
      return seen;
    }

    test('a: a joined room appears in members, peers and the group', () async {
      final r = await make(poll: fast);
      r.io.forbidden.add(r.bath.rincon);
      await r.controller.connect(r.kitchen.id);
      expect(r.controller.session.members, hasLength(2));
      expect(r.peers, {'127.0.0.11', '127.0.0.12'});
      r.io.forbidden.clear();
      r.house(bathJoins: true);
      await until(() => r.controller.session.members.length == 3);
      expect(r.peers, {'127.0.0.11', '127.0.0.12', '127.0.0.13'});
      final s = r.controller.session;
      expect(s.members.last.deviceId, r.bath.id);
      expect(s.device?.group?.memberIds, contains(r.bath.id));
      expect(s.device?.group?.coordinatorId, r.living.id);
      expect(
        r.controller.diagnostics!['topologyPolls'],
        greaterThanOrEqualTo(1),
      );
    });

    test('a: a new coordinator updates the group and the volume', () async {
      final r = await make(poll: fast);
      r.kitchen.t.outputFixed = true;
      await r.controller.connect(r.kitchen.id);
      expect(r.controller.session.capabilities.volume, isTrue);
      r.house(coordinator: r.kitchen.rincon);
      await until(
        () => r.controller.session.device?.group?.coordinatorId == r.kitchen.id,
      );
      expect(r.controller.session.capabilities.volume, isFalse);
      expect(r.controller.session.capabilities.memberVolume, isTrue);
      r.kitchen.t.outputFixed = false;
    });

    test('a: the group volume follows the speakers', () async {
      final r = await make(poll: fast);
      await r.controller.connect(r.kitchen.id);
      r.living.t.groupVolume = 77;
      r.kitchen.t.volume = 41;
      await until(() => r.controller.session.volume == 0.77);
      await until(() => r.controller.session.members.last.volume == 0.41);
    });

    test('b: a reply held across a disconnect changes nothing', () async {
      final r = await make(poll: fast);
      r.io.forbidden.add(r.bath.rincon);
      await r.controller.connect(r.kitchen.id);
      final seen = await record(r);
      final reads = r.io.zgsCalls.length;
      r.io.zgsGate = Completer<void>();
      await until(() => r.io.zgsCalls.length > reads);
      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(r.io.zgsCalls.length, reads + 1, reason: 'one tick in flight');
      await r.controller.disconnect();
      // The held reply would verify a new room, move peers and read volumes.
      r.io.forbidden.clear();
      r.house(bathJoins: true);
      String snapshot() => [
        seen.length,
        r.session.peers.length,
        r.io.fetched.length,
        for (final s in r.speakers) s.t.log.length,
      ].join(',');
      final before = snapshot();
      r.io.zgsGate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(snapshot(), before);
      expect(r.controller.session.status, CastStatus.idle);
    });

    test('b: dispose with a reply held is silent too', () async {
      final r = await make(poll: fast);
      await r.controller.connect(r.kitchen.id);
      r.io.zgsGate = Completer<void>();
      final reads = r.io.zgsCalls.length;
      await until(() => r.io.zgsCalls.length > reads);
      r.controller.dispose();
      final peers = r.session.peers.length;
      r.house(bathJoins: true);
      r.io.zgsGate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(r.session.peers.length, peers);
    });

    test('c: a group volume write beats a poll already reading', () async {
      final r = await make(poll: fast);
      await r.controller.connect(r.kitchen.id);
      final seen = await record(r);
      r.living.t.delays['GetGroupVolume'] = slow;
      await until(() => !r.living.t.delays.containsKey('GetGroupVolume'));
      await r.controller.setVolume(0.8);
      expect(r.living.t.groupVolume, 80);
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(seen.map((s) => s.volume), everyElement(0.8));
      expect(r.controller.session.volume, 0.8);
    });

    test('c: a member write beats a poll already reading', () async {
      final r = await make(poll: fast);
      r.kitchen.t.volume = 35;
      await r.controller.connect(r.kitchen.id);
      final seen = await record(r);
      r.kitchen.t.delays['GetVolume'] = slow;
      await until(() => !r.kitchen.t.delays.containsKey('GetVolume'));
      await r.controller.setMemberVolume(r.kitchen.id, 0.7);
      await Future<void>.delayed(const Duration(milliseconds: 900));
      final volumes = [
        for (final s in seen)
          s.members.where((m) => m.deviceId == r.kitchen.id).single.volume,
      ];
      expect(volumes, isNotEmpty);
      expect(volumes, everyElement(0.7));
    });

    test(
      'e: a peer keeps the verified address when discovery moves it',
      () async {
        final r = await make(poll: fast);
        await r.controller.connect(r.kitchen.id);
        expect(r.peers, {'127.0.0.11', '127.0.0.12', '127.0.0.13'});
        // Discovery now lists Bath elsewhere; nobody verified that address.
        final moved = Speaker(r.bath.rincon, 'Bath', '127.0.0.23');
        await moved.t.start();
        addTearDown(moved.t.stop);
        r.io.speakers.add(moved);
        final payload = zgsPayload([
          (
            coordinator: r.living.rincon,
            members: [
              (r.living.rincon, 'Living', r.living.ip),
              (r.kitchen.rincon, 'Kitchen', r.kitchen.ip),
            ],
          ),
          (
            coordinator: r.bath.rincon,
            members: [(r.bath.rincon, 'Bath', moved.ip)],
          ),
        ]);
        r.io.zgs.updateAll((_, _) => payload);
        await r.controller.startDiscovery();
        expect(
          r.controller.discovery.devices.map((d) => d.id),
          contains(r.bath.id),
        );
        final reads = r.io.zgsCalls.length;
        await until(() => r.io.zgsCalls.length >= reads + 3);
        expect(r.peers, {'127.0.0.11', '127.0.0.12', '127.0.0.13'});
      },
    );

    test(
      'f: a group write that finishes after a reconnect is dropped',
      () async {
        final r = await make();
        await r.controller.connect(r.kitchen.id);
        r.living.t.holds['SetGroupVolume'] = const Duration(milliseconds: 3500);
        var done = false;
        final write = r.controller
            .setVolume(0.9)
            .whenComplete(() => done = true);
        await until(() => r.living.t.log.last == 'SetGroupVolume:90');
        await r.controller.disconnect();
        await r.controller.connect(r.kitchen.id);
        expect(done, isFalse, reason: 'the write is still in flight');
        final seen = await record(r);
        await write;
        expect(seen, isEmpty);
        expect(r.controller.session.volume, 0.3);
      },
    );

    test(
      'g: a coordinator that gains a volume shows the group volume',
      () async {
        final r = await make(poll: fast);
        r.living.t
          ..outputFixed = true
          ..groupVolume = 40;
        r.kitchen.t.groupVolume = 40;
        await r.controller.connect(r.kitchen.id);
        expect(r.controller.session.capabilities.volume, isFalse);
        final seen = await record(r);
        r.house(coordinator: r.kitchen.rincon);
        await until(() => r.controller.session.capabilities.volume);
        final first = seen.firstWhere((s) => s.capabilities.volume);
        expect(first.volume, 0.4);
      },
    );

    test('g: volumes unread at connect are not adjustable until a poll reads '
        'them', () async {
      final r = await make(poll: fast);
      r.living.t.faults['GetGroupVolume'] = List.filled(
        40,
        501,
        growable: true,
      );
      r.kitchen.t.faults['GetVolume'] = List.filled(40, 501, growable: true);
      await r.controller.connect(r.kitchen.id);
      var s = r.controller.session;
      expect(s.capabilities.volume, isFalse);
      expect(s.members.map((m) => m.fixedVolume), [false, true]);
      final seen = await record(r);
      await r.controller.stepVolume(-1);
      await r.controller.setMemberVolume(r.kitchen.id, 0.95);
      expect(r.living.t.calls('SetGroupVolume'), isEmpty);
      expect(r.kitchen.t.calls('SetVolume'), isEmpty);
      r.living.t.faults.remove('GetGroupVolume');
      r.kitchen.t.faults.remove('GetVolume');
      await until(() {
        s = r.controller.session;
        return s.capabilities.volume && !s.members.last.fixedVolume;
      });
      expect(s.volume, 0.3);
      expect(
        seen.where((s) => s.capabilities.volume && s.volume != 0.3),
        isEmpty,
      );
    });

    test('h: a room turned up right after a group set counts for the next '
        'step', () async {
      final r = await make();
      await r.controller.connect(r.kitchen.id);
      await r.controller.setVolume(0.1);
      await r.controller.setMemberVolume(r.kitchen.id, 0.6);
      r.living.t.groupVolume = 40;
      await r.controller.stepVolume(1);
      expect(r.living.t.calls('SetGroupVolume').last, 'SetGroupVolume:45');
    });

    test('h: after a group operation the level written before it no longer '
        'counts', () async {
      final r = await make();
      await r.controller.connect(r.kitchen.id);
      await r.controller.setVolume(0.1);
      r.bath.t.after['SetAVTransportURI'] = () {
        r.house(bathJoins: true);
        r.living.t.groupVolume = 40;
      };
      await r.controller.joinGroup(r.bath.id);
      expect(r.controller.session.volume, 0.4);
      await r.controller.stepVolume(1);
      expect(r.living.t.calls('SetGroupVolume').last, 'SetGroupVolume:45');
    });

    test('h: a refused group set is not taken for the level', () async {
      final r = await make();
      await r.controller.connect(r.kitchen.id);
      r.living.t.faults['SetGroupVolume'] = [501];
      await r.controller.setVolume(0.9);
      expect(r.controller.session.volume, 0.3);
      await r.controller.stepVolume(-1);
      expect(r.living.t.groupVolume, 25);
    });

    test('h: a poll right after a group set never raises it', () async {
      final r = await make(poll: fast);
      await r.controller.connect(r.kitchen.id);
      await r.controller.setVolume(0.1);
      final seen = await record(r);
      r.living.t.groupVolume = 40;
      r.kitchen.t.volume = 41;
      await until(() => r.controller.session.members.last.volume == 0.41);
      expect(seen.map((s) => s.volume), everyElement(0.1));
    });

    test('h: a step counts from the level another app left', () async {
      final r = await make();
      await r.controller.connect(r.kitchen.id);
      r.living.t.groupVolume = 10;
      await r.controller.stepVolume(-1);
      expect(r.living.t.calls('SetGroupVolume'), ['SetGroupVolume:5']);
    });

    test('h: writes are read back once, after the last one settles', () async {
      final r = await make();
      await r.controller.connect(r.kitchen.id);
      r.kitchen.t.volume = 41;
      final reads = r.io.zgsCalls.length;
      for (final v in [0.5, 0.6, 0.7, 0.8]) {
        await r.controller.setVolume(v);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(r.io.zgsCalls.length, reads, reason: 'no read during the drag');
      await until(() => r.controller.session.members.last.volume == 0.41);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(r.io.zgsCalls.length, reads + 1, reason: 'one read, at the end');
    });

    test(
      'h: a key burst writes the group volume only, to the last target',
      () async {
        final r = await make();
        await r.controller.connect(r.kitchen.id);
        final writes = [for (var i = 0; i < 4; i++) r.controller.stepVolume(1)];
        await Future.wait(writes);
        final sets = r.living.t.calls('SetGroupVolume');
        expect(sets.length, lessThan(4));
        expect(sets.last, 'SetGroupVolume:50');
        for (final s in r.speakers) {
          expect(s.t.calls('SetVolume'), isEmpty);
        }
      },
    );

    test('h: a member write is read back too', () async {
      final r = await make();
      await r.controller.connect(r.kitchen.id);
      r.living.t.groupVolume = 66;
      await r.controller.setMemberVolume(r.kitchen.id, 0.5);
      await until(() => r.controller.session.volume == 0.66);
    });

    test('d: a member volume touches only that room', () async {
      final r = await make();
      await r.controller.connect(r.kitchen.id);
      await r.controller.setMemberVolume(r.kitchen.id, 1.5);
      expect(r.kitchen.t.calls('SetVolume'), ['SetVolume:100']);
      expect(r.living.t.calls('SetVolume'), isEmpty);
      for (final s in r.speakers) {
        expect(s.t.calls('SetGroupVolume'), isEmpty);
        expect(s.t.calls('SnapshotGroupVolume'), isEmpty);
      }
      final members = r.controller.session.members;
      expect(members.last.volume, 1.0);
      expect(members.first.volume, 0.2);
      expect(r.controller.session.volume, 0.3);
    });

    test('d: a fixed room and an unknown room are left alone', () async {
      final r = await make();
      r.kitchen.t.outputFixed = true;
      await r.controller.connect(r.kitchen.id);
      await r.controller.setMemberVolume(r.kitchen.id, 0.5);
      await r.controller.setMemberVolume('uuid:RINCON_NOPE', 0.5);
      await r.controller.setMemberVolume(r.bath.id, 0.5);
      for (final s in r.speakers) {
        expect(s.t.calls('SetVolume'), isEmpty);
      }
      await r.controller.disconnect();
      await r.controller.setMemberVolume(r.living.id, 0.5);
      expect(r.living.t.calls('SetVolume'), isEmpty);
    });

    test('d: a write that finishes after a reconnect is dropped', () async {
      final r = await make();
      await r.controller.connect(r.kitchen.id);
      r.kitchen.t.holds['SetVolume'] = const Duration(milliseconds: 1500);
      var done = false;
      final write = r.controller
          .setMemberVolume(r.kitchen.id, 0.9)
          .whenComplete(() => done = true);
      await until(() => r.kitchen.t.log.last == 'SetVolume:90');
      await r.controller.disconnect();
      await r.controller.connect(r.kitchen.id);
      expect(done, isFalse, reason: 'the write is still in flight');
      final seen = await record(r);
      await write;
      expect(seen, isEmpty);
    });
  });

  group('group operations', () {
    const delegate = 'DelegateGroupCoordinationTo';
    const become = 'BecomeCoordinatorOfStandaloneGroup';
    final queueOps = RegExp(
      '^(SetAVTransportURI|AddURIToQueue|RemoveAllTracksFromQueue|'
      'RemoveTrackRangeFromQueue|Seek|Play|Pause|Stop)',
    );

    List<String> ids(CastSessionState s) => [
      for (final m in s.members) m.deviceId,
    ];
    int soap(SonosRig r) => r.speakers.fold(0, (a, s) => a + s.t.log.length);

    Future<SonosRig> connected(
      Speaker Function(SonosRig) room, {
      bool bathJoins = false,
    }) async {
      final r = await make();
      if (bathJoins) r.house(bathJoins: true);
      await r.controller.connect(room(r).id);
      expect(r.controller.session.status, CastStatus.casting);
      return r;
    }

    /// The speaker moves its queue to [to] when the delegate lands.
    void takesOver(
      SonosRig r,
      Speaker from,
      Speaker to,
      List<List<Speaker>> after,
    ) {
      from.t.after[delegate] = () {
        to.t.takeOver(from.t);
        from.t.leaveEmpty();
        r.topo(after);
      };
    }

    test('1: a join sends one x-rincon pointer to the joiner only', () async {
      final r = await connected((r) => r.living);
      r.bath.t.after['SetAVTransportURI'] = () => r.house(bathJoins: true);
      await r.controller.joinGroup(r.bath.id);
      expect(r.bath.t.calls('SetAVTransportURI'), [
        'SetAVTransportURI:x-rincon:${r.living.rincon}',
      ]);
      final s = r.controller.session;
      expect(ids(s), contains(r.bath.id));
      expect(s.device?.group?.memberIds, contains(r.bath.id));
      expect(r.peers, contains('127.0.0.13'));
      expect(r.bath.t.log.where(queueOps.hasMatch).length, 1);
      expect(s.capabilities.groups, isTrue);
    });

    test(
      '1: a join with the topology one read late still shows the room',
      () async {
        final r = await connected((r) => r.living);
        final stale = r.io.zgs[r.living.id]!;
        r.bath.t.after['SetAVTransportURI'] = () {
          r.house(bathJoins: true);
          var reads = 0;
          r.io.zgsHook = () => ++reads <= 1 ? stale : null;
        };
        await r.controller.joinGroup(r.bath.id);
        expect(ids(r.controller.session), contains(r.bath.id));
      },
    );

    test('2: a member leaves; the coordinator is untouched', () async {
      final r = await connected((r) => r.kitchen);
      await r.load();
      final before = r.living.t.log.length;
      r.kitchen.t.after[become] = () => r.topo([
        [r.living],
        [r.kitchen],
        [r.bath],
      ]);
      await r.controller.leaveGroup(r.kitchen.id);
      expect(r.kitchen.t.calls(become), [become]);
      expect(r.living.t.log.skip(before).where(queueOps.hasMatch), isEmpty);
      final s = r.controller.session;
      expect(s.status, CastStatus.casting);
      expect(ids(s), [r.living.id]);
      expect(s.device?.id, r.living.id, reason: 'the connected room left');
    });

    test('3: the coordinator leaves; the session follows the queue', () async {
      final r = await connected((r) => r.living);
      await r.load();
      takesOver(r, r.living, r.kitchen, [
        [r.kitchen],
        [r.living],
        [r.bath],
      ]);
      await r.controller.leaveGroup(r.living.id);
      expect(
        r.living.t.bodies[delegate],
        containsPair('NewCoordinator', r.kitchen.rincon),
      );
      expect(r.living.t.bodies[delegate], containsPair('RejoinGroup', '0'));
      final s = r.controller.session;
      expect(s.device?.id, r.kitchen.id);
      expect(s.device?.group?.coordinatorId, r.kitchen.id);
      expect(ids(s), [r.kitchen.id]);
      expect(r.controller.diagnostics!['coordinatorChanges'], 1);
      await r.transport.pause();
      expect(r.kitchen.t.calls('Pause'), hasLength(1));
      expect(r.living.t.calls('Pause'), isEmpty);
      expect(r.notices, isEmpty);
      expect(
        r.switches.where((x) => !x.remote),
        isEmpty,
        reason: 'no hand-back',
      );
      // A9: the moved session device still takes member volume and ends.
      await r.controller.setMemberVolume(r.kitchen.id, 0.4);
      expect(r.kitchen.t.calls('SetVolume'), ['SetVolume:40']);
      await r.controller.disconnect();
      expect(r.controller.session.status, CastStatus.idle);
    });

    test('3: where the queue stays the session stays', () async {
      final r = await connected((r) => r.living);
      await r.load();
      r.living.t.after[delegate] = () => r.topo([
        [r.living],
        [r.kitchen],
        [r.bath],
      ]);
      await r.controller.leaveGroup(r.living.id);
      final s = r.controller.session;
      expect(s.status, CastStatus.casting);
      expect(s.device?.id, r.living.id);
      expect(ids(s), [r.living.id]);
    });

    test('3: the topology one read late still follows the queue', () async {
      final r = await connected((r) => r.living);
      await r.load();
      var reads = 0;
      final stale = r.io.zgs[r.living.id]!;
      final fresh = zgsPayload([
        (
          coordinator: r.kitchen.rincon,
          members: [(r.kitchen.rincon, 'Kitchen', r.kitchen.ip)],
        ),
        (
          coordinator: r.living.rincon,
          members: [(r.living.rincon, 'Living', r.living.ip)],
        ),
        (
          coordinator: r.bath.rincon,
          members: [(r.bath.rincon, 'Bath', r.bath.ip)],
        ),
      ]);
      // The first read after the delegate still shows the old household.
      r.living.t.after[delegate] = () {
        r.kitchen.t.takeOver(r.living.t);
        r.living.t.leaveEmpty();
        r.io.zgsHook = () => ++reads <= 2 ? stale : fresh;
      };
      await r.controller.leaveGroup(r.living.id);
      await r.transport.pause();
      expect(r.kitchen.t.calls('Pause'), hasLength(1));
      expect(r.controller.session.device?.id, r.kitchen.id);
    });

    test('3: a leave with no room to take the group is refused', () async {
      final r = await make(unlisted: {'RINCON_KITCHEN01400'}, rooms: 2);
      await r.controller.connect(r.living.id);
      final asked = soap(r);
      await expectLater(
        r.controller.leaveGroup(r.living.id),
        throwsA(isA<RendererException>()),
      );
      expect(soap(r), asked);
    });

    test(
      '4: a join does not wait for a pending load; the load completes',
      () async {
        final r = await connected((r) => r.living);
        r.living.t.holds['AddURIToQueue'] = const Duration(milliseconds: 700);
        r.bath.t.after['SetAVTransportURI'] = () => r.house(bathJoins: true);
        var loaded = false;
        final load = r.load().whenComplete(() => loaded = true);
        await until(
          () => r.living.t.log.any((c) => c.startsWith('AddURIToQueue')),
        );
        await r.controller.joinGroup(r.bath.id);
        expect(loaded, isFalse);
        expect(r.bath.t.calls('SetAVTransportURI'), hasLength(1));
        await load;
        expect(r.living.t.queue, hasLength(1));
      },
    );

    test('4: a coordinator leave waits for a pending load', () async {
      final r = await connected((r) => r.living);
      r.living.t.holds['AddURIToQueue'] = const Duration(milliseconds: 500);
      takesOver(r, r.living, r.kitchen, [
        [r.kitchen],
        [r.living],
        [r.bath],
      ]);
      final load = r.load();
      await until(
        () => r.living.t.log.any((c) => c.startsWith('AddURIToQueue')),
      );
      final leave = r.controller.leaveGroup(r.living.id);
      await Future.wait([load, leave]);
      final log = r.living.t.log;
      expect(
        log.indexWhere((c) => c.startsWith(delegate)),
        greaterThan(log.indexOf('Seek:TRACK_NR 1')),
      );
      expect(r.kitchen.t.queue, hasLength(1));
    });

    test(
      'A8: two queued leaves: the second reads the topology after the first',
      () async {
        final r = await connected((r) => r.living, bathJoins: true);
        await r.load();
        takesOver(r, r.living, r.kitchen, [
          [r.kitchen, r.bath],
          [r.living],
        ]);
        takesOver(r, r.kitchen, r.bath, [
          [r.bath],
          [r.kitchen],
          [r.living],
        ]);
        final a = r.controller.leaveGroup(r.living.id);
        final b = r.controller.leaveGroup(r.kitchen.id);
        await Future.wait([a, b]);
        expect(
          r.kitchen.t.bodies[delegate],
          containsPair('NewCoordinator', r.bath.rincon),
        );
        expect(r.controller.session.device?.id, r.bath.id);
      },
    );

    test(
      'A1: a disconnect during the delegate stops the room that plays',
      () async {
        final r = await connected((r) => r.living);
        await r.load();
        takesOver(r, r.living, r.kitchen, [
          [r.kitchen],
          [r.living],
          [r.bath],
        ]);
        r.living.t.delays[delegate] = const Duration(milliseconds: 300);
        final leave = r.controller.leaveGroup(r.living.id);
        await until(() => r.living.t.calls(delegate).isNotEmpty);
        await r.controller.disconnect();
        await leave;
        expect(r.kitchen.t.calls('Stop'), isNotEmpty);
        expect(r.living.t.calls('Stop'), isEmpty);
      },
    );

    test('5: S1 into an S2 group is refused with no SOAP at all', () async {
      final r = await connected((r) => r.living);
      r.s1.add(r.bath.rincon);
      r.house();
      final asked = soap(r);
      await expectLater(
        r.controller.joinGroup(r.bath.id),
        throwsA(
          isA<RendererException>().having(
            (e) => e.kind,
            'kind',
            RendererErrorKind.rejected,
          ),
        ),
      );
      expect(r.bath.t.log, isEmpty);
      expect(soap(r), asked);
    });

    test('6: a member volume after a join is the room alone', () async {
      final r = await connected((r) => r.living);
      r.bath.t.after['SetAVTransportURI'] = () => r.house(bathJoins: true);
      await r.controller.joinGroup(r.bath.id);
      await r.controller.setMemberVolume(r.bath.id, 0.5);
      expect(r.bath.t.calls('SetVolume'), ['SetVolume:50']);
      for (final s in r.speakers) {
        expect(s.t.calls('SetGroupVolume'), isEmpty);
        expect(s.t.calls('SnapshotGroupVolume'), isEmpty);
      }
    });

    for (final dispose in [false, true]) {
      test(
        '7a: a ${dispose ? 'dispose' : 'disconnect'} while the topology is read sends and emits nothing',
        () async {
          final r = await connected((r) => r.living);
          final seen = <CastSessionState>[];
          final gate = r.io.zgsGate = Completer<void>();
          final op = r.controller.joinGroup(r.bath.id);
          await Future<void>.delayed(const Duration(milliseconds: 50));
          if (dispose) {
            r.controller.dispose();
          } else {
            await r.controller.disconnect();
            r.controller.sessionChanges.listen(seen.add);
          }
          gate.complete();
          await op;
          expect(r.bath.t.log, isEmpty);
          expect(seen, isEmpty);
        },
      );
    }

    test(
      '7b: a disconnect during the join SOAP: no refresh, no emit',
      () async {
        final r = await connected((r) => r.living);
        r.bath.t.delays['SetAVTransportURI'] = const Duration(
          milliseconds: 300,
        );
        final op = r.controller.joinGroup(r.bath.id);
        await until(() => r.bath.t.calls('SetAVTransportURI').isNotEmpty);
        await r.controller.disconnect();
        final reads = r.io.zgsCalls.length;
        final seen = <CastSessionState>[];
        r.controller.sessionChanges.listen(seen.add);
        await op;
        expect(r.io.zgsCalls.length, reads);
        expect(seen, isEmpty);
      },
    );

    test('7c: a tick that read before the join is dropped', () async {
      final r = await make(poll: const Duration(milliseconds: 200));
      await r.controller.connect(r.living.id);
      final reads = r.io.zgsCalls.length;
      final gate = r.io.zgsGate = Completer<void>();
      await until(() => r.io.zgsCalls.length > reads);
      r.io.zgsGate = null;
      r.bath.t.after['SetAVTransportURI'] = () => r.house(bathJoins: true);
      final op = r.controller.joinGroup(r.bath.id);
      await until(() => r.bath.t.calls('SetAVTransportURI').isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      // The stale tick would differ from the session (a changed volume), so
      // it would emit the pre-join members.
      r.kitchen.t.volume = 77;
      final seen = <CastSessionState>[];
      r.controller.sessionChanges.listen(seen.add);
      gate.complete();
      await op;
      final s = r.controller.session;
      expect(ids(s), contains(r.bath.id));
      expect(s.device?.group?.memberIds, contains(r.bath.id));
      expect(seen, isNotEmpty);
      for (final x in seen) {
        expect(ids(x), contains(r.bath.id));
        expect(x.device?.group?.memberIds, contains(r.bath.id));
      }
    });

    test('8: joining a room already in the group sends nothing', () async {
      final r = await connected((r) => r.living);
      final asked = soap(r);
      for (final id in [r.living.id, r.kitchen.id]) {
        await r.controller.joinGroup(id);
      }
      expect(soap(r), asked);
    });

    test('8: unknown, invisible and unverified rooms are refused', () async {
      final r = await make(unlisted: {'RINCON_BATH01400'}, rooms: 2);
      final payload = zgsPayload([
        (
          coordinator: r.living.rincon,
          members: [
            (r.living.rincon, 'Living', r.living.ip),
            (r.kitchen.rincon, 'Kitchen', r.kitchen.ip),
            ('RINCON_SUB01400', '~Sub', '127.0.0.14'),
          ],
        ),
        (
          coordinator: r.bath.rincon,
          members: [(r.bath.rincon, 'Bath', r.bath.ip)],
        ),
      ]);
      for (final x in r.speakers) {
        r.io.zgs[x.id] = payload;
      }
      await r.controller.connect(r.living.id);
      final asked = soap(r);
      for (final id in [
        'uuid:RINCON_NOPE',
        'uuid:RINCON_SUB01400',
        r.bath.id,
      ]) {
        await expectLater(
          r.controller.joinGroup(id),
          throwsA(isA<RendererException>()),
          reason: id,
        );
      }
      expect(soap(r), asked);
    });

    for (final code in [800, 712, 701]) {
      test('8: a joiner fault $code is rethrown after one re-read', () async {
        final r = await connected((r) => r.living);
        r.bath.t.faults['SetAVTransportURI'] = [code];
        final before = r.controller.session.members;
        final reads = r.io.zgsCalls.length;
        await expectLater(
          r.controller.joinGroup(r.bath.id),
          throwsA(isA<RendererException>().having((e) => e.code, 'code', code)),
        );
        expect(
          r.io.zgsCalls.length - reads,
          2,
          reason: 'the op and one re-read',
        );
        expect(r.controller.session.members, before);
      });
    }

    test(
      '8: the last room of a group cannot leave; no session, no-op',
      () async {
        final r = await make();
        await r.controller.joinGroup(r.bath.id);
        await r.controller.leaveGroup(r.bath.id);
        await r.controller.connect(r.bath.id);
        await r.controller.leaveGroup(r.bath.id);
        expect(r.bath.t.calls(become), isEmpty);
        expect(r.living.t.log, isEmpty);
      },
    );

    test(
      'A10: a delegate timeout with the group changed is no failure',
      () async {
        final r = await make(handOverCap: const Duration(milliseconds: 200));
        await r.controller.connect(r.living.id);
        await r.load();
        takesOver(r, r.living, r.kitchen, [
          [r.kitchen],
          [r.living],
          [r.bath],
        ]);
        r.living.t.delays[delegate] = const Duration(milliseconds: 500);
        await r.controller.leaveGroup(r.living.id);
      },
    );

    test(
      'A10: a delegate timeout with the group unchanged is rethrown',
      () async {
        final r = await make(handOverCap: const Duration(milliseconds: 200));
        await r.controller.connect(r.living.id);
        await r.load();
        r.living.t.delays[delegate] = const Duration(milliseconds: 500);
        await expectLater(
          r.controller.leaveGroup(r.living.id),
          throwsA(
            isA<RendererException>().having(
              (e) => e.kind,
              'kind',
              RendererErrorKind.timeout,
            ),
          ),
        );
      },
    );

    test('N3: another change in the group is not the expected one', () async {
      final r = await connected((r) => r.living);
      // The first read after the join shows somebody else leaving (Kitchen);
      // only the later ones show the joiner.
      final other = zgsPayload([
        (
          coordinator: r.living.rincon,
          members: [(r.living.rincon, 'Living', r.living.ip)],
        ),
        (
          coordinator: r.bath.rincon,
          members: [(r.bath.rincon, 'Bath', r.bath.ip)],
        ),
        (
          coordinator: r.kitchen.rincon,
          members: [(r.kitchen.rincon, 'Kitchen', r.kitchen.ip)],
        ),
      ]);
      r.bath.t.after['SetAVTransportURI'] = () {
        r.house(bathJoins: true);
        var reads = 0;
        r.io.zgsHook = () => ++reads <= 1 ? other : null;
      };
      await r.controller.joinGroup(r.bath.id);
      expect(ids(r.controller.session), contains(r.bath.id));
    });

    test(
      'S2: an op queued under one session does nothing under the next',
      () async {
        final r = await connected((r) => r.living);
        r.bath.t.delays['SetAVTransportURI'] = const Duration(
          milliseconds: 400,
        );
        final a = r.controller.joinGroup(r.bath.id);
        await until(() => r.bath.t.calls('SetAVTransportURI').isNotEmpty);
        final b = r.controller.leaveGroup(r.kitchen.id);
        await r.controller.disconnect();
        await r.controller.connect(r.living.id);
        await Future.wait([a, b]);
        expect(r.kitchen.t.calls(become), isEmpty);
      },
    );

    test(
      'S3: topology says Kitchen coordinates, the client is on Living',
      () async {
        final r = await connected((r) => r.living);
        r.topo([
          [r.kitchen, r.living],
          [r.bath],
        ]);
        await expectLater(
          r.controller.leaveGroup(r.kitchen.id),
          throwsA(isA<RendererException>()),
        );
        expect(r.living.t.calls(delegate), isEmpty);
        expect(r.kitchen.t.calls(delegate), isEmpty);
      },
    );

    test(
      'S3: the client is on Kitchen, the topology still says Living',
      () async {
        final r = await connected((r) => r.living);
        await r.load();
        takesOver(r, r.living, r.kitchen, [
          [r.kitchen],
          [r.living],
          [r.bath],
        ]);
        await r.controller.leaveGroup(r.living.id);
        expect(r.controller.session.device?.id, r.kitchen.id);
        r.house(); // a stale answer: Living coordinates Living + Kitchen
        await expectLater(
          r.controller.leaveGroup(r.living.id),
          throwsA(isA<RendererException>()),
        );
        expect(r.kitchen.t.calls(delegate), isEmpty);
        expect(r.living.t.calls(delegate), hasLength(1));
      },
    );

    test('S3: a join on a topology behind the client is refused', () async {
      final r = await connected((r) => r.living);
      await r.load();
      takesOver(r, r.living, r.kitchen, [
        [r.kitchen],
        [r.living],
        [r.bath],
      ]);
      await r.controller.leaveGroup(r.living.id);
      expect(r.controller.session.device?.id, r.kitchen.id);
      r.house(); // a stale answer: Living still coordinates Living + Kitchen
      await expectLater(
        r.controller.joinGroup(r.bath.id),
        throwsA(
          isA<RendererException>().having(
            (e) => e.kind,
            'kind',
            RendererErrorKind.rejected,
          ),
        ),
      );
      for (final s in r.speakers) {
        expect(
          s.t.calls('SetAVTransportURI').where((c) => c.contains('x-rincon:')),
          isEmpty,
        );
      }
    });

    test('N5: a topology error after a disconnect is silent', () async {
      final r = await connected((r) => r.living);
      final gate = r.io.zgsGate = Completer<void>();
      r.io.zgsHook = () => StateError('down');
      final op = r.controller.joinGroup(r.bath.id);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await r.controller.disconnect();
      gate.complete();
      await op;
    });

    test('A2: a coordinator not proven ours refuses join and leave', () async {
      final r = await connected((r) => r.living);
      await r.load();
      // The group moved to Bath, which plays someone else's queue.
      r.topo([
        [r.bath, r.living],
        [r.kitchen],
      ]);
      r.bath.t
        ..queue.add('x-sonos-spotify:z')
        ..track = 1
        ..state = 'PLAYING'
        ..avUri = 'x-rincon-queue:${r.bath.rincon}#0';
      r.living.t
        ..pointTo(r.bath.rincon)
        ..faults['Pause'] = [701];
      await r.transport.pause();
      await until(() => r.controller.session.status == CastStatus.casting);
      for (final op in [
        () => r.controller.joinGroup(r.kitchen.id),
        () => r.controller.leaveGroup(r.living.id),
        () => r.controller.leaveGroup(r.bath.id),
      ]) {
        await expectLater(
          op(),
          throwsA(
            isA<RendererException>().having(
              (e) => e.kind,
              'kind',
              RendererErrorKind.rejected,
            ),
          ),
        );
      }
      for (final s in r.speakers) {
        expect(s.t.calls(delegate), isEmpty);
        expect(s.t.calls(become), isEmpty);
      }
      expect(r.kitchen.t.calls('SetAVTransportURI'), isEmpty);
    });

    for (final join in [true, false]) {
      for (final startsMid in [false, true]) {
        test('M19/M20: a stale tick ${startsMid ? 'that starts' : 'that ends'} '
            'mid-${join ? 'join' : 'leave'} is dropped', () async {
          final r = await make(poll: const Duration(milliseconds: 200));
          await r.controller.connect(r.living.id);
          final seen = <CastSessionState>[];
          r.controller.sessionChanges.listen(seen.add);
          final room = join ? r.bath : r.kitchen;
          final action = join ? 'SetAVTransportURI' : become;
          void change() => join
              ? r.house(bathJoins: true)
              : r.topo([
                  [r.living],
                  [r.kitchen],
                  [r.bath],
                ]);
          room.t.delays[action] = const Duration(milliseconds: 700);
          Completer<void>? gate;
          if (!startsMid) {
            // The tick read the old household before the op, and ends
            // while the SOAP is out.
            final reads = r.io.zgsCalls.length;
            gate = r.io.zgsGate = Completer<void>();
            await until(() => r.io.zgsCalls.length > reads);
            r.io.zgsGate = null;
            room.t.after[action] = change;
          }
          final op = join
              ? r.controller.joinGroup(room.id)
              : r.controller.leaveGroup(room.id);
          await until(() => room.t.calls(action).isNotEmpty);
          r.kitchen.t.volume = 77; // so a stale tick would differ
          if (!startsMid) seen.clear(); // the speakers changed at the apply
          if (startsMid) {
            // A tick starts mid-SOAP, reads the old household and ends
            // after the SOAP did; the speakers moved only after the reply.
            final reads = r.io.zgsCalls.length;
            gate = r.io.zgsGate = Completer<void>();
            await until(() => r.io.zgsCalls.length > reads);
            r.io.zgsGate = null;
            await Future<void>.delayed(const Duration(milliseconds: 700));
            seen.clear(); // the SOAP is over: only the new household is true
            change();
          } else {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          gate!.complete();
          await op;
          bool has(CastSessionState x) => ids(x).contains(room.id);
          for (final x in seen) {
            expect(has(x), join, reason: 'a stale member list was emitted');
          }
          expect(has(r.controller.session), join);
        });
      }
    }

    test('9: a 501 topology: groups false, group ops do nothing', () async {
      final r = await make();
      r.io.zgs.updateAll((_, _) => StateError('501'));
      await r.controller.connect(r.kitchen.id);
      expect(r.controller.session.capabilities.groups, isFalse);
      final asked = soap(r);
      await r.controller.joinGroup(r.bath.id);
      await r.controller.leaveGroup(r.kitchen.id);
      expect(soap(r), asked);
    });
  });

  group('sonos source bridge', () {
    final sink = [
      ProtocolInfo.tryParse('http-get:*:audio/flac:*')!,
      ProtocolInfo.tryParse('http-get:*:audio/ogg:*')!,
      ProtocolInfo.tryParse('http-get:*:audio/mpeg:*')!,
    ];

    AudioSource song(String format, {int? rate}) => AudioSource.uri(
      Uri.parse('https://srv/rest/stream.view?id=$format'),
      tag: MediaItem(
        id: format,
        title: format,
        extras: {'resolvedFormat': format, 'resolvedSampleRate': rate},
      ),
    );

    UpnpSourceBridge bridge({({bool s1})? sonos}) => UpnpSourceBridge(
      session: null,
      sink: sink,
      alwaysTranscodeMp3: false,
      plainProtocolInfo: true,
      mp3Url: (_) => null,
      sonos: sonos,
    );

    test('e: what a Sonos room cannot play is MP3, seek off', () {
      final b = bridge(sonos: (s1: false));
      for (final (format, rate) in [
        ('flac', 96000),
        ('flac', null),
        ('opus', 48000),
        ('wav', 192000),
      ]) {
        final m = b.map(song(format, rate: rate));
        expect(
          (format, rate, m.mime, m.ranged),
          (format, rate, 'audio/mpeg', false),
        );
      }
      final s1 = bridge(sonos: (s1: true)).map(song('flac', rate: 44100));
      expect((s1.mime, s1.ranged), ('audio/mpeg', false));
    });

    test('e: S2 16/44 FLAC, MP3 and Vorbis stay as they are', () {
      final b = bridge(sonos: (s1: false));
      for (final (format, rate, mime) in [
        ('flac', 44100, 'audio/flac'),
        ('flac', 48000, 'audio/flac'),
        ('mp3', null, 'audio/mpeg'),
        ('ogg', 44100, 'audio/ogg'),
      ]) {
        final m = b.map(song(format, rate: rate));
        expect((format, m.mime, m.ranged), (format, mime, true));
      }
      expect(
        bridge(sonos: (s1: true)).map(song('mp3')).ranged,
        isTrue,
        reason: 'S1 plays MP3 as it is',
      );
    });

    test('e: the gate catches any format above 48 kHz and unknown rates', () {
      for (final (mime, format, rate, s1, mp3) in [
        ('audio/mp4', 'm4a', 96000, false, true),
        ('audio/mp4', 'alac', 192000, false, true),
        ('audio/mp4', 'm4a', 44100, false, false),
        ('audio/x-flac', null, null, false, true),
        ('audio/x-flac', null, 44100, false, false),
        ('audio/x-flac', null, 96000, false, true),
        ('audio/flac', 'flac', 0, false, true),
        ('audio/flac', 'flac', 44100, false, false),
        ('audio/mpeg', 'mp3', 0, false, false),
        ('audio/mpeg', 'mp3', null, true, false),
        ('audio/x-flac', null, 44100, true, true),
      ]) {
        expect(
          (
            mime,
            format,
            rate,
            s1,
            sonosNeedsMp3(mime: mime, format: format, sampleRate: rate, s1: s1),
          ),
          (mime, format, rate, s1, mp3),
        );
      }
    });

    test('e: a bridge without Sonos is unchanged', () {
      final m = bridge().map(song('flac', rate: 96000));
      expect((m.mime, m.ranged), ('audio/flac', true));
    });

    test('f: a 16/44 FLAC goes through the proxy with its length', () async {
      final dir = await Directory.systemTemp.createTemp('sonos_flac_');
      addTearDown(() => dir.delete(recursive: true));
      final body = List<int>.generate(6000, (i) => i % 251);
      final file = File('${dir.path}/a.flac')..writeAsBytesSync(body);
      final renderer = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(renderer.close);
      final session = await CastMediaServer.openSession(
        renderer: InternetAddress.loopbackIPv4,
        rendererPort: renderer.port,
      );
      addTearDown(session.close);
      final b = UpnpSourceBridge(
        session: session,
        sink: sink,
        alwaysTranscodeMp3: false,
        plainProtocolInfo: true,
        mp3Url: (_) => null,
        sonos: (s1: false),
      );
      final source = AudioSource.uri(
        Uri.file(file.path),
        tag: const MediaItem(
          id: 'f',
          title: 'f',
          extras: {'resolvedFormat': 'flac', 'resolvedSampleRate': 44100},
        ),
      );
      final media = b.map(source);
      expect(media.mime, 'audio/flac');
      final presented = await b.present(
        RemoteEntry(token: 1, source: source, media: media),
      );
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final response = await (await client.getUrl(presented.url)).close();
      final got = <int>[];
      await response.forEach(got.addAll);
      expect(response.statusCode, 200);
      expect(got, body);
      expect(response.headers.value('content-length'), '${body.length}');
      expect(response.headers.contentType?.mimeType, 'audio/flac');
    });

    RemoteEntry station(String mime) {
      final source = AudioSource.uri(
        Uri.parse('http://station.example/live'),
        tag: const MediaItem(
          id: 'radio:1',
          title: 'Jazz & Co',
          extras: {'isRadio': true},
        ),
      );
      return RemoteEntry(
        token: 7,
        source: source,
        media: RemoteMedia(
          url: Uri.parse('navis-source://queue/7'),
          mime: mime,
          ranged: false,
          live: true,
        ),
      );
    }

    test('g: a station gets the broadcast DIDL; a FLAC station is refused and '
        'unregistered', () async {
      final session = _Session();
      final b = UpnpSourceBridge(
        session: session,
        sink: sink,
        alwaysTranscodeMp3: false,
        plainProtocolInfo: true,
        mp3Url: (_) => null,
        sonos: (s1: false),
      );
      final p = await b.present(station('audio/mpeg'));
      expect(p.didl, contains('id="R:0/0/0"'));
      expect(p.didl, contains('object.item.audioItem.audioBroadcast'));
      expect(p.didl, contains('Jazz &amp; Co'));
      expect(session.liveRegistrations, 1);
      // The origin's real type (probed) is what the gate sees.
      session.liveType = 'audio/flac';
      await expectLater(
        b.present(station('audio/mpeg')),
        throwsA(isA<StationNotCastable>()),
      );
      expect(session.liveRegistrations, 2);
      expect(session.unregistered, [
        session.registerUrl,
      ], reason: 'the refused FLAC station leaves no relay behind');
    });

    test('g: a station relay gets no DLNA HTTP headers (its broadcast DIDL '
        'has no protocolInfo)', () async {
      final session = _Session();
      final b = UpnpSourceBridge(
        session: session,
        sink: sink,
        alwaysTranscodeMp3: false,
        plainProtocolInfo: false,
        mp3Url: (_) => null,
        sonos: (s1: false),
      );
      final p = await b.present(station('audio/mpeg'));
      expect(session.dlnaFeatures[p.url], isNull);
    });

    test('g: a Sonos room plays a station as mp3radio, no takeover', () async {
      final r = await make();
      await r.controller.connect(r.kitchen.id);
      await r.transport.load(station('audio/mpeg'), null);
      await until(() => r.living.t.avUri.startsWith('x-rincon-mp3radio://'));
      final meta =
          r.living.t.bodies['SetAVTransportURI']!['CurrentURIMetaData'];
      expect(meta, contains('id="R:0/0/0"'));
      expect(meta, contains('audioBroadcast'));
      final polls = r.living.t.calls('GetPositionInfo').length;
      await until(
        () => r.living.t.calls('GetPositionInfo').length >= polls + 2,
        ms: 6000,
      );
      expect(r.controller.session.status, CastStatus.casting);
      expect(r.notices, isEmpty);
      expect(r.living.t.calls('AddURIToQueue'), isEmpty);
    });

    group('estimated transcode length (S7a)', () {
      final mp3Url = Uri.parse('https://srv/stream?id=x&format=mp3&u=a');

      Uri registeredUri(_Session s) =>
          (s.registered.single as UriAudioSource).uri;

      Future<Uri> proxyUrl(String format, int rate) async {
        final s = _Session();
        final b = UpnpSourceBridge(
          session: s,
          sink: sink,
          alwaysTranscodeMp3: false,
          plainProtocolInfo: true,
          mp3Url: (_) => mp3Url,
          sonos: (s1: false),
        );
        final source = song(format, rate: rate);
        await b.present(
          RemoteEntry(token: 1, source: source, media: b.map(source)),
        );
        return registeredUri(s);
      }

      Future<Uri> directUrl(String format, int rate) async {
        final b = UpnpSourceBridge(
          session: null,
          sink: sink,
          alwaysTranscodeMp3: false,
          plainProtocolInfo: true,
          mp3Url: (_) => null,
          directUrl: (item, {required mp3}) => Uri.parse(
            'https://srv/stream?id=x&apiKey=k&format=${mp3 ? 'mp3' : 'raw'}',
          ),
          sonos: (s1: false),
        );
        final source = song(format, rate: rate);
        return (await b.present(
          RemoteEntry(token: 3, source: source, media: b.map(source)),
        )).url;
      }

      test('a Sonos transcode asks for the estimate and a 320 cap', () async {
        final q = (await proxyUrl('flac', 96000)).queryParameters;
        expect(q['format'], 'mp3');
        expect(q['estimateContentLength'], 'true');
        expect(q['maxBitRate'], '320');
      });

      test('a Sonos passthrough asks for neither', () async {
        final q = (await proxyUrl('flac', 44100)).queryParameters;
        expect(q.containsKey('estimateContentLength'), isFalse);
        expect(q.containsKey('maxBitRate'), isFalse);
        final mp3 = (await proxyUrl('mp3', 44100)).queryParameters;
        expect(mp3.containsKey('estimateContentLength'), isFalse);
        expect(mp3.containsKey('maxBitRate'), isFalse);
      });

      test('a station relay URL is unchanged', () async {
        final s = _Session();
        final b = UpnpSourceBridge(
          session: s,
          sink: sink,
          alwaysTranscodeMp3: false,
          plainProtocolInfo: true,
          mp3Url: (_) => mp3Url,
          sonos: (s1: false),
        );
        final p = await b.present(station('audio/mpeg'));
        expect(
          p.url.queryParameters.containsKey('estimateContentLength'),
          isFalse,
        );
        expect(p.url.queryParameters.containsKey('maxBitRate'), isFalse);
      });

      test('direct mode: a transcode gets both and the occurrence', () async {
        final q = (await directUrl('flac', 96000)).queryParameters;
        expect(q['format'], 'mp3');
        expect(q['estimateContentLength'], 'true');
        expect(q['maxBitRate'], '320');
        expect(q['navisOccurrence'], '3');
        expect(q['apiKey'], 'k');
      });

      test('direct mode: an original gets neither', () async {
        final q = (await directUrl('flac', 44100)).queryParameters;
        expect(q['format'], 'raw');
        expect(q.containsKey('estimateContentLength'), isFalse);
        expect(q.containsKey('maxBitRate'), isFalse);
        expect(q['navisOccurrence'], '3');
      });
    });
  });
}
