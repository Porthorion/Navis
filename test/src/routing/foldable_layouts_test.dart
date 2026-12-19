// Foldable and tablet layout fixes (issue #410, I27). The whole app is pumped
// at the sizes of the iPhone Duo (466x678 folded, 669x951 and 951x669
// unfolded) and of an iPad split view.
import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter/rendering.dart' show RenderBox, RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/presentation/library_toolbar.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/changelog/changelog_provider.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/integrations/presentation/integrations_notice_card.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/artist_card.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/entity_action_bar.dart';
import 'package:navis/src/common_widgets/liked_downloaded_filter_button.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/features/search/domain/deezer_search_boost.dart';
import 'package:navis/src/features/library/presentation/library_screen.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/search/presentation/search_screen.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/scrobble_dispatch_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/app_shell.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../helpers/reachability_fakes.dart';
import '../../helpers/test_database.dart';
import '../../helpers/test_theme.dart';

class _StaticLibrarySync extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncIfStale() async => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncNow({
    bool allowMeteredBroadOverride = false,
  }) async => const LibrarySyncState.idle();
}

class _NoopScrobble extends ScrobbleDispatchController {
  @override
  int build() => 0;
}

class _IdleDownloads extends Fake implements DownloadService {
  @override
  Stream<DownloadFolderProblem?> get folderChanges => Stream.value(null);

  @override
  Stream<DownloadFolderProblem> get folderNotices => const Stream.empty();
}

/// Covers never load, and the real manager's database is never opened.
class _NoCacheManager extends Fake implements CacheManager {
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) => StreamController<FileResponse>().stream;

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async => null;

  @override
  Future<void> dispose() async {}
}

class _StaticBindings extends DesktopShortcutBindingsNotifier {
  @override
  Map<DesktopCommandAction, DesktopShortcutBinding?> build() =>
      defaultDesktopShortcutBindings();
}

const _playing = PlaybackSnapshot(
  queueSongIds: <String>['song-1', 'song-2', 'song-3'],
  currentSongId: 'song-1',
  currentIndex: 0,
  playing: true,
  processingState: AudioProcessingState.ready,
  position: Duration(seconds: 42),
  duration: Duration(minutes: 3, seconds: 30),
  bufferedPosition: Duration(minutes: 1),
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.none,
);

typedef _Viewport = ({Size size, EdgeInsets padding});

// iPhone Duo: the folded cover with the status strip on its right edge, and
// the two unfolded orientations.
const _duoFolded = (
  size: Size(466, 678),
  padding: EdgeInsets.fromLTRB(0, 0, 84, 34),
);
const _duoPortrait = (
  size: Size(669, 951),
  padding: EdgeInsets.only(bottom: 34),
);
const _duoLandscape = (
  size: Size(951, 669),
  padding: EdgeInsets.only(bottom: 21),
);
// A 10" Android tablet landscape: window-wide Now Playing is 1280 px wide.
const _tabletLandscape = (size: Size(1280, 800), padding: EdgeInsets.zero);
// The Duo's measured home-indicator band (34) instead of the 21 above.
const _duoLandscapeBand = (
  size: Size(951, 669),
  padding: EdgeInsets.only(bottom: 34),
);
// A rail window just under the 920 px split breakpoint: Now Playing, now
// window-wide (N0), keeps the standard layout with its inline lyrics toggle.
const _railStandard = (
  size: Size(871, 669),
  padding: EdgeInsets.only(bottom: 21),
);
// Unfolded landscape with the status strip on the right (I27b): the rail was
// 270 + 84 wide. The bottom inset is the measured home indicator band.
const _duoLandscapeStrip = (
  size: Size(951, 669),
  padding: EdgeInsets.fromLTRB(0, 0, 84, 34),
);
// A left notch or strip: the rail's background still runs to the screen edge.
const _duoLandscapeNotch = (
  size: Size(951, 669),
  padding: EdgeInsets.fromLTRB(48, 0, 0, 34),
);
const _phone = (
  size: Size(393, 852),
  padding: EdgeInsets.only(top: 59, bottom: 34),
);
const _phoneLandscape = (
  size: Size(844, 390),
  padding: EdgeInsets.fromLTRB(47, 0, 47, 21),
);
// Short landscape phones (I28): iPhone SE, a notched iPhone mini/X, and the
// Duo cover rotated with the status strip on a long edge.
const _phoneSE = (size: Size(667, 375), padding: EdgeInsets.zero);
const _phoneMiniNotch = (
  size: Size(812, 375),
  padding: EdgeInsets.fromLTRB(44, 0, 44, 21),
);
const _phoneLandscapeLarge = (
  size: Size(932, 430),
  padding: EdgeInsets.fromLTRB(59, 0, 59, 21),
);
const _duoCoverLandscapeBottomStrip = (
  size: Size(678, 466),
  padding: EdgeInsets.only(bottom: 118),
);
const _duoCoverLandscapeTopStrip = (
  size: Size(678, 466),
  padding: EdgeInsets.only(top: 84, bottom: 34),
);
// A narrow portrait phone: the Now Playing transport row is 302 dp wide.
const _phoneNarrowPortrait = (
  size: Size(350, 740),
  padding: EdgeInsets.only(top: 47, bottom: 34),
);
// On the rail-fit boundary: 500 - 34 - 44 = 422 < 436 with the home indicator,
// 456 without it (the keyboard drops padding.bottom, not viewPadding.bottom).
const _phoneBoundary = (
  size: Size(700, 500),
  padding: EdgeInsets.only(bottom: 34),
);
// iPad landscape with the rail: the Now Playing pane is 944 and 1100 wide.
const _ipadLandscape = (
  size: Size(1024, 768),
  padding: EdgeInsets.only(bottom: 20),
);
const _ipadLandscapeLarge = (
  size: Size(1180, 820),
  padding: EdgeInsets.only(bottom: 20),
);
const _ipadSplitNarrow = (
  size: Size(507, 768),
  padding: EdgeInsets.only(bottom: 20),
);
const _ipadSplitWide = (
  size: Size(678, 1024),
  padding: EdgeInsets.only(bottom: 20),
);

const _artistNames = <String>[
  'Aphex Twin',
  'Beach House',
  'Bonobo',
  'Burial',
  'Caribou',
  'Four Tet',
  'Jon Hopkins',
  'Massive Attack',
  'Moonchild',
  'Nils Frahm',
  'Portishead',
  'Radiohead',
  'Sade',
  'Thom Yorke',
  'Tycho',
  'Zero 7',
];

Album _album(int i) => Album(
  id: 'album-$i',
  name: 'Moon Album $i',
  artist: _artistNames[i % _artistNames.length],
  artistId: 'artist-${i % _artistNames.length}',
  songCount: 12,
  year: 2000 + i,
  coverArt: 'cover-$i',
);

Future<NavisDatabase> _seed() async {
  final db = createTestDatabase();
  for (var a = 0; a < _artistNames.length; a++) {
    await db
        .into(db.artistsTable)
        .insert(
          ArtistsTableCompanion.insert(
            id: 'artist-$a',
            name: _artistNames[a],
            albumCount: const Value(3),
            starred: a < 10
                ? Value(DateTime(2026, 3, 1 + a))
                : const Value.absent(),
          ),
        );
  }
  for (var i = 0; i < 40; i++) {
    final album = _album(i);
    await db
        .into(db.albumsTable)
        .insert(
          AlbumsTableCompanion.insert(
            id: album.id,
            name: album.name,
            artistId: Value(album.artistId),
            artistName: Value(album.artist),
            year: Value(album.year),
            starred: i < 10
                ? Value(DateTime(2026, 1, 1 + i))
                : const Value.absent(),
            songCount: const Value(12),
            coverArt: Value(album.coverArt),
            songsHydrated: const Value(true),
          ),
        );
  }
  for (var s = 1; s <= 12; s++) {
    await db
        .into(db.songsTable)
        .insert(
          SongsTableCompanion.insert(
            id: 'song-$s',
            title: s == 1 ? 'Opening Track' : 'Moon Track $s',
            albumId: const Value('album-1'),
            artistId: const Value('artist-1'),
            artistName: const Value('Beach House'),
            albumName: const Value('Moon Album 1'),
            starred: Value(DateTime(2026, 2, s)),
            track: Value(s),
            duration: const Value(210),
            coverArt: const Value('cover-1'),
          ),
        );
  }
  for (var p = 0; p < 30; p++) {
    await db
        .into(db.playlistsTable)
        .insert(
          PlaylistsTableCompanion.insert(
            id: 'pl-$p',
            name: 'Playlist number $p',
            songCount: Value(8 + p),
          ),
        );
  }
  // Pre-1.6 look: these fixtures predate the Cover First + Artwork defaults (TI1-a).
  await db.appSettingsDao.updateNowPlayingLayout('classic');
  await db.appSettingsDao.updateNowPlayingBackground('tinted');
  // Marker set: the one-time mover would otherwise undo the pin on first read.
  await db.cacheSystemStateDao.markVersion(
    1006,
    id: CacheSystemStateDao.npDefaultsId,
  );
  return db;
}

List<Override> _overrides(
  NavisDatabase db,
  PlaybackSnapshot? playback, {
  bool desktopRuntime = false,
  List<InternetRadioStation> radioStations = const <InternetRadioStation>[],
}) => <Override>[
  navisDatabaseProvider.overrideWithValue(db),
  // Home's Radio shelf reads these; a failing fetch would leave a retry timer.
  radioStationsProvider.overrideWith((ref) async => radioStations),
  downloadServiceProvider.overrideWith((ref) => _IdleDownloads()),
  coverArtCacheManagerProvider.overrideWithValue(_NoCacheManager()),
  onboardingVersionProvider.overrideWithValue(
    const AsyncData(currentOnboardingVersion),
  ),
  changelogToShowProvider.overrideWith((ref) async => null),
  integrationsNoticeVisibleProvider.overrideWithValue(false),
  initialSyncRequiredProvider.overrideWithValue(const AsyncData(false)),
  desktopPresentationRuntimeProvider.overrideWithValue(desktopRuntime),
  networkTypeProvider.overrideWithValue(NetworkType.wifi),
  desktopShortcutBindingsProvider.overrideWith(_StaticBindings.new),
  serverConfigStateProvider.overrideWithValue(
    const AsyncData(
      ServerConfigModel(
        url: 'https://example.com',
        username: 'alice',
        password: 'secret',
        apiVersion: '1.16.1',
      ),
    ),
  ),
  serverReachabilityControllerProvider.overrideWith(
    () => StaticReachabilityController(
      const ServerReachabilityState(status: ServerReachabilityStatus.online),
    ),
  ),
  librarySyncControllerProvider.overrideWith(_StaticLibrarySync.new),
  homeRecentlyPlayedProvider.overrideWithValue(
    const AsyncData(<SongsTableData>[]),
  ),
  homeRecentlyAddedProvider.overrideWithValue(
    AsyncData(<Album>[for (var i = 0; i < 10; i++) _album(i)]),
  ),
  homeFrequentAlbumsProvider.overrideWithValue(
    AsyncData(<Album>[for (var i = 10; i < 20; i++) _album(i)]),
  ),
  homeRandomAlbumsProvider.overrideWithValue(
    AsyncData(<Album>[for (var i = 20; i < 30; i++) _album(i)]),
  ),
  listenBrainzDiscoverStreamProvider.overrideWithValue(
    const AsyncData(<ListenBrainzDiscoverPlaylist>[]),
  ),
  artistInfoProvider.overrideWith((ref, artistId) async => null),
  scrobbleDispatchControllerProvider.overrideWith(_NoopScrobble.new),
  playbackSnapshotProvider.overrideWith(
    (ref) => playback == null
        ? Stream<PlaybackSnapshot>.value(const PlaybackSnapshot.idle())
        : Stream.value(playback),
  ),
  lyricsProvider.overrideWith(
    (ref, songId) async => const LyricsResolution(
      lyrics: LyricsList(),
      source: LyricsSource.serverPlain,
      instrumental: false,
    ),
  ),
  showPlaylistsPageProvider.overrideWithValue(true),
  showArtistsPageProvider.overrideWithValue(true),
  showRadioPageProvider.overrideWithValue(true),
];

void _setView(WidgetTester tester, _Viewport viewport) {
  const ratio = 3.0;
  tester.view.devicePixelRatio = ratio;
  tester.view.physicalSize = viewport.size * ratio;
  final pad = viewport.padding;
  final padding = FakeViewPadding(
    left: pad.left * ratio,
    top: pad.top * ratio,
    right: pad.right * ratio,
    bottom: pad.bottom * ratio,
  );
  tester.view.padding = padding;
  tester.view.viewPadding = padding;
}

