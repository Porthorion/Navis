import 'package:navis/src/features/casting/data/station_stream_resolver.dart'
    show StationNotCastable;
import 'package:navis/src/features/casting/data/upnp/format_match.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart'
    show TrackMeta;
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

/// The 4th `protocolInfo` field of a DLNA track: `DLNA.ORG_PN` when [format]
/// has one, `OP=01` only for a [ranged] source with a known [duration] (`00`
/// otherwise) and the pinned flags. The cast media server echoes this very
/// string as its `contentFeatures.dlna.org` response header (Samsung
/// renderers ignore Seek without it), so DIDL and header cannot disagree.
String dlnaFeatures(
  FormatMatch format, {
  required bool ranged,
  required Duration? duration,
}) => [
  if (format.dlnaProfile != null) 'DLNA.ORG_PN=${format.dlnaProfile}',
  'DLNA.ORG_OP=${ranged && duration != null ? '01' : '00'}',
  'DLNA.ORG_FLAGS=$dlnaAudioFlags',
].join(';');

/// DIDL-Lite for one track, ready to pass as `CurrentURIMetaData` /
/// `NextURIMetaData` (the SOAP layer escapes it again). `protocolInfo` comes
/// from the matched sink entry: `DLNA.ORG_PN` when it has one, `OP=01` only
/// for a [ranged] source (`00` otherwise) and the pinned flags; with
/// [plainProtocolInfo] (the `plain_protocol_info` flag) it is
/// `http-get:*:<mime>:*`. Non-ASCII is written as numeric character
/// references so renderers with a Latin-1 default cannot mangle it. A null
/// [duration] is a live station: `audioBroadcast`, no `duration`, and the
/// caller passes `ranged: false` (`OP=00`; the pinned flags carry no byte or
/// time seek). A [meta] with values adds, after `upnp:album`, an
/// `upnp:artist role="AlbumArtist"` (only when it differs from [artist]),
/// `upnp:originalTrackNumber`, `upnp:genre` and `dc:date` (`YYYY-01-01`);
/// without it the output is exactly the plain track. [leanDidl] strips them.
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
  TrackMeta? meta,
}) {
  final info = plainProtocolInfo
      ? '*'
      : dlnaFeatures(format, ranged: ranged, duration: duration);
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
  final extra = _metaElements(meta, artist: optional(artist));
  if (duration == null || extra.isNotEmpty) {
    // MusicTrack always writes both: edit the parsed tree, not the text.
    final doc = XmlDocument.parse(xml);
    if (duration == null) {
      doc.findAllElements('res').single.removeAttribute('duration');
      doc.findAllElements('upnp:class').single.innerText =
          'object.item.audioItem.audioBroadcast';
    }
    if (extra.isNotEmpty) {
      final album = doc.findAllElements('upnp:album').single;
      final parent = album.parent! as XmlElement;
      parent.children.insertAll(parent.children.indexOf(album) + 1, extra);
    }
    xml = doc.toXmlString();
  }
  return _asciiXml(
    xml
        // MusicTrack writes empty elements for absent optional fields.
        .replaceAll('<upnp:artist/>', '')
        .replaceAll('<upnp:albumArtURI/>', '')
        // Illegal raw in XML text; the package only escapes & and <.
        .replaceAll(']]>', ']]&gt;'),
  );
}

/// The enrichment elements of [meta] (empty when it has nothing usable).
/// Values go through [_clean]; the tree serialiser escapes them.
List<XmlElement> _metaElements(TrackMeta? meta, {required String? artist}) {
  if (meta == null) return const [];
  XmlElement el(
    String name,
    String text, [
    Map<String, String> attrs = const {},
  ]) => XmlElement(
    XmlName.qualified(name),
    [
      for (final a in attrs.entries)
        XmlAttribute(XmlName.qualified(a.key), a.value),
    ],
    [XmlText(text)],
  );
  String? text(String? s) => _clean(s).trim().isEmpty ? null : _clean(s).trim();
  final albumArtist = text(meta.albumArtist);
  final genre = text(meta.genre);
  final track = meta.track;
  final year = meta.year;
  return [
    if (albumArtist != null && albumArtist != artist?.trim())
      el('upnp:artist', albumArtist, {'role': 'AlbumArtist'}),
    if (track != null && track > 0) el('upnp:originalTrackNumber', '$track'),
    if (genre != null) el('upnp:genre', genre),
    if (year != null && year > 0 && year < 10000)
      el('dc:date', '${year.toString().padLeft(4, '0')}-01-01'),
  ];
}

// The four elements [_metaElements] adds, as the serialiser writes them.
final _richElements = RegExp(
  '<upnp:artist role="AlbumArtist">[^<]*</upnp:artist>'
  '|<upnp:originalTrackNumber>[^<]*</upnp:originalTrackNumber>'
  '|<upnp:genre>[^<]*</upnp:genre>'
  '|<dc:date>[^<]*</dc:date>',
);

/// [didl] without the enrichment [buildTrackDidl] adds for a `meta`: the
/// fallback for a renderer that rejects the richer DIDL. A no-op (same
/// string) on DIDL built without it.
String leanDidl(String didl) => didl.replaceAll(_richElements, '');

/// Non-ASCII as numeric character references (see [buildTrackDidl]).
String _asciiXml(String xml) {
  final out = StringBuffer();
  for (final r in xml.runes) {
    if (r < 0x80) {
      out.writeCharCode(r);
    } else {
      out.write('&#x${r.toRadixString(16).toUpperCase()};');
    }
  }
  return out.toString();
}

// What a Sonos radio entry can play: MP3 and AAC (plan decision 7).
const _sonosRadioMimes = {
  'audio/mpeg',
  'audio/mp3',
  'audio/aac',
  'audio/aacp',
  'audio/x-aac',
};

/// The metadata of a Sonos radio entry (SoCo's `play_uri` template: a
/// `R:0/0/0` broadcast item with the TuneIn service descriptor), passed as
/// `CurrentURIMetaData` next to an `x-rincon-mp3radio://` URI. Sonos plays MP3
/// and AAC streams only: any other [mime] (FLAC, Opus, ...) throws
/// [StationNotCastable], and so must the caller's presenter before it
/// registers a relay.
String buildBroadcastDidl({required String title, required String mime}) {
  if (!_sonosRadioMimes.contains(mime.split(';').first.trim().toLowerCase())) {
    throw StationNotCastable('sonos plays mp3 and aac stations only: $mime');
  }
  final text = _clean(title)
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
  return _asciiXml(
    [
      '<DIDL-Lite xmlns:dc="http://purl.org/dc/elements/1.1/" ',
      'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" ',
      'xmlns:r="urn:schemas-rinconnetworks-com:metadata-1-0/" ',
      'xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/">',
      '<item id="R:0/0/0" parentID="R:0/0" restricted="true">',
      '<dc:title>$text</dc:title>',
      '<upnp:class>object.item.audioItem.audioBroadcast</upnp:class>',
      // inferred (SoCo play_uri, unverified on hardware): the `SA_RINCON65031_`
      // service id below.
      '<desc id="cdudn" nameSpace="urn:schemas-rinconnetworks-com:metadata-1-0/">',
      'SA_RINCON65031_</desc></item></DIDL-Lite>',
    ].join(),
  );
}
