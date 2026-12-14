import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:navis/src/common_widgets/expandable_player_sheet.dart';
import 'package:navis/src/routing/desktop_layout.dart' show kMiniPlayerHeight;

import '../../helpers/haptics_spy.dart';
import '../../helpers/test_theme.dart';

/// A stand-in for the Now Playing sheet: records what the relay hears.
class _FakeSheet {
  _FakeSheet(this.relay, {this.mode = InnerDragClaim.upward, this.starts}) {
    relay
      ..probe = (start) {
        starts?.add(start);
        return mode;
      }
      ..begin = (() {
        log.add('begin');
      })
      ..update = ((dy) {
        log.add('update ${dy.toStringAsFixed(1)}');
      })
      ..end = ((v) {
        log.add('end ${v.round()}');
      })
      ..cancel = (() {
        log.add('cancel');
      });
  }

  final PlayerSheetInnerDrag relay;
  InnerDragClaim mode;
  final List<Offset>? starts;
  final log = <String>[];
}

class _Harness extends StatefulWidget {
  const new({
    required this.relay,
    required this.progress,
    this.onSwipeUp,
    this.expanded = true,
    this.removeBottomPadding = false,
  });

  final PlayerSheetInnerDrag? relay;
  final ValueNotifier<double> progress;
  final VoidCallback? onSwipeUp;
  final bool expanded;
  final bool removeBottomPadding;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  late bool expanded = widget.expanded;
  bool dragEnabled = true;

  void setDragEnabled(bool value) => setState(() => dragEnabled = value);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      theme: testTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) {
            final sheet = ExpandablePlayerSheet(
              isExpanded: expanded,
              dragEnabled: dragEnabled,
              innerDrag: widget.relay,
              onSwipeUp: widget.onSwipeUp,
              onExpand: () => setState(() => expanded = true),
              onCollapse: () => setState(() => expanded = false),
              onProgressChanged: (v) => widget.progress.value = v,
              miniPlayer: const SizedBox(
                height: kMiniPlayerHeight,
                child: Text('Mini Player'),
              ),
              fullPlayer: const SizedBox.expand(child: Text('Full Player')),
            );
            return widget.removeBottomPadding
                ? MediaQuery.removePadding(
                    context: context,
                    removeBottom: true,
                    child: sheet,
                  )
                : sheet;
          },
        ),
      ),
    );
  }
}

Duration _ms(int v) => Duration(milliseconds: v);

