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

  // (id, key of the connected profile, raw id or null for no source)
  for (final (id, idKey, rawId) in [
    ('12', '', '12'),
    ('a~b', '', 'a~b'),
    ('12~aaaaaaaa', 'aaaaaaaa', '12'),
    ('12~bbbbbbbb', '', null),
    ('12~bbbbbbbb', 'aaaaaaaa', null),
    ('12~removedk', '', '12~removedk'),
    ('12', 'aaaaaaaa', null),
    ('local:x', '', null),
  ]) {
    test('$id for the profile "$idKey" gives $rawId', () {
      // An unknown tail stays part of the raw id.
      final known = id.endsWith('removedk') ? <String>{} : keys;
      final api = client(idKey: idKey, known: known);
      final source = sourceOf(id, api: api);
      expect(source?.rawId, rawId);
      expect(source?.api, rawId == null ? null : same(api));
    });
  }

  test("a removed profile's known key has no source", () {
    expect(sourceOf('12~removedk', api: client(known: {'removedk'})), isNull);
  });

  test('the keys come from the client itself', () {
    final api = client(idKey: 'aaaaaaaa', known: keys);
    expect(sourceOf('12~aaaaaaaa', api: api)?.rawId, '12');
    expect(sourceOf('12', api: api), isNull);
  });

  test('no client, no source', () {
    expect(sourceOf('12', api: null), isNull);
  });
}
