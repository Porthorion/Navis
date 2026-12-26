import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/providers/app_providers.dart';

SubsonicApiClient _client() => SubsonicApiClient(
  baseUrl: 'https://example.test',
  authConfig: const SubsonicAuthConfig(
    username: 'fixture',
    password: 'fixture',
    apiVersion: '1.16.1',
  ),
  enableLogging: false,
);

void main() {
  test('follows the client, without any other override', () async {
    var client = _client();
    final container = ProviderContainer(
      overrides: [subsonicApiProvider.overrideWith((ref) => client)],
    );
    addTearDown(container.dispose);
    expect(container.read(sourceForProvider)('12')?.api, same(client));

    client = _client();
    container.invalidate(subsonicApiProvider);
    expect(container.read(sourceForProvider)('12')?.api, same(client));

    var builds = 0;
    container.listen(sourceForProvider, (_, _) => builds++);
    client = _client();
    container.invalidate(subsonicApiProvider);
    await container.pump();
    expect(builds, 1);
    expect(container.read(sourceForProvider)('12')?.api, same(client));
  });
}
