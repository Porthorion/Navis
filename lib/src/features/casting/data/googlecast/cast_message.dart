// Vendored from dart_cast 0.8.1 (MIT, (c) AbdelazizMahdy), modified for
// Navis: the generated protobuf class is replaced by a hand codec. See
// LICENSE-dart_cast in this folder.
import 'dart:convert';
import 'dart:typed_data';

/// `CastMessage` of CASTV2 (`cast_channel.proto`), seven fields, encoded by
/// hand in protobuf wire format. Unknown fields are skipped on decode.
class CastMessage {
  const new({
    this.protocolVersion = 0,
    required this.sourceId,
    required this.destinationId,
    required this.namespace,
    this.payloadType = payloadString,
    this.payloadUtf8,
    this.payloadBinary,
  });

  /// A JSON text message, the only kind Cast control uses.
  new json({
    required this.sourceId,
    required this.destinationId,
    required this.namespace,
    required String payload,
  }) : protocolVersion = 0,
       payloadType = payloadString,
       payloadUtf8 = payload,
       payloadBinary = null;

  /// Throws [FormatException] on truncated or malformed input.
  factory decode(Uint8List data) {
    var pos = 0;
    int varint() {
      var result = 0;
      for (var shift = 0; shift < 64; shift += 7) {
        if (pos >= data.length) throw const FormatException('truncated');
        final b = data[pos++];
        result |= (b & 0x7f) << shift;
        if (b & 0x80 == 0) return result;
      }
      throw const FormatException('varint too long');
    }

    Uint8List chunk() {
      final len = varint();
      if (len < 0 || len > data.length - pos) {
        throw const FormatException('truncated');
      }
      pos += len;
      return Uint8List.sublistView(data, pos - len, pos);
    }

    var version = 0;
    var type = payloadString;
    String? source;
    String? destination;
    String? namespace;
    String? text;
    Uint8List? binary;
    while (pos < data.length) {
      final tag = varint();
      switch (tag) {
        case 8: // field 1, varint
          version = varint();
        case 18: // field 2, length-delimited
          source = utf8.decode(chunk());
        case 26:
          destination = utf8.decode(chunk());
        case 34:
          namespace = utf8.decode(chunk());
        case 40: // field 5, varint
          type = varint();
        case 50:
          text = utf8.decode(chunk());
        case 58:
          binary = Uint8List.fromList(chunk());
        default:
          switch (tag & 7) {
            case 0:
              varint();
            case 1:
              pos += 8;
            case 2:
              chunk();
            case 5:
              pos += 4;
            default:
              throw const FormatException('unsupported wire type');
          }
          if (pos > data.length) throw const FormatException('truncated');
      }
    }
    if (source == null || destination == null || namespace == null) {
      throw const FormatException('missing required field');
    }
    return CastMessage(
      protocolVersion: version,
      sourceId: source,
      destinationId: destination,
      namespace: namespace,
      payloadType: type,
      payloadUtf8: text,
      payloadBinary: binary,
    );
  }

  static const payloadString = 0;
  static const payloadBinaryType = 1;

  /// `CASTV2_1_0` is 0.
  final int protocolVersion;
  final String sourceId;
  final String destinationId;
  final String namespace;
  final int payloadType;
  final String? payloadUtf8;
  final Uint8List? payloadBinary;

  /// The payload as a JSON object, or null when it is not one (binary, empty,
  /// malformed or a non-object). Receivers are not trusted to send valid JSON.
  Map<String, dynamic>? get json {
    final text = payloadUtf8;
    if (text == null) return null;
    try {
      final decoded = jsonDecode(text);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  Uint8List encode() {
    final out = BytesBuilder(copy: false);
    void varint(int value) {
      var rest = value;
      while (rest > 0x7f) {
        out.addByte((rest & 0x7f) | 0x80);
        rest >>= 7;
      }
      out.addByte(rest);
    }

    void bytes(int field, List<int> data) {
      out.addByte(field << 3 | 2);
      varint(data.length);
      out.add(data);
    }

    // Required proto2 fields are always written, as protoc does.
    out.addByte(1 << 3);
    varint(protocolVersion);
    bytes(2, utf8.encode(sourceId));
    bytes(3, utf8.encode(destinationId));
    bytes(4, utf8.encode(namespace));
    out.addByte(5 << 3);
    varint(payloadType);
    if (payloadUtf8 != null) bytes(6, utf8.encode(payloadUtf8!));
    if (payloadBinary != null) bytes(7, payloadBinary!);
    return out.takeBytes();
  }
}
