import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/database/daos/library_sync_candidate_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/data/library_catalog_diff_analyzer.dart';

import '../../../../helpers/test_database.dart';

void main() {
  test('identical candidate is classified without catalog writes', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    await _seedMatchingCatalog(database, songCount: 3);

    final stats = await LibraryCatalogDiffAnalyzer(
      database,
      initialPageSize: 2,
      minimumPageSize: 1,
    ).analyze(serverId: 1, generation: 2);

    expect(stats.changedCount, 0);
    expect(stats.unchangedCount, 5);
    final songs = await database.librarySyncCandidateDao.getSongsPage(
      serverId: 1,
      generation: 2,
      afterId: '',
      limit: 10,
    );
    expect(
      songs.map((song) => song.applyState),
      everyElement(LibraryCandidateApplyState.unchanged),
    );
    expect((await database.libraryDao.getSongById('song-0'))?.title, 'Song 0');
  });

  test('only changed rows are classified for promotion', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    await _seedMatchingCatalog(database, songCount: 3);
    await database.libraryDao.upsertSongs(<SongsTableCompanion>[
      _song('song-1', title: 'Old title'),
    ]);

    final stats = await LibraryCatalogDiffAnalyzer(database)
        .analyze(serverId: 1, generation: 2);

    expect(stats.songChangedCount, 1);
    expect(stats.songUnchangedCount, 2);
    final changed = await database.librarySyncCandidateDao.getChangedSongsPage(
      serverId: 1,
      generation: 2,
      afterId: '',
      limit: 10,
    );
    expect(changed.map((song) => song.id), <String>['song-1']);
  });

  test(
    'a genre-only change marks the song changed; reordering does not',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _seedMatchingCatalog(database, songCount: 2);
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        _song('song-0').copyWith(genres: const Value(['Rock', 'Jazz'])),
        _song('song-1').copyWith(genres: const Value(['Rock'])),
      ]);
      // The candidate repeats song-0 reordered and retags song-1.
      await database.librarySyncCandidateDao.replaceSongsForAlbums(
        serverId: 1,
        generation: 2,
        songsByAlbum: <String, List<SongsTableCompanion>>{
          'album-1': [
            _song('song-0').copyWith(genres: const Value(['Jazz', 'Rock'])),
            _song('song-1').copyWith(genres: const Value(['Rock', 'Blues'])),
          ],
        },
      );

      final stats = await LibraryCatalogDiffAnalyzer(database)
          .analyze(serverId: 1, generation: 2);

      expect(stats.songChangedCount, 1);
      expect(stats.songUnchangedCount, 1);
      final changed = await database.librarySyncCandidateDao
          .getChangedSongsPage(
            serverId: 1,
            generation: 2,
            afterId: '',
            limit: 10,
          );
      expect(changed.map((song) => song.id), <String>['song-1']);
      expect(changed.single.genres, <String>['Rock', 'Blues']);
    },
  );

  test('a song never synced for genres (null) is changed by any synced list, '
      'including an empty one', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    await _seedMatchingCatalog(database, songCount: 2);
    // The committed rows predate genres (null); the candidate is a fresh sync.
    await database.librarySyncCandidateDao.replaceSongsForAlbums(
      serverId: 1,
      generation: 2,
      songsByAlbum: <String, List<SongsTableCompanion>>{
        'album-1': [
          _song('song-0').copyWith(genres: const Value(<String>[])),
          _song('song-1').copyWith(genres: const Value(['Rock'])),
        ],
      },
    );

    final stats = await LibraryCatalogDiffAnalyzer(database)
        .analyze(serverId: 1, generation: 2);

    expect(stats.songChangedCount, 2);
  });

  test(
    'an unchanged artist list is not rewritten; a reordered one is',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _seedMatchingCatalog(database, songCount: 2);
      const a = ArtistRef(id: 'artist-1', name: 'Artist');
      const b = ArtistRef(id: '', name: 'Guest');
      final songs = [
        for (final id in ['song-0', 'song-1'])
          _song(id).copyWith(artists: const Value([a, b])),
      ];
      await database.libraryDao.upsertSongs(songs);
      await database.librarySyncCandidateDao.replaceSongsForAlbums(
        serverId: 1,
        generation: 2,
        songsByAlbum: <String, List<SongsTableCompanion>>{
          'album-1': [
            songs[0],
            songs[1].copyWith(artists: const Value([b, a])),
          ],
        },
      );

      final stats = await LibraryCatalogDiffAnalyzer(database)
          .analyze(serverId: 1, generation: 2);

      expect(stats.songChangedCount, 1);
      expect(stats.songUnchangedCount, 1);
    },
  );

  test('local star and rating fields do not trigger catalog writes', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    await _seedMatchingCatalog(database, songCount: 1);
    final starred = DateTime.utc(2026, 1, 1);
    await database.libraryDao.setEntityStarred('artist', 'artist-1', starred);
    await database.libraryDao.setEntityStarred('album', 'album-1', starred);
    await database.libraryDao.setEntityRating('album', 'album-1', 4);
    await database.libraryDao.setEntityStarred('song', 'song-0', starred);
    await database.libraryDao.setEntityRating('song', 'song-0', 5);

    final stats = await LibraryCatalogDiffAnalyzer(database)
        .analyze(serverId: 1, generation: 2);

    expect(stats.changedCount, 0);
    expect(stats.unchangedCount, 3);
  });

  // (stored, sent by the server, whether the row needs writing)
  for (final (stored, sent, applies) in <(int?, int?, bool)>[
    (null, 4, true),
    (4, 2, true),
    (4, 0, true),
    (0, 4, true),
    (4, 4, false),
    (4, null, false),
    (0, null, false),
    (null, 0, false),
  ]) {
    test('server rating $sent over stored $stored: applies $applies', () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _seedMatchingCatalog(database, songCount: 1);
      await database.libraryDao.setEntityRating('album', 'album-1', stored);
      await database.libraryDao.setEntityRating('song', 'song-0', stored);
      final candidates = database.librarySyncCandidateDao;
      await database
          .update(database.librarySyncCandidateAlbumsTable)
          .write(
            LibrarySyncCandidateAlbumsTableCompanion(userRating: Value(sent)),
          );
      await candidates.replaceSongsForAlbums(
        serverId: 1,
        generation: 2,
        songsByAlbum: <String, List<SongsTableCompanion>>{
          'album-1': [_song('song-0').copyWith(userRating: Value(sent))],
        },
      );
      // A rating never changes artwork: explicit repair picks the song
      // covers to refetch with this check.
      final candidateSong = (await candidates.getSongsPage(
        serverId: 1,
        generation: 2,
        afterId: '',
        limit: 1,
      )).single;
      expect(
        LibraryCatalogDiffAnalyzer.songChangedBesidesGenres(
          candidateSong,
          await database.libraryDao.getSongById('song-0'),
        ),
        isFalse,
      );

      final stats = await LibraryCatalogDiffAnalyzer(database)
          .analyze(serverId: 1, generation: 2);

      expect(stats.albumChangedCount, applies ? 1 : 0);
      expect(stats.songChangedCount, applies ? 1 : 0);
    });
  }

  test(
    'reset references force apply even with otherwise identical metadata',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _seedMatchingCatalog(database, songCount: 1);
      await database.playQueueDao.saveQueue(songIds: ['song-0']);
      await database.libraryDao.clearLibraryData();

      final stats = await LibraryCatalogDiffAnalyzer(database)
          .analyze(serverId: 1, generation: 2);

      expect(stats.artistChangedCount, 1);
      expect(stats.albumChangedCount, 1);
      expect(stats.songChangedCount, 1);
      expect(stats.unchangedCount, 0);
    },
  );

  test(
    'candidate without created preserves an existing server creation date',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _seedMatchingCatalog(database, songCount: 1);
      final created = DateTime.utc(2026, 8, 10);
      await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
        AlbumsTableCompanion.insert(
          id: 'album-1',
          name: 'Album',
          artistId: const Value('artist-1'),
          artistName: const Value('Artist'),
          songCount: const Value(1),
          songsHydrated: const Value(true),
          serverCreatedAt: Value(created),
        ),
      ]);

      final stats = await LibraryCatalogDiffAnalyzer(database)
          .analyze(serverId: 1, generation: 2);

      expect(stats.albumChangedCount, 0);
      expect(stats.albumUnchangedCount, 1);
    },
  );

  test('large candidates stay within the configured page bound', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    await _seedMatchingCatalog(database, songCount: 1200);

    final stats = await LibraryCatalogDiffAnalyzer(
      database,
      initialPageSize: 128,
      minimumPageSize: 64,
    ).analyze(serverId: 1, generation: 2);

    expect(stats.maximumPageSize, lessThanOrEqualTo(128));
    expect(stats.songChangedCount, 0);
    expect(stats.songUnchangedCount, 1200);
  });

  test(
    'default analysis pages remain below the live diagnostic bound',
    () async {
      final database = createTestDatabase();
      addTearDown(database.close);
      await _seedMatchingCatalog(database, songCount: 1200);

      final stats = await LibraryCatalogDiffAnalyzer(database)
          .analyze(serverId: 1, generation: 2);

      expect(stats.maximumPageSize, lessThanOrEqualTo(384));
      expect(stats.songUnchangedCount, 1200);
    },
  );

  test('analysis resumes previously classified candidate rows', () async {
    final database = createTestDatabase();
    addTearDown(database.close);
    await _seedMatchingCatalog(database, songCount: 3);
    await database.librarySyncCandidateDao.classifySongs(
      serverId: 1,
      generation: 2,
      changedIds: const <String>[],
      unchangedIds: const <String>['song-0'],
    );

    final stats = await LibraryCatalogDiffAnalyzer(database)
        .analyze(serverId: 1, generation: 2);

    expect(stats.songUnchangedCount, 2);
    final rows = await database
        .select(database.librarySyncCandidateSongsTable)
        .get();
    expect(rows, hasLength(3));
    expect(
      rows.map((row) => row.applyState),
      everyElement(LibraryCandidateApplyState.unchanged),
    );
  });
}

