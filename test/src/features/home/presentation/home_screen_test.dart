import 'dart:math' as math;
import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart' show SemanticsNode;

import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/common_widgets/artwork_scrim.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/features/settings/data/update_check_store.dart';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/routing/home_activity_scope.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/player/data/recommendation_service.dart';
import 'package:navis/src/features/player/presentation/personal_radio_notifier.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/src/routing/offline_glyph.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/listenbrainz_playlist.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/database/daos/library_dao.dart';
import 'package:navis/src/features/library/presentation/genre_providers.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/common_widgets/navis_icon.dart';
import 'package:navis/src/common_widgets/navis_section_header.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/common_widgets/shimmer_placeholder.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:drift/drift.dart' show InsertMode, Value;
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/changelog/changelog_data.dart';
import 'package:navis/src/features/changelog/changelog_provider.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/home/domain/new_releases.dart';
import 'package:navis/src/features/home/presentation/home_deezer_providers.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/features/home/presentation/home_shelves.dart'
    show HomeQuickPicksGrid, homePlayedDay, homeTileGradient;
import 'package:navis/src/features/home/presentation/trending_detail_screen.dart';
import 'package:navis/src/features/library/domain/artist_top_track.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/settings/domain/album_title_shade.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/navis_density.dart';
import 'package:navis/src/features/settings/domain/update_delivery.dart';
import 'package:navis/src/features/settings/domain/update_info.dart';
import 'package:navis/src/common_widgets/notice_icon_disc.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/home/presentation/cover_colour_field.dart';
import 'package:navis/src/theme/navis_color_style.dart';
import 'package:navis/src/theme/navis_density_scope.dart';
import 'package:navis/src/theme/navis_shape_data.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/dock_inset_probe.dart';
import '../../../../helpers/queue_replace_spy.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

import 'package:go_router/go_router.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:navis/src/api/models/internet_radio_station.dart';
import 'package:navis/src/routing/app_routes.dart';

import '../../../../helpers/offline_glyph_harness.dart';

/// An empty artwork cache. The real manager opens a sqflite repository on
/// macOS that cannot be closed before its open completes, and fake-time
/// pumps never let that open finish.
class _EmptyCacheManager extends Fake implements CacheManager {
  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async => null;

  @override
  Future<void> dispose() async {}
}

class _StaticLibrarySyncController extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncIfStale() async {
    return const LibrarySyncState.idle();
  }

  @override
  Future<LibrarySyncState> syncNow({
    bool allowMeteredBroadOverride = false,
  }) async {
    return const LibrarySyncState.idle();
  }
}

/// Stores an album and its songs the way opening an unsynced album does.
class _HydratingLibrarySyncController extends LibrarySyncController {
  new(this._database, this._songIds, {this.gate});

  final NavisDatabase _database;
  final List<String> _songIds;
  final Completer<void>? gate;
  final Completer<void> _started = Completer<void>();

  bool get hydrateStarted => _started.isCompleted;

  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncIfStale() async {
    return const LibrarySyncState.idle();
  }

  @override
  Future<LibrarySyncState> syncNow({
    bool allowMeteredBroadOverride = false,
  }) async {
    return const LibrarySyncState.idle();
  }

  @override
  Future<LibrarySyncState?> hydrateOpenedAlbum(String albumId) async {
    if (!_started.isCompleted) _started.complete();
    await gate?.future;
    await _database
        .into(_database.albumsTable)
        .insert(
          AlbumsTableCompanion.insert(
            id: albumId,
            name: 'Fetched Album',
            songsHydrated: const Value(true),
            isProvisional: const Value(false),
          ),
          mode: InsertMode.insertOrReplace,
        );
    for (final (index, songId) in _songIds.indexed) {
      await _database
          .into(_database.songsTable)
          .insert(
            SongsTableCompanion.insert(
              id: songId,
              title: 'Song $songId',
              albumId: Value(albumId),
              artistName: const Value('Artist'),
              albumName: const Value('Fetched Album'),
              track: Value(index + 1),
              duration: const Value(210),
              isProvisional: const Value(false),
            ),
            mode: InsertMode.insertOrReplace,
          );
    }
    return const LibrarySyncState.idle();
  }
}

class _FixedLibrarySyncController extends LibrarySyncController {
  new(this._fixedState);

  final LibrarySyncState _fixedState;

  @override
  LibrarySyncState build() => _fixedState;

  @override
  Future<LibrarySyncState> syncIfStale() async {
    return _fixedState;
  }

  @override
  Future<LibrarySyncState> syncNow({
    bool allowMeteredBroadOverride = false,
  }) async {
    return _fixedState;
  }
}

class _PendingRefreshLibrarySyncController extends LibrarySyncController {
  int syncNowCalls = 0;
  Completer<LibrarySyncState> _completer = Completer<LibrarySyncState>();

  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncIfStale() async {
    return const LibrarySyncState.idle();
  }

  @override
  Future<LibrarySyncState> syncNow({bool allowMeteredBroadOverride = false}) {
    syncNowCalls++;
    return _completer.future;
  }

  void complete([LibrarySyncState state = const LibrarySyncState.idle()]) {
    if (!_completer.isCompleted) {
      _completer.complete(state);
    }
    _completer = Completer<LibrarySyncState>();
  }
}

class _MatchingRematchController extends ListenBrainzPlaylistRematchController {
  @override
  Set<String> build() => const <String>{'weekly-jams'};
}

class _LastFmIssueRadio extends PersonalRadioNotifier {
  _LastFmIssueRadio(this.lastFmIssue);

  final RecommendationIssue lastFmIssue;

  @override
  Future<RadioStartResult> start({
    RadioFilters filters = const RadioFilters(),
    bool autoPlay = true,
    bool Function()? isCurrent,
  }) async => RadioStartResult(
    insertedCount: 3,
    issue: RecommendationIssue.none,
    lastFmIssue: lastFmIssue,
  );
}

class _BusyRadio extends PersonalRadioNotifier {
  @override
  PersonalRadioState build() => const PersonalRadioState(busy: true);
}

class _RematchProgress extends ListenBrainzPlaylistRematchProgress {
  @override
  Map<String, ({int done, int total})> build() =>
      const <String, ({int done, int total})>{
        'weekly-jams': (done: 2, total: 5),
      };
}

class _AutoAdvancePreference extends Notifier<bool> {
  @override
  bool build() => true;
  void setEnabled({required bool enabled}) => state = enabled;
}

final _autoAdvancePreference = NotifierProvider<_AutoAdvancePreference, bool>(
  _AutoAdvancePreference.new,
);

class _ShowcaseFixture extends Notifier<List<HomeRandomShowcaseItem>> {
  @override
  List<HomeRandomShowcaseItem> build() => const [];
  set items(List<HomeRandomShowcaseItem> value) => state = value;
}

final _showcaseFixture =
    NotifierProvider<_ShowcaseFixture, List<HomeRandomShowcaseItem>>(
      _ShowcaseFixture.new,
    );

class _DownloadedOnlyOn extends DownloadedOnlyFilterController {
  @override
  bool build() => true;
}

class _QueueSpyController extends QueueController {
  List<String>? lastReplaceIds;
  int? lastStartIndex;
  bool? lastAutoPlay;
  bool? lastExpandMatchFlows;

  @override
  List<String> build() => const <String>[];

  @override
  Future<void> replace(
    List<String> ids, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    bool notifyMixSessionReset = true,
    List<String>? originalOrder,
  }) async {
    lastReplaceIds = List<String>.unmodifiable(ids);
    lastStartIndex = startIndex;
    lastAutoPlay = autoPlay;
    lastExpandMatchFlows = expandMatchFlows;
    state = List<String>.unmodifiable(ids);
  }

  @override
  Future<void> replaceWithTableData(
    List<SongsTableData> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    bool notifyMixSessionReset = true,
    List<String>? originalOrder,
  }) async {
    final ids = songs.map((s) => s.id).toList(growable: false);
    lastReplaceIds = List<String>.unmodifiable(ids);
    lastStartIndex = startIndex;
    lastAutoPlay = autoPlay;
    lastExpandMatchFlows = expandMatchFlows;
    state = List<String>.unmodifiable(ids);
  }

  @override
  Future<void> replaceWithSongs(
    List<Song> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    bool notifyMixSessionReset = true,
    List<String>? originalOrder,
  }) async {
    final ids = songs.map((s) => s.id).toList(growable: false);
    lastReplaceIds = List<String>.unmodifiable(ids);
    lastStartIndex = startIndex;
    lastAutoPlay = autoPlay;
    lastExpandMatchFlows = expandMatchFlows;
    state = List<String>.unmodifiable(ids);
  }
}

ListenBrainzDiscoverPlaylist _listenBrainzPlaylist(String id, String title) {
  final sourcePatch = switch (id) {
    'jams' => 'weekly-jams',
    'exploration' => 'weekly-exploration',
    _ => null,
  };
  return ListenBrainzDiscoverPlaylist(
    playlist: ListenBrainzPlaylist(
      identifier: id,
      title: title,
      sourcePatch: sourcePatch,
      tracks: const <ListenBrainzPlaylistTrack>[
        ListenBrainzPlaylistTrack(
          title: 'Remote Song',
          creator: 'Remote Artist',
        ),
      ],
    ),
    recommendations: const <ListenBrainzResolvedRecommendation>[
      ListenBrainzResolvedRecommendation(
        track: ListenBrainzPlaylistTrack(
          title: 'Remote Song',
          creator: 'Remote Artist',
        ),
        status: ListenBrainzRecommendationMatchStatus.matched,
        song: Song(
          id: 'remote-song',
          title: 'Remote Song',
          artist: 'Remote Artist',
          album: 'Remote Album',
        ),
      ),
    ],
  );
}

ListenBrainzDiscoverPlaylist _listenBrainzPlaylistWithApiSongs() {
  return const ListenBrainzDiscoverPlaylist(
    playlist: ListenBrainzPlaylist(
      identifier: 'exploration',
      title: 'Weekly Exploration for alice, week of 2026-06-15',
      sourcePatch: 'weekly-exploration',
      tracks: <ListenBrainzPlaylistTrack>[
        ListenBrainzPlaylistTrack(
          title: 'Remote Song 1',
          creator: 'Remote Artist',
        ),
        ListenBrainzPlaylistTrack(
          title: 'Remote Song 2',
          creator: 'Remote Artist',
        ),
      ],
    ),
    recommendations: <ListenBrainzResolvedRecommendation>[
      ListenBrainzResolvedRecommendation(
        track: ListenBrainzPlaylistTrack(
          title: 'Remote Song 1',
          creator: 'Remote Artist',
        ),
        status: ListenBrainzRecommendationMatchStatus.matched,
        song: Song(
          id: 'remote-song-1',
          title: 'Remote Song 1',
          artist: 'Remote Artist',
          album: 'Remote Album',
        ),
      ),
      ListenBrainzResolvedRecommendation(
        track: ListenBrainzPlaylistTrack(
          title: 'Remote Song 2',
          creator: 'Remote Artist',
        ),
        status: ListenBrainzRecommendationMatchStatus.matched,
        song: Song(
          id: 'remote-song-2',
          title: 'Remote Song 2',
          artist: 'Remote Artist',
          album: 'Remote Album',
        ),
      ),
    ],
  );
}

void _expectWeeklyMarkerAlignedWithNumber(WidgetTester tester) {
  final inactiveTile = find.ancestor(
    of: find.text('Remote Song 1'),
    matching: find.byType(AdaptiveTrackRow),
  );
  final currentTile = find.ancestor(
    of: find.text('Remote Song 2'),
    matching: find.byType(AdaptiveTrackRow),
  );
  final number = find.descendant(of: inactiveTile, matching: find.text('1'));
  final marker = find.descendant(
    of: currentTile,
    matching: find.byIcon(Icons.graphic_eq_rounded),
  );
  expect(number, findsOneWidget);
  expect(marker, findsOneWidget);
  expect(
    tester.getCenter(marker).dx,
    closeTo(tester.getCenter(number).dx, 0.1),
  );
}

ListenBrainzDiscoverPlaylist _listenBrainzPlaylistWithTableSongs() {
  final songs = <SongsTableData>[
    _songRow(id: 'weekly-song-1', title: 'Weekly Song 1', albumId: 'weekly'),
    _songRow(id: 'weekly-song-2', title: 'Weekly Song 2', albumId: 'weekly'),
    _songRow(id: 'weekly-song-3', title: 'Weekly Song 3', albumId: 'weekly'),
  ];
  return ListenBrainzDiscoverPlaylist(
    playlist: const ListenBrainzPlaylist(
      identifier: 'exploration',
      title: 'Weekly Exploration for alice, week of 2026-06-15',
      sourcePatch: 'weekly-exploration',
      tracks: <ListenBrainzPlaylistTrack>[
        ListenBrainzPlaylistTrack(title: 'Weekly Song 1', creator: 'Artist'),
        ListenBrainzPlaylistTrack(title: 'Weekly Song 2', creator: 'Artist'),
        ListenBrainzPlaylistTrack(title: 'Weekly Song 3', creator: 'Artist'),
      ],
    ),
    recommendations: <ListenBrainzResolvedRecommendation>[
      for (final song in songs)
        ListenBrainzResolvedRecommendation(
          track: ListenBrainzPlaylistTrack(
            title: song.title,
            creator: song.artistName,
          ),
          status: ListenBrainzRecommendationMatchStatus.matched,
          tableSong: song,
          song: Song(id: song.id, title: song.title, artist: song.artistName),
        ),
    ],
  );
}

/// A weekly playlist with an on-server match, a remote-only match, an
/// unmatched track and another on-server match, in that order.
ListenBrainzDiscoverPlaylist _listenBrainzMixedPlaylist() {
  final first = _songRow(
    id: 'weekly-song-1',
    title: 'Weekly Song 1',
    albumId: 'weekly',
  );
  final last = _songRow(
    id: 'weekly-song-3',
    title: 'Weekly Song 3',
    albumId: 'weekly',
  );
  return ListenBrainzDiscoverPlaylist(
    playlist: const ListenBrainzPlaylist(
      identifier: 'exploration',
      title: 'Weekly Exploration for alice, week of 2026-06-15',
      sourcePatch: 'weekly-exploration',
      tracks: <ListenBrainzPlaylistTrack>[
        ListenBrainzPlaylistTrack(title: 'Weekly Song 1', creator: 'Artist'),
        ListenBrainzPlaylistTrack(title: 'Remote Song 2', creator: 'Remote'),
        ListenBrainzPlaylistTrack(title: 'Missing Song', creator: 'Nobody'),
        ListenBrainzPlaylistTrack(title: 'Weekly Song 3', creator: 'Artist'),
      ],
    ),
    recommendations: <ListenBrainzResolvedRecommendation>[
      ListenBrainzResolvedRecommendation(
        track: const ListenBrainzPlaylistTrack(
          title: 'Weekly Song 1',
          creator: 'Artist',
        ),
        status: ListenBrainzRecommendationMatchStatus.matched,
        tableSong: first,
        song: Song(id: first.id, title: first.title, artist: 'Artist'),
      ),
      const ListenBrainzResolvedRecommendation(
        track: ListenBrainzPlaylistTrack(
          title: 'Remote Song 2',
          creator: 'Remote',
        ),
        status: ListenBrainzRecommendationMatchStatus.matched,
        song: Song(
          id: 'ext-deezer-song-2',
          title: 'Remote Song 2',
          artist: 'Remote',
          isExternal: true,
        ),
      ),
      const ListenBrainzResolvedRecommendation(
        track: ListenBrainzPlaylistTrack(
          title: 'Missing Song',
          creator: 'Nobody',
        ),
        status: ListenBrainzRecommendationMatchStatus.unmatched,
      ),
      ListenBrainzResolvedRecommendation(
        track: const ListenBrainzPlaylistTrack(
          title: 'Weekly Song 3',
          creator: 'Artist',
        ),
        status: ListenBrainzRecommendationMatchStatus.matched,
        tableSong: last,
        song: Song(id: last.id, title: last.title, artist: 'Artist'),
      ),
    ],
  );
}

SongsTableData _songRow({
  required String id,
  required String title,
  required String albumId,
  String artist = 'Artist',
  int? discNumber,
  int? track,
}) {
  return SongsTableData(
    isProvisional: false,
    isExternal: false,
    id: id,
    title: title,
    albumId: albumId,
    artistName: artist,
    albumName: 'Album',
    discNumber: discNumber,
    track: track,
    duration: 210,
    coverArt: 'cover-$albumId',
  );
}

AlbumWithSongs _albumWithSongs(
  String albumId,
  String albumName,
  List<SongsTableData> songs,
) {
  return AlbumWithSongs(
    album: AlbumsTableData(
      isProvisional: false,
      isExternal: false,
      id: albumId,
      name: albumName,
      artistName: 'Album Artist',
      coverArt: 'cover-$albumId',
      songsHydrated: true,
      artists: const <ArtistRef>[],
    ),
    songs: songs,
  );
}

/// Hides every default Home section except [visible]: a saved order alone
/// gains the default sections it lacks.
List<String> _hiddenExcept(List<String> visible) => <String>[
  for (final id in HomeSectionIds.defaultOrder)
    if (!visible.contains(id)) id,
];

