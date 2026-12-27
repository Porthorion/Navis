import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/providers/app_providers.dart';

SubsonicApiClient _client({Set<String>? keys}) => SubsonicApiClient(
  idKey: '',
  baseUrl: 'https://example.test',
  authConfig: const SubsonicAuthConfig(
    username: 'fixture',
    password: 'fixture',
    apiVersion: '1.16.1',
  ),
  enableLogging: false,
  readKnownIdKeys: keys == null ? null : () => keys,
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

  test('a key added after the build is honoured by the same function', () {
    final keys = <String>{};
    final client = _client(keys: keys);
    final container = ProviderContainer(
      overrides: [subsonicApiProvider.overrideWithValue(client)],
    );
    addTearDown(container.dispose);
    var builds = 0;
    container.listen(sourceForProvider, (_, _) => builds++);
    final sourceFor = container.read(sourceForProvider);
    expect(sourceFor('12~bbbbbbbb')?.api, same(client));

    keys.add('bbbbbbbb');

    expect(sourceFor('12~bbbbbbbb'), isNull);
    expect(container.read(subsonicApiProvider), same(client));
    expect(builds, 0);
  });
}