void main() {
  late PlayerSheetInnerDrag relay;
  late ValueNotifier<double> progress;
  late _FakeSheet sheet;
  late List<Offset> probed;
  var swipeUps = 0;

  Future<void> pumpRig(
    WidgetTester tester, {
    InnerDragClaim mode = InnerDragClaim.upward,
    bool expanded = true,
    bool withRelay = true,
    bool removeBottomPadding = false,
  }) async {
    relay = PlayerSheetInnerDrag();
    progress = ValueNotifier<double>(0);
    probed = <Offset>[];
    sheet = _FakeSheet(relay, mode: mode, starts: probed);
    swipeUps = 0;
    await tester.pumpWidget(
      _Harness(
        relay: withRelay ? relay : null,
        progress: progress,
        expanded: expanded,
        removeBottomPadding: removeBottomPadding,
        onSwipeUp: () => swipeUps++,
      ),
    );
    await tester.pumpAndSettle();
  }

  _HarnessState state(WidgetTester tester) =>
      tester.state<_HarnessState>(find.byType(_Harness));

  const mid = Offset(200, 300);

  group('expanded player hands an upward drag to the sheet', () {
    testWidgets('a slow upward drag goes to the relay, the player stays at 1', (
      tester,
    ) async {
      await pumpRig(tester);
      final g = await tester.startGesture(mid);
      await g.moveBy(const Offset(0, -30), timeStamp: _ms(100));
      await g.moveBy(const Offset(0, -20), timeStamp: _ms(200));
      await tester.pump();
      expect(sheet.log.first, 'begin');
      expect(sheet.log.where((l) => l.startsWith('update')), isNotEmpty);
      expect(progress.value, 1);
      await g.up(timeStamp: _ms(300));
      await tester.pumpAndSettle();
      expect(sheet.log.last, startsWith('end'));
      expect(progress.value, 1);
      expect(swipeUps, 0);
    });

    testWidgets('a claimed drag reversed downward stays with the sheet', (
      tester,
    ) async {
      await pumpRig(tester);
      final g = await tester.startGesture(mid);
      await g.moveBy(const Offset(0, -40), timeStamp: _ms(100));
      await g.moveBy(const Offset(0, 150), timeStamp: _ms(200));
      await tester.pump();
      expect(progress.value, 1);
      expect(sheet.log.where((l) => l.startsWith('update')).length, 2);
      await g.up(timeStamp: _ms(300));
      await tester.pumpAndSettle();
      expect(progress.value, 1);
      expect(state(tester).expanded, isTrue);
    });

    testWidgets('the claim forwards the accumulated travel once', (
      tester,
    ) async {
      await pumpRig(tester);
      final g = await tester.startGesture(mid);
      await g.moveBy(const Offset(0, -30), timeStamp: _ms(100));
      await tester.pump();
      // Touch slop (18) rides along with the first update: the sheet's first
      // delta is what the finger has travelled, not just the last step.
      final firstUpdate = sheet.log.firstWhere((l) => l.startsWith('update'));
      expect(double.parse(firstUpdate.split(' ')[1]), lessThanOrEqualTo(-18));
      await g.up(timeStamp: _ms(200));
      await tester.pumpAndSettle();
    });

    testWidgets('A1: a tiny downward move before a real up-drag still claims', (
      tester,
    ) async {
      await pumpRig(tester);
      final g = await tester.startGesture(mid);
      await g.moveBy(const Offset(0, 0.5), timeStamp: _ms(50));
      await g.moveBy(const Offset(0, -60), timeStamp: _ms(150));
      await tester.pump();
      expect(sheet.log.first, 'begin');
      expect(progress.value, 1);
      await g.up(timeStamp: _ms(300));
      await tester.pumpAndSettle();
      expect(progress.value, 1);
    });

    testWidgets('A1: a horizontal first move, then up, still claims', (
      tester,
    ) async {
      await pumpRig(tester);
      final g = await tester.startGesture(mid);
      await g.moveBy(const Offset(15, 0), timeStamp: _ms(50));
      await g.moveBy(const Offset(0, -60), timeStamp: _ms(150));
      await tester.pump();
      expect(sheet.log.first, 'begin');
      await g.up(timeStamp: _ms(300));
      await tester.pumpAndSettle();
    });

    testWidgets('A1: down then up from rest moves the player, never claims', (
      tester,
    ) async {
      await pumpRig(tester);
      final g = await tester.startGesture(mid);
      await g.moveBy(const Offset(0, 40), timeStamp: _ms(100));
      await tester.pump();
      expect(progress.value, lessThan(1));
      await g.moveBy(const Offset(0, -60), timeStamp: _ms(200));
      await tester.pump();
      expect(sheet.log, isEmpty);
      await g.up(timeStamp: _ms(400));
      await tester.pumpAndSettle();
      expect(sheet.log, isEmpty);
    });

    testWidgets('a downward drag at rest collapses the player, relay unused', (
      tester,
    ) async {
      await pumpRig(tester);
      await tester.flingFrom(mid, const Offset(0, 300), 2000);
      await tester.pumpAndSettle();
      expect(progress.value, 0);
      expect(sheet.log, isEmpty);
    });

    testWidgets('a start the sheet does not want is the player\'s own', (
      tester,
    ) async {
      await pumpRig(tester, mode: InnerDragClaim.none);
      await tester.dragFrom(mid, const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(sheet.log, isEmpty);
      expect(progress.value, 1);
      expect(swipeUps, 0);
      await tester.flingFrom(
        const Offset(200, 200),
        const Offset(0, -150),
        2000,
      );
      await tester.pumpAndSettle();
      expect(swipeUps, 1);
      expect(sheet.log, isEmpty);
    });

    testWidgets('no relay: an up-drag is a no-op and a fling opens the queue', (
      tester,
    ) async {
      await pumpRig(tester, withRelay: false);
      await tester.dragFrom(mid, const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(progress.value, 1);
      expect(swipeUps, 0);
      await tester.flingFrom(
        const Offset(200, 200),
        const Offset(0, -150),
        2000,
      );
      await tester.pumpAndSettle();
      expect(swipeUps, 1);
    });

    testWidgets('a start in the system strip is never claimed', (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.viewPadding = const FakeViewPadding(bottom: 100);
      addTearDown(tester.view.resetViewPadding);
      await pumpRig(tester, removeBottomPadding: true);
      final height = tester.view.physicalSize.height;
      await tester.dragFrom(Offset(100, height - 40), const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(sheet.log, isEmpty);
      expect(probed, isEmpty);
    });

    testWidgets('an expand drag that continues upward never spills over', (
      tester,
    ) async {
      await pumpRig(tester, expanded: false);
      final height =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      final g = await tester.startGesture(Offset(200, height - 30));
      await g.moveBy(const Offset(0, -300), timeStamp: _ms(100));
      await g.moveBy(const Offset(0, -400), timeStamp: _ms(200));
      await tester.pump();
      await g.up(timeStamp: _ms(300));
      await tester.pumpAndSettle();
      expect(sheet.log, isEmpty);
      expect(progress.value, 1);
    });

    testWidgets(
      'a claimed fling is one end call: no onSwipeUp, no haptic from the player',
      (tester) async {
        await pumpRig(tester);
        final spy = HapticsSpy.install(tester);
        await tester.flingFrom(mid, const Offset(0, -150), 2000);
        await tester.pumpAndSettle();
        expect(swipeUps, 0);
        expect(sheet.log.where((l) => l.startsWith('end')).length, 1);
        final endVelocity = int.parse(sheet.log.last.split(' ')[1]);
        expect(endVelocity, lessThan(-300));
        // The rig's sheet plays none either (a real one settling at half plays
        // none, like its own detector); the player adds none.
        expect(await spy.take(tester), isEmpty);
      },
    );

    testWidgets('mode any claims a downward drag at once (half stop)', (
      tester,
    ) async {
      await pumpRig(tester, mode: InnerDragClaim.any);
      final g = await tester.startGesture(mid);
      await g.moveBy(const Offset(0, 40), timeStamp: _ms(100));
      await tester.pump();
      expect(progress.value, 1);
      expect(sheet.log.first, 'begin');
      await g.up(timeStamp: _ms(300));
      await tester.pumpAndSettle();
      expect(progress.value, 1);
    });

    testWidgets('a cancelled claimed gesture finishes the sheet drag, once', (
      tester,
    ) async {
      await pumpRig(tester);
      final g = await tester.startGesture(mid);
      await g.moveBy(const Offset(0, -50), timeStamp: _ms(100));
      await tester.pump();
      await g.cancel();
      await tester.pumpAndSettle();
      // Flutter reports a cancelled pointer as an end or a cancel; either way
      // the sheet hears the gesture finish exactly once.
      expect(
        sheet.log.where((l) => l == 'cancel' || l.startsWith('end')).length,
        1,
      );
      expect(progress.value, 1);
    });
  });

  group('a claimed drag that loses its end (A2)', () {
    testWidgets('dragEnabled turning off cancels the claim', (tester) async {
      await pumpRig(tester);
      final g = await tester.startGesture(mid);
      await g.moveBy(const Offset(0, -50), timeStamp: _ms(100));
      await tester.pump();
      state(tester).setDragEnabled(false);
      await tester.pump();
      expect(sheet.log.where((l) => l == 'cancel').length, 1);
      await g.up(timeStamp: _ms(300));
      await tester.pump();
      // The next gesture starts clean.
      state(tester).setDragEnabled(true);
      await tester.pump();
      sheet.log.clear();
      await tester.flingFrom(mid, const Offset(0, 300), 2000);
      await tester.pumpAndSettle();
      expect(progress.value, 0);
      expect(sheet.log, isEmpty);
    });

    testWidgets('the player disposing mid-claim cancels it', (tester) async {
      await pumpRig(tester);
      final g = await tester.startGesture(mid);
      await g.moveBy(const Offset(0, -50), timeStamp: _ms(100));
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      expect(sheet.log.where((l) => l == 'cancel').length, 1);
      await g.up();
    });

    testWidgets('the sheet detaching mid-claim: the player does not jump', (
      tester,
    ) async {
      await pumpRig(tester);
      final g = await tester.startGesture(mid);
      await g.moveBy(const Offset(0, -50), timeStamp: _ms(100));
      await tester.pump();
      relay.detach();
      await g.moveBy(const Offset(0, 120), timeStamp: _ms(200));
      await tester.pump();
      expect(progress.value, 1);
      await g.up(timeStamp: _ms(300));
      await tester.pumpAndSettle();
      expect(progress.value, 1);
      expect(state(tester).expanded, isTrue);
      // And the next gesture is the player's again.
      await tester.flingFrom(mid, const Offset(0, 300), 2000);
      await tester.pumpAndSettle();
      expect(progress.value, 0);
    });
  });
}
