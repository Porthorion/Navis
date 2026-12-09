import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/song_download_status_icon.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/presentation/cast_availability.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

const _playback = PlaybackSnapshot(
  queueSongIds: <String>['s1', 's2', 's3'],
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

class _PitchedAdjustments extends PlaybackAdjustmentController {
  @override
  Future<PlaybackAdjustmentState> build() async => PlaybackAdjustmentState(
    values: const PlaybackAdjustments(speed: 1.25, pitchSemitones: 2),
  );
}

void main() {
  Future<void> pumpPanel(
    WidgetTester tester, {
    PlaybackSnapshot playback = _playback,
    VoidCallback? onOpenQueue,
    bool casting = false,
  }) async {
    // Wide enough that the shared info grid resolves the desktop runtime.
    setAdaptiveTestViewport(tester, const Size(1280, 800));
    final container = createNowPlayingContainer(
      overrides: <Override>[
        playbackAdjustmentsProvider.overrideWith(_PitchedAdjustments.new),
        if (casting) castActiveProvider.overrideWithValue(true),
        songByIdProvider.overrideWith((ref, id) => Stream.value(_song)),
        songServerDetailsProvider.overrideWith((ref, id) async => null),
        songDownloadStateProvider.overrideWith(
          (ref, id) => SongDownloadState.none,
        ),
        serverUserIsAdminProvider.overrideWith((ref) async => false),
      ],
    );
    emitNowPlayingPlayback(container, playback);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: NowPlayingInfoSidePanel(onOpenQueue: onOpenQueue),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('renders the info cells of the current track', (tester) async {
    await pumpPanel(tester);
    expect(find.text('FLAC • 900 Kb/s'), findsOneWidget);
    expect(find.text('Playing 1 of 3'), findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets('the speed cell shows the stored pitch', (tester) async {
    await pumpPanel(tester);
    expect(find.textContaining('semitones'), findsOneWidget);
  }, skip: !sqliteAvailable);

  testWidgets('the speed cell drops pitch while casting', (tester) async {
    await pumpPanel(tester, casting: true);
    expect(find.text('1.25×'), findsOneWidget);
    expect(find.textContaining('semitones'), findsNothing);
  }, skip: !sqliteAvailable);

  testWidgets('the Queue cell calls onOpenQueue', (tester) async {
    var opened = 0;
    await pumpPanel(tester, onOpenQueue: () => opened++);
    await tester.tap(find.text('Playing 1 of 3'));
    await tester.pumpAndSettle();
    expect(opened, 1);
  }, skip: !sqliteAvailable);

  testWidgets('the Quality cell opens the desktop track info dialog', (
    tester,
  ) async {
    await pumpPanel(tester);
    await tester.tap(find.text('FLAC • 900 Kb/s'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('desktopMediaInfoDialog')),
      findsOneWidget,
    );
  }, skip: !sqliteAvailable);

  testWidgets('radio has nothing to open: no Queue or Quality action', (
    tester,
  ) async {
    var opened = 0;
    await pumpPanel(
      tester,
      onOpenQueue: () => opened++,
      playback: _playback.copyWith(
        radioStation: const RadioStationMetadata(
          stationId: 'radio-1',
          stationName: 'Test Radio',
          streamUrl: 'https://example.com/radio',
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(opened, 0);
  }, skip: !sqliteAvailable);
}
