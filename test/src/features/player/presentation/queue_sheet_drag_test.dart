import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/features/player/presentation/queue_sheet_drag.dart';

class _Probe {
  final deltas = <double>[];
  final ends = <double>[];
  final cancels = <bool>[];
  final pulls = <double>[];
  int settles = 0;
  int starts = 0;
  int changes = 0;
  bool dismissing = false;
  final scroll = ScrollController();

  late final QueueSheetDragTracker tracker = QueueSheetDragTracker(
    // The overlay's rule: at the top, or the pointer is outside the list.
    isListAtTop: (_) => !scroll.hasClients || scroll.position.pixels <= 0,
    isDismissing: () => dismissing,
    onDragDelta: deltas.add,
    onDragEnd: ends.add,
    onDragCancel: cancels.add,
    onPull: pulls.add,
    onSettle: () => settles++,
    onChanged: () => changes++,
    onDragStart: () => starts++,
  );
}

Future<void> _pump(WidgetTester tester, _Probe p) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: p.tracker.listener(
          child: ListView(
            controller: p.scroll,
            children: <Widget>[
              for (var i = 0; i < 40; i++)
                SizedBox(height: 56, child: Text('row $i')),
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> _drag(WidgetTester tester, Offset step, {int moves = 4}) async {
  final g = await tester.startGesture(const Offset(200, 300));
  for (var i = 0; i < moves; i++) {
    await g.moveBy(step);
    await tester.pump(const Duration(milliseconds: 16));
  }
  await g.up();
  await tester.pump();
}

void main() {
  _queueListAtTopTests();
  testWidgets(
    'a vertical drag at the list top drives onDragDelta, then onDragEnd',
    (tester) async {
      final p = _Probe();
      addTearDown(p.tracker.dispose);
      await _pump(tester, p);
      await tester.timedDragFrom(
        const Offset(200, 300),
        const Offset(0, 120),
        const Duration(milliseconds: 200),
      );
      expect(p.starts, 1);
      expect(p.deltas.fold<double>(0, (a, b) => a + b), greaterThan(60));
      expect(p.tracker.draggingSheet, isFalse);
      expect(p.ends, hasLength(1));
      expect(p.ends.single, greaterThan(0));
    },
  );

  testWidgets('a horizontal swipe does not capture the sheet', (tester) async {
    final p = _Probe();
    addTearDown(p.tracker.dispose);
    await _pump(tester, p);
    await _drag(tester, const Offset(30, 2));
    expect(p.deltas, isEmpty);
    expect(p.ends, isEmpty);
    expect(p.tracker.draggingSheet, isFalse);
  });

  testWidgets('an upward drag does not capture the sheet', (tester) async {
    final p = _Probe();
    addTearDown(p.tracker.dispose);
    await _pump(tester, p);
    await _drag(tester, const Offset(0, -20));
    expect(p.deltas, isEmpty);
    expect(p.ends, isEmpty);
  });

  testWidgets('a drag on a scrolled list scrolls it instead of the sheet', (
    tester,
  ) async {
    final p = _Probe();
    addTearDown(p.tracker.dispose);
    await _pump(tester, p);
    p.scroll.jumpTo(120);
    await tester.pump();
    await _drag(tester, const Offset(0, 20));
    expect(p.deltas, isEmpty);
    expect(p.ends, isEmpty);
  });

  testWidgets(
    'a reorder in flight blocks the drag and releases a captured one',
    (tester) async {
      final p = _Probe();
      addTearDown(p.tracker.dispose);
      await _pump(tester, p);
      final g = await tester.startGesture(const Offset(200, 300));
      await g.moveBy(const Offset(0, 20));
      expect(p.tracker.draggingSheet, isTrue);
      p.tracker.setReorderActive(true);
      expect(p.tracker.draggingSheet, isFalse);
      expect(p.settles, 1);
      await g.moveBy(const Offset(0, 20));
      // A new pointer is ignored for the whole reorder.
      await _drag(tester, const Offset(0, 20));
      expect(p.deltas, <double>[20]);
      // Lifting the reordering finger releases the lock.
      await g.up();
      expect(p.ends, isEmpty);
      await _drag(tester, const Offset(0, 20));
      expect(p.deltas.length, greaterThan(1));
    },
  );

  for (final cancel in <bool>[false, true]) {
    testWidgets('a second finger never unlocks a reorder early, and the last '
        'one ${cancel ? 'cancelled' : 'lifted'} always unlocks it', (
      tester,
    ) async {
      final p = _Probe();
      addTearDown(p.tracker.dispose);
      await _pump(tester, p);
      final a = await tester.startGesture(const Offset(200, 300), pointer: 11);
      final b = await tester.startGesture(const Offset(200, 100), pointer: 12);
      p.tracker.setReorderActive(true);
      await b.up();
      await _drag(tester, const Offset(0, 20));
      expect(p.deltas, isEmpty);
      await (cancel ? a.cancel() : a.up());
      await _drag(tester, const Offset(0, 20));
      expect(p.deltas, isNotEmpty);
    });
  }

  testWidgets('an item swipe claims the gesture', (tester) async {
    final p = _Probe();
    addTearDown(p.tracker.dispose);
    await _pump(tester, p);
    final g = await tester.startGesture(const Offset(200, 300));
    p.tracker.setItemSwiping(true);
    await g.moveBy(const Offset(0, 30));
    await g.up();
    expect(p.deltas, isEmpty);
    p.tracker.setItemSwiping(false);
  });

  testWidgets('an item swipe that starts mid sheet-drag asks the host to '
      'settle it', (tester) async {
    final p = _Probe();
    addTearDown(p.tracker.dispose);
    await _pump(tester, p);
    final g = await tester.startGesture(const Offset(200, 300));
    await g.moveBy(const Offset(0, 24));
    await tester.pump(const Duration(milliseconds: 16));
    expect(p.tracker.draggingSheet, isTrue);
    p.tracker.setItemSwiping(true);
    expect(p.tracker.draggingSheet, isFalse);
    expect(p.settles, 1, reason: 'the sheet is a few px off its stop');
    await g.up();
    expect(p.ends, isEmpty, reason: 'the swipe owns the release');
    p.tracker.setItemSwiping(false);
    // A swipe with no sheet drag has nothing to settle.
    p.tracker.setItemSwiping(true);
    expect(p.settles, 1);
    p.tracker.setItemSwiping(false);
  });

  testWidgets('setItemSwiping from build defers to a post-frame callback', (
    tester,
  ) async {
    final p = _Probe();
    addTearDown(p.tracker.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: p.tracker.listener(
            child: Builder(
              builder: (context) {
                p.tracker.setItemSwiping(true);
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      ),
    );
    // Applied after the frame without a setState-during-build error, and the
    // swipe now claims the gesture.
    expect(tester.takeException(), isNull);
    await _drag(tester, const Offset(0, 20));
    expect(p.deltas, isEmpty);
  });

  testWidgets('a dismissing host ignores drags', (tester) async {
    final p = _Probe()..dismissing = true;
    addTearDown(p.tracker.dispose);
    await _pump(tester, p);
    await _drag(tester, const Offset(0, 20));
    expect(p.deltas, isEmpty);
    expect(p.ends, isEmpty);
  });

  testWidgets('a cancelled pointer reports whether the sheet was captured', (
    tester,
  ) async {
    final p = _Probe();
    addTearDown(p.tracker.dispose);
    await _pump(tester, p);
    final g = await tester.startGesture(const Offset(200, 300));
    await g.moveBy(const Offset(0, 20));
    await g.cancel();
    expect(p.cancels, <bool>[true]);
    expect(p.tracker.draggingSheet, isFalse);
  });

  testWidgets('a mouse-wheel pull at the top reports onPull and settles back', (
    tester,
  ) async {
    final p = _Probe();
    addTearDown(p.tracker.dispose);
    await _pump(tester, p);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(const Offset(200, 300)));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -40)));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -30)));
    expect(p.pulls, <double>[40, 30]);
    expect(p.tracker.pullDistance, 70);
    expect(p.settles, 0);
    await tester.pump(QueueSheetDragTracker.pullSettleDelay);
    expect(p.settles, 1);
    expect(p.tracker.pullDistance, 0);
  });

  testWidgets('a wheel pull on a scrolled list is ignored', (tester) async {
    final p = _Probe();
    addTearDown(p.tracker.dispose);
    await _pump(tester, p);
    p.scroll.jumpTo(120);
    await tester.pump();
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(const Offset(200, 300)));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -40)));
    expect(p.pulls, isEmpty);
  });

  testWidgets('the layout-switch reset reports a captured drag', (
    tester,
  ) async {
    final p = _Probe();
    addTearDown(p.tracker.dispose);
    await _pump(tester, p);
    final g = await tester.startGesture(const Offset(200, 300));
    await g.moveBy(const Offset(0, 20));
    expect(p.tracker.resetForLayoutSwitch(), isTrue);
    expect(p.tracker.draggingSheet, isFalse);
    await g.up();
    expect(p.ends, isEmpty);
    expect(p.tracker.resetForLayoutSwitch(), isFalse);
  });

  testWidgets('a dismissing host ignores wheel pulls and releases', (
    tester,
  ) async {
    final p = _Probe();
    addTearDown(p.tracker.dispose);
    await _pump(tester, p);
    final g = await tester.startGesture(const Offset(200, 300));
    await g.moveBy(const Offset(0, 20));
    p.dismissing = true;
    await g.up();
    expect(p.ends, isEmpty);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(const Offset(200, 300)));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -40)));
    expect(p.pulls, isEmpty);
  });

  testWidgets('a cancel before the sheet is captured reports false', (
    tester,
  ) async {
    final p = _Probe();
    addTearDown(p.tracker.dispose);
    await _pump(tester, p);
    final g = await tester.startGesture(const Offset(200, 300));
    await g.cancel();
    expect(p.cancels, <bool>[false]);
  });

  testWidgets('after dispose no change is reported and the timer is gone', (
    tester,
  ) async {
    final p = _Probe();
    await _pump(tester, p);
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(mouse.hover(const Offset(200, 300)));
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -40)));
    p.tracker.dispose();
    p.tracker.setReorderActive(true);
    p.tracker.setItemSwiping(true);
    await tester.pump(QueueSheetDragTracker.pullSettleDelay * 2);
    expect(p.changes, 0);
    expect(p.settles, 0);
  });
}

