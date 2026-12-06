import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:navis/src/features/casting/data/cast_media_server.dart';
import 'package:navis/src/features/casting/data/station_stream_resolver.dart';
import 'package:navis/src/features/casting/data/upnp_cast_controller.dart';
import 'package:navis/src/features/player/data/remote_transport.dart';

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

  AudioSource station(String path, {String id = 'a'}) => AudioSource.uri(
    Uri.parse('http://127.0.0.1:${origin.port}$path'),
    tag: MediaItem(
      id: 'radio:$id',
      title: 'Station $id',
      extras: {'isRadio': true},
    ),
  );

  UpnpSourceBridge bridge({bool direct = false, bool always = false}) =>
      UpnpSourceBridge(
        session: direct ? null : session,
        sink: const [],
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
    expect(paths, ['/list.pls']);
    expect(await _get(out.url), [1, 2, 3, 4]);
    expect(paths, ['/list.pls', '/real']);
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
