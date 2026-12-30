import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/listenbrainz_api_client.dart';
import 'package:navis/src/features/integrations/data/integration_guard_interceptor.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';

class _MockDio extends Mock implements Dio;

class _Adapter implements HttpClientAdapter {
  new(this.respond);
  final ResponseBody Function(RequestOptions) respond;
  final requests = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('connection failure classes with real Dio transformation', () {
    test('documented valid HTTP 200 connects with the username', () async {
      final dio = Dio(ListenBrainzApiClient.baseOptions)
        ..httpClientAdapter = _Adapter(
          (_) => ResponseBody.fromString(
            '{"code":200,"message":"Token valid.", '
            '"valid":true,"user_name":"fixture"}',
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          ),
        );
      addTearDown(dio.close);
      final details = await ListenBrainzApiClient(dio: dio)
          .validateTokenDetails('fixture');
      expect(details.valid, isTrue);
      expect(details.userName, 'fixture');
    });
    for (final status in [404, 410, 500, 503]) {
      for (final submit in [false, true]) {
        test('HTTP $status is unavailable, submit=$submit', () async {
          final dio = Dio(ListenBrainzApiClient.baseOptions)
            ..httpClientAdapter = _Adapter(
              (_) => ResponseBody.fromString(
                '{"error":"Unavailable"}',
                status,
                headers: {
                  Headers.contentTypeHeader: ['application/json'],
                },
              ),
            );
          addTearDown(dio.close);
          final client = ListenBrainzApiClient(dio: dio);
          await expectLater(
            submit
                ? client.sendPlayingNow(
                    userToken: 'fixture',
                    artist: 'Fixture',
                    track: 'Track',
                  )
                : client.validateTokenDetails('fixture'),
            throwsA(
              isA<ListenBrainzUnavailableException>().having(
                (e) => e.statusCode,
                'HTTP status',
                status,
              ),
            ),
          );
        });
      }
    }
    for (final status in [200, 404]) {
      test('HTML $status is unavailable', () async {
        final dio = Dio(ListenBrainzApiClient.baseOptions)
          ..httpClientAdapter = _Adapter(
            (_) => ResponseBody.fromString(
              '<html>Unavailable</html>',
              status,
              headers: {
                Headers.contentTypeHeader: ['text/html'],
              },
            ),
          );
        addTearDown(dio.close);
        final client = ListenBrainzApiClient(dio: dio);
        await expectLater(
          client.validateTokenDetails('fixture'),
          throwsA(isA<ListenBrainzUnavailableException>()),
        );
        await expectLater(
          client.sendPlayingNow(
            userToken: 'fixture',
            artist: 'Fixture',
            track: 'Track',
          ),
          throwsA(isA<ListenBrainzUnavailableException>()),
        );
      });
    }
    for (final (name, body) in [
      ('an HTML block page', '<html>Blocked</html>'),
      ('an empty body', ''),
      ('JSON that is not ListenBrainz', '{"message":"Forbidden"}'),
    ]) {
      test('403 with $name does not reject the token', () async {
        final dio = Dio(ListenBrainzApiClient.baseOptions)
          ..httpClientAdapter = _Adapter(
            (_) => ResponseBody.fromString(
              body,
              403,
              headers: {
                Headers.contentTypeHeader: [
                  body.startsWith('{') ? 'application/json' : 'text/html',
                ],
              },
            ),
          );
        addTearDown(dio.close);
        final client = ListenBrainzApiClient(dio: dio);
        final unavailable = throwsA(
          isA<ListenBrainzUnavailableException>().having(
            (error) => error.statusCode,
            'statusCode',
            403,
          ),
        );
        await expectLater(client.validateTokenDetails('fixture'), unavailable);
        await expectLater(
          client.sendPlayingNow(
            userToken: 'fixture',
            artist: 'Fixture',
            track: 'Track',
          ),
          unavailable,
        );
        await expectLater(
          client.submitRecordingFeedback(
            userToken: 'fixture',
            recordingMbid: 'mbid',
            score: 1,
          ),
          unavailable,
        );
        await expectLater(
          client.lookupRecordingMbid(
            userToken: 'fixture',
            title: 'Track',
            artist: 'Fixture',
          ),
          unavailable,
        );
      });
    }
    test('ListenBrainz own 403 rejects the token for likes too', () async {
      final dio = Dio(ListenBrainzApiClient.baseOptions)
        ..httpClientAdapter = _Adapter(
          (_) => ResponseBody.fromString(
            '{"code":403,"error":"Forbidden."}',
            403,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          ),
        );
      addTearDown(dio.close);
      final client = ListenBrainzApiClient(dio: dio);
      await expectLater(
        client.submitRecordingFeedback(
          userToken: 'fixture',
          recordingMbid: 'mbid',
          score: 1,
        ),
        throwsA(isA<ListenBrainzInvalidTokenException>()),
      );
      await expectLater(
        client.lookupRecordingMbid(
          userToken: 'fixture',
          title: 'Track',
          artist: 'Fixture',
        ),
        throwsA(isA<ListenBrainzInvalidTokenException>()),
      );
    });
    for (final (name, body, type) in [
      ('an HTML page', '<html>Blocked</html>', 'text/html'),
      ('plain text', 'Blocked', 'text/plain'),
      ('nothing', '', 'application/json'),
    ]) {
      test('HTTP 200 with $name did not take a like or a play', () async {
        final dio = Dio(ListenBrainzApiClient.baseOptions)
          ..httpClientAdapter = _Adapter(
            (_) => ResponseBody.fromString(
              body,
              200,
              headers: {
                Headers.contentTypeHeader: [type],
              },
            ),
          );
        addTearDown(dio.close);
        final client = ListenBrainzApiClient(dio: dio);
        final unavailable = throwsA(
          isA<ListenBrainzUnavailableException>().having(
            (e) => e.statusCode,
            'HTTP status',
            200,
          ),
        );
        await expectLater(
          client.submitRecordingFeedback(
            userToken: 'fixture',
            recordingMbid: 'mbid',
            score: 1,
          ),
          unavailable,
        );
        await expectLater(
          client.submitSingleListen(
            userToken: 'fixture',
            artist: 'Fixture',
            track: 'Track',
            listenedAt: DateTime.utc(2026),
          ),
          unavailable,
        );
      });
    }
    for (final status in [200, 401, 403]) {
      test('HTTP $status or valid false rejects the token', () async {
        final dio = Dio(ListenBrainzApiClient.baseOptions)
          ..httpClientAdapter = _Adapter(
            (_) => ResponseBody.fromString(
              status == 200
                  ? '{"valid":false}'
                  : '{"code":$status,"error":"Invalid authorization token."}',
              status,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            ),
          );
        addTearDown(dio.close);
        final client = ListenBrainzApiClient(dio: dio);
        expect((await client.validateTokenDetails('fixture')).valid, isFalse);
        await expectLater(
          client.sendPlayingNow(
            userToken: 'fixture',
            artist: 'Fixture',
            track: 'Track',
          ),
          throwsA(isA<ListenBrainzInvalidTokenException>()),
        );
      });
    }
    test(
      'missing validity is unavailable rather than token rejection',
      () async {
        final dio = Dio(ListenBrainzApiClient.baseOptions)
          ..httpClientAdapter = _Adapter(
            (_) => ResponseBody.fromString(
              '{}',
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
              },
            ),
          );
        addTearDown(dio.close);
        await expectLater(
          ListenBrainzApiClient(dio: dio).validateTokenDetails('fixture'),
          throwsA(isA<ListenBrainzUnavailableException>()),
        );
      },
    );
    for (final headers in [
      <String, List<String>>{},
      {
        'X-RateLimit-Remaining': ['0'],
        'X-RateLimit-Reset-In': ['90'],
      },
    ]) {
      test('429 respects request budget headers $headers', () async {
        final now = DateTime.utc(2026, 10, 11);
        final dio = Dio(ListenBrainzApiClient.baseOptions)
          ..httpClientAdapter = _Adapter(
            (_) => ResponseBody.fromString(
              '{}',
              429,
              headers: {
                Headers.contentTypeHeader: ['application/json'],
                ...headers,
              },
            ),
          );
        addTearDown(dio.close);
        final client = ListenBrainzApiClient(dio: dio, now: () => now);
        await expectLater(
          client.validateTokenDetails('fixture'),
          throwsA(isA<ListenBrainzRateLimitedException>()),
        );
        expect(
          client.rateLimitedUntil,
          now.add(Duration(seconds: headers.isEmpty ? 60 : 90)),
        );
      });
    }
    for (final type in [
      DioExceptionType.connectionTimeout,
      DioExceptionType.receiveTimeout,
      DioExceptionType.connectionError,
    ]) {
      test('$type is unavailable', () async {
        final dio = Dio(ListenBrainzApiClient.baseOptions)
          ..httpClientAdapter = _Adapter(
            (o) => throw DioException(requestOptions: o, type: type),
          );
        addTearDown(dio.close);
        await expectLater(
          ListenBrainzApiClient(dio: dio).validateTokenDetails('fixture'),
          throwsA(isA<ListenBrainzUnavailableException>()),
        );
      });
    }
    test('online services off preserves IntegrationBlockedException', () async {
      final adapter = _Adapter(
        (_) => throw StateError('must not reach network'),
      );
      final dio = Dio(ListenBrainzApiClient.baseOptions)
        ..httpClientAdapter = adapter;
      dio.interceptors.add(
        IntegrationGuardInterceptor(
          service: IntegrationService.listenBrainz,
          readPolicy: () => const IntegrationPolicy(masterEnabled: false),
        ),
      );
      addTearDown(dio.close);
      await expectLater(
        ListenBrainzApiClient(dio: dio)
            .validateTokenDetails('fixture', userInitiated: true),
        throwsA(
          isA<DioException>().having(
            (e) => e.error,
            'blocked',
            isA<IntegrationBlockedException>(),
          ),
        ),
      );
      expect(adapter.requests, isEmpty);
    });
    for (final submit in [false, true]) {
      test(
        'same-host 308 to 404 keeps authorization and method, submit=$submit',
        () async {
          final adapter = _Adapter(
            (o) => o.uri.path.endsWith('/')
                ? ResponseBody.fromString(
                    '{}',
                    404,
                    headers: {
                      Headers.contentTypeHeader: ['application/json'],
                    },
                  )
                : ResponseBody.fromString(
                    '',
                    308,
                    headers: {
                      'location': ['${o.uri.path}/'],
                    },
                  ),
          );
          final dio = Dio(ListenBrainzApiClient.baseOptions)
            ..httpClientAdapter = adapter;
          addTearDown(dio.close);
          final client = ListenBrainzApiClient(dio: dio);
          await expectLater(
            submit
                ? client.sendPlayingNow(
                    userToken: 'fixture',
                    artist: 'Fixture',
                    track: 'Track',
                  )
                : client.validateTokenDetails('fixture'),
            throwsA(
              isA<ListenBrainzUnavailableException>().having(
                (e) => e.statusCode,
                'HTTP status',
                404,
              ),
            ),
          );
          expect(adapter.requests, hasLength(2));
          expect(adapter.requests.map((r) => r.headers['Authorization']), [
            'Token fixture',
            'Token fixture',
          ]);
          expect(
            adapter.requests.map((r) => r.method),
            submit ? ['POST', 'POST'] : ['GET', 'GET'],
          );
          if (submit) {
            expect(adapter.requests.last.data, adapter.requests.first.data);
          }
        },
      );
    }
    test('redirects never forward credentials across origins', () async {
      final adapter = _Adapter(
        (_) => ResponseBody.fromString(
          '',
          308,
          headers: {
            'location': ['https://example.invalid/'],
          },
        ),
      );
      final dio = Dio(ListenBrainzApiClient.baseOptions)
        ..httpClientAdapter = adapter;
      addTearDown(dio.close);
      await expectLater(
        ListenBrainzApiClient(dio: dio).validateTokenDetails('fixture'),
        throwsA(isA<ListenBrainzUnavailableException>()),
      );
      expect(adapter.requests, hasLength(1));
    });
  });

  for (final (remaining, reset, seconds) in [
    ('0', '60', 60),
    ('0', '9999', 300),
    ('1', '60', 0),
    ('bad', '60', 0),
    ('0', 'bad', 0),
    ('0', '-1', 0),
  ]) {
    test(
      'ListenBrainz dispatch limit remaining=$remaining reset=$reset',
      () async {
        var now = DateTime.utc(2026, 10, 7);
        var requests = 0;
        final dio = Dio();
        addTearDown(dio.close);
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests++;
              handler.resolve(
                Response<Object?>(
                  requestOptions: options,
                  statusCode: 200,
                  data: <String, dynamic>{'status': 'ok'},
                  headers: Headers.fromMap({
                    'X-RateLimit-Remaining': [remaining],
                    'X-RateLimit-Reset-In': [reset],
                  }),
                ),
              );
            },
          ),
        );
        final client = ListenBrainzApiClient(dio: dio, now: () => now);
        Future<void> send() => client.sendPlayingNow(
          userToken: 'fixture',
          artist: 'Fixture',
          track: 'Track',
        );
        await send();
        expect(client.isRateLimited, seconds > 0);
        if (seconds > 0) {
          expect(client.rateLimitedUntil, now.add(Duration(seconds: seconds)));
          await expectLater(
            send(),
            throwsA(isA<ListenBrainzRateLimitedException>()),
          );
          expect(requests, 1);
          now = now.add(Duration(seconds: seconds));
        }
        await send();
        expect(requests, 2);
      },
    );
  }

  test('repeated rate-limit headers are ignored as malformed', () async {
    final dio = Dio();
    addTearDown(dio.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response<Object?>(
              requestOptions: options,
              statusCode: 200,
              data: <String, dynamic>{'status': 'ok'},
              headers: Headers.fromMap({
                'X-RateLimit-Remaining': ['0', '1'],
                'X-RateLimit-Reset-In': ['60'],
              }),
            ),
          );
        },
      ),
    );
    final client = ListenBrainzApiClient(dio: dio);
    await client.sendPlayingNow(
      userToken: 'fixture',
      artist: 'Fixture',
      track: 'Track',
    );
    expect(client.isRateLimited, isFalse);
  });

  setUpAll(() {
    registerFallbackValue(Options());
    registerFallbackValue(<String, Object?>{});
  });

  test('validateTokenDetails parses validity and username', () async {
    final dio = _MockDio();
    when(
      () => dio.request<Object?>(
        '/validate-token',
        options: any(named: 'options'),
      ),
    ).thenAnswer(
      (_) async => Response<Object?>(
        requestOptions: RequestOptions(path: '/validate-token'),
        data: <String, dynamic>{'valid': true, 'user_name': 'alice'},
      ),
    );

    final details = await ListenBrainzApiClient(dio: dio)
        .validateTokenDetails('token');

    expect(details.valid, isTrue);
    expect(details.userName, 'alice');
  });

  test('getRecommendationPlaylists parses JSPF playlist metadata', () async {
    final dio = _MockDio();
    when(
      () => dio.get<Map<String, dynamic>>(
        '/user/alice/playlists/recommendations',
        options: any(named: 'options'),
      ),
    ).thenAnswer(
      (_) async => Response<Map<String, dynamic>>(
        requestOptions: RequestOptions(
          path: '/user/alice/playlists/recommendations',
        ),
        data: <String, dynamic>{
          'playlists': <String, dynamic>{
            'playlist': <Map<String, dynamic>>[
              <String, dynamic>{
                'identifier': <String>[
                  'https://musicbrainz.org/playlist/11111111-1111-1111-1111-111111111111',
                ],
                'title': 'Weekly Exploration',
                'creator': 'ListenBrainz',
                'annotation': 'Fresh recommendations',
                'extension': <String, dynamic>{
                  'https://musicbrainz.org/doc/jspf#playlist':
                      <String, dynamic>{
                        'additional_metadata': <String, dynamic>{
                          'algorithm_metadata': <String, dynamic>{
                            'source_patch': 'weekly-exploration',
                          },
                        },
                      },
                },
              },
            ],
          },
        },
      ),
    );

    final playlists = await ListenBrainzApiClient(dio: dio)
        .getRecommendationPlaylists(userName: 'alice', userToken: 'token');

    expect(playlists, hasLength(1));
    expect(playlists.single.identifier, '11111111-1111-1111-1111-111111111111');
    expect(playlists.single.title, 'Weekly Exploration');
    expect(playlists.single.description, 'Fresh recommendations');
    expect(playlists.single.sourcePatch, 'weekly-exploration');
    expect(playlists.single.recommendationDisplayTitle, 'Weekly Exploration');
  });

  test('getPlaylist preserves JSPF track metadata', () async {
    final dio = _MockDio();
    when(
      () => dio.get<Map<String, dynamic>>(
        '/playlist/11111111-1111-1111-1111-111111111111',
        queryParameters: any(named: 'queryParameters'),
        options: any(named: 'options'),
      ),
    ).thenAnswer((invocation) async {
      final params =
          invocation.namedArguments[#queryParameters] as Map<String, Object?>;
      expect(params['fetch_metadata'], isTrue);
      return Response<Map<String, dynamic>>(
        requestOptions: RequestOptions(
          path: '/playlist/11111111-1111-1111-1111-111111111111',
        ),
        data: <String, dynamic>{
          'playlist': <String, dynamic>{
            'identifier': 'https://musicbrainz.org/playlist/11111111-1111-1111-1111-111111111111',
            'title': 'Weekly Exploration',
            'track': <String, dynamic>{
              'track': <Map<String, dynamic>>[
                <String, dynamic>{
                  'title': 'Song A',
                  'creator': 'Artist A',
                  'album': 'Album A',
                  'duration': 181000,
                  'identifier': <String>[
                    'https://musicbrainz.org/recording/22222222-2222-2222-2222-222222222222',
                  ],
                  'extension': <String, dynamic>{
                    'https://musicbrainz.org/doc/jspf#track': <String, dynamic>{
                      'additional_metadata': <String, dynamic>{
                        'recording_msid': 'msid-1',
                      },
                    },
                  },
                },
              ],
            },
          },
        },
      );
    });

    final playlist = await ListenBrainzApiClient(
      dio: dio,
    ).getPlaylist('11111111-1111-1111-1111-111111111111', userToken: 'token');

    expect(playlist.tracks, hasLength(1));
    expect(playlist.tracks.single.title, 'Song A');
    expect(playlist.tracks.single.creator, 'Artist A');
    expect(playlist.tracks.single.album, 'Album A');
    expect(playlist.tracks.single.durationSeconds, 181);
    expect(playlist.tracks.single.recordingMsid, 'msid-1');
    expect(playlist.tracks.single.raw, contains('identifier'));
  });

  test(
    'getPlaylist parses detail payload with tracks directly on playlist',
    () async {
      final dio = _MockDio();
      when(
        () => dio.get<Map<String, dynamic>>(
          '/playlist/55555555-5555-5555-5555-555555555555',
          queryParameters: any(named: 'queryParameters'),
          options: any(named: 'options'),
        ),
      ).thenAnswer(
        (_) async => Response<Map<String, dynamic>>(
          requestOptions: RequestOptions(
            path: '/playlist/55555555-5555-5555-5555-555555555555',
          ),
          data: <String, dynamic>{
            'playlist': <String, dynamic>{
              'identifier': 'https://musicbrainz.org/playlist/55555555-5555-5555-5555-555555555555',
              'title': 'Weekly Jams',
              'track': <Map<String, dynamic>>[
                <String, dynamic>{
                  'title': 'Direct Song',
                  'creator': 'Direct Artist',
                  'extension': <String, dynamic>{
                    'https://musicbrainz.org/doc/jspf#track': <String, dynamic>{
                      'additional_metadata': <String, dynamic>{
                        'recording_mbid':
                            '66666666-6666-6666-6666-666666666666',
                      },
                    },
                  },
                },
              ],
            },
          },
        ),
      );

      final playlist = await ListenBrainzApiClient(
        dio: dio,
      ).getPlaylist('55555555-5555-5555-5555-555555555555', userToken: 'token');

      expect(playlist.tracks, hasLength(1));
      expect(playlist.tracks.single.title, 'Direct Song');
      expect(playlist.tracks.single.creator, 'Direct Artist');
      expect(
        playlist.tracks.single.recordingMbid,
        '66666666-6666-6666-6666-666666666666',
      );
    },
  );

  test('submitRecordingFeedback posts MBID score with auth', () async {
    final dio = _MockDio();
    when(
      () => dio.post<Object?>(
        '/feedback/recording-feedback',
        data: any(named: 'data'),
        options: any(named: 'options'),
      ),
    ).thenAnswer(
      (_) async => Response<Object?>(
        data: <String, dynamic>{'status': 'ok'},
        requestOptions: RequestOptions(path: '/feedback/recording-feedback'),
      ),
    );

    await ListenBrainzApiClient(dio: dio).submitRecordingFeedback(
      userToken: 'token',
      recordingMbid: '22222222-2222-2222-2222-222222222222',
      score: 1,
    );

    final captured = verify(
      () => dio.post<Object?>(
        '/feedback/recording-feedback',
        data: captureAny(named: 'data'),
        options: captureAny(named: 'options'),
      ),
    ).captured;
    expect(captured[0], <String, Object>{
      'recording_mbid': '22222222-2222-2222-2222-222222222222',
      'score': 1,
    });
    final options = captured[1] as Options;
    expect(options.headers?['Authorization'], 'Token token');
  });

  test('submitRecordingFeedback maps invalid token response', () async {
    final dio = _MockDio();
    when(
      () => dio.post<Object?>(
        '/feedback/recording-feedback',
        data: any(named: 'data'),
        options: any(named: 'options'),
      ),
    ).thenThrow(
      DioException(
        requestOptions: RequestOptions(path: '/feedback/recording-feedback'),
        response: Response<void>(
          requestOptions: RequestOptions(path: '/feedback/recording-feedback'),
          statusCode: 401,
        ),
      ),
    );

    expect(
      () => ListenBrainzApiClient(dio: dio).submitRecordingFeedback(
        userToken: 'bad-token',
        recordingMbid: '22222222-2222-2222-2222-222222222222',
        score: 0,
      ),
      throwsA(isA<ListenBrainzInvalidTokenException>()),
    );
  });

  group('lookupRecordingMbid with real Dio transformation', () {
    Future<String?> lookup(int status, String body) {
      final dio = Dio(ListenBrainzApiClient.baseOptions)
        ..httpClientAdapter = _Adapter(
          (_) => ResponseBody.fromString(
            body,
            status,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          ),
        );
      addTearDown(dio.close);
      return ListenBrainzApiClient(dio: dio)
          .lookupRecordingMbid(userToken: 'fixture', title: 'T', artist: 'A');
    }

    for (final (name, status, body) in [
      ('an empty body', 200, ''),
      ('204', 204, ''),
      ('JSON null', 200, 'null'),
      ('an error', 200, '{"error":"Try later"}'),
      ('a code', 200, '{"code":500}'),
    ]) {
      test('$name is no answer, not "no match"', () async {
        await expectLater(
          lookup(status, body),
          throwsA(isA<ListenBrainzUnavailableException>()),
        );
      });
    }

    for (final body in ['{}', '{"recording_mbid":null}']) {
      test('$body is no match', () async {
        expect(await lookup(200, body), isNull);
      });
    }
  });

  test('lookupRecordingMbid parses MBID and sends auth', () async {
    final dio = _MockDio();
    when(
      () => dio.get<Map<String, dynamic>>(
        '/metadata/lookup',
        queryParameters: any(named: 'queryParameters'),
        options: any(named: 'options'),
      ),
    ).thenAnswer(
      (_) async => Response<Map<String, dynamic>>(
        requestOptions: RequestOptions(path: '/metadata/lookup'),
        data: <String, dynamic>{
          'recording_mbid': '33333333-3333-3333-3333-333333333333',
        },
      ),
    );

    final mbid = await ListenBrainzApiClient(dio: dio).lookupRecordingMbid(
      userToken: 'token',
      title: 'Song A',
      artist: 'Artist A',
      album: 'Album A',
    );

    expect(mbid, '33333333-3333-3333-3333-333333333333');
    final captured = verify(
      () => dio.get<Map<String, dynamic>>(
        '/metadata/lookup',
        queryParameters: captureAny(named: 'queryParameters'),
        options: captureAny(named: 'options'),
      ),
    ).captured;
    expect(captured[0], <String, Object>{
      'recording_name': 'Song A',
      'artist_name': 'Artist A',
      'release_name': 'Album A',
    });
    final options = captured[1] as Options;
    expect(options.headers?['Authorization'], 'Token token');
  });

  test('lookupRecordingMbid handles empty match', () async {
    final dio = _MockDio();
    when(
      () => dio.get<Map<String, dynamic>>(
        '/metadata/lookup',
        queryParameters: any(named: 'queryParameters'),
        options: any(named: 'options'),
      ),
    ).thenAnswer(
      (_) async => Response<Map<String, dynamic>>(
        requestOptions: RequestOptions(path: '/metadata/lookup'),
        data: const <String, dynamic>{},
      ),
    );

    final mbid = await ListenBrainzApiClient(dio: dio).lookupRecordingMbid(
      userToken: 'token',
      title: 'Song A',
      artist: 'Artist A',
    );

    expect(mbid, isNull);
  });
}
