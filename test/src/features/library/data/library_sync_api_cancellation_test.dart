import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/data/library_sync_engine.dart';

import '../../../../helpers/library_sync_fakes.dart';

class _Adapter implements HttpClientAdapter {
  Future<void> Function()? beforeResponse;
  Map<String, Object?> payload = {
    'status': 'ok',
    'artists': <String, Object?>{},
    'artist': {'id': 'artist', 'name': 'Artist'},
    'album': {'id': 'album', 'name': 'Album', 'songCount': 0},
    'playlist': {'id': 'playlist', 'name': 'Playlist', 'songCount': 0},
    'starred2': <String, Object?>{},
    'scanStatus': {'scanning': false},
    'searchResult3': <String, Object?>{},
    'albumList2': <String, Object?>{},
    'indexes': <String, Object?>{},
    'playlists': <String, Object?>{},
  };
  int requestCount = 0;
  bool failConnection = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestCount++;
    await beforeResponse?.call();
    if (failConnection) {
      // What a retired client does: its adapter refuses new connections.
      // `unknown` maps to a connection failure without the retry interceptor
      // replaying the request, so request counts stay exact.
      throw DioException(requestOptions: options, message: 'adapter closed');
    }
    return ResponseBody.fromString(
      jsonEncode({'subsonic-response': payload}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

SubsonicApiClient _client(_Adapter adapter, {String idKey = ''}) {
  final client = SubsonicApiClient(
    idKey: idKey,
    baseUrl: 'https://example.com',
    authConfig: const SubsonicAuthConfig(
      username: 'fixture',
      password: 'fixture',
      apiVersion: '1.16.1',
    ),
    dio: Dio()..httpClientAdapter = adapter,
    enableLogging: false,
  );
  addTearDown(client.close);
  return client;
}

void main() {
  late _Adapter adapter;
  late SubsonicLibrarySyncApi api;
  late List<CancelToken> tokens;
  late List<DioException> errors;

  setUp(() {
    adapter = _Adapter();
    tokens = [];
    errors = [];
    final dio = Dio()..httpClientAdapter = adapter;
    final client = SubsonicApiClient(
      idKey: '',
      baseUrl: 'https://example.com',
      authConfig: const SubsonicAuthConfig(
        username: 'fixture',
        password: 'fixture',
        apiVersion: '1.16.1',
      ),
      dio: dio,
      enableLogging: false,
    );
    addTearDown(client.close);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          tokens.add(options.cancelToken!);
          handler.next(options);
        },
        onError: (error, handler) {
          errors.add(error);
          handler.next(error);
        },
      ),
    );
    api = SubsonicLibrarySyncApi(() => client)..beginRun();
  });

  test(
    'sync requests use distinct tokens and release completed tokens',
    () async {
      await api.getArtists();
      await api.getArtist('artist', maxResponseBytes: 10000);
      await api.getAlbum('album', maxResponseBytes: 10000);
      await api.getPlaylist('playlist', maxResponseBytes: 10000);
      await api.getStarredContent();
      await api.getScanStatusOrNull();
      for (var offset = 0; offset < 3; offset++) {
        await api.searchSongsPage(query: '', size: 1, offset: offset);
      }
      await api.getAlbumListPage(size: 1, offset: 0);
      await api.getNewestAlbumListPage(size: 1, offset: 0);
      await api.getIndexes(
        ifModifiedSince: DateTime.utc(2026),
        disableRetry: true,
      );
      await api.getPlaylists();

      expect(tokens, hasLength(13));
      expect(Set<CancelToken>.identity()..addAll(tokens), hasLength(13));

      // A later cancellation must not reach tokens from completed requests.
      api.cancelActiveRequests();
      expect(tokens.every((token) => !token.isCancelled), isTrue);
    },
  );

  test('failed requests also release their tokens', () async {
    adapter.payload = {
      'status': 'failed',
      'error': {'code': 70, 'message': 'Fixture not found'},
    };
    await expectLater(
      api.getAlbum('missing'),
      throwsA(isA<SubsonicNotFoundException>()),
    );
    expect(await api.getScanStatusOrNull(), isNull);

    api.cancelActiveRequests();
    expect(tokens, hasLength(2));
    expect(tokens.every((token) => !token.isCancelled), isTrue);
  });

