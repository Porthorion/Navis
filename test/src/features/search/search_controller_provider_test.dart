import 'dart:async';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart'
    show DatabaseConnection, Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meta/meta.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/integrations/data/deezer_catalog.dart';
import 'package:navis/src/features/integrations/data/integration_call_recorder.dart';
import 'package:navis/src/features/integrations/data/integration_json_cache.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/api/deezer_api_client.dart';
import 'package:navis/src/features/search/domain/deezer_search_boost.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../helpers/test_database.dart';
import '../../../helpers/reachability_fakes.dart';

class _FakeSearchApiClient extends SubsonicApiClient {
  new(this._handler)
    : super(
        idKey: '',
        baseUrl: 'https://example.com',
        authConfig: const SubsonicAuthConfig(
          username: 'alice',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
      );

  final Future<SearchResult3> Function(_Search3Call call) _handler;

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
  }) {
    return _handler(
      _Search3Call(
        query: query,
        artistCount: artistCount,
        albumCount: albumCount,
        songCount: songCount,
        artistOffset: artistOffset,
        albumOffset: albumOffset,
        songOffset: songOffset,
      ),
    );
  }
}

@immutable
class _Search3Call {
  const new({
    required this.query,
    required this.artistCount,
    required this.albumCount,
    required this.songCount,
    required this.artistOffset,
    required this.albumOffset,
    required this.songOffset,
  });

  final String query;
  final int artistCount;
  final int albumCount;
  final int songCount;
  final int artistOffset;
  final int albumOffset;
  final int songOffset;
}

ProviderContainer _createContainer(
  NavisDatabase database, {
  SubsonicApiClient? api,
  bool online = true,
  IntegrationPolicy policy = const IntegrationPolicy.denyAll(),
  List<Override> overrides = const <Override>[],
}) {
  return ProviderContainer(
    overrides: withTestDatabase(
      database,
      overrides: <Override>[
        serverReachabilityControllerProvider.overrideWith(
          () => StaticReachabilityController(
            ServerReachabilityState(
              status: online
                  ? ServerReachabilityStatus.online
                  : ServerReachabilityStatus.offline,
            ),
          ),
        ),
        subsonicApiProvider.overrideWithValue(api),
        integrationPolicyProvider.overrideWithValue(policy),
        ...overrides,
      ],
    ),
  );
}

/// A Deezer catalogue that answers from [tracks] and [artists] (or
/// from [gate] once it completes) and records every search it receives.
class _FakeDeezerCatalog extends DeezerCatalog {
  new({
    this.tracks = const <DeezerTrack>[],
    this.artists = const <DeezerArtist>[],
    this.gate,
    this.fail = false,
  }) : super(
         client: DeezerApiClient(dio: Dio()),
         cache: IntegrationJsonCache(),
       );

  final List<DeezerTrack> tracks;
  final List<DeezerArtist> artists;
  final Completer<void>? gate;
  final bool fail;
  final List<String> calls = <String>[];
  final List<CancelToken?> tokens = <CancelToken?>[];

  Future<T> _answer<T>(String call, T value, CancelToken? token) async {
    calls.add(call);
    tokens.add(token);
    await gate?.future;
    if (fail) throw const DeezerApiException(code: 4);
    return value;
  }

