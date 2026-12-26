import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/source_id.dart';

void main() {
  test('a new id key is eight characters from a-z2-7', () {
    final random = Random(1);
    final keys = {for (var i = 0; i < 500; i++) newIdKey(random)};

    expect(keys, hasLength(500));
    expect(keys, everyElement(matches(RegExp(r'^[a-z2-7]{8}$'))));
    // Both ends of the alphabet are reachable.
    expect(keys.join().split('').toSet(), hasLength(32));
  });

  test('parseSourceId splits at the last ~ only before a known key', () {
    // The unkeyed profile is in the set too, as `''`.
    const keys = {'', 'key'};
    for (final (id, rawId, idKey) in [
      ('12', '12', ''),
      ('al-12', 'al-12', ''),
      ('a~b', 'a~b', ''),
      ('a~b~key', 'a~b', 'key'),
      ('~key', '', 'key'),
      ('key~', 'key~', ''),
      ('', '', ''),
    ]) {
      expect(parseSourceId(id, keys), (rawId: rawId, idKey: idKey), reason: id);
    }
  });
}
