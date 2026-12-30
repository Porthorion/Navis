import 'dart:async';

import '../../../../helpers/queue_replace_spy.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:navis/src/features/settings/data/settings_repository.dart';

import '../../../../helpers/dock_inset_probe.dart';

import 'package:go_router/go_router.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/listenbrainz_playlist.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/features/library/domain/artist_top_track.dart';
import 'package:navis/src/database/daos/library_dao.dart' show AlbumSortOrder;
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/common_widgets/content_shelf.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/common_widgets/error_state.dart';
import 'package:navis/src/common_widgets/track_list_tile.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/home/presentation/home_deezer_providers.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/home/presentation/listenbrainz_playlist_artwork.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/domain/library_sync_request.dart';
import 'package:navis/src/features/library/presentation/library_browse_models.dart';
import 'package:navis/src/database/tables/schema_enums.dart';
import 'package:navis/src/features/library/presentation/library_toolbar.dart';
import 'package:navis/src/features/library/presentation/library_screen.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/playlists/presentation/playlist_cover_thumb.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_status.dart';
import 'package:navis/src/features/library/presentation/unavailable_review_screen.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/playlists/data/playlist_actions.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/features/library/presentation/library_list_rows.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/content_layout.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/test_theme.dart';

import 'package:navis/src/routing/library_section_navigation_scope.dart';

class _MockSettingsRepository extends Mock implements SettingsRepository;

class _FakeLibrarySyncController extends LibrarySyncController {
  new(this._initialState, {this.onSyncNow, this.onCancel, this.onTarget});

  final LibrarySyncState _initialState;
  final VoidCallback? onSyncNow;
  final VoidCallback? onCancel;
  final void Function(LibrarySyncTarget target)? onTarget;

  @override
  LibrarySyncState build() => _initialState;

  @override
  Future<LibrarySyncState> syncIfStale() async => _initialState;

  @override
  Future<LibrarySyncState> syncNow({
    bool allowMeteredBroadOverride = false,
  }) async {
    onSyncNow?.call();
    return _initialState;
  }

  @override
  Future<LibrarySyncState> requestTarget(
    LibrarySyncTarget target, {
    bool requireFresh = false,
  }) async {
    onTarget?.call(target);
    return _initialState;
  }

  @override
  void cancelSync() => onCancel?.call();
}

/// A sync that reports running at once and finishes only when [pending] completes,
/// like a real catalog sync that outlasts a pull to refresh.
class _LongSyncController extends LibrarySyncController {
  static Completer<LibrarySyncState>? pending;

  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncNow({bool allowMeteredBroadOverride = false}) {
    state = const LibrarySyncState(
      status: LibrarySyncStatus.running,
      stage: LibrarySyncStage.preparing,
    );
    return (pending = Completer<LibrarySyncState>()).future;
  }
}

class _ShowRadioToggle extends Notifier<bool> {
  @override
  bool build() => true;
}

class _DownloadedOnlyEnabledController extends DownloadedOnlyFilterController {
  @override
  bool build() => true;
}

class _QueueSpyController extends QueueController {
  List<String>? lastReplaceIds;
  int? lastStartIndex;
  bool? lastAutoPlay;

  @override
  List<String> build() => const <String>[];

  @override
  Future<void> replaceWithTableData(
    List<SongsTableData> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    bool notifyMixSessionReset = true,
    List<String>? originalOrder,
  }) async {
    lastReplaceIds = songs.map((song) => song.id).toList(growable: false);
    lastStartIndex = startIndex;
    lastAutoPlay = autoPlay;
    state = List<String>.unmodifiable(lastReplaceIds!);
  }
}

AlbumsTableData _likedAlbum({
  required String id,
  required String name,
  String artistName = 'Artist',
}) {
  return AlbumsTableData(
    isProvisional: false,
    isExternal: false,
    id: id,
    name: name,
    artistName: artistName,
    songsHydrated: true,
    artists: const <ArtistRef>[],
  );
}

SongsTableData _likedSong({
  required String id,
  required String title,
  required String albumId,
  String artistName = 'Artist',
  String albumName = 'Album',
  int track = 1,
}) {
  return SongsTableData(
    isProvisional: false,
    isExternal: false,
    id: id,
    title: title,
    albumId: albumId,
    artistName: artistName,
    albumName: albumName,
    track: track,
    duration: 210,
    coverArt: 'cover-$albumId',
  );
}

ListenBrainzDiscoverPlaylist _virtualPlaylist({
  required String identifier,
  required String title,
  required String sourcePatch,
  List<String> coverArts = const <String>[],
}) {
  return ListenBrainzDiscoverPlaylist(
    playlist: ListenBrainzPlaylist(
      identifier: identifier,
      title: title,
      sourcePatch: sourcePatch,
      tracks: <ListenBrainzPlaylistTrack>[
        ListenBrainzPlaylistTrack(title: '$title Track'),
      ],
    ),
    recommendations: coverArts.isEmpty
        ? <ListenBrainzResolvedRecommendation>[
            ListenBrainzResolvedRecommendation(
              track: ListenBrainzPlaylistTrack(title: '$title Track'),
              status: ListenBrainzRecommendationMatchStatus.pending,
            ),
          ]
        : <ListenBrainzResolvedRecommendation>[
            for (var i = 0; i < coverArts.length; i++)
              ListenBrainzResolvedRecommendation(
                track: ListenBrainzPlaylistTrack(title: '$title Track $i'),
                status: ListenBrainzRecommendationMatchStatus.matched,
                song: Song(
                  id: '$identifier-$i',
                  title: '$title Track $i',
                  coverArt: coverArts[i],
                ),
              ),
          ],
    matchingComplete: true,
  );
}

Widget _buildLibraryScreen({
  required List<Object?> overrides,
  bool showPlaylistsPage = false,
  bool showRadioPage = false,
  bool animate = false,
  TextDirection? direction,
  bool desktopIconsOnly = false,
  bool sidebarShowsSections = false,
  TextScaler? textScaler,
  String artistViewMode = 'list',
  AdaptiveContext? adaptiveContext,
  bool active = true,
  bool adaptiveFromViewport = false,
  bool desktopRuntime = false,
  GoRouter? router,
}) {
  final app = ProviderScope(
    overrides: withTestDatabase(
      _testDatabase,
      overrides: [
        showRadioPageProvider.overrideWithValue(showRadioPage),
        showArtistsPageProvider.overrideWithValue(true),
        showPlaylistsPageProvider.overrideWithValue(showPlaylistsPage),
        artistViewModeProvider.overrideWithValue(artistViewMode),
        serverConfigStateProvider.overrideWithValue(
          const AsyncData<ServerConfigModel?>(null),
        ),
        subsonicApiProvider.overrideWithValue(null),
        ...overrides.cast(),
      ],
    ),
    child: MaterialApp(
      theme: testTheme(),
      localizationsDelegates: navisLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      // Long album titles scroll forever; reduced motion keeps them still so
      // pumpAndSettle settles.
      builder: (context, child) {
        Widget still = MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: !animate),
          child: child!,
        );
        if (direction != null) {
          still = Directionality(textDirection: direction, child: still);
        }
        if (adaptiveFromViewport) {
          // Follows the window, so a rotation changes the context.
          final media = MediaQuery.of(context);
          return AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: desktopRuntime,
              viewportSize: media.size,
              safePadding: media.viewPadding,
            ),
            child: still,
          );
        }
        return adaptiveContext == null
            ? still
            : AdaptiveContextScope(
                adaptiveContext: adaptiveContext,
                child: still,
              );
      },
      home: LibrarySectionNavigationScope(
        sidebarAllowsSections: sidebarShowsSections,
        sectionsFit: ValueNotifier<bool>(true),
        child: DesktopNavigationPresentationScope(
          iconsOnly: desktopIconsOnly,
          // The shell disables tickers for branches behind the visible tab.
          child: TickerMode(
            enabled: active,
            child: Builder(
              builder: (context) => textScaler == null
                  ? const LibraryScreen()
                  : MediaQuery(
                      data: MediaQuery.of(context)
                          .copyWith(textScaler: textScaler),
                      child: const LibraryScreen(),
                    ),
            ),
          ),
        ),
      ),
    ),
  );
  return router == null ? app : InheritedGoRouter(goRouter: router, child: app);
}

Widget _buildLibraryScreenRouter({
  required List<Object?> overrides,
  bool showPlaylistsPage = false,
  bool showRadioPage = false,
  bool showArtistsPage = true,
  AppNoticeController? notices,
  TextDirection? direction,
}) {
  final router = GoRouter(
    routes: <RouteBase>[
      GoRoute(
        path: '/',
        builder: (context, state) => const LibraryScreen(),
        routes: <RouteBase>[
          GoRoute(
            path: 'library/liked-artists',
            builder: (context, state) => const LikedArtistsAllScreen(),
          ),
          GoRoute(
            path: 'library/listenbrainz/:sourcePatch',
            builder: (context, state) => Text(
              'ListenBrainz detail ${state.pathParameters['sourcePatch']}',
            ),
          ),
          GoRoute(
            path: 'library/trending',
            builder: (context, state) => const Text('Trending detail'),
          ),
          GoRoute(
            path: 'library/playlists/:playlistId',
            builder: (context, state) =>
                Text('Playlist detail ${state.pathParameters['playlistId']}'),
          ),
        ],
      ),
      GoRoute(
        path: '/settings/interface',
        builder: (context, state) =>
            Text('Interface settings ${state.uri.queryParameters['focus']}'),
      ),
    ],
  );

  return ProviderScope(
    overrides: withTestDatabase(
      _testDatabase,
      overrides: [
        showRadioPageProvider.overrideWithValue(showRadioPage),
        showArtistsPageProvider.overrideWithValue(showArtistsPage),
        showPlaylistsPageProvider.overrideWithValue(showPlaylistsPage),
        artistViewModeProvider.overrideWithValue('list'),
        serverConfigStateProvider.overrideWithValue(
          const AsyncData<ServerConfigModel?>(null),
        ),
        subsonicApiProvider.overrideWithValue(null),
        ...overrides.cast(),
      ],
    ),
    child: MaterialApp.router(
      theme: testTheme(),
      localizationsDelegates: navisLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: notices == null && direction == null
          ? null
          : (context, child) {
              var result = child!;
              if (notices != null) {
                result = AppNoticeScope(notifier: notices, child: result);
              }
              return direction == null
                  ? result
                  : Directionality(textDirection: direction, child: result);
            },
      routerConfig: router,
    ),
  );
}

List<PlaylistLibraryItem> _playlistCards(
  int count, {
  PlaylistLibrarySection section = PlaylistLibrarySection.yours,
}) => <PlaylistLibraryItem>[
  for (var i = 0; i < count; i++)
    PlaylistLibraryItem.normal(
      PlaylistsTableData(
        isLocal: false,
        id: '${section.name}-$i',
        name: '${section.name} mix $i',
        songCount: i + 1,
      ),
      section: section,
    ),
];

/// The distinct x positions of the grid cells: the column count.
int _playlistGridColumns(WidgetTester tester) => <double>{
  for (final card in find.byType(AlbumCardContent).evaluate())
    tester.getTopLeft(find.byWidget(card.widget)).dx.roundToDouble(),
}.length;

late NavisDatabase _testDatabase;

class _MockPlaylistActions extends Mock implements PlaylistActions;

const _roadTrip = PlaylistsTableData(
  isLocal: false,
  id: 'road-trip',
  name: 'Road Trip',
  songCount: 4,
);

const _deviceMix = PlaylistsTableData(
  isLocal: true,
  id: 'local:device-mix',
  name: 'Device Mix',
  songCount: 3,
);

class _PlaylistItems extends Notifier<AsyncValue<List<PlaylistLibraryItem>>> {
  @override
  AsyncValue<List<PlaylistLibraryItem>> build() => const AsyncData(
    <PlaylistLibraryItem>[PlaylistLibraryItem.normal(_roadTrip)],
  );

  void set(List<PlaylistLibraryItem> items) => state = AsyncData(items);
}

final _playlistItemsProvider =
    NotifierProvider<_PlaylistItems, AsyncValue<List<PlaylistLibraryItem>>>(
      _PlaylistItems.new,
    );

/// Opens Library › Playlists with [items] as the already-grouped rows.
Future<void> _pumpPlaylistsTab(
  WidgetTester tester, {
  required List<PlaylistLibraryItem> items,
  bool liveItems = false,
  List<Object?> overrides = const <Object?>[],
  String? viewer,
  AppNoticeController? notices,
  Size viewport = const Size(400, 900),
  TextDirection? direction,
}) async {
  setAdaptiveTestViewport(tester, viewport);
  await tester.pumpWidget(
    _buildLibraryScreenRouter(
      showPlaylistsPage: true,
      notices: notices,
      direction: direction,
      overrides: [
        librarySyncControllerProvider.overrideWith(
          () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
        ),
        albumCountProvider.overrideWithValue(const AsyncData(0)),
        pagedAlbumsProvider.overrideWith(
          (ref, request) => Stream.value(const <AlbumsTableData>[]),
        ),
        artistsProvider.overrideWithValue(
          const AsyncData(<ArtistsTableData>[]),
        ),
        playlistSyncProvider.overrideWith((ref) async {}),
        playlistViewerProvider.overrideWithValue(viewer),
        if (liveItems)
          playlistLibraryItemsProvider.overrideWith(
            (ref) => ref.watch(_playlistItemsProvider),
          )
        else
          playlistLibraryItemsProvider.overrideWithValue(
            AsyncData<List<PlaylistLibraryItem>>(items),
          ),
        ...overrides,
      ],
    ),
  );
  await tester.pumpAndSettle();
  // The tab strip scrolls on narrow phones.
  await _goToPage(tester, 'Playlists');
}

// -- Library page picker (title, dashes, swipe pager on touch layouts) --------

const Size _phone = Size(390, 844);
final Finder _pickerButton = find.byKey(
  const ValueKey<String>('libraryPagePickerButton'),
);
final Finder _activePill = find.byKey(
  const ValueKey<String>('libraryPageDashActive'),
);

List<Object?> _pickerOverrides({
  int albumCount = 0,
  LibrarySyncState sync = const LibrarySyncState.idle(),
}) => <Object?>[
  librarySyncControllerProvider.overrideWith(
    () => _FakeLibrarySyncController(sync),
  ),
  artistsProvider.overrideWithValue(const AsyncData(<ArtistsTableData>[])),
  albumCountProvider.overrideWithValue(AsyncData(albumCount)),
  pagedAlbumsProvider.overrideWith(
    (ref, request) => Stream.value(const <AlbumsTableData>[]),
  ),
  radioStationsProvider.overrideWith(
    (ref) async => const <InternetRadioStation>[],
  ),
  playlistSyncProvider.overrideWith((ref) async {}),
  playlistLibraryItemsProvider.overrideWithValue(
    const AsyncData<List<PlaylistLibraryItem>>(<PlaylistLibraryItem>[]),
  ),
];

/// Six visible pages: albums, liked, artists, genres, playlists, radio.
Future<void> _pumpPicker(
  WidgetTester tester, {
  Size viewport = _phone,
  List<Object?> overrides = const <Object?>[],
  bool animate = false,
  TextDirection? direction,
  TextScaler? textScaler,
  int albumCount = 0,
  LibrarySyncState sync = const LibrarySyncState.idle(),
}) async {
  setAdaptiveTestViewport(tester, viewport);
  await _pumpLibraryScreen(
    tester,
    showPlaylistsPage: true,
    showRadioPage: true,
    animate: animate,
    direction: direction,
    textScaler: textScaler,
    overrides: <Object?>[
      ..._pickerOverrides(albumCount: albumCount, sync: sync),
      ...overrides,
    ],
  );
}

List<String> _headerTitles(WidgetTester tester) => <String>[
  for (final text in tester.widgetList<Text>(
    find.descendant(of: _pickerButton, matching: find.byType(Text)),
  ))
    text.data!,
];

LibrarySection _section(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(LibraryScreen)))
        .read(librarySectionProvider);

double _centerX(WidgetTester tester, Finder finder) =>
    tester.getCenter(finder).dx;

/// The dash slot whose centre is nearest the active pill.
int _pillIndex(WidgetTester tester) {
  final pill = _centerX(tester, _activePill);
  var best = 0;
  var bestDistance = double.infinity;
  for (var i = 0; ; i++) {
    final dash = find.byKey(ValueKey<String>('libraryPageDash-$i'));
    if (dash.evaluate().isEmpty) break;
    final distance = (_centerX(tester, dash) - pill).abs();
    if (distance < bestDistance) {
      best = i;
      bestDistance = distance;
    }
  }
  return best;
}

int _dashCount() {
  var n = 0;
  while (find
      .byKey(ValueKey<String>('libraryPageDash-$n'))
      .evaluate()
      .isNotEmpty) {
    n++;
  }
  return n;
}

Future<void> _openPicker(WidgetTester tester) async {
  await tester.tap(_pickerButton);
  await tester.pumpAndSettle();
}

Future<void> _pickPage(WidgetTester tester, LibrarySection section) async {
  await _openPicker(tester);
  await tester.tap(
    find.byKey(ValueKey<String>('libraryPagePickerRow-${section.name}')),
  );
  await tester.pumpAndSettle();
}

/// Switches to [name] whichever navigation the Library shows: the touch title
/// picker, or the tab bar of a short window.
Future<void> _goToPage(WidgetTester tester, String name) async {
  if (find.byType(TabBar).evaluate().isNotEmpty ||
      _pickerButton.evaluate().isEmpty) {
    // A desktop page's Liked pill reads like the Liked tab: pick the tab.
    final tab = find.byType(TabBar).evaluate().isEmpty
        ? find.text(name)
        : find.descendant(of: find.byType(TabBar), matching: find.text(name));
    await tester.ensureVisible(tab);
    await tester.tap(tab);
    await tester.pumpAndSettle();
    return;
  }
  await _openPicker(tester);
  final row = find.descendant(
    of: find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith(
            'libraryPagePickerRow-',
          ),
    ),
    matching: find.text(name),
  );
  await tester.tap(row.first);
  await tester.pumpAndSettle();
}

/// Types into a page's search field, opening it from the toolbar's search icon
/// first when it is closed.
Future<void> _enterSearch(
  WidgetTester tester,
  Finder field,
  String text,
) async {
  if (field.evaluate().isEmpty) {
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
  }
  await tester.enterText(field, text);
}

