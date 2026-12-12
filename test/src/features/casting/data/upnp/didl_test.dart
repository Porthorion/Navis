// ignore_for_file: missing_whitespace_between_adjacent_strings, XML fixtures are written as adjacent literals.

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/station_stream_resolver.dart';
import 'package:navis/src/features/casting/data/upnp/didl.dart';
import 'package:navis/src/features/casting/data/upnp/format_match.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart'
    show TrackMeta;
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
  String id = '7',
  TrackMeta? meta,
  Duration? duration = const Duration(minutes: 3, seconds: 5),
}) => buildTrackDidl(
  meta: meta,
  id: id,
  uri: uri,
  title: title,
  artist: artist,
  album: 'Album',
  duration: duration,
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

  test('every string is cleaned of XML-illegal characters', () {
    const bad = 'a\u0000b\uD800c\uDC00d\uFFFEe\uFFFFf\u{1F3B5}';
    final didl = build(
      id: bad,
      title: bad,
      artist: bad,
      uri: 'http://h/$bad',
      art: 'http://h/a$bad',
    );

    // Raw output: no reference to a char XML 1.0 forbids, and it parses.
    for (final m in RegExp('&#x([0-9A-F]+);').allMatches(didl)) {
      final c = int.parse(m[1]!, radix: 16);
      expect(
        c == 0x9 ||
            c == 0xA ||
            c == 0xD ||
            (c >= 0x20 && c <= 0xD7FF) ||
            (c >= 0xE000 && c <= 0xFFFD) ||
            (c >= 0x10000 && c <= 0x10FFFF),
        isTrue,
        reason: 'illegal reference ${m[0]}',
      );
    }
    final doc = XmlDocument.parse(didl);
    expect(
      doc.findAllElements('item').single.getAttribute('id'),
      'abcdef\u{1F3B5}',
    );
    expect(
      doc.findAllElements('res').single.innerText,
      'http://h/abcdef\u{1F3B5}',
    );
    expect(
      doc.findAllElements('upnp:albumArtURI').single.innerText,
      'http://h/aabcdef\u{1F3B5}',
    );
  });

  test('survives being escaped into a SOAP argument and back', () {
    final didl = build(title: 'Café & Co');
    final soap = XmlBuilder()..element('CurrentURIMetaData', nest: didl);
    final text = soap.buildFragment().firstChild!.innerText;

    expect(text, didl);
  });

  test('live item: no duration, OP=00, audioBroadcast, art kept', () {
    final didl = buildTrackDidl(
      id: 'radio:1',
      uri: 'http://192.168.1.2:8000/c/t/k.mp3',
      title: 'Station',
      artist: null,
      album: '',
      duration: null,
      artUri: 'http://192.168.1.2:8000/a/abc',
      format: _mp3,
      ranged: false,
    );
    final doc = XmlDocument.parse(didl);
    final res = doc.findAllElements('res').single;
    expect(res.getAttribute('duration'), isNull);
    expect(
      res.getAttribute('protocolInfo'),
      'http-get:*:audio/mpeg:DLNA.ORG_PN=MP3;DLNA.ORG_OP=00;'
      'DLNA.ORG_FLAGS=01700000000000000000000000000000',
    );
    expect(didl, contains('<upnp:class>object.item.audioItem.audioBroadcast'));
    expect(didl, isNot(contains('musicTrack')));
    expect(didl, contains('<dc:title>Station</dc:title>'));
    expect(didl, contains('albumArtURI'));
  });

  test('live item keeps a title that looks like the duration attribute', () {
    const title = 'A duration="00:00:00" audioItem.musicTrack';
    final didl = buildTrackDidl(
      id: 'radio:1',
      uri: 'http://h/s.mp3',
      title: title,
      artist: null,
      album: '',
      duration: null,
      artUri: null,
      format: _mp3,
      ranged: false,
    );
    final doc = XmlDocument.parse(didl);
    expect(doc.findAllElements('dc:title').single.innerText, title);
    expect(doc.findAllElements('res').single.getAttribute('duration'), isNull);
    expect(didl, contains('audioBroadcast'));
  });

  group('broadcast DIDL (Sonos radio)', () {
    test('the SoCo broadcast item: R:0/0/0, audioBroadcast, no res', () {
      final didl = buildBroadcastDidl(title: 'Radio Nova', mime: 'audio/mpeg');
      final doc = XmlDocument.parse(didl);
      final item = doc.findAllElements('item').single;
      expect(item.getAttribute('id'), 'R:0/0/0');
      expect(item.getAttribute('parentID'), 'R:0/0');
      expect(item.getAttribute('restricted'), 'true');
      expect(
        doc.findAllElements('upnp:class').single.innerText,
        'object.item.audioItem.audioBroadcast',
      );
      expect(doc.findAllElements('dc:title').single.innerText, 'Radio Nova');
      expect(doc.findAllElements('res'), isEmpty);
    });

    test(
      'the title is escaped, control characters dropped, non-ASCII numeric',
      () {
        final didl = buildBroadcastDidl(
          title: 'A&B <Caf\u00e9>\u0001',
          mime: 'audio/aac',
        );
        expect(didl, contains('A&amp;B &lt;Caf&#xE9;&gt;'));
        expect(didl.runes.every((r) => r < 0x80), isTrue);
        expect(
          XmlDocument.parse(didl).findAllElements('dc:title').single.innerText,
          'A&B <Caf\u00e9>',
        );
      },
    );

    test('Sonos plays MP3 and AAC stations only', () {
      for (final ok in [
        'audio/mpeg',
        'audio/mp3',
        'audio/aacp',
        'AUDIO/AAC; x=y',
      ]) {
        buildBroadcastDidl(title: 't', mime: ok);
      }
      for (final bad in [
        'audio/flac',
        'audio/x-flac',
        'audio/ogg',
        'audio/opus',
        '',
      ]) {
        expect(
          () => buildBroadcastDidl(title: 't', mime: bad),
          throwsA(isA<StationNotCastable>()),
        );
      }
    });
  });

  group('track metadata and leanDidl', () {
    const full = (
      albumArtist: 'Various',
      track: 4,
      disc: 2,
      year: 1999,
      genre: 'Rock',
    );

    test('adds the elements after upnp:album, before albumArtURI', () {
      final didl = build(meta: full);
      expect(
        didl,
        contains(
          '<upnp:artist>Artist</upnp:artist>'
          '<upnp:album>Album</upnp:album>'
          '<upnp:artist role="AlbumArtist">Various</upnp:artist>'
          '<upnp:originalTrackNumber>4</upnp:originalTrackNumber>'
          '<upnp:genre>Rock</upnp:genre>'
          '<dc:date>1999-01-01</dc:date>'
          '<upnp:albumArtURI>',
        ),
      );
    });

    test('no meta, or an empty one: byte-identical to today', () {
      final plain = build();
      const empty = (
        albumArtist: null,
        track: null,
        disc: null,
        year: null,
        genre: null,
      );
      expect(build(meta: empty), plain);
      const zeros = (albumArtist: ' ', track: 0, disc: 1, year: 0, genre: '');
      expect(build(meta: zeros), plain);
    });

    test('no AlbumArtist role when it differs only by whitespace', () {
      final didl = build(
        artist: ' Artist ',
        meta: (
          albumArtist: 'Artist',
          track: null,
          disc: null,
          year: null,
          genre: null,
        ),
      );
      expect(didl, isNot(contains('AlbumArtist')));
    });

    test('dc:date only for years 1..9999', () {
      for (final y in [0, -5, 12345]) {
        expect(
          build(
            meta: (
              albumArtist: null,
              track: null,
              disc: null,
              year: y,
              genre: null,
            ),
          ),
          isNot(contains('dc:date')),
        );
      }
    });

    test('no AlbumArtist role when it equals the track artist', () {
      final didl = build(
        meta: (
          albumArtist: 'Artist',
          track: 1,
          disc: null,
          year: null,
          genre: null,
        ),
      );
      expect(didl, isNot(contains('role=')));
      expect(didl, contains('<upnp:originalTrackNumber>1<'));
    });

    test('escapes and ASCII-encodes new values', () {
      final didl = build(
        meta: (
          albumArtist: 'A&B <\u00c9>',
          track: null,
          disc: null,
          year: null,
          genre: 'R&B "soul" ]]> \u00e9',
        ),
      );
      expect(didl, matches(RegExp(r'^[\x00-\x7F]*$')));
      final doc = XmlDocument.parse(didl);
      expect(doc.findAllElements('upnp:artist').last.innerText, 'A&B <\u00c9>');
      expect(
        doc.findAllElements('upnp:genre').single.innerText,
        'R&B "soul" ]]> \u00e9',
      );
      expect(didl, isNot(contains(']]>')));
    });

    test('live DIDL is unchanged: no meta elements', () {
      expect(
        build(duration: null, meta: null),
        isNot(contains('originalTrackNumber')),
      );
      expect(leanDidl(build(duration: null)), build(duration: null));
    });

    test('leanDidl strips exactly the additions and is a no-op otherwise', () {
      expect(leanDidl(build(meta: full)), build());
      expect(leanDidl(build(meta: full, format: _mp3)), build(format: _mp3));
      final plain = build();
      expect(leanDidl(plain), plain);
      expect(leanDidl(''), '');
      expect(leanDidl('didl1'), 'didl1');
    });
  });
}
