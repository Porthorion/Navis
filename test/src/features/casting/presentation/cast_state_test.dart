import 'package:navis/src/features/settings/domain/flat_areas.dart';
import 'package:navis/src/theme/navis_theme.dart';

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/api/models/models.dart'
    show LyricsList, LyricLine, StructuredLyrics;
import 'package:navis/src/common_widgets/lyrics_display_widget.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_aware_volume_slider.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/casting/presentation/cast_status_line.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/equalizer/presentation/eq_entry.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/player/domain/lyrics_resolution.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/playback_lyrics_content.dart';
import 'package:navis/src/features/player/presentation/playback_quick_actions.dart';
import 'package:navis/src/features/player/presentation/queue_screen.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

CastSessionState _casting({
  CastCapabilities caps = const CastCapabilities(seek: true, volume: true),
  CastStatus status = CastStatus.casting,
  double volume = 0.4,
  String deviceId = 'tv',
  String deviceName = 'Living Room TV',
}) => CastSessionState(
  status: status,
  device: CastDevice(
    id: deviceId,
    name: deviceName,
    kind: CastDeviceKind.upnp,
    lastSeen: DateTime(2026),
  ),
  capabilities: caps,
  volume: volume,
  volumeStep: 5,
  streamMode: CastStreamMode.proxy,
  queueOnReceiver: false,
);

ProviderContainer _container(
  FakeCastController fake, {
  bool enabled = true,
  List<Override> extra = const <Override>[],
}) {
  final c = ProviderContainer(
    overrides: <Override>[
      castingEnabledProvider.overrideWithValue(enabled),
      castControllerProvider.overrideWithValue(fake),
      ...extra,
    ],
  );
  addTearDown(c.dispose);
  return c;
}

Widget _app(ProviderContainer c, Widget home, [ThemeData? theme]) =>
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: theme,
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: Center(child: home)),
      ),
    );

/// Marks the screen as running in the desktop shell, as the real app does.
Widget _desktopScope(WidgetTester tester, bool desktop, Widget child) => desktop
    ? AdaptiveContextScope(
        adaptiveContext: resolveAdaptiveContext(
          desktopRuntime: true,
          viewportSize: tester.view.physicalSize,
          safePadding: EdgeInsets.zero,
        ),
        child: child,
      )
    : child;

const _playback = PlaybackSnapshot(
  queueSongIds: <String>['s1'],
  currentSongId: 's1',
  currentIndex: 0,
  playing: true,
  processingState: AudioProcessingState.ready,
  position: Duration(seconds: 42),
  duration: Duration(minutes: 3),
  bufferedPosition: Duration(minutes: 1),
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
  size: 30 * 1024 * 1024,
  duration: 180,
  isProvisional: false,
  isExternal: false,
);

/// Answers [setVolume] after [answerAfter] (never when null), like a receiver
/// that confirms a volume change over the network.
class _SlowVolumeFake extends FakeCastController {
  _SlowVolumeFake(this.answerAfter);

  final Duration? answerAfter;

  @override
  Future<void> setVolume(double volume) async {
    if (answerAfter == null) return Completer<void>().future;
    await Future<void>.delayed(answerAfter!);
    await super.setVolume(volume);
  }
}

