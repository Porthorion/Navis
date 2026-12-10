import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/station_stream_resolver.dart';
import 'package:navis/src/features/casting/data/upnp/upnp_transport.dart'
    show UpnpPresentation;
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';
import 'package:upnp_client/upnp_client.dart' show ProtocolInfo;

Future<List<int>> _get(Uri url) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(url)).close();
    final body = <int>[];
    await response.forEach(body.addAll);
    return body;
  } finally {
    client.close(force: true);
  }
}

void main() {
  late CastMediaSession session;
  late HttpServer origin;
  final paths = <String>[];
  final titles = <String>[];
  var body = const <int>[1, 2, 3, 4];
  var contentType = 'audio/mpeg';
  var status = 200;

  AudioSource station(String path, {String id = 'a'}) => AudioSource.uri(
    Uri.parse('http://127.0.0.1:${origin.port}$path'),
    tag: MediaItem(
      id: 'radio:$id',
      title: 'Station $id',
      extras: {'isRadio': true},
    ),
  );

  List<ProtocolInfo> sinkOf(Iterable<String> mimes) => [
    for (final m in mimes) ProtocolInfo.fromString('http-get:*:$m:*'),
  ];

  UpnpSourceBridge bridge({
    bool direct = false,
    bool always = false,
    List<ProtocolInfo> sink = const [],
  }) => UpnpSourceBridge(
    session: direct ? null : session,
    sink: sink,
    alwaysTranscodeMp3: always,
    plainProtocolInfo: false,
    mp3Url: (_) => null,
    directUrl: direct ? (item, {required mp3}) => Uri.parse('x://y') : null,
    onIcyTitle: titles.add,
  );

  setUp(() async {
    paths.clear();
    titles.clear();
    body = const [1, 2, 3, 4];
    contentType = 'audio/mpeg';
    status = 200;
    final listener = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(listener.close);
    session = await CastMediaServer.openSession(
      renderer: InternetAddress.loopbackIPv4,
      rendererPort: listener.port,
    );
    addTearDown(session.close);
    origin = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => origin.close(force: true));
    origin.listen((r) async {
      paths.add(r.uri.path);
      if (r.uri.path.startsWith('/icy-')) {
        final title = r.uri.path.substring(5);
        final text = "StreamTitle='$title';".codeUnits;
        final block = [
          (text.length + 15) ~/ 16,
          ...text,
          ...List.filled(((text.length + 15) ~/ 16) * 16 - text.length, 0),
        ];
        r.response.headers
          ..set('content-type', 'audio/mpeg')
          ..set('icy-metaint', '16');
        r.response.add([
          ...List.filled(16, 1),
          ...block,
          ...List.filled(16, 2),
        ]);
      } else if (r.uri.path.endsWith('.pls')) {
        r.response.headers.set('content-type', 'audio/x-scpls');
        r.response.write(
          '[playlist]\nFile1=http://127.0.0.1:${origin.port}/real\n',
        );
      } else {
        r.response.statusCode = status;
        r.response.headers.set('content-type', contentType);
        r.response.add(body);
      }
      await r.response.close();
    });
  });

  test('station presents live: relay URL, DIDL audioBroadcast, no duration, '
      'OP=00', () async {
    final b = bridge();
    final src = station('/live');
    final media = b.map(src);
    expect((media.live, media.ranged, media.duration), (true, false, null));
    final out = await b.present(
      RemoteEntry(token: 1, source: src, media: media),
    );
    expect(out.url.host, isNot('127.0.0.1:${origin.port}'));
    expect(out.url.path, contains('/${out.url.pathSegments[1]}/'));
    expect(out.didl, contains('audioBroadcast'));
    expect(out.didl, isNot(contains('duration=')));
    expect(out.didl, contains('DLNA.ORG_OP=00'));
    expect(await _get(out.url), [1, 2, 3, 4]);
  });

  test('PLS resolved before registration: upstream saw the .pls GET, relay '
      'serves File1', () async {
    final b = bridge();
    final src = station('/list.pls');
    final media = b.map(src);
    expect(media.mime, 'audio/mpeg');
    final out = await b.present(
      RemoteEntry(token: 1, source: src, media: media),
    );
    expect(paths, ['/list.pls', '/real'], reason: 'the type probe GET');
    expect(await _get(out.url), [1, 2, 3, 4]);
    expect(paths, ['/list.pls', '/real', '/real']);
  });

  test('.m3u8 station: present throws, nothing registered', () async {
    final b = bridge();
    final src = station('/x.m3u8');
    final media = b.map(src);
    await expectLater(
      b.present(RemoteEntry(token: 1, source: src, media: media)),
      throwsA(isA<StationNotCastable>()),
    );
    expect(paths, isEmpty);
  });

  test('direct-mode station: present throws', () async {
    final b = bridge(direct: true);
    final src = station('/live');
    final media = b.map(src);
    await expectLater(
      b.present(RemoteEntry(token: 1, source: src, media: media)),
      throwsA(isA<StationNotCastable>()),
    );
  });

  test('map: station live, never transcoded', () {
    final b = bridge(always: true);
    final media = b.map(station('/live.aac'));
    expect((media.live, media.mime), (true, 'audio/mpeg'));
    expect(media.url.scheme, 'navis-source');
  });

  Future<UpnpPresentation> presentStation(UpnpSourceBridge b) {
    final src = station('/live');
    return b.present(RemoteEntry(token: 1, source: src, media: b.map(src)));
  }

  test('FLAC station presents audio/flac served mime and DIDL', () async {
    contentType = 'audio/flac';
    final out = await presentStation(
      bridge(sink: sinkOf(['audio/flac', 'audio/mpeg'])),
    );
    expect(out.served?.mime, 'audio/flac');
    expect(out.didl, contains('audio/flac'));
    expect(out.didl, contains('audioBroadcast'));
    expect(await _get(out.url), [1, 2, 3, 4]);
  });

  test('Ogg (application/ogg) station presents audio/ogg', () async {
    contentType = 'application/ogg';
    final out = await presentStation(
      bridge(sink: sinkOf(['audio/ogg', 'audio/mpeg'])),
    );
    expect(out.served?.mime, 'audio/ogg');
    expect(out.didl, contains('audio/ogg'));
  });

  for (final (type, mime) in [
    ('audio/opus', 'audio/ogg'),
    ('audio/vorbis', 'audio/ogg'),
    ('application/x-ogg', 'audio/ogg'),
    ('audio/x-flac', 'audio/flac'),
  ]) {
    test('$type station presents $mime', () async {
      contentType = type;
      final out = await presentStation(
        bridge(sink: sinkOf(['audio/flac', 'audio/ogg', 'audio/mpeg'])),
      );
      expect(out.served?.mime, mime);
    });
  }

  test('audio/aacp station keeps audio/mpeg', () async {
    contentType = 'audio/aacp';
    final out = await presentStation(
      bridge(sink: sinkOf(['audio/flac', 'audio/ogg', 'audio/mpeg'])),
    );
    expect(out.served?.mime ?? 'audio/mpeg', 'audio/mpeg');
  });

  test('empty content type keeps audio/mpeg', () async {
    contentType = '';
    final out = await presentStation(bridge());
    expect(out.served?.mime ?? 'audio/mpeg', 'audio/mpeg');
  });

  test('sink without ogg: present throws StationNotCastable, nothing '
      'registered', () async {
    contentType = 'audio/ogg';
    final b = bridge(sink: sinkOf(['audio/flac', 'audio/mpeg']));
    await expectLater(presentStation(b), throwsA(isA<StationNotCastable>()));
    expect(session.stats.upstreamRequests, 1, reason: 'the probe only');
  });

  test('probe failure (origin 500) still presents audio/mpeg', () async {
    status = 500;
    final out = await presentStation(
      bridge(sink: sinkOf(['audio/flac', 'audio/mpeg'])),
    );
    expect(out.served?.mime ?? 'audio/mpeg', 'audio/mpeg');
    expect(out.didl, contains('audio/mpeg'));
  });

  test('late title from a replaced live registration is dropped', () async {
    final b = bridge();
    final a = station('/icy-old', id: 'a');
    final c = station('/icy-new', id: 'c');
    final first = await b.present(
      RemoteEntry(token: 1, source: a, media: b.map(a)),
    );
    final second = await b.present(
      RemoteEntry(token: 2, source: c, media: b.map(c)),
    );
    await _get(first.url);
    expect(titles, isEmpty, reason: 'old registration is no longer latest');
    await _get(second.url);
    expect(titles, ['new']);
  });
}
