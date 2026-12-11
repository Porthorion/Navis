import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/listenbrainz_playlist.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/home/presentation/home_deezer_providers.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/library/domain/artist_top_track.dart';

import '../../../../helpers/test_database.dart';

const _all = (downloadedOnly: false, likedOnly: false);

const _album = HomeRandomShowcaseAlbum(
  id: 'a',
  name: 'Album',
  source: HomeRandomShowcaseSource.serverRandom,
);

const _weekly = <ListenBrainzDiscoverPlaylist>[
  ListenBrainzDiscoverPlaylist(
    playlist: ListenBrainzPlaylist(
      identifier: 'jams',
      title: 'Weekly Jams',
      sourcePatch: 'weekly-jams',
      tracks: <ListenBrainzPlaylistTrack>[],
    ),
    recommendations: <ListenBrainzResolvedRecommendation>[],
    matchingComplete: true,
  ),
  ListenBrainzDiscoverPlaylist(
    playlist: ListenBrainzPlaylist(
      identifier: 'exploration',
      title: 'Weekly Exploration',
      sourcePatch: 'weekly-exploration',
      tracks: <ListenBrainzPlaylistTrack>[],
    ),
    recommendations: <ListenBrainzResolvedRecommendation>[],
    matchingComplete: false,
  ),
];

void main() {
  late NavisDatabase database;

  setUp(() => database = createTestDatabase());
  tearDown(() => database.close());

  ProviderContainer container(Future<List<HomeRandomShowcaseAlbum>> albums) {
    final c = ProviderContainer(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          listenBrainzDiscoverStreamProvider.overrideWith(
            (ref) => Stream.value(_weekly),
          ),
          homeTrendingProvider.overrideWith(
            (ref) => Stream.value(<ResolvedArtistTopTrack>[
              for (var i = 1; i <= 8; i++)
                ResolvedArtistTopTrack(
                  rank: i,
                  title: 'T$i',
                  artist: 'Known',
                  resolvedSong: Song(id: 's$i', title: 'T$i', coverArt: 'c$i'),
                ),
            ]),
          ),
          homeRandomAlbumShowcaseProvider.overrideWith(
            (ref, filters) => albums,
          ),
        ],
      ),
    );
    addTearDown(c.dispose);
    return c;
  }

  test('You Might Like yields library albums only', () async {
    final c = container(Future.value(const [_album]));
    final subscription = c.listen(homeRandomShowcaseProvider(_all), (_, _) {});
    addTearDown(subscription.close);
    await c.read(homeRandomAlbumShowcaseProvider(_all).future);

    final items = c.read(homeRandomShowcaseProvider(_all)).requireValue;
    expect(items.map((item) => item.stableId), <String>['album:a']);
  });

  test('while albums load it stays loading, no staged playlists', () async {
    final pending = Completer<List<HomeRandomShowcaseAlbum>>();
    final c = container(pending.future);
    final subscription = c.listen(homeRandomShowcaseProvider(_all), (_, _) {});
    addTearDown(subscription.close);

    expect(
      c.read(homeRandomShowcaseProvider(_all)),
      isA<AsyncLoading<List<HomeRandomShowcaseItem>>>(),
    );
    pending.complete(const [_album]);
  });
}
