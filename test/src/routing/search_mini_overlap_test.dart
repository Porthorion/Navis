// Owner bug: the Floating mini player covers the phone Search field.
// Harness copied from dock_scroll_under_test.dart (private there).
import 'dart:async';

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

import '../../helpers/reachability_fakes.dart';
import '../../helpers/test_database.dart';
import '../../helpers/test_theme.dart';

import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';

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

List<Override> _overrides(
  NavisDatabase db,
  PlaybackSnapshot? playback, {
  bool desktopRuntime = false,
  String miniPlayerStyle = 'floating',
  Stream<PlaybackSnapshot>? playbackStream,
}) => <Override>[
  navisDatabaseProvider.overrideWithValue(db),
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
  homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
  homeFrequentAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
  homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
  listenBrainzDiscoverStreamProvider.overrideWithValue(
    const AsyncData(<ListenBrainzDiscoverPlaylist>[]),
  ),
  artistInfoProvider.overrideWith((ref, artistId) async => null),
  scrobbleDispatchControllerProvider.overrideWith(_NoopScrobble.new),
  playbackSnapshotProvider.overrideWith(
    (ref) =>
        playbackStream ??
        (playback == null
            ? Stream<PlaybackSnapshot>.value(const PlaybackSnapshot.idle())
            : Stream.value(playback)),
  ),
  lyricsProvider.overrideWith(
    (ref, songId) async => const LyricsResolution(
      lyrics: LyricsList(),
      source: LyricsSource.serverPlain,
      instrumental: false,
    ),
  ),
  appSettingsProvider.overrideWithValue(
    AsyncData(
      const AppSettingsModel.defaults().copyWith(
        miniPlayerStyle: miniPlayerStyle,
      ),
    ),
  ),
  showPlaylistsPageProvider.overrideWithValue(true),
  showArtistsPageProvider.overrideWithValue(true),
  showRadioPageProvider.overrideWithValue(true),
];

const _ratio = 3.0;

/// Pumps the whole app; a null [playback] leaves the player idle.
Future<ProviderContainer> _pump(
  WidgetTester tester,
  Size size, {
  EdgeInsets padding = EdgeInsets.zero,
  double gestureBottom = 0,
  double keyboard = 0,
  PlaybackSnapshot? playback = _playing,
  String style = 'floating',
  bool desktopRuntime = false,
  bool reduceMotion = false,
  Stream<PlaybackSnapshot>? playbackStream,
}) async {
  tester.view.devicePixelRatio = _ratio;
  tester.view.physicalSize = size * _ratio;
  _setInsets(tester, padding, keyboard);
  tester.view.systemGestureInsets = FakeViewPadding(
    bottom: gestureBottom * _ratio,
  );
  if (reduceMotion) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
  }
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  });
  final db = createTestDatabase();
  final container = ProviderContainer(
    overrides: <Override>[
      ..._overrides(
        db,
        playback,
        desktopRuntime: desktopRuntime,
        miniPlayerStyle: style,
        playbackStream: playbackStream,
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
  await _settle(tester, 20);
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(AppRoutes.home);
  await _settle(tester, 15);
  return container;
}

/// The keyboard zeroes `padding.bottom`; `viewPadding` stays.
void _setInsets(WidgetTester tester, EdgeInsets padding, double keyboard) {
  FakeViewPadding fake(EdgeInsets e) => FakeViewPadding(
    left: e.left * _ratio,
    top: e.top * _ratio,
    right: e.right * _ratio,
    bottom: e.bottom * _ratio,
  );
  tester.view.viewPadding = fake(padding);
  tester.view.padding = fake(
    keyboard > 0 ? padding.copyWith(bottom: 0) : padding,
  );
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard * _ratio);
}

Future<void> _settle(WidgetTester tester, [int frames = 12]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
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

Future<void> _openSearch(WidgetTester tester) async {
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(AppRoutes.search);
  await _settle(tester, 15);
}

/// The visible mini player: the floating/compact card, or the docked strip.
Rect _miniPlayer(WidgetTester tester) {
  final card = find.byType(MiniDockCard);
  if (card.evaluate().isNotEmpty) return tester.getRect(card.first);
  return tester.getRect(
    find
        .byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_MiniPlayerStrip',
        )
        .first,
  );
}

void main() {
  const homeBar = EdgeInsets.only(bottom: 34);

  for (final (label, size, padding) in <(String, Size, EdgeInsets)>[
    ('phone 390x844', const Size(390, 844), homeBar),
    ('tablet 1280x800', const Size(1280, 800), EdgeInsets.zero),
  ]) {
    for (final style in <String>['floating', 'compact', 'docked']) {
      for (final keyboard in <double>[0, 300]) {
        _testApp('$label $style keyboard=${keyboard.toInt()}: '
            'search field clear of the mini player', (tester) async {
          await _pump(tester, size, padding: padding, style: style);
          await _openSearch(tester);
          if (keyboard > 0) {
            _setInsets(tester, padding, keyboard);
            await tester.pump();
            await _settle(tester, 8);
          }
          final field = tester.getRect(find.byType(TextField).first);
          final mini = _miniPlayer(tester);
          expect(
            field.overlaps(mini),
            isFalse,
            reason: 'field $field vs mini player $mini',
          );
          if (keyboard > 0) {
            expect(field.bottom, lessThanOrEqualTo(size.height - keyboard));
          }
        });
      }
    }
  }

  // Docked reserve: the strip must be exactly the 64 px the shell reserves,
  // also at large text, or the player grows upward over the page.
  for (final scale in <double>[1, 2]) {
    for (final keyboard in <double>[0, 260]) {
      _testApp('phone 320x568 docked text $scale keyboard=${keyboard.toInt()}: '
          'strip fits its reserve, search field clear', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        const padding = EdgeInsets.only(top: 24);
        await _pump(
          tester,
          const Size(320, 568),
          padding: padding,
          style: 'docked',
        );
        await _openSearch(tester);
        if (keyboard > 0) {
          _setInsets(tester, padding, keyboard);
          await tester.pump();
          await _settle(tester, 8);
        }
        final mini = _miniPlayer(tester);
        final reserve = tester.getRect(
          find.byKey(const ValueKey<String>('bottomNavPlayerReserve')),
        );
        expect(
          mini.height,
          reserve.height,
          reason: 'strip $mini reserve $reserve',
        );
        expect(mini.height, 64);
        final field = tester.getRect(find.byType(TextField).first);
        expect(
          field.overlaps(mini),
          isFalse,
          reason: 'field $field mini $mini',
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
}
