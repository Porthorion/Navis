import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/listenbrainz_api_client.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/player/data/listenbrainz_feedback_service.dart';

import '../../../../helpers/test_database.dart';

class _FakeListenBrainzFeedbackApiClient extends ListenBrainzApiClient {
  new({this.lookupResult});

  String? lookupResult;
  Future<void> Function()? onLookup;
  final tokens = <String>[];
  final submitted = <({String recordingMbid, int score})>[];
  int lookupCalls = 0;
  Exception? failure;
  int attempts = 0;
  Future<void> Function()? onSubmit;

  @override
  Future<String?> lookupRecordingMbid({
    required String userToken,
    required String title,
    required String artist,
    String? album,
  }) async {
    lookupCalls++;
    await onLookup?.call();
    return lookupResult;
  }

  @override
  Future<void> submitRecordingFeedback({
    required String userToken,
    String? recordingMbid,
    String? recordingMsid,
    required int score,
  }) async {
    attempts++;
    tokens.add(userToken);
    await onSubmit?.call();
    if (failure != null) throw failure!;
    submitted.add((recordingMbid: recordingMbid!, score: score));
  }
}

/// Answers every request with the JSON [body] returns for it.
class _Adapter implements HttpClientAdapter {
  new(this.body);
  final String Function(RequestOptions) body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    body(options),
    200,
    headers: {
      Headers.contentTypeHeader: ['application/json'],
    },
  );

  @override
  void close({bool force = false}) {}
}

Future<void> _insertSong(
  NavisDatabase database, {
  required String id,
  String? recordingMbid,
}) {
  return database
      .into(database.songsTable)
      .insert(
        SongsTableCompanion.insert(
          id: id,
          title: 'Song $id',
          artistName: const Value('Artist'),
          albumName: const Value('Album'),
          recordingMbid: Value(recordingMbid),
        ),
      );
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 200));

DioException _dioError(DioExceptionType type, [int? status]) {
  final request = RequestOptions();
  return DioException(
    requestOptions: request,
    type: type,
    response: status == null
        ? null
        : Response<void>(requestOptions: request, statusCode: status),
  );
}

