import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/api/models/server_capabilities.dart';

void main() {
  SubsonicApiClient createClient({
    required Dio dio,
    bool Function()? readSupportsSonicSimilarity,
  }) {
    return SubsonicApiClient(
      idKey: '',
      readSupportsSonicSimilarity: readSupportsSonicSimilarity,
      baseUrl: 'https://example.com',
      authConfig: const SubsonicAuthConfig(
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
      dio: dio,
      enableLogging: false,
    );
  }

  Map<String, dynamic> ok(Map<String, dynamic> payload) {
    return <String, dynamic>{
      'subsonic-response': <String, dynamic>{
        'status': 'ok',
        'version': '1.16.1',
        ...payload,
      },
    };
  }

  test('formPost capability parses with and without the extension', () {
    const json = '{"extensions":[{"name":"formPost","versions":["1"]}]}';
    expect(ServerCapabilities.supportsFormPostIn(json), isTrue);
    for (final other in <String?>[null, '', 'not json', '{"extensions":[]}']) {
      expect(ServerCapabilities.supportsFormPostIn(other), isFalse);
    }
  });

  group('sonicSimilarity', () {
    const sonicJson =
        '{"extensions":[{"name":"sonicSimilarity","versions":["1"]}]}';

    test('capability parses with and without the extension', () {
      expect(ServerCapabilities.supportsSonicSimilarityIn(sonicJson), isTrue);
      expect(const ServerCapabilities().supportsSonicSimilarity, isFalse);
      for (final other in <String?>[
        null,
        '',
        'not json',
        '{"extensions":[{"name":"transcodeOffset","versions":["1"]}]}',
      ]) {
        expect(ServerCapabilities.supportsSonicSimilarityIn(other), isFalse);
      }
    });

    /// Records request paths; answers per path from [answers].
    (SubsonicApiClient, List<String>) clientWith(
      bool capable,
      Map<String, Object> answers,
    ) {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final paths = <String>[];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            paths.add(options.path);
            final answer = answers[options.path];
            if (answer is int) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  response: Response<dynamic>(
                    requestOptions: options,
                    statusCode: answer,
                  ),
                  type: DioExceptionType.badResponse,
                ),
              );
              return;
            }
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: ok(answer as Map<String, dynamic>),
              ),
            );
          },
        ),
      );
      return (
        createClient(dio: dio, readSupportsSonicSimilarity: () => capable),
        paths,
      );
    }

    Map<String, dynamic> sonic(List<String> ids) => <String, dynamic>{
      'sonicMatch': [
        for (final id in ids)
          <String, dynamic>{
            'entry': <String, dynamic>{'id': id, 'title': id},
            'similarity': 0.9,
          },
      ],
    };
    final generic = <String, dynamic>{
      'similarSongs2': <String, dynamic>{
        'song': [
          <String, dynamic>{'id': 'generic', 'title': 'g'},
        ],
      },
    };

    test('parses sonicMatch entries in server order', () async {
      final (client, paths) = clientWith(true, {
        '/rest/getSonicSimilarTracks.view': sonic(['b', 'a', 'c']),
      });
      final songs = await client.getSonicSimilarTracks('seed', count: 3);
      expect(songs.map((s) => s.id), ['b', 'a', 'c']);
      expect(paths, ['/rest/getSonicSimilarTracks.view']);
    });

    test('skips malformed matches and the seed itself', () async {
      final answer = sonic(['seed', 'a']);
      (answer['sonicMatch'] as List).insert(1, <String, dynamic>{
        'similarity': 0.5,
      });
      final (client, _) = clientWith(true, {
        '/rest/getSonicSimilarTracks.view': answer,
      });
      final songs = await client.getSonicSimilarTracks('seed');
      expect(songs.map((s) => s.id), ['a']);
    });

    test('capable: getSimilarSongs2 returns sonic results', () async {
      final (client, paths) = clientWith(true, {
        '/rest/getSonicSimilarTracks.view': sonic(['s1']),
        '/rest/getSimilarSongs2.view': generic,
      });
      final songs = await client.getSimilarSongs2('seed');
      expect(songs.single.id, 's1');
      expect(paths, ['/rest/getSonicSimilarTracks.view']);
    });

    for (final failing in <String, Object>{
      '404': 404,
      '500': 500,
      'empty': sonic(const []),
    }.entries) {
      test(
        'capable: sonic ${failing.key} falls back to getSimilarSongs2',
        () async {
          final (client, paths) = clientWith(true, {
            '/rest/getSonicSimilarTracks.view': failing.value,
            '/rest/getSimilarSongs2.view': generic,
          });
          final songs = await client.getSimilarSongs('seed');
          expect(songs.single.id, 'generic');
          expect(paths, [
            '/rest/getSonicSimilarTracks.view',
            '/rest/getSimilarSongs2.view',
          ]);
        },
      );
    }

    test('not capable: no sonic request is made', () async {
      final (client, paths) = clientWith(false, {
        '/rest/getSimilarSongs2.view': generic,
      });
      final songs = await client.getSimilarSongs('seed');
      expect(songs.single.id, 'generic');
      expect(paths, ['/rest/getSimilarSongs2.view']);
    });
  });

  test('connectionIdentity follows identityUrl, not the active base url', () {
    SubsonicApiClient at(String base, {String? identity}) => SubsonicApiClient(
      idKey: '',
      baseUrl: base,
      identityUrl: identity,
      authConfig: const SubsonicAuthConfig(
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
      dio: Dio(),
      enableLogging: false,
    );
    final outside = at(
      'https://music.example.com',
      identity: 'https://music.example.com',
    );
    final home = at(
      'http://192.168.1.5:4533',
      identity: 'https://music.example.com',
    );
    expect(home.connectionIdentity, outside.connectionIdentity);
    // Without identityUrl the base url is the identity, as before.
    expect(
      at('https://music.example.com').connectionIdentity,
      outside.connectionIdentity,
    );
    expect(
      at('http://192.168.1.5:4533').connectionIdentity,
      isNot(outside.connectionIdentity),
    );
  });

  group('SubsonicApiClient', () {
    group('radio administration', () {
      late SubsonicApiClient client;
      late List<RequestOptions> requests;
      var payload = <String, dynamic>{};

      setUp(() {
        requests = [];
        payload = {};
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests.add(options);
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: ok(payload),
                ),
              );
            },
          ),
        );
        client = createClient(dio: dio);
      });

      for (final role in <Object?>[true, false, null, 'true']) {
        test('adminRole $role grants only explicit true', () async {
          payload = {
            'user': {'adminRole': ?role},
          };
          expect(await client.getUserIsAdmin('alice'), role == true);
          expect(requests.single.path, '/rest/getUser.view');
          expect(requests.single.queryParameters['username'], 'alice');
        });
      }

      test('missing user is not an admin', () async {
        expect(await client.getUserIsAdmin('alice'), isFalse);
      });

      test('create uses homepageUrl and disables retries', () async {
        await client.createInternetRadioStation(
          name: 'Station',
          streamUrl: 'https://radio.example/stream',
          homepageUrl: 'https://radio.example',
        );
        final request = requests.single;
        expect(request.path, '/rest/createInternetRadioStation.view');
        expect(request.queryParameters, containsPair('name', 'Station'));
        expect(
          request.queryParameters,
          containsPair('streamUrl', 'https://radio.example/stream'),
        );
        expect(
          request.queryParameters,
          containsPair('homepageUrl', 'https://radio.example'),
        );
        expect(request.queryParameters, isNot(contains('homePageUrl')));
        expect(request.extra['navisDisableRetry'], isTrue);
      });

      test('create omits an absent homepage', () async {
        await client.createInternetRadioStation(
          name: 'Station',
          streamUrl: 'https://radio.example/stream',
        );
        expect(requests.single.queryParameters, isNot(contains('homepageUrl')));
      });

      test(
        'update sends all fields and an empty homepageUrl to clear',
        () async {
          for (final homepage in <String?>['https://radio.example', null, '']) {
            await client.updateInternetRadioStation(
              id: 'r1',
              name: 'Renamed',
              streamUrl: 'https://radio.example/new',
              homepageUrl: homepage,
            );
            final request = requests.last;
            expect(request.path, '/rest/updateInternetRadioStation.view');
            expect(request.queryParameters, containsPair('id', 'r1'));
            expect(request.queryParameters, containsPair('name', 'Renamed'));
            expect(
              request.queryParameters,
              containsPair('streamUrl', 'https://radio.example/new'),
            );
            expect(
              request.queryParameters,
              containsPair('homepageUrl', homepage ?? ''),
            );
            expect(request.queryParameters, isNot(contains('homePageUrl')));
          }
        },
      );

      test('delete sends the station id', () async {
        await client.deleteInternetRadioStation('r1');
        expect(requests.single.path, '/rest/deleteInternetRadioStation.view');
        expect(requests.single.queryParameters, containsPair('id', 'r1'));
      });

      test('response parses homePageUrl', () async {
        payload = {
          'internetRadioStations': {
            'internetRadioStation': [
              {
                'id': 'r1',
                'name': 'Station',
                'streamUrl': 'https://radio.example/stream',
                'homePageUrl': 'https://radio.example',
              },
            ],
          },
        };
        expect(
          (await client.getInternetRadioStations()).single.homePageUrl,
          'https://radio.example',
        );
      });

      test('mutations propagate Subsonic permission errors', () async {
        payload = {
          'status': 'failed',
          'error': {'code': 50, 'message': 'Permission denied'},
        };
        await expectLater(
          client.createInternetRadioStation(
            name: 'Station',
            streamUrl: 'https://radio.example/stream',
          ),
          throwsA(isA<SubsonicException>()),
        );
        await expectLater(
          client.updateInternetRadioStation(
            id: 'r1',
            name: 'Station',
            streamUrl: 'https://radio.example/stream',
          ),
          throwsA(isA<SubsonicException>()),
        );
        await expectLater(
          client.deleteInternetRadioStation('r1'),
          throwsA(isA<SubsonicException>()),
        );
      });
    });

    test(
      'parses the typed scan status node with an optional lastScan',
      () async {
        final dio = Dio();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) => handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: ok(<String, dynamic>{
                  'scanStatus': <String, dynamic>{
                    'scanning': false,
                    'count': 56166,
                    'lastScan': '2026-09-20T07:13:38.721Z',
                  },
                }),
              ),
            ),
          ),
        );
        final client = createClient(dio: dio);
        final status = await client.getScanStatus();
        expect(status.scanning, isFalse);
        expect(status.count, 56166);
        expect(status.lastScan, DateTime.utc(2026, 9, 20, 7, 13, 38, 721));
      },
    );
    test('scan status parses servers that omit lastScan and count', () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: ok(<String, dynamic>{
                'scanStatus': <String, dynamic>{'scanning': true},
              }),
            ),
          ),
        ),
      );
      final client = createClient(dio: dio);
      final status = await client.getScanStatus();
      expect(status.scanning, isTrue);
      expect(status.count, isNull);
      expect(status.lastScan, isNull);
    });
    test(
      'playlist creation disables retries for uncertain server outcomes',
      () async {
        final dio = Dio();
        final client = createClient(dio: dio);
        var calls = 0;
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              calls++;
              expect(options.path, '/rest/createPlaylist.view');
              expect(options.queryParameters['name'], 'Mix');
              expect(options.queryParameters['songId'], ['a', 'a']);
              expect(options.extra['navisDisableRetry'], isTrue);
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionTimeout,
                ),
              );
            },
          ),
        );
        await expectLater(
          client.createPlaylist('Mix', songIds: ['a', 'a']),
          throwsA(isA<SubsonicConnectionException>()),
        );
        expect(calls, 1);
      },
    );

    test('playlist mutations accept an empty success envelope', () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: ok({}),
            ),
          ),
        ),
      );
      final client = createClient(dio: dio);
      final updated = await client.updatePlaylist(id: 'p1', name: 'Renamed');
      expect(updated.id, 'p1');
      expect(updated.name, 'Renamed');
      final created = await client.createPlaylist('Legacy server playlist');
      expect(created.name, 'Legacy server playlist');
      // A mutation acknowledgement is not an authoritative membership snapshot.
      await expectLater(
        client.getPlaylist('p1'),
        throwsA(isA<SubsonicIncompleteResponseException>()),
      );
    });
    test('stars and unstars use entity-specific ID3 parameters', () async {
      final dio = Dio();
      final requests = <RequestOptions>[];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: ok({}),
              ),
            );
          },
        ),
      );
      final client = createClient(dio: dio);
      for (final type in ['song', 'album', 'artist']) {
        await client.star('same-id', itemType: type);
        await client.unstar('same-id', itemType: type);
      }
      expect(requests, hasLength(6));
      for (var i = 0; i < requests.length; i++) {
        final parameter = ['id', 'albumId', 'artistId'][i ~/ 2];
        final ids = Map<String, dynamic>.fromEntries(
          requests[i].queryParameters.entries.where(
            (entry) => ['id', 'albumId', 'artistId'].contains(entry.key),
          ),
        );
        expect(ids, {parameter: 'same-id'});
      }
    });
    for (final payload in <Map<String, dynamic>>[
      {},
      {'playlists': null},
      {'playlists': <Object?>[]},
      {
        'playlists': {
          'playlist': ['invalid'],
        },
      },
    ]) {
      test(
        'rejects malformed authoritative playlist snapshot $payload',
        () async {
          final dio = Dio();
          dio.interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    statusCode: 200,
                    data: ok(payload),
                  ),
                );
              },
            ),
          );
          await expectLater(
            createClient(dio: dio).getPlaylists(),
            throwsA(isA<SubsonicException>()),
          );
        },
      );
    }

    test('permits explicit empty playlist snapshots', () async {
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: ok({'playlists': <String, dynamic>{}}),
              ),
            );
          },
        ),
      );
      final client = createClient(dio: dio);
      expect(await client.getPlaylists(), isEmpty);
    });

    test('ping succeeds and returns server api version', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      late RequestOptions captured;
      createClient(dio: dio);

      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            captured = options;
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: ok(const <String, dynamic>{}),
              ),
            );
          },
        ),
      );

      final version = await createClient(dio: dio).ping();

      expect(captured.path, '/rest/ping.view');
      expect(captured.queryParameters['f'], 'json');
      expect(captured.headers['User-Agent'], AppConstants.userAgent);
      expect(version, '1.16.1');
    });

    test('ping falls back to configured api version when missing', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);

      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: <String, dynamic>{
                  'subsonic-response': const <String, dynamic>{'status': 'ok'},
                },
              ),
            );
          },
        ),
      );

      final version = await client.ping();
      expect(version, '1.16.1');
    });

    test('serverFingerprint reports what the server says it is now', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);
      var envelope = <String, dynamic>{
        'status': 'ok',
        'type': 'navidrome',
        'serverVersion': '0.65.0 (abc)',
      };
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: <String, dynamic>{'subsonic-response': envelope},
            ),
          ),
        ),
      );

      final named = await client.serverFingerprint();
      expect((named.type, named.serverVersion), ('navidrome', '0.65.0 (abc)'));
      envelope = {'status': 'ok'};
      final bare = await client.serverFingerprint();
      expect((bare.type, bare.serverVersion), (null, null));
    });

    test('parses OpenSubsonic extensions', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);

      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: ok(<String, dynamic>{
                  'openSubsonicExtensions': <String, dynamic>{
                    'openSubsonicExtension': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'name': 'transcodeOffset',
                        'versions': <String>['1'],
                      },
                    ],
                  },
                }),
              ),
            );
          },
        ),
      );

      final capabilities = await client.getOpenSubsonicExtensions();
      expect(capabilities.extensions, hasLength(1));
      expect(capabilities.extensions.first.name, 'transcodeOffset');
    });

    test('parses standard extension array with numeric versions', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: ok(<String, dynamic>{
                'openSubsonicExtensions': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'name': 'sonicSimilarity',
                    'versions': <int>[1],
                  },
                ],
              }),
            ),
          ),
        ),
      );

      final capabilities = await client.getOpenSubsonicExtensions();
      expect(capabilities.extensions.single.name, 'sonicSimilarity');
      expect(capabilities.extensions.single.versions, <String>['1']);
      expect(
        ServerCapabilities.fromJson(
          jsonDecode(jsonEncode(capabilities.toJson())) as Map<String, dynamic>,
        ),
        capabilities,
      );
    });

    test('keeps saved legacy capability JSON readable', () {
      final saved = ServerCapabilities.fromJson(<String, dynamic>{
        'extensions': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'transcodeOffset',
            'versions': <String>['1'],
          },
        ],
      });
      expect(saved.extensions.single.name, 'transcodeOffset');
    });

    test('reports transcodeOffset support from stored capability JSON', () {
      const json =
          '{"extensions":[{"name":"transcodeOffset","versions":["1"]}],'
          '"navis":{"libraryFreshness":"fresh"}}';
      expect(ServerCapabilities.supportsTranscodeOffsetIn(json), isTrue);
      expect(
        ServerCapabilities.fromJson(jsonDecode(json) as Map<String, dynamic>)
            .supportsTranscodeOffset,
        isTrue,
      );
      expect(const ServerCapabilities().supportsTranscodeOffset, isFalse);
      for (final other in [
        null,
        '',
        'not json',
        '[]',
        '{"extensions":[{"name":"sonicSimilarity"}]}',
      ]) {
        expect(ServerCapabilities.supportsTranscodeOffsetIn(other), isFalse);
      }
    });

    test('parses original standard similarSongs response', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);
      late RequestOptions captured;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            captured = options;
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: ok(<String, dynamic>{
                  'similarSongs': <String, dynamic>{
                    'song': <Map<String, dynamic>>[
                      <String, dynamic>{'id': 'similar-1', 'title': 'One'},
                    ],
                  },
                }),
              ),
            );
          },
        ),
      );

      final songs = await client.getLegacySimilarSongs('seed', count: 3);
      expect(captured.path, '/rest/getSimilarSongs.view');
      expect(captured.queryParameters['id'], 'seed');
      expect(songs.single.id, 'similar-1');
    });

    test('normalizes standard artist album entries for hydration', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: ok(<String, dynamic>{
                  'artist': <String, dynamic>{
                    'id': 'artist-1',
                    'name': 'Artist',
                    'album': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'id': 'album-1',
                        'name': 'Album',
                        'artistId': 'artist-1',
                      },
                    ],
                  },
                }),
              ),
            );
          },
        ),
      );

      final artist = await client.getArtist('artist-1');

      expect(artist.id, 'artist-1');
      expect(artist.albums.map((album) => album.id), <String>['album-1']);
    });

    test('getIndexes parses changed artist payload with timestamp', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);
      late RequestOptions captured;

      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            captured = options;
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: ok(<String, dynamic>{
                  'indexes': <String, dynamic>{
                    'lastModified': '1739980000000',
                    'index': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'name': 'A',
                        'artist': <Map<String, dynamic>>[
                          <String, dynamic>{'id': 'a1', 'name': 'Artist 1'},
                        ],
                      },
                    ],
                    'shortcut': <Map<String, dynamic>>[
                      <String, dynamic>{'id': 'a2', 'name': 'Artist 2'},
                    ],
                  },
                }),
              ),
            );
          },
        ),
      );

      final since = DateTime.utc(2025, 1, 1);
      final indexes = await client.getIndexes(ifModifiedSince: since);

      expect(captured.path, '/rest/getIndexes.view');
      expect(
        captured.queryParameters['ifModifiedSince'],
        since.millisecondsSinceEpoch,
      );
      expect(indexes.indexes, hasLength(1));
      expect(indexes.indexes.first.artists.single.id, 'a1');
      expect(indexes.shortcut.single.id, 'a2');
      expect(indexes.lastModified, isNotNull);
    });

    test('getIndexes handles missing lists safely', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);

      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: ok(<String, dynamic>{
                  'indexes': const <String, dynamic>{},
                }),
              ),
            );
          },
        ),
      );

      final indexes = await client.getIndexes();
      expect(indexes.indexes, isEmpty);
      expect(indexes.shortcut, isEmpty);
      expect(indexes.child, isEmpty);
      expect(indexes.lastModified, isNull);
    });

    test(
      'getArtistInfo2 deduplicates similar artists by id preserving order',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
        final client = createClient(dio: dio);
        late RequestOptions captured;

        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              captured = options;
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: ok(<String, dynamic>{
                    'artistInfo2': <String, dynamic>{
                      'similarArtist': <Map<String, dynamic>>[
                        <String, dynamic>{'id': 'a1', 'name': 'Alpha'},
                        <String, dynamic>{
                          'id': 'a1',
                          'name': 'Alpha Duplicate',
                        },
                        <String, dynamic>{'id': 'a2', 'name': 'Beta'},
                        <String, dynamic>{'id': 'A2', 'name': 'Beta Again'},
                      ],
                    },
                  }),
                ),
              );
            },
          ),
        );

        final info = await client.getArtistInfo2('artist-1');

        expect(captured.path, '/rest/getArtistInfo2.view');
        expect(captured.queryParameters['id'], 'artist-1');
        expect(info.similarArtists.map((artist) => artist.id), <String>[
          'a1',
          'a2',
        ]);
        expect(info.similarArtists.map((artist) => artist.name), <String>[
          'Alpha',
          'Beta',
        ]);
      },
    );

    test('parses one endpoint per category', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);

      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            switch (options.path) {
              case '/rest/getArtists.view':
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    statusCode: 200,
                    data: ok(<String, dynamic>{
                      'artists': <String, dynamic>{
                        'index': <Map<String, dynamic>>[
                          <String, dynamic>{
                            'artist': <Map<String, dynamic>>[
                              <String, dynamic>{'id': 'a1', 'name': 'A'},
                            ],
                          },
                        ],
                      },
                    }),
                  ),
                );
              case '/rest/getAlbumList2.view':
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    statusCode: 200,
                    data: ok(<String, dynamic>{
                      'albumList2': <String, dynamic>{
                        'album': <Map<String, dynamic>>[
                          <String, dynamic>{'id': 'al1', 'name': 'Album 1'},
                        ],
                      },
                    }),
                  ),
                );
              case '/rest/search3.view':
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    statusCode: 200,
                    data: ok(<String, dynamic>{
                      'searchResult3': <String, dynamic>{
                        'artist': <Map<String, dynamic>>[
                          <String, dynamic>{
                            'id': 'a1',
                            'name': 'A',
                            'isExternal': true,
                          },
                        ],
                        'album': <Map<String, dynamic>>[
                          <String, dynamic>{
                            'id': 'al1',
                            'name': 'Album 1',
                            'isExternal': false,
                          },
                        ],
                        'song': <Map<String, dynamic>>[
                          <String, dynamic>{'id': 's1', 'title': 'Song 1'},
                        ],
                      },
                    }),
                  ),
                );
              case '/rest/getPlaylists.view':
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    statusCode: 200,
                    data: ok(<String, dynamic>{
                      'playlists': <String, dynamic>{
                        'playlist': <Map<String, dynamic>>[
                          <String, dynamic>{'id': 'p1', 'name': 'Playlist'},
                        ],
                      },
                    }),
                  ),
                );
              case '/rest/getLyricsBySongId.view':
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    statusCode: 200,
                    data: ok(<String, dynamic>{
                      'lyricsList': <String, dynamic>{
                        'structuredLyrics': <Map<String, dynamic>>[
                          <String, dynamic>{
                            'lang': 'en',
                            'line': <Map<String, dynamic>>[
                              <String, dynamic>{'start': 0, 'value': 'line'},
                            ],
                          },
                        ],
                      },
                    }),
                  ),
                );
              case '/rest/getInternetRadioStations.view':
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    statusCode: 200,
                    data: ok(<String, dynamic>{
                      'internetRadioStations': <String, dynamic>{
                        'internetRadioStation': <Map<String, dynamic>>[
                          <String, dynamic>{
                            'id': 'r1',
                            'name': 'Station 1',
                            'streamUrl': 'https://radio.example.com/stream',
                          },
                        ],
                      },
                    }),
                  ),
                );
              case '/rest/star.view':
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: options,
                    statusCode: 200,
                    data: ok(const <String, dynamic>{}),
                  ),
                );
              default:
                handler.reject(
                  DioException(
                    requestOptions: options,
                    type: DioExceptionType.badResponse,
                  ),
                );
            }
          },
        ),
      );

      final artists = await client.getArtists();
      final albums = await client.getAlbumList2(type: 'newest');
      final search = await client.search3(query: 'q');
      final playlists = await client.getPlaylists();
      final lyrics = await client.getLyricsBySongId('s1');
      final stations = await client.getInternetRadioStations();
      await client.star('s1');

      expect(artists.first.id, 'a1');
      expect(albums.first.id, 'al1');
      expect(search.songs.first.id, 's1');
      expect(search.artists.first.isExternal, isTrue);
      expect(search.albums.first.isExternal, isFalse);
      expect(search.songs.first.isExternal, isNull);
      expect(playlists.first.id, 'p1');
      expect(lyrics.structuredLyrics.first.line.first.value, 'line');
      expect(stations.single.id, 'r1');
    });

    test('getAlbum maps Subsonic song payload into album songs', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);

      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path == '/rest/getAlbum.view') {
              handler.resolve(
                Response<dynamic>(
                  requestOptions: options,
                  statusCode: 200,
                  data: ok(<String, dynamic>{
                    'album': <String, dynamic>{
                      'id': 'al1',
                      'name': 'Album 1',
                      'song': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'id': 's1',
                          'title': 'Song 1',
                          'albumId': 'al1',
                        },
                      ],
                    },
                  }),
                ),
              );
              return;
            }
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
              ),
            );
          },
        ),
      );

      final album = await client.getAlbum('al1');
      expect(album.id, 'al1');
      expect(album.songs, hasLength(1));
      expect(album.songs.single.id, 's1');
    });

    test('forwards cancel token', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);
      final token = CancelToken();

      late RequestOptions captured;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            captured = options;
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: ok(<String, dynamic>{
                  'searchResult3': const <String, dynamic>{},
                }),
              ),
            );
          },
        ),
      );

      await client.search3(query: 'hello', cancelToken: token);
      expect(captured.cancelToken, same(token));
    });

    test('maps API error codes to typed exceptions', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);

      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: <String, dynamic>{
                  'subsonic-response': <String, dynamic>{
                    'status': 'failed',
                    'error': <String, dynamic>{
                      'code': 40,
                      'message': 'bad credentials',
                    },
                  },
                },
              ),
            );
          },
        ),
      );

      await expectLater(client.ping(), throwsA(isA<SubsonicAuthException>()));
    });

    test(
      'maps HTTP 530 into SubsonicGenericException with status code',
      () async {
        final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
        final client = createClient(dio: dio);

        // Disable default client interceptors to avoid retry backoff in this unit test.
        dio.interceptors.clear();
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.badResponse,
                  response: Response<dynamic>(
                    requestOptions: options,
                    statusCode: 530,
                    statusMessage: 'Origin DNS error',
                  ),
                ),
                true,
              );
            },
          ),
        );

        await expectLater(
          client.ping(),
          throwsA(
            predicate<Object>(
              (error) => error is SubsonicGenericException && error.code == 530,
            ),
          ),
        );
      },
    );

    test(
      'cover URI signing is confined to the current origin and endpoint',
      () {
        final client = createClient(
          dio: Dio(BaseOptions(baseUrl: 'https://example.com/music')),
        );
        final own = Uri.parse(
          'https://example.com/music/rest/getCoverArt.view?id=1&size=600&u=old-user&t=old-token',
        );
        final signed = client.authenticateCoverArtUri(own);
        expect(signed.queryParameters['u'], 'alice');
        expect(signed.queryParameters['t'], isNot('old-token'));
        expect(signed.queryParameters['size'], '600');
        for (final url in [
          'https://other.test/music/rest/getCoverArt.view?id=1',
          'http://example.com/music/rest/getCoverArt.view?id=1',
          'https://example.com/rest/getCoverArt.view?id=1',
          'https://example.com/music/rest/stream.view?id=1',
        ]) {
          final external = Uri.parse(url);
          expect(client.authenticateCoverArtUri(external), external);
        }
      },
    );

    test(
      'cover URIs minted on the other address rebase onto the active one',
      () {
        final client = SubsonicApiClient(
          idKey: '',
          baseUrl: 'http://192.168.1.20:4533',
          identityUrl: 'https://music.example.com/navidrome',
          serverUrls: const [
            'https://music.example.com/navidrome',
            'http://192.168.1.20:4533',
            'http://192.168.1.20:4534',
          ],
          authConfig: const SubsonicAuthConfig(
            username: 'alice',
            password: 'secret',
            apiVersion: '1.16.1',
          ),
          dio: Dio(BaseOptions(baseUrl: 'http://192.168.1.20:4533')),
          enableLogging: false,
        );
        // Old host with a base path that only that address has.
        final rebased = client.authenticateCoverArtUri(
          Uri.parse(
            'https://music.example.com/navidrome/rest/getCoverArt.view'
            '?id=7&size=300&u=old&t=stale&s=x',
          ),
        );
        expect(rebased.origin, 'http://192.168.1.20:4533');
        expect(rebased.path, '/rest/getCoverArt.view');
        expect(rebased.queryParameters['id'], '7');
        expect(rebased.queryParameters['size'], '300');
        expect(rebased.queryParameters['t'], isNot('stale'));
        // Same host, different port is its own server entry.
        expect(
          client
              .authenticateCoverArtUri(
                Uri.parse(
                  'http://192.168.1.20:4534/rest/getCoverArt.view?id=7',
                ),
              )
              .origin,
          'http://192.168.1.20:4533',
        );
        // A port that is not a server address, a third party and a wrong
        // endpoint stay untouched.
        for (final url in [
          'http://192.168.1.20:9999/rest/getCoverArt.view?id=7',
          'https://cdn.example.net/rest/getCoverArt.view?id=7',
          'https://music.example.com/rest/getCoverArt.view?id=7',
          'https://music.example.com/navidrome/rest/stream.view?id=7',
        ]) {
          final other = Uri.parse(url);
          expect(client.authenticateCoverArtUri(other), other);
        }
      },
    );

    test('onTransportFailure fires for connection errors only', () async {
      var failures = 0;
      SubsonicApiClient clientFor(Dio dio) => SubsonicApiClient(
        idKey: '',
        baseUrl: 'https://example.com',
        authConfig: const SubsonicAuthConfig(
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
        dio: dio,
        enableLogging: false,
        onTransportFailure: () => failures++,
      );
      Dio failing(DioExceptionType type, {int? status}) =>
          Dio(BaseOptions(baseUrl: 'https://example.com'))
            ..httpClientAdapter = _ThrowingAdapter(type, status: status);

      for (final type in [
        DioExceptionType.connectionError,
        DioExceptionType.connectionTimeout,
      ]) {
        await expectLater(
          clientFor(failing(type)).getArtists(),
          throwsA(isA<SubsonicConnectionException>()),
        );
      }
      expect(failures, 2);
      await expectLater(
        clientFor(failing(DioExceptionType.receiveTimeout)).getArtists(),
        throwsA(isA<SubsonicConnectionException>()),
      );
      await expectLater(
        clientFor(failing(DioExceptionType.badResponse, status: 500))
            .getArtists(),
        throwsA(isA<SubsonicGenericException>()),
      );
      expect(failures, 2);
    });

    test('an empty apiKey falls back to token auth', () {
      final client = createClient(
        dio: Dio(BaseOptions(baseUrl: 'https://example.com')),
      );
      final stream = client.streamUrl(id: 'song-1', apiKey: '');
      final cover = client.getCoverArtUrl(id: 'cover-1', apiKey: '');
      for (final uri in [stream, cover]) {
        expect(uri.queryParameters, isNot(contains('apiKey')));
        expect(uri.queryParameters, containsPair('u', isNotEmpty));
      }
    });

    test('apiKey signs stream and cover urls with apiKey only', () {
      final client = createClient(
        dio: Dio(BaseOptions(baseUrl: 'https://example.com')),
      );
      final stream = client.streamUrl(
        id: 'song-1',
        maxBitRate: 320,
        apiKey: 'nds_k',
      );
      final cover = client.getCoverArtUrl(
        id: 'cover-1',
        size: 500,
        apiKey: 'nds_k',
      );
      expect(stream.path, '/rest/stream.view');
      expect(stream.queryParameters, {
        'apiKey': 'nds_k',
        'v': '1.16.1',
        'c': subsonicClientName,
        'f': 'json',
        'id': 'song-1',
        'maxBitRate': '320',
      });
      expect(cover.path, '/rest/getCoverArt.view');
      expect(cover.queryParameters, {
        'apiKey': 'nds_k',
        'v': '1.16.1',
        'c': subsonicClientName,
        'f': 'json',
        'id': 'cover-1',
        'size': '500',
      });
    });

    test('without an apiKey the urls keep the token auth query', () {
      final client = createClient(
        dio: Dio(BaseOptions(baseUrl: 'https://example.com')),
      );
      for (final uri in [
        client.streamUrl(id: 's'),
        client.getCoverArtUrl(id: 'c'),
      ]) {
        expect(uri.queryParameters.keys, containsAll(['u', 't', 's']));
        expect(uri.queryParameters.containsKey('apiKey'), isFalse);
      }
    });

    test('builds media urls without fetching', () {
      final client = createClient(
        dio: Dio(BaseOptions(baseUrl: 'https://example.com')),
      );

      final stream = client.streamUrl(
        id: 'song-1',
        maxBitRate: 320,
        format: 'mp3',
      );
      final download = client.downloadUrl(id: 'song-1');
      final cover = client.getCoverArtUrl(id: 'cover-1', size: 500);

      expect(stream.path, '/rest/stream.view');
      expect(stream.queryParameters['id'], 'song-1');
      expect(stream.queryParameters['maxBitRate'], '320');
      expect(stream.queryParameters['format'], 'mp3');
      // Playback streams never ask for an estimated length.
      expect(stream.queryParameters, isNot(contains('estimateContentLength')));
      expect(
        client
            .streamUrl(
              id: 'song-1',
              format: 'opus',
              estimateContentLength: true,
            )
            .queryParameters['estimateContentLength'],
        'true',
      );
      expect(download.path, '/rest/download.view');
      expect(download.queryParameters['id'], 'song-1');
      expect(cover.path, '/rest/getCoverArt.view');
      expect(cover.queryParameters['id'], 'cover-1');
      expect(cover.queryParameters['size'], '500');
    });

    test('streamUrl adds timeOffset only for a positive offset', () {
      final client = createClient(
        dio: Dio(BaseOptions(baseUrl: 'https://example.com')),
      );

      final offset = client.streamUrl(
        id: 'song-1',
        format: 'opus',
        maxBitRate: 128,
        timeOffsetSeconds: 95,
      );
      expect(offset.queryParameters['timeOffset'], '95');
      expect(offset.queryParameters, isNot(contains('estimateContentLength')));
      for (final seconds in [null, 0, -3]) {
        expect(
          client
              .streamUrl(id: 'song-1', timeOffsetSeconds: seconds)
              .queryParameters,
          isNot(contains('timeOffset')),
        );
      }
    });

    test('rejects responses that exceed the byte budget', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                headers: Headers.fromMap(<String, List<String>>{
                  Headers.contentLengthHeader: <String>['2048'],
                }),
                data: ok(<String, dynamic>{
                  'album': <String, dynamic>{
                    'id': 'a1',
                    'name': 'Album',
                    'song': const <Map<String, dynamic>>[],
                  },
                }),
              ),
            );
          },
        ),
      );

      await expectLater(
        client.getAlbum('a1', maxResponseBytes: 1024),
        throwsA(isA<SubsonicResponseBudgetExceededException>()),
      );
    });

    test('disables transport retries when requested', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://example.com'));
      final client = createClient(dio: dio);
      var calls = 0;
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            calls++;
            expect(options.extra['navisDisableRetry'], isTrue);
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.connectionTimeout,
              ),
            );
          },
        ),
      );

      await expectLater(
        client.getIndexes(disableRetry: true),
        throwsA(isA<SubsonicConnectionException>()),
      );
      expect(calls, 1);
    });
  });
}

class _ThrowingAdapter implements HttpClientAdapter {
  _ThrowingAdapter(this.type, {this.status});

  final DioExceptionType type;
  final int? status;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async => throw DioException(
    requestOptions: options,
    type: type,
    response: status == null
        ? null
        : Response<Object?>(requestOptions: options, statusCode: status),
  );
}
