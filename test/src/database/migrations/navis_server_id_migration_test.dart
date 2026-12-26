import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../../helpers/test_database.dart';

const _tables = ['songs', 'albums', 'artists', 'playlists'];

void main() {
  String server(int id, {String key = ''}) =>
      'INSERT INTO server_config (id, url, username, api_version, id_key) '
      "VALUES ($id, 'https://h$id.example', 'u', '1.16.1', '$key')";

  /// One row per table, plus a device playlist. `server_id` is not named, so
  /// these are also the writes 1.5.5 makes.
  List<String> library(String tag) => [
    "INSERT INTO artists (id, name) VALUES ('ar$tag', 'n')",
    'INSERT INTO albums (id, name, artist_id, song_count, max_song_count) '
        "VALUES ('al$tag', 'n', 'ar$tag', 2, 9)",
    'INSERT INTO songs (id, title, album_id, artist_id) '
        "VALUES ('s$tag', 't', 'al$tag', 'ar$tag')",
    "INSERT INTO playlists (id, name, is_local) VALUES ('pl$tag', 'n', 0)",
    "INSERT INTO playlists (id, name, is_local) VALUES ('local:$tag', 'n', 1)",
  ];

  void onFile(File file, List<String> statements) {
    final raw = sqlite3.open(file.path);
    registerSearchFoldFunction(raw);
    try {
      raw.execute('PRAGMA foreign_keys = ON');
      statements.forEach(raw.execute);
    } finally {
      raw.close();
    }
  }

  /// A current file holding [statements], made a schema 143 file again.
  Future<File> fixture(List<String> statements) async {
    final directory = await Directory.systemTemp.createTemp('navis_v144_');
    addTearDown(() => directory.delete(recursive: true));
    final file = File(p.join(directory.path, 'fixture.sqlite'));
    final seed = createTestDatabase(file: file);
    await seed.customSelect('SELECT 1').get();
    await seed.close();
    onFile(file, [
      for (final table in _tables)
        if (_hasColumn(file, table)) 'ALTER TABLE $table DROP COLUMN server_id',
      ...statements,
      'PRAGMA user_version = 143',
    ]);
    return file;
  }

  /// `table|id|server_id` for every library row.
  Future<List<String>> owners(File file) async {
    final db = createTestDatabase(file: file);
    try {
      expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
      return [
        for (final table in _tables)
          for (final row
              in await db
                  .customSelect('SELECT id, server_id FROM $table ORDER BY id')
                  .get())
            '$table|${row.data['id']}|${row.data['server_id']}',
      ];
    } finally {
      await db.close();
    }
  }

  List<String> owned(String tag, int? id) => [
    'songs|s$tag|$id',
    'albums|al$tag|$id',
    'artists|ar$tag|$id',
    'playlists|local:$tag|null',
    'playlists|pl$tag|$id',
  ];

  test('143 to 144 gives every server row to the server, once', () async {
    final file = await fixture([server(7), ...library('1')]);

    expect(await owners(file), unorderedEquals(owned('1', 7)));

    // A second profile's rows are not touched by a repeat.
    onFile(file, [
      server(9, key: 'bbbbbbbb'),
      ...library('2'),
      for (final table in _tables)
        "UPDATE $table SET server_id = 9 WHERE id IN ('s2', 'al2', 'ar2', 'pl2')",
      'PRAGMA user_version = 143',
    ]);
    expect(
      await owners(file),
      unorderedEquals([...owned('1', 7), ...owned('2', 9)]),
    );
  });

  test('an upgraded file matches a fresh one', () async {
    Future<List<String>> shape(File file) async {
      final db = createTestDatabase(file: file);
      try {
        return [
          for (final table in _tables)
            for (final pragma in ['table_info', 'foreign_key_list'])
              for (final row
                  in await db.customSelect('PRAGMA $pragma($table)').get())
                if (pragma == 'foreign_key_list' &&
                    row.data['table'] == 'server_config')
                  '$table|${row.data['from']}|${row.data['on_delete']}'
                else if (row.data['name'] == 'server_id')
                  '$table|${row.data['type']}|${row.data['notnull']}',
        ];
      } finally {
        await db.close();
      }
    }

    final upgraded = await shape(await fixture(const []));
    final directory = await Directory.systemTemp.createTemp('navis_v144f_');
    addTearDown(() => directory.delete(recursive: true));
    final fresh = await shape(File(p.join(directory.path, 'fresh.sqlite')));

    expect(upgraded, fresh);
    expect(fresh, [
      for (final table in _tables) ...[
        '$table|INTEGER|0',
        '$table|server_id|RESTRICT',
      ],
    ]);
  });

  test('without a server row the rows stay ownerless', () async {
    final file = await fixture(library('1'));

    expect(await owners(file), unorderedEquals(owned('1', null)));
  });

  test(
    'a failure after the step leaves 143 and the next open repeats',
    () async {
      final file = await fixture([
        server(7),
        ...library('1'),
        'CREATE TRIGGER inject_failure BEFORE INSERT ON app_settings '
            "BEGIN SELECT RAISE(ABORT, 'injected'); END",
      ]);

      await expectLater(owners(file), throwsA(anything));
      for (final table in _tables) {
        expect(_hasColumn(file, table), isFalse, reason: table);
      }
      onFile(file, ['DROP TRIGGER inject_failure']);

      expect(await owners(file), unorderedEquals(owned('1', 7)));
    },
  );

  // 1.5.5 writes its own schema number (122) over ours, so the next update
  // runs every step from 123 again, on a file that already has them.
  test('to 1.5.5 and back keeps the library and owns every row', () async {
    final file = await fixture([server(7), ...library('1')]);
    await owners(file);
    onFile(file, [
      "UPDATE app_settings SET now_playing_layout = 'immersive', "
          "mini_player_art_shape = 'circle'",
      'INSERT INTO parent_moves (parent_type, old_id, song_id, target_id) '
          "VALUES ('album', 'al1', 's1', 'next')",
      // 1.5.5: its version, then writes that know no server_id.
      'PRAGMA user_version = 122',
      ...library('2'),
    ]);

    expect(
      await owners(file),
      unorderedEquals([...owned('1', 7), ...owned('2', 7)]),
    );
    final raw = sqlite3.open(file.path);
    try {
      expect(raw.userVersion, NavisDatabase.currentSchemaVersion);
      expect(
        raw
            .select(
              'SELECT now_playing_layout, mini_player_art_shape '
              'FROM app_settings',
            )
            .single
            .values,
        ['immersive', 'circle'],
      );
      expect(raw.select('SELECT * FROM parent_moves'), hasLength(1));
      expect(
        raw
            .select("SELECT max_song_count FROM albums WHERE id = 'al1'")
            .single
            .values,
        [9],
      );
    } finally {
      raw.close();
    }

    // 1.5.5 wipes (library first, then the server row) and signs in again.
    onFile(file, [
      'PRAGMA user_version = 122',
      'DELETE FROM parent_moves',
      for (final table in _tables) 'DELETE FROM $table',
      'DELETE FROM server_config',
      'INSERT INTO server_config (url, username, api_version) '
          "VALUES ('https://new.example', 'u', '1.16.1')",
      ...library('3'),
    ]);

    // AUTOINCREMENT: the new row is not 7 again.
    expect(await owners(file), unorderedEquals(owned('3', 8)));
  });
}

bool _hasColumn(File file, String table) {
  final raw = sqlite3.open(file.path);
  try {
    return raw
        .select('PRAGMA table_info($table)')
        .any((row) => row['name'] == 'server_id');
  } finally {
    raw.close();
  }
}