void _queueListAtTopTests() {
  group('queueListAtTopAt', () {
    testWidgets('reads the scroll extent minimum and the list bounds', (
      tester,
    ) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      expect(queueListAtTopAt(scroll, Offset.zero), isTrue, reason: 'no list');
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              height: 300,
              child: CustomScrollView(
                controller: scroll,
                slivers: <Widget>[
                  const SliverToBoxAdapter(child: SizedBox(height: 2000)),
                ],
              ),
            ),
          ),
        ),
      );
      final inside = tester.getCenter(find.byType(CustomScrollView));
      expect(queueListAtTopAt(scroll, inside), isTrue);
      scroll.jumpTo(400);
      await tester.pump();
      expect(queueListAtTopAt(scroll, inside), isFalse);
      // Header and pill sit above the list: they always move the sheet.
      expect(queueListAtTopAt(scroll, const Offset(200, 10)), isTrue);
    });

    testWidgets('a pointer on a live reorder grip never moves the sheet', (
      tester,
    ) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: CustomScrollView(
            controller: scroll,
            slivers: <Widget>[
              SliverToBoxAdapter(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: MetaData(
                    metaData: queueGripMarker,
                    behavior: HitTestBehavior.opaque,
                    child: const SizedBox(
                      key: Key('grip'),
                      width: 48,
                      height: 48,
                    ),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 2000)),
            ],
          ),
        ),
      );
      final grip = tester.getCenter(find.byKey(const Key('grip')));
      expect(queueListAtTopAt(scroll, grip), isFalse, reason: 'at the top');
      expect(queueListAtTopAt(scroll, Offset(grip.dx - 200, grip.dy)), isTrue);
    });
  });
}
