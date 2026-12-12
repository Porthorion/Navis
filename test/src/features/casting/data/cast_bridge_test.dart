import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/upnp/format_match.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart'
    show TrackMeta;
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:upnp_client/upnp_client.dart' show ProtocolInfo;

import 'upnp_cast_controller_test.dart' show FakeSession;

class _ArtSession extends FakeSession {
  @override
  Uri registerArt(File file, {String mime = 'image/jpeg'}) =>
      Uri.parse('http://192.168.1.2:9/art/${file.uri.pathSegments.last}');

  @override
  Future<CastSourceRegistration> registerQueueSource(
    IndexedAudioSource source, {
    MediaItem? tag,
  }) async =>
      CastSourceRegistered(Uri.parse('http://192.168.1.2:9/s/t/1.flac'));
}

final _sink = [
  for (final m in ['flac', 'mpeg', 'mp4', 'aac', 'wav'])
    ProtocolInfo.fromString('http-get:*:audio/$m:*'),
];

MediaItem _item({
  String? format,
  int? rate,
  int? bitRate,
  Map<String, Object?> more = const {},
}) => MediaItem(
  id: 'song',
  title: 'Song',
  extras: {
    'resolvedFormat': ?format,
    'resolvedSampleRate': ?rate,
    'resolvedBitRate': ?bitRate,
    ...more,
  },
);

AudioSource _source(MediaItem item, [String ext = 'flac']) => AudioSource.uri(
  Uri.parse('https://srv/rest/stream.view?id=song.$ext'),
  tag: item,
);

UpnpSourceBridge _bridge({
  bool cast = true,
  FakeSession? session,
  Uri? Function(MediaItem)? directArt,
  Future<File?> Function(MediaItem)? artFile,
  Future<TrackMeta?> Function(MediaItem)? trackMeta,
  bool direct = false,
}) => UpnpSourceBridge(
  session: direct ? null : session ?? FakeSession(),
  sink: _sink,
  alwaysTranscodeMp3: false,
  plainProtocolInfo: false,
  mp3Url: (_) => Uri.parse('https://srv/rest/stream.view?id=song&format=mp3'),
  directUrl: direct
      ? (item, {required mp3}) => Uri.parse('http://srv/d')
      : null,
  directArt: directArt,
  artFile: artFile,
  trackMeta: trackMeta,
  cast: cast,
);