  test(
    'cancellation stops every in-flight request with the existing mapping',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      adapter.beforeResponse = () {
        if (adapter.requestCount == 2) started.complete();
        return release.future;
      };
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final first = expectLater(
        api.getArtists(),
        throwsA(isA<SubsonicConnectionException>()),
      );
      final second = expectLater(
        api.getPlaylists(),
        throwsA(isA<SubsonicConnectionException>()),
      );
      await started.future;

      api.cancelActiveRequests();
      await Future.wait([first, second]);
      expect(tokens, hasLength(2));
      expect(tokens.every((token) => token.isCancelled), isTrue);
      expect(errors, hasLength(2));
      for (final error in errors) {
        expect(error.type, DioExceptionType.cancel);
        expect(error.error, 'library sync cancelled');
      }
    },
  );

  test('requests stay cancelled until beginRun resets cancellation', () async {
    api.cancelActiveRequests();
    for (var i = 0; i < 2; i++) {
      await expectLater(
        api.getArtists(),
        throwsA(
          isA<SubsonicConnectionException>().having(
            (error) => error.message,
            'message',
            'The request was manually cancelled by the user.',
          ),
        ),
      );
    }
    expect(adapter.requestCount, 0);
    // Dio rejects pre-cancelled tokens before invoking its interceptors.
    expect(tokens, isEmpty);
    expect(errors, isEmpty);

    api.beginRun();
    expect(await api.getArtists(), isEmpty);
    expect(adapter.requestCount, 1);
    expect(tokens.single.isCancelled, isFalse);
  });

  group('live client reader (#872)', () {
    late _Adapter adapterA;
    late _Adapter adapterB;
    late SubsonicApiClient clientA;
    late SubsonicApiClient clientB;
    late SubsonicApiClient? live;
    late SubsonicLibrarySyncApi syncApi;

    setUp(() {
      adapterA = _Adapter();
      adapterB = _Adapter();
      clientA = _client(adapterA);
      clientB = _client(adapterB);
      live = clientA;
      syncApi = SubsonicLibrarySyncApi(() => live)..beginRun();
    });

    test('each request uses the client that is live when it starts', () async {
      await syncApi.getArtists();
      live = clientB;
      await syncApi.getArtists();
      expect(adapterA.requestCount, 1);
      expect(adapterB.requestCount, 1);
    });

    test('a failure after the client was swapped retries once on the new '
        'client', () async {
      adapterA.beforeResponse = () async => live = clientB;
      adapterA.failConnection = true;
      expect(await syncApi.getArtists(), isEmpty);
      expect(adapterA.requestCount, 1);
      expect(adapterB.requestCount, 1);
    });

    test('a failure with no swap is not retried', () async {
      adapterA.failConnection = true;
      await expectLater(
        syncApi.getArtists(),
        throwsA(isA<SubsonicConnectionException>()),
      );
      expect(adapterA.requestCount, 1);
      expect(adapterB.requestCount, 0);
    });

    test(
      'the retry runs once: a failing new client surfaces the error',
      () async {
        adapterA.beforeResponse = () async => live = clientB;
        adapterA.failConnection = true;
        adapterB.failConnection = true;
        await expectLater(
          syncApi.getArtists(),
          throwsA(isA<SubsonicConnectionException>()),
        );
        expect(adapterB.requestCount, 1);
      },
    );

    test('the retry never asks a client with another key', () async {
      final db = NavisDatabase(
        NativeDatabase.memory(setup: registerSearchFoldFunction),
      );
      addTearDown(db.close);
      final repository = await seedSyncSession(db);
      final other = _client(adapterB, idKey: 'bbbbbbbb');
      adapterA.beforeResponse = () async => live = other;
      adapterA.failConnection = true;
      // Back again before the answer is looked at.
      adapterB.beforeResponse = () async => live = clientA;

      final state = await serialDriftEngine(
        api: syncApi,
        database: db,
        repository: repository,
      ).syncPlaylistHeaders();

      expect(adapterB.requestCount, 0);
      expect(state.failureCategory, 'staleClient');
    });

    test('a cancelled run is not retried on the new client', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      adapterA.beforeResponse = () {
        started.complete();
        return release.future;
      };
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final pending = expectLater(
        syncApi.getArtists(),
        throwsA(isA<SubsonicConnectionException>()),
      );
      await started.future;
      live = clientB;
      syncApi.cancelActiveRequests();
      await pending;
      expect(adapterB.requestCount, 0);
    });

    test('disableRetry (the hard getIndexes probe) is never repeated on the '
        'new client', () async {
      adapterA.beforeResponse = () async => live = clientB;
      adapterA.failConnection = true;
      await expectLater(
        syncApi.getIndexes(disableRetry: true),
        throwsA(isA<SubsonicConnectionException>()),
      );
      expect(adapterA.requestCount, 1);
      expect(adapterB.requestCount, 0);
    });

    test('no live client is a transient connection failure', () async {
      live = null;
      await expectLater(
        syncApi.getArtists(),
        throwsA(isA<SubsonicConnectionException>()),
      );
    });

    test('cancel still reaches requests on a swapped-in client', () async {
      live = clientB;
      final started = Completer<void>();
      final release = Completer<void>();
      adapterB.beforeResponse = () {
        started.complete();
        return release.future;
      };
      addTearDown(() {
        if (!release.isCompleted) release.complete();
      });
      final pending = expectLater(
        syncApi.getPlaylists(),
        throwsA(isA<SubsonicConnectionException>()),
      );
      await started.future;
      syncApi.cancelActiveRequests();
      await pending;
    });
  });
}
