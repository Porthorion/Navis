import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';

// Every field off its default.
const _learned = SourceFeatures(
  live: Support.no,
  genres: Support.no,
  libraries: Support.yes,
  allSongs: Support.no,
  albumRatings: Support.yes,
  songPlayCounts: Support.yes,
  albumPlayCounts: Support.no,
  similarSongs: Support.no,
  lyricsById: Support.yes,
  writePlaylists: Support.no,
  replacePlaylist: Support.yes,
  stations: Support.unknown,
  transcodeSeek: Support.yes,
  likesOwner: FieldOwner.device,
  ratingsOwner: FieldOwner.device,
  serverVersion: '0.65.0',
);

void main() {
  test('writes only what is not default and reads it back', () {
    final written = _learned.writeTo(null);
    final stored = (jsonDecode(written) as Map)['features'] as Map;
    expect(stored, hasLength(16));
    expect(SourceFeatures.readFrom(written), _learned);

    final one = const SourceFeatures(genres: Support.no).writeTo(null);
    expect(jsonDecode(one), {
      'features': {'genres': 'no'},
    });
  });

  test('damage, wrong types and unknown words read as the default', () {
    for (final json in [
      null,
      '',
      '{',
      '[]',
      '"features"',
      '{}',
      '{"features":"no"}',
      '{"features":["genres"]}',
      '{"features":{"genres":false,"writePlaylists":0,"likesOwner":1,'
          '"serverVersion":7}}',
      '{"features":{"genres":"never","stations":"","ratingsOwner":"cloud"}}',
      '{"features":{"somethingNewer":"no"}}',
    ]) {
      expect(
        SourceFeatures.readFrom(json),
        const SourceFeatures(),
        reason: '$json',
      );
    }
    expect(
      SourceFeatures.readFrom('{"features":{"new":1,"genres":"no"}}'),
      const SourceFeatures(genres: Support.no),
    );
  });

  test('another server version forgets the answers', () {
    final written = _learned.writeTo(null);
    expect(
      SourceFeatures.readFrom(written, currentVersion: '0.65.0'),
      _learned,
    );
    expect(SourceFeatures.readFrom(written), _learned);
    expect(
      SourceFeatures.readFrom(written, currentVersion: '0.66.0'),
      const SourceFeatures(serverVersion: '0.66.0'),
    );
    // Learned before the server named a version.
    expect(
      SourceFeatures.readFrom(
        '{"features":{"genres":"no"}}',
        currentVersion: '1',
      ),
      const SourceFeatures(serverVersion: '1'),
    );
  });

  test('keeps every other key, and drops its own when all is default', () {
    const other = '{"extensions":[{"name":"formPost"}],"serverFingerprint":{}}';
    final written = _learned.writeTo(other);
    expect(
      jsonDecode(written),
      containsPair('serverFingerprint', <String, Object?>{}),
    );
    expect(ServerCapabilities.supportsFormPostIn(written), isTrue);
    expect(
      jsonDecode(const SourceFeatures().writeTo(written)),
      jsonDecode(other),
    );
    expect(
      jsonDecode(const SourceFeatures(genres: Support.no).writeTo('damaged')),
      {
        'features': {'genres': 'no'},
      },
    );
  });
}