Future<void> _seedMatchingCatalog(
  NavisDatabase database, {
  required int songCount,
}) async {
  final artist = ArtistsTableCompanion.insert(
    id: 'artist-1',
    name: 'Artist',
    albumCount: const Value(1),
  );
  final album = AlbumsTableCompanion.insert(
    id: 'album-1',
    name: 'Album',
    artistId: const Value('artist-1'),
    artistName: const Value('Artist'),
    songCount: Value(songCount),
    songsHydrated: const Value(true),
  );
  final songs = <SongsTableCompanion>[
    for (var index = 0; index < songCount; index++) _song('song-$index'),
  ];
  await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[artist]);
  await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
    album,
  ], preserveHydrationState: false);
  await database.libraryDao.upsertSongs(songs);
  await database.librarySyncCandidateDao.replaceArtists(
    serverId: 1,
    generation: 2,
    artists: <ArtistsTableCompanion>[artist],
  );
  await database.librarySyncCandidateDao.upsertAlbums(
    serverId: 1,
    generation: 2,
    albums: <AlbumsTableCompanion>[album],
  );
  await database.librarySyncCandidateDao.replaceSongsForAlbums(
    serverId: 1,
    generation: 2,
    songsByAlbum: <String, List<SongsTableCompanion>>{'album-1': songs},
  );
}

SongsTableCompanion _song(String id, {String? title}) {
  final index = int.parse(id.substring('song-'.length));
  return SongsTableCompanion.insert(
    id: id,
    title: title ?? 'Song $index',
    albumId: const Value('album-1'),
    artistId: const Value('artist-1'),
    artistName: const Value('Artist'),
    albumName: const Value('Album'),
    track: Value(index + 1),
    duration: const Value(180),
  );
}
