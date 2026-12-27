import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/common_widgets/cover_art_cache_manager.dart';
import 'package:navis/src/common_widgets/cover_art_recovery.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/player/data/system_media_art.dart';

const _key = 'bbbbbbbb';

SubsonicApiClient _client(String key) => SubsonicApiClient(
  idKey: key,
  readKnownIdKeys: () => {_key},
  baseUrl: 'https://example.test',
  authConfig: const SubsonicAuthConfig(
    username: 'fixture',
    password: 'fixture',
    apiVersion: '1.16.1',
  ),
  enableLogging: false,
);

void main() {
  final a = _client('').getCoverArtUrl(id: '12', size: 64);
  final b = _client(_key).getCoverArtUrl(id: '12~$_key', size: 64);

  test('a web picture with a fragment is not taken for a cover', () {
    expect(coverArtIdOf(Uri.parse('https://host/a.jpg#front')), isNull);
    expect(coverArtIdOf(Uri.parse('https://host/a.jpg?x=1#front')), isNull);
    expect(coverArtIdOf(Uri.parse('https://host/a.jpg?id=7#front')), '7');
    expect(
      CoverArtHttpFileService.loadKey(Uri.parse('https://host/a.jpg#front')),
      'https://host/a.jpg#front',
    );
  });

  test('two servers with cover 12 have their own cache keys', () {
    // Without a key: the key every cached cover is stored under today. A saved
    // address without a fragment is that server's too.
    expect(CoverArtHttpFileService.loadKey(a), '12:64');
    expect(
      coverArtIdOf(Uri.parse('https://h/rest/getCoverArt.view?id=12')),
      '12',
    );
    expect(CoverArtHttpFileService.loadKey(b), '12~$_key:64');
  });

  test('a missing cover names its own server', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response.statusCode = HttpStatus.notFound;
      unawaited(request.response.close());
    });
    final missing = <String>[];
    final service = CoverArtHttpFileService(onMissingCover: missing.add);
    addTearDown(service.close);

    final local = 'http://127.0.0.1:${server.port}/rest/getCoverArt.view';
    await expectLater(
      service.get('$local?id=12&size=64#12~$_key'),
      throwsA(isA<CoverArtFetchException>()),
    );

    expect(missing, ['12~$_key']);
  });

  test('no fragment reaches a cast device', () {
    final url = castCoverUrl(
      MediaItem(id: 's', title: 't', artUri: b),
      _client(_key),
    )!;
    expect(url.hasFragment, isFalse);
    expect(url.queryParameters['id'], '12');
  });

  test('no fragment reaches the system media controls', () {
    final saved = Uri.parse('https://h/rest/getCoverArt.view?id=12#12~$_key');
    expect(
      systemArtUrl(MediaItem(id: 's', title: 't', artUri: saved)),
      'https://h/rest/getCoverArt.view?id=12',
    );
  });
}
