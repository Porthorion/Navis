import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/deezer_api_client.dart';
import 'package:navis/src/api/models/deezer_models.dart';
import 'package:navis/src/features/integrations/data/deezer_catalog.dart';
import 'package:navis/src/features/integrations/data/integration_json_cache.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/test_database.dart';

const _storedPatch = 'smart-you-might-like';

Future<void> _album(
  NavisDatabase db,
  int n, {
  DateTime? starred,
  int? songCount = 10,
  int? playCount,
}) => db
    .into(db.albumsTable)
    .insert(
      AlbumsTableCompanion.insert(
        id: 'a$n',
        name: 'Album $n',
        artistName: const Value('Artist'),
        starred: Value(starred),
        songCount: Value(songCount),
        playCount: Value(playCount),
      ),
    );

/// Seeds one weekly row; [albums] lists one recommended track per entry.
Future<void> _weekly(
  NavisDatabase db,
  String sourcePatch,
  List<int> albums, {
  String identifier = 'week-1',
  int matchedCount = 0,
}) => db.cacheDao.upsertListenBrainzWeeklyCache(
  ListenBrainzWeeklyCacheTableCompanion.insert(
    listenBrainzUserName: 'alice',
    sourcePatch: sourcePatch,
    playlistIdentifier: '$sourcePatch-$identifier',
    title: sourcePatch,
    recommendationsJson: jsonEncode([
      for (final (i, n) in albums.indexed)
        {
          'track': {
            'title': 'Track $i',
            'creator': 'Artist',
            'album': 'Album $n',
          },
          'status': 'unmatched',
        },
    ]),
    matchedCount: Value(matchedCount),
    fetchedAt: DateTime.utc(2026, 12, 20),
  ),
);

/// Answers album searches from [albums] by "artist album" query (or never,
/// while [gate] is open) and records the queries.
class _FakeDeezer extends DeezerCatalog {
  _FakeDeezer({this.albums = const {}, this.gate})
    : super(
        client: DeezerApiClient(dio: Dio()),
        cache: IntegrationJsonCache(),
      );

  final Map<String, DeezerAlbum> albums;
  final Completer<void>? gate;
  final List<String> queries = [];

  @override
  Future<List<DeezerAlbum>> searchAlbums(
    String query, {
    int limit = DeezerCatalog.searchLimit,
    CancelToken? cancelToken,
  }) async {
    queries.add(query);
    if (gate != null) await gate!.future;
    return [?albums[query]];
  }
}

DeezerAlbum _deezerAlbum(int id, String title) => DeezerAlbum(
  id: id,
  title: title,
  trackCount: 9,
  releaseDate: '2024-05-01',
  artist: const DeezerArtist(id: 1, name: 'Artist'),
);

Future<void> _remoteSeen(NavisDatabase db) => db
    .into(db.serverConfigTable)
    .insert(
      ServerConfigTableCompanion.insert(
        url: 'https://example.com',
        username: 'alice',
        apiVersion: '1.16.1',
        remoteCatalogueSeen: const Value(true),
      ),
    );

