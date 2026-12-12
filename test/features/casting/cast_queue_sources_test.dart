// ignore_for_file: experimental_member_use, the server serves StreamAudioSource.
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/cast_proxy_diagnostics.dart';
import 'package:navis/src/features/player/data/lock_cache_follower_source.dart';
import 'package:navis/src/features/player/data/playback_source_resolver.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:path/path.dart' as p;

final _body = List<int>.generate(6000, (i) => i % 251);

const _meta = ResolvedPlaybackMetadata(isTranscoded: false);

IndexedAudioSource _resolved(Uri uri) => ResolvedPlaybackSource.file(
  songId: 's',
  uri: uri,
  metadata: _meta,
).asAudioSource();

Future<({int status, List<int> body, Map<String, String> headers})> _get(
  Uri url, {
  String? range,
}) async {
  final client = HttpClient()..autoUncompress = false;
  try {
    final request = await client.getUrl(url);
    if (range != null) request.headers.set('range', range);
    final response = await request.close();
    final body = <int>[];
    await response.forEach(body.addAll);
    final headers = <String, String>{};
    response.headers.forEach((n, v) => headers[n] = v.join(','));
    return (status: response.statusCode, body: body, headers: headers);
  } finally {
    client.close(force: true);
  }
}

const _saf = MethodChannel('com.navis.app/permanent_download_playback');
const _safUri = 'content://t/document/primary%3AMusic%2Fa.flac';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // the binding stubs every HTTP call with 400
  late Directory tmp;
  late CastMediaSession session;
  late HttpServer origin;
  final userAgents = <String?>[];
  var originHits = 0;
  Completer<void>? holdBody;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('cast_queue_sources_');
    userAgents.clear();
    originHits = 0;
    holdBody = null;
    origin = await HttpServer.bind('127.0.0.1', 0);
    origin.listen((request) async {
      originHits++;
      userAgents.add(request.headers.value('user-agent'));
      final response = request.response
        ..headers.set('accept-ranges', 'bytes')
        ..contentLength = _body.length;
      final hold = holdBody;
      if (hold != null) {
        response.add(_body.sublist(0, 1000));
        await response.flush();
        await hold.future;
        response.add(_body.sublist(1000));
      } else {
        response.add(_body);
      }
      await response.close();
    });
    final renderer = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(renderer.close);
    session = await CastMediaServer.openSession(
      renderer: InternetAddress.loopbackIPv4,
      rendererPort: renderer.port,
    );
  });
  tearDown(() async {
    await session.close();
    await origin.close(force: true);
    await tmp.delete(recursive: true);
  });

  Uri originUri() => Uri.parse(
    'http://127.0.0.1:${origin.port}/rest/stream?id=1&u=a&t=secret&s=x',
  );

  Future<Uri> registered(IndexedAudioSource source, {MediaItem? tag}) async =>
      switch (await session.registerQueueSource(source, tag: tag)) {
        CastSourceRegistered(:final url) => url,
        CastSourceUnsupported(:final reason) => fail('unsupported: $reason'),
      };

  test('a file source is served from disk with no network', () async {
    final file = File(p.join(tmp.path, 'a.flac'))..writeAsBytesSync(_body);
    final url = await registered(AudioSource.uri(Uri.file(file.path)));
    final reply = await _get(url);
    expect(reply.status, 200);
    expect(reply.body, _body);
    expect(reply.headers['content-type'], 'audio/flac');
    expect(url.path, endsWith('.flac'));
    expect(originHits, 0);
    expect(session.stats.upstreamRequests, 0);
    expect(session.stats.kindCounts, {'file': 1});
  });

  test('an http source is relayed with the app User-Agent', () async {
    final url = await registered(
      AudioSource.uri(
        originUri(),
        tag: const MediaItem(
          id: '1',
          title: 't',
          extras: {'resolvedFormat': 'mp3'},
        ),
      ),
    );
    final reply = await _get(url);
    expect(reply.status, 200);
    expect(reply.body, _body);
    expect(reply.headers['content-type'], 'audio/mpeg');
    expect(userAgents.single, AppConstants.userAgent);
    expect(session.stats.upstreamRequests, 1);
  });

  test(
    'a lock-cache source is served through its writer, fetching once',
    () async {
      final cache = File(p.join(tmp.path, 'song.mp3'));
      final source = LockCachingAudioSource(originUri(), cacheFile: cache);
      final url = await registered(source);
      final first = await _get(url);
      final second = await _get(url, range: 'bytes=100-199');
      expect(first.body, _body);
      expect(second.body, _body.sublist(100, 200));
      expect(originHits, 1);
      expect(cache.readAsBytesSync(), _body);
      expect(url.path, endsWith('.mp3'));
      expect(session.stats.kindCounts, {'source': 1});
      // The writer's own download carries the app User-Agent too.
      expect(userAgents.single, isNotNull);
    },
  );

  test('an offset stream is unsupported, never relayed from byte 0', () async {
    final result = await session.registerQueueSource(
      AudioSource.uri(originUri(), positionOffset: const Duration(seconds: 30)),
    );
    expect(result, isA<CastSourceUnsupported>());
    expect((result as CastSourceUnsupported).reason, 'offset stream');
    expect(session.stats.kindCounts, isEmpty);
  });

  test('a repeat occurrence is served while the leader downloads', () async {
    final cache = File(p.join(tmp.path, 'song.flac'));
    final leader = LockCachingAudioSource(originUri(), cacheFile: cache);
    final follower = LockCacheFollowerSource(leader);
    holdBody = Completer<void>();
    final url = await registered(follower);
    final pending = _get(url);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    holdBody!.complete();
    final reply = await pending;
    expect(reply.status, 200);
    expect(reply.body, _body);
    expect(originHits, 1, reason: 'the follower joins the leader');
  });

  test(
    'a registered entry stays bound to its object until unregister',
    () async {
      final a = File(p.join(tmp.path, 'a.mp3'))..writeAsBytesSync([1, 2, 3]);
      final b = File(p.join(tmp.path, 'b.mp3'))..writeAsBytesSync([9, 9, 9]);
      final urlA = await registered(AudioSource.uri(Uri.file(a.path)));
      final urlB = await registered(AudioSource.uri(Uri.file(b.path)));
      a.writeAsBytesSync([4, 5, 6]); // the file changes, the binding does not
      expect((await _get(urlA)).body, [4, 5, 6]);
      expect((await _get(urlB)).body, [9, 9, 9]);
      session.unregister(urlA);
      expect((await _get(urlA)).status, 404);
      expect((await _get(urlB)).status, 200);
      expect(session.stats.revocations, 1);
    },
  );

  test(
    'HLS, radio and unknown sources are unsupported, never thrown',
    () async {
      Future<String?> reason(
        IndexedAudioSource source, {
        MediaItem? tag,
      }) async => switch (await session.registerQueueSource(source, tag: tag)) {
        CastSourceUnsupported(:final reason) => reason,
        CastSourceRegistered() => null,
      };
      expect(
        await reason(AudioSource.uri(Uri.parse('http://x.test/live.m3u8'))),
        isNotNull,
      );
      expect(
        await reason(
          AudioSource.uri(Uri.parse('http://x.test/live.mp3')),
          tag: const MediaItem(id: 'radio:7', title: 'r'),
        ),
        'radio',
      );
      expect(
        await reason(
          AudioSource.uri(
            Uri.parse('http://x.test/live.mp3'),
            tag: const MediaItem(
              id: 's',
              title: 'r',
              extras: {'isRadio': true},
            ),
          ),
        ),
        'radio',
      );
      expect(
        await reason(AudioSource.uri(Uri.parse('ftp://media/1.flac'))),
        isNotNull,
      );
      expect(session.stats.kindCounts, isEmpty);
    },
  );

  group('content: documents (Android SAF permanent downloads)', () {
    var reads = 0;
    var doc = _body;
    int? failOnRead;

    setUp(() {
      reads = 0;
      doc = _body;
      failOnRead = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_saf, (call) async {
            expect(call.arguments['uri'], _safUri);
            switch (call.method) {
              case 'length':
                return doc.length;
              case 'read':
                reads++;
                if (reads == failOnRead) {
                  throw PlatformException(code: 'SAF_STORAGE_ERROR');
                }
                final offset = call.arguments['offset'] as int;
                final end = min(
                  offset + (call.arguments['length'] as int),
                  doc.length,
                );
                return Uint8List.fromList(
                  offset >= doc.length ? const [] : doc.sublist(offset, end),
                );
            }
            return null;
          });
    });
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_saf, null),
    );

    IndexedAudioSource contentSource() => _resolved(Uri.parse(_safUri));

    test('is served with full body, ranges and 416', () async {
      final url = await registered(contentSource());
      expect(url.path, endsWith('.flac'));
      final full = await _get(url);
      expect(full.status, 200);
      expect(full.body, _body);
      expect(full.headers['content-type'], 'audio/flac');
      final part = await _get(url, range: 'bytes=1000-1999');
      expect(part.status, 206);
      expect(part.body, _body.sublist(1000, 2000));
      expect(part.headers['content-range'], 'bytes 1000-1999/6000');
      expect((await _get(url, range: 'bytes=7000-')).status, 416);
      expect(session.stats.kindCounts, {'content': 1});
      expect(originHits, 0);
    });

    test('a failing read cuts that response, the session survives', () async {
      doc = List<int>.generate(1500 * 1024, (i) => i % 251);
      final broken = await registered(contentSource());
      failOnRead = 2;
      var delivered = -1;
      try {
        delivered = (await _get(broken)).body.length;
      } on Exception {
        // the connection was cut before the response finished
      }
      expect(delivered, lessThan(doc.length));
      doc = _body;
      failOnRead = null;
      final next = await registered(contentSource());
      expect((await _get(next)).body, _body);
    });

    test('every resolver kind registers, never unsupported', () async {
      final cache = File(p.join(tmp.path, 'g.mp3'));
      final sources = <IndexedAudioSource>[
        _resolved(Uri.file(p.join(tmp.path, 'x.flac'))),
        contentSource(),
        ResolvedPlaybackSource.directStream(
          songId: 's',
          uri: originUri(),
          metadata: _meta,
        ).asAudioSource(),
        LockCachingAudioSource(originUri(), cacheFile: cache),
        LockCacheFollowerSource(
          LockCachingAudioSource(originUri(), cacheFile: cache),
        ),
      ];
      for (final source in sources) {
        expect(
          await session.registerQueueSource(source),
          isA<CastSourceRegistered>(),
        );
      }
    });
  });

  test('a lost session stops serving a range at once', () async {
    final file = File(p.join(tmp.path, 'a.mp3'))..writeAsBytesSync(_body);
    final url = await registered(AudioSource.uri(Uri.file(file.path)));
    final reply = await _get(url, range: 'bytes=0-99');
    expect(reply.body.length, 100);
    await session.close(CastMediaSessionEnd.sessionLost);
    expect(await session.ended, CastMediaSessionEnd.sessionLost);
    await expectLater(_get(url), throwsA(isA<SocketException>()));
  });

  test(
    'the diagnostics registration returns urls, unsupported and art',
    () async {
      final song = File(p.join(tmp.path, 's.mp3'))..writeAsBytesSync(_body);
      final art = File(p.join(tmp.path, 'a.jpg'))..writeAsBytesSync([1, 2, 3]);
      final result = await registerCastProxyQueue(
        session,
        current: AudioSource.uri(Uri.file(song.path)),
        next: AudioSource.uri(Uri.parse('http://x.test/live.m3u8')),
        currentItem: MediaItem(
          id: 's',
          title: 't',
          extras: {'artCacheFile': art.path},
        ),
      );
      expect(result['next'], {'unsupported': 'adaptive stream'});
      final current = (result['current']! as Map)['url']! as String;
      expect((await _get(Uri.parse(current))).body, _body);
      final artReply = await _get(Uri.parse(result['artUrl']! as String));
      expect(artReply.body, [1, 2, 3]);
      expect(artReply.headers['content-type'], 'image/jpeg');

      final missing = await registerCastProxyQueue(
        session,
        current: AudioSource.uri(Uri.file(song.path)),
        currentItem: const MediaItem(
          id: 's',
          title: 't',
          extras: {'artCacheFile': '/nonexistent/a.jpg'},
        ),
      );
      expect(missing['artUrl'], isNull);
      expect(missing['next'], isNull);
    },
  );
}
