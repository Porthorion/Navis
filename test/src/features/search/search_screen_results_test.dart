import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/search/domain/deezer_search_boost.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/search/presentation/search_screen.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:drift/drift.dart' show Value;
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../helpers/queue_replace_spy.dart';
import '../../../helpers/song_mix_overrides.dart';
import '../../../helpers/dock_inset_probe.dart';
import '../../../helpers/test_database.dart';
import '../../../helpers/reachability_fakes.dart';

class _SearchRadioHandler implements NavisPlaybackHandler {
  String? startedId;

  @override
  Future<void> playRadioStream({
    required String stationId,
    required String stationName,
    required String streamUrl,
    String? homePageUrl,
  }) async => startedId = stationId;

  @override
  PlaybackSnapshot get snapshot => const PlaybackSnapshot.idle();
  @override
  Stream<PlaybackSnapshot> get snapshotStream => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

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

  final Future<SearchResult3> Function(String query) _handler;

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
    return _handler(query);
  }
}

ProviderContainer _createContainerWithDatabase(
  NavisDatabase database, {
  required SubsonicApiClient api,
  List<Override> overrides = const <Override>[],
}) {
  return ProviderContainer(
    overrides: withTestDatabase(
      database,
      overrides: <Override>[
        serverReachabilityControllerProvider.overrideWith(
          () => StaticReachabilityController(
            const ServerReachabilityState(
              status: ServerReachabilityStatus.online,
            ),
          ),
        ),
        subsonicApiProvider.overrideWithValue(api),
        // Nothing here asks Deezer; the controller tests cover that.
        integrationPolicyProvider.overrideWithValue(
          const IntegrationPolicy.denyAll(),
        ),
        // Search also lists radio stations; the fake API has none.
        radioStationsProvider.overrideWith(
          (ref) async => const <InternetRadioStation>[],
        ),
        ...overrides,
      ],
    ),
  );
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

Future<void> _pumpSearchScreen(
  WidgetTester tester,
  ProviderContainer container,
) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SearchScreen(),
      ),
    ),
  );
  await tester.pump();
}

/// Search inside a router whose artist and album pages show the id and the
/// name they were opened with.
Future<void> _pumpSearchScreenWithPages(
  WidgetTester tester,
  ProviderContainer container,
) async {
  final router = GoRouter(
    initialLocation: AppRoutes.search,
    routes: <RouteBase>[
      GoRoute(path: AppRoutes.search, builder: (_, _) => const SearchScreen()),
      GoRoute(
        path: AppRoutes.library,
        builder: (_, _) => const SizedBox.shrink(),
        routes: <RouteBase>[
          for (final segment in <String>[
            AppRoutes.artistSegment,
            AppRoutes.albumSegment,
            AppRoutes.playlistSegment,
          ])
            GoRoute(
              path: segment,
              builder: (_, state) => Scaffold(
                appBar: AppBar(),
                body: Text(
                  'page ${state.pathParameters['id']} '
                  '${state.uri.queryParameters[AppRoutes.detailNameParam]} '
                  '${state.uri.queryParameters[AppRoutes.detailArtistParam]}',
                ),
              ),
            ),
        ],
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
      ),
    ),
  );
  await tester.pump();
}

Future<void> _enterSearchQuery(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField).first, query);
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

