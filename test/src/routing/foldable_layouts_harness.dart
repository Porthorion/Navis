// Foldable and tablet layout fixes (issue #410, I27). The whole app is pumped
// at the sizes of the iPhone Duo (466x678 folded, 669x951 and 951x669
// unfolded) and of an iPad split view.
import 'dart:async';

import 'package:navis/src/features/player/data/waveform/waveform_providers.dart'
    show WaveformGate, waveformGateProvider;
import 'package:audio_service/audio_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/navis_database.dart';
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
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/features/search/domain/deezer_search_boost.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/scrobble_dispatch_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../helpers/reachability_fakes.dart';
import '../../helpers/test_database.dart';
import '../../helpers/test_theme.dart';

class FlStaticLibrarySync extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncIfStale() async => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncNow({
    bool allowMeteredBroadOverride = false,
  }) async => const LibrarySyncState.idle();
}

class FlNoopScrobble extends ScrobbleDispatchController {
  @override
  int build() => 0;
}

class FlIdleDownloads extends Fake implements DownloadService {
  @override
  Stream<DownloadFolderProblem?> get folderChanges => Stream.value(null);

  @override
  Stream<DownloadFolderProblem> get folderNotices => const Stream.empty();
}

/// Covers never load, and the real manager's database is never opened.
class FlNoCacheManager extends Fake implements CacheManager {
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

class FlStaticBindings extends DesktopShortcutBindingsNotifier {
  @override
  Map<DesktopCommandAction, DesktopShortcutBinding?> build() =>
      defaultDesktopShortcutBindings();
}

const flPlaying = PlaybackSnapshot(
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

typedef FlViewport = ({Size size, EdgeInsets padding});

// iPhone Duo: the folded cover with the status strip on its right edge, and
// the two unfolded orientations.
const flDuoFolded = (
  size: Size(466, 678),
  padding: EdgeInsets.fromLTRB(0, 0, 84, 34),
);
const flDuoPortrait = (
  size: Size(669, 951),
  padding: EdgeInsets.only(bottom: 34),
);
const flDuoLandscape = (
  size: Size(951, 669),
  padding: EdgeInsets.only(bottom: 21),
);
// A 10" Android tablet landscape: window-wide Now Playing is 1280 px wide.
const flTabletLandscape = (size: Size(1280, 800), padding: EdgeInsets.zero);
// The Duo's measured home-indicator band (34) instead of the 21 above.
const flDuoLandscapeBand = (
  size: Size(951, 669),
  padding: EdgeInsets.only(bottom: 34),
);
// A rail window just under the 920 px split breakpoint: Now Playing, now
// window-wide (N0), keeps the standard layout with its inline lyrics toggle.
const flRailStandard = (
  size: Size(871, 669),
  padding: EdgeInsets.only(bottom: 21),
);
// Unfolded landscape with the status strip on the right (I27b): the rail was
// 270 + 84 wide. The bottom inset is the measured home indicator band.
const flDuoLandscapeStrip = (
  size: Size(951, 669),
  padding: EdgeInsets.fromLTRB(0, 0, 84, 34),
);
// A left notch or strip: the rail's background still runs to the screen edge.
const flDuoLandscapeNotch = (
  size: Size(951, 669),
  padding: EdgeInsets.fromLTRB(48, 0, 0, 34),
);
const flPhone = (
  size: Size(393, 852),
  padding: EdgeInsets.only(top: 59, bottom: 34),
);
const flPhoneLandscape = (
  size: Size(844, 390),
  padding: EdgeInsets.fromLTRB(47, 0, 47, 21),
);
// Short landscape phones (I28): iPhone SE, a notched iPhone mini/X, and the
// Duo cover rotated with the status strip on a long edge.
const flPhoneSE = (size: Size(667, 375), padding: EdgeInsets.zero);
const flPhoneMiniNotch = (
  size: Size(812, 375),
  padding: EdgeInsets.fromLTRB(44, 0, 44, 21),
);
const flPhoneLandscapeLarge = (
  size: Size(932, 430),
  padding: EdgeInsets.fromLTRB(59, 0, 59, 21),
);
const flDuoCoverLandscapeBottomStrip = (
  size: Size(678, 466),
  padding: EdgeInsets.only(bottom: 118),
);
const flDuoCoverLandscapeTopStrip = (
  size: Size(678, 466),
  padding: EdgeInsets.only(top: 84, bottom: 34),
);
// A narrow portrait phone: the Now Playing transport row is 302 dp wide.
const flPhoneNarrowPortrait = (
  size: Size(350, 740),
  padding: EdgeInsets.only(top: 47, bottom: 34),
);
// On the rail-fit boundary: 500 - 34 - 44 = 422 < 436 with the home indicator,
// 456 without it (the keyboard drops padding.bottom, not viewPadding.bottom).
const flPhoneBoundary = (
  size: Size(700, 500),
  padding: EdgeInsets.only(bottom: 34),
);
// iPad landscape with the rail: the Now Playing pane is 944 and 1100 wide.
const flIpadLandscape = (
  size: Size(1024, 768),
  padding: EdgeInsets.only(bottom: 20),
);
const flIpadLandscapeLarge = (
  size: Size(1180, 820),
  padding: EdgeInsets.only(bottom: 20),
);
const flIpadSplitNarrow = (
  size: Size(507, 768),
  padding: EdgeInsets.only(bottom: 20),
);
const flIpadSplitWide = (
  size: Size(678, 1024),
  padding: EdgeInsets.only(bottom: 20),
);

const flArtistNames = <String>[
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

Album flAlbum(int i) => Album(
  id: 'album-$i',
  name: 'Moon Album $i',
  artist: flArtistNames[i % flArtistNames.length],
  artistId: 'artist-${i % flArtistNames.length}',
  songCount: 12,
  year: 2000 + i,
  coverArt: 'cover-$i',
);

Future<NavisDatabase> flSeed() async {
  final db = createTestDatabase();
  for (var a = 0; a < flArtistNames.length; a++) {
    await db
        .into(db.artistsTable)
        .insert(
          ArtistsTableCompanion.insert(
            id: 'artist-$a',
            name: flArtistNames[a],
            albumCount: const Value(3),
            starred: a < 10
                ? Value(DateTime(2026, 3, 1 + a))
                : const Value.absent(),
          ),
        );
  }
  for (var i = 0; i < 40; i++) {
    final album = flAlbum(i);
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

List<Override> flOverrides(
  NavisDatabase db,
  PlaybackSnapshot? playback, {
  bool desktopRuntime = false,
  List<InternetRadioStation> radioStations = const <InternetRadioStation>[],
}) => <Override>[
  navisDatabaseProvider.overrideWithValue(db),
  // Home's Radio shelf reads these; a failing fetch would leave a retry timer.
  radioStationsProvider.overrideWith((ref) async => radioStations),
  downloadServiceProvider.overrideWith((ref) => FlIdleDownloads()),
  coverArtCacheManagerProvider.overrideWithValue(FlNoCacheManager()),
  onboardingVersionProvider.overrideWithValue(
    const AsyncData(currentOnboardingVersion),
  ),
  changelogToShowProvider.overrideWith((ref) async => null),
  integrationsNoticeVisibleProvider.overrideWithValue(false),
  initialSyncRequiredProvider.overrideWithValue(const AsyncData(false)),
  desktopPresentationRuntimeProvider.overrideWithValue(desktopRuntime),
  networkTypeProvider.overrideWithValue(NetworkType.wifi),
  // The waveform seek bar is covered by its own tests: keep the plain line.
  waveformGateProvider.overrideWithValue(
    const WaveformGate(eligible: false, casting: false),
  ),
  desktopShortcutBindingsProvider.overrideWith(FlStaticBindings.new),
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
  librarySyncControllerProvider.overrideWith(FlStaticLibrarySync.new),
  homeRecentlyPlayedProvider.overrideWithValue(
    const AsyncData(<SongsTableData>[]),
  ),
  homeRecentlyAddedProvider.overrideWithValue(
    AsyncData(<Album>[for (var i = 0; i < 10; i++) flAlbum(i)]),
  ),
  homeFrequentAlbumsProvider.overrideWithValue(
    AsyncData(<Album>[for (var i = 10; i < 20; i++) flAlbum(i)]),
  ),
  homeRandomAlbumsProvider.overrideWithValue(
    AsyncData(<Album>[for (var i = 20; i < 30; i++) flAlbum(i)]),
  ),
  listenBrainzDiscoverStreamProvider.overrideWithValue(
    const AsyncData(<ListenBrainzDiscoverPlaylist>[]),
  ),
  artistInfoProvider.overrideWith((ref, artistId) async => null),
  scrobbleDispatchControllerProvider.overrideWith(FlNoopScrobble.new),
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

void flSetView(WidgetTester tester, FlViewport viewport) {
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

Future<void> flSettle(WidgetTester tester, [int frames = 12]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Pumps the whole app at [viewport]; a null [playback] leaves the player idle.
Future<ProviderContainer> flPumpApp(
  WidgetTester tester,
  FlViewport viewport, {
  PlaybackSnapshot? playback = flPlaying,
  double textScale = 1,
  bool desktopRuntime = false,
  List<InternetRadioStation> radioStations = const <InternetRadioStation>[],
  List<Override> extraOverrides = const <Override>[],
}) async {
  flSetView(tester, viewport);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  final db = (await tester.runAsync(flSeed))!;
  final container = ProviderContainer(
    overrides: <Override>[
      ...flOverrides(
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
  await flSettle(tester, 20);
  // The first frame is the sign-in route; its redirect needs a navigation.
  await flGo(tester, AppRoutes.home);
  return container;
}

Future<void> flGo(WidgetTester tester, String location) async {
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(location);
  await flSettle(tester, 15);
}

Future<void> flResize(WidgetTester tester, FlViewport viewport) async {
  flSetView(tester, viewport);
  await tester.pump();
  await flSettle(tester, 20);
}

/// The vertical scrollable with the longest extent: the page's own list.
ScrollableState flPageScrollable(WidgetTester tester) {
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
Finder flMiniPlayerStrip() => find
    .ancestor(
      of: find.byIcon(Icons.pause_rounded),
      matching: find.byType(InkWell),
    )
    .last;

Future<void> flOpenNowPlaying(
  WidgetTester tester,
  ProviderContainer container,
) async {
  container.read(playerOverlayStackProvider.notifier).expand();
  await flSettle(tester, 20);
}

/// The transport and the four actions are on screen, above the system inset.
///
/// [allActions] false (the compact-wide landscape shell, which N2a leaves
/// alone) checks Pause and the Queue action only.
void flExpectNowPlayingControlsFit(
  WidgetTester tester,
  FlViewport viewport, {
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
Key? flFirstVisibleCard(WidgetTester tester, Type card) {
  final viewport = flPageViewportRect(tester);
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

Rect flPageViewportRect(WidgetTester tester) => tester.getRect(
  find.byElementPredicate((e) => e == flPageScrollable(tester).context),
);

/// The card [key] of type [card] sits in the first row the page list shows:
/// its row starts at the top edge, or is cut off by it when nothing moved.
/// With [atTop], it sits [top] below the edge (a letter header's padding).
void flExpectInFirstRow(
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
  final viewport = flPageViewportRect(tester);
  expect(rect.bottom, greaterThan(viewport.top + 1), reason: reason);
  expect(rect.top, lessThan(viewport.top + rect.height), reason: reason);
  if (atTop) {
    expect(rect.top - viewport.top, closeTo(top, 1), reason: reason);
  }
}

void flTestApp(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    }
  });
}

final flTopResults = <SearchTopResult>[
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

List<Override> flSearchOverrides() => <Override>[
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
        topResults: flTopResults,
      ),
    ),
  ),
];

/// Lines a paragraph is laid out on: the distinct tops of its selection boxes.
int flLineCount(RenderParagraph paragraph) => paragraph
    .getBoxesForSelection(
      TextSelection(
        baseOffset: 0,
        extentOffset: paragraph.text.toPlainText().length,
      ),
    )
    .map((box) => box.top.round())
    .toSet()
    .length;
