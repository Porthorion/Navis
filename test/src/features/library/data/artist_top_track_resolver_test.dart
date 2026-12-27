import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/integrations/data/integration_call_recorder.dart';
import 'package:navis/src/features/integrations/data/integration_json_cache.dart';
import 'package:navis/src/features/library/data/artist_top_track_match_store.dart';
import 'package:navis/src/features/library/data/artist_top_track_resolver.dart';
import 'package:navis/src/features/library/data/provisional_search_songs.dart';
import 'package:navis/src/features/library/domain/artist_top_track.dart';

import '../../../../helpers/test_database.dart';

/// Answers `search3` with [results] for a query starting with the key, or
/// fails for a key in [failing]; optionally holds every search at [gate].
class _FakeSubsonic extends SubsonicApiClient {
  new()
    : super(
        idKey: '',
        baseUrl: 'https://example.com',
        authConfig: const SubsonicAuthConfig(
          username: 'user',
          password: 'pass',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
      );

  final Map<String, List<Song>> results = <String, List<Song>>{};
  final Set<String> failing = <String>{};
  final List<String> queries = <String>[];
  Completer<void>? gate;

  @override
  Future<SearchResult3> search3({
    required String query,
    int artistCount = 20,
    int albumCount = 20,
    int songCount = 20,
    int artistOffset = 0,
    int albumOffset = 0,
    int songOffset = 0,
    CancelToken? cancelToken,
  }) async {
    queries.add(query);
    await (gate?.future ?? Future<void>.delayed(Duration.zero));
    for (final key in failing) {
      if (query.startsWith('$key ')) throw StateError('search failed');
    }
    for (final MapEntry(:key, :value) in results.entries) {
      if (query.startsWith('$key ')) return SearchResult3(songs: value);
    }
    return const SearchResult3();
  }
}

ArtistTopTrackSeed _seed(int rank, String title, {String artist = 'Known'}) =>
    ArtistTopTrackSeed(
      rank: rank,
      title: title,
      artist: artist,
      source: ArtistTopTrackSource.deezer,
    );

Song _remote(String title, {String artist = 'Known', int id = 1}) => Song(
  id: 'ext-deezer-song-$id',
  title: title,
  artist: artist,
  artistId: 'ext-deezer-artist-$id',
  album: 'Remote Album',
  albumId: 'ext-deezer-album-$id',
  isExternal: true,
);

Song _server(String title, {String artist = 'Known'}) => Song(
  id: 'server-$title',
  title: title,
  artist: artist,
  artistId: 'artist-known',
  album: 'Server Album',
  albumId: 'album-server',
  isExternal: false,
);

void main() {
  late Directory cacheRoot;
  late DateTime now;
  late NavisDatabase db;
  late _FakeSubsonic api;
  late ArtistTopTrackMatchStore store;

  setUp(() {
    cacheRoot = Directory.systemTemp.createTempSync('top_track_resolver_');
    now = DateTime.now();
    db = createTestDatabase();
    api = _FakeSubsonic();
    final root = cacheRoot;
    // A store that keeps entries for a week, like Trending's.
    store = ArtistTopTrackMatchStore(
      cache: IntegrationJsonCache(readRootDirectory: () async => root),
      namespace: 'test.matches',
      keepFor: const Duration(days: 7),
      now: () => now,
    );
  });

  tearDown(() async {
    await store.whenSaved();
    await db.close();
    if (cacheRoot.existsSync()) cacheRoot.deleteSync(recursive: true);
  });

  ArtistTopTrackResolver resolver({IntegrationCallRecorder? recorder}) =>
      ArtistTopTrackResolver(
        libraryDao: db.libraryDao,
        api: api,
        store: store,
        recorder: recorder ?? IntegrationCallRecorder(),
      );

  Future<List<List<ResolvedArtistTopTrack>>> emissions(
    ArtistTopTrackResolver resolver,
    List<ArtistTopTrackSeed> seeds, {
    bool researchUnmatched = false,
    bool yieldPendingRows = false,
    int? progressEvery,
    int searchWorkers = 4,
  }) async {
    final result = await resolver
        .resolve(
          artistId: 'list',
          seeds: seeds,
          cancelToken: CancelToken(),
          researchUnmatched: researchUnmatched,
          yieldPendingRows: yieldPendingRows,
          progressEvery: progressEvery,
          searchWorkers: searchWorkers,
        )
        .toList();
    await store.whenSaved();
    return result;
  }

  test('local artist fallback resolves fuzzy titles in seed order without searches', () async {
    await db.libraryDao.upsertSongs(<SongsTableCompanion>[
      SongsTableCompanion.insert(
        id: 'lib-Alpha',
        title: 'Alpha',
        artistName: const Value('Known'),
      ),
      SongsTableCompanion.insert(
        id: 'lib-Bravo',
        title: 'Bravo',
        artistName: const Value('Known Ensemble'),
      ),
    ]);

    final result = await emissions(resolver(), <ArtistTopTrackSeed>[
      _seed(1, 'Bravo Extended'),
      _seed(2, 'Alpha Extended'),
    ]);

    expect(result, hasLength(1));
    expect(result.single.map((track) => track.rank), [1, 2]);
    expect(result.single.map((track) => track.resolvedSong?.id), [
      'lib-Bravo',
      'lib-Alpha',
    ]);
    expect(api.queries, isEmpty);
  }, skip: !sqliteAvailable);

  test('local matching yields to the event queue between seeds', () async {
    final seeds = [
      for (var i = 0; i < 9; i++) _seed(i + 1, 'Song $i Extended'),
    ];
    await db.libraryDao.upsertSongs(<SongsTableCompanion>[
      for (var i = 0; i < seeds.length; i++)
        SongsTableCompanion.insert(
          id: 'lib-$i',
          title: 'Song $i',
          artistName: const Value('Known'),
        ),
    ]);

    var localMatches = 0;
    final eventObservedMatches = Completer<int>();
    final root = cacheRoot;
    store = ArtistTopTrackMatchStore(
      cache: IntegrationJsonCache(readRootDirectory: () async => root),
      namespace: 'test.yields',
      now: () {
        // An empty store has no freshness checks: the clock is first read
        // when step 3 records a local match. Fewer than 500 candidates also
        // exclude snapshot-building yields from this observation.
        localMatches++;
        if (localMatches == 1) {
          Timer.run(() => eventObservedMatches.complete(localMatches));
        }
        return now;
      },
    );

    final result = await emissions(resolver(), seeds);
    final observed = await eventObservedMatches.future;

    expect(observed, greaterThan(0));
    expect(observed, lessThan(seeds.length));
    expect(localMatches, seeds.length);
    expect(result.single.map((track) => track.resolvedSong?.id), [
      for (var i = 0; i < seeds.length; i++) 'lib-$i',
    ]);
    expect(api.queries, isEmpty);
  }, skip: !sqliteAvailable);

  test(
    'a copy on the server wins over a remote result and is stored',
    () async {
      api.results['Alpha'] = <Song>[_remote('Alpha'), _server('Alpha')];

      final first = await emissions(resolver(), <ArtistTopTrackSeed>[
        _seed(1, 'Alpha'),
      ]);
      expect(first.last.single.resolvedSong?.id, 'server-Alpha');
      // Stored as a provisional row, so the next pass finds it locally.
      final row = await db.libraryDao.getSongById('server-Alpha');
      expect(row?.isProvisional, isTrue);

      api.queries.clear();
      final second = await emissions(resolver(), <ArtistTopTrackSeed>[
        _seed(1, 'Alpha'),
      ]);
      expect(second.single.single.resolvedSong?.id, 'server-Alpha');
      expect(api.queries, isEmpty);
    },
    skip: !sqliteAvailable,
  );

  test('a remote match is kept when no server copy exists', () async {
    api.results['Alpha'] = <Song>[_remote('Alpha')];
    final first = await emissions(resolver(), <ArtistTopTrackSeed>[
      _seed(1, 'Alpha'),
    ]);
    expect(first.last.single.resolvedSong?.id, 'ext-deezer-song-1');
    // Remote songs are not stored in the library.
    expect(await db.libraryDao.getSongById('ext-deezer-song-1'), isNull);
  }, skip: !sqliteAvailable);

  group('a remembered remote match older than a day', () {
    setUp(() async {
      api.results['Alpha'] = <Song>[_remote('Alpha')];
      await emissions(resolver(), <ArtistTopTrackSeed>[_seed(1, 'Alpha')]);
      api.queries.clear();
      now = now.add(const Duration(hours: 25));
    });

    test('is never replaced by another remote result', () async {
      api.results['Alpha'] = <Song>[_remote('Alpha', id: 2)];
      final recorder = IntegrationCallRecorder();
      final result = await emissions(
        resolver(recorder: recorder),
        <ArtistTopTrackSeed>[_seed(1, 'Alpha')],
      );
      expect(api.queries, hasLength(1));
      // The remote song shows while the server is checked, and stays.
      expect(result.first.single.resolvedSong?.id, 'ext-deezer-song-1');
      expect(result.first.single.isMatching, isFalse);
      expect(result.last.single.resolvedSong?.id, 'ext-deezer-song-1');
      final span = recorder.recentSpans().lastWhere(
        (span) => span.name == 'topSongs.serverMatch',
      );
      expect(span.counts['upgradeChecks'], 1);
      expect(span.counts['upgraded'], 0);

      // Remembered as remote again: no search for another day.
      api.queries.clear();
      final next = await emissions(resolver(), <ArtistTopTrackSeed>[
        _seed(1, 'Alpha'),
      ]);
      expect(api.queries, isEmpty);
      expect(next.single.single.resolvedSong?.id, 'ext-deezer-song-1');
    }, skip: !sqliteAvailable);

    test('survives a failed search', () async {
      api.failing.add('Alpha');
      final result = await emissions(resolver(), <ArtistTopTrackSeed>[
        _seed(1, 'Alpha'),
      ]);
      expect(result.last.single.resolvedSong?.id, 'ext-deezer-song-1');
      // Not marked checked: the next resolve searches again.
      api
        ..failing.clear()
        ..queries.clear();
      await emissions(resolver(), <ArtistTopTrackSeed>[_seed(1, 'Alpha')]);
      expect(api.queries, hasLength(1));
    }, skip: !sqliteAvailable);

    test('switches to a copy on the server', () async {
      api.results['Alpha'] = <Song>[_remote('Alpha'), _server('Alpha')];
      final recorder = IntegrationCallRecorder();
      final result = await emissions(
        resolver(recorder: recorder),
        <ArtistTopTrackSeed>[_seed(1, 'Alpha')],
      );
      expect(result.last.single.resolvedSong?.id, 'server-Alpha');
      final span = recorder.recentSpans().lastWhere(
        (span) => span.name == 'topSongs.serverMatch',
      );
      expect(span.counts['upgraded'], 1);
    }, skip: !sqliteAvailable);
  });

  test(
    'unmatched songs wait a day, unless a manual refresh asks again',
    () async {
      final seeds = <ArtistTopTrackSeed>[_seed(1, 'Alpha')];
      final shared = resolver();
      await emissions(shared, seeds);
      expect(api.queries, hasLength(1));

      await emissions(shared, seeds);
      expect(api.queries, hasLength(1));

      // A day later the same remembered unmatched song is searched again.
      now = now.add(const Duration(hours: 25));
      final later = await emissions(resolver(), seeds);
      expect(api.queries, <String>['Alpha Known', 'Alpha Known']);
      expect(later.last.single.resolvedSong, isNull);

      // A manual refresh searches again, even with this session's earlier
      // search still fresh.
      api.results['Alpha'] = <Song>[_remote('Alpha')];
      final refreshed = await emissions(shared, seeds, researchUnmatched: true);
      expect(api.queries, hasLength(3));
      expect(refreshed.last.single.resolvedSong?.id, 'ext-deezer-song-1');
    },
    skip: !sqliteAvailable,
  );

  group('a remote song the library holds as a row', () {
    // A remote match that was played (or whose menu opened) is stored as a
    // provisional external row.
    setUp(() async {
      api.results['Alpha'] = <Song>[_remote('Alpha')];
      await emissions(resolver(), <ArtistTopTrackSeed>[_seed(1, 'Alpha')]);
      await persistProvisionalSearchSongs(db.libraryDao, <Song>[
        _remote('Alpha'),
      ]);
      expect(
        (await db.libraryDao.getSongById('ext-deezer-song-1'))?.isExternal,
        isTrue,
      );
      api.queries.clear();
    });

    test('stays remote and unsearched while fresh', () async {
      final result = await emissions(resolver(), <ArtistTopTrackSeed>[
        _seed(1, 'Alpha'),
      ]);
      expect(result.single.single.resolvedSong?.id, 'ext-deezer-song-1');
      expect(api.queries, isEmpty);
    }, skip: !sqliteAvailable);

    test('is checked for a server copy after a day', () async {
      now = now.add(const Duration(hours: 25));
      api.results['Alpha'] = <Song>[_remote('Alpha'), _server('Alpha')];
      final result = await emissions(resolver(), <ArtistTopTrackSeed>[
        _seed(1, 'Alpha'),
      ]);
      expect(api.queries, hasLength(1));
      expect(result.first.single.resolvedSong?.id, 'ext-deezer-song-1');
      expect(result.last.single.resolvedSong?.id, 'server-Alpha');
    }, skip: !sqliteAvailable);

    test('switches to a library copy without a search', () async {
      await db.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(
          id: 'lib-Alpha',
          title: 'Alpha',
          artistName: const Value('Known'),
        ),
      ]);
      final result = await emissions(resolver(), <ArtistTopTrackSeed>[
        _seed(1, 'Alpha'),
      ]);
      expect(result.single.single.resolvedSong?.id, 'lib-Alpha');
      expect(api.queries, isEmpty);
    }, skip: !sqliteAvailable);

    test('held by its Deezer id is upgradeable too', () async {
      // No remembered match: only the ext-deezer-song row and the Deezer id.
      final root = cacheRoot;
      store = ArtistTopTrackMatchStore(
        cache: IntegrationJsonCache(readRootDirectory: () async => root),
        namespace: 'other.matches',
        keepFor: const Duration(days: 7),
        now: () => now,
      );
      api.results['Alpha'] = <Song>[_server('Alpha')];
      final result = await emissions(resolver(), <ArtistTopTrackSeed>[
        const ArtistTopTrackSeed(
          rank: 1,
          title: 'Alpha',
          artist: 'Known',
          source: ArtistTopTrackSource.deezer,
          deezerTrackId: 1,
        ),
      ]);
      expect(result.first.single.resolvedSong?.id, 'ext-deezer-song-1');
      expect(result.last.single.resolvedSong?.id, 'server-Alpha');
    }, skip: !sqliteAvailable);
  });

  test('pending rows show first and progress arrives in batches', () async {
    await db.libraryDao.upsertSongs(<SongsTableCompanion>[
      SongsTableCompanion.insert(
        id: 'lib-Alpha',
        title: 'Alpha',
        artistName: const Value('Known'),
      ),
    ]);
    final seeds = <ArtistTopTrackSeed>[
      _seed(1, 'Alpha'),
      _seed(2, 'Bravo'),
      _seed(3, 'Charlie'),
      _seed(4, 'Delta'),
      _seed(5, 'Echo'),
    ];
    api.results['Bravo'] = <Song>[_remote('Bravo', id: 2)];

    final result = await emissions(
      resolver(),
      seeds,
      yieldPendingRows: true,
      progressEvery: 2,
      searchWorkers: 1,
    );

    // The local pass: Alpha from the library, the rest still matching.
    expect(result.first.map((track) => track.isMatching), <bool>[
      false,
      true,
      true,
      true,
      true,
    ]);
    expect(result.first.first.resolvedSong?.id, 'lib-Alpha');
    // After two searches, then the end.
    expect(result, hasLength(3));
    expect(result[1].map((track) => track.isMatching), <bool>[
      false,
      false,
      false,
      true,
      true,
    ]);
    expect(result[1][1].resolvedSong?.id, 'ext-deezer-song-2');
    expect(result.last.any((track) => track.isMatching), isFalse);
    expect(result.last.map((track) => track.rank), <int>[1, 2, 3, 4, 5]);
  }, skip: !sqliteAvailable);

  test('nothing local: pending rows only when asked for', () async {
    final seeds = <ArtistTopTrackSeed>[_seed(1, 'Alpha')];
    final quiet = await emissions(resolver(), seeds);
    expect(quiet, hasLength(1));
    expect(quiet.single.single.isMatching, isFalse);

    final pending = await emissions(resolver(), <ArtistTopTrackSeed>[
      _seed(2, 'Bravo'),
    ], yieldPendingRows: true);
    expect(pending, hasLength(2));
    expect(pending.first.single.isMatching, isTrue);
    expect(pending.last.single.isMatching, isFalse);
  }, skip: !sqliteAvailable);

  test('the default store forgets a remote match after a day', () async {
    final root = cacheRoot;
    store = ArtistTopTrackMatchStore(
      cache: IntegrationJsonCache(readRootDirectory: () async => root),
      now: () => now,
    );
    api.results['Alpha'] = <Song>[_remote('Alpha')];
    await emissions(resolver(), <ArtistTopTrackSeed>[_seed(1, 'Alpha')]);
    now = now.add(const Duration(hours: 25));
    expect(await store.load('list'), isEmpty);
  }, skip: !sqliteAvailable);
}
