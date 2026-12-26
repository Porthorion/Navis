import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/utils/network_usage_meter.dart';

void main() {
  /// Answers with [answers] in turn, then keeps repeating the last one.
  (SubsonicApiClient, List<RequestOptions>) clientFor(
    List<(int, String)> answers,
  ) {
    final adapter = _Answers(answers);
    final client = SubsonicApiClient(
      baseUrl: 'https://example.com',
      authConfig: const SubsonicAuthConfig(
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
      dio: Dio(BaseOptions(baseUrl: 'https://example.com'))
        ..httpClientAdapter = adapter,
      enableLogging: false,
    );
    return (client, adapter.requests);
  }

  String ok(String payload) =>
      '{"subsonic-response":{"status":"ok","version":"1.16.1"$payload}}';

  Future<List<MusicLibrary>> read(String payload) =>
      clientFor([(200, ok(payload))]).$1.getMusicFolders();

  test('reads what Navidrome, gonic and Airsonic-Advanced answer', () async {
    // Measured on Navidrome 0.65.0, gonic 0.23.0, Airsonic-Advanced 11.0.0.
    expect(
      await read(
        ',"musicFolders":{"musicFolder":[{"id":1,"name":"Music Library"}]}',
      ),
      const [MusicLibrary(id: '1', name: 'Music Library')],
    );
    expect(
      await read(
        ',"musicFolders":{"musicFolder":[{"id":0,"name":"music"},{"id":1,"name":"more"}]}',
      ),
      const [
        MusicLibrary(id: '0', name: 'music'),
        MusicLibrary(id: '1', name: 'more'),
      ],
    );
    final (client, requests) = clientFor([
      (
        200,
        ok(
          ',"musicFolders":{"musicFolder":[{"id":0,"name":"Music"},{"id":1,"name":"Podcasts"}]}',
        ),
      ),
    ]);
    expect((await client.getMusicFolders()).last.name, 'Podcasts');
    expect(requests.single.path, '/rest/getMusicFolders.view');
  });

  test('takes text ids, one bare object and a missing name', () async {
    expect(await read(',"musicFolders":{"musicFolder":{"id":"lib-a"}}'), const [
      MusicLibrary(id: 'lib-a', name: 'lib-a'),
    ]);
    expect(
      await read(
        ',"musicFolders":{"musicFolder":[{"id":1,"name":2024},{"id":2,"name":" "}]}',
      ),
      const [
        MusicLibrary(id: '1', name: '2024'),
        MusicLibrary(id: '2', name: '2'),
      ],
    );
  });

  test('an account without libraries gets an empty list', () async {
    expect(await read(',"musicFolders":{}'), isEmpty);
    expect(await read(',"musicFolders":{"musicFolder":[]}'), isEmpty);
  });

  test('a broken list fails instead of leaving a library out', () async {
    for (final payload in [
      '',
      ',"musicFolders":[]',
      ',"musicFolders":{"musicFolder":["music"]}',
      ',"musicFolders":{"musicFolder":[{"id":1,"name":"a"},{"name":"b"}]}',
      ',"musicFolders":{"musicFolder":[{"id":1,"name":"a"},{"id":" "}]}',
      ',"musicFolders":{"musicFolder":[{"id":1,"name":"a"},{"id":{}}]}',
      // Too large for an int: two such ids would read as the same one.
      ',"musicFolders":{"musicFolder":[{"id":12345678901234567890,"name":"a"}]}',
    ]) {
      await expectLater(
        read(payload),
        throwsA(isA<SubsonicIncompleteResponseException>()),
        reason: payload,
      );
    }
  });

  test('a method the server lacks throws, never an empty list', () async {
    // gonic answers an unknown method with HTTP 200 and code 70.
    await expectLater(
      clientFor([
        (
          200,
          '{"subsonic-response":{"status":"failed","version":"1.16.1",'
              '"error":{"code":70,"message":"view not found"}}}',
        ),
      ]).$1.getMusicFolders(),
      throwsA(
        isA<SubsonicNotFoundException>().having(
          (error) => error,
          'bare 404',
          isNot(isA<SubsonicEndpointNotFoundException>()),
        ),
      ),
    );
    await expectLater(
      clientFor([(404, '{"status":404}')]).$1.getMusicFolders(),
      throwsA(isA<SubsonicEndpointNotFoundException>()),
    );
  });

  test('is retried like every other read', () async {
    final (client, requests) = clientFor([
      (503, '{}'),
      (200, ok(',"musicFolders":{"musicFolder":[{"id":1,"name":"a"}]}')),
    ]);
    expect(await client.getMusicFolders(), hasLength(1));
    expect(requests, hasLength(2));
  });

  test('passes the cancel token on', () async {
    final (client, _) = clientFor([(200, ok(',"musicFolders":{}'))]);
    await expectLater(
      client.getMusicFolders(cancelToken: CancelToken()..cancel()),
      throwsA(isA<SubsonicConnectionException>()),
    );
  });

  test('counts as library traffic', () {
    expect(
      networkUsageCategoryForSubsonicPath('/rest/getMusicFolders.view'),
      NetworkUsageCategory.librarySync,
    );
  });
}

class _Answers implements HttpClientAdapter {
  new(this.answers);

  final List<(int, String)> answers;
  final List<RequestOptions> requests = [];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final (status, body) =
        answers[(requests.length - 1).clamp(0, answers.length - 1)];
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}