void main() {
  group('castFeatureUnavailableProvider', () {
    test('false when the flag is off, idle, or the receiver supports it', () {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting(caps: const CastCapabilities.none()));
      final off = _container(fake, enabled: false);
      for (final f in CastFeature.values) {
        expect(off.read(castFeatureUnavailableProvider(f)), isFalse);
      }
      final on = _container(fake);
      expect(on.read(castFeatureUnavailableProvider(CastFeature.eq)), isTrue);
      fake.forceSession(const CastSessionState.idle());
      expect(on.read(castFeatureUnavailableProvider(CastFeature.eq)), isFalse);
      fake.forceSession(_casting());
      expect(on.read(castFeatureUnavailableProvider(CastFeature.seek)), false);
      expect(
        on.read(castFeatureUnavailableProvider(CastFeature.crossfade)),
        isTrue,
      );
    });
  });

  group('CastTitleWithStatus', () {
    for (final (name, status, enabled, shown)
        in <(String, CastStatus, bool, bool)>[
          ('flag off', CastStatus.casting, false, false),
          ('idle', CastStatus.idle, true, false),
          ('connecting', CastStatus.connecting, true, true),
          ('casting', CastStatus.casting, true, true),
        ]) {
      testWidgets('subtitle with $name: ${shown ? 'shown' : 'hidden'}', (
        tester,
      ) async {
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        if (status != CastStatus.idle) {
          fake.forceSession(_casting(status: status));
        }
        await tester.pumpWidget(
          _app(
            _container(fake, enabled: enabled),
            const CastTitleWithStatus(title: 'Queue'),
          ),
        );
        expect(find.text('Queue'), findsOneWidget);
        expect(
          find.text('Playing on Living Room TV'),
          shown ? findsOneWidget : findsNothing,
        );
      });
    }
  });

  group('CastTitleWithStatus on Sonos', () {
    for (final (room, label) in <(String, String)>[
      (FakeCastController.sonosLiving, 'Playing on Living Room + 1'),
      (FakeCastController.sonosBedroom, 'Playing on Bedroom'),
    ]) {
      testWidgets('casting to $room reads "$label"', (tester) async {
        final fake = FakeCastController()..addSonosFixtures();
        addTearDown(fake.dispose);
        await fake.connect(room);
        await tester.pumpWidget(
          _app(_container(fake), const CastTitleWithStatus(title: 'Queue')),
        );
        expect(find.text(label), findsOneWidget);
      });
    }

    testWidgets('the cast button tooltip names the group', (tester) async {
      final fake = FakeCastController()..addSonosFixtures();
      addTearDown(fake.dispose);
      await fake.connect(FakeCastController.sonosLiving);
      await tester.pumpWidget(_app(_container(fake), const CastButton()));
      expect(find.byTooltip('Casting to Living Room + 1'), findsOneWidget);
    });
  });

  group('CastAwareVolumeSlider', () {
    var localChanges = 0;
    Widget slider() => CastAwareVolumeSlider(
      volume: 0.9,
      expanded: true,
      semanticLabel: 'Volume',
      muteTooltip: 'Mute',
      unmuteTooltip: 'Unmute',
      onChanged: (_) => localChanges++,
      onChangeEnd: (_) => localChanges++,
      onMuteToggle: () => localChanges++,
    );

    setUp(() => localChanges = 0);

    testWidgets('idle keeps the local volume and callbacks', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      await tester.pumpWidget(_app(_container(fake), slider()));
      expect(tester.widget<Slider>(find.byType(Slider)).value, 0.9);
      await tester.drag(find.byType(Slider), const Offset(-40, 0));
      expect(localChanges, greaterThan(0));
      expect(fake.session.volume, 1);
    });

    testWidgets('casting shows and sets the receiver volume only', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      await tester.pumpWidget(_app(_container(fake), slider()));
      expect(tester.widget<Slider>(find.byType(Slider)).value, 0.4);
      await tester.drag(find.byType(Slider), const Offset(60, 0));
      await tester.pump();
      expect(fake.session.volume, greaterThan(0.4));
      expect(localChanges, 0);
      // Mute goes to the receiver too, and unmute restores its level.
      final level = fake.session.volume;
      await tester.tap(find.byTooltip('Mute'));
      await tester.pump();
      expect(fake.session.volume, 0);
      await tester.tap(find.byTooltip('Unmute'));
      await tester.pump();
      expect(fake.session.volume, level);
      expect(localChanges, 0);
    });

    for (final releaseWhileDisabled in [true, false]) {
      testWidgets('casting ending while the thumb is held shows the local '
          'volume (released ${releaseWhileDisabled ? 'before' : 'after'} it '
          'ended)', (tester) async {
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        fake.forceSession(_casting());
        await tester.pumpWidget(_app(_container(fake), slider()));
        double shown() => tester.widget<Slider>(find.byType(Slider)).value;
        final hold = await tester.startGesture(
          tester.getCenter(find.byType(Slider)),
        );
        await hold.moveBy(const Offset(40, 0));
        await hold.moveBy(const Offset(20, 0));
        await tester.pump();
        expect(shown(), greaterThan(0.4));
        fake.forceSession(_casting(status: CastStatus.handingBack));
        await tester.pump();
        expect(shown(), 0.9);
        if (releaseWhileDisabled) {
          await hold.up();
          expect(fake.session.volume, 0.4);
        }
        fake.forceSession(const CastSessionState.idle());
        await tester.pumpAndSettle();
        if (!releaseWhileDisabled) {
          await hold.moveBy(const Offset(20, 0));
          await hold.up();
          await tester.pumpAndSettle();
        }
        expect(shown(), 0.9);
        expect(localChanges, 0);
        // The next drag works as usual.
        await tester.drag(find.byType(Slider), const Offset(-40, 0));
        expect(localChanges, greaterThan(0));
      });
    }

    testWidgets('volume support going away mid-drag drops the held value', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      await tester.pumpWidget(_app(_container(fake), slider()));
      final hold = await tester.startGesture(
        tester.getCenter(find.byType(Slider)),
      );
      await hold.moveBy(const Offset(40, 0));
      await hold.moveBy(const Offset(20, 0));
      await tester.pump();
      fake.forceSession(_casting(caps: const CastCapabilities(seek: true)));
      await tester.pump();
      expect(tester.widget<Slider>(find.byType(Slider)).value, 0.4);
      await hold.up();
      expect(fake.session.volume, 0.4);
    });

    testWidgets('casting ending within one frame of a held thumb sends '
        'nothing to the computer', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      await tester.pumpWidget(_app(_container(fake), slider()));
      final hold = await tester.startGesture(
        tester.getCenter(find.byType(Slider)),
      );
      await hold.moveBy(const Offset(40, 0));
      await hold.moveBy(const Offset(20, 0));
      await tester.pump();
      fake
        ..forceSession(_casting(status: CastStatus.handingBack))
        ..forceSession(const CastSessionState.idle());
      await tester.pumpAndSettle();
      await hold.moveBy(const Offset(20, 0));
      await hold.up();
      await tester.pumpAndSettle();
      expect(localChanges, 0);
      expect(tester.widget<Slider>(find.byType(Slider)).value, 0.9);
    });

    for (final sameDevice in [false, true]) {
      testWidgets(
        'a held thumb ${sameDevice ? 'survives a rename' : 'does not follow '
                  'the session to another device'}',
        (tester) async {
          final fake = FakeCastController();
          addTearDown(fake.dispose);
          fake.forceSession(_casting());
          await tester.pumpWidget(_app(_container(fake), slider()));
          double shown() => tester.widget<Slider>(find.byType(Slider)).value;
          final hold = await tester.startGesture(
            tester.getCenter(find.byType(Slider)),
          );
          await hold.moveBy(const Offset(40, 0));
          await hold.moveBy(const Offset(20, 0));
          await tester.pump();
          final held = shown();
          fake.forceSession(
            _casting(
              deviceId: sameDevice ? 'tv' : 'kitchen',
              deviceName: 'Kitchen',
              volume: 0.1,
            ),
          );
          await tester.pump();
          expect(shown(), sameDevice ? held : 0.1);
          await hold.up();
          await tester.pump();
          expect(fake.session.volume, closeTo(sameDevice ? held : 0.1, 0.001));
          expect(localChanges, 0);
        },
      );
    }

    testWidgets('a receiver without volume disables it with the reason', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting(caps: const CastCapabilities(seek: true)));
      await tester.pumpWidget(_app(_container(fake), slider()));
      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
      // The mute button and the slider both say why.
      expect(
        find.byTooltip('Volume is set on Living Room TV'),
        findsNWidgets(2),
      );
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );
    });

    testWidgets('while connecting it shows the local volume, disabled', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting(status: CastStatus.connecting, volume: 1));
      await tester.pumpWidget(_app(_container(fake), slider()));
      expect(tester.widget<Slider>(find.byType(Slider)).value, 0.9);
      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );
      fake.forceSession(_casting());
      await tester.pump();
      expect(tester.widget<Slider>(find.byType(Slider)).value, 0.4);
      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNotNull);
    });

    testWidgets('while connecting without a device name it stays generic', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(
        const CastSessionState(
          status: CastStatus.connecting,
          device: null,
          capabilities: CastCapabilities(volume: true),
          volume: 0.4,
          volumeStep: 5,
          streamMode: CastStreamMode.proxy,
          queueOnReceiver: false,
        ),
      );
      await tester.pumpWidget(_app(_container(fake), slider()));
      expect(find.byTooltip('Connecting...'), findsNWidgets(2));
      expect(find.byTooltip('Connecting to '), findsNothing);
    });

    testWidgets('while connecting the disabled controls say why', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      for (final status in <CastStatus>[
        CastStatus.connecting,
        CastStatus.reconnecting,
        CastStatus.handingBack,
      ]) {
        fake.forceSession(_casting(status: status));
        await tester.pumpWidget(_app(_container(fake), slider()));
        // The mute button and the slider both explain the wait.
        expect(
          find.byTooltip('Connecting to Living Room TV'),
          findsNWidgets(2),
          reason: '$status',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });

    testWidgets('a receiver report mid-drag does not move the thumb', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      late CastVolumeView view;
      await tester.pumpWidget(
        _app(
          _container(fake),
          CastVolumeBuilder(
            volume: 0.9,
            onChanged: (_) {},
            onChangeEnd: (_) {},
            onMuteToggle: () {},
            builder: (context, v) {
              view = v;
              return Text('${v.volume}');
            },
          ),
        ),
      );
      view.onChanged(0.7);
      await tester.pump();
      expect(find.text('0.7'), findsOneWidget);
      // The receiver reports its own level while the thumb is still held.
      fake.forceSession(_casting(volume: 0.2));
      await tester.pump();
      expect(find.text('0.7'), findsOneWidget);
      // Letting go sends the held value; the receiver then owns the thumb.
      view.onChangeEnd(0.7);
      await tester.pump();
      expect(fake.session.volume, closeTo(0.7, 0.001));
      expect(find.text('0.7'), findsOneWidget);
    });

    testWidgets('a reconnect blip keeps the unmute level', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      await tester.pumpWidget(_app(_container(fake), slider()));
      await tester.tap(find.byTooltip('Mute'));
      await tester.pump();
      expect(fake.session.volume, 0);
      // The same receiver drops out and comes back.
      fake.forceSession(_casting(status: CastStatus.reconnecting, volume: 0));
      await tester.pump();
      fake.forceSession(_casting(volume: 0));
      await tester.pump();
      await tester.tap(find.byTooltip('Unmute'));
      await tester.pump();
      expect(fake.session.volume, 0.4);
      // Stopping forgets it.
      await tester.tap(find.byTooltip('Mute'));
      await tester.pump();
      fake.forceSession(const CastSessionState.idle());
      await tester.pump();
      fake.forceSession(_casting(volume: 0));
      await tester.pump();
      await tester.tap(find.byTooltip('Unmute'));
      await tester.pump();
      expect(fake.session.volume, 0.05);
    });

    testWidgets('unmute never goes above where the receiver was heard since', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      await tester.pumpWidget(_app(_container(fake), slider()));
      await tester.tap(find.byTooltip('Mute'));
      await tester.pump();
      for (final level in <double>[0.1, 0]) {
        fake.forceSession(_casting(volume: level));
        await tester.pump();
      }
      await tester.tap(find.byTooltip('Unmute'));
      await tester.pump();
      expect(fake.session.volume, 0.1);
    });

    test('the unmute level follows with no volume control on screen', () {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      final c = _container(fake);
      c.read(castRestoreVolumeProvider.notifier).remember(0.4);
      for (final level in <double>[0, 0.8, 0]) {
        fake.forceSession(_casting(volume: level));
      }
      expect(c.read(castRestoreVolumeProvider), 0.4);
      fake.forceSession(_casting(volume: 0.1));
      fake.forceSession(_casting(volume: 0));
      expect(c.read(castRestoreVolumeProvider), 0.1);
    });

    testWidgets('a dragged value holds until the receiver answers', (
      tester,
    ) async {
      final fake = _SlowVolumeFake(const Duration(milliseconds: 300));
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      await tester.pumpWidget(_app(_container(fake), slider()));
      await tester.drag(find.byType(Slider), const Offset(60, 0));
      await tester.pump(const Duration(milliseconds: 50));
      final dragged = tester.widget<Slider>(find.byType(Slider)).value;
      expect(dragged, greaterThan(0.4));
      expect(fake.session.volume, 0.4);
      await tester.pump(const Duration(milliseconds: 400));
      expect(fake.session.volume, closeTo(dragged, 0.001));
      expect(tester.widget<Slider>(find.byType(Slider)).value, dragged);
    });

    testWidgets('a value the receiver never confirms is released after 2 s', (
      tester,
    ) async {
      final fake = _SlowVolumeFake(null);
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      await tester.pumpWidget(_app(_container(fake), slider()));
      await tester.drag(find.byType(Slider), const Offset(60, 0));
      await tester.pump(const Duration(milliseconds: 1500));
      expect(
        tester.widget<Slider>(find.byType(Slider)).value,
        greaterThan(0.4),
      );
      await tester.pump(const Duration(milliseconds: 700));
      expect(tester.widget<Slider>(find.byType(Slider)).value, 0.4);
    });

    testWidgets('the unmute level is shared by every slider and reset by a '
        'device change', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      final c = _container(fake);
      await tester.pumpWidget(
        _app(c, Column(children: <Widget>[slider(), slider()])),
      );
      await tester.tap(find.byTooltip('Mute').first);
      await tester.pump();
      expect(fake.session.volume, 0);
      // The other slider unmutes to the level the first one muted from.
      await tester.tap(find.byTooltip('Unmute').last);
      await tester.pump();
      expect(fake.session.volume, 0.4);
      // A remount keeps it too.
      await tester.tap(find.byTooltip('Mute').first);
      await tester.pump();
      await tester.pumpWidget(_app(c, Column(children: <Widget>[slider()])));
      await tester.tap(find.byTooltip('Unmute'));
      await tester.pump();
      expect(fake.session.volume, 0.4);
      // Another device starts from the default, not the old device's level.
      await tester.tap(find.byTooltip('Mute'));
      await tester.pump();
      fake.forceSession(_casting(deviceId: 'speaker', volume: 0));
      await tester.pump();
      await tester.tap(find.byTooltip('Unmute'));
      await tester.pump();
      expect(fake.session.volume, 0.05);
    });
  });

  group('lyrics tap-to-seek', () {
    Future<void> pumpLyrics(
      WidgetTester tester,
      FakeCastController fake,
    ) async {
      final c = _container(
        fake,
        extra: <Override>[
          playerStateProvider.overrideWithValue(_playback),
          lyricsProvider.overrideWith(
            (ref, id) async => LyricsResolution(
              lyrics: LyricsList(
                structuredLyrics: <StructuredLyrics>[
                  StructuredLyrics(
                    synced: true,
                    line: <LyricLine>[LyricLine(start: 1000, value: 'Line')],
                  ),
                ],
              ),
              source: LyricsSource.serverSynced,
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        _app(c, const PlaybackLyricsContent(songId: 's1')),
      );
      await tester.pumpAndSettle();
    }

    LyricsDisplayWidget lyrics(WidgetTester tester) =>
        tester.widget<LyricsDisplayWidget>(find.byType(LyricsDisplayWidget));

    testWidgets('seeks while idle and while casting to a seekable receiver', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      await pumpLyrics(tester, fake);
      expect(lyrics(tester).onSeek, isNotNull);
      fake.forceSession(_casting());
      await tester.pumpAndSettle();
      expect(lyrics(tester).onSeek, isNotNull);
    });

    testWidgets('does not seek when the receiver cannot', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting(caps: const CastCapabilities(volume: true)));
      await pumpLyrics(tester, fake);
      expect(lyrics(tester).onSeek, isNull);
    });
  });

  group('CastButton on radio', () {
    PlaybackSnapshot radioAt(String url) => PlaybackSnapshot(
      queueSongIds: const <String>[],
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
        stationId: 'r',
        stationName: 'Radio',
        streamUrl: url,
      ),
    );

    Future<void> pumpRadio(WidgetTester tester, String url) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      final c = _container(
        fake,
        extra: <Override>[playerStateProvider.overrideWithValue(radioAt(url))],
      );
      await tester.pumpWidget(_app(c, const CastButton()));
    }

    VoidCallback? onPressed(WidgetTester tester) =>
        tester.widget<IconButton>(find.byType(IconButton)).onPressed;

    testWidgets('a castable station is enabled', (tester) async {
      await pumpRadio(tester, 'https://example.com/r');
      expect(find.byTooltip('Cast to Device'), findsOneWidget);
      expect(onPressed(tester), isNotNull);
    });

    testWidgets('an HLS station is blocked with a reason', (tester) async {
      await pumpRadio(tester, 'https://example.com/live.m3u8');
      expect(find.byTooltip("This station can't be cast"), findsOneWidget);
      expect(onPressed(tester), isNull);
    });

    testWidgets('iOS is blocked even for a castable station', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      // The framework checks foundation vars before tearDowns run.
      try {
        await pumpRadio(tester, 'https://example.com/r');
        expect(find.byTooltip("This station can't be cast"), findsOneWidget);
        expect(onPressed(tester), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('an HLS station stays usable while a session is active', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      final c = _container(
        fake,
        extra: <Override>[
          playerStateProvider.overrideWithValue(
            radioAt('https://example.com/live.m3u8'),
          ),
        ],
      );
      await tester.pumpWidget(_app(c, const CastButton()));
      expect(find.byTooltip('Casting to Living Room TV'), findsOneWidget);
      expect(onPressed(tester), isNotNull);
    });

    testWidgets('stays usable for a song', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      await tester.pumpWidget(_app(_container(fake), const CastButton()));
      expect(find.byTooltip('Cast to Device'), findsOneWidget);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNotNull,
      );
    });
  });

  group('CastButton casting look (UX-26)', () {
    Future<void> pumpCasting(WidgetTester tester, CastButton button) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      await tester.pumpWidget(_app(_container(fake), button));
    }

    final glow = find.byKey(const ValueKey<String>('castGlowIcon'));

    testWidgets('casting glows in the accent and names no device', (
      tester,
    ) async {
      await pumpCasting(tester, const CastButton());
      final icon = tester.widget<Icon>(glow);
      expect(icon.icon, Icons.cast_connected);
      expect(icon.shadows, isNotEmpty);
      expect(icon.shadows!.first.color.a, greaterThan(0));
      expect(find.text('Living Room TV'), findsNothing);
      expect(find.byTooltip('Casting to Living Room TV'), findsOneWidget);
    });

    for (final (name, flat, areas) in <(String, bool, FlatAreas)>[
      ('surfaces off', true, const FlatAreas(surfaces: false)),
      ('all', true, const FlatAreas()),
    ]) {
      testWidgets('Flat $name: the glow', (tester) async {
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        fake.forceSession(_casting());
        await tester.pumpWidget(
          _app(
            _container(fake),
            const CastButton(),
            buildDarkTheme(Colors.blue, flat: flat, flatAreas: areas),
          ),
        );
        expect(
          tester.widget<Icon>(glow).shadows,
          areas.surfaces ? isEmpty : hasLength(2),
        );
      });
    }

    testWidgets('onArt keeps a white glyph under the accent glow', (
      tester,
    ) async {
      await pumpCasting(tester, const CastButton(onArt: true));
      final icon = tester.widget<Icon>(glow);
      expect(icon.color, Colors.white);
      expect(icon.shadows, isNotEmpty);
    });
  });

  group('unsupported while casting', () {
    final eqOn = eqCapabilitiesProvider.overrideWithValue(
      EqCapabilities.available,
    );

    testWidgets('the EQ quick button is hidden, speed keeps an empty slot', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      await tester.pumpWidget(
        _app(
          _container(fake, extra: <Override>[eqOn]),
          const Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              EqualizerQuickButton(),
              PlaybackSpeedQuickButton(),
            ],
          ),
        ),
      );
      expect(find.byType(IconButton), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('playbackSpeedQuickPlaceholder')),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.speed), findsNothing);
    });

    testWidgets('the EQ settings row is disabled with the reason', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      await tester.pumpWidget(
        _app(_container(fake, extra: <Override>[eqOn]), const EqualizerEntry()),
      );
      expect(find.text('Not available while casting'), findsOneWidget);
      expect(tester.widget<ListTile>(find.byType(ListTile)).enabled, isFalse);
    });

    testWidgets('flag off keeps the backend wording', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting(caps: const CastCapabilities.none()));
      await tester.pumpWidget(
        _app(
          _container(
            fake,
            enabled: false,
            extra: <Override>[
              eqCapabilitiesProvider.overrideWithValue(
                EqCapabilities.unavailable,
              ),
            ],
          ),
          const EqualizerEntry(),
        ),
      );
      expect(find.text('Not available while casting'), findsNothing);
      expect(
        find.text('Equalizer is unavailable with this audio engine.'),
        findsOneWidget,
      );
    });
  });

  group('Now Playing', () {
    Future<ProviderContainer> pumpPhone(
      WidgetTester tester,
      FakeCastController fake, {
      bool enabled = true,
      bool wide = false,
      bool desktop = false,
    }) async {
      setAdaptiveTestViewport(
        tester,
        wide ? const Size(1400, 900) : const Size(390, 844),
      );
      final container = createNowPlayingContainer(
        overrides: <Override>[
          castingEnabledProvider.overrideWithValue(enabled),
          castControllerProvider.overrideWithValue(fake),
          songByIdProvider.overrideWith((ref, id) => Stream.value(_song)),
          songServerDetailsProvider.overrideWith((ref, id) async => null),
          songDownloadStateProvider.overrideWith(
            (ref, id) => SongDownloadState.none,
          ),
          serverUserIsAdminProvider.overrideWith((ref) async => false),
        ],
      );
      container.read(nowPlayingTestPlaybackProvider.notifier).state = _playback;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.android),
            localizationsDelegates: navisLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: _desktopScope(
              tester,
              desktop,
              Scaffold(
                body: NowPlayingScreen(
                  onCollapse: () {},
                  wideEmbeddedMode: wide,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    Slider seekSlider(WidgetTester tester) => tester.widget<Slider>(
      find.byKey(const ValueKey<String>('nowPlayingSeekSlider')),
    );

    testWidgets('names the device on the cast button only while casting', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      await pumpPhone(tester, fake);
      expect(find.byTooltip('Casting to Living Room TV'), findsNothing);
      fake.forceSession(_casting());
      await tester.pumpAndSettle();
      // No "Playing on" pill: the glowing button names the device.
      expect(find.text('Playing on Living Room TV'), findsNothing);
      expect(find.byIcon(Icons.cast_connected), findsWidgets);
      await tester.tap(find.byTooltip('Casting to Living Room TV'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        find.byKey(const ValueKey<String>('castDevicePicker')),
        findsOneWidget,
      );
    }, skip: !sqliteAvailable);

    final chip = find.byKey(const ValueKey<String>('nowPlayingInfoSwitcher'));
    final pickerFinder = find.byKey(const ValueKey<String>('castDevicePicker'));

    testWidgets(
      'phone chip: a tap only cycles; the cast button opens the picker',
      (tester) async {
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        fake.forceSession(_casting());
        await pumpPhone(tester, fake);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(pickerFinder, findsNothing);
        // No cast page on the chip and no pill: the glowing button says it.
        for (var i = 0; i < 6; i++) {
          expect(find.text('Playing on Living Room TV'), findsNothing);
          await tester.tap(chip);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip('Casting to Living Room TV'));
        await tester.pump(const Duration(milliseconds: 600));
        expect(pickerFinder, findsOneWidget);
      },
      skip: !sqliteAvailable,
    );

    testWidgets('phone chip: casting start leaves the chip on its page', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      await pumpPhone(tester, fake);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      final page = find.descendant(of: chip, matching: find.byType(Icon));
      final before = tester.widget<Icon>(page.first).icon;
      fake.forceSession(_casting());
      await tester.pumpAndSettle();
      expect(tester.widget<Icon>(page.first).icon, before);
      expect(find.text('Playing on Living Room TV'), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('phone chip: a device switch renames the cast button', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      await pumpPhone(tester, fake);
      // Page away from the first page, then start casting.
      await tester.tap(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      fake.forceSession(_casting());
      await tester.pumpAndSettle();
      expect(find.byTooltip('Casting to Living Room TV'), findsOneWidget);
      fake.forceSession(
        _casting(deviceId: 'kitchen', deviceName: 'Kitchen Speaker'),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Casting to Kitchen Speaker'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets(
      'phone chip: the dots drop the cast page and the pages it cannot '
      'change, with no error',
      (tester) async {
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        final dots = find.byKey(
          const ValueKey<String>('nowPlayingInfoPageDots'),
        );
        int dotCount() => (tester.widget(dots) as Row).children.length;
        await pumpPhone(tester, fake);
        final before = dotCount();
        fake.forceSession(_casting());
        await tester.pumpAndSettle();
        expect(find.text('Playing on Living Room TV'), findsNothing);
        // Casting hides the pages it cannot change, so compare with the cycle,
        // not with `before`: one tap per dot comes back round to the cast page.
        final casting = dotCount();
        for (var i = 0; i < casting; i++) {
          await tester.tap(chip);
          await tester.pumpAndSettle();
        }
        expect(find.text('Playing on Living Room TV'), findsNothing);
        fake.forceSession(const CastSessionState.idle());
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(dotCount(), before);
      },
      skip: !sqliteAvailable,
    );

    testWidgets('phone chip: casting ending leaves the chip on its page', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      await pumpPhone(tester, fake);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      final page = find.descendant(of: chip, matching: find.byType(Icon));
      final before = tester.widget<Icon>(page.first).icon;
      fake.forceSession(_casting());
      await tester.pumpAndSettle();
      fake.forceSession(const CastSessionState.idle());
      await tester.pumpAndSettle();
      expect(find.text('Playing on Living Room TV'), findsNothing);
      expect(tester.widget<Icon>(page.first).icon, before);
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('wide grid: clicking the cast cell opens the picker', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      await pumpPhone(tester, fake, wide: true, desktop: true);
      await tester.tap(find.text('Playing on Living Room TV').first);
      await tester.pump(const Duration(milliseconds: 600));
      expect(pickerFinder, findsOneWidget);
    }, skip: !sqliteAvailable);

    for (final speed in <bool>[false, true]) {
      testWidgets('wide grid: Speed & Pitch cell ${speed ? 'kept' : 'hidden'} '
          'while casting ${speed ? 'with' : 'without'} speed', (tester) async {
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        fake.forceSession(
          _casting(
            caps: CastCapabilities(seek: true, volume: true, speed: speed),
          ),
        );
        await pumpPhone(tester, fake, wide: true, desktop: true);
        expect(
          find.text('Speed & Pitch'),
          speed ? findsOneWidget : findsNothing,
        );
      }, skip: !sqliteAvailable);
    }

    testWidgets('the settings sheet volume drives the receiver, not the '
        'local player', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      final container = await pumpPhone(tester, fake, desktop: true);
      final localBefore = container.read(playbackVolumeProvider);
      await tester.tap(find.byKey(const ValueKey('nowPlayingSettingsAction')));
      await tester.pumpAndSettle();
      final slider = find.descendant(
        of: find.byKey(const ValueKey('nowPlayingSettingsSheet')),
        matching: find.byType(Slider),
      );
      expect(tester.widget<Slider>(slider).value, closeTo(0.4, 0.001));
      expect(find.text('40%'), findsOneWidget);
      await tester.drag(slider, const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(fake.session.volume, greaterThan(0.4));
      expect(container.read(playbackVolumeProvider), localBefore);

      fake.forceSession(_casting(caps: const CastCapabilities(seek: true)));
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).onChanged, isNull);
      expect(find.text('Volume is set on Living Room TV'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('flag off never shows the line', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting());
      await pumpPhone(tester, fake, enabled: false);
      expect(find.text('Playing on Living Room TV'), findsNothing);
      expect(seekSlider(tester).onChanged, isNotNull);
    }, skip: !sqliteAvailable);

    testWidgets('the seek bar follows the receiver capability', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      await pumpPhone(tester, fake);
      expect(seekSlider(tester).onChanged, isNotNull);
      fake.forceSession(_casting(caps: const CastCapabilities(volume: true)));
      await tester.pumpAndSettle();
      expect(seekSlider(tester).onChanged, isNull);
      fake.forceSession(_casting());
      await tester.pumpAndSettle();
      expect(seekSlider(tester).onChanged, isNotNull);
    }, skip: !sqliteAvailable);
  });

  group('QueueScreen', () {
    for (final casting in <bool>[false, true]) {
      testWidgets('app bar subtitle ${casting ? 'shown' : 'hidden'}', (
        tester,
      ) async {
        final fake = FakeCastController();
        addTearDown(fake.dispose);
        if (casting) fake.forceSession(_casting());
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: _container(fake),
            child: MaterialApp(
              localizationsDelegates: navisLocalizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: const QueueScreen(),
            ),
          ),
        );
        await tester.pump();
        expect(
          find.text('Playing on Living Room TV'),
          casting ? findsOneWidget : findsNothing,
        );
      });
    }
  });
}