void main() {
  test('castNeedsMp3 converts what a Cast receiver cannot decode', () {
    bool n(String mime, {String? format, int? rate, int? bitRate}) =>
        castNeedsMp3(
          mime: mime,
          format: format,
          sampleRate: rate,
          bitRate: bitRate,
        );
    expect(n('audio/x-alac', format: 'alac'), isTrue);
    expect(n('audio/mp4', format: 'm4a', bitRate: 900), isTrue);
    expect(n('audio/opus', format: 'opus'), isTrue);
    expect(n('audio/ogg', format: 'ogg'), isTrue);
    expect(n('audio/ogg'), isTrue);
    expect(n('audio/x-vorbis'), isTrue);
    expect(n('audio/flac', format: 'flac', rate: 192000), isTrue);
    expect(n('audio/flac', format: 'flac', rate: 96000), isFalse);
    expect(n('audio/flac', format: 'flac'), isFalse);
    expect(n('audio/mp4', format: 'm4a', bitRate: 256), isFalse);
    expect(n('audio/mp4', format: 'm4a'), isFalse);
    expect(n('audio/mpeg', format: 'mp3', bitRate: 320), isFalse);
    expect(n('audio/wav', format: 'wav', rate: 48000), isFalse);
  });

  test('castSinkProtocols matches audio/ogg; an Ogg song still goes MP3', () {
    expect(matchFormat(castSinkProtocols, 'audio/ogg').transcode, isFalse);
    expect(matchFormat(castSinkProtocols, 'audio/flac').transcode, isFalse);
    expect(castNeedsMp3(mime: 'audio/ogg', format: 'ogg'), isTrue);
  });

  group('UpnpSourceBridge.map with cast', () {
    RemoteMedia map(MediaItem item, {bool cast = true}) =>
        _bridge(cast: cast).map(_source(item));

    test('converted sources become a non-ranged MP3', () {
      for (final item in [
        _item(format: 'alac'),
        _item(format: 'm4a', bitRate: 900),
        _item(format: 'opus'),
        _item(format: 'flac', rate: 192000),
      ]) {
        final media = map(item);
        expect(media.mime, 'audio/mpeg', reason: '${item.extras}');
        expect(media.ranged, isFalse);
      }
    });

    test('kept sources are unchanged', () {
      final kept = _item(format: 'flac', rate: 96000);
      final media = map(kept);
      expect(media.mime, 'audio/flac');
      expect(media.ranged, isTrue);
      expect(map(_item(format: 'm4a', bitRate: 256)).mime, 'audio/mp4');
    });

    test('cast: false leaves the same inputs alone', () {
      expect(
        map(_item(format: 'flac', rate: 192000), cast: false).mime,
        'audio/flac',
      );
      expect(
        map(_item(format: 'm4a', bitRate: 900), cast: false).mime,
        'audio/mp4',
      );
    });
  });

  group('present returns the cover URL', () {
    RemoteEntry entry(UpnpSourceBridge b, MediaItem item) => RemoteEntry(
      token: 1,
      source: _source(item),
      media: b.map(_source(item)),
    );

    test('proxy item with a cover file: the registerArt URL', () async {
      final file = File('${Directory.systemTemp.path}/c6b_cover_a.jpg')
        ..writeAsBytesSync([1]);
      addTearDown(file.deleteSync);
      final b = _bridge(session: _ArtSession(), artFile: (_) async => file);
      final item = _item(format: 'flac');
      final e = RemoteEntry(
        token: 1,
        source: _source(item),
        media: b.map(_source(item)),
      );
      final p = await b.present(e);
      expect(p.art, Uri.parse('http://192.168.1.2:9/art/c6b_cover_a.jpg'));
      expect(p.didl, contains('c6b_cover_a.jpg'));
    });

    test('proxy item without a cover: null', () async {
      final b = _bridge(session: _ArtSession());
      final item = _item(format: 'flac');
      final p = await b.present(entry(b, item));
      expect(p.art, isNull);
    });

    test('direct: the directArt URL, once per present', () async {
      var calls = 0;
      final b = _bridge(
        direct: true,
        directArt: (_) {
          calls++;
          return Uri.parse('https://srv/cover?id=song');
        },
      );
      final item = _item(format: 'flac');
      final p = await b.present(entry(b, item));
      expect(p.art, Uri.parse('https://srv/cover?id=song'));
      expect(p.didl, contains('cover?id=song'));
      expect(calls, 1);
    });

    test(
      'direct: the resolver meta rides the presentation; a throw is null',
      () async {
        const meta = (
          albumArtist: 'AA',
          track: 2,
          disc: null,
          year: 2001,
          genre: null,
        );
        final asked = <String>[];
        final b = _bridge(
          direct: true,
          trackMeta: (item) async {
            asked.add(item.id);
            return meta;
          },
        );
        final item = _item(format: 'flac');
        expect((await b.present(entry(b, item))).meta, meta);
        expect(asked, [item.id]);
        final bad = _bridge(
          direct: true,
          trackMeta: (_) async => throw StateError('db'),
        );
        final p = await bad.present(entry(bad, item));
        expect(p.meta, isNull);
        expect(p.url.host, 'srv', reason: 'the load still goes through');
        expect(
          (await _bridge(direct: true).present(entry(b, item))).meta,
          isNull,
        );
      },
    );

    test('station: null', () async {
      final b = _bridge(session: _ArtSession());
      final source = AudioSource.uri(
        Uri.parse('http://station.example/live'),
        tag: const MediaItem(
          id: 'radio:1',
          title: 'Jazz',
          extras: {'isRadio': true},
        ),
      );
      final p = await b.present(
        RemoteEntry(
          token: 7,
          source: source,
          media: RemoteMedia(
            url: Uri.parse('navis-source://queue/7'),
            mime: 'audio/mpeg',
            ranged: false,
            live: true,
          ),
        ),
      );
      expect(p.art, isNull);
      expect(p.meta, isNull);
    });
  });
}