ProviderContainer _container(
  NavisDatabase db, {
  bool tokenValid = true,
  Stream<List<ListenBrainzDiscoverPlaylist>>? discover,
  DeezerCatalog? deezer,
  bool showRemote = true,
  String disabled = '[]',
}) {
  final container = ProviderContainer(
    overrides: <Override>[
      ...withTestDatabase(db),
      networkTypeProvider.overrideWith((ref) => NetworkType.wifi),
      appSettingsProvider.overrideWithValue(
        AsyncData(
          const AppSettingsModel.defaults().copyWith(
            listenBrainzScrobblingEnabled: true,
            listenBrainzTokenValid: tokenValid,
            listenBrainzUserName: 'Alice',
            showRemoteSearchResults: showRemote,
            disabledIntegrations: disabled,
          ),
        ),
      ),
      if (deezer != null) deezerCatalogProvider.overrideWithValue(deezer),
      // Home never waits for the network: a stream that never emits must not
      // hold the picks back.
      listenBrainzDiscoverStreamProvider.overrideWith(
        (ref) =>
            discover ??
            StreamController<List<ListenBrainzDiscoverPlaylist>>().stream,
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<List<String>> _smartIds(ProviderContainer container) async => [
  for (final album in await container.read(
    homeSmartYouMightLikeAlbumsProvider.future,
  ))
    album.id,
];

/// Reads the picks until [done] holds: the remote ones arrive in the
/// background, after Home already has its answer.
Future<List<String>> _smartIdsUntil(
  ProviderContainer container,
  bool Function(List<String>) done,
) async {
  var ids = await _smartIds(container);
  for (var i = 0; i < 100 && !done(ids); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    ids = await _smartIds(container);
  }
  return ids;
}

const _filters = (downloadedOnly: false, likedOnly: false);
const _gate = Timeout(Duration(seconds: 20));

void main() {
  late NavisDatabase db;

  setUp(() async {
    db = createTestDatabase();
    addTearDown(db.close);
    for (var n = 1; n <= 8; n++) {
      await _album(db, n);
    }
  });

  test(
    'picks come from the cached weekly playlists, strongest first',
    () async {
      await _weekly(db, 'weekly-exploration', [3, 3, 1, 2, 4]);
      await _weekly(db, 'weekly-jams', [5, 6, 3]);
      expect(await _smartIds(_container(db)), [
        'a3', // three tracks
        'a1', 'a2', 'a4', 'a5', 'a6', // one each: list order, exploration first
      ]);
    },
    timeout: _gate,
  );

  test('five picks do not qualify', () async {
    await _weekly(db, 'weekly-exploration', [1, 2, 3, 4, 5]);
    expect(await _smartIds(_container(db)), isEmpty);
  }, timeout: _gate);

  test('needs a valid token', () async {
    await _weekly(db, 'weekly-exploration', [1, 2, 3, 4, 5, 6]);
    expect(await _smartIds(_container(db, tokenValid: false)), isEmpty);
  }, timeout: _gate);

  test('starred, starred-song and well-played albums are dropped', () async {
    await db.delete(db.albumsTable).go();
    await _album(db, 1, starred: DateTime.utc(2026));
    await _album(db, 2);
    await _album(db, 3, playCount: 30);
    await _album(db, 4, playCount: 29);
    for (var n = 5; n <= 12; n++) {
      await _album(db, n);
    }
    await db
        .into(db.songsTable)
        .insert(
          SongsTableCompanion.insert(
            id: 's2',
            title: 'Starred',
            albumId: const Value('a2'),
            starred: Value(DateTime.utc(2026)),
          ),
        );
    await _weekly(db, 'weekly-exploration', [for (var n = 1; n <= 12; n++) n]);
    expect(await _smartIds(_container(db)), [
      'a4', 'a5', 'a6', 'a7', 'a8', 'a9', 'a10', 'a11', 'a12', //
    ]);
  }, timeout: _gate);

  group('Home showcase', () {
    test("smart picks first, then today's algorithm, capped at 12", () async {
      for (var n = 9; n <= 16; n++) {
        await _album(db, n);
      }
      await _weekly(db, 'weekly-exploration', [1, 2, 3, 4, 5, 6, 7]);
      final container = _container(db);
      final shown = await container.read(
        homeRandomAlbumShowcaseProvider(_filters).future,
      );
      expect(shown, hasLength(12));
      expect(shown.map((a) => a.id).take(7), [
        'a1', 'a2', 'a3', 'a4', 'a5', 'a6', 'a7', //
      ]);
      expect(shown.map((a) => a.id).toSet(), hasLength(12));
    }, timeout: _gate);

    test("without qualified picks today's algorithm is unchanged", () async {
      await _weekly(db, 'weekly-exploration', [1, 2, 3]);
      final container = _container(db);
      final shown = await container.read(
        homeRandomAlbumShowcaseProvider(_filters).future,
      );
      expect(shown.map((a) => a.id).toSet(), {
        for (var n = 1; n <= 8; n++) 'a$n',
      });
    }, timeout: _gate);

    test('liked and downloaded filters skip smart picks', () async {
      await _weekly(db, 'weekly-exploration', [1, 2, 3, 4, 5, 6]);
      final container = _container(db);
      expect(
        await container.read(
          homeRandomAlbumShowcaseProvider((
            downloadedOnly: false,
            likedOnly: true,
          )).future,
        ),
        isEmpty,
      );
    }, timeout: _gate);
  });

  group('cache', () {
    Future<String> stored() async =>
        (await db.cacheDao.getListenBrainzWeeklyCacheForUser('alice'))
            .singleWhere((row) => row.sourcePatch == _storedPatch)
            .recommendationsJson;

    test('picks persist in the weekly cache table under their key', () async {
      await _weekly(db, 'weekly-exploration', [1, 2, 3, 4, 5, 6]);
      await _smartIds(_container(db));
      final row = (await db.cacheDao.getListenBrainzWeeklyCacheForUser('alice'))
          .singleWhere((row) => row.sourcePatch == _storedPatch);
      expect(row.weekMarker, contains('weekly-exploration-week-1'));
      expect(row.recommendationsJson, contains('"a1"'));
    }, timeout: _gate);

    test('the same week and library reuse the stored picks', () async {
      await _weekly(db, 'weekly-exploration', [1, 2, 3, 4, 5, 6]);
      await _smartIds(_container(db));
      // Swap the stored picks; a recompute would restore a1..a6.
      final row = (await db.cacheDao.getListenBrainzWeeklyCacheForUser('alice'))
          .singleWhere((row) => row.sourcePatch == _storedPatch);
      await db.cacheDao.upsertListenBrainzWeeklyCache(
        row
            .toCompanion(false)
            .copyWith(
              recommendationsJson: Value(
                (await stored()).replaceAll('"a1"', '"a8"'),
              ),
            ),
      );
      expect(await _smartIds(_container(db)), contains('a8'));
    }, timeout: _gate);

    test('a new week recomputes', () async {
      await _weekly(db, 'weekly-exploration', [1, 2, 3, 4, 5, 6]);
      await _smartIds(_container(db));
      await _weekly(db, 'weekly-exploration', [
        3,
        4,
        5,
        6,
        7,
        8,
      ], identifier: 'week-2');
      expect(await _smartIds(_container(db)), [
        'a3', 'a4', 'a5', 'a6', 'a7', 'a8', //
      ]);
    }, timeout: _gate);

    test('a rematch (matched count changed) recomputes', () async {
      await _weekly(db, 'weekly-exploration', [1, 2, 3, 4, 5, 6]);
      await _smartIds(_container(db));
      await _weekly(db, 'weekly-exploration', [
        2,
        3,
        4,
        5,
        6,
        7,
      ], matchedCount: 2);
      expect(await _smartIds(_container(db)), [
        'a2', 'a3', 'a4', 'a5', 'a6', 'a7', //
      ]);
    }, timeout: _gate);

    test('the weekly loader ignores the stored picks row', () async {
      await _weekly(db, 'weekly-exploration', [1, 2, 3, 4, 5, 6]);
      await _smartIds(_container(db));
      final container = _container(db);
      // Reading the weekly playlists from the cache must not trip on the row.
      final playlists = await db.cacheDao.getListenBrainzWeeklyCacheForUser(
        'alice',
      );
      expect(playlists.map((row) => row.sourcePatch), contains(_storedPatch));
      expect(await _smartIds(container), hasLength(6));
    }, timeout: _gate);
  });

  group('remote picks', () {
    // Five library albums plus two the library lacks: only with the remote
    // ones does the row qualify.
    Future<void> seed() => _weekly(db, 'weekly-exploration', [
      1, 2, 3, 4, 5, 20, 21, 20, //
    ]);
    Map<String, DeezerAlbum> deezerHits() => {
      'Artist Album 20': _deezerAlbum(20, 'Album 20'),
      'Artist Album 21': _deezerAlbum(21, 'Album 21'),
    };

    test(
      'unmatched albums resolve in the background and rank by strength',
      () async {
        await seed();
        await _remoteSeen(db);
        final deezer = _FakeDeezer(albums: deezerHits());
        final container = _container(db, deezer: deezer);
        expect(await _smartIds(container), isEmpty); // Home did not wait
        final ids = await _smartIdsUntil(container, (ids) => ids.length == 7);
        expect(ids, [
          'ext-deezer-album-20', // two tracks
          'a1', 'a2', 'a3', 'a4', 'a5', 'ext-deezer-album-21',
        ]);
        final card = (await container.read(
          homeSmartYouMightLikeAlbumsProvider.future,
        )).first;
        expect(card.isExternal, isTrue);
        expect(card.name, 'Album 20');
        expect(card.songCount, 9);
        expect(card.year, 2024);
      },
      timeout: _gate,
    );

    test('Home never waits for Deezer', () async {
      await seed();
      await _remoteSeen(db);
      final deezer = _FakeDeezer(gate: Completer<void>());
      final container = _container(db, deezer: deezer);
      await _smartIds(container).timeout(const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(deezer.queries, isNotEmpty);
    }, timeout: _gate);

    test('a miss is cached, so Deezer is asked once per group', () async {
      await seed();
      await _remoteSeen(db);
      final deezer = _FakeDeezer(
        albums: {'Artist Album 20': _deezerAlbum(20, 'Something Else')},
      );
      final container = _container(db, deezer: deezer);
      await _smartIdsUntil(container, (_) => deezer.queries.length >= 2);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final asked = deezer.queries.length;
      expect(asked, 2);
      await _smartIds(_container(db, deezer: deezer));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(deezer.queries, hasLength(asked));
      expect(await _smartIds(container), isEmpty);
    }, timeout: _gate);

    test('no Deezer calls when the server has no remote catalogue', () async {
      await seed();
      final deezer = _FakeDeezer(albums: deezerHits());
      await _smartIds(_container(db, deezer: deezer));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(deezer.queries, isEmpty);
    }, timeout: _gate);

    test('no Deezer calls with Show Remote Results off', () async {
      await seed();
      await _remoteSeen(db);
      final deezer = _FakeDeezer(albums: deezerHits());
      await _smartIds(_container(db, deezer: deezer, showRemote: false));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(deezer.queries, isEmpty);
    }, timeout: _gate);

    test('no Deezer calls with the Deezer service off', () async {
      await seed();
      await _remoteSeen(db);
      final deezer = _FakeDeezer(albums: deezerHits());
      await _smartIds(_container(db, deezer: deezer, disabled: '["deezer"]'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(deezer.queries, isEmpty);
    }, timeout: _gate);

    test(
      'switching Show Remote Results off hides the cached remote picks',
      () async {
        await seed();
        await _remoteSeen(db);
        final deezer = _FakeDeezer(albums: deezerHits());
        await _smartIdsUntil(
          _container(db, deezer: deezer),
          (ids) => ids.length == 7,
        );
        expect(
          await _smartIds(_container(db, deezer: deezer, showRemote: false)),
          isEmpty,
        );
      },
      timeout: _gate,
    );
  });

  group('toggle', () {
    test('Smart You Might Like off keeps today\'s algorithm', () async {
      await _weekly(db, 'weekly-exploration', [1, 2, 3, 4, 5, 6]);
      expect(
        await _smartIds(
          _container(db, disabled: '["listenbrainz.smartYouMightLike"]'),
        ),
        isEmpty,
      );
    }, timeout: _gate);

    test('needs the weekly playlists switched on', () async {
      await _weekly(db, 'weekly-exploration', [1, 2, 3, 4, 5, 6]);
      expect(
        await _smartIds(
          _container(db, disabled: '["listenbrainz.weeklyPlaylists"]'),
        ),
        isEmpty,
      );
    }, timeout: _gate);
  });
}
