// Shared shell harness for the dock tests: the whole app on a phone-sized
// view with a scripted playback snapshot and settings.
import 'package:navis/src/features/settings/domain/flat_areas.dart';

import 'dart:async';

import 'package:navis/src/features/player/data/waveform/waveform_providers.dart'
    show WaveformGate, waveformGateProvider;
import 'package:audio_service/audio_service.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/api/models/models.dart';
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
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/scrobble_dispatch_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/src/utils/connectivity.dart';

import 'reachability_fakes.dart';
import 'test_database.dart';
import 'test_theme.dart';

import 'package:navis/src/features/settings/domain/app_settings.dart';

class StaticLibrarySync extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncIfStale() async => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncNow({
    bool allowMeteredBroadOverride = false,
  }) async => const LibrarySyncState.idle();
}

class NoopScrobble extends ScrobbleDispatchController {
  @override
  int build() => 0;
}

class IdleDownloads extends Fake implements DownloadService {
  @override
  Stream<DownloadFolderProblem?> get folderChanges => Stream.value(null);

  @override
  Stream<DownloadFolderProblem> get folderNotices => const Stream.empty();
}

/// Covers never load, and the real manager's database is never opened.
class NoCacheManager extends Fake implements CacheManager {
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

class StaticBindings extends DesktopShortcutBindingsNotifier {
  @override
  Map<DesktopCommandAction, DesktopShortcutBinding?> build() =>
      defaultDesktopShortcutBindings();
}

const dockPlaying = PlaybackSnapshot(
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

List<Override> dockOverrides(
  NavisDatabase db,
  PlaybackSnapshot? playback, {
  bool desktopRuntime = false,
  String miniPlayerStyle = 'floating',
  String navBarStyle = 'floating',
  bool navHideOnScroll = false,
  String playerSeparation = 'none',
  String navLabels = 'labels',
  String shape = 'rounded',
  String themeMode = 'dark',
  Stream<PlaybackSnapshot>? playbackStream,
  bool storedSettings = false,
  FlatAreas? flat,
}) => <Override>[
  navisDatabaseProvider.overrideWithValue(db),
  downloadServiceProvider.overrideWith((ref) => IdleDownloads()),
  coverArtCacheManagerProvider.overrideWithValue(NoCacheManager()),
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
  nativeNetworkMeteredProvider.overrideWith((ref) async => true),
  desktopShortcutBindingsProvider.overrideWith(StaticBindings.new),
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
  librarySyncControllerProvider.overrideWith(StaticLibrarySync.new),
  homeRecentlyPlayedProvider.overrideWithValue(
    const AsyncData(<SongsTableData>[]),
  ),
  homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
  homeFrequentAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
  homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
  listenBrainzDiscoverStreamProvider.overrideWithValue(
    const AsyncData(<ListenBrainzDiscoverPlaylist>[]),
  ),
  artistInfoProvider.overrideWith((ref, artistId) async => null),
  scrobbleDispatchControllerProvider.overrideWith(NoopScrobble.new),
  playbackSnapshotProvider.overrideWith(
    (ref) => playbackStream != null
        ? playbackStream
        : playback == null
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
  if (!storedSettings)
    appSettingsProvider.overrideWithValue(
      AsyncData(
        const AppSettingsModel.defaults().copyWith(
          miniPlayerStyle: miniPlayerStyle,
          navBarStyle: navBarStyle,
          navHideOnScroll: navHideOnScroll,
          playerSeparation: playerSeparation,
          floatingNavLabels: navLabels,
          miniPlayerArtShape: shape,
          themeMode: themeMode,
          flatSurfaces: flat != null,
          flatAreas: flat ?? const FlatAreas(),
        ),
      ),
    ),
  showPlaylistsPageProvider.overrideWithValue(true),
  showArtistsPageProvider.overrideWithValue(true),
  showRadioPageProvider.overrideWithValue(true),
];

const dockRatio = 3.0;
const dockVeilKey = ValueKey<String>('dockScrollUnderVeil');

/// Pumps the whole app; a null [playback] leaves the player idle.
Future<ProviderContainer> pumpDockShell(
  WidgetTester tester,
  Size size, {
  EdgeInsets padding = EdgeInsets.zero,
  double gestureBottom = 0,
  double keyboard = 0,
  PlaybackSnapshot? playback = dockPlaying,
  String style = 'floating',
  String navStyle = 'floating',
  bool desktopRuntime = false,
  bool reduceMotion = false,
  bool accessibleNavigation = false,
  bool hideOnScroll = false,
  String separation = 'none',
  String navLabels = 'labels',
  String shape = 'rounded',
  String themeMode = 'dark',
  Stream<PlaybackSnapshot>? playbackStream,
  // Reads settings through the real repository; only [style] and [navStyle]
  // are written to it.
  bool storedSettings = false,
  FlatAreas? flat,
}) async {
  tester.view.devicePixelRatio = dockRatio;
  tester.view.physicalSize = size * dockRatio;
  setDockInsets(tester, padding, keyboard);
  tester.view.systemGestureInsets = FakeViewPadding(
    bottom: gestureBottom * dockRatio,
  );
  if (reduceMotion || accessibleNavigation) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        FakeAccessibilityFeatures(
          disableAnimations: reduceMotion,
          accessibleNavigation: accessibleNavigation,
        );
  }
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });
  final db = createTestDatabase();
  if (storedSettings) {
    await tester.runAsync(() async {
      await db.appSettingsDao.getSettings();
      await db.appSettingsDao.updateMiniPlayerStyle(style);
      await db.appSettingsDao.updateNavBarStyle(navStyle);
    });
  }
  final container = ProviderContainer(
    // Failed providers would otherwise leave a retry back-off timer.
    retry: (_, _) => null,
    overrides: <Override>[
      ...dockOverrides(
        db,
        playback,
        desktopRuntime: desktopRuntime,
        miniPlayerStyle: style,
        navBarStyle: navStyle,
        navHideOnScroll: hideOnScroll,
        playerSeparation: separation,
        navLabels: navLabels,
        shape: shape,
        themeMode: themeMode,
        playbackStream: playbackStream,
        storedSettings: storedSettings,
        flat: flat,
      ),
    ],
  );
  addTearDown(() async {
    container.dispose();
    await db.close();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: testNavisApp),
  );
  await settleDock(tester, 20);
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(AppRoutes.home);
  await settleDock(tester, 15);
  return container;
}

/// The keyboard zeroes `padding.bottom`; `viewPadding` stays.
void setDockInsets(WidgetTester tester, EdgeInsets padding, double keyboard) {
  FakeViewPadding fake(EdgeInsets e) => FakeViewPadding(
    left: e.left * dockRatio,
    top: e.top * dockRatio,
    right: e.right * dockRatio,
    bottom: e.bottom * dockRatio,
  );
  tester.view.viewPadding = fake(padding);
  tester.view.padding = fake(
    keyboard > 0 ? padding.copyWith(bottom: 0) : padding,
  );
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard * dockRatio);
}

Future<void> settleDock(WidgetTester tester, [int frames = 12]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void testDockApp(String name, Future<void> Function(WidgetTester tester) body) {
  testWidgets(name, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      // Lets the shell debounce timers run out.
      await tester.pump(const Duration(seconds: 2));
    }
  });
}
