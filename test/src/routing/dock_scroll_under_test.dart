// Page content scrolls under the floating mini-player dock (S2d phase 1).
import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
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

import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/common_widgets/nav_bar_style.dart';
import 'package:navis/src/routing/shell_nav_bar.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/features/search/presentation/search_screen.dart';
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
  String navBarStyle = 'capsule',
  bool navHideOnScroll = false,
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
  appSettingsProvider.overrideWithValue(
    AsyncData(
      const AppSettingsModel.defaults().copyWith(
        miniPlayerStyle: miniPlayerStyle,
        navBarStyle: navBarStyle,
        navHideOnScroll: navHideOnScroll,
      ),
    ),
  ),
  showPlaylistsPageProvider.overrideWithValue(true),
  showArtistsPageProvider.overrideWithValue(true),
  showRadioPageProvider.overrideWithValue(true),
];

const _ratio = 3.0;
const _veilKey = ValueKey<String>('dockScrollUnderVeil');

/// Pumps the whole app; a null [playback] leaves the player idle.
Future<ProviderContainer> _pump(
  WidgetTester tester,
  Size size, {
  EdgeInsets padding = EdgeInsets.zero,
  double gestureBottom = 0,
  double keyboard = 0,
  PlaybackSnapshot? playback = _playing,
  String style = 'floating',
  String navStyle = 'capsule',
  bool desktopRuntime = false,
  bool reduceMotion = false,
  bool accessibleNavigation = false,
  bool hideOnScroll = false,
  Stream<PlaybackSnapshot>? playbackStream,
}) async {
  tester.view.devicePixelRatio = _ratio;
  tester.view.physicalSize = size * _ratio;
  _setInsets(tester, padding, keyboard);
  tester.view.systemGestureInsets = FakeViewPadding(
    bottom: gestureBottom * _ratio,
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
  final container = ProviderContainer(
    // Failed providers would otherwise leave a retry back-off timer.
    retry: (_, _) => null,
    overrides: <Override>[
      ..._overrides(
        db,
        playback,
        desktopRuntime: desktopRuntime,
        miniPlayerStyle: style,
        navBarStyle: navStyle,
        navHideOnScroll: hideOnScroll,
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
      // Lets the shell debounce timers run out.
      await tester.pump(const Duration(seconds: 2));
    }
  });
}

BuildContext _page(WidgetTester tester) =>
    tester.element(find.byType(HomeScreen).first);

double _padBottom(WidgetTester tester) =>
    MediaQuery.paddingOf(_page(tester)).bottom;

/// The phone capsule's slot over a [gesture] inset: the bar the page runs
/// behind, on top of the dock slot.
double _capsule(double gesture) =>
    navBarGeometry(NavBarStyle.capsule, gestureInset: gesture).slotHeight;

double _slot(String style, {double floor = 0, double? paneWidth}) =>
    miniDockGeometry(
      MiniDockStyle.fromKey(style),
      gestureFloor: floor,
      paneWidth: paneWidth,
    ).slotHeight;

Matcher _near(Rect r) => isA<Rect>().having(
  (x) =>
      (x.left - r.left).abs() +
      (x.top - r.top).abs() +
      (x.right - r.right).abs() +
      (x.bottom - r.bottom).abs(),
  'distance to $r',
  lessThanOrEqualTo(0.5),
);

Rect _rectOfElement(WidgetTester tester, Object e) =>
    tester.getRect(find.byElementPredicate((x) => x == e));

Finder _card() => find
    .ancestor(
      of: find.byIcon(Icons.pause_rounded),
      matching: find.byType(InkWell),
    )
    .last;

/// Pushes a full-page list on the branch navigator, as a pushed detail page
/// does. `inList` is a context inside its null-padding `ListView`.
Future<BuildContext> _pushProbe(WidgetTester tester, {List<int>? taps}) async {
  late BuildContext inList;
  Navigator.of(_page(tester)).push(
    MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        body: ListView(
          children: <Widget>[
            Builder(
              builder: (context) {
                inList = context;
                return const SizedBox(height: 48, child: Text('probe'));
              },
            ),
            for (var i = 0; i < 30; i++)
              ListTile(title: Text('row $i'), onTap: () => taps?.add(i)),
          ],
        ),
      ),
    ),
  );
  await _settle(tester, 8);
  return inList;
}

