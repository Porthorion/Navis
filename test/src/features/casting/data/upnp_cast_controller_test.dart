// ignore_for_file: type_annotate_public_apis, the scripted fakes are test-local.
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:flutter/widgets.dart' show AppLifecycleState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/cast_media_server_host.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_discovery.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_message.dart'
    show CastMessage;
import 'package:navis/src/features/casting/data/googlecast/castv2_channel.dart'
    show CastChannel;
import 'package:navis/src/features/casting/data/navidrome_native_client.dart'
    show ApiKeyCheck;
import 'package:navis/src/features/casting/data/render/android_track_renderer.dart';
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/casting/data/navis_cast_api_key_controller.dart'
    show CastSessionKey;
import 'package:navis/src/features/casting/data/upnp/gena_subscriber.dart';
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:navis/src/features/casting/data/upnp/ssdp_io.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_discovery.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart'
    show TrackMeta, UpnpPresenter, UpnpTransport;
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/navis_player.dart';
import 'package:navis/src/features/player/data/remote_navis_player.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:path/path.dart' as p;
import 'package:upnp_client/upnp_client.dart' show ProtocolInfo;

final _tv = FoundRenderer(
  udn: 'uuid:tv',
  name: 'TV',
  location: Uri.parse('http://192.168.1.50:8080/desc.xml'),
);

class FakeSsdpIo implements SsdpIo {
  /// False: a manual add finds no renderer behind the description.
  var manualFound = true;
  var searches = 0;
  var listens = 0;

  /// While set, a search waits for it (a scan in progress).
  Completer<void>? searchGate;
  @override
  Future<List<FoundRenderer>> search(Duration timeout) async {
    searches++;
    await searchGate?.future;
    return [_tv];
  }

  @override
  Future<Stream<SsdpNotify>> listenNotify() async {
    listens++;
    return const Stream.empty();
  }

  /// Manual add by name: resolves to the TV's address; records the pin.
  InternetAddress? pinnedTo;
  @override
  Future<List<InternetAddress>> resolve(String host) async => [
    InternetAddress('192.168.1.50'),
  ];

