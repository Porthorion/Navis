import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/station_stream_resolver.dart';

void main() {
  group('first entry', () {
    test('PLS takes the lowest N, not the first line', () {
      const pls =
          '[playlist]\nNumberOfEntries=2\n'
          'File2=http://b.example/two\nTitle2=B\n'
          'File1=https://a.example/one\nTitle1=A\n';
      expect(
        firstPlaylistEntry(pls, pls: true),
        Uri.parse('https://a.example/one'),
      );
    });

    test('PLS skips non-http entries', () {
      const pls = 'File1=rtsp://x/y\nFile2=http://ok.example/s\n';
      expect(
        firstPlaylistEntry(pls, pls: true),
        Uri.parse('http://ok.example/s'),
      );
    });

    test('M3U skips comments and blank lines', () {
      const m3u =
          '#EXTM3U\r\n\r\n#EXTINF:-1,Name\r\n  http://a.example/s  \r\nhttp://b/';
      expect(
        firstPlaylistEntry(m3u, pls: false),
        Uri.parse('http://a.example/s'),
      );
    });

    test('no http entry throws', () {
      expect(
        () => firstPlaylistEntry('#EXTM3U\n# nothing\nfile.mp3\n', pls: false),
        throwsA(isA<StationNotCastable>()),
      );
      expect(
        () => firstPlaylistEntry('[playlist]\n', pls: true),
        throwsA(isA<StationNotCastable>()),
      );
    });
  });

  group('resolveStationStreamUrl', () {
    late HttpServer server;
    late HttpClient client;
    final paths = <String>[];
    setUp(() async {
      paths.clear();
      client = HttpClient();
      server = await HttpServer.bind('127.0.0.1', 0);
      server.listen((r) async {
        paths.add(r.uri.path);
        final res = r.response;
        switch (r.uri.path) {
          case '/a.PLS':
            res.write('[playlist]\nFile1=http://s.example/live\n');
          case '/a.m3u':
            res.write('#EXTM3U\nhttp://s.example/m3u\n');
          case '/big.m3u':
            res.write('#c\n' * 30000); // > 64 KB of comments first
            res.write('http://s.example/late\n');
          case '/none.m3u':
            res.write('#nothing\n');
          default:
            res.statusCode = 404;
        }
        await res.close();
      });
    });
    tearDown(() async {
      client.close(force: true);
      await server.close(force: true);
    });
    Uri u(String p) => Uri.parse('http://127.0.0.1:${server.port}$p');

    test('pls (case-insensitive) and m3u resolve', () async {
      expect(
        await resolveStationStreamUrl(u('/a.PLS'), client: client),
        Uri.parse('http://s.example/live'),
      );
      expect(
        await resolveStationStreamUrl(u('/a.m3u?x=1'), client: client),
        Uri.parse('http://s.example/m3u'),
      );
    });

    test('a plain url is returned without a request', () async {
      final plain = u('/live.mp3');
      expect(await resolveStationStreamUrl(plain, client: client), plain);
      expect(paths, isEmpty);
    });

    test('.m3u8 is not castable and makes no request', () async {
      await expectLater(
        resolveStationStreamUrl(u('/x.M3U8'), client: client),
        throwsA(isA<StationNotCastable>()),
      );
      expect(paths, isEmpty);
    });

    test('empty playlist, 404 and the 64 KB cap throw', () async {
      for (final p in ['/none.m3u', '/missing.m3u', '/big.m3u']) {
        await expectLater(
          resolveStationStreamUrl(u(p), client: client),
          throwsA(isA<StationNotCastable>()),
          reason: p,
        );
      }
    });

    test('a hanging playlist is aborted on timeout', () async {
      final hang = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => hang.close(force: true));
      final closed = Completer<void>();
      hang.listen((r) async {
        final s = await r.response.detachSocket();
        s.listen((_) {}, onDone: closed.complete, onError: (_) {});
      });
      await expectLater(
        resolveStationStreamUrl(
          Uri.parse('http://127.0.0.1:${hang.port}/a.m3u'),
          client: client,
        ),
        throwsA(isA<StationNotCastable>()),
      );
      await closed.future.timeout(const Duration(seconds: 1));
    });
  });
}
