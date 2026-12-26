import 'dart:math';

/// The `id_key` of a server profile that is not the unkeyed one: eight
/// characters from `a-z2-7`.
String newIdKey(Random random) {
  const alphabet = 'abcdefghijklmnopqrstuvwxyz234567';
  return String.fromCharCodes([
    for (var i = 0; i < 8; i++)
      alphabet.codeUnitAt(random.nextInt(alphabet.length)),
  ]);
}