  /// True: the unicast search finds nothing, an unreachable manual add.
  var manualUnreachable = false;
  @override
  Future<Uri?> unicastSearch(InternetAddress a, int port, Duration t) async =>
      manualUnreachable ? null : Uri.parse('http://tv.local:8080/desc.xml');
  @override
  Future<FoundRenderer?> fetchRenderer(
    Uri location, {
    InternetAddress? pinTo,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    pinnedTo = pinTo;
    if (!manualFound) return null;
    return FoundRenderer(udn: 'uuid:named', name: 'Named', location: location);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeSession extends Fake implements CastMediaSession {
  final endedC = Completer<CastMediaSessionEnd>();
  final unregistered = <Uri>[];
  final registered = <IndexedAudioSource>[];

  /// The URL each registered song gets (default: [registerUrl] for all).
  Uri Function(IndexedAudioSource source)? urlFor;
  var closes = 0;

  /// Runs as the host session starts to close (what is on disk right then).
  void Function()? onClosing;
  var registerUrl = Uri.parse('http://192.168.1.2:9/s/tok/a.mp3');
  @override
  InternetAddress get address => InternetAddress.loopbackIPv4;
  @override
  int? servedBytes(Uri url) => null;

  /// What the presenter told the server to echo per URL.
  final dlnaFeatures = <Uri, String?>{};
  @override
  void setDlnaFeatures(Uri url, String? features) =>
      dlnaFeatures[url] = features;
  @override
  CastServerStats get stats => const CastServerStats(
    requests: 0,
    notFound: 0,
    bytes: 0,
    upstreamRequests: 0,
    wrongPeerDrops: 0,
  );
  @override
  Future<CastMediaSessionEnd> get ended => endedC.future;
  @override
  Future<void> close([
    CastMediaSessionEnd reason = CastMediaSessionEnd.closed,
  ]) async {
    onClosing?.call();
    closes++;
    if (!endedC.isCompleted) endedC.complete(reason);
  }

  @override
  void unregister(Uri url) => unregistered.add(url);

  /// Every `setPeers` call, in order.
  final peers = <Set<InternetAddress>>[];
  @override
  void setPeers(Set<InternetAddress> set) => peers.add(set);
  @override
  ({Uri url, Stream<CastGenaNotification> events}) registerGena() => (
    url: Uri.parse('http://192.168.1.2:9/s/tok/gena/1'),
    events: const Stream.empty(),
  );
  void Function(String title)? liveTitle;
  @override
  Future<Uri> resolveStation(Uri uri) async => uri;

  /// What [probeLiveType] answers (the origin's Content-Type).
  String liveType = '';
  @override
  Future<String> probeLiveType(Uri uri) async => liveType;
  @override
  Uri registerLiveUpstream(Uri uri, {void Function(String title)? onIcyTitle}) {
    liveTitle = onIcyTitle;
    return registerUrl;
  }

  /// Every registerArt call, also the ones that threw.
  final arts = <File>[];

  /// The URL each registered art gets (default: one shared URL).
  Uri Function(File file)? artUrlFor;
  @override
  Uri registerArt(File file, {String mime = 'image/jpeg'}) {
    arts.add(file);
    // The real host refuses a registration once closed.
    if (closes > 0) throw StateError('Cast media session is closed');
    return artUrlFor?.call(file) ??
        Uri.parse('http://192.168.1.2:9/s/tok/art.jpg');
  }

  @override
  Future<CastSourceRegistration> registerQueueSource(
    IndexedAudioSource source, {
    MediaItem? tag,
  }) async {
    registered.add(source);
    return CastSourceRegistered(urlFor?.call(source) ?? registerUrl);
  }
}

class FakeRenderer implements RendererClient {
  var hasVolumeControl = true;
  @override
  Uri? get eventSubUrl => Uri.parse('http://192.168.1.50:8080/event');
  @override
  Future<List<ProtocolInfo>> sinkProtocols() async => sink;
  var sink = const <ProtocolInfo>[];
  Completer<void>? actionsGate;
  @override
  Future<List<String>> actions() async {
    await actionsGate?.future;
    return ['Play', 'Seek'];
  }

  /// What the renderer is really at: a write lands here, and so does its own
  /// remote. [failReads] answers that many reads with a timeout.
  var level = 0.4;
  var reads = 0;
  var failReads = 0;
  Future<void>? readHold;
  @override
  Future<double> volume() async {
    reads++;
    if (!hasVolumeControl) {
      throw const RendererException(
        RendererErrorKind.notImplemented,
        'GetVolume',
      );
    }
    if (failReads > 0) {
      failReads--;
      throw const RendererException(RendererErrorKind.timeout, 'GetVolume');
    }
    final answer = level;
    await readHold;
    return answer;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeTransport implements RemoteTransport {
  final eventsC = StreamController<RemoteTransportEvent>.broadcast();
  var stops = 0;
  var resumes = 0;
  var disposed = false;
  @override
  Future<void> resume() async => resumes++;
  final volumes = <double>[];
  // Set to hold every volume write until it completes.
  Future<void>? volumeHold;
  // The next volume write throws it.
  Object? volumeError;
  // The next volume write throws it before returning a future.
  Object? volumeSyncError;
  // The renderer the writes land on.
  FakeRenderer? renderer;
  @override
  Stream<RemoteTransportEvent> get events => eventsC.stream;
  @override
  Future<void> stop() async => stops++;
  @override
  Future<void> dispose() async => disposed = true;
  @override
  Future<void> setVolume(double volume) {
    volumes.add(volume);
    final sync = volumeSyncError;
    if (sync != null) {
      volumeSyncError = null;
      throw sync;
    }
    return _write(volume);
  }

  Future<void> _write(double volume) async {
    await volumeHold;
    final e = volumeError;
    if (e != null) {
      volumeError = null;
      throw e;
    }
    renderer?.level = volume;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The UPnP transport type the controller hooks into, without a renderer:
/// the test pulls the hooks and sets what the deck's gates read.
class XfadeTransport extends UpnpTransport {
  XfadeTransport()
    : super(
        client: FakeRenderer(),
        present: (_) async => throw UnimplementedError(),
        unregister: (_) {},
      );
  final eventsC = StreamController<RemoteTransportEvent>.broadcast();
  var gaplessOn = true;
  var readback = true;
  var confirmed = Duration.zero;
  @override
  Stream<RemoteTransportEvent> get events => eventsC.stream;
  @override
  bool get setNextSupported => gaplessOn;
  @override
  bool get readbackWorks => readback;
  @override
  Duration get confirmedRemaining => confirmed;
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<void> setVolume(double volume) async {}
}

/// A transport that accepts a load (so the deck counts as loaded).
class _LoadingTransport extends FakeTransport {
  @override
  Future<void> load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) async {}
}

/// Records what each load carries.
class _RecordingTransport extends FakeTransport {
  final loads = <RemoteEntry>[];
  @override
  Future<void> load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) async => loads.add(current);
}

/// A transport whose renderer changes the rate itself, like Cast.
class _RateTransport extends FakeTransport implements RemoteRateControl {
  @override
  Future<void> setSpeed(double speed) async {}
}

/// Records the location each device was remembered with.
class _LocationStore extends FakeCastController {
  final locations = <String, String?>{};
  @override
  Future<void> remember(CastDevice device, {String? location}) {
    locations[device.id] = location;
    return super.remember(device, location: location);
  }
}

/// Holds the connect inside `_goLive` (the state is still `connecting`) until
/// [gate] completes; [reached] says it got there.
class GatedStore extends FakeCastController {
  final gate = Completer<void>();
  final reached = Completer<void>();
  @override
  Future<void> remember(CastDevice device, {String? location}) async {
    if (!reached.isCompleted) reached.complete();
    await gate.future;
    return super.remember(device, location: location);
  }
}

class _FailingStore extends FakeCastController {
  @override
  Future<void> remember(CastDevice device, {String? location}) =>
      Future.error(StateError('disk full'));
}

typedef Switch = ({bool remote, Duration? position, bool? play});

class Rig {
  Rig({
    this.openError,
    this.directSwitchError,
    this.isIOS = false,
    this.signedIn = true,
    this.keyCheck = ApiKeyCheck.ok,
    Set<bool>? shown,
    this.noteError,
    this.rememberError = false,
    this.castDiscovery,
    this.wifi = true,
    FakeCastController? castStore,
    this.makeRender,
    this.renderOs = true,
    this.settleCap = const Duration(seconds: 2),
    this.renderDeadline = const Duration(seconds: 8),
    this.now,
    this.castReceiverAppId = '',
    FakeTransport? withTransport,
    FakeRenderer? withRenderer,
    this.upnp,
  }) : transport = withTransport ?? FakeTransport(),
       renderer = withRenderer ?? FakeRenderer(),
       noteClaimed = shown ?? {},
       store =
           castStore ??
           (rememberError ? _FailingStore() : FakeCastController()) {
    transport.renderer = renderer;
    host = CastMediaServerHost(
      keepAlive: const CastSessionKeepAlive(),
      routeTo: (_, _) async => InternetAddress.loopbackIPv4,
      isSignedIn: () => true,
      open: ({required renderer, required rendererPort, advertiseHost}) async {
        opens++;
        advertised.add(advertiseHost);
        await openGate?.future;
        if (session.closes > 0) session = FakeSession();
        session.urlFor ??= urlFor;
        if (openError != null) throw openError!;
        return session;
      },
    );
    discovery = UpnpDiscovery(
      io: io,
      connectivity: () async => [
        wifi ? ConnectivityResult.wifi : ConnectivityResult.none,
      ],
      lock: MulticastLock(isAndroid: false),
    );
    controller = UpnpCastController(
      discovery: discovery,
      castDiscovery: castDiscovery,
      store: store,
      makeRender: makeRender,
      renderOs: () => renderOs,
      renderDeadline: renderDeadline,
      settleCap: settleCap,
      now: now ?? DateTime.now,
      castReceiverAppId: castReceiverAppId,
      host: host,
      openRenderer: (location) async {
        opened.add(location);
        if (rendererError != null) throw rendererError!;
        return renderer;
      },
      switchOutput: (remote, {position, play}) {
        // Synchronous, like the provider's closure when the player is not ready.
        if (remote == null && backSyncError != null) throw backSyncError!;
        return _switch(remote, position, play);
      },
      mp3Url: (item) =>
          mp3Of?.call(item) ??
          Uri.parse('https://srv/stream?id=${item.id}&format=mp3'),
      reacquireLocks: () => relocks++,
      releaseLocks: () => unlocks++,
      // Like the provider: the current value first, then the changes.
      radioMode: () async* {
        yield stationNow;
        yield* radio.stream;
      },
      radioNow: () {
        onRadioNow?.call();
        return stationNow;
      },
      radioNowPlaying: () async* {
        if (nowItem != null) yield nowItem;
        yield* nowPlaying.stream;
      },
      radioArt: (item) async => radioArt?.call(item),
      artFile: (_) async => cover,
      trackMeta: (item) async => trackMeta?.call(item),
      isIOS: isIOS,
      onActive: () => actives++,
      direct: CastDirectAccess(
        serverId: () => account ?? (signedIn ? 'acct' : null),
        apiKey: () async => 'nds_key',
        verifyKey: (_) async => keyCheck,
        markRejected: rejected.add,
        streamUrl: (item, {required mp3, apiKey}) => Uri.parse(
          'https://srv/stream?id=${item.id}&mp3=$mp3&apiKey=$apiKey',
        ),
        claimTokenNote: () async {
          if (noteError != null) throw noteError!;
          return noteClaimed.add(true);
        },
        coverArtUrl: (item, {apiKey}) =>
            Uri.parse('https://srv/art?id=art-${item.id}&apiKey=$apiKey'),
        // Cast session keys (default: none minted, nothing to sweep).
        mintCastKey: () async => mint?.call(),
        revokeCastKey: (key) async {
          revoked.add(key);
          await onRevoke?.call(key);
        },
        sweepCastKeys: () async {
          sweeps++;
          return await sweep?.call() ?? true;
        },
        claimCastKeyNote: () async =>
            await claimNote?.call() ?? castKeyNoteClaimed.add(true),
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
            lastPresent = present;
            factoryArgs = (
              gapless: gapless,
              supportsSetNext: supportsSetNext,
              flags: flags,
              persist: persistSupportsSetNext,
              gena: gena,
            );
            return upnp ?? transport;
          },
    );
    controller.notices.listen(notices.add);
    controller.sessionChanges.listen((s) {
      statuses.add(s.status);
      if (s.status == CastStatus.casting) castingSeeks.add(s.capabilities.seek);
    });
  }

  Future<void> _switch(
    NavisPlayer Function()? remote,
    Duration? position,
    bool? play,
  ) async {
    switches.add((remote: remote != null, position: position, play: play));
    if (remote == null) backPositions.add(decks.lastOrNull?.position);
    if (remote != null) lastRemote = remote;
    if (remote == null) await backGate?.future;
    if (remote != null) await switchGate?.future;
    if (remote != null) {
      if (directSwitchError != null) throw directSwitchError!;
      final deck = remote();
      decks.add(deck);
      if (preload != null) {
        await deck.setAudioSources(preload!, preload: preloadLoad);
      }
    }
  }

  /// Thrown synchronously (not as a failed future) by the hand-back.
  Object? backSyncError;
  final Object? openError;
  final Object? directSwitchError;
  final bool isIOS;
  final bool signedIn;
  var actives = 0;
  final ApiKeyCheck keyCheck;

  /// Stands for app_settings.cast_direct_token_note_shown: shared by two rigs
  /// it models a restart.
  final Set<bool> noteClaimed;
  final rejected = <String>[];

  /// Cast session-key hooks: what a mint / sweep answers, what a revoke does.
  Future<CastSessionKey?> Function()? mint;
  Future<bool> Function()? sweep;
  Future<void> Function(CastSessionKey key)? onRevoke;
  final revoked = <CastSessionKey>[];
  var sweeps = 0;

  /// The signed-in account when set (an account switch inside one run).
  String? account;

  /// Runs inside the controller's synchronous station check (a precise point
  /// to dispose it at).
  void Function()? onRadioNow;

  /// What the once-per-install key-note claim answers (default: first wins).
  Future<bool> Function()? claimNote;
  final castKeyNoteClaimed = <bool>{};
  final io = FakeSsdpIo();
  var session = FakeSession();
  final FakeRenderer renderer;
  final FakeTransport transport;

  /// A UPnP-typed transport (the controller wires the crossfade hooks to it).
  final XfadeTransport? upnp;
  final Duration settleCap;

  /// Thrown by the renderer open (a UPnP leg that fails).
  Object? rendererError;

  /// The controller's clock (default: the real one).
  final DateTime Function()? now;
  final String castReceiverAppId;

  /// The deck factory of the last switch to a remote (the handler calls it
  /// again on every player rebuild) and the position the deck reported to the
  /// handler when the output went back.
  NavisPlayer Function()? lastRemote;
  final backPositions = <Duration?>[];
  final FakeCastController store;
  final Future<RenderCache> Function()? makeRender;
  final bool renderOs;
  final Duration renderDeadline;
  final Object? noteError;
  final bool rememberError;
  final CastDiscovery? castDiscovery;
  final bool wifi;
  final radio = StreamController<bool>.broadcast();
  var stationNow = false;

  /// The handler's merged now-playing item (current first, then changes) and
  /// the policy-checked art file the provider would return for it.
  final nowPlaying = StreamController<MediaItem?>.broadcast();
  MediaItem? nowItem;
  Future<File?> Function(MediaItem item)? radioArt;
  final switches = <Switch>[];
  final decks = <NavisPlayer>[];
  final opened = <Uri>[];
  final notices = <CastNotice>[];
  final statuses = <CastStatus>[];
  final castingSeeks = <bool>[];
  Completer<void>? backGate;

  /// While set, the host open / the switch to the remote deck waits for it.
  Completer<void>? openGate;
  Completer<void>? switchGate;

  /// Overrides the MP3 transcode URL and the URL each song is registered at.
  Uri Function(MediaItem item)? mp3Of;
  Uri Function(IndexedAudioSource source)? urlFor;
  File? cover;
  TrackMeta? Function(MediaItem item)? trackMeta;
  List<AudioSource>? preload;

  /// True: the preloaded queue is sent to the renderer at once (a playing
  /// queue handed over), not only on the first play.
  var preloadLoad = false;
  UpnpPresenter? lastPresent;
  var opens = 0;
  final advertised = <InternetAddress?>[];
  var relocks = 0;
  var unlocks = 0;
  ({
    bool gapless,
    bool? supportsSetNext,
    Set<String> flags,
    FutureOr<void> Function({required bool supported}) persist,
    GenaSubscriber? gena,
  })?
  factoryArgs;
  late final CastMediaServerHost host;
  late final UpnpDiscovery discovery;
  late final UpnpCastController controller;

  Future<void> connect() async {
    await controller.startDiscovery();
    await controller.connect(_tv.udn);
  }

  Future<void> settle() => Future<void>.delayed(Duration.zero);
}

/// A scripted Cast browse: the test pushes found events; [error] fails it.
class FakeCastMdns implements CastMdnsIo {
  // A new controller per browse: the latest one is the live browse.
  var events = StreamController<CastMdnsEvent>();
  Object? error;
  var browses = 0;

  @override
  Stream<CastMdnsEvent> browse() {
    browses++;
    if (browses > 1) events = StreamController<CastMdnsEvent>();
    return error == null ? events.stream : Stream.error(error!);
  }
}

/// A Cast discovery whose start never finishes (a hung resolver).
class HungCastDiscovery extends CastDiscovery {
  new() : super(io: FakeCastMdns());
  @override
  Future<void> start() => Completer<void>().future;
}

/// A Cast receiver that answers GET_STATUS with a RECEIVER_STATUS.
class _AnsweringChannel implements CastChannel {
  final _in = StreamController<CastMessage>.broadcast();

  @override
  Stream<CastMessage> get inbound => _in.stream;

  @override
  bool send(CastMessage message) {
    if (message.json?['type'] == 'GET_STATUS') {
      scheduleMicrotask(
        () => _in.isClosed
            ? null
            : _in.add(
                CastMessage.json(
                  sourceId: 'receiver-0',
                  destinationId: 'sender-0',
                  namespace: 'urn:x-cast:com.google.cast.receiver',
                  payload: '{"type":"RECEIVER_STATUS","status":{}}',
                ),
              ),
      );
    }
    return true;
  }

  @override
  Future<void> close() => _in.close();
}

/// A dial that refuses, like a host with nothing on 8009.
Future<CastChannel> _refuse(String host, int port) =>
    Future.error(const SocketException('refused'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Rig rig;
  Future<Rig> make({
    Object? openError,
    Object? switchError,
    bool isIOS = false,
    bool signedIn = true,
    ApiKeyCheck keyCheck = ApiKeyCheck.ok,
    Set<bool>? noteClaimed,
    Object? noteError,
    bool rememberError = false,
    Future<RenderCache> Function()? makeRender,
    bool renderOs = true,
  }) async {
    rig = Rig(
      makeRender: makeRender,
      renderOs: renderOs,
      noteError: noteError,
      rememberError: rememberError,
      openError: openError,
      directSwitchError: switchError,
      isIOS: isIOS,
      signedIn: signedIn,
      keyCheck: keyCheck,
      shown: noteClaimed,
    );
    addTearDown(rig.controller.dispose);
    return rig;
  }

  test(
    'connect hands the output to a remote deck and remembers the device',
    () async {
      final r = await make();
      await r.connect();
      expect(r.switches, hasLength(1));
      expect(r.switches.single.remote, isTrue);
      expect(r.decks.single.isRemote, isTrue);
      final s = r.controller.session;
      expect(s.status, CastStatus.casting);
      expect(s.device?.id, _tv.udn);
      expect(s.streamMode, CastStreamMode.proxy);
      expect(s.volume, 0.4);
      expect(
        (s.capabilities.seek, s.capabilities.gapless, s.capabilities.volume),
        (true, true, true),
      );
      expect(
        (
          s.capabilities.crossfade,
          s.capabilities.replayGain,
          s.capabilities.eq,
        ),
        (false, false, false),
      );
      expect(r.statuses, [CastStatus.connecting, CastStatus.casting]);
      expect((await r.store.watchKnownDevices().first).single.name, 'TV');
      expect(r.opened.single, _tv.location);
    },
  );

  test('settings reach the transport and the probe result is stored', () async {
    final r = await make();
    await r.store.write(
      const CastDeviceSettings(
        deviceId: 'uuid:tv',
        gapless: false,
        enabledFlagIds: {'poll_only'},
        supportsSetNext: true,
      ),
    );
    await r.connect();
    final a = r.factoryArgs!;
    expect([a.gapless, a.supportsSetNext], [false, true]);
    expect(a.flags, {'poll_only'});
    expect(a.gena, isNull, reason: 'poll_only registers no callback');
    await a.persist(supported: false);
    expect((await r.store.read('uuid:tv')).supportsSetNext, isFalse);
  });

  test('persisting the set-next probe keeps audioProcessing off', () async {
    final r = await make();
    await r.store.write(
      const CastDeviceSettings(
        deviceId: 'uuid:tv',
        audioProcessing: CastAudioProcessing.off,
      ),
    );
    await r.connect();
    await r.factoryArgs!.persist(supported: true);
    final s = await r.store.read('uuid:tv');
    expect(s.supportsSetNext, isTrue);
    expect(s.audioProcessing, CastAudioProcessing.off);
  });

  test(
    'a renderer without RenderingControl has no volume capability',
    () async {
      final r = await make();
      r.renderer.hasVolumeControl = false;
      await r.connect();
      expect(r.controller.session.capabilities.volume, isFalse);
    },
  );

  test('a plain UPnP session: join and leave do nothing, no SOAP', () async {
    final r = await make();
    await r.connect();
    expect(r.controller.session.capabilities.groups, isFalse);
    // FakeRenderer throws on any call it does not implement: a SOAP fails this.
    await r.controller.joinGroup('uuid:other');
    await r.controller.leaveGroup(_tv.udn);
    expect(r.controller.session.status, CastStatus.casting);
    expect(r.controller.session.device?.id, _tv.udn);
  });

  test('applyProcessingNow is a no-op: no SOAP, session unchanged', () async {
    final r = await make();
    await r.connect();
    final before = r.controller.session;
    expect(before.capabilities.applyNow, isFalse);
    await r.controller.applyProcessingNow();
    expect(r.controller.session.status, CastStatus.casting);
    expect(r.controller.session.capabilities.rendered, isFalse);
    expect(r.controller.session.capabilities.applyNow, isFalse);
  });

  test('no_volume hides the volume capability', () async {
    final r = await make();
    await r.store.write(
      const CastDeviceSettings(
        deviceId: 'uuid:tv',
        enabledFlagIds: {'no_volume'},
      ),
    );
    await r.connect();
    expect(r.controller.session.capabilities.volume, isFalse);
  });

  test('disconnect hands back paused at the deck position', () async {
    final r = await make();
    await r.connect();
    await r.controller.disconnect();
    expect(r.switches.last, (remote: false, position: null, play: false));
    expect(r.transport.stops, 1);
    expect(r.controller.session.status, CastStatus.idle);
    expect(r.statuses.contains(CastStatus.handingBack), isTrue);
    await r.settle();
    expect(r.transport.disposed, isTrue);
    expect(r.session.closes, 1);
    expect(r.notices, isEmpty);
  });

  test('a connect during a hand-back waits for it and then casts', () async {
    final r = await make();
    await r.connect();
    r.backGate = Completer<void>();
    final back = r.controller.disconnect();
    final again = r.controller.connect(_tv.udn);
    await r.settle();
    expect(r.controller.session.status, CastStatus.handingBack);
    r.backGate!.complete();
    await Future.wait([back, again]);
    expect(r.controller.session.status, CastStatus.casting);
    expect(r.statuses.last, CastStatus.casting);
    expect(r.switches.map((s) => s.remote), [true, false, true]);
  });

  test('a debug advertise host applies to one connect only', () async {
    final r = await make();
    r.controller.debugAdvertiseHost = InternetAddress('127.0.0.1');
    await r.connect();
    await r.controller.disconnect();
    await r.connect();
    expect(r.advertised, [InternetAddress('127.0.0.1'), null]);
  });

  test('volume goes to the renderer only', () async {
    final r = await make();
    await r.connect();
    await r.controller.setVolume(0.8);
    await r.controller.stepVolume(-1);
    expect(r.transport.volumes, [0.8, closeTo(0.75, 1e-9)]);
    expect(r.controller.session.volume, closeTo(0.75, 1e-9));
  });

  test(
    'a burst of volume steps coalesces into one write of the target',
    () async {
      final r = await make();
      await r.connect();
      final gate = Completer<void>();
      r.transport.volumeHold = gate.future;
      // 0.4 at connect, 5% a step.
      final steps = [for (var i = 0; i < 3; i++) r.controller.stepVolume(1)];
      await r.settle();
      gate.complete();
      await Future.wait(steps);
      expect(r.transport.volumes.length, lessThanOrEqualTo(2));
      expect(r.transport.volumes.last, closeTo(0.55, 1e-9));
      expect(r.controller.session.volume, closeTo(0.55, 1e-9));
    },
  );

  test('setVolume in flight keeps only the latest target', () async {
    final r = await make();
    await r.connect();
    final gate = Completer<void>();
    r.transport.volumeHold = gate.future;
    final writes = [r.controller.setVolume(0.2)];
    await r.settle();
    writes.addAll([r.controller.setVolume(0.5), r.controller.setVolume(0.9)]);
    gate.complete();
    await Future.wait(writes);
    expect(r.transport.volumes, [0.2, 0.9]);
    expect(r.controller.session.volume, 0.9);
  });

  test('a disconnect mid-flight drops the pending target', () async {
    final r = await make();
    await r.connect();
    final gate = Completer<void>();
    r.transport.volumeHold = gate.future;
    final first = r.controller.setVolume(0.2);
    await r.settle();
    final second = r.controller.setVolume(0.9);
    await r.controller.disconnect();
    gate.complete();
    await Future.wait([first, second]);
    expect(r.transport.volumes, [0.2]);
    expect(r.controller.session.status, CastStatus.idle);
  });

  test('a failed volume write drops the target for the next step', () async {
    final r = await make();
    await r.connect();
    r.transport.volumeError = StateError('boom');
    await r.controller.setVolume(0.9);
    expect(r.controller.session.volume, 0.4);
    await r.controller.stepVolume(1);
    expect(r.transport.volumes.last, closeTo(0.45, 1e-9));
  });

  test('presses after a write that fails count from a fresh read', () async {
    final r = await make();
    await r.connect();
    final gate = Completer<void>();
    r.transport.volumeHold = gate.future;
    r.transport.volumeError = StateError('boom');
    final steps = [r.controller.stepVolume(1)];
    await r.settle();
    steps.addAll([r.controller.stepVolume(1), r.controller.stepVolume(1)]);
    // The failed write landed nowhere, and its remote was used meanwhile.
    r.renderer.level = 0.2;
    gate.complete();
    await Future.wait(steps);
    expect(r.transport.volumes, [closeTo(0.45, 1e-9), closeTo(0.3, 1e-9)]);
    expect(r.controller.session.volume, closeTo(0.3, 1e-9));
  });

  test('a write that throws synchronously leaves the pump usable', () async {
    final r = await make();
    await r.connect();
    r.transport.volumeSyncError = StateError('boom');
    await r.controller.setVolume(0.9);
    await r.controller.setVolume(0.7);
    expect(r.transport.volumes, [0.9, 0.7]);
    expect(r.controller.session.volume, 0.7);
  });

  group('a volume changed or unread on the renderer', () {
    /// A cast that is up, under a fake clock.
    void live(
      void Function(FakeAsync async, Rig r) body, {
      void Function(Rig r)? before,
    }) => fakeAsync((async) {
      final r = Rig(now: async.getClock(DateTime(2026)).now);
      before?.call(r);
      unawaited(r.connect());
      async.elapse(const Duration(seconds: 1));
      expect(r.controller.session.status, CastStatus.casting);
      body(async, r);
      r.controller.dispose();
    });

    void step(FakeAsync async, Rig r, int direction) {
      unawaited(r.controller.stepVolume(direction));
      async.elapse(const Duration(seconds: 2));
    }

    test('a step counts from where the remote left it, not from the level '
        'at connect', () {
      live((async, r) {
        r.renderer.level = 0.1;
        // Before any poll could see it.
        step(async, r, -1);
        expect(r.transport.volumes, [closeTo(0.05, 1e-9)]);
        // Past the seconds in which it may still be taking that write.
        async.elapse(const Duration(seconds: 4));
        r.renderer.level = 0.3;
        step(async, r, 1);
        expect(r.transport.volumes.last, closeTo(0.35, 1e-9));
      });
    });

    test('the session follows the remote within one poll', () {
      live((async, r) {
        r.renderer.level = 0.1;
        async.elapse(const Duration(seconds: 5));
        expect(r.controller.session.volume, 0.1);
        expect(r.transport.volumes, isEmpty);
      });
    });

    test('coming back to the app reads it at once', () {
      live((async, r) {
        r.renderer.level = 0.1;
        r.controller.onLifecycle(AppLifecycleState.paused);
        r.controller.onLifecycle(AppLifecycleState.resumed);
        async.elapse(const Duration(milliseconds: 10));
        expect(r.controller.session.volume, 0.1);
      });
    });

    test('a step whose read fails writes nothing', () {
      live((async, r) {
        r.renderer
          ..level = 0.1
          ..failReads = 1;
        step(async, r, -1);
        expect(r.transport.volumes, isEmpty);
        // One lost read does not take the control away.
        expect(r.controller.session.capabilities.volume, isTrue);
        step(async, r, -1);
        expect(r.transport.volumes, [closeTo(0.05, 1e-9)]);
      });
    });

    test('presses made during the read all count, from its answer', () {
      live((async, r) {
        final hold = Completer<void>();
        r.renderer
          ..level = 0.5
          ..readHold = hold.future;
        for (var i = 0; i < 3; i++) {
          unawaited(r.controller.stepVolume(-1));
        }
        async.elapse(const Duration(milliseconds: 100));
        expect(r.transport.volumes, isEmpty);
        hold.complete();
        async.elapse(const Duration(milliseconds: 100));
        expect(r.renderer.level, closeTo(0.35, 1e-9));
        expect(r.renderer.reads, 2, reason: 'connect and one for the burst');
      });
    });

    test('a level set during a read is not undone by it', () {
      live((async, r) {
        final hold = Completer<void>();
        r.renderer
          ..level = 0.6
          ..readHold = hold.future;
        async.elapse(const Duration(seconds: 4));
        expect(r.renderer.reads, 2, reason: 'the poll is reading');
        unawaited(r.controller.setVolume(0.2));
        async.elapse(const Duration(milliseconds: 100));
        hold.complete();
        async.elapse(const Duration(milliseconds: 100));
        expect(r.controller.session.volume, 0.2);
        expect(r.renderer.level, 0.2);
      });
    });

    test('a renderer still reporting the old level right after a write does '
        'not send the next press back up', () {
      live((async, r) {
        unawaited(r.controller.setVolume(0.1));
        async.elapse(const Duration(milliseconds: 100));
        r.renderer.level = 0.4; // GetVolume lags
        unawaited(r.controller.stepVolume(-1));
        async.elapse(const Duration(milliseconds: 100));
        expect(r.transport.volumes, [0.1, closeTo(0.05, 1e-9)]);
      });
    });

    test('a renderer slow to take a write never makes the next press louder '
        'than what was written', () {
      live((async, r) {
        unawaited(r.controller.setVolume(0.1));
        async.elapse(const Duration(milliseconds: 1200));
        r.renderer.level = 0.35; // still ramping down
        step(async, r, -1);
        expect(r.transport.volumes, [0.1, closeTo(0.05, 1e-9)]);
        r.renderer.level = 0.3;
        async.elapse(const Duration(seconds: 1));
        expect(r.controller.session.volume, closeTo(0.05, 1e-9));
        // Later it is where the renderer says it is.
        async.elapse(const Duration(seconds: 10));
        expect(r.controller.session.volume, 0.3);
      });
    });

    test('on a renderer ramping up a press down counts from where it is', () {
      live((async, r) {
        unawaited(r.controller.setVolume(0.8));
        async.elapse(const Duration(milliseconds: 1200));
        r.renderer.level = 0.5;
        r.controller.onLifecycle(AppLifecycleState.resumed);
        async.elapse(const Duration(milliseconds: 100));
        expect(r.controller.session.volume, 0.8, reason: 'on its way');
        step(async, r, -1);
        expect(r.transport.volumes.last, closeTo(0.45, 1e-9));
      });
    });

    test('a write that failed right after a good one: the next press counts '
        'from where the renderer is', () {
      live((async, r) {
        unawaited(r.controller.setVolume(0.5));
        async.elapse(const Duration(milliseconds: 200));
        r.transport.volumeError = StateError('reset');
        unawaited(r.controller.setVolume(0.2));
        r.renderer.level = 0.2; // It landed all the same.
        async.elapse(const Duration(milliseconds: 200));
        step(async, r, 1);
        expect(r.transport.volumes.last, closeTo(0.25, 1e-9));
      });
    });

    test('a mute does not wait for a renderer that does not say its level', () {
      live((async, r) {
        r.renderer.readHold = Completer<void>().future;
        unawaited(r.controller.setVolume(0));
        async.elapse(const Duration(milliseconds: 300));
        expect(r.transport.volumes, [0.0]);
        expect(r.controller.session.volume, 0);
      });
    });

    test('a mute shows the level the remote left first, for the unmute', () {
      live((async, r) {
        final seen = <double>[];
        r.controller.sessionChanges.listen((s) => seen.add(s.volume));
        r.renderer.level = 0.1;
        unawaited(r.controller.setVolume(0));
        async.elapse(const Duration(milliseconds: 100));
        expect(seen, [0.1, 0.0]);
      });
    });

    test('presses past the end of the range do not eat the ones back', () {
      live((async, r) {
        unawaited(r.controller.setVolume(0.95));
        async.elapse(const Duration(milliseconds: 100));
        final gate = Completer<void>();
        r.transport.volumeHold = gate.future;
        for (final d in [1, 1, 1, 1, 1, 1, 1, 1, -1, -1]) {
          unawaited(r.controller.stepVolume(d));
          async.elapse(const Duration(milliseconds: 50));
        }
        gate.complete();
        async.elapse(const Duration(milliseconds: 100));
        expect(r.renderer.level, closeTo(0.9, 1e-9));
      });
    });

    test('back to the level before a lost answer is sent again', () {
      live((async, r) {
        unawaited(r.controller.setVolume(0.2));
        async.elapse(const Duration(milliseconds: 100));
        final gate = Completer<void>();
        r.transport
          ..volumeHold = gate.future
          ..volumeError = StateError('no answer');
        unawaited(r.controller.setVolume(0.8));
        async.elapse(const Duration(milliseconds: 100));
        unawaited(r.controller.setVolume(0.2));
        r.renderer.level = 0.8;
        gate.complete();
        async.elapse(const Duration(milliseconds: 100));
        expect(r.transport.volumes, [0.2, 0.8, 0.2]);
        expect(r.renderer.level, 0.2);
      });
    });

    test('nothing written to one session counts in the next', () {
      live((async, r) {
        unawaited(r.controller.setVolume(0.1));
        async.elapse(const Duration(milliseconds: 100));
        unawaited(r.controller.disconnect());
        async.elapse(const Duration(seconds: 1));
        r.renderer.level = 0.4;
        unawaited(r.connect());
        async.elapse(const Duration(seconds: 1));
        expect(r.controller.session.volume, 0.4);
        step(async, r, 1);
        expect(r.transport.volumes.last, closeTo(0.45, 1e-9));
      });
    });

    test(
      'a press down after a mute the renderer left again mutes it again',
      () {
        live((async, r) {
          unawaited(r.controller.setVolume(0));
          async.elapse(const Duration(seconds: 2));
          r.renderer.level = 0.5;
          step(async, r, -1);
          expect(r.transport.volumes, [0.0, 0.0]);
          expect(r.renderer.level, 0);
        });
      },
    );

    test('a held key counts on while the renderer lags behind', () {
      live((async, r) {
        for (var i = 0; i < 6; i++) {
          unawaited(r.controller.stepVolume(1));
          async.elapse(const Duration(milliseconds: 100));
          r.renderer.level = 0.4; // GetVolume lags
        }
        expect(r.transport.volumes.last, closeTo(0.7, 1e-9));
      });
    });

    test('a failed write is read back at once', () {
      live((async, r) {
        r.transport.volumeError = StateError('boom');
        r.renderer.level = 0.1;
        unawaited(r.controller.setVolume(0.9));
        async.elapse(const Duration(milliseconds: 100));
        expect(r.controller.session.volume, 0.1);
      });
    });

    test('one failed read at connect is tried again', () {
      live(before: (r) => r.renderer.failReads = 1, (async, r) {
        expect(r.controller.session.capabilities.volume, isTrue);
        expect(r.controller.session.volume, 0.4);
      });
    });

    test('an unread level is never assumed: no volume control until a poll '
        'reads it', () {
      final states = <(bool, double)>[];
      live(
        before: (r) {
          r.renderer
            ..level = 0.15
            ..failReads = 1000;
          r.controller.sessionChanges
              .where((s) => s.status == CastStatus.casting)
              .listen((s) => states.add((s.capabilities.volume, s.volume)));
        },
        (async, r) {
          expect(r.controller.session.capabilities.volume, isFalse);
          step(async, r, -1);
          unawaited(r.controller.setVolume(0.95));
          async.elapse(const Duration(seconds: 10));
          expect(r.transport.volumes, isEmpty);
          expect(states.where((s) => s.$1), isEmpty);
          r.renderer.failReads = 0;
          async.elapse(const Duration(seconds: 5));
          expect(states.last, (true, 0.15));
          expect(states.where((s) => s.$1 && s.$2 != 0.15), isEmpty);
          step(async, r, -1);
          expect(r.transport.volumes, [closeTo(0.1, 1e-9)]);
        },
      );
    });

    test('a step waiting for its read dies with the session', () {
      live((async, r) {
        final hold = Completer<void>();
        r.renderer.readHold = hold.future;
        unawaited(r.controller.stepVolume(1));
        async.elapse(const Duration(milliseconds: 100));
        unawaited(r.controller.disconnect());
        async.elapse(const Duration(seconds: 2));
        r.renderer
          ..readHold = null
          ..level = 0.1;
        unawaited(r.connect());
        async.elapse(const Duration(seconds: 1));
        expect(r.controller.session.status, CastStatus.casting);
        hold.complete();
        async.elapse(const Duration(milliseconds: 100));
        expect(r.transport.volumes, isEmpty);
        expect(r.controller.session.volume, 0.1);
      });
    });

    test('nothing is read after a disconnect, nor without a volume control '
        '(or with no_volume)', () {
      live((async, r) {
        unawaited(r.controller.disconnect());
        async.elapse(const Duration(seconds: 1));
        final reads = r.renderer.reads;
        async.elapse(const Duration(minutes: 1));
        expect(r.renderer.reads, reads);
      });
      live(before: (r) => r.renderer.hasVolumeControl = false, (async, r) {
        async.elapse(const Duration(minutes: 1));
        expect(r.renderer.reads, 1);
      });
      live(
        before: (r) => unawaited(
          r.store.write(
            const CastDeviceSettings(
              deviceId: 'uuid:tv',
              enabledFlagIds: {'no_volume'},
            ),
          ),
        ),
        (async, r) {
          async.elapse(const Duration(minutes: 1));
          expect(r.renderer.reads, 0);
          expect(r.controller.session.capabilities.volume, isFalse);
        },
      );
    });
  });

  test('a press at the end of the range writes nothing', () async {
    final r = await make();
    await r.connect();
    await r.controller.setVolume(1);
    await r.controller.stepVolume(1);
    await r.controller.setVolume(0);
    await r.controller.stepVolume(-1);
    expect(r.transport.volumes, [1.0, 0.0]);
  });

  test('two failures give two distinct notice instances', () async {
    final r = await make(switchError: StateError('boom'));
    await r.connect();
    await r.controller.connect(_tv.udn);
    expect(r.notices, hasLength(2));
    expect(r.notices, everyElement(isA<HandedBackAfterFailure>()));
    expect(identical(r.notices[0], r.notices[1]), isFalse);
    expect(r.controller.session.status, CastStatus.idle);
  });

  test('sessionLost hands back and tells the user', () async {
    final r = await make();
    await r.connect();
    await r.session.close(CastMediaSessionEnd.sessionLost);
    await r.settle();
    expect(r.controller.session.status, CastStatus.idle);
    expect(r.notices.single, isA<HandedBackAfterFailure>());
    expect(r.switches.last.remote, isFalse);
    expect(r.transport.stops, 1);
  });

  test(
    'a failed transport hands back with a notice, a takeover silently',
    () async {
      final r = await make();
      await r.connect();
      r.transport.eventsC.add(const RemoteFailed());
      await r.settle();
      await r.settle();
      expect(r.controller.session.status, CastStatus.idle);
      expect((r.notices.single as HandedBackAfterFailure).deviceName, 'TV');

      final q = await make();
      await q.connect();
      q.transport.eventsC.add(const RemoteExternalTakeover());
      await q.settle();
      await q.settle();
      expect(q.controller.session.status, CastStatus.idle);
      expect(q.notices, isEmpty);
      // One renderer-side hiccup (position events) never hands back.
      final w = await make();
      await w.connect();
      w.transport.eventsC.add(const RemotePositionChanged(Duration.zero));
      await w.settle();
      expect(w.controller.session.status, CastStatus.casting);
    },
  );

  test(
    'a takeover never stops the renderer: it plays another sender',
    () async {
      final r = await make();
      await r.connect();
      r.transport.eventsC.add(const RemoteExternalTakeover());
      await r.settle();
      await r.settle();
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.notices, isEmpty);
      expect(r.transport.stops, 0);
      expect(r.transport.disposed, isTrue);
    },
  );

  test('our own evicted or already-played URI is not a takeover: the renderer '
      'is still stopped, silently', () async {
    final r = await make();
    await r.connect();
    r.transport.eventsC.add(const RemoteExternalTakeover(ownContent: true));
    await r.settle();
    await r.settle();
    expect(r.controller.session.status, CastStatus.idle);
    expect(r.notices, isEmpty);
    expect(r.transport.stops, 1);
    expect(r.transport.disposed, isTrue);
  });

  test(
    'a takeover while connecting is silent and never stops the renderer',
    () async {
      final store = GatedStore();
      final r = Rig(castStore: store);
      addTearDown(r.controller.dispose);
      await r.controller.startDiscovery();
      final connecting = r.controller.connect(_tv.udn);
      await store.reached.future;
      expect(r.controller.session.status, CastStatus.connecting);
      r.transport.eventsC.add(const RemoteExternalTakeover());
      await r.settle();
      store.gate.complete();
      await connecting;
      await r.settle();
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.notices, isEmpty);
      expect(r.transport.stops, 0);
      expect(r.switches.last.remote, isFalse, reason: 'deck back to local');
    },
  );

  test('a failure while connecting still notifies and stops', () async {
    final store = GatedStore();
    final r = Rig(castStore: store);
    addTearDown(r.controller.dispose);
    await r.controller.startDiscovery();
    final connecting = r.controller.connect(_tv.udn);
    await store.reached.future;
    r.transport.eventsC.add(const RemoteFailed());
    await r.settle();
    store.gate.complete();
    await connecting;
    await r.settle();
    expect(r.controller.session.status, CastStatus.idle);
    expect(r.notices.single, isA<HandedBackAfterFailure>());
    expect(r.transport.stops, 1);
  });

  test('a disconnect that joins a takeover hand-back in flight stays one, no '
      'stop', () async {
    final r = await make();
    await r.connect();
    r.backGate = Completer<void>();
    r.transport.eventsC.add(const RemoteExternalTakeover());
    await r.settle();
    expect(r.controller.session.status, CastStatus.handingBack);
    final out = r.controller.disconnect(signOut: true);
    r.backGate!.complete();
    await out;
    await r.settle();
    expect(r.controller.session.status, CastStatus.idle);
    expect(r.notices, isEmpty);
    expect(r.transport.stops, 0);
    expect(r.transport.disposed, isTrue);
  });

  test(
    'a refused server (public renderer) is an ordinary connect failure',
    () async {
      final r = await make(
        openError: const CastServerException(CastServerFailure.publicRenderer),
      );
      await r.connect();
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.notices.single, isA<HandedBackAfterFailure>());
      expect(r.statuses, [
        CastStatus.connecting,
        CastStatus.handingBack,
        CastStatus.idle,
      ]);
      expect(r.decks, isEmpty);
    },
  );

  test(
    'a failing switchOutput at connect switches back and hands back',
    () async {
      final r = await make(switchError: StateError('deck'));
      await r.connect();
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.notices, hasLength(1));
      expect(r.switches.last.remote, isFalse, reason: 'back to local');
      expect(r.transport.stops, 1);
    },
  );

  test('station at connect: casting, seek false', () async {
    final r = await make();
    r.stationNow = true;
    await r.connect();
    await r.settle();
    expect(r.controller.session.status, CastStatus.casting);
    expect(r.controller.session.capabilities.seek, isFalse);
    expect(r.castingSeeks, everyElement(isFalse), reason: 'never seek:true');
  });

  test(
    'radio while casting keeps the cast; seek false, true again on radio off',
    () async {
      final r = await make();
      await r.connect();
      await r.settle(); // the yield-first value has landed
      r.radio.add(true);
      await r.settle();
      await r.settle();
      expect(r.controller.session.status, CastStatus.casting);
      expect(r.notices, isEmpty);
      expect(r.switches, hasLength(1), reason: 'no hand-back');
      expect(r.transport.stops, 0);
      expect(r.controller.session.capabilities.seek, isFalse);
      r.radio.add(false);
      await r.settle();
      expect(r.controller.session.capabilities.seek, isTrue);
    },
  );

  test('the controller resolves cover art into the proxy DIDL', () async {
    final r = await make();
    final dir = Directory.systemTemp.createTempSync('s7cd');
    addTearDown(() => dir.deleteSync(recursive: true));
    r.cover = File('${dir.path}/c.jpg')..writeAsBytesSync([9]);
    await r.connect();
    final out = await r.lastPresent!(
      RemoteEntry(
        token: 1,
        source: AudioSource.uri(
          Uri.parse('https://srv/rest/stream?id=s1'),
          tag: const MediaItem(id: 's1', title: 'T'),
        ),
        media: RemoteMedia(
          url: Uri.parse('navis-source://queue/1'),
          mime: 'audio/mpeg',
          ranged: true,
        ),
      ),
    );
    expect(
      out.didl,
      contains('albumArtURI>http://192.168.1.2:9/s/tok/art.jpg'),
    );
    expect(r.session.arts.single.path, r.cover!.path);
  });

  test(
    'the controller hands the library track meta to the UPnP presenter',
    () async {
      final r = await make();
      const meta = (
        albumArtist: 'AA',
        track: 3,
        disc: 1,
        year: 1999,
        genre: 'Rock',
      );
      r.trackMeta = (item) => item.id == 's1' ? meta : null;
      await r.connect();
      final out = await r.lastPresent!(
        RemoteEntry(
          token: 1,
          source: AudioSource.uri(
            Uri.parse('https://srv/rest/stream?id=s1'),
            tag: const MediaItem(id: 's1', title: 'T'),
          ),
          media: RemoteMedia(
            url: Uri.parse('navis-source://queue/1'),
            mime: 'audio/mpeg',
            ranged: true,
          ),
        ),
      );
      expect(out.meta, meta);
    },
  );

  test(
    'connect with a transcode already current caps seek off at once',
    () async {
      final r = await make();
      r.preload = [
        AudioSource.uri(Uri.parse('https://srv/rest/stream?id=1&format=mp3')),
      ];
      await r.connect();
      await r.settle();
      expect(r.castingSeeks.first, isFalse);
    },
  );

  test('seek follows the current track: off on a transcode, on again on a '
      'ranged track, never on over a station', () async {
    final r = await make();
    await r.connect();
    await r.settle();
    final deck = r.decks.single;
    final transcode = AudioSource.uri(
      Uri.parse('https://srv/rest/stream?id=1&format=mp3'),
    );
    final ranged = AudioSource.uri(Uri.file('/m/a.mp3'));
    await deck.setAudioSources([transcode, ranged], preload: false);
    await r.settle();
    expect(r.controller.session.capabilities.seek, isFalse);
    await deck.seek(Duration.zero, index: 1);
    await r.settle();
    expect(r.controller.session.capabilities.seek, isTrue);
    r.radio.add(true);
    await r.settle();
    expect(r.controller.session.capabilities.seek, isFalse);
    r.radio.add(false);
    await r.settle();
    expect(r.controller.session.capabilities.seek, isTrue);
  });

  test('songs the renderer cannot play: two are skipped and the cast stays, '
      'the third hands back with one notice (casting-3)', () async {
    final transport = _RecordingTransport();
    final r = Rig(withTransport: transport);
    r.preload = [
      for (var i = 0; i < 5; i++)
        AudioSource.uri(
          Uri.parse('https://srv/$i'),
          tag: MediaItem(id: '$i', title: '$i'),
        ),
    ];
    r.preloadLoad = true;
    await r.connect();
    await pumpEventQueue();
    final deck = r.decks.single;
    for (var i = 1; i <= 2; i++) {
      transport.eventsC.add(
        RemoteLoadRefused(transport.loads.last.token, RefusalKind.refused),
      );
      await pumpEventQueue();
      expect(deck.currentIndex, i);
      expect(r.controller.session.status, CastStatus.casting);
      expect(r.notices, isEmpty);
    }
    transport.eventsC.add(
      RemoteLoadRefused(transport.loads.last.token, RefusalKind.refused),
    );
    await pumpEventQueue();
    expect(r.controller.session.status, CastStatus.idle);
    expect(r.notices.single, isA<HandedBackAfterFailure>());
    expect(r.switches.last.remote, isFalse);
    expect(r.backPositions.single, Duration.zero);
    r.controller.dispose();
  });

  test('RemoteFailed from a station load: exactly one HandedBackAfterFailure, '
      'ends idle', () async {
    final r = await make();
    await r.connect();
    r.radio.add(true);
    await r.settle();
    r.transport.eventsC.add(const RemoteFailed());
    r.transport.eventsC.add(const RemoteFailed());
    await r.settle();
    await r.settle();
    expect(r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
    expect(r.controller.session.status, CastStatus.idle);
  });

  test('direct mode while a station plays: no switch, one notice', () async {
    final r = await make(isIOS: true);
    r.stationNow = true;
    await r.connect();
    expect(r.switches, isEmpty);
    expect(r.controller.session.status, CastStatus.idle);
    expect(r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
  });

  test('ICY title after hand-back: no throw, not delivered', () async {
    final r = await make();
    await r.connect();
    final deck = r.decks.single;
    final seen = <String?>[];
    deck.icyMetadataStream.listen((m) => seen.add(m?.info?.title));
    final src = AudioSource.uri(
      Uri.parse('http://radio.example/live'),
      tag: const MediaItem(
        id: 'radio:a',
        title: 'A',
        extras: {'isRadio': true},
      ),
    );
    await r.lastPresent!(
      RemoteEntry(
        token: 1,
        source: src,
        media: RemoteMedia(
          url: Uri.parse('navis-source://queue/1'),
          mime: 'audio/mpeg',
          duration: null,
          ranged: false,
          live: true,
        ),
      ),
    );
    r.session.liveTitle!('one');
    await r.settle();
    expect(seen, ['one']);
    await r.controller.disconnect();
    await r.settle();
    r.session.liveTitle!('two');
    await r.settle();
    expect(seen, ['one']);
  });

  test('sign-out mid-station: renderer stop and host close before '
      'switchOutput(null, play:false), no notice', () async {
    final r = await make();
    await r.connect();
    r.radio.add(true);
    await r.settle();
    r.backGate = Completer<void>();
    final done = r.controller.disconnect(signOut: true);
    await r.settle();
    await r.settle();
    expect(r.switches.last, (remote: false, position: null, play: false));
    expect(r.transport.stops, 1);
    expect(r.session.closes, 1);
    r.backGate!.complete();
    await done;
    expect(r.notices, isEmpty);
  });

  test(
    'a reload failure in switchOutput switches back and hands back',
    () async {
      final r = await make(switchError: const FormatException('reload'));
      await r.connect();
      expect(r.switches.map((s) => s.remote), [true, false]);
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.notices.single, isA<HandedBackAfterFailure>());
      expect(r.transport.disposed || r.transport.stops == 1, isTrue);
    },
  );

  test('startDiscovery twice gives one device list and one listener', () async {
    final r = await make();
    await r.controller.startDiscovery();
    await r.controller.startDiscovery();
    expect(r.controller.discovery.devices.map((d) => d.id), ['uuid:tv']);
    expect(r.io.listens, 1);
    await r.controller.stopDiscovery();
  });

  test('no I/O before startDiscovery or connect', () async {
    final r = await make();
    await r.settle();
    expect(
      [r.io.searches, r.io.listens, r.opens, r.switches.length],
      [0, 0, 0, 0],
    );
    expect(r.opened, isEmpty);
  });

  test('the wake lock is re-acquired every 5 minutes while casting', () {
    fakeAsync((async) {
      final r = Rig();
      unawaited(r.connect());
      async.elapse(const Duration(seconds: 1));
      expect(r.controller.session.status, CastStatus.casting);
      final before = r.relocks;
      async.elapse(const Duration(minutes: 11));
      expect(r.relocks - before, 2);
      unawaited(r.controller.disconnect());
      async.elapse(const Duration(seconds: 5));
      final after = r.relocks;
      async.elapse(const Duration(minutes: 11));
      expect(r.relocks, after);
      r.controller.dispose();
    });
  });

  group('locks of a paused cast (casting-4)', () {
    void lockTest(
      String name,
      void Function(Rig r, FakeAsync async, NavisPlayer deck) body,
    ) => test(name, () {
      fakeAsync((async) {
        final start = DateTime(2026);
        final r =
            Rig(
                withTransport: _LoadingTransport(),
                now: () => start.add(async.elapsed),
              )
              ..preload = [
                for (final name in ['a', 'b'])
                  AudioSource.uri(Uri.parse('https://srv/$name.mp3')),
              ];
        unawaited(r.connect());
        async.elapse(const Duration(seconds: 1));
        expect(r.controller.session.status, CastStatus.casting);
        final deck = r.decks.single;
        unawaited(deck.play());
        async.elapse(const Duration(seconds: 1));
        body(r, async, deck);
        r.controller.dispose();
      });
    });
    const quarter = Duration(minutes: 15);

    lockTest('released once after the grace, the cast stays; Play takes them '
        'again at once', (r, async, deck) {
      unawaited(deck.pause());
      async.elapse(const Duration(minutes: 9));
      expect((r.unlocks, r.relocks), (0, 1));
      async.elapse(const Duration(minutes: 6));
      expect(r.unlocks, 1);
      final relocks = r.relocks;
      async.elapse(const Duration(hours: 1));
      expect((r.unlocks, r.relocks), (1, relocks));
      expect(r.controller.session.status, CastStatus.casting);
      expect(r.notices, isEmpty);
      unawaited(deck.play());
      async.flushMicrotasks();
      expect(r.relocks, relocks + 1);
      async.elapse(const Duration(minutes: 11));
      expect((r.unlocks, r.relocks), (1, relocks + 3));
    });

    lockTest('a cast that connects paused releases them too', (r, async, deck) {
      unawaited(r.controller.disconnect());
      async.elapse(const Duration(seconds: 5));
      unawaited(r.controller.connect(_tv.udn));
      async.elapse(const Duration(seconds: 5));
      expect(r.controller.session.status, CastStatus.casting);
      async.elapse(quarter);
      expect(r.unlocks, 1);
    });

    lockTest('PLAYING from its own remote takes them again', (r, async, deck) {
      unawaited(deck.pause());
      async.elapse(quarter);
      final relocks = r.relocks;
      r.transport.eventsC.add(
        const RemoteStateChanged(RemotePlayState.playing),
      );
      async.flushMicrotasks();
      expect((r.unlocks, r.relocks), (1, relocks + 1));
    });

    lockTest('a playing or buffering cast, or a short pause, keeps them', (
      r,
      async,
      deck,
    ) {
      async.elapse(quarter * 2);
      unawaited(deck.pause());
      async.elapse(const Duration(minutes: 8));
      unawaited(deck.play());
      async.elapse(quarter);
      r.transport.eventsC.add(
        const RemoteStateChanged(RemotePlayState.transitioning),
      );
      async.elapse(quarter);
      expect(r.unlocks, 0);
    });

    lockTest('a Pause the renderer ignores keeps them', (r, async, deck) {
      r.transport.eventsC.add(
        const RemoteStateChanged(RemotePlayState.playing),
      );
      unawaited(deck.pause());
      async.elapse(quarter);
      expect(r.unlocks, 0);
      r.transport.eventsC.add(const RemoteStateChanged(RemotePlayState.paused));
      async.elapse(quarter);
      expect(r.unlocks, 1);
    });

    lockTest(
      'a skip right after Pause: the old song reported PLAYING last, the '
      'paused new one nothing',
      (r, async, deck) {
        r.transport.eventsC.add(
          const RemoteStateChanged(RemotePlayState.playing),
        );
        unawaited(deck.pause());
        unawaited(deck.seek(Duration.zero, index: 1));
        async.elapse(quarter);
        expect(r.unlocks, 1);
      },
    );

    lockTest(
      'a Pause the renderer ignores keeps them past its own gapless advance',
      (r, async, deck) {
        r.transport.eventsC.add(
          const RemoteStateChanged(RemotePlayState.playing),
        );
        unawaited(deck.pause());
        // Token 1 is the current, 2 the next.
        r.transport.eventsC.add(const RemoteAdvanced(2));
        async.elapse(quarter);
        expect((deck.currentIndex, r.unlocks), (1, 0));
      },
    );

    lockTest('the ended queue releases them, also after a pause and a seek', (
      r,
      async,
      deck,
    ) {
      r.transport.eventsC.add(
        const RemoteStateChanged(RemotePlayState.playing),
      );
      r.transport.eventsC.add(const RemoteEnded());
      async.elapse(quarter);
      expect(r.unlocks, 1);
      final relocks = r.relocks;
      unawaited(deck.pause());
      unawaited(deck.seek(Duration.zero));
      async.elapse(quarter);
      expect((r.unlocks, r.relocks), (1, relocks));
      expect(deck.processingState, ProcessingState.ready);
    });

    lockTest('news during the grace does not postpone the release', (
      r,
      async,
      deck,
    ) {
      unawaited(deck.pause());
      async.elapse(const Duration(minutes: 8));
      r.transport.eventsC.add(const RemoteStateChanged(RemotePlayState.paused));
      async.elapse(const Duration(minutes: 5));
      expect(r.unlocks, 1);
    });

    lockTest('a disconnect during the grace leaves the release to the host', (
      r,
      async,
      deck,
    ) {
      unawaited(deck.pause());
      async.elapse(const Duration(minutes: 5));
      unawaited(r.controller.disconnect());
      async.elapse(quarter);
      expect(r.unlocks, 0);
      expect(r.session.closes, 1);
    });
  });

  test('a re-cast to the same device waits out the stop settle, another '
      'device does not (BE-17 B)', () {
    fakeAsync((async) {
      final r = Rig();
      unawaited(r.connect());
      async.elapse(const Duration(seconds: 2));
      expect(r.controller.session.status, CastStatus.casting);
      unawaited(r.controller.disconnect());
      async.elapse(const Duration(milliseconds: 100));
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.transport.stops, 1);
      // Another device connects at once.
      unawaited(r.controller.addManualDevice('tv.local'));
      async.elapse(const Duration(milliseconds: 100));
      unawaited(r.controller.connect('uuid:named'));
      async.elapse(const Duration(milliseconds: 100));
      expect(r.controller.session.status, CastStatus.casting);
      expect(r.controller.session.device?.id, 'uuid:named');
      unawaited(r.controller.disconnect());
      async.elapse(const Duration(seconds: 2));
      // The same device right after its hand-back waits for the settle.
      unawaited(r.controller.connect(_tv.udn));
      async.elapse(const Duration(milliseconds: 100));
      expect(r.controller.session.status, CastStatus.casting);
      unawaited(r.controller.disconnect());
      async.elapse(const Duration(milliseconds: 100));
      expect(r.controller.session.status, CastStatus.idle);
      unawaited(r.controller.connect(_tv.udn));
      async.elapse(const Duration(milliseconds: 500));
      expect(r.controller.session.status, CastStatus.connecting);
      async.elapse(const Duration(milliseconds: 600));
      expect(r.controller.session.status, CastStatus.casting);
      r.controller.dispose();
    });
  });

  test('discovery stops when the activity detaches and restarts on resume', () {
    fakeAsync((async) {
      final r = Rig();
      unawaited(r.controller.startDiscovery());
      async.elapse(const Duration(seconds: 1));
      expect(r.io.searches, 1);
      r.controller.onLifecycle(AppLifecycleState.detached);
      async.elapse(const Duration(minutes: 1));
      expect(r.io.searches, 1, reason: 'no scans while detached');
      r.controller.onLifecycle(AppLifecycleState.resumed);
      async.elapse(const Duration(seconds: 1));
      expect(r.io.searches, 2);
      // A picker that already closed is not restarted.
      unawaited(r.controller.stopDiscovery());
      r.controller.onLifecycle(AppLifecycleState.detached);
      r.controller.onLifecycle(AppLifecycleState.resumed);
      async.elapse(const Duration(minutes: 1));
      expect(r.io.searches, 2);
      r.controller.dispose();
    });
  });

  Future<void> setMode(Rig r, CastStreamMode mode) =>
      r.store.write(CastDeviceSettings(deviceId: 'uuid:tv', streamMode: mode));

  group('direct mode and keys', () {
    test('error 44: ApiKeyNeeded, markRejected, and the proxy', () async {
      final r = await make(keyCheck: ApiKeyCheck.rejected);
      await setMode(r, CastStreamMode.directApiKey);
      await r.connect();
      expect(r.rejected, ['acct']);
      expect((r.notices.single as ApiKeyNeeded).serverId, 'acct');
      expect(r.controller.session.status, CastStatus.casting);
      expect(r.controller.session.streamMode, CastStreamMode.proxy);
      expect(r.opens, 1);
    });

    test('error 44 on iOS abandons the cast: only ApiKeyNeeded', () async {
      final r = await make(isIOS: true, keyCheck: ApiKeyCheck.rejected);
      await r.connect();
      expect(r.notices.single, isA<ApiKeyNeeded>());
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.opens, 0);
      expect(r.decks, isEmpty);
    });

    test('iOS casts directly: no server, no GENA callback', () async {
      final r = await make(isIOS: true);
      await r.connect();
      expect(r.controller.session.status, CastStatus.casting);
      expect(r.controller.session.streamMode, CastStreamMode.directApiKey);
      expect(r.opens, 0);
      expect(r.factoryArgs!.gena, isNull);
      expect(r.notices, isEmpty);
    });

    test('FirstDirectTokenCast is emitted once across restarts', () async {
      final shown = <bool>{};
      final first = await make(noteClaimed: shown);
      await setMode(first, CastStreamMode.directToken);
      await first.connect();
      expect(first.notices.single, isA<FirstDirectTokenCast>());
      final second = await make(noteClaimed: shown);
      await setMode(second, CastStreamMode.directToken);
      await second.connect();
      expect(second.controller.session.status, CastStatus.casting);
      expect(second.notices, isEmpty);
    });

    test('N1 a failed token-note claim does not end a working cast', () async {
      final r = await make(noteError: StateError('db closed'));
      await setMode(r, CastStreamMode.directToken);
      await r.connect();
      expect(r.controller.session.status, CastStatus.casting);
      expect(r.notices, isEmpty);
    });

    test('a song queued twice is two direct URLs, key in each', () async {
      final song = AudioSource.uri(
        Uri.parse('https://srv/rest/stream.view?id=s1'),
        tag: MediaItem(id: 's1', title: 'T', extras: {'resolvedFormat': 'mp3'}),
      );
      final b = UpnpSourceBridge(
        session: null,
        sink: const [],
        alwaysTranscodeMp3: false,
        plainProtocolInfo: false,
        mp3Url: (_) => null,
        directUrl: (item, {required mp3}) =>
            Uri.parse('https://srv/stream?id=${item.id}&apiKey=k'),
      );
      final media = b.map(song);
      final one = await b.present(
        RemoteEntry(token: 1, source: song, media: media),
      );
      final two = await b.present(
        RemoteEntry(token: 2, source: song, media: media),
      );
      expect(one.url, isNot(two.url));
      expect(one.url.queryParameters['apiKey'], 'k');
    });
  });

  group('sign-out, resume and background', () {
    test(
      'sign-out mid-cast: local paused, renderer stopped, no notice',
      () async {
        final r = await make();
        await r.connect();
        // SessionLifecycleService closes the host session (and disconnects).
        await r.host.close();
        await r.settle();
        await r.settle();
        expect(r.controller.session.status, CastStatus.idle);
        expect(r.switches.last, (remote: false, position: null, play: false));
        expect(r.transport.stops, 1);
        expect(r.transport.disposed, isTrue);
        expect(r.notices, isEmpty);
      },
    );

    test(
      'resume polls the renderer; going to the background does not',
      () async {
        final r = await make();
        await r.connect();
        r.controller.onLifecycle(AppLifecycleState.paused);
        r.controller.onLifecycle(AppLifecycleState.hidden);
        await r.settle();
        expect(r.controller.session.status, CastStatus.casting);
        expect(r.transport.resumes, 0);
        r.controller.onLifecycle(AppLifecycleState.resumed);
        expect(r.transport.resumes, 1);
        expect(r.controller.session.status, CastStatus.casting);
      },
    );

    test('a song with no mp3 transcode fails the connect once', () async {
      final r = await make(switchError: UnsupportedError('No MP3 transcode'));
      await r.connect();
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.notices.single, isA<HandedBackAfterFailure>());
      expect(r.switches.map((s) => s.remote), [true, false]);
    });
  });

