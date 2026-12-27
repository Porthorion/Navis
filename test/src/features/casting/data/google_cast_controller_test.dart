import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:logger/logger.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_discovery.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_transport.dart';
import 'package:navis/src/features/casting/data/navidrome_native_client.dart'
    show ApiKeyCheck;
import 'package:navis/src/features/casting/data/navis_cast_api_key_controller.dart'
    show CastSessionKey;
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/remote_navis_player.dart';
import 'package:navis/src/utils/app_logger.dart';

import '../../../../features/casting/googlecast/cast_test_support.dart' as cs;
import '../../../../features/casting/googlecast/cast_transport_test.dart'
    as ct
    show FakeReceiver;
import 'upnp_cast_controller_test.dart'
    as up
    show FakeCastMdns, GatedStore, Rig;

const _s = Duration(seconds: 1);
const _key = CastSessionKey(
  serverId: 'acct',
  key: 'cast_key_1',
  playerId: 'p1',
  name: 'navis-cast-aa11bb22',
);
final _leak = RegExp('[?&](u|t|s|p|apiKey|jwt)=');
const _castTxt = {'id': 'cast-1', 'fn': 'Kitchen', 'md': 'Chromecast'};

/// A song as the queue hands it to the deck.
AudioSource _song(String id, {String format = 'flac', int? rate, int? kbps}) =>
    AudioSource.uri(
      Uri.parse('https://srv/rest/stream?id=$id'),
      tag: MediaItem(
        id: id,
        title: 'T$id',
        artist: 'A$id',
        album: 'B$id',
        duration: const Duration(minutes: 3),
        extras: {
          'resolvedFormat': format,
          'resolvedSampleRate': ?rate,
          'resolvedBitRate': ?kbps,
        },
      ),
    );

/// A radio station: the proxy relays it live.
AudioSource _radio() => AudioSource.uri(
  Uri.parse('http://radio.example/live'),
  tag: const MediaItem(id: 'radio:a', title: 'A', extras: {'isRadio': true}),
);

/// The proxy URL a registered song is served at (the extension is the format).
Uri _served(IndexedAudioSource s) {
  final uri = (s as UriAudioSource).uri;
  final ext = uri.queryParameters['format'] ?? 'flac';
  return Uri.parse(
    'http://192.168.1.2:9/s/tok/${uri.queryParameters['id']}.$ext',
  );
}

/// A UPnP controller with a Cast receiver behind it, driven in fakeAsync.
class H {
  new(
    this.async, {
    List<AudioSource>? preload,
    this.store,
    bool isIOS = false,
    bool rejected = false,
    String receiverApp = '',
    DateTime Function()? now,
    Future<RenderCache> Function()? makeRender,
  }) {
    mdns = up.FakeCastMdns();
    cast = cs.Rig(async);
    fake = ct.FakeReceiver(cast);
    cast.media = fake.on;
    r = up.Rig(
      isIOS: isIOS,
      keyCheck: rejected ? ApiKeyCheck.rejected : ApiKeyCheck.ok,
      castStore: store,
      makeRender: makeRender,
      castReceiverAppId: receiverApp,
      now: now,
      castDiscovery: CastDiscovery(
        io: mdns,
        lookup: (h) async => [InternetAddress(h)],
        dial: (_, _) => cast.dial(),
      ),
    );
    r.preload = preload;
    r.preloadLoad = true;
    r.urlFor = _served;
    // A transcode URL carries credentials: a proxy bypass would show.
    r.mp3Of = (item) => Uri.parse(
      'https://srv/stream?id=${item.id}&format=mp3&u=admin&t=tok&s=salt',
    );
  }

  final FakeAsync async;

  /// Holds the connect inside `_goLive` when set.
  final up.GatedStore? store;
  late final up.FakeCastMdns mdns;
  late final cs.Rig cast;
  late final ct.FakeReceiver fake;
  late final up.Rig r;
  late int baseTimers;
  int mints = 0;

  /// The receiver STOPs already sent each time a key was revoked.
  final stopsAtRevoke = <int>[];

  /// Mints [key] (null: none) at once; the revoke records [stopsAtRevoke].
  void keys([CastSessionKey? key = _key]) {
    r
      ..mint = () async {
        mints++;
        return key;
      }
      ..onRevoke = (_) async => stopsAtRevoke.add(appStops);
  }

  /// The stream mode chosen for a receiver.
  void mode(CastStreamMode m, {String id = 'cast-1'}) =>
      unawaited(r.store.write(CastDeviceSettings(deviceId: id, streamMode: m)));

  void pump([Duration d = Duration.zero]) {
    async.flushMicrotasks();
    if (d > Duration.zero) async.elapse(d);
  }

  CastSessionState get s => r.controller.session;

  /// Starts discovery and lists the Cast receiver.
  void discover() {
    unawaited(r.controller.startDiscovery());
    pump(_s);
    mdns.events.add(
      const CastMdnsFound(
        name: 'Kitchen-1',
        host: '192.168.1.20',
        port: 8009,
        txt: _castTxt,
      ),
    );
    pump(const Duration(seconds: 5));
    baseTimers = async.pendingTimers.length;
  }

  /// Lists one more Cast receiver (`md` Google Cast Group makes a group).
  void addDevice(String id, String fn, String ip, {String md = 'Chromecast'}) {
    mdns.events.add(
      CastMdnsFound(
        name: '$fn-$id',
        host: ip,
        port: 8009,
        txt: {'id': id, 'fn': fn, 'md': md},
      ),
    );
    pump(const Duration(seconds: 1));
  }

  /// The levels of every SET_VOLUME frame sent.
  List<Object?> get volumeFrames => [
    for (final m in cast.channels.expand((c) => c.sent))
      if (m.json!['type'] == 'SET_VOLUME')
        (m.json!['volume'] as Map<String, dynamic>)['level'],
  ];

  Future<void> connect([Duration d = const Duration(seconds: 3)]) {
    final f = r.controller.connect('cast-1');
    pump(d);
    return f;
  }

  Future<void> disconnect({bool signOut = false, Duration d = _s}) {
    final f = r.controller.disconnect(signOut: signOut);
    pump(d);
    return f;
  }

  /// The receiver plays on at 12 s: the deck has a position of its own.
  void playOn() {
    fake
      ..time = 12
      ..broadcast();
    pump(_s);
  }

  /// Every frame any channel sent, as raw JSON text.
  Iterable<String> get payloads =>
      cast.channels.expand((c) => c.sent.map((m) => m.payloadUtf8 ?? ''));

  Iterable<String> get types => cast.channels.expand((c) => c.types);

  /// Receiver-namespace STOPs (the app stop), not media STOPs.
  int get appStops => cast.channels
      .expand((c) => c.sent)
      .where((m) => m.namespace == cs.castRecvNs && m.json!['type'] == 'STOP')
      .length;

  /// Each queued item's `contentId`.
  List<String> get contentIds => [
    for (final i in items)
      (i['media'] as Map<String, dynamic>)['contentId'] as String,
  ];

  /// Each queued item's cover URL, null when it has none.
  List<String?> get imageUrls => [
    for (final i in items)
      (((i['media'] as Map<String, dynamic>)['metadata']
                  as Map<String, dynamic>)['images']
              as List?)
          ?.map((e) => (e as Map)['url'] as String)
          .firstOrNull,
  ];

  List<Map<String, dynamic>> get items =>
      (fake.of('QUEUE_LOAD').single['items'] as List)
          .cast<Map<String, dynamic>>();
}

void _t(
  String name,
  void Function(H h) body, {
  List<AudioSource>? preload,
  bool gated = false,
  bool isIOS = false,
  bool rejected = false,
  String receiverApp = '',
  DateTime Function()? now,
}) => test(
  name,
  () => fakeAsync((async) {
    final h = H(
      async,
      preload: preload ?? [_song('1'), _song('2', format: 'alac')],
      store: gated ? up.GatedStore() : null,
      isIOS: isIOS,
      rejected: rejected,
      receiverApp: receiverApp,
      now: now,
    );
    addTearDown(h.r.controller.dispose);
    body(h);
    h.r.controller.dispose();
    async.flushMicrotasks();
  }),
);

