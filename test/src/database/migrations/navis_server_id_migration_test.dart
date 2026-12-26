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

  /// A current file holding [statements], made a schema [version] file again
  /// if that is older.
  Future<File> fixture(List<String> statements, {int version = 143}) async {
    final directory = await Directory.systemTemp.createTemp('navis_v144_');
    addTearDown(() => directory.delete(recursive: true));
    final file = File(p.join(directory.path, 'fixture.sqlite'));
    final seed = createTestDatabase(file: file);
    await seed.customSelect('SELECT 1').get();
    await seed.close();
    onFile(file, [
      for (final table in _tables)
        if (version < 144 && _hasColumn(file, table))
          'ALTER TABLE $table DROP COLUMN server_id',
      ...statements,
      if (version < 144) 'PRAGMA user_version = $version',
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
    final file = await fixture([
      server(7),
      ...library('1'),
      "UPDATE songs SET starred = 1, user_rating = 4 WHERE id = 's1'",
      "UPDATE albums SET starred = 1, user_rating = 5 WHERE id = 'al1'",
      "UPDATE artists SET starred = 1 WHERE id = 'ar1'",
    ]);

    expect(await owners(file), unorderedEquals(owned('1', 7)));
    // The server's own rows: the upgrade keeps their likes and ratings.
    final upgraded = sqlite3.open(file.path);
    try {
      expect(
        upgraded
            .select(
              'SELECT starred, user_rating FROM songs UNION ALL '
              'SELECT starred, user_rating FROM albums UNION ALL '
              'SELECT starred, NULL FROM artists',
            )
            .map((row) => row.values),
        [
          [1, 4],
          [1, 5],
          [1, null],
        ],
      );
    } finally {
      upgraded.close();
    }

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

  group('1.5.5 wipes a schema 144 file, with foreign keys on', () {
    // v1.5.5 `ServerDataResetService.reset`, in its order and in one
    // transaction; `clearServer` follows outside it.
    final reset155 = [
      'BEGIN',
      for (final table in [
        'library_sync_work',
        'library_sync_local_mutations',
        'library_sync_candidate_songs',
        'library_sync_candidate_albums',
        'library_sync_candidate_artists',
        'listenbrainz_feedback_queue',
        'scrobble_queue',
        'star_sync_queue',
        'download_queue',
        'play_queue_items',
        'play_queue',
        'match_flow_songs',
        'match_flows',
        'playlist_songs',
        'playlists',
        'local_radio_stations',
        'play_history',
        'recent_searches',
        'album_info_cache',
        'external_lyrics_cache',
        'listenbrainz_weekly_cache',
        'network_usage_events',
        'entity_identity_aliases',
        'parent_moves',
        'cached_tracks',
        'song_genre_index',
        'songs',
        'albums',
        'artists',
        'library_sync_state',
      ])
        'DELETE FROM $table',
      'UPDATE server_config SET last_synced = NULL, last_full_synced = NULL',
      'COMMIT',
    ];
    const clearServer = 'DELETE FROM server_config';

    Future<File> ownedFile() => fixture([
      server(7),
      ...library('1'),
      for (final table in ['songs', 'albums', 'artists'])
        'UPDATE $table SET server_id = 7',
      'UPDATE playlists SET server_id = 7 WHERE is_local = 0',
    ], version: NavisDatabase.currentSchemaVersion);

    test('the whole wipe goes through, and so does the next sign-in', () async {
      final file = await ownedFile();

      // v1.5.5 `saveServer` deletes before it inserts.
      onFile(file, [...reset155, clearServer, clearServer, server(8)]);

      expect(await owners(file), isEmpty);
    });

    test('a rolled-back reset leaves the server row with its rows, and the '
        'next wipe goes through', () async {
      final file = await ownedFile();
      final before = await owners(file);
      onFile(file, [...reset155.take(reset155.length - 1), 'ROLLBACK']);

      // 1.5.5 goes on to delete the server row. RESTRICT refuses.
      expect(
        () => onFile(file, [clearServer]),
        throwsA(
          isA<SqliteException>().having(
            (error) => error.message,
            'message',
            contains('FOREIGN KEY'),
          ),
        ),
      );
      expect(await owners(file), before);

      onFile(file, [...reset155, clearServer]);
      expect(await owners(file), isEmpty);
    });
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
