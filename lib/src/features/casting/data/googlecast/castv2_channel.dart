// Vendored from dart_cast 0.8.1 (MIT, (c) AbdelazizMahdy), modified for
// Navis: the protobuf class is the hand codec in cast_message.dart and the
// channel sits behind the [CastChannel] seam. See LICENSE-dart_cast.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:navis/src/features/casting/data/googlecast/cast_message.dart';

/// What the Cast session needs from a connection: decoded messages in, messages
/// out. The TLS socket is one implementation, tests use another.
abstract interface class CastChannel {
  /// Decoded messages. Ends with an error when the framing breaks and with
  /// done when the socket closes.
  Stream<CastMessage> get inbound;

  /// Queues [message]. Returns false, and does nothing, once the channel is
  /// closed or its socket is dead. Throws [ArgumentError] for an oversized
  /// message (a caller bug).
  bool send(CastMessage message);

  Future<void> close();
}

/// A TLS connection to a Cast receiver with 4-byte length-prefixed framing.
class CastV2Channel implements CastChannel {
  /// [closeTimeout] bounds the flush in [close].
  new fromSocket(
    this._socket, {
    this.closeTimeout = const Duration(seconds: 2),
  }) {
    _subscription = parseMessages(_socket).listen(
      (message) {
        if (!_controller.isClosed) _controller.add(message);
      },
      onError: (Object error, StackTrace stack) {
        // A broken stream cannot resync: drop the connection ourselves.
        if (!_controller.isClosed) _controller.addError(error, stack);
        _socket.destroy();
      },
      onDone: _controller.close,
    );
    // Async write errors surface here, not at add(): route them to inbound.
    unawaited(
      _socket.done.then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          if (!_controller.isClosed) _controller.addError(error, stack);
          unawaited(_controller.close());
        },
      ),
    );
  }

  /// Opens TLS to [host]:[port] (8009 by default).
  ///
  /// Trust model: receivers present self-signed certificates and we accept any
  /// of them, as dart_cast does, and skip device authentication. Anyone on the
  /// LAN can impersonate a receiver; same trust as UPnP. Documented, not
  /// mitigated.
  static Future<CastV2Channel> connect(
    String host, {
    int port = 8009,
    Duration tlsTimeout = const Duration(seconds: 10),
  }) async {
    final tcp = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 5),
    );
    // A peer that accepts TCP but stalls TLS is not a receiver. The manual
    // probe passes a short cap so it can tell that from an unreachable host;
    // sessions keep a generous one for slow receivers.
    // `secure` takes over [tcp]: destroying [tcp] afterwards is a no-op.
    final handshake = SecureSocket.secure(
      tcp,
      host: host,
      onBadCertificate: (_) => true,
    );
    try {
      final socket = await handshake.timeout(tlsTimeout);
      return CastV2Channel.fromSocket(socket);
    } on TimeoutException {
      // A handshake that completes after the cap is closed here.
      // ponytail: one that never completes keeps its fd until the peer
      // closes (dart:io cannot cancel a running handshake); a raw-socket
      // dial that closes the fd is the upgrade if stalled ports pile up.
      unawaited(handshake.then((s) => s.destroy(), onError: (Object _) {}));
      throw const HandshakeException('TLS stalled');
    }
  }

  final Socket _socket;
  final Duration closeTimeout;
  bool _closed = false;
  final _controller = StreamController<CastMessage>.broadcast();
  late final StreamSubscription<CastMessage> _subscription;

  /// Largest message body CASTV2 allows. Receivers drop bigger frames, and a
  /// bigger length header on the read side means the stream is corrupt.
  static const maxMessageBodySize = 65536;

  @override
  Stream<CastMessage> get inbound => _controller.stream;

  @override
  bool send(CastMessage message) {
    final frame = frameMessage(message);
    if (_closed) return false;
    try {
      _socket.add(frame);
      return true;
    } on Object {
      return false; // socket already closed or destroyed
    }
  }

  /// Waits at most [closeTimeout] for queued bytes (a CLOSE message) to go
  /// out, then destroys the socket. Idempotent.
  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _socket.flush().timeout(closeTimeout);
    } on Object {
      // Stalled or already broken peer: destroy below.
    } finally {
      _socket.destroy();
      // Not awaited: cancelling the async* parser can wait on the socket.
      unawaited(_subscription.cancel());
      await _controller.close();
    }
  }

  /// The 4-byte big-endian length followed by the encoded [message].
  /// Throws [ArgumentError] above [maxMessageBodySize].
  static Uint8List frameMessage(CastMessage message) {
    final body = message.encode();
    if (body.length > maxMessageBodySize) {
      throw ArgumentError(
        'Cast message is ${body.length} bytes; CASTV2 allows at most '
        '$maxMessageBodySize',
      );
    }
    final frame = Uint8List(4 + body.length);
    ByteData.sublistView(frame).setUint32(0, body.length);
    frame.setRange(4, frame.length, body);
    return frame;
  }

  /// Splits [source] into messages, whatever the chunking. A body that does
  /// not decode is skipped (the length still says where the next frame
  /// starts); a length header above [maxMessageBodySize] ends the stream with
  /// a [FormatException], since the framing cannot resync.
  static Stream<CastMessage> parseMessages(Stream<List<int>> source) async* {
    var buffer = Uint8List(0);
    await for (final chunk in source) {
      buffer = Uint8List.fromList([...buffer, ...chunk]);
      var offset = 0;
      while (buffer.length - offset >= 4) {
        final length = ByteData.sublistView(buffer).getUint32(offset);
        if (length > maxMessageBodySize) {
          throw FormatException(
            'Cast frame announces $length bytes; CASTV2 allows at most '
            '$maxMessageBodySize',
          );
        }
        if (buffer.length - offset < 4 + length) break;
        final body = Uint8List.sublistView(
          buffer,
          offset + 4,
          offset + 4 + length,
        );
        offset += 4 + length;
        CastMessage? message;
        try {
          message = CastMessage.decode(body);
        } on FormatException {
          continue;
        }
        yield message;
      }
      buffer = Uint8List.sublistView(buffer, offset);
    }
  }
}
