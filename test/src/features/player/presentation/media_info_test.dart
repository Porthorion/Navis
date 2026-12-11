import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:drift/drift.dart' show Value;
import 'package:navis/src/api/models/models.dart' show ArtistRef;
import 'package:navis/src/api/subsonic_api_client.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/api/subsonic_auth_interceptor.dart';
import 'package:navis/src/api/subsonic_error.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/auth/domain/server_config.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/features/auth/presentation/server_config_provider.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/providers/provider_retry.dart';
import 'package:navis/src/utils/connectivity.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/test_theme.dart';

const _snapshot = PlaybackSnapshot(
  queueSongIds: <String>['s1'],
  currentSongId: 's1',
  currentIndex: 0,
  playing: true,
  processingState: AudioProcessingState.ready,
  position: Duration.zero,
  duration: Duration(minutes: 3),
  bufferedPosition: Duration.zero,
  shuffleMode: AudioServiceShuffleMode.none,
  repeatMode: AudioServiceRepeatMode.none,
);

const _song = SongsTableData(
  id: 's1',
  title: 'Aurora',
  artistName: 'Some Artist',
  albumName: 'Some Album',
  suffix: 'flac',
  bitRate: 900,
  sampleRate: 44100,
  size: 30 * 1024 * 1024,
  duration: 180,
  playCount: 7,
  recordingMbid: 'mbid-recording',
  isProvisional: false,
  isExternal: false,
);

const _bareSong = SongsTableData(
  id: 's1',
  title: 'Bare',
  isProvisional: false,
  isExternal: false,
);

/// A catalogue copy (the Deezer row) that streams without being in the
/// library.
const _remoteSong = SongsTableData(
  id: 's1',
  title: 'Aurora',
  artistName: 'Some Artist',
  albumName: 'Some Album',
  suffix: 'mp3',
  bitRate: 128,
  sampleRate: 44100,
  size: 4 * 1024 * 1024,
  duration: 242,
  isProvisional: false,
  isExternal: true,
);

const _flacDetails = <String, dynamic>{
  'path': '/music/a/aurora.flac',
  'bitDepth': 24,
  'channelCount': 2,
  'bpm': 120,
  'comment': 'hello',
};

const _flacStream = MediaItem(
  id: 's1',
  title: 'Aurora',
  extras: <String, dynamic>{
    'resolvedFormat': 'flac',
    'resolvedBitRate': 900,
    'transcodingApplied': false,
  },
);

const _opusStream = MediaItem(
  id: 's1',
  title: 'Aurora',
  extras: <String, dynamic>{
    'transcodingApplied': true,
    'resolvedFormat': 'opus',
    'resolvedBitRate': 128,
  },
);

CastSessionState _castSession({
  CastCapabilities caps = const CastCapabilities(seek: true, speed: true),
}) => CastSessionState(
  status: CastStatus.casting,
  device: CastDevice(
    id: 'tv',
    name: 'Living Room',
    kind: CastDeviceKind.upnp,
    lastSeen: DateTime(2026),
  ),
  capabilities: caps,
  volume: 0.4,
  volumeStep: 5,
  streamMode: CastStreamMode.proxy,
  queueOnReceiver: false,
);

class _Adjusted extends PlaybackAdjustmentController {
  new(this.values);
  final PlaybackAdjustments values;
  @override
  Future<PlaybackAdjustmentState> build() async =>
      PlaybackAdjustmentState(values: values);
}

