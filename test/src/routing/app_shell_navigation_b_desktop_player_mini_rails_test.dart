// App shell navigation tests, part: desktop player bar, Mini Player, touch and tablet rails, phone dock and mini player. Split from one file (#1365).
// Shared harness: app_shell_navigation_harness.dart.
import 'dart:async';

import 'package:drift/drift.dart' show Value;

import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/app.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, describeIdentity;
import 'package:flutter/rendering.dart' show RenderBox, debugPrintLayouts;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:navis/src/features/player/presentation/media_info.dart';
import 'package:navis/src/features/player/presentation/artist_links_line.dart';
import 'package:navis/src/api/models/artist_ref.dart';
import 'package:navis/src/common_widgets/mini_dock_card.dart';
import 'package:navis/src/theme/artwork_shape.dart';
import 'package:navis/src/api/models/models.dart';
import 'package:navis/src/common_widgets/cover_art_image.dart';
import 'package:navis/src/common_widgets/desktop_playback_progress.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/navis_tooltip.dart';
import 'package:navis/src/features/casting/casting_providers.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/library/presentation/library_scroll_provider.dart';
import 'package:navis/src/features/player/domain/playback_adjustments.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/playback_adjustment_controller.dart';
import 'package:navis/src/features/equalizer/domain/eq_configuration.dart';
import 'package:navis/src/features/equalizer/presentation/eq_controller.dart';
import 'package:navis/src/routing/desktop_layout.dart';
import 'package:navis/src/features/settings/domain/now_playing_background.dart';
import 'package:navis/src/features/player/presentation/now_playing_cover.dart';
import 'package:navis/src/features/player/presentation/now_playing_screen.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/search/presentation/search_screen.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/theme/navis_tokens.dart';
import 'package:navis/src/providers/app_providers.dart';
import 'package:navis/src/routing/app_router.dart';
import 'package:navis/src/routing/desktop_window_controller.dart';
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../helpers/adaptive_test_harness.dart';
import '../../helpers/fake_eq_controller.dart';
import '../../helpers/haptics_spy.dart';
import '../../helpers/fake_playback_handler.dart';

import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';

import '../../helpers/library_copy_api.dart';
import '../../helpers/test_theme.dart';

import 'package:navis/src/features/home/presentation/home_screen.dart';
import 'package:navis/src/routing/app_routes.dart';
import 'package:navis/src/theme/color_adjustment.dart';
import 'package:navis/src/theme/navis_color_style_data.dart';

import '../../helpers/recording_cover_cache.dart';
import 'app_shell_navigation_harness.dart';