Future<void> _openSheet(
  WidgetTester tester,
  BuildContext context, {
  bool root = false,
}) async {
  unawaited(
    showNavisModalSheet<void>(
      context: context,
      useRootNavigator: root,
      builder: (_) => const Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ListTile(title: Text('first action')),
          ListTile(title: Text('last action')),
        ],
      ),
    ),
  );
  await _settle(tester, 8);
}

void main() {
  const phone = Size(390, 844);
  const homeBar = EdgeInsets.only(bottom: 34);

  group('inset: pages read the dock slot as padding.bottom (a)', () {
    // (name, size, padding, gesture, style, desktop, playing, expected slot)
    final cases =
        <(String, Size, EdgeInsets, double, String, bool, bool, double)>[
          (
            'floating 390x844',
            phone,
            homeBar,
            0,
            'floating',
            false,
            true,
            _capsule(34) + _slot('floating'),
          ),
          (
            'compact 390x844',
            phone,
            homeBar,
            0,
            'compact',
            false,
            true,
            _capsule(34) + _slot('compact'),
          ),
          // 14 = max(48, 24) - viewPadding.bottom 34
          (
            'side strip, gesture inset 48',
            const Size(466, 678),
            const EdgeInsets.fromLTRB(0, 0, 84, 34),
            48,
            'floating',
            false,
            true,
            _slot('floating', floor: 14),
          ),
          (
            'short window 568x320',
            const Size(568, 320),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _capsule(0) + _slot('floating'),
          ),
          ('docked 390x844', phone, homeBar, 0, 'docked', false, true, 0),
          (
            'tablet 700x1000',
            const Size(700, 1000),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 700),
          ),
          (
            'ipad 834x1194',
            const Size(834, 1194),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 834),
          ),
          (
            'ipad compact 834x1194',
            const Size(834, 1194),
            EdgeInsets.zero,
            0,
            'compact',
            false,
            true,
            _slot('compact', paneWidth: 834),
          ),
          (
            'ipad docked 834x1194',
            const Size(834, 1194),
            EdgeInsets.zero,
            0,
            'docked',
            false,
            true,
            0,
          ),
          (
            'rail 1194x834',
            const Size(1194, 834),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 1194),
          ),
          (
            'rail 1376x1032',
            const Size(1376, 1032),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 1376),
          ),
          (
            'rail 1024x768',
            const Size(1024, 768),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 1024),
          ),
          (
            'rail 1032x1376',
            const Size(1032, 1376),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 1032),
          ),
          (
            'rail compact 1194x834',
            const Size(1194, 834),
            EdgeInsets.zero,
            0,
            'compact',
            false,
            true,
            _slot('compact', paneWidth: 1194),
          ),
          (
            'rail docked 1194x834',
            const Size(1194, 834),
            EdgeInsets.zero,
            0,
            'docked',
            false,
            true,
            0,
          ),
          (
            'phone-class rail 900x500',
            const Size(900, 500),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            _slot('floating', paneWidth: 900),
          ),
          (
            'compact-wide 844x390',
            const Size(844, 390),
            EdgeInsets.zero,
            0,
            'floating',
            false,
            true,
            0,
          ),
          (
            'desktop 1280x800',
            const Size(1280, 800),
            EdgeInsets.zero,
            0,
            'floating',
            true,
            true,
            0,
          ),
          (
            'no playback 390x844',
            phone,
            homeBar,
            0,
            'floating',
            false,
            false,
            _capsule(34),
          ),
        ];
    for (final c in cases) {
      _testApp(c.$1, (tester) async {
        await _pump(
          tester,
          c.$2,
          padding: c.$3,
          gestureBottom: c.$4,
          style: c.$5,
          desktopRuntime: c.$6,
          playback: c.$7 ? _playing : null,
        );
        expect(tester.takeException(), isNull);
        expect(_padBottom(tester), c.$8);
        final viewPad = MediaQuery.viewPaddingOf(_page(tester)).bottom;
        expect(viewPad, c.$8, reason: 'viewPadding follows');
      });
    }

    for (final (label, size, padding, gesture)
        in <(String, Size, EdgeInsets, double)>[
          ('bottom tabs', phone, homeBar, 0),
          (
            'side strip',
            const Size(466, 678),
            const EdgeInsets.fromLTRB(0, 0, 84, 34),
            48,
          ),
        ]) {
      _testApp('keyboard open folds the inset to 0 ($label) (d)', (
        tester,
      ) async {
        await _pump(tester, size, padding: padding, gestureBottom: gesture);
        final before = _padBottom(tester);
        expect(before, greaterThan(0));
        _setInsets(tester, padding, 300);
        await tester.pump();
        await _settle(tester, 8);
        // The mini player folds with the keyboard, so its slot goes too.
        expect(_padBottom(tester), 0);
        expect(MediaQuery.viewPaddingOf(_page(tester)).bottom, 0);
        // And returns once the keyboard has been gone for a moment.
        _setInsets(tester, padding, 0);
        await tester.pump();
        await _settle(tester, 8);
        expect(_padBottom(tester), before);
      });
    }
  });

  group('layout (b)', () {
    for (final style in ['floating', 'compact']) {
      _testApp('$style: page runs behind the navigation bar', (tester) async {
        await _pump(tester, phone, padding: homeBar, style: style);
        final page = tester.getRect(find.byType(HomeScreen).first);
        expect(page.bottom, 844);
        expect(
          tester
              .getSize(find.byKey(const ValueKey('bottomNavPlayerReserve')))
              .height,
          0,
        );
      });
    }

    _testApp('docked: page ends at the reserve', (tester) async {
      await _pump(tester, phone, padding: homeBar, style: 'docked');
      final page = tester.getRect(find.byType(HomeScreen).first);
      final reserve = tester.getRect(
        find.byKey(const ValueKey('bottomNavPlayerReserve')),
      );
      expect(reserve.height, 64);
      expect(page.bottom, reserve.top);
    });
  });

  group('nav bar styles: pages run under the bar (#1325)', () {
    const gesture = 34.0;
    double navSlot(WidgetTester t) =>
        t.getSize(find.byType(ShellNavBar)).height;
    final dockSlot = _slot('floating');

    for (final style in NavBarStyle.values) {
      _testApp('${style.name}: one bar of the geometry height, page reads '
          'bar + dock as its bottom padding', (tester) async {
        await _pump(tester, phone, padding: homeBar, navStyle: style.name);
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(
          navSlot(tester),
          navBarGeometry(style, gestureInset: gesture).slotHeight,
        );
        expect(_padBottom(tester), navSlot(tester) + dockSlot);
        // The page runs behind the bar to the screen edge.
        expect(tester.getRect(find.byType(HomeScreen).first).bottom, 844);
      });

      _testApp('${style.name}: the last list row scrolls fully clear of the '
          'bar and the dock', (tester) async {
        await _pump(tester, phone, padding: homeBar, navStyle: style.name);
        await _pushProbe(tester);
        final list = find.byType(ListView).last;
        await tester.drag(list, const Offset(0, -6000));
        await _settle(tester, 6);
        final last = tester.getRect(find.text('row 29'));
        expect(
          last.bottom,
          lessThanOrEqualTo(
            tester.getTopLeft(find.byType(ShellNavBar)).dy - dockSlot,
          ),
        );
      });
    }

    _testApp('capsule: content is hit-testable beside the capsule', (
      tester,
    ) async {
      await _pump(tester, phone, padding: homeBar);
      final capsule = tester.getRect(find.byType(NavigationBar));
      final probe = Offset(4, capsule.center.dy);
      final hits = tester.hitTestOnBinding(probe).path.map((e) => e.target);
      expect(capsule.left, 12);
      // A scrollable of the page is under the pointer, not the bar's ink.
      expect(
        hits.any((r) => r.runtimeType.toString() == '_RenderScrollSemantics'),
        isTrue,
      );
    });

    for (final style in NavBarStyle.values) {
      _testApp('${style.name}: Search bottom card sits above the bar', (
        tester,
      ) async {
        await _pump(tester, phone, padding: homeBar, navStyle: style.name);
        GoRouter.of(_page(tester)).go(AppRoutes.search);
        await _settle(tester, 12);
        final frame = DockFrame.maybeOf(
          tester.element(find.byType(SearchScreen).first),
        )!;
        final g = miniDockGeometry(MiniDockStyle.floating);
        expect(frame.bottom, g.bottom + navSlot(tester));
      });
    }

    _testApp('tablet portrait keeps the bottom bar: page ends above it', (
      tester,
    ) async {
      await _pump(tester, const Size(700, 1000), navStyle: 'slim');
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(
        bar.labelBehavior,
        NavigationDestinationLabelBehavior.onlyShowSelected,
      );
      expect(
        tester.getRect(find.byType(HomeScreen).first).bottom,
        tester.getTopLeft(find.byType(NavigationBar)).dy,
      );
    });
  });

  group('keyboard and Hide on Scroll hide the nav bar (#1325)', () {
    const screen = 844.0;
    double navTop(WidgetTester t) => t.getTopLeft(find.byType(ShellNavBar)).dy;
    bool hidden(WidgetTester t) => navTop(t) >= screen - 0.5;
    bool shown(WidgetTester t) =>
        navTop(t) <=
        screen - navBarGeometry(NavBarStyle.iconOnly).slotHeight + 0.5;
    // The nearest IgnorePointer / ExcludeSemantics above the bar is the
    // reveal's.
    bool ignored(WidgetTester t) => t
        .widget<IgnorePointer>(
          find
              .ancestor(
                of: find.byType(ShellNavBar),
                matching: find.byType(IgnorePointer),
              )
              .first,
        )
        .ignoring;
    bool excluded(WidgetTester t) => t
        .widget<ExcludeSemantics>(
          find
              .ancestor(
                of: find.byType(ShellNavBar),
                matching: find.byType(ExcludeSemantics),
              )
              .first,
        )
        .excluding;

    Future<Finder> probe(WidgetTester tester) async {
      await _pushProbe(tester);
      return find.byType(ListView).last;
    }

    // Finger up: the page scrolls down, content goes up.
    Future<void> scrollDown(WidgetTester t, Finder list) async {
      await t.drag(list, const Offset(0, -300));
      await _settle(t, 6);
    }

    Future<void> scrollUp(WidgetTester t, Finder list) async {
      await t.drag(list, const Offset(0, 120));
      await _settle(t, 6);
    }

    for (final style in NavBarStyle.values) {
      _testApp('${style.name}: keyboard up hides the bar and the pill, the '
          'Search field stays put', (tester) async {
        await _pump(tester, phone, padding: homeBar, navStyle: style.name);
        GoRouter.of(_page(tester)).go(AppRoutes.search);
        await _settle(tester, 12);
        expect(shown(tester), isTrue);
        expect(ignored(tester), isFalse);
        _setInsets(tester, homeBar, 300);
        await tester.pump();
        await _settle(tester, 8);
        final field = tester.getRect(find.byType(TextField).first);
        expect(hidden(tester), isTrue);
        expect(ignored(tester), isTrue);
        expect(excluded(tester), isTrue);
        expect(
          tester
              .widget<AnimatedOpacity>(
                find.byKey(const ValueKey('miniKeyboardFold')),
              )
              .opacity,
          0,
        );
        await _settle(tester, 8);
        expect(tester.getRect(find.byType(TextField).first), field);
        _setInsets(tester, homeBar, 0);
        await tester.pump();
        await _settle(tester, 8);
        expect(shown(tester), isTrue);
        expect(ignored(tester), isFalse);
      });

      _testApp('${style.name}: Hide on Scroll off never hides', (tester) async {
        await _pump(tester, phone, padding: homeBar, navStyle: style.name);
        final list = await probe(tester);
        await scrollDown(tester, list);
        expect(shown(tester), isTrue);
      });

      _testApp('${style.name}: Hide on Scroll on: scroll down hides, up '
          'restores, layout untouched', (tester) async {
        await _pump(
          tester,
          phone,
          padding: homeBar,
          navStyle: style.name,
          hideOnScroll: true,
        );
        final inset = _padBottom(tester);
        final list = await probe(tester);
        final size = tester.getSize(find.byType(ShellNavBar));
        await scrollDown(tester, list);
        expect(hidden(tester), isTrue);
        expect(ignored(tester), isTrue);
        expect(excluded(tester), isTrue);
        // Paint only: nothing is laid out again.
        await _settle(tester, 2);
        expect(
          MediaQuery.paddingOf(tester.element(find.byType(ListView).last))
              .bottom,
          inset,
        );
        expect(tester.getSize(find.byType(ShellNavBar)), size);
        await scrollUp(tester, list);
        expect(shown(tester), isTrue);
        expect(ignored(tester), isFalse);
      });
    }

    _testApp('the pill drops to the gesture floor and stays tappable', (
      tester,
    ) async {
      final container = await _pump(
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
      );
      final list = await probe(tester);
      final before = tester.getRect(_card());
      final slot = tester.getSize(find.byType(ShellNavBar)).height;
      await scrollDown(tester, list);
      final after = tester.getRect(_card());
      expect(after.bottom - before.bottom, closeTo(slot, 0.5));
      expect(after.bottom, closeTo(screen - 8, 0.5));
      await tester.tapAt(after.centerLeft + const Offset(120, 0));
      await _settle(tester, 8);
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    _testApp('a horizontal shelf drag does nothing', (tester) async {
      await _pump(tester, phone, padding: homeBar, hideOnScroll: true);
      Navigator.of(_page(tester)).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: Column(
              children: <Widget>[
                SizedBox(
                  height: 100,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: <Widget>[
                      for (var i = 0; i < 20; i++)
                        SizedBox(width: 120, child: Text('shelf $i')),
                    ],
                  ),
                ),
                Expanded(child: ListView(children: const <Widget>[])),
              ],
            ),
          ),
        ),
      );
      await _settle(tester, 8);
      await tester.drag(find.text('shelf 1'), const Offset(-300, 0));
      await _settle(tester, 6);
      expect(shown(tester), isTrue);
    });

    _testApp('a tab switch restores the bar', (tester) async {
      await _pump(tester, phone, padding: homeBar, hideOnScroll: true);
      final router = GoRouter.of(_page(tester));
      final list = await probe(tester);
      await scrollDown(tester, list);
      expect(hidden(tester), isTrue);
      router.go(AppRoutes.search);
      await _settle(tester, 12);
      expect(shown(tester), isTrue);
    });

    _testApp('a route push and pop restore the bar', (tester) async {
      await _pump(tester, phone, padding: homeBar, hideOnScroll: true);
      final router = GoRouter.of(_page(tester));
      final list = await probe(tester);
      await scrollDown(tester, list);
      expect(hidden(tester), isTrue);
      unawaited(router.push(AppRoutes.settings));
      await _settle(tester, 12);
      expect(shown(tester), isTrue);
      // Hidden again on the pushed page, then the pop shows the bar.
      final pushed = find.byType(ListView).last;
      await scrollDown(tester, pushed);
      router.pop();
      await _settle(tester, 12);
      expect(shown(tester), isTrue);
    });

    _testApp('expanding the player restores the bar', (tester) async {
      final container = await _pump(
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
      );
      final list = await probe(tester);
      await scrollDown(tester, list);
      expect(hidden(tester), isTrue);
      container.read(playerOverlayStackProvider.notifier).expand();
      await _settle(tester, 8);
      container.read(playerOverlayStackProvider.notifier).collapse();
      await _settle(tester, 8);
      expect(shown(tester), isTrue);
    });

    _testApp('reaching the top of the page restores the bar', (tester) async {
      await _pump(tester, phone, padding: homeBar, hideOnScroll: true);
      final list = await probe(tester);
      await scrollDown(tester, list);
      expect(hidden(tester), isTrue);
      await tester.drag(list, const Offset(0, 3000));
      await _settle(tester, 6);
      expect(shown(tester), isTrue);
    });

    _testApp('reduced motion hides at once, otherwise it eases', (
      tester,
    ) async {
      await _pump(
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
        reduceMotion: true,
      );
      final list = await probe(tester);
      await tester.drag(list, const Offset(0, -300));
      await tester.pump();
      expect(hidden(tester), isTrue);
    });

    _testApp('motion on: the first frame of the hide is not hidden yet', (
      tester,
    ) async {
      await _pump(tester, phone, padding: homeBar, hideOnScroll: true);
      final list = await probe(tester);
      await tester.drag(list, const Offset(0, -300));
      await tester.pump();
      expect(hidden(tester), isFalse);
      await _settle(tester, 4);
      expect(hidden(tester), isTrue);
    });

    _testApp('with screen-reader navigation the bar never hides', (
      tester,
    ) async {
      await _pump(
        tester,
        phone,
        padding: homeBar,
        hideOnScroll: true,
        accessibleNavigation: true,
      );
      final list = await probe(tester);
      await scrollDown(tester, list);
      expect(shown(tester), isTrue);
    });
  });

  group('a hidden bar comes back when Hide on Scroll stops applying', () {
    const screen = 844.0;
    double navTop(WidgetTester t) => t.getTopLeft(find.byType(ShellNavBar)).dy;

    _testApp('TalkBack turning on shows a hidden bar', (tester) async {
      await _pump(tester, phone, padding: homeBar, hideOnScroll: true);
      await _pushProbe(tester);
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await _settle(tester, 6);
      expect(navTop(tester), greaterThanOrEqualTo(screen - 0.5));
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      await _settle(tester, 8);
      expect(navTop(tester), lessThan(screen - 20));
    });

    _testApp('the tablet gate dropping the style shows the bar again', (
      tester,
    ) async {
      await _pump(tester, phone, padding: homeBar, hideOnScroll: true);
      await _pushProbe(tester);
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await _settle(tester, 6);
      expect(navTop(tester), greaterThanOrEqualTo(screen - 0.5));
      tester.view.physicalSize = const Size(700, 1000) * _ratio;
      await _settle(tester, 8);
      tester.view.physicalSize = phone * _ratio;
      await _settle(tester, 8);
      expect(navTop(tester), lessThan(screen - 20));
    });
  });

  group('reserve animation when a track arrives', () {
    double reserve(WidgetTester tester) => tester
        .getSize(find.byKey(const ValueKey('bottomNavPlayerReserve')))
        .height;

    Future<StreamController<PlaybackSnapshot>> pumpIdle(
      WidgetTester tester,
      String style, {
      bool reduceMotion = false,
    }) async {
      final controller = StreamController<PlaybackSnapshot>();
      addTearDown(controller.close);
      controller.add(const PlaybackSnapshot.idle());
      await _pump(
        tester,
        phone,
        padding: homeBar,
        style: style,
        reduceMotion: reduceMotion,
        playbackStream: controller.stream,
      );
      expect(reserve(tester), 0);
      return controller;
    }

    _testApp('docked: the reserve grows over 260 ms', (tester) async {
      final controller = await pumpIdle(tester, 'docked');
      controller.add(_playing);
      // Two frames to deliver the track and start the animation.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      await tester.pump(const Duration(milliseconds: 30));
      expect(reserve(tester), inExclusiveRange(0, 64));
      await tester.pump(const Duration(milliseconds: 150));
      expect(reserve(tester), inExclusiveRange(0, 64));
      await tester.pump(const Duration(milliseconds: 100));
      expect(reserve(tester), 64);
    });

    _testApp('docked with reduced motion: the reserve is instant', (
      tester,
    ) async {
      final controller = await pumpIdle(tester, 'docked', reduceMotion: true);
      controller.add(_playing);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      expect(reserve(tester), 64);
    });

    for (final style in ['floating', 'compact']) {
      _testApp('$style: the reserve stays 0', (tester) async {
        final controller = await pumpIdle(tester, style);
        controller.add(_playing);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 60));
          expect(reserve(tester), 0);
        }
        expect(
          _padBottom(tester),
          tester.getSize(find.byType(ShellNavBar)).height + _slot(style),
        );
      });
    }
  });

  group('veil (c)', () {
    _testApp(
      'floating: veil is slot tall, opaque at rest, fades with the sheet',
      (tester) async {
        final container = await _pump(tester, phone, padding: homeBar);
        final veil = find.byKey(_veilKey);
        expect(veil, findsOneWidget);
        expect(tester.getSize(veil).height, _slot('floating'));
        double opacity() => tester
            .widget<Opacity>(
              find.descendant(of: veil, matching: find.byType(Opacity)).last,
            )
            .opacity;
        expect(opacity(), 1);
        container.read(playerOverlayStackProvider.notifier).expand();
        await _settle(tester, 15);
        expect(opacity(), 0);
      },
    );

    for (final (label, style, playing) in <(String, String, bool)>[
      ('docked', 'docked', true),
      ('no playback', 'floating', false),
    ]) {
      _testApp('$label: no veil', (tester) async {
        await _pump(
          tester,
          phone,
          padding: homeBar,
          style: style,
          playback: playing ? _playing : null,
        );
        expect(find.byKey(_veilKey), findsNothing);
      });
    }

    _testApp('reduce motion: the veil arrives without a fade', (tester) async {
      await _pump(tester, phone, padding: homeBar, reduceMotion: true);
      final fade = tester.widget<TweenAnimationBuilder<double>>(
        find.descendant(
          of: find.byKey(_veilKey),
          matching: find.byType(TweenAnimationBuilder<double>),
        ),
      );
      expect(fade.duration, Duration.zero);
    });
  });

  // SM2 P2: the veil is a page-colour halo around the card, not a band.
  group('halo (SM2 P2)', () {
    const halo = ValueKey<String>('dockHalo');

    for (final style in <String>['floating', 'compact']) {
      _testApp('$style: the halo hugs the card, the gap under it is solid, '
          'no gradient', (tester) async {
        await _pump(tester, phone, padding: homeBar, style: style);
        final card = tester.getRect(find.byType(MiniDockCard).first);
        final box = tester.widget<DecoratedBox>(find.byKey(halo));
        expect(tester.getRect(find.byKey(halo)), _near(card));
        final decoration = box.decoration as BoxDecoration;
        final shadow = decoration.boxShadow!.single;
        expect(shadow, dockHaloShadow(_page(tester)));
        expect(shadow.spreadRadius, kDockHalo.spread);
        expect(shadow.blurRadius, kDockHalo.blur);
        expect(decoration.borderRadius, isNotNull);
        final strip = tester.getRect(
          find.descendant(
            of: find.byKey(_veilKey),
            matching: find.byType(ColoredBox),
          ),
        );
        expect(strip.left, 0);
        expect(strip.width, 390);
        expect(strip.top, closeTo(card.bottom, 0.5));
        expect(strip.height, 8);
        expect(
          find.descendant(
            of: find.byKey(_veilKey),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  (w.decoration as BoxDecoration).gradient != null,
            ),
          ),
          findsNothing,
        );
      });
    }

    _testApp('the slot absorbs, the halo above the card does not', (
      tester,
    ) async {
      await _pump(tester, phone, padding: homeBar);
      final taps = <int>[];
      await _pushProbe(tester, taps: taps);
      final card = tester.getRect(find.byType(MiniDockCard).first);
      // A row just above the card, inside the halo's reach, stays tappable.
      await tester.tapAt(Offset(195, card.top - 24));
      await tester.tapAt(Offset(195, card.top - 8));
      expect(taps, hasLength(2));
      // The slot (4 px above the card) still absorbs.
      await tester.tapAt(Offset(195, card.top - 2));
      expect(taps, hasLength(2));
      // The 12 px side margins of the slot still absorb.
      await tester.tapAt(Offset(6, card.center.dy));
      expect(taps, hasLength(2));
    });

    _testApp('tablet floating 834x1194: the halo hugs the 72 px card', (
      tester,
    ) async {
      await _pump(tester, const Size(834, 1194));
      final card = tester.getRect(find.byType(MiniDockCard).first);
      expect(card.height, 72);
      expect(tester.getRect(find.byKey(halo)), _near(card));
    });
  });

  group('modal sheets lift above the slot (e)', () {
    _testApp(
      'floating: content ends at the slot top; the surface does not move',
      (tester) async {
        await _pump(tester, phone, padding: homeBar);
        final inList = await _pushProbe(tester);
        expect(
          MediaQuery.paddingOf(inList).bottom,
          0,
          reason: 'the null-padding ListView consumed the caller padding',
        );
        final navigator = Navigator.of(inList);
        expect(navigator, isNot(Navigator.of(inList, rootNavigator: true)));
        await _openSheet(tester, inList);
        final navBottom = _rectOfElement(
          tester,
          navigator.context as Element,
        ).bottom;
        expect(
          tester.getRect(find.text('last action')).bottom,
          lessThanOrEqualTo(navBottom - _slot('floating')),
        );
        expect(tester.getRect(find.byType(BottomSheet)).bottom, navBottom);
      },
    );

    _testApp('tablet floating 834x1194: content ends at the slot top', (
      tester,
    ) async {
      await _pump(tester, const Size(834, 1194));
      final inList = await _pushProbe(tester);
      await _openSheet(tester, inList);
      final navBottom = _rectOfElement(
        tester,
        Navigator.of(inList).context as Element,
      ).bottom;
      expect(
        tester.getRect(find.text('last action')).bottom,
        lessThanOrEqualTo(navBottom - _slot('floating', paneWidth: 834)),
      );
      expect(tester.getRect(find.byType(BottomSheet)).bottom, navBottom);
    });

    for (final (label, size, style, desktop) in <(String, Size, String, bool)>[
      ('docked', phone, 'docked', false),
      ('tablet docked', const Size(700, 1000), 'docked', false),
      ('desktop', const Size(1280, 800), 'floating', true),
    ]) {
      _testApp('$label: no extra padding', (tester) async {
        await _pump(tester, size, style: style, desktopRuntime: desktop);
        final inList = await _pushProbe(tester);
        await _openSheet(tester, inList);
        final navBottom = _rectOfElement(
          tester,
          Navigator.of(inList).context as Element,
        ).bottom;
        expect(
          tester.getRect(find.text('last action')).bottom,
          lessThanOrEqualTo(navBottom),
        );
        expect(
          navBottom - tester.getRect(find.text('last action')).bottom,
          lessThan(24),
          reason: 'only the tile padding, no slot',
        );
      });
    }

    _testApp('useRootNavigator: true gets none either', (tester) async {
      await _pump(tester, phone, padding: homeBar);
      final inList = await _pushProbe(tester);
      await _openSheet(tester, inList, root: true);
      expect(
        844 - tester.getRect(find.text('last action')).bottom,
        lessThan(24),
      );
    });

    _testApp('keyboard open: card folded, sheet above the keyboard', (
      tester,
    ) async {
      await _pump(tester, phone, padding: homeBar);
      final inList = await _pushProbe(tester);
      _setInsets(tester, homeBar, 300);
      await tester.pump();
      await _settle(tester, 8);
      await _openSheet(tester, inList);
      // The card is folded away: the sheet only has to clear the keyboard.
      expect(
        tester.getRect(find.text('last action')).bottom,
        lessThanOrEqualTo(844 - 300),
      );
    });
  });

  group('veil absorbs the gaps around the card (f)', () {
    _testApp(
      'a tap in the side and top gap misses the page row; a drag expands',
      (tester) async {
        final container = await _pump(tester, phone, padding: homeBar);
        final taps = <int>[];
        await _pushProbe(tester, taps: taps);
        final card = tester.getRect(_card());
        for (final gap in <Offset>[
          Offset(card.left - 6, card.center.dy),
          Offset(card.center.dx, card.top - 2),
        ]) {
          final rowUnder = find
              .byType(ListTile)
              .evaluate()
              .any((e) => _rectOfElement(tester, e).contains(gap));
          expect(rowUnder, isTrue, reason: 'a page row sits under $gap');
          await tester.tapAt(gap);
          await tester.pump();
          expect(taps, isEmpty, reason: 'tap at $gap');
          expect(container.read(playerOverlayStackProvider), isEmpty);
        }
        await tester.flingFrom(
          Offset(card.left - 6, card.center.dy),
          const Offset(0, -120),
          1500,
        );
        await _settle(tester, 10);
        expect(container.read(playerOverlayStackProvider), isNotEmpty);
      },
    );
  });

  group('toasts rest 8 dp above the dock (NT1)', () {
    final pill = find.byKey(const ValueKey<String>('appNoticePill'));

    Future<void> notice(WidgetTester tester) async {
      AppNoticeScope.maybeOf(_page(tester))!
          .show(message: 'Saved', duration: const Duration(seconds: 30));
      await _settle(tester, 6);
    }

    for (final style in <String>['floating', 'compact', 'docked']) {
      _testApp('$style: 8 above the dock', (tester) async {
        await _pump(tester, phone, padding: homeBar, style: style);
        await notice(tester);
        expect(tester.getRect(pill).bottom, tester.getRect(_card()).top - 8);
      });
    }

    for (final size in const <Size>[Size(834, 1194), Size(1032, 1376)]) {
      _testApp('${size.width.toInt()}x${size.height.toInt()}: centred on the '
          'window', (tester) async {
        await _pump(tester, size);
        await notice(tester);
        expect(tester.getCenter(pill).dx, closeTo(size.width / 2, 1));
      });
    }

    _testApp('no song: 8 above the navigation bar', (tester) async {
      await _pump(tester, phone, padding: homeBar, playback: null);
      await notice(tester);
      expect(
        tester.getRect(pill).bottom,
        tester.getRect(find.byType(NavigationBar)).top - 8,
      );
    });

    _testApp('keyboard open: still 8 above the card, above the keyboard', (
      tester,
    ) async {
      await _pump(tester, phone, keyboard: 300);
      await notice(tester);
      final card = tester.getRect(_card());
      expect(tester.getRect(pill).bottom, card.top - 8);
      expect(tester.getRect(pill).bottom, lessThan(844 - 300));
    });

    _testApp('expanded player: the toast is anchored at the top', (
      tester,
    ) async {
      final container = await _pump(tester, phone, padding: homeBar);
      container.read(playerOverlayStackProvider.notifier).expand();
      await _settle(tester, 8);
      await notice(tester);
      expect(tester.getRect(pill).top, lessThan(100));
    });
  });
}
