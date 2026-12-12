// BE-22: a renderer that takes several seconds to load (the TV fetches the
// proxied URL from a remote Navidrome while it answers SetAVTransportURI) must
// still play. Each test asserts the correct behaviour.
import 'dart:async';
import 'dart:io' show HttpOverrides;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/sonos/sonos_renderer_client.dart'
    show sonosSpeakerClient;
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/remote_navis_player.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:navis/src/utils/app_logger.dart';

import '../../player/data/fake_remote_transport.dart';
import 'upnp/sonos_test_support.dart' show sonosRoot;
import 'upnp/renderer_client_test.dart' as soap show FakeRenderer;
import 'upnp/upnp_transport_test.dart' show ScriptedRenderer;
import 'upnp_cast_controller_test.dart' as ctl show FakeTransport, Rig;

const _s = Duration(seconds: 1);

UriAudioSource _song(String name) =>
    AudioSource.uri(Uri.parse('https://music.example.invalid/$name?id=$name'));

RemoteEntry _entry(int token) => RemoteEntry(
  token: token,
  source: AudioSource.uri(Uri.parse('http://origin/$token.mp3')),
  media: RemoteMedia(
    url: Uri.parse('placeholder:$token'),
    mime: 'audio/mpeg',
    duration: const Duration(minutes: 3),
  ),
);

/// The fake transport of the player tests, but its `load` answers only after
/// [loadTime] (fake time) and every call is logged with its start and finish.
class SlowLoadTransport extends FakeRemoteTransport {
  Duration loadTime = Duration.zero;
  Duration Function() clock = () => Duration.zero;
  final log = <String>[];

  /// When each log entry was first written.
  final at = <String, Duration>{};

  void _log(String entry) {
    log.add(entry);
    at.putIfAbsent(entry, clock);
  }

  /// When each load was called.
  final starts = <Duration>[];

  @override
  Future<void> load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) async {
    starts.add(clock());
    _log('load:start:${current.token}');
    await super.load(current, next, position: position, play: play);
    await Future<void>.delayed(loadTime);
    _log('load:done:${current.token}');
  }

  @override
  Future<void> play() {
    _log('play');
    return super.play();
  }

  @override
  Future<void> pause() {
    _log('pause');
    return super.pause();
  }

  @override
  Future<void> stop() {
    _log('stop');
    return super.stop();
  }
}

/// A scripted UPnP renderer whose SetAVTransportURI is under the real
/// production cap (`rendererLoadTimeout`, as `RendererClient` applies it),
/// which the plain `ScriptedRenderer` bypasses.
class CappedRenderer extends ScriptedRenderer {
  @override
  Future<void> setUri(String uri, String didl) => cappedRendererCall(
    'SetAVTransportURI',
    rendererLoadTimeout,
    () => super.setUri(uri, didl),
  );
}

/// What the real [UpnpTransport] does under [renderer], with the controller's
/// [ctl.FakeTransport] seat filled by it.
UpnpTransport _upnp(FakeAsync async, CappedRenderer renderer) {
  renderer.clock = () => async.elapsed;
  return UpnpTransport(
    client: renderer,
    present: (entry) async => (
      url: Uri.parse('http://lan/${entry.token}'),
      didl: 'didl${entry.token}',
      art: null,
      meta: null,
      served: null,
    ),
    unregister: (_) {},
    gapless: false,
    clock: () => async.elapsed,
  );
}

