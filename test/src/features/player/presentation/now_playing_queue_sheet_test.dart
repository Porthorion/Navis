import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/l10n/app_localizations.dart';
import 'package:navis/l10n/navis_localizations.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/common_widgets/marquee_text.dart';
import 'package:navis/src/common_widgets/navis_haptics.dart';
import 'package:navis/src/database/navis_database.dart';
import 'package:navis/src/features/player/domain/playback_snapshot.dart';
import 'package:navis/src/features/player/presentation/now_playing_queue_sheet.dart';
import 'package:navis/src/features/player/presentation/now_playing_up_next.dart';
import 'package:navis/src/features/player/presentation/player_sheet_provider.dart';
import 'package:navis/src/features/player/presentation/queue_provider.dart';
import 'package:navis/src/features/player/presentation/queue_sheet.dart';
import 'package:navis/src/features/player/presentation/queue_sheet_drag.dart';
import 'package:navis/src/features/player/presentation/queue_shuffle_controls.dart';
import 'package:navis/src/features/player/presentation/queue_track_row.dart';
import 'package:navis/src/features/settings/domain/app_settings.dart';
import 'package:navis/src/features/settings/domain/haptics_prefs.dart';
import 'package:navis/src/providers/app_providers.dart';

import '../../../../helpers/haptics_spy.dart';

class _QueueSpy extends QueueController {
  new(this.ids);
  final List<String> ids;
  final reorders = <(int, int)>[];
  final removed = <(int, String)>[];

  @override
  List<String> build() => ids;

  @override
  Future<void> playFromIndex(int index) async {}

  @override
  Future<void> reorder(int oldIndex, int newIndex) async =>
      reorders.add((oldIndex, newIndex));

  @override
  Future<QueueRemoval?> removeForUndo(int index, String songId) async {
    removed.add((index, songId));
    return null;
  }
}

