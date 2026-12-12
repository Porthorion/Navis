import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/features/casting/data/fake_cast_controller.dart';
import 'package:navis/src/features/casting/domain/cast_models.dart';
import 'package:navis/src/features/casting/presentation/cast_button.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover.dart';
import 'package:navis/src/features/player/presentation/now_playing_phone_layout.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/now_playing_transport_controls.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/desktop_layout.dart';

import '../../../../helpers/adaptive_test_harness.dart';
import '../../../../helpers/fake_eq_controller.dart';
import '../../../../helpers/now_playing_harness.dart';

// NP-o1 phase A: on the phone the action row is five equal slots over the full
// width (Queue, Like, Lyrics, Cast, Settings) on the same grid as the
// transport's outer buttons, its bottom sits on the safe area (above the peek
// for Cover with What's Next), Just the Music has no Like beside the title.

const _playback = PlaybackSnapshot(
  queueSongIds: <String>['song-1', 'song-2', 'song-3', 'song-4', 'song-5'],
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

const _item = MediaItem(
  id: 'song-1',
  title: 'Midnight Drive',
  artist: 'The Night Owls',
  album: 'City Lights',
);

const _radio = RadioStationMetadata(
  stationId: 'radio-1',
  stationName: 'Night Drive FM',
  streamUrl: 'https://example.com/radio',
);

class _QueueSpy extends QueueController {
  @override
  List<String> build() => _playback.queueSongIds;
}

const _layouts = <String>['classic', 'coverFirst', 'upNext', 'justTheMusic'];
const _sizes = <Size>[Size(320, 640), Size(390, 844), Size(412, 915)];
const _insets = <double>[34, 48];

Finder _key(String key) => find.byKey(ValueKey<String>(key));
Finder _button(String key) => _key(key);
final _castButton = find.descendant(
  of: find.byType(CastButton),
  matching: find.byType(IconButton),
);
final _play = find.descendant(
  of: find.byTooltip('Pause'),
  matching: find.byType(FilledButton),
);

Future<void> _pump(
  WidgetTester tester,
  Size size, {
  String layout = 'classic',
  double inset = 34,
  double textScale = 1,
  bool radio = false,
  bool cast = true,
  bool casting = false,
  double sideInset = 0,
  String titleAlign = 'center',
  String artist = 'The Night Owls',
}) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(milliseconds: 1));
  setAdaptiveTestViewport(tester, size);
  tester.view.viewPadding = FakeViewPadding(
    left: sideInset,
    right: sideInset,
    bottom: inset,
  );
  tester.view.padding = FakeViewPadding(
    left: sideInset,
    right: sideInset,
    bottom: inset,
  );
  addTearDown(tester.view.resetViewPadding);
  addTearDown(tester.view.resetPadding);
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
      currentMediaItemProvider.overrideWithValue(
        AsyncData(_item.copyWith(artist: artist)),
      ),
      songByIdProvider.overrideWith(
        (ref, id) => Stream<SongsTableData?>.value(
          SongsTableData(
            id: id,
            title: id == 'song-1' ? 'Midnight Drive' : 'Track $id',
            artistName: artist,
            albumName: 'City Lights',
            duration: 210,
            isProvisional: false,
            isExternal: false,
          ),
        ),
      ),
      queueProvider.overrideWith(_QueueSpy.new),
      playbackPositionProvider.overrideWith(
        (ref) => Stream<Duration>.value(_playback.position),
      ),
      eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
      equalizerProvider.overrideWith(FakeEqController.new),
      castingEnabledProvider.overrideWithValue(cast),
      castControllerProvider.overrideWithValue(fake),
    ],
  );
  container.read(nowPlayingTestPlaybackProvider.notifier).state = radio
      ? _playback.copyWith(radioStation: _radio)
      : _playback;
  await container
      .read(navisDatabaseProvider)
      .appSettingsDao
      .updateNowPlayingLayout(layout);
  await container
      .read(navisDatabaseProvider)
      .appSettingsDao
      .updateNowPlayingTitleAlign(titleAlign);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: ThemeData(platform: TargetPlatform.android),
        localizationsDelegates: navisLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: AdaptiveContextScope(
          adaptiveContext: resolveAdaptiveContext(
            desktopRuntime: false,
            viewportSize: tester.view.physicalSize,
            safePadding: EdgeInsets.zero,
          ),
          child: Scaffold(body: NowPlayingScreen(onCollapse: () {})),
        ),
      ),
    ),
  );
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(tester.takeException(), isNull);
}

