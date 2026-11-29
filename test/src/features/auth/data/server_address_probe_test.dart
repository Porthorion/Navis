import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/features/auth/data/server_address_probe.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/utils/connectivity.dart';

const _auth = SubsonicAuthConfig(
  username: 'alice',
  password: 'secret',
  apiVersion: '1.16.1',
);
const _short = Duration(seconds: 2);

/// A one-route fake server; [handler] sees each request's query.
Future<(String, List<Map<String, String>>)> _serve(
  void Function(HttpRequest request, bool authenticated) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  final queries = <Map<String, String>>[];
  server.listen((request) {
    queries.add(request.uri.queryParameters);
    handler(request, request.uri.queryParameters.containsKey('t'));
  });
  return ('http://127.0.0.1:${server.port}', queries);
}

void _envelope(HttpRequest request, Map<String, Object?> root) {
  request.response.headers.contentType = ContentType.json;
  request.response.write(jsonEncode({'subsonic-response': root}));
  request.response.close();
}

Map<String, Object?> _ok({String type = 'navidrome'}) => {
  'status': 'ok',
  'version': '1.16.1',
  'type': type,
};

void main() {
  Future<bool> probe(String url, {String? expectedType}) => probeServerAddress(
    url,
    _auth,
    connect: _short,
    receive: _short,
    expectedType: expectedType,
  );

  test(
    'a matching server answers; auth is sent only after the envelope',
    () async {
      final (url, queries) = await _serve((request, authenticated) {
        _envelope(
          request,
          authenticated
              ? _ok()
              : {
                  'status': 'failed',
                  'type': 'navidrome',
                  'error': {'code': 10, 'message': 'missing'},
                },
        );
      });
      expect(await probe(url, expectedType: 'navidrome'), isTrue);
      expect(queries, hasLength(2));
      expect(queries.first.containsKey('t'), isFalse);
      expect(queries.first.containsKey('u'), isFalse);
      expect(queries.last['u'], 'alice');
    },
  );

  test(
    'an HTML 200 (captive portal) is unreachable and gets no credentials',
    () async {
      final (url, queries) = await _serve((request, _) {
        request.response.headers.contentType = ContentType.html;
        request.response.write('<html>sign in to the wifi</html>');
        request.response.close();
      });
      expect(await probe(url), isFalse);
      expect(queries.single.keys, isNot(contains('t')));
      expect(queries.single.keys, isNot(contains('u')));
    },
  );

  test(
    'a different server type is not this address and gets no credentials',
    () async {
      final (url, queries) = await _serve((request, _) {
        _envelope(request, _ok(type: 'gonic'));
      });
      expect(await probe(url, expectedType: 'navidrome'), isFalse);
      expect(queries, hasLength(1));
    },
  );

  test(
    'auth error 40 on the authenticated ping is unreachable, not a failure',
    () async {
      final (url, _) = await _serve((request, authenticated) {
        _envelope(
          request,
          authenticated
              ? {
                  'status': 'failed',
                  'error': {'code': 40, 'message': 'wrong'},
                }
              : _ok(),
        );
      });
      expect(await probe(url), isFalse);
    },
  );

  test('a redirect is unreachable and never carries credentials', () async {
    final (target, targetQueries) = await _serve((request, _) {
      _envelope(request, _ok());
    });
    final (url, queries) = await _serve((request, _) {
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(
        HttpHeaders.locationHeader,
        '$target/rest/ping.view?${request.uri.query}',
      );
      request.response.close();
    });
    expect(await probe(url), isFalse);
    expect(queries, hasLength(1));
    expect(targetQueries, isEmpty);
  });

  test('a closed port answers false quickly', () async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final stopwatch = Stopwatch()..start();
    expect(await probe('http://127.0.0.1:$port'), isFalse);
    expect(stopwatch.elapsed, lessThan(const Duration(seconds: 3)));
  });

  test('legacy auth is never sent to a remote http address', () async {
    final (url, queries) = await _serve(
      (request, _) => _envelope(request, _ok()),
    );
    const legacy = SubsonicAuthConfig(
      username: 'alice',
      password: 'secret',
      apiVersion: '1.16.1',
      authType: SubsonicAuthType.legacyPassword,
    );
    // Loopback http is allowed; a LAN http address is refused without I/O.
    expect(
      await probeServerAddress(url, legacy, connect: _short, receive: _short),
      isTrue,
    );
    queries.clear();
    expect(
      await probeServerAddress(
        'http://192.168.1.20:4533',
        legacy,
        connect: _short,
        receive: _short,
      ),
      isFalse,
    );
    expect(queries, isEmpty);
  });

  group('resolveReachableServerUrl', () {
    ServerConfigModel config({String? alternate = 'http://home.test'}) =>
        ServerConfigModel(
          url: 'https://outside.test',
          alternateUrl: alternate,
          alternateIsInternal: true,
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        );

    Future<String?> resolve(
      ServerConfigModel c,
      Set<String> answering, {
      NetworkType network = NetworkType.wifi,
      List<String>? asked,
    }) => resolveReachableServerUrl(
      c,
      networkType: network,
      probe: (url, role) async {
        asked?.add(url);
        return answering.contains(url);
      },
    );

    test('picks external when the internal probe fails', () async {
      final asked = <String>[];
      expect(
        await resolve(config(), {'https://outside.test'}, asked: asked),
        'https://outside.test',
      );
      expect(asked, ['http://home.test', 'https://outside.test']);
    });

    test(
      'prefers internal when both answer, external first on cellular',
      () async {
        final all = {'http://home.test', 'https://outside.test'};
        expect(await resolve(config(), all), 'http://home.test');
        expect(
          await resolve(config(), all, network: NetworkType.cellular),
          'https://outside.test',
        );
      },
    );

    test(
      'nothing answering yields null; a single address is not probed',
      () async {
        expect(await resolve(config(), {}), isNull);
        final asked = <String>[];
        expect(
          await resolve(config(alternate: null), {}, asked: asked),
          'https://outside.test',
        );
        expect(asked, isEmpty);
      },
    );
  });

  test('probe timeouts: internal is tight, external is patient', () {
    expect(probeTimeoutsFor(ServerAddressRole.internal).connect, _short);
    expect(
      probeTimeoutsFor(ServerAddressRole.external).connect,
      const Duration(seconds: 5),
    );
  });
}
