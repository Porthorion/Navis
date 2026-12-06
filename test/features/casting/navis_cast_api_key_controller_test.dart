import 'dart:async';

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

  /// The next read returns its (stale) entry only once this completes.
  Completer<void>? holdNextRead;

  @override
  Future<CastApiKeyEntry?> read(String serverId) async {
    if (failRead) throw const CredentialReadException();
    final entry = await super.read(serverId);
    final gate = holdNextRead;
    holdNextRead = null;
    if (gate != null) await gate.future;
    return entry;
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
  var signedOut = false;
  var serverReads = 0;
  var readThrows = false;

  NavisCastApiKeyController build({bool Function(dynamic)? isPrivate}) =>
      NavisCastApiKeyController(
        readServer: () async {
          serverReads++;
          if (readThrows) throw const CredentialReadException();
          return signedOut ? null : config;
        },
        store: store,
        client: NavidromeNativeClient(
          isPrivate: isPrivate == null ? null : (a) => isPrivate(a),
        ),
      );

  setUp(() async {
    AppLogger.debugResetRecentLogs();
    signedOut = false;
    serverReads = 0;
    readThrows = false;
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

  Future<void> startHeldCreate() async {
    server.playerCreateGate = Completer<void>();
  }

  test('K1: a create in flight when the controller is disposed writes nothing '
      'and removes its player', () async {
    await startHeldCreate();
    final create = controller.createNavisCastKey(id);
    await server.playerCreateSeen.future;
    controller.dispose(); // sign-out invalidates the provider
    await store.deleteAll();
    server.playerCreateGate!.complete();
    await create;
    expect(await store.read(id), isNull);
    expect(server.players, isEmpty);
  });

  test('K1: a create in flight when the account is signed out writes nothing '
      'and removes its player', () async {
    await startHeldCreate();
    final create = controller.createNavisCastKey(id);
    await server.playerCreateSeen.future;
    signedOut = true;
    server.playerCreateGate!.complete();
    await create;
    expect(await store.read(id), isNull);
    expect(server.players, isEmpty);
    expect(controller.stateFor(id), isNot(CastApiKeyState.navisManaged));
  });

  test(
    'K2: revoke still deletes locally when the stored key is unreadable',
    () async {
      await controller.createNavisCastKey(id);
      store.failRead = true;
      await controller.revokeKey(id);
      store.failRead = false;
      expect(await store.read(id), isNull);
      expect(controller.stateFor(id), CastApiKeyState.pasteRequired);
    },
  );

  group('K3: pasting over a Navis-created key', () {
    test(
      'revokes the old player and stores the pasted key as pasted',
      () async {
        await controller.createNavisCastKey(id);
        final old = (await store.read(id))!;
        final pasted = 'nds_${'p' * 22}';
        server.players['mine'] = (name: 'user made', key: pasted);
        await controller.pasteKey(id, pasted);
        expect(server.players.containsKey(old.playerId), isFalse);
        expect(server.players.containsKey('mine'), isTrue);
        final entry = (await store.read(id))!;
        expect(entry.key, pasted);
        expect(entry.playerId, isNull);
        expect(entry.installId, old.installId);
      },
    );

    test('pasting the same key again changes nothing', () async {
      await controller.createNavisCastKey(id);
      final old = (await store.read(id))!;
      await controller.pasteKey(id, old.key);
      expect(server.players, hasLength(1));
      expect((await store.read(id))!.playerId, old.playerId);
      expect(controller.stateFor(id), CastApiKeyState.navisManaged);
    });

    test('a rejected paste leaves the old player and key alone', () async {
      await controller.createNavisCastKey(id);
      final old = (await store.read(id))!;
      await controller.pasteKey(id, 'nds_${'n' * 22}');
      expect(server.players, hasLength(1));
      expect((await store.read(id))!.key, old.key);
    });

    test(
      'a failed old-player revoke keeps its id for a later revoke',
      () async {
        await controller.createNavisCastKey(id);
        final old = (await store.read(id))!;
        final pasted = 'nds_${'p' * 22}';
        server.players['mine'] = (name: 'user made', key: pasted);
        server.loginStatus = 500;
        await controller.pasteKey(id, pasted);
        expect((await store.read(id))!.playerId, old.playerId);
        server.loginStatus = null;
        await controller.revokeKey(id);
        expect(server.players.containsKey(old.playerId), isFalse);
        expect(server.players.containsKey('mine'), isTrue);
      },
    );
  });

  test('nit: a key is never sent over plain http to a public host', () async {
    controller.dispose();
    controller = build(isPrivate: (_) => false);
    await expectLater(
      controller.pasteKey(id, 'nds_${'a' * 22}'),
      throwsA(isA<CastApiKeyException>()),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.requests, isEmpty);
  });

  test(
    'nit: a state that stays unset is not re-hydrated on every read',
    () async {
      signedOut = true;
      for (var i = 0; i < 4; i++) {
        controller.stateFor(id);
        controller.canCreateNavisKey(id);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(serverReads, 1);
      store.failRead = true;
      signedOut = false;
      config = config.copyWith(
        capabilitiesJson: FakeNavidrome.capabilitiesJson(),
      );
      final other = build();
      addTearDown(other.dispose);
      serverReads = 0;
      for (var i = 0; i < 4; i++) {
        other.stateFor(id);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(serverReads, 1);
    },
  );

  test(
    'nit: hydrate is serialized with revoke, so a stale read never wins',
    () async {
      await controller.createNavisCastKey(id);
      final gate = store.holdNextRead = Completer<void>();
      final hydrated = controller.hydrate(id); // reads the entry, then waits
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final revoked = controller.revokeKey(id);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      gate.complete();
      await Future.wait([hydrated, revoked]);
      expect(await store.read(id), isNull);
      expect(controller.stateFor(id), CastApiKeyState.pasteRequired);
    },
  );

  test('a create in flight when the account turns unreadable writes nothing '
      'and removes its player', () async {
    await startHeldCreate();
    final create = controller.createNavisCastKey(id);
    await server.playerCreateSeen.future;
    readThrows = true;
    server.playerCreateGate!.complete();
    await create;
    readThrows = false;
    expect(await store.read(id), isNull);
    expect(server.players, isEmpty);
  });

  test('a paste in flight across sign-out stores nothing', () async {
    final pasted = 'nds_${'p' * 22}';
    server.players['mine'] = (name: 'user made', key: pasted);
    await controller.revokeKey(id); // the sign-out revoke step already ran
    final gate = Completer<void>();
    store.holdNextRead = gate;
    final paste = controller.pasteKey(id, pasted); // user taps Save meanwhile
    await Future<void>.delayed(const Duration(milliseconds: 20));
    signedOut = true; // clear authentication
    controller.dispose(); // deleteCastApiKeys invalidates the provider
    await store.deleteAll(activeServerId: id);
    gate.complete();
    await paste;
    expect(await store.read(id), isNull);
  });

  test('a failed automatic load is retried after retryAfter', () async {
    final retrying = NavisCastApiKeyController(
      readServer: () async => config,
      store: store,
      retryAfter: const Duration(milliseconds: 50),
    );
    addTearDown(retrying.dispose);
    store.failRead = true;
    retrying.stateFor(id);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    store.failRead = false;
    retrying.stateFor(id); // inside the window: no retry yet
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(retrying.stateFor(id), isNot(CastApiKeyState.pasteRequired));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    retrying.stateFor(id);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(retrying.stateFor(id), CastApiKeyState.pasteRequired);
  });
}
