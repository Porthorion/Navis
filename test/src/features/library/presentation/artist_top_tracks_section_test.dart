import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/song.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/features/library/domain/artist_top_track.dart';
import 'package:navis/src/features/library/presentation/artist_top_tracks_provider.dart';
import 'package:navis/src/features/library/presentation/artist_top_tracks_section.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/fake_url_launcher.dart';
import '../../../../helpers/test_theme.dart';
import '../../../../helpers/test_database.dart';

class _QueueSpyController extends QueueController {
  List<String>? lastReplaceIds;
  int? lastStartIndex;
  bool? lastAutoPlay;

  @override
  List<String> build() => const <String>[];

  @override
  Future<void> replaceWithSongs(
    List<Song> songs, {
    int startIndex = 0,
    bool autoPlay = true,
    bool expandMatchFlows = true,
    bool notifyMixSessionReset = true,
    List<String>? originalOrder,
  }) async {
    final ids = songs.map((song) => song.id).toList(growable: false);
    lastReplaceIds = List<String>.unmodifiable(ids);
    lastStartIndex = startIndex;
    lastAutoPlay = autoPlay;
    state = List<String>.unmodifiable(ids);
  }
}

Song _song(String id, String title) {
  return Song(id: id, title: title, artist: 'Test Artist', album: 'Top Tracks');
}

ResolvedArtistTopTrack _track({
  required int rank,
  required String id,
  required String title,
  ArtistTopTrackSource? source,
  int? listeners,
}) {
  return ResolvedArtistTopTrack(
    rank: rank,
    listeners: listeners,
    title: title,
    artist: 'Test Artist',
    resolvedSong: _song(id, title),
    source: source,
  );
}

Future<_QueueSpyController> _pumpTopTracksSection(
  WidgetTester tester, {
  required bool albumQueueEnabled,
  required List<ResolvedArtistTopTrack> tracks,
  PlaybackSnapshot? playbackSnapshot,
  bool phone = false,
  bool loading = false,
  SongDownloadState downloadState = SongDownloadState.none,
}) async {
  if (phone) {
    tester.view
      ..physicalSize = const Size(360, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        albumQueueEnabledProvider.overrideWithValue(albumQueueEnabled),
        appSettingsProvider.overrideWithValue(
          const AsyncData(AppSettingsModel.defaults()),
        ),
        artistTopTracksProvider.overrideWith(
          (ref, key) => loading
              ? const Stream<List<ResolvedArtistTopTrack>>.empty()
              : Stream.value(tracks),
        ),
        queueProvider.overrideWith(_QueueSpyController.new),
        songByIdProvider.overrideWith((ref, songId) => Stream.value(null)),
        songDownloadStateProvider.overrideWith((ref, songId) => downloadState),
        subsonicApiProvider.overrideWithValue(null),
        if (playbackSnapshot != null)
          playerStateProvider.overrideWithValue(playbackSnapshot),
      ],
      child: MaterialApp(
        theme: testTheme(),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AdaptiveContextScope(
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: !phone,
            viewportSize: phone ? const Size(360, 800) : const Size(800, 600),
            safePadding: EdgeInsets.zero,
          ),
          child: const Scaffold(
            body: ArtistTopTracksSection(
              artistId: 'artist-1',
              artistName: 'Test Artist',
            ),
          ),
        ),
      ),
    ),
  );
  await (loading ? tester.pump() : tester.pumpAndSettle());

  final context = tester.element(find.byType(ArtistTopTracksSection));
  return ProviderScope.containerOf(context).read(queueProvider.notifier)
      as _QueueSpyController;
}

