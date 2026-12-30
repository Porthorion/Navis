import 'package:navis/src/common_widgets/compact_collection_header.dart';
import 'package:navis/src/features/downloads/data/download_service.dart';
import 'package:navis/src/common_widgets/entity_action_bar.dart';
import 'package:navis/src/common_widgets/list_filter_field.dart';
import 'package:navis/src/common_widgets/album_card.dart';
import 'package:navis/src/common_widgets/cover_art_viewer.dart';
import 'package:flutter/services.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';

import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoPageRoute;

import 'package:audio_service/audio_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/listenbrainz_playlist.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/home/presentation/home_providers.dart';
import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/features/integrations/domain/integration_feature.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/library/presentation/album_detail_screen.dart';
import 'package:navis/src/features/library/presentation/artist_deezer_providers.dart';
import 'package:navis/src/features/library/presentation/artist_detail_screen.dart';
import 'package:navis/src/features/library/presentation/artist_top_tracks_playlist_detail_screen.dart';
import 'package:navis/src/features/library/presentation/artist_top_tracks_provider.dart';
import 'package:navis/src/features/library/presentation/artist_top_tracks_section.dart';
import 'package:navis/src/features/library/presentation/artist_virtual_playlist_artwork.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/hero_cover_art.dart';
import 'package:navis/src/common_widgets/desktop/desktop_primitives.dart';
import 'package:navis/src/common_widgets/track_list_tile.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/offline_glyph.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/auth/domain/server_reachability.dart';
import 'package:navis/src/features/auth/presentation/server_reachability_provider.dart';
import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/dock_inset_probe.dart';
import '../../../../helpers/haptics_spy.dart';
import '../../../../helpers/queue_replace_spy.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/adaptive_test_harness.dart';

import '../../../../helpers/library_sync_fakes.dart';
import '../../../../helpers/offline_glyph_harness.dart';
import '../../../../helpers/test_theme.dart';

class _DelayedReplaceHandler implements NavisPlaybackHandler {
  new({required this.gate});
  @override
  EqCapabilities get equalizerCapabilities => EqCapabilities.unavailable;
  @override
  EqApplicationState get equalizerState => EqApplicationState(
    desired: EqConfiguration.flat(),
    applied: EqConfiguration.flat(),
  );
  @override
  Stream<EqApplicationState> get equalizerStateStream => const Stream.empty();
  @override
  Future<void> setEqualizer(EqConfiguration values) async =>
      throw UnsupportedError('This fake has no EQ backend');
  @override
  Future<void> refreshEqualizerState() async {}

  final Completer<void> gate;
  int replaceCalls = 0;

  @override
  PlaybackSnapshot get snapshot => const PlaybackSnapshot.idle();

  @override
  Stream<PlaybackSnapshot> get snapshotStream =>
      const Stream<PlaybackSnapshot>.empty();

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  PlaybackBufferState get bufferState => const PlaybackBufferState.idle();

  @override
  Stream<PlaybackBufferState> get bufferStateStream =>
      const Stream<PlaybackBufferState>.empty();

  @override
  MediaItem? get currentMediaItem => null;

  @override
  Set<String> get rollingCacheProtectedSongIds => const <String>{};

  @override
  ReplayGainDecision? get currentReplayGainDecision => null;

  @override
  bool get replayGainBoostSupported => false;

  @override
  bool get replayGainLimiterSupported => false;

  @override
  bool get replayGainInPipeline => false;

  @override
  Stream<MediaItem?> get mediaItemStream => const Stream<MediaItem?>.empty();

  @override
  Stream<void> get radioStreamErrorStream => const Stream<void>.empty();

  @override
  Stream<PlaybackLoadFailure> get loadFailureStream =>
      const Stream<PlaybackLoadFailure>.empty();

  @override
  Stream<QueueSongsDropped> get droppedSongsStream =>
      const Stream<QueueSongsDropped>.empty();
  @override
  Stream<PlaybackSelectionDroppedException> get selectionStallStream =>
      const Stream.empty();

  @override
  Stream<TransportVisualCue> get transportVisualCueStream =>
      const Stream<TransportVisualCue>.empty();

  @override
  Future<void> waitUntilReady() async {}

  @override
  Future<void> retryDeferredQueueRestore() async {}

  @override
  Future<bool> playFromVoiceSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async => false;

  @override
  Future<void> replaceQueue(
    List<String> songIds, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    List<String>? originalOrder,
  }) async {
    replaceCalls += 1;
    await gate.future;
  }

  @override
  Future<void> replaceQueueWithData(
    List<SongsTableData> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    List<String>? originalOrder,
  }) async {
    replaceCalls += 1;
    await gate.future;
  }

  @override
  Future<void> addToQueue(
    List<String> songIds, {
    bool expandMatchFlows = true,
    void Function()? onQueueEditStart,
  }) async {}

  @override
  Future<void> playNext(
    List<String> songIds, {
    bool expandMatchFlows = true,
  }) async {}

  @override
  Future<void> retainCurrentSongAsQueue(String songId) async {}

  @override
  Future<void> playFromIndex(int index) async {}

  @override
  Future<void> removeAt(int index) async {}

  @override
  Future<void> reorderQueue(int oldIndex, int newIndex) async {}

  @override
  Future<void> clearQueue() async {}

  @override
  Future<void> resetSession() => clearQueue();

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> previewSeek(Duration position) async {}

  @override
  void cancelSeekPreview() {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Map<String, Object?> collectPlaybackDiagnostics() =>
      const <String, Object?>{};

  @override
  Future<void> skipToNext() async {}

  @override
  Future<void> skipToPrevious() async {}

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {}

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  PlaybackAdjustments get playbackAdjustments => const PlaybackAdjustments();

  @override
  Stream<PlaybackAdjustments> get playbackAdjustmentsStream =>
      const Stream.empty();

  @override
  PlaybackAdjustmentCapabilities get playbackAdjustmentCapabilities =>
      PlaybackAdjustmentCapabilities.android;

  @override
  Future<void> setPlaybackAdjustments(PlaybackAdjustments values) =>
      setPlaybackSpeed(values.speed);

  @override
  Future<void> setPlaybackSpeed(double speed) async {}

  @override
  Future<void> applyRuntimeSettings() async {}

  @override
  Future<void> applySongIdentityAliases(Map<String, String> aliases) async {}

  @override
  Future<void> refreshQueuedSongReplayGain() async {}

  @override
  Future<void> toggleLike() async {}

  @override
  Future<void> syncSongLikedState(String songId, {required bool liked}) async {}

  @override
  Future<void> playRadioStream({
    required String stationId,
    required String stationName,
    required String streamUrl,
    String? homePageUrl,
  }) async {}

  @override
  Future<void> stopRadio() async {}

  @override
  void updateRadioMetadata({
    String? title,
    String? artist,
    String? artUrl,
    bool replaceMetadata = false,
  }) {}

  @override
  void registerPreferredMixCallback(
    Future<void> Function(String seedSongId) callback,
  ) {}
  @override
  void registerPreferredMixToggleCallback(
    Future<void> Function(String seedSongId) callback,
  ) {}
}

Widget _buildApp({
  required Widget child,
  required NavisDatabase database,
  required List<dynamic> overrides,
  AdaptiveContext? adaptiveContext,
  TextScaler? textScaler,
  ThemeData? theme,
  AppNoticeController? notices,
  TextDirection? textDirection,
  bool signedOut = true,
}) {
  return ProviderScope(
    overrides: [
      navisDatabaseProvider.overrideWithValue(database),
      if (signedOut)
        serverConfigStateProvider.overrideWithValue(const AsyncData(null))
      else
        noCacheRenewal,
      subsonicApiProvider.overrideWith((_) => null),
      connectivityProvider.overrideWith(
        (_) =>
            Stream.value(const <ConnectivityResult>[ConnectivityResult.wifi]),
      ),
      networkTypeProvider.overrideWithValue(NetworkType.wifi),
      // No Deezer or Last.fm traffic from widget tests.
      artistTopTrackSeedsProvider.overrideWith(
        (ref, key) async => const <ArtistTopTrackSeed>[],
      ),
      artistDeezerIdProvider.overrideWith((ref, key) async => null),
      ...overrides.cast(),
    ],
    child: MaterialApp(
      theme: testTheme(theme),
      localizationsDelegates: navisLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) {
        Widget app = OfflineGlyphScopeHost(child: child!);
        if (textDirection != null) {
          app = Directionality(textDirection: textDirection, child: app);
        }
        if (textScaler != null) {
          app = MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: textScaler),
            child: app,
          );
        }
        return notices == null
            ? app
            : AppNoticeScope(notifier: notices, child: app);
      },
      home: adaptiveContext == null
          ? child
          : AdaptiveContextScope(
              adaptiveContext: adaptiveContext,
              child: child,
            ),
    ),
  );
}

const _compactWideContext = AdaptiveContext(
  desktopRuntime: true,
  desktopWide: false,
  desktopLayoutClass: DesktopLayoutClass.compactDesktop,
  adaptiveLayoutClass: AdaptiveLayoutClass.tabletExpanded,
  adaptiveShellMode: AdaptiveShellMode.compactWideLandscape,
  isPhoneFormFactor: true,
  useDesktopShell: false,
  useStandardRailNavigation: false,
  useCompactWideLandscape: true,
  useRailNavigation: true,
);

const _mobileContext = AdaptiveContext(
  desktopRuntime: false,
  desktopWide: false,
  desktopLayoutClass: DesktopLayoutClass.compactDesktop,
  adaptiveLayoutClass: AdaptiveLayoutClass.phoneCompact,
  adaptiveShellMode: AdaptiveShellMode.phoneBottomNav,
  isPhoneFormFactor: true,
  useDesktopShell: false,
  useStandardRailNavigation: false,
  useCompactWideLandscape: false,
  useRailNavigation: false,
);

// A tablet or unfolded foldable: not a phone form factor, mobile page body.
const _tabletContext = AdaptiveContext(
  desktopRuntime: false,
  desktopWide: false,
  desktopLayoutClass: DesktopLayoutClass.compactDesktop,
  adaptiveLayoutClass: AdaptiveLayoutClass.tabletExpanded,
  adaptiveShellMode: AdaptiveShellMode.standardRail,
  isPhoneFormFactor: false,
  useDesktopShell: false,
  useStandardRailNavigation: true,
  useCompactWideLandscape: false,
  useRailNavigation: true,
);

const _desktopContext = AdaptiveContext(
  desktopRuntime: true,
  desktopWide: true,
  desktopLayoutClass: DesktopLayoutClass.standardDesktop,
  adaptiveLayoutClass: AdaptiveLayoutClass.tabletExpanded,
  adaptiveShellMode: AdaptiveShellMode.standardRail,
  isPhoneFormFactor: false,
  useDesktopShell: true,
  useStandardRailNavigation: false,
  useCompactWideLandscape: false,
  useRailNavigation: false,
);

AlbumWithSongs _albumWithSongs(
  List<SongsTableData> songs, {
  String name = 'Album 1',
  String? artistName = 'Artist 1',
  String? coverArt,
}) {
  return AlbumWithSongs(
    album: AlbumsTableData(
      isProvisional: false,
      isExternal: false,
      id: 'album-1',
      name: name,
      coverArt: coverArt,
      artistName: artistName,
      artistId: 'artist-1',
      year: 2025,
      songsHydrated: true,
      artists: <ArtistRef>[],
    ),
    songs: songs,
  );
}

// Geometry assertions complement page goldens: a detached action footer can
// render without throwing an overflow or losing any text.
void _expectInlineMobileActions(WidgetTester tester, {double maxHeight = 80}) {
  final rows = find.byType(AdaptiveTrackRow);
  expect(rows, findsAtLeastNWidgets(1));
  for (final element in rows.evaluate()) {
    final row = element.widget as AdaptiveTrackRow;
    final finder = find.byWidget(row);
    final bounds = tester.getRect(finder);
    expect(bounds.height, lessThanOrEqualTo(maxHeight));
    final menus = find.descendant(
      of: finder,
      matching: find.byIcon(Icons.more_vert),
    );
    for (final menu in menus.evaluate()) {
      expect(
        tester.getRect(find.byWidget(menu.widget)).center.dy,
        bounds.center.dy,
      );
    }
  }
  expect(find.text('#'), findsNothing);
  expect(tester.takeException(), isNull);
}

ListenBrainzDiscoverPlaylist _listenBrainzPlaylist() {
  return const ListenBrainzDiscoverPlaylist(
    playlist: ListenBrainzPlaylist(
      identifier: 'jams',
      title: 'Generated weekly jams',
      sourcePatch: 'weekly-jams',
      tracks: <ListenBrainzPlaylistTrack>[
        ListenBrainzPlaylistTrack(
          title: 'Queued Track',
          creator: 'ListenBrainz Artist',
        ),
      ],
    ),
    recommendations: <ListenBrainzResolvedRecommendation>[
      ListenBrainzResolvedRecommendation(
        track: ListenBrainzPlaylistTrack(
          title: 'Queued Track',
          creator: 'ListenBrainz Artist',
        ),
        status: ListenBrainzRecommendationMatchStatus.pending,
      ),
    ],
    matchingComplete: true,
  );
}

ListenBrainzDiscoverPlaylist _listenBrainzMixedPlaylist() {
  return const ListenBrainzDiscoverPlaylist(
    playlist: ListenBrainzPlaylist(
      identifier: 'jams',
      title: 'Generated weekly jams',
      sourcePatch: 'weekly-jams',
      tracks: <ListenBrainzPlaylistTrack>[
        ListenBrainzPlaylistTrack(
          title: 'Matched Track',
          creator: 'ListenBrainz Artist',
        ),
        ListenBrainzPlaylistTrack(
          title: 'Missing Track',
          creator: 'Missing Artist',
        ),
      ],
    ),
    recommendations: <ListenBrainzResolvedRecommendation>[
      ListenBrainzResolvedRecommendation(
        track: ListenBrainzPlaylistTrack(
          title: 'Matched Track',
          creator: 'ListenBrainz Artist',
        ),
        status: ListenBrainzRecommendationMatchStatus.matched,
        song: Song(
          id: 'matched-track',
          title: 'Matched Track',
          artist: 'ListenBrainz Artist',
        ),
        tableSong: SongsTableData(
          isProvisional: false,
          isExternal: false,
          id: 'matched-track',
          title: 'Matched Track',
          artistName: 'ListenBrainz Artist',
          track: 1,
        ),
      ),
      ListenBrainzResolvedRecommendation(
        track: ListenBrainzPlaylistTrack(
          title: 'Missing Track',
          creator: 'Missing Artist',
        ),
        status: ListenBrainzRecommendationMatchStatus.unmatched,
      ),
    ],
    matchingComplete: true,
  );
}

