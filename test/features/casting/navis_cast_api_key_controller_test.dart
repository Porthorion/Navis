import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/auth/data/secure_credential_store.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/casting/data/cast_api_key_store.dart';
import 'package:navis/src/features/casting/data/navidrome_native_client.dart';
import 'package:navis/src/features/casting/data/navis_cast_api_key_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/utils/app_logger.dart';
import 'package:navis/src/utils/constants.dart';

import 'fake_navidrome.dart';

class _Store extends CloneDiagnosticsCastApiKeyStore {
  bool failRead = false;
  bool failWrite = false;

  @override
  Future<CastApiKeyEntry?> read(String serverId) async {
    if (failRead) throw const CredentialReadException();
    return super.read(serverId);
  }

  @override
  Future<void> write(String serverId, CastApiKeyEntry entry) async {
    if (failWrite) throw const CredentialWriteException();
    return super.write(serverId, entry);
  }
}

void main() {
  late FakeNavidrome server;
  late _Store store;
  late ServerConfigModel config;
  late NavisCastApiKeyController controller;
  late String id;

  NavisCastApiKeyController build({bool Function(dynamic)? isPrivate}) =>
      NavisCastApiKeyController(
        readServer: () async => config,
        store: store,
        client: NavidromeNativeClient(
          isPrivate: isPrivate == null ? null : (a) => isPrivate(a),
        ),
      );

  setUp(() async {
    AppLogger.debugResetRecentLogs();
    server = await FakeNavidrome.start();
    store = _Store();
    config = ServerConfigModel(
      id: 1,
      url: server.base.toString(),
      username: FakeNavidrome.username,
      password: FakeNavidrome.password,
      apiVersion: '1.16.1',
      capabilitiesJson: FakeNavidrome.capabilitiesJson(),
    );
    id = integrationAccountScopeFor(config.url, config.username);
    controller = build();
  });
  tearDown(() async {
    controller.dispose();
    await server.close();
  });

  test('no extension is unsupported and makes no request', () async {
    config = config.copyWith(capabilitiesJson: '{"extensions":[]}');
    await controller.hydrate(id);
    expect(controller.stateFor(id), CastApiKeyState.unsupported);
    expect(server.requests, isEmpty);
  });

  test(
    'extension without a key needs a paste; first read loads lazily',
    () async {
      expect(controller.stateFor(id), CastApiKeyState.unsupported);
      final next = await controller.changesFor(id).first;
      expect(next, CastApiKeyState.pasteRequired);
      expect(server.requests, isEmpty);
    },
  );

  test(
    'create provisions a per-install player and a verified nds_ key',
    () async {
      await controller.createNavisCastKey(id);
      expect(controller.stateFor(id), CastApiKeyState.navisManaged);
      final entry = (await store.read(id))!;
      expect(entry.key, matches(RegExp(r'^nds_[0-9A-Za-z]{22}$')));
      expect(entry.playerId, isNotNull);
      expect(
        server.players[entry.playerId]!.name,
        'Navis cast ${entry.installId}',
      );
      expect(entry.installId, matches(RegExp(r'^[0-9a-f]{8}$')));
      expect(server.requestPaths.first, 'POST /auth/login');
      final ping = server.requests.last;
      expect(ping.path, startsWith('/rest/ping.view?apiKey='));
      expect(ping.path, isNot(contains('u=')));
      for (final r in server.requests) {
        expect(r.headers['user-agent'], AppConstants.userAgent);
      }
    },
  );

  test('create is idempotent: a working key needs no login', () async {
    await controller.createNavisCastKey(id);
    final before = server.requests.length;
    await controller.createNavisCastKey(id);
    expect(server.requests.length, before + 1); // one ping
    expect(server.players, hasLength(1));
  });

  test('a password change does not invalidate the key', () async {
    await controller.createNavisCastKey(id);
    config = config.copyWith(password: 'changed');
    await controller.createNavisCastKey(id);
    expect(controller.stateFor(id), CastApiKeyState.navisManaged);
    expect(
      server.requestPaths.where((p) => p == 'POST /auth/login'),
      hasLength(1),
    );
  });

  test(
    're-create replaces only the stored player, never another one',
    () async {
      await controller.createNavisCastKey(id);
      server.players['other'] = (
        name: 'Navis cast otherdev',
        key: 'nds_${'z' * 22}',
      );
      final first = (await store.read(id))!;
      server.players.remove(first.playerId); // revoked elsewhere: key now 44
      server.players['mine-stale'] = (name: first.installId, key: 'x');
      controller.markRejected(id);
      await controller.createNavisCastKey(id);
      final second = (await store.read(id))!;
      expect(second.key, isNot(first.key));
      expect(second.installId, first.installId);
      expect(server.players.containsKey('other'), isTrue);
      expect(server.players.containsKey('mine-stale'), isTrue);
      expect(controller.stateFor(id), CastApiKeyState.navisManaged);
    },
  );

  test('revoke deletes the server player and the local key', () async {
    await controller.createNavisCastKey(id);
    final entry = (await store.read(id))!;
    await controller.revokeKey(id);
    expect(server.players, isEmpty);
    expect(await store.read(id), isNull);
    expect(controller.stateFor(id), CastApiKeyState.pasteRequired);
    final ping = await NavidromeNativeClient().verifyApiKey(
      server.base,
      entry.key,
    );
    expect(ping, ApiKeyCheck.rejected);
    expect(
      server.requestPaths.where((p) => p.startsWith('DELETE')),
      hasLength(1),
    );
  });

  test('an offline revoke still deletes locally', () async {
    await controller.createNavisCastKey(id);
    await server.close();
    await controller.revokeKey(id);
    expect(await store.read(id), isNull);
    expect(controller.stateFor(id), CastApiKeyState.pasteRequired);
  });

  test('revoking a pasted key is a local forget with no request', () async {
    await controller.createNavisCastKey(id);
    final key = (await store.read(id))!.key;
    await store.delete(id);
    await controller.pasteKey(id, '  $key ');
    expect((await store.read(id))!.playerId, isNull);
    final before = server.requests.length;
    await controller.revokeKey(id);
    expect(server.requests.length, before);
    expect(await store.read(id), isNull);
    expect(server.players, hasLength(1)); // untouched
  });

  test('plain http to a public host stays at paste, with no login', () async {
    controller.dispose();
    controller = build(isPrivate: (_) => false);
    await controller.createNavisCastKey(id);
    expect(controller.stateFor(id), CastApiKeyState.pasteRequired);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.requests, isEmpty);
    expect(await store.read(id), isNull);
  });

  test(
    'login 401, 404 and a redirect fall back to paste; 500 is an error',
    () async {
      for (final status in [401, 403, 404, 302]) {
        server.loginStatus = status;
        await controller.createNavisCastKey(id);
        expect(
          controller.stateFor(id),
          CastApiKeyState.pasteRequired,
          reason: '$status',
        );
      }
      server.loginStatus = 500;
      await expectLater(
        controller.createNavisCastKey(id),
        throwsA(isA<CastApiKeyException>()),
      );
    },
  );

  test(
    'paste: valid key is stored as pasted, 44 is rejected, offline throws',
    () async {
      final good = 'nds_${'g' * 22}';
      server.players['p'] = (name: 'x', key: good);
      await controller.pasteKey(id, good);
      expect(controller.stateFor(id), CastApiKeyState.navisManaged);
      expect((await store.read(id))!.playerId, isNull);

      await store.delete(id);
      await controller.pasteKey(id, 'nds_${'n' * 22}');
      expect(controller.stateFor(id), CastApiKeyState.rejected);
      expect(await store.read(id), isNull);

      await server.close();
      await expectLater(
        controller.pasteKey(id, good),
        throwsA(isA<CastApiKeyException>()),
      );
      expect(controller.stateFor(id), CastApiKeyState.rejected);
    },
  );

  test('a key is found only under its own URL and account scope', () async {
    await controller.createNavisCastKey(id);
    config = config.copyWith(username: 'bob');
    final bob = integrationAccountScopeFor(config.url, config.username);
    expect(bob, isNot(id));
    await controller.hydrate(bob);
    expect(controller.stateFor(bob), CastApiKeyState.pasteRequired);
    await controller.hydrate(id); // alice is not the signed-in account now
    expect(controller.stateFor(id), CastApiKeyState.navisManaged);
  });

  test('canCreateNavisKey: only Navidrome with apiKeyAuthentication', () async {
    await controller.hydrate(id);
    expect(controller.canCreateNavisKey(id), isTrue);
    for (final caps in [
      FakeNavidrome.capabilitiesJson(type: 'gonic'),
      FakeNavidrome.capabilitiesJson(type: null),
      '{"extensions":[]}',
    ]) {
      config = config.copyWith(capabilitiesJson: caps);
      final other = build();
      addTearDown(other.dispose);
      await other.hydrate(id);
      expect(other.canCreateNavisKey(id), isFalse, reason: caps);
    }
  });

  test('a key-capable server that is not Navidrome gets paste only', () async {
    config = config.copyWith(
      capabilitiesJson: FakeNavidrome.capabilitiesJson(type: 'gonic'),
    );
    await controller.createNavisCastKey(id);
    expect(controller.stateFor(id), CastApiKeyState.pasteRequired);
    expect(server.requests, isEmpty);
  });

  test(
    'unreadable storage is never "absent": errors, no request, state kept',
    () async {
      await controller.createNavisCastKey(id);
      final before = server.requests.length;
      store.failRead = true;
      await expectLater(
        controller.createNavisCastKey(id),
        throwsA(isA<CredentialReadException>()),
      );
      await expectLater(
        controller.pasteKey(id, 'nds_${'a' * 22}'),
        throwsA(isA<CredentialReadException>()),
      );
      await expectLater(
        controller.revokeKey(id),
        throwsA(isA<CredentialReadException>()),
      );
      await controller.hydrate(id);
      expect(server.requests.length, before);
      expect(controller.stateFor(id), CastApiKeyState.navisManaged);
    },
  );

  test('a failed local save removes the player it just created', () async {
    store.failWrite = true;
    await expectLater(
      controller.createNavisCastKey(id),
      throwsA(isA<CredentialWriteException>()),
    );
    expect(server.players, isEmpty);
    expect(await store.read(id), isNull);
  });

  test('no secret reaches the logs, including on failures', () async {
    await controller.createNavisCastKey(id);
    final key = (await store.read(id))!.key;
    await server.close();
    await controller.revokeKey(id);
    await expectLater(controller.pasteKey(id, key), throwsA(anything));
    final logs = AppLogger.redactedRecentLogs(header: const []);
    for (final secret in [...FakeNavidrome.secrets, key]) {
      expect(logs, isNot(contains(secret)));
    }
  });
}
