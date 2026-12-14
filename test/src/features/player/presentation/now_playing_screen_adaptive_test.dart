import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:navis/src/common_widgets/lyrics_display_widget.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_playing_pill.dart';
import 'package:navis/src/features/downloads/data/permanent_artwork_store.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_quick_panel.dart';
import 'package:navis/src/api/models/models.dart'
    show LyricLine, LyricsList, StructuredLyrics;
import 'package:navis/src/features/player/presentation/now_playing_backdrop.dart';
import 'package:navis/src/features/player/presentation/now_playing_wide_layout.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/instant_mix_notifier.dart';
import 'package:navis/src/features/player/presentation/now_playing_actions.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover_first_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_phone_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_queue_sheet.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/now_playing_title_block.dart';
import 'package:navis/src/features/player/presentation/now_playing_transport_controls.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_chip.dart';
import 'package:navis/src/features/casting/presentation/cast_next_track_hint.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/common_widgets/adaptive_track_row.dart';
import 'package:navis/src/theme/navis_density_scope.dart';
import 'package:navis/src/features/player/presentation/playback_lyrics_content.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/cover_art_source.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';

import '../../../../helpers/sheet_drag.dart';

import 'package:navis/src/features/player/data/navis_audio_handler.dart';
import 'package:navis/src/features/player/presentation/replay_gain_untagged_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/theme/navis_theme.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/failing_cover_cache_manager.dart';
import '../../../../helpers/fake_eq_controller.dart';
import '../../../../helpers/haptics_spy.dart';
import '../../../../helpers/library_copy_api.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';
import '../../../../helpers/fake_playback_handler.dart';

import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';

const PlaybackSnapshot _songPlayback = PlaybackSnapshot(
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

/// The queue the N2c peek reads. `queueProvider` follows the real playback
/// snapshot, which the Now Playing harness does not feed, so the tests give it
/// ids directly and record `playFromIndex` (pattern of queue_sheet_test).
class _UpNextQueueSpy extends QueueController {
  new(this.ids);

  final List<String> ids;
  final played = <int>[];

  @override
  List<String> build() => ids;

  @override
  Future<void> playFromIndex(int index) async {
    played.add(index);
  }
}

class _SpyInstantMixNotifier extends InstantMixNotifier {
  final activations = <String>[];

  @override
  Future<void> activate(String seedSongId) async {
    activations.add(seedSongId);
  }
}

double _contrastRatio(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + 0.05) / (darker + 0.05);
}

ProviderContainer _createContainer({List<Override> overrides = const []}) =>
    createNowPlayingContainer(overrides: overrides);

Finder _findNowPlayingHandle() {
  return find.byWidgetPredicate((widget) {
    if (widget is! Container) {
      return false;
    }
    final constraints = widget.constraints;
    if (constraints == null ||
        constraints.minWidth != 36 ||
        constraints.maxWidth != 36 ||
        constraints.minHeight != 4 ||
        constraints.maxHeight != 4) {
      return false;
    }
    final decoration = widget.decoration;
    return decoration is BoxDecoration && decoration.borderRadius != null;
  });
}