void main() {
  group('source credit', () {
    final caption = find.byKey(
      const ValueKey<String>('artist-top-tracks-source'),
    );

    testWidgets('credit shares the title row, right aligned', (tester) async {
      await _pumpTopTracksSection(
        tester,
        albumQueueEnabled: false,
        phone: true,
        tracks: [
          _track(
            rank: 1,
            id: 'song-1',
            title: 'First Song',
            source: ArtistTopTrackSource.deezer,
          ),
        ],
      );
      final title = tester.getRect(find.text('Top Tracks'));
      final credit = tester.getRect(caption);
      expect(credit.center.dy, closeTo(title.center.dy, 8));
      expect(credit.left, greaterThanOrEqualTo(title.right));
      expect(credit.right, closeTo(360 - 16, 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('names Deezer without a link', (tester) async {
      final launcher = FakeUrlLauncher.install();
      await _pumpTopTracksSection(
        tester,
        albumQueueEnabled: false,
        tracks: [
          _track(
            rank: 1,
            id: 'song-1',
            title: 'First Song',
            source: ArtistTopTrackSource.deezer,
          ),
        ],
      );

      expect(find.text('From Deezer'), findsOneWidget);
      await tester.tap(caption);
      await tester.pumpAndSettle();
      expect(launcher.launched, isEmpty);
    });

    testWidgets('links Last.fm songs to the artist on Last.fm', (tester) async {
      final launcher = FakeUrlLauncher.install();
      await _pumpTopTracksSection(
        tester,
        albumQueueEnabled: false,
        tracks: [
          _track(
            rank: 1,
            id: 'song-1',
            title: 'First Song',
            source: ArtistTopTrackSource.deezer,
          ),
          _track(
            rank: 2,
            id: 'song-2',
            title: 'Second Song',
            source: ArtistTopTrackSource.lastFm,
          ),
        ],
      );

      expect(find.text('From Deezer and Last.fm'), findsOneWidget);
      await tester.tap(caption);
      await tester.pumpAndSettle();
      expect(launcher.launched, <String>[
        'https://www.last.fm/music/Test%20Artist',
      ]);
    });

    testWidgets('is absent when no source is known', (tester) async {
      await _pumpTopTracksSection(
        tester,
        albumQueueEnabled: false,
        tracks: [_track(rank: 1, id: 'song-1', title: 'First Song')],
      );

      expect(caption, findsNothing);
    });
  });

  testWidgets('a top track row names every library artist', (tester) async {
    await _pumpTopTracksSection(
      tester,
      albumQueueEnabled: false,
      phone: true,
      tracks: const [
        ResolvedArtistTopTrack(
          rank: 1,
          title: 'Shared Song',
          artist: 'Alpha',
          resolvedSong: Song(
            id: 'song-1',
            title: 'Shared Song',
            artist: 'Alpha',
            artists: <ArtistRef>[
              ArtistRef(id: 'a', name: 'Alpha'),
              ArtistRef(id: 'b', name: 'Beta'),
            ],
          ),
        ),
      ],
    );

    expect(find.textContaining('Alpha \u2022 Beta'), findsOneWidget);
  });

  testWidgets('phone rows with and without a listener count are equally tall', (
    tester,
  ) async {
    await _pumpTopTracksSection(
      tester,
      albumQueueEnabled: false,
      phone: true,
      tracks: [
        _track(rank: 1, id: 'song-1', title: 'First Song', listeners: 1200),
        _track(rank: 2, id: 'song-2', title: 'Second Song'),
        _track(
          rank: 3,
          id: 'song-3',
          title:
              'A very long song title that goes on and on and on and on and '
              'on and on and on and on and on and on and on and on and on',
        ),
      ],
    );
    final heights = [
      for (final title in ['First Song', 'Second Song'])
        tester
            .getSize(
              find.ancestor(
                of: find.text(title),
                matching: find.byType(AdaptiveTrackRow),
              ),
            )
            .height,
      tester.getSize(find.byType(AdaptiveTrackRow).last).height,
    ];
    expect(heights[1], heights[0]);
    expect(heights[2], heights[0]);
  });

  testWidgets('phone rows show the download glyph, not a button', (
    tester,
  ) async {
    await _pumpTopTracksSection(
      tester,
      albumQueueEnabled: false,
      phone: true,
      downloadState: const SongDownloadState(
        status: SongDownloadStatus.downloaded,
      ),
      tracks: [
        _track(rank: 1, id: 'song-1', title: 'First Song'),
        _track(rank: 2, id: 'song-2', title: 'Second Song'),
      ],
    );
    expect(find.byType(SongDownloadStatusGlyph), findsNWidgets(2));
    expect(find.byType(SongDownloadStatusIcon), findsNothing);
  });

  testWidgets('the phone skeleton is as tall as a row with a badge', (
    tester,
  ) async {
    await _pumpTopTracksSection(
      tester,
      albumQueueEnabled: false,
      phone: true,
      tracks: [
        _track(rank: 1, id: 'song-1', title: 'First Song', listeners: 1200),
      ],
    );
    final loaded = tester.getSize(find.byType(AdaptiveTrackRow)).height;
    await tester.pumpWidget(const SizedBox.shrink());
    await _pumpTopTracksSection(
      tester,
      albumQueueEnabled: false,
      phone: true,
      loading: true,
      tracks: const [],
    );
    final skeleton = find
        .ancestor(
          of: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_TopTracksShimmerRow',
          ),
          matching: find.byType(SizedBox),
        )
        .first;
    expect(tester.getSize(skeleton).height, loaded);
  });

  testWidgets('marks the paused current artist top track', (tester) async {
    await _pumpTopTracksSection(
      tester,
      albumQueueEnabled: false,
      tracks: [
        _track(rank: 1, id: 'song-1', title: 'First Song'),
        _track(rank: 2, id: 'song-2', title: 'Second Song'),
      ],
      playbackSnapshot: const PlaybackSnapshot(
        queueSongIds: <String>['song-2'],
        currentSongId: 'song-2',
        currentIndex: 0,
        playing: false,
        processingState: AudioProcessingState.ready,
        position: Duration.zero,
        duration: Duration(minutes: 3),
        bufferedPosition: Duration.zero,
        shuffleMode: AudioServiceShuffleMode.none,
        repeatMode: AudioServiceRepeatMode.none,
      ),
    );

    expect(find.byIcon(Icons.graphic_eq_rounded), findsOneWidget);
    expect(find.text('2'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.selected == true &&
            widget.properties.value == 'Now Playing',
      ),
      findsOneWidget,
    );
  });

  testWidgets('queues only tapped top track when Album Queue is disabled', (
    tester,
  ) async {
    final queueSpy = await _pumpTopTracksSection(
      tester,
      albumQueueEnabled: false,
      tracks: [
        _track(rank: 1, id: 'song-1', title: 'First Song'),
        _track(rank: 2, id: 'song-2', title: 'Second Song'),
        _track(rank: 3, id: 'song-3', title: 'Third Song'),
      ],
    );

    await tester.tap(find.text('Second Song'));
    await tester.pumpAndSettle();

    expect(queueSpy.lastReplaceIds, const <String>['song-2']);
    expect(queueSpy.lastStartIndex, 0);
    expect(queueSpy.lastAutoPlay, isTrue);
  });

  testWidgets('desktop top-track More opens the anchored song menu', (
    tester,
  ) async {
    final database = createTestDatabase();
    addTearDown(database.close);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 700);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    const localSong = SongsTableData(
      id: 'song-menu',
      title: 'Menu Song',
      artistName: 'Test Artist',
      isProvisional: false,
      isExternal: false,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: withTestDatabase(
          database,
          overrides: [
            albumQueueEnabledProvider.overrideWithValue(false),
            artistTopTracksProvider.overrideWith(
              (ref, key) => Stream.value([
                _track(rank: 1, id: 'song-menu', title: 'Menu Song'),
              ]),
            ),
            songByIdProvider.overrideWith(
              (ref, songId) => Stream.value(localSong),
            ),
            songDownloadStateProvider.overrideWith(
              (ref, songId) => SongDownloadState.none,
            ),
            subsonicApiProvider.overrideWithValue(null),
          ],
        ),
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AdaptiveContextScope(
            adaptiveContext: resolveAdaptiveContext(
              desktopRuntime: true,
              viewportSize: const Size(900, 700),
              safePadding: EdgeInsets.zero,
            ),
            child: const Scaffold(
              body: ArtistTopTracksSection(
                artistId: 'artist-1',
                artistName: 'Test Artist',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('More'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.more_horiz_rounded));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Play Now'), findsOneWidget);
    await tester.tapAt(const Offset(8, 8));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
  });

  // 700 is compact, 900 medium and 1400 wide track-row mode; a 1100 px
  // window with the sidebar leaves the compact content width.
  for (final width in <double>[700, 900, 1400]) {
    testWidgets(
      'desktop top tracks keep Artist and Time columns aligned across '
      'local and remote rows at $width px',
      (tester) async {
        final database = createTestDatabase();
        addTearDown(database.close);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 700);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        const localSong = SongsTableData(
          id: 'song-local',
          title: 'Local Song',
          artistName: 'Test Artist',
          isProvisional: false,
          isExternal: false,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: withTestDatabase(
              database,
              overrides: [
                albumQueueEnabledProvider.overrideWithValue(false),
                artistTopTracksProvider.overrideWith(
                  (ref, key) => Stream.value([
                    ResolvedArtistTopTrack(
                      rank: 1,
                      title: 'Remote Song',
                      artist: 'Test Artist',
                      resolvedSong: const Song(
                        id: 'ext-deezer-song-1',
                        title: 'Remote Song',
                        artist: 'Test Artist',
                        album: 'Top Tracks',
                        duration: 214,
                        isExternal: true,
                      ),
                    ),
                    ResolvedArtistTopTrack(
                      rank: 2,
                      title: 'Local Song',
                      artist: 'Test Artist',
                      resolvedSong: const Song(
                        id: 'song-local',
                        title: 'Local Song',
                        artist: 'Test Artist',
                        album: 'Top Tracks',
                        duration: 255,
                      ),
                    ),
                  ]),
                ),
                songByIdProvider.overrideWith(
                  (ref, songId) =>
                      Stream.value(songId == 'song-local' ? localSong : null),
                ),
                songDownloadStateProvider.overrideWith(
                  (ref, songId) => SongDownloadState.none,
                ),
                subsonicApiProvider.overrideWithValue(null),
              ],
            ),
            child: MaterialApp(
              theme: testTheme(),
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: AdaptiveContextScope(
                adaptiveContext: resolveAdaptiveContext(
                  desktopRuntime: true,
                  viewportSize: Size(width, 700),
                  safePadding: EdgeInsets.zero,
                ),
                child: const Scaffold(
                  body: ArtistTopTracksSection(
                    artistId: 'artist-1',
                    artistName: 'Test Artist',
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Compact rows fold the artist into the secondary line.
        if (width >= 720) {
          final artists = find.text('Test Artist');
          expect(artists, findsNWidgets(2));
          expect(
            tester.getTopLeft(artists.at(0)).dx,
            tester.getTopLeft(artists.at(1)).dx,
            reason: 'Artist column must start at the same x on every row',
          );
        }
        // Wide rows show a library row's heart; the remote one is dimmed.
        if (width >= 1400) {
          expect(
            find.byTooltip('Like unavailable for remote songs'),
            findsOneWidget,
          );
          expect(
            find.byKey(
              const ValueKey<String>(
                'artist-top-track-heart-ext-deezer-song-1',
              ),
            ),
            findsOneWidget,
          );
        }
        final remoteTime = find.text('3:34');
        final localTime = find.text('4:15');
        expect(remoteTime, findsOneWidget);
        expect(localTime, findsOneWidget);
        expect(
          tester.getTopRight(remoteTime).dx,
          tester.getTopRight(localTime).dx,
          reason: 'Time column must end at the same x on every row',
        );
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1));
      },
    );
  }

  testWidgets('queues all resolved top tracks when Album Queue is enabled', (
    tester,
  ) async {
    final queueSpy = await _pumpTopTracksSection(
      tester,
      albumQueueEnabled: true,
      tracks: [
        _track(rank: 1, id: 'song-1', title: 'First Song'),
        _track(rank: 2, id: 'song-2', title: 'Second Song'),
        _track(rank: 3, id: 'song-3', title: 'Third Song'),
      ],
    );

    await tester.tap(find.text('Second Song'));
    await tester.pumpAndSettle();

    expect(queueSpy.lastReplaceIds, const <String>[
      'song-1',
      'song-2',
      'song-3',
    ]);
    expect(queueSpy.lastStartIndex, 1);
    expect(queueSpy.lastAutoPlay, isTrue);
  });

  testWidgets(
    'queues only the tapped track when it is the only resolved track',
    (tester) async {
      final queueSpy = await _pumpTopTracksSection(
        tester,
        albumQueueEnabled: true,
        tracks: [_track(rank: 1, id: 'song-1', title: 'Only Song')],
      );

      await tester.tap(find.text('Only Song'));
      await tester.pumpAndSettle();

      expect(queueSpy.lastReplaceIds, const <String>['song-1']);
      expect(queueSpy.lastStartIndex, 0);
      expect(queueSpy.lastAutoPlay, isTrue);
    },
  );
}