  group('rendered casting (BE-15 R1 D)', () {
    late Directory dir;
    final started =
        <({File out, RenderSpec spec, Completer<RenderedTrack> done})>[];
    final cancelled = <File>[];
    late RenderFn current;
    var unstick = Completer<void>();

    /// An engine that ignores the cancel (a wedged mpv teardown) until
    /// [unstick] completes.
    Future<RenderedTrack> hung({
      required String input,
      required File out,
      required RenderSpec spec,
      required Duration sourceDuration,
      required Future<void> cancel,
    }) {
      File('${out.path}.part').writeAsBytesSync([1]);
      started.add((out: out, spec: spec, done: Completer()));
      return unstick.future.then(
        (_) => (file: out, duration: sourceDuration, sampleRate: 44100),
      );
    }

    Future<RenderedTrack> engine({
      required String input,
      required File out,
      required RenderSpec spec,
      required Duration sourceDuration,
      required Future<void> cancel,
    }) {
      final done = Completer<RenderedTrack>();
      File('${out.path}.part').writeAsBytesSync([1]);
      started.add((out: out, spec: spec, done: done));
      unawaited(
        cancel.then((_) {
          cancelled.add(out);
          if (!done.isCompleted) done.completeError(RenderCancelled());
        }),
      );
      return done.future;
    }

    setUp(() {
      started.clear();
      cancelled.clear();
      current = engine;
      unstick = Completer<void>();
      addTearDown(() {
        if (!unstick.isCompleted) unstick.complete();
      });
      final tmp = Platform.environment['TMPDIR'] ?? Directory.systemTemp.path;
      dir = Directory(tmp).createTempSync('ctl_render_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
    });

    Future<RenderCache> cacheOf() async =>
        RenderCache.session(dir, render: current, freeBytes: (_) async => null);

    Future<Rig> rendering({
      bool renderOs = true,
      Duration settleCap = const Duration(milliseconds: 100),
      Duration renderDeadline = const Duration(seconds: 8),
      FakeTransport? transport,
      XfadeTransport? upnp,
    }) {
      rig = Rig(
        makeRender: cacheOf,
        renderOs: renderOs,
        renderDeadline: renderDeadline,
        settleCap: settleCap,
        withTransport: transport,
        upnp: upnp,
      );
      addTearDown(rig.controller.dispose);
      return Future.value(rig);
    }

    /// Every file left under the render root, whatever the session dir.
    List<File> files() => dir.existsSync()
        ? dir.listSync(recursive: true).whereType<File>().toList()
        : <File>[];

    AudioSource song(String id, {double? rg}) {
      final source = AudioSource.uri(
        Uri.file('/m/$id.mp3'),
        tag: MediaItem(id: id, title: id, duration: const Duration(minutes: 3)),
      );
      if (rg != null) source.replayGainDb = rg;
      return source;
    }

    RemoteNavisPlayer deckOf(Rig r) => r.decks.last as RemoteNavisPlayer;

    Future<void> until(bool Function() ready, [String what = '']) async {
      for (var i = 0; i < 1500 && !ready(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(ready(), isTrue, reason: 'condition never held $what');
    }

    List<ProtocolInfo> sinkOf(List<String> entries) => [
      for (final e in entries) ProtocolInfo.tryParse('http-get:*:$e:*')!,
    ];

    test('a sink without WAV gets no render path (BE-35)', () async {
      final r = await rendering();
      r.renderer.sink = sinkOf(['audio/mpeg', 'audio/flac']);
      await r.connect();
      await pumpEventQueue();
      final c = r.controller.session.capabilities;
      expect(
        (c.renderable, c.crossfade, c.replayGain, c.eq),
        (false, false, false, false),
      );
    });

    for (final wav in ['audio/wav', 'audio/x-wav']) {
      test('a sink listing $wav stays renderable (BE-35)', () async {
        final r = await rendering();
        r.renderer.sink = sinkOf(['audio/mpeg', wav]);
        await r.connect();
        await pumpEventQueue();
        final c = r.controller.session.capabilities;
        expect((c.renderable, c.crossfade), (true, true));
      });
    }

    test(
      'proxy + auto + a render OS: the deck renders, flags are on',
      () async {
        final r = await rendering();
        await r.connect();
        final c = r.controller.session.capabilities;
        expect((c.replayGain, c.eq), (true, true));
        expect((c.rendered, c.applyNow), (false, false));
        expect(deckOf(r).capabilities.eq, isTrue);
      },
    );

    test('crossfade: caps follow the deck, a stored no_crossfade starts off '
        'and 12 misses in 20 baked boundaries turn it off (BE-31 C)', () async {
      final r = await rendering();
      await r.connect();
      await pumpEventQueue();
      expect(r.controller.session.capabilities.crossfade, isTrue);
      final hit = deckOf(r).onBakedBoundary!;
      for (var i = 0; i < 20; i++) {
        hit(i >= 11);
      }
      await pumpEventQueue();
      expect(r.controller.session.capabilities.crossfade, isTrue);
      for (var i = 0; i < 20; i++) {
        hit(i >= 12);
      }
      await until(() => !r.controller.session.capabilities.crossfade);
      expect((await r.store.read('uuid:tv')).noCrossfade, isTrue);
    });

    test('a live no_crossfade id keeps crossfade off at connect', () async {
      final r = await rendering();
      await r.store.markNoCrossfade('uuid:tv');
      await r.connect();
      await deckOf(r).setCrossfade(
        const CrossfadeSpec(duration: Duration(seconds: 5), type: 'normal'),
      );
      await pumpEventQueue();
      expect(r.controller.session.capabilities.crossfade, isFalse);
    });

    group('crossfade device caps and auto-off (BE-31 C fix round)', () {
      const spec = CrossfadeSpec(
        duration: Duration(seconds: 5),
        type: 'normal',
      );
      late XfadeTransport x;
      Future<Rig> casting() async {
        x = XfadeTransport();
        final r = await rendering(upnp: x);
        await r.connect();
        await pumpEventQueue();
        return r;
      }

      bool caps(Rig r) => r.controller.session.capabilities.crossfade;

      test('fix 1: the switch stays enabled with the setting off, on and off '
          'again mid-cast', () async {
        final r = await casting();
        expect(caps(r), isTrue, reason: 'setting off at connect');
        await deckOf(r).setCrossfade(spec);
        await deckOf(r).setCrossfade(null);
        await pumpEventQueue();
        expect(caps(r), isTrue, reason: 'toggled off mid-cast');
        await deckOf(r).setCrossfade(spec);
        await pumpEventQueue();
        expect(caps(r), isTrue, reason: 'toggled on mid-cast');
      });

      test(
        'readbackConfirmed reaches the deck: unconfirmed until the renderer '
        'reports time left, or when its readback never works (BE-31 E)',
        () async {
          final r = await casting();
          expect(deckOf(r).readbackConfirmedNow, isFalse);
          x.confirmed = const Duration(seconds: 30);
          expect(deckOf(r).readbackConfirmedNow, isTrue);
          x
            ..confirmed = Duration.zero
            ..readback = false;
          expect(deckOf(r).readbackConfirmedNow, isTrue);
        },
      );

      test('fix 5/8: gaplessNow reaches the deck and a SetNext switch-off '
          'republishes the caps at once', () async {
        final r = await casting();
        expect(caps(r), isTrue);
        x.gaplessOn = false;
        x.onSetNextOff!();
        expect(caps(r), isFalse, reason: 'no deck event needed');
      });

      test('fix 3: stalls trip once per session; the first trip stores '
          'xf_stall only, the session is off now', () async {
        final r = await casting();
        for (var i = 0; i < 8; i++) {
          x.onStall!(paced: true);
        }
        await until(() => !caps(r));
        await pumpEventQueue();
        final s = await r.store.read('uuid:tv');
        expect((s.crossfadeStall, s.noCrossfade), (true, false));
      });

      test('fix 3: a later session tripping within the stored xf_stall '
          'stores no_crossfade', () async {
        final r = await casting();
        await r.store.markCrossfadeStall('uuid:tv');
        await r.controller.disconnect();
        await r.connect();
        await pumpEventQueue();
        for (var i = 0; i < 3; i++) {
          x.onStall!(paced: true);
        }
        await until(() => !caps(r));
        await pumpEventQueue();
        expect((await r.store.read('uuid:tv')).noCrossfade, isTrue);
      });

      test('fix 3: paced starts are the stall rate denominator, unpaced '
          'stalls never count', () async {
        final r = await casting();
        for (var i = 0; i < 100; i++) {
          x.onPacedStart!();
        }
        for (var i = 0; i < 14; i++) {
          x.onStall!(paced: true);
          x.onStall!(paced: false);
        }
        await pumpEventQueue();
        expect(caps(r), isTrue, reason: '14 < 3 x 0.05 x 100');
        x.onStall!(paced: true);
        x.onStall!(paced: true);
        await until(() => !caps(r), '16 paced stalls >= 3 x 0.05 x 100');
      });

      test('fix 8: a manual advance onto T is a miss, whatever the deck '
          'sees', () async {
        final r = await casting();
        final hit = deckOf(r).onBakedBoundary!;
        for (var i = 0; i < 20; i++) {
          if (i < 12) x.onBakedManualAdvance!();
          hit(true);
        }
        await until(() => !caps(r));
        expect((await r.store.read('uuid:tv')).noCrossfade, isTrue);
      });

      test('fix 7: a manual flag whose advance never landed does not taint '
          'a later boundary', () async {
        final r = await casting();
        final hit = deckOf(r).onBakedBoundary!;
        for (var i = 0; i < 12; i++) {
          x.onBakedManualAdvance!(); // the deck never saw this advance
          x.eventsC.add(RemoteStarted(i)); // the track after it started
          await pumpEventQueue();
          hit(true);
        }
        for (var i = 0; i < 8; i++) {
          hit(true);
        }
        await pumpEventQueue();
        expect(caps(r), isTrue);
      });

      test('fix 7/9: the flag is cleared at connect', () async {
        final r = await casting();
        x.onBakedManualAdvance!();
        await r.controller.disconnect();
        await r.connect();
        await pumpEventQueue();
        final hit = deckOf(r).onBakedBoundary!;
        // 11 real misses are one short of the trip (12 in 20): a flag that
        // survived the reconnect would make the first landing the 12th.
        hit(true);
        for (var i = 0; i < 11; i++) {
          hit(false);
        }
        for (var i = 0; i < 8; i++) {
          hit(true);
        }
        await pumpEventQueue();
        expect(caps(r), isTrue);
      });
    });

    test('direct mode, off, no_rendered and a non-render OS: no cache, all '
        'flags false', () async {
      final cases = <String, Future<Rig> Function()>{
        'direct': () async => make(isIOS: true, makeRender: cacheOf),
        'off': () async {
          final r = await rendering();
          await r.store.write(
            const CastDeviceSettings(
              deviceId: 'uuid:tv',
              audioProcessing: CastAudioProcessing.off,
            ),
          );
          return r;
        },
        'no_rendered': () async {
          final r = await rendering();
          await r.store.markNoRendered('uuid:tv');
          return r;
        },
        'macOS or Android': () => rendering(renderOs: false),
        'no factory': () => make(),
      };
      for (final MapEntry(:key, :value) in cases.entries) {
        final r = await value();
        await r.connect();
        final c = r.controller.session.capabilities;
        expect(
          (c.replayGain, c.eq, c.rendered, c.applyNow, c.speed),
          (false, false, false, false, false),
          reason: key,
        );
        expect(deckOf(r).capabilities.eq, isFalse, reason: key);
        await r.controller.disconnect();
      }
    });

    test('the controller hands its render deadline to the deck', () async {
      final transport = _RecordingTransport();
      final r = await rendering(
        transport: transport,
        renderDeadline: const Duration(milliseconds: 50),
      );
      await r.connect();
      await deckOf(r).setAudioSources([song('a', rg: -6)]);
      await until(() => started.isNotEmpty);
      await until(() => transport.loads.isNotEmpty, 'the deadline load');
      expect(transport.loads.single.media.renderedFile, isNull);
      await until(() => cancelled.isNotEmpty, 'the slow job cancelled');
    });

    group('the Android engine behind the cache (BE-32 B)', () {
      const channel = MethodChannel('com.navis.just_audio/render');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      late List<MethodCall> calls;
      late Completer<void> rendering_;

      /// An engine that holds the render until it is cancelled, or answers
      /// [code] at once.
      void fakeEngine({String? code}) {
        calls = [];
        rendering_ = Completer();
        final held = Completer<void>();
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'cancel') {
            held.complete();
            return null;
          }
          final part = File(
            (call.arguments as Map<Object?, Object?>)['part']! as String,
          )..writeAsBytesSync([1]);
          rendering_.complete();
          if (code != null) {
            part.deleteSync();
            return {'code': code};
          }
          await held.future;
          part.deleteSync();
          return {'code': 'cancelled'};
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        current = androidRenderTrack;
      }

      test('a 96 kHz track (engine `rate`) plays untouched and is not counted '
          'toward no_rendered', () async {
        fakeEngine(code: 'rate');
        final transport = _RecordingTransport();
        final r = await rendering(transport: transport);
        await r.connect();
        await deckOf(r).setAudioSources([song('a', rg: -6)]);
        await until(() => transport.loads.isNotEmpty, 'passthrough load');
        expect(transport.loads.single.media.renderedFile, isNull);
        expect(r.controller.session.capabilities.rendered, isFalse);
        expect((await r.store.read('uuid:tv')).noRendered, isFalse);
        expect(files(), isEmpty);
      });

      test('RemoteFailed mid-render cancels the job on the channel', () async {
        fakeEngine();
        final r = await rendering();
        await r.connect();
        await deckOf(r).setAudioSources([song('a', rg: -6)]);
        await rendering_.future;
        r.transport.eventsC.add(const RemoteFailed());
        await until(
          () => calls.any((c) => c.method == 'cancel'),
          'cancel on the channel',
        );
        await until(() => files().isEmpty, 'no files');
      });
    });

    test('rendered and applyNow flip with the current track', () async {
      final r = await rendering();
      await r.connect();
      final deck = deckOf(r);
      await deck.setAudioSources([song('a', rg: -6), song('b')]);
      await until(() => started.isNotEmpty);
      expect(r.controller.session.capabilities.rendered, isFalse);
      expect(r.controller.session.capabilities.renderable, isTrue);
      started.single.done.complete((
        file: started.single.out,
        duration: const Duration(minutes: 3),
        sampleRate: 44100,
      ));
      await until(() => r.controller.session.capabilities.rendered);
      expect(r.controller.session.capabilities.applyNow, isTrue);
      await deck.seek(Duration.zero, index: 1);
      await r.settle();
      expect(r.controller.session.capabilities.rendered, isFalse);
      expect(
        r.controller.session.capabilities.applyNow,
        isTrue,
        reason: 'b is a passthrough of a rendering session',
      );
    });

    test('hand-back mid-render: jobs cancelled, dir empty, local resumes at '
        'the source position', () async {
      final r = await rendering();
      await r.connect();
      await deckOf(r).setAudioSources([song('a', rg: -6)]);
      await until(() => started.isNotEmpty);
      await r.controller.disconnect();
      expect(cancelled, [started.single.out]);
      expect(files(), isEmpty);
      expect(r.switches.last.remote, isFalse);
      // The handler resumes at what the deck reports: source time, still 0
      // since nothing of the render ever played.
      expect(r.switches.last.position, isNull);
      expect(r.backPositions.last, Duration.zero);
      expect(r.controller.session.status, CastStatus.idle);
    });

    test('sign-out also closes the cache before the session', () async {
      final r = await rendering();
      await r.connect();
      await deckOf(r).setAudioSources([song('a', rg: -6)]);
      await until(() => started.isNotEmpty);
      await r.controller.disconnect(signOut: true);
      expect(cancelled, [started.single.out]);
      expect(files(), isEmpty);
      expect(r.session.closes, greaterThan(0));
    });

    group('a render engine that ignores the cancel', () {
      Future<Rig> stuck() async {
        current = hung;
        final r = await rendering();
        await r.connect();
        await deckOf(r).setAudioSources([song('a', rg: -6)]);
        await until(() => started.isNotEmpty);
        return r;
      }

      test('does not hang the hand-back: idle, local, a later connect '
          'works', () async {
        final r = await stuck();
        await r.controller.disconnect().timeout(const Duration(seconds: 3));
        expect(r.controller.session.status, CastStatus.idle);
        expect(r.switches.last.remote, isFalse);
        current = engine;
        await r.connect().timeout(const Duration(seconds: 3));
        expect(r.controller.session.status, CastStatus.casting);
      });

      test('does not hang a sign-out: host closed, local reload done, '
          'idle', () async {
        final r = await stuck();
        await r.controller
            .disconnect(signOut: true)
            .timeout(const Duration(seconds: 3));
        expect(r.controller.session.status, CastStatus.idle);
        expect(r.session.closes, greaterThan(0));
        expect(r.switches.last.remote, isFalse);
        expect(r.transport.stops, 1);
      });

      test('closing late never touches the next session, nor does its '
          'startup sweep touch the closing one', () async {
        final r = await stuck();
        final stuckOut = started.single.out;
        await r.controller.disconnect().timeout(const Duration(seconds: 3));
        current = engine;
        await r.connect();
        await deckOf(r).setAudioSources([song('b', rg: -6)]);
        await until(() => started.length == 2);
        final next = File('${started.last.out.path}.part');
        expect(next.existsSync(), isTrue);
        expect(
          File('${stuckOut.path}.part').existsSync(),
          isTrue,
          reason: 'a closing cache is not a leftover',
        );
        unstick.complete();
        // The late close deletes on a real disk: wait for it, not a fixed time.
        await until(() => !File('${stuckOut.path}.part').existsSync());
        expect(next.existsSync(), isTrue, reason: 'late close hit session 2');
      });
    });

    test('leftovers of a dead session are swept at the next connect', () async {
      final dead = Directory(p.join(dir.path, '${RenderCache.sessionPrefix}x'))
        ..createSync(recursive: true);
      File(p.join(dead.path, 'a.wav')).writeAsBytesSync([1]);
      final other = Directory(p.join(dir.path, 'unrelated'))..createSync();
      final r = await rendering();
      await r.connect();
      expect(dead.existsSync(), isFalse);
      expect(other.existsSync(), isTrue);
    });

    test('sign-out empties the render dir before the host session closes, '
        'a plain hand-back too', () async {
      for (final signOut in [true, false]) {
        started.clear();
        final r = await rendering();
        await r.connect();
        await deckOf(r).setAudioSources([song('a', rg: -6)]);
        await until(() => started.isNotEmpty);
        int? leftAtHostClose;
        r.session.onClosing = () => leftAtHostClose = files().length;
        await r.controller.disconnect(signOut: signOut);
        expect(leftAtHostClose, 0, reason: 'signOut: $signOut');
      }
    });

    group('a deck the handler rebuilds', () {
      RemoteNavisPlayer rebuild(Rig r) => r.lastRemote!() as RemoteNavisPlayer;

      test(
        'is adopted: capabilities, Apply now and the flags follow it',
        () async {
          final r = await rendering(transport: _LoadingTransport());
          await r.connect();
          final rebuilt = rebuild(r);
          await rebuilt.setAudioSources([song('a', rg: -6)], preload: true);
          await until(() => started.isNotEmpty);
          started.single.done.complete((
            file: started.single.out,
            duration: const Duration(minutes: 3),
            sampleRate: 44100,
          ));
          await until(
            () => r.controller.session.capabilities.rendered,
            'rendered',
          );
          expect(r.controller.session.capabilities.applyNow, isTrue);
          // Today's processing differs from the rendered file's: Apply now
          // (through the controller) renders it again on the live deck.
          await rebuilt.setSpeed(1.25);
          unawaited(r.controller.applyProcessingNow());
          await until(() => started.length == 2, 'apply job');
        },
      );

      test('after no_rendered renders nothing', () async {
        final r = await rendering();
        await r.connect();
        for (var i = 1; i <= 3; i++) {
          deckOf(r).onPassthroughRetry!(i, RefusalKind.refused, 10 + i);
          r.transport.eventsC.add(RemoteStarted(10 + i));
          await r.settle();
        }
        expect((await r.store.read('uuid:tv')).noRendered, isTrue);
        final rebuilt = rebuild(r);
        expect(rebuilt.capabilities.eq, isFalse);
        await rebuilt.setAudioSources([song('a', rg: -6)]);
        for (var i = 0; i < 30; i++) {
          await r.settle();
        }
        expect(started, isEmpty);
      });

      test('a retry token of the old deck is not counted for the new '
          'one', () async {
        final r = await rendering();
        await r.connect();
        deckOf(r).onPassthroughRetry!(4, RefusalKind.refused, 5);
        final rebuilt = rebuild(r);
        rebuilt.onPassthroughRetry!(0, RefusalKind.refused, 21);
        rebuilt.onPassthroughRetry!(1, RefusalKind.refused, 22);
        for (final t in [21, 22, 5]) {
          r.transport.eventsC.add(RemoteStarted(t));
        }
        await r.settle();
        expect((await r.store.read('uuid:tv')).noRendered, isFalse);
        expect(rebuilt.capabilities.eq, isTrue);
      });
    });

    test('rendered flips alone on a renderer that sets the rate itself '
        '(applyNow stays false)', () async {
      final r = await rendering(transport: _RateTransport());
      await r.connect();
      await deckOf(r).setAudioSources([song('a', rg: -6)]);
      await until(() => started.isNotEmpty);
      started.single.done.complete((
        file: started.single.out,
        duration: const Duration(minutes: 3),
        sampleRate: 44100,
      ));
      await until(() => r.controller.session.capabilities.rendered);
      expect(r.controller.session.capabilities.applyNow, isFalse);
    });

    group('no_rendered counting', () {
      Future<void> refuse(Rig r, int retry, RefusalKind kind) async {
        deckOf(r).onPassthroughRetry!(retry - 1, kind, retry);
        await r.settle();
      }

      test('3 refused + started -> markNoRendered once, deck stops '
          'rendering', () async {
        final r = await rendering();
        await r.connect();
        expect(r.controller.session.capabilities.renderable, isTrue);
        for (var i = 1; i <= 3; i++) {
          await refuse(r, 10 + i, RefusalKind.refused);
          if (i < 3) {
            r.transport.eventsC.add(RemoteStarted(10 + i));
            await r.settle();
            expect((await r.store.read('uuid:tv')).noRendered, isFalse);
          }
        }
        r.transport.eventsC.add(const RemoteStarted(13));
        r.transport.eventsC.add(const RemoteStarted(13)); // a repeat: no more
        await r.settle();
        expect((await r.store.read('uuid:tv')).noRendered, isTrue);
        expect(deckOf(r).capabilities.eq, isFalse);
        final c = r.controller.session.capabilities;
        expect((c.replayGain, c.eq, c.renderable), (false, false, false));
      });

      test('two counted refusals do not carry into the next session', () async {
        final r = await rendering();
        await r.connect();
        for (var i = 1; i <= 2; i++) {
          await refuse(r, 50 + i, RefusalKind.refused);
          r.transport.eventsC.add(RemoteStarted(50 + i));
        }
        await r.settle();
        await r.controller.disconnect();
        await r.connect();
        await refuse(r, 60, RefusalKind.refused);
        r.transport.eventsC.add(const RemoteStarted(60));
        await r.settle();
        expect((await r.store.read('uuid:tv')).noRendered, isFalse);
      });

      test('neverStarted + started x3 is not counted', () async {
        final r = await rendering();
        await r.connect();
        for (var i = 1; i <= 3; i++) {
          await refuse(r, 20 + i, RefusalKind.neverStarted);
          r.transport.eventsC.add(RemoteStarted(20 + i));
        }
        await r.settle();
        expect((await r.store.read('uuid:tv')).noRendered, isFalse);
        expect(deckOf(r).capabilities.eq, isTrue);
      });

      test('a refusal whose retry never starts is not counted', () async {
        final r = await rendering();
        await r.connect();
        for (var i = 1; i <= 3; i++) {
          await refuse(r, 30 + i, RefusalKind.refused);
        }
        r.transport.eventsC.add(const RemoteStarted(99)); // another token
        await r.settle();
        expect((await r.store.read('uuid:tv')).noRendered, isFalse);
      });

      test('RemoteFailed hands back as before and counts nothing', () async {
        final r = await rendering();
        await r.connect();
        await refuse(r, 41, RefusalKind.refused);
        r.transport.eventsC.add(const RemoteFailed());
        // The hand-back closes the render host (real I/O): wait for idle.
        await until(
          () => r.controller.session.status == CastStatus.idle,
          'hand-back to idle',
        );
        expect((await r.store.read('uuid:tv')).noRendered, isFalse);
        expect(r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
      });
    });
  });

  group('source bridge (mp3 fallback)', () {
    final flac = AudioSource.uri(
      Uri.parse('https://srv/rest/stream.view?id=s1'),
      tag: MediaItem(id: 's1', title: 'T', extras: {'resolvedFormat': 'flac'}),
    );
    UpnpSourceBridge bridge(FakeSession s, {bool always = false}) =>
        UpnpSourceBridge(
          session: s,
          sink: const [],
          alwaysTranscodeMp3: always,
          plainProtocolInfo: false,
          mp3Url: (item) =>
              Uri.parse('https://srv/stream?id=${item.id}&format=mp3'),
        );

    test('a format the sink lacks is served as non-ranged MP3', () async {
      final s = FakeSession();
      final b = bridge(s);
      final media = b.map(flac);
      expect((media.mime, media.ranged), ('audio/mpeg', false));
      final out = await b.present(
        RemoteEntry(token: 1, source: flac, media: media),
      );
      final registered = s.registered.single as UriAudioSource;
      expect(registered.uri.queryParameters['format'], 'mp3');
      expect((registered.tag as MediaItem).extras?['resolvedFormat'], 'mp3');
      expect(out.url, s.registerUrl);
    });

    test('always_transcode_mp3 transcodes even a matching format', () {
      final s = FakeSession();
      final mp3 = AudioSource.uri(
        Uri.parse('https://srv/rest/stream.view?id=s2'),
        tag: MediaItem(
          id: 's2',
          title: 'T',
          extras: {'resolvedFormat': 'flac'},
        ),
      );
      expect(bridge(s, always: true).map(mp3).ranged, isFalse);
    });

    test(
      'a generic renderer transcode stays chunked: no estimate, no cap',
      () async {
        final s = FakeSession();
        final b = bridge(s, always: true);
        await b.present(
          RemoteEntry(token: 1, source: flac, media: b.map(flac)),
        );
        final q = (s.registered.single as UriAudioSource).uri.queryParameters;
        expect(q['format'], 'mp3');
        expect(q.containsKey('estimateContentLength'), isFalse);
        expect(q.containsKey('maxBitRate'), isFalse);
      },
    );
  });

  group('fix round 1', () {
    Future<void> turns(Rig r, [int n = 20]) async {
      for (var i = 0; i < n; i++) {
        await r.settle();
      }
    }

    /// Starts a connect and parks it in the post-switch `actions()` read.
    Future<List<Future<void>>> parkedConnect(Rig r) async {
      r.renderer.actionsGate = Completer<void>();
      await r.controller.startDiscovery();
      final connecting = r.controller.connect(_tv.udn);
      await turns(r);
      expect(r.switches.single.remote, isTrue);
      return [connecting];
    }

    test('F1 RemoteFailed while connecting after the switch: idle, one '
        'notice', () async {
      final r = await make();
      final connecting = (await parkedConnect(r)).single;
      r.transport.eventsC.add(const RemoteFailed());
      await r.settle();
      r.renderer.actionsGate!.complete();
      await connecting;
      await turns(r, 5);
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.notices.single, isA<HandedBackAfterFailure>());
      expect(r.statuses, isNot(contains(CastStatus.casting)));
    });

    test(
      'F1 the host session lost while connecting: idle, one notice',
      () async {
        final r = await make();
        final connecting = (await parkedConnect(r)).single;
        await r.session.close(CastMediaSessionEnd.sessionLost);
        await r.settle();
        r.renderer.actionsGate!.complete();
        await connecting;
        await turns(r, 5);
        expect(r.controller.session.status, CastStatus.idle);
        expect(r.notices.single, isA<HandedBackAfterFailure>());
      },
    );

    test(
      'F2 a host closed from outside while binding hands back silently',
      () async {
        final r = await make(openError: const CastSessionCancelled());
        await r.connect();
        expect(r.controller.session.status, CastStatus.idle);
        expect(r.notices, isEmpty);
        expect(r.switches, isEmpty);
      },
    );

    test('F3 sign-out stops the renderer and closes the host before the '
        'paused hand-back', () async {
      final r = await make();
      await r.connect();
      r.backGate = Completer<void>();
      final out = r.controller.disconnect(signOut: true);
      await turns(r);
      expect(r.transport.stops, 1, reason: 'renderer stopped first');
      expect(r.session.closes, 1, reason: 'host closed first');
      expect(r.switches.last, (remote: false, position: null, play: false));
      r.backGate!.complete();
      await out;
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.transport.stops, 1);
      expect(r.notices, isEmpty);
    });

    // #1694: an exit's disconnect cannot wait for another one's local reload.
    test('a sign-out joining a plain hand-back stops the renderer at once, '
        'once', () async {
      final r = await make();
      await r.connect();
      r.backGate = Completer<void>();
      final plain = r.controller.disconnect();
      await turns(r);
      expect(r.transport.stops, 0);

      final out = r.controller
          .disconnect(signOut: true)
          .timeout(const Duration(seconds: 2));
      final again = r.controller.disconnect(signOut: true);
      await turns(r);
      expect(r.transport.stops, 1, reason: 'the reload is still held');

      r.backGate!.complete();
      await Future.wait([plain, out, again]);
      await r.settle();
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.transport.stops, 1);
      expect(r.transport.disposed, isTrue);
    });

    test('F3 a plain disconnect keeps the order: local first', () async {
      final r = await make();
      await r.connect();
      r.backGate = Completer<void>();
      final out = r.controller.disconnect();
      await turns(r);
      expect(r.transport.stops, 0);
      r.backGate!.complete();
      await out;
      expect(r.transport.stops, 1);
    });

    test('F4 both tracks ended on resume: back at the next track, zero, '
        'paused', () async {
      final r = await make();
      await r.connect();
      r.transport.eventsC
        ..add(const RemoteAdvanced(2))
        ..add(const RemoteExternalTakeover());
      await turns(r, 5);
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.switches.last, (
        remote: false,
        position: Duration.zero,
        play: false,
      ));
      expect(r.notices, isEmpty);
    });

    test('F4 a takeover mid-track keeps the deck position', () async {
      final r = await make();
      await r.connect();
      r.transport.eventsC
        ..add(const RemoteAdvanced(2))
        ..add(const RemotePositionChanged(Duration(seconds: 30)))
        ..add(const RemoteExternalTakeover());
      await turns(r, 5);
      expect(r.switches.last.position, isNull);
    });

    test('F5 direct mode never touches the Wi-Fi lock timer', () {
      fakeAsync((async) {
        final r = Rig(isIOS: true);
        unawaited(r.connect());
        async.elapse(const Duration(seconds: 1));
        expect(r.controller.session.status, CastStatus.casting);
        async.elapse(const Duration(minutes: 16));
        expect((r.relocks, r.unlocks), (0, 0));
        r.controller.dispose();
      });
    });

    test('F6 a manual add by host name stores the vetted address and '
        'connects', () async {
      final r = await make();
      expect(
        await r.controller.addManualDevice('tv.local'),
        ManualDeviceResult.ok,
      );
      expect(r.io.pinnedTo?.address, '192.168.1.50');
      await r.controller.connect('uuid:named');
      expect(r.controller.session.status, CastStatus.casting);
      expect(r.opened.single.host, '192.168.1.50');
      expect(r.switches.single.remote, isTrue);
    });

    test('F7 dispose mid-cast sends the output back, paused', () async {
      final r = await make();
      await r.connect();
      r.controller.dispose();
      await r.settle();
      expect(r.switches.last, (remote: false, position: null, play: false));
    });

    test(
      'S1 a synchronously throwing hand-back cannot abort dispose',
      () async {
        final r = await make();
        await r.connect();
        r.backSyncError = StateError('player not ready');
        expect(r.controller.dispose, returnsNormally);
        await r.settle();
        expect(r.transport.disposed, isTrue);
        expect(r.controller.notices, emitsDone);
      },
    );

    test('N1 a failed remember does not end a working cast', () async {
      final r = await make(rememberError: true);
      await r.connect();
      expect(r.controller.session.status, CastStatus.casting);
    });

    test('F8 a failed connect does not remember the device', () async {
      final r = await make(switchError: StateError('boom'));
      await r.connect();
      expect(await r.store.watchKnownDevices().first, isEmpty);
    });

    test('F8 a signed-out host.open is a silent hand-back', () async {
      final r = await make(openError: const CastSignedOut());
      await r.connect();
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.notices, isEmpty);
    });