Future<void> _pumpNowPlaying(
  WidgetTester tester,
  ProviderContainer container, {
  bool reduceMotion = false,
  bool wideEmbeddedMode = false,
  bool compactWideLandscapeMode = false,
  TextScaler? textScaler,
  Brightness brightness = Brightness.light,
  TargetPlatform platform = TargetPlatform.linux,
  ThemeData? theme,
  bool settle = true,
  AppNoticeController? notices,
  bool desktopRuntime = false,
  VoidCallback onCollapse = _noopCollapse,
  TextDirection? textDirection,
  VoidCallback? onShowQueue,
  double? screenWidth,
  BackInterceptorSetter? onBackInterceptorChanged,
}) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme:
            theme?.copyWith(platform: platform) ??
            ThemeData(platform: platform, brightness: brightness),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: reduceMotion, textScaler: textScaler),
          child: _withDirection(
            textDirection,
            notices == null
                ? child!
                : AppNoticeScope(notifier: notices, child: child!),
          ),
        ),
        home: _maybeDesktopScope(
          tester,
          desktopRuntime,
          Scaffold(
            body: _constrainWidth(
              screenWidth,
              NowPlayingScreen(
                wideEmbeddedMode: wideEmbeddedMode,
                compactWideLandscapeMode: compactWideLandscapeMode,
                onCollapse: onCollapse,
                onShowQueue: onShowQueue,
                onBackInterceptorChanged: onBackInterceptorChanged,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  if (settle) {
    // A title wider than its line scrolls forever (#569): bounded pumps, inside
    // the marquee's start pause, where it still shows its resting form.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  } else {
    await tester.pump();
  }
}

void _noopCollapse() {}

/// The touch host's `Positioned` beside the side panel: the screen is narrower
/// than the window (MediaQuery.size stays the window's).
Widget _constrainWidth(double? width, Widget child) => width == null
    ? child
    : Align(
        alignment: AlignmentDirectional.topStart,
        child: SizedBox(width: width, height: double.infinity, child: child),
      );

/// The app ships English only, so a right-to-left run forces the direction.
Widget _withDirection(TextDirection? direction, Widget child) =>
    direction == null
    ? child
    : Directionality(textDirection: direction, child: child);

/// Always scopes the adaptive context: an unscoped pump of 1200 px or more is a
/// desktop runtime on Linux, so each caller says which runtime it means.
Widget _maybeDesktopScope(WidgetTester tester, bool desktop, Widget child) =>
    AdaptiveContextScope(
      adaptiveContext: resolveAdaptiveContext(
        desktopRuntime: desktop,
        viewportSize: tester.view.physicalSize,
        safePadding: EdgeInsets.zero,
      ),
      child: child,
    );

final _sheetVolumeSlider = find.descendant(
  of: find.byKey(const ValueKey('nowPlayingSettingsSheet')),
  matching: find.byType(Slider),
);

void main() {
  _n4TouchLyricsGroup();
  group('N1a layout goldens', () {
    const item = MediaItem(
      id: 'song-1',
      title: 'Midnight Drive',
      artist: 'The Night Owls',
      album: 'City Lights',
    );
    final radio = _songPlayback.copyWith(
      radioStation: const RadioStationMetadata(
        stationId: 'radio-1',
        stationName: 'Night Drive FM',
        streamUrl: 'https://example.com/radio',
        nowPlayingTitle: 'Midnight Drive',
        nowPlayingArtist: 'The Night Owls',
      ),
    );

    CastSessionState casting({required bool seek}) => CastSessionState(
      status: CastStatus.casting,
      device: CastDevice(
        id: 'tv',
        name: 'Living Room TV',
        kind: CastDeviceKind.upnp,
        lastSeen: DateTime(2026),
      ),
      capabilities: CastCapabilities(seek: seek, volume: true),
      volume: 0.4,
      volumeStep: 5,
      streamMode: CastStreamMode.proxy,
      queueOnReceiver: false,
    );

    Future<void> golden(
      WidgetTester tester,
      String name,
      Size size, {
      PlaybackSnapshot? playback,
      bool wideEmbeddedMode = false,
      bool compactWideLandscapeMode = false,
      bool desktopRuntime = false,
      TargetPlatform platform = TargetPlatform.linux,
      bool? seekCaps,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      if (seekCaps != null) {
        fake.forceSession(casting(seek: seekCaps));
      }
      final container = _createContainer(
        overrides: <Override>[
          currentMediaItemProvider.overrideWithValue(const AsyncData(item)),
          songByIdProvider.overrideWith(
            (ref, id) => Stream<SongsTableData?>.value(
              const SongsTableData(
                id: 'song-1',
                title: 'Midnight Drive',
                artistName: 'The Night Owls',
                albumName: 'City Lights',
                suffix: 'flac',
                bitRate: 900,
                duration: 210,
                isProvisional: false,
                isExternal: false,
              ),
            ),
          ),
          playbackPositionProvider.overrideWith(
            (ref) => Stream<Duration>.value(_songPlayback.position),
          ),
          playbackBufferStateProvider.overrideWith(
            (ref) => Stream<PlaybackBufferState>.value(
              const PlaybackBufferState(
                songId: 'song-1',
                bufferedPosition: Duration(minutes: 1),
              ),
            ),
          ),
          castingEnabledProvider.overrideWithValue(seekCaps != null),
          castControllerProvider.overrideWithValue(fake),
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          playback ?? _songPlayback;
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: wideEmbeddedMode,
        compactWideLandscapeMode: compactWideLandscapeMode,
        desktopRuntime: desktopRuntime,
        platform: platform,
      );
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(NowPlayingScreen),
        matchesGoldenFile('goldens/$name.png'),
      );
    }

    testWidgets('classic 800x1280', (tester) async {
      await golden(
        tester,
        'now_playing_classic_800x1280',
        const Size(800, 1280),
      );
    }, skip: !sqliteAvailable);

    testWidgets('standard embedded 880x1000 desktop', (tester) async {
      await golden(
        tester,
        'now_playing_standard_embedded_880x1000_desktop',
        const Size(880, 1000),
        wideEmbeddedMode: true,
        desktopRuntime: true,
      );
    }, skip: !sqliteAvailable);

    testWidgets('split 1280x800', (tester) async {
      await golden(
        tester,
        'now_playing_split_1280x800',
        const Size(1280, 800),
        desktopRuntime: true,
      );
    }, skip: !sqliteAvailable);

    // N2a: the touch twin of the desktop split golden above (side layout).
    testWidgets('classic 1280x800', (tester) async {
      await golden(
        tester,
        'now_playing_classic_1280x800',
        const Size(1280, 800),
        wideEmbeddedMode: true,
        platform: TargetPlatform.android,
      );
    }, skip: !sqliteAvailable);

    testWidgets('classic 1280x800 radio', (tester) async {
      await golden(
        tester,
        'now_playing_classic_1280x800_radio',
        const Size(1280, 800),
        playback: radio,
        wideEmbeddedMode: true,
        platform: TargetPlatform.android,
      );
    }, skip: !sqliteAvailable);

    testWidgets('classic 1280x800 casting', (tester) async {
      await golden(
        tester,
        'now_playing_classic_1280x800_casting',
        const Size(1280, 800),
        seekCaps: true,
        wideEmbeddedMode: true,
        platform: TargetPlatform.android,
      );
    }, skip: !sqliteAvailable);

    testWidgets('split 1280x800 radio', (tester) async {
      await golden(
        tester,
        'now_playing_split_1280x800_radio',
        const Size(1280, 800),
        playback: radio,
        desktopRuntime: true,
      );
    }, skip: !sqliteAvailable);

    testWidgets('split embedded 1440x900 desktop', (tester) async {
      await golden(
        tester,
        'now_playing_split_embedded_1440x900_desktop',
        const Size(1440, 900),
        wideEmbeddedMode: true,
        desktopRuntime: true,
      );
    }, skip: !sqliteAvailable);

    testWidgets('compact embedded 700x1000 android', (tester) async {
      await golden(
        tester,
        'now_playing_compact_embedded_700x1000',
        const Size(700, 1000),
        wideEmbeddedMode: true,
        platform: TargetPlatform.android,
      );
    }, skip: !sqliteAvailable);

    testWidgets('compact wide 844x390 android', (tester) async {
      await golden(
        tester,
        'now_playing_compact_wide_844x390',
        const Size(844, 390),
        wideEmbeddedMode: true,
        compactWideLandscapeMode: true,
        platform: TargetPlatform.android,
      );
    }, skip: !sqliteAvailable);

    testWidgets('phone 390x844 liked repeat one', (tester) async {
      await golden(
        tester,
        'now_playing_phone_390x844_liked_repeat_one',
        const Size(390, 844),
        playback: _songPlayback.copyWith(
          isCurrentSongLiked: true,
          repeatMode: AudioServiceRepeatMode.one,
        ),
        platform: TargetPlatform.android,
      );
    }, skip: !sqliteAvailable);

    testWidgets('phone 390x844 casting without seek', (tester) async {
      await golden(
        tester,
        'now_playing_phone_390x844_casting_noseek',
        const Size(390, 844),
        platform: TargetPlatform.android,
        seekCaps: false,
      );
    }, skip: !sqliteAvailable);

    testWidgets('split 1280x800 casting', (tester) async {
      await golden(
        tester,
        'now_playing_split_1280x800_casting',
        const Size(1280, 800),
        seekCaps: true,
        desktopRuntime: true,
      );
    }, skip: !sqliteAvailable);
  });

  group('N1b layout goldens', () {
    const song1 = SongsTableData(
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
    const song2 = SongsTableData(
      id: 'song-2',
      title: 'Harbour Lights',
      artistName: 'Moon Crew',
      albumName: 'Tidewater',
      suffix: 'flac',
      bitRate: 900,
      duration: 240,
      isProvisional: false,
      isExternal: false,
    );
    const twoSongs = <String>['song-1', 'song-2'];
    final radioLinks = _songPlayback.copyWith(
      radioStation: const RadioStationMetadata(
        stationId: 'radio-1',
        stationName: 'Night Drive FM',
        streamUrl: 'https://example.com/radio',
        nowPlayingTitle: 'Midnight Drive',
        nowPlayingArtist: 'The Night Owls; Moon Crew; DJ Static',
      ),
    );

    // Everything the golden must not fetch or animate is pinned here: the
    // cover source resolves to nothing (placeholder, no spinner), the tint
    // comes from the seeded cache, and a scheme-less art URL forces the
    // external-art fallback with no network.
    Future<ProviderContainer> golden(
      WidgetTester tester,
      String name,
      Size size, {
      SongsTableData song = song1,
      MediaItem item = const MediaItem(
        id: 'song-1',
        title: 'Midnight Drive',
        artist: 'The Night Owls',
        album: 'City Lights',
      ),
      PlaybackSnapshot? playback,
      NowPlayingBackground? background,
      ThemeData? theme,
      TextDirection? textDirection,
      bool reduceMotion = false,
      bool wideEmbeddedMode = false,
      bool compactWideLandscapeMode = false,
      bool desktopRuntime = false,
      TargetPlatform platform = TargetPlatform.android,
      Stream<TransportVisualCue>? cues,
      bool capture = true,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = _createContainer(
        overrides: <Override>[
          currentMediaItemProvider.overrideWithValue(AsyncData(item)),
          songByIdProvider.overrideWith(
            (ref, id) =>
                Stream<SongsTableData?>.value(id == 'song-2' ? song2 : song),
          ),
          playbackPositionProvider.overrideWith(
            (ref) => Stream<Duration>.value(_songPlayback.position),
          ),
          playbackBufferStateProvider.overrideWith(
            (ref) => Stream<PlaybackBufferState>.value(
              const PlaybackBufferState(
                songId: 'song-1',
                bufferedPosition: Duration(minutes: 1),
              ),
            ),
          ),
          coverArtImageSourceProvider.overrideWith((ref, key) async => null),
          coverArtCacheManagerProvider.overrideWithValue(
            FailingCoverCacheManager(),
          ),
          if (background != null)
            nowPlayingBackgroundProvider.overrideWithValue(background),
          if (cues != null)
            transportVisualCueProvider.overrideWith((ref) => cues),
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          playback ?? _songPlayback;
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: wideEmbeddedMode,
        compactWideLandscapeMode: compactWideLandscapeMode,
        desktopRuntime: desktopRuntime,
        platform: platform,
        theme: theme,
        textDirection: textDirection,
        reduceMotion: reduceMotion,
      );
      expect(tester.takeException(), isNull);
      if (capture) {
        await expectLater(
          find.byType(NowPlayingScreen),
          matchesGoldenFile('goldens/$name.png'),
        );
      }
      return container;
    }

    const covered = SongsTableData(
      id: 'song-1',
      title: 'Midnight Drive',
      artistName: 'The Night Owls',
      albumName: 'City Lights',
      suffix: 'flac',
      bitRate: 900,
      duration: 210,
      isProvisional: false,
      isExternal: false,
      coverArt: 'cover-1',
    );

    setUp(() {
      debugSeedNowPlayingTint(
        brightness: Brightness.light,
        coverArtId: 'cover-1',
        tint: const Color(0xFFD32F2F),
      );
    });
    // The cache is global: later groups must not see this group's tint.
    tearDown(debugClearNowPlayingTint);

    testWidgets('phone 390x844 background tinted', (tester) async {
      await golden(
        tester,
        'now_playing_phone_390x844_bg_tinted',
        const Size(390, 844),
        song: covered,
        background: NowPlayingBackground.tinted,
      );
    }, skip: !sqliteAvailable);

    testWidgets('phone 390x844 background plain', (tester) async {
      await golden(
        tester,
        'now_playing_phone_390x844_bg_plain',
        const Size(390, 844),
        song: covered,
        background: NowPlayingBackground.plain,
      );
    }, skip: !sqliteAvailable);

    testWidgets('phone 390x844 background flat', (tester) async {
      await golden(
        tester,
        'now_playing_phone_390x844_bg_flat',
        const Size(390, 844),
        song: covered,
        background: NowPlayingBackground.tinted,
        theme: buildLightTheme(const Color(0xFF3F7F6F), flat: true),
      );
    }, skip: !sqliteAvailable);

    testWidgets('phone 390x844 external media art', (tester) async {
      await golden(
        tester,
        'now_playing_phone_390x844_external_media_art',
        const Size(390, 844),
        item: MediaItem(
          id: 'song-1',
          title: 'Midnight Drive',
          artist: 'The Night Owls',
          album: 'City Lights',
          artUri: Uri.parse('missing-art'),
        ),
      );
    }, skip: !sqliteAvailable);

    testWidgets('phone 390x844 no art', (tester) async {
      await golden(
        tester,
        'now_playing_phone_390x844_no_art',
        const Size(390, 844),
      );
    }, skip: !sqliteAvailable);

    testWidgets('phone 390x844 radio with artist links', (tester) async {
      await golden(
        tester,
        'now_playing_phone_390x844_radio_links',
        const Size(390, 844),
        playback: radioLinks,
      );
    }, skip: !sqliteAvailable);

    testWidgets('compact wide 844x390 radio', (tester) async {
      await golden(
        tester,
        'now_playing_compact_wide_844x390_radio',
        const Size(844, 390),
        playback: radioLinks,
        wideEmbeddedMode: true,
        compactWideLandscapeMode: true,
      );
    }, skip: !sqliteAvailable);

    testWidgets('split 1280x800 external source', (tester) async {
      await golden(
        tester,
        'now_playing_split_1280x800_external',
        const Size(1280, 800),
        song: song1.copyWith(isExternal: true),
        platform: TargetPlatform.linux,
        desktopRuntime: true,
      );
    }, skip: !sqliteAvailable);

    testWidgets('classic 1280x800 external source', (tester) async {
      await golden(
        tester,
        'now_playing_classic_1280x800_external',
        const Size(1280, 800),
        song: song1.copyWith(isExternal: true),
        wideEmbeddedMode: true,
        platform: TargetPlatform.android,
      );
    }, skip: !sqliteAvailable);

    testWidgets('phone 360x640 rtl folds album', (tester) async {
      await golden(
        tester,
        'now_playing_phone_360x640_rtl',
        const Size(360, 640),
        song: const SongsTableData(
          id: 'song-1',
          title: 'ليلة هادئة',
          artistName: 'فرقة النجوم',
          albumName: 'أضواء المدينة',
          suffix: 'flac',
          bitRate: 900,
          duration: 210,
          isProvisional: false,
          isExternal: false,
        ),
        item: const MediaItem(
          id: 'song-1',
          title: 'ليلة هادئة',
          artist: 'فرقة النجوم',
          album: 'أضواء المدينة',
        ),
        textDirection: TextDirection.rtl,
      );
    }, skip: !sqliteAvailable);

    testWidgets('classic 800x1280 lyrics', (tester) async {
      setAdaptiveTestViewport(tester, const Size(800, 1280));
      final container = _createContainer(
        overrides: <Override>[
          currentMediaItemProvider.overrideWithValue(
            const AsyncData(
              MediaItem(
                id: 'song-1',
                title: 'Midnight Drive',
                artist: 'The Night Owls',
                album: 'City Lights',
              ),
            ),
          ),
          songByIdProvider.overrideWith(
            (ref, id) => Stream<SongsTableData?>.value(song1),
          ),
          playbackPositionProvider.overrideWith(
            (ref) => Stream<Duration>.value(_songPlayback.position),
          ),
          lyricsProvider.overrideWith(
            (ref, songId) async => const LyricsResolution(
              lyrics: LyricsList(value: 'First line\nSecond line\nThird line'),
              source: LyricsSource.serverPlain,
            ),
          ),
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      await _pumpNowPlaying(
        tester,
        container,
        platform: TargetPlatform.android,
      );
      await tester.tap(find.byTooltip('Lyrics').first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.textContaining('Second line'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(NowPlayingScreen),
        matchesGoldenFile('goldens/now_playing_classic_800x1280_lyrics.png'),
      );
    }, skip: !sqliteAvailable);

    // Mid-swap frames: the same cue + song change the transition test uses,
    // sampled 110 ms in. Reduced motion is a 120 ms crossfade (MotionPolicy
    // `track`), so its frame is just short of settled, not equal to it.
    for (final reduced in <bool>[false, true]) {
      testWidgets('phone 390x844 song swap${reduced ? ' reduced' : ''}', (
        tester,
      ) async {
        final cues = StreamController<TransportVisualCue>.broadcast();
        addTearDown(cues.close);
        final container = await golden(
          tester,
          '',
          const Size(390, 844),
          capture: false,
          cues: cues.stream,
          reduceMotion: reduced,
          playback: _songPlayback.copyWith(queueSongIds: twoSongs),
        );
        cues.add(
          const TransportVisualCue(
            token: 1,
            intent: TransportVisualIntent.next,
            fromSongId: 'song-1',
          ),
        );
        await tester.pump();
        emitNowPlayingPlayback(
          container,
          _songPlayback.copyWith(
            queueSongIds: twoSongs,
            currentSongId: 'song-2',
            currentIndex: 1,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 110));
        final name =
            'now_playing_phone_390x844_swap_mid${reduced ? '_reduced' : ''}';
        await expectLater(
          find.byType(NowPlayingScreen),
          matchesGoldenFile('goldens/$name.png'),
        );
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    testWidgets('phone 390x844 long title resting form', (tester) async {
      // 1000 ms of settle pumps + 500 ms: inside the marquee's 1750 ms start
      // pause, so the title is still at rest and the frame is stable.
      final container = await golden(
        tester,
        '',
        const Size(390, 844),
        capture: false,
        song: song1.copyWith(
          title: 'The Extraordinarily Long Title of a Track That Cannot Fit On One Line',
        ),
      );
      expect(container, isNotNull);
      await tester.pump(const Duration(milliseconds: 500));
      await expectLater(
        find.byType(NowPlayingScreen),
        matchesGoldenFile('goldens/now_playing_phone_390x844_long_title.png'),
      );
    }, skip: !sqliteAvailable);
  });

  testWidgets('Server Mix starts from a remote song with a library copy', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final spy = _SpyInstantMixNotifier();
    final container = _createContainer(
      overrides: <Override>[
        preferredMixModeProvider.overrideWithValue(
          PreferredMixMode.legacyInstantMix,
        ),
        instantMixProvider.overrideWith(() => spy),
        subsonicApiProvider.overrideWithValue(
          LibraryCopyApiClient(const {'ext-remote-1': 'copy-1'}),
        ),
      ],
    );
    container
        .read(nowPlayingTestPlaybackProvider.notifier)
        .state = _songPlayback.copyWith(
      queueSongIds: const <String>['ext-remote-1'],
      currentSongId: 'ext-remote-1',
    );
    await tester.runAsync(
      () => container
          .read(settingsRepositoryProvider)
          .setPreferredMixMode(PreferredMixMode.legacyInstantMix),
    );
    await _pumpNowPlaying(tester, container);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('nowPlayingMixButton')));
    await tester.pump();

    expect(spy.activations, <String>['ext-remote-1']);
    expect(
      find.text('Instant Mix requires a locally scanned track.'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('Server Mix stays unavailable for a remote song without a '
      'library copy', (tester) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final spy = _SpyInstantMixNotifier();
    final container = _createContainer(
      overrides: <Override>[
        preferredMixModeProvider.overrideWithValue(
          PreferredMixMode.legacyInstantMix,
        ),
        instantMixProvider.overrideWith(() => spy),
        subsonicApiProvider.overrideWithValue(LibraryCopyApiClient(const {})),
      ],
    );
    container
        .read(nowPlayingTestPlaybackProvider.notifier)
        .state = _songPlayback.copyWith(
      queueSongIds: const <String>['ext-remote-1'],
      currentSongId: 'ext-remote-1',
    );
    final notices = AppNoticeController();
    addTearDown(notices.dispose);
    await tester.runAsync(
      () => container
          .read(settingsRepositoryProvider)
          .setPreferredMixMode(PreferredMixMode.legacyInstantMix),
    );
    await _pumpNowPlaying(tester, container, notices: notices);
    await tester.pumpAndSettle();

    final mixButton = find.byKey(const ValueKey<String>('nowPlayingMixButton'));
    // Stays enabled and focusable (TalkBack): the name is "Instant Mix" and
    // the reason is the hint.
    final button = tester.widget<IconButton>(mixButton);
    expect(button.onPressed, isNotNull);
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Tooltip &&
            w.message == 'Instant Mix requires a locally scanned track.',
      ),
      findsOneWidget,
    );
    final mixSemantics = tester.getSemantics(mixButton);
    expect(mixSemantics.label, contains('Instant Mix'));
    expect(mixSemantics.hint, 'Instant Mix requires a locally scanned track.');
    expect(mixSemantics.hasFlag(SemanticsFlag.isEnabled), isTrue);
    expect(
      mixSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
    );
    await tester.tap(mixButton);
    await tester.pump(const Duration(seconds: 7));

    expect(spy.activations, isEmpty);
    expect(notices.notice, isNull);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('the real play button presses and the pause button releases', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer(
      overrides: [
        audioHandlerProvider.overrideWithValue(InertPlaybackHandler()),
        connectivityProvider.overrideWith((_) => const Stream.empty()),
      ],
    );
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await _pumpNowPlaying(tester, container);
    await tester.pumpAndSettle();
    final spy = HapticsSpy.install(tester);

    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(await spy.take(tester), ['release']);

    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback.copyWith(playing: false);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Play'));
    await tester.pump();
    expect(await spy.take(tester), ['press']);
  }, skip: !sqliteAvailable);

  testWidgets('without an audio handler the play button, artwork tap and seek '
      'bar stay silent', (tester) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer();
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await _pumpNowPlaying(tester, container);
    await tester.pumpAndSettle();
    final spy = HapticsSpy.install(tester);

    await tester.tap(find.byTooltip('Pause'));
    await tester.tapAt(tester.getCenter(_artGesture()));
    await tester.drag(
      find.byKey(const ValueKey('nowPlayingSeekSlider')),
      const Offset(40, 0),
    );
    await tester.pump();
    expect(await spy.take(tester), isEmpty);
  }, skip: !sqliteAvailable);

  testWidgets('the Like button of a remote song is disabled for semantics', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer();
    container
        .read(nowPlayingTestPlaybackProvider.notifier)
        .state = _songPlayback.copyWith(
      queueSongIds: const <String>['ext-remote-1'],
      currentSongId: 'ext-remote-1',
    );
    final notices = AppNoticeController();
    addTearDown(notices.dispose);
    final handle = tester.ensureSemantics();
    await _pumpNowPlaying(tester, container, notices: notices);
    await tester.pumpAndSettle();

    final like = find.byTooltip('Like unavailable for remote songs');
    expect(like, findsOneWidget);
    expect(
      tester.getSemantics(like).flagsCollection.isEnabled,
      isNot(Tristate.isTrue),
    );
    final spy = HapticsSpy.install(tester);
    await tester.tap(like);
    await tester.pump();
    expect(notices.notice?.message, 'Not available for remote tracks.');
    expect(await spy.take(tester), ['reject']);
    handle.dispose();
  }, skip: !sqliteAvailable);

  testWidgets(
    'desktop runtime follows width parity for now playing wide mode',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(840, 1000));
      final container = _createContainer();
      await _pumpNowPlaying(tester, container);

      expect(_findNowPlayingHandle(), findsOneWidget);
      expect(find.byKey(const Key('nowPlayingCloseButton')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // The scope is a snapshot of the viewport, so the desktop width is a
      // fresh pump (N2a: unscoped pumps no longer imply a runtime).
      tester.view.physicalSize = const Size(1200, 1000);
      await _pumpNowPlaying(tester, container, desktopRuntime: true);

      expect(_findNowPlayingHandle(), findsNothing);
      expect(find.byKey(const Key('nowPlayingCloseButton')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    skip: !sqliteAvailable,
  );

  testWidgets(
    'a desktop split pane above 920 px keeps the transport on screen at 800 px',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(1100, 800));
      final container = _createContainer(
        overrides: [
          audioHandlerProvider.overrideWithValue(InertPlaybackHandler()),
          connectivityProvider.overrideWith((_) => const Stream.empty()),
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: true,
        desktopRuntime: true,
      );

      expect(tester.takeException(), isNull);
      final pause = find.byTooltip('Pause');
      expect(pause, findsOneWidget);
      expect(tester.getRect(pause).bottom, lessThanOrEqualTo(800));
    },
    skip: !sqliteAvailable,
  );

  testWidgets('the desktop info grid has a ReplayGain cell', (tester) async {
    setAdaptiveTestViewport(tester, const Size(1000, 900));
    final container = _createContainer(
      overrides: <Override>[
        nowPlayingReplayGainProvider.overrideWithValue(
          const ReplayGainDecision(
            mode: 'smart',
            resolvedMode: 'album',
            cutDb: -6.2,
            source: ReplayGainSource.album,
          ),
        ),
      ],
    );
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await _pumpNowPlaying(tester, container, desktopRuntime: true);
    expect(find.text('ReplayGain'), findsOneWidget);
    expect(find.text('−6.2 dB · album (Smart)'), findsOneWidget);
  }, skip: !sqliteAvailable);

  // I27: a tablet pane beside the rail budgets its cover by height; the
  // desktop runtime keeps the original sizes, in the compact, standard and
  // focus-player-sized embedded layouts (heights measured before the change).
  for (final (name, size, desktopHeight, tabletHeight)
      in <(String, Size, double, double)>[
        ('compact', Size(700, 640), 345, 240),
        // Tablet heights are the N2a Classic geometry (was 286, 346, 130).
        ('standard', Size(800, 700), 354, 266),
        ('focus player', Size(840, 400), 210, 120),
      ]) {
    for (final desktop in <bool>[true, false]) {
      testWidgets(
        'embedded $name cover on ${desktop ? 'desktop' : 'a tablet pane'}',
        (tester) async {
          setAdaptiveTestViewport(tester, size);
          final container = _createContainer();
          container.read(nowPlayingTestPlaybackProvider.notifier).state =
              _songPlayback;
          await _pumpNowPlaying(
            tester,
            container,
            wideEmbeddedMode: true,
            desktopRuntime: desktop,
          );
          final cover = find.byWidgetPredicate(
            (widget) =>
                widget is CoverArtImage &&
                widget.shape == ArtworkShapeRole.nowPlaying,
          );

          if (desktop) {
            expect(tester.getSize(cover).height, closeTo(desktopHeight, 0.5));
          } else {
            expect(tester.getSize(cover).height, closeTo(tabletHeight, 0.5));
          }
          // The "Now Playing" label stays in the embedded pane.
          expect(find.text('Now Playing'), findsOneWidget);
        },
        skip: !sqliteAvailable,
      );
    }
  }

  testWidgets('the cover follows Now Playing Art Shape', (tester) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer();
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await container
        .read(navisDatabaseProvider)
        .appSettingsDao
        .updateNowPlayingArtShape('circle');
    await _pumpNowPlaying(tester, container);

    final cover = find.byWidgetPredicate(
      (widget) =>
          widget is CoverArtImage &&
          widget.shape == ArtworkShapeRole.nowPlaying,
    );
    expect(cover, findsOneWidget);
    // Without a server the cover shows its placeholder tile, which carries
    // the cover's shape (1.4.0 drew song covers square whatever the setting).
    final tile = tester.widget<Container>(
      find.descendant(of: cover, matching: find.byType(Container)).first,
    );
    expect((tile.decoration! as BoxDecoration).shape, BoxShape.circle);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('split layout lyrics action opens fullscreen lyrics page', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(1000, 900));
    final container = _createContainer();
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await _pumpNowPlaying(tester, container, desktopRuntime: true);

    expect(find.text('Lyrics'), findsNothing);
    await tester.tap(find.byTooltip('Lyrics').first);
    await tester.pumpAndSettle();

    expect(find.text('Lyrics'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  for (final size in <Size>[Size(762, 1376), Size(868, 756), Size(711, 1032)]) {
    testWidgets(
      'embedded lyrics action shows inline lyrics at ${size.width.toInt()}x'
      '${size.height.toInt()}',
      (tester) async {
        setAdaptiveTestViewport(tester, size);
        final container = _createContainer();
        container.read(nowPlayingTestPlaybackProvider.notifier).state =
            _songPlayback;
        await _pumpNowPlaying(tester, container, wideEmbeddedMode: true);

        expect(find.byType(PlaybackLyricsContent), findsNothing);
        await tester.tap(find.byTooltip('Lyrics').first);
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(PlaybackLyricsContent), findsOneWidget);

        await tester.tap(find.byTooltip('Lyrics').first);
        await tester.pumpAndSettle();
        expect(find.byType(PlaybackLyricsContent), findsNothing);
        expect(tester.takeException(), isNull);
      },
      skip: !sqliteAvailable,
    );
  }

  testWidgets('embedded radio has no lyrics action and keeps the cover', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(868, 756));
    final container = _createContainer();
    container
        .read(nowPlayingTestPlaybackProvider.notifier)
        .state = _songPlayback.copyWith(
      radioStation: const RadioStationMetadata(
        stationId: 'radio-1',
        stationName: 'Fixture FM',
        streamUrl: 'https://example.com/radio',
      ),
    );
    await _pumpNowPlaying(tester, container, wideEmbeddedMode: true);

    expect(find.byTooltip('Lyrics'), findsNothing);
    expect(find.byType(PlaybackLyricsContent), findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('embedded without a song never shows lyrics', (tester) async {
    setAdaptiveTestViewport(tester, const Size(868, 756));
    final container = _createContainer();
    await _pumpNowPlaying(tester, container, wideEmbeddedMode: true);

    final lyrics = find.byTooltip('Lyrics');
    if (lyrics.evaluate().isNotEmpty) {
      await tester.tap(lyrics.first, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 600));
    }
    expect(find.byType(PlaybackLyricsContent), findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets(
    'embedded fullscreen-lyrics setting still opens the lyrics page',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(868, 756));
      final container = _createContainer(
        overrides: [fullscreenModeLyricsProvider.overrideWithValue(true)],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      await _pumpNowPlaying(tester, container, wideEmbeddedMode: true);
      await tester.tap(find.byTooltip('Lyrics').first);
      await tester.pumpAndSettle();

      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(PlaybackLyricsContent), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('split embedded lyrics action shows lyrics in the split pane', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(1200, 1000));
    final container = _createContainer();
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await _pumpNowPlaying(
      tester,
      container,
      wideEmbeddedMode: true,
      desktopRuntime: true,
    );

    await tester.tap(find.byTooltip('Lyrics').first);
    await tester.pumpAndSettle();
    expect(find.byType(PlaybackLyricsContent), findsOneWidget);
    expect(
      find.byKey(const ValueKey('nowPlayingArtLyricsSwitcher')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('fullscreen lyrics title and song name are centred on Android', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    setAdaptiveTestViewport(tester, const Size(1000, 900));
    final container = _createContainer();
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await _pumpNowPlaying(tester, container, desktopRuntime: true);
    await tester.tap(find.byTooltip('Lyrics').first);
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = null;

    final texts = find.descendant(
      of: find.byType(AppBar),
      matching: find.byType(Text),
    );
    final title = tester.getCenter(find.text('Lyrics'));
    final subtitle = tester.getCenter(texts.last);
    expect(title.dx, closeTo(500, 1));
    expect(subtitle.dx, closeTo(500, 1));
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('fullscreen lyrics shows instrumental status', (tester) async {
    setAdaptiveTestViewport(tester, const Size(1000, 900));
    final container = _createContainer(
      overrides: [
        lyricsProvider.overrideWith(
          (ref, songId) async => const LyricsResolution(
            lyrics: LyricsList(),
            source: LyricsSource.lrclibPlain,
            instrumental: true,
          ),
        ),
      ],
    );
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await _pumpNowPlaying(tester, container, desktopRuntime: true);
    await tester.tap(find.byTooltip('Lyrics').first);
    await tester.pumpAndSettle();
    expect(find.text('Instrumental'), findsOneWidget);
    expect(find.text('No Lyrics Available'), findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('fullscreen lyrics follow the song that is playing', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(1000, 900));
    final container = _createContainer(
      overrides: <Override>[
        lyricsProvider.overrideWith(
          (ref, songId) async => LyricsResolution(
            lyrics: LyricsList(value: 'Words of $songId'),
            source: LyricsSource.serverPlain,
          ),
        ),
      ],
    );
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await _pumpNowPlaying(tester, container, desktopRuntime: true);
    await tester.tap(find.byTooltip('Lyrics').first);
    await tester.pumpAndSettle();
    expect(find.text('Words of song-1'), findsOneWidget);

    container
        .read(nowPlayingTestPlaybackProvider.notifier)
        .state = _songPlayback.copyWith(
      queueSongIds: const <String>['song-1', 'song-2'],
      currentSongId: 'song-2',
      currentIndex: 1,
    );
    await tester.pumpAndSettle();

    expect(find.text('Words of song-2'), findsOneWidget);
    expect(find.text('Words of song-1'), findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets(
    'now playing info changes without decorative motion when reduced',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final container = _createContainer();
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      await _pumpNowPlaying(tester, container, reduceMotion: true);

      expect(
        tester
            .widget<AnimatedSwitcher>(
              find.byKey(const ValueKey<String>('nowPlayingInfoSwitcher')),
            )
            .duration,
        Duration.zero,
      );
      expect(
        tester
            .widget<AnimatedContainer>(
              find.byKey(const ValueKey<String>('nowPlayingSurfaceTint')),
            )
            .duration,
        const Duration(milliseconds: 120),
      );
      expect(
        tester
            .widget<AnimatedSize>(
              find.byKey(const ValueKey<String>('nowPlayingInfoSize')),
            )
            .duration,
        Duration.zero,
      );
      expect(
        tester
            .widget<AnimatedSwitcher>(
              find.byKey(const ValueKey<String>('nowPlayingArtLyricsSwitcher')),
            )
            .duration,
        const Duration(milliseconds: 120),
      );
      expect(
        tester
            .widget<AnimatedSwitcher>(
              find.byKey(const ValueKey<String>('nowPlayingTrackInfoSwitcher')),
            )
            .duration,
        const Duration(milliseconds: 120),
      );
      expect(
        find.byKey(const ValueKey<String>('nowPlayingLikeFeedbackScale')),
        findsNothing,
      );
    },
    skip: !sqliteAvailable,
  );

  testWidgets(
    'full player shows bridge quality without the original sample rate',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final container = _createContainer(
        overrides: <Override>[
          currentMediaItemProvider.overrideWithValue(
            const AsyncData(
              MediaItem(
                id: 'song-1',
                title: 'Track',
                extras: <String, dynamic>{
                  'resolvedFormat': 'flac',
                  'bridgeFormat': 'opus',
                  'bridgeBitRate': 256,
                  'resolvedSampleRate': 96000,
                  'resolvedBitRate': 320,
                  'transcodingApplied': false,
                },
              ),
            ),
          ),
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;

      await _pumpNowPlaying(tester, container);

      expect(find.byIcon(Icons.transform), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Transcoded Playback',
        ),
        findsOneWidget,
      );
      expect(find.text('OPUS • 256 Kb/s'), findsOneWidget);
      expect(find.text('Transcoded'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    skip: !sqliteAvailable,
  );

  testWidgets(
    'full player marks transcoded output with an accessible transform icon',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final container = _createContainer(
        overrides: <Override>[
          currentMediaItemProvider.overrideWithValue(
            const AsyncData(
              MediaItem(
                id: 'song-1',
                title: 'Track',
                extras: <String, dynamic>{
                  'resolvedFormat': 'opus',
                  'resolvedBitRate': 320,
                  'transcodingApplied': true,
                },
              ),
            ),
          ),
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;

      await _pumpNowPlaying(tester, container);

      expect(find.byIcon(Icons.transform), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Transcoded Playback',
        ),
        findsOneWidget,
      );
      expect(find.text('OPUS • 320 Kb/s'), findsOneWidget);
      expect(find.text('Transcoded'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('full player keeps original playback quality unmarked', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer(
      overrides: <Override>[
        currentMediaItemProvider.overrideWithValue(
          const AsyncData(
            MediaItem(
              id: 'song-1',
              title: 'Track',
              extras: <String, dynamic>{
                'resolvedFormat': 'flac',
                'resolvedBitRate': 900,
                'transcodingApplied': false,
              },
            ),
          ),
        ),
      ],
    );
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;

    await _pumpNowPlaying(tester, container);

    expect(find.byIcon(Icons.transform), findsNothing);
    expect(find.text('FLAC • 900 Kb/s'), findsOneWidget);
    expect(find.bySemanticsLabel('Transcoded Playback'), findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('full player retains the icon for bitrate-only transcoding', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer(
      overrides: <Override>[
        currentMediaItemProvider.overrideWithValue(
          const AsyncData(
            MediaItem(
              id: 'song-1',
              title: 'Track',
              extras: <String, dynamic>{
                'resolvedFormat': 'transcoded',
                'resolvedBitRate': 192,
                'transcodingApplied': true,
              },
            ),
          ),
        ),
      ],
    );
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;

    await _pumpNowPlaying(tester, container);

    expect(find.byIcon(Icons.transform), findsOneWidget);
    expect(find.text('192 Kb/s'), findsOneWidget);
    expect(find.text('Transcoded'), findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('Now Playing Like feedback retains its normal motion', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer();
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;

    await _pumpNowPlaying(tester, container);

    expect(
      find.byKey(const ValueKey<String>('nowPlayingLikeFeedbackScale')),
      findsOneWidget,
    );
  }, skip: !sqliteAvailable);

  testWidgets('Now Playing surface tint uses the shared surface timing', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer();
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await _pumpNowPlaying(tester, container);

    expect(
      tester
          .widget<AnimatedContainer>(
            find.byKey(const ValueKey<String>('nowPlayingSurfaceTint')),
          )
          .duration,
      const Duration(milliseconds: 240),
    );
  }, skip: !sqliteAvailable);

  testWidgets('fullscreen action row hides retired Listen Together control', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer();
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await _pumpNowPlaying(tester, container);

    expect(find.byTooltip('Queue'), findsOneWidget);
    expect(find.byTooltip('Pause'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('groupListeningSessionButton')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('fullscreen remote loading stays visible against play button', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer(
      overrides: <Override>[
        songByIdProvider.overrideWith(
          (ref, id) => Stream<SongsTableData?>.value(
            const SongsTableData(
              id: 'song-1',
              title: 'Remote fixture',
              isProvisional: false,
              isExternal: true,
            ),
          ),
        ),
      ],
    );
    container
        .read(nowPlayingTestPlaybackProvider.notifier)
        .state = _songPlayback.copyWith(
      isLoading: true,
      loadingSongId: 'song-1',
      processingState: AudioProcessingState.loading,
    );

    final indicatorFinder = find.byKey(
      const ValueKey<String>('remote-playback-loading-indicator'),
    );
    for (final brightness in <Brightness>[Brightness.light, Brightness.dark]) {
      await _pumpNowPlaying(
        tester,
        container,
        brightness: brightness,
        platform: TargetPlatform.android,
        settle: false,
      );
      await tester.pump();
      expect(indicatorFinder, findsOneWidget);
      final indicator = tester.widget<CircularProgressIndicator>(
        indicatorFinder,
      );
      expect(
        find.ancestor(of: indicatorFinder, matching: find.byType(FilledButton)),
        findsOneWidget,
      );
      final colors = Theme.of(tester.element(indicatorFinder)).colorScheme;
      expect(indicator.color, colors.onPrimary);
      expect(
        _contrastRatio(indicator.color!, colors.primary),
        greaterThanOrEqualTo(3),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(indicatorFinder, findsOneWidget);
    }

    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await tester.pump();
    expect(indicatorFinder, findsNothing);
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('landscape remote loading stays inside the play button', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(844, 390));
    final container = _createContainer(
      overrides: <Override>[
        songByIdProvider.overrideWith(
          (ref, id) => Stream<SongsTableData?>.value(
            const SongsTableData(
              id: 'song-1',
              title: 'Remote fixture',
              isProvisional: false,
              isExternal: true,
            ),
          ),
        ),
      ],
    );
    container
        .read(nowPlayingTestPlaybackProvider.notifier)
        .state = _songPlayback.copyWith(
      isLoading: true,
      loadingSongId: 'song-1',
      processingState: AudioProcessingState.loading,
    );
    await _pumpNowPlaying(
      tester,
      container,
      wideEmbeddedMode: true,
      compactWideLandscapeMode: true,
      platform: TargetPlatform.android,
      settle: false,
    );
    await tester.pump();

    final indicatorFinder = find.byKey(
      const ValueKey<String>('remote-playback-loading-indicator'),
    );
    expect(indicatorFinder, findsOneWidget);
    expect(
      find.ancestor(of: indicatorFinder, matching: find.byType(FilledButton)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  testWidgets('phone now playing remains usable at 200 percent text scale', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer();
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;

    await _pumpNowPlaying(
      tester,
      container,
      textScaler: const TextScaler.linear(2),
    );

    expect(find.byKey(const Key('nowPlayingCloseButton')), findsOneWidget);
    expect(find.byTooltip('Queue'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(NowPlayingScreen),
      matchesGoldenFile('goldens/now_playing_text_scale_200.png'),
    );
  }, skip: !sqliteAvailable);

  testWidgets(
    'compact-wide player hides retired Listen Together settings entry',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(560, 360));
      final container = _createContainer();
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.linux),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(
              body: NowPlayingScreen(
                wideEmbeddedMode: true,
                compactWideLandscapeMode: true,
                onCollapse: _noopCollapse,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('groupListeningSessionButton')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Settings').first);
      await tester.pumpAndSettle();

      expect(find.text('Listen Together'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    skip: !sqliteAvailable,
  );

  testWidgets(
    'compact-wide panels skip travel and fade when reduced motion is enabled',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(560, 360));
      final container = _createContainer();
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;

      await _pumpNowPlaying(
        tester,
        container,
        reduceMotion: true,
        wideEmbeddedMode: true,
        compactWideLandscapeMode: true,
      );

      await tester.tap(find.byTooltip('Settings').first);
      await tester.pump();

      final panel = find.byKey(
        const ValueKey<String>('compact-wide-now-playing-panel'),
      );
      expect(panel, findsOneWidget);
      expect(
        find.ancestor(of: panel, matching: find.byType(Opacity)),
        findsNothing,
      );
      expect(
        find.ancestor(of: panel, matching: find.byType(FractionalTranslation)),
        findsNothing,
      );

      await tester.tap(find.byTooltip('Back').first);
      await tester.pump();
      await tester.pump();

      expect(panel, findsNothing);
      expect(tester.takeException(), isNull);
    },
    skip: !sqliteAvailable,
  );

  testWidgets('compact-wide panels retain travel with normal motion', (
    tester,
  ) async {
    setAdaptiveTestViewport(tester, const Size(560, 360));
    final container = _createContainer();
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;

    await _pumpNowPlaying(
      tester,
      container,
      wideEmbeddedMode: true,
      compactWideLandscapeMode: true,
    );

    await tester.tap(find.byTooltip('Settings').first);
    await tester.pump();

    final panel = find.byKey(
      const ValueKey<String>('compact-wide-now-playing-panel'),
    );
    final translation = find.ancestor(
      of: panel,
      matching: find.byType(FractionalTranslation),
    );
    expect(translation, findsOneWidget);
    expect(
      tester.widget<FractionalTranslation>(translation).translation.dy,
      greaterThan(0),
    );
    expect(tester.takeException(), isNull);
  }, skip: !sqliteAvailable);

  for (final size in <Size>[const Size(320, 844), const Size(390, 844)])
    for (final eqSupported in <bool>[true, false]) {
      testWidgets(
        'phone radio transport shows EQ, Play, Stop and no Speed at '
        '${size.width.toInt()} dp, EQ ${eqSupported ? 'on' : 'unsupported'}',
        (tester) async {
          setAdaptiveTestViewport(tester, size);
          final container = _createContainer(
            overrides: [
              eqCapabilitiesProvider.overrideWithValue(
                eqSupported
                    ? EqCapabilities.available
                    : EqCapabilities.unavailable,
              ),
              equalizerProvider.overrideWith(FakeEqController.new),
            ],
          );
          container
              .read(nowPlayingTestPlaybackProvider.notifier)
              .state = _songPlayback.copyWith(
            radioStation: const RadioStationMetadata(
              stationId: 'radio-1',
              stationName: 'Fixture FM',
              streamUrl: 'https://example.com/radio',
            ),
          );
          await _pumpNowPlaying(
            tester,
            container,
            platform: TargetPlatform.android,
          );
          final eq = find.byKey(const ValueKey('nowPlayingEqualizerButton'));
          final play = find.byTooltip('Pause');
          final stop = find.byTooltip('Stop Radio');
          expect(eq, findsOneWidget);
          expect(tester.getCenter(eq).dx, lessThan(tester.getCenter(play).dx));
          expect(
            tester.getCenter(play).dx,
            lessThan(tester.getCenter(stop).dx),
          );
          // Play is centred in the row, so the side slots must be symmetric.
          expect(tester.getCenter(play).dx, closeTo(size.width / 2, 1));
          expect(
            find.byKey(const ValueKey('nowPlayingSpeedButton')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        },
        skip: !sqliteAvailable,
      );
    }

  group('mobile settings sheet Sound section', () {
    Future<ProviderContainer> openSheet(
      WidgetTester tester, {
      required bool eqSupported,
      Size size = const Size(390, 844),
      ThemeData? theme,
      TextScaler? textScaler,
      bool desktopRuntime = false,
      bool withSong = false,
      bool songIsExternal = false,
      AppNoticeController? notices,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = _createContainer(
        overrides: [
          // A real current song adds the song rows (rating, download, ...).
          if (withSong)
            songByIdProvider.overrideWith(
              (ref, id) => Stream<SongsTableData?>.value(
                SongsTableData(
                  id: 'song-1',
                  title: 'Fixture song',
                  artistName: 'Fixture artist',
                  albumName: 'Fixture album',
                  isProvisional: false,
                  isExternal: songIsExternal,
                ),
              ),
            ),
          eqCapabilitiesProvider.overrideWithValue(
            eqSupported ? EqCapabilities.available : EqCapabilities.unavailable,
          ),
          if (eqSupported)
            equalizerProvider.overrideWith(
              () => FakeEqController(
                initial: EqState(
                  configuration: EqConfiguration.flat().copyWith(enabled: true),
                  presets: const [],
                  selectedPresetId: 'builtin:bass',
                ),
              ),
            ),
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      await _pumpNowPlaying(
        tester,
        container,
        platform: TargetPlatform.android,
        theme: theme,
        textScaler: textScaler,
        desktopRuntime: desktopRuntime,
        notices: notices,
      );
      await tester.tap(find.byKey(const ValueKey('nowPlayingSettingsAction')));
      await tester.pumpAndSettle();
      return container;
    }

    // Below 360 px the transport row drops its EQ and Speed buttons, so the
    // sheet is their only entry point.
    const narrow = Size(320, 844);

    testWidgets('shows the inline mini equalizer under Sound when the '
        'transport has no EQ or Speed button', (tester) async {
      await openSheet(tester, eqSupported: true, size: narrow);
      expect(
        find.byKey(const ValueKey('nowPlayingSettingsSheet')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('nowPlayingSpeedButton')), findsNothing);
      expect(find.text('Sound'), findsOneWidget);
      expect(find.byType(EqQuickCard), findsOneWidget);
      expect(find.byKey(const ValueKey('eq-quick-preset')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(BottomSheet),
        matchesGoldenFile('goldens/now_playing_settings_sound_320x844.png'),
      );
    }, skip: !sqliteAvailable);

    testWidgets('the full-screen lyrics entry is called "Full-Screen Lyrics", '
        'not "Lyrics"', (tester) async {
      await openSheet(tester, eqSupported: true, size: narrow);
      expect(find.text('Full-Screen Lyrics'), findsOneWidget);
      expect(find.text('Lyrics'), findsNothing);
    }, skip: !sqliteAvailable);

    for (final eqSupported in [true, false]) {
      testWidgets('portrait phone omits Sound while the transport shows EQ '
          'and Speed (EQ supported: $eqSupported)', (tester) async {
        await openSheet(tester, eqSupported: eqSupported);
        expect(
          find.byKey(const ValueKey('nowPlayingSettingsSheet')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('nowPlayingSpeedButton')),
          findsOneWidget,
        );
        expect(find.text('Sound'), findsNothing);
        expect(
          find.byKey(const ValueKey('playbackAdjustmentEntryPoint')),
          findsNothing,
        );
        expect(find.byType(EqQuickCard), findsNothing);
        expect(find.byKey(const ValueKey('equalizerEntryPoint')), findsNothing);
        // Phones keep system volume only: no in-app volume row.
        expect(_sheetVolumeSlider, findsNothing);
        expect(find.text('100%'), findsNothing);
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    for (final scale in <double>[1, 1.3, 2]) {
      testWidgets('the volume level stays on one line at ${scale}x text', (
        tester,
      ) async {
        // The bundled Inter font with tabular figures made "100%" wider than
        // its old fixed 40 px slot from about 1.13x text scale (1.4.0).
        final inter = FontLoader(navisFontFamily)
          ..addFont(rootBundle.load('assets/fonts/InterVariable.ttf'));
        await inter.load();
        await openSheet(
          tester,
          eqSupported: false,
          desktopRuntime: true,
          theme: buildLightTheme(Colors.indigo),
          textScaler: TextScaler.linear(scale),
        );
        expect(_sheetVolumeSlider, findsOneWidget);

        final paragraph = tester.renderObject<RenderParagraph>(
          find.text('100%'),
        );
        final oneLine = TextPainter(
          text: paragraph.text,
          textDirection: TextDirection.ltr,
          textScaler: paragraph.textScaler,
        )..layout();
        expect(paragraph.size.height, closeTo(oneLine.height, 0.5));
        oneLine.dispose();
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    final sheetList = find.byKey(const ValueKey('nowPlayingSettingsSheet'));

    for (final desktop in [false, true]) {
      testWidgets('the sheet is only as tall as its content '
          '(desktop runtime: $desktop)', (tester) async {
        await openSheet(
          tester,
          eqSupported: false,
          desktopRuntime: desktop,
          withSong: true,
        );
        // Desktop opens the anchored popover instead of the bottom sheet (N6).
        final sheet = tester.getRect(
          desktop
              ? find.byKey(const ValueKey('desktopAnchoredPopover'))
              : find.byType(BottomSheet),
        );
        final scrollable = tester.state<ScrollableState>(
          find
              .descendant(of: sheetList, matching: find.byType(Scrollable))
              .first,
        );
        // Everything fits, so nothing scrolls and no empty band sits below
        // the last item (only the bottom padding and safe area remain).
        expect(scrollable.position.maxScrollExtent, 0);
        final lastItem = tester.getRect(
          find.descendant(of: sheetList, matching: find.byType(ListTile)).last,
        );
        expect(sheet.bottom - lastItem.bottom, lessThan(40));
        // Content-sized, with the Track Info row included.
        // The popover has its own 640 px cap and the desktop volume row.
        expect(sheet.height, lessThan(desktop ? 640 : 844 * 0.7));
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    testWidgets(
      'a song flagged external keeps Download unavailable even with a '
      'server-looking id',
      (tester) async {
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        await openSheet(
          tester,
          eqSupported: false,
          withSong: true,
          songIsExternal: true,
          notices: notices,
        );
        await tester.tap(find.text('Download'));
        await tester.pump();
        expect(notices.notice?.message, 'Not available for remote tracks.');
      },
      skip: !sqliteAvailable,
    );

    testWidgets('a wide desktop window opens a 320 px popover, no sheet', (
      tester,
    ) async {
      await openSheet(
        tester,
        eqSupported: false,
        desktopRuntime: true,
        withSong: true,
        size: const Size(900, 800),
      );
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        tester
            .getSize(find.byKey(const ValueKey('desktopAnchoredPopover')))
            .width,
        320,
      );
    }, skip: !sqliteAvailable);

    testWidgets('dragging the body down dismisses a sheet whose content fits', (
      tester,
    ) async {
      await openSheet(tester, eqSupported: false, withSong: true);
      await tester.drag(
        find.descendant(of: sheetList, matching: find.byType(ListTile)).first,
        const Offset(0, 400),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('dragging overflowing content scrolls it without dismissing', (
      tester,
    ) async {
      await openSheet(tester, eqSupported: true, size: const Size(320, 480));
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: sheetList, matching: find.byType(Scrollable)).first,
      );
      await tester.drag(sheetList, const Offset(0, -150));
      await tester.pumpAndSettle();
      expect(scrollable.position.pixels, greaterThan(0));
      expect(find.byType(BottomSheet), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('a short screen caps the sheet and scrolls its content', (
      tester,
    ) async {
      // Narrow phones list Sound with the inline equalizer, the tallest case.
      await openSheet(tester, eqSupported: true, size: const Size(320, 480));
      final sheet = tester.getRect(find.byType(BottomSheet));
      expect(sheet.height, lessThanOrEqualTo(480 * 0.92 + 0.5));
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: sheetList, matching: find.byType(Scrollable)).first,
      );
      expect(scrollable.position.maxScrollExtent, greaterThan(0));
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('a desktop runtime keeps the volume slider in the sheet', (
      tester,
    ) async {
      await openSheet(tester, eqSupported: false, desktopRuntime: true);
      expect(_sheetVolumeSlider, findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('Speed & Pitch opens after the settings sheet closes', (
      tester,
    ) async {
      await openSheet(tester, eqSupported: true, size: narrow);
      await tester.tap(
        find.byKey(const ValueKey('playbackAdjustmentEntryPoint')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('nowPlayingSettingsSheet')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('playbackAdjustmentQuickPanel')),
        findsOneWidget,
      );
    }, skip: !sqliteAvailable);

    testWidgets('unsupported backends keep the explanatory Equalizer row', (
      tester,
    ) async {
      await openSheet(tester, eqSupported: false, size: narrow);
      expect(find.byType(EqQuickCard), findsNothing);
      expect(find.byKey(const ValueKey('equalizerEntryPoint')), findsOneWidget);
    }, skip: !sqliteAvailable);
  });

  // The embedded settings panels follow the same rule as the phone sheet. Both
  // wide layouts that open a panel (compact-wide and split) have a transport
  // row without EQ and Speed buttons, so Sound stays listed there.
  for (final (name, size, compactWide) in <(String, Size, bool)>[
    ('compact-wide panel', const Size(560, 360), true),
    ('split panel', const Size(1400, 900), false),
  ]) {
    testWidgets('$name keeps Sound while the transport has no EQ or Speed', (
      tester,
    ) async {
      setAdaptiveTestViewport(tester, size);
      final container = _createContainer();
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: true,
        compactWideLandscapeMode: compactWide,
        desktopRuntime: size.width >= 1200,
      );
      expect(find.byKey(const ValueKey('nowPlayingSpeedButton')), findsNothing);

      // The split cover fills the pane width (524 px here), so the transport
      // can sit below the fold of the scrolling pane.
      await tester.ensureVisible(find.byTooltip('Settings').first);
      await tester.tap(find.byTooltip('Settings').first);
      await tester.pumpAndSettle();

      expect(find.text('Sound'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('playbackAdjustmentEntryPoint')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);
  }

  testWidgets(
    'embedded non-split player hides Sound from its sheet while the transport '
    'shows EQ and Speed',
    (tester) async {
      setAdaptiveTestViewport(tester, const Size(800, 900));
      final container = _createContainer();
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      await _pumpNowPlaying(tester, container, wideEmbeddedMode: true);
      expect(
        find.byKey(const ValueKey('nowPlayingSpeedButton')),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Settings').first);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('nowPlayingSettingsSheet')),
        findsOneWidget,
      );
      expect(find.text('Sound'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    skip: !sqliteAvailable,
  );

  for (final eqSupported in [true, false]) {
    for (final width in [320.0, 360.0, 412.0]) {
      testWidgets(
        'transport keeps Play centred at $width px (EQ supported: $eqSupported)',
        (tester) async {
          setAdaptiveTestViewport(tester, Size(width, 860));
          final container = _createContainer(
            overrides: [
              eqCapabilitiesProvider.overrideWithValue(
                eqSupported
                    ? EqCapabilities.available
                    : EqCapabilities.unavailable,
              ),
              if (eqSupported)
                equalizerProvider.overrideWith(FakeEqController.new),
            ],
          );
          container.read(nowPlayingTestPlaybackProvider.notifier).state =
              _songPlayback;
          await _pumpNowPlaying(
            tester,
            container,
            platform: TargetPlatform.android,
          );
          final play = find.descendant(
            of: find.byTooltip('Pause'),
            matching: find.byType(FilledButton),
          );
          final eq = find.byKey(const ValueKey('nowPlayingEqualizerButton'));
          final speed = find.byKey(const ValueKey('nowPlayingSpeedButton'));
          expect(tester.getCenter(play).dx, closeTo(width / 2, 0.5));
          expect(tester.takeException(), isNull);
          if (width < 360) {
            // Very small screens keep the core transport only; Speed and EQ
            // stay reachable from the settings sheet.
            expect(eq, findsNothing);
            expect(speed, findsNothing);
            return;
          }
          // The flanking quick actions are mirror images of each other.
          expect(
            tester.getSize(eq).width,
            closeTo(tester.getSize(speed).width, 0.01),
          );
          expect(
            tester.getCenter(play).dx - tester.getCenter(eq).dx,
            closeTo(
              tester.getCenter(speed).dx - tester.getCenter(play).dx,
              0.5,
            ),
          );
          expect(
            find.byKey(const ValueKey('equalizerQuickPlaceholder')),
            eqSupported ? findsNothing : findsOneWidget,
          );
        },
        skip: !sqliteAvailable,
      );
    }
  }

  testWidgets('the art swipe is a Player Gesture and the skip button a '
      'Playback Button', (tester) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer(
      overrides: [
        audioHandlerProvider.overrideWithValue(InertPlaybackHandler()),
        connectivityProvider.overrideWith((_) => const Stream.empty()),
      ],
    );
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await _pumpNowPlaying(tester, container);
    await tester.pumpAndSettle();
    final spy = HapticsSpy.install(tester);
    final art = find
        .byWidgetPredicate(
          (w) => w is GestureDetector && w.onHorizontalDragEnd != null,
        )
        .first;

    await tester.fling(art, const Offset(-300, 0), 1500);
    await tester.pumpAndSettle();
    expect(await spy.take(tester), ['firm']);

    NavisHaptics.prefs = HapticsPrefs.fromColumns(
      true,
      HapticCategory.playerGestures.bit,
    );
    await tester.fling(art, const Offset(-300, 0), 1500);
    await tester.pumpAndSettle();
    expect(await spy.take(tester), isEmpty);
    await tester.tap(find.byTooltip('Next'));
    await tester.pump();
    expect(await spy.take(tester), ['firm']);

    NavisHaptics.prefs = HapticsPrefs.fromColumns(
      true,
      HapticCategory.playbackButtons.bit,
    );
    await tester.tap(find.byTooltip('Next'));
    await tester.pump();
    expect(await spy.take(tester), isEmpty);
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(await spy.take(tester), isEmpty);
  }, skip: !sqliteAvailable);

  testWidgets('Now Playing buttons, seek bar and like each follow their own '
      'haptic category', (tester) async {
    setAdaptiveTestViewport(tester, const Size(390, 844));
    final container = _createContainer(
      overrides: [
        audioHandlerProvider.overrideWithValue(InertPlaybackHandler()),
        connectivityProvider.overrideWith((_) => const Stream.empty()),
      ],
    );
    container.read(nowPlayingTestPlaybackProvider.notifier).state =
        _songPlayback;
    await _pumpNowPlaying(tester, container);
    await tester.pumpAndSettle();
    final spy = HapticsSpy.install(tester);

    // With [category] off the action is silent; with only another category off
    // it plays [kind].
    Future<void> check(
      String site,
      HapticCategory category,
      String kind,
      Future<void> Function() act,
    ) async {
      final other = category == HapticCategory.switchesAndSteppers
          ? HapticCategory.listsAndMenus
          : HapticCategory.switchesAndSteppers;
      NavisHaptics.prefs = HapticsPrefs.fromColumns(true, category.bit);
      await act();
      expect(await spy.take(tester), isEmpty, reason: '$site, category off');
      NavisHaptics.prefs = HapticsPrefs.fromColumns(true, other.bit);
      await act();
      expect(await spy.take(tester), [kind], reason: '$site, category on');
    }

    const buttons = HapticCategory.playbackButtons;
    await check('previous', buttons, 'firm', () async {
      await tester.tap(find.byTooltip('Previous'));
      await tester.pump();
    });
    await check('next', buttons, 'firm', () async {
      await tester.tap(find.byTooltip('Next'));
      await tester.pump();
    });
    await check('pause', buttons, 'release', () async {
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump();
    });
    await check('repeat', buttons, 'tick', () async {
      await tester.tap(find.byTooltip('Repeat Off'));
      await tester.pump();
    });
    // The Now Playing artwork tap is Play/Pause (owner answer Q3).
    await check('artwork tap', buttons, 'release', () async {
      await tester.tapAt(tester.getCenter(_artGesture()));
      await tester.pump();
    });
    await check('seek bar', HapticCategory.slidersAndRulers, 'tick', () async {
      await tester.drag(
        find.byKey(const ValueKey('nowPlayingSeekSlider')),
        const Offset(40, 0),
      );
      await tester.pump();
    });
    await check('like', HapticCategory.likesAndAlerts, 'confirm', () async {
      await tester.tap(find.byTooltip('Like'));
      await tester.pump();
    });
  }, skip: !sqliteAvailable);

  // I803: the rail shell embeds Now Playing in a pane without a sheet, so
  // touch platforms need a close button and a swipe-down in every layout.
  group('I803 embedded Now Playing closes by touch', () {
    Future<int> pumpEmbedded(
      WidgetTester tester,
      Size size,
      TargetPlatform platform, {
      bool embedded = true,
      bool compactWide = false,
      List<Override> overrides = const [],
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = _createContainer(overrides: overrides);
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      var collapsed = 0;
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: embedded,
        compactWideLandscapeMode: compactWide,
        platform: platform,
        onCollapse: () => collapsed++,
      );
      return collapsed;
    }

    final closeButton = find.byKey(const Key('nowPlayingCloseButton'));

    for (final platform in <TargetPlatform>[
      TargetPlatform.iOS,
      TargetPlatform.android,
    ]) {
      for (final size in <Size>[Size(762, 1376), Size(1032, 1032)]) {
        testWidgets('close button on $platform at ${size.width.toInt()}x'
            '${size.height.toInt()} calls onCollapse', (tester) async {
          var collapsed = 0;
          setAdaptiveTestViewport(tester, size);
          final container = _createContainer();
          container.read(nowPlayingTestPlaybackProvider.notifier).state =
              _songPlayback;
          await _pumpNowPlaying(
            tester,
            container,
            wideEmbeddedMode: true,
            platform: platform,
            onCollapse: () => collapsed++,
          );

          expect(closeButton, findsOneWidget);
          // It must not sit on top of another control. (It does overlap the
          // cover's top-right corner at 762x1376: 706..754 x 6..54 vs cover
          // 24.8..737.2 x 8..720.3; the button floats over the art.)
          final buttonRect = tester.getRect(closeButton);
          for (final other in <Finder>[
            find.byType(IconButton),
            find.byType(Slider),
          ]) {
            for (final element in other.evaluate()) {
              if (element.widget.key == const Key('nowPlayingCloseButton')) {
                continue;
              }
              final rect = tester.getRect(find.byWidget(element.widget));
              expect(
                rect.overlaps(buttonRect),
                isFalse,
                reason: '${element.widget.runtimeType} $rect vs $buttonRect',
              );
            }
          }
          await tester.tap(closeButton);
          await tester.pump();
          expect(collapsed, 1);
        }, skip: !sqliteAvailable);
      }
    }

    testWidgets('standard embedded swipe down closes, short drag does not', (
      tester,
    ) async {
      var collapsed = 0;
      setAdaptiveTestViewport(tester, const Size(762, 1376));
      final container = _createContainer();
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: true,
        platform: TargetPlatform.iOS,
        onCollapse: () => collapsed++,
      );

      final start = tester.getCenter(find.byType(CoverArtImage).first);
      await tester.dragFrom(start, const Offset(0, 30));
      await tester.pump();
      expect(collapsed, 0);

      await tester.dragFrom(start, const Offset(0, 200));
      await tester.pump();
      expect(collapsed, 1);
    }, skip: !sqliteAvailable);

    testWidgets('dragging scrollable lyrics scrolls them, does not close', (
      tester,
    ) async {
      var collapsed = 0;
      setAdaptiveTestViewport(tester, const Size(762, 1376));
      final container = _createContainer(
        overrides: [
          lyricsProvider.overrideWith(
            (ref, songId) async => LyricsResolution(
              lyrics: LyricsList(
                value: List.generate(80, (i) => 'Line $i').join('\n'),
              ),
              source: LyricsSource.serverPlain,
            ),
          ),
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: true,
        platform: TargetPlatform.iOS,
        onCollapse: () => collapsed++,
      );
      await tester.tap(find.byTooltip('Lyrics').first);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));

      final lyrics = find.byType(PlaybackLyricsContent);
      expect(lyrics, findsOneWidget);
      final scrollable = find.descendant(
        of: lyrics,
        matching: find.byType(Scrollable),
      );
      expect(scrollable, findsWidgets);
      final position = tester.state<ScrollableState>(scrollable.first).position;
      expect(position.maxScrollExtent, greaterThan(0));
      // Scroll down from the top: content moves, finger moves down.
      await tester.drag(scrollable.first, const Offset(0, 100));
      await tester.pump();
      await tester.drag(scrollable.first, const Offset(0, -300));
      await tester.pump();
      await tester.drag(scrollable.first, const Offset(0, 150));
      await tester.pump();
      expect(collapsed, 0);
      expect(position.pixels, greaterThan(0));
    }, skip: !sqliteAvailable);

    testWidgets('iOS phone sheet (not embedded) has no close button', (
      tester,
    ) async {
      await pumpEmbedded(
        tester,
        const Size(390, 844),
        TargetPlatform.iOS,
        embedded: false,
      );
      expect(closeButton, findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('compact-wide landscape has no close button', (tester) async {
      await pumpEmbedded(
        tester,
        const Size(844, 390),
        TargetPlatform.android,
        compactWide: true,
      );
      expect(closeButton, findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('macOS embedded keeps its close button', (tester) async {
      await pumpEmbedded(tester, const Size(762, 1376), TargetPlatform.macOS);
      expect(closeButton, findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('Escape still collapses on iOS embedded', (tester) async {
      var collapsed = 0;
      setAdaptiveTestViewport(tester, const Size(762, 1376));
      final container = _createContainer();
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: true,
        platform: TargetPlatform.iOS,
        onCollapse: () => collapsed++,
      );
      // Shortcuts need focus inside the surface; Tab focuses the close button.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(collapsed, 1);
    }, skip: !sqliteAvailable);
  });

  // I46: the song cover is sized by the layout, not by the image. Every
  // non-phone layout used to paint it at its intrinsic size.
  group('I46 tablet cover fills a square slot', () {
    for (final (name, size, embedded, compactWide)
        in <(String, Size, bool, bool)>[
          ('13" portrait rail pane', Size(762, 1376), true, false),
          ('13" landscape rail pane (split)', Size(1032, 1032), true, false),
          ('mini landscape rail pane', Size(868, 756), true, false),
          ('11" portrait sheet', Size(834, 1194), false, false),
          ('Split View 2/3 pane (compact)', Size(711, 1032), true, false),
          ('Slide Over (phone layout)', Size(320, 1032), false, false),
          ('compact-wide Mini Player', Size(560, 360), false, true),
        ]) {
      testWidgets(name, (tester) async {
        setAdaptiveTestViewport(tester, size);
        final container = _createContainer();
        container.read(nowPlayingTestPlaybackProvider.notifier).state =
            _songPlayback;
        await _pumpNowPlaying(
          tester,
          container,
          wideEmbeddedMode: embedded,
          compactWideLandscapeMode: compactWide,
        );
        final cover = tester.getSize(
          find.byWidgetPredicate(
            (widget) =>
                widget is CoverArtImage &&
                widget.shape == ArtworkShapeRole.nowPlaying,
          ),
        );

        expect(cover.width, closeTo(cover.height, 0.5));
        expect(cover.shortestSide, greaterThanOrEqualTo(160));
      }, skip: !sqliteAvailable);
    }

    testWidgets('a 48 px stored cover is scaled up to the slot', (
      tester,
    ) async {
      final cover = await _storedCoverSize(
        tester,
        viewport: const Size(762, 1376),
        imageSide: 48,
        embedded: true,
      );
      expect(cover.width, closeTo(cover.height, 0.5));
      expect(cover.shortestSide, greaterThan(300));
    }, skip: !sqliteAvailable);

    // A real stored cover must render at least as large as before I46 in
    // every layout (sizes measured on 394647387), and stay square.
    for (final (name, size, baseline, embedded, compactWide, desktop, platform)
        in <(String, Size, double, bool, bool, bool, TargetPlatform)>[
          (
            'phone landscape 844x390',
            Size(844, 390),
            371.4,
            true,
            true,
            false,
            TargetPlatform.android,
          ),
          (
            'phone landscape 667x375',
            Size(667, 375),
            293.5,
            true,
            true,
            false,
            TargetPlatform.android,
          ),
          (
            'desktop Mini Player 1200x720',
            Size(1200, 720),
            440,
            false,
            true,
            true,
            TargetPlatform.linux,
          ),
          (
            'desktop Mini Player 900x600',
            Size(900, 600),
            396,
            false,
            true,
            true,
            TargetPlatform.linux,
          ),
          (
            // 340 = splitCoverArtMaxSize cap (the cover used to ignore it, S1a).
            '13" landscape split 1032x1032',
            Size(1032, 1032),
            340,
            true,
            false,
            false,
            TargetPlatform.linux,
          ),
          (
            // N2a: touch Classic stacks here (side would leave a 280 cover) and
            // the controls shrink, so the cover floors at artFloorMin (120).
            'embedded 840x400',
            Size(840, 400),
            120,
            true,
            false,
            false,
            TargetPlatform.linux,
          ),
          (
            // N2a: the rail host's top bar (56) takes room from the compact cover.
            'embedded 633x669',
            Size(633, 669),
            259,
            true,
            false,
            false,
            TargetPlatform.linux,
          ),
        ]) {
      testWidgets('a real 600 px cover is not smaller than before: $name', (
        tester,
      ) async {
        final cover = await _storedCoverSize(
          tester,
          viewport: size,
          imageSide: 600,
          embedded: embedded,
          compactWide: compactWide,
          desktop: desktop,
          platform: platform,
        );
        expect(cover.width, closeTo(cover.height, 0.5));
        expect(cover.width, greaterThanOrEqualTo(baseline - 0.5));
      }, skip: !sqliteAvailable);
    }
  });

  // N2a: Classic on touch at body width >= 760 (side / stack, slot grid, cast
  // top-end, chevron at the start on the rail host, swipe-up opens the queue).
  group('N2a Classic', () {
    const item = MediaItem(
      id: 'song-1',
      title: 'Midnight Drive',
      artist: 'The Night Owls',
      album: 'City Lights',
    );
    const song = SongsTableData(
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
    final radio = _songPlayback.copyWith(
      radioStation: const RadioStationMetadata(
        stationId: 'radio-1',
        stationName: 'Night Drive FM',
        streamUrl: 'https://example.com/radio',
      ),
    );
    // An HLS stream cannot be relayed, so casting it is blocked.
    final blockedRadio = _songPlayback.copyWith(
      radioStation: const RadioStationMetadata(
        stationId: 'radio-2',
        stationName: 'HLS FM',
        streamUrl: 'https://example.com/live.m3u8',
      ),
    );
    Finder byKey(String key) => find.byKey(ValueKey<String>(key));
    final castAction = find.byKey(
      const ValueKey<String>('nowPlayingCastAction'),
    );

    CastSessionState session(String name, {int members = 1}) =>
        CastSessionState(
          status: CastStatus.casting,
          device: CastDevice(
            id: 'tv',
            name: name,
            kind: CastDeviceKind.upnp,
            lastSeen: DateTime(2026),
          ),
          capabilities: const CastCapabilities(seek: true, volume: true),
          volume: 0.4,
          volumeStep: 5,
          streamMode: CastStreamMode.proxy,
          queueOnReceiver: false,
          members: <CastGroupMember>[
            for (var i = 0; i < members; i++)
              CastGroupMember(deviceId: 'm$i', name: 'm$i', volume: 0.5),
          ],
        );

    /// Pumps the screen. [wide] = the rail host (`wideEmbeddedMode`); `cast`
    /// turns the casting flag on, `casting` also starts a session.
    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot? playback,
      bool wide = true,
      bool cast = false,
      CastSessionState? casting,
      TextScaler? textScaler,
      TextDirection? direction,
      bool reduceMotion = false,
      List<Override> extra = const <Override>[],
    }) async {
      setAdaptiveTestViewport(tester, size);
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      if (casting != null) {
        fake.forceSession(casting);
      }
      final container = _createContainer(
        overrides: <Override>[
          currentMediaItemProvider.overrideWithValue(const AsyncData(item)),
          songByIdProvider.overrideWith(
            (ref, id) => Stream<SongsTableData?>.value(song),
          ),
          playbackPositionProvider.overrideWith(
            (ref) => Stream<Duration>.value(_songPlayback.position),
          ),
          playbackBufferStateProvider.overrideWith(
            (ref) => Stream<PlaybackBufferState>.value(
              const PlaybackBufferState(
                songId: 'song-1',
                bufferedPosition: Duration(minutes: 1),
              ),
            ),
          ),
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(FakeEqController.new),
          castingEnabledProvider.overrideWithValue(cast || casting != null),
          castControllerProvider.overrideWithValue(fake),
          ...extra,
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          playback ?? _songPlayback;
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: wide,
        platform: TargetPlatform.android,
        textScaler: textScaler,
        textDirection: direction,
        reduceMotion: reduceMotion,
      );
      expect(tester.takeException(), isNull);
      return container;
    }

    double cx(WidgetTester tester, Finder finder) =>
        tester.getCenter(finder).dx;
    final play = find.descendant(
      of: find.byTooltip('Pause'),
      matching: find.byType(FilledButton),
    );
    final eq = byKey('nowPlayingEqualizerButton');
    final speed = byKey('nowPlayingSpeedButton');

    testWidgets('(a) 1280x800: the cover is left of the controls, 672 px', (
      tester,
    ) async {
      await pump(tester, const Size(1280, 800));
      final cover = tester.getRect(find.byType(NowPlayingCover));
      expect(cover.right, lessThan(tester.getRect(play).left));
      expect(cover.width, closeTo(672, 2));
      expect(cover.height, closeTo(672, 2));
    }, skip: !sqliteAvailable);

    testWidgets('(a) 880x800: stacked, the controls column is 560 centred', (
      tester,
    ) async {
      await pump(tester, const Size(880, 800));
      final cover = tester.getRect(find.byType(NowPlayingCover));
      expect(cover.bottom, lessThan(tester.getRect(play).top));
      // The transport spans its column: EQ's left edge to Speed's right edge.
      final left = tester.getRect(eq).left;
      final right = tester.getRect(speed).right;
      expect((left + right) / 2, closeTo(440, 1));
      expect(right - left, closeTo(560, 1));
    }, skip: !sqliteAvailable);

    for (final rtl in <bool>[false, true]) {
      for (final size in const <Size>[Size(1280, 800), Size(880, 800)]) {
        testWidgets('(b) ${size.width.toInt()}x${size.height.toInt()} '
            '${rtl ? 'RTL ' : ''}secondary icons sit on slots 1/3/5/7', (
          tester,
        ) async {
          await pump(tester, size, direction: rtl ? TextDirection.rtl : null);
          expect(
            cx(tester, byKey('nowPlayingQueueAction')),
            closeTo(cx(tester, eq), 1),
          );
          expect(
            cx(tester, byKey('nowPlayingLikeAction')),
            closeTo(cx(tester, find.byTooltip('Previous')), 1),
          );
          expect(
            cx(tester, byKey('nowPlayingLyricsAction')),
            closeTo(cx(tester, find.byTooltip('Next')), 1),
          );
          expect(
            cx(tester, byKey('nowPlayingSettingsAction')),
            closeTo(cx(tester, speed), 1),
          );
          if (size.width == 880) {
            // Column 160..720 on 7 slots: EQ centre 24 in, Speed 24 in.
            final eqX = rtl ? 880 - 160 - 24 : 160 + 24;
            final speedX = rtl ? 160 + 24 : 880 - 160 - 24;
            expect(cx(tester, eq), closeTo(eqX, 1));
            expect(cx(tester, speed), closeTo(speedX, 1));
          }
          if (rtl) {
            expect(cx(tester, eq), greaterThan(cx(tester, speed)));
          }
        }, skip: !sqliteAvailable);
      }
    }

    testWidgets('(c) radio 1280x800: EQ, Play and Stop on slots 1/4/7', (
      tester,
    ) async {
      await pump(tester, const Size(1280, 800), playback: radio);
      // Cover 32..704, gap 64, column 768..1248 (geometry for 1280 wide).
      expect(cx(tester, eq), closeTo(768 + 24, 1));
      expect(cx(tester, find.byTooltip('Stop Radio')), closeTo(1248 - 24, 1));
      expect(cx(tester, play), closeTo(1008, 1));
    }, skip: !sqliteAvailable);

    testWidgets('(d) touch 1280x800 has no split keys and one queue button', (
      tester,
    ) async {
      await pump(tester, const Size(1280, 800));
      expect(
        find.byWidgetPredicate((w) {
          final key = w.key;
          return key is ValueKey<String> &&
              (key.value.startsWith('split-top-info-') ||
                  key.value.startsWith('split-cover-'));
        }),
        findsNothing,
      );
      expect(
        find.byIcon(Icons.queue_music_outlined).hitTestable(),
        findsOneWidget,
      );
    }, skip: !sqliteAvailable);

    // A phone song has its cast button in the action row (NP-o1); a phone
    // radio has no row and keeps the pill top-end.
    for (final size in const <Size>[Size(1280, 800), Size(390, 844)]) {
      testWidgets('(e) ${size.width.toInt()}x${size.height.toInt()}: casting '
          'glows top-end with no device name, not in the action row', (
        tester,
      ) async {
        await pump(
          tester,
          size,
          wide: size.width > 700,
          casting: session('Living Room'),
          playback: size.width > 700 ? null : radio,
        );
        final rect = tester.getRect(castAction);
        expect(rect.right, greaterThanOrEqualTo(size.width - 9));
        expect(rect.right, lessThanOrEqualTo(size.width));
        expect(rect.top, lessThan(60));
        expect(
          find.descendant(of: castAction, matching: find.byType(Text)),
          findsNothing,
        );
        expect(
          tester
              .widget<Icon>(
                find.descendant(
                  of: castAction,
                  matching: find.byKey(const ValueKey<String>('castGlowIcon')),
                ),
              )
              .shadows,
          isNotEmpty,
        );
        final row = find.byType(NowPlayingActionRow);
        expect(
          find.descendant(of: row, matching: find.byType(CastButton)),
          findsNothing,
        );
        expect(
          find.descendant(of: row, matching: find.byIcon(Icons.cast_connected)),
          findsNothing,
        );
      }, skip: !sqliteAvailable);
    }

    testWidgets('(e) idle cast with the flag on: an icon button top-end', (
      tester,
    ) async {
      await pump(tester, const Size(1280, 800), cast: true);
      expect(tester.widget<IconButton>(castAction).onPressed, isNotNull);
      expect(tester.getRect(castAction).right, greaterThanOrEqualTo(1280 - 9));
    }, skip: !sqliteAvailable);

    testWidgets('(e) RTL: the cast action is top-start', (tester) async {
      await pump(
        tester,
        const Size(1280, 800),
        casting: session('Living Room'),
        direction: TextDirection.rtl,
      );
      expect(tester.getRect(castAction).left, lessThanOrEqualTo(9));
    }, skip: !sqliteAvailable);

    testWidgets('(e) a two-member group shows no name in the cast action', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(390, 844),
        wide: false,
        playback: radio,
        casting: session('Living Room Speakers And Soundbar', members: 2),
      );
      expect(
        find.descendant(of: castAction, matching: find.byType(Text)),
        findsNothing,
      );
      expect(tester.getSize(castAction).width, lessThanOrEqualTo(48.5));
    }, skip: !sqliteAvailable);

    for (final direction in TextDirection.values) {
      testWidgets('(e) phone 390 ${direction.name}: a long device name never '
          'covers the drag handle', (tester) async {
        await pump(
          tester,
          const Size(390, 844),
          wide: false,
          playback: radio,
          casting: session('Living Room Speakers And Soundbar Upstairs'),
          direction: direction,
        );
        final pill = tester.getRect(castAction);
        final handle = tester.getRect(byKey('nowPlayingHandle'));
        expect(pill.overlaps(handle), isFalse, reason: '$pill vs $handle');
        expect(
          find.descendant(of: castAction, matching: find.byType(Text)),
          findsNothing,
        );
      }, skip: !sqliteAvailable);
    }

    testWidgets('(e) flag off: no cast action and the phone cover stays put', (
      tester,
    ) async {
      await pump(tester, const Size(390, 844), wide: false);
      expect(castAction, findsNothing);
      // The cover rect before N2a (top bar stays the 18 px handle).
      final cover = tester.getRect(find.byType(NowPlayingCover));
      expect(cover.left, closeTo(21.8, 0.1));
      // The row ends on the safe area now: the freed 16 dp raise the cover.
      // The inline page dots free 10 dp more; the cover is already at its
      // full width, so they only re-centre it (6 dp lower).
      expect(cover.top, closeTo(90.76, 0.1));
      expect(cover.right, closeTo(368.2, 0.1));
      expect(cover.bottom, closeTo(437.16, 0.1));
    }, skip: !sqliteAvailable);

    testWidgets('(e) radio the cast cannot relay: shown and disabled', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1280, 800),
        cast: true,
        playback: blockedRadio,
      );
      expect(castAction, findsOneWidget);
      expect(tester.widget<IconButton>(castAction).onPressed, isNull);
    }, skip: !sqliteAvailable);

    testWidgets('(f) the chevron sits at the start on the rail host', (
      tester,
    ) async {
      await pump(tester, const Size(1280, 800));
      expect(
        tester.getRect(find.byKey(const Key('nowPlayingCloseButton'))).left,
        lessThanOrEqualTo(9),
      );
    }, skip: !sqliteAvailable);

    testWidgets('(f) RTL: the chevron sits at the right edge', (tester) async {
      await pump(tester, const Size(1280, 800), direction: TextDirection.rtl);
      expect(
        tester.getRect(find.byKey(const Key('nowPlayingCloseButton'))).right,
        greaterThanOrEqualTo(1280 - 9),
      );
    }, skip: !sqliteAvailable);

    for (final scale in <double>[1.0, 1.3]) {
      for (final size in const <Size>[Size(1280, 800), Size(951, 669)]) {
        testWidgets('(g) the action buttons stay 48x48 at ${scale}x text, '
            '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
          await pump(tester, size, textScaler: TextScaler.linear(scale));
          for (final key in const <String>[
            'nowPlayingQueueAction',
            'nowPlayingLikeAction',
            'nowPlayingLyricsAction',
            'nowPlayingSettingsAction',
          ]) {
            // Corner-to-corner in global space: includes any FittedBox scale.
            final size =
                tester.getBottomRight(byKey(key)) -
                tester.getTopLeft(byKey(key));
            expect(size.dx, closeTo(48, 0.01), reason: key);
            expect(size.dy, closeTo(48, 0.01), reason: key);
          }
        }, skip: !sqliteAvailable);
      }
    }

    testWidgets('(h) touch 1000x900: the lyrics action swaps the cover inline, '
        'no page', (tester) async {
      await pump(
        tester,
        const Size(1000, 900),
        extra: <Override>[
          lyricsProvider.overrideWith(
            (ref, songId) async => const LyricsResolution(
              lyrics: LyricsList(value: 'First line\nSecond line'),
              source: LyricsSource.serverPlain,
            ),
          ),
        ],
      );
      await tester.tap(byKey('nowPlayingLyricsAction'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        find.descendant(
          of: byKey('nowPlayingArtLyricsSwitcher'),
          matching: find.byType(PlaybackLyricsContent),
        ),
        findsOneWidget,
      );
      expect(find.byType(AppBar), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('(i) an empty queue: swipe-up opens the queue, no throw', (
      tester,
    ) async {
      final container = await pump(
        tester,
        const Size(1280, 800),
        playback: _songPlayback.copyWith(queueSongIds: const <String>[]),
      );
      await tester.fling(
        find.text('Midnight Drive').first,
        const Offset(0, -400),
        1000,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
    }, skip: !sqliteAvailable);

    testWidgets('(j) reduced motion at 1280x800: the art switcher, no timers', (
      tester,
    ) async {
      await pump(tester, const Size(1280, 800), reduceMotion: true);
      expect(byKey('nowPlayingArtLyricsSwitcher'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);
  });

  // A3: the desktop gate stays where N0 put it (green on the base): split needs
  // textScaler.scale(600) + 45 of height; touch never reaches it.
  // N2b: Cover First (opt-in layout). Red until the bodies land (phase 3).
  group('N2b Cover First', () {
    const item = MediaItem(
      id: 'song-1',
      title: 'Midnight Drive',
      artist: 'The Night Owls',
      album: 'City Lights',
    );
    const song = SongsTableData(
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
    final radio = _songPlayback.copyWith(
      radioStation: const RadioStationMetadata(
        stationId: 'radio-1',
        stationName: 'Night Drive FM',
        streamUrl: 'https://example.com/radio',
      ),
    );
    Finder byKey(String key) => find.byKey(ValueKey<String>(key));
    final band = byKey('nowPlayingCoverFirstBand');
    final castAction = byKey('nowPlayingCastAction');

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      String layout = 'coverFirst',
      PlaybackSnapshot? playback,
      bool wide = false,
      bool compactWideLandscape = false,
      bool desktop = false,
      bool cast = false,
      TextScaler? textScaler,
      TextDirection? direction,
      VoidCallback? onShowQueue,
      VoidCallback? onCollapse,
      bool casting = false,
      double bottomPadding = 0,
      List<Override> extra = const <Override>[],
    }) async {
      setAdaptiveTestViewport(tester, size);
      if (bottomPadding > 0) {
        tester.view.viewPadding = FakeViewPadding(bottom: bottomPadding);
        tester.view.padding = FakeViewPadding(bottom: bottomPadding);
        addTearDown(tester.view.resetViewPadding);
        addTearDown(tester.view.resetPadding);
      }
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
      final container = _createContainer(
        overrides: <Override>[
          currentMediaItemProvider.overrideWithValue(const AsyncData(item)),
          songByIdProvider.overrideWith(
            (ref, id) => Stream<SongsTableData?>.value(song),
          ),
          playbackPositionProvider.overrideWith(
            (ref) => Stream<Duration>.value(_songPlayback.position),
          ),
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(FakeEqController.new),
          castingEnabledProvider.overrideWithValue(cast),
          castControllerProvider.overrideWithValue(fake),
          ...extra,
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          playback ?? _songPlayback;
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateNowPlayingLayout(layout);
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: wide,
        compactWideLandscapeMode: compactWideLandscape,
        desktopRuntime: desktop,
        platform: desktop ? TargetPlatform.linux : TargetPlatform.android,
        textScaler: textScaler,
        textDirection: direction,
        onShowQueue: onShowQueue,
        onCollapse: onCollapse ?? _noopCollapse,
      );
      expect(tester.takeException(), isNull);
      return container;
    }

    final actionKeys = <String>[
      'nowPlayingQueueAction',
      'nowPlayingLikeAction',
      'nowPlayingLyricsAction',
      'nowPlayingSettingsAction',
    ];

    for (final (size, scale) in <(Size, double)>[
      (const Size(390, 844), 1.0),
      (const Size(320, 568), 1.0),
      (const Size(430, 932), 1.0),
      (const Size(320, 568), 2.0),
    ]) {
      testWidgets('(a) phone ${size.width.toInt()}x${size.height.toInt()} '
          'x$scale: edge-to-edge band, handle, no overflow', (tester) async {
        await pump(tester, size, textScaler: TextScaler.linear(scale));
        final bandRect = tester.getRect(band);
        expect(bandRect.left, 0);
        expect(bandRect.width, size.width);
        expect(bandRect.top, lessThanOrEqualTo(0));
        expect(byKey('nowPlayingHandle'), findsOneWidget);
        for (final key in actionKeys) {
          expect(byKey(key).hitTestable(), findsOneWidget, reason: key);
        }
        expect(find.byTooltip('Pause').hitTestable(), findsOneWidget);
        expect(
          find.ancestor(
            of: find.byType(CoverArtImage),
            matching: find.byWidgetPredicate(
              (w) => w is ClipRRect && w.borderRadius != BorderRadius.zero,
            ),
          ),
          findsNothing,
        );
      }, skip: !sqliteAvailable);
    }

    testWidgets('(b) phone, flag on: cast in the row, order, centred', (
      tester,
    ) async {
      await pump(tester, const Size(390, 844), cast: true);
      expect(castAction, findsNothing);
      final row = find.byType(NowPlayingActionRow);
      final cast = find.descendant(of: row, matching: find.byType(CastButton));
      expect(cast, findsOneWidget);
      // Cast, Queue, Like, Lyrics, Settings.
      final xs = <double>[
        tester.getCenter(cast).dx,
        for (final k in actionKeys) tester.getCenter(byKey(k)).dx,
      ];
      for (var i = 1; i < xs.length; i++) {
        expect(xs[i], greaterThan(xs[i - 1]));
      }
      expect(tester.getCenter(row).dx, closeTo(195, 1));
    }, skip: !sqliteAvailable);

    testWidgets('(b) phone casting: glowing cast icon, no device name', (
      tester,
    ) async {
      await pump(tester, const Size(390, 844), cast: true, casting: true);
      expect(find.text('Living Room'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(NowPlayingActionRow),
          matching: find.byKey(const ValueKey<String>('castGlowIcon')),
        ),
        findsOneWidget,
      );
      expect(
        tester.getSize(find.byType(NowPlayingActionRow)).height,
        tester.getSize(byKey('nowPlayingQueueAction')).height,
      );
    }, skip: !sqliteAvailable);

    testWidgets('(c) phone radio, flag on: cast top-end, no action row', (
      tester,
    ) async {
      await pump(tester, const Size(390, 844), cast: true, playback: radio);
      expect(find.byType(NowPlayingActionRow), findsNothing);
      expect(castAction, findsOneWidget);
      expect(tester.getRect(castAction).right, greaterThan(390 - 20));
      expect(tester.getRect(band).width, 390);
    }, skip: !sqliteAvailable);

    for (final rtl in const <bool>[false, true]) {
      testWidgets('(d) tablet 1280x800${rtl ? ' RTL' : ''}: side form, 5 '
          'actions on 0/2/3/4/6', (tester) async {
        await pump(
          tester,
          const Size(1280, 800),
          wide: true,
          cast: true,
          direction: rtl ? TextDirection.rtl : null,
        );
        final b = tester.getRect(band);
        expect(b.left, rtl ? 640 : 0);
        expect(b.width, greaterThanOrEqualTo(640));
        final titleX = tester.getCenter(find.text('Midnight Drive')).dx;
        expect(rtl ? titleX < 640 : titleX > 640, isTrue);
        expect(
          tester.getCenter(byKey('nowPlayingHandle')).dx,
          closeTo(rtl ? 960 : 320, 1),
        );
        double cx(Finder f) => tester.getCenter(f).dx;
        final castX = cx(
          find.descendant(
            of: find.byType(NowPlayingActionRow),
            matching: find.byType(CastButton),
          ),
        );
        expect(castX, closeTo(cx(byKey('nowPlayingEqualizerButton')), 1));
        // Visual order, mirrored under RTL.
        final order = <double>[
          castX,
          for (final k in const [
            'nowPlayingQueueAction',
            'nowPlayingLikeAction',
            'nowPlayingLyricsAction',
          ])
            cx(byKey(k)),
        ];
        for (var i = 1; i < order.length; i++) {
          expect(
            rtl ? order[i] < order[i - 1] : order[i] > order[i - 1],
            isTrue,
            reason: 'step $i',
          );
        }
        // Cast first on slot 1 (under Equalizer), Settings on slot 7 (under
        // Speed), Queue, Like, Lyrics between (owner 2026-12-11).
        expect(
          cx(byKey('nowPlayingSettingsAction')),
          closeTo(cx(byKey('nowPlayingSpeedButton')), 1),
        );
      }, skip: !sqliteAvailable);
    }

    testWidgets('1000x801 with a bottom inset: top bar and body agree on '
        'the side form', (tester) async {
      // 1000x801 alone is a stack; the 40 dp inset makes the body 1000x761.
      await pump(tester, const Size(1000, 801), wide: true, bottomPadding: 40);
      final b = tester.getRect(band);
      expect(b.left, 0);
      expect(b.width, 500);
      expect(tester.getCenter(byKey('nowPlayingHandle')).dx, closeTo(250, 1));
    }, skip: !sqliteAvailable);

    for (final size in const <Size>[Size(834, 1100), Size(880, 800)]) {
      testWidgets('(e) tablet ${size.width.toInt()}x${size.height.toInt()}: '
          'stack, band full width at the top, sized by the controls', (
        tester,
      ) async {
        await pump(tester, size, wide: true);
        final b = tester.getRect(band);
        expect(b.top, 0);
        expect(b.left, 0);
        expect(b.width, size.width);
        // The controls are pinned 24 dp above the bottom; the label is their
        // first child, so its top is the controls' top.
        final controls =
            size.height - 24 - tester.getTopLeft(find.text('Now Playing')).dy;
        expect(
          b.height,
          closeTo(
            nowPlayingCoverFirstBand(
              page: size,
              controls: controls,
              tablet: true,
            ),
            2,
          ),
        );
      }, skip: !sqliteAvailable);
    }

    for (final size in const <Size>[Size(834, 1100), Size(1280, 800)]) {
      testWidgets('(f) ${size.width.toInt()}x${size.height.toInt()}: fling up '
          'opens the queue once', (tester) async {
        var queue = 0;
        var collapsed = 0;
        await pump(
          tester,
          size,
          wide: true,
          onShowQueue: () => queue++,
          onCollapse: () => collapsed++,
        );
        expect(band, findsOneWidget);
        await tester.fling(find.byTooltip('Pause'), const Offset(0, -200), 800);
        await tester.pumpAndSettle();
        expect(queue, 1);
        expect(collapsed, 0);
        await tester.fling(find.byTooltip('Pause'), const Offset(0, 200), 800);
        await tester.pumpAndSettle();
        expect(collapsed, 1);
      }, skip: !sqliteAvailable);
    }

    testWidgets('(g) desktop runtime renders Classic', (tester) async {
      await pump(tester, const Size(1280, 800), wide: true, desktop: true);
      expect(band, findsNothing);
      expect(
        find.byWidgetPredicate((w) {
          final key = w.key;
          return key is ValueKey<String> &&
              key.value.startsWith('split-cover-');
        }),
        findsOneWidget,
      );
    }, skip: !sqliteAvailable);

    testWidgets('(g) compact-wide landscape keeps its own tree', (
      tester,
    ) async {
      await pump(tester, const Size(800, 360), compactWideLandscape: true);
      expect(band, findsNothing);
      expect(byKey('compactWideNowPlayingArtLyricsSwitcher'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(h) stored "upNext" renders Classic', (tester) async {
      await pump(tester, const Size(390, 844), layout: 'upNext');
      expect(band, findsNothing);
      // Classic's framed cover, not an edge-to-edge one.
      expect(tester.getSize(find.byType(NowPlayingCover)).width, lessThan(390));
    }, skip: !sqliteAvailable);

    // An unknown stored value falls back to the 1.6 default, Cover First.
    testWidgets('(h) stored "garbage" renders Cover First', (tester) async {
      await pump(tester, const Size(390, 844), layout: 'garbage');
      expect(band, findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(i) lyrics swap inside the band, clear of the controls', (
      tester,
    ) async {
      await pump(tester, const Size(390, 844));
      await tester.tap(byKey('nowPlayingLyricsAction'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 2));
      final lyrics = find.byWidgetPredicate((w) {
        final key = w.key;
        return key is ValueKey<String> &&
            key.value.startsWith('inline-lyrics-');
      });
      expect(find.descendant(of: band, matching: lyrics), findsOneWidget);
      final lyricsRect = tester.getRect(lyrics);
      final bandRect = tester.getRect(band);
      expect(lyricsRect.top, greaterThanOrEqualTo(18));
      expect(lyricsRect.bottom, lessThanOrEqualTo(bandRect.bottom - 56 + 1));
    }, skip: !sqliteAvailable);

    // LY1: the lyrics fill the space above the title block (not a square),
    // ending 12 dp above it, with a 17% alpha-mask fade at both ends.
    final syncedLyrics = lyricsProvider.overrideWith(
      (ref, songId) async => LyricsResolution(
        lyrics: LyricsList(
          structuredLyrics: <StructuredLyrics>[
            StructuredLyrics(
              synced: true,
              line: List<LyricLine>.generate(
                16,
                (i) => LyricLine(start: i * 4000, value: 'Invented line $i'),
              ),
            ),
          ],
        ),
        source: LyricsSource.serverSynced,
      ),
    );
    final plainLyrics = lyricsProvider.overrideWith(
      (ref, songId) async => LyricsResolution(
        lyrics: LyricsList(
          value: List<String>.generate(40, (i) => 'Plain line $i').join('\n'),
        ),
        source: LyricsSource.serverPlain,
      ),
    );
    final inlineLyrics = find.byWidgetPredicate((w) {
      final key = w.key;
      return key is ValueKey<String> && key.value.startsWith('inline-lyrics-');
    });
    Future<void> openLyrics(WidgetTester tester) async {
      await tester.tap(byKey('nowPlayingLyricsAction'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 2));
    }

    for (final (layout, size, scale, plain)
        in const <(String, Size, double, bool)>[
          ('coverFirst', Size(390, 844), 1.0, false),
          ('coverFirst', Size(320, 568), 1.0, false),
          ('coverFirst', Size(390, 844), 2.0, false),
          ('coverFirst', Size(390, 844), 1.0, true),
          ('classic', Size(390, 844), 2.0, false),
          ('upNext', Size(390, 844), 2.0, false),
          ('justTheMusic', Size(390, 844), 2.0, false),
          ('classic', Size(390, 844), 1.0, false),
          ('classic', Size(320, 568), 1.0, false),
          ('upNext', Size(390, 844), 1.0, false),
          ('justTheMusic', Size(390, 844), 1.0, false),
          ('justTheMusic', Size(320, 568), 1.0, false),
        ]) {
      testWidgets('LY1 $layout ${size.width.toInt()}x${size.height.toInt()} '
          'x$scale${plain ? ' plain' : ''}: lyrics end 12 dp above the title '
          'and reach the top', (tester) async {
        await pump(
          tester,
          size,
          layout: layout,
          textScaler: TextScaler.linear(scale),
          extra: <Override>[plain ? plainLyrics : syncedLyrics],
        );
        final titleTop = tester.getRect(find.text('Midnight Drive').first).top;
        await openLyrics(tester);
        final rect = tester.getRect(inlineLyrics);
        expect(rect.bottom, lessThanOrEqualTo(titleTop - 12 + 0.5));
        // Fills the band: within a few dp of the 12 dp gap.
        expect(rect.bottom, greaterThan(titleTop - 12 - 24));
        // Reaches the top of the body (drag handle strip is 18 dp).
        expect(rect.top, lessThanOrEqualTo(24));
        // Taller than the old square (side <= width - 48) wherever the
        // screen has the room.
        if (size.height > 800 && scale == 1 && layout != 'upNext') {
          expect(rect.height, greaterThan(size.width - 48 + 60));
        }
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    testWidgets(
      'LY1 the fade is the 17% rule (literal stops, 96 px stage cap)',
      (tester) async {
        expect(lyricsFadeGradient(600).stops, <double>[0, 0.17, 0.83, 1]);
        // A pane too short to fade does not fade.
        expect(lyricsFadeGradient(40).stops, <double>[0, 0, 1, 1]);
        // The stage caps the fade at 96 px: 880 px tall -> 96/880, not 17%.
        final stage = lyricsFadeGradient(880, maxFadePx: lyricsStageFadeMaxPx);
        expect(stage.stops![1], closeTo(96 / 880, 1e-9));
        expect(stage.stops![2], closeTo(1 - 96 / 880, 1e-9));
        // Shorter than the cap allows: the 17% share wins.
        expect(
          lyricsFadeGradient(400, maxFadePx: lyricsStageFadeMaxPx).stops![1],
          0.17,
        );
      },
    );

    for (final (layout, size) in const <(String, Size)>[
      ('coverFirst', Size(390, 844)),
      ('classic', Size(390, 844)),
      ('upNext', Size(390, 844)),
      ('justTheMusic', Size(390, 844)),
      ('classic', Size(834, 1194)),
      ('upNext', Size(834, 1194)),
      ('justTheMusic', Size(834, 1194)),
      ('classic', Size(1280, 800)),
      ('upNext', Size(1280, 800)),
      ('justTheMusic', Size(1280, 800)),
    ]) {
      testWidgets('LY1 $layout ${size.width.toInt()}x${size.height.toInt()}: '
          'the lyrics carry the shared alpha mask', (tester) async {
        await pump(
          tester,
          size,
          layout: layout,
          wide: size.width > 700,
          extra: <Override>[syncedLyrics],
        );
        final titleTop = tester.getRect(find.text('Midnight Drive').first).top;
        await openLyrics(tester);
        // 1280 wide touch makes lyrics a mode (the stage look, same mask);
        // the 834 slot sits above the title block.
        final lyrics = find.byWidgetPredicate((w) {
          final key = w.key;
          return key is ValueKey<String> &&
              (key.value.startsWith('inline-lyrics-') ||
                  key.value.startsWith('stage-lyrics-'));
        });
        expect(lyrics, findsOneWidget);
        if (size.width < 1200) {
          expect(tester.getRect(lyrics).bottom, lessThan(titleTop + 0.5));
        }
        final mask = find.descendant(
          of: lyrics,
          matching: find.byType(ShaderMask),
        );
        expect(mask, findsOneWidget);
        expect(tester.widget<ShaderMask>(mask).blendMode, BlendMode.dstIn);
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    testWidgets('LY1 Cover First casting golden 390x844', (tester) async {
      await pump(
        tester,
        const Size(390, 844),
        cast: true,
        casting: true,
        extra: <Override>[syncedLyrics],
      );
      await openLyrics(tester);
      await expectLater(
        find.byType(NowPlayingScreen),
        matchesGoldenFile(
          'goldens/now_playing_cover_first_lyrics_casting_390x844.png',
        ),
      );
    }, skip: !sqliteAvailable);

    testWidgets('LY1 casting: the chip stays visible and tappable under the '
        'band, the band stops above the title', (tester) async {
      await pump(
        tester,
        const Size(390, 844),
        layout: 'classic',
        cast: true,
        casting: true,
        extra: <Override>[syncedLyrics],
      );
      await openLyrics(tester);
      final chip = find.byType(NowPlayingInfoChip);
      expect(chip, findsOneWidget);
      final titleTop = tester.getRect(find.text('Midnight Drive').first).top;
      expect(tester.getRect(inlineLyrics).bottom, lessThanOrEqualTo(titleTop));
      expect(tester.getRect(chip).top, greaterThanOrEqualTo(titleTop));
      expect(tester.getRect(chip).bottom, lessThanOrEqualTo(844));
      expect(chip.hitTestable(), findsOneWidget);
    }, skip: !sqliteAvailable);

    for (final (size, wide) in const <(Size, bool)>[
      (Size(390, 844), false),
      (Size(834, 1100), true),
    ]) {
      testWidgets(
        'LY1 Cover First casting with lyrics open ${size.width.toInt()}: '
        'the cast control is tappable',
        (tester) async {
          await pump(
            tester,
            size,
            wide: wide,
            cast: true,
            casting: true,
            extra: <Override>[syncedLyrics],
          );
          await openLyrics(tester);
          final cast = find.byType(CastButton);
          expect(cast, findsOneWidget);
          expect(cast.hitTestable(), findsOneWidget);
        },
        skip: !sqliteAvailable,
      );
    }

    // 1180 wide: below 1200 lyrics stay the inline swap (N4 makes them a mode
    // from 1200 up).
    testWidgets('(i2) side form lyrics do not reserve a stack overlap', (
      tester,
    ) async {
      await pump(tester, const Size(1180, 800), wide: true);
      await tester.tap(byKey('nowPlayingLyricsAction'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 2));
      final lyrics = find.byWidgetPredicate((w) {
        final key = w.key;
        return key is ValueKey<String> &&
            key.value.startsWith('inline-lyrics-');
      });
      final bandRect = tester.getRect(band);
      expect(
        tester.getSize(lyrics).height,
        closeTo(bandRect.height - 18 - 12, 1),
      );
    }, skip: !sqliteAvailable);

    for (final size in const <Size>[Size(320, 568), Size(844, 390)]) {
      testWidgets('(k) ${size.width.toInt()}x${size.height.toInt()} x2.0: '
          'at least the art floor shows above the controls', (tester) async {
        await pump(tester, size, textScaler: const TextScaler.linear(2));
        final controls = find.byWidgetPredicate(
          (w) => w is LayoutId && w.id == 'controls',
        );
        if (size.width > size.height &&
            (band.evaluate().isEmpty || controls.evaluate().isEmpty)) {
          return; // Cover First does not apply to the landscape phone.
        }
        expect(band, findsOneWidget);
        expect(controls, findsOneWidget);
        expect(
          tester.getTopLeft(controls).dy - tester.getRect(band).top,
          greaterThanOrEqualTo(NowPlayingPhoneLayout.artFloorMin - 0.5),
        );
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    for (final (size, wide) in const <(Size, bool)>[
      (Size(390, 844), false),
      (Size(1280, 800), true),
      (Size(834, 1100), true),
    ]) {
      testWidgets(
        'no info chip at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          await pump(tester, size, wide: wide, cast: true);
          expect(band, findsOneWidget);
          expect(find.byType(NowPlayingInfoChip), findsNothing);
          expect(find.byType(CastNextTrackHint), findsNothing);
        },
        skip: !sqliteAvailable,
      );
    }

    testWidgets('classic stored still shows the info chip', (tester) async {
      await pump(tester, const Size(390, 844), layout: 'classic');
      expect(find.byType(NowPlayingInfoChip), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('a long press on the title opens Track Info', (tester) async {
      await pump(tester, const Size(390, 844));
      expect(find.byType(MediaInfoView), findsNothing);
      await tester.longPress(find.text('Midnight Drive'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(MediaInfoView), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(j) classic stored: no Cover First band', (tester) async {
      await pump(tester, const Size(390, 844), layout: 'classic');
      expect(band, findsNothing);
    }, skip: !sqliteAvailable);

    Future<void> coverFirstGolden(
      WidgetTester tester,
      String name,
      Size size, {
      PlaybackSnapshot? playback,
      bool wide = false,
      bool cast = false,
      bool casting = false,
    }) async {
      await pump(
        tester,
        size,
        playback: playback,
        wide: wide,
        cast: cast,
        casting: casting,
      );
      await expectLater(
        find.byType(NowPlayingScreen),
        matchesGoldenFile('goldens/$name.png'),
      );
    }

    testWidgets('golden phone 390x844', (tester) async {
      await coverFirstGolden(
        tester,
        'now_playing_cover_first_phone_390x844',
        const Size(390, 844),
      );
    }, skip: !sqliteAvailable);

    testWidgets('golden phone 390x844 casting', (tester) async {
      await coverFirstGolden(
        tester,
        'now_playing_cover_first_phone_390x844_casting',
        const Size(390, 844),
        cast: true,
        casting: true,
      );
    }, skip: !sqliteAvailable);

    testWidgets('golden phone 390x844 radio', (tester) async {
      await coverFirstGolden(
        tester,
        'now_playing_cover_first_phone_390x844_radio',
        const Size(390, 844),
        playback: radio,
        cast: true,
      );
    }, skip: !sqliteAvailable);

    testWidgets('golden tablet 1280x800', (tester) async {
      await coverFirstGolden(
        tester,
        'now_playing_cover_first_1280x800',
        const Size(1280, 800),
        wide: true,
        cast: true,
      );
    }, skip: !sqliteAvailable);

    testWidgets('golden tablet 834x1100', (tester) async {
      await coverFirstGolden(
        tester,
        'now_playing_cover_first_834x1100',
        const Size(834, 1100),
        wide: true,
        cast: true,
      );
    }, skip: !sqliteAvailable);
  });

  group('N2c Up Next', () {
    const item = MediaItem(
      id: 'song-2',
      title: 'Midnight Drive',
      artist: 'The Night Owls',
      album: 'City Lights',
    );
    // The playing song; every other row is 'Track song-N' by 'Row Artist', and
    // song-4 has no duration.
    SongsTableData songFor(String id) => id == 'song-2'
        ? const SongsTableData(
            id: 'song-2',
            title: 'Midnight Drive',
            artistName: 'The Night Owls',
            albumName: 'City Lights',
            suffix: 'flac',
            bitRate: 900,
            duration: 210,
            isProvisional: false,
            isExternal: false,
          )
        : SongsTableData(
            id: id,
            title: 'Track $id',
            artistName: 'Row Artist',
            albumName: 'Row Album',
            duration: id == 'song-4' ? null : 180,
            isProvisional: false,
            isExternal: false,
          );
    PlaybackSnapshot playbackAt(
      int current, {
      int length = 5,
      AudioServiceRepeatMode repeat = AudioServiceRepeatMode.none,
      bool pending = false,
    }) => _songPlayback.copyWith(
      queueSongIds: <String>[for (var i = 1; i <= length; i++) 'song-$i'],
      currentSongId: 'song-${current + 1}',
      currentIndex: current,
      repeatMode: repeat,
      isLoading: pending,
      hasPendingLogicalQueue: pending,
      loadingSongId: pending ? 'song-${current + 1}' : null,
    );
    final radio = _songPlayback.copyWith(
      radioStation: const RadioStationMetadata(
        stationId: 'radio-1',
        stationName: 'Night Drive FM',
        streamUrl: 'https://example.com/radio',
      ),
    );
    Finder byKey(String key) => find.byKey(ValueKey<String>(key));
    final rowsAny = find.byWidgetPredicate((w) {
      final key = w.key;
      return key is ValueKey<String> &&
          key.value.startsWith('nowPlayingUpNextRow-');
    });
    int visibleRows() => rowsAny.hitTestable().evaluate().length;
    Finder row(int i) => byKey('nowPlayingUpNextRow-$i');
    final header = find.text('Up Next');
    final queueButton = byKey('nowPlayingUpNextQueueButton');
    final castAction = byKey('nowPlayingCastAction');
    final play = find.descendant(
      of: find.byTooltip('Pause'),
      matching: find.byType(FilledButton),
    );
    final actionKeys = <String>[
      'nowPlayingQueueAction',
      'nowPlayingLikeAction',
      'nowPlayingLyricsAction',
      'nowPlayingSettingsAction',
    ];

    Future<({ProviderContainer container, _UpNextQueueSpy spy})> pump(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot? playback,
      String layout = 'upNext',
      bool wide = false,
      bool desktop = false,
      bool compactWide = false,
      bool cast = false,
      bool casting = false,
      TextScaler? textScaler,
      VoidCallback? onShowQueue,
      bool reduceMotion = false,
      Brightness brightness = Brightness.light,
      ({String title, String artist})? playing,
    }) async {
      // A second pump in one test unmounts the first tree; let Riverpod's
      // dispose timer fire before the test ends.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 1));
      setAdaptiveTestViewport(tester, size);
      final snapshot = playback ?? playbackAt(1);
      final spy = _UpNextQueueSpy(snapshot.queueSongIds);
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
      final container = _createContainer(
        overrides: <Override>[
          currentMediaItemProvider.overrideWithValue(const AsyncData(item)),
          songByIdProvider.overrideWith(
            (ref, id) => Stream<SongsTableData?>.value(
              playing != null && id == 'song-2'
                  ? songFor(id).copyWith(
                      title: playing.title,
                      artistName: Value(playing.artist),
                    )
                  : songFor(id),
            ),
          ),
          queueProvider.overrideWith(() => spy),
          playbackPositionProvider.overrideWith(
            (ref) => Stream<Duration>.value(_songPlayback.position),
          ),
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(FakeEqController.new),
          castingEnabledProvider.overrideWithValue(cast || casting),
          castControllerProvider.overrideWithValue(fake),
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state = snapshot;
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateNowPlayingLayout(layout);
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: wide,
        compactWideLandscapeMode: compactWide,
        desktopRuntime: desktop,
        platform: desktop ? TargetPlatform.linux : TargetPlatform.android,
        textScaler: textScaler,
        onShowQueue: onShowQueue,
        reduceMotion: reduceMotion,
        brightness: brightness,
      );
      expect(tester.takeException(), isNull);
      return (container: container, spy: spy);
    }

    double headerTop(WidgetTester tester) => tester.getTopLeft(header.first).dy;
    double coverHeight(WidgetTester tester) =>
        tester.getSize(find.byType(NowPlayingCover)).height;

    // The phone peek is 12 + 48 (header) + n rows + 8 tall (N2c brief), 14 under
    // the action row (NP-o1); a body under 700 gets the header alone.
    int expectedPhoneRows(WidgetTester tester, double classicCoverHeight) {
      if (tester.getSize(find.byType(NowPlayingScreen)).height - 18 < 700) {
        return 0;
      }
      final context = tester.element(find.byType(NowPlayingScreen));
      final rowHeight = nowPlayingUpNextRowHeight(context, compact: true);
      for (final n in <int>[2, 1]) {
        final peek = 12 + 48 + n * rowHeight + 8 + 14;
        if (classicCoverHeight - peek >= NowPlayingPhoneLayout.artFloorMin) {
          return n;
        }
      }
      return 0;
    }

    void expectChromeHittable() {
      expect(play.hitTestable(), findsOneWidget);
      for (final key in actionKeys) {
        expect(byKey(key).hitTestable(), findsOneWidget, reason: key);
      }
    }

    // NP-fix2: real devices have status/nav bar insets, which cost the cover
    // the room for the second row; the common phones keep two at all of them.
    for (final (size, scale, inset) in <(Size, double, (double, double))>[
      for (final size in const <Size>[
        Size(390, 844),
        Size(393, 852),
        Size(412, 915),
        Size(430, 932),
      ])
        for (final inset in const <(double, double)>[
          (0, 0),
          (0, 34),
          (24, 48),
          (52, 32),
        ])
          (size, 1.0, inset),
      (const Size(360, 700), 1.0, (0.0, 0.0)),
      (const Size(360, 640), 1.0, (0.0, 0.0)),
      (const Size(320, 568), 1.0, (0.0, 0.0)),
      (const Size(320, 568), 2.0, (0.0, 0.0)),
    ]) {
      testWidgets('(a) phone ${size.width.toInt()}x${size.height.toInt()} '
          'x$scale insets ${inset.$1.toInt()}/${inset.$2.toInt()}: Classic '
          'plus the rows the cover can spare', (tester) async {
        final textScaler = TextScaler.linear(scale);
        tester.view.padding = FakeViewPadding(top: inset.$1, bottom: inset.$2);
        tester.view.viewPadding = FakeViewPadding(
          top: inset.$1,
          bottom: inset.$2,
        );
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        // Baseline: the same screen as Classic, no peek anywhere.
        await pump(tester, size, layout: 'classic', textScaler: textScaler);
        expect(header, findsNothing);
        expect(rowsAny, findsNothing);
        expect(find.textContaining('City Lights'), findsWidgets);
        expectChromeHittable();
        final classicCover = coverHeight(tester);
        final expected = expectedPhoneRows(tester, classicCover);
        if (size.width >= 390) {
          expect(expected, 2, reason: 'a normal phone has room for two rows');
        }
        if (scale == 2.0) {
          expect(expected, lessThan(2), reason: 'x2.0 degrades to 1 or 0');
        }

        await pump(tester, size, textScaler: textScaler);
        expect(visibleRows(), expected);
        if (size.width >= 390) expect(visibleRows(), 2);
        for (var i = 2; i < 2 + expected; i++) {
          expect(row(i).hitTestable(), findsOneWidget, reason: 'row $i');
        }
        expect(row(2 + expected), findsNothing);
        // Below the action row, in order; with no row to spare the header
        // stays alone and still opens the queue.
        expect(header.hitTestable(), findsOneWidget);
        expect(queueButton.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(byKey('nowPlayingQueueAction')).bottom,
          lessThanOrEqualTo(headerTop(tester)),
        );
        if (expected > 0) {
          expect(headerTop(tester), lessThan(tester.getTopLeft(row(2)).dy));
        }
        // Classic's framed cover, floored at the art floor, and the album
        // line survives (the peek never re-tiers the phone layout).
        final cover = tester.widget<NowPlayingCover>(
          find.byType(NowPlayingCover),
        );
        expect(cover.ignoreArtShape, isFalse);
        expect(
          coverHeight(tester),
          greaterThanOrEqualTo(NowPlayingPhoneLayout.artFloorMin),
        );
        expect(find.textContaining('City Lights'), findsWidgets);
        expectChromeHittable();
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    testWidgets('(a) 390x844 (NPW1 P1): a large cover, the album on its own '
        'line, two rows, no info chip', (tester) async {
      // A real phone loses the status and gesture bars.
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
      tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 24);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      await pump(tester, const Size(390, 844));
      expect(find.textContaining('City Lights'), findsWidgets);
      expect(coverHeight(tester), closeTo(296, 8));
      expect(visibleRows(), 2);
      expect(find.byType(NowPlayingInfoChip), findsNothing);
      // Hold the title for Track Info.
      await tester.longPress(find.text('Midnight Drive'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(MediaInfoView), findsOneWidget);
    }, skip: !sqliteAvailable);

    for (final (name, size, minCover, rows)
        in const <(String, Size, double, int)>[
          ('412x915', Size(412, 915), 280.0, 2),
        ]) {
      testWidgets('(a2) $name: a large cover and $rows rows, no overflow', (
        tester,
      ) async {
        await pump(tester, size);
        expect(coverHeight(tester), greaterThanOrEqualTo(minCover));
        expect(visibleRows(), rows);
        expect(find.byType(NowPlayingInfoChip), findsNothing);
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    testWidgets('(a3) casting or connecting keeps the info block, an idle '
        'player has none', (tester) async {
      await pump(tester, const Size(390, 844), cast: true, casting: true);
      expect(find.byType(NowPlayingInfoChip), findsOneWidget);
      expect(find.byType(CastButton), findsWidgets);
      expect(tester.takeException(), isNull);
      await pump(tester, const Size(390, 844), cast: true);
      expect(find.byType(NowPlayingInfoChip), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('(b) tapping row 3 plays queue index 3', (tester) async {
      final h = await pump(tester, const Size(390, 844));
      expect(h.spy.played, isEmpty);
      await tester.tap(row(3));
      await tester.pump();
      expect(h.spy.played, [3]);
    }, skip: !sqliteAvailable);

    testWidgets('(c) end of queue: "Nothing Up Next", same panel height; '
        'repeat all, group and the last upcoming row', (tester) async {
      final h = await pump(tester, const Size(390, 844));
      final top = headerTop(tester);
      final cover = coverHeight(tester);
      expect(find.text('Nothing Up Next'), findsNothing);

      Future<void> show(PlaybackSnapshot snapshot) async {
        emitNowPlayingPlayback(h.container, snapshot);
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        // The outgoing cover leaves after the 240 ms skip clock.
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull);
        // One panel height whatever the queue holds.
        expect(headerTop(tester), closeTo(top, 0.5));
        expect(coverHeight(tester), closeTo(cover, 0.5));
        expect(queueButton.hitTestable(), findsOneWidget);
      }

      // One song left: its row, the panel as tall as before.
      await show(playbackAt(3));
      expect(row(4).hitTestable(), findsOneWidget);
      expect(row(5), findsNothing);
      expect(find.text('Nothing Up Next'), findsNothing);

      await show(playbackAt(4));
      expect(find.text('Nothing Up Next'), findsOneWidget);
      expect(rowsAny, findsNothing);

      await show(playbackAt(4, repeat: AudioServiceRepeatMode.all));
      expect(row(0).hitTestable(), findsOneWidget);
      expect(row(1).hitTestable(), findsOneWidget);
      expect(find.text('Nothing Up Next'), findsNothing);

      // Group repeat loops the queue like repeat all.
      await show(playbackAt(4, repeat: AudioServiceRepeatMode.group));
      expect(row(0).hitTestable(), findsOneWidget);
      expect(row(1).hitTestable(), findsOneWidget);

      // Repeat one still shows the next queue items.
      await show(playbackAt(1, repeat: AudioServiceRepeatMode.one));
      expect(row(2).hitTestable(), findsOneWidget);
      expect(row(3).hitTestable(), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(d) the header Queue button calls onShowQueue once', (
      tester,
    ) async {
      var calls = 0;
      await pump(tester, const Size(390, 844), onShowQueue: () => calls++);
      expect(queueButton.hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: queueButton, matching: find.text('Queue')),
        findsOneWidget,
      );
      expect(tester.getSize(queueButton).height, greaterThanOrEqualTo(48));
      await tester.tap(queueButton);
      await tester.pump();
      expect(calls, 1);
    }, skip: !sqliteAvailable);

    testWidgets('(d2) the header is a semantics header', (tester) async {
      final handle = tester.ensureSemantics();
      await pump(tester, const Size(390, 844));
      expect(header, findsOneWidget, reason: 'the Up Next header');
      expect(
        tester.getSemantics(header),
        matchesSemantics(label: 'Up Next', isHeader: true),
      );
      handle.dispose();
    }, skip: !sqliteAvailable);

    testWidgets('(f) radio: no peek, the Classic tree', (tester) async {
      await pump(tester, const Size(390, 844), playback: radio);
      expect(queueButton, findsNothing);
      expect(header, findsNothing);
      expect(find.text('Nothing Up Next'), findsNothing);
      expect(rowsAny, findsNothing);
      expect(find.byTooltip('Stop Radio'), findsOneWidget);
      final stop = tester.getRect(find.byTooltip('Stop Radio'));
      final cover = tester.getRect(find.byType(NowPlayingCover));
      await pump(
        tester,
        const Size(390, 844),
        playback: radio,
        layout: 'classic',
      );
      expect(tester.getRect(find.byTooltip('Stop Radio')), stop);
      expect(tester.getRect(find.byType(NowPlayingCover)), cover);
    }, skip: !sqliteAvailable);

    group('(g) tablet', () {
      Finder column(WidgetTester tester) => find.byType(NowPlayingScreen);

      testWidgets(
        '1280x800 side form: 4 rows (the R1 formula, no floor of 4; 3 before '
        'NP-fix1 gave the peek the bottom pad) under the actions, a '
        'fling up on them opens the queue',
        (tester) async {
          var calls = 0;
          await pump(
            tester,
            const Size(1280, 800),
            wide: true,
            playback: playbackAt(1, length: 12),
            onShowQueue: () => calls++,
          );
          expect(visibleRows(), 4);
          expect(header.hitTestable(), findsOneWidget);
          expect(
            tester.getRect(byKey('nowPlayingQueueAction')).bottom,
            lessThanOrEqualTo(headerTop(tester)),
          );
          // Beside the cover, in the controls column.
          expect(
            tester.getRect(find.byType(NowPlayingCover)).right,
            lessThan(tester.getTopLeft(row(2)).dx),
          );
          expect(play.hitTestable(), findsOneWidget);
          expect(column(tester), findsOneWidget);
          await tester.flingFrom(
            tester.getCenter(row(2)),
            const Offset(0, -400),
            1000,
          );
          await tester.pumpAndSettle();
          expect(calls, 1);
          expect(tester.takeException(), isNull);
        },
        skip: !sqliteAvailable,
      );

      for (final size in const <Size>[Size(880, 800)]) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()} stack '
            'form: 2 rows, the cover stays above the art floor', (
          tester,
        ) async {
          await pump(
            tester,
            size,
            wide: true,
            playback: playbackAt(1, length: 12),
          );
          expect(visibleRows(), 2);
          expect(row(2).hitTestable(), findsOneWidget);
          expect(row(3).hitTestable(), findsOneWidget);
          expect(row(4), findsNothing);
          expect(
            coverHeight(tester),
            greaterThanOrEqualTo(NowPlayingPhoneLayout.artFloorMin),
          );
          expect(
            tester.getRect(find.byType(NowPlayingCover)).bottom,
            lessThan(tester.getTopLeft(play).dy),
          );
          expect(
            tester.getRect(byKey('nowPlayingQueueAction')).bottom,
            lessThanOrEqualTo(headerTop(tester)),
          );
          expect(tester.takeException(), isNull);
        }, skip: !sqliteAvailable);
      }

      // NP-o2 (Q5): the tablet peek takes every row the height allows, at
      // least two. rowH is trackRowReservedHeight (72 at the default density).
      double rowHeightOf(WidgetTester tester) => trackRowReservedHeight(
        tester.element(find.byType(NowPlayingScreen)),
        padding: NavisDensityScope.of(
          tester.element(find.byType(NowPlayingScreen)),
        ).trackRowPadding,
      );
      Rect lastRowRect(WidgetTester tester) {
        final n = visibleRows();
        return tester.getRect(row(1 + n));
      }

      testWidgets('1366x1024 side form: the 6 cap is gone, the list fills '
          'the height (7 rows) and stays inside the body', (tester) async {
        await pump(
          tester,
          const Size(1366, 1024),
          wide: true,
          playback: playbackAt(1, length: 30),
        );
        expect(visibleRows(), 7);
        final rowH = rowHeightOf(tester);
        final last = lastRowRect(tester);
        expect(last.bottom, lessThanOrEqualTo(1024));
        // Fills: less than one more row (and the bottom pad) is left.
        expect(1024 - last.bottom, lessThan(rowH + 8 + 24));
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);

      testWidgets('2208x1768 side form: uncapped too (more than 6 rows)', (
        tester,
      ) async {
        await pump(
          tester,
          const Size(2208, 1768),
          wide: true,
          playback: playbackAt(1, length: 40),
        );
        expect(visibleRows(), greaterThan(6));
        expect(lastRowRect(tester).bottom, lessThanOrEqualTo(1768));
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);

      for (final (size, scale, insets)
          in const <(Size, double, (double, double))>[
            (Size(1280, 600), 1.0, (24.0, 48.0)),
            (Size(1280, 800), 2.0, (0.0, 0.0)),
            (Size(1280, 600), 2.0, (24.0, 48.0)),
            (Size(951, 669), 2.0, (0.0, 0.0)),
          ]) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()} side form '
            'x$scale insets ${insets.$1.toInt()}/${insets.$2.toInt()}: at '
            'least 2 rows, no overflow', (tester) async {
          tester.view.padding = FakeViewPadding(
            top: insets.$1,
            bottom: insets.$2,
          );
          tester.view.viewPadding = FakeViewPadding(
            top: insets.$1,
            bottom: insets.$2,
          );
          addTearDown(tester.view.resetPadding);
          addTearDown(tester.view.resetViewPadding);
          await pump(
            tester,
            size,
            wide: true,
            playback: playbackAt(1, length: 30),
            textScaler: TextScaler.linear(scale),
          );
          expect(visibleRows(), greaterThanOrEqualTo(2));
          expect(row(2).hitTestable(), findsOneWidget);
          expect(row(3).hitTestable(), findsOneWidget);
          expect(lastRowRect(tester).bottom, lessThanOrEqualTo(size.height));
          expect(tester.takeException(), isNull);
        }, skip: !sqliteAvailable);
      }

      testWidgets('1366x1024 side form, one song left: one row, the panel '
          'keeps two rows of height, no hole beyond that', (tester) async {
        await pump(
          tester,
          const Size(1366, 1024),
          wide: true,
          playback: playbackAt(3, length: 5),
        );
        expect(tester.takeException(), isNull);
        expect(visibleRows(), 1);
        expect(find.text('Nothing Up Next'), findsNothing);
        final context = tester.element(find.byType(NowPlayingScreen));
        expect(
          tester.getSize(find.byType(NowPlayingUpNextPeek)).height,
          closeTo(nowPlayingUpNextPeekHeight(context, 2), 0.5),
        );
      }, skip: !sqliteAvailable);

      // NP-o2 fix round 1: the controls and the cover stay put whatever the
      // queue length; the list just ends sooner.
      for (final size in const <Size>[
        Size(1366, 1024), // side form
        Size(800, 1280), // stack form
        Size(1768, 2208), // stack form, many rows
      ]) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()}: Play and '
            'the cover hold still from 30 songs down to 4', (tester) async {
          final tops = <(double, double)>[];
          for (final length in const <int>[30, 8, 6, 5, 4]) {
            await pump(
              tester,
              size,
              wide: true,
              playback: playbackAt(1, length: length),
            );
            expect(tester.takeException(), isNull);
            tops.add((
              tester.getTopLeft(play).dy,
              tester.getRect(find.byType(NowPlayingUpNextPeek)).top,
            ));
          }
          for (final t in tops) {
            expect(t.$1, closeTo(tops.first.$1, 0.5), reason: '$tops');
            expect(t.$2, closeTo(tops.first.$2, 0.5), reason: '$tops');
          }
        }, skip: !sqliteAvailable);
      }

      testWidgets('1366x1024 side form, nothing left: the empty line, no '
          'crash', (tester) async {
        await pump(
          tester,
          const Size(1366, 1024),
          wide: true,
          playback: playbackAt(4, length: 5),
        );
        expect(tester.takeException(), isNull);
        expect(find.text('Nothing Up Next'), findsOneWidget);
        expect(rowsAny, findsNothing);
      }, skip: !sqliteAvailable);

      // The cover keeps priority up to its cap (Classic's cover); the list
      // takes what is left, never less than 2 rows.
      for (final (size, roomy) in const <(Size, bool)>[
        (Size(800, 1280), false),
        (Size(834, 1194), false),
        (Size(1768, 2208), true),
      ]) {
        testWidgets(
          '${size.width.toInt()}x${size.height.toInt()} stack '
          'form: ${roomy ? 'cover at its cap, the list takes the rest' : '2 rows, the cover gives up the rest'}',
          (tester) async {
            await pump(
              tester,
              size,
              wide: true,
              layout: 'classic',
              playback: playbackAt(1, length: 40),
            );
            final classicCover = coverHeight(tester);
            await pump(
              tester,
              size,
              wide: true,
              playback: playbackAt(1, length: 40),
            );
            expect(tester.takeException(), isNull);
            expect(
              coverHeight(tester),
              greaterThanOrEqualTo(NowPlayingPhoneLayout.artFloorMin),
            );
            expect(lastRowRect(tester).bottom, lessThanOrEqualTo(size.height));
            if (roomy) {
              expect(coverHeight(tester), closeTo(classicCover, 0.5));
              expect(visibleRows(), greaterThan(2));
            } else {
              // Classic's cover plus two rows does not fit: two rows it is.
              expect(coverHeight(tester), lessThan(classicCover));
              expect(visibleRows(), 2);
            }
          },
          skip: !sqliteAvailable,
        );
      }

      testWidgets('1114x705 side form: at least 2 rows, the cover above '
          'its floor', (tester) async {
        await pump(
          tester,
          const Size(1114, 705),
          wide: true,
          playback: playbackAt(1, length: 30),
        );
        expect(tester.takeException(), isNull);
        expect(visibleRows(), greaterThanOrEqualTo(2));
        expect(
          coverHeight(tester),
          greaterThanOrEqualTo(NowPlayingPhoneLayout.artFloorMin),
        );
      }, skip: !sqliteAvailable);

      testWidgets('(JTM) Just the Music on a touch tablet is unchanged: cast '
          'stays in the row, no inline volume, no top-bar cast', (
        tester,
      ) async {
        await pump(
          tester,
          const Size(1280, 800),
          wide: true,
          layout: 'justTheMusic',
          cast: true,
        );
        expect(tester.takeException(), isNull);
        expect(
          find.descendant(
            of: find.byType(NowPlayingActionRow),
            matching: find.byType(CastButton),
          ),
          findsOneWidget,
        );
        expect(castAction, findsNothing);
        expect(byKey('desktopMiniPlayerVolumeSlider'), findsNothing);
      }, skip: !sqliteAvailable);

      testWidgets('951x669 foldable side form: no overflow, the controls '
          'keep their Classic size', (tester) async {
        await pump(
          tester,
          const Size(951, 669),
          wide: true,
          layout: 'classic',
          playback: playbackAt(1, length: 12),
        );
        final classicPlay = tester.getSize(play);
        await pump(
          tester,
          const Size(951, 669),
          wide: true,
          playback: playbackAt(1, length: 12),
        );
        expect(tester.getSize(play), classicPlay);
        expect(visibleRows(), greaterThanOrEqualTo(1));
        expect(visibleRows(), lessThanOrEqualTo(6));
        expect(rowsAny.evaluate().length, visibleRows());
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);

      // NP-fix1: real devices have status/nav bar insets (the emulator has
      // 52 dp top and 32 dp bottom), which the zero-inset tests above missed.
      for (final inset in const <(double, double)>[
        (0, 0),
        (24, 48),
        (52, 32),
      ]) {
        for (final size in const <Size>[Size(1280, 800), Size(951, 669)]) {
          testWidgets('${size.width.toInt()}x${size.height.toInt()} side '
              'form at insets ${inset.$1.toInt()}/${inset.$2.toInt()}: the '
              'peek keeps its rows, controls and cover match Classic', (
            tester,
          ) async {
            tester.view.padding = FakeViewPadding(
              top: inset.$1,
              bottom: inset.$2,
            );
            tester.view.viewPadding = FakeViewPadding(
              top: inset.$1,
              bottom: inset.$2,
            );
            addTearDown(tester.view.resetPadding);
            addTearDown(tester.view.resetViewPadding);
            await pump(
              tester,
              size,
              wide: true,
              layout: 'classic',
              playback: playbackAt(1, length: 12),
            );
            final classicPlay = tester.getSize(play);
            final classicCover = tester.getRect(find.byType(NowPlayingCover));
            await pump(
              tester,
              size,
              wide: true,
              playback: playbackAt(1, length: 12),
            );
            final rows = visibleRows();
            expect(tester.takeException(), isNull);
            expect(
              rows,
              size.width == 1280
                  ? (inset == (0.0, 0.0) ? 4 : greaterThanOrEqualTo(2))
                  : greaterThanOrEqualTo(1),
            );
            expect(tester.getSize(play), classicPlay);
            expect(tester.getRect(find.byType(NowPlayingCover)), classicCover);
          }, skip: !sqliteAvailable);
        }
      }
    });

    testWidgets('(h) casting: the Classic pill top-end, the peek present, a '
        'row tap plays through playFromIndex', (tester) async {
      final h = await pump(tester, const Size(390, 844), casting: true);
      // The cast button is in the action row (glowing, no name), none top-end.
      expect(castAction, findsNothing);
      expect(find.text('Living Room'), findsNothing);
      final cast = find.descendant(
        of: find.byType(NowPlayingActionRow),
        matching: find.byType(CastButton),
      );
      final pill = tester.getRect(cast);
      expect(header.hitTestable(), findsOneWidget);
      expect(row(2).hitTestable(), findsOneWidget);
      await tester.tap(row(3));
      await tester.pump();
      expect(h.spy.played, [3]);
      // The cast button is unchanged by the tap.
      expect(tester.getRect(cast), pill);
    }, skip: !sqliteAvailable);

    testWidgets('(i) a pending queue replacement keeps the rows but a tap '
        'does nothing', (tester) async {
      final h = await pump(
        tester,
        const Size(390, 844),
        playback: playbackAt(1, pending: true),
      );
      expect(row(2).hitTestable(), findsOneWidget);
      expect(row(3).hitTestable(), findsOneWidget);
      expect(find.text('Nothing Up Next'), findsNothing);
      await tester.tap(row(3), warnIfMissed: false);
      await tester.pump();
      expect(h.spy.played, isEmpty);
    }, skip: !sqliteAvailable);

    testWidgets('(j) desktop runtime renders Classic without a peek', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1280, 800),
        wide: true,
        desktop: true,
        playback: playbackAt(1, length: 12),
      );
      expect(header, findsNothing);
      expect(queueButton, findsNothing);
      expect(rowsAny, findsNothing);
      expect(find.byType(NowPlayingCover), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(j) compact-wide landscape renders Classic without a peek', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(844, 390),
        compactWide: true,
        playback: playbackAt(1, length: 12),
      );
      expect(header, findsNothing);
      expect(queueButton, findsNothing);
      expect(rowsAny, findsNothing);
      expect(byKey('compactWideNowPlayingArtLyricsSwitcher'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(k) inline lyrics keep the peek', (tester) async {
      await pump(tester, const Size(390, 844));
      await tester.tap(byKey('nowPlayingLyricsAction'));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 2));
      expect(
        find.byWidgetPredicate((w) {
          final key = w.key;
          return key is ValueKey<String> &&
              key.value.startsWith('inline-lyrics-');
        }),
        findsOneWidget,
      );
      expect(header.hitTestable(), findsOneWidget);
      expect(row(2).hitTestable(), findsOneWidget);
      expect(row(3).hitTestable(), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(l) a row shows title, artist and duration; a song without '
        'a duration shows no time', (tester) async {
      await pump(tester, const Size(390, 844));
      // song-3 (row 2) has 180 s; song-4 (row 3) has none.
      expect(
        find.descendant(of: row(2), matching: find.text('Track song-3')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row(2), matching: find.text('3:00')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row(3), matching: find.text('Track song-4')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row(3), matching: find.text('0:00')),
        findsNothing,
      );
      expect(
        find.descendant(of: row(3), matching: find.textContaining(':')),
        findsNothing,
      );
    }, skip: !sqliteAvailable);

    Future<void> upNextGolden(
      WidgetTester tester,
      String name,
      Size size, {
      PlaybackSnapshot? playback,
      bool wide = false,
    }) async {
      await pump(tester, size, playback: playback, wide: wide);
      await expectLater(
        find.byType(NowPlayingScreen),
        matchesGoldenFile('goldens/$name.png'),
      );
    }

    testWidgets('golden phone 390x844', (tester) async {
      await upNextGolden(
        tester,
        'now_playing_up_next_phone_390x844',
        const Size(390, 844),
      );
    }, skip: !sqliteAvailable);

    testWidgets('golden phone 390x844 end of queue', (tester) async {
      await upNextGolden(
        tester,
        'now_playing_up_next_phone_390x844_end_of_queue',
        const Size(390, 844),
        playback: playbackAt(4),
      );
    }, skip: !sqliteAvailable);

    testWidgets('golden phone 390x844 casting', (tester) async {
      await pump(tester, const Size(390, 844), cast: true, casting: true);
      await expectLater(
        find.byType(NowPlayingScreen),
        matchesGoldenFile(
          'goldens/now_playing_up_next_phone_390x844_casting.png',
        ),
      );
    }, skip: !sqliteAvailable);

    // NPW1 P2b: the full What's Next sheet. Shell-less, the sheet follows the
    // queue route, so the test raises it the way the Queue button does.
    for (final casting in const <bool>[false, true]) {
      testWidgets('golden phone 390x844 queue sheet full'
          '${casting ? ' casting' : ''}', (tester) async {
        final p = await pump(
          tester,
          const Size(390, 844),
          cast: casting,
          casting: casting,
        );
        final stack = p.container.read(playerOverlayStackProvider.notifier);
        stack.expand();
        stack.showQueue();
        await tester.pumpAndSettle();
        expect(find.byType(QueueSheet), findsOneWidget);
        await expectLater(
          find.byType(NowPlayingScreen),
          matchesGoldenFile(
            'goldens/now_playing_up_next_phone_390x844_full'
            '${casting ? '_casting' : ''}.png',
          ),
        );
      }, skip: !sqliteAvailable);
    }

    // NPW1 P3a: the half stop between the peek and the full queue.
    final halfHeader = byKey('nowPlayingHalfHeader');
    final sheetFinder = find.byType(NowPlayingQueueSheet);
    // The half header's title marquee keeps a ticker alive (as it does in
    // production), so these tests never pumpAndSettle at half.
    Future<void> settleSheet(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<({ProviderContainer container, _UpNextQueueSpy spy})> openPeek(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot? playback,
      bool casting = false,
      bool reduceMotion = false,
      TextScaler? textScaler,
      ({String title, String artist})? playing,
    }) async {
      final p = await pump(
        tester,
        size,
        playing: playing,
        playback: playback ?? playbackAt(1, length: 12),
        cast: casting,
        casting: casting,
        textScaler: textScaler,
        reduceMotion: reduceMotion,
      );
      p.container.read(playerOverlayStackProvider.notifier).expand();
      await settleSheet(tester);
      return p;
    }

    Future<void> dragSheet(
      WidgetTester tester,
      double dy, {
      bool settle = true,
    }) async {
      final g = await tester.startGesture(tester.getCenter(header.first));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(Offset(0, dy / 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      if (settle) await settleSheet(tester);
    }

    // The middle of the sheet's travel: far enough for half, short of full.
    Future<void> raiseHalf(WidgetTester tester) => dragSheet(tester, -120);

    NowPlayingQueueSheetState sheetState(WidgetTester tester) =>
        tester.state<NowPlayingQueueSheetState>(sheetFinder);

    testWidgets('half: a drag to the middle snaps to the half stop with more '
        'rows, the last one on the sheet bottom', (tester) async {
      await openPeek(tester, const Size(390, 844));
      expect(halfHeader, findsNothing);
      expect(visibleRows(), 2);
      await raiseHalf(tester);
      expect(halfHeader, findsOneWidget);
      expect(visibleRows(), greaterThanOrEqualTo(5));
      // The playing song is index 1: the rows are 2.. and the last touches the
      // sheet's bottom padding.
      final last = 1 + visibleRows();
      expect(
        tester.getRect(row(last)).bottom,
        tester.getRect(sheetFinder).bottom - 8,
      );
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('half: a row tap plays it and the sheet stays at half', (
      tester,
    ) async {
      final p = await openPeek(tester, const Size(390, 844));
      await raiseHalf(tester);
      await tester.tap(row(3));
      await settleSheet(tester);
      expect(p.spy.played, isNotEmpty, reason: 'the row plays');
      expect(halfHeader, findsOneWidget, reason: 'and half stays');
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('half is off when the room is not there: 320 wide, 2x text, '
        'one upcoming row', (tester) async {
      for (final (size, scaler, playback)
          in <(Size, TextScaler?, PlaybackSnapshot?)>[
            (const Size(300, 844), null, null),
            (const Size(390, 844), const TextScaler.linear(2), null),
            (const Size(390, 844), null, playbackAt(3, length: 5)),
          ]) {
        await openPeek(tester, size, textScaler: scaler, playback: playback);
        await raiseHalf(tester);
        expect(halfHeader, findsNothing, reason: '$size $scaler');
        expect(tester.takeException(), isNull);
      }
    }, skip: !sqliteAvailable);

    testWidgets('half is off with lyrics on: a drag scrolls lyrics, the Queue '
        'button still opens full', (tester) async {
      await openPeek(tester, const Size(390, 844));
      await tester.tap(byKey('nowPlayingLyricsAction'));
      await settleSheet(tester);
      await raiseHalf(tester);
      expect(halfHeader, findsNothing);
      await tester.tap(queueButton);
      await settleSheet(tester);
      expect(find.byType(QueueSheet), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('half: Back (collapseHalf) returns to the peek; a track '
        'change keeps half', (tester) async {
      final container = (await openPeek(
        tester,
        const Size(390, 844),
      )).container;
      await raiseHalf(tester);
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          playbackAt(2, length: 12);
      await settleSheet(tester);
      expect(halfHeader, findsOneWidget, reason: 'a track change keeps half');
      expect(sheetState(tester).collapseHalf(), isTrue);
      await settleSheet(tester);
      expect(halfHeader, findsNothing);
      expect(visibleRows(), 2);
      expect(sheetState(tester).collapseHalf(), isFalse);
    }, skip: !sqliteAvailable);

    testWidgets('half: reduced motion goes straight to the stop', (
      tester,
    ) async {
      await openPeek(tester, const Size(390, 844), reduceMotion: true);
      await dragSheet(tester, -120, settle: false);
      await tester.pump(const Duration(milliseconds: 16));
      expect(halfHeader, findsOneWidget);
      expect(visibleRows(), greaterThanOrEqualTo(5), reason: 'no tween');
    }, skip: !sqliteAvailable);

    testWidgets('half: the sheet reads Half, with Collapse and Expand', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await openPeek(tester, const Size(390, 844));
      Semantics sheetSemantics() => tester
          .widgetList<Semantics>(find.byType(Semantics))
          .firstWhere((w) => w.properties.label == 'Up Next');
      expect(sheetSemantics().properties.value, 'Collapsed');
      await raiseHalf(tester);
      final s = sheetSemantics().properties;
      expect(s.value, 'Half');
      expect(
        s.customSemanticsActions!.keys.map((a) => a.label),
        containsAll(<String>['Collapse Queue', 'Expand Queue']),
      );
      handle.dispose();
    }, skip: !sqliteAvailable);

    testWidgets('half: the settings sheet lists Mix, repeat, EQ and speed', (
      tester,
    ) async {
      await openPeek(tester, const Size(390, 844));
      await raiseHalf(tester);
      await tester.tap(
        find.descendant(
          of: halfHeader,
          matching: byKey('nowPlayingSettingsAction'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      for (final t in const <String>['eq', 'mix', 'repeat', 'speed']) {
        expect(byKey('nowPlayingQuickToggle-$t'), findsOneWidget, reason: t);
      }
    }, skip: !sqliteAvailable);

    testWidgets('half: every transport target is at least 48 dp', (
      tester,
    ) async {
      await openPeek(tester, const Size(390, 844));
      await raiseHalf(tester);
      final targets = find.descendant(
        of: halfHeader,
        matching: find.byWidgetPredicate(
          (w) => w is IconButton || w is FilledButton,
        ),
      );
      expect(targets, findsWidgets);
      for (final e in targets.evaluate()) {
        final size = tester.getSize(find.byElementPredicate((x) => x == e));
        expect(size.width, greaterThanOrEqualTo(48), reason: '$e');
        expect(size.height, greaterThanOrEqualTo(48), reason: '$e');
      }
    }, skip: !sqliteAvailable);

    testWidgets('half: the cast glow stays tappable at peek and half, the '
        'chip stays', (tester) async {
      await openPeek(tester, const Size(390, 844), casting: true);
      final glow = find.byType(CastButton).hitTestable();
      expect(glow, findsOneWidget);
      expect(find.byType(NowPlayingInfoChip), findsOneWidget);
      await raiseHalf(tester);
      expect(halfHeader, findsOneWidget);
      expect(glow, findsOneWidget, reason: 'one live glow at half');
      expect(
        find.descendant(of: halfHeader, matching: glow),
        findsOneWidget,
        reason: 'the half action row owns it, not the faded set',
      );
      // The chip is part of the info block, still there while casting.
      expect(find.byType(NowPlayingInfoChip), findsWidgets);
    }, skip: !sqliteAvailable);

    testWidgets('half: a moderate fling stops at half, a second goes to full', (
      tester,
    ) async {
      await openPeek(tester, const Size(390, 844));
      await tester.flingFrom(
        tester.getCenter(header.first),
        const Offset(0, -100),
        800,
      );
      await settleSheet(tester);
      expect(halfHeader, findsOneWidget, reason: 'peek fling up stops at half');
      await tester.flingFrom(
        tester.getCenter(header.first),
        const Offset(0, -100),
        800,
      );
      await settleSheet(tester);
      expect(find.byType(QueueSheet), findsOneWidget, reason: 'half to full');
      expect(halfHeader, findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('FL1: a strong fling from the peek goes straight to full', (
      tester,
    ) async {
      await openPeek(tester, const Size(390, 844));
      await tester.flingFrom(
        tester.getCenter(header.first),
        const Offset(0, -300),
        2400,
      );
      await settleSheet(tester);
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(halfHeader, findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('half: a fling down from half goes to the peek', (
      tester,
    ) async {
      await openPeek(tester, const Size(390, 844));
      await raiseHalf(tester);
      await tester.flingFrom(
        tester.getCenter(header.first),
        const Offset(0, 300),
        1500,
      );
      await settleSheet(tester);
      expect(halfHeader, findsNothing);
      expect(visibleRows(), 2);
    }, skip: !sqliteAvailable);

    testWidgets('half: a partial drag from the peek does not take focus until '
        'the sheet is full', (tester) async {
      await openPeek(tester, const Size(390, 844));
      final before = FocusManager.instance.primaryFocus;
      final g = await tester.startGesture(tester.getCenter(header.first));
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(FocusManager.instance.primaryFocus, before);
      await g.up();
      await settleSheet(tester);
      expect(FocusManager.instance.primaryFocus, before, reason: 'at half');
    }, skip: !sqliteAvailable);

    testWidgets('a held and reversed drag on the handle of a short queue at '
        'full never throws', (tester) async {
      final container = (await openPeek(
        tester,
        const Size(390, 844),
        playback: playbackAt(1, length: 3),
      )).container;
      final stack = container.read(playerOverlayStackProvider.notifier);
      stack.showQueue();
      await settleSheet(tester);
      final handle = find.byIcon(Icons.drag_indicator_rounded);
      expect(handle, findsWidgets);
      final g = await tester.startGesture(tester.getCenter(handle.first));
      for (var i = 0; i < 12; i++) {
        await g.moveBy(const Offset(0, 4));
        await tester.pump(const Duration(milliseconds: 16));
      }
      for (var i = 0; i < 12; i++) {
        await g.moveBy(const Offset(0, -4));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await settleSheet(tester);
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    // NPW1 P3a fix 1.
    double opacityOf(Finder f) {
      if (f.evaluate().isEmpty) return 0;
      var o = 1.0;
      f.evaluate().first.visitAncestorElements((e) {
        final w = e.widget;
        if (w is Opacity) o *= w.opacity;
        return true;
      });
      return o;
    }

    final titleBlocks = find.byWidgetPredicate(
      (w) => w is NowPlayingTitleBlock,
    );
    // The top of the moving sheet surface, and where half puts it.
    double sheetTop(WidgetTester tester) => tester
        .getRect(
          find
              .descendant(
                of: sheetFinder,
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is DecoratedBox &&
                      w.decoration is BoxDecoration &&
                      (w.decoration as BoxDecoration).borderRadius ==
                          const BorderRadius.vertical(
                            top: Radius.circular(NavisRadius.xl),
                          ),
                ),
              )
              .first,
        )
        .top;
    double halfTopOf(WidgetTester tester) =>
        tester.widget<NowPlayingQueueSheet>(sheetFinder).halfTop!;
    // What paints above the sheet: the half header, or the rest block's
    // title (first in tree order, before the sheet).
    double bandOpacity(WidgetTester tester) =>
        math.max(opacityOf(halfHeader), opacityOf(titleBlocks.first));

    testWidgets('half: a slow drag from full lands at half, not the peek', (
      tester,
    ) async {
      final p = await openPeek(tester, const Size(390, 844));
      p.container.read(playerOverlayStackProvider.notifier).showQueue();
      await settleSheet(tester);
      expect(find.byType(QueueSheet), findsOneWidget);
      final g = await tester.startGesture(
        tester.getCenter(byKey('queueHeaderTitleBlock')),
      );
      for (var i = 0; i < 20; i++) {
        await g.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(milliseconds: 300));
      await g.up();
      await settleSheet(tester);
      expect(halfHeader, findsOneWidget, reason: 'half, not the peek');
      expect(visibleRows(), greaterThanOrEqualTo(5));
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('half: the band above the sheet is never empty between half '
        'and full (held drag, Queue from the peek)', (tester) async {
      await openPeek(tester, const Size(390, 844));
      await raiseHalf(tester);
      // Held above half.
      final g = await tester.startGesture(tester.getCenter(header.first));
      for (var i = 0; i < 6; i++) {
        await g.moveBy(const Offset(0, -30));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(sheetTop(tester), lessThan(halfTopOf(tester) - 8));
      expect(sheetTop(tester), greaterThan(40));
      expect(bandOpacity(tester), greaterThan(0), reason: 'half to full');
      await g.up();
      await settleSheet(tester);

      // The Queue button from the peek crosses the same range.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 1));
      await openPeek(tester, const Size(390, 844));
      await tester.tap(queueButton);
      var between = 0;
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        final top = sheetTop(tester);
        if (top < halfTopOf(tester) - 8 && top > 40) {
          between++;
          expect(bandOpacity(tester), greaterThan(0), reason: 'frame $i');
        }
      }
      expect(between, greaterThan(0), reason: 'a frame between half and full');
    }, skip: !sqliteAvailable);

    testWidgets('half: lyrics on at half settle to the peek with the rest '
        'block fading back in, not a pop', (tester) async {
      await openPeek(tester, const Size(390, 844));
      await raiseHalf(tester);
      await tester.tap(
        find.descendant(
          of: halfHeader,
          matching: byKey('nowPlayingLyricsAction'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 20));
      expect(
        opacityOf(titleBlocks.first),
        lessThan(0.5),
        reason: 'the rest block does not pop in over the half sheet',
      );
      expect(
        opacityOf(halfHeader),
        greaterThan(0),
        reason: 'the half header holds the band until it fades',
      );
      await settleSheet(tester);
      expect(halfHeader, findsNothing);
      expect(opacityOf(titleBlocks.first), 1);
      expect(visibleRows(), 2, reason: 'at the peek');
    }, skip: !sqliteAvailable);

    testWidgets('half is on only when the title block fits its column', (
      tester,
    ) async {
      for (final scale in const <double>[1.0, 1.15, 1.3, 1.5]) {
        await openPeek(
          tester,
          const Size(390, 844),
          textScaler: TextScaler.linear(scale),
        );
        await raiseHalf(tester);
        final on = halfHeader.evaluate().isNotEmpty;
        if (on) {
          final block = find.descendant(of: halfHeader, matching: titleBlocks);
          final room = find
              .ancestor(of: block, matching: find.byType(ClipRect))
              .first;
          expect(
            tester.getSize(block).height,
            lessThanOrEqualTo(tester.getSize(room).height),
            reason: 'nothing clips at $scale',
          );
        }
        expect(on, scale <= 1.3, reason: 'half at $scale');
        expect(tester.takeException(), isNull);
      }
    }, skip: !sqliteAvailable);

    testWidgets('half: the faded rest set cannot be tapped above the sheet', (
      tester,
    ) async {
      await openPeek(tester, const Size(390, 844));
      // At the peek the rest title is live.
      final restTitle = titleBlocks.first;
      expect(restTitle.hitTestable(), findsOneWidget);
      await raiseHalf(tester);
      expect(
        tester.getRect(restTitle).bottom,
        lessThan(sheetTop(tester)),
        reason: 'the rest title sits above the sheet at half',
      );
      expect(restTitle.hitTestable(), findsNothing, reason: 'ignored at half');
      await tester.tapAt(tester.getCenter(restTitle));
      await tester.pump(const Duration(milliseconds: 50));
      expect(halfHeader, findsOneWidget, reason: 'the tap did nothing');
    }, skip: !sqliteAvailable);

    testWidgets('the compact quiet skip buttons are 48 dp themselves', (
      tester,
    ) async {
      await openPeek(tester, const Size(390, 844));
      await raiseHalf(tester);
      for (final tooltip in const <String>['Previous', 'Next']) {
        final button = find.descendant(
          of: halfHeader,
          matching: find.widgetWithIcon(
            IconButton,
            tooltip == 'Next' ? Icons.skip_next : Icons.skip_previous,
          ),
        );
        expect(button, findsOneWidget, reason: tooltip);
        expect(
          tester
              .widget<IconButton>(button)
              .style
              ?.fixedSize
              ?.resolve(<WidgetState>{}),
          const Size.square(48),
          reason: '$tooltip: its own size, not the padded tap target',
        );
        expect(
          tester.getSize(
            find.descendant(of: button, matching: find.byType(InkWell)).first,
          ),
          const Size.square(48),
          reason: tooltip,
        );
      }
    }, skip: !sqliteAvailable);

    // NPW1-F1: the half title is two lines (title, artist), so the half stop
    // stays offered up to ~1.3x text instead of only at 1.0x.
    for (final scale in const <double>[1.0, 1.3]) {
      testWidgets('half at ${scale}x text: offered, title + artist only, the '
          'queue list sits under the header and ends on the bottom', (
        tester,
      ) async {
        await openPeek(
          tester,
          const Size(390, 844),
          textScaler: TextScaler.linear(scale),
        );
        await raiseHalf(tester);
        expect(halfHeader, findsOneWidget, reason: '${scale}x');
        Finder inHeader(String text) =>
            find.descendant(of: halfHeader, matching: find.text(text));
        expect(inHeader('Midnight Drive'), findsOneWidget);
        expect(inHeader('The Night Owls'), findsOneWidget);
        expect(inHeader('City Lights'), findsNothing, reason: 'no album line');
        expect(visibleRows(), greaterThanOrEqualTo(3));
        expect(
          tester.getRect(row(2)).top,
          greaterThanOrEqualTo(tester.getRect(halfHeader).bottom - 0.5),
          reason: 'rows start below the half header',
        );
        expect(
          tester.getRect(row(1 + visibleRows())).bottom,
          tester.getRect(sheetFinder).bottom - 8,
        );
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    testWidgets('half stays off where the two-line title cannot fit: 2x text, '
        '300 wide', (tester) async {
      for (final (size, scaler) in <(Size, TextScaler)>[
        (const Size(390, 844), const TextScaler.linear(2)),
        (const Size(300, 844), const TextScaler.linear(1.3)),
      ]) {
        await openPeek(tester, size, textScaler: scaler);
        await raiseHalf(tester);
        expect(halfHeader, findsNothing, reason: '$size $scaler');
      }
    }, skip: !sqliteAvailable);

    // The test font has no fallback metrics, so this pins the model: the
    // title block's lines are fixed-height (a forced strut), never taller
    // than the room above the transport, and nothing is cut by the clip.
    for (final scale in const <double>[1.0, 1.3]) {
      for (final (name, title, artist) in const <(String, String, String)>[
        ('Arabic', 'ليلة هادئة في المدينة القديمة', 'فرقة النجوم'),
        ('CJK', '静かな夜のドライブ', '夜の梟たち'),
      ]) {
        testWidgets('half title does not clip vertically: $name at ${scale}x', (
          tester,
        ) async {
          await openPeek(
            tester,
            const Size(390, 844),
            textScaler: TextScaler.linear(scale),
            playing: (title: title, artist: artist),
          );
          await raiseHalf(tester);
          expect(halfHeader, findsOneWidget);
          final block = find.descendant(of: halfHeader, matching: titleBlocks);
          final blockRect = tester.getRect(block);
          expect(blockRect.height, lessThanOrEqualTo(nowPlayingHalfTitleRoom));
          expect(
            blockRect.height,
            closeTo(NowPlayingTitleBlock.halfHeight(tester.element(block)), 1),
            reason: 'the fit measures what is rendered',
          );
          final clip = tester.getRect(
            find.ancestor(of: block, matching: find.byType(ClipRect)).first,
          );
          for (final t in <String>[title, artist]) {
            final r = tester.getRect(
              find.descendant(of: block, matching: find.text(t)),
            );
            expect(r.top, greaterThanOrEqualTo(clip.top - 0.5), reason: t);
            expect(r.bottom, lessThanOrEqualTo(clip.bottom + 0.5), reason: t);
          }
          expect(tester.takeException(), isNull);
        }, skip: !sqliteAvailable);
      }
    }

    for (final casting in const <bool>[false, true]) {
      testWidgets('golden phone 390x844 half${casting ? ' casting' : ''}', (
        tester,
      ) async {
        await openPeek(tester, const Size(390, 844), casting: casting);
        await raiseHalf(tester);
        expect(halfHeader, findsOneWidget);
        await expectLater(
          find.byType(NowPlayingScreen),
          matchesGoldenFile(
            'goldens/now_playing_up_next_phone_390x844_half'
            '${casting ? '_casting' : ''}.png',
          ),
        );
      }, skip: !sqliteAvailable);
    }

    // QR1: the rows' cover art and trailing duration sit on the header's
    // content edges (title start, chevron icon end), at the peek and at half.
    for (final half in const <bool>[false, true]) {
      testWidgets('(QR1) phone 390x844 ${half ? 'half' : 'peek'}: rows line '
          'up with the header gutters', (tester) async {
        if (half) {
          await openPeek(tester, const Size(390, 844));
          await raiseHalf(tester);
        } else {
          await pump(tester, const Size(390, 844));
        }
        final art = find.descendant(
          of: rowsAny.first,
          matching: find.byType(CoverArtImage),
        );
        final duration = find.descendant(
          of: rowsAny.first,
          matching: find.text('3:00'),
        );
        final chevron = find.descendant(
          of: queueButton,
          matching: find.byIcon(Icons.keyboard_arrow_up),
        );
        expect(art, findsOneWidget);
        expect(duration, findsOneWidget);
        expect(
          tester.getTopLeft(art).dx,
          closeTo(tester.getTopLeft(header.first).dx, 0.5),
          reason: 'cover art starts where the header title starts',
        );
        expect(
          tester.getTopRight(duration).dx,
          closeTo(tester.getTopRight(chevron).dx, 0.5),
          reason: 'duration ends where the chevron icon ends',
        );
      }, skip: !sqliteAvailable);
    }

    // QP1 P1: a slow drag reveals more songs than the peek's two rows, held
    // at 60% of the sheet's travel (the half stop is off with lyrics on).
    for (final (name, scaler, lyrics) in <(String, TextScaler?, bool)>[
      ('drag60', null, false),
      ('drag60_text150', const TextScaler.linear(1.5), true),
    ]) {
      testWidgets('golden phone 390x844 $name', (tester) async {
        await openPeek(tester, const Size(390, 844), textScaler: scaler);
        if (lyrics) {
          await tester.tap(byKey('nowPlayingLyricsAction'));
          await settleSheet(tester);
        }
        expect(visibleRows(), 2);
        final g = await tester.startGesture(tester.getCenter(header.first));
        for (var i = 0; i < 10; i++) {
          await g.moveBy(const Offset(0, -40));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pump();
        expect(visibleRows(), greaterThan(2), reason: 'more songs revealed');
        await expectLater(
          find.byType(NowPlayingScreen),
          matchesGoldenFile(
            'goldens/now_playing_up_next_phone_390x844_$name.png',
          ),
        );
        await g.up();
        await settleSheet(tester);
      }, skip: !sqliteAvailable);
    }

    // QP1 P2b-1: Classic hosts the sheet, hidden at rest (the rest goldens of
    // the N2a group are unchanged); a pull raises it to its three-row peek,
    // which keeps the cast status visible over the covered controls.
    for (final casting in const <bool>[false, true]) {
      testWidgets('golden Classic phone 390x844 peek'
          '${casting ? ' casting' : ''}', (tester) async {
        await pump(
          tester,
          const Size(390, 844),
          layout: 'classic',
          cast: casting,
          casting: casting,
        );
        expect(header, findsNothing, reason: 'hidden at rest');
        final sheet = tester.state<NowPlayingQueueSheetState>(
          find.byType(NowPlayingQueueSheet),
        );
        sheet
          ..dragStart()
          ..dragUpdate(-300)
          ..dragEnd(0);
        await settleSheet(tester);
        expect(header, findsOneWidget);
        expect(visibleRows(), 3);
        expect(
          byKey('nowPlayingPeekCastStatus'),
          casting ? findsOneWidget : findsNothing,
        );
        await expectLater(
          find.byType(NowPlayingScreen),
          matchesGoldenFile(
            'goldens/now_playing_classic_phone_390x844_peek'
            '${casting ? '_casting' : ''}.png',
          ),
        );
      }, skip: !sqliteAvailable);
    }

    // QP1 P2b-2: Cover First and Just the Music host it the same way.
    for (final (layout, file) in const <(String, String)>[
      ('coverFirst', 'now_playing_cover_first_phone_390x844_peek'),
      ('justTheMusic', 'now_playing_just_the_music_phone_390x844_peek'),
    ]) {
      testWidgets('golden $file', (tester) async {
        await pump(tester, const Size(390, 844), layout: layout);
        expect(header, findsNothing, reason: 'hidden at rest');
        final sheet = tester.state<NowPlayingQueueSheetState>(
          find.byType(NowPlayingQueueSheet),
        );
        sheet
          ..dragStart()
          ..dragUpdate(-300)
          ..dragEnd(0);
        await settleSheet(tester);
        expect(header, findsOneWidget);
        expect(visibleRows(), 3);
        await expectLater(
          find.byType(NowPlayingScreen),
          matchesGoldenFile('goldens/$file.png'),
        );
      }, skip: !sqliteAvailable);
    }

    testWidgets('golden Classic phone 390x844 queue sheet full casting', (
      tester,
    ) async {
      final p = await pump(
        tester,
        const Size(390, 844),
        layout: 'classic',
        cast: true,
        casting: true,
      );
      final stack = p.container.read(playerOverlayStackProvider.notifier);
      stack.expand();
      stack.showQueue();
      await tester.pumpAndSettle();
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(byKey('castStatusLine'), findsOneWidget);
      await expectLater(
        find.byType(NowPlayingScreen),
        matchesGoldenFile(
          'goldens/now_playing_classic_phone_390x844_full_casting.png',
        ),
      );
    }, skip: !sqliteAvailable);

    // QU1 P2: at full the sheet owns the screen's top edge. The top bar (a
    // second handle and the cast pill) leaves hit testing, semantics and focus,
    // the sheet's own pill takes the band, and content clears the status bar.
    group('QU1 P2 full owns the top edge', () {
      const statusBar = 24.0;
      final handleBand = find.byWidgetPredicate((w) {
        final c = w is Container ? w.constraints : null;
        return c != null &&
            c.minWidth == 36 &&
            c.maxWidth == 36 &&
            c.minHeight == 4 &&
            c.maxHeight == 4;
      });
      final sheetPill = find.byWidgetPredicate((w) {
        final c = w is Container ? w.constraints : null;
        return c != null &&
            c.minWidth == 22 &&
            c.maxWidth == 22 &&
            c.minHeight == 4 &&
            c.maxHeight == 4;
      });
      // The top bar's handle sits under these while the bar is live.
      bool barLive(WidgetTester tester) {
        if (handleBand.evaluate().isEmpty) return false;
        bool excluded(Finder f) => f.evaluate().isNotEmpty;
        final dead =
            excluded(
              find.ancestor(
                of: handleBand,
                matching: find.byWidgetPredicate(
                  (w) => w is ExcludeSemantics && w.excluding,
                ),
              ),
            ) ||
            excluded(
              find.ancestor(
                of: handleBand,
                matching: find.byWidgetPredicate(
                  (w) => w is ExcludeFocus && w.excluding,
                ),
              ),
            );
        return !dead && handleBand.hitTestable().evaluate().isNotEmpty;
      }

      Future<ProviderContainer> openFull(
        WidgetTester tester,
        String layout, {
        bool casting = false,
        Brightness brightness = Brightness.light,
      }) async {
        tester.view.padding = const FakeViewPadding(top: statusBar);
        tester.view.viewPadding = const FakeViewPadding(top: statusBar);
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        final p = await pump(
          tester,
          const Size(390, 844),
          layout: layout,
          cast: casting,
          casting: casting,
          brightness: brightness,
        );
        final stack = p.container.read(playerOverlayStackProvider.notifier);
        stack.expand();
        stack.showQueue();
        await tester.pumpAndSettle();
        expect(find.byType(QueueSheet), findsOneWidget);
        return p.container;
      }

      for (final layout in const <String>[
        'classic',
        'upNext',
        'justTheMusic',
        'coverFirst',
      ]) {
        testWidgets('$layout: the top bar is live at rest and gone at full', (
          tester,
        ) async {
          tester.view.padding = const FakeViewPadding(top: statusBar);
          tester.view.viewPadding = const FakeViewPadding(top: statusBar);
          addTearDown(tester.view.resetPadding);
          addTearDown(tester.view.resetViewPadding);
          final p = await pump(tester, const Size(390, 844), layout: layout);
          expect(barLive(tester), isTrue, reason: 'rest');
          final stack = p.container.read(playerOverlayStackProvider.notifier);
          stack.expand();
          stack.showQueue();
          await tester.pumpAndSettle();
          expect(barLive(tester), isFalse, reason: 'full');
          stack.hideQueue();
          await tester.pumpAndSettle();
          expect(barLive(tester), isTrue, reason: 'back at rest');
        }, skip: !sqliteAvailable);

        testWidgets('$layout: the sheet spans the screen and its pill clears '
            'the status bar', (tester) async {
          await openFull(tester, layout);
          expect(
            tester.getRect(find.byType(NowPlayingQueueSheet)).top,
            0,
            reason: 'the sheet reaches the screen top',
          );
          expect(
            tester.getTopLeft(sheetPill).dy,
            closeTo(statusBar + 8, 0.5),
            reason: 'the pill sits one gap under the status bar',
          );
        }, skip: !sqliteAvailable);

        testWidgets('$layout: a drag down from the pill in the old top-bar '
            'band moves the sheet, not the player', (tester) async {
          final container = await openFull(tester, layout);
          final pill = tester.getCenter(sheetPill);
          expect(pill.dy, lessThan(statusBar + 18), reason: 'the old bar band');
          final g = await tester.startGesture(pill);
          for (var i = 0; i < 12; i++) {
            await g.moveBy(const Offset(0, 40));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await g.up();
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.byType(QueueSheet), findsNothing);
          expect(container.read(playerSheetExpandedProvider), isTrue);
          expect(container.read(queueOverlayVisibleProvider), isFalse);
        }, skip: !sqliteAvailable);
      }

      testWidgets('Classic mid-drag: the bar is dead only while the sheet '
          'overlaps it', (tester) async {
        await openFull(tester, 'classic');
        expect(barLive(tester), isFalse, reason: 'full');
        final g = await tester.startGesture(tester.getCenter(sheetPill));
        await g.moveBy(const Offset(0, 8));
        await tester.pump(const Duration(milliseconds: 16));
        expect(barLive(tester), isFalse, reason: 'sheet top 8 dp down');
        await g.moveBy(const Offset(0, 150));
        await tester.pump(const Duration(milliseconds: 16));
        expect(barLive(tester), isTrue, reason: 'sheet top clear of the bar');
        await g.up();
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }, skip: !sqliteAvailable);

      for (final brightness in Brightness.values) {
        testWidgets('Classic ${brightness.name}: status icons follow the '
            'sheet surface', (tester) async {
          await openFull(tester, 'classic', brightness: brightness);
          final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
            find.descendant(
              of: find.byType(NowPlayingQueueSheet),
              matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
            ),
          );
          final surface = Theme.of(
            tester.element(find.byType(NowPlayingQueueSheet)),
          ).colorScheme.surfaceContainerLow;
          final onLight =
              ThemeData.estimateBrightnessForColor(surface) == Brightness.light;
          expect(region.sized, isTrue);
          // The region under the bottom edge also styles the navigation bar.
          expect(
            region.value.systemNavigationBarColor,
            navisSystemBarStyle(
              Theme.of(tester.element(find.byType(NowPlayingQueueSheet)))
                  .brightness,
            ).systemNavigationBarColor,
          );
          expect(
            region.value.statusBarIconBrightness,
            onLight ? Brightness.dark : Brightness.light,
          );
        }, skip: !sqliteAvailable);
      }

      testWidgets('Classic casting: the cast pill goes with the top bar', (
        tester,
      ) async {
        final p = await pump(
          tester,
          const Size(390, 844),
          layout: 'classic',
          cast: true,
          casting: true,
        );
        expect(
          find.byType(CastPlayingPill).hitTestable(),
          findsOneWidget,
          reason: 'live at rest',
        );
        final stack = p.container.read(playerOverlayStackProvider.notifier);
        stack.expand();
        stack.showQueue();
        await tester.pumpAndSettle();
        expect(find.byType(CastPlayingPill).hitTestable(), findsNothing);
      }, skip: !sqliteAvailable);
    });

    testWidgets('golden tablet 1280x800', (tester) async {
      await upNextGolden(
        tester,
        'now_playing_up_next_1280x800',
        const Size(1280, 800),
        wide: true,
        playback: playbackAt(1, length: 12),
      );
    }, skip: !sqliteAvailable);

    testWidgets('golden tablet 800x1280', (tester) async {
      await upNextGolden(
        tester,
        'now_playing_up_next_800x1280',
        const Size(800, 1280),
        wide: true,
        playback: playbackAt(1, length: 12),
      );
    }, skip: !sqliteAvailable);
  });

  group('A3 desktop split gate', () {
    for (final (scale, size, split) in const <(double, Size, bool)>[
      (1.0, Size(1280, 645), true),
      (1.0, Size(1280, 644), false),
      (1.3, Size(1280, 825), true),
      (1.3, Size(1280, 824), false),
    ]) {
      testWidgets('desktop ${size.width.toInt()}x${size.height.toInt()} at '
          '${scale}x text is ${split ? 'split' : 'standard'}', (tester) async {
        setAdaptiveTestViewport(tester, size);
        final container = _createContainer();
        container.read(nowPlayingTestPlaybackProvider.notifier).state =
            _songPlayback;
        await _pumpNowPlaying(
          tester,
          container,
          wideEmbeddedMode: true,
          desktopRuntime: true,
          textScaler: TextScaler.linear(scale),
        );
        expect(
          find.byWidgetPredicate((w) {
            final key = w.key;
            return key is ValueKey<String> &&
                key.value.startsWith('split-cover-');
          }),
          split ? findsOneWidget : findsNothing,
        );
      }, skip: !sqliteAvailable);
    }
  });

  // N2d: Just the Music (D2 = dispatch, bodies, surface and long-press; D3 =
  // the settings-sheet quick row). Own pump because the N2b/N2c
  // ones are local to their groups; the file-level helpers are reused.
  group('N2d Just the Music', () {
    const item = MediaItem(
      id: 'song-1',
      title: 'Midnight Drive',
      artist: 'The Night Owls',
      album: 'City Lights',
    );
    const song = SongsTableData(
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
    final radio = _songPlayback.copyWith(
      radioStation: const RadioStationMetadata(
        stationId: 'radio-1',
        stationName: 'Night Drive FM',
        streamUrl: 'https://example.com/radio',
      ),
    );
    Finder byKey(String key) => find.byKey(ValueKey<String>(key));
    // Bounded pumps: a long title scrolls forever (#569), so no pumpAndSettle.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    final castAction = byKey('nowPlayingCastAction');
    final row = find.byType(NowPlayingActionRow);
    final rowCast = find.descendant(of: row, matching: find.byType(CastButton));
    final rowEq = find.descendant(
      of: row,
      matching: byKey('nowPlayingEqualizerButton'),
    );

    FakeCastController livingRoom() {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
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
      return fake;
    }

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      String layout = 'justTheMusic',
      PlaybackSnapshot? playback,
      bool wide = false,
      bool compactWideLandscape = false,
      bool desktop = false,
      bool cast = true,
      bool casting = false,
      bool eqSupported = true,
      TextScaler? textScaler,
      VoidCallback? onShowQueue,
      List<Override> overrides = const <Override>[],
      AppNoticeController? notices,
      bool legacyMix = false,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final fake = casting ? livingRoom() : FakeCastController();
      if (!casting) addTearDown(fake.dispose);
      final container = _createContainer(
        overrides: <Override>[
          currentMediaItemProvider.overrideWithValue(const AsyncData(item)),
          songByIdProvider.overrideWith(
            (ref, id) => Stream<SongsTableData?>.value(song),
          ),
          playbackPositionProvider.overrideWith(
            (ref) => Stream<Duration>.value(_songPlayback.position),
          ),
          eqCapabilitiesProvider.overrideWithValue(
            eqSupported ? EqCapabilities.available : EqCapabilities.unavailable,
          ),
          equalizerProvider.overrideWith(FakeEqController.new),
          castingEnabledProvider.overrideWithValue(cast),
          castControllerProvider.overrideWithValue(fake),
          if (legacyMix) ...<Override>[
            preferredMixModeProvider.overrideWithValue(
              PreferredMixMode.legacyInstantMix,
            ),
          ],
          ...overrides,
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          playback ?? _songPlayback;
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateNowPlayingLayout(layout);
      if (legacyMix) {
        await tester.runAsync(
          () => container
              .read(settingsRepositoryProvider)
              .setPreferredMixMode(PreferredMixMode.legacyInstantMix),
        );
      }
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: wide,
        compactWideLandscapeMode: compactWideLandscape,
        desktopRuntime: desktop,
        platform: desktop ? TargetPlatform.linux : TargetPlatform.android,
        textScaler: textScaler,
        onShowQueue: onShowQueue,
        notices: notices,
      );
      expect(tester.takeException(), isNull);
      return container;
    }

    final transportPlay = find.descendant(
      of: find.byType(NowPlayingTransport),
      matching: find.byType(FilledButton),
    );
    final cover = find.byWidgetPredicate(
      (w) => w is CoverArtImage && w.shape == ArtworkShapeRole.nowPlaying,
    );

    /// What Classic can never satisfy (R1 #2): no chip, no top-bar cast, a
    /// big Play, Previous and Next equal. `scaled` is the FittedBox case: only
    /// relative sizes are asserted.
    void expectQuiet(
      WidgetTester tester, {
      required bool tablet,
      bool scaled = false,
    }) {
      expect(find.byType(NowPlayingInfoChip), findsNothing);
      expect(castAction, findsNothing);
      final play = tester.getSize(transportPlay);
      final prev = tester.getSize(find.byTooltip('Previous'));
      final next = tester.getSize(find.byTooltip('Next'));
      expect(prev, next);
      if (scaled) {
        expect(play.width, greaterThan(prev.width));
      } else {
        expect(play.width, greaterThanOrEqualTo(tablet ? 96 : 88));
        expect(play.height, play.width);
      }
    }

    void expectOnScreen(WidgetTester tester, Size size, Finder f) {
      final r = tester.getRect(f);
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(size.width));
      expect(r.bottom, lessThanOrEqualTo(size.height));
    }

    group('D2 body', () {
      testWidgets('(a) phone 390x844: cover, title alone and centred, seek, '
          'big transport, quiet row with Like, nothing else', (tester) async {
        await pump(tester, const Size(390, 844));
        expectQuiet(tester, tablet: false);
        for (final f in <Finder>[
          cover,
          find.text('Midnight Drive'),
          byKey('nowPlayingLikeAction'),
          byKey('nowPlayingSeekSlider'),
          find.byTooltip('Pause'),
          find.byTooltip('Previous'),
          find.byTooltip('Next'),
          byKey('nowPlayingQueueAction'),
          byKey('nowPlayingLyricsAction'),
          byKey('nowPlayingSettingsAction'),
        ]) {
          expect(f.hitTestable(), findsOneWidget);
        }
        // NP-o1: no Like beside the title; it is slot 2 of the row below.
        expect(
          tester.getCenter(find.text('Midnight Drive')).dx,
          closeTo(195, 1),
        );
        expect(
          tester.getCenter(byKey('nowPlayingLikeAction')).dy,
          greaterThan(tester.getCenter(find.text('Midnight Drive')).dy),
        );
        for (final k in const [
          'nowPlayingEqualizerButton',
          'nowPlayingMixButton',
          'nowPlayingSpeedButton',
        ]) {
          expect(
            find.descendant(
              of: find.byType(NowPlayingTransport),
              matching: byKey(k),
            ),
            findsNothing,
            reason: k,
          );
        }
        expect(find.byTooltip('Repeat Off'), findsNothing);
      }, skip: !sqliteAvailable);

      testWidgets('(a) the cover follows Now Playing Art Shape', (
        tester,
      ) async {
        final container = await pump(tester, const Size(390, 844));
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateNowPlayingArtShape('circle');
        await tester.pump(const Duration(milliseconds: 300));
        expectQuiet(tester, tablet: false);
        final tile = tester.widget<Container>(
          find.descendant(of: cover, matching: find.byType(Container)).first,
        );
        expect((tile.decoration! as BoxDecoration).shape, BoxShape.circle);
      }, skip: !sqliteAvailable);

      for (final (size, scale) in <(Size, double)>[
        (const Size(320, 568), 1.0),
        (const Size(360, 640), 1.3),
        (const Size(375, 667), 1.3),
        (const Size(430, 932), 1.0),
        (const Size(320, 568), 2.0),
      ]) {
        testWidgets(
          '(a) phone ${size.width.toInt()}x${size.height.toInt()} x$scale: no '
          'overflow, cover >= floor, row on screen, not Classic',
          (tester) async {
            await pump(tester, size, textScaler: TextScaler.linear(scale));
            expectQuiet(tester, tablet: false, scaled: scale >= 2);
            // The cover takes what the controls leave and is hidden under 80.
            if (scale >= 2) {
              expect(cover, findsNothing);
            } else {
              expect(
                tester.getSize(cover.first).shortestSide,
                greaterThanOrEqualTo(NowPlayingPhoneLayout.artFloorMin),
              );
            }
            expectOnScreen(tester, size, byKey('nowPlayingSettingsAction'));
            expectOnScreen(tester, size, byKey('nowPlayingQueueAction'));
          },
          skip: !sqliteAvailable,
        );
      }

      testWidgets('(b) phone, flag on: no top-bar cast; cast in the row', (
        tester,
      ) async {
        await pump(tester, const Size(390, 844));
        expect(castAction, findsNothing);
        expect(rowCast, findsOneWidget);
        // Cast, Queue, Like, Lyrics, Settings: Cast is slot 1 (owner
        // 2026-12-11 overrides NP-o1 slot order).
        expect(
          tester.getCenter(rowCast).dx,
          lessThan(tester.getCenter(byKey('nowPlayingQueueAction')).dx),
        );
      }, skip: !sqliteAvailable);

      testWidgets('(b) casting: the row cast glows with no device name, no '
          'top pill', (tester) async {
        await pump(tester, const Size(390, 844), casting: true);
        expect(castAction, findsNothing);
        expect(find.text('Living Room'), findsNothing);
        expect(
          find.descendant(
            of: rowCast,
            matching: find.byKey(const ValueKey<String>('castGlowIcon')),
          ),
          findsOneWidget,
        );
      }, skip: !sqliteAvailable);

      for (final size in const <Size>[Size(390, 844), Size(320, 568)]) {
        testWidgets('(c) radio ${size.width.toInt()}: Play + Stop, row = '
            'Equalizer + Cast, no Like, seek or Settings', (tester) async {
          await pump(tester, size, playback: radio);
          expectOnlyPlayStop(tester);
          expect(rowEq, findsOneWidget);
          expect(rowCast, findsOneWidget);
          // Cast first, then the Equalizer.
          expect(
            tester.getCenter(rowCast).dx,
            lessThan(tester.getCenter(rowEq).dx),
          );
          expect(byKey('nowPlayingLikeAction'), findsNothing);
          expect(byKey('nowPlayingSeekSlider'), findsNothing);
          expect(byKey('nowPlayingSettingsAction'), findsNothing);
          expect(find.byType(NowPlayingInfoChip), findsNothing);
          expect(castAction, findsNothing);
        }, skip: !sqliteAvailable);
      }

      testWidgets('(c) radio, cast off: the Equalizer alone collapses to the '
          'centre', (tester) async {
        await pump(tester, const Size(390, 844), playback: radio, cast: false);
        expect(tester.takeException(), isNull);
        expect(rowEq, findsOneWidget);
        expect(tester.getCenter(rowEq).dx, closeTo(195, 1));
      }, skip: !sqliteAvailable);

      testWidgets('(c) radio casting: the row Cast glows, no device name', (
        tester,
      ) async {
        await pump(
          tester,
          const Size(390, 844),
          playback: radio,
          casting: true,
        );
        expect(find.text('Living Room'), findsNothing);
        expect(
          find.descendant(
            of: rowCast,
            matching: find.byKey(const ValueKey<String>('castGlowIcon')),
          ),
          findsOneWidget,
        );
        expect(castAction, findsNothing);
      }, skip: !sqliteAvailable);

      for (final (name, eqSupported, blocked) in <(String, bool, bool)>[
        ('EQ unsupported', false, false),
        ('Cast blocks EQ', true, true),
      ]) {
        testWidgets('(c) radio, $name: the row holds Cast only, centred', (
          tester,
        ) async {
          await pump(
            tester,
            const Size(390, 844),
            playback: radio,
            eqSupported: eqSupported,
            overrides: <Override>[
              if (blocked)
                castFeatureUnavailableProvider(CastFeature.eq)
                    .overrideWithValue(true),
            ],
          );
          expect(rowEq, findsNothing);
          expect(rowCast, findsOneWidget);
          expect(tester.getCenter(rowCast).dx, closeTo(195, 1));
        }, skip: !sqliteAvailable);
      }

      testWidgets('(d) a long press on the title opens Track Info', (
        tester,
      ) async {
        await pump(tester, const Size(390, 844));
        expect(find.byType(MediaInfoView), findsNothing);
        await tester.longPress(find.text('Midnight Drive'));
        await settle(tester);
        expect(find.byType(MediaInfoView), findsOneWidget);
      }, skip: !sqliteAvailable);

      testWidgets('(d) radio: a long press on the title does nothing', (
        tester,
      ) async {
        await pump(tester, const Size(390, 844), playback: radio);
        expectOnlyPlayStop(tester);
        await tester.longPress(find.text('Night Drive FM').first);
        await settle(tester);
        expect(find.byType(MediaInfoView), findsNothing);
        expect(find.byType(NowPlayingInfoChip), findsNothing);
      }, skip: !sqliteAvailable);

      testWidgets('(e) the Lyrics button swaps the cover for lyrics; the '
          'controls stay put', (tester) async {
        await pump(
          tester,
          const Size(390, 844),
          overrides: <Override>[
            lyricsProvider.overrideWith(
              (ref, songId) async => const LyricsResolution(
                lyrics: LyricsList(value: 'First line'),
                source: LyricsSource.serverPlain,
              ),
            ),
          ],
        );
        final before = tester.getRect(transportPlay);
        expect(find.byType(PlaybackLyricsContent), findsNothing);
        await tester.tap(byKey('nowPlayingLyricsAction'));
        await tester.pump(const Duration(milliseconds: 600));
        expect(find.byType(PlaybackLyricsContent), findsOneWidget);
        expect(tester.getRect(transportPlay), before);
        expectQuiet(tester, tablet: false);
      }, skip: !sqliteAvailable);

      for (final (size, wide) in <(Size, bool)>[
        (const Size(1280, 800), true),
        (const Size(800, 1280), true),
        (const Size(880, 800), true),
        (const Size(951, 669), true),
      ]) {
        testWidgets(
          '(f) tablet ${size.width.toInt()}x${size.height.toInt()}: column '
          '<= 440, cover >= 120, big Play, no overflow',
          (tester) async {
            await pump(tester, size, wide: wide);
            expectQuiet(tester, tablet: true);
            expect(
              tester.getSize(byKey('nowPlayingSeekSlider')).width,
              lessThanOrEqualTo(440),
            );
            expect(
              tester.getSize(cover.first).shortestSide,
              greaterThanOrEqualTo(120),
            );
            expectOnScreen(tester, size, byKey('nowPlayingSettingsAction'));
          },
          skip: !sqliteAvailable,
        );
      }

      testWidgets('(f) tablet 1280x800: swipe up on the body shows the queue', (
        tester,
      ) async {
        var queue = 0;
        await pump(
          tester,
          const Size(1280, 800),
          wide: true,
          onShowQueue: () => queue++,
        );
        expectQuiet(tester, tablet: true);
        await tester.fling(
          find.text('Midnight Drive'),
          const Offset(0, -300),
          1500,
        );
        await settle(tester);
        expect(queue, 1);
      }, skip: !sqliteAvailable);

      for (final (name, desktop, compactWide, size)
          in <(String, bool, bool, Size)>[
            ('desktop runtime', true, false, Size(1280, 800)),
            ('compact-wide landscape', false, true, Size(844, 390)),
          ]) {
        testWidgets('(g) $name renders Classic like the classic layout', (
          tester,
        ) async {
          await pump(
            tester,
            size,
            layout: 'classic',
            desktop: desktop,
            compactWideLandscape: compactWide,
            wide: !desktop,
          );
          final chips = find.byType(NowPlayingInfoChip).evaluate().length;
          final cast = castAction.evaluate().length;
          final prev = find.byTooltip('Previous').evaluate().length;
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 1));
          await pump(
            tester,
            size,
            desktop: desktop,
            compactWideLandscape: compactWide,
            wide: !desktop,
          );
          expect(find.byType(NowPlayingInfoChip).evaluate().length, chips);
          expect(castAction.evaluate().length, cast);
          expect(find.byTooltip('Previous').evaluate().length, prev);
        }, skip: !sqliteAvailable);
      }
    });

    group('D3 settings sheet', () {
      final tiles = <String>[
        for (final t in const ['eq', 'mix', 'repeat', 'speed'])
          'nowPlayingQuickToggle-$t',
      ];
      Finder tile(String t) => byKey('nowPlayingQuickToggle-$t');

      Future<ProviderContainer> openSheet(
        WidgetTester tester, {
        Size size = const Size(390, 844),
        String layout = 'justTheMusic',
        List<Override> overrides = const <Override>[],
        TextScaler? textScaler,
        bool eqSupported = true,
        bool legacyMix = false,
        PlaybackSnapshot? playback,
        AppNoticeController? notices,
      }) async {
        final container = await pump(
          tester,
          size,
          layout: layout,
          overrides: overrides,
          textScaler: textScaler,
          eqSupported: eqSupported,
          legacyMix: legacyMix,
          playback: playback,
          notices: notices,
        );
        await tester.tap(byKey('nowPlayingSettingsAction'));
        await settle(tester);
        expect(
          byKey('nowPlayingSettingsSheet'),
          findsOneWidget,
          reason: 'sheet open',
        );
        return container;
      }

      testWidgets('(a) four tiles in order replace the Sound section', (
        tester,
      ) async {
        await openSheet(tester);
        final xs = <double>[
          for (final t in tiles) tester.getCenter(byKey(t)).dx,
        ];
        expect(xs, hasLength(4));
        for (var i = 1; i < xs.length; i++) {
          expect(xs[i], greaterThan(xs[i - 1]));
        }
        expect(find.text('Sound'), findsNothing);
        expect(find.byType(EqQuickCard), findsNothing);
        expect(find.text('Rating'), findsOneWidget);
        expect(find.text('Track Info'), findsOneWidget);
        expect(find.textContaining('Go to'), findsWidgets);
      }, skip: !sqliteAvailable);

      testWidgets('(h) Classic at 320 keeps the Sound section, no tiles', (
        tester,
      ) async {
        await openSheet(tester, size: const Size(320, 844), layout: 'classic');
        expect(find.text('Sound'), findsOneWidget);
        expect(find.byType(EqQuickCard), findsOneWidget);
        for (final t in tiles) {
          expect(byKey(t), findsNothing);
        }
      }, skip: !sqliteAvailable);

      testWidgets('(b) Repeat cycles off, all, one in place; the sheet stays '
          'open', (tester) async {
        late ProviderContainer container;
        final modes = <AudioServiceRepeatMode>[];
        final handler = _RepeatSpyHandler((mode) {
          modes.add(mode);
          container.read(nowPlayingTestPlaybackProvider.notifier).state =
              _songPlayback.copyWith(repeatMode: mode);
        });
        container = await openSheet(
          tester,
          overrides: <Override>[
            audioHandlerProvider.overrideWithValue(handler),
          ],
        );
        expect(
          find.descendant(
            of: tile('repeat'),
            matching: find.text('Repeat Off'),
          ),
          findsOneWidget,
        );
        await tester.tap(tile('repeat'));
        await settle(tester);
        expect(modes, [AudioServiceRepeatMode.all]);
        expect(
          find.descendant(
            of: tile('repeat'),
            matching: find.text('Repeat All'),
          ),
          findsOneWidget,
        );
        await tester.tap(tile('repeat'));
        await settle(tester);
        expect(modes.last, AudioServiceRepeatMode.one);
        expect(byKey('nowPlayingSettingsSheet'), findsOneWidget);
      }, skip: !sqliteAvailable);

      testWidgets('(c) Speed closes the sheet, then Speed & Pitch opens', (
        tester,
      ) async {
        await openSheet(
          tester,
          overrides: <Override>[
            audioHandlerProvider.overrideWithValue(InertPlaybackHandler()),
          ],
        );
        await tester.tap(tile('speed'));
        await settle(tester);
        expect(byKey('nowPlayingSettingsSheet'), findsNothing);
        expect(byKey('playbackAdjustmentQuickPanel'), findsOneWidget);
      }, skip: !sqliteAvailable);

      testWidgets('(c) Equalizer closes the sheet, then the EQ panel opens', (
        tester,
      ) async {
        await openSheet(tester);
        await tester.tap(tile('eq'));
        await settle(tester);
        expect(byKey('nowPlayingSettingsSheet'), findsNothing);
        expect(byKey('equalizerQuickPanel'), findsOneWidget);
      }, skip: !sqliteAvailable);

      void expectDisabled(WidgetTester tester, String t) {
        final node = tester.getSemantics(tile(t));
        expect(
          node.getSemanticsData().hint,
          contains('Not available while casting'),
        );
        expect(
          find.descendant(
            of: tile(t),
            matching: find.byTooltip('Not available while casting'),
          ),
          findsWidgets,
        );
      }

      for (final (t, feature, panel) in <(String, CastFeature, String)>[
        ('speed', CastFeature.speed, 'playbackAdjustmentQuickPanel'),
        ('eq', CastFeature.eq, 'equalizerQuickPanel'),
      ]) {
        testWidgets('(d/e) cast blocks $t: disabled, same reason, tap inert', (
          tester,
        ) async {
          final handle = tester.ensureSemantics();
          await openSheet(
            tester,
            overrides: <Override>[
              castFeatureUnavailableProvider(feature).overrideWithValue(true),
              audioHandlerProvider.overrideWithValue(InertPlaybackHandler()),
            ],
          );
          expectDisabled(tester, t);
          await tester.tap(tile(t), warnIfMissed: false);
          await settle(tester);
          expect(byKey('nowPlayingSettingsSheet'), findsOneWidget);
          expect(byKey(panel), findsNothing);
          handle.dispose();
        }, skip: !sqliteAvailable);
      }

      testWidgets('(f) casting, speed allowed and EQ blocked: speed enabled, '
          'EQ disabled', (tester) async {
        final handle = tester.ensureSemantics();
        await openSheet(
          tester,
          overrides: <Override>[
            castActiveProvider.overrideWithValue(true),
            castFeatureUnavailableProvider(CastFeature.speed)
                .overrideWithValue(false),
            castFeatureUnavailableProvider(CastFeature.eq)
                .overrideWithValue(true),
            audioHandlerProvider.overrideWithValue(InertPlaybackHandler()),
          ],
        );
        expectDisabled(tester, 'eq');
        await tester.tap(tile('speed'));
        await settle(tester);
        expect(byKey('playbackAdjustmentQuickPanel'), findsOneWidget);
        handle.dispose();
      }, skip: !sqliteAvailable);

      testWidgets('(f2) EQ unsupported: disabled with the unsupported reason', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        await openSheet(tester, eqSupported: false);
        expect(
          tester.getSemantics(tile('eq')).getSemanticsData().hint,
          contains('unavailable'),
        );
        await tester.tap(tile('eq'), warnIfMissed: false);
        await settle(tester);
        expect(byKey('equalizerQuickPanel'), findsNothing);
        handle.dispose();
      }, skip: !sqliteAvailable);

      testWidgets('(f3) the sheet is open on a song and playback turns to '
          'radio: the tiles go, nothing throws', (tester) async {
        final container = await openSheet(tester);
        expect(tile('eq'), findsOneWidget);
        container.read(nowPlayingTestPlaybackProvider.notifier).state = radio;
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));
        for (final t in tiles) {
          expect(byKey(t), findsNothing);
        }
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);

      testWidgets('(g) Mix tile starts the mix from the current song', (
        tester,
      ) async {
        final spy = _SpyInstantMixNotifier();
        await openSheet(
          tester,
          legacyMix: true,
          overrides: <Override>[instantMixProvider.overrideWith(() => spy)],
        );
        await tester.tap(tile('mix'));
        await tester.pump();
        expect(spy.activations, <String>['song-1']);
      }, skip: !sqliteAvailable);

      testWidgets('(g) Mix tile on a remote song shows no notice', (
        tester,
      ) async {
        final spy = _SpyInstantMixNotifier();
        final notices = AppNoticeController();
        addTearDown(notices.dispose);
        await openSheet(
          tester,
          legacyMix: true,
          notices: notices,
          playback: _songPlayback.copyWith(
            queueSongIds: const <String>['ext-remote-1'],
            currentSongId: 'ext-remote-1',
          ),
          overrides: <Override>[
            instantMixProvider.overrideWith(() => spy),
            subsonicApiProvider.overrideWithValue(
              LibraryCopyApiClient(const {}),
            ),
          ],
        );
        // Dimmed but still focusable and tappable, with the reason as a hint.
        final mixSemantics = tester.getSemantics(tile('mix'));
        expect(mixSemantics.hasFlag(SemanticsFlag.isEnabled), isTrue);
        expect(
          mixSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
          isTrue,
        );
        expect(
          mixSemantics.hint,
          'Instant Mix requires a locally scanned track.',
        );
        await tester.tap(tile('mix'));
        await tester.pump(const Duration(seconds: 7));
        expect(spy.activations, isEmpty);
        expect(notices.notice, isNull);
      }, skip: !sqliteAvailable);

      for (final scale in const <double>[1.3, 2]) {
        testWidgets('(i) 320 x$scale text: no overflow, labels <= 2 lines', (
          tester,
        ) async {
          await openSheet(
            tester,
            size: const Size(320, 844),
            textScaler: TextScaler.linear(scale),
          );
          expect(tester.takeException(), isNull);
          for (final t in tiles) {
            expect(byKey(t), findsOneWidget);
            final label = tester.renderObject<RenderParagraph>(
              find.descendant(of: byKey(t), matching: find.byType(Text)).last,
            );
            final lines = TextPainter(
              text: label.text,
              textDirection: TextDirection.ltr,
              textScaler: label.textScaler,
            )..layout(maxWidth: label.size.width);
            expect(lines.computeLineMetrics().length, lessThanOrEqualTo(2));
            lines.dispose();
          }
        }, skip: !sqliteAvailable);
      }

      testWidgets('golden: the sheet with quick tiles, speed blocked', (
        tester,
      ) async {
        await openSheet(
          tester,
          overrides: <Override>[
            castFeatureUnavailableProvider(CastFeature.speed)
                .overrideWithValue(true),
          ],
        );
        expect(tile('speed'), findsOneWidget);
        await expectLater(
          find.byType(BottomSheet),
          matchesGoldenFile(
            'goldens/now_playing_settings_quick_toggles_390x844.png',
          ),
        );
      }, skip: !sqliteAvailable);
    });

    // Goldens of the Just the Music bodies (phase 4).
    for (final (name, size, opts) in <(String, Size, Map<String, Object?>)>[
      ('now_playing_just_the_music_phone_390x844', const Size(390, 844), {}),
      (
        'now_playing_just_the_music_phone_390x844_radio',
        const Size(390, 844),
        {'radio': true},
      ),
      (
        'now_playing_just_the_music_phone_390x844_casting',
        const Size(390, 844),
        {'casting': true},
      ),
      (
        'now_playing_just_the_music_1280x800',
        const Size(1280, 800),
        {'wide': true},
      ),
      (
        'now_playing_just_the_music_800x1280',
        const Size(800, 1280),
        {'wide': true},
      ),
    ]) {
      testWidgets('golden $name', (tester) async {
        await pump(
          tester,
          size,
          playback: opts['radio'] == true ? radio : null,
          wide: opts['wide'] == true,
          casting: opts['casting'] == true,
        );
        await expectLater(
          find.byType(NowPlayingScreen),
          matchesGoldenFile('goldens/$name.png'),
        );
      }, skip: !sqliteAvailable);
    }
  });
  // N3 E4: the entrance on a real sheet. Never the plain pump: outside
  // a sheet `progressOf` is null and nothing is wrapped.
  group('N3 sheet-hosted entrance (E4)', () {
    const item = MediaItem(
      id: 'song-1',
      title: 'Midnight Drive',
      artist: 'The Night Owls',
      album: 'City Lights',
    );
    const song = SongsTableData(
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
    const mini = Key('n3-mini');
    const groups = <String>['cover', 'meta', 'transport', 'actions'];
    Finder entr(String g) =>
        find.byKey(ValueKey<String>('nowPlayingEntrance.$g'));
    // The wrapper is keyed per group and there can be several of one group:
    // always check every match.
    List<Opacity> opacities(WidgetTester t, String g) =>
        t.widgetList<Opacity>(entr(g)).toList();
    Matrix4 matrix(WidgetTester t, String g, int i) => t
        .widget<Transform>(
          find
              .descendant(of: entr(g).at(i), matching: find.byType(Transform))
              .first,
        )
        .transform;

    Future<ValueNotifier<double>> pumpInSheet(
      WidgetTester tester, {
      required String layout,
      Size size = const Size(390, 844),
      bool reduce = false,
      bool compactWide = false,
      PlaybackSnapshot? playback,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = _createContainer(
        overrides: <Override>[
          currentMediaItemProvider.overrideWithValue(const AsyncData(item)),
          songByIdProvider.overrideWith(
            (ref, id) => Stream<SongsTableData?>.value(song),
          ),
          playbackPositionProvider.overrideWith(
            (ref) => Stream<Duration>.value(_songPlayback.position),
          ),
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          playback ??
          _songPlayback.copyWith(queueSongIds: <String>['song-1', 'song-2']);
      await container
          .read(navisDatabaseProvider)
          .appSettingsDao
          .updateNowPlayingLayout(layout);
      final progress = ValueNotifier<double>(0);
      var expanded = false;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.android),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduce),
              child: child!,
            ),
            home: _maybeDesktopScope(
              tester,
              false,
              Scaffold(
                body: StatefulBuilder(
                  builder: (context, setState) => ExpandablePlayerSheet(
                    isExpanded: expanded,
                    onExpand: () => setState(() => expanded = true),
                    onCollapse: () => setState(() => expanded = false),
                    onProgressChanged: (v) => progress.value = v,
                    miniPlayer: const SizedBox(
                      key: mini,
                      height: kMiniPlayerHeight,
                    ),
                    fullPlayer: NowPlayingScreen(
                      compactWideLandscapeMode: compactWide,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return progress;
    }

    for (final layout in <String>[
      'classic',
      'coverFirst',
      'upNext',
      'justTheMusic',
    ]) {
      testWidgets('$layout 390x844: groups follow the sheet progress', (
        tester,
      ) async {
        final progress = await pumpInSheet(tester, layout: layout);
        var g = await dragSheetTo(
          tester,
          find.byKey(mini),
          () => progress.value,
          0.5,
        );
        expect(progress.value, lessThan(0.6));
        for (final grp in groups) {
          expect(entr(grp), findsWidgets, reason: '$layout $grp key');
          for (final o in opacities(tester, grp)) {
            // AR1: the cover is already fully in; the text rows wait for 0.6.
            expect(
              o.opacity,
              grp == 'cover' ? 1 : 0,
              reason: '$layout $grp below 0.6',
            );
          }
        }
        g = await dragSheetTo(
          tester,
          find.byKey(mini),
          () => progress.value,
          0.76,
          gesture: g,
        );
        expect(progress.value, inExclusiveRange(0.7, 0.85));
        for (var i = 0; i < opacities(tester, 'meta').length; i++) {
          expect(
            matrix(tester, 'meta', i).getTranslation().y,
            inExclusiveRange(0, 12),
          );
        }
        for (final o in opacities(tester, 'actions')) {
          expect(o.opacity, lessThan(1));
        }
        if (layout == 'upNext') {
          expect(
            find.descendant(
              of: entr('actions'),
              matching: find.byType(NowPlayingUpNextPeek),
            ),
            findsWidgets,
          );
        }
        await g.up();
        // Fixed pumps, not pumpAndSettle: Just the Music's larger title
        // overflows its row and the marquee repeats forever (#569).
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(progress.value, 1);
        for (final grp in groups) {
          final list = opacities(tester, grp);
          for (var i = 0; i < list.length; i++) {
            expect(list[i].opacity, 1.0, reason: '$layout $grp at rest');
            final m = matrix(tester, grp, i);
            expect(m.getTranslation().y, 0.0);
            expect(m.storage[0], 1.0);
          }
        }
      });
    }

    for (final layout in <String>['classic', 'upNext']) {
      testWidgets('$layout 800x1280 (classicWide in a sheet): four groups', (
        tester,
      ) async {
        final progress = await pumpInSheet(
          tester,
          layout: layout,
          size: const Size(800, 1280),
        );
        final g = await dragSheetTo(
          tester,
          find.byKey(mini),
          () => progress.value,
          0.76,
        );
        for (final grp in groups) {
          expect(entr(grp), findsWidgets, reason: '$layout $grp mid-drag');
        }
        await g.up();
        await tester.pumpAndSettle();
        for (final grp in groups) {
          final list = opacities(tester, grp);
          for (var i = 0; i < list.length; i++) {
            expect(list[i].opacity, 1.0, reason: '$layout $grp at rest');
            final m = matrix(tester, grp, i);
            expect(m.getTranslation().y, 0.0);
            expect(m.storage[0], 1.0);
          }
        }
      });
    }

    testWidgets('radio in a sheet: no actions group, no crash', (tester) async {
      final radio = _songPlayback.copyWith(
        radioStation: const RadioStationMetadata(
          stationId: 'radio-1',
          stationName: 'Night Drive FM',
          streamUrl: 'https://example.com/radio',
        ),
      );
      final progress = await pumpInSheet(
        tester,
        layout: 'classic',
        playback: radio,
      );
      final g = await dragSheetTo(
        tester,
        find.byKey(mini),
        () => progress.value,
        0.76,
      );
      expect(entr('cover'), findsWidgets);
      expect(tester.takeException(), isNull);
      await g.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    for (final layout in <String>['classic', 'justTheMusic']) {
      testWidgets('$layout reduced: opacity fades, nothing moves or scales', (
        tester,
      ) async {
        final progress = await pumpInSheet(
          tester,
          layout: layout,
          reduce: true,
        );
        final g = await dragSheetTo(
          tester,
          find.byKey(mini),
          () => progress.value,
          0.8,
        );
        expect(entr('cover'), findsWidgets, reason: 'entrance key');
        // The cover is fully in by 0.5 (AR1); the action row still fades.
        for (final o in opacities(tester, 'actions')) {
          expect(o.opacity, inExclusiveRange(0, 1));
        }
        for (final grp in groups) {
          final n = opacities(tester, grp).length;
          for (var i = 0; i < n; i++) {
            expect(matrix(tester, grp, i).isIdentity(), isTrue, reason: grp);
          }
        }
        await g.up();
        await tester.pumpAndSettle();
      });
    }

    // Pin (R1-7): compact-wide is sheet-hosted but not wrapped. Green at
    // baseline; it turns red only if a wrapper leaks into the shared locals.
    // Matches by type name so the file compiles before phase 2.
    testWidgets('compact-wide 800x360 in a sheet has no entrance wrapper', (
      tester,
    ) async {
      final progress = await pumpInSheet(
        tester,
        layout: 'classic',
        size: const Size(800, 360),
        compactWide: true,
      );
      final g = await dragSheetTo(
        tester,
        find.byKey(mini),
        () => progress.value,
        0.76,
      );
      expect(progress.value, greaterThan(0.7));
      expect(find.byIcon(Icons.pause), findsWidgets, reason: 'NP is rendered');
      expect(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == 'NowPlayingEntrance',
        ),
        findsNothing,
      );
      await g.up();
      await tester.pumpAndSettle();
    });

    // Fallback guard: passes on the null-progress fallback by design.
    testWidgets('desktop 1280x800 has no entrance keys', (tester) async {
      setAdaptiveTestViewport(tester, const Size(1280, 800));
      final container = _createContainer();
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      await _pumpNowPlaying(tester, container, desktopRuntime: true);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'nowPlayingEntrance.',
              ),
        ),
        findsNothing,
      );
    });
  });

  // N3 E10: the fullscreen lyrics route honours Reduce Motion (S9.10).
  for (final reduced in <bool>[true, false]) {
    testWidgets('N3 fullscreen lyrics route: reduced=$reduced', (tester) async {
      if (reduced) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
      }
      setAdaptiveTestViewport(tester, const Size(1000, 900));
      final container = _createContainer();
      container.read(nowPlayingTestPlaybackProvider.notifier).state =
          _songPlayback;
      // The harness sets MediaQuery.disableAnimations itself (default
      // false), so the platform feature above is not enough.
      await _pumpNowPlaying(
        tester,
        container,
        desktopRuntime: true,
        reduceMotion: reduced,
      );
      await tester.tap(find.byTooltip('Lyrics').first);
      // The Navigator inserts the route's overlay entries on the frame
      // after the push.
      await tester.pump();
      await tester.pump();
      if (reduced) {
        final route = ModalRoute.of(tester.element(find.text('Lyrics')))!;
        expect(route.animation!.value, 1.0);
        Navigator.of(tester.element(find.text('Lyrics'))).pop();
        await tester.pump();
        expect(find.text('Lyrics'), findsNothing);
      } else {
        await tester.pump(const Duration(milliseconds: 16));
        final route = ModalRoute.of(tester.element(find.text('Lyrics')))!;
        expect(route.animation!.value, lessThan(1.0));
        await tester.pumpAndSettle();
      }
    }, skip: !sqliteAvailable);
  }
}

/// Pumps Now Playing with a stored [imageSide] px cover and returns the size
/// of the laid-out Now Playing cover.
Future<Size> _storedCoverSize(
  WidgetTester tester, {
  required Size viewport,
  required int imageSide,
  bool embedded = false,
  bool compactWide = false,
  bool desktop = false,
  TargetPlatform platform = TargetPlatform.linux,
}) async {
  setAdaptiveTestViewport(tester, viewport);
  final directory = Directory.systemTemp.createTempSync('navis-i46-');
  addTearDown(() => directory.deleteSync(recursive: true));
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
    pathProvider,
    (call) async => directory.path,
  );
  addTearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));
  final png = (await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      Rect.fromLTWH(0, 0, imageSide.toDouble(), imageSide.toDouble()),
      ui.Paint()..color = const Color(0xFF3366CC),
    );
    final image = await recorder.endRecording().toImage(imageSide, imageSide);
    return (await image.toByteData(format: ui.ImageByteFormat.png))!;
  }))!;
  final stored = File('${directory.path}/cover.png')
    ..writeAsBytesSync(png.buffer.asUint8List());
  final container = _createContainer(
    overrides: <Override>[
      subsonicApiProvider.overrideWith((_) => null),
      permanentArtworkStoreProvider.overrideWithValue(
        _StoredArtwork(<String, File>{'cover-1': stored}),
      ),
      songByIdProvider.overrideWith(
        (ref, id) => Stream<SongsTableData?>.value(
          const SongsTableData(
            id: 'song-1',
            title: 'Track',
            coverArt: 'cover-1',
            isProvisional: false,
            isExternal: false,
          ),
        ),
      ),
    ],
  );
  container.read(nowPlayingTestPlaybackProvider.notifier).state = _songPlayback;

  await _pumpNowPlaying(
    tester,
    container,
    wideEmbeddedMode: embedded,
    compactWideLandscapeMode: compactWide,
    desktopRuntime: desktop,
    platform: platform,
  );
  final cover = find.byWidgetPredicate(
    (widget) =>
        widget is CoverArtImage && widget.shape == ArtworkShapeRole.nowPlaying,
  );
  final image = find.descendant(of: cover, matching: find.byType(Image));
  // The stored file decodes outside fake time: give it real time, then let
  // the frame paint.
  for (var i = 0; i < 50; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (image.evaluate().isNotEmpty && tester.getSize(image) != Size.zero) {
      break;
    }
  }
  expect(image, findsOneWidget, reason: 'the stored cover never painted');
  return tester.getSize(cover);
}

class _StoredArtwork extends PermanentArtworkStore {
  new(this._files)
    : super(readApplicationSupportDirectory: Directory.systemTemp.createTemp);

  final Map<String, File> _files;

  @override
  File? loadedFileFor(String? coverArtId) => _files[coverArtId];

  @override
  Future<File?> fileFor(String? coverArtId) async => _files[coverArtId];
}

Finder _artGesture() => find
    .byWidgetPredicate(
      (w) => w is GestureDetector && w.onHorizontalDragEnd != null,
    )
    .first;

/// N2d: Play and Stop are the only transport buttons (radio, Just the Music).
void expectOnlyPlayStop(WidgetTester tester) {
  expect(find.byTooltip('Stop Radio'), findsOneWidget);
  expect(find.byTooltip('Previous'), findsNothing);
  expect(find.byTooltip('Next'), findsNothing);
  final play = tester.getSize(
    find.descendant(
      of: find.byType(NowPlayingTransport),
      matching: find.byType(FilledButton),
    ),
  );
  expect(play.width, greaterThanOrEqualTo(88));
}

/// N2d: records the repeat mode the Repeat tile asks for.
class _RepeatSpyHandler extends InertPlaybackHandler {
  new(this.onSet);

  final void Function(AudioServiceRepeatMode) onSet;

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async =>
      onSet(repeatMode);
}

// N4: lyrics mode on landscape large/xl touch windows (>= 1200 wide). Pump
// sizes are screen sizes; the body is the screen less the insets and the 56 px
// top bar. `_stageLyricsOn` is reported after the frame, so `forceArtwork` is
// read one `pump()` later.
void _n4TouchLyricsGroup() {
  group('N4 touch lyrics mode', () {
    const item = MediaItem(
      id: 'song-1',
      title: 'Midnight Drive',
      artist: 'The Night Owls',
      album: 'City Lights',
    );
    const song = SongsTableData(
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
    final synced = LyricsList(
      structuredLyrics: [
        StructuredLyrics(
          synced: true,
          line: List.generate(
            60,
            (i) => LyricLine(start: i * 5000, value: 'Line $i'),
          ),
        ),
      ],
    );
    const radio = RadioStationMetadata(
      stationId: 'radio-1',
      stationName: 'Night Drive FM',
      streamUrl: 'https://example.com/radio',
    );
    final l10n = lookupAppLocalizations(const Locale('en'));
    Finder k(String key) => find.byKey(ValueKey<String>(key));
    final strip = k('stageLyricsStrip');
    final pane = k('stageLyrics');
    final restBody = k('stageRest');
    final cover = find.byType(NowPlayingCover);
    var queued = 0;
    var collapsed = 0;
    bool Function()? interceptor;

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      ProviderContainer? reuse,
      String layout = 'classic',
      String? lyricsStyle,
      LyricsList? lyrics,
      LyricsSource source = LyricsSource.serverSynced,
      PlaybackSnapshot? playback,
      TargetPlatform platform = TargetPlatform.android,
      (double, double) insets = (52, 32),
      bool wide = true,
      bool compactWide = false,
      bool cast = false,
      bool reduceMotion = false,
      TextScaler? textScaler,
      TextDirection? dir,
      double? screenWidth,
      Brightness brightness = Brightness.light,
      List<Override> overrides = const <Override>[],
    }) async {
      setAdaptiveTestViewport(tester, size);
      tester.view.padding = FakeViewPadding(top: insets.$1, bottom: insets.$2);
      tester.view.viewPadding = FakeViewPadding(
        top: insets.$1,
        bottom: insets.$2,
      );
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      final container =
          reuse ??
          _createContainer(
            overrides: <Override>[
              currentMediaItemProvider.overrideWithValue(const AsyncData(item)),
              songByIdProvider.overrideWith(
                (ref, id) => Stream<SongsTableData?>.value(song),
              ),
              playbackPositionProvider.overrideWith(
                (ref) => Stream<Duration>.value(_songPlayback.position),
              ),
              eqCapabilitiesProvider.overrideWithValue(
                EqCapabilities.available,
              ),
              equalizerProvider.overrideWith(FakeEqController.new),
              castingEnabledProvider.overrideWithValue(cast),
              castControllerProvider.overrideWithValue(fake),
              lyricsProvider.overrideWith(
                (ref, songId) async =>
                    LyricsResolution(lyrics: lyrics ?? synced, source: source),
              ),
              ...overrides,
            ],
          );
      if (reuse == null) {
        container.read(nowPlayingTestPlaybackProvider.notifier).state =
            playback ?? _songPlayback;
        final dao = container.read(navisDatabaseProvider).appSettingsDao;
        await dao.updateNowPlayingLayout(layout);
        if (lyricsStyle != null) await dao.updateLyricsModeStyle(lyricsStyle);
      }
      queued = 0;
      collapsed = 0;
      await _pumpNowPlaying(
        tester,
        container,
        wideEmbeddedMode: wide,
        compactWideLandscapeMode: compactWide,
        platform: platform,
        reduceMotion: reduceMotion,
        textScaler: textScaler,
        textDirection: dir,
        screenWidth: screenWidth,
        brightness: brightness,
        onShowQueue: () => queued++,
        onCollapse: () => collapsed++,
        onBackInterceptorChanged: (handler, {release}) {
          if (handler != null) interceptor = handler;
        },
      );
      expect(tester.takeException(), isNull);
      return container;
    }

    // Bounded: the title marquee never settles (#569).
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> toggle(WidgetTester tester) async {
      await tester.tap(k('nowPlayingLyricsAction'));
      await settle(tester);
    }

    void setPlayback(ProviderContainer c, PlaybackSnapshot s) =>
        c.read(nowPlayingTestPlaybackProvider.notifier).state = s;

    bool forceArtwork(WidgetTester t) => t
        .widget<NowPlayingBackdrop>(find.byType(NowPlayingBackdrop))
        .forceArtwork;

    // The rect after any FittedBox scale (getSize is the untransformed size).
    Rect visual(WidgetTester t, Finder f) =>
        Rect.fromPoints(t.getTopLeft(f), t.getBottomRight(f));

    Rect bodyRect(Size size, (double, double) insets) =>
        Rect.fromLTRB(0, insets.$1 + 56, size.width, size.height - insets.$2);

    // The lyrics-mode cover, the strip at the bottom inset edge and no text
    // outside the screen less its insets.
    void expectNoClip(
      WidgetTester tester,
      Size size, {
      (double, double) insets = (52, 32),
    }) {
      expect(tester.takeException(), isNull);
      final s = tester.getRect(strip);
      expect(s.bottom, closeTo(size.height - insets.$2, 0.5));
      final limit = Rect.fromLTRB(
        0,
        insets.$1,
        size.width,
        size.height - insets.$2,
      ).inflate(0.5);
      for (final scope in <Finder>[strip, k('nowPlayingTrackInfoSwitcher')]) {
        if (scope.evaluate().isEmpty) continue;
        final texts = find.descendant(of: scope, matching: find.byType(Text));
        for (var i = 0; i < texts.evaluate().length; i++) {
          final r = visual(tester, texts.at(i));
          expect(limit.contains(r.topLeft), isTrue, reason: '$r in $limit');
          expect(limit.contains(r.bottomRight), isTrue, reason: '$r in $limit');
        }
      }
      final title = k('nowPlayingTrackInfoSwitcher');
      if (title.evaluate().isNotEmpty) {
        expect(
          tester.getRect(title).bottom,
          lessThanOrEqualTo(s.top - 16 + 0.5),
        );
      }
    }

    // [desktopLyricsGeometry]'s cover for the body the screen gives it.
    Rect expectedCover(
      WidgetTester tester,
      Size size, {
      bool immersive = false,
      (double, double) insets = (52, 32),
      double? width,
    }) {
      final body = bodyRect(size, insets);
      final g = desktopLyricsGeometry(
        Size(width ?? body.width, body.height),
        immersive: immersive,
        strip: tester.getSize(strip).height,
      );
      return g.coverRect.shift(body.topLeft);
    }

    void expectRect(Rect a, Rect b) {
      expect(a.left, closeTo(b.left, 1));
      expect(a.top, closeTo(b.top, 1));
      expect(a.width, closeTo(b.width, 1));
      expect(a.height, closeTo(b.height, 1));
    }

    testWidgets('T1 1280x800 Classic: lyrics mode replaces the inline swap, '
        'one transport, nothing clipped, toggling back restores rest', (
      tester,
    ) async {
      const size = Size(1280, 800);
      await pump(tester, size);
      final rest = tester.getRect(cover);
      expect(pane, findsNothing);
      await toggle(tester);
      expect(pane, findsOneWidget);
      expect(strip, findsOneWidget);
      expect(restBody, findsNothing);
      expect(find.byType(NowPlayingTransport), findsOneWidget);
      expect(
        find.descendant(
          of: k('nowPlayingArtLyricsSwitcher'),
          matching: find.byType(PlaybackLyricsContent),
        ),
        findsNothing,
      );
      expect(find.byType(PlaybackLyricsContent), findsOneWidget);
      final c = tester.getRect(cover);
      expectRect(c, expectedCover(tester, size));
      expect(c.width, closeTo(440, 1));
      expect(
        tester.getRect(find.byType(PlaybackLyricsContent)).left,
        closeTo(582, 1),
      );
      expect(
        tester.getSize(find.byType(PlaybackLyricsContent)).width,
        closeTo(650, 1),
      );
      expect(c.width, lessThan(rest.width));
      expectNoClip(tester, size);
      await toggle(tester);
      expect(pane, findsNothing);
      expectRect(tester.getRect(cover), rest);
    }, skip: !sqliteAvailable);

    testWidgets('T2 iPad 13 inch 1376x1032 iOS (24/20): cover 600, nothing '
        'clipped', (tester) async {
      const size = Size(1376, 1032);
      await pump(tester, size, platform: TargetPlatform.iOS, insets: (24, 20));
      await toggle(tester);
      expect(pane, findsOneWidget);
      expect(find.byType(NowPlayingTransport), findsOneWidget);
      expectRect(
        tester.getRect(cover),
        expectedCover(tester, size, insets: (24, 20)),
      );
      expect(tester.getSize(cover).width, closeTo(600, 1));
      expect(
        tester.getSize(find.byType(PlaybackLyricsContent)).width,
        closeTo(624, 1),
      );
      expectNoClip(tester, size, insets: (24, 20));
    }, skip: !sqliteAvailable);

    for (final (size, platform) in <(Size, TargetPlatform)>[
      (const Size(800, 1280), TargetPlatform.android),
      (const Size(1032, 1376), TargetPlatform.iOS),
      (const Size(1194, 834), TargetPlatform.iOS),
      (const Size(951, 669), TargetPlatform.android),
    ]) {
      testWidgets('T3 ${size.width.toInt()}x${size.height.toInt()}: lyrics '
          'stay the inline swap, no strip', (tester) async {
        await pump(tester, size, platform: platform);
        await toggle(tester);
        expect(strip, findsNothing);
        expect(pane, findsNothing);
        expect(find.byType(PlaybackLyricsContent), findsOneWidget);
        expect(
          find.descendant(
            of: k('nowPlayingArtLyricsSwitcher'),
            matching: find.byType(PlaybackLyricsContent),
          ),
          findsOneWidget,
        );
      }, skip: !sqliteAvailable);
    }

    testWidgets('T3 compact-wide landscape 1280x600: no lyrics mode', (
      tester,
    ) async {
      await pump(tester, const Size(1280, 600), wide: false, compactWide: true);
      final action = k('nowPlayingLyricsAction');
      if (action.evaluate().isNotEmpty) {
        await tester.tap(action);
        await settle(tester);
      }
      expect(strip, findsNothing);
      expect(pane, findsNothing);
    }, skip: !sqliteAvailable);

    for (final h in <double>[564, 580]) {
      testWidgets('T15 short touch window 1280x${h.toInt()} (52/32): Cover '
          'Stays falls back to header mode, no overflow, nothing clipped', (
        tester,
      ) async {
        final size = Size(1280, h);
        await pump(tester, size);
        await toggle(tester);
        expect(pane, findsOneWidget);
        expect(cover, findsNothing);
        expect(find.byType(NowPlayingTransport), findsOneWidget);
        expectNoClip(tester, size);
      }, skip: !sqliteAvailable);
    }

    testWidgets(
      'T4 standalone screen, rotation by size change: mode to inline swap and '
      'back, artwork not forced in portrait',
      (tester) async {
        final c = await pump(
          tester,
          const Size(1280, 800),
          lyricsStyle: 'immersive',
        );
        await toggle(tester);
        await tester.pump();
        expect(pane, findsOneWidget);
        expect(forceArtwork(tester), isTrue);
        tester.view.physicalSize = const Size(800, 1280);
        await pump(tester, const Size(800, 1280), reuse: c);
        await settle(tester);
        await tester.pump();
        expect(pane, findsNothing);
        expect(strip, findsNothing);
        expect(
          find.descendant(
            of: k('nowPlayingArtLyricsSwitcher'),
            matching: find.byType(PlaybackLyricsContent),
          ),
          findsOneWidget,
        );
        expect(forceArtwork(tester), isFalse);
        await pump(tester, const Size(1280, 800), reuse: c);
        await settle(tester);
        await tester.pump();
        expect(pane, findsOneWidget);
        expect(forceArtwork(tester), isTrue);
      },
      skip: !sqliteAvailable,
    );

    testWidgets('T5 the four stored layouts share the lyrics body; cast stays '
        'in the top bar', (tester) async {
      const size = Size(1280, 800);
      Rect? classic;
      for (final layout in <String>[
        'classic',
        'coverFirst',
        'justTheMusic',
        'upNext',
      ]) {
        await pump(tester, size, layout: layout, cast: true);
        await toggle(tester);
        await tester.pump();
        expect(pane, findsOneWidget, reason: layout);
        expect(find.byType(NowPlayingUpNextPeek), findsNothing, reason: layout);
        final c = tester.getRect(cover);
        classic ??= c;
        expectRect(c, classic);
        final castAction = k('nowPlayingCastAction');
        expect(castAction, findsOneWidget, reason: layout);
        expect(tester.getRect(castAction).bottom, lessThan(52 + 56 + 1));
        expect(find.byType(NowPlayingTransport), findsOneWidget);
        expectNoClip(tester, size);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 1));
      }
    }, skip: !sqliteAvailable);

    testWidgets('T6 radio has no Lyrics action; lyrics, radio, song ends at '
        'rest; playback ending drops the mode', (tester) async {
      await pump(
        tester,
        const Size(1280, 800),
        playback: _songPlayback.copyWith(radioStation: radio),
      );
      expect(k('nowPlayingLyricsAction'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 1));
      final c = await pump(tester, const Size(1280, 800));
      await toggle(tester);
      expect(pane, findsOneWidget);
      setPlayback(c, _songPlayback.copyWith(radioStation: radio));
      await settle(tester);
      expect(pane, findsNothing);
      setPlayback(c, _songPlayback);
      await settle(tester);
      expect(pane, findsNothing);
      expect(restBody, findsOneWidget);
      await toggle(tester);
      expect(pane, findsOneWidget);
      setPlayback(c, const PlaybackSnapshot.idle());
      await settle(tester);
      expect(pane, findsNothing);
      setPlayback(c, _songPlayback);
      await settle(tester);
      expect(pane, findsNothing);
      expect(restBody, findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('T7 Immersive: no big cover, a 48 px thumb, artwork forced '
        'while the mode is on', (tester) async {
      const size = Size(1280, 800);
      await pump(tester, size, lyricsStyle: 'immersive');
      await toggle(tester);
      await tester.pump();
      expect(pane, findsOneWidget);
      expect(cover, findsOneWidget);
      expect(tester.getSize(cover), const Size.square(48));
      expect(
        tester.getRect(cover).bottom,
        lessThanOrEqualTo(tester.getRect(strip).bottom),
      );
      expect(
        tester.getSize(find.byType(PlaybackLyricsContent)).width,
        closeTo(880, 1),
      );
      expect(forceArtwork(tester), isTrue);
      expectNoClip(tester, size);
      await toggle(tester);
      await tester.pump();
      expect(forceArtwork(tester), isFalse);
    }, skip: !sqliteAvailable);

    testWidgets('T8 reduced motion: one pump swaps the bodies', (tester) async {
      await pump(tester, const Size(1280, 800), reduceMotion: true);
      await tester.tap(k('nowPlayingLyricsAction'));
      await tester.pump();
      expect(pane, findsOneWidget);
      expect(restBody, findsNothing);
    }, skip: !sqliteAvailable);

    for (final style in <String>['coverStays', 'immersive']) {
      testWidgets('T9 text scale 2.0 at 1280x800 ($style): nothing clipped', (
        tester,
      ) async {
        const size = Size(1280, 800);
        await pump(
          tester,
          size,
          lyricsStyle: style,
          textScaler: const TextScaler.linear(2),
        );
        await toggle(tester);
        expect(pane, findsOneWidget);
        expectNoClip(tester, size);
      }, skip: !sqliteAvailable);
    }

    testWidgets('T9 RTL 1280x800: the cover sits on the right', (tester) async {
      await pump(tester, const Size(1280, 800), dir: TextDirection.rtl);
      await toggle(tester);
      expect(tester.getRect(cover).center.dx, greaterThan(640));
      expect(
        tester.getRect(find.byType(PlaybackLyricsContent)).right,
        lessThan(tester.getRect(cover).left),
      );
    }, skip: !sqliteAvailable);

    for (final (style, screenWidth) in <(String, double?)>[
      ('coverStays', null),
      ('immersive', null),
      ('coverStays', 880.0),
      ('immersive', 880.0),
    ]) {
      testWidgets('T10 strip touch targets ($style, '
          '${screenWidth == null ? 'full' : 'panel open'}): actions >= 48, '
          'transport >= 44', (tester) async {
        await pump(
          tester,
          const Size(1280, 800),
          lyricsStyle: style,
          screenWidth: screenWidth,
        );
        await toggle(tester);
        expect(strip, findsOneWidget);
        for (final key in <String>[
          'nowPlayingQueueAction',
          'nowPlayingLikeAction',
          'nowPlayingLyricsAction',
          'nowPlayingSettingsAction',
        ]) {
          final r = visual(tester, k(key));
          expect(r.width, greaterThanOrEqualTo(47.9), reason: '$key $r');
          expect(r.height, greaterThanOrEqualTo(47.9), reason: '$key $r');
        }
        final buttons = find.descendant(
          of: find.byType(NowPlayingTransport),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        );
        expect(buttons.evaluate().length, greaterThanOrEqualTo(3));
        for (var i = 0; i < buttons.evaluate().length; i++) {
          final r = visual(tester, buttons.at(i));
          expect(
            r.width,
            greaterThanOrEqualTo(43.9),
            reason: 'transport $i $r',
          );
          expect(
            r.height,
            greaterThanOrEqualTo(43.9),
            reason: 'transport $i $r',
          );
        }
      }, skip: !sqliteAvailable);
    }

    testWidgets('880 body (Queue panel open): header mode, no cover, lyrics '
        '760 wide, nothing clipped', (tester) async {
      const size = Size(1280, 800);
      await pump(tester, size, screenWidth: 880);
      await toggle(tester);
      expect(pane, findsOneWidget);
      expect(cover, findsNothing);
      expect(
        tester.getSize(find.byType(PlaybackLyricsContent)).width,
        closeTo(760, 1),
      );
      expect(tester.getSize(strip).width, closeTo(880, 1));
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('880 body Immersive: a 784 column', (tester) async {
      await pump(
        tester,
        const Size(1280, 800),
        screenWidth: 880,
        lyricsStyle: 'immersive',
      );
      await toggle(tester);
      expect(
        tester.getSize(find.byType(PlaybackLyricsContent)).width,
        closeTo(784, 1),
      );
    }, skip: !sqliteAvailable);

    testWidgets('T11 no lyrics: the message in the pane, the cover stays; '
        'unsynced lyrics are plain text', (tester) async {
      await pump(tester, const Size(1280, 800), lyrics: LyricsList());
      await toggle(tester);
      expect(pane, findsOneWidget);
      expect(cover, findsOneWidget);
      expect(
        find.descendant(
          of: pane,
          matching: find.text(l10n.lyricsNoneAvailable),
        ),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 1));
      await pump(
        tester,
        const Size(1280, 800),
        lyrics: LyricsList(value: 'Plain one\nPlain two'),
        source: LyricsSource.serverPlain,
      );
      await toggle(tester);
      expect(find.textContaining('Plain one'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('T12 Fullscreen Mode Lyrics: lyrics mode, no route at '
        '1280x800; the route still opens in portrait', (tester) async {
      final overrides = <Override>[
        fullscreenModeLyricsProvider.overrideWithValue(true),
      ];
      NavigatorState nav() =>
          tester.state<NavigatorState>(find.byType(Navigator).first);
      await pump(tester, const Size(1280, 800), overrides: overrides);
      await toggle(tester);
      expect(pane, findsOneWidget);
      expect(nav().canPop(), isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 1));
      await pump(tester, const Size(800, 1280), overrides: overrides);
      await tester.tap(k('nowPlayingLyricsAction'));
      await settle(tester);
      expect(pane, findsNothing);
      expect(nav().canPop(), isTrue);
    }, skip: !sqliteAvailable);

    testWidgets('T12b back in lyrics mode returns to rest first, then does '
        'not consume', (tester) async {
      await pump(tester, const Size(1280, 800));
      await toggle(tester);
      expect(pane, findsOneWidget);
      expect(interceptor!(), isTrue);
      await settle(tester);
      expect(pane, findsNothing);
      expect(restBody, findsOneWidget);
      expect(interceptor!(), isFalse);
    }, skip: !sqliteAvailable);

    testWidgets('T14 a vertical drag on the lyrics scrolls them and never '
        'opens the queue; the strip Queue action does', (tester) async {
      await pump(tester, const Size(1280, 800));
      await toggle(tester);
      await tester.drag(
        find.byType(PlaybackLyricsContent),
        const Offset(0, -300),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(queued, 0);
      expect(collapsed, 0);
      await tester.tap(
        find.descendant(of: strip, matching: k('nowPlayingQueueAction')),
      );
      await tester.pump();
      expect(queued, 1);
    }, skip: !sqliteAvailable);

    // Goldens (Dark, synced fixture, the touch insets).
    for (final (name, size, insets, platform, style)
        in <(String, Size, (double, double), TargetPlatform, String)>[
          (
            'now_playing_touch_lyrics_cover_1280x800',
            const Size(1280, 800),
            (52.0, 32.0),
            TargetPlatform.android,
            'coverStays',
          ),
          (
            'now_playing_touch_lyrics_immersive_1280x800',
            const Size(1280, 800),
            (52.0, 32.0),
            TargetPlatform.android,
            'immersive',
          ),
          (
            'now_playing_touch_lyrics_cover_1376x1032',
            const Size(1376, 1032),
            (24.0, 20.0),
            TargetPlatform.iOS,
            'coverStays',
          ),
        ]) {
      testWidgets('golden $name', (tester) async {
        await pump(
          tester,
          size,
          insets: insets,
          platform: platform,
          lyricsStyle: style,
          brightness: Brightness.dark,
        );
        await toggle(tester);
        expect(pane, findsOneWidget);
        await expectLater(
          find.byType(NowPlayingScreen),
          matchesGoldenFile('goldens/$name.png'),
        );
      }, skip: !sqliteAvailable);
    }

    // NP-fix2 (#1155): Cover with What's Next puts the lyrics in the full
    // content column by the cover's height, with every control where it was.
    final lyricsContent = find.byType(PlaybackLyricsContent);
    final peekPanel = find.byType(NowPlayingUpNextPeek);
    final playButton = find.descendant(
      of: find.byTooltip('Pause'),
      matching: find.byType(FilledButton),
    );
    for (final (name, size, wide, coverSide, coverX, minLyricsWidth)
        in <(String, Size, bool, double, double, double)>[
          ('852x883 stack form', const Size(852, 883), true, 129, 361.5, 300),
          ('390x844 phone', const Size(390, 844), false, 263, 63.5, 342),
        ]) {
      testWidgets("Cover with What's Next $name: lyrics take the column "
          'width and nothing else moves', (tester) async {
        await pump(tester, size, layout: 'upNext', wide: wide);
        final coverBefore = tester.getRect(cover);
        expect(coverBefore.width, closeTo(coverSide, 0.5));
        expect(coverBefore.height, closeTo(coverSide, 0.5));
        expect(coverBefore.left, closeTo(coverX, 0.5));
        final before = <Rect>[
          for (final f in <Finder>[
            playButton,
            k('nowPlayingLyricsAction'),
            peekPanel,
          ])
            tester.getRect(f),
        ];
        await toggle(tester);
        expect(lyricsContent, findsOneWidget);
        final lyricsRect = tester.getRect(lyricsContent);
        expect(lyricsRect.width, greaterThanOrEqualTo(minLyricsWidth));
        expect(lyricsRect.center.dx, closeTo(size.width / 2, 0.5));
        if (size.width < 600) {
          // LY1: on the phone the lyrics fill the room above the title, so
          // they reach above the cover and are taller than it.
          expect(lyricsRect.top, lessThanOrEqualTo(coverBefore.top));
          expect(lyricsRect.height, greaterThan(coverBefore.height));
        } else {
          expect(lyricsRect.height, closeTo(coverBefore.height, 0.5));
          expect(lyricsRect.center.dy, closeTo(coverBefore.center.dy, 0.5));
        }
        expect(<Rect>[
          for (final f in <Finder>[
            playButton,
            k('nowPlayingLyricsAction'),
            peekPanel,
          ])
            tester.getRect(f),
        ], before);
        // Back to the cover: the same rect as before.
        await toggle(tester);
        expect(lyricsContent, findsNothing);
        expect(tester.getRect(cover), coverBefore);
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }
  });
}
