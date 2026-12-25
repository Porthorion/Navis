import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/deezer_models.dart';
import 'package:navis/src/features/home/domain/smart_you_might_like.dart';

const _mbidA = '11111111-1111-1111-1111-111111111111';
const _mbidB = '22222222-2222-2222-2222-222222222222';

SmartYmlAlbum _album(
  String id, {
  String? name,
  String? artist = 'Artist',
  String? releaseMbid,
  int? songCount = 10,
  int? playCount,
  bool starred = false,
  bool hasStarredSong = false,
}) => (
  id: id,
  name: name ?? 'Album $id',
  artist: artist,
  releaseMbid: releaseMbid,
  songCount: songCount,
  playCount: playCount,
  starred: starred,
  hasStarredSong: hasStarredSong,
);

SmartYmlTrack _track({
  String? artist = 'Artist',
  String? album,
  String? releaseMbid,
  String? libraryAlbumId,
}) => (
  artist: artist,
  album: album,
  releaseMbid: releaseMbid,
  libraryAlbumId: libraryAlbumId,
);

List<String> _ids(SmartYmlResult result) => [
  for (final pick in result.picks) pick.albumId,
];

void main() {
  group('grouping and scoring', () {
    test('score is the recommended track count and ranks highest first', () {
      final result = pickSmartYouMightLikeAlbums(
        tracks: [
          _track(album: 'Album a'),
          _track(album: 'Album b'),
          _track(album: 'Album b'),
          _track(album: 'Album b'),
          _track(album: 'Album c'),
          _track(album: 'Album c'),
        ],
        albums: [_album('a'), _album('b'), _album('c')],
      );
      expect(result.picks, [
        (albumId: 'b', score: 3),
        (albumId: 'c', score: 2),
        (albumId: 'a', score: 1),
      ]);
    });

    test('ties follow list position, so exploration before jams', () {
      final result = pickSmartYouMightLikeAlbums(
        // Input is weekly-exploration first, then weekly-jams.
        tracks: [
          _track(album: 'Album x'),
          _track(album: 'Album y'),
          _track(album: 'Album y'),
          _track(album: 'Album z'),
          _track(album: 'Album z'),
        ],
        albums: [_album('z'), _album('y'), _album('x')],
      );
      expect(_ids(result), ['y', 'z', 'x']);
    });

    test('release MBID is the group key even when album names differ', () {
      final result = pickSmartYouMightLikeAlbums(
        tracks: [
          _track(album: 'Wonder', releaseMbid: _mbidA),
          _track(album: 'Wonder (Remastered)', releaseMbid: _mbidA),
        ],
        albums: [_album('w', name: 'Wonder', releaseMbid: _mbidA)],
      );
      expect(result.picks, [(albumId: 'w', score: 2)]);
    });

    test('a numeric cover-art id in image is not a release MBID', () {
      final result = pickSmartYouMightLikeAlbums(
        tracks: [
          _track(album: 'Album a', releaseMbid: '123456'),
          _track(album: 'Album a', releaseMbid: '123456'),
        ],
        albums: [_album('a')],
      );
      expect(result.picks, [(albumId: 'a', score: 2)]);
    });

    test('groups matching the same library album are merged', () {
      final result = pickSmartYouMightLikeAlbums(
        tracks: [
          _track(album: 'Album a', releaseMbid: _mbidA),
          _track(album: 'Album a'),
        ],
        albums: [_album('a', releaseMbid: _mbidA)],
      );
      expect(result.picks, [(albumId: 'a', score: 2)]);
    });
  });

  group('library matching', () {
    test('the cached song match wins over name and release lookups', () {
      final result = pickSmartYouMightLikeAlbums(
        tracks: [
          _track(album: 'Album b', releaseMbid: _mbidB, libraryAlbumId: 'a'),
        ],
        albums: [
          _album('a'),
          _album('b', releaseMbid: _mbidB),
        ],
      );
      expect(_ids(result), ['a']);
    });

    test('falls back to the album release MBID', () {
      final result = pickSmartYouMightLikeAlbums(
        tracks: [
          _track(album: 'Other Name', releaseMbid: _mbidA.toUpperCase()),
        ],
        albums: [_album('a', releaseMbid: _mbidA)],
      );
      expect(_ids(result), ['a']);
    });

    test('falls back to normalized artist and album name', () {
      final result = pickSmartYouMightLikeAlbums(
        tracks: [_track(artist: 'The ARTIST', album: 'album  A!')],
        albums: [_album('a', name: 'Album A', artist: 'the artist')],
      );
      expect(_ids(result), ['a']);
    });

    test('a stale cached album id that left the library is ignored', () {
      final result = pickSmartYouMightLikeAlbums(
        tracks: [_track(album: 'Album a', libraryAlbumId: 'gone')],
        albums: [_album('a')],
      );
      expect(_ids(result), ['a']);
    });

    test('unmatched albums are returned separately, ranked, not picked', () {
      final result = pickSmartYouMightLikeAlbums(
        tracks: [
          _track(album: 'Missing One'),
          _track(album: 'Missing Two', releaseMbid: _mbidB),
          _track(album: 'Missing Two', releaseMbid: _mbidB),
          _track(album: 'Album a'),
        ],
        albums: [_album('a')],
      );
      expect(_ids(result), ['a']);
      expect(result.unmatched.map((g) => (g.album, g.score)), [
        ('Missing Two', 2),
        ('Missing One', 1),
      ]);
      expect(result.unmatched.first.releaseMbid, _mbidB);
    });

    test('a track without album or match is unmatched, never grouped', () {
      final result = pickSmartYouMightLikeAlbums(
        tracks: [
          _track(album: null),
          _track(album: ''),
        ],
        albums: [_album('a')],
      );
      expect(result.picks, isEmpty);
      expect(result.unmatched, hasLength(2));
    });
  });

  group('already known albums are dropped', () {
    SmartYmlResult pick(SmartYmlAlbum album) => pickSmartYouMightLikeAlbums(
      tracks: [_track(album: album.name)],
      albums: [album],
    );

    test('starred album', () {
      final result = pick(_album('a', starred: true));
      expect(result.picks, isEmpty);
      expect(result.unmatched, isEmpty);
    });

    test('album with any starred song', () {
      expect(pick(_album('a', hasStarredSong: true)).picks, isEmpty);
    });

    test('playCount at exactly 3x the song count is dropped', () {
      expect(pick(_album('a', songCount: 10, playCount: 30)).picks, isEmpty);
    });

    test('playCount just below 3x stays', () {
      expect(_ids(pick(_album('a', songCount: 10, playCount: 29))), ['a']);
    });

    test('an unknown song count never triggers the play rule', () {
      expect(_ids(pick(_album('a', songCount: null, playCount: 99))), ['a']);
      expect(_ids(pick(_album('a', songCount: 0, playCount: 99))), ['a']);
    });
  });

  group('JSON', () {
    test('result round-trips through JSON', () {
      final result = (
        picks: [(albumId: 'a', score: 2)],
        unmatched: [
          (
            key: 'k',
            artist: 'Artist',
            album: 'Album',
            releaseMbid: _mbidA,
            score: 3,
          ),
        ],
        remote: {
          'k': (
            id: 'ext-deezer-album-9',
            name: 'Album',
            artist: 'Artist',
            year: 2024,
            songCount: 10,
          ),
          'miss': null,
        },
      );
      final json = smartYmlToJson(result);
      // Records compare by runtime type, so compare what they encode.
      expect(smartYmlToJson(smartYmlFromJson(json)!), json);
      expect(smartYmlFromJson(json)!.unmatched.single.releaseMbid, _mbidA);
      expect(smartYmlFromJson(json)!.remote['k']!.id, 'ext-deezer-album-9');
      expect(smartYmlFromJson(json)!.remote, contains('miss'));
      expect(smartYmlFromJson(json)!.remote['miss'], isNull);
      expect(smartYmlFromJson('not json'), isNull);
      expect(smartYmlFromJson('[1]'), isNull);
    });
  });

  group('remote picks', () {
    DeezerAlbum deezer(int id, String title, String artist) => DeezerAlbum(
      id: id,
      title: title,
      artist: DeezerArtist(id: 1, name: artist),
    );
    SmartYmlGroup group0({
      String? artist = 'Artist',
      String? album = 'Album',
    }) => (key: 'k', artist: artist, album: album, releaseMbid: null, score: 1);

    test(
      'one album with and without a release MBID is one unmatched group',
      () {
        final result = pickSmartYouMightLikeAlbums(
          tracks: [
            _track(album: 'Gone', releaseMbid: _mbidA),
            _track(album: 'Gone'),
            _track(album: 'Gone'),
          ],
          albums: const [],
        );
        expect(result.unmatched, hasLength(1));
        expect(result.unmatched.single.score, 3);
        expect(result.unmatched.single.releaseMbid, _mbidA);
      },
    );

    test('Deezer matches only on equal normalized artist and album', () {
      final candidates = [
        deezer(1, 'Album (Japanese Version)', 'Artist'),
        deezer(2, 'Album', 'Someone Else'),
        deezer(3, 'album', 'ARTIST'),
      ];
      expect(matchDeezerAlbum(group0(), candidates)!.id, 'ext-deezer-album-3');
      expect(matchDeezerAlbum(group0(album: 'Other'), candidates), isNull);
      expect(matchDeezerAlbum(group0(artist: null), candidates), isNull);
    });

    test('library and remote picks rank together, library first on ties', () {
      SmartYmlRemote remote(int n) => (
        id: 'ext-deezer-album-$n',
        name: 'R',
        artist: null,
        year: null,
        songCount: null,
      );
      final result = (
        picks: [(albumId: 'a', score: 2), (albumId: 'b', score: 1)],
        unmatched: [
          (key: 'r1', artist: 'x', album: 'R', releaseMbid: null, score: 3),
          (key: 'r2', artist: 'x', album: 'S', releaseMbid: null, score: 1),
          (key: 'r3', artist: 'x', album: 'T', releaseMbid: null, score: 1),
          (key: 'r4', artist: 'x', album: 'U', releaseMbid: null, score: 1),
        ],
        // r2 resolves to the album r1 did: the stronger one stays.
        remote: {'r1': remote(1), 'r2': remote(1), 'r3': null, 'r4': remote(4)},
      );
      expect(
        [
          for (final pick in rankSmartYmlPicks(result))
            pick.albumId ?? pick.remote!.id,
        ],
        ['ext-deezer-album-1', 'a', 'b', 'ext-deezer-album-4'],
      );
      expect(rankSmartYmlPicks(result, includeRemote: false), hasLength(2));
    });
  });
}
