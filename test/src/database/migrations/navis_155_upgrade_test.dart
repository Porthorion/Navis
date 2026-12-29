import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/cache/data/library_cache_reset_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../../helpers/expect_owned.dart';
import '../../../helpers/test_database.dart';

/// A database written by 1.5.5 (schema 122 plus `parent_moves` and
/// `albums.max_song_count`, filled) upgrades to the newest schema and then
/// goes through the library reset a minor upgrade runs. A 1.5.6 file is the
/// same plus the two `artists` columns, already filled.
void main() {
  for (final release in ['1.5.5', '1.5.6']) {
    test(
      'a $release library upgrades with every like, rating and held item',
      () async {
        await upgrade(with156Artists: release == '1.5.6');
      },
    );
  }
}

Future<void> upgrade({required bool with156Artists}) async {
  final directory = await Directory.systemTemp.createTemp('navis_155_');
  addTearDown(() => directory.delete(recursive: true));
  final file = File(p.join(directory.path, 'fixture.sqlite'));
  final raw = sqlite3.open(file.path);
  registerSearchFoldFunction(raw);
  raw
    ..execute(File('test/fixtures/navis_155_database.sql').readAsStringSync())
    // The fixture has no server playlist, and it must get an owner too.
    ..execute(
      "INSERT INTO playlists (id, name, is_local) VALUES ('mix', 'n', 0)",
    )
    ..execute('PRAGMA user_version = 122');
  const artists = '[{"id":"ar","name":"One"},{"id":"ar2","name":"Two"}]';
  if (with156Artists) {
    raw
      ..execute('ALTER TABLE songs ADD COLUMN artists TEXT')
      ..execute(
        'ALTER TABLE library_sync_candidate_songs ADD COLUMN artists TEXT',
      )
      ..execute("UPDATE songs SET artists = '$artists' WHERE id = 'rated'");
  }
  raw.close();

  var db = createTestDatabase(file: file);
  Future<List<String>> rows(String sql) async => [
    for (final row in await db.customSelect(sql).get())
      row.data.values.join('|'),
  ];
  const hiddenSongs = ['hidden-liked|1|null|1', 'hidden-rated|0|3|1'];
  const heldAlbums = ['held|1|null|1', 'held-rated|0|5|1'];
  // What the reset may not touch: the server cannot give it back.
  Future<void> expectChoices({required bool reset}) async {
    expect(
      await rows(
        'SELECT id, starred IS NOT NULL, user_rating, '
        'server_deleted_at IS NOT NULL FROM songs '
        'WHERE starred IS NOT NULL OR user_rating > 0 ORDER BY id',
      ),
      // A live one stays too: it may be gone without Navis knowing (#1501).
      [...hiddenSongs, 'rated|0|4|0'],
    );
    expect(
      await rows(
        'SELECT id, starred IS NOT NULL, user_rating, is_provisional, '
        'catalog_availability '
        'FROM albums WHERE starred IS NOT NULL OR user_rating > 0 '
        'ORDER BY id',
      ),
      // The mark keeps a like from moving to a twin by name (#1496).
      reset
          ? [
              for (final album in ['a|1|4|1', 'big|1|null|1', ...heldAlbums])
                '$album|pendingRebuild',
            ]
          : [
              for (final album in ['a|1|4|0', 'big|1|null|0', ...heldAlbums])
                '$album|null',
            ],
    );
    expect(
      await rows(
        'SELECT id, is_provisional, catalog_availability FROM artists '
        'WHERE starred IS NOT NULL ORDER BY id',
      ),
      ['held-ar|1|${reset ? 'pendingRebuild' : null}'],
    );
    expect(
      await rows(
        'SELECT entity_type, old_id, disposition '
        'FROM library_recovery_review ORDER BY entity_type, old_id',
      ),
      [
        'album|held|pending',
        'album|held-rated|keptForLater',
        'artist|held-ar|pending',
        'song|hidden-liked|pending',
      ],
    );
    expect(
      await rows(
        'SELECT item_type, item_id, action, operation '
        'FROM star_sync_queue ORDER BY item_id',
      ),
      ['album|a|star|star', 'song|rated|4|rating'],
    );
    expect(
      await rows(
        'SELECT entity_type, entity_id, operation '
        'FROM library_sync_local_mutations',
      ),
      ['song|rated|rating'],
    );
    expect(await rows('SELECT * FROM parent_moves ORDER BY song_id'), [
      'album|big|s1|next|0',
      'album|big|s2|next|1',
    ]);
    expect(await rows('PRAGMA integrity_check'), ['ok']);
    expect(await rows('PRAGMA foreign_key_check'), isEmpty);
  }

  expect(await rows('PRAGMA user_version'), [
    '${NavisDatabase.currentSchemaVersion}',
  ]);
  expect(
    await rows(
      'SELECT id, song_count, max_song_count FROM albums '
      "WHERE id IN ('a', 'big') ORDER BY id",
    ),
    ['a|7|7', 'big|2|9'],
  );
  expect(
    await rows(
      'SELECT id, album_id FROM songs '
      "WHERE id IN ('s1', 's2') ORDER BY id",
    ),
    ['s1|next', 's2|next'],
  );
  await expectChoices(reset: false);
  // The server row has its identity (schema 143); sha256 of
  // 'https://example.invalid|listener', computed outside Dart.
  expect(
    await rows(
      'SELECT source_type, id_key, fingerprint, removed_at, sort_order '
      'FROM server_config',
    ),
    [
      'subsonic||'
          '9b1aa3731845d5e7c30c3f5b3945bbc0a4828e155ee927a9fa30d895a6ba81fb|'
          'null|0',
    ],
  );

  // Every server row has its owner (schema 144).
  await expectOwned(db);
  // Both artist columns exist (schema 145), and 1.5.6's lists survive.
  expect(await rows("SELECT artists FROM songs WHERE id = 'rated'"), [
    if (with156Artists) artists else 'null',
  ]);
  expect(await rows('SELECT artists FROM library_sync_candidate_songs'), [
    ...await rows('SELECT NULL FROM library_sync_candidate_songs'),
  ]);

  await LibraryCacheResetService(database: db).reset();
  await expectChoices(reset: true);
  await expectOwned(db);

  await db.close();
  db = createTestDatabase(file: file);
  await expectChoices(reset: true);
  await expectOwned(db);
  await db.close();
}