/// The leftmost and rightmost transport button centres (Mix and Repeat at 320,
/// where the quick actions drop; Equalizer and Speed above that).
(double, double) _transportOuter(WidgetTester tester) {
  final xs = <double>[
    for (final e
        in find
            .descendant(
              of: find.byType(NowPlayingTransport),
              matching: find.byType(IconButton),
            )
            .evaluate())
      tester.getCenter(find.byWidget(e.widget)).dx,
  ]..sort();
  return (xs.first, xs.last);
}

void main() {
  group('lowered controls', () {
    for (final size in _sizes) {
      for (final layout in _layouts) {
        for (final inset in _insets) {
          final name =
              '${size.width.toInt()}x${size.height.toInt()} $layout '
              'inset ${inset.toInt()}';

          testWidgets('$name: row on the safe area, five slots on the grid', (
            tester,
          ) async {
            await _pump(tester, size, layout: layout, inset: inset);
            final settings = tester.getRect(
              _button('nowPlayingSettingsAction'),
            );
            if (layout == 'upNext') {
              final peekTop = tester
                  .getTopLeft(find.byType(NowPlayingUpNextPeek))
                  .dy;
              expect(settings.bottom, closeTo(peekTop - 14, 1), reason: 'row');
            } else {
              expect(settings.bottom, closeTo(size.height - inset, 1));
            }

            // Cast, Queue, Like, Lyrics, Settings, equal steps.
            final xs = <double>[
              for (final f in <Finder>[
                _castButton,
                _button('nowPlayingQueueAction'),
                _button('nowPlayingLikeAction'),
                _button('nowPlayingLyricsAction'),
                _button('nowPlayingSettingsAction'),
              ])
                tester.getCenter(f).dx,
            ];
            final step = xs[1] - xs[0];
            for (var i = 1; i < xs.length; i++) {
              expect(xs[i] - xs[i - 1], closeTo(step, 1), reason: 'step $i');
            }
            expect(xs[2], closeTo(size.width / 2, 1), reason: 'Like axis');
            expect(
              tester.getCenter(_play).dx,
              closeTo(size.width / 2, 1),
              reason: 'Play axis',
            );
            // Quiet transport (Just the Music) has its own outer buttons.
            if (layout != 'justTheMusic') {
              final (left, right) = _transportOuter(tester);
              expect(xs.first, closeTo(left, 1), reason: 'Cast on outer-left');
              expect(
                xs.last,
                closeTo(right, 1),
                reason: 'Settings on outer-right',
              );
            }
            // One cast entry: in the row, none in the top bar.
            expect(find.byType(CastButton), findsOneWidget);
            expect(_key('nowPlayingCastAction'), findsNothing);
          });
        }
      }
    }

    testWidgets('Just the Music: no dead band around the cover', (
      tester,
    ) async {
      for (final size in _sizes) {
        await _pump(tester, size, layout: 'justTheMusic');
        final cover = tester.getRect(find.byType(NowPlayingCover).first);
        final title = tester.getTopLeft(find.text('Midnight Drive').first).dy;
        final bar = tester
            .getBottomLeft(
              find.byKey(const ValueKey<String>('nowPlayingHandle')),
            )
            .dy;
        expect(
          (cover.top - bar) - (title - cover.bottom),
          closeTo(0, 24),
          reason: '$size',
        );
        // Nothing but the safe inset below the row.
        expect(
          tester.getRect(_button('nowPlayingSettingsAction')).bottom,
          closeTo(size.height - 34, 1),
        );
      }
    });

    testWidgets('Just the Music: title centred, Like only in the row', (
      tester,
    ) async {
      await _pump(tester, const Size(390, 844), layout: 'justTheMusic');
      expect(_key('nowPlayingLikeAction'), findsOneWidget);
      expect(
        tester.getCenter(find.text('Midnight Drive').first).dx,
        closeTo(195, 1),
      );
      final like = tester.getCenter(_button('nowPlayingLikeAction'));
      expect(like.dy, greaterThan(tester.getCenter(_play).dy));
    });
  });

  // NP-o1 phase B: the Title Alignment setting, phone Now Playing only.
  group('title alignment', () {
    // The glyphs' left edge: the Text box can be wider than its text.
    double glyphLeft(WidgetTester tester, String text) {
      final finder = find.text(text).first;
      final paragraph = tester.renderObject<RenderParagraph>(finder);
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: text.length),
      );
      return paragraph.localToGlobal(Offset(boxes.first.left, 0)).dx;
    }

    for (final layout in _layouts) {
      testWidgets('390x844 $layout: Aligned puts the title at the margin', (
        tester,
      ) async {
        await _pump(
          tester,
          const Size(390, 844),
          layout: layout,
          titleAlign: 'start',
        );
        expect(
          glyphLeft(tester, 'Midnight Drive'),
          closeTo(NowPlayingPhoneLayout.contentMargin, 1),
        );
        expect(
          glyphLeft(tester, 'The Night Owls'),
          closeTo(NowPlayingPhoneLayout.contentMargin, 1),
        );
        // Full width: a long title still ellipsises or scrolls inside the
        // margins, never past them.
        expect(
          tester.getRect(find.text('Midnight Drive').first).right,
          lessThanOrEqualTo(390 - NowPlayingPhoneLayout.contentMargin + 1),
        );
      });

      testWidgets('390x844 $layout: the default stays centred', (tester) async {
        await _pump(tester, const Size(390, 844), layout: layout);
        expect(
          glyphLeft(tester, 'The Night Owls'),
          greaterThan(NowPlayingPhoneLayout.contentMargin + 20),
        );
        expect(
          tester.getCenter(find.text('Midnight Drive').first).dx,
          closeTo(195, 1),
        );
      });
    }

    for (final layout in _layouts) {
      testWidgets('390x844 $layout: Aligned puts an Arabic artist at the '
          'right margin, the Latin title at the left', (tester) async {
        await _pump(
          tester,
          const Size(390, 844),
          layout: layout,
          titleAlign: 'start',
          artist: 'فيروز',
        );
        expect(
          glyphLeft(tester, 'Midnight Drive'),
          closeTo(NowPlayingPhoneLayout.contentMargin, 1),
        );
        final paragraph = tester.renderObject<RenderParagraph>(
          find.text('فيروز').first,
        );
        final right = paragraph
            .getBoxesForSelection(
              const TextSelection(baseOffset: 0, extentOffset: 5),
            )
            .last
            .right;
        expect(
          paragraph.localToGlobal(Offset(right, 0)).dx,
          closeTo(390 - NowPlayingPhoneLayout.contentMargin, 1),
        );
      });
    }

    testWidgets('the tablet keeps its own alignment', (tester) async {
      await _pump(tester, const Size(1024, 768), titleAlign: 'start');
      expect(
        tester.getCenter(find.text('Midnight Drive').first).dx,
        isNot(closeTo(NowPlayingPhoneLayout.contentMargin, 40)),
      );
    });
  });

  group('cast caption and slot', () {
    testWidgets('390 casting: coral cast_connected and the device name', (
      tester,
    ) async {
      await _pump(tester, const Size(390, 844), casting: true);
      expect(
        find.descendant(
          of: find.byType(CastButton),
          matching: find.byIcon(Icons.cast_connected),
        ),
        findsOneWidget,
      );
      expect(find.text('Living Room'), findsOneWidget);
    });

    testWidgets('320 casting: icon only, no caption', (tester) async {
      await _pump(tester, const Size(320, 640), casting: true);
      expect(
        find.descendant(
          of: find.byType(CastButton),
          matching: find.byIcon(Icons.cast_connected),
        ),
        findsOneWidget,
      );
      expect(find.text('Living Room'), findsNothing);
    });

    testWidgets(
      '390 casting: the caption does not swallow taps on the button',
      (tester) async {
        await _pump(tester, const Size(390, 844), casting: true);
        final rect = tester.getRect(find.byType(CastButton));
        final hit = tester.hitTestOnBinding(
          Offset(rect.center.dx, rect.bottom - 3),
        );
        expect(hit.path.first.target, isNot(isA<RenderParagraph>()));
      },
    );

    for (final (size, side) in const <(Size, double)>[
      (Size(800, 1000), 48),
      (Size(844, 390), 59),
      (Size(874, 402), 48),
    ]) {
      for (final layout in const <String>['classic', 'upNext']) {
        testWidgets('$layout ${size.width.toInt()}x${size.height.toInt()} '
            'with side insets $side: one cast entry', (tester) async {
          await _pump(tester, size, layout: layout, sideInset: side);
          expect(find.byType(CastButton), findsOneWidget);
        });
      }
    }

    // G6 P3 (casting UX condition 1): no cast, no empty slot. Queue takes the
    // first slot and the four buttons spread evenly over the same span.
    for (final size in const <Size>[Size(390, 844), Size(320, 568)]) {
      testWidgets('casting off ${size.width.toInt()}: the row collapses, Queue '
          'first, four evenly spread, no empty slot', (tester) async {
        await _pump(tester, size, cast: false);
        expect(find.byType(CastButton), findsNothing);
        final xs = <double>[
          for (final k in const [
            'nowPlayingQueueAction',
            'nowPlayingLikeAction',
            'nowPlayingLyricsAction',
            'nowPlayingSettingsAction',
          ])
            tester.getCenter(_button(k)).dx,
        ];
        final gap = xs[1] - xs[0];
        for (var i = 1; i < xs.length; i++) {
          expect(xs[i] - xs[i - 1], closeTo(gap, 1), reason: 'gap $i');
        }
        expect(xs[0] + xs[3], closeTo(size.width, 1), reason: 'symmetric');
        // The collapsed ends sit where the full row's outer slots do.
        final (left, right) = _transportOuter(tester);
        expect(xs[0], closeTo(left, 1));
        expect(xs[3], closeTo(right, 1));
      });
    }

    testWidgets('casting on: Cast is first, left of Queue', (tester) async {
      await _pump(tester, const Size(390, 844));
      expect(
        tester.getCenter(_castButton).dx,
        lessThan(tester.getCenter(_button('nowPlayingQueueAction')).dx),
      );
    });

    // The phone grid sizes its caption to its step (ellipsis there is the
    // grid's own call); the tablet and desktop rows keep the full 72 px box.
    for (final (size, layout, whole) in const <(Size, String, bool)>[
      (Size(390, 844), 'classic', false),
      (Size(360, 800), 'classic', false),
      (Size(800, 1000), 'coverFirst', true),
      (Size(1280, 800), 'coverFirst', true),
    ]) {
      testWidgets('$layout ${size.width.toInt()} casting: the device caption '
          'stays on screen${whole ? ', 72 px wide' : ''}', (tester) async {
        await _pump(tester, size, layout: layout, casting: true);
        final caption = find.text('Living Room');
        expect(caption, findsOneWidget);
        expect(tester.getRect(caption).left, greaterThanOrEqualTo(0));
        expect(tester.getRect(caption).right, lessThanOrEqualTo(size.width));
        final paragraph = tester.renderObject<RenderParagraph>(caption);
        // Tests render in Ahem, where any name overflows, so "not clipped
        // short" is the caption's 72 px box rather than the slot's 48.
        if (whole) expect(paragraph.size.width, closeTo(72, 0.5));
      });
    }
  });

  group('radio', () {
    testWidgets('Classic radio has no row and keeps cast in the top bar', (
      tester,
    ) async {
      await _pump(tester, const Size(390, 844), radio: true);
      expect(_key('nowPlayingQueueAction'), findsNothing);
      expect(_key('nowPlayingCastAction'), findsOneWidget);
    });

    testWidgets('Just the Music radio: Cast first on slot 1, EQ on slot 5', (
      tester,
    ) async {
      await _pump(tester, const Size(390, 844), layout: 'justTheMusic');
      final slot1 = tester.getCenter(_castButton).dx;
      final slot5 = tester.getCenter(_button('nowPlayingSettingsAction')).dx;
      await _pump(
        tester,
        const Size(390, 844),
        layout: 'justTheMusic',
        radio: true,
      );
      expect(tester.getCenter(_castButton).dx, closeTo(slot1, 1));
      expect(
        tester.getCenter(_key('nowPlayingEqualizerButton')).dx,
        closeTo(slot5, 1),
      );
    });
  });

  group('accessibility and scale', () {
    for (final layout in _layouts) {
      testWidgets('$layout at 2.0x text: no overflow, row on the safe area', (
        tester,
      ) async {
        await _pump(tester, const Size(390, 844), layout: layout, textScale: 2);
        if (layout != 'upNext') {
          expect(
            tester.getRect(_button('nowPlayingSettingsAction')).bottom,
            closeTo(844 - 34, 1),
          );
        }
        expect(_key('nowPlayingSettingsAction'), findsOneWidget);
      });
    }

    testWidgets('traversal order: Cast, Queue, Like, Lyrics, Settings', (
      tester,
    ) async {
      await _pump(tester, const Size(390, 844));
      // The row is a Row of the five slots: semantics follow the child order.
      final all = tester.allWidgets.toList();
      int at(bool Function(Widget) test) => all.indexWhere(test);
      bool Function(Widget) keyed(String k) =>
          (w) => w.key == ValueKey<String>(k);
      final order = <int>[
        at((w) => w is CastButton),
        at(keyed('nowPlayingQueueAction')),
        at(keyed('nowPlayingLikeAction')),
        at(keyed('nowPlayingLyricsAction')),
        at(keyed('nowPlayingSettingsAction')),
      ];
      expect(order.every((i) => i >= 0), isTrue);
      expect(order, orderedEquals(<int>[...order]..sort()));
    });

    testWidgets('tablet keeps one cast entry (top bar)', (tester) async {
      await _pump(tester, const Size(1024, 768));
      expect(find.byType(CastButton), findsOneWidget);
    });
  });
}
