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
    );
    expect(identical(result, base), isTrue);
  });
}
