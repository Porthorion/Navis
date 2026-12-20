// Owner bug: the Floating mini player covers the phone Search field.
// Harness copied from dock_scroll_under_test.dart (private there).
import 'dart:async';

import 'package:navis/src/features/player/data/waveform/waveform_providers.dart'
    show WaveformGate, waveformGateProvider;
import 'package:audio_service/audio_service.dart';
import 'package:flutter/rendering.dart' show RenderAnimatedOpacity;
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

import 'package:navis/src/common_widgets/dock_inset.dart';
import 'package:navis/src/common_widgets/empty_state.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';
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
  String themeMode = 'dark',
  Stream<PlaybackSnapshot>? playbackStream,
  Stream<AppSettingsModel>? settingsStream,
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
  // The waveform seek bar is covered by its own tests: keep the plain line.
  waveformGateProvider.overrideWithValue(
    const WaveformGate(eligible: false, casting: false),
  ),
  nativeNetworkMeteredProvider.overrideWith((ref) async => true),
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
  if (settingsStream != null)
    appSettingsProvider.overrideWith((ref) => settingsStream)
  else
    appSettingsProvider.overrideWithValue(
      AsyncData(
        const AppSettingsModel.defaults().copyWith(
          miniPlayerStyle: miniPlayerStyle,
          // Floating or Compact + the capsule is ONE merged object (#1325,
          // #1389); this file is about the one-dock page card, so those cards
          // run over the slim bar, the two-object split.
          navBarStyle: miniPlayerStyle == 'docked' ? 'capsule' : 'slim',
          themeMode: themeMode,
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
  String themeMode = 'dark',
  bool desktopRuntime = false,
  bool reduceMotion = false,
  Stream<PlaybackSnapshot>? playbackStream,
  Stream<AppSettingsModel>? settingsStream,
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
    // The unmocked HTTP 400s fail a few providers; Riverpod's default retry
    // would leave a back-off timer (3.2 s and doubling) after the test.
    retry: (_, _) => null,
    overrides: <Override>[
      ..._overrides(
        db,
        playback,
        desktopRuntime: desktopRuntime,
        miniPlayerStyle: style,
        themeMode: themeMode,
        playbackStream: playbackStream,
        settingsStream: settingsStream,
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
      // Lets the shell's debounce timers run out.
      await tester.pump(const Duration(seconds: 2));
    }
  });
}

Future<void> _openSearch(WidgetTester tester) async {
  GoRouter.of(tester.element(find.byType(Scaffold).first)).go(AppRoutes.search);
  await _settle(tester, 15);
}

final _strip = find.byWidgetPredicate(
  (w) => w.runtimeType.toString() == '_MiniPlayerStrip',
);

/// The visible mini player: the floating/compact card inside the strip (the
/// page may draw its own [MiniDockCard]), or the docked strip.
Rect _miniPlayer(WidgetTester tester) {
  final card = find.descendant(of: _strip, matching: find.byType(MiniDockCard));
  if (card.evaluate().isNotEmpty) return tester.getRect(card.first);
  return tester.getRect(_strip.first);
}

/// The shell's fold around the mini player: its live opacity and whether it
/// takes hits.
({double opacity, bool ignoring}) _fold(WidgetTester tester) {
  final fold = find.byKey(const ValueKey<String>('miniKeyboardFold'));
  final ignore = tester.widget<IgnorePointer>(
    find.descendant(of: fold, matching: find.byType(IgnorePointer)).first,
  );
  return (
    opacity: tester.renderObject<RenderAnimatedOpacity>(fold).opacity.value,
    ignoring: ignore.ignoring,
  );
}

Material _miniMaterial(WidgetTester tester) => tester.widget<Material>(
  find
      .descendant(
        of: find.descendant(of: _strip, matching: find.byType(MiniDockCard)),
        matching: find.byType(Material),
      )
      .first,
);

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
          if (keyboard > 0 && size.width < 600) {
            // The keyboard folds the mini player: the field may sit where the
            // card is, and the card takes neither hits nor semantics.
            expect(_fold(tester), (opacity: 0.0, ignoring: true));
            expect(field.bottom, lessThanOrEqualTo(size.height - keyboard));
          } else {
            if (keyboard > 0) {
              expect(field.bottom, lessThanOrEqualTo(size.height - keyboard));
            }
            expect(
              field.overlaps(mini),
              isFalse,
              reason: 'field $field vs mini player $mini',
            );
            if (size.width < 600) {
              expect(_fold(tester), (opacity: 1.0, ignoring: false));
            }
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
        final field = tester.getRect(find.byType(TextField).first);
        if (keyboard > 0) {
          // Folded: the strip hides and its reserve is gone.
          expect(reserve.height, 0);
          expect(_fold(tester).opacity, 0);
        } else {
          expect(
            mini.height,
            reserve.height,
            reason: 'strip $mini reserve $reserve',
          );
          expect(mini.height, 64);
          expect(
            field.overlaps(mini),
            isFalse,
            reason: 'field $field mini $mini',
          );
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  // S-M1 P1: the keyboard folds the mini player on every page, with the
  // shell's own timing: faded on ordinary pages, instant on merged routes.
  for (final style in <String>['floating', 'compact', 'docked']) {
    _testApp('phone 390x844 $style Home: keyboard folds the mini player, '
        'dock slot and reserve go to 0, unfold waits 100 ms', (tester) async {
      await _pump(tester, const Size(390, 844), padding: homeBar, style: style);
      final reserve = find.byKey(
        const ValueKey<String>('bottomNavPlayerReserve'),
      );
      expect(_fold(tester).opacity, 1);
      _setInsets(tester, homeBar, 300);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      // Faded, not instant, off a merged route.
      expect(_fold(tester).opacity, inExclusiveRange(0, 1));
      await _settle(tester, 8);
      expect(_fold(tester), (opacity: 0.0, ignoring: true));
      expect(tester.getSize(reserve).height, 0);
      expect(
        MediaQuery.paddingOf(tester.element(find.byType(Scrollable).first))
            .bottom,
        0,
      );
      // Closing: still folded 50 ms later, unfolded after the delay.
      _setInsets(tester, homeBar, 0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_fold(tester).ignoring, isTrue);
      // A flicker back inside the delay keeps it folded.
      _setInsets(tester, homeBar, 300);
      await tester.pump();
      _setInsets(tester, homeBar, 0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(_fold(tester).ignoring, isTrue);
      await _settle(tester, 8);
      expect(_fold(tester), (opacity: 1.0, ignoring: false));
      if (style == 'docked') expect(tester.getSize(reserve).height, 64);
    });
  }

  _testApp('phone 390x844 Search: focus and text survive the fold', (
    tester,
  ) async {
    await _pump(tester, const Size(390, 844), padding: homeBar);
    await _openSearch(tester);
    final field = find.byType(TextField).first;
    await tester.tap(field);
    await tester.enterText(field, 'abc');
    await tester.pump();
    EditableTextState editable() => tester.state<EditableTextState>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    final before = editable();
    for (final kb in <double>[300, 0, 300]) {
      _setInsets(tester, homeBar, kb);
      await tester.pump();
      await _settle(tester, 6);
      expect(editable(), same(before));
      expect(before.widget.focusNode.hasFocus, isTrue);
      expect(before.widget.controller.text, 'abc');
    }
  });

  // The merged-route plumbing: transparent mini card, hidden veil, DockFrame.
  for (final style in <String>['floating', 'compact']) {
    for (final route in <String>[
      AppRoutes.settings,
      AppRoutes.search,
      AppRoutes.downloadsManage,
    ]) {
      _testApp('phone 390x844 $style $route merged: transparent mini card, '
          'veil hidden, DockFrame band, instant keyboard fold', (tester) async {
        await _pump(
          tester,
          const Size(390, 844),
          padding: homeBar,
          style: style,
        );
        GoRouter.of(tester.element(find.byType(Scaffold).first)).go(route);
        await _settle(tester, 15);
        DockFrame frame() =>
            DockFrame.maybeOf(tester.element(find.byType(Scrollable).first))!;
        final geometry = miniDockGeometry(MiniDockStyle.fromKey(style));
        expect(frame().miniHeight, geometry.cardHeight);
        expect(frame().side, geometry.side);
        expect(_miniMaterial(tester).type, MaterialType.transparency);
        expect(
          tester
              .widget<AnimatedOpacity>(
                find.byKey(const ValueKey<String>('dockVeilHide')),
              )
              .opacity,
          0,
        );
        _setInsets(tester, homeBar, 300);
        await tester.pump();
        // Instant: gone on the first frame, band closed.
        expect(_fold(tester), (opacity: 0.0, ignoring: true));
        expect(frame().miniHeight, 0);
        _setInsets(tester, homeBar, 0);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(_fold(tester).opacity, 0);
        expect(frame().miniHeight, 0);
        await _settle(tester, 6);
        expect(frame().miniHeight, geometry.cardHeight);
        // Off the merged routes the seam is gone again.
        GoRouter.of(tester.element(find.byType(Scaffold).first))
            .go(AppRoutes.home);
        await _settle(tester, 15);
        expect(_miniMaterial(tester).type, MaterialType.canvas);
        expect(_miniMaterial(tester).elevation, 3);
        expect(frame().miniHeight, 0);
        expect(
          tester
              .widget<AnimatedOpacity>(
                find.byKey(const ValueKey<String>('dockVeilHide')),
              )
              .opacity,
          1,
        );
      });
    }
  }

  final pageCard = find.byKey(const ValueKey<String>('dockFieldCard'));

  // S-M1 P2: the page draws the one card, the shell's transparent mini card
  // sits exactly in its band.
  for (final style in <String>['floating', 'compact']) {
    for (final route in <String>[
      AppRoutes.settings,
      AppRoutes.search,
      AppRoutes.downloadsManage,
    ]) {
      _testApp('phone 390x844 $style $route: one card holds field and mini '
          'player', (tester) async {
        await _pump(
          tester,
          const Size(390, 844),
          padding: homeBar,
          style: style,
        );
        GoRouter.of(tester.element(find.byType(Scaffold).first)).go(route);
        await _settle(tester, 15);
        expect(pageCard, findsOneWidget);
        final card = tester.getRect(pageCard);
        final mini = _miniPlayer(tester);
        final geometry = miniDockGeometry(MiniDockStyle.fromKey(style));
        expect(card.left, closeTo(geometry.side, 1));
        expect(card.right, closeTo(390 - geometry.side, 1));
        expect(card.bottom, closeTo(mini.bottom, 1));
        expect(
          card.contains(tester.getRect(find.byType(TextField).first).center),
          isTrue,
        );
        expect(card.top, lessThan(mini.top));
        expect(card.left, closeTo(mini.left, 1));
        expect(card.right, closeTo(mini.right, 1));
        // The field row never sits over the mini player.
        expect(
          tester.getRect(find.byType(TextField).first).overlaps(mini),
          isFalse,
        );
        // One shadow, the page card's; its halo replaces the shell's veil.
        final cardMaterial = tester.widget<Material>(
          find.descendant(of: pageCard, matching: find.byType(Material)).first,
        );
        expect(cardMaterial.elevation, 3);
        expect(_miniMaterial(tester).type, MaterialType.transparency);
        expect(
          find.byKey(const ValueKey<String>('dockFieldVeil')),
          findsNothing,
        );
        // SM2 P2: a page-colour halo around the page card replaces it.
        expect(
          tester.getRect(find.byKey(const ValueKey<String>('dockFieldHalo'))),
          card,
        );
        // A Settings sub-page gives the mini card back its own surface.
        if (route == AppRoutes.settings) {
          GoRouter.of(
            tester.element(find.byType(Scaffold).first),
          ).push('${AppRoutes.settings}/${AppRoutes.settingsPlaybackSegment}');
          await _settle(tester, 15);
          expect(_miniMaterial(tester).type, MaterialType.canvas);
          expect(_miniMaterial(tester).elevation, 3);
        }
      });
    }
  }

  for (final route in <String>[AppRoutes.settings, AppRoutes.search]) {
    _testApp('phone 390x844 $route keyboard: card is the field row only, '
        'nothing of the mini player over it', (tester) async {
      await _pump(tester, const Size(390, 844), padding: homeBar);
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go(route);
      await _settle(tester, 15);
      final merged = tester.getSize(pageCard).height;
      _setInsets(tester, homeBar, 300);
      await tester.pump();
      // Mid-fold: the mini content is already gone (instant), the band is
      // still closing, and nothing paints over the field.
      await tester.pump(const Duration(milliseconds: 60));
      expect(_fold(tester), (opacity: 0.0, ignoring: true));
      final midFold = tester.getSize(pageCard).height;
      expect(midFold, lessThanOrEqualTo(merged));
      await _settle(tester, 8);
      final folded = tester.getSize(pageCard).height;
      expect(folded, lessThan(merged - 40));
      expect(
        tester.getRect(pageCard).bottom,
        lessThanOrEqualTo(844 - 300 - 8 + 1),
      );
      // Inside the 100 ms unfold delay the card stays folded.
      _setInsets(tester, homeBar, 0);
      await tester.pump();
      _setInsets(tester, homeBar, 300);
      await tester.pump();
      await _settle(tester, 6);
      expect(tester.getSize(pageCard).height, folded);
      expect(find.byType(TextField).first.hitTestable(), findsOneWidget);
    });
  }

  for (final route in <String>[AppRoutes.settings, AppRoutes.search]) {
    _testApp('phone 390x844 $route keyboard closing: the mini never shows '
        'over the field while the band opens', (tester) async {
      await _pump(tester, const Size(390, 844), padding: homeBar);
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go(route);
      await _settle(tester, 15);
      _setInsets(tester, homeBar, 300);
      await tester.pump();
      await _settle(tester, 8);
      _setInsets(tester, homeBar, 0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 110));
      var shown = false;
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        final overlap = tester
            .getRect(find.byType(TextField).first)
            .intersect(_miniPlayer(tester));
        if (_fold(tester).opacity > 0.05) {
          shown = true;
          expect(overlap.height, lessThanOrEqualTo(2), reason: 'frame $i');
        }
      }
      await _settle(tester, 6);
      expect(shown || _fold(tester).opacity == 1, isTrue);
      expect(_fold(tester).opacity, 1);
    });
  }

  _testApp('phone 390x844 nothing playing: field-only card, no band', (
    tester,
  ) async {
    await _pump(tester, const Size(390, 844), padding: homeBar, playback: null);
    for (final route in <String>[
      AppRoutes.settings,
      AppRoutes.search,
      AppRoutes.downloadsManage,
    ]) {
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go(route);
      await _settle(tester, 15);
      expect(pageCard, findsOneWidget);
      expect(
        find.descendant(of: pageCard, matching: find.byType(Divider)),
        findsNothing,
      );
      expect(tester.getSize(pageCard).height, lessThan(70));
      expect(tester.takeException(), isNull);
    }
  });

  for (final width in <double>[320, 390]) {
    _testApp('phone ${width.toInt()} Settings text 2.0: card grows upward, '
        'mini card stays 64', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pump(
        tester,
        Size(width, 844),
        padding: homeBar,
        style: 'floating',
      );
      GoRouter.of(tester.element(find.byType(Scaffold).first))
          .go(AppRoutes.settings);
      await _settle(tester, 15);
      expect(tester.takeException(), isNull);
      expect(_miniPlayer(tester).height, 64);
      final card = tester.getRect(pageCard);
      expect(card.bottom, closeTo(_miniPlayer(tester).bottom, 1));
      expect(card.height, greaterThan(64 + 48));
      expect(
        tester.getSize(find.byType(TextField).first).height,
        greaterThanOrEqualTo(48),
      );
    });
  }

  _testApp('tablet 1280x800 and landscape phone: no page card, no seam', (
    tester,
  ) async {
    await _pump(tester, const Size(1280, 800));
    await _openSearch(tester);
    expect(pageCard, findsNothing);
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .go(AppRoutes.settings);
    await _settle(tester, 15);
    expect(pageCard, findsNothing);
    expect(_miniMaterial(tester).type, MaterialType.canvas);
  });

  _testApp('phone 844x390 landscape Settings: field stays at the list top', (
    tester,
  ) async {
    await _pump(tester, const Size(844, 390));
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .go(AppRoutes.settings);
    await _settle(tester, 15);
    expect(pageCard, findsNothing);
  });

  // UX-29: Settings and Downloads draw their page card only in portrait, so a
  // landscape phone keeps the shell's own opaque mini card (no merged dock).
  for (final size in <Size>[
    const Size(700, 500),
    const Size(640, 560),
    const Size(580, 420),
  ]) {
    for (final route in <String>[
      AppRoutes.settings,
      AppRoutes.downloadsManage,
      AppRoutes.search,
    ]) {
      _testApp('landscape ${size.width.toInt()}x${size.height.toInt()} $route: '
          'mini player stays visible', (tester) async {
        await _pump(tester, size);
        GoRouter.of(tester.element(find.byType(Scaffold).first)).go(route);
        await _settle(tester, 15);
        expect(
          find.byKey(const ValueKey<String>('bottomNavPlayerReserve')),
          findsOneWidget,
        );
        if (route == AppRoutes.search && size.width < 600) {
          // Compact Search always draws its own card, landscape included.
          expect(pageCard, findsOneWidget);
          expect(_miniMaterial(tester).type, MaterialType.transparency);
          return;
        }
        // 600 dp and wider: Search's wide body has no card either.
        expect(pageCard, findsNothing);
        expect(_miniMaterial(tester).type, MaterialType.canvas);
        expect(
          find.descendant(of: _strip, matching: find.byType(Text)),
          findsWidgets,
        );
      });
    }
  }

  for (final (name, mode) in <(String, String)>[
    ('dark', 'dark'),
    ('oled', 'oled'),
  ]) {
    for (final route in <String>[AppRoutes.settings, AppRoutes.search]) {
      _testApp('phone 390x844 $route $name golden: one card', (tester) async {
        await _pump(
          tester,
          const Size(390, 844),
          padding: homeBar,
          themeMode: mode,
        );
        GoRouter.of(tester.element(find.byType(Scaffold).first)).go(route);
        await _settle(tester, 15);
        if (mode == 'oled') {
          // The ring is the page card's and runs round the whole card.
          final shape =
              tester
                      .widget<Material>(
                        find
                            .descendant(
                              of: pageCard,
                              matching: find.byType(Material),
                            )
                            .first,
                      )
                      .shape!
                  as RoundedRectangleBorder;
          expect(shape.side.style, BorderStyle.solid);
          expect(_miniMaterial(tester).type, MaterialType.transparency);
        }
        if (route == AppRoutes.search) {
          await tester.tap(find.byType(TextField).first);
          _setInsets(tester, homeBar, 300);
          await tester.pump();
          await _settle(tester, 8);
        }
        final label = route == AppRoutes.search
            ? 'search_one_dock_keyboard'
            : mode == 'oled'
            ? 'settings_one_dock_oled'
            : 'settings_one_dock';
        if (mode == 'dark' || route == AppRoutes.settings) {
          await expectLater(
            find.byType(MaterialApp).first,
            matchesGoldenFile('goldens/${label}_390x844.png'),
          );
        }
      });
    }
  }

  _testApp('phone 390x844 Search with a query: the chips paint after the '
      'card, so its halo does not fade them', (tester) async {
    await _pump(tester, const Size(390, 844), padding: homeBar);
    await _openSearch(tester);
    await tester.enterText(find.byType(TextField).first, 'abc');
    await _settle(tester, 8);
    final chips = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_SearchFilterChips',
    );
    expect(chips, findsOneWidget);
    final group = tester.widget<Column>(
      find.ancestor(of: chips, matching: find.byType(Column)).first,
    );
    // Flex paints in child order: the card (and its halo) first, chips last.
    expect(group.verticalDirection, VerticalDirection.up);
    expect(group.children.first, isA<DockFieldCard>());
    expect(group.children, hasLength(2));
    // Reading order stays top to bottom: chips directly above the card.
    expect(
      tester.getRect(chips).bottom,
      closeTo(tester.getRect(pageCard).top, 0.5),
    );
    expect(find.byType(ChoiceChip).first.hitTestable(), findsOneWidget);
    await expectLater(
      find.byType(MaterialApp).first,
      matchesGoldenFile('goldens/search_one_dock_chips_390x844.png'),
    );
  });

  _testApp('phone 390x844 Home scrolled, light: the halo fades the rows under '
      'the card', (tester) async {
    await _pump(
      tester,
      const Size(390, 844),
      padding: homeBar,
      themeMode: 'light',
    );
    Navigator.of(tester.element(find.byType(HomeScreen).first)).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              for (var i = 0; i < 10; i++)
                Container(
                  height: 160,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: const Color(0xFFFF8A65),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    await _settle(tester, 10);
    await tester.drag(find.byType(ListView).last, const Offset(0, -140));
    await _settle(tester, 6);
    await expectLater(
      find.byType(MaterialApp).first,
      matchesGoldenFile('goldens/home_dock_halo_light_390x844.png'),
    );
  });

  _testApp('phone 390x844 Search keyboard up: the field is tappable (the '
      'hidden veil does not absorb)', (tester) async {
    await _pump(tester, const Size(390, 844), padding: homeBar);
    await _openSearch(tester);
    _setInsets(tester, homeBar, 300);
    await tester.pump();
    await _settle(tester, 8);
    expect(find.byType(TextField).first.hitTestable(), findsOneWidget);
  });

  // SM2 P3: Docked (D) and Docked + Compact (DC) draw one flat block: the page
  // field row on the same fill as the strip, a hairline between them.
  const docks = <(String, double)>[('docked', 64)];
  final reserveFinder = find.byKey(
    const ValueKey<String>('bottomNavPlayerReserve'),
  );
  Material blockMaterial(WidgetTester tester) => tester.widget<Material>(
    find.descendant(of: pageCard, matching: find.byType(Material)).first,
  );
  // The strip's outermost box: its top border is null under the seam.
  BoxDecoration stripBox(WidgetTester tester) =>
      tester
              .widget<DecoratedBox>(
                find
                    .descendant(of: _strip, matching: find.byType(DecoratedBox))
                    .first,
              )
              .decoration
          as BoxDecoration;
  DockFrame pageFrame(WidgetTester tester) =>
      DockFrame.maybeOf(tester.element(find.byType(Scrollable).first))!;
  void goTo(WidgetTester tester, String route) =>
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go(route);

  // The list end pad: Floating clears the halo of the card; Docked has no
  // halo, so the last row sits right above the flat block.
  for (final (style, expected) in <(String, double)>[
    ('floating', kDockHaloReach),
    ('docked', 0.0),
  ]) {
    _testApp('phone 390x844 $style settings: list end pad is $expected', (
      tester,
    ) async {
      await _pump(tester, const Size(390, 844), padding: homeBar, style: style);
      goTo(tester, AppRoutes.settings);
      await _settle(tester, 15);
      final list = tester.widget<ListView>(find.byType(ListView).first);
      expect(list.padding!.resolve(TextDirection.ltr).bottom, expected);
    });

    _testApp('phone 390x844 $style search: list end pad is $expected', (
      tester,
    ) async {
      await _pump(tester, const Size(390, 844), padding: homeBar, style: style);
      goTo(tester, AppRoutes.search);
      await _settle(tester, 15);
      // No recent searches in the fixture: the empty state sits in the same
      // list slot the rows would, under the padded MediaQuery.
      final padding = MediaQuery.paddingOf(
        tester.element(find.byType(EmptyState)),
      );
      expect(padding.bottom, expected);
    });
  }

  for (final (style, height) in docks) {
    for (final route in <String>[AppRoutes.settings, AppRoutes.search]) {
      _testApp('phone 390x844 $style $route: one flat block over the strip', (
        tester,
      ) async {
        await _pump(
          tester,
          const Size(390, 844),
          padding: homeBar,
          style: style,
        );
        // Off the merged routes the strip keeps its own top border.
        expect(stripBox(tester).border, isNotNull);
        goTo(tester, route);
        await _settle(tester, 15);
        final card = tester.getRect(pageCard);
        final strip = tester.getRect(_strip.first);
        expect(card.left, 0);
        expect(card.width, 390);
        expect(strip.height, height);
        expect(card.bottom, closeTo(strip.top, 0.5));
        expect(pageFrame(tester).docked, isTrue);
        final material = blockMaterial(tester);
        expect(material.elevation, 0);
        expect((material.shape! as Border).top.style, BorderStyle.solid);
        expect(
          material.color,
          dockedStripFill(tester.element(find.byType(Scaffold).first)),
        );
        expect(stripBox(tester).border, isNull);
        expect(
          find.descendant(of: pageCard, matching: find.byType(Divider)),
          findsOneWidget,
        );
        final divider = tester.widget<Divider>(
          find.descendant(of: pageCard, matching: find.byType(Divider)),
        );
        expect((divider.indent, divider.endIndent), (16.0, 16.0));
        expect(
          find.byKey(const ValueKey<String>('dockFieldHalo')).evaluate().length,
          1,
        );
        final halo = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey<String>('dockFieldHalo')),
        );
        expect((halo.decoration as BoxDecoration).boxShadow, isNull);
        expect(tester.takeException(), isNull);
        // A sub-page or Home: the block is gone, the strip's border is back.
        goTo(tester, AppRoutes.home);
        await _settle(tester, 15);
        expect(pageCard, findsNothing);
        expect(stripBox(tester).border, isNotNull);
        expect(pageFrame(tester).miniHeight, 0);
      });
    }

    _testApp('phone 390x844 $style nothing playing: block on the nav bar', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(390, 844),
        padding: homeBar,
        style: style,
        playback: null,
      );
      for (final route in <String>[AppRoutes.settings, AppRoutes.search]) {
        goTo(tester, route);
        await _settle(tester, 15);
        final card = tester.getRect(pageCard);
        final reserve = tester.getRect(reserveFinder);
        expect(reserve.height, 0);
        expect(card.bottom, closeTo(reserve.top, 0.5));
        expect(card.width, 390);
        expect(
          find.descendant(of: pageCard, matching: find.byType(Divider)),
          findsNothing,
        );
        expect(
          (blockMaterial(tester).shape! as Border).top.style,
          BorderStyle.solid,
        );
        expect(tester.takeException(), isNull);
      }
    });

    for (final route in <String>[AppRoutes.settings, AppRoutes.search]) {
      _testApp('phone 390x844 $style $route keyboard 300: field bar on the '
          'keyboard, strip folded, focus survives', (tester) async {
        await _pump(
          tester,
          const Size(390, 844),
          padding: homeBar,
          style: style,
        );
        goTo(tester, route);
        await _settle(tester, 15);
        final field = find.byType(TextField).first;
        await tester.tap(field);
        await tester.enterText(field, 'abc');
        await tester.pump();
        EditableTextState editable() => tester.state<EditableTextState>(
          find.descendant(of: field, matching: find.byType(EditableText)),
        );
        final before = editable();
        for (final kb in <double>[300, 0, 300]) {
          _setInsets(tester, homeBar, kb);
          await tester.pump();
          if (kb > 0) {
            // Instant: folded on the first frame.
            expect(_fold(tester), (opacity: 0.0, ignoring: true));
          }
          await _settle(tester, 8);
          expect(editable(), same(before));
          expect(before.widget.focusNode.hasFocus, isTrue);
          expect(before.widget.controller.text, 'abc');
          if (kb > 0) {
            expect(tester.getRect(pageCard).bottom, closeTo(844 - kb, 0.5));
            expect(tester.getSize(reserveFinder).height, 0);
            expect(pageFrame(tester).miniHeight, 0);
            expect(
              find.descendant(of: pageCard, matching: find.byType(Divider)),
              findsNothing,
            );
          } else {
            expect(tester.getSize(reserveFinder).height, height);
            expect(pageFrame(tester).miniHeight, height);
          }
        }
      });
    }

    for (final width in <double>[320, 390]) {
      _testApp('phone ${width.toInt()} $style Settings text 2.0: no overflow, '
          'strip stays $height', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await _pump(
          tester,
          Size(width, width == 320 ? 568 : 844),
          padding: homeBar,
          style: style,
        );
        goTo(tester, AppRoutes.settings);
        await _settle(tester, 15);
        expect(tester.takeException(), isNull);
        final strip = tester.getRect(_strip.first);
        expect(strip.height, height);
        final card = tester.getRect(pageCard);
        expect(card.bottom, closeTo(strip.top, 0.5));
        expect(card.width, width);
        expect(
          tester.getSize(find.byType(TextField).first).height,
          greaterThanOrEqualTo(48),
        );
      });
    }
  }

  _testApp('phone 390x844 docked OLED: the block and the strip are one tone', (
    tester,
  ) async {
    await _pump(
      tester,
      const Size(390, 844),
      padding: homeBar,
      style: 'docked',
      themeMode: 'oled',
    );
    goTo(tester, AppRoutes.settings);
    await _settle(tester, 15);
    final stripMaterial = tester.widget<Material>(
      find.descendant(of: _strip, matching: find.byType(Material)).first,
    );
    expect(blockMaterial(tester).color, stripMaterial.color);
    expect(
      blockMaterial(tester).color,
      dockedStripFill(tester.element(find.byType(Scaffold).first)),
    );
  });

  _testApp('phone 390x844 style flips while Settings and Search are offstage', (
    tester,
  ) async {
    const base = AppSettingsModel.defaults();
    final settings = StreamController<AppSettingsModel>();
    addTearDown(settings.close);
    settings.add(base);
    await _pump(
      tester,
      const Size(390, 844),
      padding: homeBar,
      settingsStream: settings.stream,
    );
    goTo(tester, AppRoutes.search);
    await _settle(tester, 15);
    await tester.enterText(find.byType(TextField).first, 'abc');
    await tester.pump();
    goTo(tester, AppRoutes.settings);
    await _settle(tester, 15);
    goTo(tester, AppRoutes.home);
    await _settle(tester, 15);
    for (final style in <String>['docked', 'floating']) {
      settings.add(base.copyWith(miniPlayerStyle: style));
      await _settle(tester, 15);
      expect(tester.takeException(), isNull);
    }
    settings.add(base.copyWith(miniPlayerStyle: 'docked'));
    await _settle(tester, 15);
    goTo(tester, AppRoutes.search);
    await _settle(tester, 15);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(pageCard).width, 390);
    expect(find.text('abc'), findsOneWidget);
  });

  for (final (name, style, route, kb) in <(String, String, String, double)>[
    ('settings_one_dock_docked', 'docked', AppRoutes.settings, 0),
    ('search_one_dock_docked_keyboard', 'docked', AppRoutes.search, 300),
  ]) {
    _testApp('phone 390x844 $name golden', (tester) async {
      await _pump(tester, const Size(390, 844), padding: homeBar, style: style);
      goTo(tester, route);
      await _settle(tester, 15);
      if (kb > 0) {
        await tester.tap(find.byType(TextField).first);
        _setInsets(tester, homeBar, kb);
        await tester.pump();
        await _settle(tester, 8);
      }
      await expectLater(
        find.byType(MaterialApp).first,
        matchesGoldenFile('goldens/${name}_390x844.png'),
      );
    });
  }

  for (final dir in TextDirection.values) {
    testWidgets('DockFieldCard docked ${dir.name}: icon on the start side', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Directionality(
            textDirection: dir,
            child: const Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: DockFrame(
                  side: 0,
                  bottom: 0,
                  radius: 32,
                  miniHeight: 64,
                  docked: true,
                  child: DockFieldCard(
                    field: Row(
                      children: <Widget>[
                        SizedBox(
                          key: ValueKey<String>('probe'),
                          width: 48,
                          height: 48,
                        ),
                        Spacer(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final probe = tester.getRect(find.byKey(const ValueKey<String>('probe')));
      // Start padding 12 on the start side only.
      if (dir == TextDirection.ltr) {
        expect(probe.left, 12);
      } else {
        expect(probe.right, 390 - 12);
      }
      expect(tester.getRect(find.byType(DockFieldCard)).width, 390);
    });
  }
}