    test('F8 an iOS direct abort with no account notifies once', () async {
      final r = await make(
        isIOS: true,
        signedIn: false,
        keyCheck: ApiKeyCheck.rejected,
      );
      await r.connect();
      expect(r.notices.single, isA<HandedBackAfterFailure>());
      expect(r.controller.session.status, CastStatus.idle);
    });

    test(
      'F8 the token note is not spent by a cast lost while connecting',
      () async {
        final shown = <bool>{};
        final r = await make(noteClaimed: shown);
        await setMode(r, CastStreamMode.directToken);
        final connecting = (await parkedConnect(r)).single;
        r.transport.eventsC.add(const RemoteFailed());
        await r.settle();
        r.renderer.actionsGate!.complete();
        await connecting;
        await turns(r, 5);
        expect(shown, isEmpty);
        expect(r.notices.whereType<FirstDirectTokenCast>(), isEmpty);
      },
    );

    test('F8 the lifecycle hook is requested once, on first use', () async {
      final r = await make();
      expect(r.actives, 0);
      await r.controller.startDiscovery();
      await r.controller.connect(_tv.udn);
      await r.controller.disconnect();
      await r.controller.connect(_tv.udn);
      expect(r.actives, 1);
    });

    test('F9 the connected direct deck presents the cover art', () async {
      final r = await make(isIOS: true);
      await r.connect();
      final song = AudioSource.uri(
        Uri.parse('https://srv/rest/stream.view?id=s1'),
        tag: MediaItem(id: 's1', title: 'T', extras: {'resolvedFormat': 'mp3'}),
      );
      final out = await r.lastPresent!(
        RemoteEntry(
          token: 1,
          source: song,
          media: RemoteMedia(
            url: Uri.parse('https://srv/rest/stream.view?id=s1'),
            mime: 'audio/mpeg',
            ranged: true,
          ),
        ),
      );
      expect(out.didl, contains('art?id=art-s1'));
    });

