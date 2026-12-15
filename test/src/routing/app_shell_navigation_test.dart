import 'dart:io' show Directory;
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/app.dart';
import 'package:navis/src/common_widgets/navis_modal_sheet.dart';
import 'package:navis/src/features/settings/presentation/appearance_layout.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        debugDefaultTargetPlatformOverride,
        debugPrint,
        defaultTargetPlatform,
        describeIdentity;
import 'package:flutter/rendering.dart'
    show RenderBox, RenderParagraph, debugPrintLayouts;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, SemanticsAction, SemanticsNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/l10n/app_localizations_en.dart';
import 'package:navis/src/common_widgets/desktop/desktop_context_menu.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/features/equalizer/presentation/eq_editor_screen.dart';
import 'package:navis/src/features/equalizer/presentation/eq_screen.dart';
import 'package:navis/src/features/settings/presentation/playback_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/appearance_preview_stages.dart';
import 'package:navis/src/features/settings/presentation/section_preview.dart';
import 'package:navis/src/features/settings/presentation/desktop_settings_screen.dart';
import 'package:navis/src/features/settings/presentation/settings_pane.dart';
import 'package:navis/src/features/settings/presentation/settings_search.dart';
import 'package:navis/src/features/settings/presentation/sync_settings_screen.dart';
import 'package:navis/src/routing/navigation_history.dart' show topLocationOf;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/api/models/listenbrainz_playlist.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/desktop_playback_progress.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/navis_tooltip.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/features/equalizer/presentation/eq_preset_library.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_device_settings_screen.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/utils/diagnostics_presentation_controller.dart';
import 'package:navis/src/utils/sync_diagnostics_overrides.dart';
import 'package:navis/src/database/daos/cache_system_state_dao.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/downloads/data/permanent_download_path_resolver.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/features/integrations/presentation/integrations_notice_card.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/home/presentation/listenbrainz_playlist_artwork.dart';
import 'package:navis/src/features/playlists/presentation/playlist_cover_thumb.dart';
import 'package:navis/src/features/playlists/presentation/playlist_providers.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/auth/presentation/session_route_provider.dart';
import 'package:navis/src/features/changelog/changelog_provider.dart';
import 'package:navis/src/api/models/internet_radio_station.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/library/domain/library_sync_state.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_provider.dart';
import 'package:navis/src/features/library/presentation/library_sync_sidebar_row.dart';
import 'package:navis/src/features/library/presentation/library_sync_status.dart';
import 'package:navis/src/features/onboarding/presentation/onboarding_provider.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/integrations/presentation/integrations_settings_screen.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/player/domain/instant_mix_state.dart';
import 'package:navis/src/features/player/domain/same_vibes_state.dart';
import 'package:navis/src/features/player/presentation/instant_mix_notifier.dart';
import 'package:navis/src/features/player/presentation/same_vibes_notifier.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/features/player/presentation/playback_seek_bar_style.dart'
    show AheadRangeTrackShape;
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:drift/drift.dart' show Value;
import 'package:navis/src/common_widgets/cover_art_source.dart';
import 'package:navis/src/features/home/presentation/cover_colour_field.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_background.dart';
import 'package:navis/src/features/settings/presentation/cache_settings_screen.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover.dart';
import 'package:navis/src/features/player/presentation/now_playing_actions.dart'
    show NowPlayingActionRow;
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/now_playing_queue_sheet.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/player/presentation/queue_track_row.dart';
import 'package:navis/src/features/player/presentation/scrobble_dispatch_provider.dart';
import 'package:navis/src/features/settings/data/external_scrobble_credentials.dart';
import 'package:navis/src/features/search/presentation/search_controller_provider.dart';
import 'package:navis/src/features/search/presentation/search_screen.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_router.dart';
import 'package:navis/src/routing/desktop_commands.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:navis/src/routing/navigation_service.dart';
import 'package:navis/src/utils/connectivity.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../helpers/adaptive_test_harness.dart';
import '../../helpers/fake_eq_controller.dart';
import '../../helpers/haptics_spy.dart';
import '../../helpers/fake_playback_handler.dart';

import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';

import '../../helpers/library_copy_api.dart';
import '../../helpers/test_database.dart';
import '../../helpers/test_theme.dart';

import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/features/settings/presentation/settings_screen.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

import '../../helpers/reachability_fakes.dart';

class _SeededLibrarySyncController extends _StaticLibrarySyncController {
  _SeededLibrarySyncController(this.seed);
  final LibrarySyncState seed;

  @override
  LibrarySyncState build() => seed;
}

class _StaticLibrarySyncController extends LibrarySyncController {
  static int forceFullSyncCalls = 0;

  @override
  LibrarySyncState build() => const LibrarySyncState.idle();

  @override
  Future<LibrarySyncState> forceFullSync({
    bool allowMeteredBroadOverride = false,
  }) async {
    forceFullSyncCalls++;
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
    return const LibrarySyncState.idle();
  }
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

class _RecordingLikePlaybackHandler implements NavisPlaybackHandler {
  int toggleLikeCalls = 0;
  Duration? sought;
  int seekCalls = 0;
  final previews = <Duration>[];
  int previewCancels = 0;

  @override
  Future<void> previewSeek(Duration position) async => previews.add(position);

  @override
  void cancelSeekPreview() => previewCancels++;

  PlaybackSnapshot playback = _activePlayback;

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

class _TransportRecordingHandler extends _RecordingLikePlaybackHandler {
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

class _StaticDesktopShortcutBindingsNotifier
    extends DesktopShortcutBindingsNotifier {
  @override
  Map<DesktopCommandAction, DesktopShortcutBinding?> build() {
    return defaultDesktopShortcutBindings();
  }
}

class _MutablePlaybackController extends Notifier<PlaybackSnapshot> {
  @override
  PlaybackSnapshot build() => _activePlayback;

  PlaybackSnapshot get snapshot => state;

  set snapshot(PlaybackSnapshot value) => state = value;
}

final _mutablePlaybackProvider =
    NotifierProvider<_MutablePlaybackController, PlaybackSnapshot>(
      _MutablePlaybackController.new,
    );

class _RecordingAdjustments extends PlaybackAdjustmentController {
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

ProviderContainer _createContainerWithDatabase({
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
        downloadServiceProvider.overrideWith((ref) => _IdleDownloadService()),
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
Future<void> _pinClassicNowPlaying(ProviderContainer container) async {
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
class _MemoryScrobbleCredentialStore
    implements ExternalScrobbleCredentialStore {
  @override
  Future<void> clearListenBrainzToken() async {}

  @override
  Future<String?> readListenBrainzToken() async => null;

  @override
  Future<void> saveListenBrainzToken(String value) async {}
}

class _ScriptedSameVibes extends SameVibesNotifier {
  @override
  SameVibesState build() => const SameVibesState.inactive();

  void emit(SameVibesState next) => state = next;
}

class _ScriptedInstantMix extends InstantMixNotifier {
  @override
  InstantMixState build() => const InstantMixState.inactive();

  void emit(InstantMixState next) => state = next;
}

/// How many semantics nodes carry [text] in their label, tooltip or hint.
int _semanticsNodesWith(WidgetTester tester, String text) {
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

Future<void> _settleAtFrameRate(WidgetTester tester) async {
  for (var i = 0; i < 120; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pumpAndSettle();
}

/// The bottom padding the page reads: the dock slot where the page runs under
/// a floating card (S2d), else 0 (the Docked strip keeps a reserve instead).
double _pageInset(WidgetTester tester) =>
    MediaQuery.paddingOf(tester.element(find.byType(HomeScreen).first)).bottom;

/// A point on the phone mini player, clear of its buttons.
Offset _miniPlayerPoint(WidgetTester tester) =>
    Offset(120, tester.getCenter(find.byType(NavigationBar)).dy - 80 / 2 - 32);

double _navBarOpacity(WidgetTester tester) => tester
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
bool _navBarInSemantics(WidgetTester tester) => tester
    .binding
    .renderViews
    .first
    .owner!
    .semanticsOwner!
    .rootSemanticsNode!
    .toStringDeep()
    .contains('Tab 4 of 4');

/// The bar is fully visible, in place, takes taps and is in semantics.
void _expectNavBarShown(WidgetTester tester) {
  expect(_navBarOpacity(tester), 1, reason: 'visible');
  expect(_navBarInSemantics(tester), isTrue, reason: 'in semantics');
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

List<Override> _authenticatedShellOverrides({
  PlaybackSnapshot playback = _activePlayback,
  ValueNotifier<PlaybackSnapshot>? playing,
  ServerReachabilityStatus reachability = ServerReachabilityStatus.online,
  bool desktopRuntime = false,
  LibrarySyncState sync = const LibrarySyncState.idle(),
  bool instrumental = false,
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
    networkTypeProvider.overrideWithValue(NetworkType.wifi),
    desktopShortcutBindingsProvider.overrideWith(
      _StaticDesktopShortcutBindingsNotifier.new,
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
      () => _SeededLibrarySyncController(sync),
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
      _NoopScrobbleDispatchController.new,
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

const PlaybackSnapshot _activePlayback = PlaybackSnapshot(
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

const PlaybackSnapshot _radioPlayback = PlaybackSnapshot(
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

const SongsTableData _longMetadataSong = SongsTableData(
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

const SongsTableData _versionedSong = SongsTableData(
  id: 'song-1',
  title: 'A Long Track Title That Must Stay Legible Without Taking Over (Edit)',
  artistName: 'An Artist With A Deliberately Long Name For Metadata Coverage',
  albumName: 'A Representative Album',
  artistId: 'artist-1',
  albumId: 'album-1',
  isProvisional: false,
  isExternal: false,
);

const SongsTableData _remoteMetadataSong = SongsTableData(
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

void main() {
  testWidgets('download folder requests use the existing app notice', (
    tester,
  ) async {
    final notices = StreamController<DownloadFolderProblem>.broadcast();
    addTearDown(notices.close);
    final container = _createContainerWithDatabase(
      overrides: [
        ..._authenticatedShellOverrides(),
        downloadFolderNoticeProvider.overrideWith((ref) => notices.stream),
        downloadFolderProblemProvider.overrideWith(
          (ref) => Stream.value(DownloadFolderProblem.unset),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    notices.add(DownloadFolderProblem.unset);
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Downloads are queued. Choose a custom folder or use app storage to continue.',
      ),
      findsOneWidget,
    );
    // The hold banner is not on screen until the action opens Settings ->
    // Downloads, where it lives.
    expect(
      find.byKey(const ValueKey<String>('downloadsFolderHoldBanner')),
      findsNothing,
    );
    await tester.tap(find.text('Open Downloads'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('downloadsFolderHoldBanner')),
      findsOneWidget,
    );
  });

  group('Same Vibes and Instant Mix notices', () {
    Future<(_ScriptedSameVibes, _ScriptedInstantMix)> pumpShell(
      WidgetTester tester,
    ) async {
      final vibes = _ScriptedSameVibes();
      final mix = _ScriptedInstantMix();
      final container = _createContainerWithDatabase(
        overrides: [
          ..._authenticatedShellOverrides(),
          preferredMixModeProvider.overrideWithValue(
            PreferredMixMode.sameVibesLastFm,
          ),
          sameVibesProvider.overrideWith(() => vibes),
          instantMixProvider.overrideWith(() => mix),
          externalScrobbleCredentialStoreProvider.overrideWithValue(
            _MemoryScrobbleCredentialStore(),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return (vibes, mix);
    }

    testWidgets('a rejected Last.fm key offers Open Integrations', (
      tester,
    ) async {
      final (vibes, _) = await pumpShell(tester);
      vibes.emit(const SameVibesState(error: SameVibesError.invalidKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.textContaining('Last.fm rejected the API key'),
        findsOneWidget,
      );
      await tester.tap(find.text('Open Integrations'));
      await tester.pumpAndSettle();
      expect(find.byType(IntegrationsSettingsScreen), findsOneWidget);
    });

    testWidgets('other Same Vibes errors carry no action', (tester) async {
      final (vibes, _) = await pumpShell(tester);
      vibes.emit(const SameVibesState(error: SameVibesError.rateLimited));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.textContaining('Last.fm is limiting requests'),
        findsOneWidget,
      );
      expect(find.text('Open Integrations'), findsNothing);
    });

    testWidgets('starting and stopping a mix raise no notice', (tester) async {
      final (vibes, mix) = await pumpShell(tester);
      vibes.emit(const SameVibesState(active: true, seedSongId: 's1'));
      mix.emit(const InstantMixState(active: true, seedSongId: 's1'));
      await tester.pump(const Duration(seconds: 1));
      vibes.emit(const SameVibesState.inactive());
      mix.emit(const InstantMixState.inactive());
      await tester.pump(const Duration(seconds: 8));
      expect(find.textContaining('Same Vibes'), findsNothing);
      expect(find.textContaining('Instant Mix started'), findsNothing);
      expect(find.textContaining('similar track'), findsNothing);
    });
  });

  testWidgets(
    'desktop times preview a drag and release through the existing handler',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 600);
      addTearDown(tester.view.reset);
      final handler = _RecordingLikePlaybackHandler();
      final container = _createContainerWithDatabase(
        overrides: [
          ..._authenticatedShellOverrides(desktopRuntime: true),
          audioHandlerProvider.overrideWithValue(handler),
          playbackPositionProvider.overrideWith(
            (ref) => Stream.value(const Duration(seconds: 42)),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      expect(find.text('0:42'), findsWidgets);
      expect(find.text('3:30'), findsWidgets);
      final finder = find.byKey(const ValueKey('desktopPlayerSeekSlider'));
      final slider = tester.widget<Slider>(finder);
      slider.onChangeStart!(90000);
      slider.onChanged!(90000);
      await tester.pump();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('desktopPlayerElapsed')))
            .data,
        '1:30',
      );
      expect(handler.sought, isNull);
      tester.widget<Slider>(finder).onChangeEnd!(90000);
      await tester.pump();
      expect(handler.sought, const Duration(seconds: 90));
      expect(tester.takeException(), isNull);
    },
  );

  for (final bar in ['desktop', 'compact', 'nowPlaying']) {
    testWidgets(
      '$bar seek drag rests, moves, releases and cancels occurrences',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = bar == 'compact'
            ? const Size(560, 360)
            : const Size(800, 900);
        addTearDown(tester.view.reset);
        final handler = _RecordingLikePlaybackHandler();
        final window = DesktopWindowController.fallback(desktopRuntime: true);
        if (bar == 'compact') await window.setMiniPlayerMode(true);
        final container = _createContainerWithDatabase(
          overrides: [
            ..._authenticatedShellOverrides(
              desktopRuntime: bar == 'desktop' || bar == 'compact',
            ),
            audioHandlerProvider.overrideWithValue(handler),
            playerStateProvider.overrideWith(
              (ref) => ref.watch(_mutablePlaybackProvider),
            ),
            desktopWindowControllerProvider.overrideWith((ref) => window),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        if (bar == 'nowPlaying') {
          container.read(playerOverlayStackProvider.notifier).expand();
          await tester.pumpAndSettle();
        }
        final slider = switch (bar) {
          'desktop' => find.byKey(const ValueKey('desktopPlayerSeekSlider')),
          'compact' => find.byKey(
            const ValueKey('desktopMiniPlayerSeekSlider'),
          ),
          _ => find.byKey(const ValueKey('nowPlayingSeekSlider')),
        };
        expect(slider, findsOneWidget);
        for (var i = 0; i < 10; i++) {
          tester.widget<Slider>(slider).onChanged!(60000 + i * 1000);
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(handler.previews, isEmpty);
        await tester.pump(const Duration(milliseconds: 149));
        expect(handler.previews, isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        expect(handler.previews, [const Duration(seconds: 69)]);
        expect(handler.seekCalls, 0);
        tester.widget<Slider>(slider).onChangeEnd!(70000);
        await tester.pump();
        expect(handler.seekCalls, 1);
        expect(handler.sought, const Duration(seconds: 70));
        for (final changed in [
          _activePlayback.copyWith(currentIndex: 1),
          _activePlayback.copyWith(currentSongId: 'song-2', currentIndex: 1),
        ]) {
          tester.widget<Slider>(slider).onChanged!(80000);
          await tester.pump(const Duration(milliseconds: 250));
          final before = handler.previewCancels;
          container.read(_mutablePlaybackProvider.notifier).snapshot = changed;
          await tester.pump();
          expect(handler.previewCancels, greaterThan(before));
        }
        final beforeKeyboard = handler.previews.length;
        tester.widget<Slider>(slider).onChanged!(90000);
        tester.widget<Slider>(slider).onChangeEnd!(90000);
        await tester.pump(const Duration(milliseconds: 300));
        expect(handler.previews.length, beforeKeyboard);
        expect(handler.seekCalls, 2);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  // A seek past the download: the cached range 0:20 and the player's own
  // range from 1:00 to 1:30.
  const detachedBuffer = PlaybackBufferState(
    songId: 'song-1',
    bufferedPosition: Duration(seconds: 20),
    aheadStart: Duration(minutes: 1),
    aheadEnd: Duration(minutes: 1, seconds: 30),
  );

  void expectAheadRange(WidgetTester tester, Finder slider) {
    final shape = SliderTheme.of(tester.element(slider)).trackShape;
    expect(shape, isA<AheadRangeTrackShape>());
    expect((shape! as AheadRangeTrackShape).start, 60000);
    expect((shape as AheadRangeTrackShape).end, 90000);
    expect(tester.widget<Slider>(slider).secondaryTrackValue, 20000);
  }

  testWidgets('the desktop player bar draws the ahead range', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);
    final container = _createContainerWithDatabase(
      overrides: [
        ..._authenticatedShellOverrides(desktopRuntime: true),
        playbackBufferStateProvider.overrideWithValue(
          const AsyncData(detachedBuffer),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    expectAheadRange(
      tester,
      find.byKey(const ValueKey('desktopPlayerSeekSlider')),
    );
  });

  testWidgets('the shell initializes the download service at launch', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );
    // The production provider starts recovery on creation, before any download
    // control is used. Keep this shell subscription even with an idle owner.
    expect(container.read(downloadServiceProvider.exists), isFalse);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    expect(container.read(downloadServiceProvider.exists), isTrue);
  });

  testWidgets('desktop player tooltip cycles keep semantics consistent', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 250));
    for (final key in <String>[
      'desktopPlayerFavoriteButton',
      'desktopPlayerLyricsButton',
      'desktopQueueButton',
      'desktopPlayerMiniPlayerButton',
    ]) {
      final target = find.byKey(ValueKey<String>(key));
      expect(target, findsOneWidget);
      final semanticNode = tester.getSemantics(target);
      final semanticId = semanticNode.id;
      final label = semanticNode.label;
      for (var cycle = 0; cycle < 3; cycle++) {
        await mouse.moveTo(tester.getCenter(target));
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byKey(NavisTooltip.defaultBubbleKey), findsOneWidget);
        expect(tester.getSemantics(target).id, semanticId);
        expect(tester.getSemantics(target).label, label);
        await mouse.moveTo(const Offset(400, 250));
        await tester.pumpAndSettle();
        expect(find.byKey(NavisTooltip.defaultBubbleKey), findsNothing);
        expect(tester.takeException(), isNull);
      }
    }
    await mouse.removePointer();
    semantics.dispose();
  });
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
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == _longMetadataSong.id ? _longMetadataSong : null,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
  }

  // The rail estimates whether the Library sections fit under the tiles; a wrong
  // estimate overflows the column. Swept in steps of 4 px through the window
  // heights where the estimate flips, for every navbar style and for text
  // below, at and above 100%.
  for (final style in <String>['comfortable', 'compact', 'icons']) {
    for (final scale in <double>[0.8, 0.9, 1.0, 1.15, 1.3, 1.5, 1.75, 2.0]) {
      for (final withPlayer in <bool>[false, true]) {
        testWidgets(
          'desktop $style rail never overflows at ${(scale * 100).round()} percent '
          'text${withPlayer ? ' with the player' : ''}',
          (tester) async {
            tester.view.devicePixelRatio = 1;
            addTearDown(() {
              tester.view.resetPhysicalSize();
              tester.view.resetDevicePixelRatio();
            });
            final container = _createContainerWithDatabase(
              overrides: <Override>[
                ..._authenticatedShellOverrides(
                  desktopRuntime: true,
                  playback: withPlayer
                      ? _activePlayback
                      : const PlaybackSnapshot.idle(),
                ),
                desktopNavbarStyleProvider.overrideWithValue(style),
                showLikedPageProvider.overrideWithValue(true),
                showArtistsPageProvider.overrideWithValue(true),
                showGenresPageProvider.overrideWithValue(true),
                showPlaylistsPageProvider.overrideWithValue(true),
                showRadioPageProvider.overrideWithValue(true),
              ],
            );
            await _pinClassicNowPlaying(container);
            for (var height = 640; height <= 1100; height += 4) {
              tester.view.physicalSize = Size(1280, height.toDouble());
              await tester.pumpWidget(
                MediaQuery(
                  data: MediaQueryData.fromView(tester.view)
                      .copyWith(textScaler: TextScaler.linear(scale)),
                  child: UncontrolledProviderScope(
                    container: container,
                    child: testNavisApp,
                  ),
                ),
              );
              await tester.pumpAndSettle();
              expect(
                tester.takeException(),
                isNull,
                reason: 'rail overflow at 1280x$height, $style, text $scale',
              );
            }
            await tester.pump(const Duration(milliseconds: 201));
          },
        );
      }
    }
  }

  testWidgets('phone layout uses bottom navigation', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(599, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).labelBehavior,
      NavigationDestinationLabelBehavior.onlyShowSelected,
    );
  });

  testWidgets(
    'phone bottom navigation is 64 tall on iOS and the default elsewhere',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(599, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(
        tester.getSize(find.byType(NavigationBar)).height,
        defaultTargetPlatform == TargetPlatform.iOS ? 64.0 : 80.0,
      );
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('offline status uses a neutral retrying surface on desktop', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(
        reachability: ServerReachabilityStatus.offline,
        desktopRuntime: true,
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final offlineMessage = find.text('Offline. Retrying…');
    expect(offlineMessage, findsOneWidget);
    final banner = find
        .ancestor(of: offlineMessage, matching: find.byType(Material))
        .first;
    expect(
      tester.widget<Material>(banner).color,
      Theme.of(tester.element(banner)).colorScheme.surfaceContainerHigh,
    );
  });

  testWidgets('medium tablet layout keeps bottom navigation', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
  });

  testWidgets('expanded tablet layout uses side navigation at 840+ width', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(840, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets(
    'desktop-wide shell uses unified desktop sidebar and player bar',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(desktopRuntime: true),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktopSidebarRegion')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('desktopPlayerBar')), findsOneWidget);
      expect(find.byKey(const ValueKey('railMiniPlayer')), findsNothing);
      expect(find.byType(ExpandablePlayerSheet), findsNothing);
      expect(find.byIcon(Icons.open_in_full), findsNothing);
      expect(container.read(playerSheetExpandedProvider), isFalse);

      await tester.tap(find.byKey(const ValueKey('desktopQueueButton')));
      await tester.pumpAndSettle();

      // S4 flip: from 1200 px the queue button docks the panel beside the
      // page instead of raising the queue route; a page tap leaves it open.
      expect(find.byKey(const ValueKey('sidePanel')), findsOneWidget);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(container.read(playerSheetExpandedProvider), isFalse);

      await tester.tapAt(const Offset(360, 40));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('sidePanel')), findsOneWidget);

      // Clicking the desktop player bar no longer opens the expanded player;
      // the whole-bar InkWell was removed. Verify the bar itself is still present.
      expect(find.byKey(const ValueKey('desktopPlayerBar')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final style in <String>['neutral', 'pastel', 'immersive', 'night']) {
    testWidgets('OLED $style desktop sidebar and player bar are pure black', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        themeMode: 'oled',
        colorStyle: style,
      );
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final sidebar = find
          .ancestor(
            of: find.byKey(const ValueKey<String>('desktopSidebarRegion')),
            matching: find.byType(Material),
          )
          .first;
      expect(tester.widget<Material>(sidebar).color, Colors.black);
      expect(
        tester
            .widget<Material>(
              find.byKey(const ValueKey<String>('desktopPlayerBar')),
            )
            .color,
        Colors.black,
      );
    });
  }

  testWidgets('desktop sidebar autohide retains an icon-only navigation rail', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final settings = const AppSettingsModel.defaults().copyWith(
      desktopNavbarAutohide: true,
    );
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        appSettingsProvider.overrideWithValue(AsyncData(settings)),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final rail = find.byKey(const ValueKey<String>('desktopAutohideRail'));
    expect(rail, findsOneWidget);
    expect(tester.getSize(rail).width, 72);
    final home = find.descendant(
      of: rail,
      matching: find.byIcon(Icons.home_rounded),
    );
    expect(home, findsOneWidget);
    // The rail is laid out expanded and clipped: its label exists but lies
    // beyond the 72 px strip.
    final label = find.descendant(of: rail, matching: find.text('Home'));
    expect(tester.getRect(label).left, greaterThanOrEqualTo(72));
    expect(tester.takeException(), isNull);
  });

  group('desktop sidebar sizes', () {
    test('Default is the narrow style', () {
      expect(const AppSettingsModel.defaults().desktopNavbarStyle, 'compact');
    });

    Future<void> pump(WidgetTester tester, String style) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        desktopNavbarStyle: style,
      );
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
    }

    final sidebar = find.byKey(const ValueKey<String>('desktopSidebarRegion'));
    final home = find.descendant(of: sidebar, matching: find.text('Home'));

    for (final style in <String>['compact', 'comfortable']) {
      testWidgets(
        '$style is the 240 sidebar with 14 sp labels and 40 px rows',
        (tester) async {
          await pump(tester, style);
          expect(tester.getSize(sidebar).width, 240);
          expect(tester.widget<Text>(home).style?.fontSize, 14);
          final tile = tester.getSize(
            find.byKey(const ValueKey('railNavTile-0')),
          );
          expect(tile.height, 40);
          expect(tile.width, 216, reason: '12 px inset each side');
          // Icon centre x = 12 + 12 + 12: the middle of the 72 strip.
          expect(
            tester
                .getCenter(
                  find.descendant(
                    of: sidebar,
                    matching: find.byIcon(Icons.home_rounded),
                  ),
                )
                .dx,
            36,
          );
        },
      );
    }

    testWidgets('Icons is the 72 rail with 48 x 44 tiles', (tester) async {
      await pump(tester, 'icons');
      expect(tester.getSize(sidebar).width, 72);
      final tile = tester.getSize(find.byKey(const ValueKey('railNavTile-0')));
      expect(tile, const Size(48, 44));
    });
  });

  group('desktop sidebar Playlists (S3a)', () {
    PlaylistsTableData playlist(String id, String name, {String? owner}) =>
        PlaylistsTableData(
          id: id,
          name: name,
          owner: owner ?? 'alice',
          isLocal: false,
          songCount: 3,
        );

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      List<PlaylistsTableData> playlists = const <PlaylistsTableData>[],
      bool showPlaylists = true,
      bool autohide = false,
      double textScale = 1,
      List<Override> extra = const <Override>[],
      List<ListenBrainzDiscoverPlaylist> weeklyMixes =
          const <ListenBrainzDiscoverPlaylist>[],
    }) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        desktopNavbarAutohide: autohide,
        showPlaylistsPage: showPlaylists,
      );
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            desktopRuntime: true,
            weeklyMixes: weeklyMixes,
          ),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
          playlistListProvider.overrideWith((ref) => Stream.value(playlists)),
          ...extra,
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      // Weekly mix covers animate for as long as they are shown.
      if (weeklyMixes.isEmpty) {
        await tester.pumpAndSettle();
      } else {
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      return container;
    }

    // The detail page a tapped row opens needs its streams stubbed, or the
    // test never tears down.
    List<Override> detailOverrides(PlaylistsTableData p) => <Override>[
      playlistByIdProvider(p.id).overrideWith((ref) => Stream.value(p)),
      playlistSongsProvider(p.id)
          .overrideWith((ref) => Stream.value(const <SongsTableData>[])),
      playlistDetailSyncProvider(p.id).overrideWith((ref) async {}),
    ];

    final list = find.byKey(const ValueKey<String>('desktopSidebarPlaylists'));
    final newButton = find.byKey(
      const ValueKey<String>('desktopSidebarNewPlaylist'),
    );
    Finder row(String id) =>
        find.byKey(ValueKey<String>('desktopSidebarPlaylist-$id'));
    final anyRow = find.byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith(
            'desktopSidebarPlaylist-',
          ),
    );
    final rail = find.byKey(const ValueKey<String>('desktopAutohideRail'));

    testWidgets('lists yours then others, each by name', (tester) async {
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[
          playlist('z', 'Zed'),
          playlist('a', 'Alpha', owner: 'bob'),
          playlist('m', 'Mid'),
        ],
      );
      expect(list, findsOneWidget);
      final ys = <double>[
        for (final id in <String>['m', 'z', 'a']) tester.getTopLeft(row(id)).dy,
      ];
      expect(ys[0], lessThan(ys[1]));
      expect(ys[1], lessThan(ys[2]));
      expect(tester.getSize(row('m')).height, 40);
      expect(find.text('Playlists'), findsWidgets);
    });

    testWidgets('plus opens the create dialog', (tester) async {
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[playlist('p1', 'Road Trip')],
      );
      await tester.tap(newButton);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('server mixes list under Made for You, as in Library', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[
          playlist('z', 'Zed'),
          playlist('a', 'Alpha', owner: 'bob'),
        ],
        weeklyMixes: <ListenBrainzDiscoverPlaylist>[
          ListenBrainzDiscoverPlaylist(
            playlist: ListenBrainzPlaylist(
              identifier: 'exploration',
              title: 'Weekly Exploration',
              sourcePatch: 'weekly-exploration',
              tracks: <ListenBrainzPlaylistTrack>[],
            ),
            recommendations: <ListenBrainzResolvedRecommendation>[],
          ),
        ],
      );
      final mix = row('virtual:listenbrainz:weekly-exploration');
      expect(mix, findsOneWidget);
      // Home also has a Made for You shelf; this is the sidebar's heading.
      final heading = find.descendant(
        of: find.byKey(const ValueKey<String>('desktopSidebarPlaylists')),
        matching: find.text('Made for You'),
      );
      expect(heading, findsOneWidget);
      final ys = <double>[
        tester.getTopLeft(row('z')).dy,
        tester.getTopLeft(mix).dy,
        tester.getTopLeft(row('a')).dy,
      ];
      expect(ys[0], lessThan(ys[1]));
      expect(ys[1], lessThan(ys[2]));
      expect(
        tester.getTopLeft(heading).dy,
        allOf(greaterThan(ys[0]), lessThan(ys[1])),
      );
    });

    testWidgets('a row opens its playlist', (tester) async {
      final road = playlist('p1', 'Road Trip');
      final container = await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[road],
        extra: detailOverrides(road),
      );
      await tester.tap(row('p1'));
      await tester.pump(const Duration(milliseconds: 400));
      final router = container.read(appRouterProvider);
      expect(
        topLocationOf(router.routerDelegate.currentConfiguration).path,
        AppRoutes.playlist('p1'),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('300 playlists build lazily and never move the nav tiles', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[
          for (var i = 0; i < 300; i++)
            playlist('p$i', 'Playlist ${i.toString().padLeft(3, '0')}'),
        ],
      );
      expect(anyRow.evaluate().length, lessThan(40));
      final tile = tester.getTopLeft(
        find.byKey(const ValueKey('railNavTile-0')),
      );
      await tester.drag(list, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('railNavTile-0'))),
        tile,
      );
      expect(row('p0'), findsNothing);
    });

    testWidgets('no playlists shows one muted row and the plus', (
      tester,
    ) async {
      // Signed-in profiles also list Trending Now; none of that here.
      await pump(
        tester,
        const Size(1280, 900),
        extra: <Override>[
          playlistLibraryItemsProvider.overrideWithValue(
            const AsyncData(<PlaylistLibraryItem>[]),
          ),
        ],
      );
      expect(find.text('No Playlists Yet'), findsOneWidget);
      expect(newButton, findsOneWidget);
      expect(anyRow, findsNothing);
    });

    testWidgets('Page Visibility off hides the whole block', (tester) async {
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[playlist('p1', 'Road Trip')],
        showPlaylists: false,
      );
      expect(list, findsNothing);
      expect(newButton, findsNothing);
      expect(find.text('No Playlists Yet'), findsNothing);
    });

    // Library sections show inline only while Library is the open branch.
    Future<void> openLibrary(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    }

    final section = find.byKey(const ValueKey('railLibrarySection-albums'));
    final many = <PlaylistsTableData>[
      for (var i = 0; i < 300; i++) playlist('p$i', 'P$i'),
    ];

    for (final (height, sectionsFit) in <(double, bool)>[
      (900, true),
      (480, false),
    ]) {
      testWidgets('300 playlists never change whether Library sections fit '
          '(${height.toInt()} high)', (tester) async {
        await pump(tester, Size(1280, height), playlists: many);
        await openLibrary(tester);
        expect(section.evaluate().isNotEmpty, sectionsFit);
      });
    }

    testWidgets('the block is omitted when not even one row fits', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1280, 300),
        playlists: <PlaylistsTableData>[playlist('p1', 'Road Trip')],
      );
      expect(list, findsNothing);
      expect(newButton, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('2.0x text at 1280x800 does not overflow', (tester) async {
      await pump(
        tester,
        const Size(1280, 800),
        playlists: <PlaylistsTableData>[
          for (var i = 0; i < 20; i++) playlist('p$i', 'Playlist number $i'),
        ],
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'the 72 icon form shows 28 px covers with tooltips and a plus',
      (tester) async {
        await pump(
          tester,
          const Size(1000, 800),
          playlists: <PlaylistsTableData>[playlist('p1', 'Road Trip')],
        );
        expect(tester.getSize(row('p1')), const Size(48, 40));
        expect(
          find.byWidgetPredicate(
            (widget) => widget is NavisTooltip && widget.message == 'Road Trip',
          ),
          findsOneWidget,
        );
        expect(newButton, findsOneWidget);
        expect(tester.getSize(newButton).width, 48);
        expect(find.text('Road Trip'), findsNothing);
      },
    );

    testWidgets('the 72 form row is a tappable button named by the playlist', (
      tester,
    ) async {
      final road = playlist('p1', 'Road Trip');
      final handle = tester.ensureSemantics();
      final container = await pump(
        tester,
        const Size(1000, 800),
        playlists: <PlaylistsTableData>[road],
        extra: detailOverrides(road),
      );
      final data = tester.getSemantics(row('p1')).getSemanticsData();
      expect(data.label, 'Road Trip');
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      tester.semantics.tap(find.semantics.byLabel('Road Trip'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        topLocationOf(
          container.read(appRouterProvider).routerDelegate.currentConfiguration,
        ).path,
        AppRoutes.playlist('p1'),
      );
      handle.dispose();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('the 240 form row reads the name once', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[playlist('p1', 'Road Trip')],
      );
      expect(tester.getSemantics(row('p1')).label, 'Road Trip');
      handle.dispose();
    });

    testWidgets('covers: device mosaic, server cover, mix and Trending', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1280, 900),
        playlists: <PlaylistsTableData>[
          const PlaylistsTableData(
            id: 'local:dev',
            name: 'Device Mix',
            owner: 'alice',
            isLocal: true,
            songCount: 2,
          ),
          const PlaylistsTableData(
            id: 'srv',
            name: 'Server Mix',
            owner: 'alice',
            isLocal: false,
            songCount: 3,
            coverArt: 'pl-srv',
          ),
        ],
        weeklyMixes: <ListenBrainzDiscoverPlaylist>[
          ListenBrainzDiscoverPlaylist(
            playlist: ListenBrainzPlaylist(
              identifier: 'exploration',
              title: 'Weekly Exploration',
              sourcePatch: 'weekly-exploration',
              tracks: <ListenBrainzPlaylistTrack>[],
            ),
            recommendations: <ListenBrainzResolvedRecommendation>[],
          ),
        ],
        extra: <Override>[
          devicePlaylistCoverArtIdsProvider.overrideWith(
            (ref) => Stream.value(const <String, List<String>>{
              'local:dev': <String>['art-a', 'art-b'],
            }),
          ),
        ],
      );
      // The device covers stream in after the first frames.
      await tester.pump(const Duration(seconds: 1));
      Finder inRow(String id, Type type) =>
          find.descendant(of: row(id), matching: find.byType(type));
      expect(
        tester
            .widget<PlaylistCoverMosaic>(
              inRow('local:dev', PlaylistCoverMosaic),
            )
            .coverArtIds,
        <String>['art-a', 'art-b'],
      );
      expect(inRow('srv', PlaylistCoverMosaic), findsNothing);
      expect(
        tester.widget<CoverArtImage>(inRow('srv', CoverArtImage)).coverArtId,
        'pl-srv',
      );
      expect(
        inRow(
          'virtual:listenbrainz:weekly-exploration',
          ListenBrainzPlaylistArtwork,
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<PlaylistCoverMosaic>(
              inRow(trendingVirtualPlaylistId, PlaylistCoverMosaic),
            )
            .fallbackIcon,
        Icons.trending_up_rounded,
      );
    });

    testWidgets('autohide: a closed overlay keeps rows out of focus and a tap '
        'closes the open one', (tester) async {
      await pump(
        tester,
        const Size(1280, 900),
        autohide: true,
        playlists: <PlaylistsTableData>[playlist('p1', 'Road Trip')],
        extra: detailOverrides(playlist('p1', 'Road Trip')),
      );
      expect(tester.getSize(rail).width, 72);
      bool excluded() => tester
          .widgetList<ExcludeFocus>(
            find.ancestor(of: row('p1'), matching: find.byType(ExcludeFocus)),
          )
          .any((widget) => widget.excluding);
      expect(excluded(), isTrue);
      // The cover centre sits on the strip's centre line (x 36).
      expect(
        tester
            .getCenter(
              find.descendant(
                of: row('p1'),
                matching: find.byType(PlaylistCoverThumb),
              ),
            )
            .dx,
        closeTo(36, 0.01),
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 240);
      expect(excluded(), isFalse);
      await tester.tap(row('p1'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 72);
    });
  });

  group('desktop sidebar 1100 gate (S3a)', () {
    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      bool reduce = false,
      String style = 'compact',
      bool autohide = false,
    }) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduce);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        desktopNavbarStyle: style,
        desktopNavbarAutohide: autohide,
      );
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    final sidebar = find.byKey(const ValueKey<String>('desktopSidebarRegion'));
    final rail = find.byKey(const ValueKey<String>('desktopAutohideRail'));

    int branch(WidgetTester tester) => tester
        .widget<StatefulNavigationShell>(find.byType(StatefulNavigationShell))
        .currentIndex;

    Future<void> ctrl2(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    for (final (size, autohide) in <(Size, bool)>[
      (const Size(1280, 900), false),
      (const Size(1000, 800), false),
      (const Size(1280, 900), true),
    ]) {
      testWidgets('Ctrl+2 opens Library at ${size.width.toInt()}'
          '${autohide ? ' with auto-hide' : ''}', (tester) async {
        await pump(tester, size, autohide: autohide);
        expect(branch(tester), 0);
        await ctrl2(tester);
        await tester.pump(const Duration(milliseconds: 400));
        expect(branch(tester), 1);
        if (autohide) {
          // The keyboard expand request flashes the overlay open for 1.6 s.
          expect(tester.getSize(rail).width, greaterThan(72));
          await tester.pump(const Duration(seconds: 2));
          await tester.pumpAndSettle();
          expect(tester.getSize(rail).width, 72);
        }
      });
    }

    testWidgets('autohide below 1100 is an inert 72 rail', (tester) async {
      await pump(tester, const Size(1000, 800), autohide: true);
      expect(tester.getSize(rail).width, 72);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 72);
    });

    testWidgets('resizing below 1100 while the overlay is open leaves an inert '
        '72 rail', (tester) async {
      await pump(tester, const Size(1280, 900), autohide: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 240);

      tester.view.physicalSize = const Size(1000, 900);
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 72);
      await mouse.moveTo(const Offset(900, 300));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 72);
      expect(tester.takeException(), isNull);
    });

    testWidgets('1099 is icons, 1100 is the full sidebar', (tester) async {
      await pump(tester, const Size(1099, 800));
      expect(tester.getSize(sidebar).width, 72);
      tester.view.physicalSize = const Size(1100, 800);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 240);
    });

    testWidgets('800x600 is always icons and the page starts at 73', (
      tester,
    ) async {
      await pump(tester, const Size(800, 600));
      expect(tester.getSize(sidebar).width, 72);
      expect(
        tester.getRect(find.byType(DesktopNavigationPresentationScope)).left,
        73,
      );
    });

    testWidgets('resizing 1280 -> 1099 -> 1280 keeps the branch and Library '
        'section', (tester) async {
      final container = await pump(tester, const Size(1280, 900));
      await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('railLibrarySection-liked')));
      await tester.pumpAndSettle();
      expect(container.read(librarySectionProvider), LibrarySection.liked);
      expect(tester.getSize(sidebar).width, 240);

      tester.view.physicalSize = const Size(1099, 900);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 72);
      expect(find.byType(TabBar), findsOneWidget);

      tester.view.physicalSize = const Size(1280, 900);
      await tester.pumpAndSettle();
      expect(tester.getSize(sidebar).width, 240);
      expect(container.read(librarySectionProvider), LibrarySection.liked);
      expect(
        find.byKey(const ValueKey('railLibrarySection-liked')),
        findsOneWidget,
      );
    });

    testWidgets('Reduce Motion: crossing 1100 settles in one pump', (
      tester,
    ) async {
      await pump(tester, const Size(1280, 900), reduce: true);
      tester.view.physicalSize = const Size(1099, 900);
      await tester.pump();
      await tester.pump();
      expect(tester.getSize(sidebar).width, 72);
      tester.view.physicalSize = const Size(1280, 900);
      await tester.pump();
      await tester.pump();
      expect(tester.getSize(sidebar).width, 240);
    });
  });

  group('desktop sidebar auto-hide overlay', () {
    Future<ProviderContainer> pumpDesktop(
      WidgetTester tester, {
      required bool autohide,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        desktopNavbarAutohide: autohide,
      );
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    final sidebar = find.byKey(const ValueKey<String>('desktopSidebarRegion'));
    final rail = find.byKey(const ValueKey<String>('desktopAutohideRail'));
    final page = find.byType(DesktopNavigationPresentationScope);

    testWidgets('hovering expands the rail over a page that does not move', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: true);
      final pageBefore = tester.getRect(page);
      expect(pageBefore.left, 73, reason: '72 rail slot + 1 divider, no inset');

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();

      expect(tester.getSize(rail).width, greaterThan(72));
      expect(tester.getRect(page), pageBefore);
      expect(
        DesktopNavigationPresentationScope.iconsOnlyOf(
          tester.element(find.byType(StatefulNavigationShell)),
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('selecting a destination closes the overlay at once', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(30, 300));
      await mouse.moveTo(const Offset(31, 300));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, greaterThan(72));

      await mouse.moveTo(
        tester.getCenter(find.byKey(const ValueKey('railNavTile-1'))),
      );
      await mouse.down(
        tester.getCenter(find.byKey(const ValueKey('railNavTile-1'))),
      );
      await mouse.up();
      await tester.pumpAndSettle();

      expect(tester.getSize(rail).width, 72);
      expect(tester.takeException(), isNull);
    });

    testWidgets('icons stay put between the collapsed and expanded rail', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: true);
      final icon = find.descendant(
        of: rail,
        matching: find.byIcon(Icons.home_rounded),
      );
      final lock = find.byKey(const ValueKey('desktopNavbarAutohideToggle'));
      final iconCollapsed = tester.getCenter(icon);
      final lockCollapsed = tester.getCenter(lock);
      expect(tester.getSize(rail).width, 72);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, greaterThan(72));

      expect(tester.getCenter(icon), iconCollapsed);
      expect(tester.getCenter(lock), lockCollapsed);
      expect(iconCollapsed.dx, 36);
    });

    testWidgets('turning auto-hide off and on leaves the rail closed', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = StreamController<AppSettingsModel>.broadcast();
      addTearDown(settings.close);
      const base = AppSettingsModel.defaults();
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          appSettingsProvider.overrideWith((ref) async* {
            yield base.copyWith(desktopNavbarAutohide: true);
            yield* settings.stream;
          }),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      final rail = find.byKey(const ValueKey<String>('desktopAutohideRail'));

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, greaterThan(72));

      // Auto-hide off while the pointer is over the rail, then away, then on.
      settings.add(base.copyWith(desktopNavbarAutohide: false));
      await tester.pumpAndSettle();
      await mouse.moveTo(const Offset(900, 300));
      await tester.pumpAndSettle();
      settings.add(base.copyWith(desktopNavbarAutohide: true));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(tester.getSize(rail).width, 72);
    });

    testWidgets('off-strip controls are out of focus and semantics closed', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: true);
      final back = find.byKey(const ValueKey('desktopHistoryBack'));
      ExcludeFocus excludeFocus() => tester.widget<ExcludeFocus>(
        find.ancestor(of: back, matching: find.byType(ExcludeFocus)).first,
      );
      ExcludeSemantics excludeSemantics() => tester.widget<ExcludeSemantics>(
        find.ancestor(of: back, matching: find.byType(ExcludeSemantics)).first,
      );
      expect(excludeFocus().excluding, isTrue);
      expect(excludeSemantics().excluding, isTrue);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(excludeFocus().excluding, isFalse);
      expect(excludeSemantics().excluding, isFalse);
    });

    testWidgets('a pointer crossing the strip does not open the rail', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(900, 300));
      await mouse.moveTo(const Offset(30, 300));
      await tester.pump(const Duration(milliseconds: 60));
      await mouse.moveTo(const Offset(900, 300));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 72);
    });

    testWidgets('the rail keeps its labels while it slides closed', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: true);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: const Offset(30, 300));
      await mouse.moveTo(const Offset(31, 300));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      final tile = tester.getCenter(
        find.byKey(const ValueKey('railNavTile-1')),
      );
      await mouse.moveTo(tile);
      await mouse.down(tile);
      await mouse.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final label = find.descendant(of: rail, matching: find.text('Home'));
      // Mid-close the clip is between the strip and the full rail, and the
      // label is still laid out: it slides out instead of vanishing.
      expect(tester.getSize(rail).width, greaterThan(72));
      expect(tester.getSize(rail).width, lessThan(240));
      expect(label, findsOneWidget);

      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 72);
      expect(tester.getRect(label).left, greaterThanOrEqualTo(72));
    });

    group('diagnostics rail hover target', () {
      Future<DiagnosticsPresentationController> pumpWithController(
        WidgetTester tester, {
        required bool autohide,
        String style = 'compact',
      }) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 1000);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final root = Directory.systemTemp.createTempSync('navis_rail_hover_');
        addTearDown(() => root.deleteSync(recursive: true));
        final controller = DiagnosticsPresentationController(
          artifactRoot: root,
          frameWaiter: () => tester.pump(const Duration(milliseconds: 50)),
        );
        final settings = const AppSettingsModel.defaults().copyWith(
          desktopNavbarAutohide: autohide,
          desktopNavbarStyle: style,
        );
        final container = _createContainerWithDatabase(
          overrides: <Override>[
            ..._authenticatedShellOverrides(desktopRuntime: true),
            appSettingsProvider.overrideWithValue(AsyncData(settings)),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: controller.wrap(testNavisApp),
          ),
        );
        await tester.pumpAndSettle();
        return controller;
      }

      Future<void> hover(
        WidgetTester tester,
        DiagnosticsPresentationController controller,
        String? target,
      ) async {
        await tester.runAsync(() => controller.hoverTooltip(target: target));
        await tester.pump(const Duration(seconds: 1));
        await tester.pumpAndSettle();
      }

      testWidgets('opens the auto-hide rail', (tester) async {
        final controller = await pumpWithController(tester, autohide: true);
        expect(tester.getSize(rail).width, 72);

        // The tile is laid out wider than the strip; the aim must still land
        // inside the visible 72 px. Rail tiles have no tooltip, so the
        // return value is not the signal: the rail opening is.
        await hover(tester, controller, 'rail');

        expect(tester.getSize(rail).width, greaterThan(72));
        await hover(tester, controller, null);
        expect(tester.takeException(), isNull);
      });

      for (final style in <String>['compact', 'icons']) {
        testWidgets('still reaches the stable $style rail tile', (
          tester,
        ) async {
          final controller = await pumpWithController(
            tester,
            autohide: false,
            style: style,
          );
          final width = tester.getSize(sidebar).width;

          await hover(tester, controller, 'rail');
          await hover(tester, controller, null);

          // Stable rails are not clipped: the hover is accepted and the
          // rail keeps its width.
          expect(tester.getSize(sidebar).width, width);
          expect(tester.takeException(), isNull);
          // Some pages hold a short timer (probes, reveal tint).
          await tester.pump(const Duration(seconds: 10));
        });
      }
    });

    testWidgets('stable rails keep their reserved width and page edge', (
      tester,
    ) async {
      await pumpDesktop(tester, autohide: false);
      final railWidth = tester.getSize(sidebar).width;
      expect(railWidth, greaterThan(72));
      expect(tester.getRect(page).left, railWidth + 1);
    });
  });

  testWidgets('compact Desktop View keeps the persistent desktop player bar', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('railMiniPlayer')), findsNothing);
    expect(find.byKey(const ValueKey('desktopPlayerBar')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final enabled in <bool>[false, true]) {
    testWidgets('desktop player bar ${enabled ? 'shows' : 'hides'} the cast '
        'button when casting is ${enabled ? 'on' : 'off'}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 600);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = _createContainerWithDatabase(
        overrides: [
          ..._authenticatedShellOverrides(desktopRuntime: true),
          castingEnabledProvider.overrideWithValue(enabled),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktopPlayerCastButton')),
        enabled ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final (width, height) in <(int, int)>[
    (700, 600),
    (700, 420),
    (760, 600),
    (759, 600),
  ]) {
    testWidgets('desktop player bar with casting on fits at ${width}x$height', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width.toDouble(), height.toDouble());
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = _createContainerWithDatabase(
        overrides: [
          ..._authenticatedShellOverrides(desktopRuntime: true),
          castingEnabledProvider.overrideWithValue(true),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktopPlayerCastButton')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('desktop player bar: the cast button glows while casting and '
      'names no device', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final fake = FakeCastController();
    addTearDown(fake.dispose);
    final container = _createContainerWithDatabase(
      overrides: [
        ..._authenticatedShellOverrides(desktopRuntime: true),
        castingEnabledProvider.overrideWithValue(true),
        castControllerProvider.overrideWithValue(fake),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(const ValueKey('desktopPlayerCastButton'));
    final glow = find.descendant(
      of: button,
      matching: find.byKey(const ValueKey<String>('castGlowIcon')),
    );
    expect(glow, findsNothing);
    fake.forceSession(
      CastSessionState(
        status: CastStatus.casting,
        device: CastDevice(
          id: 'tv',
          name: 'Living Room TV',
          kind: CastDeviceKind.upnp,
          lastSeen: DateTime(2026),
        ),
        capabilities: const CastCapabilities(seek: true, volume: true),
        volume: 0.3,
        volumeStep: 5,
        streamMode: CastStreamMode.proxy,
        queueOnReceiver: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(glow, findsOneWidget);
    expect(tester.widget<Icon>(glow).shadows, isNotEmpty);
    expect(find.text('Living Room TV'), findsNothing);
    expect(find.textContaining('On Living'), findsNothing);
    expect(find.bySemanticsLabel('Casting to Living Room TV'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('800x600 Desktop View keeps an operable empty player bar', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(
        desktopRuntime: true,
        playback: const PlaybackSnapshot.idle(),
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('desktopPlayerBar')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('desktopPlayerVolumeSlider')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('desktopPlayerMiniPlayerButton')),
      findsOneWidget,
    );
    for (final key in <String>[
      'desktopPlayerFavoriteButton',
      'desktopPlayerLyricsButton',
      'desktopQueueButton',
    ]) {
      final finder = find.byKey(ValueKey<String>(key));
      expect(finder, findsOneWidget);
      expect(desktopActionButton(tester, key).onPressed, isNull);
      expect(
        tester.getSize(finder),
        const Size(32, 32),
      ); // two-row action cluster (800x600)
      final semantics = tester.getSemantics(finder);
      expect(semantics.label, 'Unavailable Until Something Is Playing');
      expect(
        semantics.getSemanticsData().hasAction(SemanticsAction.tap),
        isFalse,
      );
    }
    expect(find.text('Nothing playing'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byKey(const ValueKey('railMiniPlayer')), findsNothing);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/desktop_view_empty_800x600.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets(
    'Mini Player keeps the navigation shell and ignores page shortcuts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final windowController = DesktopWindowController.fallback(
        desktopRuntime: true,
      );
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            desktopRuntime: true,
            playback: const PlaybackSnapshot.idle(),
          ),
          desktopWindowControllerProvider.overrideWith(
            (ref) => windowController,
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      final router = container.read(appRouterProvider);
      router.go(AppRoutes.settings);
      await tester.pumpAndSettle();
      unawaited(router.push<void>(SettingsPage.cache.location));
      await tester.pumpAndSettle();
      final shellState = tester.state(find.byType(StatefulNavigationShell));

      // The window shrinks with the mode, as the real window controller does.
      await windowController.setMiniPlayerMode(true);
      tester.view.physicalSize = const Size(720, 405);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktopMiniPlayerSurface')),
        findsOneWidget,
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit1);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(router.state.uri.path, SettingsPage.cache.location);

      await windowController.setMiniPlayerMode(false);
      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      expect(
        tester.state(find.byType(StatefulNavigationShell)),
        same(shellState),
      );
      expect(router.state.uri.path, SettingsPage.cache.location);
      expect(router.canPop(), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a root route over the shell ignores page shortcuts but keeps transport',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final handler = _TransportRecordingHandler();
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          audioHandlerProvider.overrideWithValue(handler),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      Future<void> ctrlF() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
      }

      final quickSearch = find.byKey(const ValueKey('desktopQuickSearchField'));
      final navigator = Navigator.of(
        tester.element(find.byType(StatefulNavigationShell)),
        rootNavigator: true,
      );
      navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('rootRouteProbe')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('rootRouteProbe'), findsOneWidget);

      await ctrlF();
      // The overlay would sit offstage under the route, so look there too.
      expect(quickSearch.hitTestable(), findsNothing);
      expect(
        find.byKey(
          const ValueKey('desktopQuickSearchField'),
          skipOffstage: false,
        ),
        findsNothing,
      );

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(handler.calls, isNotEmpty);

      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('rootRouteProbe'), findsNothing);

      await ctrlF();
      expect(quickSearch, findsOneWidget);
    },
  );

  testWidgets('720x405 Mini Player uses the dedicated desktop surface', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(720, 405);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(
          desktopRuntime: true,
          playback: const PlaybackSnapshot.idle(),
        ),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('desktopMiniPlayerSurface')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('miniPlayerExitButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('miniPlayerAlwaysOnTop')), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byKey(const ValueKey('railMiniPlayer')), findsNothing);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey('desktopMiniPlayerSurface')),
      matchesGoldenFile('goldens/mini_player_empty_720x405.png'),
    );
  });

  testWidgets('compact Mini Player previews dragging and commits once', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 360);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final handler = _RecordingLikePlaybackHandler()
      ..playback = _activePlayback.copyWith(
        pendingSeekPosition: const Duration(seconds: 90),
      );
    final container = _createContainerWithDatabase(
      overrides: [
        ..._authenticatedShellOverrides(
          desktopRuntime: true,
          playback: handler.playback,
        ),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
        audioHandlerProvider.overrideWith((ref) => handler),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final slider = find.byKey(const ValueKey('desktopMiniPlayerSeekSlider'));
    expect(slider, findsOneWidget);
    expect(tester.widget<Slider>(slider).value, 90000);
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await gesture.moveBy(const Offset(50, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(50, 0));
    await tester.pump();
    final intermediateCalls = handler.seekCalls;
    await gesture.up();
    await tester.pump();
    expect(
      intermediateCalls,
      0,
      reason: 'Dragging should only preview the target, without repeatedly seeking the native player.',
    );
    expect(handler.seekCalls, 1);
  });

  testWidgets(
    '720x405 Mini Player opens the richer playback composition first',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(720, 405);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final windowController = DesktopWindowController.fallback(
        desktopRuntime: true,
      );
      await windowController.setMiniPlayerMode(true);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          desktopWindowControllerProvider.overrideWith(
            (ref) => windowController,
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final volume = find.byKey(
        const ValueKey<String>('desktopMiniPlayerVolumeSlider'),
      );
      final like = find.byTooltip('Like');
      expect(volume, findsOneWidget);
      expect(like, findsOneWidget);
      final volumeRect = tester.getRect(volume);
      expect(volumeRect.width, greaterThanOrEqualTo(120));
      expect(volumeRect.left, greaterThan(300));
      // One secondary row: the volume shares the Like button's row.
      expect(volumeRect.center.dy, closeTo(tester.getRect(like).center.dy, 4));
      expect(
        find.byKey(const ValueKey<String>('desktopMiniPlayerTightPlayback')),
        findsNothing,
      );
      // The Mini Player window keeps the total, not the time left.
      expect(find.textContaining('\u2212'), findsNothing);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('desktopMiniPlayerSurface')),
        matchesGoldenFile('goldens/mini_player_active_720x405.png'),
      );
    },
  );

  testWidgets(
    'Mini Player animates Queue dismissal before restoring edge controls',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(720, 405);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final windowController = DesktopWindowController.fallback(
        desktopRuntime: true,
      );
      await windowController.setMiniPlayerMode(true);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          desktopWindowControllerProvider.overrideWith(
            (ref) => windowController,
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Queue'));
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.byKey(const ValueKey<String>('compact-wide-queue')),
        findsWidgets,
      );
      expect(
        find.byKey(const ValueKey<String>('miniPlayerFloatingWindowControls')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(
                const ValueKey<String>('miniPlayerFloatingWindowControlsFade'),
              ),
            )
            .opacity,
        0,
      );

      tester.widget<QueueSheet>(find.byType(QueueSheet)).onClose!.call();
      await tester.pump();

      // The close action must leave the sheet mounted while its reverse
      // transition plays, rather than popping it out of the tree immediately.
      expect(
        find.byKey(const ValueKey<String>('compact-wide-queue')),
        findsWidgets,
      );
      expect(
        find.byKey(const ValueKey<String>('miniPlayerFloatingWindowControls')),
        findsOneWidget,
      );

      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('compact-wide-queue')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('miniPlayerFloatingWindowControls')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Queue opens centred on the playing song', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final ids = <String>[for (var i = 0; i < 200; i++) 'song-$i'];
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(
          desktopRuntime: true,
          playback: _activePlayback.copyWith(
            queueSongIds: ids,
            currentSongId: 'song-120',
            currentIndex: 120,
          ),
        ),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            SongsTableData(
              isProvisional: false,
              isExternal: false,
              id: songId,
              title: 'Track $songId',
              albumId: 'album',
              artistName: 'Artist',
              albumName: 'Album',
              duration: 180,
            ),
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('desktopQueueButton')));
    await tester.pumpAndSettle();
    // S4 flip: docked at 1280, so no queue route.
    expect(find.byKey(const ValueKey('sidePanel')), findsOneWidget);
    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(QueueSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(scrollable.position.pixels, greaterThan(0));

    // S4 flip: header fling-to-dismiss is gone; a docked panel has no
    // sheet to drag, and the overlay below 1200 closes by scrim, Esc or the
    // close button.
    expect(tester.takeException(), isNull);
  });

  for (final (size, height) in const <(Size, double)>[
    (Size(1008, 640), 72),
    (Size(800, 600), 72),
    (Size(1008, 800), 72),
    (Size(1440, 1000), 72),
  ]) {
    testWidgets(
      '${size.width.toInt()}x${size.height.toInt()} Desktop player bar is $height high',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final container = _createContainerWithDatabase(
          overrides: _authenticatedShellOverrides(desktopRuntime: true),
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .getSize(find.byKey(const ValueKey<String>('desktopPlayerBar')))
              .height,
          height,
        );
        // Every control stays, whatever the band.
        for (final key in <String>[
          'desktopPlayerPlayPauseButton',
          'desktopPlayerFavoriteButton',
          'desktopQueueButton',
          'desktopPlayerVolumeSlider',
        ]) {
          expect(find.byKey(ValueKey<String>(key)), findsOneWidget);
        }
        expect(find.byKey(const ValueKey('desktopProgressInline')), findsOne);
        final mute = find.descendant(
          of: find.byKey(const ValueKey<String>('desktopPlayerVolumeSlider')),
          matching: find.byType(IconButton),
        );
        expect(
          tester.getSize(mute),
          size.width < 1200 ? const Size(36, 36) : const Size(40, 40),
        );
        for (final key in <String>[
          'desktopPlayerFavoriteButton',
          'desktopQueueButton',
          'desktopPlayerMiniPlayerButton',
        ]) {
          expect(
            tester.getSize(find.byKey(ValueKey<String>(key))),
            size.width < 1200 ? const Size(32, 32) : const Size(40, 40),
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(milliseconds: 201));
      },
    );
  }

  group('desktop player bar three clusters (S3b)', () {
    const radio = PlaybackSnapshot(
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
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
        nowPlayingTitle: 'A Very Long Radio Track Title',
        nowPlayingArtist:
            'First Credited Artist; Second Credited Artist; '
            'Third Credited Artist; Fourth Credited Artist',
      ),
    );

    Finder byKey(String key) => find.byKey(ValueKey<String>(key));
    final bar = byKey('desktopPlayerBar');

    Future<void> pumpBar(
      WidgetTester tester,
      Size size, {
      bool casting = false,
      PlaybackSnapshot playback = _activePlayback,
      double? textScale,
      TextDirection? direction,
      String style = 'compact',
      bool autohide = false,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        desktopNavbarStyle: style,
        desktopNavbarAutohide: autohide,
      );
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            desktopRuntime: true,
            playback: playback,
          ),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
          castingEnabledProvider.overrideWithValue(casting),
          // The golden's real async lets the platform channel activate.
          connectivityProvider.overrideWith((_) => const Stream.empty()),
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(FakeEqController.new),
        ],
      );
      Widget app = UncontrolledProviderScope(
        container: container,
        child: direction == null
            ? testNavisApp
            : NavisApp(
                splashFactory: NoSplash.splashFactory,
                debugTextDirection: direction,
              ),
      );
      if (textScale != null) {
        app = MediaQuery(
          data: MediaQueryData.fromView(tester.view)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: app,
        );
      }
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
    }

    Rect coverRect(WidgetTester tester) {
      final box = find
          .descendant(of: bar, matching: find.byType(GestureDetector))
          .evaluate()
          .map((e) => e.renderObject! as RenderBox)
          .firstWhere((b) => b.size == const Size(48, 48));
      return box.localToGlobal(Offset.zero) & box.size;
    }

    const everyKey = <String>[
      'desktopPlayerEqualizerButton',
      'desktopPlayerInstantMixButton',
      'desktopPlayerPreviousButton',
      'desktopPlayerPlayPauseButton',
      'desktopPlayerNextButton',
      'desktopPlayerRepeatButton',
      'desktopPlayerSpeedButton',
      'desktopPlayerSeekSlider',
      'desktopPlayerFavoriteButton',
      'desktopPlayerLyricsButton',
      'desktopQueueButton',
      'desktopPlayerMediaInfoButton',
      'desktopPlayerMiniPlayerButton',
      'desktopPlayerVolumeSlider',
    ];

    for (final size in const <Size>[
      Size(800, 600),
      Size(960, 720),
      Size(1024, 768),
      Size(1280, 800),
      Size(1440, 900),
      Size(1920, 1080),
      Size(2560, 1440),
      Size(3440, 1440),
    ]) {
      for (final casting in <bool>[false, true]) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()} '
            'casting ${casting ? 'on' : 'off'}: 72 px, three clusters', (
          tester,
        ) async {
          await pumpBar(tester, size, casting: casting);
          final g = desktopPlayerBarClusters(
            size.width,
            actions: casting ? 6 : 5,
          );
          expect(tester.getSize(bar), Size(size.width, 72));
          for (final key in everyKey) {
            expect(byKey(key), findsOneWidget, reason: key);
          }
          expect(
            byKey('desktopPlayerCastButton'),
            casting ? findsOneWidget : findsNothing,
          );
          expect(
            tester.getCenter(byKey('desktopPlayerPlayPauseButton')).dx,
            closeTo(size.width / 2, 0.5),
          );
          // Edge-anchored: 16 px inset each side at every width (no island).
          expect(g.group, size.width - 32);
          expect(coverRect(tester).left, closeTo(16, 1));
          final volume = tester.getRect(byKey('desktopPlayerVolumeSlider'));
          expect(volume.right, closeTo(size.width - 16, 1));
          final queue = tester.getRect(byKey('desktopQueueButton'));
          if (g.oneRow) {
            expect(volume.center.dy, closeTo(queue.center.dy, 0.5));
            expect(queue.size, const Size(40, 40));
          } else {
            expect(volume.top, greaterThanOrEqualTo(queue.bottom));
            expect(queue.size, const Size(32, 32));
            // The right cluster spans the bar's full height.
            final barRect = tester.getRect(bar);
            expect(queue.top, closeTo(barRect.top, 0.5));
            expect(volume.bottom, closeTo(barRect.bottom, 0.5));
          }
          expect(tester.takeException(), isNull);
          await tester.pump(const Duration(milliseconds: 201));
        });
      }
    }

    testWidgets('radio LIVE label is centred under the transport at 2560', (
      tester,
    ) async {
      await pumpBar(tester, const Size(2560, 1440), playback: radio);
      final live = find.text('LIVE');
      expect(live, findsOneWidget);
      expect(
        tester.getCenter(live).dx,
        closeTo(tester.getCenter(byKey('desktopPlayerPlayPauseButton')).dx, 1),
      );
    });

    testWidgets('radio at 1280 keeps EQ, Play and Stop on slots 1, 4 and 7', (
      tester,
    ) async {
      await pumpBar(tester, const Size(1280, 800), playback: radio);
      final eq = tester.getCenter(byKey('desktopPlayerEqualizerButton')).dx;
      final play = tester.getCenter(byKey('desktopPlayerPlayPauseButton')).dx;
      final stop = tester.getCenter(byKey('desktopPlayerNextButton')).dx;
      expect(play - eq, closeTo(132, 0.5));
      expect(stop - play, closeTo(132, 0.5));
      for (final key in <String>[
        'desktopPlayerInstantMixButton',
        'desktopPlayerRepeatButton',
        'desktopPlayerSpeedButton',
        'desktopPlayerPreviousButton',
      ]) {
        expect(byKey(key), findsNothing, reason: key);
      }
      expect(tester.takeException(), isNull);
    });

    for (final (size, casting) in const <(Size, bool)>[
      (Size(700, 600), true),
      (Size(800, 600), false),
    ]) {
      for (final direction in TextDirection.values) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()} '
            'casting ${casting ? 'on' : 'off'} $direction: the title text '
            'keeps 12 px from the first transport slot', (tester) async {
          await pumpBar(
            tester,
            size,
            casting: casting,
            playback: radio,
            direction: direction,
          );
          final g = desktopPlayerBarClusters(
            size.width,
            actions: casting ? 6 : 5,
          );
          final ltr = direction == TextDirection.ltr;
          final groupStart = (size.width - g.group) / 2;
          final play = tester
              .getCenter(byKey('desktopPlayerPlayPauseButton'))
              .dx;
          final first = ltr ? play - g.slot * 3.5 : play + g.slot * 3.5;
          // A marquee lays its text out wider than the box that clips it, so
          // each text is cut to its clip and Expanded ancestors.
          final texts = find
              .descendant(of: bar, matching: find.byType(Text))
              .evaluate()
              .map((e) {
                var r = tester.getRect(find.byWidget(e.widget));
                e.visitAncestorElements((a) {
                  if (a.widget is ClipRect || a.widget is Expanded) {
                    r = r.intersect(tester.getRect(find.byWidget(a.widget)));
                  }
                  return a.widget.key !=
                      const ValueKey<String>('desktopPlayerBar');
                });
                return r;
              })
              // Only the left cluster: everything before the centre starts.
              .where(
                (r) => ltr
                    ? r.left < groupStart + g.side
                    : r.right > groupStart + g.side + g.centre,
              )
              .toList();
          expect(texts, isNotEmpty);
          for (final r in texts) {
            if (ltr) {
              expect(r.right, lessThanOrEqualTo(first - 12 + 0.5));
            } else {
              expect(r.left, greaterThanOrEqualTo(first + 12 - 0.5));
            }
          }
        });
      }
    }

    testWidgets('RTL 1280 mirrors the clusters and keeps Play on the axis', (
      tester,
    ) async {
      await pumpBar(
        tester,
        const Size(1280, 800),
        direction: TextDirection.rtl,
      );
      expect(coverRect(tester).center.dx, greaterThan(640));
      expect(
        tester.getCenter(byKey('desktopPlayerVolumeSlider')).dx,
        lessThan(640),
      );
      expect(
        tester.getRect(byKey('desktopPlayerVolumeSlider')).left,
        closeTo(16, 1),
        reason: 'the volume box starts at the group start (W - group) / 2',
      );
      expect(
        tester.getCenter(byKey('desktopPlayerPlayPauseButton')).dx,
        closeTo(640, 0.5),
      );
      expect(tester.takeException(), isNull);
    });

    for (final (style, autohide) in const <(String, bool)>[
      ('icons', false),
      ('comfortable', false),
      ('comfortable', true),
    ]) {
      testWidgets('the bar spans the window beside $style rail '
          '(autohide $autohide) at 1280', (tester) async {
        await pumpBar(
          tester,
          const Size(1280, 800),
          style: style,
          autohide: autohide,
        );
        expect(tester.getRect(bar).left, 0);
        expect(tester.getRect(bar).width, 1280);
        expect(
          tester.getCenter(byKey('desktopPlayerPlayPauseButton')).dx,
          closeTo(640, 0.5),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'text scale 1.3 radio bar is playerHeight with one-line credit',
      (tester) async {
        await pumpBar(
          tester,
          const Size(1280, 800),
          playback: radio,
          textScale: 1.3,
        );
        expect(
          tester.getSize(bar).height,
          DesktopPlaybackProgress.playerHeight(tester.element(bar)),
        );
        final clip = find.ancestor(
          of: find.text('First Credited Artist'),
          matching: find.byType(ClipRect),
        );
        expect(tester.getSize(clip.first).height, lessThan(24));
        expect(tester.takeException(), isNull);
      },
    );

    for (final playback in <PlaybackSnapshot>[_activePlayback, radio]) {
      testWidgets('text scale 2.0 at 800x600 does not overflow '
          '(${playback.isRadioMode ? 'radio' : 'song'})', (tester) async {
        await pumpBar(
          tester,
          const Size(800, 600),
          playback: playback,
          casting: true,
          textScale: 2,
        );
        expect(
          tester.getSize(bar).height,
          DesktopPlaybackProgress.playerHeight(tester.element(bar)),
        );
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(milliseconds: 201));
      });
    }

    for (final (name, size, casting, playback)
        in <(String, Size, bool, PlaybackSnapshot)>[
          ('1024x768_casting', const Size(1024, 768), true, _activePlayback),
          ('2560x1440', const Size(2560, 1440), false, _activePlayback),
          ('radio_1280x800', const Size(1280, 800), false, radio),
        ]) {
      testWidgets('player bar golden $name', (tester) async {
        await pumpBar(tester, size, casting: casting, playback: playback);
        expect(tester.takeException(), isNull);
        await expectLater(
          bar,
          matchesGoldenFile('goldens/desktop_player_bar_$name.png'),
        );
      });
    }

    testWidgets('Tab goes play, next, queue, mini player, volume', (
      tester,
    ) async {
      await pumpBar(tester, const Size(1280, 800));
      const order = <String>[
        'desktopPlayerPlayPauseButton',
        'desktopPlayerNextButton',
        'desktopQueueButton',
        'desktopPlayerMiniPlayerButton',
        'desktopPlayerVolumeSlider',
      ];
      String? keyOfFocus() {
        String? found;
        FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
          element,
        ) {
          final key = element.widget.key;
          if (key is ValueKey<String> && order.contains(key.value)) {
            found = key.value;
            return false;
          }
          return true;
        });
        return found;
      }

      final seen = <String>[];
      for (var i = 0; i < 80 && seen.length < order.length; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final key = keyOfFocus();
        if (key != null && !seen.contains(key)) seen.add(key);
      }
      expect(seen, order);
    });
  });

  testWidgets('restored Desktop queue enables only resumable Play', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1008, 640);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final restoredQueue = _activePlayback.copyWith(
      currentSongId: '',
      currentIndex: -1,
      playing: false,
      position: Duration.zero,
      duration: Duration.zero,
    );
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(
        desktopRuntime: true,
        playback: restoredQueue,
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    IconButton button(String key) {
      final direct = find.byKey(ValueKey<String>(key));
      if (direct.evaluate().first.widget is IconButton) {
        return tester.widget<IconButton>(direct);
      }
      return desktopActionButton(tester, key);
    }

    expect(button('desktopPlayerPlayPauseButton').onPressed, isNotNull);
    expect(button('desktopPlayerInstantMixButton').onPressed, isNull);
    expect(button('desktopPlayerPreviousButton').onPressed, isNull);
    expect(button('desktopPlayerNextButton').onPressed, isNull);
    expect(button('desktopPlayerRepeatButton').onPressed, isNull);
    expect(button('desktopPlayerFavoriteButton').onPressed, isNull);
    expect(button('desktopPlayerLyricsButton').onPressed, isNull);
    expect(button('desktopQueueButton').onPressed, isNull);
    expect(button('desktopPlayerMediaInfoButton').onPressed, isNull);
    expect(find.text('Nothing playing'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'desktop Server Mix button accepts a remote song with a library copy',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1008, 640);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            desktopRuntime: true,
            playback: _activePlayback.copyWith(currentSongId: 'ext-remote-1'),
          ),
          preferredMixModeProvider.overrideWithValue(
            PreferredMixMode.legacyInstantMix,
          ),
          subsonicApiProvider.overrideWithValue(
            LibraryCopyApiClient(const {'ext-remote-1': 'copy-1'}),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final direct = find.byKey(
        const ValueKey<String>('desktopPlayerInstantMixButton'),
      );
      final button = direct.evaluate().first.widget is IconButton
          ? tester.widget<IconButton>(direct)
          : desktopActionButton(tester, 'desktopPlayerInstantMixButton');
      expect(button.onPressed, isNotNull);
      expect(
        button.tooltip,
        isNot('Instant Mix requires a locally scanned track.'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop Server Mix button is disabled for a remote song without a library copy',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1008, 640);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            desktopRuntime: true,
            playback: _activePlayback.copyWith(currentSongId: 'ext-remote-1'),
          ),
          preferredMixModeProvider.overrideWithValue(
            PreferredMixMode.legacyInstantMix,
          ),
          subsonicApiProvider.overrideWithValue(LibraryCopyApiClient(const {})),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final direct = find.byKey(
        const ValueKey<String>('desktopPlayerInstantMixButton'),
      );
      final button = direct.evaluate().first.widget is IconButton
          ? tester.widget<IconButton>(direct)
          : desktopActionButton(tester, 'desktopPlayerInstantMixButton');
      expect(button.onPressed, isNull);
      expect(button.tooltip, 'Instant Mix requires a locally scanned track.');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('800x600 active Desktop View player golden', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/desktop_view_active_800x600.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('800x600 Desktop View preserves remote-source provenance', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == _remoteMetadataSong.id ? _remoteMetadataSong : null,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('remote-source-indicator')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/desktop_player_remote_metadata_800x600.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets(
    'desktop player truncates representative long metadata at 800px',
    (tester) async {
      await pumpDesktopLongMetadata(tester, const Size(800, 600));

      for (final text in <String>[
        _longMetadataSong.title,
        _longMetadataSong.artistName!,
      ]) {
        final metadata = tester.widget<Text>(find.text(text));
        expect(metadata.maxLines, 1);
        expect(metadata.overflow, TextOverflow.ellipsis);
      }
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey<String>('appShellScaffold')),
        matchesGoldenFile('goldens/desktop_player_long_metadata_800x600.png'),
      );
      await tester.pump(const Duration(milliseconds: 201));
    },
  );

  testWidgets('desktop player keeps long metadata balanced at standard width', (
    tester,
  ) async {
    await pumpDesktopLongMetadata(tester, const Size(1280, 800));

    expect(find.text(_longMetadataSong.title), findsOneWidget);
    expect(find.text(_longMetadataSong.artistName!), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/desktop_player_long_metadata_1280x800.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('desktop player keeps long metadata balanced at ultra-wide', (
    tester,
  ) async {
    await pumpDesktopLongMetadata(tester, const Size(1920, 1080));

    expect(find.text(_longMetadataSong.title), findsOneWidget);
    expect(find.text(_longMetadataSong.artistName!), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/desktop_player_long_metadata_1920x1080.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('desktop player remains usable at 130 percent text scale', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == _longMetadataSong.id ? _longMetadataSong : null,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view)
            .copyWith(textScaler: const TextScaler.linear(1.3)),
        child: UncontrolledProviderScope(
          container: container,
          child: testNavisApp,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('desktopPlayerBar')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('desktopPlayerBar')),
      matchesGoldenFile(
        'goldens/desktop_player_long_metadata_800x600_text_scale_130.png',
      ),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('desktop player remains usable at 200 percent text scale', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == _longMetadataSong.id ? _longMetadataSong : null,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view)
            .copyWith(textScaler: const TextScaler.linear(2)),
        child: UncontrolledProviderScope(
          container: container,
          child: testNavisApp,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('desktopPlayerBar')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('desktopPlayerBar')),
      matchesGoldenFile(
        'goldens/desktop_player_long_metadata_800x600_text_scale_200.png',
      ),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('887px compact Desktop player action golden', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(887, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/desktop_player_actions_887.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  for (final size in const <Size>[
    Size(800, 1000),
    Size(887, 900),
    Size(919, 600),
    Size(920, 600),
    Size(930, 1177),
    Size(979, 600),
    Size(980, 600),
    Size(1008, 600),
    Size(1159, 678),
    Size(1306, 853),
    Size(3440, 600),
  ]) {
    testWidgets(
      '${size.width.toInt()}x${size.height.toInt()} Desktop View keeps its persistent player overflow-free',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final container = _createContainerWithDatabase(
          overrides: _authenticatedShellOverrides(desktopRuntime: true),
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('desktopPlayerBar')),
          findsOneWidget,
        );
        for (final key in <String>[
          'desktopPlayerFavoriteButton',
          'desktopPlayerLyricsButton',
          'desktopQueueButton',
          'desktopPlayerMediaInfoButton',
          'desktopPlayerMiniPlayerButton',
          'desktopPlayerVolumeSlider',
        ]) {
          expect(
            find.byKey(ValueKey<String>(key)),
            findsOneWidget,
            reason: '$key must remain visible at ${size.width}',
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('desktop media info button opens the dialog and Esc closes it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1008, 640);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(_longMetadataSong),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final button = find.byKey(
      const ValueKey<String>('desktopPlayerMediaInfoButton'),
    );
    expect(find.bySemanticsLabel('Track Info'), findsWidgets);
    await tester.tap(button);
    await tester.pumpAndSettle();
    // S4 flip: the button opens the side panel's Info tab (1008 px: the
    // overlay); the Track Info dialog is one click deeper, on the Audio
    // Quality cell.
    expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
    await tester.tap(find.text('Audio Quality'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('desktopMediaInfoDialog')),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('desktopMediaInfoDialog')),
      findsNothing,
    );
  });

  testWidgets('compact Desktop player actions remain direct and operable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(887, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final playbackHandler = _RecordingLikePlaybackHandler();
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        audioHandlerProvider.overrideWithValue(playbackHandler),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    for (final key in <String>[
      'desktopPlayerFavoriteButton',
      'desktopPlayerLyricsButton',
      'desktopQueueButton',
      'desktopPlayerMiniPlayerButton',
    ]) {
      final finder = find.byKey(ValueKey<String>(key));
      expect(finder, findsOneWidget);
      expect(desktopActionButton(tester, key).onPressed, isNotNull);
      expect(tester.getSize(finder), const Size(32, 32));
      expect(
        tester
            .getSemantics(finder)
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
    }

    await tester.tap(
      find.byKey(const ValueKey<String>('desktopPlayerFavoriteButton')),
    );
    await tester.pump();
    expect(playbackHandler.toggleLikeCalls, 1);

    await tester.tap(
      find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('desktopQueueButton')));
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop like on a remote track is refused with the notice', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(887, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final playbackHandler = _RecordingLikePlaybackHandler();
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(
          desktopRuntime: true,
          playback: _activePlayback.copyWith(
            currentSongId: 'ext-deezer-song-1',
          ),
        ),
        audioHandlerProvider.overrideWithValue(playbackHandler),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('desktopPlayerFavoriteButton')),
    );
    await tester.pump();

    expect(playbackHandler.toggleLikeCalls, 0);
    expect(find.text('Not available for remote tracks.'), findsOneWidget);
    final semantics = tester.ensureSemantics();
    expect(
      tester
          .getSemantics(
            find.byKey(const ValueKey<String>('desktopPlayerFavoriteButton')),
          )
          .flagsCollection
          .isEnabled,
      isNot(Tristate.isTrue),
    );
    semantics.dispose();
  });

  testWidgets('mobile mini player like on a remote track is disabled', (
    tester,
  ) async {
    final playbackHandler = _RecordingLikePlaybackHandler();
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(
          playback: _activePlayback.copyWith(
            currentSongId: 'ext-deezer-song-1',
          ),
        ),
        audioHandlerProvider.overrideWithValue(playbackHandler),
      ],
    );
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final like = find.byTooltip('Like unavailable for remote songs');
    expect(like, findsOneWidget);
    expect(
      tester.getSemantics(like).flagsCollection.isEnabled,
      isNot(Tristate.isTrue),
    );
    await tester.tap(like);
    await tester.pump();

    expect(playbackHandler.toggleLikeCalls, 0);
    expect(find.text('Not available for remote tracks.'), findsOneWidget);
    semantics.dispose();
  });

  const flaggedSong = SongsTableData(
    id: 'pl-deezer-1',
    title: 'Flagged',
    isProvisional: true,
    isExternal: true,
  );

  testWidgets('desktop like on a flagged external song is refused', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(887, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final playbackHandler = _RecordingLikePlaybackHandler();
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(
          desktopRuntime: true,
          playback: _activePlayback.copyWith(currentSongId: 'pl-deezer-1'),
        ),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(flaggedSong),
        ),
        audioHandlerProvider.overrideWithValue(playbackHandler),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('desktopPlayerFavoriteButton')),
    );
    await tester.pump();

    expect(playbackHandler.toggleLikeCalls, 0);
    expect(find.text('Not available for remote tracks.'), findsOneWidget);
  });

  testWidgets('the queue plays a dragEnd as it opens and as it starts to '
      'close (S2b)', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final spy = HapticsSpy.install(tester);

    await tester.tap(find.byKey(const ValueKey('desktopQueueButton')));
    await tester.pump();
    expect(await spy.take(tester), ['dragEnd'], reason: 'open');
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    // S4: below 1200 the panel has no exit animation; the scrim tap closes it
    // at once and plays its one dragEnd there (1280 would dock, no route).
    await tester.tapAt(const Offset(360, 40));
    await tester.pump();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(await spy.take(tester), ['dragEnd'], reason: 'scrim');
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(await spy.take(tester), isEmpty, reason: 'one per close');

    container.read(playerOverlayStackProvider.notifier).showQueueOnly();
    await tester.pumpAndSettle();
    await spy.take(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(await spy.take(tester), ['dragEnd'], reason: 'Back');
  });

  testWidgets('Back and Esc each close the queue panel with one dragEnd '
      '(S2b, S4)', (tester) async {
    // The exit animation this test once interrupted is gone below 1200
    // (S4); what stays is exactly one haptic per close, whichever path.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    // Installed before the first tap, see the test above.
    final spy = HapticsSpy.install(tester);
    await tester.tap(find.byKey(const ValueKey('desktopQueueButton')));
    await tester.pumpAndSettle();
    await spy.take(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(await spy.take(tester), ['dragEnd'], reason: 'Back');

    await tester.tap(find.byKey(const ValueKey('desktopQueueButton')));
    await tester.pumpAndSettle();
    await spy.take(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(await spy.take(tester), ['dragEnd'], reason: 'Esc');
  });

  testWidgets('the mini player swipe is a Player Gesture', (tester) async {
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(),
        audioHandlerProvider.overrideWithValue(InertPlaybackHandler()),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final spy = HapticsSpy.install(tester);
    final strip = find
        .byWidgetPredicate(
          (w) => w is GestureDetector && w.onHorizontalDragEnd != null,
        )
        .first;
    Future<void> swipe() async {
      await tester.fling(strip, const Offset(-300, 0), 1500);
      await tester.pump();
    }

    await swipe();
    expect(await spy.take(tester), ['firm'], reason: 'swipe, category on');

    NavisHaptics.prefs = HapticsPrefs.fromColumns(
      true,
      HapticCategory.playerGestures.bit,
    );
    await swipe();
    expect(await spy.take(tester), isEmpty, reason: 'swipe, category off');

    NavisHaptics.prefs = HapticsPrefs.fromColumns(
      true,
      HapticCategory.playbackButtons.bit,
    );
    await swipe();
    expect(await spy.take(tester), ['firm'], reason: 'swipe, other cat off');
    // #428: give real time, as CI did, so a provider that failed on a missing
    // plugin would leave a Riverpod retry timer pending at the end.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    await tester.pump();
  });

  group('touch rail is 80 px and ignores the navbar style (S1a)', () {
    final region = find.byKey(const ValueKey<String>('touchRailRegion'));
    final allSections = <Override>[
      showLikedPageProvider.overrideWithValue(true),
      showArtistsPageProvider.overrideWithValue(true),
      showGenresPageProvider.overrideWithValue(true),
      showPlaylistsPageProvider.overrideWithValue(true),
      showRadioPageProvider.overrideWithValue(true),
    ];

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      String? style,
      bool desktopRuntime = false,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: desktopRuntime),
          if (style != null)
            desktopNavbarStyleProvider.overrideWithValue(style),
          ...allSections,
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    const railSizes = <Size>[
      Size(1032, 1376),
      Size(1376, 1032),
      Size(1194, 834),
      Size(981, 1032),
      Size(841, 701),
    ];
    for (final size in railSizes) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: an 80 px '
          'labelled rail with Settings pinned to the bottom', (tester) async {
        await pump(tester, size);
        expect(tester.getSize(region).width, 80);
        final regionRect = tester.getRect(region);
        for (var i = 0; i < 4; i++) {
          final tile = find.byKey(ValueKey('railNavTile-$i'));
          expect(tile, findsOneWidget);
          expect(tester.getSize(tile), const Size(80, 64));
        }
        for (final label in const <String>[
          'Home',
          'Library',
          'Search',
          'Settings',
        ]) {
          expect(
            find.descendant(of: region, matching: find.text(label)),
            findsOneWidget,
            reason: label,
          );
        }
        expect(
          tester.getRect(find.byKey(const ValueKey('railNavTile-0'))).top,
          closeTo(regionRect.top + 28, 0.5),
        );
        expect(
          tester.getRect(find.byKey(const ValueKey('railNavTile-3'))).bottom,
          closeTo(regionRect.bottom - 28, 0.5),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('selecting each tile switches the branch', (tester) async {
      await pump(tester, const Size(1032, 1376));
      for (final i in const <int>[1, 2, 3, 0]) {
        await tester.tap(find.byKey(ValueKey('railNavTile-$i')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      final handle = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.byKey(const ValueKey('railNavTile-0'))),
        matchesSemantics(
          label: 'Home',
          isButton: true,
          isSelected: true,
          hasTapAction: true,
          hasSelectedState: true,
          hasEnabledState: false,
        ),
      );
      handle.dispose();
    });

    for (final size in const <Size>[Size(841, 701), Size(1032, 1376)]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: 2.0x text '
          'does not overflow the 80 px rail', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pump(tester, size);
        expect(tester.getSize(region).width, 80);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }

    for (final style in <String?>['icons', 'comfortable', 'compact']) {
      testWidgets('a stored $style desktop style changes nothing on touch', (
        tester,
      ) async {
        await pump(tester, const Size(1032, 1376), style: style);
        expect(tester.getSize(region).width, 80);
        expect(
          find.descendant(of: region, matching: find.text('Home')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: region, matching: find.byType(NavisTooltip)),
          findsNothing,
        );
      });
    }

    for (final size in const <Size>[Size(1032, 1376), Size(1376, 1032)]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: Library '
          'sections are page tabs, not rail sub-links', (tester) async {
        final container = await pump(tester, size);
        await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
        await tester.pumpAndSettle();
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
        expect(find.byType(TabBar), findsNothing);
        final before = container.read(librarySectionProvider);
        await tester.tap(
          find.byKey(const ValueKey<String>('libraryPagePickerButton')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('libraryPagePickerRow-liked')),
        );
        await tester.pumpAndSettle();
        expect(container.read(librarySectionProvider), isNot(before));
        expect(container.read(librarySectionProvider), LibrarySection.liked);
      });
    }

    testWidgets('phone portrait keeps the bottom navigation', (tester) async {
      await pump(tester, const Size(412, 915), style: 'icons');
      expect(region, findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
    });

    for (final style in <String?>[null, 'comfortable', 'icons']) {
      testWidgets('compact-wide landscape phone ignores the style ($style)', (
        tester,
      ) async {
        await pump(tester, const Size(915, 412), style: style);
        expect(tester.getSize(region).width, inInclusiveRange(57.2, 75.4));
      });

      testWidgets('a phone-form-factor standard rail keeps its own width '
          '($style)', (tester) async {
        await pump(tester, const Size(900, 500), style: style);
        expect(tester.getSize(region).width, closeTo(198, 0.01));
        expect(find.text('Home'), findsWidgets);
        // S3a pin: the phone tall-landscape _RailSidebar (non-desktop branch)
        // keeps its 52 px tiles and 16 sp labels, whatever the desktop style.
        expect(
          tester.getSize(find.byKey(const ValueKey('railNavTile-0'))).height,
          52,
        );
        expect(
          tester
              .widget<Text>(
                find
                    .descendant(
                      of: find.byKey(const ValueKey('railNavTile-0')),
                      matching: find.text('Home'),
                    )
                    .first,
              )
              .style
              ?.fontSize,
          16,
        );
      });
    }

    testWidgets('desktop keeps forcing icons below 1100 px', (tester) async {
      final region = find.byKey(const ValueKey('desktopSidebarRegion'));
      await pump(
        tester,
        const Size(900, 800),
        style: 'comfortable',
        desktopRuntime: true,
      );
      expect(tester.getSize(region).width, 72);
      tester.view.physicalSize = const Size(1050, 800);
      await tester.pumpAndSettle();
      expect(tester.getSize(region).width, 72);
    });

    testWidgets('resizing across 840 swaps the rail and the bottom bar', (
      tester,
    ) async {
      await pump(tester, const Size(841, 701));
      expect(region, findsOneWidget);
      tester.view.physicalSize = const Size(839, 701);
      await tester.pumpAndSettle();
      expect(region, findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
    });
  });

  group('tablet rail bottom mini player (P1.1)', () {
    const strip = ValueKey<String>('railBottomMiniPlayer');
    const fade = ValueKey<String>('railBottomMiniPlayerFade');
    const swipeSemantics = ValueKey<String>('miniPlayerSwipeSemantics');
    const radioPlayback = PlaybackSnapshot(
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
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot playback = _activePlayback,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(playback: playback),
      );
      // These tests describe the Docked strip; the Floating card has its own
      // group below (S2c phase 2).
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateMiniPlayerStyle('docked');
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    for (final size in const <Size>[
      Size(1032, 1376),
      Size(1376, 1032),
      Size(1194, 834),
      Size(1133, 744),
      Size(981, 1032),
    ]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: the strip '
          'sits at the bottom of the content pane, not in the rail', (
        tester,
      ) async {
        await pump(tester, size);

        expect(find.byKey(const ValueKey('railMiniPlayer')), findsNothing);
        expect(find.byKey(strip), findsOneWidget);
        final rect = tester.getRect(find.byKey(strip));
        final railTile = tester.getRect(
          find.byKey(const ValueKey('railNavTile-0')),
        );
        expect(rect.left, greaterThanOrEqualTo(railTile.right));
        expect(rect.right, size.width);
        expect(rect.bottom, size.height);
        expect(rect.height, 64);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'the collapsed Now Playing is off screen with its tickers stopped',
      (tester) async {
        final container = await pump(tester, const Size(1194, 834));
        bool tickers() =>
            TickerMode.of(tester.element(find.byType(NowPlayingScreen)));
        Offset slide() =>
            tester.widget<AnimatedSlide>(find.byType(AnimatedSlide)).offset;
        expect(tickers(), isFalse);
        expect(slide(), const Offset(0, 1));

        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        expect(tickers(), isTrue);
        expect(slide(), Offset.zero);

        container.read(playerOverlayStackProvider.notifier).collapse();
        await tester.pumpAndSettle();
        expect(tickers(), isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('tapping the title opens Now Playing', (tester) async {
      final container = await pump(tester, const Size(1032, 1376));
      final rect = tester.getRect(find.byKey(strip));
      await tester.tapAt(rect.centerLeft + const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testWidgets('a swipe up on the strip opens Now Playing', (tester) async {
      final container = await pump(tester, const Size(1032, 1376));
      final rect = tester.getRect(find.byKey(strip));
      await tester.dragFrom(
        rect.centerLeft + const Offset(120, 0),
        const Offset(0, -90),
      );
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testWidgets('the strip is hidden and inert while Now Playing is open', (
      tester,
    ) async {
      final container = await pump(tester, const Size(1032, 1376));
      double opacity() =>
          tester.widget<AnimatedOpacity>(find.byKey(fade)).opacity;
      bool ignoring() => tester
          .widget<IgnorePointer>(
            find
                .ancestor(
                  of: find.byKey(strip),
                  matching: find.byType(IgnorePointer),
                )
                .first,
          )
          .ignoring;
      expect(opacity(), 1);
      expect(ignoring(), isFalse);

      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      expect(opacity(), 0);
      expect(ignoring(), isTrue);

      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      expect(opacity(), 1);
      expect(ignoring(), isFalse);
      expect(container.read(playerSheetExpandedProvider), isFalse);
    });

    testWidgets('Escape closes Now Playing and the strip returns', (
      tester,
    ) async {
      final container = await pump(tester, const Size(1032, 1376));
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(tester.widget<AnimatedOpacity>(find.byKey(fade)).opacity, 1);
    });

    // The full app only has an English locale, so a right-to-left shell cannot
    // be pumped (same limit as foldable_layouts_test); the strip is a plain
    // Column child of the pane, which the Row places by text direction.

    testWidgets('resizing across 840 keeps exactly one strip', (tester) async {
      await pump(tester, const Size(900, 1000));
      expect(find.byKey(swipeSemantics), findsOneWidget);
      for (final size in const <Size>[Size(800, 1000), Size(900, 1000)]) {
        tester.view.physicalSize = size;
        await tester.pump();
        expect(find.byKey(swipeSemantics), findsOneWidget, reason: '$size');
        await tester.pumpAndSettle();
        expect(find.byKey(swipeSemantics), findsOneWidget, reason: '$size');
      }
      expect(find.byKey(strip), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('without playback there is no strip and no reserve', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1032, 1376),
        playback: const PlaybackSnapshot.idle(),
      );
      expect(find.byKey(strip), findsNothing);
      expect(find.byKey(swipeSemantics), findsNothing);
      expect(find.byKey(const ValueKey('railMiniPlayer')), findsNothing);
    });

    testWidgets('radio shows the strip without skip buttons', (tester) async {
      await pump(tester, const Size(1032, 1376), playback: radioPlayback);
      expect(find.byKey(strip), findsOneWidget);
      // Now Playing is mounted below the fold; look inside the strip only.
      Finder inStrip(String tip) =>
          find.descendant(of: find.byKey(strip), matching: find.byTooltip(tip));
      expect(inStrip('Previous'), findsNothing);
      expect(inStrip('Skip to Next'), findsNothing);
      expect(inStrip('Stop Radio'), findsOneWidget);
    });

    /// Opens Library, scrolls its page to the end and returns the page rect.
    Future<Rect> scrolledPageRect(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('railNavTile-3')));
      await tester.pumpAndSettle();
      ScrollableState? page;
      for (final state in tester.stateList<ScrollableState>(
        find.byType(Scrollable),
      )) {
        if (state.position.axis == Axis.vertical &&
            (page == null ||
                state.position.maxScrollExtent >
                    page.position.maxScrollExtent)) {
          page = state;
        }
      }
      page!.position.jumpTo(page.position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 500));
      return tester.getRect(find.byElementPredicate((e) => e == page!.context));
    }

    for (final size in const <Size>[Size(1032, 1376), Size(1194, 834)]) {
      for (final scale in const <double>[1.6, 2]) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()} at '
            '${scale}x text: the strip grows and the page stays above it', (
          tester,
        ) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pump(tester, size);

          expect(tester.takeException(), isNull);
          final rect = tester.getRect(find.byKey(strip));
          expect(rect.bottom, size.height);
          expect(rect.height, greaterThanOrEqualTo(64));
          final pageRect = await scrolledPageRect(tester);
          expect(pageRect.bottom, lessThanOrEqualTo(rect.top));
          expect(tester.takeException(), isNull);
          // Some pages hold a short timer (probes, reveal tint).
          await tester.pump(const Duration(seconds: 10));
        });
      }
    }

    testWidgets('the page ends above the strip', (tester) async {
      await pump(tester, const Size(1032, 1376));
      final pageRect = await scrolledPageRect(tester);
      expect(
        pageRect.bottom,
        lessThanOrEqualTo(tester.getRect(find.byKey(strip)).top),
      );
    });
  });

  group('rail dock card (S2c phase 2)', () {
    const fade = ValueKey<String>('railBottomMiniPlayerFade');
    const veil = ValueKey<String>('dockScrollUnderVeil');
    final card = find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics'));

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      String style = 'floating',
      PlaybackSnapshot playback = _activePlayback,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(playback: playback),
      );
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateMiniPlayerStyle(style);
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    for (final size in const <Size>[
      Size(1194, 834),
      Size(1376, 1032),
      Size(1024, 768),
      Size(1032, 1376),
    ]) {
      final tag = '${size.width.toInt()}x${size.height.toInt()}';
      testWidgets('$tag: card centred in its pane, at most 760, 16 above '
          'the bottom; page reads the slot; veil is the slot tall', (
        tester,
      ) async {
        await pump(tester, size);
        expect(tester.takeException(), isNull);
        final pane = tester.getRect(find.byKey(fade));
        final rect = tester.getRect(card);
        expect(rect.width, closeTo(math.min(pane.width - 48, 760.0), 0.01));
        expect(rect.width, lessThanOrEqualTo(760));
        expect(rect.center.dx, closeTo(pane.center.dx, 0.01));
        expect(rect.height, 72);
        expect(size.height - rect.bottom, 16);
        expect(pane.left, greaterThan(0), reason: 'the rail owns the left');
        expect(_pageInset(tester), 92);
        expect(tester.getSize(find.byKey(veil)).height, 92);
        expect(tester.getRect(find.byKey(veil)).bottom, size.height);
        // SM2 P2: the halo hugs the rail pane's card.
        expect(
          tester.getRect(find.byKey(const ValueKey<String>('dockHalo'))),
          tester.getRect(find.byType(MiniDockCard).first),
        );
      });
    }

    testWidgets('docked 1194x834: the flat strip, no veil, no page inset', (
      tester,
    ) async {
      await pump(tester, const Size(1194, 834), style: 'docked');
      expect(find.byType(MiniDockCard), findsNothing);
      expect(find.byKey(veil), findsNothing);
      expect(_pageInset(tester), 0);
      expect(tester.getSize(find.byKey(fade)).height, 64);
    });

    testWidgets('no playback: no card, no veil, no inset', (tester) async {
      await pump(
        tester,
        const Size(1194, 834),
        playback: const PlaybackSnapshot.idle(),
      );
      expect(card, findsNothing);
      expect(find.byKey(veil), findsNothing);
      expect(_pageInset(tester), 0);
    });

    testWidgets('Now Playing open: the card is invisible, inert and out of '
        'semantics and focus', (tester) async {
      final container = await pump(tester, const Size(1194, 834));
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(find.byKey(fade)).opacity, 0);
      Finder above<T extends Widget>() =>
          find.ancestor(of: card, matching: find.byType(T));
      expect(
        tester
            .widgetList<IgnorePointer>(above<IgnorePointer>())
            .any((w) => w.ignoring),
        isTrue,
      );
      expect(
        tester
            .widgetList<ExcludeFocus>(above<ExcludeFocus>())
            .any((w) => w.excluding),
        isTrue,
      );
      expect(
        tester
            .widgetList<ExcludeSemantics>(above<ExcludeSemantics>())
            .any((w) => w.excluding),
        isTrue,
      );
      // The veil fades with the card (the page needs no dock under Now Playing).
      expect(
        tester
            .widgetList<AnimatedOpacity>(
              find.ancestor(
                of: find.byKey(veil),
                matching: find.byType(AnimatedOpacity),
              ),
            )
            .first
            .opacity,
        0,
      );
    });

    for (final reduce in [true, false]) {
      testWidgets('fade follows the 200 ms rail fade (reduce motion $reduce)', (
        tester,
      ) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduce);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await pump(tester, const Size(1194, 834));
        final w = tester.widget<AnimatedOpacity>(find.byKey(fade));
        expect(
          w.duration,
          reduce ? Duration.zero : const Duration(milliseconds: 200),
        );
      });
    }

    testWidgets('tap and swipe up on the card open Now Playing', (
      tester,
    ) async {
      final container = await pump(tester, const Size(1194, 834));
      final rect = tester.getRect(card);
      await tester.tapAt(rect.centerLeft + const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isTrue);
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      await tester.dragFrom(
        rect.centerLeft + const Offset(120, 0),
        const Offset(0, -90),
      );
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testWidgets('the side gaps beside the card are dead: taps and drags '
        'neither expand nor reach the page', (tester) async {
      final container = await pump(tester, const Size(1194, 834));
      final rect = tester.getRect(card);
      final gap = Offset(rect.left - 12, rect.center.dy);
      await tester.tapAt(gap);
      await tester.pumpAndSettle();
      await tester.dragFrom(gap, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isFalse);
      for (final state in tester.stateList<ScrollableState>(
        find.byType(Scrollable),
      )) {
        if (state.position.axis == Axis.vertical) {
          expect(state.position.pixels, 0);
        }
      }
    });

    testWidgets('Floating -> Docked -> Floating keeps the pushed route and '
        'the scroll offset', (tester) async {
      final container = await pump(tester, const Size(1194, 834));
      final router = container.read(appRouterProvider);
      await tester.tap(find.byKey(const ValueKey('railNavTile-3')));
      await tester.pumpAndSettle();
      ScrollableState? page;
      for (final state in tester.stateList<ScrollableState>(
        find.byType(Scrollable),
      )) {
        if (state.position.axis == Axis.vertical &&
            (page == null ||
                state.position.maxScrollExtent >
                    page.position.maxScrollExtent)) {
          page = state;
        }
      }
      page!.position.jumpTo(page.position.maxScrollExtent / 2);
      await tester.pump(const Duration(milliseconds: 500));
      final offset = page.position.pixels;
      expect(offset, greaterThan(0));
      final location = router.routerDelegate.currentConfiguration.uri;
      final dao = container.read(navisDatabaseProvider).appSettingsDao;
      for (final style in const ['docked', 'floating']) {
        await dao.updateMiniPlayerStyle(style);
        await tester.pumpAndSettle();
        expect(page.mounted, isTrue, reason: 'page state survives $style');
        expect(page.position.pixels, offset);
        expect(router.routerDelegate.currentConfiguration.uri, location);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('Floating -> Docked keeps a pushed detail route', (
      tester,
    ) async {
      final container = await pump(tester, const Size(1194, 834));
      final router = container.read(appRouterProvider);
      router.go(AppRoutes.settings);
      await tester.pumpAndSettle();
      unawaited(router.push('/settings/cache'));
      await tester.pumpAndSettle();
      final location = router.routerDelegate.currentConfiguration.uri;
      expect(router.canPop(), isTrue);
      final dao = container.read(navisDatabaseProvider).appSettingsDao;
      for (final style in const ['docked', 'floating']) {
        await dao.updateMiniPlayerStyle(style);
        await tester.pumpAndSettle();
        expect(router.routerDelegate.currentConfiguration.uri, location);
        expect(router.canPop(), isTrue, reason: style);
      }
    });
  });

  group('tablet rail queue panel (P2.5)', () {
    const panelKey = ValueKey<String>('queueOverlayTranslation');
    const strip = ValueKey<String>('railBottomMiniPlayer');
    const fade = ValueKey<String>('railBottomMiniPlayerFade');

    // N2a: at 2.0x text the 480 px Classic column overflows the title, whose
    // marquee never stops, so pumpAndSettle would time out; pump a fixed time.
    Future<void> settle(WidgetTester tester, {double? textScale}) async {
      if ((textScale ?? 1) > 1.5) {
        await tester.pump(const Duration(seconds: 2));
      } else {
        await tester.pumpAndSettle();
      }
    }

    Future<ProviderContainer> openQueue(
      WidgetTester tester,
      Size size, {
      double bottomInset = 0,
      double gestureInset = 0,
      double topInset = 0,
      bool showQueue = true,
      TextDirection? direction,
      double? textScale,
      LyricsList lyrics = const LyricsList(),
      List<Override> extra = const <Override>[],
    }) async {
      setAdaptiveTestViewport(tester, size);
      if (gestureInset > 0) {
        tester.view.systemGestureInsets = FakeViewPadding(bottom: gestureInset);
        addTearDown(tester.view.resetSystemGestureInsets);
      }
      if (bottomInset > 0 || topInset > 0) {
        tester.view.padding = FakeViewPadding(
          top: topInset,
          bottom: bottomInset,
        );
        tester.view.viewPadding = FakeViewPadding(
          top: topInset,
          bottom: bottomInset,
        );
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
      }
      if (textScale != null) {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(lyrics: lyrics),
          ...extra,
        ],
      );
      await _pinClassicNowPlaying(container);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: direction == null
              ? testNavisApp
              : NavisApp(
                  splashFactory: NoSplash.splashFactory,
                  debugTextDirection: direction,
                ),
        ),
      );
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).expand();
      await settle(tester, textScale: textScale);
      if (showQueue) {
        container.read(playerOverlayStackProvider.notifier).showQueue();
        await settle(tester, textScale: textScale);
        expect(container.read(queueOverlayVisibleProvider), isTrue);
      }
      return container;
    }

    void expectFloatingPanel(
      WidgetTester tester,
      Size size, {
      double bottomInset = 0,
    }) {
      final panel = tester.getRect(find.byKey(panelKey));
      final railTile = tester.getRect(
        find.byKey(const ValueKey('railNavTile-0')),
      );
      expect(panel.width, inInclusiveRange(320, 560));
      expect(panel.right, size.width - 12, reason: 'right-aligned in pane');
      expect(panel.left, greaterThanOrEqualTo(railTile.right));
      expect(panel.bottom, lessThanOrEqualTo(size.height - bottomInset - 12));
      // The strip is faded and inert under Now Playing, which the queue
      // opens over, so the panel never covers a live strip.
      expect(tester.widget<AnimatedOpacity>(find.byKey(fade)).opacity, 0);
      expect(
        tester.getRect(find.byKey(strip)).bottom,
        lessThanOrEqualTo(size.height - bottomInset),
      );
      // N0: Now Playing (and the queue over it) is a window-level page, so
      // the rail is covered and inert; the panel is clear of it by position.
      expect(
        find.byKey(const ValueKey('railNavTile-0')).hitTestable(),
        findsNothing,
      );
    }

    // S4 flip: 1376x1032 is a side-panel size now (see 'side panel (S4)
    // touch' below); only the portrait 1032x1376 keeps the floating panel.
    for (final size in const <Size>[Size(1032, 1376)]) {
      testWidgets(
        '${size.width.toInt()}x${size.height.toInt()} iOS: a floating panel '
        'right-aligned in the pane, above the safe area',
        (tester) async {
          await openQueue(tester, size, bottomInset: 34);
          expectFloatingPanel(tester, size, bottomInset: 34);
          expect(
            tester.getSize(find.byType(QueueSheet)).height,
            lessThan(size.height * 0.8),
          );
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }

    testWidgets('1032x1376 Android: the same floating panel', (tester) async {
      await openQueue(tester, const Size(1032, 1376));
      expectFloatingPanel(tester, const Size(1032, 1376));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    // Q1: through the real overlay, so a shell that zeroed the insets above
    // the sheet would fail here even though a bare QueueSheet passes.
    testWidgets('phone queue bar (Q1): 390x844 clears the gesture inset', (
      tester,
    ) async {
      await openQueue(
        tester,
        const Size(390, 844),
        bottomInset: 24,
        gestureInset: 32,
      );
      final bar = tester.getRect(find.byKey(const ValueKey('queueBottomBar')));
      expect(bar.bottom, 844, reason: 'the bar runs under the gesture bar');
      for (final key in const ['queueBarSave', 'queueBarClear']) {
        expect(
          tester.getRect(find.byKey(ValueKey(key))).bottom,
          lessThanOrEqualTo(844 - 32 - 12),
          reason: key,
        );
      }
      expect(
        tester.getRect(find.byKey(const ValueKey('queueShuffleToggle'))).bottom,
        lessThanOrEqualTo(844 - 32 - 12),
      );
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('phone queue bar (Q1): 3-button navigation, viewPadding 48', (
      tester,
    ) async {
      await openQueue(tester, const Size(390, 844), bottomInset: 48);
      expect(
        tester.getRect(find.byKey(const ValueKey('queueBarClear'))).bottom,
        lessThanOrEqualTo(844 - 48 - 12),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('tablet queue sheet (Q1) keeps the header actions and pads '
        'its list by the inset', (tester) async {
      await openQueue(
        tester,
        const Size(834, 1194),
        bottomInset: 24,
        gestureInset: 32,
      );
      expect(find.byKey(const ValueKey('queueBottomBar')), findsNothing);
      expect(
        tester
            .widget<ReorderableListView>(find.byType(ReorderableListView))
            .padding,
        const EdgeInsets.only(bottom: 80 + 32),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('834x1194 bottom navigation keeps the full-width sheet', (
      tester,
    ) async {
      await openQueue(tester, const Size(834, 1194));
      expect(find.byType(NavigationRail), findsNothing);
      expect(tester.getRect(find.byKey(panelKey)).width, 834);
    });

    testWidgets('the narrowest rail pane (761 beside the 80 rail) floats', (
      tester,
    ) async {
      await openQueue(tester, const Size(841, 701));
      expect(find.byKey(const ValueKey('railNavTile-0')), findsOneWidget);
      expectFloatingPanel(tester, const Size(841, 701));
    });

    testWidgets('tapping the scrim outside the panel closes the queue', (
      tester,
    ) async {
      final container = await openQueue(tester, const Size(1032, 1376));
      final panel = tester.getRect(find.byKey(panelKey));
      await tester.tapAt(Offset(panel.left - 40, panel.top + 20));
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testWidgets('Escape closes the queue and leaves Now Playing open', (
      tester,
    ) async {
      final container = await openQueue(tester, const Size(1032, 1376));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testWidgets('the panel sits above Now Playing opened from the rail', (
      tester,
    ) async {
      final container = await openQueue(tester, const Size(1032, 1376));
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(find.byType(QueueSheet).hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testWidgets(
      'long-press reorder inside the panel moves the item and keeps it open',
      (tester) async {
        final calls = <(int, int)>[];
        final container = await openQueue(
          tester,
          const Size(1032, 1376),
          extra: <Override>[
            reorderQueueProvider.overrideWithValue((a, b) async {
              calls.add((a, b));
            }),
          ],
        );
        final rows = find.descendant(
          of: find.byType(QueueSheet),
          matching: find.byType(ReorderableDelayedDragStartListener),
        );
        expect(rows, findsNWidgets(2));
        final start = tester.getCenter(rows.at(0));
        final g = await tester.startGesture(start);
        await tester.pump(const Duration(milliseconds: 700));
        for (var i = 1; i <= 10; i++) {
          await g.moveTo(start + Offset(0, 90.0 * i / 10));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await g.up();
        await tester.pumpAndSettle();
        expect(calls, isNotEmpty);
        expect(container.read(queueOverlayVisibleProvider), isTrue);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('Now Playing keeps its tickers behind the floating panel', (
      tester,
    ) async {
      await openQueue(tester, const Size(1032, 1376));
      expect(
        TickerMode.of(tester.element(find.byType(NowPlayingScreen))),
        isTrue,
      );
    });

    testWidgets(
      'a pane resize during a reorder keeps drag-to-dismiss working',
      (tester) async {
        final container = await openQueue(
          tester,
          const Size(1032, 1376),
          extra: <Override>[
            reorderQueueProvider.overrideWithValue((a, b) async {}),
            desktopNavbarStyleProvider.overrideWithValue('comfortable'),
          ],
        );
        final rows = find.descendant(
          of: find.byType(QueueSheet),
          matching: find.byType(ReorderableDelayedDragStartListener),
        );
        final start = tester.getCenter(rows.at(0));
        final g = await tester.startGesture(start);
        await tester.pump(const Duration(milliseconds: 700));
        await g.moveTo(start + const Offset(0, 30));
        await tester.pump(const Duration(milliseconds: 16));
        // The 581 pane switches the floating panel to the fullscreen queue.
        setAdaptiveTestViewport(tester, const Size(841, 701));
        await tester.pumpAndSettle();
        await g.up();
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        final sheet = tester.getRect(find.byKey(panelKey));
        await tester.flingFrom(
          sheet.topCenter + const Offset(0, 24),
          const Offset(0, 400),
          1500,
        );
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('a downward drag at the list top dismisses the panel', (
      tester,
    ) async {
      final container = await openQueue(tester, const Size(1032, 1376));
      final panel = tester.getRect(find.byKey(panelKey));
      await tester.flingFrom(
        panel.topCenter + const Offset(0, 24),
        const Offset(0, 400),
        1500,
      );
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
    });

    // S4 phase 3: at W >= 1200 and landscape-ish (touchSidePanelFits) the
    // queue docks as a 400 px Queue . Info panel beside a full-window Now
    // Playing; everything else keeps the floating panel.
    group('side panel (S4) touch', () {
      final panel = find.byKey(const ValueKey<String>('sidePanel'));
      final nowPlaying = find.byType(NowPlayingScreen);
      Finder byKey(String key) => find.byKey(ValueKey<String>(key));

      for (final size in const <Size>[Size(1280, 800), Size(1376, 1032)]) {
        testWidgets(
          '(a) ${size.width.toInt()}x${size.height.toInt()}: a 400 px panel '
          'beside Now Playing, full height, rail still covered',
          (tester) async {
            await openQueue(tester, size);
            final rect = tester.getRect(panel);
            expect(rect.width, 400);
            expect(rect.right, size.width);
            expect(rect.top, 0);
            expect(rect.bottom, size.height);
            expect(tester.getRect(nowPlaying).right, size.width - 400);
            expect(find.byKey(panelKey), findsNothing);
            expect(
              find.byKey(const ValueKey('railNavTile-0')).hitTestable(),
              findsNothing,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }

      // Flip of the old 'iOS: a floating panel' loop: 1376x1032 now docks.
      testWidgets('(a) 1376x1032 iOS: the panel stays clear of the insets', (
        tester,
      ) async {
        await openQueue(tester, const Size(1376, 1032), bottomInset: 34);
        expect(tester.getRect(panel).width, 400);
        expect(
          tester.getRect(find.byType(QueueSheet)).bottom,
          lessThanOrEqualTo(1032 - 34),
        );
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

      testWidgets('(b) opening and closing never remounts Now Playing', (
        tester,
      ) async {
        final container = await openQueue(
          tester,
          const Size(1376, 1032),
          showQueue: false,
        );
        final before = tester.state(nowPlaying);
        container.read(playerOverlayStackProvider.notifier).showQueue();
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);
        expect(tester.state(nowPlaying), same(before));
        container.read(playerOverlayStackProvider.notifier).hideQueue();
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        expect(tester.state(nowPlaying), same(before));
        expect(tester.getRect(nowPlaying).right, 1376);
      });

      testWidgets('(c) back and Escape close the panel, Now Playing stays '
          'open at full width', (tester) async {
        final container = await openQueue(tester, const Size(1280, 800));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(panel, findsNothing);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(tester.getRect(nowPlaying).right, 1280);
        container.read(playerOverlayStackProvider.notifier).showQueue();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(tester.getRect(nowPlaying).right, 1280);
      });

      testWidgets('(c) the close button closes it; collapsing Now Playing '
          'takes it along', (tester) async {
        final container = await openQueue(tester, const Size(1280, 800));
        await tester.tap(byKey('sidePanelClose'));
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(panel, findsNothing);
        container.read(playerOverlayStackProvider.notifier).showQueue();
        await tester.pumpAndSettle();
        container.read(playerOverlayStackProvider.notifier).collapse();
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(panel, findsNothing);
      });

      testWidgets('(d) the split Now Playing queue button opens the panel, '
          'not the embedded right pane', (tester) async {
        await openQueue(tester, const Size(1376, 1032), showQueue: false);
        expect(panel, findsNothing);
        // N2a: the touch info grid is gone; the NP queue button opens it.
        await tester.tap(byKey('nowPlayingQueueAction'));
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);
        expect(byKey('right-pane-panel-queue'), findsNothing);
        expect(tester.getRect(panel).width, 400);
      });

      testWidgets('(d2) the NP queue button opens the Queue tab even when '
          'Info was the saved tab', (tester) async {
        final container = await openQueue(
          tester,
          const Size(1376, 1032),
          showQueue: false,
        );
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateDesktopSidePanel(tab: 'info');
        await tester.pumpAndSettle();
        // N2a: the touch info grid is gone; the NP queue button opens it.
        await tester.tap(byKey('nowPlayingQueueAction'));
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);
        expect(find.byType(QueueSheet), findsOneWidget);
        expect(find.byType(NowPlayingInfoSidePanel), findsNothing);
      });

      testWidgets('(d3) the info chip Queue line opens the Queue tab even '
          'when Info was the saved tab', (tester) async {
        final container = await openQueue(
          tester,
          const Size(1376, 1032),
          showQueue: false,
        );
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateDesktopSidePanel(tab: 'info');
        await tester.pumpAndSettle();
        final chip = byKey('nowPlayingInfoSwitcher');
        final queueLine = find.textContaining('Playing 1 of');
        for (var i = 0; i < 6 && queueLine.evaluate().isEmpty; i++) {
          await tester.tap(chip);
          await tester.pumpAndSettle();
        }
        await tester.longPress(queueLine);
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);
        expect(find.byType(QueueSheet), findsOneWidget);
        expect(find.byType(NowPlayingInfoSidePanel), findsNothing);
        expect(
          container.read(appSettingsProvider).value?.desktopSidePanelTab,
          'queue',
        );
      });

      testWidgets('(e) rotating floats the panel and back docks it, one Now '
          'Playing throughout', (tester) async {
        await openQueue(tester, const Size(1376, 1032));
        final state = tester.state(nowPlaying);
        expect(panel, findsOneWidget);
        setAdaptiveTestViewport(tester, const Size(1032, 1376));
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        expectFloatingPanel(tester, const Size(1032, 1376));
        expect(tester.state(nowPlaying), same(state));
        setAdaptiveTestViewport(tester, const Size(1376, 1032));
        await tester.pumpAndSettle();
        expect(tester.getRect(panel).width, 400);
        expect(find.byKey(panelKey), findsNothing);
        expect(tester.state(nowPlaying), same(state));
      });

      testWidgets('(f) the Info tab shows the grid; its Queue cell switches '
          'back to Queue', (tester) async {
        await openQueue(tester, const Size(1280, 800));
        expect(find.byType(QueueSheet), findsOneWidget);
        await tester.tap(byKey('sidePanelTab-info'));
        await tester.pumpAndSettle();
        expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
        expect(find.byType(QueueSheet), findsNothing);
        await tester.tap(
          find.descendant(
            of: find.byType(NowPlayingInfoSidePanel),
            matching: find.textContaining('Playing 1 of'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(QueueSheet), findsOneWidget);
        expect(find.byType(NowPlayingInfoSidePanel), findsNothing);
      });

      testWidgets('golden: tablet Queue panel 1280x800', (tester) async {
        await openQueue(tester, const Size(1280, 800));
        expect(panel, findsOneWidget);
        await expectLater(
          find.byKey(const ValueKey<String>('appShellScaffold')),
          matchesGoldenFile('goldens/tablet_side_panel_queue_1280x800.png'),
        );
        await tester.pump(const Duration(milliseconds: 201));
      });

      testWidgets('(g) RTL docks the panel on the left', (tester) async {
        await openQueue(
          tester,
          const Size(1280, 800),
          direction: TextDirection.rtl,
        );
        final rect = tester.getRect(panel);
        expect(rect.left, 0);
        expect(rect.width, 400);
        expect(tester.getRect(nowPlaying).left, 400);
        expect(tester.takeException(), isNull);
      });

      testWidgets('(h) the panel controls stay inside the safe area', (
        tester,
      ) async {
        await openQueue(
          tester,
          const Size(1280, 800),
          topInset: 24,
          bottomInset: 20,
        );
        expect(
          tester.getRect(byKey('sidePanelClose')).top,
          greaterThanOrEqualTo(24),
        );
        expect(
          tester.getRect(find.byType(QueueSheet)).bottom,
          lessThanOrEqualTo(800 - 20),
        );
        expect(tester.takeException(), isNull);
      });

      for (final size in const <Size>[Size(1194, 834), Size(1199, 800)]) {
        testWidgets(
          '(i) ${size.width.toInt()}x${size.height.toInt()} keeps the '
          'floating panel (no side panel below 1200)',
          (tester) async {
            await openQueue(tester, size);
            expect(panel, findsNothing);
            expectFloatingPanel(tester, size);
          },
        );
      }

      testWidgets('(j) text 2.0 at 400 px: no exception, tabs and close '
          'stay reachable, labels are not clipped', (tester) async {
        await openQueue(tester, const Size(1280, 800), textScale: 2);
        expect(tester.getRect(panel).width, 400);
        expectSidePanelLabelsUnclipped(tester);
        expect(byKey('sidePanelClose').hitTestable(), findsOneWidget);
        await tester.tap(byKey('sidePanelTab-info'));
        await settle(tester, textScale: 2);
        expect(tester.takeException(), isNull);
      });

      // N4 (T13): on a touch tablet Lyrics is a mode; its strip's Queue action
      // docks the same 400 px Queue . Info panel, and the mode falls to its
      // header form (no cover) beside it.
      group('touch lyrics mode (N4)', () {
        final strip = byKey('stageLyricsStrip');
        final pane = byKey('stageLyrics');
        final lyrics = LyricsList(
          structuredLyrics: <StructuredLyrics>[
            StructuredLyrics(
              synced: true,
              line: <LyricLine>[
                for (var i = 0; i < 60; i++)
                  LyricLine(start: i * 5000, value: 'Line $i'),
              ],
            ),
          ],
        );

        // Bounded: the title marquee never settles.
        Future<void> pumpFor(WidgetTester tester) async {
          for (var i = 0; i < 30; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        Future<ProviderContainer> openLyrics(
          WidgetTester tester,
          Size size,
          (double, double) insets,
        ) async {
          final container = await openQueue(
            tester,
            size,
            topInset: insets.$1,
            bottomInset: insets.$2,
            showQueue: false,
            lyrics: lyrics,
          );
          await tester.tap(byKey('nowPlayingLyricsAction'));
          await pumpFor(tester);
          expect(pane, findsOneWidget);
          expect(strip, findsOneWidget);
          return container;
        }

        // The rect after any FittedBox scale.
        Rect visual(WidgetTester t, Finder f) =>
            Rect.fromPoints(t.getTopLeft(f), t.getBottomRight(f));

        // Strip and title lie inside Now Playing less the insets; the strip
        // sits on the bottom inset edge.
        void expectNoClip(
          WidgetTester tester,
          Size size,
          (double, double) insets,
        ) {
          expect(tester.takeException(), isNull);
          final np = tester.getRect(nowPlaying);
          final limit = Rect.fromLTRB(
            np.left,
            insets.$1,
            np.right,
            size.height - insets.$2,
          ).inflate(0.5);
          expect(
            tester.getRect(strip).bottom,
            closeTo(size.height - insets.$2, 0.5),
          );
          expect(tester.getRect(strip).right, lessThanOrEqualTo(np.right));
          for (final scope in <Finder>[
            strip,
            byKey('nowPlayingTrackInfoSwitcher'),
          ]) {
            if (scope.evaluate().isEmpty) continue;
            final texts = find.descendant(
              of: scope,
              matching: find.byType(Text),
            );
            for (var i = 0; i < texts.evaluate().length; i++) {
              final r = visual(tester, texts.at(i));
              expect(limit.contains(r.topLeft), isTrue, reason: '$r in $limit');
              expect(
                limit.contains(r.bottomRight),
                isTrue,
                reason: '$r in $limit',
              );
            }
          }
        }

        // [docked]: the cover's width with the 400 panel open (0 = header mode,
        // no cover). The body is 880 at 1280 (header mode, N4 table) but 976 at
        // 1376, where `desktopLyricsGeometry` still fits a 304 cover (>= 912).
        for (final (size, insets, platform, cover, docked)
            in <(Size, (double, double), TargetPlatform, double, double)>[
              (
                const Size(1280, 800),
                (52.0, 32.0),
                TargetPlatform.android,
                440.0,
                0.0,
              ),
              (
                const Size(1376, 1032),
                (24.0, 20.0),
                TargetPlatform.iOS,
                600.0,
                304.0,
              ),
            ]) {
          testWidgets(
            '(T13) ${size.width.toInt()}x${size.height.toInt()}: the strip Queue '
            'action docks Queue . Info beside header-mode lyrics; closing it '
            'restores Cover Stays; back closes the panel first',
            (tester) async {
              final container = await openLyrics(tester, size, insets);
              final np = tester.getRect(nowPlaying);
              expect(np.right, size.width);
              final coverFinder = find.descendant(
                of: nowPlaying,
                matching: find.byType(NowPlayingCover),
              );
              final coverBefore = visual(tester, coverFinder);
              expect(coverBefore.width, closeTo(cover, 1));
              expectNoClip(tester, size, insets);

              await tester.tap(
                find.descendant(
                  of: strip,
                  matching: byKey('nowPlayingQueueAction'),
                ),
              );
              await pumpFor(tester);
              expect(container.read(queueOverlayVisibleProvider), isTrue);
              expect(panel, findsOneWidget);
              expect(tester.getRect(panel).width, 400);
              expect(tester.getRect(nowPlaying).right, size.width - 400);
              // Queue . Info only: no Lyrics tab, still lyrics mode, one pane.
              expect(find.byType(SegmentedButton<String>), findsOneWidget);
              expect(
                tester
                    .widget<SegmentedButton<String>>(
                      find.byType(SegmentedButton<String>),
                    )
                    .segments
                    .map((s) => s.value),
                <String>['queue', 'info'],
              );
              expect(byKey('sidePanelTab-lyrics'), findsNothing);
              expect(pane, findsOneWidget);
              expect(strip, findsOneWidget);
              if (docked == 0) {
                // Header mode: the cover is gone from Now Playing.
                expect(coverFinder, findsNothing);
              } else {
                expect(visual(tester, coverFinder).width, closeTo(docked, 1));
              }
              expect(find.byType(QueueSheet), findsOneWidget);
              expectNoClip(tester, size, insets);

              await tester.tap(byKey('sidePanelTab-info'));
              await pumpFor(tester);
              expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
              expect(find.byType(QueueSheet), findsNothing);
              expect(pane, findsOneWidget);
              expectNoClip(tester, size, insets);

              await tester.tap(byKey('sidePanelClose'));
              await pumpFor(tester);
              expect(panel, findsNothing);
              expect(container.read(queueOverlayVisibleProvider), isFalse);
              expect(pane, findsOneWidget);
              final coverAfter = visual(tester, coverFinder);
              expect(coverAfter.left, closeTo(coverBefore.left, 1));
              expect(coverAfter.top, closeTo(coverBefore.top, 1));
              expect(coverAfter.width, closeTo(coverBefore.width, 1));
              expectNoClip(tester, size, insets);

              // Back with the panel open closes the panel first, then the mode.
              container.read(playerOverlayStackProvider.notifier).showQueue();
              await pumpFor(tester);
              expect(panel, findsOneWidget);
              await tester.binding.handlePopRoute();
              await pumpFor(tester);
              expect(panel, findsNothing);
              expect(pane, findsOneWidget);
              expect(container.read(playerSheetExpandedProvider), isTrue);
              await tester.binding.handlePopRoute();
              await pumpFor(tester);
              expect(pane, findsNothing);
              expect(byKey('stageRest'), findsOneWidget);
              expect(container.read(playerSheetExpandedProvider), isTrue);
              expect(tester.takeException(), isNull);
            },
            variant: TargetPlatformVariant.only(platform),
          );
        }

        testWidgets('(T13) portrait 834x1194 keeps the floating queue overlay '
            'and the inline lyrics swap', (tester) async {
          final container = await openQueue(
            tester,
            const Size(834, 1194),
            showQueue: false,
            lyrics: lyrics,
          );
          await tester.tap(byKey('nowPlayingLyricsAction'));
          await pumpFor(tester);
          expect(pane, findsNothing);
          expect(strip, findsNothing);
          await tester.tap(byKey('nowPlayingQueueAction'));
          await pumpFor(tester);
          expect(container.read(queueOverlayVisibleProvider), isTrue);
          expect(panel, findsNothing);
          expect(find.byKey(panelKey), findsOneWidget);
          expect(tester.getRect(find.byKey(panelKey)).width, 834);
          expect(tester.takeException(), isNull);
        });

        testWidgets('golden: touch lyrics mode with the Queue panel 1280x800', (
          tester,
        ) async {
          await openLyrics(tester, const Size(1280, 800), (52, 32));
          await tester.tap(
            find.descendant(
              of: strip,
              matching: byKey('nowPlayingQueueAction'),
            ),
          );
          await pumpFor(tester);
          expect(panel, findsOneWidget);
          await expectLater(
            find.byKey(const ValueKey<String>('appShellScaffold')),
            matchesGoldenFile('goldens/touch_lyrics_panel_1280x800.png'),
          );
          await tester.pump(const Duration(milliseconds: 201));
        });
      });
    });
  });

  group('mobile mini player (#559)', () {
    const remoteSong = SongsTableData(
      id: 'pl-deezer-1',
      title: 'A Remote Track With A Fairly Long Title To Fill The Row',
      artistName: 'Remote Artist',
      isProvisional: true,
      isExternal: true,
    );

    Future<_TransportRecordingHandler> pumpMini(
      WidgetTester tester, {
      bool radio = false,
      Size? size,
      AppSettingsModel? settings,
    }) async {
      if (size != null) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
      }
      final handler = _TransportRecordingHandler();
      final playback = radio
          ? const PlaybackSnapshot(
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
                stationId: 'radio-1',
                stationName: 'Test Radio',
                streamUrl: 'https://example.com/radio',
              ),
            )
          : _activePlayback.copyWith(currentSongId: remoteSong.id);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(playback: playback),
          songByIdProvider.overrideWith((ref, id) => Stream.value(remoteSong)),
          audioHandlerProvider.overrideWithValue(handler),
          if (settings != null)
            appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return handler;
    }

    Finder strip() => find
        .byWidgetPredicate(
          (w) => w is GestureDetector && w.onHorizontalDragEnd != null,
        )
        .first;

    for (final radio in [false, true]) {
      testWidgets(
        'the strip ${radio ? 'radio' : 'remote'} cover follows Mini Player Art '
        'Shape, not the library or Now Playing art shape (S2a)',
        (tester) async {
          await pumpMini(
            tester,
            radio: radio,
            settings: const AppSettingsModel.defaults().copyWith(
              coverArtShape: 'square',
              nowPlayingArtShape: 'square',
              miniPlayerArtShape: 'circle',
            ),
          );
          final circle = find.byWidgetPredicate(
            (w) => w is ClipRRect && w.borderRadius == NavisRadius.pillAll,
          );
          // The radio strip has no swipe, so find its art by the station icon.
          expect(
            radio
                ? find.ancestor(of: find.byIcon(Icons.radio), matching: circle)
                : find.descendant(of: strip(), matching: circle),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets('a remote song shows no Remote tag and no skip buttons', (
      tester,
    ) async {
      // Phone-strip rules: the 800x600 test view is a bottom-nav tablet,
      // whose Floating card has skip buttons (see the S2c tablet group).
      await pumpMini(
        tester,
        settings: const AppSettingsModel.defaults().copyWith(
          miniPlayerStyle: 'docked',
        ),
      );
      final mini = strip();

      expect(
        find.descendant(
          of: mini,
          matching: find.byKey(
            const ValueKey<String>('remote-source-indicator'),
          ),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: mini, matching: find.text('Remote')),
        findsNothing,
      );
      expect(find.byTooltip('Previous'), findsNothing);
      expect(find.byTooltip('Next'), findsNothing);
      expect(find.byTooltip('Skip to Next'), findsNothing);
      // Title and artist only: two lines, so the strip keeps its height.
      expect(
        find.descendant(of: mini, matching: find.text(remoteSong.title)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: mini, matching: find.text('Remote Artist')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: mini, matching: find.byType(IconButton)),
        findsNWidgets(2),
      );
      expect(tester.getSize(mini).height, lessThan(72));
    });

    testWidgets('the title keeps a 12 dp gap before the play button', (
      tester,
    ) async {
      await pumpMini(tester);
      final mini = strip();
      final title = find.descendant(
        of: mini,
        matching: find.byWidgetPredicate(
          (w) => w is MarqueeText && w.text == remoteSong.title,
        ),
      );
      final play = find.descendant(
        of: mini,
        matching: find.byWidgetPredicate(
          (w) =>
              w is IconButton && (w.tooltip == 'Play' || w.tooltip == 'Pause'),
        ),
      );
      expect(
        tester.getRect(play).left - tester.getRect(title).right,
        greaterThanOrEqualTo(12),
      );
    });

    testWidgets('swipe left skips to next, swipe right to previous', (
      tester,
    ) async {
      final handler = await pumpMini(tester);
      await tester.fling(strip(), const Offset(-200, 0), 1500);
      await tester.pump();
      expect(handler.calls, <String>['next']);
      await tester.fling(strip(), const Offset(200, 0), 1500);
      await tester.pump();
      expect(handler.calls, <String>['next', 'previous']);
    });

    testWidgets('a slow drag over 56 px still skips; a short one does not', (
      tester,
    ) async {
      final handler = await pumpMini(tester);
      await tester.drag(strip(), const Offset(-30, 0));
      await tester.pump();
      expect(handler.calls, isEmpty);
      final gesture = await tester.startGesture(tester.getCenter(strip()));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(-10, 0));
      }
      await tester.pump(const Duration(seconds: 1));
      await gesture.up();
      await tester.pump();
      expect(handler.calls, <String>['next']);
    });

    testWidgets('a vertical drag never skips', (tester) async {
      final handler = await pumpMini(tester);
      await tester.fling(strip(), const Offset(0, -150), 1500);
      await tester.pump();
      await tester.fling(strip(), const Offset(20, -150), 1500);
      await tester.pump();
      expect(handler.calls, isEmpty);
    });

    testWidgets('Next and Previous are semantics custom actions', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final handler = await pumpMini(tester);
      final node = tester.getSemantics(
        find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics')),
      );
      final actions = {
        for (final id
            in node.getSemanticsData().customSemanticsActionIds ?? <int>[])
          CustomSemanticsAction.getAction(id)!.label: id,
      };
      expect(actions.keys, containsAll(<String>['Next', 'Previous']));
      final key = find.semantics.byPredicate((n) => n.id == node.id);
      tester.semantics.performAction(
        key,
        SemanticsAction.customAction,
        args: actions['Next'],
      );
      tester.semantics.performAction(
        key,
        SemanticsAction.customAction,
        args: actions['Previous'],
      );
      await tester.pump();
      expect(handler.calls, <String>['next', 'previous']);
      handle.dispose();
    });

    // Phone landscape (compact rail) keeps the buttons. The wide (>= 960 px)
    // bottom-nav strip does too, but no shell reaches it: tablets and
    // desktop use a rail or the desktop surface.
    const landscape = Size(900, 420);

    testWidgets('the phone landscape strip keeps Previous and Next', (
      tester,
    ) async {
      final handler = await pumpMini(tester, size: landscape);
      expect(find.byIcon(Icons.skip_previous_rounded), findsOneWidget);
      await tester.tap(find.byTooltip('Skip to Next'));
      await tester.pump();
      await tester.tap(find.byTooltip('Previous'));
      await tester.pump();
      expect(handler.calls, <String>['next', 'previous']);
    });

    testWidgets('the phone landscape strip hides them for radio', (
      tester,
    ) async {
      await pumpMini(tester, radio: true, size: landscape);
      expect(find.byTooltip('Previous'), findsNothing);
      expect(find.byTooltip('Skip to Next'), findsNothing);
      expect(find.byTooltip('Stop Radio'), findsOneWidget);
    });

    testWidgets('radio has no swipe and no custom actions', (tester) async {
      final handle = tester.ensureSemantics();
      final handler = await pumpMini(tester, radio: true);
      await tester.fling(
        find.byType(InkWell).last,
        const Offset(-200, 0),
        1500,
      );
      await tester.pump();
      expect(handler.calls, isEmpty);
      final node = tester.getSemantics(
        find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics')),
      );
      expect(
        node.getSemanticsData().customSemanticsActionIds ?? <int>[],
        isEmpty,
      );
      expect(find.byTooltip('Stop Radio'), findsOneWidget);
      handle.dispose();
    });
  });

  group('phone dock card (S2a)', () {
    Future<(ProviderContainer, _TransportRecordingHandler)> pumpDock(
      WidgetTester tester, {
      String style = 'floating',
      String shape = 'rounded',
      String nowPlayingShape = 'rounded',
      bool radio = false,
      Size size = const Size(390, 844),
      double textScale = 1,
      String progress = 'ring',
      Stream<Duration>? positions,
      PlaybackSnapshot? snapshot,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      final handler = _TransportRecordingHandler();
      final playback = radio
          ? const PlaybackSnapshot(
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
                stationId: 'radio-1',
                stationName: 'Test Radio',
                streamUrl: 'https://example.com/radio',
              ),
            )
          : (snapshot ?? _activePlayback);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(playback: playback),
          audioHandlerProvider.overrideWithValue(handler),
          if (positions != null)
            playbackPositionProvider.overrideWith((ref) => positions),
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                miniPlayerStyle: style,
                miniPlayerProgress: progress,
                miniPlayerArtShape: shape,
                nowPlayingArtShape: nowPlayingShape,
                nowPlayingLayout: 'classic',
                nowPlayingBackground: NowPlayingBackground.tinted,
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return (container, handler);
    }

    Finder strip() => find
        .byWidgetPredicate(
          (w) => w is GestureDetector && w.onHorizontalDragEnd != null,
        )
        .first;
    Finder radioStrip() =>
        find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics'));
    Finder reserve() =>
        find.byKey(const ValueKey<String>('bottomNavPlayerReserve'));
    bool expanded(ProviderContainer c) =>
        c.read(playerOverlayStackProvider).isNotEmpty;

    // style: (card left, card width, height, gap above the bar, reserve, page
    // inset). A floating card has no reserve: the page runs under it and reads
    // the slot as its bottom padding (S2d). Docked keeps its section.
    const table = <String, (double, double, double, double, double, double)>{
      'floating': (12, 366, 64, 8, 0, 76),
      'docked': (0, 390, 64, 0, 64, 0),
      'compact': (12, 366, 56, 8, 0, 68),
      'dockedCompact': (0, 390, 52, 0, 52, 0),
    };
    for (final MapEntry(key: style, value: t) in table.entries) {
      testWidgets('$style: card rect, bar gap and page reserve', (
        tester,
      ) async {
        await pumpDock(tester, style: style);
        final card = tester.getRect(radioStrip());
        expect(card.left, t.$1);
        expect(card.width, t.$2);
        expect(card.height, t.$3);
        expect(
          tester.getTopLeft(find.byType(NavigationBar)).dy - card.bottom,
          t.$4,
        );
        expect(tester.getSize(reserve()).height, t.$5);
        expect(_pageInset(tester), t.$6);
      });

      testWidgets(
        '$style: tapping the card is one dragEnd, Pause only its own haptic',
        (tester) async {
          final (container, handler) = await pumpDock(tester, style: style);
          final spy = HapticsSpy.install(tester);
          await tester.tap(strip());
          await tester.pumpAndSettle();
          expect(expanded(container), isTrue);
          expect(await spy.take(tester), ['dragEnd']);
          container.read(playerOverlayStackProvider.notifier).collapse();
          await tester.pumpAndSettle();
          await spy.take(tester);

          await tester.tap(find.byTooltip('Pause'));
          await tester.pump();
          // Pausing plays `release`; the card's dragEnd must not join it.
          expect(await spy.take(tester), ['release']);
          expect(handler.calls, isNotEmpty);
        },
      );

      testWidgets('$style: tap and fling up expand; vertical never skips', (
        tester,
      ) async {
        final (container, handler) = await pumpDock(tester, style: style);
        await tester.tap(strip());
        await tester.pumpAndSettle();
        expect(expanded(container), isTrue);
        container.read(playerOverlayStackProvider.notifier).collapse();
        await tester.pumpAndSettle();

        await tester.flingFrom(
          tester.getCenter(radioStrip()),
          const Offset(0, -120),
          1500,
        );
        await tester.pumpAndSettle();
        expect(expanded(container), isTrue);
        expect(handler.calls, isEmpty);
      });

      testWidgets('$style: fling left skips next, right previous', (
        tester,
      ) async {
        final (_, handler) = await pumpDock(tester, style: style);
        await tester.fling(strip(), const Offset(-200, 0), 1500);
        await tester.pump();
        await tester.fling(strip(), const Offset(200, 0), 1500);
        await tester.pump();
        expect(handler.calls, <String>['next', 'previous']);
      });
    }

    for (final style in ['floating', 'compact']) {
      testWidgets('$style: a fling from the side gap expands, a tap there '
          'does nothing', (tester) async {
        final (container, _) = await pumpDock(tester, style: style);
        final card = tester.getRect(radioStrip());
        final gap = Offset(card.left - 6, card.center.dy);
        await tester.tapAt(gap);
        await tester.pumpAndSettle();
        expect(expanded(container), isFalse);
        await tester.flingFrom(gap, const Offset(0, -120), 1500);
        await tester.pumpAndSettle();
        expect(expanded(container), isTrue);
      });
    }

    for (final (shape, radius) in [
      ('square', 8.0),
      ('rounded', 16.0),
      ('circle', 32.0),
    ]) {
      testWidgets('floating card radius follows Mini Player Art Shape $shape', (
        tester,
      ) async {
        await pumpDock(tester, shape: shape);
        final card = tester.widget<MiniDockCard>(find.byType(MiniDockCard));
        expect(card.radius, radius);
      });
    }

    testWidgets('Now Playing circle, Mini Player square: the card stays '
        'square (OW1b)', (tester) async {
      final (container, _) = await pumpDock(
        tester,
        shape: 'square',
        nowPlayingShape: 'circle',
      );
      expect(container.read(nowPlayingArtShapeProvider), 'circle');
      expect(container.read(miniPlayerArtShapeProvider), 'square');
      expect(tester.widget<MiniDockCard>(find.byType(MiniDockCard)).radius, 8);
    });

    testWidgets('the player sheet collapsedRadius follows Mini Player Art '
        'Shape, not Now Playing (OW1b)', (tester) async {
      final (container, _) = await pumpDock(
        tester,
        shape: 'circle',
        nowPlayingShape: 'square',
      );
      expect(container.read(miniPlayerArtShapeProvider), 'circle');
      expect(container.read(nowPlayingArtShapeProvider), 'square');
      final sheet = tester.widget<ExpandablePlayerSheet>(
        find.byType(ExpandablePlayerSheet),
      );
      expect(sheet.collapsedRadius, 32);
    });

    testWidgets('compact circle card radius is half its height', (
      tester,
    ) async {
      await pumpDock(tester, style: 'compact', shape: 'circle');
      expect(tester.widget<MiniDockCard>(find.byType(MiniDockCard)).radius, 28);
    });

    testWidgets('docked has no card', (tester) async {
      await pumpDock(tester, style: 'docked');
      expect(find.byType(MiniDockCard), findsNothing);
    });

    for (final style in ['floating', 'docked', 'compact']) {
      testWidgets('$style radio: Stop, no heart, no swipe', (tester) async {
        final (_, handler) = await pumpDock(tester, style: style, radio: true);
        expect(find.byTooltip('Stop Radio'), findsOneWidget);
        expect(find.byIcon(Icons.favorite_border), findsNothing);
        expect(
          find.descendant(of: radioStrip(), matching: find.byType(IconButton)),
          findsNWidgets(2),
        );
        await tester.fling(radioStrip(), const Offset(-200, 0), 1500);
        await tester.pump();
        expect(handler.calls, isEmpty);
      });
    }

    testWidgets('compact: one title line, no heart and no artist', (
      tester,
    ) async {
      await pumpDock(tester, style: 'compact');
      expect(find.byIcon(Icons.favorite_border), findsNothing);
      expect(find.byIcon(Icons.favorite), findsNothing);
      expect(
        find.descendant(of: radioStrip(), matching: find.byType(MarqueeText)),
        findsOneWidget,
      );
    });

    for (final style in ['floating', 'compact']) {
      testWidgets('$style at 360x780: no overflow, title keeps 120 px', (
        tester,
      ) async {
        await pumpDock(tester, style: style, size: const Size(360, 780));
        expect(tester.takeException(), isNull);
        final title = find.descendant(
          of: radioStrip(),
          matching: find.byType(MarqueeText),
        );
        expect(tester.getSize(title.first).width, greaterThanOrEqualTo(120));
      });
    }

    for (final width in [390.0, 360.0]) {
      for (final radio in [false, true]) {
        testWidgets(
          'compact ${radio ? 'radio ' : ''}controls keep 48 px hit targets at '
          '${width}px',
          (tester) async {
            await pumpDock(
              tester,
              style: 'compact',
              size: Size(width, 780),
              radio: radio,
            );
            expect(tester.takeException(), isNull);
            final buttons = find.descendant(
              of: radioStrip(),
              matching: find.byType(IconButton),
            );
            // The phone strip skips by swipe: Play, plus Stop on radio.
            expect(buttons, findsNWidgets(radio ? 2 : 1));
            for (final b in buttons.evaluate()) {
              final size = tester.getSize(find.byWidget(b.widget));
              expect(size.width, greaterThanOrEqualTo(48), reason: '$size');
              expect(size.height, greaterThanOrEqualTo(48), reason: '$size');
            }
            // The 56 px card is unchanged.
            expect(tester.getRect(radioStrip()).height, 56);
          },
        );
      }
    }

    for (final scale in [1.3, 1.6]) {
      testWidgets(
        'floating at text $scale: no overflow, card keeps its height',
        (tester) async {
          await pumpDock(tester, textScale: scale);
          expect(tester.takeException(), isNull);
          expect(tester.getRect(radioStrip()).height, greaterThanOrEqualTo(64));
        },
      );
    }

    group('tablet dock card (S2c)', () {
      const sizes = <Size>[Size(600, 960), Size(678, 1032), Size(834, 1194)];
      String label(Size s) => '${s.width.toInt()}x${s.height.toInt()}';
      final marquees = find.byType(MarqueeText);
      // The button's own box (the tooltip alone is its smaller visual).
      Rect button(WidgetTester tester, String tooltip) => tester.getRect(
        find
            .ancestor(
              of: find.byTooltip(tooltip),
              matching: find.byType(IconButton),
            )
            .first,
      );

      for (final size in sizes) {
        testWidgets('floating ${label(size)}: centred, min(pane - 48, 760) '
            'wide, 72 tall, 16 above the bar', (tester) async {
          await pumpDock(tester, size: size);
          expect(tester.takeException(), isNull);
          final card = tester.getRect(radioStrip());
          expect(card.width, closeTo(math.min(size.width - 48, 760.0), 0.01));
          expect(card.center.dx, closeTo(size.width / 2, 0.01));
          expect(card.height, 72);
          expect(
            tester.getTopLeft(find.byType(NavigationBar)).dy - card.bottom,
            16,
          );
          expect(tester.getSize(reserve()).height, 0);
          expect(_pageInset(tester), 92);
        });

        testWidgets('floating ${label(size)}: controls hug the end, title '
            'follows the cover, no bunching', (tester) async {
          await pumpDock(tester, size: size);
          final card = tester.getRect(radioStrip());
          expect(button(tester, 'Queue').right, closeTo(card.right - 4, 1));
          expect(
            tester.getRect(marquees.first).left,
            greaterThanOrEqualTo(card.left + 8 + 56 + 12 - 1),
          );
          // Previous, Play, Next, Like and Queue are all there, in order.
          final xs = [
            find.byIcon(Icons.skip_previous_rounded),
            find.byTooltip('Pause'),
            find.byIcon(Icons.skip_next_rounded),
            find.byIcon(Icons.favorite_border),
            find.byTooltip('Queue'),
          ].map((f) => tester.getCenter(f).dx).toList();
          expect(xs, orderedEquals([...xs]..sort()));
          expect(tester.getSize(find.byTooltip('Pause')).height, 48);
        });
      }

      testWidgets('compact 834x1194: cover, title and play only', (
        tester,
      ) async {
        await pumpDock(tester, style: 'compact', size: sizes.last);
        final card = tester.getRect(radioStrip());
        expect(card.height, 56);
        expect(card.width, 760 - 0.0);
        expect(button(tester, 'Pause').right, closeTo(card.right - 4, 1));
        expect(find.byTooltip('Queue'), findsNothing);
        expect(find.byIcon(Icons.skip_next_rounded), findsNothing);
        expect(find.byIcon(Icons.favorite_border), findsNothing);
      });

      testWidgets('Queue opens the queue overlay', (tester) async {
        final (container, _) = await pumpDock(tester, size: sizes.last);
        await tester.tap(find.byTooltip('Queue'));
        await tester.pumpAndSettle();
        expect(
          container.read(playerOverlayStackProvider),
          contains(PlayerOverlayRoute.queue),
        );
      });

      testWidgets('radio: Stop, no Queue, no skip buttons', (tester) async {
        await pumpDock(tester, size: sizes.last, radio: true);
        expect(find.byTooltip('Stop Radio'), findsOneWidget);
        expect(find.byTooltip('Queue'), findsNothing);
        expect(find.byIcon(Icons.skip_next_rounded), findsNothing);
      });

      testWidgets('docked 834x1194 keeps the full-width strip and no Queue', (
        tester,
      ) async {
        await pumpDock(tester, style: 'docked', size: sizes.last);
        expect(find.byType(MiniDockCard), findsNothing);
        expect(find.byTooltip('Queue'), findsNothing);
      });

      testWidgets('Now Playing open: the card is invisible and inert', (
        tester,
      ) async {
        final (container, _) = await pumpDock(tester, size: sizes.last);
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        final opacity = tester.widget<Opacity>(
          find.ancestor(of: radioStrip(), matching: find.byType(Opacity)).first,
        );
        expect(opacity.opacity, 0);
        expect(
          tester
              .widgetList<IgnorePointer>(
                find.ancestor(
                  of: radioStrip(),
                  matching: find.byType(IgnorePointer),
                ),
              )
              .any((w) => w.ignoring),
          isTrue,
        );
      });

      // (style, size, expected card height)
      for (final (style, size, height) in <(String, Size, double)>[
        ('floating', const Size(390, 844), 64.0),
        ('docked', const Size(390, 844), 64.0),
        ('compact', const Size(390, 844), 56.0),
        ('dockedCompact', const Size(390, 844), 52.0),
        ('dockedCompact', const Size(834, 1194), 52.0),
        ('dockedCompact', const Size(320, 568), 52.0),
        ('floating', const Size(834, 1194), 72.0),
      ]) {
        for (final scale in [1.0, 1.3, 2.0]) {
          testWidgets('$style ${label(size)} at text $scale: card stays '
              '$height tall, no overflow, artist drops from 1.3', (
            tester,
          ) async {
            await pumpDock(tester, style: style, size: size, textScale: scale);
            expect(tester.takeException(), isNull);
            expect(tester.getRect(radioStrip()).height, height);
            // The strip fills the page's bottom reserve exactly.
            if (style.startsWith('docked')) {
              expect(tester.getSize(reserve()).height, height);
            }
            final lines = find.descendant(of: radioStrip(), matching: marquees);
            expect(
              lines,
              findsNWidgets(
                style.toLowerCase().contains('compact') || scale > 1.15 ? 1 : 2,
              ),
            );
          });
        }
      }
    });

    testWidgets('dockedCompact strip: no heart, play stays reachable', (
      tester,
    ) async {
      await pumpDock(tester, style: 'dockedCompact');
      expect(
        find.descendant(
          of: radioStrip(),
          matching: find.byIcon(Icons.favorite_border),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: radioStrip(), matching: find.byTooltip('Pause')),
        findsOneWidget,
      );
    });

    testWidgets('rail Docked treats dockedCompact as Docked (64 px)', (
      tester,
    ) async {
      await pumpDock(
        tester,
        style: 'dockedCompact',
        size: const Size(1194, 834),
      );
      expect(tester.takeException(), isNull);
      expect(
        tester
            .getSize(find.byKey(const ValueKey<String>('railBottomMiniPlayer')))
            .height,
        64,
      );
    });

    for (final style in ['docked', 'compact', 'dockedCompact']) {
      testWidgets('phone $style dock golden', (tester) async {
        await pumpDock(tester, style: style);
        await expectLater(
          find.byKey(const ValueKey<String>('appShellScaffold')),
          matchesGoldenFile('goldens/phone_dock_${style}_390x844.png'),
        );
      });
    }

    for (final size in const [Size(834, 1194), Size(1194, 834)]) {
      testWidgets(
        'tablet floating dock golden ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          await pumpDock(tester, style: 'floating', size: size);
          await expectLater(
            find.byKey(const ValueKey<String>('appShellScaffold')),
            matchesGoldenFile(
              'goldens/tablet_dock_floating_${size.width.toInt()}x'
              '${size.height.toInt()}.png',
            ),
          );
        },
      );
    }

    testWidgets('tablet Now Playing golden 1194x834 (N0): window-wide, no rail '
        'and no card', (tester) async {
      final (container, _) = await pumpDock(
        tester,
        size: const Size(1194, 834),
      );
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(const ValueKey<String>('appShellScaffold')),
        matchesGoldenFile('goldens/tablet_now_playing_1194x834.png'),
      );
    });

    group('mini progress (S2b)', () {
      Finder painters<T extends CustomPainter>() =>
          find.byWidgetPredicate((w) => w is CustomPaint && w.painter is T);
      T painter<T extends CustomPainter>(WidgetTester tester) =>
          tester.widget<CustomPaint>(painters<T>()).painter! as T;
      Finder bar() => find.byType(LinearProgressIndicator);
      Finder play() => find.byTooltip('Pause');
      const styles = ['floating', 'docked', 'compact'];
      const variants = ['ring', 'edgeLine', 'fill', 'coverRing', 'off'];

      for (final style in styles) {
        for (final variant in variants) {
          testWidgets('$style x $variant: the expected progress element', (
            tester,
          ) async {
            await pumpDock(tester, style: style, progress: variant);
            expect(
              painters<MiniProgressRingPainter>(),
              findsNWidgets(
                variant == 'ring' || variant == 'coverRing' ? 1 : 0,
              ),
            );
            expect(
              painters<MiniProgressFillPainter>(),
              variant == 'fill' ? findsOneWidget : findsNothing,
            );
            expect(
              bar(),
              variant == 'edgeLine' ? findsOneWidget : findsNothing,
            );
            if (style == 'docked') {
              expect(tester.getRect(radioStrip()).height, 64);
            }
            expect(tester.takeException(), isNull);
          });

          testWidgets('$style x $variant: radio draws only the Edge Line', (
            tester,
          ) async {
            await pumpDock(
              tester,
              style: style,
              progress: variant,
              radio: true,
            );
            expect(painters<MiniProgressRingPainter>(), findsNothing);
            expect(painters<MiniProgressFillPainter>(), findsNothing);
            expect(
              bar(),
              variant == 'edgeLine' ? findsOneWidget : findsNothing,
            );
            if (style == 'docked') {
              expect(tester.getRect(radioStrip()).height, 64);
            }
          });
        }
      }

      // style, width: (button, ring centreline radius)
      for (final (style, width, visual) in const [
        ('floating', 390.0, 46.0),
        ('docked', 390.0, 46.0),
        ('floating', 360.0, 44.0),
        ('compact', 390.0, 40.0),
        ('compact', 360.0, 40.0),
      ]) {
        testWidgets('ring around Play: $style at $width is concentric', (
          tester,
        ) async {
          await pumpDock(
            tester,
            style: style,
            size: Size(width, 780),
            progress: 'ring',
          );
          final ring = painters<MiniProgressRingPainter>();
          final box = tester.getRect(ring);
          expect(box.center, tester.getCenter(play()));
          expect(box.size, Size.square(visual + 10));
          expect(
            painter<MiniProgressRingPainter>(tester).cornerRadius,
            visual / 2 + 3.75,
          );
          if (style != 'docked') {
            expect(
              tester
                      .getRect(find.byType(MiniDockCard))
                      .inflate(0)
                      .contains(box.topLeft) &&
                  tester
                      .getRect(find.byType(MiniDockCard))
                      .contains(box.bottomRight),
              isTrue,
            );
          }
          expect(tester.takeException(), isNull);
        });
      }

      for (final (style, slot) in const [
        ('floating', 48.0),
        ('compact', 40.0),
      ]) {
        testWidgets('cover ring: $style box is the slot plus 6', (
          tester,
        ) async {
          await pumpDock(tester, style: style, progress: 'coverRing');
          final box = tester.getRect(painters<MiniProgressRingPainter>());
          expect(box.size, Size.square(slot + 6));
          final art = slot - 4;
          expect(
            painter<MiniProgressRingPainter>(tester).cornerRadius,
            artworkBorderRadius('rounded', extent: art).topLeft.x + 3.75,
          );
        });
      }

      for (final (style, slot) in const [
        ('floating', 48.0),
        ('compact', 40.0),
      ]) {
        testWidgets('radio with Cover Ring: $style cover is full size', (
          tester,
        ) async {
          await pumpDock(
            tester,
            style: style,
            progress: 'coverRing',
            radio: true,
          );
          final art = find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_MiniRadioArt',
          );
          expect(tester.getSize(art), Size.square(slot));
          expect(painters<MiniProgressRingPainter>(), findsNothing);
        });
      }

      testWidgets('docked cover ring sits 12 from the screen edge', (
        tester,
      ) async {
        await pumpDock(tester, style: 'docked', progress: 'coverRing');
        final box = tester.getRect(painters<MiniProgressRingPainter>());
        expect(box.left, 12);
      });

      testWidgets('rail docked cover ring keeps its 9 px strip inset', (
        tester,
      ) async {
        await pumpDock(
          tester,
          style: 'docked',
          progress: 'coverRing',
          size: const Size(1194, 834),
        );
        final box = tester.getRect(painters<MiniProgressRingPainter>());
        final strip = tester.getRect(radioStrip());
        expect(box.left - strip.left, 12 - 3);
      });

      testWidgets('cover ring of a circle cover is a circle', (tester) async {
        await pumpDock(tester, progress: 'coverRing', shape: 'circle');
        expect(
          painter<MiniProgressRingPainter>(tester).cornerRadius,
          44 / 2 + 3.75,
        );
      });

      testWidgets('position ticks repaint the ring without rebuilding the '
          'strip', (tester) async {
        final positions = StreamController<Duration>();
        addTearDown(positions.close);
        await pumpDock(tester, positions: positions.stream);
        final button = tester.widget<IconButton>(
          find.ancestor(
            of: find.byIcon(Icons.pause_rounded),
            matching: find.byType(IconButton),
          ),
        );
        final values = <double>[];
        for (final s in [30, 60, 90]) {
          positions.add(Duration(seconds: s));
          // One pump delivers the event, the next rebuilds the leaf.
          await tester.pump();
          await tester.pump();
          values.add(painter<MiniProgressRingPainter>(tester).value);
        }
        expect(values, <double>[30 / 210, 60 / 210, 90 / 210]);
        expect(
          identical(
            tester.widget<IconButton>(
              find.ancestor(
                of: find.byIcon(Icons.pause_rounded),
                matching: find.byType(IconButton),
              ),
            ),
            button,
          ),
          isTrue,
        );
      });

      testWidgets('a pending seek shows the seek target', (tester) async {
        await pumpDock(
          tester,
          progress: 'fill',
          snapshot: _activePlayback.copyWith(
            pendingSeekPosition: const Duration(seconds: 105),
          ),
        );
        expect(painter<MiniProgressFillPainter>(tester).value, 0.5);
      });

      testWidgets('the Edge Line follows the seek target too', (tester) async {
        await pumpDock(
          tester,
          progress: 'edgeLine',
          snapshot: _activePlayback.copyWith(
            pendingSeekPosition: const Duration(seconds: 105),
          ),
        );
        expect(tester.widget<LinearProgressIndicator>(bar()).value, 0.5);
      });

      for (final style in styles) {
        for (final variant in variants) {
          testWidgets('$style x $variant: 360 wide, radio and text 1.6 fit', (
            tester,
          ) async {
            await pumpDock(
              tester,
              style: style,
              progress: variant,
              size: const Size(360, 780),
              textScale: 1.6,
            );
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox());
            await pumpDock(
              tester,
              style: style,
              progress: variant,
              size: const Size(360, 780),
              radio: true,
            );
            expect(tester.takeException(), isNull);
          });
        }
      }

      // Tablets follow the stored progress style like the phone dock (S2c).
      testWidgets('the tablet bottom-nav Docked strip follows Edge Line', (
        tester,
      ) async {
        await pumpDock(
          tester,
          style: 'docked',
          progress: 'edgeLine',
          size: const Size(800, 1280),
        );
        expect(bar(), findsOneWidget);
        expect(painters<MiniProgressRingPainter>(), findsNothing);
      });

      testWidgets('the tablet bottom-nav Floating card draws the Ring', (
        tester,
      ) async {
        await pumpDock(tester, size: const Size(800, 1280));
        expect(bar(), findsNothing);
        expect(painters<MiniProgressRingPainter>(), findsOneWidget);
      });

      for (final variant in ['edgeLine', 'fill', 'coverRing']) {
        testWidgets('$variant golden', (tester) async {
          await pumpDock(tester, progress: variant);
          await expectLater(
            find.byKey(const ValueKey<String>('appShellScaffold')),
            matchesGoldenFile(
              'goldens/phone_dock_progress_${variant}_390x844.png',
            ),
          );
        });
      }
    });

    testWidgets('floating drag up never remounts Now Playing', (tester) async {
      final (container, _) = await pumpDock(tester);
      final before = tester.element(
        find.byType(NowPlayingScreen, skipOffstage: false),
      );
      await tester.flingFrom(
        tester.getCenter(radioStrip()),
        const Offset(0, -120),
        1500,
      );
      await tester.pumpAndSettle();
      expect(expanded(container), isTrue);
      expect(
        tester.element(find.byType(NowPlayingScreen, skipOffstage: false)),
        same(before),
      );
    });

    testWidgets('floating with reduced motion: the card and slot are still, '
        'open and close land without travel', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final (container, _) = await pumpDock(tester);
      expect(tester.getRect(radioStrip()).left, 12);
      expect(tester.getSize(reserve()).height, 0);
      expect(_pageInset(tester), 76);
      expect(
        tester.widget<AnimatedContainer>(reserve()).duration,
        Duration.zero,
      );

      await tester.tap(strip());
      await tester.pumpAndSettle();
      expect(expanded(container), isTrue);
      expect(_navBarOpacity(tester), 0);
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse);
      _expectNavBarShown(tester);
      expect(tester.getRect(radioStrip()).left, 12);
      expect(tester.takeException(), isNull);
    });

    for (final style in ['floating', 'docked', 'compact']) {
      testWidgets('$style: card and nav bar are fully faded once the drag '
          'passes the edge fade, half way before', (tester) async {
        await pumpDock(tester, style: style);
        Finder opacityOf(Finder f) =>
            find.ancestor(of: f, matching: find.byType(Opacity)).first;
        // The card (docked: the strip) rides inside the sheet's mini Opacity.
        final strip = style == 'docked'
            ? find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics'))
            : find.byType(MiniDockCard);
        double cardOpacity() =>
            tester.widget<Opacity>(opacityOf(strip)).opacity;

        final gesture = await tester.startGesture(
          tester.getCenter(radioStrip()),
        );
        await gesture.moveBy(const Offset(0, -24));
        await tester.pump();
        expect(cardOpacity(), allOf(greaterThan(0), lessThan(1)));
        expect(_navBarOpacity(tester), allOf(greaterThan(0), lessThan(1)));

        // ~200 px of a ~700 px travel: past the 15% edge fade.
        await gesture.moveBy(const Offset(0, -180));
        await tester.pump();
        expect(cardOpacity(), 0);
        expect(_navBarOpacity(tester), 0);
        await gesture.up();
        await tester.pumpAndSettle();
      });
    }

    // The shell-level swipe-down, queue-guard and back-press tests above run
    // at the Floating default; these pin the same behaviour on Docked.
    testWidgets('docked: F2 a swipe-down release continues the queue sheet '
        'without a stall', (tester) async {
      final (container, _) = await pumpDock(
        tester,
        style: 'docked',
        size: const Size(400, 860),
      );
      // QP1 P2b-1: with Now Playing open the queue is its sheet; the overlay
      // (this test) is the collapsed queue-only form.
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await tester.pumpAndSettle();

      final translation = find.byKey(
        const ValueKey<String>('queueOverlayTranslation'),
      );
      double travel() =>
          tester.widget<FractionalTranslation>(translation).translation.dy;
      final start = tester.getCenter(
        find.descendant(
          of: find.byType(QueueSheet),
          matching: find.text('Queue'),
        ),
      );
      final gesture = await tester.startGesture(start);
      var y = start.dy;
      final dragTravel = <double>[];
      for (var i = 1; i <= 10; i++) {
        y += 24;
        await gesture.moveTo(
          Offset(start.dx, y),
          timeStamp: Duration(milliseconds: 16 * i),
        );
        await tester.pump(const Duration(milliseconds: 16));
        dragTravel.add(travel());
      }
      await gesture.up(timeStamp: const Duration(milliseconds: 176));
      final afterTravel = <double>[];
      for (var ms = 16; ms <= 320; ms += 16) {
        await tester.pump(const Duration(milliseconds: 16));
        if (translation.evaluate().isEmpty) {
          break;
        }
        afterTravel.add(travel());
      }
      final dragSpeed = dragTravel.last - dragTravel[dragTravel.length - 2];
      final releaseSpeed = (afterTravel[3] - afterTravel[0]) / 3;
      expect(releaseSpeed, greaterThan(dragSpeed * 0.5));
    });

    for (final (fromBottom, opens) in [(20.0, false), (300.0, true)]) {
      testWidgets('docked: a swipe up from ${fromBottom.toInt()} px above the '
          'bottom ${opens ? 'opens' : 'does not open'} the queue', (
        tester,
      ) async {
        // QP1 P2b-1: Classic claims a pull from the action row, so the start
        // that must not open is inside the gesture-navigation edge (the larger
        // of the view padding and the inset), where the 120 dp guard begins.
        if (!opens) {
          const inset = FakeViewPadding(bottom: 34);
          tester.view
            ..padding = inset
            ..viewPadding = inset
            ..systemGestureInsets = inset;
          addTearDown(tester.view.resetPadding);
          addTearDown(tester.view.resetViewPadding);
          addTearDown(tester.view.resetSystemGestureInsets);
        }
        final (container, _) = await pumpDock(tester, style: 'docked');
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        await tester.flingFrom(
          Offset(195, 844 - fromBottom),
          const Offset(0, -150),
          2000,
        );
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), opens);
        expect(expanded(container), isTrue);
      });
    }

    // The 120 dp guard sits above the system strip (the larger of the two
    // insets, not their sum): a fling starting on its boundary (690) is
    // still the sheet's one stop, one dp above it (688) opens the queue.
    for (final (startY, opens) in <(double, bool)>[(690, false), (688, true)]) {
      testWidgets('docked: a fling starting at y=$startY with 34 dp insets '
          '${opens ? 'opens the queue' : 'stays inside the guard'}', (
        tester,
      ) async {
        const inset = FakeViewPadding(bottom: 34);
        tester.view
          ..padding = inset
          ..viewPadding = inset
          ..systemGestureInsets = inset;
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        addTearDown(tester.view.resetSystemGestureInsets);
        final (container, _) = await pumpDock(tester, style: 'docked');
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        await tester.flingFrom(
          Offset(195, startY),
          const Offset(0, -150),
          2000,
        );
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), opens);
        expect(expanded(container), isTrue);
      });
    }

    testWidgets('docked: back dismisses the queue, then Now Playing, and '
        'brings the nav bar back', (tester) async {
      final (container, _) = await pumpDock(tester, style: 'docked');
      await tester.tap(strip());
      await _settleAtFrameRate(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(expanded(container), isTrue);

      await tester.binding.handlePopRoute();
      await _settleAtFrameRate(tester);
      expect(expanded(container), isFalse);
      _expectNavBarShown(tester);
    });
  });

  testWidgets('mobile mini player like on a flagged external song is refused', (
    tester,
  ) async {
    final playbackHandler = _RecordingLikePlaybackHandler();
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(
          playback: _activePlayback.copyWith(currentSongId: 'pl-deezer-1'),
        ),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(flaggedSong),
        ),
        audioHandlerProvider.overrideWithValue(playbackHandler),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final like = find.byTooltip('Like unavailable for remote songs');
    expect(like, findsOneWidget);
    final spy = HapticsSpy.install(tester);
    await tester.tap(like);
    await tester.pump();

    expect(await spy.take(tester), ['reject']);
    expect(playbackHandler.toggleLikeCalls, 0);
    expect(find.text('Not available for remote tracks.'), findsOneWidget);
  });

  testWidgets('desktop Lyrics shows instrumental status', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(
        desktopRuntime: true,
        instrumental: true,
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
    );
    await tester.pumpAndSettle();
    // N5a: Lyrics opens the stage with inline lyrics (no overlay header).
    expect(find.byKey(const ValueKey<String>('desktopStage')), findsOneWidget);
    expect(find.text('Instrumental'), findsOneWidget);
    expect(find.text('No Lyrics Available'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'desktop Lyrics retains the current track context in its header',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 600);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          songByIdProvider.overrideWith(
            (ref, songId) => Stream.value(
              songId == _longMetadataSong.id ? _longMetadataSong : null,
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
      );
      await pumpBounded(tester);

      // N5a: the stage keeps the track context in its title block (the
      // overlay's header and its golden are gone).
      final stage = find.byKey(const ValueKey<String>('desktopStage'));
      expect(stage, findsOneWidget);
      expect(
        find.descendant(
          of: stage,
          matching: find.textContaining(_longMetadataSong.artistName!),
        ),
        findsWidgets,
      );
      expect(
        find.byKey(const ValueKey<String>('nowPlayingCloseButton')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('nowPlayingCloseButton')),
      );
      await pumpBounded(tester);
      expect(stage, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(milliseconds: 201));
    },
  );

  testWidgets('desktop Lyrics keeps long context readable at 200 percent', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == _longMetadataSong.id ? _longMetadataSong : null,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view)
            .copyWith(textScaler: const TextScaler.linear(2)),
        child: UncontrolledProviderScope(
          container: container,
          child: testNavisApp,
        ),
      ),
    );
    await pumpBounded(tester);

    await tester.tap(
      find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
    );
    await pumpBounded(tester);

    // N5a: the stage's title block replaces the overlay header and its
    // golden; the 200 percent check is that nothing overflows.
    expect(find.byKey(const ValueKey<String>('desktopStage')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 201));
  });

  for (final entry in <(String, String, NavisControlColor)>[
    ('pastel', 'light', NavisControlColor.accent),
    ('pastel', 'dark', NavisControlColor.accent),
    ('neutral', 'light', NavisControlColor.accent),
    ('pastel', 'light', NavisControlColor.white),
    ('neutral', 'dark', NavisControlColor.white),
  ]) {
    testWidgets('phone mini player Play is the solid action in every style '
        '(${entry.$1} ${entry.$2} ${entry.$3.name})', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      const radioPlayback = PlaybackSnapshot(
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
          stationId: 'radio-1',
          stationName: 'Test Radio',
          streamUrl: 'https://example.com/radio',
        ),
      );
      final settings = const AppSettingsModel.defaults().copyWith(
        themeMode: entry.$2,
        colorStyle: entry.$1,
        controlColor: entry.$3.name,
      );
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(playback: radioPlayback),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final button = tester.widget<IconButton>(
        find
            .ancestor(
              of: find.byTooltip('Pause'),
              matching: find.byType(IconButton),
            )
            .first,
      );
      final scheme = Theme.of(tester.element(find.byType(Scaffold).first))
          .colorScheme;
      final data = NavisColorStyleData.of(
        tester.element(find.byType(Scaffold).first),
      );
      expect(
        button.style!.backgroundColor!.resolve(<WidgetState>{}),
        data.playButtonFill(scheme),
      );
      expect(
        button.style!.foregroundColor!.resolve(<WidgetState>{}),
        data.onPlayButtonFill(scheme),
      );
      expect(
        data.playButtonFill(scheme),
        entry.$3 == NavisControlColor.white ? Colors.white : scheme.primary,
      );
      expect(
        button.style!.shape!.resolve(<WidgetState>{}),
        isA<CircleBorder>(),
      );
    });
  }

  for (final controls in NavisControlColor.values) {
    testWidgets('Desktop Play and the selected rail tile follow the accent '
        'contract (${controls.name} controls)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1008, 640);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        themeMode: 'light',
        colorStyle: 'pastel',
        controlColor: controls.name,
      );
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            desktopRuntime: true,
            playback: _activePlayback,
          ),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final context = tester.element(find.byType(Scaffold).first);
      final scheme = Theme.of(context).colorScheme;
      final data = NavisColorStyleData.of(context);
      expect(data.controls, controls);

      Color? fillOf(Finder finder) => tester
          .widget<Material>(
            find.descendant(of: finder, matching: find.byType(Material)).first,
          )
          .color;
      final play = find.byKey(
        const ValueKey<String>('desktopPlayerPlayPauseButton'),
      );
      expect(fillOf(play), data.playButtonFill(scheme));
      expect(
        IconTheme.of(
          tester.element(
            find.descendant(of: play, matching: find.byType(Icon)).first,
          ),
        ).color,
        data.onPlayButtonFill(scheme),
      );
      expect(
        fillOf(find.byKey(const ValueKey('railNavTile-0'))),
        data.tonalControlFill(scheme),
      );
      expect(
        controls == NavisControlColor.white,
        data.tonalControlFill(scheme) != scheme.secondaryContainer,
      );
    });
  }

  testWidgets(
    'short Desktop player bar keeps a long radio credit on one line at 130%',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1008, 640);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      const radioPlayback = PlaybackSnapshot(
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
          stationId: 'radio-1',
          stationName: 'Test Radio',
          streamUrl: 'https://example.com/radio',
          nowPlayingTitle: 'A Very Long Radio Track Title',
          nowPlayingArtist:
              'First Credited Artist; Second Credited Artist; '
              'Third Credited Artist; Fourth Credited Artist; '
              'Fifth Credited Artist; Sixth Credited Artist',
        ),
      );
      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(
          desktopRuntime: true,
          playback: radioPlayback,
        ),
      );
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(tester.view)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: UncontrolledProviderScope(
            container: container,
            child: testNavisApp,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final bar = find.byKey(const ValueKey<String>('desktopPlayerBar'));
      expect(tester.getSize(bar).height, closeTo(77.522, 0.01));
      expect(find.text('First Credited Artist'), findsOneWidget);
      // The credits sit in a one-line clip: longer runs never overflow the bar.
      final clip = find.ancestor(
        of: find.text('First Credited Artist'),
        matching: find.byType(ClipRect),
      );
      expect(tester.getSize(clip.first).height, lessThan(24));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(milliseconds: 201));
    },
  );

  testWidgets('Desktop radio keeps invalid action slots visibly disabled', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    const radioPlayback = PlaybackSnapshot(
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
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(
        desktopRuntime: true,
        playback: radioPlayback,
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    for (final entry in <(String, String)>[
      ('desktopPlayerFavoriteButton', 'Favorite is unavailable for radio'),
      ('desktopPlayerLyricsButton', 'Lyrics are unavailable for radio'),
      ('desktopQueueButton', 'Queue is unavailable for radio'),
    ]) {
      final key = entry.$1;
      final finder = find.byKey(ValueKey<String>(key));
      expect(finder, findsOneWidget);
      expect(desktopActionButton(tester, key).onPressed, isNull);
      expect(
        tester.getSize(finder),
        const Size(32, 32),
      ); // two-row action cluster (800x600)
      final semantics = tester.getSemantics(finder);
      expect(semantics.label, entry.$2);
      expect(
        semantics.getSemanticsData().hasAction(SemanticsAction.tap),
        isFalse,
      );
    }
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is NavisTooltip &&
            widget.message == 'Favorite is unavailable for radio',
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is NavisTooltip &&
            widget.message == 'Lyrics are unavailable for radio',
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is NavisTooltip &&
            widget.message == 'Queue is unavailable for radio',
      ),
      findsOneWidget,
    );
    expect(
      desktopActionButton(tester, 'desktopPlayerMiniPlayerButton').onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  for (final width in <double>[800, 1280]) {
    testWidgets('Desktop radio at $width shows EQ, Play, Stop and no Speed', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 700);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      const radioPlayback = PlaybackSnapshot(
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
          stationId: 'radio-1',
          stationName: 'Test Radio',
          streamUrl: 'https://example.com/radio',
        ),
      );
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            desktopRuntime: true,
            playback: radioPlayback,
          ),
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(FakeEqController.new),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final eq = find.byKey(const ValueKey('desktopPlayerEqualizerButton'));
      final play = find.byKey(const ValueKey('desktopPlayerPlayPauseButton'));
      final stop = find.byTooltip('Stop Radio');
      expect(eq, findsOneWidget);
      expect(stop, findsOneWidget);
      expect(tester.getCenter(eq).dx, lessThan(tester.getCenter(play).dx));
      expect(tester.getCenter(play).dx, lessThan(tester.getCenter(stop).dx));
      expect(
        find.byKey(const ValueKey('desktopPlayerSpeedButton')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('560x360 Mini Player keeps its essential empty controls', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 360);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(
          desktopRuntime: true,
          playback: const PlaybackSnapshot.idle(),
        ),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('miniPlayerExitButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('miniPlayerAlwaysOnTop')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey('desktopMiniPlayerSurface')),
      matchesGoldenFile('goldens/mini_player_empty_560x360.png'),
    );
  });

  testWidgets(
    '560x360 active Mini Player start-aligns metadata and keeps volume',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(560, 360);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final windowController = DesktopWindowController.fallback(
        desktopRuntime: true,
      );
      await windowController.setMiniPlayerMode(true);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          desktopWindowControllerProvider.overrideWith(
            (ref) => windowController,
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
        findsOneWidget,
      );
      expect(
        tester
            .getSize(
              find.byKey(
                const ValueKey<String>('desktopMiniPlayerVolumeSlider'),
              ),
            )
            .width,
        greaterThan(160),
      );
      expect(
        find.byKey(const ValueKey('miniPlayerExitButton')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('miniPlayerAlwaysOnTop')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<MarqueeText>(
              find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
            )
            .textAlign,
        TextAlign.start,
      );
      expect(
        tester
            .widget<MarqueeText>(
              find.byKey(const ValueKey<String>('desktopMiniPlayerArtist')),
            )
            .textAlign,
        TextAlign.start,
      );
      final floatingControls = tester.getRect(
        find.byKey(const ValueKey<String>('miniPlayerFloatingWindowControls')),
      );
      final title = tester.getRect(
        find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
      );
      final pin = tester.getRect(
        find.byKey(const ValueKey<String>('miniPlayerAlwaysOnTop')),
      );
      expect(
        floatingControls.left,
        greaterThan(
          tester
                  .getSize(
                    find.byKey(
                      const ValueKey<String>('desktopMiniPlayerSurface'),
                    ),
                  )
                  .width *
              .8,
        ),
      );
      expect(title.overlaps(floatingControls), isFalse);
      expect(pin.left, greaterThanOrEqualTo(floatingControls.left));

      await tester.tap(
        find.byKey(const ValueKey<String>('miniPlayerAlwaysOnTop')),
      );
      await tester.pump();
      expect(windowController.miniAlwaysOnTop, isTrue);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('desktopMiniPlayerSurface')),
        matchesGoldenFile('goldens/mini_player_active_560x360.png'),
      );
    },
  );

  testWidgets('560x360 Mini Player preserves remote-source provenance', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 360);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == _remoteMetadataSong.id ? _remoteMetadataSong : null,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('remote-source-indicator')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey('desktopMiniPlayerSurface')),
      matchesGoldenFile('goldens/mini_player_remote_metadata_560x360.png'),
    );
  });

  testWidgets('560x360 radio Mini Player shows live stop-safe transport', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 360);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    const radioPlayback = PlaybackSnapshot(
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
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(
          desktopRuntime: true,
          playback: radioPlayback,
        ),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.text('LIVE'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('desktopMiniPlayerSeekSlider')),
      findsNothing,
    );
    expect(find.byTooltip('Previous'), findsNothing);
    expect(find.byTooltip('Stop Radio'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  const radioMiniPlayback = PlaybackSnapshot(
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
      stationId: 'radio-1',
      stationName: 'Test Radio',
      streamUrl: 'https://example.com/radio',
    ),
  );

  Future<void> pumpTightMini(
    WidgetTester tester, {
    PlaybackSnapshot? playback,
    List<Override> extra = const <Override>[],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 360);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(
          desktopRuntime: true,
          playback: playback ?? _activePlayback,
        ),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
        ...extra,
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('560x360 Mini Player puts Play on the column axis, More on '
      'its edge', (tester) async {
    await pumpTightMini(
      tester,
      extra: <Override>[
        coverArtShapeProvider.overrideWithValue('square'),
        nowPlayingArtShapeProvider.overrideWithValue('square'),
        miniPlayerArtShapeProvider.overrideWithValue('circle'),
      ],
    );
    final column = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
    );
    final play = tester.getCenter(find.byTooltip('Pause'));
    final prev = tester.getCenter(find.byTooltip('Previous'));
    final next = tester.getCenter(find.byTooltip('Next'));
    final more = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerMoreButton')),
    );
    expect(play.dx, closeTo(column.center.dx, 1));
    expect(prev.dx, lessThan(play.dx));
    expect(next.dx, greaterThan(play.dx));
    expect(more.left, greaterThan(next.dx));
    expect(more.right, closeTo(column.right, 1));
    // The volume track ends where the seek track does (track insets 24 and
    // 10 px, so the volume box is pulled in 14).
    final seekSlider = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerSeekSlider')),
    );
    final volumeSlider = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
        matching: find.byType(Slider),
      ),
    );
    expect(volumeSlider.right, closeTo(seekSlider.right - 14, 1));
    final tight = find.byKey(
      const ValueKey<String>('desktopMiniPlayerTightPlayback'),
    );
    // The fixture's cover is the placeholder `_MiniRemoteArt`, a ClipRRect
    // whose corners follow Mini Player Art Shape (circle), not Now Playing
    // Art Shape (square) or Artwork Shape (`cover`: square).
    final art = find.descendant(of: tight, matching: find.byType(ClipRRect));
    expect(
      tester.getTopLeft(art.first).dx,
      closeTo(tester.getTopLeft(tight).dx + 24, 1),
    );
    expect(
      tester.widget<ClipRRect>(art.first).borderRadius.resolve(null).topLeft.x,
      greaterThan(0),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop Mini Player cover uses Mini Player Art Shape, not Now '
      'Playing (OW1b)', (tester) async {
    await pumpTightMini(
      tester,
      extra: <Override>[
        coverArtShapeProvider.overrideWithValue('square'),
        nowPlayingArtShapeProvider.overrideWithValue('square'),
        miniPlayerArtShapeProvider.overrideWithValue('circle'),
      ],
    );
    final tight = find.byKey(
      const ValueKey<String>('desktopMiniPlayerTightPlayback'),
    );
    final clip = tester.widget<ClipRRect>(
      find.descendant(of: tight, matching: find.byType(ClipRRect)).first,
    );
    // Circle is the pill radius; Now Playing (square) would give zero.
    expect(clip.borderRadius, NavisRadius.pillAll);
  });

  testWidgets('560x360 radio Mini Player keeps Play on the axis, Stop right, '
      'More at the edge', (tester) async {
    await pumpTightMini(tester, playback: radioMiniPlayback);
    final column = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
    );
    final play = tester.getCenter(find.byTooltip('Pause'));
    final stop = tester.getCenter(find.byTooltip('Stop Radio'));
    final more = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerMoreButton')),
    );
    expect(find.byTooltip('Previous'), findsNothing);
    expect(play.dx, closeTo(column.center.dx, 1));
    expect(stop.dx, greaterThan(play.dx));
    expect(more.left, greaterThan(stop.dx));
    expect(more.right, closeTo(column.right, 1));
    expect(
      tester
          .widget<MarqueeText>(
            find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
          )
          .textAlign,
      TextAlign.start,
    );
    final live = tester.getRect(find.byType(Chip));
    expect(live.left, closeTo(column.left, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('560x360 Mini Player Pin and Return keep 40 px hit targets', (
    tester,
  ) async {
    await pumpTightMini(tester);
    for (final key in <String>[
      'miniPlayerAlwaysOnTop',
      'miniPlayerExitButton',
    ]) {
      final size = tester.getSize(find.byKey(ValueKey<String>(key)));
      expect(size.width, greaterThanOrEqualTo(40), reason: key);
      expect(size.height, greaterThanOrEqualTo(40), reason: key);
      expect(size.width, lessThanOrEqualTo(40.5), reason: key);
      expect(
        find
            .descendant(
              of: find.byKey(ValueKey<String>(key)),
              matching: find.byType(DecoratedBox),
            )
            .evaluate()
            .map((e) => (e.renderObject! as RenderBox).size)
            .contains(const Size.square(32)),
        isTrue,
        reason: '$key draws a 32 px disc',
      );
    }
    final surface = tester.getSize(
      find.byKey(const ValueKey<String>('desktopMiniPlayerSurface')),
    );
    final cluster = tester.getRect(
      find.byKey(const ValueKey<String>('miniPlayerFloatingWindowControls')),
    );
    expect(cluster.right, lessThanOrEqualTo(surface.width - 8));
    expect(tester.takeException(), isNull);
  });

  Future<void> pumpWideMini(
    WidgetTester tester, {
    Size size = const Size(720, 405),
    PlaybackSnapshot? playback,
    double textScale = 1,
    bool settle = true,
    List<Override> extra = const <Override>[],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(
          desktopRuntime: true,
          playback: playback ?? _activePlayback,
        ),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
        ...extra,
      ],
    );
    final app = UncontrolledProviderScope(
      container: container,
      child: testNavisApp,
    );
    await tester.pumpWidget(
      textScale == 1
          ? app
          : MediaQuery(
              data: MediaQueryData.fromView(tester.view)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: app,
            ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // A long title's marquee never settles.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }
  }

  testWidgets(
    '720x405 Mini Player song: Play on the seek axis, volume on the seek '
    'edge',
    (tester) async {
      await pumpWideMini(tester);
      final seek = tester.getRect(
        find.byKey(const ValueKey<String>('nowPlayingSeekSlider')),
      );
      final volume = tester.getRect(
        find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
      );
      final play = tester.getCenter(find.byTooltip('Pause'));
      expect(play.dx, closeTo(seek.center.dx, 1));
      expect(volume.right, closeTo(seek.right, 1));
      // One secondary row: the volume ends the action row.
      expect(
        volume.center.dy,
        closeTo(tester.getCenter(find.byTooltip('Like')).dy, 4),
      );
      expect(
        volume.left,
        greaterThan(tester.getRect(find.byTooltip('Settings')).right),
      );
      expect(volume.width, greaterThanOrEqualTo(120));
      // The title is start-aligned with the column, not centred.
      final titleText = find.descendant(
        of: find
            .descendant(
              of: find.byKey(
                const ValueKey<String>('compact-wide-player-page'),
              ),
              matching: find.byType(MarqueeText),
            )
            .first,
        matching: find.byType(RichText),
      );
      expect(tester.getRect(titleText.first).left, closeTo(seek.left, 1));
      // The wide cover follows Cover Shape.
      expect(
        tester
            .widget<CoverArtImage>(
              find.descendant(
                of: find.byKey(
                  const ValueKey<String>('compact-wide-player-page'),
                ),
                matching: find.byType(CoverArtImage),
              ),
            )
            .shape,
        ArtworkShapeRole.nowPlaying,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('720x405 radio Mini Player: EQ, Play and Stop on the slots, '
      'volume on its own full-width row', (tester) async {
    await pumpWideMini(tester, playback: radioMiniPlayback);
    final volume = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
    );
    final play = tester.getCenter(find.byTooltip('Pause'));
    final stop = tester.getCenter(find.byTooltip('Stop Radio'));
    final eq = tester.getCenter(
      find.byKey(const ValueKey<String>('nowPlayingEqualizerButton')),
    );
    expect(play.dx, closeTo(volume.center.dx, 1));
    expect(stop.dx, closeTo(volume.right - 24, 1));
    expect(eq.dx, closeTo(volume.left + 24, 1));
    expect(volume.top, greaterThan(play.dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('1000x600 Mini Player ends the action row with the volume', (
    tester,
  ) async {
    await pumpWideMini(tester, size: const Size(1000, 600));
    final seek = tester.getRect(
      find.byKey(const ValueKey<String>('nowPlayingSeekSlider')),
    );
    final volume = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
    );
    expect(
      volume.center.dy,
      closeTo(tester.getCenter(find.byTooltip('Like')).dy, 4),
    );
    expect(volume.right, closeTo(seek.right, 1));
    expect(
      tester.getCenter(find.byTooltip('Pause')).dx,
      closeTo(seek.center.dx, 1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('720x405 Mini Player title stays clear of Pin and Return', (
    tester,
  ) async {
    await pumpWideMini(
      tester,
      settle: false,
      extra: <Override>[
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == _longMetadataSong.id ? _longMetadataSong : null,
          ),
        ),
      ],
    );
    final cluster = tester.getRect(
      find.byKey(const ValueKey<String>('miniPlayerFloatingWindowControls')),
    );
    final title = tester.getRect(find.text(_longMetadataSong.title).first);
    expect(title.overlaps(cluster), isFalse);
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale) in <(Size, double)>[
    (const Size(680, 360), 1.0),
    (const Size(1200, 720), 1.0),
    (const Size(720, 405), 1.3),
  ]) {
    testWidgets('Mini Player wide layout fits at ${size.width.toInt()}x'
        '${size.height.toInt()} text x$scale', (tester) async {
      await pumpWideMini(
        tester,
        size: size,
        textScale: scale,
        settle: scale == 1,
      );
      final seek = tester.getRect(
        find.byKey(const ValueKey<String>('nowPlayingSeekSlider')),
      );
      expect(
        tester.getCenter(find.byTooltip('Pause')).dx,
        closeTo(seek.center.dx, 1),
      );
      final volume = find.byKey(
        const ValueKey<String>('desktopMiniPlayerVolumeSlider'),
      );
      expect(volume, findsOneWidget);
      // One secondary row, with room to spare, at every size and text scale.
      expect(
        tester.getCenter(volume).dy,
        closeTo(tester.getCenter(find.byTooltip('Like')).dy, 4),
      );
      expect(tester.getRect(volume).right, closeTo(seek.right, 1));
      expect(tester.getSize(volume).width, greaterThanOrEqualTo(120));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('undersized Mini Player blocks the active layout safely', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(392, 184);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerUndersized')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerTightPlayback')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pump(
      DesktopWindowController.resizeSettleInterval +
          const Duration(milliseconds: 1),
    );
  });

  testWidgets('Desktop resize gate blocks an invalid 799x599 workspace', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(799, 599);
    await tester.binding.setSurfaceSize(const Size(799, 599));
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      return tester.binding.setSurfaceSize(null);
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pump();
    await tester.pump(
      DesktopWindowController.resizeSettleInterval +
          const Duration(milliseconds: 1),
    );
    await tester.pump();

    expect(find.text('Switch to Mini Player'), findsOneWidget);
    expect(find.text('Restore Desktop Size'), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey<String>('desktopWindowTransitionGate')),
      matchesGoldenFile('goldens/desktop_resize_gate_799x599.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('short 799x444 Desktop resize gate keeps both actions visible', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(799, 444);
    await tester.binding.setSurfaceSize(const Size(799, 444));
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      return tester.binding.setSurfaceSize(null);
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pump();
    await tester.pump(
      DesktopWindowController.resizeSettleInterval +
          const Duration(milliseconds: 1),
    );
    await tester.pump();

    final switchAction = find.widgetWithText(
      FilledButton,
      'Switch to Mini Player',
    );
    final restoreAction = find.widgetWithText(
      OutlinedButton,
      'Restore Desktop Size',
    );
    expect(switchAction, findsOneWidget);
    expect(restoreAction, findsOneWidget);
    expect(tester.getRect(switchAction).top, greaterThanOrEqualTo(0));
    expect(
      tester.getRect(restoreAction).bottom,
      lessThanOrEqualTo(tester.view.physicalSize.height),
    );
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('desktopWindowTransitionGate')),
      matchesGoldenFile('goldens/desktop_resize_gate_short_799x444.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('expanded Mini Player prompts before returning to Desktop View', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      return tester.binding.setSurfaceSize(null);
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(desktopRuntime: true),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pump();
    await tester.pump(
      DesktopWindowController.resizeSettleInterval +
          const Duration(milliseconds: 1),
    );
    await tester.pump();

    expect(find.text('Return to Desktop View'), findsWidgets);
    expect(find.text('Keep Mini Player'), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey<String>('desktopWindowTransitionGate')),
      matchesGoldenFile('goldens/mini_player_resize_gate_800x600.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('phone landscape falls back to bottom nav when height is tight', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 420);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsNothing);
    final libraryRailTile = find.byKey(
      const ValueKey<String>('compactRailNavTile-1'),
    );
    expect(libraryRailTile, findsOneWidget);
    final librarySemantics = tester.widget<Semantics>(libraryRailTile);
    expect(librarySemantics.properties.label, 'Library');
    expect(librarySemantics.properties.onTap, isNotNull);
    expect(find.byTooltip('Library'), findsOneWidget);

    await expectLater(
      find.byType(Overlay).first,
      matchesGoldenFile('goldens/compact_rail_before_tooltip.png'),
    );

    final tooltipState = tester.state<TooltipState>(
      find.ancestor(of: libraryRailTile, matching: find.byType(Tooltip)),
    );
    expect(tooltipState.ensureTooltipVisible(), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    await expectLater(
      find.byType(Overlay).first,
      matchesGoldenFile('goldens/compact_rail_with_tooltip.png'),
    );

    // Advancing the clock also exposes the test environment's retrying
    // artist-info provider. Flush its initial retry before test teardown.
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets(
    'phone landscape rail uses compact nav without library sub-buttons',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 560);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(),
          showLikedPageProvider.overrideWithValue(true),
          showArtistsPageProvider.overrideWithValue(true),
          showPlaylistsPageProvider.overrideWithValue(true),
          showRadioPageProvider.overrideWithValue(true),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsNothing);

      await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('railLibrarySection-liked')),
        findsNothing,
      );
      expect(find.text('Library - Albums'), findsNothing);
      expect(find.byType(TabBar), findsOneWidget);
    },
  );

  group('player surfaces scroll a long title a few times, then rest', () {
    const suffix = ' (Edit)';
    final title = find.byWidgetPredicate(
      (w) => w is MarqueeText && w.text == _versionedSong.title,
    );
    final scrolling = find.descendant(
      of: title,
      matching: find.byType(Transform),
    );

    Future<ProviderContainer> pumpShell(
      WidgetTester tester,
      Size size, {
      bool desktop = false,
      bool miniPlayer = false,
      bool reduceMotion = false,
      ValueNotifier<PlaybackSnapshot>? playing,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final windowController = DesktopWindowController.fallback(
        desktopRuntime: desktop,
      );
      if (miniPlayer) await windowController.setMiniPlayerMode(true);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            desktopRuntime: desktop,
            playing: playing,
          ),
          if (desktop)
            desktopWindowControllerProvider.overrideWith(
              (ref) => windowController,
            ),
          songByIdProvider.overrideWith(
            (ref, songId) => Stream.value(switch (songId) {
              'song-1' => _versionedSong,
              'song-2' => _versionedSong.copyWith(
                id: 'song-2',
                title: 'Another Track Title That Is Far Too Long To Fit (Live)',
              ),
              _ => null,
            }),
          ),
        ],
      );
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(tester.view)
              .copyWith(disableAnimations: reduceMotion),
          child: UncontrolledProviderScope(
            container: container,
            child: testNavisApp,
          ),
        ),
      );
      // Short pumps: the title must be seen before its first pass ends.
      for (var i = 0; i < 12 && title.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      return container;
    }

    Future<void> expectScrollsThenRests(WidgetTester tester) async {
      expect(title, findsOneWidget);
      expect(find.text(suffix), findsOneWidget);
      expect(scrolling, findsNothing);
      await tester.pump(kMarqueeStartPause + const Duration(milliseconds: 500));
      expect(scrolling, findsOneWidget);
      await tester.pumpAndSettle();
      expect(scrolling, findsNothing);
      expect(find.text(suffix), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    testWidgets('phone mini player', (tester) async {
      await pumpShell(tester, const Size(390, 844));
      await expectScrollsThenRests(tester);
      await tester.pump(const Duration(milliseconds: 201));
    });

    testWidgets('phone mini player is still with reduced motion', (
      tester,
    ) async {
      await pumpShell(tester, const Size(390, 844), reduceMotion: true);
      await tester.pump(kMarqueeStartPause + const Duration(seconds: 1));
      expect(title, findsOneWidget);
      expect(scrolling, findsNothing);
      expect(find.text(suffix), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 201));
    });

    testWidgets('a track change mid-scroll restarts the new title', (
      tester,
    ) async {
      final playing = ValueNotifier<PlaybackSnapshot>(_activePlayback);
      await pumpShell(tester, const Size(390, 844), playing: playing);
      await tester.pump(kMarqueeStartPause + const Duration(milliseconds: 500));
      expect(scrolling, findsOneWidget);

      playing.value = _activePlayback.copyWith(
        currentSongId: 'song-2',
        currentIndex: 1,
      );
      final next = find.byWidgetPredicate(
        (w) => w is MarqueeText && w.text.startsWith('Another Track'),
      );
      for (var i = 0; i < 12 && next.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(next, findsOneWidget);
      expect(
        find.descendant(of: next, matching: find.byType(Transform)),
        findsNothing,
      );
      expect(find.text(' (Live)'), findsOneWidget);
      await tester.pump(kMarqueeStartPause + const Duration(milliseconds: 500));
      expect(
        find.descendant(of: next, matching: find.byType(Transform)),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 201));
    });

    testWidgets('desktop player bar loops under the pointer only', (
      tester,
    ) async {
      await pumpShell(tester, const Size(1000, 600), desktop: true);
      await expectScrollsThenRests(tester);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(title));
      await tester.pump(const Duration(milliseconds: 50));
      // Far past two passes: it is still moving.
      await tester.pump(const Duration(seconds: 40));
      expect(tester.binding.hasScheduledFrame, isTrue);

      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(scrolling, findsNothing);
      expect(find.text(suffix), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 201));
    });

    testWidgets('desktop Mini Player title and its key', (tester) async {
      await pumpShell(
        tester,
        const Size(560, 360),
        desktop: true,
        miniPlayer: true,
      );
      expect(
        find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
        findsOneWidget,
      );
      expect(
        tester.widget<MarqueeText>(
          find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
        ),
        isA<MarqueeText>().having((m) => m.passes, 'passes', 2),
      );
      await expectScrollsThenRests(tester);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(title));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(seconds: 40));
      expect(tester.binding.hasScheduledFrame, isTrue);
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 201));
    });
  });

  testWidgets('phone MiniPlayerStrip rendering is pinned', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/phone_mini_player_strip_390x844.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  // Pumps the phone shell and records every render object laid out while
  // [body] runs; the page and the nav bar must never be among them.
  Future<void> withLayoutProbe(
    WidgetTester tester,
    Future<void> Function(
      ProviderContainer container,
      List<String> layouts,
      void Function() expectChromeUntouched,
    )
    body, {
    AppSettingsModel? settings,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(),
        if (settings != null)
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final pageId = describeIdentity(
      tester.renderObject(find.byType(HomeScreen)),
    );
    final navBarId = describeIdentity(
      tester.renderObject(find.byType(NavigationBar)),
    );
    final navBarHeight = tester.getSize(find.byType(NavigationBar)).height;
    final bodyHeight = tester.getSize(find.byType(HomeScreen)).height;

    final layouts = <String>[];
    final originalDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null && message.contains('Laying out')) {
        layouts.add(message);
      }
    };
    debugPrintLayouts = true;

    void expectChromeUntouched() {
      // The nav bar keeps its layout size; it only moves and fades.
      expect(tester.getSize(find.byType(NavigationBar)).height, navBarHeight);
      expect(tester.getSize(find.byType(HomeScreen)).height, bodyHeight);
      for (final id in [pageId, navBarId]) {
        expect(
          layouts.where((line) => line.contains(id)),
          isEmpty,
          reason: '$id re-laid out while the sheet moved',
        );
      }
    }

    try {
      await body(container, layouts, expectChromeUntouched);
    } finally {
      debugPrintLayouts = false;
      debugPrint = originalDebugPrint;
    }
  }

  testWidgets(
    'animating the player sheet never re-lays out the page behind it',
    (tester) => withLayoutProbe(tester, (
      container,
      layouts,
      expectChromeUntouched,
    ) async {
      Future<void> animate(VoidCallback trigger) async {
        layouts.clear();
        trigger();
        var frames = 0;
        do {
          await tester.pump(const Duration(milliseconds: 16));
          expectChromeUntouched();
        } while (tester.binding.hasScheduledFrame && ++frames < 40);
        expect(frames, greaterThan(3), reason: 'the sheet should animate');
        // The sheet itself is laid out every tick, so the probe is live.
        expect(layouts, isNotEmpty);
      }

      await animate(container.read(playerOverlayStackProvider.notifier).expand);
      await animate(
        container.read(playerOverlayStackProvider.notifier).collapse,
      );
    }),
  );

  testWidgets(
    'dragging the player sheet with a finger never re-lays out the page or '
    'the nav bar',
    (tester) => withLayoutProbe(tester, (
      container,
      layouts,
      expectChromeUntouched,
    ) async {
      bool nowPlayingOpen() => container
          .read(playerOverlayStackProvider)
          .contains(PlayerOverlayRoute.nowPlaying);
      // The mini player sits right above the nav bar.
      final miniPlayer = Offset(
        195,
        tester.getTopLeft(find.byType(NavigationBar)).dy - 32,
      );

      Future<void> drag(Offset from, double dy, {required bool opens}) async {
        layouts.clear();
        final gesture = await tester.startGesture(from);
        for (var i = 0; i < 20; i++) {
          await gesture.moveBy(Offset(0, dy / 20));
          await tester.pump(const Duration(milliseconds: 16));
          expectChromeUntouched();
        }
        // Mid-drag the sheet is following the finger and is laid out.
        expect(layouts, isNotEmpty);
        expect(nowPlayingOpen(), !opens, reason: 'not before release');
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 16));
        expect(nowPlayingOpen(), opens, reason: 'reported at release');
        await tester.pumpAndSettle();
        expectChromeUntouched();
      }

      await drag(miniPlayer, -500, opens: true);
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      await drag(const Offset(195, 300), 500, opens: false);
    }),
  );

  testWidgets('a Floating drag never re-lays out the page or the nav bar', (
    tester,
  ) {
    return withLayoutProbe(
      tester,
      (container, layouts, expectChromeUntouched) async {
        final card = tester.getCenter(
          find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics')),
        );
        layouts.clear();
        final gesture = await tester.startGesture(card);
        for (var i = 0; i < 20; i++) {
          await gesture.moveBy(const Offset(0, -25));
          await tester.pump(const Duration(milliseconds: 16));
          expectChromeUntouched();
        }
        expect(layouts, isNotEmpty);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          container.read(playerOverlayStackProvider),
          contains(PlayerOverlayRoute.nowPlaying),
        );
        expectChromeUntouched();
      },
      settings: const AppSettingsModel.defaults().copyWith(
        miniPlayerStyle: 'floating',
      ),
    );
  });

  testWidgets('expanded phone player covers the whole screen and the nav bar '
      'is hidden, unreachable and keeps its size', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    double navBarOpacity() => _navBarOpacity(tester);
    final navBarSize = tester.getSize(find.byType(NavigationBar));
    bool navBarInSemantics() => _navBarInSemantics(tester);
    expect(navBarOpacity(), 1);
    expect(navBarInSemantics(), isTrue);

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    expect(
      tester.getRect(find.byType(NowPlayingScreen)),
      const Rect.fromLTWH(0, 0, 390, 844),
    );
    expect(navBarOpacity(), 0);
    expect(
      navBarInSemantics(),
      isFalse,
      reason: 'not reachable by screen readers',
    );
    expect(tester.getSize(find.byType(NavigationBar)), navBarSize);
    expect(
      find.ancestor(
        of: find.byType(NavigationBar),
        matching: find.byWidgetPredicate(
          (widget) => widget is IgnorePointer && widget.ignoring,
        ),
      ),
      findsOneWidget,
    );

    container.read(playerOverlayStackProvider.notifier).collapse();
    await tester.pumpAndSettle();

    expect(navBarOpacity(), 1);
    expect(navBarInSemantics(), isTrue);
    expect(tester.getSize(find.byType(NavigationBar)), navBarSize);
    semantics.dispose();
  });

  for (final scale in [2.0, 3.1]) {
    testWidgets('phone mini player is usable at ${scale}x text', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // The portrait strip has no Previous/Next buttons (#559: swipes and
      // semantics actions instead); Play/Pause is the one button left.
      expect(find.byTooltip('Pause'), findsWidgets);
      // Only the mini player's own button is held to the iOS target size.
      final size = tester.getSize(find.byTooltip('Pause').first);
      expect(size.shortestSide, greaterThanOrEqualTo(44), reason: 'Pause');
      semantics.dispose();
    });
  }

  for (final compactWide in [false, true]) {
    testWidgets(
      'mini player title text scale ${compactWide ? "fits the compact-wide strip (capped at 1.5x)" : "is capped at 1.6x in the phone strip"}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = compactWide
            ? const Size(844, 390)
            : const Size(390, 844);
        tester.platformDispatcher.textScaleFactorTestValue = 3.1;
        addTearDown(() {
          tester.view.reset();
          tester.platformDispatcher.clearTextScaleFactorTestValue();
        });
        final container = _createContainerWithDatabase(
          overrides: _authenticatedShellOverrides(),
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();

        final title = find
            .descendant(
              of: find.byWidgetPredicate(
                (w) => w.runtimeType.toString() == '_MiniPlayerStrip',
              ),
              matching: find.byWidgetPredicate(
                (w) => w is Text && w.style?.fontWeight == FontWeight.w600,
              ),
            )
            .first;
        final scale = MediaQuery.textScalerOf(tester.element(title)).scale(10);
        if (compactWide) {
          expect(scale, lessThanOrEqualTo(15.01));
          // The login screen's own overflow at this text size is not under
          // test; check the strip's lines instead of the exception.
          tester.takeException();
          final strip = tester.getRect(
            find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == '_MiniPlayerStrip',
            ),
          );
          for (final text
              in find
                  .descendant(
                    of: find.byWidgetPredicate(
                      (w) => w.runtimeType.toString() == '_MiniPlayerStrip',
                    ),
                    matching: find.byType(Text),
                  )
                  .evaluate()
                  .map((e) => e.widget)) {
            expect(
              tester.getRect(find.byWidget(text)).bottom,
              lessThanOrEqualTo(strip.bottom + 0.5),
            );
          }
        } else {
          expect(scale, lessThanOrEqualTo(16.01));
        }
        await tester.pump(const Duration(milliseconds: 201));
      },
    );
  }

  group('every way of closing Now Playing brings the nav bar back', () {
    // Every scenario opens Now Playing from the mini player and ends with the
    // nav bar shown, hit-testable and in semantics. Frames run at 60 Hz: the
    // 100 ms steps of `pumpAndSettle` skip the tiny last steps of a spring
    // settle that a real device renders.
    void scenario(
      String name,
      Future<void> Function(WidgetTester tester, ProviderContainer container)
      body, {
      bool reduceMotion = false,
    }) {
      testWidgets(name, (tester) async {
        final semantics = tester.ensureSemantics();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        if (reduceMotion) {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
        }
        final container = _createContainerWithDatabase(
          overrides: _authenticatedShellOverrides(),
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        _expectNavBarShown(tester);

        await tester.tapAt(_miniPlayerPoint(tester));
        await _settleAtFrameRate(tester);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(_navBarOpacity(tester), 0);
        expect(_navBarInSemantics(tester), isFalse);

        await body(tester, container);
        semantics.dispose();
      });
    }

    scenario('Back', (tester, container) async {
      await tester.binding.handlePopRoute();
      await _settleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      _expectNavBarShown(tester);
    });

    scenario('system predictive back', (tester, container) async {
      // Android sends start, progress and commit over this channel; with no
      // route to pop under the shell, the binding turns the commit into a
      // normal back.
      Future<void> send(String method, [Object? arguments]) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/backgesture',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, arguments),
          ),
          (_) {},
        );
      }

      const event = <String, Object?>{
        'touchOffset': <double>[2, 400],
        'progress': 0.0,
        'swipeEdge': 0,
      };
      await send('startBackGesture', event);
      await send('updateBackGestureProgress', {...event, 'progress': 0.5});
      await send('commitBackGesture');
      await _settleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      _expectNavBarShown(tester);
    });

    scenario('slow swipe down', (tester, container) async {
      final gesture = await tester.startGesture(const Offset(195, 300));
      for (var i = 0; i < 20; i++) {
        await gesture.moveBy(const Offset(0, 25));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await gesture.up();
      await _settleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      _expectNavBarShown(tester);
    });

    scenario('fling down', (tester, container) async {
      await tester.flingFrom(
        const Offset(195, 300),
        const Offset(0, 500),
        2500,
      );
      await _settleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      _expectNavBarShown(tester);
    });

    scenario('programmatic collapse from elsewhere', (tester, container) async {
      container.read(playerOverlayStackProvider.notifier).collapse();
      await _settleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      _expectNavBarShown(tester);
    });

    scenario('reduced motion', reduceMotion: true, (tester, container) async {
      await tester.binding.handlePopRoute();
      await _settleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      _expectNavBarShown(tester);
    });

    scenario('re-opening right after a close, then closing again', (
      tester,
      container,
    ) async {
      final overlay = container.read(playerOverlayStackProvider.notifier);

      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 100));
      expect(container.read(playerSheetExpandedProvider), isFalse);
      overlay.expand();
      await _settleAtFrameRate(tester);
      expect(container.read(playerSheetExpandedProvider), isTrue);
      expect(_navBarOpacity(tester), 0, reason: 'covered again');
      expect(_navBarInSemantics(tester), isFalse);

      await tester.binding.handlePopRoute();
      await _settleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      _expectNavBarShown(tester);
    });

    scenario('the bar slides up from below over the tail of a collapse', (
      tester,
      container,
    ) async {
      final bar = find.byType(NavigationBar);
      const shownTop = 844.0 - 80;
      expect(tester.getTopLeft(bar).dy, shownTop + 80, reason: 'slid away');

      container.read(playerOverlayStackProvider.notifier).collapse();
      final midSlide = <double>[];
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final top = tester.getTopLeft(bar).dy;
        if (top < shownTop + 80 && top > shownTop) {
          midSlide.add(_navBarOpacity(tester));
        }
      }
      expect(midSlide, isNotEmpty, reason: 'it is not a cut');
      expect(
        midSlide.every((o) => o > 0 && o < 1),
        isTrue,
        reason: '$midSlide',
      );
      _expectNavBarShown(tester);
      expect(tester.getTopLeft(bar).dy, shownTop);
    });
  });

  testWidgets('mid-drag the player panel covers the nav bar: taps there reach '
      'the panel and the bar fades away', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    double navBarOpacity() => _navBarOpacity(tester);
    final navBar = tester.renderObject(find.byType(NavigationBar));
    final navBarCenter = tester.getCenter(find.byType(NavigationBar));
    final miniPlayer = Offset(195, navBarCenter.dy - 80 / 2 - 32);

    final gesture = await tester.startGesture(miniPlayer);
    var previous = 1.0;
    for (final dy in [-40.0, -40.0, -40.0]) {
      await gesture.moveBy(Offset(0, dy));
      await tester.pump(const Duration(milliseconds: 16));
      final targets = tester
          .hitTestOnBinding(navBarCenter)
          .path
          .map((entry) => entry.target);
      expect(targets, isNot(contains(navBar)), reason: 'bar must not be hit');
      expect(
        targets,
        contains(tester.renderObject(find.byType(NowPlayingScreen))),
        reason: 'the panel takes the tap',
      );

      // The bar slides down and fades with the first 15% of the drag, and is
      // gone once the panel has covered it for good.
      expect(navBarOpacity(), lessThan(previous));
      previous = navBarOpacity();
    }
    expect(navBarOpacity(), 0);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('expanded Now Playing keeps its controls above the bottom system '
      'inset now that the nav bar no longer sits under it', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    const inset = 34.0;
    tester.view
      ..padding = const FakeViewPadding(bottom: inset)
      ..viewPadding = const FakeViewPadding(bottom: inset);
    addTearDown(() {
      tester.view
        ..resetPhysicalSize()
        ..resetDevicePixelRatio()
        ..resetPadding()
        ..resetViewPadding();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    expect(
      tester.getRect(find.byType(NowPlayingScreen)),
      const Rect.fromLTWH(0, 0, 390, 844),
    );
    final buttons = find.descendant(
      of: find.byType(NowPlayingScreen),
      matching: find.byType(IconButton),
    );
    expect(buttons, findsWidgets);
    for (final rect in buttons.evaluate().map(
      (e) => tester.getRect(find.byWidget(e.widget)),
    )) {
      expect(rect.bottom, lessThanOrEqualTo(844 - inset));
    }
  });

  testWidgets('expanded player uses bottom-sheet mode on phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(599, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isTrue);
    expect(find.byType(ExpandablePlayerSheet), findsOneWidget);
  });

  testWidgets('phone Now Playing follows a settled seek the shell ignores', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(599, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(),
        playerStateProvider.overrideWith(
          (ref) => ref.watch(_mutablePlaybackProvider),
        ),
        playbackPositionProvider.overrideWith(
          (ref) => Stream<Duration>.value(const Duration(seconds: 61)),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    final playback = container.read(_mutablePlaybackProvider.notifier);
    playback.snapshot = _activePlayback.copyWith(
      pendingSeekPosition: const Duration(seconds: 60),
    );
    await tester.pump();
    expect(find.text('1:00'), findsOneWidget);

    // Settling the seek changes no field the shell rebuilds for.
    playback.snapshot = _activePlayback.copyWith(
      position: const Duration(seconds: 60),
    );
    await tester.pump();
    expect(find.text('1:00'), findsNothing);
    expect(find.text('1:01'), findsOneWidget);
  });

  testWidgets('expanded player uses embedded now-playing mode on rail', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isTrue);
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(find.byType(ExpandablePlayerSheet), findsNothing);
  });

  testWidgets('expanded player keeps sheet mode on medium tablet', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isTrue);
    expect(find.byType(ExpandablePlayerSheet), findsOneWidget);
  });

  testWidgets(
    'keeps deep settings route stable while resizing across layouts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(599, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final router = container.read(appRouterProvider);
      router.go('/settings/cache');
      await tester.pumpAndSettle();
      expect(find.text('Storage & Cache'), findsWidgets);

      const transitions = <Size>[
        Size(700, 1000),
        Size(1024, 1000),
        Size(1280, 1000),
        Size(1700, 1000),
        Size(599, 1000),
      ];

      for (final size in transitions) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();

        expect(find.text('Storage & Cache'), findsWidgets);
      }
    },
  );

  testWidgets('preserves active search branch through display transitions', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(599, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.search).first);
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);

    tester.view.physicalSize = const Size(700, 1000);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(SearchScreen), findsOneWidget);

    tester.view.physicalSize = const Size(1024, 1000);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(SearchScreen), findsOneWidget);

    tester.view.physicalSize = const Size(1280, 1000);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(SearchScreen), findsOneWidget);

    tester.view.physicalSize = const Size(599, 1000);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(SearchScreen), findsOneWidget);
  });

  for (final radio in <bool>[true, false]) {
    testWidgets(
      'speed hotkeys ${radio ? 'do nothing during radio' : 'still change speed for songs'}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1000, 1000);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final recorder = _RecordingAdjustments();
        final container = _createContainerWithDatabase(
          overrides: <Override>[
            ..._authenticatedShellOverrides(desktopRuntime: true),
            playbackAdjustmentsProvider.overrideWith(() => recorder),
            playbackAdjustmentCapabilitiesProvider.overrideWithValue(
              PlaybackAdjustmentCapabilities.android,
            ),
            playerStateProvider.overrideWith(
              (ref) => ref.watch(_mutablePlaybackProvider),
            ),
          ],
        );
        if (radio) {
          container
              .read(_mutablePlaybackProvider.notifier)
              .snapshot = _activePlayback.copyWith(
            radioStation: const RadioStationMetadata(
              stationId: 'radio-1',
              stationName: 'Test Radio',
              streamUrl: 'https://example.com/radio',
            ),
          );
        }
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        await container.read(playbackAdjustmentsProvider.future);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.period);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump(const Duration(milliseconds: 100));

        expect(recorder.calls.length, radio ? 0 : 1);
        expect(
          find.textContaining('Playback speed'),
          radio ? findsNothing : findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 2));
      },
    );
  }

  testWidgets('desktop shortcuts stay active on compact desktop widths', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(container.read(queueOverlayVisibleProvider), isFalse);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(container.read(queueOverlayVisibleProvider), isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(container.read(queueOverlayVisibleProvider), isFalse);
  });

  testWidgets(
    'touch rail library button and page picker navigate consistently',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1024, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(),
          showLikedPageProvider.overrideWithValue(true),
          showArtistsPageProvider.overrideWithValue(true),
          showPlaylistsPageProvider.overrideWithValue(true),
          showRadioPageProvider.overrideWithValue(true),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final libraryMain = find.byKey(const ValueKey('railNavTile-1'));
      expect(libraryMain, findsOneWidget);

      await tester.tap(libraryMain);
      await tester.pumpAndSettle();

      // Touch layouts have no rail sub-links: the page owns its title picker.
      expect(find.byType(TabBar), findsNothing);
      expect(container.read(librarySectionProvider), LibrarySection.albums);

      await tester.tap(
        find.byKey(const ValueKey<String>('libraryPagePickerButton')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('libraryPagePickerRow-liked')),
      );
      await tester.pumpAndSettle();

      expect(container.read(librarySectionProvider), LibrarySection.liked);

      // Re-selecting Library keeps the section it was showing.
      await tester.tap(libraryMain);
      await tester.pumpAndSettle();
      expect(container.read(librarySectionProvider), LibrarySection.liked);
      final router = container.read(appRouterProvider);
      expect(router.state.uri.toString(), AppRoutes.librarySection('liked'));

      // So does returning from another tab.
      await tester.tap(find.byKey(const ValueKey('railNavTile-0')));
      await tester.pumpAndSettle();
      await tester.tap(libraryMain);
      await tester.pumpAndSettle();
      expect(container.read(librarySectionProvider), LibrarySection.liked);

      // A Library location names its section.
      router.go(AppRoutes.librarySection('albums'));
      await tester.pumpAndSettle();
      expect(container.read(librarySectionProvider), LibrarySection.albums);
    },
  );

  group('touch Library page picker route sync (L1a)', () {
    final button = find.byKey(
      const ValueKey<String>('libraryPagePickerButton'),
    );
    final pill = find.byKey(const ValueKey<String>('libraryPageDashActive'));

    Future<ProviderContainer> pump(WidgetTester tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(),
          showLikedPageProvider.overrideWithValue(true),
          showArtistsPageProvider.overrideWithValue(true),
          showGenresPageProvider.overrideWithValue(true),
          showPlaylistsPageProvider.overrideWithValue(true),
          showRadioPageProvider.overrideWithValue(true),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    String title(WidgetTester tester) => tester
        .widget<Text>(find.descendant(of: button, matching: find.byType(Text)))
        .data!;

    int pillIndex(WidgetTester tester) {
      final x = tester.getCenter(pill).dx;
      var best = 0;
      var distance = double.infinity;
      for (var i = 0; i < 6; i++) {
        final d =
            (tester
                        .getCenter(
                          find.byKey(ValueKey<String>('libraryPageDash-$i')),
                        )
                        .dx -
                    x)
                .abs();
        if (d < distance) {
          best = i;
          distance = d;
        }
      }
      return best;
    }

    int pagerIndex(WidgetTester tester) =>
        tester.widget<TabBarView>(find.byType(TabBarView)).controller!.index;

    String location(ProviderContainer container) =>
        container.read(appRouterProvider).state.uri.toString();

    testWidgets('a deep link to genres shows title, pill and pager on it', (
      tester,
    ) async {
      final container = await pump(tester);
      container.read(appRouterProvider).go(AppRoutes.librarySection('genres'));
      await tester.pumpAndSettle();

      expect(find.byType(TabBar), findsNothing);
      expect(title(tester), 'Genres');
      expect(pillIndex(tester), 3);
      expect(pagerIndex(tester), 3);
      expect(container.read(librarySectionProvider), LibrarySection.genres);
    });

    testWidgets('picking a page writes it to the location', (tester) async {
      final container = await pump(tester);
      container.read(appRouterProvider).go(AppRoutes.library);
      await tester.pumpAndSettle();

      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('libraryPagePickerRow-radio')),
      );
      await tester.pumpAndSettle();

      expect(location(container), AppRoutes.librarySection('radio'));
      expect(title(tester), 'Radio');
      expect(pillIndex(tester), 5);
      expect(pagerIndex(tester), 5);
    });

    testWidgets('swiping the pager updates the location and the header', (
      tester,
    ) async {
      final container = await pump(tester);
      container.read(appRouterProvider).go(AppRoutes.library);
      await tester.pumpAndSettle();

      await tester.fling(find.byType(TabBarView), const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();

      expect(location(container), AppRoutes.librarySection('liked'));
      expect(container.read(librarySectionProvider), LibrarySection.liked);
      expect(title(tester), 'Liked');
      expect(pillIndex(tester), 1);
    });
  });

  testWidgets(
    'desktop-wide sidebar keeps library subsection navigation visible',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          showLikedPageProvider.overrideWithValue(true),
          showArtistsPageProvider.overrideWithValue(true),
          showPlaylistsPageProvider.overrideWithValue(true),
          showRadioPageProvider.overrideWithValue(true),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('railLibrarySection-liked')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the sidebar highlights a Library section only on the Library page',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          showRadioPageProvider.overrideWithValue(true),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      FontWeight? albumsWeight() => tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('railLibrarySection-albums')),
              matching: find.byType(Text),
            ),
          )
          .style
          ?.fontWeight;

      await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
      await tester.pumpAndSettle();
      expect(albumsWeight(), FontWeight.w700);

      final router = container.read(appRouterProvider);
      router.go(AppRoutes.album('missing-album'));
      // The album page keeps a loading animation running.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(albumsWeight(), FontWeight.w500);

      router.go(AppRoutes.library);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(albumsWeight(), FontWeight.w700);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tight vertical rail falls back to tabbed library navigation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 600);
    // The player left the rail, so the Library sections now fit inline even at
    // the old 1024x640 (the rail gained the player's 170 px); only large text
    // makes the rail this tight. Playback stays active: the strip grows with
    // the text instead of overflowing.
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(),
        showLikedPageProvider.overrideWithValue(true),
        showArtistsPageProvider.overrideWithValue(true),
        showPlaylistsPageProvider.overrideWithValue(true),
        showRadioPageProvider.overrideWithValue(true),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('railLibrarySection-liked')),
      findsNothing,
    );
    expect(find.text('Library - Albums'), findsNothing);
    expect(find.byType(TabBar), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('libraryPagePickerButton')),
        matching: find.text('Albums'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('expanded player takes back priority over branch detail routes', (
    tester,
  ) async {
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final router = container.read(appRouterProvider);
    router.go('/settings/cache');
    await tester.pumpAndSettle();

    expect(find.text('Storage & Cache'), findsWidgets);

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isFalse);
    expect(find.text('Storage & Cache'), findsWidgets);
  });

  testWidgets('system back dismisses queue before collapsing now playing', (
    tester,
  ) async {
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    container.read(playerOverlayStackProvider.notifier).showQueue();
    await tester.pumpAndSettle();

    expect(find.text('Queue'), findsOneWidget);
    expect(container.read(playerSheetExpandedProvider), isTrue);
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Queue'), findsNothing);
    expect(container.read(playerSheetExpandedProvider), isTrue);
    expect(container.read(queueOverlayVisibleProvider), isFalse);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isFalse);
  });

  testWidgets('system back at Home announces the localized exit prompt', (
    tester,
  ) async {
    NavService.clearExitPrompt();
    addTearDown(NavService.clearExitPrompt);
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pump();

    expect(find.text('Press back again to exit'), findsOneWidget);
  });

  testWidgets('reduced motion opens and dismisses the queue without travel', (
    tester,
  ) async {
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: UncontrolledProviderScope(
          container: container,
          child: testNavisApp,
        ),
      ),
    );
    await tester.pumpAndSettle();

    container.read(playerOverlayStackProvider.notifier).showQueue();
    await tester.pump();

    final queueTranslation = find.byKey(
      const ValueKey<String>('queueOverlayTranslation'),
    );
    expect(queueTranslation, findsOneWidget);
    expect(
      tester.widget<FractionalTranslation>(queueTranslation).translation,
      Offset.zero,
    );

    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.byType(QueueSheet), findsNothing);
    expect(container.read(queueOverlayVisibleProvider), isFalse);
  });

  // F2 (owner, 2026-11-11): dismissing the queue over Now Playing, the dim
  // "remembers it has to go, then goes". Records sheet travel and scrim alpha
  // per 16 ms frame during an animated dismiss (close button).
  // Over a song the queue is Now Playing's sheet (QP1 P2b-2), so the overlay
  // is the collapsed queue-only form; a radio has no sheet, so the overlay
  // opens over the expanded player (dismiss button + scrim).
  for (final radioPlayer in <bool>[false, true]) {
    testWidgets('F2: queue scrim fades with the sheet during dismiss'
        '${radioPlayer ? ' (expanded radio)' : ''}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 860);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(
          playback: radioPlayer ? _radioPlayback : _activePlayback,
        ),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      if (radioPlayer) {
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        container.read(playerOverlayStackProvider.notifier).showQueue();
      } else {
        container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      }
      await tester.pumpAndSettle();

      final translation = find.byKey(
        const ValueKey<String>('queueOverlayTranslation'),
      );
      final overlayStack = find
          .ancestor(of: translation, matching: find.byType(Stack))
          .first;
      final scrim = find
          .descendant(of: overlayStack, matching: find.byType(ColoredBox))
          .first;
      double scrimAlpha() => tester.widget<ColoredBox>(scrim).color.a;
      double travel() =>
          tester.widget<FractionalTranslation>(translation).translation.dy;
      final openAlpha = scrimAlpha();
      expect(travel(), 0);

      await tester.tap(
        find.descendant(
          of: find.byType(QueueSheet),
          matching: find.byIcon(Icons.close),
        ),
      );
      var worstLag = 0.0;
      var worstStep = 0.0;
      var previous = 1.0;
      for (var ms = 0; ms <= 320; ms += 16) {
        await tester.pump(
          ms == 0 ? Duration.zero : const Duration(milliseconds: 16),
        );
        if (translation.evaluate().isEmpty) {
          break;
        }
        final t = travel();
        final f = scrimAlpha() / openAlpha;
        // Scrim fraction left vs. sheet fraction still on screen.
        worstLag = math.max(worstLag, f - (1 - t));
        worstStep = math.max(worstStep, previous - f);
        previous = f;
      }
      expect(
        worstLag,
        lessThan(0.15),
        reason: 'the scrim stays dark while the sheet has already left',
      );
      expect(
        worstStep,
        lessThan(0.2),
        reason: 'the scrim drops in a few large late steps',
      );
    });
  }

  testWidgets('F2: a swipe-down release continues the sheet without a stall', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 860);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    // QP1 P2b-2: with Now Playing open the queue is its sheet; the overlay
    // is the collapsed queue-only form.
    container.read(playerOverlayStackProvider.notifier).showQueueOnly();
    await tester.pumpAndSettle();

    final translation = find.byKey(
      const ValueKey<String>('queueOverlayTranslation'),
    );
    double travel() =>
        tester.widget<FractionalTranslation>(translation).translation.dy;

    final start = tester.getCenter(
      find.descendant(
        of: find.byType(QueueSheet),
        matching: find.text('Queue'),
      ),
    );
    final gesture = await tester.startGesture(start);
    // Finger moves 24 px per 16 ms frame (1.5 px/ms), 10 frames = 240 px.
    var y = start.dy;
    final dragTravel = <double>[];
    for (var i = 1; i <= 10; i++) {
      y += 24;
      await gesture.moveTo(
        Offset(start.dx, y),
        timeStamp: Duration(milliseconds: 16 * i),
      );
      await tester.pump(const Duration(milliseconds: 16));
      dragTravel.add(travel());
    }
    await gesture.up(timeStamp: const Duration(milliseconds: 176));
    final afterTravel = <double>[];
    for (var ms = 16; ms <= 320; ms += 16) {
      await tester.pump(const Duration(milliseconds: 16));
      if (translation.evaluate().isEmpty) {
        break;
      }
      afterTravel.add(travel());
    }
    final dragSpeed = dragTravel.last - dragTravel[dragTravel.length - 2];
    // Frame 1 after release is the ticker's zero-elapsed start; use 2-4.
    final releaseSpeed = (afterTravel[3] - afterTravel[0]) / 3;
    expect(
      releaseSpeed,
      greaterThan(dragSpeed * 0.5),
      reason: 'the sheet nearly stops after release before accelerating away',
    );
  });

  // F2 edge cases: a slow short drag settles open; an upward flick re-opens.
  for (final flick in <({String name, double dy, int stepMs, bool open})>[
    (name: 'slow short drag settles open', dy: 6, stepMs: 64, open: true),
    (
      name: 'upward flick after a pull re-opens',
      dy: -24,
      stepMs: 16,
      open: true,
    ),
  ]) {
    testWidgets('F2: queue ${flick.name}', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 860);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      // QP1 P2b-2: with Now Playing open the queue is its sheet; the overlay
      // is the collapsed queue-only form.
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await tester.pumpAndSettle();

      final translation = find.byKey(
        const ValueKey<String>('queueOverlayTranslation'),
      );
      final start = tester.getCenter(
        find.descendant(
          of: find.byType(QueueSheet),
          matching: find.text('Queue'),
        ),
      );
      final gesture = await tester.startGesture(start);
      var y = start.dy;
      var ms = 0;
      // Pull down 150 px first (value ~0.82, above the 0.7 dismiss line) when
      // flicking up afterwards; the slow case just drags a few small steps.
      if (flick.dy < 0) {
        for (var i = 0; i < 6; i++) {
          y += 25;
          ms += 16;
          await gesture.moveTo(
            Offset(start.dx, y),
            timeStamp: Duration(milliseconds: ms),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        // Drop the pull below 0.7 so only the upward flick can save it.
        for (var i = 0; i < 12; i++) {
          y += 25;
          ms += 16;
          await gesture.moveTo(
            Offset(start.dx, y),
            timeStamp: Duration(milliseconds: ms),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
      }
      for (var i = 0; i < 4; i++) {
        y += flick.dy;
        ms += flick.stepMs;
        await gesture.moveTo(
          Offset(start.dx, y),
          timeStamp: Duration(milliseconds: ms),
        );
        await tester.pump(Duration(milliseconds: flick.stepMs));
      }
      await gesture.up(timeStamp: Duration(milliseconds: ms));
      await tester.pumpAndSettle();

      expect(translation, findsOneWidget);
      expect(
        tester.widget<FractionalTranslation>(translation).translation.dy,
        0,
      );
      expect(container.read(queueOverlayVisibleProvider), isTrue);
    });
  }

  testWidgets(
    'final queue item teardown keeps exit visual and releases back immediately',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(599, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(),
          playerStateProvider.overrideWith(
            (ref) => ref.watch(_mutablePlaybackProvider),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final router = container.read(appRouterProvider);
      router.go('/settings/cache');
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();

      container.read(_mutablePlaybackProvider.notifier).snapshot =
          const PlaybackSnapshot.idle();
      await tester.pump();

      expect(container.read(playerOverlayStackProvider), isEmpty);
      expect(find.byType(ExpandablePlayerSheet), findsOneWidget);
      expect(
        tester
            .widget<IgnorePointer>(
              find.byKey(const ValueKey<String>('playerExitIgnorePointer')),
            )
            .ignoring,
        isTrue,
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // The Settings list also has a "Storage & Cache" entry.
      expect(find.byType(CacheSettingsScreen), findsNothing);
      expect(find.byType(ExpandablePlayerSheet), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'idle playback clears queue and now-playing overlays before immediate back',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(599, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(),
          playerStateProvider.overrideWith(
            (ref) => ref.watch(_mutablePlaybackProvider),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final router = container.read(appRouterProvider);
      router.go('/settings/cache');
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();

      expect(
        container.read(playerOverlayStackProvider),
        const <PlayerOverlayRoute>[
          PlayerOverlayRoute.nowPlaying,
          PlayerOverlayRoute.queue,
        ],
      );

      container.read(_mutablePlaybackProvider.notifier).snapshot =
          const PlaybackSnapshot.idle();
      await tester.pump();

      expect(container.read(playerOverlayStackProvider), isEmpty);
      expect(find.text('Queue'), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // The Settings list also has a "Storage & Cache" entry.
      expect(find.byType(CacheSettingsScreen), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('radio teardown uses the same retained non-interactive exit', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(599, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: <Override>[
        ..._authenticatedShellOverrides(),
        playerStateProvider.overrideWith(
          (ref) => ref.watch(_mutablePlaybackProvider),
        ),
      ],
    );
    container
        .read(_mutablePlaybackProvider.notifier)
        .snapshot = const PlaybackSnapshot(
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
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    container.read(_mutablePlaybackProvider.notifier).snapshot =
        const PlaybackSnapshot.idle();
    await tester.pump();

    expect(container.read(playerOverlayStackProvider), isEmpty);
    expect(find.byType(ExpandablePlayerSheet), findsOneWidget);
    expect(
      tester
          .widget<IgnorePointer>(
            find.byKey(const ValueKey<String>('playerExitIgnorePointer')),
          )
          .ignoring,
      isTrue,
    );

    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(ExpandablePlayerSheet), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(ExpandablePlayerSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop stage (was lyrics overlay) is Now Playing and closes on navigation and '
      'Escape', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    // N5a: the overlay is replaced by the stage (`desktopStage` key).
    final lyricsOverlay = find.byKey(const ValueKey<String>('desktopStage'));

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();
    expect(lyricsOverlay, findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(lyricsOverlay, findsNothing);
    expect(container.read(playerSheetExpandedProvider), isFalse);

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();
    expect(lyricsOverlay, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(lyricsOverlay, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('re-selecting Settings scrolls its list back to the top', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 560);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    Finder destination(ShellBranch branch) => find
        .descendant(
          of: find.byType(NavigationBar),
          matching: find.byType(NavigationDestination),
        )
        .at(branch.index);

    await tester.tap(destination(ShellBranch.settings));
    await tester.pumpAndSettle();
    final list = find.descendant(
      of: find.byType(SettingsScreen),
      matching: find.byType(Scrollable),
    );
    await tester.drag(list.first, const Offset(0, -300));
    await tester.pumpAndSettle();
    final position = tester.state<ScrollableState>(list.first).position;
    expect(position.pixels, greaterThan(0));

    await tester.tap(destination(ShellBranch.settings));
    await tester.pumpAndSettle();
    expect(position.pixels, 0);
  });

  testWidgets('re-selecting Search scrolls its list back to the top', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 560);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );
    final database = container.read(navisDatabaseProvider);
    final base = DateTime(2026);
    await tester.runAsync(() async {
      for (var i = 0; i < 20; i++) {
        await database
            .into(database.recentSearchesTable)
            .insert(
              RecentSearchesTableCompanion.insert(
                query: 'query $i',
                // Distinct even at drift's one-second DateTime resolution.
                searchedAt: base.add(Duration(minutes: i)),
              ),
            );
      }
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    Finder destination(ShellBranch branch) => find
        .descendant(
          of: find.byType(NavigationBar),
          matching: find.byType(NavigationDestination),
        )
        .at(branch.index);

    await tester.tap(destination(ShellBranch.search));
    await tester.pumpAndSettle();
    // Let the database stream deliver the recent searches.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    // query 19 has the newest searchedAt, so it is always the first tile.
    final list = find.text('query 19');
    expect(list, findsOneWidget);
    final scrollable = find
        .ancestor(of: list, matching: find.byType(Scrollable))
        .first;
    final position = tester.state<ScrollableState>(scrollable).position;
    await tester.drag(scrollable, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));

    await tester.tap(destination(ShellBranch.search));
    await tester.pumpAndSettle();
    expect(position.pixels, 0);
  });

  testWidgets('Search focuses its field only when re-selected', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    Finder searchDestination() => find
        .descendant(
          of: find.byType(NavigationBar),
          matching: find.byType(NavigationDestination),
        )
        .at(ShellBranch.search.index);
    bool searchFieldFocused() => desktopCommandBlockedByTextInput();

    await tester.tap(searchDestination());
    await tester.pumpAndSettle();
    expect(searchFieldFocused(), isFalse);

    await tester.tap(searchDestination());
    await tester.pumpAndSettle();
    expect(searchFieldFocused(), isTrue);
  });

  testWidgets('switching tabs closes a menu opened inside the tab', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final homeContext = tester.element(find.byType(HomeScreen));
    showDialog<void>(
      context: homeContext,
      useRootNavigator: false,
      builder: (_) => const AlertDialog(content: Text('Tab menu')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Tab menu'), findsOneWidget);

    // The dialog's barrier sits inside the tab, so the bar stays tappable.
    Finder destination(IconData icon) => find.descendant(
      of: find.byType(NavigationBar),
      matching: find.byIcon(icon),
    );
    await tester.tap(destination(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(destination(Icons.home_outlined));
    await tester.pumpAndSettle();
    expect(find.text('Tab menu'), findsNothing);
  });

  testWidgets('escape closes queue before collapsing now playing', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    // S4: 1200+ docks the queue; the overlay behaviour under test is below.
    tester.view.physicalSize = const Size(1100, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();
    expect(container.read(playerSheetExpandedProvider), isTrue);

    container.read(playerOverlayStackProvider.notifier).showQueue();
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(container.read(playerSheetExpandedProvider), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(playerSheetExpandedProvider), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'escape does not open now playing when nothing dismissible is open',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(container.read(queueOverlayVisibleProvider), isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
    },
  );

  testWidgets('escape closes a desktop context menu without leaving the page', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final router = container.read(appRouterProvider);
    router.go('/settings/cache');
    await tester.pumpAndSettle();
    final page = find.text('Storage & Cache');
    expect(page, findsWidgets);

    unawaited(
      showDesktopContextMenu<String>(
        context: tester.element(page.first),
        anchor: const Offset(600, 400),
        items: const [PopupMenuItem(value: 'one', child: Text('Menu item'))],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Menu item'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('Menu item'), findsNothing);
    expect(page, findsWidgets);
    expect(
      router.routerDelegate.currentConfiguration.uri.path,
      '/settings/cache',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('escape closes a dialog without leaving the page', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final router = container.read(appRouterProvider);
    router.go('/settings/cache');
    await tester.pumpAndSettle();
    unawaited(
      showDialog<void>(
        context: tester.element(find.text('Storage & Cache').first),
        builder: (_) => const AlertDialog(content: Text('Dialog body')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Dialog body'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('Dialog body'), findsNothing);
    expect(
      router.routerDelegate.currentConfiguration.uri.path,
      '/settings/cache',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('escape closes collapsed queue and does not reopen now playing', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isFalse);
    container.read(playerOverlayStackProvider.notifier).showQueueOnly();
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);
    expect(container.read(playerSheetExpandedProvider), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(container.read(playerSheetExpandedProvider), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(playerSheetExpandedProvider), isFalse);
  });

  testWidgets('escape in a filled settings search clears it before the shell', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    // S4: 1200+ docks the queue; the overlay behaviour under test is below.
    tester.view.physicalSize = const Size(1100, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    container.read(appRouterProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();
    container.read(playerOverlayStackProvider.notifier).showQueueOnly();
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    final field = find.descendant(
      // Two-pane at this width: the field sits in the index.
      of: find.byType(ListFilterField),
      matching: find.byType(TextField),
    );
    String query() => tester.widget<TextField>(field).controller!.text;
    await tester.enterText(field, 'loud');
    await tester.pumpAndSettle();

    // The field clears itself; the queue stays until the next Esc.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(query(), isEmpty);
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
  });

  testWidgets(
    'escape closes the queue even with text in the search tab field',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      // S4: 1200+ docks the queue; the overlay behaviour under test is below.
      tester.view.physicalSize = const Size(1100, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(desktopRuntime: true),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      container.read(appRouterProvider).go(AppRoutes.search);
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      final field = find.descendant(
        of: find.byType(SearchScreen),
        matching: find.byType(TextField),
      );
      await tester.enterText(field, 'loud');
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      // Dispose the tree so the search results' timers end with the test.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('escape in a filled settings search clears it on a tablet', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(
      700,
      1300,
    ); // under the 744 two-pane gate
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    container.read(appRouterProvider).go(AppRoutes.settings);
    await tester.pumpAndSettle();
    container.read(playerOverlayStackProvider.notifier).showQueueOnly();
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    final field = find.descendant(
      of: find.byType(SettingsScreen),
      matching: find.byType(TextField),
    );
    String query() => tester.widget<TextField>(field).controller!.text;
    await tester.enterText(field, 'loud');
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(query(), isEmpty);
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
  });

  testWidgets(
    'escape in a filled settings search clears whitespace-only text on a tablet',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(
        700,
        1300,
      ); // under the 744 two-pane gate
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      container.read(appRouterProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      final field = find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byType(TextField),
      );
      String query() => tester.widget<TextField>(field).controller!.text;
      await tester.enterText(field, '  ');
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(query(), isEmpty);
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
    },
  );

  testWidgets('Ctrl+Shift+R asks before forcing a full library resync', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    _StaticLibrarySyncController.forceFullSyncCalls = 0;

    final container = _createContainerWithDatabase(
      overrides: [
        ..._authenticatedShellOverrides(
          reachability: ServerReachabilityStatus.offline,
          desktopRuntime: true,
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    Future<void> pressForceRescan() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    await pressForceRescan();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(_StaticLibrarySyncController.forceFullSyncCalls, 0);

    // The chord again with the dialog open does not stack a second one.
    await pressForceRescan();
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(_StaticLibrarySyncController.forceFullSyncCalls, 0);

    await pressForceRescan();
    await tester.tap(find.widgetWithText(FilledButton, 'Repair Library'));
    await tester.pumpAndSettle();
    expect(_StaticLibrarySyncController.forceFullSyncCalls, 1);
  });

  testWidgets('desktop quick-search opens via Ctrl+F and submits query', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: [
        ..._authenticatedShellOverrides(
          reachability: ServerReachabilityStatus.offline,
          desktopRuntime: true,
        ),
        // Search also lists radio stations; give it an empty server list.
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    final quickSearchField = find.byKey(
      const ValueKey('desktopQuickSearchField'),
    );
    expect(quickSearchField, findsOneWidget);

    await tester.enterText(quickSearchField, 'dream theater');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(container.read(searchQueryProvider), 'dream theater');
    expect(find.byType(SearchScreen), findsOneWidget);
    expect(quickSearchField, findsNothing);
  });

  testWidgets(
    'desktop quick-search resets stale expansion unless filter is explicit',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: [
          ..._authenticatedShellOverrides(
            reachability: ServerReachabilityStatus.offline,
            desktopRuntime: true,
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      container
          .read(searchFilterProvider.notifier)
          .select(SearchResultType.artists);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      var quickSearchField = find.byKey(
        const ValueKey('desktopQuickSearchField'),
      );
      await tester.enterText(quickSearchField, 'porcupine tree');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();

      expect(container.read(searchQueryProvider), 'porcupine tree');
      expect(container.read(searchFilterProvider), isNull);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      quickSearchField = find.byKey(const ValueKey('desktopQuickSearchField'));
      await tester.enterText(quickSearchField, 'opeth');
      await tester.tap(find.widgetWithText(FilterChip, 'Songs'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Search'));
      await tester.pumpAndSettle();

      expect(container.read(searchQueryProvider), 'opeth');
      expect(container.read(searchFilterProvider), SearchResultType.songs);
    },
  );

  testWidgets('desktop quick-search cycles through Playlists and Radio', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: [
        ..._authenticatedShellOverrides(
          reachability: ServerReachabilityStatus.offline,
          desktopRuntime: true,
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    bool selected(String label) => tester
        .widget<FilterChip>(find.widgetWithText(FilterChip, label))
        .selected;

    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    expect(selected('Playlists'), isTrue);
    expect(selected('Songs'), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(selected('Radio'), isTrue);
    expect(selected('Playlists'), isFalse);
  });

  for (final width in <double>[1280, 800]) {
    testWidgets('desktop quick-search keeps all filter chips on one line '
        'at ${width.toInt()} px', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: [
          ..._authenticatedShellOverrides(
            reachability: ServerReachabilityStatus.offline,
            desktopRuntime: true,
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      final chips = find.byType(FilterChip);
      expect(chips, findsNWidgets(6));
      final tops = <double>{
        for (var i = 0; i < 6; i++) tester.getTopLeft(chips.at(i)).dy,
      };
      expect(tops, hasLength(1), reason: 'chips wrapped onto several lines');
      final card = tester.getRect(
        find.ancestor(
          of: find.byKey(const ValueKey('desktopQuickSearchField')),
          matching: find.byWidgetPredicate(
            (w) => w is Material && w.elevation == 12,
          ),
        ),
      );
      // The test font (Ahem) is far wider than real UI fonts, so chips may
      // not fit; a chip outside the card is only acceptable when the row
      // can scroll to it.
      final scrollable = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.ancestor(
                of: chips.first,
                matching: find.byType(SingleChildScrollView),
              ),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      for (var i = 0; i < 6; i++) {
        final rect = tester.getRect(chips.at(i));
        final inside =
            card.contains(rect.topLeft) && card.contains(rect.bottomRight);
        expect(
          inside || scrollable.position.maxScrollExtent > 0,
          isTrue,
          reason: 'chip $i clipped and the row cannot scroll',
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('desktop quick-search scrolls the keyboard-selected chip into '
      'view at large text scale', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    final container = _createContainerWithDatabase(
      overrides: [
        ..._authenticatedShellOverrides(
          reachability: ServerReachabilityStatus.offline,
          desktopRuntime: true,
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
    }
    final radio = find.widgetWithText(FilterChip, 'Radio');
    expect(tester.widget<FilterChip>(radio).selected, isTrue);
    final viewport = tester.getRect(
      find.ancestor(of: radio, matching: find.byType(SingleChildScrollView)),
    );
    final rect = tester.getRect(radio);
    expect(rect.left, greaterThanOrEqualTo(viewport.left));
    expect(rect.right, lessThanOrEqualTo(viewport.right + 0.5));
  });

  testWidgets('queue dismissal restores focus to desktop queue toggle button', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    // S4: 1200+ docks the queue; the overlay behaviour under test is below.
    tester.view.physicalSize = const Size(1100, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await focusDesktopQueueButton(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      contains('desktopQueueToggle'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'compact queue dismissal restores focus to its persistent queue button',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(887, 900);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(desktopRuntime: true),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      await focusDesktopQueueButton(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        contains('desktopQueueToggle'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('space activates a focused desktop control instead of playback', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    // S4: 1200+ docks the queue; the overlay behaviour under test is below.
    tester.view.physicalSize = const Size(1100, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await focusDesktopQueueButton(tester);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      contains('desktopQueueToggle'),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);
  });

  group('tablet hardware keyboard shortcuts (P3.2)', () {
    Future<(_TransportRecordingHandler, ProviderContainer)> pumpTablet(
      WidgetTester tester,
      Size size,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final handler = _TransportRecordingHandler();
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(),
          audioHandlerProvider.overrideWithValue(handler),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return (handler, container);
    }

    Future<void> chord(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
    }

    testWidgets('Space and arrows drive playback on a tablet', (tester) async {
      final (handler, _) = await pumpTablet(tester, const Size(1032, 1376));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      // The 80 px rail tile at x 0 is a directional-focus candidate, so the
      // first arrow focuses it (S1a); the next arrow needs the bare shell.
      // Known behaviour (ops S1a-phase2b-plan.md): desktop rail tiles behave the same.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();

      expect(handler.calls, <String>['pause', 'next', 'previous']);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Cmd+F opens quick search on a tablet', (tester) async {
      await pumpTablet(tester, const Size(1032, 1376));

      await chord(tester, LogicalKeyboardKey.keyF);

      expect(
        find.byKey(const ValueKey('desktopQuickSearchField')),
        findsOneWidget,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Cmd+3 opens Search in the bottom-nav tablet shell', (
      tester,
    ) async {
      await pumpTablet(tester, const Size(700, 1000));

      await chord(tester, LogicalKeyboardKey.digit3);

      expect(find.byType(SearchScreen), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Space in the Search field does not toggle playback', (
      tester,
    ) async {
      final (handler, _) = await pumpTablet(tester, const Size(1032, 1376));
      await chord(tester, LogicalKeyboardKey.digit3);
      final field = find.descendant(
        of: find.byType(SearchScreen),
        matching: find.byType(TextField),
      );
      await tester.tap(field.first);
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();

      expect(handler.calls, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Space does nothing on a phone', (tester) async {
      final (handler, _) = await pumpTablet(tester, const Size(390, 844));
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await chord(tester, LogicalKeyboardKey.keyF);

      expect(handler.calls, isEmpty);
      expect(
        find.byKey(const ValueKey('desktopQuickSearchField')),
        findsNothing,
      );
    });
  });

  group('bare transport keys yield to focused controls', () {
    Future<(_TransportRecordingHandler, BuildContext)> pumpShell(
      WidgetTester tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final handler = _TransportRecordingHandler();
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: true),
          audioHandlerProvider.overrideWithValue(handler),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return (handler, tester.element(find.byType(Scaffold).first));
    }

    Future<FocusNode> insertFocused(
      WidgetTester tester,
      BuildContext context,
      Widget Function(FocusNode node) builder,
    ) async {
      final node = FocusNode();
      addTearDown(node.dispose);
      final entry = OverlayEntry(
        builder: (_) => Center(child: Material(child: builder(node))),
      );
      Overlay.of(context, rootOverlay: true).insert(entry);
      addTearDown(() {
        if (entry.mounted) entry.remove();
      });
      await tester.pump();
      node.requestFocus();
      await tester.pump();
      return node;
    }

    testWidgets('Space plays/pauses after a mouse-opened queue closes', (
      tester,
    ) async {
      final (handler, _) = await pumpShell(tester);
      final queueButton = find.byKey(const ValueKey('desktopQueueButton'));
      await tester.tap(queueButton, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(
        FocusManager.instance.primaryFocus?.debugLabel ?? '',
        isNot(contains('desktopQueueToggle')),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(handler.calls, isNotEmpty);
    });

    testWidgets('Space activates a focused button, not playback', (
      tester,
    ) async {
      final (handler, context) = await pumpShell(tester);
      var pressed = 0;
      await insertFocused(
        tester,
        context,
        (node) => ElevatedButton(
          focusNode: node,
          onPressed: () => pressed++,
          child: const Text('probe'),
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();

      expect(handler.calls, isEmpty);
      expect(pressed, 1);
    });

    testWidgets('arrow keys adjust a focused slider, not the queue', (
      tester,
    ) async {
      final (handler, context) = await pumpShell(tester);
      var value = 0.5;
      await insertFocused(
        tester,
        context,
        (node) => StatefulBuilder(
          builder: (_, setState) => Slider(
            focusNode: node,
            value: value,
            onChanged: (v) => setState(() => value = v),
          ),
        ),
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();

      expect(handler.calls, isEmpty);
    });

    testWidgets('Space inside an open dialog does not toggle playback', (
      tester,
    ) async {
      final (handler, context) = await pumpShell(tester);
      unawaited(
        showDialog<void>(
          context: context,
          builder: (_) => const AlertDialog(content: Text('probe dialog')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('probe dialog'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();

      expect(handler.calls, isEmpty);
    });

    testWidgets(
      'with no control focused Space and arrows still drive playback',
      (tester) async {
        final (handler, _) = await pumpShell(tester);
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();

        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.pump();

        expect(handler.calls, <String>['pause', 'next', 'previous']);
      },
    );

    testWidgets('modifier shortcuts still work with a button focused', (
      tester,
    ) async {
      final (handler, context) = await pumpShell(tester);
      await insertFocused(
        tester,
        context,
        (node) => ElevatedButton(
          focusNode: node,
          onPressed: () {},
          child: const Text('probe'),
        ),
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.period);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pump();

      expect(handler.calls, <String>['next']);
    });
  });

  testWidgets('mouse click clears tab-selected desktop focus', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(desktopRuntime: true),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await focusDesktopQueueButton(tester);

    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      contains('desktopQueueToggle'),
    );

    await tester.tapAt(const Offset(420, 160));
    await tester.pumpAndSettle();

    final focusLabel = FocusManager.instance.primaryFocus?.debugLabel;
    expect(
      focusLabel == null || !focusLabel.contains('desktopQueueToggle'),
      isTrue,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
  });

  testWidgets(
    'desktop player exposes Mini Player without a duplicate now-playing toggle',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(desktopRuntime: true),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktopPlayerMiniPlayerButton')),
        findsOneWidget,
      );

      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('desktopNowPlayingFocusButton')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'adaptive input interactions remain stable across tablet and desktop widths',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(700, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      const widths = <double>[700, 840, 1200, 1366];
      for (final width in widths) {
        tester.view.physicalSize = Size(width, 1000);
        await tester.pumpAndSettle();

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();

        if (width >= 1200) {
          container.read(playerOverlayStackProvider.notifier).expand();
          await tester.pumpAndSettle();
          await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(container.read(queueOverlayVisibleProvider), isFalse);
          expect(container.read(playerSheetExpandedProvider), isFalse);
        }

        expect(tester.takeException(), isNull);
      }
    },
  );

  group('Now Playing Background beyond the Now Playing screen', () {
    const queueBackdropKey = ValueKey<String>('queueArtworkBackground');
    const desktopBackdropKey = ValueKey<String>('nowPlayingArtworkBackground');
    final coverSong = _longMetadataSong.copyWith(coverArt: const Value('c-1'));

    // The long title on Now Playing scrolls forever (#569), so
    // `pumpAndSettle` would never return: run two seconds of frames instead.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<ImageProvider<Object>> solidCover() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 4, 4),
        Paint()..color = const Color(0xFF3F7F6F),
      );
      final image = await recorder.endRecording().toImage(4, 4);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      image.dispose();
      return MemoryImage(Uint8List.view(bytes.buffer));
    }

    Future<ProviderContainer> pumpShell(
      WidgetTester tester, {
      required NowPlayingBackground background,
      bool desktop = false,
      bool flat = false,
      bool oled = false,
      ValueNotifier<NowPlayingBackground>? backgroundSetting,
      ValueNotifier<PlaybackSnapshot>? playing,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = desktop
          ? const Size(1200, 800)
          : const Size(599, 1000);
      addTearDown(tester.view.reset);
      final cover = (await tester.runAsync(solidCover))!;
      debugSeedNowPlayingTint(
        brightness: Brightness.dark,
        coverArtId: 'c-1',
        tint: const Color(0xFFD32F2F),
      );
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            desktopRuntime: desktop,
            playing: playing,
          ),
          subsonicApiProvider.overrideWithValue(null),
          nowPlayingBackgroundProvider.overrideWith((ref) {
            if (backgroundSetting == null) return background;
            void changed() => ref.invalidateSelf();
            backgroundSetting.addListener(changed);
            ref.onDispose(() => backgroundSetting.removeListener(changed));
            return backgroundSetting.value;
          }),
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                themeMode: oled ? 'oled' : 'dark',
                colorStyle: 'pastel',
                flatSurfaces: flat,
              ),
            ),
          ),
          songByIdProvider.overrideWith(
            (ref, songId) => Stream.value(
              songId == coverSong.id
                  ? coverSong
                  : songId == 'song-2'
                  ? coverSong.copyWith(
                      id: 'song-2',
                      coverArt: const Value('c-2'),
                    )
                  : null,
            ),
          ),
          coverArtImageSourceProvider.overrideWith((ref, key) async => cover),
          coverColourFieldProvider.overrideWith(
            (ref, key) async =>
                CoverColourField.uniform(const Color(0xFF3F7F6F)),
          ),
          backgroundCoverColourFieldProvider.overrideWith(
            (ref, key) async =>
                CoverColourField.uniform(const Color(0xFF3F7F6F)),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await settle(tester);
      return container;
    }

    Future<void> settleImages(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump();
      }
      await settle(tester);
    }

    Future<void> unmountShell(
      WidgetTester tester,
      ProviderContainer container,
    ) async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump();
    }

    Color queuePanelFill(WidgetTester tester) => tester
        .widget<Material>(
          find
              .descendant(
                of: find.byType(QueueSheet),
                matching: find.byType(Material),
              )
              .first,
        )
        .color!;

    testWidgets(
      'shell prewarms setting and track changes while collapsed; body state survives toggles',
      (tester) async {
        final background = ValueNotifier(NowPlayingBackground.plain);
        final playing = ValueNotifier(_activePlayback);
        addTearDown(background.dispose);
        addTearDown(playing.dispose);
        debugSeedNowPlayingTint(
          brightness: Brightness.dark,
          coverArtId: 'c-2',
          tint: const Color(0xFFD32F2F),
        );
        final container = await pumpShell(
          tester,
          background: background.value,
          backgroundSetting: background,
          playing: playing,
        );
        final cache = container.read(nowPlayingArtworkCacheProvider);
        expect(cache.debugRenderCount, 0);
        background.value = NowPlayingBackground.artwork;
        await settle(tester);
        await settleImages(tester);
        expect(container.read(playerSheetExpandedProvider), isFalse);
        expect(cache.debugRenderCount, 1);
        playing.value = _activePlayback.copyWith(
          currentSongId: 'song-2',
          currentIndex: 1,
        );
        await settle(tester);
        await settleImages(tester);
        expect(container.read(playerSheetExpandedProvider), isFalse);
        expect(cache.debugRenderCount, 2);
        container.read(playerOverlayStackProvider.notifier).expand();
        await settle(tester);
        await settleImages(tester);
        final body = find.byWidgetPredicate(
          (widget) => widget.runtimeType.toString() == '_NowPlayingBody',
        );
        final state = tester.state(body);
        for (final mode in [
          NowPlayingBackground.tinted,
          NowPlayingBackground.plain,
          NowPlayingBackground.artwork,
        ]) {
          background.value = mode;
          await settle(tester);
          await settleImages(tester);
          expect(tester.state(body), same(state));
          expect(cache.debugRenderCount, 2);
        }
        await unmountShell(tester, container);
      },
    );

    /// Opens Now Playing, then the queue over it, and settles.
    Future<void> openQueueOverNowPlaying(
      WidgetTester tester,
      ProviderContainer container,
    ) async {
      container.read(playerOverlayStackProvider.notifier).expand();
      await settle(tester);
      await settleImages(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await settle(tester);
      await settleImages(tester);
    }

    const queueTintKey = ValueKey<String>('queueTintBackground');

    // The queue and menus follow the theme, never the Now Playing background
    // (G4).
    for (final flat in [false, true]) {
      for (final background in NowPlayingBackground.values) {
        final label = '${background.name}${flat ? ' Flat' : ''}';

        testWidgets('phone queue over expanded $label is the theme surface', (
          tester,
        ) async {
          final container = await pumpShell(
            tester,
            background: background,
            flat: flat,
          );
          await openQueueOverNowPlaying(tester, container);
          expect(container.read(playerSheetExpandedProvider), isTrue);
          expect(find.byType(QueueSheet), findsOneWidget);
          expect(find.byKey(queueBackdropKey), findsNothing);
          expect(find.byKey(queueTintKey), findsNothing);
          final scheme = Theme.of(tester.element(find.byType(QueueSheet)))
              .colorScheme;
          expect(queuePanelFill(tester), scheme.surface);
          await unmountShell(tester, container);
        });
      }
    }

    testWidgets('phone queue from Home is the same theme surface', (
      tester,
    ) async {
      final container = await pumpShell(
        tester,
        background: NowPlayingBackground.artwork,
      );
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await settle(tester);
      await settleImages(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(find.byKey(queueBackdropKey), findsNothing);
      final scheme = Theme.of(tester.element(find.byType(QueueSheet)))
          .colorScheme;
      expect(queuePanelFill(tester), scheme.surface);
      await unmountShell(tester, container);
    });

    for (final background in [
      NowPlayingBackground.artwork,
      NowPlayingBackground.tinted,
    ]) {
      testWidgets(
        'menus and sheets over expanded ${background.name} use the theme',
        (tester) async {
          final container = await pumpShell(tester, background: background);
          container.read(playerOverlayStackProvider.notifier).expand();
          await settle(tester);
          await settleImages(tester);
          expect(container.read(playerSheetExpandedProvider), isTrue);

          final context = tester.element(find.byType(Scaffold).first);
          final theme = Theme.of(context);
          expect(PopupMenuTheme.of(context).color, theme.popupMenuTheme.color);
          expect(
            MenuTheme.of(context).style?.backgroundColor,
            theme.menuTheme.style?.backgroundColor,
          );
          unawaited(
            showNavisModalSheet<void>(
              context: context,
              builder: (_) => const SizedBox(height: 100),
            ),
          );
          await settle(tester);
          final sheet = tester.widget<Material>(
            find
                .descendant(
                  of: find.byType(BottomSheet),
                  matching: find.byType(Material),
                )
                .first,
          );
          expect(
            sheet.color,
            theme.bottomSheetTheme.backgroundColor ??
                theme.colorScheme.surfaceContainerLow,
          );
          await unmountShell(tester, container);
        },
      );
    }

    testWidgets('desktop lyrics view draws the Artwork background', (
      tester,
    ) async {
      final container = await pumpShell(
        tester,
        background: NowPlayingBackground.artwork,
        desktop: true,
      );
      await settleImages(tester);
      final cache = container.read(nowPlayingArtworkCacheProvider);
      expect(cache.debugRenderCount, 1);
      await tester.tap(
        find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
      );
      await settle(tester);
      await settleImages(tester);

      // N5a: the stage (not the lyrics overlay) draws the backdrop.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('desktopStage')),
          matching: find.byKey(desktopBackdropKey),
        ),
        findsOneWidget,
      );
      expect(cache.debugRenderCount, 1);
      expect(cache.debugHitCount, greaterThanOrEqualTo(1));
      expect(
        find.byKey(const ValueKey<String>('nowPlayingSurfaceTint')),
        findsOneWidget,
      );
      await unmountShell(tester, container);
    });

    testWidgets('desktop lyrics view is plain with Plain', (tester) async {
      final container = await pumpShell(
        tester,
        background: NowPlayingBackground.plain,
        desktop: true,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
      );
      await settle(tester);
      await settleImages(tester);

      expect(find.byKey(desktopBackdropKey), findsNothing);
      final surface = tester.widget<AnimatedContainer>(
        find.byKey(const ValueKey<String>('nowPlayingSurfaceTint')),
      );
      expect(
        (surface.decoration! as BoxDecoration).color,
        Theme.of(tester.element(find.byKey(surface.key!))).colorScheme.surface,
      );
      expect((surface.decoration! as BoxDecoration).gradient, isNull);
      await unmountShell(tester, container);
    });

    for (final background in <NowPlayingBackground>[
      NowPlayingBackground.tinted,
      NowPlayingBackground.artwork,
    ]) {
      for (final oledFlat in <bool>[false, true]) {
        testWidgets('desktop lyrics ${background.name} '
            '(OLED + Flat: $oledFlat)', (tester) async {
          final container = await pumpShell(
            tester,
            background: background,
            desktop: true,
            oled: oledFlat,
            flat: oledFlat,
          );
          await tester.tap(
            find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
          );
          await settle(tester);
          await settleImages(tester);
          final surface = tester.widget<AnimatedContainer>(
            find.byKey(const ValueKey<String>('nowPlayingSurfaceTint')),
          );
          final decoration = surface.decoration! as BoxDecoration;
          if (oledFlat) {
            expect(find.byKey(desktopBackdropKey), findsNothing);
            expect(decoration.color, Colors.black);
            expect(decoration.gradient, isNull);
          } else if (background == NowPlayingBackground.tinted) {
            expect(find.byKey(desktopBackdropKey), findsNothing);
            expect(decoration.gradient, isNotNull);
          } else {
            expect(find.byKey(desktopBackdropKey), findsOneWidget);
          }
          await unmountShell(tester, container);
        });
      }
    }
  });

  group('600-839 is bottom tabs (S1a)', () {
    final region = find.byKey(const ValueKey<String>('touchRailRegion'));

    Future<ProviderContainer> pump(WidgetTester tester, Size size) async {
      setAdaptiveTestViewport(tester, size);
      final container = _createContainerWithDatabase(
        overrides: <Override>[..._authenticatedShellOverrides()],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    for (final size in const [Size(834, 1194), Size(678, 1032)]) {
      testWidgets('$size shows the bottom bar and no rail', (tester) async {
        await pump(tester, size);
        expect(region, findsNothing);
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('resizing across 840 keeps the selected tab', (tester) async {
      await pump(tester, const Size(1032, 1376));
      expect(region, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(834, 1194);
      await tester.pumpAndSettle();
      expect(region, findsNothing);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1,
      );
      tester.view.physicalSize = const Size(1032, 1376);
      await tester.pumpAndSettle();
      expect(region, findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('casting state on the shell', () {
    CastSessionState casting({CastCapabilities? caps}) => CastSessionState(
      status: CastStatus.casting,
      device: CastDevice(
        id: 'tv',
        name: 'Living Room TV',
        kind: CastDeviceKind.upnp,
        lastSeen: DateTime(2026),
      ),
      capabilities: caps ?? const CastCapabilities(seek: true, volume: true),
      volume: 0.3,
      volumeStep: 5,
      streamMode: CastStreamMode.proxy,
      queueOnReceiver: false,
    );

    for (final enabled in <bool>[false, true]) {
      testWidgets(
        'phone mini player has no cast button: flag ${enabled ? 'on' : 'off'}',
        (tester) async {
          final fake = FakeCastController();
          addTearDown(fake.dispose);
          final container = _createContainerWithDatabase(
            overrides: <Override>[
              ..._authenticatedShellOverrides(),
              castingEnabledProvider.overrideWithValue(enabled),
              castControllerProvider.overrideWithValue(fake),
            ],
          );
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: testNavisApp,
            ),
          );
          await tester.pumpAndSettle();
          // The strip never carries a cast button, in any state, flag on or off.
          expect(find.byTooltip('Cast to Device'), findsNothing);
          expect(find.byTooltip('Casting to Living Room TV'), findsNothing);

          fake.forceSession(casting());
          await tester.pumpAndSettle();
          expect(find.byTooltip('Casting to Living Room TV'), findsNothing);
          expect(find.byType(CastButton), findsNothing);

          fake.forceSession(const CastSessionState.idle());
          await tester.pumpAndSettle();
          expect(find.byTooltip('Casting to Living Room TV'), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }

    // UX-26: the phone strip carries no casting content in any session state:
    // the same lines as when not casting (line 2 stays the artist), no device
    // name, no connected glyph, no spinner and no cast button at all.
    for (final (width, scale, status) in const <(double, double, CastStatus)>[
      (390.0, 1.0, CastStatus.casting),
      (320.0, 1.0, CastStatus.casting),
      (390.0, 2.0, CastStatus.casting),
      (390.0, 1.0, CastStatus.connecting),
      (390.0, 1.0, CastStatus.reconnecting),
      (390.0, 1.0, CastStatus.handingBack),
    ]) {
      testWidgets('phone strip at $width text x$scale while ${status.name} '
          'looks like not casting', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 844);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(() {
          tester.view.reset();
          tester.platformDispatcher.clearTextScaleFactorTestValue();
        });
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        final container = _createContainerWithDatabase(
          overrides: <Override>[
            ..._authenticatedShellOverrides(),
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fake),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        final strip = find.byKey(
          const ValueKey<String>('miniPlayerSwipeSemantics'),
        );
        List<String> lines() => <String>[
          for (final t in tester.widgetList<Text>(
            find.descendant(of: strip, matching: find.byType(Text)),
          ))
            t.data ?? t.textSpan?.toPlainText() ?? '',
        ];
        final idleLines = lines();
        expect(idleLines, isNotEmpty);

        final session = casting();
        fake.forceSession(
          status == CastStatus.casting
              ? session
              : CastSessionState(
                  status: status,
                  device: session.device,
                  capabilities: session.capabilities,
                  volume: session.volume,
                  volumeStep: session.volumeStep,
                  streamMode: session.streamMode,
                  queueOnReceiver: false,
                ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(lines(), idleLines, reason: 'same lines as not casting');
        expect(
          find.byKey(const ValueKey<String>('miniCastLine')),
          findsNothing,
        );
        expect(
          find.descendant(of: strip, matching: find.textContaining('Living')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: strip,
            matching: find.byIcon(Icons.cast_connected),
          ),
          findsNothing,
        );
        expect(
          find.descendant(of: strip, matching: find.byType(CastBusyIndicator)),
          findsNothing,
        );
        expect(
          find.descendant(of: strip, matching: find.byType(CastButton)),
          findsNothing,
        );
        expect(
          find.descendant(of: strip, matching: find.byIcon(Icons.cast)),
          findsNothing,
        );
        expect(find.byTooltip('Casting to Living Room TV'), findsNothing);
        expect(find.byTooltip('Cast to Device'), findsNothing);
        // The heart stays at every width.
        expect(
          find.descendant(
            of: strip,
            matching: find.byIcon(Icons.favorite_border),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }

    // Docked at 2x text: the strip stays inside its 64 px reserve while
    // casting, with no cast button.
    for (final (style, scale) in <(String, double)>[
      ('floating', 1.0),
      ('docked', 1.0),
      ('docked', 2.0),
      ('compact', 1.0),
    ]) {
      testWidgets('phone $style dock at text $scale has no cast button '
          'while casting', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(() {
          tester.view.reset();
          tester.platformDispatcher.clearTextScaleFactorTestValue();
        });
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        final container = _createContainerWithDatabase(
          overrides: <Override>[
            ..._authenticatedShellOverrides(),
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fake),
            appSettingsProvider.overrideWithValue(
              AsyncData(
                const AppSettingsModel.defaults().copyWith(
                  miniPlayerStyle: style,
                ),
              ),
            ),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        fake.forceSession(casting());
        await tester.pumpAndSettle();
        expect(find.byTooltip('Casting to Living Room TV'), findsNothing);
        final strip = find.byKey(
          const ValueKey<String>('miniPlayerSwipeSemantics'),
        );
        expect(
          find.descendant(of: strip, matching: find.byType(CastButton)),
          findsNothing,
        );
        if (style == 'docked') {
          expect(tester.getSize(strip).height, 64);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('compact radio while casting at 360 px: no overflow, '
        'title keeps 100 px', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 780);
      addTearDown(tester.view.reset);
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            playback: const PlaybackSnapshot(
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
                stationId: 'radio-1',
                stationName: 'Test Radio',
                streamUrl: 'https://example.com/radio',
              ),
            ),
          ),
          castingEnabledProvider.overrideWithValue(true),
          castControllerProvider.overrideWithValue(fake),
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                miniPlayerStyle: 'compact',
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      fake.forceSession(casting());
      await tester.pumpAndSettle();

      expect(find.byTooltip('Casting to Living Room TV'), findsNothing);
      expect(find.byTooltip('Stop Radio'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final title = find.descendant(
        of: find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics')),
        matching: find.byType(MarqueeText),
      );
      final width = tester.getSize(title.first).width;
      // The plain compact card's room: the mini carries no cast button.
      expect(width, greaterThanOrEqualTo(100));
    });

    testWidgets(
      'desktop bar volume drives the receiver, not the local player',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        fake.forceSession(casting());
        final container = _createContainerWithDatabase(
          overrides: <Override>[
            ..._authenticatedShellOverrides(desktopRuntime: true),
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fake),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        final localBefore = container.read(playbackVolumeProvider);
        final slider = find.descendant(
          of: find.byKey(const ValueKey('desktopPlayerVolumeSlider')),
          matching: find.byType(Slider),
        );
        expect(tester.widget<Slider>(slider).value, closeTo(0.3, 0.001));
        await tester.drag(slider, const Offset(40, 0));
        await tester.pumpAndSettle();
        expect(fake.session.volume, greaterThan(0.3));
        expect(container.read(playbackVolumeProvider), localBefore);

        fake.forceSession(casting(caps: const CastCapabilities(seek: true)));
        await tester.pumpAndSettle();
        expect(tester.widget<Slider>(slider).onChanged, isNull);
        expect(
          find.byTooltip('Volume is set on Living Room TV'),
          findsNWidgets(2),
        );
        expect(tester.takeException(), isNull);
      },
    );

    // Five buttons need 384 px beside the 120 px volume: the 390.6 px column at
    // 720x405 holds them in one row; the 381.2 px column at 680x360 puts the
    // buttons on the slot grid across the column with the volume under them.
    for (final (size, oneRow) in <(Size, bool)>[
      (const Size(720, 405), true),
      (const Size(680, 360), false),
    ]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()} Mini Player '
          'casting: cast-aware volume, ${oneRow ? 'one row' : 'slot grid'}', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        final windowController = DesktopWindowController.fallback(
          desktopRuntime: true,
        );
        await windowController.setMiniPlayerMode(true);
        final container = _createContainerWithDatabase(
          overrides: <Override>[
            ..._authenticatedShellOverrides(desktopRuntime: true),
            desktopWindowControllerProvider.overrideWith(
              (ref) => windowController,
            ),
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fake),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        fake.forceSession(casting(caps: const CastCapabilities(seek: true)));
        await tester.pumpAndSettle();
        final volume = tester.getRect(
          find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
        );
        final seek = tester.getRect(
          find.byKey(const ValueKey<String>('nowPlayingSeekSlider')),
        );
        final queue = tester.getRect(find.byTooltip('Queue'));
        final settings = tester.getRect(find.byTooltip('Settings'));
        final like = tester.getRect(find.byTooltip('Like'));
        expect(find.byTooltip('Casting to Living Room TV'), findsOneWidget);
        expect(find.byTooltip('Volume is set on Living Room TV'), findsWidgets);
        expect(volume.right, closeTo(seek.right, 1));
        if (oneRow) {
          expect(volume.center.dy, closeTo(like.center.dy, 4));
          expect(volume.left, greaterThan(settings.right));
          expect(volume.width, greaterThanOrEqualTo(120));
        } else {
          // Cast is first (owner 2026-12-11), so it takes the left end.
          final cast = tester.getRect(
            find.byTooltip('Casting to Living Room TV'),
          );
          expect(cast.left, closeTo(seek.left, 1));
          expect(cast.right, lessThan(queue.left));
          expect(settings.right, closeTo(seek.right, 1));
          expect(volume.top, greaterThanOrEqualTo(like.bottom));
          expect(volume.left, closeTo(seek.left, 1));
        }
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 5));
      });
    }

    for (final enabled in <bool>[false, true]) {
      testWidgets('desktop mini window overflow: cast entry flag '
          '${enabled ? 'on' : 'off'}', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(560, 360);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final windowController = DesktopWindowController.fallback(
          desktopRuntime: true,
        );
        await windowController.setMiniPlayerMode(true);
        final container = _createContainerWithDatabase(
          overrides: <Override>[
            ..._authenticatedShellOverrides(desktopRuntime: true),
            desktopWindowControllerProvider.overrideWith(
              (ref) => windowController,
            ),
            castingEnabledProvider.overrideWithValue(enabled),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('desktopMiniPlayerMoreButton')),
        );
        await tester.pumpAndSettle();
        final entry = find.byKey(
          const ValueKey<String>('desktopMiniPlayerMenu-cast'),
        );
        expect(entry, enabled ? findsOneWidget : findsNothing);
        if (enabled) {
          await tester.tap(entry);
          await tester.pump(const Duration(milliseconds: 600));
          expect(
            find.byKey(const ValueKey<String>('castDevicePicker')),
            findsOneWidget,
          );
          // The real controller's Cast mDNS browse ends its 4 s stale window.
          await tester.pump(const Duration(seconds: 5));
        }
        expect(tester.takeException(), isNull);
      });
    }

    Future<void> openMiniOverflow(
      WidgetTester tester,
      FakeCastController fake, {
      required PlaybackSnapshot playback,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(560, 360);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final windowController = DesktopWindowController.fallback(
        desktopRuntime: true,
      );
      await windowController.setMiniPlayerMode(true);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            desktopRuntime: true,
            playback: playback,
          ),
          desktopWindowControllerProvider.overrideWith(
            (ref) => windowController,
          ),
          castingEnabledProvider.overrideWithValue(true),
          castControllerProvider.overrideWithValue(fake),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('desktopMiniPlayerMoreButton')),
      );
      await tester.pumpAndSettle();
    }

    for (final (name, url, ios, enabled) in [
      ('castable station enables', 'https://example.com/radio', false, true),
      ('HLS station disables', 'https://example.com/a.m3u8', false, false),
      ('iOS disables', 'https://example.com/radio', true, false),
    ]) {
      testWidgets('desktop mini window overflow: radio $name Cast to Device', (
        tester,
      ) async {
        if (ios) debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        try {
          final fake = FakeCastController();
          addTearDown(fake.dispose);
          await openMiniOverflow(
            tester,
            fake,
            playback: _activePlayback.copyWith(
              radioStation: RadioStationMetadata(
                stationId: 'radio-1',
                stationName: 'Test Radio',
                streamUrl: url,
              ),
            ),
          );
          final entry = find.byKey(
            const ValueKey<String>('desktopMiniPlayerMenu-cast'),
          );
          expect(entry, findsOneWidget);
          expect(tester.widget<PopupMenuItem<Object?>>(entry).enabled, enabled);
          expect(
            find.descendant(
              of: entry,
              matching: find.text(
                enabled ? 'Cast to Device' : "This station can't be cast",
              ),
            ),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    testWidgets('desktop mini window overflow: Speed & Pitch says why it is '
        'off while casting', (tester) async {
      final fake = FakeCastController()..forceSession(casting());
      addTearDown(fake.dispose);
      await openMiniOverflow(tester, fake, playback: _activePlayback);
      final entry = find.byKey(
        const ValueKey<String>('desktopMiniPlayerMenu-speedPitch'),
      );
      expect(tester.widget<PopupMenuItem<Object?>>(entry).enabled, isFalse);
      expect(
        find.descendant(
          of: entry,
          matching: find.text('Not available while casting'),
        ),
        findsOneWidget,
      );
      // Dimmed like the disabled label, not left at full contrast.
      expect(
        tester
            .widget<Text>(find.text('Not available while casting'))
            .style
            ?.color,
        Theme.of(tester.element(entry)).disabledColor,
      );
      expect(tester.takeException(), isNull);
    });

    for (final eqAndSpeed in <bool>[false, true]) {
      testWidgets('desktop bar keeps the transport centred casting '
          '${eqAndSpeed ? 'with' : 'without'} EQ and speed', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final fake = FakeCastController()
          ..forceSession(
            casting(
              caps: CastCapabilities(
                seek: true,
                volume: true,
                eq: eqAndSpeed,
                speed: eqAndSpeed,
              ),
            ),
          );
        addTearDown(fake.dispose);
        final container = _createContainerWithDatabase(
          overrides: <Override>[
            ..._authenticatedShellOverrides(desktopRuntime: true),
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fake),
            eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
            equalizerProvider.overrideWith(FakeEqController.new),
          ],
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        final eq = find.byKey(const ValueKey('desktopPlayerEqualizerButton'));
        final speed = find.byKey(const ValueKey('desktopPlayerSpeedButton'));
        // The seek slider spans the rail the transport row is centred in.
        final rail = tester.getCenter(
          find.byKey(const ValueKey('desktopPlayerSeekSlider')),
        );
        final play = tester.getCenter(
          find.byKey(const ValueKey('desktopPlayerPlayPauseButton')),
        );
        expect(play.dx, closeTo(rail.dx, 0.5));
        expect(
          find.descendant(
            of: eq,
            matching: find.byKey(const ValueKey('equalizerQuickPlaceholder')),
          ),
          eqAndSpeed ? findsNothing : findsOneWidget,
        );
        expect(
          find.descendant(
            of: speed,
            matching: find.byKey(const ValueKey('playbackSpeedQuickLabel')),
          ),
          eqAndSpeed ? findsOneWidget : findsNothing,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('cast notices', () {
    CastDevice device0(String id, String name) => CastDevice(
      id: id,
      name: name,
      kind: CastDeviceKind.upnp,
      lastSeen: DateTime(2026),
    );

    Future<(ProviderContainer, FakeCastController)> pumpShell(
      WidgetTester tester, {
      bool enabled = true,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 700);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      final container = _createContainerWithDatabase(
        overrides: [
          ..._authenticatedShellOverrides(desktopRuntime: true),
          castingEnabledProvider.overrideWithValue(enabled),
          castControllerProvider.overrideWithValue(fake),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return (container, fake);
    }

    Finder noticePills() => find.byKey(const ValueKey<String>('appNoticePill'));

    String? openedDevice(WidgetTester tester) => tester
        .widgetList<CastDeviceSettingsScreen>(
          find.byType(CastDeviceSettingsScreen),
        )
        .map((w) => w.deviceId)
        .firstOrNull;

    testWidgets('a failed hand back says where playback went, once', (
      tester,
    ) async {
      final (_, fake) = await pumpShell(tester);
      fake.emitNotice(const HandedBackAfterFailure('Living Room TV'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text(
          'Lost connection to Living Room TV. '
          'Playback moved back to this device.',
        ),
        findsOneWidget,
      );
      expect(find.text('Fix'), findsNothing);
      expect(find.text('Settings'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });

    testWidgets('a rejected key names the server and Fix opens the active '
        'device settings', (tester) async {
      final (container, fake) = await pumpShell(tester);
      fake.addDevice(device0('tv', 'Living Room TV'));
      await fake.connect('tv');
      await tester.pump();
      fake.emitNotice(
        ApiKeyNeeded(container.read(integrationAccountScopeProvider)!),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text('example.com no longer accepts the cast key.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Fix'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(openedDevice(tester), 'tv');
      await tester.pumpAndSettle();
    });

    testWidgets('a rejected key for another server does not name this one', (
      tester,
    ) async {
      final (_, fake) = await pumpShell(tester);
      fake.emitNotice(const ApiKeyNeeded('some-other-server'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text('Your server no longer accepts the cast key.'),
        findsOneWidget,
      );
      expect(find.textContaining('example.com'), findsNothing);
    });

    testWidgets('Fix reaches the most recent device after casting ended, '
        'else the picker', (tester) async {
      final (_, fake) = await pumpShell(tester);
      // The real controller emits a new instance per event.
      var serverId = 'server-1';
      fake.emitNotice(ApiKeyNeeded(serverId));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Fix'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('castDevicePicker')), findsOneWidget);
      expect(openedDevice(tester), isNull);
      Navigator.of(
        tester.element(find.byKey(const ValueKey('castDevicePicker'))),
      ).pop();
      await tester.pumpAndSettle();

      serverId = 'server-2';
      fake.addDevice(device0('tv', 'Living Room TV'));
      await fake.connect('tv');
      await tester.pump();
      await fake.disconnect();
      await tester.pump();
      fake.emitNotice(ApiKeyNeeded(serverId));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Fix'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(openedDevice(tester), 'tv');
      await tester.pumpAndSettle();
    });

    testWidgets('the first direct-token cast warns once and Settings opens '
        'the active device', (tester) async {
      final (_, fake) = await pumpShell(tester);
      fake.addDevice(device0('tv', 'Living Room TV'));
      await fake.connect('tv');
      await tester.pump();
      fake.emitNotice(const FirstDirectTokenCast());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.textContaining('Casting with a password token'),
        findsOneWidget,
      );
      await tester.tap(find.text('Settings'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(openedDevice(tester), 'tv');
      await tester.pumpAndSettle();
    });

    testWidgets('a Sonos room with UPnP off says how to turn it on, once', (
      tester,
    ) async {
      final (_, fake) = await pumpShell(tester);
      fake.addSonosFixtures();
      await fake.connect(FakeCastController.sonosOffice);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text(
          'Office has UPnP turned off. Turn it on in the Sonos app to cast '
          'there.',
        ),
        findsOneWidget,
      );
      expect(fake.session.status, CastStatus.idle);
    });

    testWidgets('Sonos refusing the token explains the proxy fallback', (
      tester,
    ) async {
      final (_, fake) = await pumpShell(tester);
      fake
        ..addSonosFixtures()
        ..connectStreamMode = CastStreamMode.directToken;
      await fake.connect(FakeCastController.sonosLiving);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        find.text(
          'Sonos plays through Navis, so Living Room streams through this '
          'device instead of using your sign-in token.',
        ),
        findsOneWidget,
      );
      expect(find.text('Settings'), findsNothing);
    });

    testWidgets('on iOS the token refusal points to device settings', (
      tester,
    ) async {
      final (_, fake) = await pumpShell(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        fake
          ..addSonosFixtures()
          ..connectStreamMode = CastStreamMode.directToken;
        await fake.connect(FakeCastController.sonosLiving);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.text(
            "Sonos can't use a sign-in token. Choose Direct (API Key) for "
            'Living Room in device settings.',
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Settings'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(openedDevice(tester), FakeCastController.sonosLiving);
        await tester.pumpAndSettle();
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('session changes alone show nothing', (tester) async {
      final (_, fake) = await pumpShell(tester);
      fake.addDevice(device0('tv', 'Living Room TV'));
      await fake.connect('tv');
      await tester.pump();
      fake.forceSession(
        CastSessionState(
          status: CastStatus.reconnecting,
          device: fake.session.device,
          capabilities: fake.session.capabilities,
          volume: 0.3,
          volumeStep: 5,
          streamMode: CastStreamMode.proxy,
          queueOnReceiver: false,
        ),
      );
      await tester.pump();
      await fake.disconnect();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Lost connection'), findsNothing);
      expect(find.textContaining('cast key'), findsNothing);
      expect(find.textContaining('direct mode'), findsNothing);
      expect(
        find.byKey(const ValueKey('appNoticeDismissAction')),
        findsNothing,
      );
      expect(noticePills(), findsNothing);
    });

    testWidgets('flag off ignores notices', (tester) async {
      final (_, fake) = await pumpShell(tester, enabled: false);
      fake.emitNotice(const HandedBackAfterFailure('Living Room TV'));
      fake.emitNotice(const ApiKeyNeeded('server-1'));
      fake.emitNotice(const FirstDirectTokenCast());
      await tester.pump(const Duration(milliseconds: 400));
      expect(noticePills(), findsNothing);
    });
  });

  group('two-pane settings (G3a)', () {
    Future<ProviderContainer> pumpSettings(
      WidgetTester tester,
      Size size, {
      bool desktop = true,
      List<Override> extra = const <Override>[],
      String location = AppRoutes.settings,
      String? from,
      double textScale = 1,
      bool autohide = false,
      String navbarStyle = 'compact',
      TextDirection? direction,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      if (textScale != 1) {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: desktop),
          if (autohide || navbarStyle != 'compact')
            appSettingsProvider.overrideWithValue(
              AsyncData(
                const AppSettingsModel.defaults().copyWith(
                  desktopNavbarStyle: navbarStyle,
                  desktopNavbarAutohide: autohide,
                ),
              ),
            ),
          ...extra,
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: direction == null
              ? testNavisApp
              : NavisApp(
                  splashFactory: NoSplash.splashFactory,
                  debugTextDirection: direction,
                ),
        ),
      );
      await tester.pumpAndSettle();
      if (from != null) {
        container.read(appRouterProvider).go(from);
        await tester.pumpAndSettle();
      }
      container.read(appRouterProvider).go(location);
      await tester.pumpAndSettle();
      return container;
    }

    Finder target(SettingsSearchItem item) => find.byWidgetPredicate(
      (w) => w is SettingsSearchTarget && w.item == item,
    );
    final en = AppLocalizationsEn();
    // The EQ graph toolbar shows text buttons from a graph width measured with
    // Inter (620 at 1.0x, 670 at 1.3x); flutter_test's Ahem is far wider, so a
    // 1280 pane (graph 656) would overflow it. 1.3x keeps that toolbar compact.
    const ahemEqScale = 1.3;
    Finder indexField() => find.descendant(
      of: find.byType(SettingsPaneScope),
      matching: find.byType(ListFilterField),
    );
    // The index is the first list in the row; its field scrolls out of view.
    Finder indexList() => find
        .descendant(
          of: find.byType(SettingsPaneScope),
          matching: find.byType(ListView),
        )
        .first;
    // One tile per index row (a group header with the same name is not one).
    Finder row(String title) => find.descendant(
      of: indexList(),
      matching: find.byWidgetPredicate(
        (w) =>
            (w is ListTile &&
                w.title is Text &&
                (w.title as Text).data == title) ||
            (w is DesktopListRow && w.title == title),
      ),
    );
    // Rows below the fold are not built until scrolled to.
    Future<void> tapRow(WidgetTester tester, String title) async {
      final scrollable = find
          .descendant(of: indexList(), matching: find.byType(Scrollable))
          .first;
      tester.state<ScrollableState>(scrollable).position.jumpTo(0);
      await tester.pump();
      await tester.scrollUntilVisible(row(title), 120, scrollable: scrollable);
      // Built is not visible: a row just past the edge would miss the tap.
      await tester.ensureVisible(row(title));
      await tester.pump();
      await tester.tap(row(title));
      await tester.pumpAndSettle();
    }

    // The index column itself: the field scrolls out of the list.
    Rect fieldRect(WidgetTester tester) => tester.getRect(
      find
          .byWidgetPredicate(
            (w) => w is SizedBox && w.width == kSettingsIndexWidth,
          )
          .first,
    );
    Finder selectedRows() => find.descendant(
      of: indexList(),
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.selected == true,
      ),
    );
    void expectSelected(String title) {
      expect(selectedRows(), findsOneWidget);
      expect(
        find.descendant(of: selectedRows(), matching: find.text(title)),
        findsOneWidget,
      );
    }

    String location(ProviderContainer container) {
      final router = container.read(appRouterProvider);
      return topLocationOf(router.routerDelegate.currentConfiguration).path;
    }

    for (final (name, size, desktop) in <(String, Size, bool)>[
      ('touch landscape 1194x834', const Size(1194, 834), false),
      ('desktop 960x720', const Size(960, 720), true),
      ('desktop 1280x800', const Size(1280, 800), true),
      ('desktop 1920x1080', const Size(1920, 1080), true),
    ]) {
      testWidgets('index stays put while pages change at $name', (
        tester,
      ) async {
        final container = await pumpSettings(tester, size, desktop: desktop);
        expect(indexField(), findsOneWidget);
        expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
        expectSelected(en.settingsPlaybackTitle);
        final rect = fieldRect(tester);
        expect(rect.width, greaterThan(200));

        await tapRow(tester, en.settingsSyncTitle);
        expect(location(container), SettingsPage.sync.location);
        expect(fieldRect(tester), rect);
        expectSelected(en.settingsSyncTitle);

        await tapRow(tester, en.settingsPlaybackTitle);
        expect(location(container), SettingsPage.playback.location);
        expect(fieldRect(tester), rect);
        expectSelected(en.settingsPlaybackTitle);
        expect(find.byType(PlaybackSettingsScreen), findsOneWidget);

        container.read(appRouterProvider).go(AppearancePage.shape.location);
        await tester.pumpAndSettle();
        expect(fieldRect(tester), rect);
        // Appearance is below the fold on short windows.
        await tester.scrollUntilVisible(
          row(en.settingsAppearanceTitle),
          200,
          scrollable: find
              .descendant(of: indexList(), matching: find.byType(Scrollable))
              .first,
        );
        expectSelected(en.settingsAppearanceTitle);
      });
    }

    testWidgets('Playback opens once: the covered root renders nothing', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1280, 800),
        location: SettingsPage.playback.location,
      );
      expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
      expect(
        find.byType(PlaybackSettingsScreen, skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('narrow windows push full screen pages as before', (
      tester,
    ) async {
      for (final (size, desktop) in <(Size, bool)>[
        (const Size(390, 844), false),
        (const Size(678, 1032), false),
        (const Size(900, 700), true),
      ]) {
        final container = await pumpSettings(tester, size, desktop: desktop);
        expect(find.byType(SettingsPaneScope), findsNothing, reason: '$size');
        expect(find.byType(PlaybackSettingsScreen), findsNothing);
        await tester.ensureVisible(find.text(en.settingsSyncTitle));
        await tester.pump();
        await tester.tap(find.text(en.settingsSyncTitle));
        await tester.pumpAndSettle();
        expect(location(container), SettingsPage.sync.location);
        expect(
          find.descendant(
            of: find.byType(SyncSettingsScreen),
            matching: find.byTooltip('Back'),
          ),
          findsOneWidget,
          reason: '$size',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('touch Back from a page shows the root, then leaves', (
      tester,
    ) async {
      final container = await pumpSettings(tester, const Size(1194, 834));
      await tapRow(tester, en.settingsSyncTitle);
      final router = container.read(appRouterProvider);
      expect(router.canPop(), isTrue);
      router.pop();
      await tester.pumpAndSettle();
      expect(location(container), AppRoutes.settings);
      expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
      expect(router.canPop(), isFalse);
    });

    testWidgets('rotating 1194x834 <-> 834x1194 keeps the pane and the page', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1194, 834),
        desktop: false,
        location: SettingsPage.playback.location,
      );
      // A page long enough to scroll at both sizes (Sync now fits a tablet).
      expect(indexField(), findsOneWidget);
      final sync = tester.state(find.byType(PlaybackSettingsScreen));
      final scrollable = find
          .descendant(
            of: find.byType(PlaybackSettingsScreen),
            matching: find.byType(Scrollable),
          )
          .first;
      tester.state<ScrollableState>(scrollable).position.jumpTo(40);
      await tester.pump();
      for (final size in const <Size>[Size(834, 1194), Size(1194, 834)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(indexField(), findsOneWidget, reason: '$size');
        expect(tester.state(find.byType(PlaybackSettingsScreen)), same(sync));
        expect(
          tester.state<ScrollableState>(scrollable).position.pixels,
          40,
          reason: '$size',
        );
      }
    });

    testWidgets('Split View 834 -> 678 crosses the gate with the page kept', (
      tester,
    ) async {
      final container = await pumpSettings(
        tester,
        const Size(834, 1194),
        desktop: false,
        location: SettingsPage.sync.location,
      );
      expect(indexField(), findsOneWidget);
      final sync = tester.state(find.byType(SyncSettingsScreen));
      tester.view.physicalSize = const Size(678, 1032);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPaneScope), findsNothing);
      expect(tester.state(find.byType(SyncSettingsScreen)), same(sync));
      container.read(appRouterProvider).pop();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      tester.view.physicalSize = const Size(834, 1194);
      await tester.pumpAndSettle();
      expect(indexField(), findsOneWidget);
      expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
    });

    group('iPad portrait two-pane (G3b)', () {
      for (final size in const <Size>[Size(744, 1133), Size(834, 1194)]) {
        Future<ProviderContainer> pumpIpad(
          WidgetTester tester, {
          String location = AppRoutes.settings,
          double textScale = 1,
        }) => pumpSettings(
          tester,
          size,
          desktop: false,
          location: location,
          textScale: textScale,
        );

        testWidgets('$size: index and Playback side by side, no back arrow', (
          tester,
        ) async {
          await pumpIpad(tester);
          expect(indexField(), findsOneWidget);
          expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
          expectSelected(en.settingsPlaybackTitle);
          expect(
            find.descendant(
              of: find.byType(PlaybackSettingsScreen),
              matching: find.byTooltip('Back'),
            ),
            findsNothing,
            reason: 'first-level page in the pane',
          );
          final body = tester.getRect(find.byType(SettingsPaneScope));
          expect(body.width, size.width, reason: 'no rail, no gutter');
          final scope = tester.widget<SettingsPaneScope>(
            find.byType(SettingsPaneScope),
          );
          expect(scope.pageColumn, body.width - 376);
          expect(scope.previewColumn, isNull);
          final index = fieldRect(tester);
          expect(index.left, body.left + kSettingsPaneTouchGutter);
          expect(
            tester.getTopLeft(find.byType(PlaybackSettingsScreen)).dx,
            index.right + kSettingsPaneTouchGutter,
          );
          expect(find.byType(SettingsColumns), findsNothing);
          expect(tester.takeException(), isNull);
        });

        testWidgets('$size: Shape keeps its back arrow, band and tabs', (
          tester,
        ) async {
          await pumpIpad(tester, location: AppearancePage.shape.location);
          expect(find.byType(SettingsPaneScope), findsOneWidget);
          final bar = find.descendant(
            of: find.byType(AppBar),
            matching: find.text(en.appearanceShapeTitle),
          );
          expect(bar, findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(AppBar),
              matching: find.byTooltip('Back'),
            ),
            findsOneWidget,
          );
          await tester.scrollUntilVisible(
            row(en.settingsAppearanceTitle),
            200,
            scrollable: find
                .descendant(of: indexList(), matching: find.byType(Scrollable))
                .first,
          );
          expectSelected(en.settingsAppearanceTitle);
          // Band, not a column; the tabs sit above full width options.
          expect(
            find.byKey(const ValueKey('sectionPreviewFrame')),
            findsNothing,
          );
          final band = find.byType(SliverPersistentHeader);
          expect(band, findsOneWidget);
          final tabs = find.byType(TabBar);
          expect(tabs, findsOneWidget);
          final scope = tester.getRect(find.byType(SectionPreviewScrollView));
          expect(tester.getRect(tabs).width, scope.width);
          expect(tester.getRect(tabs).top, greaterThanOrEqualTo(scope.top));
          expect(
            tester.getRect(find.byType(CustomScrollView)).width,
            scope.width,
            reason: 'options use the whole pane page',
          );
          // Tapping a tab jumps to its section (the strip scrolls first).
          final scroll = tester
              .state<ScrollableState>(
                find
                    .descendant(
                      of: find.byType(SectionPreviewScrollView),
                      matching: find.byType(Scrollable),
                    )
                    .first,
              )
              .position;
          expect(scroll.pixels, 0);
          final artist = find.descendant(
            of: tabs,
            matching: find.text(en.appearanceArtistCardShapeLabel),
          );
          await tester.scrollUntilVisible(
            artist,
            100,
            scrollable: find
                .descendant(of: tabs, matching: find.byType(Scrollable))
                .first,
          );
          await tester.tap(artist);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          // A page that fits (834x1194) has nothing to scroll: the tab still
          // selects its section.
          expect(
            scroll.pixels,
            scroll.maxScrollExtent > 0 ? greaterThan(0) : 0,
          );
          expect(tester.widget<TabBar>(tabs).controller!.index, 3);
          expect(tester.takeException(), isNull);
        });

        testWidgets('$size: a search result opens in the pane', (tester) async {
          final container = await pumpIpad(tester);
          await tester.enterText(indexField(), 'replay');
          await tester.pumpAndSettle();
          await tester.tap(
            find
                .descendant(
                  of: indexList(),
                  matching: find.textContaining('ReplayGain'),
                )
                .first,
          );
          await tester.pumpAndSettle();
          expect(location(container), SettingsPage.playback.location);
          expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
          expect(indexField(), findsOneWidget);
        });

        testWidgets('$size: the last index row clears the dock', (
          tester,
        ) async {
          await pumpIpad(tester);
          final scrollable = find
              .descendant(of: indexList(), matching: find.byType(Scrollable))
              .first;
          final position = tester.state<ScrollableState>(scrollable).position;
          position.jumpTo(position.maxScrollExtent);
          await tester.pump();
          final about = tester.getRect(row(en.aboutTitle));
          final dock = find.byType(NavigationBar);
          final floor = dock.evaluate().isEmpty
              ? size.height
              : tester.getTopLeft(dock).dy;
          expect(about.bottom, lessThanOrEqualTo(floor));
          expect(about.top, greaterThan(0));
        });
      }
    });

    testWidgets('golden: Shape in the pane at 834x1194', (tester) async {
      await pumpSettings(
        tester,
        const Size(834, 1194),
        desktop: false,
        location: AppearancePage.shape.location,
      );
      await expectLater(
        find.byKey(const ValueKey<String>('appShellScaffold')),
        matchesGoldenFile('goldens/settings_ipad_portrait_834.png'),
      );
    });

    group('native desktop panel (G3b)', () {
      Rect body(WidgetTester tester) =>
          tester.getRect(find.byType(SettingsPaneScope));
      Rect bar(WidgetTester tester) =>
          tester.getRect(find.byKey(const ValueKey('desktopSidebarRegion')));
      Finder optionText() =>
          find.text(en.playbackSettingsQueueSectionTitle).first;
      Finder pageTitle() => find
          .descendant(
            of: find.byType(AppBar),
            matching: find.text(en.settingsPlaybackTitle),
          )
          .first;

      void expectFlush(WidgetTester tester) {
        final panel = fieldRect(tester);
        expect(panel.left, body(tester).left);
        expect(panel.width, kSettingsIndexWidth);
        expect(panel.top, body(tester).top);
        expect(panel.height, body(tester).height);
        expect(tester.getTopLeft(optionText()).dx, panel.right + 48);
        expect(tester.getTopLeft(pageTitle()).dx, panel.right + 48);
      }

      testWidgets('1920 native: panel flush beside the sidebar', (
        tester,
      ) async {
        await pumpSettings(tester, const Size(1920, 1080));
        final panel = fieldRect(tester);
        expect(panel.left, bar(tester).right + 1, reason: '1 px divider');
        expectFlush(tester);
        // The page keeps its place from the panel at every width: no centring.
        for (final size in const <Size>[Size(1280, 800), Size(2560, 1440)]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expectFlush(tester);
        }
      });

      testWidgets('macOS titles start at panel + 48 too (no centring)', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        try {
          await pumpSettings(tester, const Size(1920, 1080));
          expectFlush(tester);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });

      testWidgets('RTL 1920: panel on the right, hairline on its end', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          direction: TextDirection.rtl,
        );
        final panel = fieldRect(tester);
        expect(panel.right, body(tester).right);
        expect(panel.width, kSettingsIndexWidth);
        expect(
          tester.getTopRight(optionText()).dx,
          panel.left - 48,
          reason: 'page text starts 48 from the panel, on its start side',
        );
        expect(tester.getTopRight(pageTitle()).dx, panel.left - 48);
        // The end side is the left edge in RTL.
        final hairline = tester
            .widgetList<DecoratedBox>(
              find.descendant(
                of: find.byType(SettingsPaneScope),
                matching: find.byType(DecoratedBox),
              ),
            )
            .map((d) => d.decoration)
            .whereType<BoxDecoration>()
            .map((d) => d.border)
            .whereType<BorderDirectional>()
            .first;
        expect(hairline.start, BorderSide.none);
        expect(hairline.end.width, 1);
        // Two columns mirror: the first is the right one.
        final queue = tester.getRect(target(SettingsSearchItem.queue));
        final speed = tester.getRect(target(SettingsSearchItem.speedPitch));
        expect(queue.right, greaterThan(speed.right));
        // Sound heads the first column.
        expect(
          speed.top,
          tester.getTopLeft(find.byType(AppearanceHeading).first).dy,
          reason: 'columns start level',
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('golden: Playback in two columns at 1920', (tester) async {
        await pumpSettings(tester, const Size(1920, 1080));
        await expectLater(
          find.byKey(const ValueKey<String>('appShellScaffold')),
          matchesGoldenFile('goldens/settings_native_1920.png'),
        );
      });

      testWidgets('golden: Playback in three columns at 2560', (tester) async {
        await pumpSettings(tester, const Size(2560, 1440));
        await expectLater(
          find.byKey(const ValueKey<String>('appShellScaffold')),
          matchesGoldenFile('goldens/settings_native_2560.png'),
        );
      });

      testWidgets('autohide: panel sits at 73 and the overlay never moves it', (
        tester,
      ) async {
        await pumpSettings(tester, const Size(1920, 1080), autohide: true);
        final closed = fieldRect(tester);
        expect(closed.left, 73);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: const Offset(900, 300));
        await mouse.moveTo(const Offset(30, 300));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pumpAndSettle();
        expect(
          tester
              .getSize(find.byKey(const ValueKey('desktopAutohideRail')))
              .width,
          greaterThan(72),
        );
        expect(fieldRect(tester), closed);
      });

      testWidgets('resizing keeps the page state across 950, 1100 and 2276', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1280, 800),
          location: SettingsPage.playback.location,
        );
        final playback = tester.state(find.byType(PlaybackSettingsScreen));
        for (final size in const <Size>[
          Size(2560, 1440),
          Size(1920, 1080),
          Size(1100, 800),
          Size(960, 720),
          Size(1280, 800),
        ]) {
          tester.view.physicalSize = size;
          await tester.pumpAndSettle();
          expect(
            find.byType(SettingsPaneScope),
            findsOneWidget,
            reason: '$size',
          );
          expect(
            tester.state(find.byType(PlaybackSettingsScreen)),
            same(playback),
            reason: '$size',
          );
        }
        await tester.pump(const Duration(seconds: 10));
      });
    });

    testWidgets('a search result opens in the pane and the query stays', (
      tester,
    ) async {
      final container = await pumpSettings(tester, const Size(1280, 800));
      await tester.enterText(indexField(), 'replay');
      await tester.pumpAndSettle();
      final result = find
          .descendant(
            of: indexList(),
            matching: find.textContaining('ReplayGain'),
          )
          .first;
      await tester.tap(result);
      await tester.pumpAndSettle();
      expect(location(container), SettingsPage.playback.location);
      expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: indexField(),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        'replay',
      );
      // A second result on the page that is already open reveals again.
      await tester.tap(result);
      await tester.pumpAndSettle();
      expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
    });

    // The reveal of one settings row: where it is and whether it is tinted.
    bool isTinted(WidgetTester tester, SettingsSearchItem item) {
      final material = tester.widget<Material>(
        find
            .descendant(of: target(item), matching: find.byType(Material))
            .first,
      );
      return material.color != Colors.transparent;
    }

    void expectRevealedInPane(WidgetTester tester, SettingsSearchItem item) {
      expect(target(item), findsOneWidget);
      final rect = tester.getRect(target(item));
      expect(rect.left, greaterThanOrEqualTo(fieldRect(tester).right));
      expect(rect.top, inInclusiveRange(0, 400));
      expect(isTinted(tester, item), isTrue);
    }

    testWidgets('a focus deep link reveals and tints its row in the pane', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1280, 800),
        location: '${SettingsPage.playback.location}?focus=replayGain',
      );
      expect(indexField(), findsOneWidget);
      expectRevealedInPane(tester, SettingsSearchItem.replayGain);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(isTinted(tester, SettingsSearchItem.replayGain), isFalse);
    });

    // Offstage copies count: a pushed second page would be one.
    Finder playbacks() =>
        find.byType(PlaybackSettingsScreen, skipOffstage: false);

    // The desktop "Lyrics Style" row also matches "lyrics": skip it.
    Future<void> openResult(
      WidgetTester tester,
      String query,
      String title,
    ) async {
      await tester.enterText(indexField(), query);
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: indexList(),
              matching: find.byWidgetPredicate((w) {
                if (w is! Text) return false;
                final text = w.data ?? w.textSpan?.toPlainText() ?? '';
                return text.contains(title) && !text.contains('Style');
              }),
            )
            .first,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('two results in a row on the open page both reveal', (
      tester,
    ) async {
      await pumpSettings(tester, const Size(1280, 800));
      await openResult(tester, 'replay', 'ReplayGain');
      expect(playbacks(), findsOneWidget);
      expectRevealedInPane(tester, SettingsSearchItem.replayGain);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      // The same page is open: the second result still scrolls and tints.
      await openResult(tester, 'lyrics', 'Lyrics');
      expect(playbacks(), findsOneWidget);
      expectRevealedInPane(tester, SettingsSearchItem.lyrics);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets("a new result clears the previous row's tint at once", (
      tester,
    ) async {
      await pumpSettings(tester, const Size(1280, 800));
      await openResult(tester, 'replay', 'ReplayGain');
      expect(isTinted(tester, SettingsSearchItem.replayGain), isTrue);
      // Well inside the 2.5 s tint of the first row.
      await openResult(tester, 'lyrics', 'Lyrics');
      expect(isTinted(tester, SettingsSearchItem.replayGain), isFalse);
      expect(isTinted(tester, SettingsSearchItem.lyrics), isTrue);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('a text scale change keeps a lit row lit', (tester) async {
      await pumpSettings(tester, const Size(1280, 800));
      await openResult(tester, 'replay', 'ReplayGain');
      expect(isTinted(tester, SettingsSearchItem.replayGain), isTrue);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pump();
      expect(isTinted(tester, SettingsSearchItem.replayGain), isTrue);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    group('pane title bar when content scrolls under it', () {
      // The Playback page's own AppBar, and its page scrolled by [dy].
      Material bar(WidgetTester tester) => tester.widget<Material>(
        find
            .descendant(
              of: find.byType(AppBar),
              matching: find.byType(Material),
            )
            .first,
      );
      Future<void> scrollPlayback(WidgetTester tester) async {
        await tester.drag(
          find
              .descendant(
                of: find.byType(PlaybackSettingsScreen),
                matching: find.byType(Scrollable),
              )
              .first,
          const Offset(0, -400),
        );
        await tester.pumpAndSettle();
      }

      testWidgets('desktop pane: one colour, a hairline only when scrolled', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1280, 800),
          location: SettingsPage.playback.location,
        );
        final outline = Theme.of(tester.element(find.byType(AppBar).first))
            .colorScheme
            .outlineVariant;
        final titleX = tester
            .getTopLeft(
              find
                  .descendant(
                    of: find.byType(AppBar),
                    matching: find.byType(Text),
                  )
                  .first,
            )
            .dx;
        // The heading's own text, inside its 16 gutter.
        final optionX = tester
            .getTopLeft(
              find
                  .descendant(
                    of: target(SettingsSearchItem.replayGain),
                    matching: find.byType(Text),
                  )
                  .first,
            )
            .dx;
        final rest = bar(tester);
        expect(rest.elevation, 0, reason: 'no hairline at rest');
        await scrollPlayback(tester);
        final scrolled = bar(tester);
        expect(scrolled.color, rest.color, reason: 'no scrolled-under tint');
        expect(scrolled.elevation, greaterThan(0), reason: 'hairline');
        expect(scrolled.shadowColor, outline);
        expect(scrolled.surfaceTintColor, Colors.transparent);
        // Geometry is untouched: the title starts where the options do.
        final titleAfter = tester
            .getTopLeft(
              find
                  .descendant(
                    of: find.byType(AppBar),
                    matching: find.byType(Text),
                  )
                  .first,
            )
            .dx;
        expect(titleAfter, titleX);
        expect(titleX, optionX, reason: 'panel + 48');
        await tester.pump(const Duration(seconds: 10));
      });

      for (final (name, size, desktop) in <(String, Size, bool)>[
        ('phone 390', const Size(390, 844), false),
        ('tablet touch pane 1194', const Size(1194, 834), false),
        ('desktop single pane 900', const Size(900, 800), true),
      ]) {
        testWidgets('$name keeps the scrolled-under tint', (tester) async {
          await pumpSettings(
            tester,
            size,
            desktop: desktop,
            location: SettingsPage.playback.location,
          );
          final rest = bar(tester).color;
          await scrollPlayback(tester);
          expect(bar(tester).color, isNot(rest));
          await tester.pump(const Duration(seconds: 10));
        });
      }
    });

    group('two-column long pages (G3c)', () {
      // Each column of a split page is its own focus group.
      int groups(WidgetTester tester) => tester
          .widgetList(
            find.descendant(
              of: find.byType(SettingsColumns),
              matching: find.byWidgetPredicate(
                (w) => w is FocusTraversalGroup && w.child is Column,
              ),
            ),
          )
          .length;

      // Two pumpSettings in one test leave a timer pending: resize instead.
      Future<void> widen(WidgetTester tester) async {
        tester.view.physicalSize = const Size(1920, 1080);
        await tester.pumpAndSettle();
      }

      testWidgets('Playback is two columns from a 1100 page column', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1280, 800),
          location: SettingsPage.playback.location,
        );
        expect(find.byType(SettingsColumns), findsNothing);
        final narrowLeft = tester.getTopLeft(
          target(SettingsSearchItem.replayGain),
        );
        expect(
          tester.getTopLeft(target(SettingsSearchItem.speedPitch)).dx,
          narrowLeft.dx,
          reason: 'one column at 1280',
        );

        await widen(tester);
        expect(find.byType(SettingsColumns), findsOneWidget);
        expect(groups(tester), 2);
        final left = tester.getRect(target(SettingsSearchItem.queue));
        final right = tester.getRect(target(SettingsSearchItem.speedPitch));
        expect(right.left, greaterThan(left.right));
        // Sound heads the first column.
        expect(
          right.top,
          tester.getTopLeft(find.byType(AppearanceHeading).first).dy,
          reason: 'columns start level',
        );
        expect(
          tester.getTopLeft(target(SettingsSearchItem.replayGain)).dx,
          left.left,
          reason: 'ReplayGain stays in the left column',
        );
      });

      testWidgets('a focus reveal reaches the right column', (tester) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: '${SettingsPage.playback.location}?focus=streamingQuality',
        );
        expectRevealedInPane(tester, SettingsSearchItem.streamingQuality);
        expect(
          tester.getTopLeft(target(SettingsSearchItem.streamingQuality)).dx,
          greaterThan(tester.getTopLeft(target(SettingsSearchItem.queue)).dx),
        );
      });

      // The scrollable of the page inside its SettingsPageWidth.
      Rect pageRect(WidgetTester tester) => tester.getRect(
        find
            .descendant(
              of: find.byType(SettingsPageWidth),
              matching: find.byType(Scrollable),
            )
            .first,
      );

      for (final page in <SettingsPage>[
        SettingsPage.playback,
        SettingsPage.integrations,
        SettingsPage.sync,
        SettingsPage.cache,
      ]) {
        testWidgets('${page.name} splits at 1920 and not at 1280', (
          tester,
        ) async {
          await pumpSettings(
            tester,
            const Size(1280, 800),
            location: page.location,
          );
          expect(find.byType(SettingsColumns), findsNothing);
          await widen(tester);
          expect(find.byType(SettingsColumns), findsOneWidget);
          expect(groups(tester), 2);
          expect(tester.takeException(), isNull);
          // The split page takes the whole page column, in even halves.
          final pc = tester
              .widget<SettingsPaneScope>(find.byType(SettingsPaneScope))
              .pageColumn;
          final page0 = pageRect(tester);
          expect(page0.width, closeTo(pc, 1), reason: 'fills the column');
          final cols = tester.getRect(find.byType(SettingsColumns));
          final rects = find
              .descendant(
                of: find.byType(SettingsColumns),
                matching: find.byWidgetPredicate(
                  (w) => w is FocusTraversalGroup && w.child is Column,
                ),
              )
              .evaluate()
              .map((e) => tester.getRect(find.byWidget(e.widget)))
              .toList();
          // Fixed 560 boxes, 48 apart, start-aligned; slack on the end side.
          expect(rects.length, 2);
          expect(rects[0].width, kSettingsColumnWidth);
          expect(rects[1].width, kSettingsColumnWidth);
          expect(rects[1].left - rects[0].right, kSettingsColumnGap);
          expect(rects[0].left, cols.left);
          expect(rects[1].right, lessThanOrEqualTo(cols.right));
          // Some pages hold a short timer (probes, reveal tint).
          await tester.pump(const Duration(seconds: 10));
        });
      }

      // G3c: the page area decides the count (Integrations gets three at
      // 2560 like Playback). Heights here are Ahem, not real fonts, so the
      // 1.3 x mean gate only catches gross imbalance; the real-font balance
      // is checked in the runtime pass.
      for (final (page, size, count) in <(SettingsPage, Size, int)>[
        (SettingsPage.playback, const Size(1920, 1080), 2),
        (SettingsPage.playback, const Size(2560, 1440), 3),
        (SettingsPage.integrations, const Size(1920, 1080), 2),
        // Integrations has only two even halves, so it stays at two columns.
        (SettingsPage.integrations, const Size(2560, 1440), 2),
      ]) {
        testWidgets('${page.name} columns balance at ${size.width.toInt()}', (
          tester,
        ) async {
          await pumpSettings(tester, size, location: page.location);
          final heights = find
              .descendant(
                of: find.byType(SettingsColumns),
                matching: find.byWidgetPredicate(
                  (w) => w is FocusTraversalGroup && w.child is Column,
                ),
              )
              .evaluate()
              .map((e) => tester.getSize(find.byWidget(e.widget)).height)
              .toList();
          expect(heights.length, count, reason: '$heights');
          final mean = heights.reduce((a, b) => a + b) / heights.length;
          expect(
            heights.reduce((a, b) => a > b ? a : b),
            lessThanOrEqualTo(1.3 * mean),
            reason: '$heights',
          );
          await tester.pump(const Duration(seconds: 10));
        });
      }

      // Reset starts with a heading, not a rule, and its rows stay inside the
      // column.
      testWidgets('Storage & Cache rows stay inside the column, with no rule', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1280, 800),
          location: SettingsPage.cache.location,
        );
        await widen(tester);
        final rows = tester.getRect(
          find.byKey(const ValueKey('deleteAllPresets')),
        );
        expect(rows.width, lessThanOrEqualTo(kSettingsColumnWidth));
        expect(
          find.descendant(
            of: find.byType(SettingsColumns),
            matching: find.byType(Divider),
          ),
          findsNothing,
        );
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets('Server splits into two columns at 1920 (F4)', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: SettingsPage.server.location,
        );
        expect(find.byType(SettingsColumns), findsOneWidget);
        // The identity block (name, Test Connection, addresses) is the target.
        final card = tester.getRect(
          target(SettingsSearchItem.serverConnection),
        );
        expect(card.width, lessThanOrEqualTo(kSettingsColumnWidth));
        // Account starts the second column.
        expect(
          tester.getTopLeft(find.text(en.serverSettingsAccountSection)).dx,
          greaterThanOrEqualTo(card.left + kSettingsColumnWidth),
        );
        final button = tester.getRect(
          find.ancestor(
            of: find.text(en.serverSettingsTestConnection),
            matching: find.byType(FilledButton),
          ),
        );
        expect(button.left, greaterThanOrEqualTo(card.left));
        expect(button.right, lessThanOrEqualTo(card.right));
        expect(button.bottom, lessThan(card.bottom));
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets(
        'single-column pages keep the 720 measure at 1920 (Downloads has its own 1200)',
        (tester) async {
          await pumpSettings(
            tester,
            const Size(1920, 1080),
            location: SettingsPage.interface.location,
          );
          void expectMeasure() {
            expect(
              pageRect(tester).width,
              lessThanOrEqualTo(kSettingsPageMeasure),
            );
            expect(
              pageRect(tester).left,
              tester.getTopLeft(find.byType(SettingsPageWidth)).dx,
            );
          }

          expectMeasure();
          await tester.pump(const Duration(seconds: 10));
        },
      );

      for (final (name, size, desktop) in <(String, Size, bool)>[
        ('desktop 1000', const Size(1000, 800), true),
        ('touch 1194', const Size(1194, 834), false),
      ]) {
        for (final page in <SettingsPage>[
          SettingsPage.playback,
          SettingsPage.cache,
        ]) {
          testWidgets('${page.name} keeps the 720 measure at $name', (
            tester,
          ) async {
            await pumpSettings(
              tester,
              size,
              desktop: desktop,
              location: page.location,
            );
            expect(find.byType(SettingsColumns), findsNothing);
            final r = pageRect(tester);
            expect(r.width, lessThanOrEqualTo(kSettingsPageMeasure));
            expect(
              r.left,
              tester.getTopLeft(find.byType(SettingsPageWidth)).dx,
            );
            await tester.pump(const Duration(seconds: 10));
          });
        }
      }

      testWidgets('Playback at 1920 and 2.0x text does not overflow', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: SettingsPage.playback.location,
        );
        expect(find.byType(SettingsColumns), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Tab goes index, then the left column, then the right', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: SettingsPage.playback.location,
        );
        final index = fieldRect(tester);
        final page = tester.getRect(find.byType(PlaybackSettingsScreen));
        final middle = page.left + page.width / 2;
        String zone() {
          final focus = FocusManager.instance.primaryFocus;
          final box = focus?.context?.findRenderObject();
          if (box is! RenderBox || !box.hasSize) return 'out';
          final x = box.localToGlobal(box.size.center(Offset.zero)).dx;
          if (x >= index.left && x <= index.right) return 'index';
          if (x < page.left || x > page.right) return 'out';
          return x < middle ? 'left' : 'right';
        }

        tester
            .widget<EditableText>(
              find.descendant(
                of: indexField(),
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .requestFocus();
        await tester.pump();
        final seen = <String>[zone()];
        for (var i = 0; i < 120; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          final z = zone();
          if (z == 'out') break;
          if (z != seen.last) seen.add(z);
        }
        // The page group then wraps within itself; it never goes back.
        expect(seen.take(3), <String>['index', 'left', 'right']);
        expect(seen, isNot(contains('out')));
        expect(seen.skip(1), isNot(contains('index')));
      });

      List<Rect> columnRects(WidgetTester tester) => find
          .descendant(
            of: find.byType(SettingsColumns),
            matching: find.byWidgetPredicate(
              (w) => w is FocusTraversalGroup && w.child is Column,
            ),
          )
          .evaluate()
          .map((e) => tester.getRect(find.byWidget(e.widget)))
          .toList();

      testWidgets('Playback at 2560 is three 560 columns', (tester) async {
        await pumpSettings(
          tester,
          const Size(2560, 1440),
          location: SettingsPage.playback.location,
        );
        expect(groups(tester), 3);
        final cols = columnRects(tester);
        for (final r in cols) {
          expect(r.width, kSettingsColumnWidth);
        }
        expect(cols[1].left - cols[0].right, kSettingsColumnGap);
        expect(cols[2].left - cols[1].right, kSettingsColumnGap);
        expect(cols[0].left, tester.getRect(find.byType(SettingsColumns)).left);
        // Queue | Volume | Streaming head the three columns.
        expect(
          tester.getTopLeft(target(SettingsSearchItem.queue)).dx,
          cols[0].left,
        );
        expect(
          tester.getTopLeft(target(SettingsSearchItem.replayGain)).dx,
          cols[1].left,
        );
        expect(
          tester.getTopLeft(target(SettingsSearchItem.streamingQuality)).dx,
          cols[2].left,
        );
        await tester.pump(const Duration(seconds: 10));
      });

      // A section header drops its 24 top padding only where it starts a
      // column; one lower in a column keeps it (Speed & Pitch under Volume).
      for (final size in const <Size>[Size(1920, 1080), Size(2560, 1440)]) {
        testWidgets('Playback headers are flush only at a column head at '
            '${size.width.toInt()}', (tester) async {
          await pumpSettings(
            tester,
            size,
            location: SettingsPage.playback.location,
          );
          final cols = columnRects(tester);
          final headers = tester
              .widgetList<AppearanceHeading>(
                find.descendant(
                  of: find.byType(SettingsColumns),
                  matching: find.byType(AppearanceHeading),
                ),
              )
              .toList();
          var heads = 0;
          for (final col in cols) {
            final inCol = <(Rect, AppearanceHeading)>[
              for (final h in headers)
                if (col.contains(tester.getTopLeft(find.byWidget(h))))
                  (tester.getRect(find.byWidget(h)), h),
            ]..sort((a, b) => a.$1.top.compareTo(b.$1.top));
            expect(inCol.length, greaterThan(1));
            for (final (i, (rect, h)) in inCol.indexed) {
              final top = h.topPadding ?? kAppearanceHeadingTop;
              expect(
                top,
                i == 0 ? 0 : kAppearanceHeadingTop,
                reason: '${h.title} in a column',
              );
              if (i == 0) {
                heads++;
                expect(rect.top, col.top, reason: '${h.title} heads a column');
              }
            }
          }
          expect(heads, cols.length);
          await tester.pump(const Duration(seconds: 10));
        });
      }

      testWidgets('a focus reveal reaches the third column at 2560', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(2560, 1440),
          location: '${SettingsPage.playback.location}?focus=streamingQuality',
        );
        expectRevealedInPane(tester, SettingsSearchItem.streamingQuality);
        expect(
          tester.getTopLeft(target(SettingsSearchItem.streamingQuality)).dx,
          columnRects(tester)[2].left,
        );
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      });

      testWidgets('Tab goes index, then column 1, 2 and 3 at 2560', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(2560, 1440),
          location: SettingsPage.playback.location,
        );
        final index = fieldRect(tester);
        final cols = columnRects(tester);
        String zone() {
          final focus = FocusManager.instance.primaryFocus;
          final box = focus?.context?.findRenderObject();
          if (box is! RenderBox || !box.hasSize) return 'out';
          final x = box.localToGlobal(box.size.center(Offset.zero)).dx;
          if (x >= index.left && x <= index.right) return 'index';
          for (var i = 0; i < cols.length; i++) {
            if (x >= cols[i].left && x <= cols[i].right) return 'col$i';
          }
          return 'out';
        }

        tester
            .widget<EditableText>(
              find.descendant(
                of: indexField(),
                matching: find.byType(EditableText),
              ),
            )
            .focusNode
            .requestFocus();
        await tester.pump();
        final seen = <String>[zone()];
        for (var i = 0; i < 160; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          final z = zone();
          if (z == 'out') break;
          if (z != seen.last) seen.add(z);
        }
        expect(seen.take(4), <String>['index', 'col0', 'col1', 'col2']);
        expect(seen, isNot(contains('out')));
        await tester.pump(const Duration(seconds: 10));
      });
    });

    // The shell has its own Back button; only the pane's pages count.
    final backArrow = find.descendant(
      of: find.byType(SettingsPaneScope),
      matching: find.byTooltip('Back'),
    );

    testWidgets('first-level pages leave out the back arrow in the pane', (
      tester,
    ) async {
      await pumpSettings(tester, const Size(1280, 800));
      for (final title in <String>[
        en.settingsSyncTitle,
        en.settingsServerTitle,
        en.settingsPlaybackTitle,
        en.aboutTitle,
        en.settingsInterfaceTitle,
        en.settingsAppearanceTitle,
      ]) {
        await tapRow(tester, title);
        expect(backArrow, findsNothing, reason: title);
      }
      // A second-level page keeps its arrow.
      await tester.tap(find.text(en.appearanceShapeTitle));
      await tester.pumpAndSettle();
      expect(backArrow, findsOneWidget);
    });

    testWidgets('the Equalizer keeps its back arrow in the pane', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1280, 800),
        extra: <Override>[
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(FakeEqController.new),
        ],
        location: SettingsPage.equalizer.location,
        textScale: ahemEqScale,
      );
      expect(find.byType(EqualizerScreen), findsOneWidget);
      expect(backArrow, findsOneWidget);
    });

    testWidgets('a single-column page is 720 wide, left-aligned in the pane', (
      tester,
    ) async {
      // Desktop splits into two columns once the pane fits two 560 columns
      // (about 1750 wide); at 1600 it is still one column.
      await pumpSettings(
        tester,
        const Size(1600, 1000),
        location: SettingsPage.desktop.location,
      );
      final list = tester.getRect(
        find
            .descendant(
              of: find.byType(DesktopSettingsScreen),
              matching: find.byType(ListView),
            )
            .first,
      );
      expect(list.width, 720);
      expect(
        list.left,
        fieldRect(tester).right + kSettingsPaneInset,
        reason: 'starts at the navigator edge, 24 from the panel',
      );
    });

    group('Appearance > Shape preview', () {
      Finder column() => find.byKey(const ValueKey('sectionPreviewFrame'));

      testWidgets('is a 360 column beside the options at 1920', (tester) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: AppearancePage.shape.location,
        );
        expect(find.byType(SliverPersistentHeader), findsNothing);
        final frame = tester.getRect(column());
        final scroll = tester.getRect(find.byType(SectionPreviewScrollView));
        expect(frame.width, kSettingsPreviewColumnMax);
        expect(
          frame.top,
          tester.getTopLeft(find.text(en.appearanceCornerStyleLabel).first).dy,
          reason: 'top of the first option row, not of the scroll view',
        );
        expect(frame.top, scroll.top + kSectionPreviewColumnTop);
        final options = tester.getRect(find.byType(CustomScrollView));
        expect(options.width, kSettingsPageMeasure);
        // The options keep a gutter inside their box: the visible edge is the
        // rightmost control inside it.
        final controls = find.descendant(
          of: find.byType(CustomScrollView),
          matching: find.byWidgetPredicate((w) => w is RenderObjectWidget),
        );
        var visibleRight = options.left;
        for (final element in controls.evaluate()) {
          final box = element.renderObject;
          if (box is! RenderBox || !box.hasSize || box.size.isEmpty) continue;
          final right = box.localToGlobal(Offset.zero).dx + box.size.width;
          if (right < options.right) {
            visibleRight = math.max(visibleRight, right);
          }
        }
        // LTR only: visibleRight is the options' rightmost control edge.
        expect(visibleRight, greaterThan(options.right - NavisSpace.md - 1));
        expect(
          frame.left - visibleRight,
          kSettingsPaneGap,
          reason: 'the visible gap between options and preview is 32',
        );
        expect(frame.right, lessThan(scroll.right), reason: 'slack on the end');
      });

      testWidgets('column follows the scroll, headings counted from 0', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1920, 520),
          location: AppearancePage.shape.location,
        );
        Finder label(String section) => find.descendant(
          of: column(),
          matching: find.text(en.appearancePreviewLabel(section)),
        );
        expect(label(en.appearanceCornerStyleLabel), findsOneWidget);
        final position = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: find.byType(SectionPreviewScrollView),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        expect(position.maxScrollExtent, greaterThan(0));
        position.jumpTo(position.maxScrollExtent);
        // The flat surfaces stage animates forever: no pumpAndSettle.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(label(en.appearanceCornerStyleLabel), findsNothing);
        expect(find.textContaining('Preview ·'), findsWidgets);
      });

      // The frame's labels at the scroll position (the frame is the column
      // or the pinned band): one, or two while a section pushes the next in.
      List<String> shownSections() {
        final sections = <String>[
          en.appearanceCornerStyleLabel,
          en.appearanceNpArtShapeLabel,
          en.appearanceCoverArtShapeSubLabel,
          en.appearanceArtistCardShapeLabel,
          en.appearanceFlatSurfacesLabel,
        ];
        return <String>[
          for (final section in sections)
            if (find
                .text(en.appearancePreviewLabel(section))
                .evaluate()
                .isNotEmpty)
              section,
        ];
      }

      ScrollPosition optionsScroll(WidgetTester tester) => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(SectionPreviewScrollView),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;

      // The flat surfaces stage animates forever: no pumpAndSettle.
      Future<void> jumpTo(WidgetTester tester, double offset) async {
        optionsScroll(tester).jumpTo(offset);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      // The stage must not show over the title bar above the band.
      testWidgets('the band clips its stage to the band rect at 960', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(960, 800),
          location: AppearancePage.shape.location,
        );
        final band = tester.getRect(
          find
              .descendant(
                of: find.byType(SliverPersistentHeader),
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        final clip = find.ancestor(
          of: find.byType(ShapesPreviewStage),
          matching: find.byType(ClipRRect),
        );
        expect(clip, findsOneWidget);
        expect(tester.getRect(clip), band);
      });

      // Heading k's offset from layout. Mid-scroll, so every section is built.
      Future<List<double>> headingOffsets(WidgetTester tester) async {
        final max = optionsScroll(tester).maxScrollExtent;
        // Slivers are lazy: the first ones are built at 0, the last at max.
        final tops = List<double>.filled(5, double.nan);
        for (final at in <double>[0, max]) {
          await jumpTo(tester, at);
          final built = find
              .descendant(
                of: find.byType(SectionPreviewScrollView),
                matching: find.byType(SliverToBoxAdapter),
              )
              .evaluate()
              .map(
                (e) => tester
                    .getTopLeft(
                      find
                          .descendant(
                            of: find.byWidget(e.widget),
                            matching: find.byType(Column),
                          )
                          .first,
                    )
                    .dy,
              )
              .toList();
          final first = at == 0 ? 0 : 5 - built.length;
          for (var i = 0; i < built.length; i++) {
            tops[first + i] = built[i] + at;
          }
        }
        await jumpTo(tester, 0);
        expect(tops.any((t) => t.isNaN), isFalse);
        return <double>[for (final t in tops) t - tops.first];
      }

      testWidgets('1280x800 is the band; the end shows Flat Surfaces', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1280, 800),
          location: AppearancePage.shape.location,
        );
        expect(column(), findsNothing);
        expect(find.byType(SliverPersistentHeader), findsOneWidget);
        final max = optionsScroll(tester).maxScrollExtent;
        expect(max, greaterThan(0));
        final headings = await headingOffsets(tester);
        final sections = <String>[
          en.appearanceCornerStyleLabel,
          en.appearanceNpArtShapeLabel,
          en.appearanceCoverArtShapeSubLabel,
          en.appearanceArtistCardShapeLabel,
          en.appearanceFlatSurfacesLabel,
        ];
        // Each heading on the band line shows its section, down to the end.
        for (var i = 0; i < 4; i++) {
          if (headings[i] >= max - 1) break;
          await jumpTo(tester, headings[i]);
          expect(shownSections(), <String>[sections[i]], reason: 'heading $i');
        }
        await jumpTo(tester, max);
        expect(shownSections(), <String>[en.appearanceFlatSurfacesLabel]);
        expect(find.byType(FlatPreviewStage), findsOneWidget);
        expect(tester.widget<TabBar>(find.byType(TabBar)).controller!.index, 4);
      });

      testWidgets('1280x800 tabs: tapping one jumps to its section', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1280, 800),
          location: AppearancePage.shape.location,
        );
        final tabs = find.byType(TabBar);
        expect(tabs, findsOneWidget);
        expect(tester.getRect(tabs).height, greaterThanOrEqualTo(48));
        final max = optionsScroll(tester).maxScrollExtent;
        expect(max, greaterThan(0));
        final headings = await headingOffsets(tester);
        // The test font is wide: the strip scrolls to the tab first.
        final artist = find.descendant(
          of: tabs,
          matching: find.text(en.appearanceArtistCardShapeLabel),
        );
        await tester.scrollUntilVisible(
          artist,
          100,
          scrollable: find
              .descendant(of: tabs, matching: find.byType(Scrollable))
              .first,
        );
        await tester.tap(artist);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(
          optionsScroll(tester).pixels,
          closeTo(headings[3] < max ? headings[3] : max, 0.5),
        );
        expect(tester.widget<TabBar>(tabs).controller!.index, 3);
        expect(shownSections(), <String>[en.appearanceArtistCardShapeLabel]);
      });

      testWidgets('1920x1080: the frame has the section list under it', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: AppearancePage.shape.location,
        );
        expect(find.byType(TabBar), findsNothing);
        final frame = tester.getRect(column());
        expect(frame.height, kSettingsPreviewColumnHeight);
        Finder row(int i) => find.byKey(ValueKey<String>('sectionIndicator$i'));
        for (var i = 0; i < 5; i++) {
          final r = tester.getRect(row(i));
          expect(r.width, frame.width);
          expect(r.height, 32);
          expect(
            r.top,
            i == 0
                ? frame.bottom + 16
                : closeTo(tester.getRect(row(i - 1)).bottom, 0.5),
          );
        }
        expect(optionsScroll(tester).maxScrollExtent, 0);
        await tester.tap(row(4));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(shownSections(), <String>[en.appearanceFlatSurfacesLabel]);
        expect(optionsScroll(tester).pixels, 0);
      });

      testWidgets('1920x1080: a touch in a page that does not scroll holds', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: AppearancePage.shape.location,
        );
        expect(optionsScroll(tester).maxScrollExtent, 0);
        expect(shownSections(), <String>[en.appearanceCornerStyleLabel]);
        final gesture = await tester.startGesture(
          tester.getCenter(find.text(en.appearanceFlatSurfacesLabel).first),
        );
        await tester.pump();
        expect(shownSections(), <String>[en.appearanceFlatSurfacesLabel]);
        await gesture.cancel();
      });

      testWidgets('a scroll clears a touch hold; a touch elsewhere does not '
          'steal the stage', (tester) async {
        await pumpSettings(
          tester,
          const Size(1920, 520),
          location: AppearancePage.shape.location,
        );
        expect(optionsScroll(tester).maxScrollExtent, greaterThan(0));
        // Section 1 is not the active one on a scrolling page: no hold.
        var gesture = await tester.startGesture(
          tester.getCenter(find.text(en.appearanceNpArtShapeLabel).first),
        );
        await tester.pump();
        expect(shownSections(), <String>[en.appearanceCornerStyleLabel]);
        await gesture.cancel();
        // The active section's touch holds it through a scroll-less change...
        gesture = await tester.startGesture(
          tester.getCenter(find.text(en.appearanceCornerStyleLabel).first),
        );
        await tester.pump();
        await gesture.cancel();
        expect(shownSections(), <String>[en.appearanceCornerStyleLabel]);
        // ...and any scroll hands the choice back to the scroll rule.
        await jumpTo(tester, optionsScroll(tester).maxScrollExtent);
        expect(shownSections(), <String>[en.appearanceFlatSurfacesLabel]);
      });

      testWidgets('is the pinned band above the options at 960', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          const Size(960, 720),
          location: AppearancePage.shape.location,
        );
        expect(column(), findsNothing);
        expect(find.byType(SliverPersistentHeader), findsOneWidget);
      });
    });

    testWidgets('a choice popover open on the page closes before the index '
        'changes the page', (tester) async {
      final container = await pumpSettings(
        tester,
        const Size(1280, 800),
        location: SettingsPage.playback.location,
      );
      await tester.tap(find.byKey(const ValueKey('playbackSettingsQueueEnd')));
      await tester.pumpAndSettle();
      expect(find.byType(RadioListTile<bool>), findsWidgets);
      // The popover's barrier takes the first tap and closes it.
      await tapRow(tester, en.settingsSyncTitle);
      expect(find.byType(RadioListTile<bool>), findsNothing);
      await tapRow(tester, en.settingsSyncTitle);
      expect(location(container), SettingsPage.sync.location);
    });

    testWidgets('a choice popover opened from a page lands inside the pane', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1280, 800),
        location: SettingsPage.playback.location,
      );
      await tester.tap(find.byKey(const ValueKey('playbackSettingsQueueEnd')));
      await tester.pumpAndSettle();
      final pane = tester.getRect(find.byType(PlaybackSettingsScreen));
      final item = tester.getRect(find.byType(RadioListTile<bool>).last);
      expect(pane.contains(item.topLeft), isTrue);
      expect(pane.contains(item.bottomRight), isTrue);
    });

    testWidgets('leaving the Equalizer through the index persists its edits', (
      tester,
    ) async {
      final eq = FakeEqController();
      final container = await pumpSettings(
        tester,
        const Size(1280, 800),
        extra: <Override>[
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(() => eq),
        ],
        location: SettingsPage.equalizer.location,
        textScale: ahemEqScale,
      );
      expect(find.byType(EqualizerScreen), findsOneWidget);
      eq.calls.clear();
      await tapRow(tester, en.settingsSyncTitle);
      expect(eq.calls, contains('flush'));
      expect(location(container), SettingsPage.sync.location);
      expect(find.byType(EqualizerScreen), findsNothing);
    });

    testWidgets('cast device settings open in the pane and from another tab', (
      tester,
    ) async {
      final container = await pumpSettings(
        tester,
        const Size(1280, 800),
        extra: <Override>[castingEnabledProvider.overrideWithValue(true)],
      );
      final router = container.read(appRouterProvider);
      // From inside Settings: in the pane, the Playback row stays selected.
      unawaited(router.push<void>(AppRoutes.castDeviceSettings('dev-1')));
      await tester.pumpAndSettle();
      expect(find.byType(CastDeviceSettingsScreen), findsOneWidget);
      expectSelected(en.settingsPlaybackTitle);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(CastDeviceSettingsScreen), findsNothing);

      // From another tab, with Settings already mounted: a full-width page
      // over that tab (a second pane navigator would duplicate its key), and
      // Back returns to the tab.
      router.go(AppRoutes.home);
      await tester.pumpAndSettle();
      unawaited(router.push<void>(AppRoutes.castDeviceSettings('dev-1')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(CastDeviceSettingsScreen), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      expect(location(container), AppRoutes.home);
      expect(find.byType(CastDeviceSettingsScreen), findsNothing);
    });

    testWidgets('a result on the Playback page that is open adds no copy', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1280, 800),
        location: SettingsPage.playback.location,
      );
      expect(playbacks(), findsOneWidget);
      await tester.enterText(indexField(), 'replay');
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: indexList(),
              matching: find.textContaining('ReplayGain'),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(playbacks(), findsOneWidget);
      expectRevealedInPane(tester, SettingsSearchItem.replayGain);
    });

    testWidgets('tapping the selected row does not navigate', (tester) async {
      final container = await pumpSettings(tester, const Size(1280, 800));
      final router = container.read(appRouterProvider);
      expect(location(container), AppRoutes.settings);
      await tapRow(tester, en.settingsPlaybackTitle);
      expect(location(container), AppRoutes.settings);
      expect(router.canPop(), isFalse);

      await tapRow(tester, en.settingsSyncTitle);
      final stack = router.routerDelegate.currentConfiguration.matches.length;
      await tapRow(tester, en.settingsSyncTitle);
      expect(router.routerDelegate.currentConfiguration.matches.length, stack);
      expect(location(container), SettingsPage.sync.location);
    });

    testWidgets('the index is not built until Settings is opened', (
      tester,
    ) async {
      final container = await pumpSettings(
        tester,
        const Size(1280, 800),
        location: AppRoutes.home,
      );
      expect(find.byType(SettingsPaneScope, skipOffstage: false), findsNothing);
      expect(find.byType(ListFilterField, skipOffstage: false), findsNothing);
      container.read(appRouterProvider).go(AppRoutes.settings);
      await tester.pumpAndSettle();
      expect(indexField(), findsOneWidget);
    });

    group('Appearance > Shape across the band and column modes', () {
      Future<void> resize(WidgetTester tester, Size size) async {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$size');
        expect(find.byType(SectionPreviewScrollView), findsOneWidget);
      }

      testWidgets('1920 -> 1063 -> 1920 keeps one scroll view', (tester) async {
        await pumpSettings(
          tester,
          const Size(1920, 1080),
          location: AppearancePage.shape.location,
        );
        await resize(tester, const Size(1063, 800));
        await resize(tester, const Size(1920, 1080));
      });

      // 960 -> 1920 would also widen the sidebar from its icon rail, whose
      // header overflows mid-animation (not Settings): start with the full one.
      testWidgets('1100 -> 1920 keeps one scroll view', (tester) async {
        await pumpSettings(
          tester,
          const Size(1100, 720),
          location: AppearancePage.shape.location,
        );
        await resize(tester, const Size(1920, 1080));
      });
    });

    group('text at 2.0 in every Settings page', () {
      for (final (size, desktop) in <(Size, bool)>[
        (const Size(950, 800), true),
        (const Size(1100, 800), true),
        (const Size(1280, 800), true),
        (const Size(2560, 1440), true),
        (const Size(744, 1133), false),
        (const Size(834, 1194), false),
      ]) {
        testWidgets('has no overflow at $size', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final container = await pumpSettings(
            tester,
            size,
            desktop: desktop,
            extra: <Override>[
              eqCapabilitiesProvider.overrideWithValue(
                EqCapabilities.available,
              ),
              equalizerProvider.overrideWith(FakeEqController.new),
              castingEnabledProvider.overrideWithValue(true),
            ],
          );
          // The text of a layout error names the widget that overflowed.
          String? thrown() => switch (tester.takeException()) {
            null => null,
            final FlutterError e => e.toStringDeep(),
            final e => '$e',
          };
          expect(thrown(), isNull, reason: 'root');
          final router = container.read(appRouterProvider);
          for (final location in <String>[
            for (final page in SettingsPage.values) page.location,
            for (final page in AppearancePage.values) page.location,
          ]) {
            router.go(location);
            await tester.pumpAndSettle();
            expect(thrown(), isNull, reason: location);
          }
          // Some pages hold a short timer (probes, reveal tint).
          await tester.pump(const Duration(seconds: 10));
        });
      }
    });

    for (final size in const <Size>[Size(1280, 800), Size(1920, 1080)]) {
      testWidgets('the Equalizer view opens Choose a Preset at $size', (
        tester,
      ) async {
        await pumpSettings(
          tester,
          size,
          extra: <Override>[
            eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
            equalizerProvider.overrideWith(FakeEqController.new),
          ],
          location: SettingsPage.equalizer.location,
          textScale: size.width < 1500 ? ahemEqScale : 1,
        );
        // The library lives in the Choose a Preset sheet.
        expect(find.byType(EqPresetLibrary), findsNothing);
        await tester.tap(find.byKey(const ValueKey('eq-preset-picker')));
        await tester.pumpAndSettle();
        expect(find.byType(EqPresetLibrary), findsOneWidget);
        // The popover has no visible title: the field above it says "Preset".
        expect(find.text(en.eqChoosePreset), findsNothing);
      });
    }
    testWidgets('a notice shown from the preset sheet library is visible', (
      tester,
    ) async {
      await pumpSettings(
        tester,
        const Size(1920, 1080),
        extra: <Override>[
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(FakeEqController.new),
        ],
        location: SettingsPage.equalizer.location,
      );
      await tester.tap(find.byKey(const ValueKey('eq-preset-picker')));
      await tester.pumpAndSettle();
      showAppNotice(
        tester.element(find.byType(EqPresetLibrary)),
        message: 'Import failed',
        level: AppNoticeLevel.error,
      );
      await tester.pump();
      expect(find.text('Import failed'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });
    testWidgets(
      'Escape on the inline EQ editor does nothing and keeps the draft',
      (tester) async {
        final container = await pumpSettings(
          tester,
          const Size(1280, 800),
          extra: <Override>[
            eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          ],
          location: SettingsPage.equalizer.location,
        );
        final eq = container.read(equalizerProvider.notifier);
        await container.read(equalizerProvider.future);
        await eq.discardChanges();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('eq-edit')));
        await tester.pumpAndSettle();
        expect(find.byType(EqEditorScreen), findsOneWidget);
        final config = container
            .read(equalizerProvider)
            .requireValue
            .configuration;
        final filters = [...config.filters];
        filters[0] = filters[0].copyWith(gainDb: 6);
        await eq.setConfiguration(config.copyWith(filters: filters));
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        // Desktop edits inside the page: no dialog, no route to pop.
        expect(find.text(en.eqDiscardSessionTitle), findsNothing);
        expect(find.byType(EqEditorScreen), findsOneWidget);
        expect(
          container
              .read(equalizerProvider)
              .requireValue
              .hasDraft(
                container.read(equalizerProvider).requireValue.workspaceId,
              ),
          isTrue,
        );
      },
    );
  });

  group('shell Reduce Motion (S1a)', () {
    const idlePlayback = PlaybackSnapshot(
      queueSongIds: <String>[],
      currentSongId: null,
      currentIndex: null,
      playing: false,
      processingState: AudioProcessingState.idle,
      position: Duration.zero,
      duration: Duration.zero,
      bufferedPosition: Duration.zero,
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
    );
    const ms140 = Duration(milliseconds: 140);

    Future<ProviderContainer> pumpShell(
      WidgetTester tester,
      Size size, {
      required bool reduce,
      ValueNotifier<PlaybackSnapshot>? playing,
      bool desktop = false,
      List<Override> extra = const <Override>[],
    }) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduce);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      setAdaptiveTestViewport(tester, size);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            playing: playing,
            desktopRuntime: desktop,
          ),
          ...extra,
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    Future<void> startPlayback(
      WidgetTester tester,
      ValueNotifier<PlaybackSnapshot> playing,
    ) async {
      playing.value = _activePlayback;
      await tester.pump();
      await tester.pump();
    }

    const arrivalParts = <String>['cover', 'title', 'play', 'end'];
    Finder rise(String part) =>
        find.byKey(ValueKey<String>('miniArrivalRise-$part'));
    double riseOpacity(WidgetTester tester, String part) =>
        tester.widget<Opacity>(rise(part).first).opacity;
    double riseDy(WidgetTester tester, String part) => tester
        .widget<Transform>(
          find
              .descendant(
                of: rise(part).first,
                matching: find.byType(Transform),
              )
              .first,
        )
        .transform
        .getTranslation()
        .y;
    double hostOpacity(WidgetTester tester, Finder host) => tester
        .widget<FadeTransition>(
          find
              .descendant(of: host, matching: find.byType(FadeTransition))
              .first,
        )
        .opacity
        .value;
    double hostDy(WidgetTester tester, Finder host) => tester
        .widget<Transform>(
          find.descendant(of: host, matching: find.byType(Transform)).first,
        )
        .transform
        .getTranslation()
        .y;

    double slideDy(WidgetTester tester, Finder host) => tester
        .widget<SlideTransition>(
          find
              .descendant(of: host, matching: find.byType(SlideTransition))
              .first,
        )
        .position
        .value
        .dy;

    for (final reduce in [true, false]) {
      final tag = reduce ? 'reduced' : 'normal';

      testWidgets('rail Now Playing slide and strip fade ($tag)', (
        tester,
      ) async {
        final container = await pumpShell(
          tester,
          const Size(1032, 1376),
          reduce: reduce,
        );
        final slide = find.byKey(const ValueKey('railNowPlayingSlide'));
        final fade = find.byKey(const ValueKey('railBottomMiniPlayerFade'));
        expect(slideDy(tester, slide), 1);
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pump();
        if (reduce) {
          expect(slideDy(tester, slide), 0);
          final fadeWidget = tester.widget<AnimatedOpacity>(fade);
          expect(fadeWidget.duration, Duration.zero);
          expect(fadeWidget.opacity, 0);
          expect(
            tester
                .widget<FadeTransition>(
                  find
                      .descendant(
                        of: fade,
                        matching: find.byType(FadeTransition),
                      )
                      .first,
                )
                .opacity
                .value,
            0,
          );
        } else {
          await tester.pump(ms140);
          expect(slideDy(tester, slide), inExclusiveRange(0, 1));
        }
        await tester.pumpAndSettle();
      });

      testWidgets('compact-wide content inset ($tag)', (tester) async {
        final container = await pumpShell(
          tester,
          const Size(844, 390),
          reduce: reduce,
        );
        final inset = find.byKey(const ValueKey('compactWideContentInset'));
        double bottom() => tester
            .widget<Positioned>(
              find
                  .descendant(of: inset, matching: find.byType(Positioned))
                  .first,
            )
            .bottom!;
        final resting = bottom();
        expect(resting, greaterThan(0));
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pump();
        if (reduce) {
          expect(bottom(), 0);
        } else {
          await tester.pump(ms140);
          expect(bottom(), inExclusiveRange(0, resting));
        }
        await tester.pumpAndSettle();
      });

      testWidgets('bottom-nav reserve and player arrival ($tag)', (
        tester,
      ) async {
        final playing = ValueNotifier<PlaybackSnapshot>(idlePlayback);
        await pumpShell(
          tester,
          const Size(390, 844),
          reduce: reduce,
          playing: playing,
        );
        final reserve = find.byKey(const ValueKey('bottomNavPlayerReserve'));
        final host = find.byKey(const ValueKey('playerExitIgnorePointer'));
        expect(tester.getSize(reserve).height, 0);
        expect(_pageInset(tester), 0);
        expect(host, findsNothing);

        await startPlayback(tester, playing);
        await tester.pump(Duration(milliseconds: reduce ? 30 : 60));
        // Floating default: the page reads the slot as padding at once; the
        // reserve (Docked only) stays 0.
        expect(_pageInset(tester), greaterThan(0));
        expect(tester.getSize(reserve).height, 0);
        if (reduce) {
          // 30 ms of 120: a crossfade, nothing travels, nothing staggers.
          expect(hostOpacity(tester, host), inExclusiveRange(0, 1));
          expect(hostDy(tester, host), 0);
          for (final part in arrivalParts) {
            expect(riseOpacity(tester, part), 1, reason: part);
            expect(riseDy(tester, part), 0, reason: part);
          }
          await tester.pump(const Duration(milliseconds: 90));
        } else {
          expect(hostDy(tester, host), inExclusiveRange(0, 16));
          expect(hostOpacity(tester, host), inExclusiveRange(0, 1));
          // Cover 30-150 ms is under way; the heart (120-240 ms) is not.
          expect(riseOpacity(tester, 'cover'), inExclusiveRange(0, 1));
          expect(riseOpacity(tester, 'end'), 0);
          await tester.pump(const Duration(milliseconds: 180));
        }
        expect(hostDy(tester, host), 0);
        expect(hostOpacity(tester, host), 1);
        for (final part in arrivalParts) {
          expect(riseOpacity(tester, part), 1, reason: part);
          expect(riseDy(tester, part), 0, reason: part);
        }
        await tester.pumpAndSettle();
        expect(_pageInset(tester), greaterThan(0));

        playing.value = idlePlayback;
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        // The exit fades (and drops 16 px unless reduced) before it leaves.
        expect(host, findsOneWidget);
        expect(tester.widget<IgnorePointer>(host).ignoring, isTrue);
        expect(hostOpacity(tester, host), inExclusiveRange(0, 1));
        expect(hostDy(tester, host), reduce ? 0 : inExclusiveRange(0, 16));
        await tester.pump(const Duration(milliseconds: 200));
        expect(host, findsNothing);
        await tester.pumpAndSettle();
        expect(tester.getSize(reserve).height, 0);
        expect(_pageInset(tester), 0);
      });

      testWidgets(
        'arrival: playback restored at launch starts at rest ($tag)',
        (tester) async {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              FakeAccessibilityFeatures(disableAnimations: reduce);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
          setAdaptiveTestViewport(tester, const Size(390, 844));
          final container = _createContainerWithDatabase(
            overrides: _authenticatedShellOverrides(playback: _activePlayback),
          );
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: testNavisApp,
            ),
          );
          final host = find.byKey(const ValueKey('playerExitIgnorePointer'));
          for (var i = 0; i < 30 && host.evaluate().isEmpty; i++) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(host, findsOneWidget);
          expect(hostOpacity(tester, host), 1);
          expect(hostDy(tester, host), 0);
          expect(riseOpacity(tester, 'end'), 1);
          await tester.pumpAndSettle();
        },
      );

      testWidgets('arrival: a style change while playing does not replay it '
          '($tag)', (tester) async {
        final styles = StreamController<AppSettingsModel>();
        addTearDown(styles.close);
        const base = AppSettingsModel.defaults();
        styles.add(base.copyWith(miniPlayerStyle: 'floating'));
        await pumpShell(
          tester,
          const Size(390, 844),
          reduce: reduce,
          extra: <Override>[
            appSettingsProvider.overrideWith((ref) => styles.stream),
          ],
          playing: ValueNotifier<PlaybackSnapshot>(_activePlayback),
        );
        final host = find.byKey(const ValueKey('playerExitIgnorePointer'));
        expect(host, findsOneWidget);
        styles.add(base.copyWith(miniPlayerStyle: 'docked'));
        await tester.pump();
        await tester.pump();
        expect(hostOpacity(tester, host), 1);
        expect(riseOpacity(tester, 'cover'), 1);
        expect(riseOpacity(tester, 'end'), 1);
      });

      testWidgets('arrival: cover and Now Playing are never remounted '
          '($tag)', (tester) async {
        final playing = ValueNotifier<PlaybackSnapshot>(idlePlayback);
        await pumpShell(
          tester,
          const Size(390, 844),
          reduce: reduce,
          playing: playing,
        );
        await startPlayback(tester, playing);
        await tester.pump(const Duration(milliseconds: 20));
        Finder coverArt() => find
            .descendant(
              of: rise('cover').first,
              matching: find.byType(ClipRRect),
            )
            .first;
        final cover = tester.element(coverArt());
        final nowPlaying = tester.element(
          find.byType(NowPlayingScreen, skipOffstage: false),
        );
        await tester.pump(const Duration(milliseconds: 240));
        expect(tester.element(coverArt()), same(cover));
        expect(
          tester.element(find.byType(NowPlayingScreen, skipOffstage: false)),
          same(nowPlaying),
        );
        // Toggling Reduce Motion mid-stream keeps both mounted too.
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: !reduce);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        expect(tester.element(coverArt()), same(cover));
        expect(
          tester.element(find.byType(NowPlayingScreen, skipOffstage: false)),
          same(nowPlaying),
        );
      });

      group('mini heart bounce ($tag)', () {
        final bounce = find.byKey(const ValueKey('miniHeartBounce'));
        Future<ValueNotifier<PlaybackSnapshot>> pumpPlaying(
          WidgetTester tester,
        ) async {
          final playing = ValueNotifier<PlaybackSnapshot>(_activePlayback);
          await pumpShell(
            tester,
            const Size(390, 844),
            reduce: reduce,
            playing: playing,
          );
          return playing;
        }

        testWidgets('a like flip bounces the heart', (tester) async {
          final playing = await pumpPlaying(tester);
          expect(
            tester.widget<ScaleTransition>(bounce).scale.value,
            1,
            reason: 'at rest',
          );
          playing.value = _activePlayback.copyWith(isCurrentSongLiked: true);
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            tester.widget<ScaleTransition>(bounce).scale.value,
            reduce ? 1 : greaterThan(1),
          );
          await tester.pumpAndSettle();
          expect(tester.widget<ScaleTransition>(bounce).scale.value, 1);
        });

        testWidgets('skipping to an already liked song does not bounce', (
          tester,
        ) async {
          final playing = await pumpPlaying(tester);
          playing.value = _activePlayback.copyWith(
            currentSongId: 'song-2',
            currentIndex: 1,
            isCurrentSongLiked: true,
          );
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.widget<ScaleTransition>(bounce).scale.value, 1);
        });
      });

      testWidgets('NavigationBar indicator duration ($tag)', (tester) async {
        await pumpShell(tester, const Size(390, 844), reduce: reduce);
        expect(
          tester
              .widget<NavigationBar>(find.byType(NavigationBar))
              .animationDuration,
          reduce ? Duration.zero : isNull,
        );
      });

      testWidgets('desktop sidebar autohide opens ($tag)', (tester) async {
        final settings = const AppSettingsModel.defaults().copyWith(
          desktopNavbarAutohide: true,
        );
        await pumpShell(
          tester,
          const Size(1280, 1000),
          reduce: reduce,
          desktop: true,
          extra: <Override>[
            appSettingsProvider.overrideWithValue(AsyncData(settings)),
          ],
        );
        final rail = find.byKey(const ValueKey('desktopAutohideRail'));
        expect(tester.getSize(rail).width, 72);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: const Offset(900, 300));
        await mouse.moveTo(const Offset(30, 300));
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump();
        final afterOpen = tester.getSize(rail).width;
        if (reduce) {
          await tester.pumpAndSettle();
          expect(afterOpen, tester.getSize(rail).width);
          expect(afterOpen, greaterThan(72));
        } else {
          await tester.pump(const Duration(milliseconds: 60));
          final mid = tester.getSize(rail).width;
          await tester.pumpAndSettle();
          expect(mid, inExclusiveRange(72, tester.getSize(rail).width));
        }
      });

      testWidgets('desktop sidebar style switch ($tag)', (tester) async {
        final styles = StreamController<AppSettingsModel>();
        addTearDown(styles.close);
        const base = AppSettingsModel.defaults();
        styles.add(base.copyWith(desktopNavbarStyle: 'compact'));
        await pumpShell(
          tester,
          const Size(1280, 1000),
          reduce: reduce,
          desktop: true,
          extra: <Override>[
            appSettingsProvider.overrideWith((ref) => styles.stream),
          ],
        );
        final region = find.byKey(const ValueKey('desktopSidebarRegion'));
        final before = tester.getSize(region).width;
        expect(before, 240);
        // Default and the retired Large style are the same 240 sidebar.
        styles.add(base.copyWith(desktopNavbarStyle: 'comfortable'));
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle();
        expect(tester.getSize(region).width, 240);
        styles.add(base.copyWith(desktopNavbarStyle: 'icons'));
        await tester.pump();
        await tester.pump();
        final afterSwitch = tester.getSize(region).width;
        if (reduce) {
          await tester.pumpAndSettle();
          expect(afterSwitch, tester.getSize(region).width);
          expect(afterSwitch, 72);
        } else {
          await tester.pump(const Duration(milliseconds: 100));
          final mid = tester.getSize(region).width;
          await tester.pumpAndSettle();
          expect(mid, inExclusiveRange(72, before));
          expect(tester.getSize(region).width, 72);
        }
      });
    }
  });

  group('full-window Now Playing (N0)', () {
    const railTile = ValueKey<String>('railNavTile-0');
    const region = ValueKey<String>('touchRailRegion');
    const radioPlayback = PlaybackSnapshot(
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
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );
    final nowPlaying = find.byType(NowPlayingScreen);

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot playback = _activePlayback,
      double bottomInset = 0,
      bool expand = true,
      List<Override> extra = const <Override>[],
    }) async {
      setAdaptiveTestViewport(tester, size);
      if (bottomInset > 0) {
        tester.view.padding = FakeViewPadding(bottom: bottomInset);
        tester.view.viewPadding = FakeViewPadding(bottom: bottomInset);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
      }
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(playback: playback),
          ...extra,
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      if (expand) {
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
      }
      return container;
    }

    void expectFullWindow(WidgetTester tester, Size size) {
      expect(nowPlaying, findsOneWidget);
      expect(tester.getRect(nowPlaying), Offset.zero & size);
      expect(tester.takeException(), isNull);
    }

    String location(ProviderContainer c) => topLocationOf(
      c.read(appRouterProvider).routerDelegate.currentConfiguration,
    ).path;

    bool inSemantics(WidgetTester tester, String label) => tester
        .binding
        .renderViews
        .first
        .owner!
        .semanticsOwner!
        .rootSemanticsNode!
        .toStringDeep()
        .contains(label);

    bool focusInRail() {
      final context = FocusManager.instance.primaryFocus?.context;
      var inside = false;
      context?.visitAncestorElements((e) {
        inside = inside || e.widget.key == region;
        return !inside;
      });
      return inside;
    }

    // 390x844 and 834x1194 are the bottom-nav sheet: pins that stay green.
    for (final size in const <Size>[
      Size(390, 844),
      Size(834, 1194),
      Size(1194, 834),
      Size(1032, 1376),
      Size(841, 701),
    ]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: Now Playing '
          'fills the window', (tester) async {
        await pump(tester, size);
        expectFullWindow(tester, size);
      });
    }

    for (final size in const <Size>[Size(390, 844), Size(834, 1194)]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: the '
          'navigation bar is not reachable while open', (tester) async {
        await pump(tester, size);
        expect(find.byType(NavigationBar).hitTestable(), findsNothing);
      });
    }

    for (final size in const <Size>[
      Size(1194, 834),
      Size(1032, 1376),
      Size(841, 701),
    ]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: the rail is '
          'covered, inert, out of focus and out of semantics', (tester) async {
        final handle = tester.ensureSemantics();
        final container = await pump(tester, size, expand: false);
        expect(find.byKey(railTile).hitTestable(), findsOneWidget);
        expect(inSemantics(tester, 'Home'), isTrue);
        final before = location(container);
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        expect(find.byKey(railTile).hitTestable(), findsNothing);
        await tester.tapAt(tester.getCenter(find.byKey(railTile)));
        await tester.pumpAndSettle();
        expect(location(container), before);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(inSemantics(tester, 'Home'), isFalse);
        for (var i = 0; i < 12; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          expect(focusInRail(), isFalse, reason: 'tab $i');
        }
        container.read(playerOverlayStackProvider.notifier).collapse();
        await tester.pumpAndSettle();
        expect(find.byKey(railTile).hitTestable(), findsOneWidget);
        expect(inSemantics(tester, 'Home'), isTrue);
        handle.dispose();
      });
    }

    testWidgets('1194x834 with a 20 px system inset: the page is window-wide '
        'and its controls stay above the inset', (tester) async {
      await pump(tester, const Size(1194, 834), bottomInset: 20);
      expect(tester.getRect(nowPlaying).bottom, 834);
      final controls = find.descendant(
        of: nowPlaying,
        matching: find.byType(IconButton),
      );
      final bottoms = [
        for (final e in controls.hitTestable().evaluate())
          tester.getRect(find.byWidget(e.widget)).bottom,
      ];
      expect(bottoms, isNotEmpty);
      expect(bottoms.reduce(math.max), lessThanOrEqualTo(814));
    });

    // N2a: Classic never scrolls or hides Pause under the inset. It is the
    // side form while the cover can keep 380 px beside a 440 px column, and
    // stacks otherwise (920 wide leaves a 360 px cover).
    for (final (size, inset, side) in const <(Size, double, bool)>[
      (Size(951, 600), 20.0, true),
      (Size(920, 640), 20.0, false),
      (Size(1032, 560), 20.0, true),
      (Size(951, 669), 21.0, true),
    ]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()} with a '
          '${inset.toInt()} px inset: Pause is above the inset, '
          '${side ? 'side' : 'stack'} layout', (tester) async {
        await pump(tester, size, bottomInset: inset);
        final pause = tester.getRect(
          find.descendant(of: nowPlaying, matching: find.byIcon(Icons.pause)),
        );
        expect(pause.bottom, lessThanOrEqualTo(size.height - inset));
        // The side form keeps the transport in its right column.
        expect(pause.center.dx > size.width * 0.6, side);
      });
    }

    group('dismissal at 1194x834', () {
      const size = Size(1194, 834);

      testWidgets('system back collapses and keeps the location', (
        tester,
      ) async {
        final container = await pump(tester, size);
        final before = location(container);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(container.read(playerSheetExpandedProvider), isFalse);
        expect(location(container), before);
      });

      testWidgets('Escape collapses', (tester) async {
        final container = await pump(tester, size);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(container.read(playerSheetExpandedProvider), isFalse);
      });

      testWidgets('the collapse button collapses', (tester) async {
        final container = await pump(tester, size);
        await tester.tap(find.byKey(const Key('nowPlayingCloseButton')));
        await tester.pumpAndSettle();
        expect(container.read(playerSheetExpandedProvider), isFalse);
        expect(find.byKey(railTile).hitTestable(), findsOneWidget);
      });

      testWidgets('a downward fling on the page collapses', (tester) async {
        final container = await pump(tester, size);
        await tester.fling(nowPlaying, const Offset(0, 400), 1000);
        await tester.pumpAndSettle();
        expect(container.read(playerSheetExpandedProvider), isFalse);
      });

      testWidgets('with the queue open, back closes the queue first', (
        tester,
      ) async {
        final container = await pump(tester, size);
        container.read(playerOverlayStackProvider.notifier).showQueue();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(nowPlaying, findsOneWidget);
      });
    });

    testWidgets('1194x834: a radio artist link collapses Now Playing, opens '
        'search and brings the rail back', (tester) async {
      final container = await pump(
        tester,
        const Size(1194, 834),
        playback: radioPlayback.copyWith(
          radioStation: const RadioStationMetadata(
            stationId: 'radio-1',
            stationName: 'Test Radio',
            streamUrl: 'https://example.com/radio',
            nowPlayingArtist: 'Short Artist',
          ),
        ),
      );
      await tester.tap(
        find.descendant(of: nowPlaying, matching: find.text('Short Artist')),
      );
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(location(container), AppRoutes.search);
      expect(find.byKey(railTile).hitTestable(), findsOneWidget);
      // The search page leaves provider retry timers; drop them with the tree.
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    });

    testWidgets('rotating while open keeps one full-window page', (
      tester,
    ) async {
      final container = await pump(tester, const Size(1194, 834));
      for (final size in const <Size>[Size(834, 1194), Size(1194, 834)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expectFullWindow(tester, size);
      }
    });

    testWidgets('1194x834 radio: full window, no seek slider, Stop stays '
        'reachable', (tester) async {
      await pump(tester, const Size(1194, 834), playback: radioPlayback);
      expectFullWindow(tester, const Size(1194, 834));
      expect(find.byKey(const ValueKey('nowPlayingSeekSlider')), findsNothing);
      expect(find.byTooltip('Stop Radio').hitTestable(), findsOneWidget);
    });

    testWidgets('1194x834 with casting on: the cast button is reachable', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      await pump(
        tester,
        const Size(1194, 834),
        extra: <Override>[
          castingEnabledProvider.overrideWithValue(true),
          castControllerProvider.overrideWithValue(fake),
        ],
      );
      expect(
        find
            .descendant(of: nowPlaying, matching: find.byType(CastButton))
            .hitTestable(),
        findsOneWidget,
      );
    });

    for (final reduce in [true, false]) {
      testWidgets('rail Now Playing slide duration (reduce motion $reduce)', (
        tester,
      ) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduce);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await pump(tester, const Size(1194, 834), expand: false);
        final slide = tester.widget<AnimatedSlide>(
          find.byKey(const ValueKey('railNowPlayingSlide')),
        );
        expect(
          slide.duration,
          reduce ? Duration.zero : const Duration(milliseconds: 280),
        );
      });
    }
  });

  group('N2c Up Next in the phone shell', () {
    const playback = PlaybackSnapshot(
      queueSongIds: <String>['song-1', 'song-2', 'song-3', 'song-4', 'song-5'],
      currentSongId: 'song-2',
      currentIndex: 1,
      playing: true,
      processingState: AudioProcessingState.ready,
      position: Duration(seconds: 42),
      duration: Duration(minutes: 3, seconds: 30),
      bufferedPosition: Duration(minutes: 1),
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
    );
    final header = find.text('Up Next');
    final row3 = find.byKey(const ValueKey<String>('nowPlayingUpNextRow-3'));
    final queueButton = find.byKey(
      const ValueKey<String>('nowPlayingUpNextQueueButton'),
    );

    Future<ProviderContainer> open(
      WidgetTester tester, {
      Size size = const Size(390, 844),
      double textScale = 1,
      _RecordingLikePlaybackHandler? handler,
      bool casting = false,
    }) async {
      setAdaptiveTestViewport(tester, size);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      final fakeCast = FakeCastController();
      addTearDown(fakeCast.dispose);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(playback: playback),
          if (handler != null) audioHandlerProvider.overrideWithValue(handler),
          if (casting) ...<Override>[
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fakeCast),
          ],
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                nowPlayingLayout: 'upNext',
              ),
            ),
          ),
          songByIdProvider.overrideWith(
            (ref, id) => Stream.value(
              SongsTableData(
                id: id,
                title: 'Track $id',
                artistName: 'Row Artist',
                albumName: 'Row Album',
                duration: 180,
                isProvisional: false,
                isExternal: false,
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(header, findsOneWidget, reason: 'the peek is on the phone sheet');
      return container;
    }

    bool queueOpen(ProviderContainer container) => container
        .read(playerOverlayStackProvider)
        .contains(PlayerOverlayRoute.queue);

    // The sheet's own up-fling stops inside its bottom guard zone (120 + the
    // insets), where the peek sits, so the peek opens the queue itself.
    // FL1: a moderate fling from the peek stops at half (where the header's
    // title marquee keeps a ticker alive: bounded pumps) and a second one
    // opens the queue; a strong one opens it in one motion.
    final halfHeader = find.byKey(
      const ValueKey<String>('nowPlayingHalfHeader'),
    );

    testWidgets('a fling up from the Up Next header stops at half, a second '
        'opens the queue', (tester) async {
      final container = await open(tester);
      expect(queueOpen(container), isFalse);
      await tester.flingFrom(
        tester.getCenter(header),
        const Offset(0, -100),
        800,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      expect(queueOpen(container), isFalse);
      expect(halfHeader, findsOneWidget);
      await tester.flingFrom(
        tester.getCenter(header),
        const Offset(0, -300),
        1200,
      );
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
      expect(halfHeader, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('FL1: a strong fling up from the Up Next header opens the '
        'queue in one motion, never resting at half', (tester) async {
      final container = await open(tester);
      await tester.flingFrom(
        tester.getCenter(header),
        const Offset(0, -300),
        2400,
      );
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
      expect(halfHeader, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a fling up from the last row stops at half too', (
      tester,
    ) async {
      final container = await open(tester);
      expect(row3, findsOneWidget);
      await tester.flingFrom(
        tester.getCenter(row3),
        const Offset(0, -100),
        800,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      expect(queueOpen(container), isFalse);
      expect(halfHeader, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    // NPW1 P2b: the sheet claims vertical drags on itself (1:1 tracking), so
    // a downward drag on the peek no longer collapses the player; drags above
    // the sheet (the cover) still do.
    testWidgets('a fling down on the peek leaves the player open', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.flingFrom(
        tester.getCenter(header),
        const Offset(0, 400),
        1200,
      );
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse);
      expect(container.read(playerSheetExpandedProvider), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the Queue button opens the queue', (tester) async {
      final container = await open(tester);
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
    });
  });

  // QP1 P2a: an upward drag that starts on the controls pulls the Up Next
  // sheet; the cover, band and title keep today's behaviour.
  group('QP1 P2a pulling Up Next from the controls', () {
    const playback = PlaybackSnapshot(
      queueSongIds: <String>['song-1', 'song-2', 'song-3', 'song-4', 'song-5'],
      currentSongId: 'song-2',
      currentIndex: 1,
      playing: true,
      processingState: AudioProcessingState.ready,
      position: Duration(seconds: 42),
      duration: Duration(minutes: 3, seconds: 30),
      bufferedPosition: Duration(minutes: 1),
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
    );
    final header = find.text('Up Next');
    final halfHeader = find.byKey(
      const ValueKey<String>('nowPlayingHalfHeader'),
    );
    final actionRow = find.byType(NowPlayingActionRow);
    final pause = find.byTooltip('Pause');

    Future<ProviderContainer> open(
      WidgetTester tester, {
      Size size = const Size(390, 844),
      double textScale = 1,
      _RecordingLikePlaybackHandler? handler,
      bool casting = false,
    }) async {
      final fakeCast = FakeCastController();
      addTearDown(fakeCast.dispose);
      setAdaptiveTestViewport(tester, size);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(playback: playback),
          if (handler != null) audioHandlerProvider.overrideWithValue(handler),
          if (casting) ...<Override>[
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fakeCast),
          ],
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                nowPlayingLayout: 'upNext',
              ),
            ),
          ),
          songByIdProvider.overrideWith(
            (ref, id) => Stream.value(
              SongsTableData(
                id: id,
                title: 'Track $id',
                artistName: 'Row Artist',
                albumName: 'Row Album',
                duration: 180,
                isProvisional: false,
                isExternal: false,
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      // Big text keeps a marquee running, so it never settles.
      Future<void> settle() => textScale == 1
          ? tester.pumpAndSettle()
          : tester.pump(const Duration(seconds: 2));
      await settle();
      container.read(playerOverlayStackProvider.notifier).expand();
      await settle();
      await settle();
      expect(header, findsOneWidget);
      return container;
    }

    bool queueOpen(ProviderContainer c) =>
        c.read(playerOverlayStackProvider).contains(PlayerOverlayRoute.queue);
    bool expanded(ProviderContainer c) => c.read(playerSheetExpandedProvider);

    Offset onActions(WidgetTester tester) => tester.getCenter(actionRow.first);
    Offset onCover(WidgetTester tester) =>
        Offset(195, tester.getTopLeft(find.byType(NowPlayingScreen)).dy + 230);

    /// A slow finger, [dy] up in steps, held (no fling).
    Future<TestGesture> hold(
      WidgetTester tester,
      Offset from,
      double dy, {
      int steps = 10,
    }) async {
      final g = await tester.startGesture(from);
      for (var i = 0; i < steps; i++) {
        await g.moveBy(Offset(0, dy / steps));
        await tester.pump(const Duration(milliseconds: 16));
      }
      return g;
    }

    Future<void> bounded(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
    }

    testWidgets('a slow drag from the action row tracks the sheet and '
        'rests at half; the player never moves', (tester) async {
      final container = await open(tester);
      final top0 = tester.getTopLeft(header).dy;
      final g = await hold(tester, onActions(tester), -120);
      expect(tester.getTopLeft(header).dy, lessThan(top0 - 60));
      expect(expanded(container), isTrue);
      expect(tester.getTopLeft(find.byType(NowPlayingScreen)).dy, 0);
      await g.moveBy(const Offset(0, -240));
      await tester.pump(const Duration(milliseconds: 16));
      await g.up();
      await bounded(tester);
      expect(queueOpen(container), isFalse);
      expect(halfHeader, findsOneWidget);
      expect(expanded(container), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a slow drag from the transport pulls it too', (tester) async {
      final container = await open(tester);
      final top0 = tester.getTopLeft(header).dy;
      final g = await hold(tester, tester.getCenter(pause.first), -100);
      expect(tester.getTopLeft(header).dy, lessThan(top0 - 40));
      await g.up();
      await bounded(tester);
      expect(expanded(container), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a short slow pull from the controls rests back at the peek', (
      tester,
    ) async {
      final container = await open(tester);
      final top0 = tester.getTopLeft(header).dy;
      final g = await hold(tester, onActions(tester), -50);
      await g.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(header).dy, closeTo(top0, 1));
      expect(queueOpen(container), isFalse);
      expect(expanded(container), isTrue);
    });

    testWidgets('a moderate fling from the action row stops at half, '
        'not the queue', (tester) async {
      final container = await open(tester);
      await tester.flingFrom(onActions(tester), const Offset(0, -100), 800);
      await bounded(tester);
      expect(queueOpen(container), isFalse);
      expect(halfHeader, findsOneWidget);
      expect(expanded(container), isTrue);
    });

    testWidgets('a slow drag on the cover does nothing', (tester) async {
      final container = await open(tester);
      final top0 = tester.getTopLeft(header).dy;
      final g = await hold(tester, onCover(tester), -150);
      expect(tester.getTopLeft(header).dy, closeTo(top0, 1));
      await g.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(header).dy, closeTo(top0, 1));
      expect(queueOpen(container), isFalse);
      expect(expanded(container), isTrue);
    });

    testWidgets('a fling up on the cover still opens the queue', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.flingFrom(onCover(tester), const Offset(0, -300), 1500);
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
    });

    testWidgets('down on the cover at rest collapses the player', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.flingFrom(onCover(tester), const Offset(0, 400), 1500);
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse);
    });

    testWidgets('at half, down on the cover goes to the peek, again '
        'collapses', (tester) async {
      final container = await open(tester);
      await tester.flingFrom(onActions(tester), const Offset(0, -100), 800);
      await bounded(tester);
      expect(halfHeader, findsOneWidget);
      await tester.flingFrom(onCover(tester), const Offset(0, 300), 1500);
      await bounded(tester);
      expect(expanded(container), isTrue);
      expect(halfHeader, findsNothing);
      await tester.flingFrom(onCover(tester), const Offset(0, 400), 1500);
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse);
    });

    testWidgets('a down fling on the cover just after a pull is released '
        'collapses the player (the sheet is settling to rest)', (tester) async {
      final container = await open(tester);
      final g = await hold(tester, onActions(tester), -50);
      await g.up();
      await tester.pump(const Duration(milliseconds: 40));
      await tester.flingFrom(onCover(tester), const Offset(0, 400), 1500);
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('A2: a second finger tapping Pause during a held pull '
        'neither throws nor moves the player; the sheet ends at a stop', (
      tester,
    ) async {
      final container = await open(tester);
      final top0 = tester.getTopLeft(header).dy;
      final g = await hold(tester, onActions(tester), -100);
      final g2 = await tester.startGesture(tester.getCenter(pause.first));
      await g2.up();
      await tester.pump(const Duration(milliseconds: 16));
      await g.up();
      await bounded(tester);
      expect(tester.takeException(), isNull);
      expect(expanded(container), isTrue);
      expect(tester.getTopLeft(find.byType(NowPlayingScreen)).dy, 0);
      expect(queueOpen(container), isFalse);
      // At a stop: back at the peek, or at half (never mid-travel).
      expect(
        halfHeader.evaluate().isNotEmpty ||
            (tester.getTopLeft(header).dy - top0).abs() < 1,
        isTrue,
      );
    });

    testWidgets('A2: the sheet unmounting mid-claim (rotate away and back) '
        'drops the claim: the next down fling on the cover collapses', (
      tester,
    ) async {
      final container = await open(tester);
      final g = await hold(tester, onActions(tester), -120);
      setAdaptiveTestViewport(tester, const Size(844, 390));
      await tester.pump(const Duration(milliseconds: 100));
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await tester.pump(const Duration(milliseconds: 100));
      await g.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(expanded(container), isTrue);
      await tester.flingFrom(onCover(tester), const Offset(0, 400), 1500);
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a plain tap on the action row cast button opens the picker '
        'with the relay attached', (tester) async {
      await open(tester, casting: true);
      await tester.tap(find.byTooltip('Cast to Device'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey<String>('castDevicePicker')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a plain tap on the transport Pause toggles with the relay '
        'attached', (tester) async {
      final handler = _TransportRecordingHandler();
      await open(tester, handler: handler);
      await tester.tap(pause.first);
      await tester.pump(const Duration(milliseconds: 100));
      expect(handler.calls, <String>['pause']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Back during a pull returns the sheet and the next pull '
        'starts clean', (tester) async {
      final container = await open(tester);
      final top0 = tester.getTopLeft(header).dy;
      final g = await hold(tester, onActions(tester), -150);
      expect(tester.getTopLeft(header).dy, lessThan(top0 - 80));
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 16));
      await g.moveBy(const Offset(0, -200));
      await g.up();
      await bounded(tester);
      expect(expanded(container), isTrue);
      expect(tester.getTopLeft(header).dy, closeTo(top0, 1));
      final g2 = await hold(tester, onActions(tester), -120);
      expect(tester.getTopLeft(header).dy, lessThan(top0 - 60));
      await g2.up();
      await bounded(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a slow drag that starts on the seek bar never pulls the '
        'sheet (A4)', (tester) async {
      final container = await open(tester);
      final top0 = tester.getTopLeft(header).dy;
      final seek = find.byKey(const ValueKey('nowPlayingSeekSlider'));
      expect(seek, findsOneWidget);
      final g = await tester.startGesture(tester.getCenter(seek));
      await tester.pump(const Duration(milliseconds: 150));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(0, -12));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.getTopLeft(header).dy, closeTo(top0, 1));
      await g.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(header).dy, closeTo(top0, 1));
      expect(queueOpen(container), isFalse);
      expect(expanded(container), isTrue);
      expect(halfHeader, findsNothing);
    });

    testWidgets('a horizontal drag on the seek bar still seeks and leaves '
        'the sheet at rest', (tester) async {
      final handler = _RecordingLikePlaybackHandler();
      final container = await open(tester, handler: handler);
      final top0 = tester.getTopLeft(header).dy;
      final seek = find.byKey(const ValueKey('nowPlayingSeekSlider'));
      final g = await tester.startGesture(tester.getCenter(seek));
      await tester.pump(const Duration(milliseconds: 150));
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(15, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(handler.seekCalls, greaterThan(0));
      expect(tester.getTopLeft(header).dy, closeTo(top0, 1));
      expect(expanded(container), isTrue);
    });

    testWidgets('text 2.0 at 320x568: the action row is on screen and a '
        'slow pull from it still moves the sheet to the next stop (A5)', (
      tester,
    ) async {
      final container = await open(
        tester,
        size: const Size(320, 568),
        textScale: 2,
      );
      expect(tester.getCenter(actionRow.first).dy, lessThan(568));
      final top0 = tester.getTopLeft(header).dy;
      final g = await hold(tester, onActions(tester), -100);
      // The sheet tracks the finger (the relay claimed it); no onSwipeUp.
      expect(tester.getTopLeft(header).dy, lessThan(top0 - 40));
      expect(queueOpen(container), isFalse);
      await g.moveBy(const Offset(0, -150));
      await g.up();
      await bounded(tester);
      // No half stop fits at this size: the next stop is the full queue.
      expect(queueOpen(container), isTrue);
      expect(halfHeader, findsNothing);
      expect(expanded(container), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the Queue button during a pull settles the queue open', (
      tester,
    ) async {
      final container = await open(tester);
      final g = await hold(tester, onActions(tester), -100);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      await g.up();
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
      expect(expanded(container), isTrue);
      container.read(playerOverlayStackProvider.notifier).hideQueue();
      await bounded(tester);
      await tester.flingFrom(onCover(tester), const Offset(0, 400), 1500);
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse, reason: 'the next drag works');
    });
  });

  group('QP1 P2b-1 the Up Next sheet on Classic', () {
    const playback = PlaybackSnapshot(
      queueSongIds: <String>['song-1', 'song-2', 'song-3', 'song-4', 'song-5'],
      currentSongId: 'song-2',
      currentIndex: 1,
      playing: true,
      processingState: AudioProcessingState.ready,
      position: Duration(seconds: 42),
      duration: Duration(minutes: 3, seconds: 30),
      bufferedPosition: Duration(minutes: 1),
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
    );
    const radio = PlaybackSnapshot(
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
        stationId: 'r1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );
    final header = find.text('Up Next');
    final overlay = find.byKey(
      const ValueKey<String>('queueOverlayTranslation'),
    );
    final sheetRow = find.byKey(
      const ValueKey<String>('nowPlayingQueueSheetRow'),
    );
    final peekRows = find.byWidgetPredicate((w) {
      final k = w.key;
      return k is ValueKey<String> &&
          k.value.startsWith('nowPlayingUpNextRow-');
    });
    final seek = find.byKey(const ValueKey('nowPlayingSeekSlider'));
    final actionRow = find.byType(NowPlayingActionRow);
    final pause = find.byTooltip('Pause');
    final queueAction = find.byKey(
      const ValueKey<String>('nowPlayingQueueAction'),
    );
    final castStatus = find.byKey(
      const ValueKey<String>('nowPlayingPeekCastStatus'),
    );

    Future<ProviderContainer> open(
      WidgetTester tester, {
      PlaybackSnapshot snapshot = playback,
      Size size = const Size(390, 844),
      double textScale = 1,
      NavisPlaybackHandler? handler,
      bool casting = false,
      String castDeviceName = 'Living Room TV',
      bool expand = true,
      String layout = 'classic',
      LyricsList lyrics = const LyricsList(),
    }) async {
      final fakeCast = FakeCastController();
      addTearDown(fakeCast.dispose);
      if (casting) {
        fakeCast.forceSession(
          CastSessionState(
            status: CastStatus.casting,
            device: CastDevice(
              id: 'tv',
              name: castDeviceName,
              kind: CastDeviceKind.upnp,
              lastSeen: DateTime(2026),
            ),
            capabilities: const CastCapabilities(seek: true, volume: true),
            volume: 0.4,
            volumeStep: 5,
            streamMode: CastStreamMode.proxy,
            queueOnReceiver: false,
          ),
        );
      }
      setAdaptiveTestViewport(tester, size);
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(playback: snapshot, lyrics: lyrics),
          if (handler != null) audioHandlerProvider.overrideWithValue(handler),
          if (casting) ...<Override>[
            castingEnabledProvider.overrideWithValue(true),
            castControllerProvider.overrideWithValue(fakeCast),
          ],
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                nowPlayingLayout: layout,
              ),
            ),
          ),
          songByIdProvider.overrideWith(
            (ref, id) => Stream.value(
              SongsTableData(
                id: id,
                title: 'Track $id',
                artistName: 'Row Artist',
                albumName: 'Row Album',
                duration: 180,
                isProvisional: false,
                isExternal: false,
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      Future<void> settle() => textScale == 1
          ? tester.pumpAndSettle()
          : tester.pump(const Duration(seconds: 2));
      await settle();
      if (expand) {
        container.read(playerOverlayStackProvider.notifier).expand();
        await settle();
        await settle();
      }
      return container;
    }

    bool queueOpen(ProviderContainer c) =>
        c.read(playerOverlayStackProvider).contains(PlayerOverlayRoute.queue);
    bool expanded(ProviderContainer c) => c.read(playerSheetExpandedProvider);

    Offset onActions(WidgetTester tester) => tester.getCenter(actionRow.first);
    Offset onCover(WidgetTester tester) =>
        tester.getCenter(find.byType(NowPlayingCover).first);

    Future<TestGesture> hold(
      WidgetTester tester,
      Offset from,
      double dy, {
      int steps = 10,
    }) async {
      final g = await tester.startGesture(from);
      await tester.pump(const Duration(milliseconds: 150));
      for (var i = 0; i < steps; i++) {
        await g.moveBy(Offset(0, dy / steps));
        await tester.pump(const Duration(milliseconds: 16));
      }
      return g;
    }

    Future<void> bounded(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
    }

    /// A slow pull from [from], released: the sheet rests at its peek.
    Future<void> peekFrom(WidgetTester tester, Offset from) async {
      final g = await hold(tester, from, -150);
      await g.up();
      await bounded(tester);
    }

    // Whether the Pause button / seek slider are in the semantics tree.
    bool pauseInTree(WidgetTester tester) =>
        _semanticsNodesWith(tester, 'Pause') > 0;
    bool seekInTree() =>
        find.semantics.byAction(SemanticsAction.increase).evaluate().isNotEmpty;

    testWidgets('at rest the sheet is mounted but shows no header or rows', (
      tester,
    ) async {
      await open(tester);
      expect(header, findsNothing);
      expect(peekRows, findsNothing);
      expect(find.byType(NowPlayingQueueSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final (name, where) in <(String, Finder Function())>[
      ('action row', () => actionRow),
      ('transport', () => pause),
    ]) {
      testWidgets('a slow drag up from the $name rests at the peek: three '
          'rows, the player stays open, the seek position is untouched', (
        tester,
      ) async {
        final handler = _RecordingLikePlaybackHandler();
        final container = await open(tester, handler: handler);
        final g = await hold(tester, tester.getCenter(where().first), -120);
        expect(header, findsOneWidget, reason: 'the sheet tracks the finger');
        await g.up();
        await bounded(tester);
        expect(header, findsOneWidget);
        expect(peekRows, findsNWidgets(3));
        expect(queueOpen(container), isFalse);
        expect(expanded(container), isTrue);
        expect(tester.getTopLeft(find.byType(NowPlayingScreen)).dy, 0);
        expect(handler.seekCalls, 0);
        expect(handler.previews, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a slow drag that starts on the seek bar never pulls the sheet '
        '(A4)', (tester) async {
      final container = await open(tester);
      final g = await hold(tester, tester.getCenter(seek), -150);
      expect(header, findsNothing);
      await g.up();
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(expanded(container), isTrue);
    });

    testWidgets('a horizontal drag on the seek bar seeks and the sheet stays '
        'hidden', (tester) async {
      final handler = _RecordingLikePlaybackHandler();
      await open(tester, handler: handler);
      final g = await tester.startGesture(tester.getCenter(seek));
      await tester.pump(const Duration(milliseconds: 150));
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(15, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(handler.seekCalls, greaterThan(0));
      expect(header, findsNothing);
    });

    testWidgets('a horizontal swipe on the cover skips and the sheet stays '
        'hidden', (tester) async {
      final handler = _TransportRecordingHandler();
      await open(tester, handler: handler);
      await tester.flingFrom(onCover(tester), const Offset(-250, 0), 1800);
      await tester.pumpAndSettle();
      expect(handler.calls, contains('next'));
      expect(header, findsNothing);
    });

    testWidgets('a slow drag on the cover does nothing', (tester) async {
      final container = await open(tester);
      final g = await hold(tester, onCover(tester), -150);
      expect(header, findsNothing);
      await g.up();
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(expanded(container), isTrue);
    });

    testWidgets('lyrics on: a drag on the lyrics band never pulls the sheet, '
        'one on the controls does', (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('Lyrics'));
      await tester.pumpAndSettle();
      final g = await hold(tester, const Offset(195, 250), -150);
      await g.up();
      await tester.pumpAndSettle();
      expect(header, findsNothing, reason: 'the band keeps its drag');
      await peekFrom(tester, onActions(tester));
      expect(header, findsOneWidget);
      expect(peekRows, findsNWidgets(3));
    });

    testWidgets('a strong fling up from the controls goes straight to the '
        'full queue (FL1), a moderate one stops at the peek', (tester) async {
      final container = await open(tester);
      await tester.flingFrom(onActions(tester), const Offset(0, -150), 800);
      await bounded(tester);
      expect(queueOpen(container), isFalse);
      expect(peekRows, findsNWidgets(3));
      container.read(playerOverlayStackProvider.notifier).hideQueue();
      await tester.binding.handlePopRoute();
      await bounded(tester);
      expect(header, findsNothing);
      await tester.flingFrom(onActions(tester), const Offset(0, -300), 2400);
      await bounded(tester);
      expect(queueOpen(container), isTrue);
      expect(sheetRow, findsOneWidget);
      expect(overlay, findsNothing);
    });

    testWidgets('the Queue button raises the sheet to full, with no overlay', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.tap(queueAction);
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
      expect(sheetRow, findsOneWidget);
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(overlay, findsNothing, reason: 'the sheet hosts the queue');
      expect(tester.takeException(), isNull);
    });

    testWidgets('showQueue on the open phone player lands in the '
        'sheet, not the overlay', (tester) async {
      final container = await open(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(overlay, findsNothing);
      expect(sheetRow, findsOneWidget);
      container.read(playerOverlayStackProvider.notifier).hideQueue();
      await tester.pumpAndSettle();
      expect(sheetRow, findsNothing);
    });

    // QU1 P2: at full the sheet owns the screen's top edge; its pill sits where
    // the player's own handle was, so a pull from it moves the sheet and the
    // player (whose drag is off at full) stays open.
    testWidgets('QU1 P2: a drag down from the sheet pill at full goes back to '
        'the peek and never collapses the player', (tester) async {
      final container = await open(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(sheetRow, findsOneWidget);
      final pill = find.byWidgetPredicate((w) {
        final c = w is Container ? w.constraints : null;
        return c != null && c.maxWidth == 22 && c.maxHeight == 4;
      });
      final g = await tester.startGesture(tester.getCenter(pill));
      for (var i = 0; i < 12; i++) {
        await g.moveBy(const Offset(0, 40));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await bounded(tester);
      expect(queueOpen(container), isFalse);
      expect(expanded(container), isTrue, reason: 'the player stays open');
      expect(sheetRow, findsNothing);
    });

    testWidgets('queue-only with Now Playing collapsed keeps the overlay, '
        'expanding hands the queue to the sheet', (tester) async {
      final container = await open(tester, expand: false);
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await tester.pumpAndSettle();
      expect(overlay, findsOneWidget);
      expect(sheetRow, findsNothing);
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      expect(overlay, findsNothing);
      expect(sheetRow, findsOneWidget);
    });

    testWidgets('a radio has no sheet: the overlay opens as before', (
      tester,
    ) async {
      final container = await open(tester, snapshot: radio);
      expect(find.byType(NowPlayingQueueSheet), findsNothing);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(overlay, findsOneWidget);
      expect(sheetRow, findsNothing);
    });

    testWidgets('Back: peek, hidden, then the player collapses', (
      tester,
    ) async {
      final container = await open(tester);
      await peekFrom(tester, onActions(tester));
      expect(header, findsOneWidget);
      await tester.binding.handlePopRoute();
      await bounded(tester);
      expect(header, findsNothing);
      expect(expanded(container), isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse);
    });

    testWidgets('one haptic per open and per close: pull, button, Back', (
      tester,
    ) async {
      final container = await open(tester);
      final spy = HapticsSpy.install(tester);
      await tester.flingFrom(onActions(tester), const Offset(0, -300), 2400);
      await bounded(tester);
      expect(queueOpen(container), isTrue);
      expect(await spy.take(tester), ['dragEnd'], reason: 'pull open');
      await tester.binding.handlePopRoute();
      await bounded(tester);
      expect(await spy.take(tester), ['dragEnd'], reason: 'Back close');
      await tester.tap(queueAction);
      await tester.pumpAndSettle();
      expect(await spy.take(tester), ['dragEnd'], reason: 'button open');
    });

    testWidgets('an up-drag on the action row just above the system strip '
        'is claimed', (tester) async {
      const inset = 34.0;
      tester.view
        ..padding = const FakeViewPadding(bottom: inset)
        ..viewPadding = const FakeViewPadding(bottom: inset)
        ..systemGestureInsets = const FakeViewPadding(bottom: inset);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetSystemGestureInsets);
      await open(tester);
      final rect = tester.getRect(actionRow.first);
      // Both insets describe one edge: the strip is the larger, not the sum.
      final stripTop = 844 - inset;
      final y = math.min(rect.bottom - 2, stripTop - 2);
      expect(y, greaterThan(844 - 2 * inset), reason: 'the old double count');
      expect(y, greaterThan(rect.top), reason: 'the row reaches the strip');
      final g = await hold(tester, Offset(rect.center.dx, y), -120);
      expect(header, findsOneWidget, reason: 'claimed: the sheet tracks it');
      await g.up();
      await bounded(tester);
      expect(peekRows, findsNWidgets(3));
    });

    testWidgets('text 2.0 at 320x568: the thresholds still reach a two-row '
        'peek', (tester) async {
      await open(tester, size: const Size(320, 568), textScale: 2);
      final g = await hold(tester, onActions(tester), -100);
      await g.up();
      await bounded(tester);
      expect(header, findsOneWidget);
      expect(peekRows, findsNWidgets(2));
    });

    for (final layout in <String>['classic', 'coverFirst', 'justTheMusic']) {
      testWidgets(
        '$layout casting: the peek shows the cast status and the '
        'covered action row is out of semantics; full keeps the cast header',
        (tester) async {
          final handle = tester.ensureSemantics();
          final container = await open(tester, casting: true, layout: layout);
          bool excluded(Finder f) => tester
              .widgetList<ExcludeSemantics>(
                find.ancestor(
                  of: f.first,
                  matching: find.byType(ExcludeSemantics),
                ),
              )
              .any((w) => w.excluding);
          bool actionRowExcluded() => excluded(actionRow);
          expect(actionRowExcluded(), isFalse);
          expect(excluded(pause), isFalse);
          expect(seekInTree(), isTrue, reason: 'at rest');
          await peekFrom(tester, onActions(tester));
          expect(castStatus, findsOneWidget);
          expect(
            tester.widget<Text>(castStatus).data,
            'Playing on Living Room TV',
          );
          expect(actionRowExcluded(), isTrue);
          expect(excluded(pause), isTrue, reason: 'the 3-row peek covers it');
          expect(
            seekInTree(),
            isFalse,
            reason: 'the 3-row peek covers the seek',
          );
          container.read(playerOverlayStackProvider.notifier).showQueue();
          await tester.pumpAndSettle();
          expect(sheetRow, findsOneWidget);
          expect(find.byKey(const ValueKey('castStatusLine')), findsOneWidget);
          expect(overlay, findsNothing);
          handle.dispose();
        },
      );
    }

    for (final (size, scale, rows, seekClear) in <(Size, double, int, bool)>[
      (const Size(390, 844), 1.0, 3, false),
      (const Size(390, 480), 1.0, 2, false),
      (const Size(390, 380), 1.0, 1, true),
      (const Size(390, 480), 2.0, 1, false),
    ]) {
      testWidgets('peek at ${size.width.toInt()}x${size.height.toInt()} text '
          '$scale ($rows row${rows == 1 ? '' : 's'}): what sits under the sheet '
          'leaves the semantics tree, what is clear stays', (tester) async {
        final handle = tester.ensureSemantics();
        await open(tester, size: size, textScale: scale);
        expect(pauseInTree(tester), isTrue, reason: 'at rest');
        expect(seekInTree(), isTrue, reason: 'at rest');
        await peekFrom(tester, onActions(tester));
        expect(peekRows, findsNWidgets(rows));
        expect(
          pauseInTree(tester),
          isFalse,
          reason: 'the transport is covered',
        );
        expect(
          seekInTree(),
          seekClear,
          reason: seekClear
              ? 'the seek bar is clear'
              : 'the seek bar is covered',
        );
        handle.dispose();
      });
    }

    for (final (vp, gi) in <(double, double)>[
      (24, 24),
      (24, 32),
      (34, 34),
      (48, 48),
      (0, 0),
    ]) {
      testWidgets('system edge $vp/$gi: the action row centre claims, a start '
          'inside the real strip does not', (tester) async {
        tester.view
          ..padding = FakeViewPadding(bottom: vp)
          ..viewPadding = FakeViewPadding(bottom: vp)
          ..systemGestureInsets = FakeViewPadding(bottom: gi);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        addTearDown(tester.view.resetSystemGestureInsets);
        await open(tester);
        final strip = math.max(vp, gi);
        final centre = onActions(tester);
        expect(
          centre.dy,
          lessThan(844 - strip),
          reason: 'above the real strip',
        );
        var g = await hold(tester, centre, -120);
        expect(header, findsOneWidget, reason: 'claimed: the sheet tracks it');
        await g.up();
        await bounded(tester);
        expect(peekRows, findsNWidgets(3));
        if (strip == 0) return;
        // A fresh start inside the strip (gesture navigation's home swipe).
        await tester.binding.handlePopRoute();
        await bounded(tester);
        expect(header, findsNothing);
        g = await hold(tester, Offset(195, 844 - strip / 2), -120);
        expect(header, findsNothing, reason: 'the strip belongs to the OS');
        await g.up();
        await bounded(tester);
        expect(header, findsNothing);
      });
    }

    testWidgets('Escape at full closes the sheet, not the player', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.tap(queueAction);
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await bounded(tester);
      expect(queueOpen(container), isFalse);
      expect(expanded(container), isTrue, reason: 'one Escape, one step');
    });

    testWidgets('a slow pull down from the peek that takes away more than '
        'half of it closes the sheet', (tester) async {
      await open(tester);
      await peekFrom(tester, onActions(tester));
      final g = await hold(tester, tester.getCenter(header), 150, steps: 30);
      await g.up();
      await bounded(tester);
      expect(header, findsNothing);
      expect(peekRows, findsNothing);
    });

    testWidgets('a small wobble on the peek leaves it open', (tester) async {
      await open(tester);
      await peekFrom(tester, onActions(tester));
      final g = await hold(tester, tester.getCenter(header), 10, steps: 5);
      await g.up();
      await bounded(tester);
      expect(header, findsOneWidget);
      expect(peekRows, findsNWidgets(3));
    });

    testWidgets('the peek header keeps "Up Next" whole: the cast status gives '
        'way, not the title', (tester) async {
      await open(tester, casting: true);
      await peekFrom(tester, onActions(tester));
      expect(
        tester.renderObject<RenderParagraph>(header).didExceedMaxLines,
        isFalse,
      );
      expect(
        tester.getRect(header).right,
        lessThan(tester.getRect(castStatus).left),
      );
    });

    testWidgets('without casting the peek shows no cast status', (
      tester,
    ) async {
      await open(tester);
      await peekFrom(tester, onActions(tester));
      expect(header, findsOneWidget);
      expect(castStatus, findsNothing);
    });

    // QP1 P2b-2 + A5: the "Show Up Next" semantics action, on the hosted
    // layouts while the sheet is hidden.
    List<(SemanticsNode, int)> showUpNextActions(WidgetTester tester) {
      final found = <(SemanticsNode, int)>[];
      void visit(SemanticsNode node) {
        for (final id
            in node.getSemanticsData().customSemanticsActionIds ?? <int>[]) {
          if (CustomSemanticsAction.getAction(id)!.label == 'Show Up Next') {
            found.add((node, id));
          }
        }
        node.visitChildren((c) {
          visit(c);
          return true;
        });
      }

      visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
      return found;
    }

    for (final layout in <String>['classic', 'coverFirst', 'justTheMusic']) {
      testWidgets('$layout: the "Show Up Next" action sits on the track title '
          'node, raises the peek, and is gone once the sheet is up', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await open(tester, layout: layout);
        final actions = showUpNextActions(tester);
        expect(actions, hasLength(1), reason: 'hidden: offered, once');
        final (node, id) = actions.single;
        expect(
          node.getSemanticsData().label,
          contains('Track song-'),
          reason: 'announced with the track title',
        );
        expect(
          node.rect.height,
          lessThan(400),
          reason: 'not on the screen-wide node',
        );
        tester.semantics.performAction(
          find.semantics.byPredicate((n) => n.id == node.id),
          SemanticsAction.customAction,
          args: id,
        );
        await bounded(tester);
        expect(header, findsOneWidget);
        expect(peekRows, findsNWidgets(3));
        expect(
          showUpNextActions(tester),
          isEmpty,
          reason: 'the sheet has Expand',
        );
        handle.dispose();
      });

      testWidgets('$layout: the "Show Up Next" action is hidden mid-drag', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await open(tester, layout: layout);
        final g = await hold(tester, onActions(tester), -60);
        expect(header, findsOneWidget);
        expect(showUpNextActions(tester), isEmpty);
        await g.up();
        await bounded(tester);
        handle.dispose();
      });
    }

    testWidgets('a radio offers no "Show Up Next" action', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, snapshot: radio, layout: 'coverFirst');
      expect(showUpNextActions(tester), isEmpty);
      handle.dispose();
    });

    testWidgets('the Up Next layout offers no "Show Up Next" action', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await open(tester, layout: 'upNext');
      expect(showUpNextActions(tester), isEmpty);
      handle.dispose();
    });

    testWidgets('a tablet offers no "Show Up Next" action', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, layout: 'coverFirst', size: const Size(900, 1280));
      expect(showUpNextActions(tester), isEmpty);
      handle.dispose();
    });

    for (final layout in <String>['coverFirst', 'justTheMusic']) {
      group('QP1 P2b-2 $layout', () {
        Future<ProviderContainer> openL(
          WidgetTester tester, {
          PlaybackSnapshot snapshot = playback,
          Size size = const Size(390, 844),
          double textScale = 1,
          NavisPlaybackHandler? handler,
          bool expand = true,
          LyricsList lyrics = const LyricsList(),
        }) => open(
          tester,
          layout: layout,
          lyrics: lyrics,
          snapshot: snapshot,
          size: size,
          textScale: textScale,
          handler: handler,
          expand: expand,
        );

        testWidgets('at rest the sheet is mounted but shows nothing', (
          tester,
        ) async {
          await openL(tester);
          expect(header, findsNothing);
          expect(peekRows, findsNothing);
          expect(find.byType(NowPlayingQueueSheet), findsOneWidget);
        });

        for (final (name, where) in <(String, Finder Function())>[
          ('action row', () => actionRow),
          ('transport', () => pause),
        ]) {
          testWidgets('a slow drag up from the $name rests at the peek, the '
              'seek position is untouched', (tester) async {
            final handler = _RecordingLikePlaybackHandler();
            final container = await openL(tester, handler: handler);
            final g = await hold(tester, tester.getCenter(where().first), -120);
            expect(header, findsOneWidget, reason: 'the sheet tracks it');
            await g.up();
            await bounded(tester);
            expect(header, findsOneWidget);
            expect(peekRows, findsNWidgets(3));
            expect(queueOpen(container), isFalse);
            expect(expanded(container), isTrue);
            expect(tester.getTopLeft(find.byType(NowPlayingScreen)).dy, 0);
            expect(handler.seekCalls, 0);
            expect(handler.previews, isEmpty);
          });
        }

        testWidgets('a slow drag that starts on the seek bar never pulls the '
            'sheet (A4)', (tester) async {
          final container = await openL(tester);
          final g = await hold(tester, tester.getCenter(seek), -150);
          expect(header, findsNothing);
          await g.up();
          await tester.pumpAndSettle();
          expect(header, findsNothing);
          expect(expanded(container), isTrue);
        });

        testWidgets('a horizontal drag on the seek bar seeks, sheet hidden', (
          tester,
        ) async {
          final handler = _RecordingLikePlaybackHandler();
          await openL(tester, handler: handler);
          final g = await tester.startGesture(tester.getCenter(seek));
          await tester.pump(const Duration(milliseconds: 150));
          for (var i = 0; i < 6; i++) {
            await g.moveBy(const Offset(15, 0));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await g.up();
          await tester.pumpAndSettle();
          expect(handler.seekCalls, greaterThan(0));
          expect(header, findsNothing);
        });

        testWidgets('a horizontal swipe on the cover skips, sheet hidden', (
          tester,
        ) async {
          final handler = _TransportRecordingHandler();
          await openL(tester, handler: handler);
          await tester.flingFrom(onCover(tester), const Offset(-250, 0), 1800);
          await tester.pumpAndSettle();
          expect(handler.calls, contains('next'));
          expect(header, findsNothing);
        });

        testWidgets('a slow drag on the cover does nothing', (tester) async {
          final container = await openL(tester);
          final g = await hold(tester, onCover(tester), -150);
          expect(header, findsNothing);
          await g.up();
          await tester.pumpAndSettle();
          expect(header, findsNothing);
          expect(expanded(container), isTrue);
        });

        testWidgets('lyrics on: the band keeps its drag, the controls peek', (
          tester,
        ) async {
          await openL(
            tester,
            lyrics: LyricsList(
              structuredLyrics: <StructuredLyrics>[
                StructuredLyrics(
                  synced: false,
                  line: <LyricLine>[
                    for (var i = 0; i < 60; i++) LyricLine(value: 'Line $i'),
                  ],
                ),
              ],
            ),
          );
          await tester.tap(find.byTooltip('Lyrics'));
          await tester.pumpAndSettle();
          final scrollable = find.descendant(
            of: find.byWidgetPredicate(
              (w) =>
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>).value.startsWith(
                    'inline-lyrics-',
                  ),
            ),
            matching: find.byType(Scrollable),
          );
          double offset() =>
              tester.state<ScrollableState>(scrollable.first).position.pixels;
          expect(offset(), 0);
          final g = await hold(tester, const Offset(195, 250), -150);
          await g.up();
          await tester.pumpAndSettle();
          expect(offset(), greaterThan(0), reason: 'the lyrics scrolled');
          expect(header, findsNothing, reason: 'the band keeps its drag');
          await peekFrom(tester, onActions(tester));
          expect(header, findsOneWidget);
          expect(peekRows, findsNWidgets(3));
        });

        testWidgets('a strong fling up from the controls goes to the full '
            'queue (FL1), a moderate one stops at the peek', (tester) async {
          final container = await openL(tester);
          await tester.flingFrom(onActions(tester), const Offset(0, -150), 800);
          await bounded(tester);
          expect(queueOpen(container), isFalse);
          expect(peekRows, findsNWidgets(3));
          container.read(playerOverlayStackProvider.notifier).hideQueue();
          await tester.binding.handlePopRoute();
          await bounded(tester);
          expect(header, findsNothing);
          final spy = HapticsSpy.install(tester);
          await tester.flingFrom(
            onActions(tester),
            const Offset(0, -300),
            2400,
          );
          await bounded(tester);
          expect(queueOpen(container), isTrue);
          expect(sheetRow, findsOneWidget);
          expect(overlay, findsNothing);
          expect(await spy.take(tester), ['dragEnd']);
        });

        testWidgets('the Queue button raises the sheet to full, no overlay', (
          tester,
        ) async {
          final container = await openL(tester);
          await tester.tap(queueAction);
          await tester.pumpAndSettle();
          expect(queueOpen(container), isTrue);
          expect(sheetRow, findsOneWidget);
          expect(find.byType(QueueSheet), findsOneWidget);
          expect(overlay, findsNothing, reason: 'the sheet hosts the queue');
          expect(tester.takeException(), isNull);
        });

        testWidgets('showQueue on the open phone player lands in the sheet', (
          tester,
        ) async {
          final container = await openL(tester);
          container.read(playerOverlayStackProvider.notifier).showQueue();
          await tester.pumpAndSettle();
          expect(overlay, findsNothing);
          expect(sheetRow, findsOneWidget);
          container.read(playerOverlayStackProvider.notifier).hideQueue();
          await tester.pumpAndSettle();
          expect(sheetRow, findsNothing);
        });

        testWidgets('queue-only with Now Playing collapsed keeps the overlay', (
          tester,
        ) async {
          final container = await openL(tester, expand: false);
          container.read(playerOverlayStackProvider.notifier).showQueueOnly();
          await tester.pumpAndSettle();
          expect(overlay, findsOneWidget);
          container.read(playerOverlayStackProvider.notifier).expand();
          await tester.pumpAndSettle();
          expect(overlay, findsNothing);
          expect(sheetRow, findsOneWidget);
        });

        testWidgets('a radio has no sheet: the overlay opens as before', (
          tester,
        ) async {
          final container = await openL(tester, snapshot: radio);
          expect(find.byType(NowPlayingQueueSheet), findsNothing);
          container.read(playerOverlayStackProvider.notifier).showQueue();
          await tester.pumpAndSettle();
          expect(overlay, findsOneWidget);
        });

        testWidgets('Back: peek, hidden, then the player collapses', (
          tester,
        ) async {
          final container = await openL(tester);
          await peekFrom(tester, onActions(tester));
          expect(header, findsOneWidget);
          await tester.binding.handlePopRoute();
          await bounded(tester);
          expect(header, findsNothing);
          expect(expanded(container), isTrue);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(expanded(container), isFalse);
        });

        testWidgets('Escape at the peek closes the peek, then the player', (
          tester,
        ) async {
          final container = await openL(tester, size: const Size(390, 380));
          await peekFrom(tester, onActions(tester));
          expect(header, findsOneWidget);
          // Focus inside Now Playing (the one-row peek leaves Pause clear).
          FocusManager.instance.rootScope.descendants
              .firstWhere(
                (n) =>
                    n.canRequestFocus &&
                    n.context
                            ?.findAncestorWidgetOfExactType<
                              NowPlayingScreen
                            >() !=
                        null,
              )
              .requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await bounded(tester);
          expect(header, findsNothing);
          expect(expanded(container), isTrue, reason: 'one Escape, one step');
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(expanded(container), isFalse);
        });

        testWidgets('text 2.0 at 320x568: the thresholds reach a peek', (
          tester,
        ) async {
          await openL(tester, size: const Size(320, 568), textScale: 2);
          final g = await hold(tester, onActions(tester), -100);
          await g.up();
          await bounded(tester);
          expect(header, findsOneWidget);
        });

        testWidgets('the covered controls leave the semantics tree', (
          tester,
        ) async {
          final handle = tester.ensureSemantics();
          await openL(tester);
          expect(pauseInTree(tester), isTrue, reason: 'at rest');
          expect(seekInTree(), isTrue, reason: 'at rest');
          await peekFrom(tester, onActions(tester));
          expect(pauseInTree(tester), isFalse);
          expect(seekInTree(), isFalse);
          handle.dispose();
        });
      });
    }
  });

  group('NPW1 P2b What\'s Next queue sheet', () {
    const playback = PlaybackSnapshot(
      queueSongIds: <String>['song-1', 'song-2', 'song-3', 'song-4', 'song-5'],
      currentSongId: 'song-2',
      currentIndex: 1,
      playing: true,
      processingState: AudioProcessingState.ready,
      position: Duration(seconds: 42),
      duration: Duration(minutes: 3, seconds: 30),
      bufferedPosition: Duration(minutes: 1),
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
    );
    const radio = PlaybackSnapshot(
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
        stationId: 'r1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );
    final header = find.text('Up Next');
    final overlay = find.byKey(
      const ValueKey<String>('queueOverlayTranslation'),
    );
    final sheetRow = find.byKey(
      const ValueKey<String>('nowPlayingQueueSheetRow'),
    );
    final queueButton = find.byKey(
      const ValueKey<String>('nowPlayingUpNextQueueButton'),
    );

    final halfHeader = find.byKey(
      const ValueKey<String>('nowPlayingHalfHeader'),
    );

    // FL1: a strong fling from the peek opens the queue in one motion (a
    // moderate one would stop at half first).
    Future<void> flingToFull(WidgetTester tester) async {
      await tester.flingFrom(
        tester.getCenter(header),
        const Offset(0, -300),
        2400,
      );
      await tester.pumpAndSettle();
    }

    Future<ProviderContainer> open(
      WidgetTester tester, {
      PlaybackSnapshot snapshot = playback,
      Size size = const Size(390, 844),
      bool expand = true,
      ValueNotifier<PlaybackSnapshot>? playing,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(playback: snapshot, playing: playing),
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                nowPlayingLayout: 'upNext',
              ),
            ),
          ),
          songByIdProvider.overrideWith(
            (ref, id) => Stream.value(
              SongsTableData(
                id: id,
                title: 'Track $id',
                artistName: 'Row Artist',
                albumName: 'Row Album',
                duration: 180,
                isProvisional: false,
                isExternal: false,
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      if (expand) {
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
      }
      return container;
    }

    bool queueOpen(ProviderContainer container) =>
        container.read(queueOverlayVisibleProvider);
    bool expanded(ProviderContainer container) =>
        container.read(playerSheetExpandedProvider);

    testWidgets('the Queue button raises the sheet to full, with no overlay', (
      tester,
    ) async {
      final container = await open(tester);
      expect(sheetRow, findsNothing, reason: 'peek: no queue yet');
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
      expect(sheetRow, findsOneWidget);
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(overlay, findsNothing, reason: 'the sheet hosts the queue');
      expect(find.byIcon(Icons.expand_more), findsWidgets);
      expect(find.byTooltip('Collapse Queue'), findsOneWidget);
      expect(find.byTooltip('Close'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('queue-only with Now Playing collapsed keeps the overlay, '
        'expanding hands the queue to the sheet', (tester) async {
      final container = await open(tester, expand: false);
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await tester.pumpAndSettle();
      expect(overlay, findsOneWidget);
      expect(sheetRow, findsNothing);
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      expect(overlay, findsNothing);
      expect(sheetRow, findsOneWidget);
      expect(queueOpen(container), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Back at full returns to the peek, a second Back collapses', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse);
      expect(expanded(container), isTrue);
      expect(sheetRow, findsNothing);
      expect(header, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse);
    });

    testWidgets('Escape at full closes the sheet, not the player', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse);
      expect(expanded(container), isTrue, reason: 'one Escape, one step');
      expect(header, findsOneWidget);
    });

    testWidgets('Back at half returns to the peek, the next Back collapses '
        'the player', (tester) async {
      final container = await open(tester);
      await tester.flingFrom(
        tester.getCenter(header),
        const Offset(0, -100),
        800,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      expect(halfHeader, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      expect(halfHeader, findsNothing, reason: 'Back at half is the peek');
      expect(expanded(container), isTrue);
      expect(queueOpen(container), isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse);
      expect(tester.takeException(), isNull);
    });

    Future<void> slowDragToHalf(WidgetTester tester) async {
      final g = await tester.startGesture(tester.getCenter(header));
      for (var i = 0; i < 12; i++) {
        await g.moveBy(const Offset(0, -10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 300));
      await g.up();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
    }

    Future<void> backAtHalfIsPeek(
      WidgetTester tester,
      ProviderContainer container,
    ) async {
      expect(halfHeader, findsOneWidget, reason: 'reached half');
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 2));
      expect(
        expanded(container),
        isTrue,
        reason: 'Back at half keeps Now Playing',
      );
      expect(halfHeader, findsNothing, reason: 'Back at half is the peek');
      expect(tester.takeException(), isNull);
    }

    testWidgets(
      'BH1 control: Back after a slow finger drag to half is the peek',
      (tester) async {
        final container = await open(tester);
        await slowDragToHalf(tester);
        await backAtHalfIsPeek(tester, container);
      },
    );

    Future<ProviderContainer> openAfterGap(WidgetTester tester) async {
      final playing = ValueNotifier<PlaybackSnapshot>(playback);
      addTearDown(playing.dispose);
      final container = await open(tester, playing: playing, expand: false);
      playing.value = const PlaybackSnapshot.idle();
      await tester.pump(const Duration(milliseconds: 50));
      playing.value = playback;
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('BH1: Back at half after a short playback gap (queue replaced) '
        'is the peek, then the next Back collapses', (tester) async {
      final container = await openAfterGap(tester);
      await slowDragToHalf(tester);
      await backAtHalfIsPeek(tester, container);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(seconds: 2));
      expect(
        expanded(container),
        isFalse,
        reason: 'Back at the peek collapses',
      );
    });

    testWidgets('BH1: Back closes inline lyrics, not the player, after a '
        'short playback gap', (tester) async {
      final container = await openAfterGap(tester);
      final lyricsOff = find.byIcon(Icons.lyrics).evaluate().length;
      await tester.tap(find.byKey(const ValueKey('nowPlayingLyricsAction')));
      await tester.pump(const Duration(seconds: 2));
      expect(
        find.byIcon(Icons.lyrics).evaluate().length,
        isNot(lyricsOff),
        reason: 'lyrics are on',
      );
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(seconds: 2));
      expect(expanded(container), isTrue, reason: 'Back closes the lyrics');
      expect(find.byIcon(Icons.lyrics).evaluate().length, lyricsOff);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a fling down from half goes to the peek, from full to the '
        'peek too', (tester) async {
      final container = await open(tester);
      await flingToFull(tester);
      await tester.flingFrom(
        tester.getTopLeft(sheetRow) + const Offset(100, -16),
        const Offset(0, 400),
        1200,
      );
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse);
      expect(halfHeader, findsNothing, reason: 'full to the peek, not half');
      expect(expanded(container), isTrue);
    });

    testWidgets('one haptic per open and per close: button, drag, Back', (
      tester,
    ) async {
      final container = await open(tester);
      final spy = HapticsSpy.install(tester);
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      expect(await spy.take(tester), ['dragEnd'], reason: 'button open');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(await spy.take(tester), ['dragEnd'], reason: 'Back close');
      await flingToFull(tester);
      expect(queueOpen(container), isTrue);
      expect(await spy.take(tester), ['dragEnd'], reason: 'drag open');
      await tester.flingFrom(
        tester.getTopLeft(sheetRow) + const Offset(100, -16),
        const Offset(0, 400),
        1200,
      );
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse);
      expect(await spy.take(tester), ['dragEnd'], reason: 'drag close');
    });

    testWidgets('drag up on the peek opens, a drag down on the header closes '
        'without collapsing the player', (tester) async {
      final container = await open(tester);
      await flingToFull(tester);
      expect(queueOpen(container), isTrue);
      expect(sheetRow, findsOneWidget);
      await tester.flingFrom(
        tester.getCenter(sheetRow),
        const Offset(0, 500),
        1200,
      );
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse);
      expect(expanded(container), isTrue);
      expect(sheetRow, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a drag down on the cover still collapses the player', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.flingFrom(
        tester.getCenter(find.byType(NowPlayingCover)),
        const Offset(0, 500),
        1200,
      );
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse);
    });

    testWidgets('a list drag at full never moves the player sheet', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      // The five-row queue has no scroll extent: the list takes no drag, so
      // the player's own drag would see it were it not switched off.
      await tester.dragFrom(
        tester.getCenter(find.byType(QueueTrackRow).first),
        const Offset(0, 40),
      );
      await tester.pumpAndSettle();
      expect(expanded(container), isTrue);
      await tester.flingFrom(
        tester.getCenter(find.byType(QueueTrackRow).last),
        const Offset(0, -200),
        800,
      );
      await tester.pumpAndSettle();
      expect(expanded(container), isTrue);
      expect(queueOpen(container), isTrue);
    });

    testWidgets('a provider-side close (tab change, quick search) at full '
        'returns to the peek with the player open', (tester) async {
      final container = await open(tester);
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      expect(sheetRow, findsOneWidget);
      container.read(playerOverlayStackProvider.notifier).hideQueue();
      await tester.pumpAndSettle();
      expect(expanded(container), isTrue);
      expect(sheetRow, findsNothing);
      expect(header, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a pull at the list top drags the sheet down, a swipe on a '
        'row and a reorder handle grab leave it at full', (tester) async {
      final container = await open(tester);
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      final firstRow = tester.getCenter(find.byType(QueueTrackRow).first);
      await tester.dragFrom(firstRow, const Offset(-60, 0));
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue, reason: 'a horizontal swipe');
      await tester.flingFrom(
        tester.getCenter(find.byType(QueueTrackRow).first),
        const Offset(0, 500),
        1200,
      );
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse, reason: 'pull at the top');
      expect(expanded(container), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a slow drag to the top and a touch during the open settle '
        'both end with the route and the sheet agreeing', (tester) async {
      final container = await open(tester);
      final gesture = await tester.startGesture(tester.getCenter(header));
      for (var i = 0; i < 14; i++) {
        await gesture.moveBy(const Offset(0, -50));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue, reason: 'slow drag past full');
      expect(sheetRow, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse);
      expect(sheetRow, findsNothing, reason: 'the sheet followed the route');
      expect(expanded(container), isTrue);
      // A finger lands while the open settle is still running.
      await tester.tap(queueButton);
      await tester.pump(const Duration(milliseconds: 60));
      final touch = await tester.startGesture(const Offset(200, 500));
      await touch.moveBy(const Offset(0, 120));
      await touch.up();
      await tester.pumpAndSettle();
      expect(
        queueOpen(container),
        sheetRow.evaluate().isNotEmpty,
        reason: 'route and sheet agree after an interrupted settle',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the Now Playing tickers run at full and the settle ends', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      expect(
        TickerMode.of(tester.element(find.byType(NowPlayingScreen))),
        isTrue,
      );
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('rotating at full closes the queue, portrait is at the peek', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      setAdaptiveTestViewport(tester, const Size(844, 390));
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse);
      expect(overlay, findsNothing);
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await tester.pumpAndSettle();
      expect(sheetRow, findsNothing);
      expect(header, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a radio has no sheet: the overlay opens as before', (
      tester,
    ) async {
      final container = await open(tester, snapshot: radio);
      expect(header, findsNothing);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(overlay, findsOneWidget);
      expect(sheetRow, findsNothing);
    });

    testWidgets('the sheet names itself and offers the one action that works '
        'at each stop', (tester) async {
      final container = await open(tester);
      final handle = tester.ensureSemantics();
      final peekNode = tester.getSemantics(
        find.byKey(const ValueKey<String>('nowPlayingUpNextQueueButton')),
      );
      expect(peekNode, isNotNull);
      final sheet = find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == 'Up Next',
      );
      Map<String, VoidCallback> actions() => <String, VoidCallback>{
        for (final e
            in tester
                .widget<Semantics>(sheet)
                .properties
                .customSemanticsActions!
                .entries)
          e.key.label!: e.value,
      };
      expect(sheet, findsOneWidget);
      expect(actions().keys, ['Expand Queue']);
      expect(tester.widget<Semantics>(sheet).properties.value, 'Collapsed');
      actions()['Expand Queue']!();
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
      expect(actions().keys, ['Collapse Queue']);
      expect(tester.widget<Semantics>(sheet).properties.value, 'Expanded');
      actions()['Collapse Queue']!();
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse);
      expect(actions().keys, ['Expand Queue']);
      handle.dispose();
    });

    Future<void> openFull(WidgetTester tester) async {
      await tester.tap(queueButton);
      await tester.pumpAndSettle();
      expect(sheetRow, findsOneWidget);
    }

    Offset firstRowCenter(WidgetTester tester) =>
        tester.getCenter(find.byType(QueueTrackRow).first);

    testWidgets('F1 a long-press reorder at the top of a short queue does not '
        'throw and the sheet stays at full', (tester) async {
      final container = await open(tester);
      await openFull(tester);
      final topBefore = tester.getTopLeft(sheetRow).dy;
      final start = firstRowCenter(tester);
      final gesture = await tester.startGesture(start);
      // The tracker captures the first downward step (the list is at its top,
      // so the sheet is a hair under full); the long press then starts the
      // reorder and takes the gesture from it.
      await gesture.moveBy(const Offset(0, 3));
      await tester.pump(const Duration(milliseconds: 700));
      for (var i = 1; i <= 4; i++) {
        await gesture.moveTo(start + Offset(0, 6.0 * i));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.moveTo(start);
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(queueOpen(container), isTrue);
      expect(tester.getTopLeft(sheetRow).dy, closeTo(topBefore, 0.5));
    });

    testWidgets('F1 the queue list keeps its state when the sheet leaves '
        'full by a small drag', (tester) async {
      await open(tester);
      await openFull(tester);
      final before = tester.element(find.byType(QueueSheet));
      final gesture = await tester.startGesture(tester.getCenter(sheetRow));
      await gesture.moveBy(const Offset(0, 20));
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(
        identical(tester.element(find.byType(QueueSheet)), before),
        isTrue,
        reason: 'the QueueSheet element was remounted',
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('F2 the player collapsing under a held drag does not leave '
        'the sheet stuck: re-expand and showQueue reach full', (tester) async {
      final container = await open(tester);
      await openFull(tester);
      final topFull = tester.getTopLeft(sheetRow).dy;
      final gesture = await tester.startGesture(tester.getCenter(sheetRow));
      await gesture.moveBy(const Offset(0, 40));
      await tester.pump(const Duration(milliseconds: 16));
      final stack = container.read(playerOverlayStackProvider.notifier);
      stack.collapse();
      await tester.pumpAndSettle();
      stack.expand();
      await tester.pumpAndSettle();
      stack.showQueue();
      await tester.pumpAndSettle();
      expect(sheetRow, findsOneWidget);
      expect(tester.getTopLeft(sheetRow).dy, closeTo(topFull, 0.5));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(queueOpen(container), isTrue);
      expect(tester.getTopLeft(sheetRow).dy, closeTo(topFull, 0.5));
    });

    testWidgets('F2 Back after a reorder took the drag from the sheet '
        'settles it to the peek', (tester) async {
      final container = await open(tester);
      await openFull(tester);
      final gesture = await tester.startGesture(firstRowCenter(tester));
      await gesture.moveBy(const Offset(0, 3));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse);
      expect(sheetRow, findsNothing, reason: 'settled to the peek');
      expect(header, findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('F3 Back during a held drag at full closes it once; the '
        'release does not reopen it', (tester) async {
      final container = await open(tester);
      await openFull(tester);
      final spy = HapticsSpy.install(tester);
      final gesture = await tester.startGesture(tester.getCenter(sheetRow));
      await gesture.moveBy(const Offset(0, 24));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(queueOpen(container), isFalse, reason: 'no reopen on release');
      expect(sheetRow, findsNothing);
      expect(await spy.take(tester), ['dragEnd'], reason: 'one close haptic');
    });

    testWidgets('C1 at full the Now Playing controls are out of semantics '
        'and focus traversal', (tester) async {
      await open(tester);
      final handle = tester.ensureSemantics();
      // The column's own play button, not the sheet row's.
      Element columnPause() {
        final inRow = find
            .descendant(of: sheetRow, matching: find.byTooltip('Pause'))
            .evaluate()
            .toSet();
        return find
            .byTooltip('Pause')
            .evaluate()
            .firstWhere((e) => !inRow.contains(e));
      }

      (int, int) excluding(Element e) {
        var focus = 0;
        var semantics = 0;
        e.visitAncestorElements((a) {
          final w = a.widget;
          if (w is ExcludeFocus && w.excluding) focus++;
          if (w is ExcludeSemantics && w.excluding) semantics++;
          return true;
        });
        return (focus, semantics);
      }

      final peek = excluding(columnPause());
      await openFull(tester);
      final full = excluding(columnPause());
      expect(full.$1, peek.$1 + 1, reason: 'ExcludeFocus at full');
      expect(full.$2, peek.$2 + 1, reason: 'ExcludeSemantics at full');
      handle.dispose();
    });

    testWidgets('F4 queue-only then expand keeps the queue on top: Back '
        'closes the queue, not the player', (tester) async {
      final container = await open(tester, expand: false);
      final stack = container.read(playerOverlayStackProvider.notifier);
      stack.showQueueOnly();
      stack.expand();
      await tester.pumpAndSettle();
      expect(container.read(playerOverlayStackProvider), <PlayerOverlayRoute>[
        PlayerOverlayRoute.nowPlaying,
        PlayerOverlayRoute.queue,
      ]);
      stack.hideQueue();
      expect(container.read(playerOverlayStackProvider), <PlayerOverlayRoute>[
        PlayerOverlayRoute.nowPlaying,
      ]);
    });
  });

  group('N2a Classic in the shell', () {
    final nowPlaying = find.byType(NowPlayingScreen);
    final pause = find.descendant(
      of: nowPlaying,
      matching: find.byTooltip('Pause'),
    );
    final cover = find.byType(NowPlayingCover);
    final floating = find.byKey(
      const ValueKey<String>('queueOverlayTranslation'),
    );
    final sidePanel = find.byKey(const ValueKey<String>('sidePanel'));

    Future<ProviderContainer> open(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot playback = _activePlayback,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(playback: playback),
      );
      await _pinClassicNowPlaying(container);
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await _pinClassicNowPlaying(container);
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      return container;
    }

    Future<void> flingOnControls(WidgetTester tester, double dy) async {
      // An empty queue shows no transport: use the right-hand column then.
      final from = pause.evaluate().isEmpty
          ? tester.getRect(nowPlaying).centerRight - const Offset(200, 0)
          : tester.getCenter(pause);
      await tester.flingFrom(from, Offset(0, dy), 1000);
      await tester.pumpAndSettle();
    }

    testWidgets('1194x834: a fling up on the controls shows the floating '
        'queue and keeps Now Playing open', (tester) async {
      final container = await open(tester, const Size(1194, 834));
      await flingOnControls(tester, -400);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      expect(floating, findsOneWidget);
      expect(container.read(playerSheetExpandedProvider), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('1376x1032: a fling up on the controls docks the side '
        'panel', (tester) async {
      final container = await open(tester, const Size(1376, 1032));
      await flingOnControls(tester, -400);
      expect(sidePanel, findsOneWidget);
      expect(container.read(playerSheetExpandedProvider), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('1194x834 radio (empty queue): a fling up does not throw', (
      tester,
    ) async {
      final container = await open(
        tester,
        const Size(1194, 834),
        playback: _activePlayback.copyWith(
          queueSongIds: const <String>[],
          currentSongId: null,
          currentIndex: null,
          radioStation: const RadioStationMetadata(
            stationId: 'radio-1',
            stationName: 'Test Radio',
            streamUrl: 'https://example.com/radio',
          ),
        ),
      );
      await flingOnControls(tester, -400);
      expect(tester.takeException(), isNull);
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    for (final size in const <Size>[Size(1194, 834), Size(951, 669)]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: a fling '
          'down on the controls collapses Now Playing', (tester) async {
        final container = await open(tester, size);
        await flingOnControls(tester, 400);
        expect(container.read(playerSheetExpandedProvider), isFalse);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('1280x800: the side panel restacks Now Playing and closing '
        'it restores the side form, one screen throughout', (tester) async {
      final container = await open(tester, const Size(1280, 800));
      final state = tester.state(nowPlaying);
      expect(tester.getRect(cover).right, lessThan(tester.getRect(pause).left));
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(sidePanel, findsOneWidget);
      expect(tester.getRect(nowPlaying).width, 880);
      expect(tester.getRect(cover).bottom, lessThan(tester.getRect(pause).top));
      container.read(playerOverlayStackProvider.notifier).hideQueue();
      await tester.pumpAndSettle();
      expect(tester.getRect(nowPlaying).width, 1280);
      expect(tester.getRect(cover).right, lessThan(tester.getRect(pause).left));
      expect(tester.state(nowPlaying), same(state));
      expect(tester.takeException(), isNull);
    });
  });

  group('side panel (S4) desktop', () {
    const radio = PlaybackSnapshot(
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
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );
    final panel = find.byKey(const ValueKey<String>('sidePanel'));
    Finder byKey(String key) => find.byKey(ValueKey<String>(key));
    Rect pageRect(WidgetTester tester) =>
        tester.getRect(find.byType(DesktopNavigationPresentationScope));
    double barTop(WidgetTester tester) =>
        tester.getTopLeft(byKey('desktopPlayerBar')).dy;
    AppSettingsModel settings(ProviderContainer c) =>
        c.read(appSettingsProvider).requireValue;

    Future<ProviderContainer> pumpPanel(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot playback = _activePlayback,
      bool? open,
      String? tab,
      String? style,
      DesktopWindowController? window,
      bool casting = false,
      bool reduce = false,
      double? textScale,
      TextDirection? direction,
      bool settle = true,
      List<Override> extra = const <Override>[],
      ValueNotifier<PlaybackSnapshot>? playing,
      LyricsList lyrics = const LyricsList(),
    }) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          FakeAccessibilityFeatures(disableAnimations: reduce);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      if (textScale != null) {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(
            desktopRuntime: true,
            playback: playback,
            playing: playing,
            lyrics: lyrics,
          ),
          ...extra,
          songByIdProvider.overrideWith(
            (ref, songId) => Stream.value(_longMetadataSong),
          ),
          if (window != null)
            desktopWindowControllerProvider.overrideWith((ref) => window),
          if (casting) ...<Override>[
            castingEnabledProvider.overrideWithValue(true),
            connectivityProvider.overrideWith((_) => const Stream.empty()),
            eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
            equalizerProvider.overrideWith(FakeEqController.new),
          ],
        ],
      );
      await _pinClassicNowPlaying(container);
      if (open != null || tab != null) {
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateDesktopSidePanel(open: open, tab: tab);
      }
      if (style != null) {
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateDesktopSidePanelStyle(style);
      }
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: direction == null
              ? testNavisApp
              : NavisApp(
                  splashFactory: NoSplash.splashFactory,
                  debugTextDirection: direction,
                ),
        ),
      );
      if (settle) {
        await tester.pumpAndSettle();
      }
      return container;
    }

    Future<void> resize(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
    }

    // NT1: a toast centres on the whole window, never on the page beside
    // the sidebar or the docked panel.
    for (final open in <bool>[true, false]) {
      testWidgets('1440x900: a toast centres on the window, panel '
          '${open ? 'open' : 'closed'}', (tester) async {
        await pumpPanel(tester, const Size(1440, 900), open: open);
        expect(panel, open ? findsOneWidget : findsNothing);
        AppNoticeScope.maybeOf(
          tester.element(find.byType(DesktopNavigationPresentationScope)),
        )!.show(message: 'Centred', duration: const Duration(seconds: 30));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        final pill = find.byKey(const ValueKey<String>('appNoticePill'));
        expect(tester.getCenter(pill).dx, closeTo(720, 1));
        await tester.pump(const Duration(seconds: 31));
        await tester.pumpAndSettle();
      });
    }

    testWidgets('1280x800: the buttons dock the panel beside the page', (
      tester,
    ) async {
      final container = await pumpPanel(tester, const Size(1280, 800));
      expect(panel, findsNothing);

      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      final rect = tester.getRect(panel);
      expect(rect.width, 360);
      expect(rect.right, 1280);
      expect(rect.bottom, closeTo(barTop(tester), 0.5));
      expect(pageRect(tester).right, closeTo(920, 1));
      // Docked, so never the queue route: no overlay, no back/Esc handling.
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(settings(container).desktopSidePanelOpen, isTrue);
      expect(settings(container).desktopSidePanelTab, 'queue');

      await tester.tapAt(const Offset(500, 300));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget, reason: 'a page tap leaves it docked');

      // The Info button switches tab while open, then closes on a repeat.
      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
      expect(settings(container).desktopSidePanelTab, 'info');
      expect(settings(container).desktopSidePanelOpen, isTrue);
      await tester.tap(byKey('sidePanelTab-queue'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingInfoSidePanel), findsNothing);
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(settings(container).desktopSidePanelTab, 'queue');

      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(settings(container).desktopSidePanelOpen, isFalse);
      expect(pageRect(tester).right, closeTo(1280, 1));

      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing, reason: 'the same tab closes it');

      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('sidePanelClose'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(settings(container).desktopSidePanelOpen, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('persisted Info docks on the first settled frame', (
      tester,
    ) async {
      await pumpPanel(tester, const Size(1920, 1080), open: true, tab: 'info');
      expect(panel, findsOneWidget);
      expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
      expect(tester.getRect(panel).right, 1920);
      expect(tester.takeException(), isNull);
    });

    testWidgets('no playback shows no panel, the persisted choice stays', (
      tester,
    ) async {
      final none = _activePlayback.copyWith(
        queueSongIds: const <String>[],
        currentSongId: null,
      );
      final container = await pumpPanel(
        tester,
        const Size(1920, 1080),
        playback: none,
        open: true,
        tab: 'info',
      );
      expect(panel, findsNothing);
      expect(settings(container).desktopSidePanelOpen, isTrue);
    });

    testWidgets('1024x768: the queue is an overlay; scrim and Esc close it, '
        'the persisted flag stays', (tester) async {
      final container = await pumpPanel(tester, const Size(1024, 768));
      final before = pageRect(tester);
      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      expect(tester.getRect(panel).right, 1024);
      expect(tester.getRect(panel).width, 360);
      expect(pageRect(tester), before, reason: 'the page does not move');
      expect(settings(container).desktopSidePanelOpen, isFalse);

      await tester.tapAt(const Offset(300, 300));
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(panel, findsNothing);

      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(settings(container).desktopSidePanelOpen, isFalse);
      expect(settings(container).desktopSidePanelTab, 'info');
      expect(tester.takeException(), isNull);
    });

    testWidgets('docks from 1200; resizing across it hides, restores and '
        'converts an open overlay', (tester) async {
      final container = await pumpPanel(tester, const Size(1199, 800));
      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      // Widening with the overlay open: the guard docks it, route gone.
      await resize(tester, const Size(1200, 800));
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(tester.getRect(panel).right, 1200);
      expect(settings(container).desktopSidePanelOpen, isTrue);

      // Shrinking hides it but keeps the persisted choice; no overlay.
      await resize(tester, const Size(1100, 800));
      expect(panel, findsNothing);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(settings(container).desktopSidePanelOpen, isTrue);

      // R3: out and back across 1200 never leaves a stray overlay.
      await resize(tester, const Size(1280, 800));
      expect(tester.getRect(panel).right, 1280);
      await resize(tester, const Size(1024, 768));
      expect(panel, findsNothing);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      await resize(tester, const Size(1280, 800));
      expect(panel, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the diagnostics player-overlay queue call at 1280 docks the '
        'panel instead (R3)', (tester) async {
      final container = await pumpPanel(tester, const Size(1280, 800));
      final controller = container.read(playerOverlayStackProvider.notifier);
      // The endpoint's exact sequence (sync_diagnostics_server.dart,
      // /v1/presentation/player-overlay): hide, one frame, show silently.
      controller.hideQueue();
      await tester.pump();
      controller.showQueueOnly(haptic: false);
      await tester.pumpAndSettle();
      // Pinned: the response reads the stack after the frame, so it reports
      // the queue route as already gone and the panel docked.
      expect(container.read(playerOverlayStackProvider), isEmpty);
      expect(tester.getRect(panel).right, 1280);
      expect(settings(container).desktopSidePanelOpen, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a queue route raised at 1280 docks the Queue tab even when '
        'Info was saved (R3)', (tester) async {
      final container = await pumpPanel(
        tester,
        const Size(1280, 800),
        tab: 'info',
      );
      container
          .read(playerOverlayStackProvider.notifier)
          .showQueueOnly(haptic: false);
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(find.byType(NowPlayingInfoSidePanel), findsNothing);
      expect(settings(container).desktopSidePanelTab, 'queue');
    });

    testWidgets('widening past 1200 with the overlay open shows the docked '
        'panel in the same frame', (tester) async {
      await pumpPanel(tester, const Size(1199, 800));
      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);

      tester.view.physicalSize = const Size(1280, 800);
      await tester.pump();
      expect(panel, findsOneWidget, reason: 'no frame without a panel');
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
    });

    testWidgets('a queue route after an Info overlay was widened and closed '
        'docks the Queue tab', (tester) async {
      final container = await pumpPanel(tester, const Size(1199, 800));
      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);

      tester.view.physicalSize = const Size(1280, 800);
      await tester.pumpAndSettle();
      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);

      container
          .read(playerOverlayStackProvider.notifier)
          .showQueueOnly(haptic: false);
      await tester.pumpAndSettle();
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(find.byType(NowPlayingInfoSidePanel), findsNothing);
      expect(settings(container).desktopSidePanelTab, 'queue');
    });

    testWidgets('two quick toggles at 1280 both count: the second sees the '
        'first', (tester) async {
      final container = await pumpPanel(tester, const Size(1280, 800));
      // No pump between the taps: the settings stream has not re-emitted.
      await tester.tap(byKey('desktopQueueButton'));
      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      expect(settings(container).desktopSidePanelOpen, isFalse);
      expect(panel, findsNothing);

      await tester.tap(byKey('desktopQueueButton'));
      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(settings(container).desktopSidePanelOpen, isTrue);
      expect(settings(container).desktopSidePanelTab, 'info');
      expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    Future<void> ctrlJ(WidgetTester tester) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    testWidgets('Ctrl+J toggles the docked panel at 1280', (tester) async {
      final container = await pumpPanel(tester, const Size(1280, 800));
      await ctrlJ(tester);
      expect(panel, findsOneWidget);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      await ctrlJ(tester);
      expect(panel, findsNothing);
      expect(settings(container).desktopSidePanelOpen, isFalse);
    });

    testWidgets('Ctrl+J toggles the overlay at 1024', (tester) async {
      final container = await pumpPanel(tester, const Size(1024, 768));
      await ctrlJ(tester);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      await ctrlJ(tester);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
    });

    testWidgets('the button of the tab on screen is primary; the count of '
        'actions is unchanged', (tester) async {
      await pumpPanel(tester, const Size(1280, 800), open: true);
      final primary = Theme.of(tester.element(byKey('desktopPlayerBar')))
          .colorScheme
          .primary;
      Color? colorOf(String key) => tester
          .widget<Icon>(
            find.descendant(of: byKey(key), matching: find.byType(Icon)).first,
          )
          .color;
      expect(colorOf('desktopQueueButton'), primary);
      expect(colorOf('desktopPlayerMediaInfoButton'), isNot(primary));
      await tester.tap(byKey('desktopPlayerMediaInfoButton'));
      await tester.pumpAndSettle();
      expect(colorOf('desktopPlayerMediaInfoButton'), primary);
      expect(colorOf('desktopQueueButton'), isNot(primary));
      expect(byKey('desktopPlayerCastButton'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('casting on at 1280 docks beside a one-row bar', (
      tester,
    ) async {
      await pumpPanel(tester, const Size(1280, 800), casting: true, open: true);
      expect(panel, findsOneWidget);
      expect(byKey('desktopPlayerCastButton'), findsOneWidget);
      expect(tester.getSize(byKey('desktopPlayerBar')), const Size(1280, 72));
      expect(tester.takeException(), isNull);
    });

    testWidgets('radio shows the radio line and disables Queue and Info', (
      tester,
    ) async {
      await pumpPanel(
        tester,
        const Size(1280, 800),
        playback: radio,
        open: true,
      );
      expect(panel, findsOneWidget);
      expect(find.text('Queue is unavailable for radio'), findsWidgets);
      expect(
        desktopActionButton(tester, 'desktopQueueButton').onPressed,
        isNull,
      );
      expect(
        desktopActionButton(tester, 'desktopPlayerMediaInfoButton').onPressed,
        isNull,
      );
      await tester.tap(byKey('sidePanelTab-info'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('RTL docks the panel at the left edge', (tester) async {
      await pumpPanel(
        tester,
        const Size(1280, 800),
        open: true,
        direction: TextDirection.rtl,
      );
      final rect = tester.getRect(panel);
      expect(rect.left, 0);
      expect(rect.width, 360);
      expect(tester.takeException(), isNull);
    });

    for (final tab in const <String>['queue', 'info']) {
      testWidgets('text 2.0 at 1280 ($tab): the header grows, no overflow', (
        tester,
      ) async {
        await pumpPanel(
          tester,
          const Size(1280, 800),
          open: true,
          tab: tab,
          textScale: 2,
        );
        expect(panel, findsOneWidget);
        expect(tester.getSize(panel).width, 360);
        expectSidePanelLabelsUnclipped(tester);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Reduced Motion: the docked panel and the overlay are in '
        'place after one pump', (tester) async {
      await pumpPanel(
        tester,
        const Size(1280, 800),
        open: true,
        reduce: true,
        settle: false,
      );
      // The settings stream lands on a later frame than the first build.
      for (var i = 0; i < 100 && panel.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(panel, findsOneWidget);
      // Measured against the page: the whole shell may still be settling.
      expect(
        tester.getRect(panel).left,
        closeTo(pageRect(tester).right, 0.01),
        reason: 'the panel itself travels nothing',
      );
      await tester.pumpAndSettle();

      await resize(tester, const Size(1024, 768));
      await tester.tap(byKey('desktopQueueButton'));
      await tester.pump();
      expect(tester.getRect(panel).right, 1024, reason: 'nothing travels');
      expect(tester.takeException(), isNull);
    });

    testWidgets('tab order runs page, panel, then the player bar', (
      tester,
    ) async {
      await pumpPanel(tester, const Size(1280, 800), open: true);
      NumericFocusOrder orderOf(Finder child) =>
          tester
                  .widget<FocusTraversalOrder>(
                    find
                        .ancestor(
                          of: child,
                          matching: find.byType(FocusTraversalOrder),
                        )
                        .first,
                  )
                  .order
              as NumericFocusOrder;
      expect(orderOf(panel).order, 25);
      expect(
        orderOf(find.byType(DesktopNavigationPresentationScope)).order,
        20,
      );
      expect(orderOf(byKey('desktopPlayerBar')).order, 30);
    });

    testWidgets('1200x800 with the panel docked: every tab lays out in '
        'the 599 px page', (tester) async {
      final container = await pumpPanel(
        tester,
        const Size(1200, 800),
        open: true,
      );
      expect(pageRect(tester).width, closeTo(599, 1));
      final router = container.read(appRouterProvider);
      for (final route in <String>[
        AppRoutes.library,
        AppRoutes.search,
        AppRoutes.settings,
        AppRoutes.home,
      ]) {
        router.go(route);
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget, reason: route);
        expect(tester.takeException(), isNull, reason: route);
      }
    });

    group('S4b floating', () {
      Future<void> setStyle(
        WidgetTester tester,
        ProviderContainer container,
        String style,
      ) async {
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateDesktopSidePanelStyle(style);
        await tester.pumpAndSettle();
      }

      testWidgets('floating 1280x800: the queue is an overlay over the page', (
        tester,
      ) async {
        final container = await pumpPanel(
          tester,
          const Size(1280, 800),
          style: 'floating',
        );
        final before = pageRect(tester);
        await tester.tap(byKey('desktopQueueButton'));
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        expect(tester.getRect(panel).width, 360);
        expect(tester.getRect(panel).right, 1280);
        expect(pageRect(tester), before, reason: 'the page does not move');
        expect(settings(container).desktopSidePanelOpen, isFalse);

        await tester.tapAt(const Offset(300, 300));
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(panel, findsNothing);

        await tester.tap(byKey('desktopPlayerMediaInfoButton'));
        await tester.pumpAndSettle();
        expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(settings(container).desktopSidePanelTab, 'info');
        expect(settings(container).desktopSidePanelOpen, isFalse);
        expect(tester.takeException(), isNull);
      });

      testWidgets('floating 1920x1080 with persisted open: true shows no '
          'panel', (tester) async {
        final container = await pumpPanel(
          tester,
          const Size(1920, 1080),
          open: true,
          tab: 'info',
          style: 'floating',
        );
        expect(panel, findsNothing);
        expect(settings(container).desktopSidePanelOpen, isTrue);
      });

      testWidgets('floating: resizing across 1200 keeps the overlay and '
          'never docks', (tester) async {
        final container = await pumpPanel(
          tester,
          const Size(1024, 768),
          style: 'floating',
        );
        await tester.tap(byKey('desktopQueueButton'));
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isTrue);

        await resize(tester, const Size(1280, 800));
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        expect(tester.getRect(panel).right, 1280);
        expect(settings(container).desktopSidePanelOpen, isFalse);

        await resize(tester, const Size(1100, 800));
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        expect(tester.getRect(panel).right, 1100);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Ctrl+J toggles the overlay at 1280 in floating', (
        tester,
      ) async {
        final container = await pumpPanel(
          tester,
          const Size(1280, 800),
          style: 'floating',
        );
        await ctrlJ(tester);
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        await ctrlJ(tester);
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(settings(container).desktopSidePanelOpen, isFalse);
      });

      testWidgets('docked -> floating while docked hides the panel and '
          'keeps open; back to docked restores it', (tester) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        await tester.tap(byKey('desktopPlayerMediaInfoButton'));
        await tester.pumpAndSettle();
        expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);

        await setStyle(tester, container, 'floating');
        expect(panel, findsNothing);
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(settings(container).desktopSidePanelOpen, isTrue);
        expect(pageRect(tester).right, closeTo(1280, 1));

        await setStyle(tester, container, 'docked');
        expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
        expect(tester.getRect(panel).right, 1280);
        expect(tester.takeException(), isNull);
      });

      testWidgets('floating -> docked with the overlay open hands over to '
          'the docked panel on the overlay tab', (tester) async {
        final container = await pumpPanel(
          tester,
          const Size(1280, 800),
          style: 'floating',
        );
        await tester.tap(byKey('desktopPlayerMediaInfoButton'));
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isTrue);

        await setStyle(tester, container, 'docked');
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(tester.getRect(panel).right, 1280);
        expect(pageRect(tester).right, closeTo(920, 1));
        expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
        expect(settings(container).desktopSidePanelTab, 'info');
        expect(settings(container).desktopSidePanelOpen, isTrue);
        expect(tester.takeException(), isNull);
      });

      // The post-frame guard re-reads the style through the same helper; the
      // same-frame race is not widget-testable (pump runs the callback), so
      // this pins the settled path: a queue route raised in Floating at 1280
      // stays an overlay and never persists open.
      testWidgets('a queue route raised at 1280 in floating stays an '
          'overlay after settling', (tester) async {
        final container = await pumpPanel(
          tester,
          const Size(1280, 800),
          style: 'floating',
        );
        container
            .read(playerOverlayStackProvider.notifier)
            .showQueueOnly(haptic: false);
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        expect(panel, findsOneWidget);
        expect(tester.getRect(panel).right, 1280);
        expect(settings(container).desktopSidePanelOpen, isFalse);
        expect(tester.takeException(), isNull);
      });

      testWidgets('RTL floating at 1280: panel at left 0', (tester) async {
        await pumpPanel(
          tester,
          const Size(1280, 800),
          style: 'floating',
          direction: TextDirection.rtl,
        );
        await tester.tap(byKey('desktopQueueButton'));
        await tester.pumpAndSettle();
        final rect = tester.getRect(panel);
        expect(rect.left, 0);
        expect(rect.width, 360);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Reduced Motion floating at 1280: one pump reaches the '
          'final rect', (tester) async {
        await pumpPanel(
          tester,
          const Size(1280, 800),
          style: 'floating',
          reduce: true,
        );
        await tester.tap(byKey('desktopQueueButton'));
        await tester.pump();
        expect(tester.getRect(panel).right, 1280, reason: 'nothing travels');
        expect(tester.takeException(), isNull);
      });

      for (final tab in const <String>['queue', 'info']) {
        testWidgets('text 2.0 floating 1280 ($tab): no exception', (
          tester,
        ) async {
          await pumpPanel(
            tester,
            const Size(1280, 800),
            style: 'floating',
            textScale: 2,
          );
          await tester.tap(
            byKey(
              tab == 'queue'
                  ? 'desktopQueueButton'
                  : 'desktopPlayerMediaInfoButton',
            ),
          );
          await tester.pumpAndSettle();
          expect(panel, findsOneWidget);
          expect(tester.getSize(panel).width, 360);
          expectSidePanelLabelsUnclipped(tester);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('the queue button is primary while the floating overlay '
          'shows', (tester) async {
        await pumpPanel(tester, const Size(1280, 800), style: 'floating');
        final primary = Theme.of(tester.element(byKey('desktopPlayerBar')))
            .colorScheme
            .primary;
        Color? colorOf(String key) => tester
            .widget<Icon>(
              find
                  .descendant(of: byKey(key), matching: find.byType(Icon))
                  .first,
            )
            .color;
        expect(colorOf('desktopQueueButton'), isNot(primary));
        await tester.tap(byKey('desktopQueueButton'));
        await tester.pumpAndSettle();
        expect(colorOf('desktopQueueButton'), primary);
        expect(colorOf('desktopPlayerMediaInfoButton'), isNot(primary));
      });

      testWidgets('Mini Player mode ignores the style', (tester) async {
        final window = DesktopWindowController.fallback(desktopRuntime: true);
        final container = await pumpPanel(
          tester,
          const Size(1280, 800),
          open: true,
          style: 'floating',
          window: window,
        );
        expect(panel, findsNothing);
        await window.setMiniPlayerMode(true);
        tester.view.physicalSize = const Size(720, 405);
        // The playing Mini Player never settles; a few frames are enough.
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          find.byKey(const ValueKey('desktopMiniPlayerSurface')),
          findsOneWidget,
        );
        expect(panel, findsNothing);
        expect(container.read(queueOverlayVisibleProvider), isFalse);

        await window.setMiniPlayerMode(false);
        tester.view.physicalSize = const Size(1280, 800);
        await tester.pumpAndSettle();
        expect(panel, findsNothing, reason: 'floating: persisted open is idle');
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(tester.takeException(), isNull);
      });
    });

    Future<void> goldenAfterRest(WidgetTester tester, String name) async {
      await expectLater(
        find.byKey(const ValueKey<String>('appShellScaffold')),
        matchesGoldenFile('goldens/$name.png'),
      );
      await tester.pump(const Duration(milliseconds: 201));
    }

    testWidgets('golden: docked Queue tab 1280x800', (tester) async {
      await pumpPanel(tester, const Size(1280, 800), open: true, tab: 'queue');
      expect(panel, findsOneWidget);
      await goldenAfterRest(tester, 'desktop_side_panel_queue_1280x800');
    });

    testWidgets('golden: docked Info tab 1920x1080', (tester) async {
      await pumpPanel(tester, const Size(1920, 1080), open: true, tab: 'info');
      expect(panel, findsOneWidget);
      await goldenAfterRest(tester, 'desktop_side_panel_info_1920x1080');
    });

    // The overlay scrim is a static black 0.32 (the retired overlay faded to
    // 0.45); the golden pins the panel above it with the bar left uncovered.
    testWidgets('golden: overlay Queue 1024x768', (tester) async {
      await pumpPanel(tester, const Size(1024, 768));
      await tester.tap(byKey('desktopQueueButton'));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      await goldenAfterRest(tester, 'desktop_side_panel_overlay_1024x768');
    });
    // ---- N5a: desktop Now Playing stage (T4). Every test is red until the
    // stage host exists; Critique R1 overrides the brief body where it differs.
    group('desktop stage (N5a)', () {
      // The stage's title marquee repeats for as long as it shows (#569) and
      // the long fixture title overflows, so pumpAndSettle would never end.
      Future<void> settle(WidgetTester tester) async {
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      final stage = byKey('desktopStage');
      final bar = byKey('desktopPlayerBar');
      final barCover = find.descendant(
        of: bar,
        matching: find.byTooltip('Now Playing'),
      );
      final stageLyricsPane = byKey('stageLyrics');
      final inlineLyrics = find.byWidgetPredicate((w) {
        final key = w.key;
        return key is ValueKey<String> &&
            key.value.startsWith('inline-lyrics-');
      });

      Future<void> esc(WidgetTester tester) async {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(tester);
      }

      Future<void> openStage(WidgetTester tester) async {
        await tester.tap(barCover);
        await settle(tester);
        expect(stage, findsOneWidget);
      }

      Future<void> chord(WidgetTester tester, LogicalKeyboardKey key) async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(key);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await settle(tester);
      }

      testWidgets('(a) cover opens the stage, the bar slides away, the '
          'chevron closes it', (tester) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        expect(stage, findsNothing);
        await openStage(tester);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(bar, findsNothing);
        final r = tester.getRect(stage);
        expect(r.bottom, 800);
        expect(r.left, closeTo(241, 1));
        await tester.tap(byKey('nowPlayingCloseButton'));
        await settle(tester);
        expect(stage, findsNothing);
        expect(bar, findsOneWidget);
        expect(container.read(playerSheetExpandedProvider), isFalse);
        expect(tester.takeException(), isNull);
      });

      testWidgets('(b) bar Lyrics opens the stage on lyrics; Esc returns to '
          'the cover, the next Esc closes', (tester) async {
        await pumpPanel(tester, const Size(1280, 800));
        await tester.tap(byKey('desktopPlayerLyricsButton'));
        await settle(tester);
        expect(stage, findsOneWidget);
        expect(stageLyricsPane, findsOneWidget);
        await esc(tester);
        expect(stage, findsOneWidget);
        expect(stageLyricsPane, findsNothing);
        await esc(tester);
        expect(stage, findsNothing);
        expect(bar, findsOneWidget);
      });

      testWidgets('(c) quick search over the stage: Esc closes only it', (
        tester,
      ) async {
        await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        await chord(tester, LogicalKeyboardKey.keyF);
        final field = byKey('desktopQuickSearchField');
        expect(field, findsOneWidget);
        await esc(tester);
        expect(field, findsNothing);
        expect(stage, findsOneWidget);
        await esc(tester);
        expect(stage, findsNothing);
      });

      testWidgets('(c) 1024x768: Esc closes the overlay panel, then the '
          'stage', (tester) async {
        final container = await pumpPanel(tester, const Size(1024, 768));
        await openStage(tester);
        await tester.tap(byKey('nowPlayingQueueAction'));
        await settle(tester);
        expect(panel, findsOneWidget);
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        await esc(tester);
        expect(panel, findsNothing);
        expect(stage, findsOneWidget);
        await esc(tester);
        expect(stage, findsNothing);
      });

      testWidgets('(c) 1280x800 docked panel: Esc closes the stage, the '
          'panel stays', (tester) async {
        final container = await pumpPanel(
          tester,
          const Size(1280, 800),
          open: true,
          tab: 'queue',
        );
        expect(panel, findsOneWidget);
        await openStage(tester);
        await esc(tester);
        expect(stage, findsNothing);
        expect(panel, findsOneWidget);
        expect(settings(container).desktopSidePanelOpen, isTrue);
      });

      testWidgets('(d) NP settings sheet over the stage: Esc closes only '
          'the sheet', (tester) async {
        await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        await tester.tap(byKey('nowPlayingSettingsAction'));
        await settle(tester);
        expect(byKey('nowPlayingSettingsSheet'), findsOneWidget);
        await esc(tester);
        expect(byKey('nowPlayingSettingsSheet'), findsNothing);
        expect(stage, findsOneWidget);
      });

      testWidgets('(d2) lyrics + NP settings sheet: Esc closes the sheet, '
          'then lyrics, then the stage', (tester) async {
        await pumpPanel(tester, const Size(1280, 800));
        await tester.tap(byKey('desktopPlayerLyricsButton'));
        await settle(tester);
        expect(stageLyricsPane, findsOneWidget);
        await tester.tap(byKey('nowPlayingSettingsAction'));
        await settle(tester);
        expect(byKey('nowPlayingSettingsSheet'), findsOneWidget);
        await esc(tester);
        expect(byKey('nowPlayingSettingsSheet'), findsNothing);
        expect(stageLyricsPane, findsOneWidget, reason: 'sheet took the Esc');
        expect(stage, findsOneWidget);
        await esc(tester);
        expect(stageLyricsPane, findsNothing);
        expect(stage, findsOneWidget);
        await esc(tester);
        expect(stage, findsNothing);
      });

      // N5c: the bar's Lyrics button opens the stage in lyrics mode, never
      // the inline swap.

      testWidgets('(n5c-a) the bar Lyrics button opens the stage in lyrics '
          'mode; Esc returns to rest, Esc closes', (tester) async {
        await pumpPanel(tester, const Size(1280, 800));
        await tester.tap(byKey('desktopPlayerLyricsButton'));
        await settle(tester);
        expect(stage, findsOneWidget);
        expect(stageLyricsPane, findsOneWidget);
        expect(inlineLyrics, findsNothing);
        await esc(tester);
        expect(stageLyricsPane, findsNothing);
        expect(stage, findsOneWidget);
        await esc(tester);
        expect(stage, findsNothing);
      });

      testWidgets('(n5c-b) 1280 + docked Queue + lyrics mode is header mode: '
          'no cover in the body', (tester) async {
        await pumpPanel(
          tester,
          const Size(1280, 800),
          open: true,
          tab: 'queue',
        );
        await tester.tap(byKey('desktopPlayerLyricsButton'));
        await settle(tester);
        expect(stageLyricsPane, findsOneWidget);
        expect(
          find.descendant(of: stage, matching: find.byType(NowPlayingCover)),
          findsNothing,
        );
      });

      testWidgets('(d3) a lyrics open does not leak into a later open', (
        tester,
      ) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        await tester.tap(byKey('desktopPlayerLyricsButton'));
        await settle(tester);
        expect(stageLyricsPane, findsOneWidget);
        await esc(tester);
        await esc(tester);
        expect(stage, findsNothing);
        container.read(playerOverlayStackProvider.notifier).expand();
        await settle(tester);
        expect(stage, findsOneWidget);
        expect(stageLyricsPane, findsNothing);
      });

      testWidgets('(d4) the bar keeps its State across the slide back in', (
        tester,
      ) async {
        await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        await tester.tap(byKey('nowPlayingCloseButton'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        final barState = find.ancestor(
          of: bar,
          matching: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_DesktopPlayerBar',
          ),
        );
        expect(barState, findsOneWidget, reason: 'bar is mid-slide');
        final during = tester.state(barState);
        await settle(tester);
        expect(identical(tester.state(barState), during), isTrue);
      });

      testWidgets('(d5) the outgoing stage ignores pointers while it fades', (
        tester,
      ) async {
        await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        await tester.tap(byKey('nowPlayingCloseButton'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        expect(stage, findsOneWidget, reason: 'still fading out');
        final ignoring = tester
            .widgetList<IgnorePointer>(
              find.ancestor(of: stage, matching: find.byType(IgnorePointer)),
            )
            .any((w) => w.ignoring);
        expect(ignoring, isTrue);
        await settle(tester);
      });

      testWidgets('(e) one Esc closes once and the stage stays closed', (
        tester,
      ) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        final changes = <bool>[];
        final sub = container.listen<bool>(
          playerSheetExpandedProvider,
          (_, next) => changes.add(next),
        );
        addTearDown(sub.close);
        await esc(tester);
        // R1: never a toggle(): a single true -> false, no reopen.
        expect(changes, <bool>[false]);
        await settle(tester);
        expect(stage, findsNothing);
        expect(container.read(playerSheetExpandedProvider), isFalse);
      });

      group('Mini Player (f)', () {
        Future<(ProviderContainer, DesktopWindowController)> pumpMini(
          WidgetTester tester,
          Size size,
        ) async {
          final window = DesktopWindowController.fallback(desktopRuntime: true);
          final container = await pumpPanel(tester, size, window: window);
          return (container, window);
        }

        testWidgets('the stage button enters mini mode and closes the stage; '
            'leaving restores the bar', (tester) async {
          final (container, window) = await pumpMini(
            tester,
            const Size(1280, 800),
          );
          await openStage(tester);
          await tester.tap(byKey('desktopStageMiniPlayerButton'));
          await settle(tester);
          expect(window.isMiniPlayerMode, isTrue);
          tester.view.physicalSize = const Size(720, 405);
          await settle(tester);
          expect(byKey('desktopMiniPlayerSurface'), findsOneWidget);
          expect(container.read(playerSheetExpandedProvider), isFalse);
          expect(tester.takeException(), isNull);
          await window.setMiniPlayerMode(false);
          tester.view.physicalSize = const Size(1280, 800);
          await settle(tester);
          expect(bar, findsOneWidget);
          expect(stage, findsNothing);
        });

        testWidgets('shrinking below 800x600 then Switch to Mini Player '
            'closes the stage at once', (tester) async {
          final (container, window) = await pumpMini(
            tester,
            const Size(1280, 800),
          );
          await openStage(tester);
          tester.view.physicalSize = const Size(799, 599);
          await tester.pump();
          await tester.pump(
            DesktopWindowController.resizeSettleInterval +
                const Duration(milliseconds: 1),
          );
          await tester.pump();
          expect(find.text('Switch to Mini Player'), findsOneWidget);
          await tester.tap(find.text('Switch to Mini Player'));
          await tester.pump();
          // R1: the transition request itself closes it, before the resize.
          expect(container.read(playerSheetExpandedProvider), isFalse);
          tester.view.physicalSize = const Size(720, 405);
          await settle(tester);
          expect(window.isMiniPlayerMode, isTrue);
          await window.setMiniPlayerMode(false);
          tester.view.physicalSize = const Size(1280, 800);
          await settle(tester);
          expect(bar, findsOneWidget);
          expect(stage, findsNothing);
          expect(tester.takeException(), isNull);
        });

        testWidgets('cancelling the resize gate keeps the stage up', (
          tester,
        ) async {
          final (container, _) = await pumpMini(tester, const Size(1280, 800));
          await openStage(tester);
          tester.view.physicalSize = const Size(799, 599);
          await tester.pump();
          await tester.pump(
            DesktopWindowController.resizeSettleInterval +
                const Duration(milliseconds: 1),
          );
          await tester.pump();
          expect(find.text('Restore Desktop Size'), findsOneWidget);
          tester.view.physicalSize = const Size(1280, 800);
          await settle(tester);
          expect(stage, findsOneWidget);
          expect(container.read(playerSheetExpandedProvider), isTrue);
        });

        testWidgets('with the diagnostics override set, mini mode clears '
            'it', (tester) async {
          final (container, window) = await pumpMini(
            tester,
            const Size(1280, 800),
          );
          container
              .read(desktopNowPlayingDiagnosticsProvider.notifier)
              .setVisible(true);
          await settle(tester);
          expect(stage, findsOneWidget);
          await tester.tap(byKey('desktopStageMiniPlayerButton'));
          await settle(tester);
          expect(container.read(desktopNowPlayingDiagnosticsProvider), isNull);
          tester.view.physicalSize = const Size(720, 405);
          await settle(tester);
          await window.setMiniPlayerMode(false);
          tester.view.physicalSize = const Size(1280, 800);
          await settle(tester);
          expect(stage, findsNothing);
          expect(bar, findsOneWidget);
        });
      });

      testWidgets('(g) panel toggle docks beside the stage without a '
          'remount', (tester) async {
        await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        final before = tester.state(find.byType(NowPlayingScreen));
        await tester.tap(byKey('desktopStageSidePanelButton'));
        await settle(tester);
        expect(panel, findsOneWidget);
        expect(tester.getRect(stage).right, closeTo(1280 - 360, 1));
        // New expectation (no existing "panel bottom == bar top" test for the
        // stage): the bar is gone, so the panel runs to the window bottom.
        expect(tester.getRect(panel).bottom, closeTo(800, 0.5));
        expect(tester.state(find.byType(NowPlayingScreen)), same(before));
        await tester.tap(byKey('desktopStageSidePanelButton'));
        await settle(tester);
        expect(panel, findsNothing);
      });

      testWidgets('(g) 1024: the panel toggle opens the overlay over the '
          'stage', (tester) async {
        await pumpPanel(tester, const Size(1024, 768));
        await openStage(tester);
        await tester.tap(byKey('desktopStageSidePanelButton'));
        await settle(tester);
        expect(panel, findsOneWidget);
        expect(tester.getRect(panel).right, 1024);
        expect(stage, findsOneWidget);
      });

      testWidgets('(h) the stage Queue action docks, never the overlay', (
        tester,
      ) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        var overlayShown = false;
        final sub = container.listen<bool>(
          queueOverlayVisibleProvider,
          (_, next) => overlayShown |= next,
        );
        addTearDown(sub.close);
        await tester.tap(byKey('nowPlayingQueueAction'));
        await settle(tester);
        expect(panel, findsOneWidget);
        expect(overlayShown, isFalse);
      });

      testWidgets('(i) resizing while open keeps the same screen state and '
          'its lyrics flag', (tester) async {
        await pumpPanel(tester, const Size(1280, 800));
        await tester.tap(byKey('desktopPlayerLyricsButton'));
        await settle(tester);
        final before = tester.state(find.byType(NowPlayingScreen));
        expect(stageLyricsPane, findsOneWidget);
        // The shared resize() settles, which the marquee never allows here.
        tester.view.physicalSize = const Size(1100, 800);
        await settle(tester);
        tester.view.physicalSize = const Size(1280, 800);
        await settle(tester);
        expect(tester.state(find.byType(NowPlayingScreen)), same(before));
        expect(stageLyricsPane, findsOneWidget);
        tester.view.physicalSize = const Size(800, 600);
        await settle(tester);
        expect(stage, findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('(i) text scale 2.0 at 800x600 does not overflow', (
        tester,
      ) async {
        await pumpPanel(tester, const Size(800, 600), textScale: 2);
        await openStage(tester);
        expect(tester.takeException(), isNull);
      });

      testWidgets('(j) Cmd+4 closes the stage and shows the page', (
        tester,
      ) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        await chord(tester, LogicalKeyboardKey.digit4);
        expect(stage, findsNothing);
        expect(bar, findsOneWidget);
        expect(container.read(playerSheetExpandedProvider), isFalse);
      });

      testWidgets('(j) the album link in the title block closes the stage', (
        tester,
      ) async {
        final container = await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        await tester.tap(
          find.descendant(
            of: stage,
            matching: find.textContaining(_longMetadataSong.albumName!),
          ),
        );
        await settle(tester);
        expect(stage, findsNothing);
        expect(bar, findsOneWidget);
        // The album page's failed fetch keeps a Riverpod retry timer alive;
        // dropping the tree and the container ends it.
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
      });

      testWidgets('(k) reduced motion: one pump swaps bar for stage at full '
          'opacity', (tester) async {
        await pumpPanel(tester, const Size(1280, 800), reduce: true);
        await tester.tap(barCover);
        await tester.pump();
        expect(stage, findsOneWidget);
        expect(bar, findsNothing);
        final fades = tester
            .widgetList<FadeTransition>(
              find.ancestor(of: stage, matching: find.byType(FadeTransition)),
            )
            .toList();
        expect(fades, isNotEmpty);
        for (final f in fades) {
          expect(f.opacity.value, 1);
        }
      });

      testWidgets('(l) after Esc focus is not lost: Space toggles play', (
        tester,
      ) async {
        final handler = _TransportRecordingHandler();
        await pumpPanel(
          tester,
          const Size(1280, 800),
          extra: <Override>[audioHandlerProvider.overrideWithValue(handler)],
        );
        await openStage(tester);
        await esc(tester);
        expect(stage, findsNothing);
        final focus = FocusManager.instance.primaryFocus;
        expect(focus, isNotNull);
        expect(focus!.context, isNotNull, reason: 'a focused widget exists');
        // The shell route's own modal scope: past the stage, below the root.
        expect(focus, isNot(FocusManager.instance.rootScope));
        expect(
          focus.context!.findAncestorStateOfType<NavigatorState>(),
          isNotNull,
          reason: 'focus sits inside the shell navigator',
        );
        expect(focus.ancestors, contains(FocusManager.instance.rootScope));
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();
        expect(handler.calls, contains('pause'));
      });

      testWidgets('(m) no playback: no cover entry, and the stage closes '
          'when playback ends', (tester) async {
        final playing = ValueNotifier<PlaybackSnapshot>(_activePlayback);
        addTearDown(playing.dispose);
        await pumpPanel(tester, const Size(1280, 800), playing: playing);
        expect(barCover, findsOneWidget);
        await openStage(tester);
        // copyWith cannot clear the current song id.
        playing.value = const PlaybackSnapshot(
          queueSongIds: <String>[],
          currentSongId: null,
          currentIndex: null,
          playing: false,
          processingState: AudioProcessingState.idle,
          position: Duration.zero,
          duration: Duration.zero,
          bufferedPosition: Duration.zero,
          shuffleMode: AudioServiceShuffleMode.none,
          repeatMode: AudioServiceRepeatMode.none,
        );
        await settle(tester);
        expect(stage, findsNothing);
        expect(barCover, findsNothing);
      });

      const radioStage = PlaybackSnapshot(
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
          stationId: 'radio-1',
          stationName: 'Test Radio',
          streamUrl: 'https://example.com/radio',
          nowPlayingTitle: 'A Very Long Radio Track Title',
          nowPlayingArtist: 'First Credited Artist; Second Credited Artist',
        ),
      );

      const w1280 = Size(1280, 800);
      for (final (name, size, playback, casting, tab, layout)
          in <(String, Size, PlaybackSnapshot, bool, String?, String?)>[
            ('classic_1280x800', w1280, _activePlayback, false, null, null),
            (
              'classic_960x720',
              const Size(960, 720),
              _activePlayback,
              false,
              null,
              null,
            ),
            (
              'docked_queue_1920x1080',
              const Size(1920, 1080),
              _activePlayback,
              false,
              'queue',
              null,
            ),
            ('radio_1280x800', w1280, radioStage, false, null, null),
            ('casting_1280x800', w1280, _activePlayback, true, null, null),
            // N5b: the other forms.
            (
              'backdrop_1280x800',
              w1280,
              _activePlayback,
              false,
              null,
              'coverFirst',
            ),
            (
              'minimal_1280x800',
              w1280,
              _activePlayback,
              false,
              null,
              'justTheMusic',
            ),
            (
              'upnext_folded_1280x800',
              w1280,
              _activePlayback,
              false,
              null,
              'upNext',
            ),
            (
              'three_columns_1920x1080',
              const Size(1920, 1080),
              _activePlayback,
              false,
              null,
              'upNext',
            ),
            // Stage 680 wide: Classic stacks like Backdrop.
            (
              'classic_docked_queue_1280x800',
              w1280,
              _activePlayback,
              false,
              'queue',
              null,
            ),
            (
              'backdrop_radio_1280x800',
              w1280,
              radioStage,
              false,
              null,
              'coverFirst',
            ),
          ]) {
        testWidgets('golden: stage $name', (tester) async {
          final container = await pumpPanel(
            tester,
            size,
            playback: playback,
            casting: casting,
            open: tab == null ? null : true,
            tab: tab,
          );
          if (layout != null) {
            await container
                .read(navisDatabaseProvider)
                .appSettingsDao
                .updateNowPlayingLayout(layout);
          }
          await openStage(tester);
          expect(bar, findsNothing);
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byKey(const ValueKey<String>('appShellScaffold')),
            matchesGoldenFile('goldens/desktop_stage_$name.png'),
          );
        });
      }

      // N5c: lyrics mode, opened through the bar's Lyrics button (the cover tap
      // of `openStage` never shows it). C3-960 is not the 960x720 reference:
      // the board has a 240 nav, the app a 72 rail (stage 888, header mode).
      final syncedLyrics = LyricsList(
        structuredLyrics: <StructuredLyrics>[
          StructuredLyrics(
            synced: true,
            line: <LyricLine>[
              for (final (i, text) in const <String>[
                'Harbour lights, hold me where the tide begins',
                'Say the name of the boat you came on',
                'Count the boats as they turn for home',
                'Count the hours that we left alone',
                'Hold the line when the signal goes',
                'Hold me where the tide begins',
                'Gulls over the breakwater, grey and slow',
                'The ferry bell answers the fog',
                'Nothing out here is in a hurry',
                'Let the current take the long way round',
                'Harbour lights, hold me where the tide begins',
                'Say the name of the boat you came on',
              ].indexed)
                LyricLine(start: i * 4000, value: text),
            ],
          ),
        ],
      );
      for (final (name, size, tab, style)
          in const <(String, Size, String?, String)>[
            ('lyrics_cover_1280x800', Size(1280, 800), null, 'coverStays'),
            ('lyrics_cover_1920x1080', Size(1920, 1080), null, 'coverStays'),
            ('lyrics_cover_960x720', Size(960, 720), null, 'coverStays'),
            (
              'lyrics_cover_docked_queue_1280x800',
              Size(1280, 800),
              'queue',
              'coverStays',
            ),
            ('lyrics_immersive_1280x800', Size(1280, 800), null, 'immersive'),
            ('lyrics_immersive_1920x1080', Size(1920, 1080), null, 'immersive'),
          ]) {
        testWidgets('golden: stage $name', (tester) async {
          final container = await pumpPanel(
            tester,
            size,
            playback: _activePlayback.copyWith(
              position: const Duration(seconds: 17),
            ),
            lyrics: syncedLyrics,
            open: tab == null ? null : true,
            tab: tab,
          );
          await container
              .read(navisDatabaseProvider)
              .appSettingsDao
              .updateLyricsModeStyle(style);
          await tester.tap(byKey('desktopPlayerLyricsButton'));
          await settle(tester);
          expect(stage, findsOneWidget);
          expect(stageLyricsPane, findsOneWidget);
          expect(bar, findsNothing);
          expect(tester.takeException(), isNull);
          await expectLater(
            find.byKey(const ValueKey<String>('appShellScaffold')),
            matchesGoldenFile('goldens/desktop_stage_$name.png'),
          );
        });
      }

      // N5b: the Up Next list hides while the Queue panel is shown (docked or
      // overlay), and its header's Queue button opens that panel.
      final upNextPeek = find.byType(NowPlayingUpNextPeek);

      testWidgets(
        '(n5b-a) upNext: the list hides while the docked Queue panel shows',
        (tester) async {
          final container = await pumpPanel(tester, const Size(1920, 1080));
          await container
              .read(navisDatabaseProvider)
              .appSettingsDao
              .updateNowPlayingLayout('upNext');
          await openStage(tester);
          expect(upNextPeek, findsOneWidget);
          await tester.tap(byKey('nowPlayingQueueAction'));
          await settle(tester);
          expect(settings(container).desktopSidePanelTab, 'queue');
          expect(panel, findsOneWidget);
          expect(upNextPeek, findsNothing);
          await tester.tap(byKey('nowPlayingQueueAction'));
          await settle(tester);
          expect(panel, findsNothing);
          expect(upNextPeek, findsOneWidget);
        },
      );

      testWidgets(
        '(n5b-b) the Up Next header Queue button opens the side panel on '
        'Queue',
        (tester) async {
          final container = await pumpPanel(tester, const Size(1920, 1080));
          await container
              .read(navisDatabaseProvider)
              .appSettingsDao
              .updateNowPlayingLayout('upNext');
          await openStage(tester);
          await tester.tap(byKey('nowPlayingUpNextQueueButton'));
          await settle(tester);
          expect(panel, findsOneWidget);
          expect(settings(container).desktopSidePanelOpen, isTrue);
          expect(settings(container).desktopSidePanelTab, 'queue');
        },
      );

      testWidgets('(n) a notice over the stage rests at the window bottom', (
        tester,
      ) async {
        await pumpPanel(tester, const Size(1280, 800));
        await openStage(tester);
        AppNoticeScope.maybeOf(tester.element(stage))!
            .show(message: 'N5a stage notice', level: AppNoticeLevel.info);
        await settle(tester);
        final gap = 800 - tester.getRect(find.text('N5a stage notice')).bottom;
        expect(gap, greaterThanOrEqualTo(16));
        expect(gap, lessThan(72), reason: 'not above a missing bar');
      });
    });
  });

  // ---- N3 E4b / E5 / E11 ----
  const entranceKeys = <String>['cover', 'meta', 'transport', 'actions'];
  Finder entranceKey(String g) =>
      find.byKey(ValueKey<String>('nowPlayingEntrance.$g'));
  FocusNode nodeOf(WidgetTester t, Finder f) => Focus.of(t.element(f.first));
  bool insideNowPlaying(FocusNode? n) =>
      n?.context?.findAncestorWidgetOfExactType<NowPlayingScreen>() != null;
  Future<void> tabs12(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(
        insideNowPlaying(FocusManager.instance.primaryFocus),
        isFalse,
        reason: 'Tab $i entered the collapsed Now Playing',
      );
    }
  }

  testWidgets('N3 E4b phone shell sheet wraps NP groups; rail does not', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    var container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(_miniPlayerPoint(tester));
    for (var i = 0; i < 70; i++) {
      await drag.moveBy(const Offset(0, -8));
      await tester.pump(const Duration(milliseconds: 16));
    }
    for (final g in entranceKeys) {
      expect(entranceKey(g), findsWidgets, reason: 'phone sheet, $g');
    }
    await drag.up();
    await tester.pumpAndSettle();
    // Fallback guard (green by design): the rail host has no sheet progress.
    setAdaptiveTestViewport(tester, const Size(1194, 834));
    container = _createContainerWithDatabase(
      overrides: _authenticatedShellOverrides(),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();
    for (final g in entranceKeys) {
      expect(entranceKey(g), findsNothing, reason: 'rail, $g');
    }
    // Let riverpod's dispose timers run before the binding checks for them.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });

  group('N3 focus', () {
    Future<ProviderContainer> pumpAt(WidgetTester tester, Size size) async {
      setAdaptiveTestViewport(tester, size);
      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(),
      );
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateMiniPlayerStyle('docked');
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    void keyboardHighlight(bool keyboard) {
      FocusManager.instance.highlightStrategy = keyboard
          ? FocusHighlightStrategy.alwaysTraditional
          : FocusHighlightStrategy.alwaysTouch;
      addTearDown(
        () => FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic,
      );
    }

    // E5: red at baseline (focus stays inside the collapsed sheet's NP), so
    // Decision 10 applies: phase 2 adds ExcludeFocus(excluding: progress == 0).
    testWidgets('N3 E5 phone sheet: collapsed NP never holds focus', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final container = _createContainerWithDatabase(
        overrides: _authenticatedShellOverrides(),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      keyboardHighlight(true);
      // The mini player's buttons: the icons just above the bottom bar.
      final navTop = tester.getTopLeft(find.byType(NavigationBar)).dy;
      final opener = find.descendant(
        of: find.byType(IconButton),
        matching: find.byWidgetPredicate((w) {
          if (w is! Icon) return false;
          final y = tester.getCenter(find.byWidget(w)).dy;
          return y < navTop && y > navTop - 100;
        }),
      );
      nodeOf(tester, opener).requestFocus();
      await tester.pump();
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      expect(insideNowPlaying(FocusManager.instance.primaryFocus), isFalse);
      await tabs12(tester);
    });

    Future<(ProviderContainer, FocusNode)> railOpener(
      WidgetTester tester,
    ) async {
      final container = await pumpAt(tester, const Size(1194, 834));
      final strip = find.byKey(const ValueKey<String>('railBottomMiniPlayer'));
      final opener = nodeOf(
        tester,
        find.descendant(of: strip, matching: find.byType(Icon)),
      );
      opener.requestFocus();
      await tester.pump();
      return (container, opener);
    }

    Future<void> intoNowPlaying(WidgetTester tester) async {
      nodeOf(
        tester,
        find.descendant(
          of: find.descendant(
            of: find.byType(NowPlayingScreen),
            matching: find.byType(IconButton),
          ),
          matching: find.byType(Icon),
        ),
      ).requestFocus();
      await tester.pump();
      expect(insideNowPlaying(FocusManager.instance.primaryFocus), isTrue);
    }

    testWidgets(
      'N3 E11 rail: collapse keeps focus out of NP, returns to opener',
      (tester) async {
        keyboardHighlight(true);
        final (container, opener) = await railOpener(tester);
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        await intoNowPlaying(tester);
        container.read(playerOverlayStackProvider.notifier).collapse();
        await tester.pumpAndSettle();
        expect(insideNowPlaying(FocusManager.instance.primaryFocus), isFalse);
        expect(FocusManager.instance.primaryFocus, same(opener));
        await tabs12(tester);
      },
    );

    testWidgets('N3 E11 rail Esc path returns to the opener', (tester) async {
      keyboardHighlight(true);
      final (container, opener) = await railOpener(tester);
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      await intoNowPlaying(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(FocusManager.instance.primaryFocus, same(opener));
    });

    testWidgets('N3 E11 a focused text field is never restored; opener is', (
      tester,
    ) async {
      keyboardHighlight(true);
      final (container, opener) = await railOpener(tester);
      // Home has no text field at this size; Search does.
      container.read(appRouterProvider).go(AppRoutes.search);
      await tester.pumpAndSettle();
      final field = find.byType(TextField);
      expect(field, findsWidgets, reason: 'needs a text field on the page');
      // The TextField owns its node; Focus.of on its element has no Focus.
      tester.widget<TextField>(field.first).focusNode!.requestFocus();
      await tester.pump();
      final fieldNode = FocusManager.instance.primaryFocus;
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, isNot(same(fieldNode)));
      opener.requestFocus();
      await tester.pump();
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, same(opener));
    });

    // Pin: touch users get no restore (green at baseline, stays green).
    testWidgets('N3 E11 touch: no focus restore after collapse', (
      tester,
    ) async {
      keyboardHighlight(false);
      final (container, opener) = await railOpener(tester);
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      await intoNowPlaying(tester);
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus, isNot(same(opener)));
    });
  });

  // NT1 PR2 B: the desktop sidebar's sync status row.
  group('sidebar sync status row (NT1)', () {
    const hydrating = LibrarySyncState(
      status: LibrarySyncStatus.running,
      stage: LibrarySyncStage.fetchingSongs,
      metadataReady: true,
      processed: 62,
      total: 100,
    );
    const failed = LibrarySyncState(
      status: LibrarySyncStatus.failed,
      stage: LibrarySyncStage.completed,
      errorMessage: 'Metadata sync failed.',
    );
    final en = AppLocalizationsEn();
    final rowFinder = find.byKey(LibrarySyncSidebarRow.rowKey);

    Future<void> pumpSidebar(
      WidgetTester tester,
      LibrarySyncState sync, {
      String style = 'compact',
      bool desktop = true,
      Size size = const Size(1280, 800),
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = _createContainerWithDatabase(
        overrides: <Override>[
          ..._authenticatedShellOverrides(desktopRuntime: desktop, sync: sync),
          if (style != 'compact')
            appSettingsProvider.overrideWithValue(
              AsyncData(
                const AppSettingsModel.defaults().copyWith(
                  desktopNavbarStyle: style,
                ),
              ),
            ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
    }

    for (final (name, idle) in <(String, LibrarySyncState)>[
      ('idle', const LibrarySyncState.idle()),
      (
        'succeeded',
        const LibrarySyncState(
          status: LibrarySyncStatus.succeeded,
          stage: LibrarySyncStage.completed,
        ),
      ),
      (
        'cancelled',
        const LibrarySyncState(
          status: LibrarySyncStatus.cancelled,
          stage: LibrarySyncStage.completed,
        ),
      ),
      (
        'silently failed',
        const LibrarySyncState(
          status: LibrarySyncStatus.failed,
          stage: LibrarySyncStage.completed,
          failureCategory: 'databaseBusy',
        ),
      ),
    ]) {
      testWidgets('hidden when $name', (tester) async {
        await pumpSidebar(tester, idle);
        expect(rowFinder, findsNothing);
      });
    }

    testWidgets('running: a 48 dp row with the label and a tabular percent', (
      tester,
    ) async {
      await pumpSidebar(tester, hydrating);
      expect(tester.getSize(rowFinder), const Size(216, 48));
      expect(find.text(librarySyncLabel(en, hydrating)), findsOneWidget);
      expect(find.text('62%'), findsOneWidget);
      expect(
        find.descendant(
          of: rowFinder,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
    });

    testWidgets('failed: the failed label with a warning glyph', (
      tester,
    ) async {
      await pumpSidebar(tester, failed);
      expect(
        find.descendant(
          of: rowFinder,
          matching: find.text(en.syncSettingsStatusFailed),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: rowFinder,
          matching: find.byIcon(Icons.error_outline_rounded),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('a click opens the details popover centred on the window', (
      tester,
    ) async {
      await pumpSidebar(tester, hydrating);
      await tester.tap(rowFinder);
      await tester.pumpAndSettle();
      expect(find.byType(LibrarySyncDetails), findsOneWidget);
      final popover = find.byKey(
        const ValueKey<String>('desktopAnchoredPopover'),
      );
      expect(tester.getCenter(popover).dx, closeTo(640, 1));
    });

    testWidgets('icons-only: the ring alone, with a tooltip', (tester) async {
      await pumpSidebar(tester, hydrating, style: 'icons');
      expect(tester.getSize(rowFinder).height, 48);
      expect(find.text('62%'), findsNothing);
      expect(find.text(librarySyncLabel(en, hydrating)), findsNothing);
      expect(
        find.ancestor(
          of: rowFinder,
          matching: find.byWidgetPredicate(
            (w) =>
                w is NavisTooltip &&
                w.message == librarySyncLabel(en, hydrating),
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a short window keeps every nav tile and the row', (
      tester,
    ) async {
      await pumpSidebar(tester, hydrating, size: const Size(1280, 480));
      expect(rowFinder, findsOneWidget);
      expect(find.byKey(const ValueKey('railNavTile-0')), findsOneWidget);
    });

    testWidgets('the tablet rail has no row', (tester) async {
      await pumpSidebar(tester, hydrating, desktop: false);
      expect(rowFinder, findsNothing);
    });
  });
}
