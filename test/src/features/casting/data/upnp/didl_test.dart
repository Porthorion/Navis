// ignore_for_file: missing_whitespace_between_adjacent_strings, XML fixtures are written as adjacent literals.

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/upnp/didl.dart';
import 'package:navis/src/features/casting/data/upnp/format_match.dart';
import 'package:xml/xml.dart';

const _flac = FormatMatch(mime: 'audio/x-flac', dlnaProfile: null);
const _mp3 = FormatMatch(mime: 'audio/mpeg', dlnaProfile: 'MP3');

String build({
  FormatMatch format = _flac,
  bool ranged = true,
  bool plain = false,
  String title = 'Song',
  String? artist = 'Artist',
  String uri = 'http://192.168.1.2:8000/s/abc?x=1&y=2',
  String? art = 'http://192.168.1.2:8000/a/abc?x=1&y=2',
}) => buildTrackDidl(
  id: '7',
  uri: uri,
  title: title,
  artist: artist,
  album: 'Album',
  duration: const Duration(minutes: 3, seconds: 5),
  artUri: art,
  format: format,
  ranged: ranged,
  plainProtocolInfo: plain,
);

String protocolInfoOf(String didl) =>
    XmlDocument.parse(didl)
        .findAllElements('res')
        .single
        .getAttribute('protocolInfo')!;

void main() {
  test('golden: DLNA on, ranged, with profile', () {
    expect(
      build(format: _mp3),
      '<DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" '
      'xmlns:dc="http://purl.org/dc/elements/1.1/" '
      'xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" '
      'xmlns:sec="http://www.sec.co.kr/">'
      '<item id="7" parentID="" restricted="1">'
      '<dc:title>Song</dc:title>'
      '<upnp:class>object.item.audioItem.musicTrack</upnp:class>'
      '<upnp:artist>Artist</upnp:artist>'
      '<upnp:album>Album</upnp:album>'
      '<upnp:albumArtURI>http://192.168.1.2:8000/a/abc?x=1&amp;y=2'
      '</upnp:albumArtURI>'
      '<res protocolInfo="http-get:*:audio/mpeg:DLNA.ORG_PN=MP3;'
      'DLNA.ORG_OP=01;DLNA.ORG_FLAGS=01700000000000000000000000000000" '
      'duration="00:03:05">http://192.168.1.2:8000/s/abc?x=1&amp;y=2</res>'
      '</item></DIDL-Lite>',
    );
  });

  test('DLNA on without a profile omits DLNA.ORG_PN', () {
    expect(
      protocolInfoOf(build()),
      'http-get:*:audio/x-flac:DLNA.ORG_OP=01;'
      'DLNA.ORG_FLAGS=01700000000000000000000000000000',
    );
  });

  test('unranged source advertises OP=00', () {
    expect(
      protocolInfoOf(build(ranged: false, format: _mp3)),
      'http-get:*:audio/mpeg:DLNA.ORG_PN=MP3;DLNA.ORG_OP=00;'
      'DLNA.ORG_FLAGS=01700000000000000000000000000000',
    );
  });

  test('plain_protocol_info: no DLNA fields at all', () {
    expect(
      protocolInfoOf(build(plain: true, format: _mp3)),
      'http-get:*:audio/mpeg:*',
    );
  });

  test('& and markup in text round-trip through the parser', () {
    final didl = build(title: 'Rock & <Roll> "x"', artist: 'A&B');
    final doc = XmlDocument.parse(didl);

    expect(
      doc.findAllElements('dc:title').single.innerText,
      'Rock & <Roll> "x"',
    );
    expect(doc.findAllElements('upnp:artist').single.innerText, 'A&B');
    expect(didl, contains('Rock &amp; &lt;Roll>'));
  });

  test('a CDATA terminator in text cannot appear raw', () {
    final didl = build(title: 'a ]]> b');

    expect(didl, isNot(contains(']]>')));
    expect(
      XmlDocument.parse(didl).findAllElements('dc:title').single.innerText,
      'a ]]> b',
    );
  });

  test('absent artist and art leave no empty elements', () {
    final didl = build(artist: null, art: null);

    expect(didl, isNot(contains('<upnp:artist')));
    expect(didl, isNot(contains('albumArtURI')));
  });

  test('non-ASCII is numeric-escaped and decodes back', () {
    const title = 'Élan 東京 \u{1F3B5}';
    final didl = build(title: title);

    expect(didl.runes.every((r) => r < 0x80), isTrue);
    expect(didl, contains('&#xC9;lan'));
    expect(didl, contains('&#x1F3B5;'));
    expect(
      XmlDocument.parse(didl).findAllElements('dc:title').single.innerText,
      title,
    );
  });

  test('control characters invalid in XML are dropped', () {
    final didl = build(title: 'a\u0000b\u0007c\td');

    expect(
      XmlDocument.parse(didl).findAllElements('dc:title').single.innerText,
      'abc\td',
    );
  });

  test('survives being escaped into a SOAP argument and back', () {
    final didl = build(title: 'Café & Co');
    final soap = XmlBuilder()..element('CurrentURIMetaData', nest: didl);
    final text = soap.buildFragment().firstChild!.innerText;

    expect(text, didl);
  });
}
