import 'package:navis/src/features/casting/data/upnp/format_match.dart';
import 'package:upnp_client/didl.dart' show MusicTrack;
import 'package:xml/xml.dart';

/// `DLNA.ORG_FLAGS` for streamed audio: streaming transfer mode, background
/// transfer, connection stalling and DLNA v1.5 (the value minidlna and most
/// servers send). Pinned, gmrender-measured only (tunable T).
const dlnaAudioFlags = '01700000000000000000000000000000';

// What XML 1.0 cannot carry: control characters, lone surrogates, U+FFFE/F.
final _invalidXml = RegExp(
  r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]'
  r'|[\uD800-\uDBFF](?![\uDC00-\uDFFF])'
  r'|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]',
);

String _clean(String? s) => s?.replaceAll(_invalidXml, '') ?? '';

/// DIDL-Lite for one track, ready to pass as `CurrentURIMetaData` /
/// `NextURIMetaData` (the SOAP layer escapes it again). `protocolInfo` comes
/// from the matched sink entry: `DLNA.ORG_PN` when it has one, `OP=01` only
/// for a [ranged] source (`00` otherwise) and the pinned flags; with
/// [plainProtocolInfo] (the `plain_protocol_info` flag) it is
/// `http-get:*:<mime>:*`. Non-ASCII is written as numeric character
/// references so renderers with a Latin-1 default cannot mangle it. A null
/// [duration] is a live station: `audioBroadcast`, no `duration`, and the
/// caller passes `ranged: false` (`OP=00`; the pinned flags carry no byte or
/// time seek).
String buildTrackDidl({
  required String id,
  required String uri,
  required String title,
  required String? artist,
  required String album,
  required Duration? duration,
  required String? artUri,
  required FormatMatch format,
  required bool ranged,
  bool plainProtocolInfo = false,
}) {
  final info = plainProtocolInfo
      ? '*'
      : [
          if (format.dlnaProfile != null) 'DLNA.ORG_PN=${format.dlnaProfile}',
          'DLNA.ORG_OP=${ranged && duration != null ? '01' : '00'}',
          'DLNA.ORG_FLAGS=$dlnaAudioFlags',
        ].join(';');
  String? optional(String? s) => _clean(s).isEmpty ? null : _clean(s);
  var xml = MusicTrack(
    id: _clean(id),
    uri: _clean(uri),
    title: _clean(title),
    artist: optional(artist),
    album: _clean(album),
    duration: duration ?? Duration.zero,
    artUri: optional(artUri),
    protocolInfo: 'http-get:*:${format.mime}:$info',
  ).toXml();
  if (duration == null) {
    // MusicTrack always writes both: edit the parsed tree, not the text.
    final doc = XmlDocument.parse(xml);
    doc.findAllElements('res').single.removeAttribute('duration');
    doc.findAllElements('upnp:class').single.innerText =
        'object.item.audioItem.audioBroadcast';
    xml = doc.toXmlString();
  }
  final out = StringBuffer();
  for (final r
      in xml
          // MusicTrack writes empty elements for absent optional fields.
          .replaceAll('<upnp:artist/>', '')
          .replaceAll('<upnp:albumArtURI/>', '')
          // Illegal raw in XML text; the package only escapes & and <.
          .replaceAll(']]>', ']]&gt;')
          .runes) {
    if (r < 0x80) {
      out.writeCharCode(r);
    } else {
      out.write('&#x${r.toRadixString(16).toUpperCase()};');
    }
  }
  return out.toString();
}