/// Switches a funnel toggle ("Liked" or "Downloaded") on or off.
Future<void> _toggleFunnel(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('Filters'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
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

/// Opens the sync details from the ring; the running spinner never settles.
Future<void> _openSyncDetails(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.byKey(LibrarySyncRing.buttonKey));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// The ring has no share: an indeterminate spinner, or the static glyph the
/// tests' reduced motion shows instead.
void expectSyncIndeterminate(WidgetTester tester) {
  final ring = find.byType(LibrarySyncRing);
  final spinner = find.descendant(
    of: ring,
    matching: find.byType(CircularProgressIndicator),
  );
  if (spinner.evaluate().isEmpty) {
    expect(
      find.descendant(of: ring, matching: find.byIcon(Icons.sync_rounded)),
      findsOneWidget,
    );
  } else {
    expect(tester.widget<CircularProgressIndicator>(spinner).value, isNull);
  }
}

CircularProgressIndicator _syncSpinner(WidgetTester tester) =>
    tester.widget<CircularProgressIndicator>(
      find.descendant(
        of: find.byType(LibrarySyncRing),
        matching: find.byType(CircularProgressIndicator),
      ),
    );

Future<void> _pumpLibraryScreen(
  WidgetTester tester, {
  required List<Object?> overrides,
  bool showPlaylistsPage = false,
  bool showRadioPage = false,
  bool animate = false,
  TextDirection? direction,
  bool desktopIconsOnly = false,
  bool sidebarShowsSections = false,
  TextScaler? textScaler,
  bool settle = true,
  String artistViewMode = 'list',
  AdaptiveContext? adaptiveContext,
  bool adaptiveFromViewport = false,
  bool desktopRuntime = false,
  GoRouter? router,
}) async {
  await tester.pumpWidget(
    _buildLibraryScreen(
      router: router,
      overrides: overrides,
      showPlaylistsPage: showPlaylistsPage,
      showRadioPage: showRadioPage,
      animate: animate,
      direction: direction,
      desktopIconsOnly: desktopIconsOnly,
      sidebarShowsSections: sidebarShowsSections,
      textScaler: textScaler,
      artistViewMode: artistViewMode,
      adaptiveContext: adaptiveContext,
      adaptiveFromViewport: adaptiveFromViewport,
      desktopRuntime: desktopRuntime,
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> _switchToArtistsTab(WidgetTester tester) async {
  if (find.byKey(const Key('artistAlphabetRail')).evaluate().isNotEmpty) {
    return;
  }
  await _goToPage(tester, 'Artists');
}

class _AddSpy extends QueueReplaceSpy {
  final List<String> added = <String>[];

  @override
  Future<void> add(String songId) async {
    added.add(songId);
  }
}

void main() {
  setUpAll(() {
    _testDatabase = createTestDatabase();
    registerFallbackValue(_roadTrip);
  });

  _testWidgetsWithCleanup(
    'artist view toggle describes the view it will switch to',
    (tester) async {
      final artists = <ArtistsTableData>[
        ArtistsTableData(
          isProvisional: false,
          isExternal: false,
          id: 'artist-toggle-test',
          name: 'Toggle Artist',
          albumCount: 1,
        ),
      ];

      await _pumpLibraryScreen(
        tester,
        overrides: [
          artistsProvider.overrideWithValue(AsyncData(artists)),
          albumCountProvider.overrideWithValue(const AsyncData(0)),
          pagedAlbumsProvider.overrideWith(
            (ref, request) => Stream.value(const <AlbumsTableData>[]),
          ),
        ],
      );
      await _switchToArtistsTab(tester);

      expect(find.byTooltip('Switch to Artist Grid View'), findsOneWidget);

      await _pumpLibraryScreen(
        tester,
        artistViewMode: 'grid',
        overrides: [
          artistsProvider.overrideWithValue(AsyncData(artists)),
          albumCountProvider.overrideWithValue(const AsyncData(0)),
          pagedAlbumsProvider.overrideWith(
            (ref, request) => Stream.value(const <AlbumsTableData>[]),
          ),
        ],
      );
      await _switchToArtistsTab(tester);

      expect(find.byTooltip('Switch to Artist List View'), findsOneWidget);
    },
  );

  _testWidgetsWithCleanup(
    'artist view toggle writes only its setting without reading a full draft',
    (tester) async {
      final repository = _MockSettingsRepository();
      when(repository.getSettings).thenThrow(StateError('full draft read'));
      when(repository.watchSettings).thenAnswer(
        (_) => SettingsRepository(_testDatabase.appSettingsDao).watchSettings(),
      );
      await tester.runAsync(() async {
        await _testDatabase.appSettingsDao.updateThemeMode('light');
        await _testDatabase.appSettingsDao.updateArtistViewMode('list');
        await _testDatabase.appSettingsDao.updateHomeSectionsHidden('[]');
      });
      await _pumpLibraryScreen(
        tester,
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repository),
          artistsProvider.overrideWithValue(
            const AsyncData(<ArtistsTableData>[
              ArtistsTableData(
                isProvisional: false,
                isExternal: false,
                id: 'toggle-artist',
                name: 'Toggle Artist',
              ),
            ]),
          ),
          albumCountProvider.overrideWithValue(const AsyncData(0)),
          pagedAlbumsProvider.overrideWith(
            (ref, request) => Stream.value(const <AlbumsTableData>[]),
          ),
        ],
      );
      await _switchToArtistsTab(tester);
      await tester.tap(find.byTooltip('Switch to Artist Grid View'));
      await tester.runAsync(() async {
        final row = await _testDatabase.appSettingsDao.getSettings();
        expect(row!.artistViewMode, 'grid');
        expect(row.themeMode, 'light');
        expect(row.homeSectionsHidden, '[]');
      });
      verifyNever(repository.getSettings);
    },
  );

  group('library page picker', () {
    _testWidgetsWithCleanup('T1 phone title, semantics and dashes', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pumpPicker(tester);

      expect(find.byType(TabBar), findsNothing);
      expect(_headerTitles(tester), <String>['Albums']);
      expect(
        find.bySemanticsLabel('Choose a page, current page Albums'),
        findsOneWidget,
      );
      // excludeSemantics must not swallow the tap for screen readers.
      expect(
        tester.getSemantics(
          find.bySemanticsLabel('Choose a page, current page Albums'),
        ),
        isSemantics(isButton: true, hasTapAction: true),
      );
      expect(_dashCount(), 7);
      expect(_activePill, findsOneWidget);
      expect(_pillIndex(tester), 0);
      semantics.dispose();
    });

    _testWidgetsWithCleanup(
      'T2 title opens a sheet of the visible pages; picking Radio switches',
      (tester) async {
        final semantics = tester.ensureSemantics();
        await _pumpPicker(tester, albumCount: 7);
        await _openPicker(tester);
        expect(
          tester.getSemantics(
            find.byKey(const ValueKey<String>('libraryPagePickerRow-albums')),
          ),
          isSemantics(isSelected: true),
        );
        expect(
          tester.getSemantics(
            find.byKey(const ValueKey<String>('libraryPagePickerRow-liked')),
          ),
          isSemantics(isSelected: false),
        );
        semantics.dispose();

        expect(find.byType(BottomSheet), findsOneWidget);
        const order = <String>[
          'albums',
          'liked',
          'artists',
          'genres',
          'playlists',
          'radio',
        ];
        final tops = <double>[
          for (final name in order)
            tester
                .getTopLeft(
                  find.byKey(ValueKey<String>('libraryPagePickerRow-$name')),
                )
                .dy,
        ];
        expect(tops, orderedEquals(<double>[...tops]..sort()));
        // The current page carries the check; the albums row its total.
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey<String>('libraryPagePickerRow-albums'),
            ),
            matching: find.byIcon(Icons.check),
          ),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.check), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey<String>('libraryPagePickerRow-albums'),
            ),
            matching: find.text('7'),
          ),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('libraryPagePickerRow-radio')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(BottomSheet), findsNothing);
        expect(_section(tester), LibrarySection.radio);
        expect(_headerTitles(tester), <String>['Radio']);
        expect(_pillIndex(tester), 5);
      },
    );

    _testWidgetsWithCleanup('T3 swiping moves one page and never wraps', (
      tester,
    ) async {
      await _pumpPicker(tester);

      await tester.fling(find.byType(TabBarView), const Offset(400, 0), 1500);
      await tester.pumpAndSettle();
      expect(_section(tester), LibrarySection.albums);
      expect(_headerTitles(tester), <String>['Albums']);

      await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1500);
      await tester.pumpAndSettle();
      expect(_section(tester), LibrarySection.liked);
      expect(_headerTitles(tester), <String>['Liked']);
      expect(_pillIndex(tester), 1);

      await _pickPage(tester, LibrarySection.downloaded);
      await tester.fling(find.byType(TabBarView), const Offset(-400, 0), 1500);
      await tester.pumpAndSettle();
      expect(_section(tester), LibrarySection.downloaded);
      expect(_headerTitles(tester), <String>['Downloaded']);
      expect(_pillIndex(tester), 6);
    });

    _testWidgetsWithCleanup('T4 a hidden page leaves the picker and dashes', (
      tester,
    ) async {
      await _pumpPicker(
        tester,
        overrides: <Object?>[showGenresPageProvider.overrideWithValue(false)],
      );

      expect(_dashCount(), 6);
      await _openPicker(tester);
      for (final name in <String>['albums', 'liked', 'artists', 'playlists']) {
        expect(
          find.byKey(ValueKey<String>('libraryPagePickerRow-$name')),
          findsOneWidget,
        );
      }
      expect(
        find.byKey(const ValueKey<String>('libraryPagePickerRow-genres')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('libraryPagePickerRow-radio')),
        findsOneWidget,
      );
    });

    _testWidgetsWithCleanup(
      'T5 mid-drag shows two titles and a stretched pill',
      (tester) async {
        await _pumpPicker(tester);
        final restWidth = tester.getSize(_activePill).width;
        final chevron = find.descendant(
          of: _pickerButton,
          matching: find.byIcon(Icons.keyboard_arrow_down_rounded),
        );
        final chevronX = tester.getTopLeft(chevron).dx;

        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(TabBarView)),
        );
        final xs = <double>[chevronX];
        for (var i = 0; i < 8; i++) {
          await gesture.moveBy(Offset(-0.05 * _phone.width, 0));
          await tester.pump(const Duration(milliseconds: 16));
          xs.add(tester.getTopLeft(chevron).dx);
        }

        expect(_headerTitles(tester), <String>['Albums', 'Liked']);
        final outgoing = find.descendant(
          of: _pickerButton,
          matching: find.text('Albums'),
        );
        final incoming = find.descendant(
          of: _pickerButton,
          matching: find.text('Liked'),
        );
        expect(
          tester.getTopLeft(outgoing).dx,
          lessThan(tester.getTopLeft(incoming).dx),
        );
        double opacityOf(Finder f) => tester
            .widget<Opacity>(
              find.ancestor(of: f, matching: find.byType(Opacity)).first,
            )
            .opacity;
        expect(opacityOf(incoming), lessThan(opacityOf(outgoing) + 0.2));
        expect(opacityOf(incoming), greaterThan(0));
        expect(opacityOf(outgoing), greaterThan(0));
        expect(tester.getSize(_activePill).width, greaterThan(restWidth));
        // Liked is narrower than Albums: the chevron follows the title in,
        // moving monotonically left and never past the settled position.
        for (var i = 1; i < xs.length; i++) {
          expect(xs[i], lessThanOrEqualTo(xs[i - 1]));
        }
        expect(xs.last, lessThan(chevronX));

        await gesture.up();
        await tester.pumpAndSettle();

        // Liked → Artists: a wider incoming title moves it right.
        await _goToPage(tester, 'Liked');
        expect(_headerTitles(tester), <String>['Liked']);
        final likedChevronX = tester.getTopLeft(chevron).dx;
        final gesture2 = await tester.startGesture(
          tester.getCenter(find.byType(TabBarView)),
        );
        final xs2 = <double>[likedChevronX];
        for (var i = 0; i < 8; i++) {
          await gesture2.moveBy(Offset(-0.05 * _phone.width, 0));
          await tester.pump(const Duration(milliseconds: 16));
          xs2.add(tester.getTopLeft(chevron).dx);
        }
        expect(_headerTitles(tester), <String>['Liked', 'Artists']);
        for (var i = 1; i < xs2.length; i++) {
          expect(xs2[i], greaterThanOrEqualTo(xs2[i - 1]));
        }
        expect(xs2.last, greaterThan(likedChevronX));
        await gesture2.up();
        await tester.pumpAndSettle();
      },
    );

    _testWidgetsWithCleanup('T5b RTL mirrors the dashes and the swipe', (
      tester,
    ) async {
      await _pumpPicker(tester, direction: TextDirection.rtl);

      expect(
        _centerX(
          tester,
          find.byKey(const ValueKey<String>('libraryPageDash-0')),
        ),
        greaterThan(
          _centerX(
            tester,
            find.byKey(const ValueKey<String>('libraryPageDash-1')),
          ),
        ),
      );
      expect(_pillIndex(tester), 0);
      await tester.fling(find.byType(TabBarView), const Offset(400, 0), 1500);
      await tester.pumpAndSettle();
      expect(_section(tester), LibrarySection.liked);
      expect(_pillIndex(tester), 1);
    });

    _testWidgetsWithCleanup(
      'T2b a picked page animates only between its two titles',
      (tester) async {
        await _pumpPicker(tester, animate: true);
        await tester.tap(_pickerButton);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(
          find.byKey(const ValueKey<String>('libraryPagePickerRow-radio')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          _headerTitles(tester),
          unorderedEquals(<String>['Albums', 'Radio']),
        );
        expect(_section(tester), LibrarySection.albums);

        await tester.pumpAndSettle();
        expect(_headerTitles(tester), <String>['Radio']);
        expect(_section(tester), LibrarySection.radio);
      },
    );

    _testWidgetsWithCleanup('T6 reduced motion picks in one pump', (
      tester,
    ) async {
      await _pumpPicker(tester);
      await _openPicker(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('libraryPagePickerRow-radio')),
      );
      await tester.pump();

      expect(_headerTitles(tester), <String>['Radio']);
      expect(_section(tester), LibrarySection.radio);
    });

    _testWidgetsWithCleanup('T7 tablet opens a popover, not a sheet', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pumpPicker(tester, viewport: const Size(1024, 1366));

      expect(find.byType(TabBar), findsNothing);
      await _openPicker(tester);
      expect(find.byType(BottomSheet), findsNothing);
      // The labelled, tappable item node itself is marked selected.
      expect(
        tester.getSemantics(
          find.byKey(const ValueKey<String>('libraryPagePickerRow-albums')),
        ),
        isSemantics(isSelected: true, hasTapAction: true),
      );
      semantics.dispose();
      expect(
        find.byKey(const ValueKey<String>('libraryPagePickerRow-albums')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('libraryPagePickerEditPages')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('libraryPagePickerRow-liked')),
      );
      await tester.pumpAndSettle();
      expect(_section(tester), LibrarySection.liked);
      expect(_headerTitles(tester), <String>['Liked']);
    });

    _testWidgetsWithCleanup('T8 Edit Pages opens the Library pages settings', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, _phone);
      await tester.pumpWidget(
        _buildLibraryScreenRouter(
          showPlaylistsPage: true,
          showRadioPage: true,
          overrides: _pickerOverrides(),
        ),
      );
      await tester.pumpAndSettle();
      await _openPicker(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('libraryPagePickerEditPages')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Interface settings libraryPages'), findsOneWidget);
    });

    _testWidgetsWithCleanup('T9 short chrome keeps the tab bar', (
      tester,
    ) async {
      await _pumpPicker(tester, viewport: const Size(844, 390));

      expect(find.byType(TabBar), findsOneWidget);
      expect(_pickerButton, findsNothing);
    });

    _testWidgetsWithCleanup('T10 the title survives 200 percent text', (
      tester,
    ) async {
      await _pumpPicker(tester, textScaler: const TextScaler.linear(2));

      expect(_headerTitles(tester), <String>['Albums']);
      expect(tester.takeException(), isNull);
    });

    const hydrating = LibrarySyncState(
      status: LibrarySyncStatus.running,
      stage: LibrarySyncStage.fetchingSongs,
      metadataReady: true,
      processed: 5,
      total: 10,
    );

    _testWidgetsWithCleanup(
      'T11 the ring shows in the phone header while syncing',
      (tester) async {
        await _pumpPicker(tester, sync: hydrating);

        final ring = find.byKey(LibrarySyncRing.buttonKey);
        expect(ring, findsOneWidget);
        expect(_pickerButton, findsOneWidget);
        expect(
          tester.getTopLeft(ring).dx,
          greaterThan(_centerX(tester, _pickerButton)),
        );
        expect(tester.getSize(ring), const Size(48, 48));
      },
    );

    _testWidgetsWithCleanup('T11b the idle header carries no ring', (
      tester,
    ) async {
      await _pumpPicker(tester);

      expect(find.byKey(LibrarySyncRing.buttonKey), findsNothing);
    });

    _testWidgetsWithCleanup(
      'T12 the ring sits at the end in RTL at 200 percent text',
      (tester) async {
        await _pumpPicker(
          tester,
          sync: hydrating,
          direction: TextDirection.rtl,
          textScaler: const TextScaler.linear(2),
        );

        final ring = find.byKey(LibrarySyncRing.buttonKey);
        expect(ring, findsOneWidget);
        expect(
          _centerX(tester, ring),
          lessThan(_centerX(tester, _pickerButton)),
        );
        expect(tester.takeException(), isNull);
      },
    );

    _testWidgetsWithCleanup('T13 the short-window tab row shows the ring', (
      tester,
    ) async {
      await _pumpPicker(
        tester,
        viewport: const Size(844, 390),
        sync: hydrating,
      );

      expect(find.byType(TabBar), findsOneWidget);
      final ring = find.byKey(LibrarySyncRing.buttonKey);
      expect(ring, findsOneWidget);
      expect(
        tester.getTopLeft(ring).dx,
        greaterThanOrEqualTo(tester.getTopRight(find.byType(TabBar)).dx),
      );
      expect(tester.takeException(), isNull);
    });

    // -- FP1 G5 P1: sheet reachability, handle, icons, dashes, toolbar inset --

    void dockInset(WidgetTester tester, double bottom) {
      final padding = FakeViewPadding(bottom: bottom);
      tester.view.padding = padding;
      tester.view.viewPadding = padding;
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
    }

    final editPages = find.byKey(
      const ValueKey<String>('libraryPagePickerEditPages'),
    );

    for (final dock in <(String, double)>[
      ('Floating', 76),
      ('Docked', 56),
      ('Compact', 40),
    ]) {
      _testWidgetsWithCleanup(
        'P1-1 ${dock.$1} dock: Edit Pages sits whole above the dock at 390x844',
        (tester) async {
          await _pumpPicker(tester);
          dockInset(tester, dock.$2);
          await tester.pump();
          await _openPicker(tester);

          expect(editPages, findsOneWidget);
          final rect = tester.getRect(editPages);
          expect(rect.bottom, lessThanOrEqualTo(844 - dock.$2 + 0.5));
          expect(rect.height, greaterThanOrEqualTo(56));
          expect(editPages.hitTestable(), findsOneWidget);
        },
      );
    }

    _testWidgetsWithCleanup(
      'P1-2 320x640 at text scale 2.0: Edit Pages is reachable above the dock',
      (tester) async {
        await _pumpPicker(
          tester,
          // 320x568 is a short window: the Library drops the picker for tabs.
          viewport: const Size(320, 640),
          textScaler: const TextScaler.linear(2),
        );
        dockInset(tester, 76);
        await tester.pump();
        await _openPicker(tester);

        await tester.scrollUntilVisible(
          editPages,
          80,
          scrollable: find
              .descendant(
                of: find.byType(BottomSheet),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pumpAndSettle();
        expect(tester.getRect(editPages).bottom, lessThanOrEqualTo(640 - 76));
        expect(tester.takeException(), isNull);
      },
    );

    _testWidgetsWithCleanup('P1-3 the phone picker sheet shows a drag handle', (
      tester,
    ) async {
      await _pumpPicker(tester);
      await _openPicker(tester);
      expect(
        tester.widget<BottomSheet>(find.byType(BottomSheet)).showDragHandle,
        isTrue,
      );
    });

    test('P1-4 librarySectionIcon is the outlined glyph set', () {
      expect(
        <LibrarySection, IconData>{
          for (final s in LibrarySection.values) s: librarySectionIcon(s),
        },
        <LibrarySection, IconData>{
          LibrarySection.albums: Icons.album_outlined,
          LibrarySection.liked: Icons.favorite_border_rounded,
          LibrarySection.artists: Icons.person_outline_rounded,
          LibrarySection.genres: Icons.sell_outlined,
          LibrarySection.playlists: Icons.queue_music_outlined,
          LibrarySection.radio: Icons.radio_outlined,
          LibrarySection.downloaded: Icons.download_done_outlined,
        },
      );
    });

    for (final dir in TextDirection.values) {
      _testWidgetsWithCleanup(
        'P1-5 phone ${dir.name}: the active dash starts with the title text',
        (tester) async {
          await _pumpPicker(tester, direction: dir);
          final title = find.descendant(
            of: _pickerButton,
            matching: find.text('Albums'),
          );
          final pill = tester.getRect(_activePill);
          final text = tester.getRect(title);
          final edge = dir == TextDirection.ltr
              ? (pill.left - text.left)
              : (pill.right - text.right);
          expect(edge.abs(), lessThanOrEqualTo(1));
        },
      );
    }

    _testWidgetsWithCleanup('P1-5 tablet dashes stay centred', (tester) async {
      await _pumpPicker(tester, viewport: const Size(1024, 1366));
      final box = tester.getRect(
        find.byKey(const ValueKey<String>('libraryPageDashes')),
      );
      expect(box.center.dx, closeTo(1024 / 2, 40));
    });

    // The toolbar inset follows the pane width that picks list vs grid, never
    // the form factor. P1-6 at 1024 is only a regression guard: it also holds
    // with the inset left null.
    for (final (width, height, inset) in <(double, double, double)>[
      (390, 1366, 16),
      (560, 1366, 16),
      (844, 390, 24),
      (1024, 1366, 24),
    ]) {
      _testWidgetsWithCleanup(
        'P1-6 Playlists toolbar count starts ${inset.toInt()} in at '
        '${width.toInt()}x${height.toInt()}',
        (tester) async {
          await _pumpPlaylistsTab(
            tester,
            viewport: Size(width, height),
            items: const <PlaylistLibraryItem>[
              PlaylistLibraryItem.normal(_roadTrip),
            ],
          );
          final count = tester.getTopLeft(find.text('1 playlist')).dx;
          expect(count, closeTo(inset, 1));
          if (width < kAdaptiveMediumWidth) {
            final lead = find.byType(PlaylistCoverThumb).first;
            expect(count, closeTo(tester.getTopLeft(lead).dx, 1));
          } else {
            expect(find.byType(ListTile), findsNothing);
          }
        },
      );
    }

    _testWidgetsWithCleanup(
      'P1-6 a narrow pane under a tablet-sized window still gets the 16 inset',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(1024, 1366));
        await tester.pumpWidget(
          const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 500,
                child: LibraryToolbar(
                  count: '3 items',
                  listRowsWhenNarrow: true,
                ),
              ),
            ),
          ),
        );
        expect(tester.getTopLeft(find.text('3 items')).dx, closeTo(16, 0.5));
      },
    );
  });

  tearDownAll(() async {
    await _testDatabase.close();
  });

  _testWidgetsWithCleanup(
    'disabled library pages offer a direct Interface settings recovery',
    (tester) async {
      await tester.pumpWidget(
        _buildLibraryScreenRouter(
          overrides: <Object?>[
            showAlbumsPageProvider.overrideWithValue(false),
            showLikedPageProvider.overrideWithValue(false),
            showGenresPageProvider.overrideWithValue(false),
            showDownloadedPageProvider.overrideWithValue(false),
          ],
          showArtistsPage: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No Library Pages Enabled'), findsOneWidget);
      final recovery = find.widgetWithText(FilledButton, 'Open Home & Library');
      expect(recovery, findsOneWidget);

      await tester.tap(recovery);
      await tester.pumpAndSettle();
      expect(find.text('Interface settings libraryPages'), findsOneWidget);
    },
  );

  group('Downloaded page chrome', () {
    final songs = <SongsTableData>[
      for (final (id, title) in <(String, String)>[
        ('a', 'Nights'),
        ('b', 'Redbone'),
      ])
        SongsTableData(
          id: id,
          title: title,
          artistName: 'Artist $id',
          isProvisional: false,
          isExternal: false,
        ),
    ];
    final tracks = <CachedTracksTableData>[
      for (final song in songs)
        CachedTracksTableData(
          songId: song.id,
          filePath: '/tmp/${song.id}.flac',
          storageKind: 'filesystem',
          fileSize: 2000000,
          format: 'flac',
          bitRate: 320,
          lastAccessedAt: DateTime(2026),
          cacheType: CacheType.permanent,
          downloadStatus: DownloadStatus.complete,
        ),
    ];

    Future<void> pumpDownloaded(
      WidgetTester tester,
      Size size, {
      double scale = 1,
      bool empty = false,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final desktop = size.width > 900;
      await _pumpLibraryScreen(
        tester,
        showPlaylistsPage: true,
        showRadioPage: true,
        textScaler: TextScaler.linear(scale),
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: desktop,
          viewportSize: size,
          safePadding: EdgeInsets.zero,
        ),
        desktopRuntime: desktop,
        overrides: <Object?>[
          ..._pickerOverrides(),
          permanentCachedTracksProvider.overrideWithValue(
            AsyncData(empty ? const <CachedTracksTableData>[] : tracks),
          ),
          permanentCacheStatsProvider.overrideWithValue(
            AsyncData(
              CacheStats(
                trackCount: empty ? 0 : tracks.length,
                totalBytes: empty ? 0 : tracks.length * 2000000,
              ),
            ),
          ),
          downloadRelatedSongsProvider.overrideWith(
            (ref) => Stream.value({for (final s in songs) s.id: s}),
          ),
          downloadQueueProvider.overrideWithValue(
            const AsyncData(<DownloadQueueTableData>[]),
          ),
          downloadFreeBytesProvider.overrideWith((ref) async => 41000000000),
        ],
      );
      await _goToPage(tester, 'Downloaded');
    }

    _testWidgetsWithCleanup(
      'touch page: toolbar count toggles storage, Play and Shuffle sit in it',
      (tester) async {
        await pumpDownloaded(tester, const Size(320, 640), scale: 1.3);
        expect(_section(tester), LibrarySection.downloaded);
        expect(find.byType(LibraryToolbar), findsOneWidget);
        expect(find.byTooltip('Play'), findsOneWidget);
        expect(find.byTooltip('Shuffle'), findsOneWidget);
        expect(find.byTooltip('Search'), findsOneWidget);
        final toggle = find.byKey(const ValueKey('downloadedStorageToggle'));
        expect(
          find.descendant(of: toggle, matching: find.text('2 songs · 3.8 MB')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('downloadedStoragePanel')),
          findsNothing,
        );
        await tester.tap(toggle);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('downloadedStoragePanel')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        // The panel is closed on every visit.
        await _pickPage(tester, LibrarySection.albums);
        await _pickPage(tester, LibrarySection.downloaded);
        expect(
          find.byKey(const ValueKey('downloadedStoragePanel')),
          findsNothing,
        );
      },
    );

    _testWidgetsWithCleanup('empty page shows no toolbar', (tester) async {
      await pumpDownloaded(tester, const Size(390, 844), empty: true);
      expect(find.text('Download Your First Track'), findsOneWidget);
      expect(find.byType(LibraryToolbar), findsNothing);
      expect(find.byTooltip('Search'), findsNothing);
    });

    _testWidgetsWithCleanup('wide page is the desktop page with a table', (
      tester,
    ) async {
      await pumpDownloaded(tester, const Size(1280, 800));
      expect(find.byKey(const ValueKey('libraryDesktopPage')), findsOneWidget);
      expect(find.byType(LibraryToolbar), findsNothing);
      expect(find.byType(LibraryTableHeader), findsOneWidget);
      expect(find.text('Format'), findsOneWidget);
      expect(find.text('Size'), findsOneWidget);
      expect(find.text('Nights'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('LibraryScreen', () {
    for (final active in [true, false]) {
      _testWidgetsWithCleanup(
        'type-to-filter ${active ? 'captures' : 'ignores'} keys when the '
        'Library tab is ${active ? 'visible' : 'hidden'}',
        (tester) async {
          await tester.pumpWidget(
            _buildLibraryScreen(
              active: active,
              overrides: [
                librarySyncControllerProvider.overrideWith(
                  () =>
                      _FakeLibrarySyncController(const LibrarySyncState.idle()),
                ),
              ],
            ),
          );
          await tester.pumpAndSettle();
          final handled = await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
          await tester.pumpAndSettle();
          final container = ProviderScope.containerOf(
            tester.element(find.byType(LibraryScreen)),
          );
          expect(handled, active);
          expect(container.read(libraryTypeFilterActiveProvider), active);
        },
      );
    }

    _testWidgetsWithCleanup(
      'Liked artist See all works when Artists is hidden',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await tester.pumpWidget(
          _buildLibraryScreenRouter(
            showArtistsPage: false,
            overrides: [
              showLikedPageProvider.overrideWithValue(true),
              likedArtistsProvider.overrideWithValue(
                const AsyncData([
                  ArtistsTableData(
                    id: 'hidden-artist',
                    name: 'Hidden page artist',
                    isExternal: false,
                    isProvisional: false,
                  ),
                ]),
              ),
              likedAlbumsRecentProvider.overrideWithValue(
                const AsyncData(<AlbumsTableData>[]),
              ),
              likedSongsProvider.overrideWithValue(
                const AsyncData(<SongsTableData>[]),
              ),
              likedAlbumSongsProvider.overrideWithValue(
                const AsyncData(<SongsTableData>[]),
              ),
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        await _goToPage(tester, 'Liked');
        await tester.pumpAndSettle();
        await tester.tap(find.text('See All'));
        await tester.pumpAndSettle();
        expect(find.byType(LikedArtistsAllScreen), findsOneWidget);
        expect(find.text('Hidden page artist'), findsOneWidget);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(LikedArtistsAllScreen)),
        );
        expect(container.read(showArtistsPageProvider), isFalse);
      },
    );

    _testWidgetsWithCleanup(
      'Liked download filter finds an album after the former first six',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await _pumpLibraryScreen(
          tester,
          overrides: [
            showLikedPageProvider.overrideWithValue(true),
            downloadedOnlyFilterProvider.overrideWith(
              _DownloadedOnlyEnabledController.new,
            ),
            downloadedContentIdsProvider.overrideWithValue(
              const AsyncData((
                albumIds: <String>{'later-liked-9'},
                artistIds: <String>{},
              )),
            ),
            downloadedSongIdsProvider.overrideWithValue(
              const AsyncData(<String>{}),
            ),
            likedAlbumsRecentProvider.overrideWithValue(
              AsyncData([
                for (var i = 0; i < 12; i++)
                  _likedAlbum(id: 'later-liked-$i', name: 'Recent album $i'),
              ]),
            ),
            likedArtistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            likedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            likedAlbumSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
          ],
        );
        await _goToPage(tester, 'Liked');
        await tester.pumpAndSettle();
        expect(find.text('Recent album 9'), findsOneWidget);
        expect(find.text('Recent album 0'), findsNothing);
        final shelf = tester.widget<ContentShelf>(
          find.byKey(const ValueKey('liked-albums-shelf')),
        );
        expect(shelf.itemCount, 1);
        expect(find.text('See All'), findsOneWidget);
      },
    );
    _testWidgetsWithCleanup(
      'Liked tab shows no Unavailable Items entry even with pending reviews',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await _pumpLibraryScreen(
          tester,
          overrides: [
            showLikedPageProvider.overrideWithValue(true),
            pendingUnavailableCountProvider.overrideWithValue(
              const AsyncData(3),
            ),
            likedAlbumsRecentProvider.overrideWithValue(
              const AsyncData(<AlbumsTableData>[]),
            ),
            likedArtistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            likedSongsProvider.overrideWithValue(
              AsyncData([
                _likedSong(id: 'liked-1', title: 'Liked one', albumId: 'al-1'),
              ]),
            ),
            likedAlbumSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
          ],
        );
        await _goToPage(tester, 'Liked');
        await tester.pumpAndSettle();
        expect(find.text('Liked one'), findsOneWidget);
        expect(find.textContaining('Unavailable Items'), findsNothing);
      },
    );
    _testWidgetsWithCleanup(
      'diagnostics scrolls the selected Liked collection through its existing owner',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        final songs = List.generate(
          30,
          (i) => _likedSong(
            id: 'scroll-$i',
            title: 'Scrollable $i',
            albumId: 'album',
          ),
        );
        await _pumpLibraryScreen(
          tester,
          overrides: [
            showLikedPageProvider.overrideWithValue(true),
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            likedAlbumsRecentProvider.overrideWithValue(const AsyncData([])),
            likedArtistsProvider.overrideWithValue(const AsyncData([])),
            likedSongsProvider.overrideWithValue(AsyncData(songs)),
          ],
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byType(LibraryScreen)),
        );
        container
            .read(librarySectionProvider.notifier)
            .setSection(LibrarySection.liked);
        await tester.pumpAndSettle();
        final scroll = container
            .read(libraryScrollDiagnosticsProvider.notifier)
            .scroll(500);
        await tester.pumpAndSettle();
        expect(await scroll, 500);
        expect(tester.takeException(), isNull);
      },
    );

    _testWidgetsWithCleanup(
      'phone Liked has two compact shelves and songs within one swipe',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        final albums = List.generate(
          20,
          (i) => _likedAlbum(id: 'liked-$i', name: 'Liked album $i'),
        );
        final artists = List.generate(
          20,
          (i) => ArtistsTableData(
            isProvisional: false,
            isExternal: false,
            id: 'liked-artist-$i',
            name: 'Liked artist $i',
          ),
        );
        final song = _likedSong(
          id: 'first-liked-song',
          title: 'First liked song',
          albumId: 'liked-0',
        );
        await _pumpLibraryScreen(
          tester,
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: false,
            viewportSize: const Size(390, 844),
            safePadding: EdgeInsets.zero,
          ),
          overrides: [
            showLikedPageProvider.overrideWithValue(true),
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
            likedAlbumsRecentProvider.overrideWithValue(AsyncData(albums)),
            likedArtistsProvider.overrideWithValue(AsyncData(artists)),
            likedSongsProvider.overrideWithValue(AsyncData([song])),
            likedAlbumSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
          ],
        );
        await _goToPage(tester, 'Liked');
        await tester.pumpAndSettle();
        final shelves = tester
            .widgetList<ContentShelf>(find.byType(ContentShelf))
            .toList();
        expect(shelves.length, 2);
        expect(shelves[0].extent, 80);
        expect(shelves[1].extent, 128);
        expect(shelves[0].showNextTooltip, isTrue);
        expect(shelves[1].showNextTooltip, isFalse);
        expect(shelves[1].itemCount, 6);
        final scroll = find.ancestor(
          of: find.text('First liked song'),
          matching: find.byType(CustomScrollView),
        );
        final start = tester.getRect(scroll).top;
        final row = find.ancestor(
          of: find.text('First liked song'),
          matching: find.byType(AdaptiveTrackRow),
        );
        expect(tester.getSize(row).height, 72);
        final more = find.descendant(
          of: row,
          matching: find.byIcon(Icons.more_vert),
        );
        expect(tester.getRect(more).center.dy, tester.getRect(row).center.dy);
        // The row, not its title: a title on one line sits lower in the row.
        expect(tester.getRect(row).top - start, lessThanOrEqualTo(440));
        expect(find.text('See All'), findsNWidgets(2));
        expect(tester.takeException(), isNull);
      },
    );

    _testWidgetsWithCleanup(
      'phone Liked song rows show the download glyph, not a button',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await _pumpLibraryScreen(
          tester,
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: false,
            viewportSize: const Size(390, 844),
            safePadding: EdgeInsets.zero,
          ),
          overrides: [
            showLikedPageProvider.overrideWithValue(true),
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
            likedAlbumsRecentProvider.overrideWithValue(
              const AsyncData(<AlbumsTableData>[]),
            ),
            likedArtistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            likedSongsProvider.overrideWithValue(
              AsyncData([
                _likedSong(
                  id: 'liked-song',
                  title: 'Liked song',
                  albumId: 'liked-0',
                ),
              ]),
            ),
            likedAlbumSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            songDownloadStateProvider.overrideWith(
              (ref, songId) => const SongDownloadState(
                status: SongDownloadStatus.downloaded,
              ),
            ),
          ],
        );
        await _goToPage(tester, 'Liked');
        await tester.pumpAndSettle();
        expect(find.text('Liked song'), findsOneWidget);
        expect(find.byType(SongDownloadStatusGlyph), findsOneWidget);
        expect(find.byType(SongDownloadStatusIcon), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    _testWidgetsWithCleanup(
      'underfilled album page loads a viewport buffer without scrolling',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(3440, 1440));
        final requests = <int>[];
        final albums = List.generate(
          240,
          (i) => _likedAlbum(id: 'album-$i', name: 'Album $i'),
        );
        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(240)),
            pagedAlbumsProvider.overrideWith((ref, request) {
              requests.add(request.limit);
              return Stream.value(albums.take(request.limit).toList());
            }),
          ],
        );
        expect(requests.first, 60);
        expect(requests.length, greaterThan(1));
        expect(requests.toSet().length, requests.length);
        expect(requests.last, lessThanOrEqualTo(240));
        expect(tester.takeException(), isNull);
      },
    );

    _testWidgetsWithCleanup(
      'album paging stops on error and retains the first page',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(3440, 1440));
        final requests = <int>[];
        final albums = List.generate(
          60,
          (i) => _likedAlbum(id: 'album-$i', name: 'Album $i'),
        );
        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(240)),
            pagedAlbumsProvider.overrideWith((ref, request) {
              requests.add(request.limit);
              return request.limit == 60
                  ? Stream.value(albums)
                  : Stream.error(StateError('fixture failure'));
            }),
          ],
        );
        await tester.pump(const Duration(seconds: 1));
        expect(requests, [60, 120]);
        expect(find.text('Album 0'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    _testWidgetsWithCleanup(
      'portrait phone Library puts the title picker and dashes above the pages',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await _pumpLibraryScreen(
          tester,
          overrides: [
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
        );

        expect(find.byType(AppBar), findsNothing);
        expect(find.byType(TabBar), findsNothing);
        // 52 title row, 4 + 4 dashes, 4 gap.
        expect(tester.getTopLeft(find.byType(TabBarView)).dy, 64);
      },
    );

    _testWidgetsWithCleanup(
      'phone Library tabs and filters remain usable at 200 percent text scale',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await _pumpLibraryScreen(
          tester,
          textScaler: const TextScaler.linear(2),
          showPlaylistsPage: true,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(40)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
        );

        expect(find.byType(TabBar), findsNothing);
        expect(find.text('Library'), findsNothing);
        expect(find.text('Albums'), findsOneWidget);
        expect(find.text('40 albums'), findsOneWidget);
        expect(find.byTooltip('Search'), findsOneWidget);
        expect(find.byTooltip('Filters'), findsOneWidget);
        // One row: the icons stay as tall as the row, the count gives way.
        expect(
          tester.getRect(find.byTooltip('Filters')).center.dy,
          closeTo(tester.getRect(find.byTooltip('Search')).center.dy, 2),
        );
        expect(tester.takeException(), isNull);
      },
    );

    _testWidgetsWithCleanup(
      'phone landscape drops the Library title for its tabs',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(844, 390));
        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
        );

        expect(find.byType(AppBar), findsOneWidget);
        // A 390 dp tall window is short: the tab bar alone heads the page.
        expect(find.text('Library'), findsNothing);
        expect(find.byType(TabBar), findsOneWidget);
      },
    );

    _testWidgetsWithCleanup(
      'desktop library uses the integrated workspace frame',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(1200, 900));
        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
          desktopIconsOnly: true,
        );

        expect(
          find.byKey(const ValueKey<String>('libraryDesktopWorkspaceToolbar')),
          findsOneWidget,
        );
        // An icon-only sidebar has no section links, so the page offers them.
        expect(
          find.byKey(const ValueKey<String>('libraryDesktopSectionTabs')),
          findsOneWidget,
        );
        expect(find.text('Library'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    _testWidgetsWithCleanup(
      'desktop library omits a duplicate header with a labeled rail',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(1200, 900));
        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
          sidebarShowsSections: true,
        );

        expect(
          find.byKey(const ValueKey<String>('libraryDesktopWorkspaceToolbar')),
          findsNothing,
        );
        expect(tester.takeException(), isNull);
      },
    );

    _testWidgetsWithCleanup(
      'renders two tabs and switches between local data lists',
      (tester) async {
        var syncNowCalls = 0;
        await _pumpLibraryScreen(
          tester,
          overrides: [
            showGenresPageProvider.overrideWithValue(false),
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(
                const LibrarySyncState.idle(),
                onSyncNow: () => syncNowCalls++,
              ),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[
                ArtistsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'artist-1',
                  name: 'Artist 1',
                  albumCount: 1,
                ),
              ]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(1)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[
                AlbumsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'album-1',
                  name: 'Album 1',
                  artistName: 'Artist 1',
                  songsHydrated: true,
                  artists: <ArtistRef>[],
                ),
              ]),
            ),
          ],
        );

        expect(_headerTitles(tester), <String>['Albums']);
        expect(find.text('Songs'), findsNothing);
        expect(find.text('Genres'), findsNothing);
        expect(find.text('Album 1'), findsOneWidget);

        await _goToPage(tester, 'Artists');
        await tester.pumpAndSettle();
        expect(find.text('Artist 1'), findsOneWidget);
        expect(syncNowCalls, 0);
      },
    );

    _testWidgetsWithCleanup('shows empty states across all tabs', (
      tester,
    ) async {
      await _pumpLibraryScreen(
        tester,
        overrides: [
          librarySyncControllerProvider.overrideWith(
            () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
          ),
          artistsProvider.overrideWithValue(
            const AsyncData(<ArtistsTableData>[]),
          ),
          albumCountProvider.overrideWithValue(const AsyncData(0)),
          pagedAlbumsProvider.overrideWith(
            (ref, request) => Stream.value(const <AlbumsTableData>[]),
          ),
        ],
      );

      expect(find.byType(EmptyState), findsOneWidget);
      expect(find.text('No Albums Found'), findsOneWidget);

      await _goToPage(tester, 'Artists');
      await tester.pumpAndSettle();
      expect(find.text('No Artists Found'), findsOneWidget);
    });

    group('phone pages pad for the floating dock', () {
      List<Object?> base({
        List<ArtistsTableData> artists = const <ArtistsTableData>[],
        int albumCount = 0,
        List<AlbumsTableData> albums = const <AlbumsTableData>[],
        List<Object?> extra = const <Object?>[],
      }) => [
        librarySyncControllerProvider.overrideWith(
          () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
        ),
        artistsProvider.overrideWithValue(AsyncData(artists)),
        albumCountProvider.overrideWithValue(AsyncData(albumCount)),
        pagedAlbumsProvider.overrideWith(
          (ref, request) => Stream.value(albums.take(request.limit).toList()),
        ),
        ...extra,
      ];

      for (final size in dockProbeSizes)
        _testWidgetsWithCleanup('albums grid @${size.width.toInt()}', (
          tester,
        ) async {
          final albums = [
            for (var i = 0; i < 60; i++)
              _likedAlbum(id: 'a-$i', name: 'Album $i'),
          ];
          await expectPageScrollsUnderDock(
            tester,
            () => _pumpLibraryScreen(
              tester,
              overrides: base(albumCount: 60, albums: albums),
            ),
            size: size,
          );
        });

      for (final size in dockProbeSizes)
        _testWidgetsWithCleanup('artists grid @${size.width.toInt()}', (
          tester,
        ) async {
          final artists = [
            for (var i = 0; i < 40; i++)
              ArtistsTableData(
                isProvisional: false,
                isExternal: false,
                id: 'artist-$i',
                name: 'Artist $i',
                albumCount: 1,
              ),
          ];
          await expectPageScrollsUnderDock(tester, () async {
            await _pumpLibraryScreen(
              tester,
              artistViewMode: 'grid',
              overrides: base(artists: artists),
            );
            await _switchToArtistsTab(tester);
          }, size: size);
        });

      for (final size in dockProbeSizes)
        _testWidgetsWithCleanup('liked songs @${size.width.toInt()}', (
          tester,
        ) async {
          final songs = [
            for (var i = 0; i < 30; i++)
              _likedSong(
                id: 'song-$i',
                title: 'Liked song $i',
                albumId: 'liked-0',
                track: i + 1,
              ),
          ];
          await expectPageScrollsUnderDock(tester, () async {
            await _pumpLibraryScreen(
              tester,
              overrides: base(
                extra: [
                  showLikedPageProvider.overrideWithValue(true),
                  likedAlbumsRecentProvider.overrideWithValue(
                    const AsyncData(<AlbumsTableData>[]),
                  ),
                  likedArtistsProvider.overrideWithValue(
                    const AsyncData(<ArtistsTableData>[]),
                  ),
                  likedSongsProvider.overrideWithValue(AsyncData(songs)),
                  likedAlbumSongsProvider.overrideWithValue(
                    const AsyncData(<SongsTableData>[]),
                  ),
                ],
              ),
            );
            await _goToPage(tester, 'Liked');
            await tester.pumpAndSettle();
          }, size: size);
        });
    });

    _testWidgetsWithCleanup('an empty tab under the dock does not scroll', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      const padding = FakeViewPadding(bottom: 76);
      tester.view.padding = padding;
      tester.view.viewPadding = padding;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.view.resetPadding();
        tester.view.resetViewPadding();
      });
      await _pumpLibraryScreen(
        tester,
        overrides: [
          librarySyncControllerProvider.overrideWith(
            () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
          ),
          artistsProvider.overrideWithValue(
            const AsyncData(<ArtistsTableData>[]),
          ),
          albumCountProvider.overrideWithValue(const AsyncData(0)),
          pagedAlbumsProvider.overrideWith(
            (ref, request) => Stream.value(const <AlbumsTableData>[]),
          ),
        ],
      );

      expect(find.text('No Albums Found'), findsOneWidget);
      // The empty state fills the viewport above the slot: no spacer after
      // it, so there is nothing to scroll.
      var checked = 0;
      for (final element in find.byType(Scrollable).evaluate()) {
        final position = (element as StatefulElement).state is ScrollableState
            ? (element.state as ScrollableState).position
            : null;
        if (position == null || position.axis != Axis.vertical) continue;
        if (position.viewportDimension < 400) continue;
        expect(position.maxScrollExtent, 0);
        checked++;
      }
      expect(checked, greaterThan(0));
    });

    _testWidgetsWithCleanup(
      'filtered-empty Library offers Show all and clears the active filter',
      (tester) async {
        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            downloadedOnlyFilterProvider.overrideWith(
              _DownloadedOnlyEnabledController.new,
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
        );

        expect(find.text('No Downloaded Content'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('libraryClearFiltersAction')),
          findsOneWidget,
        );

        await tester.tap(
          find.byKey(const ValueKey<String>('libraryClearFiltersAction')),
        );
        await tester.pumpAndSettle();

        expect(find.text('No Albums Found'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('libraryClearFiltersAction')),
          findsNothing,
        );
      },
    );

    _testWidgetsWithCleanup(
      'shows error state and retry action triggers syncNow',
      (tester) async {
        var syncNowCalls = 0;
        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(
                const LibrarySyncState.idle(),
                onSyncNow: () => syncNowCalls++,
              ),
            ),
            artistsProvider.overrideWithValue(
              AsyncError<List<ArtistsTableData>>(
                Exception('artists failed'),
                StackTrace.empty,
              ),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
        );

        await _switchToArtistsTab(tester);
        expect(find.byType(ErrorState), findsOneWidget);
        expect(find.text('Could Not Load Artists'), findsOneWidget);

        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();

        expect(syncNowCalls, 1);
      },
    );

    _testWidgetsWithCleanup('pull-to-refresh dispatches syncNow', (
      tester,
    ) async {
      var syncNowCalls = 0;
      await _pumpLibraryScreen(
        tester,
        overrides: [
          librarySyncControllerProvider.overrideWith(
            () => _FakeLibrarySyncController(
              const LibrarySyncState.idle(),
              onSyncNow: () => syncNowCalls++,
            ),
          ),
          artistsProvider.overrideWithValue(
            const AsyncData(<ArtistsTableData>[
              ArtistsTableData(
                isProvisional: false,
                isExternal: false,
                id: 'artist-1',
                name: 'Artist 1',
                albumCount: 1,
              ),
            ]),
          ),
          albumCountProvider.overrideWithValue(const AsyncData(0)),
          pagedAlbumsProvider.overrideWith(
            (ref, request) => Stream.value(const <AlbumsTableData>[]),
          ),
        ],
      );

      final refreshIndicator = tester.widget<RefreshIndicator>(
        find.byType(RefreshIndicator).first,
      );
      await refreshIndicator.onRefresh();

      expect(syncNowCalls, 1);
    });

    for (final page in <String>[
      'albums tab',
      'liked albums',
      'liked artists',
    ]) {
      _testWidgetsWithCleanup(
        'pull to refresh on $page retracts while the sync keeps running',
        (tester) async {
          setAdaptiveTestViewport(tester, const Size(390, 844));
          final overrides = <Object?>[
            showGenresPageProvider.overrideWithValue(false),
            librarySyncControllerProvider.overrideWith(_LongSyncController.new),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(
                page == 'albums tab'
                    ? <AlbumsTableData>[
                        for (var i = 0; i < 30; i++)
                          _likedAlbum(id: 'album-$i', name: 'Album $i'),
                      ]
                    : const <AlbumsTableData>[],
              ),
            ),
            likedAlbumsProvider.overrideWithValue(
              AsyncData(<AlbumsTableData>[
                for (var i = 0; i < 30; i++)
                  _likedAlbum(id: 'liked-$i', name: 'Liked $i'),
              ]),
            ),
            likedArtistsProvider.overrideWithValue(
              AsyncData(<ArtistsTableData>[
                for (var i = 0; i < 30; i++)
                  ArtistsTableData(
                    id: 'artist-$i',
                    name: 'Artist $i',
                    isExternal: false,
                    isProvisional: false,
                  ),
              ]),
            ),
          ];
          if (page == 'albums tab') {
            await _pumpLibraryScreen(tester, overrides: overrides);
          } else {
            await tester.pumpWidget(
              ProviderScope(
                overrides: withTestDatabase(
                  _testDatabase,
                  overrides: <Object?>[
                    serverConfigStateProvider.overrideWithValue(
                      const AsyncData<ServerConfigModel?>(null),
                    ),
                    subsonicApiProvider.overrideWithValue(null),
                    ...overrides,
                  ].cast(),
                ),
                child: MaterialApp(
                  theme: testTheme(),
                  localizationsDelegates: navisLocalizationsDelegates,
                  supportedLocales: AppLocalizations.supportedLocales,
                  home: page == 'liked albums'
                      ? const LikedAlbumsAllScreen()
                      : const LikedArtistsAllScreen(),
                ),
              ),
            );
            await tester.pumpAndSettle();
          }

          await tester.fling(
            // Not the tab bar: it scrolls when its labels do not fit.
            find
                .byWidgetPredicate(
                  (w) => w is Scrollable && w.axis == Axis.vertical,
                )
                .last,
            const Offset(0, 400),
            1000,
          );
          // The sync is still running (its future is pending), yet the pull
          // spinner must be gone within a second.
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          expect(_LongSyncController.pending, isNotNull);
          expect(find.byType(RefreshProgressIndicator), findsNothing);
          expect(find.byKey(LibrarySyncRing.buttonKey), findsOneWidget);
          _LongSyncController.pending!.complete(const LibrarySyncState.idle());
          await tester.pump();
        },
      );
    }

    _testWidgetsWithCleanup(
      'sync details show a live song-index reference without a progress share',
      (tester) async {
        await _pumpLibraryScreen(
          tester,
          settle: false,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(
                const LibrarySyncState(
                  status: LibrarySyncStatus.running,
                  stage: LibrarySyncStage.fetchingSongs,
                  metadataReady: true,
                  fastPathActive: true,
                  songIndexEntriesScanned: 50000,
                  processed: 0,
                  total: 301,
                  pendingHydrationCount: 301,
                ),
              ),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
        );

        await _openSyncDetails(tester);
        expect(
          find.text('Metadata ready. Scanning song index (50,000 songs found)'),
          findsOneWidget,
        );
        expectSyncIndeterminate(tester);
        expect(find.textContaining('%'), findsNothing);
      },
    );

    _testWidgetsWithCleanup(
      'sync details show metadata-ready hydration progress',
      (tester) async {
        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(
                const LibrarySyncState(
                  status: LibrarySyncStatus.running,
                  stage: LibrarySyncStage.fetchingSongs,
                  metadataReady: true,
                  processed: 5,
                  total: 10,
                  pendingHydrationCount: 5,
                  hydrationThroughputAlbumsPerSecond: 2.5,
                ),
              ),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
        );

        expect(find.byKey(LibrarySyncRing.buttonKey), findsOneWidget);
        expect(_syncSpinner(tester).value, 0.5);
        await _openSyncDetails(tester);
        expect(
          find.text(
            'Metadata ready. Fetching remaining album details (5/10, 5 remaining, 2.5 albums/s)',
          ),
          findsOneWidget,
        );
        expect(find.text('50%'), findsOneWidget);
      },
    );

    for (final offline in <bool>[false, true]) {
      _testWidgetsWithCleanup(
        'idle hydration backlog shows no Library ring or card'
        '${offline ? ' while offline' : ''}',
        (tester) async {
          await _pumpLibraryScreen(
            tester,
            overrides: [
              if (offline)
                serverReachabilityControllerProvider.overrideWith(
                  _OfflineReachabilityController.new,
                ),
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(
                  LibrarySyncState(
                    status: LibrarySyncStatus.idle,
                    stage: LibrarySyncStage.idle,
                    lastSyncedAt: DateTime(2026, 9, 21, 8),
                    pendingHydrationCount: 3,
                  ),
                ),
              ),
              artistsProvider.overrideWithValue(
                const AsyncData(<ArtistsTableData>[]),
              ),
              albumCountProvider.overrideWithValue(const AsyncData(0)),
              pagedAlbumsProvider.overrideWith(
                (ref, request) => Stream.value(const <AlbumsTableData>[]),
              ),
            ],
          );

          // The backlog is reported in Sync settings instead.
          expect(find.byKey(LibrarySyncRing.buttonKey), findsNothing);
          expect(find.byKey(LibrarySyncFailedCard.bannerKey), findsNothing);
          expect(find.textContaining('loading details'), findsNothing);
        },
      );
    }

    for (final liked in <String>['albums', 'artists']) {
      _testWidgetsWithCleanup(
        'Liked $liked screen shows the sync ring and the failed card',
        (tester) async {
          setAdaptiveTestViewport(tester, const Size(390, 844));
          await tester.pumpWidget(
            ProviderScope(
              overrides: withTestDatabase(
                _testDatabase,
                overrides: <Object?>[
                  serverConfigStateProvider.overrideWithValue(
                    const AsyncData<ServerConfigModel?>(null),
                  ),
                  subsonicApiProvider.overrideWithValue(null),
                  librarySyncControllerProvider.overrideWith(
                    () => _FakeLibrarySyncController(
                      const LibrarySyncState(
                        status: LibrarySyncStatus.failed,
                        stage: LibrarySyncStage.completed,
                        errorMessage: 'Connection lost',
                      ),
                    ),
                  ),
                  likedAlbumsProvider.overrideWithValue(
                    const AsyncData(<AlbumsTableData>[]),
                  ),
                  likedArtistsProvider.overrideWithValue(
                    const AsyncData(<ArtistsTableData>[]),
                  ),
                ].cast(),
              ),
              child: MaterialApp(
                theme: testTheme(),
                localizationsDelegates: navisLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: liked == 'albums'
                    ? const LikedAlbumsAllScreen()
                    : const LikedArtistsAllScreen(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byKey(LibrarySyncRing.buttonKey), findsOneWidget);
          expect(find.byKey(LibrarySyncFailedCard.bannerKey), findsOneWidget);
          expect(find.text('Connection lost'), findsOneWidget);
        },
      );
    }

    _testWidgetsWithCleanup(
      'sync ring keeps candidate discovery progress indeterminate',
      (tester) async {
        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(
                const LibrarySyncState(
                  status: LibrarySyncStatus.running,
                  stage: LibrarySyncStage.fetchingAlbums,
                  candidateGeneration: 4,
                  candidateStatus: 'collecting',
                  processed: 500,
                  total: 1000,
                ),
              ),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
          settle: false,
        );
        await tester.pump(const Duration(seconds: 1));

        expectSyncIndeterminate(tester);
      },
    );

    _testWidgetsWithCleanup('running sync details expose the cancel action', (
      tester,
    ) async {
      var cancelCalls = 0;
      await _pumpLibraryScreen(
        tester,
        overrides: [
          librarySyncControllerProvider.overrideWith(
            () => _FakeLibrarySyncController(
              const LibrarySyncState(
                status: LibrarySyncStatus.running,
                stage: LibrarySyncStage.preparing,
              ),
              onCancel: () => cancelCalls++,
            ),
          ),
          artistsProvider.overrideWithValue(
            const AsyncData(<ArtistsTableData>[]),
          ),
          albumCountProvider.overrideWithValue(const AsyncData(0)),
          pagedAlbumsProvider.overrideWith(
            (ref, request) => Stream.value(const <AlbumsTableData>[]),
          ),
        ],
        settle: false,
      );

      await _openSyncDetails(tester);
      await tester.tap(find.byKey(LibrarySyncDetails.cancelKey));
      expect(cancelCalls, 1);
    });

    _testWidgetsWithCleanup('failed sync card exposes retry and dismiss', (
      tester,
    ) async {
      var retryCalls = 0;
      await _pumpLibraryScreen(
        tester,
        overrides: [
          librarySyncControllerProvider.overrideWith(
            () => _FakeLibrarySyncController(
              const LibrarySyncState(
                status: LibrarySyncStatus.failed,
                stage: LibrarySyncStage.completed,
                errorMessage: 'Connection lost',
              ),
              onSyncNow: () => retryCalls++,
            ),
          ),
          artistsProvider.overrideWithValue(
            const AsyncData(<ArtistsTableData>[]),
          ),
          albumCountProvider.overrideWithValue(const AsyncData(0)),
          pagedAlbumsProvider.overrideWith(
            (ref, request) => Stream.value(const <AlbumsTableData>[]),
          ),
        ],
      );

      expect(find.text('Last sync failed'), findsOneWidget);
      expect(find.text('Connection lost'), findsOneWidget);
      await tester.tap(find.byKey(LibrarySyncFailedCard.retryKey));
      await tester.pump();
      expect(retryCalls, 1);

      await tester.tap(find.byKey(LibrarySyncFailedCard.dismissKey));
      await tester.pump();
      expect(find.byKey(LibrarySyncFailedCard.bannerKey), findsNothing);
      // The ring stays: the failure is still reachable from the header.
      expect(find.byKey(LibrarySyncRing.buttonKey), findsOneWidget);
    });

    _testWidgetsWithCleanup(
      'artist alphabet rail drag jumps to later sections',
      (tester) async {
        final artists = <ArtistsTableData>[
          for (var i = 0; i < 26; i++)
            ArtistsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'artist-$i',
              name: '${String.fromCharCode(65 + i)} Artist',
              albumCount: 1,
            ),
        ];

        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(AsyncData(artists)),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
        );
        await _switchToArtistsTab(tester);

        final rail = find.byKey(const Key('artistAlphabetRail'));
        final railTopLeft = tester.getTopLeft(rail);
        final railSize = tester.getSize(rail);
        final railCenterX = railTopLeft.dx + (railSize.width / 2);
        final start = Offset(railCenterX, railTopLeft.dy + 4);
        final end = Offset(railCenterX, railTopLeft.dy + railSize.height - 4);

        final gesture = await tester.startGesture(start);
        await gesture.moveTo(end);
        await gesture.up();
        await tester.pumpAndSettle();

        final jumpedToLateSection =
            find.text('X Artist').evaluate().isNotEmpty ||
            find.text('Y Artist').evaluate().isNotEmpty ||
            find.text('Z Artist').evaluate().isNotEmpty;
        expect(jumpedToLateSection, isTrue);
      },
    );

    _testWidgetsWithCleanup(
      'artist alphabet rail shows scrub overlay while dragging',
      (tester) async {
        final artists = <ArtistsTableData>[
          for (var i = 0; i < 10; i++)
            ArtistsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'artist-$i',
              name: '${String.fromCharCode(65 + i)} Artist',
              albumCount: 1,
            ),
        ];

        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(AsyncData(artists)),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
        );
        await _switchToArtistsTab(tester);

        final rail = find.byKey(const Key('artistAlphabetRail'));
        final railTopLeft = tester.getTopLeft(rail);
        final railSize = tester.getSize(rail);
        final railCenterX = railTopLeft.dx + (railSize.width / 2);
        final start = Offset(railCenterX, railTopLeft.dy + 4);

        final gesture = await tester.startGesture(start);
        await tester.pump();
        expect(find.byKey(const Key('artistAlphabetOverlay')), findsOneWidget);

        await gesture.moveBy(const Offset(0, 80));
        await tester.pump();
        expect(find.byKey(const Key('artistAlphabetOverlay')), findsOneWidget);

        await gesture.up();
        await tester.pump();
        expect(find.byKey(const Key('artistAlphabetOverlay')), findsNothing);
      },
    );

    _testWidgetsWithCleanup(
      'artist alphabet rail only shows available artist initials',
      (tester) async {
        final artists = <ArtistsTableData>[
          const ArtistsTableData(
            isProvisional: false,
            isExternal: false,
            id: 'artist-a',
            name: 'A Artist',
            albumCount: 1,
          ),
          const ArtistsTableData(
            isProvisional: false,
            isExternal: false,
            id: 'artist-m',
            name: 'M Artist',
            albumCount: 1,
          ),
        ];

        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(AsyncData(artists)),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
        );
        await _switchToArtistsTab(tester);

        expect(find.text('A'), findsWidgets);
        expect(find.text('M'), findsWidgets);
        expect(find.text('B'), findsNothing);
      },
    );

    _testWidgetsWithCleanup('manual artist scroll updates active rail letter', (
      tester,
    ) async {
      final artists = <ArtistsTableData>[
        for (var i = 0; i < 26; i++)
          ArtistsTableData(
            isProvisional: false,
            isExternal: false,
            id: 'artist-$i',
            name: '${String.fromCharCode(65 + i)} Artist',
            albumCount: 1,
          ),
      ];

      await _pumpLibraryScreen(
        tester,
        overrides: [
          librarySyncControllerProvider.overrideWith(
            () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
          ),
          artistsProvider.overrideWithValue(AsyncData(artists)),
          albumCountProvider.overrideWithValue(const AsyncData(0)),
          pagedAlbumsProvider.overrideWith(
            (ref, request) => Stream.value(const <AlbumsTableData>[]),
          ),
        ],
      );
      await _switchToArtistsTab(tester);

      await tester.drag(
        find.byType(ScrollablePositionedList),
        const Offset(0, -900),
      );
      await tester.pumpAndSettle();

      final active = tester.widget<Text>(
        find.byKey(const Key('artistRailActiveLetter')),
      );
      expect(active.data, isNot('A'));
    });

    _testWidgetsWithCleanup(
      'tapping an artist rail letter jumps to its section',
      (tester) async {
        final artists = <ArtistsTableData>[
          for (var i = 0; i < 26; i++)
            ArtistsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'artist-$i',
              name: '${String.fromCharCode(65 + i)} Artist',
              albumCount: 1,
            ),
        ];

        await _pumpLibraryScreen(
          tester,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(AsyncData(artists)),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
          ],
        );
        await _switchToArtistsTab(tester);

        final rail = find.byKey(const Key('artistAlphabetRail'));
        final railM = find.descendant(of: rail, matching: find.text('M'));
        expect(railM, findsOneWidget);

        await tester.tap(railM);
        await tester.pumpAndSettle();

        final active = tester.widget<Text>(
          find.byKey(const Key('artistRailActiveLetter')),
        );
        expect(active.data, 'M');
        expect(find.text('M Artist'), findsWidgets);
      },
    );

    _testWidgetsWithCleanup('shows radio tab when enabled by settings', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: withTestDatabase(
            _testDatabase,
            overrides: [
              showRadioPageProvider.overrideWithValue(true),
              showArtistsPageProvider.overrideWithValue(true),
              showPlaylistsPageProvider.overrideWithValue(false),
              artistViewModeProvider.overrideWithValue('list'),
              serverConfigStateProvider.overrideWithValue(
                const AsyncData<ServerConfigModel?>(null),
              ),
              subsonicApiProvider.overrideWithValue(null),
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
              ),
              artistsProvider.overrideWithValue(
                const AsyncData(<ArtistsTableData>[]),
              ),
              albumCountProvider.overrideWithValue(const AsyncData(0)),
              pagedAlbumsProvider.overrideWith(
                (ref, request) => Stream.value(const <AlbumsTableData>[]),
              ),
              radioStationsProvider.overrideWith(
                (ref) async => const <InternetRadioStation>[],
              ),
            ],
          ),
          child: MaterialApp(
            theme: testTheme(),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const LibraryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await _openPicker(tester);
      expect(
        find.byKey(const ValueKey<String>('libraryPagePickerRow-radio')),
        findsOneWidget,
      );
    });

    _testWidgetsWithCleanup(
      'Library filters persist across sections and explicit clears restore results',
      (tester) async {
        final container = ProviderContainer(
          overrides: withTestDatabase(
            _testDatabase,
            overrides: [
              showRadioPageProvider.overrideWithValue(true),
              showArtistsPageProvider.overrideWithValue(true),
              showPlaylistsPageProvider.overrideWithValue(false),
              artistViewModeProvider.overrideWithValue('list'),
              serverConfigStateProvider.overrideWithValue(
                const AsyncData<ServerConfigModel?>(null),
              ),
              subsonicApiProvider.overrideWithValue(null),
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
              ),
              artistsProvider.overrideWithValue(
                const AsyncData(<ArtistsTableData>[]),
              ),
              albumCountProvider.overrideWithValue(const AsyncData(0)),
              pagedAlbumsProvider.overrideWith(
                (ref, request) => Stream.value(const <AlbumsTableData>[]),
              ),
              radioStationsProvider.overrideWith(
                (ref) async => const <InternetRadioStation>[
                  InternetRadioStation(
                    id: 'radio-test',
                    name: 'Navis Test Radio',
                    streamUrl: 'https://example.com/radio',
                  ),
                ],
              ),
            ],
          ),
        );
        addTearDown(container.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: testTheme(),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const LibraryScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await _goToPage(tester, 'Radio');
        await tester.pumpAndSettle();
        container
            .read(libraryTypeFilterDiagnosticsProvider.notifier)
            .setQuery('lofi');
        await tester.pumpAndSettle();

        expect(find.text('No Stations Match \u201clofi\u201d'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('radioClearTypeFilterAction')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Navis Test Radio'), findsOneWidget);

        await _goToPage(tester, 'Artists');
        await tester.pumpAndSettle();
        container
            .read(libraryTypeFilterDiagnosticsProvider.notifier)
            .setQuery('guest');
        await tester.pumpAndSettle();

        expect(find.text('No results for "guest"'), findsOneWidget);
        expect(find.text('Filtering: "guest"'), findsOneWidget);
        expect(find.byIcon(Icons.close_rounded), findsOneWidget);
        await _goToPage(tester, 'Radio');
        await tester.pumpAndSettle();
        expect(
          find.text('No Stations Match \u201cguest\u201d'),
          findsOneWidget,
        );
        expect(find.text('Filtering: "guest"'), findsOneWidget);
        container
            .read(libraryTypeFilterDiagnosticsProvider.notifier)
            .setQuery('');
        await tester.pumpAndSettle();

        // Typed filters persist just like diagnostics commands.
        await tester.sendKeyEvent(LogicalKeyboardKey.keyX, character: 'x');
        await tester.pumpAndSettle();
        expect(find.text('No Stations Match \u201cx\u201d'), findsOneWidget);
        await _goToPage(tester, 'Artists');
        await tester.pumpAndSettle();
        expect(find.text('Filtering: "x"'), findsOneWidget);
        await _goToPage(tester, 'Radio');
        await tester.pumpAndSettle();
        expect(find.text('No Stations Match \u201cx\u201d'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('Navis Test Radio'), findsOneWidget);
        await _goToPage(tester, 'Artists');
        await tester.pumpAndSettle();
        for (final clear in <String?>['', null]) {
          container
              .read(libraryTypeFilterDiagnosticsProvider.notifier)
              .setQuery('guest');
          await tester.pumpAndSettle();
          expect(find.text('Filtering: "guest"'), findsOneWidget);
          container
              .read(libraryTypeFilterDiagnosticsProvider.notifier)
              .setQuery(clear);
          await tester.pumpAndSettle();
          expect(find.text('Filtering: "guest"'), findsNothing);
        }
      },
    );

    _testWidgetsWithCleanup(
      'playlists tab groups ListenBrainz playlists before other playlists under headers',
      (tester) async {
        await tester.pumpWidget(
          _buildLibraryScreenRouter(
            showPlaylistsPage: true,
            overrides: [
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
              ),
              albumCountProvider.overrideWithValue(const AsyncData(0)),
              pagedAlbumsProvider.overrideWith(
                (ref, request) => Stream.value(const <AlbumsTableData>[]),
              ),
              artistsProvider.overrideWithValue(
                const AsyncData(<ArtistsTableData>[]),
              ),
              playlistSyncProvider.overrideWith((ref) async {}),
              playlistLibraryItemsProvider.overrideWithValue(
                AsyncData<List<PlaylistLibraryItem>>(<PlaylistLibraryItem>[
                  PlaylistLibraryItem.virtual(
                    _virtualPlaylist(
                      identifier: 'jams',
                      title: 'Weekly Jams',
                      sourcePatch: 'weekly-jams',
                    ),
                  ),
                  const PlaylistLibraryItem.normal(
                    PlaylistsTableData(
                      isLocal: false,
                      id: 'server-mix',
                      name: 'Server Mix',
                      songCount: 3,
                    ),
                    section: PlaylistLibrarySection.other,
                  ),
                ]),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await _goToPage(tester, 'Playlists');
        await tester.pumpAndSettle();

        expect(find.text('Weekly Jams'), findsOneWidget);
        expect(find.text('0 of 1 available • ListenBrainz'), findsOneWidget);
        expect(find.text('Server Mix'), findsOneWidget);
        expect(find.text('Made for You'), findsOneWidget);
        expect(find.text('Other Playlists'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Weekly Jams')).dy,
          lessThan(tester.getTopLeft(find.text('Server Mix')).dy),
        );
      },
    );

    // A list just below the grid breakpoint and a grid; both shorter than the page.
    for (final size in const [Size(599, 900), Size(700, 900)]) {
      _testWidgetsWithCleanup(
        'pulling a short playlists tab refreshes it at ${size.width.toInt()}',
        (tester) async {
          setAdaptiveTestViewport(tester, size);
          var syncs = 0;
          await tester.pumpWidget(
            _buildLibraryScreenRouter(
              showPlaylistsPage: true,
              overrides: [
                librarySyncControllerProvider.overrideWith(
                  () =>
                      _FakeLibrarySyncController(const LibrarySyncState.idle()),
                ),
                albumCountProvider.overrideWithValue(const AsyncData(0)),
                pagedAlbumsProvider.overrideWith(
                  (ref, request) => Stream.value(const <AlbumsTableData>[]),
                ),
                artistsProvider.overrideWithValue(
                  const AsyncData(<ArtistsTableData>[]),
                ),
                playlistSyncProvider.overrideWith((ref) async => syncs++),
                playlistLibraryItemsProvider.overrideWithValue(
                  const AsyncData<List<PlaylistLibraryItem>>(
                    <PlaylistLibraryItem>[
                      PlaylistLibraryItem.normal(
                        PlaylistsTableData(
                          isLocal: false,
                          id: 'server-mix',
                          name: 'Server Mix',
                          songCount: 3,
                        ),
                        section: PlaylistLibrarySection.yours,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
          await tester.pumpAndSettle();
          await _goToPage(tester, 'Playlists');
          await tester.pumpAndSettle();
          final before = syncs;

          await tester.fling(
            find.byKey(const PageStorageKey<String>('library-playlists')),
            const Offset(0, 400),
            1000,
          );
          await tester.pumpAndSettle();

          expect(syncs, before + 1);
        },
      );
    }

    _testWidgetsWithCleanup(
      'playlists tab lists Trending Now under the weekly playlists',
      (tester) async {
        // Just below the grid breakpoint, wide enough for the whole tab strip.
        setAdaptiveTestViewport(tester, const Size(599, 900));
        await tester.pumpWidget(
          _buildLibraryScreenRouter(
            showPlaylistsPage: true,
            overrides: [
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
              ),
              albumCountProvider.overrideWithValue(const AsyncData(0)),
              pagedAlbumsProvider.overrideWith(
                (ref, request) => Stream.value(const <AlbumsTableData>[]),
              ),
              artistsProvider.overrideWithValue(
                const AsyncData(<ArtistsTableData>[]),
              ),
              playlistSyncProvider.overrideWith((ref) async {}),
              playlistLibraryItemsProvider.overrideWithValue(
                AsyncData<List<PlaylistLibraryItem>>(<PlaylistLibraryItem>[
                  PlaylistLibraryItem.virtual(
                    _virtualPlaylist(
                      identifier: 'jams',
                      title: 'Weekly Jams',
                      sourcePatch: 'weekly-jams',
                    ),
                  ),
                  const PlaylistLibraryItem.trending(<ResolvedArtistTopTrack>[
                    ResolvedArtistTopTrack(
                      rank: 1,
                      title: 'One',
                      artist: 'A',
                      resolvedSong: Song(id: 's1', title: 'One'),
                    ),
                    ResolvedArtistTopTrack(rank: 2, title: 'Two', artist: 'A'),
                  ]),
                  const PlaylistLibraryItem.normal(
                    PlaylistsTableData(
                      isLocal: false,
                      id: 'server-mix',
                      name: 'Server Mix',
                      songCount: 3,
                    ),
                    section: PlaylistLibrarySection.other,
                  ),
                ]),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await _goToPage(tester, 'Playlists');
        await tester.pumpAndSettle();

        expect(find.text('Trending Now'), findsOneWidget);
        expect(find.text('1 of 2 available • Deezer'), findsOneWidget);
        final weekly = tester.getTopLeft(find.text('Weekly Jams')).dy;
        final trending = tester.getTopLeft(find.text('Trending Now')).dy;
        expect(weekly, lessThan(trending));
        expect(
          trending,
          lessThan(tester.getTopLeft(find.text('Other Playlists')).dy),
        );

        await tester.tap(find.text('Trending Now'));
        await tester.pumpAndSettle();
        expect(find.text('Trending detail'), findsOneWidget);
      },
    );

    _testWidgetsWithCleanup(
      'a server playlist read failure keeps Trending listed with a retry row',
      (tester) async {
        var reads = 0;
        await tester.pumpWidget(
          _buildLibraryScreenRouter(
            showPlaylistsPage: true,
            overrides: [
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
              ),
              albumCountProvider.overrideWithValue(const AsyncData(0)),
              pagedAlbumsProvider.overrideWith(
                (ref, request) => Stream.value(const <AlbumsTableData>[]),
              ),
              artistsProvider.overrideWithValue(
                const AsyncData(<ArtistsTableData>[]),
              ),
              playlistSyncProvider.overrideWith((ref) async {}),
              integrationPolicyProvider.overrideWithValue(
                const IntegrationPolicy(),
              ),
              integrationAccountScopeProvider.overrideWithValue('account'),
              homeTrendingProvider.overrideWith(
                (ref) => Stream.value(const <ResolvedArtistTopTrack>[]),
              ),
              listenBrainzDiscoverStreamProvider.overrideWith(
                (ref) => Stream.value(const <ListenBrainzDiscoverPlaylist>[]),
              ),
              playlistListProvider.overrideWith((ref) {
                reads++;
                return reads == 1
                    ? Stream<List<PlaylistsTableData>>.error(
                        StateError('database'),
                      )
                    : Stream.value(const <PlaylistsTableData>[
                        PlaylistsTableData(
                          isLocal: false,
                          id: 'server-mix',
                          name: 'Server Mix',
                          songCount: 3,
                        ),
                      ]);
              }),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await _goToPage(tester, 'Playlists');
        await tester.pumpAndSettle();

        // Trending stays findable; the failure shows under it.
        expect(find.text('Trending Now'), findsOneWidget);
        final errorRow = find.byKey(
          const ValueKey<String>('library-playlists-load-error'),
        );
        expect(errorRow, findsOneWidget);
        expect(
          tester.getTopLeft(errorRow).dy,
          greaterThan(tester.getTopLeft(find.text('Trending Now')).dy),
        );
        expect(find.text('Server Mix'), findsNothing);

        await tester.tap(
          find.descendant(of: errorRow, matching: find.text('Retry')),
        );
        await tester.pumpAndSettle();

        expect(reads, 2);
        expect(errorRow, findsNothing);
        expect(find.text('Trending Now'), findsOneWidget);
        expect(find.text('Server Mix'), findsOneWidget);
      },
    );

    _testWidgetsWithCleanup(
      'playlists tab shows no section headers when only one section has rows',
      (tester) async {
        // Just below the grid breakpoint, wide enough for the whole tab strip.
        setAdaptiveTestViewport(tester, const Size(599, 900));
        await tester.pumpWidget(
          _buildLibraryScreenRouter(
            showPlaylistsPage: true,
            overrides: [
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
              ),
              albumCountProvider.overrideWithValue(const AsyncData(0)),
              pagedAlbumsProvider.overrideWith(
                (ref, request) => Stream.value(const <AlbumsTableData>[]),
              ),
              artistsProvider.overrideWithValue(
                const AsyncData(<ArtistsTableData>[]),
              ),
              playlistSyncProvider.overrideWith((ref) async {}),
              playlistLibraryItemsProvider.overrideWithValue(
                AsyncData<List<PlaylistLibraryItem>>(<PlaylistLibraryItem>[
                  PlaylistLibraryItem.virtual(
                    _virtualPlaylist(
                      identifier: 'exploration',
                      title: 'Weekly Exploration',
                      sourcePatch: 'weekly-exploration',
                      coverArts: const <String>[
                        'cover-1',
                        'cover-2',
                        'cover-3',
                        'cover-4',
                      ],
                    ),
                  ),
                ]),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await _goToPage(tester, 'Playlists');
        await tester.pumpAndSettle();

        expect(find.text('Weekly Exploration'), findsOneWidget);
        expect(find.byType(ListenBrainzPlaylistArtwork), findsOneWidget);
        expect(find.byType(CoverArtImage), findsNWidgets(4));
        expect(find.text('Made for You'), findsNothing);
      },
    );

    _testWidgetsWithCleanup(
      'device playlist rows tile their covers; server and empty ones do not',
      (tester) async {
        // Just below the grid breakpoint, wide enough for the whole tab strip.
        setAdaptiveTestViewport(tester, const Size(599, 900));
        await tester.pumpWidget(
          _buildLibraryScreenRouter(
            showPlaylistsPage: true,
            overrides: [
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
              ),
              albumCountProvider.overrideWithValue(const AsyncData(0)),
              pagedAlbumsProvider.overrideWith(
                (ref, request) => Stream.value(const <AlbumsTableData>[]),
              ),
              artistsProvider.overrideWithValue(
                const AsyncData(<ArtistsTableData>[]),
              ),
              playlistSyncProvider.overrideWith((ref) async {}),
              playlistLibraryItemsProvider.overrideWithValue(
                const AsyncData<List<PlaylistLibraryItem>>(
                  <PlaylistLibraryItem>[
                    PlaylistLibraryItem.normal(_deviceMix),
                    PlaylistLibraryItem.normal(
                      PlaylistsTableData(
                        isLocal: true,
                        id: 'local:empty',
                        name: 'Empty Mix',
                      ),
                    ),
                    PlaylistLibraryItem.normal(
                      PlaylistsTableData(
                        isLocal: false,
                        id: 'srv',
                        name: 'Server Mix',
                        coverArt: 'pl-srv',
                      ),
                    ),
                  ],
                ),
              ),
              devicePlaylistCoverArtIdsProvider.overrideWith(
                (ref) => Stream.value(const <String, List<String>>{
                  'local:device-mix': ['art-a', 'art-b'],
                }),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await _goToPage(tester, 'Playlists');
        await tester.pumpAndSettle();

        final mosaic = tester.widget<PlaylistCoverMosaic>(
          find.byType(PlaylistCoverMosaic),
        );
        expect(mosaic.coverArtIds, ['art-a', 'art-b']);
        expect(
          find.descendant(
            of: find.widgetWithText(ListTile, 'Server Mix'),
            matching: find.byType(PlaylistCoverMosaic),
          ),
          findsNothing,
        );
        expect(
          tester
              .widgetList<CoverArtImage>(
                find.descendant(
                  of: find.widgetWithText(ListTile, 'Server Mix'),
                  matching: find.byType(CoverArtImage),
                ),
              )
              .single
              .coverArtId,
          'pl-srv',
        );
        expect(
          find.descendant(
            of: find.widgetWithText(ListTile, 'Empty Mix'),
            matching: find.byType(PlaylistCoverMosaic),
          ),
          findsNothing,
        );
      },
    );

    _testWidgetsWithCleanup(
      'desktop playlist right-click opens the anchored owner-action menu',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(1366, 900));
        await tester.pumpWidget(
          _buildLibraryScreenRouter(
            showPlaylistsPage: true,
            overrides: [
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
              ),
              albumCountProvider.overrideWithValue(const AsyncData(0)),
              pagedAlbumsProvider.overrideWith(
                (ref, request) => Stream.value(const <AlbumsTableData>[]),
              ),
              artistsProvider.overrideWithValue(
                const AsyncData(<ArtistsTableData>[]),
              ),
              playlistSyncProvider.overrideWith((ref) async {}),
              playlistLibraryItemsProvider.overrideWithValue(
                const AsyncData<List<PlaylistLibraryItem>>(
                  <PlaylistLibraryItem>[
                    PlaylistLibraryItem.normal(
                      PlaylistsTableData(
                        isLocal: false,
                        id: 'server-mix',
                        name: 'Server Mix',
                        songCount: 3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await _goToPage(tester, 'Playlists');
        await tester.pumpAndSettle();
        await tester.tap(
          find.text('Server Mix'),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();

        expect(find.text('Edit Playlist'), findsOneWidget);
        expect(find.byType(BottomSheet), findsNothing);

        // Keyboard and screen-reader path: the grid cell keeps the list's
        // focusable More button.
        await tester.tapAt(Offset.zero);
        await tester.pumpAndSettle();
        final more = find.byKey(
          const ValueKey<String>('library-playlist-more-server-mix'),
        );
        expect(more, findsOneWidget);
        await tester.tap(more);
        await tester.pumpAndSettle();
        expect(find.text('Edit Playlist'), findsOneWidget);
      },
    );

    _testWidgetsWithCleanup('playlists tab keeps ListenBrainz rows read-only', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildLibraryScreenRouter(
          showPlaylistsPage: true,
          overrides: [
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            playlistSyncProvider.overrideWith((ref) async {}),
            playlistLibraryItemsProvider.overrideWithValue(
              AsyncData<List<PlaylistLibraryItem>>(<PlaylistLibraryItem>[
                PlaylistLibraryItem.virtual(
                  _virtualPlaylist(
                    identifier: 'jams',
                    title: 'Weekly Jams',
                    sourcePatch: 'weekly-jams',
                  ),
                ),
              ]),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await _goToPage(tester, 'Playlists');
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Weekly Jams'));
      await tester.pumpAndSettle();

      expect(find.text('Rename playlist'), findsNothing);
      expect(find.text('Delete playlist?'), findsNothing);
    });

    _testWidgetsWithCleanup(
      'playlists tab drops a hidden filter when the list becomes empty',
      (tester) async {
        await _pumpPlaylistsTab(
          tester,
          items: const <PlaylistLibraryItem>[],
          liveItems: true,
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byType(Scaffold).first),
        );
        final items = container.read(_playlistItemsProvider.notifier);

        await _enterSearch(tester, find.byType(TextField), 'zzz');
        await tester.pumpAndSettle();
        expect(find.text('Road Trip'), findsNothing);

        items.set(const <PlaylistLibraryItem>[]);
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);

        items.set(const <PlaylistLibraryItem>[
          PlaylistLibraryItem.normal(_roadTrip),
        ]);
        await tester.pumpAndSettle();
        expect(find.text('Road Trip'), findsOneWidget);
        // Returning content does not reopen the emptied field.
        expect(find.byType(TextField), findsNothing);
        expect(find.byTooltip('Search'), findsOneWidget);
      },
    );

    for (final (available, label) in <(bool, String)>[
      (true, 'enabled'),
      (false, 'disabled offline'),
    ]) {
      _testWidgetsWithCleanup(
        'edit dialog offers Save to server $label for device playlists only',
        (tester) async {
          final actions = _MockPlaylistActions();
          when(() => actions.uploadToServer(any())).thenAnswer(
            (_) async =>
                (serverId: 'srv1', deviceCopyKept: false, kept: 3, total: 3),
          );
          await _pumpPlaylistsTab(
            tester,
            items: const <PlaylistLibraryItem>[
              PlaylistLibraryItem.normal(_deviceMix),
              PlaylistLibraryItem.normal(_roadTrip),
            ],
            overrides: [
              playlistActionsProvider.overrideWithValue(actions),
              playlistServerCreationAvailableProvider.overrideWithValue(
                available,
              ),
            ],
          );

          await tester.longPress(find.text('Road Trip'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Edit Playlist'));
          await tester.pumpAndSettle();
          expect(find.byType(SwitchListTile), findsNothing);
          await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
          await tester.pumpAndSettle();

          await tester.longPress(find.text(_deviceMix.name));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Edit Playlist'));
          await tester.pumpAndSettle();
          final switchTile = find.byType(SwitchListTile);
          expect(switchTile, findsOneWidget);
          expect(
            tester.widget<SwitchListTile>(switchTile).onChanged,
            available ? isNotNull : isNull,
          );
          if (!available) return;
          await tester.tap(switchTile);
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, 'Save'));
          await tester.pumpAndSettle();

          verify(() => actions.uploadToServer(_deviceMix.id)).called(1);
          verifyNever(() => actions.rename(any(), any()));
        },
      );
    }

    for (final (keptDevice, kept, notice) in [
      (true, 3, 'Playlist changed while saving; the device copy was kept'),
      (false, 1, 'Saved on server: 1 of 3 songs'),
      (
        true,
        1,
        'Playlist changed while saving; the device copy was kept\nSaved on server: 1 of 3 songs',
      ),
    ]) {
      _testWidgetsWithCleanup('upload result shows $notice', (tester) async {
        final actions = _MockPlaylistActions();
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        when(() => actions.uploadToServer(any())).thenAnswer(
          (_) async => (
            serverId: 'srv1',
            deviceCopyKept: keptDevice,
            kept: kept,
            total: 3,
          ),
        );
        await _pumpPlaylistsTab(
          tester,
          items: const [PlaylistLibraryItem.normal(_deviceMix)],
          notices: notices,
          overrides: [
            playlistActionsProvider.overrideWithValue(actions),
            playlistServerCreationAvailableProvider.overrideWithValue(true),
          ],
        );
        await tester.longPress(find.text(_deviceMix.name));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit Playlist'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(SwitchListTile));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pumpAndSettle();
        expect(notices.notice?.message, notice);
        expect(notices.notice?.level, AppNoticeLevel.info);
        notices.dismiss();
      });
    }

    _testWidgetsWithCleanup(
      'save on server asks before dropping unavailable songs',
      (tester) async {
        final actions = _MockPlaylistActions();
        final dropped = <bool>[];
        when(
          () => actions.uploadToServer(
            any(),
            dropUnavailable: any(named: 'dropUnavailable'),
          ),
        ).thenAnswer((call) async {
          final drop = call.namedArguments[#dropUnavailable] as bool;
          dropped.add(drop);
          if (!drop) throw const PlaylistUnavailableSongsException(2);
          return (serverId: 'srv1', deviceCopyKept: false, kept: 2, total: 3);
        });
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        await _pumpPlaylistsTab(
          tester,
          items: const [PlaylistLibraryItem.normal(_deviceMix)],
          notices: notices,
          overrides: [
            playlistActionsProvider.overrideWithValue(actions),
            playlistServerCreationAvailableProvider.overrideWithValue(true),
          ],
        );
        for (final answer in ['Cancel', 'Remove and Save']) {
          await tester.longPress(find.text(_deviceMix.name));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Edit Playlist'));
          await tester.pumpAndSettle();
          await tester.tap(find.byType(SwitchListTile));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, 'Save'));
          await tester.pumpAndSettle();
          expect(find.text('Songs Are Unavailable'), findsOneWidget);
          await tester.tap(find.text(answer));
          await tester.pumpAndSettle();
        }
        expect(dropped, [false, false, true]);
        expect(notices.notice?.message, 'Saved on server: 2 of 3 songs');
        notices.dismiss();
      },
    );

    for (final (error, message) in [
      (StateError('boom'), 'Failed to save playlist on server'),
      (
        const PlaylistPartlySavedException(150, 300),
        'Saved on server: 150 of 300 songs',
      ),
    ]) {
      _testWidgetsWithCleanup(
        'edit dialog shows "$message" when the upload fails',
        (tester) async {
          final actions = _MockPlaylistActions();
          when(() => actions.uploadToServer(any())).thenThrow(error);
          final notices = AppNoticeController();
          addTearDown(notices.dispose);
          await _pumpPlaylistsTab(
            tester,
            items: const <PlaylistLibraryItem>[
              PlaylistLibraryItem.normal(_deviceMix),
            ],
            overrides: [
              playlistActionsProvider.overrideWithValue(actions),
              playlistServerCreationAvailableProvider.overrideWithValue(true),
            ],
            notices: notices,
          );

          await tester.longPress(find.text(_deviceMix.name));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Edit Playlist'));
          await tester.pumpAndSettle();
          await tester.tap(find.byType(SwitchListTile));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(FilledButton, 'Save'));
          await tester.pumpAndSettle();

          expect(notices.notice?.message, message);
          expect(notices.notice?.level, AppNoticeLevel.error);
        },
      );
    }

    for (final (name, saved) in [
      ('a short upload', true),
      ('an upload that must ask', false),
    ]) {
      _testWidgetsWithCleanup('$name is told after the page is gone', (
        tester,
      ) async {
        final upload = Completer<void>();
        final actions = _MockPlaylistActions();
        when(() => actions.uploadToServer(any())).thenAnswer((_) async {
          await upload.future;
          return saved
              ? (serverId: 'srv1', deviceCopyKept: false, kept: 2, total: 3)
              : throw const PlaylistUnavailableSongsException(2);
        });
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        await _pumpPlaylistsTab(
          tester,
          items: const <PlaylistLibraryItem>[
            PlaylistLibraryItem.normal(_deviceMix),
          ],
          overrides: [
            playlistActionsProvider.overrideWithValue(actions),
            playlistServerCreationAvailableProvider.overrideWithValue(true),
          ],
          notices: notices,
        );

        await tester.longPress(find.text(_deviceMix.name));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit Playlist'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(SwitchListTile));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        upload.complete();
        await tester.pumpAndSettle();

        expect(
          notices.notice?.message,
          saved
              ? 'Saved on server: 2 of 3 songs'
              : 'Failed to save playlist on server',
        );
        notices.dismiss();
      });
    }

    _testWidgetsWithCleanup(
      'playlists tab shows a notice when renaming or deleting fails',
      (tester) async {
        final actions = _MockPlaylistActions();
        when(() => actions.rename(any(), any())).thenThrow(StateError('boom'));
        when(() => actions.delete(any())).thenThrow(StateError('boom'));
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        await _pumpPlaylistsTab(
          tester,
          items: const <PlaylistLibraryItem>[
            PlaylistLibraryItem.normal(_roadTrip),
          ],
          overrides: [playlistActionsProvider.overrideWithValue(actions)],
          notices: notices,
        );

        await tester.longPress(find.text('Road Trip'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit Playlist'));
        await tester.pumpAndSettle();
        await _enterSearch(
          tester,
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          ),
          'Renamed',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pumpAndSettle();

        verify(() => actions.rename(_roadTrip, 'Renamed')).called(1);
        expect(notices.notice?.message, 'Failed to rename playlist');
        expect(notices.notice?.level, AppNoticeLevel.error);

        await tester.longPress(find.text('Road Trip'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete Playlist?'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Delete Playlist?'));
        await tester.pumpAndSettle();

        verify(() => actions.delete(_roadTrip)).called(1);
        expect(notices.notice?.message, 'Failed to delete playlist');
      },
    );

    _testWidgetsWithCleanup(
      'playlists tab marks device playlists and confirms their deletion locally',
      (tester) async {
        final actions = _MockPlaylistActions();
        when(() => actions.delete(any())).thenAnswer((_) async {});
        await _pumpPlaylistsTab(
          tester,
          items: const <PlaylistLibraryItem>[
            PlaylistLibraryItem.normal(_deviceMix),
            PlaylistLibraryItem.normal(_roadTrip),
          ],
          overrides: [playlistActionsProvider.overrideWithValue(actions)],
        );

        expect(find.text('On This Device · 3 songs'), findsOneWidget);
        expect(find.text('4 songs'), findsOneWidget);

        await tester.longPress(find.text('Device Mix'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete Playlist?'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'This will permanently delete "Device Mix" from this device. '
            'It is not saved on your server.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Delete Playlist?'));
        await tester.pumpAndSettle();
        verify(() => actions.delete(_deviceMix)).called(1);

        await tester.longPress(find.text('Road Trip'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete Playlist?'));
        await tester.pumpAndSettle();
        expect(
          find.text('This will permanently delete "Road Trip".'),
          findsOneWidget,
        );
      },
    );

    _testWidgetsWithCleanup(
      'a device playlist created offline appears under Your playlists',
      (tester) async {
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        await tester.runAsync(
          () => _testDatabase.playlistDao.upsertPlaylists([
            PlaylistsTableCompanion.insert(
              id: 'theirs',
              name: 'Their Mix',
              owner: const Value('alice'),
            ),
          ]),
        );
        addTearDown(() => _testDatabase.playlistDao.deletePlaylist('theirs'));
        // Just below the grid breakpoint, wide enough for the whole tab strip.
        setAdaptiveTestViewport(tester, const Size(599, 900));
        await tester.pumpWidget(
          _buildLibraryScreenRouter(
            showPlaylistsPage: true,
            notices: notices,
            overrides: [
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
              ),
              albumCountProvider.overrideWithValue(const AsyncData(0)),
              pagedAlbumsProvider.overrideWith(
                (ref, request) => Stream.value(const <AlbumsTableData>[]),
              ),
              artistsProvider.overrideWithValue(
                const AsyncData(<ArtistsTableData>[]),
              ),
              playlistSyncProvider.overrideWith((ref) async {}),
              playlistViewerProvider.overrideWithValue('me'),
              networkTypeProvider.overrideWithValue(NetworkType.offline),
            ],
          ),
        );
        await tester.pumpAndSettle();
        await _goToPage(tester, 'Playlists');
        await tester.pumpAndSettle();
        expect(find.text('Your Playlists'), findsNothing);

        await tester.tap(find.byTooltip('New Playlist'));
        await tester.pumpAndSettle();
        expect(find.text('Save to Server'), findsOneWidget);
        expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
        await _enterSearch(
          tester,
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          ),
          'Commute',
        );
        await tester.tap(find.widgetWithText(FilledButton, 'New Playlist'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        final created = (await tester.runAsync(
          () => _testDatabase.playlistDao.watchPlaylists().first,
        ))!.singleWhere((playlist) => playlist.isLocal);
        addTearDown(() => _testDatabase.playlistDao.deletePlaylist(created.id));
        expect(find.text('Your Playlists'), findsOneWidget);
        expect(find.text('Other Playlists'), findsOneWidget);
        expect(find.text('Commute'), findsOneWidget);
        expect(find.text('On This Device · No songs'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Commute')).dy,
          lessThan(tester.getTopLeft(find.text('Their Mix')).dy),
        );
        notices.dismiss();
      },
    );

    _testWidgetsWithCleanup(
      'playlists tab offers no actions on playlists the user cannot edit',
      (tester) async {
        const items = <PlaylistLibraryItem>[
          PlaylistLibraryItem.normal(
            PlaylistsTableData(
              isLocal: false,
              id: 'theirs',
              name: 'Their Mix',
              owner: 'alice',
            ),
            section: PlaylistLibrarySection.other,
          ),
          PlaylistLibraryItem.normal(
            PlaylistsTableData(
              isLocal: false,
              id: 'smart',
              name: 'Smart Mix',
              owner: 'me',
              readOnly: true,
            ),
            section: PlaylistLibrarySection.other,
          ),
          PlaylistLibraryItem.normal(
            PlaylistsTableData(
              isLocal: false,
              id: 'mine',
              name: 'My Mix',
              owner: 'ME',
            ),
          ),
        ];

        // Each long-press ends in a tap that opens the playlist, so every
        // playlist gets a fresh Library.
        for (final (name, editable) in <(String, bool)>[
          ('Their Mix', false),
          ('Smart Mix', false),
          ('My Mix', true),
        ]) {
          await _pumpPlaylistsTab(tester, viewer: 'me', items: items);
          await tester.longPress(find.text(name));
          await tester.pumpAndSettle();
          expect(
            find.text('Edit Playlist'),
            editable ? findsOneWidget : findsNothing,
            reason: name,
          );
          expect(
            find.byType(BottomSheet),
            editable ? findsOneWidget : findsNothing,
            reason: name,
          );
        }
      },
    );

    _testWidgetsWithCleanup(
      'desktop playlists tab hides More and the context menu when read-only',
      (tester) async {
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(1366, 900),
          items: const <PlaylistLibraryItem>[
            PlaylistLibraryItem.normal(
              PlaylistsTableData(
                isLocal: false,
                id: 'smart',
                name: 'Smart Mix',
                readOnly: true,
              ),
              section: PlaylistLibrarySection.other,
            ),
          ],
        );

        expect(find.byIcon(Icons.more_vert), findsNothing);
        await tester.tap(
          find.text('Smart Mix'),
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        expect(find.text('Edit Playlist'), findsNothing);
      },
    );

    group('playlists cover grid on wide panes', () {
      for (final width in <double>[762, 1032]) {
        _testWidgetsWithCleanup(
          'shows covers in the albums column count at $width',
          (tester) async {
            await _pumpPlaylistsTab(
              tester,
              viewport: Size(width, 900),
              items: _playlistCards(8),
            );
            final padding = ContentLayout.padding(width);
            final expected = ContentLayout.albums(
              width - padding * 2,
              GridArtworkSize.auto,
            ).columns;
            expect(expected, greaterThan(1));
            expect(find.byType(AlbumCardContent), findsNWidgets(8));
            expect(_playlistGridColumns(tester), expected);
            expect(find.byType(ListTile), findsNothing);
            expect(find.text('1 song'), findsOneWidget);
          },
        );
      }

      _testWidgetsWithCleanup('keeps the list on a 500 pane', (tester) async {
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(500, 900),
          items: _playlistCards(4),
        );
        expect(find.byType(AlbumCardContent), findsNothing);
        expect(find.byType(ListTile), findsNWidgets(4));
      });

      _testWidgetsWithCleanup('keeps headers between sections', (tester) async {
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(1032, 1400),
          items: <PlaylistLibraryItem>[
            ..._playlistCards(2),
            ..._playlistCards(2, section: PlaylistLibrarySection.other),
          ],
        );
        final headerY = tester.getTopLeft(find.text('Other Playlists')).dy;
        expect(find.text('Your Playlists'), findsOneWidget);
        expect(
          tester.getBottomLeft(find.text('yours mix 1')).dy,
          lessThan(headerY),
        );
        expect(
          tester.getTopLeft(find.text('other mix 0')).dy,
          greaterThan(headerY),
        );
        // Each section starts its own grid at the first column.
        expect(
          tester
              .getTopLeft(
                find.byKey(const ValueKey('library-playlist-other-0')),
              )
              .dx,
          tester
              .getTopLeft(
                find.byKey(const ValueKey('library-playlist-yours-0')),
              )
              .dx,
        );
      });

      _testWidgetsWithCleanup('lines headers up with the first column', (
        tester,
      ) async {
        // 762 leaves a centring remainder in the grid (1032 does not).
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(762, 1400),
          items: <PlaylistLibraryItem>[
            ..._playlistCards(2),
            ..._playlistCards(2, section: PlaylistLibrarySection.other),
          ],
        );
        expect(
          tester.getTopLeft(find.text('Other Playlists')).dx,
          moreOrLessEquals(
            tester
                .getTopLeft(
                  find.byKey(const ValueKey('library-playlist-other-0')),
                )
                .dx,
            epsilon: 1,
          ),
        );
      });

      _testWidgetsWithCleanup('shows no header for a single section', (
        tester,
      ) async {
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(762, 900),
          items: _playlistCards(3),
        );
        expect(find.text('Your Playlists'), findsNothing);
        expect(find.byType(AlbumCardContent), findsNWidgets(3));
      });

      _testWidgetsWithCleanup('an empty library keeps the empty state', (
        tester,
      ) async {
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(762, 900),
          items: const <PlaylistLibraryItem>[],
        );
        expect(find.byType(EmptyState), findsOneWidget);
        expect(find.byType(AlbumCardContent), findsNothing);
      });

      _testWidgetsWithCleanup('puts the load-error row last, full width', (
        tester,
      ) async {
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(762, 900),
          items: _playlistCards(3),
          overrides: [
            playlistListProvider.overrideWith(
              (ref) => Stream<List<PlaylistsTableData>>.error(
                StateError('database'),
              ),
            ),
          ],
        );
        final error = find.byKey(
          const ValueKey<String>('library-playlists-load-error'),
        );
        expect(error, findsOneWidget);
        expect(
          tester.getTopLeft(error).dy,
          greaterThan(tester.getBottomLeft(find.text('yours mix 2')).dy),
        );
        expect(tester.getSize(error).width, 762);
      });

      _testWidgetsWithCleanup('tapping a cell opens the playlist', (
        tester,
      ) async {
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(762, 900),
          items: const <PlaylistLibraryItem>[
            PlaylistLibraryItem.normal(_roadTrip),
          ],
        );
        await tester.tap(find.text('Road Trip'));
        await tester.pumpAndSettle();
        expect(find.text('Playlist detail road-trip'), findsOneWidget);
      });

      _testWidgetsWithCleanup('virtual and trending cells open their pages', (
        tester,
      ) async {
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(762, 900),
          items: <PlaylistLibraryItem>[
            PlaylistLibraryItem.virtual(
              _virtualPlaylist(
                identifier: 'jams',
                title: 'Weekly Jams',
                sourcePatch: 'weekly-jams',
                coverArts: const <String>['c1', 'c2'],
              ),
            ),
            const PlaylistLibraryItem.trending(null),
          ],
        );
        expect(find.byType(ListenBrainzPlaylistArtwork), findsOneWidget);
        expect(find.byType(AlbumCardContent), findsNWidgets(2));
        expect(find.textContaining('ListenBrainz'), findsOneWidget);
        await tester.tap(find.text('Trending Now'));
        await tester.pumpAndSettle();
        expect(find.text('Trending detail'), findsOneWidget);
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Weekly Jams'));
        await tester.pumpAndSettle();
        expect(find.text('ListenBrainz detail weekly-jams'), findsOneWidget);
      });

      _testWidgetsWithCleanup('lays out right to left', (tester) async {
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(762, 900),
          direction: TextDirection.rtl,
          items: _playlistCards(2),
        );
        expect(
          tester
              .getTopLeft(
                find.byKey(const ValueKey('library-playlist-yours-0')),
              )
              .dx,
          greaterThan(
            tester
                .getTopLeft(
                  find.byKey(const ValueKey('library-playlist-yours-1')),
                )
                .dx,
          ),
        );
      });

      _testWidgetsWithCleanup('fits 200 % text without overflow', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(762, 900),
          // Short titles: a title that overflows scrolls forever and the
          // tab never settles.
          items: const <PlaylistLibraryItem>[
            PlaylistLibraryItem.normal(
              PlaylistsTableData(isLocal: false, id: 'a', name: 'A'),
            ),
            PlaylistLibraryItem.normal(
              PlaylistsTableData(isLocal: false, id: 'b', name: 'B'),
              section: PlaylistLibrarySection.other,
            ),
          ],
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(AlbumCardContent), findsWidgets);
      });

      _testWidgetsWithCleanup('long-press opens the owner actions', (
        tester,
      ) async {
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(762, 900),
          items: const <PlaylistLibraryItem>[
            PlaylistLibraryItem.normal(_roadTrip),
          ],
        );
        await tester.longPress(find.text('Road Trip'));
        await tester.pumpAndSettle();
        expect(find.text('Edit Playlist'), findsOneWidget);
        expect(find.byType(BottomSheet), findsOneWidget);
      });
    });

    _testWidgetsWithCleanup('playlists tab shows all three sections in order', (
      tester,
    ) async {
      await _pumpPlaylistsTab(
        tester,
        items: <PlaylistLibraryItem>[
          const PlaylistLibraryItem.normal(_roadTrip),
          const PlaylistLibraryItem.trending(null),
          const PlaylistLibraryItem.normal(
            PlaylistsTableData(isLocal: false, id: 'x', name: 'Their Mix'),
            section: PlaylistLibrarySection.other,
          ),
        ],
      );

      final tops = <double>[
        for (final label in <String>[
          'Your Playlists',
          'Road Trip',
          'Made for You',
          'Trending Now',
          'Other Playlists',
          'Their Mix',
        ])
          tester.getTopLeft(find.text(label)).dy,
      ];
      expect(tops, orderedEquals(<double>[...tops]..sort()));
    });

    Future<void> pumpLikedTab(WidgetTester tester, Size size) async {
      setAdaptiveTestViewport(tester, size);
      await _pumpLibraryScreen(
        tester,
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: size.width > 900,
          viewportSize: size,
          safePadding: EdgeInsets.zero,
        ),
        overrides: [
          showLikedPageProvider.overrideWithValue(true),
          librarySyncControllerProvider.overrideWith(
            () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
          ),
          likedAlbumsRecentProvider.overrideWithValue(
            AsyncData([
              _likedAlbum(id: 'a1', name: 'Café Sessions'),
              _likedAlbum(id: 'a2', name: 'Lemonade', artistName: 'Beyoncé'),
            ]),
          ),
          likedArtistsProvider.overrideWithValue(
            const AsyncData([
              ArtistsTableData(
                isProvisional: false,
                isExternal: false,
                id: 'r1',
                name: 'Rihanna',
              ),
            ]),
          ),
          likedSongsProvider.overrideWithValue(
            AsyncData([
              _likedSong(id: 's1', title: 'Halo', albumId: 'a2'),
              _likedSong(id: 's2', title: 'Umbrella', albumId: 'a1'),
            ]),
          ),
          likedAlbumSongsProvider.overrideWithValue(
            const AsyncData(<SongsTableData>[]),
          ),
        ],
      );
      await _goToPage(tester, 'Liked');
      await tester.pumpAndSettle();
    }

    _testWidgetsWithCleanup(
      'Liked tab touch field filters albums, artists and songs',
      (tester) async {
        await pumpLikedTab(tester, const Size(390, 1200));
        expect(find.byTooltip('Search'), findsOneWidget);
        expect(find.text('Halo'), findsOneWidget);

        await _enterSearch(tester, find.byType(TextField), 'CAFE');
        await tester.pumpAndSettle();
        expect(find.text('Café Sessions'), findsOneWidget);
        expect(find.text('Lemonade'), findsNothing);
        expect(find.text('Rihanna'), findsNothing);
        expect(find.text('Halo'), findsNothing);

        await _enterSearch(tester, find.byType(TextField), 'umbrella');
        await tester.pumpAndSettle();
        expect(find.text('Umbrella'), findsOneWidget);
        expect(find.text('Halo'), findsNothing);

        await _enterSearch(tester, find.byType(TextField), 'zzz');
        await tester.pumpAndSettle();
        expect(find.text('No results for "zzz"'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('filterClearAction')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Rihanna'), findsOneWidget);
        expect(find.text('Halo'), findsOneWidget);
      },
    );

    _testWidgetsWithCleanup(
      'Liked tab desktop typing filters and shows in the field; Esc restores',
      (tester) async {
        await pumpLikedTab(tester, const Size(1280, 1200));
        expect(find.byType(TextField), findsOneWidget);

        for (final char in 'rih'.split('')) {
          await tester.sendKeyEvent(
            LogicalKeyboardKey.findKeyByKeyId(char.codeUnitAt(0))!,
            character: char,
          );
        }
        await tester.pumpAndSettle();
        expect(find.text('Filtering: "rih"'), findsOneWidget);
        expect(find.text('Rihanna'), findsOneWidget);
        expect(find.text('Halo'), findsNothing);
        expect(find.widgetWithText(TextField, 'rih'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('Halo'), findsOneWidget);
        expect(find.widgetWithText(TextField, 'rih'), findsNothing);

        for (final char in 'zzz'.split('')) {
          await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, character: char);
        }
        await tester.pumpAndSettle();
        expect(find.text('No results for "zzz"'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('filterClearAction')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Halo'), findsOneWidget);
      },
    );

    final searchAlbums = find.widgetWithText(TextField, 'Search albums...');
    final searchArtists = find.widgetWithText(TextField, 'Search artists...');

    Future<List<int>> pumpAlbumsArtists(
      WidgetTester tester,
      Size size, {
      int albumCount = 3,
      bool byYear = false,
      bool? desktop,
      TextScaler? textScaler,
      List<Object>? seen,
      bool sidebarShowsSections = false,
      GoRouter? router,
      List<AlbumsTableData>? withAlbums,
      TextDirection? direction,
      List<ArtistsTableData>? withArtists,
      bool likedNeverLoads = false,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final pageLimits = <int>[];
      final albums =
          withAlbums ??
          <AlbumsTableData>[
            _likedAlbum(id: 'a1', name: 'Café Sessions', artistName: 'Various'),
            _likedAlbum(id: 'a2', name: 'Lemonade', artistName: 'Beyoncé'),
            _likedAlbum(
              id: 'a3',
              name: 'Abbey Road',
              artistName: 'The Beatles',
            ),
            for (var i = 3; i < albumCount; i++)
              _likedAlbum(id: 'g$i', name: 'Album $i'),
          ].take(albumCount).toList();
      final artists =
          withArtists ??
          const <ArtistsTableData>[
            ArtistsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'r1',
              name: 'Beyoncé',
            ),
            ArtistsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'r2',
              name: 'Rihanna',
            ),
          ];
      await _pumpLibraryScreen(
        tester,
        router: router,
        direction: direction,
        adaptiveFromViewport: true,
        textScaler: textScaler,
        sidebarShowsSections: sidebarShowsSections,
        desktopRuntime: desktop ?? size.width > 900,
        overrides: [
          librarySyncControllerProvider.overrideWith(
            () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
          ),
          artistsProvider.overrideWithValue(AsyncData(artists)),
          likedArtistsProvider.overrideWithValue(
            const AsyncData(<ArtistsTableData>[
              ArtistsTableData(
                isProvisional: false,
                isExternal: false,
                id: 'r2',
                name: 'Rihanna',
              ),
            ]),
          ),
          albumCountProvider.overrideWithValue(AsyncData(albums.length)),
          pagedAlbumsProvider.overrideWith((ref, request) {
            pageLimits.add(request.limit);
            seen?.add(request);
            return Stream.value(albums.take(request.limit).toList());
          }),
          sortedAlbumsProvider.overrideWith((ref, request) {
            seen?.add(request);
            if (likedNeverLoads && request.likedOnly) {
              return Completer<List<AlbumsTableData>>().future.asStream();
            }
            return Stream.value(albums);
          }),
          albumYearSectionsProvider.overrideWith(
            (ref, request) => Stream.value(<AlbumYearSection>[
              AlbumYearSection(
                title: '2016',
                decadeStart: 2010,
                year: 2016,
                albums: albums,
              ),
            ]),
          ),
        ],
      );
      if (byYear) {
        await tester.tap(find.byTooltip('Filters'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('By Year'));
        await tester.pumpAndSettle();
      }
      return pageLimits;
    }

    group('touch toolbars (L1b)', () {
      final searchIcon = find.byTooltip('Search');
      final funnel = find.byTooltip('Filters');

      bool searchHasFocus(WidgetTester tester) {
        final editable = tester.widget<EditableText>(
          find.descendant(
            of: searchAlbums,
            matching: find.byType(EditableText),
          ),
        );
        return editable.focusNode.hasFocus;
      }

      _testWidgetsWithCleanup(
        'Albums: count left, search and funnel right, no plus or FAB',
        (tester) async {
          await pumpAlbumsArtists(tester, const Size(390, 844));
          final count = tester.getRect(find.text('3 albums'));
          expect(searchIcon, findsOneWidget);
          expect(funnel, findsOneWidget);
          expect(find.byTooltip('New Playlist'), findsNothing);
          expect(find.byType(FloatingActionButton), findsNothing);
          expect(find.byType(FilterChip), findsNothing);
          expect(
            find.byKey(const ValueKey<String>('libraryAlbumSortControl')),
            findsNothing,
          );
          final search = tester.getRect(searchIcon);
          final filter = tester.getRect(funnel);
          // Count, then search, then funnel, all in one row.
          expect(count.right, lessThanOrEqualTo(search.left));
          expect(search.right, lessThanOrEqualTo(filter.left));
          expect(search.center.dy, closeTo(count.center.dy, 2));
          expect(filter.center.dy, closeTo(count.center.dy, 2));
          expect(tester.getSize(searchIcon).height, greaterThanOrEqualTo(40));
        },
      );

      _testWidgetsWithCleanup(
        'returning to a page with a query shows the text without focus',
        (tester) async {
          await pumpAlbumsArtists(tester, const Size(390, 844));
          await tester.tap(searchIcon);
          await tester.pumpAndSettle();
          await tester.enterText(searchAlbums, 'abbey');
          await tester.pumpAndSettle();
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pumpAndSettle();

          await _goToPage(tester, 'Artists');
          await _goToPage(tester, 'Albums');
          expect(
            tester.widget<TextField>(searchAlbums).controller?.text,
            'abbey',
          );
          expect(searchHasFocus(tester), isFalse);
        },
      );

      _testWidgetsWithCleanup(
        'text scale 2.0 at 320x640: the open field grows and is not clipped',
        (tester) async {
          await pumpAlbumsArtists(
            tester,
            const Size(320, 640),
            textScaler: const TextScaler.linear(2),
          );
          await tester.tap(searchIcon);
          await tester.pumpAndSettle();
          final field = tester.getRect(searchAlbums);
          final editable = tester.getRect(
            find.descendant(
              of: searchAlbums,
              matching: find.byType(EditableText),
            ),
          );
          expect(field.height, greaterThan(48));
          expect(editable.top, greaterThanOrEqualTo(field.top));
          expect(editable.bottom, lessThanOrEqualTo(field.bottom));
          expect(tester.takeException(), isNull);
        },
      );

      _testWidgetsWithCleanup(
        'Albums Liked filter drops the cached list at once',
        (tester) async {
          await pumpAlbumsArtists(
            tester,
            const Size(390, 844),
            likedNeverLoads: true,
          );
          expect(find.text('Abbey Road'), findsOneWidget);
          await tester.tap(funnel);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Liked'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(find.text('Abbey Road'), findsNothing);
        },
      );

      _testWidgetsWithCleanup(
        'search icon opens a focused field; the close button clears and closes',
        (tester) async {
          await pumpAlbumsArtists(tester, const Size(390, 844));
          expect(searchAlbums, findsNothing);
          await tester.tap(searchIcon);
          await tester.pumpAndSettle();
          expect(searchAlbums, findsOneWidget);
          expect(searchHasFocus(tester), isTrue);
          expect(find.text('3 albums'), findsNothing);

          await tester.enterText(searchAlbums, 'beyonce');
          await tester.pumpAndSettle();
          expect(find.text('Lemonade'), findsOneWidget);
          expect(find.text('Abbey Road'), findsNothing);

          await tester.tap(find.byIcon(Icons.close));
          await tester.pumpAndSettle();
          expect(searchAlbums, findsNothing);
          expect(find.text('3 albums'), findsOneWidget);
          expect(find.text('Abbey Road'), findsOneWidget);
        },
      );

      _testWidgetsWithCleanup(
        'a query keeps the field open and each page keeps its own text',
        (tester) async {
          await pumpAlbumsArtists(tester, const Size(390, 844));
          await tester.tap(searchIcon);
          await tester.pumpAndSettle();
          await tester.enterText(searchAlbums, 'abbey');
          await tester.pumpAndSettle();

          await _goToPage(tester, 'Artists');
          expect(searchAlbums, findsNothing);
          expect(find.text('2 artists'), findsOneWidget);
          await tester.tap(searchIcon);
          await tester.pumpAndSettle();
          await tester.enterText(searchArtists, 'rih');
          await tester.pumpAndSettle();
          expect(find.text('Beyoncé'), findsNothing);

          await _goToPage(tester, 'Albums');
          expect(
            tester.widget<TextField>(searchAlbums).controller?.text,
            'abbey',
          );
          await _goToPage(tester, 'Artists');
          expect(
            tester.widget<TextField>(searchArtists).controller?.text,
            'rih',
          );
        },
      );

      _testWidgetsWithCleanup(
        'Albums funnel: sort, Liked and Downloaded; chips remove the filters',
        (tester) async {
          final seen = <Object>[];
          await pumpAlbumsArtists(tester, const Size(390, 844), seen: seen);
          expect(find.byIcon(Icons.filter_alt_outlined), findsOneWidget);

          await tester.tap(funnel);
          await tester.pumpAndSettle();
          for (final label in const <String>[
            'Recently Added',
            'Newest (Year)',
            'Name',
            'Artist',
            'By Year',
            'Liked',
            'Downloaded',
          ]) {
            expect(find.text(label), findsOneWidget, reason: label);
          }
          seen.clear();
          await tester.tap(find.text('Name'));
          await tester.pumpAndSettle();
          expect(
            seen.whereType<({AlbumSortOrder sort, int limit})>().last.sort,
            AlbumSortOrder.name,
          );
          // Sort is not a filter: no chip, funnel not filled.
          expect(find.byType(InputChip), findsNothing);
          expect(find.byIcon(Icons.filter_alt_outlined), findsOneWidget);

          await tester.tap(funnel);
          await tester.pumpAndSettle();
          seen.clear();
          await tester.tap(find.text('Liked'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Downloaded'));
          await tester.pumpAndSettle();
          // Escape closes the menu.
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.filter_alt), findsOneWidget);
          expect(find.widgetWithText(InputChip, 'Liked'), findsOneWidget);
          expect(find.widgetWithText(InputChip, 'Downloaded'), findsOneWidget);
          expect(
            seen.whereType<({AlbumSortOrder sort, bool likedOnly})>().any(
              (r) => r.likedOnly,
            ),
            isTrue,
          );

          await tester.tap(
            find
                .descendant(
                  of: find.widgetWithText(InputChip, 'Liked'),
                  matching: find.byType(Icon),
                )
                .last,
          );
          await tester.pumpAndSettle();
          expect(find.widgetWithText(InputChip, 'Liked'), findsNothing);
          expect(find.widgetWithText(InputChip, 'Downloaded'), findsOneWidget);
          expect(find.byIcon(Icons.filter_alt), findsOneWidget);
        },
      );

      _testWidgetsWithCleanup(
        'Artists: switch and funnel replace the chips; the switch toggles',
        (tester) async {
          await pumpAlbumsArtists(tester, const Size(390, 844));
          await _goToPage(tester, 'Artists');
          expect(find.byType(FilterChip), findsNothing);
          final switchButton = find.byTooltip('Switch to Artist Grid View');
          expect(switchButton, findsOneWidget);
          final search = tester.getRect(searchIcon);
          final view = tester.getRect(switchButton);
          final filter = tester.getRect(funnel);
          expect(search.right, lessThanOrEqualTo(view.left));
          expect(view.right, lessThanOrEqualTo(filter.left));

          await tester.tap(funnel);
          await tester.pumpAndSettle();
          expect(
            find.text('Name'),
            findsNothing,
            reason: 'no sort for artists',
          );
          await tester.tap(find.text('Liked'));
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(find.widgetWithText(InputChip, 'Liked'), findsOneWidget);
          expect(find.text('Beyoncé'), findsNothing);
          expect(find.text('Rihanna'), findsOneWidget);

          await tester.tap(switchButton);
          await tester.pump();
          await tester.runAsync(() async {
            final row = await _testDatabase.appSettingsDao.getSettings();
            expect(row!.artistViewMode, 'grid');
          });
        },
      );

      _testWidgetsWithCleanup(
        '320x640 at text scale 2: one toolbar row, the count ellipsizes',
        (tester) async {
          await pumpAlbumsArtists(
            tester,
            const Size(320, 640),
            textScaler: const TextScaler.linear(2),
          );
          expect(tester.takeException(), isNull);
          final count = tester.getRect(find.text('3 albums'));
          final search = tester.getRect(searchIcon);
          final filter = tester.getRect(funnel);
          expect(search.center.dy, closeTo(filter.center.dy, 2));
          expect(search.left, greaterThanOrEqualTo(count.right));
          expect(filter.right, lessThanOrEqualTo(320));
          // The row does not grow with the text.
          expect(tester.getSize(searchIcon).height, lessThanOrEqualTo(48));
        },
      );

      _testWidgetsWithCleanup('short chrome keeps the toolbar on one row', (
        tester,
      ) async {
        tester.view.padding = const FakeViewPadding(top: 24);
        tester.view.viewPadding = const FakeViewPadding(top: 24);
        addTearDown(() {
          tester.view.resetPadding();
          tester.view.resetViewPadding();
          tester.view.resetViewInsets();
        });
        await pumpAlbumsArtists(tester, const Size(844, 390), desktop: false);
        final count = tester.getRect(find.text('3 albums'));
        expect(
          tester.getRect(searchIcon).center.dy,
          closeTo(count.center.dy, 2),
        );
        expect(tester.getRect(funnel).center.dy, closeTo(count.center.dy, 2));
        await tester.tap(searchIcon);
        await tester.pumpAndSettle();
        expect(searchAlbums, findsOneWidget);
        expect(tester.getRect(searchAlbums).height, lessThanOrEqualTo(56));
        expect(tester.takeException(), isNull);
      });

      _testWidgetsWithCleanup(
        'Playlists: count, search and a bare plus replace the FAB',
        (tester) async {
          await _pumpPlaylistsTab(
            tester,
            items: const <PlaylistLibraryItem>[
              PlaylistLibraryItem.normal(_roadTrip),
              PlaylistLibraryItem.normal(
                PlaylistsTableData(isLocal: false, id: 'g', name: 'Gym'),
              ),
            ],
          );
          expect(find.text('2 playlists'), findsOneWidget);
          expect(find.byType(FloatingActionButton), findsNothing);
          expect(searchIcon, findsOneWidget);
          final plus = find.byTooltip('New Playlist');
          expect(plus, findsOneWidget);
          expect(
            tester.getRect(searchIcon).right,
            lessThanOrEqualTo(tester.getRect(plus).left),
          );
          await tester.tap(plus);
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
        },
      );

      _testWidgetsWithCleanup(
        'Playlists: an empty library keeps the plus and drops the search',
        (tester) async {
          await _pumpPlaylistsTab(tester, items: const <PlaylistLibraryItem>[]);
          expect(find.byTooltip('New Playlist'), findsOneWidget);
          expect(searchIcon, findsNothing);
          expect(find.byType(FloatingActionButton), findsNothing);
        },
      );
    });

    _testWidgetsWithCleanup(
      'Albums touch field narrows by name or artist, folds accents and clears',
      (tester) async {
        await pumpAlbumsArtists(tester, const Size(390, 900));
        expect(find.byTooltip('Search'), findsOneWidget);
        expect(find.text('Abbey Road'), findsOneWidget);

        await _enterSearch(tester, searchAlbums, 'beyonce');
        await tester.pumpAndSettle();
        expect(find.text('Lemonade'), findsOneWidget);
        expect(find.text('Abbey Road'), findsNothing);
        expect(find.text('Café Sessions'), findsNothing);

        await _enterSearch(tester, searchAlbums, 'CAFE');
        await tester.pumpAndSettle();
        expect(find.text('Café Sessions'), findsOneWidget);
        expect(find.text('Lemonade'), findsNothing);

        await _enterSearch(tester, searchAlbums, 'zzz');
        await tester.pumpAndSettle();
        expect(find.text('No results for "zzz"'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('libraryClearFiltersAction')),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(searchAlbums).controller?.text, '');
        expect(find.text('Abbey Road'), findsOneWidget);
        expect(find.text('Lemonade'), findsOneWidget);
        await _enterSearch(tester, searchAlbums, 'abbey');
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        expect(find.text('Lemonade'), findsOneWidget);
      },
    );

    _testWidgetsWithCleanup('Albums By year view filters with the same field', (
      tester,
    ) async {
      await pumpAlbumsArtists(tester, const Size(390, 900), byYear: true);
      expect(find.byTooltip('Search'), findsOneWidget);
      expect(find.text('Abbey Road'), findsOneWidget);

      await _enterSearch(tester, searchAlbums, 'beyonce');
      await tester.pumpAndSettle();
      expect(find.text('Lemonade'), findsOneWidget);
      expect(find.text('Abbey Road'), findsNothing);

      await _enterSearch(tester, searchAlbums, 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('No results for "zzz"'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('libraryClearFiltersAction')),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(searchAlbums).controller?.text, '');
      expect(find.text('Abbey Road'), findsOneWidget);
    });

    _testWidgetsWithCleanup(
      'Artists touch field folds accents, combines with chips; tabs keep own text',
      (tester) async {
        await pumpAlbumsArtists(tester, const Size(390, 900));
        await _enterSearch(tester, searchAlbums, 'beyonce');
        await tester.pumpAndSettle();

        await _goToPage(tester, 'Artists');
        await tester.pumpAndSettle();
        expect(find.byTooltip('Search'), findsOneWidget);
        expect(find.text('Rihanna'), findsOneWidget);

        // The open search field takes the funnel's place, so filter first.
        // Only Rihanna is liked.
        await _toggleFunnel(tester, 'Liked');
        await tester.pumpAndSettle();
        expect(find.text('Beyoncé'), findsNothing);
        await _enterSearch(tester, searchArtists, 'BEYONCE');
        await tester.pumpAndSettle();
        expect(find.text('No results for "BEYONCE"'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('libraryClearFiltersAction')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Rihanna'), findsOneWidget);
        expect(find.text('Beyoncé'), findsOneWidget);
        expect(tester.widget<TextField>(searchArtists).controller?.text, '');

        await _goToPage(tester, 'Albums');
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(searchAlbums).controller?.text,
          'beyonce',
          reason: 'clearing on Artists leaves the albums text alone',
        );
      },
    );

    _testWidgetsWithCleanup(
      'Clear filters on the Liked and Artists empty states keeps Albums text',
      (tester) async {
        await pumpAlbumsArtists(tester, const Size(390, 900));
        await _enterSearch(tester, searchAlbums, 'abbey');
        await tester.pumpAndSettle();

        // Liked: downloaded-only empties it, the action must not touch Albums.
        await _goToPage(tester, 'Artists');
        await tester.pumpAndSettle();
        await _toggleFunnel(tester, 'Downloaded');
        await tester.pumpAndSettle();
        await _goToPage(tester, 'Liked');
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('libraryClearFiltersAction')),
        );
        await tester.pumpAndSettle();

        await _goToPage(tester, 'Artists');
        await tester.pumpAndSettle();
        await _enterSearch(tester, searchArtists, 'zzz');
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('libraryClearFiltersAction')),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(searchArtists).controller?.text, '');

        await _goToPage(tester, 'Albums');
        await tester.pumpAndSettle();
        expect(
          tester.widget<TextField>(searchAlbums).controller?.text,
          'abbey',
        );
      },
    );

    _testWidgetsWithCleanup(
      'Albums paging pauses while filtering and resumes after clearing',
      (tester) async {
        final pageLimits = await pumpAlbumsArtists(
          tester,
          const Size(390, 900),
          albumCount: 300,
        );
        final grid = find.byKey(const PageStorageKey<String>('library-albums'));
        Future<void> scrollToBottom() async {
          for (var i = 0; i < 4; i++) {
            await tester.drag(grid, const Offset(0, -20000));
            await tester.pumpAndSettle();
          }
        }

        await _enterSearch(tester, searchAlbums, 'Album');
        await tester.pumpAndSettle();
        await scrollToBottom();

        // Filtering paused paging: clearing from the top starts at page one.
        await tester.drag(grid, const Offset(0, 100000));
        await tester.pumpAndSettle();
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        expect(pageLimits.any((l) => l > 60), isFalse);
        await scrollToBottom();
        expect(pageLimits.any((l) => l > 60), isTrue);
      },
    );

    _testWidgetsWithCleanup('Albums and Artists keep their own text per tab', (
      tester,
    ) async {
      await pumpAlbumsArtists(tester, const Size(390, 900));
      await _enterSearch(tester, searchAlbums, 'abbey');
      await tester.pumpAndSettle();
      await _goToPage(tester, 'Artists');
      await tester.pumpAndSettle();
      await _enterSearch(tester, searchArtists, 'rih');
      await tester.pumpAndSettle();
      await _goToPage(tester, 'Albums');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(searchAlbums).controller?.text, 'abbey');
      expect(find.text('Abbey Road'), findsOneWidget);
      expect(find.text('Lemonade'), findsNothing);
      await _goToPage(tester, 'Artists');
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(searchArtists).controller?.text, 'rih');
      expect(find.text('Rihanna'), findsOneWidget);
      expect(find.text('Beyoncé'), findsNothing);
    });

    // Short windows (a landscape phone): one pinned control row per tab.
    void statusBar24(WidgetTester tester) {
      tester.view.padding = const FakeViewPadding(top: 24);
      tester.view.viewPadding = const FakeViewPadding(top: 24);
      addTearDown(() {
        tester.view.resetPadding();
        tester.view.resetViewPadding();
        tester.view.resetViewInsets();
      });
    }

    Rect rectOf(WidgetTester tester, Finder f) => tester.getRect(f);

    _testWidgetsWithCleanup(
      'short Albums: title gone, count, search and funnel share one pinned row',
      (tester) async {
        for (final size in const <Size>[
          Size(832, 384),
          Size(891, 411),
          Size(1040, 480),
          Size(667, 375),
        ]) {
          statusBar24(tester);
          await pumpAlbumsArtists(tester, size, albumCount: 40, desktop: false);
          expect(find.text('Library'), findsNothing, reason: '$size');
          final count = rectOf(tester, find.text('40 albums'));
          final search = rectOf(tester, find.byTooltip('Search'));
          final funnel = rectOf(tester, find.byTooltip('Filters'));
          expect(
            search.center.dy,
            closeTo(count.center.dy, 2),
            reason: '$size',
          );
          expect(funnel.center.dy, closeTo(count.center.dy, 2));
          // Chrome: status bar 24, tabs 48, one row of 48 dp, so the grid
          // keeps H - 120 dp (H - 210 beside a 90 dp player strip).
          final grid = rectOf(
            tester,
            find.byKey(const PageStorageKey<String>('library-albums')),
          );
          expect(grid.top, lessThanOrEqualTo(24 + 48 + 52), reason: '$size');
          expect(grid.height, greaterThanOrEqualTo(size.height - 124));
          // Pinned: scrolling the grid leaves the row where it was.
          final top = search.top;
          await tester.drag(
            find.byKey(const PageStorageKey<String>('library-albums')),
            const Offset(0, -300),
          );
          await tester.pumpAndSettle();
          expect(rectOf(tester, find.byTooltip('Search')).top, top);
          expect(tester.takeException(), isNull);
        }
      },
    );

    _testWidgetsWithCleanup(
      'short Artists: count, search, switch and funnel in one row',
      (tester) async {
        statusBar24(tester);
        await pumpAlbumsArtists(tester, const Size(832, 384));
        await _goToPage(tester, 'Artists');
        await tester.pumpAndSettle();
        final count = rectOf(tester, find.text('2 artists'));
        final search = rectOf(tester, find.byTooltip('Search'));
        final toggle = rectOf(tester, find.byIcon(Icons.grid_view));
        final funnel = rectOf(tester, find.byTooltip('Filters'));
        expect(search.center.dy, closeTo(count.center.dy, 2));
        expect(toggle.center.dy, closeTo(count.center.dy, 2));
        expect(funnel.center.dy, closeTo(count.center.dy, 2));
        expect(toggle.left, greaterThan(search.right));
        expect(funnel.left, greaterThan(toggle.right));
        expect(find.byType(FilterChip), findsNothing);
        expect(
          rectOf(tester, find.byKey(const Key('artistAlphabetRail'))).top,
          lessThanOrEqualTo(24 + 48 + 52 + 8),
        );
      },
    );

    _testWidgetsWithCleanup('short Liked: the field is its own single row', (
      tester,
    ) async {
      statusBar24(tester);
      await pumpLikedTab(tester, const Size(832, 384));
      expect(find.text('Library'), findsNothing);
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();
      final field = rectOf(tester, find.byType(TextField));
      expect(field.width, greaterThan(400), reason: 'a field-only row');
      expect(field.bottom, lessThanOrEqualTo(24 + 48 + 52));
      expect(tester.takeException(), isNull);
    });

    _testWidgetsWithCleanup(
      'portrait phone and tablets: the title picker over one toolbar row',
      (tester) async {
        statusBar24(tester);
        await pumpAlbumsArtists(tester, const Size(390, 844));
        expect(
          find.text('Library'),
          findsNothing,
          reason: 'portrait: the title is the picker',
        );
        expect(rectOf(tester, find.byTooltip('Search')).top, greaterThan(24));
        for (final size in const <Size>[Size(1024, 600), Size(1280, 800)]) {
          await pumpAlbumsArtists(tester, size, desktop: false);
          expect(find.text('Library'), findsNothing, reason: '$size');
          expect(
            rectOf(tester, find.byTooltip('Filters')).center.dy,
            closeTo(rectOf(tester, find.text('3 albums')).center.dy, 2),
          );
        }
        await pumpAlbumsArtists(tester, const Size(1000, 500));
        expect(
          find.byType(TextField),
          findsOneWidget,
          reason: 'desktop 1000x500 has the toolbar field, not the funnel',
        );
        expect(find.byTooltip('Filters'), findsNothing);
        expect(find.text('Library'), findsOneWidget);
      },
    );

    _testWidgetsWithCleanup(
      'short Albums at text scale 1.5 stays one row without overflow',
      (tester) async {
        statusBar24(tester);
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpAlbumsArtists(tester, const Size(832, 384), albumCount: 40);
        expect(tester.takeException(), isNull);
        expect(
          rectOf(tester, find.byTooltip('Filters')).center.dy,
          closeTo(rectOf(tester, find.byTooltip('Search')).center.dy, 4),
        );
        expect(
          rectOf(tester, find.byTooltip('Filters')).right,
          lessThanOrEqualTo(832),
        );
      },
    );

    _testWidgetsWithCleanup(
      'rotation keeps the filter text and the grid offset',
      (tester) async {
        statusBar24(tester);
        await pumpAlbumsArtists(tester, const Size(390, 844), albumCount: 59);
        await _enterSearch(tester, searchAlbums, 'Album');
        await tester.pumpAndSettle();
        final grid = find.byKey(const PageStorageKey<String>('library-albums'));
        await tester.drag(grid, const Offset(0, -300));
        await tester.pumpAndSettle();
        double offset() => tester
            .state<ScrollableState>(
              find
                  .descendant(of: grid, matching: find.byType(Scrollable))
                  .first,
            )
            .position
            .pixels;
        final before = offset();
        expect(before, greaterThan(0));

        for (final size in const <Size>[Size(844, 390), Size(390, 844)]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(
            tester.widget<TextField>(searchAlbums).controller?.text,
            'Album',
          );
        }
        // The grid re-anchors on its first visible row, so the offset is
        // restored to within a fraction of a row, not to the pixel.
        expect(offset(), closeTo(before, 100));
        expect(offset(), greaterThan(100));
      },
    );

    _testWidgetsWithCleanup(
      'short window with the keyboard open keeps the focused field visible',
      (tester) async {
        statusBar24(tester);
        await pumpAlbumsArtists(tester, const Size(832, 384), albumCount: 40);
        tester.view.viewInsets = const FakeViewPadding(bottom: 220);
        await tester.tap(find.byTooltip('Search'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final field = rectOf(tester, searchAlbums);
        expect(field.top, greaterThanOrEqualTo(0));
        expect(field.bottom, lessThanOrEqualTo(384 - 220));
      },
    );

    _testWidgetsWithCleanup(
      'short window of 412x420 (split view) keeps the toolbar on one row',
      (tester) async {
        statusBar24(tester);
        await pumpAlbumsArtists(tester, const Size(412, 420), albumCount: 40);
        expect(tester.takeException(), isNull);
        expect(
          rectOf(tester, find.byTooltip('Filters')).center.dy,
          closeTo(rectOf(tester, find.text('40 albums')).center.dy, 2),
        );
      },
    );

    _testWidgetsWithCleanup(
      'rotating across the short-height breakpoint keeps the field focused',
      (tester) async {
        statusBar24(tester);
        await pumpAlbumsArtists(tester, const Size(390, 844));
        EditableText editable() => tester.widget<EditableText>(
          find.descendant(
            of: searchAlbums,
            matching: find.byType(EditableText),
          ),
        );
        await _enterSearch(tester, searchAlbums, 'abbey');
        await tester.pumpAndSettle();
        expect(editable().focusNode.hasFocus, isTrue);
        for (final size in const <Size>[Size(832, 384), Size(390, 844)]) {
          setAdaptiveTestViewport(tester, size);
          await tester.pumpAndSettle();
          expect(editable().focusNode.hasFocus, isTrue, reason: '$size');
          expect(editable().controller.text, 'abbey', reason: '$size');
        }
        expect(tester.takeException(), isNull);
      },
    );

    _testWidgetsWithCleanup('short window: no results and empty states', (
      tester,
    ) async {
      statusBar24(tester);
      await pumpAlbumsArtists(tester, const Size(832, 384));
      await _enterSearch(tester, searchAlbums, 'zzz');
      await tester.pumpAndSettle();
      expect(find.text('No results for "zzz"'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(
        find.byKey(const ValueKey<String>('libraryClearFiltersAction')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Abbey Road'), findsOneWidget);
      await pumpAlbumsArtists(tester, const Size(832, 384), albumCount: 0);
      expect(find.byType(TextField), findsNothing);
      expect(tester.takeException(), isNull);
    });

    _testWidgetsWithCleanup('Albums and Artists show no field when empty', (
      tester,
    ) async {
      await pumpAlbumsArtists(tester, const Size(390, 900), albumCount: 0);
      expect(find.byType(TextField), findsNothing);
    });

    group('list views (L1b P2b)', () {
      final switchToList = find.byTooltip('Switch to Album List View');
      final switchToGrid = find.byTooltip('Switch to Album Grid View');

      AlbumsTableData album(
        String id,
        String name, {
        String artist = 'Artist',
        int? year,
        int? songs,
        int? duration,
      }) => AlbumsTableData(
        isProvisional: false,
        isExternal: false,
        id: id,
        name: name,
        artistName: artist,
        year: year,
        songCount: songs,
        duration: duration,
        songsHydrated: true,
        artists: const <ArtistRef>[],
      );

      final abbey = album(
        'a3',
        'Abbey Road',
        artist: 'The Beatles',
        year: 1969,
        songs: 17,
        duration: 2820,
      );
      final albums = <AlbumsTableData>[
        album('a1', 'Café Sessions', artist: 'Various', year: 2020, songs: 9),
        album('a2', 'Lemonade', artist: 'Beyoncé', year: 2016, songs: 12),
        abbey,
        album('a4', 'Blue', artist: 'Joni Mitchell', year: 1971, songs: 10),
      ];

      Future<void> pumpList(
        WidgetTester tester,
        Size size, {
        List<AlbumsTableData>? withAlbums,
        TextScaler? textScaler,
        TextDirection? direction,
        GoRouter? router,
        bool? desktop,
      }) async {
        await pumpAlbumsArtists(
          tester,
          size,
          withAlbums: withAlbums ?? albums,
          textScaler: textScaler,
          direction: direction,
          router: router,
          desktop: desktop,
        );
        // A second pump in one test keeps the session's list mode.
        if (switchToList.evaluate().isNotEmpty) {
          await tester.tap(switchToList);
          await tester.pumpAndSettle();
        }
      }

      Finder row(String id) => find.byKey(ValueKey<String>('list-album-$id'));
      Finder tableRow(String id) =>
          find.byKey(ValueKey<String>('table-album-$id'));
      Finder header(String id) =>
          find.byKey(ValueKey<String>('libraryTableHeader-$id'));
      final sortControl = find.byKey(
        const ValueKey<String>('libraryAlbumSortControl'),
      );

      _testWidgetsWithCleanup('touch Albums switch toggles grid and list '
          '(session only)', (tester) async {
        await pumpAlbumsArtists(tester, const Size(390, 844));
        expect(find.byType(AlbumCard), findsWidgets);
        expect(find.byType(AlbumListRow), findsNothing);
        expect(switchToGrid, findsNothing);
        await tester.tap(switchToList);
        await tester.pumpAndSettle();
        expect(find.byType(AlbumListRow), findsNWidgets(3));
        expect(find.byType(AlbumCard), findsNothing);
        await tester.tap(switchToGrid);
        await tester.pumpAndSettle();
        expect(find.byType(AlbumCard), findsWidgets);
        expect(find.byType(AlbumListRow), findsNothing);
      });

      _testWidgetsWithCleanup('desktop Albums pair switches grid and table', (
        tester,
      ) async {
        await pumpAlbumsArtists(tester, const Size(1280, 800));
        expect(find.byType(LibraryTableHeader), findsNothing);
        // The pair shows both; the active button is named, not a switch.
        expect(find.byTooltip('Grid'), findsOneWidget);
        expect(switchToGrid, findsNothing);
        expect(switchToList, findsOneWidget);
        await tester.tap(switchToList);
        await tester.pumpAndSettle();
        expect(find.byTooltip('List'), findsOneWidget);
        expect(switchToGrid, findsOneWidget);
        expect(find.byType(LibraryTableHeader), findsOneWidget);
        expect(find.byType(AlbumTableRow), findsNWidgets(3));
        await tester.tap(switchToGrid);
        await tester.pumpAndSettle();
        expect(find.byType(LibraryTableHeader), findsNothing);
        expect(find.byType(AlbumCard), findsWidgets);
      });

      _testWidgetsWithCleanup(
        'touch list: one column at 899, two at 900; rows are 64 high',
        (tester) async {
          await pumpList(tester, const Size(899, 900), desktop: false);
          expect(
            tester.getTopLeft(row('a1')).dx,
            tester.getTopLeft(row('a2')).dx,
          );
          expect(tester.getSize(row('a3')).height, 64);

          await pumpList(tester, const Size(900, 900), desktop: false);
          expect(
            tester.getTopLeft(row('a1')).dy,
            tester.getTopLeft(row('a2')).dy,
          );
          expect(
            tester.getTopLeft(row('a2')).dx,
            greaterThan(tester.getTopLeft(row('a1')).dx + 300),
          );
          expect(
            tester.getTopLeft(row('a3')).dy,
            greaterThan(tester.getTopLeft(row('a1')).dy),
          );
          expect(tester.takeException(), isNull);

          // Wide enough for the whole second line in the test font.
          await pumpList(tester, const Size(1400, 900), desktop: false);
          expect(tester.getSize(row('a1')).height, 64);
          expect(tester.takeException(), isNull);
        },
      );

      _testWidgetsWithCleanup('touch album row second line', (tester) async {
        await pumpList(tester, const Size(390, 844));
        expect(
          find.descendant(
            of: row('a3'),
            matching: find.text('The Beatles · 1969 · 17 songs · 47 min'),
          ),
          findsOneWidget,
        );
        // No duration: it is left out, not shown as a placeholder.
        expect(
          find.descendant(
            of: row('a1'),
            matching: find.text('Various · 2020 · 9 songs'),
          ),
          findsOneWidget,
        );
      });

      _testWidgetsWithCleanup(
        'touch Artists list: two columns from 900, albums line, letters and '
        'rail stay',
        (tester) async {
          for (final (width, same) in const <(double, bool)>[
            (899, false),
            (900, true),
          ]) {
            await pumpAlbumsArtists(
              tester,
              Size(width, 900),
              desktop: false,
              withArtists: const <ArtistsTableData>[
                ArtistsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'r1',
                  name: 'Beyoncé',
                  albumCount: 2,
                ),
                ArtistsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'r2',
                  name: 'Björk',
                  albumCount: 1,
                ),
              ],
            );
            await _goToPage(tester, 'Artists');
            expect(find.byKey(const Key('artistAlphabetRail')), findsOne);
            expect(find.text('B'), findsWidgets, reason: 'letter header');
            expect(find.text('2 albums'), findsOneWidget);
            expect(find.text('1 album'), findsOneWidget);
            final first = find.byKey(const ValueKey<String>('list-artist-r1'));
            final second = find.byKey(const ValueKey<String>('list-artist-r2'));
            expect(tester.getSize(first).height, 64);
            expect(
              tester.getTopLeft(first).dy == tester.getTopLeft(second).dy,
              same,
              reason: '$width',
            );
          }
        },
      );

      for (final size in const <Size>[Size(1280, 800), Size(1920, 1080)]) {
        _testWidgetsWithCleanup(
          'desktop table at ${size.width.toInt()} stops at 1200 and centres',
          (tester) async {
            await pumpList(tester, size);
            final page = tester.getRect(
              find.byKey(const ValueKey<String>('libraryDesktopPage')),
            );
            expect(page.width, lessThanOrEqualTo(1200));
            expect(page.center.dx, closeTo(size.width / 2, 1));
            final table = tester.getRect(find.byType(LibraryTableHeader));
            expect(table.left, greaterThanOrEqualTo(page.left));
            expect(table.right, lessThanOrEqualTo(page.right));
            expect(tester.getRect(tableRow('a1')).width, table.width);
            for (final id in const <String>['title', 'artist', 'year']) {
              expect(header(id), findsOneWidget);
            }
            expect(find.text('Songs'), findsWidgets);
            expect(find.text('Duration'), findsOneWidget);
            expect(tester.takeException(), isNull);
          },
        );
      }

      _testWidgetsWithCleanup(
        'header click sorts Title, Artist and Year through the sort order '
        'and the toolbar sort follows',
        (tester) async {
          final seen = <Object>[];
          await pumpAlbumsArtists(
            tester,
            const Size(1280, 800),
            withAlbums: albums,
            seen: seen,
          );
          await tester.tap(switchToList);
          await tester.pumpAndSettle();
          expect(find.byIcon(Icons.arrow_upward), findsNothing);
          expect(find.byIcon(Icons.arrow_downward), findsNothing);

          for (final (id, order, label, arrow)
              in const <(String, AlbumSortOrder, String, IconData)>[
                ('title', AlbumSortOrder.name, 'Name', Icons.arrow_upward),
                ('artist', AlbumSortOrder.artist, 'Artist', Icons.arrow_upward),
                (
                  'year',
                  AlbumSortOrder.newest,
                  'Newest (Year)',
                  Icons.arrow_downward,
                ),
              ]) {
            seen.clear();
            await tester.tap(header(id));
            await tester.pumpAndSettle();
            expect(
              seen.whereType<({AlbumSortOrder sort, int limit})>().any(
                (r) => r.sort == order,
              ),
              isTrue,
              reason: id,
            );
            expect(
              find.descendant(
                of: sortControl,
                matching: find.text('Sort: $label'),
              ),
              findsOneWidget,
              reason: id,
            );
            expect(
              find.descendant(of: header(id), matching: find.byIcon(arrow)),
              findsOneWidget,
              reason: id,
            );
          }
          expect(find.byIcon(Icons.arrow_upward), findsNothing);
        },
      );

      _testWidgetsWithCleanup('non-sortable headers do nothing', (
        tester,
      ) async {
        final seen = <Object>[];
        await pumpAlbumsArtists(
          tester,
          const Size(1280, 800),
          withAlbums: albums,
          seen: seen,
        );
        await tester.tap(switchToList);
        await tester.pumpAndSettle();
        seen.clear();
        for (final label in const <String>['Songs', 'Duration']) {
          await tester.tap(
            find.descendant(
              of: find.byType(LibraryTableHeader),
              matching: find.text(label),
            ),
          );
          await tester.pumpAndSettle();
        }
        expect(seen, isEmpty);
        expect(find.byIcon(Icons.arrow_upward), findsNothing);
        expect(find.byIcon(Icons.arrow_downward), findsNothing);
        expect(
          find.descendant(
            of: sortControl,
            matching: find.text('Sort: Recently Added'),
          ),
          findsOneWidget,
        );
      });

      _testWidgetsWithCleanup('table rows show Play, Like, More on hover', (
        tester,
      ) async {
        await pumpList(tester, const Size(1280, 800));
        Finder action(String name, String id) =>
            find.byKey(ValueKey<String>('libraryTable$name-$id'));
        expect(action('Play', 'a1'), findsNothing);

        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(tester.getCenter(tableRow('a1')));
        await tester.pumpAndSettle();
        for (final name in const <String>['Play', 'Like', 'More']) {
          expect(action(name, 'a1'), findsOneWidget, reason: name);
          expect(action(name, 'a2'), findsNothing);
        }
        final before = tester.getRect(find.text('Café Sessions'));
        await mouse.moveTo(tester.getCenter(tableRow('a2')));
        await tester.pumpAndSettle();
        expect(action('Play', 'a1'), findsNothing);
        expect(action('Play', 'a2'), findsOneWidget);
        expect(tester.getRect(find.text('Café Sessions')), before);
        expect(tester.takeException(), isNull);
      });

      _testWidgetsWithCleanup('desktop table: sorted header is announced, and '
          'tabbing to a row reveals its actions', (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpList(tester, const Size(1280, 800));
        await tester.tap(header('title'));
        await tester.pumpAndSettle();
        final sorted = tester
            .widget<LibraryTableHeader>(find.byType(LibraryTableHeader))
            .columns
            .firstWhere((c) => c.sorted);
        // Any row's More button: the focused row's action slot is open.
        final more = find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'libraryTableMore-',
              ),
        );
        final node = tester.getSemantics(header(sorted.id));
        expect(node.label, contains(sorted.label));
        expect(node.label, matches(RegExp('Sorted (ascending|descending)')));
        expect(
          node,
          isSemantics(isButton: true, hasSelectedState: true, isSelected: true),
        );

        expect(more, findsNothing);
        for (var i = 0; i < 40 && more.evaluate().isEmpty; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
        }
        expect(more, findsOneWidget);
        semantics.dispose();
      });

      _testWidgetsWithCleanup('artists table: columns, More on hover only', (
        tester,
      ) async {
        await pumpAlbumsArtists(tester, const Size(1280, 800));
        await _goToPage(tester, 'Artists');
        expect(find.byType(LibraryTableHeader), findsOneWidget);
        expect(find.byType(ArtistCard), findsNothing);
        expect(find.text('Albums'), findsWidgets);
        expect(
          find.descendant(
            of: find.byType(LibraryTableHeader),
            matching: find.byIcon(Icons.arrow_upward),
          ),
          findsOneWidget,
        );
        const more = ValueKey<String>('libraryTableMore-r1');
        expect(find.byKey(more), findsNothing);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(
          tester.getCenter(
            find.byKey(const ValueKey<String>('table-artist-r1')),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(more), findsOneWidget);
        expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
        expect(tester.takeException(), isNull);
      });

      _testWidgetsWithCleanup('row tap opens the album, touch and desktop', (
        tester,
      ) async {
        final router = _RecordingRouter();
        await pumpList(tester, const Size(390, 844), router: router);
        await tester.tap(row('a3'));
        await tester.pumpAndSettle();
        expect(router.pushed, <String>[AppRoutes.album('a3')]);

        router.pushed.clear();
        await pumpList(tester, const Size(1280, 800), router: router);
        await tester.tap(tableRow('a2'));
        await tester.pumpAndSettle();
        expect(router.pushed, <String>[AppRoutes.album('a2')]);
      });

      _testWidgetsWithCleanup('lists stay lazy with 6000 albums', (
        tester,
      ) async {
        final many = <AlbumsTableData>[
          for (var i = 0; i < 6000; i++) album('m$i', 'Album $i', year: 2000),
        ];
        await pumpList(tester, const Size(390, 844), withAlbums: many);
        expect(find.byType(AlbumListRow).evaluate().length, lessThan(40));
        await pumpList(tester, const Size(1280, 800), withAlbums: many);
        expect(find.byType(AlbumTableRow).evaluate().length, lessThan(40));
        expect(tester.takeException(), isNull);
      });

      _testWidgetsWithCleanup('the list keeps paging as it scrolls', (
        tester,
      ) async {
        final many = <AlbumsTableData>[
          for (var i = 0; i < 6000; i++) album('m$i', 'Album $i', year: 2000),
        ];
        final limits = await pumpAlbumsArtists(
          tester,
          const Size(390, 844),
          withAlbums: many,
        );
        await tester.tap(switchToList);
        await tester.pumpAndSettle();
        expect(limits, isNot(contains(120)));
        await tester.fling(
          find.byType(AlbumListRow).first,
          const Offset(0, -6000),
          8000,
        );
        await tester.pumpAndSettle();
        expect(limits, contains(120));
      });

      _testWidgetsWithCleanup('text scale 2.0: phone list and desktop table '
          'do not overflow', (tester) async {
        await pumpList(
          tester,
          const Size(390, 844),
          textScaler: const TextScaler.linear(2),
        );
        expect(find.byType(AlbumListRow), findsWidgets);
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(row('a3')).height,
          greaterThan(64),
          reason: 'the row grows with the text',
        );

        await pumpList(
          tester,
          const Size(1100, 800),
          textScaler: const TextScaler.linear(2),
        );
        expect(find.byType(AlbumTableRow), findsWidgets);
        expect(tester.takeException(), isNull);
      });

      _testWidgetsWithCleanup('RTL mirrors the list row', (tester) async {
        await pumpList(
          tester,
          const Size(390, 844),
          direction: TextDirection.rtl,
        );
        final rowRect = tester.getRect(row('a3'));
        final cover = tester.getRect(
          find.descendant(of: row('a3'), matching: find.byType(CoverArtImage)),
        );
        final more = tester.getRect(
          find.descendant(
            of: row('a3'),
            matching: find.byIcon(Icons.more_horiz),
          ),
        );
        expect(cover.center.dx, greaterThan(rowRect.center.dx));
        expect(more.center.dx, lessThan(rowRect.center.dx));
        expect(tester.takeException(), isNull);
      });
    });

    group('desktop toolbars (L1b P2a)', () {
      Finder field() => find.byType(TextField);
      Finder pill(String key) => find.byKey(ValueKey<String>(key));
      bool pillOn(WidgetTester tester, String key) => tester
          .widget<FilterChip>(
            find.descendant(of: pill(key), matching: find.byType(FilterChip)),
          )
          .selected;

      for (final size in const <Size>[Size(1280, 800), Size(1920, 1080)]) {
        _testWidgetsWithCleanup(
          'Albums at ${size.width.toInt()}: title, count, field, pills, sort; '
          'the grid page uses the full width',
          (tester) async {
            await pumpAlbumsArtists(tester, size, sidebarShowsSections: true);
            expect(find.text('Albums'), findsOneWidget);
            expect(find.text('3 albums'), findsOneWidget);
            expect(
              find.widgetWithText(TextField, 'Search albums...'),
              findsOne,
            );
            expect(pill('libraryPillLiked'), findsOneWidget);
            expect(pill('libraryPillDownloaded'), findsOneWidget);
            expect(
              find.byKey(const ValueKey<String>('libraryAlbumSortControl')),
              findsOneWidget,
            );
            expect(find.byType(FloatingActionButton), findsNothing);
            expect(find.byType(LibrarySortFilterRow<Object?>), findsNothing);
            final bar = tester.getRect(
              find.byKey(const ValueKey<String>('libraryDesktopToolbar')),
            );
            // A grid adds columns instead of stopping at 1200: the page spans
            // the window and the toolbar sits on the grid's inset.
            final page = tester.getRect(
              find.byKey(const ValueKey<String>('libraryDesktopPage')),
            );
            expect(page.width, size.width);
            expect(bar.left, ContentLayout.padding(size.width));
            expect(bar.right, size.width - ContentLayout.padding(size.width));
            expect(tester.takeException(), isNull);
          },
        );
      }

      for (final (mode, capped) in const <(String, bool)>[
        ('list', true),
        ('grid', false),
      ]) {
        _testWidgetsWithCleanup(
          'Artists $mode at 1920: ${capped ? 'toolbar and list stop at 1200 '
                    'and centre' : 'the grid page spans the window'}',
          (tester) async {
            const width = 1920.0;
            setAdaptiveTestViewport(tester, const Size(width, 1000));
            await _pumpLibraryScreen(
              tester,
              artistViewMode: mode,
              overrides: [
                artistsProvider.overrideWithValue(
                  const AsyncData(<ArtistsTableData>[
                    ArtistsTableData(
                      isProvisional: false,
                      isExternal: false,
                      id: 'wide-artist',
                      name: 'Aardvark',
                      albumCount: 1,
                    ),
                  ]),
                ),
                albumCountProvider.overrideWithValue(const AsyncData(0)),
                pagedAlbumsProvider.overrideWith(
                  (ref, request) => Stream.value(const <AlbumsTableData>[]),
                ),
              ],
            );
            await _switchToArtistsTab(tester);

            final page = tester.getRect(
              find.byKey(const ValueKey<String>('libraryDesktopPage')),
            );
            final bar = tester.getRect(
              find.byKey(const ValueKey<String>('libraryDesktopToolbar')),
            );
            if (capped) {
              expect(page.width, 1200);
              expect(page.center.dx, closeTo(width / 2, 1));
              expect(bar.left, greaterThanOrEqualTo(page.left));
              expect(bar.right, lessThanOrEqualTo(page.right));
            } else {
              expect(page.width, width);
              expect(bar.left, ContentLayout.padding(width));
            }
            expect(tester.takeException(), isNull);
          },
        );
      }

      _testWidgetsWithCleanup(
        'without sidebar sections the old Library bar names the page: no title',
        (tester) async {
          await pumpAlbumsArtists(tester, const Size(1280, 800));
          expect(find.text('3 albums'), findsOneWidget);
          expect(find.text('Albums'), findsOneWidget, reason: 'the tab only');
        },
      );

      _testWidgetsWithCleanup(
        'Albums field filters like type-to-filter and a focused field is not '
        'doubled by page typing',
        (tester) async {
          await pumpAlbumsArtists(tester, const Size(1280, 800));
          await tester.enterText(field(), 'abb');
          await tester.pumpAndSettle();
          expect(find.text('Abbey Road'), findsOneWidget);
          expect(find.text('Lemonade'), findsNothing);
          expect(find.textContaining('Filtering:'), findsNothing);

          // The page key handler leaves a focused field alone.
          await tester.sendKeyEvent(LogicalKeyboardKey.keyZ, character: 'z');
          await tester.pumpAndSettle();
          expect(find.textContaining('Filtering:'), findsNothing);
          expect(find.text('Abbey Road'), findsOneWidget);

          // Clearing from the field restores the list.
          await tester.tap(find.byIcon(Icons.close));
          await tester.pumpAndSettle();
          expect(find.text('Lemonade'), findsOneWidget);

          // Type-to-filter, then editing the field takes the query over.
          FocusManager.instance.primaryFocus?.unfocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.keyL, character: 'l');
          await tester.pumpAndSettle();
          expect(find.widgetWithText(TextField, 'l'), findsOneWidget);
          await tester.enterText(field(), 'lem');
          await tester.pumpAndSettle();
          expect(find.textContaining('Filtering:'), findsNothing);
          expect(find.text('Lemonade'), findsOneWidget);
          expect(find.text('Abbey Road'), findsNothing);
        },
      );

      _testWidgetsWithCleanup(
        'Albums Liked and Downloaded pills toggle the filters',
        (tester) async {
          final seen = <Object>[];
          await pumpAlbumsArtists(tester, const Size(1280, 800), seen: seen);
          expect(pillOn(tester, 'libraryPillLiked'), isFalse);
          await tester.tap(pill('libraryPillLiked'));
          await tester.pumpAndSettle();
          expect(pillOn(tester, 'libraryPillLiked'), isTrue);
          expect(
            seen.whereType<({AlbumSortOrder sort, bool likedOnly})>().any(
              (r) => r.likedOnly,
            ),
            isTrue,
          );
          await tester.tap(pill('libraryPillLiked'));
          await tester.pumpAndSettle();
          expect(pillOn(tester, 'libraryPillLiked'), isFalse);

          await tester.tap(pill('libraryPillDownloaded'));
          await tester.pumpAndSettle();
          expect(pillOn(tester, 'libraryPillDownloaded'), isTrue);
          await tester.tap(pill('libraryPillDownloaded'));
          await tester.pumpAndSettle();
          expect(pillOn(tester, 'libraryPillDownloaded'), isFalse);
        },
      );

      _testWidgetsWithCleanup('Albums sort menu changes the sort', (
        tester,
      ) async {
        final seen = <Object>[];
        await pumpAlbumsArtists(tester, const Size(1280, 800), seen: seen);
        await tester.tap(
          find.byKey(const ValueKey<String>('libraryAlbumSortControl')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Name').last);
        await tester.pumpAndSettle();
        expect(
          seen.whereType<({AlbumSortOrder sort, int limit})>().any(
            (r) => r.sort == AlbumSortOrder.name,
          ),
          isTrue,
        );
      });

      _testWidgetsWithCleanup(
        'Artists: field, Liked and Downloaded pills, List/Grid pair via the DAO',
        (tester) async {
          await tester.runAsync(
            () => _testDatabase.appSettingsDao.updateArtistViewMode('list'),
          );
          await pumpAlbumsArtists(tester, const Size(1280, 800));
          await _goToPage(tester, 'Artists');
          expect(find.text('2 artists'), findsOneWidget);
          expect(find.widgetWithText(TextField, 'Search artists...'), findsOne);
          expect(pill('libraryPillLiked'), findsOneWidget);
          expect(pill('libraryPillDownloaded'), findsOneWidget);
          expect(find.byType(FilterChip), findsNWidgets(2));

          await tester.tap(pill('libraryPillLiked'));
          await tester.pumpAndSettle();
          expect(find.text('Rihanna'), findsOneWidget);
          expect(find.text('Beyoncé'), findsNothing);
          await tester.tap(pill('libraryPillLiked'));
          await tester.pumpAndSettle();

          await tester.enterText(field(), 'bey');
          await tester.pumpAndSettle();
          expect(find.text('Rihanna'), findsNothing);
          expect(find.text('Beyoncé'), findsOneWidget);

          await tester.tap(find.byTooltip('Switch to Artist Grid View'));
          await tester.runAsync(() async {
            final row = await _testDatabase.appSettingsDao.getSettings();
            expect(row!.artistViewMode, 'grid');
          });
          // The provider is pinned to list: its button is the named one.
          await tester.tap(find.byTooltip('List'));
          await tester.runAsync(() async {
            final row = await _testDatabase.appSettingsDao.getSettings();
            expect(row!.artistViewMode, 'list');
          });
        },
      );

      _testWidgetsWithCleanup('Liked: count and search only', (tester) async {
        await pumpAlbumsArtists(tester, const Size(1280, 800));
        await _goToPage(tester, 'Liked');
        expect(field(), findsOneWidget);
        expect(find.byType(FilterChip), findsNothing);
        expect(find.byType(FloatingActionButton), findsNothing);
      });

      for (final size in const <Size>[Size(1280, 800), Size(1920, 1080)]) {
        _testWidgetsWithCleanup(
          'Playlists at ${size.width.toInt()}: New Playlist button opens the '
          'dialog, no FAB, toolbar capped',
          (tester) async {
            await _pumpPlaylistsTab(
              tester,
              viewport: size,
              items: const <PlaylistLibraryItem>[
                PlaylistLibraryItem.normal(_roadTrip),
              ],
            );
            expect(find.text('1 playlist'), findsOneWidget);
            expect(field(), findsOneWidget);
            expect(find.byType(FloatingActionButton), findsNothing);
            final bar = tester.getRect(
              find.byKey(const ValueKey<String>('libraryDesktopToolbar')),
            );
            expect(bar.width, lessThanOrEqualTo(1200));
            await tester.tap(find.widgetWithText(FilledButton, 'New Playlist'));
            await tester.pumpAndSettle();
            expect(find.byType(AlertDialog), findsOneWidget);
          },
        );
      }

      _testWidgetsWithCleanup(
        'a type-to-filter query is seeded into the field of the next page',
        (tester) async {
          await pumpAlbumsArtists(tester, const Size(1280, 900));
          for (final char in 'ab'.split('')) {
            await tester.sendKeyEvent(
              LogicalKeyboardKey.findKeyByKeyId(char.codeUnitAt(0))!,
              character: char,
            );
          }
          await tester.pumpAndSettle();
          await _goToPage(tester, 'Artists');
          await tester.pumpAndSettle();
          expect(find.widgetWithText(TextField, 'ab'), findsOneWidget);
        },
      );

      _testWidgetsWithCleanup(
        'text scale 2.0 at 1100 wide: Albums and Artists toolbars do not overflow',
        (tester) async {
          await pumpAlbumsArtists(
            tester,
            const Size(1100, 800),
            textScaler: const TextScaler.linear(2),
          );
          expect(tester.takeException(), isNull);
          await _goToPage(tester, 'Artists');
          expect(tester.takeException(), isNull);
        },
      );
    });

    _testWidgetsWithCleanup(
      'desktop Albums and Artists: type-to-filter filters and fills the field',
      (tester) async {
        await pumpAlbumsArtists(tester, const Size(1280, 900));
        expect(find.byType(TextField), findsOneWidget);

        for (final char in 'abb'.split('')) {
          await tester.sendKeyEvent(
            LogicalKeyboardKey.findKeyByKeyId(char.codeUnitAt(0))!,
            character: char,
          );
        }
        await tester.pumpAndSettle();
        expect(find.text('Filtering: "abb"'), findsOneWidget);
        expect(find.text('Abbey Road'), findsOneWidget);
        expect(find.text('Lemonade'), findsNothing);
        expect(find.widgetWithText(TextField, 'abb'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('Lemonade'), findsOneWidget);
        expect(find.widgetWithText(TextField, 'abb'), findsNothing);

        await _goToPage(tester, 'Artists');
        await tester.pumpAndSettle();
        for (final char in 'rih'.split('')) {
          await tester.sendKeyEvent(
            LogicalKeyboardKey.findKeyByKeyId(char.codeUnitAt(0))!,
            character: char,
          );
        }
        await tester.pumpAndSettle();
        expect(find.text('Rihanna'), findsOneWidget);
        expect(find.text('Beyoncé'), findsNothing);
        expect(find.widgetWithText(TextField, 'rih'), findsOneWidget);
      },
    );

    _testWidgetsWithCleanup(
      'playlists tab filter field matches displayed titles case-insensitively',
      (tester) async {
        await _pumpPlaylistsTab(
          tester,
          items: const <PlaylistLibraryItem>[
            PlaylistLibraryItem.normal(_roadTrip),
            PlaylistLibraryItem.normal(
              PlaylistsTableData(isLocal: false, id: 'g', name: 'Gym'),
            ),
            PlaylistLibraryItem.trending(null),
          ],
        );
        final field = find.byType(TextField);
        expect(find.byTooltip('Search'), findsOneWidget);

        await _enterSearch(tester, field, 'GY');
        await tester.pumpAndSettle();
        expect(find.text('Gym'), findsOneWidget);
        expect(find.text('Road Trip'), findsNothing);
        expect(find.text('Trending Now'), findsNothing);
        // One section left: no header.
        expect(find.text('Your Playlists'), findsNothing);

        await _enterSearch(tester, field, 'trend');
        await tester.pumpAndSettle();
        expect(find.text('Trending Now'), findsOneWidget);
        expect(find.text('Gym'), findsNothing);

        await _enterSearch(tester, field, 'zzz');
        await tester.pumpAndSettle();
        expect(find.text('No results for "zzz"'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey<String>('playlistsClearFilterAction')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Road Trip'), findsOneWidget);
        expect(find.text('Gym'), findsOneWidget);
        expect(tester.widget<TextField>(field).controller?.text, isEmpty);
      },
    );

    _testWidgetsWithCleanup('playlists tab filter folds accents and case', (
      tester,
    ) async {
      await _pumpPlaylistsTab(
        tester,
        items: const <PlaylistLibraryItem>[
          PlaylistLibraryItem.normal(
            PlaylistsTableData(isLocal: false, id: 'c', name: 'Caf\u00e9 Mix'),
          ),
          PlaylistLibraryItem.normal(_roadTrip),
        ],
      );
      await _enterSearch(tester, find.byType(TextField), 'CAFE');
      await tester.pumpAndSettle();
      expect(find.text('Caf\u00e9 Mix'), findsOneWidget);
      expect(find.text('Road Trip'), findsNothing);
    });

    _testWidgetsWithCleanup(
      'desktop playlists tab filters by the Library type-to-filter query',
      (tester) async {
        await _pumpPlaylistsTab(
          tester,
          viewport: const Size(1366, 900),
          items: const <PlaylistLibraryItem>[
            PlaylistLibraryItem.normal(_roadTrip),
            PlaylistLibraryItem.normal(
              PlaylistsTableData(isLocal: false, id: 'g', name: 'Gym'),
            ),
          ],
        );
        // Desktop has no filter field; the typed query drives the list.
        expect(find.byTooltip('Search'), findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.keyG, character: 'g');
        await tester.sendKeyEvent(LogicalKeyboardKey.keyY, character: 'y');
        await tester.pumpAndSettle();
        expect(find.text('Gym'), findsOneWidget);
        expect(find.text('Road Trip'), findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.keyQ, character: 'q');
        await tester.pumpAndSettle();
        expect(find.text('No results for "gyq"'), findsWidgets);
        await tester.tap(
          find.byKey(const ValueKey<String>('playlistsClearFilterAction')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Road Trip'), findsOneWidget);
      },
    );

    _testWidgetsWithCleanup(
      'playlists tab navigates ListenBrainz rows to detail',
      (tester) async {
        await tester.pumpWidget(
          _buildLibraryScreenRouter(
            showPlaylistsPage: true,
            overrides: [
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
              ),
              albumCountProvider.overrideWithValue(const AsyncData(0)),
              pagedAlbumsProvider.overrideWith(
                (ref, request) => Stream.value(const <AlbumsTableData>[]),
              ),
              artistsProvider.overrideWithValue(
                const AsyncData(<ArtistsTableData>[]),
              ),
              playlistSyncProvider.overrideWith((ref) async {}),
              playlistLibraryItemsProvider.overrideWithValue(
                AsyncData<List<PlaylistLibraryItem>>(<PlaylistLibraryItem>[
                  PlaylistLibraryItem.virtual(
                    _virtualPlaylist(
                      identifier: 'jams',
                      title: 'Weekly Jams',
                      sourcePatch: 'weekly-jams',
                    ),
                  ),
                ]),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await _goToPage(tester, 'Playlists');
        await tester.pumpAndSettle();

        await tester.tap(find.text('Weekly Jams'));
        await tester.pumpAndSettle();

        expect(find.text('ListenBrainz detail weekly-jams'), findsOneWidget);
      },
    );

    _testWidgetsWithCleanup(
      'removing radio tab while selected clamps tab index without crashing',
      (tester) async {
        final showRadioToggleProvider =
            NotifierProvider<_ShowRadioToggle, bool>(_ShowRadioToggle.new);
        final container = ProviderContainer(
          overrides: withTestDatabase(
            _testDatabase,
            overrides: [
              showRadioPageProvider.overrideWith(
                (ref) => ref.watch(showRadioToggleProvider),
              ),
              showArtistsPageProvider.overrideWithValue(true),
              showPlaylistsPageProvider.overrideWithValue(false),
              librarySyncControllerProvider.overrideWith(
                () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
              ),
              artistsProvider.overrideWithValue(
                const AsyncData(<ArtistsTableData>[]),
              ),
              albumCountProvider.overrideWithValue(const AsyncData(0)),
              pagedAlbumsProvider.overrideWith(
                (ref, request) => Stream.value(const <AlbumsTableData>[]),
              ),
              radioStationsProvider.overrideWith(
                (ref) async => const <InternetRadioStation>[],
              ),
            ],
          ),
        );
        addTearDown(container.dispose);
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme: testTheme(),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const LibraryScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _goToPage(tester, 'Radio');
        await tester.pumpAndSettle();

        container.read(showRadioToggleProvider.notifier).state = false;
        await tester.pump();
        await tester.pumpAndSettle();

        // The hidden page's section falls back to the first page.
        expect(_headerTitles(tester), <String>['Albums']);
        await _openPicker(tester);
        expect(
          find.byKey(const ValueKey<String>('libraryPagePickerRow-radio')),
          findsNothing,
        );
        expect(
          find.byKey(const ValueKey<String>('libraryPagePickerRow-albums')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    _testWidgetsWithCleanup(
      'opening Liked reads local data without requesting stale synchronization',
      (tester) async {
        final staleTargetRequests = <LibrarySyncTarget>[];
        setAdaptiveTestViewport(tester, const Size(700, 1200));
        await _pumpLibraryScreen(
          tester,
          overrides: [
            showLikedPageProvider.overrideWithValue(true),
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(
                const LibrarySyncState.idle(),
                onTarget: staleTargetRequests.add,
              ),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
            likedAlbumsRecentProvider.overrideWithValue(
              const AsyncData(<AlbumsTableData>[]),
            ),
            likedAlbumsProvider.overrideWithValue(
              const AsyncData(<AlbumsTableData>[]),
            ),
            likedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[
                SongsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'liked-song-1',
                  title: 'Desktop Liked Song',
                  artistName: 'Desktop Artist',
                  albumName: 'Desktop Album',
                  duration: 245,
                ),
              ]),
            ),
          ],
        );

        await _goToPage(tester, 'Liked');
        await tester.pumpAndSettle();

        expect(staleTargetRequests, isEmpty);

        expect(find.byType(TrackListTile), findsOneWidget);
        expect(find.byType(DesktopListRow), findsNothing);
        final compactMoreButton = find.ancestor(
          of: find.descendant(
            of: find.byType(TrackListTile),
            matching: find.byIcon(Icons.more_vert),
          ),
          matching: find.byType(IconButton),
        );
        expect(
          tester.widget<IconButton>(compactMoreButton).tooltip,
          MaterialLocalizations.of(tester.element(compactMoreButton))
              .showMenuTooltip,
        );

        tester.view.physicalSize = const Size(1200, 1200);
        await tester.pumpAndSettle();

        expect(find.byType(TrackListTile), findsOneWidget);
        expect(find.byType(DesktopListRow), findsNothing);
        expect(find.text('Desktop Liked Song'), findsOneWidget);
        final desktopMoreButton = find.ancestor(
          of: find.descendant(
            of: find.byType(TrackListTile),
            matching: find.byIcon(Icons.more_horiz_rounded),
          ),
          matching: find.byType(IconButton),
        );
        expect(tester.widget<IconButton>(desktopMoreButton).tooltip, 'More');
        await tester.tap(desktopMoreButton);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Play Now'), findsOneWidget);
        expect(find.byType(BottomSheet), findsNothing);
        await tester.tapAt(const Offset(8, 8));
        await tester.pump(const Duration(milliseconds: 300));
      },
    );

    _testWidgetsWithCleanup(
      'liked tab play renders and queues songs from liked albums only',
      (tester) async {
        await _pumpLibraryScreen(
          tester,
          overrides: [
            showLikedPageProvider.overrideWithValue(true),
            queueProvider.overrideWith(_QueueSpyController.new),
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
            likedArtistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            likedAlbumsRecentProvider.overrideWithValue(
              AsyncData(<AlbumsTableData>[
                _likedAlbum(id: 'liked-album-1', name: 'Liked Album 1'),
              ]),
            ),
            likedAlbumsProvider.overrideWithValue(
              AsyncData(<AlbumsTableData>[
                _likedAlbum(id: 'liked-album-1', name: 'Liked Album 1'),
              ]),
            ),
            likedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            likedAlbumSongsProvider.overrideWithValue(
              AsyncData(<SongsTableData>[
                _likedSong(
                  id: 'album-song-1',
                  title: 'Album Song 1',
                  albumId: 'liked-album-1',
                  albumName: 'Liked Album 1',
                  track: 1,
                ),
                _likedSong(
                  id: 'album-song-2',
                  title: 'Album Song 2',
                  albumId: 'liked-album-1',
                  albumName: 'Liked Album 1',
                  track: 2,
                ),
              ]),
            ),
          ],
        );

        await _goToPage(tester, 'Liked');
        await tester.pumpAndSettle();

        expect(find.widgetWithText(FilledButton, 'Play'), findsOneWidget);
        expect(find.widgetWithText(FilledButton, 'Shuffle'), findsOneWidget);

        await tester.tap(find.widgetWithText(FilledButton, 'Play'));
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(LibraryScreen)),
        );
        final queueSpy =
            container.read(queueProvider.notifier) as _QueueSpyController;
        expect(queueSpy.lastReplaceIds, <String>[
          'album-song-1',
          'album-song-2',
        ]);
        expect(queueSpy.lastStartIndex, 0);
        expect(queueSpy.lastAutoPlay, isTrue);
      },
    );

    _testWidgetsWithCleanup(
      'liked song tap queues combined deduplicated liked playback list',
      (tester) async {
        await _pumpLibraryScreen(
          tester,
          overrides: [
            showLikedPageProvider.overrideWithValue(true),
            albumQueueEnabledProvider.overrideWithValue(true),
            likedQueueEnabledProvider.overrideWithValue(true),
            queueProvider.overrideWith(_QueueSpyController.new),
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
            likedArtistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            likedAlbumsRecentProvider.overrideWithValue(
              AsyncData(<AlbumsTableData>[
                _likedAlbum(id: 'liked-album-overlap', name: 'Overlap Album'),
              ]),
            ),
            likedAlbumsProvider.overrideWithValue(
              AsyncData(<AlbumsTableData>[
                _likedAlbum(id: 'liked-album-overlap', name: 'Overlap Album'),
              ]),
            ),
            likedSongsProvider.overrideWithValue(
              AsyncData(<SongsTableData>[
                _likedSong(
                  id: 'liked-song-1',
                  title: 'Visible Song',
                  albumId: 'liked-album-overlap',
                  albumName: 'Overlap Album',
                  track: 1,
                ),
                _likedSong(
                  id: 'shared-song',
                  title: 'Shared Song',
                  albumId: 'liked-album-overlap',
                  albumName: 'Overlap Album',
                  track: 2,
                ),
              ]),
            ),
            likedAlbumSongsProvider.overrideWithValue(
              AsyncData(<SongsTableData>[
                _likedSong(
                  id: 'shared-song',
                  title: 'Shared Song',
                  albumId: 'liked-album-overlap',
                  albumName: 'Overlap Album',
                  track: 2,
                ),
                _likedSong(
                  id: 'album-only-song',
                  title: 'Album Only Song',
                  albumId: 'liked-album-overlap',
                  albumName: 'Overlap Album',
                  track: 3,
                ),
              ]),
            ),
          ],
        );

        await _goToPage(tester, 'Liked');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Shared Song'));
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(LibraryScreen)),
        );
        final queueSpy =
            container.read(queueProvider.notifier) as _QueueSpyController;
        expect(queueSpy.lastReplaceIds, <String>[
          'liked-song-1',
          'shared-song',
          'album-only-song',
        ]);
        expect(queueSpy.lastStartIndex, 1);
        expect(queueSpy.lastAutoPlay, isTrue);
      },
    );

    _testWidgetsWithCleanup(
      'liked shuffle respects downloaded-only filtering for liked album tracks',
      (tester) async {
        await _pumpLibraryScreen(
          tester,
          overrides: [
            showLikedPageProvider.overrideWithValue(true),
            downloadedOnlyFilterProvider.overrideWith(
              _DownloadedOnlyEnabledController.new,
            ),
            queueProvider.overrideWith(_QueueSpyController.new),
            librarySyncControllerProvider.overrideWith(
              () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
            ),
            artistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            albumCountProvider.overrideWithValue(const AsyncData(0)),
            pagedAlbumsProvider.overrideWith(
              (ref, request) => Stream.value(const <AlbumsTableData>[]),
            ),
            likedArtistsProvider.overrideWithValue(
              const AsyncData(<ArtistsTableData>[]),
            ),
            downloadedSongIdsProvider.overrideWithValue(
              const AsyncData(<String>{'downloaded-album-song'}),
            ),
            downloadedContentIdsProvider.overrideWithValue(
              const AsyncData((
                albumIds: <String>{'liked-album-filter'},
                artistIds: <String>{},
              )),
            ),
            likedAlbumsRecentProvider.overrideWithValue(
              AsyncData(<AlbumsTableData>[
                _likedAlbum(id: 'liked-album-filter', name: 'Filtered Album'),
              ]),
            ),
            likedAlbumsProvider.overrideWithValue(
              AsyncData(<AlbumsTableData>[
                _likedAlbum(id: 'liked-album-filter', name: 'Filtered Album'),
              ]),
            ),
            likedSongsProvider.overrideWithValue(
              const AsyncData(<SongsTableData>[]),
            ),
            likedAlbumSongsProvider.overrideWithValue(
              AsyncData(<SongsTableData>[
                _likedSong(
                  id: 'downloaded-album-song',
                  title: 'Downloaded Album Song',
                  albumId: 'liked-album-filter',
                  albumName: 'Filtered Album',
                  track: 1,
                ),
                _likedSong(
                  id: 'stream-only-song',
                  title: 'Stream Only Song',
                  albumId: 'liked-album-filter',
                  albumName: 'Filtered Album',
                  track: 2,
                ),
              ]),
            ),
          ],
        );

        await _goToPage(tester, 'Liked');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Shuffle'));
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(LibraryScreen)),
        );
        final queueSpy =
            container.read(queueProvider.notifier) as _QueueSpyController;
        expect(queueSpy.lastReplaceIds, <String>['downloaded-album-song']);
      },
    );

    for (final mode in <String>['grid', 'list']) {
      for (final width in <double>[360, 375, 390, 412, 1000, 1920]) {
        _testWidgetsWithCleanup(
          'artists $mode at $width px: the toolbar count and the letter '
          'header sit on the page inset',
          (tester) async {
            setAdaptiveTestViewport(tester, Size(width, 900));
            await _pumpLibraryScreen(
              tester,
              artistViewMode: mode,
              overrides: [
                artistsProvider.overrideWithValue(
                  AsyncData(<ArtistsTableData>[
                    ArtistsTableData(
                      isProvisional: false,
                      isExternal: false,
                      id: 'inset-artist',
                      name: 'Aardvark',
                      albumCount: 1,
                    ),
                  ]),
                ),
                albumCountProvider.overrideWithValue(const AsyncData(0)),
                pagedAlbumsProvider.overrideWith(
                  (ref, request) => Stream.value(const <AlbumsTableData>[]),
                ),
              ],
            );
            await _switchToArtistsTab(tester);

            // Desktop (1920) caps and centres a list page at 1200, a grid page
            // spans the window: the toolbar title and the content share the
            // page's left edge.
            final capped = width >= 1920 && mode == 'list';
            final left = capped ? (width - 1200) / 2 : 0.0;
            final pageWidth = capped ? 1200.0 : width;
            final count = tester.getTopLeft(find.text('1 artist')).dx;
            final header = tester.getTopLeft(find.text('A').first).dx;
            // The desktop table's rows sit on the page inset like the toolbar;
            // a touch list starts at 16.
            final inset = mode == 'grid' || capped
                ? ContentLayout.padding(pageWidth)
                : 16.0;
            // The toolbar sits on the same inset as the content below it.
            expect(count, left + inset);
            expect(header, left + inset);
            // List rows run edge to edge; only grid cells sit on the inset.
            if (mode == 'grid') {
              expect(
                tester.getTopLeft(find.byType(ArtistCard)).dx,
                left + inset,
              );
            }
            if (capped) {
              final row = find.byType(ArtistTableRow);
              expect(
                tester.getTopLeft(find.text('Aardvark')).dx,
                left + inset + 40 + 12,
                reason: 'cover 40 then the gap',
              );
              // The alphabet rail takes its strip off the right.
              expect(tester.getRect(row).width, closeTo(1200 - 28, 1));
            }
          },
        );
      }
    }
  });

  // #1821: the row whose menu is open can leave the list.
  _testWidgetsWithCleanup('desktop Liked More acts after its row is removed', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(1280, 800));
    final songs = StreamController<List<SongsTableData>>();
    addTearDown(() => unawaited(songs.close()));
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
    songs.add(<SongsTableData>[alpha, bravo]);
    final spy = _AddSpy();
    await _pumpLibraryScreen(
      tester,
      desktopRuntime: true,
      adaptiveFromViewport: true,
      overrides: [
        showLikedPageProvider.overrideWithValue(true),
        librarySyncControllerProvider.overrideWith(
          () => _FakeLibrarySyncController(const LibrarySyncState.idle()),
        ),
        likedAlbumsRecentProvider.overrideWithValue(const AsyncData([])),
        likedArtistsProvider.overrideWithValue(const AsyncData([])),
        likedSongsProvider.overrideWith((ref) => songs.stream),
        queueProvider.overrideWith(() => spy),
      ],
    );
    ProviderScope.containerOf(tester.element(find.byType(LibraryScreen)))
        .read(librarySectionProvider.notifier)
        .setSection(LibrarySection.liked);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('liked-song-menu-b')));
    await tester.pumpAndSettle();
    songs.add(<SongsTableData>[alpha]);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add to Queue'));
    await tester.pumpAndSettle();
    expect(spy.added, ['b']);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });
}

class _OfflineReachabilityController extends ServerReachabilityController {
  @override
  ServerReachabilityState build() =>
      const ServerReachabilityState(status: ServerReachabilityStatus.offline);
}

class _RecordingRouter implements GoRouter {
  final pushed = <String>[];

  @override
  Future<T?> push<T extends Object?>(String location, {Object? extra}) {
    pushed.add(location);
    return Future<T?>.value();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
