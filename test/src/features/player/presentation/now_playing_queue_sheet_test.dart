import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_queue_sheet.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/player/presentation/queue_sheet_drag.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/haptics_spy.dart';

class _QueueSpy extends QueueController {
  new(this.ids);
  final List<String> ids;

  @override
  List<String> build() => ids;

  @override
  Future<void> playFromIndex(int index) async {}
}

/// QP1 P1: the NPW1 sheet on its own: progressive rows under a slow drag and
/// the hidden-rest mode (no host mounts it yet).
void main() {
  Finder byKey(String key) => find.byKey(ValueKey<String>(key));
  final controlsKey = GlobalKey();

  /// A half stop for [body] with three rows (no header block: P2a's relay
  /// tests only need the stop).
  ({double top, int rows, double slack}) nowPlayingUpNextHalfStop(
    BuildContext context,
    double body,
  ) => (
    top: body - nowPlayingUpNextPeekHeight(context, 4, compact: true),
    rows: 4,
    slack: 0.0,
  );
  final upNextHeader = find.text('Up Next');

  // The key the sheet mounts under; a test changes it to swap the instance.
  final sheetId = ValueNotifier<String>('sheet');

  Future<ProviderContainer> pumpSheet(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double text = 1,
    int length = 12,
    int current = 1,
    bool hidden = false,
    int? halfRows,
    bool reduceMotion = false,
    VoidCallback? onBelowTap,
    double inset = 0,
    PlayerSheetInnerDrag? relay,
    bool withHalf = false,
    bool withBlock = false,
  }) async {
    tester.view.physicalSize = Size(size.width, size.height + inset);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    sheetId.value = 'sheet';
    final ids = <String>[for (var i = 1; i <= length; i++) 'song-$i'];
    final snapshot = PlaybackSnapshot(
      queueSongIds: ids,
      currentSongId: 'song-${current + 1}',
      currentIndex: current,
      playing: true,
      processingState: AudioProcessingState.ready,
      position: Duration.zero,
      duration: const Duration(minutes: 3),
      bufferedPosition: Duration.zero,
      shuffleMode: AudioServiceShuffleMode.none,
      repeatMode: AudioServiceRepeatMode.none,
    );
    final container = ProviderContainer(
      overrides: <Override>[
        playerStateProvider.overrideWithValue(snapshot),
        appSettingsProvider.overrideWithValue(
          const AsyncData(AppSettingsModel.defaults()),
        ),
        queueProvider.overrideWith(() => _QueueSpy(ids)),
        songByIdProvider.overrideWith(
          (ref, id) => Stream<SongsTableData?>.value(
            SongsTableData(
              isProvisional: false,
              isExternal: false,
              id: id,
              title: 'Track $id',
              albumId: 'album',
              artistName: 'Artist',
              albumName: 'Album',
              duration: 180,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(playerOverlayStackProvider.notifier).expand();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: navisLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(text),
              disableAnimations: reduceMotion,
            ),
            child: child!,
          ),
          home: Scaffold(
            body: ValueListenableBuilder<String>(
              valueListenable: sheetId,
              builder: (context, id, _) {
                final body = size.height;
                final stop = hidden
                    ? nowPlayingPeekStopFit(context, bodyHeight: body)
                    : withHalf
                    ? nowPlayingUpNextHalfStop(context, body)
                    : halfRows == null
                    ? null
                    : (
                        top:
                            body -
                            nowPlayingUpNextPeekHeight(
                              context,
                              halfRows,
                              compact: true,
                            ),
                        rows: halfRows,
                        slack: 0.0,
                      );
                final peekRows = hidden ? 0 : 2;
                return Stack(
                  children: <Widget>[
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: TextButton(
                        key: const ValueKey<String>('below'),
                        onPressed: onBelowTap ?? () {},
                        child: const Text('Below'),
                      ),
                    ),
                    // The controls the relay claims from, above the peek.
                    Positioned(
                      left: 0,
                      right: 0,
                      top: body - 400,
                      height: 100,
                      child: SizedBox(
                        key: controlsKey,
                        child: const Center(child: Text('Controls')),
                      ),
                    ),
                    // The host's body: the screen less the inset strip.
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: body,
                      child: NowPlayingQueueSheet(
                        key: ValueKey<String>(id),
                        hiddenRest: hidden,
                        halfTop: stop?.top,
                        halfBlock: withBlock
                            ? const SizedBox(height: 40)
                            : null,
                        halfRows: stop?.rows ?? 0,
                        peekRows: peekRows,
                        peekHeight: hidden
                            ? 0
                            : nowPlayingUpNextPeekHeight(
                                context,
                                peekRows,
                                compact: true,
                              ),
                        bodyHeight: body,
                        bottomInset: inset,
                        innerDrag: relay,
                        claimRegions: <GlobalKey>[controlsKey],
                        onOpenQueue: () => container
                            .read(playerOverlayStackProvider.notifier)
                            .showQueue(),
                        onCloseQueue: () => container
                            .read(playerOverlayStackProvider.notifier)
                            .hideQueue(),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    return container;
  }

  NowPlayingQueueSheetState sheet(WidgetTester tester) => tester
      .state<NowPlayingQueueSheetState>(find.byType(NowPlayingQueueSheet));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The upcoming rows whose whole box is on screen.
  int rowsOnScreen(WidgetTester tester, double bodyHeight) => find
      .byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> &&
            k.value.startsWith('nowPlayingUpNextRow-');
      })
      .evaluate()
      .where(
        (e) => tester.getRect(find.byWidget(e.widget)).bottom <= bodyHeight + 1,
      )
      .length;

  /// A slow finger drag from the header: [dy] up in ten steps, held.
  Future<TestGesture> holdDrag(WidgetTester tester, double dy) async {
    final g = await tester.startGesture(tester.getCenter(upNextHeader.first));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(Offset(0, -dy / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    return g;
  }

  group('progressive rows', () {
    for (final text in <double>[1, 1.5]) {
      testWidgets('a slow drag to 60% shows more than the peek\'s two rows '
          '(text $text, no half stop)', (tester) async {
        await pumpSheet(tester, text: text);
        expect(rowsOnScreen(tester, 844), 2, reason: 'the peek at rest');
        final g = await holdDrag(tester, 0.6 * (844 - 180));
        await tester.pump();
        expect(rowsOnScreen(tester, 844), greaterThan(2));
        await g.up();
        await settle(tester);
      });
    }

    testWidgets('with a half stop, half still shows exactly its rows', (
      tester,
    ) async {
      await pumpSheet(tester, halfRows: 5);
      final g = await holdDrag(tester, 120);
      await g.up();
      await settle(tester);
      expect(rowsOnScreen(tester, 844), 5);
      expect(sheet(tester).collapseHalf(), isTrue);
    });
  });

  group('hidden rest', () {
    testWidgets('at rest nothing paints, announces or blocks a tap', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      var taps = 0;
      await pumpSheet(tester, hidden: true, onBelowTap: () => taps++);
      expect(upNextHeader, findsNothing);
      expect(find.byType(NowPlayingUpNextPeek), findsNothing);
      expect(find.bySemanticsLabel(RegExp('Up Next')), findsNothing);
      await tester.tap(byKey('below'), warnIfMissed: false);
      expect(taps, 1, reason: 'the tap reaches the widget below');
      semantics.dispose();
    });

    for (final (size, text, rows) in <(Size, double, int)>[
      (const Size(390, 844), 1, 3),
      (const Size(320, 568), 1, 3),
      (const Size(390, 844), 2, 3),
      (const Size(320, 568), 2, 2),
    ]) {
      testWidgets('a drag to the middle rests at the peek stop with '
          '$rows rows ($size, text $text)', (tester) async {
        await pumpSheet(tester, size: size, text: text, hidden: true);
        final fit = nowPlayingPeekStopFit(
          tester.element(find.byType(NowPlayingQueueSheet)),
          bodyHeight: size.height,
        );
        expect(fit.rows, rows);
        final s = sheet(tester)..dragStart();
        for (var i = 0; i < 10; i++) {
          s.dragUpdate(-(size.height - fit.top) / 10 - 2);
          await tester.pump(const Duration(milliseconds: 16));
        }
        s.dragEnd(0);
        await settle(tester);
        expect(rowsOnScreen(tester, size.height), rows);
        expect(upNextHeader, findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Up Next')).dy,
          greaterThan(fit.top - 1),
        );
        expect(
          tester.getRect(byKey('nowPlayingUpNextRow-2')).top,
          lessThan(size.height),
        );
      });
    }

    testWidgets('a drag or a route open paints nothing in the inset until '
        'the sheet has moved', (tester) async {
      final container = await pumpSheet(tester, hidden: true, inset: 34);
      final s = sheet(tester)..dragStart();
      await tester.pump();
      expect(upNextHeader, findsNothing, reason: 'finger down, not moved');
      s.dragCancel();
      await tester.pump();
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pump();
      expect(upNextHeader, findsNothing, reason: 'the first animation frame');
      await tester.pumpAndSettle();
      expect(find.byType(QueueSheet), findsOneWidget);
    });

    testWidgets('a short body drops the peek stop to 2 then 1 rows', (
      tester,
    ) async {
      await pumpSheet(tester, hidden: true);
      final context = tester.element(find.byType(NowPlayingQueueSheet));
      // Compact rows stay 56 dp at text 2.0, so the body shrinks instead.
      for (final (body, rows) in <(double, int)>[
        (472, 3),
        (400, 2),
        (300, 1),
      ]) {
        final fit = nowPlayingPeekStopFit(context, bodyHeight: body);
        expect(fit.rows, rows, reason: 'body $body');
        expect(
          nowPlayingUpNextPeekHeight(context, fit.rows, compact: true),
          lessThanOrEqualTo(body / 2),
        );
        expect(
          fit.top,
          body - nowPlayingUpNextPeekHeight(context, fit.rows, compact: true),
        );
      }
    });

    testWidgets('a slow release past one row settles at the peek, under it '
        'at hidden', (tester) async {
      await pumpSheet(tester, hidden: true);
      var s = sheet(tester)..dragStart();
      s.dragUpdate(-30);
      s.dragEnd(0);
      await settle(tester);
      expect(upNextHeader, findsNothing, reason: '30 dp is under a row');
      s = sheet(tester)..dragStart();
      s.dragUpdate(-70);
      s.dragEnd(0);
      await settle(tester);
      expect(upNextHeader, findsOneWidget, reason: '70 dp is over a row');
    });

    testWidgets(
      'a moderate fling moves one stop; a fling down from full hides',
      (tester) async {
        final container = await pumpSheet(tester, hidden: true);
        var s = sheet(tester)..dragStart();
        s.dragUpdate(-20);
        s.dragEnd(-800);
        await settle(tester);
        expect(find.byType(QueueSheet), findsNothing, reason: 'peek, not full');
        expect(upNextHeader, findsOneWidget);
        s = sheet(tester)..dragStart();
        s.dragUpdate(-20);
        s.dragEnd(-800);
        await settle(tester);
        expect(find.byType(QueueSheet), findsOneWidget, reason: 'then full');
        expect(
          container.read(queueOverlayVisibleProvider),
          isTrue,
          reason: 'the route opened',
        );
        s = sheet(tester)..dragStart();
        s.dragUpdate(30);
        s.dragEnd(2000);
        await settle(tester);
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(upNextHeader, findsNothing, reason: 'hidden again');
      },
    );

    testWidgets('the peek stop reads Collapsed, never Half', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpSheet(tester, hidden: true);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(-300);
      s.dragEnd(0);
      await settle(tester);
      final node = tester.getSemantics(
        find.bySemanticsLabel(RegExp('^Up Next')).first,
      );
      expect(node.value, 'Collapsed');
      expect(node.value, isNot('Half'));
      semantics.dispose();
    });

    testWidgets('the route opening under a hidden sheet raises it to full', (
      tester,
    ) async {
      final container = await pumpSheet(tester, hidden: true);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(find.byType(QueueSheet), findsOneWidget);
    });

    testWidgets('no upcoming songs: the peek says Nothing Up Next', (
      tester,
    ) async {
      await pumpSheet(tester, hidden: true, length: 1, current: 0);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(-300);
      s.dragEnd(0);
      await settle(tester);
      expect(find.text('Nothing Up Next'), findsOneWidget);
    });

    testWidgets('reduced motion jumps to the stop', (tester) async {
      await pumpSheet(tester, hidden: true, reduceMotion: true);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(-300);
      s.dragEnd(0);
      await tester.pump();
      expect(rowsOnScreen(tester, 844), 3, reason: 'no travel frames');
    });

    testWidgets('the inset strip stays clear until the sheet has really '
        'risen: drag, settle back, route open', (tester) async {
      const inset = 34.0;
      final container = await pumpSheet(tester, hidden: true, inset: inset);
      const screenBottom = 844.0 + inset;
      final peek = byKey('nowPlayingQueueSheetPeek');
      void expectTracks(double dy, String reason) {
        // From the screen bottom: the surface catches up with the stop, so it
        // may lead the finger by a few percent, never by the 34 dp strip.
        final top = tester.getRect(peek).top;
        expect(
          top,
          greaterThanOrEqualTo(screenBottom - dy * 1.15),
          reason: reason,
        );
      }

      final s = sheet(tester)..dragStart();
      s.dragUpdate(-4);
      await tester.pump();
      expectTracks(4, 'p = 4 dp');
      s.dragUpdate(-10);
      await tester.pump();
      expectTracks(14, 'p = 14 dp');
      s.dragCancel();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        if (upNextHeader.evaluate().isNotEmpty) {
          expect(
            tester.getRect(peek).top,
            greaterThanOrEqualTo(screenBottom - 14 * 1.15),
            reason: 'settling back to 0 does not pop out',
          );
        }
      }
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pump(const Duration(milliseconds: 16));
      if (upNextHeader.evaluate().isNotEmpty) {
        expect(
          tester.getRect(peek).top,
          greaterThanOrEqualTo(screenBottom - 80),
          reason: 'the first animation frame of a Queue open',
        );
      }
      await tester.pumpAndSettle();
      expect(upNextHeader, findsNothing, reason: 'full queue, no peek');
    });

    testWidgets('the hidden sheet is out of the focus order', (tester) async {
      await pumpSheet(tester, hidden: true);
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.context
              ?.findAncestorWidgetOfExactType<NowPlayingQueueSheet>(),
          isNull,
          reason: 'Tab $i never lands inside the hidden sheet',
        );
      }
    });
  });

  group('QP1 P2a: the player relay', () {
    Offset inControls(WidgetTester tester) =>
        tester.getCenter(find.text('Controls'));

    test('detach clears every handler', () {
      final relay = PlayerSheetInnerDrag()
        ..probe = ((_) => InnerDragClaim.any)
        ..begin = (() {})
        ..update = ((_) {})
        ..end = ((_) {})
        ..cancel = (() {});
      relay.detach();
      expect([
        relay.probe,
        relay.begin,
        relay.update,
        relay.end,
        relay.cancel,
      ], everyElement(isNull));
    });

    testWidgets('the sheet attaches while mounted and detaches on dispose', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      await pumpSheet(tester, relay: relay);
      expect(relay.probe, isNotNull);
      expect(relay.end, isNotNull);
      await tester.pumpWidget(const SizedBox());
      expect(relay.probe, isNull);
      expect(relay.update, isNull);
    });

    testWidgets('a successor mounting in the same frame keeps the relay when '
        'the old sheet disposes', (tester) async {
      final relay = PlayerSheetInnerDrag();
      await pumpSheet(tester, relay: relay);
      sheetId.value = 'sheet-2';
      await tester.pump();
      expect(relay.probe, isNotNull);
      expect(relay.probe!(inControls(tester)), InnerDragClaim.upward);
    });

    testWidgets('at rest only a start on the controls is claimed, upward', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      await pumpSheet(tester, relay: relay);
      expect(relay.probe!(inControls(tester)), InnerDragClaim.upward);
      expect(relay.probe!(const Offset(200, 40)), InnerDragClaim.none);
      expect(
        relay.probe!(const Offset(5, 844 - 400 + 150)),
        InnerDragClaim.none,
      );
    });

    testWidgets('above its rest the sheet takes a drag from anywhere', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      await pumpSheet(tester, relay: relay, withHalf: true);
      relay.begin!();
      relay.update!(-150);
      await tester.pump();
      relay.end!(0);
      await settle(tester);
      expect(sheet(tester).debugValue, greaterThan(0));
      expect(relay.probe!(const Offset(200, 40)), InnerDragClaim.any);
    });

    testWidgets('settling back to rest is at rest: only the controls claim', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      await pumpSheet(tester, relay: relay);
      relay.begin!();
      relay.update!(-50);
      await tester.pump();
      relay.end!(0);
      await tester.pump(const Duration(milliseconds: 40));
      expect(sheet(tester).debugValue, greaterThan(0));
      expect(relay.probe!(const Offset(200, 40)), InnerDragClaim.none);
      expect(relay.probe!(inControls(tester)), InnerDragClaim.upward);
      await tester.pumpAndSettle();
    });

    testWidgets('a full queue (route open) is never claimed', (tester) async {
      final relay = PlayerSheetInnerDrag();
      final container = await pumpSheet(tester, relay: relay);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(relay.probe!(inControls(tester)), InnerDragClaim.none);
    });

    testWidgets('a sheet gesture in flight is not claimed over', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      await pumpSheet(tester, relay: relay);
      final g = await holdDrag(tester, 60);
      expect(relay.probe!(inControls(tester)), InnerDragClaim.none);
      await g.up();
      await tester.pumpAndSettle();
    });

    testWidgets('a relayed slow drag tracks 1:1 and settles at the peek', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      await pumpSheet(tester, relay: relay);
      relay.begin!();
      relay.update!(-100);
      await tester.pump();
      expect(sheet(tester).debugValue, closeTo(100 / (844 - 148), 0.02));
      relay.end!(0);
      await tester.pumpAndSettle();
      expect(sheet(tester).debugValue, 0);
    });

    testWidgets('a moderate claimed fling stops at half, not full', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      final container = await pumpSheet(tester, relay: relay, withHalf: true);
      relay.begin!();
      relay.update!(-30);
      await tester.pump();
      relay.end!(-800);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(sheet(tester).debugValue, greaterThan(0.1));
      expect(sheet(tester).debugValue, lessThan(0.95));
    });

    testWidgets('a downward fling from half goes back to the peek', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      await pumpSheet(tester, relay: relay, withHalf: true);
      relay.begin!();
      relay.update!(-30);
      relay.end!(-800);
      await tester.pumpAndSettle();
      relay.begin!();
      relay.update!(20);
      relay.end!(1800);
      await tester.pumpAndSettle();
      expect(sheet(tester).debugValue, 0);
    });

    testWidgets('A2: the route changing mid-claim drops it and swallows the '
        'rest', (tester) async {
      final relay = PlayerSheetInnerDrag();
      final container = await pumpSheet(tester, relay: relay);
      relay.begin!();
      relay.update!(-80);
      await tester.pump();
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(sheet(tester).debugValue, 1);
      relay.update!(300);
      relay.end!(1500);
      await tester.pumpAndSettle();
      expect(sheet(tester).debugValue, 1, reason: 'the rest is ignored');
    });

    testWidgets('A2: Back (collapseHalf) mid-claim drops the claim', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      await pumpSheet(tester, relay: relay);
      relay.begin!();
      relay.update!(-80);
      await tester.pump();
      expect(sheet(tester).collapseHalf(), isTrue);
      await tester.pumpAndSettle();
      expect(sheet(tester).debugValue, 0);
      relay.update!(-200);
      relay.end!(-1500);
      await tester.pumpAndSettle();
      expect(sheet(tester).debugValue, 0, reason: 'the rest is ignored');
      // The next claim starts clean.
      relay.begin!();
      relay.update!(-80);
      await tester.pump();
      expect(sheet(tester).debugValue, greaterThan(0));
      relay.cancel!();
      await tester.pumpAndSettle();
    });

    testWidgets('A2: a player collapse mid-claim resets the sheet', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      final container = await pumpSheet(tester, relay: relay);
      relay.begin!();
      relay.update!(-80);
      await tester.pump();
      container.read(playerOverlayStackProvider.notifier).collapse();
      await tester.pump();
      expect(sheet(tester).debugValue, 0);
      relay.update!(-80);
      await tester.pump();
      expect(sheet(tester).debugValue, 0);
    });

    testWidgets(
      'reduced motion: a claimed release mid-travel jumps to a stop',
      (tester) async {
        final relay = PlayerSheetInnerDrag();
        await pumpSheet(tester, relay: relay, reduceMotion: true);
        relay.begin!();
        relay.update!(-120);
        await tester.pump();
        relay.end!(0);
        await tester.pump();
        expect(sheet(tester).debugValue, 0);
      },
    );

    testWidgets('text 2.0 at 320x568: a short pull ends at the full queue', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      await pumpSheet(
        tester,
        relay: relay,
        size: const Size(320, 568),
        text: 2,
        halfRows: 1,
      );
      relay.begin!();
      relay.update!(-200);
      await tester.pump();
      relay.end!(0);
      await tester.pumpAndSettle();
      // No half stop fits here, so the pull's next stop is the full queue (the
      // shell test drives the same screen with a real finger).
      expect(sheet(tester).debugValue, 1);
    });

    testWidgets('the inset strip shift is part of the revealed rows', (
      tester,
    ) async {
      const inset = 60.0;
      const body = 844.0;
      await pumpSheet(tester, hidden: true, inset: inset);
      final context = tester.element(find.byType(NowPlayingQueueSheet));
      final stop = nowPlayingPeekStopFit(context, bodyHeight: body);
      final halfValue = 1 - stop.top / body;
      final builtRows = find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> &&
            k.value.startsWith('nowPlayingUpNextRow-');
      });
      var discriminated = 0;
      final s = sheet(tester)..dragStart();
      for (var i = 0; i < 20; i++) {
        s.dragUpdate(-10);
        await tester.pump();
        final p = s.debugValue;
        final shift = (1 - (p / halfValue).clamp(0.0, 1.0)) * inset;
        final visible = body - (1 - p) * body;
        final expected = nowPlayingQueueRevealRows(
          context,
          visibleHeight: visible - shift,
          min: 1,
        );
        final naive = nowPlayingQueueRevealRows(
          context,
          visibleHeight: visible,
          min: 1,
        );
        if (expected != naive) discriminated++;
        expect(builtRows, findsNWidgets(expected), reason: 'p = $p');
      }
      expect(discriminated, greaterThan(0), reason: 'the drag crosses a row');
      s.dragCancel();
      await tester.pumpAndSettle();
    });
  });

  group('FL1: a fast upward fling skips the half stop', () {
    // A claimed fling from the rest after a short drag of [drag] dp up.
    Future<ProviderContainer> claimed(
      WidgetTester tester,
      double drag,
      double velocity, {
      bool reduceMotion = false,
    }) async {
      final relay = PlayerSheetInnerDrag();
      final container = await pumpSheet(
        tester,
        relay: relay,
        withHalf: true,
        reduceMotion: reduceMotion,
      );
      relay.begin!();
      relay.update!(-drag);
      await tester.pump();
      relay.end!(velocity);
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('a strong fling from the rest goes straight to full', (
      tester,
    ) async {
      final container = await claimed(tester, 30, -1800);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      expect(sheet(tester).debugValue, 1);
    });

    testWidgets('the strong threshold is inclusive', (tester) async {
      final container = await claimed(
        tester,
        30,
        -QueueSheetDragTracker.strongFlingVelocityThreshold,
      );
      expect(container.read(queueOverlayVisibleProvider), isTrue);
    });

    testWidgets('a moderate fling released past the half stop goes to full', (
      tester,
    ) async {
      final container = await claimed(tester, 500, -800);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      expect(sheet(tester).debugValue, 1);
    });

    testWidgets('a slow release near half rests at half', (tester) async {
      final container = await claimed(tester, 250, 0);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(sheet(tester).debugValue, inExclusiveRange(0.1, 0.95));
    });

    testWidgets("the sheet's own detector follows the same rule", (
      tester,
    ) async {
      await pumpSheet(tester, withHalf: true);
      var s = sheet(tester)..dragStart();
      s.dragUpdate(-30);
      s.dragEnd(-800);
      await tester.pumpAndSettle();
      expect(sheet(tester).debugValue, inExclusiveRange(0.1, 0.95));
      s = sheet(tester)..dragStart();
      s.dragUpdate(30);
      s.dragEnd(800);
      await tester.pumpAndSettle();
      expect(sheet(tester).debugValue, 0);
      s = sheet(tester)..dragStart();
      s.dragUpdate(-30);
      s.dragEnd(-1800);
      await tester.pumpAndSettle();
      expect(sheet(tester).debugValue, 1);
    });

    testWidgets('a downward fling from full still goes to the peek', (
      tester,
    ) async {
      final container = await claimed(tester, 30, -1800);
      expect(sheet(tester).debugValue, 1);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(30);
      s.dragEnd(800);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(sheet(tester).debugValue, 0);
    });

    testWidgets('reduced motion: a strong fling jumps to full', (tester) async {
      final container = await claimed(tester, 30, -1800, reduceMotion: true);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      expect(sheet(tester).debugValue, 1);
    });

    testWidgets('hidden: a strong fling goes to full, a moderate one peeks', (
      tester,
    ) async {
      final container = await pumpSheet(tester, hidden: true);
      var s = sheet(tester)..dragStart();
      s.dragUpdate(-20);
      s.dragEnd(-800);
      await settle(tester);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(upNextHeader, findsOneWidget, reason: 'the peek');
      expect(sheet(tester).debugValue, inExclusiveRange(0.0, 0.5));
      s = sheet(tester)..dragStart();
      s.dragUpdate(30);
      s.dragEnd(800);
      await settle(tester);
      expect(upNextHeader, findsNothing, reason: 'hidden again');
      s = sheet(tester)..dragStart();
      s.dragUpdate(-20);
      s.dragEnd(-2000);
      await settle(tester);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      expect(sheet(tester).debugValue, 1);
    });
  });
  group('HT1: the half-stop tick', () {
    // Haptics play on Android and iOS only, and the test binding insists the
    // platform override is gone when the body ends (a tearDown is too late).
    void hapticTest(
      String name,
      Future<void> Function(WidgetTester tester) body,
    ) => testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        await body(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    /// Drags the sheet by [px] per frame until it reaches [target] (up when
    /// the target is above it), as a finger the relay hands over.
    Future<void> drive(
      WidgetTester tester,
      double target, {
      required double px,
    }) async {
      final s = sheet(tester);
      final up = target > s.debugValue;
      for (var i = 0; i < 400; i++) {
        if (up ? s.debugValue >= target : s.debugValue <= target) return;
        s.dragUpdate(up ? -px : px);
        await tester.pump(const Duration(milliseconds: 16));
      }
      fail('never reached $target');
    }

    hapticTest('a slow drag from the peek past half ticks on the way in and '
        'on the way out, and again on the way back', (tester) async {
      await pumpSheet(tester, withHalf: true, withBlock: true);
      final spy = HapticsSpy.install(tester);
      final s = sheet(tester)..dragStart();
      await drive(tester, s.debugHalfValue, px: 6);
      expect(await spy.take(tester), ['tick'], reason: 'entered the zone');
      await drive(tester, 0.95, px: 6);
      expect(await spy.take(tester), ['tick'], reason: 'left the zone');
      await drive(tester, 0.02, px: 6);
      expect(await spy.take(tester), ['tick', 'tick'], reason: 'in and out');
      s.dragEnd(0);
      await settle(tester);
      expect(await spy.take(tester), isEmpty, reason: 'the settle is silent');
    });

    hapticTest('a fast flick to full is silent', (tester) async {
      await pumpSheet(tester, withHalf: true, withBlock: true);
      final spy = HapticsSpy.install(tester);
      final s = sheet(tester)..dragStart();
      await drive(tester, 0.98, px: 40);
      s.dragEnd(-2000);
      await settle(tester);
      // The route opening plays its own dragEnd; the half zone adds no tick.
      expect(await spy.take(tester), isNot(contains('tick')));
      expect(sheet(tester).debugValue, 1);
    });

    hapticTest('a finger drag on the header ticks too', (tester) async {
      await pumpSheet(tester, withHalf: true, withBlock: true);
      final spy = HapticsSpy.install(tester);
      final g = await tester.startGesture(tester.getCenter(upNextHeader.first));
      for (var i = 0; i < 40; i++) {
        await g.moveBy(const Offset(0, -6));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await g.up();
      await settle(tester);
      expect(await spy.take(tester), contains('tick'));
    });

    hapticTest('a flick after an idle UI is silent too', (tester) async {
      await pumpSheet(tester, withHalf: true, withBlock: true);
      final spy = HapticsSpy.install(tester);
      await tester.pump(const Duration(seconds: 2));
      final s = sheet(tester)..dragStart();
      // Two events land in the first frame, then 33 px (about 2000 px/s) a
      // frame.
      s.dragUpdate(-16);
      s.dragUpdate(-17);
      await drive(tester, 0.98, px: 33);
      expect(await spy.take(tester), isEmpty);
    });

    hapticTest('a slow pull down from full (the raw-pointer tracker) ticks', (
      tester,
    ) async {
      final container = await pumpSheet(
        tester,
        withHalf: true,
        withBlock: true,
      );
      final spy = HapticsSpy.install(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await settle(tester);
      await spy.take(tester);
      final g = await tester.startGesture(const Offset(195, 80));
      for (var i = 0; i < 200 && sheet(tester).debugValue > 0.05; i++) {
        await g.moveBy(const Offset(0, 6));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(sheet(tester).debugValue, lessThan(0.1));
      expect(await spy.take(tester), ['tick', 'tick']);
      await g.up();
      await settle(tester);
    });

    hapticTest('the Haptics setting off silences it', (tester) async {
      await pumpSheet(tester, withHalf: true, withBlock: true);
      final spy = HapticsSpy.install(tester);
      NavisHaptics.prefs = const HapticsPrefs(enabled: false);
      sheet(tester).dragStart();
      await drive(tester, 0.95, px: 6);
      expect(await spy.take(tester), isEmpty);
    });

    hapticTest('a hidden-rest sheet (its peek is the half stop) is silent', (
      tester,
    ) async {
      await pumpSheet(tester, hidden: true);
      final spy = HapticsSpy.install(tester);
      sheet(tester).dragStart();
      await drive(tester, 0.95, px: 6);
      expect(await spy.take(tester), isEmpty);
    });

    hapticTest('the Queue button animating past half is silent', (
      tester,
    ) async {
      final container = await pumpSheet(
        tester,
        withHalf: true,
        withBlock: true,
      );
      final spy = HapticsSpy.install(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await settle(tester);
      expect(sheet(tester).debugValue, 1);
      expect(await spy.take(tester), isNot(contains('tick')));
    });

    hapticTest('reduced motion still ticks a finger drag', (tester) async {
      await pumpSheet(
        tester,
        withHalf: true,
        withBlock: true,
        reduceMotion: true,
      );
      final spy = HapticsSpy.install(tester);
      sheet(tester).dragStart();
      await drive(tester, 0.95, px: 6);
      expect(await spy.take(tester), ['tick', 'tick']);
    });
  });
}
