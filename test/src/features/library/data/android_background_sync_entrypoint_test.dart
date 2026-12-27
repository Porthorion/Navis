import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart' show Value;
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/library/domain/sync_run_contract.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/library/data/android_background_sync.dart';
import 'package:navis/src/features/library/data/android_background_sync_entrypoint.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/player/data/scrobble_service.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:navis/src/utils/credential_redaction.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart' show OpenMode, sqlite3;

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/only_source.dart';
import '../../../../helpers/test_database.dart';

class _WorkerCredentialStore implements SecureCredentialStore {
  new({required this.failRead, this.password});

  final bool failRead;
  final String? password;
  int clearCalls = 0;

  @override
  Future<String?> readPassword({String idKey = ''}) async {
    if (failRead) throw const CredentialReadException();
    return password;
  }

  @override
  Future<void> savePassword(String password, {String idKey = ''}) async {}

  @override
  Future<void> clearPassword({String idKey = ''}) async => clearCalls++;
}

class _TempPathProvider extends PathProviderPlatform {
  new({required this.support, required this.documents});

  final Directory support;
  final Directory documents;

  @override
  Future<String?> getApplicationSupportPath() async => support.path;

  @override
  Future<String?> getApplicationDocumentsPath() async => documents.path;
}

class _CountingApi extends SubsonicApiClient {
  new()
    : super(
        idKey: '',
        baseUrl: 'https://example.com',
        authConfig: const SubsonicAuthConfig(
          username: 'a',
          password: 'b',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
        readKnownIdKeys: () => {'bbbbbbbb'},
      );

  final sent = <String>[];
  void Function(String id)? onSend;

  @override
  Future<void> scrobble(
    String id, {
    bool submission = false,
    DateTime? time,
    CancelToken? cancelToken,
  }) async {
    sent.add(id);
    onSend?.call(id);
  }
}

class _HookedApi extends _CountingApi {
  new(this._inner, this.hook);
  final _CountingApi _inner;
  final Future<void> Function(String id) hook;

  @override
  Future<void> scrobble(
    String id, {
    bool submission = false,
    DateTime? time,
    CancelToken? cancelToken,
  }) async {
    await _inner.scrobble(id, submission: submission, time: time);
    await hook(id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.navis.app/background_sync');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    messenger.setMockMethodCallHandler(channel, (_) async => false);
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  for (final failRead in [false, true]) {
    test('worker handles credential read failure: $failRead', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      final server = (await database.serverDao.getActiveServer())!;
      final credentials = _WorkerCredentialStore(failRead: failRead);
      final result = await runAndroidBackgroundSyncForTesting(
        database: database,
        credentials: credentials,
        profileKey: '00000000000000000000000000000000',
      );

      final expectedCategory = failRead
          ? 'transientFailure'
          : 'credentialUnavailable';
      expect(result['category'], expectedCategory);
      expect(result['retry'], failRead);
      expect(credentials.clearCalls, 0);
      expect(
        (await database.serverDao.getRetainedServer())?.isAuthenticated,
        failRead,
      );
      expect(
        (await database.librarySyncDao.getOrCreateState(server.id))
            .androidWorkerResult,
        expectedCategory,
      );
    }, skip: !sqliteAvailable);
  }

  for (final legacy in [false, true]) {
    test('a worker fenced out mid-pass reports leaseHeld or stoppedBySystem '
        'without a retry (legacy auth: $legacy)', () async {
      const connectivityChannel = MethodChannel(
        'dev.fluttercommunity.plus/connectivity',
      );
      messenger
        ..setMockMethodCallHandler(connectivityChannel, (_) async => ['wifi'])
        ..setMockStreamHandler(
          const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        )
        ..setMockMethodCallHandler(
          const MethodChannel('com.navis.app/network_cost'),
          (_) async => false,
        );
      addTearDown(() {
        messenger
          ..setMockMethodCallHandler(connectivityChannel, null)
          ..setMockStreamHandler(
            const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
            null,
          )
          ..setMockMethodCallHandler(
            const MethodChannel('com.navis.app/network_cost'),
            null,
          );
      });

      // The test binding answers every HttpClient request with a 400.
      final httpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = httpOverrides);

      final requests = <String>[];
      final queries = <Map<String, String>>[];
      final heldRequestArrived = Completer<void>();
      final answerHeldRequest = Completer<void>();
      final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => httpServer.close(force: true));
      httpServer.listen((request) async {
        requests.add(request.uri.path);
        queries.add(request.uri.queryParameters);
        // The scan observation precedes the lease; hold the first run request.
        if (!heldRequestArrived.isCompleted &&
            !request.uri.path.contains('getScanStatus')) {
          heldRequestArrived.complete();
          await answerHeldRequest.future;
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'subsonic-response': {
              'status': 'ok',
              'version': '1.16.1',
              'indexes': {'lastModified': 1767225600000},
              'albumList2': <String, Object?>{},
              'starred2': <String, Object?>{},
              'playlists': <String, Object?>{},
              'scanStatus': {'scanning': false, 'count': 0},
            },
          }),
        );
        await request.response.close();
      });

