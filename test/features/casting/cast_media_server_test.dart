// ignore_for_file: experimental_member_use, the server serves StreamAudioSource.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:navis/src/utils/lan_http.dart';
import 'package:path/path.dart' as p;

final _body = List<int>.generate(10000, (i) => i % 251);

typedef _Reply = ({int status, Map<String, String> headers, List<int> body});

/// A plain client: no cookies, no redirects, no decompression.
Future<_Reply> _request(
  Uri url, {
  String method = 'GET',
  Map<String, String> headers = const {},
}) async {
  final client = HttpClient()..autoUncompress = false;
  try {
    final request = await client.openUrl(method, url)
      ..followRedirects = false;
    headers.forEach(request.headers.set);
    final response = await request.close();
    final body = <int>[];
    await response.forEach(body.addAll);
    final seen = <String, String>{};
    response.headers.forEach((name, values) {
      if (name != 'date') seen[name] = values.join(',');
    });
    return (status: response.statusCode, headers: seen, body: body);
  } finally {
    client.close(force: true);
  }
}

class _Origin {
  new(this.server);
  final HttpServer server;
  final requests = <HttpRequest>[];
  final userAgents = <String?>[];
  final ranges = <String?>[];
  final ports = <int?>[];

  Uri get uri =>
      Uri.parse('http://127.0.0.1:${server.port}/rest/stream?u=a&t=secret&s=x');

  /// Answers with [_body], honouring ranges unless [honourRange] is false.
  static Future<_Origin> start({
    bool honourRange = true,
    bool knownLength = true,
    Map<String, String> extraHeaders = const {},
    Future<void> Function(HttpRequest request)? custom,
  }) async {
    final origin = _Origin(await HttpServer.bind('127.0.0.1', 0));
    origin.server.listen((request) async {
      origin.requests.add(request);
      origin.userAgents.add(request.headers.value('user-agent'));
      final range = request.headers.value('range');
      origin.ranges.add(range);
      origin.ports.add(request.connectionInfo?.remotePort);
      if (custom != null) return await custom(request);
      final response = request.response;
      extraHeaders.forEach(response.headers.set);
      var start = 0;
      var end = _body.length;
      if (honourRange && range != null) {
        final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
        start = int.parse(m[1]!);
        if (m[2]!.isNotEmpty) end = int.parse(m[2]!) + 1;
        if (start >= _body.length) {
          response.statusCode = 416;
          await response.close();
          return;
        }
        response
          ..statusCode = 206
          ..headers.set(
            'content-range',
            'bytes $start-${end - 1}/${_body.length}',
          );
      }
      response.headers.set('accept-ranges', honourRange ? 'bytes' : 'none');
      if (knownLength) response.contentLength = end - start;
      response.add(_body.sublist(start, end));
      await response.close();
    });
    return origin;
  }

  Future<void> close() => server.close(force: true);
}

