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
import 'package:navis/src/features/casting/presentation/cast_next_track_hint.dart';
import 'package:navis/src/features/casting/presentation/cast_status_line.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_chip.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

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

const _radio = PlaybackSnapshot(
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

CastSessionState _casting({
  CastCapabilities caps = const CastCapabilities(seek: true, volume: true),
  String name = 'Living Room TV',
}) => CastSessionState(
  status: CastStatus.casting,
  device: CastDevice(
    id: 'tv',
    name: name,
    kind: CastDeviceKind.upnp,
    lastSeen: DateTime(2026),
  ),
  capabilities: caps,
  volume: 0.46,
  volumeStep: 5,
  streamMode: CastStreamMode.proxy,
  queueOnReceiver: false,
);

void main() {
  Future<FakeCastController> pump(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double scale = 1,
    CastSessionState? session,
    PlaybackSnapshot playback = _playback,
    String layout = 'classic',
    // A connecting session animates for ever.
    bool settle = true,
  }) async {
    setAdaptiveTestViewport(tester, size);
    final fake = FakeCastController();
    addTearDown(fake.dispose);
    if (session != null) fake.forceSession(session);
    final container = createNowPlayingContainer(
      overrides: <Override>[
        castingEnabledProvider.overrideWithValue(true),
        castControllerProvider.overrideWithValue(fake),
        songByIdProvider.overrideWith((ref, id) => Stream.value(_song)),
        songServerDetailsProvider.overrideWith((ref, id) async => null),
        songDownloadStateProvider.overrideWith(
          (ref, id) => SongDownloadState.none,
        ),
        serverUserIsAdminProvider.overrideWith((ref) async => false),
      ],
    );
    container.read(nowPlayingTestPlaybackProvider.notifier).state = playback;
    await container
        .read(navisDatabaseProvider)
        .appSettingsDao
        .updateNowPlayingLayout(layout);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(platform: TargetPlatform.android),
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(body: NowPlayingScreen(onCollapse: () {})),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump(const Duration(milliseconds: 600));
    }
    return fake;
  }

  final pill = find.byKey(const ValueKey<String>('castPlayingPill'));
  final reason = find.byKey(const ValueKey<String>('nowPlayingSeekReason'));
  final seekSlider = find.byKey(const ValueKey('nowPlayingSeekSlider'));

  group('Now Playing while casting', () {
    testWidgets('idle: no pill and no seek reason', (tester) async {
      await pump(tester);
      expect(pill, findsNothing);
      expect(reason, findsNothing);
    }, skip: !sqliteAvailable);

    // NPW1 P2b: the full What's Next sheet carries the cast status header.
    testWidgets('upNext, casting: the full queue sheet header is '
        'CastTitleWithStatus', (tester) async {
      await pump(tester, session: _casting(), layout: 'upNext');
      final container = ProviderScope.containerOf(
        tester.element(find.byType(NowPlayingScreen)),
      );
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(find.byType(QueueSheet), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(QueueSheet),
          matching: find.byType(CastTitleWithStatus),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    for (final (size, scale) in const <(Size, double)>[
      (Size(390, 844), 1.0),
      (Size(320, 640), 1.0),
      (Size(390, 844), 2.0),
      (Size(320, 640), 2.0),
    ]) {
      testWidgets('casting at ${size.width.toInt()}x${size.height.toInt()} '
          'text x$scale: the pill is one line, the chip has no cast page', (
        tester,
      ) async {
        await pump(tester, size: size, scale: scale, session: _casting());
        expect(pill, findsOneWidget);
        expect(find.text('Playing on Living Room TV'), findsOneWidget);
        final box = tester.getRect(pill);
        expect(box.height, lessThanOrEqualTo(48));
        expect(box.width, lessThanOrEqualTo(size.width));
        expect(reason, findsNothing);
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    for (final (size, scale) in const <(Size, double)>[
      (Size(390, 844), 1.0),
      (Size(320, 640), 1.0),
      (Size(320, 640), 1.3),
      (Size(320, 640), 2.0),
    ]) {
      for (final layout in const <String>[
        'classic',
        'coverFirst',
        'justTheMusic',
        'upNext',
      ]) {
        testWidgets('$layout at ${size.width.toInt()}x${size.height.toInt()} '
            'text x$scale: the drag handle sits above the pill', (
          tester,
        ) async {
          await pump(
            tester,
            size: size,
            scale: scale,
            session: _casting(),
            layout: layout,
          );
          final handle = tester.getRect(
            find.byKey(const ValueKey('nowPlayingHandle')),
          );
          final box = tester.getRect(pill);
          expect(handle.bottom, lessThan(box.top));
          expect(tester.takeException(), isNull);
        }, skip: !sqliteAvailable);
      }
    }

    for (final status in const <CastStatus>[
      CastStatus.connecting,
      CastStatus.reconnecting,
      CastStatus.handingBack,
    ]) {
      testWidgets('${status.name}: no "Playing on" pill', (tester) async {
        final session = _casting();
        await pump(
          tester,
          settle: false,
          session: CastSessionState(
            status: status,
            device: session.device,
            capabilities: session.capabilities,
            volume: session.volume,
            volumeStep: session.volumeStep,
            streamMode: session.streamMode,
            queueOnReceiver: false,
          ),
        );
        expect(pill, findsNothing);
        expect(find.textContaining('Playing on'), findsNothing);
      }, skip: !sqliteAvailable);
    }

    testWidgets('the pill opens the picker', (tester) async {
      await pump(tester, session: _casting());
      await tester.tap(pill);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byKey(const ValueKey('castDevicePicker')), findsWidgets);
    }, skip: !sqliteAvailable);

    testWidgets('radio keeps its glowing top-bar cast icon, no device name', (
      tester,
    ) async {
      await pump(tester, session: _casting(), playback: _radio);
      expect(pill, findsNothing);
      expect(find.text('Living Room TV'), findsNothing);
      final action = find.byKey(const ValueKey('nowPlayingCastAction'));
      expect(action, findsOneWidget);
      expect(find.byTooltip('Casting to Living Room TV'), findsOneWidget);
      final glow = find.descendant(
        of: action,
        matching: find.byKey(const ValueKey<String>('castGlowIcon')),
      );
      expect(tester.widget<Icon>(glow).shadows, isNotEmpty);
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('a receiver that cannot seek: dimmed bar and one reason line', (
      tester,
    ) async {
      await pump(
        tester,
        session: _casting(caps: const CastCapabilities(volume: true)),
      );
      expect(find.text("This device can't seek"), findsOneWidget);
      expect(tester.widget<Slider>(seekSlider).onChanged, isNull);
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('the seek reason fits 320x640 at text x2', (tester) async {
      await pump(
        tester,
        size: const Size(320, 640),
        scale: 2,
        session: _casting(caps: const CastCapabilities(volume: true)),
      );
      expect(reason, findsOneWidget);
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('a seekable receiver shows no reason', (tester) async {
      await pump(tester, session: _casting());
      expect(reason, findsNothing);
      expect(tester.widget<Slider>(seekSlider).onChanged, isNotNull);
    }, skip: !sqliteAvailable);

    for (final (size, scale) in const <(Size, double)>[
      (Size(390, 844), 1.0),
      (Size(320, 640), 1.0),
      (Size(390, 844), 2.0),
    ]) {
      testWidgets('rendered audio: the next-track hint takes the chip row at '
          '${size.width.toInt()} text x$scale', (tester) async {
        await pump(
          tester,
          size: size,
          scale: scale,
          session: _casting(
            caps: const CastCapabilities(
              seek: true,
              volume: true,
              rendered: true,
              applyNow: true,
            ),
          ),
        );
        expect(find.text('Applies from the next track'), findsOneWidget);
        expect(find.text('Apply now'), findsOneWidget);
        expect(find.byType(NowPlayingInfoChip), findsNothing);
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    for (final size in const <Size>[Size(390, 844), Size(834, 1100)]) {
      testWidgets('Cover First ${size.width.toInt()}: rendered audio keeps the '
          'next-track hint, not the chip', (tester) async {
        await pump(
          tester,
          size: size,
          layout: 'coverFirst',
          session: _casting(
            caps: const CastCapabilities(
              seek: true,
              volume: true,
              rendered: true,
              applyNow: true,
            ),
          ),
        );
        expect(find.byType(CastNextTrackHint), findsOneWidget);
        expect(find.byType(NowPlayingInfoChip), findsNothing);
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    testWidgets('Cover First, not rendered: neither the chip nor the hint', (
      tester,
    ) async {
      await pump(tester, layout: 'coverFirst', session: _casting());
      expect(find.byType(NowPlayingInfoChip), findsNothing);
      expect(find.byType(CastNextTrackHint), findsNothing);
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('not rendered: the chip stays and no hint shows', (
      tester,
    ) async {
      await pump(tester, session: _casting());
      expect(find.byType(NowPlayingInfoChip), findsOneWidget);
      expect(find.text('Applies from the next track'), findsNothing);
      // The cast page is gone from the chip: "Playing on" is the pill only.
      expect(find.text('Playing on Living Room TV'), findsOneWidget);
    }, skip: !sqliteAvailable);
  });

  group('the phone settings sheet', () {
    final settings = find.byKey(const ValueKey('nowPlayingSettingsAction'));
    final sheetSlider = find.descendant(
      of: find.byKey(const ValueKey<String>('nowPlayingSettingsSheet')),
      matching: find.byType(Slider),
    );
    final header = find.byKey(
      const ValueKey<String>('nowPlayingSheetCastVolume'),
    );

    testWidgets('idle: no volume slider', (tester) async {
      await pump(tester);
      await tester.tap(settings);
      await tester.pumpAndSettle();
      expect(header, findsNothing);
      expect(sheetSlider, findsNothing);
    }, skip: !sqliteAvailable);

    for (final scale in const <double>[1, 2]) {
      testWidgets('casting: receiver volume slider at text x$scale', (
        tester,
      ) async {
        await pump(
          tester,
          size: const Size(320, 640),
          scale: scale,
          session: _casting(),
        );
        await tester.tap(settings);
        await tester.pumpAndSettle();
        expect(header, findsOneWidget);
        expect(find.text('Living Room TV'), findsWidgets);
        expect(tester.widget<Slider>(sheetSlider).onChanged, isNotNull);
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    for (final (width, scale) in const <(double, double)>[
      (390.0, 1.0),
      (320.0, 2.0),
    ]) {
      testWidgets('casting: one header row, icon + name left, % right '
          '(${width.toInt()} wide, text x$scale)', (tester) async {
        await pump(
          tester,
          size: Size(width, 640),
          scale: scale,
          session: _casting(),
        );
        await tester.tap(settings);
        await tester.pumpAndSettle();
        final icon = find.descendant(
          of: header,
          matching: find.byIcon(Icons.cast_connected),
        );
        final name = find.descendant(
          of: header,
          matching: find.text('Living Room TV'),
        );
        final percent = find.descendant(
          of: header,
          matching: find.textContaining('%'),
        );
        expect(icon, findsOneWidget);
        expect(name, findsOneWidget);
        expect(percent, findsOneWidget);
        expect(tester.getSize(icon).width, 24);
        // One row: same vertical band, icon, name, then % at the far right.
        expect(
          tester.getCenter(icon).dy,
          closeTo(tester.getCenter(name).dy, 6),
        );
        expect(
          tester.getRect(icon).right,
          lessThanOrEqualTo(tester.getRect(name).left),
        );
        expect(
          tester.getRect(name).right,
          lessThanOrEqualTo(tester.getRect(percent).left),
        );
        expect(
          tester.getRect(percent).right,
          lessThanOrEqualTo(width - 16 + 0.5),
        );
        // No separate "Volume" heading, one % on the sheet.
        expect(find.text('Volume'), findsNothing);
        expect(find.textContaining('%'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }, skip: !sqliteAvailable);
    }

    testWidgets('casting: a long device name ellipsizes, the % stays whole', (
      tester,
    ) async {
      const long =
          'The Very Long Named Living Room Soundbar And Subwoofer Receiver';
      await pump(
        tester,
        size: const Size(320, 640),
        scale: 2,
        session: _casting(name: long),
      );
      await tester.tap(settings);
      await tester.pumpAndSettle();
      final name = find.descendant(of: header, matching: find.text(long));
      final percent = find.descendant(
        of: header,
        matching: find.textContaining('%'),
      );
      expect(
        tester.getRect(name).right,
        lessThanOrEqualTo(tester.getRect(percent).left),
      );
      expect(tester.getRect(percent).right, lessThanOrEqualTo(320 - 16 + 0.5));
      expect(tester.takeException(), isNull);
    }, skip: !sqliteAvailable);

    testWidgets('fixed receiver volume: the slider is disabled', (
      tester,
    ) async {
      await pump(
        tester,
        session: _casting(caps: const CastCapabilities(seek: true)),
      );
      await tester.tap(settings);
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(sheetSlider).onChanged, isNull);
      // Touch users see the reason, not only a tooltip.
      expect(find.text('Volume is set on Living Room TV'), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('the sheet carries no next-track hint', (tester) async {
      await pump(
        tester,
        session: _casting(
          caps: const CastCapabilities(
            seek: true,
            volume: true,
            rendered: true,
            applyNow: true,
          ),
        ),
      );
      await tester.tap(settings);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('nowPlayingSettingsSheet')),
          matching: find.byType(CastNextTrackHint),
        ),
        findsNothing,
      );
    }, skip: !sqliteAvailable);
  });
}
