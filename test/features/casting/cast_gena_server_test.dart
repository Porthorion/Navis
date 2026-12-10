import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';

typedef _Reply = ({int status, List<int> body, Set<String> headers});

Future<_Reply> _notify(
  Uri url, {
  String method = 'NOTIFY',
  Map<String, String> headers = const {'sid': 'uuid:1', 'seq': '0'},
  List<int> body = const [],
  bool chunked = false,
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, url);
    headers.forEach(request.headers.set);
    if (chunked) {
      request.headers.chunkedTransferEncoding = true;
    } else {
      request.contentLength = body.length;
    }
    request.add(body);
    final response = await request.close();
    final got = <int>[];
    await response.forEach(got.addAll);
    return (
      status: response.statusCode,
      body: got,
      headers: {
        for (final name in <String>[])
          if (response.headers[name] != null) name,
      },
    );
  } finally {
    client.close(force: true);
  }
}

void main() {
  late CastMediaSession session;
  late Directory tmp;

  Future<CastMediaSession> open({
    int maxConnections = 8,
    Duration headerTimeout = const Duration(seconds: 10),
  }) async {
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

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('cast_gena_test');
  });
  tearDown(() => tmp.delete(recursive: true));

  Uri mediaUrl() {
    final file = File('${tmp.path}/a.flac')..writeAsBytesSync([1, 2, 3]);
    return session.registerFile(file, format: 'flac');
  }

  test(
    'a NOTIFY from the renderer is answered 200 empty and delivered raw',
    () async {
      await open();
      final gena = session.registerGena();
      expect(gena.url.path, startsWith('/c/'));
      expect(gena.url.path, contains('/gena/'));
      expect(session.address.address, isNot('0.0.0.0'));
      final first = gena.events.first;
      final reply = await _notify(
        gena.url,
        headers: {'sid': 'uuid:abc', 'seq': '7', 'nt': 'upnp:event'},
        body: utf8.encode('<e:propertyset>é</e:propertyset>'),
      );
      expect(reply.status, 200);
      expect(reply.body, isEmpty);
      expect(await first, (
        sid: 'uuid:abc',
        seq: 7,
        body: '<e:propertyset>é</e:propertyset>',
      ));
      expect(session.stats.kindCounts['gena'], 1);
    },
  );

  test('events need a listener; none are buffered; no SID gate', () async {
    await open();
    final gena = session.registerGena();
    expect((await _notify(gena.url)).status, 200); // dropped, still 200
    final got = <CastGenaNotification>[];
    gena.events.listen(got.add);
    await _notify(gena.url, headers: {'sid': 'uuid:whoever', 'seq': '3'});
    await _notify(gena.url, headers: const {}, body: [65]);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(got, [
      (sid: 'uuid:whoever', seq: 3, body: ''),
      (sid: '', seq: -1, body: 'A'),
    ]);
  });

  test('a duplicated SID or SEQ header is 400 and frees its slot', () async {
    await open(maxConnections: 2);
    final gena = session.registerGena();
    final media = mediaUrl();
    final got = <CastGenaNotification>[];
    gena.events.listen(got.add);
    for (final dup in [
      'sid: a\r\nsid: b\r\nseq: 1',
      'sid: a\r\nseq: 1\r\nseq: 2',
    ]) {
      final s = await Socket.connect(gena.url.host, gena.url.port);
      s.done.ignore();
      final text = StringBuffer();
      final closed = Completer<void>();
      s.listen(
        (b) => text.write(latin1.decode(b)),
        // A reset can fire onError and then onDone.
        onDone: () {
          if (!closed.isCompleted) closed.complete();
        },
        onError: (Object _) {
          if (!closed.isCompleted) closed.complete();
        },
      );
      s.write(
        'NOTIFY ${gena.url.path} HTTP/1.1\r\nhost: x\r\n$dup\r\n'
        'content-length: 0\r\n\r\n',
      );
      await closed.future.timeout(const Duration(seconds: 3));
      expect('$text', startsWith('HTTP/1.1 400'));
      s.destroy();
    }
    expect(got, isEmpty);
    // maxConnections 2 -> one NOTIFY slot: a leak would 503 the next NOTIFY.
    expect((await _notify(gena.url)).status, 200);
    expect((await _notify(media, method: 'GET')).body, [1, 2, 3]);
  });

  test(
    'a wrong peer is dropped at accept: no bytes, counted, no event',
    () async {
      await open();
      final gena = session.registerGena();
      final events = <CastGenaNotification>[];
      gena.events.listen(events.add);
      final got = <int>[];
      final end = Completer<void>();
      try {
        final wrong = await Socket.connect(
          gena.url.host,
          gena.url.port,
          sourceAddress: InternetAddress('127.0.0.2'),
        );
        wrong.done.ignore();
        wrong.listen(
          got.addAll,
          // A reset can fire onError and then onDone.
          onDone: () {
            if (!end.isCompleted) end.complete();
          },
          onError: (Object _) {
            if (!end.isCompleted) end.complete();
          },
        );
        wrong.write(
          'NOTIFY ${gena.url.path} HTTP/1.1\r\nhost: x\r\nsid: s\r\nseq: 1\r\n'
          'content-length: 1\r\n\r\nx',
        );
        await end.future.timeout(const Duration(seconds: 2));
      } on SocketException {
        // Dropped already at connect.
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(got, isEmpty);
      expect(events, isEmpty);
      expect(session.stats.wrongPeerDrops, greaterThan(0));
      expect(session.stats.requests, 0);
    },
  );

  test('every wrong path, method or token is the empty 404', () async {
    await open();
    final gena = session.registerGena();
    final media = mediaUrl();
    final token = gena.url.pathSegments[1];
    Uri at(String path) => gena.url.replace(path: path);
    final replies = [
      await _notify(at('/c/wrong/gena/${gena.url.pathSegments.last}')),
      await _notify(at('/c/$token/gena/nothere')),
      await _notify(at('/c/$token/gena')),
      await _notify(at('${gena.url.path}/extra')),
      await _notify(media),
      await _notify(gena.url, method: 'GET'),
      await _notify(gena.url, method: 'POST'),
      await _notify(gena.url, method: 'HEAD'),
      await _notify(gena.url, method: 'SUBSCRIBE'),
    ];
    for (final r in replies) {
      expect(r.status, 404);
      expect(r.body, isEmpty);
    }
    expect(session.stats.notFound, replies.length);
  });

  test('a body over 64 KiB is answered 413 and never delivered', () async {
    await open();
    final gena = session.registerGena();
    final events = <CastGenaNotification>[];
    gena.events.listen(events.add);
    final big = List<int>.filled(64 * 1024 + 1, 65);
    expect((await _notify(gena.url, body: big)).status, 413);
    expect((await _notify(gena.url, body: big, chunked: true)).status, 413);
    final exact = List<int>.filled(64 * 1024, 66);
    expect((await _notify(gena.url, body: exact)).status, 200);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(events.length, 1);
    expect(events.single.body.length, 64 * 1024);
  });

  test('slow NOTIFY senders cannot starve a media GET at the cap', () async {
    await open(maxConnections: 4);
    final gena = session.registerGena();
    final media = mediaUrl();
    final statuses = <int>[];
    final held = <Socket>[];
    addTearDown(() {
      for (final s in held) {
        s.destroy();
      }
    });
    final replies = <Future<void>>[];
    for (var i = 0; i < 4; i++) {
      final s = await Socket.connect(gena.url.host, gena.url.port);
      held.add(s);
      s.done.ignore();
      final text = StringBuffer();
      final done = Completer<void>();
      replies.add(done.future);
      s.listen((b) {
        text.write(latin1.decode(b));
        final m = RegExp(r'^HTTP/1.1 (\d+)').firstMatch('$text');
        if (m != null && !done.isCompleted) {
          statuses.add(int.parse(m[1]!));
          done.complete();
        }
      }, onError: (Object _) {});
      // Headers complete, the body never finishes.
      s.write(
        'NOTIFY ${gena.url.path} HTTP/1.1\r\nhost: x\r\nsid: s\r\nseq: 1\r\n'
        'content-length: 100\r\n\r\nabc',
      );
      await s.flush();
    }
    // The two over the NOTIFY share are turned away with 503 and close.
    await Future.wait(replies.skip(2)).timeout(const Duration(seconds: 3));
    expect(statuses, [503, 503]);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final reply = await _notify(media, method: 'GET');
    expect(reply.status, 200);
    expect(reply.body, [1, 2, 3]);
  });

  test('a stalled body is cut at the timeout and frees its slot', () async {
    await open(maxConnections: 2, headerTimeout: const Duration(seconds: 1));
    final gena = session.registerGena();
    final s = await Socket.connect(gena.url.host, gena.url.port);
    s.done.ignore();
    final closed = s.drain<void>();
    s.write(
      'NOTIFY ${gena.url.path} HTTP/1.1\r\nhost: x\r\ncontent-length: 100\r\n'
      '\r\nabc',
    );
    await closed.timeout(const Duration(seconds: 4));
    expect(session.stats.requests, 1);
  });

  test('close completes with a NOTIFY body still in flight', () async {
    await open(maxConnections: 4);
    final gena = session.registerGena();
    final s = await Socket.connect(gena.url.host, gena.url.port);
    s.done.ignore();
    s.listen((_) {}, onError: (Object _) {});
    s.write(
      'NOTIFY ${gena.url.path} HTTP/1.1\r\nhost: x\r\ncontent-length: 100\r\n'
      '\r\nabc',
    );
    await s.flush();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await session.close();
    expect(await session.ended, CastMediaSessionEnd.closed);
    s.destroy();
  });

  test('revoked on unregister and on close', () async {
    await open();
    final a = session.registerGena();
    final b = session.registerGena();
    final aEvents = a.events.toList();
    final closed = b.events.toList();
    expect((await _notify(a.url)).status, 200);
    session.unregister(a.url);
    expect(session.stats.revocations, 1);
    expect((await _notify(a.url)).status, 404);
    expect((await _notify(b.url)).status, 200);
    expect(await aEvents, hasLength(1)); // closed after the delivered event
    await session.close();
    expect(await closed, hasLength(1));
    await expectLater(_notify(b.url), throwsA(isA<SocketException>()));
    expect(session.registerGena, throwsStateError);
  });
}
