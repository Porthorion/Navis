import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/database/navis_database.dart';

import '../../../helpers/test_database.dart';

void main() {
  group('HistoryDao', () {
    late NavisDatabase database;

    setUp(() async {
      database = NavisDatabase(NativeDatabase.memory());
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(id: 'song-1', title: 'Song 1'),
      ]);
    });

    tearDown(() async {
      await database.close();
    });

    test('duplicate play-history inserts can be ignored safely', () async {
      final now = DateTime.now();
      await database
          .into(database.playHistoryTable)
          .insert(
            PlayHistoryTableCompanion.insert(songId: 'song-1', playedAt: now),
          );
      await database
          .into(database.playHistoryTable)
          .insert(
            PlayHistoryTableCompanion.insert(songId: 'song-1', playedAt: now),
            mode: InsertMode.insertOrIgnore,
          );

      final rows = await database.select(database.playHistoryTable).get();
      expect(rows, hasLength(1));
    }, skip: !sqliteAvailable);

    test('recently played songs leave out what can no longer play', () async {
      await database.customStatement(
        'INSERT INTO songs (id, title, server_deleted_at) VALUES '
        "('gone', 'Gone', 1), ('downloaded', 'Downloaded', 1), "
        "('rolling', 'Rolling', 1), ('partial', 'Partial', 1)",
      );
      await database.customStatement(
        'INSERT INTO play_history (song_id, played_at) VALUES '
        "('song-1', 1), ('gone', 3), ('downloaded', 2), ('rolling', 4), "
        "('partial', 5)",
      );
      await database.customStatement(
        'INSERT INTO cached_tracks (song_id, file_path, file_size, format, '
        'cache_type, download_status, last_accessed_at) VALUES '
        "('downloaded', '/d.mp3', 3, 'mp3', 'permanent', 'complete', 1), "
        "('rolling', '/r.mp3', 3, 'mp3', 'rolling', 'complete', 1), "
        "('partial', '/p.mp3', 3, 'mp3', 'permanent', 'downloading', 1)",
      );

      final songs = await database.historyDao.watchRecentlyPlayedSongs().first;
      expect(songs.map((song) => song.id), ['downloaded', 'song-1']);
      expect(
        await database.select(database.playHistoryTable).get(),
        hasLength(5),
      );
    }, skip: !sqliteAvailable);
  });
}
