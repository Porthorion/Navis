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

/// The id the app holds for [rawId] of the profile with [idKey].
String joinSourceId(String rawId, String idKey) =>
    idKey.isEmpty ? rawId : '$rawId~$idKey';

/// Splits [id] at the last `~`. The tail is a profile's key only if it is a
/// non-empty one of [knownKeys]; else the whole text is a raw id of the
/// unkeyed profile.
({String rawId, String idKey}) parseSourceId(String id, Set<String> knownKeys) {
  final at = id.lastIndexOf('~');
  final key = at < 0 ? '' : id.substring(at + 1);
  return key.isNotEmpty && knownKeys.contains(key)
      ? (rawId: id.substring(0, at), idKey: key)
      : (rawId: id, idKey: '');
}
