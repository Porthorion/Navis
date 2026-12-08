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
import 'package:navis/src/features/player/presentation/now_playing_actions.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/now_playing_seek_bar.dart';
import 'package:navis/src/features/player/presentation/now_playing_transport_controls.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/fake_eq_controller.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

// N5a phase 1 (T3): the desktop Now Playing stage = `NowPlayingScreen` with
// `desktopStage: true`. A separate file from the adaptive test so that file
// stays green while `desktopStage` / `topBarTrailing` / `initialShowLyrics` do
// not exist; every test here is red until phase 2 adds them.
//
// Brief "Critique R1" override: the stage is always Side by side, the top bar
// carries the chevron at the start and cast + `topBarTrailing` at the end, and
// there is no vertical-drag collapse.

const _playback = PlaybackSnapshot(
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
const _radioStation = RadioStationMetadata(
  stationId: 'radio-1',
  stationName: 'Night Drive FM',
  streamUrl: 'https://example.com/radio',
);
const _item = MediaItem(
  id: 'song-1',
  title: 'Midnight Drive',
  artist: 'The Night Owls',
  album: 'City Lights',
);
const _song = SongsTableData(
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

Finder _key(String key) => find.byKey(ValueKey<String>(key));

final _inlineLyrics = find.byWidgetPredicate((w) {
  final key = w.key;
  return key is ValueKey<String> && key.value.startsWith('inline-lyrics-');
});

void main() {
  group('N5a desktop stage', () {
    // Records what the shell would read from the screen.
    var collapsed = 0;
    bool Function()? interceptor;

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot playback = _playback,
      bool initialShowLyrics = false,
      bool cast = false,
      bool casting = false,
      String? layout,
      TextScaler? textScaler,
      TextDirection? direction,
      List<Widget> trailing = const <Widget>[],
    }) async {
      collapsed = 0;
      interceptor = null;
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
          currentMediaItemProvider.overrideWithValue(const AsyncData(_item)),
          songByIdProvider.overrideWith(
            (ref, id) => Stream<SongsTableData?>.value(_song),
          ),
          playbackPositionProvider.overrideWith(
            (ref) => Stream<Duration>.value(_playback.position),
          ),
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(FakeEqController.new),
          castingEnabledProvider.overrideWithValue(cast || casting),
          castControllerProvider.overrideWithValue(fake),
          lyricsProvider.overrideWith(
            (ref, songId) async => LyricsResolution(
              lyrics: LyricsList(
                value: List.generate(40, (i) => 'Line $i').join('\n'),
              ),
              source: LyricsSource.serverPlain,
            ),
          ),
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state = playback;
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
              child: Scaffold(
                body: NowPlayingScreen(
                  wideEmbeddedMode: true,
                  desktopStage: true,
                  initialShowLyrics: initialShowLyrics,
                  topBarTrailing: trailing,
                  onCollapse: () => collapsed++,
                  onBackInterceptorChanged: (handler, {release}) {
                    if (handler != null) interceptor = handler;
                  },
                ),
              ),
            ),
          ),
        ),
      );
      // Bounded pumps: a long title scrolls forever (#569).
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return container;
    }

    const stage = Size(1039, 800);
    final close = _key('nowPlayingCloseButton');
    final transport = find.byType(NowPlayingTransport);
    final seek = find.byType(NowPlayingSeekBar);
    final cover = find.byType(NowPlayingCover);
    final actions = find.byType(NowPlayingActionRow);
    final volume = _key('desktopMiniPlayerVolumeSlider');
    final castAction = _key('nowPlayingCastAction');
    final play = find.descendant(
      of: find.byTooltip('Pause'),
      matching: find.byType(FilledButton),
    );

    testWidgets('(a) chevron at the top start, no handle, cover left of the '
        'title and 439 px', (tester) async {
      await pump(tester, stage);
      expect(tester.takeException(), isNull);
      expect(close, findsOneWidget);
      final c = tester.getRect(close);
      expect(c.left, lessThan(80));
      expect(c.top, lessThan(60));
      expect(_key('nowPlayingHandle'), findsNothing);
      final art = tester.getRect(cover);
      expect(art.width, closeTo(439, 1));
      expect(art.height, closeTo(439, 1));
      expect(
        art.right,
        lessThan(tester.getRect(find.text('Midnight Drive')).left),
      );
    }, skip: !sqliteAvailable);

    testWidgets('(b) 7 transport slots span the column, Play on its axis', (
      tester,
    ) async {
      await pump(tester, stage);
      final t = tester.getRect(transport);
      final s = tester.getRect(seek);
      expect(t.left, closeTo(s.left, 1));
      expect(t.right, closeTo(s.right, 1));
      expect(t.width, closeTo(440, 1));
      expect(tester.getCenter(play).dx, closeTo((t.left + t.right) / 2, 1));
      // Slots 1..7: EQ, Mix, Previous, Play, Next, Repeat, Speed.
      final eq = tester.getRect(_key('nowPlayingEqualizerButton'));
      final speed = tester.getRect(_key('nowPlayingSpeedButton'));
      expect(eq.left, closeTo(t.left, 1));
      expect(speed.right, closeTo(t.right, 1));
      expect(find.byTooltip('Previous'), findsOneWidget);
      expect(find.byTooltip('Next'), findsOneWidget);
      expect(_key('nowPlayingMixButton'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(c) actions start at the column start, volume ends at its '
        'end', (tester) async {
      await pump(tester, stage);
      final t = tester.getRect(transport);
      expect(
        tester.getRect(_key('nowPlayingQueueAction')).left,
        closeTo(t.left, 1),
      );
      expect(volume, findsOneWidget);
      expect(tester.getRect(volume).right, closeTo(t.right, 1));
      expect(
        tester.getRect(volume).left,
        greaterThan(tester.getRect(_key('nowPlayingSettingsAction')).right),
      );
    }, skip: !sqliteAvailable);

    testWidgets('(d) casting: cast sits in the top bar, then topBarTrailing; '
        'none in the action row', (tester) async {
      await pump(
        tester,
        stage,
        casting: true,
        trailing: const <Widget>[
          SizedBox(key: ValueKey('trailA'), width: 40, height: 40),
          SizedBox(key: ValueKey('trailB'), width: 40, height: 40),
        ],
      );
      expect(castAction, findsOneWidget);
      expect(find.descendant(of: actions, matching: castAction), findsNothing);
      final cRect = tester.getRect(castAction);
      expect(cRect.top, lessThan(60));
      final a = tester.getRect(_key('trailA'));
      final b = tester.getRect(_key('trailB'));
      expect(cRect.right, lessThanOrEqualTo(a.left + 1));
      expect(a.right, lessThanOrEqualTo(b.left + 1));
      expect(b.right, closeTo(1039 - 8, 12));
      expect(a.top, lessThan(60));
    }, skip: !sqliteAvailable);

    testWidgets('(e) radio: no action row, the volume row spans the column', (
      tester,
    ) async {
      await pump(
        tester,
        stage,
        playback: _playback.copyWith(radioStation: _radioStation),
      );
      expect(tester.takeException(), isNull);
      expect(actions, findsNothing);
      expect(_key('nowPlayingCloseButton'), findsOneWidget);
      final t = tester.getRect(transport);
      final v = tester.getRect(volume);
      expect(v.left, closeTo(t.left, 1));
      expect(v.right, closeTo(t.right, 1));
    }, skip: !sqliteAvailable);

    for (final layout in const <String>['coverFirst', 'upNext', 'garbage']) {
      testWidgets('(f) stored "$layout" still renders Side by side', (
        tester,
      ) async {
        await pump(tester, stage, layout: layout, cast: true);
        expect(tester.takeException(), isNull);
        expect(_key('nowPlayingCoverFirstBand'), findsNothing);
        final art = tester.getRect(cover);
        expect(art.width, closeTo(439, 1));
        expect(art.right, lessThan(tester.getRect(transport).left));
        // One cast entry, in the top bar (R1: includeCast keeps its
        // coverFirst term, so the stage must not draw a second one).
        expect(castAction, findsOneWidget);
        expect(tester.getRect(castAction).top, lessThan(60));
        expect(_key('nowPlayingCloseButton'), findsOneWidget);
      }, skip: !sqliteAvailable);
    }

    testWidgets('(g) initialShowLyrics shows inline lyrics; the back '
        'interceptor closes them once, then declines', (tester) async {
      await pump(tester, stage, initialShowLyrics: true);
      expect(_inlineLyrics, findsOneWidget);
      expect(interceptor, isNotNull);
      expect(interceptor!(), isTrue);
      await tester.pump(); // starts the swap
      await tester.pump(const Duration(seconds: 1));
      expect(_inlineLyrics, findsNothing);
      expect(interceptor!(), isFalse);
      expect(collapsed, 0);
    }, skip: !sqliteAvailable);

    testWidgets('(h) a vertical drag never collapses the stage', (
      tester,
    ) async {
      await pump(tester, stage);
      expect(cover, findsOneWidget);
      await tester.drag(cover, const Offset(0, 200));
      await tester.pump(const Duration(seconds: 1));
      await tester.drag(find.text('Midnight Drive'), const Offset(0, 200));
      await tester.pump(const Duration(seconds: 1));
      expect(collapsed, 0);
      expect(cover, findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('(i) text scale 2.0 at 727x544 renders without an exception', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(727, 544),
        textScaler: const TextScaler.linear(2),
      );
      expect(tester.takeException(), isNull);
      expect(close, findsOneWidget);
      expect(transport, findsOneWidget);
      expect(tester.getRect(cover).right, lessThanOrEqualTo(727));
      expect(tester.getRect(transport).right, lessThanOrEqualTo(727 + 1));
    }, skip: !sqliteAvailable);

    testWidgets('(i) RTL at 1039x744 mirrors the stage', (tester) async {
      await pump(
        tester,
        const Size(1039, 744),
        direction: TextDirection.rtl,
        trailing: const <Widget>[
          SizedBox(key: ValueKey('trailA'), width: 40, height: 40),
        ],
      );
      expect(tester.takeException(), isNull);
      expect(tester.getRect(close).right, greaterThan(1039 - 80));
      expect(tester.getRect(_key('trailA')).left, lessThan(80));
      expect(
        tester.getRect(cover).left,
        greaterThan(tester.getRect(transport).right),
      );
    }, skip: !sqliteAvailable);
  });
}
