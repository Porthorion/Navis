import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/upnp/format_match.dart';
import 'package:upnp_client/upnp_client.dart';

List<ProtocolInfo> _sink(List<String> e) =>
    e.map(ProtocolInfo.fromString).toList();

void main() {
  // Sinks captured in evidence p0-probe (G9 192.168.1.54, gmrender 192.168.1.89).
  final g9 = _sink([
    'http-get:*:audio/L16:DLNA.ORG_PN=LPCM',
    'http-get:*:audio/mpeg:DLNA.ORG_PN=MP3',
    'http-get:*:audio/x-wav:*',
  ]);
  final gmrender = _sink([
    'http-get:*:audio/x-wav:*',
    'http-get:*:audio/x-wavpack:*',
  ]);

  for (final e in {'G9': g9, 'gmrender': gmrender}.entries) {
    test('${e.key} sink matches wav without transcoding', () {
      final m = matchFormat(e.value, 'wav');
      expect(m.transcode, isFalse);
      expect(m.mime, 'audio/x-wav');
    });
  }
}