      final database = createTestDatabase();
      addTearDown(database.close);
      Future<Map<String, Object?>>? workerRun;
      addTearDown(() async {
        if (!answerHeldRequest.isCompleted) answerHeldRequest.complete();
        await workerRun;
      });
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'http://127.0.0.1:${httpServer.port}',
          username: 'fixture',
          apiVersion: '1.16.1',
          useLegacyAuth: Value(legacy),
          isAuthenticated: const Value(true),
          lastSynced: Value(DateTime.now().subtract(const Duration(days: 1))),
        ),
      );
      final server = (await database.serverDao.getActiveServer())!;
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id),
          currentGeneration: const Value(1),
          initialCatalogUsableAt: Value(DateTime.now()),
          androidBackgroundSyncEnabled: const Value(true),
        ),
      );

      workerRun = runAndroidBackgroundSyncForTesting(
        database: database,
        credentials: _WorkerCredentialStore(failRead: false, password: 'pw'),
        profileKey: AndroidBackgroundSyncScheduler.profileKeyFor(
          ServerConfigModel(
            url: server.url,
            username: server.username,
            password: 'pw',
            apiVersion: server.apiVersion,
          ),
        ),
      );
      await heldRequestArrived.future.timeout(const Duration(seconds: 20));
      // The worker reads the persisted flag: legacy sends `p=enc:`, token `t`.
      expect(
        queries.every(
          (q) => legacy
              ? (q['p'] ?? '').startsWith('enc:') && !q.containsKey('t')
              : q.containsKey('t') && !q.containsKey('p'),
        ),
        isTrue,
        reason: '$queries',
      );
      final workerLease = await database.librarySyncDao.getExecutionLease(
        server.id,
      );
      expect(workerLease?.ownerKind, 'androidWorker');

      expect(
        await database.librarySyncDao.acquireExecutionLease(
          serverId: server.id,
          ownerToken: 'foreground-owner',
          ownerKind: 'foreground',
          now: DateTime.now(),
          ttl: const Duration(minutes: 10),
        ),
        isTrue,
      );
      answerHeldRequest.complete();
      final result = await workerRun.timeout(const Duration(seconds: 30));

      expect(result['category'], anyOf('leaseHeld', 'stoppedBySystem'));
      expect(result['retry'], isFalse);
      expect(
        (await database.librarySyncDao.getOrCreateState(server.id))
            .androidWorkerResult,
        result['category'],
      );
      expect(
        (await database.librarySyncDao.getExecutionLease(server.id))
            ?.ownerToken,
        'foreground-owner',
      );
      expect(
        await (database.select(
          database.librarySyncWorkTable,
        )..where((work) => work.status.equals('running'))).get(),
        isEmpty,
      );
      // The worker's own request is recorded with the worker origin.
      final origins =
          await (database.select(database.librarySyncRunRequestTable)
                ..where((row) => row.targetKind.equals(0)))
              .map((row) => row.origin)
              .get();
      expect(origins, isNotEmpty);
      expect(origins, everyElement(SyncRunOrigin.androidWorker.index));
    }, skip: !sqliteAvailable);
  }

  group('worker result category for a scan deferral', () {
    test(
      'the worker does nothing while nothing was committed since an erase',
      () async {
        final database = createTestDatabase();
        addTearDown(database.close);
        await database.serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            url: 'https://example.test',
            username: 'fixture',
            apiVersion: '1.16.1',
            isAuthenticated: const Value(true),
            lastSynced: Value(DateTime.now().subtract(const Duration(days: 1))),
          ),
        );
        final server = (await database.serverDao.getActiveServer())!;
        await database.librarySyncDao.writeState(
          LibrarySyncStateTableCompanion(
            serverId: Value(server.id),
            currentGeneration: const Value(3),
            initialCatalogUsableAt: Value(DateTime.now()),
            androidBackgroundSyncEnabled: const Value(true),
          ),
        );
        await database.libraryDao.clearLibraryData();

        final result = await runAndroidBackgroundSyncForTesting(
          database: database,
          credentials: _WorkerCredentialStore(failRead: false, password: 'pw'),
          profileKey: AndroidBackgroundSyncScheduler.profileKeyFor(
            ServerConfigModel(
              url: server.url,
              username: server.username,
              password: 'pw',
              apiVersion: server.apiVersion,
            ),
          ),
        );
        expect(result['category'], 'noWorkDue');
      },
      skip: !sqliteAvailable,
    );

    test('a worker checks again under its lease for an erase', () async {
      const connectivityChannel = MethodChannel(
        'dev.fluttercommunity.plus/connectivity',
      );
      const statusChannel = EventChannel(
        'dev.fluttercommunity.plus/connectivity_status',
      );
      const costChannel = MethodChannel('com.navis.app/network_cost');
      messenger
        ..setMockMethodCallHandler(connectivityChannel, (_) async => ['wifi'])
        ..setMockStreamHandler(
          statusChannel,
          MockStreamHandler.inline(onListen: (_, _) {}),
        )
        ..setMockMethodCallHandler(costChannel, (_) async => false);
      addTearDown(() {
        messenger
          ..setMockMethodCallHandler(connectivityChannel, null)
          ..setMockStreamHandler(statusChannel, null)
          ..setMockMethodCallHandler(costChannel, null);
      });
      // The test binding answers every HttpClient request with a 400.
      final httpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = httpOverrides);

      final database = createTestDatabase();
      addTearDown(database.close);
      final requests = <String>[];
      final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => httpServer.close(force: true));
      httpServer.listen((request) async {
        // Erased after the worker's early check, before it takes the lease.
        if (requests.isEmpty) {
          requests.add(request.uri.pathSegments.last);
          await database.libraryDao.clearLibraryData(renewalEpoch: 1004);
        } else {
          requests.add(request.uri.pathSegments.last);
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'subsonic-response': {
              'status': 'ok',
              'version': '1.16.1',
              'indexes': {'lastModified': 1767225600000},
              'scanStatus': {'scanning': false, 'count': 0},
            },
          }),
        );
        await request.response.close();
      });
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'http://127.0.0.1:${httpServer.port}',
          username: 'fixture',
          apiVersion: '1.16.1',
          isAuthenticated: const Value(true),
          lastSynced: Value(DateTime.now().subtract(const Duration(days: 1))),
        ),
      );
      final server = (await database.serverDao.getActiveServer())!;
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id),
          currentGeneration: const Value(1),
          initialCatalogUsableAt: Value(DateTime.now()),
          androidBackgroundSyncEnabled: const Value(true),
        ),
      );

      final result = await runAndroidBackgroundSyncForTesting(
        database: database,
        credentials: _WorkerCredentialStore(failRead: false, password: 'pw'),
        profileKey: AndroidBackgroundSyncScheduler.profileKeyFor(
          ServerConfigModel(
            url: server.url,
            username: server.username,
            password: 'pw',
            apiVersion: server.apiVersion,
          ),
        ),
      );

      expect(requests, isNotEmpty);
      expect(requests, everyElement('getScanStatus.view'));
      expect(result['category'], 'noWorkDue');
      expect(result['retry'], isFalse);
      expect(
        await database.librarySyncDao.getExecutionLease(server.id),
        isNull,
      );
      final state = await database.librarySyncDao.getOrCreateState(server.id);
      expect(state.currentGeneration, 1);
      expect(state.androidWorkerResult, 'noWorkDue');
      expect(await database.select(database.albumsTable).get(), isEmpty);
      final runs = await database.librarySyncDao.getRecentSyncRunHistory(
        server.id,
      );
      expect(runs.map((run) => run.outcome), [SyncRunOutcomeKind.skipped]);
    }, skip: !sqliteAvailable);

    test('a scanChanged deferral is reported as such', () {
      final state = LibrarySyncState(
        status: LibrarySyncStatus.deferred,
        stage: LibrarySyncStage.completed,
        scanDeferred: true,
      );
      expect(
        backgroundSyncCategoryFor(state, hasActivePlayback: false),
        'deferredScanChanged',
      );
    });
  });

  test('entrypoint body runs in the credential-redacting zone with the '
      'redacting uncaught-error handler', () async {
    final previousOnError = PlatformDispatcher.instance.onError;
    addTearDown(() => PlatformDispatcher.instance.onError = previousOnError);
    final lines = <String>[];
    // The channel's "ready" call is made by the entrypoint body, so a print
    // from its handler lands in the body's zone.
    messenger.setMockMethodCallHandler(channel, (call) async {
      // ignore: avoid_print, the zone's print is what is under test
      if (call.method == 'ready') print('GET /rest/stream?id=7&t=TOKEN&s=SALT');
      return null;
    });
    final entry = runZoned(
      navisBackgroundSyncEntrypoint,
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) => lines.add(line),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    const codec = StandardMethodCodec();
    final stopped = Completer<void>();
    await messenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(const MethodCall('shutdown')),
      (_) => stopped.complete(),
    );
    await stopped.future;
    await entry;
    channel.setMethodCallHandler(null);

    expect(lines, ['GET /rest/stream?id=7&t=REDACTED&s=REDACTED']);
    expect(PlatformDispatcher.instance.onError, reportUncaughtErrorRedacted);
  });

  test('entrypoint supplies the cached native playback reader to sync', () {
    final source = File(
      'lib/src/features/library/data/android_background_sync_entrypoint.dart',
    ).readAsStringSync();
    expect(
      source,
      contains('readHasActivePlayback: () => tracker.hasActivePlayback'),
    );
    expect(source, isNot(contains('readHasActivePlayback: () => false')));
  });

  for (final initiallyActive in [false, true]) {
    test('worker playback cache refreshes from $initiallyActive', () {
      fakeAsync((clock) {
        var active = initiallyActive;
        var reads = 0;
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'isPlaybackActive');
          reads++;
          return active;
        });
        BackgroundSyncPolicyTracker? created;
        unawaited(
          BackgroundSyncPolicyTracker.create(
            readConnectivity: () async => [ConnectivityResult.wifi],
            connectivityChanges: const Stream.empty(),
            readNativeMetered: () async => false,
            backgroundSyncUnmeteredOnly: true,
          ).then((value) => created = value),
        );
        clock.flushMicrotasks();
        final tracker = created!;
        bool admitted() => librarySyncWorkAllowed(
          kind: LibrarySyncPlanKind.deltaReconcile,
          workClass: 'catalog',
          request: const LibrarySyncRequest.automatic(),
          policy: tracker.current,
          isForeground: false,
          hasActivePlayback: tracker.hasActivePlayback,
          isBackgroundExecutor: true,
        );

        expect(tracker.hasActivePlayback, initiallyActive);
        expect(admitted(), !initiallyActive);
        active = !initiallyActive;
        expect(tracker.hasActivePlayback, initiallyActive);
        clock.elapse(const Duration(seconds: 2));
        clock.flushMicrotasks();
        expect(tracker.hasActivePlayback, active);
        expect(admitted(), !active);

        unawaited(tracker.dispose());
        clock.flushMicrotasks();
        final readsAtDisposal = reads;
        clock.elapse(const Duration(seconds: 2));
        clock.flushMicrotasks();
        expect(reads, readsAtDisposal);
        expect(clock.periodicTimerCount, 0);
      });
    });
  }

  test(
    'unavailable native playback probe conservatively defers work',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: 'unavailable');
      });
      final tracker = await BackgroundSyncPolicyTracker.create(
        readConnectivity: () async => [ConnectivityResult.wifi],
        connectivityChanges: const Stream.empty(),
        readNativeMetered: () async => false,
        backgroundSyncUnmeteredOnly: true,
        refreshInterval: const Duration(days: 1),
      );
      addTearDown(tracker.dispose);
      expect(tracker.hasActivePlayback, isTrue);
      messenger.setMockMethodCallHandler(channel, (_) async => false);
      await tracker.refresh();
      expect(tracker.hasActivePlayback, isFalse);
      messenger.setMockMethodCallHandler(channel, null);
      await tracker.refresh();
      expect(tracker.hasActivePlayback, isTrue);
    },
  );
  for (final entry in <int, Duration>{
    -1: const Duration(hours: 24),
    0: const Duration(hours: 24),
    1: const Duration(seconds: 50),
    10: const Duration(seconds: 570),
    40: const Duration(seconds: 2280),
    60: const Duration(seconds: 3480),
  }.entries) {
    test('shared staleness for ${entry.key} minutes', () {
      expect(syncStaleAfterForInterval(entry.key), entry.value);
    });
  }

  test(
    'worker defers setup even after an unready catalog was published',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      final server = (await database.serverDao.getActiveServer())!;
      final config = ServerConfigModel(
        id: server.id,
        url: server.url,
        username: server.username,
        password: 'fixture',
        apiVersion: server.apiVersion,
      );
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id),
          currentGeneration: const Value(1),
        ),
      );
      expect(
        await deferAndroidBackgroundSyncForSetup(
          database: database,
          config: config,
          startedAt: DateTime.now(),
        ),
        isTrue,
      );
      final deferred = await database.librarySyncDao.getOrCreateState(
        server.id,
      );
      expect(deferred.androidWorkerResult, 'deferredSetup');
      expect(deferred.androidWorkerCompletedAt, isNotNull);
      expect(deferred.nextAutomaticCheckAt, isNull);
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id),
          initialCatalogUsableAt: Value(DateTime.now()),
        ),
      );
      expect(
        await deferAndroidBackgroundSyncForSetup(
          database: database,
          config: config,
          startedAt: DateTime.now(),
        ),
        isFalse,
      );
    },
    skip: !sqliteAvailable,
  );

  test(
    'worker defers on a pending schema upgrade and writes no status row',
    () async {
      final support = await Directory.systemTemp.createTemp('navis-support');
      final documents = await Directory.systemTemp.createTemp('navis-docs');
      addTearDown(() async {
        await support.delete(recursive: true);
        await documents.delete(recursive: true);
      });
      // A real database file one schema version behind the app: the gate must
      // defer before anything opens or writes it.
      final file = File('${support.path}/navis.sqlite.sqlite');
      final database = createTestDatabase(file: file);
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      await database.close();
      const olderVersion = NavisDatabase.currentSchemaVersion - 1;
      final downgrade = sqlite3.open(file.path);
      downgrade.execute('PRAGMA user_version = $olderVersion');
      downgrade.close();

      final previousProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TempPathProvider(
        support: support,
        documents: documents,
      );
      addTearDown(() => PathProviderPlatform.instance = previousProvider);

      // Drive the real retained entrypoint, not the databaseOverride seam, so
      // the schema gate itself runs.
      final entry = navisBackgroundSyncEntrypoint();
      await Future<void>.delayed(Duration.zero);
      const codec = StandardMethodCodec();
      final response = Completer<Object?>();
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(
          const MethodCall('runAutomaticBackgroundSync', <String, Object?>{
            'profileKey': '00000000000000000000000000000000',
            'workId': 'a1b2c3',
            'attemptCount': 0,
          }),
        ),
        (data) => response.complete(codec.decodeEnvelope(data!)),
      );
      final result = (await response.future)! as Map<Object?, Object?>;
      final stopped = Completer<void>();
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(const MethodCall('shutdown')),
        (_) => stopped.complete(),
      );
      await stopped.future;
      await entry;
      channel.setMethodCallHandler(null);

      expect(result['category'], 'deferredUpgrade');
      final after = sqlite3.open(file.path, mode: OpenMode.readOnly);
      addTearDown(after.close);
      expect(after.userVersion, olderVersion);
      final statusRows = after.select(
        'SELECT COUNT(*) AS c FROM library_sync_state '
        'WHERE android_worker_result IS NOT NULL',
      );
      expect(statusRows.first['c'], 0);
    },
    skip: !sqliteAvailable,
  );

  test(
    'worker defers while a damage marker is present and writes no status row',
    () async {
      final support = await Directory.systemTemp.createTemp('navis-support');
      final documents = await Directory.systemTemp.createTemp('navis-docs');
      addTearDown(() async {
        await support.delete(recursive: true);
        await documents.delete(recursive: true);
      });
      // A real database file one schema version behind the app: the gate must
      // defer before anything opens or writes it.
      final file = File('${support.path}/navis.sqlite.sqlite');
      final database = createTestDatabase(file: file);
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      await database.close();
      File('${file.path}.damage').writeAsStringSync('{}');

      final previousProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TempPathProvider(
        support: support,
        documents: documents,
      );
      addTearDown(() => PathProviderPlatform.instance = previousProvider);

      // Drive the real retained entrypoint, not the databaseOverride seam, so
      // the schema gate itself runs.
      final entry = navisBackgroundSyncEntrypoint();
      await Future<void>.delayed(Duration.zero);
      const codec = StandardMethodCodec();
      final response = Completer<Object?>();
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(
          const MethodCall('runAutomaticBackgroundSync', <String, Object?>{
            'profileKey': '00000000000000000000000000000000',
            'workId': 'a1b2c3',
            'attemptCount': 0,
          }),
        ),
        (data) => response.complete(codec.decodeEnvelope(data!)),
      );
      final result = (await response.future)! as Map<Object?, Object?>;
      final stopped = Completer<void>();
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(const MethodCall('shutdown')),
        (_) => stopped.complete(),
      );
      await stopped.future;
      await entry;
      channel.setMethodCallHandler(null);

      expect(result['category'], 'deferredUpgrade');
      final after = sqlite3.open(file.path, mode: OpenMode.readOnly);
      addTearDown(after.close);
      expect(after.userVersion, NavisDatabase.currentSchemaVersion);
      final statusRows = after.select(
        'SELECT COUNT(*) AS c FROM library_sync_state '
        'WHERE android_worker_result IS NOT NULL',
      );
      expect(statusRows.first['c'], 0);
    },
    skip: !sqliteAvailable,
  );

  test(
    'the real worker entrypoint waits past the app 5 s busy bound for the lock',
    () async {
      final support = await Directory.systemTemp.createTemp('navis-support');
      final documents = await Directory.systemTemp.createTemp('navis-docs');
      addTearDown(() async {
        await support.delete(recursive: true);
        await documents.delete(recursive: true);
      });
      final file = File('${support.path}/navis.sqlite.sqlite');
      final seed = createTestDatabase(file: file);
      await seed.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      await seed.close();
      final previousProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _TempPathProvider(
        support: support,
        documents: documents,
      );
      addTearDown(() => PathProviderPlatform.instance = previousProvider);

      // Another connection holds the writer lock past the app's 5 s bound.
      // The worker's status row write must wait it out on its own 30 s
      // connection; removing that wiring from `_run` makes it throw at 5 s.
      final raw = sqlite3.open(file.path);
      addTearDown(raw.close);
      raw.execute('BEGIN IMMEDIATE');
      unawaited(
        Future<void>.delayed(
          const Duration(seconds: 6),
          () => raw.execute('ROLLBACK'),
        ),
      );

      final entry = navisBackgroundSyncEntrypoint();
      await Future<void>.delayed(Duration.zero);
      const codec = StandardMethodCodec();
      final response = Completer<Object?>();
      final stopwatch = Stopwatch()..start();
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(
          const MethodCall('runAutomaticBackgroundSync', <String, Object?>{
            'profileKey': '00000000000000000000000000000000',
            'workId': 'a1b2c3',
            'attemptCount': 0,
          }),
        ),
        (data) => response.complete(codec.decodeEnvelope(data!)),
      );
      final result = (await response.future)! as Map<Object?, Object?>;
      stopwatch.stop();
      final stopped = Completer<void>();
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(const MethodCall('shutdown')),
        (_) => stopped.complete(),
      );
      await stopped.future;
      await entry;
      channel.setMethodCallHandler(null);

      expect(result['category'], isNotNull);
      expect(stopwatch.elapsed, greaterThan(const Duration(seconds: 5)));
      final after = sqlite3.open(file.path, mode: OpenMode.readOnly);
      addTearDown(after.close);
      expect(
        after
            .select(
              'SELECT COUNT(*) AS c FROM library_sync_state '
              'WHERE android_worker_result IS NOT NULL',
            )
            .first['c'],
        1,
      );
    },
    timeout: const Timeout(Duration(seconds: 60)),
    skip: !sqliteAvailable,
  );

  group('worker result category', () {
    LibrarySyncState failed(String? category) => LibrarySyncState(
      status: LibrarySyncStatus.failed,
      stage: LibrarySyncStage.completed,
      failureCategory: category,
    );

    test('a silent lock timeout asks WorkManager to retry', () {
      expect(
        backgroundSyncCategoryFor(
          failed('databaseBusy'),
          hasActivePlayback: false,
        ),
        'transientFailure',
      );
    });

    test('a failure past the quick retries stays permanent', () {
      // The coordinator reports category 'sync' once the cap is reached.
      expect(
        backgroundSyncCategoryFor(failed('sync'), hasActivePlayback: false),
        'permanentFailure',
      );
    });
  });

  test(
    'background policy tracker refreshes metering during a worker pass',
    () async {
      final changes = StreamController<List<ConnectivityResult>>();
      addTearDown(changes.close);
      var connectivity = <ConnectivityResult>[ConnectivityResult.wifi];
      var metered = false;
      final tracker = await BackgroundSyncPolicyTracker.create(
        readConnectivity: () async => connectivity,
        connectivityChanges: changes.stream,
        readNativeMetered: () async => metered,
        backgroundSyncUnmeteredOnly: true,
        refreshInterval: const Duration(days: 1),
      );
      addTearDown(tracker.dispose);

      expect(tracker.current.allowsBackgroundSync, isTrue);

      connectivity = <ConnectivityResult>[ConnectivityResult.mobile];
      metered = true;
      await tracker.refresh();

      expect(tracker.current.networkType.name, 'cellular');
      expect(tracker.current.allowsBackgroundSync, isFalse);
    },
  );

  test('background policy tracker reacts to connectivity changes', () async {
    final changes = StreamController<List<ConnectivityResult>>();
    addTearDown(changes.close);
    var connectivity = <ConnectivityResult>[ConnectivityResult.wifi];
    final tracker = await BackgroundSyncPolicyTracker.create(
      readConnectivity: () async => connectivity,
      connectivityChanges: changes.stream,
      readNativeMetered: () async => false,
      backgroundSyncUnmeteredOnly: true,
      refreshInterval: const Duration(days: 1),
    );
    addTearDown(tracker.dispose);

    connectivity = <ConnectivityResult>[ConnectivityResult.none];
    changes.add(connectivity);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(tracker.current.networkType.name, 'offline');
    expect(tracker.current.allowsBackgroundSync, isFalse);
  });

  test(
    'the tracker reads the app engine probe and fails safe to alive',
    () async {
      var alive = false;
      var broken = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'isAppEngineAlive') return false;
        if (broken) throw PlatformException(code: 'x');
        return alive;
      });
      final tracker = await BackgroundSyncPolicyTracker.create(
        readConnectivity: () async => [ConnectivityResult.wifi],
        connectivityChanges: const Stream.empty(),
        readNativeMetered: () async => false,
        backgroundSyncUnmeteredOnly: true,
        refreshInterval: const Duration(days: 1),
      );
      addTearDown(tracker.dispose);
      expect(tracker.appEngineAlive, isFalse);
      alive = true;
      await tracker.refresh();
      expect(tracker.appEngineAlive, isTrue);
      alive = false;
      broken = true;
      await tracker.refresh();
      expect(tracker.appEngineAlive, isTrue);
    },
  );

  for (final (syncFails, ownKey) in [
    (false, ''),
    (true, ''),
    (false, 'aaaaaaaa'),
  ]) {
    test('queued scrobbles are delivered after a background sync only when '
        'it succeeded (sync fails: $syncFails, key: "$ownKey")', () async {
      const connectivityChannel = MethodChannel(
        'dev.fluttercommunity.plus/connectivity',
      );
      messenger
        ..setMockMethodCallHandler(connectivityChannel, (_) async => ['wifi'])
        ..setMockStreamHandler(
          const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        )
        ..setMockMethodCallHandler(
          const MethodChannel('com.navis.app/network_cost'),
          (_) async => false,
        );
      addTearDown(() {
        messenger
          ..setMockMethodCallHandler(connectivityChannel, null)
          ..setMockStreamHandler(
            const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
            null,
          )
          ..setMockMethodCallHandler(
            const MethodChannel('com.navis.app/network_cost'),
            null,
          );
      });
      final httpOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = httpOverrides);

      final scrobbleRequests = <String>[];
      final otherRequests = <String>[];
      final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => httpServer.close(force: true));
      httpServer.listen((request) async {
        if (request.uri.path.contains('scrobble')) {
          scrobbleRequests.add(request.uri.queryParameters['id'] ?? '');
        } else if (request.uri.path.contains('getLyricsBySongId') ||
            request.uri.path.contains('stream') ||
            request.uri.path.contains('download')) {
          otherRequests.add(request.uri.path.split('/').last);
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'subsonic-response': {
              'status': 'ok',
              'version': '1.16.1',
              'indexes': {'lastModified': 1767225600000},
              'albumList2': <String, Object?>{},
              'starred2': <String, Object?>{},
              'playlists': <String, Object?>{},
              'scanStatus': {
                'scanning': false,
                'count': 0,
                'lastScan': '2026-01-02T00:00:00.000Z',
              },
            },
          }),
        );
        await request.response.close();
      });
      final port = httpServer.port;
      if (syncFails) await httpServer.close(force: true);

      final database = createTestDatabase();
      addTearDown(database.close);
      // Direct: saveServer adds the unkeyed profile only.
      await database
          .into(database.serverConfigTable)
          .insert(
            ServerConfigTableCompanion.insert(
              url: 'http://127.0.0.1:$port',
              username: 'fixture',
              apiVersion: '1.16.1',
              idKey: Value(ownKey),
              isAuthenticated: const Value(true),
              lastSynced: Value(
                DateTime.now().subtract(const Duration(days: 1)),
              ),
            ),
          );
      // The id as the library stores it; the server knows it as `song-1`.
      final ownSong = ownKey.isEmpty ? 'song-1' : 'song-1~$ownKey';
      final server = (await database.serverDao.getActiveServer())!;
      await serveReconciledScan(database, server.id, const []);
      await database.librarySyncDao.writeState(
        LibrarySyncStateTableCompanion(
          serverId: Value(server.id),
          currentGeneration: const Value(1),
          initialCatalogUsableAt: Value(DateTime.now()),
          androidBackgroundSyncEnabled: const Value(true),
        ),
      );
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: ownSong,
          title: 'Song 1',
          serverId: Value(server.id),
        ),
      ]);
      // A downloaded song missing lyrics (backfill work) and a queued
      // download (which the worker must never start). LRCLIB is off so the
      // backfill only talks to the fixture server.
      await database
          .update(database.appSettingsTable)
          .write(const AppSettingsTableCompanion(useLrclib: Value(false)));
      await database.cacheDao.upsertCachedTrack(
        CachedTracksTableCompanion.insert(
          songId: ownSong,
          filePath: '/nonexistent/song-1.mp3',
          fileSize: 1,
          format: 'mp3',
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
          lastAccessedAt: DateTime.now(),
        ),
      );
      await database.downloadQueueDao.enqueue(
        DownloadQueueTableCompanion.insert(
          songId: const Value('queued-song'),
          status: DownloadStatus.queued,
          addedAt: DateTime.now(),
        ),
      );
      final past = DateTime.now().subtract(const Duration(minutes: 1));
      // A removed profile still has a play and a like waiting.
      const removedSong = 'x~bbbbbbbb';
      final removed = await database
          .into(database.serverConfigTable)
          .insert(
            ServerConfigTableCompanion.insert(
              url: 'https://removed.test',
              username: 'gone',
              apiVersion: '1.16.1',
              idKey: const Value('bbbbbbbb'),
              removedAt: Value(past),
            ),
          );
      await database.libraryDao.upsertSongs([
        SongsTableCompanion.insert(
          id: removedSong,
          title: 'Removed',
          serverId: Value(removed),
        ),
      ]);
      for (final songId in [ownSong, removedSong]) {
        await database.scrobbleDao.enqueue(
          songId: songId,
          provider: 'subsonic',
          submission: true,
          sessionKey: songId,
          createdAt: past,
          nextAttemptAt: past,
          expiresAt: DateTime.now().add(const Duration(days: 1)),
        );
      }
      await database.starSyncDao.queueStarAction(
        itemId: removedSong,
        itemType: 'song',
        action: 'star',
      );

      final result = await runAndroidBackgroundSyncForTesting(
        database: database,
        credentials: _WorkerCredentialStore(failRead: false, password: 'pw'),
        profileKey: AndroidBackgroundSyncScheduler.profileKeyFor(
          ServerConfigModel(
            url: server.url,
            username: server.username,
            password: 'pw',
            apiVersion: server.apiVersion,
          ),
        ),
      ).timeout(const Duration(seconds: 60));

      expect(
        (await database.starSyncDao.getPendingActions()).map((e) => e.itemId),
        [removedSong],
      );
      final plays = [
        for (final row
            in await database.select(database.scrobbleQueueTable).get())
          row.songId,
      ];
      final queuedDownload = await database
          .select(database.downloadQueueTable)
          .get();
      expect(queuedDownload.single.status, DownloadStatus.queued);
      if (syncFails) {
        expect(result['category'], isNot('succeeded'));
        expect(scrobbleRequests, isEmpty);
        expect(otherRequests, isEmpty);
        expect(plays, [ownSong, removedSong]);
      } else {
        expect(result['category'], 'succeeded');
        expect(scrobbleRequests, ['song-1']);
        // The backfill share looked up the missing lyrics, and nothing else:
        // no stream or download request, the queued download stays queued.
        expect(otherRequests, ['getLyricsBySongId.view']);
        expect(plays, [removedSong]);
        expect(
          await database.librarySyncDao.getExecutionLease(server.id),
          isNull,
        );
      }
    }, skip: !sqliteAvailable);
  }

  group('post-sync scrobble delivery', () {
    late NavisDatabase database;
    late int serverId;
    late _CountingApi api;
    late DriftScrobbleService scrobbles;
    var profileOk = true;
    var engineAlive = false;
    var playback = false;
    var policyOk = true;
    var cancelled = false;
    var elapsed = Duration.zero;

    setUp(() async {
      profileOk = true;
      engineAlive = false;
      playback = false;
      policyOk = true;
      cancelled = false;
      elapsed = Duration.zero;
      database = createTestDatabase();
      await database.serverDao.saveServer(
        ServerConfigTableCompanion.insert(
          url: 'https://example.test',
          username: 'fixture',
          apiVersion: '1.16.1',
        ),
      );
      serverId = (await database.serverDao.getActiveServer())!.id;
      api = _CountingApi();
      scrobbles = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => api),
        readScrobbleEnabled: () => true,
        readReachable: () => true,
      );
    });
    tearDown(() async {
      await scrobbles.dispose();
      await database.close();
    });

    Future<void> enqueue(int count, {bool submission = true}) async {
      final now = DateTime.now();
      for (var i = 0; i < count; i++) {
        final songId = 's$i${submission ? '' : 'np'}';
        await database.libraryDao.upsertSongs([
          SongsTableCompanion.insert(
            serverId: const Value(1),
            id: songId,
            title: songId,
          ),
        ]);
        await database.scrobbleDao.enqueue(
          songId: songId,
          provider: 'subsonic',
          submission: submission,
          sessionKey: 'k$i',
          createdAt: now.subtract(const Duration(minutes: 1)),
          nextAttemptAt: now.subtract(const Duration(minutes: 1)),
          expiresAt: now.add(const Duration(days: 1)),
        );
      }
    }

    Future<void> run({
      Stream<void>? heartbeatTicks,
      void Function()? onHeartbeat,
      Future<void> Function()? backfill,
      Future<void> Function()? stopBackfill,
    }) => runBackgroundPostSyncWork(
      database: database,
      serverId: serverId,
      scrobbles: scrobbles,
      isProfileCurrent: () async => profileOk,
      appEngineAlive: () => engineAlive,
      playbackActive: () => playback,
      policyAllows: () => policyOk,
      cancelled: () => cancelled,
      elapsed: () => elapsed,
      heartbeatTicks: heartbeatTicks,
      onHeartbeat: onHeartbeat,
      backfill: backfill,
      stopBackfill: stopBackfill,
      backfillStopPoll: const Duration(milliseconds: 5),
    );

    Future<int> queued() async =>
        (await database.select(database.scrobbleQueueTable).get()).length;

    test('delivers submissions once, never now-playing rows, and releases '
        'the lease', () async {
      await enqueue(3);
      await enqueue(1, submission: false);
      await run();
      expect(api.sent, hasLength(3));
      expect(await queued(), 1);
      expect(await database.librarySyncDao.getExecutionLease(serverId), isNull);
      await run();
      expect(api.sent, hasLength(3));
    }, skip: !sqliteAvailable);

    test('more than one pass of rows all deliver', () async {
      await enqueue(120);
      await run();
      expect(api.sent, hasLength(120));
      expect(await queued(), 0);
    }, skip: !sqliteAvailable);

    for (final gate in <String, void Function()>{
      'profile mismatch': () => profileOk = false,
      'app engine alive': () => engineAlive = true,
      'active playback': () => playback = true,
      'policy disallows': () => policyOk = false,
      'budget exhausted': () =>
          elapsed = const Duration(minutes: 5, seconds: 45),
    }.entries) {
      test('${gate.key} skips everything', () async {
        await enqueue(2);
        gate.value();
        await run();
        expect(api.sent, isEmpty);
        expect(await queued(), 2);
        expect(
          await database.librarySyncDao.getExecutionLease(serverId),
          isNull,
        );
      }, skip: !sqliteAvailable);
    }

    test('a foreground lease held skips delivery', () async {
      await enqueue(2);
      await database.librarySyncDao.acquireExecutionLease(
        serverId: serverId,
        ownerToken: 'fg',
        ownerKind: 'foreground',
        now: DateTime.now(),
        ttl: const Duration(minutes: 10),
      );
      await run();
      expect(api.sent, isEmpty);
      expect(
        (await database.librarySyncDao.getExecutionLease(serverId))?.ownerToken,
        'fg',
      );
    }, skip: !sqliteAvailable);

    test(
      'deadline reached stops between rows and releases the lease',
      () async {
        await enqueue(5);
        api.onSend = (_) => elapsed = const Duration(minutes: 6);
        await run();
        expect(api.sent, hasLength(1));
        expect(await queued(), 4);
        expect(
          await database.librarySyncDao.getExecutionLease(serverId),
          isNull,
        );
      },
      skip: !sqliteAvailable,
    );

    test('cancel stops between rows', () async {
      await enqueue(4);
      api.onSend = (_) => cancelled = true;
      await run();
      expect(api.sent, hasLength(1));
    }, skip: !sqliteAvailable);

    test('a foreground preempting the lease stops delivery', () async {
      await enqueue(5);
      final ticks = StreamController<void>();
      addTearDown(ticks.close);
      final heartbeatSettled = Completer<void>();
      // The first row's send lets a foreground take the lease, fires one
      // heartbeat and waits for its result; no timers involved.
      final preempting = _HookedApi(api, (id) async {
        if (api.sent.length != 1) return;
        await database.librarySyncDao.acquireExecutionLease(
          serverId: serverId,
          ownerToken: 'fg',
          ownerKind: 'foreground',
          now: DateTime.now(),
          ttl: const Duration(minutes: 10),
        );
        ticks.add(null);
        await heartbeatSettled.future;
      });
      scrobbles = DriftScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => preempting),
        readScrobbleEnabled: () => true,
        readReachable: () => true,
      );
      await run(
        heartbeatTicks: ticks.stream,
        onHeartbeat: heartbeatSettled.complete,
      );
      expect(api.sent, hasLength(1));
      expect(
        (await database.librarySyncDao.getExecutionLease(serverId))?.ownerToken,
        'fg',
      );
    }, skip: !sqliteAvailable);

    group('backfill share', () {
      test('runs after the scrobbles inside the same lease', () async {
        await enqueue(2);
        final order = <String>[];
        String? leaseDuringBackfill;
        api.onSend = (_) => order.add('scrobble');
        await run(
          backfill: () async {
            order.add('backfill');
            leaseDuringBackfill =
                (await database.librarySyncDao.getExecutionLease(serverId))
                    ?.ownerKind;
          },
          stopBackfill: () async => order.add('stop'),
        );
        expect(order, ['scrobble', 'scrobble', 'backfill']);
        expect(leaseDuringBackfill, 'androidWorker');
        expect(
          await database.librarySyncDao.getExecutionLease(serverId),
          isNull,
        );
      }, skip: !sqliteAvailable);

      test('stops at the deadline and releases the lease', () async {
        final stopped = Completer<void>();
        final finished = Completer<void>();
        var stops = 0;
        final done = run(
          backfill: () async {
            elapsed = const Duration(minutes: 6);
            await stopped.future;
            finished.complete();
          },
          stopBackfill: () async {
            stops++;
            stopped.complete();
          },
        );
        await finished.future;
        await done;
        expect(stops, 1);
        expect(
          await database.librarySyncDao.getExecutionLease(serverId),
          isNull,
        );
      }, skip: !sqliteAvailable);

      test('is skipped when a foreground lease is held', () async {
        await database.librarySyncDao.acquireExecutionLease(
          serverId: serverId,
          ownerToken: 'fg',
          ownerKind: 'foreground',
          now: DateTime.now(),
          ttl: const Duration(minutes: 10),
        );
        var ran = false;
        await run(backfill: () async => ran = true, stopBackfill: () async {});
        expect(ran, isFalse);
      }, skip: !sqliteAvailable);

      test('is skipped when a gate fails', () async {
        engineAlive = true;
        var ran = false;
        await run(backfill: () async => ran = true, stopBackfill: () async {});
        expect(ran, isFalse);
      }, skip: !sqliteAvailable);

      test('is skipped when the scrobbles used the budget', () async {
        await enqueue(1);
        api.onSend = (_) => elapsed = const Duration(minutes: 5, seconds: 45);
        var ran = false;
        await run(backfill: () async => ran = true, stopBackfill: () async {});
        expect(ran, isFalse);
      }, skip: !sqliteAvailable);

      test(
        'an error in the backfill is swallowed and the lease released',
        () async {
          await run(
            backfill: () async => throw StateError('boom'),
            stopBackfill: () async {},
          );
          expect(
            await database.librarySyncDao.getExecutionLease(serverId),
            isNull,
          );
        },
        skip: !sqliteAvailable,
      );
    });

    test(
      'a full batch of plays without a source does not end the run',
      () async {
        const key = 'bbbbbbbb';
        final old = DateTime.now().subtract(const Duration(minutes: 5));
        for (var i = 0; i < 50; i++) {
          final songId = 'x$i~$key';
          await database.libraryDao.upsertSongs([
            SongsTableCompanion.insert(
              serverId: const Value(1),
              id: songId,
              title: songId,
            ),
          ]);
          await database.scrobbleDao.enqueue(
            songId: songId,
            provider: 'subsonic',
            submission: true,
            sessionKey: 'x$i',
            createdAt: old,
            nextAttemptAt: old,
            expiresAt: old.add(const Duration(days: 1)),
          );
        }
        await enqueue(1);
        scrobbles = DriftScrobbleService(
          dao: database.scrobbleDao,
          sourceFor: (id) => sourceOf(id, api: api),
          readScrobbleEnabled: () => true,
          readReachable: () => true,
        );

        await run().timeout(const Duration(seconds: 10));

        expect(api.sent, ['s0']);
        expect(await queued(), 50);
      },
      skip: !sqliteAvailable,
    );

    test('a pass that makes no progress ends the loop', () async {
      await enqueue(3);
      final idle = _IdleScrobbleService(
        dao: database.scrobbleDao,
        sourceFor: onlySource(() => api),
        readScrobbleEnabled: () => true,
        readReachable: () => true,
      );
      scrobbles = idle;
      await run().timeout(const Duration(seconds: 10));
      expect(idle.passes, 1);
      expect(await queued(), 3);
    }, skip: !sqliteAvailable);
  });
}

/// Finds due plays but can deliver none of them.
class _IdleScrobbleService extends DriftScrobbleService {
  new({
    required super.dao,
    required super.sourceFor,
    required super.readScrobbleEnabled,
    required super.readReachable,
  });

  int passes = 0;

  @override
  Future<void> flushDue({
    bool Function()? shouldStop,
    bool submissionsOnly = false,
  }) async => passes++;
}
