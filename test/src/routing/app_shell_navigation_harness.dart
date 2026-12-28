// Shared harness for the app_shell_navigation_*_test.dart files (split from one file so the parts run in parallel isolates, #1365).
import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/integrations/presentation/integrations_notice_card.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/changelog/changelog_provider.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/data/waveform/waveform_providers.dart'
    show WaveformGate, waveformGateProvider;
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/domain/instant_mix_state.dart';
import 'package:navis/src/features/player/domain/same_vibes_state.dart';
import 'package:navis/src/features/player/presentation/instant_mix_notifier.dart';
import 'package:navis/src/features/player/presentation/same_vibes_notifier.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/features/player/presentation/scrobble_dispatch_provider.dart';
import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../helpers/test_database.dart';
import '../../helpers/test_theme.dart';

import 'package:navis/src/features/home/presentation/home_screen.dart';

import '../../helpers/reachability_fakes.dart';

class SnSeededLibrarySyncController extends SnStaticLibrarySyncController {
  SnSeededLibrarySyncController(this.seed);
  final LibrarySyncState seed;

  @override
  LibrarySyncState build() => seed;
}

class SnStaticLibrarySyncController extends LibrarySyncController {
  static int forceFullSyncCalls = 0;
  static bool? forceFullSyncAllowedMetered;
  static int syncNowCalls = 0;

  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> forceFullSync({
    bool allowMeteredBroadOverride = false,
  }) async {
    forceFullSyncCalls++;
    forceFullSyncAllowedMetered = allowMeteredBroadOverride;
    return const LibrarySyncState.idle();
  }

  @override
  Future<LibrarySyncState> syncIfStale() async {
    return const LibrarySyncState.idle();
  }

  @override
  Future<LibrarySyncState> syncNow({
    bool allowMeteredBroadOverride = false,
  }) async {
    syncNowCalls++;
    return const LibrarySyncState.idle();
  }
}

class SnNoopScrobbleDispatchController extends ScrobbleDispatchController {
  @override
  int build() => 0;
}

class SnIdleDownloadService extends Fake implements DownloadService {
  @override
  Stream<DownloadFolderProblem?> get folderChanges => Stream.value(null);

  @override
  Stream<DownloadFolderProblem> get folderNotices => const Stream.empty();

  @override
  Stream<DownloadNotice> get downloadNotices => const Stream.empty();
}

class SnRecordingLikePlaybackHandler implements NavisPlaybackHandler {
  int toggleLikeCalls = 0;
  Duration? sought;
  int seekCalls = 0;
  final previews = <Duration>[];
  int previewCancels = 0;

  @override
  Future<void> previewSeek(Duration position) async => previews.add(position);

  @override
  void cancelSeekPreview() => previewCancels++;

  PlaybackSnapshot playback = snActivePlayback;

  @override
  Future<void> seek(Duration position) async {
    sought = position;
    seekCalls++;
  }

  @override
  Future<void> toggleLike() async {
    toggleLikeCalls += 1;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isGetter) {
      return switch (invocation.memberName) {
        #equalizerCapabilities => EqCapabilities.unavailable,
        #snapshot => playback,
        #snapshotStream => const Stream<PlaybackSnapshot>.empty(),
        #transportVisualCueStream => const Stream<TransportVisualCue>.empty(),
        #positionStream => const Stream<Duration>.empty(),
        #bufferState => const PlaybackBufferState.idle(),
        #bufferStateStream => const Stream<PlaybackBufferState>.empty(),
        #currentMediaItem => null,
        #mediaItemStream => const Stream<MediaItem?>.empty(),
        #loadFailureStream => const Stream<PlaybackLoadFailure>.empty(),
        #droppedSongsStream => const Stream<QueueSongsDropped>.empty(),
        #radioStreamErrorStream => const Stream<void>.empty(),
        _ => null,
      };
    }
    return Future<void>.value();
  }
}

class SnTransportRecordingHandler extends SnRecordingLikePlaybackHandler {
  final List<String> calls = <String>[];

  @override
  Future<void> play() async => calls.add('play');

  @override
  Future<void> pause() async => calls.add('pause');

  @override
  Future<void> skipToNext() async => calls.add('next');

  @override
  Future<void> skipToPrevious() async => calls.add('previous');
}

class SnStaticDesktopShortcutBindingsNotifier
    extends DesktopShortcutBindingsNotifier {
  @override
  Map<DesktopCommandAction, DesktopShortcutBinding?> build() {
    return defaultDesktopShortcutBindings();
  }
}

