import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/features/auth/data/server_connection_service.dart';

void main() {
  Future<void> probe({
    required int? errorCode,
    required String url,
    String version = '1.16.1',
    required bool legacyExpected,
  }) async {
    final requests = <Map<String, dynamic>>[];
    final service = SubsonicServerConnectionService(
      createDio: (url) {
        final dio = Dio(BaseOptions(baseUrl: url));
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              requests.add(Map<String, dynamic>.of(request.queryParameters));
              handler.next(request);
            },
          ),
        );
        // Respond after SubsonicAuthInterceptor has added authentication.
        dio.httpClientAdapter = _Adapter((request) {
          requests.last.addAll(request.queryParameters);
          final failed =
              request.path.contains('ping') &&
              !request.queryParameters.containsKey('p') &&
              errorCode != null;
          return {
            'subsonic-response': {
              'status': failed ? 'failed' : 'ok',
              'version': version,
              if (failed)
                'error': {'code': errorCode, 'message': 'fixture error'},
              if (request.path.contains('getOpenSubsonicExtensions'))
                'openSubsonicExtensions': <dynamic>[],
            },
          };
        });
        return dio;
      },
    );
    final result = service.probe(
      url: url,
      username: 'fixture',
      password: 'fixture-password',
    );
    if (errorCode == 40) {
      await expectLater(result, throwsA(isA<SubsonicAuthException>()));
    } else if (errorCode == 41 && url == 'http://example.com') {
      await expectLater(
        result,
        throwsA(isA<SubsonicInsecureLegacyAuthException>()),
      );
    } else {
      expect((await result).useLegacyAuth, legacyExpected);
    }
    expect(requests.any((request) => request.containsKey('p')), legacyExpected);
    expect(requests.first.containsKey('t'), isTrue);
    expect(requests.first.containsKey('p'), isFalse);
  }

  test(
    'wrong password never retries reversible password',
    () =>
        probe(errorCode: 40, url: 'https://example.com', legacyExpected: false),
  );
  test(
    'code 41 alone permits legacy fallback over HTTPS',
    () =>
        probe(errorCode: 41, url: 'https://example.com', legacyExpected: true),
  );
  test(
    'legacy fallback refuses remote HTTP before sending password',
    () =>
        probe(errorCode: 41, url: 'http://example.com', legacyExpected: false),
  );
  for (final host in ['localhost', '127.0.0.1', '[::1]']) {
    test(
      'loopback HTTP permits code 41 fallback: $host',
      () => probe(errorCode: 41, url: 'http://$host', legacyExpected: true),
    );
  }
  test(
    'old reported version keeps token auth for capabilities',
    () => probe(
      errorCode: null,
      url: 'https://example.com',
      version: '1.12.0',
      legacyExpected: false,
    ),
  );

  // Airsonic 10.6.2 and Airsonic-Advanced 11.0.0 speak 1.15.0 and refuse any
  // newer client with code 30.
  test('signs in to a server older than 1.16.1', () async {
    final asked = <String>[];
    final service = SubsonicServerConnectionService(
      createDio: (url) =>
          Dio(BaseOptions(baseUrl: url))
            ..httpClientAdapter = _Adapter((request) {
              final version = '${request.queryParameters['v']}';
              asked.add(version);
              final refused = int.parse(version.split('.')[1]) > 15;
              return {
                'subsonic-response': {
                  'status': refused ? 'failed' : 'ok',
                  'version': '1.15.0',
                  if (refused)
                    'error': {'code': 30, 'message': 'Server must upgrade.'},
                },
              };
            }),
    );

    final result = await service.probe(
      url: 'https://example.com',
      username: 'fixture',
      password: 'fixture-password',
    );

    expect(result.apiVersion, '1.15.0');
    expect(result.useLegacyAuth, isFalse);
    // Everything after the first ping speaks the server's own version.
    expect(asked.skip(1), everyElement('1.15.0'));
  });

  // Ping succeeds; [extensions] is the answer to the extensions call.
  Future<ServerConnectionProbeResult> probeExtensions(
    ResponseBody Function(RequestOptions request) extensions,
  ) =>
      SubsonicServerConnectionService(
        createDio: (url) => Dio(BaseOptions(baseUrl: url))
          ..httpClientAdapter = _Adapter(
            (request) => request.path.contains('getOpenSubsonicExtensions')
                ? extensions(request)
                : {
                    'subsonic-response': {'status': 'ok', 'version': '1.16.1'},
                  },
          ),
      ).probe(
        url: 'https://example.com',
        username: 'fixture',
        password: 'fixture-password',
      );

  ResponseBody body(
    String text, {
    int status = 200,
    String type = 'application/json',
  }) => ResponseBody.fromString(
    text,
    status,
    headers: {
      Headers.contentTypeHeader: [type],
    },
  );

  ResponseBody subsonicError(int code) => body(
    jsonEncode({
      'subsonic-response': {
        'status': 'failed',
        'version': '1.16.1',
        'error': {'code': code, 'message': 'fixture error'},
      },
    }),
  );

  for (final (name, answer) in <(String, ResponseBody Function())>[
    for (final status in [401, 403, 404, 405, 410, 500, 501, 503])
      ('HTTP $status', () => body('', status: status, type: 'text/plain')),
    for (final code in [0, 10, 30, 50, 70])
      ('error $code', () => subsonicError(code)),
    ('an HTML page', () => body('<html></html>', type: 'text/html')),
    ('HTML labelled as JSON', () => body('<html></html>')),
    (
      'an ok answer without a list',
      () => body('{"subsonic-response":{"status":"ok"}}'),
    ),
    (
      'an ok answer with text for a list',
      () => body(
        '{"subsonic-response":{"status":"ok","openSubsonicExtensions":"no"}}',
      ),
    ),
    ('JSON that is not Subsonic', () => body('{"hello":1}')),
  ]) {
    test('signs in with the extensions unknown after $name', () async {
      final result = await probeExtensions((_) => answer());

      expect(result.capabilities, isNull);
      // No "extensions" key, so a kept account keeps its stored list.
      expect(result.capabilitiesJson, '{}');
    });
  }

  test('a real empty list is an answer', () async {
    final result = await probeExtensions(
      (_) => body(
        jsonEncode({
          'subsonic-response': {
            'status': 'ok',
            'openSubsonicExtensions': <dynamic>[],
          },
        }),
      ),
    );

    expect(result.capabilitiesJson, '{"extensions":[]}');
  });

  for (final (code, matcher) in <(int, Matcher)>[
    (40, isA<SubsonicAuthException>()),
    (41, isA<SubsonicTokenAuthUnsupportedException>()),
  ]) {
    test('error $code on the extensions call still fails sign-in', () async {
      await expectLater(
        probeExtensions((_) => subsonicError(code)),
        throwsA(matcher),
      );
    });
  }

  for (final (name, failure)
      in <(String, DioException Function(RequestOptions))>[
        (
          'a time-out',
          (request) => DioException.connectionTimeout(
            timeout: const Duration(seconds: 1),
            requestOptions: request,
          ),
        ),
        (
          'a slow answer',
          (request) => DioException.receiveTimeout(
            timeout: const Duration(seconds: 1),
            requestOptions: request,
          ),
        ),
        (
          'a refused connection',
          (request) => DioException.connectionError(
            requestOptions: request,
            reason: 'Connection refused',
          ),
        ),
        (
          'a dropped connection',
          (request) => DioException(
            requestOptions: request,
            error: const HttpException('Connection closed'),
          ),
        ),
      ]) {
    test('$name on the extensions call still fails sign-in', () async {
      await expectLater(
        probeExtensions((request) => throw failure(request)),
        throwsA(isA<SubsonicConnectionException>()),
      );
    });
  }
}

class _Adapter implements HttpClientAdapter {
  new(this.respond);

  /// A [ResponseBody], or a map sent as a 200 JSON answer.
  final Object Function(RequestOptions request) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final answer = respond(options);
    if (answer is ResponseBody) return answer;
    return ResponseBody.fromString(
      jsonEncode(answer),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
