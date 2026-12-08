import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_seek_bar.dart';
import 'package:navis/src/features/player/presentation/now_playing_transport_controls.dart';
import 'package:navis/src/features/player/presentation/now_playing_view_model.dart';

import '../../../../helpers/haptics_spy.dart';
import '../../../../helpers/now_playing_harness.dart';
import '../../../../helpers/test_database.dart';

/// The Now Playing parts are provider-free: they take a view model, a progress
/// listenable and callbacks, so these tests mount them without the screen.
NowPlayingViewModel _vm({
  bool isRadio = false,
  bool playing = false,
  bool canSeek = true,
}) => NowPlayingViewModel(
  songId: 'song-1',
  queueIndex: 0,
  isRadio: isRadio,
  playing: playing,
  loading: false,
  duration: const Duration(minutes: 3),
  repeatMode: AudioServiceRepeatMode.none,
  canSeek: canSeek,
  isLiked: false,
  likeUnavailableRemote: false,
  shuffleOn: false,
  showCastButton: false,
  castDeviceName: null,
);

NowPlayingProgress _progress(int seconds) => (
  position: Duration(seconds: seconds),
  buffer: const PlaybackBufferState.idle(),
);

Widget _app(Widget child) => MaterialApp(
  theme: ThemeData(platform: TargetPlatform.android),
  localizationsDelegates: navisLocalizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: Center(child: child)),
);

final _sliderKey = find.byKey(const ValueKey<String>('nowPlayingSeekSlider'));

void main() {
  group('NowPlayingSeekBar (no ProviderScope)', () {
    testWidgets('the progress notifier moves the thumb and the label', (
      tester,
    ) async {
      final progress = ValueNotifier<NowPlayingProgress>(_progress(10));
      addTearDown(progress.dispose);
      await tester.pumpWidget(
        _app(
          NowPlayingSeekBar(
            vm: _vm(),
            progress: progress,
            readHandler: () => null,
          ),
        ),
      );
      expect(tester.widget<Slider>(_sliderKey).value, 10000);
      expect(find.text('0:10'), findsOneWidget);

      progress.value = _progress(25);
      await tester.pump();
      expect(tester.widget<Slider>(_sliderKey).value, 25000);
      expect(find.text('0:25'), findsOneWidget);
    });

    testWidgets('canSeek false disables the slider', (tester) async {
      final progress = ValueNotifier<NowPlayingProgress>(_progress(10));
      addTearDown(progress.dispose);
      await tester.pumpWidget(
        _app(
          NowPlayingSeekBar(
            vm: _vm(canSeek: false),
            progress: progress,
            readHandler: () => null,
          ),
        ),
      );
      expect(tester.widget<Slider>(_sliderKey).onChanged, isNull);
    });

    testWidgets('no handler: a drag release is silent', (tester) async {
      final progress = ValueNotifier<NowPlayingProgress>(_progress(10));
      addTearDown(progress.dispose);
      await tester.pumpWidget(
        _app(
          NowPlayingSeekBar(
            vm: _vm(),
            progress: progress,
            readHandler: () => null,
          ),
        ),
      );
      final spy = HapticsSpy.install(tester);
      final drag = await tester.startGesture(tester.getCenter(_sliderKey));
      await drag.moveBy(const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 400));
      await drag.up();
      await tester.pump();
      expect(await spy.take(tester), isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('NowPlayingTransport', () {
    Future<List<String>> pumpTransport(
      WidgetTester tester,
      NowPlayingViewModel vm,
    ) async {
      final calls = <String>[];
      final container = createNowPlayingContainer();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: _app(
            SizedBox(
              width: 400,
              child: NowPlayingTransport(
                vm: vm,
                onPlayPause: () => calls.add('playPause'),
                onPrevious: () => calls.add('previous'),
                onNext: () => calls.add('next'),
                onRepeat: () => calls.add('repeat'),
                onStopRadio: () => calls.add('stopRadio'),
              ),
            ),
          ),
        ),
      );
      return calls;
    }

    testWidgets('Play, Next, Previous and Repeat call their callbacks', (
      tester,
    ) async {
      final calls = await pumpTransport(tester, _vm());
      await tester.tap(find.byTooltip('Play'));
      await tester.tap(find.byTooltip('Next'));
      await tester.tap(find.byTooltip('Previous'));
      await tester.tap(find.byTooltip('Repeat Off'));
      expect(calls, ['playPause', 'next', 'previous', 'repeat']);
    }, skip: !sqliteAvailable);

    testWidgets('radio shows Stop and calls onStopRadio', (tester) async {
      final calls = await pumpTransport(tester, _vm(isRadio: true));
      expect(find.byTooltip('Next'), findsNothing);
      await tester.tap(find.byTooltip('Stop Radio'));
      expect(calls, ['stopRadio']);
    }, skip: !sqliteAvailable);
  });
}
