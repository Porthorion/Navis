import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/utils/artist_utils.dart';

const _a = ArtistRef(id: '1', name: 'Kali Uchis');
const _b = ArtistRef(id: '2', name: 'Tyler, The Creator');
const _noId = ArtistRef(id: '', name: 'Bootsy Collins');

void main() {
  group('songArtistLine', () {
    test('joins every listed name, keeping commas and id-less entries', () {
      expect(
        songArtistLine(const [_a, _b, _noId], 'Kali Uchis'),
        'Kali Uchis • Tyler, The Creator • Bootsy Collins',
      );
    });

    test('keeps the artist name for no list or a single artist', () {
      expect(songArtistLine(null, 'A feat. B'), 'A feat. B');
      expect(songArtistLine(const [_a], 'Kali Uchis & Co'), 'Kali Uchis & Co');
      expect(songArtistLine(null, null), isNull);
    });
  });

  group('agreedSongArtists', () {
    test('returns the list every song carries', () {
      expect(
        agreedSongArtists(const [
          [_a, _b],
          [_a, _b],
        ]),
        const [_a, _b],
      );
    });

    test('is empty when songs differ, one has no list or there are none', () {
      expect(
        agreedSongArtists(const [
          [_a, _b],
          [_a],
        ]),
        isEmpty,
      );
      expect(
        agreedSongArtists(const [
          [_a],
          null,
        ]),
        isEmpty,
      );
      expect(agreedSongArtists(const []), isEmpty);
    });
  });
}
