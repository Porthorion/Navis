// ignore_for_file: experimental_member_use, the server serves StreamAudioSource.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';

final _peer = InternetAddress('127.0.0.2');
final _other = InternetAddress('127.0.0.3');
const _linuxOnly = 'needs 127.0.0.x as local source addresses';

class _FakeSource extends StreamAudioSource {
  new(this._request);
  final Future<StreamAudioResponse> Function(int? start, int? end) _request;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) =>
      _request(start, end);
}

/// One raw HTTP exchange from `from`: everything read until the peer closes
/// ('' when it was dropped before answering).
class _Conn {
  new _(this.socket);
  final Socket socket;
  final received = <int>[];
  final closed = Completer<void>();

  static Future<_Conn?> open(
    Uri url,
    InternetAddress from, {
    int sourcePort = 0,
  }) async {
    final Socket socket;
    try {
      socket = await Socket.connect(
        url.host,
        url.port,
        sourceAddress: from,
        sourcePort: sourcePort,
      );
    } on SocketException {
      return null;
    }
    final c = _Conn._(socket);
    socket.done.ignore();
    socket.listen(
      c.received.addAll,
      onDone: c.closed.complete,
      onError: (Object _) {
        if (!c.closed.isCompleted) c.closed.complete();
      },
      cancelOnError: true,
    );
    return c;
  }

  void send(String text) {
    try {
      socket.write(text);
    } on Object {
      // Dropped already.
    }
  }

  String get text => latin1.decode(received);
  String get status => text.split('\r\n').first;
}

