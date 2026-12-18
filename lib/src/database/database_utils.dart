import 'dart:io';

import 'package:collection/collection.dart';

/// Splits [items] into pages bounded by [size].
Iterable<List<T>> chunked<T>(List<T> items, int size) sync* {
  if (size <= 0) throw ArgumentError.value(size, 'size', 'Must be positive');
  for (var offset = 0; offset < items.length; offset += size) {
    yield items.sublist(offset, (offset + size).clamp(0, items.length));
  }
}

/// Whether a SQLite result code, extended or primary, means a damaged file:
/// SQLITE_CORRUPT (11) or SQLITE_NOTADB (26). An allowlist: no other code is
/// ever corruption.
bool isCorruptResultCode(int? code) =>
    code != null && ((code & 0xff) == 26 || (code & 0xff) == 11);

final List<int> _sqliteHeader = [...'SQLite format 3'.codeUnits, 0];

/// Whether [file] can be read and does not start with the SQLite header. iOS
/// data protection makes a healthy file unreadable before first unlock, which
/// can surface as NOTADB, so an unreadable file is never proven damaged.
Future<bool> isReadableWithoutSqliteHeader(File file) async {
  try {
    final handle = await file.open();
    try {
      return !const ListEquality<int>().equals(
        await handle.read(16),
        _sqliteHeader,
      );
    } finally {
      await handle.close();
    }
  } on Object {
    return false;
  }
}
