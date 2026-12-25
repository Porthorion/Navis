import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/data/annotation_sync_dispatcher.dart';

import '../../../../helpers/test_database.dart';

Future<int> _runOtherConnection(String path) =>
    Isolate.run(() => _dispatchFromSeparateConnection(path));

Future<int> _dispatchFromSeparateConnection(String path) async {
  final database = createTestDatabase(file: File(path));
  final dio = Dio();
  var requests = 0;
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        requests++;
        handler.resolve(
          Response<dynamic>(
            requestOptions: options,
            statusCode: 200,
            data: {
              'subsonic-response': {'status': 'ok'},
            },
          ),
        );
      },
    ),
  );
  final client = SubsonicApiClient(
    baseUrl: 'https://example.test',
    authConfig: const SubsonicAuthConfig(
      username: 'fixture',
      password: 'fixture',
      apiVersion: '1.16.1',
    ),
    dio: dio,
    enableLogging: false,
  );
  final writer = AnnotationSyncDispatcher(
    dao: database.starSyncDao,
    readClient: () => client,
    readAccountIdentity: () async => 'fixture-account',
    canConnect: () => true,
    now: () => DateTime.utc(2026, 9, 19),
  );
  try {
    await database.starSyncDao.setStarred(
      itemId: 's',
      itemType: 'song',
      liked: false,
    );
    await writer.flush();
    return requests;
  } finally {
    writer.dispose();
    dio.close(force: true);
    await database.close();
  }
}