void main() {
  late CastMediaSession session;
  late Directory tmp;

  Future<CastMediaSession> open({
    InternetAddress? renderer,
    int maxConnections = 8,
    Duration headerTimeout = const Duration(seconds: 10),
  }) async {
    final listener = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(listener.close);
    session = await CastMediaServer.openSession(
      renderer: renderer ?? InternetAddress.loopbackIPv4,
      rendererPort: listener.port,
      maxConnections: maxConnections,
      headerTimeout: headerTimeout,
      // The loopback stands in for the LAN route to a 192.168.x renderer.
      localAddressOf: renderer == null
          ? null
          : (_, _) async => InternetAddress.loopbackIPv4,
    );
    addTearDown(session.close);
    return session;
  }

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('cast_peers_test');
  });
  tearDown(() => tmp.delete(recursive: true));

  Uri file() {
    final f = File('${tmp.path}/a.flac')
      ..writeAsBytesSync(List<int>.generate(100, (i) => i));
    return session.registerFile(f, format: 'flac');
  }

  /// GET [url] from [from]; the full reply, '' when dropped.
  Future<String> get(Uri url, InternetAddress from) async {
    final c = await _Conn.open(url, from);
    if (c == null) return '';
    addTearDown(c.socket.destroy);
    c.send('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
    await c.closed.future.timeout(const Duration(seconds: 3));
    return c.text;
  }

  /// A 20 000-byte source whose body the test feeds by hand.
  ({Uri url, StreamController<List<int>> body}) slowSource() {
    final body = StreamController<List<int>>();
    addTearDown(() async {
      if (!body.isClosed) await body.close();
    });
    final url = session.registerSource(
      _FakeSource(
        (start, end) async => StreamAudioResponse(
          sourceLength: 20000,
          contentLength: 20000,
          offset: null,
          stream: body.stream,
          contentType: 'audio/flac',
        ),
      ),
      format: 'flac',
    );
    return (url: url, body: body);
  }

  group('setPeers', () {
    test('a peer added mid-session is served, then counted no more', () async {
      await open();
      final url = file();
      expect(await get(url, _peer), '');
      expect(session.stats.wrongPeerDrops, 1);

      session.setPeers({_peer});
      expect(await get(url, _peer), startsWith('HTTP/1.1 200 OK'));
      expect(session.stats.wrongPeerDrops, 1);
      expect(session.stats.requests, 1);
      // Another host stays out.
      expect(await get(url, _other), '');
      expect(session.stats.wrongPeerDrops, 2);
    }, skip: Platform.isLinux ? false : _linuxOnly);

    test('the renderer stays admitted whatever the set holds', () async {
      await open();
      final url = file();
      session.setPeers({_peer});
      expect(
        await get(url, InternetAddress.loopbackIPv4),
        startsWith('HTTP/1.1 200'),
      );
      session.setPeers({});
      expect(
        await get(url, InternetAddress.loopbackIPv4),
        startsWith('HTTP/1.1 200'),
      );
      session.setPeers({InternetAddress.loopbackIPv4});
      expect(
        await get(url, InternetAddress.loopbackIPv4),
        startsWith('HTTP/1.1 200'),
      );
      expect(session.stats.wrongPeerDrops, 0);
    }, skip: Platform.isLinux ? false : _linuxOnly);

    test(
      'a removed peer loses its live socket and gets no more bytes',
      () async {
        await open();
        session.setPeers({_peer});
        final src = slowSource();
        final c = (await _Conn.open(src.url, _peer))!;
        addTearDown(c.socket.destroy);
        c.send('GET ${src.url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
        src.body.add(List.filled(1000, 1));
        while (c.received.length < 1000) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(c.status, 'HTTP/1.1 200 OK');
        expect(c.closed.isCompleted, isFalse);

        session.setPeers({});
        await c.closed.future.timeout(const Duration(seconds: 3));
        final before = c.received.length;
        src.body.add(List.filled(1000, 2));
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(c.received.length, before);
        // And it cannot reconnect.
        expect(await get(file(), _peer), '');
      },
      skip: Platform.isLinux ? false : _linuxOnly,
    );

    test(
      'a ranged GET keeps streaming when the set changes around it',
      () async {
        await open();
        session.setPeers({_peer, _other});
        final src = slowSource();
        final c = (await _Conn.open(src.url, _peer))!;
        addTearDown(c.socket.destroy);
        c.send(
          'GET ${src.url.path} HTTP/1.1\r\nhost: x\r\nrange: bytes=0-\r\n\r\n',
        );
        src.body.add(List.filled(1000, 1));
        while (c.received.length < 1000) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        // Dropping the other peer and re-adding this one touches nothing here.
        session.setPeers({_peer});
        session.setPeers({_peer, InternetAddress('8.8.8.8')});
        src.body.add(List.filled(19000, 3));
        await src.body.close();
        await c.closed.future.timeout(const Duration(seconds: 3));
        final i = c.text.indexOf('\r\n\r\n') + 4;
        expect(c.received.length - i, 20000);
      },
      skip: Platform.isLinux ? false : _linuxOnly,
    );

    test('a public, IPv6 or off-route address is refused', () async {
      await open(renderer: InternetAddress('192.168.1.5'));
      final url = file();
      // A loopback peer is only for a loopback renderer.
      session.setPeers({
        _peer,
        InternetAddress('8.8.8.8'),
        InternetAddress('::1'),
        InternetAddress('fd00::1'),
      });
      expect(await get(url, _peer), '');
      expect(session.stats.wrongPeerDrops, 1);
    }, skip: Platform.isLinux ? false : _linuxOnly);

    test('an empty set and a closed session are harmless', () async {
      await open();
      final url = file();
      session.setPeers({});
      session.setPeers({_peer});
      session.setPeers({}); // the last call wins
      expect(await get(url, _peer), '');
      await session.close();
      session.setPeers({_peer});
      expect(await get(url, _peer), '');
    }, skip: Platform.isLinux ? false : _linuxOnly);

    test('a session that never calls setPeers never widens', () async {
      await open();
      final url = file();
      expect(await get(url, _peer), '');
      expect(await get(url, _other), '');
      expect(session.stats.wrongPeerDrops, 2);
      expect(session.stats.requests, 0);
    }, skip: Platform.isLinux ? false : _linuxOnly);

    test('GENA NOTIFY is read from the renderer only, never a peer', () async {
      await open();
      final gena = session.registerGena();
      final events = <CastGenaNotification>[];
      final sub = gena.events.listen(events.add);
      addTearDown(sub.cancel);
      Future<String> notify(InternetAddress from) async {
        final c = await _Conn.open(gena.url, from);
        if (c == null) return '';
        addTearDown(c.socket.destroy);
        c.send(
          'NOTIFY ${gena.url.path} HTTP/1.1\r\nhost: x\r\nsid: uuid:1\r\n'
          'seq: 0\r\ncontent-length: 0\r\n\r\n',
        );
        await c.closed.future.timeout(const Duration(seconds: 3));
        return c.text;
      }

      expect(await notify(_peer), '');
      session.setPeers({_peer});
      expect(await notify(_peer), startsWith('HTTP/1.1 404'));
      expect(events, isEmpty);
      expect(
        await notify(InternetAddress.loopbackIPv4),
        startsWith('HTTP/1.1 200'),
      );
      expect(events, hasLength(1));
    }, skip: Platform.isLinux ? false : _linuxOnly);

    test('F1: a peer removed while its socket is being detached gets '
        'nothing', () async {
      await open();
      final url = file();
      session.setPeers({_peer});
      session.debugAfterDetach = () async => session.setPeers({});
      expect(await get(url, _peer), '');
    }, skip: Platform.isLinux ? false : _linuxOnly);

    test("F2: a peer on the renderer's source port leaves its header "
        'timer alone', () async {
      await open(headerTimeout: const Duration(milliseconds: 600));
      final url = file();
      session.setPeers({_peer});
      // Find a free port both source addresses can use.
      final probe = await ServerSocket.bind('127.0.0.1', 0);
      final port = probe.port;
      await probe.close();
      final renderer = (await _Conn.open(
        url,
        InternetAddress.loopbackIPv4,
        sourcePort: port,
      ))!;
      addTearDown(renderer.socket.destroy);
      final peer = (await _Conn.open(url, _peer, sourcePort: port))!;
      addTearDown(peer.socket.destroy);
      peer.send('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
      await peer.closed.future.timeout(const Duration(seconds: 3));
      await renderer.closed.future.timeout(const Duration(seconds: 3));
      expect(renderer.received, isEmpty);
    }, skip: Platform.isLinux ? false : _linuxOnly);

    test("F4: a removed peer's idle socket is dropped and counted", () async {
      await open();
      final url = file();
      session.setPeers({_peer});
      final c = (await _Conn.open(url, _peer))!;
      addTearDown(c.socket.destroy);
      session.setPeers({});
      expect(session.stats.wrongPeerDrops, 0);
      c.send('GET ${url.path} HTTP/1.1\r\nhost: x\r\n\r\n');
      await c.closed.future.timeout(const Duration(seconds: 3));
      expect(c.received, isEmpty);
      expect(session.stats.wrongPeerDrops, 1);
    }, skip: Platform.isLinux ? false : _linuxOnly);
  });

  group('castPeerAdmissible', () {
    final bind = InternetAddress('192.168.1.89');
    bool ok(String peer, {String renderer = '192.168.1.20', int prefix = 24}) =>
        castPeerAdmissible(
          InternetAddress(peer),
          renderer: InternetAddress(renderer),
          bind: bind,
          bindPrefix: prefix,
        );

    test('a private IPv4 on the bind subnet is admitted', () {
      expect(ok('192.168.1.31'), isTrue);
      expect(ok('192.168.1.254'), isTrue);
    });

    test('the bind address, network and broadcast addresses are refused', () {
      expect(ok('192.168.1.89'), isFalse);
      expect(ok('192.168.1.0'), isFalse);
      expect(ok('192.168.1.255'), isFalse);
      // A /31 has no network or broadcast address.
      expect(ok('192.168.1.88', prefix: 31), isTrue);
    });

    test('public, IPv6, mapped and off-subnet addresses are refused', () {
      expect(ok('8.8.8.8'), isFalse);
      expect(ok('100.64.0.9'), isFalse);
      expect(ok('::1'), isFalse);
      expect(ok('fd00::1'), isFalse);
      expect(ok('::ffff:192.168.1.31'), isFalse);
      expect(ok('192.168.2.31'), isFalse);
      expect(ok('10.0.0.5'), isFalse);
    });

    test('loopback and link-local follow the renderer', () {
      expect(ok('127.0.0.2'), isFalse);
      expect(ok('169.254.3.4'), isFalse);
      expect(
        castPeerAdmissible(
          InternetAddress('127.0.0.2'),
          renderer: InternetAddress.loopbackIPv4,
          bind: InternetAddress.loopbackIPv4,
          bindPrefix: 8,
        ),
        isTrue,
      );
      expect(
        castPeerAdmissible(
          InternetAddress('169.254.3.4'),
          renderer: InternetAddress('169.254.1.1'),
          bind: InternetAddress('169.254.1.2'),
          bindPrefix: 16,
        ),
        isTrue,
      );
    });

    test("the renderer's own subnet vouches for nothing", () {
      // Renderer behind a router on 10.1.1.0/24, phone on 192.168.1.0/24.
      expect(ok('10.1.1.7', renderer: '10.1.1.20'), isFalse);
      expect(ok('192.168.1.31', renderer: '10.1.1.20'), isTrue);
    });

    test('an unknown prefix admits nothing', () {
      expect(ok('192.168.1.31', prefix: 0), isFalse);
    });
  });
}