class _UpnpBackedTransport extends ctl.FakeTransport {
  new(this.inner);
  final UpnpTransport inner;
  @override
  Stream<RemoteTransportEvent> get events => inner.events;
  @override
  Future<void> load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) => inner.load(current, next, position: position, play: play);
  @override
  Future<void> play() => inner.play();
  @override
  Future<void> pause() => inner.pause();
  @override
  Future<void> seek(Duration position) => inner.seek(position);
  @override
  Future<void> setNext(RemoteEntry? next) => inner.setNext(next);
  @override
  Future<void> stop() {
    stops++;
    return inner.stop();
  }

  @override
  Future<void> dispose() => inner.dispose();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  RemoteMedia map(AudioSource source) => RemoteMedia(
    url: (source as UriAudioSource).uri,
    mime: 'audio/mpeg',
    duration: const Duration(minutes: 3),
  );

  RemoteNavisPlayer deck(
    FakeAsync async,
    SlowLoadTransport transport, {
    Duration loadTimeout = const Duration(seconds: 45),
  }) {
    final start = DateTime(2026, 12, 11);
    transport.clock = () => async.elapsed;
    return RemoteNavisPlayer(
      transport,
      map,
      capabilities: const CastCapabilities(seek: true),
      now: () => start.add(async.elapsed),
      loadTimeout: loadTimeout,
    );
  }

  group('1 RemoteNavisPlayer, a renderer load that succeeds late', () {
    for (final seconds in [4, 6]) {
      test('1a play pressed during a ${seconds}s load reaches the renderer '
          'after the load finished, not while it is still running', () {
        fakeAsync((async) {
          final t = SlowLoadTransport()..loadTime = Duration(seconds: seconds);
          final p = deck(async, t);
          unawaited(p.setAudioSources([_song('a')]));
          async.elapse(_s);
          unawaited(p.play());
          async.elapse(const Duration(seconds: 12));
          expect(t.log, ['load:start:1', 'load:done:1', 'play']);
          unawaited(p.dispose());
          async.flushMicrotasks();
        });
      });

      test('1b a skip pressed during a ${seconds}s load starts its own load '
          'at once, not after the first one finished', () {
        fakeAsync((async) {
          final t = SlowLoadTransport()..loadTime = Duration(seconds: seconds);
          final p = deck(async, t);
          unawaited(p.setAudioSources([_song('a'), _song('b')]));
          async.elapse(_s);
          unawaited(p.seek(Duration.zero, index: 1));
          async.elapse(const Duration(seconds: 20));
          // Tokens are the deck's own; the order is what matters.
          expect(
            t.log
                .where((e) => e.startsWith('load'))
                .map((e) => e.split(':')[1]),
            ['start', 'start', 'done', 'done'],
          );
          expect(t.starts[1], _s, reason: 'the skip is not held up by a load');
          expect(t.log, isNot(contains('play')));
          unawaited(p.dispose());
          async.flushMicrotasks();
        });
      });
    }

    test('1c the deck keeps buffering while a 6 s load is still running '
        '(it must not report ready before the renderer has the track)', () {
      fakeAsync((async) {
        final t = SlowLoadTransport()..loadTime = const Duration(seconds: 6);
        final p = deck(async, t);
        unawaited(p.setAudioSources([_song('a')], preload: false));
        unawaited(p.play());
        async.elapse(const Duration(seconds: 5));
        expect(t.log, ['load:start:1'], reason: 'the load is still running');
        expect(p.processingState, ProcessingState.buffering);
        unawaited(p.dispose());
        async.flushMicrotasks();
      });
    });
  });

  group('2 UPnP, SetAVTransportURI answers late', () {
    for (final seconds in [4, 6]) {
      test('2a UpnpTransport: a ${seconds}s SetAVTransportURI neither fails '
          'the transport nor skips Play', () {
        fakeAsync((async) {
          final renderer = CappedRenderer()
            ..delays['setUri'] = Duration(seconds: seconds);
          final t = _upnp(async, renderer);
          final events = <RemoteTransportEvent>[];
          t.events.listen(events.add);
          Object? error;
          unawaited(
            t
                .load(_entry(1), null)
                .then<void>((_) {}, onError: (Object e) => error = e),
          );
          async.elapse(const Duration(seconds: 15));
          expect(error, isNull, reason: 'load must not throw');
          expect(events.whereType<RemoteFailed>(), isEmpty);
          expect(renderer.calls, contains('play'));
          unawaited(t.dispose());
          async.flushMicrotasks();
        });
      });
    }

    test('2b the real RendererClient over SOAP: a 4 s SetAVTransportURI '
        'answer completes instead of RendererException(timeout)', () async {
      // flutter_test's binding answers every HttpClient with 400.
      HttpOverrides.global = null;
      final fake = soap.FakeRenderer();
      await fake.start();
      addTearDown(fake.stop);
      final client = RendererClient(fake.renderer());
      fake.stalled.add('SetAVTransportURI');
      final answer = Timer(const Duration(seconds: 4), fake.release.complete);
      addTearDown(answer.cancel);
      await expectLater(
        client.setUri('http://192.168.1.2:9/s/tok/a.mp3', ''),
        completes,
      );
    });
  });

  group('3 UpnpCastController connect, SetAVTransportURI answers late', () {
    for (final seconds in [4, 6]) {
      test('3a a ${seconds}s SetAVTransportURI: the cast stays up, plays and '
          'does not hand back with a failure notice', () {
        fakeAsync((async) {
          final renderer = CappedRenderer()
            ..delays['setUri'] = Duration(seconds: seconds);
          final r = ctl.Rig(
            withTransport: _UpnpBackedTransport(_upnp(async, renderer)),
          );
          r.preload = [_song('a')];
          r.preloadLoad = true;
          unawaited(r.connect());
          async.elapse(_s);
          expect(r.controller.session.status, CastStatus.casting);
          unawaited(r.decks.single.play());
          async.elapse(const Duration(seconds: 15));
          expect(r.notices.map((n) => n.runtimeType.toString()), isEmpty);
          expect(r.controller.session.status, CastStatus.casting);
          expect(renderer.calls, contains('play'));
          r.controller.dispose();
          async.elapse(_s);
        });
      });
    }
  });

  group('1 more: the deck lane lets a superseding call through', () {
    test(
      '1d a stop pressed during a 6 s load reaches the transport at once',
      () {
        fakeAsync((async) {
          final t = SlowLoadTransport()..loadTime = const Duration(seconds: 6);
          final p = deck(async, t);
          unawaited(p.setAudioSources([_song('a')]));
          async.elapse(_s);
          unawaited(p.stop());
          async.elapse(const Duration(seconds: 12));
          expect(t.at['stop'], _s);
          unawaited(p.dispose());
          async.flushMicrotasks();
        });
      },
    );

    test('1e a load still running past loadTimeout is logged and the lane '
        'moves on: a later play is sent', () {
      fakeAsync((async) {
        final warnings = <String>[];
        AppLogger.debugWarningSink = warnings.add;
        addTearDown(() => AppLogger.debugWarningSink = null);
        final t = SlowLoadTransport()..hung = true;
        final p = deck(async, t);
        unawaited(p.setAudioSources([_song('a')]));
        async.elapse(_s);
        unawaited(p.play());
        async.elapse(const Duration(seconds: 40));
        expect(t.log, isNot(contains('play')), reason: 'queued behind it');
        t.hung = false;
        async.elapse(const Duration(seconds: 10));
        expect(t.log, contains('play'));
        expect(
          warnings,
          contains(contains('Remote load still running after 45 s')),
        );
        unawaited(p.dispose());
        async.flushMicrotasks();
      });
    });

    test('1f pause then skip during a 6 s load: the skip loads at once and '
        'no stale pause reaches the transport', () {
      fakeAsync((async) {
        final t = SlowLoadTransport()..loadTime = const Duration(seconds: 6);
        final p = deck(async, t);
        unawaited(p.setAudioSources([_song('a'), _song('b')]));
        async.elapse(_s);
        unawaited(p.play());
        unawaited(p.pause());
        unawaited(p.seek(Duration.zero, index: 1));
        async.elapse(const Duration(seconds: 20));
        expect(t.starts[1], _s);
        expect(t.log, isNot(contains('play')));
        expect(t.log, isNot(contains('pause')));
        expect(t.loads.last.play, isFalse);
        unawaited(p.dispose());
        async.flushMicrotasks();
      });
    });
  });

  group('T2 stale controls and abandon during a slow load', () {
    test('a seek and a setNext queued behind a 6 s load are dropped by a '
        'skip: the skip loads at once and neither reaches the transport', () {
      fakeAsync((async) {
        final t = SlowLoadTransport()..loadTime = const Duration(seconds: 6);
        final p = deck(async, t);
        unawaited(p.setAudioSources([_song('a'), _song('b'), _song('c')]));
        async.elapse(_s);
        unawaited(p.seek(const Duration(seconds: 30))); // stale seek
        unawaited(p.removeAudioSourceAt(1)); // next becomes c: a stale setNext
        async.flushMicrotasks();
        unawaited(p.seek(Duration.zero, index: 1));
        async.elapse(const Duration(seconds: 20));
        expect(t.starts[1], _s);
        expect(t.seeks, isEmpty);
        expect(t.setNexts, isEmpty);
        unawaited(p.dispose());
        async.flushMicrotasks();
      });
    });

    test('abandon during a 6 s load: a queued play never reaches the '
        'transport and nothing is called after the load', () {
      fakeAsync((async) {
        final t = SlowLoadTransport()..loadTime = const Duration(seconds: 6);
        final p = deck(async, t);
        unawaited(p.setAudioSources([_song('a')]));
        async.elapse(_s);
        unawaited(p.play());
        async.flushMicrotasks();
        p.abandon();
        async.elapse(const Duration(seconds: 20));
        expect(t.log, ['load:start:1', 'load:done:1']);
        expect(t.calls, ['load']);
        unawaited(p.dispose());
        async.flushMicrotasks();
      });
    });
  });

  group('2 more: UpnpTransport supersede', () {
    late FakeAsync fake;
    late CappedRenderer renderer;
    late UpnpTransport t;
    late List<RemoteTransportEvent> events;
    late List<Object> errors;

    void setUp0(
      FakeAsync async, {
      Duration setUri = const Duration(seconds: 6),
    }) {
      fake = async;
      renderer = CappedRenderer()..delays['setUri'] = setUri;
      t = _upnp(async, renderer);
      events = [];
      errors = [];
      t.events.listen(events.add);
    }

    void load(int token) => unawaited(
      t
          .load(_entry(token), null)
          .then<void>((_) {}, onError: (Object e) => errors.add(e)),
    );

    List<String> setUris() =>
        renderer.calls.where((c) => c.startsWith('setUri')).toList();

    test('2c a stop during a 6 s SetAVTransportURI: no Play, the Stop goes '
        'out after it, the cast does not fail', () {
      fakeAsync((async) {
        setUp0(async);
        load(1);
        async.elapse(_s);
        unawaited(t.stop());
        async.elapse(const Duration(seconds: 20));
        expect(renderer.calls, isNot(contains('play')));
        expect(renderer.calls.indexOf('stop'), greaterThan(0));
        expect(renderer.calls.first, startsWith('setUri'));
        expect(errors, isEmpty);
        expect(events.whereType<RemoteFailed>(), isEmpty);
        unawaited(t.dispose());
        fake.flushMicrotasks();
      });
    });

    test('2d a second load during a 6 s SetAVTransportURI: the first entry '
        'never gets Play', () {
      fakeAsync((async) {
        setUp0(async);
        load(1);
        async.elapse(_s);
        load(2);
        async.elapse(const Duration(seconds: 30));
        expect(setUris().take(2), [
          'setUri:http://lan/1',
          'setUri:http://lan/2',
        ]);
        expect(
          renderer.calls.indexOf('play'),
          greaterThan(renderer.calls.indexOf('setUri:http://lan/2')),
          reason: 'no Play before the second entry is set',
        );
        unawaited(t.dispose());
        fake.flushMicrotasks();
      });
    });

    test('2e a superseded load whose SetAVTransportURI times out at 20 s: '
        'no RemoteFailed, the second entry loads and plays', () {
      fakeAsync((async) {
        setUp0(async, setUri: const Duration(seconds: 40));
        load(1);
        async.elapse(_s);
        load(2);
        renderer.delays.remove('setUri'); // only the first one is stuck
        async.elapse(const Duration(seconds: 40));
        expect(events.whereType<RemoteFailed>(), isEmpty);
        expect(errors, isEmpty);
        expect(setUris().take(2), [
          'setUri:http://lan/1',
          'setUri:http://lan/2',
        ]);
        expect(renderer.calls, contains('play'));
        unawaited(t.dispose());
        fake.flushMicrotasks();
      });
    });

    test('2f dispose during a 6 s SetAVTransportURI: no Play and no Stop '
        'from the dead load (it could stop a takeover or a re-cast)', () {
      fakeAsync((async) {
        final warnings = <String>[];
        AppLogger.debugWarningSink = warnings.add;
        addTearDown(() => AppLogger.debugWarningSink = null);
        setUp0(async);
        load(1);
        async.elapse(_s);
        unawaited(t.dispose());
        async.elapse(const Duration(seconds: 12));
        expect(renderer.calls, ['setUri:http://lan/1']);
        expect(
          warnings,
          contains(contains('disposed during SetAVTransportURI')),
        );
        expect(warnings.join(), isNot(contains('lan/1')));
      });
    });

    test('R1 load, load, load during a 6 s SetAVTransportURI: the middle '
        'one never reaches the renderer, play only for the last', () {
      fakeAsync((async) {
        setUp0(async);
        load(1);
        async.elapse(_s);
        load(2);
        async.elapse(_s);
        load(3);
        async.elapse(
          const Duration(seconds: 19),
        ); // 3 plays at ~18 s, before any stall recovery
        expect(setUris(), ['setUri:http://lan/1', 'setUri:http://lan/3']);
        expect(
          renderer.calls.indexOf('play'),
          greaterThan(renderer.calls.indexOf('setUri:http://lan/3')),
        );
        expect(renderer.calls.where((c) => c == 'play'), hasLength(1));
        expect(events.whereType<RemoteFailed>(), isEmpty);
        unawaited(t.dispose());
        fake.flushMicrotasks();
      });
    });

    test('R2 load, load, stop during a 6 s SetAVTransportURI: one SetURI, '
        'then the Stop', () {
      fakeAsync((async) {
        setUp0(async);
        load(1);
        async.elapse(_s);
        load(2);
        unawaited(t.stop());
        async.elapse(const Duration(seconds: 30));
        expect(setUris(), ['setUri:http://lan/1']);
        expect(renderer.calls.last, 'stop');
        expect(renderer.calls, isNot(contains('play')));
        unawaited(t.dispose());
        fake.flushMicrotasks();
      });
    });

    test('iii a SetAVTransportURI past 20 s still fails the transport', () {
      fakeAsync((async) {
        setUp0(async, setUri: const Duration(seconds: 25));
        load(1);
        async.elapse(const Duration(seconds: 30));
        expect(errors.single, isA<RendererException>());
        expect(events.whereType<RemoteFailed>(), hasLength(1));
        expect(renderer.calls, isNot(contains('play')));
        unawaited(t.dispose());
        fake.flushMicrotasks();
      });
    });

    test('a SetAVTransportURI timeout is logged with action and cap, no '
        'URL; a slow answer is logged with its time', () {
      fakeAsync((async) {
        final lines = <String>[];
        AppLogger.debugWarningSink = lines.add;
        addTearDown(() => AppLogger.debugWarningSink = null);
        setUp0(async, setUri: const Duration(seconds: 25));
        load(1);
        async.elapse(const Duration(seconds: 30));
        final all = lines.join('\n');
        expect(all, contains('SetAVTransportURI'));
        expect(all, contains('20000 ms'));
        expect(all, contains('UPnP transport failed'));
        expect(all, isNot(contains('/c/')));
        expect(all, isNot(contains('lan/1')));
        lines.clear();
        renderer.delays['setUri'] = const Duration(seconds: 5);
        load(2);
        async.elapse(const Duration(seconds: 12));
        expect(
          lines.join('\n'),
          contains('UPnP SetAVTransportURI answered after 5000 ms'),
        );
        unawaited(t.dispose());
        fake.flushMicrotasks();
      });
    });
  });

  group('RendererClient caps', () {
    late soap.FakeRenderer fake;
    setUp(() async {
      HttpOverrides.global = null;
      fake = soap.FakeRenderer();
      await fake.start();
      addTearDown(fake.stop);
    });

    test('i SetNextAVTransportURI keeps the short cap while SetURI may take '
        'longer', () async {
      final client = RendererClient(
        fake.renderer(),
        timeout: const Duration(milliseconds: 300),
        loadTimeout: const Duration(seconds: 5),
      );
      fake.stalled.add('SetNextAVTransportURI');
      final answer = Timer(const Duration(seconds: 1), fake.release.complete);
      addTearDown(answer.cancel);
      await expectLater(
        client.setNext('http://x/a', ''),
        throwsA(
          isA<RendererException>().having(
            (e) => e.kind,
            'kind',
            RendererErrorKind.timeout,
          ),
        ),
      );
    });

    test('ii a Sonos speaker client keeps its short cap on SetURI', () async {
      fake.avControl = '/AVTransport/Control';
      final client = sonosSpeakerClient(
        sonosRoot(
          'RINCON_1',
          'Room',
          Uri.parse('${fake.base}/xml/device_description.xml'),
        ),
        timeout: const Duration(milliseconds: 300),
      );
      fake.stalled.add('SetAVTransportURI');
      final answer = Timer(const Duration(seconds: 1), fake.release.complete);
      addTearDown(answer.cancel);
      await expectLater(
        client.setUri('http://192.168.1.2:9/s/tok/a.mp3', ''),
        throwsA(
          isA<RendererException>().having(
            (e) => e.kind,
            'kind',
            RendererErrorKind.timeout,
          ),
        ),
      );
    });
  });

  group('3 more: the controller', () {
    test('3b a skip during a slow load whose first SetAVTransportURI then '
        'fails: the session stays casting', () {
      fakeAsync((async) {
        final renderer = CappedRenderer()
          ..delays['setUri'] = const Duration(seconds: 40);
        final r = ctl.Rig(
          withTransport: _UpnpBackedTransport(_upnp(async, renderer)),
        );
        r.preload = [_song('a'), _song('b')];
        r.preloadLoad = true;
        unawaited(r.connect());
        async.elapse(_s);
        unawaited(r.decks.single.seek(Duration.zero, index: 1));
        renderer.delays.remove('setUri');
        unawaited(r.decks.single.play());
        async.elapse(const Duration(seconds: 40));
        expect(r.notices.map((n) => n.runtimeType.toString()), isEmpty);
        expect(r.controller.session.status, CastStatus.casting);
        expect(renderer.calls, contains('play'));
        r.controller.dispose();
        async.elapse(_s);
      });
    });
  });
}
