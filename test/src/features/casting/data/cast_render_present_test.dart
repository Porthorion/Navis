// ignore_for_file: type_annotate_public_apis, the spy overrides are test-local.
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/render/pcm_wav.dart';
import 'package:navis/src/features/casting/data/render/render_cache.dart';
import 'package:navis/src/features/casting/data/render/track_renderer.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart';
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:upnp_client/upnp_client.dart' show ProtocolInfo;

import 'upnp/upnp_transport_test.dart' show ScriptedRenderer;
import 'upnp_cast_controller_test.dart' show FakeSession;

const _dur = Duration(seconds: 200);
const _bytes = 4096;
final _wavUrl = Uri.parse('http://192.168.1.2:9/s/tok/f.wav');

final _sink = [
  for (final m in ['flac', 'mpeg', 'mp4', 'aac', 'wav'])
    ProtocolInfo.fromString('http-get:*:audio/$m:*'),
];

Future<RenderedTrack> _fakeRender({
  required String input,
  required File out,
  required RenderSpec spec,
  required Duration sourceDuration,
  required Future<void> cancel,
}) async {
  await out.writeAsBytes(List.filled(_bytes, 7));
  return (file: out, duration: sourceDuration, sampleRate: 48000);
}

/// Counts what the bridge asks of the cache.
class _SpyCache extends RenderCache {
  new(Directory dir)
    : super(dir: dir, render: _fakeRender, freeBytes: (_) async => null);
  var holds = 0;
  var releases = 0;

  /// Releases that finished (the file is deleted by then, if it was the last).
  var released = 0;
  @override
  bool hold(File file) {
    holds++;
    return super.hold(file);
  }

  @override
  Future<void> release(File file) async {
    releases++;
    await super.release(file);
    released++;
  }
}

class _WavSession extends FakeSession {
  final files = <File>[];
  @override
  Uri registerFile(File file, {required String format}) {
    files.add(file);
    return _wavUrl;
  }
}

/// What the bridge hands the cast server for a slice entry.
class _SliceSession extends _WavSession {
  int? length;
  CastTail? tail;
  CastPacing? pacing;
  @override
  Uri registerSlices(
    String format, {
    required int length,
    required Stream<List<int>> Function(int from, int to) open,
    CastTail? tail,
    CastPacing? pacing,
  }) {
    this
      ..length = length
      ..tail = tail
      ..pacing = pacing;
    return _wavUrl;
  }
}

