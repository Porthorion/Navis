import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/features/casting/data/navidrome_native_client.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:navis/src/utils/lan_http.dart';

import 'fake_navidrome.dart';

void main() {
  late FakeNavidrome server;
  setUp(() async => server = await FakeNavidrome.start());
  tearDown(() => server.close());

  test('private-range table covers the allowed networks and nothing else', () {
    for (final ip in [
      '127.0.0.1',
      '10.1.2.3',
      '172.16.0.1',
      '172.31.255.255',
      '192.168.1.5',
      '169.254.9.9',
      '100.64.0.1',
      '100.127.255.255',
      '::1',
      'fd12:3456::1',
      'fc00::1',
      'fe80::1',
      '::ffff:192.168.1.5',
    ]) {
      expect(
        isPrivateLanAddress(InternetAddress(ip), includeCgnat: true),
        isTrue,
        reason: ip,
      );
    }
    for (final ip in [
      '8.8.8.8',
      '172.15.0.1',
      '172.32.0.1',
      '100.63.0.1',
      '100.128.0.1',
      '192.169.0.1',
      '2001:4860::1',
      'fe00::1',
      '::ffff:8.8.8.8',
    ]) {
      expect(
        isPrivateLanAddress(InternetAddress(ip), includeCgnat: true),
        isFalse,
        reason: ip,
      );
    }
  });

  test(
    'login, create and delete use the recorded protocol and the app UA',
    () async {
      final client = NavidromeNativeClient();
      final jwt = await client.login(
        server.base,
        FakeNavidrome.username,
        FakeNavidrome.password,
      );
      expect(jwt, FakeNavidrome.jwt);
      final id = await client.createPlayer(
        server.base,
        jwt,
        name: 'Navis cast abcd1234',
        apiKey: 'nds_${'a' * 22}',
      );
      await client.deletePlayer(server.base, jwt, id);
      await client.deletePlayer(server.base, jwt, id); // already gone: fine
      expect(server.requestPaths, [
        'POST /auth/login',
        'POST /api/player',
        'DELETE /api/player/$id',
        'DELETE /api/player/$id',
      ]);
      for (final r in server.requests) {
        expect(r.headers['user-agent'], AppConstants.userAgent);
      }
      expect(server.requests[1].headers['x-nd-authorization'], 'Bearer $jwt');
      expect(
        server.requests[0].headers.containsKey('x-nd-authorization'),
        isFalse,
      );
    },
  );

  test('a wrong password is a 401 failure', () async {
    await expectLater(
      NavidromeNativeClient().login(server.base, 'alice', 'wrong'),
      throwsA(
        isA<CastApiKeyException>().having((e) => e.status, 'status', 401),
      ),
    );
  });

  test('a server under a path prefix keeps the prefix', () async {
    final prefixed = await FakeNavidrome.start(prefix: '/music');
    addTearDown(prefixed.close);
    await NavidromeNativeClient().login(
      prefixed.base,
      FakeNavidrome.username,
      FakeNavidrome.password,
    );
    expect(prefixed.requestPaths, ['POST /auth/login']);
  });

  test('proxy basic auth in the URL becomes a header, never the URI', () async {
    final base = server.base.replace(userInfo: 'proxy:p%40ss');
    await NavidromeNativeClient().login(base, 'alice', FakeNavidrome.password);
    expect(
      server.requests.single.headers['authorization'],
      startsWith('Basic '),
    );
  });

  test('verifyApiKey maps ok, 44 and other answers', () async {
    final client = NavidromeNativeClient();
    final jwt = await client.login(
      server.base,
      'alice',
      FakeNavidrome.password,
    );
    final key = 'nds_${'b' * 22}';
    expect(await client.verifyApiKey(server.base, key), ApiKeyCheck.rejected);
    await client.createPlayer(server.base, jwt, name: 'n', apiKey: key);
    expect(await client.verifyApiKey(server.base, key), ApiKeyCheck.ok);
    final ping = server.requests.last.path;
    expect(ping, isNot(contains('u=')));
    expect(ping, isNot(contains('&t=')));
    expect(ping, contains('apiKey=$key'));
    await server.close();
    expect(
      await client.verifyApiKey(server.base, key),
      ApiKeyCheck.unreachable,
    );
  });

  test('plain http to a non-private peer sends nothing', () async {
    final client = NavidromeNativeClient(isPrivate: (_) => false);
    await expectLater(
      client.login(server.base, 'alice', FakeNavidrome.password),
      throwsA(
        isA<CastApiKeyException>().having(
          (e) => e.isInsecureHost,
          'insecure',
          isTrue,
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.requests, isEmpty);
  });

  test('redirects are never followed', () async {
    server.loginStatus = 302;
    await expectLater(
      NavidromeNativeClient().login(
        server.base,
        'alice',
        FakeNavidrome.password,
      ),
      throwsA(
        isA<CastApiKeyException>().having((e) => e.status, 'status', 302),
      ),
    );
    expect(server.requestPaths, ['POST /auth/login']);
  });

  test('failures never carry the URI, key or password', () async {
    final dead = server.base;
    await server.close();
    final key = 'nds_${'c' * 22}';
    final client = NavidromeNativeClient();
    final errors = <Object>[];
    try {
      await client.login(dead, 'alice', FakeNavidrome.password);
    } on Object catch (e) {
      errors.add(e);
    }
    expect(errors.single, isA<CastApiKeyException>());
    expect(await client.verifyApiKey(dead, key), ApiKeyCheck.unreachable);
    final text = errors.single.toString();
    expect(text, isNot(contains('127.0.0.1')));
    expect(text, isNot(contains(FakeNavidrome.password)));
  });
}