void main() {
  _crossfadeGroup();
  _t('the controller hands the library track meta to the Cast LOAD', (h) {
    h.r.trackMeta = (item) => (
      albumArtist: 'AA${item.id}',
      track: 3,
      disc: 1,
      year: 1999,
      genre: null,
    );
    h.discover();
    unawaited(h.connect());
    h.pump();
    final metas = [
      for (final i in h.items)
        (i['media'] as Map<String, dynamic>)['metadata']
            as Map<String, dynamic>,
    ];
    expect(metas.map((m) => m['albumArtist']), ['AA1', 'AA2']);
    expect(metas.first['trackNumber'], 3);
    expect(metas.first['discNumber'], 1);
    expect(metas.first['releaseDate'], '1999');
  });

  _t('C1 proxy connect: one LAUNCH then QUEUE_LOAD through the proxy', (h) {
    h.discover();
    unawaited(h.connect());
    expect(h.cast.count('LAUNCH'), 1);
    final frames = h.cast.channels.single.types.toList();
    expect(frames.indexOf('LAUNCH'), lessThan(frames.indexOf('QUEUE_LOAD')));
    expect(h.fake.count('QUEUE_LOAD'), 1);
    for (final item in h.items) {
      final media = item['media'] as Map<String, dynamic>;
      expect(media['contentId'], startsWith('http://192.168.1.2:9/s/tok/'));
      expect((media['metadata'] as Map<String, dynamic>)['metadataType'], 3);
    }
    // The ALAC song went through its transcode URL, never to the receiver.
    expect(h.r.session.registered, hasLength(2));
    expect(
      RegExp('[?&](u|t|s|p|apiKey|jwt)=').hasMatch(h.payloads.join('\n')),
      isFalse,
    );
    expect(h.s.status, CastStatus.casting);
    expect(h.s.streamMode, CastStreamMode.proxy);
    expect(h.s.capabilities.gapless, isFalse);
    expect(h.s.device?.kind, CastDeviceKind.cast);
    expect(h.r.notices, isEmpty);
  });

  _t('a proxied Cast paused for 15 min lets the locks go, Play takes them '
      'again (casting-4)', (h) {
    h.discover();
    unawaited(h.connect());
    final deck = h.r.decks.single;
    unawaited(deck.play());
    h.pump(const Duration(minutes: 15));
    expect(h.r.unlocks, 0);
    unawaited(deck.pause());
    h.pump(const Duration(minutes: 15));
    expect(h.r.unlocks, 1);
    expect(h.s.status, CastStatus.casting);
    final relocks = h.r.relocks;
    unawaited(deck.play());
    h.pump();
    expect(h.r.relocks, relocks + 1);
  });

  test('C1b a cover is served by the proxy: art is the registerArt URL', () async {
    final dir = Directory.systemTemp.createTempSync('c6bc');
    addTearDown(() => dir.deleteSync(recursive: true));
    // File.exists is real I/O, so this one runs outside fakeAsync.
    final h = H(FakeAsync(), preload: [_song('1')]);
    addTearDown(h.r.controller.dispose);
    h.r.cover = File('${dir.path}/c.jpg')..writeAsBytesSync([9]);
    unawaited(h.r.controller.startDiscovery());
    h.mdns.events.add(
      const CastMdnsFound(
        name: 'Kitchen-1',
        host: '192.168.1.20',
        port: 8009,
        txt: _castTxt,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    // Real timers: the receiver answers from microtasks, nothing waits on time.
    await h.r.controller.connect('cast-1');
    for (var i = 0; i < 50 && h.fake.count('QUEUE_LOAD') == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final media = h.items.single['media'] as Map<String, dynamic>;
    final images =
        (media['metadata'] as Map<String, dynamic>)['images'] as List;
    expect((images.single as Map)['url'], 'http://192.168.1.2:9/s/tok/art.jpg');
    expect(h.r.session.arts.single.path, h.r.cover!.path);
  });

  _t(
    'C2 an ALAC song registers the MP3 URL and cuts seek; 96 kHz FLAC keeps '
    'FLAC',
    (h) {
      h.discover();
      unawaited(h.connect());
      final alac = h.r.session.registered.last as UriAudioSource;
      expect(alac.uri.queryParameters['format'], 'mp3');
      // The first (current) song is FLAC and seekable; the deck follows it.
      expect(h.s.capabilities.seek, isTrue);
    },
    preload: [
      _song('1', rate: 96000),
      _song('2', format: 'alac'),
    ],
  );

  _t('C2b a transcode current at connect: session seek is off', (h) {
    h.discover();
    unawaited(h.connect());
    final registered = h.r.session.registered.single as UriAudioSource;
    expect(registered.uri.queryParameters['format'], 'mp3');
    final media = h.items.single['media'] as Map<String, dynamic>;
    expect(media['contentType'], 'audio/flac'.replaceAll('flac', 'mpeg'));
    expect(h.r.castingSeeks.first, isFalse);
    expect(h.s.capabilities.seek, isFalse);
  }, preload: [_song('1', format: 'alac')]);

  _t('C2c 96 kHz FLAC stays FLAC with seek on; 192 kHz goes MP3', (h) {
    h.discover();
    unawaited(h.connect());
    final media = h.items.first['media'] as Map<String, dynamic>;
    expect(media['contentType'], 'audio/flac');
    expect(h.items[1]['media']['contentType'], 'audio/mpeg');
    expect(h.s.capabilities.seek, isTrue);
  }, preload: [_song('1', rate: 96000), _song('2', rate: 192000)]);

  _t('C7s a receiver without PLAYBACK_RATE turns session speed off silently', (
    h,
  ) {
    h.fake.mask = 1 | 2 | 4; // no 8192
    h.discover();
    unawaited(h.connect());
    h.pump(const Duration(seconds: 2));
    expect(h.s.status, CastStatus.casting);
    expect(h.s.capabilities.speed, isFalse);
    expect(h.fake.count('SET_PLAYBACK_RATE'), 0);
    expect(h.r.notices, isEmpty);
  }, preload: [_song('1')]);

  _t('C7t a receiver with PLAYBACK_RATE keeps session speed', (h) {
    h.fake.mask = 1 | 2 | 4 | 8192;
    h.discover();
    unawaited(h.connect());
    h.pump(const Duration(seconds: 2));
    expect(h.s.capabilities.speed, isTrue);
  }, preload: [_song('1')]);

  group('C3 takeover is silent and never stopped', () {
    void expectSilent(H h) {
      h.pump(const Duration(seconds: 2));
      expect(h.s.status, CastStatus.idle);
      expect(h.r.notices, isEmpty);
      expect(h.r.switches.last, (remote: false, position: null, play: false));
      expect(h.fake.count('STOP'), 0, reason: 'no media STOP');
      expect(h.appStops, 0, reason: 'no receiver STOP');
    }

    _t('another app in RECEIVER_STATUS', (h) {
      h.discover();
      unawaited(h.connect());
      expect(h.s.status, CastStatus.casting);
      h.playOn();
      h.cast.apps = [cs.castApp('other', 'YouTube')];
      h.cast.channels.last.push(cs.castRecvNs, h.cast.status(0));
      expectSilent(h);
    });

    _t('a foreign LOAD', (h) {
      h.discover();
      unawaited(h.connect());
      expect(h.s.status, CastStatus.casting);
      h.playOn();
      // Another sender loads its own media: the status no longer carries our
      // customData nonce.
      h.fake.queue
        ..clear()
        ..add({
          'itemId': 99,
          'media': {'contentId': 'http://elsewhere/x.mp3'},
          'customData': {'navis': 1, 's': 'other'},
        });
      h.fake
        ..current = 99
        ..session += 1
        ..state = 'PLAYING'
        ..broadcast();
      expectSilent(h);
    });

    _t('a foreign LOAD while the connect is still going', (h) {
      h.discover();
      final f = h.r.controller.connect('cast-1');
      h.pump(const Duration(seconds: 3));
      expect(h.s.status, CastStatus.connecting);
      expect(h.fake.count('QUEUE_LOAD'), 1);
      h.fake.queue
        ..clear()
        ..add({
          'itemId': 99,
          'media': {'contentId': 'http://elsewhere/x.mp3'},
          'customData': {'navis': 1, 's': 'other'},
        });
      h.fake
        ..current = 99
        ..session += 1
        ..state = 'PLAYING'
        ..broadcast();
      h.pump(_s);
      h.store!.gate.complete();
      unawaited(f);
      expectSilent(h);
    }, gated: true);
  });

  _t('C4 reconnect budget spent: exactly one notice, idle', (h) {
    h.discover();
    unawaited(h.connect());
    expect(h.s.status, CastStatus.casting);
    h.cast.blackhole = true;
    h.pump(const Duration(seconds: 60));
    expect(h.s.status, CastStatus.idle);
    expect(h.r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
    expect(h.r.notices, hasLength(1));
  });

  _t('C5 one socket drop with our app still there: still casting, no LAUNCH', (
    h,
  ) {
    h.discover();
    unawaited(h.connect());
    expect(h.cast.count('LAUNCH'), 1);
    h.cast.channels.last.fail();
    h.pump(const Duration(seconds: 5));
    expect(h.cast.channels, hasLength(2));
    expect(h.cast.count('LAUNCH'), 1, reason: 'the re-dial never launches');
    expect(h.s.status, CastStatus.casting);
    expect(h.r.notices, isEmpty);
  });

  _t('C6 a QUEUE_LOAD nobody acknowledges: notice and a receiver STOP', (h) {
    h.fake.silent = true;
    h.discover();
    unawaited(h.connect(const Duration(seconds: 40)));
    expect(h.s.status, CastStatus.idle);
    expect(h.r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
    expect(h.appStops, 1, reason: 'the late-starting media must not play on');
  });

  _t('C7 disconnect before any MEDIA_STATUS stops the receiver app', (h) {
    h.discover();
    unawaited(h.connect());
    expect(h.s.status, CastStatus.casting);
    unawaited(h.disconnect());
    expect(h.s.status, CastStatus.idle);
    expect(h.appStops, 1);
    expect(h.cast.channels.single.closeCalls, 1);
    expect(h.r.notices, isEmpty);
  }, preload: const []);

  _t('C9 sign-out stops the receiver before the paused hand-back', (h) {
    h.discover();
    unawaited(h.connect());
    var stopsAtSwitch = -1;
    h.r.backGate = Completer<void>();
    // The paused hand-back is the switch to the local deck.
    final before = h.r.switches.length;
    unawaited(h.disconnect(signOut: true, d: const Duration(seconds: 2)));
    expect(h.r.switches, hasLength(before + 1));
    stopsAtSwitch = h.appStops;
    expect(stopsAtSwitch, 1, reason: 'STOP went out before the switch');
    expect(h.s.status, CastStatus.handingBack, reason: 'still paused');
    h.r.backGate!.complete();
    h.pump(_s);
    expect(h.s.status, CastStatus.idle);
  });

  group('C10 the receiver STOP outlives the hand-back cap', () {
    _t('a slow status check: idle within the cap, the STOP still goes out', (
      h,
    ) {
      h.discover();
      unawaited(h.connect());
      expect(h.s.status, CastStatus.casting);
      h.cast.statusDelay = const Duration(milliseconds: 1500);
      unawaited(h.disconnect(d: const Duration(milliseconds: 1100)));
      expect(h.s.status, CastStatus.idle, reason: 'the cap is 1 s');
      expect(h.appStops, 0);
      expect(h.cast.channels.single.closeCalls, 0, reason: 'not yet disposed');
      h.pump(const Duration(seconds: 2));
      expect(h.appStops, 1, reason: 'the STOP follows the slow reply');
      expect(h.cast.channels.single.closeCalls, 1);
      expect(h.async.pendingTimers, hasLength(h.baseTimers));
    });

    _t('a muted receiver: idle within the cap, the session gone by 5 s', (h) {
      h.discover();
      unawaited(h.connect());
      expect(h.s.status, CastStatus.casting);
      h.cast.blackhole = true;
      unawaited(h.disconnect(d: const Duration(milliseconds: 2500)));
      expect(h.s.status, CastStatus.idle, reason: 'media 1 s + app 1 s caps');
      h.pump(const Duration(seconds: 6));
      expect(h.appStops, 0);
      expect(h.cast.channels.single.closeCalls, greaterThanOrEqualTo(1));
      expect(h.async.pendingTimers, hasLength(h.baseTimers));
    });

    _t('the media STOP goes out before the receiver STOP', (h) {
      h.discover();
      unawaited(h.connect());
      unawaited(h.disconnect());
      final stops = [
        for (final m in h.cast.channels.expand((c) => c.sent))
          if (m.json!['type'] == 'STOP') m.namespace,
      ];
      expect(stops, [cs.castMediaNs, cs.castRecvNs]);
    });

    _t('controller dispose() sends the receiver STOP, slow status or not', (h) {
      h.discover();
      unawaited(h.connect());
      expect(h.s.status, CastStatus.casting);
      h.cast.statusDelay = const Duration(milliseconds: 1500);
      h.r.controller.dispose();
      h.pump(const Duration(seconds: 3));
      expect(h.appStops, 1);
      expect(h.cast.channels.single.closeCalls, 1);
    });
  });

  group('C8 an overtaken connect leaves nothing behind', () {
    void expectClean(H h, {Set<String> allowed = const {}}) {
      expect(h.s.status, CastStatus.idle);
      expect(h.r.notices, isEmpty);
      expect(h.r.session.closes, greaterThan(0), reason: 'host closed');
      for (final c in h.cast.channels) {
        expect(c.closeCalls, greaterThanOrEqualTo(1));
      }
      expect(h.async.pendingTimers, hasLength(h.baseTimers));
    }

    _t('host open', (h) {
      h.discover();
      h.r.openGate = Completer<void>();
      final f = h.r.controller.connect('cast-1');
      h.pump(_s);
      expect(h.r.opens, 1);
      unawaited(h.disconnect());
      h.r.openGate!.complete();
      h.pump(const Duration(seconds: 3));
      unawaited(f);
      expectClean(h);
      expect(h.cast.channels, isEmpty, reason: 'never dialled');
    });

    _t('host open, then the controller is disposed', (h) {
      h.discover();
      h.r.openGate = Completer<void>();
      final f = h.r.controller.connect('cast-1');
      h.pump(_s);
      expect(h.r.opens, 1);
      h.r.controller.dispose();
      h.r.openGate!.complete();
      h.pump(const Duration(seconds: 3));
      unawaited(f);
      expect(h.r.session.closes, 1, reason: 'the overtaken open is closed');
      expect(h.cast.channels, isEmpty, reason: 'never dialled');
    });

    _t('dial', (h) {
      h.discover();
      h.cast.dialGate = Completer<void>();
      final f = h.r.controller.connect('cast-1');
      h.pump(_s);
      expect(h.cast.dialTimes, hasLength(1));
      unawaited(h.disconnect());
      h.cast.dialGate!.complete();
      h.pump(const Duration(seconds: 3));
      unawaited(f);
      expectClean(h);
      expect(h.cast.channels.single.sent, isEmpty);
    });

    _t('LAUNCH', (h) {
      h.discover();
      h.cast.launch = 'silent';
      final f = h.r.controller.connect('cast-1');
      h.pump(const Duration(seconds: 2));
      final sent = h.types.length;
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 30));
      unawaited(f);
      expectClean(h);
      expect(h.types.length, sent, reason: 'nothing after the disconnect');
    });

    _t('output switch', (h) {
      h.discover();
      h.r.switchGate = Completer<void>();
      final f = h.r.controller.connect('cast-1');
      h.pump(const Duration(seconds: 3));
      expect(h.r.switches, hasLength(1));
      final sent = h.types.length;
      unawaited(h.disconnect());
      h.r.switchGate!.complete();
      h.pump(const Duration(seconds: 30));
      unawaited(f);
      expectClean(h);
      expect(
        h.types.skip(sent).toSet().difference({'GET_STATUS', 'STOP', 'CLOSE'}),
        isEmpty,
        reason: 'only the app stop and the close follow',
      );
    });
  });

  group('BE-28 P3 live now-playing push to the Navis receiver', () {
    const nav = 'NAVIS1';
    const ns = 'urn:x-cast:com.porthorion.navis';
    const station = MediaItem(
      id: 'radio:a',
      title: 'Artist - Song',
      artist: 'Artist',
      extras: {'isRadio': true},
    );

    void pushTest(
      String name,
      void Function(H h) body, {
      String app = nav,
      List<AudioSource>? preload,
    }) => _t(
      name,
      (h) {
        h.cast.appNamespaces[nav] = [ns];
        body(h);
      },
      receiverApp: app,
      preload: preload ?? [_radio()],
    );

    List<Map<String, dynamic>> pushes(H h) => [
      for (final m in h.cast.channels.expand((c) => c.sent))
        if (m.namespace == ns) m.json!,
    ];

    pushTest('P1 a station on the Navis receiver: NOW_PLAYING with the exact '
        'LOAD contentId', (h) {
      h.r.nowItem = station;
      h.discover();
      unawaited(h.connect());
      h.pump();
      expect(h.s.status, CastStatus.casting);
      expect(pushes(h), [
        {
          'v': 1,
          'type': 'NOW_PLAYING',
          'contentId': h.contentIds.single,
          'title': 'Artist - Song',
          'artist': 'Artist',
        },
      ]);
      // A new title later is one more push for the same contentId.
      h.r.nowPlaying.add(station.copyWith(title: 'Next Song', artist: 'Other'));
      h.pump();
      expect(pushes(h), hasLength(2));
      expect(pushes(h).last['title'], 'Next Song');
      expect(pushes(h).last['contentId'], h.contentIds.single);
    });

    pushTest('P2 the Default Media Receiver never gets a push', (h) {
      h.r.nowItem = station;
      h.discover();
      unawaited(h.connect());
      h.pump();
      h.r.nowPlaying.add(station.copyWith(title: 'Next'));
      h.pump();
      expect(h.s.status, CastStatus.casting);
      expect(pushes(h), isEmpty);
    }, app: '');

    pushTest('P3 songs get no push, nor does a non-station item', (h) {
      h.r.nowItem = const MediaItem(id: '1', title: 'T1');
      h.discover();
      unawaited(h.connect());
      h.pump();
      h.r.nowPlaying.add(const MediaItem(id: '2', title: 'T2'));
      h.r.nowPlaying.add(station);
      h.pump();
      expect(pushes(h), isEmpty, reason: 'the entry is a track, not live');
    }, preload: [_song('1')]);

    pushTest('P4 art is served by the proxy: the pushed URL is the LAN http '
        'one', (h) {
      final seen = <MediaItem>[];
      h.r.radioArt = (item) async {
        seen.add(item);
        return File('/cache/a.jpg');
      };
      h.r.nowItem = station.copyWith(
        artUri: Uri.parse('https://radio.example/a.jpg'),
      );
      h.discover();
      unawaited(h.connect());
      h.pump();
      expect(seen, hasLength(1));
      expect(h.r.session.arts.single.path, '/cache/a.jpg');
      final url = pushes(h).single['imageUrl'] as String;
      expect(url, startsWith('http://192.168.1.2:9/'));
      expect(url, isNot(contains('radio.example')));
      expect(Uri.parse(url).scheme, anyOf('http', 'https'));
    });

    pushTest('P5 refused or non-http art: text only, nothing registered', (h) {
      var asked = 0;
      h.r.radioArt = (item) async {
        asked++;
        return null; // policy refused
      };
      h.r.nowItem = station.copyWith(
        artUri: Uri.parse('https://radio.example/a.jpg'),
      );
      h.discover();
      unawaited(h.connect());
      h.pump();
      h.r.nowPlaying.add(
        station.copyWith(
          title: 'Local',
          artUri: Uri.parse('file:///tmp/a.jpg'),
        ),
      );
      h.pump();
      expect(asked, 1, reason: 'a file: art URI is never fetched');
      expect(h.r.session.arts, isEmpty);
      expect(pushes(h), hasLength(2));
      expect(pushes(h).every((p) => !p.containsKey('imageUrl')), isTrue);
    });

    pushTest('P6 a replaced art is unregistered; a hung art fetch times out '
        'to text only', (h) {
      var n = 0;
      h.r.radioArt = (item) async => File('/cache/${n++}.jpg');
      h.r.nowItem = station.copyWith(
        artUri: Uri.parse('https://radio.example/1.jpg'),
      );
      h.discover();
      unawaited(h.connect());
      h.pump();
      h.r.nowPlaying.add(
        station.copyWith(
          title: 'Two',
          artUri: Uri.parse('https://radio.example/2.jpg'),
        ),
      );
      h.pump();
      expect(h.r.session.arts, hasLength(2));
      expect(h.r.session.unregistered, [
        Uri.parse('http://192.168.1.2:9/s/tok/art.jpg'),
      ]);
      h.r.radioArt = (item) => Completer<File?>().future; // never answers
      h.r.nowPlaying.add(
        station.copyWith(
          title: 'Three',
          artUri: Uri.parse('https://radio.example/3.jpg'),
        ),
      );
      h.pump(const Duration(seconds: 4));
      expect(pushes(h).last['title'], 'Three');
      expect(pushes(h).last.containsKey('imageUrl'), isFalse);
    });

    pushTest('P7 after the hand-back nothing is pushed', (h) {
      h.r.nowItem = station;
      h.discover();
      unawaited(h.connect());
      h.pump();
      expect(pushes(h), hasLength(1));
      unawaited(h.disconnect());
      h.r.nowPlaying.add(station.copyWith(title: 'Late'));
      h.pump(const Duration(seconds: 2));
      expect(pushes(h), hasLength(1));
    });

    // A hung fetch per title, completed by the test in any order.
    Map<String, Completer<File?>> pendingArt(H h) {
      final fetches = <String, Completer<File?>>{};
      h.r.radioArt = (item) =>
          (fetches[item.title] = Completer<File?>()).future;
      h.r.session.artUrlFor = (f) => Uri.parse('http://192.168.1.2:9${f.path}');
      return fetches;
    }

    MediaItem withArt(String title) => station.copyWith(
      title: title,
      artUri: Uri.parse('https://radio.example/$title.jpg'),
    );

    pushTest('P8 art fetches finishing out of order keep the newest art '
        'registered and sent', (h) {
      final fetches = pendingArt(h);
      h.r.nowItem = withArt('A');
      h.discover();
      unawaited(h.connect(const Duration(seconds: 1))); // under the 3 s art cap
      h.pump();
      h.r.nowPlaying.add(withArt('B'));
      h.pump();
      fetches['B']!.complete(File('/b.jpg'));
      h.pump();
      expect(pushes(h).last['title'], 'B');
      expect(pushes(h).last['imageUrl'], 'http://192.168.1.2:9/b.jpg');
      fetches['A']!.complete(File('/a.jpg'));
      h.pump();
      expect(h.r.session.unregistered, isEmpty, reason: "B's art is live");
      expect(h.r.session.arts.map((f) => f.path), ['/b.jpg']);
      expect(pushes(h).last['title'], 'B', reason: "A's late text is dropped");
    });

    pushTest('P9 a fetch finishing after the hand-back registers nothing and '
        'throws nothing', (h) {
      final fetches = pendingArt(h);
      h.r.nowItem = withArt('A');
      h.discover();
      unawaited(h.connect(const Duration(seconds: 1))); // under the 3 s art cap
      h.pump();
      unawaited(h.disconnect()); // 1 s: still inside the art cap
      fetches['A']!.complete(File('/a.jpg'));
      h.pump(); // an uncaught async error would surface here
      expect(h.r.session.arts, isEmpty);
      expect(pushes(h), isEmpty);
    });

    pushTest('P10 a registration that throws still sends the text', (h) {
      final fetches = pendingArt(h);
      h.r.session.artUrlFor = (_) => throw StateError('refused');
      h.r.nowItem = withArt('A');
      h.discover();
      unawaited(h.connect(const Duration(seconds: 1))); // under the 3 s art cap
      h.pump();
      fetches['A']!.complete(File('/a.jpg'));
      h.pump();
      expect(pushes(h).single['title'], 'A');
      expect(pushes(h).single.containsKey('imageUrl'), isFalse);
    });

    pushTest('P11 after the hand-back a new title fetches nothing', (h) {
      var fetched = 0;
      h.r.radioArt = (item) async {
        fetched++;
        return File('/a.jpg');
      };
      h.r.nowItem = withArt('A');
      h.discover();
      unawaited(h.connect());
      h.pump();
      expect(fetched, 1);
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 2));
      h.r.nowPlaying.add(withArt('B'));
      h.pump(const Duration(seconds: 2));
      expect(fetched, 1, reason: 'the subscription is cancelled');
    });

    pushTest('P12 the Default Media Receiver: no art fetch, no registration', (
      h,
    ) {
      var fetched = 0;
      h.r.radioArt = (item) async {
        fetched++;
        return File('/a.jpg');
      };
      h.r.nowItem = withArt('A');
      h.discover();
      unawaited(h.connect());
      h.pump();
      h.r.nowPlaying.add(withArt('B'));
      h.pump(const Duration(seconds: 2));
      expect(h.s.status, CastStatus.casting);
      expect(fetched, 0);
      expect(h.r.session.arts, isEmpty);
    }, app: '');
  });

  group('BE-28 the Navis receiver app and its silent fallback', () {
    const nav = 'NAVIS1';
    const dmr = cs.castDmr;
    const ns = 'urn:x-cast:com.porthorion.navis';
    var clock = DateTime(2026, 12, 1);
    DateTime nowFn() => clock;

    void navTest(
      String name,
      void Function(H h) body, {
      String app = nav,
      bool ready = false,
    }) {
      _t(
        name,
        (h) {
          clock = DateTime(2026, 12, 1);
          if (ready) h.cast.appNamespaces[nav] = [ns];
          body(h);
        },
        receiverApp: app,
        now: nowFn,
      );
    }

    // The custom app opened: one LAUNCH, casting, no notice.
    navTest('the custom app that lists its namespace is the session', (h) {
      h.discover();
      unawaited(h.connect());
      h.pump();
      expect(h.cast.launches, [nav]);
      expect(h.s.status, CastStatus.casting);
      expect(h.r.notices, isEmpty);
    }, ready: true);

    navTest('an empty define launches the Default Media Receiver only', (h) {
      h.discover();
      unawaited(h.connect());
      h.pump();
      expect(h.cast.launches, [dmr]);
      expect(h.s.status, CastStatus.casting);
    }, app: '');

    navTest('a whitespace-only define is not set: Default Media Receiver '
        'only', (h) {
      h.discover();
      unawaited(h.connect());
      h.pump();
      expect(h.cast.launches, [dmr]);
      expect(h.s.status, CastStatus.casting);
    }, app: ' \r\n');

    navTest(
      r'a define with a trailing \r launches the trimmed app id',
      (h) {
        h.discover();
        unawaited(h.connect());
        h.pump();
        expect(h.cast.launches, [nav]);
        expect(h.s.status, CastStatus.casting);
      },
      app: '$nav\r',
      ready: true,
    );

    navTest('custom LAUNCH_ERROR: Default Media Receiver, no notice, latched '
        'for good', (h) {
      h.cast.launchModes[nav] = 'error';
      h.discover();
      unawaited(h.connect());
      h.pump();
      expect(h.cast.launches, [nav, dmr]);
      expect(h.s.status, CastStatus.casting);
      expect(h.s.device?.kind, CastDeviceKind.cast);
      expect(h.r.notices, isEmpty);
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 2));
      // Far beyond the timeout latch: a failed launch stays latched.
      clock = clock.add(const Duration(days: 30));
      unawaited(h.connect());
      h.pump();
      expect(h.cast.launches, [nav, dmr, dmr]);
      expect(h.s.status, CastStatus.casting);
    });

    navTest('custom timeout with the app listed: STOP it, then the Default '
        'Media Receiver; not UPnP', (h) {
      h.discover();
      unawaited(h.connect());
      h.pump(const Duration(seconds: 15));
      expect(h.cast.launches, [nav, dmr]);
      expect(h.s.status, CastStatus.casting);
      expect(h.r.notices, isEmpty);
      expect(h.r.opened, isEmpty, reason: 'no UPnP renderer opened');
      // The first channel carried the best-effort STOP, then closed.
      final first = h.cast.channels.first;
      expect(first.types, contains('STOP'));
      expect(first.closeCalls, greaterThanOrEqualTo(1));
    });

    navTest('the timeout latch expires after 30 minutes', (h) {
      h.discover();
      unawaited(h.connect());
      h.pump(const Duration(seconds: 15));
      expect(h.cast.launches, [nav, dmr]);
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 2));
      clock = clock.add(const Duration(minutes: 29));
      unawaited(h.connect());
      h.pump(const Duration(seconds: 3));
      expect(h.cast.launches, [nav, dmr, dmr], reason: 'still latched');
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 2));
      clock = clock.add(const Duration(minutes: 2));
      unawaited(h.connect());
      h.pump(const Duration(seconds: 15));
      expect(h.cast.launches, [nav, dmr, dmr, nav, dmr]);
      expect(h.s.status, CastStatus.casting);
    });

    navTest('the app never listed: unreachable at once, no DMR retry', (h) {
      h.cast.launchModes[nav] = 'silent';
      h.discover();
      unawaited(h.connect());
      h.pump(const Duration(seconds: 12));
      expect(h.cast.launches, [nav]);
      expect(h.s.status, CastStatus.idle);
      expect(h.r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
    });

    navTest('a refused dial is one attempt and sets no latch', (h) {
      h.cast
        ..dialFails = true
        ..dialError = const SocketException('refused');
      h.discover();
      unawaited(h.connect());
      h.pump(const Duration(seconds: 3));
      expect(h.cast.dialTimes, hasLength(1));
      expect(h.cast.launches, isEmpty);
      expect(h.s.status, CastStatus.idle);
      h.cast.dialFails = false;
      h.cast.appNamespaces[nav] = [ns];
      unawaited(h.connect());
      h.pump(const Duration(seconds: 3));
      expect(h.cast.launches, [nav], reason: 'custom app tried again');
      expect(h.s.status, CastStatus.casting);
    });

    navTest('an overtaken open sets no latch', (h) {
      h.discover();
      final f = h.r.controller.connect('cast-1');
      h.pump(const Duration(seconds: 2));
      expect(h.cast.launches, [nav]);
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 30));
      unawaited(f);
      expect(h.cast.launches, [nav], reason: 'no DMR retry once overtaken');
      expect(h.s.status, CastStatus.idle);
      h.cast.appNamespaces[nav] = [ns];
      unawaited(h.connect());
      h.pump(const Duration(seconds: 3));
      expect(h.cast.launches, [nav, nav], reason: 'not latched');
      expect(h.s.status, CastStatus.casting);
    });

    navTest('a hand-back while a refused custom launch closes: no Default '
        'Media Receiver on the TV', (h) {
      final gate = Completer<void>();
      h.cast
        ..launchModes[nav] = 'error'
        ..nextCloseGate = gate;
      h.discover();
      final f = h.r.controller.connect('cast-1');
      h.pump(const Duration(seconds: 1));
      expect(h.cast.launches, [nav]);
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 1));
      gate.complete();
      h.pump(const Duration(seconds: 30));
      unawaited(f);
      expect(h.cast.launches, [nav], reason: 'no DMR once handed back');
      expect(h.cast.channels, hasLength(1));
      expect(h.s.status, CastStatus.idle);
    });

    navTest('a hand-back while the STOP of the listed app is unanswered: no '
        'second dial', (h) {
      h.discover();
      final f = h.r.controller.connect('cast-1');
      h.pump(const Duration(seconds: 1));
      expect(h.cast.launches, [nav]);
      h.cast.blackhole = true; // the STOP will get no reply
      h.pump(const Duration(seconds: 10));
      expect(h.cast.channels.first.types, contains('STOP'));
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 30));
      unawaited(f);
      expect(h.cast.dialTimes, hasLength(1), reason: 'no dial after hand-back');
      expect(h.cast.launches, [nav]);
      expect(h.s.status, CastStatus.idle);
    });

    navTest('a hand-back during the Default Media Receiver attempt disposes '
        'that session', (h) {
      h.cast.launchModes[dmr] = 'silent'; // attempt two stays mid-open
      h.discover();
      final f = h.r.controller.connect('cast-1');
      h.pump(const Duration(seconds: 10, milliseconds: 500));
      expect(h.cast.launches, [nav, dmr]);
      expect(h.cast.channels, hasLength(2));
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 30));
      unawaited(f);
      expect(h.s.status, CastStatus.idle);
      for (final c in h.cast.channels) {
        expect(c.closeCalls, greaterThanOrEqualTo(1));
      }
      expect(h.async.pendingTimers, hasLength(h.baseTimers));
    });
  });

  group('D1 receiver volume', () {
    _t('a receiver volume of 0.5 is the session volume, volume on', (h) {
      h.discover();
      unawaited(h.connect());
      expect(h.s.status, CastStatus.casting);
      expect(h.s.volume, 0.5);
      expect(h.s.capabilities.volume, isTrue);
    });

    _t('a fixed-volume receiver: volume capability off', (h) {
      h.cast.volume = {'level': 1.0, 'muted': false, 'controlType': 'fixed'};
      h.discover();
      unawaited(h.connect());
      expect(h.s.status, CastStatus.casting);
      expect(h.s.capabilities.volume, isFalse);
    });

    _t('an external volume change is emitted', (h) {
      h.discover();
      unawaited(h.connect());
      h.cast.volume = {'level': 0.8, 'muted': false};
      h.cast.channels.last.push(cs.castRecvNs, h.cast.status(0));
      h.pump(_s);
      expect(h.s.volume, 0.8);
      expect(h.s.status, CastStatus.casting);
      expect(h.s.capabilities.volume, isTrue);
    });

    _t('an external change to a fixed volume turns the capability off', (h) {
      h.discover();
      unawaited(h.connect());
      h.cast.volume = {'level': 0.9, 'muted': false, 'controlType': 'fixed'};
      h.cast.channels.last.push(cs.castRecvNs, h.cast.status(0));
      h.pump(_s);
      expect(h.s.capabilities.volume, isFalse);
    });

    _t('setVolume sends one SET_VOLUME; its echo is not a second emit', (h) {
      h.discover();
      unawaited(h.connect());
      final seen = <double>[];
      final sub = h.r.controller.sessionChanges.listen(
        (s) => seen.add(s.volume),
      );
      unawaited(h.r.controller.setVolume(0.3));
      h.pump(_s);
      expect(h.volumeFrames, [0.3]);
      expect(h.s.volume, 0.3);
      expect(seen, [0.3], reason: 'the echo during the write is ignored');
      unawaited(sub.cancel());
    });

    _t('after a failed SET_VOLUME the receiver is asked for its level', (h) {
      h.discover();
      unawaited(h.connect());
      h.cast.volumeInvalid = true;
      unawaited(h.r.controller.setVolume(0.9));
      h.cast.volume = {'level': 0.2, 'muted': false};
      h.pump(_s);
      expect(h.volumeFrames, [0.9]);
      expect(h.s.volume, 0.2);
      h.cast.volumeInvalid = false;
      unawaited(h.r.controller.stepVolume(1));
      h.pump(_s);
      expect(h.volumeFrames, [0.9, 0.25]);
    });

    _t('presses past the end of the range do not eat the ones back', (h) {
      h.discover();
      unawaited(h.connect());
      unawaited(h.r.controller.setVolume(0.95));
      for (final d in [1, 1, 1, 1, -1, -1]) {
        unawaited(h.r.controller.stepVolume(d));
      }
      h.pump(_s);
      expect(h.volumeFrames, [0.95, closeTo(0.9, 1e-9)]);
    });

    _t('a receiver that snaps the level does not hold the presses back', (h) {
      h.discover();
      unawaited(h.connect());
      for (var i = 0; i < 4; i++) {
        unawaited(h.r.controller.stepVolume(1));
        h.pump(const Duration(seconds: 7));
        // Still at 4 of 8, and no change is pushed.
        h.cast.volume = {'level': 0.5, 'muted': false};
      }
      expect(h.volumeFrames.last, closeTo(0.7, 1e-9));
    });

    _t('a burst of setVolume coalesces to the latest level', (h) {
      h.discover();
      unawaited(h.connect());
      for (final v in [0.3, 0.5, 0.9]) {
        unawaited(h.r.controller.setVolume(v));
      }
      h.pump(_s);
      expect(h.volumeFrames.length, lessThanOrEqualTo(2));
      expect(h.volumeFrames.last, 0.9);
      expect(h.s.volume, 0.9);
    });
  });

  group('D2 group peers', () {
    _t('a Google Cast Group lists every receiver as a peer', (h) {
      h.discover();
      h.addDevice('cast-2', 'Bedroom', '192.168.1.21');
      h.addDevice('grp', 'Everywhere', '192.168.1.30', md: 'Google Cast Group');
      unawaited(h.r.controller.connect('grp'));
      h.pump(const Duration(seconds: 3));
      expect(h.s.status, CastStatus.casting);
      expect(h.r.session.peers.single.map((a) => a.address).toSet(), {
        '192.168.1.20',
        '192.168.1.21',
        '192.168.1.30',
      });
    });

    _t('a plain device sets no peers', (h) {
      h.discover();
      h.addDevice('cast-2', 'Bedroom', '192.168.1.21');
      unawaited(h.connect());
      expect(h.s.status, CastStatus.casting);
      expect(h.r.session.peers, isEmpty);
    });
  });

  _t('D3 diagnostics: Cast counters while casting, null after', (h) {
    expect(h.r.controller.diagnostics, isNull);
    h.discover();
    unawaited(h.connect());
    expect(
      h.r.controller.diagnostics?.keys,
      unorderedEquals(['advances', 'loads', 'queueFallback', 'wrongPeerDrops']),
    );
    expect(h.r.controller.diagnostics!['loads'], 1);
    unawaited(h.disconnect());
    expect(h.r.controller.diagnostics, isNull);
  });

  _t('D4 a live station paused (media STOP), then disconnect: receiver STOP', (
    h,
  ) {
    h.discover();
    unawaited(h.connect());
    expect(h.s.status, CastStatus.casting);
    unawaited(h.r.decks.single.pause());
    h.pump(_s);
    expect(h.fake.count('STOP'), 1, reason: 'a live pause is a media STOP');
    expect(h.appStops, 0);
    unawaited(h.disconnect());
    expect(h.s.status, CastStatus.idle);
    expect(h.appStops, 1, reason: 'the app must not be left idle on the TV');
  }, preload: [_radio()]);

  for (final (probed, wire) in [
    ('audio/flac', 'audio/flac'),
    ('application/ogg', 'audio/ogg'),
    ('audio/aacp', 'audio/mpeg'),
  ]) {
    _t('G11 a $probed station LOADs live as $wire', (h) {
      h.r.session
        ..liveType = probed
        // The real relay path of a station ends .bin.
        ..registerUrl = Uri.parse('http://192.168.1.2:9/s/tok/live.bin');
      h.discover();
      unawaited(h.connect());
      expect(h.s.status, CastStatus.casting);
      final media = h.items.single['media'] as Map<String, dynamic>;
      expect(media['contentType'], wire);
      expect(media['streamType'], 'LIVE');
    }, preload: [_radio()]);
  }

  _t('D5 connecting to a second Cast device hands the first back', (h) {
    h.discover();
    h.addDevice('cast-2', 'Bedroom', '192.168.1.21');
    unawaited(h.connect());
    expect(h.s.device?.id, 'cast-1');
    unawaited(h.r.controller.connect('cast-2'));
    h.pump(const Duration(seconds: 6));
    expect(h.appStops, 1, reason: 'the first receiver app is stopped');
    expect(h.cast.channels.first.closeCalls, greaterThanOrEqualTo(1));
    expect(h.cast.count('LAUNCH'), 2, reason: 'the second launches');
    expect(h.s.status, CastStatus.casting);
    expect(h.s.device?.id, 'cast-2');
  });

  group('D6 a reconnect waits for the old receiver STOP', () {
    const slow = Duration(milliseconds: 1500);

    _t('same device: the new dial follows the old STOP', (h) {
      h.discover();
      unawaited(h.connect());
      h.cast.statusDelay = slow;
      final t0 = h.async.elapsed;
      unawaited(h.disconnect(d: const Duration(milliseconds: 1100)));
      expect(h.s.status, CastStatus.idle);
      unawaited(h.r.controller.connect('cast-1'));
      h.pump(const Duration(milliseconds: 100));
      expect(h.cast.dialTimes, hasLength(1), reason: 'waiting for the STOP');
      h.cast.statusDelay = null;
      h.pump(const Duration(seconds: 10));
      expect(h.appStops, 1);
      expect(h.cast.dialTimes, hasLength(2));
      expect(h.cast.dialTimes.last - t0, greaterThanOrEqualTo(slow));
      expect(h.s.status, CastStatus.casting);
      expect(h.cast.apps, isNotEmpty, reason: 'the new app was not killed');
    });

    _t('a different device does not wait', (h) {
      h.discover();
      h.addDevice('cast-2', 'Bedroom', '192.168.1.21');
      unawaited(h.connect());
      h.cast.statusDelay = slow;
      unawaited(h.disconnect(d: const Duration(milliseconds: 1100)));
      final t = h.async.elapsed;
      unawaited(h.r.controller.connect('cast-2'));
      h.pump(const Duration(milliseconds: 100));
      expect(h.cast.dialTimes, hasLength(2));
      expect(h.cast.dialTimes.last - t, lessThan(slow));
    });

    _t('overtaken while waiting: no dial', (h) {
      h.discover();
      unawaited(h.connect());
      h.cast.statusDelay = slow;
      unawaited(h.disconnect(d: const Duration(milliseconds: 1100)));
      unawaited(h.r.controller.connect('cast-1'));
      h.pump(const Duration(milliseconds: 100));
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 10));
      expect(h.cast.dialTimes, hasLength(1), reason: 'never dialled again');
      expect(h.s.status, CastStatus.idle);
    });
  });

  group('F1 the mode truth table', () {
    // Every frame of a proxy session is free of credentials.
    void expectProxy(H h) {
      expect(h.s.status, CastStatus.casting);
      expect(h.s.streamMode, CastStreamMode.proxy);
      expect(_leak.hasMatch(h.payloads.join('\n')), isFalse);
      for (final id in h.contentIds) {
        expect(id, startsWith('http://192.168.1.2:9/s/tok/'));
      }
    }

    // A direct session: the key on the stream and on the cover, a distinct
    // occurrence per queued song.
    void expectDirect(H h, String key) {
      expect(h.s.status, CastStatus.casting);
      expect(h.s.streamMode, CastStreamMode.directApiKey);
      expect(h.r.opens, 0, reason: 'no relay host in direct mode');
      for (final id in h.contentIds) {
        final q = Uri.parse(id).queryParameters;
        expect(q['apiKey'], key);
        expect(q['navisOccurrence'], isNotEmpty);
        expect(q.containsKey('t'), isFalse, reason: 'the token never goes');
      }
      expect(
        h.contentIds
            .map((i) => Uri.parse(i).queryParameters['navisOccurrence'])
            .toSet(),
        hasLength(2),
      );
      expect(h.imageUrls.first, contains('apiKey=$key'));
    }

    _t('R1 Android, proxy chosen: no key tried, no notice', (h) {
      h.keys();
      h.discover();
      unawaited(h.connect());
      expectProxy(h);
      expect(h.mints, 0);
      expect(h.r.notices, isEmpty);
    });

    _t('R2 Android, directToken, key minted: direct with the session key', (h) {
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      unawaited(h.connect());
      expectDirect(h, 'cast_key_1');
      expect(h.r.notices.map((n) => n.runtimeType), [FirstCastKeyDirect]);
      expect((h.r.notices.single as FirstCastKeyDirect).deviceName, 'Kitchen');
      expect(h.r.revoked, isEmpty, reason: 'revoked at hand-back only');
    });

    _t('R3 Android, directApiKey, no mint but a stored key: direct, kept', (h) {
      h.keys(null);
      h.mode(CastStreamMode.directApiKey);
      h.discover();
      unawaited(h.connect());
      expectDirect(h, 'nds_key');
      expect(h.r.notices.map((n) => n.runtimeType), [FirstCastKeyDirect]);
      unawaited(h.disconnect());
      expect(h.r.revoked, isEmpty, reason: 'the stored key is never revoked');
    });

    _t(
      'R4 Android, no usable key: proxy, DirectTokenRefused, no ApiKeyNeeded',
      (h) {
        h.keys(null);
        h.mode(CastStreamMode.directToken);
        h.discover();
        unawaited(h.connect());
        expectProxy(h);
        expect(h.r.notices.map((n) => n.runtimeType), [DirectTokenRefused]);
        final n = h.r.notices.single as DirectTokenRefused;
        expect((n.deviceName, n.kind), ('Kitchen', CastDeviceKind.cast));
        expect(h.r.rejected, ['acct'], reason: 'the stored key is marked');
      },
      rejected: true,
    );

    _t('R5 iOS, key minted: direct with the session key', (h) {
      h.keys();
      h.discover();
      unawaited(h.connect());
      expectDirect(h, 'cast_key_1');
      expect(h.r.notices.map((n) => n.runtimeType), [FirstCastKeyDirect]);
    }, isIOS: true);

    _t(
      'R6 iOS, no key: proxy, CastKeepAppOpen every session, no ApiKeyNeeded',
      (h) {
        h.keys(null);
        h.discover();
        unawaited(h.connect());
        expectProxy(h);
        expect(h.r.notices.map((n) => n.runtimeType), [CastKeepAppOpen]);
        unawaited(h.disconnect());
        unawaited(h.connect(const Duration(seconds: 8)));
        expect(h.s.status, CastStatus.casting);
        expect(h.r.notices.map((n) => n.runtimeType), [
          CastKeepAppOpen,
          CastKeepAppOpen,
        ]);
      },
      isIOS: true,
      rejected: true,
    );

    _t('DirectTokenRefused: once per device per run', (h) {
      h.keys(null);
      h.mode(CastStreamMode.directToken);
      h.mode(CastStreamMode.directToken, id: 'cast-2');
      h.discover();
      h.addDevice('cast-2', 'Bedroom', '192.168.1.21');
      unawaited(h.connect());
      unawaited(h.r.controller.connect('cast-1'));
      h.pump(const Duration(seconds: 8));
      unawaited(h.r.controller.connect('cast-2'));
      h.pump(const Duration(seconds: 8));
      expect(h.s.device?.id, 'cast-2');
      expect(h.r.notices.map((n) => (n as DirectTokenRefused).deviceName), [
        'Kitchen',
        'Bedroom',
      ]);
    }, rejected: true);

    _t('a mint that returns null or throws: the table decides', (h) {
      h.mode(CastStreamMode.directToken);
      h.r.mint = () async => throw StateError('offline');
      h.discover();
      unawaited(h.connect());
      expectProxy(h);
      expect(h.r.notices.map((n) => n.runtimeType), [DirectTokenRefused]);
    }, rejected: true);
  });

  group('F2 the session key follows the hand-back', () {
    void connectDirect(H h) {
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      unawaited(h.connect());
      expect(h.s.streamMode, CastStreamMode.directApiKey);
    }

    _t('overtaken during the mint: revoked, nothing dialled or announced', (h) {
      final gate = Completer<CastSessionKey?>();
      h.r.mint = () => gate.future;
      h.r.onRevoke = (_) async => h.stopsAtRevoke.add(h.appStops);
      h.mode(CastStreamMode.directToken);
      h.discover();
      final f = h.r.controller.connect('cast-1');
      h.pump(_s);
      unawaited(h.disconnect());
      gate.complete(_key);
      h.pump(const Duration(seconds: 3));
      unawaited(f);
      expect(h.r.revoked, [same(_key)]);
      expect(h.s.status, CastStatus.idle);
      expect(h.cast.channels, isEmpty, reason: 'never dialled');
      expect(h.r.opens, 0);
      expect(h.r.notices, isEmpty);
    }, rejected: true);

    _t('normal hand-back: the receiver STOP, then the revoke', (h) {
      connectDirect(h);
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 3));
      expect(h.r.revoked, [same(_key)]);
      expect(h.stopsAtRevoke, [1], reason: 'the STOP was already out');
    });

    // #1694: an exit's disconnect cannot wait for another one's local reload.
    _t('a sign-out joining a plain hand-back stops the receiver at once, '
        'once', (h) {
      connectDirect(h);
      h.r.backGate = Completer<void>();
      unawaited(h.disconnect());
      expect(h.appStops, 0, reason: 'a plain disconnect reloads first');

      unawaited(h.disconnect(signOut: true));
      expect(h.appStops, 1, reason: 'the reload is still held');
      expect(h.s.status, CastStatus.handingBack);

      h.r.backGate!.complete();
      h.pump(const Duration(seconds: 3));
      expect(h.s.status, CastStatus.idle);
      expect(h.appStops, 1);
      expect(h.r.revoked, [same(_key)]);
      expect(h.stopsAtRevoke, [1]);
    });

    _t('a slow GET_STATUS: the revoke still follows the STOP', (h) {
      connectDirect(h);
      h.cast.statusDelay = const Duration(milliseconds: 1500);
      unawaited(h.disconnect(d: const Duration(milliseconds: 1100)));
      expect(h.s.status, CastStatus.idle);
      expect(h.r.revoked, isEmpty, reason: 'the STOP has not gone out yet');
      h.pump(const Duration(seconds: 3));
      expect(h.r.revoked, [same(_key)]);
      expect(h.stopsAtRevoke, [1]);
    });

    _t('a takeover: revoked at once, no STOP', (h) {
      connectDirect(h);
      h.playOn();
      h.cast.apps = [cs.castApp('other', 'YouTube')];
      h.cast.channels.last.push(cs.castRecvNs, h.cast.status(0));
      h.pump(const Duration(seconds: 2));
      expect(h.s.status, CastStatus.idle);
      expect(h.appStops, 0);
      expect(h.r.revoked, [same(_key)]);
    });

    _t('RemoteFailed: the receiver STOP, then the revoke', (h) {
      h.fake.silent = true;
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      unawaited(h.connect(const Duration(seconds: 40)));
      expect(h.s.status, CastStatus.idle);
      expect(h.r.notices.whereType<HandedBackAfterFailure>(), hasLength(1));
      expect(h.r.revoked, [same(_key)]);
      expect(h.stopsAtRevoke, [1]);
    });

    _t('sign-out never waits for the revoke', (h) {
      connectDirect(h);
      h.r.onRevoke = (_) => Completer<void>().future;
      var done = false;
      unawaited(
        h.r.controller.disconnect(signOut: true).then((_) => done = true),
      );
      h.pump(const Duration(seconds: 8));
      expect(done, isTrue);
      expect(h.s.status, CastStatus.idle);
      expect(h.r.revoked, [same(_key)], reason: 'the revoke was started');
    });

    _t('a revoke that throws: the hand-back is idle, no extra notice', (h) {
      connectDirect(h);
      h.r.onRevoke = (_) async => throw StateError('offline');
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 3));
      expect(h.s.status, CastStatus.idle);
      expect(h.r.revoked, [same(_key)]);
      expect(h.r.notices.map((n) => n.runtimeType), [FirstCastKeyDirect]);
    });

    _t('controller dispose() revokes after the STOP', (h) {
      connectDirect(h);
      h.cast.statusDelay = const Duration(milliseconds: 1500);
      h.r.controller.dispose();
      h.pump(const Duration(seconds: 3));
      expect(h.appStops, 1);
      expect(h.r.revoked, [same(_key)]);
      expect(h.stopsAtRevoke, [1]);
    });

    _t('a rejoin keeps the key: one mint, no revoke', (h) {
      connectDirect(h);
      h.cast.channels.last.fail();
      h.pump(const Duration(seconds: 5));
      expect(h.s.status, CastStatus.casting);
      expect(h.mints, 1);
      expect(h.r.revoked, isEmpty);
    });
  });

  group('F3 the launch sweep', () {
    _t('runs once across discovery and every connect', (h) {
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      unawaited(h.connect());
      unawaited(h.disconnect());
      unawaited(h.connect(const Duration(seconds: 8)));
      expect(h.s.status, CastStatus.casting);
      expect(h.r.sweeps, 1);
      expect(h.mints, 2);
    });

    _t('no mint starts before the sweep finished', (h) {
      final sweep = Completer<bool>();
      h.r.sweep = () => sweep.future;
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      unawaited(h.r.controller.connect('cast-1'));
      h.pump(const Duration(milliseconds: 500));
      expect(h.r.sweeps, 1);
      expect(h.mints, 0, reason: 'the sweep is still running');
      sweep.complete(true);
      h.pump(const Duration(seconds: 3));
      expect(h.mints, 1);
      expect(h.s.status, CastStatus.casting);
    });

    _t('a hung sweep delays the mint by the settle cap only', (h) {
      h.r.sweep = () => Completer<bool>().future;
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      unawaited(h.r.controller.connect('cast-1'));
      h.pump(const Duration(seconds: 1));
      expect(h.mints, 0);
      h.pump(const Duration(seconds: 3));
      expect(h.mints, 1);
    });

    _t('a sweep that could not run (signed out) runs again', (h) {
      var ran = false;
      h.r.sweep = () async {
        final first = !ran;
        ran = true;
        return !first;
      };
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      expect(h.r.sweeps, 1, reason: 'the first use started it');
      unawaited(h.connect());
      expect(h.r.sweeps, 2);
      unawaited(h.disconnect());
      unawaited(h.connect(const Duration(seconds: 8)));
      expect(h.r.sweeps, 2, reason: 'done once it ran for an account');
    });
  });

  group('F3 no sweep while a session holds its key', () {
    _t('a sweep retried after a live mint never runs again', (h) {
      var calls = 0;
      h.r.sweep = () async => ++calls > 1;
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      expect(h.r.sweeps, 1, reason: 'offline blip: false');
      unawaited(h.connect());
      expect(h.r.sweeps, 2, reason: 'the connect retried it before its mint');
      expect(h.s.status, CastStatus.casting);
      unawaited(h.r.controller.startDiscovery());
      h.pump(const Duration(seconds: 3));
      expect(h.r.sweeps, 2, reason: 'a live key is never swept');
      expect(h.r.revoked, isEmpty);
    });

    _t('after the hand-back the next connect sweeps first', (h) {
      final order = <String>[];
      h.r.sweep = () async {
        order.add('sweep');
        return false;
      };
      h.keys();
      final mint = h.r.mint!;
      h.r.mint = () {
        order.add('mint');
        return mint();
      };
      h.mode(CastStreamMode.directToken);
      h.discover();
      unawaited(h.connect());
      unawaited(h.disconnect());
      unawaited(h.connect(const Duration(seconds: 8)));
      expect(order, ['sweep', 'sweep', 'mint', 'sweep', 'mint']);
    });

    _t('an in-flight sweep of account A is never reused for B', (h) {
      final order = <String>[];
      final hung = Completer<bool>();
      h.r.account = 'A';
      h.r.sweep = () {
        final who = h.r.account;
        order.add('sweep:$who');
        return who == 'A' ? hung.future : Future.value(true);
      };
      h.keys();
      final mint = h.r.mint!;
      h.r.mint = () {
        order.add('mint');
        return mint();
      };
      h.mode(CastStreamMode.directToken);
      h.discover();
      expect(order, ['sweep:A']);
      h.r.account = 'B';
      unawaited(h.connect());
      expect(order, ['sweep:A', 'sweep:B', 'mint'], reason: 'B sweeps itself');
      expect(h.s.status, CastStatus.casting);
    });
  });

  group('F5 fix round', () {
    _t('a key note claimed after the hand-back is not announced', (h) {
      final claim = Completer<bool>();
      h.r.claimNote = () => claim.future;
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      unawaited(h.connect());
      expect(h.s.status, CastStatus.casting);
      unawaited(h.disconnect());
      claim.complete(true);
      h.pump(const Duration(seconds: 3));
      expect(h.r.notices.whereType<FirstCastKeyDirect>(), isEmpty);
    });

    _t('an account switch inside one run sweeps the new account first', (h) {
      final order = <String>[];
      h.r.sweep = () async {
        order.add('sweep:${h.r.account ?? 'acct'}');
        return true;
      };
      h.keys();
      final mint = h.r.mint!;
      h.r.mint = () {
        order.add('mint');
        return mint();
      };
      h.mode(CastStreamMode.directToken);
      h.discover();
      unawaited(h.connect());
      unawaited(h.disconnect());
      unawaited(h.connect(const Duration(seconds: 8)));
      expect(order, ['sweep:acct', 'mint', 'mint'], reason: 'same account');
      unawaited(h.disconnect());
      h.r.account = 'other';
      unawaited(h.connect(const Duration(seconds: 8)));
      expect(order, [
        'sweep:acct',
        'mint',
        'mint',
        'sweep:other',
        'mint',
      ], reason: 'the new account is swept before its mint');
      expect(h.s.status, CastStatus.casting);
    });

    _t('dispose() before the receiver session exists still revokes the key', (
      h,
    ) {
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      // Inside the station check: the key is owned, no session yet.
      h.r.onRadioNow = h.r.controller.dispose;
      unawaited(h.r.controller.connect('cast-1'));
      h.pump(const Duration(seconds: 3));
      expect(h.r.revoked, [same(_key)]);
      expect(h.cast.channels, isEmpty, reason: 'never dialled');
    });

    _t('a hand-back clears the key: the next one revokes nothing', (h) {
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      unawaited(h.connect());
      unawaited(h.disconnect());
      h.pump(const Duration(seconds: 3));
      expect(h.r.revoked, [same(_key)]);
      final gate = Completer<CastSessionKey?>();
      h.r.mint = () => gate.future;
      final f = h.r.controller.connect('cast-1');
      h.pump(_s);
      unawaited(h.disconnect());
      gate.complete(null);
      h.pump(const Duration(seconds: 3));
      unawaited(f);
      expect(h.r.revoked, [
        same(_key),
      ], reason: 'the old key is not revoked twice');
    });

    _t('a session close that never ends does not hold the reconnect', (h) {
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      unawaited(h.connect());
      h.cast.channels.single.closeGate = Completer<void>();
      unawaited(h.disconnect());
      final t = h.async.elapsed;
      unawaited(h.r.controller.connect('cast-1'));
      h.pump(const Duration(seconds: 4));
      expect(h.cast.dialTimes, hasLength(2));
      expect(h.cast.dialTimes.last - t, lessThan(const Duration(seconds: 4)));
      expect(h.s.status, CastStatus.casting);
      expect(h.r.revoked, hasLength(1), reason: 'the first key, after the cap');
    });
  });

  test('F4 no key reaches the logs or the diagnostics', () {
    final lines = <String>[];
    AppLogger.debugWarningSink = lines.add;
    AppLogger.debugLogger = Logger(
      filter: _AllowAll(),
      printer: SimplePrinter(printTime: false, colors: false),
      output: _Lines(lines),
    );
    addTearDown(() {
      AppLogger.debugWarningSink = null;
      AppLogger.debugLogger = Logger(level: Level.warning);
    });
    fakeAsync((async) {
      final h = H(async, preload: [_song('1')]);
      addTearDown(h.r.controller.dispose);
      h.keys();
      h.mode(CastStreamMode.directToken);
      h.discover();
      // A LOAD the receiver answers with an error, a diagnostics read while
      // the session is up, then a LOAD nobody acknowledges.
      h.fake.refuse['QUEUE_LOAD'] = 5;
      final during = <String>[];
      unawaited(h.connect(const Duration(seconds: 1)));
      during.add('${h.r.controller.diagnostics}');
      h.pump(const Duration(seconds: 10));
      expect(h.s.status, CastStatus.casting, reason: 'the queue falls back');
      during.add('${h.r.controller.diagnostics}');
      unawaited(h.disconnect());
      h.fake
        ..refuse.clear()
        ..silent = true;
      unawaited(h.connect(const Duration(seconds: 3)));
      during.add('${h.r.controller.diagnostics}');
      h.pump(const Duration(seconds: 40));
      expect(h.s.status, CastStatus.idle);
      // A failed connect: the launch never answers.
      h.fake.silent = false;
      h.cast.launch = 'silent';
      unawaited(h.connect(const Duration(seconds: 40)));
      h.pump(const Duration(seconds: 30));
      expect(h.s.status, CastStatus.idle);
      final seen = [
        ...lines,
        ...during,
        '${h.r.controller.diagnostics}',
        ...h.r.controller.debugNotices,
        '$_key',
      ].join('\n');
      expect(h.r.revoked, hasLength(3), reason: 'every session minted a key');
      expect(lines, isNotEmpty);
      expect(during.any((d) => d != 'null'), isTrue, reason: 'diagnostics up');
      expect(seen, isNot(contains('cast_key_1')));
      h.r.controller.dispose();
      async.flushMicrotasks();
    });
  });
}

