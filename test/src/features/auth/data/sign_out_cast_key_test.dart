import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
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
  Future<void> clearPassword() async => password = null;
  @override
  Future<String?> readPassword() async => password;
  @override
  Future<void> savePassword(String password) async => this.password = password;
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
    Future<void> Function()? revoke,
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
          revoke: () async => order.add('revoke:${credentials.password}'),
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
          revoke: () => Completer<void>().future,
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
        revoke: () async => throw StateError('fixture'),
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

  test('a recorded session key is deleted on a slow server before the store is '
      'wiped', () async {
    final navidrome = await FakeNavidrome.start();
    addTearDown(navidrome.close);
    navidrome.latency = const Duration(milliseconds: 40);
    final config = ServerConfigModel(
      url: navidrome.base.toString(),
      username: FakeNavidrome.username,
      password: FakeNavidrome.password,
      apiVersion: '1.16.1',
      capabilitiesJson: FakeNavidrome.capabilitiesJson(),
    );
    final id = integrationAccountScopeFor(config.url, config.username);
    final store = CloneDiagnosticsCastApiKeyStore();
    final keys = NavisCastApiKeyController(
      readServer: () async => config,
      store: store,
    );
    addTearDown(keys.dispose);
    final live = (await keys.mintSessionKey(id))!;
    navidrome.players['orphan'] = (name: 'navis-cast-feedbeef', key: 'k');
    await store.writeSessionPlayers(id, [live.name, 'navis-cast-feedbeef']);
    // The same two calls the sign-out provider's revoke step makes.
    await SessionLifecycleService(
      credentials: CloneDiagnosticsExternalScrobbleCredentialStore(),
      serverConfigRepository: repository,
      database: database,
      revokeCastApiKey: () async {
        await keys.revokeKey(id);
        await keys.sweepSessionKeys(id);
      },
      deleteCastApiKeys: () => store.deleteAll(activeServerId: id),
    ).signOut(wipeLocalData: false);
    expect(navidrome.players, isEmpty);
    expect(await store.readSessionPlayers(id), isEmpty);
  }, skip: !sqliteAvailable);
}