void main() {
  setUpAll(() async {
    // Real Inter metrics: the default test font is wider than the app's.
    final inter = FontLoader(navisFontFamily)
      ..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'));
    await inter.load();
  });

  Future<void> pump(
    WidgetTester tester, {
    SongsTableData song = _song,
    bool admin = false,
    Map<String, dynamic>? details,
    MediaItem? mediaItem,
    bool downloaded = false,
    bool desktop = true,
    bool anchored = false,
    Size size = const Size(800, 600),
    double textScale = 1,
    EdgeInsets padding = EdgeInsets.zero,
    bool songMissing = false,
    bool dark = true,
    PlaybackSnapshot snapshot = _snapshot,
    int? rating,
    bool castingEnabled = false,
    CastSessionState? castSession,
    PlaybackAdjustments adjustments = const PlaybackAdjustments(),
    VoidCallback? onOpenQueue,
    Future<Map<String, dynamic>?> Function()? detailsLoader,
    int? albumYear,
    String coverArtShape = 'rounded',
  }) async {
    setAdaptiveTestViewport(tester, size);
    final fake = FakeCastController();
    addTearDown(fake.dispose);
    if (castSession != null) fake.forceSession(castSession);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                coverArtShape: coverArtShape,
              ),
            ),
          ),
          playerStateProvider.overrideWithValue(snapshot),
          songByIdProvider.overrideWith(
            (ref, id) => Stream.value(songMissing ? null : song),
          ),
          songServerDetailsProvider.overrideWith(
            (ref, id) =>
                detailsLoader != null ? detailsLoader() : Future.value(details),
          ),
          serverUserIsAdminProvider.overrideWith((ref) async => admin),
          albumProvider.overrideWith(
            (ref, id) => Stream.value(
              albumYear == null
                  ? null
                  : AlbumWithSongs(
                      album: AlbumsTableData(
                        id: id,
                        name: 'Some Album',
                        year: albumYear,
                        artists: const <ArtistRef>[],
                        songsHydrated: true,
                        isProvisional: false,
                        isExternal: false,
                      ),
                      songs: const <SongsTableData>[],
                    ),
            ),
          ),
          songDownloadStateProvider.overrideWith(
            (ref, id) => SongDownloadState(
              status: downloaded
                  ? SongDownloadStatus.downloaded
                  : SongDownloadStatus.none,
            ),
          ),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream.value(mediaItem),
          ),
          songRatingProvider.overrideWith((ref, id) => Stream.value(rating)),
          playbackAdjustmentsProvider.overrideWith(
            () => _Adjusted(adjustments),
          ),
          castingEnabledProvider.overrideWithValue(castingEnabled),
          castControllerProvider.overrideWithValue(fake),
        ],
        child: MaterialApp(
          theme: dark
              ? buildDarkTheme(const Color(0xFF81C995))
              : buildLightTheme(const Color(0xFF81C995)),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              padding: padding,
              viewPadding: padding,
            ),
            child: AdaptiveContextScope(
              adaptiveContext: resolveAdaptiveContext(
                desktopRuntime: desktop,
                viewportSize: MediaQuery.sizeOf(context),
                safePadding: padding,
              ),
              child: child!,
            ),
          ),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showMediaInfo(
                context,
                anchorContext: anchored ? context : null,
                onOpenQueue: onOpenQueue,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  void expectNoOverflow(WidgetTester tester) =>
      expect(tester.takeException(), isNull);

  // The sheet body scrolls only when it does not fit.
  double maxScroll(WidgetTester tester) {
    final scrollable = find
        .descendant(
          of: find.byType(MediaInfoView),
          matching: find.byType(Scrollable),
        )
        .first;
    return tester.state<ScrollableState>(scrollable).position.maxScrollExtent;
  }

  // The hero and detail lines are rich text: match the joined plain text.
  Finder plain(String text) => find.byWidgetPredicate(
    (w) => w is RichText && w.text.toPlainText() == text,
  );

  const downloadedFlac96 = SongsTableData(
    id: 's1',
    title: 'Harbour Lights',
    artistName: 'Marisol Vey',
    albumName: 'Low Tide Signals',
    suffix: 'flac',
    bitRate: 2874,
    sampleRate: 96000,
    size: 30 * 1024 * 1024,
    duration: 180,
    playCount: 12,
    replayGainTrackGain: -6.83,
    replayGainAlbumGain: -6.2,
    isProvisional: false,
    isExternal: false,
  );

  group('layout', () {
    // The header art is standalone, so it follows Artwork Shape (8 px at
    // 56 px rounded), not a fixed radius.
    for (final (shape, radius) in <(String, BorderRadius)>[
      ('square', BorderRadius.zero),
      ('rounded', NavisRadius.smAll),
    ]) {
      testWidgets('the header art follows Artwork Shape $shape', (
        tester,
      ) async {
        await pump(tester, coverArtShape: shape);

        final art = find.byWidgetPredicate(
          (widget) => widget is CoverArtImage && widget.size == 56,
        );
        expect(tester.getSize(art), const Size(56, 56));
        final tile = tester.widget<Container>(
          find.descendant(of: art, matching: find.byType(Container)).first,
        );
        expect((tile.decoration! as BoxDecoration).borderRadius, radius);
      });
    }

    testWidgets('downloaded FLAC 24/96: section, hero, detail, grid', (
      tester,
    ) async {
      await pump(
        tester,
        song: downloadedFlac96,
        downloaded: true,
        details: _flacDetails,
      );
      expect(find.text('Harbour Lights'), findsOneWidget);
      expect(find.text('Marisol Vey · Low Tide Signals'), findsOneWidget);
      expect(find.text('NOW PLAYING'), findsOneWidget);
      expect(find.text('DOWNLOADED FILE'), findsOneWidget);
      expect(plain('FLAC · 24-bit · 96 kHz'), findsOneWidget);
      expect(plain('2.8 Mb/s · Plays from this device'), findsOneWidget);
      expect(find.text('Size'), findsOneWidget);
      expect(find.text('30.0 MB'), findsOneWidget);
      expect(find.text('Play count'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
      expect(find.text('ReplayGain'), findsOneWidget);
      expect(find.text('Track -6.8 dB'), findsOneWidget);
      expect(find.text('Album -6.2 dB'), findsOneWidget);
      // Behind the collapsed More Details expander.
      for (final gone in <String>[
        'Channels',
        'Duration',
        'MusicBrainz recording ID',
        'BPM',
        'Comment',
        'Original',
        'File path on server',
      ]) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
      expectNoOverflow(tester);
    });

    testWidgets('lossy MP3 never shows a bit depth; no rate drops the part', (
      tester,
    ) async {
      await pump(
        tester,
        song: _song.copyWith(
          suffix: const Value('mp3'),
          bitRate: const Value(128),
          sampleRate: const Value(null),
        ),
        details: const <String, dynamic>{'bitDepth': 24},
      );
      expect(plain('MP3'), findsOneWidget);
      expect(find.textContaining('-bit'), findsNothing);
    });

    testWidgets('server stream: server file and note', (tester) async {
      await pump(tester, mediaItem: _flacStream, details: _flacDetails);
      expect(find.text('SERVER FILE'), findsOneWidget);
      expect(find.text('DOWNLOADED FILE'), findsNothing);
      expect(plain('FLAC · 24-bit · 44.1 kHz'), findsOneWidget);
      expect(plain('900 Kb/s · Streamed from your server'), findsOneWidget);
    });

    testWidgets('transcoded: the stream line carries the transcoded note', (
      tester,
    ) async {
      await pump(tester, mediaItem: _opusStream, details: _flacDetails);
      expect(find.text('SERVER FILE'), findsOneWidget);
      // The file facts stay the original's.
      expect(plain('FLAC · 24-bit · 44.1 kHz'), findsOneWidget);
      expect(
        plain('OPUS · 128 Kb/s · Converted by the server while streaming'),
        findsOneWidget,
      );
      expect(find.text('Original'), findsNothing);
    });

    testWidgets('a download stored at another quality shows the copy', (
      tester,
    ) async {
      await pump(
        tester,
        downloaded: true,
        details: _flacDetails,
        mediaItem: const MediaItem(
          id: 's1',
          title: 'Aurora',
          extras: <String, dynamic>{
            'resolvedFormat': 'mp3',
            'resolvedBitRate': 128,
            'transcodingApplied': false,
          },
        ),
      );
      expect(find.text('SERVER FILE'), findsOneWidget);
      expect(find.text('DOWNLOADED FILE'), findsNothing);
      expect(plain('FLAC · 24-bit · 44.1 kHz'), findsOneWidget);
      expect(plain('MP3 · 128 Kb/s · Plays from this device'), findsOneWidget);
    });

    testWidgets('remote track: remote title, never server details', (
      tester,
    ) async {
      await pump(tester, song: _remoteSong, admin: true, details: _flacDetails);
      expect(find.text('REMOTE FILE'), findsOneWidget);
      expect(plain('MP3 · 44.1 kHz'), findsOneWidget);
      expect(plain('128 Kb/s · Not in your library, streamed'), findsOneWidget);
      for (final contradiction in <String>['24-bit', 'FLAC', 'Channels']) {
        expect(find.textContaining(contradiction), findsNothing);
      }
      expectNoOverflow(tester);
    });

    testWidgets('a stale media item is ignored', (tester) async {
      await pump(
        tester,
        details: _flacDetails,
        mediaItem: const MediaItem(
          id: 'other',
          title: 'Other',
          extras: <String, dynamic>{
            'transcodingApplied': true,
            'resolvedFormat': 'opus',
            'resolvedBitRate': 96,
          },
        ),
      );
      expect(plain('900 Kb/s · Streamed from your server'), findsOneWidget);
      expect(find.textContaining('OPUS'), findsNothing);
    });

    group('ReplayGain', () {
      testWidgets('both values', (tester) async {
        await pump(tester, song: downloadedFlac96);
        expect(find.text('Track -6.8 dB'), findsOneWidget);
        expect(find.text('Album -6.2 dB'), findsOneWidget);
      });

      testWidgets('track only', (tester) async {
        await pump(
          tester,
          song: downloadedFlac96.copyWith(
            replayGainAlbumGain: const Value(null),
          ),
        );
        expect(find.text('ReplayGain'), findsOneWidget);
        expect(find.text('Track -6.8 dB'), findsOneWidget);
        expect(find.textContaining('Album'), findsNothing);
      });

      testWidgets('positive gain carries a plus', (tester) async {
        await pump(
          tester,
          song: downloadedFlac96.copyWith(
            replayGainTrackGain: const Value(2.04),
            replayGainAlbumGain: const Value(null),
          ),
        );
        expect(find.text('Track +2.0 dB'), findsOneWidget);
      });

      testWidgets('none: no label', (tester) async {
        await pump(
          tester,
          song: downloadedFlac96.copyWith(
            replayGainTrackGain: const Value(null),
            replayGainAlbumGain: const Value(null),
          ),
        );
        expect(find.text('ReplayGain'), findsNothing);
        expect(find.text('Size'), findsOneWidget);
      });

      testWidgets('equal values still show both', (tester) async {
        await pump(
          tester,
          song: downloadedFlac96.copyWith(
            replayGainTrackGain: const Value(-6.8),
            replayGainAlbumGain: const Value(-6.8),
          ),
        );
        expect(find.text('Track -6.8 dB'), findsOneWidget);
        expect(find.text('Album -6.8 dB'), findsOneWidget);
      });
    });

    testWidgets('hides empty fields, the grid and its divider', (tester) async {
      await pump(tester, song: _bareSong);
      expect(find.text('Bare'), findsOneWidget);
      expect(find.text('NOW PLAYING'), findsOneWidget);
      for (final hidden in <String>['Size', 'Play count', 'ReplayGain']) {
        expect(find.text(hidden), findsNothing, reason: hidden);
      }
      expect(find.byType(Divider), findsNothing);
      expectNoOverflow(tester);
    });

    testWidgets('says when server details are loading', (tester) async {
      final never = Completer<Map<String, dynamic>?>();
      await pump(tester, detailsLoader: () => never.future);
      expect(find.text('Loading server details…'), findsOneWidget);
      expect(find.text('Server details unavailable'), findsNothing);
    });

    testWidgets('says when server details are unavailable', (tester) async {
      await pump(
        tester,
        detailsLoader: () async => throw const SubsonicConnectionException('x'),
      );
      expect(find.text('Server details unavailable'), findsOneWidget);
      expect(find.text('Loading server details…'), findsNothing);
    });

    testWidgets('remote tracks never mention server details', (tester) async {
      await pump(
        tester,
        song: _remoteSong,
        detailsLoader: () async => throw const SubsonicConnectionException('x'),
      );
      expect(find.text('Server details unavailable'), findsNothing);
    });

    testWidgets('a missing song row shows a message instead of a body', (
      tester,
    ) async {
      await pump(tester, songMissing: true);
      expect(find.text('Track Info'), findsOneWidget);
      expect(find.text('No track information'), findsOneWidget);
    });
  });

  group('Playing on row', () {
    testWidgets('casting: names the device, tap opens the picker', (
      tester,
    ) async {
      await pump(
        tester,
        song: downloadedFlac96,
        desktop: false,
        size: const Size(390, 844),
        castingEnabled: true,
        castSession: _castSession(),
      );
      expect(find.text('Playing on Living Room'), findsOneWidget);
      expect(find.byIcon(Icons.cast_connected), findsOneWidget);
      await tester.tap(find.text('Playing on Living Room'));
      // Discovery spins while the picker is open: never settles.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Cast to Device'), findsWidgets);
      expect(find.byKey(const ValueKey('castDevicePicker')), findsOneWidget);
      // The sheet stays open under the picker.
      expect(find.byKey(const ValueKey('mediaInfoSheet')), findsOneWidget);
      expectNoOverflow(tester);
    });

    testWidgets('enabled but idle: Cast to Device', (tester) async {
      await pump(tester, castingEnabled: true, desktop: false);
      expect(find.text('Cast to Device'), findsOneWidget);
      expect(find.byIcon(Icons.cast), findsOneWidget);
      expect(find.textContaining('Playing on'), findsNothing);
    });

    testWidgets('disabled: no row', (tester) async {
      await pump(tester, desktop: false, castSession: _castSession());
      expect(find.text('Cast to Device'), findsNothing);
      expect(find.textContaining('Playing on'), findsNothing);
    });

    testWidgets('is a button', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, castingEnabled: true, desktop: false);
      expect(
        tester.getSemantics(find.text('Cast to Device')),
        isSemantics(label: 'Cast to Device', isButton: true),
      );
      handle.dispose();
    });
  });

  group('chips', () {
    final queue = _snapshot.copyWith(
      queueSongIds: <String>[for (var i = 0; i < 18; i++) 's$i'],
      currentIndex: 3,
    );

    testWidgets('queue chip: "4 of 18", tap closes and opens the queue', (
      tester,
    ) async {
      var opened = 0;
      await pump(
        tester,
        desktop: false,
        snapshot: queue,
        onOpenQueue: () => opened++,
      );
      expect(find.text('4 of 18'), findsOneWidget);
      await tester.tap(find.text('4 of 18'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mediaInfoSheet')), findsNothing);
      expect(opened, 1);
      expectNoOverflow(tester);
    });

    testWidgets('queue chip: the caller closure survives the popped sheet', (
      tester,
    ) async {
      // A caller opener reading its own live ref, as the real screens do.
      setAdaptiveTestViewport(tester, const Size(390, 844));
      var opened = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appSettingsProvider.overrideWithValue(
              const AsyncData(AppSettingsModel.defaults()),
            ),
            playerStateProvider.overrideWithValue(queue),
            songByIdProvider.overrideWith((ref, id) => Stream.value(_song)),
            songServerDetailsProvider.overrideWith((ref, id) async => null),
            serverUserIsAdminProvider.overrideWith((ref) async => false),
            songDownloadStateProvider.overrideWith(
              (ref, id) => SongDownloadState.none,
            ),
            currentMediaItemProvider.overrideWith((ref) => Stream.value(null)),
            songRatingProvider.overrideWith((ref, id) => Stream.value(null)),
            playbackAdjustmentsProvider.overrideWith(
              () => _Adjusted(const PlaybackAdjustments()),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showMediaInfo(
                  context,
                  onOpenQueue: () {
                    ref.read(playerStateProvider);
                    opened++;
                  },
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('4 of 18'));
      await tester.pumpAndSettle();
      expect(opened, 1);
      expectNoOverflow(tester);
    });

    testWidgets('queue chip without an opener is not tappable', (tester) async {
      await pump(tester, desktop: false, snapshot: queue);
      expect(find.text('4 of 18'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsNothing);
      await tester.tap(find.text('4 of 18'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mediaInfoSheet')), findsOneWidget);
    });

    testWidgets('empty queue: no queue chip', (tester) async {
      await pump(
        tester,
        desktop: false,
        snapshot: const PlaybackSnapshot.idle().copyWith(currentSongId: 's1'),
        onOpenQueue: () {},
      );
      expect(find.byIcon(Icons.queue_music), findsNothing);
    });

    testWidgets('radio: no queue chip', (tester) async {
      await pump(
        tester,
        desktop: false,
        snapshot: queue.copyWith(
          radioStation: const RadioStationMetadata(
            stationId: 'r',
            stationName: 'R',
            streamUrl: 'https://radio.example/stream',
          ),
        ),
        onOpenQueue: () {},
      );
      expect(find.byIcon(Icons.queue_music), findsNothing);
    });

    testWidgets('speed chip: speed only, semantics carry pitch when local', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(
        tester,
        desktop: false,
        adjustments: const PlaybackAdjustments(speed: 1.25, pitchSemitones: 2),
      );
      expect(find.text('1.25×'), findsOneWidget);
      expect(find.textContaining('semitones'), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp(r'Speed & Pitch: 1\.25× · .*semitones')),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('speed chip: hidden when the receiver cannot change speed', (
      tester,
    ) async {
      await pump(
        tester,
        desktop: false,
        castingEnabled: true,
        castSession: _castSession(caps: const CastCapabilities.none()),
      );
      expect(find.byIcon(Icons.speed), findsNothing);
    });

    testWidgets('speed chip: casting drops pitch from the semantics', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(
        tester,
        desktop: false,
        castingEnabled: true,
        castSession: _castSession(),
        adjustments: const PlaybackAdjustments(speed: 1.25, pitchSemitones: 2),
      );
      expect(find.bySemanticsLabel('Speed & Pitch: 1.25×'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('rating 4: four filled stars, semantics Rating: 4/5', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(tester, desktop: false, rating: 4);
      expect(find.byIcon(Icons.star), findsNWidgets(4));
      expect(find.byIcon(Icons.star_border), findsOneWidget);
      expect(find.bySemanticsLabel('Rating: 4/5'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('rating falls back to the song row', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(
        tester,
        desktop: false,
        song: _song.copyWith(userRating: const Value(2)),
      );
      expect(find.byIcon(Icons.star), findsNWidgets(2));
      expect(find.bySemanticsLabel('Rating: 2/5'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('unrated: five dim outlined stars, No Rating', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, desktop: false);
      expect(find.byIcon(Icons.star), findsNothing);
      expect(find.byIcon(Icons.star_border), findsNWidgets(5));
      expect(find.bySemanticsLabel('Rating: No Rating'), findsOneWidget);
      handle.dispose();
    });
  });

  group('More Details', () {
    final richSong = downloadedFlac96.copyWith(
      albumId: const Value('al1'),
      genres: const Value(<String>['Jazz', 'Funk']),
      track: const Value(9),
      discNumber: const Value(3),
      recordingMbid: const Value('mbid-recording'),
      albumMbid: const Value('mbid-release'),
      artistMbid: const Value('mbid-artist'),
    );
    final header = find.text('More Details');

    Future<void> open(WidgetTester tester, {bool admin = false}) => pump(
      tester,
      song: richSong,
      admin: admin,
      details: _flacDetails,
      albumYear: 1999,
    );

    Future<void> expand(WidgetTester tester) async {
      await tester.ensureVisible(header);
      await tester.tap(header);
      await tester.pumpAndSettle();
    }

    testWidgets('is collapsed by default; fields appear on tap', (
      tester,
    ) async {
      await open(tester);
      expect(header, findsOneWidget);
      for (final hidden in <String>['Genres', 'Comment', 'BPM', 'Year']) {
        expect(find.text(hidden), findsNothing, reason: hidden);
      }
      await expand(tester);
      expect(find.text('Genres'), findsOneWidget);
      await expand(tester);
      expect(find.text('Genres'), findsNothing);
      expectNoOverflow(tester);
    });

    testWidgets('a reopened sheet is collapsed again', (tester) async {
      await open(tester);
      await expand(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(header, findsOneWidget);
      expect(find.text('Genres'), findsNothing);
    });

    testWidgets('expanded: year, track, disc, genres, BPM, comment, MBIDs', (
      tester,
    ) async {
      await open(tester);
      await expand(tester);
      for (final shown in <String>[
        'Year',
        '1999',
        'Track number',
        '9',
        'Disc',
        '3',
        'Channels',
        '2',
        'Duration',
        'Genres',
        'Jazz, Funk',
        'BPM',
        '120',
        'Comment',
        'hello',
        'MusicBrainz recording ID',
        'mbid-recording',
        'MusicBrainz release ID',
        'mbid-release',
        'MusicBrainz artist ID',
        'mbid-artist',
      ]) {
        expect(find.text(shown), findsOneWidget, reason: shown);
      }
      expect(find.text('File path on server'), findsNothing);
      expectNoOverflow(tester);
    });

    testWidgets('the server path is for admins only', (tester) async {
      await open(tester, admin: true);
      await expand(tester);
      expect(find.text('File path on server'), findsOneWidget);
      expect(find.text('/music/a/aurora.flac'), findsOneWidget);
    });

    testWidgets('Original is shown for a transcoded stream', (tester) async {
      await pump(tester, mediaItem: _opusStream, details: _flacDetails);
      await expand(tester);
      expect(find.text('Original'), findsOneWidget);
      expect(find.textContaining('FLAC • 24-bit'), findsOneWidget);
    });

    testWidgets('no Original line for a plain stream', (tester) async {
      await pump(tester, mediaItem: _flacStream, details: _flacDetails);
      await expand(tester);
      expect(find.text('Channels'), findsOneWidget);
      expect(find.text('Original'), findsNothing);
    });

    testWidgets('remote tracks never show server fields', (tester) async {
      await pump(tester, song: _remoteSong, details: _flacDetails);
      await expand(tester);
      expect(find.text('Duration'), findsOneWidget);
      for (final gone in <String>['BPM', 'Comment', 'Channels']) {
        expect(find.text(gone), findsNothing, reason: gone);
      }
    });

    testWidgets('hidden when there are no extra fields', (tester) async {
      await pump(tester, song: _bareSong);
      expect(header, findsNothing);
    });

    testWidgets('text 2.0 expanded at 320 has no overflow', (tester) async {
      await pump(
        tester,
        song: richSong,
        admin: true,
        details: _flacDetails,
        albumYear: 1999,
        desktop: false,
        size: const Size(320, 640),
        padding: const EdgeInsets.only(top: 24, bottom: 48),
        textScale: 2,
      );
      await expand(tester);
      await tester.ensureVisible(find.text('/music/a/aurora.flac'));
      expectNoOverflow(tester);
      expect(maxScroll(tester), greaterThan(0));
    });

    testWidgets('semantics: expanded state and "label: value"', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      await tester.ensureVisible(header);
      for (final expanded in <bool>[false, true]) {
        expect(
          tester.getSemantics(header),
          isSemantics(
            label: 'More Details',
            isButton: true,
            hasExpandedState: true,
            isExpanded: expanded,
            hasTapAction: true,
            hasFocusAction: true,
            isFocusable: true,
          ),
        );
        if (!expanded) await tester.tap(header);
        await tester.pumpAndSettle();
      }
      expect(find.bySemanticsLabel('Genres: Jazz, Funk'), findsOneWidget);
      expect(find.bySemanticsLabel('BPM: 120'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('keyboard: Tab reaches it, Enter and Space toggle', (
      tester,
    ) async {
      await open(tester);
      bool onHeader() =>
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<InkWell>()
              ?.key ==
          const ValueKey<String>('mediaInfoMoreDetails');
      for (var i = 0; i < 12 && !onHeader(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(onHeader(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Genres'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('Genres'), findsNothing);
    });
  });

  group('review fixes', () {
    testWidgets('gains that round to zero show 0.0 dB without a sign', (
      tester,
    ) async {
      await pump(
        tester,
        song: downloadedFlac96.copyWith(
          replayGainTrackGain: const Value(-0.04),
          replayGainAlbumGain: const Value(0.04),
        ),
      );
      expect(find.text('Track 0.0 dB'), findsOneWidget);
      expect(find.text('Album 0.0 dB'), findsOneWidget);
    });

    testWidgets('the stream sample rate wins over the library row', (
      tester,
    ) async {
      await pump(
        tester,
        mediaItem: const MediaItem(
          id: 's1',
          title: 'Aurora',
          extras: <String, dynamic>{'sampleRate': 48000},
        ),
      );
      expect(plain('FLAC · 48 kHz'), findsOneWidget);
    });
  });

  group('fit', () {
    testWidgets('320x640 at 1.0 text with real insets does not scroll', (
      tester,
    ) async {
      await pump(
        tester,
        song: downloadedFlac96,
        desktop: false,
        size: const Size(320, 640),
        padding: const EdgeInsets.only(top: 24, bottom: 48),
        castingEnabled: true,
        castSession: _castSession(),
        snapshot: _snapshot.copyWith(
          queueSongIds: <String>[for (var i = 0; i < 18; i++) 's$i'],
          currentIndex: 3,
        ),
        rating: 4,
        mediaItem: _opusStream,
        details: _flacDetails,
        onOpenQueue: () {},
      );
      expectNoOverflow(tester);
      expect(find.text('Playing on Living Room'), findsOneWidget);
      expect(find.text('4 of 18'), findsOneWidget);
      expect(maxScroll(tester), 0);
    });

    // A two-line title is the worst case for the header; the stream detail
    // line is longest when transcoded.
    for (final (name, downloaded, transcoded) in <(String, bool, bool)>[
      ('plain', true, false),
      ('transcoded download', true, true),
      ('transcoded stream', false, true),
    ]) {
      testWidgets('320x640 at 1.0 text, two-line title, $name: does not '
          'scroll', (tester) async {
        await pump(
          tester,
          song: downloadedFlac96.copyWith(
            title: 'Harbour Lights Of The Low Tide Bay',
          ),
          downloaded: downloaded,
          desktop: false,
          size: const Size(320, 640),
          padding: const EdgeInsets.only(top: 24, bottom: 48),
          castingEnabled: true,
          castSession: _castSession(),
          snapshot: _snapshot.copyWith(
            queueSongIds: <String>[for (var i = 0; i < 18; i++) 's$i'],
            currentIndex: 3,
          ),
          rating: 4,
          mediaItem: transcoded ? _opusStream : null,
          details: _flacDetails,
          onOpenQueue: () {},
        );
        expectNoOverflow(tester);
        expect(maxScroll(tester), 0);
      });
    }

    for (final dark in <bool>[true, false]) {
      testWidgets('320x640 at 2.0 text never overflows (dark: $dark)', (
        tester,
      ) async {
        await pump(
          tester,
          song: downloadedFlac96,
          desktop: false,
          size: const Size(320, 640),
          padding: const EdgeInsets.only(top: 24, bottom: 48),
          textScale: 2,
          dark: dark,
          castingEnabled: true,
          castSession: _castSession(),
          snapshot: _snapshot.copyWith(
            queueSongIds: <String>[for (var i = 0; i < 18; i++) 's$i'],
            currentIndex: 3,
          ),
          rating: 4,
          mediaItem: _opusStream,
          details: _flacDetails,
          onOpenQueue: () {},
        );
        expectNoOverflow(tester);
        expect(maxScroll(tester), greaterThan(0));
      });
    }
  });

  group('hosts', () {
    testWidgets('phone: the bottom sheet, no close button', (tester) async {
      await pump(tester, desktop: false, size: const Size(390, 844));
      expect(find.byKey(const ValueKey('mediaInfoSheet')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktopMediaInfoDialog')),
        findsNothing,
      );
      expect(find.byType(Dialog), findsNothing);
      expect(find.byKey(const ValueKey('mediaInfoClose')), findsNothing);
      expect(
        tester.getSize(find.byType(BottomSheet)).height,
        lessThanOrEqualTo(844 * 0.88 + 0.01),
      );
    });

    testWidgets('phone with an anchor still opens the sheet', (tester) async {
      await pump(
        tester,
        desktop: false,
        anchored: true,
        size: const Size(390, 844),
      );
      expect(find.byKey(const ValueKey('mediaInfoSheet')), findsOneWidget);
    });

    testWidgets('desktop with an anchor: popover body, no Dialog, Escape', (
      tester,
    ) async {
      await pump(tester, anchored: true);
      expect(
        find.byKey(const ValueKey('desktopMediaInfoDialog')),
        findsOneWidget,
      );
      expect(find.byType(Dialog), findsNothing);
      expect(find.byKey(const ValueKey('mediaInfoSheet')), findsNothing);
      expect(find.byKey(const ValueKey('mediaInfoClose')), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('desktopMediaInfoDialog')),
        findsNothing,
      );
    });

    testWidgets('tablet touch with an anchor: popover', (tester) async {
      await pump(
        tester,
        desktop: false,
        anchored: true,
        size: const Size(1000, 800),
      );
      expect(
        find.byKey(const ValueKey('desktopMediaInfoDialog')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('mediaInfoSheet')), findsNothing);
    });

    testWidgets('desktop without an anchor: a Dialog, Escape and close', (
      tester,
    ) async {
      await pump(tester);
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        find.byKey(const ValueKey('desktopMediaInfoDialog')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mediaInfoClose')));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('desktop popover: Playing on opens the picker cleanly', (
      tester,
    ) async {
      await pump(
        tester,
        anchored: true,
        castingEnabled: true,
        castSession: _castSession(),
      );
      await tester.tap(find.text('Playing on Living Room'));
      // Discovery spins while the picker is open: never settles.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('castDevicePicker')), findsOneWidget);
      expectNoOverflow(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('castDevicePicker')), findsNothing);
      expect(
        find.byKey(const ValueKey('desktopMediaInfoDialog')),
        findsNothing,
      );
      expectNoOverflow(tester);
    });
  });

  group('semantics', () {
    testWidgets('route label, headers and chip labels', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(
        tester,
        song: downloadedFlac96,
        downloaded: true,
        desktop: false,
        snapshot: _snapshot.copyWith(
          queueSongIds: <String>[for (var i = 0; i < 18; i++) 's$i'],
          currentIndex: 3,
        ),
        onOpenQueue: () {},
        rating: 4,
      );
      expect(find.bySemanticsLabel('Track Info'), findsWidgets);
      for (final header in <String>['NOW PLAYING', 'DOWNLOADED FILE']) {
        expect(
          tester.getSemantics(find.text(header)),
          isSemantics(label: header, isHeader: true),
          reason: header,
        );
      }
      expect(find.bySemanticsLabel('Queue: 4 of 18'), findsOneWidget);
      expect(find.bySemanticsLabel('Rating: 4/5'), findsOneWidget);
      expect(find.bySemanticsLabel('Size: 30.0 MB'), findsOneWidget);
      expect(find.bySemanticsLabel('Play count: 12'), findsOneWidget);
      handle.dispose();
    });
  });

  group('media info prefetch', () {
    testWidgets('prefetches on song start, so the dialog opens instantly', (
      tester,
    ) async {
      final rig = _Rig();
      await rig.pumpApp(tester);
      expect(rig.calls, <String>['alice:s1']);

      await tester.tap(find.text('open'));
      await tester.pump();
      expect(find.text('Aurora'), findsOneWidget);
      expect(find.textContaining('FLAC'), findsWidgets);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.textContaining('24-bit'), findsNothing);

      rig.complete(0, const <String, dynamic>{'bitDepth': 24});
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('24-bit'), findsWidgets);
      expect(rig.calls, hasLength(1));
    });

    testWidgets('retries once per open after a failure, never in a loop', (
      tester,
    ) async {
      final rig = _Rig();
      await rig.pumpApp(tester);
      rig.fail(0, const SubsonicConnectionException('down'));
      await tester.pump(const Duration(seconds: 5));
      expect(rig.calls, hasLength(1));

      await tester.tap(find.text('open'));
      await tester.pump();
      expect(rig.calls, hasLength(2));
      rig.fail(1, const SubsonicConnectionException('down'));
      await tester.pump(const Duration(seconds: 5));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(rig.calls, hasLength(2));

      await tester.tap(find.text('open'));
      await tester.pump();
      expect(rig.calls, hasLength(3));
      rig.complete(2, const <String, dynamic>{});
      await tester.pump();
    });

    testWidgets('not found is final and opening does not retry', (
      tester,
    ) async {
      final rig = _Rig();
      await rig.pumpApp(tester);
      rig.fail(0, const SubsonicNotFoundException(message: 'gone'));
      await tester.pump();
      expect(
        rig.container(tester).read(songServerDetailsProvider('s1')).value,
        isNull,
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      expect(rig.calls, hasLength(1));
    });

    test(
      'song change cancels the old request and never shows its data',
      () async {
        final rig = _Rig(honourCancel: false);
        final c = rig.newContainer();
        await rig.flush();
        expect(rig.calls, <String>['alice:s1']);
        rig.setSong('s2');
        await rig.flush();
        expect(rig.tokens[0].isCancelled, isTrue);
        expect(rig.calls, <String>['alice:s1', 'alice:s2']);

        rig.complete(0, const <String, dynamic>{'comment': 'from s1'});
        rig.complete(1, const <String, dynamic>{'comment': 'from s2'});
        await rig.flush();
        expect(c.read(songServerDetailsProvider('s2')).value, <String, dynamic>{
          'comment': 'from s2',
        });
        expect(rig.calls, hasLength(2));
      },
    );

    test('rapid skips cancel all but the last and retry nothing', () async {
      final rig = _Rig();
      rig.newContainer();
      await rig.flush();
      for (final id in <String>['s2', 's3', 's4']) {
        rig.setSong(id);
        await rig.flush();
      }
      expect(rig.calls, <String>[
        'alice:s1',
        'alice:s2',
        'alice:s3',
        'alice:s4',
      ]);
      expect(rig.tokens.map((t) => t.isCancelled), <bool>[
        true,
        true,
        true,
        false,
      ]);
    });

    test('a failed fetch is not retried by the root retry', () {
      fakeAsync((async) {
        final rig = _Rig();
        rig.newContainer();
        async.flushMicrotasks();
        rig.fail(0, const SubsonicConnectionException('down'));
        async.elapse(const Duration(seconds: 5));
        expect(rig.calls, hasLength(1));
      });
    });

    test('radio and idle make no request', () async {
      final rig = _Rig(snapshot: const PlaybackSnapshot.idle());
      rig.newContainer();
      await rig.flush();
      rig.setSnapshot(
        _snapshot.copyWith(
          radioStation: const RadioStationMetadata(
            stationId: 'r',
            stationName: 'R',
            streamUrl: 'https://radio.example/stream',
          ),
        ),
      );
      await rig.flush();
      expect(rig.calls, isEmpty);
    });

    test('offline defers until the network returns', () async {
      final rig = _Rig(network: NetworkType.offline);
      rig.newContainer();
      await rig.flush();
      expect(rig.calls, isEmpty);
      rig.setNetwork(NetworkType.wifi);
      await rig.flush();
      expect(rig.calls, <String>['alice:s1']);
    });

    test('reconciliation defers until it ends', () async {
      final rig = _Rig();
      final c = rig.newContainer(reconciling: true);
      await rig.flush();
      expect(rig.calls, isEmpty);
      c.read(networkReconcilingProvider.notifier).end();
      await rig.flush();
      expect(rig.calls, <String>['alice:s1']);
    });

    test('a network flip keeps the answer', () async {
      final rig = _Rig();
      final c = rig.newContainer();
      await rig.flush();
      rig.complete(0, const <String, dynamic>{'bpm': 90});
      await rig.flush();
      rig.setNetwork(NetworkType.cellular);
      await rig.flush();
      expect(rig.calls, hasLength(1));
      expect(c.read(songServerDetailsProvider('s1')).value, <String, dynamic>{
        'bpm': 90,
      });
    });

    test('server switch cancels and isolates, sign-out clears', () async {
      final rig = _Rig();
      final c = rig.newContainer();
      await rig.flush();
      rig.setConfig(_account('bob'));
      await rig.flush();
      expect(rig.tokens[0].isCancelled, isTrue);
      expect(rig.calls, <String>['alice:s1', 'bob:s1']);
      rig.complete(0, const <String, dynamic>{'path': 'alice-path'});
      rig.complete(1, const <String, dynamic>{'path': 'bob-path'});
      await rig.flush();
      expect(c.read(songServerDetailsProvider('s1')).value, <String, dynamic>{
        'path': 'bob-path',
      });

      rig.setConfig(null);
      await rig.flush();
      expect(c.read(songServerDetailsProvider('s1')).value, isNull);
      expect(rig.calls, hasLength(2));
    });
  });
}

ServerConfigModel _account(String user) => ServerConfigModel(
  url: 'https://example.com',
  username: user,
  password: 'secret',
  apiVersion: '1.16.1',
);

class _Box<T> extends Notifier<T> {
  new(this.initial);
  final T initial;
  @override
  T build() => initial;
  // A method, not a setter: tests call it like a command.
  // ignore: use_setters_to_change_properties
  void set(T value) => state = value;
}

class _FakeApi extends SubsonicApiClient {
  new(this.rig, this.user)
    : super(
        baseUrl: 'https://example.com',
        authConfig: const SubsonicAuthConfig(
          username: 'test',
          password: 'secret',
          apiVersion: '1.16.1',
        ),
        enableLogging: false,
      );
  final _Rig rig;
  final String user;

  @override
  Future<Map<String, dynamic>> getSongPayload(
    String id, {
    CancelToken? cancelToken,
  }) {
    final completer = Completer<Map<String, dynamic>>();
    rig.calls.add('$user:$id');
    rig.tokens.add(cancelToken!);
    rig.completers.add(completer);
    if (rig.honourCancel) {
      unawaited(
        cancelToken.whenCancel.then((e) {
          if (!completer.isCompleted) completer.completeError(e);
        }),
      );
    }
    return completer.future;
  }
}

/// Test rig: counts getSong calls per account and lets a test drive the
/// song, account, network and reconciliation state.
class _Rig {
  new({
    PlaybackSnapshot snapshot = _snapshot,
    NetworkType network = NetworkType.wifi,
    this.honourCancel = true,
  }) : _snapshotBox =
           NotifierProvider<_Box<PlaybackSnapshot>, PlaybackSnapshot>(
             () => _Box(snapshot),
           ),
       _networkBox = NotifierProvider<_Box<NetworkType>, NetworkType>(
         () => _Box(network),
       );

  final bool honourCancel;
  final calls = <String>[];
  final tokens = <CancelToken>[];
  final completers = <Completer<Map<String, dynamic>>>[];
  final NotifierProvider<_Box<PlaybackSnapshot>, PlaybackSnapshot> _snapshotBox;
  final NotifierProvider<_Box<NetworkType>, NetworkType> _networkBox;
  final _configBox =
      NotifierProvider<_Box<ServerConfigModel?>, ServerConfigModel?>(
        () => _Box(_account('alice')),
      );
  late ProviderContainer _container;

  late final overrides = [
    // The header art follows Artwork Shape, which reads the settings.
    appSettingsProvider.overrideWithValue(
      const AsyncData(AppSettingsModel.defaults()),
    ),
    playerStateProvider.overrideWith((ref) => ref.watch(_snapshotBox)),
    networkTypeProvider.overrideWith((ref) => ref.watch(_networkBox)),
    serverConfigStateProvider.overrideWith(
      (ref) => AsyncData(ref.watch(_configBox)),
    ),
    subsonicApiProvider.overrideWith((ref) {
      final config = ref.watch(_configBox);
      // Like production, the client rebuilds on every network change.
      ref.watch(_networkBox);
      return config == null ? null : _FakeApi(this, config.username);
    }),
    songByIdProvider.overrideWith(
      (ref, id) => Stream.value(_song.copyWith(id: id)),
    ),
    albumProvider.overrideWith((ref, id) => Stream.value(null)),
    serverUserIsAdminProvider.overrideWith((ref) async => true),
    songDownloadStateProvider.overrideWith((ref, id) => SongDownloadState.none),
    currentMediaItemProvider.overrideWith((ref) => Stream.value(null)),
    songRatingProvider.overrideWith((ref, id) => Stream.value(null)),
    playbackAdjustmentsProvider.overrideWith(
      () => _Adjusted(const PlaybackAdjustments()),
    ),
  ];

  /// A container like production's (root retry), keeping the prefetch alive.
  ProviderContainer newContainer({bool reconciling = false}) {
    _container = ProviderContainer(
      retry: navisProviderRetry,
      overrides: overrides,
    );
    addTearDown(_container.dispose);
    if (reconciling) {
      _container.read(networkReconcilingProvider.notifier).begin();
    }
    _container.listen(mediaInfoPrefetchProvider, (_, _) {});
    return _container;
  }

  Future<void> flush() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  void setSnapshot(PlaybackSnapshot s) =>
      _container.read(_snapshotBox.notifier).set(s);
  void setSong(String id) => setSnapshot(_snapshot.copyWith(currentSongId: id));
  void setNetwork(NetworkType n) =>
      _container.read(_networkBox.notifier).set(n);
  void setConfig(ServerConfigModel? c) =>
      _container.read(_configBox.notifier).set(c);
  void complete(int call, Map<String, dynamic> payload) {
    if (!completers[call].isCompleted) completers[call].complete(payload);
  }

  void fail(int call, Object error) {
    if (!completers[call].isCompleted) completers[call].completeError(error);
  }

  ProviderContainer container(WidgetTester tester) => ProviderScope.containerOf(
    tester.element(find.text('open')),
    listen: false,
  );

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        retry: navisProviderRetry,
        overrides: overrides,
        child: MaterialApp(
          theme: testTheme(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Consumer(
            builder: (context, ref, _) {
              ref.listen(mediaInfoPrefetchProvider, (_, _) {});
              return TextButton(
                onPressed: () => showMediaInfo(context),
                child: const Text('open'),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
  }
}
