import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_discovery.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';

import '../../../../features/casting/googlecast/cast_test_support.dart' as cs;
import '../../../../features/casting/googlecast/cast_transport_test.dart'
    as ct
    show FakeReceiver;
import 'upnp_cast_controller_test.dart'
    as up
    show FakeCastMdns, GatedStore, Rig;

const _s = Duration(seconds: 1);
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
  new(this.async, {List<AudioSource>? preload, this.store}) {
    mdns = up.FakeCastMdns();
    cast = cs.Rig(async);
    fake = ct.FakeReceiver(cast);
    cast.media = fake.on;
    r = up.Rig(
      castStore: store,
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

  List<Map<String, dynamic>> get items =>
      (fake.of('QUEUE_LOAD').single['items'] as List)
          .cast<Map<String, dynamic>>();
}

void _t(
  String name,
  void Function(H h) body, {
  List<AudioSource>? preload,
  bool gated = false,
}) => test(
  name,
  () => fakeAsync((async) {
    final h = H(
      async,
      preload: preload ?? [_song('1'), _song('2', format: 'alac')],
      store: gated ? up.GatedStore() : null,
    );
    addTearDown(h.r.controller.dispose);
    body(h);
    h.r.controller.dispose();
    async.flushMicrotasks();
  }),
);

void main() {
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
}
