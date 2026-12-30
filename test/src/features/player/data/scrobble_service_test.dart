import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/api/listenbrainz_api_client.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/daos/scrobble_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/player/data/scrobble_service.dart';
import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';

import '../../../../helpers/only_source.dart';
import '../../../../helpers/test_database.dart';

class _FakeSubsonicApiClient extends SubsonicApiClient {
  new({super.idKey = ''})
    : super(
        readKnownIdKeys: () => {'bbbbbbbb'},
        baseUrl: 'https://example.com',
        authConfig: const SubsonicAuthConfig(
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
      );

  final List<({String songId, bool submission, DateTime? time})> calls =
      <({String songId, bool submission, DateTime? time})>[];
  Exception? nextError;
  Exception? pingError;
  int pings = 0;

  @override
  Future<String> ping({CancelToken? cancelToken}) async {
    pings++;
    final error = pingError;
    if (error != null) throw error;
    return '1.16.1';
  }

  Completer<void>? gate;
  Completer<void>? entered;
  Future<void> Function(int callNumber)? onCall;

  @override
  Future<void> scrobble(
    String id, {
    bool submission = false,
    DateTime? time,
    CancelToken? cancelToken,
  }) async {
    calls.add((songId: id, submission: submission, time: time));
    entered?.complete();
    await gate?.future;
    await onCall?.call(calls.length);
    final error = nextError;
    if (error != null) {
      throw error;
    }
  }
}

class _MockScrobbleDao extends Mock implements ScrobbleDao;
class _MockSecureStorage extends Mock implements FlutterSecureStorage;

/// A ListenBrainz client that accepts every listen without touching the
/// network, counting submissions in [requests].
ListenBrainzApiClient _acceptingListenBrainzClient(List<int> requests) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        requests.add(1);
        handler.resolve(
          Response<Object?>(
            requestOptions: options,
            statusCode: 200,
            data: <String, dynamic>{'status': 'ok'},
          ),
        );
      },
    ),
  );
  return ListenBrainzApiClient(dio: dio);
}