class SnMutablePlaybackController extends Notifier<PlaybackSnapshot> {
  @override
  PlaybackSnapshot build() => snActivePlayback;

  PlaybackSnapshot get snapshot => state;

  set snapshot(PlaybackSnapshot value) => state = value;
}

final snMutablePlaybackProvider =
    NotifierProvider<SnMutablePlaybackController, PlaybackSnapshot>(
      SnMutablePlaybackController.new,
    );

class SnRecordingAdjustments extends PlaybackAdjustmentController {
  final List<PlaybackAdjustments> calls = <PlaybackAdjustments>[];

  @override
  Future<PlaybackAdjustmentState> build() async => PlaybackAdjustmentState();

  @override
  Future<bool> setValues(PlaybackAdjustments values, {String? presetId}) async {
    calls.add(values);
    return true;
  }

  @override
  Future<void> flush() async {}
}

ProviderContainer snCreateContainerWithDatabase({
  List<Override> overrides = const <Override>[],
}) {
  final database = createTestDatabase();
  final container = ProviderContainer(
    overrides: withTestDatabase(
      database,
      overrides: <Override>[
        // The shell initializes this app-lifetime owner. Its filesystem repair
        // and database streams must not run in the navigation fake-async zone:
        // an unfinished repair can leave database.close waiting at teardown.
        // Download service tests exercise real startup and recovery separately.
        downloadServiceProvider.overrideWith((ref) => SnIdleDownloadService()),
        onboardingVersionProvider.overrideWithValue(
          const AsyncData(currentOnboardingVersion),
        ),
        ...overrides,
      ],
    ),
  );
  addTearDown(() async {
    container.dispose();
    await database.close();
  });
  return container;
}

/// Pins the pre-1.6 Now Playing look (Classic, Tinted) for fixtures and
/// goldens that predate the Cover First + Artwork defaults (TI1-a).
Future<void> snPinClassicNowPlaying(ProviderContainer container) async {
  final dao = container.read(navisDatabaseProvider).appSettingsDao;
  await dao.updateNowPlayingLayout('classic');
  await dao.updateNowPlayingBackground('tinted');
  // Without the marker the shell's one-time mover would turn the pair back
  // into Cover First + Artwork on its first read.
  await container
      .read(navisDatabaseProvider)
      .cacheSystemStateDao
      .markVersion(1006, id: CacheSystemStateDao.npDefaultsId);
}

/// Settles at 60 Hz. `pumpAndSettle` steps by 100 ms, which skips the tiny
/// final steps of a spring settle that a real device renders.
// The stage title marquee repeats for as long as it shows (#569), so a long
// title never lets pumpAndSettle finish; a bounded pump covers the motion.
/// Keeps the Integrations screen off the platform keystore, whose read leaves
/// a pending timeout timer in widget tests.
class SnMemoryScrobbleCredentialStore
    implements ExternalScrobbleCredentialStore {
  @override
  Future<void> clearListenBrainzToken() async {}

  @override
  Future<String?> readListenBrainzToken() async => null;

  @override
  Future<void> saveListenBrainzToken(String value) async {}
}

class SnScriptedSameVibes extends SameVibesNotifier {
  @override
  SameVibesState build() => const SameVibesState.inactive();

  void emit(SameVibesState next) => state = next;
}

class SnScriptedInstantMix extends InstantMixNotifier {
  @override
  InstantMixState build() => const InstantMixState.inactive();

  void emit(InstantMixState next) => state = next;
}

/// How many semantics nodes carry [text] in their label, tooltip or hint.
int snSemanticsNodesWith(WidgetTester tester, String text) {
  var n = 0;
  void visit(SemanticsNode node) {
    final d = node.getSemanticsData();
    if ('${d.label}|${d.tooltip}|${d.hint}'.contains(text)) n++;
    node.visitChildren((c) {
      visit(c);
      return true;
    });
  }

  visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
  return n;
}

