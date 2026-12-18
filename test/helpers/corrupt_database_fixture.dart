import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

/// Builds damaged SQLite files in tests. No binary fixtures live in git.
const _rows = 3000;

({int root, int pageSize}) _pageOf(File file, String type, String name) {
  final db = sqlite3.open(file.path);
  try {
    final root =
        db.select(
              'SELECT rootpage FROM sqlite_master WHERE type = ? AND name = ?',
              [type, name],
            ).first['rootpage']
            as int;
    final pageSize = db.select('PRAGMA page_size').first['page_size'] as int;
    return (root: root, pageSize: pageSize);
  } finally {
    db.close();
  }
}

void _overwritePage(File file, int root, int pageSize) {
  final raf = file.openSync(mode: FileMode.append);
  try {
    raf.setPositionSync((root - 1) * pageSize);
    raf.writeFromSync(List.filled(pageSize, 0xAB));
  } finally {
    raf.closeSync();
  }
}

/// A healthy database holding [_rows] rows in `items` (indexed on `name`),
/// checkpointed so everything is in the main file.
File healthyDatabase(File file) {
  final db = sqlite3.open(file.path);
  try {
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('CREATE TABLE items (id INTEGER PRIMARY KEY, name TEXT)');
    db.execute('CREATE INDEX idx_items_name ON items(name)');
    db.execute('BEGIN');
    for (var i = 0; i < _rows; i++) {
      db.execute('INSERT INTO items (name) VALUES (?)', ['name number $i']);
    }
    db.execute('COMMIT');
    db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
  } finally {
    db.close();
  }
  return file;
}

/// Overwrites the root page of [table]. Without real rows a query would not
/// fail, so the table must hold some (see [healthyDatabase]).
void garbagePage(File file, String table) {
  final page = _pageOf(file, 'table', table);
  _overwritePage(file, page.root, page.pageSize);
}

/// Damages only the root page of [index]: `quick_check` misses it.
void indexOnly(File file, String index) {
  final page = _pageOf(file, 'index', index);
  _overwritePage(file, page.root, page.pageSize);
}

/// Overwrites the first 100 bytes, header included.
void notADatabase(File file) {
  final raf = file.openSync(mode: FileMode.append);
  try {
    raf.setPositionSync(0);
    raf.writeFromSync(List.filled(100, 0xAB));
  } finally {
    raf.closeSync();
  }
}

/// Cuts the file to a third.
void truncated(File file) {
  final raf = file.openSync(mode: FileMode.append);
  try {
    raf.truncateSync(file.lengthSync() ~/ 3);
  } finally {
    raf.closeSync();
  }
}
