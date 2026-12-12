import 'package:audio_service/audio_service.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/app_notice.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/cover_art_source.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/remote_source_indicator.dart';
import 'package:navis/src/common_widgets/rating_widget.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_actions.dart';
import 'package:navis/src/features/player/presentation/now_playing_artwork_scope.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover.dart';
import 'package:navis/src/features/player/presentation/now_playing_info_chip.dart';
import 'package:navis/src/features/player/presentation/now_playing_phone_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_seek_bar.dart';
import 'package:navis/src/features/player/presentation/now_playing_title_block.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/player/presentation/now_playing_transport_controls.dart';
import 'package:navis/src/features/player/presentation/now_playing_view_model.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/theme/artwork_shape.dart';

import '../../../../helpers/failing_cover_cache_manager.dart';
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
  bool isLiked = false,
  AudioServiceRepeatMode repeatMode = AudioServiceRepeatMode.none,
  bool showCastButton = false,
  String? castDeviceName,
}) => NowPlayingViewModel(
  songId: 'song-1',
  queueIndex: 0,
  isRadio: isRadio,
  playing: playing,
  loading: false,
  duration: const Duration(minutes: 3),
  repeatMode: repeatMode,
  canSeek: canSeek,
  isLiked: isLiked,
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

    testWidgets('showRemaining counts down; the default keeps the total', (
      tester,
    ) async {
      final progress = ValueNotifier<NowPlayingProgress>(_progress(118));
      addTearDown(progress.dispose);
      Widget bar({required bool remaining}) => _app(
        NowPlayingSeekBar(
          vm: _vm(),
          progress: progress,
          readHandler: () => null,
          showRemaining: remaining,
        ),
      );
      await tester.pumpWidget(bar(remaining: true));
      expect(find.text('\u22121:02'), findsOneWidget);
      progress.value = _progress(170);
      await tester.pump();
      expect(find.text('\u22120:10'), findsOneWidget);
      // Past the end (a late position tick) clamps at zero.
      progress.value = _progress(200);
      await tester.pump();
      expect(find.text('\u22120:00'), findsOneWidget);
      await tester.pumpWidget(bar(remaining: false));
      expect(find.text('3:00'), findsOneWidget);
    });

    testWidgets('showRemaining keeps the minus in front under RTL', (
      tester,
    ) async {
      final progress = ValueNotifier<NowPlayingProgress>(_progress(118));
      addTearDown(progress.dispose);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.rtl,
          child: _app(
            NowPlayingSeekBar(
              vm: _vm(),
              progress: progress,
              readHandler: () => null,
              showRemaining: true,
            ),
          ),
        ),
      );
      final label = tester.widget<Text>(find.text('\u22121:02'));
      expect(label.textDirection, TextDirection.ltr);
    });

    testWidgets('showRemaining fits a 310 wide row at 3.1x text', (
      tester,
    ) async {
      final progress = ValueNotifier<NowPlayingProgress>(_progress(1));
      addTearDown(progress.dispose);
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(3.1)),
          child: _app(
            SizedBox(
              width: 342,
              child: NowPlayingSeekBar(
                vm: _vm(),
                progress: progress,
                readHandler: () => null,
                showRemaining: true,
              ),
            ),
          ),
        ),
      );
      expect(find.text('\u22122:59'), findsOneWidget);
      expect(tester.takeException(), isNull);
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

    testWidgets('the repeat dot shows for repeat all and one, not off', (
      tester,
    ) async {
      final dot = find.byKey(const ValueKey<String>('nowPlayingRepeatDot'));
      for (final (mode, shown) in <(AudioServiceRepeatMode, bool)>[
        (AudioServiceRepeatMode.none, false),
        (AudioServiceRepeatMode.all, true),
        (AudioServiceRepeatMode.one, true),
      ]) {
        await tester.pumpWidget(const SizedBox());
        await pumpTransport(tester, _vm(repeatMode: mode));
        expect(dot, shown ? findsOneWidget : findsNothing, reason: '$mode');
      }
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
      NowPlayingViewModel vm, {
      bool onSlotGrid = false,
      bool castCaption = false,
      double width = 400,
      Widget? trailing,
    }) async {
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
                width: width,
                child: NowPlayingActionRow(
                  vm: vm,
                  onSlotGrid: onSlotGrid,
                  castCaption: castCaption,
                  trailing: trailing,
                  showLyrics: false,
                  onQueue: () => calls.add('queue'),
                  onLike: () => calls.add('like'),
                  onLyrics: () => calls.add('lyrics'),
                  onSettings: (_) => calls.add('settings'),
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

    // N2b: on the 360 px slot grid, 4 buttons sit on slots 0/2/4/6 (Classic,
    // pinned) and 5 on 0/2/3/4/6 (Cast first). Slot centres: 24 72 120 180
    // 240 288 336.
    Future<List<double>> centres(
      WidgetTester tester,
      NowPlayingViewModel vm,
    ) async {
      await pumpRow(tester, vm, onSlotGrid: true, width: 360);
      final left = tester.getTopLeft(find.byType(NowPlayingActionRow)).dx;
      return <double>[
        for (final f in <Finder>[
          if (vm.showCastButton) find.byType(CastButton),
          find.byKey(const ValueKey('nowPlayingQueueAction')),
          find.byKey(const ValueKey('nowPlayingLikeAction')),
          find.byKey(const ValueKey('nowPlayingLyricsAction')),
          find.byKey(const ValueKey('nowPlayingSettingsAction')),
        ])
          tester.getCenter(f).dx - left,
      ];
    }

    testWidgets('slot grid, 4 buttons: centres on slots 0/2/4/6', (
      tester,
    ) async {
      final xs = await centres(tester, _vm());
      for (final (i, want) in [24.0, 120.0, 240.0, 336.0].indexed) {
        expect(xs[i], closeTo(want, 1));
      }
    }, skip: !sqliteAvailable);

    testWidgets('slot grid, 5 buttons: centres on slots 0/2/3/4/6', (
      tester,
    ) async {
      final xs = await centres(tester, _vm(showCastButton: true));
      for (final (i, want) in [24.0, 120.0, 180.0, 240.0, 336.0].indexed) {
        expect(xs[i], closeTo(want, 1));
      }
    }, skip: !sqliteAvailable);

    // G6 P3 (owner 2026-12-11): Cast, Queue, Like, Lyrics, Settings in every
    // form of the row; visual, focus and screen-reader order agree.
    const orderKeys = <String>[
      'nowPlayingQueueAction',
      'nowPlayingLikeAction',
      'nowPlayingLyricsAction',
      'nowPlayingSettingsAction',
    ];
    List<double> orderXs(WidgetTester tester) => <double>[
      tester.getCenter(find.byType(CastButton)).dx,
      for (final k in orderKeys)
        tester.getCenter(find.byKey(ValueKey<String>(k))).dx,
    ];

    for (final (name, grid, width, trailingBox)
        in <(String, bool, double, bool)>[
          ('plain row', false, 400.0, false),
          ('slot grid', true, 360.0, false),
          ('with trailing (side by side)', false, 600.0, true),
          ('with trailing (stacked)', false, 300.0, true),
        ]) {
      testWidgets('order $name: Cast < Queue < Like < Lyrics < Settings', (
        tester,
      ) async {
        await pumpRow(
          tester,
          _vm(showCastButton: true),
          onSlotGrid: grid,
          width: width,
          trailing: trailingBox
              ? const SizedBox(key: ValueKey('testTrailing'), height: 40)
              : null,
        );
        final xs = orderXs(tester);
        for (var i = 1; i < xs.length; i++) {
          expect(xs[i], greaterThan(xs[i - 1]), reason: '$name step $i');
        }
      }, skip: !sqliteAvailable);
    }

    testWidgets('focus traversal follows the visual order, Cast first', (
      tester,
    ) async {
      await pumpRow(tester, _vm(showCastButton: true));
      final seen = <String>[];
      for (var i = 0; i < 5; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        seen.add(
          FocusManager.instance.primaryFocus!.context!
                  .findAncestorWidgetOfExactType<IconButton>()
                  ?.tooltip ??
              '?',
        );
      }
      expect(seen, ['Cast to Device', 'Queue', 'Like', 'Lyrics', 'Settings']);
    }, skip: !sqliteAvailable);

    testWidgets('screen-reader order follows the visual order, Cast first', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpRow(tester, _vm(showCastButton: true));
      final labels = <String>[];
      void walk(SemanticsNode n) {
        final name = n.label.isNotEmpty ? n.label : n.tooltip;
        if (const {
          'Cast to Device',
          'Queue',
          'Like',
          'Lyrics',
          'Settings',
        }.contains(name)) {
          labels.add(name);
        }
        n.visitChildren((c) {
          walk(c);
          return true;
        });
      }

      walk(tester.getSemantics(find.byType(NowPlayingActionRow)));
      expect(labels, ['Cast to Device', 'Queue', 'Like', 'Lyrics', 'Settings']);
      handle.dispose();
    }, skip: !sqliteAvailable);

    // Casting UX condition 1: no cast, no empty slot; the row collapses and
    // spreads evenly, at a narrow and a wide width, on the plain row and the
    // slot grid (no empty slot 0 on the 7-slot grid: Queue is slot 0).
    for (final (width, grid) in <(double, bool)>[
      (320, false),
      (1280, false),
      (360, true),
      (1280, true),
    ]) {
      {
        testWidgets(
          'cast unavailable at $width (slotGrid=$grid): the row collapses, '
          'Queue first, no empty slot',
          (tester) async {
            tester.view.physicalSize = const Size(1300, 600);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            await pumpRow(tester, _vm(), onSlotGrid: grid, width: width);
            expect(find.byType(CastButton), findsNothing);
            final left = tester.getTopLeft(find.byType(NowPlayingActionRow)).dx;
            final xs = <double>[
              for (final k in orderKeys)
                tester.getCenter(find.byKey(ValueKey<String>(k))).dx - left,
            ];
            if (grid) {
              // 4 on slots 0/2/4/6: Queue sits on slot 0 (centre 24).
              expect(xs.first, closeTo(24, 1));
              expect(xs.last, closeTo(width - 24, 1));
              final gap = xs[1] - xs[0];
              for (var i = 1; i < xs.length; i++) {
                // 0/2/4/6 are equally spaced except for the 72 px slot 3.
                expect(xs[i] - xs[i - 1], closeTo(gap, gap * 0.25));
              }
            } else {
              // spaceEvenly: equal gaps between buttons and the row's ends.
              final gaps = <double>[
                xs.first - 24,
                for (var i = 1; i < xs.length; i++) xs[i] - xs[i - 1] - 48,
                width - 24 - xs.last,
              ];
              for (final g in gaps) {
                expect(g, closeTo(gaps.first, 1));
              }
            }
          },
          skip: !sqliteAvailable,
        );
      }
    }

    // UX-22 anchor: the cast button's long-press label (and the casting
    // caption) sit on screen, not clipped, with Cast on the first slot.
    for (final width in <double>[360, 1280]) {
      testWidgets('Cast on the first slot: its tooltip and caption stay on '
          'screen at ${width.toInt()}', (tester) async {
        tester.view.physicalSize = Size(width + 200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await pumpRow(
          tester,
          _vm(showCastButton: true, castDeviceName: 'Living Room'),
          onSlotGrid: true,
          castCaption: true,
          width: width,
        );
        final caption = find.text('Living Room');
        // The caption may overhang the row, never the screen, and no
        // ancestor inside the row clips it.
        expect(tester.getRect(caption).left, greaterThanOrEqualTo(0));
        expect(
          find.descendant(
            of: find.byType(NowPlayingActionRow),
            matching: find.byType(ClipRect),
          ),
          findsNothing,
        );
        // Ahem overflows any name, so "not ellipsized short" is the default
        // 72 px caption box rather than the slot's 48.
        expect(
          tester.getSize(caption).width,
          closeTo(72, 0.5),
          reason: 'caption box is the default 72 px',
        );
        await tester.longPress(find.byType(CastButton));
        await tester.pump(const Duration(milliseconds: 600));
        final tip = tester.getRect(
          find
              .descendant(
                of: find.byType(Overlay),
                matching: find.text('Cast to Device'),
              )
              .last,
        );
        expect(tip.left, greaterThanOrEqualTo(0));
      }, skip: !sqliteAvailable);
    }

    // N5a pin (green today): at the stage column of 440 the slot grid spreads
    // the 7 slots [48,48,48,72,48,48,48] with equal gaps (80 / 6).
    testWidgets('slot grid at 440 without trailing: centres are unchanged', (
      tester,
    ) async {
      await pumpRow(tester, _vm(), onSlotGrid: true, width: 440);
      final left = tester.getTopLeft(find.byType(NowPlayingActionRow)).dx;
      final xs = <double>[
        for (final k in const [
          'nowPlayingQueueAction',
          'nowPlayingLikeAction',
          'nowPlayingLyricsAction',
          'nowPlayingSettingsAction',
        ])
          tester.getCenter(find.byKey(ValueKey(k))).dx - left,
      ];
      for (final (i, want) in [24.0, 146.67, 293.33, 416.0].indexed) {
        expect(xs[i], closeTo(want, 1));
      }
    }, skip: !sqliteAvailable);

    // N5a: `trailing` (the stage's volume) joins the actions in one row when
    // a slider of >= 164 fits after 4 x 48 + 3 x 12 = 228 of actions and a 16
    // gap (>= 408), otherwise it takes its own full-width row below them.
    const trailingKey = ValueKey<String>('testTrailing');
    final trailingFinder = find.byKey(trailingKey);
    final queue = find.byKey(const ValueKey('nowPlayingQueueAction'));
    final like = find.byKey(const ValueKey('nowPlayingLikeAction'));

    Future<void> pumpTrailing(
      WidgetTester tester,
      double width, {
      bool onSlotGrid = false,
    }) => pumpRow(
      tester,
      _vm(),
      width: width,
      onSlotGrid: onSlotGrid,
      trailing: const SizedBox(key: trailingKey, height: 40),
    );

    testWidgets('trailing at 440: one row, actions at the start and the '
        'trailing slider to the end edge', (tester) async {
      await pumpTrailing(tester, 440);
      final row = tester.getRect(find.byType(NowPlayingActionRow));
      expect(tester.getRect(queue).left, closeTo(row.left, 1));
      expect(tester.getRect(trailingFinder).right, closeTo(row.right, 1));
      expect(tester.getRect(trailingFinder).width, greaterThanOrEqualTo(164));
      // Same row: vertical centres agree.
      expect(
        tester.getCenter(trailingFinder).dy,
        closeTo(tester.getCenter(queue).dy, 1),
      );
      expect(
        tester.getRect(trailingFinder).left,
        greaterThan(
          tester
              .getRect(find.byKey(const ValueKey('nowPlayingSettingsAction')))
              .right,
        ),
      );
    }, skip: !sqliteAvailable);

    testWidgets('trailing ignores onSlotGrid: actions are 48 + 12 apart', (
      tester,
    ) async {
      await pumpTrailing(tester, 440, onSlotGrid: true);
      expect(
        tester.getCenter(like).dx - tester.getCenter(queue).dx,
        closeTo(60, 1),
      );
    }, skip: !sqliteAvailable);

    testWidgets('trailing at 360: its own full-width row under the actions', (
      tester,
    ) async {
      await pumpTrailing(tester, 360);
      final row = tester.getRect(find.byType(NowPlayingActionRow));
      final t = tester.getRect(trailingFinder);
      expect(tester.getRect(queue).left, closeTo(row.left, 1));
      expect(t.left, closeTo(row.left, 1));
      expect(t.width, closeTo(360, 1));
      expect(t.top, greaterThanOrEqualTo(tester.getRect(queue).bottom));
    }, skip: !sqliteAvailable);

    testWidgets('trailing threshold: 408 fits one row, 407 stacks', (
      tester,
    ) async {
      await pumpTrailing(tester, 408);
      expect(tester.getRect(trailingFinder).width, closeTo(164, 1));
      expect(
        tester.getCenter(trailingFinder).dy,
        closeTo(tester.getCenter(queue).dy, 1),
      );
      await pumpTrailing(tester, 407);
      expect(
        tester.getRect(trailingFinder).top,
        greaterThanOrEqualTo(tester.getRect(queue).bottom),
      );
      expect(tester.getRect(trailingFinder).width, closeTo(407, 1));
    }, skip: !sqliteAvailable);

    testWidgets('castCaption shows the device name below the 48 px row', (
      tester,
    ) async {
      await pumpRow(
        tester,
        _vm(showCastButton: true, castDeviceName: 'Living Room'),
        onSlotGrid: true,
        castCaption: true,
        width: 360,
      );
      expect(find.text('Living Room'), findsOneWidget);
      expect(tester.getSize(find.byType(NowPlayingActionRow)).height, 48);
    }, skip: !sqliteAvailable);
  });

  group('NowPlayingInfoChip (no ProviderScope)', () {
    const quality = NowPlayingInfoPage(
      icon: Icons.graphic_eq,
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

    final dots = find.byKey(const ValueKey<String>('nowPlayingInfoPageDots'));

    int dotCount(WidgetTester tester) =>
        (tester.widget(dots) as Row).children.length;

    testWidgets('the page dots sit inline after the value, on its row', (
      tester,
    ) async {
      await tester.pumpWidget(chip([quality, queue, rating]));
      final text = find.text('FLAC');
      expect(tester.getCenter(dots).dy, closeTo(tester.getCenter(text).dy, 1));
      expect(
        tester.getTopLeft(dots).dx,
        greaterThanOrEqualTo(tester.getTopRight(text).dx),
      );
      expect(dotCount(tester), 3);
    });

    testWidgets('the page dots mirror under RTL', (tester) async {
      await tester.pumpWidget(
        _app(
          Directionality(
            textDirection: TextDirection.rtl,
            child: SizedBox(
              width: 300,
              child: NowPlayingInfoChip(
                vm: _vm(),
                pages: [quality, queue, rating],
                openFor: (_) => null,
              ),
            ),
          ),
        ),
      );
      expect(
        tester.getTopRight(dots).dx,
        lessThanOrEqualTo(tester.getTopLeft(find.text('FLAC')).dx),
      );
    });

    group('the value cap follows the width left', () {
      const longCast = NowPlayingInfoPage(
        icon: Icons.cast_connected,
        semanticLabel: 'Playing on the long one',
        value: 'Playing on The Whole House Living Room Speaker Group',
        isCastPage: true,
      );
      const release = NowPlayingInfoPage(
        icon: Icons.calendar_today_outlined,
        semanticLabel: 'Release date',
        value: '12 Dec 2026',
      );
      const speed = NowPlayingInfoPage(
        icon: Icons.speed_outlined,
        semanticLabel: 'Speed',
        value: '1.25x',
      );
      const replayGain = NowPlayingInfoPage(
        icon: Icons.volume_down_outlined,
        semanticLabel: 'ReplayGain',
        value: 'Track -6.2 dB',
        isReplayGainPage: true,
      );
      final sevenPages = <NowPlayingInfoPage>[
        longCast,
        quality,
        replayGain,
        queue,
        release,
        speed,
        rating,
      ];

      Widget at(double width, double scale) => _app(
        MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: SizedBox(
            width: width,
            child: NowPlayingInfoChip(
              vm: _vm(castDeviceName: 'TV'),
              pages: sevenPages,
              openFor: (_) => null,
            ),
          ),
        ),
      );

      for (final scale in const <double>[1, 2]) {
        testWidgets('seven pages at 272 wide, text x$scale: no overflow', (
          tester,
        ) async {
          await tester.pumpWidget(at(272, scale));
          expect(tester.takeException(), isNull);
          expect(
            tester.getSize(find.byType(NowPlayingInfoChip)).width,
            lessThanOrEqualTo(272),
          );
        });
      }

      testWidgets('a wide host gives the value more than 160 px, up to 210', (
        tester,
      ) async {
        await tester.pumpWidget(at(600, 1));
        expect(tester.takeException(), isNull);
        final width = tester
            .getSize(
              find.text(
                'Playing on The Whole House Living Room '
                'Speaker Group',
              ),
            )
            .width;
        expect(width, greaterThan(160));
        expect(width, lessThanOrEqualTo(210));
      });
    });

    testWidgets('a lone page shows no dots', (tester) async {
      await tester.pumpWidget(chip([quality]));
      expect(dots, findsNothing);
    });

    testWidgets('the dots count the cast page while casting, then drop it', (
      tester,
    ) async {
      await tester.pumpWidget(chip([quality, queue]));
      expect(dotCount(tester), 2);
      await tester.pumpWidget(
        chip([cast, quality, queue], castDeviceName: 'TV'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Playing on TV'), findsOneWidget);
      expect(dotCount(tester), 3);
      await tester.pumpWidget(chip([quality, queue]));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(dotCount(tester), 2);
      expect(find.text('FLAC'), findsOneWidget);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('the cast page with six dots fits 272 wide at x$scale', (
        tester,
      ) async {
        const longCast = NowPlayingInfoPage(
          icon: Icons.cast_connected,
          semanticLabel: 'Playing on Living Room Speaker Group',
          value: 'Playing on Living Room Speaker Group',
          isCastPage: true,
        );
        await tester.pumpWidget(
          _app(
            MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: SizedBox(
                width: 272,
                child: NowPlayingInfoChip(
                  vm: _vm(castDeviceName: 'TV'),
                  pages: [longCast, quality, queue, quality, queue, rating],
                  openFor: (_) => null,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(dotCount(tester), 6);
        final chipBox = tester.getRect(find.byType(NowPlayingInfoChip));
        expect(tester.getRect(dots).right, lessThanOrEqualTo(chipBox.right));
        expect(tester.getRect(dots).left, greaterThanOrEqualTo(chipBox.left));
      });
    }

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

  group('NowPlayingTitleBlock (no ProviderScope)', () {
    testWidgets('title, artist and album taps fire their callbacks', (
      tester,
    ) async {
      final taps = <String>[];
      await tester.pumpWidget(
        _app(
          NowPlayingTitleBlock(
            title: 'Midnight Drive',
            artist: 'The Night Owls',
            album: 'City Lights',
            onTitleTap: () => taps.add('title'),
            onArtistTap: () => taps.add('artist'),
            onAlbumTap: () => taps.add('album'),
          ),
        ),
      );
      await tester.tap(find.text('Midnight Drive'));
      await tester.tap(find.text('The Night Owls'));
      await tester.tap(find.text('City Lights'));
      expect(taps, <String>['title', 'artist', 'album']);
      expect(find.byType(RemoteSourceIndicator), findsNothing);
    });

    testWidgets('artistLinks render comma separated and tap on their own', (
      tester,
    ) async {
      final taps = <String>[];
      await tester.pumpWidget(
        _app(
          NowPlayingTitleBlock(
            title: 'T',
            artist: 'A; B',
            album: 'LIVE',
            onArtistTap: () => taps.add('whole'),
            artistLinks: <NowPlayingArtistLink>[
              (name: 'A', onTap: () => taps.add('A')),
              (name: 'B', onTap: () => taps.add('B')),
            ],
          ),
        ),
      );
      expect(find.text(', '), findsOneWidget);
      expect(find.text('A; B'), findsNothing);
      await tester.tap(find.text('B'));
      await tester.tap(find.text('A'));
      expect(taps, <String>['B', 'A']);
    });

    testWidgets('phone foldAlbum gives one Artist · Album row', (tester) async {
      final taps = <String>[];
      final phone = NowPlayingPhoneLayout.compute(
        width: 390,
        height: 560,
        textScaler: TextScaler.noScaling,
      );
      expect(phone.foldAlbum, isTrue);
      await tester.pumpWidget(
        _app(
          NowPlayingTitleBlock(
            title: 'T',
            artist: 'Artist',
            album: 'Album',
            phone: phone,
            onArtistTap: () => taps.add('artist'),
            onAlbumTap: () => taps.add('album'),
          ),
        ),
      );
      expect(find.text(' · '), findsOneWidget);
      // Title only: the artist and album are plain texts, not marquees.
      expect(find.byType(MarqueeText), findsOneWidget);
      await tester.tap(find.text('Album'));
      await tester.tap(find.text('Artist'));
      expect(taps, <String>['album', 'artist']);
    });

    group('script-aligned lines (Title Align: Aligned)', () {
      // The glyph extent of [text] in global coordinates: the Text box can be
      // wider than its glyphs.
      (double, double) glyphs(WidgetTester tester, String text) {
        final paragraph = tester.renderObject<RenderParagraph>(
          find.text(text).first,
        );
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: text.length),
        );
        final left = boxes.map((b) => b.left).reduce((a, b) => a < b ? a : b);
        final right = boxes.map((b) => b.right).reduce((a, b) => a > b ? a : b);
        return (
          paragraph.localToGlobal(Offset(left, 0)).dx,
          paragraph.localToGlobal(Offset(right, 0)).dx,
        );
      }

      Future<(double, double)> pumpBlock(
        WidgetTester tester, {
        required String title,
        required String artist,
        required String album,
        bool script = true,
        bool aligned = true,
        double height = 844,
        TextDirection appDirection = TextDirection.ltr,
      }) async {
        await tester.pumpWidget(
          _app(
            Directionality(
              textDirection: appDirection,
              child: SizedBox(
                width: 300,
                child: NowPlayingTitleBlock(
                  title: title,
                  artist: artist,
                  album: album,
                  phone: NowPlayingPhoneLayout.compute(
                    width: 390,
                    height: height,
                    textScaler: TextScaler.noScaling,
                  ),
                  startAligned: aligned,
                  scriptAligned: script,
                ),
              ),
            ),
          ),
        );
        final box = tester.getRect(find.byType(SizedBox).first);
        return (box.left, box.right);
      }

      testWidgets('an LTR title is left and an RTL artist line is right', (
        tester,
      ) async {
        final (left, right) = await pumpBlock(
          tester,
          title: 'Midnight Drive',
          artist: 'فيروز',
          album: 'City Lights',
        );
        expect(glyphs(tester, 'Midnight Drive').$1, closeTo(left, 1));
        expect(glyphs(tester, 'فيروز').$2, closeTo(right, 1));
        // The album line is its own line: LTR, so left.
        expect(glyphs(tester, 'City Lights').$1, closeTo(left, 1));
      });

      testWidgets('an RTL title is right and an LTR artist line is left', (
        tester,
      ) async {
        final (left, right) = await pumpBlock(
          tester,
          title: 'ليلة',
          artist: 'The Night Owls',
          album: 'City Lights',
        );
        expect(glyphs(tester, 'ليلة').$2, closeTo(right, 1));
        expect(glyphs(tester, 'The Night Owls').$1, closeTo(left, 1));
      });

      testWidgets('an RTL app locale with an LTR title still aligns left', (
        tester,
      ) async {
        final (left, _) = await pumpBlock(
          tester,
          title: 'Midnight Drive',
          artist: 'The Night Owls',
          album: 'City Lights',
          appDirection: TextDirection.rtl,
        );
        expect(glyphs(tester, 'Midnight Drive').$1, closeTo(left, 1));
        expect(glyphs(tester, 'The Night Owls').$1, closeTo(left, 1));
      });

      testWidgets('the folded Artist · Album line follows its first strong '
          'character', (tester) async {
        var (left, right) = await pumpBlock(
          tester,
          title: 'Midnight Drive',
          artist: 'The Night Owls',
          album: 'ألبوم',
          height: 560,
        );
        expect(glyphs(tester, 'The Night Owls').$1, closeTo(left, 1));
        (left, right) = await pumpBlock(
          tester,
          title: 'Midnight Drive',
          artist: 'فيروز',
          album: 'City Lights',
          height: 560,
        );
        expect(glyphs(tester, 'فيروز').$2, closeTo(right, 1));
        expect(
          glyphs(tester, 'City Lights').$2,
          lessThan(glyphs(tester, 'فيروز').$1),
        );
      });

      testWidgets('Centered stays centred whatever the script', (tester) async {
        final (left, right) = await pumpBlock(
          tester,
          title: 'Midnight Drive',
          artist: 'فيروز',
          album: 'City Lights',
          script: false,
          aligned: false,
        );
        final centre = (left + right) / 2;
        for (final text in <String>['Midnight Drive', 'فيروز']) {
          final (a, b) = glyphs(tester, text);
          expect((a + b) / 2, closeTo(centre, 1), reason: text);
        }
      });
    });

    testWidgets('phone titles are plain text; others keep the accent', (
      tester,
    ) async {
      Color? titleColor(WidgetTester tester) => tester
          .widget<MarqueeText>(find.byType(MarqueeText).first)
          .style
          .color;
      final phone = NowPlayingPhoneLayout.compute(
        width: 390,
        height: 844,
        textScaler: TextScaler.noScaling,
      );
      for (final (label, block) in <(String, NowPlayingTitleBlock)>[
        (
          'phone',
          NowPlayingTitleBlock(
            title: 'T',
            artist: 'A',
            album: 'B',
            phone: phone,
            onTitleTap: () {},
          ),
        ),
        (
          'just the music',
          NowPlayingTitleBlock(
            title: 'T',
            artist: 'A',
            album: 'B',
            plainTitle: true,
            onTitleTap: () {},
          ),
        ),
      ]) {
        await tester.pumpWidget(
          _app(
            NowPlayingArtworkLayerScope(
              active: true,
              accent: const Color(0xFFFF0000),
              child: block,
            ),
          ),
        );
        expect(
          titleColor(tester),
          isNot(const Color(0xFFFF0000)),
          reason: label,
        );
      }
      await tester.pumpWidget(
        _app(
          NowPlayingArtworkLayerScope(
            active: true,
            accent: const Color(0xFFFF0000),
            child: NowPlayingTitleBlock(
              title: 'T',
              artist: 'A',
              album: 'B',
              onTitleTap: () {},
            ),
          ),
        ),
      );
      expect(titleColor(tester), const Color(0xFFFF0000));
    });

    testWidgets('isExternalSource shows the inline indicator', (tester) async {
      await tester.pumpWidget(
        _app(
          const NowPlayingTitleBlock(
            title: 'T',
            artist: 'A',
            album: 'B',
            isExternalSource: true,
          ),
        ),
      );
      expect(find.byType(RemoteSourceIndicator), findsOneWidget);
    });
  });

  group('NowPlayingCover', () {
    Future<void> pumpCover(
      WidgetTester tester, {
      String? coverArtId,
      String? artUrl,
      bool isRadio = false,
      bool ignoreArtShape = false,
      double maxSize = 300,
      Widget Function(Widget cover)? wrap,
    }) async {
      final container = createNowPlayingContainer(
        overrides: [
          coverArtImageSourceProvider.overrideWith((ref, key) async => null),
          coverArtCacheManagerProvider.overrideWithValue(
            FailingCoverCacheManager(),
          ),
        ],
      );
      final cover = NowPlayingCover(
        coverArtId: coverArtId,
        artUrl: artUrl,
        isRadio: isRadio,
        isExternal: false,
        semanticLabel: 'Midnight Drive',
        maxSize: maxSize,
        ignoreArtShape: ignoreArtShape,
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: _app(wrap == null ? cover : wrap(cover)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    // N2b: Cover First ignores the artwork shape and the radio size clamp.
    testWidgets('ignoreArtShape: a song cover is square-cornered', (
      tester,
    ) async {
      await pumpCover(tester, coverArtId: 'al-1', ignoreArtShape: true);
      final image = tester.widget<CoverArtImage>(find.byType(CoverArtImage));
      expect(image.shape, isNull);
    }, skip: !sqliteAvailable);

    testWidgets('ignoreArtShape: radio art skips the 180-680 clamp', (
      tester,
    ) async {
      await pumpCover(
        tester,
        isRadio: true,
        ignoreArtShape: true,
        maxSize: 900,
        wrap: (c) => OverflowBox(maxWidth: 2000, maxHeight: 2000, child: c),
      );
      final box = tester.getSize(
        find
            .ancestor(
              of: find.byIcon(Icons.radio),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(box.width, 900);
    }, skip: !sqliteAvailable);

    Finder radioArt() => find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_RadioCoverArt',
    );

    testWidgets('a cover id renders the Now Playing cover art', (tester) async {
      await pumpCover(
        tester,
        coverArtId: 'cover-1',
        artUrl: 'https://x.test/a',
      );
      final image = tester.widget<CoverArtImage>(find.byType(CoverArtImage));
      expect(image.coverArtId, 'cover-1');
      expect(image.shape, ArtworkShapeRole.nowPlaying);
      expect(radioArt(), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('media art without an id takes the external art path', (
      tester,
    ) async {
      await pumpCover(tester, artUrl: 'https://x.test/a');
      expect(radioArt(), findsOneWidget);
      expect(find.byType(CoverArtImage), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('neither id nor url renders the placeholder cover', (
      tester,
    ) async {
      await pumpCover(tester);
      final image = tester.widget<CoverArtImage>(find.byType(CoverArtImage));
      expect(image.coverArtId, isNull);
      expect(radioArt(), findsNothing);
    }, skip: !sqliteAvailable);

    testWidgets('radio renders the radio art, ignoring any id', (tester) async {
      await pumpCover(tester, coverArtId: 'cover-1', isRadio: true);
      expect(radioArt(), findsOneWidget);
      expect(find.byType(CoverArtImage), findsNothing);
      expect(find.byIcon(Icons.radio), findsOneWidget);
    }, skip: !sqliteAvailable);

    testWidgets('an unbounded axis gets an exact maxSize square', (
      tester,
    ) async {
      await pumpCover(
        tester,
        coverArtId: 'cover-1',
        wrap: (cover) => UnconstrainedBox(child: cover),
      );
      expect(
        tester.getSize(find.byType(NowPlayingCover)),
        const Size(300, 300),
      );
    }, skip: !sqliteAvailable);
  });

  group('nowPlayingTrackText', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    const station = RadioStationMetadata(
      stationId: 'r',
      stationName: 'Night Drive FM',
      streamUrl: 'https://example.com/radio',
      nowPlayingTitle: 'Live Title',
      nowPlayingArtist: 'Live Artist',
    );
    const stationOnly = RadioStationMetadata(
      stationId: 'r',
      stationName: 'Night Drive FM',
      streamUrl: 'https://example.com/radio',
    );
    const song = SongsTableData(
      id: 'song-1',
      title: 'Row Title',
      artistName: 'Row Artist',
      albumName: 'Row Album',
      suffix: 'flac',
      bitRate: 900,
      duration: 210,
      isProvisional: false,
      isExternal: false,
    );
    const item = MediaItem(
      id: 'song-1',
      title: 'Item Title',
      artist: 'Item Artist',
      album: 'Item Album',
    );

    test('radio prefers live metadata, then the station; album is LIVE', () {
      expect(nowPlayingTrackText(isRadio: true, radio: station, l10n: l10n), (
        title: 'Live Title',
        artist: 'Live Artist',
        album: l10n.radioLive,
      ));
      expect(
        nowPlayingTrackText(isRadio: true, radio: stationOnly, l10n: l10n),
        (
          title: 'Night Drive FM',
          artist: 'Night Drive FM',
          album: l10n.radioLive,
        ),
      );
      expect(nowPlayingTrackText(isRadio: true, l10n: l10n), (
        title: l10n.radioTitle,
        artist: '',
        album: l10n.radioLive,
      ));
    });

    test('a song row beats the media item, which beats the unknowns', () {
      expect(
        nowPlayingTrackText(
          isRadio: false,
          song: song,
          mediaItem: item,
          l10n: l10n,
        ),
        (title: 'Row Title', artist: 'Row Artist', album: 'Row Album'),
      );
      expect(nowPlayingTrackText(isRadio: false, mediaItem: item, l10n: l10n), (
        title: 'Item Title',
        artist: 'Item Artist',
        album: 'Item Album',
      ));
      expect(nowPlayingTrackText(isRadio: false, l10n: l10n), (
        title: l10n.nowPlayingUnknownTrack,
        artist: l10n.nowPlayingUnknownArtist,
        album: l10n.nowPlayingUnknownAlbum,
      ));
    });
  });

  group('nowPlayingArtUrl', () {
    final item = MediaItem(
      id: 'song-1',
      title: 'T',
      artUri: Uri.parse('https://x.test/media.jpg'),
    );
    const snapshot = PlaybackSnapshot(
      queueSongIds: <String>['song-1'],
      currentSongId: 'song-1',
      currentIndex: 0,
      playing: true,
      processingState: AudioProcessingState.ready,
      position: Duration.zero,
      duration: Duration(minutes: 3),
      bufferedPosition: Duration.zero,
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
    );

    test('a song uses the media item art', () {
      expect(
        nowPlayingArtUrl(playback: snapshot, mediaItem: item),
        'https://x.test/media.jpg',
      );
    });

    test('radio uses the station art, never the media item art', () {
      final radio = snapshot.copyWith(
        radioStation: const RadioStationMetadata(
          stationId: 'r',
          stationName: 'FM',
          streamUrl: 'https://example.com/radio',
          nowPlayingArtUrl: 'https://x.test/station.png',
        ),
      );
      expect(
        nowPlayingArtUrl(playback: radio, mediaItem: item),
        'https://x.test/station.png',
      );
    });

    test('no media item and no station art is null', () {
      expect(nowPlayingArtUrl(playback: snapshot), isNull);
    });
  });

  // N2d D1: the quiet parts of Just the Music (`NowPlayingTransport.quiet`,
  // `NowPlayingActionRow.quiet`, `NowPlayingLikeButton`,
  // `NowPlayingTitleBlock.onTitleLongPress`).
  group('N2d quiet parts', () {
    Finder byKey(String k) => find.byKey(ValueKey<String>(k));

    Future<List<String>> pumpTransport(
      WidgetTester tester,
      NowPlayingViewModel vm, {
      double width = 390,
      double scale = 1,
      bool spanColumn = false,
    }) async {
      final calls = <String>[];
      final container = createNowPlayingContainer();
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
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  child: NowPlayingTransport(
                    quiet: true,
                    spanColumn: spanColumn,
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
          ),
        ),
      );
      return calls;
    }

    final playButton = find.descendant(
      of: find.byType(NowPlayingTransport),
      matching: find.byType(FilledButton),
    );

    for (final (width, scale, span) in <(double, double, bool)>[
      (390, 1, false),
      (320, 1, false),
      (320, 2, false),
      (440, 1, true),
    ]) {
      testWidgets(
        '(a) quiet song transport at $width x$scale span=$span: Previous, '
        'Play, Next only; Play is big',
        (tester) async {
          await pumpTransport(
            tester,
            _vm(),
            width: width,
            scale: scale,
            spanColumn: span,
          );
          expect(tester.takeException(), isNull);
          expect(find.byTooltip('Previous'), findsOneWidget);
          expect(find.byTooltip('Play'), findsOneWidget);
          expect(find.byTooltip('Next'), findsOneWidget);
          for (final k in const [
            'nowPlayingEqualizerButton',
            'nowPlayingMixButton',
            'nowPlayingSpeedButton',
          ]) {
            expect(byKey(k), findsNothing, reason: k);
          }
          expect(find.byTooltip('Repeat Off'), findsNothing);
          final play = tester.getSize(playButton);
          final want = span ? 96.0 : 88.0;
          expect(play.width, greaterThanOrEqualTo(want));
          expect(play.height, play.width);
        },
        skip: !sqliteAvailable,
      );
    }

    testWidgets(
      '(b) quiet radio transport: Play and Stop only, Stop stops the radio',
      (tester) async {
        final calls = await pumpTransport(tester, _vm(isRadio: true));
        expect(find.byTooltip('Play'), findsOneWidget);
        expect(find.byTooltip('Stop Radio'), findsOneWidget);
        expect(byKey('nowPlayingEqualizerButton'), findsNothing);
        expect(find.byTooltip('Previous'), findsNothing);
        expect(find.byTooltip('Next'), findsNothing);
        expect(tester.getSize(playButton).width, greaterThanOrEqualTo(88));
        await tester.tap(find.byTooltip('Stop Radio'));
        expect(calls, ['stopRadio']);
      },
      skip: !sqliteAvailable,
    );

    Future<void> pumpRow(
      WidgetTester tester,
      NowPlayingViewModel vm, {
      required bool quiet,
      double width = 390,
    }) async {
      final container = createNowPlayingContainer(
        overrides: [castingEnabledProvider.overrideWith((ref) => true)],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: _app(
            SizedBox(
              width: width,
              child: NowPlayingActionRow(
                quiet: quiet,
                includeCast: true,
                castCaption: true,
                vm: vm,
                onQueue: () {},
                onLike: () {},
                onLyrics: () {},
                onSettings: (_) {},
              ),
            ),
          ),
        ),
      );
    }

    for (final width in <double>[390, 320]) {
      for (final cast in <bool>[false, true]) {
        testWidgets(
          '(c) quiet row at $width, cast=$cast: no Like, Cast < Queue < Lyrics < '
          'Settings, centred',
          (tester) async {
            await pumpRow(
              tester,
              _vm(showCastButton: cast),
              quiet: true,
              width: width,
            );
            expect(tester.takeException(), isNull);
            expect(byKey('nowPlayingLikeAction'), findsNothing);
            final xs = <double>[
              if (cast) tester.getCenter(find.byType(CastButton)).dx,
              for (final k in const [
                'nowPlayingQueueAction',
                'nowPlayingLyricsAction',
              ])
                tester.getCenter(byKey(k)).dx,
              tester.getCenter(byKey('nowPlayingSettingsAction')).dx,
            ];
            for (var i = 1; i < xs.length; i++) {
              expect(xs[i], greaterThan(xs[i - 1]));
            }
            final row = tester.getRect(find.byType(NowPlayingActionRow));
            final first = tester.getRect(
              cast ? find.byType(CastButton) : byKey('nowPlayingQueueAction'),
            );
            final last = tester.getRect(byKey('nowPlayingSettingsAction'));
            expect(
              first.left - row.left,
              closeTo(row.right - last.right, 1),
              reason: 'centred, not left-bunched',
            );
          },
          skip: !sqliteAvailable,
        );
      }
    }

    testWidgets(
      '(c) quiet row while casting: the device name sits under the cast '
      'glyph (caption by identity, not slot 4)',
      (tester) async {
        await pumpRow(
          tester,
          _vm(showCastButton: true, castDeviceName: 'Living Room'),
          quiet: true,
        );
        final caption = find.text('Living Room');
        expect(caption, findsOneWidget);
        final cast = find.byType(CastButton);
        expect(
          tester.getCenter(caption).dx,
          closeTo(tester.getCenter(cast).dx, 1),
        );
        expect(
          tester.getCenter(caption).dy,
          greaterThan(tester.getRect(cast).bottom - 8),
        );
      },
      skip: !sqliteAvailable,
    );

    testWidgets(
      '(d) Classic row (not quiet) still captions the cast button, which '
      'is first',
      (tester) async {
        await pumpRow(
          tester,
          _vm(showCastButton: true, castDeviceName: 'Living Room'),
          quiet: false,
        );
        expect(byKey('nowPlayingLikeAction'), findsOneWidget);
        final caption = find.text('Living Room');
        expect(caption, findsOneWidget);
        expect(
          tester.getCenter(caption).dx,
          closeTo(tester.getCenter(find.byType(CastButton)).dx, 1),
        );
      },
      skip: !sqliteAvailable,
    );

    group('(e) title long press', () {
      Future<List<String>> pumpTitle(
        WidgetTester tester, {
        required bool withHold,
      }) async {
        final calls = <String>[];
        await tester.pumpWidget(
          _app(
            NowPlayingTitleBlock(
              title: 'Midnight Drive',
              artist: 'The Night Owls',
              album: 'City Lights',
              onTitleTap: () => calls.add('tap'),
              onTitleLongPress: withHold
                  ? () async {
                      calls.add('hold');
                    }
                  : null,
            ),
          ),
        );
        return calls;
      }

      final holdNode = find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.hint == 'Hold for track info',
      );

      testWidgets(
        'a long press calls the spy once, a tap still calls onTitleTap',
        (tester) async {
          final calls = await pumpTitle(tester, withHold: true);
          await tester.longPress(find.text('Midnight Drive'));
          expect(calls, ['hold']);
          await tester.tap(find.text('Midnight Drive'));
          expect(calls, ['hold', 'tap']);
        },
      );

      testWidgets(
        'semantics carry the hint and a Track Info action that calls the spy',
        (tester) async {
          final handle = tester.ensureSemantics();
          final calls = await pumpTitle(tester, withHold: true);
          expect(holdNode, findsOneWidget);
          final node = tester.getSemantics(holdNode);
          final ids = node.getSemanticsData().customSemanticsActionIds!;
          expect(
            ids.map((id) => CustomSemanticsAction.getAction(id)!.label),
            contains('Track Info'),
          );
          tester.semantics.performAction(
            find.semantics.byPredicate((n) => n.id == node.id),
            SemanticsAction.customAction,
            args: ids.first,
          );
          expect(calls, ['hold']);
          handle.dispose();
        },
      );

      testWidgets(
        'with a null callback there is no hint and a long press is inert',
        (tester) async {
          final handle = tester.ensureSemantics();
          final calls = await pumpTitle(tester, withHold: false);
          expect(holdNode, findsNothing);
          await tester.longPress(find.text('Midnight Drive'));
          // No hold handler: the tap recognizer still fires on release.
          expect(calls, ['tap']);
          handle.dispose();
        },
      );
    });

    group('(f) NowPlayingLikeButton bounce', () {
      Future<void> pumpLike(
        WidgetTester tester, {
        required bool liked,
        required bool reduceMotion,
      }) => tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reduceMotion),
            child: child!,
          ),
          home: Scaffold(
            body: Center(
              child: NowPlayingLikeButton(
                vm: _vm(isLiked: liked),
                onLike: () {},
              ),
            ),
          ),
        ),
      );

      final scale = byKey('nowPlayingLikeFeedbackScale');

      testWidgets('reduce motion: toggling isLiked never scales the heart', (
        tester,
      ) async {
        await pumpLike(tester, liked: false, reduceMotion: true);
        await pumpLike(tester, liked: true, reduceMotion: true);
        await tester.pump(const Duration(milliseconds: 60));
        expect(scale, findsNothing);
        expect(
          find.byKey(const ValueKey('nowPlayingLikeAction')),
          findsOneWidget,
        );
      });

      testWidgets(
        'with motion: toggling isLiked animates the scale away from 1',
        (tester) async {
          await pumpLike(tester, liked: false, reduceMotion: false);
          await pumpLike(tester, liked: true, reduceMotion: false);
          await tester.pump(const Duration(milliseconds: 60));
          expect(tester.widget<ScaleTransition>(scale).scale.value, isNot(1.0));
          await tester.pumpAndSettle();
        },
      );
    });
  });

  // N3 E8: Play press scale 0.96 on the three Play sites.
  group('N3 Play press scale', () {
    for (final site in <String>['regular', 'quiet', 'radio']) {
      for (final reduced in <bool>[false, true]) {
        testWidgets('$site reduced=$reduced', (tester) async {
          if (reduced) {
            tester.platformDispatcher.accessibilityFeaturesTestValue =
                const FakeAccessibilityFeatures(disableAnimations: true);
            addTearDown(
              tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
            );
          }
          final calls = <String>[];
          final container = createNowPlayingContainer();
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: _app(
                SizedBox(
                  width: 400,
                  child: NowPlayingTransport(
                    vm: _vm(isRadio: site == 'radio'),
                    quiet: site == 'quiet',
                    onPlayPause: () => calls.add('playPause'),
                    onPrevious: () {},
                    onNext: () {},
                    onRepeat: () {},
                    onStopRadio: () {},
                  ),
                ),
              ),
            ),
          );
          const ms120 = Duration(milliseconds: 120);
          final scale = find.byKey(const ValueKey('nowPlayingPlayPressScale'));
          final button = find.byType(FilledButton).first;
          expect(scale, findsOneWidget, reason: 'press wrapper at $site');
          double value() => tester.widget<AnimatedScale>(scale).scale;
          final down = await tester.startGesture(tester.getCenter(button));
          await tester.pump(ms120);
          expect(value(), reduced ? 1.0 : 0.96);
          await down.up();
          await tester.pump(ms120);
          expect(value(), 1.0);
          expect(calls, ['playPause']);
          final drag = await tester.startGesture(tester.getCenter(button));
          await tester.pump(ms120);
          await drag.cancel();
          await tester.pump(ms120);
          expect(value(), 1.0);
        });
      }
    }
  });
  group('N5c strip parts', () {
    Finder byKey(String k) => find.byKey(ValueKey<String>(k));

    // The strip's smallest seek room: both labels + 16 + the 120 slider (the
    // test font's labels are wider than a real font's).
    Future<void> pumpSeek(WidgetTester tester, {required bool inline}) async {
      final progress = ValueNotifier<NowPlayingProgress>(_progress(10));
      addTearDown(progress.dispose);
      await tester.pumpWidget(
        _app(
          SizedBox(
            width: 232,
            child: NowPlayingSeekBar(
              vm: _vm(),
              progress: progress,
              readHandler: () => null,
              inlineTimes: inline,
            ),
          ),
        ),
      );
    }

    testWidgets('inlineTimes puts the times at both ends of the slider', (
      tester,
    ) async {
      await pumpSeek(tester, inline: true);
      expect(byKey('desktopProgressInline'), findsOneWidget);
      final elapsed = tester.getRect(byKey('desktopPlayerElapsed'));
      final total = tester.getRect(byKey('desktopPlayerTotal'));
      final slider = tester.getRect(_sliderKey);
      expect(elapsed.right, lessThanOrEqualTo(slider.left));
      expect(total.left, greaterThanOrEqualTo(slider.right));
      expect(slider.width, greaterThanOrEqualTo(120));
      expect(elapsed.center.dy, closeTo(slider.center.dy, 1));
      expect(total.center.dy, closeTo(slider.center.dy, 1));
      expect(find.text('0:10'), findsOneWidget);
      expect(find.text('3:00'), findsOneWidget);
    });

    testWidgets('without inlineTimes the times row stays under the slider', (
      tester,
    ) async {
      await pumpSeek(tester, inline: false);
      expect(byKey('desktopProgressInline'), findsNothing);
      expect(
        tester.getTopLeft(find.text('0:10')).dy,
        greaterThan(tester.getRect(_sliderKey).bottom - 1),
      );
    });

    for (final compact in <bool>[true, false]) {
      testWidgets('quiet transport compact=$compact', (tester) async {
        final container = createNowPlayingContainer();
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: _app(
              SizedBox(
                width: 400,
                child: NowPlayingTransport(
                  vm: _vm(),
                  quiet: true,
                  compact: compact,
                  onPlayPause: () {},
                  onPrevious: () {},
                  onNext: () {},
                  onRepeat: () {},
                  onStopRadio: () {},
                ),
              ),
            ),
          ),
        );
        final buttons = find.descendant(
          of: find.byType(NowPlayingTransport),
          matching: find.byType(IconButton),
        );
        expect(find.byType(FilledButton), findsOneWidget);
        final play = tester.getSize(find.byType(FilledButton));
        if (compact) {
          // Previous, Play, Next only; Play stays within a 48 target.
          expect(buttons, findsNWidgets(2));
          expect(play, const Size.square(48));
          expect(tester.getSize(buttons.first).width, greaterThanOrEqualTo(44));
        } else {
          expect(play, const Size.square(88));
        }
      }, skip: !sqliteAvailable);
    }
  });
}
