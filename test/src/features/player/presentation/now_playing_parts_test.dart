import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/rating_widget.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_actions.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_chip.dart';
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
  bool likeUnavailableRemote = false,
  bool showCastButton = false,
  String? castDeviceName,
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
  likeUnavailableRemote: likeUnavailableRemote,
  shuffleOn: false,
  showCastButton: showCastButton,
  castDeviceName: castDeviceName,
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

  group('NowPlayingActionRow', () {
    late AppNoticeController notices;
    setUp(() {
      notices = AppNoticeController();
      addTearDown(notices.dispose);
    });

    Future<List<String>> pumpRow(
      WidgetTester tester,
      NowPlayingViewModel vm,
    ) async {
      final calls = <String>[];
      // The cast button also needs the feature flag; the part's own switch is
      // vm.showCastButton.
      final container = createNowPlayingContainer(
        overrides: [castingEnabledProvider.overrideWith((ref) => true)],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: AppNoticeScope(
            notifier: notices,
            child: _app(
              SizedBox(
                width: 400,
                child: NowPlayingActionRow(
                  vm: vm,
                  showLyrics: false,
                  onQueue: () => calls.add('queue'),
                  onLike: () => calls.add('like'),
                  onLyrics: () => calls.add('lyrics'),
                  onSettings: () => calls.add('settings'),
                ),
              ),
            ),
          ),
        ),
      );
      return calls;
    }

    testWidgets('Queue, Like, Lyrics and Settings call their callbacks', (
      tester,
    ) async {
      final calls = await pumpRow(tester, _vm());
      await tester.tap(find.byTooltip('Queue'));
      await tester.tap(find.byTooltip('Like'));
      await tester.tap(find.byTooltip('Lyrics'));
      await tester.tap(find.byKey(const ValueKey('nowPlayingSettingsAction')));
      expect(calls, ['queue', 'like', 'lyrics', 'settings']);
    }, skip: !sqliteAvailable);

    testWidgets('a remote like shows the notice, not onLike', (tester) async {
      final calls = await pumpRow(tester, _vm(likeUnavailableRemote: true));
      await tester.tap(find.byTooltip('Like unavailable for remote songs'));
      await tester.pump();
      expect(calls, isEmpty);
      expect(notices.notice?.message, 'Not available for remote tracks.');
    }, skip: !sqliteAvailable);

    testWidgets('showCastButton false hides the cast button', (tester) async {
      await pumpRow(tester, _vm());
      expect(find.byTooltip('Cast to Device'), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('showCastButton true shows the cast button', (tester) async {
      await pumpRow(tester, _vm(showCastButton: true));
      expect(find.byTooltip('Cast to Device'), findsOneWidget);
    }, skip: !sqliteAvailable);
  });

  group('NowPlayingInfoChip (no ProviderScope)', () {
    const quality = NowPlayingInfoPage(
      icon: Icons.info_outline,
      semanticLabel: 'Audio quality',
      value: 'FLAC',
      isQualityPage: true,
    );
    const queue = NowPlayingInfoPage(
      icon: Icons.queue_music_outlined,
      semanticLabel: 'Queue',
      value: 'Playing 2 of 5',
      isQueuePage: true,
    );
    const cast = NowPlayingInfoPage(
      icon: Icons.cast_connected,
      semanticLabel: 'Playing on TV',
      value: 'Playing on TV',
      isCastPage: true,
    );
    const rating = NowPlayingInfoPage(
      icon: Icons.star_border,
      semanticLabel: 'Rating',
      value: '3 stars',
      isRatingPage: true,
    );

    Widget chip(
      List<NowPlayingInfoPage> pages, {
      String? castDeviceName,
      Future<void> Function()? Function(NowPlayingInfoPage)? openFor,
      ValueChanged<int>? onRate,
    }) => _app(
      SizedBox(
        width: 300,
        child: NowPlayingInfoChip(
          vm: _vm(castDeviceName: castDeviceName),
          pages: pages,
          rating: 3,
          openFor: openFor ?? (_) => null,
          onRate: onRate,
        ),
      ),
    );

    testWidgets('a tap cycles through the pages', (tester) async {
      await tester.pumpWidget(chip([quality, queue]));
      expect(find.text('FLAC'), findsOneWidget);
      await tester.tap(find.text('FLAC'));
      await tester.pumpAndSettle();
      expect(find.text('Playing 2 of 5'), findsOneWidget);
      await tester.tap(find.text('Playing 2 of 5'));
      await tester.pumpAndSettle();
      expect(find.text('FLAC'), findsOneWidget);
    });

    testWidgets('a hold opens what openFor returns for the shown page', (
      tester,
    ) async {
      final opened = <String>[];
      await tester.pumpWidget(
        chip(
          [quality, queue],
          openFor: (page) =>
              () async => opened.add(page.semanticLabel),
        ),
      );
      await tester.longPress(find.text('FLAC'));
      await tester.pumpAndSettle();
      expect(opened, ['Audio quality']);
    });

    testWidgets('a cast device appearing jumps to the cast page', (
      tester,
    ) async {
      await tester.pumpWidget(chip([quality, queue]));
      await tester.tap(find.text('FLAC'));
      await tester.pumpAndSettle();
      expect(find.text('Playing 2 of 5'), findsOneWidget);

      await tester.pumpWidget(
        chip([cast, quality, queue], castDeviceName: 'TV'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Playing on TV'), findsOneWidget);
      expect(find.text('Playing 2 of 5'), findsNothing);
    });

    testWidgets('holding the rating page shows the stars and rates', (
      tester,
    ) async {
      final rated = <int>[];
      await tester.pumpWidget(chip([rating], onRate: rated.add));
      expect(find.byType(RatingWidget), findsNothing);
      await tester.longPress(find.text('3 stars'));
      await tester.pumpAndSettle();
      expect(find.byType(RatingWidget), findsOneWidget);
      await tester.tap(
        find
            .descendant(
              of: find.byType(RatingWidget),
              matching: find.byIcon(Icons.star_border),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(rated, hasLength(1));
      expect(find.byType(RatingWidget), findsNothing);
    });

    testWidgets('without onRate a hold on the rating page does nothing', (
      tester,
    ) async {
      await tester.pumpWidget(chip([rating]));
      await tester.longPress(find.text('3 stars'));
      await tester.pumpAndSettle();
      expect(find.byType(RatingWidget), findsNothing);
    });
  });
}
