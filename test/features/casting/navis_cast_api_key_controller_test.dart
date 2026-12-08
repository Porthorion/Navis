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

  /// The next session-record read returns its (stale) names only once
  /// [holdNextSessionRead] completes; [sessionReadReached] says it got there.
  Completer<void>? holdNextSessionRead;
  Completer<void>? sessionReadReached;

  /// How many times the session record was written.
  int sessionWrites = 0;

  @override
  Future<void> writeSessionPlayers(String serverId, List<String> names) {
    sessionWrites++;
    return super.writeSessionPlayers(serverId, names);
  }

  @override
  Future<List<String>> readSessionPlayers(String serverId) async {
    final names = await super.readSessionPlayers(serverId);
    final gate = holdNextSessionRead;
    holdNextSessionRead = null;
    if (gate != null) {
      sessionReadReached?.complete();
      await gate.future;
    }
    return names;
  }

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

  group('C6b-E: dedicated Cast session keys', () {
    final sessionNames = RegExp(r'^navis-cast-[0-9a-f]{8}$');
    final keyShape = RegExp(r'^nds_[0-9A-Za-z]{22}$');

    Iterable<String> sessionPlayers() => server.players.values
        .map((p) => p.name)
        .where((n) => n.startsWith('navis-cast-'));

    test('mint records the name before the player exists, no verify', () async {
      server.playerCreateGate = Completer<void>();
      final minting = controller.mintSessionKey(id);
      await server.playerCreateSeen.future;
      // The create is in flight: the name is already recorded.
      final recorded = await store.readSessionPlayers(id);
      expect(recorded, hasLength(1));
      expect(recorded.single, matches(sessionNames));
      server.playerCreateGate!.complete();
      final minted = (await minting)!;
      expect(minted.name, recorded.single);
      expect(minted.serverId, id);
      expect(minted.key, matches(keyShape));
      expect(server.players[minted.playerId]!.name, minted.name);
      expect(server.players[minted.playerId]!.key, minted.key);
      expect(
        server.requests.where((r) => r.path.startsWith('/rest/')),
        isEmpty,
      );
      expect(await store.read(id), isNull); // the stored key is untouched
    });

    for (final (label, setup, recordedAfter)
        in <(String, void Function(), int)>[
          (
            'an unsupported server',
            () =>
                config = config.copyWith(capabilitiesJson: '{"extensions":[]}'),
            0,
          ),
          (
            'a non-Navidrome server',
            () => config = config.copyWith(
              capabilitiesJson: FakeNavidrome.capabilitiesJson(type: 'gonic'),
            ),
            0,
          ),
          ('a refused login', () => server.loginStatus = 401, 1),
          ('a failed create', () => server.createStatus = 500, 1),
        ]) {
      test('$label mints nothing and leaves no player', () async {
        setup();
        expect(await controller.mintSessionKey(id), isNull);
        expect(server.players, isEmpty);
        expect(await store.readSessionPlayers(id), hasLength(recordedAfter));
      });
    }

    test('a failed record write creates nothing', () async {
      final failing = _FailingSessionStore();
      final c = NavisCastApiKeyController(
        readServer: () async => config,
        store: failing,
      );
      addTearDown(c.dispose);
      expect(await c.mintSessionKey(id), isNull);
      expect(server.requests, isEmpty);
    });

    test('a create whose answer is lost is found by a new sweep', () async {
      server.dropCreateResponse = true;
      expect(await controller.mintSessionKey(id), isNull);
      expect(sessionPlayers(), hasLength(1)); // created server-side
      server.dropCreateResponse = false;
      final next = build(); // the app restarted over the same store
      addTearDown(next.dispose);
      expect(await next.sweepSessionKeys(id), isTrue);
      expect(server.players, isEmpty);
      expect(await store.readSessionPlayers(id), isEmpty);
    });

    test('signed out during the mint deletes the player', () async {
      server.playerCreateGate = Completer<void>();
      final minting = controller.mintSessionKey(id);
      await server.playerCreateSeen.future;
      signedOut = true;
      server.playerCreateGate!.complete();
      expect(await minting, isNull);
      expect(server.players, isEmpty);
      expect(await store.readSessionPlayers(id), isEmpty);
    });

    test('revoke deletes the player and empties the record', () async {
      final minted = (await controller.mintSessionKey(id))!;
      await controller.revokeSessionKey(minted);
      expect(server.players, isEmpty);
      expect(await store.readSessionPlayers(id), isEmpty);
    });

    test(
      'an offline revoke keeps the name; a later sweep deletes it',
      () async {
        final minted = (await controller.mintSessionKey(id))!;
        server.loginStatus = 500;
        await controller.revokeSessionKey(minted);
        expect(sessionPlayers(), hasLength(1));
        expect(await store.readSessionPlayers(id), [minted.name]);
        server.loginStatus = null;
        expect(await controller.sweepSessionKeys(id), isTrue);
        expect(server.players, isEmpty);
        expect(await store.readSessionPlayers(id), isEmpty);
      },
    );

    test('a failed delete keeps its name, a vanished one is dropped', () async {
      await store.writeSessionPlayers(id, [
        'navis-cast-gone0000',
        'navis-cast-aaaaaaaa',
      ]);
      server.players['p1'] = (name: 'navis-cast-aaaaaaaa', key: 'k');
      server.deleteStatus = 500;
      expect(await controller.sweepSessionKeys(id), isTrue);
      expect(await store.readSessionPlayers(id), ['navis-cast-aaaaaaaa']);
      expect(server.players, hasLength(1));
    });

    test('app killed mid-cast: a new controller sweeps the record', () async {
      await controller.mintSessionKey(id);
      controller.dispose();
      final next = build();
      addTearDown(next.dispose);
      expect(await next.sweepSessionKeys(id), isTrue);
      expect(server.players, isEmpty);
    });

    test('the sweep spares players that are not recorded', () async {
      await controller.mintSessionKey(id);
      server.players['other'] = (name: 'navis-cast-12345678', key: 'k');
      server.players['mine'] = (name: 'Navis cast 1234', key: 'k');
      expect(await controller.sweepSessionKeys(id), isTrue);
      expect(server.players.keys, ['other', 'mine']);
    });

    test('the sweep is false when signed out or another account is '
        'active, and an empty record makes no request', () async {
      expect(await controller.sweepSessionKeys(id), isTrue);
      expect(server.requests, isEmpty);
      await store.writeSessionPlayers(id, ['navis-cast-aaaaaaaa']);
      signedOut = true;
      expect(await controller.sweepSessionKeys(id), isFalse);
      signedOut = false;
      expect(await controller.sweepSessionKeys('another-account'), isFalse);
      expect(await store.readSessionPlayers(id), hasLength(1));
      expect(server.requests, isEmpty);
    });

    test('an unreachable server or unreadable record is false, kept', () async {
      await store.writeSessionPlayers(id, ['navis-cast-aaaaaaaa']);
      server.loginStatus = 500;
      expect(await controller.sweepSessionKeys(id), isFalse);
      expect(await store.readSessionPlayers(id), hasLength(1));
      server.loginStatus = null;
      server.listStatus = 500;
      expect(await controller.sweepSessionKeys(id), isFalse);
      expect(await store.readSessionPlayers(id), hasLength(1));
    });

    test(
      'account switch: a key stays recorded under its own account',
      () async {
        final minted = (await controller.mintSessionKey(id))!;
        final original = config;
        config = ServerConfigModel(
          id: 2,
          url: original.url,
          username: 'bob',
          password: 'bob-secret',
          apiVersion: '1.16.1',
          capabilitiesJson: original.capabilitiesJson,
        );
        final other = integrationAccountScopeFor(config.url, config.username);
        final before = server.requests.length;
        await controller.revokeSessionKey(minted); // B active: A's key kept
        expect(await controller.sweepSessionKeys(id), isFalse);
        expect(server.requests.length, before);
        expect(await store.readSessionPlayers(id), [minted.name]);
        expect(await store.readSessionPlayers(other), isEmpty);
        expect(
          await controller.mintSessionKey(other),
          isNull,
        ); // bob cannot log in
        expect(await store.readSessionPlayers(id), [minted.name]);
        config = original; // A is active again
        expect(await controller.sweepSessionKeys(id), isTrue);
        expect(server.players, isEmpty);
        expect(await store.readSessionPlayers(id), isEmpty);
      },
    );

    test('sign-out order: revoke, sweep, then the store is wiped', () async {
      await controller.createNavisCastKey(id);
      final live = (await controller.mintSessionKey(id))!;
      server.players['orphan'] = (name: 'navis-cast-feedbeef', key: 'k');
      await store.writeSessionPlayers(id, [live.name, 'navis-cast-feedbeef']);
      server.latency = const Duration(milliseconds: 20);
      await controller.revokeKey(id);
      expect(await controller.sweepSessionKeys(id), isTrue);
      await store.deleteAll(activeServerId: id);
      expect(sessionPlayers(), isEmpty);
      expect(server.players, isEmpty);
      expect(await store.readSessionPlayers(id), isEmpty);
    });

    group('revokeCastKeys', () {
      test('deletes every navis-cast player, keeps the stored key', () async {
        await controller.createNavisCastKey(id);
        final stored = (await store.read(id))!;
        final a = (await controller.mintSessionKey(id))!;
        server.players['b'] = (
          name: 'navis-cast-0badcafe',
          key: 'k',
        ); // other device
        final order = <String>[];
        final c = NavisCastApiKeyController(
          readServer: () async => config,
          store: store,
          beforeRevokeAll: () async =>
              order.add('hook:${server.players.length}'),
        );
        addTearDown(c.dispose);
        expect(await c.revokeCastKeys(id), 2);
        expect(order, ['hook:3']);
        expect(server.players.values.map((p) => p.name), [
          'Navis cast ${stored.installId}',
        ]);
        expect(await store.read(id), isNotNull);
        expect(await store.readSessionPlayers(id), isEmpty);
        expect(a.name, isNotEmpty);
      });

      test('a throwing hook still revokes', () async {
        await controller.mintSessionKey(id);
        final c = NavisCastApiKeyController(
          readServer: () async => config,
          store: store,
          beforeRevokeAll: () async => throw StateError('hand back failed'),
        );
        addTearDown(c.dispose);
        expect(await c.revokeCastKeys(id), 1);
        expect(server.players, isEmpty);
      });

      test('a hook that revokes the live key does not deadlock', () async {
        final live = (await controller.mintSessionKey(id))!;
        server.players['b'] = (name: 'navis-cast-0badcafe', key: 'k');
        late NavisCastApiKeyController c;
        c = NavisCastApiKeyController(
          readServer: () async => config,
          store: store,
          beforeRevokeAll: () => c.revokeSessionKey(live),
        );
        addTearDown(c.dispose);
        expect(
          await c.revokeCastKeys(id).timeout(const Duration(seconds: 5)),
          1,
        );
        expect(server.players, isEmpty);
      });

      test('signed out is 0 with no request', () async {
        signedOut = true;
        expect(await controller.revokeCastKeys(id), 0);
        expect(server.requests, isEmpty);
      });

      test('an unreachable server throws, with nothing deleted', () async {
        server.players['b'] = (name: 'navis-cast-0badcafe', key: 'k');
        server.loginStatus = 500;
        await expectLater(
          controller.revokeCastKeys(id),
          throwsA(isA<CastApiKeyException>()),
        );
        expect(server.players, hasLength(1));
      });
    });

    group('C6b-E fix round', () {
      test("S1: another user's navis-cast player is never touched", () async {
        final mine = (await controller.mintSessionKey(id))!;
        server.players['bobs'] = (name: 'navis-cast-b0b00001', key: 'k');
        server.playerOwners['bobs'] = 'bob';
        server.players['ALICE'] = (name: 'navis-cast-a11ce001', key: 'k');
        server.playerOwners['ALICE'] = 'ALICE'; // case-insensitive match
        expect(await controller.revokeCastKeys(id), 2);
        expect(server.players.keys, ['bobs']);
        // The sweep leaves a recorded name that only another user holds, and
        // keeps it recorded (a skipped name is never dropped).
        await store.writeSessionPlayers(id, ['navis-cast-b0b00001']);
        expect(await controller.sweepSessionKeys(id), isTrue);
        expect(server.players.keys, ['bobs']);
        expect(await store.readSessionPlayers(id), ['navis-cast-b0b00001']);
        expect(mine.name, isNotEmpty);
      });

      test(
        'S8: no server-side name filter; only an exact prefix is deleted',
        () async {
          server.players['x'] = (name: 'x-navis-cast-1', key: 'k');
          server.players['y'] = (name: 'my-navis-cast-keep', key: 'k');
          server.players['z'] = (name: 'navis-cast-0badcafe', key: 'k');
          await controller.mintSessionKey(id);
          expect(await controller.revokeCastKeys(id), 2);
          expect(server.players.keys, ['x', 'y']);
          expect(server.requests.map((r) => r.path), contains('/api/player'));
          expect(
            server.requests.map((r) => r.path),
            isNot(contains('/api/player?name=navis-cast-')),
          );
          await store.writeSessionPlayers(id, ['x-navis-cast-1']);
          expect(await controller.sweepSessionKeys(id), isTrue);
          expect(server.players.keys, ['x', 'y']);
        },
      );

      test('S8: a truncated player list makes the sweep false and keeps the record', () async {
        await store.writeSessionPlayers(id, ['navis-cast-aaaaaaaa']);
        server.players['p0'] = (name: 'navis-cast-aaaaaaaa', key: 'k');
        for (var i = 1; i < 1500; i++) {
          server.players['p$i'] = (name: 'other-${'x' * 800}-$i', key: 'k');
        }
        expect(await controller.sweepSessionKeys(id), isFalse);
        expect(await store.readSessionPlayers(id), ['navis-cast-aaaaaaaa']);
        expect(server.players, hasLength(1500));
      });

      test('a 300-row admin list (over 64 KB) is read and swept', () async {
        await store.writeSessionPlayers(id, ['navis-cast-aaaaaaaa']);
        server.players['p0'] = (name: 'navis-cast-aaaaaaaa', key: 'k');
        for (var i = 1; i < 300; i++) {
          server.players['p$i'] = (name: 'other-${'x' * 300}-$i', key: 'k');
        }
        expect(await controller.sweepSessionKeys(id), isTrue);
        expect(server.players, hasLength(299));
        expect(await store.readSessionPlayers(id), isEmpty);
      });

      test('a recorded name whose row has no userName stays recorded and '
          'the sweep is false, so it is retried', () async {
        await store.writeSessionPlayers(id, ['navis-cast-aaaaaaaa']);
        server.players['p'] = (name: 'navis-cast-aaaaaaaa', key: 'k');
        server.playersWithoutOwner.add('p');
        expect(await controller.sweepSessionKeys(id), isFalse);
        expect(server.players.keys, ['p']);
        expect(await store.readSessionPlayers(id), ['navis-cast-aaaaaaaa']);
        server.playersWithoutOwner.clear(); // the server now names the owner
        expect(await controller.sweepSessionKeys(id), isTrue);
        expect(server.players, isEmpty);
        expect(await store.readSessionPlayers(id), isEmpty);
      });

      test(
        'a skipped name is kept while a deleted and an absent one go',
        () async {
          await store.writeSessionPlayers(id, [
            'navis-cast-b0b00001', // bob's
            'navis-cast-aaaaaaaa', // ours, deleted
            'navis-cast-0000dead', // not on the server
          ]);
          server.players['bobs'] = (name: 'navis-cast-b0b00001', key: 'k');
          server.playerOwners['bobs'] = 'bob';
          server.players['mine'] = (name: 'navis-cast-aaaaaaaa', key: 'k');
          expect(await controller.sweepSessionKeys(id), isTrue);
          expect(server.players.keys, ['bobs']);
          expect(await store.readSessionPlayers(id), ['navis-cast-b0b00001']);
        },
      );

      test(
        "S4: an old instance's revoke cannot drop a name a new one recorded",
        () async {
          final a = (await controller.mintSessionKey(id))!;
          final next = build();
          addTearDown(next.dispose);
          final gate = Completer<void>();
          store
            ..holdNextSessionRead = gate
            ..sessionReadReached = Completer<void>();
          final revoking = controller.revokeSessionKey(a);
          await store.sessionReadReached!.future; // its read of [a] is stale
          final minting = next.mintSessionKey(id);
          await Future<void>.delayed(const Duration(milliseconds: 150));
          gate.complete();
          await revoking;
          final b = (await minting)!;
          expect(await store.readSessionPlayers(id), [b.name]);
          expect(sessionPlayers(), [b.name]);
        },
      );

      test(
        'S6: the count is players actually deleted; failures stay recorded',
        () async {
          final a = (await controller.mintSessionKey(id))!;
          server.players['dup'] = (name: a.name, key: 'k2'); // same name twice
          expect(await controller.revokeCastKeys(id), 2);
          final b = (await controller.mintSessionKey(id))!;
          server.deleteStatus = 500;
          expect(await controller.revokeCastKeys(id), 0);
          expect(await store.readSessionPlayers(id), [b.name]);
          expect(sessionPlayers(), [b.name]);
          server.deleteStatus = null;
          expect(await controller.revokeCastKeys(id), 1);
          expect(await store.readSessionPlayers(id), isEmpty);
        },
      );

      test('N1: a session key never prints its key', () async {
        final minted = (await controller.mintSessionKey(id))!;
        expect('$minted', isNot(contains(minted.key)));
        expect('$minted', contains(minted.name));
      });

      test(
        'N2: a sweep that ends after dispose never writes the record',
        () async {
          await store.writeSessionPlayers(id, ['navis-cast-aaaaaaaa']);
          server.players['p'] = (name: 'navis-cast-aaaaaaaa', key: 'k');
          server.deleteStatus = 500; // the name would be written back
          server.latency = const Duration(milliseconds: 40);
          final sweeping = controller.sweepSessionKeys(id);
          await Future<void>.delayed(const Duration(milliseconds: 10));
          controller.dispose();
          await store.deleteAll(activeServerId: id); // the sign-out wipe
          final writes = store.sessionWrites;
          expect(await sweeping, isFalse);
          expect(store.sessionWrites, writes);
          expect(await store.readSessionPlayers(id), isEmpty);
        },
      );

      test(
        'N2: a revoke that ends after dispose never writes the record',
        () async {
          final minted = (await controller.mintSessionKey(id))!;
          server.latency = const Duration(milliseconds: 40);
          final revoking = controller.revokeSessionKey(minted);
          await Future<void>.delayed(const Duration(milliseconds: 10));
          controller.dispose();
          await store.deleteAll(activeServerId: id);
          final writes = store.sessionWrites;
          await revoking;
          expect(server.players, isEmpty); // the delete did go through
          expect(store.sessionWrites, writes);
          expect(await store.readSessionPlayers(id), isEmpty);
        },
      );

      test(
        'N2: a mint after dispose returns null and creates nothing',
        () async {
          controller.dispose();
          expect(await controller.mintSessionKey(id), isNull);
          expect(server.players, isEmpty);
          expect(store.sessionWrites, 0);
          expect(await store.readSessionPlayers(id), isEmpty);
        },
      );

      test(
        'N5: a hung beforeRevokeAll is capped and the revoke goes on',
        () async {
          await controller.mintSessionKey(id);
          final c = NavisCastApiKeyController(
            readServer: () async => config,
            store: store,
            beforeRevokeAll: () => Completer<void>().future,
            beforeRevokeTimeout: const Duration(milliseconds: 50),
          );
          addTearDown(c.dispose);
          expect(await c.revokeCastKeys(id), 1);
          expect(server.players, isEmpty);
        },
      );
    });

    test('no key, token or password reaches a log or an error', () async {
      final minted = (await controller.mintSessionKey(id))!;
      server.loginStatus = 500;
      await controller.revokeSessionKey(minted);
      await controller.sweepSessionKeys(id);
      Object? thrown;
      try {
        await controller.revokeCastKeys(id);
      } on Object catch (error) {
        thrown = error;
      }
      server.loginStatus = null;
      server.createStatus = 500;
      await controller.mintSessionKey(id);
      final logs = AppLogger.redactedRecentLogs(header: const []);
      for (final secret in [...FakeNavidrome.secrets, minted.key]) {
        expect(logs, isNot(contains(secret)));
        expect('$thrown', isNot(contains(secret)));
      }
    });
  });
}

class _FailingSessionStore extends CloneDiagnosticsCastApiKeyStore {
  @override
  Future<void> writeSessionPlayers(String serverId, List<String> names) async =>
      throw const CredentialWriteException();
}