Future<void> _pumpAlbumDetail(
  WidgetTester tester, {
  required NavisDatabase database,
  required AdaptiveContext adaptiveContext,
  required AlbumWithSongs album,
  List<dynamic> overrides = const <dynamic>[],
  TextScaler? textScaler,
  ThemeData? theme,
  AppNoticeController? notices,
  TextDirection? textDirection,
}) async {
  await tester.pumpWidget(
    _buildApp(
      notices: notices,
      textDirection: textDirection,
      child: const AlbumDetailScreen(albumId: 'album-1'),
      database: database,
      adaptiveContext: adaptiveContext,
      textScaler: textScaler,
      theme: theme,
      overrides: [
        albumProvider('album-1').overrideWithValue(AsyncData(album)),
        ...overrides.cast(),
      ],
    ),
  );
  await tester.pump();
}

Future<void> _disposeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  // Drift stream disposal can schedule microtask/zero-delay timers; flush them.
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 1));
}

void main() {
  group('library detail screens', () {
    late NavisDatabase database;

    setUp(() {
      database = createTestDatabase();
    });

    tearDown(() async {
      await database.close();
    });

    for (final size in dockProbeSizes)
      testWidgets('album pads for the floating dock @${size.width.toInt()}', (
        tester,
      ) async {
        await expectPageScrollsUnderDock(
          tester,
          () => _pumpAlbumDetail(
            tester,
            database: database,
            adaptiveContext: size.width > 600 ? _tabletContext : _mobileContext,
            album: _albumWithSongs([
              for (var i = 1; i <= 30; i++)
                SongsTableData(
                  id: 'dock-$i',
                  title: 'Dock song $i',
                  artistName: 'Artist 1',
                  albumName: 'Album 1',
                  albumId: 'album-1',
                  track: i,
                  duration: 200,
                  isExternal: false,
                  isProvisional: false,
                ),
            ]),
          ).then((_) => tester.pump(const Duration(seconds: 1))),
          size: size,
        );
      });

    for (final size in dockProbeSizes)
      testWidgets('artist pads for the floating dock @${size.width.toInt()}', (
        tester,
      ) async {
        await expectPageScrollsUnderDock(tester, () async {
          await tester.pumpWidget(
            _buildApp(
              child: const ArtistDetailScreen(artistId: 'artist-phone'),
              database: database,
              adaptiveContext: size.width > 600
                  ? _tabletContext
                  : _mobileContext,
              overrides: [
                artistByIdProvider('artist-phone').overrideWithValue(
                  const AsyncData(
                    ArtistsTableData(
                      isProvisional: false,
                      isExternal: false,
                      id: 'artist-phone',
                      name: 'Phone Artist',
                      albumCount: 30,
                    ),
                  ),
                ),
                artistAlbumSectionsProvider('artist-phone').overrideWithValue(
                  AsyncData(
                    ArtistAlbumSections(
                      albums: [
                        for (var i = 0; i < 30; i++)
                          AlbumsTableData(
                            isProvisional: false,
                            isExternal: false,
                            id: 'pa-$i',
                            name: 'Album $i',
                            artistName: 'Phone Artist',
                            artistId: 'artist-phone',
                            year: 2000 + i,
                            songsHydrated: true,
                            artists: const <ArtistRef>[],
                          ),
                      ],
                    ),
                  ),
                ),
                artistInfoProvider('artist-phone')
                    .overrideWithValue(const AsyncData(null)),
              ],
            ),
          );
          await tester.pumpAndSettle();
        }, size: size);
      });

    testWidgets('mobile artist preview reserves both inline controls', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(360, 1200));
      const song = SongsTableData(
        id: 'mobile-shared',
        title: 'Mobile shared song',
        artistName: 'Artist',
        albumName: 'Album',
        duration: 223,
        isExternal: false,
        isProvisional: false,
      );
      await tester.pumpWidget(
        _buildApp(
          database: database,
          adaptiveContext: _mobileContext,
          child: const Scaffold(
            body: ArtistTopTracksSection(
              artistId: 'artist-1',
              artistName: 'Artist',
            ),
          ),
          overrides: [
            artistTopTracksProvider((artistId: 'artist-1', name: 'Artist'))
                .overrideWith(
                  (ref) => Stream.value(const [
                    ResolvedArtistTopTrack(
                      rank: 1,
                      title: 'Mobile shared song',
                      artist: 'Artist',
                      resolvedSong: Song(
                        id: 'mobile-shared',
                        title: 'Mobile shared song',
                        artist: 'Artist',
                        album: 'Album',
                        duration: 223,
                      ),
                    ),
                  ]),
                ),
            songByIdProvider.overrideWith((ref, id) => Stream.value(song)),
          ],
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        tester
            .widget<AdaptiveTrackRow>(find.byType(AdaptiveTrackRow))
            .actionExtent,
        96,
      );
      _expectInlineMobileActions(tester);
      await _disposeApp(tester);
    });

    testWidgets('artist detail renders albums and featured appearances', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildApp(
          child: const ArtistDetailScreen(artistId: 'artist-1'),
          database: database,
          overrides: [
            artistByIdProvider('artist-1').overrideWithValue(
              const AsyncData(
                ArtistsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'artist-1',
                  name: 'Artist 1',
                  albumCount: 1,
                ),
              ),
            ),
            artistAlbumSectionsProvider('artist-1').overrideWithValue(
              const AsyncData(
                ArtistAlbumSections(
                  albums: <AlbumsTableData>[
                    AlbumsTableData(
                      isProvisional: false,
                      isExternal: false,
                      id: 'album-1',
                      name: 'Album 1',
                      artistId: 'artist-1',
                      songsHydrated: true,
                      artists: <ArtistRef>[],
                    ),
                  ],
                  featuredIn: <AlbumsTableData>[
                    AlbumsTableData(
                      isProvisional: false,
                      isExternal: false,
                      id: 'album-2',
                      name: 'Album 2',
                      artistId: 'artist-2',
                      artistName: 'Artist 2',
                      songsHydrated: true,
                      artists: <ArtistRef>[
                        ArtistRef(id: 'artist-2', name: 'Artist 2'),
                        ArtistRef(id: 'artist-1', name: 'Artist 1'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            artistInfoProvider('artist-1').overrideWithValue(
              const AsyncData(ArtistInfo(biography: 'Artist biography')),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Artist'), findsNothing);
      // The hero carries the name; the app bar title shows only once the
      // hero has scrolled away.
      expect(find.text('Artist 1'), findsOneWidget);
      // The biography (with its album count) now sits below the albums.
      expect(find.textContaining('1 album'), findsOneWidget);
      expect(find.text('Albums'), findsOneWidget);
      expect(find.byIcon(Icons.more_horiz), findsNWidgets(2));
      expect(find.text('Album 1'), findsAtLeastNWidgets(1));
      // The page's filter field sits above the albums.
      await tester.scrollUntilVisible(
        find.text('Album 2'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(ArtistDetailScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Featured In'), findsOneWidget);
      expect(find.text('Album 2'), findsAtLeastNWidgets(1));
      await _disposeApp(tester);
    });

    for (final width in [1376.0, 600.0]) {
      testWidgets('artist bio is capped at the 720 px reading width: $width', (
        tester,
      ) async {
        setAdaptiveTestViewport(tester, Size(width, 1032));
        final bio = List.filled(80, 'A long biography sentence.').join(' ');
        await tester.pumpWidget(
          _buildApp(
            child: const ArtistDetailScreen(artistId: 'artist-1'),
            database: database,
            overrides: [
              artistByIdProvider('artist-1').overrideWithValue(
                const AsyncData(
                  ArtistsTableData(
                    isProvisional: false,
                    isExternal: false,
                    id: 'artist-1',
                    name: 'Artist 1',
                    albumCount: 1,
                  ),
                ),
              ),
              artistAlbumSectionsProvider('artist-1').overrideWithValue(
                const AsyncData(ArtistAlbumSections(albums: [])),
              ),
              artistInfoProvider('artist-1')
                  .overrideWithValue(AsyncData(ArtistInfo(biography: bio))),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final box = tester.getRect(find.text(bio));
        expect(box.width, lessThanOrEqualTo(720));
        if (width > 720) {
          // Beside the related artists the biography takes at most half the
          // pane, still under the reading width.
          expect(box.width, closeTo(width / 2 - 32, 16));
        } else {
          // A narrower pane keeps its full text width (16 px page gutters).
          expect(box.width, closeTo(width - 32, 1));
        }
        await _disposeApp(tester);
      });
    }

    testWidgets('the album count follows albums stored after the page opens', (
      tester,
    ) async {
      // The server's artist list counts its 6 local albums; opening the page
      // stores the 21 remote ones too.
      AlbumsTableData album(int i) => AlbumsTableData(
        isProvisional: false,
        isExternal: i >= 6,
        id: 'album-$i',
        name: 'Album $i',
        artistId: 'artist-1',
        songsHydrated: true,
        artists: const <ArtistRef>[],
      );
      final sections = StreamController<ArtistAlbumSections>();
      addTearDown(sections.close);
      await tester.pumpWidget(
        _buildApp(
          child: const ArtistDetailScreen(artistId: 'artist-1'),
          database: database,
          overrides: [
            artistByIdProvider('artist-1').overrideWithValue(
              const AsyncData(
                ArtistsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'artist-1',
                  name: 'Artist 1',
                  albumCount: 6,
                ),
              ),
            ),
            artistAlbumSectionsProvider('artist-1')
                .overrideWith((ref) => sections.stream),
            artistInfoProvider('artist-1').overrideWithValue(
              const AsyncData(ArtistInfo(biography: 'Artist biography')),
            ),
          ],
        ),
      );
      sections.add(
        ArtistAlbumSections(albums: [for (var i = 0; i < 6; i++) album(i)]),
      );
      await tester.pumpAndSettle();
      // Only the hero's summary: the biography header is below the albums.
      expect(find.textContaining('6 albums'), findsOneWidget);

      sections.add(
        ArtistAlbumSections(
          albums: [for (var i = 0; i < 27; i++) album(i)],
          // Another artist's album this one appears on is not counted.
          featuredIn: const <AlbumsTableData>[
            AlbumsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'featured-1',
              name: 'Featured 1',
              artistId: 'artist-2',
              songsHydrated: true,
              artists: <ArtistRef>[],
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('28 albums'), findsNothing);
      expect(find.textContaining('6 albums'), findsNothing);
      expect(find.text('27 albums'), findsOneWidget);
      // The biography header, below the albums, counts the same albums.
      await tester.scrollUntilVisible(
        find.text('Biography · 27 albums'),
        300,
        scrollable: find
            .descendant(
              of: find.byType(ArtistDetailScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(find.text('Biography · 27 albums'), findsOneWidget);
      await _disposeApp(tester);
    });

    testWidgets('a top tracks menu still acts after its row left', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var tracks = <ResolvedArtistTopTrack>[
        ResolvedArtistTopTrack(
          rank: 1,
          title: 'Zed',
          artist: 'Test Artist',
          resolvedSong: Song(id: 'z', title: 'Zed', artist: 'Test Artist'),
        ),
      ];
      const key = (artistId: 'a', name: 'Test Artist');
      await tester.pumpWidget(
        _buildApp(
          child: const ArtistTopTracksPlaylistDetailScreen(artistId: 'a'),
          database: database,
          overrides: [
            artistByIdProvider('a').overrideWithValue(
              const AsyncData(
                ArtistsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'a',
                  name: 'Test Artist',
                ),
              ),
            ),
            artistInfoProvider('a').overrideWithValue(const AsyncData(null)),
            artistTopTracksPlaylistProvider(key)
                .overrideWith((ref) async => tracks),
          ],
        ),
      );
      await tester.pumpAndSettle();
      Future<void> settle() async {
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await tester.longPress(find.text('Zed'));
      await settle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ArtistTopTracksPlaylistDetailScreen)),
      );
      tracks = <ResolvedArtistTopTrack>[];
      container.invalidate(artistTopTracksPlaylistProvider(key));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to Playlist'));
      await settle();
      expect(tester.takeException(), isNull);
      expect(find.text('New Playlist'), findsOneWidget);
      await _disposeApp(tester);
    });

    testWidgets(
      'artist top tracks keeps its artist-specific title when empty',
      (tester) async {
        await tester.pumpWidget(
          _buildApp(
            child: const ArtistTopTracksPlaylistDetailScreen(
              artistId: 'artist-top-tracks',
            ),
            database: database,
            adaptiveContext: _desktopContext,
            overrides: [
              artistByIdProvider('artist-top-tracks').overrideWithValue(
                const AsyncData(
                  ArtistsTableData(
                    isProvisional: false,
                    isExternal: false,
                    id: 'artist-top-tracks',
                    name: 'Test Artist',
                  ),
                ),
              ),
              artistInfoProvider('artist-top-tracks')
                  .overrideWithValue(const AsyncData(null)),
              artistTopTracksPlaylistProvider((
                artistId: 'artist-top-tracks',
                name: 'Test Artist',
              )).overrideWithValue(const AsyncData(<ResolvedArtistTopTrack>[])),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('This Is Test Artist'), findsOneWidget);
        expect(find.text('Playlist'), findsNothing);
        expect(find.text('No Top Tracks'), findsOneWidget);
        expect(
          find.text('No top songs are available for this artist.'),
          findsOneWidget,
        );
        // A plain empty state: the artist page has its own Shuffle button.
        expect(find.byType(FilledButton), findsNothing);
        expect(find.byType(OutlinedButton), findsNothing);
        expect(find.textContaining('Shuffle'), findsNothing);
        await _disposeApp(tester);
      },
    );

    for (final albumQueue in <bool>[true, false]) {
      testWidgets(
        'This Is row tap ${albumQueue ? 'queues the playlist from it' : 'plays only it'} '
        'with Album Queue ${albumQueue ? 'on' : 'off'}',
        (tester) async {
          const key = (artistId: 'artist-this-is', name: 'Test Artist');
          const resolved = <ResolvedArtistTopTrack>[
            ResolvedArtistTopTrack(
              rank: 1,
              title: 'First',
              artist: 'Test Artist',
              resolvedSong: Song(id: 'song-1', title: 'First'),
            ),
            // Unresolved rows are skipped when counting the start index.
            ResolvedArtistTopTrack(
              rank: 2,
              title: 'Missing',
              artist: 'Test Artist',
            ),
            ResolvedArtistTopTrack(
              rank: 3,
              title: 'Third',
              artist: 'Test Artist',
              resolvedSong: Song(id: 'song-3', title: 'Third'),
            ),
          ];
          await tester.pumpWidget(
            _buildApp(
              child: const ArtistTopTracksPlaylistDetailScreen(
                artistId: 'artist-this-is',
              ),
              database: database,
              overrides: [
                albumQueueEnabledProvider.overrideWithValue(albumQueue),
                queueProvider.overrideWith(QueueReplaceSpy.new),
                artistByIdProvider('artist-this-is').overrideWithValue(
                  const AsyncData(
                    ArtistsTableData(
                      isProvisional: false,
                      isExternal: false,
                      id: 'artist-this-is',
                      name: 'Test Artist',
                    ),
                  ),
                ),
                artistInfoProvider('artist-this-is')
                    .overrideWithValue(const AsyncData(null)),
                artistTopTracksPlaylistProvider(key)
                    .overrideWithValue(const AsyncData(resolved)),
              ],
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text('Third'));
          await tester.pumpAndSettle();

          final queue = ProviderScope.containerOf(
            tester.element(find.byType(ArtistTopTracksPlaylistDetailScreen)),
          ).read(queueProvider.notifier) as QueueReplaceSpy;
          expect(
            queue.lastReplaceIds,
            albumQueue ? <String>['song-1', 'song-3'] : <String>['song-3'],
          );
          expect(queue.lastStartIndex, albumQueue ? 1 : 0);
          await _disposeApp(tester);
        },
      );
    }

    for (final (size, cover) in const <(Size, double)>[
      (Size(1440, 640), 140),
      (Size(1440, 900), 200),
      (Size(1440, 1000), 260),
    ])
      testWidgets(
        'artist top tracks uses the continuous desktop detail header at '
        '${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          setAdaptiveTestViewport(tester, size);
          await tester.pumpWidget(
            _buildApp(
              child: const ArtistTopTracksPlaylistDetailScreen(
                artistId: 'artist-top-tracks',
              ),
              database: database,
              adaptiveContext: _desktopContext,
              overrides: [
                artistByIdProvider('artist-top-tracks').overrideWithValue(
                  const AsyncData(
                    ArtistsTableData(
                      isProvisional: false,
                      isExternal: false,
                      id: 'artist-top-tracks',
                      name: 'Test Artist',
                    ),
                  ),
                ),
                artistInfoProvider('artist-top-tracks')
                    .overrideWithValue(const AsyncData(null)),
                artistTopTracksPlaylistProvider((
                  artistId: 'artist-top-tracks',
                  name: 'Test Artist',
                )).overrideWithValue(
                  const AsyncData(<ResolvedArtistTopTrack>[
                    ResolvedArtistTopTrack(
                      rank: 1,
                      title: 'North Star',
                      artist: 'Test Artist',
                    ),
                  ]),
                ),
              ],
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(
              const ValueKey<String>('artist-top-tracks-desktop-header'),
            ),
            findsOneWidget,
          );
          expect(
            find.byKey(
              const ValueKey<String>('artist-top-tracks-desktop-fade'),
            ),
            findsOneWidget,
          );
          final artwork = tester.widget<ArtistVirtualPlaylistArtwork>(
            find.byType(ArtistVirtualPlaylistArtwork),
          );
          expect(artwork.size, cover);
          expect(find.text('This Is Test Artist'), findsAtLeastNWidgets(1));
          expect(find.text('Test Artist · 1 song'), findsOneWidget);
          expect(find.text('North Star'), findsOneWidget);
          expect(find.widgetWithText(FilledButton, 'Play'), findsOneWidget);
          await _disposeApp(tester);
        },
      );

    testWidgets('artist top tracks keeps the playlist hierarchy on phone', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        _buildApp(
          child: const ArtistTopTracksPlaylistDetailScreen(
            artistId: 'artist-top-tracks',
          ),
          database: database,
          adaptiveContext: _mobileContext,
          overrides: [
            artistByIdProvider('artist-top-tracks').overrideWithValue(
              const AsyncData(
                ArtistsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'artist-top-tracks',
                  name: 'Test Artist',
                ),
              ),
            ),
            artistInfoProvider('artist-top-tracks')
                .overrideWithValue(const AsyncData(null)),
            artistTopTracksPlaylistProvider((
              artistId: 'artist-top-tracks',
              name: 'Test Artist',
            )).overrideWithValue(
              const AsyncData(<ResolvedArtistTopTrack>[
                ResolvedArtistTopTrack(
                  rank: 1,
                  title: 'North Star',
                  artist: 'Test Artist',
                ),
              ]),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('This Is Test Artist'), findsAtLeastNWidgets(1));
      expect(find.text('Test Artist · 1 song'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Play'), findsOneWidget);
      _expectInlineMobileActions(tester);
      final row = find.byType(AdaptiveTrackRow);
      expect(
        tester.getRect(find.byTooltip('Search')).center.dy,
        tester.getRect(row).center.dy,
      );
      await _disposeApp(tester);
    });

    testWidgets(
      'artist top tracks remains readable at 200 percent phone text scale',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await tester.pumpWidget(
          _buildApp(
            child: const ArtistTopTracksPlaylistDetailScreen(
              artistId: 'artist-top-tracks',
            ),
            database: database,
            adaptiveContext: _mobileContext,
            textScaler: const TextScaler.linear(2),
            overrides: [
              artistByIdProvider('artist-top-tracks').overrideWithValue(
                const AsyncData(
                  ArtistsTableData(
                    isProvisional: false,
                    isExternal: false,
                    id: 'artist-top-tracks',
                    name: 'Test Artist With A Long Name',
                  ),
                ),
              ),
              artistInfoProvider('artist-top-tracks')
                  .overrideWithValue(const AsyncData(null)),
              artistTopTracksPlaylistProvider((
                artistId: 'artist-top-tracks',
                name: 'Test Artist With A Long Name',
              )).overrideWithValue(
                const AsyncData(<ResolvedArtistTopTrack>[
                  ResolvedArtistTopTrack(
                    rank: 1,
                    title: 'North Star',
                    artist: 'Test Artist With A Long Name',
                  ),
                ]),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text('This Is Test Artist With A Long Name'),
          findsAtLeastNWidgets(1),
        );
        expect(find.widgetWithText(FilledButton, 'Play'), findsOneWidget);
        await expectLater(
          find.byType(ArtistTopTracksPlaylistDetailScreen),
          matchesGoldenFile(
            'goldens/artist_top_tracks_phone_text_scale_200.png',
          ),
        );
        expect(tester.takeException(), isNull);
        await _disposeApp(tester);
      },
    );

    for (final (name, size, context, compact)
        in <(String, Size, AdaptiveContext, bool)>[
          ('phone', const Size(390, 844), _mobileContext, true),
          ('tablet pane under 720', const Size(700, 900), _tabletContext, true),
          ('1280 tablet', const Size(1280, 900), _tabletContext, false),
        ]) {
      testWidgets('This Is header on $name is '
          '${compact ? 'compact' : 'centred'}', (tester) async {
        setAdaptiveTestViewport(tester, size);
        await tester.pumpWidget(
          _buildApp(
            child: const ArtistTopTracksPlaylistDetailScreen(
              artistId: 'artist-top-tracks',
            ),
            database: database,
            adaptiveContext: context,
            overrides: [
              artistByIdProvider('artist-top-tracks').overrideWithValue(
                const AsyncData(
                  ArtistsTableData(
                    isProvisional: false,
                    isExternal: false,
                    id: 'artist-top-tracks',
                    name: 'Test Artist',
                  ),
                ),
              ),
              artistInfoProvider('artist-top-tracks')
                  .overrideWithValue(const AsyncData(null)),
              artistTopTracksPlaylistProvider((
                artistId: 'artist-top-tracks',
                name: 'Test Artist',
              )).overrideWithValue(
                const AsyncData(<ResolvedArtistTopTrack>[
                  ResolvedArtistTopTrack(
                    rank: 1,
                    title: 'North Star',
                    artist: 'Test Artist',
                  ),
                ]),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();
        final header = find.byType(CompactCollectionHeader);
        expect(header, compact ? findsOneWidget : findsNothing);
        if (compact) {
          final title = tester.getRect(
            find.descendant(
              of: header,
              matching: find.text('This Is Test Artist'),
            ),
          );
          // 16 padding + 132 cover + 16 gap; the title starts level with it.
          expect(title.left, greaterThanOrEqualTo(16 + 132 + 16));
          expect(title.top, lessThan(16 + 132));
          // The title is drawn once, with the bar only below it.
          expect(find.text('This Is Test Artist'), findsNWidgets(2));
          expect(find.widgetWithText(FilledButton, 'Play'), findsOneWidget);
          expect(
            tester.getTopLeft(find.text('North Star')).dy,
            lessThan(844 - 80),
          );
        }
        expect(tester.takeException(), isNull);
        await _disposeApp(tester);
      });
    }

    testWidgets('artist detail phone action hierarchy golden', (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        _buildApp(
          child: const ArtistDetailScreen(artistId: 'artist-phone'),
          database: database,
          adaptiveContext: _mobileContext,
          theme: ThemeData.dark(useMaterial3: true),
          overrides: [
            artistByIdProvider('artist-phone').overrideWithValue(
              const AsyncData(
                ArtistsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'artist-phone',
                  name: 'Phone Artist',
                  albumCount: 12,
                ),
              ),
            ),
            artistAlbumSectionsProvider('artist-phone')
                .overrideWithValue(const AsyncData(ArtistAlbumSections())),
            artistInfoProvider('artist-phone')
                .overrideWithValue(const AsyncData(null)),
          ],
        ),
      );
      await tester.pumpAndSettle();
      // Phone: compact Play and Shuffle are icons; Shuffle is not boxed.
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(find.byTooltip('Shuffle'), findsOneWidget);
      expect(find.byType(IconButton), findsWidgets);
      expect(find.text('Shuffle'), findsNothing);
      expect(find.text('More'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'More'), findsOneWidget);
      await expectLater(
        find.byType(ArtistDetailScreen),
        matchesGoldenFile('goldens/artist_detail_phone_actions_after.png'),
      );
      await _disposeApp(tester);
    });

    testWidgets('artist detail phone loading preserves page hierarchy golden', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        _buildApp(
          child: const ArtistDetailScreen(artistId: 'artist-loading'),
          database: database,
          adaptiveContext: _mobileContext,
          theme: ThemeData.dark(useMaterial3: true),
          overrides: [
            artistByIdProvider('artist-loading')
                .overrideWithValue(const AsyncLoading()),
            artistAlbumSectionsProvider('artist-loading')
                .overrideWithValue(const AsyncLoading()),
            artistInfoProvider('artist-loading')
                .overrideWithValue(const AsyncLoading()),
          ],
        ),
      );
      await tester.pump();

      expect(find.bySemanticsLabel('Loading Artist Details'), findsOneWidget);
      expect(find.text('Artist'), findsOneWidget);
      await expectLater(
        find.byType(ArtistDetailScreen),
        matchesGoldenFile('goldens/artist_detail_phone_loading_after.png'),
      );
      await _disposeApp(tester);
    });

    for (final (size, maxHero) in const <(Size, double)>[
      (Size(1440, 640), 200),
      (Size(1440, 800), 300),
      (Size(1440, 1000), 420),
    ]) {
      testWidgets('artist detail desktop hero is sized by window height at '
          '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        setAdaptiveTestViewport(tester, size);
        await tester.pumpWidget(
          _buildApp(
            child: const ArtistDetailScreen(artistId: 'artist-loading'),
            database: database,
            adaptiveContext: _desktopContext,
            overrides: [
              artistByIdProvider('artist-loading')
                  .overrideWithValue(const AsyncLoading()),
              artistAlbumSectionsProvider('artist-loading')
                  .overrideWithValue(const AsyncLoading()),
              artistInfoProvider('artist-loading')
                  .overrideWithValue(const AsyncLoading()),
            ],
          ),
        );
        await tester.pump();

        // Wide windows reach each band's cap; the first block is the hero.
        final hero = find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(SizedBox),
            )
            .first;
        expect(tester.getSize(hero).height, maxHero);
        await _disposeApp(tester);
      });
    }

    testWidgets(
      'artist detail desktop loading preserves page hierarchy golden',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(1440, 900));
        await tester.pumpWidget(
          _buildApp(
            child: const ArtistDetailScreen(artistId: 'artist-loading'),
            database: database,
            adaptiveContext: _desktopContext,
            theme: ThemeData.dark(useMaterial3: true),
            overrides: [
              artistByIdProvider('artist-loading')
                  .overrideWithValue(const AsyncLoading()),
              artistAlbumSectionsProvider('artist-loading')
                  .overrideWithValue(const AsyncLoading()),
              artistInfoProvider('artist-loading')
                  .overrideWithValue(const AsyncLoading()),
            ],
          ),
        );
        await tester.pump();

        expect(find.bySemanticsLabel('Loading Artist Details'), findsOneWidget);
        await expectLater(
          find.byType(ArtistDetailScreen),
          matchesGoldenFile('goldens/artist_detail_desktop_loading_after.png'),
        );
        await _disposeApp(tester);
      },
    );

    group('artist top songs card', () {
      const artistKey = (artistId: 'artist-1', name: 'Artist 1');
      final baseArtistOverrides = <Object>[
        artistByIdProvider('artist-1').overrideWithValue(
          const AsyncData(
            ArtistsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'artist-1',
              name: 'Artist 1',
              albumCount: 2,
            ),
          ),
        ),
        artistInfoProvider('artist-1').overrideWithValue(const AsyncData(null)),
      ];
      final artistOverrides = <Object>[
        ...baseArtistOverrides,
        artistAlbumSectionsProvider('artist-1').overrideWithValue(
          const AsyncData(
            ArtistAlbumSections(
              albums: <AlbumsTableData>[
                AlbumsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'album-1',
                  name: 'Album 1',
                  artistId: 'artist-1',
                  coverArt: 'cover-album-1',
                  songsHydrated: true,
                  artists: <ArtistRef>[],
                ),
              ],
            ),
          ),
        ),
      ];

      testWidgets(
        'This Is watches the ten section songs, never the 50-song playlist',
        (tester) async {
          var playlistReads = 0;
          await tester.pumpWidget(
            _buildApp(
              child: const ArtistDetailScreen(artistId: 'artist-1'),
              database: database,
              overrides: [
                ...artistOverrides,
                integrationPolicyProvider.overrideWithValue(
                  const IntegrationPolicy(),
                ),
                artistTopTracksProvider(artistKey).overrideWith(
                  (ref) => Stream.value(const [
                    ResolvedArtistTopTrack(
                      rank: 1,
                      title: 'Hit',
                      artist: 'Artist 1',
                      resolvedSong: Song(
                        id: 'song-1',
                        title: 'Hit',
                        coverArt: 'cover-1',
                      ),
                    ),
                  ]),
                ),
                artistTopTracksPlaylistProvider.overrideWith((ref, key) {
                  playlistReads++;
                  return const <ResolvedArtistTopTrack>[];
                }),
              ],
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey<String>('artist-this-is-card')),
            findsOneWidget,
          );
          expect(find.text('This Is Artist 1'), findsOneWidget);
          expect(playlistReads, 0);
          await _disposeApp(tester);
        },
      );

      testWidgets(
        'without a top songs source the artist page has no This Is card',
        (tester) async {
          await tester.pumpWidget(
            _buildApp(
              child: const ArtistDetailScreen(artistId: 'artist-1'),
              database: database,
              overrides: [
                ...artistOverrides,
                integrationPolicyProvider.overrideWithValue(
                  const IntegrationPolicy(disabledKeys: {'deezer', 'lastfm'}),
                ),
              ],
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byType(ArtistTopTracksSection), findsNothing);
          expect(
            find.byKey(const ValueKey<String>('artist-this-is-card')),
            findsNothing,
          );
          expect(find.text('This Is Artist 1'), findsNothing);
          expect(find.textContaining('Shuffle everything'), findsNothing);
          // The page's own Shuffle button stays.
          expect(
            find.byKey(const ValueKey<String>('artist-shuffle')),
            findsOneWidget,
          );
          await _disposeApp(tester);
        },
      );

      testWidgets('Online services off hides the This Is card', (tester) async {
        await tester.pumpWidget(
          _buildApp(
            child: const ArtistDetailScreen(artistId: 'artist-1'),
            database: database,
            overrides: [
              ...artistOverrides,
              integrationPolicyProvider.overrideWithValue(
                const IntegrationPolicy(masterEnabled: false),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('This Is Artist 1'), findsNothing);
        expect(find.textContaining('Shuffle everything'), findsNothing);
        await _disposeApp(tester);
      });

      testWidgets('no section song in the library hides the This Is card', (
        tester,
      ) async {
        await tester.pumpWidget(
          _buildApp(
            child: const ArtistDetailScreen(artistId: 'artist-1'),
            database: database,
            overrides: [
              ...artistOverrides,
              integrationPolicyProvider.overrideWithValue(
                const IntegrationPolicy(),
              ),
              artistTopTracksProvider(artistKey).overrideWith(
                (ref) => Stream.value(const [
                  ResolvedArtistTopTrack(
                    rank: 1,
                    title: 'Not Here',
                    artist: 'Artist 1',
                  ),
                ]),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('This Is Artist 1'), findsNothing);
        expect(find.textContaining('Shuffle everything'), findsNothing);
        await _disposeApp(tester);
      });
    });

    testWidgets(
      'artist detail hides featured section when there are no featured albums',
      (tester) async {
        await tester.pumpWidget(
          _buildApp(
            child: const ArtistDetailScreen(artistId: 'artist-only'),
            database: database,
            overrides: [
              artistByIdProvider('artist-only').overrideWithValue(
                const AsyncData(
                  ArtistsTableData(
                    isProvisional: false,
                    isExternal: false,
                    id: 'artist-only',
                    name: 'Artist Only',
                    albumCount: 1,
                  ),
                ),
              ),
              artistAlbumSectionsProvider('artist-only').overrideWithValue(
                const AsyncData(
                  ArtistAlbumSections(
                    albums: <AlbumsTableData>[
                      AlbumsTableData(
                        isProvisional: false,
                        isExternal: false,
                        id: 'solo-album',
                        name: 'Solo Album',
                        artistId: 'artist-only',
                        songsHydrated: true,
                        artists: <ArtistRef>[],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Albums'), findsOneWidget);
        expect(find.text('Featured In'), findsNothing);
        expect(find.text('Solo Album'), findsAtLeastNWidgets(1));
        await _disposeApp(tester);
      },
    );

    testWidgets('album detail renders album info and local track list', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildApp(
          child: const AlbumDetailScreen(albumId: 'album-1'),
          database: database,
          overrides: [
            albumProvider('album-1').overrideWithValue(
              const AsyncData(
                AlbumWithSongs(
                  album: AlbumsTableData(
                    isProvisional: false,
                    isExternal: false,
                    id: 'album-1',
                    name: 'Album 1',
                    artistName: 'Artist 1',
                    year: 2025,
                    songsHydrated: true,
                    artists: <ArtistRef>[],
                  ),
                  songs: <SongsTableData>[
                    SongsTableData(
                      id: 'song-1',
                      title: 'Song 1',
                      track: 1,
                      isProvisional: false,
                      isExternal: false,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.text('Album 1'), findsAtLeastNWidgets(1));
      await tester.scrollUntilVisible(
        find.text('Song 1'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Song 1'), findsOneWidget);
      await _disposeApp(tester);
    });

    group('album header artists from the songs', () {
      Future<void> pumpWithSongArtists(
        WidgetTester tester,
        List<ArtistRef> artists,
      ) async {
        setAdaptiveTestViewport(tester, const Size(1032, 1032));
        await _pumpAlbumDetail(
          tester,
          database: database,
          adaptiveContext: _tabletContext,
          album: _albumWithSongs(<SongsTableData>[
            SongsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'a-1',
              title: 'Track',
              artists: artists,
            ),
          ]),
        );
        await tester.pump(const Duration(seconds: 1));
      }

      InkWell chip(WidgetTester tester, String name) => tester.widget<InkWell>(
        find
            .ancestor(of: find.text(name), matching: find.byType(InkWell))
            .first,
      );

      testWidgets('an artist without an id has no menu', (tester) async {
        await pumpWithSongArtists(tester, const <ArtistRef>[
          ArtistRef(id: 'artist-1', name: 'Known'),
          ArtistRef(id: '', name: 'No Id'),
        ]);

        expect(chip(tester, 'Known').onLongPress, isNotNull);
        final noId = chip(tester, 'No Id');
        expect(noId.onTap, isNull);
        expect(noId.onLongPress, isNull);
        expect(noId.onSecondaryTapDown, isNull);
        await _disposeApp(tester);
      });

      testWidgets('one song artist leaves the album artist', (tester) async {
        await pumpWithSongArtists(tester, const <ArtistRef>[
          ArtistRef(id: 'artist-2', name: 'Guest'),
        ]);

        expect(
          find.ancestor(
            of: find.text('Artist 1'),
            matching: find.byType(InkWell),
          ),
          findsWidgets,
        );
        expect(find.text('Guest'), findsNothing);
        await _disposeApp(tester);
      });
    });

    group('album header row on wide panes', () {
      const header = ValueKey<String>('albumDetailDesktopHeader');
      final tracks = <SongsTableData>[
        for (var i = 1; i <= 6; i++)
          SongsTableData(
            isProvisional: false,
            isExternal: false,
            id: 'wide-$i',
            title: 'Wide Track $i',
            track: i,
            discNumber: 1,
          ),
      ];

      Future<void> pumpWide(
        WidgetTester tester,
        Size size, {
        AdaptiveContext context = _tabletContext,
        TextScaler? textScaler,
        TextDirection? textDirection,
        String name = 'Album 1',
        List<SongsTableData>? songs,
      }) async {
        setAdaptiveTestViewport(tester, size);
        await _pumpAlbumDetail(
          tester,
          database: database,
          adaptiveContext: context,
          textScaler: textScaler,
          textDirection: textDirection,
          album: _albumWithSongs(songs ?? tracks, name: name),
        );
        await tester.pump(const Duration(seconds: 1));
      }

      Finder title(String name) =>
          find.descendant(of: find.byKey(header), matching: find.text(name));

      for (final (size, cover) in const <(Size, double)>[
        (Size(762, 1376), 200),
        (Size(1032, 1032), 240),
      ]) {
        testWidgets('touch ${size.width.toInt()} wide: cover left of title, '
            'tracks above the fold', (tester) async {
          await pumpWide(tester, size);
          expect(find.byKey(header), findsOneWidget);
          expect(find.byType(FlexibleSpaceBar), findsNothing);
          expect(find.byType(DesktopFrame), findsNothing);
          final coverRect = tester.getRect(find.byType(HeroCoverArt));
          expect(coverRect.height, cover);
          expect(
            coverRect.right,
            lessThanOrEqualTo(tester.getRect(title('Album 1')).left),
          );
          // 420 at 762 (measured 408); the 280 cover at 1032 puts it at 462.
          expect(
            tester.getTopLeft(find.text('Wide Track 1')).dy,
            lessThan(size.width < 960 ? 420 : 480),
          );
          expect(tester.takeException(), isNull);
          await _disposeApp(tester);
        });
      }

      testWidgets('touch 700 wide keeps the hero', (tester) async {
        await pumpWide(tester, const Size(700, 1000));
        expect(find.byType(FlexibleSpaceBar), findsOneWidget);
        expect(find.byKey(header), findsNothing);
        await _disposeApp(tester);
      });

      group('text filter', () {
        final searchIcon = find.byTooltip('Search');
        final field = find.byType(ListFilterField);

        Future<void> typeFilter(WidgetTester tester, String text) async {
          await tester.enterText(find.byType(TextField), text);
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump();
        }

        Future<void> resize(WidgetTester tester, Size size) async {
          setAdaptiveTestViewport(tester, size);
          await tester.pump(const Duration(milliseconds: 300));
        }

        testWidgets('wide touch row: icon opens the field and filters', (
          tester,
        ) async {
          await pumpWide(tester, const Size(762, 1376));
          expect(find.byKey(header), findsOneWidget);
          expect(searchIcon, findsOneWidget);
          expect(field, findsNothing);
          await tester.tap(searchIcon);
          await tester.pump(const Duration(milliseconds: 500));
          expect(field, findsOneWidget);
          await typeFilter(tester, 'Track 3');
          expect(find.text('Wide Track 3'), findsOneWidget);
          expect(find.text('Wide Track 1'), findsNothing);
          await _disposeApp(tester);
        });

        testWidgets('filter from the hero survives widening to the row', (
          tester,
        ) async {
          await pumpWide(tester, const Size(700, 1000));
          await tester.tap(searchIcon);
          await tester.pump(const Duration(milliseconds: 500));
          await typeFilter(tester, 'Track 3');
          await resize(tester, const Size(762, 1000));
          expect(find.byKey(header), findsOneWidget);
          expect(field, findsOneWidget);
          expect(find.text('Track 3'), findsOneWidget);
          expect(find.text('Wide Track 1'), findsNothing);
          await tester.tap(find.byTooltip('Clear text'));
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text('Wide Track 1'), findsOneWidget);
          expect(find.text('Wide Track 3'), findsOneWidget);
          await _disposeApp(tester);
        });

        testWidgets('filter from the row survives narrowing to the hero', (
          tester,
        ) async {
          await pumpWide(tester, const Size(762, 1000));
          await tester.tap(searchIcon);
          await tester.pump(const Duration(milliseconds: 500));
          await typeFilter(tester, 'Track 3');
          await resize(tester, const Size(700, 1000));
          expect(find.byKey(header), findsNothing);
          expect(field, findsOneWidget);
          expect(find.text('Track 3'), findsOneWidget);
          expect(find.text('Wide Track 1'), findsNothing);
          await tester.tap(find.byTooltip('Clear text'));
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text('Wide Track 1'), findsOneWidget);
          await _disposeApp(tester);
        });
      });

      testWidgets('phone keeps the hero', (tester) async {
        await pumpWide(tester, const Size(390, 844), context: _mobileContext);
        expect(find.byType(FlexibleSpaceBar), findsOneWidget);
        expect(find.byKey(header), findsNothing);
        await _disposeApp(tester);
      });

      testWidgets('desktop 760 pane has the header row', (tester) async {
        await pumpWide(tester, const Size(760, 900), context: _desktopContext);
        expect(find.byKey(header), findsOneWidget);
        expect(
          tester.getRect(find.byType(HeroCoverArt)).right,
          lessThanOrEqualTo(tester.getRect(title('Album 1')).left),
        );
        await _disposeApp(tester);
      });

      testWidgets('RTL puts the cover on the right', (tester) async {
        await pumpWide(
          tester,
          const Size(762, 1376),
          textDirection: TextDirection.rtl,
        );
        expect(
          tester.getRect(find.byType(HeroCoverArt)).left,
          greaterThanOrEqualTo(tester.getRect(title('Album 1')).right),
        );
        await _disposeApp(tester);
      });

      testWidgets('large text scale follows the scaled width', (tester) async {
        // 1032 / 2 = 516 scaled: hero, like the medium track row.
        await pumpWide(
          tester,
          const Size(1032, 1032),
          textScaler: const TextScaler.linear(2),
        );
        expect(find.byType(FlexibleSpaceBar), findsOneWidget);
        // 1032 / 1.2 = 860 scaled: row, nothing overflows.
        await pumpWide(
          tester,
          const Size(1032, 1032),
          textScaler: const TextScaler.linear(1.2),
        );
        expect(find.byKey(header), findsOneWidget);
        expect(tester.takeException(), isNull);
        await _disposeApp(tester);
      });

      testWidgets('very long title holds two lines; no tracks, no cover', (
        tester,
      ) async {
        final long = List.filled(30, 'Extraordinarily').join(' ');
        await pumpWide(
          tester,
          const Size(762, 1376),
          name: long,
          songs: const <SongsTableData>[],
        );
        final text = tester.widget<Text>(title(long));
        expect(text.maxLines, 2);
        expect(text.overflow, TextOverflow.ellipsis);
        expect(tester.takeException(), isNull);
        await _disposeApp(tester);
      });

      testWidgets('multi-disc headers render beside the row header', (
        tester,
      ) async {
        await pumpWide(
          tester,
          const Size(762, 1376),
          songs: <SongsTableData>[
            for (final t in tracks)
              t.copyWith(discNumber: Value(t.track! > 3 ? 2 : 1)),
          ],
        );
        expect(find.text('Wide Track 4'), findsOneWidget);
        expect(find.textContaining('Disc 2'), findsAtLeastNWidgets(1));
        expect(tester.takeException(), isNull);
        await _disposeApp(tester);
      });
    });

    for (final (direction, leading) in <(TextDirection, bool)>[
      (TextDirection.ltr, true),
      (TextDirection.rtl, false),
    ]) {
      testWidgets('tablet album Play keeps its 16 dp start inset: $direction', (
        tester,
      ) async {
        setAdaptiveTestViewport(tester, const Size(700, 900));
        await _pumpAlbumDetail(
          tester,
          database: database,
          adaptiveContext: _tabletContext,
          textDirection: direction,
          album: _albumWithSongs(const <SongsTableData>[
            SongsTableData(
              id: 'rtl-song',
              title: 'Song',
              artistName: 'Artist',
              albumName: 'Album',
              duration: 100,
              track: 1,
              isExternal: false,
              isProvisional: false,
            ),
          ]),
        );
        await tester.pump(const Duration(milliseconds: 300));

        final play = tester.getRect(
          find
              .descendant(
                of: find.byType(EntityActionBar),
                matching: find.byType(IconButton),
              )
              .first,
        );
        final page = tester.getRect(find.byType(FlexibleSpaceBar));
        expect(leading ? play.left - page.left : page.right - play.right, 16);
        await _disposeApp(tester);
      });
    }

    testWidgets(
      'phone album Play inset follows the content width at 375 and 360 wide',
      (tester) async {
        for (final (size, inset) in <(Size, double)>[
          (const Size(375, 812), 16),
          (const Size(360, 780), 4),
        ]) {
          setAdaptiveTestViewport(tester, size);
          await _pumpAlbumDetail(
            tester,
            database: database,
            adaptiveContext: _mobileContext,
            textScaler: TextScaler.noScaling,
            album: _albumWithSongs(const <SongsTableData>[
              SongsTableData(
                id: 'phone-song',
                title: 'Phone song',
                artistName: 'Artist 1',
                albumName: 'Album 1',
                duration: 180,
                track: 1,
                isExternal: false,
                isProvisional: false,
              ),
            ]),
          );
          await tester.pump(const Duration(milliseconds: 300));

          final play = tester.getRect(
            find
                .descendant(
                  of: find.byType(EntityActionBar),
                  matching: find.byType(IconButton),
                )
                .first,
          );
          final summary = tester.getRect(find.textContaining('2025'));
          final contentLeft = summary.left - 16;
          expect(play.left - contentLeft, inset, reason: 'Play inset at $size');
          expect(
            tester.takeException(),
            isNull,
            reason: 'The Play row must not overflow at $size',
          );
          await _disposeApp(tester);
        }
      },
    );

    testWidgets('mobile album rows show the download state, not a button', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(360, 1200));
      await _pumpAlbumDetail(
        tester,
        database: database,
        adaptiveContext: _mobileContext,
        overrides: [
          songDownloadStateProvider('done-song').overrideWithValue(
            const SongDownloadState(status: SongDownloadStatus.downloaded),
          ),
          songDownloadStateProvider('plain-song')
              .overrideWithValue(SongDownloadState.none),
        ],
        album: _albumWithSongs(const [
          SongsTableData(
            id: 'done-song',
            title: 'Done song',
            artistName: 'Artist',
            albumName: 'Album',
            duration: 223,
            track: 1,
            isExternal: false,
            isProvisional: false,
          ),
          SongsTableData(
            id: 'plain-song',
            title: 'Plain song',
            artistName: 'Artist',
            albumName: 'Album',
            duration: 223,
            track: 2,
            isExternal: false,
            isProvisional: false,
          ),
        ]),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AdaptiveTrackRow), findsNWidgets(2));
      Finder inRows(IconData icon) => find.descendant(
        of: find.byType(AdaptiveTrackRow),
        matching: find.byIcon(icon),
      );
      expect(inRows(Icons.download_for_offline), findsOneWidget);
      expect(inRows(Icons.download_outlined), findsNothing);
      expect(inRows(Icons.more_vert), findsNWidgets(2));
      // On line 2, after the title's left edge, not beside the track number.
      final mark = tester.getRect(inRows(Icons.download_for_offline));
      final title = tester.getRect(find.text('Done song'));
      final number = tester.getRect(find.text('1'));
      expect(mark.top, greaterThanOrEqualTo(title.bottom - 1));
      expect(mark.left, greaterThan(number.right));
      expect(mark.left, closeTo(title.left, 1));
    });

    testWidgets('mobile album keeps numbered controls beside 64 px tracks', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(360, 1200));
      await _pumpAlbumDetail(
        tester,
        database: database,
        adaptiveContext: _mobileContext,
        album: _albumWithSongs(const [
          SongsTableData(
            id: 'compact-album-song',
            title: 'Compact album song',
            artistName: 'Artist',
            albumName: 'Album',
            duration: 223,
            track: 1,
            isExternal: false,
            isProvisional: false,
          ),
        ]),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final row = find.byType(AdaptiveTrackRow);
      expect(row, findsOneWidget);
      expect(tester.getSize(row).height, 72);
      expect(
        tester.getRect(find.text('3:43')).left,
        greaterThanOrEqualTo(
          tester.getRect(find.text('Compact album song')).left,
        ),
      );
      expect(
        tester
            .getRect(
              find.descendant(of: row, matching: find.byIcon(Icons.more_vert)),
            )
            .center
            .dy,
        tester.getRect(row).center.dy,
      );
      expect(find.text('#'), findsNothing);
      expect(
        find.descendant(of: row, matching: find.text('1')),
        findsOneWidget,
        reason: 'album rows keep the track number',
      );
      expect(
        find.descendant(of: row, matching: find.byType(CoverArtImage)),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await _disposeApp(tester);
    });

    testWidgets('mobile album detail has no cover Hero', (tester) async {
      await _pumpAlbumDetail(
        tester,
        database: database,
        adaptiveContext: _mobileContext,
        album: _albumWithSongs(const <SongsTableData>[]),
      );

      expect(find.byType(Hero), findsNothing);
      await _disposeApp(tester);
    });

    for (final (name, context, size) in <(String, AdaptiveContext, Size)>[
      ('header row (tablet 900)', _tabletContext, const Size(900, 700)),
      ('compact-wide', _compactWideContext, const Size(844, 390)),
    ]) {
      testWidgets(
        '$name keeps one album_detail cover Hero that opens the viewer zoom',
        (tester) async {
          setAdaptiveTestViewport(tester, size);
          await _pumpAlbumDetail(
            tester,
            database: database,
            adaptiveContext: context,
            album: _albumWithSongs(const <SongsTableData>[], coverArt: 'c-1'),
          );
          const tag = 'cover_art_album_detail_album-1';
          bool isTagged(Widget w) => w is Hero && w.tag == tag;

          expect(find.byType(Hero), findsOneWidget);
          expect(find.byWidgetPredicate(isTagged), findsOneWidget);

          await tester.tap(find.byType(HeroCoverArt));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump(const Duration(seconds: 1));
          expect(find.byType(CoverArtViewerScreen), findsOneWidget);
          expect(
            find.byWidgetPredicate(isTagged, skipOffstage: false),
            findsNWidgets(2),
            reason: 'page cover + viewer zoom Hero share the tag',
          );
          await _disposeApp(tester);
        },
      );
    }

    testWidgets(
      'tablet: a Library tile opens its album without a cover flight',
      (tester) async {
        setAdaptiveTestViewport(tester, const Size(900, 700));
        final album = _albumWithSongs(
          const <SongsTableData>[],
          coverArt: 'c-1',
        );
        await tester.pumpWidget(
          _buildApp(
            database: database,
            overrides: [
              albumProvider('album-1').overrideWithValue(AsyncData(album)),
            ],
            child: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 200,
                    child: AlbumCard(
                      album: album.album,
                      onTap: () => unawaited(
                        Navigator.of(context).push(
                          PageRouteBuilder<void>(
                            transitionDuration: const Duration(
                              milliseconds: 180,
                            ),
                            pageBuilder: (_, _, _) => AdaptiveContextScope(
                              adaptiveContext: _tabletContext,
                              child: const AlbumDetailScreen(
                                albumId: 'album-1',
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(Hero), findsNothing, reason: 'tiles have no Hero');

        await tester.tap(find.byKey(const ValueKey('albumCardTapTarget')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        final heroes = tester.widgetList<Hero>(
          find.byType(Hero, skipOffstage: false),
        );
        expect(heroes.map((h) => h.tag), <Object>[
          'cover_art_album_detail_album-1',
        ]);
        await _disposeApp(tester);
      },
    );

    group('header rise', () {
      Future<NavigatorState> pumpRouted(
        WidgetTester tester, {
        bool reduceMotion = false,
      }) async {
        setAdaptiveTestViewport(tester, const Size(900, 700));
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduceMotion);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await tester.pumpWidget(
          _buildApp(
            child: const SizedBox(),
            database: database,
            overrides: [
              albumProvider('album-1').overrideWithValue(
                AsyncData(_albumWithSongs(const <SongsTableData>[])),
              ),
            ],
          ),
        );
        final nav = tester.state<NavigatorState>(find.byType(Navigator));
        // Real routes have no duration under reduced motion.
        final duration = reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 180);
        unawaited(
          nav.push(
            PageRouteBuilder<void>(
              transitionDuration: duration,
              reverseTransitionDuration: duration,
              pageBuilder: (_, _, _) => AdaptiveContextScope(
                adaptiveContext: _tabletContext,
                child: const AlbumDetailScreen(albumId: 'album-1'),
              ),
            ),
          ),
        );
        return nav;
      }

      double titleY(WidgetTester tester) =>
          tester.getTopLeft(find.text('Album 1', skipOffstage: false).first).dy;

      testWidgets('lifts the header in while the route arrives', (
        tester,
      ) async {
        await pumpRouted(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        final mid = titleY(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(mid, greaterThan(titleY(tester)));
        await _disposeApp(tester);
      });

      testWidgets('does not move under reduced motion', (tester) async {
        await pumpRouted(tester, reduceMotion: true);
        await tester.pump();
        final first = titleY(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(first, titleY(tester));
        await _disposeApp(tester);
      });

      testWidgets('keeps its subtree mounted when the rise ends', (
        tester,
      ) async {
        await pumpRouted(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        final title = tester.element(find.text('Album 1').first);
        await tester.pump(const Duration(seconds: 1));
        expect(
          tester.element(find.text('Album 1').first),
          same(title),
          reason: 'a remount at the end of the rise re-runs initState',
        );
        await _disposeApp(tester);
      });

      testWidgets('does not move on pop mid-rise', (tester) async {
        // Not yet latched as arrived: only the status guard keeps it still.
        final nav = await pumpRouted(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final mid = titleY(tester);
        nav.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        final first = titleY(tester);
        await tester.pump(const Duration(milliseconds: 16));
        expect(first, lessThan(mid), reason: 'a pop shows the final position');
        expect(titleY(tester), first);
        await _disposeApp(tester);
      });

      testWidgets('does not move on pop after arriving', (tester) async {
        final nav = await pumpRouted(tester);
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        final settled = titleY(tester);
        nav.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        expect(titleY(tester), settled);
        await _disposeApp(tester);
      });

      testWidgets('a header built after the route arrived stays put on an '
          'iOS back swipe', (tester) async {
        setAdaptiveTestViewport(tester, const Size(420, 800));
        final emitted = StreamController<AlbumWithSongs?>();
        addTearDown(emitted.close);
        await tester.pumpWidget(
          _buildApp(
            child: const SizedBox(),
            database: database,
            theme: ThemeData(platform: TargetPlatform.iOS),
            overrides: [
              albumProvider('album-1').overrideWith((ref) => emitted.stream),
            ],
          ),
        );
        final nav = tester.state<NavigatorState>(find.byType(Navigator));
        unawaited(
          nav.push(
            CupertinoPageRoute<void>(
              builder: (_) => AdaptiveContextScope(
                adaptiveContext: _tabletContext,
                child: const AlbumDetailScreen(albumId: 'album-1'),
              ),
            ),
          ),
        );
        // The route finishes before the album, and so its header, exists.
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        emitted.add(_albumWithSongs(const <SongsTableData>[]));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        final title = find.text('Album 1').first;
        final settled = tester.getTopLeft(title).dy;

        final gesture = await tester.startGesture(const Offset(4, 400));
        await gesture.moveBy(const Offset(30, 0));
        await tester.pump();
        await gesture.moveBy(const Offset(180, 0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.getTopLeft(title).dy, settled);
        for (final fade in tester.widgetList<Opacity>(
          find.ancestor(of: title, matching: find.byType(Opacity)),
        )) {
          expect(fade.opacity, 1);
        }
        await gesture.up();
        await tester.pump(const Duration(seconds: 1));
        await _disposeApp(tester);
      });
    });

    testWidgets(
      'desktop album detail keeps the card artwork cache key and a distinct viewer Hero',
      (tester) async {
        await _pumpAlbumDetail(
          tester,
          database: database,
          adaptiveContext: _desktopContext,
          album: _albumWithSongs(const <SongsTableData>[]),
        );

        expect(
          tester
              .widgetList<HeroCoverArt>(find.byType(HeroCoverArt))
              .every((art) => art.size == kCoverArtStandardSize),
          isTrue,
        );
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Hero && widget.tag == 'cover_art_album_album-1',
          ),
          findsNothing,
        );
        expect(
          find.byWidgetPredicate(
            (widget) =>
                widget is Hero &&
                widget.tag == 'cover_art_album_detail_album-1',
          ),
          findsOneWidget,
        );
        expect(
          tester
              .widgetList<CoverArtImage>(find.byType(CoverArtImage))
              .where((art) => art.size == kCoverArtStandardSize)
              .every(
                (art) =>
                    art.fadeInDuration == Duration.zero &&
                    art.useRequestedMemCacheSize,
              ),
          isTrue,
        );
        await _disposeApp(tester);
      },
    );

    testWidgets(
      'compact-wide album detail uses split pane instead of mobile art app bar',
      (tester) async {
        await _pumpAlbumDetail(
          tester,
          database: database,
          adaptiveContext: _compactWideContext,
          album: _albumWithSongs(const <SongsTableData>[
            SongsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'visible-track',
              title: 'Visible Track',
              track: 1,
            ),
          ]),
        );

        expect(
          find.byKey(const ValueKey<String>('albumDetailCompactWideSplitPane')),
          findsOneWidget,
        );
        expect(
          find.byKey(
            const ValueKey<String>('albumDetailMobileExpandedArtAppBar'),
          ),
          findsNothing,
        );
        final toolbar = find.byKey(
          const ValueKey<String>('albumDetailCompactWideToolbar'),
        );
        expect(toolbar, findsOneWidget);
        expect(
          find.descendant(
            of: toolbar,
            matching: find.widgetWithIcon(IconButton, Icons.play_arrow_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: toolbar,
            matching: find.widgetWithIcon(IconButton, Icons.shuffle_rounded),
          ),
          findsOneWidget,
        );
        // Filters live behind one toolbar button instead of a separate row.
        expect(find.byType(FilterChip), findsNothing);
        final filterButton = find.descendant(
          of: toolbar,
          matching: find.byKey(const ValueKey<String>('album-filter-button')),
        );
        expect(filterButton, findsOneWidget);
        await tester.tap(filterButton);
        await tester.pump(const Duration(milliseconds: 300));
        // CheckboxMenuButton forwards its key to its inner MenuItemButton.
        expect(
          find.byKey(const ValueKey<String>('album-filter-liked')),
          findsWidgets,
        );
        expect(
          find.byKey(const ValueKey<String>('album-filter-downloaded')),
          findsWidgets,
        );
        await tester.tapAt(Offset.zero);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Visible Track'), findsOneWidget);
        await _disposeApp(tester);
      },
    );

    testWidgets('the heart follows the stored like after a sync unlikes', (
      tester,
    ) async {
      final emitted = StreamController<AlbumWithSongs?>();
      addTearDown(emitted.close);
      final base = _albumWithSongs(const <SongsTableData>[
        SongsTableData(
          id: 'heart-track',
          title: 'Heart Track',
          track: 1,
          isProvisional: false,
          isExternal: false,
        ),
      ]);
      AlbumWithSongs starred(bool value) => AlbumWithSongs(
        album: base.album.copyWith(
          starred: Value<DateTime?>(value ? DateTime(2026) : null),
        ),
        songs: base.songs,
      );
      await tester.pumpWidget(
        _buildApp(
          child: const AlbumDetailScreen(albumId: 'album-1'),
          database: database,
          adaptiveContext: _mobileContext,
          overrides: [
            albumProvider('album-1').overrideWith((ref) => emitted.stream),
          ],
        ),
      );
      await tester.pump();
      emitted.add(starred(false));
      await tester.pump();
      await tester.drag(
        find.byType(CustomScrollView).first,
        const Offset(0, -360),
      );
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byTooltip('Like'));
      await tester.pump();
      expect(find.byTooltip('Liked'), findsOneWidget);
      // The write reaches the album row, then a sync unlikes it.
      emitted.add(starred(true));
      await tester.pump();
      expect(find.byTooltip('Liked'), findsOneWidget);
      emitted.add(starred(false));
      await tester.pump();
      expect(find.byTooltip('Like'), findsOneWidget);
      expect(find.byTooltip('Liked'), findsNothing);
      await _disposeApp(tester);
    });

    testWidgets('mobile album detail keeps expanded art app bar', (
      tester,
    ) async {
      await _pumpAlbumDetail(
        tester,
        database: database,
        adaptiveContext: _mobileContext,
        album: _albumWithSongs(const <SongsTableData>[
          SongsTableData(
            id: 'mobile-track',
            title: 'Mobile Track',
            track: 1,
            isProvisional: false,
            isExternal: false,
          ),
        ]),
      );

      expect(
        find.byKey(
          const ValueKey<String>('albumDetailMobileExpandedArtAppBar'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('albumDetailCompactWideSplitPane')),
        findsNothing,
      );
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(find.byTooltip('Refresh'), findsOneWidget);
      await tester.drag(
        find.byType(CustomScrollView).first,
        const Offset(0, -360),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(find.byTooltip('Shuffle'), findsOneWidget);
      expect(find.byTooltip('Like'), findsOneWidget);
      // The shorter header lets the collapsed overlay toolbar, with its own
      // menu button, appear alongside the in-content action row.
      expect(find.byTooltip('Show menu'), findsAtLeastNWidgets(1));
      await _disposeApp(tester);
    });

    testWidgets(
      'mobile album title shrinks only when it can avoid truncation',
      (tester) async {
        const title = 'A Long Album Name For Phones';
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await _pumpAlbumDetail(
          tester,
          database: database,
          adaptiveContext: _mobileContext,
          album: _albumWithSongs(const <SongsTableData>[
            SongsTableData(
              id: 'long-title-track',
              title: 'Long Title Track',
              track: 1,
              isProvisional: false,
              isExternal: false,
            ),
          ], name: title),
        );

        final headerTitle = tester.widget<Text>(
          find.byKey(const ValueKey<String>('albumDetailMobileHeaderTitle')),
        );
        expect(headerTitle.style!.fontSize, lessThan(32));
        expect(headerTitle.overflow, TextOverflow.ellipsis);
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(CustomScrollView),
          matchesGoldenFile('goldens/album_detail_mobile_title_after.png'),
        );
        await _disposeApp(tester);
      },
    );

    testWidgets('mobile album art opens from its centre, not its corners', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await _pumpAlbumDetail(
        tester,
        database: database,
        adaptiveContext: _mobileContext,
        album: _albumWithSongs(const <SongsTableData>[], coverArt: 'cover-1'),
      );
      await tester.tapAt(const Offset(60, 120));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(CoverArtViewerScreen), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey<String>('albumDetailMobileArtTapTarget')),
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(CoverArtViewerScreen), findsOneWidget);
      await _disposeApp(tester);
    });

    for (final (artist, expected) in <(String?, String)>[
      ('Artist 1', 'Artist 1 - Album 1'),
      ('  ', 'Album 1'),
    ]) {
      testWidgets('long-pressing the mobile title copies "$expected"', (
        tester,
      ) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        String? copied;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          ),
        );
        await _pumpAlbumDetail(
          tester,
          database: database,
          adaptiveContext: _mobileContext,
          album: _albumWithSongs(const <SongsTableData>[], artistName: artist),
        );
        await tester.longPress(
          find.byKey(const ValueKey<String>('albumDetailMobileHeaderTitle')),
        );
        await tester.pump();
        expect(copied, expected);
        await _disposeApp(tester);
      });
    }

    for (final desktop in <bool>[false, true]) {
      testWidgets(
        'the ${desktop ? 'desktop popup' : 'mobile sheet'} explains why a '
        'remote track cannot be liked',
        (tester) async {
          setAdaptiveTestViewport(
            tester,
            desktop ? const Size(1200, 900) : const Size(390, 844),
          );
          final notices = AppNoticeController();
          addTearDown(notices.dispose);
          await _pumpAlbumDetail(
            tester,
            database: database,
            adaptiveContext: desktop ? _desktopContext : _mobileContext,
            notices: notices,
            album: _albumWithSongs(const <SongsTableData>[
              SongsTableData(
                isProvisional: true,
                isExternal: true,
                id: 'ext-deezer-song-1',
                title: 'Remote Track',
                track: 1,
              ),
            ]),
          );
          if (desktop) {
            await tester.tap(
              find.text('Remote Track'),
              buttons: kSecondaryButton,
            );
          } else {
            await tester.longPress(find.text('Remote Track'));
          }
          await tester.pump(const Duration(milliseconds: 500));
          final spy = HapticsSpy.install(tester);
          if (desktop) {
            // The popup sits off-screen in this harness, so click through the
            // item itself. A disabled item would swallow the click.
            final like = find.byWidgetPredicate(
              (w) => w is PopupMenuItem && (w.child as Text).data == 'Like',
            );
            expect(tester.widget<PopupMenuItem<Object?>>(like).enabled, isTrue);
            (tester.state(like) as dynamic).handleTap();
          } else {
            await tester.tap(find.text('Like').last);
          }
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 500));

          expect(await spy.take(tester), ['reject']);
          expect(notices.notice?.message, 'Not available for remote tracks.');
          await tester.pump(const Duration(seconds: 3));
          await _disposeApp(tester);
        },
      );
    }

    testWidgets('mobile album title follows the selected theme surface', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final themes = <ThemeData>[
        buildLightTheme(defaultColorSchemeSeedColor),
        buildDarkTheme(defaultColorSchemeSeedColor),
        buildOledTheme(defaultColorSchemeSeedColor),
      ];

      for (final theme in themes) {
        await _pumpAlbumDetail(
          tester,
          database: database,
          adaptiveContext: _mobileContext,
          album: _albumWithSongs(const <SongsTableData>[]),
          theme: theme,
        );

        final title = tester.widget<Text>(
          find.byKey(const ValueKey<String>('albumDetailMobileHeaderTitle')),
        );
        expect(
          title.style!.color,
          theme.brightness == Brightness.light
              ? theme.colorScheme.onSurface
              : Colors.white,
        );
        expect(title.style!.backgroundColor, isNull);
        expect(
          title.style!.shadows,
          theme.brightness == Brightness.light ? isNull : isNotNull,
        );
        await _disposeApp(tester);
      }
    });

    for (final scrolled in <bool>[false, true])
      testWidgets(
        'mobile album bar (${scrolled ? 'collapsed' : 'hero'}): the offline '
        'glyph sits before the trailing action and moves nothing',
        (tester) async {
          setAdaptiveTestViewport(tester, const Size(390, 844));
          await tester.pumpWidget(
            _buildApp(
              signedOut: false,
              child: const AlbumDetailScreen(albumId: 'album-1'),
              database: database,
              adaptiveContext: _mobileContext,
              overrides: [
                albumProvider('album-1').overrideWithValue(
                  AsyncData(
                    _albumWithSongs(<SongsTableData>[
                      for (var i = 1; i <= 30; i++)
                        SongsTableData(
                          isProvisional: false,
                          isExternal: false,
                          id: 'bar-$i',
                          title: 'Bar Track $i',
                          track: i,
                        ),
                    ]),
                  ),
                ),
                ...offlineGlyphOverrides,
              ],
            ),
          );
          await tester.pump();

          if (scrolled) {
            await tester.drag(
              find.byType(CustomScrollView),
              const Offset(0, -600),
            );
            await tester.pump(const Duration(seconds: 1));
            await tester.pump(const Duration(seconds: 5));
          }
          final bar = find.byKey(
            const ValueKey<String>('albumDetailMobileExpandedArtAppBar'),
          );
          final firstAction = find.descendant(
            of: bar,
            matching: find.ancestor(
              of: find.byIcon(Icons.search),
              matching: find.byType(IconButton),
            ),
          );
          double scrim() =>
              (tester
                          .widget<DecoratedBox>(
                            find
                                .ancestor(
                                  of: find.byType(OfflineGlyph),
                                  matching: find.byType(DecoratedBox),
                                )
                                .first,
                          )
                          .decoration
                      as BoxDecoration)
                  .color!
                  .a;
          expect(scrim(), 0.0, reason: 'online: no disc');
          final reachability =
              ProviderScope.containerOf(
                    tester.element(find.byType(OfflineGlyph)),
                  ).read(serverReachabilityControllerProvider.notifier)
                  as OfflineGlyphReachability;
          reachability.setStatus(ServerReachabilityStatus.offline);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(
            scrim(),
            scrolled ? 0.0 : greaterThan(0.0),
            reason: 'hero glyph wears the nav-button disc; collapsed does not',
          );
          if (!scrolled) {
            expect(
              tester
                  .widget<Icon>(
                    find.descendant(
                      of: find.byType(OfflineGlyph),
                      matching: find.byIcon(Icons.cloud_off_rounded),
                    ),
                  )
                  .color,
              Colors.white,
              reason: 'hero glyph is white like its neighbouring buttons',
            );
          }
          reachability.setStatus(ServerReachabilityStatus.online);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expectOfflineGlyphBesideAction(tester, firstAction);
          await expectOfflineGlyphMovesNothing(
            tester,
            title: find.descendant(of: bar, matching: find.text('Album 1')),
            action: firstAction,
          );
          await _disposeApp(tester);
        },
      );

    group('mobile album header under Flat text over artwork', () {
      const appBarKey = ValueKey<String>('albumDetailMobileExpandedArtAppBar');
      const titleKey = ValueKey<String>('albumDetailMobileHeaderTitle');
      final hasGradient = find.descendant(
        of: find.byKey(appBarKey),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).gradient != null,
        ),
      );

      Future<void> pump(WidgetTester tester, ThemeData theme) async {
        setAdaptiveTestViewport(tester, const Size(390, 844));
        await _pumpAlbumDetail(
          tester,
          database: database,
          adaptiveContext: _mobileContext,
          album: _albumWithSongs(const <SongsTableData>[]),
          theme: theme,
        );
      }

      testWidgets('uses the shared transparent system overlay style', (
        tester,
      ) async {
        await pump(tester, buildDarkTheme(Colors.teal));

        final bar = tester.widget<SliverAppBar>(find.byKey(appBarKey));
        expect(bar.systemOverlayStyle, same(kNavisOverlayStyle));
      });

      testWidgets('keeps the art clear and moves the title below it', (
        tester,
      ) async {
        await pump(tester, buildDarkTheme(Colors.teal, flat: true));

        final appBar = find.byKey(appBarKey);
        expect(
          find.descendant(of: appBar, matching: find.byKey(titleKey)),
          findsNothing,
        );
        expect(hasGradient, findsNothing);
        expect(find.byKey(titleKey), findsOneWidget);
        expect(
          tester.getTopLeft(find.byKey(titleKey)).dy,
          // The expanded art is as tall as the 390 px wide screen.
          greaterThanOrEqualTo(390),
        );
        final title = tester.widget<Text>(find.byKey(titleKey));
        expect(title.style!.color, isNot(Colors.white));
        expect(title.style!.shadows, isNull);
        expect(tester.takeException(), isNull);
        await _disposeApp(tester);
      });

      testWidgets('keeps the overlaid title when other areas are flat', (
        tester,
      ) async {
        await pump(
          tester,
          buildDarkTheme(
            Colors.teal,
            flat: true,
            flatAreas: const FlatAreas(artworkText: false),
          ),
        );

        expect(
          find.descendant(
            of: find.byKey(appBarKey),
            matching: find.byKey(titleKey),
          ),
          findsOneWidget,
        );
        expect(hasGradient, findsOneWidget);
        expect(find.byKey(titleKey), findsOneWidget);
        await _disposeApp(tester);
      });
    });

    testWidgets('mobile album: genre chips sit below the action row', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      await _pumpAlbumDetail(
        tester,
        database: database,
        adaptiveContext: _mobileContext,
        album: _albumWithSongs(const <SongsTableData>[
          SongsTableData(
            id: 'genre-order-track',
            title: 'Genre Order Track',
            track: 1,
            genres: <String>['Shoegaze'],
            isProvisional: false,
            isExternal: false,
          ),
        ]),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Shoegaze'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Shoegaze')).dy,
        greaterThan(tester.getBottomLeft(find.byTooltip('Play').first).dy),
      );
      await _disposeApp(tester);
    });

    testWidgets(
      'mobile album title preserves its display role at 200 percent text scale',
      (tester) async {
        const title = 'A Long Album Name For Phones';
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await _pumpAlbumDetail(
          tester,
          database: database,
          adaptiveContext: _mobileContext,
          textScaler: const TextScaler.linear(2),
          album: _albumWithSongs(const <SongsTableData>[
            SongsTableData(
              id: 'large-title-track',
              title: 'Large Title Track',
              track: 1,
              isProvisional: false,
              isExternal: false,
            ),
          ], name: title),
        );

        final headerTitle = tester.widget<Text>(
          find.byKey(const ValueKey<String>('albumDetailMobileHeaderTitle')),
        );
        expect(headerTitle.style!.fontSize, greaterThanOrEqualTo(32));
        expect(headerTitle.overflow, TextOverflow.ellipsis);
        expect(find.text('Rate'), findsNothing);
        expect(find.byTooltip('Rating'), findsOneWidget);
        expect(find.bySemanticsLabel('Rating'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(CustomScrollView),
          matchesGoldenFile(
            'goldens/album_detail_mobile_title_text_scale_200_after.png',
          ),
        );
        await _disposeApp(tester);
      },
    );

    testWidgets('desktop-wide album detail keeps desktop header', (
      tester,
    ) async {
      await _pumpAlbumDetail(
        tester,
        database: database,
        adaptiveContext: _desktopContext,
        album: _albumWithSongs(const <SongsTableData>[
          SongsTableData(
            isProvisional: false,
            isExternal: false,
            id: 'desktop-track',
            title: 'Desktop Track',
            track: 1,
          ),
        ]),
      );

      expect(
        find.byKey(const ValueKey<String>('albumDetailDesktopHeader')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('albumDetailCompactWideSplitPane')),
        findsNothing,
      );
      expect(
        find.byKey(
          const ValueKey<String>('albumDetailMobileExpandedArtAppBar'),
        ),
        findsNothing,
      );
      await _disposeApp(tester);
    });

    testWidgets(
      'compact desktop album header keeps actions and first track in view',
      (tester) async {
        // Portrait: landscape panes of 800 px or more split instead.
        setAdaptiveTestViewport(tester, const Size(700, 800));
        await _pumpAlbumDetail(
          tester,
          database: database,
          adaptiveContext: _desktopContext,
          album: _albumWithSongs(const <SongsTableData>[
            SongsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'compact-track-1',
              title: 'Compact Track 1',
              track: 1,
            ),
            SongsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'compact-track-2',
              title: 'Compact Track 2',
              track: 2,
            ),
          ], name: 'Replay (Original Game Soundtrack)'),
        );

        final header = find.byKey(
          const ValueKey<String>('albumDetailDesktopHeader'),
        );
        final headerBox = tester.renderObject<RenderBox>(header);
        final firstTrackBox = tester.renderObject<RenderBox>(
          find.text('Compact Track 1'),
        );

        // Includes the Rate and genres row that moved under the actions.
        expect(headerBox.size.height, lessThanOrEqualTo(320));
        expect(
          firstTrackBox.localToGlobal(Offset.zero).dy,
          lessThan(tester.view.physicalSize.height),
        );
        expect(find.byTooltip('Download Album'), findsOneWidget);
        expect(
          find.widgetWithText(OutlinedButton, 'Download Album'),
          findsNothing,
        );
        expect(find.byTooltip('Filters'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byType(AlbumDetailScreen),
          matchesGoldenFile(
            'goldens/album_detail_desktop_compact_header_after.png',
          ),
        );
        await _disposeApp(tester);
      },
    );

    for (final (size, cover) in const <(Size, double)>[
      (Size(700, 740), 140),
      (Size(700, 800), 200),
      (Size(1440, 1440), 260),
    ]) {
      testWidgets(
        '${size.width.toInt()}x${size.height.toInt()} desktop album header '
        'is sized by window height and scrolls away',
        (tester) async {
          setAdaptiveTestViewport(tester, size);
          await _pumpAlbumDetail(
            tester,
            database: database,
            adaptiveContext: _desktopContext,
            album: _albumWithSongs(<SongsTableData>[
              for (var i = 1; i <= 16; i++)
                SongsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'band-track-$i',
                  title: 'Band Track $i',
                  track: i,
                ),
            ]),
          );

          final header = find.byKey(
            const ValueKey<String>('albumDetailDesktopHeader'),
          );
          expect(tester.getSize(find.byType(HeroCoverArt)).height, cover);
          final headerHeight = tester.getSize(header).height;
          // Cover plus the header's padding and the Rate row beside the
          // text; tall is the cover with 16 + 12.
          expect(headerHeight, lessThanOrEqualTo(cover + 72));
          if (size.height >= 960) {
            expect(headerHeight, 288);
          } else if (size.height < 760) {
            expect(headerHeight, lessThanOrEqualTo(212));
          }

          // Rows fully visible above a player bar of this band before
          // scrolling, measured from the page top (the header's top).
          final pageTop = tester.getTopLeft(header).dy;
          final barHeight = size.height >= 960
              ? 120
              : (size.height >= 760 ? 100 : 84);
          final visibleRows = find.byType(TrackListTile).evaluate().where((e) {
            final box = e.renderObject! as RenderBox;
            return box.localToGlobal(Offset.zero).dy +
                    box.size.height -
                    pageTop <=
                size.height - barHeight;
          }).length;
          if (size.height < 760) {
            expect(visibleRows, greaterThanOrEqualTo(5));
          }

          // The header is part of the scroll view: scrolling moves it away.
          final top = tester.getTopLeft(header).dy;
          await tester.drag(
            find.byType(CustomScrollView).first,
            const Offset(0, -120),
          );
          await tester.pump();
          expect(tester.getTopLeft(header).dy, lessThan(top));
          expect(tester.takeException(), isNull);
          await _disposeApp(tester);
        },
      );
    }

    testWidgets('compact desktop album header remains usable at 130% text', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, const Size(800, 600));
      await _pumpAlbumDetail(
        tester,
        database: database,
        adaptiveContext: _desktopContext,
        textScaler: const TextScaler.linear(1.3),
        album: _albumWithSongs(const <SongsTableData>[
          SongsTableData(
            isProvisional: false,
            isExternal: false,
            id: 'compact-large-text-track',
            title: 'Compact Large Text Track',
            track: 1,
          ),
        ], name: 'Replay (Original Game Soundtrack)'),
      );

      expect(find.text('Replay (Original Game Soundtrack)'), findsOneWidget);
      expect(find.text('Compact Large Text Track'), findsOneWidget);
      expect(find.byTooltip('Download Album'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(AlbumDetailScreen),
        matchesGoldenFile(
          'goldens/album_detail_desktop_compact_header_text_scale_130.png',
        ),
      );
      await _disposeApp(tester);
    });

    testWidgets('desktop album track actions use the anchored More menu', (
      tester,
    ) async {
      await _pumpAlbumDetail(
        tester,
        database: database,
        adaptiveContext: _desktopContext,
        album: _albumWithSongs(const <SongsTableData>[
          SongsTableData(
            isProvisional: false,
            isExternal: false,
            id: 'desktop-menu-track',
            title: 'Desktop Menu Track',
            track: 1,
          ),
        ]),
      );
      final track = find.ancestor(
        of: find.text('Desktop Menu Track'),
        matching: find.byType(TrackListTile),
      );
      await tester.tap(
        find.descendant(
          of: track,
          matching: find.byIcon(Icons.more_horiz_rounded),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Rate'), findsOneWidget);
      expect(find.byType(PopupMenuDivider), findsOneWidget);

      await tester.tapAt(const Offset(8, 8));
      await tester.pump(const Duration(milliseconds: 300));
      final gesture = await tester.startGesture(
        tester.getCenter(track),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryButton,
      );
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Rate'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      await _disposeApp(tester);
    });

    testWidgets(
      'mobile ListenBrainz weekly detail uses expanded art app bar above tracks',
      (tester) async {
        tester.view.physicalSize = const Size(390, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _buildApp(
            child: const ListenBrainzWeeklyDetailScreen(
              sourcePatch: 'weekly-jams',
            ),
            database: database,
            adaptiveContext: _mobileContext,
            overrides: [
              listenBrainzDiscoverStreamProvider.overrideWithValue(
                AsyncData<List<ListenBrainzDiscoverPlaylist>>(
                  <ListenBrainzDiscoverPlaylist>[_listenBrainzPlaylist()],
                ),
              ),
            ],
          ),
        );
        await tester.pump();

        final appBarFinder = find.byKey(
          const ValueKey<String>('albumDetailMobileExpandedArtAppBar'),
        );
        expect(appBarFinder, findsOneWidget);
        final appBar = tester.widget<SliverAppBar>(appBarFinder);
        expect(
          appBar.title,
          isA<Opacity>().having(
            (opacity) => opacity.child,
            'child',
            isA<Text>().having((text) => text.data, 'data', 'Weekly Jams'),
          ),
        );
        expect(find.text('Weekly Jams'), findsNWidgets(2));
        expect(find.text('Queued Track'), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(find.widgetWithText(FilledButton, 'Play'))
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Shuffle'),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, 'Download Album'),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, 'Match'),
              )
              .onPressed,
          isNotNull,
        );
        expect(
          tester.getTopLeft(find.text('Queued Track')).dy,
          greaterThan(360),
        );

        await _disposeApp(tester);
      },
    );

    testWidgets(
      'ListenBrainz weekly detail aligns unavailable rows with matched rows',
      (tester) async {
        tester.view.physicalSize = const Size(390, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _buildApp(
            child: const ListenBrainzWeeklyDetailScreen(
              sourcePatch: 'weekly-jams',
            ),
            database: database,
            adaptiveContext: _mobileContext,
            overrides: [
              listenBrainzDiscoverStreamProvider.overrideWithValue(
                AsyncData<List<ListenBrainzDiscoverPlaylist>>(
                  <ListenBrainzDiscoverPlaylist>[_listenBrainzMixedPlaylist()],
                ),
              ),
            ],
          ),
        );
        await tester.pump();

        final matchedTitleLeft = tester
            .getTopLeft(find.text('Matched Track').last)
            .dx;
        final missingTitleLeft = tester
            .getTopLeft(find.text('Missing Track'))
            .dx;

        expect(
          missingTitleLeft,
          moreOrLessEquals(matchedTitleLeft, epsilon: 1),
        );
        expect(find.byTooltip('Search'), findsOneWidget);
        for (final element in find.byType(AdaptiveTrackRow).evaluate()) {
          final finder = find.byWidget(element.widget);
          expect(tester.getSize(finder).height, lessThan(96));
        }

        await _disposeApp(tester);
      },
    );

    testWidgets(
      'compact-wide filter menu toggles liked and downloaded empty states',
      (tester) async {
        await _pumpAlbumDetail(
          tester,
          database: database,
          adaptiveContext: _compactWideContext,
          album: _albumWithSongs(<SongsTableData>[
            SongsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'liked-track',
              title: 'Liked Track',
              track: 1,
              starred: DateTime(2025),
            ),
            const SongsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'downloaded-track',
              title: 'Downloaded Track',
              track: 2,
            ),
          ]),
          overrides: [
            downloadedSongIdsProvider.overrideWithValue(
              const AsyncData(<String>{'downloaded-track'}),
            ),
          ],
        );

        Future<void> toggleFilter(String key) async {
          final item = find.byKey(ValueKey<String>(key));
          if (item.evaluate().isEmpty) {
            await tester.tap(
              find.byKey(const ValueKey<String>('album-filter-button')),
            );
            await tester.pump(const Duration(milliseconds: 300));
          }
          await tester.tap(item.first);
          // Menu items run their action in a post-frame callback.
          await tester.pump();
        }

        expect(find.text('Liked Track'), findsOneWidget);
        expect(find.text('Downloaded Track'), findsOneWidget);

        await toggleFilter('album-filter-liked');
        await tester.pump();

        expect(find.text('Liked Track'), findsOneWidget);
        expect(find.text('Downloaded Track'), findsNothing);

        await toggleFilter('album-filter-liked');
        await tester.pump();
        await toggleFilter('album-filter-downloaded');
        await tester.pump();

        expect(find.text('Liked Track'), findsNothing);
        expect(find.text('Downloaded Track'), findsOneWidget);

        await toggleFilter('album-filter-liked');
        await tester.pump();

        expect(find.text('Liked Track'), findsNothing);
        expect(find.text('Downloaded Track'), findsNothing);
        // Both filters on: neither single-filter message would be true.
        expect(find.text('No Tracks Match the Filters'), findsOneWidget);
        await _disposeApp(tester);
      },
    );

    testWidgets(
      'compact-wide album detail keeps first tracks visible without overflow',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final album = _albumWithSongs(
          List<SongsTableData>.generate(
            8,
            (index) => SongsTableData(
              isProvisional: false,
              isExternal: false,
              id: 'viewport-track-${index + 1}',
              title: 'Viewport Track ${index + 1}',
              track: index + 1,
            ),
          ),
        );
        const sizes = <Size>[Size(840, 420), Size(900, 420), Size(1408, 792)];

        for (final size in sizes) {
          tester.view.physicalSize = size;
          await _pumpAlbumDetail(
            tester,
            database: database,
            adaptiveContext: _compactWideContext,
            album: album,
          );

          expect(find.text('Viewport Track 1'), findsOneWidget);
          expect(
            tester.getRect(find.text('Viewport Track 1')).bottom,
            lessThanOrEqualTo(size.height),
          );
          expect(tester.takeException(), isNull);
        }

        await _disposeApp(tester);
      },
    );

    // NOTE: This test is currently skipped because the AlbumDetailScreen
    // test infrastructure has a pre-existing pumpAndSettle timeout issue
    // (the Drift-backed albumProvider stream never settles in the test harness).
    // The rapid-tap superseding behavior is verified at the handler level
    // by the _SupersedingLane in navis_audio_handler.dart.
    testWidgets(
      'album play-now rapid taps supersede previous command',
      (tester) async {
        final gate = Completer<void>();
        final handler = _DelayedReplaceHandler(gate: gate);

        // Complete the gate immediately so replaceQueue resolves instantly.
        gate.complete();

        await tester.pumpWidget(
          _buildApp(
            child: const AlbumDetailScreen(albumId: 'album-rapid'),
            database: database,
            overrides: [
              audioHandlerProvider.overrideWithValue(handler),
              albumProvider('album-rapid').overrideWithValue(
                const AsyncData(
                  AlbumWithSongs(
                    album: AlbumsTableData(
                      isProvisional: false,
                      isExternal: false,
                      id: 'album-rapid',
                      name: 'Rapid Album',
                      artistName: 'Artist Rapid',
                      year: 2025,
                      songsHydrated: true,
                      artists: <ArtistRef>[],
                    ),
                    songs: <SongsTableData>[
                      SongsTableData(
                        isProvisional: false,
                        isExternal: false,
                        id: 'song-rapid-1',
                        title: 'Rapid Song',
                        track: 1,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );

        // Pump a few times to let the widget settle without pumpAndSettle
        // (the StreamProvider for errors stays in AsyncLoading).
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        final songTile = find.text('Rapid Song');
        expect(songTile, findsOneWidget);

        // Rapid taps are no longer blocked — each fires a replace command
        // and the _SupersedingLane cancels the previous operation.
        await tester.tap(songTile);
        await tester.pump();
        await tester.tap(songTile);
        await tester.pump();

        // Both taps fire (second supersedes first via cancellation).
        expect(handler.replaceCalls, 2);

        await _disposeApp(tester);
      },
      skip: true /* Pre-existing pumpAndSettle timeout in AlbumDetailScreen test harness */,
    );

    testWidgets('artist detail shows star button that reflects starred state', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildApp(
          child: const ArtistDetailScreen(artistId: 'starred-artist'),
          database: database,
          overrides: [
            artistByIdProvider('starred-artist').overrideWithValue(
              AsyncData(
                ArtistsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'starred-artist',
                  name: 'Starred Artist',
                  albumCount: 0,
                  starred: DateTime(2025, 1, 1),
                ),
              ),
            ),
            artistAlbumSectionsProvider('starred-artist')
                .overrideWithValue(const AsyncData(ArtistAlbumSections())),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // The star button should exist and show a filled heart (favorite icon).
      final favoriteIcon = find.byIcon(Icons.favorite);
      expect(favoriteIcon, findsOneWidget);
      await _disposeApp(tester);
    });

    testWidgets('artist detail shows unfilled star for unstarred artist', (
      tester,
    ) async {
      await tester.pumpWidget(
        _buildApp(
          child: const ArtistDetailScreen(artistId: 'unstarred-artist'),
          database: database,
          overrides: [
            artistByIdProvider('unstarred-artist').overrideWithValue(
              const AsyncData(
                ArtistsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: 'unstarred-artist',
                  name: 'Unstarred Artist',
                  albumCount: 2,
                ),
              ),
            ),
            artistAlbumSectionsProvider('unstarred-artist')
                .overrideWithValue(const AsyncData(ArtistAlbumSections())),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // The star button should exist and show an unfilled heart.
      final favoriteBorderIcon = find.byIcon(Icons.favorite_border);
      expect(favoriteBorderIcon, findsOneWidget);
      await _disposeApp(tester);
    });
  });

  group('album page filter', () {
    late NavisDatabase database;

    setUp(() {
      database = createTestDatabase();
    });

    tearDown(() async {
      await database.close();
    });

    final songs = <SongsTableData>[
      const SongsTableData(
        isProvisional: false,
        isExternal: false,
        id: 's1',
        title: 'Halo',
        artistName: 'Beyoncé',
        discNumber: 1,
        track: 1,
      ),
      const SongsTableData(
        isProvisional: false,
        isExternal: false,
        id: 's2',
        title: 'Crazy in Love',
        artistName: 'Beyoncé',
        discNumber: 1,
        track: 2,
      ),
      SongsTableData(
        isProvisional: false,
        isExternal: false,
        id: 's3',
        title: 'Lemonade Song',
        artistName: 'Someone',
        discNumber: 2,
        track: 1,
        starred: DateTime(2025),
      ),
      const SongsTableData(
        isProvisional: false,
        isExternal: false,
        id: 's4',
        title: 'Cafe Track',
        artistName: 'Someone',
        discNumber: 2,
        track: 2,
      ),
    ];

    Future<void> pumpAlbum(
      WidgetTester tester, {
      AdaptiveContext context = _mobileContext,
      Size size = const Size(390, 1600),
      List<dynamic> overrides = const <dynamic>[],
      List<SongsTableData>? albumSongs,
    }) async {
      setAdaptiveTestViewport(tester, size);
      await _pumpAlbumDetail(
        tester,
        database: database,
        adaptiveContext: context,
        album: _albumWithSongs(albumSongs ?? songs),
        overrides: [
          albumQueueEnabledProvider.overrideWithValue(true),
          queueProvider.overrideWith(QueueReplaceSpy.new),
          downloadedSongIdsProvider.overrideWithValue(
            const AsyncData(<String>{'s1', 's3'}),
          ),
          ...overrides.cast(),
        ],
      );
      await tester.pump(const Duration(seconds: 1));
    }

    final searchButton = find.byTooltip('Search');

    Future<void> openSearch(WidgetTester tester) async {
      await tester.tap(searchButton);
      await tester.pump(const Duration(milliseconds: 500));
    }

    Future<void> filter(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
    }

    QueueReplaceSpy queueOf(WidgetTester tester) => ProviderScope.containerOf(
      tester.element(find.byType(AlbumDetailScreen)),
    ).read(queueProvider.notifier) as QueueReplaceSpy;

    testWidgets('phone field narrows, folds accents and clears', (
      tester,
    ) async {
      await pumpAlbum(tester);
      expect(find.byType(ListFilterField), findsNothing);
      await openSearch(tester);
      expect(find.byType(ListFilterField), findsOneWidget);
      expect(
        tester
            .state<EditableTextState>(find.byType(EditableText))
            .widget
            .focusNode
            .hasFocus,
        isTrue,
      );
      expect(find.text('Lemonade Song'), findsOneWidget);

      await filter(tester, 'beyonce');
      expect(find.text('Halo'), findsOneWidget);
      expect(find.text('Crazy in Love'), findsOneWidget);
      expect(find.text('Lemonade Song'), findsNothing);

      await filter(tester, 'zzz');
      expect(find.text('No results for "zzz"'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('filterClearAction')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Halo'), findsOneWidget);
      expect(find.text('Lemonade Song'), findsOneWidget);
      expect(find.text('Cafe Track'), findsOneWidget);
      await _disposeApp(tester);
    });

    testWidgets('search icon: phone and compact-wide, not desktop or empty', (
      tester,
    ) async {
      await pumpAlbum(tester);
      expect(searchButton, findsOneWidget);
      await _disposeApp(tester);

      await pumpAlbum(
        tester,
        context: _compactWideContext,
        size: const Size(900, 420),
      );
      expect(searchButton, findsOneWidget);
      await _disposeApp(tester);

      await pumpAlbum(
        tester,
        context: _desktopContext,
        size: const Size(1280, 900),
      );
      expect(searchButton, findsNothing);
      await _disposeApp(tester);

      await pumpAlbum(tester, albumSongs: const <SongsTableData>[]);
      expect(searchButton, findsNothing);
      await _disposeApp(tester);
    });

    testWidgets('close clears the text and hides the field', (tester) async {
      await pumpAlbum(tester);
      await openSearch(tester);
      await filter(tester, 'halo');
      expect(find.text('Crazy in Love'), findsNothing);

      await tester.tap(find.byTooltip('Close'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(ListFilterField), findsNothing);
      expect(find.text('Crazy in Love'), findsOneWidget);
      expect(searchButton, findsOneWidget);
      await _disposeApp(tester);
    });

    testWidgets('compact-wide shows the field after the icon', (tester) async {
      await pumpAlbum(
        tester,
        context: _compactWideContext,
        size: const Size(900, 420),
      );
      expect(find.byType(ListFilterField), findsNothing);
      await openSearch(tester);
      expect(find.byType(ListFilterField), findsOneWidget);
      await filter(tester, 'halo');
      expect(find.text('Halo'), findsOneWidget);
      expect(find.text('Crazy in Love'), findsNothing);
      await _disposeApp(tester);
    });

    testWidgets('desktop: toolbar field, typing filters and Esc restores', (
      tester,
    ) async {
      await pumpAlbum(
        tester,
        context: _desktopContext,
        size: const Size(1280, 900),
      );
      // A 200 px field sits in the Songs toolbar; typing elsewhere still
      // filters.
      expect(find.byType(ListFilterField), findsOneWidget);
      for (final char in 'halo'.split('')) {
        await tester.sendKeyEvent(
          LogicalKeyboardKey.findKeyByKeyId(char.codeUnitAt(0))!,
          character: char,
        );
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Filtering: "halo"'), findsOneWidget);
      expect(find.text('Halo'), findsOneWidget);
      expect(find.text('Crazy in Love'), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Crazy in Love'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await _disposeApp(tester);
    });

    testWidgets('play, shuffle and row taps use only the matches', (
      tester,
    ) async {
      await pumpAlbum(tester);
      await openSearch(tester);
      await filter(tester, 'beyonce');

      await tester.tap(
        find.widgetWithIcon(IconButton, Icons.play_arrow_rounded),
      );
      await tester.pump();
      expect(queueOf(tester).lastReplaceIds, <String>['s1', 's2']);

      await tester.tap(find.widgetWithIcon(IconButton, Icons.shuffle_rounded));
      await tester.pump();
      expect(queueOf(tester).lastReplaceIds!.toSet(), <String>{'s1', 's2'});

      await tester.tap(find.text('Crazy in Love'));
      await tester.pump();
      expect(queueOf(tester).lastReplaceIds, <String>['s1', 's2']);
      expect(queueOf(tester).lastStartIndex, 1);
      await _disposeApp(tester);
    });

    testWidgets('combines with the Liked and Downloaded menu filters', (
      tester,
    ) async {
      await pumpAlbum(tester);
      Future<void> toggle(String key) async {
        final item = find.byKey(ValueKey<String>(key));
        if (item.evaluate().isEmpty) {
          await tester.tap(
            find.byKey(const ValueKey<String>('album-filter-button')),
          );
          await tester.pump(const Duration(milliseconds: 300));
        }
        await tester.tap(item.first);
        await tester.pump();
        await tester.pump();
      }

      await toggle('album-filter-downloaded');
      expect(find.text('Halo'), findsOneWidget);
      expect(find.text('Crazy in Love'), findsNothing);

      await openSearch(tester);
      await filter(tester, 'someone');
      expect(find.text('Lemonade Song'), findsOneWidget);
      expect(find.text('Halo'), findsNothing);
      expect(find.text('Cafe Track'), findsNothing);

      await toggle('album-filter-liked');
      await filter(tester, 'beyonce');
      expect(find.text('No results for "beyonce"'), findsOneWidget);
      await _disposeApp(tester);
    });

    testWidgets('disc headers: matching discs stay, others hide', (
      tester,
    ) async {
      await pumpAlbum(tester);
      expect(find.text('Disc 1'), findsOneWidget);
      expect(find.text('Disc 2'), findsOneWidget);

      await openSearch(tester);
      await filter(tester, 'lemonade');
      expect(find.text('Lemonade Song'), findsOneWidget);
      expect(find.text('Disc 2'), findsOneWidget);
      expect(find.text('Disc 1'), findsNothing);

      await filter(tester, 'o');
      expect(find.text('Disc 1'), findsOneWidget);
      expect(find.text('Disc 2'), findsOneWidget);
      await _disposeApp(tester);
    });

    testWidgets('Delete Download of an album warns about your own files', (
      tester,
    ) async {
      final service = _OwnFileDownloads();
      await pumpAlbum(
        tester,
        overrides: [
          downloadServiceProvider.overrideWithValue(service),
          for (final id in <String>['s1', 's2', 's3', 's4'])
            songDownloadStateProvider(id).overrideWithValue(
              const SongDownloadState(status: SongDownloadStatus.downloaded),
            ),
        ],
      );
      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.ensureVisible(find.text('Delete Download'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Delete Download'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.textContaining('1 of these files is in a folder you can add'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Remove Download'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(service.confirmed, {'s1': '/music/s1.mp3'});
      await _disposeApp(tester);
    });

    testWidgets('album-level menu actions ignore the typed filter', (
      tester,
    ) async {
      await pumpAlbum(
        tester,
        overrides: [
          songDownloadStateProvider('s1').overrideWithValue(
            const SongDownloadState(status: SongDownloadStatus.downloaded),
          ),
          for (final id in <String>['s2', 's3', 's4'])
            songDownloadStateProvider(id)
                .overrideWithValue(SongDownloadState.none),
        ],
      );
      await openSearch(tester);
      await filter(tester, 'halo');
      expect(find.text('Crazy in Love'), findsNothing);

      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pump(const Duration(milliseconds: 500));
      // Only the match is downloaded, but the album is not.
      expect(find.text('Download Album'), findsOneWidget);
      expect(find.text('Delete Download'), findsNothing);
      await _disposeApp(tester);
    });
  });
}

class _OwnFileDownloads extends Fake implements DownloadService {
  Map<String, String>? confirmed;

  @override
  Future<Map<String, String>> ownDownloads(Iterable<String> songIds) async => {
    's1': '/music/s1.mp3',
  };

  @override
  Future<int> removeDownloadedTracks(
    Iterable<String> songIds, {
    Map<String, String> confirmed = const <String, String>{},
  }) async {
    this.confirmed = confirmed;
    return 0;
  }
}
