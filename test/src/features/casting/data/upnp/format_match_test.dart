import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/upnp/format_match.dart';
import 'package:upnp_client/upnp_client.dart';

List<ProtocolInfo> sink(List<String> entries) =>
    entries.map(ProtocolInfo.fromString).toList();

void main() {
  group('explicit sink entries', () {
    test('flac matches audio/x-flac and keeps the sink spelling', () {
      final match = matchFormat(
        sink(['http-get:*:audio/x-flac:*']),
        'audio/flac',
      );

      expect(match.transcode, isFalse);
      expect(match.mime, 'audio/x-flac');
    });

    test('suffix input and DLNA profile from the entry', () {
      final match = matchFormat(
        sink([
          'http-get:*:audio/mpeg:DLNA.ORG_PN=MP3;DLNA.ORG_OP=01;DLNA.ORG_FLAGS=0',
        ]),
        'mp3',
      );

      expect(match.transcode, isFalse);
      expect(match.mime, 'audio/mpeg');
      expect(match.dlnaProfile, 'MP3');
    });

    for (final (source, entry) in [
      ('flac', 'audio/flac'),
      ('audio/mp3', 'audio/mpeg'),
      ('m4a', 'audio/mp4'),
      ('audio/mp4', 'audio/x-m4a'),
      ('aac', 'audio/mp4'),
      ('opus', 'audio/ogg'),
      ('ogg', 'audio/vorbis'),
      ('wav', 'audio/x-wav'),
      ('audio/MPEG; charset=x', 'audio/mpeg'),
    ]) {
      test('$source matches $entry', () {
        final match = matchFormat(sink(['http-get:*:$entry:*']), source);

        expect(match.transcode, isFalse);
        expect(match.mime, entry);
      });
    }

    test('wav prefers a real wav entry over L16', () {
      final match = matchFormat(
        sink([
          'http-get:*:audio/L16;rate=44100;channels=2:*',
          'http-get:*:audio/x-wav:*',
        ]),
        'wav',
      );

      expect(match.mime, 'audio/x-wav');
    });

    test(
      'wav is a RIFF file, not raw L16 PCM: an L16-only sink transcodes',
      () {
        final match = matchFormat(
          sink(['http-get:*:audio/L16;rate=44100;channels=2:*']),
          'wav',
        );

        expect(match.transcode, isTrue);
        expect(match.mime, 'audio/mpeg');
      },
    );

    test('the audio/ filter is case-insensitive', () {
      final match = matchFormat(sink(['http-get:*:Audio/FLAC:*']), 'flac');

      expect(match.transcode, isFalse);
      expect(match.mime, 'Audio/FLAC');
    });

    test('a format the sink lacks is transcoded to its MP3 entry', () {
      final match = matchFormat(
        sink(['http-get:*:audio/mpeg:DLNA.ORG_PN=MP3']),
        'flac',
      );

      expect(match.transcode, isTrue);
      expect(match.mime, 'audio/mpeg');
      expect(match.dlnaProfile, 'MP3');
    });

    test('a profile with a CR/LF or non-Latin-1 character is dropped', () {
      for (final pn in ['FLAC\r\n\r\nINJECTED', 'FL\u20acAC', 'A B']) {
        final match = matchFormat(
          sink(['http-get:*:audio/flac:DLNA.ORG_PN=$pn;DLNA.ORG_OP=01']),
          'flac',
        );

        expect(match.transcode, isFalse, reason: pn);
        expect(match.dlnaProfile, isNull, reason: pn);
      }
    });

    test('non-http-get and non-audio entries do not count', () {
      final match = matchFormat(
        sink([
          'rtsp-rtp-udp:*:audio/flac:*',
          'http-get:*:video/mpeg:*',
          'http-get:*:audio/mpeg:*',
        ]),
        'flac',
      );

      expect(match.transcode, isTrue);
      expect(match.mime, 'audio/mpeg');
    });

    test('an unknown source format is transcoded', () {
      final match = matchFormat(sink(['http-get:*:audio/mpeg:*']), 'wma');

      expect(match.transcode, isTrue);
    });
  });

  group('wildcard sinks admit MP3 only', () {
    for (final wildcard in ['http-get:*:*:*', 'http-get:*:audio/*:*']) {
      test('$wildcard: mp3 direct, flac transcoded', () {
        final mp3 = matchFormat(sink([wildcard]), 'mp3');
        expect(mp3.transcode, isFalse);
        expect(mp3.mime, 'audio/mpeg');

        final flac = matchFormat(sink([wildcard]), 'flac');
        expect(flac.transcode, isTrue);
        expect(flac.mime, 'audio/mpeg');
      });
    }

    test('a sink with no audio entries is treated like an empty one', () {
      final video = sink(['http-get:*:video/mpeg:*', 'rtsp-rtp-udp:*:a/b:*']);

      expect(matchFormat(video, 'mp3').transcode, isFalse);
      expect(matchFormat(video, 'flac').transcode, isTrue);
    });

    test('an empty sink list (probe failed) is treated as a wildcard', () {
      expect(matchFormat(const [], 'mp3').transcode, isFalse);
      expect(matchFormat(const [], 'flac').transcode, isTrue);
    });
  });

  group('large gmrender-style sink list', () {
    // gmrender reports ~300 entries: many audio/video formats with
    // parameters, most of them irrelevant.
    List<ProtocolInfo> big({required bool withFlac}) => sink([
      for (var i = 0; i < 150; i++) 'http-get:*:video/x-fmt-$i:*',
      for (var i = 0; i < 120; i++)
        'http-get:*:audio/L16;rate=${8000 + i};channels=2:*',
      for (var i = 0; i < 20; i++) 'rtsp-rtp-udp:*:audio/vendor$i:*',
      if (withFlac) 'http-get:*:audio/x-flac:*',
      'http-get:*:audio/mpeg:*',
      for (var i = 0; i < 8; i++) 'http-get:*:application/x-$i:*',
    ]);

    test('has 300 entries and still finds flac at the tail', () {
      final list = big(withFlac: true);
      expect(list.length, 300);

      final match = matchFormat(list, 'flac');
      expect(match.transcode, isFalse);
      expect(match.mime, 'audio/x-flac');
    });

    test('without flac the same list transcodes', () {
      final list = big(withFlac: false);
      expect(list.length, 299);

      final match = matchFormat(list, 'flac');
      expect(match.transcode, isTrue);
      expect(match.mime, 'audio/mpeg');
    });
  });
}
