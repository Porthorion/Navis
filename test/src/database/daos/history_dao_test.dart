import 'dart:async';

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

    group('recently played, each once', () {
      final base = DateTime.utc(2026, 6, 1);

      Future<void> play(String id, int second) => database
          .into(database.playHistoryTable)
          .insert(
            PlayHistoryTableCompanion.insert(
              songId: id,
              playedAt: base.add(Duration(seconds: second)),
            ),
          );

      // 20 albums played once, then one album played 150 times since.
      setUp(() async {
        await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
          for (var i = 0; i <= 20; i++)
            AlbumsTableCompanion.insert(id: 'al$i', name: 'Album $i'),
        ]);
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          for (var i = 0; i <= 20; i++)
            SongsTableCompanion.insert(
              id: 's$i',
              title: 'Song $i',
              albumId: Value('al$i'),
            ),
        ]);
        for (var i = 1; i <= 20; i++) {
          await play('s$i', i);
        }
        for (var i = 0; i < 150; i++) {
          await play('s0', 1000 + i);
        }
      });

      test('one album on repeat does not push the others out', () async {
        final albums = await database.historyDao
            .watchRecentlyPlayedAlbums()
            .first;
        expect(albums.map((a) => a.id), [
          'al0',
          for (var i = 20; i > 1; i--) 'al$i',
        ]);
      }, skip: !sqliteAvailable);

      test('one song on repeat does not push the others out', () async {
        final songs = await database.historyDao
            .watchRecentlyPlayedSongs()
            .first;
        expect(songs.map((s) => s.id), [
          's0',
          for (var i = 20; i > 1; i--) 's$i',
        ]);
      }, skip: !sqliteAvailable);

      test('no limit returns every played album', () async {
        final albums = await database.historyDao
            .watchRecentlyPlayedAlbums(limit: null)
            .first;
        expect(albums, hasLength(21));
      }, skip: !sqliteAvailable);

      test('a replay moves to the front and the streams emit', () async {
        final songs = StreamIterator(
          database.historyDao.watchRecentlyPlayedSongs(limit: 2),
        );
        final albums = StreamIterator(
          database.historyDao.watchRecentlyPlayedAlbums(limit: 2),
        );
        addTearDown(songs.cancel);
        addTearDown(albums.cancel);
        // The first result is read before the play, so the second one can
        // only come from the stream watching play_history.
        await songs.moveNext();
        await albums.moveNext();
        expect(songs.current.map((s) => s.id), ['s0', 's20']);
        expect(albums.current.map((a) => a.id), ['al0', 'al20']);

        await play('s1', 5000);

        await songs.moveNext();
        await albums.moveNext();
        expect(songs.current.map((s) => s.id), ['s1', 's0']);
        expect(albums.current.map((a) => a.id), ['al1', 'al0']);
      }, skip: !sqliteAvailable);

      test('plays in the same second keep a fixed order', () async {
        // Inserted against id order, so the order is not the insert order.
        await play('s9', 9000);
        await play('s3', 9000);
        final songs = await database.historyDao
            .watchRecentlyPlayedSongs(limit: 2)
            .first;
        expect(songs.map((s) => s.id), ['s3', 's9']);
        final albums = await database.historyDao
            .watchRecentlyPlayedAlbums(limit: 2)
            .first;
        expect(albums.map((a) => a.id), ['al3', 'al9']);
      }, skip: !sqliteAvailable);
    });

    group('watchSongsPlayedAround', () {
      final center = DateTime.utc(2026, 6, 15, 12);
      const window = Duration(days: 3);

      Future<void> play(String id, DateTime at) => database
          .into(database.playHistoryTable)
          .insert(PlayHistoryTableCompanion.insert(songId: id, playedAt: at));

      setUp(() async {
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          for (final id in <String>['s1', 's2', 's3', 's4', 's5', 's6', 's7'])
            SongsTableCompanion.insert(id: id, title: 'Song $id'),
        ]);
      });

      test('window edges are inclusive, outside plays are excluded', () async {
        await play('s1', center.subtract(window)); // low edge
        await play('s2', center.add(window)); // high edge
        await play('s3', center.subtract(window + const Duration(seconds: 1)));
        await play('s4', center.add(window + const Duration(seconds: 1)));

        final rows = await database.historyDao
            .watchSongsPlayedAround(center)
            .first;

        expect(rows.map((r) => r.song.id), <String>['s2', 's1']);
      }, skip: !sqliteAvailable);

      test(
        'distinct songs, newest play first, with that newest play time',
        () async {
          final early = center.subtract(const Duration(days: 2));
          final late = center.add(const Duration(days: 1));
          await play('s1', early);
          await play('s1', late);
          await play('s2', center);
          await play('s1', center.add(const Duration(days: 30))); // outside

          final rows = await database.historyDao
              .watchSongsPlayedAround(center)
              .first;

          expect(rows.map((r) => r.song.id), <String>['s1', 's2']);
          expect(rows.first.playedAt.toUtc(), late);
          expect(rows.last.playedAt.toUtc(), center);
        },
        skip: !sqliteAvailable,
      );

      test('limit caps the list; halfWindow is respected', () async {
        for (var i = 1; i <= 7; i++) {
          await play('s$i', center.add(Duration(hours: i)));
        }

        final rows = await database.historyDao
            .watchSongsPlayedAround(center)
            .first;
        expect(rows.map((r) => r.song.id), <String>[
          's7',
          's6',
          's5',
          's4',
          's3',
        ]);

        final narrow = await database.historyDao
            .watchSongsPlayedAround(
              center,
              halfWindow: const Duration(hours: 2),
              limit: 10,
            )
            .first;
        expect(narrow.map((r) => r.song.id), <String>['s2', 's1']);
      }, skip: !sqliteAvailable);

      test('no plays in the window is empty', () async {
        await play('s1', center.add(const Duration(days: 40)));
        expect(
          await database.historyDao.watchSongsPlayedAround(center).first,
          isEmpty,
        );
      }, skip: !sqliteAvailable);
    });
  });
}
