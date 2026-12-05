import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/http_client_factory.dart';
import 'package:navis/src/api/models/server_capabilities.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/utils/constants.dart';
import 'package:uuid/uuid.dart';

import 'fake_navidrome.dart';

void main() {
  test('the API-key signer emits only apiKey, v, c and f', () {
    final query = buildSubsonicApiKeyQuery('nds_k', '1.16.1');
    expect(query.keys.toSet(), {'apiKey', 'v', 'c', 'f'});
    expect(query['apiKey'], 'nds_k');
  });

  test('the token signer still sends u, t and s and no apiKey', () {
    final query = buildSubsonicAuthQuery(
      const SubsonicAuthConfig(
        username: 'alice',
        password: 'pw',
        apiVersion: '1.16.1',
      ),
      const Uuid(),
    );
    expect(query.keys, containsAll(['u', 't', 's', 'v', 'c', 'f']));
    expect(query.containsKey('apiKey'), isFalse);
  });

  test('apiKeyAuthentication is read from the stored capabilities', () {
    expect(
      ServerCapabilities.supportsApiKeyAuthenticationIn(
        FakeNavidrome.capabilitiesJson(),
      ),
      isTrue,
    );
    for (final other in [null, '', 'not json', '[]', '{"extensions":[]}']) {
      expect(ServerCapabilities.supportsApiKeyAuthenticationIn(other), isFalse);
    }
  });

  test('the shared client factory sends the app User-Agent', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    String? seen;
    server.listen((r) {
      seen = r.headers.value(HttpHeaders.userAgentHeader);
      r.response.close();
    });
    final client = createNavisHttpClient();
    final request = await client.getUrl(
      Uri.parse('http://127.0.0.1:${server.port}/'),
    );
    await (await request.close()).drain<void>();
    client.close(force: true);
    expect(seen, AppConstants.userAgent);
  });
}
