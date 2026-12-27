import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/artist.dart';
import 'package:navis/src/api/models/deezer_models.dart';
import 'package:navis/src/api/models/search_result3.dart';
import 'package:navis/src/features/search/domain/deezer_search_boost.dart';
import 'package:navis/src/features/home/domain/smart_you_might_like.dart';
import 'package:navis/src/features/integrations/data/deezer_artist_resolver.dart';
import 'package:navis/src/features/library/domain/missing_albums.dart';

void main() {
  test('a keyed Deezer id still gives the plain number', () {
    for (final tail in ['', '~bbbbbbbb']) {
      expect(deezerIdFromLibraryAlbumId('ext-deezer-album-7$tail'), 7);
      expect(
        DeezerArtistResolver.idFromLibraryArtistId('ext-deezer-artist-7$tail'),
        7,
      );
    }
    expect(deezerIdFromLibraryAlbumId('ext-deezer-album-7x'), isNull);
  });

  test('a matched Deezer album opens on the connected server', () {
    final remote = matchDeezerAlbum(
      (key: 'k', artist: 'A', album: 'B', releaseMbid: null, score: 1),
      const [
        DeezerAlbum(
          id: 7,
          title: 'B',
          artist: DeezerArtist(id: 1, name: 'A'),
        ),
      ],
      idKey: 'bbbbbbbb',
    );
    expect(remote?.id, 'ext-deezer-album-7~bbbbbbbb');
  });

  test('a remote server artist matches its keyed Deezer id', () {
    final boost = matchDeezerSearchHits(
      result: const SearchResult3(
        artists: [Artist(id: 'ext-deezer-artist-7~bbbbbbbb', name: 'Other')],
      ),
      hits: const DeezerSearchHits(
        artists: [DeezerArtist(id: 7, name: 'Name', fanCount: 10)],
      ),
      idKey: 'bbbbbbbb',
    );
    expect(boost.popularity.artistFans.keys, ['ext-deezer-artist-7~bbbbbbbb']);
  });
}
