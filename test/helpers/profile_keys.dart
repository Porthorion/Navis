/// The two getters `sourceOf` reads, for a Mock or Fake client: the unkeyed
/// profile and no other, until a test sets them.
mixin ProfileKeys {
  String idKey = '';
  Set<String> knownIdKeys = const {};
}