void main() {
  testWidgets(
    'Mini Player animates Queue dismissal before restoring edge controls',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(720, 405);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final windowController = DesktopWindowController.fallback(
        desktopRuntime: true,
      );
      await windowController.setMiniPlayerMode(true);
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          desktopWindowControllerProvider.overrideWith(
            (ref) => windowController,
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Queue'));
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        find.byKey(const ValueKey<String>('compact-wide-queue')),
        findsWidgets,
      );
      expect(
        find.byKey(const ValueKey<String>('miniPlayerFloatingWindowControls')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.byKey(
                const ValueKey<String>('miniPlayerFloatingWindowControlsFade'),
              ),
            )
            .opacity,
        0,
      );

      tester.widget<QueueSheet>(find.byType(QueueSheet)).onClose!.call();
      await tester.pump();

      // The close action must leave the sheet mounted while its reverse
      // transition plays, rather than popping it out of the tree immediately.
      expect(
        find.byKey(const ValueKey<String>('compact-wide-queue')),
        findsWidgets,
      );
      expect(
        find.byKey(const ValueKey<String>('miniPlayerFloatingWindowControls')),
        findsOneWidget,
      );

      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('compact-wide-queue')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('miniPlayerFloatingWindowControls')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Queue opens centred on the playing song', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final ids = <String>[for (var i = 0; i < 200; i++) 'song-$i'];
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(
          desktopRuntime: true,
          playback: snActivePlayback.copyWith(
            queueSongIds: ids,
            currentSongId: 'song-120',
            currentIndex: 120,
          ),
        ),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            SongsTableData(
              isProvisional: false,
              isExternal: false,
              id: songId,
              title: 'Track $songId',
              albumId: 'album',
              artistName: 'Artist',
              albumName: 'Album',
              duration: 180,
            ),
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('desktopQueueButton')));
    await tester.pumpAndSettle();
    // S4 flip: docked at 1280, so no queue route.
    expect(find.byKey(const ValueKey('sidePanel')), findsOneWidget);
    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byType(QueueSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(scrollable.position.pixels, greaterThan(0));

    // S4 flip: header fling-to-dismiss is gone; a docked panel has no
    // sheet to drag, and the overlay below 1200 closes by scrim, Esc or the
    // close button.
    expect(tester.takeException(), isNull);
  });

  for (final (size, height) in const <(Size, double)>[
    (Size(1008, 640), 72),
    (Size(800, 600), 72),
    (Size(1008, 800), 72),
    (Size(1440, 1000), 72),
  ]) {
    testWidgets(
      '${size.width.toInt()}x${size.height.toInt()} Desktop player bar is $height high',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final container = snCreateContainerWithDatabase(
          overrides: snAuthenticatedShellOverrides(desktopRuntime: true),
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();

        expect(
          tester
              .getSize(find.byKey(const ValueKey<String>('desktopPlayerBar')))
              .height,
          height,
        );
        // Every control stays, whatever the band.
        for (final key in <String>[
          'desktopPlayerPlayPauseButton',
          'desktopPlayerFavoriteButton',
          'desktopQueueButton',
          'desktopPlayerVolumeSlider',
        ]) {
          expect(find.byKey(ValueKey<String>(key)), findsOneWidget);
        }
        expect(find.byKey(const ValueKey('desktopProgressInline')), findsOne);
        final mute = find.descendant(
          of: find.byKey(const ValueKey<String>('desktopPlayerVolumeSlider')),
          matching: find.byType(IconButton),
        );
        expect(
          tester.getSize(mute),
          size.width < 1200 ? const Size(36, 36) : const Size(40, 40),
        );
        for (final key in <String>[
          'desktopPlayerFavoriteButton',
          'desktopQueueButton',
          'desktopPlayerMiniPlayerButton',
        ]) {
          expect(
            tester.getSize(find.byKey(ValueKey<String>(key))),
            size.width < 1200 ? const Size(32, 32) : const Size(40, 40),
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(milliseconds: 201));
      },
    );
  }

  group('desktop player bar three clusters (S3b)', () {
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
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
        nowPlayingTitle: 'A Very Long Radio Track Title',
        nowPlayingArtist:
            'First Credited Artist; Second Credited Artist; '
            'Third Credited Artist; Fourth Credited Artist',
      ),
    );

    Finder byKey(String key) => find.byKey(ValueKey<String>(key));
    final bar = byKey('desktopPlayerBar');

    Future<void> pumpBar(
      WidgetTester tester,
      Size size, {
      bool casting = false,
      PlaybackSnapshot playback = snActivePlayback,
      double? textScale,
      TextDirection? direction,
      String style = 'compact',
      bool autohide = false,
      SongsTableData? song,
      Stream<SongsTableData>? songs,
      bool desktopRuntime = true,
      DesktopWindowController? window,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        desktopNavbarStyle: style,
        desktopNavbarAutohide: autohide,
      );
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            desktopRuntime: desktopRuntime,
            playback: playback,
          ),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
          castingEnabledProvider.overrideWithValue(casting),
          // The golden's real async lets the platform channel activate.
          connectivityProvider.overrideWith((_) => const Stream.empty()),
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(FakeEqController.new),
          if (window != null)
            desktopWindowControllerProvider.overrideWith((ref) => window),
          if (song != null || songs != null)
            songByIdProvider.overrideWith(
              (_, _) => songs ?? Stream.value(song),
            ),
        ],
      );
      Widget app = UncontrolledProviderScope(
        container: container,
        child: direction == null
            ? testNavisApp
            : NavisApp(
                splashFactory: NoSplash.splashFactory,
                debugTextDirection: direction,
              ),
      );
      if (textScale != null) {
        app = MediaQuery(
          data: MediaQueryData.fromView(tester.view)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: app,
        );
      }
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
    }

    SongsTableData artistsSong(int count) => snLongMetadataSong.copyWith(
      artistName: const Value('Kano'),
      artists: Value(<ArtistRef>[
        for (var i = 1; i <= count; i++)
          ArtistRef(id: 'artist-$i', name: i == 1 ? 'Kano' : 'G$i'),
      ]),
    );
    final links = find.byType(ArtistLinksLine);
    final more = find.descendant(of: links, matching: find.textContaining('+'));

    for (final desktop in [false, true]) {
      for (final artists in [1, 3]) {
        testWidgets(
          'the ${desktop ? 'desktop' : 'phone'} mini player names all $artists '
          "of a song's artists",
          (tester) async {
            final window = DesktopWindowController.fallback(
              desktopRuntime: true,
            );
            if (desktop) await window.setMiniPlayerMode(true);
            await pumpBar(
              tester,
              desktop ? const Size(560, 360) : const Size(390, 844),
              song: artistsSong(artists),
              desktopRuntime: desktop,
              window: desktop ? window : null,
            );
            expect(
              find.text(artists == 1 ? 'Kano' : 'Kano \u2022 G2 \u2022 G3'),
              findsOneWidget,
            );
            // The phone strip's title marquee leaves a timer behind.
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pump(const Duration(seconds: 3));
          },
        );
      }
    }

    testWidgets('the bar links every artist and a tap opens that one', (
      tester,
    ) async {
      await pumpBar(tester, const Size(1280, 800), song: artistsSong(3));
      expect(links, findsOneWidget);
      await tester.tap(find.descendant(of: links, matching: find.text('G2')));
      await tester.pumpAndSettle();
      expect(
        GoRouter.of(tester.element(links)).state.uri.toString(),
        contains('artist-2'),
      );
    });

    testWidgets('"+N" in the bar opens Track Info with every artist', (
      tester,
    ) async {
      await pumpBar(tester, const Size(1280, 800), song: artistsSong(24));
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('Show Less'), findsOneWidget);
      final info = tester.widget<MediaInfoView>(find.byType(MediaInfoView));
      expect(info.openFor, isNotNull, reason: 'shortcut rows would be dead');
      final rect = tester.getRect(find.byType(MediaInfoView));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(800));
    });

    testWidgets('Track Info from "+N" stays open when the line is gone', (
      tester,
    ) async {
      final songs = StreamController<SongsTableData>();
      addTearDown(songs.close);
      songs.add(artistsSong(24));
      // Below 1200 the queue is an overlay; docked, it is a stored setting.
      await pumpBar(tester, const Size(1024, 768), songs: songs.stream);
      await tester.tap(more);
      await tester.pumpAndSettle();
      songs.add(artistsSong(1));
      await tester.pumpAndSettle();
      expect(links, findsNothing);
      await tester.tap(
        find.descendant(
          of: find.byType(MediaInfoView),
          matching: find.text('Queue'),
        ),
      );
      // The queue's loading rows animate, so no pumpAndSettle.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      expect(find.byType(MediaInfoView), findsNothing);
      final container = ProviderScope.containerOf(tester.element(bar));
      expect(container.read(queueOverlayVisibleProvider), isTrue);
    });

    testWidgets('more artists do not move anything in the bar', (tester) async {
      for (final (size, scale) in const <(Size, double)>[
        (Size(1280, 800), 1),
        (Size(1280, 800), 1.5),
        (Size(800, 600), 2),
      ]) {
        Future<List<Rect>> rects(int count) async {
          await pumpBar(
            tester,
            size,
            textScale: scale,
            song: artistsSong(count),
          );
          expect(links, count > 1 ? findsOneWidget : findsNothing);
          expect(tester.takeException(), isNull);
          final result = <Rect>[
            tester.getRect(bar),
            tester.getRect(
              find.byKey(const ValueKey<String>('desktopPlayerSeekSlider')),
            ),
            tester.getRect(
              find
                  .descendant(
                    of: bar,
                    matching: find.text(snLongMetadataSong.title),
                  )
                  .first,
            ),
          ];
          await tester.pumpWidget(const SizedBox.shrink());
          return result;
        }

        final one = await rects(1);
        final three = await rects(3);
        expect(three.take(2), one.take(2), reason: '$size at $scale');
        expect(three.last.topLeft, one.last.topLeft, reason: '$size at $scale');
      }
    });

    testWidgets('radio keeps its own artist line in the bar', (tester) async {
      await pumpBar(
        tester,
        const Size(1280, 800),
        playback: const PlaybackSnapshot(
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
            stationId: 'radio-1',
            stationName: 'Station',
            streamUrl: 'https://example.com/radio',
          ),
        ),
        song: artistsSong(3),
      );
      expect(links, findsNothing);
    });

    Rect coverRect(WidgetTester tester) {
      final box = find
          .descendant(of: bar, matching: find.byType(GestureDetector))
          .evaluate()
          .map((e) => e.renderObject! as RenderBox)
          .firstWhere((b) => b.size == const Size(48, 48));
      return box.localToGlobal(Offset.zero) & box.size;
    }

    const everyKey = <String>[
      'desktopPlayerEqualizerButton',
      'desktopPlayerInstantMixButton',
      'desktopPlayerPreviousButton',
      'desktopPlayerPlayPauseButton',
      'desktopPlayerNextButton',
      'desktopPlayerRepeatButton',
      'desktopPlayerSpeedButton',
      'desktopPlayerSeekSlider',
      'desktopPlayerFavoriteButton',
      'desktopPlayerLyricsButton',
      'desktopQueueButton',
      'desktopPlayerMediaInfoButton',
      'desktopPlayerMiniPlayerButton',
      'desktopPlayerVolumeSlider',
    ];

    for (final size in const <Size>[
      Size(800, 600),
      Size(960, 720),
      Size(1024, 768),
      Size(1280, 800),
      Size(1440, 900),
      Size(1920, 1080),
      Size(2560, 1440),
      Size(3440, 1440),
    ]) {
      for (final casting in <bool>[false, true]) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()} '
            'casting ${casting ? 'on' : 'off'}: 72 px, three clusters', (
          tester,
        ) async {
          await pumpBar(tester, size, casting: casting);
          final g = desktopPlayerBarClusters(
            size.width,
            actions: casting ? 6 : 5,
          );
          expect(tester.getSize(bar), Size(size.width, 72));
          for (final key in everyKey) {
            expect(byKey(key), findsOneWidget, reason: key);
          }
          expect(
            byKey('desktopPlayerCastButton'),
            casting ? findsOneWidget : findsNothing,
          );
          expect(
            tester.getCenter(byKey('desktopPlayerPlayPauseButton')).dx,
            closeTo(size.width / 2, 0.5),
          );
          // Edge-anchored: 16 px inset each side at every width (no island).
          expect(g.group, size.width - 32);
          expect(coverRect(tester).left, closeTo(16, 1));
          final volume = tester.getRect(byKey('desktopPlayerVolumeSlider'));
          expect(volume.right, closeTo(size.width - 16, 1));
          final queue = tester.getRect(byKey('desktopQueueButton'));
          if (g.oneRow) {
            expect(volume.center.dy, closeTo(queue.center.dy, 0.5));
            expect(queue.size, const Size(40, 40));
          } else {
            expect(volume.top, greaterThanOrEqualTo(queue.bottom));
            expect(queue.size, const Size(32, 32));
            // The right cluster spans the bar's full height.
            final barRect = tester.getRect(bar);
            expect(queue.top, closeTo(barRect.top, 0.5));
            expect(volume.bottom, closeTo(barRect.bottom, 0.5));
          }
          expect(tester.takeException(), isNull);
          await tester.pump(const Duration(milliseconds: 201));
        });
      }
    }

    testWidgets('radio LIVE label is centred under the transport at 2560', (
      tester,
    ) async {
      await pumpBar(tester, const Size(2560, 1440), playback: radio);
      final live = find.text('LIVE');
      expect(live, findsOneWidget);
      expect(
        tester.getCenter(live).dx,
        closeTo(tester.getCenter(byKey('desktopPlayerPlayPauseButton')).dx, 1),
      );
    });

    testWidgets('radio at 1280 keeps EQ, Play and Stop on slots 1, 4 and 7', (
      tester,
    ) async {
      await pumpBar(tester, const Size(1280, 800), playback: radio);
      final eq = tester.getCenter(byKey('desktopPlayerEqualizerButton')).dx;
      final play = tester.getCenter(byKey('desktopPlayerPlayPauseButton')).dx;
      final stop = tester.getCenter(byKey('desktopPlayerNextButton')).dx;
      expect(play - eq, closeTo(132, 0.5));
      expect(stop - play, closeTo(132, 0.5));
      for (final key in <String>[
        'desktopPlayerInstantMixButton',
        'desktopPlayerRepeatButton',
        'desktopPlayerSpeedButton',
        'desktopPlayerPreviousButton',
      ]) {
        expect(byKey(key), findsNothing, reason: key);
      }
      expect(tester.takeException(), isNull);
    });

    for (final (size, casting) in const <(Size, bool)>[
      (Size(700, 600), true),
      (Size(800, 600), false),
    ]) {
      for (final direction in TextDirection.values) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()} '
            'casting ${casting ? 'on' : 'off'} $direction: the title text '
            'keeps 12 px from the first transport slot', (tester) async {
          await pumpBar(
            tester,
            size,
            casting: casting,
            playback: radio,
            direction: direction,
          );
          final g = desktopPlayerBarClusters(
            size.width,
            actions: casting ? 6 : 5,
          );
          final ltr = direction == TextDirection.ltr;
          final groupStart = (size.width - g.group) / 2;
          final play = tester
              .getCenter(byKey('desktopPlayerPlayPauseButton'))
              .dx;
          final first = ltr ? play - g.slot * 3.5 : play + g.slot * 3.5;
          // A marquee lays its text out wider than the box that clips it, so
          // each text is cut to its clip and Expanded ancestors.
          final texts = find
              .descendant(of: bar, matching: find.byType(Text))
              .evaluate()
              .map((e) {
                var r = tester.getRect(find.byWidget(e.widget));
                e.visitAncestorElements((a) {
                  if (a.widget is ClipRect || a.widget is Expanded) {
                    r = r.intersect(tester.getRect(find.byWidget(a.widget)));
                  }
                  return a.widget.key !=
                      const ValueKey<String>('desktopPlayerBar');
                });
                return r;
              })
              // Only the left cluster: everything before the centre starts.
              .where(
                (r) => ltr
                    ? r.left < groupStart + g.side
                    : r.right > groupStart + g.side + g.centre,
              )
              .toList();
          expect(texts, isNotEmpty);
          for (final r in texts) {
            if (ltr) {
              expect(r.right, lessThanOrEqualTo(first - 12 + 0.5));
            } else {
              expect(r.left, greaterThanOrEqualTo(first + 12 - 0.5));
            }
          }
        });
      }
    }

    testWidgets('RTL 1280 mirrors the clusters and keeps Play on the axis', (
      tester,
    ) async {
      await pumpBar(
        tester,
        const Size(1280, 800),
        direction: TextDirection.rtl,
      );
      expect(coverRect(tester).center.dx, greaterThan(640));
      expect(
        tester.getCenter(byKey('desktopPlayerVolumeSlider')).dx,
        lessThan(640),
      );
      expect(
        tester.getRect(byKey('desktopPlayerVolumeSlider')).left,
        closeTo(16, 1),
        reason: 'the volume box starts at the group start (W - group) / 2',
      );
      expect(
        tester.getCenter(byKey('desktopPlayerPlayPauseButton')).dx,
        closeTo(640, 0.5),
      );
      expect(tester.takeException(), isNull);
    });

    for (final (style, autohide) in const <(String, bool)>[
      ('icons', false),
      ('comfortable', false),
      ('comfortable', true),
    ]) {
      testWidgets('the bar spans the window beside $style rail '
          '(autohide $autohide) at 1280', (tester) async {
        await pumpBar(
          tester,
          const Size(1280, 800),
          style: style,
          autohide: autohide,
        );
        expect(tester.getRect(bar).left, 0);
        expect(tester.getRect(bar).width, 1280);
        expect(
          tester.getCenter(byKey('desktopPlayerPlayPauseButton')).dx,
          closeTo(640, 0.5),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'text scale 1.3 radio bar is playerHeight with one-line credit',
      (tester) async {
        await pumpBar(
          tester,
          const Size(1280, 800),
          playback: radio,
          textScale: 1.3,
        );
        expect(
          tester.getSize(bar).height,
          DesktopPlaybackProgress.playerHeight(tester.element(bar)),
        );
        final clip = find.ancestor(
          of: find.text('First Credited Artist'),
          matching: find.byType(ClipRect),
        );
        expect(tester.getSize(clip.first).height, lessThan(24));
        expect(tester.takeException(), isNull);
      },
    );

    for (final playback in <PlaybackSnapshot>[snActivePlayback, radio]) {
      testWidgets('text scale 2.0 at 800x600 does not overflow '
          '(${playback.isRadioMode ? 'radio' : 'song'})', (tester) async {
        await pumpBar(
          tester,
          const Size(800, 600),
          playback: playback,
          casting: true,
          textScale: 2,
        );
        expect(
          tester.getSize(bar).height,
          DesktopPlaybackProgress.playerHeight(tester.element(bar)),
        );
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(milliseconds: 201));
      });
    }

    for (final (name, size, casting, playback)
        in <(String, Size, bool, PlaybackSnapshot)>[
          ('1024x768_casting', const Size(1024, 768), true, snActivePlayback),
          ('2560x1440', const Size(2560, 1440), false, snActivePlayback),
          ('radio_1280x800', const Size(1280, 800), false, radio),
        ]) {
      testWidgets('player bar golden $name', (tester) async {
        await pumpBar(tester, size, casting: casting, playback: playback);
        expect(tester.takeException(), isNull);
        await expectLater(
          bar,
          matchesGoldenFile('goldens/desktop_player_bar_$name.png'),
        );
      });
    }

    testWidgets('Tab goes play, next, queue, mini player, volume', (
      tester,
    ) async {
      await pumpBar(tester, const Size(1280, 800));
      const order = <String>[
        'desktopPlayerPlayPauseButton',
        'desktopPlayerNextButton',
        'desktopQueueButton',
        'desktopPlayerMiniPlayerButton',
        'desktopPlayerVolumeSlider',
      ];
      String? keyOfFocus() {
        String? found;
        FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
          element,
        ) {
          final key = element.widget.key;
          if (key is ValueKey<String> && order.contains(key.value)) {
            found = key.value;
            return false;
          }
          return true;
        });
        return found;
      }

      final seen = <String>[];
      for (var i = 0; i < 80 && seen.length < order.length; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final key = keyOfFocus();
        if (key != null && !seen.contains(key)) seen.add(key);
      }
      expect(seen, order);
    });
  });

  testWidgets('restored Desktop queue enables only resumable Play', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1008, 640);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final restoredQueue = snActivePlayback.copyWith(
      currentSongId: '',
      currentIndex: -1,
      playing: false,
      position: Duration.zero,
      duration: Duration.zero,
    );
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(
        desktopRuntime: true,
        playback: restoredQueue,
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    IconButton button(String key) {
      final direct = find.byKey(ValueKey<String>(key));
      if (direct.evaluate().first.widget is IconButton) {
        return tester.widget<IconButton>(direct);
      }
      return desktopActionButton(tester, key);
    }

    expect(button('desktopPlayerPlayPauseButton').onPressed, isNotNull);
    expect(button('desktopPlayerInstantMixButton').onPressed, isNull);
    expect(button('desktopPlayerPreviousButton').onPressed, isNull);
    expect(button('desktopPlayerNextButton').onPressed, isNull);
    expect(button('desktopPlayerRepeatButton').onPressed, isNull);
    expect(button('desktopPlayerFavoriteButton').onPressed, isNull);
    expect(button('desktopPlayerLyricsButton').onPressed, isNull);
    expect(button('desktopQueueButton').onPressed, isNull);
    expect(button('desktopPlayerMediaInfoButton').onPressed, isNull);
    expect(find.text('Nothing playing'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'desktop Server Mix button accepts a remote song with a library copy',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1008, 640);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            desktopRuntime: true,
            playback: snActivePlayback.copyWith(currentSongId: 'ext-remote-1'),
          ),
          preferredMixModeProvider.overrideWithValue(
            PreferredMixMode.legacyInstantMix,
          ),
          subsonicApiProvider.overrideWithValue(
            LibraryCopyApiClient(const {'ext-remote-1': 'copy-1'}),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final direct = find.byKey(
        const ValueKey<String>('desktopPlayerInstantMixButton'),
      );
      final button = direct.evaluate().first.widget is IconButton
          ? tester.widget<IconButton>(direct)
          : desktopActionButton(tester, 'desktopPlayerInstantMixButton');
      expect(button.onPressed, isNotNull);
      expect(
        button.tooltip,
        isNot('Instant Mix requires a locally scanned track.'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'desktop Server Mix button is disabled for a remote song without a library copy',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1008, 640);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            desktopRuntime: true,
            playback: snActivePlayback.copyWith(currentSongId: 'ext-remote-1'),
          ),
          preferredMixModeProvider.overrideWithValue(
            PreferredMixMode.legacyInstantMix,
          ),
          subsonicApiProvider.overrideWithValue(LibraryCopyApiClient(const {})),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final direct = find.byKey(
        const ValueKey<String>('desktopPlayerInstantMixButton'),
      );
      final button = direct.evaluate().first.widget is IconButton
          ? tester.widget<IconButton>(direct)
          : desktopActionButton(tester, 'desktopPlayerInstantMixButton');
      expect(button.onPressed, isNull);
      expect(button.tooltip, 'Instant Mix requires a locally scanned track.');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('800x600 active Desktop View player golden', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/desktop_view_active_800x600.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('800x600 Desktop View preserves remote-source provenance', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == snRemoteMetadataSong.id ? snRemoteMetadataSong : null,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('remote-source-indicator')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/desktop_player_remote_metadata_800x600.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets(
    'desktop player truncates representative long metadata at 800px',
    (tester) async {
      await pumpDesktopLongMetadata(tester, const Size(800, 600));

      for (final text in <String>[
        snLongMetadataSong.title,
        snLongMetadataSong.artistName!,
      ]) {
        final metadata = tester.widget<Text>(find.text(text));
        expect(metadata.maxLines, 1);
        expect(metadata.overflow, TextOverflow.ellipsis);
      }
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey<String>('appShellScaffold')),
        matchesGoldenFile('goldens/desktop_player_long_metadata_800x600.png'),
      );
      await tester.pump(const Duration(milliseconds: 201));
    },
  );

  testWidgets('desktop player keeps long metadata balanced at standard width', (
    tester,
  ) async {
    await pumpDesktopLongMetadata(tester, const Size(1280, 800));

    expect(find.text(snLongMetadataSong.title), findsOneWidget);
    expect(find.text(snLongMetadataSong.artistName!), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/desktop_player_long_metadata_1280x800.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('desktop player keeps long metadata balanced at ultra-wide', (
    tester,
  ) async {
    await pumpDesktopLongMetadata(tester, const Size(1920, 1080));

    expect(find.text(snLongMetadataSong.title), findsOneWidget);
    expect(find.text(snLongMetadataSong.artistName!), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/desktop_player_long_metadata_1920x1080.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('desktop player remains usable at 130 percent text scale', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == snLongMetadataSong.id ? snLongMetadataSong : null,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view)
            .copyWith(textScaler: const TextScaler.linear(1.3)),
        child: UncontrolledProviderScope(
          container: container,
          child: testNavisApp,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('desktopPlayerBar')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('desktopPlayerBar')),
      matchesGoldenFile(
        'goldens/desktop_player_long_metadata_800x600_text_scale_130.png',
      ),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('desktop player remains usable at 200 percent text scale', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == snLongMetadataSong.id ? snLongMetadataSong : null,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view)
            .copyWith(textScaler: const TextScaler.linear(2)),
        child: UncontrolledProviderScope(
          container: container,
          child: testNavisApp,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('desktopPlayerBar')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('desktopPlayerBar')),
      matchesGoldenFile(
        'goldens/desktop_player_long_metadata_800x600_text_scale_200.png',
      ),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('887px compact Desktop player action golden', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(887, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/desktop_player_actions_887.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  for (final size in const <Size>[
    Size(800, 1000),
    Size(887, 900),
    Size(919, 600),
    Size(920, 600),
    Size(930, 1177),
    Size(979, 600),
    Size(980, 600),
    Size(1008, 600),
    Size(1159, 678),
    Size(1306, 853),
    Size(3440, 600),
  ]) {
    testWidgets(
      '${size.width.toInt()}x${size.height.toInt()} Desktop View keeps its persistent player overflow-free',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final container = snCreateContainerWithDatabase(
          overrides: snAuthenticatedShellOverrides(desktopRuntime: true),
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey<String>('desktopPlayerBar')),
          findsOneWidget,
        );
        for (final key in <String>[
          'desktopPlayerFavoriteButton',
          'desktopPlayerLyricsButton',
          'desktopQueueButton',
          'desktopPlayerMediaInfoButton',
          'desktopPlayerMiniPlayerButton',
          'desktopPlayerVolumeSlider',
        ]) {
          expect(
            find.byKey(ValueKey<String>(key)),
            findsOneWidget,
            reason: '$key must remain visible at ${size.width}',
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('desktop media info button opens the dialog and Esc closes it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1008, 640);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(snLongMetadataSong),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final button = find.byKey(
      const ValueKey<String>('desktopPlayerMediaInfoButton'),
    );
    expect(find.bySemanticsLabel('Track Info'), findsWidgets);
    await tester.tap(button);
    await tester.pumpAndSettle();
    // S4 flip: the button opens the side panel's Info tab (1008 px: the
    // overlay); the Track Info dialog is one click deeper, on the Audio
    // Quality cell.
    expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
    await tester.tap(find.text('Audio Quality'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('desktopMediaInfoDialog')),
      findsOneWidget,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('desktopMediaInfoDialog')),
      findsNothing,
    );
  });

  testWidgets('compact Desktop player actions remain direct and operable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(887, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final playbackHandler = SnRecordingLikePlaybackHandler();
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        audioHandlerProvider.overrideWithValue(playbackHandler),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    for (final key in <String>[
      'desktopPlayerFavoriteButton',
      'desktopPlayerLyricsButton',
      'desktopQueueButton',
      'desktopPlayerMiniPlayerButton',
    ]) {
      final finder = find.byKey(ValueKey<String>(key));
      expect(finder, findsOneWidget);
      expect(desktopActionButton(tester, key).onPressed, isNotNull);
      expect(tester.getSize(finder), const Size(32, 32));
      expect(
        tester
            .getSemantics(finder)
            .getSemanticsData()
            .hasAction(SemanticsAction.tap),
        isTrue,
      );
    }

    await tester.tap(
      find.byKey(const ValueKey<String>('desktopPlayerFavoriteButton')),
    );
    await tester.pump();
    expect(playbackHandler.toggleLikeCalls, 1);

    await tester.tap(
      find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('desktopQueueButton')));
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop like on a remote track is refused with the notice', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(887, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final playbackHandler = SnRecordingLikePlaybackHandler();
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(
          desktopRuntime: true,
          playback: snActivePlayback.copyWith(
            currentSongId: 'ext-deezer-song-1',
          ),
        ),
        audioHandlerProvider.overrideWithValue(playbackHandler),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('desktopPlayerFavoriteButton')),
    );
    await tester.pump();

    expect(playbackHandler.toggleLikeCalls, 0);
    expect(find.text('Not available for remote tracks.'), findsOneWidget);
    final semantics = tester.ensureSemantics();
    expect(
      tester
          .getSemantics(
            find.byKey(const ValueKey<String>('desktopPlayerFavoriteButton')),
          )
          .flagsCollection
          .isEnabled,
      isNot(Tristate.isTrue),
    );
    semantics.dispose();
  });

  testWidgets('mobile mini player like on a remote track is disabled', (
    tester,
  ) async {
    final playbackHandler = SnRecordingLikePlaybackHandler();
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(
          playback: snActivePlayback.copyWith(
            currentSongId: 'ext-deezer-song-1',
          ),
        ),
        audioHandlerProvider.overrideWithValue(playbackHandler),
      ],
    );
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final like = find.byTooltip('Like unavailable for remote songs');
    expect(like, findsOneWidget);
    expect(
      tester.getSemantics(like).flagsCollection.isEnabled,
      isNot(Tristate.isTrue),
    );
    await tester.tap(like);
    await tester.pump();

    expect(playbackHandler.toggleLikeCalls, 0);
    expect(find.text('Not available for remote tracks.'), findsOneWidget);
    semantics.dispose();
  });

  const flaggedSong = SongsTableData(
    id: 'pl-deezer-1',
    title: 'Flagged',
    isProvisional: true,
    isExternal: true,
  );

  testWidgets('desktop like on a flagged external song is refused', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(887, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final playbackHandler = SnRecordingLikePlaybackHandler();
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(
          desktopRuntime: true,
          playback: snActivePlayback.copyWith(currentSongId: 'pl-deezer-1'),
        ),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(flaggedSong),
        ),
        audioHandlerProvider.overrideWithValue(playbackHandler),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('desktopPlayerFavoriteButton')),
    );
    await tester.pump();

    expect(playbackHandler.toggleLikeCalls, 0);
    expect(find.text('Not available for remote tracks.'), findsOneWidget);
  });

  testWidgets('the queue plays a dragEnd as it opens and as it starts to '
      'close (S2b)', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final spy = HapticsSpy.install(tester);

    await tester.tap(find.byKey(const ValueKey('desktopQueueButton')));
    await tester.pump();
    expect(await spy.take(tester), ['dragEnd'], reason: 'open');
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isTrue);

    // S4: below 1200 the panel has no exit animation; the scrim tap closes it
    // at once and plays its one dragEnd there (1280 would dock, no route).
    await tester.tapAt(const Offset(360, 40));
    await tester.pump();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(await spy.take(tester), ['dragEnd'], reason: 'scrim');
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(await spy.take(tester), isEmpty, reason: 'one per close');

    container.read(playerOverlayStackProvider.notifier).showQueueOnly();
    await tester.pumpAndSettle();
    await spy.take(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(await spy.take(tester), ['dragEnd'], reason: 'Back');
  });

  testWidgets('Back and Esc each close the queue panel with one dragEnd '
      '(S2b, S4)', (tester) async {
    // The exit animation this test once interrupted is gone below 1200
    // (S4); what stays is exactly one haptic per close, whichever path.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(desktopRuntime: true),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    // Installed before the first tap, see the test above.
    final spy = HapticsSpy.install(tester);
    await tester.tap(find.byKey(const ValueKey('desktopQueueButton')));
    await tester.pumpAndSettle();
    await spy.take(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(await spy.take(tester), ['dragEnd'], reason: 'Back');

    await tester.tap(find.byKey(const ValueKey('desktopQueueButton')));
    await tester.pumpAndSettle();
    await spy.take(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(container.read(queueOverlayVisibleProvider), isFalse);
    expect(await spy.take(tester), ['dragEnd'], reason: 'Esc');
  });

  testWidgets('the mini player swipe is a Player Gesture', (tester) async {
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(),
        audioHandlerProvider.overrideWithValue(InertPlaybackHandler()),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    final spy = HapticsSpy.install(tester);
    final strip = find
        .byWidgetPredicate(
          (w) => w is GestureDetector && w.onHorizontalDragEnd != null,
        )
        .first;
    Future<void> swipe() async {
      await tester.fling(strip, const Offset(-300, 0), 1500);
      await tester.pump();
    }

    await swipe();
    expect(await spy.take(tester), ['firm'], reason: 'swipe, category on');

    NavisHaptics.prefs = HapticsPrefs.fromColumns(
      true,
      HapticCategory.playerGestures.bit,
    );
    await swipe();
    expect(await spy.take(tester), isEmpty, reason: 'swipe, category off');

    NavisHaptics.prefs = HapticsPrefs.fromColumns(
      true,
      HapticCategory.playbackButtons.bit,
    );
    await swipe();
    expect(await spy.take(tester), ['firm'], reason: 'swipe, other cat off');
    // #428: give real time, as CI did, so a provider that failed on a missing
    // plugin would leave a Riverpod retry timer pending at the end.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    await tester.pump();
  });

  group('touch rail is 80 px and ignores the navbar style (S1a)', () {
    final region = find.byKey(const ValueKey<String>('touchRailRegion'));
    final allSections = <Override>[
      showLikedPageProvider.overrideWithValue(true),
      showArtistsPageProvider.overrideWithValue(true),
      showGenresPageProvider.overrideWithValue(true),
      showPlaylistsPageProvider.overrideWithValue(true),
      showRadioPageProvider.overrideWithValue(true),
    ];

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      String? style,
      bool desktopRuntime = false,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: desktopRuntime),
          if (style != null)
            desktopNavbarStyleProvider.overrideWithValue(style),
          ...allSections,
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    const railSizes = <Size>[
      Size(1032, 1376),
      Size(1376, 1032),
      Size(1194, 834),
      Size(981, 1032),
      Size(841, 701),
    ];
    for (final size in railSizes) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: an 80 px '
          'labelled rail with Settings pinned to the bottom', (tester) async {
        await pump(tester, size);
        expect(tester.getSize(region).width, 80);
        final regionRect = tester.getRect(region);
        for (var i = 0; i < 4; i++) {
          final tile = find.byKey(ValueKey('railNavTile-$i'));
          expect(tile, findsOneWidget);
          expect(tester.getSize(tile), const Size(80, 64));
        }
        for (final label in const <String>[
          'Home',
          'Library',
          'Search',
          'Settings',
        ]) {
          expect(
            find.descendant(of: region, matching: find.text(label)),
            findsOneWidget,
            reason: label,
          );
        }
        expect(
          tester.getRect(find.byKey(const ValueKey('railNavTile-0'))).top,
          closeTo(regionRect.top + 28, 0.5),
        );
        expect(
          tester.getRect(find.byKey(const ValueKey('railNavTile-3'))).bottom,
          closeTo(regionRect.bottom - 28, 0.5),
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('selecting each tile switches the branch', (tester) async {
      await pump(tester, const Size(1032, 1376));
      for (final i in const <int>[1, 2, 3, 0]) {
        await tester.tap(find.byKey(ValueKey('railNavTile-$i')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      final handle = tester.ensureSemantics();
      expect(
        tester.getSemantics(find.byKey(const ValueKey('railNavTile-0'))),
        matchesSemantics(
          label: 'Home',
          isButton: true,
          isSelected: true,
          hasTapAction: true,
          hasSelectedState: true,
          hasEnabledState: false,
        ),
      );
      handle.dispose();
    });

    for (final size in const <Size>[Size(841, 701), Size(1032, 1376)]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: 2.0x text '
          'does not overflow the 80 px rail', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pump(tester, size);
        expect(tester.getSize(region).width, 80);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }

    for (final style in <String?>['icons', 'comfortable', 'compact']) {
      testWidgets('a stored $style desktop style changes nothing on touch', (
        tester,
      ) async {
        await pump(tester, const Size(1032, 1376), style: style);
        expect(tester.getSize(region).width, 80);
        expect(
          find.descendant(of: region, matching: find.text('Home')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: region, matching: find.byType(NavisTooltip)),
          findsNothing,
        );
      });
    }

    for (final size in const <Size>[Size(1032, 1376), Size(1376, 1032)]) {
      testWidgets('${size.width.toInt()}x${size.height.toInt()}: Library '
          'sections are page tabs, not rail sub-links', (tester) async {
        final container = await pump(tester, size);
        await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
        await tester.pumpAndSettle();
        expect(
          find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'railLibrarySection-',
                ),
          ),
          findsNothing,
        );
        expect(find.byType(TabBar), findsNothing);
        final before = container.read(librarySectionProvider);
        await tester.tap(
          find.byKey(const ValueKey<String>('libraryPagePickerButton')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey<String>('libraryPagePickerRow-liked')),
        );
        await tester.pumpAndSettle();
        expect(container.read(librarySectionProvider), isNot(before));
        expect(container.read(librarySectionProvider), LibrarySection.liked);
      });
    }

    testWidgets('phone portrait keeps the bottom navigation', (tester) async {
      await pump(tester, const Size(412, 915), style: 'icons');
      expect(region, findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
    });

    for (final style in <String?>[null, 'comfortable', 'icons']) {
      testWidgets('compact-wide landscape phone ignores the style ($style)', (
        tester,
      ) async {
        await pump(tester, const Size(915, 412), style: style);
        expect(tester.getSize(region).width, inInclusiveRange(57.2, 75.4));
      });

      testWidgets('a phone-form-factor standard rail keeps its own width '
          '($style)', (tester) async {
        await pump(tester, const Size(900, 500), style: style);
        expect(tester.getSize(region).width, closeTo(198, 0.01));
        expect(find.text('Home'), findsWidgets);
        // S3a pin: the phone tall-landscape _RailSidebar (non-desktop branch)
        // keeps its 52 px tiles and 16 sp labels, whatever the desktop style.
        expect(
          tester.getSize(find.byKey(const ValueKey('railNavTile-0'))).height,
          52,
        );
        expect(
          tester
              .widget<Text>(
                find
                    .descendant(
                      of: find.byKey(const ValueKey('railNavTile-0')),
                      matching: find.text('Home'),
                    )
                    .first,
              )
              .style
              ?.fontSize,
          16,
        );
      });
    }

    testWidgets('desktop keeps forcing icons below 1100 px', (tester) async {
      final region = find.byKey(const ValueKey('desktopSidebarRegion'));
      await pump(
        tester,
        const Size(900, 800),
        style: 'comfortable',
        desktopRuntime: true,
      );
      expect(tester.getSize(region).width, 72);
      tester.view.physicalSize = const Size(1050, 800);
      await tester.pumpAndSettle();
      expect(tester.getSize(region).width, 72);
    });

    testWidgets('resizing across 840 swaps the rail and the bottom bar', (
      tester,
    ) async {
      await pump(tester, const Size(841, 701));
      expect(region, findsOneWidget);
      tester.view.physicalSize = const Size(839, 701);
      await tester.pumpAndSettle();
      expect(region, findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
    });
  });

  group('tablet rail bottom mini player (P1.1)', () {
    const strip = ValueKey<String>('railBottomMiniPlayer');
    const fade = ValueKey<String>('railBottomMiniPlayerFade');
    const swipeSemantics = ValueKey<String>('miniPlayerSwipeSemantics');
    const radioPlayback = PlaybackSnapshot(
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
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      PlaybackSnapshot playback = snActivePlayback,
    }) async {
      setAdaptiveTestViewport(tester, size);
      // Docked is no longer a stored choice (1.6); the strip is pinned
      // in memory. The Floating card has its own group below (S2c phase 2).
      final container = snCreateContainerWithDatabase(
        overrides: [
          ...snAuthenticatedShellOverrides(playback: playback),
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                miniPlayerStyle: 'docked',
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    for (final size in const <Size>[
      Size(1032, 1376),
      Size(1376, 1032),
      Size(1194, 834),
      Size(1133, 744),
      Size(981, 1032),
    ]) {
      testWidgets('radio without art uses the quiet no-cover tile', (
        tester,
      ) async {
        await pump(tester, const Size(900, 700), playback: radioPlayback);
        final art = find.byWidgetPredicate(
          (w) => w is CoverArtImage && w.placeholderIcon == Icons.radio,
        );
        expect(art, findsWidgets);
        for (final tile in tester.widgetList<CoverArtImage>(art)) {
          expect(tile.coverArtId, isNull);
        }
      });

      testWidgets('${size.width.toInt()}x${size.height.toInt()}: the strip '
          'sits at the bottom of the content pane, not in the rail', (
        tester,
      ) async {
        await pump(tester, size);

        expect(find.byKey(const ValueKey('railMiniPlayer')), findsNothing);
        expect(find.byKey(strip), findsOneWidget);
        final rect = tester.getRect(find.byKey(strip));
        final railTile = tester.getRect(
          find.byKey(const ValueKey('railNavTile-0')),
        );
        expect(rect.left, greaterThanOrEqualTo(railTile.right));
        expect(rect.right, size.width);
        expect(rect.bottom, size.height);
        expect(rect.height, 64);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets(
      'the collapsed Now Playing is off screen with its tickers stopped',
      (tester) async {
        final container = await pump(tester, const Size(1194, 834));
        bool tickers() =>
            TickerMode.of(tester.element(find.byType(NowPlayingScreen)));
        Offset slide() =>
            tester.widget<AnimatedSlide>(find.byType(AnimatedSlide)).offset;
        expect(tickers(), isFalse);
        expect(slide(), const Offset(0, 1));

        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        expect(tickers(), isTrue);
        expect(slide(), Offset.zero);

        container.read(playerOverlayStackProvider.notifier).collapse();
        await tester.pumpAndSettle();
        expect(tickers(), isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('tapping the title opens Now Playing', (tester) async {
      final container = await pump(tester, const Size(1032, 1376));
      final rect = tester.getRect(find.byKey(strip));
      await tester.tapAt(rect.centerLeft + const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testWidgets('a swipe up on the strip opens Now Playing', (tester) async {
      final container = await pump(tester, const Size(1032, 1376));
      final rect = tester.getRect(find.byKey(strip));
      await tester.dragFrom(
        rect.centerLeft + const Offset(120, 0),
        const Offset(0, -90),
      );
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testWidgets('the strip is hidden and inert while Now Playing is open', (
      tester,
    ) async {
      final container = await pump(tester, const Size(1032, 1376));
      double opacity() =>
          tester.widget<AnimatedOpacity>(find.byKey(fade)).opacity;
      bool ignoring() => tester
          .widget<IgnorePointer>(
            find
                .ancestor(
                  of: find.byKey(strip),
                  matching: find.byType(IgnorePointer),
                )
                .first,
          )
          .ignoring;
      expect(opacity(), 1);
      expect(ignoring(), isFalse);

      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      expect(opacity(), 0);
      expect(ignoring(), isTrue);

      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      expect(opacity(), 1);
      expect(ignoring(), isFalse);
      expect(container.read(playerSheetExpandedProvider), isFalse);
    });

    testWidgets('Escape closes Now Playing and the strip returns', (
      tester,
    ) async {
      final container = await pump(tester, const Size(1032, 1376));
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isFalse);
      expect(tester.widget<AnimatedOpacity>(find.byKey(fade)).opacity, 1);
    });

    // The full app only has an English locale, so a right-to-left shell cannot
    // be pumped (same limit as foldable_layouts_test); the strip is a plain
    // Column child of the pane, which the Row places by text direction.

    testWidgets('resizing across 840 keeps exactly one strip', (tester) async {
      await pump(tester, const Size(900, 1000));
      expect(find.byKey(swipeSemantics), findsOneWidget);
      for (final size in const <Size>[Size(800, 1000), Size(900, 1000)]) {
        tester.view.physicalSize = size;
        await tester.pump();
        expect(find.byKey(swipeSemantics), findsOneWidget, reason: '$size');
        await tester.pumpAndSettle();
        expect(find.byKey(swipeSemantics), findsOneWidget, reason: '$size');
      }
      expect(find.byKey(strip), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('without playback there is no strip and no reserve', (
      tester,
    ) async {
      await pump(
        tester,
        const Size(1032, 1376),
        playback: const PlaybackSnapshot.idle(),
      );
      expect(find.byKey(strip), findsNothing);
      expect(find.byKey(swipeSemantics), findsNothing);
      expect(find.byKey(const ValueKey('railMiniPlayer')), findsNothing);
    });

    testWidgets('radio shows the strip without skip buttons', (tester) async {
      await pump(tester, const Size(1032, 1376), playback: radioPlayback);
      expect(find.byKey(strip), findsOneWidget);
      // Now Playing is mounted below the fold; look inside the strip only.
      Finder inStrip(String tip) =>
          find.descendant(of: find.byKey(strip), matching: find.byTooltip(tip));
      expect(inStrip('Previous'), findsNothing);
      expect(inStrip('Skip to Next'), findsNothing);
      expect(inStrip('Stop Radio'), findsOneWidget);
    });

    /// Opens Library, scrolls its page to the end and returns the page rect.
    Future<Rect> scrolledPageRect(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('railNavTile-3')));
      await tester.pumpAndSettle();
      ScrollableState? page;
      for (final state in tester.stateList<ScrollableState>(
        find.byType(Scrollable),
      )) {
        if (state.position.axis == Axis.vertical &&
            (page == null ||
                state.position.maxScrollExtent >
                    page.position.maxScrollExtent)) {
          page = state;
        }
      }
      page!.position.jumpTo(page.position.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 500));
      return tester.getRect(find.byElementPredicate((e) => e == page!.context));
    }

    for (final size in const <Size>[Size(1032, 1376), Size(1194, 834)]) {
      for (final scale in const <double>[1.6, 2]) {
        testWidgets('${size.width.toInt()}x${size.height.toInt()} at '
            '${scale}x text: the strip grows and the page stays above it', (
          tester,
        ) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pump(tester, size);

          expect(tester.takeException(), isNull);
          final rect = tester.getRect(find.byKey(strip));
          expect(rect.bottom, size.height);
          expect(rect.height, greaterThanOrEqualTo(64));
          final pageRect = await scrolledPageRect(tester);
          expect(pageRect.bottom, lessThanOrEqualTo(rect.top));
          expect(tester.takeException(), isNull);
          // Some pages hold a short timer (probes, reveal tint).
          await tester.pump(const Duration(seconds: 10));
        });
      }
    }

    testWidgets('the page ends above the strip', (tester) async {
      await pump(tester, const Size(1032, 1376));
      final pageRect = await scrolledPageRect(tester);
      expect(
        pageRect.bottom,
        lessThanOrEqualTo(tester.getRect(find.byKey(strip)).top),
      );
    });
  });

  group('rail dock card (S2c phase 2)', () {
    const fade = ValueKey<String>('railBottomMiniPlayerFade');
    const veil = ValueKey<String>('dockScrollUnderVeil');
    final card = find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics'));

    Future<ProviderContainer> pump(
      WidgetTester tester,
      Size size, {
      String style = 'floating',
      PlaybackSnapshot playback = snActivePlayback,
    }) async {
      setAdaptiveTestViewport(tester, size);
      final container = snCreateContainerWithDatabase(
        overrides: [
          ...snAuthenticatedShellOverrides(playback: playback),
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                miniPlayerStyle: style,
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    for (final size in const <Size>[
      Size(1194, 834),
      Size(1376, 1032),
      Size(1024, 768),
      Size(1032, 1376),
    ]) {
      final tag = '${size.width.toInt()}x${size.height.toInt()}';
      testWidgets('$tag: card centred in its pane, at most 760, 16 above '
          'the bottom; page reads the slot; veil is the slot tall', (
        tester,
      ) async {
        await pump(tester, size);
        expect(tester.takeException(), isNull);
        final pane = tester.getRect(find.byKey(fade));
        final rect = tester.getRect(card);
        expect(rect.width, closeTo(math.min(pane.width - 48, 760.0), 0.01));
        expect(rect.width, lessThanOrEqualTo(760));
        expect(rect.center.dx, closeTo(pane.center.dx, 0.01));
        expect(rect.height, 72);
        expect(size.height - rect.bottom, 16);
        expect(pane.left, greaterThan(0), reason: 'the rail owns the left');
        expect(snPageInset(tester), 92);
        expect(tester.getSize(find.byKey(veil)).height, 92);
        expect(tester.getRect(find.byKey(veil)).bottom, size.height);
        // SM2 P2: the halo hugs the rail pane's card.
        expect(
          tester.getRect(find.byKey(const ValueKey<String>('dockHalo'))),
          tester.getRect(find.byType(MiniDockCard).first),
        );
      });
    }

    testWidgets('docked 1194x834: the flat strip, no veil, no page inset', (
      tester,
    ) async {
      await pump(tester, const Size(1194, 834), style: 'docked');
      expect(find.byType(MiniDockCard), findsNothing);
      expect(find.byKey(veil), findsNothing);
      expect(snPageInset(tester), 0);
      expect(tester.getSize(find.byKey(fade)).height, 64);
    });

    testWidgets('no playback: no card, no veil, no inset', (tester) async {
      await pump(
        tester,
        const Size(1194, 834),
        playback: const PlaybackSnapshot.idle(),
      );
      expect(card, findsNothing);
      expect(find.byKey(veil), findsNothing);
      expect(snPageInset(tester), 0);
    });

    testWidgets('Now Playing open: the card is invisible, inert and out of '
        'semantics and focus', (tester) async {
      final container = await pump(tester, const Size(1194, 834));
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedOpacity>(find.byKey(fade)).opacity, 0);
      Finder above<T extends Widget>() =>
          find.ancestor(of: card, matching: find.byType(T));
      expect(
        tester
            .widgetList<IgnorePointer>(above<IgnorePointer>())
            .any((w) => w.ignoring),
        isTrue,
      );
      expect(
        tester
            .widgetList<ExcludeFocus>(above<ExcludeFocus>())
            .any((w) => w.excluding),
        isTrue,
      );
      expect(
        tester
            .widgetList<ExcludeSemantics>(above<ExcludeSemantics>())
            .any((w) => w.excluding),
        isTrue,
      );
      // The veil fades with the card (the page needs no dock under Now Playing).
      expect(
        tester
            .widgetList<AnimatedOpacity>(
              find.ancestor(
                of: find.byKey(veil),
                matching: find.byType(AnimatedOpacity),
              ),
            )
            .first
            .opacity,
        0,
      );
    });

    for (final reduce in [true, false]) {
      testWidgets('fade follows the 200 ms rail fade (reduce motion $reduce)', (
        tester,
      ) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(disableAnimations: reduce);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        await pump(tester, const Size(1194, 834));
        final w = tester.widget<AnimatedOpacity>(find.byKey(fade));
        expect(
          w.duration,
          reduce ? Duration.zero : const Duration(milliseconds: 200),
        );
      });
    }

    testWidgets('tap and swipe up on the card open Now Playing', (
      tester,
    ) async {
      final container = await pump(tester, const Size(1194, 834));
      final rect = tester.getRect(card);
      await tester.tapAt(rect.centerLeft + const Offset(120, 0));
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isTrue);
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      await tester.dragFrom(
        rect.centerLeft + const Offset(120, 0),
        const Offset(0, -90),
      );
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testWidgets('the side gaps beside the card are dead: taps and drags '
        'neither expand nor reach the page', (tester) async {
      final container = await pump(tester, const Size(1194, 834));
      final rect = tester.getRect(card);
      final gap = Offset(rect.left - 12, rect.center.dy);
      await tester.tapAt(gap);
      await tester.pumpAndSettle();
      await tester.dragFrom(gap, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(container.read(playerSheetExpandedProvider), isFalse);
      for (final state in tester.stateList<ScrollableState>(
        find.byType(Scrollable),
      )) {
        if (state.position.axis == Axis.vertical) {
          expect(state.position.pixels, 0);
        }
      }
    });

    testWidgets('Floating -> Docked -> Floating keeps the pushed route and '
        'the scroll offset', (tester) async {
      final container = await pump(tester, const Size(1194, 834));
      final router = container.read(appRouterProvider);
      await tester.tap(find.byKey(const ValueKey('railNavTile-3')));
      await tester.pumpAndSettle();
      ScrollableState? page;
      for (final state in tester.stateList<ScrollableState>(
        find.byType(Scrollable),
      )) {
        if (state.position.axis == Axis.vertical &&
            (page == null ||
                state.position.maxScrollExtent >
                    page.position.maxScrollExtent)) {
          page = state;
        }
      }
      page!.position.jumpTo(page.position.maxScrollExtent / 2);
      await tester.pump(const Duration(milliseconds: 500));
      final offset = page.position.pixels;
      expect(offset, greaterThan(0));
      final location = router.routerDelegate.currentConfiguration.uri;
      final dao = container.read(navisDatabaseProvider).appSettingsDao;
      for (final style in const ['docked', 'floating']) {
        await dao.updateMiniPlayerStyle(style);
        await tester.pumpAndSettle();
        expect(page.mounted, isTrue, reason: 'page state survives $style');
        expect(page.position.pixels, offset);
        expect(router.routerDelegate.currentConfiguration.uri, location);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('Floating -> Docked keeps a pushed detail route', (
      tester,
    ) async {
      final container = await pump(tester, const Size(1194, 834));
      final router = container.read(appRouterProvider);
      router.go(AppRoutes.settings);
      await tester.pumpAndSettle();
      unawaited(router.push('/settings/cache'));
      await tester.pumpAndSettle();
      final location = router.routerDelegate.currentConfiguration.uri;
      expect(router.canPop(), isTrue);
      final dao = container.read(navisDatabaseProvider).appSettingsDao;
      for (final style in const ['docked', 'floating']) {
        await dao.updateMiniPlayerStyle(style);
        await tester.pumpAndSettle();
        expect(router.routerDelegate.currentConfiguration.uri, location);
        expect(router.canPop(), isTrue, reason: style);
      }
    });
  });

  group('tablet rail queue panel (P2.5)', () {
    const panelKey = ValueKey<String>('queueOverlayTranslation');
    const strip = ValueKey<String>('railBottomMiniPlayer');
    const fade = ValueKey<String>('railBottomMiniPlayerFade');

    // N2a: at 2.0x text the 480 px Classic column overflows the title, whose
    // marquee never stops, so pumpAndSettle would time out; pump a fixed time.
    Future<void> settle(WidgetTester tester, {double? textScale}) async {
      if ((textScale ?? 1) > 1.5) {
        await tester.pump(const Duration(seconds: 2));
      } else {
        await tester.pumpAndSettle();
      }
    }

    Future<ProviderContainer> openQueue(
      WidgetTester tester,
      Size size, {
      double bottomInset = 0,
      double gestureInset = 0,
      double topInset = 0,
      bool showQueue = true,
      TextDirection? direction,
      double? textScale,
      LyricsList lyrics = const LyricsList(),
      List<Override> extra = const <Override>[],
    }) async {
      setAdaptiveTestViewport(tester, size);
      if (gestureInset > 0) {
        tester.view.systemGestureInsets = FakeViewPadding(bottom: gestureInset);
        addTearDown(tester.view.resetSystemGestureInsets);
      }
      if (bottomInset > 0 || topInset > 0) {
        tester.view.padding = FakeViewPadding(
          top: topInset,
          bottom: bottomInset,
        );
        tester.view.viewPadding = FakeViewPadding(
          top: topInset,
          bottom: bottomInset,
        );
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
      }
      if (textScale != null) {
        tester.platformDispatcher.textScaleFactorTestValue = textScale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      }
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(lyrics: lyrics),
          ...extra,
        ],
      );
      await snPinClassicNowPlaying(container);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: direction == null
              ? testNavisApp
              : NavisApp(
                  splashFactory: NoSplash.splashFactory,
                  debugTextDirection: direction,
                ),
        ),
      );
      await tester.pumpAndSettle();
      container.read(playerOverlayStackProvider.notifier).expand();
      await settle(tester, textScale: textScale);
      if (showQueue) {
        container.read(playerOverlayStackProvider.notifier).showQueue();
        await settle(tester, textScale: textScale);
        expect(container.read(queueOverlayVisibleProvider), isTrue);
      }
      return container;
    }

    void expectFloatingPanel(
      WidgetTester tester,
      Size size, {
      double bottomInset = 0,
    }) {
      final panel = tester.getRect(find.byKey(panelKey));
      final railTile = tester.getRect(
        find.byKey(const ValueKey('railNavTile-0')),
      );
      expect(panel.width, inInclusiveRange(320, 560));
      expect(panel.right, size.width - 12, reason: 'right-aligned in pane');
      expect(panel.left, greaterThanOrEqualTo(railTile.right));
      expect(panel.bottom, lessThanOrEqualTo(size.height - bottomInset - 12));
      // The strip is faded and inert under Now Playing, which the queue
      // opens over, so the panel never covers a live strip.
      expect(tester.widget<AnimatedOpacity>(find.byKey(fade)).opacity, 0);
      expect(
        tester.getRect(find.byKey(strip)).bottom,
        lessThanOrEqualTo(size.height - bottomInset),
      );
      // N0: Now Playing (and the queue over it) is a window-level page, so
      // the rail is covered and inert; the panel is clear of it by position.
      expect(
        find.byKey(const ValueKey('railNavTile-0')).hitTestable(),
        findsNothing,
      );
    }

    // S4 flip: 1376x1032 is a side-panel size now (see 'side panel (S4)
    // touch' below); only the portrait 1032x1376 keeps the floating panel.
    for (final size in const <Size>[Size(1032, 1376)]) {
      testWidgets(
        '${size.width.toInt()}x${size.height.toInt()} iOS: a floating panel '
        'right-aligned in the pane, above the safe area',
        (tester) async {
          await openQueue(tester, size, bottomInset: 34);
          expectFloatingPanel(tester, size, bottomInset: 34);
          expect(
            tester.getSize(find.byType(QueueSheet)).height,
            lessThan(size.height * 0.8),
          );
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      );
    }

    testWidgets('1032x1376 Android: the same floating panel', (tester) async {
      await openQueue(tester, const Size(1032, 1376));
      expectFloatingPanel(tester, const Size(1032, 1376));
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    // Q1: through the real overlay, so a shell that zeroed the insets above
    // the sheet would fail here even though a bare QueueSheet passes.
    testWidgets('phone queue bar (Q1): 390x844 clears the gesture inset', (
      tester,
    ) async {
      await openQueue(
        tester,
        const Size(390, 844),
        bottomInset: 24,
        gestureInset: 32,
      );
      final bar = tester.getRect(find.byKey(const ValueKey('queueBottomBar')));
      expect(bar.bottom, 844, reason: 'the bar runs under the gesture bar');
      for (final key in const ['queueBarSave', 'queueBarClear']) {
        expect(
          tester.getRect(find.byKey(ValueKey(key))).bottom,
          lessThanOrEqualTo(844 - 32 - 12),
          reason: key,
        );
      }
      expect(
        tester.getRect(find.byKey(const ValueKey('queueShuffleToggle'))).bottom,
        lessThanOrEqualTo(844 - 32 - 12),
      );
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('phone queue bar (Q1): 3-button navigation, viewPadding 48', (
      tester,
    ) async {
      await openQueue(tester, const Size(390, 844), bottomInset: 48);
      expect(
        tester.getRect(find.byKey(const ValueKey('queueBarClear'))).bottom,
        lessThanOrEqualTo(844 - 48 - 12),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('tablet queue sheet (Q1) keeps the header actions and pads '
        'its list by the inset', (tester) async {
      await openQueue(
        tester,
        const Size(834, 1194),
        bottomInset: 24,
        gestureInset: 32,
      );
      expect(find.byKey(const ValueKey('queueBottomBar')), findsNothing);
      expect(
        tester
            .widget<ReorderableListView>(find.byType(ReorderableListView))
            .padding,
        const EdgeInsets.only(bottom: 80 + 32),
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('834x1194 bottom navigation keeps the full-width sheet', (
      tester,
    ) async {
      await openQueue(tester, const Size(834, 1194));
      expect(find.byType(NavigationRail), findsNothing);
      expect(tester.getRect(find.byKey(panelKey)).width, 834);
    });

    testWidgets('the narrowest rail pane (761 beside the 80 rail) floats', (
      tester,
    ) async {
      await openQueue(tester, const Size(841, 701));
      expect(find.byKey(const ValueKey('railNavTile-0')), findsOneWidget);
      expectFloatingPanel(tester, const Size(841, 701));
    });

    testWidgets('tapping the scrim outside the panel closes the queue', (
      tester,
    ) async {
      final container = await openQueue(tester, const Size(1032, 1376));
      final panel = tester.getRect(find.byKey(panelKey));
      await tester.tapAt(Offset(panel.left - 40, panel.top + 20));
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testWidgets('Escape closes the queue and leaves Now Playing open', (
      tester,
    ) async {
      final container = await openQueue(tester, const Size(1032, 1376));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testWidgets('the panel sits above Now Playing opened from the rail', (
      tester,
    ) async {
      final container = await openQueue(tester, const Size(1032, 1376));
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(find.byType(QueueSheet).hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(container.read(playerSheetExpandedProvider), isTrue);
    });

    testWidgets(
      'grip reorder inside the panel moves the item and keeps it open',
      (tester) async {
        final calls = <(int, int)>[];
        final container = await openQueue(
          tester,
          const Size(1032, 1376),
          extra: <Override>[
            // Known songs, so the rows are real track rows.
            songByIdProvider.overrideWith(
              (ref, songId) => Stream.value(
                SongsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: songId,
                  title: 'Track $songId',
                  albumId: 'album',
                  artistName: 'Artist',
                  albumName: 'Album',
                  duration: 180,
                ),
              ),
            ),
            reorderQueueProvider.overrideWithValue((a, b) async {
              calls.add((a, b));
            }),
          ],
        );
        final rows = find.descendant(
          of: find.byType(QueueSheet),
          matching: find.byIcon(Icons.drag_indicator_rounded),
        );
        expect(rows, findsNWidgets(2));
        final start = tester.getCenter(rows.at(0));
        final g = await tester.startGesture(start);
        // The touch grip takes a short hold before it drags.
        await tester.pump(const Duration(milliseconds: 200));
        for (var i = 1; i <= 10; i++) {
          await g.moveTo(start + Offset(0, 90.0 * i / 10));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await g.up();
        await tester.pumpAndSettle();
        expect(calls, isNotEmpty);
        expect(container.read(queueOverlayVisibleProvider), isTrue);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('Now Playing keeps its tickers behind the floating panel', (
      tester,
    ) async {
      await openQueue(tester, const Size(1032, 1376));
      expect(
        TickerMode.of(tester.element(find.byType(NowPlayingScreen))),
        isTrue,
      );
    });

    testWidgets(
      'a pane resize during a reorder keeps drag-to-dismiss working',
      (tester) async {
        final container = await openQueue(
          tester,
          const Size(1032, 1376),
          extra: <Override>[
            reorderQueueProvider.overrideWithValue((a, b) async {}),
            // Known songs, so the rows are real track rows.
            songByIdProvider.overrideWith(
              (ref, songId) => Stream.value(
                SongsTableData(
                  isProvisional: false,
                  isExternal: false,
                  id: songId,
                  title: 'Track $songId',
                  albumId: 'album',
                  artistName: 'Artist',
                  albumName: 'Album',
                  duration: 180,
                ),
              ),
            ),
            desktopNavbarStyleProvider.overrideWithValue('comfortable'),
          ],
        );
        final rows = find.descendant(
          of: find.byType(QueueSheet),
          matching: find.byIcon(Icons.drag_indicator_rounded),
        );
        final start = tester.getCenter(rows.at(0));
        final g = await tester.startGesture(start);
        // The touch grip takes a short hold before it drags.
        await tester.pump(const Duration(milliseconds: 200));
        await g.moveTo(start + const Offset(0, 30));
        await tester.pump(const Duration(milliseconds: 16));
        // The 581 pane switches the floating panel to the fullscreen queue.
        setAdaptiveTestViewport(tester, const Size(841, 701));
        await tester.pumpAndSettle();
        await g.up();
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        final sheet = tester.getRect(find.byKey(panelKey));
        await tester.flingFrom(
          sheet.topCenter + const Offset(0, 24),
          const Offset(0, 400),
          1500,
        );
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('a downward flick on the first grip keeps the panel open', (
      tester,
    ) async {
      final calls = <(int, int)>[];
      final container = await openQueue(
        tester,
        const Size(1032, 1376),
        extra: <Override>[
          songByIdProvider.overrideWith(
            (ref, songId) => Stream.value(
              SongsTableData(
                isProvisional: false,
                isExternal: false,
                id: songId,
                title: 'Track $songId',
                albumId: 'album',
                artistName: 'Artist',
                albumName: 'Album',
                duration: 180,
              ),
            ),
          ),
          reorderQueueProvider.overrideWithValue((a, b) async {
            calls.add((a, b));
          }),
        ],
      );
      await tester.fling(
        find
            .descendant(
              of: find.byType(QueueSheet),
              matching: find.byIcon(Icons.drag_indicator_rounded),
            )
            .first,
        const Offset(0, 500),
        2000,
      );
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      expect(calls, isEmpty);
    });

    testWidgets('a downward drag at the list top dismisses the panel', (
      tester,
    ) async {
      final container = await openQueue(tester, const Size(1032, 1376));
      final panel = tester.getRect(find.byKey(panelKey));
      await tester.flingFrom(
        panel.topCenter + const Offset(0, 24),
        const Offset(0, 400),
        1500,
      );
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
    });

    // S4 phase 3: at W >= 1200 and landscape-ish (touchSidePanelFits) the
    // queue docks as a 400 px Queue . Info panel beside a full-window Now
    // Playing; everything else keeps the floating panel.
    group('side panel (S4) touch', () {
      final panel = find.byKey(const ValueKey<String>('sidePanel'));
      final nowPlaying = find.byType(NowPlayingScreen);
      Finder byKey(String key) => find.byKey(ValueKey<String>(key));

      for (final size in const <Size>[Size(1280, 800), Size(1376, 1032)]) {
        testWidgets(
          '(a) ${size.width.toInt()}x${size.height.toInt()}: a 400 px panel '
          'beside Now Playing, full height, rail still covered',
          (tester) async {
            await openQueue(tester, size);
            final rect = tester.getRect(panel);
            expect(rect.width, 400);
            expect(rect.right, size.width);
            expect(rect.top, 0);
            expect(rect.bottom, size.height);
            expect(tester.getRect(nowPlaying).right, size.width - 400);
            expect(find.byKey(panelKey), findsNothing);
            expect(
              find.byKey(const ValueKey('railNavTile-0')).hitTestable(),
              findsNothing,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }

      // Flip of the old 'iOS: a floating panel' loop: 1376x1032 now docks.
      testWidgets('(a) 1376x1032 iOS: the panel stays clear of the insets', (
        tester,
      ) async {
        await openQueue(tester, const Size(1376, 1032), bottomInset: 34);
        expect(tester.getRect(panel).width, 400);
        expect(
          tester.getRect(find.byType(QueueSheet)).bottom,
          lessThanOrEqualTo(1032 - 34),
        );
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

      testWidgets('(b) opening and closing never remounts Now Playing', (
        tester,
      ) async {
        final container = await openQueue(
          tester,
          const Size(1376, 1032),
          showQueue: false,
        );
        final before = tester.state(nowPlaying);
        container.read(playerOverlayStackProvider.notifier).showQueue();
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);
        expect(tester.state(nowPlaying), same(before));
        container.read(playerOverlayStackProvider.notifier).hideQueue();
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        expect(tester.state(nowPlaying), same(before));
        expect(tester.getRect(nowPlaying).right, 1376);
      });

      testWidgets('(c) back and Escape close the panel, Now Playing stays '
          'open at full width', (tester) async {
        final container = await openQueue(tester, const Size(1280, 800));
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(panel, findsNothing);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(tester.getRect(nowPlaying).right, 1280);
        container.read(playerOverlayStackProvider.notifier).showQueue();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(tester.getRect(nowPlaying).right, 1280);
      });

      testWidgets('(c) the close button closes it; collapsing Now Playing '
          'takes it along', (tester) async {
        final container = await openQueue(tester, const Size(1280, 800));
        await tester.tap(byKey('sidePanelClose'));
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(panel, findsNothing);
        container.read(playerOverlayStackProvider.notifier).showQueue();
        await tester.pumpAndSettle();
        container.read(playerOverlayStackProvider.notifier).collapse();
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(panel, findsNothing);
      });

      testWidgets('(d) the split Now Playing queue button opens the panel, '
          'not the embedded right pane', (tester) async {
        await openQueue(tester, const Size(1376, 1032), showQueue: false);
        expect(panel, findsNothing);
        // N2a: the touch info grid is gone; the NP queue button opens it.
        await tester.tap(byKey('nowPlayingQueueAction'));
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);
        expect(byKey('right-pane-panel-queue'), findsNothing);
        expect(tester.getRect(panel).width, 400);
      });

      testWidgets('(d2) the NP queue button opens the Queue tab even when '
          'Info was the saved tab', (tester) async {
        final container = await openQueue(
          tester,
          const Size(1376, 1032),
          showQueue: false,
        );
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateDesktopSidePanel(tab: 'info');
        await tester.pumpAndSettle();
        // N2a: the touch info grid is gone; the NP queue button opens it.
        await tester.tap(byKey('nowPlayingQueueAction'));
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);
        expect(find.byType(QueueSheet), findsOneWidget);
        expect(find.byType(NowPlayingInfoSidePanel), findsNothing);
      });

      testWidgets('(d3) the info chip Queue line opens the Queue tab even '
          'when Info was the saved tab', (tester) async {
        final container = await openQueue(
          tester,
          const Size(1376, 1032),
          showQueue: false,
        );
        await container
            .read(navisDatabaseProvider)
            .appSettingsDao
            .updateDesktopSidePanel(tab: 'info');
        await tester.pumpAndSettle();
        final chip = byKey('nowPlayingInfoSwitcher');
        final queueLine = find.textContaining('Playing 1 of');
        for (var i = 0; i < 6 && queueLine.evaluate().isEmpty; i++) {
          await tester.tap(chip);
          await tester.pumpAndSettle();
        }
        await tester.longPress(queueLine);
        await tester.pumpAndSettle();
        expect(panel, findsOneWidget);
        expect(find.byType(QueueSheet), findsOneWidget);
        expect(find.byType(NowPlayingInfoSidePanel), findsNothing);
        expect(
          container.read(appSettingsProvider).value?.desktopSidePanelTab,
          'queue',
        );
      });

      testWidgets('(e) rotating floats the panel and back docks it, one Now '
          'Playing throughout', (tester) async {
        await openQueue(tester, const Size(1376, 1032));
        final state = tester.state(nowPlaying);
        expect(panel, findsOneWidget);
        setAdaptiveTestViewport(tester, const Size(1032, 1376));
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        expectFloatingPanel(tester, const Size(1032, 1376));
        expect(tester.state(nowPlaying), same(state));
        setAdaptiveTestViewport(tester, const Size(1376, 1032));
        await tester.pumpAndSettle();
        expect(tester.getRect(panel).width, 400);
        expect(find.byKey(panelKey), findsNothing);
        expect(tester.state(nowPlaying), same(state));
      });

      testWidgets('(f) the Info tab shows the grid; its Queue cell switches '
          'back to Queue', (tester) async {
        await openQueue(tester, const Size(1280, 800));
        expect(find.byType(QueueSheet), findsOneWidget);
        await tester.tap(byKey('sidePanelTab-info'));
        await tester.pumpAndSettle();
        expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
        expect(find.byType(QueueSheet), findsNothing);
        await tester.tap(
          find.descendant(
            of: find.byType(NowPlayingInfoSidePanel),
            matching: find.textContaining('Playing 1 of'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(QueueSheet), findsOneWidget);
        expect(find.byType(NowPlayingInfoSidePanel), findsNothing);
      });

      testWidgets('golden: tablet Queue panel 1280x800', (tester) async {
        await openQueue(tester, const Size(1280, 800));
        expect(panel, findsOneWidget);
        await expectLater(
          find.byKey(const ValueKey<String>('appShellScaffold')),
          matchesGoldenFile('goldens/tablet_side_panel_queue_1280x800.png'),
        );
        await tester.pump(const Duration(milliseconds: 201));
      });

      testWidgets('(g) RTL docks the panel on the left', (tester) async {
        await openQueue(
          tester,
          const Size(1280, 800),
          direction: TextDirection.rtl,
        );
        final rect = tester.getRect(panel);
        expect(rect.left, 0);
        expect(rect.width, 400);
        expect(tester.getRect(nowPlaying).left, 400);
        expect(tester.takeException(), isNull);
      });

      testWidgets('(h) the panel controls stay inside the safe area', (
        tester,
      ) async {
        await openQueue(
          tester,
          const Size(1280, 800),
          topInset: 24,
          bottomInset: 20,
        );
        expect(
          tester.getRect(byKey('sidePanelClose')).top,
          greaterThanOrEqualTo(24),
        );
        expect(
          tester.getRect(find.byType(QueueSheet)).bottom,
          lessThanOrEqualTo(800 - 20),
        );
        expect(tester.takeException(), isNull);
      });

      for (final size in const <Size>[Size(1194, 834), Size(1199, 800)]) {
        testWidgets(
          '(i) ${size.width.toInt()}x${size.height.toInt()} keeps the '
          'floating panel (no side panel below 1200)',
          (tester) async {
            await openQueue(tester, size);
            expect(panel, findsNothing);
            expectFloatingPanel(tester, size);
          },
        );
      }

      testWidgets('(j) text 2.0 at 400 px: no exception, tabs and close '
          'stay reachable, labels are not clipped', (tester) async {
        await openQueue(tester, const Size(1280, 800), textScale: 2);
        expect(tester.getRect(panel).width, 400);
        expectSidePanelLabelsUnclipped(tester);
        expect(byKey('sidePanelClose').hitTestable(), findsOneWidget);
        await tester.tap(byKey('sidePanelTab-info'));
        await settle(tester, textScale: 2);
        expect(tester.takeException(), isNull);
      });

      // N4 (T13): on a touch tablet Lyrics is a mode; its strip's Queue action
      // docks the same 400 px Queue . Info panel, and the mode falls to its
      // header form (no cover) beside it.
      group('touch lyrics mode (N4)', () {
        final strip = byKey('stageLyricsStrip');
        final pane = byKey('stageLyrics');
        final lyrics = LyricsList(
          structuredLyrics: <StructuredLyrics>[
            StructuredLyrics(
              synced: true,
              line: <LyricLine>[
                for (var i = 0; i < 60; i++)
                  LyricLine(start: i * 5000, value: 'Line $i'),
              ],
            ),
          ],
        );

        // Bounded: the title marquee never settles.
        Future<void> pumpFor(WidgetTester tester) async {
          for (var i = 0; i < 30; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        Future<ProviderContainer> openLyrics(
          WidgetTester tester,
          Size size,
          (double, double) insets,
        ) async {
          final container = await openQueue(
            tester,
            size,
            topInset: insets.$1,
            bottomInset: insets.$2,
            showQueue: false,
            lyrics: lyrics,
          );
          await tester.tap(byKey('nowPlayingLyricsAction'));
          await pumpFor(tester);
          expect(pane, findsOneWidget);
          expect(strip, findsOneWidget);
          return container;
        }

        // The rect after any FittedBox scale.
        Rect visual(WidgetTester t, Finder f) =>
            Rect.fromPoints(t.getTopLeft(f), t.getBottomRight(f));

        // Strip and title lie inside Now Playing less the insets; the strip
        // sits on the bottom inset edge.
        void expectNoClip(
          WidgetTester tester,
          Size size,
          (double, double) insets,
        ) {
          expect(tester.takeException(), isNull);
          final np = tester.getRect(nowPlaying);
          final limit = Rect.fromLTRB(
            np.left,
            insets.$1,
            np.right,
            size.height - insets.$2,
          ).inflate(0.5);
          expect(
            tester.getRect(strip).bottom,
            closeTo(size.height - insets.$2, 0.5),
          );
          expect(tester.getRect(strip).right, lessThanOrEqualTo(np.right));
          for (final scope in <Finder>[
            strip,
            byKey('nowPlayingTrackInfoSwitcher'),
          ]) {
            if (scope.evaluate().isEmpty) continue;
            final texts = find.descendant(
              of: scope,
              matching: find.byType(Text),
            );
            for (var i = 0; i < texts.evaluate().length; i++) {
              final r = visual(tester, texts.at(i));
              expect(limit.contains(r.topLeft), isTrue, reason: '$r in $limit');
              expect(
                limit.contains(r.bottomRight),
                isTrue,
                reason: '$r in $limit',
              );
            }
          }
        }

        // [docked]: the cover's width with the 400 panel open (0 = header mode,
        // no cover). The body is 880 at 1280 (header mode, N4 table) but 976 at
        // 1376, where `desktopLyricsGeometry` still fits a 304 cover (>= 912).
        for (final (size, insets, platform, cover, docked)
            in <(Size, (double, double), TargetPlatform, double, double)>[
              (
                const Size(1280, 800),
                (52.0, 32.0),
                TargetPlatform.android,
                440.0,
                0.0,
              ),
              (
                const Size(1376, 1032),
                (24.0, 20.0),
                TargetPlatform.iOS,
                600.0,
                304.0,
              ),
            ]) {
          testWidgets(
            '(T13) ${size.width.toInt()}x${size.height.toInt()}: the strip Queue '
            'action docks Queue . Info beside header-mode lyrics; closing it '
            'restores Cover Stays; back closes the panel first',
            (tester) async {
              final container = await openLyrics(tester, size, insets);
              final np = tester.getRect(nowPlaying);
              expect(np.right, size.width);
              final coverFinder = find.descendant(
                of: nowPlaying,
                matching: find.byType(NowPlayingCover),
              );
              final coverBefore = visual(tester, coverFinder);
              expect(coverBefore.width, closeTo(cover, 1));
              expectNoClip(tester, size, insets);

              await tester.tap(
                find.descendant(
                  of: strip,
                  matching: byKey('nowPlayingQueueAction'),
                ),
              );
              await pumpFor(tester);
              expect(container.read(queueOverlayVisibleProvider), isTrue);
              expect(panel, findsOneWidget);
              expect(tester.getRect(panel).width, 400);
              expect(tester.getRect(nowPlaying).right, size.width - 400);
              // Queue . Info only: no Lyrics tab, still lyrics mode, one pane.
              expect(find.byType(SegmentedButton<String>), findsOneWidget);
              expect(
                tester
                    .widget<SegmentedButton<String>>(
                      find.byType(SegmentedButton<String>),
                    )
                    .segments
                    .map((s) => s.value),
                <String>['queue', 'info'],
              );
              expect(byKey('sidePanelTab-lyrics'), findsNothing);
              expect(pane, findsOneWidget);
              expect(strip, findsOneWidget);
              if (docked == 0) {
                // Header mode: the cover is gone from Now Playing.
                expect(coverFinder, findsNothing);
              } else {
                expect(visual(tester, coverFinder).width, closeTo(docked, 1));
              }
              expect(find.byType(QueueSheet), findsOneWidget);
              expectNoClip(tester, size, insets);

              await tester.tap(byKey('sidePanelTab-info'));
              await pumpFor(tester);
              expect(find.byType(NowPlayingInfoSidePanel), findsOneWidget);
              expect(find.byType(QueueSheet), findsNothing);
              expect(pane, findsOneWidget);
              expectNoClip(tester, size, insets);

              await tester.tap(byKey('sidePanelClose'));
              await pumpFor(tester);
              expect(panel, findsNothing);
              expect(container.read(queueOverlayVisibleProvider), isFalse);
              expect(pane, findsOneWidget);
              final coverAfter = visual(tester, coverFinder);
              expect(coverAfter.left, closeTo(coverBefore.left, 1));
              expect(coverAfter.top, closeTo(coverBefore.top, 1));
              expect(coverAfter.width, closeTo(coverBefore.width, 1));
              expectNoClip(tester, size, insets);

              // Back with the panel open closes the panel first, then the mode.
              container.read(playerOverlayStackProvider.notifier).showQueue();
              await pumpFor(tester);
              expect(panel, findsOneWidget);
              await tester.binding.handlePopRoute();
              await pumpFor(tester);
              expect(panel, findsNothing);
              expect(pane, findsOneWidget);
              expect(container.read(playerSheetExpandedProvider), isTrue);
              await tester.binding.handlePopRoute();
              await pumpFor(tester);
              expect(pane, findsNothing);
              expect(byKey('stageRest'), findsOneWidget);
              expect(container.read(playerSheetExpandedProvider), isTrue);
              expect(tester.takeException(), isNull);
            },
            variant: TargetPlatformVariant.only(platform),
          );
        }

        testWidgets('(T13) portrait 834x1194 keeps the floating queue overlay '
            'and the inline lyrics swap', (tester) async {
          final container = await openQueue(
            tester,
            const Size(834, 1194),
            showQueue: false,
            lyrics: lyrics,
          );
          await tester.tap(byKey('nowPlayingLyricsAction'));
          await pumpFor(tester);
          expect(pane, findsNothing);
          expect(strip, findsNothing);
          await tester.tap(byKey('nowPlayingQueueAction'));
          await pumpFor(tester);
          expect(container.read(queueOverlayVisibleProvider), isTrue);
          expect(panel, findsNothing);
          expect(find.byKey(panelKey), findsOneWidget);
          expect(tester.getRect(find.byKey(panelKey)).width, 834);
          expect(tester.takeException(), isNull);
        });

        testWidgets('golden: touch lyrics mode with the Queue panel 1280x800', (
          tester,
        ) async {
          await openLyrics(tester, const Size(1280, 800), (52, 32));
          await tester.tap(
            find.descendant(
              of: strip,
              matching: byKey('nowPlayingQueueAction'),
            ),
          );
          await pumpFor(tester);
          expect(panel, findsOneWidget);
          await expectLater(
            find.byKey(const ValueKey<String>('appShellScaffold')),
            matchesGoldenFile('goldens/touch_lyrics_panel_1280x800.png'),
          );
          await tester.pump(const Duration(milliseconds: 201));
        });
      });
    });
  });

  group('mobile mini player (#559)', () {
    const remoteSong = SongsTableData(
      id: 'pl-deezer-1',
      title: 'A Remote Track With A Fairly Long Title To Fill The Row',
      artistName: 'Remote Artist',
      isProvisional: true,
      isExternal: true,
    );

    Future<SnTransportRecordingHandler> pumpMini(
      WidgetTester tester, {
      bool radio = false,
      Size? size,
      AppSettingsModel? settings,
    }) async {
      if (size != null) {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
      }
      final handler = SnTransportRecordingHandler();
      final playback = radio
          ? const PlaybackSnapshot(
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
                stationId: 'radio-1',
                stationName: 'Test Radio',
                streamUrl: 'https://example.com/radio',
              ),
            )
          : snActivePlayback.copyWith(currentSongId: remoteSong.id);
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(playback: playback),
          songByIdProvider.overrideWith((ref, id) => Stream.value(remoteSong)),
          audioHandlerProvider.overrideWithValue(handler),
          if (settings != null)
            appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return handler;
    }

    Finder strip() => find
        .byWidgetPredicate(
          (w) => w is GestureDetector && w.onHorizontalDragEnd != null,
        )
        .first;

    for (final radio in [false, true]) {
      testWidgets(
        'the strip ${radio ? 'radio' : 'remote'} cover follows Mini Player Art '
        'Shape, not the library or Now Playing art shape (S2a)',
        (tester) async {
          await pumpMini(
            tester,
            radio: radio,
            settings: const AppSettingsModel.defaults().copyWith(
              coverArtShape: 'square',
              nowPlayingArtShape: 'square',
              miniPlayerArtShape: 'circle',
            ),
          );
          final circle = find.byWidgetPredicate(
            (w) => w is ClipRRect && w.borderRadius == NavisRadius.pillAll,
          );
          // The radio strip has no swipe, so find its art by the station icon.
          expect(
            radio
                ? find.ancestor(of: find.byIcon(Icons.radio), matching: circle)
                : find.descendant(of: strip(), matching: circle),
            findsOneWidget,
          );
        },
      );
    }

    testWidgets('a remote song shows no Remote tag and no skip buttons', (
      tester,
    ) async {
      // Phone-strip rules: the 800x600 test view is a bottom-nav tablet,
      // whose Floating card has skip buttons (see the S2c tablet group).
      await pumpMini(
        tester,
        settings: const AppSettingsModel.defaults().copyWith(
          miniPlayerStyle: 'docked',
        ),
      );
      final mini = strip();

      expect(
        find.descendant(
          of: mini,
          matching: find.byKey(
            const ValueKey<String>('remote-source-indicator'),
          ),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: mini, matching: find.text('Remote')),
        findsNothing,
      );
      expect(find.byTooltip('Previous'), findsNothing);
      expect(find.byTooltip('Next'), findsNothing);
      expect(find.byTooltip('Skip to Next'), findsNothing);
      // Title and artist only: two lines, so the strip keeps its height.
      expect(
        find.descendant(of: mini, matching: find.text(remoteSong.title)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: mini, matching: find.text('Remote Artist')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: mini, matching: find.byType(IconButton)),
        findsNWidgets(2),
      );
      expect(tester.getSize(mini).height, lessThan(72));
    });

    testWidgets('the title keeps a 12 dp gap before the play button', (
      tester,
    ) async {
      await pumpMini(tester);
      final mini = strip();
      final title = find.descendant(
        of: mini,
        matching: find.byWidgetPredicate(
          (w) => w is MarqueeText && w.text == remoteSong.title,
        ),
      );
      final play = find.descendant(
        of: mini,
        matching: find.byWidgetPredicate(
          (w) =>
              w is IconButton && (w.tooltip == 'Play' || w.tooltip == 'Pause'),
        ),
      );
      expect(
        tester.getRect(play).left - tester.getRect(title).right,
        greaterThanOrEqualTo(12),
      );
    });

    testWidgets('swipe left skips to next, swipe right to previous', (
      tester,
    ) async {
      final handler = await pumpMini(tester);
      await tester.fling(strip(), const Offset(-200, 0), 1500);
      await tester.pump();
      expect(handler.calls, <String>['next']);
      await tester.fling(strip(), const Offset(200, 0), 1500);
      await tester.pump();
      expect(handler.calls, <String>['next', 'previous']);
    });

    testWidgets('a slow drag over 56 px still skips; a short one does not', (
      tester,
    ) async {
      final handler = await pumpMini(tester);
      await tester.drag(strip(), const Offset(-30, 0));
      await tester.pump();
      expect(handler.calls, isEmpty);
      final gesture = await tester.startGesture(tester.getCenter(strip()));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(-10, 0));
      }
      await tester.pump(const Duration(seconds: 1));
      await gesture.up();
      await tester.pump();
      expect(handler.calls, <String>['next']);
    });

    testWidgets('a vertical drag never skips', (tester) async {
      final handler = await pumpMini(tester);
      await tester.fling(strip(), const Offset(0, -150), 1500);
      await tester.pump();
      await tester.fling(strip(), const Offset(20, -150), 1500);
      await tester.pump();
      expect(handler.calls, isEmpty);
    });

    testWidgets('Next and Previous are semantics custom actions', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final handler = await pumpMini(tester);
      final node = tester.getSemantics(
        find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics')),
      );
      final actions = {
        for (final id
            in node.getSemanticsData().customSemanticsActionIds ?? <int>[])
          CustomSemanticsAction.getAction(id)!.label: id,
      };
      expect(actions.keys, containsAll(<String>['Next', 'Previous']));
      final key = find.semantics.byPredicate((n) => n.id == node.id);
      tester.semantics.performAction(
        key,
        SemanticsAction.customAction,
        args: actions['Next'],
      );
      tester.semantics.performAction(
        key,
        SemanticsAction.customAction,
        args: actions['Previous'],
      );
      await tester.pump();
      expect(handler.calls, <String>['next', 'previous']);
      handle.dispose();
    });

    // Phone landscape (compact rail) keeps the buttons. The wide (>= 960 px)
    // bottom-nav strip does too, but no shell reaches it: tablets and
    // desktop use a rail or the desktop surface.
    const landscape = Size(900, 420);

    testWidgets('the phone landscape strip keeps Previous and Next', (
      tester,
    ) async {
      final handler = await pumpMini(tester, size: landscape);
      expect(find.byIcon(Icons.skip_previous_rounded), findsOneWidget);
      await tester.tap(find.byTooltip('Skip to Next'));
      await tester.pump();
      await tester.tap(find.byTooltip('Previous'));
      await tester.pump();
      expect(handler.calls, <String>['next', 'previous']);
    });

    testWidgets('the phone landscape strip hides them for radio', (
      tester,
    ) async {
      await pumpMini(tester, radio: true, size: landscape);
      expect(find.byTooltip('Previous'), findsNothing);
      expect(find.byTooltip('Skip to Next'), findsNothing);
      expect(find.byTooltip('Stop Radio'), findsOneWidget);
    });

    testWidgets('radio has no swipe and no custom actions', (tester) async {
      final handle = tester.ensureSemantics();
      final handler = await pumpMini(tester, radio: true);
      await tester.fling(
        find.byType(InkWell).last,
        const Offset(-200, 0),
        1500,
      );
      await tester.pump();
      expect(handler.calls, isEmpty);
      final node = tester.getSemantics(
        find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics')),
      );
      expect(
        node.getSemanticsData().customSemanticsActionIds ?? <int>[],
        isEmpty,
      );
      expect(find.byTooltip('Stop Radio'), findsOneWidget);
      handle.dispose();
    });
  });

  group('phone dock card (S2a)', () {
    Future<(ProviderContainer, SnTransportRecordingHandler)> pumpDock(
      WidgetTester tester, {
      String style = 'floating',
      String shape = 'rounded',
      String nowPlayingShape = 'rounded',
      bool radio = false,
      Size size = const Size(390, 844),
      double textScale = 1,
      String progress = 'ring',
      Stream<Duration>? positions,
      PlaybackSnapshot? snapshot,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(() {
        tester.view.reset();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      final handler = SnTransportRecordingHandler();
      final playback = radio
          ? const PlaybackSnapshot(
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
                stationId: 'radio-1',
                stationName: 'Test Radio',
                streamUrl: 'https://example.com/radio',
              ),
            )
          : (snapshot ?? snActivePlayback);
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(playback: playback),
          audioHandlerProvider.overrideWithValue(handler),
          if (positions != null)
            playbackPositionProvider.overrideWith((ref) => positions),
          appSettingsProvider.overrideWithValue(
            AsyncData(
              const AppSettingsModel.defaults().copyWith(
                miniPlayerStyle: style,
                // Floating or Compact + the capsule is ONE merged object
                // (#1325, #1389) and Docked needs the Docked bar, so the dock
                // card tests run every style over the slim bar.
                navBarStyle: 'docked',
                miniPlayerProgress: progress,
                miniPlayerArtShape: shape,
                nowPlayingArtShape: nowPlayingShape,
                nowPlayingLayout: 'classic',
                nowPlayingBackground: NowPlayingBackground.tinted,
              ),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return (container, handler);
    }

    Finder strip() => find
        .byWidgetPredicate(
          (w) => w is GestureDetector && w.onHorizontalDragEnd != null,
        )
        .first;
    Finder radioStrip() =>
        find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics'));
    Finder reserve() =>
        find.byKey(const ValueKey<String>('bottomNavPlayerReserve'));
    bool expanded(ProviderContainer c) =>
        c.read(playerOverlayStackProvider).isNotEmpty;

    // style: (card left, card width, height, gap above the bar, reserve, page
    // inset). A floating card has no reserve: the page runs under it and reads
    // the slot as its bottom padding (S2d). So does the phone Docked strip.
    const table = <String, (double, double, double, double, double, double)>{
      'floating': (12, 366, 64, 8, 0, 76),
      'docked': (0, 390, 64, 0, 0, 64),
      'compact': (12, 366, 56, 8, 0, 68),
    };
    for (final MapEntry(key: style, value: t) in table.entries) {
      testWidgets('$style: card rect, bar gap and page reserve', (
        tester,
      ) async {
        await pumpDock(tester, style: style);
        final card = tester.getRect(radioStrip());
        expect(card.left, t.$1);
        expect(card.width, t.$2);
        expect(card.height, t.$3);
        expect(
          tester.getTopLeft(find.byType(NavigationBar)).dy - card.bottom,
          t.$4,
        );
        expect(tester.getSize(reserve()).height, t.$5);
        expect(snPageInset(tester), t.$6 + snDockedSlot);
      });

      testWidgets(
        '$style: tapping the card is one dragEnd, Pause only its own haptic',
        (tester) async {
          final (container, handler) = await pumpDock(tester, style: style);
          final spy = HapticsSpy.install(tester);
          await tester.tap(strip());
          await tester.pumpAndSettle();
          expect(expanded(container), isTrue);
          expect(await spy.take(tester), ['dragEnd']);
          container.read(playerOverlayStackProvider.notifier).collapse();
          await tester.pumpAndSettle();
          await spy.take(tester);

          await tester.tap(find.byTooltip('Pause'));
          await tester.pump();
          // Pausing plays `release`; the card's dragEnd must not join it.
          expect(await spy.take(tester), ['release']);
          expect(handler.calls, isNotEmpty);
        },
      );

      testWidgets('$style: tap and fling up expand; vertical never skips', (
        tester,
      ) async {
        final (container, handler) = await pumpDock(tester, style: style);
        await tester.tap(strip());
        await tester.pumpAndSettle();
        expect(expanded(container), isTrue);
        container.read(playerOverlayStackProvider.notifier).collapse();
        await tester.pumpAndSettle();

        await tester.flingFrom(
          tester.getCenter(radioStrip()),
          const Offset(0, -120),
          1500,
        );
        await tester.pumpAndSettle();
        expect(expanded(container), isTrue);
        expect(handler.calls, isEmpty);
      });

      testWidgets('$style: fling left skips next, right previous', (
        tester,
      ) async {
        final (_, handler) = await pumpDock(tester, style: style);
        await tester.fling(strip(), const Offset(-200, 0), 1500);
        await tester.pump();
        await tester.fling(strip(), const Offset(200, 0), 1500);
        await tester.pump();
        expect(handler.calls, <String>['next', 'previous']);
      });
    }

    for (final style in ['floating', 'compact']) {
      testWidgets('$style: a fling from the side gap expands, a tap there '
          'does nothing', (tester) async {
        final (container, _) = await pumpDock(tester, style: style);
        final card = tester.getRect(radioStrip());
        final gap = Offset(card.left - 6, card.center.dy);
        await tester.tapAt(gap);
        await tester.pumpAndSettle();
        expect(expanded(container), isFalse);
        await tester.flingFrom(gap, const Offset(0, -120), 1500);
        await tester.pumpAndSettle();
        expect(expanded(container), isTrue);
      });
    }

    for (final (shape, radius) in [
      ('square', 8.0),
      ('rounded', 16.0),
      ('circle', 32.0),
    ]) {
      testWidgets('floating card radius follows Mini Player Art Shape $shape', (
        tester,
      ) async {
        await pumpDock(tester, shape: shape);
        final card = tester.widget<MiniDockCard>(
          find.byType(MiniDockCard).first,
        );
        expect(card.radius, radius);
      });
    }

    testWidgets('Now Playing circle, Mini Player square: the card stays '
        'square (OW1b)', (tester) async {
      final (container, _) = await pumpDock(
        tester,
        shape: 'square',
        nowPlayingShape: 'circle',
      );
      expect(container.read(nowPlayingArtShapeProvider), 'circle');
      expect(container.read(miniPlayerArtShapeProvider), 'square');
      expect(
        tester.widget<MiniDockCard>(find.byType(MiniDockCard).first).radius,
        8,
      );
    });

    testWidgets('the player sheet collapsedRadius follows Mini Player Art '
        'Shape, not Now Playing (OW1b)', (tester) async {
      final (container, _) = await pumpDock(
        tester,
        shape: 'circle',
        nowPlayingShape: 'square',
      );
      expect(container.read(miniPlayerArtShapeProvider), 'circle');
      expect(container.read(nowPlayingArtShapeProvider), 'square');
      final sheet = tester.widget<ExpandablePlayerSheet>(
        find.byType(ExpandablePlayerSheet),
      );
      expect(sheet.collapsedRadius, 32);
    });

    testWidgets('compact circle card radius is half its height', (
      tester,
    ) async {
      await pumpDock(tester, style: 'compact', shape: 'circle');
      expect(
        tester.widget<MiniDockCard>(find.byType(MiniDockCard).first).radius,
        28,
      );
    });

    testWidgets('docked has no card', (tester) async {
      await pumpDock(tester, style: 'docked');
      // Neither the strip nor the Docked bar is a card.
      expect(find.byType(MiniDockCard), findsNothing);
    });

    for (final style in ['floating', 'docked', 'compact']) {
      testWidgets('$style radio: Stop, no heart, no swipe', (tester) async {
        final (_, handler) = await pumpDock(tester, style: style, radio: true);
        expect(find.byTooltip('Stop Radio'), findsOneWidget);
        expect(find.byIcon(Icons.favorite_border), findsNothing);
        expect(
          find.descendant(of: radioStrip(), matching: find.byType(IconButton)),
          findsNWidgets(2),
        );
        await tester.fling(radioStrip(), const Offset(-200, 0), 1500);
        await tester.pump();
        expect(handler.calls, isEmpty);
      });
    }

    testWidgets('compact: one title line, no heart and no artist', (
      tester,
    ) async {
      await pumpDock(tester, style: 'compact');
      expect(find.byIcon(Icons.favorite_border), findsNothing);
      expect(find.byIcon(Icons.favorite), findsNothing);
      expect(
        find.descendant(of: radioStrip(), matching: find.byType(MarqueeText)),
        findsOneWidget,
      );
    });

    for (final style in ['floating', 'compact']) {
      testWidgets('$style at 360x780: no overflow, title keeps 120 px', (
        tester,
      ) async {
        await pumpDock(tester, style: style, size: const Size(360, 780));
        expect(tester.takeException(), isNull);
        final title = find.descendant(
          of: radioStrip(),
          matching: find.byType(MarqueeText),
        );
        expect(tester.getSize(title.first).width, greaterThanOrEqualTo(120));
      });
    }

    for (final width in [390.0, 360.0]) {
      for (final radio in [false, true]) {
        testWidgets(
          'compact ${radio ? 'radio ' : ''}controls keep 48 px hit targets at '
          '${width}px',
          (tester) async {
            await pumpDock(
              tester,
              style: 'compact',
              size: Size(width, 780),
              radio: radio,
            );
            expect(tester.takeException(), isNull);
            final buttons = find.descendant(
              of: radioStrip(),
              matching: find.byType(IconButton),
            );
            // The phone strip skips by swipe: Play, plus Stop on radio.
            expect(buttons, findsNWidgets(radio ? 2 : 1));
            for (final b in buttons.evaluate()) {
              final size = tester.getSize(find.byWidget(b.widget));
              expect(size.width, greaterThanOrEqualTo(48), reason: '$size');
              expect(size.height, greaterThanOrEqualTo(48), reason: '$size');
            }
            // The 56 px card is unchanged.
            expect(tester.getRect(radioStrip()).height, 56);
          },
        );
      }
    }

    for (final scale in [1.3, 1.6]) {
      testWidgets(
        'floating at text $scale: no overflow, card keeps its height',
        (tester) async {
          await pumpDock(tester, textScale: scale);
          expect(tester.takeException(), isNull);
          expect(tester.getRect(radioStrip()).height, greaterThanOrEqualTo(64));
        },
      );
    }

    group('tablet dock card (S2c)', () {
      const sizes = <Size>[Size(600, 960), Size(678, 1032), Size(834, 1194)];
      String label(Size s) => '${s.width.toInt()}x${s.height.toInt()}';
      final marquees = find.byType(MarqueeText);
      // The button's own box (the tooltip alone is its smaller visual).
      Rect button(WidgetTester tester, String tooltip) => tester.getRect(
        find
            .ancestor(
              of: find.byTooltip(tooltip),
              matching: find.byType(IconButton),
            )
            .first,
      );

      for (final size in sizes) {
        testWidgets('floating ${label(size)}: centred, min(pane - 48, 760) '
            'wide, 72 tall, 16 above the bar', (tester) async {
          await pumpDock(tester, size: size);
          expect(tester.takeException(), isNull);
          final card = tester.getRect(radioStrip());
          expect(card.width, closeTo(math.min(size.width - 48, 760.0), 0.01));
          expect(card.center.dx, closeTo(size.width / 2, 0.01));
          expect(card.height, 72);
          expect(
            tester.getTopLeft(find.byType(NavigationBar)).dy - card.bottom,
            16,
          );
          expect(tester.getSize(reserve()).height, 0);
          expect(snPageInset(tester), 92);
        });

        testWidgets('floating ${label(size)}: controls hug the end, title '
            'follows the cover, no bunching', (tester) async {
          await pumpDock(tester, size: size);
          final card = tester.getRect(radioStrip());
          expect(button(tester, 'Queue').right, closeTo(card.right - 4, 1));
          expect(
            tester.getRect(marquees.first).left,
            greaterThanOrEqualTo(card.left + 8 + 56 + 12 - 1),
          );
          // Previous, Play, Next, Like and Queue are all there, in order.
          final xs = [
            find.byIcon(Icons.skip_previous_rounded),
            find.byTooltip('Pause'),
            find.byIcon(Icons.skip_next_rounded),
            find.byIcon(Icons.favorite_border),
            find.byTooltip('Queue'),
          ].map((f) => tester.getCenter(f).dx).toList();
          expect(xs, orderedEquals([...xs]..sort()));
          expect(tester.getSize(find.byTooltip('Pause')).height, 48);
        });
      }

      testWidgets('compact 834x1194: cover, title and play only', (
        tester,
      ) async {
        await pumpDock(tester, style: 'compact', size: sizes.last);
        final card = tester.getRect(radioStrip());
        expect(card.height, 56);
        expect(card.width, 760 - 0.0);
        expect(button(tester, 'Pause').right, closeTo(card.right - 4, 1));
        expect(find.byTooltip('Queue'), findsNothing);
        expect(find.byIcon(Icons.skip_next_rounded), findsNothing);
        expect(find.byIcon(Icons.favorite_border), findsNothing);
      });

      testWidgets('Queue opens the queue overlay', (tester) async {
        final (container, _) = await pumpDock(tester, size: sizes.last);
        await tester.tap(find.byTooltip('Queue'));
        await tester.pumpAndSettle();
        expect(
          container.read(playerOverlayStackProvider),
          contains(PlayerOverlayRoute.queue),
        );
      });

      testWidgets('radio: Stop, no Queue, no skip buttons', (tester) async {
        await pumpDock(tester, size: sizes.last, radio: true);
        expect(find.byTooltip('Stop Radio'), findsOneWidget);
        expect(find.byTooltip('Queue'), findsNothing);
        expect(find.byIcon(Icons.skip_next_rounded), findsNothing);
      });

      testWidgets('docked 834x1194 keeps the full-width strip and no Queue', (
        tester,
      ) async {
        await pumpDock(tester, style: 'docked', size: sizes.last);
        expect(find.byType(MiniDockCard), findsNothing);
        expect(find.byTooltip('Queue'), findsNothing);
      });

      testWidgets('Now Playing open: the card is invisible and inert', (
        tester,
      ) async {
        final (container, _) = await pumpDock(tester, size: sizes.last);
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        final opacity = tester.widget<Opacity>(
          find.ancestor(of: radioStrip(), matching: find.byType(Opacity)).first,
        );
        expect(opacity.opacity, 0);
        expect(
          tester
              .widgetList<IgnorePointer>(
                find.ancestor(
                  of: radioStrip(),
                  matching: find.byType(IgnorePointer),
                ),
              )
              .any((w) => w.ignoring),
          isTrue,
        );
      });

      // (style, size, expected card height)
      for (final (style, size, height) in <(String, Size, double)>[
        ('floating', const Size(390, 844), 64.0),
        ('docked', const Size(390, 844), 64.0),
        ('compact', const Size(390, 844), 56.0),
        ('floating', const Size(834, 1194), 72.0),
      ]) {
        for (final scale in [1.0, 1.3, 2.0]) {
          testWidgets('$style ${label(size)} at text $scale: card stays '
              '$height tall, no overflow, artist drops from 1.3', (
            tester,
          ) async {
            await pumpDock(tester, style: style, size: size, textScale: scale);
            expect(tester.takeException(), isNull);
            expect(tester.getRect(radioStrip()).height, height);
            final lines = find.descendant(of: radioStrip(), matching: marquees);
            expect(
              lines,
              findsNWidgets(
                style.toLowerCase().contains('compact') || scale > 1.15 ? 1 : 2,
              ),
            );
          });
        }
      }
    });

    for (final style in ['docked', 'compact']) {
      testWidgets('phone $style dock golden', (tester) async {
        await pumpDock(tester, style: style);
        await expectLater(
          find.byKey(const ValueKey<String>('appShellScaffold')),
          matchesGoldenFile('goldens/phone_dock_${style}_390x844.png'),
        );
      });
    }

    for (final size in const [Size(834, 1194), Size(1194, 834)]) {
      testWidgets(
        'tablet floating dock golden ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          await pumpDock(tester, style: 'floating', size: size);
          await expectLater(
            find.byKey(const ValueKey<String>('appShellScaffold')),
            matchesGoldenFile(
              'goldens/tablet_dock_floating_${size.width.toInt()}x'
              '${size.height.toInt()}.png',
            ),
          );
        },
      );
    }

    testWidgets('tablet Now Playing golden 1194x834 (N0): window-wide, no rail '
        'and no card', (tester) async {
      final (container, _) = await pumpDock(
        tester,
        size: const Size(1194, 834),
      );
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      await expectLater(
        find.byKey(const ValueKey<String>('appShellScaffold')),
        matchesGoldenFile('goldens/tablet_now_playing_1194x834.png'),
      );
    });

    group('mini progress (S2b)', () {
      Finder painters<T extends CustomPainter>() =>
          find.byWidgetPredicate((w) => w is CustomPaint && w.painter is T);
      T painter<T extends CustomPainter>(WidgetTester tester) =>
          tester.widget<CustomPaint>(painters<T>()).painter! as T;
      Finder bar() => find.byType(LinearProgressIndicator);
      Finder play() => find.byTooltip('Pause');
      const styles = ['floating', 'docked', 'compact'];
      const variants = ['ring', 'edgeLine', 'fill', 'coverRing', 'off'];

      for (final style in styles) {
        for (final variant in variants) {
          testWidgets('$style x $variant: the expected progress element', (
            tester,
          ) async {
            await pumpDock(tester, style: style, progress: variant);
            expect(
              painters<MiniProgressRingPainter>(),
              findsNWidgets(
                variant == 'ring' || variant == 'coverRing' ? 1 : 0,
              ),
            );
            expect(
              painters<MiniProgressFillPainter>(),
              variant == 'fill' ? findsOneWidget : findsNothing,
            );
            expect(
              bar(),
              variant == 'edgeLine' ? findsOneWidget : findsNothing,
            );
            if (style == 'docked') {
              expect(tester.getRect(radioStrip()).height, 64);
            }
            expect(tester.takeException(), isNull);
          });

          testWidgets('$style x $variant: radio draws only the Edge Line', (
            tester,
          ) async {
            await pumpDock(
              tester,
              style: style,
              progress: variant,
              radio: true,
            );
            expect(painters<MiniProgressRingPainter>(), findsNothing);
            expect(painters<MiniProgressFillPainter>(), findsNothing);
            expect(
              bar(),
              variant == 'edgeLine' ? findsOneWidget : findsNothing,
            );
            if (style == 'docked') {
              expect(tester.getRect(radioStrip()).height, 64);
            }
          });
        }
      }

      // style, width: (button, ring centreline radius)
      for (final (style, width, visual) in const [
        ('floating', 390.0, 46.0),
        ('docked', 390.0, 46.0),
        ('floating', 360.0, 44.0),
        ('compact', 390.0, 40.0),
        ('compact', 360.0, 40.0),
      ]) {
        testWidgets('ring around Play: $style at $width is concentric', (
          tester,
        ) async {
          await pumpDock(
            tester,
            style: style,
            size: Size(width, 780),
            progress: 'ring',
          );
          final ring = painters<MiniProgressRingPainter>();
          final box = tester.getRect(ring);
          expect(box.center, tester.getCenter(play()));
          expect(box.size, Size.square(visual + 10));
          expect(
            painter<MiniProgressRingPainter>(tester).cornerRadius,
            visual / 2 + 3.75,
          );
          if (style != 'docked') {
            expect(
              tester
                      .getRect(find.byType(MiniDockCard).first)
                      .inflate(0)
                      .contains(box.topLeft) &&
                  tester
                      .getRect(find.byType(MiniDockCard).first)
                      .contains(box.bottomRight),
              isTrue,
            );
          }
          expect(tester.takeException(), isNull);
        });
      }

      for (final (style, slot) in const [
        ('floating', 48.0),
        ('compact', 40.0),
      ]) {
        testWidgets('cover ring: $style box is the slot plus 6', (
          tester,
        ) async {
          await pumpDock(tester, style: style, progress: 'coverRing');
          final box = tester.getRect(painters<MiniProgressRingPainter>());
          expect(box.size, Size.square(slot + 6));
          final art = slot - 4;
          expect(
            painter<MiniProgressRingPainter>(tester).cornerRadius,
            artworkBorderRadius('rounded', extent: art).topLeft.x + 3.75,
          );
        });
      }

      for (final (style, slot) in const [
        ('floating', 48.0),
        ('compact', 40.0),
      ]) {
        testWidgets('radio with Cover Ring: $style cover is full size', (
          tester,
        ) async {
          await pumpDock(
            tester,
            style: style,
            progress: 'coverRing',
            radio: true,
          );
          final art = find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_MiniRadioArt',
          );
          expect(tester.getSize(art), Size.square(slot));
          expect(painters<MiniProgressRingPainter>(), findsNothing);
        });
      }

      testWidgets('docked cover ring sits 12 from the screen edge', (
        tester,
      ) async {
        await pumpDock(tester, style: 'docked', progress: 'coverRing');
        final box = tester.getRect(painters<MiniProgressRingPainter>());
        expect(box.left, 12);
      });

      testWidgets('rail docked cover ring keeps its 9 px strip inset', (
        tester,
      ) async {
        await pumpDock(
          tester,
          style: 'docked',
          progress: 'coverRing',
          size: const Size(1194, 834),
        );
        final box = tester.getRect(painters<MiniProgressRingPainter>());
        final strip = tester.getRect(radioStrip());
        expect(box.left - strip.left, 12 - 3);
      });

      testWidgets('cover ring of a circle cover is a circle', (tester) async {
        await pumpDock(tester, progress: 'coverRing', shape: 'circle');
        expect(
          painter<MiniProgressRingPainter>(tester).cornerRadius,
          44 / 2 + 3.75,
        );
      });

      testWidgets('position ticks repaint the ring without rebuilding the '
          'strip', (tester) async {
        final positions = StreamController<Duration>();
        addTearDown(positions.close);
        await pumpDock(tester, positions: positions.stream);
        final button = tester.widget<IconButton>(
          find.ancestor(
            of: find.byIcon(Icons.pause_rounded),
            matching: find.byType(IconButton),
          ),
        );
        final values = <double>[];
        for (final s in [30, 60, 90]) {
          positions.add(Duration(seconds: s));
          // One pump delivers the event, the next rebuilds the leaf.
          await tester.pump();
          await tester.pump();
          values.add(painter<MiniProgressRingPainter>(tester).value);
        }
        expect(values, <double>[30 / 210, 60 / 210, 90 / 210]);
        expect(
          identical(
            tester.widget<IconButton>(
              find.ancestor(
                of: find.byIcon(Icons.pause_rounded),
                matching: find.byType(IconButton),
              ),
            ),
            button,
          ),
          isTrue,
        );
      });

      testWidgets('a pending seek shows the seek target', (tester) async {
        await pumpDock(
          tester,
          progress: 'fill',
          snapshot: snActivePlayback.copyWith(
            pendingSeekPosition: const Duration(seconds: 105),
          ),
        );
        expect(painter<MiniProgressFillPainter>(tester).value, 0.5);
      });

      testWidgets('the Edge Line follows the seek target too', (tester) async {
        await pumpDock(
          tester,
          progress: 'edgeLine',
          snapshot: snActivePlayback.copyWith(
            pendingSeekPosition: const Duration(seconds: 105),
          ),
        );
        expect(tester.widget<LinearProgressIndicator>(bar()).value, 0.5);
      });

      for (final style in styles) {
        for (final variant in variants) {
          testWidgets('$style x $variant: 360 wide, radio and text 1.6 fit', (
            tester,
          ) async {
            await pumpDock(
              tester,
              style: style,
              progress: variant,
              size: const Size(360, 780),
              textScale: 1.6,
            );
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox());
            await pumpDock(
              tester,
              style: style,
              progress: variant,
              size: const Size(360, 780),
              radio: true,
            );
            expect(tester.takeException(), isNull);
          });
        }
      }

      // Tablets follow the stored progress style like the phone dock (S2c).
      testWidgets('the tablet bottom-nav Docked strip follows Edge Line', (
        tester,
      ) async {
        await pumpDock(
          tester,
          style: 'docked',
          progress: 'edgeLine',
          size: const Size(800, 1280),
        );
        expect(bar(), findsOneWidget);
        expect(painters<MiniProgressRingPainter>(), findsNothing);
      });

      testWidgets('the tablet bottom-nav Floating card draws the Ring', (
        tester,
      ) async {
        await pumpDock(tester, size: const Size(800, 1280));
        expect(bar(), findsNothing);
        expect(painters<MiniProgressRingPainter>(), findsOneWidget);
      });

      for (final variant in ['edgeLine', 'fill', 'coverRing']) {
        testWidgets('$variant golden', (tester) async {
          await pumpDock(tester, progress: variant);
          await expectLater(
            find.byKey(const ValueKey<String>('appShellScaffold')),
            matchesGoldenFile(
              'goldens/phone_dock_progress_${variant}_390x844.png',
            ),
          );
        });
      }
    });

    testWidgets('floating drag up never remounts Now Playing', (tester) async {
      final (container, _) = await pumpDock(tester);
      final before = tester.element(
        find.byType(NowPlayingScreen, skipOffstage: false),
      );
      await tester.flingFrom(
        tester.getCenter(radioStrip()),
        const Offset(0, -120),
        1500,
      );
      await tester.pumpAndSettle();
      expect(expanded(container), isTrue);
      expect(
        tester.element(find.byType(NowPlayingScreen, skipOffstage: false)),
        same(before),
      );
    });

    testWidgets('floating with reduced motion: the card and slot are still, '
        'open and close land without travel', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final (container, _) = await pumpDock(tester);
      expect(tester.getRect(radioStrip()).left, 12);
      expect(tester.getSize(reserve()).height, 0);
      expect(snPageInset(tester), 76 + snDockedSlot);
      expect(
        tester.widget<AnimatedContainer>(reserve()).duration,
        Duration.zero,
      );

      await tester.tap(strip());
      await tester.pumpAndSettle();
      expect(expanded(container), isTrue);
      expect(snNavBarOpacity(tester), 0);
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pumpAndSettle();
      expect(expanded(container), isFalse);
      snExpectNavBarShown(tester);
      expect(tester.getRect(radioStrip()).left, 12);
      expect(tester.takeException(), isNull);
    });

    for (final style in ['floating', 'docked', 'compact']) {
      testWidgets('$style: card and nav bar are fully faded once the drag '
          'passes the edge fade, half way before', (tester) async {
        await pumpDock(tester, style: style);
        Finder opacityOf(Finder f) =>
            find.ancestor(of: f, matching: find.byType(Opacity)).first;
        // The card (docked: the strip) rides inside the sheet's mini Opacity.
        final strip = style == 'docked'
            ? find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics'))
            : find.byType(MiniDockCard);
        double cardOpacity() =>
            tester.widget<Opacity>(opacityOf(strip)).opacity;

        final gesture = await tester.startGesture(
          tester.getCenter(radioStrip()),
        );
        await gesture.moveBy(const Offset(0, -24));
        await tester.pump();
        expect(cardOpacity(), allOf(greaterThan(0), lessThan(1)));
        expect(snNavBarOpacity(tester), allOf(greaterThan(0), lessThan(1)));

        // ~200 px of a ~700 px travel: past the 15% edge fade.
        await gesture.moveBy(const Offset(0, -180));
        await tester.pump();
        expect(cardOpacity(), 0);
        expect(snNavBarOpacity(tester), 0);
        await gesture.up();
        await tester.pumpAndSettle();
      });
    }

    // The shell-level swipe-down, queue-guard and back-press tests above run
    // at the Floating default; these pin the same behaviour on Docked.
    testWidgets('docked: F2 a swipe-down release continues the queue sheet '
        'without a stall', (tester) async {
      final (container, _) = await pumpDock(
        tester,
        style: 'docked',
        size: const Size(400, 860),
      );
      // QP1 P2b-1: with Now Playing open the queue is its sheet; the overlay
      // (this test) is the collapsed queue-only form.
      container.read(playerOverlayStackProvider.notifier).showQueueOnly();
      await tester.pumpAndSettle();

      final translation = find.byKey(
        const ValueKey<String>('queueOverlayTranslation'),
      );
      double travel() =>
          tester.widget<FractionalTranslation>(translation).translation.dy;
      final start = tester.getCenter(
        find.descendant(
          of: find.byType(QueueSheet),
          matching: find.text('Up Next'),
        ),
      );
      final gesture = await tester.startGesture(start);
      var y = start.dy;
      final dragTravel = <double>[];
      for (var i = 1; i <= 10; i++) {
        y += 24;
        await gesture.moveTo(
          Offset(start.dx, y),
          timeStamp: Duration(milliseconds: 16 * i),
        );
        await tester.pump(const Duration(milliseconds: 16));
        dragTravel.add(travel());
      }
      await gesture.up(timeStamp: const Duration(milliseconds: 176));
      final afterTravel = <double>[];
      for (var ms = 16; ms <= 320; ms += 16) {
        await tester.pump(const Duration(milliseconds: 16));
        if (translation.evaluate().isEmpty) {
          break;
        }
        afterTravel.add(travel());
      }
      final dragSpeed = dragTravel.last - dragTravel[dragTravel.length - 2];
      final releaseSpeed = (afterTravel[3] - afterTravel[0]) / 3;
      expect(releaseSpeed, greaterThan(dragSpeed * 0.5));
    });

    for (final (fromBottom, opens) in [(20.0, false), (300.0, true)]) {
      testWidgets('docked: a swipe up from ${fromBottom.toInt()} px above the '
          'bottom ${opens ? 'opens' : 'does not open'} the queue', (
        tester,
      ) async {
        // QP1 P2b-1: Classic claims a pull from the action row, so the start
        // that must not open is inside the gesture-navigation edge (the larger
        // of the view padding and the inset), where the 120 dp guard begins.
        if (!opens) {
          const inset = FakeViewPadding(bottom: 34);
          tester.view
            ..padding = inset
            ..viewPadding = inset
            ..systemGestureInsets = inset;
          addTearDown(tester.view.resetPadding);
          addTearDown(tester.view.resetViewPadding);
          addTearDown(tester.view.resetSystemGestureInsets);
        }
        final (container, _) = await pumpDock(tester, style: 'docked');
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        await tester.flingFrom(
          Offset(195, 844 - fromBottom),
          const Offset(0, -150),
          2000,
        );
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), opens);
        expect(expanded(container), isTrue);
      });
    }

    // The 120 dp guard sits above the system strip (the larger of the two
    // insets, not their sum): a fling starting on its boundary (690) is
    // still the sheet's one stop, one dp above it (688) opens the queue. Radio
    // hosts no queue sheet, so this is the player's own fling, never a pull the
    // sheet claims (Classic and Cover First claim everything from the title to
    // the icon row, #1321).
    for (final (startY, opens) in <(double, bool)>[(690, false), (688, true)]) {
      testWidgets('docked: a fling starting at y=$startY with 34 dp insets '
          '${opens ? 'opens the queue' : 'stays inside the guard'}', (
        tester,
      ) async {
        const inset = FakeViewPadding(bottom: 34);
        tester.view
          ..padding = inset
          ..viewPadding = inset
          ..systemGestureInsets = inset;
        addTearDown(tester.view.resetPadding);
        addTearDown(tester.view.resetViewPadding);
        addTearDown(tester.view.resetSystemGestureInsets);
        final (container, _) = await pumpDock(
          tester,
          style: 'docked',
          radio: true,
        );
        container.read(playerOverlayStackProvider.notifier).expand();
        await tester.pumpAndSettle();
        await tester.flingFrom(
          Offset(195, startY),
          const Offset(0, -150),
          2000,
        );
        await tester.pumpAndSettle();
        expect(container.read(queueOverlayVisibleProvider), opens);
        expect(expanded(container), isTrue);
      });
    }

    // Classic's claim box ends at the action row; a pull that starts below it,
    // inside the 120 dp guard (above the 34 dp system strip), is neither the
    // sheet's nor the player's: it stays blocked (#1321).
    testWidgets('docked: Classic, a pull from below the action row inside the '
        'guard stays blocked', (tester) async {
      const inset = FakeViewPadding(bottom: 34);
      tester.view
        ..padding = inset
        ..viewPadding = inset
        ..systemGestureInsets = inset;
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      addTearDown(tester.view.resetSystemGestureInsets);
      final (container, _) = await pumpDock(tester, style: 'docked');
      container.read(playerOverlayStackProvider.notifier).expand();
      await tester.pumpAndSettle();
      // The action row ends at 810 here, where the 34 dp system strip begins.
      final actionRowBottom = tester
          .getRect(find.byKey(const ValueKey('nowPlayingQueueAction')))
          .bottom;
      const guardTop = 844 - 34 - 120;
      final startY = actionRowBottom + 8;
      expect(startY, greaterThan(guardTop));
      await tester.flingFrom(Offset(195, startY), const Offset(0, -150), 2000);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(expanded(container), isTrue);
    });

    testWidgets('docked: back dismisses the queue, then Now Playing, and '
        'brings the nav bar back', (tester) async {
      final (container, _) = await pumpDock(tester, style: 'docked');
      await tester.tap(strip());
      await snSettleAtFrameRate(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isTrue);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(expanded(container), isTrue);

      await tester.binding.handlePopRoute();
      await snSettleAtFrameRate(tester);
      expect(expanded(container), isFalse);
      snExpectNavBarShown(tester);
    });
  });

  testWidgets('mobile mini player like on a flagged external song is refused', (
    tester,
  ) async {
    final playbackHandler = SnRecordingLikePlaybackHandler();
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(
          playback: snActivePlayback.copyWith(currentSongId: 'pl-deezer-1'),
        ),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(flaggedSong),
        ),
        audioHandlerProvider.overrideWithValue(playbackHandler),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final like = find.byTooltip('Like unavailable for remote songs');
    expect(like, findsOneWidget);
    final spy = HapticsSpy.install(tester);
    await tester.tap(like);
    await tester.pump();

    expect(await spy.take(tester), ['reject']);
    expect(playbackHandler.toggleLikeCalls, 0);
    expect(find.text('Not available for remote tracks.'), findsOneWidget);
  });

  testWidgets('desktop Lyrics shows instrumental status', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(
        desktopRuntime: true,
        instrumental: true,
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
    );
    await tester.pumpAndSettle();
    // N5a: Lyrics opens the stage with inline lyrics (no overlay header).
    expect(find.byKey(const ValueKey<String>('desktopStage')), findsOneWidget);
    expect(find.text('Instrumental'), findsOneWidget);
    expect(find.text('No Lyrics Available'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'desktop Lyrics retains the current track context in its header',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 600);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          songByIdProvider.overrideWith(
            (ref, songId) => Stream.value(
              songId == snLongMetadataSong.id ? snLongMetadataSong : null,
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
      );
      await pumpBounded(tester);

      // N5a: the stage keeps the track context in its title block (the
      // overlay's header and its golden are gone).
      final stage = find.byKey(const ValueKey<String>('desktopStage'));
      expect(stage, findsOneWidget);
      expect(
        find.descendant(
          of: stage,
          matching: find.textContaining(snLongMetadataSong.artistName!),
        ),
        findsWidgets,
      );
      expect(
        find.byKey(const ValueKey<String>('nowPlayingCloseButton')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('nowPlayingCloseButton')),
      );
      await pumpBounded(tester);
      expect(stage, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(milliseconds: 201));
    },
  );

  testWidgets('desktop Lyrics keeps long context readable at 200 percent', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == snLongMetadataSong.id ? snLongMetadataSong : null,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData.fromView(tester.view)
            .copyWith(textScaler: const TextScaler.linear(2)),
        child: UncontrolledProviderScope(
          container: container,
          child: testNavisApp,
        ),
      ),
    );
    await pumpBounded(tester);

    await tester.tap(
      find.byKey(const ValueKey<String>('desktopPlayerLyricsButton')),
    );
    await pumpBounded(tester);

    // N5a: the stage's title block replaces the overlay header and its
    // golden; the 200 percent check is that nothing overflows.
    expect(find.byKey(const ValueKey<String>('desktopStage')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 201));
  });

  for (final entry in <(String, String, NavisControlColor)>[
    ('pastel', 'light', NavisControlColor.accent),
    ('pastel', 'dark', NavisControlColor.accent),
    ('neutral', 'light', NavisControlColor.accent),
    ('pastel', 'light', NavisControlColor.white),
    ('neutral', 'dark', NavisControlColor.white),
  ]) {
    testWidgets('phone mini player Play is the solid action in every style '
        '(${entry.$1} ${entry.$2} ${entry.$3.name})', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      const radioPlayback = PlaybackSnapshot(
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
          stationId: 'radio-1',
          stationName: 'Test Radio',
          streamUrl: 'https://example.com/radio',
        ),
      );
      final settings = const AppSettingsModel.defaults().copyWith(
        themeMode: entry.$2,
        colorStyle: entry.$1,
        controlColor: entry.$3.name,
      );
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(playback: radioPlayback),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final button = tester.widget<IconButton>(
        find
            .ancestor(
              of: find.byTooltip('Pause'),
              matching: find.byType(IconButton),
            )
            .first,
      );
      final scheme = Theme.of(tester.element(find.byType(Scaffold).first))
          .colorScheme;
      final data = NavisColorStyleData.of(
        tester.element(find.byType(Scaffold).first),
      );
      expect(
        button.style!.backgroundColor!.resolve(<WidgetState>{}),
        data.playButtonFill(scheme),
      );
      expect(
        button.style!.foregroundColor!.resolve(<WidgetState>{}),
        data.onPlayButtonFill(scheme),
      );
      expect(
        data.playButtonFill(scheme),
        entry.$3 == NavisControlColor.white ? Colors.white : scheme.primary,
      );
      expect(
        button.style!.shape!.resolve(<WidgetState>{}),
        isA<CircleBorder>(),
      );
    });
  }

  for (final controls in NavisControlColor.values) {
    testWidgets('Desktop Play and the selected rail tile follow the accent '
        'contract (${controls.name} controls)', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1008, 640);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final settings = const AppSettingsModel.defaults().copyWith(
        themeMode: 'light',
        colorStyle: 'pastel',
        controlColor: controls.name,
      );
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            desktopRuntime: true,
            playback: snActivePlayback,
          ),
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final context = tester.element(find.byType(Scaffold).first);
      final scheme = Theme.of(context).colorScheme;
      final data = NavisColorStyleData.of(context);
      expect(data.controls, controls);

      Color? fillOf(Finder finder) => tester
          .widget<Material>(
            find.descendant(of: finder, matching: find.byType(Material)).first,
          )
          .color;
      final play = find.byKey(
        const ValueKey<String>('desktopPlayerPlayPauseButton'),
      );
      expect(fillOf(play), data.playButtonFill(scheme));
      expect(
        IconTheme.of(
          tester.element(
            find.descendant(of: play, matching: find.byType(Icon)).first,
          ),
        ).color,
        data.onPlayButtonFill(scheme),
      );
      expect(
        fillOf(find.byKey(const ValueKey('railNavTile-0'))),
        data.tonalControlFill(scheme),
      );
      expect(
        controls == NavisControlColor.white,
        data.tonalControlFill(scheme) != scheme.secondaryContainer,
      );
    });
  }

  testWidgets(
    'short Desktop player bar keeps a long radio credit on one line at 130%',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1008, 640);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      const radioPlayback = PlaybackSnapshot(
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
          stationId: 'radio-1',
          stationName: 'Test Radio',
          streamUrl: 'https://example.com/radio',
          nowPlayingTitle: 'A Very Long Radio Track Title',
          nowPlayingArtist:
              'First Credited Artist; Second Credited Artist; '
              'Third Credited Artist; Fourth Credited Artist; '
              'Fifth Credited Artist; Sixth Credited Artist',
        ),
      );
      final container = snCreateContainerWithDatabase(
        overrides: snAuthenticatedShellOverrides(
          desktopRuntime: true,
          playback: radioPlayback,
        ),
      );
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(tester.view)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: UncontrolledProviderScope(
            container: container,
            child: testNavisApp,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final bar = find.byKey(const ValueKey<String>('desktopPlayerBar'));
      expect(tester.getSize(bar).height, closeTo(77.522, 0.01));
      expect(find.text('First Credited Artist'), findsOneWidget);
      // The credits sit in a one-line clip: longer runs never overflow the bar.
      final clip = find.ancestor(
        of: find.text('First Credited Artist'),
        matching: find.byType(ClipRect),
      );
      expect(tester.getSize(clip.first).height, lessThan(24));
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(milliseconds: 201));
    },
  );

  testWidgets('Desktop radio keeps invalid action slots visibly disabled', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    const radioPlayback = PlaybackSnapshot(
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
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );
    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(
        desktopRuntime: true,
        playback: radioPlayback,
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    for (final entry in <(String, String)>[
      ('desktopPlayerFavoriteButton', 'Favorite is unavailable for radio'),
      ('desktopPlayerLyricsButton', 'Lyrics are unavailable for radio'),
      ('desktopQueueButton', 'Queue is unavailable for radio'),
    ]) {
      final key = entry.$1;
      final finder = find.byKey(ValueKey<String>(key));
      expect(finder, findsOneWidget);
      expect(desktopActionButton(tester, key).onPressed, isNull);
      expect(
        tester.getSize(finder),
        const Size(32, 32),
      ); // two-row action cluster (800x600)
      final semantics = tester.getSemantics(finder);
      expect(semantics.label, entry.$2);
      expect(
        semantics.getSemanticsData().hasAction(SemanticsAction.tap),
        isFalse,
      );
    }
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is NavisTooltip &&
            widget.message == 'Favorite is unavailable for radio',
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is NavisTooltip &&
            widget.message == 'Lyrics are unavailable for radio',
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is NavisTooltip &&
            widget.message == 'Queue is unavailable for radio',
      ),
      findsOneWidget,
    );
    expect(
      desktopActionButton(tester, 'desktopPlayerMiniPlayerButton').onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  for (final width in <double>[800, 1280]) {
    testWidgets('Desktop radio at $width shows EQ, Play, Stop and no Speed', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 700);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      const radioPlayback = PlaybackSnapshot(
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
          stationId: 'radio-1',
          stationName: 'Test Radio',
          streamUrl: 'https://example.com/radio',
        ),
      );
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            desktopRuntime: true,
            playback: radioPlayback,
          ),
          eqCapabilitiesProvider.overrideWithValue(EqCapabilities.available),
          equalizerProvider.overrideWith(FakeEqController.new),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final eq = find.byKey(const ValueKey('desktopPlayerEqualizerButton'));
      final play = find.byKey(const ValueKey('desktopPlayerPlayPauseButton'));
      final stop = find.byTooltip('Stop Radio');
      expect(eq, findsOneWidget);
      expect(stop, findsOneWidget);
      expect(tester.getCenter(eq).dx, lessThan(tester.getCenter(play).dx));
      expect(tester.getCenter(play).dx, lessThan(tester.getCenter(stop).dx));
      expect(
        find.byKey(const ValueKey('desktopPlayerSpeedButton')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('560x360 Mini Player keeps its essential empty controls', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 360);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(
          desktopRuntime: true,
          playback: const PlaybackSnapshot.idle(),
        ),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('miniPlayerExitButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('miniPlayerAlwaysOnTop')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey('desktopMiniPlayerSurface')),
      matchesGoldenFile('goldens/mini_player_empty_560x360.png'),
    );
  });

  testWidgets(
    '560x360 active Mini Player start-aligns metadata and keeps volume',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(560, 360);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final windowController = DesktopWindowController.fallback(
        desktopRuntime: true,
      );
      await windowController.setMiniPlayerMode(true);
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          desktopWindowControllerProvider.overrideWith(
            (ref) => windowController,
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
        findsOneWidget,
      );
      expect(
        tester
            .getSize(
              find.byKey(
                const ValueKey<String>('desktopMiniPlayerVolumeSlider'),
              ),
            )
            .width,
        greaterThan(160),
      );
      expect(
        find.byKey(const ValueKey('miniPlayerExitButton')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('miniPlayerAlwaysOnTop')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<MarqueeText>(
              find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
            )
            .textAlign,
        TextAlign.start,
      );
      expect(
        tester
            .widget<MarqueeText>(
              find.byKey(const ValueKey<String>('desktopMiniPlayerArtist')),
            )
            .textAlign,
        TextAlign.start,
      );
      final floatingControls = tester.getRect(
        find.byKey(const ValueKey<String>('miniPlayerFloatingWindowControls')),
      );
      final title = tester.getRect(
        find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
      );
      final pin = tester.getRect(
        find.byKey(const ValueKey<String>('miniPlayerAlwaysOnTop')),
      );
      expect(
        floatingControls.left,
        greaterThan(
          tester
                  .getSize(
                    find.byKey(
                      const ValueKey<String>('desktopMiniPlayerSurface'),
                    ),
                  )
                  .width *
              .8,
        ),
      );
      expect(title.overlaps(floatingControls), isFalse);
      expect(pin.left, greaterThanOrEqualTo(floatingControls.left));

      await tester.tap(
        find.byKey(const ValueKey<String>('miniPlayerAlwaysOnTop')),
      );
      await tester.pump();
      expect(windowController.miniAlwaysOnTop, isTrue);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byKey(const ValueKey('desktopMiniPlayerSurface')),
        matchesGoldenFile('goldens/mini_player_active_560x360.png'),
      );
    },
  );

  testWidgets('560x360 Mini Player preserves remote-source provenance', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 360);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == snRemoteMetadataSong.id ? snRemoteMetadataSong : null,
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('remote-source-indicator')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey('desktopMiniPlayerSurface')),
      matchesGoldenFile('goldens/mini_player_remote_metadata_560x360.png'),
    );
  });

  testWidgets('560x360 radio Mini Player shows live stop-safe transport', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 360);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    const radioPlayback = PlaybackSnapshot(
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
        stationId: 'radio-1',
        stationName: 'Test Radio',
        streamUrl: 'https://example.com/radio',
      ),
    );
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(
          desktopRuntime: true,
          playback: radioPlayback,
        ),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.text('LIVE'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('desktopMiniPlayerSeekSlider')),
      findsNothing,
    );
    expect(find.byTooltip('Previous'), findsNothing);
    expect(find.byTooltip('Stop Radio'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  const radioMiniPlayback = PlaybackSnapshot(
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
      stationId: 'radio-1',
      stationName: 'Test Radio',
      streamUrl: 'https://example.com/radio',
    ),
  );

  Future<void> pumpTightMini(
    WidgetTester tester, {
    PlaybackSnapshot? playback,
    List<Override> extra = const <Override>[],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 360);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(
          desktopRuntime: true,
          playback: playback ?? snActivePlayback,
        ),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
        ...extra,
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('560x360 Mini Player puts Play on the column axis, More on '
      'its edge', (tester) async {
    await pumpTightMini(
      tester,
      extra: <Override>[
        coverArtShapeProvider.overrideWithValue('square'),
        nowPlayingArtShapeProvider.overrideWithValue('square'),
        miniPlayerArtShapeProvider.overrideWithValue('circle'),
      ],
    );
    final column = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
    );
    final play = tester.getCenter(find.byTooltip('Pause'));
    final prev = tester.getCenter(find.byTooltip('Previous'));
    final next = tester.getCenter(find.byTooltip('Next'));
    final more = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerMoreButton')),
    );
    expect(play.dx, closeTo(column.center.dx, 1));
    expect(prev.dx, lessThan(play.dx));
    expect(next.dx, greaterThan(play.dx));
    expect(more.left, greaterThan(next.dx));
    expect(more.right, closeTo(column.right, 1));
    // The volume track ends where the seek track does (track insets 24 and
    // 10 px, so the volume box is pulled in 14).
    final seekSlider = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerSeekSlider')),
    );
    final volumeSlider = tester.getRect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
        matching: find.byType(Slider),
      ),
    );
    expect(volumeSlider.right, closeTo(seekSlider.right - 14, 1));
    final tight = find.byKey(
      const ValueKey<String>('desktopMiniPlayerTightPlayback'),
    );
    // The fixture's cover is the placeholder `_MiniRemoteArt`, a ClipRRect
    // whose corners follow Mini Player Art Shape (circle), not Now Playing
    // Art Shape (square) or Artwork Shape (`cover`: square).
    final art = find.descendant(of: tight, matching: find.byType(ClipRRect));
    expect(
      tester.getTopLeft(art.first).dx,
      closeTo(tester.getTopLeft(tight).dx + 24, 1),
    );
    expect(
      tester.widget<ClipRRect>(art.first).borderRadius.resolve(null).topLeft.x,
      greaterThan(0),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop Mini Player cover uses Mini Player Art Shape, not Now '
      'Playing (OW1b)', (tester) async {
    await pumpTightMini(
      tester,
      extra: <Override>[
        coverArtShapeProvider.overrideWithValue('square'),
        nowPlayingArtShapeProvider.overrideWithValue('square'),
        miniPlayerArtShapeProvider.overrideWithValue('circle'),
      ],
    );
    final tight = find.byKey(
      const ValueKey<String>('desktopMiniPlayerTightPlayback'),
    );
    final clip = tester.widget<ClipRRect>(
      find.descendant(of: tight, matching: find.byType(ClipRRect)).first,
    );
    // Circle is the pill radius; Now Playing (square) would give zero.
    expect(clip.borderRadius, NavisRadius.pillAll);
  });

  testWidgets('560x360 radio Mini Player keeps Play on the axis, Stop right, '
      'More at the edge', (tester) async {
    await pumpTightMini(tester, playback: radioMiniPlayback);
    final column = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
    );
    final play = tester.getCenter(find.byTooltip('Pause'));
    final stop = tester.getCenter(find.byTooltip('Stop Radio'));
    final more = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerMoreButton')),
    );
    expect(find.byTooltip('Previous'), findsNothing);
    expect(play.dx, closeTo(column.center.dx, 1));
    expect(stop.dx, greaterThan(play.dx));
    expect(more.left, greaterThan(stop.dx));
    expect(more.right, closeTo(column.right, 1));
    expect(
      tester
          .widget<MarqueeText>(
            find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
          )
          .textAlign,
      TextAlign.start,
    );
    final live = tester.getRect(find.byType(Chip));
    expect(live.left, closeTo(column.left, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('560x360 Mini Player Pin and Return keep 40 px hit targets', (
    tester,
  ) async {
    await pumpTightMini(tester);
    for (final key in <String>[
      'miniPlayerAlwaysOnTop',
      'miniPlayerExitButton',
    ]) {
      final size = tester.getSize(find.byKey(ValueKey<String>(key)));
      expect(size.width, greaterThanOrEqualTo(40), reason: key);
      expect(size.height, greaterThanOrEqualTo(40), reason: key);
      expect(size.width, lessThanOrEqualTo(40.5), reason: key);
      expect(
        find
            .descendant(
              of: find.byKey(ValueKey<String>(key)),
              matching: find.byType(DecoratedBox),
            )
            .evaluate()
            .map((e) => (e.renderObject! as RenderBox).size)
            .contains(const Size.square(32)),
        isTrue,
        reason: '$key draws a 32 px disc',
      );
    }
    final surface = tester.getSize(
      find.byKey(const ValueKey<String>('desktopMiniPlayerSurface')),
    );
    final cluster = tester.getRect(
      find.byKey(const ValueKey<String>('miniPlayerFloatingWindowControls')),
    );
    expect(cluster.right, lessThanOrEqualTo(surface.width - 8));
    expect(tester.takeException(), isNull);
  });

  Future<void> pumpWideMini(
    WidgetTester tester, {
    Size size = const Size(720, 405),
    PlaybackSnapshot? playback,
    double textScale = 1,
    bool settle = true,
    List<Override> extra = const <Override>[],
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(
          desktopRuntime: true,
          playback: playback ?? snActivePlayback,
        ),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
        ...extra,
      ],
    );
    final app = UncontrolledProviderScope(
      container: container,
      child: testNavisApp,
    );
    await tester.pumpWidget(
      textScale == 1
          ? app
          : MediaQuery(
              data: MediaQueryData.fromView(tester.view)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: app,
            ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // A long title's marquee never settles.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }
  }

  testWidgets(
    '720x405 Mini Player song: Play on the seek axis, volume on the seek '
    'edge',
    (tester) async {
      await pumpWideMini(tester);
      final seek = tester.getRect(
        find.byKey(const ValueKey<String>('nowPlayingSeekSlider')),
      );
      final volume = tester.getRect(
        find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
      );
      final play = tester.getCenter(find.byTooltip('Pause'));
      expect(play.dx, closeTo(seek.center.dx, 1));
      expect(volume.right, closeTo(seek.right, 1));
      // One secondary row: the volume ends the action row.
      expect(
        volume.center.dy,
        closeTo(tester.getCenter(find.byTooltip('Like')).dy, 4),
      );
      expect(
        volume.left,
        greaterThan(tester.getRect(find.byTooltip('Settings')).right),
      );
      expect(volume.width, greaterThanOrEqualTo(120));
      // The title is start-aligned with the column, not centred.
      final titleText = find.descendant(
        of: find
            .descendant(
              of: find.byKey(
                const ValueKey<String>('compact-wide-player-page'),
              ),
              matching: find.byType(MarqueeText),
            )
            .first,
        matching: find.byType(RichText),
      );
      expect(tester.getRect(titleText.first).left, closeTo(seek.left, 1));
      // The wide cover follows Cover Shape.
      expect(
        tester
            .widget<CoverArtImage>(
              find.descendant(
                of: find.byKey(
                  const ValueKey<String>('compact-wide-player-page'),
                ),
                matching: find.byType(CoverArtImage),
              ),
            )
            .shape,
        ArtworkShapeRole.nowPlaying,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('720x405 radio Mini Player: EQ, Play and Stop on the slots, '
      'volume on its own full-width row', (tester) async {
    await pumpWideMini(tester, playback: radioMiniPlayback);
    final volume = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
    );
    final play = tester.getCenter(find.byTooltip('Pause'));
    final stop = tester.getCenter(find.byTooltip('Stop Radio'));
    final eq = tester.getCenter(
      find.byKey(const ValueKey<String>('nowPlayingEqualizerButton')),
    );
    expect(play.dx, closeTo(volume.center.dx, 1));
    expect(stop.dx, closeTo(volume.right - 24, 1));
    expect(eq.dx, closeTo(volume.left + 24, 1));
    expect(volume.top, greaterThan(play.dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('1000x600 Mini Player ends the action row with the volume', (
    tester,
  ) async {
    await pumpWideMini(tester, size: const Size(1000, 600));
    final seek = tester.getRect(
      find.byKey(const ValueKey<String>('nowPlayingSeekSlider')),
    );
    final volume = tester.getRect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerVolumeSlider')),
    );
    expect(
      volume.center.dy,
      closeTo(tester.getCenter(find.byTooltip('Like')).dy, 4),
    );
    expect(volume.right, closeTo(seek.right, 1));
    expect(
      tester.getCenter(find.byTooltip('Pause')).dx,
      closeTo(seek.center.dx, 1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('720x405 Mini Player title stays clear of Pin and Return', (
    tester,
  ) async {
    await pumpWideMini(
      tester,
      settle: false,
      extra: <Override>[
        songByIdProvider.overrideWith(
          (ref, songId) => Stream.value(
            songId == snLongMetadataSong.id ? snLongMetadataSong : null,
          ),
        ),
      ],
    );
    final cluster = tester.getRect(
      find.byKey(const ValueKey<String>('miniPlayerFloatingWindowControls')),
    );
    final title = tester.getRect(find.text(snLongMetadataSong.title).first);
    expect(title.overlaps(cluster), isFalse);
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale) in <(Size, double)>[
    (const Size(680, 360), 1.0),
    (const Size(1200, 720), 1.0),
    (const Size(720, 405), 1.3),
  ]) {
    testWidgets('Mini Player wide layout fits at ${size.width.toInt()}x'
        '${size.height.toInt()} text x$scale', (tester) async {
      await pumpWideMini(
        tester,
        size: size,
        textScale: scale,
        settle: scale == 1,
      );
      final seek = tester.getRect(
        find.byKey(const ValueKey<String>('nowPlayingSeekSlider')),
      );
      expect(
        tester.getCenter(find.byTooltip('Pause')).dx,
        closeTo(seek.center.dx, 1),
      );
      final volume = find.byKey(
        const ValueKey<String>('desktopMiniPlayerVolumeSlider'),
      );
      expect(volume, findsOneWidget);
      // One secondary row, with room to spare, at every size and text scale.
      expect(
        tester.getCenter(volume).dy,
        closeTo(tester.getCenter(find.byTooltip('Like')).dy, 4),
      );
      expect(tester.getRect(volume).right, closeTo(seek.right, 1));
      expect(tester.getSize(volume).width, greaterThanOrEqualTo(120));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('undersized Mini Player blocks the active layout safely', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(392, 184);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerUndersized')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('desktopMiniPlayerTightPlayback')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    await tester.pump(
      DesktopWindowController.resizeSettleInterval +
          const Duration(milliseconds: 1),
    );
  });

  testWidgets('Desktop resize gate blocks an invalid 799x599 workspace', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(799, 599);
    await tester.binding.setSurfaceSize(const Size(799, 599));
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      return tester.binding.setSurfaceSize(null);
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pump();
    await tester.pump(
      DesktopWindowController.resizeSettleInterval +
          const Duration(milliseconds: 1),
    );
    await tester.pump();

    expect(find.text('Switch to Mini Player'), findsOneWidget);
    expect(find.text('Restore Desktop Size'), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey<String>('desktopWindowTransitionGate')),
      matchesGoldenFile('goldens/desktop_resize_gate_799x599.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('short 799x444 Desktop resize gate keeps both actions visible', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(799, 444);
    await tester.binding.setSurfaceSize(const Size(799, 444));
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      return tester.binding.setSurfaceSize(null);
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pump();
    await tester.pump(
      DesktopWindowController.resizeSettleInterval +
          const Duration(milliseconds: 1),
    );
    await tester.pump();

    final switchAction = find.widgetWithText(
      FilledButton,
      'Switch to Mini Player',
    );
    final restoreAction = find.widgetWithText(
      OutlinedButton,
      'Restore Desktop Size',
    );
    expect(switchAction, findsOneWidget);
    expect(restoreAction, findsOneWidget);
    expect(tester.getRect(switchAction).top, greaterThanOrEqualTo(0));
    expect(
      tester.getRect(restoreAction).bottom,
      lessThanOrEqualTo(tester.view.physicalSize.height),
    );
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byKey(const ValueKey<String>('desktopWindowTransitionGate')),
      matchesGoldenFile('goldens/desktop_resize_gate_short_799x444.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('expanded Mini Player prompts before returning to Desktop View', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      return tester.binding.setSurfaceSize(null);
    });
    final windowController = DesktopWindowController.fallback(
      desktopRuntime: true,
    );
    await windowController.setMiniPlayerMode(true);
    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(desktopRuntime: true),
        desktopWindowControllerProvider.overrideWith((ref) => windowController),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pump();
    await tester.pump(
      DesktopWindowController.resizeSettleInterval +
          const Duration(milliseconds: 1),
    );
    await tester.pump();

    expect(find.text('Return to Desktop View'), findsWidgets);
    expect(find.text('Keep Mini Player'), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey<String>('desktopWindowTransitionGate')),
      matchesGoldenFile('goldens/mini_player_resize_gate_800x600.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  testWidgets('phone landscape falls back to bottom nav when height is tight', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 420);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsNothing);
    final libraryRailTile = find.byKey(
      const ValueKey<String>('compactRailNavTile-1'),
    );
    expect(libraryRailTile, findsOneWidget);
    final librarySemantics = tester.widget<Semantics>(libraryRailTile);
    expect(librarySemantics.properties.label, 'Library');
    expect(librarySemantics.properties.onTap, isNotNull);
    expect(find.byTooltip('Library'), findsOneWidget);

    await expectLater(
      find.byType(Overlay).first,
      matchesGoldenFile('goldens/compact_rail_before_tooltip.png'),
    );

    final tooltipState = tester.state<TooltipState>(
      find.ancestor(of: libraryRailTile, matching: find.byType(Tooltip)),
    );
    expect(tooltipState.ensureTooltipVisible(), isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    await expectLater(
      find.byType(Overlay).first,
      matchesGoldenFile('goldens/compact_rail_with_tooltip.png'),
    );

    // Advancing the clock also exposes the test environment's retrying
    // artist-info provider. Flush its initial retry before test teardown.
    await tester.pump(const Duration(milliseconds: 500));
  });

  testWidgets(
    'phone landscape rail uses compact nav without library sub-buttons',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 560);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(),
          showLikedPageProvider.overrideWithValue(true),
          showArtistsPageProvider.overrideWithValue(true),
          showPlaylistsPageProvider.overrideWithValue(true),
          showRadioPageProvider.overrideWithValue(true),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(find.byType(NavigationBar), findsNothing);

      await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('railLibrarySection-liked')),
        findsNothing,
      );
      expect(find.text('Library - Albums'), findsNothing);
      expect(find.byType(TabBar), findsOneWidget);
    },
  );

  group('player surfaces scroll a long title a few times, then rest', () {
    const suffix = ' (Edit)';
    final title = find.byWidgetPredicate(
      (w) => w is MarqueeText && w.text == snVersionedSong.title,
    );
    final scrolling = find.descendant(
      of: title,
      matching: find.byType(Transform),
    );

    Future<ProviderContainer> pumpShell(
      WidgetTester tester,
      Size size, {
      bool desktop = false,
      bool miniPlayer = false,
      bool reduceMotion = false,
      ValueNotifier<PlaybackSnapshot>? playing,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final windowController = DesktopWindowController.fallback(
        desktopRuntime: desktop,
      );
      if (miniPlayer) await windowController.setMiniPlayerMode(true);
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(
            desktopRuntime: desktop,
            playing: playing,
          ),
          if (desktop)
            desktopWindowControllerProvider.overrideWith(
              (ref) => windowController,
            ),
          songByIdProvider.overrideWith(
            (ref, songId) => Stream.value(switch (songId) {
              'song-1' => snVersionedSong,
              'song-2' => snVersionedSong.copyWith(
                id: 'song-2',
                title: 'Another Track Title That Is Far Too Long To Fit (Live)',
              ),
              _ => null,
            }),
          ),
        ],
      );
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData.fromView(tester.view)
              .copyWith(disableAnimations: reduceMotion),
          child: UncontrolledProviderScope(
            container: container,
            child: testNavisApp,
          ),
        ),
      );
      // Short pumps: the title must be seen before its first pass ends.
      for (var i = 0; i < 12 && title.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      return container;
    }

    Future<void> expectScrollsThenRests(WidgetTester tester) async {
      expect(title, findsOneWidget);
      expect(find.text(suffix), findsOneWidget);
      expect(scrolling, findsNothing);
      await tester.pump(kMarqueeStartPause + const Duration(milliseconds: 500));
      expect(scrolling, findsOneWidget);
      await tester.pumpAndSettle();
      expect(scrolling, findsNothing);
      expect(find.text(suffix), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    testWidgets('phone mini player', (tester) async {
      await pumpShell(tester, const Size(390, 844));
      await expectScrollsThenRests(tester);
      await tester.pump(const Duration(milliseconds: 201));
    });

    testWidgets('phone mini player is still with reduced motion', (
      tester,
    ) async {
      await pumpShell(tester, const Size(390, 844), reduceMotion: true);
      await tester.pump(kMarqueeStartPause + const Duration(seconds: 1));
      expect(title, findsOneWidget);
      expect(scrolling, findsNothing);
      expect(find.text(suffix), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 201));
    });

    testWidgets('a track change mid-scroll restarts the new title', (
      tester,
    ) async {
      final playing = ValueNotifier<PlaybackSnapshot>(snActivePlayback);
      await pumpShell(tester, const Size(390, 844), playing: playing);
      await tester.pump(kMarqueeStartPause + const Duration(milliseconds: 500));
      expect(scrolling, findsOneWidget);

      playing.value = snActivePlayback.copyWith(
        currentSongId: 'song-2',
        currentIndex: 1,
      );
      final next = find.byWidgetPredicate(
        (w) => w is MarqueeText && w.text.startsWith('Another Track'),
      );
      for (var i = 0; i < 12 && next.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(next, findsOneWidget);
      expect(
        find.descendant(of: next, matching: find.byType(Transform)),
        findsNothing,
      );
      expect(find.text(' (Live)'), findsOneWidget);
      await tester.pump(kMarqueeStartPause + const Duration(milliseconds: 500));
      expect(
        find.descendant(of: next, matching: find.byType(Transform)),
        findsOneWidget,
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 201));
    });

    testWidgets('desktop player bar loops under the pointer only', (
      tester,
    ) async {
      await pumpShell(tester, const Size(1000, 600), desktop: true);
      await expectScrollsThenRests(tester);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(title));
      await tester.pump(const Duration(milliseconds: 50));
      // Far past two passes: it is still moving.
      await tester.pump(const Duration(seconds: 40));
      expect(tester.binding.hasScheduledFrame, isTrue);

      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(scrolling, findsNothing);
      expect(find.text(suffix), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 201));
    });

    testWidgets('desktop Mini Player title and its key', (tester) async {
      await pumpShell(
        tester,
        const Size(560, 360),
        desktop: true,
        miniPlayer: true,
      );
      expect(
        find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
        findsOneWidget,
      );
      expect(
        tester.widget<MarqueeText>(
          find.byKey(const ValueKey<String>('desktopMiniPlayerTitle')),
        ),
        isA<MarqueeText>().having((m) => m.passes, 'passes', 2),
      );
      await expectScrollsThenRests(tester);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(title));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(seconds: 40));
      expect(tester.binding.hasScheduledFrame, isTrue);
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 201));
    });
  });

  testWidgets('phone MiniPlayerStrip rendering is pinned', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(),
        // Floating + the capsule merges (#1325): pin the split card here.
        appSettingsProvider.overrideWithValue(
          AsyncData(
            const AppSettingsModel.defaults().copyWith(navBarStyle: 'docked'),
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    await expectLater(
      find.byKey(const ValueKey<String>('appShellScaffold')),
      matchesGoldenFile('goldens/phone_mini_player_strip_390x844.png'),
    );
    await tester.pump(const Duration(milliseconds: 201));
  });

  // Pumps the phone shell and records every render object laid out while
  // [body] runs; the page and the nav bar must never be among them.
  Future<void> withLayoutProbe(
    WidgetTester tester,
    Future<void> Function(
      ProviderContainer container,
      List<String> layouts,
      void Function() expectChromeUntouched,
    )
    body, {
    AppSettingsModel? settings,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(),
        if (settings != null)
          appSettingsProvider.overrideWithValue(AsyncData(settings)),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    final pageId = describeIdentity(
      tester.renderObject(find.byType(HomeScreen)),
    );
    final navBarId = describeIdentity(
      tester.renderObject(find.byType(NavigationBar)),
    );
    final navBarHeight = tester.getSize(find.byType(NavigationBar)).height;
    final bodyHeight = tester.getSize(find.byType(HomeScreen)).height;

    final layouts = <String>[];
    final originalDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null && message.contains('Laying out')) {
        layouts.add(message);
      }
    };
    debugPrintLayouts = true;

    void expectChromeUntouched() {
      // The nav bar keeps its layout size; it only moves and fades.
      expect(tester.getSize(find.byType(NavigationBar)).height, navBarHeight);
      expect(tester.getSize(find.byType(HomeScreen)).height, bodyHeight);
      for (final id in [pageId, navBarId]) {
        expect(
          layouts.where((line) => line.contains(id)),
          isEmpty,
          reason: '$id re-laid out while the sheet moved',
        );
      }
    }

    try {
      await body(container, layouts, expectChromeUntouched);
    } finally {
      debugPrintLayouts = false;
      debugPrint = originalDebugPrint;
    }
  }

  testWidgets(
    'animating the player sheet never re-lays out the page behind it',
    (tester) => withLayoutProbe(tester, (
      container,
      layouts,
      expectChromeUntouched,
    ) async {
      Future<void> animate(VoidCallback trigger) async {
        layouts.clear();
        trigger();
        var frames = 0;
        do {
          await tester.pump(const Duration(milliseconds: 16));
          expectChromeUntouched();
        } while (tester.binding.hasScheduledFrame && ++frames < 40);
        expect(frames, greaterThan(3), reason: 'the sheet should animate');
        // The sheet itself is laid out every tick, so the probe is live.
        expect(layouts, isNotEmpty);
      }

      await animate(container.read(playerOverlayStackProvider.notifier).expand);
      await animate(
        container.read(playerOverlayStackProvider.notifier).collapse,
      );
    }),
  );

  testWidgets(
    'dragging the player sheet with a finger never re-lays out the page or '
    'the nav bar',
    (tester) => withLayoutProbe(tester, (
      container,
      layouts,
      expectChromeUntouched,
    ) async {
      bool nowPlayingOpen() => container
          .read(playerOverlayStackProvider)
          .contains(PlayerOverlayRoute.nowPlaying);
      // The mini player sits right above the nav bar.
      final miniPlayer = Offset(
        195,
        tester.getTopLeft(find.byType(NavigationBar)).dy - 32,
      );

      Future<void> drag(Offset from, double dy, {required bool opens}) async {
        layouts.clear();
        final gesture = await tester.startGesture(from);
        for (var i = 0; i < 20; i++) {
          await gesture.moveBy(Offset(0, dy / 20));
          await tester.pump(const Duration(milliseconds: 16));
          expectChromeUntouched();
        }
        // Mid-drag the sheet is following the finger and is laid out.
        expect(layouts, isNotEmpty);
        expect(nowPlayingOpen(), !opens, reason: 'not before release');
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 16));
        expect(nowPlayingOpen(), opens, reason: 'reported at release');
        await tester.pumpAndSettle();
        expectChromeUntouched();
      }

      await drag(miniPlayer, -500, opens: true);
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      await drag(const Offset(195, 300), 500, opens: false);
    }),
  );

  testWidgets('a Floating drag never re-lays out the page or the nav bar', (
    tester,
  ) {
    return withLayoutProbe(
      tester,
      (container, layouts, expectChromeUntouched) async {
        final card = tester.getCenter(
          find.byKey(const ValueKey<String>('miniPlayerSwipeSemantics')),
        );
        layouts.clear();
        final gesture = await tester.startGesture(card);
        for (var i = 0; i < 20; i++) {
          await gesture.moveBy(const Offset(0, -25));
          await tester.pump(const Duration(milliseconds: 16));
          expectChromeUntouched();
        }
        expect(layouts, isNotEmpty);
        await gesture.up();
        await tester.pumpAndSettle();
        expect(
          container.read(playerOverlayStackProvider),
          contains(PlayerOverlayRoute.nowPlaying),
        );
        expectChromeUntouched();
      },
      settings: const AppSettingsModel.defaults().copyWith(
        miniPlayerStyle: 'floating',
      ),
    );
  });

  testWidgets('expanded phone player covers the whole screen and the nav bar '
      'is hidden, unreachable and keeps its size', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    double navBarOpacity() => snNavBarOpacity(tester);
    final navBarSize = tester.getSize(find.byType(NavigationBar));
    bool navBarInSemantics() => snNavBarInSemantics(tester);
    expect(navBarOpacity(), 1);
    expect(navBarInSemantics(), isTrue);

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    expect(
      tester.getRect(find.byType(NowPlayingScreen)),
      const Rect.fromLTWH(0, 0, 390, 844),
    );
    expect(navBarOpacity(), 0);
    expect(
      navBarInSemantics(),
      isFalse,
      reason: 'not reachable by screen readers',
    );
    expect(tester.getSize(find.byType(NavigationBar)), navBarSize);
    expect(
      find.ancestor(
        of: find.byType(NavigationBar),
        matching: find.byWidgetPredicate(
          (widget) => widget is IgnorePointer && widget.ignoring,
        ),
      ),
      findsOneWidget,
    );

    container.read(playerOverlayStackProvider.notifier).collapse();
    await tester.pumpAndSettle();

    expect(navBarOpacity(), 1);
    expect(navBarInSemantics(), isTrue);
    expect(tester.getSize(find.byType(NavigationBar)), navBarSize);
    semantics.dispose();
  });

  for (final scale in [2.0, 3.1]) {
    testWidgets('phone mini player is usable at ${scale}x text', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      final container = snCreateContainerWithDatabase(
        overrides: snAuthenticatedShellOverrides(),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      // The portrait strip has no Previous/Next buttons (#559: swipes and
      // semantics actions instead); Play/Pause is the one button left.
      expect(find.byTooltip('Pause'), findsWidgets);
      // Only the mini player's own button is held to the iOS target size.
      final size = tester.getSize(find.byTooltip('Pause').first);
      expect(size.shortestSide, greaterThanOrEqualTo(44), reason: 'Pause');
      semantics.dispose();
    });
  }

  for (final compactWide in [false, true]) {
    testWidgets(
      'mini player title text scale ${compactWide ? "fits the compact-wide strip (capped at 1.5x)" : "is capped at 1.6x in the phone strip"}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = compactWide
            ? const Size(844, 390)
            : const Size(390, 844);
        tester.platformDispatcher.textScaleFactorTestValue = 3.1;
        addTearDown(() {
          tester.view.reset();
          tester.platformDispatcher.clearTextScaleFactorTestValue();
        });
        final container = snCreateContainerWithDatabase(
          overrides: snAuthenticatedShellOverrides(),
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();

        final title = find
            .descendant(
              of: find.byWidgetPredicate(
                (w) => w.runtimeType.toString() == '_MiniPlayerStrip',
              ),
              matching: find.byWidgetPredicate(
                (w) => w is Text && w.style?.fontWeight == FontWeight.w600,
              ),
            )
            .first;
        final scale = MediaQuery.textScalerOf(tester.element(title)).scale(10);
        if (compactWide) {
          expect(scale, lessThanOrEqualTo(15.01));
          // The login screen's own overflow at this text size is not under
          // test; check the strip's lines instead of the exception.
          tester.takeException();
          final strip = tester.getRect(
            find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == '_MiniPlayerStrip',
            ),
          );
          for (final text
              in find
                  .descendant(
                    of: find.byWidgetPredicate(
                      (w) => w.runtimeType.toString() == '_MiniPlayerStrip',
                    ),
                    matching: find.byType(Text),
                  )
                  .evaluate()
                  .map((e) => e.widget)) {
            expect(
              tester.getRect(find.byWidget(text)).bottom,
              lessThanOrEqualTo(strip.bottom + 0.5),
            );
          }
        } else {
          expect(scale, lessThanOrEqualTo(16.01));
        }
        await tester.pump(const Duration(milliseconds: 201));
      },
    );
  }

  group('every way of closing Now Playing brings the nav bar back', () {
    // Every scenario opens Now Playing from the mini player and ends with the
    // nav bar shown, hit-testable and in semantics. Frames run at 60 Hz: the
    // 100 ms steps of `pumpAndSettle` skip the tiny last steps of a spring
    // settle that a real device renders.
    void scenario(
      String name,
      Future<void> Function(WidgetTester tester, ProviderContainer container)
      body, {
      bool reduceMotion = false,
    }) {
      testWidgets(name, (tester) async {
        final semantics = tester.ensureSemantics();
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        if (reduceMotion) {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(disableAnimations: true);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
        }
        final container = snCreateContainerWithDatabase(
          overrides: snAuthenticatedShellOverrides(),
        );
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        snExpectNavBarShown(tester);

        await tester.tapAt(snMiniPlayerPoint(tester));
        await snSettleAtFrameRate(tester);
        expect(container.read(playerSheetExpandedProvider), isTrue);
        expect(snNavBarOpacity(tester), 0);
        expect(snNavBarInSemantics(tester), isFalse);

        await body(tester, container);
        semantics.dispose();
      });
    }

    scenario('Back', (tester, container) async {
      await tester.binding.handlePopRoute();
      await snSettleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      snExpectNavBarShown(tester);
    });

    scenario('system predictive back', (tester, container) async {
      // Android sends start, progress and commit over this channel; with no
      // route to pop under the shell, the binding turns the commit into a
      // normal back.
      Future<void> send(String method, [Object? arguments]) async {
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/backgesture',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, arguments),
          ),
          (_) {},
        );
      }

      const event = <String, Object?>{
        'touchOffset': <double>[2, 400],
        'progress': 0.0,
        'swipeEdge': 0,
      };
      await send('startBackGesture', event);
      await send('updateBackGestureProgress', {...event, 'progress': 0.5});
      await send('commitBackGesture');
      await snSettleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      snExpectNavBarShown(tester);
    });

    scenario('slow swipe down', (tester, container) async {
      final gesture = await tester.startGesture(const Offset(195, 300));
      for (var i = 0; i < 20; i++) {
        await gesture.moveBy(const Offset(0, 25));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await gesture.up();
      await snSettleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      snExpectNavBarShown(tester);
    });

    scenario('fling down', (tester, container) async {
      await tester.flingFrom(
        const Offset(195, 300),
        const Offset(0, 500),
        2500,
      );
      await snSettleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      snExpectNavBarShown(tester);
    });

    scenario('programmatic collapse from elsewhere', (tester, container) async {
      container.read(playerOverlayStackProvider.notifier).collapse();
      await snSettleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      snExpectNavBarShown(tester);
    });

    scenario('reduced motion', reduceMotion: true, (tester, container) async {
      await tester.binding.handlePopRoute();
      await snSettleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      snExpectNavBarShown(tester);
    });

    scenario('re-opening right after a close, then closing again', (
      tester,
      container,
    ) async {
      final overlay = container.read(playerOverlayStackProvider.notifier);

      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 100));
      expect(container.read(playerSheetExpandedProvider), isFalse);
      overlay.expand();
      await snSettleAtFrameRate(tester);
      expect(container.read(playerSheetExpandedProvider), isTrue);
      expect(snNavBarOpacity(tester), 0, reason: 'covered again');
      expect(snNavBarInSemantics(tester), isFalse);

      await tester.binding.handlePopRoute();
      await snSettleAtFrameRate(tester);

      expect(container.read(playerSheetExpandedProvider), isFalse);
      snExpectNavBarShown(tester);
    });

    scenario('the merged bar fades in where it rests over the tail of a '
        'collapse', (tester, container) async {
      final bar = find.byType(NavigationBar);
      const shownTop = 844.0 - snCapsuleSlot;
      expect(tester.getTopLeft(bar).dy, shownTop);
      expect(snNavBarOpacity(tester), 0);

      container.read(playerOverlayStackProvider.notifier).collapse();
      final midFade = <double>[];
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.getTopLeft(bar).dy, shownTop, reason: 'no slide');
        final opacity = snNavBarOpacity(tester);
        if (opacity > 0 && opacity < 1) midFade.add(opacity);
      }
      expect(midFade, isNotEmpty, reason: 'it is not a cut');
      snExpectNavBarShown(tester);
      expect(tester.getTopLeft(bar).dy, shownTop);
    });
  });

  testWidgets('mid-drag the player panel covers the nav bar: taps there reach '
      'the panel and the bar fades away', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    double navBarOpacity() => snNavBarOpacity(tester);
    final navBar = tester.renderObject(find.byType(NavigationBar));
    final navBarCenter = tester.getCenter(find.byType(NavigationBar));
    final miniPlayer = Offset(195, navBarCenter.dy - 80 / 2 - 32);

    final gesture = await tester.startGesture(miniPlayer);
    var previous = 1.0;
    for (final dy in [-40.0, -40.0, -40.0]) {
      await gesture.moveBy(Offset(0, dy));
      await tester.pump(const Duration(milliseconds: 16));
      final targets = tester
          .hitTestOnBinding(navBarCenter)
          .path
          .map((entry) => entry.target);
      expect(targets, isNot(contains(navBar)), reason: 'bar must not be hit');
      expect(
        targets,
        contains(tester.renderObject(find.byType(NowPlayingScreen))),
        reason: 'the panel takes the tap',
      );

      // The bar slides down and fades with the first 15% of the drag, and is
      // gone once the panel has covered it for good.
      expect(navBarOpacity(), lessThan(previous));
      previous = navBarOpacity();
    }
    expect(navBarOpacity(), 0);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('expanded Now Playing keeps its controls above the bottom system '
      'inset now that the nav bar no longer sits under it', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    const inset = 34.0;
    tester.view
      ..padding = const FakeViewPadding(bottom: inset)
      ..viewPadding = const FakeViewPadding(bottom: inset);
    addTearDown(() {
      tester.view
        ..resetPhysicalSize()
        ..resetDevicePixelRatio()
        ..resetPadding()
        ..resetViewPadding();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    expect(
      tester.getRect(find.byType(NowPlayingScreen)),
      const Rect.fromLTWH(0, 0, 390, 844),
    );
    final buttons = find.descendant(
      of: find.byType(NowPlayingScreen),
      matching: find.byType(IconButton),
    );
    expect(buttons, findsWidgets);
    for (final rect in buttons.evaluate().map(
      (e) => tester.getRect(find.byWidget(e.widget)),
    )) {
      expect(rect.bottom, lessThanOrEqualTo(844 - inset));
    }
  });

  testWidgets('expanded player uses bottom-sheet mode on phone', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(599, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isTrue);
    expect(find.byType(ExpandablePlayerSheet), findsOneWidget);
  });

  testWidgets('phone Now Playing follows a settled seek the shell ignores', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(599, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(),
        playerStateProvider.overrideWith(
          (ref) => ref.watch(snMutablePlaybackProvider),
        ),
        playbackPositionProvider.overrideWith(
          (ref) => Stream<Duration>.value(const Duration(seconds: 61)),
        ),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();
    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    final playback = container.read(snMutablePlaybackProvider.notifier);
    playback.snapshot = snActivePlayback.copyWith(
      pendingSeekPosition: const Duration(seconds: 60),
    );
    await tester.pump();
    expect(find.text('1:00'), findsOneWidget);

    // Settling the seek changes no field the shell rebuilds for.
    playback.snapshot = snActivePlayback.copyWith(
      position: const Duration(seconds: 60),
    );
    await tester.pump();
    expect(find.text('1:00'), findsNothing);
    expect(find.text('1:01'), findsOneWidget);
  });

  testWidgets('expanded player uses embedded now-playing mode on rail', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isTrue);
    expect(find.byType(NowPlayingScreen), findsOneWidget);
    expect(find.byType(ExpandablePlayerSheet), findsNothing);
  });

  testWidgets('expanded player keeps sheet mode on medium tablet', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpAndSettle();

    expect(container.read(playerSheetExpandedProvider), isTrue);
    expect(find.byType(ExpandablePlayerSheet), findsOneWidget);
  });

  testWidgets(
    'keeps deep settings route stable while resizing across layouts',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(599, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = snCreateContainerWithDatabase(
        overrides: snAuthenticatedShellOverrides(),
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final router = container.read(appRouterProvider);
      router.go('/settings/cache');
      await tester.pumpAndSettle();
      expect(find.text('Storage & Cache'), findsWidgets);

      const transitions = <Size>[
        Size(700, 1000),
        Size(1024, 1000),
        Size(1280, 1000),
        Size(1700, 1000),
        Size(599, 1000),
      ];

      for (final size in transitions) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();

        expect(find.text('Storage & Cache'), findsWidgets);
      }
    },
  );

  testWidgets('preserves active search branch through display transitions', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(599, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.search).first);
    await tester.pumpAndSettle();
    expect(find.byType(SearchScreen), findsOneWidget);

    tester.view.physicalSize = const Size(700, 1000);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(SearchScreen), findsOneWidget);

    tester.view.physicalSize = const Size(1024, 1000);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(SearchScreen), findsOneWidget);

    tester.view.physicalSize = const Size(1280, 1000);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byType(SearchScreen), findsOneWidget);

    tester.view.physicalSize = const Size(599, 1000);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(SearchScreen), findsOneWidget);
  });

  for (final radio in <bool>[true, false]) {
    testWidgets(
      'speed hotkeys ${radio ? 'do nothing during radio' : 'still change speed for songs'}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1000, 1000);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        final recorder = SnRecordingAdjustments();
        final container = snCreateContainerWithDatabase(
          overrides: <Override>[
            ...snAuthenticatedShellOverrides(desktopRuntime: true),
            playbackAdjustmentsProvider.overrideWith(() => recorder),
            playbackAdjustmentCapabilitiesProvider.overrideWithValue(
              PlaybackAdjustmentCapabilities.android,
            ),
            playerStateProvider.overrideWith(
              (ref) => ref.watch(snMutablePlaybackProvider),
            ),
          ],
        );
        if (radio) {
          container
              .read(snMutablePlaybackProvider.notifier)
              .snapshot = snActivePlayback.copyWith(
            radioStation: const RadioStationMetadata(
              stationId: 'radio-1',
              stationName: 'Test Radio',
              streamUrl: 'https://example.com/radio',
            ),
          );
        }
        await tester.pumpWidget(
          UncontrolledProviderScope(container: container, child: testNavisApp),
        );
        await tester.pumpAndSettle();
        await container.read(playbackAdjustmentsProvider.future);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.period);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump(const Duration(milliseconds: 100));

        expect(recorder.calls.length, radio ? 0 : 1);
        expect(
          find.textContaining('Playback speed'),
          radio ? findsNothing : findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 2));
      },
    );
  }

  testWidgets('desktop shortcuts stay active on compact desktop widths', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 1000);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final container = snCreateContainerWithDatabase(
      overrides: snAuthenticatedShellOverrides(desktopRuntime: true),
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    expect(container.read(queueOverlayVisibleProvider), isFalse);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(container.read(queueOverlayVisibleProvider), isTrue);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(container.read(queueOverlayVisibleProvider), isFalse);
  });

  testWidgets(
    'touch rail library button and page picker navigate consistently',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1024, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(),
          showLikedPageProvider.overrideWithValue(true),
          showArtistsPageProvider.overrideWithValue(true),
          showPlaylistsPageProvider.overrideWithValue(true),
          showRadioPageProvider.overrideWithValue(true),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      final libraryMain = find.byKey(const ValueKey('railNavTile-1'));
      expect(libraryMain, findsOneWidget);

      await tester.tap(libraryMain);
      await tester.pumpAndSettle();

      // Touch layouts have no rail sub-links: the page owns its title picker.
      expect(find.byType(TabBar), findsNothing);
      expect(container.read(librarySectionProvider), LibrarySection.albums);

      await tester.tap(
        find.byKey(const ValueKey<String>('libraryPagePickerButton')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('libraryPagePickerRow-liked')),
      );
      await tester.pumpAndSettle();

      expect(container.read(librarySectionProvider), LibrarySection.liked);

      // Re-selecting Library keeps the section it was showing.
      await tester.tap(libraryMain);
      await tester.pumpAndSettle();
      expect(container.read(librarySectionProvider), LibrarySection.liked);
      final router = container.read(appRouterProvider);
      expect(router.state.uri.toString(), AppRoutes.librarySection('liked'));

      // So does returning from another tab.
      await tester.tap(find.byKey(const ValueKey('railNavTile-0')));
      await tester.pumpAndSettle();
      await tester.tap(libraryMain);
      await tester.pumpAndSettle();
      expect(container.read(librarySectionProvider), LibrarySection.liked);

      // A Library location names its section.
      router.go(AppRoutes.librarySection('albums'));
      await tester.pumpAndSettle();
      expect(container.read(librarySectionProvider), LibrarySection.albums);
    },
  );

  group('touch Library page picker route sync (L1a)', () {
    final button = find.byKey(
      const ValueKey<String>('libraryPagePickerButton'),
    );
    final pill = find.byKey(const ValueKey<String>('libraryPageDashActive'));

    Future<ProviderContainer> pump(WidgetTester tester) async {
      setAdaptiveTestViewport(tester, const Size(390, 844));
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(),
          showLikedPageProvider.overrideWithValue(true),
          showArtistsPageProvider.overrideWithValue(true),
          showGenresPageProvider.overrideWithValue(true),
          showPlaylistsPageProvider.overrideWithValue(true),
          showRadioPageProvider.overrideWithValue(true),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      return container;
    }

    String title(WidgetTester tester) => tester
        .widget<Text>(find.descendant(of: button, matching: find.byType(Text)))
        .data!;

    int pillIndex(WidgetTester tester) {
      final x = tester.getCenter(pill).dx;
      var best = 0;
      var distance = double.infinity;
      for (var i = 0; i < 6; i++) {
        final d =
            (tester
                        .getCenter(
                          find.byKey(ValueKey<String>('libraryPageDash-$i')),
                        )
                        .dx -
                    x)
                .abs();
        if (d < distance) {
          best = i;
          distance = d;
        }
      }
      return best;
    }

    int pagerIndex(WidgetTester tester) =>
        tester.widget<TabBarView>(find.byType(TabBarView)).controller!.index;

    String location(ProviderContainer container) =>
        container.read(appRouterProvider).state.uri.toString();

    testWidgets('a deep link to genres shows title, pill and pager on it', (
      tester,
    ) async {
      final container = await pump(tester);
      container.read(appRouterProvider).go(AppRoutes.librarySection('genres'));
      await tester.pumpAndSettle();

      expect(find.byType(TabBar), findsNothing);
      expect(title(tester), 'Genres');
      expect(pillIndex(tester), 3);
      expect(pagerIndex(tester), 3);
      expect(container.read(librarySectionProvider), LibrarySection.genres);
    });

    testWidgets('picking a page writes it to the location', (tester) async {
      final container = await pump(tester);
      container.read(appRouterProvider).go(AppRoutes.library);
      await tester.pumpAndSettle();

      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('libraryPagePickerRow-radio')),
      );
      await tester.pumpAndSettle();

      expect(location(container), AppRoutes.librarySection('radio'));
      expect(title(tester), 'Radio');
      expect(pillIndex(tester), 5);
      expect(pagerIndex(tester), 5);
    });

    testWidgets('swiping the pager updates the location and the header', (
      tester,
    ) async {
      final container = await pump(tester);
      container.read(appRouterProvider).go(AppRoutes.library);
      await tester.pumpAndSettle();

      await tester.fling(find.byType(TabBarView), const Offset(-300, 0), 1500);
      await tester.pumpAndSettle();

      expect(location(container), AppRoutes.librarySection('liked'));
      expect(container.read(librarySectionProvider), LibrarySection.liked);
      expect(title(tester), 'Liked');
      expect(pillIndex(tester), 1);
    });
  });

  testWidgets(
    'desktop-wide sidebar keeps library subsection navigation visible',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          showLikedPageProvider.overrideWithValue(true),
          showArtistsPageProvider.overrideWithValue(true),
          showPlaylistsPageProvider.overrideWithValue(true),
          showRadioPageProvider.overrideWithValue(true),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('railLibrarySection-liked')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the sidebar highlights a Library section only on the Library page',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 1000);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(desktopRuntime: true),
          showRadioPageProvider.overrideWithValue(true),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pumpAndSettle();
      FontWeight? albumsWeight() => tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('railLibrarySection-albums')),
              matching: find.byType(Text),
            ),
          )
          .style
          ?.fontWeight;

      await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
      await tester.pumpAndSettle();
      expect(albumsWeight(), FontWeight.w700);

      final router = container.read(appRouterProvider);
      router.go(AppRoutes.album('missing-album'));
      // The album page keeps a loading animation running.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(albumsWeight(), FontWeight.w500);

      router.go(AppRoutes.library);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(albumsWeight(), FontWeight.w700);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('tight vertical rail falls back to tabbed library navigation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 600);
    // The player left the rail, so the Library sections now fit inline even at
    // the old 1024x640 (the rail gained the player's 170 px); only large text
    // makes the rail this tight. Playback stays active: the strip grows with
    // the text instead of overflowing.
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    });

    final container = snCreateContainerWithDatabase(
      overrides: <Override>[
        ...snAuthenticatedShellOverrides(),
        showLikedPageProvider.overrideWithValue(true),
        showArtistsPageProvider.overrideWithValue(true),
        showPlaylistsPageProvider.overrideWithValue(true),
        showRadioPageProvider.overrideWithValue(true),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: testNavisApp),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('railNavTile-1')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('railLibrarySection-liked')),
      findsNothing,
    );
    expect(find.text('Library - Albums'), findsNothing);
    expect(find.byType(TabBar), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('libraryPagePickerButton')),
        matching: find.text('Albums'),
      ),
      findsOneWidget,
    );
  });

  for (final owned in <bool>[true, false]) {
    testWidgets('the queue cover prefetch asks '
        '${owned ? 'the owner' : 'no other server'}', (tester) async {
      final cache = RecordingCoverCache();
      final playing = ValueNotifier<PlaybackSnapshot>(snActivePlayback);
      addTearDown(playing.dispose);
      final container = snCreateContainerWithDatabase(
        overrides: <Override>[
          ...snAuthenticatedShellOverrides(playing: playing),
          ...connectedCoverServer(cache, idKey: owned ? 'key' : ''),
        ],
      );
      await tester.runAsync(
        () => container.read(navisDatabaseProvider).libraryDao.upsertAlbums(
          <AlbumsTableCompanion>[
            AlbumsTableCompanion.insert(id: 'album', name: 'Album'),
          ],
        ),
      );
      await tester.runAsync(
        () => container.read(navisDatabaseProvider).libraryDao.upsertSongs(
          <SongsTableCompanion>[
            SongsTableCompanion.insert(
              id: 'song-2',
              title: 'Two',
              albumId: const Value('album'),
              artistName: const Value('Artist'),
              albumName: const Value('Album'),
              duration: const Value(180),
              coverArt: const Value('12~key'),
            ),
          ],
        ),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(container: container, child: testNavisApp),
      );
      await tester.pump();
      // The shell prefetches when the queue position changes.
      playing.value = snActivePlayback.copyWith(currentIndex: 1);
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }

      if (!owned) {
        expect(cache.downloads, isEmpty);
      } else {
        final request = cache.downloads.single;
        expect(Uri.parse(request.url).queryParameters['id'], '12');
        expect(request.key, startsWith('12~key:'));
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
