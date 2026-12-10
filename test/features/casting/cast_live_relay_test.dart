import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';

typedef _Reply = ({int status, Map<String, String> headers, List<int> body});

Future<_Reply> _get(Uri url, {Map<String, String> headers = const {}}) async {
  final client = HttpClient()..autoUncompress = false;
  try {
    final request = await client.getUrl(url)
      ..followRedirects = false;
    headers.forEach(request.headers.set);
    final response = await request.close();
    final body = <int>[];
    await response.forEach(body.addAll);
    final seen = <String, String>{};
    response.headers.forEach((n, v) => seen[n] = v.join(','));
    return (status: response.statusCode, headers: seen, body: body);
  } finally {
    client.close(force: true);
  }
}

List<int> _block(String text) {
  final bytes = utf8.encode(text);
  final len = (bytes.length + 15) ~/ 16;
  return [len, ...bytes, ...List.filled(len * 16 - bytes.length, 0)];
}

void main() {
  late CastMediaSession session;
  late HttpServer origin;
  final requests = <HttpRequest>[];
  Future<void> Function(HttpRequest r)? handler;
  Uri? liveUrl;

  final audio = List<int>.generate(48, (i) => 1 + i);
  final wire = <int>[
    ...audio.sublist(0, 16),
    ..._block("StreamTitle='First';"),
    ...audio.sublist(16, 32),
    ..._block("StreamTitle='Second';"),
    ...audio.sublist(32),
  ];

  Uri originUri([String path = '/live']) =>
      Uri.parse('http://user:pass@127.0.0.1:${origin.port}$path?token=sekrit');

  setUp(() async {
    requests.clear();
    handler = null;
    final listener = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(listener.close);
    session = await CastMediaServer.openSession(
      renderer: InternetAddress.loopbackIPv4,
      rendererPort: listener.port,
    );
    addTearDown(session.close);
    origin = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => origin.close(force: true));
    origin.listen((r) async {
      requests.add(r);
      final h = handler;
      if (h != null) return await h(r);
      final res = r.response;
      res.headers
        ..set('content-type', 'audio/mpeg')
        ..set('icy-metaint', '16');
      res.add(wire.sublist(0, 20));
      await res.flush();
      res.add(wire.sublist(20));
      await res.close();
    });
  });

  test('probeLiveType returns the origin type and cuts the upstream', () async {
    handler = (r) async {
      r.response.headers.set('content-type', 'application/ogg');
      r.response.add(List.filled(8, 1));
      await r.response.flush();
      // Never finishes: the probe must not wait for the body.
    };
    expect(await session.probeLiveType(originUri()), 'application/ogg');
    expect(requests.single.headers.value('icy-metadata'), '1');
  });

  /// A raw origin: [onRequest] gets each accepted socket once the request
  /// head arrived; [closed] completes when the client side of any socket ends.
  Future<({Uri uri, Future<void> closed})> rawOrigin(
    void Function(Socket s) onRequest,
  ) async {
    final server = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(server.close);
    final closed = Completer<void>();
    server.listen((s) {
      var answered = false;
      s.listen(
        (_) {
          if (answered) return;
          answered = true;
          onRequest(s);
        },
        onDone: () {
          if (!closed.isCompleted) closed.complete();
          s.destroy();
        },
        onError: (_) {},
      );
    });
    return (
      uri: Uri.parse('http://127.0.0.1:${server.port}/live'),
      closed: closed.future,
    );
  }

  test(
    'probeLiveType closes the upstream connection after the headers',
    () async {
      final o = await rawOrigin(
        (s) => s.write(
          'HTTP/1.1 200 OK\r\ncontent-type: audio/ogg\r\n'
          'transfer-encoding: chunked\r\n\r\n4\r\nabcd\r\n',
        ),
      );
      expect(await session.probeLiveType(o.uri), 'audio/ogg');
      // The body never ends, so only a cut by the probe can close the socket.
      await o.closed.timeout(const Duration(seconds: 3));
    },
  );

  test('probeLiveType gives up on an origin that never answers', () async {
    final o = await rawOrigin((_) {});
    final clock = Stopwatch()..start();
    expect(await session.probeLiveType(o.uri), '');
    expect(
      clock.elapsed,
      lessThan(const Duration(seconds: 8)),
      reason: 'the probe has its own 5 s limit, not the 15 s header one',
    );
  });

  test('probeLiveType of a playlist type returns empty', () async {
    handler = (r) async {
      r.response.headers.set('content-type', 'audio/x-scpls');
      await r.response.close();
    };
    expect(await session.probeLiveType(originUri()), '');
  });

  test(
    'renderer Range gets 200 full stream, ICY stripped, titles reported',
    () async {
      final titles = <String>[];
      final url = session.registerLiveUpstream(
        originUri(),
        onIcyTitle: titles.add,
      );
      final r = await _get(url, headers: {'range': 'bytes=1000-'});
      expect(r.status, 200);
      expect(r.body, audio);
      expect(r.headers['content-type'], 'audio/mpeg');
      expect(r.headers.containsKey('content-length'), isFalse);
      expect(r.headers['transfer-encoding'], 'chunked');
      expect(requests.single.headers.value('range'), isNull);
      expect(requests.single.headers.value('icy-metadata'), '1');
      expect(titles, ['First', 'Second']);
      expect(session.stats.kindCounts['live'], 1);
    },
  );

  test('a live entry sends the DLNA headers it was given', () async {
    const features =
        'DLNA.ORG_OP=00;DLNA.ORG_FLAGS=01700000000000000000000000000000';
    final url = session.registerLiveUpstream(originUri());
    session.setDlnaFeatures(url, features);
    final r = await _get(url);
    expect(r.headers['transfermode.dlna.org'], 'Streaming');
    expect(r.headers['contentfeatures.dlna.org'], features);
  });

  test('upstream credentials never reach the url, stats or json', () async {
    final url = session.registerLiveUpstream(originUri());
    await _get(url);
    final text =
        '$url ${session.stats.kindCounts} ${session.stats.upstreamRequests}';
    for (final secret in ['sekrit', 'user', 'pass', '${origin.port}']) {
      expect(text.contains(secret), isFalse, reason: secret);
    }
  });

  test(
    'content type follows the upstream; no metaint passes bytes through',
    () async {
      handler = (r) async {
        r.response.headers.set('content-type', 'audio/aacp');
        r.response.add(audio);
        await r.response.close();
      };
      final r = await _get(session.registerLiveUpstream(originUri()));
      expect(r.status, 200);
      expect(r.headers['content-type'], 'audio/aacp');
      expect(r.body, audio);
    },
  );

  for (final type in [
    'application/vnd.apple.mpegurl',
    'application/x-mpegURL',
    'audio/mpegurl',
    'audio/x-mpegurl',
    'audio/x-scpls',
  ]) {
    test('$type -> 502 and counted', () async {
      handler = (r) async {
        r.response.headers.set('content-type', type);
        r.response.write('#EXTM3U');
        await r.response.close();
      };
      final r = await _get(session.registerLiveUpstream(originUri()));
      expect(r.status, 502);
      expect(session.stats.upstreamFailures, 1);
    });
  }

  test('upstream 500 -> 502 and counted', () async {
    handler = (r) async {
      r.response.statusCode = 500;
      await r.response.close();
    };
    final r = await _get(session.registerLiveUpstream(originUri()));
    expect(r.status, 502);
    expect(session.stats.upstreamFailures, 1);
  });

  test('renderer disconnect cancels the upstream', () async {
    final gone = Completer<void>();
    handler = (r) async {
      // HttpResponse.done does not see a hang-up; the raw socket does.
      final socket = await r.response.detachSocket();
      socket.done.ignore();
      socket.listen(
        (_) {},
        // A reset can fire onError and then onDone.
        onDone: () {
          if (!gone.isCompleted) gone.complete();
        },
        onError: (Object _) {
          if (!gone.isCompleted) gone.complete();
        },
      );
      while (!gone.isCompleted) {
        try {
          socket.add(audio);
          await socket.flush();
        } on Object {
          if (!gone.isCompleted) gone.complete();
        }
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    };
    final url = session.registerLiveUpstream(originUri());
    final socket = await Socket.connect(url.host, url.port);
    final first = Completer<void>();
    socket.listen((_) {
      if (!first.isCompleted) first.complete();
    });
    socket.write('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
    await first.future.timeout(const Duration(seconds: 3));
    socket.destroy();
    await gone.future.timeout(const Duration(seconds: 3));
  });

  Future<Socket> startStalledIcy(Completer<void> upstreamClosed) async {
    handler = (r) async {
      final res = r.response;
      res.headers
        ..set('content-type', 'audio/mpeg')
        ..set('icy-metaint', '100000')
        ..chunkedTransferEncoding = false;
      final s = await res.detachSocket();
      s.add(List.filled(5, 1));
      await s.flush();
      s.listen((_) {}, onDone: upstreamClosed.complete, onError: (_) {});
    };
    final url = liveUrl = session.registerLiveUpstream(originUri());
    final socket = await Socket.connect(url.host, url.port);
    final first = Completer<void>();
    socket.listen((_) {
      if (!first.isCompleted) first.complete();
    });
    socket.write('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
    await first.future.timeout(const Duration(seconds: 3));
    return socket;
  }

  test(
    'stalled ICY upstream is cut promptly when the renderer leaves',
    () async {
      final closed = Completer<void>();
      final socket = await startStalledIcy(closed);
      socket.destroy();
      await closed.future.timeout(const Duration(seconds: 1));
      await session.close();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    },
  );

  test(
    'unregister cuts an in-flight live relay (upstream sees close)',
    () async {
      final closed = Completer<void>();
      await startStalledIcy(closed);
      session.unregister(liveUrl!);
      await closed.future.timeout(const Duration(seconds: 1));
    },
  );

  test('unregister in the detach gap still cuts the live relay', () async {
    final closed = Completer<void>();
    handler = (r) async {
      final res = r.response;
      res.headers
        ..set('content-type', 'audio/mpeg')
        ..set('icy-metaint', '100000')
        ..chunkedTransferEncoding = false;
      final s = await res.detachSocket();
      s.done.ignore();
      s.listen((_) {}, onDone: closed.complete, onError: (_) {});
      try {
        s.add(List.filled(5, 1));
        await s.flush();
      } on Object {
        if (!closed.isCompleted) closed.complete();
      }
    };
    final url = session.registerLiveUpstream(originUri());
    session.debugAfterDetach = () async => session.unregister(url);
    final socket = await Socket.connect(url.host, url.port);
    final end = Completer<void>();
    socket.listen(
      (_) {},
      // A reset can fire onError and then onDone.
      onDone: () {
        if (!end.isCompleted) end.complete();
      },
      onError: (Object _) {
        if (!end.isCompleted) end.complete();
      },
    );
    socket.write('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
    await end.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    // The upstream either was never opened or sees the abort.
    if (requests.isNotEmpty) {
      await closed.future.timeout(const Duration(seconds: 2));
    }
  });

  test('close() cuts an in-flight live relay', () async {
    final closed = Completer<void>();
    await startStalledIcy(closed);
    await session.close();
    await closed.future.timeout(const Duration(seconds: 1));
  });

  test('live responses carry no accept-ranges, GET or HEAD', () async {
    final url = session.registerLiveUpstream(originUri());
    final get = await _get(url);
    expect(get.headers.containsKey('accept-ranges'), isFalse);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final head = await (await client.headUrl(url)).close();
    expect(head.headers.value('accept-ranges'), isNull);
    expect(head.statusCode, 200);
  });

  test('an onIcyTitle that throws does not kill the stream', () async {
    final url = session.registerLiveUpstream(
      originUri(),
      onIcyTitle: (_) => throw StateError('boom'),
    );
    final r = await _get(url);
    expect(r.body, audio);
  });

  test('non-http scheme is refused', () {
    expect(
      () => session.registerLiveUpstream(Uri.parse('rtsp://x/y')),
      throwsArgumentError,
    );
  });
}
