import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/googlecast/cast_message.dart';
import 'package:navis/src/features/casting/data/googlecast/castv2_channel.dart';

const _dir = 'test/fixtures/casting/googlecast';

Uint8List _golden(String name) => File('$_dir/$name.bin').readAsBytesSync();

Future<List<CastMessage>> _parse(Iterable<List<int>> chunks) =>
    CastV2Channel.parseMessages(Stream.fromIterable(chunks)).toList();

Uint8List _frame(List<int> body) {
  final out = Uint8List(4 + body.length);
  ByteData.sublistView(out).setUint32(0, body.length);
  out.setRange(4, out.length, body);
  return out;
}

CastMessage _msg(String type) => CastMessage.json(
  sourceId: 'sender-0',
  destinationId: 'receiver-0',
  namespace: 'urn:x-cast:com.google.cast.tp.heartbeat',
  payload: '{"type":"$type"}',
);

void main() {
  group('golden frames (pychromecast protoc)', () {
    const names = [
      'connect',
      'get_status',
      'launch',
      'media_status',
      'ping',
      'pong',
      'queue_load',
      'receiver_status',
      'binary_payload',
    ];
    for (final name in names) {
      test('$name decodes and re-encodes byte-equal', () async {
        final bytes = _golden(name);
        final messages = await _parse([bytes]);
        expect(messages, hasLength(1));
        expect(CastV2Channel.frameMessage(messages.single), bytes);
      });
    }

    test('fields of ping.bin', () async {
      final m = (await _parse([_golden('ping')])).single;
      expect(m.protocolVersion, 0);
      expect(m.sourceId, 'sender-0');
      expect(m.destinationId, 'receiver-0');
      expect(m.namespace, 'urn:x-cast:com.google.cast.tp.heartbeat');
      expect(m.payloadType, CastMessage.payloadString);
      expect(m.json, {'type': 'PING'});
    });

    test('unknown_field.bin decodes with the unknown field skipped', () async {
      final m = (await _parse([_golden('unknown_field')])).single;
      expect(m.json, {'type': 'PING'});
      // Without the unknown field it is exactly ping.bin.
      expect(CastV2Channel.frameMessage(m), _golden('ping'));
    });

    test('binary_payload.bin keeps payload_binary', () async {
      final m = (await _parse([_golden('binary_payload')])).single;
      expect(m.payloadType, 1);
      expect(m.payloadBinary, [0, 1, 0xff]);
      expect(m.payloadUtf8, isNull);
      expect(m.json, isNull);
    });
  });

  group('decode', () {
    test('skips unknown fields of every wire type', () {
      final base = _msg('PING').encode();
      final extra = [
        ...[0x78, 0x01], // field 15 varint
        ...[0x79, 1, 2, 3, 4, 5, 6, 7, 8], // field 15 fixed64
        ...[0x7a, 2, 9, 9], // field 15 length-delimited
        ...[0x7d, 1, 2, 3, 4], // field 15 fixed32
      ];
      final m = CastMessage.decode(Uint8List.fromList([...extra, ...base]));
      expect(m.json, {'type': 'PING'});
    });

    test('skips an unknown multi-byte varint field before known fields', () {
      final base = _msg('PING').encode();
      // Field 15 varint, value 300 = 0xAC 0x02: two bytes, not one.
      final extra = [0x78, 0xac, 0x02];
      final m = CastMessage.decode(Uint8List.fromList([...extra, ...base]));
      expect(m.sourceId, 'sender-0');
      expect(m.destinationId, 'receiver-0');
      expect(m.json, {'type': 'PING'});
    });

    test('rejects truncated and malformed input', () {
      final ok = _msg('PING').encode();
      expect(
        () => CastMessage.decode(ok.sublist(0, ok.length - 3)),
        throwsFormatException,
      );
      expect(() => CastMessage.decode(Uint8List(0)), throwsFormatException);
      // Wire type 3 (start group) is not supported.
      expect(
        () => CastMessage.decode(Uint8List.fromList([...ok, 0x7b])),
        throwsFormatException,
      );
    });

    test('malformed or non-object JSON reads as null', () {
      CastMessage withPayload(String p) => CastMessage(
        sourceId: 'a',
        destinationId: 'b',
        namespace: 'c',
        payloadUtf8: p,
      );
      expect(withPayload('{nope').json, isNull);
      expect(withPayload('[1]').json, isNull);
      expect(withPayload('"x"').json, isNull);
      expect(withPayload('{"type":"PING"}').json, {'type': 'PING'});
    });
  });

  group('framing', () {
    final frames = [
      _golden('connect'),
      _golden('ping'),
      _golden('media_status'),
    ];

    test('byte-by-byte reads (header and body split)', () async {
      final all = [for (final f in frames) ...f];
      final messages = await _parse([
        for (final b in all) [b],
      ]);
      expect(messages, hasLength(3));
      expect(messages[1].json, {'type': 'PING'});
    });

    test('coalesced reads decode every frame', () async {
      final all = [for (final f in frames) ...f];
      expect(await _parse([all]), hasLength(3));
      // Chunk boundary in the middle of the second frame's header.
      final cut = frames[0].length + 2;
      expect(
        await _parse([all.sublist(0, cut), all.sublist(cut)]),
        hasLength(3),
      );
    });

    test(
      'a length header above 64 KiB ends the stream with an error',
      () async {
        final bad = Uint8List(4);
        ByteData.sublistView(bad).setUint32(0, 65537);
        final seen = <CastMessage>[];
        final stream = CastV2Channel.parseMessages(
          Stream.fromIterable([_golden('ping'), bad, _golden('pong')]),
        );
        await expectLater(
          stream.listen(seen.add).asFuture<void>(),
          throwsFormatException,
        );
        expect(seen, hasLength(1)); // the frame before it still arrived
      },
    );

    test('exactly 64 KiB is accepted', () async {
      CastMessage withPad(int n) => CastMessage(
        sourceId: 's',
        destinationId: 'd',
        namespace: 'n',
        payloadUtf8: 'x' * n,
      );
      // A 3-byte length varint replaces the 1-byte one of the empty payload.
      final pad =
          CastV2Channel.maxMessageBodySize - withPad(0).encode().length - 2;
      final big = withPad(pad);
      expect(big.encode().length, CastV2Channel.maxMessageBodySize);
      expect(await _parse([CastV2Channel.frameMessage(big)]), hasLength(1));
    });

    test('frameMessage refuses a body above 64 KiB', () {
      final big = CastMessage(
        sourceId: 's',
        destinationId: 'd',
        namespace: 'n',
        payloadUtf8: 'x' * 70000,
      );
      expect(() => CastV2Channel.frameMessage(big), throwsArgumentError);
    });

    test('an undecodable body is skipped and the next frame decodes', () async {
      final messages = await _parse([
        _frame([0xff, 0xff, 0xff]), // truncated varint
        _frame([0x0a, 0x7f]), // field 1 as length-delimited, too long
        _golden('pong'),
      ]);
      expect(messages, hasLength(1));
      expect(messages.single.json, {'type': 'PONG'});
    });

    test('a message missing required fields is skipped', () async {
      final messages = await _parse([
        _frame([8, 0, 40, 0]), // version + type only
        _golden('ping'),
      ]);
      expect(messages, hasLength(1));
    });
  });

  group('channel lifecycle', () {
    late ServerSocket server;
    late Socket peer;
    late Socket client;
    late CastV2Channel channel;

    setUp(() async {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final accepted = server.first;
      client = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
      peer = await accepted;
      channel = CastV2Channel.fromSocket(
        client,
        closeTimeout: const Duration(milliseconds: 200),
      );
    });
    tearDown(() async {
      peer.destroy();
      client.destroy();
      await server.close();
    });

    test(
      'an oversized length header errors the stream and closes the socket',
      () async {
        final errors = <Object>[];
        final done = Completer<void>();
        channel.inbound.listen(
          (_) {},
          onError: errors.add,
          onDone: done.complete,
        );
        final peerEof = peer.fold<int>(0, (n, c) => n + c.length);
        peer.add([0, 1, 0x11, 0x71]); // 70001 bytes
        await peer.flush();
        await done.future.timeout(const Duration(seconds: 5));
        expect(errors.single, isA<FormatException>());
        // The channel destroyed its socket: the peer sees end of stream.
        await peerEof.timeout(const Duration(seconds: 5));
      },
    );

    test('close is idempotent and closes socket and inbound', () async {
      final done = Completer<void>();
      channel.inbound.listen((_) {}, onDone: done.complete);
      final peerEof = peer.fold<int>(0, (n, c) => n + c.length);
      await channel.close();
      await channel.close();
      await done.future.timeout(const Duration(seconds: 5));
      await peerEof.timeout(const Duration(seconds: 5));
    });

    test('send after close is a no-op returning false', () async {
      expect(channel.send(_msg('PING')), isTrue);
      await channel.close();
      expect(channel.send(_msg('PING')), isFalse);
    });

    test('send on a dead socket does not throw or escape', () async {
      client.destroy();
      expect(() => channel.send(_msg('PING')), returnsNormally);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });

    test('close does not hang on a peer that never reads', () async {
      final big = CastMessage.json(
        sourceId: 'a',
        destinationId: 'b',
        namespace: 'c',
        payload: '{"p":"${'x' * 60000}"}',
      );
      for (var i = 0; i < 400; i++) {
        channel.send(big);
      }
      await channel.close().timeout(const Duration(seconds: 5));
    });
  });

  test('TLS channel round-trips against a self-signed receiver', () async {
    final context = SecurityContext()
      ..useCertificateChain('$_dir/test_cert.crt')
      ..usePrivateKeyBytes(File('$_dir/test_key.pem.txt').readAsBytesSync());
    final server = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      context,
    );
    addTearDown(server.close);
    final received = <String>[];
    server.listen((socket) {
      CastV2Channel.parseMessages(socket).listen((m) {
        received.add(m.json!['type'] as String);
        if (m.json!['type'] == 'PING') {
          socket.add(CastV2Channel.frameMessage(_msg('PONG')));
        }
      });
    });

    final channel = await CastV2Channel.connect('127.0.0.1', port: server.port);
    final inbound = channel.inbound.first;
    channel
      ..send(
        CastMessage.json(
          sourceId: 'sender-0',
          destinationId: 'receiver-0',
          namespace: 'urn:x-cast:com.google.cast.tp.connection',
          payload: jsonEncode({
            'type': 'CONNECT',
            'origin': <String, dynamic>{},
          }),
        ),
      )
      ..send(_msg('PING'));
    final pong = await inbound.timeout(const Duration(seconds: 5));
    expect(pong.json, {'type': 'PONG'});
    expect(received, ['CONNECT', 'PING']);
    await channel.close();
  });
}