/// QP1 P1: the NPW1 sheet on its own: progressive rows under a slow drag and
/// the hidden-rest mode (no host mounts it yet).
void main() {
  Finder byKey(String key) => find.byKey(ValueKey<String>(key));
  // The sheet's queue rows, in queue order (the bands above have no row key).
  final sheetRows = find.byWidgetPredicate(
    (w) => w is QueueTrackRow && w.key is ValueKey<(String, int)>,
  );

  // Custom semantics actions labelled [label] anywhere in the tree (a label
  // finder never matches an action).
  int actionCount(WidgetTester tester, String label) {
    var n = 0;
    void walk(SemanticsNode node) {
      for (final id
          in node.getSemanticsData().customSemanticsActionIds ??
              const <int>[]) {
        if (CustomSemanticsAction.getAction(id)?.label == label) n++;
      }
      node.visitChildren((c) {
        walk(c);
        return true;
      });
    }

    walk(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
    return n;
  }

  final controlsKey = GlobalKey();

  final upNextHeader = find.text('Up Next');

  // The queue spy of the last pumpSheet.
  late _QueueSpy queueSpy;

  // The key the sheet mounts under; a test changes it to swap the instance.
  final sheetId = ValueNotifier<String>('sheet');
  // Multiplies the text scale while a test runs (the Peek stop follows it).
  final extraTextScale = ValueNotifier<double>(1);

  Future<ProviderContainer> pumpSheet(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double text = 1,
    int length = 12,
    int current = 1,
    bool reduceMotion = false,
    VoidCallback? onBelowTap,
    double inset = 0,
    double safeTop = 0,
    PlayerSheetInnerDrag? relay,
  }) async {
    tester.view.physicalSize = Size(size.width, size.height + inset);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    sheetId.value = 'sheet';
    extraTextScale.value = 1;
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
    final queue = _QueueSpy(ids);
    queueSpy = queue;
    final container = ProviderContainer(
      overrides: <Override>[
        playerStateProvider.overrideWithValue(snapshot),
        appSettingsProvider.overrideWithValue(
          const AsyncData(AppSettingsModel.defaults()),
        ),
        queueProvider.overrideWith(() => queue),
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
          builder: (context, child) => ValueListenableBuilder<double>(
            valueListenable: extraTextScale,
            builder: (context, extra, _) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(text * extra),
                disableAnimations: reduceMotion,
                padding: EdgeInsets.only(top: safeTop),
              ),
              child: child!,
            ),
          ),
          home: Scaffold(
            body: ValueListenableBuilder<String>(
              valueListenable: sheetId,
              builder: (context, id, _) {
                final body = size.height;
                final stop = nowPlayingPeekStopFit(
                  context,
                  bodyHeight: body,
                  playback: snapshot,
                  queueIds: ids,
                );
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
                        peekTop: stop.top,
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
        return k is ValueKey<(String, int)>;
      })
      .evaluate()
      .where(
        (e) => tester.getRect(find.byWidget(e.widget)).bottom <= bodyHeight + 1,
      )
      // The frame right after a reduced-motion jump matches every row key
      // twice (cause not traced): count the rows, not the matches.
      .map((e) => e.widget.key)
      .toSet()
      .length;

  group('progressive rows', () {
    for (final text in <double>[1, 1.5]) {
      testWidgets('a slow drag to 60% shows more than the Peek\'s rows '
          '(text $text)', (tester) async {
        await pumpSheet(tester, text: text);
        expect(rowsOnScreen(tester, 844), 0, reason: 'Hidden at rest');
        final s = sheet(tester)..dragStart();
        final peekRowsAtStop = nowPlayingPeekStopFit(
          tester.element(find.byType(NowPlayingQueueSheet)),
          bodyHeight: 844,
        ).rows;
        for (var i = 0; i < 10; i++) {
          s.dragUpdate(-0.06 * 844);
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(rowsOnScreen(tester, 844), greaterThan(peekRowsAtStop));
        s.dragEnd(0);
        await settle(tester);
      });
    }
  });

  group('hidden rest', () {
    testWidgets('at rest nothing paints, announces or blocks a tap', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      var taps = 0;
      await pumpSheet(tester, onBelowTap: () => taps++);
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
        await pumpSheet(tester, size: size, text: text);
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
        expect(tester.getRect(sheetRows.at(2)).top, lessThan(size.height));
      });
    }

    testWidgets('a drag or a route open paints nothing in the inset until '
        'the sheet has moved', (tester) async {
      final container = await pumpSheet(tester, inset: 34);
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
      await pumpSheet(tester);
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
      await pumpSheet(tester);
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
        final container = await pumpSheet(tester);
        var s = sheet(tester)..dragStart();
        s.dragUpdate(-20);
        s.dragEnd(-800);
        await settle(tester);
        expect(
          sheet(tester).debugValue,
          sheet(tester).debugPeekValue,
          reason: 'peek, not full',
        );
        expect(upNextHeader, findsOneWidget);
        s = sheet(tester)..dragStart();
        s.dragUpdate(-20);
        s.dragEnd(-800);
        await settle(tester);
        expect(sheet(tester).debugValue, 1, reason: 'then full');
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
      await pumpSheet(tester);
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
      final container = await pumpSheet(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      expect(find.byType(QueueSheet), findsOneWidget);
    });

    testWidgets('no upcoming songs: the peek says Nothing Up Next', (
      tester,
    ) async {
      await pumpSheet(tester, length: 1, current: 0);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(-300);
      s.dragEnd(0);
      await settle(tester);
      expect(find.text('Nothing Up Next'), findsOneWidget);
    });

    testWidgets('reduced motion jumps to the stop', (tester) async {
      await pumpSheet(tester, reduceMotion: true);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(-300);
      s.dragEnd(0);
      await tester.pump();
      expect(rowsOnScreen(tester, 844), 3, reason: 'no travel frames');
    });

    testWidgets('the inset strip stays clear until the sheet has really '
        'risen: drag, settle back, route open', (tester) async {
      const inset = 34.0;
      final container = await pumpSheet(tester, inset: inset);
      const screenBottom = 844.0 + inset;
      final peek = byKey('nowPlayingQueueSheetSurface');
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
      expect(tester.getRect(peek).top, 0, reason: 'full queue');
    });

    testWidgets('the hidden sheet is out of the focus order', (tester) async {
      await pumpSheet(tester);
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
      await pumpSheet(tester, relay: relay);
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
      final s = sheet(tester)..dragStart();
      s.dragUpdate(-60);
      await tester.pump();
      expect(relay.probe!(inControls(tester)), InnerDragClaim.none);
      s.dragCancel();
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
      expect(sheet(tester).debugValue, closeTo(100 / 844, 0.02));
      relay.end!(0);
      await tester.pumpAndSettle();
      expect(
        sheet(tester).debugValue,
        closeTo(sheet(tester).debugPeekValue, 0.01),
      );
    });

    testWidgets('a moderate claimed fling stops at the peek, not full', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      final container = await pumpSheet(tester, relay: relay);
      relay.begin!();
      relay.update!(-30);
      await tester.pump();
      relay.end!(-800);
      await tester.pumpAndSettle();
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(sheet(tester).debugValue, greaterThan(0.1));
      expect(sheet(tester).debugValue, lessThan(0.95));
    });

    testWidgets('a downward fling from the peek goes to hidden', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      await pumpSheet(tester, relay: relay);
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

    testWidgets('A2: Back (collapsePeek) mid-claim drops the claim', (
      tester,
    ) async {
      final relay = PlayerSheetInnerDrag();
      await pumpSheet(tester, relay: relay);
      relay.begin!();
      relay.update!(-80);
      await tester.pump();
      expect(sheet(tester).collapsePeek(), isTrue);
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
        expect(sheet(tester).debugValue, sheet(tester).debugPeekValue);
      },
    );
  });

  group('FL1: a fast upward fling goes straight to full', () {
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

    testWidgets('a moderate fling released past the peek stop goes to full', (
      tester,
    ) async {
      final container = await claimed(tester, 500, -800);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      expect(sheet(tester).debugValue, 1);
    });

    testWidgets('a slow release near the peek rests at the peek', (
      tester,
    ) async {
      final container = await claimed(tester, 250, 0);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(sheet(tester).debugValue, inExclusiveRange(0.1, 0.95));
    });

    testWidgets("the sheet's own detector follows the same rule", (
      tester,
    ) async {
      await pumpSheet(tester);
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
      final container = await pumpSheet(tester);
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
  group('Peek lock tick: one light tick per gesture, at most', () {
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

    Future<int> ticks(WidgetTester tester, HapticsSpy spy) async =>
        (await spy.take(tester)).where((e) => e == 'tick').length;

    hapticTest('a slow drag Hidden to the Peek zone, released there: 1', (
      tester,
    ) async {
      await pumpSheet(tester);
      final spy = HapticsSpy.install(tester);
      final s = sheet(tester)..dragStart();
      await drive(tester, s.debugPeekValue, px: 6);
      s.dragEnd(0);
      await settle(tester);
      expect(
        await ticks(tester, spy),
        1,
        reason: 'the crossing; settle adds none',
      );
      expect(s.debugValue, closeTo(s.debugPeekValue, 0.01));
    });

    hapticTest(
      'a slow drag through the Peek to Full: 1, and leaving is silent',
      (tester) async {
        await pumpSheet(tester);
        final spy = HapticsSpy.install(tester);
        final s = sheet(tester)..dragStart();
        await drive(tester, s.debugPeekValue, px: 6);
        await drive(tester, 0.95, px: 6);
        s.dragEnd(0);
        await settle(tester);
        expect(await ticks(tester, spy), 1);
        expect(sheet(tester).debugValue, 1);
      },
    );

    hapticTest('back down through the zone and up again ticks only once', (
      tester,
    ) async {
      await pumpSheet(tester);
      final spy = HapticsSpy.install(tester);
      final s = sheet(tester)..dragStart();
      await drive(tester, s.debugPeekValue, px: 6);
      await drive(tester, 0.02, px: 6);
      await drive(tester, s.debugPeekValue, px: 6);
      expect(await ticks(tester, spy), 1);
      s.dragCancel();
      await settle(tester);
    });

    hapticTest('a slow pull down from Full into the Peek zone: 1', (
      tester,
    ) async {
      final container = await pumpSheet(tester);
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
      expect(await ticks(tester, spy), 1);
      await g.up();
      await settle(tester);
    });

    hapticTest('a short pull and a moderate fling landing at the Peek: 1 on '
        'arrival', (tester) async {
      await pumpSheet(tester);
      final spy = HapticsSpy.install(tester);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(-20);
      s.dragEnd(-800);
      expect(await ticks(tester, spy), 0, reason: 'not yet arrived');
      await settle(tester);
      expect(await ticks(tester, spy), 1);
      expect(s.debugValue, closeTo(s.debugPeekValue, 0.01));
    });

    hapticTest('reduced motion: the settle at the Peek ticks once', (
      tester,
    ) async {
      await pumpSheet(tester, reduceMotion: true);
      final spy = HapticsSpy.install(tester);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(-20);
      s.dragEnd(-800);
      await tester.pump();
      expect(await ticks(tester, spy), 1);
      expect(s.debugValue, closeTo(s.debugPeekValue, 0.01));
    });

    hapticTest('a fast flick to Full is silent', (tester) async {
      await pumpSheet(tester);
      final spy = HapticsSpy.install(tester);
      final s = sheet(tester)..dragStart();
      await drive(tester, 0.98, px: 40);
      s.dragEnd(-2000);
      await settle(tester);
      // The route opening plays its own dragEnd; the lock adds no tick.
      expect(await ticks(tester, spy), 0);
      expect(sheet(tester).debugValue, 1);
    });

    hapticTest('a flick after an idle UI is silent too', (tester) async {
      await pumpSheet(tester);
      final spy = HapticsSpy.install(tester);
      await tester.pump(const Duration(seconds: 2));
      final s = sheet(tester)..dragStart();
      // Two events land in the first frame, then 33 px (about 2000 px/s) a
      // frame.
      s.dragUpdate(-16);
      s.dragUpdate(-17);
      await drive(tester, 0.98, px: 33);
      expect(await ticks(tester, spy), 0);
    });

    hapticTest('a fling down from the Peek to Hidden is silent', (
      tester,
    ) async {
      await pumpSheet(tester);
      final spy = HapticsSpy.install(tester);
      expect(sheet(tester).showPeek(), isTrue);
      await settle(tester);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(30);
      s.dragEnd(800);
      await settle(tester);
      expect(await ticks(tester, spy), 0);
      expect(sheet(tester).debugValue, 0);
    });

    hapticTest('the Haptics setting off silences it', (tester) async {
      await pumpSheet(tester);
      final spy = HapticsSpy.install(tester);
      NavisHaptics.prefs = const HapticsPrefs(enabled: false);
      sheet(tester).dragStart();
      await drive(tester, 0.95, px: 6);
      expect(await ticks(tester, spy), 0);
    });

    hapticTest('showPeek(), Back and the Queue button are silent', (
      tester,
    ) async {
      final container = await pumpSheet(tester);
      final spy = HapticsSpy.install(tester);
      expect(sheet(tester).showPeek(), isTrue);
      await settle(tester);
      expect(sheet(tester).collapsePeek(), isTrue);
      await settle(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await settle(tester);
      expect(sheet(tester).debugValue, 1);
      expect(await ticks(tester, spy), 0);
    });
  });

  // QU1 D: one surface at every stop, laid out once at the full height.
  group('QU1 D one surface', () {
    final titleBlock = byKey('queueHeaderTitleBlock');
    final bar = find.byType(QueueBarButton);
    final barText = RegExp('Shuffle|Save|Clear');
    Finder played() => find.bySemanticsLabel(RegExp('played'));

    Finder rowOf(String id) =>
        find.byWidgetPredicate((w) => w is QueueTrackRow && w.songId == id);

    Future<void> openFull(WidgetTester tester, ProviderContainer c) async {
      c.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
    }

    Future<void> toPeek(WidgetTester tester) async {
      sheet(tester)
        ..dragStart()
        ..dragUpdate(-300)
        ..dragEnd(0);
      await settle(tester);
    }

    ScrollController listScroll(WidgetTester tester) => tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;

    testWidgets('a 20-step drag Hidden to Full keeps every row and Element', (
      tester,
    ) async {
      await pumpSheet(tester, length: 8);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(-1);
      await tester.pump(const Duration(milliseconds: 16));
      Map<Key, Element> rows() => <Key, Element>{
        for (final e in sheetRows.evaluate()) e.widget.key!: e,
      };
      final first = rows();
      expect(first.length, 6, reason: 'every upcoming row is built once');
      expect(
        find.text('Loading…'),
        findsNothing,
        reason: 'no row is still loading on the first visible frame',
      );
      for (var i = 0; i < 20; i++) {
        s.dragUpdate(-844 / 20);
        await tester.pump(const Duration(milliseconds: 16));
        final now = rows();
        expect(now.keys.toSet(), first.keys.toSet(), reason: 'step $i');
        for (final k in first.keys) {
          expect(identical(now[k], first[k]), isTrue, reason: '$k, step $i');
        }
        expect(find.byType(NowPlayingUpNextPeek), findsNothing);
      }
      expect(s.debugValue, 1, reason: 'the finger took it to the top');
      s.dragEnd(0);
      await settle(tester);
      // Settling at full keeps them too (QU1 fix1a).
      final settled = rows();
      for (final k in first.keys) {
        expect(identical(settled[k], first[k]), isTrue, reason: '$k settled');
      }
    });

    testWidgets('QU1 fix1a: every row and its tile keep their Element when '
        'the sheet settles at Full and again when it leaves Full', (
      tester,
    ) async {
      await pumpSheet(tester, length: 8);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(-1);
      await tester.pump(const Duration(milliseconds: 16));
      // The row and the tile under it (the thumbnail's owner).
      Map<Key, List<Element>> rows() => <Key, List<Element>>{
        for (final e in sheetRows.evaluate())
          e.widget.key!: <Element>[
            e,
            find
                .descendant(
                  of: find.byElementPredicate((x) => identical(x, e)),
                  matching: find.byType(QueueTrackTile),
                )
                .evaluate()
                .single,
          ],
      };
      final first = rows();
      expect(first.length, 6);
      void expectSame(String when) {
        final now = rows();
        expect(now.keys.toSet(), first.keys.toSet(), reason: when);
        for (final k in first.keys) {
          expect(
            identical(now[k]![0], first[k]![0]),
            isTrue,
            reason: '$k row $when',
          );
          expect(
            identical(now[k]![1], first[k]![1]),
            isTrue,
            reason: '$k tile $when',
          );
        }
      }

      s.dragUpdate(-844);
      await tester.pump(const Duration(milliseconds: 16));
      s.dragEnd(0);
      await settle(tester);
      expect(s.debugValue, 1);
      expectSame('settled at Full');
      await tester.timedDrag(
        find.text('Track song-5'),
        const Offset(0, 400),
        // Slow: a quicker release is a fling, which closes to Hidden.
        const Duration(milliseconds: 4000),
      );
      await settle(tester);
      expect(s.debugValue, closeTo(s.debugPeekValue, 0.02));
      expectSame('settled at Peek');
    });

    testWidgets('QU1 fix1a: History open, a drag down from Full keeps the '
        'history rows until the sheet settles below Full', (tester) async {
      final container = await pumpSheet(tester, length: 20, current: 8);
      await openFull(tester, container);
      await tester.tap(find.byKey(const ValueKey<String>('queueHistoryFold')));
      await tester.pump();
      // The history rows sit above the viewport (the list scrolls by what they
      // add): the offset is the evidence they are still there. Folding them
      // would drop it by eight rows; the bands fading only trims ~100 dp.
      final scroll = listScroll(tester);
      final open = scroll.position.pixels;
      expect(open, greaterThan(100));
      final s = sheet(tester)..dragStart();
      for (var i = 0; i < 10; i++) {
        s.dragUpdate(40);
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          scroll.position.pixels,
          greaterThan(open - 150),
          reason: 'step $i',
        );
      }
      expect(s.debugValue, lessThan(0.8), reason: 'the bands are at reveal 0');
      s.dragEnd(0);
      await settle(tester);
      expect(s.debugValue, closeTo(s.debugPeekValue, 0.02));
      expect(scroll.position.pixels, 0, reason: 'settled: starts over');
    });

    testWidgets('QU1 fix1a: a Peek stop that moves during the rise to the '
        'Peek is followed to the new stop', (tester) async {
      await pumpSheet(tester);
      final s = sheet(tester);
      final before = s.debugPeekValue;
      expect(s.showPeek(), isTrue);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 60));
      expect(s.debugValue, inExclusiveRange(0, before), reason: 'mid-rise');
      extraTextScale.value = 1.8;
      await tester.pump();
      expect(
        s.debugPeekValue,
        isNot(moreOrLessEquals(before, epsilon: 0.001)),
        reason: 'the stop moved',
      );
      await settle(tester);
      expect(s.debugValue, closeTo(s.debugPeekValue, 0.001));
    });

    testWidgets('the viewport never resizes with the drag', (tester) async {
      await pumpSheet(tester, length: 8);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(-1);
      await tester.pump(const Duration(milliseconds: 16));
      final size = tester.getSize(find.byType(CustomScrollView));
      for (var i = 0; i < 20; i++) {
        s.dragUpdate(-844 / 20);
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.getSize(find.byType(CustomScrollView)), size);
      }
      s.dragEnd(0);
      await settle(tester);
    });

    testWidgets('the rows turn interactive only once settled at full', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final container = await pumpSheet(tester, length: 8);
      final s = sheet(tester)..dragStart();
      for (var i = 0; i < 22; i++) {
        s.dragUpdate(-844 / 20);
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(s.debugValue, 1);
      // Remove is the app's own action (Move comes from the reorderable
      // list, which has no off switch: it is guarded to do nothing instead).
      expect(
        actionCount(tester, 'Remove from Queue'),
        0,
        reason: 'under the finger',
      );

      s.dragEnd(-1500);
      await settle(tester);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      expect(
        actionCount(tester, 'Remove from Queue'),
        greaterThan(0),
        reason: 'settled',
      );
      semantics.dispose();
    });

    testWidgets('the header reads the same at the Peek and at Full', (
      tester,
    ) async {
      final container = await pumpSheet(tester);
      await toPeek(tester);
      expect(find.text('Up Next'), findsOneWidget);
      expect(find.text('2 of 12'), findsOneWidget);
      final peekRect = tester.getRect(titleBlock);
      await openFull(tester, container);
      expect(find.text('Up Next'), findsOneWidget);
      expect(find.text('2 of 12'), findsOneWidget);
      expect(tester.getRect(titleBlock).left, peekRect.left);
      expect(tester.getRect(titleBlock).height, peekRect.height);
    });

    testWidgets('the same row sits at the same x at the Peek and at Full', (
      tester,
    ) async {
      final container = await pumpSheet(tester);
      await toPeek(tester);
      final peekX = tester.getTopLeft(rowOf('song-3')).dx;
      await openFull(tester, container);
      expect(tester.getTopLeft(rowOf('song-3')).dx, peekX);
      expect(find.byType(NowPlayingUpNextPeek), findsNothing);
    });

    testWidgets('the bar is invisible and out of semantics below Full', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final container = await pumpSheet(tester);
      await toPeek(tester);
      Opacity opacityOf() => tester.widget<Opacity>(
        find.ancestor(of: bar.first, matching: find.byType(Opacity)).first,
      );
      expect(opacityOf().opacity, 0);
      expect(find.bySemanticsLabel(barText), findsNothing);
      await openFull(tester, container);
      expect(opacityOf().opacity, 1);
      expect(find.bySemanticsLabel(barText), findsWidgets);
      semantics.dispose();
    });

    testWidgets('no History or current row below the last stretch, both at '
        'Full', (tester) async {
      final semantics = tester.ensureSemantics();
      final container = await pumpSheet(tester, current: 3);
      final s = sheet(tester)..dragStart();
      s.dragUpdate(-0.5 * 844);
      await tester.pump(const Duration(milliseconds: 16));
      expect(played(), findsNothing, reason: 'at 50%');
      expect(find.bySemanticsLabel(RegExp('Track song-4')), findsNothing);
      s.dragEnd(0);
      await settle(tester);
      expect(played(), findsNothing, reason: 'at the Peek');
      await openFull(tester, container);
      expect(played(), findsOneWidget, reason: 'History at Full');
      expect(find.text('Track song-4'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a scrolled Full, dragged to the Peek, starts over at the '
        'top', (tester) async {
      final container = await pumpSheet(tester, length: 40);
      await openFull(tester, container);
      final scroll = listScroll(tester);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(scroll.offset, greaterThan(0));
      expect(sheet(tester).debugValue, 1);
      sheet(tester)
        ..dragStart()
        ..dragUpdate(400)
        ..dragEnd(0);
      await settle(tester);
      expect(
        sheet(tester).debugValue,
        closeTo(sheet(tester).debugPeekValue, 0.01),
      );
      expect(scroll.offset, 0);
    });

    testWidgets('a drag down on the list at offset 0 settles at the Peek', (
      tester,
    ) async {
      final container = await pumpSheet(tester, length: 40);
      await openFull(tester, container);
      await tester.timedDrag(
        find.text('Track song-5'),
        const Offset(0, 400),
        // Slow: a quicker release is a fling, which closes to Hidden.
        const Duration(milliseconds: 4000),
      );
      await settle(tester);
      expect(container.read(queueOverlayVisibleProvider), isFalse);
      expect(
        sheet(tester).debugValue,
        closeTo(sheet(tester).debugPeekValue, 0.01),
      );
      expect(upNextHeader, findsOneWidget);
    });

    testWidgets('a drag down on a scrolled list scrolls it, never the sheet', (
      tester,
    ) async {
      final container = await pumpSheet(tester, length: 40);
      await openFull(tester, container);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pumpAndSettle();
      final scroll = listScroll(tester);
      final before = scroll.offset;
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(scroll.offset, lessThan(before));
      expect(sheet(tester).debugValue, 1);
    });

    testWidgets('a reorder drag through the mounted sheet moves the song, not '
        'the sheet', (tester) async {
      final container = await pumpSheet(tester, length: 20, current: 1);
      await openFull(tester, container);
      final grip = find.descendant(
        of: rowOf('song-3'),
        matching: find.byIcon(Icons.drag_indicator_rounded),
      );
      final gesture = await tester.startGesture(tester.getCenter(grip));
      await tester.pump(const Duration(milliseconds: 200));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, 0.24 * 56));
        await tester.pump(const Duration(milliseconds: 60));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(queueSpy.reorders, [(2, 5)]);
      expect(sheet(tester).debugValue, 1);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
    });

    testWidgets('a pointer on a grip never dips the sheet', (tester) async {
      final container = await pumpSheet(tester, length: 20, current: 1);
      await openFull(tester, container);
      final grip = find.descendant(
        of: rowOf('song-3'),
        matching: find.byIcon(Icons.drag_indicator_rounded),
      );
      final g = await tester.startGesture(tester.getCenter(grip));
      for (var i = 0; i < 12; i++) {
        await g.moveBy(const Offset(0, 6));
        await tester.pump(const Duration(milliseconds: 16));
        expect(sheet(tester).debugValue, 1, reason: 'step $i');
      }
      await g.up();
      await tester.pumpAndSettle();
    });

    testWidgets('a flick that starts on a grip scrolls the list, and at the '
        'top leaves the sheet open', (tester) async {
      final container = await pumpSheet(tester, length: 40, current: 1);
      await openFull(tester, container);
      Finder grip() => find.byIcon(Icons.drag_indicator_rounded).at(3);
      await tester.fling(grip(), const Offset(0, -200), 1000);
      await tester.pumpAndSettle();
      final scroll = listScroll(tester);
      expect(scroll.offset, greaterThan(0));
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.fling(grip(), const Offset(0, 200), 1000);
      await tester.pumpAndSettle();
      expect(sheet(tester).debugValue, 1);
      expect(queueSpy.reorders, isEmpty);
    });

    testWidgets('tablet: a downward flick on the first grip at the list top '
        'leaves the sheet open', (tester) async {
      final container = await pumpSheet(
        tester,
        size: const Size(800, 1280),
        length: 20,
        current: 0,
      );
      await openFull(tester, container);
      expect(find.byType(ReorderableListView), findsOneWidget);
      listScroll(tester).jumpTo(0);
      await tester.pumpAndSettle();
      await tester.fling(
        find.byIcon(Icons.drag_indicator_rounded).first,
        const Offset(0, 500),
        2000,
      );
      await tester.pumpAndSettle();
      expect(sheet(tester).debugValue, 1);
      expect(container.read(queueOverlayVisibleProvider), isTrue);
      expect(queueSpy.reorders, isEmpty);
    });

    testWidgets('a cancelled grip hold releases the sheet', (tester) async {
      final container = await pumpSheet(tester, length: 20, current: 1);
      await openFull(tester, container);
      final gesture = await tester.startGesture(
        tester.getCenter(
          find.descendant(
            of: rowOf('song-3'),
            matching: find.byIcon(Icons.drag_indicator_rounded),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await gesture.cancel();
      await tester.pumpAndSettle();
      await tester.fling(upNextHeader, const Offset(0, 500), 2000);
      await tester.pumpAndSettle();
      expect(sheet(tester).debugValue, lessThan(1));
    });

    testWidgets('a swipe-remove through the mounted sheet removes that row', (
      tester,
    ) async {
      final container = await pumpSheet(tester, length: 20, current: 1);
      await openFull(tester, container);
      await tester.fling(
        find.text('Track song-5'),
        const Offset(-400, 0),
        2000,
      );
      await tester.pumpAndSettle();
      expect(queueSpy.removed, [(4, 'song-5')]);
      expect(sheet(tester).debugValue, 1);
    });

    testWidgets('a grip dragged at the Peek moves the sheet, not the song', (
      tester,
    ) async {
      await pumpSheet(tester, length: 20, current: 1);
      await toPeek(tester);
      final grip = find.descendant(
        of: rowOf('song-3'),
        matching: find.byIcon(Icons.drag_indicator_rounded),
      );
      await tester.timedDrag(
        grip,
        const Offset(0, 2.4 * 56),
        const Duration(milliseconds: 600),
      );
      await settle(tester);
      expect(queueSpy.reorders, isEmpty);
    });

    group('the Peek header is the way to Full', () {
      testWidgets('a tap on the title opens Full (route and haptic once)', (
        tester,
      ) async {
        final container = await pumpSheet(tester);
        await toPeek(tester);
        await tester.tap(find.text('Up Next'));
        await settle(tester);
        expect(container.read(queueOverlayVisibleProvider), isTrue);
        expect(sheet(tester).debugValue, 1);
      });

      testWidgets('a tap on the position opens Full too', (tester) async {
        final container = await pumpSheet(tester);
        await toPeek(tester);
        await tester.tap(find.text('2 of 12'));
        await settle(tester);
        expect(container.read(queueOverlayVisibleProvider), isTrue);
      });

      testWidgets('the chevron at the Peek goes to Hidden', (tester) async {
        final container = await pumpSheet(tester);
        await toPeek(tester);
        await tester.tap(find.byTooltip('Collapse Queue'));
        await settle(tester);
        expect(sheet(tester).debugValue, 0);
        expect(container.read(queueOverlayVisibleProvider), isFalse);
        expect(upNextHeader, findsNothing);
      });

      testWidgets('the chevron at Full goes to Hidden', (tester) async {
        final container = await pumpSheet(tester);
        await openFull(tester, container);
        await tester.tap(find.byTooltip('Collapse Queue'));
        await settle(tester);
        expect(sheet(tester).debugValue, 0);
        expect(container.read(queueOverlayVisibleProvider), isFalse);
      });

      testWidgets('a tap on the header at Full does nothing', (tester) async {
        final container = await pumpSheet(tester);
        await openFull(tester, container);
        await tester.tap(find.text('Up Next'));
        await settle(tester);
        expect(sheet(tester).debugValue, 1);
      });

      testWidgets('the header is a button with an Expand hint at the Peek '
          'only', (tester) async {
        final semantics = tester.ensureSemantics();
        final container = await pumpSheet(tester);
        await toPeek(tester);
        expect(
          tester.getSemantics(titleBlock),
          containsSemantics(
            isButton: true,
            hasTapAction: true,
            hint: 'Expand Queue',
          ),
        );
        await openFull(tester, container);
        expect(
          tester.getSemantics(titleBlock),
          isNot(containsSemantics(isButton: true)),
        );
        semantics.dispose();
      });
    });
  });

  // QU1 fix 2: fidelity gaps against the F2 board.
  group('fidelity', () {
    Future<void> toPeek(WidgetTester tester) async {
      sheet(tester)
        ..dragStart()
        ..dragUpdate(-300)
        ..dragEnd(0);
      await settle(tester);
    }

    // Whether any QueueTrackRow is under [p] in a hit test (the clip hides a
    // row from the hit test exactly where it hides it from the eye).
    bool rowAt(WidgetTester tester, Offset p) {
      final result = HitTestResult();
      tester.binding.hitTestInView(result, p, tester.view.viewId);
      final rows = find
          .byType(QueueTrackRow)
          .evaluate()
          .map((e) => e.renderObject)
          .toSet();
      return result.path.any((e) {
        var o = e.target is RenderObject ? e.target as RenderObject : null;
        for (; o != null; o = o.parent) {
          if (rows.contains(o)) return true;
        }
        return false;
      });
    }

    testWidgets('Peek paints whole rows only: none reaches into the inset '
        'strip', (tester) async {
      await pumpSheet(tester, inset: 34);
      await toPeek(tester);
      const body = 844.0;
      var whole = 0;
      for (final e in sheetRows.evaluate()) {
        final r = tester.getRect(find.byWidget(e.widget));
        if (r.top < 0) continue;
        // Whole inside the body: painted. Anything else: not painted at all,
        // neither its top sliver nor the part in the inset strip.
        final fits = r.bottom <= body + 1;
        if (fits) whole++;
        for (final y in <double>[r.top + 2, r.center.dy]) {
          expect(
            rowAt(tester, Offset(200, y)),
            fits,
            reason: 'row $r at y=$y (whole rows only)',
          );
        }
      }
      expect(whole, greaterThanOrEqualTo(1));
    });

    // QU1 fix 3: at every width and text scale the Peek shows whole rows only
    // (the reserve and the clip follow the list's own row extent). 1280x800
    // is not a sheet host: the wide body has no queue sheet.
    for (final (size, text) in <(Size, double)>[
      (const Size(390, 844), 1),
      (const Size(390, 844), 2),
      (const Size(320, 640), 1),
      (const Size(320, 640), 2),
      (const Size(800, 1280), 1),
      (const Size(800, 1280), 2),
    ]) {
      testWidgets('Peek shows no partly visible row at ${size.width.toInt()}x'
          '${size.height.toInt()}, text $text', (tester) async {
        await pumpSheet(tester, size: size, text: text, length: 20);
        await toPeek(tester);
        final rows = sheetRows.evaluate().toList();
        var whole = 0;
        for (final e in rows) {
          final r = tester.getRect(find.byWidget(e.widget));
          if (r.top < 0 || r.top >= size.height) continue;
          final hits = <bool>[
            for (final y in <double>[r.top + 2, r.center.dy, r.bottom - 2])
              rowAt(tester, Offset(size.width / 2, y)),
          ];
          expect(
            hits.every((h) => h == hits.first),
            isTrue,
            reason: 'row $r painted partly: $hits',
          );
          if (hits.first) whole++;
        }
        expect(whole, greaterThanOrEqualTo(1));
      });
    }

    // The handle sits one handle gap under the status bar and nothing (no
    // player band) is above it, with a real inset.
    for (final (size, safeTop) in <(Size, double)>[
      (const Size(390, 844), 47),
      (const Size(320, 640), 24),
    ]) {
      testWidgets('Full: the handle sits at safeTop + 8 on a '
          '${size.width.toInt()}x${size.height.toInt()} body with a '
          '${safeTop.toInt()} dp inset', (tester) async {
        final container = await pumpSheet(tester, size: size, safeTop: safeTop);
        container.read(playerOverlayStackProvider.notifier).showQueue();
        await tester.pumpAndSettle();
        final handle = find.byWidgetPredicate(
          (w) => w is Container && w.constraints?.maxWidth == 22,
        );
        expect(handle, findsOneWidget);
        expect(tester.getRect(handle).top, safeTop + 8);
        final surface = tester.getRect(
          find
              .ancestor(
                of: find.byType(QueueSheet),
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        expect(surface.top, 0, reason: 'the one surface starts at the top');
      });
    }

    // A queue shorter than the Peek's rows reserves only the rows it paints:
    // the songs after the current one (the empty line when none).
    for (final (length, rows) in <(int, int)>[(1, 1), (2, 1), (3, 2), (4, 3)]) {
      testWidgets('Peek of a $length-track queue reserves $rows rows', (
        tester,
      ) async {
        await pumpSheet(tester, length: length, current: 0);
        await toPeek(tester);
        final top = tester
            .widget<NowPlayingQueueSheet>(find.byType(NowPlayingQueueSheet))
            .peekTop;
        expect(
          top,
          844 -
              nowPlayingQueueSheetPeekHeight(
                tester.element(find.byType(QueueSheet)),
                rows,
              ),
        );
        if (length > 1) {
          // No empty room under the last upcoming row.
          final last = tester.getRect(
            find.byWidget(sheetRows.evaluate().last.widget),
          );
          expect(last.bottom, 844 - nowPlayingUpNextPeekBottomPad);
        }
      });
    }

    // The phone list's end of queue paints the "Nothing Up Next" line in the
    // one row it reserves.
    testWidgets('Peek at the end of a phone queue reserves its one line', (
      tester,
    ) async {
      await pumpSheet(tester, length: 3, current: 2);
      await toPeek(tester);
      final top = tester
          .widget<NowPlayingQueueSheet>(find.byType(NowPlayingQueueSheet))
          .peekTop;
      expect(
        top,
        844 -
            nowPlayingQueueSheetPeekHeight(
              tester.element(find.byType(QueueSheet)),
              1,
            ),
      );
      final line = tester.getRect(find.text('Nothing Up Next'));
      expect(line.top, greaterThan(top));
      expect(
        line.bottom,
        lessThanOrEqualTo(844 - nowPlayingUpNextPeekBottomPad),
      );
    });

    // The tablet list paints from the first song: its rows do not depend on
    // the playing position, so the stop is the same at every one (a track
    // change never moves it).
    for (final current in <int>[0, 10, 19]) {
      testWidgets('tablet Peek reserves the 3 rows the list paints with track '
          '${current + 1} of 20 playing', (tester) async {
        await pumpSheet(
          tester,
          size: const Size(800, 1280),
          length: 20,
          current: current,
        );
        await toPeek(tester);
        expect(
          tester
              .widget<NowPlayingQueueSheet>(find.byType(NowPlayingQueueSheet))
              .peekTop,
          1280 -
              nowPlayingQueueSheetPeekHeight(
                tester.element(find.byType(QueueSheet)),
                3,
              ),
        );
        final whole = sheetRows
            .evaluate()
            .where(
              (e) =>
                  rowAt(tester, tester.getRect(find.byWidget(e.widget)).center),
            )
            .length;
        expect(whole, 3, reason: 'rows painted');
      });
    }

    // The settle zone starts at one row of the list the sheet shows: a slow
    // release between the phone row (56) and the tablet row (72) is Hidden.
    testWidgets('a slow release under one tablet row settles Hidden', (
      tester,
    ) async {
      await pumpSheet(tester, size: const Size(800, 1280), length: 20);
      sheet(tester)
        ..dragStart()
        ..dragUpdate(-64)
        ..dragEnd(0);
      await settle(tester);
      expect(sheet(tester).debugValue, 0);
    });

    testWidgets('the band behind the status bar is the list\'s own surface '
        'colour', (tester) async {
      final container = await pumpSheet(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      final surface =
          tester
                  .widget<DecoratedBox>(
                    find
                        .ancestor(
                          of: find.byType(QueueSheet),
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as BoxDecoration;
      expect(
        surface.color,
        Theme.of(tester.element(find.byType(QueueSheet))).colorScheme.surface,
      );
    });

    testWidgets('the current row title and the Shuffle / Save labels and '
        'icons use the accent (primary) role, Clear the error role', (
      tester,
    ) async {
      final container = await pumpSheet(tester);
      container.read(playerOverlayStackProvider.notifier).showQueue();
      await tester.pumpAndSettle();
      final scheme = Theme.of(tester.element(find.byType(QueueSheet)))
          .colorScheme;
      Color? textColor(Finder f) =>
          DefaultTextStyle.of(tester.element(f)).style.color;
      Color? iconColor(Finder f) => IconTheme.of(tester.element(f)).color;
      final title = tester.widget<MarqueeText>(
        find.widgetWithText(MarqueeText, 'Track song-2'),
      );
      expect(title.style.color, scheme.primary, reason: 'current row title');
      for (final label in <String>['Shuffle', 'Save as Playlist']) {
        expect(textColor(find.text(label)), scheme.primary, reason: label);
        expect(
          iconColor(find.text(label)),
          scheme.primary,
          reason: '$label icon',
        );
      }
      expect(
        textColor(find.text('Clear')),
        scheme.error,
        reason: 'Clear keeps its destructive role',
      );
    });
  });
}