/// Cast crossfade on the controller (BE-31 E): real timers, a real (idle)
/// render cache so the deck renders.
void _crossfadeGroup() {
  group('Cast crossfade (BE-31 E)', () {
    late Directory dir;
    late H h;

    setUp(() {
      final tmp = Platform.environment['TMPDIR'] ?? Directory.systemTemp.path;
      dir = Directory(tmp).createTempSync('cast_xf_');
      addTearDown(() {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
    });

    Future<void> until(bool Function() ready, [String what = '']) async {
      for (var i = 0; i < 1500 && !ready(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(ready(), isTrue, reason: 'condition never held $what');
    }

    Future<void> connect({bool? supportsSetNext, bool second = false}) async {
      h = H(
        FakeAsync(),
        preload: [_song('1'), if (second) _song('2')],
        makeRender: () async => RenderCache.session(
          dir,
          render: ({
            required String input,
            required File out,
            required RenderSpec spec,
            required Duration sourceDuration,
            required Future<void> cancel,
          }) => throw UnimplementedError(),
          freeBytes: (_) async => null,
        ),
      );
      addTearDown(h.r.controller.dispose);
      if (supportsSetNext != null) {
        await h.r.store.write(
          CastDeviceSettings(
            deviceId: 'cast-1',
            supportsSetNext: supportsSetNext,
          ),
        );
      }
      unawaited(h.r.controller.startDiscovery());
      h.mdns.events.add(
        const CastMdnsFound(
          name: 'Kitchen-1',
          host: '192.168.1.20',
          port: 8009,
          txt: _castTxt,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await h.r.controller.connect('cast-1');
      await until(() => h.s.status == CastStatus.casting, 'casting');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    RemoteNavisPlayer deck() => h.r.decks.last as RemoteNavisPlayer;
    RemoteNavisPlayer deckOf() => deck();

    test('the deck gets the queue gate: crossfade is a device cap on a '
        'queueing receiver', () async {
      await connect();
      expect(h.s.capabilities.crossfade, isTrue);
      expect(h.s.capabilities.gapless, isFalse, reason: 'plain gapless as is');
    });

    test(
      'a per-track receiver (stored supportsSetNext=false): caps false',
      () async {
        await connect(supportsSetNext: false);
        expect(h.s.capabilities.crossfade, isFalse);
      },
    );

    test('the lock gate reads the transport: a queued, named next confirms, '
        'no next does not (readbackConfirmed is wired)', () async {
      await connect();
      expect(deck().readbackConfirmedNow, isFalse, reason: 'single song');
    });

    test('with a next the receiver named, the gate is open', () async {
      await connect(second: true);
      expect(deck().readbackConfirmedNow, isTrue);
    });

    test('gap auto-off is session-only on Cast: 12 landings with a 2 s gap in '
        '20 turn crossfade off and persist nothing', () async {
      await connect();
      final boundary = deck().onBakedBoundary!;
      final gap = h.r.controller.onCastGap;
      for (var i = 0; i < 20; i++) {
        boundary(true);
        gap(Duration(milliseconds: i < 12 ? 2000 : 200));
      }
      await until(() => !h.s.capabilities.crossfade, 'session off');
      final stored = await h.r.store.read('cast-1');
      expect((stored.noCrossfade, stored.crossfadeStall), (false, false));
    });

    test('11 slow landings in 20 stay on; a flip to the replaced full next '
        'counts without a gap', () async {
      await connect();
      final boundary = deck().onBakedBoundary!;
      final gap = h.r.controller.onCastGap;
      for (var i = 0; i < 20; i++) {
        boundary(true);
        gap(Duration(milliseconds: i < 11 ? 2000 : 200));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(h.s.capabilities.crossfade, isTrue);
      for (var i = 0; i < 20; i++) {
        boundary(i >= 12); // a flip to the replaced next is boundary(false)
        if (i >= 12) gap(const Duration(milliseconds: 200));
      }
      await until(() => !h.s.capabilities.crossfade, 'flips counted');
    });

    CastTransport wire() => h.r.controller.debugTransport! as CastTransport;

    /// [slow] landings with a 2 s gap, then fast ones, [order] says how a
    /// landing and its gap arrive: the real transport reports a one-status
    /// landing's gap before the deck's boundary, a two-status one after it.
    void landings(int total, int slow, {required bool gapFirst}) {
      final boundary = deck().onBakedBoundary!;
      final gap = h.r.controller.onCastGap;
      for (var i = 0; i < total; i++) {
        final d = Duration(milliseconds: i < slow ? 2000 : 200);
        if (gapFirst) {
          gap(d);
          boundary(true);
        } else {
          boundary(true);
          gap(d);
        }
      }
    }

    test('E review B1: a gap that arrives before its landing (one status '
        'N to T) counts: 12 slow in 20 turn crossfade off', () async {
      await connect();
      landings(20, 12, gapFirst: true);
      await until(() => !h.s.capabilities.crossfade, 'gap-first counted');
      final stored = await h.r.store.read('cast-1');
      expect((stored.noCrossfade, stored.crossfadeStall), (false, false));
    });

    test('E review B1: either order counts a landing exactly once (11 slow '
        'in 20 stay on, in both orders)', () async {
      await connect();
      landings(20, 11, gapFirst: true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(h.s.capabilities.crossfade, isTrue);
      landings(20, 11, gapFirst: false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(h.s.capabilities.crossfade, isTrue);
    });

    test('E review B1: a kept gap is judged by the landing that follows, '
        'never a later one: boundary(false) clears it', () async {
      await connect();
      final boundary = deck().onBakedBoundary!;
      final gap = h.r.controller.onCastGap;
      // 11 misses that each leave a slow gap kept for a flip to the full next.
      for (var i = 0; i < 11; i++) {
        gap(const Duration(seconds: 9));
        boundary(false);
      }
      // 9 fast landings: a stale 9 s gap judged by the first would be the
      // 12th miss in 20.
      for (var i = 0; i < 9; i++) {
        boundary(true);
        gap(const Duration(milliseconds: 200));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(h.s.capabilities.crossfade, isTrue);
    });

    test('E review B1: the newest kept gap wins', () async {
      await connect();
      final boundary = deck().onBakedBoundary!;
      final gap = h.r.controller.onCastGap;
      for (var i = 0; i < 20; i++) {
        gap(const Duration(milliseconds: 200));
        gap(const Duration(seconds: 2)); // the one the landing is judged by
        boundary(true);
      }
      await until(() => !h.s.capabilities.crossfade, 'newest gap judged');
    });

    test('E review S2: onBakedGap is wired to the controller: the real '
        'transport reports a landing', () async {
      await connect();
      final boundary = deck().onBakedBoundary!;
      for (var i = 0; i < 20; i++) {
        boundary(true);
        wire().onBakedGap!(const Duration(seconds: 2));
      }
      await until(() => !h.s.capabilities.crossfade, 'wired gap counted');
    });

    test('E review N6: a manual advance onto T on a gap session is a miss '
        'whatever the load silence', () async {
      await connect();
      final boundary = deck().onBakedBoundary!;
      final gap = h.r.controller.onCastGap;
      for (var i = 0; i < 20; i++) {
        if (i < 12) wire().onBakedManualAdvance!();
        boundary(true);
        gap(const Duration(milliseconds: 200));
      }
      await until(() => !h.s.capabilities.crossfade, 'manual advances count');
    });

    test('E review S2: onPerTrack is wired: a refused QUEUE_INSERT '
        'republishes the caps without crossfade', () async {
      await connect();
      expect(h.s.capabilities.crossfade, isTrue);
      h.fake.refuse['QUEUE_INSERT'] = 2;
      await deck().addAudioSources([_song('2')]);
      await until(() => !h.s.capabilities.crossfade, 'per-track caps');
    });

    test('E review S4: a Cast session does not leak its gap mode into a '
        'later UPnP session: its misses persist no_crossfade', () async {
      await connect();
      await h.r.controller.connect('uuid:tv');
      await until(() => h.r.decks.length > 1, 'upnp deck');
      final hit = deckOf().onBakedBoundary!;
      for (var i = 0; i < 20; i++) {
        hit(i >= 12);
      }
      await until(() => !h.s.capabilities.crossfade, 'upnp misses counted');
      expect((await h.r.store.read('uuid:tv')).noCrossfade, isTrue);
    });

    test('a gap alone counts nothing (only the newest is kept, for the next '
        'landing); one at the limit is a hit', () async {
      await connect();
      final gap = h.r.controller.onCastGap;
      for (var i = 0; i < 40; i++) {
        gap(
          const Duration(seconds: 9),
        ); // no landing resolves: kept, not counted
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(h.s.capabilities.crossfade, isTrue);
      final boundary = deck().onBakedBoundary!;
      for (var i = 0; i < 40; i++) {
        boundary(true); // the first takes the kept 9 s gap: one miss
        gap(const Duration(milliseconds: 1500)); // exactly the limit: hit
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(h.s.capabilities.crossfade, isTrue);
    });
  });
}

class _AllowAll extends LogFilter {
  @override
  bool shouldLog(LogEvent event) => true;
}

class _Lines extends LogOutput {
  new(this.lines);
  final List<String> lines;
  @override
  void output(OutputEvent event) => lines.addAll(event.lines);
}