void main() {
  group('DriftScrobbleService', () {
    late NavisDatabase database;
    late _FakeSubsonicApiClient apiClient;
    late DateTime now;
    late bool scrobbleEnabled;
    late bool reachable;

    setUp(() async {
      database = createTestDatabase();
      apiClient = _FakeSubsonicApiClient();
      now = DateTime.utc(2026, 1, 1, 0, 0, 0);
      scrobbleEnabled = true;
      reachable = true;
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(id: 'song-1', title: 'Song 1'),
        SongsTableCompanion.insert(id: 'song-2', title: 'Song 2'),
      ]);
    });

    tearDown(() async {
      await database.close();
    });

    test('disposing during a flush cannot restart dispatch timers', () async {
      final timers = <Timer>[];
      final service = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => apiClient),
        readScrobbleEnabled: () => true,
        readReachable: () => true,
        now: () => now,
      );
      addTearDown(() async {
        await service.dispose();
        for (final timer in timers) {
          timer.cancel();
        }
      });
      final gate = Completer<void>();
      final entered = Completer<void>();
      apiClient
        ..gate = gate
        ..entered = entered
        ..nextError = Exception('fixture failure');
      await runZoned(
        () async {
          await service.enqueueSubmission(
            songId: 'song-1',
            sessionKey: 'in-flight',
          );
          service.start();
          final flush = service.flushDue();
          await entered.future;
          await service.dispose();
          gate.complete();
          await flush;
          expect(timers.where((timer) => timer.isActive), isEmpty);
        },
        zoneSpecification: ZoneSpecification(
          createPeriodicTimer: (self, parent, zone, duration, callback) {
            final timer = parent.createPeriodicTimer(zone, duration, callback);
            timers.add(timer);
            return timer;
          },
        ),
      );
    }, skip: !sqliteAvailable);

    for (final locked in [false, true]) {
      test(
        'disposing during timer sync cannot schedule timers (locked=$locked)',
        () async {
          final dao = _MockScrobbleDao();
          final count = Completer<int>();
          final entered = Completer<void>();
          when(dao.countEntries).thenAnswer((_) {
            entered.complete();
            return count.future;
          });
          final timers = <Timer>[];
          final service = DriftScrobbleService(
            dao: dao,
            sourceFor: onlySource(() => null),
            readScrobbleEnabled: () => true,
            readReachable: () => false,
          );
          addTearDown(() async {
            await service.dispose();
            for (final timer in timers) {
              timer.cancel();
            }
          });
          await runZoned(
            () async {
              service.start();
              await entered.future;
              await service.dispose();
              if (locked) {
                count.completeError(StateError('database is locked'));
              } else {
                count.complete(1);
              }
              await pumpEventQueue();
              expect(timers.where((timer) => timer.isActive), isEmpty);
            },
            zoneSpecification: ZoneSpecification(
              createTimer: (self, parent, zone, duration, callback) {
                final timer = parent.createTimer(zone, duration, callback);
                timers.add(timer);
                return timer;
              },
              createPeriodicTimer: (self, parent, zone, duration, callback) {
                final timer = parent.createPeriodicTimer(
                  zone,
                  duration,
                  callback,
                );
                timers.add(timer);
                return timer;
              },
            ),
          );
        },
      );
    }
    test(
      'ListenBrainz cooldown defers later events while Subsonic continues',
      () async {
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
                  headers: Headers.fromMap(
                    requests == 1
                        ? {
                            'X-RateLimit-Remaining': ['0'],
                            'X-RateLimit-Reset-In': ['60'],
                          }
                        : {},
                  ),
                ),
              );
            },
          ),
        );
        final client = ListenBrainzApiClient(dio: dio, now: () => now);
        final service = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: onlySource(() => apiClient),
          readScrobbleEnabled: () => true,
          readReachable: () => true,
          now: () => now,
          readListenBrainzCredentials: () async =>
              const ListenBrainzScrobbleCredentials(userToken: 'fixture'),
          createListenBrainzClient: () => client,
        );
        addTearDown(service.dispose);
        for (final id in ['song-1', 'song-2']) {
          await service.enqueueSubmission(
            songId: id,
            sessionKey: id,
            track: ScrobbleTrackPayload(
              songId: id,
              title: 'Fixture Track',
              artist: 'Fixture Artist',
            ),
          );
        }
        await service.flushDue();
        expect(requests, 1);
        expect(apiClient.calls, hasLength(2));
        final queued = await database.select(database.scrobbleQueueTable).get();
        expect(queued, hasLength(1));
        expect(queued.single.provider, 'listenbrainz');
        expect(queued.single.attempts, 0);
        now = now.add(const Duration(seconds: 59));
        await service.flushDue();
        expect(requests, 1);
        now = now.add(const Duration(seconds: 1));
        await service.flushDue();
        expect(requests, 2);
        expect(await database.scrobbleDao.countEntries(), 0);
      },
      skip: !sqliteAvailable,
    );

    test(
      'a ListenBrainz play answered with nothing stays queued, sent once',
      () async {
        final dio = Dio();
        addTearDown(dio.close);
        var requests = 0;
        Object? answer;
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests++;
              handler.resolve(
                Response<Object?>(
                  requestOptions: options,
                  statusCode: 200,
                  data: answer,
                ),
              );
            },
          ),
        );
        final service = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: onlySource(() => apiClient),
          readScrobbleEnabled: () => false,
          readReachable: () => true,
          now: () => now,
          readListenBrainzCredentials: () async =>
              const ListenBrainzScrobbleCredentials(userToken: 'fixture'),
          createListenBrainzClient: () => ListenBrainzApiClient(dio: dio),
        );
        addTearDown(service.dispose);
        await service.enqueueSubmission(
          songId: 'song-1',
          sessionKey: 'fixture',
          track: const ScrobbleTrackPayload(
            songId: 'song-1',
            title: 'Track',
            artist: 'Artist',
          ),
        );
        await service.flushDue();
        expect(
          await database.select(database.scrobbleQueueTable).get(),
          hasLength(1),
        );
        answer = <String, dynamic>{'status': 'ok'};
        now = now.add(const Duration(days: 1));
        await service.flushDue();
        await service.flushDue();
        expect(
          await database.select(database.scrobbleQueueTable).get(),
          isEmpty,
        );
        expect(requests, 2);
      },
      skip: !sqliteAvailable,
    );

    test(
      'unavailable ListenBrainz retains queued listens and token validity',
      () async {
        final dio = Dio();
        addTearDown(dio.close);
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) => handler.reject(
              DioException(
                requestOptions: options,
                response: Response<Object?>(
                  requestOptions: options,
                  statusCode: 404,
                ),
              ),
            ),
          ),
        );
        var invalidated = false;
        final service = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: onlySource(() => apiClient),
          readScrobbleEnabled: () => false,
          readReachable: () => true,
          now: () => now,
          readListenBrainzCredentials: () async =>
              const ListenBrainzScrobbleCredentials(userToken: 'fixture'),
          createListenBrainzClient: () => ListenBrainzApiClient(dio: dio),
          onListenBrainzInvalidToken: () => invalidated = true,
        );
        addTearDown(service.dispose);
        await service.enqueueSubmission(
          songId: 'song-1',
          sessionKey: 'fixture',
          track: const ScrobbleTrackPayload(
            songId: 'song-1',
            title: 'Track',
            artist: 'Artist',
          ),
        );
        await service.flushDue();
        final queued = await database.select(database.scrobbleQueueTable).get();
        expect(queued, hasLength(1));
        expect(queued.single.attempts, 1);
        expect(invalidated, isFalse);
      },
      skip: !sqliteAvailable,
    );

    test(
      'storage failure does not drop a ListenBrainz entry beside Subsonic',
      () async {
        final storage = _MockSecureStorage();
        when(
          () => storage.read(key: 'navis.external_scrobble.listenbrainz.token'),
        ).thenThrow(PlatformException(code: 'keystore_busy'));
        final service = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: onlySource(() => apiClient),
          readScrobbleEnabled: () => true,
          readReachable: () => true,
          now: () => now,
          readListenBrainzCredentials: () =>
              readListenBrainzScrobbleCredentials(
                policy: const IntegrationPolicy(listenBrainzVerified: true),
                readToken: () =>
                    FlutterExternalScrobbleCredentialStore(storage: storage)
                        .readListenBrainzToken(),
              ),
        );
        addTearDown(service.dispose);
        await service.enqueueSubmission(
          songId: 'song-1',
          sessionKey: 'fixture',
          track: const ScrobbleTrackPayload(
            songId: 'song-1',
            title: 'Track',
            artist: 'Artist',
          ),
        );

        await service.flushDue();

        expect(apiClient.calls, hasLength(1));
        final queued = await database.select(database.scrobbleQueueTable).get();
        expect(queued, hasLength(1));
        expect(queued.single.provider, ScrobbleProvider.listenBrainz.id);
        expect(queued.single.attempts, 1);
      },
      skip: !sqliteAvailable,
    );

    test('Subsonic delivery continues while ListenBrainz credentials are unreadable', () async {
      var credentialsReadable = true;
      final listenBrainzRequests = <int>[];
      final service = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => apiClient),
        readScrobbleEnabled: () => true,
        readReachable: () => true,
        now: () => now,
        readListenBrainzCredentials: () async {
          if (!credentialsReadable) throw const CredentialReadException();
          return const ListenBrainzScrobbleCredentials(userToken: 'fixture');
        },
        createListenBrainzClient: () =>
            _acceptingListenBrainzClient(listenBrainzRequests),
      );
      addTearDown(service.dispose);
      await service.enqueueSubmission(
        songId: 'song-1',
        sessionKey: 'fixture',
        track: const ScrobbleTrackPayload(
          songId: 'song-1',
          title: 'Track',
          artist: 'Artist',
        ),
      );

      credentialsReadable = false;
      await service.flushDue();

      expect(apiClient.calls, hasLength(1));
      final queued = await database.select(database.scrobbleQueueTable).get();
      expect(queued, hasLength(1));
      expect(queued.single.provider, ScrobbleProvider.listenBrainz.id);
      expect(queued.single.attempts, 1);

      credentialsReadable = true;
      now = now.add(const Duration(seconds: 15));
      await service.flushDue();
      expect(await database.scrobbleDao.countEntries(), 0);
      expect(listenBrainzRequests, hasLength(1));
    }, skip: !sqliteAvailable);

    test(
      'ListenBrainz entries stay queued when the token cannot be read',
      () async {
        var credentialsReadable = true;
        final listenBrainzRequests = <int>[];
        final service = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: onlySource(() => apiClient),
          readScrobbleEnabled: () => false,
          readReachable: () => true,
          now: () => now,
          readListenBrainzCredentials: () async {
            if (!credentialsReadable) throw const CredentialReadException();
            return const ListenBrainzScrobbleCredentials(userToken: 'fixture');
          },
          createListenBrainzClient: () =>
              _acceptingListenBrainzClient(listenBrainzRequests),
        );
        addTearDown(service.dispose);
        await service.enqueueSubmission(
          songId: 'song-1',
          sessionKey: 'fixture',
          track: const ScrobbleTrackPayload(
            songId: 'song-1',
            title: 'Track',
            artist: 'Artist',
          ),
        );

        credentialsReadable = false;
        await service.flushDue();

        final queued = await database.select(database.scrobbleQueueTable).get();
        expect(queued, hasLength(1));
        expect(queued.single.attempts, 1);

        credentialsReadable = true;
        now = now.add(const Duration(seconds: 15));
        await service.flushDue();
        expect(await database.scrobbleDao.countEntries(), 0);
        expect(apiClient.calls, isEmpty);
        expect(listenBrainzRequests, hasLength(1));
      },
      skip: !sqliteAvailable,
    );

    test(
      'enqueue still queues ListenBrainz while credentials are unreadable',
      () async {
        final service = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: onlySource(() => apiClient),
          readScrobbleEnabled: () => true,
          readReachable: () => true,
          now: () => now,
          readListenBrainzCredentials: () async =>
              throw const CredentialReadException(),
        );
        addTearDown(service.dispose);
        await service.enqueueSubmission(
          songId: 'song-1',
          sessionKey: 'fixture',
          track: const ScrobbleTrackPayload(
            songId: 'song-1',
            title: 'Track',
            artist: 'Artist',
          ),
        );

        final queued = await database.select(database.scrobbleQueueTable).get();
        expect(queued.map((row) => row.provider).toSet(), {
          ScrobbleProvider.subsonic.id,
          ScrobbleProvider.listenBrainz.id,
        });
      },
      skip: !sqliteAvailable,
    );

    test('flushDue delivers due events and removes them', () async {
      final service = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => apiClient),
        readScrobbleEnabled: () => scrobbleEnabled,
        readReachable: () => reachable,
        now: () => now,
      );

      await service.enqueueNowPlaying(songId: 'song-1', sessionKey: 's1');
      await service.enqueueSubmission(songId: 'song-1', sessionKey: 's1');

      await service.flushDue();

      final queued = await database.select(database.scrobbleQueueTable).get();
      expect(queued, isEmpty);
      expect(apiClient.calls.length, 2);
      expect(apiClient.calls[0].songId, 'song-1');
      expect(apiClient.calls[0].submission, isFalse);
      expect(apiClient.calls[0].time!.isAtSameMomentAs(now), isTrue);
      expect(apiClient.calls[1].songId, 'song-1');
      expect(apiClient.calls[1].submission, isTrue);
      expect(apiClient.calls[1].time!.isAtSameMomentAs(now), isTrue);
    }, skip: !sqliteAvailable);

    test(
      'flushDue reschedules failed delivery with exponential backoff',
      () async {
        final service = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: onlySource(() => apiClient),
          readScrobbleEnabled: () => scrobbleEnabled,
          readReachable: () => reachable,
          now: () => now,
        );
        apiClient.nextError = Exception('network timeout');

        await service.enqueueSubmission(songId: 'song-2', sessionKey: 's2');
        await service.flushDue();

        final queued = await database.select(database.scrobbleQueueTable).get();
        expect(queued.length, 1);
        expect(queued.single.attempts, 1);
        expect(queued.single.lastError, '_Exception');
        expect(
          queued.single.nextAttemptAt.isAtSameMomentAs(
            now.add(const Duration(seconds: 15)),
          ),
          isTrue,
        );
      },
      skip: !sqliteAvailable,
    );

    test('flushDue clears queue when scrobbling is disabled', () async {
      final service = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => apiClient),
        readScrobbleEnabled: () => scrobbleEnabled,
        readReachable: () => reachable,
        now: () => now,
      );

      await service.enqueueNowPlaying(songId: 'song-1', sessionKey: 's3');
      scrobbleEnabled = false;
      await service.flushDue();

      final queued = await database.select(database.scrobbleQueueTable).get();
      expect(queued, isEmpty);
      expect(apiClient.calls, isEmpty);
    }, skip: !sqliteAvailable);

    test(
      'flushDue keeps Subsonic events queued when API client is unavailable',
      () async {
        final service = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: onlySource(() => null),
          readScrobbleEnabled: () => true,
          readReachable: () => reachable,
          now: () => now,
        );

        await service.enqueueSubmission(songId: 'song-1', sessionKey: 's4');
        await service.flushDue();

        final queued = await database.select(database.scrobbleQueueTable).get();
        expect(queued.length, 1);
        expect(queued.single.provider, ScrobbleProvider.subsonic.id);
      },
      skip: !sqliteAvailable,
    );

    DriftScrobbleService newService([
      _FakeSubsonicApiClient? api,
      bool Function()? enabled,
    ]) => DriftScrobbleService(
      dao: database.scrobbleDao,
      sourceFor: onlySource(() => api ?? apiClient),
      readScrobbleEnabled: enabled ?? () => scrobbleEnabled,
      readReachable: () => reachable,
      now: () => now,
    );

    Future<List<ScrobbleQueueTableData>> queueRows() =>
        database.select(database.scrobbleQueueTable).get();

    test(
      'two services on one database deliver each due scrobble once',
      () async {
        final first = newService();
        final second = newService();
        await first.enqueueSubmission(songId: 'song-1', sessionKey: 'a');
        await first.enqueueSubmission(songId: 'song-2', sessionKey: 'b');
        apiClient.gate = Completer<void>();

        final flushes = [first.flushDue(), second.flushDue()];
        await pumpEventQueue();
        apiClient.gate!.complete();
        await Future.wait(flushes);

        expect(apiClient.calls.map((call) => call.songId).toList()..sort(), [
          'song-1',
          'song-2',
        ]);
        expect(await queueRows(), isEmpty);
      },
      skip: !sqliteAvailable,
    );

    test(
      'a pass longer than the claim does not let another engine re-claim a row',
      () async {
        final first = newService();
        final second = newService();
        await first.enqueueSubmission(songId: 'song-1', sessionKey: 'a');
        await first.enqueueSubmission(songId: 'song-2', sessionKey: 'b');
        final hold = Completer<void>();
        apiClient.onCall = (n) async {
          if (n == 1) now = now.add(const Duration(minutes: 3));
          if (n == 2) await hold.future;
        };

        final firstFlush = first.flushDue();
        while (apiClient.calls.length < 2) {
          await pumpEventQueue();
        }
        await second.flushDue();
        hold.complete();
        await firstFlush;

        expect(apiClient.calls.map((call) => call.songId).toList(), [
          'song-1',
          'song-2',
        ]);
      },
      skip: !sqliteAvailable,
    );

    test(
      'a delivery error keeps the row queued and unclaimed for the next pass',
      () async {
        final service = newService();
        await service.enqueueSubmission(songId: 'song-1', sessionKey: 'a');
        apiClient.nextError = Exception('offline');
        await service.flushDue();

        final row = (await queueRows()).single;
        expect(row.attempts, 1);
        expect(
          row.nextAttemptAt.isAtSameMomentAs(
            now.add(const Duration(seconds: 15)),
          ),
          isTrue,
        );

        apiClient.nextError = null;
        now = now.add(const Duration(seconds: 15));
        await service.flushDue();
        expect(apiClient.calls.length, 2);
        expect(await queueRows(), isEmpty);
      },
      skip: !sqliteAvailable,
    );

    test(
      'a skipped delivery releases its claim without touching attempts',
      () async {
        final service = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: onlySource(() => null),
          readScrobbleEnabled: () => true,
          readReachable: () => true,
          now: () => now,
        );
        await service.enqueueSubmission(songId: 'song-1', sessionKey: 'a');
        await service.flushDue();

        final row = (await queueRows()).single;
        expect(row.attempts, 0);
        expect(row.nextAttemptAt.isAtSameMomentAs(now), isTrue);
        expect(await database.scrobbleDao.getDueEntries(now), hasLength(1));
      },
      skip: !sqliteAvailable,
    );

    test('submissionsOnly never sends now-playing rows', () async {
      final service = newService();
      await service.enqueueNowPlaying(songId: 'song-1', sessionKey: 'a');
      await service.enqueueSubmission(songId: 'song-2', sessionKey: 'a');
      await service.flushDue(submissionsOnly: true);

      expect(apiClient.calls.map((call) => call.songId), ['song-2']);
      final left = (await queueRows()).single;
      expect(left.submission, isFalse);
      expect(left.attempts, 0);
    }, skip: !sqliteAvailable);

    test('shouldStop halts between rows', () async {
      final service = newService();
      await service.enqueueSubmission(songId: 'song-1', sessionKey: 'a');
      await service.enqueueSubmission(songId: 'song-2', sessionKey: 'a');
      await service.flushDue(shouldStop: () => apiClient.calls.isNotEmpty);

      expect(apiClient.calls.length, 1);
      final left = (await queueRows()).single;
      expect(left.attempts, 0);
      expect(left.nextAttemptAt.isAtSameMomentAs(now), isTrue);
    }, skip: !sqliteAvailable);

    test(
      'a stale claim becomes deliverable again after the claim window',
      () async {
        final service = newService();
        await service.enqueueSubmission(songId: 'song-1', sessionKey: 'a');
        final id = (await queueRows()).single.id;
        // A crashed claimer left the row claimed.
        await database.scrobbleDao.tryClaim(
          id,
          now,
          now.add(DriftScrobbleService.claimDuration),
        );

        await service.flushDue();
        expect(apiClient.calls, isEmpty);

        now = now.add(DriftScrobbleService.claimDuration);
        await service.flushDue();
        expect(apiClient.calls.length, 1);
        expect(await queueRows(), isEmpty);
      },
      skip: !sqliteAvailable,
    );

    test('enqueueSubmission records Subsonic and ListenBrainz providers independently', () async {
      final service = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => apiClient),
        readScrobbleEnabled: () => scrobbleEnabled,
        readListenBrainzCredentials: () async =>
            const ListenBrainzScrobbleCredentials(
              userToken: 'listenbrainz-token',
            ),
        readReachable: () => reachable,
        now: () => now,
      );

      await service.enqueueSubmission(
        songId: 'song-1',
        sessionKey: 's5',
        track: const ScrobbleTrackPayload(
          songId: 'song-1',
          title: 'Song 1',
          artist: 'Artist',
        ),
      );

      final queued = await database.select(database.scrobbleQueueTable).get();
      expect(queued.map((row) => row.provider).toSet(), {
        ScrobbleProvider.subsonic.id,
        ScrobbleProvider.listenBrainz.id,
      });
      expect(
        queued.where((row) => row.provider != ScrobbleProvider.subsonic.id),
        everyElement(
          isA<ScrobbleQueueTableData>()
              .having((row) => row.trackTitle, 'trackTitle', 'Song 1')
              .having((row) => row.artistName, 'artistName', 'Artist'),
        ),
      );
    }, skip: !sqliteAvailable);

    test(
      'flushDue drops queued Last.fm events from older app versions',
      () async {
        final service = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: onlySource(() => apiClient),
          readScrobbleEnabled: () => scrobbleEnabled,
          readReachable: () => reachable,
          now: () => now,
        );
        await database.scrobbleDao.enqueue(
          provider: ScrobbleProvider.lastFm.id,
          songId: 'song-1',
          sessionKey: 'legacy',
          submission: true,
          trackTitle: 'Song 1',
          artistName: 'Artist',
          createdAt: now,
          nextAttemptAt: now,
          expiresAt: now.add(const Duration(days: 2)),
        );

        await service.flushDue();

        final queued = await database.select(database.scrobbleQueueTable).get();
        expect(queued, isEmpty);
        expect(apiClient.calls, isEmpty);
      },
      skip: !sqliteAvailable,
    );

    test(
      'a play made offline is sent however long the offline spell',
      () async {
        final service = newService();
        reachable = false;
        await service.enqueueNowPlaying(songId: 'song-1', sessionKey: 'a');
        await service.enqueueSubmission(songId: 'song-1', sessionKey: 'a');
        // A row queued by an earlier version carries the old 7-day expiry.
        await database.scrobbleDao.enqueue(
          songId: 'song-2',
          provider: 'subsonic',
          submission: true,
          sessionKey: 'old',
          createdAt: now,
          nextAttemptAt: now,
          expiresAt: now.add(const Duration(days: 7)),
        );
        now = now.add(const Duration(days: 30));
        reachable = true;
        // A failed attempt does not drop it either.
        apiClient.nextError = Exception('offline');
        await service.flushDue();
        expect(await queueRows(), hasLength(2));
        apiClient.nextError = null;
        apiClient.calls.clear();
        now = now.add(const Duration(minutes: 1));
        await service.flushDue();

        expect(apiClient.calls.map((call) => (call.songId, call.submission)), [
          ('song-1', true),
          ('song-2', true),
        ]);
        expect(await queueRows(), isEmpty);
      },
      skip: !sqliteAvailable,
    );

    /// A ListenBrainz client that rejects every token but `new`, counting the
    /// accepted requests in [accepted] and the rejected ones in [rejected].
    ListenBrainzApiClient tokenCheckingClient(
      List<Object?> accepted,
      List<Object?> rejected, {
      void Function()? onReject,
    }) {
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              if (options.headers.toString().contains('new')) {
                accepted.add(options.data);
                handler.resolve(
                  Response<Object?>(
                    requestOptions: options,
                    statusCode: 200,
                    data: <String, dynamic>{'status': 'ok'},
                  ),
                );
              } else {
                rejected.add(options.data);
                onReject?.call();
                handler.reject(
                  DioException.badResponse(
                    statusCode: 401,
                    requestOptions: options,
                    response: Response<void>(
                      requestOptions: options,
                      statusCode: 401,
                    ),
                  ),
                );
              }
            },
          ),
        );
      return ListenBrainzApiClient(dio: dio);
    }

    Future<void> enqueueListen(
      DriftScrobbleService service,
      String sessionKey,
    ) => service.enqueueSubmission(
      songId: 'song-1',
      sessionKey: sessionKey,
      track: const ScrobbleTrackPayload(
        songId: 'song-1',
        title: 'Song 1',
        artist: 'Artist',
      ),
    );

    Future<int> waitingListens() async => (await queueRows())
        .where((row) => row.provider == ScrobbleProvider.listenBrainz.id)
        .length;

    for (final policyTurnsOff in [true, false]) {
      test('a rejected token keeps the waiting listens '
          '(policy turns off: $policyTurnsOff)', () async {
        var token = 'old';
        var allowed = true;
        final accepted = <Object?>[];
        final rejected = <Object?>[];
        final client = tokenCheckingClient(accepted, rejected);
        final service = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: onlySource(() => apiClient),
          readScrobbleEnabled: () => scrobbleEnabled,
          readListenBrainzCredentials: () async => allowed
              ? ListenBrainzScrobbleCredentials(userToken: token)
              : null,
          createListenBrainzClient: () => client,
          onListenBrainzInvalidToken: () {
            if (policyTurnsOff) allowed = false;
          },
          readReachable: () => reachable,
          now: () => now,
        );
        addTearDown(service.dispose);
        reachable = false;
        for (var i = 0; i < 5; i++) {
          await enqueueListen(service, 's$i');
        }
        reachable = true;
        await service.flushDue();
        expect(rejected, hasLength(1), reason: 'stops for the pass');
        expect(await waitingListens(), 5);
        expect(apiClient.calls, hasLength(5), reason: 'Subsonic goes on');
        // With no other provider either, the listens still wait.
        scrobbleEnabled = false;
        await service.flushDue();
        expect(await waitingListens(), 5);

        token = 'new';
        allowed = true;
        await service.flushDue();
        expect((accepted.length, await waitingListens()), (5, 0));
      }, skip: !sqliteAvailable);
    }

    Future<List<ScrobbleQueueTableData>> listenBrainzRows() async => [
      for (final row in await queueRows())
        if (row.provider == ScrobbleProvider.listenBrainz.id) row,
    ];

    for (final (name, after) in <(String, String? Function())>[
      ('replaced', () => 'new'),
      ('removed', () => null),
      ('unreadable', () => throw const CredentialReadException()),
      // A disposed provider can no longer read.
      ('out of reach', () => throw StateError('disposed')),
    ]) {
      test(
        'a late refusal of a token now $name switches nothing off',
        () async {
          String? Function() stored = () => 'old';
          var switchedOff = 0;
          final accepted = <Object?>[];
          final client = tokenCheckingClient(
            accepted,
            [],
            onReject: () => stored = () {
              // The reader that is out of reach fails once.
              if (name == 'out of reach') stored = () => 'new';
              return after();
            },
          );
          final service = DriftScrobbleService(
            dao: database.scrobbleDao,
            sourceFor: onlySource(() => apiClient),
            readScrobbleEnabled: () => scrobbleEnabled,
            readListenBrainzCredentials: () async {
              final token = stored();
              return token == null
                  ? null
                  : ListenBrainzScrobbleCredentials(userToken: token);
            },
            createListenBrainzClient: () => client,
            onListenBrainzInvalidToken: () => switchedOff++,
            readReachable: () => reachable,
            now: () => now,
          );
          addTearDown(service.dispose);
          reachable = false;
          await enqueueListen(service, 'a');
          await enqueueListen(service, 'b');
          reachable = true;
          await service.flushDue();

          expect(switchedOff, 0);
          final first = (await listenBrainzRows()).first;
          expect((first.sessionKey, first.attempts), ('a', 0));

          stored = () => 'new';
          now = now.add(const Duration(minutes: 1));
          await service.flushDue();
          expect((accepted.length, await waitingListens()), (2, 0));
        },
        skip: !sqliteAvailable,
      );
    }

    test(
      'a refusal of the stored token switches ListenBrainz off once',
      () async {
        var switchedOff = 0;
        final service = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: onlySource(() => apiClient),
          readScrobbleEnabled: () => scrobbleEnabled,
          readListenBrainzCredentials: () async =>
              const ListenBrainzScrobbleCredentials(userToken: 'old'),
          createListenBrainzClient: () => tokenCheckingClient([], []),
          onListenBrainzInvalidToken: () => switchedOff++,
          readReachable: () => reachable,
          now: () => now,
        );
        addTearDown(service.dispose);
        reachable = false;
        await enqueueListen(service, 'a');
        await enqueueListen(service, 'b');
        reachable = true;
        await service.flushDue();

        expect(switchedOff, 1);
        expect((await listenBrainzRows()).map((row) => row.attempts), [0, 0]);
      },
      skip: !sqliteAvailable,
    );

    test('a now-playing row outlives a replaced token', () async {
      var token = 'old';
      final accepted = <Object?>[];
      final client = tokenCheckingClient(
        accepted,
        [],
        onReject: () => token = 'new',
      );
      final service = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => apiClient),
        readScrobbleEnabled: () => false,
        readListenBrainzCredentials: () async =>
            ListenBrainzScrobbleCredentials(userToken: token),
        createListenBrainzClient: () => client,
        readReachable: () => reachable,
        now: () => now,
      );
      addTearDown(service.dispose);
      reachable = false;
      await service.enqueueNowPlaying(
        songId: 'song-1',
        sessionKey: 'a',
        track: const ScrobbleTrackPayload(
          songId: 'song-1',
          title: 'Song 1',
          artist: 'Artist',
        ),
      );
      reachable = true;
      await service.flushDue();
      expect(await listenBrainzRows(), hasLength(1));

      await service.flushDue();
      expect((accepted.length, await waitingListens()), (1, 0));
    }, skip: !sqliteAvailable);

    test('held ListenBrainz plays do not starve the server', () async {
      for (var i = 0; i < 61; i++) {
        await database.scrobbleDao.enqueue(
          songId: 'song-1',
          provider: i < 60 ? 'listenbrainz' : 'subsonic',
          submission: true,
          sessionKey: '$i',
          createdAt: now,
          nextAttemptAt: now.add(Duration(seconds: i < 60 ? 0 : 1)),
          expiresAt: now,
        );
      }
      now = now.add(const Duration(minutes: 1));
      final service = newService();
      addTearDown(service.dispose);
      await service.flushDue();

      expect(apiClient.calls, hasLength(1));
      expect(await queueRows(), hasLength(60));
    }, skip: !sqliteAvailable);

    /// Flushes every 30 minutes for [days]; returns the days passed when the
    /// queue emptied, or null when rows are still waiting.
    Future<int?> flushFor(DriftScrobbleService service, int days) async {
      final start = now;
      while (now.difference(start).inDays < days) {
        await service.flushDue();
        if ((await queueRows()).isEmpty) return now.difference(start).inDays;
        now = now.add(const Duration(minutes: 30));
      }
      return null;
    }

    for (final refusal in <Exception>[
      const SubsonicNotFoundException(message: 'gone'),
      const SubsonicForbiddenException(message: 'no'),
      const SubsonicGenericException(code: 0, message: 'no'),
    ]) {
      test('a play the server always refuses ends after a week ($refusal '
          '${refusal.runtimeType})', () async {
        final service = newService();
        addTearDown(service.dispose);
        apiClient.nextError = refusal;
        await service.enqueueSubmission(songId: 'song-1', sessionKey: 'a');

        expect(await flushFor(service, 30), 7);
        expect(apiClient.calls.length, lessThan(400));
      }, skip: !sqliteAvailable);
    }

    test(
      'a proxy that answers 404 for a stopped server ends no play',
      () async {
        final service = newService();
        addTearDown(service.dispose);
        const gone = SubsonicNotFoundException(message: 'no such route');
        apiClient
          ..nextError = gone
          ..pingError = gone;
        for (var i = 0; i < 3; i++) {
          await service.enqueueSubmission(songId: 'song-1', sessionKey: '$i');
        }
        await service.flushDue();
        expect(apiClient.calls, hasLength(1), reason: 'stops for the pass');
        now = now.add(const Duration(minutes: 30));

        expect(await flushFor(service, 14), isNull);
        expect(await queueRows(), hasLength(3));
      },
      skip: !sqliteAvailable,
    );

    test('a rejected password is tried once a pass', () async {
      final service = newService();
      addTearDown(service.dispose);
      apiClient.nextError = const SubsonicAuthException(message: 'wrong');
      for (var i = 0; i < 3; i++) {
        await service.enqueueSubmission(songId: 'song-1', sessionKey: '$i');
      }
      await service.flushDue();

      expect(apiClient.calls, hasLength(1));
      expect(await queueRows(), hasLength(3));
    }, skip: !sqliteAvailable);

    test('a listen ListenBrainz always refuses ends after a week', () async {
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) => handler.reject(
              DioException.badResponse(
                statusCode: 400,
                requestOptions: options,
                response: Response<void>(
                  requestOptions: options,
                  statusCode: 400,
                ),
              ),
            ),
          ),
        );
      final service = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => apiClient),
        readScrobbleEnabled: () => false,
        readListenBrainzCredentials: () async =>
            const ListenBrainzScrobbleCredentials(userToken: 'new'),
        createListenBrainzClient: () => ListenBrainzApiClient(dio: dio),
        readReachable: () => true,
        now: () => now,
      );
      addTearDown(service.dispose);
      await enqueueListen(service, 'a');

      expect(await flushFor(service, 30), 7);
    }, skip: !sqliteAvailable);

    for (final failure in <Exception>[
      const SubsonicConnectionException('unreachable'),
      const SubsonicAuthException(message: 'wrong password'),
      const SubsonicGenericException(code: 503, message: 'busy'),
      const SubsonicGenericException(code: 429, message: 'slow down'),
      const SubsonicGenericException(message: 'no valid status'),
    ]) {
      test('a play is never dropped by $failure', () async {
        final service = newService();
        addTearDown(service.dispose);
        apiClient.nextError = failure;
        await service.enqueueSubmission(songId: 'song-1', sessionKey: 'a');

        expect(await flushFor(service, 14), isNull);
      }, skip: !sqliteAvailable);
    }

    test('one refusal after a long time offline drops nothing', () async {
      final service = newService();
      addTearDown(service.dispose);
      await service.enqueueSubmission(songId: 'song-1', sessionKey: 'a');
      await database.scrobbleDao.reschedule(
        id: (await queueRows()).single.id,
        attempts: 500,
        nextAttemptAt: now,
      );
      now = now.add(const Duration(days: 40));
      apiClient.nextError = const SubsonicNotFoundException(message: 'gone');
      await service.flushDue();

      expect(await queueRows(), hasLength(1));
    }, skip: !sqliteAvailable);

    test('the retry delay stays at its cap after many attempts', () async {
      final service = newService();
      addTearDown(service.dispose);
      await service.enqueueSubmission(songId: 'song-1', sessionKey: 'a');
      await database.scrobbleDao.reschedule(
        id: (await queueRows()).single.id,
        attempts: 70,
        nextAttemptAt: now,
      );
      apiClient.nextError = Exception('offline');
      await service.flushDue();

      expect(
        (await queueRows()).single.nextAttemptAt.difference(now),
        const Duration(minutes: 30),
      );
    }, skip: !sqliteAvailable);

    test('an unreachable server is tried once a pass and does not hold back '
        'ListenBrainz', () async {
      for (var i = 0; i < 61; i++) {
        await database.scrobbleDao.enqueue(
          songId: 'song-1',
          provider: i < 60 ? 'subsonic' : 'listenbrainz',
          submission: true,
          sessionKey: '$i',
          trackTitle: 'Song 1',
          artistName: 'Artist',
          createdAt: now,
          nextAttemptAt: now.add(Duration(seconds: i < 60 ? 0 : 1)),
          expiresAt: now,
        );
      }
      now = now.add(const Duration(minutes: 1));
      final accepted = <Object?>[];
      final client = tokenCheckingClient(accepted, []);
      apiClient.nextError = const SubsonicConnectionException('unreachable');
      final service = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => apiClient),
        readScrobbleEnabled: () => true,
        readListenBrainzCredentials: () async =>
            const ListenBrainzScrobbleCredentials(userToken: 'new'),
        createListenBrainzClient: () => client,
        readReachable: () => true,
        now: () => now,
      );
      addTearDown(service.dispose);
      await service.flushDue();

      expect((apiClient.calls.length, accepted.length), (1, 1));
      expect(await queueRows(), hasLength(60));
    }, skip: !sqliteAvailable);

    test('an unreachable ListenBrainz is tried once a pass', () async {
      var requests = 0;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests++;
              handler.reject(
                DioException.connectionTimeout(
                  timeout: const Duration(seconds: 10),
                  requestOptions: options,
                ),
              );
            },
          ),
        );
      final service = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => apiClient),
        readScrobbleEnabled: () => true,
        readListenBrainzCredentials: () async =>
            const ListenBrainzScrobbleCredentials(userToken: 'new'),
        createListenBrainzClient: () => ListenBrainzApiClient(dio: dio),
        readReachable: () => reachable,
        now: () => now,
      );
      addTearDown(service.dispose);
      reachable = false;
      await enqueueListen(service, 'a');
      await enqueueListen(service, 'b');
      final listens = (await queueRows())
          .where((row) => row.provider == 'listenbrainz')
          .length;
      expect(listens, greaterThan(1));
      reachable = true;
      now = now.add(const Duration(minutes: 1));
      await service.flushDue();

      expect(requests, 1);
      expect(
        (await queueRows()).where((row) => row.provider == 'listenbrainz'),
        hasLength(listens),
      );
    }, skip: !sqliteAvailable);

    test('turning server scrobbling off drops the waiting server plays, also '
        'with ListenBrainz on', () async {
      final service = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => apiClient),
        readScrobbleEnabled: () => scrobbleEnabled,
        readListenBrainzCredentials: () async =>
            const ListenBrainzScrobbleCredentials(userToken: 'new'),
        readReachable: () => reachable,
        now: () => now,
      );
      addTearDown(service.dispose);
      reachable = false;
      await enqueueListen(service, 'a');
      scrobbleEnabled = false;
      await service.flushDue();

      expect((await queueRows()).map((row) => row.provider), ['listenbrainz']);
    }, skip: !sqliteAvailable);
  });

  group('two servers', () {
    const key = 'bbbbbbbb';
    final now = DateTime.utc(2026, 1, 1);
    late NavisDatabase database;
    late _FakeSubsonicApiClient a;
    late _FakeSubsonicApiClient b;

    setUp(() {
      database = createTestDatabase();
      a = _FakeSubsonicApiClient();
      b = _FakeSubsonicApiClient(idKey: key);
    });
    tearDown(() => database.close());

    SubsonicApiClient? both(String id) =>
        sourceOf(id, api: a) ?? sourceOf(id, api: b);

    DriftScrobbleService serviceFor(SourceFor sourceFor) =>
        DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: sourceFor,
          readScrobbleEnabled: () => true,
          readReachable: () => true,
          now: () => now,
        );

    /// A due play; the higher [age] in minutes, the earlier in the queue.
    Future<void> play(
      String songId, {
      int age = 1,
      String provider = 'subsonic',
    }) async {
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(id: songId, title: songId),
      ]);
      final at = now.subtract(Duration(minutes: age));
      await database.scrobbleDao.enqueue(
        songId: songId,
        provider: provider,
        submission: true,
        sessionKey: '$songId-$age',
        createdAt: at,
        nextAttemptAt: at,
        expiresAt: now.add(const Duration(days: 1)),
      );
    }

    Future<List<ScrobbleQueueTableData>> rows() =>
        database.select(database.scrobbleQueueTable).get();

    test('60 plays without a source do not hold back the next one', () async {
      for (var i = 0; i < 60; i++) {
        await play('x$i~$key', age: 5);
      }
      await play('12');
      final before = await rows();

      await serviceFor((id) => sourceOf(id, api: a)).flushDue();

      expect(a.calls.map((call) => call.songId), ['12']);
      expect(await rows(), before.where((row) => row.songId != '12').toList());
    });

    test('a ListenBrainz listen needs no server source', () async {
      await play('x~$key', provider: 'listenbrainz');
      final service = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: (_) => null,
        readScrobbleEnabled: () => true,
        readReachable: () => true,
        readListenBrainzCredentials: () async =>
            const ListenBrainzScrobbleCredentials(userToken: 't'),
        now: () => now,
      );

      final due = await service.dueEntries();

      expect(due.map((row) => row.songId), ['x~$key']);
    });

    test('a server that times out leaves the other one going', () async {
      await play('1', age: 4);
      await play('2', age: 3);
      await play('1~$key', age: 2);
      await play('2~$key');
      a.nextError = const SubsonicConnectionException('timeout');

      await serviceFor(both).flushDue();

      expect(a.calls.map((call) => call.songId), ['1']);
      expect(b.calls.map((call) => call.songId), ['1~$key', '2~$key']);
      expect((await rows()).map((row) => row.songId), ['1', '2']);
    });

    test(
      'a long queue of a dead server does not hold back the other',
      () async {
        for (var i = 0; i < 60; i++) {
          await play('$i', age: 5);
        }
        await play('12~$key');
        a.nextError = const SubsonicConnectionException('timeout');

        await serviceFor(both).flushDue();

        expect(a.calls, hasLength(1));
        expect(b.calls.map((call) => call.songId), ['12~$key']);
      },
    );

    test('a pass takes 50 plays of one server', () async {
      for (var i = 0; i < 60; i++) {
        await play('$i');
      }

      await serviceFor(both).flushDue();

      expect(a.calls, hasLength(50));
      expect(await rows(), hasLength(10));
    });

    test('each server is pinged once, and a dead one stops alone', () async {
      await play('1', age: 6);
      await play('2', age: 5);
      await play('1~$key', age: 4);
      await play('2~$key', age: 3);
      a
        ..nextError = const SubsonicApiException(code: 404, message: 'gone')
        ..pingError = const SubsonicConnectionException('down');
      b.nextError = const SubsonicApiException(code: 404, message: 'gone');

      await serviceFor(both).flushDue();

      expect(a.calls.map((call) => call.songId), ['1']);
      expect(b.calls.map((call) => call.songId), ['1~$key', '2~$key']);
      expect([a.pings, b.pings], [1, 1]);
      expect(
        (await rows()).map(
          (row) => row.lastError?.startsWith('refused:') ?? false,
        ),
        [false, false, true, true],
      );
    });

    test('a wipe and another account during a pass send nothing', () async {
      await play('1', age: 2);
      await play('2');
      var live = a;
      a.onCall = (_) async {
        await database.scrobbleDao.clearAll();
        live = b;
      };

      await serviceFor((id) => sourceOf(id, api: live)).flushDue();

      expect(a.calls, hasLength(1));
      expect(b.calls, isEmpty);
    });
  });

  group('readListenBrainzScrobbleCredentials policy gate', () {
    const verified = IntegrationPolicy(listenBrainzVerified: true);

    test('returns the trimmed token while allowed', () async {
      final credentials = await readListenBrainzScrobbleCredentials(
        policy: verified,
        readToken: () async => '  secret-token  ',
      );
      expect(credentials?.userToken, 'secret-token');
    });

    for (final entry in <String, IntegrationPolicy>{
      'the feature switch is off': const IntegrationPolicy(
        listenBrainzVerified: true,
        disabledKeys: {'listenbrainz.scrobbling'},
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
        final credentials = await readListenBrainzScrobbleCredentials(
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

    test('returns null without a stored token', () async {
      expect(
        await readListenBrainzScrobbleCredentials(
          policy: verified,
          readToken: () async => '  ',
        ),
        isNull,
      );
      expect(
        await readListenBrainzScrobbleCredentials(
          policy: verified,
          readToken: () async => null,
        ),
        isNull,
      );
    });

    test('read failures propagate as unavailable', () async {
      await expectLater(
        readListenBrainzScrobbleCredentials(
          policy: verified,
          readToken: () async => throw const CredentialReadException(),
        ),
        throwsA(isA<CredentialReadException>()),
      );
    });
  });
}
