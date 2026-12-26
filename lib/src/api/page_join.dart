/// Reads every page of a list and joins them by id. It ends on a short page or
/// on one without a new id (a server that ignores the offset). A failed page
/// throws, so a partial list never passes for the whole one.
Future<List<T>> joinPages<T>(
  Future<List<T>> Function(int size, int offset) fetch,
  String Function(T item) idOf,
  int pageSize,
) async {
  final items = <String, T>{};
  var offset = 0;
  while (true) {
    final page = await fetch(pageSize, offset);
    final known = items.length;
    for (final item in page) {
      items.putIfAbsent(idOf(item), () => item);
    }
    if (page.length < pageSize || items.length == known) {
      return items.values.toList(growable: false);
    }
    offset += page.length;
  }
}