void main() {
  group('the waiting likes', () {
    late NavisDatabase database;
    late _FakeListenBrainzFeedbackApiClient client;
    late ListenBrainzFeedbackService service;
    late bool reachable;
    late int rejected;
    String? token;
    late bool unreadable;

    setUp(() {
      database = createTestDatabase();
      addTearDown(database.close);
      client = _FakeListenBrainzFeedbackApiClient();
      reachable = false;
      rejected = 0;
      token = 'token';
      unreadable = false;
      service = ListenBrainzFeedbackService(
        onInvalidToken: () => rejected++,
        dao: database.listenBrainzFeedbackDao,
        libraryDao: database.libraryDao,
        readCredentials: () async {
          if (unreadable) throw const CredentialReadException();
          final stored = token;
          return stored == null
              ? null
              : ListenBrainzFeedbackCredentials(userToken: stored);
        },
        createClient: () => client,
        readReachable: () => reachable,
      );
      addTearDown(service.dispose);
    });

    Future<void> like(String id, {bool liked = true}) =>
        service.enqueueSongFeedback(id, liked: liked);

    /// Songs [ids], liked while offline.
    Future<void> backlog(List<String> ids) async {
      for (final id in ids) {
        await _insertSong(database, id: id, recordingMbid: id);
        await like(id);
      }
      reachable = true;
    }

    List<String> sent() => [
      for (final call in client.submitted)
        '${call.recordingMbid}:${call.score}',
    ];

    Future<List<ListenBrainzFeedbackQueueTableData>> waiting() =>
        database.select(database.listenBrainzFeedbackQueueTable).get();

    /// Holds the first request until the returned completer completes.
    (Future<void>, Completer<void>) holdFirst() {
      final entered = Completer<void>();
      final gate = Completer<void>();
      client.onSubmit = () async {
        if (entered.isCompleted) return;
        entered.complete();
        await gate.future;
      };
      return (entered.future, gate);
    }

    test('one run sends a backlog of 30', () async {
      await backlog([for (var i = 0; i < 30; i++) 's$i']);
      await service.flush();
      expect(client.submitted, hasLength(30));
      expect(await waiting(), isEmpty);
    });

    test('a like taken back before its turn is not sent', () async {
      await backlog(['a', 'b']);
      final (entered, gate) = holdFirst();
      final run = service.flush();
      await entered;
      await like('b', liked: false);
      gate.complete();
      await run;
      expect(sent(), ['a:1', 'b:0']);
    });

    test('an unlike made while the like is being sent follows it', () async {
      await backlog(['a']);
      final (entered, gate) = holdFirst();
      final run = service.flush();
      await entered;
      await like('a', liked: false);
      gate.complete();
      await run;
      expect(sent(), ['a:1', 'a:0']);
      expect(await waiting(), isEmpty);
    });

    test('a change made while the request fails is still sent', () async {
      await backlog(['a']);
      client.onSubmit = () async {
        if (client.attempts > 1) return;
        await like('a', liked: false);
        throw _dioError(DioExceptionType.badResponse, 500);
      };
      await service.flush();
      expect(sent(), ['a:0']);
      expect(await waiting(), isEmpty);
    });

    test('a waiting like is sent once its wait is over', () async {
      await backlog(['a']);
      await database
          .update(database.listenBrainzFeedbackQueueTable)
          .write(
            ListenBrainzFeedbackQueueTableCompanion(
              nextAttemptAt: Value(
                DateTime.now().add(const Duration(seconds: 2)),
              ),
            ),
          );
      await service.flush();
      expect(sent(), isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 3500));
      expect(sent(), ['a:1']);
    });

    for (final (name, failure) in <(String, Exception)>[
      ('a refused token', const ListenBrainzInvalidTokenException()),
      ('a lost connection', _dioError(DioExceptionType.connectionError)),
      ('a rate limit', _dioError(DioExceptionType.badResponse, 429)),
    ]) {
      test('$name ends the run', () async {
        await backlog(['a', 'b']);
        client.failure = failure;
        await service.flush();
        await _settle();
        expect(client.attempts, 1);
        expect(await waiting(), hasLength(2));
      });
    }

    for (final (name, failure) in <(String, Exception)>[
      ('a server error', _dioError(DioExceptionType.badResponse, 503)),
      ('a blocked request', const ListenBrainzUnavailableException(403)),
    ]) {
      test('$name ends the run without rejecting the token', () async {
        await backlog(['a', 'b']);
        client.failure = failure;
        await service.flush();
        await _settle();
        expect(client.attempts, 1);
        expect(rejected, 0);
        expect((await waiting()).map((row) => row.attempts), [1, 0]);
      });
    }

    test('after a server error the next run takes the next like', () async {
      await backlog(['a', 'b']);
      client.onSubmit = () async {
        if (client.attempts > 1) return;
        throw _dioError(DioExceptionType.badResponse, 503);
      };
      await service.flush();
      expect(sent(), isEmpty);
      await service.flush();
      expect(sent(), ['b:1']);
      expect((await waiting()).map((row) => row.songId), ['a']);
    });

    test('a like the service refuses does not stop the others', () async {
      await backlog(['a', 'b']);
      client.onSubmit = () async {
        if (client.attempts > 1) return;
        throw _dioError(DioExceptionType.badResponse, 400);
      };
      await service.flush();
      expect(sent(), ['b:1']);
      expect((await waiting()).map((row) => row.songId), ['a']);
    });

    test('a flush asked for during a run is not lost', () async {
      await backlog(['a', 'b']);
      client.onSubmit = () async {
        if (client.attempts > 1) return;
        unawaited(service.flush());
        throw _dioError(DioExceptionType.connectionError);
      };
      await service.flush();
      expect(sent(), ['b:1']);
      expect((await waiting()).map((row) => row.songId), ['a']);
    });

    test('nothing more is sent after dispose', () async {
      await backlog(['a', 'b']);
      final (entered, gate) = holdFirst();
      final run = service.flush();
      await entered;
      service.dispose();
      gate.complete();
      await run;
      expect(sent(), ['a:1']);
    });

    /// Runs [body] and returns the retry timers it armed.
    Future<List<({Duration wait, void Function() fire})>> retryTimers(
      Future<void> Function() body,
    ) async {
      final timers = <({Duration wait, void Function() fire})>[];
      await runZoned(
        body,
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            if (duration >= const Duration(seconds: 50)) {
              timers.add((wait: duration, fire: callback));
            }
            return parent.createTimer(zone, duration, callback);
          },
        ),
      );
      return timers;
    }

    Future<void> setRow(
      String id, {
      required Duration nextAttemptIn,
      int attempts = 0,
    }) =>
        (database.update(
          database.listenBrainzFeedbackQueueTable,
        )..where((t) => t.songId.equals(id))).write(
          ListenBrainzFeedbackQueueTableCompanion(
            attempts: Value(attempts),
            nextAttemptAt: Value(DateTime.now().add(nextAttemptIn)),
          ),
        );

    test('an unreadable token store is asked again in a minute', () async {
      await backlog(['a']);
      unreadable = true;
      final timers = await retryTimers(service.flush);
      expect(timers.map((t) => t.wait), [const Duration(minutes: 1)]);
      expect(sent(), isEmpty);
      unreadable = false;
      timers.single.fire();
      await _settle();
      expect(sent(), ['a:1']);
    });

    test('an unreadable token store with nothing waiting is left', () async {
      reachable = true;
      unreadable = true;
      expect(await retryTimers(service.flush), isEmpty);
    });

    test('a like made while the token store is unreadable is kept', () async {
      await _insertSong(database, id: 'a', recordingMbid: 'a');
      reachable = true;
      unreadable = true;
      final timers = await retryTimers(() async {
        await like('a');
        await _settle();
      });
      expect(await waiting(), hasLength(1));
      expect(sent(), isEmpty);
      unreadable = false;
      timers.single.fire();
      await _settle();
      expect(sent(), ['a:1']);
    });

    test('nothing is queued without a token', () async {
      await _insertSong(database, id: 'a', recordingMbid: 'a');
      token = null;
      await like('a');
      expect(await waiting(), isEmpty);
    });

    for (final (name, change, lookupResult)
        in <(String, void Function(), String?)>[
          ('a sign-out', () => token = null, 'mbid'),
          ('another token', () => token = 'other', 'mbid'),
          ('a dispose', () => service.dispose(), 'mbid'),
          ('a sign-out and no match', () => token = null, null),
        ]) {
      test('$name during the lookup sends and changes nothing', () async {
        await _insertSong(database, id: 'a');
        await like('a');
        reachable = true;
        client
          ..lookupResult = lookupResult
          ..onLookup = () async => change();
        await service.flush();
        expect(client.lookupCalls, 1);
        expect(client.attempts, 0);
        final row = (await waiting()).single;
        expect(row.attempts, 0);
        expect(row.recordingMbid, isNull);
      });
    }

    test('a late refusal of a replaced token is ignored', () async {
      await backlog(['a']);
      client.onSubmit = () async {
        if (client.attempts > 1) return;
        token = 'new';
        throw const ListenBrainzInvalidTokenException();
      };
      await service.flush();
      expect(rejected, 0);
      expect((await waiting()).single.attempts, 0);
      await service.flush();
      expect(sent(), ['a:1']);
      expect(client.tokens, ['token', 'new']);
    });

    test('a wait longer than the longest one counts as due', () async {
      await backlog(['a', 'b']);
      await setRow('a', nextAttemptIn: const Duration(days: 3));
      await setRow('b', nextAttemptIn: const Duration(minutes: 59));
      await service.flush();
      expect(sent(), ['a:1']);
    });

    test('a stranded like sets the retry time, not the next backoff', () async {
      await backlog(['a', 'b']);
      await setRow('a', nextAttemptIn: Duration.zero, attempts: 5);
      await setRow('b', nextAttemptIn: const Duration(days: 3));
      client.failure = _dioError(DioExceptionType.badResponse, 503);
      final timers = await retryTimers(service.flush);
      expect(client.attempts, 1);
      expect(timers.map((t) => t.wait), [const Duration(minutes: 1)]);
    });
  });

  test('like and unlike queue latest score and submit cached MBID', () async {
    final database = createTestDatabase();
    final client = _FakeListenBrainzFeedbackApiClient();
    addTearDown(database.close);
    await _insertSong(
      database,
      id: 'song-1',
      recordingMbid: '22222222-2222-2222-2222-222222222222',
    );
    var reachable = false;
    final service = ListenBrainzFeedbackService(
      dao: database.listenBrainzFeedbackDao,
      libraryDao: database.libraryDao,
      readCredentials: () async =>
          const ListenBrainzFeedbackCredentials(userToken: 'token'),
      createClient: () => client,
      readReachable: () => reachable,
    );

    await service.enqueueSongFeedback('song-1', liked: true);
    await service.enqueueSongFeedback('song-1', liked: false);
    reachable = true;
    await service.flush();

    expect(client.lookupCalls, 0);
    expect(client.submitted, hasLength(1));
    expect(client.submitted.single.score, 0);
    expect(
      client.submitted.single.recordingMbid,
      '22222222-2222-2222-2222-222222222222',
    );
    expect(
      await database.listenBrainzFeedbackDao.getDueFeedback(
        now: DateTime.now(),
        limit: 25,
      ),
      isEmpty,
    );
  });

  test('missing cached MBID looks up, caches, and submits feedback', () async {
    final database = createTestDatabase();
    final client = _FakeListenBrainzFeedbackApiClient(
      lookupResult: '33333333-3333-3333-3333-333333333333',
    );
    addTearDown(database.close);
    await _insertSong(database, id: 'song-2');
    var reachable = false;
    final service = ListenBrainzFeedbackService(
      dao: database.listenBrainzFeedbackDao,
      libraryDao: database.libraryDao,
      readCredentials: () async =>
          const ListenBrainzFeedbackCredentials(userToken: 'token'),
      createClient: () => client,
      readReachable: () => reachable,
    );

    await service.enqueueSongFeedback('song-2', liked: true);
    reachable = true;
    await service.flush();

    expect(client.lookupCalls, 1);
    expect(client.submitted.single.score, 1);
    expect(
      client.submitted.single.recordingMbid,
      '33333333-3333-3333-3333-333333333333',
    );
    final song = await database.libraryDao.getSongById('song-2');
    expect(song?.recordingMbid, '33333333-3333-3333-3333-333333333333');
  });

  test('a rejected token keeps the unsent like for the next token', () async {
    final database = createTestDatabase();
    final client = _FakeListenBrainzFeedbackApiClient();
    addTearDown(database.close);
    await _insertSong(
      database,
      id: 'song-4',
      recordingMbid: '44444444-4444-4444-4444-444444444444',
    );
    var allowed = true;
    var reachable = false;
    client.failure = const ListenBrainzInvalidTokenException();
    final service = ListenBrainzFeedbackService(
      dao: database.listenBrainzFeedbackDao,
      libraryDao: database.libraryDao,
      readCredentials: () async => allowed
          ? const ListenBrainzFeedbackCredentials(userToken: 'token')
          : null,
      createClient: () => client,
      readReachable: () => reachable,
      onInvalidToken: () => allowed = false,
    );

    await service.enqueueSongFeedback('song-4', liked: true);
    reachable = true;
    await service.flush();
    expect(client.submitted, isEmpty);

    // Unliked while the token is rejected: the waiting like must not be sent.
    await service.enqueueSongFeedback('song-4', liked: false);
    await pumpEventQueue();
    client.failure = null;
    allowed = true;
    await service.flush();

    expect(client.submitted.map((call) => call.score), [0]);
  });

  test('missing lookup result drops queued feedback', () async {
    final database = createTestDatabase();
    final client = _FakeListenBrainzFeedbackApiClient();
    addTearDown(database.close);
    await _insertSong(database, id: 'song-3');
    var reachable = false;
    final service = ListenBrainzFeedbackService(
      dao: database.listenBrainzFeedbackDao,
      libraryDao: database.libraryDao,
      readCredentials: () async =>
          const ListenBrainzFeedbackCredentials(userToken: 'token'),
      createClient: () => client,
      readReachable: () => reachable,
    );

    await service.enqueueSongFeedback('song-3', liked: true);
    reachable = true;
    await service.flush();

    expect(client.lookupCalls, 1);
    expect(client.submitted, isEmpty);
    expect(
      await database.listenBrainzFeedbackDao.getDueFeedback(
        now: DateTime.now(),
        limit: 25,
      ),
      isEmpty,
    );
  });

  group('a lookup through the real client', () {
    /// Likes a song without an MBID, then flushes once for each of [lookups].
    Future<(List<String>, int)> run(List<String> lookups) async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _insertSong(database, id: 'a');
      final submitted = <String>[];
      var next = 0;
      final dio = Dio(ListenBrainzApiClient.baseOptions)
        ..httpClientAdapter = _Adapter((options) {
          if (options.path != '/metadata/lookup') {
            submitted.add(options.path);
            return '{"status":"ok"}';
          }
          return lookups[next++];
        });
      addTearDown(dio.close);
      var reachable = false;
      final service = ListenBrainzFeedbackService(
        dao: database.listenBrainzFeedbackDao,
        libraryDao: database.libraryDao,
        readCredentials: () async =>
            const ListenBrainzFeedbackCredentials(userToken: 'token'),
        createClient: () => ListenBrainzApiClient(dio: dio),
        readReachable: () => reachable,
      );
      addTearDown(service.dispose);
      await service.enqueueSongFeedback('a', liked: true);
      reachable = true;
      for (var i = 0; i < lookups.length; i++) {
        await database
            .update(database.listenBrainzFeedbackQueueTable)
            .write(
              ListenBrainzFeedbackQueueTableCompanion(
                nextAttemptAt: Value(DateTime.now()),
              ),
            );
        await service.flush();
      }
      final waiting = await database
          .select(database.listenBrainzFeedbackQueueTable)
          .get();
      return (submitted, waiting.length);
    }

    test('a broken answer keeps the like for a later good one', () async {
      final (submitted, waiting) = await run([
        'null',
        '{"error":"Try later"}',
        '{"recording_mbid":"mbid"}',
      ]);
      expect(submitted, ['/feedback/recording-feedback']);
      expect(waiting, 0);
    });

    test('no match removes the like', () async {
      final (submitted, waiting) = await run(['{}']);
      expect(submitted, isEmpty);
      expect(waiting, 0);
    });
  });

  group('readListenBrainzFeedbackCredentials policy gate', () {
    const verified = IntegrationPolicy(listenBrainzVerified: true);

    test('returns the trimmed token while allowed', () async {
      final credentials = await readListenBrainzFeedbackCredentials(
        policy: verified,
        readToken: () async => '  secret-token  ',
      );
      expect(credentials?.userToken, 'secret-token');
    });

    for (final entry in <String, IntegrationPolicy>{
      'the feature switch is off': const IntegrationPolicy(
        listenBrainzVerified: true,
        disabledKeys: {'listenbrainz.feedback'},
      ),
      'the ListenBrainz service is off': const IntegrationPolicy(
        listenBrainzVerified: true,
        disabledKeys: {'listenbrainz'},
      ),
      'the master switch is off': const IntegrationPolicy(
        listenBrainzVerified: true,
        masterEnabled: false,
      ),
      'the token is not validated': const IntegrationPolicy(),
    }.entries) {
      test('never reads the token when ${entry.key}', () async {
        var tokenReads = 0;
        final credentials = await readListenBrainzFeedbackCredentials(
          policy: entry.value,
          readToken: () async {
            tokenReads++;
            return 'secret-token';
          },
        );
        expect(credentials, isNull);
        expect(tokenReads, 0);
      });
    }

    test('queues nothing while off with an unreadable store', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _insertSong(database, id: 'a');
      final service = ListenBrainzFeedbackService(
        dao: database.listenBrainzFeedbackDao,
        libraryDao: database.libraryDao,
        readCredentials: () => readListenBrainzFeedbackCredentials(
          policy: const IntegrationPolicy(
            listenBrainzVerified: true,
            disabledKeys: {'listenbrainz.feedback'},
          ),
          readToken: () async => throw const CredentialReadException(),
        ),
        createClient: _FakeListenBrainzFeedbackApiClient.new,
        readReachable: () => false,
      );
      addTearDown(service.dispose);
      await service.enqueueSongFeedback('a', liked: true);
      expect(
        await database.select(database.listenBrainzFeedbackQueueTable).get(),
        isEmpty,
      );
    });

    test('returns null without a stored token', () async {
      expect(
        await readListenBrainzFeedbackCredentials(
          policy: verified,
          readToken: () async => '  ',
        ),
        isNull,
      );
      expect(
        await readListenBrainzFeedbackCredentials(
          policy: verified,
          readToken: () async => null,
        ),
        isNull,
      );
    });
  });
}