Future<void> _pumpHomeWithSyncState(
  WidgetTester tester,
  LibrarySyncState syncState,
  NavisDatabase database, {
  ThemeData? theme,
  List<Override> extraOverrides = const <Override>[],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: withTestDatabase(
        database,
        overrides: [
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          ..._emptyShelfOverrides(),
          connectivityProvider.overrideWith((ref) => const Stream.empty()),
          // extraOverrides may sign in (a provider is overridden once).
          if (extraOverrides.isEmpty)
            serverConfigStateProvider.overrideWithValue(
              const AsyncData<ServerConfigModel?>(null),
            ),
          subsonicApiProvider.overrideWithValue(null),
          librarySyncControllerProvider.overrideWith(
            () => _FixedLibrarySyncController(syncState),
          ),
          homeLikedSongsProvider.overrideWithValue(
            const AsyncData(<SongsTableData>[]),
          ),
          likedSongsProvider.overrideWithValue(
            const AsyncData(<SongsTableData>[]),
          ),
          homeRecentlyAddedProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeRecentlyPlayedAlbumsProvider.overrideWithValue(
            const AsyncData(<AlbumsTableData>[]),
          ),
          homeRandomAlbumsProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeRandomShowcaseProvider.overrideWith(
            (ref, filters) => const AsyncData(<HomeRandomShowcaseItem>[]),
          ),
          homeMostPlayedSongsProvider.overrideWithValue(
            const AsyncData(<SongsTableData>[]),
          ),
          likedAlbumsRecentProvider.overrideWithValue(
            const AsyncData(<AlbumsTableData>[]),
          ),
          ...extraOverrides,
        ],
      ),
      child: MaterialApp(
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: testTheme(theme),
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
          child: OfflineGlyphScopeHost(child: child!),
        ),
        home: const HomeScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _pumpHomeWithControllerOverride(
  WidgetTester tester, {
  required LibrarySyncController Function() createController,
  required NavisDatabase database,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: withTestDatabase(
        database,
        overrides: [
          appSettingsProvider.overrideWithValue(
            const AsyncData(AppSettingsModel.defaults()),
          ),
          ..._emptyShelfOverrides(),
          connectivityProvider.overrideWith((ref) => const Stream.empty()),
          serverConfigStateProvider.overrideWithValue(
            const AsyncData<ServerConfigModel?>(null),
          ),
          subsonicApiProvider.overrideWithValue(null),
          librarySyncControllerProvider.overrideWith(createController),
          homeLikedSongsProvider.overrideWithValue(
            const AsyncData(<SongsTableData>[]),
          ),
          likedSongsProvider.overrideWithValue(
            const AsyncData(<SongsTableData>[]),
          ),
          homeRecentlyAddedProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeRecentlyPlayedAlbumsProvider.overrideWithValue(
            const AsyncData(<AlbumsTableData>[]),
          ),
          homeRandomAlbumsProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeRandomShowcaseProvider.overrideWith(
            (ref, filters) => const AsyncData(<HomeRandomShowcaseItem>[]),
          ),
          homeMostPlayedSongsProvider.overrideWithValue(
            const AsyncData(<SongsTableData>[]),
          ),
          likedAlbumsRecentProvider.overrideWithValue(
            const AsyncData(<AlbumsTableData>[]),
          ),
        ],
      ),
      child: MaterialApp(
        theme: testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const HomeScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _pumpRandomSectionHome(
  WidgetTester tester, {
  required List<HomeRandomShowcaseItem> randomAlbums,
  required NavisDatabase database,
  List<PlaylistLibraryItem> madeItems = const <PlaylistLibraryItem>[],
  List<Override> overrides = const <Override>[],
  bool settle = true,
  bool nativeTouch = false,
  bool forceDesktop = false,
  bool mutableShowcase = false,
  List<SongsTableData> homeLikedSongs = const [],
  List<String> sectionOrder = const [HomeSectionIds.randomAlbums],
  bool reduceMotion = true,
  ValueNotifier<bool>? homeActive,
  ThemeData? baseTheme,
  ValueNotifier<ThemeData?>? themeNotifier,
  double textScale = 1,
  bool loadingShowcase = false,
}) async {
  final sectionOverrides = withTestDatabase(
    database,
    overrides: <Override>[
      appSettingsProvider.overrideWithValue(
        AsyncData(
          const AppSettingsModel.defaults().copyWith(
            homeSectionOrder: sectionOrder,
            homeSectionsHidden: _hiddenExcept(sectionOrder),
          ),
        ),
      ),
      connectivityProvider.overrideWith((ref) => const Stream.empty()),
      serverConfigStateProvider.overrideWithValue(
        const AsyncData<ServerConfigModel?>(null),
      ),
      librarySyncControllerProvider.overrideWith(
        _StaticLibrarySyncController.new,
      ),
      subsonicApiProvider.overrideWithValue(null),
      playlistLibraryItemsProvider.overrideWithValue(AsyncData(madeItems)),
      // The weekly detail route reads the stream, not the library items.
      listenBrainzDiscoverStreamProvider.overrideWith(
        (ref) => Stream.value(<ListenBrainzDiscoverPlaylist>[
          for (final item in madeItems)
            if (item.virtualPlaylist case final playlist?) playlist,
        ]),
      ),
      homeRandomShowcaseProvider.overrideWith(
        (ref, filters) => loadingShowcase
            ? const AsyncLoading<List<HomeRandomShowcaseItem>>()
            : AsyncData(
                mutableShowcase ? ref.watch(_showcaseFixture) : randomAlbums,
              ),
      ),
      homeLikedSongsProvider.overrideWithValue(AsyncData(homeLikedSongs)),
      likedSongsProvider.overrideWithValue(const AsyncData(<SongsTableData>[])),
      homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
      homeRecentlyPlayedAlbumsProvider.overrideWithValue(
        const AsyncData(<AlbumsTableData>[]),
      ),
      homeMostPlayedSongsProvider.overrideWithValue(
        const AsyncData(<SongsTableData>[]),
      ),
      songDownloadStateProvider.overrideWith(
        (ref, songId) => SongDownloadState.none,
      ),
      likedAlbumsRecentProvider.overrideWithValue(
        const AsyncData(<AlbumsTableData>[]),
      ),
      ...overrides,
    ],
  );
  // Weekly playlists open their real route, as in the app.
  final router = GoRouter(
    routes: <RouteBase>[
      GoRoute(
        path: AppRoutes.home,
        builder: (context, state) => Builder(
          builder: (context) {
            Widget screen = const HomeScreen();
            if (nativeTouch || forceDesktop) {
              screen = AdaptiveContextScope(
                adaptiveContext: resolveAdaptiveContext(
                  desktopRuntime: forceDesktop,
                  viewportSize: MediaQuery.sizeOf(context),
                  safePadding: EdgeInsets.zero,
                ),
                child: screen,
              );
            }
            return homeActive == null
                ? screen
                : ValueListenableBuilder<bool>(
                    valueListenable: homeActive,
                    child: screen,
                    builder: (context, active, child) =>
                        HomeActivityScope(active: active, child: child!),
                  );
          },
        ),
      ),
      GoRoute(
        path: '${AppRoutes.library}/${AppRoutes.listenBrainzSegment}',
        builder: (context, state) => ListenBrainzWeeklyDetailScreen(
          sourcePatch: state.pathParameters['sourcePatch']!,
        ),
      ),
      GoRoute(
        path: AppRoutes.trending,
        builder: (context, state) => const TrendingDetailScreen(),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: sectionOverrides,
      child: ValueListenableBuilder<ThemeData?>(
        valueListenable: themeNotifier ?? ValueNotifier(baseTheme),
        builder: (context, theme, _) => MaterialApp.router(
          theme: testTheme(theme),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(
              disableAnimations: reduceMotion,
              textScaler: TextScaler.linear(textScale),
            ),
            child: child!,
          ),
          routerConfig: router,
        ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _pumpWeeklyDetail(
  WidgetTester tester, {
  required Stream<List<ListenBrainzDiscoverPlaylist>> playlists,
  String sourcePatch = 'weekly-jams',
  NavisDatabase? database,
  ThemeData? theme,
  List<Override> overrides = const <Override>[],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      key: ValueKey<Stream<List<ListenBrainzDiscoverPlaylist>>>(playlists),
      overrides: database == null
          ? <Override>[
              ...overrides,
              listenBrainzDiscoverStreamProvider.overrideWith(
                (ref) => playlists,
              ),
              // The playlist artwork reads the cover shape setting.
              appSettingsProvider.overrideWithValue(
                const AsyncData(AppSettingsModel.defaults()),
              ),
              ..._emptyShelfOverrides(),
            ]
          : withTestDatabase(
              database,
              overrides: <Override>[
                ...overrides,
                listenBrainzDiscoverStreamProvider.overrideWith(
                  (ref) => playlists,
                ),
              ],
            ),
      child: MaterialApp(
        theme: theme ?? testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: ListenBrainzWeeklyDetailScreen(
          key: ValueKey<Stream<List<ListenBrainzDiscoverPlaylist>>>(playlists),
          sourcePatch: sourcePatch,
        ),
      ),
    ),
  );
}

/// The H2c shelves with nothing in them, so Home never opens a database
/// stream (its timers outlive the test) for a shelf the test is not about.
List<Override> _emptyShelfOverrides() => <Override>[
  playlistLibraryItemsProvider.overrideWithValue(
    const AsyncData(<PlaylistLibraryItem>[]),
  ),
  homeAlbumDecadesProvider.overrideWith(
    (ref, key) => Stream.value(const <HomeDecade>[]),
  ),
  homeAlbumsInDecadeProvider.overrideWith(
    (ref, key) => Stream.value(const <AlbumsTableData>[]),
  ),
  radioStationsProvider.overrideWith(
    (ref) async => const <InternetRadioStation>[],
  ),
  localRadioStationsProvider.overrideWith(
    (ref) => Stream.value(const <InternetRadioStation>[]),
  ),
  homeOnThisDayProvider.overrideWith(
    (ref) => Stream.value(const <({SongsTableData song, DateTime playedAt})>[]),
  ),
];

/// The player already holds album a1 (a paused restored queue).
final _albumOneLoaded = homeLoadedAlbumIdProvider.overrideWithValue(
  const AsyncData<String?>('a1'),
);

Future<void> _pumpHomeWithAppSettings(
  WidgetTester tester, {
  required NavisDatabase database,
  AppSettingsModel appSettings = const AppSettingsModel.defaults(),
  List<SongsTableData> homeLikedSongs = const <SongsTableData>[],
  List<SongsTableData> likedSongs = const <SongsTableData>[],
  List<SongsTableData> mostPlayedSongs = const <SongsTableData>[],
  List<SongsTableData> recentlyPlayedSongs = const <SongsTableData>[],
  AsyncValue<List<AlbumsTableData>> recentlyPlayedAlbums = const AsyncData(
    <AlbumsTableData>[],
  ),
  AsyncValue<List<AlbumsTableData>> downloadedRecentlyPlayedAlbums =
      const AsyncData(<AlbumsTableData>[]),
  AsyncValue<({Set<String> albumIds, Set<String> artistIds})>
  downloadedContentIds = const AsyncData((
    albumIds: <String>{},
    artistIds: <String>{},
  )),
  List<HomeRandomShowcaseItem> randomShowcase =
      const <HomeRandomShowcaseItem>[],
  List<Album> recentlyAdded = const <Album>[],
  Set<String> downloadedSongIds = const <String>{},
  List<Override>? shelfOverrides,
  List<Override> overrides = const <Override>[],
  Override? homeLikedSongsOverride,
  Override? likedSongsOverride,
  bool likedSongsFromDatabase = false,
  List<SongsTableData> homeDownloadedLikedSongs = const <SongsTableData>[],
  // False when a spinner runs for ever: pump a fixed span instead.
  bool settle = true,
  TextScaler? textScaler,
  AppNoticeController? notices,
  Widget Function(BuildContext context, Widget home)? wrapHome,
  Duration lastPlayedAgo = const Duration(hours: 3),
  NavisShapeData? shape,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: withTestDatabase(
        database,
        overrides: <Override>[
          appSettingsProvider.overrideWithValue(AsyncData(appSettings)),
          connectivityProvider.overrideWith((ref) => const Stream.empty()),
          serverConfigStateProvider.overrideWithValue(
            const AsyncData<ServerConfigModel?>(null),
          ),
          subsonicApiProvider.overrideWithValue(null),
          librarySyncControllerProvider.overrideWith(
            _StaticLibrarySyncController.new,
          ),
          if (!likedSongsFromDatabase) ...<Override>[
            homeLikedSongsOverride ??
                homeLikedSongsProvider.overrideWithValue(
                  AsyncData(homeLikedSongs),
                ),
            likedSongsOverride ??
                likedSongsProvider.overrideWithValue(AsyncData(likedSongs)),
          ],
          downloadedSongIdsProvider.overrideWithValue(
            AsyncData(downloadedSongIds),
          ),
          downloadedContentIdsProvider.overrideWithValue(downloadedContentIds),
          homeRecentlyAddedProvider.overrideWithValue(AsyncData(recentlyAdded)),
          homeDownloadedRecentlyAddedAlbumsProvider.overrideWithValue(
            const AsyncData(<AlbumsTableData>[]),
          ),
          homeRecentlyPlayedAlbumsProvider.overrideWithValue(
            recentlyPlayedAlbums,
          ),
          homeDownloadedRecentlyPlayedAlbumsProvider.overrideWithValue(
            downloadedRecentlyPlayedAlbums,
          ),
          homeRandomAlbumsProvider.overrideWithValue(
            const AsyncData(<Album>[]),
          ),
          homeDownloadedRandomAlbumsProvider.overrideWithValue(
            const AsyncData(<AlbumsTableData>[]),
          ),
          homeRandomShowcaseProvider.overrideWith(
            (ref, filters) => AsyncData(randomShowcase),
          ),
          homeMostPlayedSongsProvider.overrideWithValue(
            AsyncData(mostPlayedSongs),
          ),
          homeDownloadedLikedSongsProvider.overrideWithValue(
            AsyncData(homeDownloadedLikedSongs),
          ),
          homeDownloadedMostPlayedSongsProvider.overrideWithValue(
            const AsyncData(<SongsTableData>[]),
          ),
          homeRecentlyPlayedProvider.overrideWithValue(
            AsyncData(recentlyPlayedSongs),
          ),
          likedAlbumsRecentProvider.overrideWithValue(
            const AsyncData(<AlbumsTableData>[]),
          ),
          ...(shelfOverrides ?? _emptyShelfOverrides()),
          // Away for hours by default, so Jump Back In's card is due.
          homeLastPlayedAtProvider.overrideWith(
            (ref) => Stream.value(DateTime.now().subtract(lastPlayedAgo)),
          ),
          ...overrides,
        ],
      ),
      child: MaterialApp(
        theme: testTheme(
          ThemeData(extensions: <ThemeExtension<dynamic>>[?shape]),
        ),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx)
              .copyWith(disableAnimations: true, textScaler: textScaler),
          child: notices == null
              ? child!
              : AppNoticeScope(notifier: notices, child: child!),
        ),
        home: wrapHome == null
            ? const HomeScreen()
            : Builder(
                builder: (context) => wrapHome(context, const HomeScreen()),
              ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 500));
  }
}

void _testWidgetsWithCleanup(
  String description,
  WidgetTesterCallback callback,
) {
  testWidgets(description, (tester) async {
    try {
      await callback(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpAndSettle();
    }
  });
}

class _AddSpy extends QueueReplaceSpy {
  final List<String> added = <String>[];

  @override
  Future<void> add(String songId) async {
    added.add(songId);
  }
}

void main() {
  late NavisDatabase database;

  setUpAll(() {
    database = createTestDatabase();
  });

  tearDownAll(() async {
    await database.close();
  });

  for (final (name, size, headerKey, rowKey)
      in <(String, Size, String, String)>[
        (
          'phone',
          const Size(390, 844),
          'homePhoneHeaderRow',
          'homeMobileActionRow',
        ),
        (
          'compact wide',
          const Size(844, 390),
          'homeCompactWideHeaderRow',
          'homeCompactWideActionRow',
        ),
      ])
    testWidgets('offline glyph never moves the Home header ($name)', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, size);
      await _pumpHomeWithSyncState(
        tester,
        const LibrarySyncState.idle(),
        database,
        extraOverrides: offlineGlyphOverrides,
      );
      await expectOfflineGlyphMovesNothing(
        tester,
        title: find.byKey(ValueKey<String>(headerKey)),
        action: find.byKey(ValueKey<String>(rowKey)),
      );
      expectOfflineGlyphBesideAction(
        tester,
        find.descendant(
          of: find.byKey(ValueKey<String>(rowKey)),
          matching: find.byType(IconButton),
        ),
      );
    });

  for (final size in dockProbeSizes)
    testWidgets('Home pads for the floating dock @${size.width.toInt()}', (
      tester,
    ) async {
      await expectPageScrollsUnderDock(
        tester,
        () => _pumpRandomSectionHome(
          tester,
          randomAlbums: const <HomeRandomShowcaseItem>[],
          database: database,
          sectionOrder: const [
            HomeSectionIds.likedTracks,
            HomeSectionIds.recentlyAdded,
          ],
          homeLikedSongs: [
            for (var i = 0; i < 80; i++)
              _songRow(id: 'dock-$i', title: 'Dock song $i', albumId: 'al'),
          ],
        ),
        size: size,
      );
    });

  group('weekly detail phone header', () {
    const appBarKey = ValueKey<String>('albumDetailMobileExpandedArtAppBar');
    const playlist = ListenBrainzDiscoverPlaylist(
      playlist: ListenBrainzPlaylist(
        identifier: 'jams',
        title: 'Weekly Jams for alice',
        sourcePatch: 'weekly-jams',
        tracks: <ListenBrainzPlaylistTrack>[
          ListenBrainzPlaylistTrack(title: 'Header track'),
        ],
      ),
      recommendations: <ListenBrainzResolvedRecommendation>[
        ListenBrainzResolvedRecommendation(
          track: ListenBrainzPlaylistTrack(title: 'Header track'),
          status: ListenBrainzRecommendationMatchStatus.pending,
        ),
      ],
    );

    Future<void> pump(WidgetTester tester, ThemeData theme) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await _pumpWeeklyDetail(
        tester,
        playlists: Stream<List<ListenBrainzDiscoverPlaylist>>.value(
          const <ListenBrainzDiscoverPlaylist>[playlist],
        ),
        theme: theme,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
    }

    Finder inAppBar(Finder finder) =>
        find.descendant(of: find.byKey(appBarKey), matching: finder);
    final title = find.text('Weekly Jams');
    final gradient = find.byWidgetPredicate(
      (widget) =>
          widget is DecoratedBox &&
          widget.decoration is BoxDecoration &&
          (widget.decoration as BoxDecoration).gradient != null,
    );

    testWidgets('overlays the title on a fade by default', (tester) async {
      await pump(tester, buildDarkTheme(Colors.teal));

      // The collapsed toolbar title and the overlay.
      expect(inAppBar(title), findsNWidgets(2));
      expect(inAppBar(gradient), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('uses the shared transparent system overlay style', (
      tester,
    ) async {
      await pump(tester, buildDarkTheme(Colors.teal));

      final bar = tester.widget<SliverAppBar>(find.byKey(appBarKey));
      expect(bar.systemOverlayStyle, same(kNavisOverlayStyle));
    });

    testWidgets('keeps the art clear under Flat text over artwork', (
      tester,
    ) async {
      await pump(tester, buildDarkTheme(Colors.teal, flat: true));

      // Only the collapsed toolbar title stays in the app bar.
      expect(inAppBar(title), findsOneWidget);
      expect(inAppBar(gradient), findsNothing);
      expect(title, findsNWidgets(2));
      // The expanded art is as tall as the 390 px wide screen.
      expect(tester.getTopLeft(title.last).dy, greaterThanOrEqualTo(390));
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('weekly detail uses a track skeleton while loading', (
    tester,
  ) async {
    final controller = StreamController<List<ListenBrainzDiscoverPlaylist>>();
    addTearDown(controller.close);

    await _pumpWeeklyDetail(tester, playlists: controller.stream);
    await tester.pump();

    expect(find.text('Weekly Jams'), findsOneWidget);
    expect(find.byType(ShimmerListTile), findsNWidgets(8));
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('weekly detail gives empty and failed states a safe recovery', (
    tester,
  ) async {
    await _pumpWeeklyDetail(
      tester,
      playlists: Stream<List<ListenBrainzDiscoverPlaylist>>.value(
        const <ListenBrainzDiscoverPlaylist>[],
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No Weekly Playlist Available'), findsOneWidget);
    expect(find.text('Refresh to check for a new playlist.'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);

    await _pumpWeeklyDetail(
      tester,
      playlists: Stream<List<ListenBrainzDiscoverPlaylist>>.error(
        StateError('private implementation detail'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Could Not Load Weekly Playlist'), findsOneWidget);
    expect(find.text('Check your connection and try again.'), findsOneWidget);
    expect(find.textContaining('private implementation detail'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
  });

  testWidgets('weekly unavailable-track states use localized recovery copy', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(1366, 900));
    const playlist = ListenBrainzDiscoverPlaylist(
      playlist: ListenBrainzPlaylist(
        identifier: 'jams',
        title: 'Weekly Jams for alice',
        sourcePatch: 'weekly-jams',
        tracks: <ListenBrainzPlaylistTrack>[
          ListenBrainzPlaylistTrack(title: 'Pending track'),
          ListenBrainzPlaylistTrack(title: 'Ambiguous track'),
          ListenBrainzPlaylistTrack(title: 'Unavailable track'),
        ],
      ),
      recommendations: <ListenBrainzResolvedRecommendation>[
        ListenBrainzResolvedRecommendation(
          track: ListenBrainzPlaylistTrack(title: 'Pending track'),
          status: ListenBrainzRecommendationMatchStatus.pending,
        ),
        ListenBrainzResolvedRecommendation(
          track: ListenBrainzPlaylistTrack(title: 'Ambiguous track'),
          status: ListenBrainzRecommendationMatchStatus.ambiguous,
        ),
        ListenBrainzResolvedRecommendation(
          track: ListenBrainzPlaylistTrack(title: 'Unavailable track'),
          status: ListenBrainzRecommendationMatchStatus.unmatched,
        ),
      ],
    );

    await _pumpWeeklyDetail(
      tester,
      playlists: Stream<List<ListenBrainzDiscoverPlaylist>>.value(
        const <ListenBrainzDiscoverPlaylist>[playlist],
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.text('Matching'), findsOneWidget);
    // Short labels on the title line; full wording in their tooltips.
    expect(find.text('Unclear Match'), findsOneWidget);
    expect(find.text('Not on Server'), findsOneWidget);
    // These tooltips exclude themselves from semantics, and find.byTooltip
    // reads such messages only from package:flutter's Tooltip type.
    Finder statusTooltip(String message) => find.byWidgetPredicate(
      (widget) => widget is Tooltip && widget.message == message,
    );
    expect(statusTooltip('Ambiguous Match'), findsOneWidget);
    expect(statusTooltip('Not available on your server'), findsOneWidget);
    expect(find.byTooltip('Matching'), findsOneWidget);
    expect(find.byTooltip('Search'), findsNWidgets(2));
  });

  testWidgets('weekly detail labels the Match action while a rematch runs', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 900));
    const playlist = ListenBrainzDiscoverPlaylist(
      playlist: ListenBrainzPlaylist(
        identifier: 'jams',
        title: 'Weekly Jams for alice',
        sourcePatch: 'weekly-jams',
        tracks: <ListenBrainzPlaylistTrack>[
          ListenBrainzPlaylistTrack(title: 'Unavailable track'),
        ],
      ),
      recommendations: <ListenBrainzResolvedRecommendation>[
        ListenBrainzResolvedRecommendation(
          track: ListenBrainzPlaylistTrack(title: 'Unavailable track'),
          status: ListenBrainzRecommendationMatchStatus.unmatched,
        ),
      ],
    );

    await _pumpWeeklyDetail(
      tester,
      playlists: Stream<List<ListenBrainzDiscoverPlaylist>>.value(
        const <ListenBrainzDiscoverPlaylist>[playlist],
      ),
      overrides: <Override>[
        listenBrainzPlaylistRematchControllerProvider.overrideWith(
          _MatchingRematchController.new,
        ),
      ],
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    final matching = find.text('Matching');
    expect(matching, findsOneWidget);
    expect(find.text('Match'), findsNothing);
  });

  testWidgets('weekly detail shows how far the rematch has got', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 900));
    const playlist = ListenBrainzDiscoverPlaylist(
      playlist: ListenBrainzPlaylist(
        identifier: 'jams',
        title: 'Weekly Jams for alice',
        sourcePatch: 'weekly-jams',
        tracks: <ListenBrainzPlaylistTrack>[
          ListenBrainzPlaylistTrack(title: 'Unavailable track'),
        ],
      ),
      recommendations: <ListenBrainzResolvedRecommendation>[
        ListenBrainzResolvedRecommendation(
          track: ListenBrainzPlaylistTrack(title: 'Unavailable track'),
          status: ListenBrainzRecommendationMatchStatus.unmatched,
        ),
      ],
    );

    await _pumpWeeklyDetail(
      tester,
      playlists: Stream<List<ListenBrainzDiscoverPlaylist>>.value(
        const <ListenBrainzDiscoverPlaylist>[playlist],
      ),
      overrides: <Override>[
        listenBrainzPlaylistRematchControllerProvider.overrideWith(
          _MatchingRematchController.new,
        ),
        listenBrainzPlaylistRematchProgressProvider.overrideWith(
          _RematchProgress.new,
        ),
      ],
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(find.text('Matching 2 of 5'), findsOneWidget);
  });

  for (final desktop in <bool>[false, true]) {
    testWidgets(
      'weekly detail ${desktop ? 'keeps the download button on desktop' : 'shows the download glyph, not a button, on touch'}',
      (tester) async {
        setAdaptiveTestViewport(
          tester,
          desktop ? const Size(1366, 900) : const Size(390, 900),
        );
        await _pumpWeeklyDetail(
          tester,
          playlists: Stream<List<ListenBrainzDiscoverPlaylist>>.value(
            <ListenBrainzDiscoverPlaylist>[
              _listenBrainzPlaylistWithTableSongs(),
            ],
          ),
          sourcePatch: 'weekly-exploration',
          database: database,
          overrides: <Override>[
            songDownloadStateProvider.overrideWith(
              (ref, songId) => const SongDownloadState(
                status: SongDownloadStatus.downloaded,
              ),
            ),
          ],
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));

        expect(find.text('Weekly Song 1'), findsOneWidget);
        expect(
          find.byType(SongDownloadStatusIcon),
          desktop ? findsNWidgets(3) : findsNothing,
        );
        expect(
          find.byType(SongDownloadStatusGlyph),
          desktop ? findsNothing : findsNWidgets(3),
        );
      },
    );
  }

  group('update tile', () {
    const update = UpdateInfo(
      sha256: null,
      size: null,
      tagName: 'v9.9.9',
      htmlUrl: 'https://example.com/release',
      delivery: UpdateDelivery.storeRedirect,
    );
    final tile = find.byKey(const ValueKey<String>('updateTileOpen'));
    late _DismissUpdateStore dismissStore;
    setUp(() => dismissStore = _DismissUpdateStore());

    Future<void> pumpWith(
      WidgetTester tester,
      AppSettingsModel settings, {
      UpdateInfo info = update,
      UpdateInfo Function()? currentUpdate,
    }) {
      return _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: settings,
        // The tile's own gate is under test, not the provider's.
        overrides: <Override>[
          updateCheckStoreProvider.overrideWithValue(dismissStore),
          updateProvider.overrideWith((ref) async {
            return currentUpdate?.call() ?? info;
          }),
        ],
      );
    }

    testWidgets('shows the version title, tonal action and no icon disc', (
      tester,
    ) async {
      await pumpWith(tester, const AppSettingsModel.defaults());
      expect(tile, findsOneWidget);
      expect(find.byType(MaterialBanner), findsNothing);
      expect(find.text('Navis v9.9.9 Is Ready'), findsOneWidget);
      expect(find.text('Update on Google Play'), findsOneWidget);
      expect(find.byIcon(Icons.system_update_outlined), findsNothing);
      expect(
        find.descendant(of: tile, matching: find.byType(NoticeIconDisc)),
        findsNothing,
      );
      expect(find.text('Open in Play Store'), findsOneWidget);
      expect(find.text('Release Notes'), findsOneWidget);
      expect(
        find.descendant(of: tile, matching: find.byType(FilledButton)),
        findsOneWidget,
      );
    });

    testWidgets('actions read primary, Release Notes, then Dismiss', (
      tester,
    ) async {
      await pumpWith(tester, const AppSettingsModel.defaults());
      final action = tester.getTopLeft(
        find.byKey(const ValueKey<String>('updateTileAction')),
      );
      final notes = tester.getTopLeft(
        find.byKey(const ValueKey<String>('updateTileReleaseNotes')),
      );
      final dismiss = find.byKey(const ValueKey<String>('updateTileDismiss'));
      expect(
        find.descendant(of: dismiss, matching: find.text('Dismiss')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.close), findsNothing);
      expect(action.dx, lessThan(notes.dx));
      expect(notes.dx, lessThan(tester.getTopLeft(dismiss).dx));
      expect(action.dy, closeTo(notes.dy, 2));
    });

    final labels = <String, (UpdateInfo, String, String)>{
      'self-update installs in the app': (
        const UpdateInfo(
          sha256: null,
          size: null,
          tagName: 'v1.5.0-dev.7',
          htmlUrl: 'https://example.com/release',
          delivery: UpdateDelivery.selfUpdate,
          downloadUrl: 'https://example.com/app.apk',
        ),
        'Install',
        'Installs in a minute.',
      ),
      'desktop with an asset installs': (
        const UpdateInfo(
          sha256: null,
          size: null,
          tagName: 'v1.5.0',
          htmlUrl: 'https://example.com/release',
          delivery: UpdateDelivery.desktopSelfUpdate,
          downloadUrl: 'https://example.com/app.zip',
        ),
        'Install',
        'Installs in a minute.',
      ),
      'desktop without an asset downloads': (
        const UpdateInfo(
          sha256: null,
          size: null,
          tagName: 'v1.5.0',
          htmlUrl: 'https://example.com/release',
          delivery: UpdateDelivery.desktopSelfUpdate,
        ),
        'Download',
        'Opens the download page.',
      ),
    };
    for (final entry in labels.entries) {
      testWidgets(entry.key, (tester) async {
        final (info, action, body) = entry.value;
        await pumpWith(tester, const AppSettingsModel.defaults(), info: info);
        expect(find.text('Navis ${info.tagName} Is Ready'), findsOneWidget);
        expect(find.text(body), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('updateTileAction')),
            matching: find.text(action),
          ),
          findsOneWidget,
        );
      });
    }

    testWidgets(
      'dismiss hides the current update and a newer build shows again',
      (tester) async {
        var current = update;
        await pumpWith(
          tester,
          const AppSettingsModel.defaults(),
          currentUpdate: () => current,
        );
        final container = ProviderScope.containerOf(tester.element(tile));
        await tester.tap(
          find.byKey(const ValueKey<String>('updateTileDismiss')),
        );
        await tester.pumpAndSettle();
        expect(tile, findsNothing);
        expect(await container.read(updateProvider.future), same(update));
        container.invalidate(updateProvider);
        await tester.pumpAndSettle();
        expect(tile, findsNothing);
        current = const UpdateInfo(
          tagName: 'v9.9.9',
          buildNumber: 2,
          htmlUrl: 'https://example.com/release',
          delivery: UpdateDelivery.storeRedirect,
          sha256: null,
          size: null,
        );
        container.invalidate(updateProvider);
        await tester.pumpAndSettle();
        expect(tile, findsOneWidget);
      },
    );

    for (final entry in <String, AppSettingsModel>{
      'automatic checks are off': const AppSettingsModel.defaults().copyWith(
        updateCheckEnabled: false,
      ),
      'the update service is off': const AppSettingsModel.defaults().copyWith(
        disabledIntegrations: '["updates"]',
      ),
      'the master switch is off': const AppSettingsModel.defaults().copyWith(
        externalIntegrationsEnabled: false,
      ),
    }.entries) {
      testWidgets('hides the tile when ${entry.key}', (tester) async {
        await pumpWith(tester, entry.value);
        expect(tile, findsNothing);
      });
    }
  });

  testWidgets('home does not show retired Listen Together entry point', (
    tester,
  ) async {
    await _pumpHomeWithAppSettings(
      tester,
      database: database,
      appSettings: const AppSettingsModel.defaults(),
    );

    expect(find.text('Listen Together'), findsNothing);
    expect(find.textContaining('Voyage'), findsNothing);
  });

  testWidgets('major release notes stay in context on Home', (tester) async {
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(390, 844);
    addTearDown(() {
      view.resetPhysicalSize();
      view.resetDevicePixelRatio();
    });

    await _pumpHomeWithAppSettings(
      tester,
      database: database,
      overrides: <Override>[
        changelogToShowProvider.overrideWith(
          (ref) async => const ChangelogDiscovery(
            current: _majorRelease,
            featured: _majorRelease,
          ),
        ),
      ],
    );

    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('changelogDiscoveryOpen')),
      findsOneWidget,
    );
    expect(find.text('Meet Navis 9.9 “Aurora”'), findsOneWidget);
    // One plain line names the highlights instead of a row of chips.
    expect(
      find.text('Equalizer, Speed and pitch, AutoEQ and 1 more'),
      findsOneWidget,
    );
    expect(find.text('+1'), findsNothing);
    // The card carries badges only, never the release's description.
    expect(find.text(_majorRelease.entries.first.text), findsNothing);
    await expectLater(
      find.byType(HomeScreen),
      matchesGoldenFile('goldens/home_changelog_discovery_card.png'),
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('changelogDiscoveryDismiss')),
    );
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('changelogDiscoveryOpen')),
      findsNothing,
    );
  });

  testWidgets(
    'the 1.5.0 Integrations notice sits below the release notes row',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.physicalSize = const Size(390, 844);
      addTearDown(() {
        view.resetPhysicalSize();
        view.resetDevicePixelRatio();
      });
      final changelog = changelogToShowProvider.overrideWith(
        (ref) async => const ChangelogDiscovery(
          current: _majorRelease,
          featured: _majorRelease,
        ),
      );

      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        overrides: <Override>[
          changelog,
          onboardingRequiredProvider.overrideWithValue(false),
        ],
      );
      expect(
        find.byKey(const ValueKey<String>('integrationsNoticeOpen')),
        findsOneWidget,
      );
      expect(
        tester
            .getBottomLeft(
              find.byKey(const ValueKey<String>('changelogDiscoveryOpen')),
            )
            .dy,
        lessThan(
          tester
              .getTopLeft(
                find.byKey(const ValueKey<String>('integrationsNoticeOpen')),
              )
              .dy,
        ),
      );
      await expectLater(
        find.byType(HomeScreen),
        matchesGoldenFile('goldens/home_integrations_notice_card.png'),
      );

      // Seen, or before setup is complete: only the release notes row.
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        overrides: <Override>[
          changelog,
          onboardingRequiredProvider.overrideWithValue(true),
        ],
      );
      expect(
        find.byKey(const ValueKey<String>('integrationsNoticeOpen')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('changelogDiscoveryOpen')),
        findsOneWidget,
      );
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: const AppSettingsModel.defaults().copyWith(
          integrationsNoticeDismissed: true,
        ),
        overrides: <Override>[
          changelog,
          onboardingRequiredProvider.overrideWithValue(false),
        ],
      );
      expect(
        find.byKey(const ValueKey<String>('changelogDiscoveryOpen')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'the setup invitation replaces the release notes; the Integrations notice sits below',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1;
      view.physicalSize = const Size(390, 844);
      addTearDown(() {
        view.resetPhysicalSize();
        view.resetDevicePixelRatio();
      });
      final changelog = changelogToShowProvider.overrideWith(
        (ref) async => const ChangelogDiscovery(
          current: _majorRelease,
          featured: _majorRelease,
        ),
      );
      final info = packageInfoProvider.overrideWith(
        (ref) async => PackageInfo(
          appName: 'Navis',
          packageName: 'test.navis',
          version: '1.5.0',
          buildNumber: '10500',
        ),
      );
      final setup = find.byKey(const ValueKey<String>('setupHighlightsOpen'));
      final integrations = find.byKey(
        const ValueKey<String>('integrationsNoticeOpen'),
      );
      final whatsNew = find.byKey(
        const ValueKey<String>('changelogDiscoveryOpen'),
      );

      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        overrides: <Override>[
          changelog,
          info,
          onboardingRequiredProvider.overrideWithValue(false),
        ],
      );
      expect(integrations, findsOneWidget);
      expect(setup, findsOneWidget);
      expect(whatsNew, findsNothing);

      // The Integrations notice seen: only the setup invitation.
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: const AppSettingsModel.defaults().copyWith(
          integrationsNoticeDismissed: true,
        ),
        overrides: <Override>[
          changelog,
          info,
          onboardingRequiredProvider.overrideWithValue(false),
        ],
      );
      expect(integrations, findsNothing);
      expect(setup, findsOneWidget);
      expect(whatsNew, findsNothing);
      expect(find.text('New Appearance Options'), findsOneWidget);

      // Setup invitation dismissed or acknowledged: What's New returns.
      for (final settings in <AppSettingsModel>[
        const AppSettingsModel.defaults().copyWith(
          integrationsNoticeDismissed: true,
          setupCardDismissedRelease: '1.5.0',
        ),
        const AppSettingsModel.defaults().copyWith(
          integrationsNoticeDismissed: true,
          setupHighlightsSeenRelease: '1.5.0',
        ),
      ]) {
        await _pumpHomeWithAppSettings(
          tester,
          database: database,
          appSettings: settings,
          overrides: <Override>[
            changelog,
            info,
            onboardingRequiredProvider.overrideWithValue(false),
          ],
        );
        expect(setup, findsNothing);
        expect(integrations, findsNothing);
        expect(whatsNew, findsOneWidget);
      }

      // Integrations still unread with the setup invitation dismissed.
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: const AppSettingsModel.defaults().copyWith(
          setupHighlightsSeenRelease: '1.5.0',
        ),
        overrides: <Override>[
          changelog,
          info,
          onboardingRequiredProvider.overrideWithValue(false),
        ],
      );
      expect(setup, findsNothing);
      expect(integrations, findsOneWidget);
      expect(whatsNew, findsOneWidget);

      // Everything seen: the release notes row returns.
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: const AppSettingsModel.defaults().copyWith(
          setupHighlightsSeenRelease: '1.5.0',
          integrationsNoticeDismissed: true,
        ),
        overrides: <Override>[
          changelog,
          info,
          onboardingRequiredProvider.overrideWithValue(false),
        ],
      );
      expect(setup, findsNothing);
      expect(integrations, findsNothing);
      expect(whatsNew, findsOneWidget);
    },
  );

  testWidgets('patch release notes show a compact row on Home', (tester) async {
    const patch = ChangelogVersion(
      version: '9.9.1',
      entries: <ChangelogEntry>[
        ChangelogEntry('Fixed one thing', type: ChangelogEntryType.fix),
        ChangelogEntry('Fixed another thing', type: ChangelogEntryType.fix),
        ChangelogEntry('Improved a third thing'),
      ],
    );
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(390, 844);
    addTearDown(() {
      view.resetPhysicalSize();
      view.resetDevicePixelRatio();
    });

    await _pumpHomeWithAppSettings(
      tester,
      database: database,
      overrides: <Override>[
        changelogToShowProvider.overrideWith(
          (ref) async => const ChangelogDiscovery(current: patch),
        ),
      ],
    );

    expect(find.text('Updated to Navis 9.9.1'), findsOneWidget);
    expect(find.text('3 changes'), findsOneWidget);
    await expectLater(
      find.byType(HomeScreen),
      matchesGoldenFile('goldens/home_changelog_discovery_patch_card.png'),
    );
  });

  testWidgets('release-note discovery stays usable at 200 percent text scale', (
    tester,
  ) async {
    final view = tester.view;
    view.devicePixelRatio = 1;
    view.physicalSize = const Size(390, 844);
    addTearDown(() {
      view.resetPhysicalSize();
      view.resetDevicePixelRatio();
    });

    await _pumpHomeWithAppSettings(
      tester,
      database: database,
      textScaler: const TextScaler.linear(2),
      overrides: <Override>[
        changelogToShowProvider.overrideWith(
          (ref) async => const ChangelogDiscovery(
            current: _majorRelease,
            featured: _majorRelease,
          ),
        ),
      ],
    );

    expect(
      find.byKey(const ValueKey<String>('changelogDiscoveryOpen')),
      findsOneWidget,
    );
    expect(find.byTooltip('Dismiss Update Notes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home cards avoid RenderFlex overflow on constrained layouts', (
    tester,
  ) async {
    final view = tester.view;
    view.devicePixelRatio = 1.0;
    view.physicalSize = const Size(360, 640);
    addTearDown(() {
      view.resetPhysicalSize();
      view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            appSettingsProvider.overrideWithValue(
              const AsyncData(AppSettingsModel.defaults()),
            ),
            ..._emptyShelfOverrides(),
            serverConfigStateProvider.overrideWithValue(
              const AsyncData<ServerConfigModel?>(null),
            ),
            subsonicApiProvider.overrideWithValue(null),
            librarySyncControllerProvider.overrideWith(
              _StaticLibrarySyncController.new,
            ),
            homeLikedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[
                SongsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'song-1',
                  title:
                      'A very long song title that should ellipsize correctly',
                  artistName: 'An artist with a very long display name for overflow testing',
                  coverArt: 'cover-song-1',
                ),
              ]),
            ),
            likedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            homeRecentlyAddedProvider.overrideWithValue(
              const AsyncData(<Album>[
                Album(
                  id: 'album-1',
                  name: 'A very long album title that should not overflow the card',
                  artist: 'An artist with a very long display name for overflow testing',
                  coverArt: 'cover-album-1',
                ),
              ]),
            ),
            homeRecentlyPlayedAlbumsProvider.overrideWithValue(
              const AsyncData(<AlbumsTableData>[
                AlbumsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'album-2',
                  name: 'Another very long album title for recent section',
                  artistName: 'Overflow Tester',
                  coverArt: 'cover-album-2',
                  songsHydrated: false,
                  artists: <ArtistRef>[],
                ),
              ]),
            ),
            homeRandomAlbumsProvider.overrideWithValue(
              const AsyncData(<Album>[
                Album(
                  id: 'album-3',
                  name: 'Random long album title for constrained card layout',
                  artist: 'Overflow Tester',
                  coverArt: 'cover-album-3',
                ),
              ]),
            ),
            homeRandomShowcaseProvider.overrideWith(
              (ref, filters) => const AsyncData(<HomeRandomShowcaseItem>[
                HomeRandomShowcaseAlbum(
                  id: 'album-3',
                  name: 'Random long album title for constrained card layout',
                  artist: 'Overflow Tester',
                  coverArtId: 'cover-album-3',
                  source: HomeRandomShowcaseSource.serverRandom,
                ),
              ]),
            ),
            homeMostPlayedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[
                SongsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'song-2',
                  title: 'A very long most-played song title to stress layout',
                  artistName: 'Overflow Tester',
                  coverArt: 'cover-song-2',
                ),
              ]),
            ),
            likedAlbumsRecentProvider.overrideWithValue(
              const AsyncData(<AlbumsTableData>[
                AlbumsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'album-4',
                  name: 'Liked album title',
                  artistName: 'Favorite Artist',
                  coverArt: 'cover-album-4',
                  songsHydrated: false,
                  artists: <ArtistRef>[],
                ),
              ]),
            ),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) {
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
                disableAnimations: true,
              ),
              child: child!,
            );
          },
          home: const HomeScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    await tester.drag(find.byType(Scrollable).first, const Offset(0, -640));
    await tester.pumpAndSettle();

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('home renders tablet layout without overflow', (tester) async {
    final view = tester.view;
    view.devicePixelRatio = 1.0;
    view.physicalSize = const Size(700, 1000);
    addTearDown(() {
      view.resetPhysicalSize();
      view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            appSettingsProvider.overrideWithValue(
              const AsyncData(AppSettingsModel.defaults()),
            ),
            ..._emptyShelfOverrides(),
            serverConfigStateProvider.overrideWithValue(
              const AsyncData<ServerConfigModel?>(null),
            ),
            subsonicApiProvider.overrideWithValue(null),
            librarySyncControllerProvider.overrideWith(
              _StaticLibrarySyncController.new,
            ),
            homeLikedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            likedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            homeRecentlyAddedProvider.overrideWithValue(
              const AsyncData(<Album>[]),
            ),
            homeRecentlyPlayedAlbumsProvider.overrideWithValue(
              const AsyncData(<AlbumsTableData>[]),
            ),
            homeRandomAlbumsProvider.overrideWithValue(
              const AsyncData(<Album>[]),
            ),
            homeRandomShowcaseProvider.overrideWith(
              (ref, filters) => const AsyncData(<HomeRandomShowcaseItem>[]),
            ),
            homeMostPlayedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            likedAlbumsRecentProvider.overrideWithValue(
              const AsyncData(<AlbumsTableData>[]),
            ),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: const HomeScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'home applies desktop framing only at desktop-wide width boundaries',
    (tester) async {
      const desktopBrandRow = ValueKey<String>('homeDesktopBrandRow');
      setAdaptiveTestViewport(tester, const Size(599, 1000));
      await _pumpHomeWithSyncState(
        tester,
        const LibrarySyncState.idle(),
        database,
      );

      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byKey(desktopBrandRow), findsNothing);
      expect(tester.takeException(), isNull);

      final transitions = <({Size size, bool desktopHeader})>[
        (size: const Size(700, 1000), desktopHeader: false),
        (size: const Size(840, 1000), desktopHeader: false),
        (size: const Size(1200, 1000), desktopHeader: true),
        (size: const Size(900, 420), desktopHeader: false),
      ];

      for (final step in transitions) {
        tester.view.physicalSize = step.size;
        await tester.pumpAndSettle();
        expect(
          find.byKey(desktopBrandRow),
          step.desktopHeader ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      }
    },
  );

  group('Home rhythm and empty sections', () {
    final songs = List<SongsTableData>.generate(
      3,
      (index) => _songRow(
        id: 'rhythm-${index + 1}',
        title: 'Rhythm Song ${index + 1}',
        albumId: 'rhythm-album',
      ),
    );
    final threeSections = <String>[
      HomeSectionIds.likedTracks,
      HomeSectionIds.mostPlayed,
      HomeSectionIds.recentlyPlayedTracks,
    ];

    double gapOf(WidgetTester tester, String id) {
      final padding = tester
          .widget<Padding>(find.byKey(ValueKey<String>('home-gap-$id')))
          .padding
          .resolve(TextDirection.ltr);
      return padding.top;
    }

    testWidgets('empty sections hide whole, no header and no EmptyState', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: const AppSettingsModel.defaults().copyWith(
          homeSectionOrder: threeSections,
          homeSectionsHidden: _hiddenExcept(threeSections),
        ),
      );

      expect(find.byType(NavisSectionHeader), findsNothing);
      expect(find.byType(EmptyState), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('homeMoreShelvesFooter')),
        findsOneWidget,
      );
    });

    testWidgets('a filter that matches nothing hides the section', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: const AppSettingsModel.defaults().copyWith(
          homeSectionOrder: <String>[HomeSectionIds.likedTracks],
          homeSectionsHidden: _hiddenExcept(<String>[
            HomeSectionIds.likedTracks,
          ]),
        ),
        homeLikedSongs: songs,
        likedSongs: songs,
      );
      expect(find.byType(NavisSectionHeader), findsOneWidget);

      await tester.tap(find.byIcon(Icons.download_rounded));
      await tester.pumpAndSettle();

      expect(find.byType(NavisSectionHeader), findsNothing);
      expect(find.byType(EmptyState), findsNothing);
    });

    testWidgets(
      'phone track sections mark permanent downloads like the Library list',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 1400));
        await _pumpHomeWithAppSettings(
          tester,
          database: database,
          appSettings: const AppSettingsModel.defaults().copyWith(
            homeSectionOrder: threeSections,
            homeSectionsHidden: _hiddenExcept(threeSections),
          ),
          homeLikedSongs: songs,
          likedSongs: songs,
          mostPlayedSongs: songs,
          recentlyPlayedSongs: songs,
          overrides: <Override>[
            songDownloadStateProvider.overrideWith(
              (ref, songId) => songId == 'rhythm-1'
                  ? const SongDownloadState(
                      status: SongDownloadStatus.downloaded,
                    )
                  : SongDownloadState.none,
            ),
          ],
        );

        // One downloaded song in each of the three sections: the same glyph
        // the Library list draws, and nothing on the other rows.
        expect(find.byType(SongDownloadStatusGlyph), findsNWidgets(9));
        expect(find.byIcon(Icons.download_for_offline), findsNWidgets(3));
        expect(find.byType(SongDownloadStatusIcon), findsNothing);
      },
    );

    testWidgets('gaps are 32 within a group and 48 across groups', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 1400));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: const AppSettingsModel.defaults().copyWith(
          homeSectionOrder: threeSections,
          homeSectionsHidden: _hiddenExcept(threeSections),
        ),
        homeLikedSongs: songs,
        likedSongs: songs,
        mostPlayedSongs: songs,
        recentlyPlayedSongs: songs,
      );

      // liked_tracks is yours; most_played and recently_played_tracks are
      // lately.
      expect(gapOf(tester, HomeSectionIds.mostPlayed), 48);
      expect(gapOf(tester, HomeSectionIds.recentlyPlayedTracks), 32);
    });

    testWidgets('a hidden section leaves no gap and the next has none extra', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 1400));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: const AppSettingsModel.defaults().copyWith(
          homeSectionOrder: threeSections,
          homeSectionsHidden: _hiddenExcept(threeSections),
        ),
        mostPlayedSongs: songs,
        recentlyPlayedSongs: songs,
      );

      // Liked Tracks is empty, so most_played is the first shown section.
      expect(
        find.byKey(const ValueKey<String>('home-gap-liked_tracks')),
        findsNothing,
      );
      expect(gapOf(tester, HomeSectionIds.mostPlayed), lessThan(32));
      expect(gapOf(tester, HomeSectionIds.recentlyPlayedTracks), 32);
    });

    testWidgets('every section title uses the same style', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 1400));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: const AppSettingsModel.defaults().copyWith(
          homeSectionOrder: threeSections,
          homeSectionsHidden: _hiddenExcept(threeSections),
        ),
        homeLikedSongs: songs,
        likedSongs: songs,
        mostPlayedSongs: songs,
        recentlyPlayedSongs: songs,
      );

      final styles = <double?>{
        for (final header in tester.widgetList<NavisSectionHeader>(
          find.byType(NavisSectionHeader),
        ))
          tester
              .widget<Text>(
                find
                    .descendant(
                      of: find.byWidget(header),
                      matching: find.text(header.title),
                    )
                    .first,
              )
              .style
              ?.fontSize,
      };
      expect(find.byType(NavisSectionHeader), findsNWidgets(3));
      expect(styles, hasLength(1));
    });

    testWidgets('phone track rows show duration and a More button', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: const AppSettingsModel.defaults().copyWith(
          homeSectionOrder: <String>[HomeSectionIds.likedTracks],
          homeSectionsHidden: _hiddenExcept(<String>[
            HomeSectionIds.likedTracks,
          ]),
        ),
        homeLikedSongs: songs,
        likedSongs: songs,
        textScaler: const TextScaler.linear(2),
      );

      expect(find.byIcon(Icons.more_vert), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('selected toggles are accent coloured', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await _pumpHomeWithAppSettings(tester, database: database);
      await tester.tap(find.byIcon(Icons.favorite_border_rounded));
      await tester.pumpAndSettle();

      final scheme = Theme.of(tester.element(find.byType(HomeScreen)))
          .colorScheme;
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.favorite_rounded),
            )
            .color,
        scheme.primary,
      );
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.download_rounded),
            )
            .color,
        scheme.onSurfaceVariant,
      );
    });

    Finder phoneRadio() => find.descendant(
      of: find.byKey(const ValueKey<String>('homePhoneHeaderRow')),
      matching: find.widgetWithIcon(IconButton, Icons.radio_rounded),
    );

    testWidgets('phone header is one row with an icon-only Instant Radio', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final semantics = tester.ensureSemantics();
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        SongsTableCompanion.insert(id: 'radio-song', title: 'One'),
      ]);
      try {
        await _pumpHomeWithAppSettings(
          tester,
          database: database,
          overrides: <Override>[
            personalRadioProvider.overrideWith(
              () => _LastFmIssueRadio(RecommendationIssue.none),
            ),
          ],
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byType(OutlinedButton), findsNothing);
        expect(
          find.widgetWithText(FilledButton, 'Instant Radio'),
          findsNothing,
        );
        final radio = phoneRadio();
        expect(radio, findsOneWidget);
        expect(tester.widget<IconButton>(radio).tooltip, 'Instant Radio');
        expect(tester.widget<IconButton>(radio).onPressed, isNotNull);
        final heart = find.widgetWithIcon(
          IconButton,
          Icons.favorite_border_rounded,
        );
        expect(tester.getSize(radio), tester.getSize(heart));
        expect(
          tester.getCenter(radio).dy,
          closeTo(tester.getCenter(heart).dy, 1),
        );
        // Radio first, then the two filters, as the board draws them.
        expect(
          tester.getCenter(radio).dx,
          lessThan(tester.getCenter(heart).dx),
        );
        expect(
          tester.getSemantics(radio),
          isSemantics(
            tooltip: 'Instant Radio',
            isButton: true,
            isEnabled: true,
          ),
        );
        await tester.tap(radio);
        await tester.pump();
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(
          () => (database.delete(
            database.songsTable,
          )..where((song) => song.id.equals('radio-song'))).go(),
        );
      }
    });

    testWidgets('phone Instant Radio is disabled with no radio candidate', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await _pumpHomeWithAppSettings(tester, database: database);

      expect(tester.widget<IconButton>(phoneRadio()).onPressed, isNull);
    });

    testWidgets('phone Instant Radio shows a spinner while starting', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        settle: false,
        overrides: <Override>[
          personalRadioProvider.overrideWith(_BusyRadio.new),
        ],
      );

      final radio = find.descendant(
        of: find.byKey(const ValueKey<String>('homePhoneHeaderRow')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is IconButton && widget.tooltip == 'Starting radio…',
        ),
      );
      expect(radio, findsOneWidget);
      expect(tester.widget<IconButton>(radio).onPressed, isNull);
      expect(
        find.descendant(
          of: radio,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
    });

    for (final scale in <double>[1.3, 2]) {
      testWidgets('phone header fits at text scale $scale', (tester) async {
        setAdaptiveTestViewport(
          tester,
          scale == 2 ? const Size(320, 844) : const Size(390, 844),
        );
        await _pumpHomeWithAppSettings(
          tester,
          database: database,
          textScaler: TextScaler.linear(scale),
        );
        expect(tester.takeException(), isNull);
        expect(phoneRadio(), findsOneWidget);
        expect(
          find.widgetWithText(FilledButton, 'Instant Radio'),
          findsNothing,
        );
      });
    }
  });

  testWidgets('home switches header treatment by adaptive mode', (
    tester,
  ) async {
    const desktopBrandRow = ValueKey<String>('homeDesktopBrandRow');
    const compactWideHeaderRow = ValueKey<String>('homeCompactWideHeaderRow');
    const phoneHeaderRow = ValueKey<String>('homePhoneHeaderRow');
    const mobileActionRow = ValueKey<String>('homeMobileActionRow');

    setAdaptiveTestViewport(tester, const Size(1000, 420));
    await _pumpHomeWithAppSettings(tester, database: database);

    expect(find.byKey(compactWideHeaderRow), findsOneWidget);
    expect(find.byKey(phoneHeaderRow), findsNothing);
    expect(find.byKey(mobileActionRow), findsNothing);
    expect(find.byKey(desktopBrandRow), findsNothing);

    tester.view.physicalSize = const Size(1200, 900);
    await tester.pumpAndSettle();

    expect(find.byKey(desktopBrandRow), findsOneWidget);
    expect(find.byKey(compactWideHeaderRow), findsNothing);
    expect(find.byKey(phoneHeaderRow), findsNothing);

    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();

    expect(find.byKey(phoneHeaderRow), findsOneWidget);
    expect(find.byKey(mobileActionRow), findsOneWidget);
    expect(find.byKey(compactWideHeaderRow), findsNothing);

    tester.view.physicalSize = const Size(700, 1000);
    await tester.pumpAndSettle();

    expect(find.byKey(phoneHeaderRow), findsOneWidget);
    expect(find.byKey(mobileActionRow), findsOneWidget);
    expect(find.byKey(compactWideHeaderRow), findsNothing);
  });

  for (final entry in <RecommendationIssue, String?>{
    RecommendationIssue.invalidKey:
        'Last.fm rejected the API key. Update it in Settings and retry.',
    RecommendationIssue.rateLimited: null,
  }.entries) {
    testWidgets(
      'radio that started without Last.fm: ${entry.key.name} notice',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(1000, 420));
        // The shared database (a second NavisDatabase trips drift's warning).
        // Cleanup runs in `finally`, so a failed expectation still dismisses
        // the notice timer, unmounts Home and removes the radio candidate
        // before the next test instead of hanging the suite.
        await database.libraryDao.upsertSongs(<SongsTableCompanion>[
          SongsTableCompanion.insert(id: 'radio-song', title: 'One'),
        ]);
        final notices = AppNoticeController();
        try {
          await _pumpHomeWithAppSettings(
            tester,
            database: database,
            notices: notices,
            overrides: <Override>[
              personalRadioProvider.overrideWith(
                () => _LastFmIssueRadio(entry.key),
              ),
            ],
          );
          await tester.pump(const Duration(milliseconds: 200));

          await tester.tap(find.byIcon(Icons.radio_rounded));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));

          expect(notices.notice?.message, entry.value);
          expect(
            notices.notice?.level,
            entry.value == null ? null : AppNoticeLevel.error,
          );
          // Only a rejected key has a place to act on it.
          expect(
            notices.notice?.actionLabel,
            entry.value == null ? null : 'Open Integrations',
          );
          expect(notices.notice?.onAction != null, entry.value != null);
        } finally {
          notices.dispose();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          await tester.runAsync(
            () => (database.delete(
              database.songsTable,
            )..where((song) => song.id.equals('radio-song'))).go(),
          );
        }
      },
    );
  }

  testWidgets('compact-wide home actions toggle filters and disable radio', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(1000, 420));
    await _pumpHomeWithAppSettings(tester, database: database);

    expect(
      find.byKey(const ValueKey<String>('homeCompactWideActionRow')),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
    expect(find.byIcon(Icons.download_rounded), findsOneWidget);

    final radioButton = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.radio_rounded),
    );
    expect(radioButton.onPressed, isNull);

    await tester.tap(find.byIcon(Icons.favorite_border_rounded));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.download_rounded));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.download_done_rounded), findsOneWidget);
  });

  testWidgets(
    'compact-wide song sections use two columns only above the width threshold',
    (tester) async {
      final songs = List<SongsTableData>.generate(
        6,
        (index) => _songRow(
          id: 'liked-${index + 1}',
          title: 'Liked Song ${index + 1}',
          albumId: 'liked-album',
        ),
      );
      final settings = const AppSettingsModel.defaults().copyWith(
        homeSectionOrder: <String>[HomeSectionIds.likedTracks],
        homeSectionsHidden: _hiddenExcept(<String>[HomeSectionIds.likedTracks]),
      );

      setAdaptiveTestViewport(tester, const Size(1000, 420));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: settings,
        homeLikedSongs: songs,
        likedSongs: songs,
      );

      expect(
        find.byKey(const ValueKey<String>('homeSongListTwoColumnGrid')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('homeSongListSingleColumn')),
        findsNothing,
      );

      tester.view.physicalSize = const Size(840, 420);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('homeSongListTwoColumnGrid')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('homeSongListSingleColumn')),
        findsOneWidget,
      );
    },
  );

  group('phone Home song lists run edge to edge like Library (FP1-H6)', () {
    final songs = List<SongsTableData>.generate(
      4,
      (index) => _songRow(
        id: 'phone-${index + 1}',
        title: 'Phone Song ${index + 1}',
        albumId: 'phone-album',
      ),
    );
    final likedOnly = const AppSettingsModel.defaults().copyWith(
      homeSectionOrder: <String>[HomeSectionIds.likedTracks],
      homeSectionsHidden: _hiddenExcept(<String>[HomeSectionIds.likedTracks]),
    );

    Future<void> pump(
      WidgetTester tester,
      Size size, {
      AppSettingsModel? settings,
      Widget Function(BuildContext, Widget)? wrapHome,
    }) async {
      setAdaptiveTestViewport(tester, size);
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: settings ?? likedOnly,
        homeLikedSongs: songs,
        likedSongs: songs,
        wrapHome: wrapHome,
      );
    }

    Rect firstRow(WidgetTester tester) =>
        tester.getRect(find.byType(AdaptiveTrackRow).first);

    testWidgets('390 phone: row and highlight span the window, 72 tall', (
      tester,
    ) async {
      await pump(tester, const Size(390, 844));

      final row = firstRow(tester);
      expect(row.left, 0);
      expect(row.right, 390);
      // Library's Liked rows are 72 tall with the title at 72.
      expect(row.height, 72);
      expect(tester.getTopLeft(find.text('Phone Song 1')).dx, 72);
      final highlight = tester.getRect(
        find
            .descendant(
              of: find.byType(AdaptiveTrackRow).first,
              matching: find.byType(Material),
            )
            .first,
      );
      expect(highlight.left, 0);
      expect(highlight.right, 390);
      final material = tester.widget<Material>(
        find
            .descendant(
              of: find.byType(AdaptiveTrackRow).first,
              matching: find.byType(Material),
            )
            .first,
      );
      expect(material.borderRadius, BorderRadius.zero);
      expect(tester.takeException(), isNull);
    });

    testWidgets('compact density keeps the row flush', (tester) async {
      await pump(
        tester,
        const Size(390, 844),
        settings: likedOnly.copyWith(homeDensity: NavisDensity.compact),
        wrapHome: (context, home) =>
            NavisDensityScope(density: NavisDensity.compact, child: home),
      );

      final row = firstRow(tester);
      expect(row.left, 0);
      expect(row.right, 390);
      // Cover 40 + padding 12 + gap 12.
      expect(tester.getTopLeft(find.text('Phone Song 1')).dx, 64);
      expect(tester.takeException(), isNull);
    });

    testWidgets('RTL phone: row spans the window on both sides', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(390, 844),
        wrapHome: (context, home) =>
            Directionality(textDirection: TextDirection.rtl, child: home),
      );

      final row = firstRow(tester);
      expect(row.left, 0);
      expect(row.right, 390);
    });

    testWidgets('tablet and wide Home keep their inset one-line rows', (
      tester,
    ) async {
      // Window size: row left..right as they were before the phone fix.
      final expected = <(Size, double, double)>[
        (const Size(1280, 900), 28, 1252),
        (const Size(700, 1000), 28, 672),
        (const Size(834, 1194), 16, 413),
      ];
      for (final (size, left, right) in expected) {
        await pump(tester, size);
        final row = firstRow(tester);
        expect((row.left, row.right), (left, right), reason: '$size');
        expect(row.height, 64, reason: '$size');
      }
    });

    testWidgets('844x390 compact-wide landscape keeps its inset rows', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(844, 390));
      final padding = FakeViewPadding(left: 47);
      tester.view.padding = padding;
      tester.view.viewPadding = padding;
      addTearDown(() {
        tester.view.resetPadding();
        tester.view.resetViewPadding();
      });
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: likedOnly,
        homeLikedSongs: songs,
        likedSongs: songs,
      );

      final row = firstRow(tester);
      // Out of scope: the inset and one-line rows stay as they were.
      expect(row.left, 16);
      expect(row.height, 64);
    });
  });

  group('wide Home on tablet panes (P2.2)', () {
    const compactHeader = ValueKey<String>('homeCompactWideHeaderRow');
    const centeredHeader = ValueKey<String>('homePhoneHeaderRow');
    const desktopBrandRow = ValueKey<String>('homeDesktopBrandRow');
    const twoColumns = ValueKey<String>('homeSongListTwoColumnGrid');
    const oneColumn = ValueKey<String>('homeSongListSingleColumn');

    final songs = List<SongsTableData>.generate(
      6,
      (index) => _songRow(
        id: 'wide-${index + 1}',
        title: 'Wide Song ${index + 1}',
        albumId: 'wide-album',
      ),
    );
    final songSettings = const AppSettingsModel.defaults().copyWith(
      homeSectionOrder: <String>[HomeSectionIds.likedTracks],
      homeSectionsHidden: _hiddenExcept(<String>[HomeSectionIds.likedTracks]),
    );

    // A pane of [width] beside the window edge, as the rail leaves it.
    Widget Function(BuildContext, Widget) pane(
      double width, {
      bool desktop = false,
      TextDirection direction = TextDirection.ltr,
    }) =>
        (context, home) => AdaptiveContextScope(
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: desktop,
            viewportSize: MediaQuery.sizeOf(context),
            safePadding: EdgeInsets.zero,
          ),
          child: Directionality(
            textDirection: direction,
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: SizedBox(width: width, child: home),
            ),
          ),
        );

    Finder cardedHeaders() => find.descendant(
      of: find.byType(Card),
      matching: find.byType(NavisSectionHeader),
    );

    testWidgets('762 wide pane: compact header, flat sections, two columns', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(762, 1376));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: songSettings,
        homeLikedSongs: songs,
        likedSongs: songs,
      );

      expect(find.byKey(compactHeader), findsOneWidget);
      expect(find.byKey(centeredHeader), findsNothing);
      expect(find.byKey(desktopBrandRow), findsNothing);
      expect(
        tester.getTopLeft(find.byType(NavisSectionHeader).first).dy,
        lessThan(520),
      );
      expect(cardedHeaders(), findsNothing);
      // Empty sections hide instead of showing a message.
      expect(find.byType(EmptyState), findsNothing);
      expect(tester.takeException(), isNull);

      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: songSettings,
        homeLikedSongs: songs,
        likedSongs: songs,
      );
      expect(find.byKey(twoColumns), findsOneWidget);
      expect(find.byKey(oneColumn), findsNothing);
    });

    testWidgets('762 wide rail pane inside a 1032 window', (tester) async {
      setAdaptiveTestViewport(tester, const Size(1032, 1376));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: songSettings,
        homeLikedSongs: songs,
        likedSongs: songs,
        wrapHome: pane(762),
      );

      expect(find.byKey(compactHeader), findsOneWidget);
      expect(find.byKey(centeredHeader), findsNothing);
      expect(
        tester.getTopLeft(find.byType(NavisSectionHeader).first).dy,
        lessThan(520),
      );
      expect(cardedHeaders(), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('834 wide bottom-nav tablet gets the same wide header', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(834, 1194));
      await _pumpHomeWithAppSettings(tester, database: database);

      expect(find.byKey(compactHeader), findsOneWidget);
      expect(find.byKey(centeredHeader), findsNothing);
      expect(cardedHeaders(), findsNothing);
    });

    testWidgets('700 wide pane keeps the phone-like tablet Home', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(700, 1000));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: songSettings,
        homeLikedSongs: songs,
        likedSongs: songs,
      );

      expect(find.byKey(centeredHeader), findsOneWidget);
      expect(find.byKey(compactHeader), findsNothing);
      expect(cardedHeaders(), findsWidgets);
      expect(find.byKey(twoColumns), findsNothing);
      expect(find.byKey(oneColumn), findsOneWidget);
    });

    testWidgets('a 700 wide pane in a wide window is unchanged', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(1032, 1376));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: songSettings,
        homeLikedSongs: songs,
        likedSongs: songs,
        wrapHome: pane(700),
      );

      expect(find.byKey(centeredHeader), findsOneWidget);
      expect(find.byKey(compactHeader), findsNothing);
      expect(cardedHeaders(), findsWidgets);
    });

    testWidgets('phone portrait and phone landscape are unchanged', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await _pumpHomeWithAppSettings(tester, database: database);
      expect(find.byKey(centeredHeader), findsOneWidget);
      expect(find.byKey(compactHeader), findsNothing);

      tester.view.physicalSize = const Size(1000, 420);
      await tester.pumpAndSettle();
      expect(find.byKey(compactHeader), findsOneWidget);
      expect(find.byKey(centeredHeader), findsNothing);
      expect(cardedHeaders(), findsNothing);
    });

    testWidgets('desktop shell at a 760 pane keeps its brand row', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(1200, 900));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: songSettings,
        homeLikedSongs: songs,
        likedSongs: songs,
        wrapHome: pane(760, desktop: true),
      );

      expect(find.byKey(desktopBrandRow), findsOneWidget);
      expect(find.byKey(compactHeader), findsNothing);
      expect(find.byKey(centeredHeader), findsNothing);
      expect(find.byKey(twoColumns), findsNothing);
    });

    testWidgets('a phone-sized standard-rail window keeps the narrow Home', (
      tester,
    ) async {
      // Shortest side 520 < 600: a phone form factor, even on the rail.
      setAdaptiveTestViewport(tester, const Size(900, 520));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        wrapHome: pane(900),
      );
      expect(find.byKey(compactHeader), findsNothing);
    });

    testWidgets('the gate switches at a 720 pane, scaled by text size', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(1032, 1376));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        wrapHome: pane(719),
      );
      expect(find.byKey(compactHeader), findsNothing);

      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        wrapHome: pane(720),
      );
      expect(find.byKey(compactHeader), findsOneWidget);

      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        textScaler: const TextScaler.linear(2),
        wrapHome: pane(1000),
      );
      expect(find.byKey(compactHeader), findsNothing);
    });

    testWidgets('RTL pane and 200 % text keep the wide header intact', (
      tester,
    ) async {
      // The gate divides the pane by the text scale, like album detail.
      setAdaptiveTestViewport(tester, const Size(1500, 1000));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        textScaler: const TextScaler.linear(2),
        wrapHome: pane(1500, direction: TextDirection.rtl),
      );

      expect(find.byKey(compactHeader), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(compactHeader),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Text &&
                widget.maxLines == 1 &&
                widget.overflow == TextOverflow.ellipsis,
          ),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  _testWidgetsWithCleanup(
    'desktop Home song rows use actions instead of navigation arrows',
    (tester) async {
      final settings = const AppSettingsModel.defaults().copyWith(
        homeSectionOrder: <String>[HomeSectionIds.likedTracks],
        homeSectionsHidden: _hiddenExcept(<String>[HomeSectionIds.likedTracks]),
      );
      final song = _songRow(
        id: 'desktop-home-song',
        title: 'Desktop Home Song',
        albumId: 'desktop-home-album',
      );
      setAdaptiveTestViewport(tester, const Size(1200, 900));
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: settings,
        homeLikedSongs: <SongsTableData>[song],
        likedSongs: <SongsTableData>[song],
        overrides: <Override>[
          songStarredProvider.overrideWith(
            (ref, songId) => Stream.value(false),
          ),
        ],
      );

      expect(
        find.byKey(const ValueKey<String>('home-song-heart-desktop-home-song')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('home-song-menu-desktop-home-song')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.chevron_right), findsNothing);
    },
  );

  for (final downloadedOnly in <bool>[false, true]) {
    testWidgets('first liked track tap queues every liked song'
        '${downloadedOnly ? ' with downloaded only on' : ''}', (tester) async {
      final liked = <SongsTableData>[
        _songRow(id: 'liked-1', title: 'First song', albumId: 'other'),
        _songRow(id: 'liked-2', title: 'Second song', albumId: 'other'),
        _songRow(id: 'liked-3', title: 'Third song', albumId: 'other'),
      ];
      final settings = const AppSettingsModel.defaults().copyWith(
        homeSectionOrder: <String>[HomeSectionIds.likedTracks],
        homeSectionsHidden: _hiddenExcept(<String>[HomeSectionIds.likedTracks]),
      );

      final likedStream = StreamController<List<SongsTableData>>();
      // Not awaited: close() never completes if nothing listened.
      addTearDown(() => unawaited(likedStream.close()));

      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        appSettings: settings,
        homeLikedSongs: liked.sublist(0, 2),
        // Nothing loaded yet: the liked songs arrive after the tap.
        likedSongsOverride: likedSongsProvider.overrideWith(
          (ref) => likedStream.stream,
        ),
        homeDownloadedLikedSongs: liked.sublist(0, 2),
        downloadedSongIds: <String>{'liked-1', 'liked-2'},
        overrides: <Override>[
          albumQueueEnabledProvider.overrideWithValue(true),
          likedQueueEnabledProvider.overrideWithValue(true),
          queueProvider.overrideWith(_QueueSpyController.new),
          if (downloadedOnly) ...<Override>[
            downloadedOnlyFilterProvider.overrideWith(_DownloadedOnlyOn.new),
          ],
        ],
      );

      await tester.tap(find.text('Second song'));
      likedStream.add(liked);
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen, skipOffstage: false)),
      );
      final queueSpy =
          container.read(queueProvider.notifier) as _QueueSpyController;
      expect(queueSpy.lastReplaceIds, <String>[
        'liked-1',
        'liked-2',
        if (!downloadedOnly) 'liked-3',
      ]);
      expect(queueSpy.lastStartIndex, 1);
      expect(queueSpy.lastAutoPlay, isTrue);
    });
  }

  testWidgets('a tapped song gone from the arrived liked list still plays', (
    tester,
  ) async {
    final liked = <SongsTableData>[
      _songRow(id: 'liked-1', title: 'First song', albumId: 'a'),
      _songRow(id: 'liked-2', title: 'Second song', albumId: 'a'),
    ];
    final settings = const AppSettingsModel.defaults().copyWith(
      homeSectionOrder: <String>[HomeSectionIds.likedTracks],
      homeSectionsHidden: _hiddenExcept(<String>[HomeSectionIds.likedTracks]),
    );
    final likedStream = StreamController<List<SongsTableData>>();
    // Not awaited: close() never completes if nothing listened.
    addTearDown(() => unawaited(likedStream.close()));
    await _pumpHomeWithAppSettings(
      tester,
      database: database,
      appSettings: settings,
      homeLikedSongs: liked,
      likedSongsOverride: likedSongsProvider.overrideWith(
        (ref) => likedStream.stream,
      ),
      overrides: <Override>[
        albumQueueEnabledProvider.overrideWithValue(true),
        likedQueueEnabledProvider.overrideWithValue(true),
        queueProvider.overrideWith(_QueueSpyController.new),
      ],
    );

    await tester.tap(find.text('Second song'));
    likedStream.add(<SongsTableData>[
      liked.first,
      _songRow(id: 'liked-3', title: 'Third song', albumId: 'a'),
    ]);
    await tester.pumpAndSettle();

    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen, skipOffstage: false)),
    );
    final queueSpy =
        container.read(queueProvider.notifier) as _QueueSpyController;
    expect(queueSpy.lastReplaceIds, <String>['liked-2']);
    expect(queueSpy.lastAutoPlay, isTrue);
  });

  testWidgets('liked track tap leaves out the songs of a liked album', (
    tester,
  ) async {
    final seeded = createTestDatabase();
    addTearDown(seeded.close);
    await seedLikedSongsAndLikedAlbum(seeded);
    final settings = const AppSettingsModel.defaults().copyWith(
      homeSectionOrder: <String>[HomeSectionIds.likedTracks],
      homeSectionsHidden: _hiddenExcept(<String>[HomeSectionIds.likedTracks]),
    );
    await _pumpHomeWithAppSettings(
      tester,
      database: seeded,
      appSettings: settings,
      likedSongsFromDatabase: true,
      overrides: <Override>[
        albumQueueEnabledProvider.overrideWithValue(true),
        likedQueueEnabledProvider.overrideWithValue(true),
        queueProvider.overrideWith(_QueueSpyController.new),
      ],
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen, skipOffstage: false)),
    );
    // Loaded before the tap: this test is not about the cold load.
    container.listen(likedSongsProvider, (_, _) {});
    await tester.pumpAndSettle();

    await tester.tap(find.text('Second liked'));
    await tester.pumpAndSettle();

    final queueSpy =
        container.read(queueProvider.notifier) as _QueueSpyController;
    expect(queueSpy.lastReplaceIds, <String>['liked-1', 'liked-2']);
    expect(queueSpy.lastStartIndex, 1);
  });

  for (final (name, albumQueue, likedQueue) in <(String, bool, bool)>[
    ('Album Queue', false, true),
    ('Liked Queue', true, false),
  ]) {
    testWidgets(
      'liked track tap with $name off plays at once, before the list loads',
      (tester) async {
        final song = _songRow(id: 'liked-1', title: 'Only song', albumId: 'a');
        final likedStream = StreamController<List<SongsTableData>>();
        addTearDown(() => unawaited(likedStream.close()));
        final settings = const AppSettingsModel.defaults().copyWith(
          homeSectionOrder: <String>[HomeSectionIds.likedTracks],
          homeSectionsHidden: _hiddenExcept(<String>[
            HomeSectionIds.likedTracks,
          ]),
        );
        await _pumpHomeWithAppSettings(
          tester,
          database: database,
          appSettings: settings,
          homeLikedSongs: <SongsTableData>[song],
          likedSongsOverride: likedSongsProvider.overrideWith(
            (ref) => likedStream.stream,
          ),
          overrides: <Override>[
            albumQueueEnabledProvider.overrideWithValue(albumQueue),
            likedQueueEnabledProvider.overrideWithValue(likedQueue),
            queueProvider.overrideWith(_QueueSpyController.new),
          ],
        );

        await tester.tap(find.text('Only song'));
        await tester.pump();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(HomeScreen, skipOffstage: false)),
        );
        final queueSpy =
            container.read(queueProvider.notifier) as _QueueSpyController;
        expect(queueSpy.lastReplaceIds, <String>['liked-1']);
      },
    );
  }

  testWidgets('a newer pick beats a liked track tap still loading the list', (
    tester,
  ) async {
    final songs = <SongsTableData>[
      _songRow(id: 'liked-1', title: 'First song', albumId: 'a'),
      _songRow(id: 'liked-2', title: 'Second song', albumId: 'a'),
    ];
    final likedStream = StreamController<List<SongsTableData>>();
    addTearDown(() => unawaited(likedStream.close()));
    final settings = const AppSettingsModel.defaults().copyWith(
      homeSectionOrder: <String>[HomeSectionIds.likedTracks],
      homeSectionsHidden: _hiddenExcept(<String>[HomeSectionIds.likedTracks]),
    );
    await _pumpHomeWithAppSettings(
      tester,
      database: database,
      appSettings: settings,
      homeLikedSongs: songs,
      likedSongsOverride: likedSongsProvider.overrideWith(
        (ref) => likedStream.stream,
      ),
      overrides: <Override>[
        albumQueueEnabledProvider.overrideWithValue(true),
        likedQueueEnabledProvider.overrideWithValue(true),
        queueProvider.overrideWith(_QueueSpyController.new),
      ],
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen, skipOffstage: false)),
    );
    final queueSpy =
        container.read(queueProvider.notifier) as _QueueSpyController;

    await tester.tap(find.text('Second song'));
    // What any later play action does first.
    queueSpy.reserveSelection();
    likedStream.add(songs);
    await tester.pumpAndSettle();

    expect(queueSpy.lastReplaceIds, isNull);
  });

  group('Home random album under Flat text over artwork (#1880)', () {
    const longName =
        'A Very Long Album Title That Cannot Possibly Fit On One Line Of Any '
        'Phone Or Desktop Window At All';
    const longArtist =
        'An Equally Long Artist Name With Many Featured Guests And An '
        'Orchestra And A Choir';
    final pager = find.byKey(
      const ValueKey<String>('home-random-desktop-pager'),
    );
    final pages = find.byKey(
      const ValueKey<String>('home-random-desktop-pageview'),
    );
    Finder within(Finder matching) =>
        find.descendant(of: pages, matching: matching);

    ThemeData flatTheme({bool artworkText = true}) => buildDarkTheme(
      Colors.teal,
      flat: true,
      flatAreas: FlatAreas(artworkText: artworkText),
    );

    Future<void> pump(
      WidgetTester tester,
      double width, {
      ThemeData? theme,
      double textScale = 1,
      String? artist = longArtist,
      bool loading = false,
      bool desktop = true,
      int albums = 1,
    }) async {
      await tester.pumpWidget(const SizedBox.shrink());
      setAdaptiveTestViewport(tester, Size(width, 1000));
      await _pumpRandomSectionHome(
        tester,
        database: database,
        forceDesktop: desktop,
        nativeTouch: !desktop,
        baseTheme: theme,
        textScale: textScale,
        loadingShowcase: loading,
        settle: !loading,
        overrides: <Override>[
          coverArtCacheManagerProvider.overrideWithValue(_EmptyCacheManager()),
        ],
        randomAlbums: <HomeRandomShowcaseItem>[
          HomeRandomShowcaseAlbum(
            id: 'long',
            name: longName,
            artist: artist,
            coverArtId: 'cover-long',
            year: 2023,
            songCount: 12,
            source: HomeRandomShowcaseSource.serverRandom,
          ),
          if (albums > 1)
            const HomeRandomShowcaseAlbum(
              id: 'second',
              name: 'Second',
              source: HomeRandomShowcaseSource.serverRandom,
            ),
        ],
      );
    }

    // Card page (390, 600) and cover beside the track list (900, 1600).
    for (final width in const <double>[390, 600, 900, 1600]) {
      for (final textScale in const <double>[1, 2]) {
        testWidgets('the cover is clear and the text is below it at $width, '
            'text scale $textScale', (tester) async {
          Size cover() => tester.getSize(within(find.byType(CoverArtImage)));
          final scrim = within(find.byType(ArtworkScrim));

          await pump(tester, width, textScale: textScale);
          final offHeight = tester.getSize(pager).height;
          expect(scrim, findsOneWidget);
          await pump(
            tester,
            width,
            textScale: textScale,
            theme: flatTheme(artworkText: false),
          );
          expect(scrim, findsOneWidget);
          expect(tester.getSize(pager).height, offHeight);
          // Flat surfaces are on here too, as in the last case below.
          final offCover = cover();

          await pump(tester, width, textScale: textScale, theme: flatTheme());
          expect(tester.takeException(), isNull);
          expect(scrim, findsNothing);
          final coverRect = tester.getRect(within(find.byType(CoverArtImage)));
          for (final value in <String>[
            longName,
            longArtist,
            '2023 • 12 songs',
          ]) {
            final text = within(find.text(value));
            expect(
              tester.getRect(text).top,
              greaterThanOrEqualTo(coverRect.bottom),
            );
            expect(tester.widget<Text>(text).style!.shadows, isNull);
            expect(tester.widget<Text>(text).style!.color, isNot(Colors.white));
          }
          // The pager grows by the caption; the cover keeps its height.
          expect(tester.getSize(pager).height, greaterThan(offHeight));
          expect(coverRect.height, closeTo(offCover.height, 0.5));
          if (width >= 900) {
            expect(coverRect.width, closeTo(offCover.width, 0.5));
          }
        });
      }
    }

    // Phones and tablets already write under the cover: the option changes
    // nothing there.
    for (final width in const <double>[390, 900]) {
      testWidgets(
        'the touch carousel at $width already keeps the cover clear',
        (tester) async {
          final carousel = find.byKey(
            const ValueKey<String>('home-random-hero-carousel'),
          );
          Rect cover() => tester.getRect(
            find
                .descendant(of: carousel, matching: find.byType(CoverArtImage))
                .first,
          );
          await pump(
            tester,
            width,
            desktop: false,
            theme: flatTheme(artworkText: false),
          );
          final off = cover();
          await pump(tester, width, desktop: false, theme: flatTheme());
          expect(cover(), off);
          expect(
            find.descendant(of: carousel, matching: find.byType(ArtworkScrim)),
            findsNothing,
          );
        },
      );
    }

    for (final textScale in const <double>[1, 2]) {
      testWidgets('the card page arrow stays level with the cover, text scale '
          '$textScale', (tester) async {
        await pump(
          tester,
          390,
          theme: flatTheme(),
          textScale: textScale,
          albums: 2,
        );
        expect(tester.takeException(), isNull);
        expect(
          tester
              .getCenter(
                find.descendant(
                  of: pager,
                  matching: find.byIcon(Icons.chevron_right_rounded),
                ),
              )
              .dy,
          closeTo(
            tester.getCenter(within(find.byType(CoverArtImage)).first).dy,
            0.5,
          ),
        );
      });
    }

    testWidgets('an album without an artist keeps the same height', (
      tester,
    ) async {
      await pump(tester, 390, theme: flatTheme());
      final height = tester.getSize(pager).height;
      await pump(tester, 390, theme: flatTheme(), artist: null);
      expect(tester.getSize(pager).height, height);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the caption opens no new jump after loading', (tester) async {
      // The loading block and the loaded pager already differ with Flat off;
      // Flat adds the same to both.
      for (final width in const <double>[390, 1600]) {
        for (final textScale in const <double>[1, 2]) {
          Future<(double, double)> heights(ThemeData? theme) async {
            await pump(
              tester,
              width,
              theme: theme,
              textScale: textScale,
              loading: true,
            );
            final loading = tester
                .getSize(find.byType(ShimmerPlaceholder).first)
                .height;
            await pump(tester, width, theme: theme, textScale: textScale);
            return (loading, tester.getSize(pager).height);
          }

          final off = await heights(flatTheme(artworkText: false));
          final flat = await heights(flatTheme());
          expect(flat.$1 - off.$1, closeTo(flat.$2 - off.$2, 0.5));
          expect(flat.$1, greaterThan(off.$1));
        }
      }
    });
  });

  testWidgets('Random Albums section renders its title and albums', (
    tester,
  ) async {
    final settings = const AppSettingsModel.defaults().copyWith(
      homeSectionOrder: <String>[HomeSectionIds.randomAlbumList],
      homeSectionsHidden: _hiddenExcept(<String>[
        HomeSectionIds.randomAlbumList,
      ]),
    );
    await _pumpHomeWithAppSettings(
      tester,
      database: database,
      appSettings: settings,
      overrides: <Override>[
        homeRandomAlbumListProvider.overrideWithValue(
          const AsyncData(<Album>[Album(id: 'r1', name: 'Rolled Album')]),
        ),
      ],
    );

    expect(find.text('Random Albums'), findsOneWidget);
    expect(find.text('Rolled Album'), findsOneWidget);
  });

  for (final albumQueue in <bool>[true, false]) {
    for (final sectionId in <String>[
      HomeSectionIds.mostPlayed,
      HomeSectionIds.recentlyPlayedTracks,
    ]) {
      testWidgets(
        '$sectionId row tap ${albumQueue ? 'queues the list from it' : 'plays only it'} '
        'with Album Queue ${albumQueue ? 'on' : 'off'}',
        (tester) async {
          final songs = <SongsTableData>[
            _songRow(id: 'row-1', title: 'Row one', albumId: 'rows'),
            _songRow(id: 'row-2', title: 'Row two', albumId: 'rows'),
            _songRow(id: 'row-3', title: 'Row three', albumId: 'rows'),
          ];
          final settings = const AppSettingsModel.defaults().copyWith(
            homeSectionOrder: <String>[sectionId],
            homeSectionsHidden: _hiddenExcept(<String>[sectionId]),
          );

          await _pumpHomeWithAppSettings(
            tester,
            database: database,
            appSettings: settings,
            mostPlayedSongs: songs,
            recentlyPlayedSongs: songs,
            overrides: <Override>[
              albumQueueEnabledProvider.overrideWithValue(albumQueue),
              queueProvider.overrideWith(QueueReplaceSpy.new),
            ],
          );

          await tester.tap(find.text('Row two'));
          await tester.pumpAndSettle();

          final queueSpy = ProviderScope.containerOf(
            tester.element(find.byType(HomeScreen, skipOffstage: false)),
          ).read(queueProvider.notifier) as QueueReplaceSpy;
          expect(
            queueSpy.lastReplaceIds,
            albumQueue
                ? <String>['row-1', 'row-2', 'row-3']
                : <String>['row-2'],
          );
          expect(queueSpy.lastStartIndex, albumQueue ? 1 : 0);
        },
      );
    }
  }

  testWidgets(
    'default home shows default-on sections and keeps optional sections hidden',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            database,
            overrides: [
              appSettingsProvider.overrideWithValue(
                const AsyncData(AppSettingsModel.defaults()),
              ),
              ..._emptyShelfOverrides(),
              serverConfigStateProvider.overrideWithValue(
                const AsyncData<ServerConfigModel?>(null),
              ),
              subsonicApiProvider.overrideWithValue(null),
              librarySyncControllerProvider.overrideWith(
                _StaticLibrarySyncController.new,
              ),
              homeLikedSongsProvider.overrideWithValue(
                const AsyncData(<SongsTableData>[]),
              ),
              likedSongsProvider.overrideWithValue(
                const AsyncData(<SongsTableData>[]),
              ),
              homeRecentlyAddedProvider.overrideWithValue(
                const AsyncData(<Album>[]),
              ),
              homeRecentlyPlayedAlbumsProvider.overrideWithValue(
                const AsyncData(<AlbumsTableData>[]),
              ),
              homeRandomAlbumsProvider.overrideWithValue(
                const AsyncData(<Album>[]),
              ),
              homeRandomShowcaseProvider.overrideWith(
                (ref, filters) => const AsyncData(<HomeRandomShowcaseItem>[]),
              ),
              homeMostPlayedSongsProvider.overrideWithValue(
                const AsyncData(<SongsTableData>[]),
              ),
              likedAlbumsRecentProvider.overrideWithValue(
                const AsyncData(<AlbumsTableData>[
                  AlbumsTableData(
                    isProvisional: false,
                    isExternal: false,
                    id: 'default-liked-album',
                    name: 'Liked album',
                    artistName: 'Favorite Artist',
                    songsHydrated: false,
                    artists: <ArtistRef>[],
                  ),
                ]),
              ),
            ],
          ),
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const HomeScreen(),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Quick Actions are now always-visible icon toggles + Instant Radio button
      // below the logo, not a section.
      expect(find.text('Quick actions'), findsNothing);
      expect(find.byType(FilterChip), findsNothing);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
      // Plain toggles: unselected is onSurfaceVariant, never a tonal chip.
      final scheme = Theme.of(tester.element(find.byType(HomeScreen)))
          .colorScheme;
      final liked = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.favorite_border_rounded),
      );
      expect(liked.color, scheme.onSurfaceVariant);
      expect(liked.style, isNull);
      await tester.scrollUntilVisible(
        find.text('Recently Liked Albums'),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Recently Liked Albums'), findsOneWidget);
      expect(find.text('Recently Played Tracks'), findsNothing);
    },
  );

  testWidgets(
    'random hero carousel auto-advances instantly with reduced motion',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1.0;
      view.physicalSize = const Size(390, 844);
      addTearDown(() {
        view.resetPhysicalSize();
        view.resetDevicePixelRatio();
      });

      await _pumpRandomSectionHome(
        tester,
        database: database,
        nativeTouch: true,
        overrides: [
          homeRecommendationsAutoAdvanceProvider.overrideWithValue(true),
        ],
        randomAlbums: const <HomeRandomShowcaseItem>[
          HomeRandomShowcaseAlbum(
            id: 'reduced-hero-1',
            name: 'Hero One',
            artist: 'Artist One',
            coverArtId: 'cover-reduced-hero-1',
            source: HomeRandomShowcaseSource.serverRandom,
          ),
          HomeRandomShowcaseAlbum(
            id: 'reduced-hero-2',
            name: 'Hero Two',
            artist: 'Artist Two',
            coverArtId: 'cover-reduced-hero-2',
            source: HomeRandomShowcaseSource.serverRandom,
          ),
        ],
      );

      Finder pageKeyFinder() => find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> &&
            key.value.startsWith('home-random-hero-carousel-page-');
      });
      String currentPageKey() {
        final key = tester.widget(pageKeyFinder()).key! as ValueKey<String>;
        return key.value;
      }

      final initialPage = currentPageKey();
      await tester.pump(const Duration(milliseconds: 8100));
      // No animation frames: jumpToPage lands the next page in one pump.
      expect(currentPageKey(), isNot(initialPage));
    },
  );

  testWidgets(
    'random hero carousel auto-advances at the chosen interval with reduced '
    'motion',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1.0;
      view.physicalSize = const Size(390, 844);
      addTearDown(() {
        view.resetPhysicalSize();
        view.resetDevicePixelRatio();
      });

      await _pumpRandomSectionHome(
        tester,
        database: database,
        nativeTouch: true,
        settle: false,
        overrides: [
          homeRecommendationsAutoAdvanceProvider.overrideWithValue(true),
          homeRecommendationsIntervalProvider.overrideWithValue(5),
        ],
        randomAlbums: const <HomeRandomShowcaseItem>[
          HomeRandomShowcaseAlbum(
            id: 'interval-hero-1',
            name: 'Hero One',
            artist: 'Artist One',
            coverArtId: 'cover-interval-hero-1',
            source: HomeRandomShowcaseSource.serverRandom,
          ),
          HomeRandomShowcaseAlbum(
            id: 'interval-hero-2',
            name: 'Hero Two',
            artist: 'Artist Two',
            coverArtId: 'cover-interval-hero-2',
            source: HomeRandomShowcaseSource.serverRandom,
          ),
        ],
      );

      String currentPageKey() {
        final key =
            tester
                    .widget(
                      find.byWidgetPredicate((widget) {
                        final key = widget.key;
                        return key is ValueKey<String> &&
                            key.value.startsWith(
                              'home-random-hero-carousel-page-',
                            );
                      }),
                    )
                    .key!
                as ValueKey<String>;
        return key.value;
      }

      final initialPage = currentPageKey();
      // The setup pump already used 120 ms of the 5 s.
      await tester.pump(const Duration(milliseconds: 4700));
      expect(currentPageKey(), initialPage);
      await tester.pump(const Duration(milliseconds: 600));
      expect(currentPageKey(), isNot(initialPage));
    },
  );

  testWidgets(
    'random hero carousel does not auto-advance when the setting is off',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1.0;
      view.physicalSize = const Size(390, 844);
      addTearDown(() {
        view.resetPhysicalSize();
        view.resetDevicePixelRatio();
      });

      await _pumpRandomSectionHome(
        tester,
        database: database,
        nativeTouch: true,
        overrides: [
          homeRecommendationsAutoAdvanceProvider.overrideWithValue(false),
        ],
        randomAlbums: const <HomeRandomShowcaseItem>[
          HomeRandomShowcaseAlbum(
            id: 'reduced-hero-1',
            name: 'Hero One',
            artist: 'Artist One',
            coverArtId: 'cover-reduced-hero-1',
            source: HomeRandomShowcaseSource.serverRandom,
          ),
          HomeRandomShowcaseAlbum(
            id: 'reduced-hero-2',
            name: 'Hero Two',
            artist: 'Artist Two',
            coverArtId: 'cover-reduced-hero-2',
            source: HomeRandomShowcaseSource.serverRandom,
          ),
        ],
      );

      Finder pageKeyFinder() => find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> &&
            key.value.startsWith('home-random-hero-carousel-page-');
      });
      String currentPageKey() {
        final key = tester.widget(pageKeyFinder()).key! as ValueKey<String>;
        return key.value;
      }

      final initialPage = currentPageKey();
      await tester.pump(const Duration(milliseconds: 8100));
      expect(currentPageKey(), initialPage);
    },
  );

  testWidgets(
    'You Might Like keeps one page controller while the width keeps changing',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1.0;
      view.physicalSize = const Size(390, 844);
      addTearDown(() {
        view.resetPhysicalSize();
        view.resetDevicePixelRatio();
      });

      await _pumpRandomSectionHome(
        tester,
        database: database,
        nativeTouch: true,
        randomAlbums: <HomeRandomShowcaseItem>[
          for (var i = 0; i < 3; i++)
            HomeRandomShowcaseAlbum(
              id: 'resize-$i',
              name: 'Resize $i',
              artist: 'Artist $i',
              coverArtId: 'cover-resize-$i',
              source: HomeRandomShowcaseSource.serverRandom,
            ),
        ],
      );

      final carousel = find.byKey(
        const ValueKey<String>('home-random-hero-carousel'),
      );
      PageController controller() =>
          tester.widget<PageView>(carousel).controller!;
      final initial = controller();

      // A continuous resize, one width per frame, keeps the controller.
      for (var width = 390.0; width <= 560; width += 10) {
        view.physicalSize = Size(width, 844);
        await tester.pump(const Duration(milliseconds: 16));
        expect(identical(controller(), initial), isTrue);
      }

      // Once the width settles, the peek is corrected with a single swap.
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      final settled = controller();
      expect(identical(settled, initial), isFalse);
      await tester.pump(const Duration(milliseconds: 500));
      expect(identical(controller(), settled), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'You Might Like shows square covers with details and Play below',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1.0;
      view.physicalSize = const Size(390, 844);
      addTearDown(() {
        view.resetPhysicalSize();
        view.resetDevicePixelRatio();
      });

      await _pumpRandomSectionHome(
        tester,
        database: database,
        nativeTouch: true,
        overrides: <Override>[
          coverArtCacheManagerProvider.overrideWithValue(_EmptyCacheManager()),
        ],
        randomAlbums: <HomeRandomShowcaseItem>[
          const HomeRandomShowcaseAlbum(
            id: 'flow-1',
            name: 'Flow One',
            artist: 'Artist One',
            coverArtId: 'cover-flow-1',
            year: 2023,
            songCount: 12,
            source: HomeRandomShowcaseSource.likedDiscovery,
          ),
          const HomeRandomShowcaseAlbum(
            id: 'flow-2',
            name: 'Flow Two',
            artist: 'Artist Two',
            coverArtId: 'cover-flow-2',
            source: HomeRandomShowcaseSource.serverRandom,
          ),
        ],
      );

      final carousel = find.byKey(
        const ValueKey<String>('home-random-hero-carousel'),
      );
      expect(
        find.descendant(of: carousel, matching: find.byType(Hero)),
        findsNothing,
      );
      final cover = find
          .descendant(of: carousel, matching: find.byType(CoverArtImage))
          .first;
      final coverSize = tester.getSize(cover);
      expect(coverSize.width, coverSize.height);

      final info = find.byKey(const ValueKey<String>('home-showcase-info'));
      expect(
        find.descendant(of: info, matching: find.text('Flow One')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: info, matching: find.text('Artist One')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: info, matching: find.text('2023 • 12 songs')),
        findsOneWidget,
      );
      expect(find.textContaining('Similar to your likes'), findsNothing);
      final play = find.byKey(const ValueKey<String>('home-showcase-play'));
      expect(play, findsOneWidget);
      expect(tester.widget<IconButton>(play).tooltip, 'Play Flow One');
      await expectLater(
        find.byType(HomeScreen),
        matchesGoldenFile('goldens/home_you_might_like_phone_390.png'),
      );

      await tester.drag(carousel, const Offset(-240, 0));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: info, matching: find.text('Flow Two')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: info, matching: find.text('From your server')),
        findsNothing,
      );
      expect(play, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  group('You Might Like height and Flat look', () {
    const washKey = ValueKey<String>('home-showcase-wash');
    const scripts = <(String, String, String)>[
      ('latin', 'Midnight Drive', 'The Night Owls'),
      ('japanese', '夜に駆ける 〜 真夜中のドライブ', '宇多田ヒカル・米津玄師'),
      (
        'arabic',
        'ليلة في القاهرة الحبيبة والذكريات',
        'أم كلثوم وفرقة الموسيقى',
      ),
    ];

    List<HomeRandomShowcaseItem> albumsFor(String name, String artist) =>
        <HomeRandomShowcaseItem>[
          for (final i in <int>[1, 2])
            HomeRandomShowcaseAlbum(
              id: 'script-$i',
              name: name,
              artist: artist,
              coverArtId: 'cover-script-$i',
              year: 2023,
              songCount: 12,
              source: HomeRandomShowcaseSource.likedDiscovery,
            ),
        ];

    List<Override> overridesFor() => <Override>[
      backgroundCoverColourFieldProvider.overrideWith(
        (ref, id) async =>
            CoverColourField(List<Color>.filled(9, const Color(0xFFD32F2F))),
      ),
      albumProvider.overrideWith(
        (ref, albumId) => Stream.value(
          _albumWithSongs(albumId, 'Album', <SongsTableData>[
            for (var i = 1; i <= 4; i++)
              _songRow(
                id: '$albumId-song-$i',
                title: 'Song $i',
                albumId: albumId,
                discNumber: 1,
                track: i,
              ),
          ]),
        ),
      ),
      songByIdProvider.overrideWith((ref, songId) => Stream.value(null)),
      songStarredProvider.overrideWith((ref, songId) => Stream.value(false)),
    ];

    Future<void> pump(
      WidgetTester tester, {
      required bool desktop,
      required bool flat,
      double scale = 1,
      String name = 'Midnight Drive',
      String artist = 'The Night Owls',
    }) async {
      setAdaptiveTestViewport(
        tester,
        desktop ? const Size(1366, 900) : const Size(390, 844),
      );
      await _pumpRandomSectionHome(
        tester,
        database: database,
        nativeTouch: !desktop,
        baseTheme: buildDarkTheme(
          const Color(0xFF009688),
          style: NavisColorStyle.pastel,
          flat: flat,
        ),
        textScale: scale,
        overrides: overridesFor(),
        randomAlbums: albumsFor(name, artist),
      );
      expect(tester.takeException(), isNull);
    }

    Finder section({required bool desktop}) => find.byWidgetPredicate(
      (w) =>
          w.runtimeType.toString() ==
          (desktop ? '_DesktopRandomAlbumsPager' : '_RandomAlbumsHeroCarousel'),
    );

    // Each Latin run records the height the Japanese and Arabic runs of the
    // same setup must keep; the loops below run it first.
    final latinHeights = <String, double>{};
    for (final desktop in <bool>[false, true]) {
      for (final flat in <bool>[false, true]) {
        for (final scale in desktop ? <double>[1] : <double>[1, 2]) {
          for (final (script, name, artist) in scripts) {
            final setup =
                '${desktop ? 'desktop' : 'phone'} '
                '${flat ? 'flat' : 'colour'} ${scale}x';
            testWidgets('keeps one section height in $script ($setup)', (
              tester,
            ) async {
              await pump(
                tester,
                desktop: desktop,
                flat: flat,
                scale: scale,
                name: name,
                artist: artist,
              );
              final height = tester.getSize(section(desktop: desktop)).height;
              expect(
                height,
                closeTo(latinHeights.putIfAbsent(setup, () => height), 0.01),
              );
            });
          }
        }
      }
    }

    for (final desktop in <bool>[false, true]) {
      testWidgets(
        'Flat ${desktop ? 'desktop' : 'phone'} paints no band, wash, gradient '
        'or tint behind the section',
        (tester) async {
          await pump(tester, desktop: desktop, flat: true);
          final box = section(desktop: desktop);
          final rect = tester.getRect(box);
          expect(find.byKey(washKey), findsNothing);
          expect(
            find.descendant(
              of: box,
              matching: find.byWidgetPredicate(
                (w) => w is CustomPaint && w.painter is CoverColourFieldPainter,
              ),
            ),
            findsNothing,
          );
          // Nothing the size of the section is filled or shaded: whatever is
          // behind it is the page background.
          bool coversSection(Element e) {
            final size = (e.renderObject! as RenderBox).size;
            return size.width >= rect.width - 1 &&
                size.height >= rect.height - 1;
          }

          final fills = <Element>[
            ...find
                .descendant(of: box, matching: find.byType(ColoredBox))
                .evaluate(),
            ...find
                .descendant(of: box, matching: find.byType(DecoratedBox))
                .evaluate()
                .where((e) {
                  final decoration = (e.widget as DecoratedBox).decoration;
                  return decoration is! BoxDecoration ||
                      decoration.color != null ||
                      decoration.gradient != null;
                }),
          ];
          expect(fills.where(coversSection), isEmpty);
          // Caption text keeps the normal on-surface colours.
          final colours = Theme.of(tester.element(box)).colorScheme;
          final info = find.descendant(
            of: find.byKey(const ValueKey<String>('home-showcase-info')),
            matching: find.byType(Text),
          );
          if (!desktop) {
            final title = tester.renderObject<RenderParagraph>(info.first);
            expect(title.text.style?.color, anyOf(isNull, colours.onSurface));
          }
        },
      );
    }

    testWidgets(
      'the info lines have a forced strut, so scripts cannot grow them',
      (tester) async {
        // The test font has no fallback metrics, so pin the cause instead: every
        // info line is a fixed-height strut line.
        await pump(
          tester,
          desktop: false,
          flat: false,
          name: scripts[2].$2,
          artist: scripts[2].$3,
        );
        final lines = tester
            .widgetList<Text>(
              find.descendant(
                of: find.byKey(const ValueKey<String>('home-showcase-info')),
                matching: find.byType(Text),
              ),
            )
            .toList();
        expect(lines, hasLength(3));
        for (final line in lines) {
          expect(line.strutStyle?.forceStrutHeight, isTrue);
          expect(line.maxLines, 1);
        }
      },
    );

    testWidgets('the phone shelf has no colour wash', (tester) async {
      await pump(tester, desktop: false, flat: false);
      expect(find.byKey(washKey), findsNothing);
    });

    group('phone shelf', () {
      final carousel = find.byKey(
        const ValueKey<String>('home-random-hero-carousel'),
      );
      Finder covers() =>
          find.descendant(of: carousel, matching: find.byType(CoverArtImage));

      testWidgets('is left-aligned with ~220 cards, captions below, no dots', (
        tester,
      ) async {
        await pump(tester, desktop: false, flat: false);
        final first = tester.getRect(covers().first);
        expect(first.left, 16);
        expect(first.size, const Size(220, 220));
        // The second card peeks in after a 12 gap.
        expect(
          tester.getRect(covers().at(1)).left,
          closeTo(16 + 220 + 12, 0.5),
        );
        final info = find.byKey(const ValueKey<String>('home-showcase-info'));
        expect(tester.getRect(info).top, greaterThan(first.bottom));
        expect(tester.getRect(info).left, first.left);
        final title = find.descendant(of: info, matching: find.byType(Text));
        expect(tester.getTopLeft(title.first).dx, first.left);
        // Rounded cover, no page dots, a Play button on every visible card.
        final material = find.descendant(
          of: carousel,
          matching: find.byWidgetPredicate(
            (w) => w is Material && w.borderRadius != null,
          ),
        );
        expect(material, findsWidgets);
        expect(find.byType(Wrap), findsNothing);
        expect(
          find.byWidgetPredicate(
            (w) => w is AnimatedContainer && w.constraints?.maxWidth == 16,
          ),
          findsNothing,
        );
        expect(
          find.descendant(of: carousel, matching: find.byType(IconButton)),
          findsNWidgets(2),
        );
        // The shelf is flat: neighbours are not scaled down.
        expect(tester.getSize(covers().at(1)), const Size(220, 220));
      });

      for (final scale in <double>[1.3, 2]) {
        for (final (name, theme) in <(String, ThemeData)>[
          ('light', buildLightTheme(const Color(0xFF009688))),
          ('dark', buildDarkTheme(const Color(0xFF009688))),
          ('oled', buildOledTheme(const Color(0xFF009688))),
        ]) {
          testWidgets('lays out at text scale $scale in $name', (tester) async {
            setAdaptiveTestViewport(tester, const Size(390, 844));
            await _pumpRandomSectionHome(
              tester,
              database: database,
              nativeTouch: true,
              baseTheme: theme,
              textScale: scale,
              overrides: overridesFor(),
              randomAlbums: albumsFor(scripts[0].$2, scripts[0].$3),
            );
            expect(tester.takeException(), isNull);
            expect(tester.getSize(covers().first), const Size(220, 220));
            expect(find.byKey(washKey), findsNothing);
          });
        }
      }

      testWidgets('tablet keeps the coverflow, dots and wash', (tester) async {
        setAdaptiveTestViewport(tester, const Size(834, 1194));
        await _pumpRandomSectionHome(
          tester,
          database: database,
          nativeTouch: true,
          overrides: overridesFor(),
          randomAlbums: albumsFor('Midnight Drive', 'The Night Owls'),
        );
        expect(find.byKey(washKey), findsOneWidget);
        expect(
          find.descendant(of: carousel, matching: find.byType(Transform)),
          findsWidgets,
        );
        expect(
          find.byKey(
            const ValueKey<String>('home-random-hero-carousel-page-0'),
          ),
          findsOneWidget,
        );
      });
    });

    group('every phone view uses the shelf', () {
      final carousel = find.byKey(
        const ValueKey<String>('home-random-hero-carousel'),
      );
      Finder covers() =>
          find.descendant(of: carousel, matching: find.byType(CoverArtImage));
      final dots = find.byWidgetPredicate(
        (w) => w is AnimatedContainer && w.constraints?.maxWidth == 16,
      );

      Future<void> pumpAt(WidgetTester tester, Size size) async {
        setAdaptiveTestViewport(tester, size);
        await _pumpRandomSectionHome(
          tester,
          database: database,
          nativeTouch: true,
          overrides: overridesFor(),
          randomAlbums: albumsFor('Midnight Drive', 'The Night Owls'),
        );
        expect(tester.takeException(), isNull);
      }

      // Landscape phones, car displays and split-screen phone-sized views.
      for (final size in const <Size>[
        Size(844, 390),
        Size(932, 430),
        Size(640, 500),
        Size(1000, 560),
      ]) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()}: shelf, '
            'no dots, no wash', (tester) async {
          await pumpAt(tester, size);
          expect(find.byKey(washKey), findsNothing);
          expect(find.byType(Wrap), findsNothing);
          expect(dots, findsNothing);
          // Flat shelf: the neighbour is not scaled down, captions sit below.
          expect(
            tester.getSize(covers().at(1)),
            tester.getSize(covers().first),
          );
          final info = find.byKey(const ValueKey<String>('home-showcase-info'));
          expect(
            tester.getRect(info).top,
            greaterThan(tester.getRect(covers().first).bottom),
          );
          expect(
            find.descendant(of: carousel, matching: find.byType(IconButton)),
            findsWidgets,
          );
        });
      }

      for (final size in const <Size>[
        Size(390, 844),
        Size(844, 390),
        Size(932, 430),
        Size(640, 500),
        Size(1000, 560),
      ]) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()}: the first '
            'card lines up with the title', (tester) async {
          await pumpAt(tester, size);
          expect(
            tester.getTopLeft(covers().first).dx,
            tester.getTopLeft(find.text('You Might Like')).dx,
          );
        });
      }

      testWidgets('932x430 with 59 dp side insets: no overflow, card stays '
          'on the title and clear of the right inset', (tester) async {
        final padding = FakeViewPadding(left: 59, right: 59);
        tester.view.padding = padding;
        tester.view.viewPadding = padding;
        addTearDown(() {
          tester.view.resetPadding();
          tester.view.resetViewPadding();
        });
        await pumpAt(tester, const Size(932, 430));
        expect(
          tester.getTopLeft(covers().first).dx,
          tester.getTopLeft(find.text('You Might Like')).dx,
        );
        // The rail owns the left inset; no card is drawn under the right one.
        expect(
          tester.getRect(covers().first).right,
          lessThanOrEqualTo(932 - 59),
        );
      });

      testWidgets('a real tablet (1280x800) keeps the coverflow', (
        tester,
      ) async {
        await pumpAt(tester, const Size(1280, 800));
        expect(find.byKey(washKey), findsOneWidget);
      });
    });

    testWidgets('toggling Flat keeps the desktop pager on its page', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(1366, 900));
      ThemeData theme({required bool flat}) => buildDarkTheme(
        const Color(0xFF009688),
        style: NavisColorStyle.pastel,
        flat: flat,
      );
      final notifier = ValueNotifier<ThemeData?>(theme(flat: false));
      await _pumpRandomSectionHome(
        tester,
        database: database,
        forceDesktop: true,
        themeNotifier: notifier,
        overrides: overridesFor(),
        randomAlbums: <HomeRandomShowcaseItem>[
          for (final i in <int>[1, 2, 3])
            HomeRandomShowcaseAlbum(
              id: 'script-$i',
              name: 'Album $i',
              artist: 'Artist',
              coverArtId: 'cover-script-$i',
              year: 2023,
              songCount: 12,
              source: HomeRandomShowcaseSource.likedDiscovery,
            ),
        ],
      );
      final next = find.byKey(
        const ValueKey<String>('home-random-desktop-next'),
      );
      for (var i = 0; i < 2; i++) {
        await tester.tap(next);
        await tester.pumpAndSettle();
      }
      final view = find.byKey(
        const ValueKey<String>('home-random-desktop-pageview'),
      );
      expect(tester.widget<PageView>(view).controller!.page, 2);
      notifier.value = theme(flat: true);
      await tester.pumpAndSettle();
      expect(tester.widget<PageView>(view).controller!.page, 2);
    });

    testWidgets('colour mode keeps the wash and card on desktop', (
      tester,
    ) async {
      await pump(tester, desktop: true, flat: false);
      expect(find.byKey(washKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('home-random-desktop-pager')),
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).border != null &&
                (w.decoration as BoxDecoration).borderRadius ==
                    NavisRadius.xlAll,
          ),
        ),
        findsWidgets,
      );
    });

    group('backdrop covers the whole section', () {
      Finder wash() => find.byKey(washKey);
      Finder title() => find.text('You Might Like');

      Future<void> pumpAt(
        WidgetTester tester,
        Size size, {
        required bool nativeTouch,
        bool forceDesktop = false,
      }) async {
        setAdaptiveTestViewport(tester, size);
        await _pumpRandomSectionHome(
          tester,
          database: database,
          nativeTouch: nativeTouch,
          forceDesktop: forceDesktop,
          baseTheme: buildDarkTheme(
            const Color(0xFF009688),
            style: NavisColorStyle.pastel,
          ),
          overrides: overridesFor(),
          randomAlbums: albumsFor('Midnight Drive', 'The Night Owls'),
        );
        expect(tester.takeException(), isNull);
      }

      // The wash sits behind the title and runs to both page edges.
      void expectCoversTitleAndPage(WidgetTester tester, Size size) {
        final rect = tester.getRect(wash());
        final titleRect = tester.getRect(title());
        expect(rect.top, lessThanOrEqualTo(titleRect.top));
        expect(rect.left, lessThanOrEqualTo(0));
        expect(rect.right, greaterThanOrEqualTo(size.width));
        final body = tester.getRect(section(desktop: size.width > 1000));
        expect(rect.bottom, greaterThanOrEqualTo(body.bottom));
      }

      testWidgets('desktop: behind the title, past the list inset', (
        tester,
      ) async {
        const size = Size(1366, 900);
        await pumpAt(tester, size, nativeTouch: false, forceDesktop: true);
        expectCoversTitleAndPage(tester, size);
      });

      testWidgets('wide tablet pane: no card, edge to edge', (tester) async {
        const size = Size(834, 1194);
        await pumpAt(tester, size, nativeTouch: true);
        expect(
          find.ancestor(of: wash(), matching: find.byType(Card)),
          findsNothing,
        );
        expectCoversTitleAndPage(tester, size);
      });

      // A page edge beside a bare system inset fades into the page colour; an
      // edge beside a different surface (sidebar, rail, card) stays hard.
      const fadeLeft = ValueKey<String>('home-showcase-fade-left');
      const fadeRight = ValueKey<String>('home-showcase-fade-right');

      void setSideInsets(
        WidgetTester tester, {
        double left = 0,
        double right = 0,
      }) {
        final padding = FakeViewPadding(left: left, right: right);
        tester.view.padding = padding;
        tester.view.viewPadding = padding;
        addTearDown(() {
          tester.view.resetPadding();
          tester.view.resetViewPadding();
        });
      }

      testWidgets('no inset: no side fade', (tester) async {
        await pumpAt(tester, const Size(932, 430), nativeTouch: true);
        expect(find.byKey(fadeLeft), findsNothing);
        expect(find.byKey(fadeRight), findsNothing);
      });

      testWidgets('desktop and tablet card: hard edges', (tester) async {
        setSideInsets(tester, left: 59, right: 59);
        await pumpAt(
          tester,
          const Size(1366, 900),
          nativeTouch: false,
          forceDesktop: true,
        );
        expect(find.byKey(fadeLeft), findsNothing);
        expect(find.byKey(fadeRight), findsNothing);
        await pumpAt(tester, const Size(700, 1000), nativeTouch: true);
        expect(find.byKey(fadeLeft), findsNothing);
        expect(find.byKey(fadeRight), findsNothing);
      });

      testWidgets('bareSideInsetsOf follows the insets the shell consumed', (
        tester,
      ) async {
        setAdaptiveTestViewport(tester, const Size(466, 678));
        late ({bool left, bool right}) sides;
        Future<void> pumpUnder(double left, double right) => tester.pumpWidget(
          MaterialApp(
            home: ConsumedRightInset(
              inset: right,
              leftInset: left,
              child: Builder(
                builder: (context) {
                  sides = bareSideInsetsOf(context);
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        await pumpUnder(0, 84);
        expect(sides, (left: false, right: true));
        await pumpUnder(48, 0);
        expect(sides, (left: true, right: false));
        await pumpUnder(0, 0);
        expect(sides, (left: false, right: false));
      });

      testWidgets('tablet card: fills the card and fades into its colour', (
        tester,
      ) async {
        await pumpAt(tester, const Size(700, 1000), nativeTouch: true);
        final card = find.ancestor(of: wash(), matching: find.byType(Card));
        expect(card, findsOneWidget);
        // The card's visible surface, without its margin.
        final cardRect = tester.getRect(
          find.descendant(of: card, matching: find.byType(Material)).first,
        );
        final rect = tester.getRect(wash());
        expect(rect.top, lessThanOrEqualTo(tester.getRect(title()).top));
        // Edge to edge inside the card, never a box inset from its sides.
        expect(rect.left, lessThanOrEqualTo(cardRect.left));
        expect(rect.right, greaterThanOrEqualTo(cardRect.right));
        expect(rect.bottom, greaterThanOrEqualTo(cardRect.bottom - 1));
        // The veil fades into the card colour, not the scaffold's.
        final cardColor = tester.widget<Card>(card).color!;
        final theme = Theme.of(tester.element(card));
        expect(cardColor, theme.cardTheme.color);
        expect(cardColor, isNot(theme.scaffoldBackgroundColor));
        final veil = tester
            .widgetList<DecoratedBox>(
              find.descendant(of: wash(), matching: find.byType(DecoratedBox)),
            )
            .map((w) => w.decoration)
            .whereType<BoxDecoration>()
            .map((d) => d.gradient)
            .whereType<LinearGradient>()
            .single;
        expect(veil.colors.first.withValues(alpha: 1), cardColor);
        expect(veil.colors.last.withValues(alpha: 1), cardColor);
      });
    });
  });

  testWidgets('phone Home header is one compact row', (tester) async {
    const header = ValueKey<String>('homePhoneHeaderRow');
    setAdaptiveTestViewport(tester, const Size(390, 844));
    await _pumpHomeWithAppSettings(tester, database: database);
    // 12 top + 48 row + 4 bottom: one row for logo, radio and filters.
    expect(tester.getSize(find.byKey(header)).height, 64);
    final logoRect = tester.getRect(
      find.byKey(const ValueKey<String>('home-sync-logo')),
    );
    expect(logoRect.height, 44);
    final actionRow = find.byKey(const ValueKey<String>('homeMobileActionRow'));
    expect(
      find.descendant(of: find.byKey(header), matching: actionRow),
      findsOneWidget,
    );
    // Filter buttons keep a 48 px tap target.
    expect(
      tester
          .getSize(
            find.widgetWithIcon(IconButton, Icons.favorite_border_rounded),
          )
          .height,
      greaterThanOrEqualTo(40),
    );

    tester.view.physicalSize = const Size(700, 1000);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(header)).height, 64);
  });

  testWidgets('You Might Like fits a landscape phone without overflow', (
    tester,
  ) async {
    final view = tester.view;
    view.devicePixelRatio = 1.0;
    view.physicalSize = const Size(844, 390);
    addTearDown(() {
      view.resetPhysicalSize();
      view.resetDevicePixelRatio();
    });
    await _pumpRandomSectionHome(
      tester,
      database: database,
      nativeTouch: true,
      randomAlbums: const <HomeRandomShowcaseItem>[
        HomeRandomShowcaseAlbum(
          id: 'land-1',
          name: 'Landscape One',
          artist: 'Artist',
          coverArtId: 'cover-land-1',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
        HomeRandomShowcaseAlbum(
          id: 'land-2',
          name: 'Landscape Two',
          artist: 'Artist',
          coverArtId: 'cover-land-2',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
      ],
    );
    final carousel = find.byKey(
      const ValueKey<String>('home-random-hero-carousel'),
    );
    expect(
      find.descendant(of: carousel, matching: find.byType(Hero)),
      findsNothing,
    );
    final cover = find
        .descendant(of: carousel, matching: find.byType(CoverArtImage))
        .first;
    // The whole cover fits within the short landscape viewport.
    expect(tester.getSize(cover).height, lessThanOrEqualTo(390 * 0.42 + 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('random section renders dedicated hero carousel', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            appSettingsProvider.overrideWithValue(
              AsyncData(
                const AppSettingsModel.defaults().copyWith(
                  homeSectionOrder: <String>[HomeSectionIds.randomAlbums],
                  homeSectionsHidden: _hiddenExcept(<String>[
                    HomeSectionIds.randomAlbums,
                  ]),
                ),
              ),
            ),
            librarySyncControllerProvider.overrideWith(
              _StaticLibrarySyncController.new,
            ),
            homeRandomShowcaseProvider.overrideWith(
              (ref, filters) => const AsyncData(<HomeRandomShowcaseItem>[
                HomeRandomShowcaseAlbum(
                  id: 'hero-1',
                  name: 'Hero One',
                  artist: 'Artist One',
                  coverArtId: 'cover-hero-1',
                  source: HomeRandomShowcaseSource.serverRandom,
                ),
                HomeRandomShowcaseAlbum(
                  id: 'hero-2',
                  name: 'Hero Two',
                  artist: 'Artist Two',
                  coverArtId: 'cover-hero-2',
                  source: HomeRandomShowcaseSource.serverRandom,
                ),
              ]),
            ),
            homeLikedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            likedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            homeRecentlyAddedProvider.overrideWithValue(
              const AsyncData(<Album>[]),
            ),
            homeRecentlyPlayedAlbumsProvider.overrideWithValue(
              const AsyncData(<AlbumsTableData>[]),
            ),
            homeMostPlayedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            likedAlbumsRecentProvider.overrideWithValue(
              const AsyncData(<AlbumsTableData>[]),
            ),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: const HomeScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('home-random-hero-carousel')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('home-random-hero-carousel-page-0')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  Future<_QueueSpyController> openMixedWeeklyDetail(
    WidgetTester tester, {
    bool albumQueue = true,
  }) async {
    final view = tester.view;
    view.devicePixelRatio = 1.0;
    // Tall enough for every row of the playlist without scrolling.
    view.physicalSize = const Size(390, 1400);
    addTearDown(() {
      view.resetPhysicalSize();
      view.resetDevicePixelRatio();
    });
    await _pumpRandomSectionHome(
      tester,
      database: database,
      randomAlbums: const <HomeRandomShowcaseItem>[],
      sectionOrder: const <String>[HomeSectionIds.madeForYou],
      madeItems: <PlaylistLibraryItem>[
        PlaylistLibraryItem.virtual(_listenBrainzMixedPlaylist()),
      ],
      overrides: <Override>[
        queueProvider.overrideWith(_QueueSpyController.new),
        albumQueueEnabledProvider.overrideWithValue(albumQueue),
      ],
    );
    await tester.tap(find.text('Weekly Exploration'));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen, skipOffstage: false)),
    );
    return container.read(queueProvider.notifier) as _QueueSpyController;
  }

  testWidgets(
    'weekly Play and Shuffle queue on-server and remote matches in order',
    (tester) async {
      final queueSpy = await openMixedWeeklyDetail(tester);

      await tester.tap(find.widgetWithText(FilledButton, 'Play').last);
      await tester.pumpAndSettle();

      // 1.4.0 queued only the on-server songs.
      expect(queueSpy.lastReplaceIds, const <String>[
        'weekly-song-1',
        'ext-deezer-song-2',
        'weekly-song-3',
      ]);
      expect(queueSpy.lastStartIndex, 0);
      expect(queueSpy.lastAutoPlay, isTrue);
      expect(queueSpy.lastExpandMatchFlows, isFalse);

      await tester.tap(find.widgetWithText(FilledButton, 'Shuffle').last);
      await tester.pumpAndSettle();

      expect(
        queueSpy.lastReplaceIds,
        unorderedEquals(<String>[
          'weekly-song-1',
          'ext-deezer-song-2',
          'weekly-song-3',
        ]),
      );
      expect(queueSpy.lastExpandMatchFlows, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'with Album Queue on, a weekly row plays the playlist from that song',
    (tester) async {
      final queueSpy = await openMixedWeeklyDetail(tester);

      await tester.tap(find.text('Weekly Song 3').last);
      await tester.pumpAndSettle();

      expect(queueSpy.lastReplaceIds, const <String>[
        'weekly-song-1',
        'ext-deezer-song-2',
        'weekly-song-3',
      ]);
      expect(queueSpy.lastStartIndex, 2);
      expect(queueSpy.lastAutoPlay, isTrue);
      expect(queueSpy.lastExpandMatchFlows, isFalse);

      // A remote row starts the same queue at its own position.
      await tester.tap(find.text('Remote Song 2').last);
      await tester.pumpAndSettle();

      expect(queueSpy.lastReplaceIds, hasLength(3));
      expect(queueSpy.lastStartIndex, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('with Album Queue off, a weekly row plays only that song', (
    tester,
  ) async {
    final queueSpy = await openMixedWeeklyDetail(tester, albumQueue: false);

    await tester.tap(find.text('Weekly Song 3').last);
    await tester.pumpAndSettle();

    expect(queueSpy.lastReplaceIds, const <String>['weekly-song-3']);
    expect(queueSpy.lastStartIndex, 0);
    expect(queueSpy.lastExpandMatchFlows, isFalse);

    await tester.tap(find.text('Remote Song 2').last);
    await tester.pumpAndSettle();

    expect(queueSpy.lastReplaceIds, const <String>['ext-deezer-song-2']);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'weekly detail remote row taps queue one API song without match-flow expansion',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1.0;
      view.physicalSize = const Size(390, 844);
      addTearDown(() {
        view.resetPhysicalSize();
        view.resetDevicePixelRatio();
      });

      await _pumpRandomSectionHome(
        tester,
        database: database,
        randomAlbums: const <HomeRandomShowcaseItem>[],
        sectionOrder: const <String>[HomeSectionIds.madeForYou],
        madeItems: <PlaylistLibraryItem>[
          PlaylistLibraryItem.virtual(
            _listenBrainzPlaylist(
              'exploration',
              'Weekly Exploration for alice, week of 2026-06-15',
            ),
          ),
        ],
        overrides: <Override>[
          queueProvider.overrideWith(_QueueSpyController.new),
        ],
      );

      await tester.tap(find.text('Weekly Exploration'));
      await tester.pumpAndSettle();
      final remoteTitle = find.text('Remote Song').last;
      final remoteTile = find.ancestor(
        of: remoteTitle,
        matching: find.byType(AdaptiveTrackRow),
      );
      expect(
        find.descendant(
          of: remoteTile,
          matching: find.byKey(RemoteSourceIndicator.semanticsKey),
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Remote Song').last);
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen, skipOffstage: false)),
      );
      final queueSpy =
          container.read(queueProvider.notifier) as _QueueSpyController;
      expect(queueSpy.lastReplaceIds, const <String>['remote-song']);
      expect(queueSpy.lastStartIndex, 0);
      expect(queueSpy.lastAutoPlay, isTrue);
      expect(queueSpy.lastExpandMatchFlows, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('weekly recommendation marks the paused current song', (
    tester,
  ) async {
    final view = tester.view;
    view.devicePixelRatio = 1.0;
    view.physicalSize = const Size(390, 844);
    addTearDown(() {
      view.resetPhysicalSize();
      view.resetDevicePixelRatio();
    });

    await _pumpRandomSectionHome(
      tester,
      database: database,
      randomAlbums: const <HomeRandomShowcaseItem>[],
      sectionOrder: const <String>[HomeSectionIds.madeForYou],
      madeItems: <PlaylistLibraryItem>[
        PlaylistLibraryItem.virtual(_listenBrainzPlaylistWithApiSongs()),
      ],
      overrides: <Override>[
        playerStateProvider.overrideWithValue(
          const PlaybackSnapshot(
            queueSongIds: <String>['remote-song-2'],
            currentSongId: 'remote-song-2',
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

    await tester.tap(find.text('Weekly Exploration'));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
    _expectWeeklyMarkerAlignedWithNumber(tester);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.selected == true &&
            widget.properties.value == 'Now Playing',
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('opt-in carousel stops while the hero is below half visible', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    await _pumpRandomSectionHome(
      tester,
      database: database,
      nativeTouch: true,
      reduceMotion: false,
      homeLikedSongs: [
        for (var i = 0; i < 30; i++)
          _songRow(
            id: 'visibility-$i',
            title: 'Visible song $i',
            albumId: 'visibility-album',
          ),
      ],
      sectionOrder: const [
        HomeSectionIds.randomAlbums,
        HomeSectionIds.likedTracks,
      ],
      overrides: [
        homeRecommendationsAutoAdvanceProvider.overrideWithValue(true),
      ],
      randomAlbums: const [
        HomeRandomShowcaseAlbum(
          id: 'visibility-one',
          name: 'One',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
        HomeRandomShowcaseAlbum(
          id: 'visibility-two',
          name: 'Two',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
      ],
    );
    final scrollable = find
        .descendant(
          of: find.byType(HomeScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(400);
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    position.jumpTo(0);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('home-random-hero-carousel-page-0')),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      find.byKey(const ValueKey('home-random-hero-carousel-page-1')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('opt-in carousel keeps advancing when Home scrolls slightly', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    await _pumpRandomSectionHome(
      tester,
      database: database,
      nativeTouch: true,
      reduceMotion: false,
      homeLikedSongs: [
        for (var i = 0; i < 30; i++)
          _songRow(
            id: 'scroll-$i',
            title: 'Scroll song $i',
            albumId: 'scroll-album',
          ),
      ],
      sectionOrder: const [
        HomeSectionIds.randomAlbums,
        HomeSectionIds.likedTracks,
      ],
      overrides: [
        homeRecommendationsAutoAdvanceProvider.overrideWithValue(true),
      ],
      randomAlbums: const [
        HomeRandomShowcaseAlbum(
          id: 'scroll-one',
          name: 'One',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
        HomeRandomShowcaseAlbum(
          id: 'scroll-two',
          name: 'Two',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
      ],
    );
    final scrollable = find
        .descendant(
          of: find.byType(HomeScreen),
          matching: find.byType(Scrollable),
        )
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    await tester.pump(const Duration(seconds: 4));
    position.jumpTo(6);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 8100));
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      find.byKey(const ValueKey('home-random-hero-carousel-page-1')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'opt-in carousel pauses for inactive Home, player overlays and lifecycle',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      await _pumpRandomSectionHome(
        tester,
        database: database,
        nativeTouch: true,
        reduceMotion: false,
        homeActive: active,
        overrides: [
          homeRecommendationsAutoAdvanceProvider.overrideWithValue(true),
        ],
        randomAlbums: const [
          HomeRandomShowcaseAlbum(
            id: 'eligible-one',
            name: 'One',
            source: HomeRandomShowcaseSource.serverRandom,
          ),
          HomeRandomShowcaseAlbum(
            id: 'eligible-two',
            name: 'Two',
            source: HomeRandomShowcaseSource.serverRandom,
          ),
        ],
      );
      String page() =>
          (tester
                      .widget(
                        find.byWidgetPredicate(
                          (widget) =>
                              widget.key is ValueKey<String> &&
                              (widget.key! as ValueKey<String>).value
                                  .startsWith(
                                    'home-random-hero-carousel-page-',
                                  ),
                        ),
                      )
                      .key!
                  as ValueKey<String>)
              .value;
      final initial = page();
      active.value = false;
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(page(), initial);
      active.value = true;
      await tester.pump();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen, skipOffstage: false)),
      );
      final homeContext = tester.element(find.byType(HomeScreen));
      showDialog<void>(
        context: homeContext,
        builder: (context) => const Dialog(child: Text('Covered Home')),
      ).ignore();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 20));
      expect(page(), initial);
      Navigator.of(homeContext).pop();
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(page(), initial);
      container.read(playerOverlayStackProvider.notifier).clear();
      container.read(quickSearchOverlayVisibleProvider.notifier).visible = true;
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(page(), initial);
      container.read(quickSearchOverlayVisibleProvider.notifier).visible =
          false;

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 20));
      expect(page(), initial);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(seconds: 7));
      expect(page(), initial);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 600));
      expect(page(), isNot(initial));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('recommendations are manual by default even with normal motion', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    await _pumpRandomSectionHome(
      tester,
      database: database,
      nativeTouch: true,
      reduceMotion: false,
      randomAlbums: const [
        HomeRandomShowcaseAlbum(
          id: 'default-one',
          name: 'One',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
        HomeRandomShowcaseAlbum(
          id: 'default-two',
          name: 'Two',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
      ],
    );
    await tester.pump(const Duration(seconds: 30));
    expect(
      find.byKey(const ValueKey('home-random-hero-carousel-page-0')),
      findsOneWidget,
    );
    await tester.drag(
      find.byKey(const ValueKey('home-random-hero-carousel')),
      const Offset(-260, 0),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('home-random-hero-carousel-page-1')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'random hero carousel auto-advances and pauses after interaction',
    (tester) async {
      final view = tester.view;
      view.devicePixelRatio = 1.0;
      view.physicalSize = const Size(390, 844);
      addTearDown(() {
        view.resetPhysicalSize();
        view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            database,
            overrides: [
              homeRecommendationsAutoAdvanceProvider.overrideWith(
                (ref) => ref.watch(_autoAdvancePreference),
              ),
              appSettingsProvider.overrideWithValue(
                AsyncData(
                  const AppSettingsModel.defaults().copyWith(
                    homeSectionOrder: <String>[HomeSectionIds.randomAlbums],
                    homeSectionsHidden: _hiddenExcept(<String>[
                      HomeSectionIds.randomAlbums,
                    ]),
                  ),
                ),
              ),
              serverConfigStateProvider.overrideWithValue(
                const AsyncData<ServerConfigModel?>(null),
              ),
              subsonicApiProvider.overrideWithValue(null),
              librarySyncControllerProvider.overrideWith(
                _StaticLibrarySyncController.new,
              ),
              homeRandomShowcaseProvider.overrideWith(
                (ref, filters) => const AsyncData(<HomeRandomShowcaseItem>[
                  HomeRandomShowcaseAlbum(
                    id: 'hero-1',
                    name: 'Hero One',
                    artist: 'Artist One',
                    coverArtId: 'cover-hero-1',
                    source: HomeRandomShowcaseSource.serverRandom,
                  ),
                  HomeRandomShowcaseAlbum(
                    id: 'hero-2',
                    name: 'Hero Two',
                    artist: 'Artist Two',
                    coverArtId: 'cover-hero-2',
                    source: HomeRandomShowcaseSource.serverRandom,
                  ),
                  HomeRandomShowcaseAlbum(
                    id: 'hero-3',
                    name: 'Hero Three',
                    artist: 'Artist Three',
                    coverArtId: 'cover-hero-3',
                    source: HomeRandomShowcaseSource.serverRandom,
                  ),
                ]),
              ),
              homeLikedSongsProvider.overrideWithValue(
                const AsyncData(<SongsTableData>[]),
              ),
              likedSongsProvider.overrideWithValue(
                const AsyncData(<SongsTableData>[]),
              ),
              homeRecentlyAddedProvider.overrideWithValue(
                const AsyncData(<Album>[]),
              ),
              homeRecentlyPlayedAlbumsProvider.overrideWithValue(
                const AsyncData(<AlbumsTableData>[]),
              ),
              homeMostPlayedSongsProvider.overrideWithValue(
                const AsyncData(<SongsTableData>[]),
              ),
              likedAlbumsRecentProvider.overrideWithValue(
                const AsyncData(<AlbumsTableData>[]),
              ),
            ],
          ),
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(disableAnimations: false),
              child: child!,
            ),
            home: AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: false,
                viewportSize: const Size(390, 844),
                safePadding: EdgeInsets.zero,
              ),
              child: const HomeScreen(),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      Finder pageKeyFinder() => find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> &&
            key.value.startsWith('home-random-hero-carousel-page-');
      });
      String currentPageKey() {
        final widget = tester.widget(pageKeyFinder());
        final key = widget.key;
        expect(key, isA<ValueKey<String>>());
        return (key! as ValueKey<String>).value;
      }

      final initialPage = currentPageKey();
      expect(initialPage, 'home-random-hero-carousel-page-0');

      await tester.pump(const Duration(milliseconds: 8100));
      await tester.pump(const Duration(milliseconds: 520));
      final afterAutoAdvance = currentPageKey();
      expect(afterAutoAdvance, isNot(initialPage));

      await tester.drag(
        find.byKey(const ValueKey<String>('home-random-hero-carousel')),
        const Offset(-260, 0),
      );
      await tester.pumpAndSettle();
      final afterDrag = currentPageKey();

      await tester.pump(const Duration(milliseconds: 9000));
      expect(currentPageKey(), afterDrag);

      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump(const Duration(milliseconds: 520));
      expect(currentPageKey(), isNot(afterDrag));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen, skipOffstage: false)),
      );
      container
          .read(_autoAdvancePreference.notifier)
          .setEnabled(enabled: false);
      await tester.pump();
      final disabledPage = currentPageKey();
      await tester.pump(const Duration(seconds: 30));
      expect(currentPageKey(), disabledPage);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('hero carousel loaded after startup can scroll backwards', (
    tester,
  ) async {
    final items = [
      for (var i = 0; i < 6; i++)
        HomeRandomShowcaseAlbum(
          id: 'late-$i',
          name: 'Late $i',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
    ];
    final view = tester.view;
    view.devicePixelRatio = 1.0;
    view.physicalSize = const Size(390, 844);
    addTearDown(() {
      view.resetPhysicalSize();
      view.resetDevicePixelRatio();
    });
    await _pumpRandomSectionHome(
      tester,
      database: database,
      randomAlbums: const [],
      mutableShowcase: true,
    );
    final fixture = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen, skipOffstage: false)),
    ).read(_showcaseFixture.notifier);
    fixture.items = [items.first];
    await tester.pumpAndSettle();

    ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen, skipOffstage: false)),
    ).read(_showcaseFixture.notifier).items = items;
    await tester.pumpAndSettle();

    final carousel = find.byKey(
      const ValueKey<String>('home-random-hero-carousel'),
    );
    final pageView = tester.widget<PageView>(carousel);
    expect(pageView.controller!.page, greaterThanOrEqualTo(items.length));

    await tester.drag(carousel, const Offset(320, 0));
    await tester.pumpAndSettle();
    expect(find.text('Late 5'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'desktop recommendations preserve selection across pane resizing and data refresh',
    (tester) async {
      const items = [
        HomeRandomShowcaseAlbum(
          id: 'resize-a',
          name: 'Resize A',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
        HomeRandomShowcaseAlbum(
          id: 'resize-b',
          name: 'Resize B',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
      ];
      setAdaptiveTestViewport(tester, const Size(1200, 900));
      await _pumpRandomSectionHome(
        tester,
        database: database,
        randomAlbums: items,
        forceDesktop: true,
        mutableShowcase: true,
        overrides: [
          homeRecommendationsAutoAdvanceProvider.overrideWithValue(true),
        ],
      );
      final fixture = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen, skipOffstage: false)),
      ).read(_showcaseFixture.notifier);
      fixture.items = items;
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('home-random-desktop-mini-cover-1')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('album:resize-b')), findsOneWidget);
      tester.view.physicalSize = const Size(620, 900);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('album:resize-b')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 30));
      expect(find.byKey(const ValueKey('album:resize-b')), findsOneWidget);
      tester.view.physicalSize = const Size(1200, 900);
      await tester.pumpAndSettle();
      fixture.items = [items[1], items[0]];
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('album:resize-b')), findsOneWidget);
      fixture.items = [items[0]];
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('album:resize-a')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'desktop-wide random section uses desktop pager and compact widths keep hero carousel',
    (tester) async {
      const randomAlbums = <HomeRandomShowcaseItem>[
        HomeRandomShowcaseAlbum(
          id: 'desk-1',
          name: 'Desktop Album',
          artist: 'Desk Artist',
          coverArtId: 'cover-desk-1',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
      ];

      setAdaptiveTestViewport(tester, const Size(1200, 900));
      await _pumpRandomSectionHome(
        tester,
        database: database,
        randomAlbums: randomAlbums,
        overrides: <Override>[
          albumProvider.overrideWith(
            (ref, albumId) => Stream.value(
              albumId == 'desk-1'
                  ? _albumWithSongs('desk-1', 'Desktop Album', <SongsTableData>[
                      _songRow(
                        id: 'desk-song-1',
                        title: 'Desktop Song',
                        albumId: 'desk-1',
                        discNumber: 1,
                        track: 1,
                      ),
                    ])
                  : null,
            ),
          ),
          songByIdProvider.overrideWith((ref, songId) => Stream.value(null)),
          songStarredProvider.overrideWith(
            (ref, songId) => Stream.value(false),
          ),
        ],
      );

      expect(
        find.byKey(const ValueKey<String>('home-random-desktop-pager')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('home-random-hero-carousel')),
        findsNothing,
      );

      tester.view.physicalSize = const Size(840, 900);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('home-random-desktop-pager')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('home-random-hero-carousel')),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final (size, cover) in const <(Size, double)>[
    (Size(1366, 640), 140),
    (Size(1366, 800), 200),
    (Size(1366, 1000), 260),
  ]) {
    testWidgets(
      'desktop weekly header is sized by window height and scrolls away at '
      '${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        setAdaptiveTestViewport(tester, size);
        await _pumpWeeklyDetail(
          tester,
          sourcePatch: 'weekly-exploration',
          database: database,
          playlists: Stream<List<ListenBrainzDiscoverPlaylist>>.value(
            <ListenBrainzDiscoverPlaylist>[
              _listenBrainzPlaylistWithTableSongs(),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final header = find.byKey(
          const ValueKey<String>('listenBrainzWeeklyDesktopHeader'),
        );
        expect(header, findsOneWidget);
        expect(
          find.descendant(
            of: header,
            matching: find.byWidgetPredicate(
              (w) => w is SizedBox && w.width == cover && w.height == cover,
            ),
          ),
          findsAtLeastNWidgets(1),
        );
        final top = tester.getTopLeft(header).dy;
        await tester.drag(
          find.byType(CustomScrollView).first,
          const Offset(0, -120),
        );
        await tester.pump();
        expect(tester.getTopLeft(header).dy, lessThan(top));
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('desktop weekly track menu button opens the anchored menu', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(1366, 900));
    await _pumpWeeklyDetail(
      tester,
      sourcePatch: 'weekly-exploration',
      database: database,
      playlists: Stream<List<ListenBrainzDiscoverPlaylist>>.value(
        <ListenBrainzDiscoverPlaylist>[_listenBrainzPlaylistWithTableSongs()],
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Weekly Song 1').last);
    await tester.pumpAndSettle();
    final moreButton = find.byIcon(Icons.more_vert).first;
    final tooltip = find.ancestor(
      of: moreButton,
      matching: find.byType(Tooltip),
    );
    expect(
      tester.widget<Tooltip>(tooltip).message,
      MaterialLocalizations.of(tester.element(moreButton)).showMenuTooltip,
    );
    expect(tooltip, findsOneWidget);
    await tester.tap(moreButton);
    await tester.pumpAndSettle();

    expect(find.text('Play Now'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);

    await tester.tapAt(const Offset(12, 880));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets(
    'bounded desktop hero keeps all tracks reachable and supports manual paging',
    (tester) async {
      const randomAlbums = <HomeRandomShowcaseItem>[
        HomeRandomShowcaseAlbum(
          id: 'desk-a',
          name: 'Album A',
          artist: 'Artist A',
          coverArtId: 'cover-desk-a',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
        HomeRandomShowcaseAlbum(
          id: 'desk-b',
          name: 'Album B',
          artist: 'Artist B',
          coverArtId: 'cover-desk-b',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
      ];

      setAdaptiveTestViewport(tester, const Size(1366, 900));
      await _pumpRandomSectionHome(
        tester,
        database: database,
        randomAlbums: randomAlbums,
        overrides: <Override>[
          albumProvider.overrideWith((ref, albumId) {
            final songsA = List<SongsTableData>.generate(
              6,
              (index) => _songRow(
                id: 'desk-a-song-${index + 1}',
                title: 'A Song ${index + 1}',
                albumId: 'desk-a',
                discNumber: 1,
                track: index + 1,
              ),
            );
            final songsB = List<SongsTableData>.generate(
              3,
              (index) => _songRow(
                id: 'desk-b-song-${index + 1}',
                title: 'B Song ${index + 1}',
                albumId: 'desk-b',
                discNumber: 1,
                track: index + 1,
              ),
            );
            final data = switch (albumId) {
              'desk-a' => _albumWithSongs('desk-a', 'Album A', songsA),
              'desk-b' => _albumWithSongs('desk-b', 'Album B', songsB),
              _ => null,
            };
            return Stream.value(data);
          }),
          songByIdProvider.overrideWith((ref, songId) => Stream.value(null)),
          songStarredProvider.overrideWith(
            (ref, songId) => Stream.value(false),
          ),
        ],
      );

      Finder visibleRows() => find.byWidgetPredicate((widget) {
        final key = widget.key;
        return key is ValueKey<String> &&
            key.value.startsWith('home-random-desktop-song-row-');
      });

      expect(
        find.byKey(const ValueKey<String>('album:desk-a')),
        findsOneWidget,
      );
      expect(find.text('A Song 1'), findsOneWidget);
      await tester.drag(
        find.byKey(
          const ValueKey<String>('home-random-desktop-song-list-desk-a'),
        ),
        const Offset(0, -240),
      );
      await tester.pumpAndSettle();
      expect(find.text('A Song 6'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('home-random-desktop-mini-cover-1')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('album:desk-b')),
        findsOneWidget,
      );
      expect(visibleRows(), findsNWidgets(3));

      await tester.tap(find.byIcon(Icons.chevron_left_rounded).first);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('album:desk-a')),
        findsOneWidget,
      );
      expect(find.text('A Song 1'), findsOneWidget);
      await tester.drag(
        find.byKey(
          const ValueKey<String>('home-random-desktop-song-list-desk-a'),
        ),
        const Offset(0, -240),
      );
      await tester.pumpAndSettle();
      expect(find.text('A Song 6'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'desktop random rows trigger queue replace, like toggle, and menu actions',
    (tester) async {
      const randomAlbums = <HomeRandomShowcaseItem>[
        HomeRandomShowcaseAlbum(
          id: 'desk-interact',
          name: 'Interactive Album',
          artist: 'Artist',
          coverArtId: 'cover-desk-interact',
          source: HomeRandomShowcaseSource.serverRandom,
        ),
      ];

      setAdaptiveTestViewport(tester, const Size(2560, 900));
      await _pumpRandomSectionHome(
        tester,
        database: database,
        randomAlbums: randomAlbums,
        overrides: <Override>[
          queueProvider.overrideWith(_QueueSpyController.new),
          albumProvider.overrideWith(
            (ref, albumId) => Stream.value(
              albumId == 'desk-interact'
                  ? _albumWithSongs(
                      'desk-interact',
                      'Interactive Album',
                      List<SongsTableData>.generate(
                        6,
                        (index) => _songRow(
                          id: 'interaction-song-${index + 1}',
                          title: 'Song ${index + 1}',
                          albumId: 'desk-interact',
                          discNumber: 1,
                          track: index + 1,
                        ),
                      ),
                    )
                  : null,
            ),
          ),
          songByIdProvider.overrideWith((ref, songId) => Stream.value(null)),
          songStarredProvider.overrideWith(
            (ref, songId) => Stream.value(songId == 'interaction-song-1'),
          ),
        ],
      );

      await tester.tap(find.text('Song 3'));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen, skipOffstage: false)),
      );
      final queueSpy =
          container.read(queueProvider.notifier) as _QueueSpyController;
      expect(queueSpy.lastReplaceIds, hasLength(6));
      expect(queueSpy.lastStartIndex, 2);
      expect(queueSpy.lastAutoPlay, isTrue);

      final heartButton = tester.widget<IconButton>(
        find.byKey(
          const ValueKey<String>(
            'home-random-desktop-heart-interaction-song-1',
          ),
        ),
      );
      final heartIcon = heartButton.icon as Icon;
      expect(heartIcon.icon, Icons.favorite);
      expect(heartButton.tooltip, 'Liked');

      final menuButton = tester.widget<IconButton>(
        find.byKey(
          const ValueKey<String>('home-random-desktop-menu-interaction-song-1'),
        ),
      );
      expect(menuButton.tooltip, 'More');

      await tester.tap(
        find.byKey(
          const ValueKey<String>('home-random-desktop-menu-interaction-song-1'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Play Now'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('desktop random pager avoids overflow at key desktop widths', (
    tester,
  ) async {
    const randomAlbums = <HomeRandomShowcaseItem>[
      HomeRandomShowcaseAlbum(
        id: 'desk-overflow',
        name: 'A very long desktop album title that should still fit without overflow',
        artist: 'Overflow Artist',
        coverArtId: 'cover-desk-overflow',
        source: HomeRandomShowcaseSource.serverRandom,
      ),
    ];

    setAdaptiveTestViewport(tester, const Size(1200, 900));
    await _pumpRandomSectionHome(
      tester,
      database: database,
      randomAlbums: randomAlbums,
      overrides: <Override>[
        albumProvider.overrideWith(
          (ref, albumId) => Stream.value(
            albumId == 'desk-overflow'
                ? _albumWithSongs(
                    'desk-overflow',
                    'A very long desktop album title that should still fit without overflow',
                    List<SongsTableData>.generate(
                      6,
                      (index) => _songRow(
                        id: 'overflow-song-${index + 1}',
                        title:
                            'A long desktop song title ${index + 1} that should ellipsize cleanly',
                        albumId: 'desk-overflow',
                        discNumber: 1,
                        track: index + 1,
                        artist: 'An artist name with extended text to stress desktop layout spacing',
                      ),
                    ),
                  )
                : null,
          ),
        ),
        songByIdProvider.overrideWith((ref, songId) => Stream.value(null)),
        songStarredProvider.overrideWith((ref, songId) => Stream.value(false)),
      ],
    );

    final widths = <Size>[
      const Size(1200, 900),
      const Size(1366, 900),
      const Size(1600, 900),
    ];

    for (final size in widths) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('home-random-desktop-pager')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('shows determinate sync ring around logo while syncing', (
    tester,
  ) async {
    await _pumpHomeWithSyncState(
      tester,
      const LibrarySyncState(
        status: LibrarySyncStatus.running,
        stage: LibrarySyncStage.fetchingAlbums,
        processed: 3,
        total: 10,
      ),
      database,
    );

    final ring = find.byKey(const ValueKey<String>('home-sync-ring'));
    expect(
      find.byKey(const ValueKey<String>('homeLibrarySyncStatus')),
      findsNothing,
    );
    expect(ring, findsOneWidget);
    final indicator = tester.widget<CircularProgressIndicator>(ring);
    expect(indicator.value, closeTo(0.3, 0.001));
    expect(
      tester.getCenter(find.byKey(const ValueKey<String>('home-sync-logo'))),
      tester.getCenter(ring),
    );

    final context = tester.element(find.byType(HomeScreen));
    final l10n = AppLocalizations.of(context)!;
    expect(
      find.bySemanticsLabel(l10n.librarySyncRunningWithProgress(3, 10)),
      findsOneWidget,
    );
  });

  testWidgets(
    'keeps the Home sync ring indeterminate while scanning the song index',
    (tester) async {
      await _pumpHomeWithSyncState(
        tester,
        const LibrarySyncState(
          status: LibrarySyncStatus.running,
          stage: LibrarySyncStage.fetchingSongs,
          metadataReady: true,
          fastPathActive: true,
          songIndexEntriesScanned: 50000,
          processed: 0,
          total: 301,
        ),
        database,
      );

      final ring = find.byKey(const ValueKey<String>('home-sync-ring'));
      expect(ring, findsOneWidget);
      expect(tester.widget<CircularProgressIndicator>(ring).value, isNull);
    },
  );

  testWidgets('home logo and sync ring use exact safe brand accent', (
    tester,
  ) async {
    const selectedAccent = Color(0xFF005BBB);
    await _pumpHomeWithSyncState(
      tester,
      const LibrarySyncState(
        status: LibrarySyncStatus.running,
        stage: LibrarySyncStage.fetchingAlbums,
      ),
      database,
      theme: buildLightTheme(selectedAccent),
    );

    final context = tester.element(find.byType(HomeScreen));
    final accent = NavisAccentColors.of(context);
    final icon = tester.widget<NavisIcon>(find.byType(NavisIcon).first);
    final ring = find.byKey(const ValueKey<String>('home-sync-ring'));
    expect(
      find.byKey(const ValueKey<String>('homeLibrarySyncStatus')),
      findsNothing,
    );
    final indicator = tester.widget<CircularProgressIndicator>(ring);

    expect(icon.tintWithAccent, isTrue);
    expect(icon.tintColor, isNull);
    expect(accent.brand, selectedAccent);
    expect(indicator.color, selectedAccent);
    expect(indicator.backgroundColor, selectedAccent.withValues(alpha: 0.14));
  });

  testWidgets('unsafe white-on-light brand accent falls back visibly', (
    tester,
  ) async {
    await _pumpHomeWithSyncState(
      tester,
      const LibrarySyncState(
        status: LibrarySyncStatus.running,
        stage: LibrarySyncStage.fetchingAlbums,
      ),
      database,
      theme: buildLightTheme(defaultColorSchemeSeedColor),
    );

    final context = tester.element(find.byType(HomeScreen));
    final accent = NavisAccentColors.of(context);
    final ring = find.byKey(const ValueKey<String>('home-sync-ring'));
    final indicator = tester.widget<CircularProgressIndicator>(ring);

    expect(accent.source, defaultColorSchemeSeedColor);
    expect(accent.brand, isNot(defaultColorSchemeSeedColor));
    expect(indicator.color, accent.brand);
  });

  testWidgets('shows indeterminate sync ring when progress is unknown', (
    tester,
  ) async {
    await _pumpHomeWithSyncState(
      tester,
      const LibrarySyncState(
        status: LibrarySyncStatus.running,
        stage: LibrarySyncStage.preparing,
      ),
      database,
    );

    final ring = find.byKey(const ValueKey<String>('home-sync-ring'));
    expect(
      find.byKey(const ValueKey<String>('homeLibrarySyncStatus')),
      findsNothing,
    );
    expect(ring, findsOneWidget);
    final indicator = tester.widget<CircularProgressIndicator>(ring);
    expect(indicator.value, isNull);

    final context = tester.element(find.byType(HomeScreen));
    final l10n = AppLocalizations.of(context)!;
    expect(find.bySemanticsLabel(l10n.librarySyncRunning), findsOneWidget);
  });

  testWidgets('shows subtle failure ring on sync failure', (tester) async {
    await _pumpHomeWithSyncState(
      tester,
      const LibrarySyncState(
        status: LibrarySyncStatus.failed,
        stage: LibrarySyncStage.completed,
      ),
      database,
    );

    final ring = find.byKey(const ValueKey<String>('home-sync-ring'));
    expect(ring, findsOneWidget);
    final indicator = tester.widget<CircularProgressIndicator>(ring);
    expect(indicator.value, 1);

    final context = tester.element(find.byType(HomeScreen));
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    expect(indicator.color, theme.colorScheme.error.withValues(alpha: 0.65));
    expect(
      find.bySemanticsLabel(l10n.syncSettingsStatusFailed),
      findsOneWidget,
    );
  });

  testWidgets('hides sync ring when idle, succeeded, or skipped', (
    tester,
  ) async {
    final states = <LibrarySyncState>[
      const LibrarySyncState.idle(),
      const LibrarySyncState(
        status: LibrarySyncStatus.succeeded,
        stage: LibrarySyncStage.completed,
      ),
      const LibrarySyncState(
        status: LibrarySyncStatus.skipped,
        stage: LibrarySyncStage.completed,
      ),
    ];

    for (final state in states) {
      await _pumpHomeWithSyncState(tester, state, database);
      final ring = find.byKey(const ValueKey<String>('home-sync-ring'));
      expect(ring, findsOneWidget);
      final ringOpacity = tester.widget<AnimatedOpacity>(
        find.ancestor(of: ring, matching: find.byType(AnimatedOpacity)),
      );
      expect(ringOpacity.opacity, 0);
    }
  });

  testWidgets(
    'shows immediate indeterminate ring when pull-to-refresh triggers before sync state updates',
    (tester) async {
      if (isDesktopRuntime) {
        // Home custom pull-to-refresh is mobile/tablet-only.
        return;
      }
      final controller = _PendingRefreshLibrarySyncController();
      await _pumpHomeWithControllerOverride(
        tester,
        createController: () => controller,
        database: database,
      );

      await tester.drag(find.byType(ListView).first, const Offset(0, 340));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));

      expect(controller.syncNowCalls, 1);
      final ring = find.byKey(const ValueKey<String>('home-sync-ring'));
      expect(ring, findsOneWidget);
      final indicator = tester.widget<CircularProgressIndicator>(ring);
      expect(indicator.value, isNull);

      final ringOpacity = tester.widget<AnimatedOpacity>(
        find.ancestor(of: ring, matching: find.byType(AnimatedOpacity)),
      );
      expect(ringOpacity.opacity, 1);

      controller.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));

      final ringOpacityAfter = tester.widget<AnimatedOpacity>(
        find.ancestor(of: ring, matching: find.byType(AnimatedOpacity)),
      );
      expect(ringOpacityAfter.opacity, 0);
    },
  );

  testWidgets('pull to refresh runs New Releases and Trending again', (
    tester,
  ) async {
    var trendingRuns = 0;
    var newReleasesRuns = 0;
    final updateStore = _PullUpdateStore();
    await _pumpHomeWithAppSettings(
      tester,
      database: database,
      overrides: <Override>[
        updateCheckStoreProvider.overrideWithValue(updateStore),
        homeTrendingProvider.overrideWith((ref) {
          ref.watch(homeTrendingRefreshProvider);
          trendingRuns++;
          return Stream.value(const <ResolvedArtistTopTrack>[]);
        }),
        homeNewReleasesProvider.overrideWith((ref) async {
          newReleasesRuns++;
          return const <HomeNewRelease>[];
        }),
      ],
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
    );
    // The hero reads Trending; this test's hero is a fixed value.
    final subscription = container.listen(homeTrendingProvider, (_, _) {});
    addTearDown(subscription.close);
    await tester.pumpAndSettle();
    expect(trendingRuns, 1);
    expect(newReleasesRuns, 1);

    await tester.fling(find.byType(ListView).first, const Offset(0, 400), 1000);
    await tester.pumpAndSettle();

    expect(trendingRuns, 2);
    // A pull to refresh is a manual Trending refresh.
    expect(container.read(homeTrendingRefreshProvider).manual, isTrue);
    expect(newReleasesRuns, 2);
    expect(updateStore.forces.last, isTrue);
  });

  group('server album card shade', () {
    const album = Album(
      id: 'album-1',
      name: 'A very long album title that must stay on one line',
      artist: 'Artist',
      coverArt: 'cover-1',
    );

    Future<void> pumpRecentlyAdded(
      WidgetTester tester, {
      required AlbumTitleShade mode,
      bool flat = false,
      NavisDatabase? localDatabase,
      LibrarySyncController Function()? librarySyncController,
      List<Override> overrides = const <Override>[],
    }) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            localDatabase ?? database,
            overrides: <Override>[
              ...overrides,
              appSettingsProvider.overrideWithValue(
                AsyncData(
                  const AppSettingsModel.defaults().copyWith(
                    homeSectionOrder: const <String>[
                      HomeSectionIds.recentlyAdded,
                    ],
                    homeSectionsHidden: _hiddenExcept(const <String>[
                      HomeSectionIds.recentlyAdded,
                    ]),
                  ),
                ),
              ),
              albumTitleShadeModeProvider.overrideWithValue(mode),
              serverConfigStateProvider.overrideWithValue(
                const AsyncData<ServerConfigModel?>(null),
              ),
              subsonicApiProvider.overrideWithValue(null),
              librarySyncControllerProvider.overrideWith(
                librarySyncController ?? _StaticLibrarySyncController.new,
              ),
              homeRecentlyAddedProvider.overrideWithValue(
                const AsyncData(<Album>[album]),
              ),
              homeRecentlyPlayedAlbumsProvider.overrideWithValue(
                const AsyncData(<AlbumsTableData>[]),
              ),
              homeLikedSongsProvider.overrideWithValue(
                const AsyncData(<SongsTableData>[]),
              ),
              likedSongsProvider.overrideWithValue(
                const AsyncData(<SongsTableData>[]),
              ),
              homeRandomShowcaseProvider.overrideWith(
                (ref, filters) => const AsyncData(<HomeRandomShowcaseItem>[]),
              ),
              homeMostPlayedSongsProvider.overrideWithValue(
                const AsyncData(<SongsTableData>[]),
              ),
              likedAlbumsRecentProvider.overrideWithValue(
                const AsyncData(<AlbumsTableData>[]),
              ),
            ],
          ),
          child: MaterialApp(
            theme: testTheme(buildDarkTheme(Colors.teal, flat: flat)),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const HomeScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
    }

    Finder key(String name) => find.byKey(ValueKey<String>(name));

    testWidgets('classic puts white text on the see-through style scrim', (
      tester,
    ) async {
      await pumpRecentlyAdded(tester, mode: AlbumTitleShade.classic);

      expect(key('albumCardDarkShade'), findsOneWidget);
      expect(key('albumCardTitleSurfaceFade'), findsNothing);
      expect(key('albumCardTintText'), findsNothing);
      expect(key('albumCardCaptionLayer'), findsNothing);
      expect(key('albumCardCaptionBelow'), findsNothing);
      final title = tester.widget<Text>(find.text(album.name));
      expect(title.style!.color!.a, greaterThan(0.9));
      expect(title.style!.color!.r, 1);
    });

    testWidgets('dark uses the staged page-colour shade', (tester) async {
      await pumpRecentlyAdded(tester, mode: AlbumTitleShade.dark);

      expect(key('albumCardTintFade'), findsOneWidget);
      expect(key('albumCardTintText'), findsOneWidget);
      expect(key('albumCardDarkShade'), findsNothing);
      expect(key('albumCardTitleSurfaceFade'), findsNothing);
      expect(key('albumCardCaptionLayer'), findsNothing);
    });

    testWidgets('color uses the cover-tinted caption layer', (tester) async {
      await pumpRecentlyAdded(tester, mode: AlbumTitleShade.color);

      expect(key('albumCardCaptionLayer'), findsOneWidget);
      expect(key('albumCardDarkShade'), findsNothing);
    });

    testWidgets('a long title is one scrolling line', (tester) async {
      await pumpRecentlyAdded(tester, mode: AlbumTitleShade.dark);
      // It rests at its start first, then travels as one unwrapped line.
      await tester.pump(kMarqueeStartPause + const Duration(seconds: 1));

      expect(find.byType(MarqueeText), findsOneWidget);
      final title = tester.widget<Text>(find.text(album.name));
      expect(title.maxLines, 1);
      expect(title.softWrap, isFalse);
    });

    testWidgets('Flat text over artwork moves the title below the cover', (
      tester,
    ) async {
      await pumpRecentlyAdded(tester, mode: AlbumTitleShade.dark, flat: true);

      final caption = key('albumCardCaptionBelow');
      expect(caption, findsOneWidget);
      expect(key('albumCardDarkShade'), findsNothing);
      final cover = tester.getRect(
        find.descendant(
          of: find.byType(AlbumCardCaptionLayout),
          matching: find.byType(CoverArtImage),
        ),
      );
      expect(tester.getRect(caption).top, closeTo(cover.bottom, 0.01));
      expect(tester.takeException(), isNull);
    });

    testWidgets('hovering a Recently Added card reveals the play button', (
      tester,
    ) async {
      await pumpRecentlyAdded(tester, mode: AlbumTitleShade.classic);

      final play = find.byKey(const ValueKey<String>('albumCardHoverPlay'));
      expect(play, findsNothing);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byType(AlbumCardContent)));
      await tester.pump(const Duration(milliseconds: 250));
      expect(play, findsOneWidget);
    });

    // The shared database: a second NavisDatabase trips drift's warning.
    tearDown(() async {
      await (database.delete(
        database.songsTable,
      )..where((song) => song.albumId.equals('album-1'))).go();
      await (database.delete(
        database.albumsTable,
      )..where((row) => row.id.equals('album-1'))).go();
    });

    Future<void> tapHoverPlay(WidgetTester tester) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byType(AlbumCardContent)));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(
        find.byKey(const ValueKey<String>('albumCardHoverPlay')),
      );
      // No pumpAndSettle: the card's hover animation never stops settling.
      await tester.pump();
    }

    QueueReplaceSpy queueSpyOf(WidgetTester tester) =>
        ProviderScope.containerOf(
          tester.element(find.byType(HomeScreen, skipOffstage: false)),
        ).read(queueProvider.notifier) as QueueReplaceSpy;

    testWidgets(
      'playing an unsynced Recently Added card fetches the album first',
      (tester) async {
        await pumpRecentlyAdded(
          tester,
          mode: AlbumTitleShade.classic,
          librarySyncController: () => _HydratingLibrarySyncController(
            database,
            <String>['recent-1', 'recent-2'],
          ),
          overrides: <Override>[
            queueProvider.overrideWith(QueueReplaceSpy.new),
          ],
        );

        await tapHoverPlay(tester);
        await tester.pump(const Duration(milliseconds: 300));

        expect(queueSpyOf(tester).lastReplaceIds, <String>[
          'recent-1',
          'recent-2',
        ]);
      },
    );

    testWidgets(
      'hover play does not override a queue changed while the album loads',
      (tester) async {
        final gate = Completer<void>();
        final controller = _HydratingLibrarySyncController(database, <String>[
          'recent-1',
          'recent-2',
        ], gate: gate);
        await pumpRecentlyAdded(
          tester,
          mode: AlbumTitleShade.classic,
          librarySyncController: () => controller,
          overrides: <Override>[
            queueProvider.overrideWith(QueueReplaceSpy.new),
          ],
        );

        await tapHoverPlay(tester);
        await tester.pump(const Duration(milliseconds: 50));
        expect(controller.hydrateStarted, isTrue);

        final queueSpy = queueSpyOf(tester);
        // Stands in for the user starting other playback mid-fetch.
        queueSpy.reserveSelection();

        gate.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(queueSpy.lastReplaceIds, isNull);
      },
    );
  });

  group('HomeSectionIds', () {
    test('defaultOrder contains all section IDs', () {
      expect(
        HomeSectionIds.defaultOrder,
        containsAll(<String>[
          HomeSectionIds.recentlyLikedAlbums,
          HomeSectionIds.likedTracks,
          HomeSectionIds.recentlyAdded,
          HomeSectionIds.recentlyPlayed,
          HomeSectionIds.randomAlbums,
          HomeSectionIds.mostPlayed,
          HomeSectionIds.recentlyPlayedTracks,
          HomeSectionIds.frequentAlbums,
        ]),
      );
      // quickActions is no longer a section — it's always-visible chips below
      // the home logo.
      expect(
        HomeSectionIds.defaultOrder,
        isNot(contains(HomeSectionIds.quickActions)),
      );
    });

    test('jump back in is first in defaultOrder', () {
      expect(HomeSectionIds.defaultOrder.first, HomeSectionIds.jumpBackIn);
    });

    test('defaultOrder has no duplicates', () {
      expect(
        HomeSectionIds.defaultOrder.toSet().length,
        HomeSectionIds.defaultOrder.length,
      );
    });

    test('defaultHidden marks optional sections as hidden', () {
      expect(
        HomeSectionIds.defaultHidden,
        containsAll(<String>[
          HomeSectionIds.recentlyPlayedTracks,
          HomeSectionIds.frequentAlbums,
        ]),
      );
      expect(
        HomeSectionIds.defaultHidden,
        isNot(contains(HomeSectionIds.quickActions)),
      );
    });
  });

  group('Home shelves (Jump Back In, Quick Picks, Your Artists, Genres)', () {
    const jbi = HomeSectionIds.jumpBackIn;
    const qp = HomeSectionIds.quickPicks;
    const recent = HomeSectionIds.recentlyPlayed;
    const card = ValueKey<String>('homeJumpBackInCard');

    AlbumsTableData album(String id, {DateTime? starred, String? name}) =>
        AlbumsTableData(
          isProvisional: false,
          isExternal: false,
          id: id,
          name: name ?? 'Album $id',
          artistName: 'Artist $id',
          coverArt: 'cover-$id',
          songsHydrated: false,
          artists: const <ArtistRef>[],
          starred: starred,
        );

    List<AlbumsTableData> albums(int count) => <AlbumsTableData>[
      for (var i = 1; i <= count; i++) album('a$i'),
    ];

    PlaylistsTableData playlist(String id) =>
        PlaylistsTableData(id: id, name: 'List $id', isLocal: true);

    Finder pick(String kind, String id) =>
        find.byKey(ValueKey<String>('homeQuickPick-$kind-$id'));

    Finder anyPick() => find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('homeQuickPick-'),
    );

    double gapOf(WidgetTester tester, String id) => tester
        .widget<Padding>(find.byKey(ValueKey<String>('home-gap-$id')))
        .padding
        .resolve(TextDirection.ltr)
        .top;

    Future<void> pump(
      WidgetTester tester, {
      required List<AlbumsTableData> played,
      List<String> order = const <String>[jbi, qp, recent],
      AppSettingsModel? settings,
      List<SongsTableData> likedSongs = const <SongsTableData>[],
      List<PlaylistsTableData> playlists = const <PlaylistsTableData>[],
      Size size = const Size(390, 1400),
      TextScaler? textScaler,
      AsyncValue<List<AlbumsTableData>>? playedValue,
      Override? homeLikedSongsOverride,
      AsyncValue<List<PlaylistsTableData>>? playlistsValue,
      List<AlbumsTableData> downloaded = const <AlbumsTableData>[],
      AsyncValue<({Set<String> albumIds, Set<String> artistIds})>?
      downloadedIds,
      List<HomeRandomShowcaseItem> randomShowcase =
          const <HomeRandomShowcaseItem>[],
      List<ArtistsTableData> likedArtists = const <ArtistsTableData>[],
      List<GenreSummary> genres = const <GenreSummary>[],
      List<Album> recentlyAdded = const <Album>[],
      List<Override> overrides = const <Override>[],
      Duration lastPlayedAgo = const Duration(hours: 3),
      TextDirection? direction,
      NavisShapeData? shape,
      Widget Function(BuildContext, Widget)? wrapHome,
    }) async {
      setAdaptiveTestViewport(tester, size);
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        lastPlayedAgo: lastPlayedAgo,
        shape: shape,
        wrapHome:
            wrapHome ??
            (direction == null
                ? null
                : (context, home) =>
                      Directionality(textDirection: direction, child: home)),
        appSettings: (settings ?? const AppSettingsModel.defaults()).copyWith(
          homeSectionOrder: order,
          homeSectionsHidden: _hiddenExcept(order),
        ),
        homeLikedSongs: likedSongs,
        homeLikedSongsOverride: homeLikedSongsOverride,
        likedSongs: likedSongs,
        textScaler: textScaler,
        randomShowcase: randomShowcase,
        recentlyAdded: recentlyAdded,
        recentlyPlayedAlbums: playedValue ?? AsyncData(played),
        downloadedRecentlyPlayedAlbums: AsyncData(downloaded),
        downloadedContentIds:
            downloadedIds ??
            const AsyncData((albumIds: <String>{}, artistIds: <String>{})),
        overrides: <Override>[
          playlistListProvider.overrideWithValue(
            playlistsValue ?? AsyncData(playlists),
          ),
          likedArtistsProvider.overrideWith(
            (ref) => Stream.value(likedArtists),
          ),
          // Only the request the shelf must make is answered.
          genreListProvider.overrideWith(
            (ref, request) =>
                request.sort == GenreSortOrder.songs &&
                    request.query.isEmpty &&
                    !request.downloadedOnly
                ? genres
                : throw StateError('unexpected genre request $request'),
          ),
          ...overrides,
        ],
      );
    }

    // The shared database: a second NavisDatabase trips drift's warning.
    tearDown(() async {
      await database.delete(database.playHistoryTable).go();
      await (database.delete(
        database.songsTable,
      )..where((song) => song.albumId.equals('jbi-1'))).go();
      await (database.delete(
        database.albumsTable,
      )..where((row) => row.id.equals('jbi-1'))).go();
    });

    for (final shape in <NavisShapeData>[
      NavisShapeData.square,
      NavisShapeData.soft,
    ]) {
      testWidgets('Jump Back In and Quick Pick tiles follow Corner Style '
          '(${shape.style.name})', (tester) async {
        await pump(
          tester,
          played: albums(9),
          order: const <String>[jbi, qp],
          shape: shape,
        );

        expect(
          tester.widget<Material>(find.byKey(card)).borderRadius,
          shape.lgAll,
        );
        expect(
          tester.widget<Material>(pick('album', 'a2')).borderRadius,
          shape.mdAll,
        );
      });
    }

    testWidgets('Jump Back In shows the last played album and Play queues it', (
      tester,
    ) async {
      await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
        AlbumsTableCompanion.insert(id: 'jbi-1', name: 'Jump Album'),
      ]);
      await database.libraryDao.upsertSongs(<SongsTableCompanion>[
        for (final n in <int>[1, 2])
          SongsTableCompanion.insert(
            id: 'jbi-song-$n',
            title: 'Jump song $n',
            albumId: const Value('jbi-1'),
            track: Value(n),
          ),
      ]);
      await database
          .into(database.playHistoryTable)
          .insert(
            PlayHistoryTableCompanion.insert(
              songId: 'jbi-song-1',
              playedAt: DateTime.now().subtract(
                const Duration(hours: 2, minutes: 5),
              ),
            ),
          );
      await pump(
        tester,
        played: <AlbumsTableData>[album('jbi-1', name: 'Jump Album')],
        overrides: <Override>[queueProvider.overrideWith(QueueReplaceSpy.new)],
      );

      expect(find.byKey(card), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(card),
          matching: find.text('Jump Album'),
        ),
        findsOneWidget,
      );
      expect(find.text('Played 2 hours ago'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('homeJumpBackInPlay')),
      );
      await tester.pumpAndSettle();
      final spy = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen, skipOffstage: false)),
      ).read(queueProvider.notifier) as QueueReplaceSpy;
      expect(spy.lastReplaceIds, <String>['jbi-song-1', 'jbi-song-2']);
    });

    for (final scale in <double>[1, 2]) {
      for (final direction in TextDirection.values) {
        testWidgets('Jump Back In art is a flush square slot at scale $scale '
            '($direction)', (tester) async {
          await pump(
            tester,
            played: <AlbumsTableData>[album('jbi-1', name: 'Jump Album')],
            textScaler: TextScaler.linear(scale),
            direction: direction,
            overrides: <Override>[
              coverArtShapeProvider.overrideWithValue('rounded'),
            ],
          );

          final cardRect = tester.getRect(find.byKey(card));
          final art = find.byKey(const ValueKey<String>('homeJumpBackInArt'));
          final rect = tester.getRect(art);
          expect(rect.height, cardRect.height);
          expect(rect.height, greaterThanOrEqualTo(120));
          if (scale == 1) {
            // Square: as wide as the card is tall.
            expect(rect.width, 144);
            expect(rect.height, 144);
          } else {
            // Capped at 144, centre-cropped to the taller card.
            expect(rect.width, 144);
            expect(rect.height, greaterThan(144));
          }
          expect(rect.top, cardRect.top);
          if (direction == TextDirection.ltr) {
            expect(rect.left, cardRect.left);
          } else {
            expect(rect.right, cardRect.right);
          }
          // Square art: the card's own clip draws the corners.
          final image = find.descendant(
            of: art,
            matching: find.byType(CoverArtImage),
          );
          expect(tester.getRect(image), rect);
          expect(
            tester.widget<CoverArtImage>(image).borderRadius,
            BorderRadius.zero,
          );
          expect(
            tester.widget<CoverArtImage>(image).size,
            kCoverArtStandardSize,
          );
          final material = tester.widget<Material>(find.byKey(card));
          expect(material.borderRadius, NavisRadius.lgAll);
          expect(material.clipBehavior, Clip.antiAlias);
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('Quick Picks tiles are 164 x 56 with flush art', (
      tester,
    ) async {
      await pump(
        tester,
        played: albums(9),
        order: const <String>[qp],
        // Ahem makes 'Downloaded' widen every tile; see
        // quick_picks_word_fit_test.dart for the real-font widths.
        settings: const AppSettingsModel.defaults().copyWith(
          libraryPageOrder: const <String>[hiddenDownloadedPageMarker],
        ),
      );

      final tile = tester.getSize(pick('album', 'a2'));
      expect(tile, const Size(164, 56));
      final art = find.descendant(
        of: pick('album', 'a2'),
        matching: find.byType(CoverArtImage),
      );
      expect(tester.getSize(art), const Size(56, 56));
      expect(
        tester.getTopLeft(art).dx,
        tester.getTopLeft(pick('album', 'a2')).dx,
      );
    });

    // Quick Picks art sits in a clipping chip: it fills the start edge, square,
    // and the chip's own clip draws the outer corners.
    group('Quick Picks art is flush with the chip', () {
      const kinds = <(String, String)>[
        ('album', 'a3'),
        ('liked', 'songs'),
        ('downloaded', 'downloaded'),
        ('playlist', 'p1'),
        ('playlist', 'p2'),
        ('playlist', 'p3'),
      ];

      Future<void> pumpMixed(
        WidgetTester tester, {
        double scale = 1,
        TextDirection? direction,
        String shape = 'rounded',
      }) => pump(
        tester,
        played: albums(9),
        order: const <String>[qp],
        likedSongs: <SongsTableData>[
          _songRow(id: 'l1', title: 'Liked one', albumId: 'x'),
        ],
        playlists: <PlaylistsTableData>[
          // No cover at all, a server cover and a device mosaic.
          playlist('p1'),
          const PlaylistsTableData(
            id: 'p2',
            name: 'List p2',
            coverArt: 'c-p2',
            isLocal: false,
          ),
          playlist('p3'),
        ],
        size: const Size(1800, 1000),
        textScaler: TextScaler.linear(scale),
        direction: direction,
        overrides: <Override>[
          coverArtShapeProvider.overrideWithValue(shape),
          devicePlaylistCoverArtIdsProvider.overrideWith(
            (ref) => Stream.value(<String, List<String>>{
              'p3': <String>['m1', 'm2'],
            }),
          ),
        ],
      );

      Finder artOf((String, String) kind) => find.descendant(
        of: pick(kind.$1, kind.$2),
        matching: find.byKey(const ValueKey<String>('homeQuickPickArt')),
      );

      for (final scale in <double>[1, 1.3, 2]) {
        testWidgets('fills the start, top and bottom edges at scale $scale', (
          tester,
        ) async {
          await pumpMixed(tester, scale: scale);

          for (final kind in kinds) {
            final tile = tester.getRect(pick(kind.$1, kind.$2));
            final art = tester.getRect(artOf(kind));
            expect(art.left, tile.left, reason: '$kind');
            expect(art.top, tile.top, reason: '$kind');
            expect(art.bottom, tile.bottom, reason: '$kind');
            // Square up to 72 px; past that it keeps 72 wide and crops.
            expect(
              art.width,
              moreOrLessEquals(math.min(tile.height, 72)),
              reason: '$kind',
            );
          }
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('mirrors to the right edge in RTL', (tester) async {
        await pumpMixed(tester, direction: TextDirection.rtl);

        for (final kind in kinds) {
          final tile = tester.getRect(pick(kind.$1, kind.$2));
          final art = tester.getRect(artOf(kind));
          expect(art.right, tile.right, reason: '$kind');
          expect(art.top, tile.top, reason: '$kind');
          expect(art.bottom, tile.bottom, reason: '$kind');
        }
      });

      for (final shape in <String>['square', 'rounded']) {
        testWidgets('draws square corners under $shape artwork', (
          tester,
        ) async {
          await pumpMixed(tester, shape: shape);

          for (final kind in kinds) {
            expect(
              find.descendant(
                of: artOf(kind),
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is ClipOval ||
                      (widget is ClipRRect &&
                          widget.borderRadius != BorderRadius.zero),
                ),
              ),
              findsNothing,
              reason: '$kind',
            );
            for (final box in tester.widgetList<DecoratedBox>(
              find.descendant(
                of: artOf(kind),
                matching: find.byType(DecoratedBox),
              ),
            )) {
              final decoration = box.decoration;
              if (decoration is BoxDecoration) {
                expect(
                  decoration.borderRadius ?? BorderRadius.zero,
                  BorderRadius.zero,
                  reason: '$kind',
                );
                expect(decoration.shape, BoxShape.rectangle, reason: '$kind');
              }
            }
            // The chip's own clip draws the outer corners.
            final material = tester.widget<Material>(pick(kind.$1, kind.$2));
            expect(material.borderRadius, NavisRadius.mdAll, reason: '$kind');
            expect(material.clipBehavior, Clip.antiAlias, reason: '$kind');
          }
        });
      }

      testWidgets('an album without a cover fills the same slot', (
        tester,
      ) async {
        await pump(
          tester,
          played: <AlbumsTableData>[
            for (var i = 1; i <= 9; i++)
              AlbumsTableData(
                isProvisional: false,
                isExternal: false,
                id: 'n$i',
                name: 'Album n$i',
                songsHydrated: false,
                artists: const <ArtistRef>[],
              ),
          ],
          order: const <String>[qp],
        );

        final tile = tester.getRect(pick('album', 'n2'));
        final art = tester.getRect(artOf(('album', 'n2')));
        expect(art, Rect.fromLTWH(tile.left, tile.top, 56, 56));
        expect(
          find.descendant(
            of: artOf(('album', 'n2')),
            matching: find.byType(ClipRRect),
          ),
          findsNothing,
        );
      });
    });

    // RF1-b: with every column on screen the tiles fill the phone gutters
    // (16 on both sides); with more columns than fit they stay 164 wide and
    // the next column peeks.
    testWidgets('phone Quick Picks that all fit fill the width', (
      tester,
    ) async {
      await pump(
        tester,
        played: albums(4),
        order: const <String>[qp],
        settings: const AppSettingsModel.defaults().copyWith(
          libraryPageOrder: const <String>[hiddenDownloadedPageMarker],
        ),
        size: const Size(412, 915),
      );
      expect(tester.takeException(), isNull);
      expect(anyPick(), findsNWidgets(4));
      final rects = <Rect>[
        for (final id in <String>['a1', 'a2', 'a3', 'a4'])
          tester.getRect(pick('album', id)),
      ];
      expect(rects.map((r) => r.left).reduce(math.min), 16);
      expect(
        rects.map((r) => r.right).reduce(math.max),
        moreOrLessEquals(412 - 16),
      );
    });

    testWidgets('phone Quick Picks that overflow keep 164 wide tiles', (
      tester,
    ) async {
      await pump(
        tester,
        played: albums(9),
        order: const <String>[qp],
        // Ahem makes 'Downloaded' widen every tile; see
        // quick_picks_word_fit_test.dart for the real-font widths.
        settings: const AppSettingsModel.defaults().copyWith(
          libraryPageOrder: const <String>[hiddenDownloadedPageMarker],
        ),
        size: const Size(412, 915),
      );
      expect(tester.getSize(pick('album', 'a1')).width, 164);
    });

    testWidgets('Quick Picks fit at text scale 1.3', (tester) async {
      await pump(
        tester,
        played: albums(9),
        order: const <String>[qp],
        textScaler: const TextScaler.linear(1.3),
      );

      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(pick('album', 'a2')).height,
        greaterThanOrEqualTo(56),
      );
    });

    // Test font is Ahem (every glyph 14 px wide): 'Blue Sky' is two lines in
    // the 88 px title column. A word never breaks: it scales down to 85%,
    // then ellipsizes on one line.
    group('Quick Picks titles use two lines', () {
      Future<void> pumpNamed(
        WidgetTester tester,
        String name, {
        double scale = 1,
      }) async {
        await pump(
          tester,
          played: <AlbumsTableData>[
            album('a1', name: name),
            for (var i = 2; i <= 9; i++) album('a$i'),
          ],
          order: const <String>[qp],
          // Ahem makes 'Downloaded' widen every tile; see
          // quick_picks_word_fit_test.dart for the real-font widths.
          settings: const AppSettingsModel.defaults().copyWith(
            libraryPageOrder: const <String>[hiddenDownloadedPageMarker],
          ),
          size: const Size(320, 844),
          textScaler: TextScaler.linear(scale),
        );
      }

      Finder titleOf(String name) =>
          find.descendant(of: pick('album', 'a1'), matching: find.text(name));

      testWidgets('a two-word title wraps instead of ellipsizing', (
        tester,
      ) async {
        await pumpNamed(tester, 'Blue Sky');

        expect(tester.widget<Text>(titleOf('Blue Sky')).maxLines, 2);
        expect(
          tester
              .renderObject<RenderParagraph>(titleOf('Blue Sky'))
              .didExceedMaxLines,
          isFalse,
        );
        expect(tester.getSize(pick('album', 'a1')), const Size(164, 56));
      });

      for (final scale in <double>[1.3, 2]) {
        testWidgets('the title stays inside the tile at scale $scale', (
          tester,
        ) async {
          await pumpNamed(tester, 'Blue Sky', scale: scale);

          expect(tester.takeException(), isNull);
          expect(
            tester.getRect(titleOf('Blue Sky')).bottom,
            lessThanOrEqualTo(tester.getRect(pick('album', 'a1')).bottom),
          );
          // The tile grows for two scaled lines and the grid follows it.
          final tile = tester.getSize(pick('album', 'a1')).height;
          expect(tile, greaterThan(56));
          expect(
            tester.getSize(find.byType(HomeQuickPicksGrid)).height,
            moreOrLessEquals(tile * 2 + 8),
          );
        });
      }

      testWidgets('a single word a little too wide scales down on one line', (
        tester,
      ) async {
        await pumpNamed(tester, 'Abcdefg');

        final title = tester.renderObject<RenderParagraph>(titleOf('Abcdefg'));
        expect(title.didExceedMaxLines, isFalse);
        expect(title.size.height, lessThan(30));
        expect(tester.getRect(titleOf('Abcdefg')).width, closeTo(88, 0.5));
      });

      testWidgets('a word too wide at 85% ellipsizes without breaking', (
        tester,
      ) async {
        await pumpNamed(tester, 'Abcdefghij');

        expect(tester.widget<Text>(titleOf('Abcdefghij')).maxLines, 1);
        expect(
          tester
              .renderObject<RenderParagraph>(titleOf('Abcdefghij'))
              .didExceedMaxLines,
          isTrue,
        );
      });

      testWidgets('a 60-char single word ellipsizes on one line at 2.0', (
        tester,
      ) async {
        final long = 'W' * 60;
        await pumpNamed(tester, long, scale: 2);

        expect(tester.takeException(), isNull);
        expect(
          tester.renderObject<RenderParagraph>(titleOf(long)).didExceedMaxLines,
          isTrue,
        );
      });
    });

    test('tile gradients use six distinct hues and are stable per key', () {
      final hues = <int>{
        for (var i = 0; i < 6; i++)
          (homeTileGradient(String.fromCharCode(0x30 + i)).colors.first
              .toARGB32()),
      };
      expect(hues, hasLength(6));
      expect(
        homeTileGradient('Rock').colors.first,
        homeTileGradient('Rock').colors.first,
      );
    });

    testWidgets('Recently Played does not repeat the Jump Back In album', (
      tester,
    ) async {
      await pump(tester, played: albums(3), order: const <String>[jbi, recent]);

      expect(find.byKey(card), findsOneWidget);
      expect(find.text('Album a1'), findsOneWidget);
      expect(find.byType(AlbumCard), findsNWidgets(2));
      expect(find.text('Album a2'), findsOneWidget);
    });

    // ---- Welcome-back card (OW1a) ----

    const dismissKey = ValueKey<String>('homeJumpBackInDismiss');
    Finder recentAlbum(String id) => find.descendant(
      of: find.byType(AlbumCard),
      matching: find.text('Album $id'),
    );

    testWidgets('a play 10 minutes ago hides the card and gives album 1 back', (
      tester,
    ) async {
      await pump(
        tester,
        played: albums(9),
        lastPlayedAgo: const Duration(minutes: 10),
      );

      expect(find.byKey(card), findsNothing);
      expect(pick('album', 'a1'), findsOneWidget);
      expect(recentAlbum('a1'), findsOneWidget);
    });

    testWidgets('the loaded album is skipped: card, Quick Picks and Recently '
        'Played exclude exactly the card album', (tester) async {
      await pump(
        tester,
        played: albums(9),
        overrides: <Override>[_albumOneLoaded],
      );

      expect(
        find.descendant(of: find.byKey(card), matching: find.text('Album a2')),
        findsOneWidget,
      );
      expect(pick('album', 'a1'), findsOneWidget);
      expect(pick('album', 'a2'), findsNothing);
      expect(recentAlbum('a1'), findsOneWidget);
      expect(recentAlbum('a2'), findsNothing);
    });

    testWidgets('only the loaded album played: the card hides', (tester) async {
      await pump(
        tester,
        played: albums(1),
        order: const <String>[jbi, recent],
        overrides: <Override>[_albumOneLoaded],
      );

      // No card, so Recently Played keeps the album.
      expect(find.byKey(card), findsNothing);
      expect(recentAlbum('a1'), findsOneWidget);
    });

    testWidgets('the close button dismisses the card', (tester) async {
      await pump(tester, played: albums(9), size: const Size(1400, 1000));
      expect(pick('album', 'a1'), findsNothing);

      // The label FP1's capture harness taps by.
      expect(find.byTooltip('Dismiss'), findsOneWidget);
      await tester.tap(find.byKey(dismissKey));
      await tester.pumpAndSettle();

      expect(find.byKey(card), findsNothing);
      expect(pick('album', 'a1'), findsOneWidget);
      expect(recentAlbum('a1'), findsOneWidget);
    });

    testWidgets('swiping the card away dismisses it', (tester) async {
      await pump(tester, played: albums(9), size: const Size(1400, 1000));

      await tester.drag(find.byKey(card), const Offset(600, 0));
      await tester.pumpAndSettle();

      expect(find.byKey(card), findsNothing);
      expect(pick('album', 'a1'), findsOneWidget);
    });

    testWidgets('with Jump Back In hidden Recently Played keeps the album', (
      tester,
    ) async {
      await pump(tester, played: albums(3), order: const <String>[recent]);

      expect(find.byKey(card), findsNothing);
      expect(find.byType(AlbumCard), findsNWidgets(3));
    });

    testWidgets(
      'one played album fills Jump Back In and hides Recently Played',
      (tester) async {
        await pump(
          tester,
          played: albums(1),
          order: const <String>[jbi, recent],
        );

        expect(find.byKey(card), findsOneWidget);
        expect(find.byType(NavisSectionHeader), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('home-gap-$recent')),
          findsNothing,
        );
      },
    );

    testWidgets('Jump Back In with no plays hides', (tester) async {
      await pump(tester, played: const <AlbumsTableData>[]);

      expect(find.byKey(card), findsNothing);
      expect(find.byType(NavisSectionHeader), findsNothing);
      expect(find.byKey(const ValueKey<String>('home-gap-$jbi')), findsNothing);
    });

    testWidgets('Liked filter picks the most recent starred album', (
      tester,
    ) async {
      final star = DateTime.utc(2026, 1, 1);
      await pump(
        tester,
        played: <AlbumsTableData>[
          album('a1'),
          album('a2', starred: star),
          album('a3', starred: star),
        ],
        order: const <String>[jbi, recent],
      );
      await tester.tap(find.byIcon(Icons.favorite_border_rounded));
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: find.byKey(card), matching: find.text('Album a2')),
        findsOneWidget,
      );
      expect(find.text('Album a1'), findsNothing);
      expect(find.byType(AlbumCard), findsOneWidget);
    });

    testWidgets('Downloaded filter picks the most recent downloaded album', (
      tester,
    ) async {
      await pump(
        tester,
        played: albums(3),
        order: const <String>[jbi, recent],
        downloaded: <AlbumsTableData>[album('a3'), album('a2')],
      );
      await tester.tap(find.byIcon(Icons.download_rounded));
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: find.byKey(card), matching: find.text('Album a3')),
        findsOneWidget,
      );
      expect(find.byType(AlbumCard), findsOneWidget);
    });

    testWidgets('Downloaded filter shimmers while download ids load', (
      tester,
    ) async {
      await pump(
        tester,
        played: albums(3),
        order: const <String>[jbi, recent],
        downloadedIds:
            const AsyncLoading<
              ({Set<String> albumIds, Set<String> artistIds})
            >(),
      );
      await tester.tap(find.byIcon(Icons.download_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Both sections keep their header and shimmer instead of hiding.
      expect(find.byType(NavisSectionHeader), findsNWidgets(2));
      expect(find.byKey(card), findsNothing);
    });

    testWidgets(
      'Quick Picks: liked, own playlists, then albums without Jump Back In',
      (tester) async {
        await pump(
          tester,
          played: albums(9),
          likedSongs: <SongsTableData>[
            _songRow(id: 'l1', title: 'Liked one', albumId: 'x'),
          ],
          playlists: <PlaylistsTableData>[
            for (final id in <String>['p1', 'p2', 'p3', 'p4']) playlist(id),
          ],
          size: const Size(1400, 1000),
        );

        expect(pick('liked', 'songs'), findsOneWidget);
        expect(
          <Finder>[
            pick('playlist', 'p1'),
            pick('playlist', 'p2'),
            pick('playlist', 'p3'),
          ].every((finder) => finder.evaluate().length == 1),
          isTrue,
        );
        expect(pick('playlist', 'p4'), findsNothing);
        expect(pick('album', 'a1'), findsNothing);
        expect(pick('album', 'a2'), findsOneWidget);
        expect(anyPick(), findsNWidgets(8));
      },
    );

    testWidgets(
      'Quick Picks keeps the Jump Back In album when that is hidden',
      (tester) async {
        await pump(
          tester,
          played: albums(9),
          order: const <String>[qp],
          size: const Size(1400, 1000),
        );

        expect(pick('album', 'a1'), findsOneWidget);
        expect(anyPick(), findsNWidgets(8));
      },
    );

    testWidgets('Quick Picks with fewer than four tiles hides whole', (
      tester,
    ) async {
      // Three albums after the Jump Back In one is removed (Downloaded, off
      // here, would make the fourth).
      await pump(
        tester,
        played: albums(4),
        settings: const AppSettingsModel.defaults().copyWith(
          libraryPageOrder: const <String>[hiddenDownloadedPageMarker],
        ),
      );

      expect(find.byKey(const ValueKey<String>('home-gap-$qp')), findsNothing);
      expect(anyPick(), findsNothing);
      expect(find.text('Quick Picks'), findsNothing);
    });

    testWidgets('Quick Picks offers Downloaded and it opens that page', (
      tester,
    ) async {
      final router = _RecordingRouter();
      await pump(
        tester,
        played: albums(9),
        order: const <String>[qp],
        size: const Size(1400, 1000),
        wrapHome: (context, home) =>
            InheritedGoRouter(goRouter: router, child: home),
      );

      expect(pick('downloaded', 'downloaded'), findsOneWidget);
      expect(
        find.descendant(
          of: pick('downloaded', 'downloaded'),
          matching: find.text('Downloaded'),
        ),
        findsOneWidget,
      );

      await tester.tap(pick('downloaded', 'downloaded'));
      await tester.pumpAndSettle();

      expect(router.went, <String>[
        AppRoutes.librarySection(LibrarySection.downloaded.name),
      ]);
    });

    testWidgets('Quick Picks leaves out Downloaded while its page is off', (
      tester,
    ) async {
      await pump(
        tester,
        played: albums(9),
        order: const <String>[qp],
        settings: const AppSettingsModel.defaults().copyWith(
          libraryPageOrder: const <String>[hiddenDownloadedPageMarker],
        ),
        size: const Size(1400, 1000),
      );

      expect(pick('downloaded', 'downloaded'), findsNothing);
      expect(anyPick(), findsNWidgets(8));
    });

    testWidgets(
      'Quick Picks leaves out Liked Songs and playlists of hidden pages',
      (tester) async {
        await pump(
          tester,
          played: albums(9),
          settings: const AppSettingsModel.defaults().copyWith(
            showLikedPage: false,
            showPlaylistsPage: false,
          ),
          likedSongs: <SongsTableData>[
            _songRow(id: 'l1', title: 'Liked one', albumId: 'x'),
          ],
          playlists: <PlaylistsTableData>[playlist('p1')],
          size: const Size(1400, 1000),
        );

        expect(pick('liked', 'songs'), findsNothing);
        expect(pick('playlist', 'p1'), findsNothing);
        expect(anyPick(), findsNWidgets(8));
      },
    );

    for (final (name, icon) in <(String, IconData)>[
      ('Liked', Icons.favorite_border_rounded),
      ('Downloaded', Icons.download_rounded),
    ]) {
      testWidgets('Quick Picks hides under the $name filter', (tester) async {
        final star = DateTime.utc(2026, 1, 1);
        await pump(
          tester,
          played: <AlbumsTableData>[
            for (var i = 1; i <= 9; i++) album('a$i', starred: star),
          ],
          downloaded: albums(9),
          downloadedIds: AsyncData((
            albumIds: <String>{for (var i = 1; i <= 9; i++) 'a$i'},
            artistIds: const <String>{},
          )),
        );
        expect(anyPick(), findsWidgets);

        await tester.tap(find.byIcon(icon));
        await tester.pumpAndSettle();

        expect(anyPick(), findsNothing);
        expect(find.text('Quick Picks'), findsNothing);
      });
    }

    testWidgets('Quick Picks shimmers while its sources load', (tester) async {
      await pump(
        tester,
        played: albums(9),
        order: const <String>[qp],
        playedValue: const AsyncLoading<List<AlbumsTableData>>(),
      );

      expect(find.text('Quick Picks'), findsOneWidget);
      expect(anyPick(), findsNothing);
    });

    for (final (name, liked, playlists)
        in <(String, Override?, AsyncValue<List<PlaylistsTableData>>?)>[
          (
            'liked songs',
            homeLikedSongsProvider.overrideWithValue(
              const AsyncLoading<List<SongsTableData>>(),
            ),
            null,
          ),
          ('playlists', null, const AsyncLoading<List<PlaylistsTableData>>()),
        ]) {
      testWidgets('Quick Picks keeps its shimmer while $name load', (
        tester,
      ) async {
        await pump(
          tester,
          played: albums(9),
          order: const <String>[qp],
          homeLikedSongsOverride: liked,
          playlistsValue: playlists,
        );

        expect(find.text('Quick Picks'), findsOneWidget);
        expect(anyPick(), findsNothing);
        expect(find.text('Retry'), findsNothing);
      });
    }

    testWidgets('Quick Picks error shows Retry that invalidates the source', (
      tester,
    ) async {
      var runs = 0;
      await pump(
        tester,
        played: albums(9),
        order: const <String>[qp],
        homeLikedSongsOverride: homeLikedSongsProvider.overrideWith((ref) {
          runs++;
          return runs == 1
              ? Stream<List<SongsTableData>>.error(StateError('boom'))
              : Stream<List<SongsTableData>>.value(const <SongsTableData>[]);
        }),
      );
      await tester.pumpAndSettle();

      expect(anyPick(), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Retry'));
      await tester.pumpAndSettle();

      expect(runs, 2);
      expect(find.text('Retry'), findsNothing);
      expect(anyPick(), findsWidgets);
    });

    testWidgets('Jump Back In error shows Retry', (tester) async {
      await pump(
        tester,
        played: const <AlbumsTableData>[],
        order: const <String>[jbi],
        playedValue: AsyncError<List<AlbumsTableData>>(
          StateError('boom'),
          StackTrace.empty,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(card), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
    });

    testWidgets('Downloaded filter shows an error when the ids fail to load', (
      tester,
    ) async {
      await pump(
        tester,
        played: albums(3),
        order: const <String>[jbi, recent],
        downloadedIds:
            AsyncError<({Set<String> albumIds, Set<String> artistIds})>(
              StateError('boom'),
              StackTrace.empty,
            ),
      );
      await tester.tap(find.byIcon(Icons.download_rounded));
      await tester.pumpAndSettle();

      // Jump Back In and Recently Played both offer Retry, not a shimmer.
      expect(find.widgetWithText(FilledButton, 'Retry'), findsNWidgets(2));
      expect(find.byKey(card), findsNothing);
    });

    testWidgets('gaps: first uses firstGap, then 32 within pick-up, 48 after', (
      tester,
    ) async {
      await pump(
        tester,
        played: albums(9),
        order: const <String>[jbi, qp, HomeSectionIds.randomAlbums],
        randomShowcase: const <HomeRandomShowcaseItem>[
          HomeRandomShowcaseAlbum(
            id: 'rand-1',
            name: 'Random One',
            artist: 'Random Artist',
            coverArtId: 'cover-rand-1',
            source: HomeRandomShowcaseSource.serverRandom,
          ),
        ],
      );

      expect(gapOf(tester, jbi), lessThan(32));
      expect(gapOf(tester, qp), 32);
      expect(gapOf(tester, HomeSectionIds.randomAlbums), 48);
    });

    testWidgets('text scale 1.3 at 390 does not overflow card or tiles', (
      tester,
    ) async {
      await pump(
        tester,
        played: <AlbumsTableData>[
          album(
            'a1',
            name: 'An extremely long album title that must ellipsize',
          ),
          for (var i = 2; i <= 9; i++)
            album('a$i', name: 'Another quite long album title number $i'),
        ],
        likedSongs: <SongsTableData>[
          _songRow(id: 'l1', title: 'Liked one', albumId: 'x'),
        ],
        playlists: <PlaylistsTableData>[playlist('p1')],
        textScaler: const TextScaler.linear(1.3),
      );

      expect(find.byKey(card), findsOneWidget);
      expect(anyPick(), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    ArtistsTableData artist(String id, {String? name}) => ArtistsTableData(
      isProvisional: false,
      isExternal: false,
      id: id,
      name: name ?? 'Artist $id',
      albumCount: 1,
    );

    GenreSummary genre(String key, int songs) => GenreSummary(
      key: key,
      name: 'Genre $key',
      songCount: songs,
      albumCount: 1,
    );

    const artistsId = HomeSectionIds.yourArtists;
    const genresId = HomeSectionIds.browseByGenre;

    Finder genreTile(String key) =>
        find.byKey(ValueKey<String>('homeGenre-$key'));

    Finder anyGenre() => find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('homeGenre-'),
    );

    for (final shape in <NavisShapeData>[
      NavisShapeData.square,
      NavisShapeData.soft,
    ]) {
      testWidgets('genre tiles follow Corner Style (${shape.style.name})', (
        tester,
      ) async {
        await pump(
          tester,
          played: const <AlbumsTableData>[],
          order: const <String>[genresId],
          genres: <GenreSummary>[genre('g0', 10)],
          shape: shape,
        );

        expect(
          tester.widget<ClipRRect>(genreTile('g0')).borderRadius,
          shape.mdAll,
        );
        expect(
          tester
              .widget<InkWell>(
                find.descendant(
                  of: genreTile('g0'),
                  matching: find.byType(InkWell),
                ),
              )
              .borderRadius,
          shape.mdAll,
        );
      });
    }

    testWidgets('genre tiles are 72 tall with white text on a gradient', (
      tester,
    ) async {
      await pump(
        tester,
        played: const <AlbumsTableData>[],
        order: const <String>[genresId],
        genres: <GenreSummary>[
          for (var i = 0; i < 4; i++)
            GenreSummary(
              key: 'g$i',
              name: 'Genre $i',
              songCount: 10,
              albumCount: 1,
            ),
        ],
      );

      final tile = genreTile('g0');
      expect(tester.getSize(tile).height, 72);
      final text = tester.widget<Text>(
        find.descendant(of: tile, matching: find.text('Genre 0')),
      );
      expect(text.style?.color, Colors.white);
      expect(
        (tester
                    .widget<DecoratedBox>(
                      find.descendant(
                        of: tile,
                        matching: find.byType(DecoratedBox),
                      ),
                    )
                    .decoration
                as BoxDecoration)
            .gradient,
        isA<LinearGradient>(),
      );
    });

    testWidgets('Your Artists shows liked artists in a fixed-width row', (
      tester,
    ) async {
      await pump(
        tester,
        played: const <AlbumsTableData>[],
        order: const <String>[artistsId],
        likedArtists: <ArtistsTableData>[
          for (var i = 1; i <= 25; i++) artist('r$i', name: 'Riff $i'),
        ],
      );

      expect(find.text('Your Artists'), findsOneWidget);
      expect(find.text('Riff 1'), findsOneWidget);
      expect(find.text('Riff 2'), findsOneWidget);
      // Fixed item width, so ArtistCard.grid's Expanded has a bounded cell.
      expect(tester.getSize(find.byType(ArtistCard).first).width, 96);
      // The row is capped at 20 artists (the rest are lazily off screen, so
      // scroll to the end to find the last one).
      await tester.dragUntilVisible(
        find.text('Riff 20'),
        find
            .ancestor(
              of: find.byType(ArtistCard).first,
              matching: find.byType(Scrollable),
            )
            .first,
        const Offset(-300, 0),
      );
      expect(find.text('Riff 21'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Your Artists follows the Artist Card Shape setting', (
      tester,
    ) async {
      await pump(
        tester,
        played: const <AlbumsTableData>[],
        order: const <String>[artistsId],
        settings: const AppSettingsModel.defaults().copyWith(
          artistCardShape: 'square',
        ),
        likedArtists: <ArtistsTableData>[artist('r1')],
      );

      final decoration = tester
          .widgetList<DecoratedBox>(
            find.descendant(
              of: find.byType(ArtistCard),
              matching: find.byType(DecoratedBox),
            ),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .toList();
      expect(decoration.any((d) => d.shape == BoxShape.circle), isFalse);
    });

    testWidgets('Your Artists hides under the Downloaded filter', (
      tester,
    ) async {
      await pump(
        tester,
        played: const <AlbumsTableData>[],
        order: const <String>[artistsId],
        likedArtists: <ArtistsTableData>[artist('r1')],
      );
      expect(find.byType(ArtistCard), findsOneWidget);

      await tester.tap(find.byIcon(Icons.download_rounded));
      await tester.pumpAndSettle();

      expect(find.byType(ArtistCard), findsNothing);
      expect(find.text('Your Artists'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('home-gap-$artistsId')),
        findsNothing,
      );
    });

    testWidgets('Your Artists hides when none are liked', (tester) async {
      await pump(
        tester,
        played: const <AlbumsTableData>[],
        order: const <String>[artistsId],
      );

      expect(find.text('Your Artists'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('home-gap-$artistsId')),
        findsNothing,
      );
    });

    testWidgets('Browse by Genre shows the top 12 genres by songs', (
      tester,
    ) async {
      await pump(
        tester,
        played: const <AlbumsTableData>[],
        order: const <String>[genresId],
        size: const Size(2200, 900),
        genres: <GenreSummary>[
          for (var i = 1; i <= 15; i++) genre('g$i', 100 - i),
        ],
      );

      expect(find.text('Browse by Genre'), findsOneWidget);
      expect(anyGenre(), findsNWidgets(12));
      expect(genreTile('g1'), findsOneWidget);
      expect(genreTile('g12'), findsOneWidget);
      expect(genreTile('g13'), findsNothing);
      // The same "N songs" line as the Genres page.
      expect(find.text('99 songs'), findsOneWidget);
    });

    testWidgets('Browse by Genre hides when there are no genres', (
      tester,
    ) async {
      await pump(
        tester,
        played: const <AlbumsTableData>[],
        order: const <String>[genresId],
      );

      expect(find.text('Browse by Genre'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('home-gap-$genresId')),
        findsNothing,
      );
    });

    for (final (name, icon) in <(String, IconData)>[
      ('Liked', Icons.favorite_border_rounded),
      ('Downloaded', Icons.download_rounded),
    ]) {
      testWidgets('Browse by Genre hides under the $name filter', (
        tester,
      ) async {
        await pump(
          tester,
          played: const <AlbumsTableData>[],
          order: const <String>[genresId],
          genres: <GenreSummary>[genre('rock', 10)],
        );
        expect(genreTile('rock'), findsOneWidget);

        await tester.tap(find.byIcon(icon));
        await tester.pumpAndSettle();

        expect(anyGenre(), findsNothing);
        expect(find.text('Browse by Genre'), findsNothing);
      });
    }

    // These two fail without the page gate in HomeScreen._buildHome.
    testWidgets('Artists page off removes Your Artists and its gap', (
      tester,
    ) async {
      Future<void> pumpWith({required bool artistsPage}) => pump(
        tester,
        played: albums(3),
        order: const <String>[jbi, artistsId],
        settings: const AppSettingsModel.defaults().copyWith(
          showArtistsPage: artistsPage,
        ),
        likedArtists: <ArtistsTableData>[artist('r1')],
      );

      await pumpWith(artistsPage: true);
      expect(find.text('Your Artists'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('home-gap-$artistsId')),
        findsOneWidget,
      );

      await pumpWith(artistsPage: false);
      expect(find.text('Your Artists'), findsNothing);
      expect(find.byType(ArtistCard), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('home-gap-$artistsId')),
        findsNothing,
      );
      expect(find.byKey(card), findsOneWidget);

      await pumpWith(artistsPage: true);
      expect(find.text('Your Artists'), findsOneWidget);
    });

    testWidgets('Genres page off removes Browse by Genre and its gap', (
      tester,
    ) async {
      Future<void> pumpWith({required bool genresPage}) => pump(
        tester,
        played: albums(3),
        order: const <String>[jbi, genresId],
        settings: const AppSettingsModel.defaults().copyWith(
          showGenresPage: genresPage,
        ),
        genres: <GenreSummary>[genre('rock', 10)],
      );

      await pumpWith(genresPage: true);
      expect(find.text('Browse by Genre'), findsOneWidget);
      expect(genreTile('rock'), findsOneWidget);

      await pumpWith(genresPage: false);
      expect(find.text('Browse by Genre'), findsNothing);
      expect(anyGenre(), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('home-gap-$genresId')),
        findsNothing,
      );

      await pumpWith(genresPage: true);
      expect(find.text('Browse by Genre'), findsOneWidget);
    });

    testWidgets(
      'gaps: Your Artists to Browse 48, Browse to Recently Added 48',
      (tester) async {
        await pump(
          tester,
          played: const <AlbumsTableData>[],
          order: const <String>[
            artistsId,
            genresId,
            HomeSectionIds.recentlyAdded,
          ],
          likedArtists: <ArtistsTableData>[artist('r1')],
          genres: <GenreSummary>[genre('rock', 10)],
          recentlyAdded: const <Album>[Album(id: 'ra1', name: 'Added One')],
        );

        // The first section uses firstGap, not the 32 or 48 of a later one.
        expect(gapOf(tester, artistsId), lessThan(32));
        expect(gapOf(tester, genresId), 48);
        expect(gapOf(tester, HomeSectionIds.recentlyAdded), 48);
      },
    );

    testWidgets('text scale 1.3 at 390 does not overflow artists or genres', (
      tester,
    ) async {
      await pump(
        tester,
        played: const <AlbumsTableData>[],
        order: const <String>[artistsId, genresId],
        likedArtists: <ArtistsTableData>[
          artist('r1', name: 'An artist with a really long name indeed'),
          artist('r2'),
        ],
        genres: <GenreSummary>[
          GenreSummary(
            key: 'long',
            name: 'An extremely long genre name that must ellipsize',
            songCount: 12345,
            albumCount: 3,
          ),
          genre('rock', 1),
        ],
        textScaler: const TextScaler.linear(1.3),
      );

      expect(find.byType(ArtistCard), findsWidgets);
      expect(genreTile('long'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
  group('Home shelves (Made for You, By Decade, Radio, On This Day)', () {
    const madeForYou = HomeSectionIds.madeForYou;
    const byDecade = HomeSectionIds.byDecade;
    const radio = HomeSectionIds.radio;
    const onThisDay = HomeSectionIds.onThisDay;
    const likedIcon = Icons.favorite_border_rounded;
    const downloadIcon = Icons.download_rounded;

    ListenBrainzDiscoverPlaylist weekly({int tracks = 2}) =>
        ListenBrainzDiscoverPlaylist(
          playlist: const ListenBrainzPlaylist(
            identifier: 'jams',
            title: 'Weekly Jams for alice',
            sourcePatch: 'weekly-jams',
            tracks: <ListenBrainzPlaylistTrack>[],
          ),
          recommendations: <ListenBrainzResolvedRecommendation>[
            for (var i = 0; i < tracks; i++)
              ListenBrainzResolvedRecommendation(
                track: ListenBrainzPlaylistTrack(title: 'T$i'),
                status: ListenBrainzRecommendationMatchStatus.pending,
              ),
          ],
        );

    AlbumsTableData albumIn(
      String id,
      int year, {
      String? artist,
      int? plays,
    }) => AlbumsTableData(
      isProvisional: false,
      isExternal: false,
      id: id,
      name: 'Album $id',
      artistName: artist ?? 'Artist $id',
      year: year,
      playCount: plays,
      coverArt: 'cover-$id',
      songsHydrated: false,
      artists: const <ArtistRef>[],
    );

    InternetRadioStation station(String id, [String? name]) =>
        InternetRadioStation(
          id: id,
          name: name ?? 'Station $id',
          streamUrl: 'https://radio.example/$id',
        );

    double gapOf(WidgetTester tester, String id) => tester
        .widget<Padding>(find.byKey(ValueKey<String>('home-gap-$id')))
        .padding
        .resolve(TextDirection.ltr)
        .top;

    Finder gapKey(String id) => find.byKey(ValueKey<String>('home-gap-$id'));

    // The requests the decade providers received.
    final decadeKeys = <HomeDecadeFilters>[];
    final inDecadeKeys = <HomeDecadeAlbumsKey>[];

    late _RadioHandler handler;
    setUp(() {
      decadeKeys.clear();
      inDecadeKeys.clear();
      handler = _RadioHandler();
    });

    Future<void> pump(
      WidgetTester tester, {
      required List<String> order,
      String? playingStationId,
      AppSettingsModel? settings,
      Size size = const Size(390, 1800),
      TextScaler? textScaler,
      List<PlaylistLibraryItem> madeItems = const <PlaylistLibraryItem>[],
      List<({int decade, int count})> decades = const [],
      Map<int, List<AlbumsTableData>> inDecade =
          const <int, List<AlbumsTableData>>{},
      Stream<List<({int decade, int count})>>? decadeStream,
      List<({int decade, int count})> Function(HomeDecadeFilters)? decadesFor,
      List<InternetRadioStation> server = const <InternetRadioStation>[],
      List<InternetRadioStation> local = const <InternetRadioStation>[],
      Object? serverError,
      List<({SongsTableData song, DateTime playedAt})> onThisDayRows = const [],
      Set<String> downloadedSongIds = const <String>{},
      List<AlbumsTableData> played = const <AlbumsTableData>[],
      List<Album> recentlyAdded = const <Album>[],
      List<HomeRandomShowcaseItem> randomShowcase =
          const <HomeRandomShowcaseItem>[],
      List<Override> overrides = const <Override>[],
      Widget Function(BuildContext context, Widget home)? wrapHome,
      Duration lastPlayedAgo = const Duration(hours: 3),
      NavisShapeData? shape,
    }) async {
      setAdaptiveTestViewport(tester, size);
      await _pumpHomeWithAppSettings(
        tester,
        database: database,
        lastPlayedAgo: lastPlayedAgo,
        shape: shape,
        appSettings: (settings ?? const AppSettingsModel.defaults()).copyWith(
          homeSectionOrder: order,
          homeSectionsHidden: _hiddenExcept(order),
        ),
        textScaler: textScaler,
        recentlyAdded: recentlyAdded,
        randomShowcase: randomShowcase,
        recentlyPlayedAlbums: AsyncData(played),
        downloadedSongIds: downloadedSongIds,
        wrapHome: wrapHome,
        shelfOverrides: <Override>[
          playlistLibraryItemsProvider.overrideWithValue(AsyncData(madeItems)),
          homeAlbumDecadesProvider.overrideWith((ref, key) {
            decadeKeys.add(key);
            return decadeStream ??
                Stream.value(decadesFor == null ? decades : decadesFor(key));
          }),
          homeAlbumsInDecadeProvider.overrideWith((ref, key) {
            inDecadeKeys.add(key);
            return Stream.value(inDecade[key.decade] ?? const []);
          }),
          radioStationsProvider.overrideWith((ref) async {
            if (serverError != null) throw serverError;
            return server;
          }),
          localRadioStationsProvider.overrideWith((ref) => Stream.value(local)),
          homeOnThisDayProvider.overrideWith(
            (ref) => Stream.value(onThisDayRows),
          ),
        ],
        overrides: <Override>[
          currentRadioStationIdProvider.overrideWithValue(playingStationId),
          audioHandlerProvider.overrideWithValue(handler),
          queueProvider.overrideWith(QueueReplaceSpy.new),
          ...overrides,
        ],
      );
    }

    // ---- Made for You ----

    testWidgets('Made for You shows the weekly mix and Trending, not '
        'playlists', (tester) async {
      await pump(
        tester,
        order: const <String>[madeForYou],
        madeItems: <PlaylistLibraryItem>[
          PlaylistLibraryItem.virtual(weekly()),
          const PlaylistLibraryItem.trending(<ResolvedArtistTopTrack>[
            ResolvedArtistTopTrack(rank: 1, title: 'One', artist: 'A'),
            ResolvedArtistTopTrack(rank: 2, title: 'Two', artist: 'B'),
            ResolvedArtistTopTrack(rank: 3, title: 'Three', artist: 'C'),
          ]),
          PlaylistLibraryItem.normal(
            const PlaylistsTableData(id: 'p1', name: 'Mine', isLocal: true),
          ),
        ],
      );

      expect(find.text('Made for You'), findsOneWidget);
      expect(find.text('Weekly Jams'), findsOneWidget);
      expect(find.text('ListenBrainz • 2 songs'), findsOneWidget);
      expect(find.text('Trending Now'), findsOneWidget);
      expect(find.text('Deezer chart • 3 songs'), findsOneWidget);
      expect(find.text('Mine'), findsNothing);
      expect(find.text('See All'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Made for You skips Trending until its chart has songs', (
      tester,
    ) async {
      await pump(
        tester,
        order: const <String>[madeForYou],
        madeItems: const <PlaylistLibraryItem>[
          PlaylistLibraryItem.trending(null),
          PlaylistLibraryItem.trending(<ResolvedArtistTopTrack>[]),
        ],
      );
      expect(find.text('Made for You'), findsNothing);
      expect(gapKey(madeForYou), findsNothing);
    });

    testWidgets('Made for You hides when empty and under both filters', (
      tester,
    ) async {
      await pump(tester, order: const <String>[madeForYou]);
      expect(find.text('Made for You'), findsNothing);
      expect(gapKey(madeForYou), findsNothing);

      await pump(
        tester,
        order: const <String>[madeForYou],
        madeItems: <PlaylistLibraryItem>[PlaylistLibraryItem.virtual(weekly())],
      );
      expect(find.text('Weekly Jams'), findsOneWidget);
      await tester.tap(find.byIcon(likedIcon));
      await tester.pumpAndSettle();
      expect(find.text('Made for You'), findsNothing);
      await tester.tap(find.byIcon(Icons.favorite_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Weekly Jams'), findsOneWidget);
      await tester.tap(find.byIcon(downloadIcon));
      await tester.pumpAndSettle();
      expect(find.text('Made for You'), findsNothing);
      expect(gapKey(madeForYou), findsNothing);
    });

    testWidgets('Made for You cards open the weekly page and Trending', (
      tester,
    ) async {
      final router = _RecordingRouter();
      await pump(
        tester,
        order: const <String>[madeForYou],
        madeItems: <PlaylistLibraryItem>[
          PlaylistLibraryItem.virtual(weekly()),
          const PlaylistLibraryItem.trending(<ResolvedArtistTopTrack>[
            ResolvedArtistTopTrack(rank: 1, title: 'One', artist: 'A'),
          ]),
        ],
        wrapHome: (context, home) =>
            InheritedGoRouter(goRouter: router, child: home),
      );

      await tester.tap(find.text('Weekly Jams'));
      await tester.pumpAndSettle();
      expect(router.pushed, <String>[
        AppRoutes.listenBrainzWeekly('weekly-jams'),
      ]);

      // The wide cards leave Trending peeking at the phone's edge.
      await tester.ensureVisible(find.text('Trending Now'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Trending Now'));
      await tester.pumpAndSettle();
      expect(router.pushed.last, AppRoutes.trending);
    });

    // ---- By Decade ----

    final threeDecades = <({int decade, int count})>[
      (decade: 2000, count: 3),
      (decade: 2010, count: 5),
      (decade: 2020, count: 1),
    ];

    testWidgets('By Decade defaults to the biggest decade and switches on a '
        'chip', (tester) async {
      await pump(
        tester,
        order: const <String>[byDecade],
        decades: threeDecades,
        inDecade: <int, List<AlbumsTableData>>{
          2000: <AlbumsTableData>[albumIn('old', 2004)],
          2010: <AlbumsTableData>[albumIn('mid', 2014, artist: 'Marisol')],
        },
      );

      expect(find.text('From the 2010s'), findsOneWidget);
      for (final decade in <int>[2000, 2010, 2020]) {
        expect(
          find.byKey(ValueKey<String>('homeDecadeChip-$decade')),
          findsOneWidget,
        );
      }
      expect(find.text('Album mid'), findsOneWidget);
      expect(find.text('Marisol • 2014'), findsOneWidget);
      expect(find.text('Album old'), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey<String>('homeDecadeChip-2000')),
      );
      await tester.pumpAndSettle();

      expect(find.text('From the 2000s'), findsOneWidget);
      expect(find.text('Album old'), findsOneWidget);
      expect(find.text('Album mid'), findsNothing);
    });

    testWidgets('the selected decade chip is fully visible at 390', (
      tester,
    ) async {
      await pump(
        tester,
        order: const <String>[byDecade],
        decades: <({int decade, int count})>[
          for (var d = 1900; d <= 2010; d += 10) (decade: d, count: 1),
          (decade: 2020, count: 9),
        ],
      );
      await tester.pumpAndSettle();

      final chip = tester.getRect(
        find.byKey(const ValueKey<String>('homeDecadeChip-2020')),
      );
      expect(chip.left, greaterThanOrEqualTo(0));
      expect(chip.right, lessThanOrEqualTo(390));
    });

    testWidgets('By Decade forgets a chip whose decade left the list', (
      tester,
    ) async {
      await pump(
        tester,
        order: const <String>[byDecade],
        decadesFor: (key) => key.likedOnly
            ? const <({int decade, int count})>[(decade: 2000, count: 1)]
            : threeDecades,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('homeDecadeChip-2020')),
      );
      await tester.pumpAndSettle();
      expect(find.text('From the 2020s'), findsOneWidget);

      await tester.tap(find.byIcon(likedIcon));
      await tester.pumpAndSettle();
      expect(find.text('From the 2000s'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.favorite_rounded));
      await tester.pumpAndSettle();
      // Back to the biggest decade, not the 2020 picked earlier.
      expect(find.text('From the 2010s'), findsOneWidget);
    });

    testWidgets('By Decade ties go to the newest decade', (tester) async {
      await pump(
        tester,
        order: const <String>[byDecade],
        decades: <({int decade, int count})>[
          (decade: 1990, count: 4),
          (decade: 2010, count: 4),
          (decade: 2000, count: 1),
        ],
      );
      expect(find.text('From the 2010s'), findsOneWidget);
    });

    testWidgets('By Decade with one decade still shows one chip', (
      tester,
    ) async {
      await pump(
        tester,
        order: const <String>[byDecade],
        decades: <({int decade, int count})>[(decade: 1980, count: 2)],
        inDecade: <int, List<AlbumsTableData>>{
          1980: <AlbumsTableData>[albumIn('x', 1985)],
        },
      );
      expect(find.text('From the 1980s'), findsOneWidget);
      expect(find.text('Album x'), findsOneWidget);
    });

    testWidgets('By Decade hides without decades', (tester) async {
      await pump(tester, order: const <String>[byDecade]);
      expect(find.textContaining('From the'), findsNothing);
      expect(gapKey(byDecade), findsNothing);
    });

    testWidgets('By Decade passes the Liked and Downloaded filters on', (
      tester,
    ) async {
      await pump(
        tester,
        order: const <String>[byDecade],
        decades: threeDecades,
      );
      expect(decadeKeys.last, (likedOnly: false, downloadedOnly: false));
      expect(inDecadeKeys.last, (
        decade: 2010,
        likedOnly: false,
        downloadedOnly: false,
      ));

      await tester.tap(find.byIcon(likedIcon));
      await tester.pumpAndSettle();
      expect(decadeKeys.last, (likedOnly: true, downloadedOnly: false));
      expect(inDecadeKeys.last.likedOnly, isTrue);

      await tester.tap(find.byIcon(Icons.favorite_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(downloadIcon));
      await tester.pumpAndSettle();
      expect(decadeKeys.last, (likedOnly: false, downloadedOnly: true));
      expect(inDecadeKeys.last.downloadedOnly, isTrue);
    });

    testWidgets('By Decade resets its chip when the decade disappears', (
      tester,
    ) async {
      final controller =
          StreamController<List<({int decade, int count})>>.broadcast();
      addTearDown(controller.close);
      await pump(
        tester,
        order: const <String>[byDecade],
        decadeStream: controller.stream,
      );
      controller.add(threeDecades);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('homeDecadeChip-2020')),
      );
      await tester.pumpAndSettle();
      expect(find.text('From the 2020s'), findsOneWidget);

      controller.add(<({int decade, int count})>[
        (decade: 2000, count: 3),
        (decade: 2010, count: 5),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('From the 2010s'), findsOneWidget);
    });

    // ---- Radio ----

    testWidgets(
      'Radio shows server then device stations, de-duplicated by id',
      (tester) async {
        await pump(
          tester,
          order: const <String>[radio],
          server: <InternetRadioStation>[station('a'), station('b')],
          local: <InternetRadioStation>[station('b', 'Dup'), station('c')],
        );

        expect(find.text('Radio'), findsOneWidget);
        expect(find.text('LIVE'), findsNWidgets(3));
        final names = tester
            .widgetList<Text>(
              find.descendant(
                of: find.byWidgetPredicate(
                  (w) =>
                      w.key is ValueKey<String> &&
                      (w.key! as ValueKey<String>).value.startsWith(
                        'homeRadioStation-',
                      ),
                ),
                matching: find.byType(Text),
              ),
            )
            .map((t) => t.data)
            .where((t) => t != null && t.startsWith('Station'))
            .toList();
        expect(names, <String?>['Station a', 'Station b', 'Station c']);
        expect(find.text('Dup'), findsNothing);
        expect(find.text('See All'), findsOneWidget);
      },
    );

    testWidgets('tapping a Radio station starts it', (tester) async {
      await pump(
        tester,
        order: const <String>[radio],
        server: <InternetRadioStation>[station('a')],
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('homeRadioStation-a')),
      );
      await tester.pump();

      expect(handler.startedId, 'a');
      expect(handler.startedUrl, 'https://radio.example/a');
    });

    for (final shape in <NavisShapeData>[
      NavisShapeData.square,
      NavisShapeData.soft,
    ]) {
      testWidgets('Radio tiles follow Corner Style (${shape.style.name})', (
        tester,
      ) async {
        await pump(
          tester,
          order: const <String>[radio],
          server: <InternetRadioStation>[station('a')],
          shape: shape,
        );

        final tile = find.byKey(const ValueKey<String>('homeRadioStation-a'));
        expect(
          tester
              .widget<ClipRRect>(
                find.descendant(of: tile, matching: find.byType(ClipRRect)),
              )
              .borderRadius,
          shape.lgAll,
        );
      });
    }

    testWidgets('the Radio LIVE badge sits at the bottom-start of the tile', (
      tester,
    ) async {
      await pump(
        tester,
        order: const <String>[radio],
        server: <InternetRadioStation>[station('a')],
      );

      final tile = find.byKey(const ValueKey<String>('homeRadioStation-a'));
      final live = tester.getCenter(
        find.descendant(of: tile, matching: find.text('LIVE')),
      );
      final box = tester.getRect(
        find.descendant(of: tile, matching: find.byType(InkWell)).first,
      );
      expect(live.dy, greaterThan(box.center.dy));
      expect(live.dx, lessThan(box.center.dx));
    });

    testWidgets('a Radio tile is one button node, selected while it plays', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await pump(
        tester,
        order: const <String>[radio],
        server: <InternetRadioStation>[station('a'), station('b')],
        playingStationId: 'a',
      );

      SemanticsNode node(String id) => tester.getSemantics(
        find.byKey(ValueKey<String>('homeRadioStation-$id')),
      );
      final playing = node('a');
      expect(playing.label, 'Station a');
      expect(playing.flagsCollection.isButton, isTrue);
      expect(playing.flagsCollection.isSelected, Tristate.isTrue);
      expect(node('b').label, 'Station b');
      expect(node('b').flagsCollection.isSelected, Tristate.isFalse);
      semantics.dispose();
    });

    testWidgets('Radio hides when empty', (tester) async {
      await pump(tester, order: const <String>[radio]);
      expect(find.text('Radio'), findsNothing);
      expect(gapKey(radio), findsNothing);
    });

    for (final (name, icon) in <(String, IconData)>[
      ('Liked', likedIcon),
      ('Downloaded', downloadIcon),
    ]) {
      testWidgets('Radio hides under the $name filter', (tester) async {
        await pump(
          tester,
          order: const <String>[radio],
          server: <InternetRadioStation>[station('a')],
        );
        expect(find.text('Station a'), findsOneWidget);

        await tester.tap(find.byIcon(icon));
        await tester.pumpAndSettle();

        expect(find.text('Radio'), findsNothing);
        expect(find.text('Station a'), findsNothing);
        expect(gapKey(radio), findsNothing);
      });
    }

    testWidgets('a server error shows the device stations', (tester) async {
      await pump(
        tester,
        order: const <String>[radio],
        serverError: StateError('offline'),
        local: <InternetRadioStation>[station('c')],
      );
      expect(find.text('Station c'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsNothing);
    });

    testWidgets('a server error with no stations offers Retry', (tester) async {
      await pump(
        tester,
        order: const <String>[radio],
        serverError: StateError('offline'),
      );
      expect(find.text('Radio'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
    });

    testWidgets('Radio page off removes the shelf and its gap', (tester) async {
      Future<void> pumpWith({required bool radioPage}) => pump(
        tester,
        order: const <String>[HomeSectionIds.jumpBackIn, radio],
        played: <AlbumsTableData>[albumIn('a1', 2001), albumIn('a2', 2002)],
        settings: const AppSettingsModel.defaults().copyWith(
          showRadioPage: radioPage,
        ),
        server: <InternetRadioStation>[station('a')],
      );

      await pumpWith(radioPage: true);
      expect(find.text('Station a'), findsOneWidget);
      expect(gapKey(radio), findsOneWidget);

      await pumpWith(radioPage: false);
      expect(find.text('Station a'), findsNothing);
      expect(gapKey(radio), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('homeJumpBackInCard')),
        findsOneWidget,
      );

      await pumpWith(radioPage: true);
      expect(find.text('Station a'), findsOneWidget);
    });

    // ---- On This Day ----

    SongsTableData songRow(String id, {bool liked = false}) {
      final row = _songRow(id: id, title: 'Song $id', albumId: 'x').copyWith(
        artists: id == 's1'
            ? const Value(<ArtistRef>[
                ArtistRef(id: '1', name: 'Artist'),
                ArtistRef(id: '2', name: 'Second'),
              ])
            : const Value.absent(),
      );
      return liked ? row.copyWith(starred: Value(DateTime.utc(2026))) : row;
    }

    final lastYear = DateTime(2025, 12, 5, 12);
    String dateText() => DateFormat.yMMMd('en').format(lastYear);

    testWidgets('On This Day lists the songs with their date and plays from '
        'the tapped one', (tester) async {
      await pump(
        tester,
        order: const <String>[onThisDay],
        onThisDayRows: <({SongsTableData song, DateTime playedAt})>[
          (song: songRow('s1'), playedAt: lastYear),
          (song: songRow('s2'), playedAt: lastYear),
        ],
      );

      expect(find.text('On This Day'), findsOneWidget);
      expect(find.text('Song s1'), findsOneWidget);
      expect(find.textContaining(dateText()), findsNWidgets(2));
      // The date leads the artist, so a long artist name cannot cut it.
      expect(find.textContaining('${dateText()} • Artist'), findsNWidgets(2));
      expect(find.textContaining('Artist • Second'), findsOneWidget);

      await tester.tap(find.text('Song s2'));
      await tester.pumpAndSettle();
      final spy = ProviderScope.containerOf(
        tester.element(find.byType(HomeScreen, skipOffstage: false)),
      ).read(queueProvider.notifier) as QueueReplaceSpy;
      expect(spy.lastReplaceIds, <String>['s1', 's2']);
      expect(spy.lastStartIndex, 1);
    });

    testWidgets('On This Day hides when empty', (tester) async {
      await pump(tester, order: const <String>[onThisDay]);
      expect(find.text('On This Day'), findsNothing);
      expect(gapKey(onThisDay), findsNothing);
    });

    testWidgets('On This Day Liked keeps starred songs only', (tester) async {
      await pump(
        tester,
        order: const <String>[onThisDay],
        onThisDayRows: <({SongsTableData song, DateTime playedAt})>[
          (song: songRow('s1'), playedAt: lastYear),
          (song: songRow('s2', liked: true), playedAt: lastYear),
        ],
      );
      await tester.tap(find.byIcon(likedIcon));
      await tester.pumpAndSettle();

      expect(find.text('Song s2'), findsOneWidget);
      expect(find.text('Song s1'), findsNothing);
    });

    testWidgets('On This Day Downloaded keeps downloaded songs only', (
      tester,
    ) async {
      await pump(
        tester,
        order: const <String>[onThisDay],
        downloadedSongIds: const <String>{'s1'},
        onThisDayRows: <({SongsTableData song, DateTime playedAt})>[
          (song: songRow('s1'), playedAt: lastYear),
          (song: songRow('s2'), playedAt: lastYear),
        ],
      );
      await tester.tap(find.byIcon(downloadIcon));
      await tester.pumpAndSettle();

      expect(find.text('Song s1'), findsOneWidget);
      expect(find.text('Song s2'), findsNothing);
    });

    // ---- Wide Recently Played | Jump Back In pair ----

    const pairKey = ValueKey<String>('homeRecentlyPlayedJumpBackInPair');
    final pairNow = DateTime.now();

    Future<void> pumpPair(
      WidgetTester tester, {
      required List<AlbumsTableData> played,
      Size size = const Size(1000, 1400),
      List<String> order = const <String>[
        HomeSectionIds.jumpBackIn,
        HomeSectionIds.recentlyPlayed,
      ],
    }) => pump(
      tester,
      order: order,
      size: size,
      played: played,
      overrides: <Override>[
        homeAlbumLastPlayedAtProvider.overrideWith(
          (ref, albumId) => Stream.value(switch (albumId) {
            'a2' => pairNow,
            'a3' => pairNow.subtract(const Duration(days: 1)),
            _ => pairNow.subtract(const Duration(days: 20)),
          }),
        ),
      ],
    );

    List<AlbumsTableData> playedAlbums(int count) => <AlbumsTableData>[
      for (var i = 1; i <= count; i++) albumIn('a$i', 2000 + i),
    ];

    void expectPairGap(WidgetTester tester) {
      // 24 between the columns' content: the list rows and the card.
      expect(
        tester
                .getTopLeft(
                  find.byKey(const ValueKey<String>('homeJumpBackInCard')),
                )
                .dx -
            tester
                .getTopRight(
                  find.byKey(
                    const ValueKey<String>('homeRecentlyPlayedRow-a2'),
                  ),
                )
                .dx,
        24,
      );
    }

    testWidgets('the desktop pair is 24 apart too', (tester) async {
      await pump(
        tester,
        order: const <String>[
          HomeSectionIds.jumpBackIn,
          HomeSectionIds.recentlyPlayed,
        ],
        size: const Size(1366, 900),
        played: playedAlbums(5),
        wrapHome: (context, home) => AdaptiveContextScope(
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: true,
            viewportSize: MediaQuery.sizeOf(context),
            safePadding: EdgeInsets.zero,
          ),
          child: home,
        ),
        overrides: <Override>[
          homeAlbumLastPlayedAtProvider.overrideWith(
            (ref, albumId) => Stream.value(pairNow),
          ),
        ],
      );
      expect(find.byKey(pairKey), findsOneWidget);
      expectPairGap(tester);
    });

    testWidgets('the desktop Jump Back In card fills its half at 1920', (
      tester,
    ) async {
      await pump(
        tester,
        order: const <String>[
          HomeSectionIds.jumpBackIn,
          HomeSectionIds.recentlyPlayed,
        ],
        size: const Size(1920, 1200),
        played: playedAlbums(5),
        wrapHome: (context, home) => AdaptiveContextScope(
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: true,
            viewportSize: MediaQuery.sizeOf(context),
            safePadding: EdgeInsets.zero,
          ),
          child: home,
        ),
        overrides: <Override>[
          homeAlbumLastPlayedAtProvider.overrideWith(
            (ref, albumId) => Stream.value(pairNow),
          ),
        ],
      );
      final pair = tester.getRect(find.byKey(pairKey));
      final card = tester.getRect(
        find.byKey(const ValueKey<String>('homeJumpBackInCard')),
      );
      // The card runs to the same inset from the pair's right edge as the
      // list does from the left, well past the old 560 cap.
      final row = tester.getRect(
        find.byKey(const ValueKey<String>('homeRecentlyPlayedRow-a2')),
      );
      expect(pair.right - card.right, row.left - pair.left);
      expect(card.width, greaterThan(560));
      // The Play pill keeps its natural width.
      expect(
        tester
            .getSize(find.byKey(const ValueKey<String>('homeJumpBackInPlay')))
            .width,
        lessThan(240),
      );
    });

    testWidgets('the phone Jump Back In card keeps its width', (tester) async {
      await pumpPair(
        tester,
        played: playedAlbums(5),
        size: const Size(390, 1800),
      );
      expect(
        tester
            .getSize(find.byKey(const ValueKey<String>('homeJumpBackInCard')))
            .width,
        390 - 32,
      );
    });

    testWidgets('wide Home draws Recently Played and Jump Back In as one row', (
      tester,
    ) async {
      await pumpPair(tester, played: playedAlbums(5));

      expect(find.byKey(pairKey), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('homeJumpBackInCard')),
        findsOneWidget,
      );
      // Jump Back In keeps the first album, the list shows the next three.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('homeJumpBackInCard')),
          matching: find.text('Album a1'),
        ),
        findsOneWidget,
      );
      for (final id in <String>['a2', 'a3', 'a4']) {
        expect(
          find.byKey(ValueKey<String>('homeRecentlyPlayedRow-$id')),
          findsOneWidget,
        );
      }
      expect(
        find.byKey(const ValueKey<String>('homeRecentlyPlayedRow-a5')),
        findsNothing,
      );
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      // One header each, and no second Recently Played section below.
      expect(find.text('Recently Played'), findsOneWidget);
      expect(find.text('Jump Back In'), findsOneWidget);
      expect(find.byType(AlbumCard), findsNothing);
      expect(gapKey(HomeSectionIds.recentlyPlayed), findsNothing);
      expect(gapKey(HomeSectionIds.jumpBackIn), findsOneWidget);
      // Equal columns: both headers span the same width.
      final headers = find.byType(NavisSectionHeader);
      expect(headers, findsNWidgets(2));
      expect(
        tester.getSize(headers.first).width,
        tester.getSize(headers.last).width,
      );
      expectPairGap(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a row opens its album', (tester) async {
      final router = _RecordingRouter();
      setAdaptiveTestViewport(tester, const Size(1000, 1400));
      await pump(
        tester,
        order: const <String>[
          HomeSectionIds.jumpBackIn,
          HomeSectionIds.recentlyPlayed,
        ],
        size: const Size(1000, 1400),
        played: playedAlbums(3),
        wrapHome: (context, home) =>
            InheritedGoRouter(goRouter: router, child: home),
        overrides: <Override>[
          homeAlbumLastPlayedAtProvider.overrideWith(
            (ref, albumId) => Stream.value(pairNow),
          ),
        ],
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('homeRecentlyPlayedRow-a2')),
      );
      await tester.pumpAndSettle();

      expect(router.pushed, <String>[AppRoutes.album('a2')]);
    });

    testWidgets('the pair skips the loaded album and shows the next one', (
      tester,
    ) async {
      await pump(
        tester,
        order: const <String>[
          HomeSectionIds.jumpBackIn,
          HomeSectionIds.recentlyPlayed,
        ],
        size: const Size(1000, 1400),
        played: playedAlbums(5),
        overrides: <Override>[_albumOneLoaded],
      );

      expect(find.byKey(pairKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('homeJumpBackInCard')),
          matching: find.text('Album a2'),
        ),
        findsOneWidget,
      );
      for (final id in <String>['a1', 'a3', 'a4']) {
        expect(
          find.byKey(ValueKey<String>('homeRecentlyPlayedRow-$id')),
          findsOneWidget,
        );
      }
      expect(
        find.byKey(const ValueKey<String>('homeRecentlyPlayedRow-a2')),
        findsNothing,
      );
    });

    testWidgets('a hidden card turns the pair off', (tester) async {
      await pump(
        tester,
        order: const <String>[
          HomeSectionIds.jumpBackIn,
          HomeSectionIds.recentlyPlayed,
        ],
        size: const Size(1000, 1400),
        played: playedAlbums(5),
        lastPlayedAgo: const Duration(minutes: 10),
      );

      expect(find.byKey(pairKey), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('homeJumpBackInCard')),
        findsNothing,
      );
      expect(find.byType(AlbumCard), findsNWidgets(5));
    });

    testWidgets('phone keeps Jump Back In and Recently Played separate', (
      tester,
    ) async {
      await pumpPair(
        tester,
        played: playedAlbums(5),
        size: const Size(390, 1800),
      );

      expect(find.byKey(pairKey), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('homeJumpBackInCard')),
        findsOneWidget,
      );
      expect(find.byType(AlbumCard), findsWidgets);
      expect(gapKey(HomeSectionIds.recentlyPlayed), findsOneWidget);
    });

    testWidgets('wide Home with Jump Back In hidden keeps Recently Played '
        'as it was', (tester) async {
      await pumpPair(
        tester,
        played: playedAlbums(5),
        order: const <String>[HomeSectionIds.recentlyPlayed],
      );

      expect(find.byKey(pairKey), findsNothing);
      expect(find.byType(AlbumCard), findsNWidgets(5));
    });

    testWidgets('wide Home with one played album shows Jump Back In alone', (
      tester,
    ) async {
      await pumpPair(tester, played: playedAlbums(1));

      expect(find.byKey(pairKey), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('homeJumpBackInCard')),
        findsOneWidget,
      );
      expect(find.text('Recently Played'), findsNothing);
      expect(gapKey(HomeSectionIds.recentlyPlayed), findsNothing);
    });

    testWidgets('the pair does not overflow at text scale 1.3', (tester) async {
      setAdaptiveTestViewport(tester, const Size(1000, 1400));
      await pump(
        tester,
        order: const <String>[
          HomeSectionIds.jumpBackIn,
          HomeSectionIds.recentlyPlayed,
        ],
        size: const Size(1000, 1400),
        textScaler: const TextScaler.linear(1.3),
        played: <AlbumsTableData>[
          albumIn('a1', 2001, artist: 'An artist with a really long name'),
          albumIn('a2', 2002, artist: 'An artist with a really long name'),
        ],
        overrides: <Override>[
          homeAlbumLastPlayedAtProvider.overrideWith(
            (ref, albumId) => Stream.value(pairNow),
          ),
        ],
      );

      expect(find.byKey(pairKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test(
      'homePlayedDay names today, yesterday, the weekday, then the date',
      () async {
        final l10n = await AppLocalizations.delegate.load(const Locale('en'));
        final now = DateTime(2026, 12, 9, 15);
        String day(DateTime at) => homePlayedDay(l10n, 'en', at, now);
        expect(day(DateTime(2026, 12, 9, 1)), 'Today');
        expect(day(DateTime(2026, 12, 8, 23)), 'Yesterday');
        expect(day(DateTime(2026, 12, 5, 9)), 'Sat');
        expect(day(DateTime(2026, 12, 2, 9)), 'Dec 2, 2026');
      },
    );

    // Red only where the clocks skip an hour that night: TZ=Europe/London.
    test(
      'homePlayedDay counts the 23-hour day of a clock change (Europe/London)',
      () async {
        final l10n = await AppLocalizations.delegate.load(const Locale('en'));
        await initializeDateFormatting('en');
        final now = DateTime(2027, 3, 29, 15);
        String day(DateTime at) => homePlayedDay(l10n, 'en', at, now);
        expect(day(DateTime(2027, 3, 28, 9)), 'Yesterday');
        expect(day(DateTime(2027, 3, 27, 9)), 'Sat');
      },
    );

    // ---- Gaps and text scale ----

    testWidgets('gaps: Made for You 32 after New Releases, Browse to By Decade '
        '32, Radio to Recently Added 48', (tester) async {
      await pump(
        tester,
        order: const <String>[
          HomeSectionIds.randomAlbums,
          madeForYou,
          HomeSectionIds.browseByGenre,
          byDecade,
          radio,
          HomeSectionIds.recentlyAdded,
        ],
        madeItems: <PlaylistLibraryItem>[PlaylistLibraryItem.virtual(weekly())],
        decades: threeDecades,
        server: <InternetRadioStation>[station('a')],
        recentlyAdded: const <Album>[Album(id: 'ra1', name: 'Added One')],
        randomShowcase: const <HomeRandomShowcaseItem>[
          HomeRandomShowcaseAlbum(
            id: 'rand-1',
            name: 'Random One',
            artist: 'Random Artist',
            coverArtId: 'cover-rand-1',
            source: HomeRandomShowcaseSource.serverRandom,
          ),
        ],
        overrides: <Override>[
          genreListProvider.overrideWith(
            (ref, request) => <GenreSummary>[
              GenreSummary(
                key: 'rock',
                name: 'Rock',
                songCount: 3,
                albumCount: 1,
              ),
            ],
          ),
        ],
      );

      expect(gapOf(tester, madeForYou), 32); // after You Might Like
      expect(gapOf(tester, byDecade), 32);
      expect(gapOf(tester, radio), 32);
      expect(gapOf(tester, HomeSectionIds.recentlyAdded), 48);
    });

    testWidgets('text scale 1.3 at 390 does not overflow the new shelves', (
      tester,
    ) async {
      await pump(
        tester,
        order: const <String>[madeForYou, byDecade, radio, onThisDay],
        textScaler: const TextScaler.linear(1.3),
        madeItems: <PlaylistLibraryItem>[PlaylistLibraryItem.virtual(weekly())],
        decades: threeDecades,
        inDecade: <int, List<AlbumsTableData>>{
          2010: <AlbumsTableData>[
            albumIn(
              'long',
              2014,
              artist: 'An artist with a really long name indeed',
            ),
          ],
        },
        server: <InternetRadioStation>[
          station('a', 'A radio station with a really long name that wraps'),
        ],
        onThisDayRows: <({SongsTableData song, DateTime playedAt})>[
          (song: songRow('s1'), playedAt: lastYear),
        ],
      );

      expect(find.text('LIVE'), findsOneWidget);
      expect(find.text('On This Day'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // #1821: the row whose menu is open can leave the list.
  _testWidgetsWithCleanup('a Home song menu acts after its section is gone', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    const alpha = SongsTableData(
      id: 'a',
      title: 'Alpha',
      isExternal: false,
      isProvisional: false,
    );
    const bravo = SongsTableData(
      id: 'b',
      title: 'Bravo',
      isExternal: false,
      isProvisional: false,
    );
    final songs = StreamController<List<SongsTableData>>();
    addTearDown(() => unawaited(songs.close()));
    songs.add(<SongsTableData>[alpha, bravo]);
    final database = createTestDatabase();
    addTearDown(database.close);
    final spy = _AddSpy();
    await _pumpHomeWithAppSettings(
      tester,
      database: database,
      homeLikedSongsOverride: homeLikedSongsProvider.overrideWith(
        (ref) => songs.stream,
      ),
      overrides: [queueProvider.overrideWith(() => spy)],
    );
    await tester.scrollUntilVisible(
      find.text('Bravo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Bravo'));
    await tester.pumpAndSettle();
    songs.add(<SongsTableData>[]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to Queue'));
    await tester.pumpAndSettle();
    expect(spy.added, ['b']);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });
}

/// Records the locations Home pushes; nothing else of the router is used.
class _RecordingRouter implements GoRouter {
  final pushed = <String>[];
  final went = <String>[];

  @override
  void go(String location, {Object? extra}) => went.add(location);

  @override
  Future<T?> push<T extends Object?>(String location, {Object? extra}) {
    pushed.add(location);
    return Future<T?>.value();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _RadioHandler implements NavisPlaybackHandler {
  String? startedId;
  String? startedUrl;
  @override
  Future<void> playRadioStream({
    required String stationId,
    required String stationName,
    required String streamUrl,
    String? homePageUrl,
  }) async {
    startedId = stationId;
    startedUrl = streamUrl;
  }

  @override
  Future<void> stopRadio() async {}
  @override
  PlaybackSnapshot get snapshot => const PlaybackSnapshot.idle();
  @override
  Stream<PlaybackSnapshot> get snapshotStream => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

const ChangelogVersion _majorRelease = ChangelogVersion(
  version: '9.9.0',
  codename: 'Aurora',
  entries: <ChangelogEntry>[
    ChangelogEntry(
      'Album navigation is now smoother and more reliable.',
      type: ChangelogEntryType.newFeature,
    ),
  ],
  highlights: <ChangelogHighlight>[
    ChangelogHighlight(
      icon: ChangelogHighlightIcon.equalizer,
      title: 'Equalizer',
      body: 'Shape the sound',
    ),
    ChangelogHighlight(
      icon: ChangelogHighlightIcon.speed,
      title: 'Speed and pitch',
      body: 'Precise control',
    ),
    ChangelogHighlight(
      icon: ChangelogHighlightIcon.headphones,
      title: 'AutoEQ',
      body: 'Headphone Profiles',
    ),
    ChangelogHighlight(
      icon: ChangelogHighlightIcon.performance,
      title: 'Faster',
      body: 'Big libraries',
    ),
  ],
);

class _PullUpdateStore extends UpdateCheckStore {
  @override
  Future<bool> selectSource(String identity) async => false;

  final forces = <bool>[];
  @override
  Future<bool> shouldCheck({bool force = false}) async {
    forces.add(force);
    return false;
  }
}

class _DismissUpdateStore extends UpdateCheckStore {
  @override
  Future<bool> selectSource(String identity) async => false;

  String? dismissed;
  @override
  Future<String?> readDismissedUpdate() async => dismissed;
  @override
  Future<void> recordDismissedUpdate(String identity) async =>
      dismissed = identity;
}
