import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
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
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/playback_quick_actions.dart';
import 'package:navis/src/features/player/presentation/queue_screen.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

CastSessionState _casting({
  CastCapabilities caps = const CastCapabilities(seek: true, volume: true),
  CastStatus status = CastStatus.casting,
  double volume = 0.4,
}) => CastSessionState(
  status: status,
  device: CastDevice(
    id: 'tv',
    name: 'Living Room TV',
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

Widget _app(ProviderContainer c, Widget home) => UncontrolledProviderScope(
  container: c,
  child: MaterialApp(
    localizationsDelegates: navisLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: Center(child: home)),
  ),
);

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

    testWidgets('a receiver without volume disables it with the reason', (
      tester,
    ) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      fake.forceSession(_casting(caps: const CastCapabilities(seek: true)));
      await tester.pumpWidget(_app(_container(fake), slider()));
      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
      expect(find.byTooltip('Volume is set on Living Room TV'), findsOneWidget);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );
    });
  });

  group('CastButton on radio', () {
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
        stationId: 'r',
        stationName: 'Radio',
        streamUrl: 'https://example.com/r',
      ),
    );

    testWidgets('is disabled with a reason while idle', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      final c = _container(
        fake,
        extra: <Override>[playerStateProvider.overrideWithValue(radio)],
      );
      await tester.pumpWidget(_app(c, const CastButton()));
      expect(find.byTooltip("Radio can't be cast yet"), findsOneWidget);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );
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

    testWidgets('onlyWhileActive renders nothing while idle', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      await tester.pumpWidget(
        _app(_container(fake), const CastButton(onlyWhileActive: true)),
      );
      expect(find.byType(IconButton), findsNothing);
      fake.forceSession(_casting());
      await tester.pump();
      expect(find.byTooltip('Casting to Living Room TV'), findsOneWidget);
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
    }) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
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
            home: Scaffold(body: NowPlayingScreen(onCollapse: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    Slider seekSlider(WidgetTester tester) => tester.widget<Slider>(
      find.byKey(const ValueKey<String>('nowPlayingSeekSlider')),
    );

    testWidgets('shows Playing on {device} only while casting', (tester) async {
      final fake = FakeCastController();
      addTearDown(fake.dispose);
      await pumpPhone(tester, fake);
      expect(find.text('Playing on Living Room TV'), findsNothing);
      fake.forceSession(_casting());
      await tester.pumpAndSettle();
      expect(find.text('Playing on Living Room TV'), findsOneWidget);
      expect(find.byIcon(Icons.cast_connected), findsWidgets);
      // Holding the line opens the picker, like the other held lines.
      await tester.longPress(find.text('Playing on Living Room TV'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        find.byKey(const ValueKey<String>('castDevicePicker')),
        findsOneWidget,
      );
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
