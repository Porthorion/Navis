// BE-22: a renderer that takes several seconds to load (the TV fetches the
// proxied URL from a remote Navidrome while it answers SetAVTransportURI) must
// still play. Each test asserts the correct behaviour.
import 'dart:async';
import 'dart:io' show HttpOverrides;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/upnp/renderer_client.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/data/remote_navis_player.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

import '../../player/data/fake_remote_transport.dart';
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
  final log = <String>[];

  @override
  Future<void> load(
    RemoteEntry current,
    RemoteEntry? next, {
    Duration position = Duration.zero,
    bool play = true,
  }) async {
    log.add('load:start:${current.token}');
    await super.load(current, next, position: position, play: play);
    await Future<void>.delayed(loadTime);
    log.add('load:done:${current.token}');
  }

  @override
  Future<void> play() {
    log.add('play');
    return super.play();
  }
}

/// A scripted UPnP renderer whose every call is under the real production
/// cap (`cappedRendererCall`, 3 s like `RendererClient`'s default), which the
/// plain `ScriptedRenderer` bypasses.
class CappedRenderer extends ScriptedRenderer {
  @override
  Future<void> setUri(String uri, String didl) => cappedRendererCall(
    'SetAVTransportURI',
    timeout,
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

  RemoteNavisPlayer deck(FakeAsync async, SlowLoadTransport transport) {
    final start = DateTime(2026, 12, 11);
    return RemoteNavisPlayer(
      transport,
      map,
      capabilities: const CastCapabilities(seek: true),
      now: () => start.add(async.elapsed),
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
          'after the first one finished', () {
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
            ['start', 'done', 'start', 'done'],
          );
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
}
