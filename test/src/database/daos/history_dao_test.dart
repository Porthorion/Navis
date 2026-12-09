import 'package:drift/drift.dart' hide isNull;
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

    test(
      'watchAlbumLastPlayedAt returns the newest play across the album',
      () async {
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          AlbumsTableCompanion.insert(id: 'album-a', name: 'A'),
          AlbumsTableCompanion.insert(id: 'album-b', name: 'B'),
        ]);
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(
            id: 'a-1',
            title: 'A1',
            albumId: const Value('album-a'),
          ),
          SongsTableCompanion.insert(
            id: 'a-2',
            title: 'A2',
            albumId: const Value('album-a'),
          ),
          SongsTableCompanion.insert(
            id: 'b-1',
            title: 'B1',
            albumId: const Value('album-b'),
          ),
        ]);
        final older = DateTime.utc(2026, 12, 1, 10);
        final newest = DateTime.utc(2026, 12, 2, 10);
        final other = DateTime.utc(2026, 12, 3, 10);
        for (final (id, at) in [
          ('a-1', older),
          ('a-2', newest),
          ('a-1', older.add(const Duration(hours: 1))),
          ('b-1', other),
        ]) {
          await database
              .into(database.playHistoryTable)
              .insert(
                PlayHistoryTableCompanion.insert(songId: id, playedAt: at),
              );
        }

        final dao = database.historyDao;
        expect(
          (await dao.watchAlbumLastPlayedAt('album-a').first)?.toUtc(),
          newest,
        );
        expect(
          (await dao.watchAlbumLastPlayedAt('album-b').first)?.toUtc(),
          other,
        );
        expect(await dao.watchAlbumLastPlayedAt('never-played').first, isNull);
      },
      skip: !sqliteAvailable,
    );
  });
}