Future<void> pumpBounded(WidgetTester tester) async {
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> snSettleAtFrameRate(WidgetTester tester) async {
  for (var i = 0; i < 120; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pumpAndSettle();
}

/// The bottom padding the page reads: the dock slot where the page runs under
/// a floating card (S2d), else 0 (the Docked strip keeps a reserve instead).
double snPageInset(WidgetTester tester) =>
    MediaQuery.paddingOf(tester.element(find.byType(HomeScreen).first)).bottom;

/// A point on the phone mini player, clear of its buttons.
Offset snMiniPlayerPoint(WidgetTester tester) =>
    Offset(120, tester.getCenter(find.byType(NavigationBar)).dy - 80 / 2 - 32);

double snNavBarOpacity(WidgetTester tester) => tester
    .widget<Opacity>(
      find
          .ancestor(
            of: find.byType(NavigationBar),
            matching: find.byType(Opacity),
          )
          .first,
    )
    .opacity;

/// `find.bySemanticsLabel` reads stale nodes of hidden widgets, so look at the
/// live semantics tree instead.
bool snNavBarInSemantics(WidgetTester tester) => tester
    .binding
    .renderViews
    .first
    .owner!
    .semanticsOwner!
    .rootSemanticsNode!
    .toStringDeep()
    .contains('Tab 4 of 4');

/// The bar is fully visible, in place, takes taps and is in semantics.
void snExpectNavBarShown(WidgetTester tester) {
  expect(snNavBarOpacity(tester), 1, reason: 'visible');
  expect(snNavBarInSemantics(tester), isTrue, reason: 'in semantics');
  final bar = find.byType(NavigationBar);
  expect(
    tester
        .hitTestOnBinding(tester.getCenter(bar))
        .path
        .map((entry) => entry.target),
    contains(tester.renderObject(bar)),
    reason: 'hit-testable',
  );
  expect(
    find.ancestor(
      of: bar,
      matching: find.byWidgetPredicate(
        (widget) => widget is IgnorePointer && widget.ignoring,
      ),
    ),
    findsNothing,
  );
}

List<Override> snAuthenticatedShellOverrides({
  PlaybackSnapshot playback = snActivePlayback,
  ValueNotifier<PlaybackSnapshot>? playing,
  ServerReachabilityStatus reachability = ServerReachabilityStatus.online,
  bool desktopRuntime = false,

  /// The waveform is on by default; the shell suites keep the plain seek line.
  bool plainSeekLine = true,
  LibrarySyncState sync = const LibrarySyncState.idle(),
  bool instrumental = false,
  NetworkType Function()? network,
  LyricsList lyrics = const LyricsList(),
  List<ListenBrainzDiscoverPlaylist> weeklyMixes =
      const <ListenBrainzDiscoverPlaylist>[],
}) {
  return <Override>[
    changelogToShowProvider.overrideWith((ref) async => null),
    // The Home update banner reads path_provider, which tests do not mock (#428).
    updateProvider.overrideWith((ref) async => null),
    dismissedUpdateProvider.overrideWith((ref) async => null),
    // Like the release notes row, the 1.5.0 notice is not part of the shell.
    integrationsNoticeVisibleProvider.overrideWithValue(false),
    initialSyncRequiredProvider.overrideWithValue(const AsyncData(false)),
    desktopPresentationRuntimeProvider.overrideWithValue(desktopRuntime),
    networkTypeProvider.overrideWith(
      (_) => network?.call() ?? NetworkType.wifi,
    ),
    if (plainSeekLine)
      waveformGateProvider.overrideWithValue(
        const WaveformGate(eligible: false, casting: false),
      ),
    nativeNetworkMeteredProvider.overrideWith((ref) async => true),
    desktopShortcutBindingsProvider.overrideWith(
      SnStaticDesktopShortcutBindingsNotifier.new,
    ),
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
        ServerReachabilityState(status: reachability),
      ),
    ),
    librarySyncControllerProvider.overrideWith(
      () => SnSeededLibrarySyncController(sync),
    ),
    homeRecentlyPlayedProvider.overrideWithValue(
      const AsyncData(<SongsTableData>[]),
    ),
    // Home's Radio shelf reads this; a failing fetch would leave a retry timer.
    radioStationsProvider.overrideWith(
      (ref) async => const <InternetRadioStation>[],
    ),
    homeRecentlyAddedProvider.overrideWithValue(const AsyncData(<Album>[])),
    homeFrequentAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
    homeRandomAlbumsProvider.overrideWithValue(const AsyncData(<Album>[])),
    listenBrainzDiscoverStreamProvider.overrideWithValue(
      AsyncData(weeklyMixes),
    ),
    artistInfoProvider.overrideWith((ref, artistId) async => null),
    scrobbleDispatchControllerProvider.overrideWith(
      SnNoopScrobbleDispatchController.new,
    ),
    playbackSnapshotProvider.overrideWith((ref) {
      if (playing == null) return Stream.value(playback);
      void changed() => ref.invalidateSelf();
      playing.addListener(changed);
      ref.onDispose(() => playing.removeListener(changed));
      return Stream.value(playing.value);
    }),
    lyricsProvider.overrideWith(
      (ref, songId) async => LyricsResolution(
        lyrics: lyrics,
        source: LyricsSource.serverPlain,
        instrumental: instrumental,
      ),
    ),
    packageInfoProvider.overrideWithValue(
      AsyncData<PackageInfo>(
        PackageInfo(
          appName: 'Navis',
          packageName: 'org.navis.app',
          version: '1.2.3',
          buildNumber: '42',
          buildSignature: '',
        ),
      ),
    ),
  ];
}

