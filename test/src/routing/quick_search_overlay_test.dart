import 'package:navis/src/features/player/data/waveform/waveform_providers.dart'
    show WaveformGate, waveformGateProvider;
import 'package:audio_service/audio_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/api/models/internet_radio_station.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/cache/presentation/library_cache_reset_provider.dart';
import 'package:navis/src/features/changelog/changelog_provider.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/integrations/presentation/integrations_notice_card.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/scrobble_dispatch_provider.dart';
import 'package:navis/src/features/search/presentation/quick_search_preview.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/search/presentation/search_screen.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_router.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:navis/src/routing/navigation_history.dart' show topLocationOf;

import '../../helpers/queue_replace_spy.dart';
import '../../helpers/song_mix_overrides.dart';
import '../../helpers/fake_playback_handler.dart';
import '../../helpers/reachability_fakes.dart';
import '../../helpers/test_database.dart';
import '../../helpers/test_theme.dart';

class _StaticLibrarySyncController extends LibrarySyncController {
  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> syncIfStale() async => const LibrarySyncState.idle();
}

class _NoopScrobbleDispatchController extends ScrobbleDispatchController {
  @override
  int build() => 0;
}

class _IdleDownloadService extends Fake implements DownloadService {
  @override
  Stream<DownloadFolderProblem?> get folderChanges => Stream.value(null);

  @override
  Stream<DownloadFolderProblem> get folderNotices => const Stream.empty();
}

class _FailingRadioHandler extends InertPlaybackHandler {
  @override
  Future<void> playRadioStream({
    required String stationId,
    required String stationName,
    required String streamUrl,
    String? homePageUrl,
  }) async {
    // Fails after the overlay has closed, as a real connect timeout does.
    await Future<void>.delayed(const Duration(milliseconds: 200));
    throw StateError('stream down');
  }
}

class _StaticShortcutBindings extends DesktopShortcutBindingsNotifier {
  @override
  Map<DesktopCommandAction, DesktopShortcutBinding?> build() =>
      defaultDesktopShortcutBindings();
}

const PlaybackSnapshot _playback = PlaybackSnapshot(
  queueSongIds: <String>['song-1'],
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

final _card = find.byKey(const ValueKey('quickSearchCard'));
final _field = find.byKey(const ValueKey('desktopQuickSearchField'));
final _arrow = find.descendant(
  of: _card,
  matching: find.widgetWithIcon(IconButton, Icons.arrow_forward_rounded),
);
final _rows = find.byWidgetPredicate((widget) {
  final key = widget.key;
  return key is ValueKey<String> && key.value.startsWith('quickSearchRow-');
});

/// Pumps the real shell as a desktop, over a test library with [songs] songs
/// named "Low Tide N", the album "Zeta Album" and the artist "Zeta Artist".
Future<ProviderContainer> _pumpShell(
  WidgetTester tester, {
  Size size = const Size(1280, 800),
  bool desktop = true,
  int songs = 8,
  List<InternetRadioStation> stations = const <InternetRadioStation>[],
  NavisPlaybackHandler? handler,
  List<Override> overrides = const <Override>[],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final database = createTestDatabase();
  final container = ProviderContainer(
    overrides: <Override>[
      ...withTestDatabase(database),
      downloadServiceProvider.overrideWith((ref) => _IdleDownloadService()),
      onboardingVersionProvider.overrideWithValue(
        const AsyncData(currentOnboardingVersion),
      ),
      // A seeded library would otherwise ask for a cache upgrade at Login.
      cacheSystemUpgradeNeededProvider.overrideWith((ref) async => false),
      changelogToShowProvider.overrideWith((ref) async => null),
      updateProvider.overrideWith((ref) async => null),
      dismissedUpdateProvider.overrideWith((ref) async => null),
      integrationsNoticeVisibleProvider.overrideWithValue(false),
      initialSyncRequiredProvider.overrideWithValue(const AsyncData(false)),
      desktopPresentationRuntimeProvider.overrideWithValue(desktop),
      networkTypeProvider.overrideWithValue(NetworkType.wifi),
      // The waveform seek bar is covered by its own tests: keep the plain line.
      waveformGateProvider.overrideWithValue(
        const WaveformGate(eligible: false, casting: false),
      ),
      desktopShortcutBindingsProvider.overrideWith(_StaticShortcutBindings.new),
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
          const ServerReachabilityState(
            status: ServerReachabilityStatus.offline,
          ),
        ),
      ),
      librarySyncControllerProvider.overrideWith(
        _StaticLibrarySyncController.new,
      ),
      homeRecentlyPlayedProvider.overrideWithValue(
        const AsyncData(<SongsTableData>[]),
      ),
      radioStationsProvider.overrideWith((ref) async => stations),
      homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
      homeFrequentAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
      homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
      listenBrainzDiscoverStreamProvider.overrideWithValue(
        const AsyncData(<ListenBrainzDiscoverPlaylist>[]),
      ),
      artistInfoProvider.overrideWith((ref, artistId) async => null),
      scrobbleDispatchControllerProvider.overrideWith(
        _NoopScrobbleDispatchController.new,
      ),
      playbackSnapshotProvider.overrideWith((ref) => Stream.value(_playback)),
      if (handler != null) audioHandlerProvider.overrideWithValue(handler),
      ...overrides,
    ],
  );
  addTearDown(() async {
    container.dispose();
    await database.close();
  });
  await database.libraryDao.upsertArtists(<ArtistsTableCompanion>[
    ArtistsTableCompanion.insert(id: 'artist-z', name: 'Zeta Artist'),
  ]);
  await database.libraryDao.upsertAlbums(<AlbumsTableCompanion>[
    AlbumsTableCompanion.insert(
      id: 'album-z',
      name: 'Zeta Album',
      artistName: const Value('Zeta Artist'),
    ),
  ]);
  await database.libraryDao.upsertSongs(<SongsTableCompanion>[
    for (var i = 0; i < songs; i++)
      SongsTableCompanion.insert(
        id: 'low-$i',
        title: 'Low Tide $i',
        artistName: const Value('Marisol Vey'),
      ),
  ]);
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: testNavisApp),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _openOverlay(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

/// Types [text] and waits past the preview debounce.
Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_field, text);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

