import 'package:navis/src/api/subsonic_error.dart';

/// Reads every page of a list and joins them by id. Only an empty page ends it:
/// a server may give smaller pages than [pageSize] asks for. A page without a
/// new id (a server that ignores the offset), an item without an id or a failed
/// page throws, so a cut list does not pass for the whole one. A list that
/// changes while it is read can still miss an item: absence proves nothing. An
/// item added meanwhile can leave the last page with only known ids; the call
/// then fails and can be repeated.
Future<List<T>> joinPages<T>(
  Future<List<T>> Function(int size, int offset) fetch,
  String Function(T item) idOf,
  int pageSize,
) async {
  final items = <String, T>{};
  var offset = 0;
  while (true) {
    final page = await fetch(pageSize, offset);
    if (page.isEmpty) return items.values.toList(growable: false);
    final known = items.length;
    for (final item in page) {
      final id = idOf(item);
      if (id.trim().isEmpty) {
        throw const SubsonicIncompleteResponseException(
          'An item in the list has no id.',
        );
      }
      items.putIfAbsent(id, () => item);
    }
    if (items.length == known) {
      throw const SubsonicIncompleteResponseException(
        'The server repeated a page of the list.',
      );
    }
    offset += page.length;
  }
}