void main() {
  late NavisDatabase db;
  late Dio dio;
  late SubsonicApiClient client;
  late AnnotationSyncDispatcher dispatcher;
  late DateTime now;
  String? account;
  final requests = <RequestOptions>[];
  Completer<void>? responseGate;
  int? errorCode;
  // What getMusicDirectory answers; one with a `code` is a failure.
  Map<String, Object?>? directory;
  setUp(() async {
    db = createTestDatabase();
    await db.libraryDao.upsertSongs([
      SongsTableCompanion.insert(id: 's', title: 'Song'),
    ]);
    now = DateTime.utc(2026, 9, 19);
    account = 'fixture-account';
    requests.clear();
    responseGate = null;
    errorCode = null;
    directory = null;
    dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          requests.add(options);
          await responseGate?.future;
          if (options.path.contains('getMusicDirectory')) {
            final code = directory!['code'];
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'subsonic-response': !directory!.containsKey('code')
                      ? {'status': 'ok', 'directory': directory}
                      : {
                          'status': 'failed',
                          'error': {'code': code, 'message': 'Fixture error'},
                        },
                },
              ),
            );
            return;
          }
          handler.resolve(
            Response<dynamic>(
              requestOptions: options,
              statusCode: 200,
              data: {
                'subsonic-response': errorCode == null
                    ? {'status': 'ok'}
                    : {
                        'status': 'failed',
                        'error': {
                          'code': errorCode,
                          'message': 'Fixture error',
                        },
                      },
              },
            ),
          );
        },
      ),
    );
    client = SubsonicApiClient(
      baseUrl: 'https://example.test',
      authConfig: const SubsonicAuthConfig(
        username: 'fixture',
        password: 'fixture',
        apiVersion: '1.16.1',
      ),
      dio: dio,
      enableLogging: false,
    );
    dispatcher = AnnotationSyncDispatcher(
      dao: db.starSyncDao,
      readClient: () => client,
      readAccountIdentity: () async => account,
      canConnect: () => true,
      now: () => now,
    );
  });
  tearDown(() async {
    dispatcher.dispose();
    dio.close(force: true);
    await db.close();
  });

  for (final failing in [false, true]) {
    test('a remap during a ${failing ? 'failing' : 'successful'} send '
        'still delivers to the new id', () async {
      await db.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: 's2', title: 'Song'),
      ]);
      await db.starSyncDao.setStarred(
        itemId: 's',
        itemType: 'song',
        liked: false,
      );
      errorCode = failing ? 0 : null;
      responseGate = Completer<void>();
      final delivery = dispatcher.flush();
      while (requests.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }

      await db.songIdentityDao.remapSongIdentity(
        oldSongId: 's',
        canonicalSongId: 's2',
        matchReason: 'test',
      );
      responseGate!.complete();
      await delivery;

      expect(requests.map((r) => r.queryParameters['id']), ['s', 's2']);
      expect(
        await db.starSyncDao.getPendingActions(),
        hasLength(failing ? 1 : 0),
      );
    });
  }

  test('remote copy ids are never sent; the cleanup owns them', () async {
    await db.starSyncDao.queueStarAction(
      itemId: 'ext-deezer-song-9',
      itemType: 'song',
      action: 'star',
    );
    await db.starSyncDao.queueStarAction(
      itemId: 's',
      itemType: 'song',
      action: 'star',
    );

    await dispatcher.flush();

    expect(requests.map((r) => r.queryParameters['id']), ['s']);
    final left = await db.starSyncDao.getPendingActions();
    expect(left.map((r) => r.itemId), ['ext-deezer-song-9']);
  });

  test('another database owner blocks dispatch and cannot be acknowledged by stale owner', () async {
    await db.starSyncDao.setStarred(itemId: 's', itemType: 'song', liked: true);
    expect(
      await db.starSyncDao.acquireDispatchLease('other-process', now),
      isTrue,
    );
    await dispatcher.flush();
    expect(requests, isEmpty);
    expect(await db.starSyncDao.getPendingActions(), hasLength(1));
    now = now.add(const Duration(minutes: 2));
    await dispatcher.flush();
    expect(requests, hasLength(1));
    expect(await db.starSyncDao.getPendingActions(), isEmpty);
    expect(await db.starSyncDao.acquireDispatchLease('new-owner', now), isTrue);
    var acknowledged = false;
    expect(
      await db.starSyncDao.withDispatchLease('other-process', now, () async {
        acknowledged = true;
      }),
      isFalse,
    );
    expect(acknowledged, isFalse);
  });

  test(
    'two isolate connections serialize annotation network writers',
    () async {
      final directory = Directory.systemTemp.createTempSync(
        'navis-annotation-lease-',
      );
      final databasePath = '${directory.path}/fixture.sqlite';
      await db.close();
      db = createTestDatabase(file: File(databasePath));
      await db.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: 's', title: 'Song'),
      ]);
      final writer = AnnotationSyncDispatcher(
        dao: db.starSyncDao,
        readClient: () => client,
        readAccountIdentity: () async => account,
        canConnect: () => true,
        now: () => now,
      );
      try {
        await db.starSyncDao.setStarred(
          itemId: 's',
          itemType: 'song',
          liked: true,
        );
        responseGate = Completer<void>();
        final delivery = writer.flush();
        while (requests.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        final otherRequests = await _runOtherConnection(databasePath);
        expect(otherRequests, 0);
        expect(requests, hasLength(1));
        responseGate!.complete();
        await delivery;
        expect(requests.map((request) => request.path), [
          '/rest/star.view',
          '/rest/unstar.view',
        ]);
        expect(await db.starSyncDao.getPendingActions(), isEmpty);
        expect(await db.libraryDao.getSongStarred('s'), isNull);
      } finally {
        writer.dispose();
        await db.close();
        db = createTestDatabase();
        directory.deleteSync(recursive: true);
      }
    },
  );

  test('concurrent toggles serialize the read and durable write', () async {
    final results = await Future.wait([
      db.starSyncDao.toggleSongStarred('s'),
      db.starSyncDao.toggleSongStarred('s'),
    ]);
    expect(results, [true, false]);
    expect(await db.libraryDao.getSongStarred('s'), isNull);
    expect((await db.starSyncDao.getPendingActions()).single.action, 'unstar');
  });

  test(
    'star and rating commit independently and deliver through one writer',
    () async {
      await db.starSyncDao.setStarred(
        itemId: 's',
        itemType: 'song',
        liked: true,
      );
      await db.starSyncDao.setRating(itemId: 's', itemType: 'song', rating: 4);
      expect(await db.starSyncDao.getPendingActions(), hasLength(2));
      expect((await db.libraryDao.getSongById('s'))?.userRating, 4);
      await Future.wait([
        dispatcher.flush(),
        dispatcher.flush(),
        dispatcher.flush(),
      ]);
      expect(requests.map((request) => request.path), [
        '/rest/star.view',
        '/rest/setRating.view',
      ]);
      expect(await db.starSyncDao.getPendingActions(), isEmpty);
    },
  );

  test('older acknowledgement cannot remove a newer opposite intent', () async {
    await db.starSyncDao.setStarred(itemId: 's', itemType: 'song', liked: true);
    responseGate = Completer<void>();
    final first = dispatcher.flush();
    while (requests.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    await db.starSyncDao.setStarred(
      itemId: 's',
      itemType: 'song',
      liked: false,
    );
    final concurrent = dispatcher.flush();
    expect(requests, hasLength(1));
    responseGate!.complete();
    await Future.wait([first, concurrent]);
    expect(requests.map((request) => request.path), [
      '/rest/star.view',
      '/rest/unstar.view',
    ]);
    expect((await db.libraryDao.getSongById('s'))?.starred, isNull);
    expect(await db.starSyncDao.getPendingActions(), isEmpty);
  });

  test('server errors retain intent and retry after durable backoff', () async {
    await db.starSyncDao.setRating(itemId: 's', itemType: 'song', rating: 5);
    errorCode = 0;
    await dispatcher.flush();
    final failed = (await db.starSyncDao.getPendingActions()).single;
    expect(failed.attemptCount, 1);
    expect(failed.notBefore?.toUtc(), now.add(const Duration(seconds: 15)));
    errorCode = null;
    await dispatcher.flush();
    expect(requests, hasLength(1));
    now = now.add(const Duration(seconds: 16));
    await dispatcher.flush();
    expect(requests, hasLength(2));
    expect(await db.starSyncDao.getPendingActions(), isEmpty);
  });

  // Answers measured on Airsonic-Advanced 11.0.0 and Airsonic 10.6.2, where
  // albums, artists, songs and folders are numbered separately and setRating
  // reads the number as a song or folder (#1598).
  for (final (name, answer) in <(String, Map<String, Object?>)>[
    (
      'the folder of another album',
      {
        'id': '4',
        'name': 'Album 11',
        'child': [
          {'id': '10', 'isDir': false, 'albumId': '2', 'title': 'Song 111'},
        ],
      },
    ),
    (
      'an artist folder',
      {
        'id': '4',
        'name': 'Artist 1',
        'child': [
          {'id': '6', 'isDir': true, 'title': 'Album 12'},
        ],
      },
    ),
    (
      'an artist folder with a loose song of the album',
      {
        'id': '4',
        'name': 'Artist 2',
        'child': [
          {'id': '9', 'isDir': true, 'title': 'Album 21'},
          {'id': '10', 'isDir': false, 'albumId': '4', 'title': 'Song 221'},
        ],
      },
    ),
    ('a song', {'id': '4', 'name': 'Song 111'}),
    ('nothing', {'code': 70}),
    ('an item it cannot open', {'code': 0}),
    ('a folder this user may not see', {'code': 50}),
  ]) {
    for (final rating in [5, 0]) {
      test('an album rating of $rating stays on the device when its number is '
          '$name on the server', () async {
        directory = answer;
        await db.libraryDao.upsertAlbums([
          AlbumsTableCompanion.insert(id: '4', name: 'Album 22'),
        ]);
        await db.starSyncDao.setRating(
          itemId: '4',
          itemType: 'album',
          rating: rating,
        );
        await dispatcher.flush();

        expect(requests.single.path, contains('getMusicDirectory'));
        expect(await db.starSyncDao.getPendingActions(), isEmpty);
        expect(
          await db.libraryDao.watchAlbumRating('4').first,
          rating == 0 ? null : rating,
        );
      });
    }
  }

  for (final (id, checked) in [
    ('4', true),
    ('al-4', false),
    ('5EaFF', false),
  ]) {
    test('the rating of album $id is sent', () async {
      directory = {
        'id': id,
        'child': {'id': '10', 'isDir': false, 'albumId': 4, 'title': 'Song'},
      };
      await db.starSyncDao.setRating(itemId: id, itemType: 'album', rating: 4);
      await dispatcher.flush();

      expect(requests, hasLength(checked ? 2 : 1));
      expect(requests.last.path, contains('setRating'));
      expect(requests.last.queryParameters['id'], id);
      expect(await db.starSyncDao.getPendingActions(), isEmpty);
    });
  }

  for (final code in [null, 30, 40, 401, 403, 408, 429, 503]) {
    test('an album rating waits when its check fails with $code', () async {
      directory = {'code': code};
      await db.starSyncDao.setRating(itemId: '4', itemType: 'album', rating: 4);
      await dispatcher.flush();
      expect(requests.single.path, contains('getMusicDirectory'));
      expect((await db.starSyncDao.getPendingActions()).single.attemptCount, 1);
    });
  }

  test('the rating of song 4 needs no check', () async {
    await db.starSyncDao.setRating(itemId: '4', itemType: 'song', rating: 4);
    await dispatcher.flush();
    expect(requests.single.path, contains('setRating'));
  });

  test(
    'reauthentication releases blocked intent without deleting it',
    () async {
      await db.starSyncDao.setStarred(
        itemId: 's',
        itemType: 'song',
        liked: true,
      );
      errorCode = 40;
      await dispatcher.flush();
      expect(
        (await db.starSyncDao.getPendingActions()).single.lastErrorType,
        'authentication',
      );
      errorCode = null;
      await dispatcher.sessionChanged();
      expect(await db.starSyncDao.getPendingActions(), isEmpty);
    },
  );

  test(
    'changed account prevents acknowledgement of the old account queue',
    () async {
      await db.starSyncDao.setStarred(
        itemId: 's',
        itemType: 'song',
        liked: true,
      );
      responseGate = Completer<void>();
      final pending = dispatcher.flush();
      while (requests.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      account = null;
      responseGate!.complete();
      await pending;
      expect(await db.starSyncDao.getPendingActions(), hasLength(1));
    },
  );
}
