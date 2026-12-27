import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// An `ext-deezer-*` id built here names a row of one server's catalogue, so it
// carries that server's key before it is compared or opened.
void main() {
  test('every built remote Deezer id gets the server key', () {
    final call = RegExp(r'(?<!String )\bremoteDeezer(Album|Artist|Song)Id\(');
    final keyed = RegExp(r'(joinSourceId|fullId)\(\s*$');
    final bare = <String>[];
    var calls = 0;
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      for (final match in call.allMatches(source)) {
        calls++;
        if (!keyed.hasMatch(source.substring(0, match.start))) {
          bare.add('${file.path}: ${match[0]}');
        }
      }
    }
    expect(calls, greaterThan(5));
    expect(bare, isEmpty);
  });
}
