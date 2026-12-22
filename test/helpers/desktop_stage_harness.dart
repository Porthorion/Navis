import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/models.dart' show LyricsList;
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import 'adaptive_test_harness.dart';
import 'fake_eq_controller.dart';
import 'now_playing_harness.dart';

// Shared by the N5a/N5b desktop stage tests: the fixtures and the pump of a
// `NowPlayingScreen` hosted in a desktop-runtime scaffold. The caller builds
// the screen so each test file owns the constructor arguments it exercises.

const stagePlayback = PlaybackSnapshot(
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
const stageRadioStation = RadioStationMetadata(
  stationId: 'radio-1',
  stationName: 'Night Drive FM',
  streamUrl: 'https://example.com/radio',
);
const stageItem = MediaItem(
  id: 'song-1',
  title: 'Midnight Drive',
  artist: 'The Night Owls',
  album: 'City Lights',
);
const stageSong = SongsTableData(
  id: 'song-1',
  title: 'Midnight Drive',
  artistName: 'The Night Owls',
  albumName: 'City Lights',
  suffix: 'flac',
  bitRate: 900,
  duration: 210,
  isProvisional: false,
  isExternal: false,
);

/// Pumps [screen] on a [size] desktop viewport with the stage fixtures and
/// returns the container. A bounded 1 s of pumps: a long title scrolls forever
/// (#569), so never pumpAndSettle.
Future<ProviderContainer> pumpDesktopStageScreen(
  WidgetTester tester,
  Size size, {
  required Widget screen,
  PlaybackSnapshot playback = stagePlayback,
  bool cast = false,
  bool casting = false,
  EqCapabilities eqCapabilities = EqCapabilities.available,
  String? layout,
  TextScaler? textScaler,
  TextDirection? direction,
  LyricsList? lyrics,
  String? lyricsStyle,
  SongsTableData song = stageSong,
  List<Override> overrides = const <Override>[],
  bool lyricsFollowSeek = true,
  bool largeSeekTime = true,
}) async {
  setAdaptiveTestViewport(tester, size);
  final fake = FakeCastController();
  addTearDown(fake.dispose);
  if (casting) {
    fake.forceSession(
      CastSessionState(
        status: CastStatus.casting,
        device: CastDevice(
          id: 'lr',
          name: 'Living Room',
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
  final container = createNowPlayingContainer(
    overrides: <Override>[
      currentMediaItemProvider.overrideWithValue(const AsyncData(stageItem)),
      songByIdProvider.overrideWith(
        (ref, id) => Stream<SongsTableData?>.value(song),
      ),
      playbackPositionProvider.overrideWith(
        (ref) => Stream<Duration>.value(stagePlayback.position),
      ),
      eqCapabilitiesProvider.overrideWithValue(eqCapabilities),
      equalizerProvider.overrideWith(FakeEqController.new),
      castingEnabledProvider.overrideWithValue(cast || casting),
      castControllerProvider.overrideWithValue(fake),
      lyricsProvider.overrideWith(
        (ref, songId) async => LyricsResolution(
          lyrics:
              lyrics ??
              LyricsList(value: List.generate(40, (i) => 'Line $i').join('\n')),
          source: lyrics == null
              ? LyricsSource.serverPlain
              : LyricsSource.serverSynced,
        ),
      ),
      ...overrides,
    ],
  );
  container.read(nowPlayingTestPlaybackProvider.notifier).state = playback;
  if (!lyricsFollowSeek) {
    await container
        .read(navisDatabaseProvider)
        .customStatement('UPDATE app_settings SET lyric_follow_seeking = 0');
  }
  if (!largeSeekTime) {
    await container
        .read(navisDatabaseProvider)
        .customStatement('UPDATE app_settings SET large_seek_time = 0');
  }
  if (lyricsStyle != null) {
    await container
        .read(navisDatabaseProvider)
        .appSettingsDao
        .updateLyricsModeStyle(lyricsStyle);
  }
  if (layout != null) {
    await container
        .read(navisDatabaseProvider)
        .appSettingsDao
        .updateNowPlayingLayout(layout);
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData(platform: TargetPlatform.linux),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: direction == null
              ? child!
              : Directionality(textDirection: direction, child: child!),
        ),
        home: AdaptiveContextScope(
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: true,
            viewportSize: size,
            safePadding: EdgeInsets.zero,
          ),
          child: Scaffold(body: screen),
        ),
      ),
    ),
  );
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return container;
}