String _location(ProviderContainer container) => topLocationOf(
  container.read(appRouterProvider).routerDelegate.currentConfiguration,
).path;

/// A widget test that tears the shell down at the end, so Home's idle timers
/// are gone before the framework checks for pending ones.
void _test(String name, Future<void> Function(WidgetTester tester) body) =>
    testWidgets(name, (tester) async {
      await body(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

void main() {
  group('phone Search tab', () {
    _test('the field rides above the keyboard and the dock card', (
      tester,
    ) async {
      final container = await _pumpShell(
        tester,
        size: const Size(390, 844),
        desktop: false,
      );
      addTearDown(tester.view.resetViewInsets);
      container.read(appRouterProvider).go(AppRoutes.search);
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      expect(field, findsOneWidget);
      final idleBottom = tester.getBottomLeft(field).dy;

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();

      // The shell Scaffold shrinks the body above the keyboard (top 544).
      const keyboardTop = 844 - 300;
      final bottom = tester.getBottomLeft(field).dy;
      expect(bottom, lessThanOrEqualTo(keyboardTop));
      // The floating card rides the keyboard too, so the field keeps its
      // clearance (search_mini_overlap_test checks the card itself).
      expect(bottom, lessThan(idleBottom));
    });
  });

  group('quick-search overlay', () {
    _test('the card is 640 wide, 120 from the top, at 1280 and 1920', (
      tester,
    ) async {
      for (final width in <double>[1280, 1920]) {
        await _pumpShell(tester, size: Size(width, 900));
        await _openOverlay(tester);
        expect(_card, findsOneWidget);
        expect(tester.getSize(_card).width, 640);
        expect(tester.getTopLeft(_card).dy, 120);
        expect(tester.getCenter(_card).dx, width / 2);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      }
    });

    _test('nothing is listed while the field is empty', (tester) async {
      await _pumpShell(tester);
      await _openOverlay(tester);
      expect(_rows, findsNothing);
      expect(find.text('Try a different search term.'), findsNothing);
      final arrow = tester.widget<IconButton>(_arrow);
      expect(arrow.color?.a ?? 1, lessThan(0.5), reason: 'dimmed when empty');
      await _type(tester, 'low');
      final live = tester.widget<IconButton>(_arrow);
      expect(live.color, isNull, reason: 'live once there is text');
    });

    _test('the preview is capped at 5 rows of 56, the first highlighted', (
      tester,
    ) async {
      await _pumpShell(tester);
      await _openOverlay(tester);
      await _type(tester, 'low tide');
      expect(_rows, findsNWidgets(5));
      for (final row in _rows.evaluate()) {
        expect(tester.getSize(find.byWidget(row.widget)).height, 56);
      }
      final first = find.byKey(const ValueKey('quickSearchRow-0'));
      expect(
        tester.widget<Material>(first).color,
        isNot(Colors.transparent),
        reason: 'first row highlighted',
      );
      expect(
        tester
            .widget<Material>(find.byKey(const ValueKey('quickSearchRow-1')))
            .color,
        Colors.transparent,
      );
    });

    _test('the preview never changes the Search tab state', (tester) async {
      final container = await _pumpShell(tester);
      container.read(searchQueryProvider.notifier).submit('kept');
      container
          .read(searchFilterProvider.notifier)
          .select(SearchResultType.albums);
      await _openOverlay(tester);
      await _type(tester, 'low tide');
      expect(_rows, findsWidgets);
      await tester.tap(find.widgetWithText(FilterChip, 'Songs'));
      await tester.pumpAndSettle();
      expect(container.read(searchQueryProvider), 'kept');
      expect(container.read(searchFilterProvider), SearchResultType.albums);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_card, findsNothing);
      expect(container.read(searchQueryProvider), 'kept');
      expect(container.read(searchFilterProvider), SearchResultType.albums);
    });

    _test('Down then Enter opens the row and closes the overlay', (
      tester,
    ) async {
      final container = await _pumpShell(tester);
      await _openOverlay(tester);
      await _type(tester, 'zeta');
      // Search tab order: Artists first, then Albums.
      expect(_rows, findsNWidgets(2));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump(const Duration(milliseconds: 600));
      expect(_card, findsNothing);
      expect(_location(container), AppRoutes.album('album-z'));
      expect(container.read(searchQueryProvider), isEmpty);
    });

    _test('a row click opens it like the Search tab row does', (tester) async {
      final container = await _pumpShell(tester);
      await _openOverlay(tester);
      await _type(tester, 'zeta');
      await tester.tap(find.byKey(const ValueKey('quickSearchRow-0')));
      // The artist page keeps animating; a bounded pump is enough to navigate.
      await tester.pump(const Duration(milliseconds: 600));
      expect(_card, findsNothing);
      expect(_location(container), AppRoutes.artist('artist-z'));
    });

    for (final enter in <bool>[false, true]) {
      _test('a song ${enter ? 'opened with Enter' : 'row click'} starts a mix '
          'after the overlay closed (#1035)', (tester) async {
        final log = <String>[];
        await _pumpShell(
          tester,
          overrides: <Override>[
            ...songMixOverrides(log, 'low-0'),
            subsonicApiProvider.overrideWithValue(MockSongMixApi()),
            queueProvider.overrideWith(QueueReplaceSpy.new),
          ],
        );
        await _openOverlay(tester);
        await _type(tester, 'low tide 0');
        if (enter) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.testTextInput.receiveAction(TextInputAction.search);
        } else {
          await tester.tap(find.byKey(const ValueKey('quickSearchRow-0')));
        }
        await tester.pumpAndSettle();
        expect(_card, findsNothing);
        expect(log, <String>['sameVibes:low-0:true']);
      });
    }

    _test('a station row opens with a context that outlives the overlay', (
      tester,
    ) async {
      await _pumpShell(
        tester,
        handler: _FailingRadioHandler(),
        stations: const <InternetRadioStation>[
          InternetRadioStation(
            id: 'st-1',
            name: 'Zeta Radio',
            streamUrl: 'https://radio.example/zeta',
          ),
        ],
      );
      await _openOverlay(tester);
      await _type(tester, 'zeta radio');
      await tester.tap(find.byKey(const ValueKey('quickSearchRow-0')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_card, findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
      // The failure notice needs the opening context to be mounted when the
      // stream fails, so the overlay's own context cannot do the opening.
      expect(find.text('Could not play this radio station.'), findsOneWidget);
    });

    _test('arrows pressed while stale rows load never arm Enter', (
      tester,
    ) async {
      final container = await _pumpShell(tester);
      await _openOverlay(tester);
      await _type(tester, 'low tide');
      expect(_rows, findsNWidgets(5));
      await tester.enterText(_field, 'zeta');
      await tester.pump(const Duration(milliseconds: 50));
      // The old five rows are still listed while 'zeta' loads.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(_rows, findsNWidgets(2));
      expect(
        tester
            .widget<Material>(find.byKey(const ValueKey('quickSearchRow-0')))
            .color,
        isNot(Colors.transparent),
        reason: 'the highlight starts over on new rows',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(container.read(searchQueryProvider), 'zeta');
      expect(_card, findsNothing);
    });

    _test('the highlighted row scrolls into view and is selected', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _pumpShell(tester, size: const Size(1280, 560));
      await _openOverlay(tester);
      await _type(tester, 'low tide');
      final list = tester.getRect(find.byType(QuickSearchPreviewList));
      final last = find.byKey(const ValueKey('quickSearchRow-4'));
      expect(
        tester.getRect(last).bottom,
        greaterThan(list.bottom),
        reason: 'the window is short enough to hide the last row',
      );
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      expect(tester.getRect(last).bottom, lessThanOrEqualTo(list.bottom + 0.5));
      expect(tester.getSemantics(last), isSemantics(isSelected: true));
      expect(
        tester.getSemantics(find.byKey(const ValueKey('quickSearchRow-0'))),
        isNot(isSemantics(isSelected: true)),
      );
      // Down from the last row wraps back to the top.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const ValueKey('quickSearchRow-0'))).top,
        greaterThanOrEqualTo(list.top),
      );
      semantics.dispose();
    });

    _test('Enter without arrows submits to the Search tab', (tester) async {
      final container = await _pumpShell(tester);
      await _openOverlay(tester);
      await _type(tester, 'zeta');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(_card, findsNothing);
      expect(container.read(searchQueryProvider), 'zeta');
      expect(find.byType(SearchScreen), findsOneWidget);
    });

    _test('Esc closes and focus returns to the node focused before', (
      tester,
    ) async {
      await _pumpShell(tester);
      final before = FocusManager.instance.rootScope.traversalDescendants
          .firstWhere(
            (node) =>
                node.canRequestFocus &&
                node.debugLabel != 'appShellRoot' &&
                node.context != null,
          );
      before.requestFocus();
      await tester.pump();
      expect(before.hasPrimaryFocus, isTrue);
      await _openOverlay(tester);
      expect(_field, findsOneWidget);
      expect(before.hasPrimaryFocus, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_card, findsNothing);
      expect(before.hasPrimaryFocus, isTrue);
    });

    _test('clicking outside closes the overlay', (tester) async {
      await _pumpShell(tester);
      await _openOverlay(tester);
      await tester.tapAt(const Offset(40, 700));
      await tester.pumpAndSettle();
      expect(_card, findsNothing);
    });

    _test('Esc while the IME is composing does not close', (tester) async {
      await _pumpShell(tester);
      await _openOverlay(tester);
      await tester.showKeyboard(_field);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'ni',
          selection: TextSelection.collapsed(offset: 2),
          composing: TextRange(start: 0, end: 2),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_card, findsOneWidget, reason: 'Esc belongs to the IME');
      // Arrows do nothing while composing, too.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'ni',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_card, findsNothing, reason: 'composition over: Esc closes');
    });

    _test('no results shows inside the card', (tester) async {
      await _pumpShell(tester);
      await _openOverlay(tester);
      await _type(tester, 'zzqx');
      expect(_rows, findsNothing);
      expect(
        find.descendant(
          of: _card,
          matching: find.text('No results for "zzqx"'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _card,
          matching: find.text('Try a different search term.'),
        ),
        findsOneWidget,
      );
    });

    _test('the card rises 12 px while fading in', (tester) async {
      await _pumpShell(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(tester.getTopLeft(_card).dy, 132);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(_card).dy, 120);
    });

    _test('reduced motion has no rise', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await _pumpShell(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(tester.getTopLeft(_card).dy, 120);
    });

    _test('footer hints are announced', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pumpShell(tester);
      await _openOverlay(tester);
      expect(find.bySemanticsLabel('Enter: Search'), findsOneWidget);
      expect(find.bySemanticsLabel('Esc: Close'), findsOneWidget);
      await _type(tester, 'low tide');
      expect(
        find.bySemanticsLabel('Enter: Show all results in Search'),
        findsOneWidget,
      );
      semantics.dispose();
    });
  });
}