void main() {
  late Directory tmp;
  late CastMediaSession session;
  final origins = <_Origin>[];

  Future<CastMediaSession> open({
    int maxConnections = 8,
    Duration headerTimeout = const Duration(seconds: 10),
  }) async {
    // Any listening port will do as the renderer.
    final listener = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(listener.close);
    session = await CastMediaServer.openSession(
      renderer: InternetAddress.loopbackIPv4,
      rendererPort: listener.port,
      maxConnections: maxConnections,
      headerTimeout: headerTimeout,
    );
    addTearDown(session.close);
    return session;
  }

  Future<_Origin> origin({
    bool honourRange = true,
    bool knownLength = true,
    Map<String, String> extraHeaders = const {},
    Future<void> Function(HttpRequest request)? custom,
  }) async {
    final o = await _Origin.start(
      honourRange: honourRange,
      knownLength: knownLength,
      extraHeaders: extraHeaders,
      custom: custom,
    );
    origins.add(o);
    return o;
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('cast_server_test');
  });

  tearDown(() async {
    for (final o in origins) {
      await o.close();
    }
    origins.clear();
    await tmp.delete(recursive: true);
  });

  File mediaFile() => File(p.join(tmp.path, 'a.flac'))..writeAsBytesSync(_body);

  group('file entries', () {
    test('a Range request is a 206 with exact bytes', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      expect(url.path, endsWith('.flac'));
      final r = await _request(url, headers: {'range': 'bytes=100-199'});
      expect(r.status, 206);
      expect(r.body, _body.sublist(100, 200));
      expect(r.headers['content-range'], 'bytes 100-199/${_body.length}');
      expect(r.headers['content-type'], 'audio/flac');
      expect(r.headers['accept-ranges'], 'bytes');
    });

    test('open-ended ranges and whole-file requests', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      final tail = await _request(url, headers: {'range': 'bytes=9990-'});
      expect(tail.status, 206);
      expect(tail.body, _body.sublist(9990));
      final whole = await _request(url);
      expect(whole.status, 200);
      expect(whole.body, _body);
      expect(whole.headers.containsKey('content-range'), isFalse);
    });

    test('a range past the end is a 416', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      final r = await _request(url, headers: {'range': 'bytes=10000-'});
      expect(r.status, 416);
      expect(r.headers['content-range'], 'bytes */${_body.length}');
      expect(r.body, isEmpty);
      final huge = await _request(
        url,
        headers: {'range': 'bytes=99999999999999999999999-'},
      );
      expect(huge.status, 416);
    });

    test('a suffix range is a 206 of the tail', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      final r = await _request(url, headers: {'range': 'bytes=-100'});
      expect(r.status, 206);
      expect(r.body, _body.sublist(_body.length - 100));
      expect(
        r.headers['content-range'],
        'bytes ${_body.length - 100}-${_body.length - 1}/${_body.length}',
      );
      final more = await _request(url, headers: {'range': 'bytes=-99999'});
      expect(more.status, 206);
      expect(more.body, _body);
      expect((await _request(url, headers: {'range': 'bytes=-0'})).status, 416);
    });

    test('a Range header with trailing junk is not a range', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      for (final range in [
        'bytes=-5,10-20',
        'bytes=-5-',
        'bytes=-5x',
        'bytes=5-9223372036854775807x',
      ]) {
        final r = await _request(url, headers: {'range': range});
        expect(r.status, 200, reason: range);
        expect(r.body, _body, reason: range);
        expect(r.headers.containsKey('content-range'), isFalse, reason: range);
      }
    });

    test(
      'an end past the file (even past int64) is clamped, not a 416',
      () async {
        await open();
        final url = session.registerFile(mediaFile(), format: 'flac');
        for (final end in ['9223372036854775807', '99999999999999999999999']) {
          final r = await _request(url, headers: {'range': 'bytes=5-$end'});
          expect(r.status, 206, reason: end);
          expect(r.body, _body.sublist(5), reason: end);
        }
      },
    );

    test('HEAD answers the headers and no body', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      final r = await _request(url, method: 'HEAD');
      expect(r.status, 200);
      expect(r.headers['content-length'], '${_body.length}');
      expect(r.body, isEmpty);
      final ranged = await _request(
        url,
        method: 'HEAD',
        headers: {'range': 'bytes=0-9'},
      );
      expect(ranged.status, 206);
      expect(ranged.headers['content-length'], '10');
      expect(ranged.body, isEmpty);
    });

    // Each HEAD holds a connection slot until it is served; a leaked slot
    // shows as drops once maxConnections (8) HEADs have gone by.
    test('60 HEADs in a row never leak a connection slot', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      for (var i = 0; i < 60; i++) {
        final r = await _request(
          url,
          method: 'HEAD',
        ).timeout(const Duration(seconds: 3));
        expect(r.status, 200, reason: 'HEAD $i');
        expect(r.body, isEmpty);
      }
    });

    test('60 ranged HEADs in a row never leak a connection slot', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      for (var i = 0; i < 60; i++) {
        final r = await _request(
          url,
          method: 'HEAD',
          headers: {'range': 'bytes=0-9'},
        ).timeout(const Duration(seconds: 3));
        expect(r.status, 206, reason: 'HEAD $i');
        expect(r.body, isEmpty);
      }
    });

    test('60 suffix-range HEADs in a row never leak a slot', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      for (var i = 0; i < 60; i++) {
        final r = await _request(
          url,
          method: 'HEAD',
          headers: {'range': 'bytes=-10'},
        ).timeout(const Duration(seconds: 3));
        expect(r.status, 206, reason: 'HEAD $i');
        expect(r.headers['content-length'], '10');
      }
    });

    test('GETs aborted mid-stream never leak a connection slot', () async {
      await open();
      final big = File(p.join(tmp.path, 'big.flac'))
        ..writeAsBytesSync(List<int>.filled(4 << 20, 7));
      final url = session.registerFile(big, format: 'flac');
      for (var i = 0; i < 20; i++) {
        final socket = await Socket.connect(url.host, url.port);
        socket.write('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
        await socket.first.timeout(const Duration(seconds: 3));
        socket.destroy();
      }
      for (var i = 0; i < 60; i++) {
        final r = await _request(
          url,
          headers: {'range': 'bytes=0-9'},
        ).timeout(const Duration(seconds: 3));
        expect(r.status, 206, reason: 'GET $i');
      }
    });

    test('a HEAD and a GET on one entry both answer', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      final both = await Future.wait([
        _request(url, method: 'HEAD'),
        _request(url),
      ]);
      expect(both[0].status, 200);
      expect(both[0].body, isEmpty);
      expect(both[1].status, 200);
      expect(both[1].body, _body);
    });

    test('close() while a HEAD is in flight completes', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      session.debugAfterDetach = () =>
          Future<void>.delayed(const Duration(milliseconds: 100));
      final head = _request(url, method: 'HEAD').then((_) {}, onError: (_) {});
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await session.close().timeout(const Duration(seconds: 3));
      await head.timeout(const Duration(seconds: 3));
    });

    test('two concurrent ranges on one entry', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      final both = await Future.wait([
        _request(url, headers: {'range': 'bytes=0-4999'}),
        _request(url, headers: {'range': 'bytes=5000-'}),
      ]);
      expect([...both[0].body, ...both[1].body], _body);
    });

    test('the file is opened per request, so it can be deleted', () async {
      await open();
      final file = mediaFile();
      final url = session.registerFile(file, format: 'flac');
      expect((await _request(url)).status, 200);
      await file.delete();
      expect((await _request(url)).status, 502);
    });

    test('art is served under the art path with its own type', () async {
      await open();
      final art = File(p.join(tmp.path, 'c.jpg'))..writeAsBytesSync([1, 2, 3]);
      final url = session.registerArt(art);
      expect(url.pathSegments[2], 'art');
      final r = await _request(url);
      expect(r.body, [1, 2, 3]);
      expect(r.headers['content-type'], 'image/jpeg');
    });
  });

  group('StreamAudioSource entries', () {
    test('an unattached LockCachingAudioSource serves ranges from its origin '
        'with the app user agent', () async {
      final o = await origin();
      await open();
      final source = LockCachingAudioSource(
        o.uri,
        cacheFile: File(p.join(tmp.path, 'cache.mp3')),
        userAgent: AppConstants.userAgent,
      );
      addTearDown(source.close);
      final url = session.registerSource(source, format: 'mp3');
      final r = await _request(url, headers: {'range': 'bytes=300-399'});
      expect(r.status, 206);
      expect(r.body, _body.sublist(300, 400));
      expect(o.userAgents, isNotEmpty);
      expect(o.userAgents.toSet(), {AppConstants.userAgent});
    });

    test('an unknown length is chunked', () async {
      await open();
      final source = _FakeSource(
        (start, end) async => StreamAudioResponse(
          sourceLength: null,
          contentLength: null,
          offset: null,
          stream: Stream.fromIterable([
            _body.sublist(0, 10),
            _body.sublist(10, 20),
          ]),
          contentType: 'application/x-evil\r\nSet-Cookie: x=1',
        ),
      );
      final url = session.registerSource(source, format: 'mp3');
      final r = await _request(url);
      expect(r.status, 200);
      expect(r.body, _body.sublist(0, 20));
      expect(r.headers['transfer-encoding'], 'chunked');
      // The type comes from the registration, never from the source.
      expect(r.headers['content-type'], 'audio/mpeg');
      expect(r.headers.containsKey('set-cookie'), isFalse);
    });

    test(
      'an HTTP/1.0 client gets an unknown length without chunking',
      () async {
        await open();
        final source = _FakeSource(
          (start, end) async => StreamAudioResponse(
            sourceLength: null,
            contentLength: null,
            offset: null,
            stream: Stream.value([65, 66, 67]),
            contentType: 'audio/mpeg',
          ),
        );
        final url = session.registerSource(source, format: 'mp3');
        final socket = await Socket.connect(url.host, url.port);
        socket.write('GET ${url.path} HTTP/1.0\r\n\r\n');
        final wire = latin1.decode(
          await socket.fold<List<int>>([], (all, c) => all..addAll(c)),
        );
        expect(wire, startsWith('HTTP/1.1 200'));
        expect(wire, isNot(contains('transfer-encoding')));
        expect(wire, endsWith('\r\n\r\nABC'));
      },
    );

    test('HEAD cancels the source stream at once', () async {
      await open();
      final cancelled = Completer<void>();
      final source = _FakeSource(
        (start, end) async => StreamAudioResponse(
          sourceLength: 100,
          contentLength: 100,
          offset: null,
          stream: StreamController<List<int>>(onCancel: cancelled.complete)
              .stream,
          contentType: 'audio/mpeg',
        ),
      );
      final url = session.registerSource(source, format: 'mp3');
      final r = await _request(url, method: 'HEAD');
      expect(r.status, 200);
      expect(r.headers['content-length'], '100');
      await cancelled.future.timeout(const Duration(seconds: 2));
    });

    test('a source whose cancel throws never keeps the slot', () async {
      await open();
      final source = _FakeSource(
        (start, end) async => StreamAudioResponse(
          sourceLength: 100,
          contentLength: 100,
          offset: null,
          stream: StreamController<List<int>>(
            onCancel: () => throw StateError('boom'),
          ).stream,
          contentType: 'audio/mpeg',
        ),
      );
      final url = session.registerSource(source, format: 'mp3');
      for (var i = 0; i < 12; i++) {
        final r = await _request(
          url,
          method: 'HEAD',
        ).timeout(const Duration(seconds: 3));
        expect(r.status, 200, reason: 'HEAD $i');
      }
    });

    test('a renderer hang-up completes requestCancellation', () async {
      await open();
      final seen = Completer<void>();
      final source = _FakeSource((start, end) async {
        unawaited(StreamAudioSource.requestCancellation!.then(seen.complete));
        return StreamAudioResponse(
          sourceLength: 100,
          contentLength: 100,
          offset: null,
          stream: StreamController<List<int>>().stream,
          contentType: 'audio/mpeg',
        );
      });
      final url = session.registerSource(source, format: 'mp3');
      final socket = await Socket.connect(url.host, url.port);
      socket.write('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      socket.destroy();
      await seen.future.timeout(const Duration(seconds: 2));
    });

    test('an entry stays bound to its source until unregister', () async {
      await open();
      final a = _FakeSource((s, e) async => _whole([1, 2, 3]));
      final b = _FakeSource((s, e) async => _whole([4, 5, 6]));
      final urlA = session.registerSource(a, format: 'mp3');
      final urlB = session.registerSource(b, format: 'mp3');
      expect(urlA, isNot(urlB));
      expect((await _request(urlA)).body, [1, 2, 3]);
      expect((await _request(urlB)).body, [4, 5, 6]);
      expect((await _request(urlA)).body, [1, 2, 3]);
      session.unregister(urlA);
      expect((await _request(urlA)).status, 404);
      expect((await _request(urlB)).body, [4, 5, 6]);
    });

    test('servedBytes counts body bytes per entry; a new registration starts '
        'at 0; null after unregister and for foreign tokens', () async {
      await open();
      final source = _FakeSource((s, e) async => _whole([1, 2, 3]));
      final a = session.registerSource(source, format: 'mp3');
      final b = session.registerSource(source, format: 'mp3');
      expect(session.servedBytes(a), 0);
      await _request(a);
      expect(session.servedBytes(a), 3);
      await _request(a);
      expect(session.servedBytes(a), 6);
      expect(session.servedBytes(b), 0, reason: 'per entry, not per source');
      final foreign = a.replace(
        pathSegments: [...a.pathSegments]..[1] = 'not-the-token',
      );
      expect(session.servedBytes(foreign), isNull);
      expect(session.servedBytes(Uri.parse('http://lan/')), isNull);
      session.unregister(a);
      expect(session.servedBytes(a), isNull);
      expect(session.servedBytes(b), 0);
      await session.close();
      expect(session.servedBytes(b), isNull);
    });
  });

  group('DLNA response headers', () {
    const features =
        'DLNA.ORG_PN=FLAC;DLNA.ORG_OP=01;'
        'DLNA.ORG_FLAGS=01700000000000000000000000000000';

    void expectDlna(_Reply r, String expected, {String? reason}) {
      expect(r.headers['transfermode.dlna.org'], 'Streaming', reason: reason);
      expect(r.headers['contentfeatures.dlna.org'], expected, reason: reason);
    }

    test('a file entry sends them on GET, HEAD and a 206', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      session.setDlnaFeatures(url, features);
      expectDlna(await _request(url), features);
      expectDlna(await _request(url, method: 'HEAD'), features);
      final part = await _request(url, headers: {'range': 'bytes=5-9'});
      expect(part.status, 206);
      expectDlna(part, features);
      final headPart = await _request(
        url,
        method: 'HEAD',
        headers: {'range': 'bytes=5-9'},
      );
      expect(headPart.status, 206);
      expectDlna(headPart, features);
    });

    test('a source entry sends them', () async {
      await open();
      final source = _FakeSource(
        (start, end) async => StreamAudioResponse(
          sourceLength: 10,
          contentLength: 10,
          offset: null,
          stream: Stream.value(_body.sublist(0, 10)),
          contentType: 'audio/wav',
        ),
      );
      final url = session.registerSource(source, format: 'wav');
      session.setDlnaFeatures(url, features);
      expectDlna(await _request(url), features);
      expectDlna(await _request(url, method: 'HEAD'), features);
    });

    test('an upstream entry sends them', () async {
      final o = await origin();
      await open();
      final url = session.registerUpstream(o.uri, format: 'flac');
      session.setDlnaFeatures(url, features);
      expectDlna(await _request(url), features);
      expectDlna(
        await _request(url, headers: {'range': 'bytes=0-9'}),
        features,
      );
    });

    test(
      'an entry nobody described sends none (art, plain protocolInfo)',
      () async {
        await open();
        final url = session.registerFile(mediaFile(), format: 'flac');
        final art = session.registerArt(mediaFile());
        for (final u in [url, art]) {
          final r = await _request(u);
          expect(r.headers.containsKey('transfermode.dlna.org'), isFalse);
          expect(r.headers.containsKey('contentfeatures.dlna.org'), isFalse);
        }
        session.setDlnaFeatures(url, features);
        session.setDlnaFeatures(url, null);
        expect(
          (await _request(url)).headers.containsKey('contentfeatures.dlna.org'),
          isFalse,
        );
      },
    );

    test('a non-ranged response downgrades OP=01 to OP=00', () async {
      final o = await origin(honourRange: false);
      await open();
      final url = session.registerUpstream(o.uri, format: 'flac');
      session.setDlnaFeatures(url, features);
      final r = await _request(url, headers: {'range': 'bytes=2-5'});
      expect(r.status, 200);
      expect(r.headers.containsKey('accept-ranges'), isFalse);
      expectDlna(r, features.replaceFirst('OP=01', 'OP=00'));
    });

    test('404, 416 and 502 answers carry no DLNA headers', () async {
      final o = await origin(
        custom: (request) async {
          await (request.response..statusCode = 500).close();
        },
      );
      await open();
      final file = mediaFile();
      final fileUrl = session.registerFile(file, format: 'flac');
      session.setDlnaFeatures(fileUrl, features);
      final gone = session.registerFile(mediaFile(), format: 'flac');
      session.setDlnaFeatures(gone, features);
      session.unregister(gone);
      final bad = session.registerUpstream(o.uri, format: 'flac');
      session.setDlnaFeatures(bad, features);
      final replies = [
        (await _request(gone), 404),
        (await _request(fileUrl, headers: {'range': 'bytes=10000-'}), 416),
        (await _request(bad), 502),
      ];
      for (final (r, status) in replies) {
        expect(r.status, status);
        expect(r.headers.containsKey('transfermode.dlna.org'), isFalse);
        expect(r.headers.containsKey('contentfeatures.dlna.org'), isFalse);
      }
    });

    test('a foreign or unregistered url is ignored', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      session.unregister(url);
      session.setDlnaFeatures(url, features); // must not throw
      session.setDlnaFeatures(Uri.parse('http://x/y/z'), features);
    });
  });

  group('upstream entries', () {
    test('a Range is relayed as a 206', () async {
      final o = await origin();
      await open();
      final url = session.registerUpstream(o.uri, format: 'mp3');
      final r = await _request(url, headers: {'range': 'bytes=10-19'});
      expect(r.status, 206);
      expect(r.body, _body.sublist(10, 20));
      expect(r.headers['content-range'], 'bytes 10-19/${_body.length}');
      expect(o.ranges.single, 'bytes=10-19');
      expect(o.userAgents.single, AppConstants.userAgent);
    });

    test('a suffix range probes with bytes=0-0 and serves the tail', () async {
      final o = await origin();
      await open();
      final url = session.registerUpstream(o.uri, format: 'mp3');
      final r = await _request(url, headers: {'range': 'bytes=-100'});
      expect(o.ranges, ['bytes=0-0', 'bytes=${_body.length - 100}-']);
      expect(r.status, 206);
      expect(r.body, _body.sublist(_body.length - 100));
      expect(
        r.headers['content-range'],
        'bytes ${_body.length - 100}-${_body.length - 1}/${_body.length}',
      );
    });

    test('an origin without range support answers 200 whole', () async {
      final o = await origin(honourRange: false);
      await open();
      final url = session.registerUpstream(o.uri, format: 'mp3');
      final r = await _request(url, headers: {'range': 'bytes=10-19'});
      expect(r.status, 200);
      expect(r.body, _body);
      expect(r.headers.containsKey('content-range'), isFalse);
      expect(r.headers.containsKey('accept-ranges'), isFalse);
    });

    test('an origin without a length is chunked', () async {
      final o = await origin(
        knownLength: false,
        custom: (request) async {
          final response = request.response..contentLength = -1;
          response.add(_body.sublist(0, 500));
          await response.flush();
          response.add(_body.sublist(500, 1000));
          await response.close();
        },
      );
      await open();
      final url = session.registerUpstream(o.uri, format: 'mp3');
      final r = await _request(url);
      expect(r.status, 200);
      expect(r.body, _body.sublist(0, 1000));
      expect(r.headers['transfer-encoding'], 'chunked');
    });

    test(
      'an origin shorter than its declared length delivers every real '
      'byte before the renderer connection ends (S7a, estimated length)',
      () async {
        const real = 3000;
        final raw = await ServerSocket.bind('127.0.0.1', 0);
        addTearDown(raw.close);
        raw.listen((socket) async {
          socket.listen((_) {});
          socket.write(
            'HTTP/1.1 200 OK\r\ncontent-type: audio/mpeg\r\n'
            'content-length: ${real + 1000}\r\n\r\n',
          );
          socket.add(_body.sublist(0, real));
          await socket.flush();
          socket.destroy();
        });
        await open();
        final url = session.registerUpstream(
          Uri.parse('http://127.0.0.1:${raw.port}/rest/stream?format=mp3'),
          format: 'mp3',
        );
        final client = HttpClient();
        addTearDown(() => client.close(force: true));
        final response = await (await client.getUrl(url)).close();
        expect(response.headers.value('content-length'), '${real + 1000}');
        final got = <int>[];
        final done = Completer<void>();
        response.listen(
          got.addAll,
          onError: (Object _) => done.complete(),
          onDone: done.complete,
          cancelOnError: true,
        );
        await done.future.timeout(const Duration(seconds: 10));
        expect(got, _body.sublist(0, real));
      },
    );

    test('an origin 416 is a 416', () async {
      final o = await origin();
      await open();
      final url = session.registerUpstream(o.uri, format: 'mp3');
      final r = await _request(url, headers: {'range': 'bytes=20000-'});
      expect(r.status, 416);
    });

    test('redirects are followed inside and never shown', () async {
      late _Origin target;
      target = await origin();
      final o = await origin(
        custom: (request) async {
          await (request.response
                ..statusCode = 302
                ..headers.set('location', target.uri.toString()))
              .close();
        },
      );
      await open();
      final url = session.registerUpstream(o.uri, format: 'mp3');
      final r = await _request(url);
      expect(r.status, 200);
      expect(r.body, _body);
      expect(r.headers.containsKey('location'), isFalse);
    });

    test('origin headers and the credentialed query never reach the '
        'renderer or the log', () async {
      final o = await origin(
        extraHeaders: {
          'set-cookie': 'session=abc',
          'server': 'Navidrome/0.9',
          'location': 'http://127.0.0.1/secret',
          'x-origin-secret': 'hunter2',
        },
      );
      await open();
      final url = session.registerUpstream(o.uri, format: 'mp3');
      final logged = <String>[];
      final r = await runZoned(
        () => _request(url),
        zoneSpecification: ZoneSpecification(
          print: (self, parent, zone, line) => logged.add(line),
        ),
      );
      expect(r.status, 200);
      for (final name in [
        'set-cookie',
        'server',
        'location',
        'x-origin-secret',
      ]) {
        expect(r.headers.containsKey(name), isFalse, reason: name);
      }
      expect(
        r.headers.keys.toSet().difference({
          'content-type',
          'content-length',
          'accept-ranges',
          'content-range',
          'connection',
        }),
        isEmpty,
      );
      final shown = jsonEncode([
        r.headers,
        utf8.decode(r.body, allowMalformed: true),
        logged,
      ]);
      expect(shown, isNot(contains('secret')));
      expect(shown, isNot(contains('t=')));
      expect(url.toString(), isNot(contains('secret')));
    });

    test('an origin failure is a bare 502', () async {
      final o = await origin(
        custom: (request) async {
          await (request.response
                ..statusCode = 500
                ..write('boom ${request.uri}'))
              .close();
        },
      );
      await open();
      final url = session.registerUpstream(o.uri, format: 'mp3');
      final r = await _request(url);
      expect(r.status, 502);
      expect(r.body, isEmpty);
    });

    test(
      'a bad origin Content-Range is a 502, never a negative length',
      () async {
        final o = await origin(
          custom: (request) async {
            await (request.response
                  ..statusCode = 206
                  ..headers.set('content-range', 'bytes 10-5/100')
                  ..contentLength = 0)
                .close();
          },
        );
        await open();
        final url = session.registerUpstream(o.uri, format: 'mp3');
        final r = await _request(url, headers: {'range': 'bytes=10-'});
        expect(r.status, 502);
        expect(r.body, isEmpty);
        final bad = _FakeSource(
          (s, e) async => StreamAudioResponse(
            sourceLength: 5,
            contentLength: -5,
            offset: null,
            stream: const Stream.empty(),
            contentType: 'audio/mpeg',
          ),
        );
        final viaSource = await _request(
          session.registerSource(bad, format: 'mp3'),
        );
        expect(viaSource.status, 502);
      },
    );

    test('a redirect to another scheme is refused', () async {
      final o = await origin(
        custom: (request) async {
          await (request.response
                ..statusCode = 302
                ..headers.set('location', 'ftp://127.0.0.1/a.mp3'))
              .close();
        },
      );
      await open();
      final url = session.registerUpstream(o.uri, format: 'mp3');
      expect((await _request(url)).status, 502);
    });

    test('https to http is a downgrade, nothing else is', () {
      bool ok(String from, String to) =>
          castRedirectAllowed(Uri.parse(from), Uri.parse(to));
      expect(ok('https://a/x', 'http://a/x'), isFalse);
      expect(ok('https://a/x', 'ftp://a/x'), isFalse);
      expect(ok('http://a/x', 'https://a/x'), isTrue);
      expect(ok('https://a/x', 'https://b/x'), isTrue);
      expect(ok('http://a/x', 'http://b/x'), isTrue);
    });

    test(
      'a finished upstream response leaves its connection reusable',
      () async {
        final o = await origin();
        await open();
        final url = session.registerUpstream(o.uri, format: 'mp3');
        expect((await _request(url)).body, _body);
        expect((await _request(url)).body, _body);
        expect(o.ports, hasLength(2));
        expect(o.ports[0], o.ports[1], reason: 'one origin connection');
      },
    );

    test('only http and https origins can be registered', () async {
      await open();
      expect(
        () => session.registerUpstream(
          Uri.parse('file:///etc/passwd'),
          format: 'mp3',
        ),
        throwsArgumentError,
      );
    });

    test('HEAD cancels the origin request at once', () async {
      final closed = Completer<void>();
      final o = await origin(custom: (request) => _trickle(request, closed));
      await open();
      final url = session.registerUpstream(o.uri, format: 'mp3');
      final r = await _request(url, method: 'HEAD');
      expect(r.status, 200);
      expect(r.body, isEmpty);
      await closed.future.timeout(const Duration(seconds: 3));
    });

    test('a renderer hang-up cancels the origin request', () async {
      final closed = Completer<void>();
      final o = await origin(custom: (request) => _trickle(request, closed));
      await open();
      final url = session.registerUpstream(o.uri, format: 'mp3');
      final socket = await Socket.connect(url.host, url.port);
      final first = Completer<void>();
      socket.listen((_) {
        if (!first.isCompleted) first.complete();
      });
      socket.write('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
      await first.future.timeout(const Duration(seconds: 3));
      socket.destroy();
      await closed.future.timeout(const Duration(seconds: 3));
    });
  });

  test('a hang-up before the origin answers cancels its request', () async {
    final closed = Completer<void>();
    final o = await origin(
      custom: (request) async {
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.done.ignore();
        socket.listen(
          (_) {},
          // A reset can fire onError and then onDone.
          onDone: () {
            if (!closed.isCompleted) closed.complete();
          },
          onError: (Object _) {
            if (!closed.isCompleted) closed.complete();
          },
        );
      },
    );
    await open();
    final url = session.registerUpstream(o.uri, format: 'mp3');
    final socket = await Socket.connect(url.host, url.port);
    socket.write('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(closed.isCompleted, isFalse);
    socket.destroy();
    await closed.future.timeout(const Duration(seconds: 3));
  });

  group('denials', () {
    Future<List<_Reply>> denials(Uri url) async {
      final key = url.pathSegments.last;
      final token = url.pathSegments[1];
      Uri at(String path) => url.replace(path: path);
      return [
        await _request(at('/c/wrongtoken/$key')),
        await _request(at('/c/$token/nothere.flac')),
        await _request(at('/c/$token/art/$key')),
        await _request(at('/c/$token/$key/extra')),
        await _request(at('/c/$token')),
        await _request(at('/')),
        await _request(url, method: 'POST'),
        await _request(url, method: 'DELETE'),
        await _request(url, method: 'OPTIONS'),
      ];
    }

    test('every denial is the same empty 404', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      final replies = await denials(url);
      for (final r in replies) {
        expect(r.status, 404);
        expect(r.body, isEmpty);
        expect(r.headers, replies.first.headers);
      }
      expect(replies.first.headers.keys.toSet(), {
        'content-length',
        'connection',
      });
    });

    test(
      'a wrong peer is dropped at accept, before any response or slot',
      () async {
        await open(maxConnections: 1);
        final url = session.registerFile(mediaFile(), format: 'flac');
        // The drop may already show at connect or at the first write.
        final got = <int>[];
        final end = Completer<void>();
        final held = <Socket>[];
        addTearDown(() {
          for (final s in held) {
            s.destroy();
          }
        });
        for (var i = 0; i < 4; i++) {
          try {
            final wrong = await Socket.connect(
              url.host,
              url.port,
              sourceAddress: InternetAddress('127.0.0.2'),
            );
            held.add(wrong);
            wrong.done.ignore();
            wrong.listen(
              got.addAll,
              onDone: () {
                if (!end.isCompleted) end.complete();
              },
              onError: (Object _) {
                if (!end.isCompleted) end.complete();
              },
            );
            wrong.write('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
          } on SocketException {
            if (!end.isCompleted) end.complete();
          }
        }
        await end.future.timeout(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(got, isEmpty, reason: 'not even a 404 for a wrong peer');
        // Wrong peers hold no slot (maxConnections is 1): the renderer gets in.
        final right = await _request(url);
        expect(right.status, 200);
        expect(right.body, _body);
      },
      skip: Platform.isLinux ? false : 'needs 127.0.0.2 as a local source',
    );

    test('a reversed range is a 416 on every adapter', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      final r = await _request(url, headers: {'range': 'bytes=200-100'});
      expect(r.status, 416);
      final source = _FakeSource((s, e) async => fail('never asked'));
      final viaSource = await _request(
        session.registerSource(source, format: 'mp3'),
        headers: {'range': 'bytes=200-100'},
      );
      expect(viaSource.status, 416);
    });

    test('close() ends the session: nothing is served afterwards', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      expect((await _request(url)).status, 200);
      await session.close();
      expect(await session.ended, CastMediaSessionEnd.closed);
      await expectLater(_request(url), throwsA(isA<SocketException>()));
      expect(
        () => session.registerFile(mediaFile(), format: 'flac'),
        throwsStateError,
      );
    });

    test('close() cuts an in-flight response', () async {
      await open();
      final started = Completer<void>();
      final source = _FakeSource((s, e) async {
        final controller = StreamController<List<int>>();
        controller.add([1, 2, 3]);
        return StreamAudioResponse(
          sourceLength: 100,
          contentLength: 100,
          offset: null,
          stream: controller.stream,
          contentType: 'audio/mpeg',
        );
      });
      final url = session.registerSource(source, format: 'mp3');
      final client = HttpClient();
      final response = await (await client.getUrl(url)).close();
      final read = <int>[];
      final ended = Completer<Object?>();
      response.listen(
        (c) {
          read.addAll(c);
          if (!started.isCompleted) started.complete();
        },
        onError: (Object e) {
          if (!ended.isCompleted) ended.complete(e);
        },
        onDone: () {
          if (!ended.isCompleted) ended.complete('done');
        },
      );
      await started.future.timeout(const Duration(seconds: 2));
      await session.close();
      final outcome = await ended.future.timeout(const Duration(seconds: 2));
      expect(read, [1, 2, 3]);
      expect(outcome, isNot('done'), reason: 'a cut body is an error, not EOF');
      client.close(force: true);
    });
  });

  group('listener', () {
    test('binds the routed address only, never a wildcard', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      expect(url.host, '127.0.0.1');
      await expectLater(
        Socket.connect(
          '127.0.0.2',
          url.port,
          timeout: const Duration(seconds: 2),
        ),
        throwsA(isA<SocketException>()),
        reason: 'a 0.0.0.0 bind would accept on every loopback address',
      );
    });

    test('advertiseHost only changes the minted URLs', () async {
      final listener = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(listener.close);
      final s = await CastMediaServer.openSession(
        renderer: InternetAddress.loopbackIPv4,
        rendererPort: listener.port,
        advertiseHost: InternetAddress('10.0.2.15'),
      );
      addTearDown(s.close);
      expect(s.registerFile(mediaFile(), format: 'flac').host, '10.0.2.15');
    });

    test('an IPv6 renderer is refused with a typed error', () async {
      await expectLater(
        CastMediaServer.openSession(
          renderer: InternetAddress.loopbackIPv6,
          rendererPort: 1,
        ),
        throwsA(
          isA<CastServerException>().having(
            (e) => e.failure,
            'failure',
            CastServerFailure.ipv6Unsupported,
          ),
        ),
      );
    });

    test('an unreachable renderer is refused with a typed error', () async {
      final closed = await ServerSocket.bind('127.0.0.1', 0);
      final port = closed.port;
      await closed.close();
      await expectLater(
        CastMediaServer.openSession(
          renderer: InternetAddress.loopbackIPv4,
          rendererPort: port,
        ),
        throwsA(
          isA<CastServerException>().having(
            (e) => e.failure,
            'failure',
            CastServerFailure.rendererUnreachable,
          ),
        ),
      );
    });

    test('a public route address is refused with a typed error', () async {
      final listener = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(listener.close);
      await expectLater(
        CastMediaServer.openSession(
          renderer: InternetAddress.loopbackIPv4,
          rendererPort: listener.port,
          localAddressOf: (_, _) async => InternetAddress('8.8.8.8'),
        ),
        throwsA(
          isA<CastServerException>().having(
            (e) => e.failure,
            'failure',
            CastServerFailure.publicBindAddress,
          ),
        ),
      );
    });

    test('a CGNAT route address is refused as a bind address', () async {
      final listener = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(listener.close);
      await expectLater(
        CastMediaServer.openSession(
          renderer: InternetAddress.loopbackIPv4,
          rendererPort: listener.port,
          localAddressOf: (_, _) async => InternetAddress('100.64.0.5'),
        ),
        throwsA(
          isA<CastServerException>().having(
            (e) => e.failure,
            'failure',
            CastServerFailure.publicBindAddress,
          ),
        ),
      );
    });

    test('a non-private renderer is refused before any connection', () async {
      for (final renderer in ['8.8.8.8', '100.64.0.9']) {
        await expectLater(
          CastMediaServer.openSession(
            renderer: InternetAddress(renderer),
            rendererPort: 1,
            localAddressOf: (_, _) async => fail('never probed'),
          ),
          throwsA(
            isA<CastServerException>().having(
              (e) => e.failure,
              'failure',
              CastServerFailure.publicRenderer,
            ),
          ),
          reason: renderer,
        );
      }
    });

    test('close() between accept and detach serves nothing', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      session.debugAfterDetach = session.close;
      final socket = await Socket.connect(url.host, url.port);
      final got = <int>[];
      final end = Completer<void>();
      socket.listen(
        got.addAll,
        // A reset can fire onError and then onDone.
        onDone: () {
          if (!end.isCompleted) end.complete();
        },
        onError: (Object _) {
          if (!end.isCompleted) end.complete();
        },
      );
      socket.write('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
      await end.future.timeout(const Duration(seconds: 3));
      expect(got, isEmpty);
    });

    test('a reused remote port does not kill the new connection', () async {
      await open(headerTimeout: const Duration(milliseconds: 800));
      final source = _FakeSource((s, e) async {
        final controller = StreamController<List<int>>();
        controller.add([1, 2, 3]);
        Timer(const Duration(milliseconds: 500), () {
          controller.add([4, 5, 6]);
          unawaited(controller.close());
        });
        return StreamAudioResponse(
          sourceLength: 6,
          contentLength: 6,
          offset: null,
          stream: controller.stream,
          contentType: 'audio/mpeg',
        );
      });
      final url = session.registerSource(source, format: 'mp3');
      // A is closed by the server on a malformed request, before it ever
      // reaches the request handler; its header timer is the stale one.
      final a = await Socket.connect(url.host, url.port);
      final port = a.port;
      final aEnd = Completer<void>();
      a.listen((_) {}, onDone: aEnd.complete, onError: (Object _) {});
      a.write('NOT HTTP\r\n\r\n');
      await aEnd.future.timeout(const Duration(seconds: 2));
      a.destroy();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final Socket b;
      try {
        b = await Socket.connect(url.host, url.port, sourcePort: port);
      } on SocketException {
        markTestSkipped('the kernel kept the source port busy');
        return;
      }
      final got = <int>[];
      final end = Completer<void>();
      b.listen(
        got.addAll,
        // A reset can fire onError and then onDone.
        onDone: () {
          if (!end.isCompleted) end.complete();
        },
        onError: (Object _) {
          if (!end.isCompleted) end.complete();
        },
      );
      // After A's timer (800 ms) and before B's would fire (900 ms).
      await Future<void>.delayed(const Duration(milliseconds: 750));
      b.write('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
      await end.future.timeout(const Duration(seconds: 4));
      expect(got.sublist(got.length - 6), [1, 2, 3, 4, 5, 6]);
    });

    test('bound address, port and counters are readable', () async {
      final o = await origin();
      await open();
      final file = session.registerFile(mediaFile(), format: 'flac');
      final up = session.registerUpstream(o.uri, format: 'mp3');
      expect(session.address.address, '127.0.0.1');
      expect(session.port, file.port);
      var s = session.stats;
      expect([
        s.requests,
        s.notFound,
        s.bytes,
        s.upstreamRequests,
        s.wrongPeerDrops,
      ], everyElement(0));
      await _request(file);
      s = session.stats;
      expect((s.requests, s.notFound, s.bytes), (1, 0, _body.length));
      await _request(file.replace(path: '/c/nope/x'));
      s = session.stats;
      expect((s.requests, s.notFound), (2, 1));
      expect(s.upstreamRequests, 0);
      await _request(up);
      s = session.stats;
      expect((s.upstreamRequests, s.bytes), (1, _body.length * 2));
    });

    test('the byte counter only counts bytes written', () async {
      await open();
      final source = _FakeSource(
        (start, end) async => StreamAudioResponse(
          sourceLength: 5,
          contentLength: 5,
          offset: null,
          stream: Stream.fromIterable([
            [1, 2, 3],
            [4, 5, 6],
          ]),
          contentType: 'audio/mpeg',
        ),
      );
      await expectLater(
        _request(session.registerSource(source, format: 'mp3')),
        throwsA(anything),
      );
      expect(session.stats.bytes, 3);
    });

    test('a wrong peer is counted', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      try {
        final wrong = await Socket.connect(
          url.host,
          url.port,
          sourceAddress: InternetAddress('127.0.0.2'),
        );
        wrong.done.ignore();
        wrong.listen((_) {}, onError: (Object _) {});
        wrong.write('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
        addTearDown(wrong.destroy);
      } on SocketException {
        // dropped at connect
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(session.stats.wrongPeerDrops, 1);
      expect(session.stats.requests, 0);
    }, skip: Platform.isLinux ? false : 'needs 127.0.0.2 as a local source');

    test('isPrivateLanAddress covers the LAN ranges and nothing else', () {
      for (final ok in [
        '127.0.0.1',
        '10.1.2.3',
        '172.16.0.1',
        '172.31.255.255',
        '192.168.1.1',
        '169.254.1.1',
        'fd12::1',
        'fe80::1',
        '::1',
      ]) {
        expect(isPrivateLanAddress(InternetAddress(ok)), isTrue, reason: ok);
      }
      for (final no in [
        '8.8.8.8',
        '172.15.0.1',
        '172.32.0.1',
        '100.63.255.255',
        '100.64.0.1',
        '100.127.255.255',
        '100.128.0.1',
        '192.169.0.1',
        '2001:db8::1',
      ]) {
        expect(isPrivateLanAddress(InternetAddress(no)), isFalse, reason: no);
      }
      // CGNAT (Tailscale) is for a login rule only, never a bind.
      for (final cgnat in ['100.64.0.1', '100.127.255.255']) {
        final a = InternetAddress(cgnat);
        expect(isPrivateLanAddress(a, includeCgnat: true), isTrue);
      }
      for (final no in ['100.63.255.255', '100.128.0.1', '8.8.8.8']) {
        final a = InternetAddress(no);
        expect(isPrivateLanAddress(a, includeCgnat: true), isFalse);
      }
    });

    test('connections are capped', () async {
      await open(maxConnections: 1);
      final url = session.registerFile(mediaFile(), format: 'flac');
      final held = await Socket.connect(url.host, url.port);
      addTearDown(held.destroy);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final second = await Socket.connect(url.host, url.port);
      final end = Completer<void>();
      second.listen(
        (_) {},
        // A reset can fire onError and then onDone.
        onDone: () {
          if (!end.isCompleted) end.complete();
        },
        onError: (Object _) {
          if (!end.isCompleted) end.complete();
        },
      );
      await end.future.timeout(const Duration(seconds: 2));
      held.destroy();
    });

    test('a silent connection is dropped after the header timeout', () async {
      await open(headerTimeout: const Duration(milliseconds: 200));
      final url = session.registerFile(mediaFile(), format: 'flac');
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
      await end.future.timeout(const Duration(seconds: 2));
    });

    test('a lost listener ends the session as sessionLost', () async {
      await open();
      final url = session.registerFile(mediaFile(), format: 'flac');
      await session.debugLoseListener();
      expect(await session.ended, CastMediaSessionEnd.sessionLost);
      await expectLater(_request(url), throwsA(isA<SocketException>()));
    });
  });

  group('castRoutedAddress', () {
    List<String> ranked(String renderer, List<String> local) =>
        rankCastBindCandidates(InternetAddress(renderer), [
          for (final a in local)
            (name: 'eth0', address: InternetAddress(a), prefix: 0),
        ]).map((a) => a.address).toList();

    Future<InternetAddress> resolve(
      String renderer,
      Map<String, String> nics, {
      Future<Socket> Function(InternetAddress source)? connect,
    }) => castRoutedAddress(
      InternetAddress(renderer),
      80,
      listInterfaces: () async => [
        for (final e in nics.entries)
          _FakeNic(e.key, [InternetAddress(e.value)]),
      ],
      connect: (host, port, source, timeout) =>
          (connect ?? (_) async => _FakeSocket())(source),
    );

    Matcher failure(CastServerFailure f) => throwsA(
      isA<CastServerException>().having((e) => e.failure, 'failure', f),
    );

    test('ranks the candidate closest to the renderer first', () {
      expect(
        ranked('192.168.1.50', ['172.17.0.1', '10.8.0.2', '192.168.1.89']),
        ['192.168.1.89', '172.17.0.1', '10.8.0.2'],
      );
      expect(ranked('10.0.2.2', ['10.0.2.15', '192.168.122.1']), [
        '10.0.2.15',
        '192.168.122.1',
      ]);
    });

    test('keeps the interface order on a tie', () {
      expect(ranked('192.168.1.50', ['192.168.2.1', '192.168.3.1']), [
        '192.168.2.1',
        '192.168.3.1',
      ]);
    });

    test('a renderer that is a local address ranks that address first', () {
      expect(
        ranked('192.168.1.50', ['192.168.1.89', '192.168.1.50', '10.0.0.1']),
        ['192.168.1.50', '192.168.1.89', '10.0.0.1'],
      );
    });

    test('Windows virtual adapters rank after the physical one', () {
      final order = rankCastBindCandidates(InternetAddress('10.20.0.5'), [
        for (final n in ['vEthernet (WSL)', 'VMware Network Adapter VMnet8'])
          (name: n, address: InternetAddress('172.20.0.1'), prefix: 0),
        (name: 'Wi-Fi', address: InternetAddress('192.168.1.89'), prefix: 0),
      ]).map((a) => a.address);
      expect(order.first, '192.168.1.89');
    });

    test('physical interfaces rank before virtual ones', () {
      final order = rankCastBindCandidates(InternetAddress('10.20.0.5'), [
        (name: 'docker0', address: InternetAddress('172.17.0.1'), prefix: 0),
        (name: 'Tailscale', address: InternetAddress('10.20.0.9'), prefix: 0),
        (name: 'eth0', address: InternetAddress('192.168.1.89'), prefix: 0),
      ]).map((a) => a.address);
      expect(order, ['192.168.1.89', '10.20.0.9', '172.17.0.1']);
    });

    test('an on-link candidate ranks first, even a virtual one', () {
      final order = rankCastBindCandidates(InternetAddress('10.20.0.5'), [
        (name: 'eth0', address: InternetAddress('192.168.1.89'), prefix: 24),
        (name: 'tun0', address: InternetAddress('10.20.0.9'), prefix: 24),
        (name: 'wlan0', address: InternetAddress('10.20.1.7'), prefix: 24),
      ]).map((a) => a.address);
      expect(order, ['10.20.0.9', '10.20.1.7', '192.168.1.89']);
    });

    test('a routed renderer binds eth0, not docker0', () async {
      expect(
        (await resolve('10.20.0.5', {
          'docker0': '172.17.0.1',
          'eth0': '192.168.1.89',
        })).address,
        '192.168.1.89',
      );
    });

    test('the emulator renderer binds the emulator NIC', () async {
      expect(
        (await resolve('10.0.2.2', {
          'virbr0': '192.168.122.1',
          'eth0': '10.0.2.15',
        })).address,
        '10.0.2.15',
      );
    });

    test('loopback and link-local never bind for a LAN renderer', () async {
      await expectLater(
        resolve('192.168.1.50', {'lo': '127.0.0.1', 'eth0': '169.254.3.4'}),
        failure(CastServerFailure.publicBindAddress),
      );
      expect(
        (await resolve('192.168.1.50', {
          'lo': '127.0.0.1',
          'eth0': '169.254.3.4',
          'wlan0': '192.168.1.89',
        })).address,
        '192.168.1.89',
      );
    });

    test(
      'loopback binds for a loopback renderer, link-local for one',
      () async {
        expect(
          (await resolve('127.0.0.2', {
            'eth0': '192.168.1.89',
            'lo': '127.0.0.1',
          })).address,
          '127.0.0.1',
        );
        expect(
          (await resolve('169.254.9.9', {
            'lo': '127.0.0.1',
            'eth0': '169.254.3.4',
          })).address,
          '169.254.3.4',
        );
      },
    );

    test('a source that cannot route falls through to the next', () async {
      final tried = <String>[];
      final local = await resolve(
        '192.168.1.50',
        {'eth0': '192.168.1.89', 'wlan0': '192.168.1.90'},
        connect: (source) async {
          tried.add(source.address);
          if (tried.length == 1) {
            throw const SocketException(
              'unreachable',
              osError: OSError('Network is unreachable', 101),
            );
          }
          return _FakeSocket();
        },
      );
      expect(tried, ['192.168.1.89', '192.168.1.90']);
      expect(local.address, '192.168.1.90');
    });

    for (final stop in [
      const SocketException('timed out'),
      const SocketException('refused', osError: OSError('refused', 111)),
      const SocketException('refused', osError: OSError('refused', 61)),
      const SocketException('refused', osError: OSError('refused', 10061)),
      const SocketException('timed out', osError: OSError('timeout', 110)),
      const SocketException('no route', osError: OSError('no route', 113)),
      const SocketException('no route', osError: OSError('no route', 65)),
    ]) {
      test(
        '${stop.osError?.errorCode ?? 'timeout'}: stops, no retry',
        () async {
          final tried = <String>[];
          await expectLater(
            resolve(
              '192.168.1.50',
              {'eth0': '192.168.1.89', 'wlan0': '192.168.1.90'},
              connect: (source) async {
                tried.add(source.address);
                throw stop;
              },
            ),
            throwsA(same(stop)),
          );
          expect(tried, ['192.168.1.89']);
        },
      );
    }

    test('probes at most three candidates, then rethrows the last', () async {
      final tried = <String>[];
      await expectLater(
        resolve(
          '192.168.1.50',
          {
            'eth0': '192.168.1.89',
            'eth1': '192.168.1.90',
            'eth2': '192.168.1.91',
            'eth3': '192.168.1.92',
          },
          connect: (source) async {
            tried.add(source.address);
            throw SocketException(
              source.address,
              osError: const OSError('unreachable', 101),
            );
          },
        ),
        throwsA(
          isA<SocketException>().having(
            (e) => e.message,
            'message',
            '192.168.1.91',
          ),
        ),
      );
      expect(tried, ['192.168.1.89', '192.168.1.90', '192.168.1.91']);
    });

    test('a renderer port outside 1..65535 is rendererUnreachable', () async {
      for (final port in [0, -1, 65536]) {
        await expectLater(
          CastMediaServer.openSession(
            renderer: InternetAddress('192.168.1.50'),
            rendererPort: port,
            localAddressOf: (_, _) async => fail('never probed'),
          ),
          failure(CastServerFailure.rendererUnreachable),
        );
      }
    });

    test('returns the local source, not the renderer address', () async {
      final listener = await ServerSocket.bind('127.0.0.2', 0);
      addTearDown(listener.close);
      listener.listen((s) => s.destroy());
      final local = await castRoutedAddress(
        InternetAddress('127.0.0.2'),
        listener.port,
      );
      expect(local.address, '127.0.0.1');
    }, skip: Platform.isLinux ? false : 'needs 127.0.0.2 as a local address');

    test(
      'openSession binds and serves for a renderer off this address',
      () async {
        final listener = await ServerSocket.bind('127.0.0.2', 0);
        addTearDown(listener.close);
        listener.listen((s) => s.destroy());
        final session = await CastMediaServer.openSession(
          renderer: InternetAddress('127.0.0.2'),
          rendererPort: listener.port,
        );
        addTearDown(session.close);
        expect(session.address.address, '127.0.0.1');
        final probe = await Socket.connect('127.0.0.1', session.port);
        probe.destroy();
      },
      skip: Platform.isLinux ? false : 'needs 127.0.0.2 as a local address',
    );

    test('no private address is a publicBindAddress error', () async {
      await expectLater(
        castRoutedAddress(
          InternetAddress('192.168.1.50'),
          1,
          listInterfaces: () async => [
            _FakeNic('eth0', [
              InternetAddress('8.8.8.8'),
              InternetAddress('100.64.0.5'),
            ]),
          ],
        ),
        throwsA(
          isA<CastServerException>().having(
            (e) => e.failure,
            'failure',
            CastServerFailure.publicBindAddress,
          ),
        ),
      );
    });

    test('a typed resolver error reaches the openSession caller', () async {
      await expectLater(
        CastMediaServer.openSession(
          renderer: InternetAddress('192.168.1.50'),
          rendererPort: 1,
          localAddressOf: (r, p) => castRoutedAddress(
            r,
            p,
            listInterfaces: () async => [
              _FakeNic('eth0', [InternetAddress('8.8.8.8')]),
            ],
          ),
        ),
        throwsA(
          isA<CastServerException>().having(
            (e) => e.failure,
            'failure',
            CastServerFailure.publicBindAddress,
          ),
        ),
      );
    });

    test('every probe failing rethrows the last error', () async {
      final closed = await ServerSocket.bind('127.0.0.1', 0);
      final port = closed.port;
      await closed.close();
      await expectLater(
        castRoutedAddress(InternetAddress.loopbackIPv4, port),
        throwsA(isA<SocketException>()),
      );
    });
  });
}

class _FakeNic implements NetworkInterface {
  new(this.name, List<InternetAddress> addresses)
    : addresses = [for (final a in addresses) _FakeInterfaceAddress(a)];
  @override
  final String name;
  @override
  final List<InterfaceAddress> addresses;
  @override
  int get index => 0;
}

class _FakeInterfaceAddress implements InterfaceAddress {
  const new(this._a);
  final InternetAddress _a;
  @override
  int get prefixLength => 24;
  @override
  String get address => _a.address;
  @override
  InternetAddressType get type => _a.type;
  @override
  Uint8List get rawAddress => _a.rawAddress;
  @override
  bool get isLoopback => _a.isLoopback;
  @override
  bool get isLinkLocal => _a.isLinkLocal;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSocket implements Socket {
  @override
  void destroy() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

StreamAudioResponse _whole(List<int> bytes) => StreamAudioResponse(
  sourceLength: bytes.length,
  contentLength: bytes.length,
  offset: null,
  stream: Stream.value(bytes),
  contentType: 'audio/mpeg',
);

/// Writes a chunk every 20 ms until the peer is gone; [closed] then completes.
/// (HttpResponse.done does not see a peer that hangs up, the raw socket does.)
Future<void> _trickle(HttpRequest request, Completer<void> closed) async {
  void gone() {
    if (!closed.isCompleted) closed.complete();
  }

  final response = request.response..contentLength = 100000;
  final socket = await response.detachSocket();
  socket.done.ignore();
  socket.listen((_) {}, onDone: gone, onError: (Object _) => gone());
  while (!closed.isCompleted) {
    try {
      socket.add(List.filled(100, 7));
    } on Object {
      gone();
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

class _FakeSource extends StreamAudioSource {
  new(this._request);
  final Future<StreamAudioResponse> Function(int? start, int? end) _request;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) =>
      _request(start, end);
}
