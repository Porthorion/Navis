import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/source_for.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';

void main() {
  SubsonicApiClient client({String idKey = '', Set<String> known = const {}}) =>
      SubsonicApiClient(
        baseUrl: 'https://example.test',
        authConfig: const SubsonicAuthConfig(
          username: 'fixture',
          password: 'fixture',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
        idKey: idKey,
        readKnownIdKeys: () => known,
      );
  const keys = {'aaaaaaaa', 'bbbbbbbb'};

  // (id, key of the connected profile, whether that client owns it)
  for (final (id, idKey, owned) in [
    ('12', '', true),
    ('a~b', '', true),
    ('12~aaaaaaaa', 'aaaaaaaa', true),
    ('12~bbbbbbbb', '', false),
    ('12~bbbbbbbb', 'aaaaaaaa', false),
    ('12~removedk', '', true),
    ('12', 'aaaaaaaa', false),
    ('local:x', '', false),
  ]) {
    test('$id for the profile "$idKey" is ${owned ? 'its own' : 'not'}', () {
      // An unknown tail stays part of the raw id.
      final known = id.endsWith('removedk') ? <String>{} : keys;
      final api = client(idKey: idKey, known: known);
      expect(sourceOf(id, api: api), owned ? same(api) : null);
    });
  }

  test("a removed profile's known key has no source", () {
    expect(sourceOf('12~removedk', api: client(known: {'removedk'})), isNull);
  });

  test('the keys come from the client itself', () {
    final api = client(idKey: 'aaaaaaaa', known: keys);
    expect(sourceOf('12~aaaaaaaa', api: api), same(api));
    expect(sourceOf('12', api: api), isNull);
  });

  test('no client, no source', () {
    expect(sourceOf('12', api: null), isNull);
  });
}
