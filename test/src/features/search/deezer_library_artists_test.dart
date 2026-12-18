import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/deezer_models.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/features/search/data/deezer_library_artists.dart';
import 'package:navis/src/features/search/domain/deezer_search_boost.dart';
import 'package:navis/src/database/navis_database.dart';

import '../../../helpers/test_database.dart';

void main() {
  late NavisDatabase database;
  setUp(() async {
    database = createTestDatabase();
    await database.libraryDao.upsertArtists([
      ArtistsTableCompanion.insert(id: 'cas', name: 'Cigarettes After Sex'),
      ArtistsTableCompanion.insert(id: 'rhcp', name: 'Red Hot Chili Peppers'),
    ]);
  });
  tearDown(() => database.close());

  const hits = DeezerSearchHits(
    artists: [
      DeezerArtist(id: 1, name: 'Cigarettes After Sex'),
      DeezerArtist(id: 2, name: 'Someone Not In Library'),
    ],
  );

  test('adds a library artist the text search missed', () async {
    final result = await addLibraryArtistsDeezerFound(
      database.libraryDao,
      const SearchResult3(),
      hits,
      'cas',
    );
    expect([for (final a in result.artists) a.id], ['cas']);
  });

  test('keeps an artist already found, once', () async {
    final result = await addLibraryArtistsDeezerFound(
      database.libraryDao,
      const SearchResult3(
        artists: [Artist(id: 'cas', name: 'Cigarettes After Sex')],
      ),
      hits,
      'cas',
    );
    expect(result.artists, hasLength(1));
  });

  test('no Deezer artist hits: result unchanged', () async {
    const base = SearchResult3(
      artists: [Artist(id: 'x', name: 'X')],
    );
    final result = await addLibraryArtistsDeezerFound(
      database.libraryDao,
      base,
      const DeezerSearchHits(),
      'cas',
    );
    expect(identical(result, base), isTrue);
  });

  group('remote artist for an abbreviation', () {
    const nin = DeezerSearchHits(
      artists: [DeezerArtist(id: 9, name: 'Nine Inch Nails')],
    );
    const withExt = SearchResult3(
      songs: [Song(id: 'ext-deezer-song-1', title: 'x', isExternal: true)],
    );

    Future<List<Artist>> run(
      SearchResult3 base,
      String query, [
      DeezerSearchHits h = nin,
    ]) async => (await addLibraryArtistsDeezerFound(
      database.libraryDao,
      base,
      h,
      query,
    )).artists;

    test(
      'adds the remote artist when the server has a remote catalogue',
      () async {
        final artists = await run(withExt, 'nin');
        expect(artists.single.id, 'ext-deezer-artist-9');
        expect(artists.single.name, 'Nine Inch Nails');
        expect(artists.single.isExternal, isTrue);
      },
    );

    test('plain Navidrome result: nothing added', () async {
      expect(await run(const SearchResult3(), 'nin'), isEmpty);
    });

    test('already present by id or loose name: not added twice', () async {
      expect(
        await run(
          const SearchResult3(
            artists: [Artist(id: 'ext-deezer-artist-9', name: 'NIN')],
            songs: [Song(id: 'ext-1', title: 'x')],
          ),
          'nin',
        ),
        hasLength(1),
      );
      expect(
        await run(
          const SearchResult3(
            artists: [
              Artist(id: 'ext-deezer-artist-3', name: 'Nine Inch Nails'),
            ],
            songs: [Song(id: 'ext-1', title: 'x')],
          ),
          'nin',
        ),
        hasLength(1),
      );
    });

    test('non-abbreviation query or non-ASCII name: nothing added', () async {
      expect(await run(withExt, 'nine inch'), isEmpty);
      expect(
        await run(
          withExt,
          'nin',
          const DeezerSearchHits(
            artists: [DeezerArtist(id: 5, name: 'نين إنش')],
          ),
        ),
        isEmpty,
      );
    });

    test('a remote artist alone shows the remote catalogue', () async {
      final artists = await run(
        const SearchResult3(
          artists: [
            Artist(id: 'ext-deezer-artist-3', name: 'Other', isExternal: true),
          ],
        ),
        'nin',
      );
      expect(artists.map((a) => a.id), contains('ext-deezer-artist-9'));
    });

    test('library match is still added', () async {
      final artists = await run(
        withExt,
        'cas',
        const DeezerSearchHits(
          artists: [DeezerArtist(id: 1, name: 'Cigarettes After Sex')],
        ),
      );
      expect([for (final a in artists) a.id], ['cas']);
    });
  });
}