    test('F9 direct mode puts the signed cover art in the DIDL', () async {
      final song = AudioSource.uri(
        Uri.parse('https://srv/rest/stream.view?id=s1'),
        tag: MediaItem(id: 's1', title: 'T', extras: {'resolvedFormat': 'mp3'}),
      );
      final b = UpnpSourceBridge(
        session: null,
        sink: const [],
        alwaysTranscodeMp3: false,
        plainProtocolInfo: false,
        mp3Url: (_) => null,
        directUrl: (item, {required mp3}) => Uri.parse('https://srv/s?id=s1'),
        directArt: (item) => Uri.parse('https://srv/art?id=a1&apiKey=k'),
      );
      final out = await b.present(
        RemoteEntry(token: 1, source: song, media: b.map(song)),
      );
      expect(out.didl, contains('albumArtURI'));
      expect(out.didl, contains('art?id=a1'));
    });
  });

  group('Google Cast discovery', () {
    const castTxt = {'id': 'cast-1', 'fn': 'Kitchen', 'md': 'Chromecast'};
    Rig withCast(FakeCastMdns io, {List<String>? dials}) {
      final r = Rig(
        castDiscovery: CastDiscovery(
          io: io,
          dial: (host, port) {
            dials?.add('$host:$port');
            return _refuse(host, port);
          },
        ),
      );
      addTearDown(r.controller.dispose);
      return r;
    }

    void found(FakeCastMdns io) => io.events.add(
      const CastMdnsFound(
        name: 'Kitchen-1',
        host: '192.168.1.20',
        port: 8009,
        txt: castTxt,
      ),
    );

    test('the merged list holds UPnP and Cast devices; the Cast location '
        'is synthetic', () async {
      final io = FakeCastMdns();
      final r = withCast(io);
      final seen = <CastDiscoveryState>[];
      r.controller.discoveryChanges.listen(seen.add);
      await r.controller.startDiscovery();
      found(io);
      await r.settle();
      final devices = r.controller.discovery.devices;
      expect(devices.map((d) => d.id), ['uuid:tv', 'cast-1']);
      expect(devices.last.kind, CastDeviceKind.cast);
      expect(seen.last.devices.map((d) => d.id), ['uuid:tv', 'cast-1']);
      expect(r.controller.discovery.block, CastDiscoveryBlock.none);
      await r.controller.stopDiscovery();
      expect(io.browses, 1);
    });

    test('the merged list scans while either side scans and keeps the UPnP '
        'block', () async {
      // Cast scanning alone: its restart window is open, the UPnP scan done.
      final io = FakeCastMdns();
      final r = withCast(io);
      await r.controller.startDiscovery();
      await r.settle();
      expect(r.controller.discovery.scanning, isTrue);
      // UPnP scanning alone: the Cast browse failed, the SSDP search runs.
      final failing = FakeCastMdns()..error = StateError('no avahi');
      final held = withCast(failing);
      held.io.searchGate = Completer<void>();
      unawaited(held.controller.startDiscovery());
      await held.settle();
      expect(held.controller.discovery.scanning, isTrue);
      held.io.searchGate!.complete();
      // A UPnP block shows through while Cast works.
      final offline = Rig(
        wifi: false,
        castDiscovery: CastDiscovery(io: FakeCastMdns()),
      );
      addTearDown(offline.controller.dispose);
      await offline.controller.startDiscovery();
      await offline.settle();
      expect(offline.controller.discovery.block, CastDiscoveryBlock.noWifi);
    });

    test('connect to a Cast device during a UPnP session hands that session '
        'back first', () async {
      final io = FakeCastMdns();
      final r = withCast(io);
      await r.connect();
      found(io);
      await r.settle();
      await r.controller.connect('cast-1');
      // The UPnP deck went back (paused) and its renderer was stopped; the
      // refused Cast dial then handed the Cast attempt back too.
      expect(r.switches.map((s) => s.remote), [true, false]);
      expect(r.transport.stops, 1);
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
    });

    test('manual add: a receiver answering both on one host is one merged '
        'row, both entries kept (BE-26)', () async {
      final store = _LocationStore();
      final r = Rig(
        castStore: store,
        castDiscovery: CastDiscovery(
          io: FakeCastMdns(),
          dial: (host, port) async => _AnsweringChannel(),
        ),
      );
      addTearDown(r.controller.dispose);
      // The fake UPnP side stores 192.168.1.50 whatever is typed.
      expect(
        await r.controller.addManualDevice('192.168.1.50'),
        ManualDeviceResult.ok,
      );
      final rows = r.controller.discovery.devices;
      expect(rows, hasLength(1));
      expect(rows.single.id, 'cast:192.168.1.50:8009');
      expect(rows.single.alt?.id, 'uuid:named');
      expect(rows.single.manual, isTrue);
      expect(store.locations.keys, ['uuid:named', 'cast:192.168.1.50:8009']);
    });

    test('manual add: UPnP ok and a Cast receiver at another host keeps both '
        'and remembers the cast:// location', () async {
      final store = _LocationStore();
      final r = Rig(
        castStore: store,
        castDiscovery: CastDiscovery(
          io: FakeCastMdns(),
          dial: (host, port) async => _AnsweringChannel(),
        ),
      );
      addTearDown(r.controller.dispose);
      expect(
        await r.controller.addManualDevice('192.168.1.60'),
        ManualDeviceResult.ok,
      );
      expect(
        r.controller.discovery.devices.map((d) => d.id),
        containsAll(['uuid:named', 'cast:192.168.1.60:8009']),
      );
      expect(
        store.locations['cast:192.168.1.60:8009'],
        'cast://192.168.1.60:8009',
      );
    });

    test('a refused Cast dial hands back with exactly one notice', () async {
      final io = FakeCastMdns();
      final r = withCast(io);
      await r.controller.startDiscovery();
      found(io);
      await r.settle();
      await r.controller.connect('cast-1');
      expect(r.controller.session.status, CastStatus.idle);
      expect(r.statuses, [
        CastStatus.connecting,
        CastStatus.handingBack,
        CastStatus.idle,
      ]);
      expect(r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
      expect(r.switches, isEmpty, reason: 'nothing was switched yet');
      expect(r.session.closes, greaterThan(0));
    });

    test('a failing Cast browse leaves UPnP listed and unblocked', () async {
      final io = FakeCastMdns()..error = StateError('no avahi');
      final r = withCast(io);
      await r.controller.startDiscovery();
      await r.settle();
      expect(r.controller.discovery.devices.map((d) => d.id), ['uuid:tv']);
      expect(r.controller.discovery.block, CastDiscoveryBlock.none);
    });

    test('a Cast start that never finishes does not delay UPnP', () async {
      final r = Rig(castDiscovery: HungCastDiscovery());
      addTearDown(r.controller.dispose);
      await r.controller.startDiscovery().timeout(const Duration(seconds: 2));
      expect(r.controller.discovery.devices.map((d) => d.id), ['uuid:tv']);
    });

    test(
      'stop and the detach/resume lifecycle drive both discoveries',
      () async {
        final io = FakeCastMdns();
        final r = withCast(io);
        await r.controller.startDiscovery();
        r.controller.onLifecycle(AppLifecycleState.detached);
        await r.settle();
        expect(io.events.hasListener, isFalse);
        r.controller.onLifecycle(AppLifecycleState.resumed);
        await r.settle();
        expect(io.browses, 2);
        expect(io.events.hasListener, isTrue);
        await r.controller.stopDiscovery();
        await r.settle();
        expect(io.events.hasListener, isFalse);
      },
    );

    test('manual add: UPnP failing and a Cast receiver answering is ok and '
        'remembered', () async {
      // The channel answers from the Cast side of the probe.
      final dials = <String>[];
      final r = Rig(
        castDiscovery: CastDiscovery(
          io: FakeCastMdns(),
          dial: (host, port) async {
            dials.add('$host:$port');
            return _AnsweringChannel();
          },
        ),
      );
      addTearDown(r.controller.dispose);
      r.io.manualFound = false;
      expect(
        await r.controller.addManualDevice('192.168.1.60'),
        ManualDeviceResult.ok,
      );
      expect(dials, ['192.168.1.60:8009']);
      const id = 'cast:192.168.1.60:8009';
      expect(r.controller.discovery.devices.map((d) => d.id), contains(id));
      final known = await r.store.watchKnownDevices().first;
      expect(known.map((d) => d.id), contains(id));
    });

    test('manual add: neither side answering keeps the UPnP result', () async {
      final dials = <String>[];
      final r = withCast(FakeCastMdns(), dials: dials);
      r.io.manualFound = false;
      expect(
        await r.controller.addManualDevice('192.168.1.60:9999'),
        ManualDeviceResult.notARenderer,
      );
      expect(dials, ['192.168.1.60:9999']);
    });

    test('manual add: UPnP unreachable and a non-TLS Cast port is '
        'notARenderer', () async {
      final r = Rig(
        castDiscovery: CastDiscovery(
          io: FakeCastMdns(),
          dial: (_, _) => Future.error(HandshakeException('not TLS')),
        ),
      );
      addTearDown(r.controller.dispose);
      r.io.manualUnreachable = true;
      expect(
        await r.controller.addManualDevice('192.168.1.50'),
        ManualDeviceResult.notARenderer,
      );
    });

    test('manual add: UPnP and Cast both unreachable is unreachable', () async {
      final r = Rig(
        castDiscovery: CastDiscovery(
          io: FakeCastMdns(),
          dial: (_, _) => Future.error(const SocketException('refused')),
        ),
      );
      addTearDown(r.controller.dispose);
      r.io.manualUnreachable = true;
      expect(
        await r.controller.addManualDevice('192.168.1.50'),
        ManualDeviceResult.unreachable,
      );
    });

    test(
      'manual add: a public address is notLocal and nothing is dialled',
      () async {
        final dials = <String>[];
        final r = withCast(FakeCastMdns(), dials: dials);
        expect(
          await r.controller.addManualDevice('8.8.8.8'),
          ManualDeviceResult.notLocal,
        );
        expect(dials, isEmpty);
      },
    );

    test('dispose closes the Cast browse', () async {
      final io = FakeCastMdns();
      final r = withCast(io);
      await r.controller.startDiscovery();
      expect(io.events.hasListener, isTrue);
      r.controller.dispose();
      await r.settle();
      expect(io.events.hasListener, isFalse);
    });
  });

  group('providers', () {
    test('flag off uses the fake controller', () {
      final c = ProviderContainer(
        overrides: [castingEnabledProvider.overrideWithValue(false)],
      );
      addTearDown(c.dispose);
      expect(c.read(castControllerProvider), isA<FakeCastController>());
    });

    test('flag on builds the real controller without doing I/O', () {
      final c = ProviderContainer(
        overrides: [
          castingEnabledProvider.overrideWithValue(true),
          castDeviceSettingsStoreProvider.overrideWithValue(
            FakeCastController(),
          ),
        ],
      );
      addTearDown(c.dispose);
      final controller = c.read(castControllerProvider);
      expect(controller, isA<UpnpCastController>());
      expect(controller.session.status, CastStatus.idle);
    });
  });
}