const PlaybackSnapshot snActivePlayback = PlaybackSnapshot(
  queueSongIds: <String>['song-1', 'song-2'],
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

const PlaybackSnapshot snRadioPlayback = PlaybackSnapshot(
  queueSongIds: <String>[],
  currentSongId: null,
  currentIndex: null,
  playing: true,
  processingState: AudioProcessingState.ready,
  position: Duration.zero,
  duration: Duration.zero,
  bufferedPosition: Duration.zero,
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.none,
  radioStation: RadioStationMetadata(
    stationId: 'radio-f2',
    stationName: 'Test Radio',
    streamUrl: 'https://example.com/radio',
  ),
);

const SongsTableData snLongMetadataSong = SongsTableData(
  id: 'song-1',
  title: 'A Long Track Title That Must Stay Legible Without Taking Over the Desktop Player',
  artistName: 'An Artist With A Deliberately Long Name For Metadata Coverage',
  albumName:
      'A Representative Album With Enough Metadata To Exercise The Layout',
  artistId: 'artist-1',
  albumId: 'album-1',
  isProvisional: false,
  isExternal: false,
);

const SongsTableData snVersionedSong = SongsTableData(
  id: 'song-1',
  title: 'A Long Track Title That Must Stay Legible Without Taking Over (Edit)',
  artistName: 'An Artist With A Deliberately Long Name For Metadata Coverage',
  albumName: 'A Representative Album',
  artistId: 'artist-1',
  albumId: 'album-1',
  isProvisional: false,
  isExternal: false,
);

const SongsTableData snRemoteMetadataSong = SongsTableData(
  id: 'song-1',
  title: 'A Remote Track With Clear Provenance',
  artistName: 'Remote Artist',
  albumName: 'Remote Album',
  artistId: 'artist-1',
  albumId: 'album-1',
  isProvisional: false,
  isExternal: true,
);

/// R7: the side panel's tab labels lay out whole (no ellipsis, no clipping by
/// the segmented button) whatever the text scale.
void expectSidePanelLabelsUnclipped(WidgetTester tester) {
  final button = tester.getRect(find.byType(SegmentedButton<String>));
  for (final key in const <String>['sidePanelTab-queue', 'sidePanelTab-info']) {
    final text = find.descendant(
      of: find.byKey(ValueKey<String>(key)),
      matching: find.byType(Text),
    );
    final paragraph = tester.renderObject<RenderParagraph>(text);
    expect(paragraph.didExceedMaxLines, isFalse, reason: '$key ellipsized');
    final rect = tester.getRect(text);
    expect(
      button.top <= rect.top + 0.5 && rect.bottom <= button.bottom + 0.5,
      isTrue,
      reason: '$key is clipped by the button: $rect vs $button',
    );
  }
}

/// The default phone Floating bar's slot with no system inset: 64 dp bar
/// + 8 dp clear. Pages read it as bottom padding on top of the dock slot.
const snCapsuleSlot = 72.0;

/// The Docked bar's slot (56): the floating dock card tests run over it, the
/// two-object split, because a Floating mini player + the Floating bar is one
/// merged object.
const snDockedSlot = 56.0;

IconButton desktopActionButton(WidgetTester tester, String key) {
  return tester.widget<IconButton>(
    find.descendant(
      of: find.byKey(ValueKey<String>(key)),
      matching: find.byType(IconButton),
    ),
  );
}

Future<void> focusDesktopQueueButton(WidgetTester tester) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    final label = FocusManager.instance.primaryFocus?.debugLabel ?? '';
    if (label.contains('desktopQueueToggle')) {
      return;
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  fail('Failed to focus desktop queue toggle via Tab traversal.');
}

Future<void> pumpDesktopLongMetadata(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final container = snCreateContainerWithDatabase(
    overrides: <Override>[
      ...snAuthenticatedShellOverrides(desktopRuntime: true),
      songByIdProvider.overrideWith(
        (ref, songId) => Stream.value(
          songId == snLongMetadataSong.id ? snLongMetadataSong : null,
        ),
      ),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: testNavisApp),
  );
  await tester.pumpAndSettle();
}