Future<void> _settle(WidgetTester tester, [int frames = 12]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Pumps the whole app at [viewport]; a null [playback] leaves the player idle.
Future<ProviderContainer> _pumpApp(
  WidgetTester tester,
  _Viewport viewport, {
  PlaybackSnapshot? playback = _playing,
  double textScale = 1,
  bool desktopRuntime = false,
  List<InternetRadioStation> radioStations = const <InternetRadioStation>[],
  List<Override> extraOverrides = const <Override>[],
}) async {
  _setView(tester, viewport);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  final db = (await tester.runAsync(_seed))!;
  final container = ProviderContainer(
    overrides: <Override>[
      ..._overrides(
        db,
        playback,
        desktopRuntime: desktopRuntime,
        radioStations: radioStations,
      ),
      ...extraOverrides,
    ],
  );
  addTearDown(() async {
    container.dispose();
    await db.close();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: testNavisApp),
  );
  await _settle(tester, 20);
  // The first frame is the sign-in route; its redirect needs a navigation.
  await _go(tester, AppRoutes.home);
  return container;
}

Future<void> _go(WidgetTester tester, String location) async {
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(location);
  await _settle(tester, 15);
}

Future<void> _resize(WidgetTester tester, _Viewport viewport) async {
  _setView(tester, viewport);
  await tester.pump();
  await _settle(tester, 20);
}

/// The vertical scrollable with the longest extent: the page's own list.
ScrollableState _pageScrollable(WidgetTester tester) {
  ScrollableState? best;
  for (final state in tester.stateList<ScrollableState>(
    find.byType(Scrollable),
  )) {
    if (state.position.axis != Axis.vertical) {
      continue;
    }
    if (best == null ||
        state.position.maxScrollExtent > best.position.maxScrollExtent) {
      best = state;
    }
  }
  return best!;
}

/// The mini player strip: the outermost ink well above its play/pause button.
Finder _miniPlayerStrip() => find
    .ancestor(
      of: find.byIcon(Icons.pause_rounded),
      matching: find.byType(InkWell),
    )
    .last;

Future<void> _openNowPlaying(
  WidgetTester tester,
  ProviderContainer container,
) async {
  container.read(playerOverlayStackProvider.notifier).expand();
  await _settle(tester, 20);
}

/// The transport and the four actions are on screen, above the system inset.
///
/// [allActions] false (the compact-wide landscape shell, which N2a leaves
/// alone) checks Pause and the Queue action only.
void _expectNowPlayingControlsFit(
  WidgetTester tester,
  _Viewport viewport, {
  bool allActions = true,
}) {
  final bottom = viewport.size.height - viewport.padding.bottom;
  final window = Rect.fromLTRB(
    0,
    0,
    viewport.size.width - viewport.padding.right,
    bottom,
  );
  final pause = find.byIcon(Icons.pause);
  expect(pause, findsWidgets, reason: 'Pause icon');
  expect(
    <Rect>[
      for (var i = 0; i < pause.evaluate().length; i++)
        tester.getRect(pause.at(i)),
    ].any(
      (r) =>
          r.bottom <= bottom &&
          r.top >= 0 &&
          r.right <= viewport.size.width - viewport.padding.right,
    ),
    isTrue,
    reason: 'Pause is on screen',
  );
  // N2a: each action by key, never "any queue icon" (the split layout used to
  // hide a second queue cell off screen and mask a cut-off row).
  for (final key in <String>[
    'nowPlayingQueueAction',
    if (allActions) ...<String>[
      'nowPlayingLikeAction',
      'nowPlayingLyricsAction',
      'nowPlayingSettingsAction',
    ],
  ]) {
    final finder = find.byKey(ValueKey<String>(key));
    expect(finder, findsOneWidget, reason: key);
    final rect = tester.getRect(finder);
    expect(
      // Rect.contains is half-open: the action row now ends exactly on the
      // window's bottom edge (the safe area), so allow that edge.
      window.inflate(0.5).contains(rect.topLeft) &&
          window.inflate(0.5).contains(rect.bottomRight),
      isTrue,
      reason: '$key $rect is inside $window',
    );
    expect(finder.hitTestable(), findsOneWidget, reason: '$key hit-testable');
  }
}

/// A widget test that tears the app down inside the test, so the timers of
/// the shell are gone before the framework checks for pending ones.
/// The key of the first card of type [card] the page list shows (possibly cut
/// off at the top).
Key? _firstVisibleCard(WidgetTester tester, Type card) {
  final viewport = _pageViewportRect(tester);
  final cards =
      find
          .byType(card)
          .evaluate()
          .map((e) => (e.widget.key, tester.getRect(find.byWidget(e.widget))))
          .where((c) => c.$2.bottom > viewport.top + 1)
          .toList()
        ..sort((a, b) {
          final byTop = a.$2.top.compareTo(b.$2.top);
          return byTop != 0 ? byTop : a.$2.left.compareTo(b.$2.left);
        });
  return cards.first.$1;
}

Rect _pageViewportRect(WidgetTester tester) => tester.getRect(
  find.byElementPredicate((e) => e == _pageScrollable(tester).context),
);

/// The card [key] of type [card] sits in the first row the page list shows:
/// its row starts at the top edge, or is cut off by it when nothing moved.
/// With [atTop], it sits [top] below the edge (a letter header's padding).
void _expectInFirstRow(
  WidgetTester tester,
  Type card,
  Key? key, {
  required String reason,
  bool atTop = false,
  double top = 0,
}) {
  final finder = find.byWidgetPredicate(
    (w) => w.runtimeType == card && w.key == key,
  );
  expect(finder, findsOneWidget, reason: reason);
  final rect = tester.getRect(finder);
  final viewport = _pageViewportRect(tester);
  expect(rect.bottom, greaterThan(viewport.top + 1), reason: reason);
  expect(rect.top, lessThan(viewport.top + rect.height), reason: reason);
  if (atTop) {
    expect(rect.top - viewport.top, closeTo(top, 1), reason: reason);
  }
}

void _testApp(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    }
  });
}

final _topResults = <SearchTopResult>[
  const TopSongResult(
    Song(
      id: 'song-1',
      title: 'Lovely',
      artist: 'Bill Withers',
      album: 'Menagerie',
      duration: 235,
    ),
  ),
  const TopAlbumResult(
    Album(
      id: 'album-1',
      name: 'Moon Album 1',
      artist: 'Beach House',
      year: 2001,
    ),
  ),
  const TopArtistResult(
    Artist(id: 'artist-1', name: 'Beach House', albumCount: 3),
  ),
];

List<Override> _searchOverrides() => <Override>[
  debouncedSearchProvider.overrideWith(
    (ref) => Stream.value(
      SearchResultsState(
        result: SearchResult3(
          songs: <Song>[
            for (var i = 0; i < 4; i++)
              Song(
                id: 'song-${i + 1}',
                title: 'Lovely Moon $i',
                artist: 'Beach House',
                album: 'Moon Album 1',
                duration: 200,
              ),
          ],
        ),
        isWaitingForApi: false,
        isLocalOnly: false,
        remoteSearchFailed: false,
        topResults: _topResults,
      ),
    ),
  ),
];

/// Lines a paragraph is laid out on: the distinct tops of its selection boxes.
int _lineCount(RenderParagraph paragraph) => paragraph
    .getBoxesForSelection(
      TextSelection(
        baseOffset: 0,
        extentOffset: paragraph.text.toPlainText().length,
      ),
    )
    .map((box) => box.top.round())
    .toSet()
    .length;