  @override
  Future<List<DeezerTrack>> searchTracks(
    String query, {
    int limit = DeezerCatalog.searchLimit,
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) => _answer('tracks:$query', tracks, cancelToken);

  @override
  Future<List<DeezerArtist>> searchArtists(
    String query, {
    int limit = DeezerCatalog.searchLimit,
    CancelToken? cancelToken,
  }) => _answer('artists:$query', artists, cancelToken);

  @override
  Future<List<DeezerAlbum>> searchAlbums(
    String query, {
    int limit = DeezerCatalog.searchLimit,
    CancelToken? cancelToken,
    bool background = false,
    bool retryQuota = true,
  }) => _answer('albums:$query', const <DeezerAlbum>[], cancelToken);
}

Future<void> _insertArtist(
  NavisDatabase database, {
  required String id,
  required String name,
}) {
  return database
      .into(database.artistsTable)
      .insert(ArtistsTableCompanion.insert(id: id, name: name));
}

Future<void> _insertAlbum(
  NavisDatabase database, {
  required String id,
  required String name,
}) {
  return database
      .into(database.albumsTable)
      .insert(
        AlbumsTableCompanion.insert(
          id: id,
          name: name,
          artistName: const Value('Cached Artist'),
        ),
      );
}

Future<void> _insertSong(
  NavisDatabase database, {
  required String id,
  required String title,
}) {
  return database
      .into(database.songsTable)
      .insert(
        SongsTableCompanion.insert(
          id: id,
          title: title,
          artistName: const Value('Cached Artist'),
          albumName: const Value('Cached Album'),
        ),
      );
}

Future<void> _waitForEmissions(
  List<SearchResultsState> emissions,
  int count,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (emissions.length < count) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Expected $count search emissions, got ${emissions.length}.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Waits for the settled state (server and Deezer answered, or failed). With
/// a fast server it is the only emission: the local results paint first only
/// when the answer takes past [kSearchFirstPaintBudget].
Future<void> _waitForSettled(List<SearchResultsState> emissions) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (emissions.isEmpty || emissions.last.isWaitingForApi) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Search never settled (${emissions.length} emissions).');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

ProviderSubscription<AsyncValue<SearchResultsState?>> _listenToSearch(
  ProviderContainer container,
  List<SearchResultsState> emissions,
) {
  return container.listen<AsyncValue<SearchResultsState?>>(
    debouncedSearchProvider,
    (_, next) {
      final value = next.asData?.value;
      if (value != null) {
        emissions.add(value);
      }
    },
    fireImmediately: true,
  );
}

/// A local search that waits on [artistsGate] (artists) or [genresGate]
/// (genres), to hold the provider build between its debounce and its next
/// `ref` use while a newer query arrives.
class _GatedLibraryDao extends LibraryDao {
  new(super.attachedDatabase, this.artistsGate, this.genresGate);

  final Completer<void> artistsGate;
  final Completer<void> genresGate;

  @override
  Future<List<ArtistsTableData>> searchArtistsLocal(
    String query, {
    int limit = 20,
    bool includeInitials = false,
  }) async {
    await artistsGate.future;
    return await super.searchArtistsLocal(
      query,
      limit: limit,
      includeInitials: includeInitials,
    );
  }

  @override
  Future<List<GenreSummary>> searchGenres(
    String query, {
    int limit = 10,
    bool downloadedOnly = false,
  }) async {
    await genresGate.future;
    return await super.searchGenres(
      query,
      limit: limit,
      downloadedOnly: downloadedOnly,
    );
  }
}

class _GatedDatabase extends NavisDatabase {
  new(this.artistsGate, this.genresGate)
    : super(
        DatabaseConnection(
          NativeDatabase.memory(setup: registerSearchFoldFunction),
          closeStreamsSynchronously: true,
        ),
      );

  final Completer<void> artistsGate;
  final Completer<void> genresGate;

  @override
  // Swaps in the gated DAO; the generated database declares it as a field.
  // ignore: overridden_fields
  late final LibraryDao libraryDao = _GatedLibraryDao(
    this,
    artistsGate,
    genresGate,
  );
}

void main() {
  test('checking keeps search online until an outage is confirmed', () {
    final container = ProviderContainer(
      overrides: [
        serverReachabilityControllerProvider.overrideWith(
          () => StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.checking,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(searchIsOfflineProvider), isFalse);
  });

  // Types "lov", lets its build reach the gated search, types on, then opens
  // the gate. A build that used its disposed `Ref` afterwards reports it here.
  Future<List<Object>> typeOnWhileBlocked({required bool onGenres}) async {
    final artistsGate = Completer<void>();
    final genresGate = Completer<void>();
    final database = _GatedDatabase(artistsGate, genresGate);
    addTearDown(database.close);
    final container = _createContainer(
      database,
      overrides: <Override>[showGenresPageProvider.overrideWithValue(true)],
    );
    addTearDown(container.dispose);
    if (onGenres) {
      artistsGate.complete();
    }

    final errors = <Object>[];
    await runZonedGuarded(() async {
      container.listen(debouncedSearchProvider, (_, _) {});
      container.read(searchQueryProvider.notifier).submit('lov');
      // Past the 300 ms debounce, so the first build waits on its gate.
      await Future<void>.delayed(const Duration(milliseconds: 400));
      container.read(searchQueryProvider.notifier).submit('love');
      await Future<void>.delayed(Duration.zero);
      if (!artistsGate.isCompleted) {
        artistsGate.complete();
      }
      genresGate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }, (error, _) => errors.add(error));
    return errors;
  }

  test(
    'typing on while the local search runs throws no disposed-ref error',
    () async {
      if (!sqliteAvailable) return;
      expect(await typeOnWhileBlocked(onGenres: false), isEmpty);
    },
  );

  test(
    'typing on while the genre search runs throws no disposed-ref error',
    () async {
      if (!sqliteAvailable) return;
      expect(await typeOnWhileBlocked(onGenres: true), isEmpty);
    },
  );

  group('debouncedSearchProvider', () {
    group('first paint keeps its first artist (#1408)', () {
      // Local order is Cache Artist, then Cache Beta; Deezer prefers Beta.
      Future<
        ({List<SearchResultsState> emissions, ProviderContainer container})
      >
      run({
        Duration serverDelay = Duration.zero,
        SearchResult3 server = const SearchResult3(),
        bool serverFails = false,
        bool localArtists = true,
        Completer<void>? deezerGate,
      }) async {
        final database = createTestDatabase();
        if (localArtists) {
          await _insertArtist(database, id: 'a', name: 'Cache Artist');
          await _insertArtist(database, id: 'b', name: 'Cache Beta');
        }
        final container = _createContainer(
          database,
          policy: const IntegrationPolicy(),
          api: _FakeSearchApiClient((_) async {
            await Future<void>.delayed(serverDelay);
            if (serverFails) throw StateError('server down');
            return server;
          }),
          overrides: <Override>[
            deezerCatalogProvider.overrideWithValue(
              _FakeDeezerCatalog(
                artists: const [DeezerArtist(id: 1, name: 'Cache Beta')],
                gate: deezerGate,
              ),
            ),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });
        final emissions = <SearchResultsState>[];
        final subscription = _listenToSearch(container, emissions);
        addTearDown(subscription.close);
        container.read(searchQueryProvider.notifier).submit('Cache');
        return (emissions: emissions, container: container);
      }

      List<String> artistIds(SearchResultsState state) => [
        for (final artist in state.result.artists) artist.id,
      ];

      test(
        'a pass 2 that lands after the first paint cannot flip it',
        () async {
          if (!sqliteAvailable) return;
          final shown = await run(
            serverDelay: const Duration(milliseconds: 600),
          );
          await _waitForSettled(shown.emissions);
          final first = shown.emissions.first;
          final last = shown.emissions.last;
          expect(first.isWaitingForApi, isTrue);
          expect(artistIds(first).first, 'a');
          expect(last.isWaitingForApi, isFalse);
          expect(artistIds(last).first, 'a');
          expect(
            (last.topResults.first as TopArtistResult).artist.id,
            'a',
            reason: 'the hero is the artist already shown first',
          );
        },
      );

      test('a pass 2 inside the first paint is the first paint', () async {
        if (!sqliteAvailable) return;
        final shown = await run(serverDelay: Duration.zero);
        await _waitForEmissions(shown.emissions, 1);
        await Future<void>.delayed(const Duration(milliseconds: 600));
        expect(shown.emissions, hasLength(1));
        expect(shown.emissions.single.isWaitingForApi, isFalse);
        expect(artistIds(shown.emissions.single).first, 'b');
        expect(
          (shown.emissions.single.topResults.first as TopArtistResult)
              .artist
              .id,
          'b',
        );
      });
      test('a fast server with a Deezer answer past the cap keeps the first '
          'artist and shows no Top Results', () async {
        if (!sqliteAvailable) return;
        final gate = Completer<void>();
        addTearDown(() {
          if (!gate.isCompleted) gate.complete();
        });
        // 100 ms + the 350 ms Deezer cap lands just past the 400 ms budget.
        final shown = await run(
          serverDelay: const Duration(milliseconds: 100),
          server: const SearchResult3(
            artists: [Artist(id: 'x', name: 'Cache')],
          ),
          deezerGate: gate,
        );
        await _waitForSettled(shown.emissions);
        expect(shown.emissions, hasLength(2));
        expect(shown.emissions.first.isWaitingForApi, isTrue);
        final last = shown.emissions.last;
        expect(last.topResults, isEmpty);
        // The server's exact "Cache" would lead; the shown first stays first.
        expect(artistIds(last).first, 'a');
        expect(artistIds(last), containsAll(<String>['a', 'b', 'x']));
      });

      test('pass 1 without artists pins nothing: pass 2 order and hero '
          'are used', () async {
        if (!sqliteAvailable) return;
        final shown = await run(
          serverDelay: const Duration(milliseconds: 600),
          localArtists: false,
          server: const SearchResult3(
            artists: [
              Artist(id: 'c', name: 'Cache Artist'),
              Artist(id: 'd', name: 'Cache Beta'),
            ],
          ),
        );
        await _waitForSettled(shown.emissions);
        expect(artistIds(shown.emissions.first), isEmpty);
        final last = shown.emissions.last;
        expect(artistIds(last).first, 'd');
        expect((last.topResults.first as TopArtistResult).artist.id, 'd');
      });

      test(
        'a server failure after the first paint keeps the local results',
        () async {
          if (!sqliteAvailable) return;
          final shown = await run(
            serverDelay: const Duration(milliseconds: 600),
            serverFails: true,
          );
          await _waitForSettled(shown.emissions);
          expect(shown.emissions, hasLength(2));
          expect(shown.emissions.first.isWaitingForApi, isTrue);
          final last = shown.emissions.last;
          expect(last.remoteSearchFailed, isTrue);
          expect(artistIds(last), ['a', 'b']);
        },
      );
    });

    group('Deezer ranking', () {
      const allowed = IntegrationPolicy();
      const karaokeAndAdele = SearchResult3(
        songs: <Song>[
          Song(id: 'karaoke', title: 'Hello', artist: 'Karaoke Stars'),
          Song(id: 'adele', title: 'Hello', artist: 'Adele'),
        ],
      );
      final adeleHello = DeezerTrack(
        id: 1,
        title: 'Hello',
        artist: const DeezerArtist(id: 2, name: 'Adele'),
      );

      Future<
        ({
          ProviderContainer container,
          List<SearchResultsState> emissions,
          IntegrationCallRecorder recorder,
        })
      >
      start(
        _FakeDeezerCatalog catalog, {
        IntegrationPolicy policy = allowed,
        bool online = true,
        SearchResultType? filter,
        SearchResult3 server = karaokeAndAdele,
        Future<void> Function(NavisDatabase database)? seed,
      }) async {
        final database = createTestDatabase();
        await seed?.call(database);
        final recorder = IntegrationCallRecorder();
        final container = _createContainer(
          database,
          online: online,
          policy: policy,
          api: _FakeSearchApiClient((_) async => server),
          overrides: <Override>[
            deezerCatalogProvider.overrideWithValue(catalog),
            integrationCallRecorderProvider.overrideWithValue(recorder),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });
        final emissions = <SearchResultsState>[];
        final subscription = _listenToSearch(container, emissions);
        addTearDown(subscription.close);
        if (filter != null) {
          container.read(searchFilterProvider.notifier).select(filter);
        }
        return (container: container, emissions: emissions, recorder: recorder);
      }

      List<String> songIds(SearchResultsState state) =>
          state.result.songs.map((song) => song.id).toList();

      test(
        'All leads with the exact name match, through the controller',
        () async {
          if (!sqliteAvailable) return;
          final run = await start(
            _FakeDeezerCatalog(
              artists: const [DeezerArtist(id: 7, name: 'Hello Band')],
              tracks: [
                DeezerTrack(
                  id: 8,
                  title: 'Nobody',
                  artist: const DeezerArtist(id: 9, name: 'Nobody'),
                ),
                adeleHello,
              ],
            ),
            server: const SearchResult3(
              artists: <Artist>[Artist(id: 'band', name: 'Hello Band')],
              songs: <Song>[Song(id: 'adele', title: 'Hello', artist: 'Adele')],
            ),
          );
          run.container.read(searchQueryProvider.notifier).submit('Hello');
          await _waitForSettled(run.emissions);
          // The artist ranks first at Deezer, but only the song is named Hello;
          // an unrelated artist is not a tile for it.
          expect(
            run.emissions.last.topResults.map(
              (top) => switch (top) {
                TopArtistResult(:final artist) => 'artist:${artist.id}',
                TopAlbumResult(:final album) => 'album:${album.id}',
                TopSongResult(:final song) => 'song:${song.id}',
              },
            ),
            <String>['song:adele'],
          );
        },
      );

      test('All keeps one song, a Songs filter keeps up to three', () async {
        if (!sqliteAvailable) return;
        // This test starts Search more than once, each with its own database.
        driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
        addTearDown(
          () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false,
        );
        final tracks = [
          adeleHello,
          DeezerTrack(
            id: 3,
            title: 'Hello',
            artist: const DeezerArtist(id: 4, name: 'Karaoke Stars'),
          ),
        ];
        final all = await start(_FakeDeezerCatalog(tracks: tracks));
        all.container.read(searchQueryProvider.notifier).submit('Hello');
        await _waitForSettled(all.emissions);
        expect(all.emissions.last.topResults, hasLength(1));

        final songs = await start(
          _FakeDeezerCatalog(tracks: tracks),
          filter: SearchResultType.songs,
        );
        songs.container.read(searchQueryProvider.notifier).submit('Hello');
        await _waitForSettled(songs.emissions);
        expect(
          [
            for (final top in songs.emissions.last.topResults)
              (top as TopSongResult).song.id,
          ],
          <String>['adele', 'karaoke'],
        );
      });

      test(
        'an answer in time gives one ranked emission with Top Results',
        () async {
          if (!sqliteAvailable) return;
          final catalog = _FakeDeezerCatalog(tracks: [adeleHello]);
          final run = await start(catalog);

          run.container.read(searchQueryProvider.notifier).submit('Hello');
          await _waitForSettled(run.emissions);

          // Inside the first-paint budget: the ranked answer is the only paint.
          expect(run.emissions, hasLength(1));
          final ranked = run.emissions.single;
          expect(ranked.isWaitingForApi, isFalse);
          expect(songIds(ranked), <String>['adele', 'karaoke']);
          expect(ranked.topResults, hasLength(1));
          expect((ranked.topResults.single as TopSongResult).song.id, 'adele');
          // Never reshuffles afterwards.
          await Future<void>.delayed(const Duration(milliseconds: 500));
          expect(run.emissions, hasLength(1));
          expect(catalog.calls, <String>[
            'artists:Hello',
            'albums:Hello',
            'tracks:Hello',
          ]);
          expect(
            run.recorder.recentSpans().map((span) => span.name),
            contains(kSearchDeezerSpan),
          );
        },
      );

      test(
        "an answer after the cap keeps today's order and never reshuffles",
        () async {
          if (!sqliteAvailable) return;
          final gate = Completer<void>();
          final catalog = _FakeDeezerCatalog(tracks: [adeleHello], gate: gate);
          final run = await start(catalog);

          run.container.read(searchQueryProvider.notifier).submit('Hello');
          await _waitForSettled(run.emissions);
          expect(songIds(run.emissions.last), <String>['karaoke', 'adele']);
          expect(run.emissions.last.topResults, isEmpty);
          expect(run.emissions.last.isWaitingForApi, isFalse);

          gate.complete();
          await Future<void>.delayed(const Duration(milliseconds: 200));
          expect(run.emissions, hasLength(1));
        },
      );

      test(
        "a Deezer failure keeps today's order, silently and at once",
        () async {
          if (!sqliteAvailable) return;
          final catalog = _FakeDeezerCatalog(tracks: [adeleHello], fail: true);
          final run = await start(catalog);

          run.container.read(searchQueryProvider.notifier).submit('Hello');
          await _waitForSettled(run.emissions);

          expect(songIds(run.emissions.last), <String>['karaoke', 'adele']);
          expect(run.emissions.last.topResults, isEmpty);
          expect(run.emissions.last.remoteSearchFailed, isFalse);
        },
      );

      test('a query typed further drops and cancels the old answer', () async {
        if (!sqliteAvailable) return;
        final gate = Completer<void>();
        final catalog = _FakeDeezerCatalog(tracks: [adeleHello], gate: gate);
        final run = await start(catalog);

        run.container.read(searchQueryProvider.notifier).submit('Hello');
        while (catalog.calls.length < 3) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        run.container.read(searchQueryProvider.notifier).submit('Hello world');
        // Only the final emission of 'Hello world' (after the cap): 'Hello'
        // never reaches one.
        await _waitForSettled(run.emissions);

        expect(
          catalog.tokens.take(3).every((t) => t?.isCancelled ?? false),
          isTrue,
        );
        gate.complete();
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(run.emissions, hasLength(1));
        expect(run.emissions.last.topResults, isEmpty);
      });

      test(
        'the switch off, the service off or Online services off send nothing',
        () async {
          if (!sqliteAvailable) return;
          // This test starts Search more than once, each with its own database.
          driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
          addTearDown(
            () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = false,
          );
          for (final policy in <IntegrationPolicy>[
            const IntegrationPolicy(disabledKeys: {'deezer.searchRanking'}),
            const IntegrationPolicy(disabledKeys: {'deezer'}),
            const IntegrationPolicy(masterEnabled: false),
            const IntegrationPolicy.denyAll(),
          ]) {
            final catalog = _FakeDeezerCatalog(tracks: [adeleHello]);
            final run = await start(catalog, policy: policy);
            run.container.read(searchQueryProvider.notifier).submit('Hello');
            await _waitForSettled(run.emissions);
            expect(catalog.calls, isEmpty, reason: '$policy');
            expect(songIds(run.emissions.last), <String>['karaoke', 'adele']);
            expect(run.emissions.last.topResults, isEmpty);
            expect(run.recorder.recentSpans(), isEmpty);
          }
        },
      );

      Future<List<String>> artistIdsFor(IntegrationPolicy policy) async {
        final run = await start(
          _FakeDeezerCatalog(
            artists: const [DeezerArtist(id: 5, name: 'Beyoncé')],
          ),
          policy: policy,
          server: const SearchResult3(),
          seed: (db) => _insertArtist(db, id: 'bey', name: 'Beyoncé'),
        );
        run.container.read(searchQueryProvider.notifier).submit('queen bee');
        await _waitForSettled(run.emissions);
        return [for (final a in run.emissions.last.result.artists) a.id];
      }

      test('Deezer on adds the library artist it names', () async {
        if (!sqliteAvailable) return;
        expect(await artistIdsFor(allowed), ['bey']);
      });

      test('Deezer off leaves the result unchanged', () async {
        if (!sqliteAvailable) return;
        expect(
          await artistIdsFor(
            const IntegrationPolicy(disabledKeys: {'deezer.searchRanking'}),
          ),
          isEmpty,
        );
      });

      test('offline sends nothing to Deezer', () async {
        if (!sqliteAvailable) return;
        final catalog = _FakeDeezerCatalog(tracks: [adeleHello]);
        final run = await start(catalog, online: false);
        run.container.read(searchQueryProvider.notifier).submit('Hello');
        await _waitForEmissions(run.emissions, 1);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(catalog.calls, isEmpty);
      });

      test(
        'a type filter asks only that endpoint and shows only that type',
        () async {
          if (!sqliteAvailable) return;
          final catalog = _FakeDeezerCatalog(
            tracks: [adeleHello],
            artists: const [DeezerArtist(id: 2, name: 'Adele')],
          );
          final run = await start(
            catalog,
            filter: SearchResultType.songs,
            server: const SearchResult3(
              songs: <Song>[Song(id: 'adele', title: 'Hello', artist: 'Adele')],
              artists: <Artist>[Artist(id: 'ar', name: 'Adele')],
            ),
          );
          run.container.read(searchQueryProvider.notifier).submit('Hello');
          await _waitForSettled(run.emissions);

          expect(catalog.calls, <String>['tracks:Hello']);
          expect(run.emissions.last.topResults.single, isA<TopSongResult>());

          run.container
              .read(searchFilterProvider.notifier)
              .select(SearchResultType.playlists);
          await _waitForEmissions(run.emissions, 2);
          expect(
            catalog.calls,
            hasLength(1),
            reason: 'collections skip Deezer',
          );
        },
      );
    });

    test('emits local results before delayed API results', () async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      await _insertArtist(database, id: 'local-artist', name: 'Cache Artist');
      final apiCompleter = Completer<SearchResult3>();
      final container = _createContainer(
        database,
        api: _FakeSearchApiClient((_) => apiCompleter.future),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      final emissions = <SearchResultsState>[];
      final subscription = _listenToSearch(container, emissions);
      addTearDown(subscription.close);

      container.read(searchQueryProvider.notifier).submit('Cache');
      await _waitForEmissions(emissions, 1);

      expect(emissions.single.result.artists.single.id, 'local-artist');
      expect(emissions.single.isWaitingForApi, isTrue);

      apiCompleter.complete(
        const SearchResult3(
          artists: <Artist>[Artist(id: 'remote-artist', name: 'Cache Remote')],
        ),
      );
      await _waitForSettled(emissions);

      expect(emissions.last.result.artists.map((artist) => artist.id), <String>[
        'local-artist',
        'remote-artist',
      ]);
      expect(emissions.last.isWaitingForApi, isFalse);
    });

    test('removes API duplicates by ID and keeps local items first', () async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      await _insertArtist(database, id: 'artist-1', name: 'Cache Artist');
      await _insertAlbum(database, id: 'album-1', name: 'Cache Album');
      await _insertSong(database, id: 'song-1', title: 'Cache Song');
      final container = _createContainer(
        database,
        api: _FakeSearchApiClient(
          (_) async => const SearchResult3(
            artists: <Artist>[
              Artist(
                id: 'artist-1',
                name: 'Remote Artist Replacement',
                isExternal: true,
              ),
              Artist(id: 'artist-2', name: 'Remote Artist'),
            ],
            albums: <Album>[
              Album(
                id: 'album-1',
                name: 'Remote Album Replacement',
                isExternal: false,
              ),
              Album(id: 'album-2', name: 'Remote Album'),
            ],
            songs: <Song>[
              Song(
                id: 'song-1',
                title: 'Remote Song Replacement',
                isExternal: true,
              ),
              Song(id: 'song-2', title: 'Remote Song'),
            ],
          ),
        ),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      final emissions = <SearchResultsState>[];
      final subscription = _listenToSearch(container, emissions);
      addTearDown(subscription.close);

      container.read(searchQueryProvider.notifier).submit('Cache');
      await _waitForSettled(emissions);

      final result = emissions.last.result;
      expect(result.artists.map((artist) => artist.id), <String>[
        'artist-1',
        'artist-2',
      ]);
      expect(result.artists.first.name, 'Cache Artist');
      expect(result.artists.first.isExternal, isTrue);
      expect(result.albums.map((album) => album.id), <String>[
        'album-1',
        'album-2',
      ]);
      expect(result.albums.first.name, 'Cache Album');
      expect(result.albums.first.isExternal, isFalse);
      expect(result.songs.map((song) => song.id), <String>['song-1', 'song-2']);
      expect(result.songs.first.title, 'Cache Song');
      expect(result.songs.first.isExternal, isTrue);
    });

    test('appends API-only results after local results', () async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      await _insertArtist(database, id: 'artist-local', name: 'Cache Artist');
      final container = _createContainer(
        database,
        api: _FakeSearchApiClient(
          (_) async => const SearchResult3(
            artists: <Artist>[
              Artist(id: 'artist-remote', name: 'Cache Remote'),
            ],
          ),
        ),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      final emissions = <SearchResultsState>[];
      final subscription = _listenToSearch(container, emissions);
      addTearDown(subscription.close);

      container.read(searchQueryProvider.notifier).submit('Cache');
      await _waitForSettled(emissions);

      expect(emissions.last.result.artists.map((artist) => artist.id), <String>[
        'artist-local',
        'artist-remote',
      ]);
    });

    test(
      'ranks relevance before source and source before stable order',
      () async {
        if (!sqliteAvailable) return;

        final database = createTestDatabase();
        await _insertArtist(
          database,
          id: 'server-prefix',
          name: 'Aurora Local',
        );
        final container = _createContainer(
          database,
          api: _FakeSearchApiClient(
            (_) async => const SearchResult3(
              artists: <Artist>[
                Artist(
                  id: 'remote-prefix',
                  name: 'Aurora Remote',
                  isExternal: true,
                ),
                Artist(id: 'remote-exact', name: 'Aurora', isExternal: true),
              ],
            ),
          ),
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });

        final emissions = <SearchResultsState>[];
        final subscription = _listenToSearch(container, emissions);
        addTearDown(subscription.close);
        container.read(searchQueryProvider.notifier).submit('Aurora');
        await _waitForSettled(emissions);

        expect(
          emissions.last.result.artists.map((artist) => artist.id),
          <String>['remote-exact', 'server-prefix', 'remote-prefix'],
        );
      },
    );

    for (final scenario
        in <
          ({
            SearchResultType filter,
            List<String> expectedArtists,
            List<String> expectedAlbums,
            List<String> expectedSongs,
            int expectedArtistCount,
            int expectedAlbumCount,
            int expectedSongCount,
          })
        >[
          (
            filter: SearchResultType.artists,
            expectedArtists: <String>['artist-local', 'artist-remote'],
            expectedAlbums: <String>[],
            expectedSongs: <String>[],
            expectedArtistCount: 20,
            expectedAlbumCount: 0,
            expectedSongCount: 0,
          ),
          (
            filter: SearchResultType.albums,
            expectedArtists: <String>[],
            expectedAlbums: <String>['album-local', 'album-remote'],
            expectedSongs: <String>[],
            expectedArtistCount: 0,
            expectedAlbumCount: 20,
            expectedSongCount: 0,
          ),
          (
            filter: SearchResultType.songs,
            expectedArtists: <String>[],
            expectedAlbums: <String>[],
            expectedSongs: <String>['song-local', 'song-remote'],
            expectedArtistCount: 0,
            expectedAlbumCount: 0,
            expectedSongCount: 20,
          ),
        ]) {
      test(
        '${scenario.filter.name} filter removes other result categories',
        () async {
          if (!sqliteAvailable) return;

          final database = createTestDatabase();
          await _insertArtist(
            database,
            id: 'artist-local',
            name: 'Cache Artist',
          );
          await _insertAlbum(database, id: 'album-local', name: 'Cache Album');
          await _insertSong(database, id: 'song-local', title: 'Cache Song');

          _Search3Call? apiCall;
          final container = _createContainer(
            database,
            api: _FakeSearchApiClient((call) async {
              apiCall = call;
              return const SearchResult3(
                artists: <Artist>[
                  Artist(id: 'artist-remote', name: 'Cache Remote Artist'),
                ],
                albums: <Album>[
                  Album(id: 'album-remote', name: 'Cache Remote Album'),
                ],
                songs: <Song>[
                  Song(id: 'song-remote', title: 'Cache Remote Song'),
                ],
              );
            }),
          );
          addTearDown(() async {
            container.dispose();
            await database.close();
          });

          final emissions = <SearchResultsState>[];
          final subscription = _listenToSearch(container, emissions);
          addTearDown(subscription.close);

          container.read(searchFilterProvider.notifier).select(scenario.filter);
          container.read(searchQueryProvider.notifier).submit('Cache');
          await _waitForSettled(emissions);

          final result = emissions.last.result;
          expect(
            result.artists.map((artist) => artist.id),
            scenario.expectedArtists,
          );
          expect(
            result.albums.map((album) => album.id),
            scenario.expectedAlbums,
          );
          expect(result.songs.map((song) => song.id), scenario.expectedSongs);
          expect(apiCall?.artistCount, scenario.expectedArtistCount);
          expect(apiCall?.albumCount, scenario.expectedAlbumCount);
          expect(apiCall?.songCount, scenario.expectedSongCount);
        },
      );
    }

    test('offline mode emits only local results', () async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      await _insertArtist(database, id: 'local-only', name: 'Cache Artist');
      final container = _createContainer(
        database,
        api: _FakeSearchApiClient((_) async {
          fail('API should not be called while offline.');
        }),
        online: false,
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      final emissions = <SearchResultsState>[];
      final subscription = _listenToSearch(container, emissions);
      addTearDown(subscription.close);

      container.read(searchQueryProvider.notifier).submit('Cache');
      await _waitForEmissions(emissions, 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(emissions, hasLength(1));
      expect(emissions.single.result.artists.single.id, 'local-only');
      expect(emissions.single.isLocalOnly, isTrue);
      expect(emissions.single.isWaitingForApi, isFalse);
    });

    test('API failure falls back to local results without an error', () async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      await _insertArtist(database, id: 'local-fallback', name: 'Cache Artist');
      final container = _createContainer(
        database,
        api: _FakeSearchApiClient((_) async {
          throw DioException(requestOptions: RequestOptions());
        }),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      final emissions = <SearchResultsState>[];
      final asyncValues = <AsyncValue<SearchResultsState?>>[];
      final subscription = container.listen<AsyncValue<SearchResultsState?>>(
        debouncedSearchProvider,
        (_, next) {
          asyncValues.add(next);
          final value = next.asData?.value;
          if (value != null) {
            emissions.add(value);
          }
        },
        fireImmediately: true,
      );
      addTearDown(subscription.close);

      container.read(searchQueryProvider.notifier).submit('Cache');
      await _waitForSettled(emissions);

      expect(emissions.last.result.artists.single.id, 'local-fallback');
      expect(emissions.last.isWaitingForApi, isFalse);
      expect(emissions.last.remoteSearchFailed, isTrue);
      expect(asyncValues.where((value) => value.hasError), isEmpty);
    });

    test(
      'API failure with no local match exposes recoverable empty state',
      () async {
        if (!sqliteAvailable) return;

        final database = createTestDatabase();
        final container = _createContainer(
          database,
          api: _FakeSearchApiClient((_) async {
            throw DioException(requestOptions: RequestOptions());
          }),
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });

        final emissions = <SearchResultsState>[];
        final subscription = _listenToSearch(container, emissions);
        addTearDown(subscription.close);

        container.read(searchQueryProvider.notifier).submit('Unmatched query');
        await _waitForSettled(emissions);

        final result = emissions.last;
        expect(result.isWaitingForApi, isFalse);
        expect(result.remoteSearchFailed, isTrue);
        expect(result.result.artists, isEmpty);
        expect(result.result.albums, isEmpty);
        expect(result.result.songs, isEmpty);
      },
    );

    group('Show Remote Results (#1362)', () {
      const mixed = SearchResult3(
        artists: <Artist>[
          Artist(id: 'ar-local', name: 'Cache Band'),
          Artist(id: 'ar-ext', name: 'Cache Remote', isExternal: true),
        ],
        albums: <Album>[
          Album(id: 'al-local', name: 'Cache Album'),
          Album(id: 'ext-deezer-album-1', name: 'Cache Remote Album'),
        ],
        songs: <Song>[
          Song(id: 'so-local', title: 'Cache Song'),
          Song(id: 'remote-9', title: 'Cache Remote Song'),
          Song(id: 'so-flagged', title: 'Cache Flagged', isExternal: true),
        ],
      );

      Future<
        ({
          NavisDatabase database,
          ProviderContainer container,
          List<SearchResultsState> emissions,
          List<_Search3Call> calls,
        })
      >
      start({
        required bool show,
        SearchResult3 server = mixed,
        SearchResultType? filter,
        String query = 'Cache',
        IntegrationPolicy policy = const IntegrationPolicy.denyAll(),
        _FakeDeezerCatalog? catalog,
        Future<void> Function(NavisDatabase database)? seed,
        Future<void> Function(NavisDatabase database)? duringSearch,
      }) async {
        final database = createTestDatabase();
        await database.serverDao.saveServer(
          ServerConfigTableCompanion.insert(
            url: 'https://example.com',
            username: 'alice',
            apiVersion: '1.16.1',
          ),
        );
        await database.appSettingsDao.updateShowRemoteSearchResults(
          enabled: show,
        );
        await seed?.call(database);
        final calls = <_Search3Call>[];
        final container = _createContainer(
          database,
          policy: policy,
          api: _FakeSearchApiClient((call) async {
            calls.add(call);
            await duringSearch?.call(database);
            return server;
          }),
          overrides: <Override>[
            if (catalog != null)
              deezerCatalogProvider.overrideWithValue(catalog),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });
        final emissions = <SearchResultsState>[];
        final subscription = _listenToSearch(container, emissions);
        addTearDown(subscription.close);
        if (filter != null) {
          container.read(searchFilterProvider.notifier).select(filter);
        }
        // The stored switch is loaded before typing, as in the app.
        final settings = container.listen(appSettingsProvider, (_, _) {});
        addTearDown(settings.close);
        await container.read(appSettingsProvider.future);
        container.read(searchQueryProvider.notifier).submit(query);
        await _waitForSettled(emissions);
        return (
          database: database,
          container: container,
          emissions: emissions,
          calls: calls,
        );
      }

      List<String> ids(SearchResult3 r) => [
        ...r.artists.map((a) => a.id),
        ...r.albums.map((a) => a.id),
        ...r.songs.map((s) => s.id),
      ];

      test('off hides remote artists, albums and songs, keeps local', () async {
        if (!sqliteAvailable) return;
        final run = await start(
          show: false,
          seed: (db) =>
              _insertSong(db, id: 'cached-song', title: 'Cache Cached'),
        );
        expect(
          ids(run.emissions.last.result),
          unorderedEquals(<String>[
            'ar-local',
            'al-local',
            'cached-song',
            'so-local',
          ]),
        );
      });

      test('on leaves every result in place', () async {
        if (!sqliteAvailable) return;
        final run = await start(show: true);
        expect(ids(run.emissions.last.result), hasLength(7));
      });

      test(
        'off with an ext- id and no isExternal flag is still hidden',
        () async {
          if (!sqliteAvailable) return;
          final run = await start(
            show: false,
            server: const SearchResult3(
              albums: <Album>[
                Album(id: 'ext-deezer-album-1', name: 'Cache A'),
                Album(id: 'al-local', name: 'Cache B'),
              ],
            ),
          );
          expect(ids(run.emissions.last.result), <String>['al-local']);
        },
      );

      test('a remote row stored in the local library is hidden too', () async {
        if (!sqliteAvailable) return;
        final run = await start(
          show: false,
          server: const SearchResult3(),
          seed: (db) async {
            await db
                .into(db.songsTable)
                .insert(
                  SongsTableCompanion.insert(
                    id: 'ext-deezer-song-5',
                    title: 'Cache Stored Remote',
                    isExternal: const Value(true),
                  ),
                );
          },
        );
        expect(run.emissions.last.result.songs, isEmpty);
      });

      test(
        'off asks for a larger page and still returns 20 per type',
        () async {
          if (!sqliteAvailable) return;
          final many = SearchResult3(
            songs: <Song>[
              for (var i = 0; i < 30; i++)
                Song(id: 'ext-s$i', title: 'Cache Remote $i'),
              for (var i = 0; i < 30; i++)
                Song(id: 'so$i', title: 'Cache Local $i'),
            ],
          );
          final off = await start(show: false, server: many);
          expect(off.calls.single.songCount, 60);
          expect(off.calls.single.artistCount, 60);
          expect(off.emissions.last.result.songs, hasLength(20));
          expect(
            off.emissions.last.result.songs.every((s) => s.id.startsWith('so')),
            isTrue,
          );
        },
      );

      test('on keeps asking for 20', () async {
        if (!sqliteAvailable) return;
        final on = await start(show: true);
        expect(on.calls.single.songCount, 20);
      });

      test(
        'off with Deezer hits adds no remote artist, no remote top result',
        () async {
          if (!sqliteAvailable) return;
          const onlyRemote = SearchResult3(
            songs: <Song>[
              Song(id: 'ext-deezer-song-1', title: 'Nine', isExternal: true),
            ],
          );
          final catalog = _FakeDeezerCatalog(
            artists: const [DeezerArtist(id: 77, name: 'Nine Inch Nails')],
          );
          final run = await start(
            show: false,
            server: onlyRemote,
            query: 'nin',
            policy: const IntegrationPolicy(),
            catalog: catalog,
          );
          expect(ids(run.emissions.last.result), isEmpty);
          expect(run.emissions.last.topResults, isEmpty);
        },
      );

      test(
        'off hides a cached remote artist that a Deezer hit would re-add',
        () async {
          if (!sqliteAvailable) return;
          final run = await start(
            show: false,
            server: const SearchResult3(
              songs: <Song>[Song(id: 'so-local', title: 'Zzq Song')],
            ),
            query: 'zzq',
            policy: const IntegrationPolicy(),
            catalog: _FakeDeezerCatalog(
              artists: const [DeezerArtist(id: 77, name: 'Zzyzx Remote Band')],
            ),
            seed: (db) => db
                .into(db.artistsTable)
                .insert(
                  ArtistsTableCompanion.insert(
                    id: 'ext-deezer-artist-77',
                    name: 'Zzyzx Remote Band',
                    isExternal: const Value(true),
                  ),
                ),
          );
          expect(run.emissions.last.result.artists, isEmpty);
          expect(run.emissions.last.topResults, isEmpty);
        },
      );

      test('Artists filter is filtered as well', () async {
        if (!sqliteAvailable) return;
        final run = await start(show: false, filter: SearchResultType.artists);
        expect(ids(run.emissions.last.result), <String>['ar-local']);
      });

      test(
        'a result with a remote item sets the seen flag, even when off',
        () async {
          if (!sqliteAvailable) return;
          final run = await start(show: false);
          final row = await run.database.serverDao.getActiveServer();
          expect(row!.remoteCatalogueSeen, isTrue);
        },
      );

      test(
        'an answer for a replaced server leaves the new row alone',
        () async {
          if (!sqliteAvailable) return;
          final run = await start(
            show: false,
            duringSearch: (database) async {
              await database.serverDao.clearServer();
              await database.serverDao.saveServer(
                ServerConfigTableCompanion.insert(
                  url: 'https://example.com',
                  username: 'bob',
                  apiVersion: '1.16.1',
                ),
              );
            },
          );
          await pumpEventQueue();
          final row = await run.database.serverDao.getActiveServer();
          expect(row!.username, 'bob');
          expect(row.remoteCatalogueSeen, isFalse);
        },
      );

      test('an all-local result leaves the seen flag alone', () async {
        if (!sqliteAvailable) return;
        final run = await start(
          show: true,
          server: const SearchResult3(
            songs: <Song>[Song(id: 'so-local', title: 'Cache Song')],
          ),
        );
        final row = await run.database.serverDao.getActiveServer();
        expect(row!.remoteCatalogueSeen, isFalse);
        final sub = run.container.listen(
          remoteCatalogueSeenProvider,
          (_, _) {},
        );
        addTearDown(sub.close);
        expect(
          await run.container.read(remoteCatalogueSeenProvider.future),
          isFalse,
        );
      });
    });
  });
}
