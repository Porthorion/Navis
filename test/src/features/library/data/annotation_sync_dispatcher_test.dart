import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/domain/server_address.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/active_server_address_provider.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/library/data/annotation_sync_dispatcher.dart';
import 'package:navis/src/features/library/presentation/star_sync_dispatch_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/only_source.dart';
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
    idKey: '',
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
    sourceFor: onlySource(() => client),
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

const _config = ServerConfigModel(
  url: 'https://example.test',
  username: 'fixture',
  password: 'fixture',
  apiVersion: '1.16.1',
);

class _Servers extends Fake implements ServerConfigRepository {
  @override
  Future<ServerConfigModel?> getActiveServer() async => _config;
}

Future<void> _until(FutureOr<bool> Function() done) async {
  for (var i = 0; i < 200 && !await done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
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
  // How many of the next requests do not reach the server.
  var unreachable = 0;
  // A bare HTTP status, as a proxy in front of the server answers.
  int? httpStatus;
  String? retryAfter;
  // What getMusicDirectory answers; one with a `code` is a failure.
  Map<String, Object?>? directory;
  setUp(() async {
    db = createTestDatabase();
    await db.libraryDao.upsertSongs([
      SongsTableCompanion.insert(
        serverId: const Value(1),
        id: 's',
        title: 'Song',
      ),
    ]);
    now = DateTime.utc(2026, 9, 19);
    account = 'fixture-account';
    requests.clear();
    responseGate = null;
    errorCode = null;
    unreachable = 0;
    httpStatus = null;
    retryAfter = null;
    directory = null;
    dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          requests.add(options);
          await responseGate?.future;
          // A song whose requests the proxy always fails.
          final bad = '${options.queryParameters['id']}'.startsWith('bad');
          final status = bad ? 502 : httpStatus;
          if (unreachable > 0 || status != null) {
            unreachable--;
            handler.reject(
              DioException(
                requestOptions: options,
                type: status == null
                    ? DioExceptionType.connectionError
                    : DioExceptionType.badResponse,
                response: status == null
                    ? null
                    : Response<dynamic>(
                        requestOptions: options,
                        statusCode: status,
                        headers: Headers.fromMap({
                          if (retryAfter != null) 'retry-after': [retryAfter!],
                        }),
                      ),
              ),
            );
            return;
          }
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
      idKey: '',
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
      sourceFor: onlySource(() => client),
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
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 's2',
          title: 'Song',
        ),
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
        SongsTableCompanion.insert(
          serverId: const Value(1),
          id: 's',
          title: 'Song',
        ),
      ]);
      final writer = AnnotationSyncDispatcher(
        dao: db.starSyncDao,
        sourceFor: onlySource(() => client),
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
          AlbumsTableCompanion.insert(
            serverId: const Value(1),
            id: '4',
            name: 'Album 22',
          ),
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

  group('the server is reachable again', () {
    Future<StarSyncQueueTableData> queued() async =>
        (await db.starSyncDao.getPendingActions()).single;

    Future<void> like() =>
        db.starSyncDao.setStarred(itemId: 's', itemType: 'song', liked: true);

    test('a like that failed for two hours is sent at once', () async {
      await like();
      unreachable = 1000;
      final end = now.add(const Duration(hours: 2));
      while (now.isBefore(end)) {
        await dispatcher.flush();
        now = (await queued()).notBefore!;
      }
      await dispatcher.flush();
      expect((await queued()).notBefore!.isAfter(now), isTrue);
      final attempts = (await queued()).attemptCount;
      expect(attempts, greaterThan(8));
      final sentWhileDown = requests.length;
      unreachable = 0;

      await dispatcher.serverReachable();

      expect(requests, hasLength(sentWhileDown + 1));
      expect(await db.starSyncDao.getPendingActions(), isEmpty);
    });

    for (final (name, code, status, after, sent) in [
      ('a generic refusal', 0, null, null, false),
      ('a forbidden item', 50, null, null, false),
      ('a missing item', 70, null, null, false),
      ('a refused password', 40, null, null, false),
      ('a server error', null, 500, null, false),
      ('a 503 with Retry-After', null, 503, '7200', false),
      ('a 502', null, 502, null, true),
      ('a 503', null, 503, null, true),
      ('a 504', null, 504, null, true),
      for (final code in [520, 521, 522, 523, 524, 530])
        ('a $code', null, code, null, true),
      ('a 522 with Retry-After', null, 522, '7200', false),
    ]) {
      test('$name ${sent ? 'is sent at once' : 'keeps its wait'}', () async {
        await like();
        errorCode = code;
        httpStatus = status;
        retryAfter = after;
        await dispatcher.flush();
        final failed = await queued();
        errorCode = null;
        httpStatus = null;

        await dispatcher.serverReachable();

        expect(requests, hasLength(sent ? 2 : 1));
        final left = await db.starSyncDao.getPendingActions();
        expect(left.map((row) => row.notBefore), [if (!sent) failed.notBefore]);
      });
    }

    test('a send that fails while it comes back is repeated', () async {
      await like();
      unreachable = 1;
      responseGate = Completer<void>();
      final delivery = dispatcher.flush();
      while (requests.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }

      final reachable = dispatcher.serverReachable();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      responseGate!.complete();
      await Future.wait([delivery, reachable]);

      expect(requests, hasLength(2));
      expect(await db.starSyncDao.getPendingActions(), isEmpty);
    });

    test('nothing happens after dispose', () async {
      await like();
      unreachable = 1;
      await dispatcher.flush();
      final failed = await queued();
      dispatcher.dispose();

      await dispatcher.serverReachable();

      expect(requests, hasLength(1));
      expect((await queued()).notBefore, failed.notBefore);
    });
  });

  group('gateway errors', () {
    var checks = 0;
    late AnnotationSyncDispatcher writer;

    setUp(() {
      checks = 0;
      writer = AnnotationSyncDispatcher(
        dao: db.starSyncDao,
        sourceFor: onlySource(() => client),
        readAccountIdentity: () async => account,
        canConnect: () => true,
        onUnreachable: () => checks++,
        now: () => now,
      );
      addTearDown(writer.dispose);
    });

    Future<void> likes(List<String> ids) async {
      for (final id in ids) {
        await db.starSyncDao.queueStarAction(
          itemId: id,
          itemType: 'song',
          action: 'star',
        );
      }
    }

    List<Object?> sent() =>
        requests.map((r) => r.queryParameters['id']).toList();

    test('rows that always fail do not hold up the others', () async {
      const ids = ['bad1', 'g1', 'bad2', 'bad3', 'g2', 'bad4', 'bad5', 'g3'];
      await likes(ids);

      await writer.flush();

      expect(sent(), ids);
      expect(checks, 1);
    });

    test('a dead proxy gets three requests a pass', () async {
      await likes([for (var i = 0; i < 10; i++) 's$i']);
      httpStatus = 502;

      await writer.flush();

      expect(requests, hasLength(3));
      expect(checks, 1);
    });

    test('an unreachable server gets one request a pass', () async {
      await likes(['s1', 's2']);
      unreachable = 100;

      await writer.flush();

      expect(requests, hasLength(1));
      expect(checks, 1);
    });
  });

  group('a clock set back', () {
    Future<StarSyncQueueTableData> queued() async =>
        (await db.starSyncDao.getPendingActions()).single;

    // Fails a like [times] in a row, each try when its wait ends.
    Future<void> failLike({int times = 1, int code = 0}) async {
      await db.starSyncDao.setStarred(
        itemId: 's',
        itemType: 'song',
        liked: true,
      );
      errorCode = code;
      for (var i = 0; i < times; i++) {
        if (i > 0) now = (await queued()).notBefore!;
        await dispatcher.flush();
      }
      errorCode = null;
      requests.clear();
    }

    for (final (name, times, code, back) in [
      ('an hour-long wait, an hour', 10, 0, const Duration(hours: 1)),
      ('an hour-long wait, a day', 10, 0, const Duration(days: 1)),
      ('a refused password, a day', 1, 40, const Duration(days: 1)),
    ]) {
      test('$name back: the like is not held longer', () async {
        await failLike(times: times, code: code);
        now = now.subtract(back);

        await dispatcher.flush();

        expect(requests, hasLength(1));
        expect(await db.starSyncDao.getPendingActions(), isEmpty);
      });
    }

    test('a restart also sends a stretched like', () async {
      await failLike();
      dispatcher.dispose();
      now = now.subtract(const Duration(days: 1));

      dispatcher = AnnotationSyncDispatcher(
        dao: db.starSyncDao,
        sourceFor: onlySource(() => client),
        readAccountIdentity: () async => account,
        canConnect: () => true,
        now: () => now,
      )..start();
      await _until(() => requests.isNotEmpty);
      await dispatcher.flush();

      expect(requests, hasLength(1));
    });

    test('the lock of a killed Navis does not hold a like for a day', () async {
      expect(await db.starSyncDao.acquireDispatchLease('killed', now), isTrue);
      now = now.subtract(const Duration(days: 1));
      await failLike();

      now = now.add(const Duration(minutes: 1));
      await dispatcher.flush();

      expect(await db.starSyncDao.getPendingActions(), isEmpty);
    });

    test('a refused password keeps its day', () async {
      await failLike(code: 40);
      now = now.add(const Duration(hours: 1));

      await dispatcher.flush();

      expect(requests, isEmpty);
      expect((await queued()).notBefore!.difference(now).inHours, 23);
    });

    test('a long Retry-After is still respected', () async {
      httpStatus = 503;
      retryAfter = HttpDate.format(now.add(const Duration(hours: 2)));
      await failLike();
      httpStatus = null;
      final waiting = (await queued()).notBefore;
      now = now.subtract(const Duration(days: 1));

      await dispatcher.flush();

      expect(requests, isEmpty);
      expect((await queued()).notBefore, waiting);
    });
  });

  group('with the app wiring', () {
    var down = false;
    late ProviderContainer app;

    Future<List<StarSyncQueueTableData>> pending() =>
        db.starSyncDao.getPendingActions();

    ServerReachabilityStatus status() =>
        app.read(serverReachabilityControllerProvider).status;

    Future<void> like() =>
        db.starSyncDao.setStarred(itemId: 's', itemType: 'song', liked: true);

    setUp(() async {
      down = false;
      app = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(db),
          sourceForProvider.overrideWithValue(onlySource(() => client)),
          serverConfigRepositoryProvider.overrideWithValue(_Servers()),
          networkTypeProvider.overrideWithValue(NetworkType.wifi),
          serverConfigStateProvider.overrideWithValue(const AsyncData(_config)),
          connectivityProvider.overrideWith((_) => const Stream.empty()),
          reachabilityQuickRetryIntervalProvider.overrideWithValue(
            const Duration(milliseconds: 20),
          ),
          pingServerProvider.overrideWithValue(
            () async => down ? throw const SocketException('down') : 'ok',
          ),
        ],
      );
      addTearDown(app.dispose);
      app.listen(starSyncDispatchControllerProvider, (_, _) {});
      await _until(() => status() == ServerReachabilityStatus.online);
    });

    test('an outage nothing else noticed ends with the like sent', () async {
      down = true;
      unreachable = 100;
      await like();
      await _until(() => status() == ServerReachabilityStatus.offline);
      expect(status(), ServerReachabilityStatus.offline);
      expect(await pending(), hasLength(1));
      down = false;
      unreachable = 0;

      await app.read(serverReachabilityControllerProvider.notifier).retryNow();

      await _until(() async => (await pending()).isEmpty);
      expect(await pending(), isEmpty);
    });

    for (final (name, status502) in [
      ('a connection error', null),
      ('a 502', 502),
    ]) {
      test('a like failing with $name on a server that answers the ping '
          'is not repeated', () async {
        unreachable = status502 == null ? 100 : 0;
        httpStatus = status502;

        await like();
        await Future<void>.delayed(const Duration(milliseconds: 300));

        expect(requests, hasLength(1));
        expect((await pending()).single.lastErrorType, 'connection');
        expect(status(), ServerReachabilityStatus.online);
      });
    }

    test('a switch of address sends what failed, once', () async {
      unreachable = 1;
      await like();
      await _until(() async => (await pending()).single.attemptCount == 1);

      app
          .read(activeServerAddressProvider.notifier)
          .use(ServerAddressRole.external);

      await _until(() async => (await pending()).isEmpty);
      expect(await pending(), isEmpty);
      expect(requests, hasLength(2));
    });

    test('a switch to an address that fails too does not loop', () async {
      unreachable = 100;
      await like();
      await _until(() async => (await pending()).single.attemptCount == 1);

      app
          .read(activeServerAddressProvider.notifier)
          .use(ServerAddressRole.external);
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(requests, hasLength(2));
    });
  });

  group('two servers', () {
    const key = 'bbbbbbbb';
    late _Server a;
    late _Server b;
    late SourceFor resolve;

    AnnotationSyncDispatcher writer({
      required SourceFor sourceFor,
      DateTime Function()? clock,
    }) {
      final writer = AnnotationSyncDispatcher(
        dao: db.starSyncDao,
        sourceFor: sourceFor,
        readAccountIdentity: () async => 'fixture-account',
        canConnect: () => true,
        now: clock ?? () => now,
      );
      addTearDown(writer.dispose);
      return writer;
    }

    Future<void> like(String id) => db.starSyncDao.queueStarAction(
      itemId: id,
      itemType: 'song',
      action: 'star',
    );

    Future<void> rate(String id, {String itemType = 'song'}) =>
        db.starSyncDao.setRating(itemId: id, itemType: itemType, rating: 4);

    Future<List<StarSyncQueueTableData>> pending() =>
        db.starSyncDao.getPendingActions();

    setUp(() {
      a = _Server();
      b = _Server(idKey: key);
      resolve = (id) =>
          sourceOf(id, api: a.client) ?? sourceOf(id, api: b.client);
    });

    test("a signed-out server's like at the head blocks nothing", () async {
      await like('x~$key');
      await like('s');

      await writer(sourceFor: (id) => sourceOf(id, api: a.client)).flush();

      expect(a.sent, ['star s']);
      final left = (await pending()).single;
      expect(left.itemId, 'x~$key');
      expect(left.attemptCount, 0);
      expect(left.notBefore, isNull);
    });

    for (final (name, failure) in [
      ('times out', 'timeout'),
      ('refuses the password', 'password'),
    ]) {
      test('a server that $name leaves the other one going', () async {
        await like('12');
        await rate('12');
        await like('12~$key');
        await rate('12~$key');
        a.failure = failure;

        await writer(sourceFor: resolve).flush();

        expect(a.sent, ['star 12']);
        expect(b.sent, ['star 12', 'setRating 12']);
        final left = await pending();
        expect(left.map((row) => row.itemId), ['12', '12']);
        expect(left.map((row) => row.attemptCount), [1, 0]);
        expect(left.last.notBefore, isNull);
      });
    }

    test('behind a blocked head only a due, deliverable row goes', () async {
      await like('x~$key');
      await like('ext-deezer-1');
      await like('later');
      await like('s');
      await (db.update(
        db.starSyncQueueTable,
      )..where((row) => row.itemId.equals('later'))).write(
        StarSyncQueueTableCompanion(
          notBefore: Value(now.add(const Duration(minutes: 1))),
        ),
      );

      await writer(sourceFor: (id) => sourceOf(id, api: a.client)).flush();

      expect(a.sent, ['star s']);
      expect((await pending()).map((row) => row.itemId), [
        'x~$key',
        'ext-deezer-1',
        'later',
      ]);
    });

    test('an album and an artist unlike send the raw id', () async {
      for (final type in ['album', 'artist']) {
        await db.starSyncDao.queueStarAction(
          itemId: '$type~$key',
          itemType: type,
          action: 'unstar',
        );
      }

      await writer(sourceFor: resolve).flush();

      expect(b.sent, ['unstar album', 'unstar artist']);
      expect(a.sent, isEmpty);
    });

    test('an album rating asks and sends the raw id', () async {
      await rate('12~$key', itemType: 'album');
      b.directory = [
        {'id': '1', 'albumId': '12'},
      ];

      await writer(sourceFor: resolve).flush();

      expect(b.sent, ['getMusicDirectory 12', 'setRating 12']);
      expect(a.sent, isEmpty);
      expect(await pending(), isEmpty);
    });

    test('an album rating passed with its full id asks the same', () async {
      await rate('12~$key', itemType: 'album');
      b.directory = [
        {'id': '1', 'albumId': '12'},
      ];

      await writer(sourceFor: (id) => b.client).flush();

      expect(b.sent, ['getMusicDirectory 12', 'setRating 12']);
      expect(await pending(), isEmpty);
    });

    test('a client replaced before the send gets the like once', () async {
      b = _Server();
      await like('s');
      var live = a.client;
      var calls = 0;

      // The second look-up is the one under the lease: the client changes
      // while the lease is renewed.
      await writer(
        sourceFor: (id) {
          calls++;
          return sourceOf(id, api: live);
        },
        clock: () {
          if (calls == 2) live = b.client;
          return now;
        },
      ).flush();
      final left = await pending();

      expect(a.sent, isEmpty);
      expect(b.sent, ['star s']);
      expect(left, isEmpty);
    });

    test('a like deleted during the lease is not sent', () async {
      await like('12');
      var calls = 0;

      await writer(
        sourceFor: (id) {
          calls++;
          return sourceOf(id, api: a.client);
        },
        clock: () {
          if (calls == 2) unawaited(db.starSyncDao.clearAll());
          return now;
        },
      ).flush();

      expect(calls, 2);
      expect(a.sent, isEmpty);
    });

    test('a wipe and another account during the lease send nothing', () async {
      b = _Server();
      await like('12');
      var live = a.client;
      var calls = 0;
      var wiped = false;

      await writer(
        sourceFor: (id) {
          calls++;
          return sourceOf(id, api: live);
        },
        clock: () {
          if (calls == 2 && !wiped) {
            wiped = true;
            // Queued ahead of the lease renewal that asked for the time.
            unawaited(db.starSyncDao.clearAll());
            live = b.client;
          }
          return now;
        },
      ).flush();

      expect(wiped, isTrue);
      expect(a.sent, isEmpty);
      expect(b.sent, isEmpty);
    });
  });
}

/// A server that records `<endpoint> <id>` of every call.
class _Server {
  new({String idKey = ''}) {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final endpoint = options.path.split('/').last.split('.').first;
            final query = options.queryParameters;
            sent.add(
              '$endpoint ${query['id'] ?? query['albumId'] ?? query['artistId']}',
            );
            if (failure == 'timeout') {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.connectionTimeout,
                ),
              );
              return;
            }
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'subsonic-response': failure == 'password'
                      ? {
                          'status': 'failed',
                          'error': {'code': 40, 'message': 'Fixture error'},
                        }
                      : {
                          'status': 'ok',
                          'directory': {'child': directory},
                        },
                },
              ),
            );
          },
        ),
      );
    client = SubsonicApiClient(
      idKey: idKey,
      readKnownIdKeys: () => {'bbbbbbbb'},
      baseUrl: 'https://example.test',
      authConfig: const SubsonicAuthConfig(
        username: 'fixture',
        password: 'fixture',
        apiVersion: '1.16.1',
      ),
      dio: dio,
      enableLogging: false,
    );
    addTearDown(() => dio.close(force: true));
  }

  late final SubsonicApiClient client;
  final sent = <String>[];
  String? failure;
  List<Map<String, Object?>> directory = const [];
}
