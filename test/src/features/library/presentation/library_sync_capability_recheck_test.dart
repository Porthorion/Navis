import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/server_capabilities.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/reachability_fakes.dart';
import '../../../../helpers/stub_library_sync_engine.dart';
import '../../../../helpers/test_database.dart';

class _ProbeClient extends SubsonicApiClient {
  new(this.answer)
    : super(
        idKey: '',
        baseUrl: 'https://example.com',
        authConfig: const SubsonicAuthConfig(
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
      );

  final Future<ServerCapabilities> Function() answer;
  int probes = 0;

  @override
  Future<ServerCapabilities> getOpenSubsonicExtensions({
    CancelToken? cancelToken,
  }) {
    probes++;
    return answer();
  }
}

class _Run {
  new(this.container, this.engine, this.db);
  final ProviderContainer container;
  final StubLibrarySyncEngine engine;
  final NavisDatabase db;
}

const _offset = ServerCapabilities(
  extensions: [OpenSubsonicExtension(name: 'transcodeOffset')],
);
const _storedOffset =
    '{"extensions":[{"name":"transcodeOffset","versions":["1"]}]}';

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 150));

Future<_Run> _start(_ProbeClient client, String stored) async {
  final db = createTestDatabase();
  addTearDown(db.close);
  await db.appSettingsDao.setLastFullSyncAppBuild(
    currentLibrarySyncModelVersion,
  );
  final repo = await seedSyncSession(
    db,
    lastSynced: DateTime.now().subtract(const Duration(days: 1)),
  );
  await repo.updateCapabilitiesJson(
    (await repo.getRetainedServer())!.id!,
    stored,
  );
  final server = (await repo.getActiveServer())!;
  final engine = StubLibrarySyncEngine.returning(
    LibrarySyncState(
      status: LibrarySyncStatus.succeeded,
      stage: LibrarySyncStage.completed,
      completedAt: DateTime.now(),
    ),
  );
  final container = ProviderContainer(
    overrides: [
      syncIntervalMinutesProvider.overrideWithValue(60),
      syncIntervalDurationProvider.overrideWithValue(const Duration(hours: 1)),
      navisDatabaseProvider.overrideWithValue(db),
      serverConfigRepositoryProvider.overrideWithValue(repo),
      serverConfigStateProvider.overrideWithValue(AsyncData(server)),
      serverReachabilityControllerProvider.overrideWith(
        () => StaticReachabilityController(
          const ServerReachabilityState(
            status: ServerReachabilityStatus.online,
          ),
        ),
      ),
      noCacheRenewal,
      librarySyncEngineProvider.overrideWithValue(engine),
      subsonicApiProvider.overrideWithValue(client),
    ],
  );
  addTearDown(container.dispose);
  container.read(librarySyncControllerProvider);
  await _settle();
  return _Run(container, engine, db);
}

Future<String?> _stored(NavisDatabase db) async =>
    (await db.serverDao.getActiveServer())!.capabilities;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the re-check stores found extensions once per session', () async {
    final client = _ProbeClient(() async => _offset);
    final run = await _start(client, '{"extensions":[],"navis":{"a":"b"}}');
    run.container.read(librarySyncControllerProvider);
    await _settle();

    expect(client.probes, 1);
    final json = await _stored(run.db);
    expect(ServerCapabilities.supportsTranscodeOffsetIn(json), isTrue);
    expect(jsonDecode(json!), containsPair('navis', {'a': 'b'}));
  });

  for (final error in <Exception>[
    const SubsonicConnectionException('offline'),
    const SubsonicNotFoundException(message: 'no such view'),
  ]) {
    test(
      'a ${error.runtimeType} keeps stored capabilities and sync runs',
      () async {
        final client = _ProbeClient(() async => throw error);
        final run = await _start(client, _storedOffset);

        expect(client.probes, 1);
        expect(await _stored(run.db), _storedOffset);
        expect(run.engine.requests, isNotEmpty);
      },
    );
  }

  test('an empty answer keeps stored extensions', () async {
    final client = _ProbeClient(() async => const ServerCapabilities());
    final run = await _start(client, _storedOffset);

    expect(client.probes, 1);
    expect(await _stored(run.db), _storedOffset);
  });
}