void main() {
  group('A1 artist letter tracking', () {
    _testApp('scrolling the artist grid moves the active letter', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _duoPortrait);
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateArtistViewMode('grid');
      await _go(tester, AppRoutes.librarySection('artists'));
      await _settle(tester);

      String? activeLetter() {
        final finder = find.byKey(const Key('artistRailActiveLetter'));
        return finder.evaluate().isEmpty
            ? null
            : tester.widget<Text>(finder).data;
      }

      expect(activeLetter(), 'A');
      // Drag in steps: the tracker reads the previous frame's layout.
      for (var i = 0; i < 4; i++) {
        await tester.dragFrom(const Offset(300, 600), const Offset(0, -350));
        await _settle(tester, 2);
      }

      expect(tester.takeException(), isNull);
      expect(activeLetter(), isNot('A'));
    });

    _testApp('the rail names the letter of the top card, also after a resize', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _duoFolded);
      final db = container.read(navisDatabaseProvider);
      // Enough artists per letter for 3 -> 5 columns to move the content by
      // more than a letter.
      await db.appSettingsDao.updateArtistViewMode('grid');
      await db.batch((batch) {
        batch.insertAll(db.artistsTable, <ArtistsTableCompanion>[
          for (final letter in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split(''))
            for (var n = 0; n < 10; n++)
              ArtistsTableCompanion.insert(
                id: 'extra-$letter-$n',
                name: '$letter band $n',
                albumCount: const Value(1),
              ),
        ]);
      });
      await _go(tester, AppRoutes.librarySection('artists'));
      await _settle(tester);

      String? activeLetter() {
        final finder = find.byKey(const Key('artistRailActiveLetter'));
        return finder.evaluate().isEmpty
            ? null
            : tester.widget<Text>(finder).data;
      }

      // What the rail should show: the last section whose header box starts
      // within 48 dp of the grid's top, read from the rendered headers (a
      // section header is a one-character Text in a Padding).
      String expectedLetter() {
        final grid = find.byElementPredicate(
          (e) => e == _pageScrollable(tester).context,
        );
        final gridTop = tester.getRect(grid).top;
        final headers =
            find
                .descendant(
                  of: grid,
                  matching: find.byWidgetPredicate(
                    (w) =>
                        w is Text && RegExp(r'^[A-Z#]$').hasMatch(w.data ?? ''),
                    skipOffstage: false,
                  ),
                  skipOffstage: false,
                )
                .evaluate()
                .map(
                  (e) => (
                    (e.widget as Text).data!,
                    ((e.renderObject!.parent! as RenderBox)
                            .localToGlobal(Offset.zero)
                            .dy -
                        gridTop),
                  ),
                )
                .where((h) => h.$2 <= 48)
                .map((h) => h.$1)
                .toList()
              ..sort();
        return headers.last;
      }

      // Small steps, so the rail is checked at many section boundaries.
      for (var i = 0; i < 14; i++) {
        await tester.dragFrom(const Offset(200, 500), const Offset(0, -130));
        await _settle(tester, 2);
        expect(activeLetter(), expectedLetter(), reason: 'folded, step $i');
      }
      expect(activeLetter(), isNot('A'));

      await _resize(tester, _duoLandscapeStrip);
      expect(tester.takeException(), isNull);
      expect(activeLetter(), expectedLetter(), reason: 'after the resize');
    });
  });

  group('A1 rail jump', () {
    _testApp('tapping a letter on the rail still scrolls the grid there', (
      tester,
    ) async {
      // The alphabet rail runs under a Floating tablet card until the tablet
      // page branches are padded (S2c phase 3): pin the strip it was written
      // for (Docked is no longer stored, so in memory; Artists default grid).
      await _pumpApp(
        tester,
        _duoPortrait,
        extraOverrides: [
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                miniPlayerStyle: 'docked',
              ),
            ),
          ),
        ],
      );
      await _go(tester, AppRoutes.librarySection('artists'));
      await _settle(tester);

      final rail = tester.getRect(find.byKey(const Key('artistAlphabetRail')));
      await tester.tapAt(Offset(rail.center.dx, rail.bottom - 4));
      await _settle(tester, 4);

      expect(tester.takeException(), isNull);
      expect(_pageScrollable(tester).position.pixels, greaterThan(500));
    });
  });

  group('I33 grids keep their first visible item across a fold', () {
    for (final (name, section, card) in <(String, String, Type)>[
      ('albums', 'albums', AlbumCard),
      ('artists', 'artists', ArtistCard),
    ]) {
      _testApp('$name grid keeps its first visible $name across a fold', (
        tester,
      ) async {
        final container = await _pumpApp(tester, _duoFolded);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode('grid');
        await _go(tester, AppRoutes.librarySection(section));
        final position = _pageScrollable(tester).position;
        expect(position.maxScrollExtent, greaterThan(600), reason: name);
        position.jumpTo(position.maxScrollExtent * 0.6);
        await _settle(tester, 4);
        final before = _firstVisibleCard(tester, card);
        expect(before, isNotNull);
        // Where it sits now: an artist right under a letter header keeps that
        // distance, a card cut off by the top edge moves to it.
        final rawTop =
            tester
                .getTopLeft(
                  find.byWidgetPredicate(
                    (w) => w.runtimeType == card && w.key == before,
                  ),
                )
                .dy -
            _pageViewportRect(tester).top;
        final topBefore = rawTop < 0 ? 0.0 : rawTop;

        await _resize(tester, _duoPortrait);
        expect(tester.takeException(), isNull);
        _expectInFirstRow(
          tester,
          card,
          before,
          reason: '$name, unfolded',
          atTop: true,
          top: topBefore,
        );

        await _resize(tester, _duoFolded);
        _expectInFirstRow(
          tester,
          card,
          before,
          reason: '$name, folded again',
          atTop: true,
          top: topBefore,
        );
      });
    }
  });

  group('I33 grids at the top stay at the top across a fold', () {
    for (final (name, section) in <(String, String)>[
      ('albums', 'albums'),
      ('artists', 'artists'),
    ]) {
      _testApp('$name grid at the top keeps its header visible', (
        tester,
      ) async {
        final container = await _pumpApp(tester, _duoFolded);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode('grid');
        await _go(tester, AppRoutes.librarySection(section));
        expect(_pageScrollable(tester).position.pixels, 0);

        await _resize(tester, _duoPortrait);
        expect(tester.takeException(), isNull);
        expect(_pageScrollable(tester).position.pixels, 0, reason: 'unfolded');

        await _resize(tester, _duoFolded);
        expect(_pageScrollable(tester).position.pixels, 0, reason: 'folded');
      });
    }
  });

  group('A2 scroll offset survives a layout class change', () {
    // Each keyed scroll view of the Library: a fold rebuilds its subtree. The
    // albums and artists grids keep their first visible item instead (I33).
    for (final (name, section, mode) in <(String, String, String)>[
      ('liked', 'liked', 'grid'),
      ('playlists', 'playlists', 'grid'),
    ]) {
      _testApp('library $name keeps its offset across a fold', (tester) async {
        final container = await _pumpApp(tester, _duoFolded);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode(mode);
        await _go(tester, AppRoutes.librarySection(section));
        final position = _pageScrollable(tester).position;
        expect(position.maxScrollExtent, greaterThan(300), reason: name);
        position.jumpTo(250);
        await _settle(tester, 4);

        await _resize(tester, _duoPortrait);
        expect(tester.takeException(), isNull);
        expect(_pageScrollable(tester).position.pixels, closeTo(250, 1));

        await _resize(tester, _duoFolded);
        expect(_pageScrollable(tester).position.pixels, closeTo(250, 1));
      });
    }

    // Jumps into the middle of the list: near its end a taller pane
    // legitimately shows earlier artists, and a PageStorageKey restored the
    // wrong artist after a jump (Jon Hopkins became Massive Attack).
    for (final jump in <double>[0.3, 0.5]) {
      _testApp(
        'library artists list keeps its artist after a rail jump $jump',
        (tester) async {
          final container = await _pumpApp(tester, _duoFolded);
          await container
              .read(navisDatabaseProvider)
              .appSettingsDao
              .updateArtistViewMode('list');
          await _go(tester, AppRoutes.librarySection('artists'));

          // Jump with the alphabet rail, then drag a little.
          final rail = tester.getRect(
            find.byKey(const Key('artistAlphabetRail')),
          );
          await tester.tapAt(
            Offset(rail.center.dx, rail.top + rail.height * jump),
          );
          await _settle(tester, 4);
          await tester.dragFrom(const Offset(200, 380), const Offset(0, -130));
          await _settle(tester, 4);

          String firstVisibleArtist() {
            final cards = find
                .byType(ArtistCard)
                .evaluate()
                .map((e) => e.widget)
                .cast<ArtistCard>();
            // The rail spans the list's height, 8 dp inside it.
            final listTop =
                tester
                    .getRect(find.byKey(const Key('artistAlphabetRail')))
                    .top -
                8;
            final onScreen = cards.where(
              (c) => tester.getRect(find.byWidget(c)).top >= listTop - 1,
            );
            return onScreen
                .reduce(
                  (a, b) =>
                      tester.getRect(find.byWidget(a)).top <=
                          tester.getRect(find.byWidget(b)).top
                      ? a
                      : b,
                )
                .artist
                .name;
          }

          final before = firstVisibleArtist();
          expect(before, isNot('Aphex Twin'));
          await _resize(tester, _duoPortrait);
          expect(tester.takeException(), isNull);
          expect(firstVisibleArtist(), before);

          await _resize(tester, _duoFolded);
          expect(firstVisibleArtist(), before);
        },
      );
    }
  });

  group('A3/B2 Now Playing fits its pane', () {
    for (final (name, viewport) in <(String, _Viewport)>[
      ('unfolded portrait 669x951', _duoPortrait),
      ('unfolded landscape 951x669 with the rail', _duoLandscape),
    ]) {
      _testApp('transport and actions are on screen: $name', (tester) async {
        final container = await _pumpApp(tester, viewport);
        await _openNowPlaying(tester, container);

        expect(tester.takeException(), isNull);
        _expectNowPlayingControlsFit(tester, viewport);
      });
    }

    _testApp('text scale 1.3 keeps the controls on screen', (tester) async {
      final container = await _pumpApp(tester, _duoLandscape, textScale: 1.3);
      await _openNowPlaying(tester, container);

      expect(tester.takeException(), isNull);
      _expectNowPlayingControlsFit(tester, _duoLandscape);
    });

    // N2a: Classic never scrolls; at extreme text it shrinks to fit.
    for (final (name, viewport, scale) in <(String, _Viewport, double)>[
      ('Duo landscape with a 34 px band', _duoLandscapeBand, 1),
      ('Duo landscape', _duoLandscape, 2),
      ('1280x800 rail window', _tabletLandscape, 1),
      ('1280x800 rail window', _tabletLandscape, 1.3),
      ('1280x800 rail window', _tabletLandscape, 2),
    ]) {
      _testApp('text scale $scale keeps the controls on screen: $name', (
        tester,
      ) async {
        final container = await _pumpApp(tester, viewport, textScale: scale);
        await _openNowPlaying(tester, container);

        expect(tester.takeException(), isNull);
        _expectNowPlayingControlsFit(tester, viewport);
      });
    }

    for (final (name, viewport) in <(String, _Viewport)>[
      ('phone 393x852', _phone),
      ('iPad split view 507 pt', _ipadSplitNarrow),
      ('iPad split view 678 pt', _ipadSplitWide),
      ('Duo folded 466x678', _duoFolded),
      ('iPad landscape 1024x768', _ipadLandscape),
    ]) {
      _testApp('controls stay on screen: $name', (tester) async {
        final container = await _pumpApp(tester, viewport);
        await _openNowPlaying(tester, container);

        expect(tester.takeException(), isNull);
        _expectNowPlayingControlsFit(tester, viewport);
      });
    }

    _testApp('iPad landscape 1180x820: the transport and actions are on '
        'screen', (tester) async {
      final container = await _pumpApp(tester, _ipadLandscapeLarge);
      await _openNowPlaying(tester, container);

      expect(tester.takeException(), isNull);
      final screen = Offset.zero & _ipadLandscapeLarge.size;
      final pause = find.byIcon(Icons.pause);
      expect(pause, findsOneWidget);
      expect(screen.contains(tester.getCenter(pause)), isTrue);
      expect(pause.hitTestable(), findsOneWidget);
      // N2a removed the touch split, so its info-grid queue cell is gone: the
      // action row holds the only queue control.
      _expectNowPlayingControlsFit(tester, _ipadLandscapeLarge);
      expect(
        find.byIcon(Icons.queue_music_outlined).hitTestable(),
        findsOneWidget,
      );
    });

    _testApp('compact wide landscape phone still shows its transport', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _phoneLandscape);
      await _openNowPlaying(tester, container);

      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.pause), findsOneWidget);
    });
  });

  group('A4 right system strip on the Duo cover', () {
    const stripLeft = 466.0 - 84;

    _testApp('artist alphabet rail stays left of the strip', (tester) async {
      await _pumpApp(tester, _duoFolded);
      await _go(tester, AppRoutes.librarySection('artists'));

      final rail = tester.getRect(find.byKey(const Key('artistAlphabetRail')));
      expect(rail.right, lessThanOrEqualTo(stripLeft));
    });

    _testApp('artist alphabet rail in grid mode stays left of the strip', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _duoFolded);
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateArtistViewMode('grid');
      await _go(tester, AppRoutes.librarySection('artists'));

      final rail = tester.getRect(find.byKey(const Key('artistAlphabetRail')));
      expect(rail.right, lessThanOrEqualTo(stripLeft));
    });

    _testApp('mini player buttons stay left of the strip', (tester) async {
      await _pumpApp(tester, _duoFolded);

      final like = tester.getRect(find.byIcon(Icons.favorite_border));
      expect(like.right, lessThanOrEqualTo(stripLeft));
      // The floating card keeps its 12 px margin clear of the strip too.
      expect(tester.getRect(_miniPlayerStrip()).right, stripLeft - 12);
    });

    _testApp('Playlists plus stays left of the strip', (tester) async {
      await _pumpApp(tester, _duoFolded);
      await _go(tester, AppRoutes.librarySection('playlists'));

      final plus = tester.getRect(
        find.byKey(const ValueKey<String>('libraryPlaylistsAdd')),
      );
      expect(plus.right, lessThanOrEqualTo(stripLeft));
    });

    _testApp('Radio button stays left of the strip', (tester) async {
      // With no stations the empty state carries the Add Station button, so
      // the toolbar's plus only exists beside a list.
      await _pumpApp(
        tester,
        _duoFolded,
        radioStations: <InternetRadioStation>[
          InternetRadioStation(
            id: 'st-0',
            name: 'Late Night Station',
            streamUrl: 'https://radio.example.com/0',
          ),
        ],
      );
      await _go(tester, AppRoutes.librarySection('radio'));

      final fab = tester.getRect(find.byKey(const ValueKey('radioAddFab')));
      expect(fab.right, lessThanOrEqualTo(stripLeft));
    });

    _testApp('compact wide landscape phone keeps its single inset', (
      tester,
    ) async {
      await _pumpApp(tester, _phoneLandscape);
      await _go(tester, AppRoutes.librarySection('artists'));
      await _go(tester, AppRoutes.librarySection('playlists'));

      // The shell already pads this layout by the system inset; the toolbar
      // and rail must not add it a second time.
      final plus = tester.getRect(
        find.byKey(const ValueKey<String>('libraryPlaylistsAdd')),
      );
      // The toolbar pads its trailing edge by the page inset less the icon button's own 12.
      expect(plus.right, 844 - 47 - 12);
    });

    _testApp('phone without a right inset: the plus sits on the page edge', (
      tester,
    ) async {
      await _pumpApp(tester, _phone);
      await _go(tester, AppRoutes.librarySection('playlists'));

      final plus = tester.getRect(
        find.byKey(const ValueKey<String>('libraryPlaylistsAdd')),
      );
      // 393 dp is narrow, so the list rows' 16 inset applies: the toolbar pads
      // its trailing edge by 16 less the icon button's own 12.
      expect(plus.right, 393 - 4);
    });
  });

  group('I27b', () {
    const stripLeft = 466.0 - 84;
    const paneRight = 951.0 - 84;

    /// The right edge of the furthest widget a finder matches.
    double maxRight(WidgetTester tester, Finder finder) {
      // Hit-testable: a TabBarView also lays out its neighbouring pages.
      final visible = finder.hitTestable();
      expect(visible, findsWidgets);
      return visible
          .evaluate()
          .map((e) => tester.getRect(find.byElementPredicate((x) => x == e)))
          .map((r) => r.right)
          .reduce((a, b) => a > b ? a : b);
    }

    void expectLeftOfStrip(WidgetTester tester, Finder finder, String name) {
      expect(
        maxRight(tester, finder),
        lessThanOrEqualTo(stripLeft),
        reason: name,
      );
    }

    final radioStations = <InternetRadioStation>[
      for (var i = 0; i < 4; i++)
        InternetRadioStation(
          id: 'st-$i',
          name: 'Late Night Station $i',
          streamUrl: 'https://radio.example.com/$i',
        ),
    ];

    // D1: the shell owns the horizontal safe area, so no page has to. Each
    // case measures a widget that ran under the strip before the fix: album
    // cards, the Liked strip, artist heart buttons and rows, playlist rows.
    for (final (name, section, mode) in <(String, String, String)>[
      ('albums', 'albums', 'grid'),
      ('liked', 'liked', 'grid'),
      ('artists grid', 'artists', 'grid'),
      ('artists list', 'artists', 'list'),
      ('playlists', 'playlists', 'grid'),
    ]) {
      _testApp('D1 library $name clears the strip on the Duo cover', (
        tester,
      ) async {
        final container = await _pumpApp(tester, _duoFolded);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode(mode);
        await _go(tester, AppRoutes.librarySection(section));

        expect(tester.takeException(), isNull);
        final content = switch (name) {
          'albums' => find.byType(AlbumCard),
          // Liked leads with a strip of albums that scrolls sideways.
          'liked' => find.byWidgetPredicate(
            (w) => w is ListView && w.scrollDirection == Axis.horizontal,
          ),
          'artists grid' => find.byType(IconButton),
          'artists list' => find.byType(ListTile),
          _ => find.byType(ListTile),
        };
        expectLeftOfStrip(tester, content, name);
        if (section == 'albums') {
          // The sort lives in the toolbar's funnel on touch layouts.
          expectLeftOfStrip(
            tester,
            find.byType(LikedDownloadedFilterButton),
            'albums funnel',
          );
        }
      });
    }

    _testApp('D1 radio clears the strip on the Duo cover', (tester) async {
      await _pumpApp(tester, _duoFolded, radioStations: radioStations);
      await _go(tester, AppRoutes.librarySection('radio'));

      expect(tester.takeException(), isNull);
      // The filter field opens from the toolbar's search icon.
      expectLeftOfStrip(
        tester,
        find.descendant(
          of: find.byType(LibraryToolbar),
          matching: find.byIcon(Icons.search),
        ),
        'search icon',
      );
      expectLeftOfStrip(
        tester,
        find.byKey(const ValueKey<String>('radioAddFab')),
        'add station plus',
      );
      expectLeftOfStrip(
        tester,
        find.byKey(const ValueKey<String>('radioStation-st-0')),
        'station card',
      );
      expectLeftOfStrip(
        tester,
        find.byIcon(Icons.play_arrow_rounded),
        'station play button',
      );
    });

    _testApp('D1 search clears the strip on the Duo cover', (tester) async {
      final container = await _pumpApp(
        tester,
        _duoFolded,
        extraOverrides: _searchOverrides(),
      );
      await _go(tester, AppRoutes.search);
      container.read(searchQueryProvider.notifier).submit('love');
      await _settle(tester, 15);

      expect(tester.takeException(), isNull);
      expectLeftOfStrip(
        tester,
        find.byKey(const ValueKey<String>('search-top-result-0')),
        'top result',
      );
      expectLeftOfStrip(tester, find.byType(ChoiceChip), 'filter chips');
      expectLeftOfStrip(tester, find.byType(TextField), 'search field');
    });

    for (final (name, route) in <(String, String)>[
      ('home', AppRoutes.home),
      ('settings', AppRoutes.settings),
    ]) {
      _testApp('D1 $name still clears the strip (regression guard)', (
        tester,
      ) async {
        await _pumpApp(tester, _duoFolded);
        await _go(tester, route);

        expect(tester.takeException(), isNull);
        final texts = find.byType(Text);
        expectLeftOfStrip(tester, texts, name);
      });
    }

    _testApp('D1 library albums stay left of the strip in the rail pane', (
      tester,
    ) async {
      await _pumpApp(tester, _duoLandscapeStrip);
      await _go(tester, AppRoutes.librarySection('albums'));

      expect(tester.takeException(), isNull);
      expect(
        maxRight(tester, find.byType(AlbumCard)),
        lessThanOrEqualTo(paneRight),
      );
      expect(
        maxRight(tester, find.byType(LikedDownloadedFilterButton)),
        lessThanOrEqualTo(paneRight),
      );
    });

    // D2: the rail no longer takes the right strip as its own left padding.
    _testApp('D2 rail is 220 wide beside a right strip', (tester) async {
      await _pumpApp(tester, _duoLandscapeStrip);

      final railColor = Theme.of(tester.element(find.byType(Scaffold).first))
          .colorScheme
          .surfaceContainerLow;
      final rail = tester.getRect(
        find
            .ancestor(
              of: find.text('Home').first,
              matching: find.byWidgetPredicate(
                (w) => w is Material && w.color == railColor,
              ),
            )
            .first,
      );
      expect(rail.left, 0);
      expect(rail.width, 80);
    });

    // D3: a collapsed Now Playing overlay paints nothing into the window.
    // N0: it is a window-level layer now, so its clip is the whole window and
    // the collapsed page sits fully below it (it used to clip to the pane).
    _testApp('D3 collapsed Now Playing does not paint into the bottom inset', (
      tester,
    ) async {
      await _pumpApp(tester, _duoLandscapeStrip);

      final clip = find.ancestor(
        of: find.byType(NowPlayingScreen),
        matching: find.byType(ClipRect),
      );
      final bottoms = clip
          .evaluate()
          .map((e) => tester.getRect(find.byElementPredicate((x) => x == e)))
          .map((r) => r.bottom);
      expect(bottoms, contains(669));
      expect(tester.getRect(find.byType(NowPlayingScreen)).top, 669);
    });
  });

  group('I27b review fixes', () {
    const stripLeft = 466.0 - 84;
    // The page's side margin (the albums grid uses 12).
    const gutter = 12.0;

    Rect railBox(WidgetTester tester) {
      final railColor = Theme.of(tester.element(find.byType(Scaffold).first))
          .colorScheme
          .surfaceContainerLow;
      return tester.getRect(
        find
            .ancestor(
              of: find.text('Home').first,
              matching: find.byWidgetPredicate(
                (w) => w is Material && w.color == railColor,
              ),
            )
            .first,
      );
    }

    _testApp('rail background reaches a left notch and its content clears it', (
      tester,
    ) async {
      await _pumpApp(tester, _duoLandscapeNotch);

      expect(tester.takeException(), isNull);
      expect(railBox(tester).left, 0);
      expect(
        tester.getRect(find.text('Home').first).left,
        greaterThanOrEqualTo(48),
      );
    });

    _testApp('a right strip does not widen the rail, and the pane clears it', (
      tester,
    ) async {
      await _pumpApp(tester, _duoLandscapeStrip);
      await _go(tester, AppRoutes.librarySection('albums'));

      final rail = railBox(tester);
      expect(rail.left, 0);
      expect(rail.width, 80);
      expect(
        tester.getRect(find.byType(TabBarView)).right,
        lessThanOrEqualTo(951 - 84),
      );
    });

    // Folding to the cover mounts the pill, unfolding the bar: neither may
    // flash over an open player for the first frame.
    _testApp('mounting the sheet already open hides the bar on frame one', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _duoLandscape);
      await _openNowPlaying(tester, container);
      // Unfold to portrait: exactly one frame builds the bottom-bar shell.
      _setView(tester, _duoPortrait);
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.byType(NavigationBar)).top,
        greaterThanOrEqualTo(951),
        reason: 'the bar must not flash over the open player',
      );
    });

    _testApp('mounting the sheet already open hides the pill on frame one', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _duoLandscape);
      await _openNowPlaying(tester, container);
      // Fold: exactly one frame builds the side-strip shell.
      _setView(tester, _duoFolded);
      await tester.pump();

      expect(tester.takeException(), isNull);
      final tile = find.byKey(const ValueKey<String>('compactRailNavTile-0'));
      expect(tile.hitTestable(), findsNothing);
      expect(
        tester
            .widget<Opacity>(
              find.ancestor(of: tile, matching: find.byType(Opacity)).first,
            )
            .opacity,
        0,
        reason: 'the pill must not flash over the open player',
      );
    });

    for (final mode in <String>['grid', 'list']) {
      _testApp('alphabet rail keeps a gap before the strip: artists $mode', (
        tester,
      ) async {
        final container = await _pumpApp(tester, _duoFolded);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode(mode);
        await _go(tester, AppRoutes.librarySection('artists'));

        final rail = tester.getRect(
          find.byKey(const Key('artistAlphabetRail')),
        );
        expect(rail.right, stripLeft - gutter);
      });
    }

    _testApp('alphabet rail stays put on a phone without a side inset', (
      tester,
    ) async {
      await _pumpApp(tester, _phone);
      await _go(tester, AppRoutes.librarySection('artists'));

      expect(
        tester.getRect(find.byKey(const Key('artistAlphabetRail'))).right,
        393,
      );
    });

    _testApp('alphabet rail keeps its gap beside the rail pane', (
      tester,
    ) async {
      await _pumpApp(tester, _duoLandscapeStrip);
      await _go(tester, AppRoutes.librarySection('artists'));

      expect(
        tester.getRect(find.byKey(const Key('artistAlphabetRail'))).right,
        951 - 84 - gutter,
      );
    });

    // The rail keeps a gap before the strip, so the grid and the list must
    // reserve that gap too: no avatar or name may sit under the rail.
    for (final (name, viewport) in <(String, _Viewport)>[
      ('Duo cover', _duoFolded),
      ('unfolded landscape with the strip', _duoLandscapeStrip),
    ]) {
      for (final mode in <String>['grid', 'list']) {
        _testApp('artists $mode content clears the alphabet rail: $name', (
          tester,
        ) async {
          final container = await _pumpApp(tester, viewport);
          await container
              .read(navisDatabaseProvider)
              .appSettingsDao
              .updateArtistViewMode(mode);
          await _go(tester, AppRoutes.librarySection('artists'));

          final rail = tester.getRect(
            find.byKey(const Key('artistAlphabetRail')),
          );
          final content = <Finder>[
            find.descendant(
              of: find.byType(ArtistCard),
              matching: find.byType(CoverArtImage),
            ),
            find.descendant(
              of: find.byType(ArtistCard),
              matching: find.byType(Text),
            ),
          ];
          for (final finder in content) {
            final visible = finder.hitTestable();
            expect(visible, findsWidgets);
            for (final element in visible.evaluate()) {
              final box = tester.getRect(
                find.byElementPredicate((e) => e == element),
              );
              expect(
                box.right,
                lessThanOrEqualTo(rail.left),
                reason: '$mode content $box under the rail $rail',
              );
            }
          }
        });
      }
    }

    _testApp('other right edge controls already leave a gap on the cover', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        _duoFolded,
        radioStations: <InternetRadioStation>[
          InternetRadioStation(
            id: 'st-0',
            name: 'Late Night Station',
            streamUrl: 'https://radio.example.com/0',
          ),
        ],
      );
      // A toolbar button's glyph sits 12 dp inside its tap box, so the glyph
      // keeps the gutter clear of the strip while the box ends at the page edge.
      double glyphRight(Finder button) => tester
          .getRect(
            find.descendant(of: button, matching: find.byType(Icon)).first,
          )
          .right;
      await _go(tester, AppRoutes.librarySection('playlists'));
      expect(
        glyphRight(find.byKey(const ValueKey<String>('libraryPlaylistsAdd'))),
        lessThanOrEqualTo(stripLeft - gutter),
      );
      await _go(tester, AppRoutes.librarySection('radio'));
      expect(
        glyphRight(find.byKey(const ValueKey<String>('radioAddFab'))),
        lessThanOrEqualTo(stripLeft - gutter),
      );
      await _go(tester, AppRoutes.librarySection('albums'));
      expect(
        glyphRight(find.byType(LikedDownloadedFilterButton)),
        lessThanOrEqualTo(stripLeft - gutter),
      );
    });
  });

  // RF1-c: a touch row's selected fill is Ink; it must paint on a Material
  // inside the list viewport, not on one above the status-bar inset.
  _testApp('two-pane Settings: the selected row fills inside its list', (
    tester,
  ) async {
    await _pumpApp(tester, (
      size: const Size(800, 1280),
      padding: const EdgeInsets.only(top: 40),
    ));
    await _go(tester, AppRoutes.settings);

    final tile = find.byWidgetPredicate((w) => w is ListTile && w.selected);
    expect(tile, findsOneWidget);
    final list = find.ancestor(of: tile, matching: find.byType(Scrollable));
    expect(
      find.descendant(
        of: list.first,
        matching: find.ancestor(of: tile, matching: find.byType(Material)),
      ),
      findsWidgets,
    );
  });

  group('I27b pane drops the rail-side inset', () {
    for (final (name, viewport) in <(String, _Viewport)>[
      (
        'no inset',
        (size: Size(951, 669), padding: EdgeInsets.only(bottom: 34)),
      ),
      ('left notch 48', _duoLandscapeNotch),
    ]) {
      _testApp('page content offset from the rail: $name', (tester) async {
        await _pumpApp(tester, viewport);
        await _go(tester, AppRoutes.settings);

        expect(tester.takeException(), isNull);
        final railColor = Theme.of(tester.element(find.byType(Scaffold).first))
            .colorScheme
            .surfaceContainerLow;
        final rail = tester.getRect(
          find
              .ancestor(
                of: find.text('Home').first,
                matching: find.byWidgetPredicate(
                  (w) => w is Material && w.color == railColor,
                ),
              )
              .first,
        );
        // The pane's leftmost text, past the rail.
        final texts = find
            .byType(Text)
            .hitTestable()
            .evaluate()
            .where(
              (e) =>
                  tester.getRect(find.byElementPredicate((x) => x == e)).left >
                  rail.right,
            );
        final first = texts.reduce(
          (a, b) =>
              tester.getRect(find.byElementPredicate((x) => x == a)).left <=
                  tester.getRect(find.byElementPredicate((x) => x == b)).left
              ? a
              : b,
        );
        final left = tester
            .getRect(find.byElementPredicate((x) => x == first))
            .left;
        // Settings is two-pane here (touch gate: non-phone, width >= 744):
        // the leftmost text is the floating index's title, the touch gutter
        // from the rail plus the index's own 4 dp title inset
        // (`_SettingsIndexPane`, touch). No notch inset is added on top.
        expect(left - rail.right, kSettingsPaneTouchGutter + 4);
        final context = first;
        expect(MediaQuery.paddingOf(context).left, 0);
        expect(MediaQuery.paddingOf(context).right, 0);
      });
    }

    // The full app only has an English locale, so the right-to-left shell
    // cannot be pumped: the same composition is built from its pieces.
    _testApp('right to left: each side takes only its own inset', (
      tester,
    ) async {
      EdgeInsets? railPadding;
      EdgeInsets? panePadding;
      const insets = EdgeInsets.fromLTRB(0, 0, 84, 0);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: MediaQuery(
            data: const MediaQueryData(size: Size(951, 669), padding: insets),
            child: Row(
              children: <Widget>[
                // RTL: the rail is on the right, the pane on the left.
                Expanded(
                  child: SafeArea(
                    left: true,
                    right: false,
                    child: SideInsetsConsumed(
                      child: Builder(
                        builder: (context) {
                          panePadding = MediaQuery.paddingOf(context);
                          return const SizedBox();
                        },
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  width: 270,
                  child: SafeArea(
                    left: false,
                    right: true,
                    child: SideInsetsConsumed(
                      child: Builder(
                        builder: (context) {
                          railPadding = MediaQuery.paddingOf(context);
                          return const SizedBox();
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(railPadding, EdgeInsets.zero);
      expect(panePadding, EdgeInsets.zero);
    });
  });

  group('I27b tabs, search and album', () {
    void expectOneLine(RenderParagraph paragraph, String? label) {
      expect(_lineCount(paragraph), 1, reason: '$label wraps');
      expect(paragraph.didExceedMaxLines, isFalse, reason: '$label');
    }

    final pickerButton = find.byKey(
      const ValueKey<String>('libraryPagePickerButton'),
    );

    /// The Library's page title is on one line, inside the pane, with its
    /// dashes under it (touch layouts have no tab bar).
    void expectHeaderFits(WidgetTester tester) {
      expect(pickerButton, findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('libraryPageDashes')),
        findsOneWidget,
      );
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: pickerButton, matching: find.byType(Text)).first,
      );
      expectOneLine(paragraph, 'Library page title');
      final pane = tester.getRect(find.byType(LibraryScreen));
      final button = tester.getRect(pickerButton);
      expect(button.left, greaterThanOrEqualTo(pane.left));
      expect(button.right, lessThanOrEqualTo(pane.right));
    }

    /// Touch layouts have no rail sub-links (S1a) and no tab bar (L1a): the
    /// page shows its title picker.
    void expectSectionsInline(WidgetTester tester) {
      expect(find.byType(TabBar), findsNothing);
      expectHeaderFits(tester);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'railLibrarySection-',
              ),
        ),
        findsNothing,
      );
    }

    _testApp('D4 Library sections fit beside the rail', (tester) async {
      await _pumpApp(tester, _duoLandscapeStrip);
      await _go(tester, AppRoutes.librarySection('albums'));

      expect(tester.takeException(), isNull);
      expectSectionsInline(tester);
    });

    _testApp('D4 larger text keeps the page title on one line', (tester) async {
      await _pumpApp(tester, _duoLandscapeStrip, textScale: 1.6);
      await _go(tester, AppRoutes.librarySection('albums'));

      expect(tester.takeException(), isNull);
      expectSectionsInline(tester);
    });

    // The header fits the page's own width, so no size clips the title.
    for (final (name, viewport) in <(String, _Viewport)>[
      ('phone 393x852', _phone),
      ('Duo folded', _duoFolded),
      ('Duo portrait 669', _duoPortrait),
      ('iPad landscape 1024', _ipadLandscape),
    ]) {
      _testApp('D4 title is not clipped (regression guard): $name', (
        tester,
      ) async {
        await _pumpApp(tester, viewport);
        await _go(tester, AppRoutes.librarySection('albums'));

        expect(tester.takeException(), isNull);
        expectSectionsInline(tester);
      });
    }

    // The Top Results section is 649 dp wide beside the 80 px rail on the Duo
    // with its right strip, 733 without it, 806 on a 1024 iPad, 507 in an iPad
    // Split View pane and 671 in the narrowest desktop window: the row layout
    // starts at 560.
    for (final (name, viewport, desktop, row)
        in <(String, _Viewport, bool, bool)>[
          ('iPad split 507', _ipadSplitNarrow, false, false),
          (
            'Duo landscape with the strip (649 dp)',
            _duoLandscapeStrip,
            false,
            true,
          ),
          ('Duo landscape (733 dp)', _duoLandscape, false, true),
          ('iPad landscape 1024 (806 dp)', _ipadLandscape, false, true),
          (
            'narrowest desktop window (671 dp)',
            (size: const Size(800, 600), padding: EdgeInsets.zero),
            true,
            true,
          ),
        ]) {
      _testApp(
        row
            ? 'D5 Top Results keep the row (regression guard): $name'
            : 'D5 Top Results fit: $name',
        (tester) async {
          final container = await _pumpApp(
            tester,
            viewport,
            desktopRuntime: desktop,
            extraOverrides: _searchOverrides(),
          );
          await _go(tester, AppRoutes.search);
          container.read(searchQueryProvider.notifier).submit('love');
          await _settle(tester, 15);

          expect(tester.takeException(), isNull);
          final hero = find.byKey(
            const ValueKey<String>('search-top-result-0'),
          );
          final tile = find.byKey(
            const ValueKey<String>('search-top-result-1'),
          );
          final title = tester.renderObject<RenderParagraph>(
            find.descendant(of: hero, matching: find.text('Lovely')).first,
          );
          expect(_lineCount(title), 1);
          // One row of three, or the hero over two tiles.
          expect(tester.getTopLeft(hero).dy == tester.getTopLeft(tile).dy, row);
        },
      );
    }

    _testApp('D6 folded album title stays left of the strip', (tester) async {
      await _pumpApp(tester, _duoFolded);
      await _go(tester, AppRoutes.album('album-1'));

      expect(tester.takeException(), isNull);
      final title = find.descendant(
        of: find.byType(FlexibleSpaceBar),
        matching: find.text('Moon Album 1'),
      );
      expect(tester.getRect(title.first).right, lessThanOrEqualTo(382));
      expect(tester.getRect(find.byType(FlexibleSpaceBar)).width, 382);
    });

    Rect playButton(WidgetTester tester) => tester.getRect(
      find
          .descendant(
            of: find.byType(EntityActionBar),
            matching: find.byType(IconButton),
          )
          .first,
    );

    _testApp('D6 unfolded album beside the rail uses the header row', (
      tester,
    ) async {
      await _pumpApp(tester, _duoLandscapeStrip);
      await _go(tester, AppRoutes.album('album-1'));

      expect(tester.takeException(), isNull);
      // The 80 px rail leaves a 787 px pane, so the wide-detail header row
      // (cover left, no hero) applies, as on desktop.
      expect(find.byType(FlexibleSpaceBar), findsNothing);
    });

    _testApp('D6 split view album Play lines up with the text inset', (
      tester,
    ) async {
      await _pumpApp(tester, _ipadSplitWide);
      await _go(tester, AppRoutes.album('album-1'));

      expect(tester.takeException(), isNull);
      final pane = tester.getRect(find.byType(FlexibleSpaceBar));
      expect(playButton(tester).left - pane.left, 16);
    });

    _testApp('D6 phone album Play lines up with the text inset', (
      tester,
    ) async {
      await _pumpApp(tester, _phone);
      await _go(tester, AppRoutes.album('album-1'));

      expect(tester.takeException(), isNull);
      expect(playButton(tester).left, 16);
    });

    _testApp('D7 folding with Now Playing open does not throw', (tester) async {
      final container = await _pumpApp(tester, _duoLandscape);
      await _openNowPlaying(tester, container);
      await _resize(tester, _duoFolded);

      expect(tester.takeException(), isNull);
      expect(container.read(playerOverlayStackProvider).isNotEmpty, isTrue);
    });
  });

  group('I28 short landscape phones use the compact wide shell', () {
    const shortViewports = <(String, _Viewport)>[
      ('iPhone SE 667x375', _phoneSE),
      ('iPhone 812x375 notch', _phoneMiniNotch),
      ('Duo cover 678x466 strip at the bottom', _duoCoverLandscapeBottomStrip),
      ('Duo cover 678x466 strip at the top', _duoCoverLandscapeTopStrip),
    ];

    for (final (name, viewport) in shortViewports) {
      _testApp('compact rail replaces the bottom bar: $name', (tester) async {
        await _pumpApp(tester, viewport);

        expect(tester.takeException(), isNull);
        for (var i = 0; i < 4; i++) {
          expect(
            find.byKey(ValueKey<String>('compactRailNavTile-$i')),
            findsOne,
          );
        }
        expect(find.byType(NavigationBar), findsNothing);
      });
    }

    _testApp('the keyboard keeps the compact rail on the mode boundary', (
      tester,
    ) async {
      await _pumpApp(tester, _phoneBoundary);
      expect(
        find.byKey(const ValueKey<String>('compactRailNavTile-0')),
        findsOne,
      );

      // The keyboard zeroes padding.bottom; viewPadding.bottom stays 34.
      tester.view.padding = FakeViewPadding.zero;
      tester.view.viewInsets = const FakeViewPadding(bottom: 200 * 3);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      await _settle(tester, 10);

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey<String>('compactRailNavTile-0')),
        findsOne,
      );
      expect(find.byType(NavigationBar), findsNothing);
    });

    _testApp('narrow portrait Now Playing transport fits (350x740)', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _phoneNarrowPortrait);
      await _openNowPlaying(tester, container);

      expect(tester.takeException(), isNull);
      _expectNowPlayingControlsFit(
        tester,
        _phoneNarrowPortrait,
        allActions: false,
      );
    });

    for (final (name, viewport, scale) in <(String, _Viewport, double)>[
      ('844x390', _phoneLandscape, 1),
      ('932x430', _phoneLandscapeLarge, 1),
      ('812x375', _phoneMiniNotch, 1),
      ('667x375', _phoneSE, 1),
      ('678x466 strip bottom', _duoCoverLandscapeBottomStrip, 1),
      ('678x466 strip top', _duoCoverLandscapeTopStrip, 1),
      ('667x375 text 1.3', _phoneSE, 1.3),
    ]) {
      _testApp('Now Playing fits: $name', (tester) async {
        final container = await _pumpApp(tester, viewport, textScale: scale);
        await _openNowPlaying(tester, container);

        expect(tester.takeException(), isNull);
        _expectNowPlayingControlsFit(tester, viewport, allActions: false);
      });
    }

    _testApp('car Now Playing counts the side inset once (812x375)', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _phoneMiniNotch);
      await _openNowPlaying(tester, container);

      // The shell pads the pane by the 44 dp notch; the page adds only 20/12.
      final page = tester.getRect(
        find.byKey(const ValueKey<String>('compact-wide-player-page')),
      );
      final row = tester.getRect(
        find
            .descendant(
              of: find.byKey(
                const ValueKey<String>('compact-wide-player-page'),
              ),
              matching: find.byType(Row),
            )
            .first,
      );
      expect(row.left - page.left, 20);
      expect(page.right - row.right, 12);
      expect(page.right, 812 - 44);
    });

    for (final (name, viewport, scale) in <(String, _Viewport, double)>[
      ('667x375', _phoneSE, 1),
      ('812x375 notch', _phoneMiniNotch, 1),
      ('678x466 strip bottom', _duoCoverLandscapeBottomStrip, 1),
      ('678x466 strip top', _duoCoverLandscapeTopStrip, 1),
      ('667x375 text 1.3', _phoneSE, 1.3),
    ]) {
      for (final (page, location) in <(String, String)>[
        ('home', AppRoutes.home),
        ('albums', AppRoutes.librarySection('albums')),
        ('artists', AppRoutes.librarySection('artists')),
        ('search', AppRoutes.search),
        ('settings', AppRoutes.settings),
        ('album detail', AppRoutes.album('album-1')),
      ]) {
        _testApp('$page clears the strips: $name', (tester) async {
          await _pumpApp(tester, viewport, textScale: scale);
          await _go(tester, location);

          expect(tester.takeException(), isNull);
          // Nothing tappable sits under a status strip.
          final tappables = find.byWidgetPredicate(
            (w) => w is IconButton || w is ListTile || w is Tab,
          );
          for (final element in tappables.evaluate()) {
            final rect = tester.getRect(find.byWidget(element.widget));
            if (rect.bottom <= 0 || rect.top >= viewport.size.height) continue;
            expect(
              rect.top,
              greaterThanOrEqualTo(viewport.padding.top),
              reason: '${element.widget.runtimeType} $rect',
            );
          }
          final skip = tester.getRect(find.byIcon(Icons.pause_rounded));
          expect(
            skip.bottom,
            lessThanOrEqualTo(viewport.size.height - viewport.padding.bottom),
            reason: 'mini player play/pause $skip',
          );
        });
      }
    }

    // Rotation or a fold swaps the bottom-nav and compact-wide branches.
    for (final (name, portrait, landscape) in <(String, _Viewport, _Viewport)>[
      (
        'phone 375x667 and 667x375',
        (size: const Size(375, 667), padding: EdgeInsets.zero),
        _phoneSE,
      ),
      (
        'Duo cover 466x678 and 678x466',
        _duoFolded,
        _duoCoverLandscapeBottomStrip,
      ),
    ]) {
      for (final queue in <bool>[false, true]) {
        _testApp('rotating keeps state, ${queue ? 'queue' : 'player'} open: '
            '$name', (tester) async {
          final container = await _pumpApp(tester, portrait);
          await _go(tester, AppRoutes.librarySection('playlists'));
          final location = GoRouter.of(
            tester.element(find.byType(Scaffold).first),
          ).routeInformationProvider.value.uri.toString();
          final overlay = container.read(playerOverlayStackProvider.notifier);
          queue ? overlay.showQueue() : overlay.expand();
          await _settle(tester, 20);

          for (final viewport in <_Viewport>[landscape, portrait, landscape]) {
            await _resize(tester, viewport);
            expect(tester.takeException(), isNull, reason: '$viewport');
            final stack = container.read(playerOverlayStackProvider);
            expect(stack.isNotEmpty, true);
            if (viewport == landscape) {
              // Compact wide offers the queue as an in-pane panel instead.
              expect(stack, <PlayerOverlayRoute>[
                PlayerOverlayRoute.nowPlaying,
              ]);
            }
            expect(
              GoRouter.of(tester.element(find.byType(Scaffold).first))
                  .routeInformationProvider
                  .value
                  .uri
                  .toString(),
              location,
            );
          }
        });
      }

      _testApp('rotating keeps the first visible album: $name', (tester) async {
        final container = await _pumpApp(tester, portrait);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode('grid');
        await _go(tester, AppRoutes.librarySection('albums'));
        final position = _pageScrollable(tester).position;
        expect(position.maxScrollExtent, greaterThan(300));
        position.jumpTo(250);
        await _settle(tester, 4);
        final before = _firstVisibleCard(tester, AlbumCard);

        await _resize(tester, landscape);
        expect(tester.takeException(), isNull);
        _expectInFirstRow(
          tester,
          AlbumCard,
          before,
          reason: 'landscape',
          atTop: true,
        );
        await _resize(tester, portrait);
        _expectInFirstRow(
          tester,
          AlbumCard,
          before,
          reason: 'portrait',
          atTop: true,
        );
      });
    }
  });

  group('Search with the keyboard in the compact wide shell', () {
    // The page sits above the mini player, so the shell takes that height off
    // the keyboard inset: the page's own Scaffold must not count it twice.
    for (final (playback, scale, offline)
        in <(PlaybackSnapshot?, double, bool)>[
          (_playing, 1, false),
          (null, 1, false),
          (_playing, 1.3, false),
          (_playing, 1, true),
          (null, 1.3, true),
        ]) {
      _testApp('iPhone SE landscape fits: playing=${playback != null} '
          'text x$scale offline=$offline', (tester) async {
        final container = await _pumpApp(
          tester,
          _phoneSE,
          playback: playback,
          textScale: scale,
          extraOverrides: <Override>[
            ..._searchOverrides(),
            if (offline) searchIsOfflineProvider.overrideWithValue(true),
          ],
        );
        await _go(tester, AppRoutes.search);
        container.read(searchQueryProvider.notifier).submit('love');
        await _settle(tester, 15);
        expect(find.byType(ChoiceChip), findsWidgets);

        tester.view.viewInsets = const FakeViewPadding(bottom: 205 * 3);
        addTearDown(tester.view.resetViewInsets);
        await tester.pump();
        await _settle(tester, 10);

        expect(tester.takeException(), isNull);
        expect(find.byType(TextField), findsOne);
        expect(find.byType(ChoiceChip), findsNothing);

        // The filters make room for the results while the keyboard is up
        // and come back when it closes.
        tester.view.resetViewInsets();
        await tester.pump();
        await _settle(tester, 10);
        expect(tester.takeException(), isNull);
        expect(find.byType(ChoiceChip), findsWidgets);
      });
    }
  });

  group('Sheets on the page navigator with the keyboard (compact wide)', () {
    // The sheet sits in the page's navigator, whose bottom edge is the mini
    // player's top. Its field must end at the keyboard's top, not above it.
    for (final keyboard in <double>[205, 120]) {
      _testApp('a sheet field rides on the keyboard: ${keyboard.toInt()}', (
        tester,
      ) async {
        await _pumpApp(tester, _phoneSE, extraOverrides: _searchOverrides());
        await _go(tester, AppRoutes.search);

        const fieldKey = Key('sheet-field');
        showModalBottomSheet<void>(
          context: tester.element(find.byType(TextField).first),
          useRootNavigator: false,
          isScrollControlled: true,
          builder: (context) => Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: const TextField(key: fieldKey),
          ),
        );
        await _settle(tester, 8);
        expect(find.byKey(fieldKey), findsOne);

        tester.view.viewInsets = FakeViewPadding(bottom: keyboard * 3);
        addTearDown(tester.view.resetViewInsets);
        await tester.pump();
        await _settle(tester, 10);

        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(find.byKey(fieldKey)).bottom,
          closeTo(375 - keyboard, 1),
        );
      });
    }
  });

  group('I29 navigation pill in the side status strip', () {
    const stripLeft = 466.0 - 84;
    const duoLeftStrip = (
      size: Size(466, 678),
      padding: EdgeInsets.fromLTRB(84, 0, 0, 34),
    );

    Finder tile(int i) => find.byKey(ValueKey<String>('compactRailNavTile-$i'));

    String location(WidgetTester tester) =>
        GoRouter.of(tester.element(find.byType(Scaffold).first))
            .routeInformationProvider
            .value
            .uri
            .toString();

    Rect pageRect(WidgetTester tester) => tester.getRect(
      find.byElementPredicate((e) => e == _pageScrollable(tester).context),
    );

    _testApp('the pill replaces the bottom bar inside the strip', (
      tester,
    ) async {
      await _pumpApp(tester, _duoFolded);

      expect(tester.takeException(), isNull);
      expect(find.byType(NavigationBar), findsNothing);
      for (var i = 0; i < 4; i++) {
        expect(tile(i), findsOne);
        final rect = tester.getRect(tile(i));
        expect(rect.left, greaterThanOrEqualTo(stripLeft), reason: '$i $rect');
        expect(rect.right, lessThanOrEqualTo(466), reason: '$i $rect');
        expect(rect.top, greaterThanOrEqualTo(168), reason: '$i $rect');
        expect(rect.height, greaterThanOrEqualTo(44), reason: '$i $rect');
        expect(rect.width, greaterThanOrEqualTo(44), reason: '$i $rect');
      }
    });

    _testApp('at the smallest strip (48 dp) the tiles are still 44 dp', (
      tester,
    ) async {
      await _pumpApp(tester, (
        size: const Size(466, 678),
        padding: const EdgeInsets.fromLTRB(0, 0, 48, 34),
      ));

      expect(find.byType(NavigationBar), findsNothing);
      for (var i = 0; i < 4; i++) {
        final rect = tester.getRect(tile(i));
        expect(rect.width, greaterThanOrEqualTo(44), reason: '$i $rect');
        expect(rect.height, greaterThanOrEqualTo(44), reason: '$i $rect');
        expect(rect.right, lessThanOrEqualTo(466), reason: '$i $rect');
      }
    });

    _testApp('tapping each tile switches the tab; Home re-tap scrolls up', (
      tester,
    ) async {
      await _pumpApp(tester, _duoFolded);
      expect(location(tester), AppRoutes.home);

      for (final (i, expected) in <(int, String)>[
        (1, AppRoutes.library),
        (2, AppRoutes.search),
        (3, AppRoutes.settings),
        (0, AppRoutes.home),
      ]) {
        await tester.tap(tile(i));
        await _settle(tester, 15);
        expect(location(tester), startsWith(expected), reason: 'tile $i');
      }

      final position = _pageScrollable(tester).position;
      expect(position.maxScrollExtent, greaterThan(100));
      position.jumpTo(100);
      await _settle(tester, 2);
      await tester.tap(tile(0));
      await _settle(tester, 8);
      expect(_pageScrollable(tester).position.pixels, 0);
    });

    _testApp('geometry: the page and the sheet stop above the home indicator', (
      tester,
    ) async {
      await _pumpApp(tester, _duoFolded);

      // Floating card: 8 px above the home indicator, slot 76 tall.
      expect(tester.getRect(_miniPlayerStrip()).bottom, 678 - 34 - 8);
      // S2d: the page scrolls under the card (the slot is bottom padding), so
      // it runs down to the home-indicator edge instead of stopping at the slot.
      expect(pageRect(tester).bottom, 678 - 34);
    });

    _testApp('floating card clears the Android gesture area without an inset', (
      tester,
    ) async {
      await _pumpApp(tester, (
        size: const Size(466, 678),
        padding: const EdgeInsets.fromLTRB(0, 0, 84, 0),
      ));

      // No home-indicator inset and no bar under the card: 24 px floor.
      expect(
        tester.getRect(_miniPlayerStrip()).bottom,
        lessThanOrEqualTo(678 - 24),
      );
      expect(pageRect(tester).bottom, 678);
    });

    _testApp('floating card and slot keep their size with the keyboard open', (
      tester,
    ) async {
      await _pumpApp(tester, _duoFolded);
      final card = tester.getRect(_miniPlayerStrip());
      // The keyboard zeroes padding.bottom; viewPadding stays (r84, b34).
      tester.view.padding = const FakeViewPadding(right: 84 * 3);
      tester.view.viewInsets = const FakeViewPadding(bottom: 250 * 3);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();
      await _settle(tester, 10);

      expect(tester.takeException(), isNull);
      final open = tester.getRect(_miniPlayerStrip());
      expect(open.size, card.size);
      // The slot is the same 76 px: the card rides 8 px above the keyboard
      // (the Android gesture floor must not kick in once padding.bottom is 0).
      expect(open.bottom, 678 - 250 - 8);
      expect(pageRect(tester).bottom, 678 - 250);
    });

    Finder panelClip() => find
        .ancestor(
          of: find.byType(NowPlayingScreen, skipOffstage: false),
          matching: find.byType(ClipRRect, skipOffstage: false),
        )
        .first;

    Future<TestGesture> dragCardUp(WidgetTester tester, double dy) async {
      final gesture = await tester.startGesture(
        tester.getCenter(_miniPlayerStrip()),
      );
      await gesture.moveBy(Offset(0, -dy));
      await tester.pump();
      addTearDown(gesture.up);
      return gesture;
    }

    _testApp('docked: the panel is never clipped by the right system inset', (
      tester,
    ) async {
      await _pumpApp(
        tester,
        _duoFolded,
        extraOverrides: [
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                miniPlayerStyle: 'docked',
              ),
            ),
          ),
        ],
      );
      await _settle(tester, 10);

      await dragCardUp(tester, 24);
      final clip = tester.widget<ClipRRect>(panelClip());
      expect(clip.clipBehavior, Clip.none);
      expect(tester.getSize(panelClip()).width, 466);
    });

    _testApp('floating: the panel window shrinks from the card and is gone at '
        'the edge fade', (tester) async {
      await _pumpApp(tester, _duoFolded);
      final gesture = await dragCardUp(tester, 24);

      final clip = tester.widget<ClipRRect>(panelClip());
      expect(clip.clipBehavior, Clip.antiAlias);
      final size = tester.getSize(panelClip());
      final window = clip.clipper!.getClip(size);
      // One factor scales every inset and the radius, from the card's own.
      final f = window.left / 12;
      expect(f, inInclusiveRange(0.3, 1));
      expect(window.top, closeTo(4 * f, 0.01));
      expect(size.width - window.right, closeTo((12 + 84) * f, 0.01));
      expect(window.tlRadiusX, closeTo(16 * f, 0.01));

      // Past the 15% edge fade the window is gone: no clip at all.
      await gesture.moveBy(const Offset(0, -200));
      await tester.pump();
      expect(tester.widget<ClipRRect>(panelClip()).clipBehavior, Clip.none);
    });

    _testApp('geometry without playback: the page runs to the inset', (
      tester,
    ) async {
      await _pumpApp(tester, _duoFolded, playback: null);

      expect(find.byIcon(Icons.pause_rounded), findsNothing);
      expect(pageRect(tester).bottom, 678 - 34);
    });

    _testApp('Now Playing hides the pill and it returns on collapse', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _duoFolded);
      expect(tile(0).hitTestable(), findsOne);

      await _openNowPlaying(tester, container);
      expect(tester.takeException(), isNull);
      expect(tile(0).hitTestable(), findsNothing);

      container.read(playerOverlayStackProvider.notifier).collapse();
      await _settle(tester, 20);
      expect(tile(0).hitTestable(), findsOne);
    });

    _testApp('the queue overlay covers the pill', (tester) async {
      final container = await _pumpApp(tester, _duoFolded);

      container.read(playerOverlayStackProvider.notifier).showQueue();
      await _settle(tester, 20);
      expect(tester.takeException(), isNull);
      expect(tile(0).hitTestable(), findsNothing);
    });

    _testApp('the alphabet rail keeps its gap left of the strip', (
      tester,
    ) async {
      await _pumpApp(tester, _duoFolded);
      await _go(tester, AppRoutes.librarySection('artists'));

      final rail = tester.getRect(find.byKey(const Key('artistAlphabetRail')));
      expect(rail.right, stripLeft - 12);
    });

    _testApp('a left strip puts the pill on the left', (tester) async {
      await _pumpApp(tester, duoLeftStrip);

      expect(find.byType(NavigationBar), findsNothing);
      for (var i = 0; i < 4; i++) {
        final rect = tester.getRect(tile(i));
        expect(rect.left, greaterThanOrEqualTo(0), reason: '$i $rect');
        expect(rect.right, lessThanOrEqualTo(84), reason: '$i $rect');
      }
    });

    // The full app only has an English locale: the shell's own side choice
    // (sideStripOf) is placed in a right-to-left stack, for both strips.
    for (final (name, insets, expectedLeft) in <(String, EdgeInsets, double)>[
      ('right strip', const EdgeInsets.fromLTRB(0, 0, 84, 34), 466 - 84),
      ('left strip', const EdgeInsets.fromLTRB(84, 0, 0, 34), 0),
    ]) {
      _testApp('right to left: the strip is hardware, $name', (tester) async {
        AdaptiveContext? resolved;
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.rtl,
            child: MediaQuery(
              data: MediaQueryData(
                size: const Size(466, 678),
                padding: insets,
                viewPadding: insets,
              ),
              child: Builder(
                builder: (context) {
                  resolved = resolveAdaptiveContextFor(
                    context,
                    desktopRuntimeOverride: false,
                  );
                  final (:onRight, :inset) = sideStripOf(
                    MediaQuery.viewPaddingOf(context),
                  );
                  return Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 466,
                      height: 678,
                      child: Stack(
                        children: <Widget>[
                          Positioned(
                            top: 168,
                            left: onRight ? null : 0,
                            right: onRight ? 0 : null,
                            width: inset,
                            child: const SizedBox(
                              key: Key('pill'),
                              height: 216,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        );

        expect(resolved!.adaptiveShellMode, AdaptiveShellMode.sideStripNav);
        expect(
          tester.getRect(find.byKey(const Key('pill'))).left,
          expectedLeft,
        );
      });
    }

    // The keyboard shrinks the body, and the mini player rides above it. The
    // pill is part of that body, so it hides while it cannot fit beside the
    // player and returns with the bar-sized keyboard gone.
    for (final playback in <PlaybackSnapshot?>[_playing, null]) {
      _testApp('the keyboard hides the pill on the Duo cover: '
          'playing=${playback != null}', (tester) async {
        final container = await _pumpApp(
          tester,
          _duoFolded,
          playback: playback,
          extraOverrides: _searchOverrides(),
        );
        await _go(tester, AppRoutes.search);
        container.read(searchQueryProvider.notifier).submit('love');
        await _settle(tester, 15);
        expect(tile(3), findsOne);

        tester.view.padding = const FakeViewPadding(right: 84 * 3);
        tester.view.viewInsets = const FakeViewPadding(bottom: 303 * 3);
        addTearDown(tester.view.resetViewInsets);
        await tester.pump();
        await _settle(tester, 10);

        expect(tester.takeException(), isNull);
        expect(tile(3), findsNothing);
        expect(find.byType(NavigationBar), findsNothing);
        if (playback != null) {
          expect(
            tester.getRect(_miniPlayerStrip()).bottom,
            lessThanOrEqualTo(678 - 303),
          );
        }

        tester.view.resetViewInsets();
        await tester.pump();
        await _settle(tester, 10);
        expect(tile(3), findsOne);
      });
    }

    // Only the bottom inset differs between padding and viewPadding, and a
    // zero bottom can only make the strip fit, so the boundary is probed from
    // the bar side: 490 - 34 = 456 < 464 keeps the bar, 490 would fit.
    for (final (name, height, pill) in <(String, double, bool)>[
      ('keeps the bar just below the fit', 490, false),
      ('keeps the pill just at the fit', 498, true),
    ]) {
      _testApp('the keyboard $name (viewPadding decides)', (tester) async {
        await _pumpApp(tester, (
          size: Size(466, height),
          padding: const EdgeInsets.fromLTRB(0, 0, 84, 34),
        ));
        await _go(tester, AppRoutes.search);
        expect(tile(0).evaluate().length, pill ? 1 : 0);

        // The keyboard zeroes padding.bottom; viewPadding stays (r84, b34).
        tester.view.padding = const FakeViewPadding(right: 84 * 3);
        tester.view.viewPadding = const FakeViewPadding(
          right: 84 * 3,
          bottom: 34 * 3,
        );
        tester.view.viewInsets = const FakeViewPadding(bottom: 250 * 3);
        addTearDown(tester.view.resetViewInsets);
        await tester.pump();
        await _settle(tester, 10);

        expect(tester.takeException(), isNull);
        // The mode is kept (no bar in the pill row). The pill itself hides
        // under the keyboard, which leaves no room for it.
        expect(tile(0), findsNothing);
        expect(find.byType(NavigationBar).evaluate().length, pill ? 0 : 1);

        if (pill) {
          tester.view.resetViewInsets();
          tester.view.padding = const FakeViewPadding(
            right: 84 * 3,
            bottom: 34 * 3,
          );
          await tester.pump();
          await _settle(tester, 10);
          expect(tile(0), findsOne);
        }
      });
    }

    for (final withPlayer in <bool>[false, true]) {
      _testApp('fold and unfold keep tab and first visible album, Now Playing '
          '${withPlayer ? 'open' : 'closed'}', (tester) async {
        final container = await _pumpApp(tester, _duoFolded);
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateArtistViewMode('grid');
        await _go(tester, AppRoutes.librarySection('albums'));
        final position = _pageScrollable(tester).position;
        expect(position.maxScrollExtent, greaterThan(300));
        position.jumpTo(250);
        await _settle(tester, 4);
        final before = _firstVisibleCard(tester, AlbumCard);
        final path = location(tester);
        if (withPlayer) {
          await _openNowPlaying(tester, container);
        }

        for (final viewport in <_Viewport>[
          _duoPortrait,
          _duoLandscapeStrip,
          _duoFolded,
        ]) {
          await _resize(tester, viewport);
          expect(tester.takeException(), isNull, reason: '$viewport');
          expect(location(tester), path, reason: '$viewport');
          _expectInFirstRow(
            tester,
            AlbumCard,
            before,
            reason: '$viewport',
            atTop: true,
          );
          final stack = container.read(playerOverlayStackProvider);
          expect(stack.isNotEmpty, withPlayer, reason: '$viewport');
          if (viewport == _duoPortrait) {
            // The bottom bar appears unfolded, hidden under an open player.
            expect(find.byType(NavigationBar), findsOne);
            expect(
              find.byType(NavigationBar).hitTestable(),
              withPlayer ? findsNothing : findsOne,
            );
          }
        }
      });
    }

    for (final (name, viewport) in <(String, _Viewport)>[
      ('phone', _phone),
      ('phone landscape', _phoneLandscape),
      ('iPad split narrow', _ipadSplitNarrow),
    ]) {
      _testApp('guard: $name keeps its own navigation', (tester) async {
        await _pumpApp(tester, viewport);

        expect(
          find.byType(NavigationBar).evaluate().length +
              find
                  .byKey(const ValueKey<String>('compactRailNavTile-0'))
                  .evaluate()
                  .length,
          1,
          reason: name,
        );
        // The pill starts below the status reserve only in the side strip.
        if (viewport == _phone || viewport == _ipadSplitNarrow) {
          expect(find.byType(NavigationBar), findsOne);
        }
      });
    }
  });

  group('B1 album detail hero on tablet layouts', () {
    for (final (name, viewport) in <(String, _Viewport)>[
      ('unfolded portrait 669x951', _duoPortrait),
      ('unfolded landscape 951x669', _duoLandscape),
    ]) {
      _testApp('first song row is above the mini player: $name', (
        tester,
      ) async {
        await _pumpApp(tester, viewport);
        await _go(tester, AppRoutes.album('album-1'));

        // The mini player shows the same title, so look inside the page list.
        final row = find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.text('Opening Track'),
        );
        expect(row, findsOneWidget);
        final miniTop = tester.getRect(_miniPlayerStrip()).top;
        expect(tester.getRect(row).bottom, lessThanOrEqualTo(miniTop));
      });
    }

    for (final (name, viewport) in <(String, _Viewport)>[
      ('unfolded portrait', _duoPortrait),
      ('iPad split view 678 pt', _ipadSplitWide),
    ]) {
      _testApp('hero is at most 45 percent of the height: $name', (
        tester,
      ) async {
        await _pumpApp(tester, viewport);
        await _go(tester, AppRoutes.album('album-1'));

        final hero = tester.getRect(find.byType(FlexibleSpaceBar));
        expect(hero.height, lessThanOrEqualTo(viewport.size.height * 0.45 + 1));
      });
    }

    // The 220 px rail leaves the unfolded Duo landscape a 731 px pane, over
    // the 720 threshold: the wide header replaces the collapsing hero.
    _testApp('unfolded landscape pane gets the wide album header', (
      tester,
    ) async {
      await _pumpApp(tester, _duoLandscape);
      await _go(tester, AppRoutes.album('album-1'));
      expect(find.byType(FlexibleSpaceBar), findsNothing);
    });

    _testApp('desktop runtime keeps its own album header', (tester) async {
      await _pumpApp(tester, (
        size: const Size(1280, 800),
        padding: EdgeInsets.zero,
      ), desktopRuntime: true);
      await _go(tester, AppRoutes.album('album-1'));

      // The capped cover hero belongs to the mobile page only.
      expect(find.byType(FlexibleSpaceBar), findsNothing);
      expect(find.text('Moon Album 1'), findsWidgets);
    });

    for (final (name, viewport, hero) in <(String, _Viewport, double)>[
      ('phone 393x852', _phone, 393),
      ('Duo folded 466x678 (382 beside the strip)', _duoFolded, 382),
    ]) {
      _testApp('phones keep the square hero: $name', (tester) async {
        await _pumpApp(tester, viewport);
        await _go(tester, AppRoutes.album('album-1'));

        // The app bar also covers the status bar inset.
        expect(
          tester.getRect(find.byType(FlexibleSpaceBar)).height,
          hero + viewport.padding.top,
        );
      });
    }
  });

  group('I472 Back closes lyrics after a layout switch', () {
    // Each pair builds NowPlayingScreen at a different shell site, so the old
    // instance disposes after the new one registered its Back handler. The
    // iPad landscape pane is split now (always shows lyrics, no inline toggle),
    // so the phone to rail pair uses a rail window under the split breakpoint
    // (N0: Now Playing is window-wide, 871 px, standard).
    const switches = <(String, _Viewport, _Viewport)>[
      ('phone to landscape rail', _phone, _railStandard),
      ('landscape rail to phone', _ipadLandscape, _phone),
      ('phone to compact wide landscape', _phone, _phoneLandscape),
      ('compact wide landscape to phone', _phoneLandscape, _phone),
      ('folded to unfolded', _duoFolded, _railStandard),
    ];

    for (final (name, from, to) in switches) {
      _testApp('Back closes inline lyrics, not the player: $name', (
        tester,
      ) async {
        final container = await _pumpApp(tester, from);
        await _openNowPlaying(tester, container);
        // Back and forth, so every handler is registered and released twice.
        await _resize(tester, to);
        await _resize(tester, from);
        await _resize(tester, to);

        await tester.tap(find.byIcon(Icons.lyrics_outlined));
        await _settle(tester);
        expect(find.byIcon(Icons.lyrics), findsOneWidget);

        await tester.binding.handlePopRoute();
        await _settle(tester);

        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(find.byIcon(Icons.lyrics_outlined), findsOneWidget);

        await tester.binding.handlePopRoute();
        await _settle(tester);
        expect(container.read(playerSheetExpandedProvider), isFalse);
      });
    }
  });

  group('Now Playing backdrop behind the compact wide rail', () {
    final rail = find.byKey(const ValueKey<String>('compactWideRailSurface'));
    final backdrop = find.byKey(
      const ValueKey<String>('compactWideNowPlayingBackdrop'),
    );
    Color? railColor(WidgetTester tester) =>
        tester.widget<Material>(rail).color;

    _testApp('expanded: the rail is clear and the backdrop covers every edge', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _phoneLandscape);
      final collapsed = railColor(tester);
      expect(
        collapsed,
        Theme.of(tester.element(rail)).colorScheme.surfaceContainerLow,
      );
      expect(backdrop, findsNothing);

      await _openNowPlaying(tester, container);

      expect(railColor(tester)!.a, 0);
      expect(
        tester.getRect(backdrop),
        Offset.zero & _phoneLandscape.size,
        reason: 'under the left cutout strip, the rail and the right strip',
      );

      container.read(playerOverlayStackProvider.notifier).collapse();
      await _settle(tester, 20);

      expect(railColor(tester), collapsed);
      expect(backdrop, findsNothing);
    });

    _testApp('expanded: the pane paints no backdrop of its own', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _phoneLandscape);
      await _openNowPlaying(tester, container);

      // The shell layer's tint is the only one; the pane adds none.
      final tint = find.byKey(const ValueKey<String>('nowPlayingSurfaceTint'));
      expect(tint, findsOneWidget);
      expect(find.descendant(of: backdrop, matching: tint), findsOneWidget);
      final art = find.byKey(
        const ValueKey<String>('nowPlayingArtworkBackground'),
      );
      expect(
        find.descendant(of: backdrop, matching: art),
        findsNWidgets(tester.widgetList(art).length),
      );
      expect(tester.widgetList(art).length, lessThanOrEqualTo(1));
      // Only the shell layer paints the backdrop, at full opacity.
      final layer = tester.widget<Opacity>(
        find.ancestor(of: backdrop, matching: find.byType(Opacity)).first,
      );
      expect(layer.opacity, 1);
    });

    final pageOpacity = find.byKey(
      const ValueKey<String>('compactWidePageOpacity'),
    );

    _testApp('expanded: the page behind the pane is not painted, but alive', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _phoneLandscape);
      expect(tester.widget<Opacity>(pageOpacity).opacity, 1);
      final page = find.byType(Scaffold, skipOffstage: false);
      final state = tester.state(find.byType(Navigator).first);

      await _openNowPlaying(tester, container);

      expect(tester.widget<Opacity>(pageOpacity).opacity, 0);
      expect(page, findsWidgets, reason: 'page state and route stay alive');
      expect(tester.state(find.byType(Navigator).first), same(state));

      container.read(playerOverlayStackProvider.notifier).collapse();
      await _settle(tester, 20);
      expect(tester.widget<Opacity>(pageOpacity).opacity, 1);
    });

    _testApp('mid-drag: the page still paints under the opaque pane', (
      tester,
    ) async {
      await _pumpApp(tester, _phoneLandscape);
      final gesture = await tester.startGesture(const Offset(400, 380));
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.widget<Opacity>(pageOpacity).opacity, 1);
      await gesture.up();
      await _settle(tester, 20);
    });

    for (final (label, left, right) in <(String, double, double)>[
      ('left cutout', 40, 0),
      ('left cutout and right bar', 40, 48),
    ]) {
      _testApp('rail colour runs to the screen edge: $label', (tester) async {
        final viewport = (
          size: const Size(891, 411),
          padding: EdgeInsets.fromLTRB(left, 24, right, 0),
        );
        await _pumpApp(tester, viewport);

        final railRect = tester.getRect(rail);
        expect(railRect.left, 0);
        final icon = find.descendant(of: rail, matching: find.byType(Icon));
        expect(tester.getTopLeft(icon.first).dx, greaterThanOrEqualTo(left));
        // The page starts where the rail ends and still stops at the right
        // inset.
        final page = tester.getRect(pageOpacity);
        expect(page.left, railRect.right);
        expect(page.right, viewport.size.width - right);
      });
    }

    _testApp('mid-drag: rail between solid and clear, pane keeps its surface', (
      tester,
    ) async {
      final container = await _pumpApp(tester, _phoneLandscape);
      final solid = railColor(tester)!;
      final gesture = await tester.startGesture(const Offset(400, 380));
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump(const Duration(milliseconds: 16));
      final mid = railColor(tester)!;
      expect(mid.a, lessThan(solid.a));
      expect(mid.a, greaterThan(0));
      // The pane still paints its own surface (plus the shell layer's).
      final tints = find.byKey(const ValueKey<String>('nowPlayingSurfaceTint'));
      expect(tints, findsNWidgets(2));
      await gesture.up();
      await _settle(tester, 20);
      expect(container, isNotNull);
    });
  });

  // #758 P1: whatever owns the bottom screen edge consumes the bottom system
  // inset; nothing above it sees that inset a second time.
  group('#758 compact wide pane below the mini player strip', () {
    const cases = <(String, _Viewport)>[
      (
        'S2x gesture hint on',
        (size: Size(832, 384), padding: EdgeInsets.fromLTRB(30, 24, 0, 16)),
      ),
      (
        'S2x gesture hint off',
        (size: Size(832, 384), padding: EdgeInsets.fromLTRB(30, 24, 0, 0)),
      ),
      (
        'Pixel gesture',
        (size: Size(915, 412), padding: EdgeInsets.fromLTRB(0, 24, 0, 24)),
      ),
      (
        'three-button bar on the side, left cutout',
        (size: Size(891, 411), padding: EdgeInsets.fromLTRB(40, 24, 48, 0)),
      ),
      (
        'bottom bar 48',
        (size: Size(915, 412), padding: EdgeInsets.fromLTRB(0, 24, 0, 48)),
      ),
      (
        'iPhone landscape',
        (size: Size(852, 393), padding: EdgeInsets.fromLTRB(59, 0, 59, 21)),
      ),
      (
        'QHD smallest zoom',
        (size: Size(1040, 480), padding: EdgeInsets.fromLTRB(0, 24, 0, 24)),
      ),
      (
        '667x375 phone',
        (size: Size(667, 375), padding: EdgeInsets.fromLTRB(0, 24, 0, 16)),
      ),
    ];
    final strip = find.byKey(const ValueKey<String>('compactWideMiniPlayer'));

    void expectPaneInsetConsumed(
      WidgetTester tester,
      Type page,
      _Viewport viewport,
    ) {
      final context = tester.element(find.byType(page));
      expect(MediaQuery.paddingOf(context).bottom, 0, reason: '$page padding');
      expect(
        MediaQuery.viewPaddingOf(context).bottom,
        0,
        reason: '$page viewPadding',
      );
      // The strip is the one thing at the screen bottom: its height is its
      // base plus the inset, and the page ends at its top.
      final rect = tester.getRect(strip);
      final bottomInset = viewport.padding.bottom;
      expect(rect.bottom, viewport.size.height);
      expect(rect.height, greaterThan(bottomInset));
      expect(tester.getRect(find.byType(page)).bottom, rect.top);
      for (final button
          in find
              .descendant(of: strip, matching: find.byType(IconButton))
              .evaluate()) {
        expect(
          tester.getRect(find.byWidget(button.widget)).bottom,
          lessThanOrEqualTo(viewport.size.height - bottomInset),
        );
      }
    }

    // #758 P4: on a landscape phone the strip is the normal bar height plus
    // the bottom inset, and everything inside fits, also at large text.
    const stripCases = <(String, _Viewport)>[
      ...cases,
      (
        'car ultrawide',
        (size: Size(1280, 480), padding: EdgeInsets.only(bottom: 20)),
      ),
    ];
    for (final (name, viewport) in stripCases) {
      // The 667x375 nav rail already overflows at 2.0x text (not the strip).
      for (final scale in <double>[1, name.startsWith('667') ? 1.5 : 2]) {
        _testApp('$name: strip is kMiniPlayerHeight + inset at text $scale', (
          tester,
        ) async {
          await _pumpApp(tester, viewport, textScale: scale);
          expect(tester.takeException(), isNull);
          expect(
            tester.getRect(strip).height,
            kMiniPlayerHeight + viewport.padding.bottom,
          );
          for (final button
              in find
                  .descendant(of: strip, matching: find.byType(IconButton))
                  .evaluate()) {
            expect(
              tester.getSize(find.byWidget(button.widget)).shortestSide,
              greaterThanOrEqualTo(48),
            );
          }
        });
      }
    }

    for (final (name, viewport) in cases) {
      _testApp('$name: library and search see no bottom inset', (tester) async {
        await _pumpApp(tester, viewport, extraOverrides: _searchOverrides());
        await _go(tester, AppRoutes.librarySection('albums'));
        expect(tester.takeException(), isNull);
        expectPaneInsetConsumed(tester, LibraryScreen, viewport);
        expect(
          tester.getRect(find.byType(TabBarView)).bottom,
          tester.getRect(strip).top,
        );
        final page = tester.getRect(find.byType(LibraryScreen));
        expect(
          page.left,
          greaterThanOrEqualTo(
            tester
                .getRect(find.byKey(const ValueKey('compactRailNavTile-0')))
                .right,
          ),
        );
        expect(
          page.right,
          lessThanOrEqualTo(viewport.size.width - viewport.padding.right),
        );

        await _go(tester, AppRoutes.search);
        expect(tester.takeException(), isNull);
        expectPaneInsetConsumed(tester, SearchScreen, viewport);
        // Search's own SafeArea has nothing left to pad.
        final safeArea = find
            .descendant(
              of: find.byType(SearchScreen),
              matching: find.byType(SafeArea),
            )
            .first;
        final padding = tester.widget<Padding>(
          find.descendant(of: safeArea, matching: find.byType(Padding)).first,
        );
        expect(padding.padding.resolve(TextDirection.ltr).bottom, 0);
      });
    }

    // The inset stays consumed for the whole expand and collapse, including
    // the frames of the 280 ms slide where the reserve above is already 0.
    for (final (name, viewport) in cases.where(
      (c) => c.$2.padding.bottom > 0,
    )) {
      _testApp('$name: expanding and collapsing keeps the inset consumed', (
        tester,
      ) async {
        final container = await _pumpApp(tester, viewport);
        await _go(tester, AppRoutes.librarySection('albums'));
        final notifier = container.read(playerOverlayStackProvider.notifier);
        double bottom() =>
            MediaQuery.paddingOf(tester.element(find.byType(LibraryScreen)))
                .bottom;
        double viewBottom() =>
            MediaQuery.viewPaddingOf(tester.element(find.byType(LibraryScreen)))
                .bottom;

        notifier.expand();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(bottom(), 0, reason: 'mid expand');
        expect(viewBottom(), 0, reason: 'mid expand');
        await _settle(tester, 20);
        expect(bottom(), 0, reason: 'expanded');
        expect(viewBottom(), 0, reason: 'expanded');

        notifier.collapse();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(bottom(), 0, reason: 'mid collapse');
        await _settle(tester, 20);
        expect(bottom(), 0, reason: 'collapsed');
        expect(viewBottom(), 0, reason: 'collapsed');
        expect(tester.takeException(), isNull);
        expectPaneInsetConsumed(tester, LibraryScreen, viewport);
      });
    }

    // Nothing plays: the pane's own SafeArea pads by the real bottom inset
    // only. A phone no longer borrows the status bar height as a stand-in
    // for a bottom bar it does not have.
    for (final (name, viewport) in cases) {
      _testApp('$name: no player pads by the real inset only', (tester) async {
        await _pumpApp(tester, viewport, playback: null);
        await _go(tester, AppRoutes.librarySection('albums'));
        expect(tester.takeException(), isNull);
        expect(strip, findsNothing);
        expect(
          tester.getRect(find.byType(TabBarView)).bottom,
          viewport.size.height - viewport.padding.bottom,
        );
      });
    }

    // #758: the shell pads the row by the side insets itself, so the pane must
    // not see them again (a horizontal shelf would add them in its scroll axis).
    for (final (name, viewport) in <(String, _Viewport)>[
      (
        'left cutout',
        (size: Size(832, 384), padding: EdgeInsets.fromLTRB(34, 24, 0, 16)),
      ),
      (
        'left cutout, three-button bar on the right',
        (size: Size(891, 411), padding: EdgeInsets.fromLTRB(40, 24, 48, 0)),
      ),
    ]) {
      _testApp('#758 $name: Liked shelf adds no second side inset', (
        tester,
      ) async {
        await _pumpApp(tester, viewport);
        await _go(tester, AppRoutes.librarySection('liked'));
        tester.takeException();
        final shelf = find.byWidgetPredicate(
          (w) => w is ListView && w.scrollDirection == Axis.horizontal,
        );
        final firstItem = find
            .descendant(of: shelf.first, matching: find.byType(InkWell))
            .first;
        expect(
          tester.getRect(firstItem).left,
          closeTo(tester.getRect(shelf.first).left, 1),
          reason: 'first shelf item sits at the shelf start',
        );
        final context = tester.element(find.byType(LibraryScreen));
        expect(MediaQuery.paddingOf(context).left, 0, reason: 'pane left');
        expect(MediaQuery.paddingOf(context).right, 0, reason: 'pane right');
      });
    }

    _testApp('keyboard open over the Liked field: field stays on screen', (
      tester,
    ) async {
      const viewport = (
        size: Size(832, 384),
        padding: EdgeInsets.fromLTRB(30, 24, 0, 16),
      );
      await _pumpApp(tester, viewport);
      await _go(tester, AppRoutes.librarySection('liked'));
      await tester.tap(
        find.descendant(
          of: find.byType(LibraryToolbar),
          matching: find.byTooltip('Search'),
        ),
      );
      await _settle(tester, 5);
      tester.view.viewInsets = const FakeViewPadding(bottom: 200 * 3);
      await tester.pump();
      await _settle(tester, 5);
      // The Liked header overflows by 8 dp in the ~184 dp left above the
      // keyboard; that is the same with and without this change.
      tester.takeException();
      final field = find.byType(TextField).first;
      expect(tester.getRect(field).bottom, lessThanOrEqualTo(384));
      expect(tester.getRect(field).top, greaterThanOrEqualTo(0));
    });
  });

  group('600-839 is bottom tabs across a fold (S1a)', () {
    final region = find.byKey(const ValueKey<String>('touchRailRegion'));
    final compactTile = find.byKey(
      const ValueKey<String>('compactRailNavTile-0'),
    );

    _testApp('unfolding past 600 swaps the side strip for the bottom bar', (
      tester,
    ) async {
      await _pumpApp(tester, _duoFolded);
      expect(region, findsNothing);
      expect(compactTile, findsOne);
      expect(find.byType(NavigationBar), findsNothing);

      await _resize(tester, _duoPortrait);
      expect(tester.takeException(), isNull);
      expect(region, findsNothing);
      expect(compactTile, findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);

      await _resize(tester, _duoFolded);
      expect(tester.takeException(), isNull);
      expect(region, findsNothing);
      expect(compactTile, findsOne);
    });
  });

  // N3 E12 (pin, untagged; Decision 11): the real unfolded Duo (951x669, split)
  // keeps Now Playing open across folded <-> unfolded.
  testWidgets('N3 Duo folded <-> landscape switch keeps Now Playing open', (
    tester,
  ) async {
    final container = await _pumpApp(tester, _duoFolded);
    await _openNowPlaying(tester, container);
    for (final v in <_Viewport>[_duoLandscape, _duoFolded, _duoLandscape]) {
      await _resize(tester, v);
      expect(container.read(playerSheetExpandedProvider), isTrue);
      expect(tester.takeException(), isNull);
      if (identical(v, _duoLandscape)) {
        _expectNowPlayingControlsFit(tester, _duoLandscape);
      }
    }
  });
}
