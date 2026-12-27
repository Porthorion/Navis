import 'dart:async';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/data/server_config_repository.dart';
import 'package:navis/src/features/auth/data/sign_out_service.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/data/cast_api_key_store.dart';
import 'package:navis/src/features/casting/data/navis_cast_api_key_controller.dart';

import '../../../../features/casting/fake_navidrome.dart';
import '../../../../helpers/test_database.dart';

class _Credentials implements SecureCredentialStore {
  String? password;
  @override
  Future<void> clearPassword({String idKey = ''}) async => password = null;
  @override
  Future<String?> readPassword({String idKey = ''}) async => password;
  @override
  Future<void> savePassword(String password, {String idKey = ''}) async =>
      this.password = password;
}

void main() {
  late NavisDatabase database;
  late _Credentials credentials;
  late ServerConfigRepository repository;

  setUp(() async {
    database = createTestDatabase();
    credentials = _Credentials();
    repository = ServerConfigRepository(database, credentials: credentials);
    await repository.save(
      const ServerConfigModel(
        name: 'example.com',
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
    );
  });
  tearDown(() => database.close());

  SessionLifecycleService service({
    Future<void> Function(bool Function())? revoke,
    Future<void> Function()? delete,
    Future<void> Function()? cancelApi,
    Future<void> Function()? closeSession,
  }) => SessionLifecycleService(
    credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
    serverConfigRepository: repository,
    database: database,
    cancelApiRequests: cancelApi,
    closeCastSession: closeSession,
    revokeCastApiKey: revoke,
    deleteCastApiKeys: delete,
    timeoutScale: 0.02,
  );

  for (final wipe in [false, true]) {
    test(
      'revoke runs while the password exists, then the key is deleted, wipe=$wipe',
      () async {
        final order = <String>[];
        await service(
          revoke: (_) async => order.add('revoke:${credentials.password}'),
          delete: () async => order.add('delete:${credentials.password}'),
        ).signOut(wipeLocalData: wipe);
        expect(order, ['revoke:secret', 'delete:null']);
      },
      skip: !sqliteAvailable,
    );

    test(
      'a hung revoke times out and the local key is still deleted, wipe=$wipe',
      () async {
        var deleted = false;
        await service(
          revoke: (_) => Completer<void>().future,
          delete: () async => deleted = true,
        ).signOut(wipeLocalData: wipe).timeout(const Duration(seconds: 20));
        expect(deleted, isTrue);
        expect(credentials.password, isNull);
      },
      skip: !sqliteAvailable,
    );

    test('a failed earlier step still deletes the key, wipe=$wipe', () async {
      var deleted = false;
      await service(
        cancelApi: () async => throw StateError('fixture'),
        revoke: (_) async => throw StateError('fixture'),
        delete: () async => deleted = true,
      ).signOut(wipeLocalData: wipe);
      expect(deleted, isTrue);
      expect(credentials.password, isNull);
    }, skip: !sqliteAvailable);

    test('the cast session closes before any other step, wipe=$wipe', () async {
      final order = <String>[];
      await service(
        cancelApi: () async {
          order.add('cancelApi');
          throw StateError('fixture');
        },
        closeSession: () async => order.add('closeSession'),
      ).signOut(wipeLocalData: wipe);
      expect(order, ['closeSession', 'cancelApi']);
    }, skip: !sqliteAvailable);

    test('a hung session close does not block sign-out, wipe=$wipe', () async {
      var deleted = false;
      await service(
        closeSession: () => Completer<void>().future,
        delete: () async => deleted = true,
      ).signOut(wipeLocalData: wipe).timeout(const Duration(seconds: 20));
      expect(deleted, isTrue);
    }, skip: !sqliteAvailable);
  }

  // The real signOutServiceProvider, so deleting the sweep call from its
  // revoke step (or the order of the two calls) fails here.
  for (final revokeFails in [false, true]) {
    test('provider sign-out sweeps every session key on a slow server, '
        'stored-key revoke fails=$revokeFails', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      HttpOverrides.global = null; // the binding would answer 400 to all
      final navidrome = await FakeNavidrome.start();
      addTearDown(navidrome.close);
      final config = ServerConfigModel(
        url: navidrome.base.toString(),
        username: FakeNavidrome.username,
        password: FakeNavidrome.password,
        apiVersion: '1.16.1',
        capabilitiesJson: FakeNavidrome.capabilitiesJson(),
      );
      final database = createTestDatabase();
      addTearDown(database.close);
      final repository = ServerConfigRepository(
        database,
        credentials: _Credentials(),
      );
      await repository.save(config);
      final id = integrationAccountScopeFor(config.url, config.username);
      final store = _Store();
      final seed = NavisCastApiKeyController(
        readServer: () async => config,
        store: store,
      );
      await seed.createNavisCastKey(id);
      final live = (await seed.mintSessionKey(id))!;
      seed.dispose();
      navidrome.players['orphan'] = (name: 'navis-cast-feedbeef', key: 'k');
      await store.writeSessionPlayers(id, [live.name, 'navis-cast-feedbeef']);
      store.failDelete = revokeFails;
      navidrome.latency = const Duration(milliseconds: 40);
      final container = ProviderContainer(
        overrides: [
          navisDatabaseProvider.overrideWithValue(database),
          serverConfigRepositoryProvider.overrideWithValue(repository),
          externalScrobbleCredentialStoreProvider.overrideWithValue(
            CloneDiagnosticsExternalScrobbleCredentialStore(),
          ),
          castApiKeyStoreProvider.overrideWithValue(store),
          coverArtCacheManagerProvider.overrideWithValue(_NoCache()),
          systemArtworkCacheManagerProvider.overrideWithValue(_NoCache()),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(signOutServiceProvider)
          .signOut(wipeLocalData: false);
      expect(navidrome.players, isEmpty);
      expect(await store.readSessionPlayers(id), isEmpty);
      expect(await store.read(id), isNull);
    }, skip: !sqliteAvailable);
  }
}

class _NoCache extends Fake implements CacheManager {
  @override
  Future<void> emptyCache() async {}
}

class _Store extends CloneDiagnosticsCastApiKeyStore {
  bool failDelete = false;

  @override
  Future<void> delete(String serverId) async {
    if (failDelete) throw const CredentialWriteException();
    return super.delete(serverId);
  }
}
