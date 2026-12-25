import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/features/auth/data/server_address_probe.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_fingerprint.dart';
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

const ServerFingerprint _fingerprint = (
  type: 'navidrome',
  serverVersion: '0.53.3',
  openSubsonic: true,
  version: null,
  error: null,
);

Map<String, Object?> _ok({
  String type = 'navidrome',
  String serverVersion = '0.53.3',
  bool openSubsonic = true,
}) => {
  'status': 'ok',
  'version': '1.16.1',
  'type': type,
  'serverVersion': serverVersion,
  'openSubsonic': openSubsonic,
};

void main() {
  Future<ServerFingerprint?> probe(String url, {ServerFingerprint? expected}) =>
      probeServerAddress(
        url,
        _auth,
        connect: _short,
        receive: _short,
        expected: expected,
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
                  'serverVersion': '0.53.3',
                  'openSubsonic': true,
                  'error': {'code': 10, 'message': 'missing'},
                },
        );
      });
      expect(await probe(url, expected: _fingerprint), _fingerprint);
      expect(queries, hasLength(2));
      expect(queries.first.containsKey('t'), isFalse);
      expect(queries.first.containsKey('u'), isFalse);
      expect(queries.last['u'], 'alice');
    },
  );

  // Octo-Fiesta: a bare 401 envelope with no type or serverVersion.
  Map<String, Object?> octo({
    String version = '1.16.1',
    String message = 'Missing authentication parameters',
  }) => {
    'status': 'failed',
    'version': version,
    'error': {'code': 40, 'message': message},
  };

  Future<(String, List<Map<String, String>>)> serveOcto({
    Map<String, Object?>? anonymous,
  }) => _serve((request, authenticated) {
    request.response.statusCode = authenticated ? 200 : 401;
    _envelope(
      request,
      authenticated
          ? {'status': 'ok', 'version': '1.16.1'}
          : anonymous ?? octo(),
    );
  });

  test(
    'a server that names nothing gets an identifying weak fingerprint',
    () async {
      final (url, _) = await serveOcto();
      final shown = await probe(url);
      expect(shown, isNotNull);
      expect(canIdentifyServer(shown!), isTrue);
      expect(shown.error, '40:Missing authentication parameters');
      expect(shown.version, '1.16.1');
    },
  );

  for (final (name, answer) in [
    ('message', octo(message: 'Something else')),
    ('version', octo(version: '1.15.0')),
  ]) {
    test('a different weak $name gets no credentials', () async {
      final (home, _) = await serveOcto();
      final expected = await probe(home);
      final (url, queries) = await serveOcto(anonymous: answer);
      expect(await probe(url, expected: expected), isNull);
      expect(queries, hasLength(1));
      expect(queries.single.keys, isNot(contains('t')));
      expect(queries.single.keys, isNot(contains('u')));
    });
  }

  test(
    'an Octo-like address against an identifiable primary is refused',
    () async {
      final (url, queries) = await serveOcto();
      expect(await probe(url, expected: _fingerprint), isNull);
      expect(queries, hasLength(1));
    },
  );

  test('an anonymous ok with no type stays unidentifiable', () async {
    final (url, _) = await _serve((request, _) {
      _envelope(request, {'status': 'ok', 'version': '1.16.1'});
    });
    final shown = await probe(url);
    expect(shown, isNotNull);
    expect(canIdentifyServer(shown!), isFalse);
  });

  test(
    'an HTML 200 (captive portal) is unreachable and gets no credentials',
    () async {
      final (url, queries) = await _serve((request, _) {
        request.response.headers.contentType = ContentType.html;
        request.response.write('<html>sign in to the wifi</html>');
        request.response.close();
      });
      expect(await probe(url), isNull);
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
      expect(await probe(url, expected: _fingerprint), isNull);
      expect(queries, hasLength(1));
    },
  );

  for (final (name, answer) in [
    ('version', _ok(serverVersion: '0.54.0')),
    ('OpenSubsonic flag', _ok(openSubsonic: false)),
  ]) {
    test('a different $name gets no credentials', () async {
      final (url, queries) = await _serve((request, _) {
        _envelope(request, answer);
      });
      expect(await probe(url, expected: _fingerprint), isNull);
      expect(queries, hasLength(1));
      expect(queries.single.keys, isNot(contains('t')));
      expect(queries.single.keys, isNot(contains('u')));
    });
  }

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
      expect(await probe(url), isNull);
    },
  );

  /// An address that redirects every request to a healthy server.
  Future<(String, List<Map<String, String>>, List<Map<String, String>> target)>
  serveRedirect(int status) async {
    final (target, targetQueries) = await _serve((request, _) {
      _envelope(request, _ok());
    });
    final (url, queries) = await _serve((request, _) {
      request.response.statusCode = status;
      request.response.headers.set(
        HttpHeaders.locationHeader,
        '$target/rest/ping.view?${request.uri.query}',
      );
      request.response.close();
    });
    return (url, queries, targetQueries);
  }

  test(
    'a second address that redirects gets no credentials, nor its target',
    () async {
      final (url, queries, target) = await serveRedirect(HttpStatus.found);
      expect(await probe(url, expected: _fingerprint), isNull);
      expect(queries, hasLength(1));
      expect(queries.single.keys, isNot(contains('t')));
      expect(target, isEmpty);
    },
  );

  for (final status in [
    HttpStatus.movedPermanently,
    HttpStatus.found,
    HttpStatus.temporaryRedirect,
    HttpStatus.permanentRedirect,
  ]) {
    test('a primary address that redirects with $status answers', () async {
      final (url, _, target) = await serveRedirect(status);
      expect(await probe(url), _fingerprint);
      expect(target, hasLength(2));
      expect(target.first.keys, isNot(contains('t')));
    });
  }

  test('a closed port answers false quickly', () async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final stopwatch = Stopwatch()..start();
    expect(await probe('http://127.0.0.1:$port'), isNull);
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
      isNotNull,
    );
    queries.clear();
    expect(
      await probeServerAddress(
        'http://192.168.1.20:4533',
        legacy,
        connect: _short,
        receive: _short,
      ),
      isNull,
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
