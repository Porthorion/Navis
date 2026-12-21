import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/features/search/domain/search_result_ranker.dart';

void main() {
  group('artist initials tier', () {
    const ratm = Artist(id: 'ratm', name: 'Rage Against the Machine');
    List<String> ids(SearchResult3 r) => [for (final a in r.artists) a.id];

    test('abbreviation artist outranks name prefix matches', () {
      final result = rankSearchResult(
        SearchResult3(
          artists: [
            for (var i = 0; i < 6; i++)
              Artist(id: 'r$i', name: 'Ratmir $i', isExternal: true),
            ratm,
          ],
        ),
        'ratm',
      );
      expect(ids(result).first, 'ratm');
    });

    test('an exact name still beats the abbreviation', () {
      final result = rankSearchResult(
        const SearchResult3(
          artists: [
            ratm,
            Artist(id: 'exact', name: 'Ratm', isExternal: true),
          ],
        ),
        'ratm',
      );
      expect(ids(result), ['exact', 'ratm']);
    });

    test('a common word query gets no initials tier', () {
      expect(
        artistRelevanceTier('The Hot Eagles', 'the'),
        SearchRelevanceTier.prefix,
      );
      expect(
        artistRelevanceTier('Tom Hanks Experience', 'the'),
        SearchRelevanceTier.other,
      );
    });

    test('one-word names and albums/songs are unaffected', () {
      expect(artistRelevanceTier('AFI', 'afi'), SearchRelevanceTier.exact);
      expect(artistRelevanceTier('Afire', 'afi'), SearchRelevanceTier.prefix);
      final result = rankSearchResult(
        const SearchResult3(
          albums: [
            Album(id: 'a1', name: 'Ratmir'),
            Album(id: 'a2', name: 'Rage Against the Machine'),
          ],
          songs: [
            Song(id: 's1', title: 'Ratmir'),
            Song(id: 's2', title: 'Rage Against the Machine'),
          ],
        ),
        'ratm',
      );
      expect([for (final a in result.albums) a.id], ['a1', 'a2']);
      expect([for (final s in result.songs) s.id], ['s1', 's2']);
    });

    test('initials beat a popular prefix match: "bad" -> B.A.D. first', () {
      final result = rankSearchResult(
        const SearchResult3(
          artists: [
            Artist(id: 'bunny', name: 'Bad Bunny', isExternal: true),
            Artist(id: 'bad', name: 'B.A.D.'),
          ],
        ),
        'bad',
        popularity: const SearchPopularity(artists: {'bunny': 0}),
      );
      expect(ids(result), ['bad', 'bunny']);
    });

    const rhcp = 'Red Hot Chili Peppers';
    const rhcpArtist = Artist(id: 'rhcp', name: rhcp);
    SearchResult3 rhcpResult({required bool withArtist}) => SearchResult3(
      artists: [if (withArtist) rhcpArtist],
      albums: const [
        Album(id: 'fuzzy', name: 'Rhcp Tribute'),
        Album(
          id: 'a2',
          name: 'Californication',
          artist: rhcp,
          artistId: 'rhcp',
        ),
        Album(
          id: 'a1',
          name: 'Stadium Arcadium',
          artist: rhcp,
          artistId: 'rhcp',
        ),
      ],
      songs: const [
        Song(id: 'fuzzy', title: 'Rhcp Tribute'),
        Song(id: 's2', title: 'Snow', artist: rhcp, artistId: 'rhcp'),
        Song(id: 's1', title: 'Otherside', artist: rhcp, artistId: 'rhcp'),
        Song(id: 'exact', title: 'rhcp'),
      ],
    );
    const rhcpPopularity = SearchPopularity(
      albums: {'a1': 0, 'a2': 1},
      songs: {'s1': 0, 's2': 1},
    );

    test('albums and songs of an abbreviated artist in the results lead', () {
      final result = rankSearchResult(
        rhcpResult(withArtist: true),
        'rhcp',
        popularity: rhcpPopularity,
      );
      expect([for (final a in result.albums) a.id], ['a1', 'a2', 'fuzzy']);
      expect(
        [for (final s in result.songs) s.id],
        ['exact', 's1', 's2', 'fuzzy'],
      );
    });

    test('no lift when the abbreviated artist is not in the results', () {
      final result = rankSearchResult(
        rhcpResult(withArtist: false),
        'rhcp',
        popularity: rhcpPopularity,
      );
      expect([for (final a in result.albums) a.id], ['fuzzy', 'a1', 'a2']);
      expect(
        [for (final s in result.songs) s.id],
        ['exact', 'fuzzy', 's1', 's2'],
      );
    });

    test('initials match leads plain prefix without popularity', () {
      final result = rankSearchResult(
        SearchResult3(
          artists: [
            for (var i = 0; i < 5; i++)
              Artist(id: 'r$i', name: 'Ratmir $i', isExternal: true),
            ratm,
          ],
        ),
        'ratm',
      );
      expect(ids(result).first, 'ratm');
    });

    test('popularity ranking the abbreviated artist first keeps it first', () {
      final result = rankSearchResult(
        const SearchResult3(
          artists: [
            Artist(id: 'r0', name: 'Ratmir', isExternal: true),
            ratm,
          ],
        ),
        'ratm',
        popularity: const SearchPopularity(artists: {'ratm': 0, 'r0': 1}),
      );
      expect(ids(result), ['ratm', 'r0']);
    });

    test('mergeAndRankSearchResults applies it', () {
      final result = mergeAndRankSearchResults(
        local: const SearchResult3(artists: [ratm]),
        api: const SearchResult3(
          artists: [Artist(id: 'ext-1', name: 'Ratmir', isExternal: true)],
        ),
        query: 'ratm',
      );
      expect(ids(result), ['ratm', 'ext-1']);
    });
  });

  test('relevance remains more important than source', () {
    final result = rankSearchResult(
      const SearchResult3(
        songs: <Song>[
          Song(id: 'server-prefix', title: 'Aurora Live', isExternal: false),
          Song(id: 'remote-exact', title: 'Aurora', isExternal: true),
        ],
      ),
      'Aurora',
    );

    expect(result.songs.map((song) => song.id), <String>[
      'remote-exact',
      'server-prefix',
    ]);
  });

  test('on-server items lead within the same relevance tier', () {
    final result = rankSearchResult(
      const SearchResult3(
        artists: <Artist>[
          Artist(id: 'remote-first', name: 'Aurora One', isExternal: true),
          Artist(id: 'server-second', name: 'Aurora Two', isExternal: false),
          Artist(id: 'server-third', name: 'Aurora Three', isExternal: false),
          Artist(id: 'remote-fourth', name: 'Aurora Four', isExternal: true),
        ],
      ),
      'Aurora',
    );

    expect(result.artists.map((artist) => artist.id), <String>[
      'server-second',
      'server-third',
      'remote-first',
      'remote-fourth',
    ]);
  });

  test(
    'source fallback follows the shared explicit-value-first classifier',
    () {
      final result = rankSearchResult(
        const SearchResult3(
          albums: <Album>[
            Album(id: 'ordinary-remote', name: 'Aurora A', isExternal: true),
            Album(id: 'remote-imported', name: 'Aurora B', isExternal: false),
            Album(id: 'ext-fallback', name: 'Aurora C'),
            Album(id: 'ordinary-fallback', name: 'Aurora D'),
          ],
        ),
        'Aurora',
      );

      expect(result.albums.map((album) => album.id), <String>[
        'remote-imported',
        'ordinary-fallback',
        'ordinary-remote',
        'ext-fallback',
      ]);
    },
  );

  test('merge deduplicates by ID and accepts authoritative API provenance', () {
    final result = mergeAndRankSearchResults(
      local: const SearchResult3(
        songs: <Song>[
          Song(id: 'same-id', title: 'Aurora Local', isExternal: false),
        ],
      ),
      api: const SearchResult3(
        songs: <Song>[
          Song(id: 'same-id', title: 'Replacement', isExternal: true),
          Song(id: 'server-api', title: 'Aurora API', isExternal: false),
        ],
      ),
      query: 'Aurora',
    );

    expect(result.songs, hasLength(2));
    expect(result.songs.first.id, 'server-api');
    expect(result.songs.last.id, 'same-id');
    expect(result.songs.last.title, 'Aurora Local');
    expect(result.songs.last.isExternal, isTrue);
  });

  test('token matches rank ahead of unrelated results', () {
    expect(
      searchRelevanceTier('Live at Aurora Hall', 'Aurora Live'),
      SearchRelevanceTier.tokens,
    );
    expect(
      searchRelevanceTier('Unrelated', 'Aurora Live'),
      SearchRelevanceTier.other,
    );
  });

  test('relevance tiers fold accents', () {
    expect(
      searchRelevanceTier('Café Del Mar', 'cafe'),
      SearchRelevanceTier.prefix,
    );
    expect(
      searchRelevanceTier('Beyoncé', 'BEYONCE'),
      SearchRelevanceTier.exact,
    );
    expect(
      searchRelevanceTier('Édith Piaf', 'dith'),
      SearchRelevanceTier.substring,
    );
  });

  group('popularity', () {
    const karaoke = Song(id: 'karaoke', title: 'Hello', isExternal: false);
    const adele = Song(id: 'adele', title: 'Hello', isExternal: false);
    const cover = Song(id: 'cover', title: 'Hello', isExternal: false);
    const songs = SearchResult3(songs: <Song>[karaoke, cover, adele]);

    List<String> ids(SearchResult3 result) =>
        result.songs.map((song) => song.id).toList();

    test('equal-tier songs reorder by popularity, unranked last', () {
      final result = rankSearchResult(
        songs,
        'Hello',
        popularity: const SearchPopularity(
          songs: <String, int>{'cover': 1, 'adele': 0},
        ),
      );
      expect(ids(result), <String>['adele', 'cover', 'karaoke']);
    });

    test("without popularity the order is exactly today's", () {
      final today = rankSearchResult(songs, 'Hello');
      expect(ids(today), <String>['karaoke', 'cover', 'adele']);
      expect(
        ids(rankSearchResult(songs, 'Hello', popularity: null)),
        ids(today),
      );
      expect(
        ids(
          rankSearchResult(
            songs,
            'Hello',
            popularity: const SearchPopularity(),
          ),
        ),
        ids(today),
      );
    });

    test('popularity never lifts an item over a better text tier', () {
      final result = rankSearchResult(
        const SearchResult3(
          songs: <Song>[
            Song(id: 'prefix-hit', title: 'Hello World'),
            Song(id: 'exact', title: 'Hello'),
          ],
        ),
        'Hello',
        popularity: const SearchPopularity(
          songs: <String, int>{'prefix-hit': 0},
        ),
      );
      expect(ids(result), <String>['exact', 'prefix-hit']);
    });

    test('popularity outranks source inside a tier', () {
      final result = rankSearchResult(
        const SearchResult3(
          albums: <Album>[
            Album(id: 'on-server', name: 'Hello', isExternal: false),
            Album(id: 'remote-hit', name: 'Hello', isExternal: true),
          ],
        ),
        'Hello',
        popularity: const SearchPopularity(
          albums: <String, int>{'remote-hit': 0},
        ),
      );
      expect(result.albums.map((album) => album.id), <String>[
        'remote-hit',
        'on-server',
      ]);
    });

    test('each type reads its own map', () {
      final result = rankSearchResult(
        const SearchResult3(
          artists: <Artist>[
            Artist(id: '1', name: 'Hello'),
            Artist(id: '2', name: 'Hello'),
          ],
        ),
        'Hello',
        popularity: const SearchPopularity(
          songs: <String, int>{'2': 0},
          albums: <String, int>{'2': 0},
        ),
      );
      expect(result.artists.map((artist) => artist.id), <String>['1', '2']);
    });
  });
  group('promoted initials artist (#1408)', () {
    const cas = Artist(id: 'cas', name: 'CAS', albumCount: 1);
    const cigarettes = Artist(
      id: 'cas-real',
      name: 'Cigarettes After Sex',
      albumCount: 5,
    );
    List<String> order(List<Artist> artists, {SearchPopularity? popularity}) =>
        [
          for (final artist in rankSearchResult(
            SearchResult3(artists: artists),
            'cas',
            popularity: popularity,
          ).artists)
            artist.id,
        ];

    test('offline: 5 albums vs an exact name with 1 puts initials first', () {
      expect(order([cas, cigarettes]), ['cas-real', 'cas']);
    });

    test('Deezer fans 2M vs 1k put initials first', () {
      expect(
        order(
          [
            cas.copyWith(albumCount: null),
            cigarettes.copyWith(albumCount: null),
          ],
          popularity: const SearchPopularity(
            artistFans: <String, int>{'cas-real': 2000000, 'cas': 1000},
          ),
        ),
        ['cas-real', 'cas'],
      );
    });

    test('fans known for both stay decisive: 9k vs 10 keeps exact', () {
      expect(
        order(
          [cas, cigarettes],
          popularity: const SearchPopularity(
            artistFans: <String, int>{'cas-real': 9000, 'cas': 10},
          ),
        ),
        ['cas', 'cas-real'],
      );
    });

    test('a ratio below 50x keeps exact', () {
      expect(
        order(
          [cas, cigarettes],
          popularity: const SearchPopularity(
            artistFans: <String, int>{'cas-real': 400000, 'cas': 10000},
          ),
        ),
        ['cas', 'cas-real'],
      );
    });

    test('exact name unknown on Deezer counts as 0 fans', () {
      expect(
        order(
          [cas.copyWith(albumCount: 100), cigarettes],
          popularity: const SearchPopularity(
            artistFans: <String, int>{'cas-real': 20000},
          ),
        ),
        ['cas-real', 'cas'],
      );
    });

    test('initials unknown on Deezer falls back to album counts', () {
      expect(
        order(
          [cas, cigarettes],
          popularity: const SearchPopularity(
            artistFans: <String, int>{'cas': 5},
          ),
        ),
        ['cas-real', 'cas'],
      );
    });

    test('a starred exact artist stays first', () {
      expect(order([cas.copyWith(starred: DateTime(2026)), cigarettes]), [
        'cas',
        'cas-real',
      ]);
    });

    test('2 albums vs 0 stays exact (below 3), and 3x is required', () {
      expect(
        order([
          cas.copyWith(albumCount: 0),
          cigarettes.copyWith(albumCount: 2),
        ]),
        ['cas', 'cas-real'],
      );
      expect(
        order([
          cas.copyWith(albumCount: 2),
          cigarettes.copyWith(albumCount: 5),
        ]),
        ['cas', 'cas-real'],
      );
    });

    test('System of a Down (SOAD) takes the same path', () {
      final result = rankSearchResult(
        const SearchResult3(
          artists: [
            Artist(id: 'soad', name: 'SOAD', albumCount: 0),
            Artist(id: 'sys', name: 'System of a Down', albumCount: 6),
          ],
        ),
        'soad',
      );
      expect(result.artists.map((a) => a.id), ['sys', 'soad']);
    });

    test('a query that is not initials-shaped is unchanged', () {
      final result = rankSearchResult(
        const SearchResult3(
          artists: [
            Artist(id: 'a', name: 'The Cure', albumCount: 0),
            Artist(id: 'b', name: 'The Cure Tribute Act', albumCount: 20),
          ],
        ),
        'the cure',
      );
      expect(result.artists.map((a) => a.id), ['a', 'b']);
    });

    test('promotedInitialsArtist names the artist the hero should be', () {
      expect(promotedInitialsArtist([cas, cigarettes], 'cas')?.id, 'cas-real');
      expect(promotedInitialsArtist([cas], 'cas'), isNull);
    });
  });
}