/// Polls [done] (real IO, no fixed sleep) for at most 5 s.
Future<void> _until(bool Function() done) async {
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('condition not reached in 5 s');
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

MediaItem _item() => const MediaItem(
  id: 'song',
  title: 'Song',
  extras: {'resolvedFormat': 'flac'},
);

AudioSource _source() => AudioSource.uri(
  Uri.parse('https://srv/rest/stream.view?id=song.flac'),
  tag: _item(),
);

void main() {
  late Directory tmp;
  late _SpyCache cache;
  late File wav;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('render_present');
    cache = _SpyCache(Directory('${tmp.path}/render'));
    final job = await cache.job(
      songId: 'song',
      input: '/m/a.flac',
      spec: const RenderSpec(rgDb: -6),
      duration: _dur,
    );
    wav = (await job!.result).file;
    cache.holds = 0;
  });
  tearDown(() async {
    await cache.close();
    await tmp.delete(recursive: true);
  });

  UpnpSourceBridge bridge(
    CastMediaSession? session, {
    bool cast = true,
    bool sonos = false,
    bool mp3 = false,
    Future<File?> Function(MediaItem)? artFile,
    RenderCache? renderCache,
  }) => UpnpSourceBridge(
    session: session,
    sink: _sink,
    alwaysTranscodeMp3: mp3,
    plainProtocolInfo: false,
    mp3Url: (_) => Uri.parse('https://srv/rest/stream.view?id=song&format=mp3'),
    cast: cast,
    sonos: sonos ? (s1: false) : null,
    artFile: artFile,
    renderCache: renderCache ?? cache,
  );

  RemoteEntry rendered(int token, {File? file, bool ranged = true}) =>
      RemoteEntry(
        token: token,
        source: _source(),
        media: RemoteMedia(
          url: Uri.parse('navis-source://queue/$token'),
          mime: 'audio/wav',
          duration: _dur,
          ranged: ranged,
          renderedFile: file ?? wav,
        ),
      );

  Future<CastMediaSession> realSession() async {
    final listener = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(listener.close);
    final s = await CastMediaServer.openSession(
      renderer: InternetAddress.loopbackIPv4,
      rendererPort: listener.port,
    );
    addTearDown(s.close);
    return s;
  }

  test('copyWith keeps what it is not given', () {
    final m = rendered(1).media;
    final c = m.copyWith(duration: const Duration(seconds: 5));
    expect(c.renderedFile, wav);
    expect(c.url, m.url);
    expect(c.duration, const Duration(seconds: 5));
  });

  test(
    'a rendered entry is served as a ranged WAV with the rendered duration',
    () async {
      final p = await bridge(await realSession()).present(rendered(1));
      expect(p.url.path, endsWith('.wav'));
      expect(p.didl, contains('audio/wav'));
      expect(p.didl, contains('0:03:20'));
      final client = HttpClient();
      addTearDown(client.close);
      final full = await (await client.getUrl(p.url)).close();
      expect(full.statusCode, 200);
      expect(full.contentLength, _bytes);
      await full.drain<void>();
      final req = await client.getUrl(p.url)
        ..headers.set('range', 'bytes=10-19');
      final part = await req.close();
      expect(part.statusCode, 206);
      expect(part.contentLength, 10);
      await part.drain<void>();
    },
  );

  test(
    'no MP3 swap for a rendered entry (Sonos, Cast, always_transcode)',
    () async {
      for (final b in [
        (cast: true, sonos: true, mp3: true),
        (cast: false, sonos: true, mp3: false),
        (cast: true, sonos: false, mp3: false),
      ]) {
        final session = _WavSession();
        final p = await bridge(
          session,
          cast: b.cast,
          sonos: b.sonos,
          mp3: b.mp3,
        ).present(rendered(1));
        expect(session.registered, isEmpty, reason: 'no queue source/MP3');
        expect(session.files, [wav]);
        expect(p.didl, contains('audio/wav'));
      }
    },
  );

  test('a live file deleted externally is passthrough, nothing held', () async {
    final session = FakeSession();
    wav.deleteSync(); // the cache still holds it live: only exists() sees it
    final b = bridge(session);
    final p = await b.present(rendered(1));
    expect(session.registered, hasLength(1));
    expect(p.url, session.registerUrl);
    expect(cache.holds, 0);
    expect(p.served!.renderedFile, isNull);
    expect(p.served!.mime, b.map(_source()).mime);
  });

  test(
    'a file the cache no longer holds live is passthrough, no leak',
    () async {
      final session = FakeSession();
      final stray = File('${tmp.path}/stray.wav')..writeAsBytesSync([1]);
      await bridge(session).present(rendered(1, file: stray));
      expect(session.registered, hasLength(1));
      expect(cache.releases, 0);
    },
  );

  test(
    'direct mode: a rendered entry is passthrough, nothing is held',
    () async {
      final b = UpnpSourceBridge(
        session: null,
        sink: _sink,
        alwaysTranscodeMp3: false,
        plainProtocolInfo: false,
        mp3Url: (_) => null,
        directUrl: (item, {required mp3}) => Uri.parse('http://nas/song.flac'),
        trackMeta: (item) async =>
            (albumArtist: 'AA', track: 1, disc: null, year: null, genre: null),
        renderCache: cache,
      );
      final p = await b.present(rendered(1));
      expect(p.meta?.albumArtist, 'AA', reason: 'passthrough keeps the meta');
      expect(p.served?.renderedFile, isNull);
      expect(p.url.host, 'nas');
      expect(cache.holds, 0);
      b.unregister(p.url);
      expect(cache.releases, 0);
      expect(wav.existsSync(), isTrue);
    },
  );

  test('passthrough entries never touch the cache', () async {
    final session = FakeSession();
    final b = bridge(session);
    final e = RemoteEntry(token: 1, source: _source(), media: b.map(_source()));
    final p = await b.present(e);
    expect(session.registered, hasLength(1));
    expect(p.url, session.registerUrl);
    b.unregister(p.url);
    expect(cache.holds, 0);
    expect(cache.releases, 0);
    expect(session.unregistered, [p.url]);
  });

  test('the last unregister of a file releases it (and deletes it)', () async {
    final b = bridge(await realSession());
    final p = await b.present(rendered(1));
    expect(cache.holds, 1);
    expect(wav.existsSync(), isTrue);
    b.unregister(p.url);
    await _until(() => cache.released == 1);
    expect(wav.existsSync(), isFalse);
  });

  test('loop-one: two URLs, one file, deleted only after both', () async {
    final b = bridge(await realSession());
    final a = await b.present(rendered(1));
    final c = await b.present(rendered(2));
    expect(a.url, isNot(c.url));
    b.unregister(a.url);
    await _until(() => cache.released == 1);
    expect(wav.existsSync(), isTrue);
    b.unregister(c.url);
    await _until(() => cache.released == 2);
    expect(wav.existsSync(), isFalse);
  });

  test('unregistering a URL twice releases once', () async {
    final b = bridge(await realSession());
    final p = await b.present(rendered(1));
    b.unregister(p.url);
    b.unregister(p.url);
    expect(cache.releases, 1);
  });

  test(
    'the deck holding too keeps the file after the bridge lets go',
    () async {
      final b = bridge(await realSession());
      expect(cache.hold(wav), isTrue); // the deck
      final p = await b.present(rendered(1));
      b.unregister(p.url);
      await _until(() => cache.released == 1);
      expect(wav.existsSync(), isTrue);
    },
  );

  test('a presentation that throws releases the hold, passthrough', () async {
    final session = FakeSession(); // no registerFile: it throws
    final p = await bridge(session).present(rendered(1));
    expect(p.url, session.registerUrl);
    expect(cache.holds, 1);
    expect(cache.releases, 1);
  });

  test('copyWith can clear the rendered file', () {
    final m = rendered(1).media;
    expect(m.copyWith(clearRenderedFile: true).renderedFile, isNull);
    expect(m.copyWith(duration: _dur).renderedFile, wav);
  });

  test('served: a rendered WAV is ranged with the rendered duration', () async {
    final b = bridge(await realSession());
    final p = await b.present(rendered(1, ranged: false));
    final served = p.served!;
    expect(served.renderedFile, wav);
    expect(served.mime, 'audio/wav');
    expect(served.ranged, isTrue);
    expect(served.duration, _dur);
    expect(served.url, p.url);
  });

  test('served: a fallback is the passthrough media of the source', () async {
    final b = bridge(FakeSession());
    final stray = File('${tmp.path}/stray.wav')..writeAsBytesSync([1]);
    final p = await b.present(rendered(1, file: stray));
    final passthrough = b.map(_source());
    expect(p.served!.renderedFile, isNull);
    expect(p.served!.mime, passthrough.mime);
    expect(p.served!.ranged, passthrough.ranged);
    expect(p.served!.duration, passthrough.duration);
  });

  test(
    'a presenter that throws after registering unregisters the URL',
    () async {
      final session = _WavSession();
      final b = bridge(
        session,
        artFile: (_) async => throw StateError('no cover'),
      );
      await expectLater(b.present(rendered(1)), throwsStateError);
      expect(session.unregistered, contains(_wavUrl));
      expect(cache.releases, 1);
    },
  );

  group('with a real transport', () {
    late ScriptedRenderer renderer;
    UpnpTransport transport(UpnpSourceBridge b) {
      renderer = ScriptedRenderer();
      return UpnpTransport(
        client: renderer,
        present: b.present,
        unregister: b.unregister,
        persistSupportsSetNext: ({required supported}) {},
      );
    }

    test(
      'a resume of a rendered entry from a non-ranged source seeks',
      () async {
        final t = transport(bridge(await realSession()));
        addTearDown(t.dispose);
        await t.load(
          rendered(1, ranged: false),
          null,
          position: const Duration(seconds: 30),
        );
        await _until(() => renderer.calls.contains('seek:30'));
      },
    );

    test('disposed while the file is still being checked: released', () async {
      final session = _WavSession();
      final t = transport(bridge(session));
      final load = t.load(rendered(1), null);
      // Microtasks only: the load is now awaiting the file check (real IO).
      for (var i = 0; i < 5; i++) {
        await Future<void>.value();
      }
      final gone = t.dispose();
      await Future.wait([load, gone]);
      await _until(() => cache.released == 1);
      expect(cache.holds, 1, reason: 'the presentation did start');
      expect(wav.existsSync(), isFalse);
      expect(session.unregistered, [_wavUrl]);
    });
  });

  group('crossfade slices (BE-31 C)', () {
    const frames = 1000;
    const bpf = 4; // stereo 16-bit
    late List<int> pcm;

    setUp(() {
      pcm = [for (var i = 0; i < frames * bpf; i++) i % 251];
      wav.writeAsBytesSync([
        ...pcmWavHeader(channels: 2, sampleRate: 8000, dataLen: pcm.length),
        ...pcm,
      ]);
    });

    RemoteEntry baked(
      int token,
      Future<List<int>?> Function() lock, {
      bool withTail = true,
      int Function(int)? allowedEnd,
      Duration lockTimeout = const Duration(seconds: 5),
    }) => RemoteEntry(
      token: token,
      source: _source(),
      media: RemoteMedia(
        url: Uri.parse('navis-source://queue/$token'),
        mime: 'audio/wav',
        duration: const Duration(milliseconds: 112),
        ranged: true,
        renderedFile: wav,
        headTrim: 100,
        tail: withTail
            ? RemoteTail(
                startFrame: 700,
                sampleRate: 8000,
                lock: () async => (await lock()) == null
                    ? null
                    : Uint8List.fromList((await lock())!),
                allowedEndFrame: allowedEnd ?? (_) => 1 << 30,
                farFromTail: () => false,
                lockTimeout: lockTimeout,
              )
            : null,
      ),
    );

    Future<List<int>> get(Uri url) async {
      final client = HttpClient();
      addTearDown(client.close);
      final res = await (await client.getUrl(url)).close();
      expect(res.statusCode, 200);
      return [for (final chunk in await res.toList()) ...chunk];
    }

    test(
      'a head-trimmed entry is a slice with its own header and tail',
      () async {
        final b = bridge(await realSession());
        final p = await b.present(baked(5, () async => List.filled(800, 9)));
        final body = await get(p.url);
        expect(body, hasLength(44 + 900 * bpf));
        expect(
          body.sublist(0, 44),
          pcmWavHeader(channels: 2, sampleRate: 8000, dataLen: 900 * bpf),
        );
        expect(
          body.sublist(44, 44 + 700 * bpf),
          pcm.sublist(100 * bpf, 800 * bpf),
        );
        expect(body.sublist(44 + 700 * bpf), List.filled(800, 9));
        expect(p.served!.headTrim, 100, reason: 'the transport reads it');
        expect(p.served!.tail, isNotNull);
      },
    );

    test(
      'every present of the same token gets a fresh slot (note 1)',
      () async {
        final b = bridge(await realSession());
        var value = 9;
        final entry = baked(5, () async => List.filled(800, value));
        final first = await b.present(entry);
        expect((await get(first.url)).last, 9);
        value = 4; // the lock decided again for the re-presented current
        final second = await b.present(entry);
        expect(second.url, isNot(first.url));
        expect((await get(second.url)).last, 4);
        expect((await get(first.url)).last, 9, reason: 'a locked slot stays');
      },
    );

    test('a mixed tail of the wrong length is served plain (note 2)', () async {
      final b = bridge(await realSession());
      final p = await b.present(baked(5, () async => List.filled(799, 9)));
      final body = await get(p.url);
      expect(body.sublist(44 + 700 * bpf), pcm.sublist(800 * bpf, 1000 * bpf));
    });

    test(
      'a trim without a tail is a trimmed, unpaced slice (2F-3F track)',
      () async {
        final session = _SliceSession();
        await bridge(session)
            .present(baked(5, () async => null, withTail: false));
        expect(session.files, isEmpty, reason: 'not the whole file');
        expect(session.length, 44 + 900 * bpf);
        expect(session.tail, isNull);
        expect(session.pacing, isNull);
        final b = bridge(await realSession());
        final p = await b.present(baked(6, () async => null, withTail: false));
        final body = await get(p.url);
        expect(body, hasLength(44 + 900 * bpf));
        expect(body.sublist(44), pcm.sublist(100 * bpf));
      },
    );

    test('pacing maps bytes to frames (44-byte header) and back', () async {
      final session = _SliceSession();
      final asked = <int>[];
      await bridge(session).present(
        baked(
          5,
          () async => null,
          allowedEnd: (frame) {
            asked.add(frame);
            return frame + 50;
          },
          lockTimeout: const Duration(seconds: 3),
        ),
      );
      final pacing = session.pacing!;
      expect(pacing.allowedEnd(44 + 35 * bpf + 3), 44 + (35 + 50) * bpf);
      expect(pacing.allowedEnd(10), 44 + 50 * bpf, reason: 'inside the header');
      expect(asked, [35, 0]);
      expect(session.tail!.start, 44 + 700 * bpf);
      expect(session.tail!.lockTimeout, const Duration(seconds: 3));
    });

    test(
      'row 22: Sonos gets the Navis-rendered crossfade slice, not an MP3',
      () async {
        final session = _SliceSession();
        final p = await bridge(
          session,
          cast: false,
          sonos: true,
          mp3: true,
        ).present(baked(5, () async => null));
        expect(session.registered, isEmpty, reason: 'no queue source/MP3');
        expect(session.files, isEmpty);
        expect(session.length, 44 + 900 * bpf);
        expect(session.tail, isNotNull);
        expect(session.pacing, isNotNull);
        expect(p.didl, contains('audio/wav'));
      },
    );

    test('item 6: a trimmed entry that cannot be presented throws', () async {
      // The deck must learn: a full-file fallback would play N+1's head twice.
      wav.deleteSync();
      await expectLater(
        bridge(FakeSession()).present(baked(5, () async => null)),
        throwsA(anything),
      );
      wav.writeAsBytesSync([
        ...pcmWavHeader(channels: 2, sampleRate: 8000, dataLen: pcm.length),
        ...pcm,
      ]);
      final session = FakeSession(); // no registerSlices: the presenter throws
      await expectLater(
        bridge(session).present(baked(6, () async => null)),
        throwsA(anything),
      );
      expect(session.registered, isEmpty, reason: 'no passthrough registered');
      expect(cache.releases, 1, reason: 'the hold is let go');
    });

    test('item 6: an untrimmed entry keeps the passthrough fallback', () async {
      final session = FakeSession();
      final p = await bridge(session).present(rendered(7));
      expect(p.served!.renderedFile, isNull);
      expect(session.registered, hasLength(1));
    });

    test('an entry with neither is still the whole file', () async {
      final session = _WavSession();
      await bridge(session).present(rendered(1));
      expect(session.files, [wav]);
    });
  });

  // BE-37 (r10 cause 2): on Android a song whose rolling-cache download is
  // still running is a lock-cache writer. The bridge reads format and duration
  // from the MediaItem tag, which the writer lacks; a cast deck is therefore
  // queued the tagged clone (the audio handler's remote-deck path).
  group('a song still downloading on a cast deck (BE-37)', () {
    ResolvedPlaybackSource downloading() =>
        ResolvedPlaybackSource.lockCachedStream(
          songId: 'song',
          lockCachingStreamUri: Uri.parse(
            'https://srv/rest/stream.view?id=song',
          ),
          // ignore: experimental_member_use, reason: the Android rolling-cache writer under test.
          lockCachingAudioSource: LockCachingAudioSource(
            Uri.parse('https://srv/rest/stream.view?id=song'),
            cacheFile: File('${tmp.path}/rolling/song'),
          ),
          cachedFilePath: '${tmp.path}/rolling/song',
          metadata: const ResolvedPlaybackMetadata(isTranscoded: false),
        );

    test('the tagged clone is offered as FLAC with a duration', () async {
      final item = _item().copyWith(duration: _dur);
      final source = downloading().asClonedAudioSource(tag: item);
      expect(source.tag, same(item));
      final b = bridge(await realSession(), cast: false);
      final media = b.map(source);
      await b.present(RemoteEntry(token: 1, source: source, media: media));
      expect(media.mime, 'audio/flac');
      expect(media.duration, _dur);
    });

    test(
      'the bare writer cannot be presented (why the deck gets a clone)',
      () async {
        final writer = downloading().asAudioSource();
        final b = bridge(await realSession(), cast: false);
        await expectLater(
          () => b.present(
            RemoteEntry(token: 1, source: writer, media: b.map(writer)),
          ),
          throwsUnsupportedError,
        );
      },
    );
  });
}