Future<void> _pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  int count = 1,
}) async {
  for (var i = 0; i < 20; i++) {
    if (finder.evaluate().length == count) {
      return;
    }
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pumpUntilGone(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 20; i++) {
    if (finder.evaluate().isEmpty) {
      return;
    }
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  group('SearchScreen Top Results', () {
    const songs = <Song>[
      Song(id: 's1', title: 'Hello', artist: 'Adele'),
      Song(id: 's2', title: 'Easy On Me', artist: 'Adele'),
    ];

    Future<void> pumpWith(
      WidgetTester tester,
      List<SearchTopResult> topResults, {
      Size? size,
      SearchResultType? filter,
      List<Override> overrides = const <Override>[],
    }) async {
      if (size != null) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
      }
      final database = createTestDatabase();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient((_) async => const SearchResult3()),
        overrides: <Override>[
          ...overrides,
          debouncedSearchProvider.overrideWith(
            (ref) => Stream<SearchResultsState?>.value(
              SearchResultsState(
                // A type filter leaves only that type, as the real search does.
                result: SearchResult3(
                  artists: const <Artist>[Artist(id: 'ar', name: 'Adele')],
                  albums: filter != null
                      ? const <Album>[]
                      : const <Album>[
                          Album(id: 'al', name: '25', artist: 'Adele'),
                        ],
                  songs: filter != null ? const <Song>[] : songs,
                ),
                isWaitingForApi: false,
                isLocalOnly: false,
                remoteSearchFailed: false,
                topResults: topResults,
              ),
            ),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });
      if (filter != null) {
        container.read(searchFilterProvider.notifier).select(filter);
      }
      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'adele');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
    }

    Finder heading(String title) =>
        find.widgetWithText(NavisSectionHeader, title);

    testWidgets('a tapped song row starts a mix from itself (#1035)', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      final log = <String>[];
      await pumpWith(
        tester,
        const <SearchTopResult>[],
        size: const Size(390, 2400),
        overrides: <Override>[
          ...songMixOverrides(log, 's1'),
          queueProvider.overrideWith(QueueReplaceSpy.new),
        ],
      );
      await tester.tap(find.text('Hello'));
      await tester.pumpAndSettle();
      expect(log, <String>['sameVibes:s1:true']);
    });

    for (final (name, size) in <(String, Size)>[
      ('phone', const Size(390, 2400)),
      ('desktop', const Size(1400, 1200)),
    ]) {
      testWidgets('a type filter drops its section heading on $name', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        await pumpWith(
          tester,
          <SearchTopResult>[
            const TopArtistResult(Artist(id: 'ar', name: 'Adele')),
          ],
          size: size,
          filter: SearchResultType.artists,
        );

        expect(heading('Top Results'), findsOneWidget);
        expect(heading('Artists'), findsNothing);
        expect(find.text('Adele'), findsWidgets);
      });

      testWidgets('All keeps the type section headings on $name', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        await pumpWith(tester, <SearchTopResult>[
          const TopArtistResult(Artist(id: 'ar', name: 'Adele')),
        ], size: size);

        expect(heading('Top Results'), findsOneWidget);
        expect(heading('Artists'), findsOneWidget);
        expect(heading('Albums'), findsOneWidget);
        expect(heading('Songs'), findsOneWidget);
      });
    }

    testWidgets('are hidden when nothing matched', (tester) async {
      if (!sqliteAvailable) return;
      await pumpWith(tester, const <SearchTopResult>[]);

      expect(find.text('Top Results'), findsNothing);
      expect(find.text('Hello'), findsOneWidget);
    });

    testWidgets('song rows keep their own keys on desktop', (tester) async {
      if (!sqliteAvailable) return;
      await pumpWith(tester, <SearchTopResult>[
        TopSongResult(songs.first),
      ], size: const Size(1400, 1200));

      expect(
        find.byKey(const ValueKey<String>('search-top-song-menu-s1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('search-song-menu-s1')),
        findsOneWidget,
      );
    });

    testWidgets('lead the screen with up to three matched hits', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      await pumpWith(tester, <SearchTopResult>[
        const TopArtistResult(Artist(id: 'ar', name: 'Adele')),
        const TopAlbumResult(Album(id: 'al', name: '25', artist: 'Adele')),
        TopSongResult(songs.first),
      ]);

      expect(find.text('Top Results'), findsOneWidget);
      for (var i = 0; i < 3; i++) {
        expect(find.byKey(ValueKey('search-top-result-$i')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('search-top-result-3')), findsNothing);
      // The header leads the list, then the hero and its relative rows in order.
      final header = tester.getTopLeft(find.text('Top Results')).dy;
      final hero = tester.getTopLeft(
        find.byKey(const ValueKey('search-top-result-0')),
      );
      final tile = tester.getTopLeft(
        find.byKey(const ValueKey('search-top-result-1')),
      );
      final lastTile = tester.getTopLeft(
        find.byKey(const ValueKey('search-top-result-2')),
      );
      expect(header, lessThan(hero.dy));
      expect(hero.dy, lessThanOrEqualTo(tile.dy));
      expect(tile.dy, lessThan(lastTile.dy));
    });
  });

  group('SearchScreen results', () {
    testWidgets('names the query when a completed search has no matches', (
      tester,
    ) async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient((_) async => const SearchResult3()),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'No matches');
      await _pumpUntilFound(tester, find.text('No results for "No matches"'));

      expect(find.text('Try a different search term.'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('offers Retry when an otherwise empty search request fails', (
      tester,
    ) async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient((_) async {
          throw DioException(requestOptions: RequestOptions());
        }),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'Connection failure');
      await _pumpUntilFound(tester, find.text('Could not load search results'));

      expect(find.text('Check your connection and try again.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('a song result row names every artist', (tester) async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient(
          (_) async => const SearchResult3(
            songs: <Song>[
              Song(
                id: 's1',
                title: 'Shared Search Song',
                artist: 'Alpha',
                artists: <ArtistRef>[
                  ArtistRef(id: 'a', name: 'Alpha'),
                  ArtistRef(id: 'b', name: 'Beta'),
                ],
              ),
            ],
          ),
        ),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'Search');
      await _pumpUntilFound(tester, find.text('Shared Search Song'));

      expect(find.textContaining('Alpha \u2022 Beta'), findsOneWidget);
    });

    testWidgets('marks the current song returned by search', (tester) async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient(
          (_) async => const SearchResult3(
            songs: <Song>[
              Song(id: 'current-song', title: 'Current Search Song'),
              Song(id: 'other-song', title: 'Other Search Song'),
            ],
          ),
        ),
        overrides: <Override>[
          playerStateProvider.overrideWithValue(
            const PlaybackSnapshot(
              queueSongIds: <String>['current-song'],
              currentSongId: 'current-song',
              currentIndex: 0,
              playing: false,
              processingState: AudioProcessingState.ready,
              position: Duration.zero,
              duration: Duration(minutes: 3),
              bufferedPosition: Duration.zero,
              shuffleMode: AudioServiceShuffleMode.none,
              repeatMode: AudioServiceRepeatMode.none,
            ),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'Search');
      await _pumpUntilFound(tester, find.text('Current Search Song'));

      expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.selected == true &&
              widget.properties.value == 'Now Playing',
        ),
        findsOneWidget,
      );
    });

    testWidgets('song rows mark permanent downloads like the Library list', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);

      final database = createTestDatabase();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient(
          (_) async => const SearchResult3(
            songs: <Song>[
              Song(id: 'dl-song', title: 'Downloaded Search Song'),
              Song(id: 'plain-song', title: 'Plain Search Song'),
              Song(id: 'cached-song', title: 'Cached Search Song'),
            ],
          ),
        ),
        overrides: <Override>[
          songDownloadStateProvider.overrideWith(
            (ref, songId) => switch (songId) {
              'dl-song' => const SongDownloadState(
                status: SongDownloadStatus.downloaded,
              ),
              'cached-song' => const SongDownloadState(
                status: SongDownloadStatus.cached,
              ),
              _ => SongDownloadState.none,
            },
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'Search');
      await _pumpUntilFound(tester, find.text('Downloaded Search Song'));

      // Only the permanent download is marked; a rolling-cached song is not.
      expect(find.byType(SongDownloadStatusGlyph), findsNWidgets(3));
      expect(find.byIcon(Icons.download_for_offline), findsOneWidget);
    });

    testWidgets('badges only external artist album and song results', (
      tester,
    ) async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient(
          (_) async => const SearchResult3(
            artists: <Artist>[
              Artist(
                id: 'external-artist',
                name: 'Remote Artist',
                isExternal: true,
              ),
              Artist(
                id: 'server-artist',
                name: 'Server Artist',
                isExternal: false,
              ),
            ],
            albums: <Album>[Album(id: 'pl-deezer-album', name: 'Remote Album')],
            songs: <Song>[
              Song(id: 'remote-song', title: 'Remote Song', isExternal: true),
            ],
          ),
        ),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'Remote');
      await _pumpUntilFound(tester, find.text('Remote Song'));

      expect(find.byKey(RemoteSourceIndicator.semanticsKey), findsNWidgets(3));
      expect(find.text('Server Artist'), findsOneWidget);
    });

    testWidgets('remote results open their pages with their names', (
      tester,
    ) async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient(
          (_) async => const SearchResult3(
            artists: <Artist>[
              Artist(
                id: 'ext-deezer-artist-7',
                name: 'Remote Artist',
                isExternal: true,
              ),
            ],
            albums: <Album>[
              Album(
                id: 'ext-deezer-album-8',
                name: 'Remote Album',
                artist: 'Remote Artist',
                isExternal: true,
              ),
            ],
          ),
        ),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreenWithPages(tester, container);
      await _enterSearchQuery(tester, 'Remote');
      await _pumpUntilFound(tester, find.text('Remote Album'));

      await tester.tap(find.text('Remote Artist').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text('page ext-deezer-artist-7 Remote Artist null'),
        findsOneWidget,
      );

      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Remote Album'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.text('page ext-deezer-album-8 Remote Album Remote Artist'),
        findsOneWidget,
      );
    });

    testWidgets('renders relevance-first local-first artist order', (
      tester,
    ) async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      await _insertArtist(database, id: 'server-prefix', name: 'Aurora Local');
      final container = _createContainerWithDatabase(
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

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'Aurora');
      await _pumpUntilFound(tester, find.text('Aurora Remote'));

      final exactY = tester
          .getTopLeft(
            find.byWidgetPredicate(
              (widget) => widget is Text && widget.data == 'Aurora',
            ),
          )
          .dy;
      final localY = tester.getTopLeft(find.text('Aurora Local')).dy;
      final remoteY = tester.getTopLeft(find.text('Aurora Remote')).dy;
      expect(exactY, lessThan(localY));
      expect(localY, lessThan(remoteY));
    });

    testWidgets('cached results appear without waiting for API', (
      tester,
    ) async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      await _insertArtist(database, id: 'local-artist', name: 'Cache Artist');
      final apiCompleter = Completer<SearchResult3>();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient((_) => apiCompleter.future),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'Cache');
      await _pumpUntilFound(tester, find.text('Cache Artist'));

      expect(find.text('Cache Artist'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      apiCompleter.complete(const SearchResult3());
      await tester.pump();
      await _pumpUntilGone(tester, find.byType(LinearProgressIndicator));

      expect(find.text('Cache Artist'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets(
      'pending API indicator only appears while remote is in flight',
      (tester) async {
        if (!sqliteAvailable) return;

        final database = createTestDatabase();
        await _insertArtist(database, id: 'local-artist', name: 'Cache Artist');
        final apiCompleter = Completer<SearchResult3>();
        final container = _createContainerWithDatabase(
          database,
          api: _FakeSearchApiClient((_) => apiCompleter.future),
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });

        await _pumpSearchScreen(tester, container);
        expect(find.byType(LinearProgressIndicator), findsNothing);

        await _enterSearchQuery(tester, 'Cache');
        await _pumpUntilFound(tester, find.byType(LinearProgressIndicator));
        expect(find.byType(LinearProgressIndicator), findsOneWidget);

        apiCompleter.complete(
          const SearchResult3(
            artists: <Artist>[
              Artist(id: 'remote-artist', name: 'Cache Remote'),
            ],
          ),
        );
        await tester.pump();
        await _pumpUntilGone(tester, find.byType(LinearProgressIndicator));

        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.text('Cache Remote'), findsOneWidget);
      },
    );

    testWidgets('empty local results keep loading until API finishes', (
      tester,
    ) async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      final apiCompleter = Completer<SearchResult3>();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient((_) => apiCompleter.future),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'Remote');

      expect(find.byType(ShimmerListPage), findsOneWidget);
      expect(find.text('Remote Artist'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);

      apiCompleter.complete(
        const SearchResult3(
          artists: <Artist>[Artist(id: 'remote-artist', name: 'Remote Artist')],
        ),
      );
      await tester.pump();
      await _pumpUntilGone(tester, find.byType(ShimmerListPage));

      expect(find.byType(ShimmerListPage), findsNothing);
      expect(find.text('Remote Artist'), findsOneWidget);
    });

    testWidgets('songs filter hides mixed artist and album API results', (
      tester,
    ) async {
      if (!sqliteAvailable) return;

      final database = createTestDatabase();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient(
          (_) async => const SearchResult3(
            artists: <Artist>[
              Artist(id: 'remote-artist', name: 'Remote Artist'),
            ],
            albums: <Album>[Album(id: 'remote-album', name: 'Remote Album')],
            songs: <Song>[Song(id: 'remote-song', title: 'Remote Song')],
          ),
        ),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      container
          .read(searchFilterProvider.notifier)
          .select(SearchResultType.songs);
      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'Remote');
      await _pumpUntilFound(tester, find.text('Remote Song'));

      expect(find.text('Remote Song'), findsOneWidget);
      expect(find.text('Remote Artist'), findsNothing);
      expect(find.text('Remote Album'), findsNothing);
    });
  });

  group('SearchScreen playlists and radio', () {
    const station = InternetRadioStation(
      id: 'jazz-station',
      name: 'Jazz Radio',
      streamUrl: 'https://example.com/jazz',
    );

    ProviderContainer containerWith(
      NavisDatabase database, {
      NavisPlaybackHandler? handler,
    }) {
      return _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient((_) async => const SearchResult3()),
        overrides: <Override>[
          localRadioStationsProvider.overrideWith(
            (ref) => Stream.value(const <InternetRadioStation>[station]),
          ),
          currentRadioStationIdProvider.overrideWithValue(null),
          audioHandlerProvider.overrideWithValue(handler),
        ],
      );
    }

    Future<void> insertPlaylist(NavisDatabase database, String name) => database
        .into(database.playlistsTable)
        .insert(
          PlaylistsTableCompanion.insert(
            id: 'pl-1',
            name: name,
            songCount: const Value(3),
          ),
        );

    testWidgets('a playlist-only match shows the section and chip', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      final database = createTestDatabase();
      await insertPlaylist(database, 'Road Trip Mix');
      final container = containerWith(database);
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'road trip');
      await _pumpUntilFound(tester, find.text('Road Trip Mix'));

      expect(find.text('Road Trip Mix'), findsOneWidget);
      expect(find.text('Playlists'), findsNWidgets(2)); // chip + header
      expect(find.text('Radio'), findsNothing);
      expect(find.textContaining('No results'), findsNothing);
    });

    testWidgets('no collection match shows neither chip', (tester) async {
      if (!sqliteAvailable) return;
      final database = createTestDatabase();
      await insertPlaylist(database, 'Road Trip Mix');
      final container = containerWith(database);
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'zzzz');
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Playlists'), findsNothing);
      expect(find.text('Radio'), findsNothing);
      expect(find.text('Songs'), findsOneWidget);
    });

    testWidgets('Playlists selected still shows the matching Radio chip', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      final database = createTestDatabase();
      final container = containerWith(database);
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      container
          .read(searchFilterProvider.notifier)
          .select(SearchResultType.playlists);
      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'jazz');
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.widgetWithText(ChoiceChip, 'Radio'), findsOneWidget);
      expect(find.text('Jazz Radio'), findsNothing);
    });

    testWidgets(
      'a Songs filter hides matching playlists and shows no results',
      (tester) async {
        if (!sqliteAvailable) return;
        final database = createTestDatabase();
        await insertPlaylist(database, 'Road Trip Mix');
        final container = containerWith(database);
        addTearDown(() async {
          container.dispose();
          await database.close();
        });

        container
            .read(searchFilterProvider.notifier)
            .select(SearchResultType.songs);
        await _pumpSearchScreen(tester, container);
        await _enterSearchQuery(tester, 'road trip');
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Road Trip Mix'), findsNothing);
        expect(find.textContaining('No results'), findsOneWidget);
      },
    );

    testWidgets('tapping a playlist opens its page', (tester) async {
      if (!sqliteAvailable) return;
      final database = createTestDatabase();
      await insertPlaylist(database, 'Road Trip Mix');
      final container = containerWith(database);
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreenWithPages(tester, container);
      await _enterSearchQuery(tester, 'road trip');
      await _pumpUntilFound(tester, find.text('Road Trip Mix'));
      await tester.tap(find.text('Road Trip Mix'));
      await tester.pumpAndSettle();

      expect(find.text('page pl-1 null null'), findsOneWidget);
    });

    testWidgets('tapping a station starts it', (tester) async {
      if (!sqliteAvailable) return;
      final database = createTestDatabase();
      final handler = _SearchRadioHandler();
      final container = containerWith(database, handler: handler);
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'jazz');
      await _pumpUntilFound(tester, find.text('Jazz Radio'));
      expect(find.text('Radio'), findsNWidgets(2)); // chip + header
      await tester.tap(find.text('Jazz Radio'));
      await tester.pump();

      expect(handler.startedId, 'jazz-station');
    });
  });
  group('SearchScreen under the floating dock', () {
    Future<void> pumpPhone(
      WidgetTester tester, {
      required bool withQuery,
    }) async {
      final database = createTestDatabase();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient((_) async => const SearchResult3()),
        overrides: <Override>[
          debouncedSearchProvider.overrideWith(
            (ref) => Stream<SearchResultsState?>.value(
              SearchResultsState(
                result: SearchResult3(
                  artists: <Artist>[
                    for (var i = 0; i < 8; i++)
                      Artist(id: 'ar$i', name: 'Artist $i'),
                  ],
                  albums: <Album>[
                    for (var i = 0; i < 8; i++)
                      Album(id: 'al$i', name: 'Album $i', artist: 'Adele'),
                  ],
                  songs: <Song>[
                    for (var i = 0; i < 20; i++)
                      Song(id: 's$i', title: 'Song $i', artist: 'Adele'),
                  ],
                ),
                isWaitingForApi: false,
                isLocalOnly: false,
                remoteSearchFailed: false,
                topResults: const <SearchTopResult>[],
              ),
            ),
          ),
          recentSearchesProvider.overrideWith(
            (ref) => Stream.value(<RecentSearchesTableData>[
              for (var i = 0; i < 30; i++)
                RecentSearchesTableData(
                  query: 'recent $i',
                  searchedAt: DateTime(2026, 1, 1),
                ),
            ]),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });
      await _pumpSearchScreen(tester, container);
      // Songs expanded: one long column, whatever the width.
      container
          .read(searchFilterProvider.notifier)
          .select(SearchResultType.songs);
      if (withQuery) await _enterSearchQuery(tester, 'adele');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
    }

    // On a phone the field sits in the page's dock card, which the shell
    // places over the slot (the list shrinks to make room); wider layouts let
    // the list scroll under the card.
    Future<void> expectFieldAboveDock(
      WidgetTester tester,
      bool withQuery,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
        tester.view.resetViewPadding();
      });
      await pumpPhone(tester, withQuery: withQuery);
      const padding = FakeViewPadding(bottom: 76);
      tester.view.padding = padding;
      tester.view.viewPadding = padding;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // The card sits at the page bottom and the slot padding is not taken
      // twice; the shell's frame (routing tests) lifts it over the mini card.
      final card = tester.getRect(find.byKey(const ValueKey('dockFieldCard')));
      expect(card.bottom, 844 - 8);
      expect(
        tester.getRect(find.byType(TextField).first).bottom,
        lessThanOrEqualTo(card.bottom),
      );
    }

    for (final size in dockProbeSizes)
      testWidgets('results list @${size.width.toInt()}', (tester) async {
        if (!sqliteAvailable) return;
        if (size.width < 600) return expectFieldAboveDock(tester, true);
        await expectPageScrollsUnderDock(
          tester,
          () => pumpPhone(tester, withQuery: true),
          size: size,
        );
      });

    for (final size in dockProbeSizes)
      testWidgets('recent searches list @${size.width.toInt()}', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        if (size.width < 600) return expectFieldAboveDock(tester, false);
        await expectPageScrollsUnderDock(
          tester,
          () => pumpPhone(tester, withQuery: false),
          size: size,
        );
      });
  });

  group('SearchScreen states', () {
    testWidgets('a new query keeps the old results and one progress bar', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      final database = createTestDatabase();
      await _insertArtist(database, id: 'abba', name: 'Abba');
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient((_) async => const SearchResult3()),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'a');
      await _pumpUntilFound(tester, find.text('Abba'));
      await _pumpUntilGone(tester, find.byType(LinearProgressIndicator));
      expect(find.byType(LinearProgressIndicator), findsNothing);

      await tester.enterText(find.byType(TextField).first, 'ab');
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Abba'), findsOneWidget);
      expect(find.byType(ShimmerListPage), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 400));
      await _pumpUntilGone(tester, find.byType(LinearProgressIndicator));
      expect(find.text('Abba'), findsOneWidget);
    });

    testWidgets(
      'an empty local pass keeps the old results until the API ends',
      (tester) async {
        if (!sqliteAvailable) return;
        final database = createTestDatabase();
        await _insertArtist(database, id: 'abba', name: 'Abba');
        var calls = 0;
        final pending = Completer<SearchResult3>();
        final container = _createContainerWithDatabase(
          database,
          api: _FakeSearchApiClient((_) {
            calls++;
            return calls == 1
                ? Future<SearchResult3>.value(const SearchResult3())
                : pending.future;
          }),
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });

        await _pumpSearchScreen(tester, container);
        await _enterSearchQuery(tester, 'ab');
        await _pumpUntilFound(tester, find.text('Abba'));
        await _pumpUntilGone(tester, find.byType(LinearProgressIndicator));

        await _enterSearchQuery(tester, 'abx');
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('Abba'), findsOneWidget);
        expect(find.byType(ShimmerListPage), findsNothing);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);

        pending.complete(const SearchResult3());
        await tester.pump();
        await _pumpUntilGone(tester, find.byType(LinearProgressIndicator));
        expect(find.text('Abba'), findsNothing);
        expect(find.text('No results for "abx"'), findsOneWidget);
      },
    );

    testWidgets('a settled no-results pass ends the session: no old results', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      final database = createTestDatabase();
      await _insertArtist(database, id: 'abba', name: 'Abba');
      var calls = 0;
      final pending = Completer<SearchResult3>();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient((_) {
          calls++;
          return calls <= 2
              ? Future<SearchResult3>.value(const SearchResult3())
              : pending.future;
        }),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await _enterSearchQuery(tester, 'ab');
      await _pumpUntilFound(tester, find.text('Abba'));
      await _pumpUntilGone(tester, find.byType(LinearProgressIndicator));

      await _enterSearchQuery(tester, 'zzz');
      await _pumpUntilFound(tester, find.text('No results for "zzz"'));
      await _pumpUntilGone(tester, find.byType(LinearProgressIndicator));

      await _enterSearchQuery(tester, 'zzzq');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Abba'), findsNothing);
      expect(find.byType(ShimmerListPage), findsOneWidget);

      pending.complete(const SearchResult3());
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('the first query of a session shows the shimmer', (
      tester,
    ) async {
      if (!sqliteAvailable) return;
      final database = createTestDatabase();
      final pending = Completer<SearchResult3>();
      final container = _createContainerWithDatabase(
        database,
        api: _FakeSearchApiClient((_) => pending.future),
      );
      addTearDown(() async {
        container.dispose();
        await database.close();
      });

      await _pumpSearchScreen(tester, container);
      await tester.enterText(find.byType(TextField).first, 'zzz');
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(ShimmerListPage), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      pending.complete(const SearchResult3());
      await tester.pump(const Duration(milliseconds: 400));
    });

    group('wide layouts', () {
      Future<void> pumpWide(
        WidgetTester tester,
        Size size, {
        SearchResultType? filter,
        bool offline = false,
      }) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final database = createTestDatabase();
        final container = _createContainerWithDatabase(
          database,
          api: _FakeSearchApiClient((_) async => const SearchResult3()),
          overrides: <Override>[
            if (offline) searchIsOfflineProvider.overrideWithValue(true),
            debouncedSearchProvider.overrideWith(
              (ref) => Stream<SearchResultsState?>.value(
                SearchResultsState(
                  result: SearchResult3(
                    artists: const <Artist>[Artist(id: 'ar', name: 'Harbour')],
                    albums: const <Album>[
                      Album(
                        id: 'al',
                        name: 'Harbour Lights',
                        artist: 'Harbour',
                      ),
                    ],
                    songs: <Song>[
                      for (var i = 0; i < 3; i++)
                        Song(
                          id: 's$i',
                          title: 'Harbour Song $i',
                          artist: 'Harbour',
                        ),
                    ],
                  ),
                  isWaitingForApi: false,
                  isLocalOnly: false,
                  remoteSearchFailed: false,
                ),
              ),
            ),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await database.close();
        });
        if (filter != null) {
          container.read(searchFilterProvider.notifier).select(filter);
        }
        await _pumpSearchScreen(tester, container);
        await _enterSearchQuery(tester, 'harbour');
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
      }

      testWidgets('three columns at 1920', (tester) async {
        if (!sqliteAvailable) return;
        await pumpWide(tester, const Size(1920, 1080));

        for (var i = 0; i < 3; i++) {
          expect(
            find.byKey(ValueKey<String>('searchResultColumn-$i')),
            findsOneWidget,
          );
        }
        final measure = tester.getSize(
          find.byKey(const ValueKey<String>('searchMeasure')),
        );
        expect(measure.width, lessThanOrEqualTo(1200));
        expect(tester.takeException(), isNull);
      });

      testWidgets('three columns at the narrowest width that allows them', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        await pumpWide(tester, const Size(1100, 800));

        expect(
          find.byKey(const ValueKey<String>('searchResultColumn-2')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('one column at 834 portrait', (tester) async {
        if (!sqliteAvailable) return;
        await pumpWide(tester, const Size(834, 1194));

        expect(
          find.byKey(const ValueKey<String>('searchResultColumn-0')),
          findsNothing,
        );
        expect(find.text('Harbour Song 0'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('one column when a filter expands a section', (tester) async {
        if (!sqliteAvailable) return;
        await pumpWide(
          tester,
          const Size(1920, 1080),
          filter: SearchResultType.songs,
        );

        expect(
          find.byKey(const ValueKey<String>('searchResultColumn-0')),
          findsNothing,
        );
        expect(find.text('Harbour Song 0'), findsOneWidget);
      });

      testWidgets('the offline banner sits between the chips and the groups', (
        tester,
      ) async {
        if (!sqliteAvailable) return;
        await pumpWide(tester, const Size(1920, 1080), offline: true);

        final banner = tester.getRect(
          find.text('Searching local library (offline)'),
        );
        final chips = tester.getRect(find.widgetWithText(ChoiceChip, 'All'));
        final group = tester.getRect(
          find.byKey(const ValueKey<String>('searchResultColumn-0')),
        );
        expect(banner.top, greaterThan(chips.bottom));
        expect(banner.bottom, lessThan(group.top));
      });
    });
  });
}
